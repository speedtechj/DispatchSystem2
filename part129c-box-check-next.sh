#!/usr/bin/env bash
#
# Dispatch System — Part 129c: Box check (Scan next box)
# Only the files changed in this step; the rest of your project is left as it is.
#
#   cd /var/www/vhosts/icargoxpress.net/wmsv2.icargoxpress.net   (or your project folder)
#   bash part129c-box-check-next.sh

set -euo pipefail
[ -f artisan ] || { echo "Run this from inside your DispatchSystem project folder (the one with 'artisan')."; exit 1; }

STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP="../DispatchSystem-backup-$STAMP.tar.gz"
echo "▶ Backing up the project to $BACKUP"
tar -czf "$BACKUP" --exclude=vendor --exclude=node_modules --exclude=storage/logs .

echo "▶ Writing 10 files"

# ---------------------------------------------------------------- app/Filament/Pages/BoxChecks.php
mkdir -p 'app/Filament/Pages'
cat > 'app/Filament/Pages/BoxChecks.php' <<'DISPATCH_FILE_END_0'
<?php

namespace App\Filament\Pages;

use App\Models\Boxes\BoxEvent;
use App\Models\Invoice;
use App\Models\User;
use App\Support\Boxes\BoxEvents;
use Filament\Pages\Page;
use Illuminate\Support\Carbon;
use Illuminate\Support\Facades\Auth;

/** Part 129 (board 160b, D): Box checks today — who checked which box in the Scan app, and the problems found. */
class BoxChecks extends Page
{
    protected string $view = 'filament.boxes.box-checks';

    protected static string|\BackedEnum|null $navigationIcon = 'heroicon-o-magnifying-glass';

    protected static ?string $navigationLabel = 'Box checks';

    protected static ?string $title = 'Box checks';

    protected static ?string $slug = 'box-checks';

    protected static ?int $navigationSort = 61;

    public string $day = '';

    public bool $problems = true;

    public static function canAccess(): bool
    {
        return BoxEvents::ready() && (bool) Auth::user()?->hasRole('super_admin');
    }

    public function mount(): void
    {
        $this->day = today()->toDateString();
    }

    protected function getViewData(): array
    {
        $d = Carbon::parse($this->day ?: today());
        $rows = BoxEvent::query()->where('step', 'check')->whereBetween('created_at', [$d->copy()->startOfDay(), $d->copy()->endOfDay()])
            ->when($this->problems, fn ($q) => $q->whereIn('result', ['warn', 'bad']))->latest('created_at')->limit(300)->get();
        $boxes = Invoice::whereIn('id', $rows->pluck('invoice_id')->filter()->unique())->pluck('invoice', 'id');
        $users = User::whereIn('id', $rows->pluck('user_id')->filter()->unique())->get()->keyBy('id');

        return [
            'rows' => $rows->map(fn ($e) => ['at' => $e->created_at, 'box' => $boxes[$e->invoice_id] ?? '—', 'boxId' => $e->invoice_id,
                'title' => \Illuminate\Support\Str::after($e->title, 'Box check: '), 'todo' => $e->detail, 'result' => $e->result,
                'who' => $users[$e->user_id]->full_name ?? '—']),
            'total' => BoxEvent::query()->where('step', 'check')->whereBetween('created_at', [$d->copy()->startOfDay(), $d->copy()->endOfDay()])->count(),
            'historyUrl' => fn ($id) => BoxHistory::getUrl(['box' => $id]),
        ];
    }
}
DISPATCH_FILE_END_0

# ---------------------------------------------------------------- app/Filament/Scan/Pages/BoxCheck.php
mkdir -p 'app/Filament/Scan/Pages'
cat > 'app/Filament/Scan/Pages/BoxCheck.php' <<'DISPATCH_FILE_END_1'
<?php

namespace App\Filament\Scan\Pages;

use App\Models\Invoice;
use App\Support\Boxes\BoxCheck as Check;
use App\Support\Boxes\BoxEvents;
use App\Support\ScanModes;
use Filament\Pages\Page;
use Illuminate\Support\Facades\Auth;
use Livewire\Attributes\Locked;

/**
 * Scan app › 🔎 Box check (Part 129, boards 160–160c). Scan one box: the problem, what to do, where it is now,
 * its flow and its history. It only looks. "Tell the office" sends the box and the problem to the office chat.
 */
class BoxCheck extends Page
{
    protected string $view = 'filament.scan.box-check';

    protected static bool $shouldRegisterNavigation = false;

    protected static ?string $slug = 'box-check';

    protected static ?string $title = 'Box check';

    #[Locked]
    public ?array $result = null;

    public bool $history = false;

    #[Locked]
    public bool $told = false;

    public static function canAccess(): bool
    {
        $u = Auth::user();

        return (bool) ($u && ($u->warehouse_id || $u->logistichub_id));
    }

    public function getHeading(): string
    {
        return '';
    }

    public function scanCode(string $code): void
    {
        $code = trim($code);
        if ($code === '') {
            return;
        }
        $this->result = Check::run($code, Auth::user());
        $this->history = false;
        $this->told = false;
        $v = $this->result['verdict'];
        // the office sees every check (Box checks today) and it is in the box history
        if ($this->result['boxId']) {
            BoxEvents::log($this->result['boxId'], 'check', 'Box check: '.$v['title'], ['user' => Auth::user(),
                'result' => ['ok' => 'ok', 'warn' => 'warn', 'bad' => 'bad'][$v['tone']] ?? 'info', 'detail' => $this->result['todo']]);
        }
        $this->dispatch('ds-boxcheck-result', kind: $v['tone']);
        $this->dispatch('ds-voice', text: $v['title']);
    }

    /** Part 129c: clear the result and scan the next box. */
    public function nextBox(): void
    {
        $this->result = null;
        $this->history = false;
        $this->told = false;
        $this->dispatch('ds-scanner', paused: false);
    }

    public function toggleHistory(): void
    {
        $this->history = ! $this->history;
    }

    /** B · the box and the problem, to the office chat of this box. */
    public function tellOffice(): void
    {
        if (! $this->result || ! $this->result['boxId'] || $this->told || ! \App\Support\Chat\Chats::ready()) {
            return;
        }
        $box = Invoice::find($this->result['boxId']);
        if (! $box) {
            return;
        }
        $v = $this->result['verdict'];
        \App\Support\Chat\Chats::send(\App\Support\Chat\Chats::forBox($box), Auth::user(),
            '🔎 Box check · '.$box->invoice.': '.$v['title'].($v['why'] ? ' ('.$v['why'].')' : '').' → '.$this->result['todo']);
        $this->told = true;
    }

    protected function getViewData(): array
    {
        $box = $this->history && ($this->result['boxId'] ?? null) ? Invoice::find($this->result['boxId']) : null;

        return [
            'homeUrl' => ScanApp::getUrl(),
            'scanner' => ScanModes::scanner('scanCode', 1500),
            'timeline' => $box ? BoxEvents::timeline($box)->reverse()->take(40)->values() : collect(),
            'chatOn' => \App\Support\Chat\Chats::ready(),
        ];
    }
}
DISPATCH_FILE_END_1

# ---------------------------------------------------------------- app/Providers/Filament/ScanPanelProvider.php
mkdir -p 'app/Providers/Filament'
cat > 'app/Providers/Filament/ScanPanelProvider.php' <<'DISPATCH_FILE_END_2'
<?php

namespace App\Providers\Filament;

use App\Filament\Auth\ScanLogin;
use App\Filament\Scan\Pages\ScanApp;
use App\Providers\Filament\Concerns\ConfiguresDispatchPanel;
use App\Support\Pwa;
use Filament\Panel;
use Filament\PanelProvider;
use Filament\View\PanelsRenderHook;

/**
 * The Scan app: one phone screen for loading and unloading crews.
 * Warehouse, partner hub and office accounts sign in here; each sees only its own scans.
 * It installs on the phone as its own app ("Speedtech Scan"), see App\Support\Pwa.
 */
class ScanPanelProvider extends PanelProvider
{
    use ConfiguresDispatchPanel;

    public function panel(Panel $panel): Panel
    {
        return $this->dispatchPanel($panel, 'Scan', ScanLogin::class)
            ->id('scan')
            ->path('scan')
            ->topbar(false)
            ->navigation(false)
            ->pages([ScanApp::class, \App\Filament\Scan\Pages\Chat::class, \App\Filament\Scan\Pages\SortTrips::class, \App\Filament\Scan\Pages\CustomerPickup::class, \App\Filament\Scan\Pages\BoxCheck::class]) // Part 121: Customer pickup
            ->renderHook(PanelsRenderHook::HEAD_END, fn (): string => view('pwa.head', $this->appData())->render())
            ->renderHook(PanelsRenderHook::BODY_END, fn (): string => view('pwa.body', $this->appData())->render());
    }

    /** @return array{panel: string, name: string, version: string} */
    protected function appData(): array
    {
        return ['panel' => 'scan', 'name' => Pwa::name('scan'), 'version' => Pwa::version()];
    }
}
DISPATCH_FILE_END_2

# ---------------------------------------------------------------- app/Support/Boxes/BoxCheck.php
mkdir -p 'app/Support/Boxes'
cat > 'app/Support/Boxes/BoxCheck.php' <<'DISPATCH_FILE_END_3'
<?php

namespace App\Support\Boxes;

use App\Models\Deliverylog;
use App\Models\Invoice;
use App\Models\Logistichub;
use App\Models\Tripinvoice;
use App\Models\User;
use App\Models\Whdeliverylog;
use App\Models\Whtripinvoice;
use App\Support\Connectors\Codes;
use App\Support\Pickups\CustomerPickups;
use App\Support\Transfers\TruckLeft;
use App\Support\Warehouses\Coverage;
use Illuminate\Support\Carbon;
use Illuminate\Support\Facades\Schema;
use Illuminate\Support\Str;

/**
 * Part 129 (boards 160, 160b, 160c): Scan app › 🔎 Box check. Scan one box: the main problem (why it cannot be
 * loaded or received), what to do, where it is now, its flow and its full history. It only looks: it loads,
 * receives and sends nothing. The reasons are the ones the scan pages use (holds, customer pickup, trips, hubs).
 * No receiver or sender names are shown.
 */
class BoxCheck
{
    /** @return array{found: bool, code: string, box?: array, verdict: array, also: list<string>, todo: string, now: list<array{0: string, 1: string}>, flow: list<array>, statuses: list<array>, boxId: ?int} */
    public static function run(string $code, ?User $u): array
    {
        $code = trim($code);
        $all = Invoice::query()->with('container', 'consolidator', 'whSection')->where('invoice', $code)->orderByDesc('id')->get();
        if ($all->isEmpty()) {
            return ['found' => false, 'code' => $code, 'boxId' => null,
                'verdict' => static::v('bad', '✗', 'Not in any manifest', 'This box number is not on any container list.'),
                'also' => [], 'todo' => 'Put it aside. Tell the office: check the label, or add it to the manifest.',
                'why' => ['the label is wrong (typo, covered)', 'the manifest is not uploaded yet', 'an extra box the consolidator did not list'],
                'now' => [], 'flow' => [], 'statuses' => []];
        }
        $box = $all->first(fn ($b) => ! $b->is_delivered) ?? $all->first();
        $also = [];
        if ($all->count() > 1) {
            $also[] = $all->count().' boxes have this number';
        }

        $hub = $u?->logistichub_id ? Logistichub::query()->find($u->logistichub_id) : null;
        $atPartner = (bool) ($hub && $hub->is_company && ! $u->warehouse_id);
        $wt = Whtripinvoice::query()->where('invoice_id', $box->id)->latest('id')->first();
        $wtrip = $wt ? Whdeliverylog::query()->with('warehouse:id,name', 'truck:id,plate_no')->find($wt->whdeliverylog_id) : null;
        $ti = Tripinvoice::query()->where('invoice_id', $box->id)->latest('id')->first();
        $trip = $ti ? Deliverylog::query()->with('truck:id,plate_no')->find($ti->deliverylog_id) : null;
        $toHub = $trip && $trip->assigned_to && (int) $trip->assigned_to !== (int) $trip->logistichub_id ? Logistichub::query()->find($trip->assigned_to) : null;
        $hubIn = $trip && Schema::hasTable('truck_receipt_scans')
            ? \App\Models\Shipping\TruckReceiptScan::query()->where('deliverylog_id', $trip->id)->where('invoice_id', $box->id)->first() : null;

        [$verdict, $todo] = static::verdict($box, $u, $hub, $atPartner, $wt, $wtrip, $ti, $trip, $toHub, $hubIn);
        if ($verdict['tone'] !== 'ok' && ($days = static::waitingDays($box)) >= 2 && ! $box->is_delivered) {
            $also[] = 'Waiting '.$days.' days';
        }
        if ($trip?->is_lock && $ti && ! $ti->is_delivered) {
            $also[] = 'Trip '.$trip->trip_number.' is locked';
        }

        $set = static::setLine($box);

        return [
            'found' => true, 'code' => $code, 'boxId' => $box->id,
            'box' => ['code' => $box->invoice, 'type' => $box->boxtype, 'consolidator' => $box->consolidator?->company_name,
                'city' => Str::title(trim((string) $box->receiver_city)), 'set' => $set],
            'verdict' => $verdict, 'also' => $also, 'todo' => $todo,
            'now' => static::now($box, $wt, $wtrip, $ti, $trip, $toHub, $hubIn),
            'flow' => static::flow($box, $wt, $wtrip, $ti, $trip, $toHub, $hubIn),
            'statuses' => static::statuses($box),
        ];
    }

    protected static function v(string $tone, string $icon, string $title, string $why = ''): array
    {
        return ['tone' => $tone, 'icon' => $icon, 'title' => $title, 'why' => $why];
    }

    /** A date as "Dec 23 1:40 PM": a Carbon or a text from a column without a cast (Part 129b). */
    protected static function at(mixed $c): string
    {
        if (blank($c)) {
            return '';
        }
        try {
            return ($c instanceof \DateTimeInterface ? Carbon::instance($c) : Carbon::parse((string) $c))->format('M j g:i A');
        } catch (\Throwable) {
            return '';
        }
    }

    protected static function who(?int $id): string
    {
        return $id ? (string) (User::query()->whereKey($id)->value('first_name') ?? '') : '';
    }

