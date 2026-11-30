#!/usr/bin/env bash
# Dispatch System — Part 48 · ayusin ang test (302 redirect). Isang file lang: tests/Feature/CountsPart48Test.php
#   cd ~/Desktop/Project/DispatchSystem
#   bash ~/Desktop/Project/part48a-fix-tests.sh
set -euo pipefail
[ -f artisan ] || { echo "Run this from inside your DispatchSystem project folder."; exit 1; }
cp tests/Feature/CountsPart48Test.php "../CountsPart48Test.backup-$(date +%Y%m%d-%H%M%S).php" 2>/dev/null || true
cat > tests/Feature/CountsPart48Test.php <<'DISPATCH_END'
<?php

use App\Filament\Company\Pages\BoxCounts;
use App\Filament\Pages\HubCounts as HubCountsPage;
use App\Filament\Pages\HubCountSettings;
use App\Filament\Pages\SectionCounts as AdminSectionCounts;
use App\Filament\Scan\Pages\ScanApp;
use App\Models\Boxes\CountFlag;
use App\Models\Boxes\HubCount;
use App\Models\Boxes\WhCount;
use App\Models\Boxes\WhSection;
use App\Models\Deliverylog;
use App\Models\Invoice;
use App\Models\Logistichub;
use App\Models\Tripinvoice;
use App\Models\User;
use App\Support\Boxes\CountExport;
use App\Support\Boxes\CountFlags;
use App\Support\Boxes\SectionCount;
use App\Support\Boxes\SectionCounts;
use App\Support\Boxes\Sections;
use App\Support\Hubs\HubCounts;
use App\Support\ScanModes;
use Database\Seeders\DemoSeeder;
use Filament\Facades\Filament;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Livewire\Livewire;

uses(RefreshDatabase::class);

/** The Excel download as this user, straight through the controller (no browser session needed). */
function exportAs(User $u, string $what, array $query = []): int
{
    test()->actingAs($u);
    $req = \Illuminate\Http\Request::create('/counts/export/'.$what, 'GET', $query);
    $req->setUserResolver(fn () => $u);
    try {
        return app(\App\Http\Controllers\CountExportController::class)->download($req, $what)->getStatusCode();
    } catch (\Symfony\Component\HttpKernel\Exception\HttpExceptionInterface $e) {
        return $e->getStatusCode();
    }
}

beforeEach(function () {
    $this->seed(DemoSeeder::class);
    Sections::forget();
    $this->admin = User::where('email', 'admin@example.com')->firstOrFail();
    $this->wh = User::where('email', 'warehouse@example.com')->firstOrFail();
    $this->co = User::where('email', 'company@example.com')->firstOrFail();
    $this->cebu = Logistichub::findOrFail($this->co->logistichub_id);
    $whId = $this->wh->warehouse_id;
    $this->A = WhSection::create(['warehouse_id' => $whId, 'code' => 'A', 'name' => 'Cebu', 'kind' => 'area', 'provinces' => ['Cebu']]);
    $this->B = WhSection::create(['warehouse_id' => $whId, 'code' => 'B', 'name' => 'Bohol', 'kind' => 'area', 'provinces' => ['Bohol']]);
    $tpl = Invoice::firstOrFail();
    $this->mk = fn ($no, $sec = null, array $more = []) => tap($tpl->replicate()->fill($more + ['invoice' => $no, 'is_verified' => true, 'is_delivered' => false, 'is_assigned' => false, 'warehouse_id' => $whId, 'wh_section_id' => $sec, 'set_key' => null]))->save();
    $this->trip = Deliverylog::firstOrFail();
});

it('saves what the phone warned about while counting a section, and the office fixes it', function () {
    $a1 = ($this->mk)('P48-1', $this->A->id);
    ($this->mk)('P48-2', $this->A->id);
    $del = ($this->mk)('P48-3', $this->A->id, ['is_delivered' => true]);
    Tripinvoice::create(['invoice' => 'P48-3', 'invoice_id' => $del->id, 'deliverylog_id' => $this->trip->id, 'logistichub_id' => $this->trip->logistichub_id, 'is_loaded' => true, 'is_delivered' => true, 'delivered_at' => now()]);
    $loose = ($this->mk)('P48-4');

    $this->actingAs($this->wh);
    $c = SectionCount::open($this->A);
    expect(SectionCount::scan($c, 'P48-1', $this->wh->warehouse_id)['status'])->toBe('success')
        ->and(SectionCount::scan($c, 'P48-3', $this->wh->warehouse_id)['message'])->toContain('Saved for the office')
        ->and(SectionCount::scan($c, 'NOPE-9', $this->wh->warehouse_id)['status'])->toBe('danger');
    SectionCount::finish($c);

    expect(CountFlag::where('count_id', $c->id)->pluck('kind')->sort()->values()->all())->toBe(['delivered', 'missing', 'unknown'])
        ->and(CountFlag::where('kind', 'missing')->value('code'))->toBe('P48-2');

    // the office: undo the delivery, and put the box that was counted nowhere in a section
    Filament::setCurrentPanel(Filament::getPanel('admin'));
    $this->actingAs($this->admin);
    expect(AdminSectionCounts::canAccess())->toBeTrue();
    $flag = CountFlag::where('kind', 'delivered')->firstOrFail();
    Livewire::test(AdminSectionCounts::class, ['warehouse' => $this->wh->warehouse_id])
        ->assertSee('P48-3')->assertSee('Delivered pero nandito')
        ->call('fix', $flag->id, 'undo');
    expect($flag->fresh()->resolved_at)->not->toBeNull()->and($del->fresh()->is_delivered)->toBeFalsy();

    expect(SectionCounts::nowhere($this->wh->warehouse_id, today())->pluck('invoice'))->toContain('P48-4')->not->toContain('P48-1');
    Livewire::test(AdminSectionCounts::class, ['warehouse' => $this->wh->warehouse_id])->set('show', 'nowhere')->assertSee('P48-4')
        ->set('foundSection', $this->B->id)->call('fixNowhere', $loose->id, 'found');
    expect($loose->fresh()->wh_section_id)->toBe($this->B->id)
        ->and(SectionCounts::nowhere($this->wh->warehouse_id, today())->pluck('invoice'))->not->toContain('P48-4');

    $x = CountExport::count(WhCount::sole());
    expect(is_file(CountExport::write($x['sheets'])))->toBeTrue();
    expect(exportAs($this->admin, 'day', ['warehouse' => $this->wh->warehouse_id]))->toBe(200);
});

