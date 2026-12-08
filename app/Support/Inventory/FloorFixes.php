<?php

namespace App\Support\Inventory;

use App\Models\Boxes\CountFlag;
use App\Models\Boxes\FloorFix;
use App\Models\Boxissue;
use App\Models\Deliverylog;
use App\Models\Invoice;
use App\Models\Invoiceissue;
use App\Models\Tripinvoice;
use App\Models\User;
use App\Models\Warehouse;
use App\Support\Boxes\BoxEvents;
use App\Support\Boxes\CountFlags;
use Illuminate\Database\Eloquent\Builder;
use Illuminate\Support\Carbon;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schema;

/**
 * Part 64 (board 102): the one-click fixes of Inventory › Why on floor. Every fix is saved (who, when, what)
 * and written to the Box history. Nothing is deleted, no status is sent to the receiver, and a box taken out
 * of the inventory can be put back. The fixes are kept through a Database refresh and done again after it.
 */
class FloorFixes
{
    public const ACTIONS = [
        'here' => 'It is here',
        'out' => 'Not here: out of inventory',
        'delivered' => 'Delivered',
        'left_on_trip' => 'Left on its trip',
        'missing' => 'Missing',
        'warehouse' => 'Put in warehouse',
    ];

    protected static ?bool $ready = null;

    public static function ready(): bool
    {
        return static::$ready ??= Schema::hasTable('floor_fixes');
    }

    public static function forget(): void
    {
        static::$ready = null;
    }

    /** Leave out the boxes taken out of the inventory here. $col is the box id column of the query. */
    public static function exclude(Builder $q, string $col = 'id'): Builder
    {
        return static::ready() ? $q->whereNotIn($col, FloorFix::query()->whereNull('undone_at')->whereIn('action', FloorFix::OUT)->select('invoice_id')) : $q;
    }

    /** The text shown for a fix in the “Out of inventory” list. */
    public static function label(FloorFix $f): string
    {
        return match ($f->action) {
            'delivered' => 'Delivered'.($f->on_date ? ' · '.$f->on_date->format('M j') : ''),
            'left_on_trip' => 'Left on its trip'.($f->detail ? ' · '.$f->detail : ''),
            'missing' => 'Missing'.($f->ref_id ? ' · box issue #'.$f->ref_id : ''),
            default => 'Not here: out of inventory',
        };
    }

    /**
     * Do one fix on one box. Returns the line shown in its row, or null when it does not fit the box now
     * (no stale trip for “It is here” on a trip, no warehouse picked).
     */
    public static function apply(int $invoiceId, string $action, User $by, array $o = []): ?string
    {
        if (! static::ready() || ! isset(self::ACTIONS[$action])) {
            return null;
        }
        $box = Invoice::find($invoiceId);
        if (! $box) {
            return null;
        }
        $grp = $o['grp'] ?? null;
        $save = fn (array $more = []) => FloorFix::create(array_merge(['invoice_id' => $box->id, 'code' => mb_substr((string) $box->invoice, 0, 40),
            'action' => $action, 'grp' => $grp, 'user_id' => $by->id, 'created_at' => now()], $more));
        $log = fn (string $title, array $more = []) => BoxEvents::log($box, 'office', $title, array_merge(['user' => $by, 'detail' => 'Inventory › Why on floor', 'result' => 'info'], $more));

        return DB::transaction(function () use ($box, $action, $by, $o, $save, $log): ?string {
            switch ($action) {
                case 'here':
                    $trip = static::staleTrip($box->id);
                    if ($trip) {
                        // it never left: off the old trip, back to the next one
                        Invoice::whereKey($box->id)->update(['is_assigned' => false]);
                        $trip->delete();
                    }
                    static::closeFlags($box->id, 'It is here · '.$by->first_name);
                    $save(['ref_id' => $trip?->deliverylog_id, 'detail' => $trip ? 'off trip '.Deliverylog::whereKey($trip->deliverylog_id)->value('trip_number') : null]);
                    $log('Checked: it is on the floor', ['detail' => $trip ? 'Taken off its old trip · Inventory › Why on floor' : 'Inventory › Why on floor']);

                    return $trip ? 'It is here · off the old trip' : 'It is here';

                case 'out':
                    $save();
                    static::closeFlags($box->id, 'Out of inventory');
                    $log('Out of inventory: not on the floor', ['result' => 'warn']);

                    return 'Out of inventory';

                case 'delivered':
                    $on = rescue(fn () => Carbon::parse((string) ($o['date'] ?? '')), null, false) ?? today();
                    $save(['on_date' => $on->toDateString()]);
                    static::closeFlags($box->id, 'Delivered · '.$on->format('M j'));
                    $log('Out of inventory: delivered on '.$on->format('M j, Y'), ['detail' => 'No status sent to the receiver · Inventory › Why on floor']);

                    return 'Delivered · '.$on->format('M j');

                case 'left_on_trip':
                    $trip = static::staleTrip($box->id);
                    if (! $trip) {
                        return null;
                    }
                    $no = Deliverylog::whereKey($trip->deliverylog_id)->value('trip_number');
                    $save(['ref_id' => $trip->deliverylog_id, 'detail' => $no]);
                    $log('Out of inventory: left on trip '.$no, ['detail' => 'Loaded without a scan · no status sent · Inventory › Why on floor', 'ref_type' => 'trip', 'ref_id' => $trip->deliverylog_id]);

                    return 'Left on trip '.$no;

                case 'missing':
                    $type = Boxissue::firstOrCreate(['issue_type' => 'Missing box']);
                    $issue = Invoiceissue::create(['invoice' => $box->invoice, 'invoice_id' => $box->id, 'container_id' => $box->container_id, 'boxissue_id' => $type->id,
                        'remarks' => 'Not on the floor (Inventory › Why on floor).', 'user_id' => $by->id]);
                    $save(['ref_id' => $issue->id]);
                    static::closeFlags($box->id, 'Box issue #'.$issue->id);
                    $log('Missing: not on the floor', ['result' => 'bad', 'detail' => 'Box issue #'.$issue->id.' · Inventory › Why on floor']);

                    return 'Missing · box issue #'.$issue->id;

                case 'warehouse':
                    $wh = Warehouse::find((int) ($o['warehouse_id'] ?? 0));
                    if (! $wh) {
                        return null;
                    }
                    Invoice::whereKey($box->id)->update(['warehouse_id' => $wh->id]);
                    $save(['ref_id' => $wh->id, 'detail' => $wh->name]);
                    $log('Put in warehouse '.$wh->name, ['warehouse_id' => $wh->id]);

                    return 'In '.$wh->name;
            }

            return null;
        });
    }

