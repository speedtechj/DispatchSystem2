#!/usr/bin/env bash
#
# Dispatch System — Part 132b: close a trip (test fix)
# Only the files changed in this step; the rest of your project is left as it is.
#
#   cd /var/www/vhosts/icargoxpress.net/wmsv2.icargoxpress.net   (or your project folder)
#   bash part132b-close-check.sh

set -euo pipefail
[ -f artisan ] || { echo "Run this from inside your DispatchSystem project folder (the one with 'artisan')."; exit 1; }

STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP="../DispatchSystem-backup-$STAMP.tar.gz"
echo "▶ Backing up the project to $BACKUP"
tar -czf "$BACKUP" --exclude=vendor --exclude=node_modules --exclude=storage/logs .

echo "▶ Writing 6 files"

# ---------------------------------------------------------------- app/Filament/Shared/Trips/TripActions.php
mkdir -p 'app/Filament/Shared/Trips'
cat > 'app/Filament/Shared/Trips/TripActions.php' <<'DISPATCH_FILE_END_0'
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
}
DISPATCH_FILE_END_0

# ---------------------------------------------------------------- app/Filament/Tables/TripBoxes.php
mkdir -p 'app/Filament/Tables'
cat > 'app/Filament/Tables/TripBoxes.php' <<'DISPATCH_FILE_END_1'
<?php

namespace App\Filament\Tables;

use App\Models\Deliverylog;
use App\Models\Invoice;
use App\Models\Tripinvoice;
use Filament\Actions\BulkAction;
use Filament\Notifications\Notification;
use Filament\Schemas\Components\Tabs\Tab;
use Illuminate\Database\Eloquent\Builder;
use Illuminate\Support\Collection;

/**
 * Boxes on this trip (board 44b): All / Loaded / Not loaded / Delivered / Problems tabs, bulk priority,
 * and the tiles at the top of Edit trip. Shared by the Admin, Warehouse and Partner hub panels.
 */
class TripBoxes
{
    public const TITLE = 'Boxes on this trip';

    /** @param  string  $loaded  is_loaded (warehouse trips) or is_loaded_hub (a partner hub's own trips) */
    public static function tabs(string $loaded = 'is_loaded', ?\Closure $base = null): array
    {
        $problem = fn (Builder $q) => $q->where(fn ($w) => $w->whereHas('invoiceissue')->orWhereHas('deliveryAttempts'));
        $q = [
            'all' => ['All', fn (Builder $b) => $b],
            'loaded' => ['Loaded', fn (Builder $b) => $b->where($loaded, true)],
            'not_loaded' => ['Not loaded', fn (Builder $b) => $b->where(fn ($w) => $w->where($loaded, false)->orWhereNull($loaded))],
            'delivered' => ['Delivered', fn (Builder $b) => $b->where('is_delivered', true)],
            // Part 132 (board 161): loaded, not delivered, no delivery attempt
            'no_result' => ['No result', fn (Builder $b) => $b->where($loaded, true)->where(fn ($w) => $w->where('is_delivered', false)->orWhereNull('is_delivered'))->whereDoesntHave('deliveryAttempts')],
            'problems' => ['Problems', $problem],
        ];

        return collect($q)->mapWithKeys(fn ($v, $k) => [$k => Tab::make($v[0])
            ->badge($base ? fn () => $v[1]($base())->count() : null)
            ->badgeColor($k === 'problems' ? 'danger' : ($k === 'no_result' ? 'warning' : 'gray'))
            ->modifyQueryUsing(fn (Builder $query) => $v[1]($query))])->all();
    }

    /** Mark the selected boxes as priority, or take priority off. */
    public static function priority(bool $on): BulkAction
    {
        return BulkAction::make($on ? 'bulkPriority' : 'bulkUnpriority')
            ->label($on ? 'Mark as priority' : 'Take off priority')
            ->icon($on ? 'heroicon-o-star' : 'heroicon-o-minus-circle')
            ->color($on ? 'warning' : 'gray')
            ->requiresConfirmation()
            ->modalHeading(fn (Collection $records) => ($on ? 'Mark ' : 'Take priority off ').$records->count().' box'.($records->count() === 1 ? '' : 'es').($on ? ' as priority?' : '?'))
            ->action(function (Collection $records) use ($on) {
                Invoice::whereIn('id', $records->pluck('invoice_id')->filter())->update(['is_priority' => $on]);
                Notification::make()->title($records->count().' box'.($records->count() === 1 ? '' : 'es').($on ? ' marked as priority' : ' taken off priority'))->success()->send();
            })
            ->deselectRecordsAfterCompletion();
    }

    /** @return list<array{l: string, v: int|string, tone: string}> */
    public static function tiles(Deliverylog $trip, bool $hub = false): array
    {
        $rows = $hub ? Tripinvoice::where('deliveryloghub_id', $trip->id) : Tripinvoice::where('deliverylog_id', $trip->id);
        $loadedCol = $hub ? 'is_loaded_hub' : 'is_loaded';
        $total = (clone $rows)->count();
        $loaded = (clone $rows)->where($loadedCol, true)->count();
        $done = (clone $rows)->where('is_delivered', true)->count();
        $tried = (clone $rows)->where(fn ($w) => $w->where('is_delivered', false)->orWhereNull('is_delivered'))->whereHas('deliveryAttempts')->count();
        $prio = Invoice::whereIn('id', (clone $rows)->select('invoice_id'))->where('is_priority', true)->count();
        $none = (clone $rows)->where($loadedCol, true)->where(fn ($w) => $w->where('is_delivered', false)->orWhereNull('is_delivered'))->whereDoesntHave('deliveryAttempts')->count(); // Part 132

        return [
            ['l' => 'Boxes', 'v' => $total, 'tone' => 'ink'],
            ['l' => 'Loaded', 'v' => $loaded.($total ? ' / '.$total : ''), 'tone' => $total && $loaded === $total ? 'ok' : 'ink'],
            ['l' => 'Delivered', 'v' => $done, 'tone' => $done ? 'ok' : 'ink'],
            ['l' => 'Not delivered', 'v' => $tried, 'tone' => $tried ? 'bad' : 'ink'],
            ['l' => 'No result', 'v' => $none, 'tone' => $none && $trip->taken_at ? 'warn' : 'ink'],
            ['l' => 'Priority', 'v' => $prio, 'tone' => $prio ? 'warn' : 'ink'],
        ];
    }
}
DISPATCH_FILE_END_1

