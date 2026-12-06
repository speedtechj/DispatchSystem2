<?php

use App\Filament\Chat\ChatInbox;
use App\Filament\Company\Pages\Chats as CompanyChats;
use App\Filament\Delivery\Pages\Chat as DriverChat;
use App\Filament\Dev\Pages\LiveReverb;
use App\Filament\Pages\ChatSettings;
use App\Filament\Pages\Chats as AdminChats;
use App\Filament\Warehouse\Pages\Chats as WarehouseChats;
use App\Models\AppSetting;
use App\Models\BoxPhoto;
use App\Models\Chat\ChatMessage;
use App\Models\Chat\ChatThread;
use App\Models\Deliverylog;
use App\Models\Invoice;
use App\Models\Invoiceissue;
use App\Models\Logistichub;
use App\Models\Tripinvoice;
use App\Models\TripCrew;
use App\Models\User;
use App\Support\Chat\ChatPhotos;
use App\Support\Chat\Chats;
use App\Support\Live\Live;
use Database\Seeders\DemoSeeder;
use Filament\Facades\Filament;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Illuminate\Http\UploadedFile;
use Illuminate\Support\Facades\Storage;
use Livewire\Livewire;

uses(RefreshDatabase::class);

beforeEach(function () {
    $this->seed(DemoSeeder::class);
    Storage::fake('box');
    $this->admin = User::where('email', 'admin@example.com')->firstOrFail();
    $this->co = User::where('email', 'company@example.com')->firstOrFail();
    $this->wh = User::where('email', 'warehouse@example.com')->firstOrFail();
    $this->drv = User::where('email', 'driver@example.com')->firstOrFail();
    $this->hub = Logistichub::findOrFail($this->co->logistichub_id);
    $this->other = tap($this->hub->replicate()->fill(['hub_name' => 'Davao Partner Hub']))->save();
    $this->coOther = tap($this->co->replicate()->fill(['email' => 'davao@example.com', 'logistichub_id' => $this->other->id]))->save();

    $tpl = Invoice::firstOrFail();
    $this->box = tap($tpl->replicate()->fill(['invoice' => 'CH51-1', 'receiver_name' => 'GRACE SANTOS', 'receiver_city' => 'CEBU CITY', 'warehouse_id' => $this->wh->warehouse_id]))->save();
    $this->trip = tap(Deliverylog::firstOrFail()->replicate()->fill(['trip_number' => 'CEB-H2', 'logistichub_id' => $this->hub->id]))->save();
    $this->stop = Tripinvoice::create(['invoice' => 'CH51-1', 'invoice_id' => $this->box->id, 'deliverylog_id' => $this->trip->id, 'logistichub_id' => $this->hub->id]);
    TripCrew::firstOrCreate(['deliverylog_id' => $this->trip->id, 'user_id' => $this->drv->id], ['role' => 'driver']);
    $this->otherTrip = tap(Deliverylog::firstOrFail()->replicate()->fill(['trip_number' => 'DVO-3', 'logistichub_id' => $this->other->id, 'truck_id' => null]))->save();
});

// the query of the Driver chat test must not stay for the next tests
afterEach(fn () => Livewire::withQueryParams([]));

it('makes the chat of the work once, with a label from the work', function () {
    $t = Chats::forStop($this->stop);
    expect($t->kind)->toBe('stop')
        ->and($t->title)->toBe('Stop · Grace Santos')
        ->and($t->context)->toContain('CH51-1')->toContain('Trip CEB-H2')
        ->and($t->logistichub_id)->toBe($this->hub->id)
        ->and(Chats::forStop($this->stop)->id)->toBe($t->id)
        ->and(Chats::forTrip($this->trip)->title)->toBe('Trip CEB-H2')
        ->and(Chats::forHub($this->hub)->title)->toContain($this->hub->hub_name)
        ->and(ChatThread::count())->toBe(3);
});

