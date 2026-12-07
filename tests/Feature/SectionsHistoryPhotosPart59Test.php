<?php

use App\Filament\Pages\BoxPhotoSettings;
use App\Filament\Pages\WarehouseSections;
use App\Filament\Scan\Pages\ScanApp;
use App\Filament\Warehouse\Pages\BoxHistory;
use App\Filament\Warehouse\Pages\LabelChecks as LabelChecksPage;
use App\Models\Boxes\BoxEvent;
use App\Models\Boxes\BoxLabelCheck;
use App\Models\Boxes\WhSection;
use App\Models\BoxPhoto;
use App\Models\Container;
use App\Models\Invoice;
use App\Models\PhotoSetting;
use App\Models\Tripinvoice;
use App\Models\User;
use App\Support\Boxes\BoxEvents;
use App\Support\Boxes\Sections;
use Database\Seeders\DemoSeeder;
use Filament\Facades\Filament;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Livewire\Livewire;

uses(RefreshDatabase::class);

beforeEach(function () {
    $this->seed(DemoSeeder::class);
    Sections::forget();
    BoxEvents::forget();
    $base = User::where('email', 'warehouse@example.com')->firstOrFail();
    $this->user = $base->replicate()->fill(['email' => 'p59-wh@example.com', 'first_name' => 'Mark']);
    $this->user->save();
    $this->wh = $this->user->warehouse_id;
    $mk = fn ($code, $name, $kind, $prov, $extra = []) => WhSection::create(['warehouse_id' => $this->wh, 'code' => $code, 'name' => $name, 'kind' => $kind, 'provinces' => $prov, 'color' => '#1d6fb8'] + $extra);
    $this->CB = $mk('CB', 'All area of Cebu', 'area', ['Cebu']);
    $this->Z = $mk('Z', 'All Zamboanga City', 'area', null, ['cities' => ['Zamboanga City · Zamboanga del Sur']]);
    $this->IL = $mk('IL', 'Iloilo area', 'area', ['Iloilo', 'Antique', 'Aklan', 'Capiz']);
    $this->X = $mk('X', 'Check address', 'check', null);

    $demo = Container::where('warehouse_id', $this->wh)->firstOrFail();
    $this->container = $demo->replicate()->fill(['container_no' => 'CNT0412', 'is_unloaded' => false, 'is_active' => true]);
    $this->container->save();
    $tpl = Invoice::where('container_id', $demo->id)->firstOrFail();
    $this->box = function (string $no, string $name, string $city, string $province) use ($tpl) {
        $b = $tpl->replicate()->fill(['invoice' => $no, 'container_id' => $this->container->id, 'receiver_name' => $name, 'receiver_mobile_no' => '0917'.crc32($name.$no),
            'receiver_province' => $province, 'receiver_city' => $city, 'is_verified' => false, 'is_assigned' => false, 'wh_is_assigned' => false, 'is_delivered' => false,
            'warehouse_id' => $this->wh, 'verified_by' => null, 'wh_section_id' => null, 'set_key' => null]);
        $b->save();

        return $b;
    };
});

function unload59($test)
{
    Filament::setCurrentPanel(Filament::getPanel('scan'));

    return Livewire::test(ScanApp::class)->call('open', 'unload')->call('pick', $test->container->id)->call('loadExtras');
}

it('Part 59: codes are typed by the user, 1 to 4 letters, never twice, and drawn smaller when long', function () {
    $admin = User::where('email', 'admin@example.com')->firstOrFail();
    $this->actingAs($admin);
    Filament::setCurrentPanel(Filament::getPanel('admin'));

    $page = Livewire::test(WarehouseSections::class)->set('warehouseId', $this->wh)
        ->set('newCode', '')->call('addRow')->assertHasErrors('newCode')
        ->set('newCode', 'cb')->call('addRow')->assertHasErrors('newCode')->assertSee('CB is already used by')
        ->set('newCode', 'dvo1')->set('newName', 'Davao city 1')->call('addRow')->assertHasNoErrors();
    expect(collect($page->get('rows'))->last()['code'])->toBe('DVO1');

    $page->set('rows.4.provinces', ['Davao del Sur'])->call('save')->assertHasNoErrors();
    expect(WhSection::where('warehouse_id', $this->wh)->where('code', 'DVO1')->exists())->toBeTrue();

    $page->set('rows.4.code', 'IL')->assertSee('IL is already used by')->call('save')->assertHasErrors();
    $page->set('rows.4.code', 'DAVAO')->call('save')->assertHasErrors();

    expect(Sections::codeSize('Z'))->toBe('is-len2')->and(Sections::codeSize('ILO'))->toBe('is-len3')->and(Sections::codeSize('DVO1'))->toBe('is-len4');
});