# ---------------------------------------------------------------- app/Filament/Warehouse/Resources/Whdeliverylogs/Pages/ListWhdeliverylogs.php
mkdir -p 'app/Filament/Warehouse/Resources/Whdeliverylogs/Pages'
cat > 'app/Filament/Warehouse/Resources/Whdeliverylogs/Pages/ListWhdeliverylogs.php' <<'DISPATCH_FILE_END_2'
<?php

namespace App\Filament\Warehouse\Resources\Whdeliverylogs\Pages;

use App\Filament\Shared\Widgets\TripBoard;
use App\Filament\Warehouse\Resources\Whdeliverylogs\WhdeliverylogResource;
use App\Models\Warehouse;
use App\Models\Whdeliverylog;
use App\Models\Whtripinvoice;
use App\Support\Transfers\TransferPrint;
use App\Support\Transfers\Transfers;
use Filament\Actions\Action;
use Filament\Actions\CreateAction;
use Filament\Notifications\Notification;
use Filament\Resources\Pages\ListRecords;
use Filament\Schemas\Components\EmbeddedTable;
use Filament\Schemas\Components\RenderHook;
use Filament\Schemas\Components\Tabs\Tab;
use Filament\Schemas\Components\View;
use Filament\Schemas\Schema;
use Filament\View\PanelsRenderHook;
use Illuminate\Database\Eloquent\Builder;
use Illuminate\Support\Facades\Auth;
use Illuminate\Support\Facades\Log;
use Livewire\Attributes\Url;

/**
 * Part 97 (boards 132, 132b panel): Warehouse transfers. The strip, tabs (All open · Loading · On the way ·
 * Receiving · Done), one clean row per trip, and a panel for one trip on the right. The old table: “Old table”.
 */
class ListWhdeliverylogs extends ListRecords
{
    protected static string $resource = WhdeliverylogResource::class;

    protected ?string $heading = 'Warehouse transfers';

    /** Part 97c (board 132): rows (the new list) or table (the old table). */
    #[Url]
    public string $show = 'rows';

    #[Url]
    public string $tab = 'open';

    #[Url(as: 'trip')]
    public ?int $open = null;

    public bool $charts = false;

    public bool $allPlaces = false;

    #[Url]
    public string $find = '';

    #[Url]
    public ?int $to = null;

    /** @var list<int> trips ticked on the Board (Print transfer lists) */
    public array $picked = [];

    protected function getHeaderActions(): array
    {
        return [
            CreateAction::make()
                ->label('＋ New transfer trip')
                ->icon(null),
        ];
    }

    /** The charts of before, under "📊 Show charts". */
    protected function getHeaderWidgets(): array
    {
        return $this->charts ? [TripBoard::make(['kind' => 'warehouse', 'resource' => WhdeliverylogResource::class])] : [];
    }

    public function getWidgetData(): array
    {
        return ['activeCard' => data_get($this->tableFilters, 'board.value')];
    }

    public function content(Schema $schema): Schema
    {
        $wh = (int) Auth::user()?->warehouse_id;

        return $schema->components([
            View::make('filament.transfers.list')->viewData(function () use ($wh) {
                $rows = $this->show === 'table' ? collect() : Transfers::listFor($wh, $this->tab, $this->find);

                return [
                    'show' => $this->show === 'table' ? 'table' : 'rows',
                    'tab' => $this->tab,
                    'charts' => $this->charts,
                    'open' => $this->open,
                    // Part 97e: kept 1 minute, so clicking a trip does not count everything again
                    'sum' => \Illuminate\Support\Facades\Cache::remember('transfers.sum.'.$wh, 60, fn () => Transfers::summary($wh)),
                    'counts' => \Illuminate\Support\Facades\Cache::remember('transfers.tabs.'.$wh, 60, fn () => Transfers::tabCounts($wh)),
                    'rows' => $rows,
                    'places' => Transfers::placesFor($rows->pluck('id')->all()),
                    'panel' => $this->panelData(),
                ];
            }),
            // the old table (tabs + table): under “Old table”; otherwise on the page but hidden (its actions keep working)
            \Filament\Schemas\Components\Group::make([
                $this->getTabsContentComponent(),
                RenderHook::make(PanelsRenderHook::RESOURCE_PAGES_LIST_RECORDS_TABLE_BEFORE),
                EmbeddedTable::make(),
                RenderHook::make(PanelsRenderHook::RESOURCE_PAGES_LIST_RECORDS_TABLE_AFTER),
            ])->extraAttributes(fn () => $this->show === 'table' ? [] : ['style' => 'display: none']),
        ]);
    }

