<?php

use App\Models\Connectors\ConnectorEvent;
use App\Models\Connectors\ConnectorLink;
use App\Models\Connectors\ConnectorMapping;
use App\Models\Consolidator;
use App\Models\Deliverylog;
use App\Models\Invoice;
use App\Models\Tripinvoice;
use App\Models\User;
use App\Support\Connectors\FixStatus;
use App\Support\Connectors\Recorder;
use App\Support\Shipping\Shipments;
use Database\Seeders\DemoSeeder;
use Illuminate\Foundation\Testing\RefreshDatabase;

uses(RefreshDatabase::class);

/** Part 109 (board 142) */
beforeEach(function () {
    $this->seed(DemoSeeder::class);
    $this->admin = User::where('email', 'admin@example.com')->firstOrFail();
    $this->actingAs($this->admin);
    $this->trip = Deliverylog::firstOrFail();
    $this->inv = Invoice::findOrFail(Tripinvoice::where('deliverylog_id', $this->trip->id)->value('invoice_id'));
    $con = Consolidator::where('code', $this->inv->location_code)->firstOrFail();
    $this->link = ConnectorLink::create(['consolidator_id' => $con->id, 'url' => 'https://conn.test', 'mode' => 'push',
        'token' => 'tok-109', 'secret' => 'sec-109', 'key_id' => 'key-109', 'state' => 'online', 'paired_at' => now()]);
    Recorder::forgetLinks();
    ConnectorMapping::create(['connector_link_id' => $this->link->id, 'key' => 'ds.to_port', 'trackstatus_id' => 7, 'status_name' => 'Bound to Mindanao Port']);
    ConnectorMapping::create(['connector_link_id' => $this->link->id, 'key' => 'ds.to_port@visayas', 'trackstatus_id' => 8, 'status_name' => 'Bound to Visayas Port']);
});

it('changes a saved status to the right one of their list, for the other boxes too', function () {
    $a = Recorder::record($this->inv, 'ds.to_port', null, ['source' => 'sea:99:'.$this->inv->id]);
    $other = $this->inv->replicate();
    $other->forceFill(['invoice' => 'FX10901'])->save();
    $b = Recorder::record($other, 'ds.to_port', null, ['source' => 'sea:99:'.$other->id]);
    ConnectorEvent::whereKey([$a->id, $b->id])->update(['state' => 'saved', 'row_id' => 1]);
    $a->refresh();

    expect(FixStatus::canFix($a))->toBeTrue()
        ->and(collect(FixStatus::options($a))->pluck('name')->all())->toContain('Bound to Visayas Port')
        ->and(FixStatus::others($a)->count())->toBe(1)
        ->and(FixStatus::send($a, 'ds.to_port@visayas', '  ', true, $this->admin))->toBe(0);

    expect(FixStatus::send($a, 'ds.to_port@visayas', 'Cebu box, not Mindanao', true, $this->admin))->toBe(2);
    $fix = ConnectorEvent::where('corrects', $a->uid)->sole();
    expect($fix->place)->toBe('Visayas')->and($fix->state)->toBe('ready')->and($a->fresh()->undone_by)->toBe($fix->uid)
        ->and(ConnectorEvent::where('corrects', $b->uid)->exists())->toBeTrue()
        ->and(FixStatus::canFix($a->fresh()))->toBeFalse();
});

it('shows the Change status button on Consolidator tracking', function () {
    $a = Recorder::record($this->inv, 'ds.to_port', null, ['source' => 'sea:98:'.$this->inv->id]);
    $a->update(['state' => 'saved', 'row_id' => 5]);
    \Livewire\Livewire::test(\App\Filament\Pages\ConsolidatorTracking::class)->set('box', $this->inv->invoice)->call('findBox')
        ->assertSee('Change status…')->call('openFix', $a->id)->assertSee('Bound to Visayas Port')
        ->set('fixKey', 'ds.to_port@visayas')->set('fixWhy', 'wrong island')->call('sendFix');
    expect(ConnectorEvent::where('corrects', $a->uid)->exists())->toBeTrue();
});

it('previews what each consolidator will see before to port', function () {
    $s = Shipments::create($this->trip);
    $p = FixStatus::preview($s, 'at_port');
    expect($p)->not->toBeNull()->and($p['rows'])->not->toBeEmpty()->and($p['rows'][0]['name'])->not->toBeNull();
});
