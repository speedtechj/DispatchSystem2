<?php

use App\Models\AppSetting;
use App\Models\Connectors\ConnectorEvent;
use App\Models\Connectors\ConnectorLink;
use App\Models\Consolidator;
use App\Models\Invoice;
use App\Models\User;
use App\Support\Boxes\OldBoxes;
use App\Support\Connectors\DeliveredGuard;
use App\Support\Connectors\Recorder;
use Database\Seeders\DemoSeeder;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Http;

uses(RefreshDatabase::class);

/** Part 161 (board 170): old open boxes with the same number are closed; the connector never sends to a delivered box. */
beforeEach(function () {
    $this->seed(DemoSeeder::class);
    $this->admin = User::where('email', 'admin@example.com')->firstOrFail();
    $base = Invoice::firstOrFail();
    $this->old = $base->replicate();
    $this->old->fill(['invoice' => '0777001', 'is_delivered' => false])->save();
    DB::table('invoices')->where('id', $this->old->id)->update(['created_at' => now()->subDays(200), 'updated_at' => now()->subDays(200)]);
    DB::table('box_events')->where('invoice_id', $this->old->id)->delete();
    $this->old->refresh();
});

it('finds the old open box, closes it with its history, and opens it again', function () {
    expect(OldBoxes::isOld($this->old))->toBeTrue();
    expect(OldBoxes::close([$this->old->id], $this->admin, 'test'))->toBe(1);
    $i = $this->old->fresh();
    expect($i->is_delivered)->toBeTrue()->and($i->closed_at)->not->toBeNull()
        ->and(\App\Support\Boxes\SameNumber::active('0777001'))->toHaveCount(0);
    expect(OldBoxes::reopen($i, $this->admin))->toBeTrue()->and($i->fresh()->is_delivered)->toBeFalse();
});

it('does not call a box old when something happened to it lately', function () {
    \App\Support\Boxes\BoxEvents::log($this->old->id, 'scan', 'Scanned');
    expect(OldBoxes::isOld($this->old))->toBeFalse()
        ->and(OldBoxes::close([$this->old->id], $this->admin, 'test'))->toBe(0);
});

it('tells an old box from a new box with the same number at import', function () {
    $since = now()->subMinute();
    $new = $this->old->replicate();
    $new->fill(['invoice' => '0777001', 'location_code' => 'ZZ'])->save();
    $same = OldBoxes::sameNumberSince($since);
    expect($same['old'])->toHaveCount(1)->and($same['new'])->toHaveCount(0)
        ->and($same['old']->first()[1]->id)->toBe($this->old->id);
});

it('reads Delivered the right way', function () {
    expect(DeliveredGuard::looksDelivered('Delivered'))->toBeTrue()
        ->and(DeliveredGuard::looksDelivered('Delivered · damaged'))->toBeTrue()
        ->and(DeliveredGuard::looksDelivered('Out for delivery'))->toBeFalse()
        ->and(DeliveredGuard::looksDelivered('Delivery rescheduled'))->toBeFalse()
        ->and(DeliveredGuard::looksDelivered('Loaded to Truck for Delivery'))->toBeFalse();
});

it('watches first, then stops the status of a box already delivered in their CMS', function () {
    $con = Consolidator::where('code', $this->old->location_code)->firstOrFail();
    $link = ConnectorLink::create(['consolidator_id' => $con->id, 'url' => 'https://conn.test', 'mode' => 'push',
        'token' => 'tok-123', 'secret' => 'sec-456', 'key_id' => 'key-1', 'state' => 'online', 'paired_at' => now()]);
    Recorder::forgetLinks();
    Http::fake(['conn.test/*' => Http::response(['found' => true, 'rows' => [['status' => 'Delivered', 'date' => '2026-04-24']]])]);
    $e = Recorder::record($this->old, 'ds.unloaded', 'Cavite', ['state' => 'ready']);
    $e->update(['state' => 'ready']);

    DeliveredGuard::check($link->fresh());
    expect($e->fresh()->state)->toBe('ready')->and(DeliveredGuard::summary()['count'])->toBe(1); // watch: goes as before

    AppSetting::put('connectors.delivered_guard', 'on');
    $e2 = Recorder::record($this->old, 'ds.unloaded', 'Cavite', ['state' => 'ready', 'source' => 'again']);
    $e2->update(['state' => 'ready']);
    $e->update(['state' => 'cancelled']);
    DeliveredGuard::check($link->fresh());
    expect($e2->fresh()->state)->toBe('cancelled')->and($this->old->fresh()->closed_at)->not->toBeNull();
});

it('never guesses on Load trip and has the page for the office', function () {
    expect(file_get_contents(app_path('Filament/Shared/LoadTripPage.php')))->toContain("scan.same_number_strict")
        ->and(\App\Filament\Pages\OldOpenBoxes::canAccess())->toBeFalse();
    $this->actingAs($this->admin)->get(\App\Filament\Pages\OldOpenBoxes::getUrl(panel: 'admin'))->assertOk()->assertSee('Old open boxes')->assertSee('0777001');
});
