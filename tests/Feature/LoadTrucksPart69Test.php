<?php

use App\Filament\Scan\Pages\ScanApp;
use App\Models\Deliverylog;
use App\Models\Logistichub;
use App\Models\Tripinvoice;
use App\Models\User;
use App\Support\Hubs\HubAreas;
use App\Support\Warehouses\Routes;
use Database\Seeders\DemoSeeder;
use Filament\Facades\Filament;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Livewire\Livewire;

uses(RefreshDatabase::class);

beforeEach(function () {
    $this->seed(DemoSeeder::class);
    Routes::forget();
    Filament::setCurrentPanel(Filament::getPanel('scan'));
    $this->user = User::where('email', 'warehouse@example.com')->firstOrFail();
    $this->actingAs($this->user);
    Deliverylog::query()->update(['is_active' => false]);
    $truck = \App\Models\Truck::where('logistichub_id', $this->user->logistichub_id)->orderBy('id')->firstOrFail();
    $this->route = Routes::save($this->user->warehouse_id, null, ['name' => 'MM-South', 'color' => '#2fb36b', 'days' => [], 'truck_id' => $truck->id], $this->user);
    $this->other = tap(Logistichub::findOrFail($this->user->logistichub_id)->replicate()->fill(['hub_name' => 'Baguio Hub'])->forceFill(['is_company' => true, 'is_active' => true]))->save();
    $mk = fn (array $more) => Deliverylog::create(array_merge(['trip_day' => 1, 'eta' => today()->addDay(), 'departure_date' => today(), 'logistichub_id' => $this->user->logistichub_id,
        'assigned_to' => $this->user->logistichub_id, 'user_id' => $this->user->id, 'made_by' => 'manual', 'truck_id' => $truck->id, 'is_active' => true], $more));
    $this->direct = $mk(['route_id' => $this->route->id]);
    $this->toHub = $mk(['assigned_to' => $this->other->id, 'departure_date' => today()->addDays(2)]);
    $this->empty = $mk(['departure_date' => today()]);
    foreach ([$this->direct, $this->direct, $this->toHub] as $t) {
        Tripinvoice::create(['invoice' => 'LT'.uniqid(), 'invoice_id' => \App\Models\Invoice::inRandomOrder()->value('id'), 'deliverylog_id' => $t->id, 'logistichub_id' => $this->user->logistichub_id, 'is_loaded' => false]);
    }
});

it('gives each Load truck trip its plate, route or hub, colour, group and day', function () {
    $rows = (new \App\Filament\Warehouse\Pages\Hubloaded)->appChoices()->keyBy('id');

    expect($rows[$this->direct->id])->toMatchArray(['group' => 'direct', 'label' => 'MM-South', 'color' => '#2fb36b', 'when' => 'Leaves today', 'late' => false])
        ->and($rows[$this->direct->id]['plate'])->not->toBe('No truck')
        ->and($rows[$this->toHub->id])->toMatchArray(['group' => 'hub', 'label' => 'Baguio Hub', 'color' => HubAreas::color($this->other->id)])
        ->and($rows[$this->toHub->id]['when'])->toStartWith('Leaves ');
});

it('shows Choose the truck with Direct and To hubs groups, and folds trips with no boxes', function () {
    Livewire::test(ScanApp::class)->call('open', 'load')
        ->assertSee('Choose the truck')->assertSee('Direct · routes')->assertSee('⇢ To hubs')
        ->assertSee('MM-South')->assertSee('Baguio Hub')
        ->assertSee('1 trip with no boxes yet');
});

it('shows one group, Your delivery trips, at a partner hub', function () {
    $co = User::where('email', 'company@example.com')->firstOrFail();
    $this->actingAs($co);
    Livewire::test(ScanApp::class)->call('open', 'hub_load')
        ->assertSee('Choose the truck')->assertDontSee('⇢ To hubs')->assertDontSee('Direct · routes');
});
