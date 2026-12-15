#!/usr/bin/env bash
#
# Dispatch System — Part 102: Assign filtered by hub areas / warehouse coverage
# Only the files changed in this step; the rest of your project is left as it is.
#
#   cd /var/www/vhosts/icargoxpress.net/wmsv2.icargoxpress.net   (or your project folder)
#   bash part102-assign-auto-filter.sh

set -euo pipefail
[ -f artisan ] || { echo "Run this from inside your DispatchSystem project folder (the one with 'artisan')."; exit 1; }

STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP="../DispatchSystem-backup-$STAMP.tar.gz"
echo "▶ Backing up the project to $BACKUP"
tar -czf "$BACKUP" --exclude=vendor --exclude=node_modules --exclude=storage/logs .

echo "▶ Writing 5 files"

# ---------------------------------------------------------------- app/Filament/Warehouse/Pages/Hubroute.php
mkdir -p 'app/Filament/Warehouse/Pages'
cat > 'app/Filament/Warehouse/Pages/Hubroute.php' <<'DISPATCH_FILE_END_0'
<?php

namespace App\Filament\Warehouse\Pages;

use App\Filament\Concerns\ResolvesOwnerTrip;
use App\Filament\Exports\RouteinvoiceExporter;
use App\Filament\Tables\InvoicePickerTable;
use App\Filament\Warehouse\Resources\Deliverylogs\DeliverylogResource;
use App\Models\Invoice;
use App\Services\TripAssignment;
use App\Support\Warehouses\Routes;
use Filament\Actions\Action;
use Filament\Actions\BulkAction;
use Filament\Actions\BulkActionGroup;
use Filament\Actions\ExportBulkAction;
use Filament\Pages\Page;
use Filament\Support\Icons\Heroicon;
use Filament\Tables\Concerns\InteractsWithTable;
use Filament\Tables\Contracts\HasTable;
use Filament\Tables\Enums\RecordActionsPosition;
use Filament\Tables\Filters\SelectFilter;
use Filament\Tables\Table;
use Illuminate\Database\Eloquent\Builder;
use Illuminate\Database\Eloquent\Collection;
use Illuminate\Support\Facades\Auth;

/**
 * Pick warehouse invoices and put them on a hub delivery trip.
 * Opened from a trip's "Assign invoice" button (?ownerRecord={trip id}).
 */
class Hubroute extends Page implements HasTable
{
    use InteractsWithTable;
    use ResolvesOwnerTrip;

    protected string $view = 'filament.warehouse.pages.hubroute';

    protected static bool $shouldRegisterNavigation = false;

    protected static ?string $title = 'Assign invoices';

    protected function ownerTripQuery(): Builder
    {
        return DeliverylogResource::getEloquentQuery();
    }

    /** Part 55: "Trip MNL12 · 🛣️ MM-Central · 19 boxes of the route waiting" under the title. */
    public function getSubheading(): ?string
    {
        $trip = $this->ownerTripQuery()->find($this->ownerRecord);
        if (! $trip) {
            return null;
        }
        $route = Routes::tripColumn() && $trip->route_id ? Routes::find(Auth::user()?->warehouse_id, (int) $trip->route_id) : null;
        $n = $route ? count(Routes::ids((int) Auth::user()->warehouse_id, Auth::user()->logistichub_id ? (int) Auth::user()->logistichub_id : null, $route->id)) : 0;

        // Part 102 (board 138b): a trip to a hub: the boxes of its Hub areas
        $hub = \App\Support\Trips\AssignFilters::hubOfTrip($trip);
        $h = $hub ? count(\App\Support\Trips\AssignFilters::hubIds((int) Auth::user()->warehouse_id, $hub)) : 0;

        return 'Trip '.$trip->trip_number.($route ? ' · 🛣️ '.$route->name.' · '.$n.' '.($n === 1 ? 'box' : 'boxes').' of the route waiting (tap ✕ on the 🛣️ filter to see every box)' : '')
            .($hub ? ' · 🏠 '.\App\Support\Hubs\HubAreas::name($hub).' · '.$h.' '.($h === 1 ? 'box' : 'boxes').' of its areas waiting (tap ✕ on the 🏠 filter to see every box)' : '');
    }

