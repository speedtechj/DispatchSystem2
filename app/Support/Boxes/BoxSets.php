<?php

namespace App\Support\Boxes;

use App\Models\Boxes\SetSplit;
use App\Models\Deliverylog;
use App\Models\Invoice;
use App\Models\Tripinvoice;
use Illuminate\Support\Collection;
use Illuminate\Support\Str;

/**
 * A set is all the boxes for one customer: the same receiver, phone and city,
 * not delivered yet. "Maria Santos · box 2 of 3".
 */
class BoxSets
{
    public static function keyFor(?string $name, ?string $phone, ?string $city): ?string
    {
        $name = Str::lower(Str::squish(preg_replace('/[^\p{L}\p{N} ]+/u', ' ', (string) $name)));
        if ($name === '') {
            return null;
        }
        $digits = substr(preg_replace('/\D/', '', (string) $phone), -10);
        $city = Str::lower(Str::squish((string) $city));

        return sha1($name.'|'.$digits.'|'.$city);
    }

    /**
     * Part 99e: boxes still to deliver. A box is delivered when the invoice says so OR one of its
     * trip rows does (old boxes delivered on a trip can still have invoices.is_delivered = 0;
     * Find box already reads both). Only boxes from the last 120 days count as one set.
     */
    public static function stillOpen($q, ?\Illuminate\Support\Carbon $since = null)
    {
        return $q->where(fn ($w) => $w->where('invoices.is_delivered', false)->orWhereNull('invoices.is_delivered'))
            ->whereNotExists(fn ($t) => $t->selectRaw('1')->from('tripinvoices')->whereColumn('tripinvoices.invoice_id', 'invoices.id')->where('tripinvoices.is_delivered', true))
            ->where('invoices.created_at', '>=', $since ?? now()->subDays(120));
    }

    /** Every box of this box's set (itself included), oldest first. */
    public static function members(Invoice $invoice): Collection
    {
        if (! $invoice->set_key) {
            return collect([$invoice]);
        }

        return Invoice::query()->with('container:id,container_no')
            ->where('set_key', $invoice->set_key)
            ->where(fn ($q) => static::stillOpen($q, ($invoice->created_at ?? now())->copy()->subDays(120))->orWhere('invoices.id', $invoice->id))
            ->orderBy('id')->get();
    }

    /**
     * At unload: the box's place in its set, and where the other boxes are.
     *
     * @return array{n: int, of: int, name: string, text: string, kind: string}|null
     */
    public static function atUnload(Invoice $invoice): ?array
    {
        $all = static::members($invoice);
        if ($all->count() < 2) {
            return null;
        }
        $n = $all->search(fn ($b) => $b->id === $invoice->id) + 1;
        $here = $all->where('container_id', $invoice->container_id);
        $waiting = $here->where('id', '!=', $invoice->id)->filter(fn ($b) => ! $b->is_verified)->count();
        $elsewhere = $all->where('container_id', '!=', $invoice->container_id)->filter(fn ($b) => ! $b->is_verified)->count();
        $done = $all->filter(fn ($b) => $b->is_verified)->count();

        $text = match (true) {
            $waiting === 0 && $elsewhere === 0 => '✓ All '.$all->count().' boxes are off the container.',
            $elsewhere === 0 => $waiting.' more still in this container.',
            $waiting === 0 => $elsewhere.' '.($elsewhere === 1 ? 'is' : 'are').' in another container (not here yet).',
            default => $waiting.' more in this container, '.$elsewhere.' in another container.',
        };

        return ['n' => $n, 'of' => $all->count(), 'here' => $here->count(), 'name' => Str::title((string) $invoice->receiver_name), 'text' => $text,
            'kind' => $elsewhere > 0 ? 'split' : ($waiting === 0 && $done === $all->count() ? 'done' : 'wait')];
    }

    /**
     * On a truck: how many of the set are loaded, and where the others are.
     *
     * @return array{n: int, of: int, name: string, text: string, kind: string}|null
     */
    public static function onTrip(Invoice $invoice, Deliverylog $trip, string $tripColumn = 'deliverylog_id', string $loadedColumn = 'is_loaded'): ?array
    {
        $all = static::members($invoice);
        if ($all->count() < 2) {
            return null;
        }
        $rows = Tripinvoice::whereIn('invoice_id', $all->pluck('id'))->where($tripColumn, $trip->id)->get()->keyBy('invoice_id');
        $loaded = $rows->filter(fn ($r) => $r->{$loadedColumn})->count();
        $left = $all->filter(fn ($b) => isset($rows[$b->id]) && ! $rows[$b->id]->{$loadedColumn});
        $off = $all->filter(fn ($b) => ! isset($rows[$b->id]));

        $parts = [];
        if ($left->isNotEmpty()) {
            $parts[] = 'Still to load: '.$left->map(fn ($b) => $b->invoice.($b->whSection ? ' ('.$b->whSection->code.')' : ''))->join(', ');
        }
        if ($off->isNotEmpty()) {
            $parts[] = $off->count().' not on this trip ('.$off->map(fn ($b) => $b->invoice)->join(', ').')';
        }

        return ['n' => $loaded, 'of' => $all->count(), 'name' => Str::title((string) $invoice->receiver_name),
            'text' => $parts ? implode(' · ', $parts) : '✓ Complete · all '.$all->count().' boxes loaded',
            'kind' => $off->isNotEmpty() ? 'split' : ($left->isEmpty() ? 'done' : 'wait')];
    }

