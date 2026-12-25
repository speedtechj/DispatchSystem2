<?php

use App\Filament\Scan\Pages\SortTrips;
use App\Models\Boxes\WhSection;
use App\Models\Deliverylog;
use App\Models\Invoice;
use App\Models\Logistichub;
use App\Models\Tripinvoice;
use App\Models\Truck;
use App\Models\User;
use App\Models\Warehouse;
use App\Models\Warehouses\SortScan;
use App\Models\Whdeliverylog;
use App\Models\Whtripinvoice;
use App\Support\Hubs\HubAreas;
use App\Support\Warehouses\Routes;
use App\Support\Warehouses\Sorter;
use Database\Seeders\DemoSeeder;
use Filament\Facades\Filament;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Illuminate\Support\Facades\Cache;
use Illuminate\Support\Facades\DB;
use Livewire\Livewire;

uses(RefreshDatabase::class);

beforeEach(function () {
    $this->seed(DemoSeeder::class);
    Routes::forget();
    Cache::flush();
    $this->wh = Warehouse::firstOrFail();
    $this->user = User::where('email', 'warehouse@example.com')->firstOrFail();
    $this->user->forceFill(['warehouse_id' => $this->wh->id])->save();
    $this->actingAs($this->user);
    Filament::setCurrentPanel(Filament::getPanel('scan'));
    Invoice::query()->update(['is_assigned' => true, 'wh_is_assigned' => true]);
    DB::table('hub_areas')->delete();
    $this->truck = Truck::where('logistichub_id', $this->user->logistichub_id)->orderBy('id')->firstOrFail();
    $base = Invoice::firstOrFail();
    $n = 0;
    $this->box = function (string $prov, string $city, array $more = []) use ($base, &$n) {
        $n++;
        $i = $base->replicate();
        $i->forceFill(array_merge(['invoice' => 'K'.str_pad((string) $n, 5, '0', STR_PAD_LEFT), 'receiver_province' => $prov, 'receiver_city' => $city, 'is_verified' => true,
            'is_assigned' => false, 'wh_is_assigned' => false, 'is_delivered' => false, 'warehouse_id' => $this->wh->id, 'boxtype' => 'Regular', 'set_key' => null, 'wh_section_id' => null,
            'receiver_name' => 'Customer '.$n], $more))->save();

        return $i->fresh();
    };
    // Direct: Ilocos North route on Cavite's own truck
    $this->ilocos = Routes::save($this->wh->id, null, ['name' => 'Ilocos North', 'color' => '#2f6fe0', 'days' => [], 'truck_id' => $this->truck->id], $this->user);
    Routes::setPlace($this->wh->id, $this->ilocos->id, 'Ilocos Norte', 'Laoag City', true, $this->user);
    Routes::forget();
    // Hub: Ilocos Hub covers Laoag too, La Union Partner covers La Union
    $mk = fn (string $name) => tap(Logistichub::findOrFail($this->user->logistichub_id)->replicate()->fill(['hub_name' => $name])->forceFill(['is_company' => true, 'is_active' => true]))->save();
    $this->hubIlocos = $mk('Ilocos Hub');
    $this->hubLu = $mk('La Union Partner');
    HubAreas::add($this->hubIlocos->id, 'Ilocos Norte', 'Laoag City', null, $this->user);
    HubAreas::add($this->hubLu->id, 'La Union', null, null, $this->user);
    $trip = fn (int $to, ?int $route = null) => Deliverylog::create(['trip_day' => 1, 'eta' => today()->addDay(), 'departure_date' => today(), 'logistichub_id' => $this->user->logistichub_id,
        'assigned_to' => $to, 'user_id' => $this->user->id, 'made_by' => 'manual', 'route_id' => $route, 'truck_id' => $this->truck->id, 'is_active' => true]);
    Deliverylog::query()->update(['is_active' => false]);
    $this->direct = $trip($this->user->logistichub_id, $this->ilocos->id);
    $this->toIlocos = $trip($this->hubIlocos->id);
    $this->toLu = $trip($this->hubLu->id);
    // Warehouse: Tarlac, through the section that goes there
    Whdeliverylog::query()->update(['is_active' => false]);
    $this->tarlac = Warehouse::create(['name' => 'Tarlac Warehouse', 'address' => 'MacArthur Hwy', 'city' => 'Tarlac City', 'province' => 'Tarlac', 'zip_code' => '2300', 'mobile_number' => '0917', 'email' => 't@example.com', 'user_id' => $this->user->id]);
    $this->secT = WhSection::create(['warehouse_id' => $this->wh->id, 'code' => 'T', 'name' => 'Tarlac', 'kind' => 'area', 'provinces' => ['Tarlac'], 'color' => '#0f9fb5', 'to_warehouse_id' => $this->tarlac->id]);
    $this->toTarlac = Whdeliverylog::create(['truck_id' => $this->truck->id, 'warehouse_id' => $this->tarlac->id, 'user_whid' => $this->wh->id, 'departure_date' => today(), 'delivery_date' => today(), 'is_active' => true, 'user_id' => $this->user->id]);
});

