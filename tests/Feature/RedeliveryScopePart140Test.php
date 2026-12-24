<?php

use App\Models\DeliveryAttempt;
use App\Models\Invoice;
use App\Models\User;
use App\Models\Warehouse;
use App\Support\Deliveries\NextTry;
use Database\Seeders\DemoSeeder;
use Illuminate\Foundation\Testing\RefreshDatabase;

uses(RefreshDatabase::class);

/** Part 140: Redelivery shows only the boxes of the user's warehouse; head office (no warehouse) sees all. */
it('hides another warehouse boxes from Redelivery', function () {
    $this->seed(DemoSeeder::class);
    $u = User::where('email', 'warehouse@example.com')->firstOrFail();
    $other = Warehouse::where('id', '!=', $u->warehouse_id)->first() ?? tap(Warehouse::findOrFail($u->warehouse_id)->replicate()->fill(['name' => 'Zqv Warehouse']))->save();
    $t = \App\Models\Tripinvoice::query()->firstOrFail();
    $box = Invoice::findOrFail($t->invoice_id);
    $box->forceFill(['warehouse_id' => $other->id, 'is_delivered' => false])->saveQuietly();
    $a = DeliveryAttempt::create(['tripinvoice_id' => $t->id, 'invoice_id' => $t->invoice_id, 'deliverylog_id' => $t->deliverylog_id, 'user_id' => $u->id, 'reason' => 'no_one_home', 'next_try_on' => today()]);

    expect(NextTry::mine($u)->pluck('id'))->not->toContain($a->id)
        ->and(NextTry::open()->pluck('id'))->toContain($a->id);

    $box->forceFill(['warehouse_id' => $u->warehouse_id])->saveQuietly();
    expect(NextTry::mine($u)->pluck('id'))->toContain($a->id);

    $head = User::where('email', 'admin@example.com')->firstOrFail()->forceFill(['warehouse_id' => null]);
    expect(NextTry::mine($head)->pluck('id'))->toContain($a->id);
});