    /** The main problem first. @return array{0: array, 1: string} */
    protected static function verdict(Invoice $box, ?User $u, ?Logistichub $hub, bool $atPartner, ?Whtripinvoice $wt, ?Whdeliverylog $wtrip, ?Tripinvoice $ti, ?Deliverylog $trip, ?Logistichub $toHub, $hubIn): array
    {
        if ($box->is_delivered) {
            return [static::v('warn', '⚠', 'Delivered'.($ti?->updated_at ? ' '.$ti->updated_at->format('M j') : ''), 'The system says this box was delivered.'),
                'It should not be here: check the label. Tell the office.'];
        }
        if (Holds::ready() && ($h = Holds::of($box))) {
            return [static::v('bad', '⛔', 'On hold', Holds::line($h)), 'Put it in H. The office must release it first.'];
        }
        if (CustomerPickups::ready() && ($p = CustomerPickups::waitingAmong(collect([$box])))) {
            return [static::v('bad', '⛔', 'For customer pickup', CustomerPickups::line($p)), 'Keep it here. Do not load it.'];
        }
        $c = $box->container;
        if (! $box->is_verified && ! $ti && ! $wt) {
            return [static::v('warn', '⚠', 'In manifest of '.($c?->container_no ?? 'its container').', not scanned at Unload', ($c && ! $c->is_unloaded) ? 'The container is not unloaded yet.' : ''),
                ($c && ! $c->is_unloaded) ? 'Put it aside. Tell the office: it came early or on the wrong container.' : 'Scan it at Unload container first.'];
        }

        // a delivery trip (own trucks, or to a hub)
        if ($ti && $trip && ! $ti->is_delivered) {
            $n = 'Trip '.$trip->trip_number;
            $drv = $trip->truck?->plate_no ? 'truck '.$trip->truck->plate_no : '';
            if ($atPartner && $toHub && (int) $toHub->id !== (int) $hub->id) {
                return [static::v('warn', '⚠', 'Not for this hub', 'For '.$toHub->hub_name.' · on '.$n.($ti->is_loaded ? ' · loaded '.static::at($ti->loaded_at) : '')),
                    'Keep it aside. Do not receive it here. Tell the office: it came on the wrong truck.'];
            }
            if ($atPartner && $toHub && (int) $toHub->id === (int) $hub->id) {
                if ($hubIn) {
                    return [static::v('ok', '✓', 'Received here '.static::at($hubIn->created_at), static::who($hubIn->user_id) ? 'by '.static::who($hubIn->user_id) : ''), 'OK.'];
                }
                if (! $ti->is_loaded) {
                    return [static::v('warn', '⚠', 'Never loaded at the warehouse', 'On '.$n.' to this hub, not scanned onto the truck.'), 'Scan it at Receive. Tell the office: it was not scanned at Load.'];
                }

                return [static::v('warn', '⚠', 'Not received here yet', 'On '.$n.' · loaded '.static::at($ti->loaded_at)), 'Scan it at Receive.'];
            }
            if ($hubIn) {
                return [static::v('bad', '⚠', 'On '.$n.' · received by '.($toHub?->hub_name ?? 'the hub').' '.static::at($hubIn->created_at), static::who($hubIn->user_id) ? 'by '.static::who($hubIn->user_id) : ''),
                    'Two scans for one box: check the label. Tell the office.'];
            }
            if (! $ti->is_loaded) {
                return [static::v('warn', '⚠', 'On '.$n.' · not loaded yet', ($toHub ? '→ '.$toHub->hub_name.' · ' : '').'assigned '.static::at($ti->created_at)),
                    $trip->is_lock ? 'Trip '.$trip->trip_number.' is locked: unlock it, then load it.' : 'Load it on '.$n.' (Load truck), or move it.'];
            }
            if ($trip->taken_at) {
                return [static::v('bad', '⚠', 'On '.$n.' · left '.static::at($trip->taken_at), trim($drv.' · loaded by '.static::who($ti->loaded_by ?? null).' '.static::at($ti->loaded_at), ' ·')),
                    'The box is here, but the system says it is on that truck. It was left behind: keep it aside and tell the office.'];
            }

            return [static::v('ok', '✓', 'Loaded on '.$n, trim('not left yet · by '.static::who($ti->loaded_by ?? null).' '.static::at($ti->loaded_at), ' ·')), 'OK: it goes with '.$n.'.'];
        }

        // a warehouse transfer
        if ($wt && $wtrip && ! $wt->is_unloaded) {
            $n = 'transfer '.$wtrip->trip_number;
            $to = $wtrip->warehouse?->name ?? 'the other warehouse';
            if (! $wt->is_loaded) {
                return [static::v('warn', '⚠', 'On '.$n.' · not loaded yet', '→ '.$to), 'Load it (Sort or Warehouse load), or remove it from the transfer.'];
            }
            $here = $u?->warehouse_id && (int) $u->warehouse_id === (int) $wtrip->warehouse_id;
            if (! TruckLeft::left($wtrip)) {
                return [static::v('ok', '✓', 'Loaded on '.$n, '→ '.$to.' · the truck has not left'), 'OK: it goes with '.$n.'.'];
            }

            return [static::v($here ? 'warn' : 'bad', '⚠', 'Never received at '.$to, 'Loaded on '.$n.' · '.static::at($wt->loaded_at ? Carbon::parse($wt->loaded_at) : null).($wtrip->left_at ? ' · truck left '.static::at($wtrip->left_at) : '')),
                $here ? 'Scan it at Receive transfer.' : 'The box is here, but it should be at '.$to.'. Tell the office.'];
        }

        // on the floor, no trip
        if ($u?->warehouse_id && ($home = Coverage::transferTo($box, (int) $u->warehouse_id))) {
            return [static::v('warn', '⚠', 'For '.Coverage::name($home), 'Delivered from '.Coverage::name($home).'.'), 'Put it on the transfer to '.Coverage::name($home).', not on a trip.'];
        }
        $sec = $box->whSection;

        return [static::v('warn', '⚠', 'Not on any trip', $sec ? 'In section '.$sec->code.' · ready' : 'No section yet'), 'Sort it, or Assign invoice to a trip.'];
    }

    protected static function waitingDays(Invoice $box): int
    {
        $since = $box->verified_at ?? $box->updated_at;

        return $since ? (int) Carbon::parse($since)->diffInDays(now(), true) : 0;
    }

    protected static function setLine(Invoice $box): string
    {
        if (! $box->set_key) {
            return '';
        }
        $set = Invoice::query()->where('set_key', $box->set_key)->get(['id', 'is_delivered', 'warehouse_id']);
        if ($set->count() < 2) {
            return '1 box of this customer';
        }
        $onTrip = Tripinvoice::query()->whereIn('invoice_id', $set->pluck('id'))->where(fn ($q) => $q->where('is_delivered', false)->orWhereNull('is_delivered'))->distinct()->count('invoice_id');
        $done = $set->where('is_delivered', true)->count();

        return $set->count().' boxes of this customer'.($onTrip ? ' · '.$onTrip.' on a trip' : '').($done ? ' · '.$done.' delivered' : '');
    }

    protected static function now(Invoice $box, ?Whtripinvoice $wt, ?Whdeliverylog $wtrip, ?Tripinvoice $ti, ?Deliverylog $trip, ?Logistichub $toHub, $hubIn): array
    {
        $c = $box->container;
        $rows = [];
        $rows[] = ['Container', $c ? trim($c->container_no.($box->batchno ? ' · Batch '.$box->batchno : ($c->batchno ?? null ? ' · Batch '.$c->batchno : ''))) : '—'];
        $rows[] = ['Manifest', '✓ on the list'];
        $rows[] = ['Unload', $box->is_verified ? '✓'.($box->verified_at ? ' '.static::at(Carbon::parse($box->verified_at)) : '').(static::who($box->verified_by ?? null) ? ' · '.static::who($box->verified_by) : '') : '✗ not scanned'];
        if ($box->whSection) {
            $rows[] = ['Section', $box->whSection->code.' · '.($box->whSection->name ?: '')];
        }
        if ($wtrip && $wt) {
            $rows[] = ['Transfer', $wtrip->trip_number.' → '.($wtrip->warehouse?->name ?? '—').' · '.($wt->is_unloaded ? 'received' : ($wt->is_loaded ? (TruckLeft::left($wtrip) ? 'on the road' : 'loaded, not left') : 'not loaded'))];
        }
        if ($trip && $ti) {
            $state = match (true) {
                (bool) $ti->is_delivered => 'delivered',
                (bool) $hubIn => 'received by '.($toHub?->hub_name ?? 'the hub'),
                $trip->taken_at && $ti->is_loaded => '🚚 on the road',
                (bool) $ti->is_loaded => 'loaded, not left',
                default => 'not loaded',
            };
            $rows[] = ['Trip '.$trip->trip_number, ($toHub ? '→ '.$toHub->hub_name.' · ' : '').$state];
        }
        if ($last = static::lastEvent($box)) {
            $rows[] = ['Last scan', $last];
        }
        if ($st = collect(static::statuses($box))->last()) {
            $rows[] = ['Consolidator', $st['label'].' · '.($st['sent'] ? 'sent' : 'waiting')];
        }

        return $rows;
    }

    protected static function lastEvent(Invoice $box): ?string
    {
        if (! BoxEvents::ready()) {
            return null;
        }
        $e = \App\Models\Boxes\BoxEvent::query()->where('invoice_id', $box->id)->where('step', '!=', 'check')->latest('created_at')->latest('id')->first();

        return $e ? trim($e->title.' · '.static::who($e->user_id).' · '.static::at($e->created_at), ' ·') : null;
    }

    protected static function flow(Invoice $box, ?Whtripinvoice $wt, ?Whdeliverylog $wtrip, ?Tripinvoice $ti, ?Deliverylog $trip, ?Logistichub $toHub, $hubIn): array
    {
        $f = [];
        $f[] = ['Unloaded · '.($box->container?->container_no ?? 'container'), $box->verified_at ? static::at(Carbon::parse($box->verified_at)) : '', $box->is_verified ? 'ok' : 'bad'];
        $f[] = ['Section'.($box->whSection ? ' '.$box->whSection->code : ''), '', $box->whSection || $ti || $wt ? 'ok' : 'no'];
        if ($wt && $wtrip) {
            $f[] = ['Transfer '.$wtrip->trip_number.' · loaded', $wt->loaded_at ? static::at(Carbon::parse($wt->loaded_at)) : '', $wt->is_loaded ? 'ok' : 'bad'];
            $f[] = ['🚚 Truck left', $wtrip->left_at ? static::at($wtrip->left_at) : '', TruckLeft::left($wtrip) && $wt->is_loaded ? 'ok' : ($wt->is_loaded ? 'no' : 'no')];
            $f[] = ['Received at '.($wtrip->warehouse?->name ?? 'the other warehouse'), $wt->received_at ?? null ? static::at(Carbon::parse($wt->received_at)) : '', $wt->is_unloaded ? 'ok' : ($wt->is_loaded && TruckLeft::left($wtrip) ? 'bad' : 'no')];
        }
        if ($ti && $trip) {
            $f[] = ['Trip '.$trip->trip_number.($toHub ? ' → '.$toHub->hub_name : '').' · assigned', static::at($ti->created_at), 'ok'];
            $f[] = ['Loaded', $ti->loaded_at ? static::at(Carbon::parse($ti->loaded_at)) : '', $ti->is_loaded ? 'ok' : ($trip->taken_at ? 'bad' : 'no')];
            $f[] = ['Trip left', $trip->taken_at ? static::at($trip->taken_at) : '', $trip->taken_at ? 'ok' : 'no'];
            if ($toHub) {
                $f[] = ['Received at '.$toHub->hub_name, $hubIn ? static::at($hubIn->created_at) : '', $hubIn ? 'ok' : ($trip->taken_at ? 'bad' : 'no')];
            }
        }
        $f[] = ['Delivered', '', $box->is_delivered ? 'ok' : 'no'];

        return $f;
    }

    /** What the consolidators got for this box (sent or waiting), oldest first. */
    public static function statuses(Invoice $box): array
    {
        if (! Schema::hasTable('connector_events')) {
            return [];
        }

        return \App\Models\Connectors\ConnectorEvent::query()->where('invoice_id', $box->id)->where('state', '!=', 'cancelled')->orderBy('id')->get()
            ->map(fn ($e) => ['label' => Codes::ALL[$e->code][0] ?? $e->code, 'sent' => (bool) $e->sent_at, 'at' => $e->sent_at ? static::at(Carbon::parse($e->sent_at)) : ''])->values()->all();
    }
}
DISPATCH_FILE_END_3

# ---------------------------------------------------------------- app/Support/Boxes/BoxEvents.php
mkdir -p 'app/Support/Boxes'
cat > 'app/Support/Boxes/BoxEvents.php' <<'DISPATCH_FILE_END_4'
<?php

namespace App\Support\Boxes;

use App\Models\Boxes\BoxEvent;
use App\Models\Invoice;
use App\Models\User;
use Illuminate\Support\Collection;
use Illuminate\Support\Facades\Auth;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schema;
use Illuminate\Support\Str;

/**
 * Part 60: Box history (audit trail). Every scan and office step of a box, one row each, never edited.
 * Writing is one small insert and never stops the work: a failure here is swallowed.
 * Shown only in the Admin, Warehouse and Company panels (not in the Scan app). Kept 1 year.
 */
class BoxEvents
{
    public const KEEP_DAYS = 365;

    /** step => [label, heroicon] */
    public const STEPS = [
        'arrived' => ['Arrived', 'heroicon-o-inbox-arrow-down'],
        'unload' => ['Unload', 'heroicon-o-arrow-down-tray'],
        'count' => ['Section count', 'heroicon-o-calculator'],
        'pick' => ['Pick', 'heroicon-o-hand-raised'],
        'sort' => ['Sort to trips', 'heroicon-o-arrows-right-left'],
        'load' => ['Load truck', 'heroicon-o-truck'],
        'hub_load' => ['Hub load', 'heroicon-o-truck'],
        'wh_load' => ['Warehouse transfer load', 'heroicon-o-arrow-up-tray'],
        'wh_unload' => ['Warehouse transfer unload', 'heroicon-o-arrow-down-tray'],
        'hub_receive' => ['Receive at hub', 'heroicon-o-building-storefront'],
        'hub_count' => ['Hub count', 'heroicon-o-calculator'],
        'port_check' => ['Port check', 'heroicon-o-clipboard-document-check'],
        'return' => ['Return', 'heroicon-o-arrow-uturn-left'],
        'return_receive' => ['Return received', 'heroicon-o-arrow-uturn-left'],
        'sea' => ['Sea shipment', 'heroicon-o-globe-asia-australia'],
        'trip' => ['Trip', 'heroicon-o-map'],
        'deliver' => ['Delivery', 'heroicon-o-check-badge'],
        'fail' => ['Not delivered', 'heroicon-o-no-symbol'],
        'undo' => ['Undo', 'heroicon-o-arrow-uturn-left'],
        'photo' => ['Photo', 'heroicon-o-camera'],
        'issue' => ['Issue', 'heroicon-o-exclamation-triangle'],
        'label' => ['Box says different', 'heroicon-o-tag'],
        'address' => ['Address', 'heroicon-o-map-pin'],
        'office' => ['Office', 'heroicon-o-computer-desktop'],
        'check' => ['Box check', 'heroicon-o-magnifying-glass'], // Part 129
    ];

    /** Steps that are a scan on a phone (the rest are office work or the system). */
    public const SCAN_STEPS = ['unload', 'count', 'pick', 'sort', 'load', 'hub_load', 'wh_load', 'wh_unload', 'hub_receive', 'hub_count', 'port_check', 'return', 'return_receive'];

    /** Set while a scan station works, so the model hooks do not write the same step twice. */
    public static bool $quiet = false;

    protected static ?bool $ready = null;

    public static function ready(): bool
    {
        return static::$ready ??= Schema::hasTable('box_events');
    }

    public static function forget(): void
    {
        static::$ready = null;
    }

    /**
     * Write one event. $o: result, detail, code, ref_type, ref_id, meta, user, warehouse_id, logistichub_id.
     */
    public static function log(Invoice|int|null $invoice, string $step, string $title, array $o = []): void
    {
        if (! static::ready()) {
            return;
        }
        try {
            BoxEvent::insert([static::row($invoice, $step, $title, $o)]);
        } catch (\Throwable $e) {
            report($e);
        }
    }

    /** The same event for many boxes at once (a sea shipment that sailed, a trip that left). */
    public static function many(iterable $invoiceIds, string $step, string $title, array $o = []): void
    {
        if (! static::ready()) {
            return;
        }
        $rows = collect($invoiceIds)->filter()->unique()->map(fn ($id) => static::row((int) $id, $step, $title, $o))->values();
        try {
            foreach ($rows->chunk(500) as $chunk) {
                BoxEvent::insert($chunk->all());
            }
        } catch (\Throwable $e) {
            report($e);
        }
    }

    protected static function row(Invoice|int|null $invoice, string $step, string $title, array $o): array
    {
        $user = array_key_exists('user', $o) ? $o['user'] : Auth::user();
        $id = $invoice instanceof Invoice ? $invoice->getKey() : $invoice;
        $code = $o['code'] ?? ($invoice instanceof Invoice ? $invoice->invoice : null);

        return [
            'invoice_id' => $id,
            'code' => $code ? Str::limit((string) $code, 40, '') : null,
            'step' => Str::limit($step, 24, ''),
            'result' => in_array($o['result'] ?? 'ok', ['ok', 'warn', 'bad', 'info'], true) ? ($o['result'] ?? 'ok') : 'ok',
            'title' => Str::limit($title, 160, ''),
            'detail' => isset($o['detail']) && $o['detail'] !== '' ? Str::limit((string) $o['detail'], 255, '') : null,
            'user_id' => $user instanceof User ? $user->id : (is_int($user) ? $user : null),
            'warehouse_id' => $o['warehouse_id'] ?? ($user instanceof User ? $user->warehouse_id : null),
            'logistichub_id' => $o['logistichub_id'] ?? ($user instanceof User ? $user->logistichub_id : null),
            'ref_type' => $o['ref_type'] ?? null,
            'ref_id' => $o['ref_id'] ?? null,
            'device' => $o['device'] ?? static::device(),
            'meta' => isset($o['meta']) ? json_encode($o['meta']) : null,
            'created_at' => $o['at'] ?? now(),
        ];
    }

