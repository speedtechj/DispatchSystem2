#!/usr/bin/env bash
#
# Dispatch System — Part 139: Reopen trip
# Only the files changed in this step; the rest of your project is left as it is.
#
#   cd /var/www/vhosts/icargoxpress.net/wmsv2.icargoxpress.net   (or your project folder)
#   bash part139-reopen-trip.sh

set -euo pipefail
[ -f artisan ] || { echo "Run this from inside your DispatchSystem project folder (the one with 'artisan')."; exit 1; }

STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP="../DispatchSystem-backup-$STAMP.tar.gz"
echo "▶ Backing up the project to $BACKUP"
tar -czf "$BACKUP" --exclude=vendor --exclude=node_modules --exclude=storage/logs .

echo "▶ Writing 7 files"

# ---------------------------------------------------------------- app/Filament/Company/Resources/Deliverylogs/Tables/DeliverylogsTable.php
mkdir -p 'app/Filament/Company/Resources/Deliverylogs/Tables'
cat > 'app/Filament/Company/Resources/Deliverylogs/Tables/DeliverylogsTable.php' <<'DISPATCH_FILE_END_0'
<?php

namespace App\Filament\Company\Resources\Deliverylogs\Tables;

use App\Filament\Company\Pages\TripFuel;
use App\Filament\Company\Pages\TripStops;
use App\Filament\Shared\Trips\TripActions;
use App\Filament\Tables\TripBoardColumns;
use App\Filament\Tables\TripList;
use App\Models\Deliverylog;
use App\Models\Tripinvoice;
use App\Support\Fuel\Fuel;
use Filament\Actions\Action;
use Filament\Actions\ActionGroup;
use Filament\Actions\BulkActionGroup;
use Filament\Actions\EditAction;
use Filament\Support\Icons\Heroicon;
use Filament\Tables\Columns\TextColumn;
use Filament\Tables\Enums\FiltersLayout;
use Filament\Tables\Enums\RecordActionsPosition;
use Filament\Tables\Table;
use Illuminate\Database\Eloquent\Builder;
use Illuminate\Support\Facades\Auth;

class DeliverylogsTable
{
    public static function configure(Table $table): Table
    {
        return $table
            // board 42: one clear row per trip; click a trip for its details on the side
            ->recordUrl(null)
            ->recordAction('details')
            ->defaultSort('created_at', 'desc')
            ->query(Deliverylog::query()->where('logistichub_id', '=', Auth::user()->logistichub_id))
            ->modifyQueryUsing(fn (Builder $query) => TripBoardColumns::withProgress($query, 'hub'))
            ->columns([...TripList::columns(), ...collect([
                TripActions::stageColumn(),
                TripBoardColumns::status('hub'),
                TripBoardColumns::progress('hub'),
                TextColumn::make('truck.plate_no')
                    ->sortable(),
                TextColumn::make('trip_day')
                    ->numeric()
                    ->toggleable(isToggledHiddenByDefault: true)
                    ->sortable(),
                TextColumn::make('Total Invoices')
                    ->badge()
                    ->color('success')
                    ->label('Total Invoices')
                    ->getStateUsing(function ($record) {

                        return Tripinvoice::where('deliveryloghub_id', $record->id)->count();
                    }),
                TextColumn::make('Total Loaded')
                    ->badge()
                    ->color('success')
                    ->label('Total Loaded')
                    ->getStateUsing(function ($record) {

                        return Tripinvoice::where('deliveryloghub_id', $record->id)->where('is_loaded_hub', 1)->count();
                    }),

                TextColumn::make('eta')
                    ->toggleable(isToggledHiddenByDefault: true)
                    ->date()
                    ->sortable(),
                TextColumn::make('departure_date')
                    ->toggleable(isToggledHiddenByDefault: true)
                    ->date()
                    ->sortable(),
                TextColumn::make('delivery_date')
                    ->toggleable(isToggledHiddenByDefault: true)
                    ->date()
                    ->sortable(),
                TextColumn::make('waybill_number')
                    ->searchable()
                    ->toggleable(isToggledHiddenByDefault: true),
                TextColumn::make('user.full_name')
                    ->label('Created By')
                    ->toggleable(isToggledHiddenByDefault: true)
                    ->sortable(),
                TextColumn::make('created_at')
                    ->dateTime()
                    ->sortable()
                    ->toggleable(isToggledHiddenByDefault: true),
                TextColumn::make('updated_at')
                    ->dateTime()
                    ->sortable()
                    ->toggleable(isToggledHiddenByDefault: true),
            ])->map(fn ($c) => $c->toggleable(isToggledHiddenByDefault: true))->all()])
            ->filters([
                // a partner hub's own trips always go direct, so only Made by
                TripList::filters()[0],
                TripBoardColumns::filter('hub'),
            ])->deferFilters(false)
            ->filtersLayout(FiltersLayout::AboveContent)->filtersFormColumns(4)
            ->recordActions([
                Action::make('stops')
                    ->label('Stops & loading')
                    ->icon('heroicon-o-map')
                    ->button()
                    ->color('gray')
                    ->url(fn ($record): string => TripStops::getUrl(['trip' => $record->id])),
                Action::make('fuel')
                    ->label('Fuel')
                    ->icon('heroicon-o-beaker')
                    ->button()
                    ->color('gray')
                    ->visible(fn (): bool => Fuel::ready())
                    ->url(fn ($record): string => TripFuel::getUrl(['trip' => $record->id])),
                ActionGroup::make([
                    TripActions::release(),
                    TripActions::reopen(), // Part 139
                    TripActions::crew(),
                    EditAction::make()->label('Edit')->icon(Heroicon::PencilSquare)->hidden(fn ($record) => (bool) $record->is_lock),
                ]),
                TripList::details(),
            ], position: RecordActionsPosition::AfterColumns)
            ->toolbarActions([
                BulkActionGroup::make([
                    \App\Filament\Tables\EmptyTripsBulkDelete::make(), // Part 117: empty trips only
                ]),
            ]);
    }
}
DISPATCH_FILE_END_0

