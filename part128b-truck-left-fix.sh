#!/usr/bin/env bash
#
# Dispatch System — Part 128b: Truck left button
# Only the files changed in this step; the rest of your project is left as it is.
#
#   cd /var/www/vhosts/icargoxpress.net/wmsv2.icargoxpress.net   (or your project folder)
#   bash part128b-truck-left-fix.sh

set -euo pipefail
[ -f artisan ] || { echo "Run this from inside your DispatchSystem project folder (the one with 'artisan')."; exit 1; }

STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP="../DispatchSystem-backup-$STAMP.tar.gz"
echo "▶ Backing up the project to $BACKUP"
tar -czf "$BACKUP" --exclude=vendor --exclude=node_modules --exclude=storage/logs .

echo "▶ Writing 4 files"

# ---------------------------------------------------------------- app/Filament/Warehouse/Resources/Whdeliverylogs/Pages/ListWhdeliverylogs.php
mkdir -p 'app/Filament/Warehouse/Resources/Whdeliverylogs/Pages'
cat > 'app/Filament/Warehouse/Resources/Whdeliverylogs/Pages/ListWhdeliverylogs.php' <<'DISPATCH_FILE_END_0'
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
DISPATCH_FILE_END_0

# ---------------------------------------------------------------- resources/views/filament/transfers/list.blade.php
mkdir -p 'resources/views/filament/transfers'
cat > 'resources/views/filament/transfers/list.blade.php' <<'DISPATCH_FILE_END_1'
{{-- Part 97c (board 132): Warehouse transfers — the strip, tabs, one clean row per trip, the panel on the right --}}
@php
    $pill = fn ($t, $bg, $fg) => '<span style="padding:3px 10px;border-radius:999px;background:'.$bg.';color:'.$fg.';font-weight:700;font-size:12.5px;white-space:nowrap">'.e($t).'</span>';
    $box = 'background:#fff;border-radius:1rem;box-shadow:0 0 0 1px rgb(127 140 150 / .25)';
    $stagePill = ['loading' => ['Loading', '#eef1f4', '#5b6b78'], 'road' => ['On the way', '#e6f0fb', '#1d6fb8'], 'receiving' => ['Receiving', '#fff4c6', '#8a6100'], 'done' => ['Done', '#e8f6ee', '#1f8a5b'], 'closed' => ['Closed', '#eef1f4', '#5b6b78'], 'empty' => ['No boxes', '#eef1f4', '#5b6b78']];
