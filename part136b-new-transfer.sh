#!/usr/bin/env bash
#
# Dispatch System — Part 136b: New warehouse transfer page
# Only the files changed in this step; the rest of your project is left as it is.
#
#   cd /var/www/vhosts/icargoxpress.net/wmsv2.icargoxpress.net   (or your project folder)
#   bash part136b-new-transfer.sh

set -euo pipefail
[ -f artisan ] || { echo "Run this from inside your DispatchSystem project folder (the one with 'artisan')."; exit 1; }

STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP="../DispatchSystem-backup-$STAMP.tar.gz"
echo "▶ Backing up the project to $BACKUP"
tar -czf "$BACKUP" --exclude=vendor --exclude=node_modules --exclude=storage/logs .

echo "▶ Writing 6 files"

# ---------------------------------------------------------------- app/Filament/Warehouse/Resources/Whdeliverylogs/Pages/CreateWhdeliverylog.php
mkdir -p 'app/Filament/Warehouse/Resources/Whdeliverylogs/Pages'
cat > 'app/Filament/Warehouse/Resources/Whdeliverylogs/Pages/CreateWhdeliverylog.php' <<'DISPATCH_FILE_END_0'
<?php

namespace App\Filament\Warehouse\Resources\Whdeliverylogs\Pages;

use App\Filament\Warehouse\Resources\Whdeliverylogs\WhdeliverylogResource;
use Filament\Resources\Pages\CreateRecord;
use Illuminate\Support\Facades\Auth;

class CreateWhdeliverylog extends CreateRecord
{
    protected static string $resource = WhdeliverylogResource::class;

    // Part 136 (board 163d)
    protected static ?string $title = 'New warehouse transfer';

    protected static ?string $breadcrumb = 'New';

    protected function getCreateFormAction(): \Filament\Actions\Action
    {
        return parent::getCreateFormAction()->label('Create transfer');
    }
    protected function mutateFormDataBeforeCreate(array $data): array
    {

        $data['user_id'] = Auth::id();
        // Part 136: the office (no warehouse) picks where the truck leaves from
        $data['user_whid'] = Auth::user()->warehouse_id ?: ($data['user_whid'] ?? null);

        return $data;

    }
    protected function getRedirectUrl(): string
    {
        return $this->getResource()::getUrl('index');
    }
}
DISPATCH_FILE_END_0

# ---------------------------------------------------------------- app/Filament/Warehouse/Resources/Whdeliverylogs/Schemas/WhdeliverylogForm.php
mkdir -p 'app/Filament/Warehouse/Resources/Whdeliverylogs/Schemas'
cat > 'app/Filament/Warehouse/Resources/Whdeliverylogs/Schemas/WhdeliverylogForm.php' <<'DISPATCH_FILE_END_1'
<?php

namespace App\Filament\Warehouse\Resources\Whdeliverylogs\Schemas;

use App\Models\Truck;
use Filament\Forms\Components\DatePicker;
use Filament\Forms\Components\Select;
use Filament\Forms\Components\TextInput;
use Filament\Forms\Components\Toggle;
use Filament\Forms\Components\ToggleButtons;
use Filament\Schemas\Components\Utilities\Get;
use App\Models\Warehouse;
use App\Support\Hubs\HubBoxes;
use Filament\Schemas\Schema;
use Filament\Schemas\Components\Grid;
use Filament\Schemas\Components\Group;
use Filament\Schemas\Components\Section;
use Filament\Schemas\Components\View;
use Filament\Schemas\Components\Utilities\Set;
use Filament\Forms\Components\ViewField;
use App\Support\Transfers\TransferPlan;
use Illuminate\Support\Carbon;
use Illuminate\Database\Eloquent\Builder;
use Illuminate\Support\Facades\Auth;

