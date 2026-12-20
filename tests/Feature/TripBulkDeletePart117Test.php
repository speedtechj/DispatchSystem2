<?php

use App\Filament\Warehouse\Resources\Whdeliverylogs\Pages\ListWhdeliverylogs;
use App\Models\Deliverylog;
use App\Models\User;
use App\Models\Whdeliverylog;
use App\Support\Trips\TripDelete;
use Database\Seeders\DemoSeeder;
use Filament\Facades\Filament;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Livewire\Livewire;

uses(RefreshDatabase::class);

/** Part 117 (board 149): bulk delete removes only empty trips. */
beforeEach(function () {
    $this->seed(DemoSeeder::class);
    $this->admin = User::where('email', 'admin@example.com')->firstOrFail();
    $this->actingAs($this->admin);
});

it('deletes the empty delivery trips and keeps the ones with boxes', function () {
    $full = Deliverylog::firstOrFail();
    $make = fn () => Deliverylog::create(['truck_id' => $full->truck_id, 'logistichub_id' => $full->logistichub_id, 'assigned_to' => $full->assigned_to,
        'user_id' => $this->admin->id, 'trip_day' => 1, 'eta' => today(), 'departure_date' => today(), 'is_active' => true]);
    $a = $make();
    $b = $make();

    $split = TripDelete::split([$full, $a, $b]);
    expect($split['empty'])->toHaveCount(2)->and($split['kept'])->toHaveCount(1);

    [$done, $kept] = TripDelete::bulk([$full, $a, $b], $this->admin);
    expect($done)->toBe(2)->and($kept)->toHaveCount(1)
        ->and(Deliverylog::find($a->id))->toBeNull()->and(Deliverylog::find($b->id))->toBeNull()
        ->and(Deliverylog::find($full->id))->not->toBeNull();
});

it('deletes empty warehouse trips only, writes Activity, and the list still opens', function () {
    Filament::setCurrentPanel(Filament::getPanel('warehouse'));
    $user = User::where('email', 'warehouse@example.com')->firstOrFail();
    $this->actingAs($user);
    $full = Whdeliverylog::firstOrFail();
    expect(TripDelete::whBlocker($full))->not->toBeNull();
    $empty = $full->replicate();
    $empty->forceFill(['trip_number' => 'WT-117', 'is_lock' => false])->saveQuietly();

    [$done, $kept] = TripDelete::bulk([$full, $empty], $user);
    expect($done)->toBe(1)->and(array_map('strval', array_keys($kept)))->toBe([TripDelete::number($full)]) // PHP turns a number key like '11' into 11
        ->and(Whdeliverylog::find($empty->id))->toBeNull()->and(Whdeliverylog::find($full->id))->not->toBeNull();

    if (\Illuminate\Support\Facades\Schema::hasTable('activity_logs')) {
        expect(\App\Models\Activity\ActivityLog::where('subject_type', 'warehouse trip')->where('subject_id', $empty->id)->exists())->toBeTrue();
    }

    [$none] = TripDelete::bulk([$full], $user);
    expect($none)->toBe(0);

    Livewire::test(ListWhdeliverylogs::class)->assertOk();
});
