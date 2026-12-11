<?php

use App\Filament\Pages\DamageEmailSettings;
use App\Filament\Resources\Invoiceissues\Pages\ListInvoiceissues;
use App\Filament\Scan\Pages\ScanApp;
use App\Mail\DamageMail;
use App\Models\AppSetting;
use App\Models\Container;
use App\Models\Invoice;
use App\Models\Invoiceissue;
use App\Models\Mail\DamageEmail;
use App\Models\Mail\DamageEmailSetting;
use App\Models\Mail\DamageEmailTemplate;
use App\Models\Mail\EmailLog;
use App\Models\User;
use App\Support\Dev\DbRefresh;
use App\Support\Mail\DamageEmails;
use App\Support\Mail\EmailUsage;
use Database\Seeders\DemoSeeder;
use Filament\Facades\Filament;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Illuminate\Http\UploadedFile;
use Illuminate\Support\Facades\Mail;
use Illuminate\Support\Facades\Storage;
use Livewire\Livewire;

uses(RefreshDatabase::class);

beforeEach(function () {
    $this->seed(DemoSeeder::class);
    Storage::fake('local');
    Storage::fake('box');
    Storage::fake('public');
    Filament::setCurrentPanel(Filament::getPanel('scan'));
    $this->user = User::where('email', 'warehouse@example.com')->firstOrFail();
    $this->actingAs($this->user);
    $this->container = Container::where('warehouse_id', $this->user->warehouse_id)->firstOrFail();
    $this->box = Invoice::where('container_id', $this->container->id)->where('is_verified', false)->firstOrFail();
    $this->cid = DamageEmails::consolidatorOf(new Invoiceissue(['invoice_id' => $this->box->id]));
    $this->scan = Livewire::test(ScanApp::class)->call('open', 'unload')->call('pick', $this->container->id)->call('scan', $this->box->invoice)->assertSet('status', 'success');
    $this->photo = fn (string $cond) => $this->postJson(route('scan.box-photo'), ['invoice_id' => $this->box->id, 'condition' => $cond, 'photo' => UploadedFile::fake()->image('p.jpg', 640, 480)])->assertOk();
    $this->on = fn (string $mode = 'auto', string $writer = 'template') => DamageEmailSetting::updateOrCreate(['consolidator_id' => $this->cid], ['email_to' => 'claims@star.example', 'auto' => true, 'mode' => $mode, 'writer' => $writer]);
});

it('does not email while Auto email is off, and says so', function () {
    expect($this->cid)->not->toBeNull();
    ($this->photo)('damaged');
    $e = DamageEmail::sole();
    expect($e->state)->toBe('off')->and(DamageEmails::label($e)[0])->toStartWith('Auto email off');
});

it('waits 15 minutes, keeps one email per box and kind with all its photos, then sends it to the box’s consolidator', function () {
    Mail::fake();
    ($this->on)();
    ($this->photo)('damaged');
    ($this->photo)('damaged'); // a second photo during the wait goes in the same email
    $e = DamageEmail::sole();
    expect($e->state)->toBe('hold')->and($e->to)->toBe('claims@star.example')
        ->and($e->send_after->diffInMinutes(now(), true))->toBeGreaterThan(14);

    $this->scan->call('$refresh')->assertSee('Email to')->assertSee('in 15 min');

    expect(DamageEmails::sendDue())->toBe(0); // still waiting
    $this->travel(16)->minutes();
    $this->artisan('damage-emails:send')->assertSuccessful();

    $e->refresh();
    expect($e->state)->toBe('sent')->and($e->photos)->toBe(2)->and($e->sent_at)->not->toBeNull();
    Mail::assertSent(DamageMail::class, fn (DamageMail $m) => $m->hasTo('claims@star.example')
        && str_contains($m->subjectLine, 'Box '.$this->box->invoice.' · Damaged') && count($m->photos) === 2
        && str_contains($m->body, 'was found damaged'));

    // a photo after it was sent: a short “More photos” email
    ($this->photo)('damaged');
    $more = DamageEmail::where('kind', 'more')->sole();
    $this->travel(16)->minutes();
    DamageEmails::sendDue();
    expect($more->fresh()->state)->toBe('sent');
    Mail::assertSent(DamageMail::class, fn (DamageMail $m) => str_starts_with($m->subjectLine, 'More photos') && count($m->photos) === 1);
});