# ---------------------------------------------------------------- app/Filament/Resources/Deliverylogs/Tables/DeliverylogsTable.php
mkdir -p 'app/Filament/Resources/Deliverylogs/Tables'
cat > 'app/Filament/Resources/Deliverylogs/Tables/DeliverylogsTable.php' <<'DISPATCH_FILE_END_1'
<?php

namespace App\Filament\Resources\Deliverylogs\Tables;

use App\Filament\Pages\TripStops;
use App\Filament\Pages\TripFuel;
use App\Filament\Tables\TripBoardColumns;
use App\Models\Deliverylog;
use App\Models\Logistichub;
use Filament\Actions\Action;
use Filament\Actions\ActionGroup;
use Filament\Actions\BulkActionGroup;
use Filament\Actions\DeleteBulkAction;
use Filament\Actions\EditAction;
use Filament\Notifications\Notification;
use Filament\Support\Icons\Heroicon;
use Filament\Tables\Columns\IconColumn;
use Filament\Tables\Columns\TextColumn;
use Filament\Tables\Columns\ToggleColumn;
use Filament\Tables\Enums\RecordActionsPosition;
use Filament\Tables\Filters\SelectFilter;
use Filament\Tables\Table;
use Illuminate\Database\Eloquent\Builder;
use Illuminate\Support\Facades\Auth;
use Illuminate\Support\Facades\DB;

