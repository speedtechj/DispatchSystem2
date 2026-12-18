<?php

use App\Models\Container;
use App\Models\Deliverylog;
use App\Models\Invoice;
use App\Models\Tripinvoice;
use App\Models\User;
use App\Support\Shipping\Shipments;
use Database\Seeders\DemoSeeder;
use Illuminate\Foundation\Testing\RefreshDatabase;

uses(RefreshDatabase::class);

/** Part 110 (board 143): a box of the same batch left behind no longer stops Loaded & sealed; it is noticed. */
beforeEach(function () {
    $this->seed(DemoSeeder::class);
    $this->actingAs(User::where('email', 'admin@example.com')->firstOrFail());
    $this->row = Tripinvoice::whereNotNull('deliverylog_id')->firstOrFail();
    $this->trip = Deliverylog::findOrFail($this->row->deliverylog_id);
    $box = Invoice::findOrFail($this->row->invoice_id);
    $c = Container::query()->firstOrFail();
    $box->forceFill(['set_key' => 'set-110', 'container_id' => $c->id])->saveQuietly();
    $this->row->forceFill(['is_loaded' => true])->saveQuietly();
    $this->left = $box->replicate();
    $this->left->forceFill(['invoice' => '9911001', 'set_key' => 'set-110', 'container_id' => $c->id, 'is_delivered' => false])->saveQuietly();
});

it('does not block sealing for a box left behind, and tells the office and the box history', function () {
    $s = Shipments::create($this->trip);
    expect(Shipments::leftBehind($s))->toHaveCount(1)
        ->and(collect(Shipments::blockers($s, 'sealed'))->filter(fn ($b) => str_contains($b, 'without a reason'))->all())->toBe([]);

    $n = Shipments::noticeLeftBehind($s);
    expect($n)->toBe(1);
    if (class_exists(\App\Models\Boxes\BoxEvent::class)) {
        expect(\App\Models\Boxes\BoxEvent::where('invoice_id', $this->left->id)->where('title', 'like', 'Left behind%')->exists())->toBeTrue();
    }
});
