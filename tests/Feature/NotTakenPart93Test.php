<?php

use App\Livewire\TripNotTaken;
use App\Models\Deliverylog;
use App\Models\Tripinvoice;
use App\Models\User;
use App\Support\TripFlow;
use App\Support\Trips\GoingTo;
use App\Support\Trips\NotTaken;
use Database\Seeders\DemoSeeder;
use Filament\Facades\Filament;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schema;
use Livewire\Livewire;

uses(RefreshDatabase::class);

/** Part 93 (board 129): popup for trips ready but not taken by the driver. */
beforeEach(function () {
    $this->seed(DemoSeeder::class);
    Filament::setCurrentPanel(Filament::getPanel('admin'));
    $this->admin = User::where('email', 'admin@example.com')->firstOrFail();
    $this->actingAs($this->admin);
    $this->hub = (int) $this->admin->logistichub_id;

    // only one trip in play: ready (locked, loaded) 45 min ago, not taken
    Deliverylog::query()->update(['is_lock' => false]);
    $this->trip = Deliverylog::firstOrFail();
    $this->trip->forceFill([
        'logistichub_id' => $this->hub, 'is_active' => true, 'is_lock' => true, 'ready_at' => now()->subMinutes(45),
        'taken_at' => null, 'back_at' => null, 'departure_date' => now()->toDateString(),
    ] + (TripFlow::queueReady() ? ['waits_for' => null] : []))->saveQuietly();
    if (Schema::hasColumn('tripinvoices', 'loaded_at')) {
        Tripinvoice::where('deliverylog_id', $this->trip->id)->update(['loaded_at' => now()->subMinutes(45)]);
    }
});

it('lists a ready trip after the wait, not before', function () {
    expect(NotTaken::trips($this->hub)->pluck('id')->all())->toBe([$this->trip->id]);
    expect(NotTaken::trips($this->hub)->first()['for'])->toBe('45 min');

    NotTaken::save(['wait' => 60]);
    expect(NotTaken::trips($this->hub))->toBeEmpty();
});

it('uses the departure day and time when chosen', function () {
    NotTaken::save(['mode' => 'day', 'at' => '09:00']);
    $this->trip->forceFill(['departure_date' => now()->subDay()->toDateString()])->saveQuietly();
    expect(NotTaken::trips($this->hub))->toHaveCount(1);

    $this->trip->forceFill(['departure_date' => now()->addDay()->toDateString()])->saveQuietly();
    expect(NotTaken::trips($this->hub))->toBeEmpty();
});

it('is off for a panel that is not chosen, and shows only the hub’s own trips', function () {
    NotTaken::save(['panels' => ['admin']]);
    expect(NotTaken::on('admin'))->toBeTrue()->and(NotTaken::on('company'))->toBeFalse();
    expect(NotTaken::trips($this->hub + 9999))->toBeEmpty();
});

it('remind me hides it for that person, and a new trip shows it again', function () {
    $ids = NotTaken::trips($this->hub)->pluck('id')->all();
    NotTaken::snooze($this->admin->id, 30, $ids);
    expect(NotTaken::snoozed($this->admin->id, $ids))->toBeTrue()
        ->and(NotTaken::snoozed($this->admin->id + 1, $ids))->toBeFalse()
        ->and(NotTaken::snoozed($this->admin->id, [...$ids, 999999]))->toBeFalse();

    Livewire::test(TripNotTaken::class, ['panel' => 'admin'])->assertDontSee('ready but not taken');
});

it('shows the popup and marks the trip as left with a reason', function () {
    $page = Livewire::test(TripNotTaken::class, ['panel' => 'admin'])
        ->assertSee('1 trip is ready but not taken by the driver')
        ->assertSee('Trip '.$this->trip->trip_number)
        ->assertSee('Mark as left');

    $page->call('startLeft', $this->trip->id)->assertSee('Mark Trip '.$this->trip->trip_number.' as left?')
        ->set('why', '')->call('markLeft')->assertHasErrors('why');
    expect($this->trip->fresh()->taken_at)->toBeNull();

    $page->set('leftAt', now()->addHour()->format('Y-m-d\TH:i'))->set('why', 'No signal')->call('markLeft')->assertHasErrors('leftAt');

    $at = now()->subMinutes(10)->startOfMinute();
    $page->set('leftAt', $at->format('Y-m-d\TH:i'))->set('why', 'Driver called: no signal at the hub')->call('markLeft')
        ->assertHasNoErrors()->assertDontSee('ready but not taken');

    $trip = $this->trip->fresh();
    expect($trip->taken_at->format('Y-m-d H:i'))->toBe($at->format('Y-m-d H:i'))
        ->and(TripFlow::stage($trip))->toBe('road')
        ->and((int) $trip->taken_by)->toBe($this->admin->id);

    $row = DB::table('trip_changes')->where('deliverylog_id', $trip->id)->where('field', 'left')->sole();
    expect($row->why)->toBe('Driver called: no signal at the hub');
    expect(GoingTo::history($trip)->first()['title'])->toContain('Marked as left at');
    expect(NotTaken::trips($this->hub))->toBeEmpty();
});
