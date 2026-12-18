<?php

use App\Filament\Scan\Pages\ScanApp;
use App\Filament\Scan\Pages\SortTrips;
use App\Filament\Warehouse\Pages\PlanTrips;
use App\Filament\Warehouse\Pages\SortLive;
use App\Models\Deliverylog;
use App\Models\Invoice;
use App\Models\Tripinvoice;
use App\Models\Truck;
use App\Models\User;
use App\Models\Warehouse;
use App\Models\Warehouses\SortScan;
use App\Models\Warehouses\WarehouseRoute;
use App\Services\TripAssignment;
use App\Support\Warehouses\RoutePlan;
use App\Support\Warehouses\Routes;
use App\Support\Warehouses\SortAi;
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
    Filament::setCurrentPanel(Filament::getPanel('warehouse'));
    Invoice::query()->update(['is_assigned' => true]);
    Truck::query()->update(['is_assigned' => false, 'is_active' => true]);
    DB::table('hub_areas')->delete();
    $trucks = Truck::where('logistichub_id', $this->user->logistichub_id)->orderBy('id')->get();
    $this->t1 = $trucks[0];
    $this->t2 = $trucks[1] ?? $trucks[0];
    $base = Invoice::firstOrFail();
    $n = 0;
    $this->box = function (string $prov, string $city, ?string $no = null, array $more = []) use ($base, &$n) {
        $n++;
        $i = $base->replicate();
        $i->forceFill(array_merge(['invoice' => $no ?? 'S'.str_pad((string) $n, 5, '0', STR_PAD_LEFT), 'receiver_province' => $prov, 'receiver_city' => $city, 'is_verified' => true,
            'is_assigned' => false, 'wh_is_assigned' => false, 'is_delivered' => false, 'warehouse_id' => $this->wh->id, 'boxtype' => 'Regular',
            'receiver_name' => 'Customer '.$n, 'receiver_mobile_no' => '0917'.str_pad((string) $n, 7, '0', STR_PAD_LEFT), 'set_key' => null], $more))->save();

        return $i->fresh();
    };
    $this->south = Routes::save($this->wh->id, null, ['name' => 'MM-South', 'color' => '#2fb36b', 'days' => [], 'truck_id' => $this->t1->id], $this->user);
    $this->cav = Routes::save($this->wh->id, null, ['name' => 'Cavite', 'color' => '#f59e0b', 'days' => [], 'truck_id' => $this->t2->id], $this->user);
    $off = collect(Routes::DAYS)->keys()->reject(fn ($d) => $d === strtolower(today()->format('D')))->values()->all();
    $this->bat = Routes::save($this->wh->id, null, ['name' => 'Batangas', 'color' => '#0ea5a4', 'days' => array_slice($off, 0, 2), 'truck_id' => null], $this->user);
    Routes::setPlace($this->wh->id, $this->south->id, 'Metro Manila', 'Parañaque', true, $this->user);
    Routes::setPlace($this->wh->id, $this->south->id, 'Metro Manila', 'Pasay', true, $this->user);
    Routes::setPlace($this->wh->id, $this->cav->id, 'Cavite', null, true, $this->user);
    Routes::setPlace($this->wh->id, $this->bat->id, 'Batangas', 'Lipa', true, $this->user);
    Routes::forget();
});