    /** Text the customer once per trip: some boxes are on the way, the rest follow (SMS kind "set_split", off by default). */
    public static function textRestFollows(SetSplit $split, Deliverylog $trip, string $tripColumn = 'deliverylog_id', string $loadedColumn = 'is_loaded'): void
    {
        try {
            if (! \App\Support\Sms\SmsSettings::on('set_split') || ! ($inv = $split->invoice)) {
                return;
            }
            $key = substr(sha1('split'.$trip->id.$inv->set_key), 0, 40);
            if (\App\Models\Sms\SmsMessage::where('kind', 'set_split')->where('receiver_key', $key)->exists()) {
                return;
            }
            $ids = static::members($inv)->pluck('id');
            $loaded = Tripinvoice::whereIn('invoice_id', $ids)->where($tripColumn, $trip->id)->where($loadedColumn, true)->count();
            $behind = SetSplit::where('deliverylog_id', $trip->id)->whereIn('invoice_id', $ids)->with('invoice')->get()->pluck('invoice.invoice')->filter();
            $lang = \App\Support\Sms\Templates::langFor($inv->receiver_province);
            $text = \App\Support\Sms\Templates::render(\App\Support\Sms\Templates::get('set_split', $lang), [
                'name' => \App\Support\Sms\SmsEvents::firstName($inv->receiver_name), 'box_count' => $loaded,
                'boxes' => \App\Support\Sms\SmsEvents::codes($behind->all()), 'hub_phone' => \App\Support\Sms\SmsSettings::officePhone(),
            ]);
            \App\Support\Sms\SmsSender::send('set_split', $inv->receiver_mobile_no, Str::title((string) $inv->receiver_name), $text,
                ['receiver_key' => $key, 'deliverylog_id' => $trip->id, 'invoice_ids' => $ids->all(), 'lang' => $lang]);
        } catch (\Throwable $e) {
            report($e);
        }
    }

    /**
     * Customers on a trip whose set is not complete on the truck, for the Done screen.
     *
     * @return list<array{key: string, name: string, have: int, of: int, missing: list<array{id: int, invoice: string, where: string}>, reason: ?string}>
     */
    public static function openOnTrip(Deliverylog $trip, string $tripColumn = 'deliverylog_id', string $loadedColumn = 'is_loaded'): array
    {
        $rows = Tripinvoice::with('invdata')->where($tripColumn, $trip->id)->get();
        $keys = $rows->pluck('invdata.set_key')->filter()->unique();
        if ($keys->isEmpty()) {
            return [];
        }
        $loadedIds = $rows->filter(fn ($r) => $r->{$loadedColumn})->pluck('invoice_id')->all();
        $boxes = Invoice::with(['whSection:id,code', 'container:id,container_no'])->whereIn('set_key', $keys)
            ->where(fn ($q) => static::stillOpen($q)
                // Part 99h: a box loaded on another trip is on another truck, not left behind
                ->whereNotExists(fn ($t) => $t->selectRaw('1')->from('tripinvoices')->whereColumn('tripinvoices.invoice_id', 'invoices.id')
                    ->where('tripinvoices.'.$tripColumn, '!=', $trip->id)->where('tripinvoices.'.$loadedColumn, true))
                ->orWhereIn('invoices.id', $rows->pluck('invoice_id'))) // Part 99e
            ->get()->groupBy('set_key');
        $reasons = SetSplit::where('deliverylog_id', $trip->id)->get()->keyBy('invoice_id');
        $onTrip = $rows->pluck('invoice_id')->all();

        $out = [];
        foreach ($boxes as $key => $set) {
            if ($set->count() < 2) {
                continue;
            }
            $all = $set->reject(fn ($b) => in_array($b->id, $loadedIds, true));
            if ($all->isEmpty() || $set->count() === $all->count()) {
                continue; // complete, or none of it loaded yet
            }
            // Part 103 (board 139): only a box of the same batch (container) as the boxes on this trip is left behind;
            // a box of another batch goes with its own batch: shown as info, it never stops the trip
            $batches = $set->filter(fn ($b) => in_array($b->id, $loadedIds, true))->pluck('container_id')->filter()->unique()->all();
            [$missing, $other] = $all->partition(fn ($b) => in_array($b->id, $onTrip, true) || ! $b->container_id || $batches === [] || in_array($b->container_id, $batches, true));
            $first = $set->first();
            $out[] = [
                'key' => $key, 'name' => Str::title((string) $first->receiver_name), 'have' => $set->count() - $all->count(), 'of' => $set->count(),
                'other' => $other->map(fn ($b) => ['id' => $b->id, 'invoice' => $b->invoice, 'container' => $b->container?->container_no])->values()->all(),
                'missing' => $missing->map(fn ($b) => ['id' => $b->id, 'invoice' => $b->invoice,
                    'where' => in_array($b->id, $onTrip, true) ? 'on this trip, not loaded'.($b->whSection ? ' · section '.$b->whSection->code : '')
                        : (! $b->is_verified ? 'not unloaded yet'.($b->container ? ' · container '.$b->container->container_no : '') : ($b->whSection ? 'section '.$b->whSection->code : 'in the warehouse')),
                    'reason' => $reasons[$b->id]->reason ?? null])->values()->all(),
            ];
        }

        return $out;
    }
}