it('lets the office check first, with Review & send, and cancels when the box is marked Good', function () {
    Mail::fake();
    ($this->on)('check');
    ($this->photo)('wet');
    $e = DamageEmail::sole();
    expect($e->state)->toBe('check');
    $this->travel(30)->minutes();
    DamageEmails::sendDue();
    expect($e->fresh()->state)->toBe('check');

    $admin = User::where('email', 'admin@example.com')->firstOrFail()->assignRole('super_admin');
    expect(DamageEmails::send($e->fresh(), $admin, ['subject' => 'Checked by office', 'body' => 'Hello', 'writer' => 'template']))->toBeTrue();
    Mail::assertSent(DamageMail::class, fn ($m) => $m->subjectLine === 'Checked by office');

    // another box: auto, then marked Good during the wait → no email
    DamageEmailSetting::where('consolidator_id', $this->cid)->update(['mode' => 'auto']);
    ($this->photo)('open');
    $open = DamageEmail::where('state', 'hold')->sole();
    ($this->photo)('good');
    $this->travel(16)->minutes();
    DamageEmails::sendDue();
    expect($open->fresh()->state)->toBe('cancelled')->and($open->fresh()->error)->toContain('Good');
});

it('stops at the daily limit and sends on Try again', function () {
    Mail::fake();
    ($this->on)();
    AppSetting::put('mail.daily_limit', 1);
    EmailUsage::log('other', 'x@example.net', 'earlier', true);
    ($this->photo)('damaged');
    $this->travel(16)->minutes();
    DamageEmails::sendDue();
    $e = DamageEmail::sole();
    expect($e->state)->toBe('failed')->and($e->error)->toContain('daily limit')
        ->and(DamageEmails::label($e)[0])->toStartWith('✗ Not sent');

    AppSetting::put('mail.daily_limit', 500);
    expect(DamageEmails::send($e->fresh(), User::first()))->toBeTrue();
});

it('uses the consolidator’s own template, and the template when AI is not available', function () {
    Mail::fake();
    ($this->on)('auto', 'ai');
    DamageEmailTemplate::create(['consolidator_id' => $this->cid, 'subject' => '[{consolidator}] {invoice} {condition}', 'body' => 'Box {invoice} at {warehouse}: {photos}']);
    ($this->photo)('damaged');
    $this->travel(16)->minutes();
    DamageEmails::sendDue();
    Mail::assertSent(DamageMail::class, fn ($m) => str_contains($m->subjectLine, $this->box->invoice.' Damaged') && str_contains($m->body, '1 photo attached'));
    expect(DamageEmail::sole()->writer)->toBe('template');
});

it('counts every email that leaves, by kind', function () {
    config(['mail.default' => 'array']);
    ($this->on)();
    ($this->photo)('damaged');
    $this->travel(16)->minutes();
    DamageEmails::sendDue();
    $log = EmailLog::where('kind', 'damage')->sole();
    expect($log->ok)->toBeTrue()->and($log->invoice)->toBe($this->box->invoice)->and($log->consolidator_id)->toBe($this->cid)
        ->and($log->photos)->toBe(1)->and(EmailUsage::today())->toBe(1);
    expect(EmailUsage::summary()['kinds'])->toBe(['damage' => 1]);
    expect(DbRefresh::KEEP)->toContain('damage_email_settings')->toContain('damage_email_templates')->toContain('email_logs');
});

it('has the settings page, the Email column in Invoice issues, and Usage in the Dev panel', function () {
    ($this->on)();
    ($this->photo)('damaged');
    $admin = User::where('email', 'admin@example.com')->firstOrFail()->assignRole('super_admin');
    $this->actingAs($admin);
    Filament::setCurrentPanel(Filament::getPanel('admin'));

    Livewire::test(DamageEmailSettings::class)->assertSee('Per consolidator')->assertSee('Edit template')->assertSet('rows.'.$this->cid.'.email_to', 'claims@star.example')->assertSet('rows.'.$this->cid.'.auto', true)
        ->set('tplSubject', 'Hi {invoice}')->call('saveTemplate')->set('showPreview', true)->assertSee('Hi '.$this->box->invoice)
        ->set('wait', '30')->call('saveGeneral');
    expect(DamageEmails::wait())->toBe(30)->and(DamageEmailTemplate::whereNull('consolidator_id')->value('subject'))->toBe('Hi {invoice}');

    Livewire::test(ListInvoiceissues::class)->assertSee('✉️ Sends');

    $this->artisan('dev:grant', ['email' => 'dev@example.com', '--new' => true])->assertSuccessful();
    $this->actingAs(User::where('email', 'dev@example.com')->firstOrFail());
    Filament::setCurrentPanel(Filament::getPanel('dev'));
    Livewire::test(\App\Filament\Dev\Pages\Email::class)->assertSee('Usage')->assertSee('Damage emails waiting')->assertSee('/ 500');
});
