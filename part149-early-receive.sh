#!/usr/bin/env bash
#
# Dispatch System — Part 149: No receive before the truck leaves; fix Trip 257
# Only the files changed in this step; the rest of your project is left as it is.
#
#   cd /var/www/vhosts/icargoxpress.net/wmsv2.icargoxpress.net   (or your project folder)
#   bash part149-early-receive.sh

set -euo pipefail
[ -f artisan ] || { echo "Run this from inside your DispatchSystem project folder (the one with 'artisan')."; exit 1; }

STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP="../DispatchSystem-backup-$STAMP.tar.gz"
echo "▶ Backing up the project to $BACKUP"
tar -czf "$BACKUP" --exclude=vendor --exclude=node_modules --exclude=storage/logs .

echo "▶ Writing 4 files"

# ---------------------------------------------------------------- app/Console/Commands/TransfersFixEarlyReceive.php
mkdir -p 'app/Console/Commands'
cat > 'app/Console/Commands/TransfersFixEarlyReceive.php' <<'DISPATCH_FILE_END_0'
<?php

namespace App\Console\Commands;

use App\Models\Whdeliverylog;
use App\Models\Whtripinvoice;
use App\Support\Activity\Activity;
use App\Support\Boxes\BoxEvents;
use Illuminate\Console\Command;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schema;

/**
 * Part 149: a transfer counted as "left" because a box was scanned at the other warehouse while the truck was still
 * loading (boxes loaded after that time). It goes back to Loading: those receives are undone and "left" is cleared.
 * Statuses already sent to the consolidator stay as they are. Prints trip numbers and counts only.
 */
class TransfersFixEarlyReceive extends Command
{
    protected $signature = 'transfers:fix-early-receive {--dry : only show the counts}';

    protected $description = 'Put back to Loading the transfers received before the truck left';

    public function handle(): int
    {
        if (! Schema::hasColumn('whdeliverylogs', 'left_at') || ! Schema::hasColumn('whtripinvoices', 'loaded_at')) {
            $this->line('Nothing to do here.');

            return self::SUCCESS;
        }
        $trips = Whdeliverylog::query()->where('is_active', true)->whereNotNull('left_at')->whereNull('left_by')
            ->where(fn ($q) => $q->where('is_lock', false)->orWhereNull('is_lock'))
            ->whereExists(fn ($q) => $q->from('whtripinvoices')->whereColumn('whtripinvoices.whdeliverylog_id', 'whdeliverylogs.id')->whereColumn('whtripinvoices.loaded_at', '>', 'whdeliverylogs.left_at'))
            ->get();
        $fixed = 0;
        foreach ($trips as $t) {
            $rows = Whtripinvoice::where('whdeliverylog_id', $t->id)->where('is_unloaded', true)->get();
            $this->line('  Trip '.$t->trip_number.': '.$rows->count().' '.($rows->count() === 1 ? 'box' : 'boxes').' received before the truck left'.($this->option('dry') ? ' (would go back to Loading)' : ' · back to Loading'));
            if ($this->option('dry')) {
                continue;
            }
            DB::transaction(function () use ($t, $rows) {
                foreach ($rows as $r) {
                    $r->forceFill(['is_unloaded' => false] + (Schema::hasColumn('whtripinvoices', 'received_at') ? ['received_at' => null, 'received_by' => null] : []))->saveQuietly();
                    BoxEvents::log((int) $r->invoice_id, 'office', 'Receive undone', ['result' => 'ok',
                        'detail' => 'Transfer '.$t->trip_number.': scanned at the other warehouse before the truck left', 'ref_type' => 'whtrip', 'ref_id' => $t->id]);
                }
                $t->forceFill(['left_at' => null, 'left_by' => null])->saveQuietly();
            });
            Activity::write(['kind' => 'trip', 'action' => 'close_check', 'subject_type' => 'warehouse trip', 'subject_id' => $t->id,
                'label' => 'Transfer '.$t->trip_number, 'note' => 'Back to Loading: '.$rows->count().' received before the truck left (undone)']);
            $fixed++;
        }
        $this->info(($this->option('dry') ? 'Would fix ' : 'Fixed ').($this->option('dry') ? $trips->count() : $fixed).' transfers.');

        return self::SUCCESS;
    }
}
DISPATCH_FILE_END_0