class DeliverylogsTable
{
    public static function configure(Table $table): Table
    {
        return $table
            // board 42: one clear row per trip; click a trip for its details on the side
            ->recordUrl(null)
            ->recordAction('details')
            ->defaultSort('created_at', 'desc')
            ->query(Deliverylog::query()->where('logistichub_id', '=', Auth::user()->logistichub_id))
            ->modifyQueryUsing(fn (Builder $query) => TripBoardColumns::withProgress($query, 'delivery'))
            ->columns([...\App\Filament\Tables\TripList::columns(), ...collect([
                \App\Filament\Shared\Trips\TripActions::stageColumn(),

                TripBoardColumns::status('delivery'),

                TripBoardColumns::progress('delivery'),

                // Partner hub by truck: "Received by Baguio · 2 missing" (Scan app · Receive truck).
                TextColumn::make('hub_received')
                    ->label('Hub received')
                    ->badge()
                    ->color(fn ($state) => str_contains((string) $state, 'missing') ? 'danger' : (str_contains((string) $state, 'Received') ? 'success' : 'warning'))
                    ->visible(fn () => \App\Support\Shipping\TruckReceive::ready())
                    ->getStateUsing(function ($record) {
                        $r = \App\Models\Shipping\TruckReceipt::with('hub:id,hub_name')->where('deliverylog_id', $record->id)->get();

                        return $r->isEmpty() ? null : $r->map(fn ($x) => $x->finished_at
                            ? 'Received by '.($x->hub?->hub_name ?? 'hub').($x->missing ? ' · '.$x->missing.' missing' : '')
                            : ($x->hub?->hub_name ?? 'Hub').' receiving…')->join(' / ');
                    }),

                TextColumn::make('truck_id')
                    ->label('Truck')
                    ->searchable(query: function ($query, $search) {
                        return $query->whereHas('truck', function ($q) use ($search) {
                            $q->where('plate_no', 'like', "%{$search}%");
                        });
                    })
                    ->sortable()
                    ->getStateUsing(function ($record) {
                        // board 62: a trip that goes with a sea shipment's truck
                        if (in_array((int) $record->id, \App\Support\Shipping\SeaTrucks::riderIdsCached(), true)) {
                            $s = \App\Support\Shipping\Shipments::forTrip((int) $record->id);

                            return 'Goes with '.$s?->code.($record->truck ? ' · '.$record->truck->plate_no : '');
                        }

                        return $record->truck ? $record->truck->plate_no : 'Truck not assigned';
                    }),
                TextColumn::make('vicheletype')
                    ->label('Vichele Type/Size')
                    ->getStateUsing(function ($record) {
                        return $record->truck ? $record->truck->category : ' ';
                    }),
                TextColumn::make('trip_day')
                    ->toggleable(isToggledHiddenByDefault: true)
                    ->numeric()
                    ->sortable(),
                TextColumn::make('logistichub.hub_name')
                    ->toggleable(isToggledHiddenByDefault: true)
                    ->label('Logistic Hub/Location'),
                TextColumn::make('Total Invoices')
                    ->label('Total Invoices')
                    ->badge()
                    ->color('danger')
                    ->getStateUsing(function ($record) {
                        return $record->tripinvoices()->count();
                    }),
                TextColumn::make('Total Loaded')
                    ->badge()
                    ->color('success')
                    ->label('Total Loaded')
                    ->getStateUsing(function ($record) {
                        return $record->tripinvoices()->whereHas('invoice', function ($query) {
                            $query->where('is_loaded', 1);
                        })->count();
                    }),
                TextColumn::make('Verified Invoices')
                    ->label('Invoices Verified')
                    ->badge()
                    ->toggleable(isToggledHiddenByDefault: true)
                    ->color('info')
                    ->getStateUsing(function ($record) {
                        return $record->tripinvoices()->whereHas('invoice', function ($query) {
                            $query->where('is_verified', 1);
                        })->count();
                        // return $record->tripinvoices->invoices->where('is_verified', 1)->count();
                    }),
                TextColumn::make('City')
                    ->label('City')
                    ->separator(',')
                    ->color('primary')
                    ->listWithLineBreaks()
                    ->limitList(3)
                    ->expandableLimitedList()
                    ->getStateUsing(function ($record) {
                        // only the distinct places, straight from the database (a trip can hold thousands of boxes)
                        return DB::table('tripinvoices')
                            ->join('invoices', 'invoices.id', '=', 'tripinvoices.invoice_id')
                            ->where('tripinvoices.deliverylog_id', $record->id)
                            ->whereNotNull('invoices.receiver_city')->where('invoices.receiver_city', '!=', '')
                            ->distinct()->orderBy('invoices.receiver_city')->pluck('invoices.receiver_city');
                        //   ->implode(" , ");
                    }),
                TextColumn::make('Province')
                    ->label('Province')
                    ->separator(',')
                    ->color('primary')
                    ->listWithLineBreaks()
                    ->limitList(3)
                    ->expandableLimitedList()
                    ->getStateUsing(function ($record) {
                        // only the distinct places, straight from the database (a trip can hold thousands of boxes)
                        return DB::table('tripinvoices')
                            ->join('invoices', 'invoices.id', '=', 'tripinvoices.invoice_id')
                            ->where('tripinvoices.deliverylog_id', $record->id)
                            ->whereNotNull('invoices.receiver_province')->where('invoices.receiver_province', '!=', '')
                            ->distinct()->orderBy('invoices.receiver_province')->pluck('invoices.receiver_province');
                        //   ->implode(" , ");
                    }),
                IconColumn::make('is_lock')
                    ->label('Lock Status')
                    ->boolean()
                    ->trueIcon(Heroicon::LockClosed)
                    ->falseIcon(Heroicon::LockOpen)
                    ->sortable()
                    ->color(function ($state) {
                        return $state ? 'danger' : 'success';
                    }),

                TextColumn::make('waybill_number')
                    ->label('Waybill No. / Container No.')
                    ->searchable()
                    ->sortable()
                    ->toggleable(isToggledHiddenByDefault: true)
                    ->sortable(),
                TextColumn::make('eta')
                    ->toggleable(isToggledHiddenByDefault: true)
                    ->label('ETA')
                    ->date()
                    ->sortable(),
                TextColumn::make('departure_date')
                    ->toggleable(isToggledHiddenByDefault: true)
                    ->date()
                    ->sortable(),
                TextColumn::make('assigned_to')
                    ->sortable()
                    ->getStateUsing(function ($record) {
                        return Logistichub::where('id', $record->assigned_to)->first()->hub_name;
                    }),
                TextColumn::make('user.full_name')
                    ->label('Created By')
                    ->toggleable(isToggledHiddenByDefault: true)
                    ->sortable(),

                \App\Filament\Shared\Trips\TripActions::openColumn(), // Part 139: no more switch
                TextColumn::make('created_at')
                    ->dateTime()
                    ->sortable()
                    ->toggleable(isToggledHiddenByDefault: true),
                TextColumn::make('updated_at')
                    ->dateTime()
                    ->sortable()
                    ->toggleable(isToggledHiddenByDefault: true),
            ])->map(fn ($c) => $c->toggleable(isToggledHiddenByDefault: true))->all()])
            ->filters([
                ...\App\Filament\Tables\TripList::filters(),
                TripBoardColumns::filter('delivery'),
                SelectFilter::make('assigned_to')
                    ->label('Which hub')
                    ->options(Logistichub::query()->pluck('hub_name', 'id'))
                    ->searchable()
                    ->preload(),
            ])->deferFilters(false)
            ->filtersLayout(\Filament\Tables\Enums\FiltersLayout::AboveContent)->filtersFormColumns(5)
            ->recordActions([
                Action::make('stops')
                    ->label('Stops & loading')
                    ->icon('heroicon-o-map')
                    ->button()
                    ->color('gray')
                    ->url(fn ($record): string => TripStops::getUrl(['trip' => $record->id])),
                Action::make('seaShipment')
                    ->label('Make it a sea shipment')
                    ->icon('heroicon-o-globe-asia-australia')
                    ->button()
                    ->color('info')
                    ->tooltip(fn ($record) => ($record->destination?->hub_name ?? 'This hub').' is reached by sea')
                    ->visible(fn ($record): bool => \App\Support\Shipping\Shipments::ready() && $record->is_active && $record->destination?->is_company
                        && \App\Support\Shipping\Islands::bySea($record->destination) && ! \App\Models\Shipping\SeaShipment::where('deliverylog_id', $record->id)->exists())
                    ->url(fn ($record): string => \App\Filament\Pages\SeaShipments::getUrl(['trip' => $record->id])),
                Action::make('fuel')
                    ->label('Fuel')
                    ->icon('heroicon-o-beaker')
                    ->button()
                    ->color('gray')
                    ->visible(fn (): bool => \App\Support\Fuel\Fuel::ready())
                    ->url(fn ($record): string => TripFuel::getUrl(['trip' => $record->id])),
                ActionGroup::make([
                    Action::make('locktrip')
                        ->requiresConfirmation()
                        ->label(function ($record) {
                            return $record->is_lock ? 'Unlock Trip' : 'Lock Trip';
                        })
                        ->color('info')
                        ->icon(function ($record) {
                            return $record->is_lock ? Heroicon::LockOpen : Heroicon::LockClosed;
                        })
                        // locking is on the Trip page (when ready); here a super admin can only unlock
                        ->hidden(function ($record) {
                            return ! $record->is_lock || ! Auth::user()->hasRole('super_admin');
                        })
                        ->action(function ($record) {
                            $record->update([
                                'is_lock' => ! $record->is_lock,
                            ]);

                            Notification::make()
                                ->title($record->is_lock ? 'Trip Locked Successfully' : 'Trip Unlocked Successfully')
                                ->success()
                                ->send();
                        }),
                    \App\Filament\Shared\Trips\TripActions::release(),
                    \App\Filament\Shared\Trips\TripActions::reopen(), // Part 139
                    \App\Filament\Shared\Trips\TripActions::crew(),
                    \App\Filament\Shared\Trips\TripActions::deleteEmpty(), // Part 114
                    EditAction::make()
                        ->label('Edit')
                        ->icon(Heroicon::PencilSquare)
                        ->hidden(function ($record) {
                            return $record->is_lock;
                        }),

                ]),
                \App\Filament\Tables\TripList::details(),
            ], position: RecordActionsPosition::AfterColumns)
            ->toolbarActions([
                BulkActionGroup::make([
                    //    DeleteBulkAction::make(),

                ]),
            ]);
    }
}
DISPATCH_FILE_END_1