    /** "Samsung SM-A145F", "iPhone", "Laptop": short, from the browser's user agent. */
    public static function device(): ?string
    {
        if (app()->runningInConsole() && ! app()->runningUnitTests()) {
            return 'System';
        }
        $ua = (string) request()?->userAgent();
        if ($ua === '') {
            return null;
        }
        if (preg_match('/Android [\d.]+; ([^;)]+?)(?: Build|\))/', $ua, $m)) {
            $model = trim($m[1]);

            return Str::limit($model === 'K' ? 'Android phone' : $model, 60, '');
        }
        if (str_contains($ua, 'iPhone')) {
            return 'iPhone';
        }
        if (str_contains($ua, 'iPad')) {
            return 'iPad';
        }

        return str_contains($ua, 'Mobile') ? 'Phone' : 'Computer';
    }

    // ------------------------------------------------------------------ from the scan stations

    /** A scan station gave its result (ScansInvoices::scanResult): one event for the box. */
    public static function fromStation(object $station, string $status, string $message, ?Invoice $invoice): void
    {
        if (! $invoice && $status === 'success') {
            return;
        }
        $step = static::stationStep($station);
        [$refType, $refId] = static::stationRef($station);
        static::log($invoice, $step, $status === 'success' ? (static::okTitle($step, $station) ?? $message) : $message, [
            'result' => ['success' => 'ok', 'warning' => 'warn', 'danger' => 'bad'][$status] ?? 'info',
            'detail' => $status === 'success' ? static::stationDetail($station, $message) : null,
            'code' => $invoice?->invoice ?? (property_exists($station, 'lastCode') ? $station->lastCode : null),
            'ref_type' => $refType, 'ref_id' => $refId,
        ]);
    }

    public static function stationStep(object $station): string
    {
        $p = method_exists($station, 'photoStep') ? $station->photoStep() : null;

        return $p ?? match (class_basename($station)) {
            'PickStation' => 'pick',
            'SectionCountStation' => 'count',
            'HubCountStation' => 'hub_count',
            'ReturnReceiveStation' => 'return_receive',
            'ShipmentScanStation' => 'port_check',
            default => Str::limit(Str::snake(str_replace(['Station', 'Page'], '', class_basename($station))), 24, ''),
        };
    }

    /** @return array{0: ?string, 1: ?int} */
    protected static function stationRef(object $station): array
    {
        $data = property_exists($station, 'data') ? (array) $station->data : [];
        foreach (['container_id' => 'container', 'deliverylog_id' => 'trip', 'whdeliverylog_id' => 'wh_trip', 'sea_shipment_id' => 'sea', 'logistichub_id' => 'hub', 'wh_section_id' => 'section'] as $field => $type) {
            if (! empty($data[$field]) && is_numeric($data[$field])) {
                return [$type, (int) $data[$field]];
            }
        }

        return [null, null];
    }

    protected static function okTitle(string $step, object $station): ?string
    {
        return match ($step) {
            'unload' => 'Unloaded',
            'count' => 'Counted in the section',
            'pick' => 'Picked',
            'load' => 'Loaded on the truck',
            'hub_load' => 'Loaded on the hub truck',
            'wh_load' => 'Loaded for the warehouse transfer',
            'wh_unload' => 'Received from the warehouse transfer',
            'hub_receive' => 'Received at the hub',
            'hub_count' => 'Counted at the hub',
            'port_check' => 'Checked at the port',
            'return' => 'Returned',
            'return_receive' => 'Return received',
            default => null,
        };
    }

    protected static function stationDetail(object $station, string $message): ?string
    {
        $route = property_exists($station, 'route') ? $station->route : null;
        if (is_array($route) && ! empty($route['code']) && ($route['kind'] ?? '') !== 'truck') {
            return 'Section '.$route['code'].(! empty($route['name']) ? ' · '.$route['name'] : '');
        }

        return Str::limit($message, 255, '');
    }

    // ------------------------------------------------------------------ reading

    /** Events of a box, oldest first, with the people and the places named. */
    public static function timeline(Invoice $box): Collection
    {
        if (! static::ready()) {
            return collect();
        }
        $rows = BoxEvent::where('invoice_id', $box->id)->orderBy('created_at')->orderBy('id')->get();
        $users = \App\Models\User::whereIn('id', $rows->pluck('user_id')->filter()->unique())->get()->keyBy('id');
        $refs = static::refNames($rows);

        $out = $rows->map(fn (BoxEvent $e) => [
            'id' => $e->id, 'at' => $e->created_at, 'step' => $e->step, 'result' => $e->result,
            'title' => $e->title, 'detail' => $e->detail, 'ref' => $refs[$e->ref_type.':'.$e->ref_id] ?? null,
            'who' => $e->user_id ? ($users[$e->user_id]->full_name ?? 'User #'.$e->user_id) : 'System',
            'role' => $e->user_id ? static::roleOf($users[$e->user_id] ?? null) : '',
            'device' => $e->device, 'meta' => (array) $e->meta, 'old' => false,
        ]);

        // boxes from before Part 60: what the box itself still says
        $first = $rows->first()?->created_at;

        return static::before($box, $first)->concat($out)->values();
    }

    /** "Before history started": the last who and when the box row still has. */
    protected static function before(Invoice $box, $first): Collection
    {
        $old = collect();
        $add = function ($at, string $step, string $title, $userId = null, ?string $detail = null) use (&$old, $first) {
            if (! $at) {
                return;
            }
            $at = $at instanceof \DateTimeInterface ? \Illuminate\Support\Carbon::instance($at) : \Illuminate\Support\Carbon::parse((string) $at); // some box columns are plain text dates
            if ($first && $at >= $first) {
                return;
            }
            $u = $userId ? \App\Models\User::find($userId) : null;
            $old->push(['id' => null, 'at' => $at, 'step' => $step, 'result' => 'info', 'title' => $title, 'detail' => $detail, 'ref' => null,
                'who' => $u?->full_name ?? '—', 'role' => static::roleOf($u), 'device' => null, 'meta' => [], 'old' => true]);
        };
        $add($box->created_at, 'arrived', 'Added from the consolidator list', null, $box->container?->container_no ? 'Container '.$box->container->container_no : null);
        $add($box->verified_at ?? null, 'unload', 'Unloaded', $box->verified_by ?? null);
        foreach (\App\Models\Tripinvoice::with('deliverylog:id,trip_number')->where('invoice_id', $box->id)->get() as $t) {
            $add($t->loaded_at ?? null, 'load', 'Loaded on the truck', $t->loaded_by ?? null, $t->deliverylog?->trip_number ? 'Trip '.$t->deliverylog->trip_number : null);
            $add($t->delivered_at ?? null, 'deliver', 'Delivered', $t->delivered_by ?? null);
        }

        return $old->sortBy('at')->values();
    }

    protected static function roleOf(?User $u): string
    {
        if (! $u) {
            return '';
        }
        try {
            $r = $u->getRoleNames()->first();
        } catch (\Throwable) {
            $r = null;
        }
        $r = $r ? Str::of($r)->replace('_', ' ')->title()->toString() : null;
        $where = $u->logistichub_id ? (\App\Models\Logistichub::whereKey($u->logistichub_id)->value('hub_name')) : null;

        return trim(($r ?? 'Staff').($where ? ' · '.$where : ''), ' ·');
    }

    /** "container:5" => "Container CNT-0412", "trip:9" => "Trip MNL16" … */
    protected static function refNames(Collection $rows): array
    {
        $out = [];
        $ids = fn (string $t) => $rows->where('ref_type', $t)->pluck('ref_id')->filter()->unique()->all();
        if ($c = $ids('container')) {
            foreach (DB::table('containers')->whereIn('id', $c)->pluck('container_no', 'id') as $id => $no) {
                $out['container:'.$id] = 'Container '.$no;
            }
        }
        if ($t = $ids('trip')) {
            foreach (DB::table('deliverylogs')->whereIn('id', $t)->pluck('trip_number', 'id') as $id => $no) {
                $out['trip:'.$id] = 'Trip '.$no;
            }
        }
        if (($s = $ids('sea')) && Schema::hasTable('sea_shipments')) {
            foreach (DB::table('sea_shipments')->whereIn('id', $s)->pluck('code', 'id') as $id => $no) {
                $out['sea:'.$id] = 'Sea shipment '.$no;
            }
        }
        if ($h = $ids('hub')) {
            foreach (DB::table('logistichubs')->whereIn('id', $h)->pluck('hub_name', 'id') as $id => $no) {
                $out['hub:'.$id] = $no;
            }
        }

        return $out;
    }

    /** Can this user see the history of this box (Admin: all; Warehouse: own warehouse; Company: own hub)? */
    public static function canSee(?User $u, Invoice $box, string $panel): bool
    {
        if (! $u) {
            return false;
        }

        return match ($panel) {
            'admin' => true,
            'warehouse' => $u->warehouse_id && ((int) $box->warehouse_id === (int) $u->warehouse_id
                || BoxEvent::where('invoice_id', $box->id)->where('warehouse_id', $u->warehouse_id)->exists()),
            'company' => $u->logistichub_id && \App\Models\Tripinvoice::where('invoice_id', $box->id)
                ->where(fn ($q) => $q->where('logistichub_id', $u->logistichub_id)
                    // also boxes on their way TO this hub (a trip or a sea shipment going to it)
                    ->orWhereHas('deliverylog', fn ($d) => $d->where('logistichub_id', $u->logistichub_id)->orWhere('assigned_to', $u->logistichub_id)))->exists(),
            default => false,
        };
    }

    /** Delete events older than a year (nightly). */
    public static function prune(int $days = self::KEEP_DAYS): int
    {
        if (! static::ready()) {
            return 0;
        }
        $n = 0;
        do {
            $ids = BoxEvent::where('created_at', '<', now()->subDays($days))->limit(5000)->pluck('id');
            $n += $ids->isEmpty() ? 0 : BoxEvent::whereIn('id', $ids)->delete();
        } while ($ids->count() === 5000);

        return $n;
    }
}
DISPATCH_FILE_END_4

# ---------------------------------------------------------------- resources/views/filament/boxes/box-checks.blade.php
mkdir -p 'resources/views/filament/boxes'
cat > 'resources/views/filament/boxes/box-checks.blade.php' <<'DISPATCH_FILE_END_5'
<x-filament-panels::page>
{{-- Part 129 (board 160b, D): who checked which box in the Scan app, and the problems found --}}
<div style="display: flex; flex-direction: column; gap: 1rem">
    <div style="display: flex; gap: .75rem; align-items: center; flex-wrap: wrap">
        <input type="date" wire:model.live="day" class="ds-te__input">
        <label style="display: flex; gap: .4rem; align-items: center"><input type="checkbox" wire:model.live="problems"> Problems only</label>
        <small style="color: #5b6b78">{{ $total }} {{ \Illuminate\Support\Str::plural('check', $total) }} this day · Scan app › 🔎 Box check</small>
    </div>
    <div style="background: #fff; border-radius: 1rem; box-shadow: 0 0 0 1px #e5e9ed; overflow: hidden">
        @forelse ($rows as $r)
            <div style="display: grid; grid-template-columns: 6rem 7rem 1.4fr 1.6fr 9rem; gap: .8rem; padding: .7rem 1rem; border-top: 1px solid #eef1f4; align-items: center; font-size: .9rem">
                <small style="color: #5b6b78">{{ $r['at']?->format('g:i A') }}</small>
                <a href="{{ $historyUrl($r['boxId']) }}" style="font-weight: 800; text-decoration: underline">{{ $r['box'] }}</a>
                <b style="color: {{ ['bad' => '#c0392b', 'warn' => '#b45309', 'ok' => '#1f8a5b'][$r['result']] ?? '#0e2433' }}">{{ $r['title'] }}</b>
                <span style="color: #5b6b78">{{ $r['todo'] }}</span>
                <small>{{ $r['who'] }}</small>
            </div>
        @empty
            <div style="padding: 1rem; color: #5b6b78">No box checks{{ $problems ? ' with a problem' : '' }} this day.</div>
        @endforelse
    </div>
</div>
</x-filament-panels::page>
DISPATCH_FILE_END_5

# ---------------------------------------------------------------- resources/views/filament/scan/app.blade.php
mkdir -p 'resources/views/filament/scan'
cat > 'resources/views/filament/scan/app.blade.php' <<'DISPATCH_FILE_END_6'
@php
    $ring = fn (int $done, int $total, int $len = 289) => $len - ($total > 0 ? round($len * min($done, $total) / $total) : 0);
    $condOrder = array_keys($conditions);