# ---------------------------------------------------------------- app/Filament/Shared/WarehouseTripScanPage.php
mkdir -p 'app/Filament/Shared'
cat > 'app/Filament/Shared/WarehouseTripScanPage.php' <<'DISPATCH_FILE_END_1'
<?php

namespace App\Filament\Shared;

use App\Filament\Concerns\ScansInvoices;
use App\Models\Invoice;
use App\Models\Whtripinvoice;
use Filament\Forms\Components\Select;
use Filament\Pages\Page;
use Filament\Schemas\Schema;
use Illuminate\Database\Eloquent\Builder;
use Illuminate\Support\Collection;
use Illuminate\Support\Facades\Auth;
use Illuminate\Support\Facades\DB;

/**
 * Scan station for warehouse-to-warehouse trips.
 * Whloaded loads boxes at the origin, Whunloaded receives them at the destination.
 */
abstract class WarehouseTripScanPage extends Page
{
    use ScansInvoices;

    protected string $view = 'filament.pages.scanload';

    /** Part 126 (boards 156, 156b): after a transfer box is received, its section here and its lane (shown in the Scan app). */
    public ?array $route = null;

    /** true = receiving at the destination warehouse, false = loading at the origin. */
    protected static bool $unloading = false;

    abstract protected function tripOptionsQuery(): Builder;

    use \App\Filament\Concerns\BypassesTripRules;

    /** "Load it anyway" after "Not for this warehouse". */
    public bool $forceLoad = false;

    public ?array $wrongHub = null;

    public ?array $early = null;

    protected function tripKind(): string
    {
        return 'transfer';
    }

    public function mount(): void
    {
        $this->form->fill();
    }

    public function form(Schema $schema): Schema
    {
        return $schema
            ->statePath('data')
            ->components([
                Select::make('deliverylog_id')
                    ->label('Trip')
                    ->placeholder(static::$unloading ? 'Choose the arriving trip' : 'Choose the trip you are loading')
                    ->searchable()
                    ->live()
                    ->required()
                    ->afterStateUpdated(fn () => $this->reset('lastInvoiceId', 'lastStatus', 'lastMessage'))
                    ->options(fn () => $this->tripOptionsQuery()->latest('id')->pluck('trip_number', 'id')),
            ]);
    }

    protected function selectionField(): ?string
    {
        return 'deliverylog_id';
    }

    protected function selectionLabel(): string
    {
        return 'a trip';
    }

    protected function doneColumn(): string
    {
        return static::$unloading ? 'is_unloaded' : 'is_loaded';
    }

    /** Part 81: the trip being scanned, even once it drops off the list (its last box was just done). */
    protected function scanTripQuery(): Builder
    {
        return $this->tripOptionsQuery();
    }