class WhdeliverylogForm
{
    public static function configure(Schema $schema): Schema
    {
        // Part 136 (board 163d): New warehouse transfer: 1 where the boxes go (cards), 2 truck and dates, and a summary
        return $schema
            ->components([
                Grid::make(['default' => 1, 'lg' => 3])->columnSpanFull()->schema([
                    Group::make([
                        Section::make('Where are the boxes going?')
                            ->description('Other warehouses · most boxes first · boxes on the floor here, not on a trip')
                            ->schema([
                                // an account with no warehouse (the office) picks where the truck leaves from
                                Select::make('user_whid')
                                    ->label('From warehouse')
                                    ->options(fn () => Warehouse::query()->orderBy('name')->pluck('name', 'id'))
                                    ->visible(fn () => ! Auth::user()?->warehouse_id)
                                    ->required(fn () => ! Auth::user()?->warehouse_id)
                                    ->live(),
                                ViewField::make('warehouse_id')
                                    ->hiddenLabel()
                                    ->view('filament.transfers.pick-warehouse')
                                    ->viewData(fn (Get $get) => ['plan' => static::plan(static::from($get)),
                                        'here' => Auth::user()?->warehouse_id ? Warehouse::whereKey(Auth::user()->warehouse_id)->value('name') : null])
                                    ->in(fn (Get $get) => collect(static::plan(static::from($get)))->pluck('id')->all())
                                    ->validationMessages(['required' => 'Pick the warehouse the boxes go to.', 'in' => 'Pick another warehouse: a truck cannot go to its own warehouse.'])
                                    ->live()
                                    ->afterStateUpdated(function ($state, Get $get, Set $set) {
                                        $w = collect(static::plan(static::from($get)))->firstWhere('id', (int) $state);
                                        if ($w && blank($get('delivery_date'))) {
                                            $set('delivery_date', Carbon::parse($get('departure_date') ?: today())->addDays($w['days'])->toDateString());
                                        }
                                    })
                                    ->required(),
                            ]),
                        Section::make('Truck and dates')->columns(['default' => 1, 'md' => 3])->schema([
                            Select::make('truck_id')
                                ->searchable()
                                ->preload()
                                ->options(fn ($record) => \App\Support\Rentals::usable(Truck::query()
                                    ->where('is_assigned', 0)
                                    ->where('logistichub_id', '=', Auth::user()->logistichub_id)
                                    ->where('is_active', 1))
                                    ->pluck('plate_no', 'id')
                                    // Part 97: the trip's own truck is in use (assigned), so it was missing here and showed as its number
                                    ->union($record?->truck_id ? Truck::whereKey($record->truck_id)->pluck('plate_no', 'id') : []))
                                ->getOptionLabelUsing(fn ($value) => Truck::whereKey($value)->value('plate_no') ?? $value)
                                ->label('Truck')
                                ->helperText('Free trucks of your warehouse')
                                ->live()
                                ->required(),
                            DatePicker::make('departure_date')
                                ->native()
                                ->default(fn () => today()->toDateString())
                                ->live()
                                ->required(),
                            DatePicker::make('delivery_date')
                                ->native()
                                ->helperText(function (Get $get) {
                                    $w = collect(static::plan(static::from($get)))->firstWhere('id', (int) $get('warehouse_id'));

                                    return $w ? 'Trips to '.$w['name'].' usually take '.$w['days'].' '.($w['days'] === 1 ? 'day' : 'days') : null;
                                })
                                ->live()
                                ->required(),
                        ]),
                    ])->columnSpan(['lg' => 2]),
                    View::make('filament.transfers.new-summary')->columnSpan(['lg' => 1])->viewData(function (Get $get) {
                        $w = collect(static::plan(static::from($get)))->firstWhere('id', (int) $get('warehouse_id'));
                        $fmt = fn ($d) => $d ? Carbon::parse($d)->format('M j') : null;

                        return [
                            'from' => static::from($get) ? Warehouse::whereKey(static::from($get))->value('name') : null,
                            'to' => $w['name'] ?? null,
                            'truck' => $get('truck_id') ? Truck::whereKey($get('truck_id'))->value('plate_no') : null,
                            'leaves' => $fmt($get('departure_date')), 'arrives' => $fmt($get('delivery_date')),
                            'waiting' => $w ? number_format($w['boxes']).' '.($w['boxes'] === 1 ? 'box' : 'boxes').($w['sections'] ? ' · '.collect($w['sections'])->map(fn ($x) => $x['code'].' '.$x['n'])->implode(', ') : '') : null,
                        ];
                    }),
                ]),
            ]);
    }

