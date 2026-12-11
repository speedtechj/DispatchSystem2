<?php

use App\Filament\Dev\Pages\Maintenance;
use App\Models\Container;
use App\Models\Invoice;
use App\Models\User;
use App\Support\Manifest\FixColumns;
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
    $this->c = Container::query()->whereHas('invoices')->firstOrFail();
    $this->boxes = Invoice::where('container_id', $this->c->id)->orderBy('id')->take(2)->get();
    // the wrong import: the receiver name in Mobile No, the mobile in Boxtype
    foreach ($this->boxes as $b) {
        Invoice::whereKey($b->id)->update(['receiver_mobile_no' => $b->receiver_name, 'boxtype' => '0917000'.$b->id, 'is_verified' => true]);
    }
    [$a, $b] = $this->boxes->all();
    $this->csv = "Invoice No.;Receiver;Contact No.;Box Type\n"
        .ltrim($a->invoice, '0').";{$a->receiver_name};0917000{$a->id};JUMBO\n"   // Excel dropped the leading zeros
        ."{$b->invoice};{$b->receiver_name};0917000{$b->id};REGULAR\n"
        ."NOTHERE1;Someone;0917;REGULAR\n";
});

it('reads a CSV, guesses the columns and plans only the ticked columns', function () {
    $path = tempnam(sys_get_temp_dir(), 'm').'.csv';
    file_put_contents($path, $this->csv);
    $read = FixColumns::read($path, 'csv');
    $g = FixColumns::guess($read['headers']);
    expect($read['headers'])->toBe(['Invoice No.', 'Receiver', 'Contact No.', 'Box Type'])
        ->and($g['invoice'])->toBe(0)->and($g['receiver_mobile_no'])->toBe(2)->and($g['boxtype'])->toBe(3);

    $plan = FixColumns::plan($this->c, $read['rows'], 0, 1, ['receiver_mobile_no' => 2, 'boxtype' => 3]);
    expect($plan['change'])->toBe(2)->and($plan['extra'])->toBe(1);
});

it('fixes Mobile No and Boxtype from the Dev panel, keeps everything else, writes the Box history', function () {
    $this->artisan('dev:grant', ['email' => 'dev@example.com', '--new' => true])->assertSuccessful();
    Filament::setCurrentPanel(Filament::getPanel('dev'));
    $this->actingAs(User::where('email', 'dev@example.com')->firstOrFail());
    [$a, $b] = $this->boxes->all();

    Livewire::test(Maintenance::class)->assertSee('Fix columns from manifest')
        ->call('pickFixContainer', $this->c->id)
        ->set('fixFile', UploadedFile::fake()->createWithContent('manifest.csv', $this->csv))
        ->assertSet('fixInvoiceCol', 0)->assertSet('fixMap.boxtype', 3)->assertSet('fixOn.receiver_name', false)
        ->call('previewFix')->assertSee('2 will change')->assertSee('JUMBO')
        ->call('applyFix')->assertSee('✓ 2 boxes fixed');

    $a = $a->fresh();
    expect($a->receiver_mobile_no)->toBe('0917000'.$a->id)->and($a->boxtype)->toBe('JUMBO')
        ->and($a->is_verified)->toBeTrue()->and($b->fresh()->boxtype)->toBe('REGULAR')
        ->and(Invoice::where('invoice', 'NOTHERE1')->exists())->toBeFalse()
        ->and(\App\Models\Boxes\BoxEvent::where('invoice_id', $a->id)->where('title', 'like', 'Fixed from manifest%')->exists())->toBeTrue();
});