it('plans Direct by route on Plan trips: one trip per route, off-day routes switched off with a suggestion, and creates trips with their route', function () {
    foreach (range(1, 3) as $i) {
        ($this->box)('Metro Manila', 'Parañaque');
    }
    ($this->box)('Metro Manila', 'Pasay');
    ($this->box)('Cavite', 'Bacoor');
    ($this->box)('Cavite', 'Imus');
    ($this->box)('Batangas', 'Lipa');
    ($this->box)('Laguna', 'Calamba'); // no route

    $page = Livewire::test(PlanTrips::class)->assertSee('By route')->assertSet('planMode', 'route')
        ->assertSee('MM-South')->assertSee('Cavite')->assertSee('Not a day of this route')->assertSee('No route · 1 box');
    $trips = collect($page->get('routeTrips'));
    $south = $trips->firstWhere('route', $this->south->id);
    $bat = $trips->firstWhere('route', $this->bat->id);
    expect($south['boxes'])->toBe(4)->and($south['on'])->toBeTrue()->and($south['truck_id'])->toBe($this->t1->id)
        ->and($bat['on'])->toBeFalse()->and($bat['mergeInto'])->not->toBeNull();

    $page->call('mergeRouteTrip', $trips->search(fn ($t) => $t['route'] === $this->bat->id));
    expect(collect($page->get('routeTrips'))->pluck('name')->join('|'))->toContain(' + Batangas');

    $page->call('createRouteAll')->assertHasNoErrors();
    $made = Deliverylog::whereNotNull('route_id')->get();
    expect($made)->toHaveCount(2)->and($made->pluck('route_id')->sort()->values()->all())->toBe([$this->south->id, $this->cav->id])
        ->and(Tripinvoice::where('deliverylog_id', $made->firstWhere('route_id', $this->south->id)->id)->count())->toBe(5) // 4 + Lipa (Batangas put on MM-South)
        ->and(Invoice::where('receiver_city', 'Lipa')->value('is_assigned'))->toBeTruthy()
        ->and(Invoice::where('receiver_city', 'Calamba')->value('is_assigned'))->toBeFalsy();

    $page->call('setPlanMode', 'ai')->assertSet('planMode', 'ai');
    expect(RoutePlan::byRoute($this->wh->id))->toBeFalse();
});

it('splits a route that is bigger than its truck', function () {
    $this->t1->forceFill(['capacity' => 2, 'reserve_pct' => 0])->save();
    ($this->box)('Metro Manila', 'Parañaque');
    ($this->box)('Metro Manila', 'Parañaque');
    ($this->box)('Metro Manila', 'Pasay');
    $page = Livewire::test(PlanTrips::class);
    $south = collect($page->get('routeTrips'))->where('route', $this->south->id)->values();
    expect($south)->toHaveCount(2)->and($south[0]['name'])->toBe('MM-South · 1/2')->and($south[0]['split'])->toBeTrue();
});

function routeTrip(object $t, int $routeId, ?int $truckId): Deliverylog
{
    return Deliverylog::create(['trip_day' => 1, 'eta' => today()->addDay(), 'departure_date' => today(), 'logistichub_id' => $t->user->logistichub_id,
        'assigned_to' => $t->user->logistichub_id, 'user_id' => $t->user->id, 'made_by' => 'manual', 'route_id' => $routeId, 'truck_id' => $truckId]);
}

it('sorts a scanned box onto the trip of its route, and refuses the rest', function () {
    $a = routeTrip($this, $this->south->id, $this->t1->id);
    $b = routeTrip($this, $this->cav->id, $this->t2->id);
    $ids = Sorter::select($this->user, [$a->id, $b->id]);
    $p = ($this->box)('NCR', 'Paranaque City', 'SRT001');
    ($this->box)('Cavite', 'Bacoor', 'SRT002');
    ($this->box)('Batangas', 'Lipa', 'SRT003');
    ($this->box)('Laguna', 'Calamba', 'SRT004');
    $other = routeTrip($this, $this->south->id, null);
    $on = ($this->box)('Metro Manila', 'Pasay', 'SRT005');
    app(TripAssignment::class)->addToDeliveryTrip($other, [$on]);

    $r = Sorter::scan($this->user, $ids, 'srt001');
    expect($r['kind'])->toBe('ok')->and($r['big'])->toBe('➜ MM-South')->and($r['trip'])->toBe($a->id)
        ->and(Tripinvoice::where('deliverylog_id', $a->id)->where('invoice_id', $p->id)->exists())->toBeTrue();
    expect(Sorter::scan($this->user, $ids, 'SRT002')['big'])->toBe('➜ Cavite')
        ->and(Sorter::scan($this->user, $ids, 'SRT001')['kind'])->toBe('dup')
        ->and(Sorter::scan($this->user, $ids, 'SRT003'))->toMatchArray(['kind' => 'wrong_route', 'big' => 'Not for these trips', 'btn' => 'OK, I\'ll put it back'])
        ->and(Sorter::scan($this->user, $ids, 'SRT004')['kind'])->toBe('no_route')
        ->and(Sorter::scan($this->user, $ids, 'SRT005')['kind'])->toBe('other_trip')
        ->and(Sorter::scan($this->user, $ids, 'NOPE1')['kind'])->toBe('unknown');

    // Part 113 (board 145): the truck is full: added anyway, with a warning
    $this->t1->forceFill(['capacity' => 1, 'reserve_pct' => 0])->save();
    ($this->box)('Metro Manila', 'Pasay', 'SRT006');
    $full = Sorter::scan($this->user, $ids, 'SRT006');
    expect($full['kind'])->toBe('ok')->and($full['over'])->not->toBeNull()->and($full['over']['cap'])->toBe(1)
        ->and(Invoice::where('invoice', 'SRT006')->value('is_assigned'))->toBeTruthy();
    expect(Sorter::undo($this->user))->toBe('SRT006');

    // undo takes the last box back off its trip
    expect(Sorter::undo($this->user))->toBe('SRT002')
        ->and(Invoice::where('invoice', 'SRT002')->value('is_assigned'))->toBeFalsy()
        ->and(SortScan::where('result', 'ok')->whereNotNull('undone_at')->count())->toBe(2);
});

