<?php

use App\Models\Connectors\ConnectorEvent;
use App\Models\Connectors\ConnectorLink;
use App\Models\Connectors\ConnectorMapping;
use App\Models\Consolidator;
use App\Support\Connectors\StandardMap;
use Database\Seeders\DemoSeeder;
use Illuminate\Foundation\Testing\RefreshDatabase;

uses(RefreshDatabase::class);

/** Part 101 (board 137): one standard mapping, applied to every consolidator by name. */
beforeEach(function () {
    $this->seed(DemoSeeder::class);
    if (\Illuminate\Support\Facades\Schema::hasColumn('logistichubs', 'island')) {
        $h = \App\Models\Logistichub::query()->orderBy('id')->get();
        $h[0]->forceFill(['island' => 'visayas'])->saveQuietly();
        ($h[1] ?? $h[0]->replicate()->forceFill(['hub_name' => 'Davao', 'hub_code' => 'DVO']))->forceFill(['island' => 'mindanao'])->saveQuietly();
    }
    ConnectorLink::query()->delete();
    $con = Consolidator::firstOrFail();
    $this->link = ConnectorLink::create(['consolidator_id' => $con->id, 'url' => 'https://conn.test', 'mode' => 'pull',
        'token' => 'tok', 'secret' => 'sec', 'key_id' => 'k1', 'state' => 'online', 'paired_at' => now(),
        'statuses' => ['ph_branch_id' => null, 'list' => [
            ['id' => 46, 'name' => 'Arrived Visayas Port', 'branch_id' => null, 'active' => true],
            ['id' => 47, 'name' => 'Arrived Mindanao Port', 'branch_id' => null, 'active' => true],
            ['id' => 31, 'name' => 'Transfer to Region 2 Hub', 'branch_id' => null, 'active' => true],
            ['id' => 15, 'name' => 'Delivered', 'branch_id' => null, 'active' => true],
        ]]]);
});

it('saves the standard and plans by name', function () {
    StandardMap::save(['ds.arrived_port@visayas' => 'Arrived Visayas Port', 'ds.arrived_port@mindanao' => ' Arrived Mindanao Port ',
        'ds.delivered' => 'Delivered', 'ds.sailing' => 'Shipped to island', 'not.a.code' => 'x']);
    expect(StandardMap::all())->toBe(['ds.arrived_port@visayas' => 'Arrived Visayas Port', 'ds.arrived_port@mindanao' => 'Arrived Mindanao Port',
        'ds.delivered' => 'Delivered', 'ds.sailing' => 'Shipped to island']);

    ConnectorMapping::create(['connector_link_id' => $this->link->id, 'key' => 'ds.delivered', 'trackstatus_id' => 31, 'status_name' => 'Transfer to Region 2 Hub', 'skip' => false]);
    $p = StandardMap::plan($this->link->fresh());
    expect($p['set'])->toBe(['ds.arrived_port@visayas', 'ds.arrived_port@mindanao'])
        ->and($p['add'])->toBe(['ds.sailing'])
        ->and($p['different'][0]['key'])->toBe('ds.delivered');
});

it('applies: maps by name, replaces only what you chose, and never touches what was sent', function () {
    StandardMap::save(['ds.arrived_port@mindanao' => 'Arrived Mindanao Port', 'ds.delivered' => 'Delivered']);
    ConnectorMapping::create(['connector_link_id' => $this->link->id, 'key' => 'ds.delivered', 'trackstatus_id' => 31, 'status_name' => 'Transfer to Region 2 Hub', 'skip' => false]);
    $events = ConnectorEvent::count();

    $r = StandardMap::apply($this->link->fresh()); // "Keep theirs" for Delivered
    expect($r['mapped'])->toBe(1)
        ->and(ConnectorMapping::where('key', 'ds.arrived_port@mindanao')->value('trackstatus_id'))->toBe(47)
        ->and(ConnectorMapping::where('key', 'ds.delivered')->value('trackstatus_id'))->toBe(31);

    StandardMap::apply($this->link->fresh(), ['ds.delivered']); // "Use standard"
    expect(ConnectorMapping::where('key', 'ds.delivered')->value('trackstatus_id'))->toBe(15)
        ->and(StandardMap::follows('Delivered', 'ds.delivered'))->toBeTrue()
        ->and(ConnectorEvent::count())->toBe($events);
});

it('opens the Standard tab', function () {
    \Filament\Facades\Filament::setCurrentPanel(\Filament\Facades\Filament::getPanel('admin'));
    $this->actingAs(\App\Models\User::where('email', 'admin@example.com')->firstOrFail()->assignRole('super_admin'));
    StandardMap::save(['ds.delivered' => 'Delivered']);
    \Livewire\Livewire::test(\App\Filament\Pages\ConsolidatorConnections::class, ['con' => $this->link->consolidator_id])
        ->call('setTab', 'std')->assertSee('Standard mapping')->assertSee('Apply to all')
        ->call('previewStd')->assertSee('Apply the standard to 1 consolidator?')
        ->call('applyStd');
    expect(ConnectorMapping::where('key', 'ds.delivered')->value('trackstatus_id'))->toBe(15);
});

it('counts how many consolidators have a name', function () {
    expect(StandardMap::usage('arrived visayas port'))->toBe([1, 1])
        ->and(StandardMap::usage('Shipped to Mindanao port'))->toBe([0, 1]);
});