    /** List view: tabs in place of the "Is Active" filter. */
    public function getTabs(): array
    {
        $tab = fn (string $label, string $stage) => Tab::make($label)->modifyQueryUsing(fn (Builder $query) => Transfers::scope($query, $stage)) // Part 97b: by the name $query
            ->badge(fn () => Transfers::scope(Whdeliverylog::query()->where('user_whid', Auth::user()?->warehouse_id), $stage)->count());

        return [
            'all' => Tab::make('All'),
            'open' => $tab('All open', 'open'),
            'loading' => $tab('Loading', 'loading'),
            'road' => $tab('On the way', 'road'),
            'receiving' => $tab('Receiving', 'receiving'),
            'late' => $tab('Late', 'late'),
            'done' => $tab('Done', 'done'),
        ];
    }

    /** “All” first: the table filters (Is Active…) work as before. */
    public function getDefaultActiveTab(): string|int|null
    {
        return 'all';
    }

    // ------------------------------------------------------------------ the panel

    protected function trip(?int $id): ?Whdeliverylog
    {
        $t = $id ? Transfers::find($id) : null;

        return Transfers::canSee(Auth::user(), $t) ? $t : null;
    }

    protected function panelData(): ?array
    {
        $t = $this->trip($this->open);
        if (! $t) {
            return null;
        }

        return [
            'trip' => $t, 'stage' => Transfers::stage($t), 'late' => Transfers::lateText($t), 'driver' => Transfers::driver($t),
            'times' => Transfers::times($t), 'missing' => Transfers::missing($t), 'places' => Transfers::places($t),
            'allPlaces' => $this->allPlaces, 'editUrl' => WhdeliverylogResource::getUrl('edit', ['record' => $t->id]),
        ];
    }

    public function openTrip(int $id): void
    {
        $this->open = $this->trip($id)?->id;
        $this->allPlaces = false;
    }

    public function closePanel(): void
    {
        $this->open = null;
    }

    protected function row(int $id): ?Whtripinvoice
    {
        $row = Whtripinvoice::find($id);

        return $row && $this->trip((int) $row->whdeliverylog_id) ? $row : null;
    }

    public function markReceived(int $rowId): void
    {
        if ($row = $this->row($rowId)) {
            Transfers::markReceived($row, Auth::user());
            Notification::make()->title('Received')->body('Written in the box history.')->success()->send();
        }
    }

    public function stillOnTruck(int $rowId): void
    {
        if ($row = $this->row($rowId)) {
            Transfers::stillOnTruck($row, Auth::user());
            Notification::make()->title('Noted: still on the truck')->body('Written in the box history.')->send();
        }
    }

    public function reportMissing(int $rowId): void
    {
        if ($row = $this->row($rowId)) {
            Transfers::reportMissing($row, Auth::user());
            Notification::make()->title('Reported missing')->body('Written in the box history.')->warning()->send();
        }
    }

    /** Part 114c: delete an empty warehouse trip from the panel. */
    public function deleteEmpty(int $id): void
    {
        if (($t = $this->trip($id)) && ($row = Whdeliverylog::whereKey($t->id)->first())) {
            $no = $row->trip_number;
            if (\App\Support\Trips\TripDelete::deleteWh($row, Auth::user())) {
                $this->open = null;
                Notification::make()->title('Trip '.$no.' deleted')->success()->send();
            } else {
                Notification::make()->title('It is not empty any more')->warning()->send();
            }
        }
    }

    public function toggleLock(int $id): void
    {
        if ($t = $this->trip($id)) {
            Whdeliverylog::whereKey($t->id)->first()?->update(['is_lock' => ! $t->is_lock]);
            Notification::make()->title(($t->is_lock ? 'Trip '.$t->trip_number.' unlocked' : 'Trip '.$t->trip_number.' locked'))->success()->send();
        }
    }

    public function reopenTrip(int $id): void
    {
        if ($t = $this->trip($id)) {
            Whdeliverylog::whereKey($t->id)->first()?->update(['is_active' => true]);
            Notification::make()->title('Trip open again')->success()->send();
        }
    }

    /**
     * Part 103e: the panel covers the page, so a modal opened over it could not be closed (it hung).
     * Close the panel first, open the modal, and open the panel again after the modal.
     */
    public ?int $backTo = null;

    public function ask(string $action, int $trip): void
    {
        if (! in_array($action, ['lockTrip', 'closeTrip', 'reopenTrip'], true) || ! $this->trip($trip)) {
            return;
        }
        $this->backTo = $trip;
        $this->open = null;
        $this->mountAction($action, ['trip' => $trip]);
    }

    /** After the modal (done or cancelled), the panel of that trip comes back. */
    protected function afterActionCalled(Action $action): void
    {
        $this->panelBack();
    }

    #[\Filament\Support\Components\Attributes\Exposed]
    public function unmountAction(bool | string | null $cancelParentActions = null): void
    {
        parent::unmountAction($cancelParentActions);
        $this->panelBack();
    }

    protected function panelBack(): void
    {
        if ($this->backTo && ! count($this->mountedActions ?? [])) {
            [$this->open, $this->backTo] = [$this->backTo, null];
        }
    }