it('shows a chat only to the office, its own hub, the crew of the trip and the warehouse of the box', function () {
    $stop = Chats::forStop($this->stop);
    $box = Chats::forBox($this->box);
    $davao = Chats::forTrip($this->otherTrip);
    $davaoHub = Chats::forHub($this->other);

    expect(Chats::visible($this->admin)->count())->toBe(4)
        ->and(Chats::canSee($this->co, $stop))->toBeTrue()
        ->and(Chats::canSee($this->co, $davao))->toBeFalse()
        ->and(Chats::canSee($this->co, $davaoHub))->toBeFalse()
        ->and(Chats::canSee($this->coOther, $davao))->toBeTrue()
        ->and(Chats::canSee($this->coOther, $stop))->toBeFalse()
        ->and(Chats::canSee($this->drv, $stop))->toBeTrue()
        ->and(Chats::canSee($this->drv, $davao))->toBeFalse()
        ->and(Chats::canSee($this->drv, $box))->toBeFalse()
        ->and(Chats::canSee($this->wh, $box))->toBeTrue()
        ->and(Chats::canSee($this->wh, $stop))->toBeFalse();

    // the office switches one hub off: that hub sees nothing; switched off for drivers: drivers see nothing
    AppSetting::put('chat.off_hubs', json_encode([$this->hub->id]));
    expect(Chats::canSee($this->co, $stop))->toBeFalse()->and(Chats::canSee($this->coOther, $davao))->toBeTrue();
    AppSetting::put('chat.on.driver', false);
    expect(Chats::canSee($this->drv, $stop))->toBeFalse();
});

it('sends a message: bell to the others, unread until opened, and who read it', function () {
    $t = Chats::forStop($this->stop);
    Chats::send($t, $this->drv, 'Wala po tao sa bahay');

    expect(ChatMessage::where('chat_thread_id', $t->id)->count())->toBe(1)
        ->and($t->fresh()->last_message_at)->not->toBeNull()
        ->and(Chats::unread($this->drv))->toBe([])
        ->and(Chats::unread($this->co))->toBe([$t->id => 1])
        ->and(Chats::unread($this->admin))->toBe([$t->id => 1])
        ->and(Chats::unread($this->coOther))->toBe([])
        ->and($this->co->notifications()->count())->toBe(1)
        ->and($this->admin->notifications()->count())->toBe(1)
        ->and($this->coOther->notifications()->count())->toBe(0)
        ->and($this->drv->notifications()->count())->toBe(0);

    Chats::markRead($t, $this->co);
    $m = ChatMessage::latest('id')->first();
    expect(Chats::unread($this->co))->toBe([])->and(Chats::readers($m)->pluck('id')->all())->toBe([$this->co->id]);
});

it('keeps photos small on the photo disk and shows them only to the people of the chat', function () {
    $t = Chats::forStop($this->stop);
    $path = ChatPhotos::store(UploadedFile::fake()->image('box.jpg', 3000, 2000));
    Storage::disk('box')->assertExists($path);
    [$w, $h] = getimagesizefromstring(Storage::disk('box')->get($path));
    expect(max($w, $h))->toBe(1600)->and($path)->toStartWith('chat/');

    $m = Chats::send($t, $this->drv, null, [$path]);
    $this->actingAs($this->co)->get(route('chat.photo', ['message' => $m->id, 'n' => 0]))->assertOk()->assertHeader('Content-Type', 'image/jpeg');
    $this->actingAs($this->coOther)->get(route('chat.photo', ['message' => $m->id, 'n' => 0]))->assertForbidden();
    $this->actingAs($this->co)->get(route('chat.photo', ['message' => $m->id, 'n' => 3]))->assertNotFound();
});

