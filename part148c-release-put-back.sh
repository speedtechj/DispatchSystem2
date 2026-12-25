#!/usr/bin/env bash
#
# Dispatch System — Part 148c: Release takes no box off; put back the ones taken off
# Only the files changed in this step; the rest of your project is left as it is.
#
#   cd /var/www/vhosts/icargoxpress.net/wmsv2.icargoxpress.net   (or your project folder)
#   bash part148c-release-put-back.sh

set -euo pipefail
[ -f artisan ] || { echo "Run this from inside your DispatchSystem project folder (the one with 'artisan')."; exit 1; }

STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP="../DispatchSystem-backup-$STAMP.tar.gz"
echo "▶ Backing up the project to $BACKUP"
tar -czf "$BACKUP" --exclude=vendor --exclude=node_modules --exclude=storage/logs .

echo "▶ Writing 7 files"

# ---------------------------------------------------------------- app/Console/Commands/TripsPutBackReleased.php
mkdir -p 'app/Console/Commands'
cat > 'app/Console/Commands/TripsPutBackReleased.php' <<'DISPATCH_FILE_END_0'
<?php

namespace App\Console\Commands;

use App\Models\Boxes\BoxEvent;
use App\Models\Deliverylog;
use App\Models\User;
use App\Support\Trips\CloseCheck;
use Illuminate\Console\Command;

/**
 * Part 148c: one time, every trip: the loaded boxes the old Release took off ("Returned when the trip closed")
 * go back on their trip, loaded. Boxes delivered or on another open trip since are left as they are.
 * Prints trip numbers and counts only. --dry shows what would happen.
 */
class TripsPutBackReleased extends Command
{
    protected $signature = 'trips:put-back-released {--dry : only show the counts}';

    protected $description = 'Put back on their trip the loaded boxes the old Release took off';

    public function handle(): int
    {
        $by = User::query()->where('is_admin', true)->orderBy('id')->first();
        if (! $by) {
            $this->error('No admin user to write the history with.');

            return self::FAILURE;
        }
        $tripIds = BoxEvent::query()->where('ref_type', 'trip')->where('title', 'Returned when the trip closed')->distinct()->pluck('ref_id');
        $total = 0;
        foreach (Deliverylog::whereIn('id', $tripIds)->orderBy('id')->get() as $t) {
            $n = CloseCheck::returnedByRelease($t)->count();
            if (! $n) {
                continue;
            }
            $done = $this->option('dry') ? $n : CloseCheck::putBack($t, $by);
            $total += $done;
            $this->line('  Trip '.$t->trip_number.': '.$done.' '.($done === 1 ? 'box' : 'boxes').($this->option('dry') ? ' would go back' : ' back on the trip'));
        }
        $this->info(($this->option('dry') ? 'Would put back ' : 'Put back ').$total.' boxes on '.$tripIds->count().' trips checked.');

        return self::SUCCESS;
    }
}
DISPATCH_FILE_END_0

# ---------------------------------------------------------------- app/Filament/Company/Resources/Deliverylogs/Tables/DeliverylogsTable.php
mkdir -p 'app/Filament/Company/Resources/Deliverylogs/Tables'
cat > 'app/Filament/Company/Resources/Deliverylogs/Tables/DeliverylogsTable.php' <<'DISPATCH_FILE_END_1'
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
                    TripActions::putBack(), // Part 148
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
DISPATCH_FILE_END_1

# ---------------------------------------------------------------- app/Filament/Resources/Deliverylogs/Tables/DeliverylogsTable.php
mkdir -p 'app/Filament/Resources/Deliverylogs/Tables'
cat > 'app/Filament/Resources/Deliverylogs/Tables/DeliverylogsTable.php' <<'DISPATCH_FILE_END_2'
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
                    \App\Filament\Shared\Trips\TripActions::putBack(), // Part 148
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
DISPATCH_FILE_END_2

# ---------------------------------------------------------------- app/Filament/Shared/Trips/TripActions.php
mkdir -p 'app/Filament/Shared/Trips'
cat > 'app/Filament/Shared/Trips/TripActions.php' <<'DISPATCH_FILE_END_3'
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
DISPATCH_FILE_END_3

