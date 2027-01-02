<?php

use App\Filament\Pages\WarehouseSections;
use App\Models\Boxes\WhSection;
use App\Models\User;
use Database\Seeders\DemoSeeder;
use Filament\Facades\Filament;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Livewire\Livewire;

uses(RefreshDatabase::class);

/** Part 166b: removing a section in the middle keeps every other section with its own name, hub and provinces. */
it('removes one section and leaves the others as they were', function () {
    $this->seed(DemoSeeder::class);
    $wh = (int) User::where('email', 'warehouse@example.com')->value('warehouse_id');
    WhSection::where('warehouse_id', $wh)->delete();
    foreach ([['QA', 'Alpha', ['Abra']], ['QB', 'Bravo', ['Cebu']], ['QC', 'Charlie', ['Iloilo']], ['QD', 'Delta', ['Davao del Sur']]] as $n => [$c, $name, $pr]) {
        WhSection::create(['warehouse_id' => $wh, 'code' => $c, 'name' => $name, 'kind' => 'area', 'provinces' => $pr, 'sort' => $n]);
    }
    $this->actingAs(User::where('email', 'admin@example.com')->firstOrFail());
    Filament::setCurrentPanel(Filament::getPanel('admin'));

    $page = Livewire::test(WarehouseSections::class)->set('warehouseId', $wh);
    $i = collect($page->get('rows'))->search(fn ($r) => $r['code'] === 'QB');
    $page->call('removeRow', $i);
    // nothing moves: every row keeps its place, the removed one is only hidden until Save
    expect(collect($page->get('rows'))->pluck('code')->all())->toBe(['QA', 'QB', 'QC', 'QD'])
        ->and($page->get("rows.$i.gone"))->toBeTrue()
        ->and($page->get('rows.'.($i + 1).'.name'))->toBe('Charlie');
    $page->assertDontSeeHtml('>QB</b>')->assertSeeHtml('>QC</b>')->assertSee('Remove section');
    $page->call('save')->assertHasNoErrors();
    expect(collect($page->get('rows'))->pluck('code')->all())->toBe(['QA', 'QC', 'QD']);

    $saved = WhSection::where('warehouse_id', $wh)->orderBy('sort')->get()->map(fn ($s) => [$s->code, $s->name, array_values((array) $s->provinces)])->all();
    expect($saved)->toBe([['QA', 'Alpha', ['Abra']], ['QC', 'Charlie', ['Iloilo']], ['QD', 'Delta', ['Davao del Sur']]]);
});