    /** Part 103f: Close the trip from the question inside the panel (why is required). */
    public function closeTripWhy(int $id, string $why, string $leftover = 'missing'): void
    {
        $why = trim($why);
        if ($why === '') {
            Notification::make()->title('Say why first')->warning()->send();

            return;
        }
        if ($t = $this->trip($id)) {
            if ($leftover === 'look') {
                return;
            }
            $row = Whdeliverylog::findOrFail($t->id);
            // Part 132 (board 161): the boxes loaded, not received
            $leftover === 'back' ? \App\Support\Trips\CloseCheck::backToSender($row, Auth::user()) : \App\Support\Trips\CloseCheck::reportMissing($row, Auth::user());
            $row->update(['is_active' => false]);
            Log::info('Transfer trip closed', ['trip' => $t->trip_number, 'by' => Auth::id(), 'why' => $why, 'leftover' => $leftover]);
            Notification::make()->title('Trip '.$t->trip_number.' closed')->success()->send();
        }
    }

    /** Part 103d: Lock / Unlock with a Filament modal (no wire:confirm, which did not open from the panel). */
    public function lockTripAction(): Action
    {
        return Action::make('lockTrip')
            ->requiresConfirmation()
            ->modalHeading(fn (array $arguments) => ($this->trip((int) ($arguments['trip'] ?? 0))?->is_lock ? 'Unlock' : 'Lock').' trip '.$this->trip((int) ($arguments['trip'] ?? 0))?->trip_number.'?')
            ->modalDescription(fn (array $arguments) => $this->trip((int) ($arguments['trip'] ?? 0))?->is_lock
                ? 'Boxes can be added or removed again.' : 'No more boxes can be added or removed.')
            ->modalSubmitActionLabel(fn (array $arguments) => $this->trip((int) ($arguments['trip'] ?? 0))?->is_lock ? 'Yes, unlock' : 'Yes, lock')
            ->action(fn (array $arguments) => $this->toggleLock((int) ($arguments['trip'] ?? 0)));
    }

    /** Part 128 (board 159): 🚚 Truck left, from the row (asks first). */
    public function truckLeftAction(): Action
    {
        $t = fn (array $arguments) => $this->trip((int) ($arguments['trip'] ?? 0));

        return Action::make('truckLeft')
            ->requiresConfirmation()
            ->modalHeading(fn (array $arguments) => 'Trip '.$t($arguments)?->trip_number.' · truck left for '.($t($arguments)?->warehouse?->name ?? 'the other warehouse').'?')
            ->modalDescription(function (array $arguments) use ($t) {
                $trip = $t($arguments);
                $loaded = $trip ? Whtripinvoice::where('whdeliverylog_id', $trip->id)->where('is_loaded', true)->count() : 0;
                $not = $trip ? Whtripinvoice::where('whdeliverylog_id', $trip->id)->where(fn ($q) => $q->where('is_loaded', false)->orWhereNull('is_loaded'))->count() : 0;

                return $loaded.' boxes loaded. The trip shows On the way and the consolidators get “In transit to provincial hub” for them.'
                    .($not ? ' ⚠ '.$not.' '.\Illuminate\Support\Str::plural('box', $not).' not loaded yet stay behind (Remove them, or load them first).' : '');
            })
            ->modalSubmitActionLabel('🚚 Truck left')
            ->action(fn (array $arguments) => $this->truckLeft((int) ($arguments['trip'] ?? 0)));
    }

    public function truckLeft(int $id): void
    {
        $t = $this->trip($id);
        if ($t && \App\Support\Transfers\TruckLeft::mark(Whdeliverylog::findOrFail($t->id), Auth::user(), 'button')) {
            \Illuminate\Support\Facades\Cache::forget('transfers.tabs.'.Auth::user()?->warehouse_id);
            Notification::make()->title('Trip '.$t->trip_number.' · on the way')->success()->send();
        }
    }

    /** Pressed by mistake: back to Loading (only before anything is received; waiting statuses are not sent). */
    public function notLeft(int $id): void
    {
        $t = $this->trip($id);
        if ($t && \App\Support\Transfers\TruckLeft::undo(Whdeliverylog::findOrFail($t->id))) {
            \Illuminate\Support\Facades\Cache::forget('transfers.tabs.'.Auth::user()?->warehouse_id);
            Notification::make()->title('Trip '.$t->trip_number.' · back to Loading')->success()->send();
        }
    }

    /** Part 103d: Open the trip again, with a Filament modal. */
    public function reopenTripAction(): Action
    {
        return Action::make('reopenTrip')
            ->requiresConfirmation()
            ->modalHeading(fn (array $arguments) => 'Open trip '.$this->trip((int) ($arguments['trip'] ?? 0))?->trip_number.' again?')
            ->modalSubmitActionLabel('Yes, open it')
            ->action(fn (array $arguments) => $this->reopenTrip((int) ($arguments['trip'] ?? 0)));
    }

    /** 🖨 Print: box receipts in parts, or the transfer list (board 132c). */
    public function printPartsAction(): Action
    {
        return Action::make('printParts')
            ->modalHeading(fn (array $arguments) => 'Print · Trip '.$this->trip((int) ($arguments['trip'] ?? 0))?->trip_number)
            ->modalWidth('2xl')->modalSubmitAction(false)->modalCancelActionLabel('Close')
            ->modalContent(fn (array $arguments) => ($t = $this->trip((int) ($arguments['trip'] ?? 0)))
                ? view('filament.transfers.print-window', TransferPrint::windowData($t)) : null);
    }