it('tells the picker about a combo that is not whole, and gives the load order', function () {
    $a = routeTrip($this, $this->south->id, $this->t1->id);
    $ids = Sorter::select($this->user, [$a->id]);
    $same = ['receiver_name' => 'Ana Cruz', 'receiver_mobile_no' => '09170000001'];
    ($this->box)('Metro Manila', 'Parañaque', 'CMB001', $same);
    ($this->box)('Metro Manila', 'Parañaque', 'CMB002', $same);
    ($this->box)('Metro Manila', 'Pasay', 'CMB003');
    $r = Sorter::scan($this->user, $ids, 'CMB001');
    expect($r['combo'])->toContain('1 of 2 boxes')->and($r['combo'])->toContain('Find 1 more');
    expect(Sorter::scan($this->user, $ids, 'CMB002')['combo'])->toContain('all 2 on this truck');
    Sorter::scan($this->user, $ids, 'CMB003');
    $order = Sorter::loadOrder($a);
    expect(collect($order)->pluck('city')->all())->toBe(['Parañaque', 'Pasay'])
        ->and($order[0]['load'])->toBe(2)->and($order[1]['load'])->toBe(1);
});

it('runs Sort to trips in the Scan app: pick the trips, scan, NOT ALLOWED blocks until OK, done shows the load order', function () {
    Filament::setCurrentPanel(Filament::getPanel('scan'));
    $a = routeTrip($this, $this->south->id, $this->t1->id);
    $b = routeTrip($this, $this->cav->id, $this->t2->id);
    ($this->box)('Metro Manila', 'Pasay', 'APP001');
    ($this->box)('Batangas', 'Lipa', 'APP002');
    ($this->box)('Cavite', 'Imus', 'APP003');

    Livewire::test(ScanApp::class)->call('loadHome')->assertSee('Sort to trips')->assertSee('Direct, hub or warehouse trips'); // Part 68
    $page = Livewire::test(SortTrips::class)->assertSee('Which trips are you filling?')->assertSee('MM-South')->assertDontSee('Dock 1')
        ->set('tick', [])->call('toggle', $b->id)->call('toggle', $a->id)->call('start')->assertSet('screen', 'scan')->assertSet('picked', [$b->id, $a->id])
        ->call('sortScan', 'APP001')->assertSee('Take it to')->assertSee('MM-South')->assertDontSee('DOCK')->assertDispatched('ds-sort-result', kind: 'ok')
        ->call('sortScan', 'APP002')->assertSee('NOT ALLOWED')->assertSee('Not for these trips')->assertDispatched('ds-scanner', paused: true)
        ->call('sortScan', 'APP003'); // blocked until OK
    expect(Invoice::where('invoice', 'APP003')->value('is_assigned'))->toBeFalsy();
    $page->call('ok')->call('sortScan', 'APP003')->assertSee('Take it to')->assertSee('Cavite');
    $page->call('done')->assertSee('Load the trucks in this order')->assertSee('Load Pasay');
    expect(Sorter::selection($this->user))->toBe([$b->id, $a->id]);
});

