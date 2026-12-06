<?php

use App\Filament\Company\Pages\Chats as CompanyChats;
use App\Filament\Delivery\Pages\Chat as DriverChat;
use App\Filament\Pages\Chats as AdminChats;
use App\Filament\Scan\Pages\Chat as ScanChat;
use App\Filament\Warehouse\Pages\Chats as WarehouseChats;
use App\Models\BoxPhoto;
use App\Models\Chat\ChatMessage;
use App\Models\Chat\ChatThread;
use App\Models\Deliverylog;
use App\Models\Invoice;
use App\Models\Logistichub;
use App\Models\Tripinvoice;
use App\Models\TripCrew;
use App\Models\User;
use App\Support\Chat\Chats;
use App\Support\Chat\People;
use Database\Seeders\DemoSeeder;
use Filament\Facades\Filament;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Illuminate\Support\Facades\Cache;
use Illuminate\Support\Facades\Storage;
use Livewire\Livewire;

uses(RefreshDatabase::class);

afterEach(function () {
    Livewire::withQueryParams([]);
    People::forget();
});

beforeEach(function () {
    $this->seed(DemoSeeder::class);
    Storage::fake('box');
    People::forget();
    $this->admin = User::where('email', 'admin@example.com')->firstOrFail();
    $this->co = User::where('email', 'company@example.com')->firstOrFail();
    $this->wh = User::where('email', 'warehouse@example.com')->firstOrFail();
    $this->drv = User::where('email', 'driver@example.com')->firstOrFail();
    $this->hub = Logistichub::findOrFail($this->co->logistichub_id);
    $this->other = tap($this->hub->replicate()->fill(['hub_name' => 'Davao Partner Hub']))->save();
    $this->coOther = tap($this->co->replicate()->fill(['email' => 'davao@example.com', 'first_name' => 'Dana', 'logistichub_id' => $this->other->id]))->save();
    $this->drvOther = tap($this->drv->replicate()->fill(['email' => 'rico@example.com', 'first_name' => 'Rico', 'logistichub_id' => $this->other->id]))->save();
    // the driver is on an active trip of the Cebu hub, carrying a box of the warehouse
    $this->trip = tap(Deliverylog::firstOrFail()->replicate()->fill(['trip_number' => 'CEB-H2', 'logistichub_id' => $this->hub->id, 'is_active' => true, 'truck_id' => null]))->save();
    TripCrew::firstOrCreate(['deliverylog_id' => $this->trip->id, 'user_id' => $this->drv->id], ['role' => 'driver']);
    $this->box = tap(Invoice::firstOrFail()->replicate()->fill(['invoice' => 'CH52-1', 'warehouse_id' => $this->wh->warehouse_id]))->save();
    Tripinvoice::create(['invoice' => 'CH52-1', 'invoice_id' => $this->box->id, 'deliverylog_id' => $this->trip->id, 'logistichub_id' => $this->hub->id]);
});

it('knows who may message whom (board 96, E)', function () {
    $ids = fn (User $u) => People::contacts($u)->pluck('id')->all();

    expect($ids($this->admin))->toContain($this->co->id, $this->coOther->id, $this->wh->id, $this->drv->id, $this->drvOther->id)
        // a hub: office, its own hub, its drivers; never the other hub or its driver
        ->and($ids($this->co))->toContain($this->admin->id, $this->drv->id)->not->toContain($this->coOther->id, $this->drvOther->id, $this->wh->id)
        // the warehouse: office, its own people, the driver of the trip carrying its boxes; never a hub
        ->and($ids($this->wh))->toContain($this->admin->id, $this->drv->id)->not->toContain($this->co->id, $this->drvOther->id)
        // a driver: office and the hub of the driver
        ->and($ids($this->drv))->toContain($this->admin->id, $this->co->id)->not->toContain($this->coOther->id, $this->wh->id, $this->drvOther->id)
        ->and(People::canMessage($this->co, $this->coOther))->toBeFalse();
});

it('keeps a chat of two people to the two of them, the same chat every time, with a bell', function () {
    $t = People::direct($this->admin, $this->drv);
    expect(People::direct($this->drv, $this->admin)->id)->toBe($t->id)
        ->and(Chats::canSee($this->drv, $t))->toBeTrue()
        ->and(Chats::canSee($this->co, $t))->toBeFalse()
        ->and(Chats::canSee($this->wh, $t))->toBeFalse();

    // even the office: a chat between two other people is theirs
    $hubDriver = People::direct($this->co, $this->drv);
    expect(Chats::canSee($this->admin, $hubDriver))->toBeFalse();

    Chats::send($t, $this->drv, 'Sir, sarado po ang bahay');
    expect($this->admin->notifications()->count())->toBe(1)
        ->and($this->admin->notifications()->first()->data['title'])->toContain($this->drv->first_name)
        ->and($this->co->notifications()->count())->toBe(0)
        ->and(Chats::unread($this->admin))->toBe([$t->id => 1]);
});