@endphp
<div style="display: flex; flex-direction: column; gap: 1rem">
    {{-- the strip --}}
    <div style="{{ $box }}; display: flex; flex-wrap: wrap; gap: 1.6rem; align-items: center; padding: .85rem 1.2rem">
        <span><small style="color: #5b6b78">Received today</small><br><b style="font-size: 1.35rem">{{ number_format($sum['today']) }}</b></span>
        <span><small style="color: #5b6b78">Last 7 days</small><br><b style="font-size: 1.35rem">{{ number_format($sum['week']) }}</b> @if ($sum['weekTo'])<small style="color: #5b6b78">→ {{ $sum['weekTo'] }}</small>@endif</span>
        <span><small style="color: #5b6b78">Late</small><br><b style="font-size: 1.35rem; {{ $sum['late'] ? 'color:#c0392b' : '' }}">{{ $sum['late'] }} {{ str('trip')->plural($sum['late']) }}</b></span>
        <span><small style="color: #5b6b78">Missing</small><br><b style="font-size: 1.35rem; {{ $sum['missing'] ? 'color:#c0392b' : '' }}">{{ number_format($sum['missing']) }} {{ str('box')->plural($sum['missing']) }}</b></span>
        <span style="margin-left: auto; display: flex; gap: 1rem; align-items: center">
            <button type="button" wire:click="$toggle('charts')" style="font-weight: 700; color: #1d6fb8">📊 {{ $charts ? 'Hide charts' : 'Show charts' }}</button>
            <button type="button" wire:click="$set('show', '{{ $show === 'table' ? 'rows' : 'table' }}')" style="font-size: .85rem; color: #5b6b78">{{ $show === 'table' ? '← Back to the new list' : 'Old table' }}</button>
        </span>
    </div>

    @if ($show !== 'table')
        {{-- tabs and search --}}
        <div style="display: flex; gap: .6rem; flex-wrap: wrap; align-items: center">
            <span style="display: flex; gap: .4rem; flex-wrap: wrap">
                @foreach (['open' => 'All open', 'loading' => 'Loading', 'road' => 'On the way', 'receiving' => 'Receiving', 'done' => 'Done'] as $k => $l)
                    <button type="button" wire:click="$set('tab', '{{ $k }}')" style="padding: .45rem .9rem; border-radius: 999px; font-weight: 700; font-size: .9rem; {{ $tab === $k ? 'background:#0e2433;color:#fff' : 'background:#fff;box-shadow:0 0 0 1px rgb(127 140 150 / .35)' }}">{{ $l }} <span style="opacity: .7">{{ $counts[$k] ?? 0 }}</span></button>
                @endforeach
            </span>
            <input type="search" wire:model.live.debounce.500ms="find" placeholder="🔍 Trip, truck or invoice" style="margin-left: auto; min-width: 16rem; padding: .55rem .8rem; border-radius: .7rem; border: 0; box-shadow: 0 0 0 1px rgb(127 140 150 / .4); background: #fff">
        </div>

        {{-- one row per trip --}}
        <div style="{{ $box }}; overflow: hidden">
            @forelse ($rows as $t)
                @php
                    $stage = \App\Support\Transfers\Transfers::stage($t);
                    $late = \App\Support\Transfers\Transfers::isLate($t);
                    $driver = \App\Support\Transfers\Transfers::driverOfTruck($t);
                    $count = $stage === 'loading' ? (int) $t->boxes_loaded : (int) $t->boxes_done;
                    $pct = $t->boxes_total ? floor($count / $t->boxes_total * 100) : 0;
                    $miss = in_array($stage, ['receiving', 'closed'], true) || $late ? max(0, (int) $t->boxes_loaded - (int) $t->boxes_done) : 0;
                    $cities = array_keys($places[$t->id] ?? []);
                    [$sl, $sbg, $sfg] = $late ? ['Late', '#fdecea', '#c0392b'] : $stagePill[$stage];
                @endphp
                <div wire:key="row-{{ $t->id }}" wire:click="openTrip({{ $t->id }})" style="display: grid; grid-template-columns: 7rem minmax(11rem, 1fr) minmax(12rem, 1.1fr) minmax(11rem, 1fr) minmax(12rem, 1.3fr) auto; gap: 1rem; align-items: center; padding: .9rem 1.2rem; border-top: 1px solid #eef1f4; cursor: pointer; {{ $open === $t->id ? 'background:#fff8e1;box-shadow:inset 4px 0 0 #f6be00' : '' }}">
                    <b style="font-size: 1.05rem">Trip {{ $t->trip_number }}</b>
                    <span><b>→ {{ $t->warehouse?->name ?? '—' }}</b><br><small style="color: #5b6b78">{{ $t->truck?->plate_no ?? 'No truck' }}{{ $driver ? ' · '.\Illuminate\Support\Str::before(\App\Support\People\People::name($driver), ' ') : '' }}</small></span>
                    <span style="display: flex; flex-direction: column; gap: .25rem; align-items: flex-start">{!! $pill($sl, $sbg, $sfg) !!}<small style="color: #5b6b78">{{ \App\Support\Transfers\Transfers::why($t) }}</small></span>
                    <span style="display: flex; flex-direction: column; gap: .3rem">
                        <span style="font-size: .9rem"><b>{{ number_format($count) }}</b> / {{ number_format($t->boxes_total) }} {{ $stage === 'loading' ? 'loaded' : 'received' }}</span>
                        <span style="height: 7px; border-radius: 99px; background: #eef1f4; overflow: hidden"><span style="display: block; height: 100%; width: {{ $pct }}%; background: {{ $late ? '#c0392b' : ($stage === 'loading' ? '#5b6b78' : '#1f8a5b') }}"></span></span>
                    </span>
                    <span style="display: flex; gap: .35rem; flex-wrap: wrap; align-items: center">
                        @foreach (array_slice($cities, 0, 3) as $c){!! $pill($c, '#eef1f4', '#0e2433') !!}@endforeach
                        @if (count($cities) > 3)<small style="color: #5b6b78; font-weight: 700">+{{ count($cities) - 3 }}</small>@endif
                    </span>
                    <span style="display: flex; gap: .5rem; align-items: center">@if ($miss){!! $pill($miss.' missing', '#fdecea', '#c0392b') !!}@endif
                        {{-- Part 128 (board 159) --}}
                        @if ($stage === 'loading' && (int) $t->boxes_loaded > 0 && \App\Support\Transfers\TruckLeft::ready())<button type="button" wire:click.stop="askTruckLeft({{ $t->id }})" style="padding: .45rem .8rem; border-radius: .6rem; font-weight: 800; font-size: .85rem; {{ (int) $t->boxes_loaded >= (int) $t->boxes_total ? 'background:#0e2433;color:#fff' : 'background:#fff;color:#0e2433;box-shadow:inset 0 0 0 1px #d7dde2' }}">🚚 Truck left</button>@endif
                        <span style="color: #5b6b78; font-size: 1.2rem">›</span></span>
                </div>
            @empty
                <div style="padding: 1.2rem; color: #5b6b78">No trips here.</div>
            @endforelse
        </div>
        <small style="color: #5b6b78">Click a trip → the panel on the right (journey, boxes not received, places, Edit, Print, Lock, Close).</small>
    @endif
