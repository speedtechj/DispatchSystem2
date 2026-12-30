#!/usr/bin/env bash
#
# Dispatch System — Part 161: same number boxes
# Only the files changed in this step; the rest of your project is left as it is.
#
#   cd /var/www/vhosts/icargoxpress.net/wmsv2.icargoxpress.net   (or your project folder)
#   bash part161-same-number.sh

set -euo pipefail
[ -f artisan ] || { echo "Run this from inside your DispatchSystem project folder (the one with 'artisan')."; exit 1; }

STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP="../DispatchSystem-backup-$STAMP.tar.gz"
echo "▶ Backing up the files this update changes to $BACKUP"
# Part 160: only the files this update changes (not the whole project and its photos): seconds, not minutes
DS_FILES=('app/Filament/Imports/InvoiceImporter.php' 'app/Filament/Pages/OldOpenBoxes.php' 'app/Filament/Shared/LoadTripPage.php' 'app/Support/Boxes/OldBoxes.php' 'app/Support/Connectors/DeliveredGuard.php' 'app/Support/Connectors/Sender.php' 'database/migrations/2026_12_30_000088_old_open_boxes_part161.php' 'resources/views/filament/boxes/old-open-boxes.blade.php' 'routes/console.php' 'tests/Feature/OldOpenBoxesPart161Test.php')
DS_HAVE=(); for f in "${DS_FILES[@]}"; do [ -e "$f" ] && DS_HAVE+=("$f"); done
if [ ${#DS_HAVE[@]} -gt 0 ]; then tar -czf "$BACKUP" "${DS_HAVE[@]}"; else tar -czf "$BACKUP" --files-from /dev/null; fi
{ ls -1t ../DispatchSystem-backup-*.tar.gz 2>/dev/null || true; } | tail -n +6 | while read -r f; do rm -f "$f"; done   # keep the last 5

echo "▶ Writing 10 files (next to the old ones first, then all at once)"

# ---------------------------------------------------------------- app/Filament/Imports/InvoiceImporter.php
mkdir -p 'app/Filament/Imports'
cat > 'app/Filament/Imports/InvoiceImporter.php.ds-new' <<'DISPATCH_FILE_END_0'
<?php

namespace App\Filament\Imports;


use App\Models\Invoice;
use App\Models\Container;
use Filament\Actions\Imports\Importer;
use Filament\Actions\Imports\ImportColumn;
use Filament\Actions\Imports\Models\Import;
use Filament\Resources\RelationManagers\RelationManager;

class InvoiceImporter extends Importer
{
    protected static ?string $model = Invoice::class;

    public static function getColumns(): array
    {
        return [
            // ImportColumn::make('container_id'),

//    ->castStateUsing(function (float $state): ?float {
//         if (blank($state)) {
//             return null;
//         }

//         return 3;
//     }),
            ImportColumn::make('invoice')->guess(['invoice', 'invoice no', 'invoice no.', 'invoice number', 'inv no', 'box no', 'box number']) // Part 84
            ->requiredMapping(),
            ImportColumn::make('batchno')->guess(['batch no', 'batch no.', 'batch', 'batch number'])
             ->requiredMapping()
                ->rules(['max:255']),
            ImportColumn::make('sender_name')->guess(['sender', 'sender name', 'shipper', 'shipper name'])
                ->requiredMapping()
                ->rules(['required', 'max:255']),
            ImportColumn::make('receiver_name')->guess(['receiver', 'receiver name', 'consignee', 'consignee name', 'recipient'])
                ->requiredMapping()
                ->rules(['required', 'max:255']),
            ImportColumn::make('receiver_address')->guess(['address', 'receiver address', 'street', 'consignee address'])
                ->requiredMapping()
                ->rules(['required', 'max:255']),
            ImportColumn::make('receiver_province')->guess(['province', 'receiver province'])
                ->requiredMapping()
                ->rules(['required', 'max:255']),
            ImportColumn::make('receiver_city')->guess(['city', 'receiver city', 'municipality', 'city/municipality', 'town'])
                ->requiredMapping()
                ->rules(['required', 'max:255']),
            ImportColumn::make('receiver_barangay')->guess(['barangay', 'brgy', 'receiver barangay'])
                ->requiredMapping()
                ->rules(['required', 'max:255']),
            ImportColumn::make('receiver_mobile_no')->guess(['mobile number', 'mobile no', 'mobile no.', 'mobile', 'cellphone', 'cell no', 'contact no', 'contact no.', 'contact number', 'phone'])
                ->requiredMapping()
                ->rules(['required', 'max:255']),
            ImportColumn::make('receiver_home_no')->guess(['home number', 'home no', 'home no.', 'home phone', 'landline', 'tel no'])
                ->requiredMapping(),
            ImportColumn::make('boxtype')->guess(['box type', 'boxtype', 'box_type', 'box size', 'type of box'])
                ->requiredMapping(),

            ImportColumn::make('routearea_id')->guess(['route id', 'route', 'route area', 'area'])
                ->requiredMapping(),
             ImportColumn::make('location_code')->guess(['location code', 'location'])
                ->requiredMapping()
            //     ->rules(['required', 'max:255']),
            // ImportColumn::make('routearea')
            //     ->numeric()
            //     ->rules(['integer']),
            // ImportColumn::make('is_verified')
            //     ->boolean()
            //     ->rules(['required', 'boolean']),
            // ImportColumn::make('is_delivered')

            //     ->boolean()
            //     ->rules(['required', 'boolean']),
            // ImportColumn::make('is_assigned')

            //     ->boolean()
            //     ->rules(['required', 'boolean']),
        ];
    }



    public function resolveRecord(): ?Invoice
    {

        // return Invoice::firstOrNew([
        //     // Update existing records, matching them by `$this->data['column_name']`
        //     // 'email' => $this->data['email'],
        // ],[
        //     'container_id' => 3,
        // ]);
        // dd($this->data['boxtype']);





        // the same box twice (same number, receiver and sender in this container): a copied row, skip it (board 58).
        // Same number with another receiver is a real second box: it is saved, and the scans ask Which one?
        if (Invoice::where('container_id', $this->options['container_id'])->where('invoice', trim((string) ($this->data['invoice'] ?? '')))
            ->where('receiver_name', trim((string) ($this->data['receiver_name'] ?? '')))->where('sender_name', trim((string) ($this->data['sender_name'] ?? '')))->exists()) {
            return null;
        }

        return new Invoice([
            'container_id' =>   $this->options['container_id'],
            'warehouse_id' =>   $this->options['warehouse_id'],

        ]);
        // return new Invoice();
    }


    public static function getCompletedNotificationBody(Import $import): string
    {
        $body = 'Your invoice import has completed and ' . number_format($import->successful_rows) . ' ' . str('row')->plural($import->successful_rows) . ' imported.';

        if ($failedRowsCount = $import->getFailedRowsCount()) {
            $body .= ' ' . number_format($failedRowsCount) . ' ' . str('row')->plural($failedRowsCount) . ' failed to import.';
        }
        // Part 161: a number already on another open box (an old one to close, or a new one: both kept)
        try {
            $same = \App\Support\Boxes\OldBoxes::sameNumberSince($import->created_at ?? now()->subHour());
            if ($same['old']->isNotEmpty() || $same['new']->isNotEmpty()) {
                $body .= ' Same number: ' . $same['old']->count() . ' old open ' . str('box')->plural($same['old']->count()) . ' to close, '
                    . $same['new']->count() . ' also on a new box. Open Old open boxes: ' . \App\Filament\Pages\OldOpenBoxes::getUrl(['since' => ($import->created_at ?? now()->subHour())->toDateTimeString()], panel: 'admin');
            }
        } catch (\Throwable $e) {
            report($e);
        }

        return $body;
    }

}
DISPATCH_FILE_END_0

# ---------------------------------------------------------------- app/Filament/Pages/OldOpenBoxes.php
mkdir -p 'app/Filament/Pages'
cat > 'app/Filament/Pages/OldOpenBoxes.php.ds-new' <<'DISPATCH_FILE_END_1'
<?php

namespace App\Filament\Pages;

use App\Models\AppSetting;
use App\Models\Invoice;
use App\Support\Boxes\OldBoxes;
use App\Support\Connectors\DeliveredGuard;
use Filament\Notifications\Notification;
use Filament\Pages\Page;
use Illuminate\Support\Facades\Auth;

/**
 * Part 161 (board 170): same number on two boxes. Old open boxes (delivered long ago, still open here) are closed
 * so they are never planned, scanned or sent again. The switches for the connector check and the Scan app live here.
 */
class OldOpenBoxes extends Page
{
    protected string $view = 'filament.boxes.old-open-boxes';

    protected static string|\BackedEnum|null $navigationIcon = 'heroicon-o-archive-box-x-mark';

    protected static ?string $navigationLabel = 'Old open boxes';

    protected static ?string $title = 'Old open boxes';

    protected static ?string $slug = 'old-open-boxes';

    protected static ?int $navigationSort = 62;

    public int $days = 120;

    public bool $auto = false;

    public string $guard = 'watch';

    public bool $strict = true;

    public string $since = '';

    public static function canAccess(): bool
    {
        return OldBoxes::ready() && (bool) Auth::user()?->hasRole('super_admin');
    }

    public function mount(): void
    {
        $this->days = OldBoxes::days();
        $this->auto = OldBoxes::auto();
        $this->guard = DeliveredGuard::mode();
        $this->strict = (bool) AppSetting::get('scan.same_number_strict', true);
        $this->since = (string) request()->query('since', '');
    }

    public function saveSettings(): void
    {
        AppSetting::put('boxes.old_days', max(30, min(720, $this->days)));
        AppSetting::put('boxes.old_auto', $this->auto);
        AppSetting::put('connectors.delivered_guard', in_array($this->guard, ['off', 'watch', 'on'], true) ? $this->guard : 'watch');
        AppSetting::put('scan.same_number_strict', $this->strict);
        Notification::make()->title('Saved')->success()->send();
    }

    public function closeOne(int $id): void
    {
        $n = OldBoxes::close([$id], Auth::user(), 'Closed by hand: old open box');
        Notification::make()->title($n ? 'Box closed' : 'Not closed: it is no longer an old open box')->{$n ? 'success' : 'warning'}()->send();
    }

    public function closeAll(): void
    {
        $n = OldBoxes::close(OldBoxes::query()->limit(5000)->pluck('invoices.id')->all(), Auth::user(), 'Closed by hand: old open box', false);
        Notification::make()->title($n.' old boxes closed')->success()->send();
    }

    public function closeOldOfImport(): void
    {
        $pairs = $this->since ? OldBoxes::sameNumberSince(\Illuminate\Support\Carbon::parse($this->since))['old'] : collect();
        $n = OldBoxes::close($pairs->map(fn ($p) => $p[1]->id)->unique()->values()->all(), Auth::user(), 'Closed at import: a new box has the same number');
        Notification::make()->title($n.' old boxes closed')->success()->send();
    }

    public function reopen(int $id): void
    {
        $i = Invoice::query()->find($id);
        $ok = $i && OldBoxes::reopen($i, Auth::user());
        Notification::make()->title($ok ? 'Box open again' : 'Not changed')->{$ok ? 'success' : 'warning'}()->send();
    }

    protected function getViewData(): array
    {
        $q = OldBoxes::query();
        $names = \App\Models\Consolidator::query()->pluck('company_name', 'code');
        $byWho = (clone $q)->toBase()->selectRaw('location_code, count(*) as n')->groupBy('location_code')->orderByDesc('n')->pluck('n', 'location_code');
        $pairs = $this->since ? OldBoxes::sameNumberSince(\Illuminate\Support\Carbon::parse($this->since)) : null;

        return [
            'total' => (int) $byWho->sum(),
            'byWho' => $byWho->map(fn ($n, $c) => ['name' => $names[$c] ?? $c, 'n' => (int) $n])->values()->all(),
            'rows' => (clone $q)->with('container:id,container_no')->orderBy('invoices.id')->limit(100)->get(['invoices.id', 'invoice', 'location_code', 'container_id', 'created_at']),
            'names' => $names,
            'pairs' => $pairs,
            'closed' => Invoice::query()->whereNotNull('closed_at')->latest('closed_at')->limit(30)->get(['id', 'invoice', 'location_code', 'closed_at', 'closed_note']),
            'guardInfo' => DeliveredGuard::summary(),
            'lastAuto' => AppSetting::get('boxes.old_last_auto'),
        ];
    }
}
DISPATCH_FILE_END_1

# ---------------------------------------------------------------- app/Filament/Shared/LoadTripPage.php
mkdir -p 'app/Filament/Shared'
cat > 'app/Filament/Shared/LoadTripPage.php.ds-new' <<'DISPATCH_FILE_END_2'
<?php

namespace App\Filament\Shared;

use App\Filament\Concerns\ScansInvoices;
use App\Models\Deliverylog;
use App\Models\Invoice;
use Filament\Notifications\Notification;
use App\Models\Tripinvoice;
use App\Models\Boxes\SetSplit;
use App\Models\User;
use App\Services\TripAssignment;
use App\Support\Boxes\BoxSets;
use App\Support\Maps\LoadOrder;
use App\Support\Maps\TripSorter;
use Filament\Forms\Components\Select;
use Filament\Pages\Page;
use Filament\Schemas\Schema;
use Filament\Support\Icons\Heroicon;
use Illuminate\Database\Eloquent\Builder;
use Illuminate\Support\Collection;
use Illuminate\Support\Facades\Auth;

/**
 * Scan station: crew scans each box as it goes onto the truck of a trip.
 *
 * Used by the admin hub (Scanload), the warehouse hub (Hubloaded) and partner
 * hubs (LoadTruck, which loads boxes handed over to the hub's own trips).
 */
abstract class LoadTripPage extends Page
{
    use ScansInvoices;
    use \App\Filament\Concerns\BypassesTripRules;

    protected string $view = 'filament.pages.scanload';

    protected static string|\BackedEnum|null $navigationIcon = Heroicon::OutlinedArrowUpTray;

    /** Partner-hub mode: invoices are linked via deliveryloghub_id / is_loaded_hub. */
    protected static bool $atHub = false;

    /** Set by "Load it anyway" after a "too early" warning. */
    public bool $forceLoad = false;

    /** The last box that was too early to load (see LoadOrder). */
    public ?array $early = null;

    /** Where the box just loaded goes: ['zone' => 'front', 'stop' => 7]. */
    public ?array $spot = null;

    /** The box is for another hub than the trip goes to. */
    public ?array $wrongHub = null;

    /** The box's set on this truck: "Maria Santos · 2 of 3 · still to load X-103 (C)". */
    public ?array $setInfo = null;

    public function mount(): void
    {
        $this->form->fill();
    }

    protected function tripColumn(): string
    {
        return static::$atHub ? 'deliveryloghub_id' : 'deliverylog_id';
    }

    protected function loadedColumn(): string
    {
        return static::$atHub ? 'is_loaded_hub' : 'is_loaded';
    }

    protected function tripOptionsQuery(): Builder
    {
        return \App\Support\Trips\ScanTrips::limit(Deliverylog::query(), 'delivery') // Part 81: new-system trips only
            ->with('destination:id,hub_name')
            ->where('logistichub_id', Auth::user()->logistichub_id)
            ->whereNotNull('truck_id')
            ->where('is_active', true)
            // board 62: a trip that goes with another truck is loaded on that truck's trip
            ->when(! static::$atHub, fn ($q) => $q->whereNotIn('id', \App\Support\Shipping\SeaTrucks::riderTripIds()))
            ->latest('id');
    }

    /** @var array<int, list<int>> */
    protected array $carriedCache = [];

    /** @return list<int> the trips this truck carries (board 62), or just this trip */
    protected function carried(int $tripId): array
    {
        return static::$atHub ? [$tripId] : ($this->carriedCache[$tripId] ??= \App\Support\Shipping\SeaTrucks::carriedBy($tripId));
    }

    public function form(Schema $schema): Schema
    {
        return $schema
            ->statePath('data')
            ->components([
                Select::make('deliverylog_id')
                    ->label('Trip')
                    ->placeholder('Choose the trip you are loading')
                    ->searchable()
                    ->live()
                    ->required()
                    ->afterStateUpdated(fn () => $this->reset('lastInvoiceId', 'lastStatus', 'lastMessage'))
                    ->options(fn () => $this->tripOptionsQuery()
                        ->get()
                        ->mapWithKeys(fn (Deliverylog $trip) => [
                            $trip->id => $trip->trip_number.($trip->destination ? ' → '.$trip->destination->hub_name : ''),
                        ])),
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

    /** The selected trip, re-checked against what this user may load. */
    protected function selectedTrip(): ?Deliverylog
    {
        return $this->tripOptionsQuery()->find($this->data['deliverylog_id'] ?? null);
    }

    protected function handleScan(string $code): void
    {
        $trip = $this->selectedTrip();

        if (! $trip) {
            $this->scanResult('danger', 'That trip is no longer open for loading.');

            return;
        }

        // board 58: two boxes with this number on the trip still to load → Which one? (the receiver on the sticker)
        $sameRows = Tripinvoice::with('invdata')->whereIn($this->tripColumn(), $this->carried($trip->id))->where('invoice', $code)->orderBy('id')->get();
        $tripinvoice = $this->whichRow($code, $sameRows, fn ($r) => $r->invdata, fn ($r) => (bool) $r->{$this->loadedColumn()});
        if ($tripinvoice === false) {
            return;
        }
        $sameOnTrip = $sameRows->count();

        $this->bypass = null;
        // Part 161: not on this trip and two open boxes carry the number: never guess which one goes on the truck
        if (! $tripinvoice && (bool) \App\Models\AppSetting::get('scan.same_number_strict', true)
            && \App\Support\Boxes\SameNumber::active($code)->count() > 1) {
            $this->scanResult('danger', $code.': 2 boxes have this number and neither is on this trip. Put the right box on the trip first (Plan trips), then scan again.');

            return;
        }
        $box = $tripinvoice?->invdata ?? \App\Support\Boxes\SameNumber::best($code, Auth::user()?->warehouse_id);
        // Truck full: the box does not fit in the truck's space (only for trucks with a space set).
        if ($box && ! static::$atHub && ! $tripinvoice?->{$this->loadedColumn()} && ($full = \App\Support\Trips\TripSpace::overFull($trip, $box))
            && ! $this->skips('truck_full', $trip->id, $box->id)) {
            $this->early = null;
            $this->wrongHub = ['kind' => 'full', 'code' => $code, 'for' => $full['used'].' of '.$full['cap'].' space used', 'section' => $box->whSection?->code ?? '—',
                'color' => $box->whSection?->color, 'trip' => $trip->trip_number, 'space' => $full['space'], 'province' => $box->receiver_province];
            $this->scanResult('warning', "Truck full: {$code} does not fit ({$full['used']} of {$full['cap']} space used).", $box);

            return;
        }

        // Trip planned by city: a waiting box of one of its cities joins the trip now.
        $cityTrip = ! static::$atHub && \App\Support\Trips\CityTrips::isCityTrip($trip);
        if (! $tripinvoice && $cityTrip) {
            [$joined, $why] = \App\Support\Trips\CityTrips::join($trip, $code, $box ? $this->skips('topup_other', $trip->id, $box->id) : $this->forceLoad,
                $box ? $this->skips('direct_hub', $trip->id, $box->id) : false);
            if ($joined) {
                $tripinvoice = $joined;
            } elseif ($why === 'other-city') {
                $inv = \App\Support\Boxes\SameNumber::best($code);
                $place = \Illuminate\Support\Str::title(trim($inv?->receiver_city.', '.$inv?->receiver_province, ', '));
                $this->early = null;
                $this->wrongHub = ['kind' => 'city', 'code' => $code, 'for' => $place, 'section' => $inv?->whSection?->code ?? '—', 'color' => $inv?->whSection?->color,
                    'trip' => \App\Models\TripCity::where('deliverylog_id', $trip->id)->pluck('city')->join(', ')];
                $this->forceLoad = false;
                $this->scanResult('warning', "Other city: {$code} is for {$place}. Trip {$trip->trip_number} goes to {$this->wrongHub['trip']}.", $inv);

                return;
            } elseif (is_string($why) && str_starts_with($why, 'hub:')) {
                // the box goes to a partner hub, or is ours while this trip goes to a hub
                $inv = \App\Support\Boxes\SameNumber::best($code);
                $hubId = (int) substr($why, 4);
                $place = \Illuminate\Support\Str::title(trim($inv?->receiver_city.', '.$inv?->receiver_province, ', '));
                $goes = $hubId ? \App\Support\Hubs\HubAreas::name($hubId) : 'our own trucks (direct to the customer)';
                $this->early = null;
                $this->wrongHub = ['kind' => 'hub', 'code' => $code, 'for' => $place, 'home' => $goes, 'section' => $inv?->whSection?->code ?? '—', 'color' => $inv?->whSection?->color,
                    'trip' => $trip->trip_number];
                $this->forceLoad = false;
                $this->scanResult('warning', "Not for this trip: {$code} ({$place}) goes ".($hubId ? "to {$goes}" : 'with our own trucks').'.', $inv);

                return;
            } elseif ($why) {
                $this->scanResult('danger', $why, $this->invoicesMatching($code)->first());

                return;
            }
        }

        if (! $tripinvoice && static::$atHub && $box && \App\Support\Hubs\HubAreas::ready()
            && ($other = \App\Support\Hubs\HubAreas::hubOf($box)) && $other !== (int) Auth::user()?->logistichub_id) {
            // a box of another hub's area came to this hub by mistake
            $mine = \App\Support\Hubs\HubAreas::name((int) Auth::user()?->logistichub_id);
            $place = \Illuminate\Support\Str::title(trim($box->receiver_city.', '.$box->receiver_province, ', '));
            $this->scanResult('danger', "Not for {$mine}: {$code} is for ".\App\Support\Hubs\HubAreas::name($other)." ({$place}). Not loaded: put it aside and tell the office.", $box);

            return;
        }

        if (! $tripinvoice) {
            $elsewhere = Tripinvoice::with(['deliverylog:id,trip_number', 'invdata'])
                ->where('invoice', $code)
                ->where(fn ($q) => $q->where('is_delivered', false)->orWhereNull('is_delivered'))
                ->latest('id')
                ->first();

            // board 62: on the same sea shipment but another truck
            $otherTruck = $elsewhere && ! static::$atHub && \App\Support\Shipping\SeaTrucks::ready()
                && ($c = \App\Support\Shipping\SeaTrucks::carrierTrip((int) $elsewhere->deliverylog_id)) !== (int) $trip->id
                && \App\Support\Shipping\Shipments::forTrip($c)?->id === \App\Support\Shipping\Shipments::forTrip($trip->id)?->id
                ? \App\Models\Deliverylog::with('truck:id,plate_no')->find($c) : null;
            $this->scanResult(
                'danger',
                $otherTruck
                    ? "Wrong truck: {$code} goes on {$otherTruck->truck?->plate_no} (trip {$otherTruck->trip_number}). Not loaded here."
                    : ($elsewhere
                    ? "{$code} belongs to trip {$elsewhere->deliverylog?->trip_number}, not {$trip->trip_number}."
                    : "{$code} is not on trip {$trip->trip_number}."),
                $elsewhere?->invdata ?? $this->invoicesMatching($code)->first(),
            );

            return;
        }

        if (static::$atHub && \App\Support\Shipping\Shipments::ready() && ($sea = \App\Support\Shipping\Shipments::stillAtSea($tripinvoice))) {
            $this->scanResult('danger', "{$code} is still on sea shipment {$sea->code}".($sea->eta ? ' (arriving about '.$sea->eta->format('M j').')' : '').'. Receive the container first (Scan app → Receive container).', $tripinvoice->invdata);

            return;
        }

        if ($tripinvoice->{$this->loadedColumn()}) {
            $who = $tripinvoice->loaded_by && $tripinvoice->loaded_by !== Auth::id() ? User::find($tripinvoice->loaded_by)?->first_name : null;
            $when = $tripinvoice->loaded_at ? \Illuminate\Support\Carbon::parse($tripinvoice->loaded_at)->format('g:i A') : null;
            $this->scanResult('warning', $sameOnTrip > 1 ? "Already loaded: all {$sameOnTrip} boxes with number {$code} are on the truck. Leave this one." : "{$code} was already loaded".($who ? " by {$who}" : '').($when ? " at {$when}" : '').'. Not counted again.', $tripinvoice->invdata);

            return;
        }

        $this->early = null;
        $this->spot = null;
        $this->wrongHub = null;
        $this->setInfo = null;
        if (! $this->skips('wrong_hub', $trip->id, $tripinvoice->invoice_id) && ($wrong = $this->wrongHubFor($trip, $tripinvoice))) {
            $this->wrongHub = $wrong;
            $this->scanResult('warning', "Wrong hub: {$code} is for {$wrong['for']} (section {$wrong['section']}). This trip goes to {$wrong['trip']}.", $tripinvoice->invdata);

            return;
        }
        if (! $this->skips('load_order', $trip->id, $tripinvoice->invoice_id) && ! $cityTrip && ($early = LoadOrder::tooEarly($trip, $tripinvoice, static::$atHub))) {
            $this->early = $early;
            $this->scanResult('warning', "Too early: {$code} is for stop {$early['stop']}".($early['place'] ? " ({$early['place']})" : '').'. It goes in later, nearer the door. Load stop '.$early['nextStop'].' first.', $tripinvoice->invdata);

            return;
        }
        $this->forceLoad = false;

        app(TripAssignment::class)->markLoaded($tripinvoice, atHub: static::$atHub);
        $tripinvoice->forceFill(['loaded_by' => Auth::id(), 'loaded_at' => now()])->saveQuietly();
        $this->spot = TripSorter::zoneMap($trip)[$tripinvoice->id] ?? null;
        // One container, more hubs: the hub that unloads last goes deep inside.
        if (! $this->spot && ! static::$atHub && \App\Support\Shipping\Shipments::ready()) {
            $this->spot = \App\Support\Shipping\Shipments::loadZone((int) $tripinvoice->deliverylog_id);
        }
        if ($tripinvoice->invdata) {
            $this->setInfo = BoxSets::onTrip($tripinvoice->invdata, $trip, $this->tripColumn(), $this->loadedColumn());
        }

        $done = $sameOnTrip > 1 ? Tripinvoice::whereIn($this->tripColumn(), $this->carried($trip->id))->where('invoice', $code)->where($this->loadedColumn(), true)->count() : 0;
        $this->scanResult('success', "{$code} loaded".$this->whichSuffix($done, $sameOnTrip, $tripinvoice->invdata).'.', $tripinvoice->invdata);
    }

    /** The box's section is for another partner hub than the one this trip goes to. */
    protected function wrongHubFor(Deliverylog $trip, Tripinvoice $tripinvoice): ?array
    {
        $section = $tripinvoice->invdata?->whSection;
        $to = static::$atHub ? null : $trip->assigned_to;
        if (! $section || ! $section->logistichub_id || ! $to || (int) $section->logistichub_id === (int) $to) {
            return null;
        }

        return ['code' => $tripinvoice->invoice, 'for' => $section->name ?: $section->goesTo(), 'section' => $section->code, 'color' => $section->color,
            'trip' => $trip->destination?->hub_name ?? 'another hub'];
    }

    /**
     * Trip by city, every waiting box of its cities loaded, and room left: the best nearby city to top up with.
     *
     * @return array{room: int, key: string, city: string, province: string, boxes: int, days: int, section: ?string}|null
     */
    public function cityTopUp(): ?array
    {
        $trip = $this->selectedTrip();
        if (! $trip || static::$atHub || $trip->is_lock || ! \App\Support\Trips\CityTrips::isCityTrip($trip)) {
            return null;
        }
        $mine = \App\Models\TripCity::where('deliverylog_id', $trip->id)->get();
        $keys = $mine->map(fn ($c) => \Illuminate\Support\Str::lower((string) $c->province).'|'.$c->city_key)->flip();
        $ct = new \App\Support\Trips\CityTrips(Auth::user());
        $places = $ct->places();
        if ($places->contains(fn ($p) => isset($keys[$p['key']])) || ! Tripinvoice::where('deliverylog_id', $trip->id)->where('is_loaded', true)->exists()) {
            return null; // still boxes of its own cities to load
        }
        if (\App\Support\TruckSpace::unlimited($trip->truck)) {
            return null; // Part 116: a no limit truck: no "room for more" suggestion
        }
        $cap = \App\Support\Trips\TripSpace::capacity($trip) ?? \App\Support\TruckSpace::capacity($trip->truck);
        $room = (int) floor($cap - \App\Support\Trips\TripSpace::used($trip));
        if ($room < 5) {
            return null;
        }
        $covered = $ct->covered();
        $prov = \Illuminate\Support\Str::lower((string) $mine->first()?->province);
        $best = $places->reject(fn ($p) => $p['unclear'] || isset($keys[$p['key']]) || isset($covered[$p['key']]) || $p['space'] > $room)
            ->sortBy(fn ($p) => [\Illuminate\Support\Str::lower($p['province']) === $prov ? 0 : 1, -$p['days'], -$p['boxes']])->first();
        if (! $best) {
            return null;
        }
        $section = Invoice::where('is_verified', true)->where('is_assigned', false)->where('receiver_city', 'like', '%'.\Illuminate\Support\Str::before($best['city'], ' ').'%')
            ->whereNotNull('wh_section_id')->with('whSection')->first()?->whSection?->code;

        return ['room' => $room, 'key' => $best['key'], 'city' => $best['city'], 'province' => $best['province'], 'boxes' => $best['boxes'], 'days' => $best['days'], 'section' => $section,
            'same' => \Illuminate\Support\Str::lower($best['province']) === $prov];
    }

    /** Add the suggested city: its boxes join when scanned. */
    public function addTopUpCity(string $key): void
    {
        $trip = $this->selectedTrip();
        $top = $this->cityTopUp();
        if (! $trip || ! $top || $top['key'] !== $key) {
            Notification::make()->title('That top-up is not possible any more.')->warning()->send();

            return;
        }
        \App\Models\TripCity::create(['deliverylog_id' => $trip->id, 'province' => $top['province'], 'city' => $top['city'],
            'city_key' => \Illuminate\Support\Str::after($key, '|'), 'planned_boxes' => $top['boxes']]);
        Notification::make()->title($top['city'].' added to '.$trip->trip_number.': scan its '.$top['boxes'].' boxes'.($top['section'] ? ' (section '.$top['section'].')' : ''))->success()->send();
    }

    /** Customers whose boxes are not all on the truck, for the Done screen. */
    public function openSets(): array
    {
        $trip = $this->selectedTrip();

        return $trip ? BoxSets::openOnTrip($trip, $this->tripColumn(), $this->loadedColumn()) : [];
    }

    /** Why a box of a set stays behind. */
    public function recordSplit(int $invoiceId, string $reason): bool
    {
        $trip = $this->selectedTrip();
        if (! $trip || ! array_key_exists($reason, SetSplit::REASONS)) {
            return false;
        }
        $ok = collect($this->openSets())->pluck('missing')->flatten(1)->contains('id', $invoiceId);
        if (! $ok) {
            return false;
        }
        $need = \App\Support\Trips\TripRules::need('split_set', Auth::user(), $trip->id, $invoiceId);
        $ctx = ['trip_id' => $trip->id, 'trip_number' => $trip->trip_number, 'invoice_id' => $invoiceId, 'box' => Invoice::whereKey($invoiceId)->value('invoice'), 'data' => ['split' => $reason]];
        if ($need === 'office') {
            \App\Support\Trips\TripRules::ask('split_set', Auth::user(), SetSplit::REASONS[$reason], $ctx);

            return true;
        }
        if ($need === 'reason' && ! SetSplit::where('invoice_id', $invoiceId)->where('deliverylog_id', $trip->id)->exists()) {
            \App\Support\Trips\TripRules::record('split_set', Auth::user(), SetSplit::REASONS[$reason], $ctx);
        }
        $split = SetSplit::updateOrCreate(['invoice_id' => $invoiceId, 'deliverylog_id' => $trip->id],
            ['reason' => $reason, 'user_id' => Auth::id(), 'set_key' => Invoice::whereKey($invoiceId)->value('set_key')]);
        if ($split->wasRecentlyCreated) {
            BoxSets::textRestFollows($split, $trip, $this->tripColumn(), $this->loadedColumn());
        }

        return true;
    }

    /** Who loaded how many boxes on this trip. */
    public function team(): array
    {
        $id = $this->data['deliverylog_id'] ?? null;
        if (! $id) {
            return [];
        }
        $counts = Tripinvoice::whereIn($this->tripColumn(), $this->carried((int) $id))->where($this->loadedColumn(), true)->whereNotNull('loaded_by')
            ->selectRaw('loaded_by, count(*) n')->groupBy('loaded_by')->pluck('n', 'loaded_by');
        $names = User::whereIn('id', $counts->keys())->pluck('first_name', 'id');

        return $counts->sortDesc()->map(fn ($n, $uid) => ['name' => (int) $uid === Auth::id() ? 'You' : ($names[$uid] ?? '?'), 'n' => (int) $n, 'me' => (int) $uid === Auth::id()])->values()->all();
    }


    /** Board 62: one truck for more hubs: "Cebu Hub 30/42 · Bohol Hub 18/18" (null for a normal trip). */
    public function hubCounts(): ?array
    {
        $tripId = (int) ($this->data['deliverylog_id'] ?? 0);
        if (! $tripId || count($ids = $this->carried($tripId)) < 2) {
            return null;
        }
        $s = \App\Support\Shipping\Shipments::forTrip($tripId);
        $rows = Tripinvoice::whereIn($this->tripColumn(), $ids)->selectRaw($this->tripColumn().' as t, count(*) n, sum(case when '.$this->loadedColumn().' = 1 then 1 else 0 end) l')
            ->groupBy($this->tripColumn())->toBase()->get()->keyBy('t');

        return \App\Support\Shipping\Shipments::stops($s)->whereIn('deliverylog_id', $ids)->sortBy('stop')
            ->map(fn ($st) => ['hub' => $st->hub?->hub_name, 'done' => (int) ($rows[$st->deliverylog_id]->l ?? 0), 'total' => (int) ($rows[$st->deliverylog_id]->n ?? 0)])->values()->all();
    }

    /** What to load next on the selected trip (null when the trip has no sorted stops). */
    public function loadNext(): ?array
    {
        $trip = $this->selectedTrip();

        return $trip ? LoadOrder::next($trip, static::$atHub) : null;
    }

    /** @return array{loaded: int, total: int} */
    public function progress(): array
    {
        $tripId = $this->data['deliverylog_id'] ?? null;

        if (! $tripId) {
            return ['loaded' => 0, 'total' => 0];
        }

        $query = Tripinvoice::whereIn($this->tripColumn(), $this->carried((int) $tripId));

        return [
            'loaded' => (clone $query)->where($this->loadedColumn(), true)->count(),
            'total' => $query->count(),
            'last' => (clone $query)->where($this->loadedColumn(), true)->max('updated_at'),
        ];
    }

    /**
     * Progress of many trips in one database question (the Scan app trip list).
     *
     * @param  list<int>  $ids
     * @return array<int, array{loaded: int, total: int}>
     */
    public function progressMany(array $ids): array
    {
        if (! $ids) {
            return [];
        }
        $col = $this->tripColumn();
        $loaded = $this->loadedColumn();
        // board 62: a truck's count includes the trips that go with it
        $owner = [];
        foreach ($ids as $id) {
            foreach ($this->carried((int) $id) as $c) {
                $owner[$c] = (int) $id;
            }
        }
        $out = [];
        foreach (Tripinvoice::whereIn($col, array_keys($owner))->selectRaw("{$col} as t, count(*) as total, sum(case when {$loaded} = 1 then 1 else 0 end) as loaded")
            ->groupBy($col)->toBase()->get() as $r) {
            $k = $owner[(int) $r->t] ?? (int) $r->t;
            $out[$k] = ['loaded' => ($out[$k]['loaded'] ?? 0) + (int) $r->loaded, 'total' => ($out[$k]['total'] ?? 0) + (int) $r->total];
        }

        return $out;
    }

    public function household(): array
    {
        $tripId = (int) ($this->data['deliverylog_id'] ?? 0);

        return $this->householdRows($this->lastInvoice(), function (Invoice $box) use ($tripId): array {
            $onTrip = Tripinvoice::with('deliverylog:id,trip_number')->where('invoice_id', $box->id)->latest('id')->first();

            return [
                'trip' => $onTrip?->deliverylog?->trip_number,
                'done' => (bool) ($onTrip?->{$this->loadedColumn()} && (int) $onTrip->{$this->tripColumn()} === $tripId),
            ];
        });
    }

    public function photoStep(): ?string
    {
        return static::$atHub ? 'hub_load' : 'load';
    }

    public function photoContext(): array
    {
        return [
            'deliverylog_id' => $this->data['deliverylog_id'] ?? null,
            'warehouse_id' => Auth::user()?->warehouse_id,
            'logistichub_id' => Auth::user()?->logistichub_id,
        ];
    }

    public function appChoices(): Collection
    {
        $trips = $this->tripOptionsQuery()->with('truck:id,plate_no')->latest('id')->limit(60)->get();
        $places = $this->placesOf($trips->pluck('id')->all());

        return $trips->map(fn (Deliverylog $t) => ['id' => $t->id, 'name' => 'Trip '.$t->trip_number, 'active' => (bool) ($t->is_active ?? true),
            'sub' => $this->seaSub($t) ?? ($t->destination?->hub_name ? 'To '.$t->destination->hub_name : ($t->departure_date ? 'Leaves '.$t->departure_date : null))]
            + $this->truckRow($t, $places[(int) $t->id] ?? null));
    }

    /**
     * Part 69: what the Scan app's "Choose the truck" shows: the plate, where the trip goes (route, hub, or the
     * places of the boxes at a partner hub), its colour, its group and when it leaves.
     */
    protected function truckRow(Deliverylog $t, ?string $places): array
    {
        $hub = (int) $t->logistichub_id;
        $to = (int) ($t->assigned_to ?? 0);
        if (static::$atHub) {
            [$group, $label, $color] = ['mine', $places ?: 'No boxes yet', \App\Support\Hubs\HubAreas::color($hub)];
        } elseif ($to && $to !== $hub) {
            [$group, $label, $color] = ['hub', \App\Support\Hubs\HubAreas::name($to), \App\Support\Hubs\HubAreas::color($to)];
        } else {
            $r = \App\Support\Warehouses\Routes::ofTrip($t);
            [$group, $label, $color] = ['direct', $r?->name ?? ($places ?: 'No route'), $r?->color ?? '#94a3b8'];
        }
        $d = $t->departure_date ? \Illuminate\Support\Carbon::parse($t->departure_date)->startOfDay() : null;
        $when = ! $d ? 'No date yet' : ($d->isToday() ? 'Leaves today' : ($d->isPast() ? 'Was due '.$d->format('D, M j') : 'Leaves '.$d->format('D, M j')));

        return ['plate' => $t->truck?->plate_no ?: 'No truck', 'label' => $label, 'color' => $color, 'group' => $group, 'when' => $when,
            // today first, then late ones, then the next days
            'leaves' => ! $d ? '3' : ($d->isToday() ? '0' : ($d->isPast() ? '1|'.$d->format('Y-m-d') : '2|'.$d->format('Y-m-d'))), 'late' => (bool) ($d && $d->isPast() && ! $d->isToday()), 'trip' => (string) $t->trip_number];
    }

    /** "La Trinidad, Tuba +2": the cities with the most boxes on each trip (one query for all trips). */
    protected function placesOf(array $ids): array
    {
        if (! $ids) {
            return [];
        }
        $col = $this->tripColumn();

        return \Illuminate\Support\Facades\DB::table('tripinvoices')->join('invoices', 'invoices.id', '=', 'tripinvoices.invoice_id')
            ->whereIn('tripinvoices.'.$col, $ids)
            ->selectRaw('tripinvoices.'.$col.' as t, invoices.receiver_city as c, count(*) as n')->groupBy('tripinvoices.'.$col, 'invoices.receiver_city')->get()
            ->groupBy('t')->map(function ($rows) {
                $cities = $rows->sortByDesc('n')->pluck('c')->map(fn ($c) => \Illuminate\Support\Str::title(trim((string) $c)))->filter()->unique()->values();

                return $cities->take(2)->join(', ').($cities->count() > 2 ? ' +'.($cities->count() - 2) : '');
            })->all();
    }

    /** "SS-0012 · 2 hubs: Bohol hub, Cebu hub" for a truck that carries more trips (board 62). */
    protected function seaSub(Deliverylog $t): ?string
    {
        if (static::$atHub || count($ids = $this->carried((int) $t->id)) < 2) {
            return null;
        }
        $s = \App\Support\Shipping\Shipments::forTrip((int) $t->id);
        $hubs = \App\Support\Shipping\Shipments::stops($s)->whereIn('deliverylog_id', $ids)->sortBy('stop')->map(fn ($st) => $st->hub?->hub_name)->filter()->join(', ');

        return $s?->code.' · '.count($ids).' hubs: '.$hubs;
    }
}
DISPATCH_FILE_END_2

# ---------------------------------------------------------------- app/Support/Boxes/OldBoxes.php
mkdir -p 'app/Support/Boxes'
cat > 'app/Support/Boxes/OldBoxes.php.ds-new' <<'DISPATCH_FILE_END_3'
<?php

namespace App\Support\Boxes;

use App\Models\AppSetting;
use App\Models\Invoice;
use App\Models\User;
use Illuminate\Database\Eloquent\Builder;
use Illuminate\Support\Collection;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schema;

/**
 * Part 161 (board 170): one number on two boxes. An old box that is still open here (delivered long ago, before
 * Dispatch System or outside it) can be picked by mistake: planned on a trip, scanned, and its status sent to the
 * wrong consolidator. Old open box = imported over 120 days ago and nothing happened to it for 60 days.
 * Closing it marks it delivered here (it was) and keeps all its history; it can be opened again.
 * Two new boxes with the same number are both kept: the Scan app asks which one.
 */
class OldBoxes
{
    public const QUIET = 60;

    public static function ready(): bool
    {
        return Schema::hasColumn('invoices', 'closed_at');
    }

    public static function days(): int
    {
        return max(30, (int) AppSetting::get('boxes.old_days', 120));
    }

    public static function auto(): bool
    {
        return (bool) AppSetting::get('boxes.old_auto', false);
    }

    /** Open boxes imported long ago with nothing done to them lately. */
    public static function query(): Builder
    {
        $quiet = now()->subDays(static::QUIET);

        return Invoice::query()
            ->where(fn ($q) => $q->where('is_delivered', false)->orWhereNull('is_delivered'))
            ->whereNull('closed_at')
            ->where('invoices.created_at', '<', now()->subDays(static::days()))
            ->whereNotExists(fn ($q) => $q->select(DB::raw(1))->from('box_events')->whereColumn('box_events.invoice_id', 'invoices.id')->where('box_events.created_at', '>=', $quiet))
            ->whereNotExists(fn ($q) => $q->select(DB::raw(1))->from('tripinvoices')->whereColumn('tripinvoices.invoice_id', 'invoices.id')
                ->where(fn ($w) => $w->where('tripinvoices.updated_at', '>=', $quiet)->orWhereExists(fn ($d) => $d->select(DB::raw(1))->from('deliverylogs')
                    ->whereColumn('deliverylogs.id', 'tripinvoices.deliverylog_id')->where('deliverylogs.is_active', true))))
            ->when(Schema::hasTable('whtripinvoices'), fn ($q) => $q->whereNotExists(fn ($w) => $w->select(DB::raw(1))->from('whtripinvoices')
                ->whereColumn('whtripinvoices.invoice_id', 'invoices.id')->where('whtripinvoices.updated_at', '>=', $quiet)));
    }

    public static function isOld(Invoice $i): bool
    {
        return static::ready() && static::query()->whereKey($i->id)->exists();
    }

    /** Close boxes (ids). Returns how many. Never a box on an open trip (the query checks). */
    public static function close(array $ids, ?User $by, string $note, bool $check = true): int
    {
        if (! static::ready() || ! $ids) {
            return 0;
        }
        $ids = $check ? static::query()->whereIn('invoices.id', $ids)->pluck('invoices.id')->all() : $ids;
        $n = 0;
        foreach (array_chunk($ids, 500) as $chunk) {
            $n += Invoice::query()->whereIn('id', $chunk)->whereNull('closed_at')
                ->update(['is_delivered' => true, 'closed_at' => now(), 'closed_by' => $by?->id, 'closed_note' => mb_substr($note, 0, 150), 'updated_at' => now()]);
            foreach ($chunk as $id) {
                BoxEvents::log((int) $id, 'closed', 'Closed: old open box', ['detail' => $note, 'user' => $by]);
            }
        }

        return $n;
    }

    public static function reopen(Invoice $i, ?User $by): bool
    {
        if (! static::ready() || ! $i->closed_at) {
            return false;
        }
        Invoice::query()->whereKey($i->id)->update(['is_delivered' => false, 'closed_at' => null, 'closed_by' => null, 'closed_note' => null, 'updated_at' => now()]);
        BoxEvents::log($i->id, 'closed', 'Opened again (was closed as an old box)', ['user' => $by]);

        return true;
    }

    /**
     * Boxes imported since $since whose number is also on another open box.
     *
     * @return array{old: Collection, new: Collection} pairs [new invoice, other invoice]
     */
    public static function sameNumberSince(\DateTimeInterface $since): array
    {
        $out = ['old' => collect(), 'new' => collect()];
        if (! static::ready()) {
            return $out;
        }
        $fresh = Invoice::query()->where('created_at', '>=', $since)->get(['id', 'invoice', 'location_code', 'container_id', 'created_at']);
        if ($fresh->isEmpty()) {
            return $out;
        }
        $others = Invoice::query()->whereIn('invoice', $fresh->pluck('invoice')->unique())->whereNotIn('id', $fresh->pluck('id'))
            ->where(fn ($q) => $q->where('is_delivered', false)->orWhereNull('is_delivered'))->whereNull('closed_at')
            ->get(['id', 'invoice', 'location_code', 'container_id', 'created_at'])->groupBy('invoice');
        if ($others->isEmpty()) {
            return $out;
        }
        $old = static::query()->whereIn('invoices.id', $others->flatten()->pluck('id'))->pluck('invoices.id')->flip();
        foreach ($fresh as $n) {
            foreach ($others->get($n->invoice, collect()) as $o) {
                $out[isset($old[$o->id]) ? 'old' : 'new']->push([$n, $o]);
            }
        }

        return $out;
    }

    /** Weekly (Monday): close the old open boxes when switched on. Returns how many. */
    public static function weekly(): int
    {
        if (! static::ready() || ! static::auto()) {
            return 0;
        }
        $n = static::close(static::query()->limit(5000)->pluck('invoices.id')->all(), null, 'Closed by itself: old open box (weekly)', false);
        AppSetting::put('boxes.old_last_auto', ['at' => now()->toDateTimeString(), 'n' => $n]);

        return $n;
    }
}
DISPATCH_FILE_END_3

# ---------------------------------------------------------------- app/Support/Connectors/DeliveredGuard.php
mkdir -p 'app/Support/Connectors'
cat > 'app/Support/Connectors/DeliveredGuard.php.ds-new' <<'DISPATCH_FILE_END_4'
<?php

namespace App\Support\Connectors;

use App\Models\AppSetting;
use App\Models\Connectors\ConnectorEvent;
use App\Models\Connectors\ConnectorLink;
use App\Models\Invoice;
use App\Models\User;
use App\Support\Boxes\OldBoxes;
use Filament\Notifications\Notification;
use Illuminate\Support\Facades\Cache;
use Throwable;

/**
 * Part 161 (board 170): the last safety check before the first status of an old box goes. If their CMS already
 * says Delivered, it is an old box with the same number as a new one.
 * Mode: off | watch (only counts what it would stop, nothing changes) | on (not sent, the old box closed, admins told).
 * When their CMS cannot be read, the status goes as before (never stuck).
 */
class DeliveredGuard
{
    public const OLD_DAYS = 60;

    public static function mode(): string
    {
        $m = (string) AppSetting::get('connectors.delivered_guard', 'watch');

        return in_array($m, ['off', 'watch', 'on'], true) ? $m : 'watch';
    }

    public static function looksDelivered(?string $status): bool
    {
        $s = strtolower(trim((string) $status));

        return $s !== '' && str_contains($s, 'deliver') && ! preg_match('/out for|reschedul|not deliver|undeliver|attempt|for delivery|to deliver/', $s);
    }

    /** Check the waiting statuses of one consolidator (a few per minute). Returns how many it would stop / stopped. */
    public static function check(ConnectorLink $link, int $max = 20): int
    {
        if (static::mode() === 'off' || ! $link->isPush()) {
            return 0;
        }
        $events = ConnectorEvent::query()->where('connector_link_id', $link->id)->where('state', 'ready')->whereNull('corrects')
            ->where('code', '!=', 'ds.delivered')->orderBy('id')->limit(200)->get();
        $n = 0;
        $asked = 0;
        foreach ($events as $e) {
            if ($asked >= $max || Cache::has('dguard:'.$e->id)) {
                continue;
            }
            Cache::put('dguard:'.$e->id, 1, now()->addDays(3));
            $inv = $e->invoice_id ? Invoice::query()->find($e->invoice_id) : null;
            if (! $inv || ! $inv->created_at || $inv->created_at->gt(now()->subDays(static::OLD_DAYS))) {
                continue; // a new box: nothing to check
            }
            $before = ConnectorEvent::query()->where('connector_link_id', $link->id)->where('invoice_id', $inv->id)
                ->where('id', '<', $e->id)->whereIn('state', ['sent', 'saved'])->exists();
            if ($before) {
                continue; // we already sent this box: not an old forgotten one
            }
            $asked++;
            try {
                $t = TheirTracking::box($inv, true);
            } catch (Throwable) {
                break; // their CMS does not answer: the statuses go as before
            }
            if (! $t['ok']) {
                break;
            }
            $newest = $t['ok'] && $t['found'] ? collect($t['rows'])->first() : null;
            if (! $newest || ! static::looksDelivered($newest['status'] ?? null)) {
                continue;
            }
            $n++;
            static::note($e, $inv, (string) ($newest['date'] ?? ''), $link);
        }

        return $n;
    }

    protected static function note(ConnectorEvent $e, Invoice $inv, string $date, ConnectorLink $link): void
    {
        $log = (array) AppSetting::get('connectors.guard_log', []);
        array_unshift($log, ['at' => now()->toDateTimeString(), 'box' => $inv->invoice, 'who' => $link->consolidatorName(), 'code' => $e->code,
            'delivered' => $date, 'mode' => static::mode()]);
        AppSetting::put('connectors.guard_log', array_slice($log, 0, 50));
        if (static::mode() !== 'on') {
            return; // watch: counted only, the status goes as before
        }
        $e->update(['state' => 'cancelled', 'message' => 'Not sent: delivered '.$date.' in their CMS (an old box with the same number?)']);
        OldBoxes::close([$inv->id], null, 'Delivered '.$date.' in their CMS: old box with the same number', false);
        $admins = User::where('is_active', true)->get()->filter(fn ($u) => $u->hasRole('super_admin'));
        if ($admins->isNotEmpty()) {
            Notification::make()->title('Status not sent: box already delivered')
                ->body($inv->invoice.' ('.$link->consolidatorName().') was delivered '.$date.' in their CMS. A newer box may have the same number. The old box is closed here.')
                ->warning()->icon('heroicon-o-shield-exclamation')
                ->actions([\Filament\Actions\Action::make('open')->label('Open the box')->url(url('/consolidator-tracking?box='.urlencode($inv->invoice)))])
                ->sendToDatabase($admins);
        }
    }

    /** For Dev › Health and the Old open boxes page. @return array{mode: string, count: int, last: ?array} */
    public static function summary(): array
    {
        $log = (array) AppSetting::get('connectors.guard_log', []);

        return ['mode' => static::mode(), 'count' => count($log), 'last' => $log[0] ?? null, 'log' => $log];
    }
}
DISPATCH_FILE_END_4

# ---------------------------------------------------------------- app/Support/Connectors/Sender.php
mkdir -p 'app/Support/Connectors'
cat > 'app/Support/Connectors/Sender.php.ds-new' <<'DISPATCH_FILE_END_5'
<?php

namespace App\Support\Connectors;

use App\Models\Connectors\ConnectorEvent;
use App\Models\Connectors\ConnectorLink;
use App\Models\User;
use Illuminate\Support\Carbon;
use Illuminate\Support\Facades\Mail;
use Throwable;

/**
 * Sends the Outbox (Part 47): one batch at a time per connector (up to 200),
 * Delivered and undo first, then oldest first. A busy or offline connector is
 * tried again later; after 5 failed tries in a row it is paused and tried every
 * 10 minutes. Nothing is ever lost: the statuses wait here.
 */
class Sender
{
    /** Minutes to wait after the 1st, 2nd, 3rd… failed try. */
    public const BACKOFF = [1, 2, 5, 10];

    /** Run for up to $seconds (the scheduler calls this every minute). @return array<string, int> */
    public static function run(int $seconds = 50): array
    {
        $stop = microtime(true) + $seconds;
        $out = ['released' => static::releaseHeld(), 'sent' => 0, 'saved' => 0, 'links' => 0, 'results' => 0];
        static::resendLost();

        $links = ConnectorLink::query()->whereNotNull('key_id')->where('state', '!=', 'off')->orderBy('id')->get();
        foreach ($links as $link) {
            if (microtime(true) > $stop) {
                break;
            }
            $out['links']++;
            if (! $link->isPush()) {
                continue; // pull: their connector asks us
            }
            try {
                // Part 161: an old box already Delivered in their CMS (same number as a new box): watch or stop
                rescue(fn () => DeliveredGuard::check($link, 10), null, true);
                if (static::due($link)) {
                    do {
                        $r = static::sendBatch($link);
                        $out['sent'] += $r['sent'];
                        $out['saved'] += $r['saved'];
                    } while ($r['sent'] === Rules::BATCH && ! $r['stop'] && ! $r['backfill'] && microtime(true) < $stop); // backfill: one batch (200) a minute
                }
                if (! $link->last_results_at || $link->last_results_at->lt(now()->subMinutes(5))) {
                    $out['results'] += static::pollResults($link);
                }
                if (! $link->last_seen_at || $link->last_seen_at->lt(now()->subMinutes(10))) {
                    static::health($link);
                }
            } catch (Throwable $e) {
                report($e);
            }
            static::maybeMail($link->fresh());
        }

        return $out;
    }

    /** Statuses whose 10-minute hold is over are ready. */
    public static function releaseHeld(): int
    {
        return ConnectorEvent::query()->where('state', 'hold')->where('send_after', '<=', now())
            ->update(['state' => 'ready', 'updated_at' => now()]);
    }

    /** Sent but no answer for 30 minutes (lost on the way): send again (the connector writes an id once). */
    public static function resendLost(): int
    {
        return ConnectorEvent::query()->where('state', 'sent')->where('sent_at', '<', now()->subMinutes(30))
            ->update(['state' => 'ready', 'next_try_at' => null, 'updated_at' => now()]);
    }

    public static function due(ConnectorLink $link, bool $force = false): bool
    {
        if ($force) {
            return true;
        }

        return ! in_array($link->state, ['paused', 'offline'], true) || ! $link->next_try_at || $link->next_try_at->lte(now());
    }

    /** @return \Illuminate\Database\Eloquent\Builder<ConnectorEvent> */
    public static function waiting(ConnectorLink $link)
    {
        return ConnectorEvent::query()->where('connector_link_id', $link->id)->whereIn('state', ['ready', 'busy', 'retry'])
            ->where(fn ($q) => $q->whereNull('next_try_at')->orWhere('next_try_at', '<=', now()))
            ->when(! Backfill::allowedNow(), fn ($q) => $q->where('priority', '<', Backfill::PRIORITY));
    }

    /**
     * Send one batch. @return array{sent: int, saved: int, stop: bool, error: ?string, backfill: int}
     */
    public static function sendBatch(ConnectorLink $link): array
    {
        $batch = static::waiting($link)->orderBy('priority')->orderBy('id')->limit(Rules::BATCH)->get();
        if ($batch->isEmpty()) {
            return ['sent' => 0, 'saved' => 0, 'stop' => true, 'error' => null, 'backfill' => 0];
        }

        $events = $batch->map(fn (ConnectorEvent $e) => static::payload($e))->values()->all();
        $start = microtime(true);
        try {
            $res = (new Client($link))->call('POST', '/api/v1/events', ['events' => $events], 40);
        } catch (Throwable $e) {
            static::failed($link, $batch, $e->getMessage());

            return ['sent' => 0, 'saved' => 0, 'stop' => true, 'error' => $e->getMessage(), 'backfill' => 0];
        }
        $ms = (int) round((microtime(true) - $start) * 1000);

        if ($res->status() === 503) { // busy with another batch: come back, not a failure
            $wait = max(5, (int) ($res->header('Retry-After') ?: 15));
            ConnectorEvent::query()->whereKey($batch->modelKeys())->update(['next_try_at' => now()->addSeconds($wait), 'message' => 'Connector busy: sends again in '.$wait.' s', 'updated_at' => now()]);
            static::seen($link);

            return ['sent' => 0, 'saved' => 0, 'stop' => true, 'error' => null, 'backfill' => 0];
        }

        $by = collect($res->json('results') ?? [])->filter(fn ($r) => is_array($r) && filled($r['id'] ?? null))->keyBy('id');
        $wait = max(5, (int) ($res->header('Retry-After') ?: 10));
        $saved = 0;
        foreach ($batch as $e) {
            $r = $by->get($e->uid);
            if (! $r) {
                $e->update(['state' => 'busy', 'next_try_at' => now()->addSeconds($wait), 'message' => 'No answer for this one: sends again']);

                continue;
            }
            $saved += static::apply($e, $r, $ms) === 'saved' ? 1 : 0;
        }
        static::seen($link);

        return ['sent' => $batch->count(), 'saved' => $saved, 'stop' => $by->contains(fn ($r) => ($r['result'] ?? '') === 'busy'), 'error' => null,
            'backfill' => $batch->where('priority', Backfill::PRIORITY)->count()];
    }

    /** The event as it goes: Delivered becomes "Delivered · damaged" when the receiver signed for a damaged box. @return array<string, mixed> */
    public static function payload(ConnectorEvent $e): array
    {
        $p = $e->payload;
        if ($e->code === 'ds.delivered' && str_starts_with((string) $e->source, 'deliver:')
            && Hooks::isDamaged((int) substr((string) $e->source, 8))) {
            $p['code'] = 'ds.delivered_damaged';
            $p['label'] = Codes::label('ds.delivered_damaged');
            $e->forceFill(['code' => $p['code'], 'label' => $p['label'], 'payload' => $p])->save();
        }

        return $p;
    }

    /** One result from the connector (push answer, /results, or pull). Returns the new state. */
    public static function apply(ConnectorEvent $e, array $r, ?int $ms = null): string
    {
        $result = (string) ($r['result'] ?? '');
        $state = in_array($result, ['saved', 'skipped', 'refused', 'needs_mapping', 'not_found', 'failed', 'busy'], true) ? $result : 'failed';
        $fields = [
            'state' => $state,
            'message' => mb_substr((string) ($r['message'] ?? ''), 0, 250) ?: null,
            'trackstatus_id' => $r['trackstatus_id'] ?? $e->trackstatus_id,
            'row_id' => $state === 'saved' ? ($r['row_id'] ?? $e->row_id) : $e->row_id,
            'sent_at' => $e->sent_at ?? now(),
            'tries' => $ms !== null ? $e->tries + 1 : $e->tries,
            'next_try_at' => $state === 'busy' ? now()->addSeconds(10) : null,
        ];
        if ($ms !== null) {
            $fields['took_ms'] = $ms;
        }
        $e->update($fields);

        return $state;
    }

    protected static function failed(ConnectorLink $link, $batch, string $why): void
    {
        $fails = $link->fails + 1;
        $wait = static::BACKOFF[min($fails, count(static::BACKOFF)) - 1];
        $pause = Rules::on('pause') && $fails >= Rules::PAUSE_AFTER;
        $next = now()->addMinutes($pause ? Rules::RETRY_MINUTES : $wait);
        foreach ($batch as $e) {
            $e->update(['state' => 'retry', 'tries' => $e->tries + 1, 'next_try_at' => $next, 'message' => mb_substr('Not sent: '.$why, 0, 250)]);
        }
        $link->forceFill([
            'fails' => $fails, 'last_error' => mb_substr(now()->format('M j g:i A').': '.$why, 0, 300),
            'state' => $pause ? 'paused' : 'offline', 'paused_at' => $pause ? ($link->paused_at ?? now()) : null,
            'next_try_at' => $next,
        ])->save();
    }

    protected static function seen(ConnectorLink $link): void
    {
        $link->forceFill(['fails' => 0, 'state' => 'online', 'last_seen_at' => now(), 'paused_at' => null, 'next_try_at' => null, 'mailed_at' => null])->save();
    }

    /** Results that changed at the connector (it retried a "not found", or a mapping was saved). */
    public static function pollResults(ConnectorLink $link): int
    {
        $since = ($link->last_results_at ?? now()->subDay())->copy()->subMinute()->utc()->format('Y-m-d\TH:i:s\Z');
        $data = (new Client($link))->get('/api/v1/results?'.http_build_query(['since' => $since]));
        $n = static::applyResults($link, $data['results'] ?? []);
        $link->forceFill(['last_results_at' => now()])->save();

        return $n;
    }

    /** @param  array<mixed>  $results */
    public static function applyResults(ConnectorLink $link, array $results): int
    {
        $rows = collect($results)->filter(fn ($r) => is_array($r) && filled($r['id'] ?? null))->keyBy('id');
        if ($rows->isEmpty()) {
            return 0;
        }
        $n = 0;
        foreach ($rows->keys()->chunk(200) as $ids) {
            foreach (ConnectorEvent::query()->where('connector_link_id', $link->id)->whereIn('uid', $ids->all())->get() as $e) {
                if (in_array($e->state, ['cancelled'], true)) {
                    continue;
                }
                static::apply($e, $rows->get($e->uid));
                $n++;
            }
        }

        return $n;
    }

    /** GET /health: version, their database, warnings. Marks the connector online or offline. */
    public static function health(ConnectorLink $link): ?array
    {
        try {
            $h = (new Client($link))->get('/api/v1/health', 15);
            $link->forceFill([
                'health' => $h, 'version' => $h['version'] ?? $link->version,
                'state' => $link->state === 'paused' ? 'paused' : 'online', 'last_seen_at' => now(),
            ])->save();
            if ($link->state === 'paused') {
                static::seen($link); // answered again: go on sending
            }

            return $h;
        } catch (Throwable $e) {
            $link->forceFill(['last_error' => mb_substr(now()->format('M j g:i A').': '.$e->getMessage(), 0, 300),
                'state' => $link->state === 'paused' ? 'paused' : 'offline'])->save();

            return null;
        }
    }

    /** GET /statuses: their own status list and the mapping the connector has. */
    public static function refreshStatuses(ConnectorLink $link): array
    {
        $data = (new Client($link))->get('/api/v1/statuses', 20);
        $list = collect($data['statuses'] ?? [])->filter(fn ($s) => is_array($s) && isset($s['id']))
            ->map(fn ($s) => ['id' => (int) $s['id'], 'name' => (string) ($s['description'] ?? $s['name'] ?? ''), 'code' => $s['code'] ?? null,
                'branch_id' => isset($s['branch_id']) ? (int) $s['branch_id'] : null, 'active' => (bool) ($s['is_active'] ?? true)])
            ->values()->all();
        $link->forceFill(['statuses' => ['ph_branch_id' => $data['ph_branch_id'] ?? null, 'list' => $list, 'mapping' => $data['mapping'] ?? []],
            'statuses_at' => now(), 'last_seen_at' => now()])->save();

        return $list;
    }

    /** PUT /mapping: the connector gets the whole mapping. Returns [saved, retried]. @return array{saved: int, retried: int} */
    public static function pushMapping(ConnectorLink $link): array
    {
        $rows = $link->mappings()->get()->filter(fn ($m) => $m->skip || $m->trackstatus_id)
            ->map(fn ($m) => ['key' => $m->key, 'trackstatus_id' => $m->skip ? null : (int) $m->trackstatus_id, 'skip' => (bool) $m->skip])
            ->values()->all();
        $res = (new Client($link))->send('PUT', '/api/v1/mapping', ['rows' => $rows]);
        // statuses that waited for this mapping are tried again at the connector: read their results soon
        $link->forceFill(['last_results_at' => now()->subMinutes(10)])->save();

        return ['saved' => (int) ($res['saved'] ?? 0), 'retried' => (int) ($res['retried'] ?? 0)];
    }

    /** Email the admins once when a connector is paused, or 500+ statuses wait. */
    public static function maybeMail(?ConnectorLink $link): void
    {
        if (! $link || ! Rules::on('mail') || $link->mailed_at) {
            return;
        }
        $waiting = ConnectorEvent::query()->where('connector_link_id', $link->id)->whereIn('state', ['ready', 'retry', 'busy', 'hold'])->count();
        if ($link->state !== 'paused' && $waiting < Rules::MAIL_WAITING) {
            return;
        }
        $name = $link->consolidator?->company_name ?? 'A consolidator';
        $text = $link->state === 'paused'
            ? "$name's connector is not answering ({$link->last_error}). It is paused and tried every 10 minutes. $waiting statuses wait in the Outbox; nothing is lost."
            : "$waiting statuses wait in the Outbox for $name's connector.";
        try {
            $to = User::role('super_admin')->whereNotNull('email')->pluck('email')->filter()->unique()->values()->all();
            if ($to) {
                Mail::raw($text."\n\nSettings → Consolidator connections → Outbox", fn ($m) => $m->to($to)->subject('Connector: '.$name.($link->state === 'paused' ? ' is paused' : ' has '.$waiting.' waiting')));
            }
        } catch (Throwable $e) {
            report($e);
        }
        $link->forceFill(['mailed_at' => now()])->save();
    }

    /** Send right now (the button): the held ones too. @return array{sent: int, saved: int, error: ?string} */
    public static function sendNow(ConnectorLink $link): array
    {
        ConnectorEvent::query()->where('connector_link_id', $link->id)->where('state', 'hold')
            ->update(['state' => 'ready', 'send_after' => now(), 'updated_at' => now()]);
        ConnectorEvent::query()->where('connector_link_id', $link->id)->whereIn('state', ['retry', 'busy'])
            ->update(['next_try_at' => null, 'updated_at' => now()]);
        if (! $link->isPush()) {
            return ['sent' => 0, 'saved' => 0, 'error' => null]; // pull: ready for their next ask
        }
        $sent = $saved = 0;
        $error = null;
        for ($i = 0; $i < 10; $i++) {
            $r = static::sendBatch($link->fresh());
            $sent += $r['sent'];
            $saved += $r['saved'];
            $error ??= $r['error'];
            if ($r['stop'] || $r['sent'] < Rules::BATCH) {
                break;
            }
        }

        return compact('sent', 'saved', 'error');
    }

    /** "Resend failed": statuses the connector could not write go again. */
    public static function resendFailed(ConnectorLink $link): int
    {
        return ConnectorEvent::query()->where('connector_link_id', $link->id)->whereIn('state', ['failed', 'retry', 'busy'])
            ->update(['state' => 'ready', 'next_try_at' => null, 'updated_at' => now()]);
    }

    /** When it really goes: "sends 4:08 PM". */
    public static function sendsAt(ConnectorEvent $e): ?Carbon
    {
        return match ($e->state) {
            'hold' => $e->send_after,
            'retry', 'busy' => $e->next_try_at,
            default => null,
        };
    }
}
DISPATCH_FILE_END_5

# ---------------------------------------------------------------- database/migrations/2026_12_30_000088_old_open_boxes_part161.php
mkdir -p 'database/migrations'
cat > 'database/migrations/2026_12_30_000088_old_open_boxes_part161.php.ds-new' <<'DISPATCH_FILE_END_6'
<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

/** Part 161: an old open box (same number as a new one, delivered long ago) can be closed, and opened again. */
return new class extends Migration
{
    public function up(): void
    {
        if (! Schema::hasColumn('invoices', 'closed_at')) {
            Schema::table('invoices', function (Blueprint $t) {
                $t->timestamp('closed_at')->nullable();
                $t->unsignedBigInteger('closed_by')->nullable();
                $t->string('closed_note', 150)->nullable();
            });
        }
    }

    public function down(): void
    {
        if (Schema::hasColumn('invoices', 'closed_at')) {
            Schema::table('invoices', fn (Blueprint $t) => $t->dropColumn(['closed_at', 'closed_by', 'closed_note']));
        }
    }
};
DISPATCH_FILE_END_6

# ---------------------------------------------------------------- resources/views/filament/boxes/old-open-boxes.blade.php
mkdir -p 'resources/views/filament/boxes'
cat > 'resources/views/filament/boxes/old-open-boxes.blade.php.ds-new' <<'DISPATCH_FILE_END_7'
{{-- Part 161 (board 170): old open boxes with the same number as a new box --}}
<x-filament-panels::page>
    @php($pill = 'inline-flex items-center rounded-full px-2.5 py-0.5 text-[12px] font-bold')
    @if ($pairs)
        <section class="flex flex-col gap-3 rounded-2xl bg-white p-5 ring-1 ring-slate-200 dark:bg-white/5 dark:ring-white/10">
            <b class="text-[17px]">From the import</b>
            <div class="rounded-xl bg-amber-50 px-4 py-3 ring-1 ring-amber-200 dark:bg-amber-500/10"><b class="text-amber-700">⚠ {{ $pairs['old']->count() }} old open boxes: close them?</b><br><small class="text-slate-500">Not seen for months. Closed boxes stay in history; open again any time.</small></div>
            @foreach ($pairs['old'] as [$n, $o])
                <div class="grid grid-cols-[90px_1fr_1fr_120px] items-center gap-3 border-t border-slate-100 py-2 text-[13.5px] dark:border-white/10">
                    <b>{{ $n->invoice }}</b>
                    <span>{{ $names[$n->location_code] ?? $n->location_code }}<br><small class="text-slate-500">new · {{ $n->created_at?->format('M j') }}</small></span>
                    <span>{{ $names[$o->location_code] ?? $o->location_code }}<br><small class="text-slate-500">{{ $o->created_at?->format('M Y') }}</small></span>
                    <button type="button" wire:click="closeOne({{ $o->id }})" class="h-8 rounded-lg bg-[#0e2433] px-3 text-[12.5px] font-bold text-white">Close old</button>
                </div>
            @endforeach
            <div class="rounded-xl bg-sky-50 px-4 py-3 ring-1 ring-sky-200 dark:bg-sky-500/10"><b class="text-sky-700">ⓘ {{ $pairs['new']->count() }} numbers also on a new box: both kept</b><br><small class="text-slate-500">Both just arrived. The Scan app asks which box when it cannot tell.</small></div>
            @foreach ($pairs['new'] as [$n, $o])
                <div class="grid grid-cols-[90px_1fr_1fr_120px] items-center gap-3 border-t border-slate-100 py-2 text-[13.5px] dark:border-white/10">
                    <b>{{ $n->invoice }}</b>
                    <span>{{ $names[$n->location_code] ?? $n->location_code }}</span>
                    <span>{{ $names[$o->location_code] ?? $o->location_code }}<br><small class="text-slate-500">{{ $o->created_at?->format('M j') }}</small></span>
                    <span class="{{ $pill }} bg-sky-50 text-sky-700">Same number</span>
                </div>
            @endforeach
            @if ($pairs['old']->isNotEmpty())
                <div class="flex justify-end"><button type="button" wire:click="closeOldOfImport" wire:confirm="Close these old boxes? They stay in history and can be opened again." class="h-9 rounded-lg bg-[#0e2433] px-4 text-[13px] font-bold text-white">Close {{ $pairs['old']->count() }} old boxes</button></div>
            @endif
        </section>
    @endif

    <section class="flex flex-col gap-3 rounded-2xl bg-white p-5 ring-1 ring-slate-200 dark:bg-white/5 dark:ring-white/10">
        <span class="flex items-start justify-between gap-4"><span><b class="text-[17px]">Old open boxes</b><br><small class="text-slate-500">Imported over {{ $days }} days ago, nothing scanned, loaded or delivered for {{ \App\Support\Boxes\OldBoxes::QUIET }} days, not on an open trip</small></span><b class="text-[28px]">{{ number_format($total) }}</b></span>
        <span class="flex flex-wrap gap-2">@foreach ($byWho as $w)<span class="{{ $pill }} bg-slate-100 text-slate-700 dark:bg-white/10 dark:text-slate-200">{{ $w['name'] }} {{ $w['n'] }}</span>@endforeach</span>
        <div class="grid grid-cols-[100px_1fr_1fr_120px_100px] gap-3 text-[12px] font-bold text-slate-500"><span>Box</span><span>Consolidator</span><span>Container</span><span>Imported</span><span></span></div>
        @forelse ($rows as $r)
            <div class="grid grid-cols-[100px_1fr_1fr_120px_100px] items-center gap-3 border-t border-slate-100 py-1.5 text-[13.5px] dark:border-white/10">
                <b>{{ $r->invoice }}</b><span>{{ $names[$r->location_code] ?? $r->location_code }}</span><span>{{ $r->container?->container_no ?? '—' }}</span><span>{{ $r->created_at?->format('M j, Y') }}</span>
                <button type="button" wire:click="closeOne({{ $r->id }})" class="h-8 rounded-lg px-2 text-[12px] font-bold ring-1 ring-slate-300">Close</button>
            </div>
        @empty
            <small class="text-slate-500">No old open boxes.</small>
        @endforelse
        @if ($total > $rows->count())<small class="text-slate-500">… {{ number_format($total - $rows->count()) }} more</small>@endif
        <div class="rounded-xl bg-emerald-50 px-4 py-2.5 text-[13px] dark:bg-emerald-500/10">Closed boxes are not deleted: their history stays. They no longer show in scan, plan trips or the connector. Open again any time (below).</div>
        @if ($total)
            <div class="flex justify-end"><button type="button" wire:click="closeAll" wire:confirm="Close all {{ $total }} old open boxes? They stay in history and can be opened again." class="h-9 rounded-lg bg-[#0e2433] px-4 text-[13px] font-bold text-white">Close all {{ number_format($total) }}</button></div>
        @endif
    </section>

    <section class="flex flex-col gap-3 rounded-2xl bg-white p-5 ring-1 ring-slate-200 dark:bg-white/5 dark:ring-white/10">
        <b class="text-[17px]">Switches</b>
        <label class="flex items-center gap-3 text-[14px]">Old after <input type="number" min="30" max="720" wire:model="days" class="w-24 rounded-lg border-slate-300 text-[14px] dark:bg-white/5"> days</label>
        <label class="flex items-center gap-3 text-[14px]"><input type="checkbox" wire:model="auto" class="rounded"> Close old open boxes by itself every Monday @if ($lastAuto)<small class="text-slate-500">· last: {{ $lastAuto['n'] ?? 0 }} on {{ \Illuminate\Support\Carbon::parse($lastAuto['at'])->format('M j') }}</small>@endif</label>
        <label class="flex items-center gap-3 text-[14px]">Connector check (box already Delivered in their CMS)
            <select wire:model="guard" class="rounded-lg border-slate-300 text-[14px] dark:bg-white/5"><option value="off">Off</option><option value="watch">Watch only (count, send as before)</option><option value="on">On (do not send, close the old box)</option></select></label>
        <small class="text-slate-500">{{ $guardInfo['count'] }} {{ $guardInfo['mode'] === 'on' ? 'stopped' : 'would have been stopped' }} so far{{ $guardInfo['last'] ? ' · last: box '.$guardInfo['last']['box'].' ('.$guardInfo['last']['who'].'), delivered '.$guardInfo['last']['delivered'] : '' }}</small>
        <label class="flex items-center gap-3 text-[14px]"><input type="checkbox" wire:model="strict" class="rounded"> Load trip: never guess a box when two open boxes have its number and neither is on the trip</label>
        <div class="flex justify-end"><button type="button" wire:click="saveSettings" class="h-9 rounded-lg bg-[#0e2433] px-4 text-[13px] font-bold text-white">Save</button></div>
    </section>

    @if ($closed->isNotEmpty())
        <section class="flex flex-col gap-2 rounded-2xl bg-white p-5 ring-1 ring-slate-200 dark:bg-white/5 dark:ring-white/10">
            <b class="text-[17px]">Closed lately</b>
            @foreach ($closed as $c)
                <div class="grid grid-cols-[100px_1fr_1.5fr_120px] items-center gap-3 border-t border-slate-100 py-1.5 text-[13px] dark:border-white/10">
                    <b>{{ $c->invoice }}</b><span>{{ $names[$c->location_code] ?? $c->location_code }}</span><small class="text-slate-500">{{ $c->closed_at?->format('M j g:i A') }} · {{ $c->closed_note }}</small>
                    <button type="button" wire:click="reopen({{ $c->id }})" wire:confirm="Open this box again?" class="h-8 rounded-lg px-2 text-[12px] font-bold ring-1 ring-slate-300">Open again</button>
                </div>
            @endforeach
        </section>
    @endif
</x-filament-panels::page>
DISPATCH_FILE_END_7

# ---------------------------------------------------------------- routes/console.php
mkdir -p 'routes'
cat > 'routes/console.php.ds-new' <<'DISPATCH_FILE_END_8'
<?php

use App\Support\Photos\BoxPhotos;
use Illuminate\Foundation\Inspiring;
use Illuminate\Support\Facades\Artisan;
use Illuminate\Support\Facades\Schedule;

Artisan::command('inspire', function () {
    $this->comment(Inspiring::quote());
})->purpose('Display an inspiring quote');

Artisan::command('photos:prune', function () {
    $this->info(BoxPhotos::prune().' old box photos deleted.');
})->purpose('Delete box photos older than the keep time in Settings → Box photos');

Artisan::command('photos:work {--seconds=50}', function () {
    \Illuminate\Support\Facades\Cache::put('photos.schedule.seen', time(), 3600);
    $n = \App\Support\Photos\Storage\PhotoWork::work((int) $this->option('seconds'));
    $n && $this->info($n.' photos moved or copied.');
})->purpose('Settings → Photo storage: go on with moves and copies (the scheduler runs it every minute)');

Artisan::command('damage-emails:send', function () {
    $n = \App\Support\Mail\DamageEmails::sendDue();
    if ($n) {
        $this->info($n.' damage email(s) sent');
    }
})->purpose('Part 75: send the damage emails whose wait is over (the scheduler runs it every minute)');

Artisan::command('connectors:send {--seconds=50}', function () {
    if (! \App\Support\Connectors\Recorder::ready()) {
        return;
    }
    \Illuminate\Support\Facades\Cache::put('connectors.schedule.seen', time(), 3600);
    $r = \App\Support\Connectors\Sender::run((int) $this->option('seconds'));
    ($r['sent'] || $r['released']) && $this->info("{$r['sent']} statuses sent ({$r['saved']} saved), {$r['released']} out of the hold.");
})->purpose('Settings → Consolidator connections: send the Outbox to the connectors (the scheduler runs it every minute)');

Schedule::command('photos:prune')->dailyAt('02:30')->skip(fn () => \App\Support\Dev\SystemSwitch::isOff());
Schedule::command('floor:remind')->weekdays()->at('07:45')->skip(fn () => \App\Support\Dev\SystemSwitch::isOff()); // Part 66: boxes on the floor only in the system
Schedule::command('holds:due')->dailyAt('07:40')->skip(fn () => \App\Support\Dev\SystemSwitch::isOff()); // Part 65: holds that end today
Schedule::command('box-history:prune')->dailyAt('02:10')->skip(fn () => \App\Support\Dev\SystemSwitch::isOff()); // Part 60: Box history kept 1 year
Schedule::command('photos:work')->everyMinute()->withoutOverlapping(10)->skip(fn () => \App\Support\Dev\SystemSwitch::isOff());
Schedule::command('transfers:not-scanned')->everyFiveMinutes()->withoutOverlapping(10)->skip(fn () => \App\Support\Dev\SystemSwitch::isOff()); // Part 138: boxes not scanned, no scan for 30 min
Schedule::command('ai:work')->everyFifteenMinutes()->withoutOverlapping()->skip(fn () => \App\Support\Dev\SystemSwitch::isOff());
Schedule::command('aging:summary')->hourly()->withoutOverlapping()->skip(fn () => \App\Support\Dev\SystemSwitch::isOff());
Schedule::command('track:check')->everyFiveMinutes()->withoutOverlapping()->skip(fn () => \App\Support\Dev\SystemSwitch::isOff());
Schedule::command('sms:work')->everyFiveMinutes()->withoutOverlapping()->skip(fn () => \App\Support\Dev\SystemSwitch::isOff() || \App\Support\Dev\DbRefresh::testMode());
Schedule::command('track:summary')->dailyAt('18:00')->skip(fn () => \App\Support\Dev\SystemSwitch::isOff());
Schedule::command('photos:shrink')->everyTenMinutes()->withoutOverlapping()->skip(fn () => \App\Support\Dev\SystemSwitch::isOff());
// Part 71: proof that the cron runs, even in Test mode (Send check in Consolidator connections)
Schedule::call(fn () => \Illuminate\Support\Facades\Cache::put('schedule.seen', time(), 3600))->everyMinute()->name('schedule-heartbeat');
Schedule::command('connectors:send')->everyMinute()->withoutOverlapping(10)->skip(fn () => \App\Support\Dev\SystemSwitch::isOff() || \App\Support\Dev\DbRefresh::testMode());
// Part 75 (board 112): damage emails to the consolidator whose wait is over (held in Test mode, like the statuses)
Schedule::command('damage-emails:send')->everyMinute()->withoutOverlapping(10)->skip(fn () => \App\Support\Dev\SystemSwitch::isOff() || \App\Support\Dev\DbRefresh::testMode());
Schedule::command('hubcounts:check')->dailyAt('09:15')->skip(fn () => \App\Support\Dev\SystemSwitch::isOff());

// Part 49: the Developer panel's Health sees that the scheduler runs
Schedule::call(fn () => \Illuminate\Support\Facades\Cache::put('schedule.seen', time(), 7200))->everyMinute()->name('schedule-seen');

// Part 51: keep Reverb running when Live is set up (does nothing otherwise), and keep chats for the days set
Schedule::command('reverb:keep')->everyMinute()->withoutOverlapping(5)->runInBackground();
Schedule::command('chat:prune')->dailyAt('03:10')->skip(fn () => \App\Support\Dev\SystemSwitch::isOff());
Schedule::command('speed:keep-cached')->everyFiveMinutes()->withoutOverlapping(10); // Part 152/156: Laravel cache back on when an update left it off
Schedule::command('server:watch-notify')->everyFiveMinutes()->withoutOverlapping(5); // Part 155: server watch acted → bell for admins
Schedule::call(fn () => \App\Support\Boxes\OldBoxes::weekly())->weeklyOn(1, '6:10')->name('boxes:old-weekly')->withoutOverlapping(); // Part 161: old open boxes, when switched on
DISPATCH_FILE_END_8

# ---------------------------------------------------------------- tests/Feature/OldOpenBoxesPart161Test.php
mkdir -p 'tests/Feature'
cat > 'tests/Feature/OldOpenBoxesPart161Test.php.ds-new' <<'DISPATCH_FILE_END_9'
<?php

use App\Models\AppSetting;
use App\Models\Connectors\ConnectorEvent;
use App\Models\Connectors\ConnectorLink;
use App\Models\Consolidator;
use App\Models\Invoice;
use App\Models\User;
use App\Support\Boxes\OldBoxes;
use App\Support\Connectors\DeliveredGuard;
use App\Support\Connectors\Recorder;
use Database\Seeders\DemoSeeder;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Http;

uses(RefreshDatabase::class);

/** Part 161 (board 170): old open boxes with the same number are closed; the connector never sends to a delivered box. */
beforeEach(function () {
    $this->seed(DemoSeeder::class);
    $this->admin = User::where('email', 'admin@example.com')->firstOrFail();
    $base = Invoice::firstOrFail();
    $this->old = $base->replicate();
    $this->old->fill(['invoice' => '0777001', 'is_delivered' => false])->save();
    DB::table('invoices')->where('id', $this->old->id)->update(['created_at' => now()->subDays(200), 'updated_at' => now()->subDays(200)]);
    DB::table('box_events')->where('invoice_id', $this->old->id)->delete();
    $this->old->refresh();
});

it('finds the old open box, closes it with its history, and opens it again', function () {
    expect(OldBoxes::isOld($this->old))->toBeTrue();
    expect(OldBoxes::close([$this->old->id], $this->admin, 'test'))->toBe(1);
    $i = $this->old->fresh();
    expect($i->is_delivered)->toBeTrue()->and($i->closed_at)->not->toBeNull()
        ->and(\App\Support\Boxes\SameNumber::active('0777001'))->toHaveCount(0);
    expect(OldBoxes::reopen($i, $this->admin))->toBeTrue()->and($i->fresh()->is_delivered)->toBeFalse();
});

it('does not call a box old when something happened to it lately', function () {
    \App\Support\Boxes\BoxEvents::log($this->old->id, 'scan', 'Scanned');
    expect(OldBoxes::isOld($this->old))->toBeFalse()
        ->and(OldBoxes::close([$this->old->id], $this->admin, 'test'))->toBe(0);
});

it('tells an old box from a new box with the same number at import', function () {
    $since = now()->subMinute();
    $new = $this->old->replicate();
    $new->fill(['invoice' => '0777001', 'location_code' => 'ZZ'])->save();
    $same = OldBoxes::sameNumberSince($since);
    expect($same['old'])->toHaveCount(1)->and($same['new'])->toHaveCount(0)
        ->and($same['old']->first()[1]->id)->toBe($this->old->id);
});

it('reads Delivered the right way', function () {
    expect(DeliveredGuard::looksDelivered('Delivered'))->toBeTrue()
        ->and(DeliveredGuard::looksDelivered('Delivered · damaged'))->toBeTrue()
        ->and(DeliveredGuard::looksDelivered('Out for delivery'))->toBeFalse()
        ->and(DeliveredGuard::looksDelivered('Delivery rescheduled'))->toBeFalse()
        ->and(DeliveredGuard::looksDelivered('Loaded to Truck for Delivery'))->toBeFalse();
});

it('watches first, then stops the status of a box already delivered in their CMS', function () {
    $con = Consolidator::where('code', $this->old->location_code)->firstOrFail();
    $link = ConnectorLink::create(['consolidator_id' => $con->id, 'url' => 'https://conn.test', 'mode' => 'push',
        'token' => 'tok-123', 'secret' => 'sec-456', 'key_id' => 'key-1', 'state' => 'online', 'paired_at' => now()]);
    Recorder::forgetLinks();
    Http::fake(['conn.test/*' => Http::response(['found' => true, 'rows' => [['status' => 'Delivered', 'date' => '2026-04-24']]])]);
    $e = Recorder::record($this->old, 'ds.unloaded', 'Cavite', ['state' => 'ready']);
    $e->update(['state' => 'ready']);

    DeliveredGuard::check($link->fresh());
    expect($e->fresh()->state)->toBe('ready')->and(DeliveredGuard::summary()['count'])->toBe(1); // watch: goes as before

    AppSetting::put('connectors.delivered_guard', 'on');
    $e2 = Recorder::record($this->old, 'ds.unloaded', 'Cavite', ['state' => 'ready', 'source' => 'again']);
    $e2->update(['state' => 'ready']);
    $e->update(['state' => 'cancelled']);
    DeliveredGuard::check($link->fresh());
    expect($e2->fresh()->state)->toBe('cancelled')->and($this->old->fresh()->closed_at)->not->toBeNull();
});

it('never guesses on Load trip and has the page for the office', function () {
    expect(file_get_contents(app_path('Filament/Shared/LoadTripPage.php')))->toContain("scan.same_number_strict")
        ->and(\App\Filament\Pages\OldOpenBoxes::canAccess())->toBeFalse();
    $this->actingAs($this->admin)->get(\App\Filament\Pages\OldOpenBoxes::getUrl(panel: 'admin'))->assertOk()->assertSee('Old open boxes')->assertSee('0777001');
});
DISPATCH_FILE_END_9

# all new files go in place together (no half old, half new code while people work)
mv -f 'app/Filament/Imports/InvoiceImporter.php.ds-new' 'app/Filament/Imports/InvoiceImporter.php'
mv -f 'app/Filament/Pages/OldOpenBoxes.php.ds-new' 'app/Filament/Pages/OldOpenBoxes.php'
mv -f 'app/Filament/Shared/LoadTripPage.php.ds-new' 'app/Filament/Shared/LoadTripPage.php'
mv -f 'app/Support/Boxes/OldBoxes.php.ds-new' 'app/Support/Boxes/OldBoxes.php'
mv -f 'app/Support/Connectors/DeliveredGuard.php.ds-new' 'app/Support/Connectors/DeliveredGuard.php'
mv -f 'app/Support/Connectors/Sender.php.ds-new' 'app/Support/Connectors/Sender.php'
mv -f 'database/migrations/2026_12_30_000088_old_open_boxes_part161.php.ds-new' 'database/migrations/2026_12_30_000088_old_open_boxes_part161.php'
mv -f 'resources/views/filament/boxes/old-open-boxes.blade.php.ds-new' 'resources/views/filament/boxes/old-open-boxes.blade.php'
mv -f 'routes/console.php.ds-new' 'routes/console.php'
mv -f 'tests/Feature/OldOpenBoxesPart161Test.php.ds-new' 'tests/Feature/OldOpenBoxesPart161Test.php'

echo "▶ Updating the database"
php artisan migrate --force

# Part 160: on the server the caches are not cleared here; they are replaced at the end, so pages stay fast
if php artisan list --raw 2>/dev/null | grep -q "^test "; then echo "▶ Clearing caches"; php artisan optimize:clear; php artisan filament:optimize-clear >/dev/null 2>&1 || true; else echo "▶ Caches stay on until they are replaced at the end"; fi
php artisan queue:restart >/dev/null 2>&1 || true   # the worker picks up the new code

echo "▶ Running the tests"
if php artisan list --raw 2>/dev/null | grep -q "^test "; then php artisan test --filter="OldOpenBoxesPart161|SameNumber|LoadTrip|ConnectorSend|ReturnUndoPart158|SeaWaitingPart157" || echo "Some tests failed — send the red text for help."; else echo "  (tests skipped: the test tools are not installed here)"; fi

# Part 119: on the server, cache settings, routes, views and Filament again (faster pages). Never on a computer with the test tools.
echo "▶ Caching for speed"
if php artisan list --raw 2>/dev/null | grep -q "^test "; then echo "  (skipped here: only on the server)"; elif [ "${NO_CACHE:-0}" = 1 ]; then echo "  (left off: see above)"; else
  # Part 156: 512 MB (the command line has 128 MB), one more try after 5 s, and the error shown when it still fails
  ds_cache() { php -d memory_limit=512M artisan optimize >/tmp/ds-cache.log 2>&1 && php -d memory_limit=512M artisan filament:optimize >>/tmp/ds-cache.log 2>&1 && php -d memory_limit=512M artisan route:list >/dev/null 2>>/tmp/ds-cache.log; }
  if ds_cache || { sleep 5; ds_cache; }; then echo "  ✓ settings, routes, views and Filament cached"
  else php artisan optimize:clear >/dev/null 2>&1 || true; php artisan filament:optimize-clear >/dev/null 2>&1 || true; echo "  ⚠ caching did not work, so it is left off (it turns on by itself within 5 minutes). Why:"; grep -iE "error|exception|exhausted|fail" /tmp/ds-cache.log | head -3 | cut -c1-200 || true; fi
fi

echo
echo "✓ Done. Backup: $BACKUP"
