<?php

namespace App\Support\Trips;

use App\Http\Controllers\InvoiceController;
use App\Models\Deliverylog;
use App\Models\Tripinvoice;
use App\Support\Maps\TripSorter;
use Illuminate\Support\Carbon;
use Illuminate\Support\Collection;
use Illuminate\Support\Facades\Cache;

/**
 * Part 94 (board 130): the boxes of a trip in the order they really went into the truck (Load scan
 * time, loaded_at). The last box loaded is at the door (#1), the first one is deep inside (front).
 * Used by "Boxes on this trip" (Order), "Print invoices · door first" (in parts, by the print limit)
 * and "Print as loaded" (Stops & loading).
 */
class AsLoaded
{
    public const ORDERS = [
        'planned' => 'Planned stops',
        'door' => 'As loaded · door first',
        'front' => 'As loaded · front first',
    ];

    public static function order(?string $order): string
    {
        return array_key_exists((string) $order, self::ORDERS) ? (string) $order : 'planned';
    }

    /**
     * The trip's boxes in order: [tripinvoice id, invoice id, code, receiver, loaded_at, zone, stop].
     *
     * @return Collection<int, array<string, mixed>>
     */
    public static function rows(Deliverylog $trip, string $order = 'door', bool $together = true): Collection
    {
        $order = static::order($order);
        $spots = TripSorter::zoneMap($trip);
        $rows = TripSorter::boxes($trip)->with('invdata:id,invoice,receiver_name')->get(['id', 'invoice_id', 'invoice', 'loaded_at'])
            ->map(fn (Tripinvoice $t) => [
                'id' => (int) $t->id,
                'invoice_id' => (int) $t->invoice_id,
                'code' => (string) ($t->invdata?->invoice ?? $t->invoice),
                'receiver' => mb_strtoupper(trim((string) $t->invdata?->receiver_name)),
                'loaded_at' => $t->loaded_at ? Carbon::parse($t->loaded_at) : null,
                'zone' => $spots[$t->id]['zone'] ?? null,
                'stop' => $spots[$t->id]['stop'] ?? null,
            ]);

        $sorted = match ($order) {
            // not scanned at Load: at the end
            'door' => $rows->sortBy(fn ($r) => [$r['loaded_at'] ? 0 : 1, $r['loaded_at'] ? -$r['loaded_at']->getTimestamp() : 0, $r['loaded_at'] ? -$r['id'] : $r['id']]),
            'front' => $rows->sortBy(fn ($r) => [$r['loaded_at'] ? 0 : 1, $r['loaded_at']?->getTimestamp() ?? 0, $r['id']]),
            default => $rows->sortBy(fn ($r) => [$r['stop'] === null ? 1 : 0, (int) $r['stop'], $r['id']]),
        };
        $sorted = $sorted->values();

        if ($together) {
            // the same receiver together, where their first box in this order is
            $sorted = $sorted->groupBy(fn ($r) => $r['receiver'] !== '' ? $r['receiver'] : '#'.$r['id'])->flatten(1)->values();
        }

        return $sorted;
    }

    /**
     * Load order number per box: #1 is at the door (last loaded). Boxes not scanned have none.
     *
     * @return array<int, int> tripinvoice id => number
     */
    public static function ranks(Deliverylog $trip): array
    {
        static $memo = [];
        $key = spl_object_id(app()).':'.$trip->id;

        return $memo[$key] ??= static::rows($trip, 'door', false)->filter(fn ($r) => $r['loaded_at'])
            ->values()->mapWithKeys(fn ($r, $i) => [$r['id'] => $i + 1])->all();
    }

    /** "#1 · at the door", "#37 · front", "#12". */
    public static function label(Deliverylog $trip, int $tripinvoiceId): ?string
    {
        $ranks = static::ranks($trip);
        $n = $ranks[$tripinvoiceId] ?? null;
        if (! $n) {
            return null;
        }

        return '#'.$n.($n === 1 ? ' · at the door' : ($n === count($ranks) && $n > 1 ? ' · front' : ''));
    }

    /** Put ticked boxes (invoice ids) in the trip's load order. */
    public static function sortInvoiceIds(Deliverylog $trip, string $order, Collection $invoiceIds): Collection
    {
        $pos = static::rows($trip, $order, false)->pluck('invoice_id')->unique()->values()->flip();

        return $invoiceIds->sortBy(fn ($id) => $pos[$id] ?? PHP_INT_MAX)->values();
    }

    // ------------------------------------------------------------------ print in parts

    /**
     * The boxes to print (one receipt per invoice), cut into parts of at most the print limit.
     * A receiver is not split between two parts (unless they alone have more than the limit).
     *
     * @return list<list<array<string, mixed>>>
     */
    public static function parts(Deliverylog $trip, string $order = 'door', bool $together = true, ?int $limit = null): array
    {
        $limit ??= InvoiceController::bulkLimit();
        $rows = static::rows($trip, $order, $together)->unique('invoice_id')->values();
        $chunks = $together ? $rows->chunkWhile(fn ($r, $k, $c) => $r['receiver'] !== '' && $r['receiver'] === $c->last()['receiver']) : $rows->map(fn ($r) => collect([$r]));

        $parts = [];
        $now = [];
        foreach ($chunks as $group) {
            $group = $group->values()->all();
            if ($now && count($now) + count($group) > $limit) {
                $parts[] = $now;
                $now = [];
            }
            foreach ($group as $r) {
                if (count($now) >= $limit) {
                    $parts[] = $now;
                    $now = [];
                }
                $now[] = $r;
            }
        }
        if ($now) {
            $parts[] = $now;
        }

        return $parts;
    }

    /** What a part covers: "#1–15 · BACK stop 1 → MIDDLE stop 9". */
    public static function partText(array $part, int $from): string
    {
        $spot = fn ($r) => $r['zone'] ? strtoupper($r['zone']).' stop '.$r['stop'] : null;
        $a = $spot($part[0]);
        $b = $spot(end($part));

        return '#'.$from.'–'.($from + count($part) - 1).($a && $b ? ' · '.($a === $b ? $a : $a.' → '.$b) : '');
    }

    protected static function printedKey(Deliverylog $trip, string $order, bool $together, array $part): string
    {
        return 'asl.printed.'.$trip->id.'.'.$order.'.'.(int) $together.'.'.md5(implode(',', array_column($part, 'invoice_id')));
    }

    public static function markPrinted(Deliverylog $trip, string $order, bool $together, array $part): void
    {
        Cache::put(static::printedKey($trip, $order, $together, $part), now()->toIso8601String(), now()->addDays(14));
    }

    public static function printedAt(Deliverylog $trip, string $order, bool $together, array $part): ?Carbon
    {
        $v = Cache::get(static::printedKey($trip, $order, $together, $part));

        return $v ? Carbon::parse($v) : null;
    }
}
