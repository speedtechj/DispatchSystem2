<?php

use App\Filament\Dev\Pages\SystemStatus;
use App\Models\AppSetting;
use App\Models\Invoice;
use App\Models\User;
use App\Support\Pdf\WkBinary;
use Database\Seeders\DemoSeeder;
use Filament\Facades\Filament;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Livewire\Livewire;

uses(RefreshDatabase::class);

beforeEach(function () {
    $this->root = sys_get_temp_dir().'/pdf76-'.uniqid();
    mkdir($this->root.'/site', 0777, true);
    mkdir($this->root.'/outside', 0777, true);
    // a pretend wkhtmltopdf that answers --version, outside the site
    $this->prog = $this->root.'/outside/wkhtmltopdf';
    file_put_contents($this->prog, "#!/bin/sh\necho 'wkhtmltopdf 0.12.6 (with patched qt)'\n");
    chmod($this->prog, 0755);
    config(['snappy.pdf.search' => true, 'snappy.pdf.binary' => $this->prog]);
    putenv('WKHTML_PDF_BINARY='.$this->prog);
    WkBinary::$basedir = $this->root.'/site/:/nowhere-tmp/';
    WkBinary::$copyPath = $this->root.'/site/bin/wkhtmltopdf';
    WkBinary::forget();
});

afterEach(function () {
    WkBinary::$basedir = null;
    WkBinary::$copyPath = null;
    putenv('WKHTML_PDF_BINARY');
    exec('rm -rf '.escapeshellarg($this->root));
});

it('does not use a program outside the allowed folder, even when .env names it and it runs', function () {
    expect(WkBinary::allowed($this->prog))->toBeFalse()
        ->and(WkBinary::version($this->prog))->toBe('wkhtmltopdf 0.12.6')
        ->and(WkBinary::works($this->prog))->toBeFalse()
        ->and(WkBinary::find())->toBeNull();

    $s = WkBinary::status();
    expect($s['ok'])->toBeFalse()->and($s['envAllowed'])->toBeFalse()->and($s['outside'])->not->toBeNull()->and($s['canFix'])->toBeTrue();
});

it('Fix for me copies it inside the domain and uses it from now on, saved in the system', function () {
    [$ok, $msg] = WkBinary::fix();
    expect($ok)->toBeTrue()->and($msg)->toContain('Fixed')
        ->and(AppSetting::get('pdf.binary'))->toBe($this->root.'/site/bin/wkhtmltopdf')
        ->and(WkBinary::find())->toBe($this->root.'/site/bin/wkhtmltopdf');

    $s = WkBinary::status();
    expect($s['ok'])->toBeTrue()->and($s['using'])->toBe($this->root.'/site/bin/wkhtmltopdf')->and($s['envAllowed'])->toBeFalse();
});

it('shows a clear page instead of a 500 when the receipt cannot be made', function () {
    $this->seed(DemoSeeder::class);
    $this->actingAs(User::where('email', 'warehouse@example.com')->firstOrFail());
    $id = Invoice::query()->value('id');

    $this->get(route('invoicepdf', $id))->assertStatus(503)->assertSee('Can’t make the PDF receipt right now.', false)->assertSee('Fix for me');
    $this->get(route('invoicepdf.bulk', ['ids' => $id]))->assertStatus(503);
    expect(json_decode(AppSetting::get('pdf.last_print'), true)['ok'])->toBeFalse();
});

it('has the 🖨 card in Dev panel › System status with Fix for me', function () {
    $this->seed(DemoSeeder::class);
    $this->artisan('dev:grant', ['email' => 'dev@example.com', '--new' => true])->assertSuccessful();
    $this->actingAs(User::where('email', 'dev@example.com')->firstOrFail());
    Filament::setCurrentPanel(Filament::getPanel('dev'));

    Livewire::test(SystemStatus::class)->assertSee('PDF printing (delivery receipts)')->assertSee('Not working')->assertSee('Fix for me')
        ->call('fixPdf')->assertSee('Working')->assertSee('Using '.$this->root.'/site/bin/wkhtmltopdf')->assertDontSee('🛠 Fix for me');
});
