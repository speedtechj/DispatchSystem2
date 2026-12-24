<?php

namespace App\Support\Transfers;

use App\Models\Boxes\BoxEvent;
use App\Models\User;
use App\Models\Warehouse;
use App\Models\Whdeliverylog;
use App\Models\Whtripinvoice;
use App\Support\Boxes\BoxEvents;
use App\Support\Boxes\Sections;
use Filament\Notifications\Notification;
use Illuminate\Support\Collection;

/**
 * Part 137 (board 164): boxes loaded on a warehouse transfer but not scanned at the warehouse it goes to.
 * Shown in the Scan app (Warehouse unload › trip card › "N not scanned") outside the unload screen, which stays as it is.
 * "Not on the truck" writes the box history and tells the warehouse that sent it.
 */
class NotScanned
{
    public const TITLE = 'Not on the truck';

    /** @return Collection<int, array{id: int, box: string, invoice_id: int, section: ?array, loaded: ?string, reported: bool}> */
    public static function rows(Whdeliverylog $t, int $limit = 300): Collection
    {
        $rows = Whtripinvoice::with('invoice:id,invoice,receiver_city,receiver_province,warehouse_id')
            ->where('whdeliverylog_id', $t->id)->where('is_loaded', true)
            ->where(fn ($q) => $q->where('is_unloaded', false)->orWhereNull('is_unloaded'))
            ->orderBy('id')->limit($limit)->get();
        $reported = static::reported($t);

        return $rows->map(function ($r) use ($t, $reported) {
            $sec = $r->invoice ? Sections::forInvoice($r->invoice, (int) $t->warehouse_id) : null;

            return [
                'id' => (int) $r->id, 'box' => (string) ($r->invoice?->invoice ?? '—'), 'invoice_id' => (int) $r->invoice_id,
                'section' => $sec ? ['code' => $sec->code, 'color' => $sec->color] : null,
                'loaded' => $r->loaded_at ? \Illuminate\Support\Carbon::parse($r->loaded_at)->format('M j') : null,
                'reported' => isset($reported[(int) $r->invoice_id]),
            ];
        });
    }

    /** @return array<int, string> invoice id => who reported it ("Not on the truck · reported by Tarlac …") */
    public static function reported(Whdeliverylog $t): array
    {
        return BoxEvent::query()->where('ref_type', 'whtrip')->where('ref_id', $t->id)->where('title', 'like', static::TITLE.'%')
            ->pluck('title', 'invoice_id')->map(fn ($v) => (string) $v)->all();
    }

    /** Report one box as not on the truck: box history + a notification to the warehouse that sent it. */
    public static function notOnTruck(Whtripinvoice $row, ?User $by): bool
    {
        $t = Whdeliverylog::find($row->whdeliverylog_id);
        if (! $t || $row->is_unloaded || isset(static::reported($t)[(int) $row->invoice_id])) {
            return false;
        }
        $here = Warehouse::whereKey($t->warehouse_id)->value('name') ?? 'the warehouse';
        $box = $row->invoice?->invoice ?? \App\Models\Invoice::whereKey($row->invoice_id)->value('invoice');
        BoxEvents::log((int) $row->invoice_id, 'issue', static::TITLE.' · reported by '.$here.' · transfer trip '.$t->trip_number,
            ['user' => $by, 'result' => 'bad', 'ref_type' => 'whtrip', 'ref_id' => $t->id]);
        try {
            $to = User::query()->where('warehouse_id', $t->user_whid)->get();
            if ($to->isNotEmpty()) {
                Notification::make()->title('Trip '.$t->trip_number.': 1 box not on the truck')
                    ->body($box.' was loaded here but '.$here.' says it was not on the truck. Look for it here.')
                    ->warning()->sendToDatabase($to);
            }
        } catch (\Throwable $e) {
            report($e);
        }

        return true;
    }

    // ------------------------------------------------------------------ Part 138 (board 164b): alerts

    /** Boxes still not scanned and not reported (the ones to find). */
    public static function open(Whdeliverylog $t): Collection
    {
        return static::rows($t)->where('reported', false)->values();
    }