    /** Part 55 (board 98b): boxes of the trip's route only (the 🛣️ chip; clear it to see every box). */
    protected function routeFilter(): array
    {
        $wh = Auth::user()?->warehouse_id;
        if (! Routes::has($wh)) {
            return [];
        }
        $hub = Auth::user()->logistichub_id ? (int) Auth::user()->logistichub_id : null;

        return [SelectFilter::make('ruta')
            ->label('🛣️ Route')
            ->options(fn () => Routes::of($wh)->pluck('name', 'id')->all() + [0 => 'No route'])
            ->default(fn () => Routes::tripColumn() && $this->ownerRecord ? $this->ownerTripQuery()->whereKey($this->ownerRecord)->value('route_id') : null)
            ->query(fn (Builder $query, array $data) => ($data['value'] ?? null) === null || $data['value'] === ''
                ? $query
                : $query->whereIn('invoices.id', Routes::ids((int) $wh, $hub, (int) $data['value'])))
            ->indicateUsing(fn (array $data) => ($data['value'] ?? null) === null || $data['value'] === '' ? null
                : '🛣️ '.((int) $data['value'] === 0 ? 'No route' : (Routes::find($wh, (int) $data['value'])?->name ?? 'Route')))];
    }

    /** Part 102 (board 138b): boxes of the trip's hub areas (the 🏠 chip; clear it to see every box). */
    protected function hubAreaFilter(): array
    {
        $trip = $this->ownerRecord ? $this->ownerTripQuery()->find($this->ownerRecord) : null;
        $hub = \App\Support\Trips\AssignFilters::hubOfTrip($trip);
        if (! $hub) {
            return [];
        }
        $wh = (int) Auth::user()->warehouse_id;

        return [SelectFilter::make('hubarea')
            ->label('🏠 Hub areas')
            ->options([$hub => \App\Support\Hubs\HubAreas::name($hub)])
            ->default($hub)
            ->query(fn (Builder $query, array $data) => filled($data['value'] ?? null)
                ? $query->whereIn('invoices.id', \App\Support\Trips\AssignFilters::hubIds($wh, (int) $data['value']))
                : $query)
            ->indicateUsing(fn (array $data) => filled($data['value'] ?? null) ? '🏠 '.\App\Support\Hubs\HubAreas::name((int) $data['value']).' areas' : null)];
    }

    public function table(Table $table): Table
    {
        return $table
            ->query(InvoicePickerTable::notOnOpenTrip(InvoicePickerTable::query()
                ->where('warehouse_id', Auth::user()->warehouse_id)
                ->where('is_assigned', false)))
            ->defaultGroup('receiver_name')
            ->groups(InvoicePickerTable::groups())
            ->searchable(InvoicePickerTable::searchable())
            ->columns(InvoicePickerTable::columns())
            ->filters([...$this->routeFilter(), ...$this->hubAreaFilter(), ...InvoicePickerTable::filters()])
            ->deferFilters(false)
            ->striped()
            ->emptyStateIcon(Heroicon::OutlinedInboxStack)
            ->emptyStateHeading('No invoices waiting for a trip')
            ->emptyStateDescription('Every verified invoice is already assigned. Try clearing the filters.')
            ->headerActions([
                Action::make('done')
                    ->label('Back to trip')
                    ->icon(Heroicon::ArrowUturnLeft)
                    ->color('gray')
                    ->url(fn () => DeliverylogResource::getUrl('edit', ['record' => $this->ownerRecord])),
            ])
            ->recordActions([
                Action::make('addinvoice')
                    ->label('Add')
                    ->button()
                    ->size('sm')
                    ->icon(Heroicon::Plus)
                    ->action(fn (Invoice $record) => $this->assignAndNotify(
                        fn () => app(TripAssignment::class)->addToDeliveryTrip($this->ownerTrip(), [$record]),
                        1,
                    )),
            ], position: RecordActionsPosition::BeforeColumns)
            ->toolbarActions([
                BulkActionGroup::make([
                    BulkAction::make('addSelected')
                        ->label('Add to trip')
                        ->icon(Heroicon::PlusCircle)
                        ->color('primary')
                        ->deselectRecordsAfterCompletion()
                        ->action(fn (Collection $records) => $this->assignAndNotify(
                            fn () => app(TripAssignment::class)->addToDeliveryTrip($this->ownerTrip(), $records),
                            $records->count(),
                        )),
                    ExportBulkAction::make()
                        ->label('Export')
                        ->color('success')
                        ->icon(Heroicon::CloudArrowDown)
                        ->exporter(RouteinvoiceExporter::class),
                ]),
            ]);
    }
}
DISPATCH_FILE_END_0