# ---------------------------------------------------------------- app/Filament/Shared/Trips/TripActions.php
mkdir -p 'app/Filament/Shared/Trips'
cat > 'app/Filament/Shared/Trips/TripActions.php' <<'DISPATCH_FILE_END_2'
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
                $nl ? \Filament\Forms\Components\Toggle::make('unload_unscanned')->label('They are still in the warehouse: take them off this trip (back on the floor)')->default(true)
                    ->helperText('Off: they stay on this closed trip and show as “Trip over, not loaded” in Inventory › Why on floor.') : null,
                // Part 132 (board 161): the boxes with no result
                ($nr = \App\Support\Trips\CloseCheck::noResult($record)->count()) ? \Filament\Forms\Components\Radio::make('leftover')
                    ->label('⚠ '.$nr.' '.str('box')->plural($nr).' loaded with no result (not delivered, not tried). What happened to them?')
                    ->options(['return' => '↩ Return them all to the warehouse (back to their sections; scan them at Return boxes when they arrive)',
                        'move' => '➜ Move them to another trip (still loaded)', 'keep' => '✋ Keep the trip open (ask the driver first)'])
                    ->default('return')->required()->live() : null,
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
                $back = $left === 'return' ? \App\Support\Trips\CloseCheck::returnAll($record, $by) : 0;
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
}
DISPATCH_FILE_END_2

# ---------------------------------------------------------------- app/Filament/Warehouse/Resources/Deliverylogs/Tables/DeliverylogsTable.php
mkdir -p 'app/Filament/Warehouse/Resources/Deliverylogs/Tables'
cat > 'app/Filament/Warehouse/Resources/Deliverylogs/Tables/DeliverylogsTable.php' <<'DISPATCH_FILE_END_3'
<?php

namespace App\Filament\Warehouse\Resources\Deliverylogs\Tables;

use App\Filament\Shared\Trips\TripActions;
use App\Filament\Tables\TripBoardColumns;
use App\Filament\Tables\TripList;
use App\Filament\Warehouse\Pages\SeaShipments;
use App\Filament\Warehouse\Pages\TripFuel;
use App\Filament\Warehouse\Pages\TripStops;
use App\Models\Deliverylog;
use App\Models\Logistichub;
use App\Models\Shipping\SeaShipment;
use App\Models\Shipping\TruckReceipt;
use App\Support\Fuel\Fuel;
use App\Support\Shipping\Islands;
use App\Support\Shipping\Shipments;
use App\Support\Shipping\TruckReceive;
use Filament\Actions\Action;
use Filament\Actions\ActionGroup;
use Filament\Actions\BulkActionGroup;
use Filament\Actions\DeleteBulkAction;
use Filament\Actions\EditAction;
use Filament\Notifications\Notification;
use Filament\Support\Icons\Heroicon;
use Filament\Tables\Columns\IconColumn;
use Filament\Tables\Columns\TextColumn;
use Filament\Tables\Columns\ToggleColumn;
use Filament\Tables\Enums\FiltersLayout;
use Filament\Tables\Enums\RecordActionsPosition;
use Filament\Tables\Filters\SelectFilter;
use Filament\Tables\Table;
use Illuminate\Database\Eloquent\Builder;
use Illuminate\Support\Facades\Auth;
use Illuminate\Support\Facades\DB;

