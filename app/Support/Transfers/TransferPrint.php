<?php

namespace App\Support\Transfers;

use App\Http\Controllers\InvoiceController;
use App\Models\Whdeliverylog;
use App\Models\Whtripinvoice;
use App\Support\People\People;
use Illuminate\Support\Carbon;
use Illuminate\Support\Collection;
use Illuminate\Support\Facades\Auth;
use Illuminate\Support\Facades\Cache;
use Illuminate\Support\Str;

/**
 * Part 97 (board 132c): a transfer trip's box receipts in parts of the print limit (Admin › Print settings),
 * by place, as loaded (door first) or by invoice; a place is not split between parts; ✓ printed (who, when).
 */
class TransferPrint
{
    public const ORDERS = ['place' => 'By place (city A–Z)', 'door' => 'As loaded · door first', 'invoice' => 'Invoice no.'];

    public static function order(?string $o): string
    {
        return array_key_exists((string) $o, self::ORDERS) ? (string) $o : 'place';
    }

    /** One row per box: id, invoice_id, code, receiver, place, loaded_at, received. */
    public static function rows(Whdeliverylog $trip, string $order = 'place', bool $onlyMissing = false): Collection
    {
        $rows = Whtripinvoice::with('invoice:id,invoice,receiver_name,receiver_city')->where('whdeliverylog_id', $trip->id)
            ->when($onlyMissing, fn ($q) => $q->where(fn ($w) => $w->where('is_unloaded', false)->orWhereNull('is_unloaded')))
            ->get()->map(fn (Whtripinvoice $r) => [
                'id' => (int) $r->id, 'invoice_id' => (int) $r->invoice_id, 'code' => (string) $r->invoice?->invoice,
                'receiver' => Str::upper(trim((string) $r->invoice?->receiver_name)),
                'place' => Str::title(Str::lower(trim((string) $r->invoice?->receiver_city))) ?: '—',
                'loaded_at' => $r->loaded_at ? Carbon::parse($r->loaded_at) : null, 'received' => (bool) $r->is_unloaded,
            ]);

        return (match (static::order($order)) {
            'door' => $rows->sortBy(fn ($r) => [$r['loaded_at'] ? 0 : 1, $r['loaded_at'] ? -$r['loaded_at']->getTimestamp() : 0, $r['id']]),
            'invoice' => $rows->sortBy(fn ($r) => [$r['code'], $r['id']]),
            default => $rows->sortBy(fn ($r) => [$r['place'], $r['receiver'], $r['code']]),
        })->unique('invoice_id')->values();
    }

    /** Parts of at most the print limit; a place stays in one part unless it alone is over the limit. */
    public static function parts(Whdeliverylog $trip, string $order = 'place', bool $together = true, bool $onlyMissing = false, ?int $limit = null): array
    {
        $limit ??= InvoiceController::bulkLimit();
        $rows = static::rows($trip, $order, $onlyMissing);
        $groups = $together ? $rows->chunkWhile(fn ($r, $k, $c) => $r['place'] === $c->last()['place']) : $rows->map(fn ($r) => collect([$r]));
        $parts = [];
        $now = [];
        foreach ($groups as $g) {
            $g = $g->values()->all();
            if ($now && count($now) + count($g) > $limit) {
                $parts[] = $now;
                $now = [];
            }
            foreach ($g as $r) {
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

    /** "#1–15 · Alaminos" or "#16–30 · Alaminos → Alcala". */
    public static function partText(array $part, int $from): string
    {
        $a = $part[0]['place'];
        $b = end($part)['place'];

        return '#'.$from.'–'.($from + count($part) - 1).' · '.($a === $b ? $a.' ('.count($part).')' : $a.' → '.$b);
    }

    protected static function key(Whdeliverylog $trip, string $order, bool $together, bool $only, array $part): string
    {
        return 'whprint.'.$trip->id.'.'.$order.'.'.(int) $together.'.'.(int) $only.'.'.md5(implode(',', array_column($part, 'invoice_id')));
    }

    public static function markPrinted(Whdeliverylog $trip, string $order, bool $together, bool $only, array $part): void
    {
        $u = Auth::user();
        Cache::put(static::key($trip, $order, $together, $only, $part), ['at' => now()->toIso8601String(), 'by' => $u ? Str::before(People::name($u), ' ') : null], now()->addDays(14));
    }

    /** "8:50 AM by Wade", or null. */
    public static function printed(Whdeliverylog $trip, string $order, bool $together, bool $only, array $part): ?string
    {
        $v = Cache::get(static::key($trip, $order, $together, $only, $part));

        return is_array($v) ? Carbon::parse($v['at'])->format('M j g:i A').($v['by'] ? ' by '.$v['by'] : '') : null;
    }

    /** What the Print window shows, for each order. */
    public static function windowData(Whdeliverylog $trip): array
    {
        $sets = [];
        foreach (array_keys(self::ORDERS) as $order) {
            foreach ([false, true] as $only) {
                $from = 1;
                $list = [];
                foreach (static::parts($trip, $order, true, $only) as $i => $p) {
                    $list[] = ['n' => $i + 1, 'text' => static::partText($p, $from), 'count' => count($p),
                        'url' => route('transfer.print-receipts', ['trip' => $trip->id, 'order' => $order, 'part' => $i + 1, 'only' => (int) $only]),
                        'printed' => static::printed($trip, $order, true, $only, $p)];
                    $from += count($p);
                }
                $sets[$order.($only ? '_only' : '')] = $list;
            }
        }
        $all = static::rows($trip);

        return ['trip' => $trip, 'sets' => $sets, 'orders' => self::ORDERS, 'limit' => InvoiceController::bulkLimit(),
            'total' => $all->count(), 'notReceived' => $all->where('received', false)->count(),
            'listUrl' => route('transfer.lists', ['ids' => $trip->id])];
    }
}
