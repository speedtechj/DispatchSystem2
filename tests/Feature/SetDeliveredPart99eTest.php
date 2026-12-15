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