it('lists the open trips of each kind: direct, to a hub, to another warehouse', function () {
    expect(Sorter::openTrips($this->user, 'direct')->pluck('id')->all())->toBe([$this->direct->id])
        ->and(Sorter::openTrips($this->user, 'hub')->pluck('id')->sort()->values()->all())->toBe(collect([$this->toIlocos->id, $this->toLu->id])->sort()->values()->all())
        ->and(Sorter::openTrips($this->user, 'wh')->pluck('id')->all())->toBe([$this->toTarlac->id])
        ->and(Sorter::openCount($this->user))->toBe(4)
        ->and(Sorter::info($this->toLu)['name'])->toBe('La Union Partner')
        ->and(Sorter::info($this->toTarlac)['name'])->toBe('To Tarlac Warehouse');
});

it('puts Laoag on the Cavite truck in Direct, and on Ilocos Hub in Hub', function () {
    $laoag1 = ($this->box)('Ilocos Norte', 'Laoag City');
    $laoag2 = ($this->box)('Ilocos Norte', 'Laoag City');

    $r = Sorter::scan($this->user, [$this->direct->id], $laoag1->invoice, 'direct');
    expect($r['kind'])->toBe('ok')->and($r['rname'])->toBe('Ilocos North')
        ->and(Tripinvoice::where('invoice_id', $laoag1->id)->value('deliverylog_id'))->toBe($this->direct->id);

    $r = Sorter::scan($this->user, [$this->toIlocos->id, $this->toLu->id], $laoag2->invoice, 'hub');
    expect($r['kind'])->toBe('ok')->and($r['big'])->toBe('➜ Ilocos Hub')
        ->and(Tripinvoice::where('invoice_id', $laoag2->id)->value('deliverylog_id'))->toBe($this->toIlocos->id);
});

it('refuses a box of another kind and says where it goes', function () {
    $lu = ($this->box)('La Union', 'San Fernando');
    $tar = ($this->box)('Tarlac', 'Tarlac City', ['wh_section_id' => $this->secT->id]);
    $imus = ($this->box)('Cavite', 'Imus');

    $r = Sorter::scan($this->user, [$this->direct->id], $lu->invoice, 'direct');
    expect($r['kind'])->toBe('wrong_kind')->and($r['big'])->toContain('Hub · La Union Partner');

    $r = Sorter::scan($this->user, [$this->toIlocos->id, $this->toLu->id], $tar->invoice, 'hub');
    expect($r['kind'])->toBe('wrong_kind')->and($r['big'])->toContain('Warehouse · Tarlac Warehouse');

    $r = Sorter::scan($this->user, [$this->toTarlac->id], $imus->invoice, 'wh');
    expect($r['kind'])->toBe('no_route')->and(in_array($r['kind'], Sorter::BAD, true))->toBeTrue();

    $r = Sorter::scan($this->user, [$this->toIlocos->id], $lu->invoice, 'hub'); // its hub trip is not ticked
    expect($r['kind'])->toBe('wrong_route');

    expect(Tripinvoice::whereIn('invoice_id', [$lu->id, $tar->id, $imus->id])->exists())->toBeFalse();
});