@endphp
<x-filament-panels::page>
<div class="ds-sa" x-data x-on:scan-app-result.window="if (navigator.vibrate) navigator.vibrate($event.detail.status === 'success' ? 60 : [80, 60, 80])">

    {{-- ============================== start ============================== --}}
    @if ($screen === 'home')
        <section class="ds-sa__screen ds-sa__home" wire:key="home">
            <header class="ds-sa__hello">
                <span><small>{{ $place }}</small><strong>{{ $greeting }}, {{ $firstName }}</strong></span>
                @include('filament.chat.bubble', ['url' => \App\Filament\Scan\Pages\Chat::getUrl()])
                <button type="button" class="ds-sa__help" x-on:click="$dispatch('open-help', { slug: 'scan-tips' })" aria-label="Help">?</button>
                @include('filament.partials.app-me', ['initials' => $initials, 'name' => trim(auth()->user()?->first_name.' '.auth()->user()?->last_name), 'place' => $place, 'help' => 'scan-tips'])
            </header>

            @if (! $homeReady)
                <span class="hidden" wire:init="loadHome"></span>
            @endif
            @if ($resume)
                <button type="button" class="ds-sh__resume" wire:click="continueLast">
                    <span class="ds-sh__ring" style="--p: {{ $resume['pct'] }}"><b>{{ $resume['pct'] }}%</b></span>
                    <span class="ds-sh__resumetext"><small>Continue · {{ $resume['label'] }}</small><strong>{{ $resume['name'] }}</strong><small>{{ $resume['done'] }} of {{ $resume['total'] }} done · {{ $resume['total'] - $resume['done'] }} left</small></span>
                    <span class="ds-sh__go">Continue ›</span>
                </button>
            @endif
            <div class="ds-sh__stats">
                <span><b>{{ number_format($today['scans']) }}</b><small>scanned today</small></span>
                <span><b>{{ number_format($today['photos']) }}</b><small>photos</small></span>
                <span @class(['is-bad' => $today['problems'] > 0])><b>{{ $today['problems'] }}</b><small>{{ \Illuminate\Support\Str::plural('problem', $today['problems']) }}</small></span>
            </div>
            @if ($modes)
                @php
                    $tiles = collect($modes)->map(fn ($m, $key) => $m + ['key' => $key, 'n' => (int) ($waiting[$key] ?? 0)] + \App\Support\ScanModes::look($key));
                    // Part 57: Sort to trips (warehouse with routes) opens its own screen
                    if (\App\Support\Warehouses\Sorter::allowed(auth()->user())) {
                        $sortN = \App\Support\Warehouses\Sorter::openCount(auth()->user()); // Part 68: direct, hub and warehouse trips
                        $sortTile = ['key' => 'sort', 'label' => 'Sort to trips', 'sub' => 'Direct, hub or warehouse trips · scan any box', 'icon' => 'sort', 'n' => $sortN,
                            'url' => \App\Filament\Scan\Pages\SortTrips::getUrl(), 'group' => 'Daily work', 'color' => '#f2c94c'];
                        $after = $tiles->has('pick') ? 'pick' : 'unload';
                        $tiles = $tiles->flatMap(fn ($t, $k) => $k === $after ? [$k => $t, 'sort' => $sortTile] : [$k => $t]);
                        if (! $tiles->has('sort')) {
                            $tiles->put('sort', $sortTile);
                        }
                    }
                    // Part 121 (board 151): Customer pickup opens its own screen (the boxes waiting for their customer here)
                    if (\App\Filament\Scan\Pages\CustomerPickup::canAccess()) {
                        $tiles->put('pickup', ['key' => 'pickup', 'label' => 'Customer pickup', 'sub' => 'The customer gets the boxes here', 'icon' => 'pickup',
                            'n' => \App\Filament\Scan\Pages\CustomerPickup::waitingCount(), 'url' => \App\Filament\Scan\Pages\CustomerPickup::getUrl(), 'group' => 'Daily work', 'color' => '#e879a6']);
                    }
                    // Part 129 (boards 160–160c): Box check — scan one box, see why it cannot be loaded or received
                    if (\App\Filament\Scan\Pages\BoxCheck::canAccess()) {
                        $tiles->put('boxcheck', ['key' => 'boxcheck', 'label' => 'Box check', 'sub' => 'Why it cannot be loaded or received', 'icon' => 'boxcheck',
                            'n' => null, 'url' => \App\Filament\Scan\Pages\BoxCheck::getUrl(), 'group' => 'Daily work', 'color' => '#38bdf8']);
                    }
                    $groups = $tiles->groupBy('group');
                    $groupOrder = ['Daily work', 'Between warehouses', 'Port and hubs', 'In the warehouse'];
                    $groups = $groups->sortBy(fn ($g, $name) => array_search($name, $groupOrder, true));
                @endphp
                @foreach ($groups as $name => $group)
                    <p class="ds-sa__label">{{ $name }}</p>
                    <div class="ds-sh__grid">
                        @php
                            // Part 58b: cards always pair up in 2 columns. Sort to trips is a wide card on top,
                            // and if a group still has an odd count its last card spans the full row.
                            $list = $group->sortBy(fn ($t) => $t['key'] === 'sort' ? -1 : ($homeReady && $t['n'] > 0 ? 0 : 1))->values();
                            $paired = $list->reject(fn ($t) => $t['key'] === 'sort')->count();
                            $lastKey = $paired % 2 === 1 ? $list->last()['key'] : null;
                        @endphp
                        @foreach ($list as $t)
                            @php $wide = $t['key'] === 'sort' || $t['key'] === $lastKey; @endphp
                            @if (! empty($t['url']))
                            <a href="{{ $t['url'] }}" @class(['ds-sh__tile', 'is-wide' => $wide, 'is-done' => ! $t['n']]) style="--c: {{ $t['color'] }}" wire:key="tile-{{ $t['key'] }}">
                                <span class="ds-sh__chip">@include('filament.scan.icon', ['name' => $t['icon']])</span>
                                <strong>{{ $t['label'] }}</strong>
                                <small>{{ $t['sub'] }}</small>
                                <span @class(['ds-sh__badge', 'is-on' => $t['n']])>{{ $t['n'] ? $t['n'].' to do' : '✓' }}</span>
                            </a>
                            @else
                            <button type="button" @class(['ds-sh__tile', 'is-wide' => $wide, 'is-done' => $homeReady && ! $t['n']]) style="--c: {{ $t['color'] }}" wire:click="open('{{ $t['key'] }}')" wire:key="tile-{{ $t['key'] }}">
                                <span class="ds-sh__chip">@include('filament.scan.icon', ['name' => $t['icon']])</span>
                                <strong>{{ $t['label'] }}</strong>
                                <small>{{ $t['sub'] }}</small>
                                <span @class(['ds-sh__badge', 'is-wait' => ! $homeReady, 'is-on' => $homeReady && $t['n']])>{{ ! $homeReady ? '···' : ($t['n'] ? $t['n'].' to do' : '✓') }}</span>
                            </button>
                            @endif
                        @endforeach
                    </div>
                @endforeach
            @else
                <div class="ds-sa__note">Your account can't scan here. Ask the office to set your account to Warehouse or Company.</div>
            @endif
            <div class="ds-sh__opening" wire:loading.flex wire:target="open,continueLast">
                <i></i><i></i><i></i><i></i><small>Opening…</small>
            </div>
            <footer class="ds-sa__foot">
                <span class="ds-sa__online"><i></i>Online · every scan is saved</span>
                <span class="ds-sa__footlinks">
                    <button type="button" class="ds-pwa-install" onclick="window.dsInstallApp && window.dsInstallApp()">Install app</button>
                    <form method="POST" action="{{ filament()->getLogoutUrl() }}">@csrf<button type="submit">Sign out</button></form>
                </span>
            </footer>
        </section>
    @endif

    {{-- ============================== pick ============================== --}}
    @if ($screen === 'pick' && $def)
        <section class="ds-sa__screen ds-sa__pick" wire:key="pick-{{ $this->mode }}">
            <button type="button" class="ds-sa__pill" wire:click="home"><span aria-hidden="true">‹</span> Back</button>
            <header class="ds-sa__title ds-sa__title--help"><span><small>{{ $def['label'] }}{{ $this->mode === 'hub_load' && auth()->user()?->logistichub_id ? ' · '.\App\Support\Hubs\HubAreas::name((int) auth()->user()->logistichub_id) : '' }}</small><strong>Choose the {{ in_array($this->mode, ['load', 'hub_load'], true) ? 'truck' : $def['kind'] }}</strong></span><button type="button" class="ds-sa__help" x-on:click="$dispatch('open-help', { slug: '{{ \App\Support\Help\Help::forScanMode($this->mode) }}' })" aria-label="Help">?</button></header>

            @if ($this->mode === 'pick')
                @php($mineList = $choices->where('mine', true)->values())
                @php($openList = $choices->where('mine', false)->values())
                <p class="ds-sa__label">My trips</p>
                @forelse ($mineList as $i => $c)
                    <button type="button" class="ds-pk__mine" wire:click="pick({{ $c['id'] }})" x-on:click="window.dsWarmCamera && window.dsWarmCamera()" wire:key="pm-{{ $c['id'] }}">
                        <span class="ds-pk__row"><b>{{ $c['name'] }}</b><em>Open ›</em></span>
                        @if ($c['sub'])<small>{{ $c['sub'] }}</small>@endif
                        <span class="ds-pk__bar"><i style="width: {{ $c['total'] ? round($c['done'] / $c['total'] * 100) : 0 }}%"></i></span>
                        <small class="is-num">{{ $c['done'] }} of {{ $c['total'] }} picked</small>
                    </button>
                @empty
                    <div class="ds-sa__note">No trip given to you yet. Take one below, or ask the office.</div>
                @endforelse
                <p class="ds-sa__label">No picker yet · your hub</p>
                @forelse ($openList as $c)
                    <div class="ds-pk__open" wire:key="po-{{ $c['id'] }}">
                        <span><b>{{ $c['name'] }}</b><small>{{ $c['total'] }} {{ \Illuminate\Support\Str::plural('box', $c['total']) }}{{ $c['sub'] ? ' · '.$c['sub'] : '' }}</small></span>
                        <button type="button" wire:click="takeTrip({{ $c['id'] }})" x-on:click="window.dsWarmCamera && window.dsWarmCamera()" wire:loading.attr="disabled">Take this trip</button>
                    </div>
                @empty
                    <div class="ds-sa__note">Every trip has a picker.</div>
                @endforelse
                <small class="ds-pk__foot">Trips of other people and trips already picked are not shown here.</small>
            @elseif (in_array($this->mode, ['load', 'hub_load'], true) && $choices->every(fn ($c) => isset($c['plate'])))
                {{-- Part 69: Load truck · the truck in front of you, grouped, leaving first --}}
                @php($withBoxes = $choices->filter(fn ($c) => $c['total'] > 0))
                @php($noBoxes = $choices->filter(fn ($c) => $c['total'] === 0)->values())
                @php($groups = $this->mode === 'hub_load'
                    ? ['mine' => ['Your delivery trips', 'from your hub to the customer']]
                    : ['direct' => ['Direct · routes', 'your trucks deliver to the customer'], 'hub' => ['⇢ To hubs', 'hub or partner hub delivers']])
                <p class="ds-lt__lead">Leaving today first. Pick the truck in front of you.</p>
                @foreach ($groups as $g => [$gTitle, $gSub])
                    @php($rows = $withBoxes->where('group', $g)->values())
                    @if ($rows->isNotEmpty())
                        <p class="ds-lt__group"><b>{{ $gTitle }}</b><small>{{ $gSub }}</small></p>
                        @foreach ($rows as $c)
                            <button type="button" @class(['ds-lt__row', 'is-finished' => $c['finished']]) style="--lt: {{ $c['color'] }}" wire:click="pick({{ $c['id'] }})" x-on:click="window.dsWarmCamera && window.dsWarmCamera(@js(\App\Support\ScanModes::scanner()['formats']))" wire:key="lt-{{ $c['id'] }}">
                                <i class="ds-lt__bar" aria-hidden="true"></i>
                                <span class="ds-lt__text">
                                    <b class="ds-lt__plate">{{ $c['plate'] }}</b>
                                    <span class="ds-lt__where"><b>{{ $c['label'] }}</b></span>
                                    <small>Trip {{ $c['trip'] }} · <span @class(['is-late' => $c['late']])>{{ $c['when'] }}</span>@if ($c['sub'] && str_contains((string) $c['sub'], 'hubs:')) · {{ $c['sub'] }}@endif{{ $c['finished'] ? (($c['active'] ?? true) ? ' · loaded' : ' · closed') : '' }}</small>
                                </span>
                                <span class="ds-lt__count"><b>{{ $c['done'] }}/{{ $c['total'] }}</b><small>loaded</small><span class="ds-lt__prog"><i style="width: {{ $c['total'] ? round($c['done'] / $c['total'] * 100) : 0 }}%"></i></span></span>
                            </button>
                        @endforeach
                    @endif
                @endforeach
                @if ($withBoxes->isEmpty())
                    <div class="ds-sa__note">No truck has boxes to load yet. The office puts boxes on a trip first.</div>
                @endif
                @if ($noBoxes->isNotEmpty())
                    <div class="ds-lt__empty" x-data="{ open: false }">
                        <button type="button" x-on:click="open = ! open"><b>{{ $noBoxes->count() }} {{ \Illuminate\Support\Str::plural('trip', $noBoxes->count()) }} with no boxes yet</b><span x-text="open ? '˄' : '˅'">˅</span></button>
                        <div x-show="open" x-cloak>
                            @foreach ($noBoxes as $c)
                                <span class="ds-lt__none" wire:key="ltn-{{ $c['id'] }}"><b>{{ $c['plate'] }}</b>{{ $c['label'] }} · Trip {{ $c['trip'] }}<em>0 boxes</em></span>
                            @endforeach
                        </div>
                    </div>
                @endif
            @else
            @forelse ($choices as $i => $c)
                <button type="button" @class(['ds-sa__choice', 'is-finished' => $c['finished']]) style="animation-delay: {{ $i * 50 }}ms" wire:click="pick({{ $c['id'] }})" x-on:click="window.dsWarmCamera && window.dsWarmCamera(@js(\App\Support\ScanModes::scanner()['formats']))" wire:key="c-{{ $c['id'] }}">
                    <span class="ds-sa__choicetext">
                        <strong>{{ $c['name'] }}</strong>
                        @if ($c['sub'])<small>{{ $c['sub'] }}</small>@endif
                        <small class="is-num">{{ $c['done'] }} of {{ $c['total'] }} scanned{{ $c['finished'] ? (($c['active'] ?? true) ? ' · finished' : ' · closed') : '' }}</small>
                    </span>
                    <span class="ds-sa__ring is-small">
                        <svg viewBox="0 0 110 110"><circle cx="55" cy="55" r="46" class="is-track"/><circle cx="55" cy="55" r="46" class="is-fill" style="stroke-dashoffset: {{ $ring($c['done'], $c['total']) }}"/></svg>
                        <span><b>{{ $c['total'] ? round($c['done'] / $c['total'] * 100) : 0 }}%</b></span>
                    </span>
                </button>
            @empty
                <div class="ds-sa__note">Nothing left to scan for {{ strtolower($def['label']) }}. Everything open is 100% scanned.</div>
            @endforelse
            @endif

            @if ($finishedCount)
                <button type="button" class="ds-sa__more" wire:click="toggleFinished">
                    {{ $showFinished ? 'Hide finished' : 'Show finished ('.$finishedCount.')' }}
                </button>
            @endif
        </section>
    @endif

    {{-- ============================== scan ============================== --}}
    @if ($screen === 'scan' && $def)
        <section @class(['ds-sa__screen', 'ds-sa__scan', 'is-pick' => $this->mode === 'pick']) wire:key="scan-{{ $this->mode }}-{{ $choice }}">
            @if ($aiFlag)
                <div class="ds-sa__aiflag" wire:key="aiflag-{{ $aiFlag->id }}">
                    <span class="ds-sa__aibadge">AI</span>
                    <span><b>{{ $aiFlag->invoice }} looks {{ strtolower($aiFlag->label()) }}?</b><small>{{ $aiFlag->note }}</small></span>
                    <button type="button" wire:click="aiFlagAnswer({{ $aiFlag->id }}, true)">Yes, mark it</button>
                    <button type="button" class="is-plain" wire:click="aiFlagAnswer({{ $aiFlag->id }}, false)">It's fine</button>
                </div>
            @elseif ($aiPending)
                <span wire:poll.8s class="hidden"></span>
            @endif
            <div class="ds-sa__cam" wire:ignore
                 x-data="barcodeScanner(@js(\App\Support\ScanModes::scanner()))">
                <video x-ref="video" playsinline muted autoplay></video>
                <div class="ds-sa__frame" x-bind:class="{ 'is-hit': flash }"><i></i><i></i><i></i><i></i><span x-show="scanning" class="ds-sa__sweep"></span></div>
                <p class="ds-sa__camtext" x-show="loading" x-cloak>Starting camera…</p>
                <p class="ds-sa__camtext is-error" x-show="error" x-text="error" x-cloak></p>
                <p class="ds-sa__camtext is-hint" x-show="hint && ! error" x-text="hint" x-cloak></p>
                @include('filament.scan.cam-extras', ['uploads' => true])

                <div class="ds-sa__controls">
                    <label class="ds-sa__type">
                        <input type="text" x-model="manualCode" x-on:keydown.enter.prevent="submitManual()" placeholder="Type or use a handheld scanner" autocomplete="off" autocapitalize="characters" spellcheck="false" enterkeyhint="go" aria-label="Box number">
                        <button type="button" x-on:click="submitManual()" aria-label="Find">→</button>
                    </label>
                    <div class="ds-sa__buttons">
                        <button type="button" class="ds-sa__round" x-show="torchSupported && scanning" x-on:click="toggleTorch()" x-bind:class="{ 'is-on': torchOn }" aria-label="Flashlight" x-cloak>
                            <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M9 2h6l-1 6h-4zM10 8h4v12a2 2 0 0 1-4 0z"/></svg>
                        </button>
                        <button type="button" class="ds-sa__shutter" x-on:click="toggle()" x-bind:aria-label="scanning ? 'Stop camera' : 'Start camera'">
                            <span x-bind:class="{ 'is-live': scanning }"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round"><path d="M4 8V5a1 1 0 0 1 1-1h3M16 4h3a1 1 0 0 1 1 1v3M20 16v3a1 1 0 0 1-1 1h-3M8 20H5a1 1 0 0 1-1-1v-3M7 12h10"/></svg></span>
                        </button>
                        <button type="button" class="ds-sa__round" x-show="scanning && cameras.length > 1" x-on:click.stop="listCameras(true).then(() => camList = ! camList)" x-bind:class="{ 'is-on': camList }" aria-label="Switch camera" x-cloak><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M4 8h3l2-3h6l2 3h3v11H4z"/><path d="M9.5 12.5a2.6 2.6 0 0 1 4.6-1.4M14.5 14a2.6 2.6 0 0 1-4.6 1.4"/><path d="m14.4 9.6-.1 1.7-1.6-.2M9.6 16.4l.1-1.7 1.6.2"/></svg></button>
                        <button type="button" class="ds-sa__round is-text" wire:click="finish">Done</button>
                    </div>
                </div>
            </div>

            <header class="ds-sa__bar">
                <button type="button" class="ds-sa__back" wire:click="back" aria-label="Back">‹</button>
                <span class="ds-sa__bartext"><small>{{ $def['label'] }}</small><strong>{{ $target['name'] ?? '' }}{{ ! empty($target['sub']) ? ' · '.$target['sub'] : '' }}</strong></span>
                <span class="ds-sa__ring is-tiny">
                    <svg viewBox="0 0 110 110"><circle cx="55" cy="55" r="46" class="is-track"/><circle cx="55" cy="55" r="46" class="is-fill" style="stroke-dashoffset: {{ $ring($progress['loaded'] ?? 0, $progress['total'] ?? 0) }}"/></svg>
                </span>
                <span class="ds-sa__count"><strong>{{ $progress['loaded'] ?? 0 }}</strong><small>of {{ $progress['total'] ?? 0 }}</small>@if ($space)<small class="ds-sa__space">{{ \App\Support\BoxSizes::fmt($space['loaded']) }}{{ $space['cap'] ? ' / '.$space['cap'] : '' }} space</small>@endif</span>
                @include('filament.chat.bubble', ['url' => \App\Filament\Scan\Pages\Chat::getUrl()])
                @include('filament.voice.mute')
                <button type="button" class="ds-sa__help" x-on:click="$dispatch('open-help', { slug: '{{ \App\Support\Help\Help::forScanMode($this->mode) }}' })" aria-label="Help">?</button>
            </header>

            <span class="hidden" wire:key="pz-{{ $sessionScans }}-{{ $status ?? 'none' }}-{{ $paused ? 1 : 0 }}" x-init="$dispatch('ds-scanner', { paused: @js($paused) })"></span>
            @if (! $extrasReady)
                <div @class(['ds-sx__skel', 'hidden' => ! in_array($this->mode, ['load', 'hub_load'], true)]) wire:init="loadExtras"><i></i><i></i><i></i><small>Load next and space: coming… you can scan already</small></div>
            @endif

            @if (count($team) > 1)
                <div class="ds-sx__team" aria-label="Who scanned">
                    @foreach (array_slice($team, 0, 4) as $m)<span @class(['is-me' => $m['me']])>{{ $m['name'] }} <b>{{ $m['n'] }}</b></span>@endforeach
                </div>
            @endif

            @if (! empty($hubCounts))
                {{-- board 62: one truck for more hubs --}}
                <div class="ds-hc" aria-label="Boxes per hub">
                    @foreach ($hubCounts as $hc)<span @class(['is-done' => $hc['total'] && $hc['done'] >= $hc['total']])>{{ $hc['hub'] }} <b>{{ $hc['done'] }}/{{ $hc['total'] }}</b></span>@endforeach
                </div>
            @endif

            @if ($this->mode === 'unload' && $trucks)
                @foreach ($trucks as $tk)
                    <div class="ds-sx__here"><b>🚚 Truck to {{ $tk['to'] }} is here</b><span>{{ $tk['onTruck'] }} on truck</span></div>
                @endforeach
            @endif

            @if (! $status && $loadNext && $loadNext['stop'])
                @include('filament.partials.load-next', ['next' => $loadNext, 'dark' => true])
            @endif

            @if (! $status && ! $bypass && $cityTopUp)
                <div class="ds-sx__citytop" wire:key="citytop-{{ $cityTopUp['key'] }}">
                    <b>✦ Room for {{ $cityTopUp['room'] }} more boxes</b>
                    <span>{{ $cityTopUp['same'] ? 'Same way' : 'Next province' }}: <b>{{ $cityTopUp['city'] }}, {{ $cityTopUp['province'] }}</b> · {{ $cityTopUp['boxes'] }} {{ Str::plural('box', $cityTopUp['boxes']) }}{{ $cityTopUp['days'] ? ', '.$cityTopUp['days'].' '.Str::plural('day', $cityTopUp['days']).' old' : '' }}.@if ($cityTopUp['section']) In section <b>{{ $cityTopUp['section'] }}</b>.@endif</span>
                    <button type="button" class="ds-sa__primary" wire:click="cityTopUpAdd(@js($cityTopUp['key']))">Scan them now</button>
                    <button type="button" class="ds-sa__secondary" wire:click="cityTopUpSkip">No thanks</button>
                </div>
            @endif

            {{-- Part 78 (board 117): the unmanifested box was recorded --}}
            @if ($unmDone && ! $status)
                @php([$unmT, $unmM] = array_pad(explode('|', $unmDone, 2), 2, ''))
                <div class="ds-um__done" wire:key="umdone">
                    <b>{{ $unmT }}</b>
                    @if ($unmM !== '')<p class="ds-snap__mail">{{ $unmM }}</p>@endif
                </div>
            @endif

            @if ($which)
                @include('filament.partials.which-box', ['which' => $which, 'phone' => true, 'choose' => 'chooseBox', 'cancel' => 'skipBox'])
            @endif

            @if ($this->mode === 'pick')
                @php($allPicked = ($progress['total'] ?? 0) > 0 && ($progress['loaded'] ?? 0) >= $progress['total'])
                @php($nextGroup = collect($pickGroups)->first(fn ($g) => collect($g['boxes'])->contains(fn ($b) => ! $b['picked'] && ! $b['missing'])))
                @php($nextBox = $nextGroup ? collect($nextGroup['boxes'])->first(fn ($b) => ! $b['picked'] && ! $b['missing']) : null)
                @php($hereLeft = $nextGroup ? collect($nextGroup['boxes'])->filter(fn ($b) => ! $b['picked'] && ! $b['missing'])->count() : 0)
                @php($allLeft = max(0, ($progress['total'] ?? 0) - ($progress['loaded'] ?? 0)))
                {{-- board 55: the next box on the camera, a short message after each scan, the list in a pull-up sheet --}}
                @if ($nextBox)
                    <span class="ds-pk__next" wire:key="pk-next-{{ $nextBox['id'] }}">Next: {{ \Illuminate\Support\Str::before($nextGroup['name'], ' · ') }} · {{ $nextBox['code'] }}</span>
                @endif
                @if ($pickResult)
                    {{-- board 56: dark glass; Picked goes small after 4 s (📌 Keep holds it); yellow and red stay until OK or the next scan --}}
                    @php($tone = $pickResult['tone'])
                    <div class="ds-pk__msg" wire:key="pk-msg-{{ $pickSeq }}"
                         x-data="{ on: true, small: false, pinned: false, left: 4000, sticky: @js($tone !== 'ok') }"
                         x-init="window.dsResultSound && window.dsResultSound(@js($tone)); if (! sticky) { const t = setInterval(() => { if (pinned) return; left -= 250; if (left <= 0) { clearInterval(t); small = true; } }, 250); }">
                        <div @class(['ds-pk__toast', 'is-ok' => $tone === 'ok', 'is-warn' => $tone === 'warn', 'is-bad' => $tone === 'bad']) x-show="on && ! small" x-transition.opacity>
                            <span class="ds-pk__sign">{{ $tone === 'ok' ? '✓' : ($tone === 'bad' ? '✕' : '!') }}</span>
                            <span class="ds-pk__words"><b>{{ preg_replace('/^✕\s*/u', '', $pickResult['title']) }}</b><small>{{ $pickResult['code'] ? $pickResult['code'].' · ' : '' }}{{ $pickResult['why'] }}</small></span>
                            @if ($pickResult['undo'])
                                <button type="button" class="ds-pk__undo2" wire:click="undoPick({{ $pickResult['undo'] }})">↶ Undo</button>
                            @endif
                            @if ($tone !== 'ok')
                                <button type="button" class="ds-pk__ok" x-on:click="on = false">OK</button>
                            @endif
                        </div>
                        <div class="ds-pk__after" x-show="on && ! small">
                            <template x-if="! sticky && ! pinned"><span class="ds-pk__timer"><i x-bind:style="'width:' + (left / 40) + '%'"></i></span></template>
                            <small x-text="sticky ? 'Stays until the next scan or OK' : (pinned ? 'Kept on screen' : 'Goes small in 4 s')"></small>
                            <template x-if="! sticky"><button type="button" x-on:click="pinned = ! pinned" x-text="pinned ? 'Let it go' : '📌 Keep'"></button></template>
                        </div>
                        @if ($tone === 'ok')
                            <span class="ds-pk__last" x-show="on && small" x-cloak>
                                <b>Last: {{ $pickResult['code'] }} ✓</b>
                                @if ($pickResult['undo'])
                                    <button type="button" wire:click="undoPick({{ $pickResult['undo'] }})">↶ Undo</button>
                                @endif
                            </span>
                        @endif
                    </div>
                @endif
                <div class="ds-pk__sheet2" x-data="{ open: false }" x-bind:class="{ 'is-open': open }" wire:key="pk-sheet" wire:poll.6s.visible>
                    <button type="button" class="ds-pk__peek" x-on:click="open = ! open">
                        <span class="ds-sa__grab"></span>
                        <span class="ds-pk__peekrow">
                            <span>
                                @if ($allPicked)
                                    <b>✓ All {{ $progress['total'] }} boxes picked</b><small>Bring them to the truck</small>
                                @elseif ($nextGroup)
                                    <b>Next: {{ $nextGroup['name'] }}</b><small>{{ $hereLeft }} {{ \Illuminate\Support\Str::plural('box', $hereLeft) }} here · {{ $allLeft }} left in all</small>
                                @else
                                    <b>{{ $allLeft }} left</b><small>The rest are marked not found</small>
                                @endif
                            </span>
                            <em x-text="open ? 'Hide ˅' : 'List ˄'">List ˄</em>
                        </span>
                        <span class="ds-pk__bar"><i style="width: {{ ($progress['total'] ?? 0) ? round(($progress['loaded'] ?? 0) / $progress['total'] * 100) : 0 }}%"></i></span>
                    </button>
                    @if ($allPicked)
                        <button type="button" class="ds-sa__primary ds-pk__goload" wire:click="goLoad">Go to Load truck</button>
                    @endif
                    <div class="ds-pk__list" x-show="open" x-cloak>
                        @foreach ($pickGroups as $g)
                            <div class="ds-pk__group" wire:key="pg-{{ md5($g['name']) }}">
                                <span class="ds-pk__gh"><b><i style="background: {{ $g['color'] }}"></i>{{ $g['name'] }}</b><small @class(['is-done' => $g['done'] >= $g['total']])>{{ $g['done'] }} of {{ $g['total'] }}</small></span>
                                <span class="ds-pk__boxes">
                                    @foreach ($g['boxes'] as $b)
                                        @if ($b['picked'])
                                            <span @class(['ds-pk__box', 'is-picked', 'is-mine' => $b['byId'] === auth()->id()]) title="Picked by {{ $b['by'] }}">✓ {{ $b['code'] }}<small>{{ $b['byId'] === auth()->id() ? 'you' : $b['by'] }}</small></span>
                                        @elseif ($b['missing'])
                                            <span class="ds-pk__box is-missing" title="Not found by {{ $b['missBy'] }}">? {{ $b['code'] }}<small>not found</small></span>
                                        @else
                                            <button type="button" @class(['ds-pk__box', 'is-combo' => $b['combo']]) wire:click="notFound({{ $b['id'] }})" wire:confirm="Can't find {{ $b['code'] }} in its place? Mark it not found.">{{ $b['code'] }}@if ($b['combo'])<small>combo</small>@endif</button>
                                        @endif
                                    @endforeach
                                </span>
                            </div>
                        @endforeach
                        <small class="ds-pk__foot">Scan each box you take. Tap a box you cannot find to mark it not found. Every phone on this trip sees the same list.</small>
                    </div>
                </div>
            @elseif ($bypass)
                <div class="ds-sa__sheet is-warn" wire:key="bypass-{{ $bypass['code'] }}">
                    <span class="ds-sa__grab"></span>
                    @if ($bypass['need'] === 'office')
                        <p class="ds-sa__msg"><b>{{ $bypass['title'] }}: office only.</b> Ask the office to allow {{ $bypass['code'] }}. Keep the box aside until they answer.</p>
                        <button type="button" class="ds-sa__primary" wire:click="askOffice">Ask the office</button>
                    @else
                        <span class="ds-sa__hit"><span><small class="ds-ld__kicker">{{ $bypass['title'] }} · load anyway</small><strong>{{ $bypass['code'] }}</strong></span></span>
                        <p class="ds-sa__msg"><b>Why? (the office sees this)</b></p>
                        <div class="ds-sx__reasons">@foreach ($bypassReasons as $r)<button type="button" wire:click="bypassWith(@js($r))">{{ $r }}</button>@endforeach</div>
                    @endif
                    <button type="button" class="ds-sa__secondary" wire:click="cancelBypass">Cancel</button>
                </div>
            @elseif (($status === 'success' || $addPhoto) && $box)
                <div @class(['ds-sa__sheet', 'is-ok' => ! $addPhoto, 'is-warn' => $addPhoto]) wire:key="ok-{{ $invoiceId }}-{{ $sessionScans }}{{ $addPhoto ? '-later' : '' }}">
                    <span class="ds-sa__grab"></span>
                    @if ($addPhoto)
                        {{-- Part 78 (board 117): verified before, the phone hung: add the photo now --}}
                        <div class="ds-sa__hit ds-ap">
                            <span class="ds-sa__mark is-warn">↺</span>
                            <span><strong>{{ $box->invoice }}</strong><small>{{ $message }}</small></span>
                        </div>
                        <p class="ds-ap__note">{{ $shots->isEmpty() ? 'No photo yet for this box.' : $shots->count().' '.\Illuminate\Support\Str::plural('photo', $shots->count()).' already.' }} Add one now: saved as the Unload photo, marked “added later”. Not counted again.</p>
                    @else
                    <div class="ds-sa__hit">
                        <span class="ds-sa__mark is-ok"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="3" stroke-linecap="round" stroke-linejoin="round"><path d="m5 12.5 4.5 4.5L19 7.5"/></svg></span>
                        <span><strong>{{ $box->invoice }}</strong><small>{{ $def['ok'] }}@if (preg_match('/ · (\d+) of (\d+)/', (string) $message, $sameM)) <b class="ds-which__of">{{ $sameM[1] }} of {{ $sameM[2] }} with this number</b>@endif</small></span>
                        @if ($boxSize && $boxSize['space'] != 1)<em class="ds-sa__size">{{ $boxSize['name'] }} · takes {{ \App\Support\BoxSizes::fmt($boxSize['space']) }} space</em>@elseif ($box->boxtype)<em>{{ $box->boxtype }}</em>@endif
                    </div>
                    @endif
                    @if ($this->mode === 'count')<p class="ds-sa__msg">{{ $message }}</p>@endif
                    @if (\App\Support\Chat\Chats::ready())
                        <a href="{{ \App\Filament\Scan\Pages\Chat::getUrl(['box' => $box->invoice]) }}" class="ds-sa__boxchat">💬 Chat tungkol sa box na ito</a>
                    @endif
                    @if ($route)
                        <div @class(['ds-sx__tile', 'is-truck' => ($route['kind'] ?? '') === 'truck']) style="--sx: {{ $route['color'] ?? '#1d6fb8' }}">
                            <small>{{ match ($route['kind'] ?? '') { 'truck' => 'Carry this box to', 'wrong' => 'Careful', default => 'Put this box in' } }}</small>
                            <strong @class([\App\Support\Boxes\Sections::codeSize(($route['kind'] ?? '') === 'truck' ? 'TR' : ($route['code'] ?? ''))])>{{ ($route['kind'] ?? '') === 'truck' ? 'TRUCK' : $route['code'] }}</strong>
                            <span>{{ ($route['kind'] ?? '') === 'truck' ? $route['name'].(! empty($route['plate']) ? ' · '.$route['plate'] : '') : $route['name'] }}</span>
                            @if (($route['kind'] ?? '') === 'truck')<em>✓ Already loaded on trip {{ $route['trip'] }}. No need to scan it again.</em>@endif
                            @if (! empty($route['why']))<em>{{ $route['why'] }}</em>@endif
                            {{-- Part 89 (board 124), shown on the phone too (Part 120b): which lane of the section --}}
                            @if (($route['kind'] ?? '') !== 'truck' && ! empty($route['lane']))<em style="font-weight: 900">{{ $route['lane'] === 'combo' ? '🟧 COMBO LANE' : '🟦 SINGLE LANE' }}</em>@endif
                            @if (! empty($route['pending']))<em>Then scan the QR on section {{ $route['code'] }}.</em>@endif
                            @if (! empty($route['spot']) && $route['spot'] !== 'skip')<em>✓ Spot {{ $route['spot'] }}</em>@elseif (($route['spot'] ?? null) === 'skip')<em>No spot · in section {{ $route['code'] }}</em>@endif
                        </div>
                        @if (! empty($route['spots']) && empty($route['spot']))
                            <span class="ds-sx__spoth">Spot? scan its QR, tap one, or skip</span>
                            <span class="ds-sx__spots">@foreach ($route['spots'] as $sp)<button type="button" wire:click="setSpot({{ $sp['id'] }})">{{ $sp['code'] }}</button>@endforeach</span>
                            <button type="button" class="ds-sx__skip" wire:click="setSpot">Skip · just section {{ $route['code'] }}</button>
                        @endif
                        @if (($route['kind'] ?? '') === 'truck')
                            <button type="button" class="ds-sx__link" wire:click="putInSection">Put in section instead</button>
                        @endif
                    @endif
                    @if ($hubTrip)
                        <div @class(['ds-ws__trip', 'is-new' => $hubTrip['kind'] === 'new', 'is-anyway' => $hubTrip['kind'] === 'anyway'])>
                            <small>{{ $hubTrip['kind'] === 'new' ? 'Trip full · goes on a new trip' : 'Goes on trip' }}</small>
                            <b class="ds-ws__to">→ {{ $hubTrip['trip'] }}</b>
                            <small>{{ $hubTrip['why'] }}</small>
                            @if ($hubTrip['kind'] === 'new' && ! empty($hubTrip['full']))
                                <button type="button" wire:click="hubAnyway" wire:loading.attr="disabled">Add anyway to {{ $hubTrip['full']['number'] }}</button>
                            @endif
                        </div>
                    @endif
                    @if ($setInfo)
                        <div @class(['ds-sx__set', 'is-'.$setInfo['kind']])>
                            <span><b>{{ $setInfo['name'] }}</b> · box {{ $setInfo['n'] }} of {{ $setInfo['of'] }}</span>
                            <span class="ds-sx__dots">@for ($i = 1; $i <= min(12, $setInfo['of']); $i++)<i @class(['is-on' => $i <= $setInfo['n']])></i>@endfor</span>
                            <small>{{ $setInfo['text'] }}</small>
                            @if (! empty($setInfo['rows']))
                                <ul class="ds-sx__setrows">@foreach ($setInfo['rows'] as $sr)<li><span>{{ $sr['i'] }}</span>{{ $sr['t'] }}</li>@endforeach</ul>
                            @endif
                            @foreach ($setInfo['add'] ?? [] as $sa)
                                <button type="button" class="ds-sx__setadd" wire:click="addSetBox({{ $sa['id'] }})">Bring {{ $sa['invoice'] }} from section {{ $sa['section'] ?? '?' }} · add to truck</button>
                            @endforeach
                        </div>
                    @endif
                    @if ($spot)
                        <div @class(['ds-ld__spot', 'is-'.$spot['zone'], 'is-sea' => ! empty($spot['hub'])])><strong>{{ ! empty($spot['hub']) ? 'Put at the '.mb_strtoupper(\App\Models\Maps\TripStop::ZONES[$spot['zone']] ?? $spot['zone']) : (\App\Models\Maps\TripStop::ZONES[$spot['zone']] ?? '') }}</strong><span>{{ ! empty($spot['hub']) ? $spot['hub'].' (stop '.$spot['stop'].')' : 'Stop '.$spot['stop'] }} · {{ ['front' => 'deep inside, next to the cab', 'middle' => 'in the middle', 'back' => 'near the door'][$spot['zone']] ?? '' }}</span></div>
                    @endif
                    <div class="ds-sa__who">
                        <span>{{ mb_strtoupper(mb_substr($box->receiver_name ?? '?', 0, 2)) }}</span>
                        <span><strong>{{ \Illuminate\Support\Str::title($box->receiver_name) }}</strong><small>{{ collect([$box->receiver_barangay, $box->receiver_city, $this->mode === 'unload' ? $box->receiver_province : null])->filter()->map(fn ($p) => \Illuminate\Support\Str::title($p))->join(', ') }}</small></span>
                    </div>
                    @if ($this->mode === 'unload' && ! $addPhoto && \App\Support\Boxes\LabelChecks::ready())
                        @if ($labelOpen)
                            <div class="ds-lc" wire:key="lc-{{ $invoiceId }}">
                                <b>What is different on the box?</b>
                                <small>System says: {{ \Illuminate\Support\Str::title($box->receiver_name) }} · {{ collect([$box->receiver_city, $box->receiver_province])->filter()->map(fn ($p) => \Illuminate\Support\Str::title($p))->join(', ') ?: 'no city' }}</small>
                                <span class="ds-lc__kinds">
                                    @foreach (\App\Models\Boxes\BoxLabelCheck::KINDS as $k => $l)
                                        <button type="button" wire:click="setLabelKind('{{ $k }}')" @class(['is-on' => $labelKind === $k])>{{ $l }}</button>
                                    @endforeach
                                </span>
                                @if ($labelKind !== 'place')
                                    <input type="text" wire:model="labelName" placeholder="Name on the box" aria-label="Name on the box">
                                    @error('labelName')<small class="ds-lc__err">{{ $message }}</small>@enderror
                                @endif
                                @if ($labelKind !== 'name')
                                    <span class="ds-lc__two"><input type="text" wire:model="labelCity" placeholder="City on the box" aria-label="City on the box"><input type="text" wire:model="labelProvince" placeholder="Province on the box" aria-label="Province on the box"></span>
                                    @error('labelCity')<small class="ds-lc__err">{{ $message }}</small>@enderror
                                @endif
                                <small class="ds-lc__hint">Take a photo of the label with the photo buttons below{{ $this->photoRequired() ? ' (required)' : ' (optional)' }}.</small>
                                <button type="button" class="ds-sa__primary ds-lc__go" wire:click="saveLabel">Put in Check address</button>
                                <button type="button" class="ds-lc__cancel" wire:click="cancelLabel">Cancel</button>
                            </div>
                        @elseif ($labelSent)
                            <p class="ds-lc__sent">✓ Office told: the label on this box is different.</p>
                        @else
                            <button type="button" class="ds-lc__open" wire:click="openLabel">Box says different</button>
                        @endif
                    @endif
                    {{-- Part 66: put on hold from the phone --}}
                    @if (\App\Support\Boxes\Holds::ready() && in_array($this->mode, ['unload', 'ship_receive', 'truck_receive'], true) && $status === 'success')
                        @if ($holdOpen)
                            <div class="ds-lc ds-hd" wire:key="hd-{{ $invoiceId }}">
                                <b>⏸ Put on hold</b>
                                <small>Customer or office asked. All boxes of this customer go on hold.</small>
                                <span class="ds-hd__types">
                                    @foreach ($this->holdTypes() as $t)
                                        <button type="button" wire:click="$set('holdType', {{ $t->id }})" @class(['is-on' => $holdType === $t->id])>{{ $t->issue_type }}</button>
                                    @endforeach
                                </span>
                                @error('holdType')<small class="ds-lc__err">{{ $message }}</small>@enderror
                                <label class="ds-hd__row"><span>Until</span><input type="date" wire:model="holdUntil" min="{{ now()->toDateString() }}" aria-label="Until"><small>empty: until released</small></label>
                                {{-- Part 73 (board 110): the same big camera as Unload; one photo at a time, up to 5 --}}
                                @if ($holdPhotos)
                                    <span class="ds-hd__shots">
                                        @foreach ($holdPhotos as $i => $hp)
                                            <span class="ds-hd__shot" wire:key="hp-{{ $i }}">@if (method_exists($hp, 'temporaryUrl'))<img src="{{ $hp->temporaryUrl() }}" alt="Hold photo {{ $i + 1 }}">@endif<button type="button" wire:click="removeHoldPhoto({{ $i }})" aria-label="Remove photo {{ $i + 1 }}">✕</button></span>
                                        @endforeach
                                    </span>
                                @endif
                                <div x-data="{ busy: false,
                                        async take() {
                                            if (this.busy) return;
                                            if (! window.dsTakePhoto) { this.$refs.file.value = ''; return this.$refs.file.click(); }
                                            this.busy = true;
                                            const f = await window.dsTakePhoto({ title: @js(($box->invoice ?? '').' · Hold · '.(count($holdPhotos) + 1).' of 5'), count: {{ count($holdPhotos) }}, auto: {{ (int) \App\Models\AppSetting::get('photos.auto_use', 3) }}, blurLimit: {{ (int) \App\Models\AppSetting::get('photos.blur_limit', 60) }} });
                                            if (! f) { this.busy = false; return; }
                                            const out = window.dsShrinkPhoto ? await window.dsShrinkPhoto(f) : f;
                                            $wire.upload('holdShot', out, () => $wire.addHoldShot().then(() => { this.busy = false }), () => { this.busy = false });
                                        } }">
                                    <input type="file" accept="image/*" capture="environment" x-ref="file" class="hidden" x-on:change="const f = $event.target.files[0]; if (f) { busy = true; $wire.upload('holdShot', f, () => $wire.addHoldShot().then(() => { busy = false }), () => { busy = false }) }">
                                    @if (count($holdPhotos) < 5)
                                        <button type="button" class="ds-hd__cam" x-on:click="take()" x-bind:disabled="busy"><span x-show="! busy">📷 Take photo ({{ count($holdPhotos) }}/5)</span><span x-show="busy" x-cloak>Uploading…</span></button>
                                        <small class="ds-hd__camtip">Big camera, same as Unload · tap to focus</small>
                                    @endif
                                </div>
                                @error('holdPhotos')<small class="ds-lc__err">{{ $message }}</small>@enderror
                                <input type="text" wire:model="holdNote" placeholder="Note · e.g. back on Dec 20" aria-label="Note">
                                <button type="button" class="ds-sa__primary ds-lc__go" wire:click="saveHold" wire:target="saveHold,holdPhotos" wire:loading.attr="disabled">Save · put on hold</button>
                                <button type="button" class="ds-lc__cancel" wire:click="cancelHold">Cancel</button>
                            </div>
                        @elseif (! \App\Support\Boxes\Holds::of($invoiceId) && $this->holdTypes()->isNotEmpty() && ! $labelOpen)
                            <button type="button" class="ds-lc__open ds-hd__open" wire:click="openHold">⏸ Put on hold</button>
                        @endif
                    @endif
                    @if ($needPhoto)
                        <p @class(['ds-lc__need', 'is-nag' => $photoNag > 0]) wire:key="need-{{ $photoNag }}">📷 A photo of this box is required. Take one, then scan the next box.</p>
                    @endif

                    @if ($this->photosOn())
                        @php($ci = max(0, (int) array_search($condition ?? 'good', $condOrder, true)))
                        <div class="ds-sa__seg" role="group" aria-label="How does the box look?">
                            <span class="ds-sa__segthumb is-{{ $condition ?? 'good' }}" style="left: calc(4px + {{ $ci }} * (100% - 8px) / 4)"></span>
                            @foreach ($conditions as $key => $label)
                                <button type="button" wire:click="setCondition('{{ $key }}')" @class(['is-on' => ($condition ?? 'good') === $key]) aria-pressed="{{ ($condition ?? 'good') === $key ? 'true' : 'false' }}"><i class="is-{{ $key }}"></i>{{ $label }}</button>
                            @endforeach
                        </div>
                        @if (in_array($condition, ['damaged', 'wet', 'open'], true))
                            <input type="text" class="ds-sa__note-in" wire:model.blur="note" maxlength="250" placeholder="What is wrong? (optional)" aria-label="What is wrong?">
                        @endif

                        <div class="ds-sa__photos ds-snap" wire:ignore data-ds-gallery
                             x-data="{ rendered: @js($shots->pluck('id')->all()), inv: {{ (int) $box->id }}, code: @js($box->invoice), busy: false, msg: null,
                                mine() { return window.dsPhotos ? window.dsPhotos.of(this.inv).filter((i) => ! this.rendered.includes(i.serverId)) : [] },
                                info() { return { invoiceId: this.inv, code: this.code, condition: $wire.condition, note: $wire.note, url: @js(route('scan.box-photo')) } },
                                async here() {
                                    if (this.busy) return; this.busy = true; this.msg = null;
                                    // Part 72 (board 108): the big camera over everything; the photo is taken only on the white button
                                    if (! window.dsPhotoCam) { this.busy = false; return this.app(); }
                                    const cond = { good: 'Good', damaged: 'Damaged', wet: 'Wet', open: 'Open' }[$wire.condition] || '';
                                    for (;;) {
                                        const f = await window.dsPhotoCam.open({ title: this.code + (cond ? ' · ' + cond : ''), count: this.mine().length + this.rendered.length });
                                        if (! f) { this.msg = 'Not saved. Tap Take photo again.'; break; }
                                        // Board 68: the photo big first · sharpness check · Retake or Use photo (used by itself only when sharp)
                                        const said = window.dsPhotoCheck ? await window.dsPhotoCheck(f, { auto: {{ (int) \App\Models\AppSetting::get('photos.auto_use', 3) }}, sharp: true, blurLimit: {{ (int) \App\Models\AppSetting::get('photos.blur_limit', 60) }} }) : 'use';
                                        if (said === 'use') { window.dsPhotos.add(f, this.info()); $wire.photoQueued(this.inv); break; }
                                    }
                                    this.busy = false;
                                },
                                app() { window.dispatchEvent(new CustomEvent('ds-scanner', { detail: { release: true } })); this.$refs.file.value = ''; this.$refs.file.click() },
                                picked(e) { const f = e.target.files[0]; if (f) { window.dsPhotos.add(f, this.info()); $wire.photoQueued(this.inv) } } }">
                            <input type="file" accept="image/*" capture="environment" x-ref="file" class="hidden" x-on:change="picked($event)">
                            @foreach ($shots as $shot)
                                <span class="ds-sa__shot" data-ds-photo="{{ $shot->url() }}"><img src="{{ $shot->url() }}" alt="Photo {{ $loop->iteration }}"><b class="is-done">✓</b></span>
                            @endforeach
                            <template x-for="it in mine()" :key="it.id">
                                <span class="ds-sa__shot" x-bind:data-ds-photo="it.failed ? null : it.thumb" x-on:click="it.failed && window.dsPhotos.retry(it)"><img :src="it.thumb" alt="Photo"><b :class="{ 'is-done': it.done, 'is-bad': it.failed }" x-text="it.failed ? 'Retry' : (it.done ? '✓' : it.p + '%')"></b></span>
                            </template>
                            <button type="button" class="ds-snap__here" x-on:click="here()" x-bind:disabled="busy">📷 Take photo</button>
                            <button type="button" class="ds-snap__app" x-on:click="app()">Camera app<small>close-up</small></button>
                            <p class="ds-snap__note" x-text="msg || (mine().length ? 'Uploads in the back. You can scan the next box now.' : (['damaged', 'wet', 'open'].includes($wire.condition) ? 'Damaged: take a photo. Camera app for a close-up with flash.' : (@js((bool) $needPhoto) ? 'Photo required · Take photo opens the big camera: aim, tap to focus, then the white button. More photos are fine.' : 'Photo optional · Take photo opens the big camera: aim, tap to focus, then the white button.')))"></p>

                        </div>
                        {{-- Part 72: a photo that is not Good made an Invoice issue --}}
                        <span class="hidden" x-data x-on:ds-photo-issue.window="$wire.$refresh()"></span>
                            @if (\App\Support\Boxes\DamageIssues::ready() && ($madeIssue = \App\Models\Invoiceissue::where('invoice_id', $box->id)->where('source', 'like', 'scan:%')->where('created_at', '>=', now()->subDay())->latest('id')->first()))
                                <p class="ds-snap__issue">→ Invoice issue made · {{ $madeIssue->boxissue?->issue_type ?? 'issue' }} · the office is told</p>
                                {{-- Part 75 (board 112): the damage email to the consolidator --}}
                                @if ($mailLine = \App\Support\Mail\DamageEmails::pendingFor($box->id))
                                    <p class="ds-snap__mail">{{ $mailLine }}<small>Photos you add now go in the same email.</small></p>
                                @endif
                            @endif
                    @endif
                    <button type="button" @class(['ds-sa__primary', 'is-light' => $this->photosOn() && ! $needPhoto]) wire:click="dismiss">{{ $needPhoto ? 'Take a photo first' : 'Scan next box' }}</button>
                </div>
            @elseif ($status === 'success' && $route)
                <div class="ds-sa__sheet is-ok" wire:key="placed-{{ $sessionScans }}">
                    <span class="ds-sa__grab"></span>
                    <div class="ds-sx__tile" style="--sx: {{ $route['color'] ?? '#1d6fb8' }}"><small>Saved in</small><strong>{{ $route['code'] }}</strong><span>{{ $route['name'] }}</span></div>
                    <p class="ds-sa__msg">{{ $message }}</p>
                    <button type="button" class="ds-sa__primary" wire:click="dismiss">Scan next box</button>
                </div>
            @elseif ($status === 'warning' && $wrongHub)
                <div class="ds-sa__sheet is-bad" wire:key="wronghub-{{ $sessionScans }}-{{ $wrongHub['code'] }}">
                    <span class="ds-sa__grab"></span>
                    <div class="ds-sa__hit is-shake">
                        <span class="ds-sa__mark is-bad">⛔</span>
                        <span><small class="ds-ld__kicker">{{ ['city' => 'Other city', 'wh' => 'Not for '.($wrongHub['trip'] ?? ''), 'full' => 'Truck full', 'hub' => 'Not for this trip'][$wrongHub['kind'] ?? ''] ?? 'Wrong hub' }}</small><strong>{{ ($wrongHub['kind'] ?? null) === 'full' ? $wrongHub['code'].' does not fit' : $wrongHub['code'].' is for '.$wrongHub['for'] }}</strong></span>
                    </div>
                    @if (($wrongHub['kind'] ?? null) === 'full')
                        <p class="ds-sa__msg">{{ $wrongHub['for'] }}. This box takes {{ $wrongHub['space'] }} space: it waits for the next {{ $wrongHub['province'] }} trip. Put it back{{ $wrongHub['section'] !== '—' ? ' in section '.$wrongHub['section'] : '' }}.</p>
                        <button type="button" class="ds-sa__primary" wire:click="dismiss">OK, put it back</button>
                        <button type="button" class="ds-sa__secondary" wire:click="loadAnyway">It still fits · load anyway</button>
                    @elseif (($wrongHub['kind'] ?? null) === 'wh')
                        <p class="ds-sa__msg">{{ $wrongHub['for'] }} is delivered from {{ $wrongHub['home'] }}. Not loaded: it stays here{{ $wrongHub['section'] !== '—' ? ', section '.$wrongHub['section'] : '' }}.</p>
                        <button type="button" class="ds-sa__primary" wire:click="dismiss">OK, put it back</button>
                        <button type="button" class="ds-sa__secondary" wire:click="loadAnyway">The office says load it</button>
                    @elseif (($wrongHub['kind'] ?? null) === 'hub')
                        <p class="ds-sa__msg">{{ $wrongHub['for'] }} goes {{ str_contains($wrongHub['home'], 'own trucks') ? 'with '.$wrongHub['home'] : 'to '.$wrongHub['home'] }}. Not loaded on {{ $wrongHub['trip'] }}: put it back{{ $wrongHub['section'] !== '—' ? ' in section '.$wrongHub['section'] : '' }}.</p>
                        <button type="button" class="ds-sa__primary" wire:click="dismiss">OK, put it back</button>
                        <button type="button" class="ds-sa__secondary" wire:click="loadAnyway">Deliver it on this trip anyway</button>
                    @elseif (($wrongHub['kind'] ?? null) === 'city')
                        <p class="ds-sa__msg">This trip goes to {{ $wrongHub['trip'] }}. Not loaded. Put it back in section {{ $wrongHub['section'] }}; it goes on a trip to its own city.</p>
                        <button type="button" class="ds-sa__primary" wire:click="dismiss">OK, put it back</button>
                        <button type="button" class="ds-sa__secondary" wire:click="loadAnyway">Add it to this trip anyway</button>
                    @else
                    <p class="ds-sa__msg">This trip goes to {{ $wrongHub['trip'] }}. Not loaded. Put it back in section {{ $wrongHub['section'] }} and tell the office.</p>
                    <button type="button" class="ds-sa__primary" wire:click="dismiss">OK, put it back</button>
                    <button type="button" class="ds-sa__secondary" wire:click="loadAnyway">The office says load it</button>
                    @endif
                </div>
            @elseif ($status === 'warning' && $early)
                <div class="ds-sa__sheet is-warn" wire:key="early-{{ $sessionScans }}-{{ $early['code'] }}">
                    <span class="ds-sa__grab"></span>
                    <div class="ds-sa__hit">
                        <span class="ds-sa__mark is-warn">!</span>
                        <span><small class="ds-ld__kicker">Too early</small><strong>{{ $early['code'] }} is for stop {{ $early['stop'] }}{{ $early['place'] ? ' ('.$early['place'].')' : '' }}</strong></span>
                    </div>
                    <p class="ds-sa__msg">It's delivered earlier, so it goes in later, {{ $early['zone'] === 'back' ? 'at the door' : 'in the middle' }}. Put it aside and load stop {{ $early['nextStop'] }} now.</p>
                    <button type="button" class="ds-sa__primary" wire:click="dismiss">OK, put aside</button>
                    <button type="button" class="ds-sa__secondary" wire:click="loadAnyway">Load it anyway</button>
                </div>
            @elseif ($status === 'warning')
                <div class="ds-sa__sheet is-warn" wire:key="warn-{{ $sessionScans }}-{{ md5($message) }}">
                    <span class="ds-sa__grab"></span>
                    <div class="ds-sa__hit">
                        <span class="ds-sa__mark is-warn">!</span>
                        <span><strong>{{ $box?->invoice ?? 'Check this box' }}</strong><small>{{ $message }}</small></span>
                    </div>
                    <button type="button" class="ds-sa__secondary" wire:click="dismiss">OK, scan next</button>
                </div>
            @elseif ($status === 'danger')
                <div class="ds-sa__sheet is-bad" wire:key="bad-{{ $sessionScans }}-{{ md5($message) }}">
                    <span class="ds-sa__grab"></span>
                    <div class="ds-sa__hit is-shake">
                        <span class="ds-sa__mark is-bad"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="3" stroke-linecap="round"><path d="M6 6l12 12M18 6 6 18"/></svg></span>
                        <span><strong>{{ $missing ?? $box?->invoice ?? 'Wrong box' }}</strong><small>Not on this {{ $def['kind'] }}</small></span>
                    </div>
                    <p class="ds-sa__msg">{{ $message }}</p>
                    @if ($missing && $this->mode === 'unload')
                        {{-- Part 78 (board 117): big camera + note; the email goes to the container's consolidator --}}
                        @if (! $unmOpen)
                            <button type="button" class="ds-sa__primary" wire:click="openUnm">📦 Record as unmanifested</button>
                        @else
                            @php($unmCon = ($unmC = \App\Models\Container::query()->find($this->choice)) && $unmC->consolidator_id ? \App\Models\Consolidator::whereKey($unmC->consolidator_id)->value('company_name') : null)
                            <div class="ds-lc ds-hd ds-um" wire:key="um-{{ $missing }}">
                                <b>Unmanifested box {{ $missing }}</b>
                                <small>{{ $unmC?->container_no }}{{ $unmCon ? ' · email goes to '.$unmCon.' (the container\'s consolidator)' : ' · no consolidator on this container: recorded, no email' }}</small>
                                @if ($unmPhotos)
                                    <span class="ds-hd__shots">
                                        @foreach ($unmPhotos as $i => $up)
                                            <span class="ds-hd__shot" wire:key="up-{{ $i }}">@if (method_exists($up, 'temporaryUrl'))<img src="{{ $up->temporaryUrl() }}" alt="Photo {{ $i + 1 }}">@endif<button type="button" wire:click="removeUnmPhoto({{ $i }})" aria-label="Remove photo {{ $i + 1 }}">✕</button></span>
                                        @endforeach
                                    </span>
                                @endif
                                <div x-data="{ busy: false,
                                        async take() {
                                            if (this.busy) return;
                                            if (! window.dsTakePhoto) { this.$refs.file.value = ''; return this.$refs.file.click(); }
                                            this.busy = true;
                                            const f = await window.dsTakePhoto({ title: @js($missing.' · Unmanifested · '.(count($unmPhotos) + 1)), note: 'The label first, then the box', count: {{ count($unmPhotos) }}, auto: {{ (int) \App\Models\AppSetting::get('photos.auto_use', 3) }}, blurLimit: {{ (int) \App\Models\AppSetting::get('photos.blur_limit', 60) }} });
                                            if (! f) { this.busy = false; return; }
                                            const out = window.dsShrinkPhoto ? await window.dsShrinkPhoto(f) : f;
                                            $wire.upload('unmShot', out, () => $wire.addUnmShot().then(() => { this.busy = false }), () => { this.busy = false });
                                        } }">
                                    <input type="file" accept="image/*" capture="environment" x-ref="file" class="hidden" x-on:change="const f = $event.target.files[0]; if (f) { busy = true; $wire.upload('unmShot', f, () => $wire.addUnmShot().then(() => { busy = false }), () => { busy = false }) }">
                                    @if (count($unmPhotos) < 8)
                                        <button type="button" class="ds-hd__cam" x-on:click="take()" x-bind:disabled="busy"><span x-show="! busy">📷 Take photo ({{ count($unmPhotos) }})</span><span x-show="busy" x-cloak>Uploading…</span></button>
                                        <small class="ds-hd__camtip">Big camera · photo of the label first</small>
                                    @endif
                                </div>
                                @error('unmPhotos')<small class="ds-lc__err">{{ $message }}</small>@enderror
                                <textarea wire:model="unmNote" rows="2" maxlength="500" placeholder="Note · e.g. label torn, no sticker" aria-label="Note"></textarea>
                                <button type="button" class="ds-sa__primary ds-lc__go" wire:click="saveUnm" wire:loading.attr="disabled" wire:target="saveUnm">Save</button>
                            </div>
                        @endif
                    @endif
                    <button type="button" class="ds-sa__secondary" wire:click="dismiss">Keep it aside, scan next</button>
                </div>
            @endif
        </section>
    @endif

    {{-- ============================== done ============================== --}}
    @if ($screen === 'done' && $def)
        <section class="ds-sa__screen ds-sa__done" wire:key="done">
            <span class="ds-sa__ring is-big">
                <svg viewBox="0 0 110 110"><circle cx="55" cy="55" r="48" class="is-track"/><circle cx="55" cy="55" r="48" class="is-fill is-ok" style="stroke-dasharray: 302; stroke-dashoffset: {{ $ring($progress['loaded'] ?? 0, $progress['total'] ?? 0, 302) }}"/></svg>
                <span><i><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.6" stroke-linecap="round" stroke-linejoin="round"><path d="m5 12.5 4.5 4.5L19 7.5"/></svg></i></span>
            </span>
            @php($complete = ($progress['total'] ?? 0) > 0 && ($progress['loaded'] ?? 0) >= $progress['total'])
            <h2>{{ $complete ? $def['done'] : ($progress['loaded'] ?? 0).' of '.($progress['total'] ?? 0).' scanned' }}</h2>
            <p>{{ $target['name'] ?? '' }}{{ ! empty($target['sub']) ? ' · '.$target['sub'] : '' }}</p>
            <div class="ds-sa__totals">
                <span><strong>{{ $sessionScans }}</strong><small>scanned now</small></span>
                <span><strong>{{ $today['photos'] }}</strong><small>photos today</small></span>
                <span><strong class="is-bad">{{ $today['problems'] }}</strong><small>problems today</small></span>
            </div>
            <p class="ds-sa__note">{{ $complete ? 'Everything on this '.$def['kind'].' is scanned. The office sees it right away.' : 'You can come back and finish later; every scan is already saved.' }}</p>
            @if ($topUp && $topUp['room'] >= 1)
                <div class="ds-sx__topup">
                    <strong>Room for about {{ \App\Support\BoxSizes::fmt($topUp['room']) }} more on the truck</strong>
                    @forelse ($topUp['boxes'] as $tb)
                        <div class="ds-sx__toprow" wire:key="tu-{{ $tb['id'] }}">
                            <span><b>{{ $tb['invoice'] }} · {{ $tb['name'] }}</b><small>{{ $tb['place'] }}{{ $tb['section'] ? ' · section '.$tb['section'] : '' }}{{ $tb['space'] != 1 ? ' · takes '.\App\Support\BoxSizes::fmt($tb['space']) : '' }}</small></span>
                            <button type="button" wire:click="topUpAdd({{ $tb['id'] }})">Add</button>
                        </div>
                    @empty
                        <small>No waiting boxes for these provinces.</small>
                    @endforelse
                    <small>Waiting boxes for the same provinces, oldest and priority first. Add one, then scan it onto the truck.</small>
                </div>
            @endif
            @if ($receiveResult)
                <div class="ds-sx__open">
                    <strong>{{ $receiveResult['got'] }} of {{ $receiveResult['of'] }} boxes received</strong>
                    @if (count($receiveResult['missing']))
                        <span>{{ $receiveResult['of'] - $receiveResult['got'] }} not scanned:</span>
                        @foreach ($receiveResult['missing'] as $rm)
                            <span class="ds-sx__miss"><span>{{ $rm['code'] }} <small>{{ $rm['sub'] }}</small></span></span>
                        @endforeach
                        <small>Look in the truck once more. Found it? Keep scanning.</small>
                    @else
                        <span>✓ Every box arrived.</span>
                    @endif
                    @if ($receiveResult['finished'])
                        <span>✓ Receiving finished.</span>
                    @else
                        <button type="button" class="ds-sa__secondary" wire:click="finishReceiving" wire:confirm="Finish receiving? Boxes not scanned get a Missing box issue each.">Finish receiving{{ ! empty($receiveResult['next']) ? ' · pass on to '.$receiveResult['next'] : '' }}</button>
                    @endif
                </div>
            @endif
            @if ($countResult)
                <div class="ds-sx__open">
                    <strong>{{ isset($countResult['title']) ? $countResult['code'].' · '.$countResult['title'] : 'Section '.$countResult['code'] }}: {{ $countResult['found'] }} found{{ $countResult['moved'] ? ' · '.$countResult['moved'].' moved in' : '' }}</strong>
                    @if (! empty($countResult['needs']))
                        <span>{{ count($countResult['needs']) }} saved for the office: {{ collect($countResult['needs'])->take(6)->map(fn ($n) => $n['code'].' ('.$n['kind'].')')->join(', ') }}{{ count($countResult['needs']) > 6 ? '…' : '' }}</span>
                    @endif
                    @if (count($countResult['missing']))
                        <span>{{ count($countResult['missing']) }} missing: {{ implode(', ', array_slice($countResult['missing'], 0, 12)) }}{{ count($countResult['missing']) > 12 ? '…' : '' }}</span>
                    @else
                        <span>✓ Nothing missing.</span>
                    @endif
                    <button type="button" class="ds-sa__secondary" wire:click="closeCount" wire:confirm="Close the count{{ isset($countResult['title']) ? '' : ' of section '.$countResult['code'] }}?">Close the count</button>
                </div>
            @endif
            @php($sameSets = collect($openSets)->filter(fn ($o) => count($o['missing']))->values())
            @php($otherSets = collect($openSets)->filter(fn ($o) => count($o['other'] ?? []))->values())
            @if ($sameSets->isNotEmpty())
                @if ($noReason)<p class="ds-sx__stop">⚠ {{ $noReason }} {{ $noReason === 1 ? 'customer has' : 'customers have' }} boxes left behind. You can still go: the office is told when the container is sealed.</p>@endif
                <div class="ds-sx__open">
                    <strong>{{ $sameSets->count() }} {{ $sameSets->count() === 1 ? 'customer is' : 'customers are' }} missing boxes</strong>
                    @foreach ($sameSets as $os)
                        <div class="ds-sx__openrow" wire:key="os-{{ $os['key'] }}">
                            <span><b>{{ $os['name'] }}</b> · {{ $os['have'] }} of {{ $os['of'] }} on the truck</span>
                            @foreach ($os['missing'] as $mb)
                                <span class="ds-sx__miss"><span>{{ $mb['invoice'] }} <small>{{ $mb['where'] }}</small></span>
                                    <span class="ds-sx__why">@foreach ($splitReasons as $rk => $rl)<button type="button" wire:click="splitReason({{ $mb['id'] }}, '{{ $rk }}')" @class(['is-on' => $mb['reason'] === $rk])>{{ $rl }}</button>@endforeach</span>
                                </span>
                            @endforeach
                        </div>
                    @endforeach
                    <small>Find the boxes, or pick why each one stays behind. The office sees it on the trip.</small>
                </div>
            @endif
            {{-- Part 103 (board 139): another batch: info only, no reason needed --}}
            @foreach ($otherSets as $os)
                <p wire:key="oth-{{ $os['key'] }}" style="margin: .4rem 0 0; padding: .6rem .8rem; border-radius: .9rem; background: rgb(29 111 184 / .18); font-size: .9rem">ℹ <b>{{ $os['name'] }}</b>: {{ collect($os['other'])->pluck('invoice')->implode(', ') }} · other batch{{ collect($os['other'])->pluck('container')->filter()->unique()->isNotEmpty() ? ' ('.collect($os['other'])->pluck('container')->filter()->unique()->implode(', ').')' : '' }}. No reason needed.</p>
            @endforeach
            <button type="button" class="ds-sa__primary" wire:click="pick({{ $choice }})">Keep scanning</button>
            <button type="button" class="ds-sa__secondary" wire:click="home">Back to start</button>
        </section>
    @endif
</div>
<x-filament-actions::modals />
</x-filament-panels::page>
DISPATCH_FILE_END_6

# ---------------------------------------------------------------- resources/views/filament/scan/box-check.blade.php
mkdir -p 'resources/views/filament/scan'
cat > 'resources/views/filament/scan/box-check.blade.php' <<'DISPATCH_FILE_END_7'
<x-filament-panels::page>
{{-- Part 129 (boards 160–160c): Scan app › 🔎 Box check. It only looks. --}}
@php
    $glass = 'background: rgb(255 255 255 / .06); border-radius: 1rem; padding: .75rem .85rem';
    $tone = ['ok' => '#166534', 'warn' => '#b45309', 'bad' => '#991b1b'];
    $mark = ['ok' => ['✓', '#6ee7a8'], 'bad' => ['✗', '#ff8a7a'], 'no' => ['—', '#64748b']];
    $r = $result;
@endphp
<div class="ds-sa ds-so"
     x-data="{
        beep(f, ms, at) { try { const c = this.ctx || (this.ctx = new (window.AudioContext || window.webkitAudioContext)()); const o = c.createOscillator(); const g = c.createGain(); o.frequency.value = f; o.type = 'square'; g.gain.value = 0.08; o.connect(g); g.connect(c.destination); o.start(c.currentTime + at); o.stop(c.currentTime + at + ms / 1000); } catch (e) {} },
        feedback(k) {
            if (k === 'bad') { if (navigator.vibrate) navigator.vibrate([200, 80, 200]); this.beep(380, 180, 0); this.beep(380, 180, 0.28); }
            else if (k === 'warn') { if (navigator.vibrate) navigator.vibrate([120, 60, 120]); this.beep(520, 160, 0); }
            else if (navigator.vibrate) navigator.vibrate(60);
        }
     }"
     x-on:ds-boxcheck-result.window="feedback($event.detail.kind)">
    <section class="ds-sa__screen ds-sa__scan" wire:key="bc-scan">
        <div class="ds-sa__cam" wire:ignore x-data="barcodeScanner(@js($scanner))">
            <video x-ref="video" playsinline muted autoplay></video>
            <div class="ds-sa__frame" x-bind:class="{ 'is-hit': flash }"><i></i><i></i><i></i><i></i><span x-show="scanning" class="ds-sa__sweep"></span></div>
            <p class="ds-sa__camtext" x-show="loading" x-cloak>Starting camera…</p>
            <p class="ds-sa__camtext is-error" x-show="error" x-text="error" x-cloak></p>
            <p class="ds-sa__camtext is-hint" x-show="hint && ! error" x-text="hint" x-cloak></p>
            <div class="ds-sa__controls">
                <label class="ds-sa__type">
                    <input type="text" x-model="manualCode" x-on:keydown.enter.prevent="submitManual()" placeholder="Type the box number" autocomplete="off" autocapitalize="characters" spellcheck="false" enterkeyhint="go" aria-label="Box number">
                    <button type="button" x-on:click="submitManual()" aria-label="Check">→</button>
                </label>
                <div class="ds-sa__buttons">
                    <button type="button" class="ds-sa__round" x-show="torchSupported && scanning" x-on:click="toggleTorch()" x-bind:class="{ 'is-on': torchOn }" aria-label="Flashlight" x-cloak>
                        <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M9 2h6l-1 6h-4zM10 8h4v12a2 2 0 0 1-4 0z"/></svg>
                    </button>
                    <button type="button" class="ds-sa__shutter" x-on:click="toggle()" x-bind:aria-label="scanning ? 'Stop camera' : 'Start camera'">
                        <span x-bind:class="{ 'is-live': scanning }"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round"><path d="M4 8V5a1 1 0 0 1 1-1h3M16 4h3a1 1 0 0 1 1 1v3M20 16v3a1 1 0 0 1-1 1h-3M8 20H5a1 1 0 0 1-1-1v-3M7 12h10"/></svg></span>
                    </button>
                </div>
            </div>
        </div>

        <header class="ds-sa__bar">
            <a href="{{ $homeUrl }}" class="ds-sa__back" aria-label="Back">‹</a>
            <span class="ds-sa__bartext"><small>🔎 Box check</small><strong>Scan a box: what is wrong and what to do</strong></span>
        </header>

        <div class="ds-sa__sheet" wire:key="bc-sheet" style="max-height: 62dvh; overflow-y: auto; display: flex; flex-direction: column; gap: .6rem">
            <span class="ds-sa__grab"></span>
            @if (! $r)
                <small style="color: #9fb2c2">Scan a box, or type its number. It only looks: nothing is loaded, received or sent.</small>
            @else
                @if (! empty($r['box']))
                    <div style="{{ $glass }}">
                        <span style="display: flex; gap: .5rem; align-items: baseline"><b style="font-size: 1.25rem">{{ $r['box']['code'] }}</b>
                            <small style="color: #9fb2c2">{{ collect([$r['box']['type'], $r['box']['consolidator'], $r['box']['city'] ? '→ '.$r['box']['city'] : null])->filter()->join(' · ') }}</small></span>
                        @if ($r['box']['set'])<small style="color: #cbd5e1">{{ $r['box']['set'] }}</small>@endif
                    </div>
                @endif
                <div style="border-radius: 1rem; padding: .8rem .9rem; background: {{ $tone[$r['verdict']['tone']] ?? '#334155' }}; color: #fff">
                    <div style="font-size: 1.35rem; font-weight: 900; line-height: 1.2">{{ $r['verdict']['icon'] }} {{ $r['verdict']['title'] }}</div>
                    @if ($r['verdict']['why'])<small style="opacity: .95">{{ $r['verdict']['why'] }}</small>@endif
                    @if ($r['also'])<div style="margin-top: .35rem; font-size: .8rem">Also: <b>{{ implode(' · ', $r['also']) }}</b></div>@endif
                </div>
                <div style="{{ $glass }}">
                    <small style="color: #9fb2c2; font-weight: 800">WHAT TO DO</small><br><b>{{ $r['todo'] }}</b>
                    @if (! empty($r['why']))<ul style="margin: .35rem 0 0 1rem; color: #cbd5e1; font-size: .82rem; list-style: disc">@foreach ($r['why'] as $w)<li>{{ $w }}</li>@endforeach</ul>@endif
                    <div style="display: flex; gap: .45rem; flex-wrap: wrap; margin-top: .55rem">
                        @if ($chatOn && $r['boxId'] && $r['verdict']['tone'] !== 'ok')
                            <button type="button" wire:click="tellOffice" @disabled($told) style="padding: .5rem .8rem; border-radius: .7rem; background: {{ $told ? '#1f2937' : '#f6be00' }}; color: {{ $told ? '#9fb2c2' : '#0e2433' }}; font-weight: 800">{{ $told ? '✓ Sent to the office' : '📣 Tell the office' }}</button>
                        @endif
                        @if ($r['boxId'])<button type="button" wire:click="toggleHistory" style="padding: .5rem .8rem; border-radius: .7rem; background: #334155; color: #fff; font-weight: 800">{{ $history ? 'Hide history' : '🕘 Full history' }}</button>@endif
                    </div>
                </div>
                @if ($r['now'])
                    <div style="{{ $glass }}">
                        @foreach ($r['now'] as [$k, $val])
                            <div style="display: flex; gap: .5rem; font-size: .85rem; padding: .1rem 0"><span style="color: #9fb2c2; width: 7.2rem; flex: none">{{ $k }}</span><b style="flex: 1">{{ $val }}</b></div>
                        @endforeach
                    </div>
                @endif
                @if ($r['flow'])
                    <div style="{{ $glass }}">
                        <small style="color: #9fb2c2; font-weight: 800">BOX FLOW</small>
                        @foreach ($r['flow'] as [$label, $when, $st])
                            <div style="display: flex; gap: .5rem; font-size: .85rem; padding: .12rem 0"><b style="width: 1rem; color: {{ $mark[$st][1] }}">{{ $mark[$st][0] }}</b><span style="flex: 1; color: {{ $st === 'no' ? '#94a3b8' : '#eef3f6' }}">{{ $label }}</span><small style="color: #94a3b8">{{ $when }}</small></div>
                        @endforeach
                    </div>
                @endif
                @if ($history)
                    <div style="{{ $glass }}">
                        <small style="color: #9fb2c2; font-weight: 800">FULL HISTORY · newest first</small>
                        @forelse ($timeline as $e)
                            <div style="padding: .3rem 0; border-top: 1px solid rgb(255 255 255 / .08); font-size: .82rem"><b>{{ $e['title'] }}</b>@if ($e['detail'])<br><span style="color: #cbd5e1">{{ \Illuminate\Support\Str::limit($e['detail'], 120) }}</span>@endif<br><small style="color: #94a3b8">{{ $e['at']?->format('M j g:i A') }} · {{ $e['who'] }}</small></div>
                        @empty
                            <small style="color: #9fb2c2">No history yet.</small>
                        @endforelse
                        @if ($r['statuses'])
                            <small style="display: block; margin-top: .5rem; color: #9fb2c2; font-weight: 800">CONSOLIDATOR</small>
                            @foreach ($r['statuses'] as $s)<div style="font-size: .82rem">{{ $s['sent'] ? '✓' : '⏳' }} {{ $s['label'] }} <small style="color: #94a3b8">{{ $s['at'] ?: 'waiting' }}</small></div>@endforeach
                        @endif
                    </div>
                @endif
                {{-- Part 129c: next box --}}
                <button type="button" class="ds-sa__primary" wire:click="nextBox" style="margin-top: .2rem">▣ Scan next box</button>
            @endif
        </div>
    </section>
