<?php

use App\Filament\Pages\DamageEmailSettings;
use App\Filament\Scan\Pages\ScanApp;
use App\Mail\DamageMail;
use App\Models\AppSetting;
use App\Models\BoxPhoto;
use App\Models\Consolidator;
use App\Models\Container;
use App\Models\Invoice;
use App\Models\Mail\DamageEmail;
use App\Models\Mail\DamageEmailSetting;
use App\Models\Mail\DamageEmailTemplate;
use App\Models\Unmanifested;
use App\Models\User;
use App\Support\Mail\DamageEmails;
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
    $this->con = Consolidator::firstOrFail();
    $this->container->forceFill(['consolidator_id' => $this->con->id])->save();
    $this->unload = fn () => Livewire::test(ScanApp::class)->call('open', 'unload')->call('pick', $this->container->id);
});

it('records an unmanifested box with the big camera and a note, for the container\'s consolidator', function () {
    $page = ($this->unload)()->call('scan', 'NOTONMANIFEST9')->assertSet('status', 'danger')->assertSet('missing', 'NOTONMANIFEST9')
        ->assertSee('📦 Record as unmanifested')
        ->call('openUnm')->assertSet('unmOpen', true)->assertSee('email goes to '.$this->con->company_name)->assertSee('📷 Take photo (0)');

    $page->call('saveUnm')->assertHasErrors('unmPhotos');
    $page->set('unmShot', UploadedFile::fake()->image('label.jpg'))->call('addUnmShot')
        ->set('unmShot', UploadedFile::fake()->image('box.jpg'))->call('addUnmShot')
        ->assertCount('unmPhotos', 2)->call('removeUnmPhoto', 1)->assertCount('unmPhotos', 1)
        ->set('unmNote', 'Label torn')->call('saveUnm')->assertHasNoErrors()
        ->assertSet('missing', null)->assertSee('✓ Unmanifested NOTONMANIFEST9 recorded');

    $u = Unmanifested::where('invoice', 'NOTONMANIFEST9')->sole();
    expect($u->consolidator_id)->toBe($this->con->id)->and($u->user_id)->toBe($this->user->id)
        ->and($u->remarks)->toBe('Label torn')->and((array) $u->attachment_pic)->toHaveCount(1);
    // Auto email is off at first: recorded, no email
    $e = DamageEmail::where('unmanifested_id', $u->id)->sole();
    expect($e->state)->toBe('off')->and(DamageEmails::label($e)[0])->toStartWith('Auto email off');
});

it('waits for the office (Review & send), then emails the container\'s consolidator with the photos', function () {
    Mail::fake();
    DamageEmailSetting::create(['consolidator_id' => $this->con->id, 'email_to' => 'claims@con.example', 'auto' => true, 'mode' => 'check', 'writer' => 'template']);
    ($this->unload)()->call('scan', 'NOTONMANIFEST8')->call('openUnm')
        ->set('unmShot', UploadedFile::fake()->image('label.jpg'))->call('addUnmShot')
        ->call('saveUnm')->assertSee('after the office checks');

    $e = DamageEmail::whereNotNull('unmanifested_id')->sole();
    expect($e->state)->toBe('check')->and($e->to)->toBe('claims@con.example');
    $this->travel(30)->minutes();
    DamageEmails::sendDue();
    expect($e->fresh()->state)->toBe('check');

    $u = Unmanifested::findOrFail($e->unmanifested_id);
    $m = DamageEmails::composeUnm($u, $e->consolidator_id);
    expect($m['subject'])->toBe('Unmanifested box NOTONMANIFEST8 · '.$this->container->container_no)
        ->and($m['body'])->toContain('not on the manifest');
    expect(DamageEmails::send($e->fresh(), $this->user, $m))->toBeTrue();
    Mail::assertSent(DamageMail::class, fn (DamageMail $x) => $x->hasTo('claims@con.example') && count($x->photos) === 1);
    expect($e->fresh()->state)->toBe('sent');
});