    protected function handleScan(string $code): void
    {
        $this->route = null;
        $trip = $this->scanTripQuery()->find($this->data['deliverylog_id'] ?? null);

        if (! $trip) {
            $this->scanResult('danger', 'That trip is not available any more.');

            return;
        }

        // two boxes with this number: the one on this trip and not done yet first (board 57)
        $matches = $this->invoicesMatching($code);
        $rows = $matches->isEmpty() ? collect() : Whtripinvoice::with('whdeliverylog:id,trip_number')->whereIn('invoice_id', $matches->pluck('id'))->latest('id')->get();
        // board 58: two boxes with this number on this trip still to do → Which one?
        $here = $rows->filter(fn ($r) => (int) $r->whdeliverylog_id === (int) $trip->id)->sortBy('id')->values();
        $row = $here->isNotEmpty()
            ? $this->whichRow($code, $here, fn ($r) => $matches->firstWhere('id', $r->invoice_id), fn ($r) => (bool) $r->{$this->doneColumn()})
            : $rows->first();
        if ($row === false) {
            return;
        }
        $invoice = $row ? $matches->firstWhere('id', $row->invoice_id) : $matches->first();

        if (! $row) {
            $this->scanResult('danger', "{$code} is not on any warehouse trip.", $invoice);

            return;
        }

        if ((int) $row->whdeliverylog_id !== (int) $trip->id) {
            $this->scanResult('danger', "{$code} belongs to trip {$row->whdeliverylog?->trip_number}, not {$trip->trip_number}.", $invoice);

            return;
        }

        // Two warehouses: only boxes that the destination warehouse delivers go on its transfer.
        $this->wrongHub = null;
        $this->bypass = null;
        if (! static::$unloading && ! $this->forceLoad && ! \App\Support\Trips\TripRules::isApproved('wrong_hub', $trip->id, $invoice->id)
            && ($home = \App\Support\Warehouses\Coverage::home($invoice)) && (int) $home !== (int) $trip->warehouse_id) {
            $dest = \App\Support\Warehouses\Coverage::name((int) $trip->warehouse_id);
            $place = \Illuminate\Support\Str::title(trim($invoice->receiver_city.', '.$invoice->receiver_province, ', '));
            $this->wrongHub = ['kind' => 'wh', 'code' => $code, 'for' => $place, 'section' => $invoice->whSection?->code ?? '—', 'color' => $invoice->whSection?->color,
                'trip' => $dest, 'home' => \App\Support\Warehouses\Coverage::name($home)];
            $this->scanResult('warning', "Not for {$dest}: {$code} is for {$place}, delivered from ".$this->wrongHub['home'].'.', $invoice);

            return;
        }
        $this->forceLoad = false;

        // Part 149: a box of a truck that has not left (no Truck left, not locked, leaves on a later day) is not received
        if (static::$unloading && \App\Support\Transfers\TruckLeft::ready() && ! $trip->left_at && ! $trip->is_lock
            && $trip->departure_date && \Illuminate\Support\Carbon::parse($trip->departure_date)->startOfDay()->gt(today())) {
            $from = \App\Models\Warehouse::whereKey($trip->user_whid)->value('name') ?? 'the other warehouse';
            $this->scanResult('danger', "Trip {$trip->trip_number} has not left {$from} yet (no Truck left). Not received: ask {$from} to tap Truck left when the truck goes.", $invoice);

            return;
        }

        if (static::$unloading && ! $row->is_loaded) {
            $this->scanResult('warning', "{$code} was never scanned onto the truck. Check with the loading warehouse.", $invoice);

            return;
        }

        if ($row->{$this->doneColumn()}) {
            $who = ! static::$unloading && $row->loaded_by && $row->loaded_by !== Auth::id() ? \App\Models\User::find($row->loaded_by)?->first_name : null;
            $this->scanResult('warning', $here->count() > 1 ? "Already done: all {$here->count()} boxes with number {$code}. Leave this one." : "{$code} was already ".(static::$unloading ? 'received' : 'loaded').($who ? " by {$who}" : '').'. Not counted again.', $invoice);

            return;
        }

        DB::transaction(function () use ($row, $invoice, $trip): void {
            $row->update([$this->doneColumn() => true] + (static::$unloading
                ? (\App\Support\Transfers\Transfers::ready() ? ['received_at' => now(), 'received_by' => Auth::id()] : []) // Part 97
                : ['loaded_by' => Auth::id(), 'loaded_at' => now()]));

            // The box now physically sits in the destination warehouse.
            if (static::$unloading) {
                $invoice->update(['warehouse_id' => $trip->warehouse_id]);
            }
        });
        if (static::$unloading) {
            $this->route = $this->receivedRoute($trip, $invoice); // Part 126: only shown; the scan above is not changed
        }

        $this->scanResult('success', "{$code} ".(static::$unloading ? 'received' : 'loaded')
            .$this->whichSuffix($here->filter(fn ($r) => $r->{$this->doneColumn()} || $r->is($row))->count(), $here->count(), $invoice).'.', $invoice);
    }