class DeliverylogsTable
{
    public static function configure(Table $table): Table
    {
        return $table
            // board 42: one clear row per trip; click a trip for its details on the side
            ->recordUrl(null)
            ->recordAction('details')
            ->defaultSort('created_at', 'desc')
            ->query(Deliverylog::query()->where('logistichub_id', '=', Auth::user()->logistichub_id))
            ->modifyQueryUsing(fn (Builder $query) => TripBoardColumns::withProgress($query, 'delivery'))
            ->columns([...TripList::columns(), ...collect([
                TripActions::stageColumn(),

                TripBoardColumns::status('delivery'),

                TripBoardColumns::progress('delivery'),

                // Partner hub by truck: "Received by Baguio · 2 missing" (Scan app · Receive truck).
                TextColumn::make('hub_received')
                    ->label('Hub received')
                    ->badge()
                    ->color(fn ($state) => str_contains((string) $state, 'missing') ? 'danger' : (str_contains((string) $state, 'Received') ? 'success' : 'warning'))
                    ->visible(fn () => TruckReceive::ready())
                    ->getStateUsing(function ($record) {
                        $r = TruckReceipt::with('hub:id,hub_name')->where('deliverylog_id', $record->id)->get();

                        return $r->isEmpty() ? null : $r->map(fn ($x) => $x->finished_at
                            ? 'Received by '.($x->hub?->hub_name ?? 'hub').($x->missing ? ' · '.$x->missing.' missing' : '')
                            : ($x->hub?->hub_name ?? 'Hub').' receiving…')->join(' / ');
                    }),

                TextColumn::make('truck_id')
                    ->label('Truck')
                    ->searchable(query: function ($query, $search) {
                        return $query->whereHas('truck', function ($q) use ($search) {
                            $q->where('plate_no', 'like', "%{$search}%");
                        });
                    })
                    ->sortable()
                    ->getStateUsing(function ($record) {
                        // board 62: a trip that goes with a sea shipment's truck
                        if (in_array((int) $record->id, \App\Support\Shipping\SeaTrucks::riderIdsCached(), true)) {
                            $s = \App\Support\Shipping\Shipments::forTrip((int) $record->id);

                            return 'Goes with '.$s?->code.($record->truck ? ' · '.$record->truck->plate_no : '');
                        }

                        return $record->truck ? $record->truck->plate_no : 'Truck not assigned';
                    }),
                TextColumn::make('vicheletype')
                    ->label('Vichele Type/Size')
                    ->getStateUsing(function ($record) {
                        return $record->truck ? $record->truck->category : ' ';
                    }),
                TextColumn::make('trip_day')
                    ->toggleable(isToggledHiddenByDefault: true)
                    ->numeric()
                    ->sortable(),
                TextColumn::make('logistichub.hub_name')
                    ->toggleable(isToggledHiddenByDefault: true)
                    ->label('Logistic Hub/Location'),
                TextColumn::make('Total Invoices')
                    ->label('Total Invoices')
                    ->badge()
                    ->color('danger')
                    ->getStateUsing(function ($record) {
                        return $record->tripinvoices()->count();
                    }),
                TextColumn::make('Total Loaded')
                    ->badge()
                    ->color('success')
                    ->label('Total Loaded')
                    ->getStateUsing(function ($record) {
                        return $record->tripinvoices()->whereHas('invoice', function ($query) {
                            $query->where('is_loaded', 1);
                        })->count();
                    }),
                TextColumn::make('Verified Invoices')
                    ->label('Invoices Verified')
                    ->badge()
                    ->toggleable(isToggledHiddenByDefault: true)
                    ->color('info')
                    ->getStateUsing(function ($record) {
                        return $record->tripinvoices()->whereHas('invoice', function ($query) {
                            $query->where('is_verified', 1);
                        })->count();
                        // return $record->tripinvoices->invoices->where('is_verified', 1)->count();
                    }),
                TextColumn::make('City')
                    ->label('City')
                    ->separator(',')
                    ->color('primary')
                    ->listWithLineBreaks()
                    ->limitList(3)
                    ->expandableLimitedList()
                    ->getStateUsing(function ($record) {
                        // only the distinct places, straight from the database (a trip can hold thousands of boxes)
                        return DB::table('tripinvoices')
                            ->join('invoices', 'invoices.id', '=', 'tripinvoices.invoice_id')
                            ->where('tripinvoices.deliverylog_id', $record->id)
                            ->whereNotNull('invoices.receiver_city')->where('invoices.receiver_city', '!=', '')
                            ->distinct()->orderBy('invoices.receiver_city')->pluck('invoices.receiver_city');
                        //   ->implode(" , ");
                    }),
                TextColumn::make('Province')
                    ->label('Province')
                    ->separator(',')
                    ->color('primary')
                    ->listWithLineBreaks()
                    ->limitList(3)
                    ->expandableLimitedList()
                    ->getStateUsing(function ($record) {
                        // only the distinct places, straight from the database (a trip can hold thousands of boxes)
                        return DB::table('tripinvoices')
                            ->join('invoices', 'invoices.id', '=', 'tripinvoices.invoice_id')
                            ->where('tripinvoices.deliverylog_id', $record->id)
                            ->whereNotNull('invoices.receiver_province')->where('invoices.receiver_province', '!=', '')
                            ->distinct()->orderBy('invoices.receiver_province')->pluck('invoices.receiver_province');
                        //   ->implode(" , ");
                    }),
                IconColumn::make('is_lock')
                    ->label('Lock Status')
                    ->boolean()
                    ->trueIcon(Heroicon::LockClosed)
                    ->falseIcon(Heroicon::LockOpen)
                    ->sortable()
                    ->color(function ($state) {
                        return $state ? 'danger' : 'success';
                    }),

                TextColumn::make('waybill_number')
                    ->label('Waybill No. / Container No.')
                    ->searchable()
                    ->sortable()
                    ->toggleable(isToggledHiddenByDefault: true)
                    ->sortable(),
                TextColumn::make('eta')
                    ->toggleable(isToggledHiddenByDefault: true)
                    ->label('ETA')
                    ->date()
                    ->sortable(),
                TextColumn::make('departure_date')
                    ->toggleable(isToggledHiddenByDefault: true)
                    ->date()
                    ->sortable(),
                TextColumn::make('assigned_to')
                    ->sortable()
                    ->getStateUsing(function ($record) {
                        return Logistichub::where('id', $record->assigned_to)->first()->hub_name;
                    }),
                TextColumn::make('user.full_name')
                    ->label('Created By')
                    ->toggleable(isToggledHiddenByDefault: true)
                    ->sortable(),

                \App\Filament\Shared\Trips\TripActions::openColumn(), // Part 139: no more switch
                TextColumn::make('created_at')
                    ->dateTime()
                    ->sortable()
                    ->toggleable(isToggledHiddenByDefault: true),
                TextColumn::make('updated_at')
                    ->dateTime()
                    ->sortable()
                    ->toggleable(isToggledHiddenByDefault: true),
            ])->map(fn ($c) => $c->toggleable(isToggledHiddenByDefault: true))->all()])
            ->filters([
                ...TripList::filters(),
                TripBoardColumns::filter('delivery'),
                SelectFilter::make('assigned_to')
                    ->label('Which hub')
                    ->options(Logistichub::query()->pluck('hub_name', 'id'))
                    ->searchable()
                    ->preload(),
            ])->deferFilters(false)
            ->filtersLayout(FiltersLayout::AboveContent)->filtersFormColumns(5)
            ->recordActions([
                Action::make('stops')
                    ->label('Stops & loading')
                    ->icon('heroicon-o-map')
                    ->button()
                    ->color('gray')
                    ->url(fn ($record): string => TripStops::getUrl(['trip' => $record->id])),
                Action::make('seaShipment')
                    ->label('Make it a sea shipment')
                    ->icon('heroicon-o-globe-asia-australia')
                    ->button()
                    ->color('info')
                    ->tooltip(fn ($record) => ($record->destination?->hub_name ?? 'This hub').' is reached by sea')
                    ->visible(fn ($record): bool => Shipments::ready() && $record->is_active && $record->destination?->is_company
                        && Islands::bySea($record->destination) && ! SeaShipment::where('deliverylog_id', $record->id)->exists())
                    ->url(fn ($record): string => SeaShipments::getUrl(['trip' => $record->id])),
                Action::make('fuel')
                    ->label('Fuel')
                    ->icon('heroicon-o-beaker')
                    ->button()
                    ->color('gray')
                    ->visible(fn (): bool => Fuel::ready())
                    ->url(fn ($record): string => TripFuel::getUrl(['trip' => $record->id])),
                ActionGroup::make([
                    Action::make('locktrip')
                        ->requiresConfirmation()
                        ->label(function ($record) {
                            return $record->is_lock ? 'Unlock Trip' : 'Lock Trip';
                        })
                        ->color('info')
                        ->icon(function ($record) {
                            return $record->is_lock ? Heroicon::LockOpen : Heroicon::LockClosed;
                        })
                        // locking is on the Trip page (when ready); here a super admin can only unlock
                        ->hidden(function ($record) {
                            return ! $record->is_lock || ! Auth::user()->is_admin;
                        })
                        ->action(function ($record) {
                            $record->update([
                                'is_lock' => ! $record->is_lock,
                            ]);

                            Notification::make()
                                ->title($record->is_lock ? 'Trip Locked Successfully' : 'Trip Unlocked Successfully')
                                ->success()
                                ->send();
                        }),
                    TripActions::release(),
                    TripActions::reopen(), // Part 139
                    TripActions::crew(),
                    TripActions::deleteEmpty(), // Part 114
                    EditAction::make()
                        ->label('Edit')
                        ->icon(Heroicon::PencilSquare)
                        ->hidden(function ($record) {
                            return $record->is_lock;
                        }),

                ]),
                TripList::details(),
            ], position: RecordActionsPosition::AfterColumns)
            ->toolbarActions([
                BulkActionGroup::make([
                    //    DeleteBulkAction::make(),

                ]),
            ]);
    }
}
DISPATCH_FILE_END_3