it('says when the container has no consolidator, and sends nothing when Unmanifested is off', function () {
    // the column is NOT NULL and has a foreign key: 0 means none. The test runs inside a transaction, where sqlite
    // can't switch keys off, so the check waits until commit (never: the test rolls back). MySQL: checks off for this write.
    $db = \Illuminate\Support\Facades\DB::connection();
    $db->getDriverName() === 'sqlite' ? $db->statement('PRAGMA defer_foreign_keys = ON') : $db->statement('SET FOREIGN_KEY_CHECKS = 0');
    $db->table('containers')->where('id', $this->container->id)->update(['consolidator_id' => 0]);
    if ($db->getDriverName() !== 'sqlite') {
        $db->statement('SET FOREIGN_KEY_CHECKS = 1');
    }
    $this->container->refresh();
    ($this->unload)()->call('scan', 'NOTONMANIFEST7')->call('openUnm')->assertSee('no consolidator on this container')
        ->set('unmShot', UploadedFile::fake()->image('label.jpg'))->call('addUnmShot')->call('saveUnm');
    $e = DamageEmail::whereNotNull('unmanifested_id')->sole();
    expect($e->state)->toBe('off')->and(DamageEmails::label($e)[0])->toBe('No consolidator on the container');

    AppSetting::put('damage_email.unmanifested', 0);
    ($this->unload)()->call('scan', 'NOTONMANIFEST6')->call('openUnm')
        ->set('unmShot', UploadedFile::fake()->image('label.jpg'))->call('addUnmShot')->call('saveUnm');
    expect(DamageEmail::whereNotNull('unmanifested_id')->count())->toBe(1);
});

it('lets the phone add a photo to a box verified before (added later), not counted again, only within 3 days', function () {
    $box = Invoice::where('container_id', $this->container->id)->where('is_verified', false)->firstOrFail();
    ($this->unload)()->call('scan', $box->invoice)->assertSet('status', 'success');
    $this->flushSession();
    expect($box->fresh()->is_verified)->toBeTrue();

    ($this->unload)()->call('scan', $box->invoice)->assertSet('status', 'warning')->assertSet('addPhoto', true)
        ->assertSee('No photo yet for this box.')->assertSee('📷 Take photo');
    $this->postJson(route('scan.box-photo'), ['invoice_id' => $box->id, 'condition' => 'good', 'photo' => UploadedFile::fake()->image('p.jpg', 640, 480)])->assertOk();
    $p = BoxPhoto::sole();
    expect($p->step)->toBe('unload')->and($p->note)->toBe('added later')->and($box->fresh()->is_verified)->toBeTrue();

    $box->forceFill(['verified_at' => now()->subDays(4)])->save();
    $this->flushSession();
    ($this->unload)()->call('scan', $box->invoice)->assertSet('status', 'warning')->assertSet('addPhoto', false);
});

it('has the Unmanifested switch and its own template in Damage emails', function () {
    $admin = User::where('email', 'admin@example.com')->firstOrFail()->assignRole('super_admin');
    $this->actingAs($admin);
    Filament::setCurrentPanel(Filament::getPanel('admin'));

    Livewire::test(DamageEmailSettings::class)->assertSee('Unmanifested')->assertSet('unm', true)
        ->set('tplKind', 'unmanifested')->assertSet('tplSubject', DamageEmails::UNM_SUBJECT)
        ->set('tplSubject', 'Not on manifest: {invoice}')->call('saveTemplate')
        ->set('unm', false)->call('saveGeneral');

    expect(DamageEmailTemplate::where('kind', 'unmanifested')->whereNull('consolidator_id')->value('subject'))->toBe('Not on manifest: {invoice}')
        ->and(DamageEmails::template(null)['subject'])->toBe(DamageEmails::DEFAULT_SUBJECT)
        ->and(DamageEmails::unmanifestedOn())->toBeFalse();
});

it('lets the office add photos to a box from Box Photos', function () {
    $admin = User::where('email', 'admin@example.com')->firstOrFail()->assignRole('super_admin');
    $this->actingAs($admin);
    Filament::setCurrentPanel(Filament::getPanel('admin'));
    $box = Invoice::where('container_id', $this->container->id)->firstOrFail();

    Livewire::test(\App\Filament\Pages\BoxPhotos::class)
        ->callAction('addPhoto', data: ['invoice' => $box->invoice, 'step' => 'unload', 'condition' => 'good',
            'photos' => [UploadedFile::fake()->image('a.jpg', 640, 480)], 'note' => 'other phone'])
        ->assertHasNoActionErrors();

    $p = BoxPhoto::where('invoice_id', $box->id)->sole();
    expect($p->note)->toBe('other phone · added later from the office')->and($p->step)->toBe('unload');
});