it('puts a box whose section goes to Tarlac on the Tarlac warehouse trip, and Undo takes it off', function () {
    $tar = ($this->box)('Tarlac', 'Tarlac City', ['wh_section_id' => $this->secT->id]);

    $r = Sorter::scan($this->user, [$this->toTarlac->id], $tar->invoice, 'wh');
    expect($r['kind'])->toBe('ok')->and($r['big'])->toBe('➜ To Tarlac Warehouse')
        ->and(Whtripinvoice::where('invoice_id', $tar->id)->value('whdeliverylog_id'))->toBe($this->toTarlac->id)
        ->and(SortScan::latest('id')->first()->only(['kind', 'whdeliverylog_id']))->toBe(['kind' => 'wh', 'whdeliverylog_id' => $this->toTarlac->id]);

    expect(Sorter::scan($this->user, [$this->toTarlac->id], $tar->invoice, 'wh')['kind'])->toBe('dup');

    expect(Sorter::undo($this->user))->toBe($tar->invoice)
        ->and(Whtripinvoice::where('invoice_id', $tar->id)->exists())->toBeFalse()
        ->and((bool) $tar->fresh()->wh_is_assigned)->toBeFalse();
});

it('shows Direct / Hub / Warehouse on the Sort page; each shows only its own trips', function () {
    Livewire::test(SortTrips::class)
        ->assertSee('Direct')->assertSee('Hub')->assertSee('Warehouse')
        ->call('setKind', 'hub')->assertSet('kind', 'hub')->assertSee('La Union Partner')->assertDontSee('Ilocos North ·')
        ->call('setKind', 'wh')->assertSee('To Tarlac Warehouse')->assertDontSee('La Union Partner')
        ->assertSet('tick', []) // Part 143: nothing ticked by itself
        ->call('toggle', $this->toTarlac->id)->call('start')->assertSet('screen', 'scan')
        ->call('sortScan', ($this->box)('Tarlac', 'Tarlac City', ['wh_section_id' => $this->secT->id])->invoice)
        ->assertSet('res.kind', 'ok');

    expect(Sorter::lastKind($this->user))->toBe('wh');
});

it('shows Sort to trips without any route when a hub or warehouse trip is open', function () {
    DB::table('warehouse_route_places')->delete();
    DB::table('warehouse_routes')->delete();
    Routes::forget();

    expect(Routes::has($this->wh->id))->toBeFalse()->and(Sorter::allowed($this->user))->toBeTrue();
});

it('stays quick: a Hub scan takes well under a third of a second', function () {
    $codes = collect(range(1, 15))->map(fn () => ($this->box)('La Union', 'San Fernando')->invoice);
    $t = microtime(true);
    foreach ($codes as $c) {
        Sorter::scan($this->user, [$this->toIlocos->id, $this->toLu->id], $c, 'hub');
    }
    $ms = (microtime(true) - $t) / $codes->count() * 1000;

    expect($ms)->toBeLessThan(300);
});

it('Part 124 (board 153): a box sorted onto the transfer trip is loaded too (who, when); Undo takes it off', function () {
    $tar = ($this->box)('Tarlac', 'Tarlac City', ['wh_section_id' => $this->secT->id]);

    $r = Sorter::scan($this->user, [$this->toTarlac->id], $tar->invoice, 'wh');
    $row = Whtripinvoice::where('invoice_id', $tar->id)->first();
    expect($r['kind'])->toBe('ok')->and($r['sub'])->toContain('Sorted and loaded')
        ->and((bool) $row->is_loaded)->toBeTrue()
        ->and((int) $row->loaded_by)->toBe($this->user->id)
        ->and($row->loaded_at)->not->toBeNull();

    expect(Sorter::undo($this->user))->toBe($tar->invoice)
        ->and(Whtripinvoice::where('invoice_id', $tar->id)->exists())->toBeFalse();
});

it('Part 144: a transfer that left, or that the other warehouse receives, is no longer in Sort to trips', function () {
    expect(Sorter::openTrips($this->user, 'wh')->pluck('id'))->toContain($this->toTarlac->id);

    $this->toTarlac->forceFill(['left_at' => now()])->saveQuietly();
    expect(Sorter::openTrips($this->user, 'wh')->pluck('id'))->not->toContain($this->toTarlac->id);

    $this->toTarlac->forceFill(['left_at' => null])->saveQuietly();
    $box = ($this->box)('Tarlac', 'Tarlac City', ['wh_section_id' => $this->secT->id]);
    Whtripinvoice::create(['whdeliverylog_id' => $this->toTarlac->id, 'invoice_id' => $box->id, 'user_id' => $this->user->id,
        'truck_id' => $this->toTarlac->truck_id, 'warehouse_id' => $this->toTarlac->warehouse_id, 'is_loaded' => true, 'is_unloaded' => true]);
    expect(Sorter::openTrips($this->user, 'wh')->pluck('id'))->not->toContain($this->toTarlac->id);
});