# ---------------------------------------------------------------- app/Filament/Warehouse/Resources/Whdeliverylogs/Tables/WhdeliverylogsTable.php
mkdir -p 'app/Filament/Warehouse/Resources/Whdeliverylogs/Tables'
cat > 'app/Filament/Warehouse/Resources/Whdeliverylogs/Tables/WhdeliverylogsTable.php' <<'DISPATCH_FILE_END_4'
<?php

namespace App\Filament\Warehouse\Resources\Whdeliverylogs\Tables;

use App\Filament\Tables\TripBoardColumns;
use App\Filament\Warehouse\Resources\Whdeliverylogs\TruckHereAction;
use App\Support\Boxes\Crossdock;
use Filament\Actions\Action;
use Filament\Actions\ActionGroup;
use Filament\Actions\BulkActionGroup;
use Filament\Actions\EditAction;
use Filament\Notifications\Notification;
use Filament\Support\Icons\Heroicon;
use Filament\Tables\Columns\TextColumn;
use Filament\Tables\Columns\ToggleColumn;
use Filament\Tables\Enums\RecordActionsPosition;
use Filament\Tables\Filters\SelectFilter;
use Filament\Tables\Table;
use Illuminate\Database\Eloquent\Builder;
use Illuminate\Support\Facades\Auth;
use Illuminate\Support\Facades\DB;