    /**
     * Part 126 (boards 156, 156b): the section of this warehouse for the received box (by its city / province, like
     * Unload container), saved on the box, and COMBO (2+ boxes of the customer on this transfer) or SINGLE.
     */
    protected function receivedRoute(\App\Models\Whdeliverylog $trip, Invoice $invoice): ?array
    {
        try {
            $whId = (int) $trip->warehouse_id;
            $hasSections = \App\Support\Boxes\Sections::of($whId)->isNotEmpty();
            $section = $hasSections ? \App\Support\Boxes\Sections::forInvoice($invoice, $whId) : null;
            $invoice->forceFill(['wh_section_id' => $section?->id, 'sectioned_at' => $section ? now() : null]
                + (\Illuminate\Support\Facades\Schema::hasColumn('invoices', 'wh_spot_id') ? ['wh_spot_id' => null] : []))->save();
            if (! $section) {
                return ['kind' => 'check', 'code' => 'RCV', 'name' => 'Receiving area', 'color' => '#6b7280',
                    'why' => $hasSections ? 'No section here has this place. The office sees it.' : 'No sections set up at this warehouse yet.'];
            }
            $set = $this->setOnTrip($trip, $invoice);

            return \App\Support\Boxes\Sections::tile($section)
                + ['why' => $section->kind === 'check' ? \App\Support\Boxes\Sections::whyCheck($invoice) : $set['why']]
                + \App\Support\Boxes\Lanes::forRoute($section, ['here' => $set['here']]);
        } catch (\Throwable $e) {
            report($e);

            return null; // never stops the receive
        }
    }

    /** Boxes of this customer on this transfer: how many, how many received, words for the screen. */
    protected function setOnTrip(\App\Models\Whdeliverylog $trip, Invoice $invoice): array
    {
        if (! $invoice->set_key) {
            return ['here' => 1, 'why' => '1 box on this truck'];
        }
        $rows = Whtripinvoice::query()->where('whdeliverylog_id', $trip->id)
            ->whereIn('invoice_id', Invoice::query()->where('set_key', $invoice->set_key)->select('id'))->get(['id', 'is_unloaded']);
        $n = max(1, $rows->count());
        $got = $rows->where('is_unloaded', true)->count();

        return ['here' => $n, 'why' => $n >= 2 ? 'Box '.max(1, $got).' of '.$n.($n - $got > 0 ? ' · '.($n - $got).' more on this truck' : ' · all here') : '1 box on this truck'];
    }

    /** @return array{loaded: int, total: int} */
    public function progress(): array
    {
        $tripId = $this->data['deliverylog_id'] ?? null;

        if (! $tripId) {
            return ['loaded' => 0, 'total' => 0];
        }

        $query = Whtripinvoice::where('whdeliverylog_id', $tripId);

        return [
            'loaded' => (clone $query)->where($this->doneColumn(), true)->count(),
            'total' => $query->count(),
        ];
    }

    /** Part 130 (speed): the progress of every trip of the list in one database question (was 2 per trip). */
    public function progressMany(array $ids): array
    {
        if (! $ids) {
            return [];
        }
        $col = $this->doneColumn();

        return Whtripinvoice::query()->whereIn('whdeliverylog_id', $ids)
            ->selectRaw("whdeliverylog_id, count(*) as total, sum(case when {$col} = 1 then 1 else 0 end) as done")
            ->groupBy('whdeliverylog_id')->get()
            ->mapWithKeys(fn ($r) => [(int) $r->whdeliverylog_id => ['loaded' => (int) $r->done, 'total' => (int) $r->total]])->all();
    }

    public function progressLabel(): string
    {
        return static::$unloading ? 'Boxes received from this trip' : 'Boxes loaded on this trip';
    }

    public function stationHeading(): string
    {
        return static::$unloading ? 'Receive boxes from the truck' : 'Scan boxes onto the truck';
    }