    /** Close the trip: asks first, with why (it hides the trip from the open list). */
    public function closeTripAction(): Action
    {
        return Action::make('closeTrip')
            ->modalHeading(fn (array $arguments) => 'Close trip '.$this->trip((int) ($arguments['trip'] ?? 0))?->trip_number.'?')
            ->modalDescription(function (array $arguments) {
                $t = $this->trip((int) ($arguments['trip'] ?? 0));
                $left = $t ? (int) $t->boxes_total - (int) $t->boxes_done : 0;

                return ($left ? $left.' '.str('box')->plural($left).' not received yet. ' : '').'Closing hides the trip from the open list.';
            })
            ->schema(fn (array $arguments) => array_filter([
                ($nr = ($w = Whdeliverylog::find((int) ($arguments['trip'] ?? 0))) ? \App\Support\Trips\CloseCheck::notReceived($w)->count() : 0)
                    ? \Filament\Forms\Components\Radio::make('leftover')->label('⚠ '.$nr.' loaded, not received. What happened to them?') // Part 132
                        ->options(['missing' => '⚠ Report them missing', 'back' => '↩ Back to the sending warehouse (they never left)'])->default('missing')->required() : null,
                \Filament\Forms\Components\TextInput::make('why')->label('Why')->required()->maxLength(200),
            ]))
            ->modalSubmitActionLabel('Close the trip')->color('danger')
            ->action(function (array $data, array $arguments): void {
                if ($t = $this->trip((int) ($arguments['trip'] ?? 0))) {
                    $row = Whdeliverylog::findOrFail($t->id);
                    ($data['leftover'] ?? 'missing') === 'back' ? \App\Support\Trips\CloseCheck::backToSender($row, Auth::user()) : \App\Support\Trips\CloseCheck::reportMissing($row, Auth::user());
                    $row->update(['is_active' => false]);
                    Log::info('Transfer trip closed', ['trip' => $t->trip_number, 'by' => Auth::id(), 'why' => $data['why']]);
                    Notification::make()->title('Trip '.$t->trip_number.' closed')->success()->send();
                }
            });
    }
}
DISPATCH_FILE_END_2

# ---------------------------------------------------------------- app/Support/Trips/CloseCheck.php
mkdir -p 'app/Support/Trips'
cat > 'app/Support/Trips/CloseCheck.php' <<'DISPATCH_FILE_END_3'
<?php

namespace App\Support\Trips;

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
DISPATCH_FILE_END_3

# ---------------------------------------------------------------- resources/views/filament/transfers/panel.blade.php
mkdir -p 'resources/views/filament/transfers'
cat > 'resources/views/filament/transfers/panel.blade.php' <<'DISPATCH_FILE_END_4'
{{-- Part 97 (board 132b): one transfer trip, on the right --}}
@php
    $pill = fn ($t, $bg, $fg) => '<span style="padding:3px 9px;border-radius:999px;background:'.$bg.';color:'.$fg.';font-weight:700;font-size:12.5px;white-space:nowrap">'.e($t).'</span>';
    $stageName = ['loading' => 'Loading', 'road' => 'On the way', 'receiving' => 'Receiving', 'done' => 'Done', 'closed' => 'Closed', 'empty' => 'No boxes'][$stage] ?? $stage;
    $step = fn ($title, $sub, $color) => '<div style="display:grid;grid-template-columns:16px 1fr;gap:.6rem"><span style="width:13px;height:13px;border-radius:50%;background:'.$color.';margin-top:.2rem"></span><span><b style="font-size:.92rem">'.e($title).'</b><br><small style="color:#5b6b78">'.e($sub).'</small></span></div>';
    $btn = 'padding:.5rem .8rem;border-radius:.6rem;font-weight:700;font-size:.88rem;text-align:center;box-shadow:0 0 0 1px rgb(127 140 150 / .35);background:#fff';
