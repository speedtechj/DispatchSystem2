<?php

use App\Filament\Company\Pages\Chats as CompanyChats;
use App\Filament\Delivery\Pages\Chat as DriverChat;
use App\Filament\Dev\Pages\Cutover as CutoverPage;
use App\Filament\Pages\Chats as AdminChats;
use App\Models\AppSetting;
use App\Models\Chat\Announcement;
use App\Models\Chat\ChatMessage;
use App\Models\Chat\ChatThread;
use App\Models\Logistichub;
use App\Models\User;
use App\Support\Chat\Announcements;
use App\Support\Chat\Chats;
use App\Support\Chat\People;
use App\Support\Dev\Cutover;
use Database\Seeders\DemoSeeder;
use Filament\Facades\Filament;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Livewire\Livewire;

uses(RefreshDatabase::class);

afterEach(fn () => People::forget());

beforeEach(function () {
    $this->seed(DemoSeeder::class);
    People::forget();
    $this->admin = User::where('email', 'admin@example.com')->firstOrFail();
    $this->co = User::where('email', 'company@example.com')->firstOrFail();
    $this->wh = User::where('email', 'warehouse@example.com')->firstOrFail();
    $this->drv = User::where('email', 'driver@example.com')->firstOrFail();
    $this->other = tap(Logistichub::findOrFail($this->co->logistichub_id)->replicate()->fill(['hub_name' => 'Davao Partner Hub']))->save();
    $this->coOther = tap($this->co->replicate()->fill(['email' => 'davao@example.com', 'logistichub_id' => $this->other->id]))->save();
    $this->drv->forceFill(['logistichub_id' => $this->co->logistichub_id, 'mobile_number' => '09171234567'])->save();
});

it('sends an announcement to the chosen groups, pinned, with “Nabasa ko” and who read it', function () {
    $a = Announcements::send($this->admin, ['drivers'], 'Bawal ang COD na lampas ₱5,000 nang walang tawag.', 7, true);
    expect($a->total)->toBe(User::whereHas('panelcategory', fn ($q) => $q->where('code', 'drv'))->where('is_active', true)->count())
        ->and(Announcements::forUser($this->drv)->pluck('id')->all())->toBe([$a->id])
        ->and(Announcements::forUser($this->co))->toHaveCount(0)
        ->and($this->drv->notifications()->count())->toBe(1);

    Announcements::markRead($a->id, $this->drv);
    expect(Announcements::stats($a))->toMatchArray(['read' => 1, 'acked' => 0]);
    Announcements::ack($a->id, $this->drv);
    expect(Announcements::stats($a)['acked'])->toBe(1)->and(Announcements::remind($a))->toBe($a->total - 1);
});

it('lets a hub announce only to its own people and drivers', function () {
    expect(array_keys(Announcements::audiences($this->co)))->toBe(['hub:'.$this->co->logistichub_id])
        ->and(Announcements::canSend($this->wh))->toBeFalse()->and(Announcements::canSend($this->drv))->toBeFalse();
    $a = Announcements::send($this->co, ['all', 'hub:'.$this->other->id, 'hub:'.$this->co->logistichub_id], 'Ingat sa daan 🌧️', 0, false);
    $to = Illuminate\Support\Facades\DB::table('announcement_reads')->where('announcement_id', $a->id)->pluck('user_id')->all();
    expect($a->audience)->toBe(['hub:'.$this->co->logistichub_id])
        ->and($to)->toContain($this->drv->id)->not->toContain($this->coOther->id, $this->admin->id, $this->wh->id);
    expect(Announcements::canManage($this->coOther, $a))->toBeFalse()->and(Announcements::canManage($this->admin, $a))->toBeTrue();
});

it('sends from Chats › 📢 and shows the pinned card with ✅ Nabasa ko to the driver', function () {
    Filament::setCurrentPanel(Filament::getPanel('admin'));
    $this->actingAs($this->admin);
    Livewire::test(AdminChats::class)->call('openAnnounce')->assertSee('Bagong anunsyo')
        ->set('annBody', 'Sabado ang inventory 📦')->call('sendAnnounce')->assertSet('tab', 'ann')->assertSee('Sino ang nakabasa');
    $a = Announcement::firstOrFail();

    Filament::setCurrentPanel(Filament::getPanel('delivery'));
    $this->actingAs($this->drv);
    Livewire::test(DriverChat::class)->assertSee('Sabado ang inventory')->assertSee('Nabasa ko')->call('ackAnn', $a->id)->assertSee('Nabasa mo na');
});

it('makes a channel (#name); with “admin only” the others cannot post; the office sees all channels', function () {
    $t = People::channel($this->co, [$this->drv->id], 'Cebu Loading!', 'admin');
    expect($t->title)->toBe('#cebu-loading')->and($t->kind)->toBe('channel')
        ->and(Chats::canSee($this->drv, $t))->toBeTrue()->and(Chats::canSee($this->admin, $t))->toBeTrue()->and(Chats::canSee($this->coOther, $t))->toBeFalse()
        ->and(People::canPost($t, $this->drv))->toBeFalse()->and(People::canPost($t, $this->co))->toBeTrue()->and(People::canPost($t, $this->admin))->toBeTrue();

    Filament::setCurrentPanel(Filament::getPanel('delivery'));
    $this->actingAs($this->drv);
    Livewire::test(DriverChat::class)->call('open', $t->id)->assertSee('office lang ang nagpo-post')->set('body', 'hello')->call('send')->assertNotified();
    expect(ChatMessage::count())->toBe(0);

    Filament::setCurrentPanel(Filament::getPanel('company'));
    $this->actingAs($this->co);
    Livewire::test(CompanyChats::class)->call('openNew')->call('pick', $this->drv->id)->set('chan', true)->set('chanName', 'cebu-drivers')->call('start');
    expect(ChatThread::where('kind', 'channel')->where('title', '#cebu-drivers')->exists())->toBeTrue();
});

it('📞 Tawagan: shows the number of the other person and notes the call in the chat', function () {
    $t = People::direct($this->admin, $this->drv);
    Filament::setCurrentPanel(Filament::getPanel('admin'));
    $this->actingAs($this->admin);
    Livewire::test(AdminChats::class)->call('open', $t->id)->assertSee('0917 123 4567')->assertSee('tel:09171234567', false)->call('logCall')->call('logCall');
    $m = ChatMessage::where('kind', 'call')->get();
    expect($m)->toHaveCount(1)->and($m->first()->body)->toContain('Tinawagan ni '.$this->admin->first_name);
});

it('Paglipat: the steps open one by one', function () {
    $this->artisan('dev:grant', ['email' => 'dev@example.com', '--new' => true])->assertSuccessful();
    $dev = User::where('email', 'dev@example.com')->first();
    expect(Cutover::open('setup'))->toBeTrue()->and(Cutover::open('tell'))->toBeFalse();
    Cutover::mark('setup', $dev);
    Cutover::mark('test', $dev);
    expect(Cutover::open('tell'))->toBeTrue();

    Filament::setCurrentPanel(Filament::getPanel('dev'));
    $this->actingAs($dev);
    Livewire::test(CutoverPage::class)->assertSee('Mga hakbang')->assertSee('Ipadala sa lahat')
        ->call('doStep', 'open')->assertNotified()
        ->call('doStep', 'tell')->call('doStep', 'freeze');
    expect(array_keys(Cutover::done()))->toContain('tell', 'freeze')->and(Announcement::count())->toBe(1)
        ->and(Cutover::open('final'))->toBeTrue()->and(Cutover::open('open'))->toBeFalse();
});