# ---------------------------------------------------------------- app/Filament/Warehouse/Resources/Deliverylogs/Tables/DeliverylogsTable.php
mkdir -p 'app/Filament/Warehouse/Resources/Deliverylogs/Tables'
cat > 'app/Filament/Warehouse/Resources/Deliverylogs/Tables/DeliverylogsTable.php' <<'DISPATCH_FILE_END_4'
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
                    TripActions::putBack(), // Part 148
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
DISPATCH_FILE_END_4

# ---------------------------------------------------------------- app/Support/Trips/CloseCheck.php
mkdir -p 'app/Support/Trips'
cat > 'app/Support/Trips/CloseCheck.php' <<'DISPATCH_FILE_END_5'
<?php

namespace App\Support\Trips;

use Illuminate\Support\Facades\DB;

use App\Models\Deliverylog;
use App\Models\Tripinvoice;
use App\Models\User;
use App\Models\Whdeliverylog;
use App\Models\Whtripinvoice;
use App\Services\TripAssignment;
use App\Support\Activity\Activity;
use App\Support\Boxes\BoxEvents;
use App\Support\Connectors\Recorder;
use Illuminate\Database\Eloquent\Builder;

/**
 * Part 132 (board 161): before a trip is closed, the boxes with no result.
 * Delivery trip: loaded, not delivered, no delivery attempt (not returned: a returned box is off the trip).
 * Warehouse transfer: loaded, not received at the other warehouse.
 */
class CloseCheck
{
    /** Boxes of a delivery trip (or a partner hub's own trip) with no result. */
    public static function noResult(Deliverylog $t): Builder
    {
        return Tripinvoice::query()
            ->where(fn ($q) => $q->where(fn ($w) => $w->where('deliverylog_id', $t->id)->where('is_loaded', true)->where(fn ($x) => $x->whereNull('deliveryloghub_id')->orWhere('deliveryloghub_id', '!=', $t->id)))
                ->orWhere(fn ($w) => $w->where('deliveryloghub_id', $t->id)->where('is_loaded_hub', true)))
            ->where(fn ($q) => $q->where('is_delivered', false)->orWhereNull('is_delivered'))
            ->whereDoesntHave('deliveryAttempts');
    }

    /** ↩ Back to the warehouse (or the hub's own boxes back to the hub): off the trip, waiting for the next one. */
    public static function returnAll(Deliverylog $t, User $by): int
    {
        $n = 0;
        foreach (static::noResult($t)->get() as $row) {
            try {
                (int) $row->deliveryloghub_id === (int) $t->id && (int) $row->deliverylog_id !== (int) $t->id
                    ? app(TripAssignment::class)->returnToHubInventory($row)
                    : app(TripAssignment::class)->returnToInventory($row); // like the driver's return: works on a locked trip too
                BoxEvents::log($row->invoice_id, 'office', 'Returned when the trip closed', ['user' => $by, 'result' => 'warn',
                    'detail' => 'Trip '.$t->trip_number.': no result, back to the warehouse', 'ref_type' => 'trip', 'ref_id' => $t->id]);
                $n++;
            } catch (\DomainException) {
                // delivered or locked meanwhile: left as it is
            }
        }
        static::note($t, $by, $n.' boxes with no result returned');

        return $n;
    }

    /** ➜ To another open trip (same place), still loaded. */
    public static function moveAll(Deliverylog $t, Deliverylog $to, User $by): int
    {
        $n = 0;
        foreach (static::noResult($t)->get() as $row) {
            $hubRow = (int) $row->deliveryloghub_id === (int) $t->id && (int) $row->deliverylog_id !== (int) $t->id;
            $row->forceFill($hubRow ? ['deliveryloghub_id' => $to->id] : ['deliverylog_id' => $to->id])->save();
            BoxEvents::log($row->invoice_id, 'office', 'Moved when the trip closed', ['user' => $by, 'result' => 'info',
                'detail' => 'Trip '.$t->trip_number.' → Trip '.$to->trip_number, 'ref_type' => 'trip', 'ref_id' => $to->id]);
            $n++;
        }
        static::note($t, $by, $n.' boxes with no result moved to Trip '.$to->trip_number);

        return $n;
    }

