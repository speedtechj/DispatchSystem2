<?php

use App\Models\Boxes\WhSection;
use App\Models\Invoice;
use App\Support\Boxes\SectionCount;
use Database\Seeders\DemoSeeder;
use Illuminate\Foundation\Testing\RefreshDatabase;

uses(RefreshDatabase::class);

/** Part 130 (speed): the section count list counts every section in one question, the same numbers as before. */
it('counts the boxes of many sections at once, the same as one by one', function () {
    $this->seed(DemoSeeder::class);
    $wh = (int) Invoice::whereNotNull('warehouse_id')->value('warehouse_id');
    $a = WhSection::create(['warehouse_id' => $wh, 'code' => 'SPA', 'name' => 'A', 'kind' => 'area', 'provinces' => []]);
    $b = WhSection::create(['warehouse_id' => $wh, 'code' => 'SPB', 'name' => 'B', 'kind' => 'area', 'provinces' => []]);
    $ids = Invoice::where('is_delivered', false)->orderBy('id')->take(5)->pluck('id');
    Invoice::whereIn('id', $ids->take(3))->update(['wh_section_id' => $a->id, 'is_verified' => true]);
    Invoice::whereIn('id', $ids->slice(3))->update(['wh_section_id' => $b->id, 'is_verified' => true]);

    $many = SectionCount::expectedCounts([$a->id, $b->id]);
    expect($many[$a->id] ?? 0)->toBe(SectionCount::expected($a)->count())
        ->and($many[$b->id] ?? 0)->toBe(SectionCount::expected($b)->count());
});