</div>
</x-filament-panels::page>
DISPATCH_FILE_END_7

# ---------------------------------------------------------------- resources/views/filament/scan/icon.blade.php
mkdir -p 'resources/views/filament/scan'
cat > 'resources/views/filament/scan/icon.blade.php' <<'DISPATCH_FILE_END_8'
@switch($name)
    @case('boxcheck'){{-- Part 129: box check --}}
        <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M3 7.5 10 4l7 3.5v5"/><path d="M3 7.5v8L10 19l2-1"/><path d="M3 7.5 10 11l7-3.5M10 11v8"/><circle cx="17" cy="16" r="3"/><path d="m19.2 18.2 2.3 2.3"/></svg>
        @break
    @case('pickup'){{-- Part 121: customer pickup --}}
        <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><circle cx="8" cy="5.5" r="2.5"/><path d="M3.5 20v-5.5A4.5 4.5 0 0 1 8 10h0a4.5 4.5 0 0 1 4.5 4.5V16"/><path d="M13 13h8v7h-8zM13 16.5h8M17 13v3.5"/></svg>
        @break
    @case('container')
        <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><rect x="2.5" y="6" width="19" height="13" rx="1.5"/><path d="M7 6v13M12 6v13M17 6v13"/></svg>
        @break
    @case('truck')
        <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M2.5 6.5h11v9h-11zM13.5 9.5h4l3 3v3h-7"/><circle cx="6.5" cy="17.5" r="1.8"/><circle cx="16.5" cy="17.5" r="1.8"/></svg>
        @break
    @case('out')
        <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M3 20V9l6-4 6 4v11"/><path d="M13 14h8m-3-3 3 3-3 3"/></svg>
        @break
    @case('in')
        <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M21 20V9l-6-4-6 4v11"/><path d="M11 14H3m3-3-3 3 3 3"/></svg>
        @break
    @case('return')
        <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M9 14 4 9l5-5"/><path d="M4 9h10.5a5.5 5.5 0 0 1 0 11H11"/></svg>
        @break
    @case('pick')
        <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M4 8.5 12 4l8 4.5v7L12 20l-8-4.5z"/><path d="M4 8.5 12 13l8-4.5M12 13v7"/><path d="m15.5 2.5 2 2 3.5-3.5"/></svg>
        @break
    @case('sort')
        <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M4 7h9m0 0-3-3m3 3-3 3"/><path d="M4 17h9m0 0-3-3m3 3-3 3"/><rect x="15.5" y="4" width="5" height="6" rx="1"/><rect x="15.5" y="14" width="5" height="6" rx="1"/></svg>
        @break
