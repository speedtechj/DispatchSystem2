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
}
