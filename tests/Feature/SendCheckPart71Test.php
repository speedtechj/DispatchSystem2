<?php

use App\Filament\Dev\Pages\SystemStatus;
use App\Filament\Pages\ConsolidatorConnections;
use App\Models\AppSetting;
use App\Models\Connectors\ConnectorEvent;
use App\Models\Connectors\ConnectorLink;
use App\Models\Consolidator;
use App\Models\Deliverylog;
use App\Models\Invoice;
use App\Models\Tripinvoice;
use App\Models\User;
use App\Services\TripAssignment;
use App\Support\Connectors\Recorder;
use App\Support\Connectors\SendCheck;
use App\Support\Dev\TestMode;
use Database\Seeders\DemoSeeder;
use Filament\Facades\Filament;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Illuminate\Http\Client\Request;
use Illuminate\Support\Facades\Cache;
use Illuminate\Support\Facades\Http;
use Illuminate\Support\Facades\Storage;
use Livewire\Livewire;

uses(RefreshDatabase::class);

beforeEach(function () {
    $this->seed(DemoSeeder::class);
    Storage::fake('public');
    $this->driver = User::where('email', 'driver@example.com')->firstOrFail();
    $this->trip = Deliverylog::firstOrFail();
    $this->box = Tripinvoice::where('deliverylog_id', $this->trip->id)->firstOrFail();
    $con = Consolidator::where('code', Invoice::find($this->box->invoice_id)->location_code)->firstOrFail();
    $this->link = ConnectorLink::create(['consolidator_id' => $con->id, 'url' => 'https://conn.test', 'mode' => 'push',
        'token' => 'tok-123', 'secret' => 'sec-456', 'key_id' => 'key-1', 'state' => 'online', 'paired_at' => now(), 'last_seen_at' => now()]);
    Recorder::forgetLinks();
    Http::fake(function (Request $r) {
        if (str_ends_with(parse_url($r->url(), PHP_URL_PATH), '/api/v1/events')) {
            return Http::response(['results' => collect($r['events'])->values()->map(fn ($e, $i) => ['id' => $e['id'], 'result' => 'saved', 'row_id' => 900 + $i, 'trackstatus_id' => 15])->all()]);
        }

        return Http::response(str_contains($r->url(), 'health') ? ['version' => '2.7.0', 'cms' => ['ok' => true]] : ['results' => []]);
    });
    // a delivered box: one status in the 10-min hold, made 3 hours ago
    app(TripAssignment::class)->markDelivered($this->box, ['d.jpg'], $this->driver);
    ConnectorEvent::query()->update(['state' => 'hold', 'send_after' => now()->subHours(3)]);
});

it('says why it is not sent: Test mode on and no cron', function () {
    AppSetting::put('dev.test_mode', true);
    Cache::forget('schedule.seen');
    Cache::forget('connectors.schedule.seen');

    $rows = collect(SendCheck::rows($this->link->fresh()))->keyBy('key');

    expect($rows['test']['state'])->toBe('bad')->and($rows['test']['fix'])->toBe('test')
        ->and($rows['cron']['state'])->toBe('warn')->and($rows['cron']['now'])->toContain('hindi pa tumatakbo')
        ->and($rows['pair']['state'])->toBe('ok')
        ->and(SendCheck::blocked($rows->values()->all()))->toBe(1);
});

it('fixes and sends with one button: Test mode off, out of the hold, saved in their CMS', function () {
    AppSetting::put('dev.test_mode', true);
    $admin = User::where('email', 'admin@example.com')->firstOrFail();

    // without the tick, Test mode stays on and nothing goes
    $r = SendCheck::fixAndSend($this->link->fresh(), $admin, false);
    expect($r['sent'])->toBe(0)->and($r['error'])->not->toBeNull()->and(TestMode::on())->toBeTrue();

    $r = SendCheck::fixAndSend($this->link->fresh(), $admin, true);
    expect(TestMode::on())->toBeFalse()
        ->and($r['done'])->toContain('Test mode OFF')
        ->and($r['released'])->toBeGreaterThan(0)
        ->and($r['sent'])->toBe($r['released'])
        ->and(ConnectorEvent::where('state', 'saved')->count())->toBe($r['sent']);
});

it('keeps a status still inside its 10 minutes in the hold', function () {
    ConnectorEvent::query()->update(['send_after' => now()->addMinutes(5)]);
    $r = SendCheck::fixAndSend($this->link->fresh(), null, false);

    expect($r['sent'])->toBe(0)->and(ConnectorEvent::where('state', 'hold')->count())->toBeGreaterThan(0);
});

it('asks for the tick before Test mode goes off from the Outbox', function () {
    AppSetting::put('dev.test_mode', true);
    $this->actingAs(User::where('email', 'admin@example.com')->firstOrFail()->assignRole('super_admin'));
    Filament::setCurrentPanel(Filament::getPanel('admin'));

    Livewire::test(ConsolidatorConnections::class)->call('pickCon', $this->link->consolidator_id)->call('setTab', 'outbox')
        ->assertSee('Send check: hindi naipapadala')->assertSee('Ayusin at i-send ngayon')
        ->call('fixAndSend')->assertSet('askTestOff', true)->assertSee('Totoong trabaho na ang mga scan')
        ->set('realWork', true)->call('fixAndSend')->assertSet('askTestOff', false);

    expect(TestMode::on())->toBeFalse()->and(ConnectorEvent::where('state', 'saved')->exists())->toBeTrue();
});

it('turns Test mode off and on from Dev › System status, with history', function () {
    AppSetting::put('dev.test_mode', true);
    $this->artisan('dev:grant', ['email' => 'dev@example.com', '--new' => true])->assertSuccessful();
    $dev = User::where('email', 'dev@example.com')->firstOrFail();
    $this->actingAs($dev);
    Filament::setCurrentPanel(Filament::getPanel('dev'));

    $page = Livewire::test(SystemStatus::class)->assertSee('Test mode')->assertSee('I-off ang Test mode')
        ->call('testOff')->assertSet('askTest', true);
    expect(TestMode::on())->toBeTrue();

    $page->set('realWork', true)->call('testOff');
    expect(TestMode::on())->toBeFalse();

    $page->call('testOn');
    expect(TestMode::on())->toBeTrue()->and(TestMode::since())->not->toBeNull();
});