    /** Open trips the boxes can move to: same hub, same destination, not this one. */
    public static function moveTargets(Deliverylog $t): array
    {
        return Deliverylog::query()->where('is_active', true)->where('id', '!=', $t->id)
            ->where('logistichub_id', $t->logistichub_id)
            ->where(fn ($q) => $t->assigned_to ? $q->where('assigned_to', $t->assigned_to) : $q->whereNull('assigned_to')->orWhereColumn('assigned_to', 'logistichub_id'))
            ->latest('id')->limit(50)->get()->mapWithKeys(fn ($d) => [$d->id => 'Trip '.$d->trip_number.($d->departure_date ? ' · '.$d->departure_date->format('M j') : '')])->all();
    }

    // ------------------------------------------------------------------ warehouse transfers

    public static function notReceived(Whdeliverylog $t): Builder
    {
        return Whtripinvoice::query()->where('whdeliverylog_id', $t->id)->where('is_loaded', true)
            ->where(fn ($q) => $q->where('is_unloaded', false)->orWhereNull('is_unloaded'));
    }

    /** ↩ Back to the sending warehouse: off the transfer (the box never left); a waiting In transit is not sent. */
    public static function backToSender(Whdeliverylog $t, User $by): int
    {
        $n = 0;
        foreach (static::notReceived($t)->get() as $row) {
            Recorder::cancelWaiting('whload:'.$row->id);
            BoxEvents::log($row->invoice_id, 'office', 'Back to the warehouse', ['user' => $by, 'result' => 'warn',
                'detail' => 'Transfer '.$t->trip_number.' closed: the box never left', 'ref_type' => 'whtrip', 'ref_id' => $t->id]);
            $row->delete();
            $n++;
        }
        static::note($t, $by, $n.' boxes back to the sending warehouse');

        return $n;
    }

    /** ⚠ Missing: they stay on the closed transfer, so Warehouse transfers › Missing lists them. */
    public static function reportMissing(Whdeliverylog $t, User $by): int
    {
        $rows = static::notReceived($t)->get();
        foreach ($rows as $row) {
            BoxEvents::log($row->invoice_id, 'office', 'Missing on transfer', ['user' => $by, 'result' => 'bad',
                'detail' => 'Transfer '.$t->trip_number.' closed: loaded, never received', 'ref_type' => 'whtrip', 'ref_id' => $t->id]);
        }
        static::note($t, $by, $rows->count().' boxes reported missing');

        return $rows->count();
    }

    /**
     * Part 148: boxes the old Release took off this trip ("Returned when the trip closed") that can go back on it:
     * not delivered since, not on another open trip, not already on this trip.
     * @return \Illuminate\Support\Collection<int, \App\Models\Invoice>
     */
    public static function returnedByRelease(Deliverylog $t): \Illuminate\Support\Collection
    {
        $ids = \App\Models\Boxes\BoxEvent::query()->where('ref_type', 'trip')->where('ref_id', $t->id)
            ->where('title', 'Returned when the trip closed')->pluck('invoice_id')->unique()->all();
        if (! $ids) {
            return collect();
        }

        return \App\Models\Invoice::query()->whereIn('id', $ids)
            ->where(fn ($q) => $q->where('is_delivered', false)->orWhereNull('is_delivered'))
            ->whereDoesntHave('tripInvoices', fn ($r) => $r->where('deliverylog_id', $t->id)
                ->orWhereHas('deliverylog', fn ($d) => $d->where('is_active', true)))
            ->get(['id', 'invoice']);
    }

    /** Part 148: put them back on the trip, loaded, as they were before the Release. */
    public static function putBack(Deliverylog $t, User $by): int
    {
        $n = 0;
        foreach (static::returnedByRelease($t) as $inv) {
            DB::transaction(function () use ($t, $inv, $by, &$n) {
                Tripinvoice::create(['deliverylog_id' => $t->id, 'logistichub_id' => $t->assigned_to, 'invoice' => $inv->invoice, 'invoice_id' => $inv->id, 'is_loaded' => true]);
                \App\Models\Invoice::whereKey($inv->id)->update(['is_assigned' => true, 'is_returned' => false]);
                BoxEvents::log($inv->id, 'office', 'Put back on the trip', ['user' => $by, 'result' => 'ok',
                    'detail' => 'Trip '.$t->trip_number.': taken off by Release by mistake, back on the trip (loaded)', 'ref_type' => 'trip', 'ref_id' => $t->id]);
                $n++;
            });
        }
        if ($n) {
            static::note($t, $by, $n.' boxes put back on the trip (taken off by Release)');
        }

        return $n;
    }