    /** Part 136: the warehouse the truck leaves from: the account's, or the one picked (office). */
    public static function from(?Get $get = null): ?int
    {
        return Auth::user()?->warehouse_id ?: ($get && $get('user_whid') ? (int) $get('user_whid') : null);
    }

    /** @var array<string, array> */
    protected static array $plans = [];

    public static function plan(?int $from): array
    {
        return static::$plans[spl_object_id(app()).':'.(int) $from] ??= TransferPlan::destinations($from); // once per request
    }

    /** Part 134: "Tarlac warehouse · 37" for each other warehouse, most boxes first. */
    public static function warehouseChoices(): array
    {
        $counts = HubBoxes::forWarehouses(Auth::user()?->warehouse_id);
        $names = Warehouse::query()->when(Auth::user()?->warehouse_id, fn (Builder $q, $id) => $q->where('id', '!=', $id))->orderBy('name')->pluck('name', 'id');

        return $names->sortBy(fn ($n, $id) => [-($counts[$id]['boxes'] ?? 0), mb_strtolower((string) $n)])
            ->mapWithKeys(fn ($n, $id) => [$id => $counts->isEmpty() ? $n : $n.' · '.($counts[$id]['boxes'] ?? 0)])->all();
    }

    /** Part 134: "37 boxes waiting for Tarlac warehouse · in sections T (25), N (12)". */
    public static function waitingText(mixed $warehouseId): string
    {
        $counts = HubBoxes::forWarehouses(Auth::user()?->warehouse_id);
        if (! $warehouseId) {
            return $counts->isEmpty() ? '' : 'Other warehouses · most boxes first · boxes waiting here, not on a trip';
        }
        $r = $counts[(int) $warehouseId] ?? null;
        $name = Warehouse::whereKey($warehouseId)->value('name') ?? 'this warehouse';
        if (! $r || ! $r['boxes']) {
            return 'No boxes waiting for '.$name.' in a section.';
        }

        return $r['boxes'].' '.($r['boxes'] === 1 ? 'box' : 'boxes').' waiting for '.$name.' · in sections '
            .collect($r['sections'])->filter()->map(fn ($n, $c) => $c.' ('.$n.')')->implode(', ');
    }
}
DISPATCH_FILE_END_1

# ---------------------------------------------------------------- app/Support/Transfers/TransferPlan.php
mkdir -p 'app/Support/Transfers'
cat > 'app/Support/Transfers/TransferPlan.php' <<'DISPATCH_FILE_END_2'
<?php

namespace App\Support\Transfers;

use App\Models\Boxes\WhSection;
use App\Models\Warehouse;
use App\Models\Whdeliverylog;
use App\Support\Hubs\HubBoxes;
use Illuminate\Support\Carbon;
use Illuminate\Support\Facades\Schema;

/**
 * Part 136 (board 163d): what the New warehouse transfer page shows for each other warehouse.
 * Boxes: on the floor of the warehouse the truck leaves from, in a section that goes to that warehouse, on no trip, not on hold.
 */
class TransferPlan
{
    public const STAGES = ['empty' => 'Not loaded yet', 'loading' => 'Loading', 'road' => 'On the way', 'receiving' => 'Being received', 'done' => 'Received', 'closed' => 'Closed'];

    /** @return list<array{id: int, name: string, boxes: int, sections: list<array{code: string, color: ?string, n: int}>, oldest: ?int, last: ?string, days: int}> most boxes first */
    public static function destinations(?int $from): array
    {
        $counts = HubBoxes::forWarehouses($from);
        $colors = WhSection::query()->when($from, fn ($q) => $q->where('warehouse_id', $from))->whereNotNull('to_warehouse_id')
            ->get(['id', 'code', 'color', 'to_warehouse_id']);
        $out = [];
        foreach (Warehouse::query()->when($from, fn ($q) => $q->where('id', '!=', $from))->orderBy('name')->get(['id', 'name']) as $w) {
            $c = $counts[$w->id] ?? ['boxes' => 0, 'sections' => []];
            $mine = $colors->where('to_warehouse_id', $w->id);
            $oldest = null;
            if ($c['boxes'] > 0 && Schema::hasColumn('invoices', 'sectioned_at')) {
                $at = HubBoxes::waiting($from)->whereIn('invoices.wh_section_id', $mine->pluck('id')->all())->min('invoices.sectioned_at');
                $oldest = $at ? (int) floor(Carbon::parse($at)->diffInDays(now(), true)) : null;
            }
            $out[] = [
                'id' => $w->id, 'name' => (string) $w->name, 'boxes' => (int) $c['boxes'], 'oldest' => $oldest,
                'sections' => collect($c['sections'])->filter()->map(fn ($n, $code) => ['code' => (string) $code, 'n' => (int) $n, 'color' => $mine->firstWhere('code', $code)?->color])->values()->all(),
                'last' => static::lastTrip($from, $w->id), 'days' => static::usualDays($from, $w->id),
            ];
        }
        usort($out, fn ($a, $b) => [$b['boxes'], $a['name']] <=> [$a['boxes'], $b['name']]);

        return $out;
    }