class WhdeliverylogsTable
{
    public static function configure(Table $table): Table
    {
        return $table
            ->modifyQueryUsing(fn (Builder $query) => TripBoardColumns::withProgress(\App\Support\Trips\ScanTrips::limit($query, 'wh_trips'), 'warehouse')) // Part 92: Dev › Hide old trips
            ->columns([
                TextColumn::make('trip_number')
                    ->searchable(),
                TripBoardColumns::status('warehouse'),
                TripBoardColumns::progress('warehouse'),
                TextColumn::make('truck.plate_no')
                    ->numeric()
                    ->sortable(),
                TextColumn::make('warehouse.name')
                    ->label('Warehouse')
                    ->sortable(),
                TextColumn::make('truck_here')
                    ->label('Truck')
                    ->badge()->color('warning')
                    ->getStateUsing(fn ($record) => $record->truck_here ? '🚚 Here, loading' : null)
                    ->visible(fn () => Crossdock::ready()),
                TextColumn::make('Total Invoices')
                    ->label('Total Invoices')
                    ->badge()
                    ->color('danger')
                    ->getStateUsing(function ($record) {
                        return $record->whtripinvoices()->count();
                    }),
                TextColumn::make('Total Load')
                    ->label('Total Load')
                    ->badge()
                    ->color('danger')
                    ->getStateUsing(function ($record) {
                        return $record->whtripinvoices()
                            ->where('is_loaded', true)
                            ->count();
                    }),
                TextColumn::make('City')
                    ->label('City')
                    ->separator(',')
                    ->color('primary')
                    ->listWithLineBreaks()
                    ->limitList(3)
                    ->expandableLimitedList()
                    ->getStateUsing(function ($record) {
                        // only the distinct places, straight from the database (a trip can hold thousands of boxes)
                        return DB::table('whtripinvoices')
                            ->join('invoices', 'invoices.id', '=', 'whtripinvoices.invoice_id')
                            ->where('whtripinvoices.whdeliverylog_id', $record->id)
                            ->whereNotNull('invoices.receiver_city')->where('invoices.receiver_city', '!=', '')
                            ->distinct()->orderBy('invoices.receiver_city')->pluck('invoices.receiver_city');
                        //   ->implode(" , ");
                    }),
                TextColumn::make('Province')
                    ->label('Province')
                    ->separator(',')
                    ->color('primary')
                    ->listWithLineBreaks()
                    ->limitList(3)
                    ->expandableLimitedList()
                    ->getStateUsing(function ($record) {
                        // only the distinct places, straight from the database (a trip can hold thousands of boxes)
                        return DB::table('whtripinvoices')
                            ->join('invoices', 'invoices.id', '=', 'whtripinvoices.invoice_id')
                            ->where('whtripinvoices.whdeliverylog_id', $record->id)
                            ->whereNotNull('invoices.receiver_province')->where('invoices.receiver_province', '!=', '')
                            ->distinct()->orderBy('invoices.receiver_province')->pluck('invoices.receiver_province');
                        //   ->implode(" , ");
                    }),
                TextColumn::make('departure_date')
                    ->date()
                    ->sortable()
                    ->toggleable(isToggledHiddenByDefault: true),
                TextColumn::make('delivery_date')
                    ->date()
                    ->sortable()
                    ->toggleable(isToggledHiddenByDefault: true),
                TextColumn::make('user.full_name')
                    ->numeric()
                    ->toggleable(isToggledHiddenByDefault: true)
                    ->sortable(),
                TextColumn::make('created_at')
                    ->dateTime()
                    ->sortable()
                    ->toggleable(isToggledHiddenByDefault: true),
                TextColumn::make('updated_at')
                    ->dateTime()
                    ->sortable()
                    ->toggleable(isToggledHiddenByDefault: true),
                // Part 139 (board 166): read only; close with Close trip, open again with Open the trip again (panel)
                \Filament\Tables\Columns\TextColumn::make('is_active')->label('Active')->badge()->sortable()
                    ->formatStateUsing(fn ($state) => $state ? 'Open' : 'Closed')->color(fn ($state) => $state ? 'success' : 'gray')
                    ->toggleable(isToggledHiddenByDefault: true),
                ToggleColumn::make('is_lock')
                    ->label('Lock')
                    ->onColor('success')
                    ->offColor('danger')
                    ->sortable()
                    ->toggleable(isToggledHiddenByDefault: true),

            ])
            ->filters([
                TripBoardColumns::filter('warehouse'),
                SelectFilter::make('is_lock')
                    ->label('Is Locked')
                    ->options([
                        1 => 'Yes',
                        0 => 'No',
                    ]),
                SelectFilter::make('is_active')
                    ->label('Is Active')
                    ->options([
                        1 => 'Yes',
                        0 => 'No',
                    ])->default(1),
            ])->deferFilters(false)
            ->recordActions([
                TruckHereAction::make(),
                ActionGroup::make([
                    Action::make('locktrip')
                        ->requiresConfirmation()
                        ->label(function ($record) {
                            return $record->is_lock ? 'Unlock Trip' : 'Lock Trip';
                        })
                        ->color('info')
                        ->icon(function ($record) {
                            return $record->is_lock ? Heroicon::LockOpen : Heroicon::LockClosed;
                        })
                        ->hidden(function ($record) {
                            //  dd(Auth::user()->hasRole('super_admin'));
                            return Auth::user()->is_admin ? false : true;
                        })
                        // Before the truck leaves: customers not complete on it, with a reason for each box left behind.
                        ->schema(fn ($record) => $record->is_lock ? [] : \App\Support\Boxes\TruckSets::reasonFields($record))
                        ->modalWidth(fn ($record) => ! $record->is_lock && \App\Support\Boxes\TruckSets::open($record) ? '3xl' : 'md')
                        ->action(function ($record, array $data) {
                            if (! $record->is_lock) {
                                \App\Support\Boxes\TruckSets::saveReasons($record, $data['why'] ?? []);
                            }
                            $record->update([
                                'is_lock' => ! $record->is_lock,
                            ]);

                            Notification::make()
                                ->title($record->is_lock ? 'Trip Locked Successfully' : 'Trip Unlocked Successfully')
                                ->success()
                                ->send();
                        }),
                    // Part 114c: delete a warehouse trip made by mistake, only while it is empty
                    Action::make('deleteEmptyWhTrip')
                        ->label('Delete trip…')
                        ->icon('heroicon-o-trash')
                        ->color('danger')
                        ->hidden(fn ($record): bool => \App\Support\Trips\TripDelete::whBlocker($record) !== null)
                        ->requiresConfirmation()
                        ->modalHeading(fn ($record): string => 'Delete trip '.$record->trip_number.'?')
                        ->modalDescription('It has no boxes and no status was sent.')
                        ->modalSubmitActionLabel('Yes, delete')
                        ->action(function ($record): void {
                            $no = $record->trip_number;
                            \App\Support\Trips\TripDelete::deleteWh($record, Auth::user())
                                ? Notification::make()->title('Trip '.$no.' deleted')->success()->send()
                                : Notification::make()->title('It is not empty any more')->warning()->send();
                        }),
                    EditAction::make()
                        ->label('Edit')
                        ->icon(Heroicon::PencilSquare)
                        ->hidden(function ($record) {
                            return $record->is_lock;
                        }),
                ]),
            ], position: RecordActionsPosition::BeforeColumns)
            ->toolbarActions([
                // Part 97 (board 132c): one PDF, a short list per trip (places, boxes, a tick box)
                \Filament\Actions\BulkAction::make('printLists')
                    ->label('🖨 Print transfer lists')
                    ->color('warning')
                    ->action(fn (\Illuminate\Support\Collection $records, $livewire) => $livewire->js('window.open('.json_encode(route('transfer.lists', ['ids' => $records->pluck('id')->join(',')])).', "_blank")'))
                    ->deselectRecordsAfterCompletion(),
                BulkActionGroup::make([
                    \App\Filament\Tables\EmptyTripsBulkDelete::make(), // Part 117: empty trips only
                ]),
            ]);
    }
}
DISPATCH_FILE_END_4

# ---------------------------------------------------------------- app/Support/Trips/Reopen.php
mkdir -p 'app/Support/Trips'
cat > 'app/Support/Trips/Reopen.php' <<'DISPATCH_FILE_END_5'
<?php

namespace App\Support\Trips;

use App\Models\Deliverylog;
use App\Models\Tripinvoice;
use App\Models\User;
use App\Support\Activity\Activity;
use App\Support\Transfers\MarkLoaded;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schema;

/**
 * Part 139 (board 166): open a closed delivery trip again (office only), when boxes on it are not delivered.
 * The boxes stay as they are. The truck goes back on the trip when no other open trip uses it; otherwise the trip
 * opens with no truck (Change truck). Saved in Activity with the reason.
 */
class Reopen
{
    public static function can(?User $u, Deliverylog $t): bool
    {
        return MarkLoaded::isOffice($u) && ! $t->is_active && static::notDelivered($t) > 0;
    }

    public static function notDelivered(Deliverylog $t): int
    {
        return Tripinvoice::where('deliverylog_id', $t->id)->where(fn ($q) => $q->where('is_delivered', false)->orWhereNull('is_delivered'))->count();
    }

    /** The open trip using the truck now, if any. */
    public static function truckBusyOn(Deliverylog $t): ?Deliverylog
    {
        return $t->truck_id ? Deliverylog::where('truck_id', $t->truck_id)->where('is_active', true)->whereKeyNot($t->id)->latest('id')->first() : null;
    }

    /** How it was closed: "Dec 24, 10:33 AM by Ana · no Release truck" (from the trip and Activity). */
    public static function closedText(Deliverylog $t): string
    {
        $at = Schema::hasColumn('deliverylogs', 'closed_at') ? $t->closed_at : null;
        $reason = Schema::hasColumn('deliverylogs', 'release_reason') ? $t->release_reason : null;
        $log = Schema::hasTable('activity_logs') ? DB::table('activity_logs')->where('trip_id', $t->id)->where('changes', 'like', '%"Open"%')->latest('id')->first() : null;
        $when = $at ?: $log?->created_at;
        $who = $log?->user_name ?: ($log?->user_id ? User::whereKey($log->user_id)->value('first_name') : null);

        return trim(($when ? 'Closed '.\Illuminate\Support\Carbon::parse($when)->format('M j, g:i A') : 'Closed').($who ? ' by '.$who : '')
            .' · '.($reason ? 'Release truck ('.(\App\Support\TripFlow::RELEASE_REASONS[$reason] ?? $reason).')' : 'no Release truck'));
    }