    protected static function note(Deliverylog|Whdeliverylog $t, User $by, string $what): void
    {
        try {
            Activity::write(['kind' => 'trip', 'action' => 'close_check', 'subject_type' => $t instanceof Whdeliverylog ? 'warehouse trip' : 'delivery trip',
                'subject_id' => $t->id, 'label' => 'Trip '.$t->trip_number, 'note' => $what], $by->id);
        } catch (\Throwable $e) {
            report($e);
        }
    }
}
DISPATCH_FILE_END_5

# ---------------------------------------------------------------- tests/Feature/CloseCheckPart132Test.php
mkdir -p 'tests/Feature'
cat > 'tests/Feature/CloseCheckPart132Test.php' <<'DISPATCH_FILE_END_6'
<?php

use App\Filament\Tables\TripBoxes;
use App\Filament\Warehouse\Resources\Whdeliverylogs\Pages\ListWhdeliverylogs;
use App\Models\Deliverylog;
use App\Models\Invoice;
use App\Models\Tripinvoice;
use App\Models\User;
use App\Models\Whdeliverylog;
use App\Models\Whtripinvoice;
use App\Support\Trips\CloseCheck;
use Database\Seeders\DemoSeeder;
use Filament\Facades\Filament;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Livewire\Livewire;

uses(RefreshDatabase::class);

/** Part 132 (board 161): boxes with no result — the tab, the tile, and what happens when the trip is closed. */
beforeEach(function () {
    $this->seed(DemoSeeder::class);
    $this->admin = User::where('email', 'admin@example.com')->firstOrFail();
    $this->trip = Deliverylog::whereHas('tripinvoices', null, '>=', 2)->firstOrFail();
    $this->trip->forceFill(['is_lock' => false, 'is_active' => true])->saveQuietly();
    Tripinvoice::where('deliverylog_id', $this->trip->id)->update(['is_loaded' => true, 'is_delivered' => false]);
    $this->rows = Tripinvoice::where('deliverylog_id', $this->trip->id)->whereDoesntHave('deliveryAttempts')->get();
});

it('counts the boxes with no result in the tile', function () {
    $tile = collect(TripBoxes::tiles($this->trip))->firstWhere('l', 'No result');
    expect($tile['v'])->toBe(CloseCheck::noResult($this->trip)->count())->and($tile['v'])->toBeGreaterThan(0);
});

it('returns them all to the warehouse, or moves them to another trip', function () {
    // the demo has one trip: a second one to move to (a copy of it)
    $other = $this->trip->replicate();
    $other->forceFill(['trip_number' => $this->trip->trip_number.'-B', 'is_active' => true])->saveQuietly();
    $first = $this->rows->first();
    $n = CloseCheck::noResult($this->trip)->count();

    expect(CloseCheck::moveAll($this->trip, $other, $this->admin))->toBe($n)
        ->and((int) $first->fresh()->deliverylog_id)->toBe($other->id);

    Tripinvoice::whereIn('id', $this->rows->pluck('id'))->update(['deliverylog_id' => $this->trip->id]);
    expect(CloseCheck::returnAll($this->trip, $this->admin))->toBe($n)
        ->and(Tripinvoice::find($first->id))->toBeNull()
        ->and((bool) Invoice::find($first->invoice_id)->is_returned)->toBeTrue();
});

