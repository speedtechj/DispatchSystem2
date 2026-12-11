<?php

use App\Filament\Pages\Routeinvoice;
use App\Filament\Shared\Inventory\WhyOnFloorWidget;
use App\Models\AppSetting;
use App\Models\Deliverylog;
use App\Models\Invoice;
use App\Models\Tripinvoice;
use App\Models\User;
use App\Models\Warehouse;
use App\Models\Whdeliverylog;
use App\Models\Whtripinvoice;
use App\Services\TripAssignment;
use App\Support\Trips\ScanTrips;
use App\Support\Trips\StaleTrips;
use Database\Seeders\DemoSeeder;
use Filament\Facades\Filament;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Illuminate\Support\Facades\Storage;
use Livewire\Livewire;

uses(RefreshDatabase::class);

beforeEach(function () {
    $this->seed(DemoSeeder::class);
    Storage::fake('local');
    $this->admin = User::where('email', 'admin@example.com')->firstOrFail();
    $hub = (int) $this->admin->logistichub_id;
    $this->trip = fn (bool $open, string $no) => Deliverylog::create([
        'truck_id' => null, 'trip_day' => 1, 'logistichub_id' => $hub, 'eta' => now(), 'departure_date' => now(),
        'assigned_to' => $hub, 'user_id' => $this->admin->id, 'is_active' => $open, 'trip_number' => $no,
    ]);
    $this->free = Invoice::query()->whereDoesntHave('tripInvoices')->orderBy('id')->take(6)->get()->values();
    $this->on = function (Deliverylog $t, Invoice $i, array $row = [], array $inv = []) {
        $r = Tripinvoice::create(['deliverylog_id' => $t->id, 'logistichub_id' => $t->assigned_to, 'invoice' => $i->invoice, 'invoice_id' => $i->id] + $row);
        Invoice::whereKey($i->id)->update(['is_assigned' => false] + $inv);

        return $r;
    };
});

it('groups the boxes left on old trips: A, A2, B, C to fix, D for the office', function () {
    [$a, $a2, $b, $c, $d] = $this->free->all();
    $old = ($this->trip)(false, 'OLD1');
    $open = ($this->trip)(true, 'OPEN1');
    ($this->on)($old, $a);                                                     // closed, never loaded
    ($this->on)($old, $a2, ['is_loaded' => true], ['is_returned' => true]);    // returned, still on the old trip
    ($this->on)($open, $b);                                                    // open trip, wrong flag
    ($this->on)($old, $c, ['is_loaded' => true, 'is_delivered' => true]);      // delivered, wrong flag
    ($this->on)($old, $d, ['is_loaded' => true]);                              // loaded, not delivered, not returned

    $r = StaleTrips::check();
    expect($r['groups']['a']['n'])->toBe(1)->and($r['groups']['a2']['n'])->toBe(1)
        ->and($r['groups']['b']['n'])->toBe(1)->and($r['groups']['c']['n'])->toBe(1)->and($r['groups']['d']['n'])->toBe(1)
        ->and($r['fix'])->toBe(4)->and($r['groups']['a']['items'][0])->toContain($a->invoice)->toContain('OLD1');

    $done = StaleTrips::fix($this->admin);
    expect($done['total'])->toBe(4)->and(Storage::disk('local')->exists($done['file']))->toBeTrue()
        ->and(Tripinvoice::where('invoice_id', $a->id)->exists())->toBeFalse()
        ->and(Tripinvoice::where('invoice_id', $a2->id)->exists())->toBeFalse()
        ->and(Invoice::find($a2->id)->is_returned)->toBeTrue()
        ->and(Invoice::find($b->id)->is_assigned)->toBeTrue()
        ->and(Invoice::find($c->id)->is_assigned)->toBeTrue()
        ->and(Tripinvoice::where('invoice_id', $d->id)->exists())->toBeTrue();
    expect(StaleTrips::check()['fix'])->toBe(0);
});

it('moves a left-behind box on Add, hides boxes on open trips, and asks to check a loaded one', function () {
    Filament::setCurrentPanel(Filament::getPanel('admin'));
    $this->actingAs($this->admin->assignRole('super_admin'));
    [$a, $b, $d] = $this->free->all();
    Invoice::whereIn('id', [$a->id, $b->id, $d->id])->update(['is_verified' => true]);
    $old = ($this->trip)(false, 'OLD2');
    $open = ($this->trip)(true, 'OPEN2');
    $new = ($this->trip)(true, 'NEW2');
    ($this->on)($old, $a);
    ($this->on)($open, $b);
    ($this->on)($old, $d, ['is_loaded' => true]);

    Livewire::withQueryParams(['ownerRecord' => $new->id])->test(Routeinvoice::class)
        ->assertCanSeeTableRecords([$a, $d])->assertCanNotSeeTableRecords([$b])
        ->assertSee('Was on trip OLD2 · closed, not loaded');

    $n = app(TripAssignment::class)->addToDeliveryTrip($new, [$a->fresh(), $d->fresh()]);
    expect($n)->toBe(1)
        ->and(Tripinvoice::where('invoice_id', $a->id)->value('deliverylog_id'))->toBe($new->id)
        ->and(TripAssignment::$lastReport['moved'])->toBe([$a->invoice => 'OLD2'])
        ->and(TripAssignment::$lastReport['check'])->toBe([$d->invoice => 'OLD2']);
});