it('shows the office the live view, suggests a route for a no-route box, and writes the end-of-sort note', function () {
    $a = routeTrip($this, $this->cav->id, $this->t2->id);
    $ids = Sorter::select($this->user, [$a->id]);
    ($this->box)('Cavite', 'Silang', 'LIV001');
    Routes::setPlace($this->wh->id, $this->cav->id, 'Cavite', null, false, $this->user); // Cavite has only its cities now
    Routes::setPlace($this->wh->id, $this->cav->id, 'Cavite', 'Bacoor', true, $this->user);
    Routes::forget();
    expect(Sorter::scan($this->user, $ids, 'LIV001')['kind'])->toBe('no_route');
    $s = SortAi::routeFor($this->wh->id, 'Cavite', 'Silang');
    expect($s['route'])->toBe($this->cav->id)->and($s['ai'])->toBeFalse();
    expect(SortAi::routeFixes($this->wh->id, $this->user->logistichub_id)[0]['city'])->toBe('Silang');

    Livewire::test(SortLive::class)->assertSee('Sort to trips')->assertSee('Trips filling up')->assertSee('Not allowed today')->assertSee('LIV001')
        ->assertSee('Add Silang to Cavite')->call('addPlace', 'Cavite', 'Silang', $this->cav->id)
        ->call('writeNote')->assertSee('1 not allowed (1 no route)');
    Routes::forget();
    expect(Routes::routeIdFor($this->wh->id, 'Cavite', 'Silang'))->toBe($this->cav->id);

    $sug = SortAi::tripsToOpen($this->user, [Sorter::info($a)], ['x' => 0] + [$this->south->id => 3, $this->cav->id => 2]);
    expect(collect($sug['missing'])->pluck('name')->all())->toContain('MM-South')->and(collect($sug['open'])->pluck('name')->all())->toContain('Cavite');
});

it('keeps Sort to trips and By route out of other panels and warehouses without routes', function () {
    WarehouseRoute::query()->update(['is_active' => false]);
    Routes::forget();
    // Part 68: Sort also shows for trips to a hub or another warehouse; none open here
    Deliverylog::query()->update(['is_active' => false]);
    \App\Models\Whdeliverylog::query()->update(['is_active' => false]);
    expect(Sorter::allowed($this->user))->toBeFalse();
    Livewire::test(PlanTrips::class)->assertDontSee('By route');
});

it('puts Sort to trips as a wide card on top of Daily work so the rest pair up in 2 columns', function () {
    Filament::setCurrentPanel(Filament::getPanel('scan'));
    routeTrip($this, $this->south->id, $this->t1->id);

    $html = Livewire::test(ScanApp::class)->call('loadHome')->html();
    $daily = \Illuminate\Support\Str::between($html, 'Daily work', 'ds-sa__label');
    expect(substr_count($daily, 'is-wide'))->toBeGreaterThanOrEqual(1)
        ->and(strpos($daily, 'Sort to trips'))->toBeLessThan(strpos($daily, 'Unload container') ?: PHP_INT_MAX)
        ->and(preg_match('/ds-sh__tile is-wide[^>]*>\s*<span class="ds-sh__chip">.*?<strong>Sort to trips/s', $daily))->toBe(1);
});

it('shows only trips of the user own warehouse routes when two warehouses share one hub (Part 58d)', function () {
    $tarlac = $this->wh->replicate();
    $tarlac->forceFill(['name' => 'Tarlac'])->save();
    $tarlacUser = $this->user->replicate();
    $tarlacUser->forceFill(['email' => 'tarlac@example.com', 'warehouse_id' => $tarlac->id])->save();
    $tc = Routes::save($tarlac->id, null, ['name' => 'Tarlac City', 'color' => '#7c3aed', 'days' => [], 'truck_id' => null], $tarlacUser);
    Routes::forget();

    $cavTrip = routeTrip($this, $this->south->id, $this->t1->id);
    $tarTrip = routeTrip($this, $tc->id, $this->t2->id);

    expect(Sorter::openTrips($this->user)->pluck('id')->all())->toBe([$cavTrip->id])
        ->and(Sorter::openTrips($tarlacUser)->pluck('id')->all())->toBe([$tarTrip->id])
        ->and(Sorter::select($this->user, [$cavTrip->id, $tarTrip->id]))->toBe([$cavTrip->id]);
});

