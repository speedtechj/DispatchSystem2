<?php

use App\Filament\Shared\Trips\TripActions;
use App\Models\Deliverylog;
use App\Models\Tripinvoice;
use App\Models\User;
use App\Support\Trips\Reopen;
use Database\Seeders\DemoSeeder;
use Illuminate\Foundation\Testing\RefreshDatabase;

uses(RefreshDatabase::class);

/** Part 139 (board 166): Is Active is read only; Reopen trip (office) for a closed trip with boxes not delivered. */
beforeEach(function () {
    $this->seed(DemoSeeder::class);
    $this->admin = User::where('email', 'admin@example.com')->firstOrFail();
    $this->trip = Deliverylog::whereHas('tripinvoices')->firstOrFail();
    Tripinvoice::where('deliverylog_id', $this->trip->id)->update(['is_delivered' => false]);
    $this->trip->forceFill(['is_active' => false])->saveQuietly();
});

it('lets the office reopen a closed trip with boxes not delivered, and saves why', function () {
    expect(Reopen::can($this->admin, $this->trip))->toBeTrue();
    $this->actingAs($this->admin);
    Reopen::run($this->trip, 'Closed by mistake', $this->admin);
    expect($this->trip->fresh()->is_active)->toBeTrue()
        ->and(DB::table('activity_logs')->where('trip_id', $this->trip->id)->where('action', 'reopened')->value('note'))->toBe('Closed by mistake');
    expect(Reopen::can($this->admin, $this->trip->fresh()))->toBeFalse(); // open now
});

it('opens with no truck when the truck is on another open trip', function () {
    $other = $this->trip->replicate()->fill(['trip_number' => 'ZQ999', 'is_active' => true]);
    $other->saveQuietly();
    if (! $this->trip->truck_id) {
        $this->markTestSkipped('The demo trip has no truck.');
    }
    $msg = Reopen::run($this->trip, 'Closed by mistake', $this->admin);
    expect($this->trip->fresh()->truck_id)->toBeNull()->and($msg)->toContain('ZQ999');
});

it('is not for a crew member, and Is Active is no longer a switch', function () {
    $crew = User::where('is_admin', false)->whereDoesntHave('panelcategory', fn ($q) => $q->where('code', 'adm'))->first();
    if ($crew) {
        expect(Reopen::can($crew, $this->trip))->toBeFalse();
    }
    expect(TripActions::openColumn())->toBeInstanceOf(\Filament\Tables\Columns\TextColumn::class)
        ->and(file_get_contents(app_path('Filament/Warehouse/Resources/Deliverylogs/Tables/DeliverylogsTable.php')))->not->toContain("ToggleColumn::make('is_active')");
});
