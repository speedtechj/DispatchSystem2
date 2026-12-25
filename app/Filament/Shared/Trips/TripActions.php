<?php

namespace App\Filament\Shared\Trips;

use App\Models\Deliverylog;
use App\Models\User;
use App\Support\TripFlow;
use Filament\Actions\Action;
use Filament\Forms\Components\CheckboxList;
use Filament\Forms\Components\Select;
use Filament\Notifications\Notification;
use Filament\Schemas\Components\Text;
use Filament\Support\Icons\Heroicon;
use Filament\Tables\Columns\TextColumn;
use Illuminate\Support\Facades\Auth;

/** Trip steps on the trip lists: the step column, "Crew on this trip" and "Release truck now". */
class TripActions
{
    public static function stageColumn(): TextColumn
    {
        return TextColumn::make('trip_stage')
            ->label('Step')
            ->badge()
            ->visible(fn () => TripFlow::ready())
            ->getStateUsing(fn (Deliverylog $record) => TripFlow::label($record))
            ->color(fn (Deliverylog $record) => TripFlow::STAGES[TripFlow::stage($record)][2] ?? 'gray')
            ->description(fn (Deliverylog $record) => match (TripFlow::stage($record)) {
                'road' => $record->taken_at ? 'Taken '.$record->taken_at->format('g:i A').($record->taken_boxes !== null ? ' · '.$record->taken_boxes.' boxes' : '') : null,
                'back' => TripFlow::left($record).' to return',
                'closed' => $record->closed_at ? ($record->release_reason === 'auto' ? 'Released by itself ' : 'Released ').$record->closed_at->format('M j g:i A') : null,
                default => null,
            });
    }

    /** Crew people that can be put on a trip (of this hub when the person works at a partner hub). */
    /** Part 104: only the crew of the trip's own hub (Tarlac sees Tarlac), plus anyone already on the trip. */
    protected static function crewOptions(Deliverylog $trip): array
    {
        $hub = $trip->logistichub_id ?: Auth::user()?->logistichub_id;
        $on = TripFlow::crew($trip)->pluck('user_id')->filter()->all();
        $ofHub = fn () => User::with('workposition')->where('is_active', true)
            ->where(fn ($q) => $q->where(fn ($q) => $q->where('is_crew', true)->when($hub, fn ($q) => $q->where('logistichub_id', $hub)))
                ->orWhereIn('id', $on ?: [0]))
            ->orderBy('first_name')->get();
        $people = $ofHub();
        if ($hub && $people->whereNotIn('id', $on)->isEmpty()) {
            $hub = null; // no crew set up for this hub yet: show everyone, as before
            $people = $ofHub();
        }

        return $people->mapWithKeys(fn (User $u) => [$u->id => $u->full_name.($u->workposition ? ' · '.$u->workposition->position_description : '')])->all();
    }

    public static function crew(): Action
    {
        return Action::make('tripCrew')
            ->label('Crew on this trip')
            ->icon(Heroicon::UserGroup)
            ->color('gray')
            ->visible(fn (Deliverylog $record) => TripFlow::ready() && $record->is_active)
            ->modalHeading(fn (Deliverylog $record) => 'Crew on trip '.$record->trip_number)
            ->modalDescription('Copied from the truck team. Change it for this trip only: the truck team stays the same.')
            ->fillForm(fn (Deliverylog $record) => ['crew' => TripFlow::crew($record)->pluck('user_id')->all()])
            ->schema(fn (Deliverylog $record) => [
                CheckboxList::make('crew')->label('On this trip')->options(static::crewOptions($record))->columns(2)->required()->searchable(),
                Select::make('reason')->label('Why someone else today (if you change the team)')->options(TripFlow::SWAP_REASONS),
            ])
            ->action(function (Deliverylog $record, array $data): void {
                TripFlow::setCrew($record, $data['crew'] ?? [], $data['reason'] ?? null);
                Notification::make()->title('Crew saved for trip '.$record->trip_number)->body(TripFlow::crew($record)->map(fn ($c) => $c->user?->full_name)->join(', '))->success()->send();
            });
    }

    /**
     * Part 100 (board 136): the office marks a trip as left when nobody can press I take the trip
     * (rental truck, driver without the app). The consolidator gets In transit with this time.
     */
    public static function markLeft(): Action
    {
        return Action::make('markLeft')
            ->label('Mark as left…')
            ->icon(Heroicon::Truck)
            ->color('gray')
            ->visible(fn (Deliverylog $record) => TripFlow::ready() && $record->is_active && $record->is_lock && ! $record->taken_at && ! $record->back_at
                && \App\Support\Trips\TripRules::isOffice(\Illuminate\Support\Facades\Auth::user()))
            ->modalHeading(fn (Deliverylog $record) => 'Mark trip '.$record->trip_number.' as left?')
            ->modalDescription('For a trip with no Driver app (rental truck, driver without phone). The trip goes to On the road and the consolidator gets In transit with this time.')
            ->schema([
                \Filament\Forms\Components\DateTimePicker::make('at')->label('Left at')->seconds(false)->default(now())->maxDate(now()->addMinutes(5))->required(),
                \Filament\Forms\Components\Textarea::make('why')->label('Why')->rows(2)->maxLength(200)->required()->placeholder('e.g. rental truck, the driver has no app'),
            ])
            ->modalSubmitActionLabel('✓ Yes, mark as left')
            ->action(function (Deliverylog $record, array $data): void {
                \App\Support\Trips\NotTaken::markLeft($record, \Illuminate\Support\Carbon::parse($data['at']), (string) $data['why'], \Illuminate\Support\Facades\Auth::user());
                Notification::make()->title('Trip '.$record->trip_number.' marked as left')->body('On the road since '.\Illuminate\Support\Carbon::parse($data['at'])->format('M j, g:i A').'.')->success()->send();
            });
    }

