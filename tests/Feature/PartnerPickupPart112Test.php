<?php

use App\Models\Connectors\ConnectorEvent;
use App\Models\Connectors\ConnectorLink;
use App\Models\Consolidator;
use App\Models\Deliverylog;
use App\Models\Invoice;
use App\Models\Logistichub;
use App\Models\Tripinvoice;
use App\Models\User;
use App\Support\Connectors\Recorder;
use App\Support\Shipping\Islands;
use App\Support\Shipping\PartnerPickups;
use Database\Seeders\DemoSeeder;
use Illuminate\Foundation\Testing\RefreshDatabase;

uses(RefreshDatabase::class);

/** Part 112 (board 144): the partner's own truck takes the boxes at our warehouse; island per box. */
beforeEach(function () {
    $this->seed(DemoSeeder::class);
    $this->admin = User::where('email', 'admin@example.com')->firstOrFail();
    $this->actingAs($this->admin);
    $this->trip = Deliverylog::firstOrFail();
    $this->row = Tripinvoice::where('deliverylog_id', $this->trip->id)->firstOrFail();
    $this->box = Invoice::findOrFail($this->row->invoice_id);
    $this->hub = Logistichub::findOrFail($this->trip->logistichub_id)->replicate();
    $this->hub->fill(['hub_name' => 'VisMin Partner', 'hub_code' => 'VMP', 'is_company' => true])->forceFill(['island' => Islands::PER_BOX, 'partner_pickup' => true])->save();
    $this->trip->forceFill(['assigned_to' => $this->hub->id])->save();
    $this->row->forceFill(['is_loaded' => true])->saveQuietly();
});

it('takes the island of each box for a per box hub, and is not a sea hub', function () {
    $this->box->forceFill(['receiver_province' => 'Cebu'])->saveQuietly();
    expect(Islands::forBox($this->hub, $this->box))->toBe('visayas')
        ->and(Islands::bySea($this->hub->fresh()))->toBeFalse()
        ->and(Islands::pickup($this->hub->fresh()))->toBeTrue();
    $this->box->forceFill(['receiver_province' => 'Davao del Sur'])->saveQuietly();
    expect(Islands::forBox($this->hub, $this->box->fresh()))->toBe('mindanao');
});

it('hands the trip over: closes it, writes the box history and sends the pickup status with the box island', function () {
    $this->box->forceFill(['receiver_province' => 'Davao del Sur'])->saveQuietly();
    $con = Consolidator::where('code', $this->box->location_code)->firstOrFail();
    ConnectorLink::create(['consolidator_id' => $con->id, 'url' => 'https://conn.test', 'mode' => 'push',
        'token' => 'tok-112', 'secret' => 'sec-112', 'key_id' => 'key-112', 'state' => 'online', 'paired_at' => now()]);
    Recorder::forgetLinks();

    expect(PartnerPickups::hubOf($this->trip->fresh())?->id)->toBe($this->hub->id);
    $p = PartnerPickups::handover($this->trip->fresh(), ['plate' => 'nab 4471', 'driver' => 'Their Driver', 'boxes' => 1, 'photos' => [], 'signature' => null], $this->admin);
    expect($p)->not->toBeNull()->and($p->plate)->toBe('NAB 4471')
        ->and((bool) $this->trip->fresh()->is_active)->toBeFalse()
        ->and(PartnerPickups::handover($this->trip->fresh(), ['plate' => 'x', 'driver' => 'y', 'boxes' => 1], $this->admin))->toBeNull();
    $e = ConnectorEvent::where('invoice_id', $this->box->id)->where('code', 'ds.partner_pickup')->sole();
    expect($e->place)->toBe('Mindanao');
});

it('shows the hand over card on the trip page and saves it', function () {
    if (! class_exists(\App\Filament\Pages\Trip::class)) {
        $this->markTestSkipped('no trip page');
    }
    \Filament\Facades\Filament::setCurrentPanel(\Filament\Facades\Filament::getPanel('admin'));
    \Livewire\Livewire::withQueryParams(['trip' => $this->trip->id])->test(\App\Filament\Pages\Trip::class)
        ->assertSee('Hand over to VisMin Partner')->call('handover')->assertHasErrors(['hoPlate', 'hoDriver', 'hoCount'])
        ->set('hoPlate', 'NAB 4471')->set('hoDriver', 'Their Driver')->set('hoCount', 1)->call('handover')->assertHasNoErrors();
    expect(PartnerPickups::of($this->trip->fresh()))->not->toBeNull();
});
