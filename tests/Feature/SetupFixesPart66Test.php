<?php

use App\Filament\Dev\Pages\SetupGuide as SetupGuidePage;
use App\Models\Boxes\WhSection;
use App\Models\Logistichub;
use App\Models\User;
use App\Support\Dev\SetupFixes;
use App\Support\Dev\SetupGuide;
use Database\Seeders\DemoSeeder;
use Filament\Facades\Filament;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Illuminate\Support\Facades\DB;
use Livewire\Livewire;

uses(RefreshDatabase::class);

beforeEach(function () {
    $this->seed(DemoSeeder::class);
    $this->admin = User::where('email', 'admin@example.com')->firstOrFail();
    $this->artisan('dev:grant', ['email' => 'dev@example.com', '--new' => true])->assertSuccessful();
    $this->dev = User::where('email', 'dev@example.com')->firstOrFail();

    // things set up wrong
    $wh = $this->admin->warehouse_id;
    WhSection::create(['warehouse_id' => $wh, 'code' => 'B', 'name' => 'Leyte', 'kind' => 'area', 'provinces' => ['Leyte']]);
    $this->c = WhSection::create(['warehouse_id' => $wh, 'code' => 'C', 'name' => 'Samar', 'kind' => 'area', 'provinces' => ['Samar', 'Leyte']]);
    $this->main = Logistichub::where('is_company', false)->firstOrFail();
    User::where('email', 'company@example.com')->update(['logistichub_id' => $this->main->id]);
    $this->truck = DB::table('trucks')->where('is_active', true)->first();
    DB::table('truckcrews')->where('truck_id', $this->truck->id)->delete();
    DB::table('boxissues')->where('issue_type', 'like', '%amag%')->update(['issue_type' => 'Broken box']);
    SetupGuide::results(true);
});

it('lists the fixes: by itself, or with a choice', function () {
    $items = SetupFixes::items()->keyBy('id');
    $sec = $items->first(fn ($i) => str_starts_with($i['id'], 'secdup:'));
    expect($items->has('damaged'))->toBeTrue()->and($items['damaged']['kind'])->toBe('auto')
        ->and($items['truck:'.$this->truck->id]['kind'])->toBe('pick')->and($items['truck:'.$this->truck->id]['options'])->toHaveKey('off')
        ->and($sec['options'])->toContain('B')->toContain('C')
        ->and($items->first(fn ($i) => str_starts_with($i['id'], 'co:')))->not->toBeNull();
});

it('fixes from the Setup guide, and does the saved fixes again after a Database refresh', function () {
    Filament::setCurrentPanel(Filament::getPanel('dev'));
    $this->actingAs($this->dev);
    $driver = User::whereHas('panelcategory', fn ($q) => $q->where('code', 'drv'))->firstOrFail();
    $co = SetupFixes::items()->first(fn ($i) => str_starts_with($i['id'], 'co:'));
    $hub = array_key_first($co['options']);
    $sec = SetupFixes::items()->first(fn ($i) => str_starts_with($i['id'], 'secdup:'));
    $keepB = array_search('B', $sec['options'], true);

    $page = Livewire::test(SetupGuidePage::class)->set('tab', 'bad')->assertSee('Fix for me')->assertSee('need your choice')
        ->call('fixOne', 'truck:'.$this->truck->id)->assertNotified('Choose first, or it is fixed already')
        ->set('choices.truck:'.$this->truck->id, (string) $driver->id)->call('fixOne', 'truck:'.$this->truck->id)
        ->set('choices.'.$co['id'], $hub)->call('fixOne', $co['id'])
        ->set('choices.'.$sec['id'], $keepB)->call('fixOne', $sec['id']);
    Livewire::test(SetupGuidePage::class)->set('tab', 'miss')->call('fixAll');

    expect(DB::table('truckcrews')->where('truck_id', $this->truck->id)->value('crew'))->toBe($driver->id)
        ->and(User::where('email', 'company@example.com')->value('logistichub_id'))->toBe((int) $hub)
        ->and($this->c->fresh()->provinces)->toBe(['Samar'])
        ->and(DB::table('boxissues')->where('issue_type', 'Damaged box')->exists())->toBeTrue()
        ->and(SetupGuide::problems('bad')->pluck('t')->join('|'))->not->toContain('Truck na walang crew')->not->toContain('(co): naka-hub');

    // the refresh brings the old users and trucks back
    DB::table('truckcrews')->where('truck_id', $this->truck->id)->delete();
    User::where('email', 'company@example.com')->update(['logistichub_id' => $this->main->id]);
    DB::table('boxissues')->where('issue_type', 'Damaged box')->delete();
    expect(SetupFixes::reapply())->toBeGreaterThanOrEqual(3)
        ->and(DB::table('truckcrews')->where('truck_id', $this->truck->id)->value('crew'))->toBe($driver->id)
        ->and(User::where('email', 'company@example.com')->value('logistichub_id'))->toBe((int) $hub)
        ->and(DB::table('boxissues')->where('issue_type', 'Damaged box')->exists())->toBeTrue();
});