    /** Backup: release the truck by hand, with a reason. Normally the trip closes by itself. */
    /** Part 114 (board 146): delete a trip made by mistake, only while it is empty. */
    public static function deleteEmpty(): Action
    {
        return Action::make('deleteEmptyTrip')
            ->label('Delete trip…')
            ->icon('heroicon-o-trash')
            ->color('danger')
            // Part 114b: hidden when the trip is not empty (use Release truck → Trip cancelled)
            ->hidden(fn (Deliverylog $record): bool => \App\Support\Trips\TripDelete::blocker($record) !== null)
            ->requiresConfirmation()
            ->modalHeading(fn (Deliverylog $record): string => 'Delete trip '.$record->trip_number.'?')
            ->modalDescription(fn (Deliverylog $record): string => 'It has no boxes, no crew took it and no status was sent.'.($record->truck ? ' The truck '.$record->truck->plate_no.' is free again.' : ''))
            ->modalSubmitActionLabel('Yes, delete')
            ->action(function (Deliverylog $record): void {
                $no = $record->trip_number;
                \App\Support\Trips\TripDelete::delete($record, Auth::user())
                    ? Notification::make()->title('Trip '.$no.' deleted')->success()->send()
                    : Notification::make()->title('It is not empty any more')->body(\App\Support\Trips\TripDelete::blocker($record))->warning()->send();
            });
    }

    public static function release(): Action
    {
        return Action::make('releasetruct')
            ->label('Release truck now')
            ->icon(Heroicon::Truck)
            ->color('info')
            ->visible(fn (Deliverylog $record) => $record->is_active && $record->truck_id)
            ->modalHeading(fn (Deliverylog $record) => 'Release the truck of trip '.$record->trip_number.'?')
            ->schema(fn (Deliverylog $record) => array_filter([
                ($left = TripFlow::ready() ? TripFlow::left($record) : 0) ? Text::make($left.' '.str('box')->plural($left).' still on the trip (not delivered or returned). Normally the truck releases itself when they are done.') : null,
                // Part 66: boxes never scanned at Load
                ($nl = TripFlow::notLoaded($record)->count()) ? Text::make('⚠ '.$nl.' '.str('box')->plural($nl).' never scanned at Load: '.TripFlow::notLoaded($record)->limit(6)->pluck('invoice')->join(', ').($nl > 6 ? ' …' : '').'. Were they on the truck?') : null,
                $nl ? \Filament\Forms\Components\Toggle::make('unload_unscanned')->label('They are still in the warehouse: take them off this trip (back on the floor)')->default(false) // Part 148b: Release takes nothing off unless picked
                    ->helperText('Off: they stay on this closed trip and show as “Trip over, not loaded” in Inventory › Why on floor.') : null,
                // Part 132 (board 161): the boxes with no result
                ($nr = \App\Support\Trips\CloseCheck::noResult($record)->count()) ? \Filament\Forms\Components\Radio::make('leftover')
                    ->label('⚠ '.$nr.' '.str('box')->plural($nr).' loaded with no result (not delivered, not tried). What happened to them?')
                    // Part 148: Release never takes loaded boxes off the trip (was: Return them all, the default)
                    ->options(['stay' => '📦 Leave them on this trip (it closes; they stay loaded, with no result)',
                        'move' => '➜ Move them to another trip (still loaded)', 'keep' => '✋ Keep the trip open (ask the driver first)'])
                    ->default('stay')->required()->live() : null,
                $nr ? Select::make('move_to')->label('Move them to')->options(fn () => \App\Support\Trips\CloseCheck::moveTargets($record))
                    ->visible(fn ($get) => $get('leftover') === 'move')->required(fn ($get) => $get('leftover') === 'move') : null,
                Select::make('reason')->label('Why now')->options(TripFlow::RELEASE_REASONS)->default('done')->required(),
            ]))
            ->action(function (Deliverylog $record, array $data): void {
                $left = $data['leftover'] ?? null;
                if ($left === 'keep') {
                    Notification::make()->title('Trip '.$record->trip_number.' stays open')->body('Ask the driver about the boxes with no result.')->warning()->send();

                    return;
                }
                $by = \Illuminate\Support\Facades\Auth::user();
                $moved = $left === 'move' && ($to = Deliverylog::find($data['move_to'] ?? 0)) ? \App\Support\Trips\CloseCheck::moveAll($record, $to, $by) : 0;
                $back = 0; // Part 148: loaded boxes are never returned by Release
                $off = ($data['unload_unscanned'] ?? false) ? TripFlow::unloadUnscanned($record) : 0;
                TripFlow::release($record, $data['reason'] ?? 'done');
                Notification::make()->title('Truck released · trip '.$record->trip_number.' closed')
                    ->body(trim(($off ? $off.' '.str('box')->plural($off).' not scanned at Load went back on the floor. ' : '')
                        .($back ? $back.' '.str('box')->plural($back).' returned to the warehouse. ' : '').($moved ? $moved.' '.str('box')->plural($moved).' moved. ' : '')) ?: null)->success()->send();
            });
    }