it('Part 63: a customer set shows its dots, says set complete by voice, and Done lists the sets not complete (Part 62 voice)', function () {
    $trip = routeTrip($this, $this->south->id, $this->t1->id);
    $a = ($this->box)('Metro Manila', 'Parañaque', 'SET-1', ['receiver_mobile_no' => '09170009999', 'receiver_name' => 'Juan Cruz']);
    $b = ($this->box)('Metro Manila', 'Parañaque', 'SET-2', ['receiver_mobile_no' => '09170009999', 'receiver_name' => 'Juan Cruz']);
    $c = ($this->box)('Metro Manila', 'Parañaque', 'SET-3', ['receiver_mobile_no' => '09170009999', 'receiver_name' => 'Juan Cruz', 'is_verified' => false]);
    Filament::setCurrentPanel(Filament::getPanel('scan'));

    $page = Livewire::test(SortTrips::class)->set('tick', [$trip->id])->call('start')->call('sortScan', 'SET-1');
    expect($page->get('res.set.total'))->toBe(3)->and($page->get('res.set.left'))->toBe(2)
        ->and(collect($page->get('res.set.dots'))->pluck('state')->all())->toBe(['now', 'wait', 'wait'])
        ->and($page->get('res.set.where'))->toContain('not unloaded yet');
    $page->assertSee('Box 1 of 3 · Juan Cruz')->assertDispatched('ds-voice', text: 'M M South, 2 more in the set');

    $page->call('sortScan', 'SET-2')->assertDispatched('ds-voice', text: 'M M South, 1 more in the set');
    $page->call('done')->assertSee('1 set not complete')->assertSee('Missing SET-3 · not unloaded yet')
        ->assertDispatched('ds-voice', text: '1 set not complete');

    $c->forceFill(['is_verified' => true])->save();
    $page->call('back')->call('start')->call('sortScan', 'SET-3');
    expect($page->get('res.set.left'))->toBe(0);
    $page->assertSee('Set complete · 3 of 3')->assertDispatched('ds-voice', text: 'M M South, set complete');
    expect(Sorter::incompleteSets([$trip->id]))->toBeEmpty();

    // not allowed: by voice too
    ($this->box)('Laguna', 'Calamba', 'NOROUTE-1');
    $page->call('ok')->call('sortScan', 'NOROUTE-1')->assertDispatched('ds-voice', text: 'Not allowed. Put it back.');
});

it('Part 62: Voice settings per warehouse and hub, spelled codes, section words, and the Scan app says the section', function () {
    expect(\App\Support\Voice\Voice::spell('CB'))->toBe('C B')->and(\App\Support\Voice\Voice::spell('DVO1'))->toBe('D V O 1')
        ->and(\App\Support\Voice\Voice::spell('MM-South'))->toBe('M M South')->and(\App\Support\Voice\Voice::short('All area of Cebu'))->toBe('Cebu')
        ->and(\App\Support\Voice\Voice::short('Iloilo area'))->toBe('Iloilo');

    Filament::setCurrentPanel(Filament::getPanel('warehouse'));
    $this->get(\App\Filament\Warehouse\Pages\Voice::getUrl())->assertOk()->assertSee('Scans that speak')->assertSee('C B, Cebu');
    Livewire::test(\App\Filament\Warehouse\Pages\Voice::class)->set('s.lang', 'tl')->set('s.steps.pick', false)->call('save');
    $v = \App\Support\Voice\Voice::forUser($this->user);
    expect($v['lang'])->toBe('tl')->and($v['steps']['pick'])->toBeFalse()
        ->and(\App\Support\Voice\Voice::phrase($this->user, 'pick', 'success'))->toBeNull()
        ->and(\App\Support\Voice\Voice::phrase($this->user, 'unload', 'success', ['section' => ['code' => 'CB', 'name' => 'All area of Cebu', 'kind' => 'area']]))->toBe('Sa C B, Cebu')
        ->and(\App\Support\Voice\Voice::phrase($this->user, 'unload', 'warning', ['message' => 'CV1 was already verified by Mark']))->toBe('Na-scan na')
        ->and(\App\Support\Voice\Voice::config($this->user)['lang'])->toBe('fil-PH');

    // the hub (Company) and the Admin default are separate
    $hubUser = User::where('email', 'warehouse@example.com')->firstOrFail()->replicate()->fill(['email' => 'p62-hub@example.com']);
    $hubUser->warehouse_id = null;
    $hubUser->save();
    expect(\App\Support\Voice\Voice::forUser($hubUser)['lang'])->toBe('en')
        ->and(\App\Support\Voice\Voice::driver($hubUser, 'delivered', ['left' => 2]))->toBe('Delivered, 2 left here')
        ->and(\App\Support\Voice\Voice::driver($hubUser, 'delivered', ['left' => 0]))->toBe('Delivered, stop done');
    $this->actingAs(User::where('email', 'admin@example.com')->firstOrFail());
    Filament::setCurrentPanel(Filament::getPanel('admin'));
    Livewire::test(\App\Filament\Pages\Voice::class)->set('s.on', false)->call('save');
    expect(\App\Support\Voice\Voice::forUser($hubUser)['on'])->toBeFalse()
        ->and(\App\Support\Voice\Voice::forUser($this->user)['on'])->toBeTrue(); // Cavite saved its own

    // the Scan app says the section after an unload scan
    $this->actingAs($this->user);
    \App\Models\Boxes\WhSection::create(['warehouse_id' => $this->wh->id, 'code' => 'CB', 'name' => 'All area of Cebu', 'kind' => 'area', 'provinces' => ['Cebu'], 'color' => '#1d6fb8']);
    \App\Support\Boxes\Sections::forget();
    $cont = \App\Models\Container::where('warehouse_id', $this->wh->id)->firstOrFail()->replicate()->fill(['container_no' => 'V62', 'is_unloaded' => false, 'is_active' => true]);
    $cont->save();
    ($this->box)('Cebu', 'Mandaue', 'V62-1', ['container_id' => $cont->id, 'is_verified' => false, 'is_assigned' => false]);
    Filament::setCurrentPanel(Filament::getPanel('scan'));
    Livewire::test(ScanApp::class)->call('open', 'unload')->call('pick', $cont->id)->call('scan', 'V62-1')
        ->assertSet('status', 'success')->assertDispatched('ds-voice', text: 'Sa C B, Cebu');
});

