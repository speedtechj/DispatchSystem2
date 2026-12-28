<?php

use App\Models\Logistichub;
use App\Support\Connectors\Codes;
use App\Support\Connectors\StandardMap;
use App\Support\Shipping\Islands;
use Database\Seeders\DemoSeeder;
use Illuminate\Foundation\Testing\RefreshDatabase;

uses(RefreshDatabase::class);

/** Part 159: a per box hub gives Visayas and Mindanao statuses (never "Per_Box"); hidden sea statuses stay hidden. */
it('lists Visayas and Mindanao for a per box hub, never Per_Box', function () {
    if (! Islands::ready()) {
        $this->markTestSkipped('no island column');
    }
    $this->seed(DemoSeeder::class);
    $hub = Logistichub::firstOrFail()->replicate();
    $hub->fill(['hub_name' => 'Per Box Partner', 'hub_code' => 'PBP', 'is_company' => true, 'island' => Islands::PER_BOX])->save();

    expect(Codes::islandPlaces())->toContain('Visayas')->toContain('Mindanao')->not->toContain('Per_Box')->not->toContain('Per Box');
    expect(StandardMap::ourNames())->toMatchArray([
        'ds.sailing@mindanao' => 'In transit by sea to Mindanao',
        'ds.arrived_port@mindanao' => 'Arrived at Mindanao port',
    ]);
});

it('keeps a hidden sea status hidden on every island', function () {
    $keys = StandardMap::withIslandSiblings(['ds.to_port@visayas', 'ds.unloaded']);
    expect($keys)->toContain('ds.to_port@visayas')->toContain('ds.unloaded');
    foreach (Codes::places('island') as $p) {
        expect($keys)->toContain(Codes::key('ds.to_port', $p));
    }
});

it('adds the new island row of a code you set for an island, and nothing else', function () {
    if (! Islands::ready()) {
        $this->markTestSkipped('no island column');
    }
    $this->seed(DemoSeeder::class);
    $hub = Logistichub::firstOrFail()->replicate();
    $hub->fill(['hub_name' => 'Per Box Partner', 'hub_code' => 'PBP', 'is_company' => true, 'island' => Islands::PER_BOX])->save();
    StandardMap::save(['ds.sailing@visayas' => 'In transit by sea to Visayas', 'ds.delivered' => 'Delivered']);

    $std = StandardMap::forUse();
    expect($std['ds.sailing@mindanao'] ?? null)->toBe('In transit by sea to Mindanao')
        ->and($std)->not->toHaveKey('ds.to_port@mindanao')->not->toHaveKey('ds.arrived_port')
        ->and(StandardMap::all())->not->toHaveKey('ds.sailing@mindanao');
});
