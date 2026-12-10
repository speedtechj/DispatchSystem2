<?php

use App\Filament\Resources\Invoiceissues\Pages\EditInvoiceissue;
use App\Filament\Resources\Invoiceissues\Pages\ListInvoiceissues;
use App\Filament\Scan\Pages\ScanApp;
use App\Models\Boxissue;
use App\Models\Container;
use App\Models\Invoice;
use App\Models\Invoiceissue;
use App\Models\User;
use App\Support\Boxes\DamageIssues;
use Database\Seeders\DemoSeeder;
use Filament\Facades\Filament;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Illuminate\Http\UploadedFile;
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
    Boxissue::query()->firstOrCreate(['issue_type' => 'Wet box']);
    $container = Container::where('warehouse_id', $this->user->warehouse_id)->firstOrFail();
    $this->box = Invoice::where('container_id', $container->id)->where('is_verified', false)->firstOrFail();
    Livewire::test(ScanApp::class)->call('open', 'unload')->call('pick', $container->id)->call('scan', $this->box->invoice)->assertSet('status', 'success');
    $this->photo = fn (string $cond) => $this->postJson(route('scan.box-photo'), ['invoice_id' => $this->box->id, 'condition' => $cond, 'photo' => UploadedFile::fake()->image('p.jpg', 640, 480)]);
});

it('makes an Invoice issue by itself when the photo is not Good, with the photo, and tells the phone', function () {
    ($this->photo)('good')->assertOk()->assertJson(['issue' => false]);
    expect(Invoiceissue::where('invoice_id', $this->box->id)->where('source', 'like', 'scan:%')->exists())->toBeFalse();

    ($this->photo)('damaged')->assertOk()->assertJson(['issue' => true]);
    $i = Invoiceissue::where('invoice_id', $this->box->id)->where('source', 'scan:unload')->firstOrFail();

    expect($i->boxissue->issue_type)->toContain('amag')
        ->and($i->remarks)->toContain('Unload')->and($i->remarks)->toContain('Damaged')
        ->and($i->attachment_pic)->toHaveCount(1)
        ->and(Storage::disk('public')->exists($i->attachment_pic[0]))->toBeTrue()
        ->and($i->seen_at)->toBeNull();
});

it('keeps one issue per box and kind: a second photo is added, Wet makes its own', function () {
    ($this->photo)('damaged')->assertOk();
    ($this->photo)('damaged')->assertOk();
    ($this->photo)('wet')->assertOk();

    $mine = Invoiceissue::where('invoice_id', $this->box->id)->where('source', 'like', 'scan:%')->get();
    expect($mine)->toHaveCount(2)
        ->and($mine->first(fn ($i) => str_contains(strtolower($i->boxissue->issue_type), 'damag'))->attachment_pic)->toHaveCount(2)
        ->and($mine->first(fn ($i) => str_contains(strtolower($i->boxissue->issue_type), 'wet')))->not->toBeNull();
});

it('shows NEW to the office until someone opens it, with a count on the menu', function () {
    ($this->photo)('open')->assertOk();
    $i = Invoiceissue::where('source', 'scan:unload')->firstOrFail();
    $admin = User::where('email', 'admin@example.com')->firstOrFail()->assignRole('super_admin');
    $this->actingAs($admin);
    Filament::setCurrentPanel(Filament::getPanel('admin'));

    expect(DamageIssues::newCount())->toBe(1)
        ->and(\App\Filament\Resources\Invoiceissues\InvoiceissueResource::getNavigationBadge())->toBe('1')
        ->and(DamageIssues::sourceLabel($i->source))->toBe('📷 Scan app · Unload');

    Livewire::test(ListInvoiceissues::class)->assertSee('NEW')->assertSee('📷 Scan app · Unload');
    Livewire::test(EditInvoiceissue::class, ['record' => $i->getKey()]);

    expect($i->fresh()->seen_at)->not->toBeNull()->and($i->fresh()->seen_by)->toBe($admin->id)->and(DamageIssues::newCount())->toBe(0);
});

it('takes NEW off every issue at once with Mark all seen', function () {
    ($this->photo)('damaged')->assertOk();
    ($this->photo)('wet')->assertOk();
    $admin = User::where('email', 'admin@example.com')->firstOrFail()->assignRole('super_admin');
    $this->actingAs($admin);
    Filament::setCurrentPanel(Filament::getPanel('admin'));

    Livewire::test(ListInvoiceissues::class)->callAction('seenAll');
    expect(DamageIssues::newCount())->toBe(0);
});

it('has the big photo camera and the sharpness check in the Scan app', function () {
    $view = file_get_contents(resource_path('views/filament/scan/app.blade.php'));
    $cam = file_get_contents(resource_path('js/photo-camera.js'));
    expect($view)->toContain('window.dsPhotoCam.open')->toContain('sharp: true')
        ->and($cam)->toContain('dsSharpness')->toContain('pointsOfInterest')->toContain('torch')
        ->and(file_get_contents(resource_path('js/barcode-scanner.js')))->toContain('liveStream()');
});
