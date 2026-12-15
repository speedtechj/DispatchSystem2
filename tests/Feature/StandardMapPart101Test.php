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

/** Part 101b: our names, hidden rows, and Use standard for all. */
it('fills our names: any rows, islands, and In transit next to an arrived place row', function () {
    $names = StandardMap::ourNames(['ds.transfer@tarlac' => 'Transferred Luzon Hub - Tarlac']);
    expect($names['ds.unloaded'])->toBe('Arrived at Philippine Warehouse')
        ->and($names['ds.load.1'])->toBe('Out for delivery')
        ->and($names['ds.transfer@tarlac'])->toBe('Transferred Luzon Hub - Tarlac');
    if (\Illuminate\Support\Facades\Schema::hasColumn('logistichubs', 'island')) {
        expect($names['ds.arrived_port@mindanao'] ?? null)->toBe('Arrived at Mindanao port')
            ->and($names['ds.to_port@visayas'] ?? null)->toBe('Handed to shipping line for Visayas');
    }
    if (in_array('ds.transfer_out@tarlac', collect(\App\Support\Connectors\Codes::rows())->pluck('key')->all(), true)) {
        expect($names['ds.transfer_out@tarlac'])->toBe('In transit to Tarlac');
    }
});

it('hides a row: Don\'t send at the consolidator, nothing sent before changes', function () {
    ConnectorMapping::create(['connector_link_id' => $this->link->id, 'key' => 'ds.waiting_next_try', 'trackstatus_id' => 15, 'status_name' => 'Delivered', 'skip' => false]);
    StandardMap::save(['ds.delivered' => 'Delivered'], ['ds.waiting_next_try', 'ds.back_to_hub.2']);
    expect(StandardMap::hidden())->toBe(['ds.waiting_next_try', 'ds.back_to_hub.2']);

    $p = StandardMap::plan($this->link->fresh());
    expect($p['set'])->toContain('ds.back_to_hub.2')
        ->and(collect($p['different'])->pluck('key')->all())->toBe(['ds.waiting_next_try']);

    StandardMap::apply($this->link->fresh(), ['ds.waiting_next_try']); // Use standard for all
    expect((bool) ConnectorMapping::where('key', 'ds.waiting_next_try')->value('skip'))->toBeTrue()
        ->and((bool) ConnectorMapping::where('key', 'ds.back_to_hub.2')->value('skip'))->toBeTrue()
        ->and(ConnectorMapping::where('key', 'ds.delivered')->value('trackstatus_id'))->toBe(15);
});


/** Part 101c: missing names are added like "＋ Add our standard statuses" (key = code, ids from the answer) and mapped. */
it('adds the missing names to their CMS and maps them with the ids from the answer', function () {
    $this->link->forceFill(['mode' => 'push'])->save();
    $sent = [];
    \Illuminate\Support\Facades\Http::fake(function (\Illuminate\Http\Client\Request $r) use (&$sent) {
        $path = parse_url($r->url(), PHP_URL_PATH);
        if ($path === '/api/v1/statuses' && $r->method() === 'POST') {
            $sent = $r['statuses'];

            return \Illuminate\Support\Facades\Http::response(['statuses' => [['id' => 90, 'name' => 'Out for delivery', 'result' => 'added']]]);
        }
        if ($path === '/api/v1/statuses') {
            return \Illuminate\Support\Facades\Http::response(['statuses' => []]); // a list read back without the new one
        }

        return \Illuminate\Support\Facades\Http::response(['saved' => 1, 'retried' => 0]);
    });
    StandardMap::save(['ds.load.1' => 'Out for delivery']);

    $r = StandardMap::apply($this->link->fresh(), [], true);
    expect($sent)->toBe([['name' => 'Out for delivery', 'key' => 'ds.load.1']])
        ->and($r['added'])->toBe(1)->and($r['mapped'])->toBe(1)->and($r['error'])->toBeNull()
        ->and(ConnectorMapping::where('key', 'ds.load.1')->value('trackstatus_id'))->toBe(90);
});

/** Part 101d: a ⚠ row (they map something else) set to "Use standard" gets its new name added, then mapped. */
it('adds the name of a row they mapped differently when you choose Use standard', function () {
    $this->link->forceFill(['mode' => 'push'])->save();
    \Illuminate\Support\Facades\Http::fake(function (\Illuminate\Http\Client\Request $r) {
        $path = parse_url($r->url(), PHP_URL_PATH);
        if ($path === '/api/v1/statuses' && $r->method() === 'POST') {
            return \Illuminate\Support\Facades\Http::response(['statuses' => [['id' => 91, 'name' => 'Arrived at Philippine Warehouse', 'result' => 'added']]]);
        }
        if ($path === '/api/v1/statuses') {
            return \Illuminate\Support\Facades\Http::response(['statuses' => []]);
        }

        return \Illuminate\Support\Facades\Http::response(['saved' => 1, 'retried' => 0]);
    });
    ConnectorMapping::create(['connector_link_id' => $this->link->id, 'key' => 'ds.unloaded', 'trackstatus_id' => 31, 'status_name' => 'Transfer to Region 2 Hub', 'skip' => false]);
    StandardMap::save(['ds.unloaded' => 'Arrived at Philippine Warehouse']);
    expect(StandardMap::plan($this->link->fresh())['different'][0]['new'])->toBeTrue();

    $r = StandardMap::apply($this->link->fresh(), ['ds.unloaded'], true);
    expect($r['added'])->toBe(1)->and($r['mapped'])->toBe(1)
        ->and(ConnectorMapping::where('key', 'ds.unloaded')->value('trackstatus_id'))->toBe(91);
});
