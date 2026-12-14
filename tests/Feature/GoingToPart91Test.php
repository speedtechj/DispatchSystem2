<?php

use App\Filament\Resources\Deliverylogs\Pages\EditDeliverylog;
use App\Models\Boxes\BoxEvent;
use App\Models\Deliverylog;
use App\Models\Logistichub;
use App\Models\Tripinvoice;
use App\Models\User;
use App\Support\Trips\GoingTo;
use Database\Seeders\DemoSeeder;
use Filament\Facades\Filament;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Illuminate\Support\Facades\DB;
use Livewire\Livewire;

uses(RefreshDatabase::class);

beforeEach(function () {
    $this->seed(DemoSeeder::class);
    Filament::setCurrentPanel(Filament::getPanel('admin'));
    $this->actingAs(User::where('email', 'admin@example.com')->firstOrFail());
    $this->trip = Deliverylog::firstOrFail();
    $this->trip->forceFill(['assigned_to' => $this->trip->logistichub_id])->save(); // Direct
    $this->partner = Logistichub::where('id', '!=', $this->trip->logistichub_id)->firstOrFail();
});

it('asks first, needs a reason, then moves all boxes and writes it down', function () {
    $n = Tripinvoice::where('deliverylog_id', $this->trip->id)->count();

    $page = Livewire::test(EditDeliverylog::class, ['record' => $this->trip->getRouteKey()])
        ->fillForm(['assigned_to' => $this->partner->id])
        ->call('save')
        ->assertActionMounted('confirmGoingTo');
    expect((int) $this->trip->fresh()->assigned_to)->toBe((int) $this->trip->logistichub_id); // not saved yet

    $page->setActionData(['why' => ''])->callMountedAction()->assertHasActionErrors(['why' => 'required']);
    $page->setActionData(['why' => 'Tarlac hub will deliver these'])->callMountedAction();

    $trip = $this->trip->fresh();
    expect((int) $trip->assigned_to)->toBe($this->partner->id)
        ->and(Tripinvoice::where('deliverylog_id', $trip->id)->where('logistichub_id', $this->partner->id)->count())->toBe($n);

    $row = DB::table('trip_changes')->where('deliverylog_id', $trip->id)->sole();
    expect($row->from)->toContain('· Direct')->and($row->to)->toBe($this->partner->hub_name)
        ->and($row->why)->toBe('Tarlac hub will deliver these')->and((int) $row->boxes)->toBeGreaterThan(0);
    expect(BoxEvent::where('title', 'like', 'Moved to '.$this->partner->hub_name.'%')->count())->toBe((int) $row->boxes);
    expect(GoingTo::history($trip)->first()['title'])->toContain('→ '.$this->partner->hub_name);
});

it('saves other changes without asking', function () {
    Livewire::test(EditDeliverylog::class, ['record' => $this->trip->getRouteKey()])
        ->fillForm(['trip_day' => 3])->call('save')
        ->assertActionNotMounted('confirmGoingTo');
    expect((int) $this->trip->fresh()->trip_day)->toBe(3)
        ->and(DB::table('trip_changes')->count())->toBe(0);
});

it('works back from a partner hub to Direct too', function () {
    $this->trip->forceFill(['assigned_to' => $this->partner->id])->save();
    Livewire::test(EditDeliverylog::class, ['record' => $this->trip->getRouteKey()])
        ->fillForm(['assigned_to' => $this->trip->logistichub_id])->call('save')
        ->assertActionMounted('confirmGoingTo')
        ->setActionData(['why' => 'Our own truck delivers'])->callMountedAction();
    expect(DB::table('trip_changes')->value('to'))->toContain('· Direct');
});