</div>

@if ($panel)
    @include('filament.transfers.panel', $panel)
@endif
DISPATCH_FILE_END_1

# ---------------------------------------------------------------- resources/views/filament/transfers/panel.blade.php
mkdir -p 'resources/views/filament/transfers'
cat > 'resources/views/filament/transfers/panel.blade.php' <<'DISPATCH_FILE_END_2'
{{-- Part 97 (board 132b): one transfer trip, on the right --}}
@php
    $pill = fn ($t, $bg, $fg) => '<span style="padding:3px 9px;border-radius:999px;background:'.$bg.';color:'.$fg.';font-weight:700;font-size:12.5px;white-space:nowrap">'.e($t).'</span>';
    $stageName = ['loading' => 'Loading', 'road' => 'On the way', 'receiving' => 'Receiving', 'done' => 'Done', 'closed' => 'Closed', 'empty' => 'No boxes'][$stage] ?? $stage;
    $step = fn ($title, $sub, $color) => '<div style="display:grid;grid-template-columns:16px 1fr;gap:.6rem"><span style="width:13px;height:13px;border-radius:50%;background:'.$color.';margin-top:.2rem"></span><span><b style="font-size:.92rem">'.e($title).'</b><br><small style="color:#5b6b78">'.e($sub).'</small></span></div>';
    $btn = 'padding:.5rem .8rem;border-radius:.6rem;font-weight:700;font-size:.88rem;text-align:center;box-shadow:0 0 0 1px rgb(127 140 150 / .35);background:#fff';
@endphp
<div wire:key="panel-{{ $trip->id }}" style="position: fixed; inset: 0; z-index: 35; display: flex; justify-content: flex-end">
    <div wire:click="closePanel" style="position: absolute; inset: 0; background: rgb(14 36 51 / .35)"></div>
    <aside wire:key="tp-{{ $trip->id }}-{{ $this->askLeft ? 'l' : 'n' }}" x-data="{ ask: @js($this->askLeft ? 'left' : null), why: '', leftover: 'missing' }" style="position: relative; width: min(36rem, 100%); height: 100%; overflow-y: auto; background: #fff; color: #0e2433; padding: 1.3rem; display: flex; flex-direction: column; gap: 1rem; box-shadow: -20px 0 50px rgb(0 0 0 / .2)">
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
DISPATCH_FILE_END_2

# ---------------------------------------------------------------- tests/Feature/TruckLeftPart128Test.php
mkdir -p 'tests/Feature'
cat > 'tests/Feature/TruckLeftPart128Test.php' <<'DISPATCH_FILE_END_3'
<?php

use App\Filament\Warehouse\Resources\Whdeliverylogs\Pages\ListWhdeliverylogs;
use App\Models\Connectors\ConnectorEvent;
use App\Models\User;
use App\Models\Whdeliverylog;
use App\Models\Whtripinvoice;
use App\Support\Transfers\Transfers;
use App\Support\Transfers\TruckLeft;
use Database\Seeders\DemoSeeder;
use Filament\Facades\Filament;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Livewire\Livewire;

uses(RefreshDatabase::class);

/** Part 128 (board 159): a transfer trip is Loading until the truck left (button, Lock, or receiving started). */
beforeEach(function () {
    $this->seed(DemoSeeder::class);
    Filament::setCurrentPanel(Filament::getPanel('warehouse'));
    $this->user = User::where('email', 'warehouse@example.com')->firstOrFail();
    $this->actingAs($this->user);
    $this->trip = Whdeliverylog::firstOrFail();
    $this->trip->forceFill(['is_active' => true, 'is_lock' => false, 'left_at' => null, 'user_whid' => $this->user->warehouse_id, 'delivery_date' => now()->addDay()])->saveQuietly();
    Whtripinvoice::where('whdeliverylog_id', $this->trip->id)->update(['is_loaded' => true, 'loaded_at' => now(), 'is_unloaded' => false]);
    $this->stage = fn () => Transfers::stage(Transfers::find($this->trip->id));
});