@endphp
<div wire:key="panel-{{ $trip->id }}" style="position: fixed; inset: 0; z-index: 35; display: flex; justify-content: flex-end">
    <div wire:click="closePanel" style="position: absolute; inset: 0; background: rgb(14 36 51 / .35)"></div>
    <aside x-data="{ ask: null, why: '', leftover: 'missing' }" style="position: relative; width: min(36rem, 100%); height: 100%; overflow-y: auto; background: #fff; color: #0e2433; padding: 1.3rem; display: flex; flex-direction: column; gap: 1rem; box-shadow: -20px 0 50px rgb(0 0 0 / .2)">
        <span style="display: flex; justify-content: space-between; align-items: flex-start">
            <span><b style="font-size: 1.35rem">Trip {{ $trip->trip_number }} → {{ $trip->warehouse?->name }}</b><br>
                <small style="color: #5b6b78">{{ $trip->truck?->plate_no ?? 'No truck' }}{{ $driver ? ' · '.\App\Support\People\People::name($driver) : '' }} · made by {{ $trip->user?->first_name ?? '—' }}</small></span>
            <button type="button" wire:click="closePanel" style="font-size: 1.3rem; color: #5b6b78" aria-label="Close">✕</button>
        </span>
        <span style="display: flex; gap: .4rem; flex-wrap: wrap">
            {!! $pill($stageName, '#fff4c6', '#8a6100') !!}
            @if ($late){!! $pill($late, '#fdecea', '#c0392b') !!}@endif
            @if ($trip->is_lock){!! $pill('Locked', '#eef1f4', '#0e2433') !!}@endif
        </span>
        <div style="display: grid; grid-template-columns: repeat(3, 1fr); gap: .6rem; text-align: center">
            <div style="padding: .6rem; border-radius: .8rem; background: #f5f6f8"><b style="font-size: 1.4rem">{{ number_format($trip->boxes_loaded) }}</b><br><small style="color: #5b6b78">loaded of {{ number_format($trip->boxes_total) }}</small></div>
            <div style="padding: .6rem; border-radius: .8rem; background: #e8f6ee"><b style="font-size: 1.4rem; color: #1f8a5b">{{ number_format($trip->boxes_done) }}</b><br><small style="color: #5b6b78">received</small></div>
            <div style="padding: .6rem; border-radius: .8rem; background: {{ $missing->isNotEmpty() ? '#fdecea' : '#f5f6f8' }}"><b style="font-size: 1.4rem; {{ $missing->isNotEmpty() ? 'color:#c0392b' : '' }}">{{ $missing->isNotEmpty() ? number_format($trip->boxes_loaded - $trip->boxes_done) : 0 }}</b><br><small style="color: #5b6b78">not received</small></div>
        </div>

        <div style="display: flex; flex-direction: column; gap: .6rem"><b style="font-size: .75rem; color: #5b6b78; letter-spacing: .04em">JOURNEY</b>
            {!! $step('Loaded at '.($trip->user_whid ? (\App\Models\Warehouse::whereKey($trip->user_whid)->value('name') ?? 'the warehouse') : 'the warehouse'),
                $times['first_load'] ? $times['first_load']->format('M j g:i A').' – '.$times['last_load']?->format('g:i A').' · '.$trip->boxes_loaded.' of '.$trip->boxes_total : 'Not loaded yet', $trip->boxes_loaded ? '#1f8a5b' : '#c9d1d8') !!}
            {!! $step('Leaves', ($trip->departure_date?->format('M j, Y') ?? '—').' · due '.($trip->delivery_date?->format('M j, Y') ?? '—'), $trip->boxes_loaded && $trip->boxes_loaded == $trip->boxes_total ? '#1f8a5b' : '#c9d1d8') !!}
            {!! $step('Arrived at '.$trip->warehouse?->name, $times['first_in'] ? $times['first_in']->format('M j g:i A').($late ? ' · '.$late : '') : 'Not yet', $times['first_in'] ? ($late ? '#c0392b' : '#1f8a5b') : '#c9d1d8') !!}
            {!! $step('Receiving', $trip->boxes_done.' of '.$trip->boxes_total.' scanned'.($times['last_in'] ? ' · last scan '.$times['last_in']->format('M j g:i A') : ''), $trip->boxes_total && $trip->boxes_done == $trip->boxes_total ? '#1f8a5b' : '#c9d1d8') !!}
        </div>

        @if ($missing->isNotEmpty())
            <div style="padding: .8rem; border-radius: .9rem; background: #fdecea; display: flex; flex-direction: column; gap: .6rem">
                <b style="color: #c0392b">{{ $trip->boxes_loaded - $trip->boxes_done }} {{ str('box')->plural($trip->boxes_loaded - $trip->boxes_done) }} not received yet</b>
                @foreach ($missing as $m)
                    <div wire:key="miss-{{ $m->id }}" style="display: flex; flex-direction: column; gap: .35rem; padding-top: .4rem; border-top: 1px solid rgb(192 57 43 / .15)">
                        <span style="display: flex; justify-content: space-between; gap: .5rem"><span><b>{{ $m->invoice?->invoice }}</b> · {{ $m->invoice?->receiver_name }} · {{ \Illuminate\Support\Str::title(\Illuminate\Support\Str::lower((string) $m->invoice?->receiver_city)) }}</span>
                            <a href="{{ \App\Filament\Warehouse\Pages\BoxHistory::getUrl(['code' => $m->invoice?->invoice, 'box' => $m->invoice_id]) }}" target="_blank" style="color: #1d6fb8; font-weight: 700; white-space: nowrap">Box history ›</a></span>
                        <small style="color: #5b6b78">Loaded {{ $m->loaded_at ? \Illuminate\Support\Carbon::parse($m->loaded_at)->format('M j g:i A') : '—' }}{{ ($n = \App\Support\Transfers\Transfers::name($m->loaded_by)) ? ' by '.$n : '' }} · not scanned at {{ $trip->warehouse?->name }}</small>
                        <span style="display: flex; gap: .35rem; flex-wrap: wrap">
                            <button type="button" wire:click="markReceived({{ $m->id }})" wire:confirm="Mark {{ $m->invoice?->invoice }} as received at {{ $trip->warehouse?->name }}?" style="{{ $btn }}; background: #0e2433; color: #fff; box-shadow: none">✓ Found it · received</button>
                            <button type="button" wire:click="stillOnTruck({{ $m->id }})" style="{{ $btn }}">Still on the truck</button>
                            <button type="button" wire:click="reportMissing({{ $m->id }})" wire:confirm="Report {{ $m->invoice?->invoice }} as missing? It is written in the box history." style="{{ $btn }}; color: #c0392b">Report missing</button>
                        </span>
                    </div>
                @endforeach
            </div>
        @endif

        @if ($places->isNotEmpty())
            <div style="display: flex; flex-direction: column; gap: .4rem"><b style="font-size: .75rem; color: #5b6b78; letter-spacing: .04em">RECEIVED BY PLACE · {{ $places->count() }}</b>
                @foreach ($places->take($allPlaces ? 200 : 6) as $city => $n)
                    <div style="display: grid; grid-template-columns: 8rem 1fr 4rem; gap: .5rem; align-items: center; font-size: .88rem">
                        <span>{{ $city }}</span>
                        <span style="height: 7px; border-radius: 99px; background: #eef1f4; overflow: hidden"><span style="display: block; height: 100%; width: {{ $n['total'] ? floor($n['done'] / $n['total'] * 100) : 0 }}%; background: {{ $n['done'] === $n['total'] ? '#1f8a5b' : '#b88a00' }}"></span></span>
                        <span style="text-align: right; color: #5b6b78">{{ $n['done'] }}/{{ $n['total'] }}</span>
                    </div>
                @endforeach
                @if ($places->count() > 6 && ! $allPlaces)<button type="button" wire:click="$set('allPlaces', true)" style="align-self: flex-start; color: #1d6fb8; font-weight: 700; font-size: .88rem">+ {{ $places->count() - 6 }} places ›</button>@endif
            </div>
        @endif

        <div style="display: grid; grid-template-columns: repeat(4, 1fr); gap: .5rem; margin-top: auto">
            <a href="{{ $editUrl }}" style="{{ $btn }}; background: #0e2433; color: #fff; box-shadow: none">✎ Edit</a>
            <a href="{{ route('transfer.print', $trip->id) }}" target="_blank" rel="noopener" style="{{ $btn }}">🖨 Print</a>
            @if ($tel = \App\Support\Transfers\Transfers::tel($driver))<a href="{{ $tel }}" style="{{ $btn }}">📞 {{ \Illuminate\Support\Str::before(\App\Support\People\People::name($driver), ' ') }}</a>@else<span style="{{ $btn }}; opacity: .45">📞 —</span>@endif
            <button type="button" x-on:click="ask = ask === 'lock' ? null : 'lock'" style="{{ $btn }}">{{ $trip->is_lock ? '🔓 Unlock…' : '🔒 Lock…' }}</button>
        </div>
        {{-- Part 128 (board 159): the truck left / not yet --}}
        @if (\App\Support\Transfers\TruckLeft::ready() && $trip->is_active && (int) $trip->boxes_done === 0 && (int) $trip->boxes_loaded > 0)
            @if (! $trip->left_at)
                <button type="button" x-on:click="ask = ask === 'left' ? null : 'left'" style="{{ $btn }}; background: #0e2433; color: #fff; box-shadow: none">🚚 Truck left…</button>
                <div x-show="ask === 'left'" x-cloak style="display: flex; flex-direction: column; gap: .6rem; padding: .9rem; border-radius: .9rem; background: #f4f6f8">
                    <b>Trip {{ $trip->trip_number }} · truck left?</b>
                    <small style="color: #5b6b78">{{ (int) $trip->boxes_loaded }} boxes loaded: On the way, and the consolidators get “In transit to provincial hub”.@if ((int) $trip->boxes_loaded < (int) $trip->boxes_total) ⚠ {{ (int) $trip->boxes_total - (int) $trip->boxes_loaded }} not loaded stay behind.@endif</small>
                    <span style="display: flex; gap: .5rem; justify-content: flex-end"><button type="button" x-on:click="ask = null" style="{{ $btn }}">Cancel</button>
                        <button type="button" wire:click="truckLeft({{ $trip->id }})" x-on:click="ask = null" wire:loading.attr="disabled" style="{{ $btn }}; background: #0e2433; color: #fff; box-shadow: none">🚚 Truck left</button></span>
                </div>
            @else
                <small style="color: #5b6b78">🚚 Left {{ $trip->left_at->format('M j g:i A') }}@if ($trip->left_by) · {{ \App\Models\User::find($trip->left_by)?->first_name }}@endif · <button type="button" wire:click="notLeft({{ $trip->id }})" style="text-decoration: underline">Not left yet</button></small>
            @endif
        @endif
        @if ($trip->is_active)
            <button type="button" x-on:click="ask = ask === 'close' ? null : 'close'" style="{{ $btn }}; color: #c0392b">Close the trip…</button>
        @else
            <button type="button" x-on:click="ask = ask === 'reopen' ? null : 'reopen'" style="{{ $btn }}">Open the trip again…</button>
        @endif
        {{-- Part 114c: delete an empty trip (hidden when it has anything) --}}
        @php($row = \App\Models\Whdeliverylog::find($trip->id))
        @if ($row && \App\Support\Trips\TripDelete::whBlocker($row) === null)
            <button type="button" x-on:click="ask = ask === 'delete' ? null : 'delete'" style="{{ $btn }}; color: #c0392b">🗑 Delete trip…</button>
            <div x-show="ask === 'delete'" x-cloak style="display: flex; flex-direction: column; gap: .6rem; padding: .9rem; border-radius: .9rem; background: #fdecea">
                <b>Delete trip {{ $trip->trip_number }}?</b>
                <small style="color: #5b6b78">It has no boxes and no status was sent.</small>
                <span style="display: flex; gap: .5rem; justify-content: flex-end"><button type="button" x-on:click="ask = null" style="{{ $btn }}">Cancel</button>
                    <button type="button" wire:click="deleteEmpty({{ $trip->id }})" x-on:click="ask = null" style="{{ $btn }}; background: #c0392b; color: #fff; box-shadow: none">Yes, delete</button></span>
            </div>
        @endif
        {{-- Part 103f: the question is asked inside the panel (a modal over the panel hung) --}}
        <div x-show="ask === 'lock'" x-cloak style="display: flex; flex-direction: column; gap: .6rem; padding: .9rem; border-radius: .9rem; background: #f4f6f8">
            <b>{{ $trip->is_lock ? 'Unlock' : 'Lock' }} trip {{ $trip->trip_number }}?</b>
            <small style="color: #5b6b78">{{ $trip->is_lock ? 'Boxes can be added or removed again.' : 'No more boxes can be added or removed.' }}</small>
            <span style="display: flex; gap: .5rem; justify-content: flex-end"><button type="button" x-on:click="ask = null" style="{{ $btn }}">Cancel</button>
                <button type="button" wire:click="toggleLock({{ $trip->id }})" x-on:click="ask = null" wire:loading.attr="disabled" style="{{ $btn }}; background: #0e2433; color: #fff; box-shadow: none">{{ $trip->is_lock ? 'Yes, unlock' : 'Yes, lock' }}</button></span>
        </div>
        @if ($trip->is_active)
            @php($left = (int) $trip->boxes_total - (int) $trip->boxes_done)
            <div x-show="ask === 'close'" x-cloak style="display: flex; flex-direction: column; gap: .6rem; padding: .9rem; border-radius: .9rem; background: #fdecea">
                <b>Close trip {{ $trip->trip_number }}?</b>
                <small style="color: #5b6b78">{{ $left ? $left.' '.str('box')->plural($left).' not received yet. ' : '' }}Closing hides the trip from the open list.</small>
                {{-- Part 132 (board 161): loaded but not received --}}
                @php($nr = \App\Support\Trips\CloseCheck::notReceived(\App\Models\Whdeliverylog::find($trip->id))->count())
                @if ($nr)
                    <b style="font-size: .9rem">⚠ {{ $nr }} {{ str('box')->plural($nr) }} loaded, not received. What happened to them?</b>
                    @foreach (['look' => ['🔎 Still on the truck: look again', 'Do not close yet. Scan them at Receive transfer when found.'], 'missing' => ['⚠ Report them missing', 'Close; they go to Missing and the office follows up.'], 'back' => ['↩ Back to the sending warehouse', 'They never left: off this transfer, back on the floor.']] as $k => [$t1, $t2])
                        <label style="display: flex; gap: .55rem; align-items: flex-start; padding: .5rem .6rem; border-radius: .6rem; background: #fff; cursor: pointer"><input type="radio" value="{{ $k }}" x-model="leftover" style="margin-top: .25rem"><span><b style="font-size: .88rem">{{ $t1 }}</b><br><small style="color: #5b6b78">{{ $t2 }}</small></span></label>
                    @endforeach
                @endif
                <input type="text" x-model="why" maxlength="200" placeholder="Why (required)" x-show="leftover !== 'look' || {{ $nr ? 'false' : 'true' }}" style="padding: .55rem .7rem; border-radius: .6rem; border: 1px solid #dde3e8; color: #0e2433; background: #fff">
                <span style="display: flex; gap: .5rem; justify-content: flex-end"><button type="button" x-on:click="ask = null" style="{{ $btn }}">Cancel</button>
                    <button type="button" x-show="leftover === 'look' && {{ $nr ? 'true' : 'false' }}" x-on:click="ask = null" style="{{ $btn }}; background: #0e2433; color: #fff; box-shadow: none">Keep it open</button>
                    <button type="button" x-show="leftover !== 'look' || {{ $nr ? 'false' : 'true' }}" x-bind:disabled="! why.trim()" x-bind:class="! why.trim() ? 'opacity-50' : ''" x-on:click="$wire.closeTripWhy({{ $trip->id }}, why, leftover); ask = null; why = ''" style="{{ $btn }}; background: #c0392b; color: #fff; box-shadow: none">Close the trip</button></span>
            </div>
        @else
            <div x-show="ask === 'reopen'" x-cloak style="display: flex; flex-direction: column; gap: .6rem; padding: .9rem; border-radius: .9rem; background: #f4f6f8">
                <b>Open trip {{ $trip->trip_number }} again?</b>
                <span style="display: flex; gap: .5rem; justify-content: flex-end"><button type="button" x-on:click="ask = null" style="{{ $btn }}">Cancel</button>
                    <button type="button" wire:click="reopenTrip({{ $trip->id }})" x-on:click="ask = null" style="{{ $btn }}; background: #0e2433; color: #fff; box-shadow: none">Yes, open it</button></span>
            </div>
        @endif
        <small style="color: #5b6b78">Lock and Close ask first.</small>
    </aside>