it('chats on the Chats page: send, quick reply, and one tap for box photos and a box issue', function () {
    Filament::setCurrentPanel(Filament::getPanel('company'));
    $this->actingAs($this->co);
    $t = Chats::forBox($this->box);
    $m = Chats::send($t, $this->admin, 'Basa ba ang box?', [ChatPhotos::store(UploadedFile::fake()->image('a.jpg', 800, 600))]);

    Livewire::test(CompanyChats::class)
        ->assertSee($t->title)
        ->call('open', $t->id)
        ->assertSee('Basa ba ang box?')
        ->set('body', 'Oo, basa ang gilid')
        ->call('send')
        ->assertSet('body', '')
        ->call('quick', 3)
        ->call('toBoxPhotos')
        ->call('toBoxPhotos')
        ->call('toBoxIssue');

    expect(ChatMessage::where('chat_thread_id', $t->id)->pluck('body')->all())->toContain('Oo, basa ang gilid', 'Salamat, ayos na.')
        ->and(BoxPhoto::where('invoice_id', $this->box->id)->where('step', 'chat')->count())->toBe(1)
        ->and(Invoiceissue::where('invoice', 'CH51-1')->first()?->remarks)->toContain('Oo, basa ang gilid')
        ->and(Chats::unread($this->co))->toBe([]);

    // another hub's chat cannot be opened, even by its number
    $davao = Chats::forTrip($this->otherTrip);
    Livewire::test(CompanyChats::class)->call('open', $davao->id)->assertSet('t', null);
});

it('lets each panel start the right chats', function () {
    Filament::setCurrentPanel(Filament::getPanel('admin'));
    $this->actingAs($this->admin);
    Livewire::test(AdminChats::class)->set('newHub', $this->other->id)->call('startHub')->assertSet('t', Chats::forHub($this->other)->id);

    Filament::setCurrentPanel(Filament::getPanel('warehouse'));
    $this->actingAs($this->wh);
    Livewire::test(WarehouseChats::class)->set('newBox', 'CH51-1')->call('startBox')->assertSet('t', Chats::forBox($this->box)->id);

    Filament::setCurrentPanel(Filament::getPanel('company'));
    $this->actingAs($this->coOther);
    Livewire::test(CompanyChats::class)->set('newBox', 'CH51-1')->call('startBox')->assertSet('t', null);
    Livewire::test(CompanyChats::class)->call('startHub')->assertSet('t', Chats::forHub($this->other)->id);
});

it('opens the chat of a stop from the 💬 in the Driver app', function () {
    $this->trip->forceFill(['is_current' => true, 'is_active' => true, 'truck_id' => \App\Models\Truckcrew::where('crew', $this->drv->id)->value('truck_id') ?? $this->trip->truck_id])->save();
    $dt = \App\Support\DriverTrip::for($this->drv);
    if (! $dt->trip || ! $dt->boxes()->whereKey($this->stop->id)->exists()) {
        $this->stop->update(['deliverylog_id' => $dt->trip?->id ?? $this->trip->id]);
    }
    Filament::setCurrentPanel(Filament::getPanel('delivery'));
    $this->actingAs($this->drv);
    $tripId = \App\Support\DriverTrip::for($this->drv)->trip?->id;
    expect($tripId)->not->toBeNull();

    $c = Livewire::withQueryParams(['stop' => $this->stop->id])->test(DriverChat::class);
    $t = ChatThread::where('kind', 'stop')->where('ref_id', $this->stop->id)->firstOrFail();
    $c->assertSet('t', $t->id)->set('body', 'Nandito na po ako')->call('send');
    expect($t->messages()->first()->body)->toBe('Nandito na po ako');

    Livewire::withQueryParams(['trip' => 1])->test(DriverChat::class)->assertSet('t', ChatThread::where('kind', 'trip')->where('ref_id', $tripId)->value('id'));
});

it('deletes chats after the days kept, with their photos', function () {
    $t = Chats::forStop($this->stop);
    $p = ChatPhotos::store(UploadedFile::fake()->image('x.jpg', 100, 100));
    $old = Chats::send($t, $this->drv, 'luma', [$p]);
    $old->forceFill(['created_at' => now()->subDays(100)])->save();
    Chats::send($t, $this->drv, 'bago');

    $this->artisan('chat:prune')->assertSuccessful();
    expect(ChatMessage::pluck('body')->all())->toBe(['bago']);
    Storage::disk('box')->assertMissing($p);
});