@endswitch
DISPATCH_FILE_END_8

# ---------------------------------------------------------------- tests/Feature/BoxCheckPart129Test.php
mkdir -p 'tests/Feature'
cat > 'tests/Feature/BoxCheckPart129Test.php' <<'DISPATCH_FILE_END_9'
<?php

use App\Filament\Pages\BoxChecks;
use App\Filament\Scan\Pages\BoxCheck as BoxCheckPage;
use App\Models\Boxes\BoxEvent;
use App\Models\Deliverylog;
use App\Models\Invoice;
use App\Models\Tripinvoice;
use App\Models\User;
use App\Support\Boxes\BoxCheck;
use App\Support\Boxes\Holds;
use Database\Seeders\DemoSeeder;
use Filament\Facades\Filament;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Livewire\Livewire;

uses(RefreshDatabase::class);

/** Part 129 (boards 160–160c): Scan app › Box check: the problem, what to do, where it is; it only looks. */
beforeEach(function () {
    $this->seed(DemoSeeder::class);
    $this->u = User::where('email', 'warehouse@example.com')->firstOrFail();
    $this->ti = Tripinvoice::query()->whereHas('deliverylog')->get()->first(fn ($t) => ! Holds::of((int) $t->invoice_id));
    expect($this->ti)->not->toBeNull();
    $this->box = Invoice::findOrFail($this->ti->invoice_id);
    $this->box->forceFill(['is_verified' => true, 'is_delivered' => false])->saveQuietly();
    $this->trip = Deliverylog::findOrFail($this->ti->deliverylog_id);
    $this->trip->forceFill(['taken_at' => null, 'is_lock' => false])->saveQuietly();
    $this->ti->forceFill(['is_loaded' => false, 'is_delivered' => false])->saveQuietly();
});