    /** Part 139 (board 166): open a closed trip again (office), when boxes on it are not delivered. */
    public static function reopen(): Action
    {
        return Action::make('reopenTrip')
            ->label('Reopen trip')
            ->icon(Heroicon::ArrowPath)
            ->color('gray')
            ->visible(fn (Deliverylog $record) => \App\Support\Trips\Reopen::can(\Illuminate\Support\Facades\Auth::user(), $record))
            ->modalHeading(fn (Deliverylog $record) => 'Reopen trip '.$record->trip_number.'?')
            ->schema(fn (Deliverylog $record) => array_filter([
                Text::make(\App\Support\Trips\Reopen::closedText($record)),
                Text::make(($n = \App\Models\Tripinvoice::where('deliverylog_id', $record->id)->count()).' '.str('box')->plural($n).' on the trip · '
                    .($n - \App\Support\Trips\Reopen::notDelivered($record)).' delivered'),
                ($busy = \App\Support\Trips\Reopen::truckBusyOn($record))
                    ? Text::make('⚠ Truck '.$record->truck?->plate_no.' is on trip '.$busy->trip_number.' now. The trip reopens without a truck: pick a truck with Change truck.')
                    : ($record->truck_id ? Text::make('Truck '.$record->truck?->plate_no.' is free: it goes back on this trip.') : null),
                \Filament\Forms\Components\TextInput::make('why')->label('Why reopen?')->required()->maxLength(200)
                    ->placeholder('Closed by mistake, boxes not delivered yet'),
                Text::make('Saved in Activity with your name. The boxes stay on the trip as they are.'),
            ]))
            ->modalSubmitActionLabel('Reopen trip')
            ->action(function (Deliverylog $record, array $data): void {
                if (! \App\Support\Trips\Reopen::can(\Illuminate\Support\Facades\Auth::user(), $record)) {
                    return;
                }
                $msg = \App\Support\Trips\Reopen::run($record, (string) $data['why'], \Illuminate\Support\Facades\Auth::user());
                Notification::make()->title('Trip '.$record->trip_number.' is open again')->body($msg)->success()->send();
            });
    }

    /** Part 139 (board 166): Open / Closed, read only (it was a switch that closed a trip with one tap). */
    public static function openColumn(string $label = 'Is Active'): TextColumn
    {
        return TextColumn::make('is_active')->label($label)->badge()->sortable()
            ->formatStateUsing(fn ($state) => $state ? 'Open' : 'Closed')
            ->color(fn ($state) => $state ? 'success' : 'gray')
            ->toggleable(isToggledHiddenByDefault: true);
    }

    /** Part 148: boxes the old Release took off this trip go back on it, loaded (office). */
    public static function putBack(): Action
    {
        return Action::make('putBackReturned')
            ->label('Put boxes back on the trip')
            ->icon(Heroicon::ArrowUturnLeft)
            ->color('warning')
            ->visible(fn (Deliverylog $record) => \App\Support\Transfers\MarkLoaded::isOffice(\Illuminate\Support\Facades\Auth::user())
                && \App\Support\Trips\CloseCheck::returnedByRelease($record)->isNotEmpty())
            ->modalHeading(fn (Deliverylog $record) => 'Put boxes back on trip '.$record->trip_number.'?')
            ->modalDescription(fn (Deliverylog $record) => ($b = \App\Support\Trips\CloseCheck::returnedByRelease($record))->count().' loaded '.str('box')->plural($b->count())
                .' were taken off this trip by Release: '.$b->take(8)->pluck('invoice')->join(', ').($b->count() > 8 ? ' …' : '')
                .'. They go back on the trip as loaded, and leave Return boxes. Boxes delivered or on another open trip since are left as they are.')
            ->modalSubmitActionLabel('Put them back')
            ->action(function (Deliverylog $record): void {
                $n = \App\Support\Trips\CloseCheck::putBack($record, \Illuminate\Support\Facades\Auth::user());
                Notification::make()->title($n.' '.str('box')->plural($n).' back on trip '.$record->trip_number)->success()->send();
            });
    }
}