it('lets a hub count its boxes only when its setting is on, and never blocks delivery', function () {
    $boxes = collect(['H48-1', 'H48-2', 'H48-3'])->map(function ($no) {
        $b = ($this->mk)($no);
        Tripinvoice::create(['invoice' => $no, 'invoice_id' => $b->id, 'deliverylog_id' => $this->trip->id, 'logistichub_id' => $this->cebu->id, 'is_loaded' => true, 'hub_assigned' => false, 'loaded_at' => now()->subDays(10)]);

        return $b;
    });

    $this->cebu->forceFill(['count_mode' => 'off'])->save();
    expect(ScanModes::for($this->co))->not->toHaveKey('hub_count');

    $this->cebu->forceFill(['count_mode' => 'scheduled', 'count_every' => 'week', 'count_day' => today()->isoWeekday(), 'count_days' => null, 'count_grace' => 0])->save();
    expect(ScanModes::for($this->co))->toHaveKey('hub_count')
        ->and(HubCounts::status($this->cebu->fresh())['state'])->toBe('due');

    Filament::setCurrentPanel(Filament::getPanel('scan'));
    $this->actingAs($this->co);
    Livewire::test(ScanApp::class)->call('open', 'hub_count')
        ->call('scan', 'H48-1')->assertSet('status', 'success')
        ->call('dismiss')->call('scan', 'H48-2')->call('dismiss')->call('scan', 'ZZ-0')->assertSet('status', 'danger')
        ->call('dismiss')->call('finish')->assertSee('1 missing: H48-3')->assertSee('saved for the office')
        ->call('closeCount');

    $c = HubCount::sole();
    expect($c->finished_at)->not->toBeNull()->and($c->found)->toBe(2)->and($c->missing)->toBe(1)
        ->and(HubCounts::status($this->cebu->fresh())['state'])->toBe('done')
        ->and(CountFlag::where('count_type', 'hub')->pluck('kind')->sort()->values()->all())->toBe(['missing', 'unknown']);

    Filament::setCurrentPanel(Filament::getPanel('company'));
    expect(BoxCounts::canAccess())->toBeTrue();
    Livewire::test(BoxCounts::class)->assertSee('Tapos ang bilangan')->call('pick', $c->id)->assertSee('H48-3');
    expect(exportAs($this->co, 'hub', ['id' => $c->id]))->toBe(200)
        ->and(exportAs($this->co, 'hubs'))->toBe(403);
});

it('reminds an overdue hub once a day, and the admin sets each hub', function () {
    $this->cebu->forceFill(['count_mode' => 'scheduled', 'count_every' => 'week', 'count_day' => today()->subDays(3)->isoWeekday(), 'count_grace' => 1])->save();
    expect(HubCounts::status($this->cebu->fresh())['state'])->toBe('overdue')
        ->and(HubCounts::remind())->toBe(1)->and(HubCounts::remind())->toBe(0);

    Filament::setCurrentPanel(Filament::getPanel('admin'));
    $this->actingAs($this->admin);
    expect(HubCountsPage::canAccess())->toBeTrue();
    Livewire::test(HubCountsPage::class)->assertSee($this->cebu->hub_name)->assertSee('Overdue');
    Livewire::test(HubCountSettings::class)->call('setMode', $this->cebu->id, 'optional')->call('save')
        ->call('toggleCutover');
    expect($this->cebu->fresh()->count_mode)->toBe('optional')->and(HubCounts::cutoverOn())->toBeTrue()
        ->and(HubCounts::kindFor($this->cebu->fresh()))->toBe('cutover');
    expect(exportAs($this->admin, 'hubs'))->toBe(200);
});
DISPATCH_END
php artisan test --filter=CountsPart48 || echo "Some tests failed — send the red text for help."
