<?php

use App\Models\User;
use Database\Seeders\DemoSeeder;
use Illuminate\Foundation\Testing\RefreshDatabase;

uses(RefreshDatabase::class);

/** Part 133 (boards 162c, 162d): the 3D splash while the Scan app / Driver app opens, and the iPhone opening pictures. */
it('draws the moving splash for each app: crane for Scan, truck for Driver', function () {
    $this->seed(DemoSeeder::class);
    $scan = view('pwa.splash', ['panel' => 'scan', 'name' => 'Scan', 'version' => '1'])->render();
    $driver = view('pwa.splash', ['panel' => 'delivery', 'name' => 'Driver', 'version' => '1'])->render();
    expect($scan)->toContain('id="ds-splash"')->toContain('Scan app')->toContain('class="hook"')
        ->and($driver)->toContain('Driver app')->toContain('class="truck"')
        ->and($scan)->toContain('setTimeout(gone, 4000)');
});

it('links an iPhone opening picture only when its file is there', function () {
    @mkdir(public_path('img/splash'), 0775, true);
    $f = public_path('img/splash/scan-393x852@3.png');
    $had = is_file($f);
    if (! $had) {
        file_put_contents($f, 'x');
    }
    $head = view('pwa.head', ['panel' => 'scan', 'name' => 'Scan', 'version' => '1'])->render();
    expect($head)->toContain('apple-touch-startup-image')->toContain('scan-393x852@3.png');
    if (! $had) {
        unlink($f);
    }
});

it('Part 135: the splash shows first, once per opening (not again after Login)', function () {
    $scan = view('pwa.splash', ['panel' => 'scan', 'name' => 'Scan', 'version' => '1'])->render();
    expect($scan)->toContain("sessionStorage.getItem(key)")->toContain("'ds-splash-scan'")->not->toContain('.3s forwards');
});