# ---------------------------------------------------------------- app/Filament/Warehouse/Pages/Routeinvoice.php
mkdir -p 'app/Filament/Warehouse/Pages'
cat > 'app/Filament/Warehouse/Pages/Routeinvoice.php' <<'DISPATCH_FILE_END_1'
<?php

namespace App\Filament\Warehouse\Pages;

use App\Filament\Concerns\ResolvesOwnerTrip;
use App\Filament\Exports\RouteinvoiceExporter;
use App\Filament\Tables\InvoicePickerTable;
use App\Filament\Warehouse\Resources\Whdeliverylogs\WhdeliverylogResource;
use App\Models\Invoice;
use App\Services\TripAssignment;
use Filament\Actions\Action;
use Filament\Actions\BulkAction;
use Filament\Actions\BulkActionGroup;
use Filament\Actions\ExportBulkAction;
use Filament\Pages\Page;
use Filament\Support\Icons\Heroicon;
use Filament\Tables\Concerns\InteractsWithTable;
use Filament\Tables\Contracts\HasTable;
use Filament\Tables\Enums\RecordActionsPosition;
use Filament\Tables\Table;
use Illuminate\Database\Eloquent\Builder;
use Illuminate\Database\Eloquent\Collection;
use Illuminate\Support\Facades\Auth;

/**
 * Pick warehouse invoices and put them on a warehouse trip.
 * Opened from a warehouse trip (?ownerRecord={whdeliverylog id}).
 */
class Routeinvoice extends Page implements HasTable
{
    use InteractsWithTable;
    use ResolvesOwnerTrip;

    protected string $view = 'filament.warehouse.pages.routeinvoice';

    protected static bool $shouldRegisterNavigation = false;

    protected static ?string $title = 'Assign invoices';

    protected function ownerTripQuery(): Builder
    {
        return WhdeliverylogResource::getEloquentQuery();
    }

    /** Part 102 (board 138b): a transfer: the boxes whose Warehouse coverage is the receiving warehouse (🏭). */
    protected function coverageFilter(): array
    {
        $trip = $this->ownerRecord ? $this->ownerTripQuery()->find($this->ownerRecord) : null;
        $to = \App\Support\Trips\AssignFilters::coverageOfTrip($trip);
        if (! $to || $to === (int) Auth::user()->warehouse_id) {
            return [];
        }
        $here = (int) Auth::user()->warehouse_id;

        return [\Filament\Tables\Filters\SelectFilter::make('coverage')
            ->label('🏭 Warehouse coverage')
            ->options([$to => \App\Support\Warehouses\Coverage::name($to)])
            ->default($to)
            ->query(fn (Builder $query, array $data) => filled($data['value'] ?? null)
                ? $query->whereIn('invoices.id', \App\Support\Trips\AssignFilters::coverageIds($here, (int) $data['value']))
                : $query)
            ->indicateUsing(fn (array $data) => filled($data['value'] ?? null) ? '🏭 '.\App\Support\Warehouses\Coverage::name((int) $data['value']).' coverage' : null)];
    }

    /** Part 102: "Transfer TR-5 · 🏭 Warehouse 2 coverage · 120 boxes here belong to it". */
    public function getSubheading(): ?string
    {
        $trip = $this->ownerTripQuery()->find($this->ownerRecord);
        if (! $trip) {
            return null;
        }
        $to = \App\Support\Trips\AssignFilters::coverageOfTrip($trip);
        $here = (int) Auth::user()->warehouse_id;
        $n = $to && $to !== $here ? count(\App\Support\Trips\AssignFilters::coverageIds($here, $to)) : 0;

        return 'Trip '.$trip->trip_number.($to && $to !== $here ? ' · 🏭 '.\App\Support\Warehouses\Coverage::name($to).' coverage · '.$n.' '.($n === 1 ? 'box' : 'boxes').' here belong to it (tap ✕ on the 🏭 filter to see every box)' : '');
    }