it('Part 59: Province and city in one warehouse, a city wins over its province, with Try an address', function () {
    Sections::setBy($this->wh, 'both');
    Sections::forget();
    $zc = ($this->box)('Z-1', 'Juan Cruz', 'Zamboanga City', 'Zamboanga del Sur');
    $pag = ($this->box)('Z-2', 'Ana Reyes', 'Pagadian', 'Zamboanga del Sur');
    $ceb = ($this->box)('C-1', 'Leo Tan', 'Mandaue', 'Cebu');
    expect(Sections::forInvoice($zc)?->code)->toBe('Z')
        ->and(Sections::forInvoice($pag)?->code)->toBe('X')
        ->and(Sections::forInvoice($ceb)?->code)->toBe('CB');

    // a province section for Zamboanga del Sur does not take Zamboanga City away from Z
    WhSection::create(['warehouse_id' => $this->wh, 'code' => 'ZS', 'name' => 'Zamboanga del Sur', 'kind' => 'area', 'provinces' => ['Zamboanga del Sur'], 'color' => '#1d6fb8']);
    Sections::forget();
    expect(Sections::forInvoice($zc)?->code)->toBe('Z')->and(Sections::forInvoice($pag)?->code)->toBe('ZS');

    $admin = User::where('email', 'admin@example.com')->firstOrFail();
    $this->actingAs($admin);
    Filament::setCurrentPanel(Filament::getPanel('admin'));
    Livewire::test(WarehouseSections::class)->set('warehouseId', $this->wh)->assertSet('by', 'both')
        ->set('tryCity', 'Zamboanga City')->set('tryProvince', 'Zamboanga del Sur')->assertSee('by its city')
        ->set('tryCity', 'Kalibo')->set('tryProvince', 'Aklan')->assertSee('Iloilo area')->assertSee('by its province');
});

it('Part 60: every scan writes Box history, shown in the Warehouse panel with who and where, and kept 1 year', function () {
    $b = ($this->box)('H-100', 'Juan Cruz', 'Mandaue', 'Cebu');
    $this->actingAs($this->user);
    unload59($this)->call('scan', 'H-100')->assertSet('status', 'success')->call('dismiss')
        ->call('scan', 'H-100');
    unload59($this)->call('scan', 'NOPE-9');

    $ev = BoxEvent::where('invoice_id', $b->id)->orderBy('id')->get();
    expect($ev)->toHaveCount(2)
        ->and($ev[0]->step)->toBe('unload')->and($ev[0]->result)->toBe('ok')->and($ev[0]->title)->toBe('Unloaded')
        ->and($ev[0]->detail)->toContain('Section CB')->and($ev[0]->user_id)->toBe($this->user->id)
        ->and($ev[0]->ref_type)->toBe('container')->and($ev[0]->ref_id)->toBe($this->container->id)
        ->and($ev[1]->result)->not->toBe('ok')
        ->and(BoxEvent::where('code', 'NOPE-9')->where('result', 'bad')->exists())->toBeTrue();

    // office: put on a trip and taken off again, written by the model hooks
    $trip = \App\Models\Deliverylog::create(['trip_day' => 1, 'eta' => today()->addDay(), 'departure_date' => today(), 'logistichub_id' => $this->user->logistichub_id,
        'assigned_to' => $this->user->logistichub_id, 'user_id' => $this->user->id, 'made_by' => 'manual']);
    $ti = Tripinvoice::create(['invoice_id' => $b->id, 'invoice' => $b->invoice, 'deliverylog_id' => $trip->id, 'logistichub_id' => $this->user->logistichub_id]);
    $ti->delete();
    expect(BoxEvent::where('invoice_id', $b->id)->where('step', 'trip')->pluck('title')->all())->toHaveCount(2);

    Filament::setCurrentPanel(Filament::getPanel('warehouse'));
    $this->get(BoxHistory::getUrl(['code' => 'H-100']))->assertOk()->assertSee('Unloaded')->assertSee('Mark')->assertSee('Container CNT0412')->assertSee('Taken off');
    Livewire::test(BoxHistory::class, ['code' => 'H-100'])->call('setFilter', 'problem')->assertSee('Taken off')->assertDontSee('Section CB · All area of Cebu')
        ->call('select', 0)->assertSee('Kept until');

    // another warehouse does not see it
    $other = User::where('email', 'warehouse@example.com')->firstOrFail()->replicate()->fill(['email' => 'p59-other@example.com']);
    $other->warehouse_id = \App\Models\Warehouse::create(['name' => 'Tarlac WH', 'address' => 'x', 'city' => 'Tarlac City', 'province' => 'Tarlac', 'zip_code' => '2300', 'mobile_number' => '0917', 'email' => 'tw@example.com', 'user_id' => $this->user->id])->id;
    $other->save();
    $this->actingAs($other);
    Livewire::test(BoxHistory::class, ['code' => 'H-100'])->assertSee('No box H-100 here');

    // kept a year
    BoxEvent::where('invoice_id', $b->id)->limit(1)->update(['created_at' => now()->subDays(400)]);
    $this->artisan('box-history:prune')->assertSuccessful();
    expect(BoxEvent::where('invoice_id', $b->id)->where('created_at', '<', now()->subYear())->exists())->toBeFalse();
});

