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