it('saves Settings › Chat', function () {
    Filament::setCurrentPanel(Filament::getPanel('admin'));
    $this->actingAs($this->admin);
    Livewire::test(ChatSettings::class)
        ->set('warehouse', false)->call('toggleHub', $this->other->id)->set('keepDays', 30)->set('maxPhotos', 2)
        ->set('quick', [['Ok', 'Sige po'], ['', '']])
        ->call('save')->assertHasNoErrors();

    expect(Chats::on('warehouse'))->toBeFalse()->and(Chats::offHubs())->toBe([$this->other->id])
        ->and(Chats::keepDays())->toBe(30)->and(Chats::maxPhotos())->toBe(2)->and(Chats::quick())->toBe([['Ok', 'Sige po']]);

    $this->actingAs($this->co);
    expect(ChatSettings::canAccess())->toBeFalse();
});

it('works without Reverb: Live is off, sending still works, the developer page explains', function () {
    expect(Live::on())->toBe(Live::installed() && Live::configured())
        ->and(Live::nginx())->toContain('location ^~ /app/ {')->toContain('proxy_pass http://127.0.0.1:8080');
    AppSetting::put('live.poll', 5);
    if (! Live::live()) {
        expect(Live::poll())->toBe(5)->and(Live::client())->toBeNull();
    }
    Live::broadcast(fn () => throw new RuntimeException('must not be called when Live is off'));

    $this->artisan('reverb:keep')->assertSuccessful();
    if (! Live::installed()) {
        $this->artisan('live:setup')->assertFailed();
    }
    $test = Live::test();
    expect($test['steps'])->toHaveKeys(['installed', 'keys', 'running', 'nginx']);

    $this->artisan('dev:grant', ['email' => 'dev@example.com', '--new' => true])->assertSuccessful();
    Filament::setCurrentPanel(Filament::getPanel('dev'));
    $this->actingAs(User::where('email', 'dev@example.com')->first());
    Livewire::test(LiveReverb::class)->assertSee('Live (Reverb)')->assertSee('location ^~ /app/', false)->call('setPoll', 30)->call('runTest')->call('$set', 'way', 'b')->assertSee('setup-reverb.sh');
    expect((int) AppSetting::get('live.poll'))->toBe(30);
});

it('signs the Reverb API check the way Pusher does, and sends only /app/ and /apps/ to Reverb', function () {
    $p = Live::signed('/apps/123/channels', 'kkk', 'sss', 1700000000);
    expect($p)->toBe('/apps/123/channels?auth_key=kkk&auth_timestamp=1700000000&auth_version=1.0&auth_signature='
        .hash_hmac('sha256', "GET\n/apps/123/channels\nauth_key=kkk&auth_timestamp=1700000000&auth_version=1.0", 'sss'))
        ->and(Live::nginx())->not->toContain('location /app {')->toContain('location ^~ /apps/ {');
});

it('51a: the server sends to Reverb on this machine with a short wait; the phones keep the site address', function () {
    config(['live.public' => null, 'broadcasting.connections.reverb.options' => ['host' => 'wmsv2.example.net', 'port' => 443, 'scheme' => 'https']]);
    Live::useLocal();
    Live::useLocal(); // twice is fine: the site address is kept from the first time
    expect(config('broadcasting.connections.reverb.options'))->toMatchArray(['host' => '127.0.0.1', 'port' => 8080, 'scheme' => 'http', 'timeout' => 3])
        ->and(config('broadcasting.connections.reverb.client_options.connect_timeout'))->toBe(2)
        ->and(Live::publicOptions())->toBe(['host' => 'wmsv2.example.net', 'port' => 443, 'scheme' => 'https']);

    \Illuminate\Support\Facades\Cache::put('live.resting', true, 60);
    expect(Live::live())->toBeFalse();
});

it('51a: says so when a message cannot be sent, instead of doing nothing', function () {
    $davao = Chats::forTrip($this->otherTrip);
    Filament::setCurrentPanel(Filament::getPanel('delivery'));
    $this->actingAs($this->drv);
    Livewire::test(DriverChat::class)->set('t', $davao->id)->set('body', 'hello')->call('send')
        ->assertSet('t', null)->assertNotified();
    expect(ChatMessage::count())->toBe(0);
});