    public function table(Table $table): Table
    {
        return $table
            ->query(InvoicePickerTable::query()
                ->where('warehouse_id', Auth::user()->warehouse_id)
                ->where('wh_is_assigned', false))
            ->defaultGroup('receiver_name')
            ->groups(InvoicePickerTable::groups())
            ->searchable(InvoicePickerTable::searchable())
            ->columns(InvoicePickerTable::columns())
            ->filters([...$this->coverageFilter(), ...InvoicePickerTable::filters(verifiedByDefault: true)])
            ->deferFilters(false)
            ->striped()
            ->emptyStateIcon(Heroicon::OutlinedInboxStack)
            ->emptyStateHeading('No invoices waiting for a trip')
            ->emptyStateDescription('Every verified invoice in this warehouse is already assigned.')
            ->headerActions([
                Action::make('done')
                    ->label('Back to trip')
                    ->icon(Heroicon::ArrowUturnLeft)
                    ->color('gray')
                    ->url(fn () => WhdeliverylogResource::getUrl('edit', ['record' => $this->ownerRecord])),
            ])
            ->recordActions([
                Action::make('addinvoice')
                    ->label('Add')
                    ->button()
                    ->size('sm')
                    ->icon(Heroicon::Plus)
                    ->action(fn (Invoice $record) => $this->assignAndNotify(
                        fn () => app(TripAssignment::class)->addToWarehouseTrip($this->ownerTrip(), [$record]),
                        1,
                    )),
            ], position: RecordActionsPosition::BeforeColumns)
            ->toolbarActions([
                BulkActionGroup::make([
                    BulkAction::make('addSelected')
                        ->label('Add to trip')
                        ->icon(Heroicon::PlusCircle)
                        ->color('primary')
                        ->deselectRecordsAfterCompletion()
                        ->action(fn (Collection $records) => $this->assignAndNotify(
                            fn () => app(TripAssignment::class)->addToWarehouseTrip($this->ownerTrip(), $records),
                            $records->count(),
                        )),
                    ExportBulkAction::make()
                        ->label('Export')
                        ->color('success')
                        ->icon(Heroicon::CloudArrowDown)
                        ->exporter(RouteinvoiceExporter::class),
                ]),
            ]);
    }
}
DISPATCH_FILE_END_1

# ---------------------------------------------------------------- app/Support/Trips/AssignFilters.php
mkdir -p 'app/Support/Trips'
cat > 'app/Support/Trips/AssignFilters.php' <<'DISPATCH_FILE_END_2'
<?php

namespace App\Support\Trips;

use App\Models\Deliverylog;
use App\Models\Hubs\HubArea;
use App\Models\Invoice;
use App\Support\Hubs\HubAreas;
use App\Support\Warehouses\Coverage;
use Illuminate\Support\Facades\Schema;

/**
 * Part 102 (board 138b): Assign boxes opens already filtered, like the delivery route (🛣️):
 * a trip to a hub shows the boxes of that hub's Hub areas (🏠), a warehouse transfer shows the
 * boxes of the receiving warehouse's Warehouse coverage (🏭). A filter only: nothing is put on the trip.
 */
class AssignFilters
{
    /** @var array<string, list<int>> per-request memo */
    protected static array $memo = [];

    protected static ?int $memoApp = null;

    protected static function fresh(): void
    {
        if (static::$memoApp !== spl_object_id(app())) {
            [static::$memo, static::$memoApp] = [[], spl_object_id(app())];
        }
    }

    /** The hub a delivery trip goes to, when it is another hub that has areas. */
    public static function hubOfTrip(?Deliverylog $trip): ?int
    {
        if (! $trip || ! HubAreas::ready()) {
            return null;
        }
        $to = (int) $trip->assigned_to;
        if (! $to || $to === (int) $trip->logistichub_id) {
            return null; // direct (the warehouse's own hub)
        }

        return HubArea::query()->where('logistichub_id', $to)->exists() ? $to : null;
    }