    /** Receiving started (a box scanned here) and boxes still open. */
    public static function started(Whdeliverylog $t): bool
    {
        return Whtripinvoice::where('whdeliverylog_id', $t->id)->where('is_unloaded', true)->exists();
    }

    /**
     * Trips arriving at a warehouse with receiving started and boxes still open, for the Scan app Home.
     * @return list<array{id: int, name: string, from: ?string, n: int}>
     */
    public static function forWarehouse(?int $warehouseId): array
    {
        if (! $warehouseId) {
            return [];
        }

        return \Illuminate\Support\Facades\Cache::remember('ns.home.'.$warehouseId, 60, function () use ($warehouseId) {
            $out = [];
            $trips = Whdeliverylog::query()->where('warehouse_id', $warehouseId)->where('is_active', true)
                ->whereHas('whtripinvoices', fn ($q) => $q->where('is_unloaded', true))
                ->whereHas('whtripinvoices', fn ($q) => $q->where('is_loaded', true)->where(fn ($w) => $w->where('is_unloaded', false)->orWhereNull('is_unloaded')))
                ->latest('id')->limit(10)->get();
            foreach ($trips as $t) {
                $n = static::open($t)->count();
                if ($n > 0) {
                    $out[] = ['id' => (int) $t->id, 'name' => 'Trip '.$t->trip_number, 'from' => Warehouse::whereKey($t->user_whid)->value('name'), 'n' => $n];
                }
            }

            return array_slice($out, 0, 3);
        });
    }

    public static function idleMinutes(): int
    {
        return (int) \App\Models\AppSetting::get('transfers.not_scanned_alert', 30);
    }

    /**
     * No box scanned for the minutes set and boxes still open: tell the last person who scanned and the office
     * of the warehouse (bell). Once per trip. Returns the trips told.
     */
    public static function alertIdle(): int
    {
        $min = static::idleMinutes();
        if ($min <= 0) {
            return 0;
        }
        $told = 0;
        $trips = Whdeliverylog::query()->where('is_active', true)
            ->whereHas('whtripinvoices', fn ($q) => $q->where('is_unloaded', true))
            ->whereHas('whtripinvoices', fn ($q) => $q->where('is_loaded', true)->where(fn ($w) => $w->where('is_unloaded', false)->orWhereNull('is_unloaded')))
            ->where('updated_at', '>=', now()->subDays(7))->get();
        foreach ($trips as $t) {
            $key = 'transfers.ns_alert.'.$t->id;
            if (\App\Models\AppSetting::get($key)) {
                continue;
            }
            $last = Whtripinvoice::where('whdeliverylog_id', $t->id)->where('is_unloaded', true)->max('updated_at');
            if (! $last || \Illuminate\Support\Carbon::parse($last)->gt(now()->subMinutes($min))) {
                continue;
            }
            $open = static::open($t);
            if ($open->isEmpty()) {
                continue;
            }
            $ids = Whtripinvoice::where('whdeliverylog_id', $t->id)->pluck('invoice_id');
            $scanner = BoxEvent::query()->where('step', 'wh_unload')->whereIn('invoice_id', $ids)->whereNotNull('user_id')->latest('id')->value('user_id');
            $to = User::query()->where(fn ($q) => $q->whereKey($scanner ?: 0)
                ->orWhere(fn ($w) => $w->where('warehouse_id', $t->warehouse_id)->where(fn ($o) => $o->where('is_admin', true)->orWhereHas('panelcategory', fn ($c) => $c->where('code', 'adm')))))
                ->get();
            try {
                if ($to->isNotEmpty()) {
                    Notification::make()->title('Trip '.$t->trip_number.': '.$open->count().' '.($open->count() === 1 ? 'box' : 'boxes').' still not scanned')
                        ->body('No scan for '.$min.' minutes. '.$open->take(5)->pluck('box')->implode(', ').($open->count() > 5 ? ' …' : '').'. Scan app › Warehouse unload › the trip › not scanned.')
                        ->warning()->sendToDatabase($to);
                }
            } catch (\Throwable $e) {
                report($e);
            }
            \App\Models\AppSetting::put($key, now()->toDateTimeString());
            $told++;
        }

        return $told;
    }
}