it('starts a chat with one person or a group from ✏️, with the online drivers on top', function () {
    Cache::put('chat.seen.'.$this->drv->id, time(), 600);
    Filament::setCurrentPanel(Filament::getPanel('admin'));
    $this->actingAs($this->admin);

    $c = Livewire::test(AdminChats::class)->assertSee('DRIVER NA ONLINE NGAYON')
        ->call('openNew')->set('nTab', 'drv')->assertSee('ONLINE NGAYON')->assertSee('Trip CEB-H2')
        ->call('pick', $this->drv->id)->call('start');
    $dm = ChatThread::where('kind', 'dm')->firstOrFail();
    $c->assertSet('t', $dm->id)->set('body', 'Kumusta ang trip?')->call('send');
    expect($dm->messages()->first()->body)->toBe('Kumusta ang trip?');

    Livewire::test(AdminChats::class)->call('openNew')->call('pick', $this->co->id)->call('pick', $this->wh->id)->set('groupName', 'Paalala')->call('start');
    $g = ChatThread::where('kind', 'group')->firstOrFail();
    expect($g->title)->toBe('Paalala')->and(People::memberIds($g))->toEqualCanonicalizing([$this->admin->id, $this->co->id, $this->wh->id])
        ->and(Chats::canSee($this->wh, $g))->toBeTrue()->and(Chats::canSee($this->drv, $g))->toBeFalse();
});

it('cannot start a chat with someone outside the rules, even by number', function () {
    Filament::setCurrentPanel(Filament::getPanel('company'));
    $this->actingAs($this->co);
    Livewire::test(CompanyChats::class)->call('person', $this->coOther->id)->assertSet('t', null)->assertNotified()
        ->call('openNew')->call('pick', $this->coOther->id)->call('start')->assertSet('t', null);
    expect(ChatThread::whereIn('kind', ['dm', 'group'])->count())->toBe(0);
});

it('finds people and boxes with one search box', function () {
    Filament::setCurrentPanel(Filament::getPanel('warehouse'));
    $this->actingAs($this->wh);
    Livewire::test(WarehouseChats::class)
        ->set('q', $this->drv->first_name)->assertSee('MGA TAO')->assertSee($this->drv->first_name)
        ->set('q', 'CH52-1')->assertSee('Chat tungkol sa CH52-1')->call('box')->assertSet('t', Chats::forBox($this->box)->id);
});

it('has emoji, 👍 and reactions', function () {
    $t = People::direct($this->admin, $this->drv);
    Filament::setCurrentPanel(Filament::getPanel('admin'));
    $this->actingAs($this->admin);
    $c = Livewire::test(AdminChats::class)->call('open', $t->id)->assertSee('😊')->call('like');
    $m = ChatMessage::latest('id')->first();
    expect($m->body)->toBe('👍')->and(People::onlyEmoji($m->body))->toBeTrue();

    $c->call('react', $m->id, '❤️');
    expect(People::reactions([$m->id]))->toBe([$m->id => '❤️']);
    $c->call('react', $m->id, '❤️'); // the same again takes it back
    expect(People::reactions([$m->id]))->toBe([]);
    $c->call('react', $m->id, '💩'); // only the six reactions
    expect(People::reactions([$m->id]))->toBe([]);
});

it('shows the office and hub online at the top of the Driver app chat', function () {
    Cache::put('chat.seen.'.$this->admin->id, time(), 600);
    Filament::setCurrentPanel(Filament::getPanel('delivery'));
    $this->actingAs($this->drv);
    Livewire::test(DriverChat::class)->assertSee('ONLINE NGAYON SA OFFICE AT HUB')->assertSee($this->admin->first_name)
        ->call('person', $this->admin->id)->set('body', 'Nandito na po 🚚')->call('send');
    expect(ChatMessage::latest('id')->first()->thread->kind)->toBe('dm');
});

it('opens the box chat from the Scan app with the photo just taken, and the 💬 number', function () {
    $p = 'scan/unload/2026/12/CH52-1/a.jpg';
    Storage::disk('box')->put($p, 'jpg');
    $photo = BoxPhoto::create(['invoice_id' => $this->box->id, 'invoice' => 'CH52-1', 'step' => 'unload', 'path' => $p, 'is_batch' => false, 'user_id' => $this->wh->id, 'taken_at' => now()]);

    Filament::setCurrentPanel(Filament::getPanel('scan'));
    $this->actingAs($this->wh);
    $c = Livewire::withQueryParams(['box' => 'CH52-1'])->test(ScanChat::class)
        ->assertSet('t', Chats::forBox($this->box)->id)->assertSet('scanPhoto', $photo->id)->assertSee('Kasama ang larawang kinuha sa scan')
        ->set('body', 'Basa po ang gilid')->call('send')->assertSet('scanPhoto', null);
    $m = ChatMessage::latest('id')->first();
    expect($m->photos)->toHaveCount(1)->and($m->photos[0])->toStartWith('chat/');
    Storage::disk('box')->assertExists($m->photos[0]);

    Chats::send(People::direct($this->admin, $this->wh), $this->admin, 'Wade, pakicheck 🙏');
    $this->actingAs($this->wh)->getJson(route('chat.unread'))->assertOk()->assertJson(['n' => 1]);
    expect(People::online($this->wh->id))->toBeTrue();
});