    /** Invoice ids in this warehouse, still to deliver, that the hub's areas cover. @return list<int> */
    public static function hubIds(int $warehouseId, int $hubId): array
    {
        static::fresh();

        return static::$memo['hub|'.$warehouseId.'|'.$hubId] ??= (function () use ($warehouseId, $hubId) {
            $map = HubAreas::map();
            if ($map === []) {
                return [];
            }

            return static::waiting($warehouseId, 'is_assigned')
                ->filter(function (Invoice $i) use ($map, $hubId) {
                    $i->setRelation('barangayFill', null);

                    return HubAreas::hubOf($i, $map) === $hubId;
                })->pluck('id')->map(fn ($id) => (int) $id)->values()->all();
        })();
    }

    /** The receiving warehouse of a transfer, when it has its own coverage. */
    public static function coverageOfTrip($trip): ?int
    {
        $to = (int) ($trip?->warehouse_id ?? 0);

        return $to && Coverage::ready() && Coverage::covers($to) ? $to : null;
    }

    /** Invoice ids here whose home (Warehouse coverage) is the receiving warehouse. @return list<int> */
    public static function coverageIds(int $here, int $to): array
    {
        static::fresh();

        return static::$memo['wh|'.$here.'|'.$to] ??= static::waiting($here, 'wh_is_assigned')
            ->filter(fn (Invoice $i) => (int) Coverage::homeOf($i->receiver_province, $i->receiver_city) === $to)
            ->pluck('id')->map(fn ($id) => (int) $id)->values()->all();
    }

    /** Boxes in a warehouse that are still to deliver and not on a trip of that kind. */
    protected static function waiting(int $warehouseId, string $assignedColumn)
    {
        $cols = ['id', 'receiver_province', 'receiver_city'];
        if (Schema::hasColumn('invoices', 'receiver_barangay')) {
            $cols[] = 'receiver_barangay';
        }

        return Invoice::query()->where('warehouse_id', $warehouseId)
            ->where(fn ($q) => $q->where($assignedColumn, false)->orWhereNull($assignedColumn))
            ->where(fn ($q) => $q->where('is_delivered', false)->orWhereNull('is_delivered'))
            ->get($cols);
    }
}
DISPATCH_FILE_END_2

# ---------------------------------------------------------------- app/Support/Warehouses/Coverage.php
mkdir -p 'app/Support/Warehouses'
cat > 'app/Support/Warehouses/Coverage.php' <<'DISPATCH_FILE_END_3'
<?php

namespace App\Support\Warehouses;

use App\Models\Invoice;
use App\Models\User;
use App\Models\Warehouse;
use App\Models\Warehouses\CoverageRequest;
use App\Models\Warehouses\WarehouseCoverage;
use App\Support\Boxes\Sections;
use App\Support\Maps\Barangays;
use Illuminate\Support\Collection;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schema;
use Illuminate\Support\Str;

/**
 * Which warehouse delivers each province. A province has one warehouse; town exceptions win;
 * every other province belongs to the default warehouse. Nothing changes until coverage is set.
 */
class Coverage
{
    protected static ?array $memo = null;

    public static function ready(): bool
    {
        return Schema::hasTable('warehouse_coverages');
    }

    public static function forget(): void
    {
        static::$memo = null;
    }

    /** @return array{provinces: array<string,int>, towns: array<string,int>, default: ?int} */
    protected static function map(): array
    {
        if (static::$memo !== null) {
            return static::$memo;
        }
        if (! static::ready()) {
            return static::$memo = ['provinces' => [], 'towns' => [], 'default' => null];
        }
        $rows = WarehouseCoverage::all();

        return static::$memo = [
            'provinces' => $rows->whereNull('city_key')->mapWithKeys(fn ($r) => [$r->province_key => (int) $r->warehouse_id])->all(),
            'towns' => $rows->whereNotNull('city_key')->mapWithKeys(fn ($r) => [$r->province_key.'|'.$r->city_key => (int) $r->warehouse_id])->all(),
            'default' => static::defaultId(),
        ];
    }