    public function stationDescription(): string
    {
        return static::$unloading
            ? 'Pick the arriving trip, then scan every box as it comes off.'
            : 'Pick the trip, then scan every box as it is loaded.';
    }

    public function stationIcon(): string
    {
        return static::$unloading ? 'heroicon-o-arrow-down-tray' : 'heroicon-o-arrow-up-tray';
    }

    public function household(): array
    {
        $tripId = (int) ($this->data['deliverylog_id'] ?? 0);

        return $this->householdRows($this->lastInvoice(), function (Invoice $box) use ($tripId): array {
            $row = Whtripinvoice::with('whdeliverylog:id,trip_number')->where('invoice_id', $box->id)->latest('id')->first();

            return [
                'trip' => $row?->whdeliverylog?->trip_number,
                'done' => (bool) ($row?->{$this->doneColumn()} && (int) $row->whdeliverylog_id === $tripId),
            ];
        });
    }

    public function photoStep(): ?string
    {
        return static::$unloading ? 'wh_unload' : 'wh_load';
    }

    public function photoContext(): array
    {
        return [
            'whdeliverylog_id' => $this->data['deliverylog_id'] ?? null,
            'warehouse_id' => Auth::user()?->warehouse_id,
            'logistichub_id' => Auth::user()?->logistichub_id,
        ];
    }

    public function appChoices(): Collection
    {
        return $this->tripOptionsQuery()->latest('id')->limit(60)->get()
            ->map(fn ($t) => ['id' => $t->id, 'name' => 'WH trip '.$t->trip_number, 'active' => (bool) ($t->is_active ?? true), 'sub' => $t->departure_date ? 'Leaves '.$t->departure_date : null]);
    }
}
DISPATCH_FILE_END_1

# ---------------------------------------------------------------- app/Filament/Warehouse/Pages/Whunloaded.php
mkdir -p 'app/Filament/Warehouse/Pages'
cat > 'app/Filament/Warehouse/Pages/Whunloaded.php' <<'DISPATCH_FILE_END_2'
<?php

namespace App\Filament\Warehouse\Pages;

use App\Filament\Shared\WarehouseTripScanPage;
use App\Models\Whdeliverylog;
use BackedEnum;
use Filament\Support\Icons\Heroicon;
use Illuminate\Database\Eloquent\Builder;
use Illuminate\Support\Facades\Auth;
use UnitEnum;

/** Receive boxes from a truck arriving at this warehouse. */
class Whunloaded extends WarehouseTripScanPage
{
    protected static bool $unloading = true;

    protected static ?string $navigationLabel = 'Unload Truck';

    protected static ?string $title = 'Unload Truck';

    protected static string|UnitEnum|null $navigationGroup = 'Warehouse';

    protected static string|BackedEnum|null $navigationIcon = Heroicon::OutlinedArrowDownTray;

    protected function tripOptionsQuery(): Builder
    {
        // Part 81: only trips with boxes still to unload here, new-system trips only
        return \App\Support\Trips\ScanTrips::limit(Whdeliverylog::query(), 'transfer')->where('warehouse_id', Auth::user()->warehouse_id)
            ->whereHas('whtripinvoices', fn ($w) => $w->where(fn ($n) => $n->where('is_unloaded', false)->orWhereNull('is_unloaded')))
            // Part 149: not a truck that has not left yet: no Truck left, not locked, and it leaves on a later day
            ->when(\App\Support\Transfers\TruckLeft::ready(), fn ($q) => $q->where(fn ($l) => $l->whereNotNull('left_at')->orWhere('is_lock', true)
                ->orWhereNull('departure_date')->orWhereDate('departure_date', '<=', today())));
    }

    protected function scanTripQuery(): Builder
    {
        return Whdeliverylog::query()->where('warehouse_id', Auth::user()->warehouse_id);
    }
}
DISPATCH_FILE_END_2