    /** "Trip 1254 · On the way · 237 boxes" for the last transfer between the two warehouses. */
    public static function lastTrip(?int $from, int $to): ?string
    {
        $id = Whdeliverylog::query()->when($from, fn ($q) => $q->where('user_whid', $from))->where('warehouse_id', $to)->latest('id')->value('id');
        $t = $id ? Transfers::find((int) $id) : null;
        if (! $t) {
            return null;
        }

        return 'Trip '.($t->trip_number ?: $t->id).' · '.(static::STAGES[Transfers::stage($t)] ?? 'Open').' · '.(int) $t->boxes_loaded.' '.((int) $t->boxes_loaded === 1 ? 'box' : 'boxes');
    }

    /** How many days the last trips between the two warehouses took (1 when there are none). */
    public static function usualDays(?int $from, int $to): int
    {
        $d = Whdeliverylog::query()->when($from, fn ($q) => $q->where('user_whid', $from))->where('warehouse_id', $to)
            ->whereNotNull('departure_date')->whereNotNull('delivery_date')->latest('id')->limit(10)->get(['departure_date', 'delivery_date'])
            ->map(fn ($t) => Carbon::parse($t->departure_date)->startOfDay()->diffInDays(Carbon::parse($t->delivery_date)->startOfDay(), false))
            ->filter(fn ($n) => $n >= 0 && $n <= 14);

        return max(1, (int) round($d->avg() ?? 1));
    }
}
DISPATCH_FILE_END_2

# ---------------------------------------------------------------- resources/views/filament/transfers/new-summary.blade.php
mkdir -p 'resources/views/filament/transfers'
cat > 'resources/views/filament/transfers/new-summary.blade.php' <<'DISPATCH_FILE_END_3'
{{-- Part 136 (board 163d): the summary of the new transfer, and what to do next. --}}
<div style="background: #0e2433; color: #fff; border-radius: 1rem; padding: 1.2rem; display: flex; flex-direction: column; gap: .75rem">
    <b style="font-size: .8rem; opacity: .7">This transfer</b>
    <b style="font-size: 1.3rem; line-height: 1.3">{{ $from ?: 'From ?' }} → {{ $to ?: 'pick a warehouse' }}</b>
    <div style="display: grid; grid-template-columns: auto 1fr; gap: .35rem .9rem; font-size: .92rem">
        <span style="opacity: .7">Truck</span><b>{{ $truck ?: '—' }}</b>
        <span style="opacity: .7">Leaves</span><b>{{ $leaves ?: '—' }}</b>
        <span style="opacity: .7">Arrives</span><b>{{ $arrives ?: '—' }}</b>
        <span style="opacity: .7">Waiting</span><b>{{ $waiting ?: '—' }}</b>
    </div>
    <div style="font-size: .82rem; line-height: 1.6; background: rgb(255 255 255 / .08); border-radius: .6rem; padding: .6rem .75rem">
        Next: load the boxes with <b>Scan app › Sort to trips</b>, then tap <b>Truck left</b> when it goes.
    </div>
</div>
DISPATCH_FILE_END_3