    /** Part 102: this warehouse has its own provinces or towns (not only "the rest"). */
    public static function covers(?int $warehouseId): bool
    {
        if (! $warehouseId) {
            return false;
        }
        $m = static::map();

        return in_array((int) $warehouseId, $m['provinces'], true) || in_array((int) $warehouseId, $m['towns'], true);
    }

    /** Coverage is in use once any province or town is set. */
    public static function active(): bool
    {
        $m = static::map();

        return $m['provinces'] !== [] || $m['towns'] !== [];
    }

    public static function defaultId(): ?int
    {
        if (! Schema::hasTable('warehouses')) {
            return null;
        }
        $q = Warehouse::query();

        return (Schema::hasColumn('warehouses', 'is_default') ? (clone $q)->where('is_default', true)->value('id') : null) ?? $q->orderBy('id')->value('id');
    }

    public static function key(?string $province): string
    {
        return Sections::clean($province);
    }

    /** The warehouse that delivers this place (null when coverage is not used). */
    public static function homeOf(?string $province, ?string $city = null): ?int
    {
        if (! static::active()) {
            return null;
        }
        $m = static::map();
        $pk = static::key($province);
        $ck = Barangays::cityKey($city);

        return $m['towns'][$pk.'|'.$ck] ?? $m['provinces'][$pk] ?? $m['default'];
    }

    public static function home(?Invoice $i): ?int
    {
        return $i ? static::homeOf($i->receiver_province, $i->receiver_city) : null;
    }

    /** The box is at the wrong warehouse: it must be transferred to its home. */
    public static function transferTo(?Invoice $i, ?int $here): ?int
    {
        $home = static::home($i);

        return $home && $here && $home !== (int) $here ? $home : null;
    }

    public static function name(?int $warehouseId): string
    {
        return $warehouseId ? (string) (Warehouse::find($warehouseId)?->name ?? 'warehouse #'.$warehouseId) : '';
    }

    /** Provinces seen in the manifests, for the add list. */
    public static function knownProvinces(): array
    {
        return DB::table('invoices')->where('receiver_province', '!=', '')->distinct()->limit(3000)->pluck('receiver_province')
            ->map(fn ($p) => Str::title(static::key($p)))->filter()->unique()->sort()->values()->all();
    }

    public static function log(?int $warehouseId, string $text, ?User $by): void
    {
        DB::table('coverage_log')->insert(['warehouse_id' => $warehouseId, 'text' => Str::limit($text, 195), 'user_id' => $by?->id, 'created_at' => now(), 'updated_at' => now()]);
    }

    /**
     * Give a province (or a town of it) to a warehouse.
     *
     * @return array{ok: bool, owner: ?int} owner = the warehouse that has it now (when not ok)
     */
    public static function add(int $warehouseId, string $province, ?string $city, ?User $by, bool $force = false): array
    {
        $pk = static::key($province);
        if ($pk === '') {
            return ['ok' => false, 'owner' => null];
        }
        $ck = filled($city) ? Barangays::cityKey($city) : null;
        $existing = WarehouseCoverage::where('province_key', $pk)->where(fn ($q) => $ck ? $q->where('city_key', $ck) : $q->whereNull('city_key'))->first();
        if ($existing && (int) $existing->warehouse_id === $warehouseId) {
            return ['ok' => true, 'owner' => $warehouseId];
        }
        // a province belongs to someone else (explicitly, or as the default warehouse's): ask first
        $owner = $existing?->warehouse_id ?? (! $ck && static::active() && static::defaultId() !== $warehouseId && static::hasBoxes($pk) ? static::defaultId() : null);
        if ($owner && (int) $owner !== $warehouseId && ! $force) {
            return ['ok' => false, 'owner' => (int) $owner];
        }
        $existing?->delete();
        WarehouseCoverage::create(['warehouse_id' => $warehouseId, 'province' => Str::title($pk), 'province_key' => $pk,
            'city' => $ck ? Str::title(Str::squish($city)) : null, 'city_key' => $ck, 'user_id' => $by?->id]);
        static::log($warehouseId, static::name($warehouseId).': + '.($ck ? Str::title(Str::squish($city)).', ' : '').Str::title($pk), $by);
        static::forget();

        return ['ok' => true, 'owner' => null];
    }

