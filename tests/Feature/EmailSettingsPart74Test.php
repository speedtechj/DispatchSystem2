<?php

use App\Filament\Dev\Pages\Email;
use App\Models\Mail\MailSetting;
use App\Models\Mail\MailTest;
use App\Models\User;
use App\Support\Dev\DbRefresh;
use App\Support\Mail\MailSettings;
use Database\Seeders\DemoSeeder;
use Filament\Facades\Filament;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Mail;
use Livewire\Livewire;

uses(RefreshDatabase::class);

beforeEach(function () {
    $this->seed(DemoSeeder::class);
    MailSettings::forget();
    $this->artisan('dev:grant', ['email' => 'dev@example.com', '--new' => true])->assertSuccessful();
    $this->dev = User::where('email', 'dev@example.com')->firstOrFail();
    $this->actingAs($this->dev);
    Filament::setCurrentPanel(Filament::getPanel('dev'));
});

it('shows Not sending while the server .env only writes to the log, and a test says why', function () {
    config(['mail.default' => 'log']);
    $page = Livewire::test(Email::class)->assertSee('Not sending.')->assertSee('MAIL_MAILER=log')
        ->assertSee('Send test email')->assertSet('testTo', 'dev@example.com');

    $page->call('sendTest');
    $t = MailTest::sole();
    expect($t->ok)->toBeFalse()->and($t->mode)->toBe('env')->and($t->message)->toContain('mailer is "log"');
    $page->assertSee('mailer is &quot;log&quot;', false);
});

it('saves Gmail with the App password locked, puts it in the mail config, and never shows it', function () {
    $page = Livewire::test(Email::class)->call('pick', 'gmail')
        ->set('username', 'dispatch.test@gmail.com')->set('password', 'short')->call('save')->assertHasErrors(['password']);

    $page->set('password', 'abcd efgh ijkl mnop')->set('from_name', 'iCargo Dispatch')->call('save')->assertHasNoErrors();

    $s = MailSetting::sole();
    expect($s->mode)->toBe('gmail')->and($s->password)->toBe('abcdefghijklmnop')
        ->and(DB::table('mail_settings')->value('password'))->not->toContain('abcdefghijklmnop');

    MailSettings::forget();
    MailSettings::apply();
    expect(config('mail.default'))->toBe('smtp')->and(config('mail.mailers.smtp.host'))->toBe('smtp.gmail.com')
        ->and(config('mail.mailers.smtp.port'))->toBe(587)->and(config('mail.from.address'))->toBe('dispatch.test@gmail.com')
        ->and(config('mail.from.name'))->toBe('iCargo Dispatch');

    Livewire::test(Email::class)->assertSet('mode', 'gmail')->assertSet('password', '')->assertSee('●●●● ●●●● ●●●● ●●●●')
        ->assertDontSee('abcdefghijklmnop')->assertSee('in use');

    // a blank password on the next save keeps the saved one
    Livewire::test(Email::class)->set('from_name', 'New name')->call('save')->assertHasNoErrors();
    expect(MailSetting::sole()->password)->toBe('abcdefghijklmnop');
});

it('sends a test email with the saved setting and lists it', function () {
    Mail::fake();
    MailSettings::save(['mode' => 'smtp', 'host' => 'mail.example.net', 'port' => 465, 'encryption' => 'ssl', 'username' => 'u@example.net', 'password' => 'secret', 'from_address' => 'u@example.net'], $this->dev);

    Livewire::test(Email::class)->set('testTo', 'me@example.net')->call('sendTest')->assertSee('Sent in');
    expect(MailTest::sole()->ok)->toBeTrue();
    expect(config('mail.mailers.smtp.scheme'))->toBe('smtps')->and(config('mail.mailers.smtp.port'))->toBe(465);
});

it('says what went wrong in plain words, and the settings survive a Database refresh', function () {
    expect(MailSettings::why('Failed to authenticate on SMTP server with username "x": 535-5.7.8 Username and Password not accepted.', 'gmail'))->toContain('Use an App password')
        ->and(MailSettings::why('Connection could not be established with host "smtp.x": timed out', 'smtp'))->toContain('did not answer')
        ->and(MailSettings::why('stream_socket_client(): getaddrinfo failed', 'smtp'))->toContain('Check the host');

    expect(DbRefresh::KEEP)->toContain('mail_settings')->toContain('mail_tests');
});

it('is for developers only', function () {
    $this->actingAs(User::where('email', 'admin@example.com')->firstOrFail());
    $this->get('/dev/email')->assertForbidden();
});