it('says Not in any manifest for an unknown number', function () {
    $r = BoxCheck::run('NOPE-000000', $this->u);
    expect($r['found'])->toBeFalse()->and($r['verdict']['title'])->toBe('Not in any manifest');
});

it('says the box is on a trip and not loaded, then left behind when the trip left', function () {
    $r = BoxCheck::run($this->box->invoice, $this->u);
    expect($r['verdict']['title'])->toContain('not loaded yet')->and($r['flow'])->not->toBeEmpty();

    $this->ti->forceFill(['is_loaded' => true, 'loaded_at' => now()])->saveQuietly();
    $this->trip->forceFill(['taken_at' => now()])->saveQuietly();
    $r = BoxCheck::run($this->box->invoice, $this->u);
    expect($r['verdict']['title'])->toContain('left')->and($r['todo'])->toContain('left behind');
});

it('shows it in the Scan app, writes a Box check event, and the office sees it', function () {
    Filament::setCurrentPanel(Filament::getPanel('scan'));
    $this->actingAs($this->u);
    Livewire::test(BoxCheckPage::class)->call('scanCode', $this->box->invoice)->assertSee('WHAT TO DO')->assertSee('BOX FLOW')
        ->call('toggleHistory')->assertSee('FULL HISTORY')
        ->assertSee('Scan next box')->call('nextBox')->assertSet('result', null);
    expect(BoxEvent::where('invoice_id', $this->box->id)->where('step', 'check')->exists())->toBeTrue();

    Filament::setCurrentPanel(Filament::getPanel('admin'));
    $this->actingAs(User::where('email', 'admin@example.com')->firstOrFail());
    Livewire::test(BoxChecks::class)->assertSee($this->box->invoice);
});
DISPATCH_FILE_END_9