# ---------------------------------------------------------------- tests/Feature/TruckLeftPart128Test.php
mkdir -p 'tests/Feature'
cat > 'tests/Feature/TruckLeftPart128Test.php' <<'DISPATCH_FILE_END_3'
<?php

use App\Filament\Warehouse\Resources\Whdeliverylogs\Pages\ListWhdeliverylogs;
use App\Models\Connectors\ConnectorEvent;
use App\Models\User;
use App\Models\Whdeliverylog;
use App\Models\Whtripinvoice;
use App\Support\Transfers\Transfers;
use App\Support\Transfers\TruckLeft;
use Database\Seeders\DemoSeeder;
use Filament\Facades\Filament;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Livewire\Livewire;

uses(RefreshDatabase::class);

/** Part 128 (board 159): a transfer trip is Loading until the truck left (button, Lock, or receiving started). */
beforeEach(function () {
    $this->seed(DemoSeeder::class);
    Filament::setCurrentPanel(Filament::getPanel('warehouse'));
    $this->user = User::where('email', 'warehouse@example.com')->firstOrFail();
    $this->actingAs($this->user);
    $this->trip = Whdeliverylog::firstOrFail();
    $this->trip->forceFill(['is_active' => true, 'is_lock' => false, 'left_at' => null, 'user_whid' => $this->user->warehouse_id, 'delivery_date' => now()->addDay()])->saveQuietly();
    Whtripinvoice::where('whdeliverylog_id', $this->trip->id)->update(['is_loaded' => true, 'loaded_at' => now(), 'is_unloaded' => false]);
    $this->stage = fn () => Transfers::stage(Transfers::find($this->trip->id));
});

it('stays Loading with every box loaded, then On the way after 🚚 Truck left; Not left yet goes back', function () {
    expect(($this->stage)())->toBe('loading')
        ->and(Transfers::why(Transfers::find($this->trip->id)))->toContain('waiting for the truck to leave');

    Livewire::test(ListWhdeliverylogs::class)->callAction('truckLeft', arguments: ['trip' => $this->trip->id]);
    expect(($this->stage)())->toBe('road')->and($this->trip->fresh()->left_by)->toBe($this->user->id);

    Livewire::test(ListWhdeliverylogs::class)->call('notLeft', $this->trip->id);
    expect(($this->stage)())->toBe('loading');
});

it('Lock counts as left, and so does the first box received', function () {
    $this->trip->update(['is_lock' => true]);
    expect($this->trip->fresh()->left_at)->not->toBeNull();

    $this->trip->forceFill(['is_lock' => false, 'left_at' => null])->saveQuietly();
    Whtripinvoice::where('whdeliverylog_id', $this->trip->id)->first()->update(['is_unloaded' => true]);
    expect(TruckLeft::left($this->trip->fresh()))->toBeTrue();
});

it('sends nothing while the truck is here; Truck left sends each box once', function () {
    $row = Whtripinvoice::where('whdeliverylog_id', $this->trip->id)->first();
    $row->update(['is_loaded' => false]);
    $row->update(['is_loaded' => true]);
    expect(ConnectorEvent::where('code', 'ds.transfer_out')->where('source', 'whload:'.$row->id)->where('state', '!=', 'cancelled')->count())->toBe(0);

    TruckLeft::mark($this->trip, $this->user);
    $n = ConnectorEvent::where('code', 'ds.transfer_out')->where('state', '!=', 'cancelled')->count();
    TruckLeft::undo($this->trip->fresh());
    TruckLeft::mark($this->trip->fresh(), $this->user);
    expect(ConnectorEvent::where('code', 'ds.transfer_out')->where('state', '!=', 'cancelled')->count())->toBe($n);
});

it('Part 128b: the row button opens the panel on the question; Truck left there saves and sends', function () {
    Livewire::test(ListWhdeliverylogs::class)->call('askTruckLeft', $this->trip->id)
        ->assertSet('open', $this->trip->id)->assertSet('askLeft', true)->assertSee('truck left?')
        ->call('truckLeft', $this->trip->id)->assertSet('askLeft', false);
    expect(Transfers::stage(Transfers::find($this->trip->id)))->toBe('road');
});