    public static function run(Deliverylog $t, string $why, ?User $by): string
    {
        $busy = static::truckBusyOn($t);
        DB::transaction(function () use ($t, $busy) {
            $set = ['is_active' => true];
            if (Schema::hasColumn('deliverylogs', 'closed_at')) {
                $set['closed_at'] = null;
            }
            if (Schema::hasColumn('deliverylogs', 'release_reason')) {
                $set['release_reason'] = null;
            }
            if ($t->truck_id && ! $busy) {
                $set['is_current'] = true;
                $t->truck?->update(['is_assigned' => true]);
            } elseif ($busy) {
                $set['truck_id'] = null;
                $set['is_current'] = false;
            }
            $t->update($set);
        });
        Activity::write(['kind' => 'trip', 'action' => 'reopened', 'subject_type' => 'deliverylog', 'subject_id' => $t->id,
            'hub_id' => $t->logistichub_id, 'trip_id' => $t->id, 'label' => 'Trip '.$t->trip_number.' opened again', 'note' => mb_substr($why, 0, 250)], $by?->id);

        return $busy ? 'Opened with no truck: the truck is on trip '.$busy->trip_number.'. Pick a truck with Change truck.' : 'Opened again'.($t->truck_id ? ' with its truck.' : '.');
    }
}
DISPATCH_FILE_END_5

# ---------------------------------------------------------------- tests/Feature/ReopenTripPart139Test.php
mkdir -p 'tests/Feature'
cat > 'tests/Feature/ReopenTripPart139Test.php' <<'DISPATCH_FILE_END_6'
<?php

use App\Filament\Shared\Trips\TripActions;
use App\Models\Deliverylog;
use App\Models\Tripinvoice;
use App\Models\User;
use App\Support\Trips\Reopen;
use Database\Seeders\DemoSeeder;
use Illuminate\Foundation\Testing\RefreshDatabase;

uses(RefreshDatabase::class);

/** Part 139 (board 166): Is Active is read only; Reopen trip (office) for a closed trip with boxes not delivered. */
beforeEach(function () {
    $this->seed(DemoSeeder::class);
    $this->admin = User::where('email', 'admin@example.com')->firstOrFail();
    $this->trip = Deliverylog::whereHas('tripinvoices')->firstOrFail();
    Tripinvoice::where('deliverylog_id', $this->trip->id)->update(['is_delivered' => false]);
    $this->trip->forceFill(['is_active' => false])->saveQuietly();
});

it('lets the office reopen a closed trip with boxes not delivered, and saves why', function () {
    expect(Reopen::can($this->admin, $this->trip))->toBeTrue();
    $this->actingAs($this->admin);
    Reopen::run($this->trip, 'Closed by mistake', $this->admin);
    expect($this->trip->fresh()->is_active)->toBeTrue()
        ->and(DB::table('activity_logs')->where('trip_id', $this->trip->id)->where('action', 'reopened')->value('note'))->toBe('Closed by mistake');
    expect(Reopen::can($this->admin, $this->trip->fresh()))->toBeFalse(); // open now
});

it('opens with no truck when the truck is on another open trip', function () {
    $other = $this->trip->replicate()->fill(['trip_number' => 'ZQ999', 'is_active' => true]);
    $other->saveQuietly();
    if (! $this->trip->truck_id) {
        $this->markTestSkipped('The demo trip has no truck.');
    }
    $msg = Reopen::run($this->trip, 'Closed by mistake', $this->admin);
    expect($this->trip->fresh()->truck_id)->toBeNull()->and($msg)->toContain('ZQ999');
});

it('is not for a crew member, and Is Active is no longer a switch', function () {
    $crew = User::where('is_admin', false)->whereDoesntHave('panelcategory', fn ($q) => $q->where('code', 'adm'))->first();
    if ($crew) {
        expect(Reopen::can($crew, $this->trip))->toBeFalse();
    }
    expect(TripActions::openColumn())->toBeInstanceOf(\Filament\Tables\Columns\TextColumn::class)
        ->and(file_get_contents(app_path('Filament/Warehouse/Resources/Deliverylogs/Tables/DeliverylogsTable.php')))->not->toContain("ToggleColumn::make('is_active')");
});
DISPATCH_FILE_END_6

echo "▶ Clearing caches"
php artisan optimize:clear
php artisan filament:optimize-clear >/dev/null 2>&1 || true   # Part 119: new pages show up
php artisan queue:restart >/dev/null 2>&1 || true   # the worker picks up the new code

echo "▶ Running the tests"
if php artisan list --raw 2>/dev/null | grep -q "^test "; then php artisan test --filter="ReopenTripPart139Test|CloseCheckPart132Test|ActivityPart115Test" || echo "Some tests failed — send the red text for help."; else echo "  (tests skipped: the test tools are not installed here)"; fi

# Part 119: on the server, cache settings, routes, views and Filament again (faster pages). Never on a computer with the test tools.
echo "▶ Caching for speed"
if php artisan list --raw 2>/dev/null | grep -q "^test "; then echo "  (skipped here: only on the server)"; elif [ "${NO_CACHE:-0}" = 1 ]; then echo "  (left off: see above)"; else
  if php artisan optimize >/dev/null 2>&1 && php artisan filament:optimize >/dev/null 2>&1 && php artisan route:list >/dev/null 2>&1; then echo "  ✓ settings, routes, views and Filament cached"
  else php artisan optimize:clear >/dev/null 2>&1 || true; php artisan filament:optimize-clear >/dev/null 2>&1 || true; echo "  ⚠ caching did not work, so it is left off (the system works as before)"; fi
fi

echo
echo "✓ Done. Backup: $BACKUP"