it('lists a loaded box of a closed trip in Why on floor, and It is here takes it off the trip', function () {
    Filament::setCurrentPanel(Filament::getPanel('admin'));
    $this->actingAs($this->admin);
    $d = $this->free[0];
    ($this->on)(($this->trip)(false, 'OLD3'), $d, ['is_loaded' => true]);

    Livewire::test(WhyOnFloorWidget::class)->assertSee('Loaded on a closed trip · 1')->assertSee($d->invoice)
        ->call('fixLoaded', $d->id, 'here')->assertSet('done.'.$d->id, 'Here · off trip OLD3');
    expect(Tripinvoice::where('invoice_id', $d->id)->exists())->toBeFalse()->and(StaleTrips::officeCount(null))->toBe(0);
});

it('shows only new-system trips in the scan stations when the date is set', function () {
    Filament::setCurrentPanel(Filament::getPanel('admin'));
    $this->actingAs($this->admin);
    $old = ($this->trip)(true, 'OLD4');
    $old->forceFill(['created_at' => now()->subDays(20)])->saveQuietly();
    $new = ($this->trip)(true, 'NEW4');
    foreach ([$old, $new] as $t) {
        $t->forceFill(['truck_id' => \App\Models\Truck::query()->value('id')])->saveQuietly();
    }
    $names = fn () => Livewire::test(\App\Filament\Pages\Scanload::class)->instance()->appChoices()->pluck('name');
    expect($names())->toContain('Trip OLD4')->toContain('Trip NEW4');

    ScanTrips::save(now()->subDays(5)->toDateString(), ['delivery', 'transfer', 'return']);
    expect($names())->not->toContain('Trip OLD4')->toContain('Trip NEW4')
        ->and(ScanTrips::hidden()['total'])->toBeGreaterThan(0);

    ScanTrips::save(now()->subDays(5)->toDateString(), ['transfer']);
    expect($names())->toContain('Trip OLD4');
});

it('lists only transfer trips with boxes to unload, and closes a transfer trip once every box is unloaded', function () {
    $user = User::where('email', 'warehouse@example.com')->firstOrFail();
    Filament::setCurrentPanel(Filament::getPanel('warehouse'));
    $this->actingAs($user);
    $from = Warehouse::where('id', '!=', $user->warehouse_id)->first() ?? tap(Warehouse::firstOrFail()->replicate()->fill(['name' => 'Cavite']))->save();
    $truck = \App\Models\Truck::query()->value('id');
    $mk = fn () => Whdeliverylog::create(['truck_id' => $truck, 'warehouse_id' => $user->warehouse_id, 'user_whid' => $from->id,
        'departure_date' => today(), 'delivery_date' => today(), 'is_active' => true, 'user_id' => $user->id]);
    $done = $mk();
    $live = $mk();
    $box = fn ($t, $i, $un) => Whtripinvoice::create(['whdeliverylog_id' => $t->id, 'user_id' => $user->id, 'truck_id' => $truck,
        'warehouse_id' => $user->warehouse_id, 'invoice_id' => $i->id, 'is_loaded' => true, 'is_unloaded' => $un]);
    $box($done, $this->free[0], true);
    $row = $box($live, $this->free[1], false);

    $ids = Livewire::test(\App\Filament\Warehouse\Pages\Whunloaded::class)->instance()->appChoices()->pluck('id');
    expect($ids)->toContain($live->id)->not->toContain($done->id);

    $row->update(['is_unloaded' => true]);
    expect($live->fresh()->is_active)->toBeFalse();
});

it('has the Clean old trips button in the Dev panel and the Scan app settings page', function () {
    $this->artisan('dev:grant', ['email' => 'dev@example.com', '--new' => true])->assertSuccessful();
    $dev = User::where('email', 'dev@example.com')->firstOrFail();
    Filament::setCurrentPanel(Filament::getPanel('dev'));
    $this->actingAs($dev);
    ($this->on)(($this->trip)(false, 'OLD5'), $this->free[0]);

    Livewire::test(\App\Filament\Dev\Pages\Maintenance::class)
        ->assertSee('Clean old trips')->assertSee('Check old trips')
        ->call('checkStale')->assertSee('Found 1 to fix')
        ->call('fixStale')->assertSee('✓ 1 fixed');
    expect(Tripinvoice::where('invoice_id', $this->free[0]->id)->exists())->toBeFalse();

    Filament::setCurrentPanel(Filament::getPanel('admin'));
    $this->actingAs(User::where('email', 'admin@example.com')->firstOrFail()->assignRole('super_admin'));
    Livewire::test(\App\Filament\Pages\ScanAppSettings::class)->assertSee('Show trips made on or after')
        ->set('from', '2026-12-10')->call('save');
    expect(AppSetting::get(ScanTrips::KEY))->toBe('2026-12-10');
});