</div>
DISPATCH_FILE_END_4

# ---------------------------------------------------------------- tests/Feature/CloseCheckPart132Test.php
mkdir -p 'tests/Feature'
cat > 'tests/Feature/CloseCheckPart132Test.php' <<'DISPATCH_FILE_END_5'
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
DISPATCH_FILE_END_5

echo "▶ Clearing caches"
php artisan optimize:clear
php artisan filament:optimize-clear >/dev/null 2>&1 || true   # Part 119: new pages show up
php artisan queue:restart >/dev/null 2>&1 || true   # the worker picks up the new code

echo "▶ Running the tests"
if php artisan list --raw 2>/dev/null | grep -q "^test "; then php artisan test --filter="CloseCheckPart132Test|TripFormsTest|TransfersPart97Test|TripLock|StaleTrips" || echo "Some tests failed — send the red text for help."; else echo "  (tests skipped: the test tools are not installed here)"; fi

# Part 119: on the server, cache settings, routes, views and Filament again (faster pages). Never on a computer with the test tools.
echo "▶ Caching for speed"
if php artisan list --raw 2>/dev/null | grep -q "^test "; then echo "  (skipped here: only on the server)"; elif [ "${NO_CACHE:-0}" = 1 ]; then echo "  (left off: see above)"; else
  if php artisan optimize >/dev/null 2>&1 && php artisan filament:optimize >/dev/null 2>&1 && php artisan route:list >/dev/null 2>&1; then echo "  ✓ settings, routes, views and Filament cached"
  else php artisan optimize:clear >/dev/null 2>&1 || true; php artisan filament:optimize-clear >/dev/null 2>&1 || true; echo "  ⚠ caching did not work, so it is left off (the system works as before)"; fi
fi

echo
echo "✓ Done. Backup: $BACKUP"