    /** Put a box taken out of the inventory back in it. */
    public static function undo(FloorFix $f, User $by): bool
    {
        if ($f->undone_at || ! in_array($f->action, FloorFix::OUT, true)) {
            return false;
        }
        $f->update(['undone_at' => now(), 'undone_by' => $by->id]);
        BoxEvents::log($f->invoice_id, 'office', 'Back in inventory', ['user' => $by, 'code' => $f->code, 'detail' => 'Undo of “'.static::label($f).'” · Inventory › Why on floor', 'result' => 'info']);

        return true;
    }

    /** The box's delivery trip that is over but never scanned loaded. */
    public static function staleTrip(int $invoiceId): ?Tripinvoice
    {
        return Tripinvoice::where('invoice_id', $invoiceId)
            ->where(fn ($q) => $q->where('is_loaded', false)->orWhereNull('is_loaded'))
            ->where(fn ($q) => $q->where('is_delivered', false)->orWhereNull('is_delivered'))
            ->whereIn('deliverylog_id', FloorReasons::tripOver(Deliverylog::query())->select('id'))
            ->latest('id')->first();
    }

    /** Open “Missing” and “not counted” flags of a box are done too. */
    protected static function closeFlags(int $invoiceId, string $text): void
    {
        if (CountFlags::ready()) {
            CountFlag::where('invoice_id', $invoiceId)->whereNull('resolved_at')->whereIn('kind', ['missing', 'nowhere'])
                ->update(['resolution' => $text, 'resolved_by' => auth()->id(), 'resolved_at' => now()]);
        }
    }

    /**
     * After a Database refresh the boxes are the old system's again: do the kept fixes again
     * (warehouse, and “It is here” off a stale trip). Out-of-inventory fixes need nothing: they are read as they are.
     */
    public static function reapply(): int
    {
        static::forget();
        if (! static::ready()) {
            return 0;
        }
        $n = 0;
        foreach (FloorFix::active()->whereIn('action', ['warehouse', 'here'])->orderBy('id')->get() as $f) {
            if ($f->action === 'warehouse' && $f->ref_id) {
                $n += Invoice::whereKey($f->invoice_id)->whereNull('warehouse_id')->update(['warehouse_id' => $f->ref_id]);
            }
            if ($f->action === 'here' && $f->ref_id) {
                $rows = Tripinvoice::where('invoice_id', $f->invoice_id)->where('deliverylog_id', $f->ref_id)
                    ->where(fn ($q) => $q->where('is_loaded', false)->orWhereNull('is_loaded'))->pluck('id');
                if ($rows->isNotEmpty()) {
                    Tripinvoice::whereIn('id', $rows)->delete();
                    Invoice::whereKey($f->invoice_id)->update(['is_assigned' => false]);
                    $n++;
                }
            }
        }

        return $n;
    }
}