    /** Only provinces that have boxes count as "the default warehouse's" when someone takes them. */
    protected static function hasBoxes(string $pk): bool
    {
        return DB::table('invoices')->where('receiver_province', 'like', '%'.Str::before($pk, ' ').'%')->exists();
    }

    public static function remove(WarehouseCoverage $row, ?User $by): void
    {
        static::log($row->warehouse_id, static::name($row->warehouse_id).': − '.($row->city ? $row->city.', ' : '').$row->province, $by);
        $row->delete();
        static::forget();
    }

    public static function request(int $warehouseId, string $province, int $from, ?User $by): CoverageRequest
    {
        return CoverageRequest::firstOrCreate(['warehouse_id' => $warehouseId, 'province_key' => static::key($province), 'status' => 'pending'],
            ['from_warehouse_id' => $from, 'province' => Str::title(static::key($province)), 'user_id' => $by?->id]);
    }

    public static function decide(CoverageRequest $r, bool $yes, ?User $by): void
    {
        if ($yes) {
            static::add($r->warehouse_id, $r->province, null, $by, true);
        }
        $r->update(['status' => $yes ? 'approved' : 'refused', 'decided_by' => $by?->id, 'decided_at' => now()]);
        static::log($r->warehouse_id, $r->province.' → '.static::name($r->warehouse_id).': '.($yes ? 'approved' : 'refused'), $by);
    }

    /** Boxes physically at $here that belong to another warehouse, waiting to be transferred. */
    public static function waitingTransfer(int $here): Collection
    {
        if (! static::active()) {
            return collect();
        }

        return Invoice::where('warehouse_id', $here)->where('is_verified', true)->where('is_delivered', false)
            ->where('is_assigned', false)->where('wh_is_assigned', false)
            ->get(['id', 'invoice', 'receiver_province', 'receiver_city', 'verified_at', 'created_at', 'container_id'])
            ->map(fn ($i) => ['inv' => $i, 'home' => static::home($i)])
            ->filter(fn ($x) => $x['home'] && $x['home'] !== $here)->values();
    }

    /** Boxes on a transfer coming to $wh, not received yet. */
    public static function arriving(int $wh): int
    {
        return DB::table('whtripinvoices as w')->join('whdeliverylogs as d', 'd.id', '=', 'w.whdeliverylog_id')
            ->where('d.warehouse_id', $wh)->where('w.is_unloaded', false)->count();
    }

    /** Boxes of a container by home warehouse: [warehouse_id => count]. */
    public static function containerSplit(int $containerId): array
    {
        return Invoice::where('container_id', $containerId)->get(['receiver_province', 'receiver_city'])
            ->countBy(fn ($i) => static::homeOf($i->receiver_province, $i->receiver_city) ?? 0)->all();
    }
}
DISPATCH_FILE_END_3

# ---------------------------------------------------------------- tests/Feature/AssignFiltersPart102Test.php
mkdir -p 'tests/Feature'
cat > 'tests/Feature/AssignFiltersPart102Test.php' <<'DISPATCH_FILE_END_4'
<?php

use App\Filament\Warehouse\Pages\Hubroute;
use App\Filament\Warehouse\Pages\Routeinvoice;
use App\Models\Deliverylog;
use App\Models\Invoice;
use App\Models\Logistichub;
use App\Models\User;
use App\Models\Warehouse;
use App\Models\Whdeliverylog;
use App\Support\Hubs\HubAreas;
use App\Support\Trips\AssignFilters;
use App\Support\Warehouses\Coverage;
use Database\Seeders\DemoSeeder;
use Filament\Facades\Filament;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Livewire\Livewire;

uses(RefreshDatabase::class);