it('transfer: back to the sending warehouse, or missing, when it is closed', function () {
    Filament::setCurrentPanel(Filament::getPanel('warehouse'));
    $u = User::where('email', 'warehouse@example.com')->firstOrFail();
    $this->actingAs($u);
    $wt = Whdeliverylog::firstOrFail();
    $wt->forceFill(['is_active' => true, 'user_whid' => $u->warehouse_id])->saveQuietly();
    Whtripinvoice::where('whdeliverylog_id', $wt->id)->update(['is_loaded' => true, 'is_unloaded' => false]);
    $n = Whtripinvoice::where('whdeliverylog_id', $wt->id)->count();

    Livewire::test(ListWhdeliverylogs::class)->call('closeTripWhy', $wt->id, 'never left', 'back');
    expect(Whtripinvoice::where('whdeliverylog_id', $wt->id)->count())->toBe(0)
        ->and((bool) $wt->fresh()->is_active)->toBeFalse()
        ->and($n)->toBeGreaterThan(0);
});

it('Part 148: Release never offers to take loaded boxes off, and Put back returns the ones taken off before', function () {
    $src = file_get_contents(app_path('Filament/Shared/Trips/TripActions.php'));
    expect($src)->toContain("->default('stay')")->not->toContain("'return' => '↩ Return them all")
        ->and($src)->toContain("take them off this trip (back on the floor)')->default(false)");

    $first = $this->rows->first();
    $n = CloseCheck::returnAll($this->trip, $this->admin); // what the old Release did
    expect($n)->toBeGreaterThan(0)->and(Tripinvoice::find($first->id))->toBeNull()
        ->and(CloseCheck::returnedByRelease($this->trip)->count())->toBe($n);

    expect(CloseCheck::putBack($this->trip, $this->admin))->toBe($n)
        ->and(Tripinvoice::where('deliverylog_id', $this->trip->id)->where('invoice_id', $first->invoice_id)->value('is_loaded'))->toBeTruthy()
        ->and((bool) Invoice::find($first->invoice_id)->is_returned)->toBeFalse()
        ->and(CloseCheck::returnedByRelease($this->trip)->count())->toBe(0);
});

it('Part 148c: the one-time command puts back every box the old Release took off', function () {
    $first = $this->rows->first();
    $n = CloseCheck::returnAll($this->trip, $this->admin);
    $this->artisan('trips:put-back-released', ['--dry' => true])->assertSuccessful();
    expect(Tripinvoice::where('deliverylog_id', $this->trip->id)->where('invoice_id', $first->invoice_id)->exists())->toBeFalse();
    $this->artisan('trips:put-back-released')->assertSuccessful();
    expect(Tripinvoice::where('deliverylog_id', $this->trip->id)->count())->toBeGreaterThanOrEqual($n)
        ->and(CloseCheck::returnedByRelease($this->trip)->count())->toBe(0);
});
DISPATCH_FILE_END_6

echo "▶ Clearing caches"
php artisan optimize:clear
php artisan filament:optimize-clear >/dev/null 2>&1 || true   # Part 119: new pages show up
php artisan queue:restart >/dev/null 2>&1 || true   # the worker picks up the new code

echo "▶ Running the tests"
if php artisan list --raw 2>/dev/null | grep -q "^test "; then php artisan test --filter="CloseCheckPart132Test|ReopenTripPart139Test" || echo "Some tests failed — send the red text for help."; else echo "  (tests skipped: the test tools are not installed here)"; fi

echo "▶ Putting back the boxes the old Release took off their trips (one time, server only)"
if php artisan list --raw 2>/dev/null | grep -q "^test "; then echo "  (skipped here: only on the server)"; else php artisan trips:put-back-released || echo "  ⚠ could not put them back: send me the text above"; fi

# Part 119: on the server, cache settings, routes, views and Filament again (faster pages). Never on a computer with the test tools.
echo "▶ Caching for speed"
if php artisan list --raw 2>/dev/null | grep -q "^test "; then echo "  (skipped here: only on the server)"; elif [ "${NO_CACHE:-0}" = 1 ]; then echo "  (left off: see above)"; else
  if php artisan optimize >/dev/null 2>&1 && php artisan filament:optimize >/dev/null 2>&1 && php artisan route:list >/dev/null 2>&1; then echo "  ✓ settings, routes, views and Filament cached"
  else php artisan optimize:clear >/dev/null 2>&1 || true; php artisan filament:optimize-clear >/dev/null 2>&1 || true; echo "  ⚠ caching did not work, so it is left off (the system works as before)"; fi
fi

echo
echo "✓ Done. Backup: $BACKUP"