it('Part 61: Box says different sends the box and its set to Check address, and the office uses the box address', function () {
    $b1 = ($this->box)('L-1', 'Juan Cruz', 'Mandaue', 'Cebu');
    $b2 = ($this->box)('L-1', 'Juan Cruz', 'Mandaue', 'Cebu');
    $this->actingAs($this->user);
    $scan = unload59($this)->call('scan', 'L-1');
    if ($scan->get('status') === 'which') {
        $scan->call('chooseBox', $b1->id);
    }
    $scan->assertSet('status', 'success')->assertSee('Box says different')->assertSee('Mandaue, Cebu');
    $scan->call('openLabel')->assertSet('labelOpen', true)
        ->call('saveLabel')->assertHasErrors('labelCity')
        ->set('labelCity', 'Iloilo City')->set('labelProvince', 'Iloilo')->call('saveLabel')->assertHasNoErrors()
        ->assertSet('labelOpen', false)->assertSet('route.code', 'X');

    $c = BoxLabelCheck::sole();
    expect($c->kind)->toBe('place')->and($c->boxes)->toBe(2)->and($c->box_province)->toBe('Iloilo')
        ->and(Invoice::whereIn('id', [$b1->id, $b2->id])->pluck('wh_section_id')->unique()->all())->toBe([$this->X->id])
        ->and(BoxEvent::where('step', 'label')->count())->toBe(2);

    Filament::setCurrentPanel(Filament::getPanel('warehouse'));
    $this->get(LabelChecksPage::getUrl())->assertOk()->assertSee('L-1')->assertSee('Iloilo City, Iloilo');
    Livewire::test(LabelChecksPage::class)->call('useBox', $c->id);
    expect($c->fresh()->status)->toBe('fixed')
        ->and(Invoice::whereIn('id', [$b1->id, $b2->id])->pluck('receiver_province')->unique()->all())->toBe(['Iloilo'])
        ->and(Invoice::whereIn('id', [$b1->id, $b2->id])->pluck('wh_section_id')->unique()->all())->toBe([$this->IL->id])
        ->and(BoxEvent::where('invoice_id', $b1->id)->where('step', 'address')->exists())->toBeTrue();
});

it('Part 61: a required photo stops the next scan until a photo of the box is taken (more are fine)', function () {
    ($this->box)('P-1', 'Ana Reyes', 'Mandaue', 'Cebu');
    ($this->box)('P-2', 'Leo Tan', 'Mandaue', 'Cebu');
    $admin = User::where('email', 'admin@example.com')->firstOrFail();
    $this->actingAs($admin);
    Filament::setCurrentPanel(Filament::getPanel('admin'));
    Livewire::test(BoxPhotoSettings::class)->set('places.unload', true)->set('required.unload', true)->call('save');
    expect(PhotoSetting::query()->first()->requires('unload'))->toBeTrue();

    $this->actingAs($this->user);
    $p1 = Invoice::where('invoice', 'P-1')->sole();
    $scan = unload59($this)->call('scan', 'P-1')->assertSet('needPhoto', $p1->id)->assertSee('A photo of this box is required');
    $scan->call('scan', 'P-2')->assertSet('invoiceId', $p1->id)->assertSet('photoNag', 1)
        ->call('dismiss')->assertSet('invoiceId', $p1->id);
    $scan->call('photoQueued', $p1->id)->assertSet('needPhoto', null)
        ->call('scan', 'P-2')->assertSet('status', 'success');
    expect(Invoice::where('invoice', 'P-2')->value('is_verified'))->toBeTruthy();

    // a photo in the database is as good as one queued on the phone
    $p2 = Invoice::where('invoice', 'P-2')->sole();
    $scan->assertSet('needPhoto', $p2->id);
    BoxPhoto::create(['invoice_id' => $p2->id, 'invoice' => 'P-2', 'step' => 'unload', 'path' => 'x.jpg', 'size' => 1, 'user_id' => $this->user->id, 'taken_at' => now()]);
    $scan->call('dismiss')->assertSet('status', null);
    expect(BoxEvent::where('invoice_id', $p2->id)->where('step', 'photo')->exists())->toBeTrue();
});