# ---------------------------------------------------------------- resources/views/filament/transfers/pick-warehouse.blade.php
mkdir -p 'resources/views/filament/transfers'
cat > 'resources/views/filament/transfers/pick-warehouse.blade.php' <<'DISPATCH_FILE_END_4'
{{-- Part 136 (board 163d): the other warehouses as cards: boxes waiting, sections, oldest box, last trip. --}}
@php($plan = $plan ?? [])
@php($path = $getStatePath())
@php($picked = (int) $getState())
<x-dynamic-component :component="$getFieldWrapperView()" :field="$field">
    <div style="display: grid; grid-template-columns: repeat(auto-fit, minmax(16rem, 1fr)); gap: .8rem">
        @forelse ($plan as $w)
            @php($on = $picked === $w['id'])
            <button type="button" wire:click="$set('{{ $path }}', {{ $w['id'] }})" wire:key="pw-{{ $w['id'] }}"
                style="text-align: left; border-radius: .9rem; padding: 1rem; background: #fff; cursor: pointer; display: flex; flex-direction: column; gap: .55rem; {{ $on ? 'box-shadow: 0 0 0 2.5px #0e2433, 0 .5rem 1.2rem rgb(14 36 51 / .1)' : 'box-shadow: 0 0 0 1px #dde3e8' }}">
                <span style="display: flex; align-items: center; gap: .6rem">
                    <span style="width: 1.35rem; height: 1.35rem; border-radius: 50%; display: grid; place-items: center; font-size: .8rem; font-weight: 900; {{ $on ? 'background: #0e2433; color: #fff' : 'box-shadow: inset 0 0 0 2px #dde3e8' }}">{{ $on ? '✓' : '' }}</span>
                    <b style="font-size: 1.05rem; color: #0e2433">{{ $w['name'] }}</b>
                </span>
                <span><b style="font-size: 2rem; line-height: 1; color: #0e2433">{{ number_format($w['boxes']) }}</b> <span style="color: #5b6b78; font-weight: 700">{{ $w['boxes'] === 1 ? 'box' : 'boxes' }} waiting</span></span>
                @if ($w['sections'])
                    <span style="display: flex; flex-wrap: wrap; gap: .35rem">
                        @foreach ($w['sections'] as $s)
                            <span style="display: inline-flex; align-items: center; gap: .35rem; padding: .2rem .6rem; border-radius: 999px; box-shadow: inset 0 0 0 1px #dde3e8; font-size: .78rem; font-weight: 800; color: #0e2433"><i style="width: .55rem; height: .55rem; border-radius: 3px; background: {{ $s['color'] ?: '#94a3b8' }}"></i>{{ $s['code'] }} {{ number_format($s['n']) }}</span>
                        @endforeach
                    </span>
                @else
                    <small style="color: #5b6b78">No section goes to this warehouse yet (Settings › Warehouse sections).</small>
                @endif
                <small style="color: #5b6b78; line-height: 1.6">
                    @if ($w['oldest'] !== null)
                        Oldest box waiting: <b style="color: {{ $w['oldest'] >= 2 ? '#c0392b' : '#0e2433' }}">{{ $w['oldest'] === 0 ? 'today' : $w['oldest'].' '.($w['oldest'] === 1 ? 'day' : 'days') }}</b><br>
                    @endif
                    Last trip: {{ $w['last'] ?? 'none yet' }}
                </small>
            </button>
        @empty
            <small style="color: #5b6b78">No other warehouse.</small>
        @endforelse
    </div>
    @if ($here ?? null)
        <small style="display: block; margin-top: .5rem; color: #5b6b78">You are in <b>{{ $here }}</b>, so it is not listed: a truck cannot go to its own warehouse.</small>
    @endif
</x-dynamic-component>
DISPATCH_FILE_END_4

# ---------------------------------------------------------------- tests/Feature/NewTransferPart136Test.php
mkdir -p 'tests/Feature'
cat > 'tests/Feature/NewTransferPart136Test.php' <<'DISPATCH_FILE_END_5'
<?php

use App\Filament\Warehouse\Resources\Whdeliverylogs\Pages\CreateWhdeliverylog;
use App\Models\Boxes\WhSection;
use App\Models\Invoice;
use App\Models\User;
use App\Models\Warehouse;
use App\Support\Boxes\Sections;
use App\Support\Transfers\TransferPlan;
use Database\Seeders\DemoSeeder;
use Filament\Facades\Filament;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Livewire\Livewire;

uses(RefreshDatabase::class);

