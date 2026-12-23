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

    /** Part 128b: the panel opens on the "Truck left?" question (from the row button). */
    public bool $askLeft = false;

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
        $this->askLeft = false;
    }

    /** Part 128b: the row's 🚚 Truck left opens the trip panel on its question (the panel's own buttons, no modal). */
    public function askTruckLeft(int $id): void
    {
        $this->openTrip($id);
        $this->askLeft = (bool) $this->open;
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
        $this->askLeft = false;
        $t = $this->trip($id);
        if (! $t) {
            Notification::make()->title('Trip not found, or not yours')->danger()->send();

            return;
        }
        @set_time_limit(180); // Part 128b: a big trip sends one status per box
        try {
            $done = \App\Support\Transfers\TruckLeft::mark(Whdeliverylog::findOrFail($t->id), Auth::user(), 'button');
        } catch (\Throwable $e) {
            report($e);
            Notification::make()->title('Truck left did not save')->body('Try again. If it happens again, tell the office (it is in the error log).')->danger()->send();

            return;
        }
        \Illuminate\Support\Facades\Cache::forget('transfers.tabs.'.Auth::user()?->warehouse_id);
        $sent = \App\Support\Connectors\Recorder::ready()
            ? \App\Models\Connectors\ConnectorEvent::query()->where('code', 'ds.transfer_out')->whereIn('source', Whtripinvoice::where('whdeliverylog_id', $t->id)->pluck('id')->map(fn ($i) => 'whload:'.$i))->where('state', '!=', 'cancelled')->count() : 0;
        Notification::make()->title($done ? 'Trip '.$t->trip_number.' · on the way' : 'Trip '.$t->trip_number.' had already left')
            ->body($sent ? $sent.' boxes: “In transit to provincial hub” for the consolidators (sent after the 10-minute hold).' : null)->success()->send();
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
