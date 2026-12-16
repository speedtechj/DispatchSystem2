<?php

use App\Models\Container;
use App\Models\Deliverylog;
use App\Models\Invoice;
use App\Models\Tripinvoice;
use App\Support\Boxes\BoxSets;
use Database\Seeders\DemoSeeder;
use Illuminate\Foundation\Testing\RefreshDatabase;

uses(RefreshDatabase::class);

/** Part 103 (board 139): only a box of the same batch (container) is left behind; another batch is info only. */
beforeEach(function () {
    $this->seed(DemoSeeder::class);
    $this->row = Tripinvoice::whereNotNull('deliverylog_id')->firstOrFail();
    $this->trip = Deliverylog::findOrFail($this->row->deliverylog_id);
    $this->box = Invoice::findOrFail($this->row->invoice_id);
    $this->a = Container::query()->firstOrFail();
    $this->b = $this->a->replicate();
    $this->b->forceFill(['container_no' => 'TGHU5520187'])->saveQuietly();
    $this->box->forceFill(['set_key' => 'set-103', 'container_id' => $this->a->id])->saveQuietly();
    $this->row->forceFill(['is_loaded' => true])->saveQuietly();
    $make = function (string $no, int $container) {
        $i = $this->box->replicate();
        $i->forceFill(['invoice' => $no, 'set_key' => 'set-103', 'container_id' => $container, 'is_delivered' => false])->saveQuietly();

        return $i;
    };
    $this->same = $make('9910301', $this->a->id);
    $this->other = $make('9910302', $this->b->id);
});

it('keeps a box of the same batch as left behind and shows another batch as info', function () {
    $o = BoxSets::openOnTrip($this->trip->fresh());
    expect($o)->toHaveCount(1)
        ->and(collect($o[0]['missing'])->pluck('id')->all())->toBe([$this->same->id])
        ->and(collect($o[0]['other'])->pluck('id')->all())->toBe([$this->other->id])
        ->and($o[0]['other'][0]['container'])->toBe('TGHU5520187');
});

it('does not stop the trip for another batch only', function () {
    $this->same->forceFill(['container_id' => $this->b->id])->saveQuietly(); // both left-behind boxes in another batch
    $o = BoxSets::openOnTrip($this->trip->fresh());
    expect($o[0]['missing'])->toBe([])
        ->and(collect($o)->filter(fn ($x) => collect($x['missing'])->contains(fn ($m) => ! $m['reason']))->count())->toBe(0);
});