/** Part 136 (board 163d): New warehouse transfer: cards of the other warehouses, own warehouse never listed, summary. */
beforeEach(function () {
    $this->seed(DemoSeeder::class);
    $this->u = User::where('email', 'warehouse@example.com')->firstOrFail();
    $this->wh = (int) $this->u->warehouse_id;
    $this->to = Warehouse::where('id', '!=', $this->wh)->first() ?? tap(Warehouse::findOrFail($this->wh)->replicate()->fill(['name' => 'Zqv Warehouse']))->save();
    $sec = WhSection::create(['warehouse_id' => $this->wh, 'code' => 'TW', 'name' => 'To there', 'kind' => 'area', 'color' => '#2563eb', 'to_warehouse_id' => $this->to->id, 'provinces' => ['Zqv Valley']]);
    $box = Invoice::findOrFail(\App\Models\Inventory::query()->whereDoesntHave('tripInvoices')->whereDoesntHave('whTripInvoices')->value('id'));
    $box->forceFill(['warehouse_id' => $this->wh, 'wh_section_id' => $sec->id, 'sectioned_at' => now()->subDays(3), 'is_verified' => true, 'is_delivered' => false])->saveQuietly();
    Sections::forget();
});

it('lists the other warehouses with boxes, sections and the oldest box, never its own', function () {
    $plan = collect(TransferPlan::destinations($this->wh));
    $w = $plan->firstWhere('id', $this->to->id);
    expect($plan->pluck('id'))->not->toContain($this->wh)
        ->and($w['boxes'])->toBe(1)->and($w['sections'][0]['code'])->toBe('TW')
        ->and($w['oldest'])->toBe(3)->and($w['days'])->toBeGreaterThanOrEqual(1);
});

it('shows the cards and the summary on New warehouse transfer, and picks a delivery date', function () {
    Filament::setCurrentPanel(Filament::getPanel('warehouse'));
    $this->actingAs($this->u);
    $p = Livewire::test(CreateWhdeliverylog::class)
        ->assertSee('New warehouse transfer')->assertSee('Where are the boxes going?')->assertSee('box waiting')->assertSee($this->to->name)
        ->assertSee('This transfer')->assertSee('so it is not listed')
        ->set('data.warehouse_id', $this->to->id);
    expect($p->get('data.delivery_date'))->not->toBeNull();
    $p->assertSee('usually take');
});

it('refuses the own warehouse', function () {
    Filament::setCurrentPanel(Filament::getPanel('warehouse'));
    $this->actingAs($this->u);
    Livewire::test(CreateWhdeliverylog::class)->set('data.warehouse_id', $this->wh)->call('create')
        ->assertHasFormErrors(['warehouse_id']);
});
DISPATCH_FILE_END_5

echo "▶ Clearing caches"
php artisan optimize:clear
php artisan filament:optimize-clear >/dev/null 2>&1 || true   # Part 119: new pages show up
php artisan queue:restart >/dev/null 2>&1 || true   # the worker picks up the new code

echo "▶ Running the tests"
if php artisan list --raw 2>/dev/null | grep -q "^test "; then php artisan test --filter="NewTransferPart136Test|SectionProvincesPart134Test|TruckLeftPart128Test|TransfersPart97Test" || echo "Some tests failed — send the red text for help."; else echo "  (tests skipped: the test tools are not installed here)"; fi

# Part 119: on the server, cache settings, routes, views and Filament again (faster pages). Never on a computer with the test tools.
echo "▶ Caching for speed"
if php artisan list --raw 2>/dev/null | grep -q "^test "; then echo "  (skipped here: only on the server)"; elif [ "${NO_CACHE:-0}" = 1 ]; then echo "  (left off: see above)"; else
  if php artisan optimize >/dev/null 2>&1 && php artisan filament:optimize >/dev/null 2>&1 && php artisan route:list >/dev/null 2>&1; then echo "  ✓ settings, routes, views and Filament cached"
  else php artisan optimize:clear >/dev/null 2>&1 || true; php artisan filament:optimize-clear >/dev/null 2>&1 || true; echo "  ⚠ caching did not work, so it is left off (the system works as before)"; fi
fi

echo
echo "✓ Done. Backup: $BACKUP"
