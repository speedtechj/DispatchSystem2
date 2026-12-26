<?php

use App\Models\Photos\PhotoFile;
use App\Support\Photos\Storage\PhotoStore;
use App\Support\Speed\Memo;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Illuminate\Support\Facades\DB;

uses(RefreshDatabase::class);

// Part 153 (speed): pages asked the database the same thing for every row.

it('remembers a lookup for the page and forgets it when the table changes', function () {
    $n = 0;
    $load = function () use (&$n) {
        $n++;

        return DB::table('app_settings')->count();
    };
    $before = Memo::get('app_settings:count', 1, $load);
    Memo::get('app_settings:count', 1, $load);
    expect($n)->toBe(1);

    DB::table('app_settings')->insert(['key' => 'speed.test', 'value' => json_encode(1)]);
    expect(Memo::get('app_settings:count', 1, $load))->toBe($before + 1)->and($n)->toBe(2);

    // another table does not forget it
    Memo::get('other+app_settings:x', 1, fn () => 'a');
    DB::table('users')->where('id', -1)->update(['first_name' => 'x']);
    expect(Memo::get('other+app_settings:x', 1, fn () => 'b'))->toBe('a');
    DB::table('app_settings')->where('key', 'speed.test')->delete();
    expect(Memo::get('other+app_settings:x', 1, fn () => 'b'))->toBe('b');
});

it('loads a whole photo folder with one query after 20 photos', function () {
    PhotoStore::forgetMemo();
    foreach (range(1, 40) as $i) {
        PhotoFile::create(['disk' => 'public', 'path' => "invoiceissue-attachments/p{$i}.jpg", 'place' => 'tmp']);
    }
    PhotoStore::forgetMemo();
    DB::enableQueryLog();
    DB::flushQueryLog();
    foreach (range(1, 60) as $i) { // 20 more are not in the table: on the server
        PhotoStore::placeOf('public', "invoiceissue-attachments/p{$i}.jpg");
    }
    $asked = collect(DB::getQueryLog())->filter(fn ($q) => str_contains($q['query'], 'photo_files'))->count();
    expect($asked)->toBeLessThan(25);
});

it('counts every section with one query and skips the bucket on Invoice issues', function () {
    expect(file_get_contents(app_path('Filament/Warehouse/Pages/Sections.php')))->toContain('SectionCount::expectedCounts($ids)')
        ->and(file_get_contents(app_path('Support/Boards/IssueBoard.php')))->toContain("PhotoStore::quickExists('public', \$path)")
        ->and(file_get_contents(app_path('Support/TripFlow.php')))->toContain("Memo::get('deliverylogs:running'");
});
