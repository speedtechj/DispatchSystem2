#!/usr/bin/env bash
#
# Dispatch System — Part 99e-h: set check fixes (delivered, other trip) + tests
# Only the files changed in this step; the rest of your project is left as it is.
#
#   cd /var/www/vhosts/icargoxpress.net/wmsv2.icargoxpress.net   (or your project folder)
#   bash part99h-set-other-trip.sh

set -euo pipefail
[ -f artisan ] || { echo "Run this from inside your DispatchSystem project folder (the one with 'artisan')."; exit 1; }

STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP="../DispatchSystem-backup-$STAMP.tar.gz"
echo "▶ Backing up the project to $BACKUP"
tar -czf "$BACKUP" --exclude=vendor --exclude=node_modules --exclude=storage/logs .

echo "▶ Writing 2 files"

# ---------------------------------------------------------------- app/Support/Boxes/BoxSets.php
mkdir -p 'app/Support/Boxes'
cat > 'app/Support/Boxes/BoxSets.php' <<'DISPATCH_FILE_END_0'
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
            $missing = $set->reject(fn ($b) => in_array($b->id, $loadedIds, true));
            if ($missing->isEmpty() || $set->count() === $missing->count()) {
                continue; // complete, or none of it loaded yet
            }
            $first = $set->first();
            $out[] = [
                'key' => $key, 'name' => Str::title((string) $first->receiver_name), 'have' => $set->count() - $missing->count(), 'of' => $set->count(),
                'missing' => $missing->map(fn ($b) => ['id' => $b->id, 'invoice' => $b->invoice,
                    'where' => in_array($b->id, $onTrip, true) ? 'on this trip, not loaded'.($b->whSection ? ' · section '.$b->whSection->code : '')
                        : (! $b->is_verified ? 'not unloaded yet'.($b->container ? ' · container '.$b->container->container_no : '') : ($b->whSection ? 'section '.$b->whSection->code : 'in the warehouse')),
                    'reason' => $reasons[$b->id]->reason ?? null])->values()->all(),
            ];
        }

        return $out;
    }
}
DISPATCH_FILE_END_0

# ---------------------------------------------------------------- tests/Feature/SetDeliveredPart99eTest.php
mkdir -p 'tests/Feature'
cat > 'tests/Feature/SetDeliveredPart99eTest.php' <<'DISPATCH_FILE_END_1'
<?php

use App\Models\Deliverylog;
use App\Models\Invoice;
use App\Models\Tripinvoice;
use App\Support\Boxes\BoxSets;
use Database\Seeders\DemoSeeder;
use Illuminate\Foundation\Testing\RefreshDatabase;

uses(RefreshDatabase::class);

/** Part 99e: a box delivered on an old trip (only the trip row says Delivered) is not "left behind". */
it('does not count a box delivered on another trip as missing', function () {
    $this->seed(DemoSeeder::class);
    $row = Tripinvoice::whereNotNull('deliverylog_id')->firstOrFail();
    $trip = Deliverylog::findOrFail($row->deliverylog_id);
    $box = Invoice::findOrFail($row->invoice_id);
    $key = 'test-set-99e';
    $box->forceFill(['set_key' => $key])->saveQuietly();
    $row->forceFill(['is_loaded' => true])->saveQuietly();

    // the same customer's older box: delivered on another trip, but invoices.is_delivered was never set
    $old = $box->replicate();
    $old->forceFill(['invoice' => '9990001', 'set_key' => $key, 'is_delivered' => false])->saveQuietly();
    $otherTrip = Deliverylog::whereKeyNot($trip->id)->first();
    if (! $otherTrip) {
        $otherTrip = $trip->replicate();
        $otherTrip->forceFill(['trip_number' => 'T99E-OLD'])->saveQuietly(); // trip numbers are unique
    }
    // a copy of a real trip row, so every required column is filled
    $oldRow = $row->replicate();
    $oldRow->forceFill(['invoice_id' => $old->id, 'invoice' => $old->invoice, 'deliverylog_id' => $otherTrip->id, 'is_loaded' => true, 'is_delivered' => true, 'delivered_at' => now()])->saveQuietly();

    expect(BoxSets::openOnTrip($trip->fresh()))->toBe([]);

    // a box of the set that is really still in the warehouse is still asked about
    $left = $box->replicate();
    $left->forceFill(['invoice' => '9990002', 'set_key' => $key, 'is_delivered' => false])->saveQuietly();
    $open = BoxSets::openOnTrip($trip->fresh());
    expect($open)->toHaveCount(1)
        ->and(collect($open[0]['missing'])->pluck('id')->all())->toBe([$left->id]);
});

/** Part 99h: a box of the set loaded on another trip is on another truck, not left behind. */
it('does not count a box loaded on another trip as missing', function () {
    $this->seed(DemoSeeder::class);
    $row = Tripinvoice::whereNotNull('deliverylog_id')->firstOrFail();
    $trip = Deliverylog::findOrFail($row->deliverylog_id);
    $box = Invoice::findOrFail($row->invoice_id);
    $box->forceFill(['set_key' => 'test-set-99h'])->saveQuietly();
    $row->forceFill(['is_loaded' => true])->saveQuietly();

    $other = $box->replicate();
    $other->forceFill(['invoice' => '9990003', 'set_key' => 'test-set-99h', 'is_delivered' => false])->saveQuietly();
    $otherTrip = $trip->replicate();
    $otherTrip->forceFill(['trip_number' => 'T99H-OTHER'])->saveQuietly();
    $otherRow = $row->replicate();
    $otherRow->forceFill(['invoice_id' => $other->id, 'invoice' => $other->invoice, 'deliverylog_id' => $otherTrip->id, 'is_loaded' => true, 'is_delivered' => false])->saveQuietly();

    expect(BoxSets::openOnTrip($trip->fresh()))->toBe([]);
});
DISPATCH_FILE_END_1

echo "▶ Clearing caches"
php artisan optimize:clear
php artisan queue:restart >/dev/null 2>&1 || true   # the worker picks up the new code

echo "▶ Running the tests"
php artisan test --filter="SetDeliveredPart99eTest|BoxSets|Sets" || echo "Some tests failed — send the red text for help."

echo
echo "✓ Done. Backup: $BACKUP"