it('stays Loading with every box loaded, then On the way after 🚚 Truck left; Not left yet goes back', function () {
    expect(($this->stage)())->toBe('loading')
        ->and(Transfers::why(Transfers::find($this->trip->id)))->toContain('waiting for the truck to leave');

    Livewire::test(ListWhdeliverylogs::class)->callAction('truckLeft', arguments: ['trip' => $this->trip->id]);
    expect(($this->stage)())->toBe('road')->and($this->trip->fresh()->left_by)->toBe($this->user->id);

    Livewire::test(ListWhdeliverylogs::class)->call('notLeft', $this->trip->id);
    expect(($this->stage)())->toBe('loading');
});

it('Lock counts as left, and so does the first box received', function () {
    $this->trip->update(['is_lock' => true]);
    expect($this->trip->fresh()->left_at)->not->toBeNull();

    $this->trip->forceFill(['is_lock' => false, 'left_at' => null])->saveQuietly();
    Whtripinvoice::where('whdeliverylog_id', $this->trip->id)->first()->update(['is_unloaded' => true]);
    expect(TruckLeft::left($this->trip->fresh()))->toBeTrue();
});

it('sends nothing while the truck is here; Truck left sends each box once', function () {
    $row = Whtripinvoice::where('whdeliverylog_id', $this->trip->id)->first();
    $row->update(['is_loaded' => false]);
    $row->update(['is_loaded' => true]);
    expect(ConnectorEvent::where('code', 'ds.transfer_out')->where('source', 'whload:'.$row->id)->where('state', '!=', 'cancelled')->count())->toBe(0);

    TruckLeft::mark($this->trip, $this->user);
    $n = ConnectorEvent::where('code', 'ds.transfer_out')->where('state', '!=', 'cancelled')->count();
    TruckLeft::undo($this->trip->fresh());
    TruckLeft::mark($this->trip->fresh(), $this->user);
    expect(ConnectorEvent::where('code', 'ds.transfer_out')->where('state', '!=', 'cancelled')->count())->toBe($n);
});

it('Part 128b: the row button opens the panel on the question; Truck left there saves and sends', function () {
    Livewire::test(ListWhdeliverylogs::class)->call('askTruckLeft', $this->trip->id)
        ->assertSet('open', $this->trip->id)->assertSet('askLeft', true)->assertSee('truck left?')
        ->call('truckLeft', $this->trip->id)->assertSet('askLeft', false);
    expect(Transfers::stage(Transfers::find($this->trip->id)))->toBe('road');
});
DISPATCH_FILE_END_3

echo "▶ Clearing caches"
php artisan optimize:clear
php artisan filament:optimize-clear >/dev/null 2>&1 || true   # Part 119: new pages show up
php artisan queue:restart >/dev/null 2>&1 || true   # the worker picks up the new code

echo "▶ Running the tests"
if php artisan list --raw 2>/dev/null | grep -q "^test "; then php artisan test --filter="TruckLeftPart128Test|TransfersPart97Test|CloseCheckPart132Test" || echo "Some tests failed — send the red text for help."; else echo "  (tests skipped: the test tools are not installed here)"; fi

# Part 119: on the server, cache settings, routes, views and Filament again (faster pages). Never on a computer with the test tools.
echo "▶ Caching for speed"
if php artisan list --raw 2>/dev/null | grep -q "^test "; then echo "  (skipped here: only on the server)"; elif [ "${NO_CACHE:-0}" = 1 ]; then echo "  (left off: see above)"; else
  if php artisan optimize >/dev/null 2>&1 && php artisan filament:optimize >/dev/null 2>&1 && php artisan route:list >/dev/null 2>&1; then echo "  ✓ settings, routes, views and Filament cached"
  else php artisan optimize:clear >/dev/null 2>&1 || true; php artisan filament:optimize-clear >/dev/null 2>&1 || true; echo "  ⚠ caching did not work, so it is left off (the system works as before)"; fi
fi

echo
echo "✓ Done. Backup: $BACKUP"