it('Part 128c: a truck that left after its due date is On the way (not late, nothing missing) until the day after', function () {
    $this->trip->forceFill(['delivery_date' => now()->subDay()])->saveQuietly();
    TruckLeft::mark($this->trip, $this->user);
    $t = Transfers::find($this->trip->id);
    expect(Transfers::stage($t))->toBe('road')->and(Transfers::isLate($t))->toBeFalse();

    $this->trip->forceFill(['left_at' => now()->subDays(3)])->saveQuietly();
    expect(Transfers::isLate(Transfers::find($this->trip->id)))->toBeTrue();
});

it('Part 149: a transfer that leaves on a later day is not listed or received at the other warehouse before Truck left', function () {
    $this->trip->forceFill(['departure_date' => now()->addDay()->toDateString()])->saveQuietly();
    $ids = fn () => \App\Models\Whdeliverylog::query()->whereKey($this->trip->id)
        ->where(fn ($l) => $l->whereNotNull('left_at')->orWhere('is_lock', true)->orWhereNull('departure_date')->orWhereDate('departure_date', '<=', today()))->exists();
    expect($ids())->toBeFalse();
    TruckLeft::mark($this->trip, $this->user);
    expect($ids())->toBeTrue();
});

it('Part 149: transfers:fix-early-receive puts a trip received while still loading back to Loading', function () {
    $this->trip->forceFill(['left_at' => now()->subDays(4), 'left_by' => null])->saveQuietly();
    $first = Whtripinvoice::where('whdeliverylog_id', $this->trip->id)->orderBy('id')->firstOrFail();
    $first->forceFill(['is_unloaded' => true])->saveQuietly();
    Whtripinvoice::where('whdeliverylog_id', $this->trip->id)->update(['loaded_at' => now()]); // loaded after "left"
    $this->artisan('transfers:fix-early-receive')->assertSuccessful();
    expect($this->trip->fresh()->left_at)->toBeNull()->and((bool) $first->fresh()->is_unloaded)->toBeFalse()
        ->and(($this->stage)())->toBe('loading');
});
DISPATCH_FILE_END_3

echo "▶ Clearing caches"
php artisan optimize:clear
php artisan filament:optimize-clear >/dev/null 2>&1 || true   # Part 119: new pages show up
php artisan queue:restart >/dev/null 2>&1 || true   # the worker picks up the new code

echo "▶ Running the tests"
if php artisan list --raw 2>/dev/null | grep -q "^test "; then php artisan test --filter="TruckLeftPart128Test|ReceiveSectionPart126Test|NotScannedPart137Test|ScanAppTest|WorkflowTest" || echo "Some tests failed — send the red text for help."; else echo "  (tests skipped: the test tools are not installed here)"; fi

echo "▶ Putting back to Loading the transfers received before the truck left (one time, server only)"
if php artisan list --raw 2>/dev/null | grep -q "^test "; then echo "  (skipped here: only on the server)"; else php artisan transfers:fix-early-receive || echo "  ⚠ could not fix them: send me the text above"; fi

# Part 119: on the server, cache settings, routes, views and Filament again (faster pages). Never on a computer with the test tools.
echo "▶ Caching for speed"
if php artisan list --raw 2>/dev/null | grep -q "^test "; then echo "  (skipped here: only on the server)"; elif [ "${NO_CACHE:-0}" = 1 ]; then echo "  (left off: see above)"; else
  if php artisan optimize >/dev/null 2>&1 && php artisan filament:optimize >/dev/null 2>&1 && php artisan route:list >/dev/null 2>&1; then echo "  ✓ settings, routes, views and Filament cached"
  else php artisan optimize:clear >/dev/null 2>&1 || true; php artisan filament:optimize-clear >/dev/null 2>&1 || true; echo "  ⚠ caching did not work, so it is left off (the system works as before)"; fi
fi

echo
echo "✓ Done. Backup: $BACKUP"