echo "▶ Clearing caches"
php artisan optimize:clear
php artisan filament:optimize-clear >/dev/null 2>&1 || true   # Part 119: new pages show up
php artisan queue:restart >/dev/null 2>&1 || true   # the worker picks up the new code

echo "▶ Running the tests"
if php artisan list --raw 2>/dev/null | grep -q "^test "; then php artisan test --filter="BoxCheckPart129Test|CustomerPickupPart121Test|ScanApp|BoxHistory" || echo "Some tests failed — send the red text for help."; else echo "  (tests skipped: the test tools are not installed here)"; fi

# Part 119: on the server, cache settings, routes, views and Filament again (faster pages). Never on a computer with the test tools.
echo "▶ Caching for speed"
if php artisan list --raw 2>/dev/null | grep -q "^test "; then echo "  (skipped here: only on the server)"; elif [ "${NO_CACHE:-0}" = 1 ]; then echo "  (left off: see above)"; else
  if php artisan optimize >/dev/null 2>&1 && php artisan filament:optimize >/dev/null 2>&1 && php artisan route:list >/dev/null 2>&1; then echo "  ✓ settings, routes, views and Filament cached"
  else php artisan optimize:clear >/dev/null 2>&1 || true; php artisan filament:optimize-clear >/dev/null 2>&1 || true; echo "  ⚠ caching did not work, so it is left off (the system works as before)"; fi
fi

echo
echo "✓ Done. Backup: $BACKUP"
