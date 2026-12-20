<?php

use App\Filament\Pages\Trip;
use App\Models\Deliverylog;
use App\Models\Logistichub;
use App\Models\User;
use Database\Seeders\DemoSeeder;
use Filament\Facades\Filament;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Livewire\Livewire;

uses(RefreshDatabase::class);

/** Part 119e: on a partner hub's trip the office's trip page opens Partner hubs, not the edit page (that gave 404). */
beforeEach(function () {
    $this->seed(DemoSeeder::class);
    $this->admin = User::where('email', 'admin@example.com')->firstOrFail();
    $this->actingAs($this->admin);
    Filament::setCurrentPanel(Filament::getPanel('admin'));
});

it('links own trips to edit and partner trips to Partner hubs', function () {
    $own = Deliverylog::where('logistichub_id', $this->admin->logistichub_id)->firstOrFail();
    $partner = Logistichub::where('is_company', true)->firstOrFail();
    $theirs = Deliverylog::create(['trip_number' => $partner->hub_code.'9119', 'truck_id' => null, 'logistichub_id' => $partner->id, 'assigned_to' => $partner->id,
        'user_id' => $this->admin->id, 'trip_day' => 1, 'eta' => today(), 'departure_date' => today(), 'is_active' => true]);

    Livewire::withQueryParams(['trip' => $own->id])->test(Trip::class)->assertOk()->assertSee('Boxes & edit')->assertDontSee('Open in Partner hubs');
    Livewire::withQueryParams(['trip' => $theirs->id])->test(Trip::class)->assertOk()->assertSee('Open in Partner hubs'); // (the page's help text may still name Boxes & edit when there is no truck)
});