/** Part 105 (board 140): Good / Damaged + Take photo after a box is sorted, as on Load truck. */
it('asks how the sorted box looks, needs a photo for Damaged, and takes it in the back', function () {
    Filament::setCurrentPanel(Filament::getPanel('scan'));
    $a = routeTrip($this, $this->south->id, $this->t1->id);
    $box = ($this->box)('Metro Manila', 'Pasay', 'PH0001');
    ($this->box)('Metro Manila', 'Pasay', 'PH0002');

    $page = Livewire::test(SortTrips::class)->set('tick', [$a->id])->call('start')
        ->call('sortScan', 'PH0001')->assertSee('Take it to')->assertSee('How does the box look?', false)->assertSee('Take photo')
        ->call('setCondition', 'damaged')->assertSet('needPhoto', $box->id)->assertSee('Take a photo first')->assertDispatched('ds-scanner', paused: true)
        ->call('sortScan', 'PH0002')->assertSet('photoNag', 1);
    expect(Invoice::where('invoice', 'PH0002')->value('is_assigned'))->toBeFalsy();

    // the photo is sent in the back: the controller knows the box was sorted on this trip
    \Illuminate\Support\Facades\Storage::fake('box');
    $ok = session('scan-app.photo-ok')[$box->id] ?? null;
    expect($ok['mode'] ?? null)->toBe('sort')->and($ok['context']['deliverylog_id'] ?? null)->toBe($a->id);
    $this->withSession(['scan-app.photo-ok' => [$box->id => $ok]])->post(route('scan.box-photo'), [
        'photo' => \Illuminate\Http\UploadedFile::fake()->image('box.jpg', 800, 600), 'invoice_id' => $box->id, 'condition' => 'damaged', 'note' => 'corner crushed',
    ])->assertOk();
    $photo = \App\Models\BoxPhoto::where('invoice_id', $box->id)->sole();
    expect($photo->step)->toBe('load')->and($photo->condition)->toBe('damaged')->and($photo->deliverylog_id)->toBe($a->id)->and($photo->note)->toContain('Sort to trips');

    $page->call('sortScan', 'PH0002')->assertSet('needPhoto', null)->assertSee('Take it to');
    expect(Invoice::where('invoice', 'PH0002')->value('is_assigned'))->toBeTruthy();
});