/** Part 102 (board 138b): Assign boxes opens filtered by Hub areas (🏠) or Warehouse coverage (🏭). */
beforeEach(function () {
    $this->seed(DemoSeeder::class);
    $this->wh = Warehouse::firstOrFail();
    $this->user = User::where('email', 'warehouse@example.com')->firstOrFail();
    $this->user->forceFill(['warehouse_id' => $this->wh->id])->save();
    $this->actingAs($this->user);
    Filament::setCurrentPanel(Filament::getPanel('warehouse'));
    Invoice::query()->update(['is_assigned' => true, 'wh_is_assigned' => true]);
    $base = Invoice::firstOrFail();
    $this->box = function (string $prov, string $city, string $no) use ($base) {
        $i = $base->replicate();
        $i->forceFill(['invoice' => $no, 'receiver_province' => $prov, 'receiver_city' => $city, 'is_verified' => true, 'is_assigned' => false,
            'wh_is_assigned' => false, 'is_delivered' => false, 'warehouse_id' => $this->wh->id, 'set_key' => null])->save();

        return $i->fresh();
    };
    $this->ben = ($this->box)('Benguet', 'La Trinidad', 'H-1001');
    $this->tar = ($this->box)('Tarlac', 'Tarlac City', 'H-1002');
    $this->mm = ($this->box)('Metro Manila', 'Makati', 'H-1003');
});

it('opens Assign for a trip to a hub with only the boxes of its areas', function () {
    $hub = Logistichub::where('is_company', true)->firstOrFail();
    $hub->forceFill(['is_active' => true])->saveQuietly();
    HubAreas::add($hub->id, 'Benguet', null, null, $this->user);
    $trip = Deliverylog::create(['trip_day' => 1, 'eta' => today()->addDay(), 'departure_date' => today(), 'logistichub_id' => $this->user->logistichub_id,
        'assigned_to' => $hub->id, 'user_id' => $this->user->id, 'made_by' => 'manual']);

    expect(AssignFilters::hubOfTrip($trip))->toBe($hub->id)
        ->and(AssignFilters::hubIds($this->wh->id, $hub->id))->toBe([$this->ben->id]);

    Livewire::withQueryParams(['ownerRecord' => $trip->id])->test(Hubroute::class)
        ->assertSee('of its areas waiting')
        ->assertCanSeeTableRecords([$this->ben])->assertCanNotSeeTableRecords([$this->mm])
        ->removeTableFilter('hubarea')->assertCanSeeTableRecords([$this->mm]);
    Livewire::withQueryParams([]);
});

it('has no hub filter on a direct trip', function () {
    $trip = Deliverylog::create(['trip_day' => 1, 'eta' => today()->addDay(), 'departure_date' => today(), 'logistichub_id' => $this->user->logistichub_id,
        'assigned_to' => $this->user->logistichub_id, 'user_id' => $this->user->id, 'made_by' => 'manual']);
    expect(AssignFilters::hubOfTrip($trip))->toBeNull();
});

it('opens Assign for a transfer with only the boxes of the receiving warehouse coverage', function () {
    if (! Coverage::ready()) {
        $this->markTestSkipped('no coverage table');
    }
    $w2 = $this->wh->replicate();
    $w2->forceFill(['name' => 'Warehouse 2 Tarlac'] + (\Illuminate\Support\Facades\Schema::hasColumn('warehouses', 'is_default') ? ['is_default' => false] : []))->save();
    Coverage::add($w2->id, 'Tarlac', null, $this->user, true);
    Coverage::forget();
    $wt = Whdeliverylog::create(['truck_id' => \App\Models\Truck::value('id'), 'warehouse_id' => $w2->id, 'user_whid' => $this->wh->id,
        'departure_date' => today(), 'delivery_date' => today(), 'is_active' => true, 'user_id' => $this->user->id]);

    expect(AssignFilters::coverageIds($this->wh->id, $w2->id))->toBe([$this->tar->id]);
    Livewire::withQueryParams(['ownerRecord' => $wt->id])->test(Routeinvoice::class)
        ->assertSee('here belong to it')
        ->assertCanSeeTableRecords([$this->tar])->assertCanNotSeeTableRecords([$this->mm]);
    Livewire::withQueryParams([]);
});
DISPATCH_FILE_END_4

echo "▶ Clearing caches"
php artisan optimize:clear
php artisan queue:restart >/dev/null 2>&1 || true   # the worker picks up the new code

echo "▶ Running the tests"
php artisan test --filter="AssignFiltersPart102Test|RoutesPart55Test" || echo "Some tests failed — send the red text for help."

echo
echo "✓ Done. Backup: $BACKUP"
