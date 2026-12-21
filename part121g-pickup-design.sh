#!/usr/bin/env bash
#
# Dispatch System — Part 121 to 121g: Customer pickup (new Scan app look) + Pick boxes fix
# Only the files changed in this step; the rest of your project is left as it is.
#
#   cd /var/www/vhosts/icargoxpress.net/wmsv2.icargoxpress.net   (or your project folder)
#   bash part121g-pickup-design.sh

set -euo pipefail
[ -f artisan ] || { echo "Run this from inside your DispatchSystem project folder (the one with 'artisan')."; exit 1; }

STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP="../DispatchSystem-backup-$STAMP.tar.gz"
echo "▶ Backing up the project to $BACKUP"
tar -czf "$BACKUP" --exclude=vendor --exclude=node_modules --exclude=storage/logs .

echo "▶ Writing 28 files"

# ---------------------------------------------------------------- app/Filament/Company/Pages/CustomerPickups.php
mkdir -p 'app/Filament/Company/Pages'
cat > 'app/Filament/Company/Pages/CustomerPickups.php' <<'DISPATCH_FILE_END_0'
<?php

namespace App\Filament\Company\Pages;

use App\Filament\Shared\Pickups\CustomerPickupsPage;
use Illuminate\Support\Facades\Auth;

/** Part 121 (board 151b): Customer pickups. */
class CustomerPickups extends CustomerPickupsPage
{
    protected static ?int $navigationSort = 4;

    protected function isOffice(): bool
    {
        return false;
    }

    public static function canAccess(): bool
    {
        $u = Auth::user();
        if (! parent::canAccess() || ! $u) {
            return false;
        }

        return (\App\Support\Pickups\CustomerPickups::placeOf($u)['type'] ?? null) === 'hub';
    }
}
DISPATCH_FILE_END_0

# ---------------------------------------------------------------- app/Filament/Company/Pages/Routeinvoice.php
mkdir -p 'app/Filament/Company/Pages'
cat > 'app/Filament/Company/Pages/Routeinvoice.php' <<'DISPATCH_FILE_END_1'
<?php

namespace App\Filament\Company\Pages;

use App\Filament\Company\Resources\Deliverylogs\DeliverylogResource;
use App\Filament\Concerns\ResolvesOwnerTrip;
use App\Models\Invoice;
use App\Models\Tripinvoice;
use App\Services\TripAssignment;
use Filament\Actions\Action;
use Filament\Actions\BulkAction;
use Filament\Actions\BulkActionGroup;
use Filament\Pages\Page;
use Filament\Support\Icons\Heroicon;
use Filament\Tables\Columns\IconColumn;
use Filament\Tables\Columns\Summarizers\Count;
use Filament\Tables\Columns\TextColumn;
use Filament\Tables\Concerns\InteractsWithTable;
use Filament\Tables\Contracts\HasTable;
use Filament\Tables\Enums\RecordActionsPosition;
use Filament\Tables\Filters\SelectFilter;
use Filament\Tables\Grouping\Group;
use Filament\Tables\Table;
use Illuminate\Database\Eloquent\Builder;
use Illuminate\Database\Eloquent\Collection;
use Illuminate\Support\Facades\Auth;

/**
 * Partner hub: pick boxes that arrived at the hub and put them on one of the
 * hub's own delivery trips. Opened with ?ownerRecord={hub trip id}.
 */
class Routeinvoice extends Page implements HasTable
{
    use InteractsWithTable;
    use ResolvesOwnerTrip;

    protected static bool $shouldRegisterNavigation = false;

    protected string $view = 'filament.company.pages.routeinvoice';

    protected static ?string $title = 'Assign invoices';

    protected function ownerTripQuery(): Builder
    {
        return DeliverylogResource::getEloquentQuery();
    }

    public function table(Table $table): Table
    {
        return $table
            ->query(Tripinvoice::query()
                ->with(['invdata.consolidator:id,code,company_name', 'invdata.routearea', 'invdata.container'])
                ->where('is_loaded', true)
                ->where('logistichub_id', Auth::user()->logistichub_id)
                ->where('hub_assigned', false)
                ->tap(fn ($q) => \App\Support\Pickups\CustomerPickups::exclude($q, 'invoice_id'))) // Part 121: waiting for the customer
            ->defaultSort('created_at', 'desc')
            ->defaultGroup('invdata.receiver_name')
            ->groups([
                Group::make('invdata.receiver_name')->label('Receiver'),
                Group::make('invdata.boxtype')->label('Box type'),
                Group::make('invdata.routearea.description')->label('Route area'),
                Group::make('invdata.container.batch_no')->label('Batch no.'),
                Group::make('invdata.receiver_barangay')->label('Barangay'),
                Group::make('invdata.receiver_city')->label('City'),
                Group::make('invdata.receiver_province')->label('Province'),
            ])
            ->striped()
            ->emptyStateIcon(Heroicon::OutlinedInboxStack)
            ->emptyStateHeading('No boxes waiting at your hub')
            ->emptyStateDescription('Boxes appear here once they are loaded on a trip coming to your hub.')
            ->columns([
                TextColumn::make('invdata.invoice')
                    ->label('Invoice')
                    ->weight('bold')
                    ->searchable()
                    ->description(fn (Tripinvoice $record) => $record->invdata?->consolidator?->company_name),
                IconColumn::make('invdata.is_returned')->label('Returned')->boolean()->trueColor('warning')->alignCenter(),
                TextColumn::make('invdata.batchno')
                    ->label('Batch')
                    ->sortable(query: fn (Builder $query, string $direction): Builder => $query->orderBy(
                        Invoice::selectRaw('CAST(batchno AS UNSIGNED)')->whereColumn('invoices.id', 'tripinvoices.invoice_id'),
                        $direction === 'desc' ? 'desc' : 'asc',
                    )),
                TextColumn::make('invdata.sender_name')->label('Sender'),
                TextColumn::make('invdata.receiver_name')->label('Receiver')->weight('medium'),
                TextColumn::make('invdata.receiver_address')->label('Address')->wrap()->limit(40),
                TextColumn::make('invdata.receiver_province')->label('Province'),
                TextColumn::make('invdata.receiver_city')->label('City / Municipality'),
                TextColumn::make('invdata.receiver_barangay')->label('Barangay'),
                TextColumn::make('invdata.boxtype')
                    ->label('Box type')
                    ->badge()
                    ->color('gray')
                    ->summarize(Count::make()->label('Boxes')),
            ])
            ->filters([
                SelectFilter::make('is_returned')
                    ->label('Returned status')
                    ->options([1 => 'Returned', 0 => 'Not returned'])
                    ->query(fn (Builder $query, array $data) => filled($data['value'] ?? null)
                        ? $query->whereHas('invoice', fn (Builder $q) => $q->where('is_returned', $data['value']))
                        : $query),
                SelectFilter::make('receiver_province')
                    ->label('Province')
                    ->multiple()
                    ->searchable()
                    ->options(fn () => Invoice::query()
                        ->whereNotNull('receiver_province')
                        ->distinct()
                        ->orderBy('receiver_province')
                        ->pluck('receiver_province', 'receiver_province'))
                    ->query(fn (Builder $query, array $data) => filled($data['values'] ?? null)
                        ? $query->whereHas('invoice', fn (Builder $q) => $q->whereIn('receiver_province', $data['values']))
                        : $query),
            ])
            ->deferFilters(false)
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
                    ->action(fn (Tripinvoice $record) => $this->assignAndNotify(
                        fn () => app(TripAssignment::class)->addToHubTrip($this->ownerTrip(), [$record]),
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
                            fn () => app(TripAssignment::class)->addToHubTrip($this->ownerTrip(), $records),
                            $records->count(),
                        )),
                ]),
            ]);
    }
}
DISPATCH_FILE_END_1

# ---------------------------------------------------------------- app/Filament/Concerns/ScansInvoices.php
mkdir -p 'app/Filament/Concerns'
cat > 'app/Filament/Concerns/ScansInvoices.php' <<'DISPATCH_FILE_END_2'
<?php

namespace App\Filament\Concerns;

use App\Models\Invoice;
use App\Support\InvoiceLookup;
use Filament\Notifications\Notification;
use Illuminate\Support\Collection;

/**
 * Shared behaviour for the scan stations (load truck, unload container …).
 *
 * The page's form holds the selection (trip / container) in $data; the
 * <x-barcode-scanner method="scan" /> component calls scan() with each code.
 */
trait ScansInvoices
{
    use TakesBoxPhotos;

    public ?array $data = [];

    /** id of the last scanned invoice, its outcome and a short message */
    public ?int $lastInvoiceId = null;

    public ?string $lastStatus = null;

    /** Part 60: the code that was scanned last (Box history keeps it, also when no box was found). */
    public ?string $lastCode = null;

    public ?string $lastMessage = null;

    /** Board 58: two boxes with the scanned number still to do here: ['code' => …, 'options' => [SameNumber::choice …]]. */
    public ?array $which = null;

    /** The box picked in Which one? (invoice id), used by the next handleScan() only. */
    public ?int $pinInvoice = null;

    /** Handle one scanned / typed code. */
    abstract protected function handleScan(string $code): void;

    public function scan(string $code): void
    {
        $code = InvoiceLookup::normalize($code);

        $this->lastCode = null;
        if ($code === '') {
            return;
        }

        $selectionField = $this->selectionField();

        if ($selectionField && blank($this->data[$selectionField] ?? null)) {
            $this->scanResult('warning', 'Select '.$this->selectionLabel().' first, then scan.', notify: true);

            return;
        }

        $this->which = null;
        $this->lastCode = $code;
        // Part 60: the station writes its own Box history event; the model hooks stay quiet meanwhile
        \App\Support\Boxes\BoxEvents::$quiet = true;
        try {
            // Part 121: a box waiting for the customer is not picked or loaded
            if ($this->pickupBlocks() && ($pk = \App\Support\Pickups\CustomerPickups::waitingAmong($this->invoicesMatching($code)->filter(fn ($i) => ! $i->is_delivered)))) {
                if (property_exists($this, 'pick')) {
                    $this->pick = ['tone' => 'bad', 'title' => 'FOR CUSTOMER PICKUP · do not pick', 'code' => (string) $pk->invoice, 'why' => \App\Support\Pickups\CustomerPickups::line($pk).'.', 'undo' => null];
                }
                $this->scanResult('danger', 'FOR CUSTOMER PICKUP · do not load. Keep it here. '.\App\Support\Pickups\CustomerPickups::line($pk).'.', Invoice::find($pk->invoice_id));
            } elseif ($this->holdStep() === 'block' && ($hold = $this->heldFor($code))) {
                if (property_exists($this, 'pick')) {
                    // the Scan app's Pick screen shows this
                    $this->pick = ['tone' => 'bad', 'title' => 'ON HOLD · do not pick', 'code' => (string) $hold->invoice, 'why' => \App\Support\Boxes\Holds::line($hold).'. Leave it in H.', 'undo' => null];
                }
                $this->scanResult('danger', 'ON HOLD · do not load. Put it aside. '.\App\Support\Boxes\Holds::line($hold).'.', Invoice::find($hold->invoice_id));
            } else {
                $this->handleScan($code);
                // Part 66: received at a partner hub, but on hold: it stays at the hub
                if ($this->holdStep() === 'hub' && $this->lastStatus === 'success' && $this->lastInvoiceId && ($hold = \App\Support\Boxes\Holds::of($this->lastInvoiceId))) {
                    $this->lastMessage = 'ON HOLD · keep it at the hub. '.\App\Support\Boxes\Holds::line($hold).'.';
                }
                // Part 65: unloaded fine, but on hold: it goes to section H
                if ($this->holdStep() === 'mark' && $this->lastStatus === 'success' && $this->lastInvoiceId && ($hold = \App\Support\Boxes\Holds::of($this->lastInvoiceId))) {
                    if (property_exists($this, 'route')) {
                        $this->route = ['kind' => 'check', 'code' => \App\Support\Boxes\Holds::SECTION, 'name' => 'On hold · put it in H', 'color' => '#8a5a00', 'why' => \App\Support\Boxes\Holds::line($hold)];
                    }
                    $this->lastMessage = 'ON HOLD · put it in H. '.\App\Support\Boxes\Holds::line($hold).'.';
                }
            }
        } finally {
            \App\Support\Boxes\BoxEvents::$quiet = false;
        }
        // Part 62: say the result (a page in a panel; the Scan app says it itself)
        if ($text = $this->voiceText()) {
            $this->dispatch('ds-voice', text: $text);
        }
    }

    /** Part 62: the words for the last result ("C B, Cebu", "Received", "Already scanned"), or null. */
    public function voiceText(): ?string
    {
        if (! $this->lastStatus || ! in_array($this->lastStatus, ['success', 'warning', 'danger'], true)) {
            return null;
        }
        // Part 65
        if (str_starts_with((string) $this->lastMessage, 'ON HOLD · do not load')) {
            return 'On hold. Put it aside.';
        }
        if (str_starts_with((string) $this->lastMessage, 'ON HOLD · put it in H')) {
            return 'H. On hold.';
        }
        if (str_starts_with((string) $this->lastMessage, 'ON HOLD · keep it at the hub')) {
            return 'Received. On hold, keep it here.';
        }
        $route = property_exists($this, 'route') ? $this->route : null;
        $sec = null;
        if (is_array($route) && ! empty($route['code'])) {
            $kind = $route['kind'] ?? 'area';
            $sec = ['code' => $route['code'], 'kind' => in_array($kind, ['truck', 'check'], true) ? $kind : 'area',
                'name' => $kind === 'truck' ? ($route['trip'] ?? ($route['name'] ?? '')) : ($route['name'] ?? null),
                'spot' => is_string($route['spot'] ?? null) ? $route['spot'] : null];
        }

        return \App\Support\Voice\Voice::phrase(\Illuminate\Support\Facades\Auth::user(), \App\Support\Boxes\BoxEvents::stationStep($this), $this->lastStatus,
            ['section' => $sec, 'message' => (string) $this->lastMessage]);
    }

    /** Part 65: 'block' (pick, sort, load: a box on hold is refused), 'mark' (unload: shown as section H) or null. */
    protected function holdStep(): ?string
    {
        if (! \App\Support\Boxes\Holds::ready()) {
            return null;
        }
        $whLoad = $this instanceof \App\Filament\Shared\WarehouseTripScanPage && ($this->photoStep() === 'wh_load');

        return match (true) {
            $this instanceof \App\Filament\Shared\PickStation, $this instanceof \App\Filament\Shared\LoadTripPage, $whLoad => 'block',
            $this instanceof \App\Filament\Shared\UnloadContainerPage => 'mark',
            $this instanceof \App\Filament\Shared\Shipping\TruckReceiveStation, $this instanceof \App\Filament\Shared\Shipping\ShipmentScanStation && $this->photoStep() === 'hub_receive' => 'hub',
            default => null,
        };
    }

    /** Part 65: the hold on the scanned box, when every box with this number not delivered is on hold. */
    /** Part 121: the stations that must not take a box waiting for its customer. */
    protected function pickupBlocks(): bool
    {
        if (! \App\Support\Pickups\CustomerPickups::ready()) {
            return false;
        }

        return $this instanceof \App\Filament\Shared\PickStation || $this instanceof \App\Filament\Shared\LoadTripPage
            || ($this instanceof \App\Filament\Shared\WarehouseTripScanPage && $this->photoStep() === 'wh_load');
    }

    protected function heldFor(string $code): ?\App\Models\Invoiceissue
    {
        $boxes = $this->invoicesMatching($code)->filter(fn ($i) => ! $i->is_delivered);
        if ($boxes->isEmpty()) {
            return null;
        }
        $holds = \App\Support\Boxes\Holds::among($boxes->pluck('id'));

        return $holds->count() === $boxes->count() ? $holds->first() : null;
    }

    /** Which one? → the receiver was picked: scan that box. */
    public function chooseWhich(int $invoiceId): void
    {
        $w = $this->which;
        if (! $w || ! collect($w['options'] ?? [])->contains('id', $invoiceId)) {
            return;
        }
        $this->scanPinned($w['code'], $invoiceId);
    }

    /** Scan as if this exact box was scanned (Which one? on the Scan app). */
    public function scanPinned(string $code, int $invoiceId): void
    {
        $this->pinInvoice = $invoiceId;
        try {
            $this->scan($code);
        } finally {
            $this->pinInvoice = null;
        }
    }

    public function cancelWhich(): void
    {
        $this->which = null;
        $this->lastStatus = null;
        $this->lastMessage = null;
    }

    /**
     * Board 58: the row to use for this scan. Two or more still to do with this number: ask (returns false).
     * A picked box (pinInvoice) wins; one left to do: that one; none left: the first (for "already done").
     *
     * @param  callable(mixed): ?Invoice  $invoiceOf
     * @param  callable(mixed): bool  $done
     */
    protected function whichRow(string $code, Collection $rows, callable $invoiceOf, callable $done): mixed
    {
        if ($rows->isEmpty()) {
            return null;
        }
        if ($this->pinInvoice && ($hit = $rows->first(fn ($r) => (int) $invoiceOf($r)?->getKey() === $this->pinInvoice))) {
            return $hit;
        }
        $open = $rows->reject(fn ($r) => $done($r))->values();
        if ($open->count() > 1) {
            $this->askWhich($code, $open->map($invoiceOf)->filter());

            return false;
        }

        return $open->first() ?? $rows->first();
    }

    protected function askWhich(string $code, Collection $invoices): void
    {
        $invoices = \Illuminate\Database\Eloquent\Collection::make($invoices->values()->all())->loadMissing('container:id,container_no,batch_no');
        $this->which = ['code' => $code, 'options' => $invoices->map(fn (Invoice $i) => \App\Support\Boxes\SameNumber::choice($i))->values()->all()];
        $this->lastStatus = 'warning';
        $this->lastMessage = $invoices->count()." boxes have number {$code}. Which one? Look at the receiver on the sticker.";
        $this->lastInvoiceId = null;
        $this->dispatch('scan-result', status: 'which');
    }

    /** " · 1 of 2 · Ailene Gacita" after a pick among boxes with one number. */
    protected function whichSuffix(int $done, int $total, ?Invoice $invoice): string
    {
        return $total > 1 ? " · {$done} of {$total}".($invoice?->receiver_name ? ' · '.\Illuminate\Support\Str::title(\Illuminate\Support\Str::lower($invoice->receiver_name)) : '') : '';
    }

    public function stationHeading(): string
    {
        return 'Scan boxes onto the truck';
    }

    public function stationDescription(): string
    {
        return 'Pick the trip, then scan every box as it is loaded.';
    }

    public function stationIcon(): string
    {
        return 'heroicon-o-arrow-up-tray';
    }

    public function progressLabel(): string
    {
        return 'Boxes loaded on this trip';
    }

    /** Name of the form field that must be chosen before scanning (null = none). */
    protected function selectionField(): ?string
    {
        return null;
    }

    protected function selectionLabel(): string
    {
        return 'an option';
    }

    protected function scanResult(string $status, string $message, ?Invoice $invoice = null, bool $notify = true): void
    {
        $this->lastStatus = $status;
        $this->lastMessage = $message;
        $this->lastInvoiceId = $invoice?->getKey();
        $this->photoAfterScan($status);
        if ($invoice || $this->lastCode) {
            \App\Support\Boxes\BoxEvents::fromStation($this, $status, $message, $invoice);
        }

        if ($notify) {
            Notification::make()
                ->title($message)
                ->status($status)
                ->duration($status === 'success' ? 2500 : 6000)
                ->send();
        }

        $this->dispatch('scan-result', status: $status);
    }

    public function lastInvoice(): ?Invoice
    {
        return $this->lastInvoiceId ? Invoice::with('consolidator', 'routearea')->find($this->lastInvoiceId) : null;
    }

    /**
     * Other boxes from the same sender to the same receiver in the same container,
     * so the crew can see at a glance whether the whole household is on the truck.
     *
     * @param  callable(Invoice): array{trip: ?string, done: bool}  $describe
     */
    protected function householdRows(?Invoice $invoice, callable $describe): array
    {
        if (! $invoice) {
            return [];
        }

        return Invoice::query()
            ->where('container_id', $invoice->container_id)
            ->where('receiver_name', $invoice->receiver_name)
            ->where('sender_name', $invoice->sender_name)
            ->orderBy('invoice')
            ->get()
            ->map(fn (Invoice $box) => ['invoice' => $box->invoice, 'box' => $box->boxtype] + $describe($box))
            ->all();
    }

    /** Newest invoices with this number (the code is already normalised by scan()). */
    protected function invoicesMatching(string $code): Collection
    {
        // boxes not delivered first (two boxes can share a number, board 57)
        return Invoice::query()->where('invoice', $code)->orderByRaw('coalesce(is_delivered, 0) asc')->orderByDesc('id')->get();
    }
}
DISPATCH_FILE_END_2

# ---------------------------------------------------------------- app/Filament/Pages/CustomerPickups.php
mkdir -p 'app/Filament/Pages'
cat > 'app/Filament/Pages/CustomerPickups.php' <<'DISPATCH_FILE_END_3'
<?php

namespace App\Filament\Pages;

use App\Filament\Shared\Pickups\CustomerPickupsPage;
use Illuminate\Support\Facades\Auth;

/** Part 121 (board 151b): Customer pickups. */
class CustomerPickups extends CustomerPickupsPage
{
    protected static ?int $navigationSort = 4;

    protected function isOffice(): bool
    {
        return true;
    }

    public static function canAccess(): bool
    {
        $u = Auth::user();
        if (! parent::canAccess() || ! $u) {
            return false;
        }

        return $u && ($u->is_admin || $u->hasRole('super_admin'));
    }
}
DISPATCH_FILE_END_3

# ---------------------------------------------------------------- app/Filament/Scan/Pages/CustomerPickup.php
mkdir -p 'app/Filament/Scan/Pages'
cat > 'app/Filament/Scan/Pages/CustomerPickup.php' <<'DISPATCH_FILE_END_4'
<?php

namespace App\Filament\Scan\Pages;

use App\Models\BoxPhoto;
use App\Models\Invoice;
use App\Models\Pickups\CustomerPickup as Pickup;
use App\Support\Pickups\CustomerPickups;
use App\Support\ScanModes;
use Filament\Pages\Page;
use Illuminate\Support\Facades\Auth;
use Illuminate\Support\Facades\Storage;
use Illuminate\Support\Str;
use Livewire\Attributes\Locked;
use Livewire\WithFileUploads;

/**
 * Scan app › 🙋 Customer pickup (Part 121, boards 151–151d). No trip: the customer is here.
 * 1 the boxes waiting for pickup here (marked by the office, the warehouse or the hub), or find / scan a box
 * 2 the customer's boxes and where each is
 * 3 scan each box + Take picture (the big camera of Unload) + Good / Damaged
 * 4 who takes them: name, relationship, ID type + last 4, photo of the ID, photo of the person with the boxes, signature
 * 5 Release: Delivered, status ds.customer_pickup. The office prints the receipt.
 */
class CustomerPickup extends Page
{
    use WithFileUploads;

    protected string $view = 'filament.scan.pickup';

    protected static bool $shouldRegisterNavigation = false;

    protected static ?string $slug = 'pickup';

    protected static ?string $title = 'Customer pickup';

    /** scan (camera: find the customer, then their boxes) | proof | done · Part 121g (board 152) */
    #[Locked]
    public string $screen = 'scan';

    public string $find = '';

    /** a box of the customer being served (their set) */
    #[Locked]
    public ?int $customerBox = null;

    /** @var array<int, array{scanned: bool, cond: string, photo: bool}> boxes to hand over, by box id */
    #[Locked]
    public array $picked = [];

    #[Locked]
    public ?int $current = null;

    #[Locked]
    public ?array $msg = null;

    #[Locked]
    public ?int $startedAt = null;

    public string $pickedBy = '';

    public string $relationship = 'Receiver';

    public string $idType = '';

    public string $idLast4 = '';

    public $idShot = null;

    public $personShot = null;

    #[Locked]
    public ?string $idPhoto = null;

    #[Locked]
    public ?string $personPhoto = null;

    /** set by the signature pad (sign-pad.js) */
    public ?string $signature = null;

    public $signLat = null;

    public $signLng = null;

    #[Locked]
    public ?array $done = null;

    public static function canAccess(): bool
    {
        return CustomerPickups::ready() && CustomerPickups::placeOf(Auth::user()) !== null;
    }

    public static function waitingCount(): int
    {
        $place = CustomerPickups::placeOf(Auth::user());

        return $place && CustomerPickups::ready()
            ? Pickup::where('state', 'waiting')->where('place_type', $place['type'])->where('place_id', $place['id'])->count() : 0;
    }

    public function getHeading(): string
    {
        return '';
    }

    public function place(): array
    {
        return CustomerPickups::placeOf(Auth::user()) ?? abort(403);
    }

    // ------------------------------------------------------------------ 1 · find the customer

    public function openCustomer(int $boxId): void
    {
        $box = Invoice::find($boxId);
        if (! $box || CustomerPickups::setOf($box, $this->place())->isEmpty()) {
            $this->msg = ['tone' => 'bad', 'text' => 'That box is not for this place.'];

            return;
        }
        $this->customerBox = $box->id;
        $this->screen = 'scan';
        $this->msg = null;
        $this->start();
    }

    /** The one scanner of the screen: no customer yet → find them; else → their box. */
    public function scanCode(string $code): void
    {
        $this->customerBox ? $this->scanBox($code) : $this->findScan($code);
    }

    /** The scanner on the list screen: a box label opens its customer. */
    public function findScan(string $code): void
    {
        $code = trim($code);
        $box = Invoice::where('invoice', $code)->where(fn ($q) => $q->where('is_delivered', false)->orWhereNull('is_delivered'))->latest('id')->first();
        if (! $box || CustomerPickups::setOf($box, $this->place())->isEmpty()) {
            $this->msg = ['tone' => 'bad', 'text' => 'Box '.$code.' is not for this place, or it is delivered already.'];
            $this->dispatch('ds-pickup-result', kind: 'bad');

            return;
        }
        $this->openCustomer($box->id);
        // board 152: the box scanned to find the customer counts already (1 of 3)
        if (isset($this->picked[$box->id])) {
            $this->scanBox($code);
        } else {
            $this->msg = ['tone' => 'info', 'text' => $code.' is '.CustomerPickups::STATE_TEXT[CustomerPickups::stateOf($box, $this->place())].'. Scan the boxes that are here.'];
            $this->dispatch('ds-pickup-result', kind: 'warn');
        }
    }

    public function backToList(): void
    {
        $this->reset('customerBox', 'picked', 'current', 'msg', 'startedAt', 'pickedBy', 'relationship', 'idType', 'idLast4', 'idShot', 'personShot', 'idPhoto', 'personPhoto', 'signature', 'done');
        $this->screen = 'scan';
    }

    // ------------------------------------------------------------------ 3 · scan + take picture

    public function start(): void
    {
        $c = $this->customerData();
        $here = collect($c['boxes'] ?? [])->where('state', 'here');
        if ($here->isEmpty()) {
            $this->picked = [];
            $this->msg = ['tone' => 'bad', 'text' => 'None of the boxes is here yet. They stay For pickup.'];

            return;
        }
        $this->picked = $here->mapWithKeys(fn ($b) => [$b['id'] => ['scanned' => false, 'cond' => 'good', 'photo' => false]])->all();
        $this->startedAt = now()->timestamp;
        $this->current = null;
        $this->screen = 'scan';
    }

    /** The scanner on the scan screen: a box of the customer, here. */
    public function scanBox(string $code): void
    {
        $code = trim($code);
        $ids = array_keys($this->picked);
        $box = Invoice::whereIn('id', $ids)->where('invoice', $code)->first();
        if (! $box) {
            $other = Invoice::where('invoice', $code)->latest('id')->first();
            $this->msg = ['tone' => 'bad', 'text' => $other ? '✗ '.$code.' is not this customer’s box. Put it back.' : '✗ Box '.$code.' not found.'];
            $this->dispatch('ds-pickup-result', kind: 'bad');

            return;
        }
        if ($this->picked[$box->id]['scanned']) {
            $this->msg = ['tone' => 'info', 'text' => '↺ '.$code.' is scanned already.'];
            $this->current = $box->id;
            $this->dispatch('ds-pickup-result', kind: 'warn');

            return;
        }
        $this->picked[$box->id]['scanned'] = true;
        $this->current = $box->id;
        $this->msg = ['tone' => 'ok', 'text' => '✓ '.$code.' · box '.collect($this->picked)->where('scanned', true)->count().' of '.count($this->picked).' · take its picture'];
        $this->allowPhoto($box->id);
        $this->dispatch('ds-pickup-result', kind: 'ok');
    }

    /** Let the phone send the photo of this box in the back (ScanPhotoController), like Unload. */
    protected function allowPhoto(int $inv): void
    {
        $u = Auth::user();
        $ok = collect(session('scan-app.photo-ok', []))->filter(fn ($v) => ($v['at'] ?? 0) > now()->subHours(2)->timestamp)->take(-40)->all();
        $ok[$inv] = ['mode' => 'pickup', 'context' => ['warehouse_id' => $u?->warehouse_id, 'logistichub_id' => $u?->logistichub_id], 'at' => now()->timestamp];
        session(['scan-app.photo-ok' => $ok]);
    }

    public function photoQueued(int $invoiceId): void
    {
        if (isset($this->picked[$invoiceId])) {
            $this->picked[$invoiceId]['photo'] = true;
        }
    }

    public function setCond(int $id, string $cond): void
    {
        if (isset($this->picked[$id])) {
            $this->picked[$id]['cond'] = $cond === 'damaged' ? 'damaged' : 'good';
        }
    }

    /** Not handing this one over now (it stays For pickup). */
    public function leaveOut(int $id): void
    {
        unset($this->picked[$id]);
        if ($this->current === $id) {
            $this->current = null;
        }
        if (! $this->picked) {
            $this->backToList();
        }
    }

    public function hasPhoto(int $id): bool
    {
        return ($this->picked[$id]['photo'] ?? false)
            || BoxPhoto::where('invoice_id', $id)->where('step', 'pickup')->where('created_at', '>=', now()->setTimestamp($this->startedAt ?? now()->timestamp)->subMinute())->exists();
    }

    public function readyForProof(): bool
    {
        return $this->picked && collect($this->picked)->every(fn ($p, $id) => $p['scanned'] && $this->hasPhoto((int) $id));
    }

    public function toProof(): void
    {
        if (! $this->readyForProof()) {
            $this->msg = ['tone' => 'bad', 'text' => 'Scan every box and take its picture first.'];

            return;
        }
        $this->msg = null;
        $this->screen = 'proof';
        $this->dispatch('ds-scanner', paused: true);
    }

    public function backToCustomer(): void
    {
        $this->backToList();
    }

    public function backToScan(): void
    {
        $this->screen = 'scan';
        $this->dispatch('ds-scanner', paused: false);
    }

    // ------------------------------------------------------------------ 4 · proof

    public function addIdShot(): void
    {
        $this->idPhoto = $this->keepShot('idShot', 'id') ?? $this->idPhoto;
    }

    public function addPersonShot(): void
    {
        $this->personPhoto = $this->keepShot('personShot', 'person') ?? $this->personPhoto;
    }

    /** A photo from the big camera, kept on the private disk (not in Box photos: it shows an ID). */
    protected function keepShot(string $prop, string $what): ?string
    {
        if (! $this->{$prop}) {
            return null;
        }
        $this->validate([$prop => 'image|max:12288'], [], [$prop => 'photo']);
        $path = $this->{$prop}->storeAs('pickups/'.now()->format('Y/m'), Str::uuid().'-'.$what.'.jpg', 'local');
        $this->{$prop} = null;

        return $path ?: null;
    }

    public function release(): void
    {
        $this->validate([
            'pickedBy' => 'required|string|max:120',
            'relationship' => 'required|in:'.implode(',', CustomerPickups::RELATIONS),
            'idType' => 'required|string|max:60',
            'idLast4' => ['required', 'regex:/^[A-Za-z0-9]{4}$/'],
            'idPhoto' => 'required',
            'personPhoto' => 'required',
            'signature' => 'required|string',
        ], [
            'idLast4.regex' => 'Type the last 4 letters or numbers of the ID.',
            'idPhoto.required' => 'Take a photo of the ID.',
            'personPhoto.required' => 'Take a photo of the person with the boxes.',
            'signature.required' => 'Ask them to sign.',
        ], ['pickedBy' => 'name', 'idType' => 'ID type', 'idLast4' => 'last 4 of the ID']);
        if (! $this->readyForProof()) {
            $this->screen = 'scan';

            return;
        }
        $sig = null;
        if (preg_match('#^data:image/png;base64,(.+)$#', (string) $this->signature, $m)) {
            $sig = 'pickups/'.now()->format('Y/m').'/'.Str::uuid().'-sign.png';
            Storage::disk('local')->put($sig, base64_decode($m[1]));
        }
        try {
            $rel = CustomerPickups::release($this->place(), collect($this->picked)->map(fn ($p) => $p['cond'])->all(), [
                'picked_by' => $this->pickedBy, 'relationship' => $this->relationship, 'id_type' => $this->idType, 'id_last4' => $this->idLast4,
                'id_photo' => $this->idPhoto, 'person_photo' => $this->personPhoto, 'signature' => $sig,
            ], Auth::user());
        } catch (\InvalidArgumentException $e) {
            $this->msg = ['tone' => 'bad', 'text' => $e->getMessage()];

            return;
        }
        $c = $this->customerData();
        $this->done = ['n' => $rel->boxes, 'by' => $rel->picked_by, 'rel' => $rel->relationship, 'name' => $c['name'] ?? '',
            'left' => collect($c['boxes'] ?? [])->reject(fn ($b) => isset($this->picked[$b['id']]))->map(fn ($b) => $b['invoice'].' · '.CustomerPickups::STATE_TEXT[$b['state']])->values()->all()];
        $this->screen = 'done';
    }

    public function nextCustomer(): void
    {
        $this->backToList();
    }

    // ------------------------------------------------------------------ view

    public function customerData(): array
    {
        $box = $this->customerBox ? Invoice::find($this->customerBox) : null;

        return $box ? CustomerPickups::customer($box, $this->place()) : [];
    }

    protected function getViewData(): array
    {
        $place = $this->place();
        $c = $this->customerBox && in_array($this->screen, ['scan', 'proof'], true) ? $this->customerData() : [];
        $boxes = collect($c['boxes'] ?? [])->keyBy('id');

        return [
            'placeName' => CustomerPickups::placeName($place['type'], $place['id']),
            'waiting' => ! $this->customerBox ? CustomerPickups::waitingList($place, $this->find) : collect(),
            'results' => ! $this->customerBox && mb_strlen(trim($this->find)) >= 3 ? CustomerPickups::search($this->find, $place, 20) : [],
            'customer' => $c,
            'boxes' => $boxes,
            'currentBox' => $this->current ? Invoice::find($this->current) : null,
            'homeUrl' => ScanApp::getUrl(),
            'scanner' => ScanModes::scanner('scanCode', 1500),
            'relations' => CustomerPickups::RELATIONS,
            'idTypes' => CustomerPickups::ID_TYPES,
        ];
    }
}
DISPATCH_FILE_END_4

# ---------------------------------------------------------------- app/Filament/Shared/Pickups/CustomerPickupsPage.php
mkdir -p 'app/Filament/Shared/Pickups'
cat > 'app/Filament/Shared/Pickups/CustomerPickupsPage.php' <<'DISPATCH_FILE_END_5'
<?php

namespace App\Filament\Shared\Pickups;

use App\Models\Invoice;
use App\Models\Pickups\CustomerPickup;
use App\Models\Pickups\CustomerPickupRelease;
use App\Support\Pickups\CustomerPickups;
use BackedEnum;
use Filament\Actions\Action;
use Filament\Forms\Components\CheckboxList;
use Filament\Forms\Components\Select;
use Filament\Forms\Components\Textarea;
use Filament\Notifications\Notification;
use Filament\Pages\Page;
use Filament\Schemas\Components\Utilities\Get;
use Filament\Schemas\Components\Utilities\Set;
use Filament\Support\Icons\Heroicon;
use Illuminate\Support\Facades\Auth;
use Illuminate\Support\Str;

/**
 * Part 121 (boards 151b, 151d): Customer pickups, the same page in Admin, Warehouse and the partner hub panel.
 * Waiting (marked for pickup) and Released; + Mark for pickup; Unmark; 🖨 Receipt (the office prints, not the Scan app).
 * Warehouse and hub see their own place only; Admin sees all, with a Where filter, and picks the place when marking.
 */
abstract class CustomerPickupsPage extends Page
{
    protected string $view = 'filament.pickups.office';

    protected static string|BackedEnum|null $navigationIcon = Heroicon::OutlinedHandRaised;

    protected static ?string $navigationLabel = 'Customer pickups';

    protected static ?string $title = 'Customer pickups';

    protected static ?string $slug = 'customer-pickups';

    public string $tab = 'waiting';

    public string $find = '';

    public string $where = '';

    public string $when = 'today';

    /** Admin sees every place; the others only their own. */
    abstract protected function isOffice(): bool;

    public static function canAccess(): bool
    {
        return CustomerPickups::ready() && Auth::check();
    }

    /** null = every place (Admin), else this person's place */
    public function place(): ?array
    {
        if ($this->isOffice()) {
            return CustomerPickups::parsePlace($this->where);
        }

        return CustomerPickups::placeOf(Auth::user()) ?? ['type' => 'warehouse', 'id' => 0];
    }

    public function setTab(string $tab): void
    {
        $this->tab = in_array($tab, ['waiting', 'released'], true) ? $tab : 'waiting';
    }

    public function unmark(int $id): void
    {
        $p = CustomerPickup::find($id);
        if (! $p || ! $this->mine($p->place_type, (int) $p->place_id)) {
            return;
        }
        // the whole customer line: every waiting box of the same set at this place
        $set = $p->box?->set_key;
        $rows = $set ? CustomerPickup::where('state', 'waiting')->where('place_type', $p->place_type)->where('place_id', $p->place_id)
            ->whereIn('invoice_id', Invoice::where('set_key', $set)->select('id'))->get() : collect([$p]);
        $n = $rows->filter(fn ($r) => CustomerPickups::unmark($r, Auth::user()))->count();
        Notification::make()->title($n.' '.Str::plural('box', $n).' back to trips')->success()->send();
    }

    protected function mine(string $type, int $id): bool
    {
        if ($this->isOffice()) {
            return true;
        }
        $p = CustomerPickups::placeOf(Auth::user());

        return $p && $p['type'] === $type && $p['id'] === $id;
    }

    public function markAction(): Action
    {
        $scope = fn () => $this->isOffice() ? null : $this->place();

        return Action::make('mark')
            ->label('+ Mark for pickup')
            ->color('warning')
            ->modalHeading('Mark for pickup')
            ->modalDescription('The customer called: they will pick up the boxes. The boxes leave trips until they are released or unmarked.')
            ->modalSubmitActionLabel('Mark for pickup')
            ->schema(fn () => array_values(array_filter([
                Select::make('box')->label('Find the customer')->placeholder('Invoice, name or phone')->searchable()->required()->live()
                    ->getSearchResultsUsing(fn (string $search) => collect(CustomerPickups::search($search, $scope()))
                        ->mapWithKeys(fn ($r) => [$r['boxes']->first()['id'] => $r['name'].' · '.$r['city'].($r['phone4'] ? ' · ••'.$r['phone4'] : '').' · '.$r['boxes']->count().' '.Str::plural('box', $r['boxes']->count())])->all())
                    ->getOptionLabelUsing(fn ($value) => ($b = Invoice::find($value)) ? Str::title((string) $b->receiver_name).' · '.$b->invoice : null)
                    ->afterStateUpdated(fn (Set $set, $state) => $set('boxes', array_keys($this->boxOptions($state, $scope())))),
                CheckboxList::make('boxes')->label('Boxes')->required()->columns(2)
                    ->options(fn (Get $get) => $this->boxOptions($get('box'), $scope()))
                    ->visible(fn (Get $get) => filled($get('box'))),
                $this->isOffice() ? Select::make('place')->label('Where will the customer pick up?')->options(CustomerPickups::places())->required()->searchable() : null,
                Textarea::make('note')->label('Note (optional)')->rows(2)->maxLength(250)->placeholder('Called Dec 18, coming Saturday'),
            ])))
            ->action(function (array $data): void {
                $place = $this->isOffice() ? CustomerPickups::parsePlace($data['place'] ?? null) : CustomerPickups::placeOf(Auth::user());
                if (! $place) {
                    return;
                }
                $boxes = Invoice::whereIn('id', (array) ($data['boxes'] ?? []))->get();
                $n = CustomerPickups::mark($boxes, $place, Auth::user(), $data['note'] ?? null);
                Notification::make()->title($n.' '.Str::plural('box', $n).' marked for pickup at '.CustomerPickups::placeName($place['type'], $place['id']))->success()->send();
                $this->tab = 'waiting';
            });
    }

    /** The boxes of the customer that can be marked: not delivered, not waiting already. */
    protected function boxOptions($boxId, ?array $place): array
    {
        $box = $boxId ? Invoice::find($boxId) : null;
        if (! $box) {
            return [];
        }

        return CustomerPickups::setOf($box, $place)->reject(fn ($b) => CustomerPickups::waitingOf($b))
            ->mapWithKeys(fn ($b) => [$b->id => $b->invoice.($b->boxtype ? ' · '.Str::title(trim((string) $b->boxtype)) : '')])->all();
    }

    protected function getViewData(): array
    {
        $place = $this->place();
        $waiting = CustomerPickups::waitingList($place, $this->find);
        $released = $this->tab === 'released' ? CustomerPickups::releasedList($place, $this->when) : collect();
        if ($this->tab === 'released' && trim($this->find) !== '') {
            $f = mb_strtolower(trim($this->find));
            $released = $released->filter(fn ($r) => str_contains(mb_strtolower($r->picked_by), $f)
                || $r->pickups->contains(fn ($p) => str_contains(mb_strtolower((string) $p->box?->receiver_name), $f) || str_contains((string) $p->invoice, $f)));
        }

        return [
            'office' => $this->isOffice(),
            'placeName' => $place ? CustomerPickups::placeName($place['type'], $place['id']) : 'All warehouses and hubs',
            'places' => $this->isOffice() ? CustomerPickups::places() : [],
            'waiting' => $waiting,
            'over7' => $waiting->where('days', '>=', 7)->count(),
            'releasedToday' => CustomerPickups::releasedList($place, 'today')->count(),
            'released' => $released,
        ];
    }

    /** Links of a release: receipt (all its boxes) and the proof. */
    public static function receiptUrl(CustomerPickupRelease $r): string
    {
        return route('pickups.receipt', ['release' => $r->id]);
    }
}
DISPATCH_FILE_END_5

# ---------------------------------------------------------------- app/Filament/Warehouse/Pages/CustomerPickups.php
mkdir -p 'app/Filament/Warehouse/Pages'
cat > 'app/Filament/Warehouse/Pages/CustomerPickups.php' <<'DISPATCH_FILE_END_6'
<?php

namespace App\Filament\Warehouse\Pages;

use App\Filament\Shared\Pickups\CustomerPickupsPage;
use Illuminate\Support\Facades\Auth;

/** Part 121 (board 151b): Customer pickups. */
class CustomerPickups extends CustomerPickupsPage
{
    protected static ?int $navigationSort = 4;

    protected function isOffice(): bool
    {
        return false;
    }

    public static function canAccess(): bool
    {
        $u = Auth::user();
        if (! parent::canAccess() || ! $u) {
            return false;
        }

        return (\App\Support\Pickups\CustomerPickups::placeOf($u)['type'] ?? null) === 'warehouse';
    }
}
DISPATCH_FILE_END_6

# ---------------------------------------------------------------- app/Http/Controllers/PickupReceiptController.php
mkdir -p 'app/Http/Controllers'
cat > 'app/Http/Controllers/PickupReceiptController.php' <<'DISPATCH_FILE_END_7'
<?php

namespace App\Http\Controllers;

use App\Models\Invoice;
use App\Models\Pickups\CustomerPickupRelease;
use App\Support\Pickups\CustomerPickups;
use Illuminate\Http\Request;
use Illuminate\Support\Facades\Storage;
use Symfony\Component\HttpFoundation\Response;

/**
 * Part 121 (boards 151c, 151d): the delivery receipt of picked-up boxes, printed in the office.
 * The same template as a delivery; the lines are filled from the Scan app and stamped "Picked up at …".
 */
class PickupReceiptController extends InvoiceController
{
    protected function allowed(Request $request, CustomerPickupRelease $r): bool
    {
        return $this->allowedAt($request, (string) $r->place_type, (int) $r->place_id);
    }

    protected function allowedAt(Request $request, string $type, int $id): bool
    {
        $u = $request->user();
        if (! $u) {
            return false;
        }
        // the office: an admin account (the super_admin role alone is not enough: every demo account has it)
        if ($u->is_admin || $u->panelcategory?->code === 'adm') {
            return true;
        }
        $p = CustomerPickups::placeOf($u);

        return $p && $p['type'] === $type && $p['id'] === $id;
    }

    public function receipt(Request $request, int $release): Response
    {
        $r = CustomerPickupRelease::with('pickups')->findOrFail($release);
        abort_unless($this->allowed($request, $r), 403);
        $ids = $r->pickups->pluck('invoice_id');
        if ($request->filled('box')) {
            $ids = $ids->intersect([(int) $request->query('box')]);
        }
        $boxes = Invoice::whereIn('id', $ids)->orderBy('invoice')->get();
        abort_if($boxes->isEmpty(), 404);

        $pages = $boxes->map(function (Invoice $box) {
            $data = static::receiptData($box);
            // no truck, no driver: the customer took it at the warehouse or hub
            $data['driver'] = (object) ['full_name' => 'Customer pickup'];
            $data['leadman'] = (object) ['full_name' => '—'];
            $data['truck'] = (object) ['plate_no' => '—', 'description' => '—'];
            $data['signed'] = CustomerPickups::receiptFill($box);

            return view('invoices.pdfinvoice', $data)->render();
        })->all();

        return $this->pdf($pages, 'pickup-'.$r->id.'.pdf');
    }

    /**
     * Part 121d (board 151e): before the pickup, from Waiting. Each box of the customer waiting at this place:
     * the receipt stamped FOR PICKUP, the lines blank for the customer to fill and sign by hand.
     */
    public function waiting(Request $request, int $pickup): Response
    {
        $p = \App\Models\Pickups\CustomerPickup::with('box', 'marker')->where('state', 'waiting')->findOrFail($pickup);
        abort_unless($this->allowedAt($request, (string) $p->place_type, (int) $p->place_id), 403);

        return $this->pdf(static::waitingPages($p), 'for-pickup-'.$p->id.'.pdf');
    }

    /** The pages of the receipt before the pickup (one per waiting box of the customer). @return list<string> */
    public static function waitingPages(\App\Models\Pickups\CustomerPickup $p): array
    {
        $set = $p->box?->set_key;
        $rows = $set ? \App\Models\Pickups\CustomerPickup::with('box', 'marker')->where('state', 'waiting')->where('place_type', $p->place_type)->where('place_id', $p->place_id)
            ->whereIn('invoice_id', Invoice::where('set_key', $set)->select('id'))->get() : collect([$p]);
        $rows = $rows->filter(fn ($r) => $r->box)->sortBy('invoice')->values();
        $place = CustomerPickups::placeName((string) $p->place_type, (int) $p->place_id);

        return $rows->map(function ($r) use ($rows, $place) {
            $data = static::receiptData($r->box);
            $data['driver'] = (object) ['full_name' => 'Customer pickup'];
            $data['leadman'] = (object) ['full_name' => '—'];
            $data['truck'] = (object) ['plate_no' => '—', 'description' => '—'];
            $data['signed'] = ['blank' => true, 'stamp' => 'FOR PICKUP AT '.\Illuminate\Support\Str::upper($place), 'stamp_color' => '#b45309',
                'stamp_at' => 'marked '.$r->marked_at?->format('M j, Y'), 'truck' => '—',
                'remarks' => 'For customer pickup at '.$place.' · marked by '.($r->marker?->full_name ?? '—').' · '.$rows->count().' '.\Illuminate\Support\Str::plural('box', $rows->count()).($r->note ? ' · “'.$r->note.'”' : '')];

            return view('invoices.pdfinvoice', $data)->render();
        })->all();
    }

    /** The ID photo, the photo of the person or the signature (private files). */
    public function proof(Request $request, int $release, string $what): Response
    {
        $r = CustomerPickupRelease::findOrFail($release);
        abort_unless($this->allowed($request, $r), 403);
        $path = match ($what) {
            'id' => $r->id_photo, 'person' => $r->person_photo, 'signature' => $r->signature, default => null,
        };
        abort_unless($path && Storage::disk('local')->exists($path), 404);

        return response(Storage::disk('local')->get($path), 200, [
            'Content-Type' => str_ends_with($path, '.png') ? 'image/png' : 'image/jpeg',
            'Cache-Control' => 'private, max-age=600',
            'X-Robots-Tag' => 'noindex',
        ]);
    }
}
DISPATCH_FILE_END_7

# ---------------------------------------------------------------- app/Http/Controllers/ScanPhotoController.php
mkdir -p 'app/Http/Controllers'
cat > 'app/Http/Controllers/ScanPhotoController.php' <<'DISPATCH_FILE_END_8'
<?php

namespace App\Http\Controllers;

use App\Models\BoxPhoto;
use App\Models\Invoice;
use App\Models\PhotoSetting;
use App\Support\Photos\BoxPhotos;
use App\Support\ScanModes;
use Illuminate\Http\JsonResponse;
use Illuminate\Http\Request;

/**
 * Scan app: a box photo sent in the back (board 51), so the crew scans the next box while it uploads.
 * Only for a box this person just scanned in the Scan app (kept in the session for 2 hours).
 */
class ScanPhotoController extends Controller
{
    public function store(Request $request): JsonResponse
    {
        $data = $request->validate([
            'photo' => 'required|image|max:12288',
            'invoice_id' => 'required|integer',
            'condition' => 'nullable|string|in:'.implode(',', array_keys(BoxPhoto::CONDITIONS)),
            'note' => 'nullable|string|max:250',
        ], ['photo.image' => 'That file is not a photo.']);

        $ok = session('scan-app.photo-ok', [])[(int) $data['invoice_id']] ?? null;
        $user = $request->user();
        // Part 105: a box sorted in Sort to trips (no scan mode: the step and trip come with it)
        if ($ok && ($ok['mode'] ?? null) === 'sort' && ($ok['at'] ?? 0) >= now()->subHours(2)->timestamp) {
            $step = (string) ($ok['step'] ?? 'load');
            if (! PhotoSetting::current()->allows($step)) {
                return response()->json(['message' => 'Photos are off for this scan.'], 403);
            }
            $note = trim('Sort to trips'.(! empty($data['note']) ? ' · '.$data['note'] : ''));
            $photo = BoxPhotos::store($request->file('photo'), $step, Invoice::findOrFail((int) $data['invoice_id']), (array) ($ok['context'] ?? []), $user, $data['condition'] ?? null, $note);

            return response()->json(['id' => $photo->id, 'issue' => $photo->condition && $photo->condition !== 'good']);
        }
        // Part 121: a box handed to the customer (Customer pickup in the Scan app)
        if ($ok && ($ok['mode'] ?? null) === 'pickup' && ($ok['at'] ?? 0) >= now()->subHours(2)->timestamp) {
            $note = trim('Customer pickup'.(! empty($data['note']) ? ' · '.$data['note'] : ''));
            $photo = BoxPhotos::store($request->file('photo'), 'pickup', Invoice::findOrFail((int) $data['invoice_id']), (array) ($ok['context'] ?? []), $user, $data['condition'] ?? null, $note);

            return response()->json(['id' => $photo->id, 'issue' => false]);
        }
        $mode = $ok ? (ScanModes::for($user)[$ok['mode']] ?? null) : null;
        if (! $ok || ! $mode || ($ok['at'] ?? 0) < now()->subHours(2)->timestamp) {
            return response()->json(['message' => 'Scan the box again, then take the photo.'], 403);
        }
        $station = app($mode['class']);
        $station->data = [$mode['field'] => $ok['choice']];
        $step = $station->photoStep();
        if (! $step || ! PhotoSetting::current()->allows($step)) {
            return response()->json(['message' => 'Photos are off for this scan.'], 403);
        }
        $invoice = Invoice::findOrFail((int) $data['invoice_id']);
        // Part 78 (board 117): a photo of a box verified before (the phone hung) is marked "added later"
        $note = $data['note'] ?? null;
        if (! empty($ok['later'])) {
            $note = trim(($note ? $note.' · ' : '').'added later');
        }
        $photo = BoxPhotos::store($request->file('photo'), $step, $invoice, $station->photoContext(), $user, $data['condition'] ?? null, $note);

        // Part 72: tell the phone when a photo that is not Good made (or joined) an Invoice issue
        return response()->json(['id' => $photo->id, 'issue' => $photo->condition && $photo->condition !== 'good']);
    }
}
DISPATCH_FILE_END_8

# ---------------------------------------------------------------- app/Models/BoxPhoto.php
mkdir -p 'app/Models'
cat > 'app/Models/BoxPhoto.php' <<'DISPATCH_FILE_END_9'
<?php

namespace App\Models;

use Illuminate\Database\Eloquent\Builder;
use Illuminate\Database\Eloquent\Model;
use Illuminate\Database\Eloquent\Relations\BelongsTo;
use Illuminate\Support\Facades\Storage;

/** One photo taken while scanning. Every capture is its own row and file; nothing is replaced. */
class BoxPhoto extends Model
{
    public const STEPS = [
        'unload' => 'Unloading a container',
        'load' => 'Loading a delivery truck',
        'hub_load' => 'Loading at a partner hub',
        'wh_load' => 'Warehouse to warehouse: loading',
        'wh_unload' => 'Warehouse to warehouse: unloading',
        'return' => 'Returning boxes',
        'hub_receive' => 'Receiving at a partner hub',
    ];

    public const SHORT = [
        'unload' => 'Unload', 'load' => 'Load', 'hub_load' => 'Hub load',
        'wh_load' => 'WH transfer load', 'wh_unload' => 'WH transfer unload', 'return' => 'Return', 'hub_receive' => 'Hub receive', 'chat' => 'Chat',
        'delivery' => 'Delivery', // Part 95: added from Box photos (photo only, no status change)
        'pickup' => 'Customer pickup', // Part 121
    ];

    public const CONDITIONS = ['good' => 'Good', 'damaged' => 'Damaged', 'wet' => 'Wet', 'open' => 'Open'];

    protected $guarded = [];

    protected function casts(): array
    {
        return ['taken_at' => 'datetime', 'is_batch' => 'boolean'];
    }

    public function box(): BelongsTo
    {
        return $this->belongsTo(Invoice::class, 'invoice_id');
    }

    public function container(): BelongsTo
    {
        return $this->belongsTo(Container::class);
    }

    public function deliverylog(): BelongsTo
    {
        return $this->belongsTo(Deliverylog::class);
    }

    public function whdeliverylog(): BelongsTo
    {
        return $this->belongsTo(Whdeliverylog::class);
    }

    public function user(): BelongsTo
    {
        return $this->belongsTo(User::class);
    }

    public function warehouse(): BelongsTo
    {
        return $this->belongsTo(Warehouse::class);
    }

    public function logistichub(): BelongsTo
    {
        return $this->belongsTo(Logistichub::class);
    }

    /**
     * Who may see which photos: admin and warehouse staff see all;
     * partner hub staff see photos of boxes sent to their hub or taken by them.
     */
    public function scopeVisibleTo(Builder $query, ?User $user): Builder
    {
        if (! $user) {
            return $query->whereRaw('1 = 0');
        }
        if ($user->hasRole('super_admin')) {
            return $query;
        }
        $hub = $user->logistichub_id ? Logistichub::find($user->logistichub_id) : null;
        if (! $hub || ! $hub->is_company) {
            // admin and warehouse staff
            return ($hub || $user->warehouse_id) ? $query : $query->whereRaw('1 = 0');
        }

        return $query->where(fn (Builder $q) => $q->where('logistichub_id', $hub->id)
            ->orWhereIn('invoice_id', Tripinvoice::where('logistichub_id', $hub->id)->select('invoice_id')));
    }

    public function scopeSearch(Builder $query, string $term): Builder
    {
        $term = trim($term);
        if ($term === '') {
            return $query;
        }

        return $query->where(fn (Builder $q) => $q->where('invoice', 'like', "%{$term}%")
            ->orWhereHas('container', fn (Builder $c) => $c->where('container_no', 'like', "%{$term}%"))
            ->orWhereHas('deliverylog', fn (Builder $d) => $d->where('trip_number', 'like', "%{$term}%"))
            ->orWhereHas('whdeliverylog', fn (Builder $d) => $d->where('trip_number', 'like', "%{$term}%")));
    }

    public function url(): string
    {
        return route('box-photos.show', $this);
    }

    public function downloadUrl(): string
    {
        return route('box-photos.download', $this);
    }

    /** Where it was taken: container or trip. */
    public function reference(): string
    {
        return match (true) {
            (bool) $this->deliverylog_id => 'Trip '.($this->deliverylog?->trip_number ?? '#'.$this->deliverylog_id),
            (bool) $this->whdeliverylog_id => 'WH trip '.($this->whdeliverylog?->trip_number ?? '#'.$this->whdeliverylog_id),
            (bool) $this->container_id => 'Container '.($this->container?->container_no ?? '#'.$this->container_id),
            default => '—',
        };
    }

    public function place(): string
    {
        return $this->warehouse?->name ?? $this->logistichub?->hub_name ?? '';
    }

    /** INV004521_unload_2.jpg — position among the photos of this box at this step. */
    public function fileName(?int $n = null): string
    {
        $n ??= static::where('invoice_id', $this->invoice_id)->where('step', $this->step)->where('is_batch', $this->is_batch)
            ->where('id', '<=', $this->id)->count();
        $base = $this->is_batch ? 'batch_'.str($this->reference())->slug('_') : ($this->invoice ?: 'box');

        return $base.'_'.$this->step.'_'.max(1, $n).'.jpg';
    }

    public function exists(): bool
    {
        return Storage::disk('box')->exists($this->path);
    }

    protected static function booted(): void
    {
        static::deleting(fn (BoxPhoto $p) => Storage::disk('box')->delete($p->path));
    }
}
DISPATCH_FILE_END_9

# ---------------------------------------------------------------- app/Models/Pickups/CustomerPickup.php
mkdir -p 'app/Models/Pickups'
cat > 'app/Models/Pickups/CustomerPickup.php' <<'DISPATCH_FILE_END_10'
<?php

namespace App\Models\Pickups;

use App\Models\Invoice;
use App\Models\User;
use Illuminate\Database\Eloquent\Model;
use Illuminate\Database\Eloquent\Relations\BelongsTo;

/** Part 121: one box marked "For pickup" at a warehouse or a partner hub. */
class CustomerPickup extends Model
{
    protected $guarded = ['id'];

    protected function casts(): array
    {
        return ['marked_at' => 'datetime', 'released_at' => 'datetime', 'cancelled_at' => 'datetime'];
    }

    public function box(): BelongsTo
    {
        return $this->belongsTo(Invoice::class, 'invoice_id');
    }

    public function release(): BelongsTo
    {
        return $this->belongsTo(CustomerPickupRelease::class, 'release_id');
    }

    public function marker(): BelongsTo
    {
        return $this->belongsTo(User::class, 'marked_by');
    }
}
DISPATCH_FILE_END_10

# ---------------------------------------------------------------- app/Models/Pickups/CustomerPickupRelease.php
mkdir -p 'app/Models/Pickups'
cat > 'app/Models/Pickups/CustomerPickupRelease.php' <<'DISPATCH_FILE_END_11'
<?php

namespace App\Models\Pickups;

use App\Models\User;
use Illuminate\Database\Eloquent\Model;
use Illuminate\Database\Eloquent\Relations\BelongsTo;
use Illuminate\Database\Eloquent\Relations\HasMany;
use Illuminate\Support\Facades\Storage;

/** Part 121: one hand-over in the Scan app: who took the boxes, the ID (last 4), photos and signature. */
class CustomerPickupRelease extends Model
{
    protected $guarded = ['id'];

    protected function casts(): array
    {
        return ['released_at' => 'datetime'];
    }

    public function staff(): BelongsTo
    {
        return $this->belongsTo(User::class, 'user_id');
    }

    public function pickups(): HasMany
    {
        return $this->hasMany(CustomerPickup::class, 'release_id');
    }

    /** The signature as a data URL for the receipt (the file is private). */
    public function signatureData(): ?string
    {
        if (! $this->signature || ! Storage::disk('local')->exists($this->signature)) {
            return null;
        }

        return 'data:image/png;base64,'.base64_encode(Storage::disk('local')->get($this->signature));
    }
}
DISPATCH_FILE_END_11

# ---------------------------------------------------------------- app/Providers/Filament/ScanPanelProvider.php
mkdir -p 'app/Providers/Filament'
cat > 'app/Providers/Filament/ScanPanelProvider.php' <<'DISPATCH_FILE_END_12'
<?php

namespace App\Providers\Filament;

use App\Filament\Auth\ScanLogin;
use App\Filament\Scan\Pages\ScanApp;
use App\Providers\Filament\Concerns\ConfiguresDispatchPanel;
use App\Support\Pwa;
use Filament\Panel;
use Filament\PanelProvider;
use Filament\View\PanelsRenderHook;

/**
 * The Scan app: one phone screen for loading and unloading crews.
 * Warehouse, partner hub and office accounts sign in here; each sees only its own scans.
 * It installs on the phone as its own app ("Speedtech Scan"), see App\Support\Pwa.
 */
class ScanPanelProvider extends PanelProvider
{
    use ConfiguresDispatchPanel;

    public function panel(Panel $panel): Panel
    {
        return $this->dispatchPanel($panel, 'Scan', ScanLogin::class)
            ->id('scan')
            ->path('scan')
            ->topbar(false)
            ->navigation(false)
            ->pages([ScanApp::class, \App\Filament\Scan\Pages\Chat::class, \App\Filament\Scan\Pages\SortTrips::class, \App\Filament\Scan\Pages\CustomerPickup::class]) // Part 121: Customer pickup
            ->renderHook(PanelsRenderHook::HEAD_END, fn (): string => view('pwa.head', $this->appData())->render())
            ->renderHook(PanelsRenderHook::BODY_END, fn (): string => view('pwa.body', $this->appData())->render());
    }

    /** @return array{panel: string, name: string, version: string} */
    protected function appData(): array
    {
        return ['panel' => 'scan', 'name' => Pwa::name('scan'), 'version' => Pwa::version()];
    }
}
DISPATCH_FILE_END_12

# ---------------------------------------------------------------- app/Support/Boxes/Holds.php
mkdir -p 'app/Support/Boxes'
cat > 'app/Support/Boxes/Holds.php' <<'DISPATCH_FILE_END_13'
<?php

namespace App\Support\Boxes;

use App\Models\AppSetting;
use App\Models\Boxissue;
use App\Models\Invoice;
use App\Models\Invoiceissue;
use App\Models\User;
use App\Support\Inventory\FloorFixes;
use Illuminate\Database\Eloquent\Builder;
use Illuminate\Support\Carbon;
use Illuminate\Support\Collection;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schema;
use Illuminate\Support\Str;

/**
 * Part 65 (board 103): a hold is a Box issue whose type “holds the box” (Customer, Consolidator or Office asked).
 * While a hold is on, the box stays in the inventory but is not planned, sorted, loaded or delivered.
 * Every hold, release, extension and pickup is in the Box history.
 */
class Holds
{
    public const WHO = ['customer' => 'Customer', 'consolidator' => 'Consolidator', 'office' => 'Office'];

    /** The section code the Unload screen shows for a box on hold. */
    public const SECTION = 'H';

    protected static ?bool $ready = null;

    public static function ready(): bool
    {
        return static::$ready ??= Schema::hasColumn('invoiceissues', 'hold_status') && Schema::hasColumn('boxissues', 'holds_box');
    }

    public static function forget(): void
    {
        static::$ready = null;
    }

    /** box ids on hold, as a sub-query */
    public static function heldIds(): Builder
    {
        return Invoiceissue::query()->where('hold_status', 'on')->whereNotNull('invoice_id')->select('invoice_id');
    }

    /** Leave out the boxes on hold (planning, sorting, picking). $col is the box id column of the query. */
    public static function exclude(Builder $q, string $col = 'id'): Builder
    {
        $q = static::ready() ? $q->whereNotIn($col, static::heldIds()) : $q;

        // Part 121: boxes waiting for the customer to pick them up go on no trip either
        return \App\Support\Pickups\CustomerPickups::exclude($q, $col);
    }

    /** The hold on a box, or null. */
    public static function of(int|Invoice|null $box): ?Invoiceissue
    {
        $id = $box instanceof Invoice ? $box->id : $box;
        if (! $id || ! static::ready()) {
            return null;
        }

        return Invoiceissue::with('boxissue')->where('invoice_id', $id)->where('hold_status', 'on')->latest('id')->first();
    }

    /** The holds among a list of box ids: box id => hold */
    public static function among(iterable $ids): Collection
    {
        $ids = collect($ids)->filter()->all();
        if (! $ids || ! static::ready()) {
            return collect();
        }

        return Invoiceissue::with('boxissue')->whereIn('invoice_id', $ids)->where('hold_status', 'on')->orderBy('id')->get()->keyBy('invoice_id');
    }

    /** One line for screens: “Hold · customer not home · until Dec 20 · Customer” */
    public static function line(Invoiceissue $h): string
    {
        return trim(($h->boxissue?->issue_type ?? 'On hold').' · '.static::until($h).' · '.(static::WHO[$h->boxissue?->asked_by] ?? 'Office'), ' ·');
    }

    public static function until(Invoiceissue $h): string
    {
        if (! $h->hold_until) {
            return 'until released';
        }
        $d = Carbon::parse($h->hold_until);

        return match (true) {
            $d->isToday() => 'ends today',
            $d->isPast() => $d->diffInDays(today()).' '.Str::plural('day', $d->diffInDays(today())).' past',
            default => 'until '.$d->format('M j'),
        };
    }

    public static function due(Invoiceissue $h): bool
    {
        return $h->hold_until && Carbon::parse($h->hold_until)->lte(today());
    }

    /** The issue types that hold the box. */
    public static function types(): Collection
    {
        return static::ready() ? Boxissue::where('holds_box', true)->orderBy('issue_type')->get() : collect();
    }

    /** The other boxes of the same customer, not delivered. */
    public static function setOf(Invoice $box): Collection
    {
        if (! $box->set_key) {
            return collect([$box]);
        }

        return Invoice::where('set_key', $box->set_key)->where(fn ($q) => $q->where('is_delivered', false)->orWhereNull('is_delivered'))->orderBy('id')->get();
    }

    /**
     * Put a box (and its set) on hold. Needs at least one photo. Returns the holds made.
     *
     * @param  array<int, string>  $photos  public-disk paths
     */
    public static function put(Invoice $box, Boxissue $type, User $by, ?string $until, string $remarks, array $photos, bool $wholeSet = true, bool $tell = false): Collection
    {
        if (! $type->holds_box) {
            throw new \InvalidArgumentException('That issue type does not hold the box.');
        }
        if (! $photos) {
            throw new \InvalidArgumentException('Add at least 1 photo.');
        }
        $date = $until ? Carbon::parse($until)->toDateString() : null;
        $boxes = $wholeSet ? static::setOf($box) : collect([$box]);

        $made = DB::transaction(fn () => $boxes->map(function (Invoice $b) use ($type, $by, $date, $remarks, $photos) {
            if ($old = static::of($b)) {
                return $old; // already on hold
            }
            $i = Invoiceissue::create(['invoice' => $b->invoice, 'invoice_id' => $b->id, 'container_id' => $b->container_id, 'boxissue_id' => $type->id,
                'remarks' => $remarks ?: null, 'attachment_pic' => array_values($photos), 'user_id' => $by->id,
                'hold_status' => 'on', 'hold_until' => $date]);
            BoxEvents::log($b, 'office', 'On hold: '.$type->issue_type, ['user' => $by, 'result' => 'warn',
                'detail' => trim(($date ? 'until '.Carbon::parse($date)->format('M j') : 'until released').' · '.(static::WHO[$type->asked_by] ?? 'Office').' asked'.($remarks ? ' · '.Str::limit($remarks, 80) : '')),
                'meta' => ['photos' => count($photos)], 'ref_type' => 'issue', 'ref_id' => $i->id]);

            return $i;
        }));

        if ($tell && $type->asked_by === 'customer' && class_exists(\App\Support\Sms\SmsSender::class)) {
            rescue(fn () => \App\Support\Sms\SmsSender::send('hold', $box->receiver_mobile_no, Str::title((string) $box->receiver_name),
                'Hi '.Str::title((string) $box->receiver_name).', your box '.$box->invoice.' is on hold as you asked'.($date ? ' until '.Carbon::parse($date)->format('M j') : '').'. We will deliver it after.',
                ['invoice_ids' => $boxes->pluck('id')->all(), 'user_id' => $by->id]), null, false);
        }

        return $made;
    }

    /** May this person release this hold? A consolidator’s hold: Admin only. */
    public static function canRelease(Invoiceissue $h, bool $admin): bool
    {
        return $admin || ($h->boxissue?->asked_by ?? 'office') !== 'consolidator';
    }

    /** Release (back to the next trip) or picked up (out of the inventory, signed at the warehouse). */
    public static function release(Invoiceissue $h, User $by, string $how = 'released'): bool
    {
        if ($h->hold_status !== 'on') {
            return false;
        }
        $h->forceFill(['hold_status' => $how === 'picked' ? 'picked' : 'released', 'released_at' => now(), 'released_by' => $by->id])->save();
        if ($how === 'picked') {
            if (FloorFixes::ready()) {
                FloorFixes::apply((int) $h->invoice_id, 'delivered', $by, ['grp' => 'hold', 'date' => today()->toDateString()]);
            }
            BoxEvents::log($h->invoice_id, 'office', 'Picked up at the warehouse', ['user' => $by, 'code' => $h->invoice, 'result' => 'ok', 'detail' => 'Hold done · out of the inventory']);
        } else {
            BoxEvents::log($h->invoice_id, 'office', 'Hold released', ['user' => $by, 'code' => $h->invoice, 'result' => 'ok', 'detail' => 'Goes on the next trip of its route']);
        }

        return true;
    }

    public static function extend(Invoiceissue $h, User $by, string $until): bool
    {
        if ($h->hold_status !== 'on') {
            return false;
        }
        $d = Carbon::parse($until);
        $h->forceFill(['hold_until' => $d->toDateString()])->save();
        BoxEvents::log($h->invoice_id, 'office', 'Hold extended', ['user' => $by, 'code' => $h->invoice, 'result' => 'info', 'detail' => 'until '.$d->format('M j')]);

        return true;
    }

    /** Holds whose date is today or past. */
    public static function dueQuery(): Builder
    {
        return Invoiceissue::query()->where('hold_status', 'on')->whereNotNull('hold_until')->whereDate('hold_until', '<=', today());
    }

    // ------------------------------------------------------------------ kept through a Database refresh

    /** Save which types hold the box, so a Database refresh (the old system's list) can set them again. */
    public static function rememberTypes(): void
    {
        if (static::ready()) {
            AppSetting::put('issues.hold_types', json_encode(Boxissue::where('holds_box', true)->get(['id', 'issue_type', 'asked_by'])
                ->map(fn ($b) => ['id' => $b->id, 'type' => $b->issue_type, 'asked_by' => $b->asked_by])->values()->all()));
        }
    }

    /** After a Database refresh: the hold types again (made again if the old list does not have them). */
    public static function reapplyTypes(): int
    {
        static::forget();
        if (! static::ready()) {
            return 0;
        }
        $n = 0;
        $saved = AppSetting::get('issues.hold_types');
        foreach ((array) (is_string($saved) ? json_decode($saved, true) : $saved) as $t) {
            $row = Boxissue::find($t['id'] ?? 0);
            if (! $row || $row->issue_type !== ($t['type'] ?? null)) {
                $row = Boxissue::firstOrCreate(['issue_type' => $t['type'] ?? 'On hold']);
            }
            $row->forceFill(['holds_box' => true, 'asked_by' => $t['asked_by'] ?? 'office'])->saveQuietly();
            $n++;
        }

        return $n;
    }
}
DISPATCH_FILE_END_13

# ---------------------------------------------------------------- app/Support/Connectors/Codes.php
mkdir -p 'app/Support/Connectors'
cat > 'app/Support/Connectors/Codes.php' <<'DISPATCH_FILE_END_14'
<?php

namespace App\Support\Connectors;

use App\Models\Logistichub;
use App\Models\Warehouse;
use Illuminate\Support\Facades\Schema;
use Illuminate\Support\Str;

/**
 * The events Dispatch System sends (docs/PROTOCOL.md of the connector). The
 * list is ours; each consolidator maps every one to their own status.
 */
class Codes
{
    /**
     * code => [label, group, place kind, when it is sent]
     * place kind: warehouse | hub | partner | island | null (no place)
     * when: hold (10-minute hold) | trip (when the trip leaves) | now
     */
    public const ALL = [
        'ds.unloaded' => ['Unload container', 'Warehouse', 'warehouse', 'hold'],
        // Part 77 (board 116): loaded for another warehouse or own hub (warehouse trip: 10-minute hold; hub trip: when the truck leaves)
        'ds.transfer_out' => ['Transfer · loaded (to warehouse / hub)', 'Warehouse', 'hub', 'hold'],
        'ds.transfer' => ['Transfer to warehouse / hub', 'Warehouse', 'hub', 'hold'],
        'ds.return_to_warehouse' => ['Return to warehouse', 'Warehouse', 'warehouse', 'hold'],
        'ds.to_port' => ['Sea shipment · to port', 'Sea shipment', 'island', 'hold'],
        'ds.sailing' => ['Sea shipment · sailing', 'Sea shipment', 'island', 'now'],
        'ds.arrived_port' => ['Sea shipment · arrived', 'Sea shipment', 'island', 'now'],
        // Part 110 (board 143): a box of the set stayed when the container was sealed (sent only when ticked)
        'ds.next_shipment' => ['Left behind · waiting for the next shipment', 'Sea shipment', null, 'now'],
        // Part 112 (board 144): the partner hub's own truck took the box at our warehouse (island per box)
        'ds.partner_pickup' => ['Picked up by partner hub', 'Partner hub', 'island', 'now'],
        // Part 77 (board 116): loaded on the truck to a partner hub (sent when the truck leaves)
        'ds.partner_out' => ['Loaded for partner hub', 'Partner hub', 'partner', 'trip'],
        'ds.partner_hub' => ['Arrived at partner hub', 'Partner hub', 'partner', 'hold'],
        'ds.load.1' => ['Load on truck · 1st try', 'Delivery', null, 'trip'],
        'ds.load.2' => ['Load on truck · 2nd try', 'Delivery', null, 'trip'],
        'ds.load.3' => ['Load on truck · 3rd try', 'Delivery', null, 'trip'],
        'ds.back_to_hub.2' => ['Not delivered · back to hub (2nd try next)', 'Delivery', null, 'hold'],
        'ds.back_to_hub.3' => ['Not delivered · back to hub (3rd try next)', 'Delivery', null, 'hold'],
        'ds.waiting_next_try' => ['Waiting at hub for next try', 'Delivery', null, 'hold'],
        'ds.delivered' => ['Delivered', 'Delivery', null, 'hold'],
        'ds.delivered_damaged' => ['Delivered · damaged (signed)', 'Delivery', null, 'hold'],
        'ds.correction' => ['Correction (rarely used: an undo when nothing was sent before)', 'Other', null, 'now'],
        // Part 121: the customer picks up at a warehouse or partner hub (no trip)
        'ds.ready_for_pickup' => ['Ready for customer pickup', 'Customer pickup', null, 'hold'],
        'ds.customer_pickup' => ['Delivered · picked up by the customer', 'Customer pickup', null, 'hold'],
    ];

    /**
     * Dispatch System's standard status names (board 85): written for the customer,
     * the same at every consolidator. "Add our standard statuses" adds the missing ones.
     * Delivered · damaged is plain "Delivered" for the customer.
     */
    public const STANDARD = [
        'ds.unloaded' => 'Arrived at Philippine Warehouse',
        'ds.transfer_out' => 'In transit to provincial hub',
        'ds.transfer' => 'Arrived at provincial hub',
        'ds.return_to_warehouse' => 'Returned to warehouse',
        'ds.to_port' => 'Preparing for inter-island shipment',
        'ds.sailing' => 'Shipped to island (in transit by sea)',
        'ds.arrived_port' => 'Arrived at island port',
        'ds.next_shipment' => 'Waiting for the next shipment',
        'ds.partner_pickup' => 'Picked up by partner hub for shipping',
        'ds.partner_out' => 'In transit to local hub',
        'ds.partner_hub' => 'Arrived at local hub',
        'ds.load.1' => 'Out for delivery',
        'ds.load.2' => 'Out for delivery (2nd attempt)',
        'ds.load.3' => 'Out for delivery (3rd attempt)',
        'ds.back_to_hub.2' => 'Delivery rescheduled',
        'ds.back_to_hub.3' => 'Delivery rescheduled',
        'ds.waiting_next_try' => 'Waiting for next delivery schedule',
        'ds.delivered' => 'Delivered',
        'ds.delivered_damaged' => 'Delivered',
    ];

    public static function label(string $code, ?string $place = null): string
    {
        $l = static::ALL[$code][0] ?? $code;

        return $place ? $l.' · '.$place : $l;
    }

    public static function when(string $code): string
    {
        return static::ALL[$code][3] ?? 'hold';
    }

    /** The mapping key the connector uses: code, or code@place (place in lower case, spaces → _). */
    public static function key(string $code, ?string $place): string
    {
        $slug = $place === null ? '' : Str::slug($place, '_');

        return $slug === '' || $slug === 'any' ? $code : $code.'@'.$slug;
    }

    /** Places for a place kind (the rows of the mapping table). @return list<string> */
    public static function places(?string $kind): array
    {
        static $memo = [], $app = null;
        if ($kind === null) {
            return [];
        }
        if ($app !== spl_object_id(app())) { // a new app (worker restart, test) reads them again
            [$memo, $app] = [[], spl_object_id(app())];
        }

        return $memo[$kind] ??= match ($kind) {
            'warehouse' => Warehouse::query()->orderBy('name')->pluck('name')->filter()->values()->all(),
            'hub' => array_values(array_unique(array_merge(
                Warehouse::query()->orderBy('name')->pluck('name')->filter()->all(),
                Logistichub::query()->where('is_company', false)->orderBy('hub_name')->pluck('hub_name')->filter()->all(),
            ))),
            'partner' => Logistichub::query()->where('is_company', true)->orderBy('hub_name')->pluck('hub_name')->filter()->values()->all(),
            'island' => Schema::hasColumn('logistichubs', 'island')
                ? Logistichub::query()->whereNotNull('island')->distinct()->orderBy('island')->pluck('island')->map(fn ($i) => Str::title((string) $i))->filter()->values()->all()
                : [],
            default => [],
        };
    }

    /**
     * Every row of the mapping table: one "any place" row per code, plus one per place.
     *
     * @return list<array{key: string, code: string, place: ?string, label: string, group: string}>
     */
    public static function rows(): array
    {
        $rows = [];
        foreach (static::ALL as $code => [$label, $group, $kind]) {
            foreach (static::places($kind) as $p) {
                $rows[] = ['key' => static::key($code, $p), 'code' => $code, 'place' => $p, 'label' => $label, 'group' => $group];
            }
            $rows[] = ['key' => $code, 'code' => $code, 'place' => null, 'label' => $label, 'group' => $group];
        }

        return $rows;
    }
}
DISPATCH_FILE_END_14

# ---------------------------------------------------------------- app/Support/Pickups/CustomerPickups.php
mkdir -p 'app/Support/Pickups'
cat > 'app/Support/Pickups/CustomerPickups.php' <<'DISPATCH_FILE_END_15'
<?php

namespace App\Support\Pickups;

use App\Models\Invoice;
use App\Models\Logistichub;
use App\Models\Pickups\CustomerPickup;
use App\Models\Pickups\CustomerPickupRelease;
use App\Models\Tripinvoice;
use App\Models\User;
use App\Models\Warehouse;
use App\Support\Activity\Activity;
use App\Support\Boxes\BoxEvents;
use Illuminate\Database\Eloquent\Builder;
use Illuminate\Support\Collection;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schema;
use Illuminate\Support\Str;

/**
 * Part 121 (boards 151–151d): the customer picks up the boxes at a warehouse or a partner hub. No trip.
 * Mark for pickup (office, warehouse or hub) → the boxes leave trips and planning → released in the
 * Scan app (scan + photo per box, ID, photos, signature) → Delivered, status ds.customer_pickup.
 *
 * A place is ['type' => 'warehouse'|'hub', 'id' => int].
 */
class CustomerPickups
{
    public const RELATIONS = ['Receiver', 'Family', 'Other'];

    public const ID_TYPES = ['Driver’s license', 'Passport', 'UMID', 'SSS', 'PhilSys (National ID)', 'Postal ID', 'Voter’s ID', 'PRC', 'Senior citizen ID', 'Company ID', 'Other'];

    protected static ?array $ready = null;

    public static function ready(): bool
    {
        if (static::$ready === null || static::$ready[0] !== spl_object_id(app())) {
            static::$ready = [spl_object_id(app()), Schema::hasTable('customer_pickups') && Schema::hasTable('customer_pickup_releases')];
        }

        return static::$ready[1];
    }

    // ------------------------------------------------------------------ places

    /** Where this person releases pickups: the partner hub of a hub account, else their warehouse (else their hub). */
    public static function placeOf(?User $u): ?array
    {
        if (! $u) {
            return null;
        }
        $code = $u->panelcategory?->code;
        if ($code === 'co' && $u->logistichub_id) {
            return ['type' => 'hub', 'id' => (int) $u->logistichub_id];
        }
        if ($u->warehouse_id) {
            return ['type' => 'warehouse', 'id' => (int) $u->warehouse_id];
        }

        return $u->logistichub_id ? ['type' => 'hub', 'id' => (int) $u->logistichub_id] : null;
    }

    public static function placeName(?string $type, ?int $id): string
    {
        if (! $type || ! $id) {
            return '—';
        }

        return $type === 'warehouse'
            ? (string) (Warehouse::whereKey($id)->value('name') ?? 'Warehouse #'.$id)
            : (string) (Logistichub::whereKey($id)->value('hub_name') ?? 'Hub #'.$id);
    }

    /** Admin: every place a customer can pick up at. key "warehouse:3" / "hub:7" => name */
    public static function places(): array
    {
        $w = Warehouse::query()->orderBy('name')->get(['id', 'name'])->mapWithKeys(fn ($x) => ['warehouse:'.$x->id => $x->name.' (warehouse)']);
        // Part 121e: partner hubs only. The company's own hubs (e.g. the Cavite hub) are run from a warehouse:
        // a pickup there is a pickup at the warehouse, so the warehouse panel and its Scan app see it.
        $h = Logistichub::query()->where('is_active', true)->where('is_company', true)->orderBy('hub_name')->get(['id', 'hub_name'])->mapWithKeys(fn ($x) => ['hub:'.$x->id => $x->hub_name.' (partner hub)']);

        return $w->merge($h)->all();
    }

    public static function parsePlace(?string $key): ?array
    {
        if (! $key || ! preg_match('/^(warehouse|hub):(\d+)$/', $key, $m)) {
            return null;
        }

        return ['type' => $m[1], 'id' => (int) $m[2]];
    }

    // ------------------------------------------------------------------ left out of trips and planning

    /** box ids waiting for pickup, as a sub-query */
    public static function waitingIds(): Builder
    {
        return CustomerPickup::query()->where('state', 'waiting')->select('invoice_id');
    }

    /** Leave out the boxes waiting for pickup (planning, sorting, picking, assigning). */
    public static function exclude($q, string $col = 'id')
    {
        return static::ready() ? $q->whereNotIn($col, static::waitingIds()) : $q;
    }

    public static function waitingOf(int|Invoice|null $box): ?CustomerPickup
    {
        $id = $box instanceof Invoice ? $box->id : $box;

        return $id && static::ready() ? CustomerPickup::where('invoice_id', $id)->where('state', 'waiting')->latest('id')->first() : null;
    }

    /** One of these boxes (all of them waiting) → its pickup; a mix → null (a scan of the wrong one decides). */
    public static function waitingAmong(Collection $boxes): ?CustomerPickup
    {
        if ($boxes->isEmpty() || ! static::ready()) {
            return null;
        }
        $rows = CustomerPickup::whereIn('invoice_id', $boxes->pluck('id'))->where('state', 'waiting')->get();

        return $rows->pluck('invoice_id')->unique()->count() === $boxes->count() ? $rows->first() : null;
    }

    public static function line(CustomerPickup $p): string
    {
        return 'Customer pickup at '.static::placeName($p->place_type, (int) $p->place_id).($p->note ? ' · '.Str::limit($p->note, 60) : '');
    }

    // ------------------------------------------------------------------ boxes of a place

    /** Boxes for this place (not delivered): of the warehouse, or sent to the hub. */
    public static function scope(Builder $q, ?array $place): Builder
    {
        if (! $place) {
            return $q;
        }

        return $place['type'] === 'warehouse'
            ? $q->where('invoices.warehouse_id', $place['id'])
            : $q->whereIn('invoices.id', Tripinvoice::query()->where('logistichub_id', $place['id'])->select('invoice_id'));
    }

    /** here (can be released now) | coming (not here yet) | trip (on a trip) | delivered */
    public static function stateOf(Invoice $box, array $place): string
    {
        if ($box->is_delivered) {
            return 'delivered';
        }
        if ($place['type'] === 'hub') {
            $t = Tripinvoice::where('invoice_id', $box->id)->where('logistichub_id', $place['id'])->latest('id')->first();
            if (! $t) {
                return 'coming';
            }
            if ($t->is_delivered) {
                return 'delivered';
            }

            return $t->hub_assigned ? 'trip' : ($t->is_loaded ? 'here' : 'coming');
        }
        if ((int) $box->warehouse_id !== (int) $place['id']) {
            return 'coming';
        }
        if ($box->is_assigned) {
            return 'trip';
        }

        return $box->is_verified ? 'here' : 'coming';
    }

    public const STATE_TEXT = ['here' => 'here', 'coming' => 'not here yet', 'trip' => 'on a trip', 'delivered' => 'delivered'];

    /** The customer of a box: every box of the same set (or the box alone), not delivered, of this place. */
    public static function setOf(Invoice $box, ?array $place): Collection
    {
        $q = Invoice::query()->with('whSection:id,code')->where(fn ($q) => $q->where('is_delivered', false)->orWhereNull('is_delivered'));
        $q = $box->set_key ? $q->where('set_key', $box->set_key) : $q->whereKey($box->id);

        return static::scope($q, $place)->orderBy('invoice')->get();
    }

    /**
     * Find customers: invoice / box number, receiver name, receiver phone (any form, or its last digits), sender name.
     *
     * @return list<array{key: string, name: string, city: string, phone4: string, boxes: Collection}>
     */
    public static function search(string $text, ?array $place, int $limit = 20): array
    {
        $text = trim($text);
        if (mb_strlen($text) < 3) {
            return [];
        }
        $digits = preg_replace('/\D+/', '', $text);
        $q = Invoice::query()->where(fn ($q) => $q->where('is_delivered', false)->orWhereNull('is_delivered'))
            ->where(function ($q) use ($text, $digits) {
                $q->where('invoice', $text)->orWhere('invoice', 'like', $text.'%')
                    ->orWhere('receiver_name', 'like', '%'.$text.'%')
                    ->orWhere('sender_name', 'like', '%'.$text.'%');
                if (strlen($digits) >= 4) {
                    $q->orWhere('receiver_mobile_no', 'like', '%'.substr($digits, -min(strlen($digits), 10)).'%');
                }
            });
        $hits = static::scope($q, $place)->orderByDesc('id')->limit(200)->get();

        return $hits->groupBy(fn ($b) => $b->set_key ?: 'box:'.$b->id)->take($limit)
            ->map(fn ($g, $key) => static::customer($g->first(), $place) + ['key' => (string) $key])->values()->all();
    }

    /** One customer card: name, city, last 4 of the phone, and the boxes with where each is. */
    public static function customer(Invoice $box, ?array $place): array
    {
        $boxes = static::setOf($box, $place);
        $waiting = static::ready() ? CustomerPickup::whereIn('invoice_id', $boxes->pluck('id'))->where('state', 'waiting')->get()->keyBy('invoice_id') : collect();
        $phone = preg_replace('/\D+/', '', (string) $box->receiver_mobile_no);

        return [
            'name' => Str::title((string) $box->receiver_name),
            'city' => trim(Str::title((string) $box->receiver_city).', '.Str::title((string) $box->receiver_province), ', '),
            'phone4' => $phone ? substr($phone, -4) : '',
            'boxes' => $boxes->map(fn (Invoice $b) => [
                'id' => $b->id, 'invoice' => (string) $b->invoice, 'type' => Str::title(trim((string) $b->boxtype)),
                'section' => $b->whSection?->code, 'state' => $place ? static::stateOf($b, $place) : 'coming',
                'pickup' => $waiting->get($b->id),
            ]),
        ];
    }

    // ------------------------------------------------------------------ mark / unmark

    /** Mark boxes for pickup at a place. Returns how many were marked (delivered or already waiting: skipped). */
    public static function mark(Collection $boxes, array $place, User $by, ?string $note = null): int
    {
        if (! static::ready()) {
            return 0;
        }
        $name = static::placeName($place['type'], $place['id']);
        $n = 0;
        foreach ($boxes as $b) {
            if ($b->is_delivered || static::waitingOf($b)) {
                continue;
            }
            $p = CustomerPickup::create(['invoice_id' => $b->id, 'invoice' => Str::limit((string) $b->invoice, 40, ''), 'place_type' => $place['type'], 'place_id' => $place['id'],
                'state' => 'waiting', 'note' => filled($note) ? Str::limit(trim($note), 250, '') : null, 'marked_by' => $by->id, 'marked_at' => now()]);
            BoxEvents::log($b, 'office', 'Marked for customer pickup', ['user' => $by, 'result' => 'info',
                'detail' => 'At '.$name.($p->note ? ' · '.Str::limit($p->note, 80) : ''), 'ref_type' => 'pickup', 'ref_id' => $p->id]);
            static::status($b, 'ds.ready_for_pickup', $name, $by, 'pickup-mark:'.$p->id);
            Activity::write(['kind' => 'box', 'action' => 'pickup_mark', 'subject_type' => 'box', 'subject_id' => $b->id,
                'label' => 'Box '.$b->invoice, 'note' => 'Marked for pickup at '.$name, 'hub_id' => $place['type'] === 'hub' ? $place['id'] : null], $by->id);
            $n++;
        }

        return $n;
    }

    /** Unmark: the box goes back to trips (Sort to trips, Assign invoice). */
    public static function unmark(CustomerPickup $p, User $by): bool
    {
        if ($p->state !== 'waiting') {
            return false;
        }
        $p->forceFill(['state' => 'cancelled', 'cancelled_by' => $by->id, 'cancelled_at' => now()])->save();
        BoxEvents::log($p->invoice_id, 'office', 'Pickup cancelled', ['user' => $by, 'code' => $p->invoice, 'result' => 'info', 'detail' => 'Back to trips']);
        Activity::write(['kind' => 'box', 'action' => 'pickup_unmark', 'subject_type' => 'box', 'subject_id' => $p->invoice_id,
            'label' => 'Box '.$p->invoice, 'note' => 'Pickup cancelled · back to trips', 'hub_id' => $p->place_type === 'hub' ? $p->place_id : null], $by->id);

        return true;
    }

    // ------------------------------------------------------------------ release (Scan app)

    /**
     * Hand the boxes to the customer. $boxes: id => condition (good | damaged). Every box must be "here".
     * $proof: picked_by, relationship, id_type, id_last4, id_photo, person_photo, signature (private-disk paths).
     */
    public static function release(array $place, array $boxes, array $proof, User $by): CustomerPickupRelease
    {
        $name = static::placeName($place['type'], $place['id']);
        $items = Invoice::whereIn('id', array_keys($boxes))->get();
        foreach ($items as $b) {
            if (static::stateOf($b, $place) !== 'here') {
                throw new \InvalidArgumentException('Box '.$b->invoice.' is '.static::STATE_TEXT[static::stateOf($b, $place)].'.');
            }
        }
        if ($items->isEmpty()) {
            throw new \InvalidArgumentException('No box to release.');
        }

        $rel = DB::transaction(function () use ($place, $boxes, $proof, $by, $items) {
            $rel = CustomerPickupRelease::create([
                'place_type' => $place['type'], 'place_id' => $place['id'],
                'picked_by' => Str::limit(trim((string) $proof['picked_by']), 120, ''), 'relationship' => (string) $proof['relationship'],
                'id_type' => Str::limit((string) $proof['id_type'], 60, ''), 'id_last4' => substr(preg_replace('/\W+/', '', (string) $proof['id_last4']), -4),
                'id_photo' => $proof['id_photo'] ?? null, 'person_photo' => $proof['person_photo'] ?? null, 'signature' => $proof['signature'] ?? null,
                'boxes' => $items->count(), 'user_id' => $by->id, 'released_at' => now(),
            ]);
            foreach ($items as $b) {
                $p = static::waitingOf($b) ?? CustomerPickup::create(['invoice_id' => $b->id, 'invoice' => Str::limit((string) $b->invoice, 40, ''),
                    'place_type' => $place['type'], 'place_id' => $place['id'], 'state' => 'waiting', 'note' => 'Walk-in', 'marked_by' => $by->id, 'marked_at' => now()]);
                $p->forceFill(['state' => 'released', 'release_id' => $rel->id, 'released_by' => $by->id, 'released_at' => now(),
                    'condition' => ($boxes[$b->id] ?? 'good') === 'damaged' ? 'damaged' : 'good', 'place_type' => $place['type'], 'place_id' => $place['id']])->save();
                if ($place['type'] === 'hub') {
                    Tripinvoice::where('invoice_id', $b->id)->where('logistichub_id', $place['id'])->latest('id')->first()
                        ?->forceFill(['is_delivered' => true, 'delivered_at' => now(), 'delivered_by' => $by->id])->save();
                }
                Invoice::whereKey($b->id)->update(['is_delivered' => true]);
            }

            return $rel;
        });

        foreach ($items as $b) {
            $cond = ($boxes[$b->id] ?? 'good') === 'damaged' ? ' · damaged' : '';
            BoxEvents::log($b, 'deliver', 'Picked up at '.$name, ['user' => $by, 'result' => $cond ? 'warn' : 'ok',
                'detail' => $rel->picked_by.' ('.$rel->relationship.') · ID '.$rel->id_type.' ••••'.$rel->id_last4.' · by '.$by->full_name.$cond,
                'ref_type' => 'pickup_release', 'ref_id' => $rel->id]);
            static::status($b, 'ds.customer_pickup', $name, $by, 'pickup:'.$rel->id.':'.$b->id, 'Picked up by '.$rel->picked_by.' ('.$rel->relationship.')');
            Activity::write(['kind' => 'box', 'action' => 'pickup_release', 'subject_type' => 'box', 'subject_id' => $b->id,
                'label' => 'Box '.$b->invoice, 'note' => 'Picked up at '.$name.' by '.$rel->picked_by.' ('.$rel->relationship.')',
                'hub_id' => $place['type'] === 'hub' ? $place['id'] : null], $by->id);
        }

        return $rel;
    }

    /** The status for the consolidator (waits as "needs mapping" until it is mapped in Codes). */
    protected static function status(Invoice $b, string $code, string $place, User $by, string $source, ?string $note = null): void
    {
        if (! class_exists(\App\Support\Connectors\Recorder::class) || ! \App\Support\Connectors\Recorder::ready()) {
            return;
        }
        rescue(fn () => \App\Support\Connectors\Recorder::record($b, $code, $place, ['user' => $by, 'source' => $source, 'note' => $note]), null, true);
    }

    // ------------------------------------------------------------------ lists for the pages

    /** Waiting, one line per customer (set): name, boxes, here count, since, marked by. */
    public static function waitingList(?array $place, string $find = ''): Collection
    {
        if (! static::ready()) {
            return collect();
        }
        $q = CustomerPickup::query()->with(['box', 'marker:id,first_name,last_name,logistichub_id,warehouse_id'])->where('state', 'waiting');
        if ($place) {
            $q->where('place_type', $place['type'])->where('place_id', $place['id']);
        }
        $rows = $q->orderBy('marked_at')->get()->filter(fn ($p) => $p->box);
        if (trim($find) !== '') {
            $f = mb_strtolower(trim($find));
            $rows = $rows->filter(fn ($p) => str_contains(mb_strtolower((string) $p->box->receiver_name), $f) || str_contains((string) $p->invoice, $f)
                || ($d = preg_replace('/\D+/', '', $f)) !== '' && strlen($d) >= 4 && str_contains(preg_replace('/\D+/', '', (string) $p->box->receiver_mobile_no), $d));
        }

        return $rows->groupBy(fn ($p) => $p->place_type.':'.$p->place_id.'|'.($p->box->set_key ?: 'box:'.$p->invoice_id))->map(function ($g) {
            $first = $g->first();
            $place = ['type' => $first->place_type, 'id' => (int) $first->place_id];
            $here = $g->filter(fn ($p) => static::stateOf($p->box, $place) === 'here')->count();
            $since = $g->min('marked_at');

            return [
                'name' => Str::title((string) $first->box->receiver_name), 'place' => static::placeName($place['type'], $place['id']),
                'boxes' => $g->count(), 'here' => $here, 'since' => $since, 'days' => $since ? (int) $since->copy()->startOfDay()->diffInDays(today()) : 0,
                'by' => $first->marker?->full_name, 'note' => $first->note, 'ids' => $g->pluck('id')->all(),
                'invoices' => $g->pluck('invoice')->all(), 'box_id' => (int) $first->invoice_id,
            ];
        })->sortByDesc('days')->values();
    }

    public static function releasedList(?array $place, string $when = 'today'): Collection
    {
        if (! static::ready()) {
            return collect();
        }
        $q = CustomerPickupRelease::query()->with(['staff:id,first_name,last_name', 'pickups.box:id,invoice,receiver_name,location_code'])->latest('released_at');
        if ($place) {
            $q->where('place_type', $place['type'])->where('place_id', $place['id']);
        }
        $q->when($when === 'today', fn ($q) => $q->whereDate('released_at', today()))
            ->when($when === 'week', fn ($q) => $q->where('released_at', '>=', now()->subDays(7)));

        return $q->limit(200)->get();
    }

    /** What went to the consolidator for a release: sent | waiting | failed (worst of its boxes). */
    public static function sentState(CustomerPickupRelease $r): ?string
    {
        if (! Schema::hasTable('connector_events')) {
            return null;
        }
        $states = DB::table('connector_events')->where('code', 'ds.customer_pickup')->where('source', 'like', 'pickup:'.$r->id.':%')->pluck('state');
        if ($states->isEmpty()) {
            return null;
        }

        return match (true) {
            $states->contains(fn ($s) => in_array($s, ['failed', 'refused', 'not_found'], true)) => 'failed',
            $states->every(fn ($s) => in_array($s, ['saved', 'skipped'], true)) => 'sent',
            default => 'waiting',
        };
    }

    /** For the delivery receipt of a picked-up box: the lines to fill and the stamp. */
    public static function receiptFill(Invoice $box): ?array
    {
        if (! static::ready()) {
            return null;
        }
        $p = CustomerPickup::with('release.staff')->where('invoice_id', $box->id)->where('state', 'released')->latest('id')->first();
        $r = $p?->release;
        if (! $r) {
            return null;
        }
        $place = static::placeName($r->place_type, (int) $r->place_id);
        $others = CustomerPickup::where('state', 'waiting')->whereIn('invoice_id', Invoice::where('set_key', $box->set_key ?: '__none__')->select('id'))->count();
        $all = $r->boxes + $others;

        return [
            'date' => $r->released_at?->format('M j, Y'), 'time' => $r->released_at?->format('g:i A'), 'truck' => '—',
            'name' => $r->picked_by, 'relationship' => $r->relationship, 'id_type' => $r->id_type, 'id_number' => '•••• '.$r->id_last4,
            'sig' => $r->signatureData(), 'damaged' => $p->condition === 'damaged', 'staff' => $r->staff?->full_name,
            'remarks' => 'Picked up at '.$place.' · released by '.($r->staff?->full_name ?? '—').' · '.$r->boxes.' of '.$all.' '.Str::plural('box', $all)
                .($others ? ' · '.$others.' '.Str::plural('box', $others).' still for pickup' : '').($p->condition === 'damaged' ? ' · box damaged' : ''),
            'stamp' => 'PICKED UP AT '.Str::upper($place), 'stamp_at' => $r->released_at?->format('M j, Y · g:i A'),
        ];
    }
}
DISPATCH_FILE_END_15

# ---------------------------------------------------------------- app/Support/Trips/Picking.php
mkdir -p 'app/Support/Trips'
cat > 'app/Support/Trips/Picking.php' <<'DISPATCH_FILE_END_16'
<?php

namespace App\Support\Trips;

use App\Models\Boxes\WhSection;
use App\Models\Deliverylog;
use App\Models\Invoice;
use App\Models\Tripinvoice;
use App\Models\User;
use App\Support\Ai\TripPlanner;
use Illuminate\Support\Collection;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schema;
use Illuminate\Support\Str;

/**
 * Picking (board 49): before Load truck, pickers take each trip's boxes from the sections.
 *
 * - The office gives each trip its pickers (suggested: on shift today, free, the truck's crew first,
 *   about 1 picker for 40 boxes); a picker can Take a trip that has none.
 * - Pickers scan each box: picked, combo n of m, not for this trip, already picked, not found, undo.
 * - Many phones on one trip: everything is saved at once, so every phone sees the same list.
 * - Warehouse (and Admin): the hub's trips. Partner hub: its own trips.
 */
class Picking
{
    public const PER_PICKER = 40;

    public static function ready(): bool
    {
        static $ready = null;

        return $ready ??= Schema::hasTable('trip_pickers') && Schema::hasColumn('tripinvoices', 'picked_at');
    }

    /** A partner hub's own trip: its boxes are on deliveryloghub_id and loaded with is_loaded_hub. */
    public static function hubOwn(Deliverylog $trip): bool
    {
        static $memo = [];
        $k = spl_object_id(app()).':'.$trip->id;

        // Part 121f: decided by where the trip's boxes are, as TripFill does. A trip of our own warehouse whose
        // hub row is flagged is_company was read as a partner hub's trip: no box was found ("Not for … put it back").
        return $memo[$k] ??= match (true) {
            Tripinvoice::where('deliveryloghub_id', $trip->id)->exists() => true,
            Tripinvoice::where('deliverylog_id', $trip->id)->exists() => false,
            default => (bool) \App\Models\Logistichub::whereKey($trip->logistichub_id)->value('is_company'),
        };
    }

    /** The boxes of the trip that still need picking (not loaded yet). */
    public static function rows(Deliverylog $trip)
    {
        $hub = static::hubOwn($trip);

        $t = 'tripinvoices.';
        $loaded = $t.($hub ? 'is_loaded_hub' : 'is_loaded');

        return Tripinvoice::query()->where($t.($hub ? 'deliveryloghub_id' : 'deliverylog_id'), $trip->id)
            ->where(fn ($q) => $q->where($loaded, false)->orWhereNull($loaded))
            ->where(fn ($q) => $q->where($t.'is_delivered', false)->orWhereNull($t.'is_delivered'));
    }

    /** Trips of this hub to pick: open, not taken, with boxes not loaded. */
    public static function trips(?int $hubId): Collection
    {
        if (! static::ready()) {
            return collect();
        }
        $taken = Schema::hasColumn('deliverylogs', 'taken_at');

        return Deliverylog::with('truck:id,plate_no', 'destination:id,hub_name')->where('is_active', true)
            ->when($hubId, fn ($q) => $q->where('logistichub_id', $hubId), fn ($q) => $q->whereIn('logistichub_id', \App\Models\Logistichub::where(fn ($w) => $w->where('is_company', false)->orWhereNull('is_company'))->select('id')))
            ->when($taken, fn ($q) => $q->whereNull('taken_at'))
            ->where(fn ($q) => $q->whereExists(fn ($w) => $w->select(DB::raw(1))->from('tripinvoices')->whereColumn('tripinvoices.deliverylog_id', 'deliverylogs.id')
                ->where(fn ($x) => $x->where('is_loaded', false)->orWhereNull('is_loaded')))
                ->orWhereExists(fn ($w) => $w->select(DB::raw(1))->from('tripinvoices')->whereColumn('tripinvoices.deliveryloghub_id', 'deliverylogs.id')
                    ->where(fn ($x) => $x->where('is_loaded_hub', false)->orWhereNull('is_loaded_hub'))))
            ->orderBy('departure_date')->orderBy('id')->get();
    }

    /** @return array{total: int, picked: int, missing: int} */
    public static function progress(Deliverylog $trip): array
    {
        $r = static::rows($trip)->selectRaw('count(*) as total, sum(case when picked_at is not null then 1 else 0 end) as picked, sum(case when missing_at is not null and picked_at is null then 1 else 0 end) as missing')->first();

        return ['total' => (int) $r->total, 'picked' => (int) $r->picked, 'missing' => (int) $r->missing];
    }

    /** "C 12 · D 4": sections of the boxes not picked yet. */
    public static function sectionsText(Deliverylog $trip): string
    {
        $codes = static::rows($trip)->whereNull('tripinvoices.picked_at')->join('invoices as i', 'i.id', '=', 'tripinvoices.invoice_id')
            ->leftJoin('wh_sections as s', 's.id', '=', 'i.wh_section_id')->selectRaw('coalesce(s.code, ?) as c, count(*) as n', ['No section'])
            ->groupBy('c')->orderBy('c')->toBase()->get()->pluck('n', 'c');

        return $codes->map(fn ($n, $c) => $c.' '.$n)->join(' · ');
    }

    // ---------------------------------------------------------------- pickers

    /** People who can pick here: registered in this warehouse or partner hub. */
    public static function eligible(int $hubId): Collection
    {
        return User::where('logistichub_id', $hubId)->where(fn ($q) => $q->where('is_active', true)->orWhereNull('is_active'))
            ->whereHas('panelcategory', fn ($q) => $q->whereIn('code', ['whse', 'co']))->orderBy('first_name')->get();
    }

    public static function pickers(Deliverylog $trip): Collection
    {
        return User::whereIn('id', DB::table('trip_pickers')->where('deliverylog_id', $trip->id)->pluck('user_id'))->orderBy('first_name')->get();
    }

    public static function isPicker(Deliverylog $trip, User $u): bool
    {
        return DB::table('trip_pickers')->where('deliverylog_id', $trip->id)->where('user_id', $u->id)->exists();
    }

    public static function assign(Deliverylog $trip, array $userIds, ?User $by, string $how = 'office'): void
    {
        $ok = static::eligible((int) $trip->logistichub_id)->pluck('id')->intersect($userIds);
        foreach ($ok as $uid) {
            DB::table('trip_pickers')->updateOrInsert(['deliverylog_id' => $trip->id, 'user_id' => $uid], ['how' => $how, 'by_user_id' => $by?->id, 'created_at' => now(), 'updated_at' => now()]);
        }
        if ($ok->isNotEmpty()) {
            static::log($trip, $by, null, $how === 'took' ? 'took' : 'assigned', ($how === 'took' ? 'took the trip in the Scan app' : 'gave it to '.User::whereIn('id', $ok)->pluck('first_name')->join(' and ')).($how === 'suggested' ? ' (suggested)' : ''));
        }
    }

    public static function unassign(Deliverylog $trip, int $userId): void
    {
        DB::table('trip_pickers')->where('deliverylog_id', $trip->id)->where('user_id', $userId)->delete();
    }

    /** Take a trip with no picker yet (Scan app). */
    public static function take(Deliverylog $trip, User $u): bool
    {
        if (DB::table('trip_pickers')->where('deliverylog_id', $trip->id)->exists() || ! static::eligible((int) $trip->logistichub_id)->contains('id', $u->id)) {
            return false;
        }
        static::assign($trip, [$u->id], $u, 'took');

        return true;
    }

    /** Signed in today (on shift). */
    protected static function onShift(Collection $ids): array
    {
        if (! Schema::hasTable('sessions')) {
            return $ids->all();
        }

        return DB::table('sessions')->whereIn('user_id', $ids)->where('last_activity', '>=', today()->timestamp)->distinct()->pluck('user_id')->map(fn ($i) => (int) $i)->all();
    }

    /**
     * Suggested pickers: on shift today, not picking another trip, the truck's crew first; about 1 for 40 boxes.
     *
     * @return array{ids: list<int>, names: list<string>, why: string}
     */
    public static function suggest(Deliverylog $trip, ?Collection $busy = null): array
    {
        $all = static::eligible((int) $trip->logistichub_id);
        if ($all->isEmpty()) {
            return ['ids' => [], 'names' => [], 'why' => ''];
        }
        $boxes = static::rows($trip)->whereNull('picked_at')->count();
        $need = max(1, min(3, (int) ceil($boxes / self::PER_PICKER)));
        $busy ??= DB::table('trip_pickers')->join('deliverylogs as d', 'd.id', '=', 'trip_pickers.deliverylog_id')->where('d.is_active', true)
            ->where('d.id', '!=', $trip->id)->pluck('trip_pickers.user_id')->map(fn ($i) => (int) $i);
        $shift = static::onShift($all->pluck('id'));
        $crew = collect(Schema::hasTable('trip_crews') ? DB::table('trip_crews')->where('deliverylog_id', $trip->id)->pluck('user_id') : [])
            ->merge($trip->truck_id ? DB::table('truckcrews')->where('truck_id', $trip->truck_id)->pluck('crew') : [])->filter()->map(fn ($i) => (int) $i)->unique()->all();
        $ranked = $all->reject(fn ($u) => $busy->contains($u->id))
            ->sortBy(fn ($u) => [in_array($u->id, $crew, true) ? 0 : 1, in_array($u->id, $shift, true) ? 0 : 1, $u->first_name])->values();
        $pick = $ranked->take($need);
        $why = collect([
            $pick->every(fn ($u) => in_array($u->id, $shift, true)) ? 'on shift' : null,
            'free',
            $pick->contains(fn ($u) => in_array($u->id, $crew, true)) ? 'crew of '.($trip->truck?->plate_no ?? 'the truck') : null,
            $boxes.' '.Str::plural('box', $boxes).': '.$need.' '.Str::plural('picker', $need),
        ])->filter()->join(' · ');

        return ['ids' => $pick->pluck('id')->all(), 'names' => $pick->pluck('first_name')->all(), 'why' => $why];
    }

    // ---------------------------------------------------------------- the list on the phone

    /** Section and spot of each box, grouped: spot C1, C2…, then the section with no spot, in section order. */
    public static function groups(Deliverylog $trip): array
    {
        $rows = static::rows($trip)->with('invdata:id,invoice,receiver_name,receiver_mobile_no,receiver_city,receiver_province,receiver_address,receiver_barangay,set_key,wh_section_id,wh_spot_id')->get();
        $secs = WhSection::query()->whereIn('id', $rows->pluck('invdata.wh_section_id')->filter()->unique())->get()->keyBy('id');
        $spots = Schema::hasTable('wh_spots') ? \App\Models\Boxes\WhSpot::whereIn('id', $rows->pluck('invdata.wh_spot_id')->filter()->unique())->get()->keyBy('id') : collect();
        $names = User::whereIn('id', $rows->pluck('picked_by')->merge($rows->pluck('missing_by'))->filter()->unique())->pluck('first_name', 'id');
        $combo = static::combos($rows);
        $groups = [];
        foreach ($rows as $r) {
            $inv = $r->invdata;
            $sec = $secs[$inv?->wh_section_id] ?? null;
            $spot = $spots[$inv?->wh_spot_id] ?? null;
            $city = Str::title(Str::lower((string) $inv?->receiver_city)) ?: 'No city';
            $key = $sec ? str_pad((string) $sec->sort, 5, '0', STR_PAD_LEFT).'|'.$sec->code.'|'.($spot ? '0'.str_pad((string) $spot->sort, 4, '0', STR_PAD_LEFT) : '9') : '99999|~|'.$city;
            $groups[$key] ??= ['name' => $spot ? 'Spot '.$spot->code.' · section '.$sec->code : ($sec ? 'Section '.$sec->code.' · '.($sec->name ?: $sec->goesTo()).($spots->isNotEmpty() && $sec->use_spots ? ' · no spot' : '') : 'No section · '.$city),
                'color' => $sec?->color ?? '#6b7b88', 'boxes' => []];
            $groups[$key]['boxes'][] = ['id' => $r->id, 'code' => $r->invoice, 'name' => $inv?->receiver_name, 'combo' => ($combo[$r->id] ?? 0) > 1,
                'picked' => (bool) $r->picked_at, 'by' => $names[$r->picked_by] ?? null, 'byId' => $r->picked_by,
                'missing' => ! $r->picked_at && $r->missing_at, 'missBy' => $names[$r->missing_by] ?? null];
        }
        ksort($groups);

        return array_values(array_map(function ($g) {
            $done = collect($g['boxes'])->where('picked', true)->count();

            return $g + ['done' => $done, 'total' => count($g['boxes'])];
        }, $groups));
    }

    /** Combo size of each row (one receiver, or one set). */
    protected static function combos(Collection $rows): array
    {
        $key = fn ($r) => $r->invdata ? ($r->invdata->set_key ?: TripPlanner::receiverKey($r->invdata)) : 'x'.$r->id;
        $sizes = $rows->groupBy($key)->map->count();

        return $rows->mapWithKeys(fn ($r) => [$r->id => $sizes[$key($r)] ?? 1])->all();
    }

    // ---------------------------------------------------------------- scanning

    /**
     * A picker scanned a box.
     *
     * @return array{status: string, title: string, why: string, invoice: ?Invoice, undo: ?int, tone: string}
     */
    /** @param  int|null  $pin  the box (invoice id) picked in Which one? (board 58) */
    public static function scan(Deliverylog $trip, User $u, string $code, ?int $pin = null): array
    {
        $code = trim($code);
        // board 58: two boxes with this number on the trip not picked yet → ask Which one?
        $all = static::rows($trip)->with('invdata')->where('invoice', $code)->get()->sortBy(fn ($r) => [$r->picked_at ? 1 : 0, $r->id])->values();
        $open = $all->whereNull('picked_at');
        if (! $pin && $open->count() > 1) {
            return ['status' => 'which', 'tone' => 'warn', 'invoice' => null, 'undo' => null, 'boxes' => $open->pluck('invdata')->filter()->values(),
                'title' => $open->count().' boxes have number '.$code, 'why' => 'Which one? Look at the receiver on the sticker.'];
        }
        $row = ($pin ? $all->first(fn ($r) => (int) $r->invoice_id === $pin) : null) ?? $all->first();
        $same = $all->count();
        if (! $row) {
            // Part 121f: on this trip already, loaded on the truck: not "Not for this trip"
            $hub = static::hubOwn($trip);
            $loadedHere = Tripinvoice::with('invdata')->where($hub ? 'deliveryloghub_id' : 'deliverylog_id', $trip->id)->where('invoice', $code)
                ->where($hub ? 'is_loaded_hub' : 'is_loaded', true)->first();
            if ($loadedHere) {
                return ['status' => 'warning', 'tone' => 'warn', 'invoice' => $loadedHere->invdata, 'undo' => null,
                    'title' => 'Already loaded on '.$trip->trip_number, 'why' => 'This box is on the truck already. Nothing to pick.'];
            }
            $any = Tripinvoice::with('invdata')->where('invoice', $code)->where(fn ($q) => $q->where('is_delivered', false)->orWhereNull('is_delivered'))->latest('id')->first();
            $other = $any ? Deliverylog::whereKey($any->deliveryloghub_id ?: $any->deliverylog_id)->value('trip_number') : null;
            $inv = $any?->invdata ?? \App\Support\Boxes\SameNumber::best($code);
            $sec = $inv?->whSection;
            static::log($trip, $u, $code, 'wrong', $other ? 'is for '.$other : 'not on this trip');

            return ['status' => 'danger', 'tone' => 'bad', 'title' => '✕ Not for '.$trip->trip_number.' · put it back', 'invoice' => $inv, 'undo' => null,
                'why' => ($other ? 'It is for '.$other.'. ' : 'It is not on this trip. ').($sec ? 'Put it back in section '.$sec->code.'.' : 'Put it back where it was.').' Nothing changed.'];
        }
        if ($row->picked_at && $same > 1) {
            return ['status' => 'warning', 'tone' => 'warn', 'invoice' => $row->invdata, 'undo' => null,
                'title' => "Already picked: all {$same} with this number", 'why' => "This trip has {$same} boxes with number {$code} and all are picked. Leave this one."];
        }
        if ($row->picked_at) {
            $who = (int) $row->picked_by === $u->id ? null : User::whereKey($row->picked_by)->value('first_name');

            return ['status' => 'warning', 'tone' => 'warn', 'invoice' => $row->invdata, 'undo' => null,
                'title' => $who ? 'Already picked by '.$who : 'You already picked this', 'why' => $who ? $who.' has it. Leave this one.' : 'Scanned twice: counted once.'];
        }
        $row->forceFill(['picked_at' => now(), 'picked_by' => $u->id, 'missing_at' => null, 'missing_by' => null])->save();
        static::log($trip, $u, $code, 'picked');

        // combo: the rest of one receiver or one set, and where they are
        $inv = $row->invdata;
        $sib = $inv ? static::rows($trip)->with('invdata.whSection', 'invdata.whSpot')->whereKeyNot($row->id)->get()
            ->filter(fn ($r) => $r->invdata && (($inv->set_key && $r->invdata->set_key === $inv->set_key) || TripPlanner::receiverKey($r->invdata) === TripPlanner::receiverKey($inv))) : collect();
        $left = $sib->whereNull('picked_at');
        $p = static::progress($trip);
        $all = $p['picked'] >= $p['total'];
        if ($left->isNotEmpty()) {
            $size = $sib->count() + 1;

            return ['status' => 'success', 'tone' => 'warn', 'invoice' => $inv, 'undo' => $row->id,
                'title' => 'Picked · combo '.($size - $left->count()).' of '.$size,
                'why' => ($inv->receiver_name ?: 'Same receiver').': '.$left->count().' more · '.$left->map(fn ($r) => $r->invoice.' in '.($r->invdata?->whSpot?->code ?? ($r->invdata?->whSection ? 'section '.$r->invdata->whSection->code : 'no section')))->join(', ')];
        }

        if ($same > 1) {
            $done = static::rows($trip)->where('invoice', $code)->whereNotNull('picked_at')->count();

            return ['status' => 'success', 'tone' => $done < $same ? 'warn' : 'ok', 'invoice' => $inv, 'undo' => $row->id,
                'title' => "Picked · {$done} of {$same}".($inv?->receiver_name ? ' · '.\Illuminate\Support\Str::title(\Illuminate\Support\Str::lower($inv->receiver_name)) : ''),
                'why' => $done < $same ? "Another box has number {$code} on this trip: pick it too." : "All {$same} boxes with number {$code} are picked."];
        }

        return ['status' => 'success', 'tone' => 'ok', 'invoice' => $inv, 'undo' => $row->id,
            'title' => $sib->isNotEmpty() ? 'Picked · combo complete ('.($sib->count() + 1).')' : 'Picked ✓',
            'why' => $all ? 'All '.$p['total'].' boxes picked · go to Load truck.' : $p['picked'].' of '.$p['total'].' picked'];
    }

    /** Picked by mistake: back on the list. */
    public static function undo(Deliverylog $trip, int $rowId, User $u): bool
    {
        $row = static::rows($trip)->whereKey($rowId)->whereNotNull('picked_at')->first();
        if (! $row) {
            return false;
        }
        $row->forceFill(['picked_at' => null, 'picked_by' => null])->save();
        static::log($trip, $u, $row->invoice, 'undone', 'picked by mistake');

        return true;
    }

    /** Not in its section: the office sees it; the others keep picking. */
    public static function notFound(Deliverylog $trip, int $rowId, User $u): bool
    {
        $row = static::rows($trip)->with('invdata.whSection')->whereKey($rowId)->whereNull('picked_at')->first();
        if (! $row) {
            return false;
        }
        $row->forceFill(['missing_at' => now(), 'missing_by' => $u->id])->save();
        static::log($trip, $u, $row->invoice, 'not_found', 'not in '.($row->invdata?->whSection ? 'section '.$row->invdata->whSection->code : 'its place'));

        return true;
    }

    public static function log(Deliverylog $trip, ?User $u, ?string $invoice, string $what, ?string $note = null): void
    {
        DB::table('pick_logs')->insert(['deliverylog_id' => $trip->id, 'user_id' => $u?->id, 'invoice' => $invoice, 'what' => $what, 'note' => $note ? Str::limit($note, 250) : null, 'created_at' => now()]);
    }

    /** The latest lines for these trips: "8:12 AM · Ben · 80501 picked". */
    public static function recent(Collection $tripIds, int $n = 8): Collection
    {
        $rows = DB::table('pick_logs')->whereIn('deliverylog_id', $tripIds)->orderByDesc('id')->limit($n)->get();
        $names = User::whereIn('id', $rows->pluck('user_id')->filter()->unique())->pluck('first_name', 'id');
        $trips = Deliverylog::whereIn('id', $rows->pluck('deliverylog_id')->unique())->pluck('trip_number', 'id');

        return $rows->map(fn ($r) => ['t' => \Illuminate\Support\Carbon::parse($r->created_at)->format('g:i A'),
            'm' => ($trips[$r->deliverylog_id] ?? '').' · '.($names[$r->user_id] ?? 'Office').' · '.match ($r->what) {
                'picked' => $r->invoice.' picked', 'undone' => $r->invoice.' undone ('.$r->note.')', 'not_found' => $r->invoice.' not found, '.$r->note,
                'wrong' => $r->invoice.' scanned: '.$r->note, default => $r->note,
            }]);
    }
}
DISPATCH_FILE_END_16

# ---------------------------------------------------------------- app/Support/Warehouses/Sorter.php
mkdir -p 'app/Support/Warehouses'
cat > 'app/Support/Warehouses/Sorter.php' <<'DISPATCH_FILE_END_17'
<?php

namespace App\Support\Warehouses;

use App\Models\Deliverylog;
use App\Models\Invoice;
use App\Models\Tripinvoice;
use App\Models\User;
use App\Models\Whdeliverylog;
use App\Models\Whtripinvoice;
use App\Support\Hubs\HubAreas;
use App\Models\Warehouses\SortScan;
use App\Services\TripAssignment;
use App\Support\BoxSizes;
use App\Support\Trips\CityTrips;
use App\Support\TruckSpace;
use Illuminate\Support\Collection;
use Illuminate\Support\Facades\Cache;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schema;
use Illuminate\Support\Str;

/**
 * Scan app › Sort to trips (Part 57, board 99). The picker opens today's route trips at once, takes any box off
 * the top of the pile and scans it: the box goes on the trip of its route (➜ MM-Central), or it is
 * NOT ALLOWED (another route, no route, another trip…) and goes back. Routes and rules decide; never the AI.
 */
class Sorter
{
    public const BAD = ['wrong_route', 'no_route', 'other_trip', 'delivered', 'unknown', 'not_here', 'not_unloaded', 'locked', 'hold', 'wrong_kind'];

    /** Part 68: what the picker fills. Direct = Cavite's own route trips; Hub = trips to a hub or partner hub; Warehouse = trips to another warehouse. */
    public const KINDS = ['direct' => 'Direct', 'hub' => 'Hub', 'wh' => 'Warehouse'];

    public const WH_COLOR = '#0f9fb5';

    protected static ?bool $kindCol = null;

    public static function kind(?string $k): string
    {
        return isset(static::KINDS[$k]) ? $k : 'direct';
    }

    public static function ready(): bool
    {
        return Schema::hasTable('sort_scans') && Routes::ready() && Routes::tripColumn();
    }

    /** May this person sort? A warehouse person whose warehouse has routes. */
    public static function allowed(?User $u): bool
    {
        if (! $u || ! static::ready() || ! $u->warehouse_id || ! $u->logistichub_id) {
            return false;
        }

        // Part 68: also without routes, when a trip to a hub or to another warehouse is open
        return Routes::has((int) $u->warehouse_id) || static::openTrips($u, 'hub')->isNotEmpty() || static::openTrips($u, 'wh')->isNotEmpty();
    }

    /** Open route trips of the person's warehouse: direct, with a route, not locked, not on the road. */
    public static function openTrips(User $u, string $kind = 'direct'): Collection
    {
        $kind = static::kind($kind);
        if ($kind === 'hub') {
            // trips of this hub that another hub (own or partner) delivers
            return Deliverylog::with('truck')->where('logistichub_id', $u->logistichub_id)->whereNotNull('assigned_to')->whereColumn('assigned_to', '!=', 'logistichub_id')
                ->where('is_active', true)->where(fn ($q) => $q->where('is_lock', false)->orWhereNull('is_lock'))
                ->when(Schema::hasColumn('deliverylogs', 'taken_at'), fn ($q) => $q->whereNull('taken_at'))
                ->orderBy('departure_date')->orderBy('id')->get();
        }
        if ($kind === 'wh') {
            return Whdeliverylog::with('truck', 'warehouse:id,name')->where('user_whid', $u->warehouse_id)->where('is_active', true)
                ->where(fn ($q) => $q->where('is_lock', false)->orWhereNull('is_lock'))->orderBy('departure_date')->orderBy('id')->get();
        }
        // Part 58d: only trips whose route belongs to the user's own warehouse, so two warehouses on one hub never mix
        $routeIds = \App\Models\Warehouses\WarehouseRoute::where('warehouse_id', (int) $u->warehouse_id)->pluck('id');

        return Deliverylog::with('truck')->where('logistichub_id', $u->logistichub_id)->whereColumn('assigned_to', 'logistichub_id')
            ->whereIn('route_id', $routeIds)->where('is_active', true)->where(fn ($q) => $q->where('is_lock', false)->orWhereNull('is_lock'))
            ->when(Schema::hasColumn('deliverylogs', 'taken_at'), fn ($q) => $q->whereNull('taken_at'))
            ->orderBy('departure_date')->orderBy('id')->get();
    }

    /** All open trips of every kind (the number on the Scan app card). */
    public static function openCount(User $u): int
    {
        return collect(array_keys(static::KINDS))->sum(fn ($k) => static::openTrips($u, $k)->count());
    }

    /** What the picker sees of a trip. */
    public static function info(Deliverylog|Whdeliverylog $t): array
    {
        if ($t instanceof Whdeliverylog) {
            return ['id' => (int) $t->id, 'number' => (string) $t->trip_number, 'route' => null, 'name' => 'To '.($t->warehouse?->name ?? 'warehouse'), 'color' => static::WH_COLOR,
                'plate' => $t->truck?->plate_no, 'cap' => static::cap($t), 'space' => static::spaceOn($t), 'kind' => 'wh', 'to' => (int) $t->warehouse_id,
                'boxes' => Whtripinvoice::where('whdeliverylog_id', $t->id)->where('is_unloaded', false)->count(), 'date' => $t->departure_date ? \Illuminate\Support\Carbon::parse($t->departure_date)->format('D, M j') : null];
        }
        if ($t->assigned_to && (int) $t->assigned_to !== (int) $t->logistichub_id) {
            $hub = (int) $t->assigned_to;

            return ['id' => (int) $t->id, 'number' => (string) $t->trip_number, 'route' => null, 'name' => HubAreas::name($hub), 'color' => HubAreas::color($hub),
                'plate' => $t->truck?->plate_no, 'cap' => static::cap($t), 'space' => static::spaceOn($t), 'kind' => 'hub', 'to' => $hub,
                'boxes' => Tripinvoice::where('deliverylog_id', $t->id)->count(), 'date' => $t->departure_date?->format('D, M j')];
        }
        $r = Routes::ofTrip($t);
        $space = static::spaceOn($t);

        return ['id' => (int) $t->id, 'number' => (string) $t->trip_number, 'route' => $r?->id, 'name' => $r?->name ?? 'Route', 'color' => $r?->color ?? '#64748b',
            'plate' => $t->truck?->plate_no, 'cap' => static::cap($t), 'space' => $space, 'kind' => 'direct', 'to' => $r?->id, 'boxes' => Tripinvoice::where('deliverylog_id', $t->id)->count(),
            'date' => $t->departure_date?->format('D, M j')];
    }

    public static function cap(Deliverylog|Whdeliverylog $t): int
    {
        return $t->truck ? TruckSpace::usable($t->truck, CityTrips::DEFAULT_CAPACITY) : CityTrips::DEFAULT_CAPACITY;
    }

    /** Space taken on a trip (box sizes when they are on, else 1 a box). */
    public static function spaceOn(Deliverylog|Whdeliverylog $t): float
    {
        if ($t instanceof Whdeliverylog) {
            return (float) DB::table('whtripinvoices')->join('invoices', 'invoices.id', '=', 'whtripinvoices.invoice_id')->where('whtripinvoices.whdeliverylog_id', $t->id)
                ->where('whtripinvoices.is_unloaded', false)->pluck('invoices.boxtype')->sum(fn ($b) => BoxSizes::spaceOf($b));
        }
        return (float) DB::table('tripinvoices')->join('invoices', 'invoices.id', '=', 'tripinvoices.invoice_id')->where('tripinvoices.deliverylog_id', $t->id)
            ->pluck('invoices.boxtype')->sum(fn ($b) => BoxSizes::spaceOf($b));
    }

    /** The trips this person is filling now (kept for the day). */
    public static function selection(User $u, string $kind = 'direct'): array
    {
        return array_values(array_map('intval', (array) Cache::get(static::selKey($u, $kind), [])));
    }

    public static function select(User $u, array $ids, string $kind = 'direct'): array
    {
        $ok = static::openTrips($u, $kind)->pluck('id')->map(fn ($i) => (int) $i)->all();
        $ids = array_values(array_unique(array_filter(array_map('intval', $ids), fn ($i) => in_array($i, $ok, true))));
        Cache::put(static::selKey($u, $kind), $ids, now()->endOfDay());

        return $ids;
    }

    /** Direct keeps its old key, so a picker sorting during the update keeps the trips. */
    protected static function selKey(User $u, string $kind): string
    {
        $kind = static::kind($kind);

        return 'sort.open.'.$u->id.($kind === 'direct' ? '' : '.'.$kind);
    }

    /** The kind the picker used last today (Direct when none). */
    public static function lastKind(User $u): string
    {
        return static::kind(Cache::get('sort.kind.'.$u->id));
    }

    public static function rememberKind(User $u, string $kind): void
    {
        Cache::put('sort.kind.'.$u->id, static::kind($kind), now()->endOfDay());
    }

    /** @deprecated Part 58c: no docks any more. Kept so old callers still work. */
    public static function dock(array $ids, int $tripId): int
    {
        $at = array_search($tripId, $ids, true);

        return $at === false ? 0 : $at + 1;
    }

    /**
     * Scan one box.
     *
     * @return array{kind: string, code: string, big: string, sub: string, combo: ?string, btn: string, dock: ?int, color: ?string, trip: ?int}
     */
    public static function scan(User $u, array $ids, string $code, string $kind = 'direct'): array
    {
        // Part 60: this scan writes its own Box history event; the model hooks stay quiet meanwhile
        \App\Support\Boxes\BoxEvents::$quiet = true;
        try {
            return static::scanBox($u, $ids, $code, static::kind($kind));
        } finally {
            \App\Support\Boxes\BoxEvents::$quiet = false;
        }
    }

    protected static function scanBox(User $u, array $ids, string $code, string $kind = 'direct'): array
    {
        $code = Str::upper(trim($code));
        $out = fn (string $kind, string $big, string $sub, array $more = []) => static::record($u, $code, $kind, $more + ['big' => $big, 'sub' => $sub]) + ['kind' => $kind, 'code' => $code, 'big' => $big, 'sub' => $sub,
            'combo' => $more['combo'] ?? null, 'btn' => $more['btn'] ?? 'OK, scan next', 'dock' => $more['dock'] ?? null, 'color' => $more['color'] ?? null, 'trip' => $more['trip'] ?? null, 'set' => $more['set'] ?? null, 'rname' => $more['rname'] ?? null,
            'invoice' => $more['invoice'] ?? null, 'wh' => $more['wh'] ?? null, // Part 105: the box, for its photo
            'over' => $more['over'] ?? null]; // Part 113: over the truck space (a warning, not a stop)
        if ($code === '') {
            return $out('unknown', 'Box not found', 'Scan the box sticker or type its number.', ['btn' => 'OK']);
        }
        $boxes = Invoice::with('whSection')->where('invoice', $code)->latest('id')->get();
        $box = $boxes->first(fn ($b) => ! $b->is_delivered && (int) $b->warehouse_id === (int) $u->warehouse_id) ?? $boxes->first(fn ($b) => ! $b->is_delivered) ?? $boxes->first();
        if (! $box) {
            return $out('unknown', 'Box not found', 'No box '.$code.'. Check the number on the sticker, or type it.', ['btn' => 'OK']);
        }
        $where = trim(Str::title((string) $box->receiver_city).', '.Str::title((string) $box->receiver_province), ', ');
        $tag = $box->invoice.' · '.Str::limit((string) $box->receiver_name, 22).' · '.$where;
        $more = ['invoice' => $box->id, 'province' => $box->receiver_province, 'city' => $box->receiver_city, 'kind' => $kind];
        $back = $box->whSection ? 'Section '.$box->whSection->code.' · '.$box->whSection->name : 'its place in the warehouse';
        if ($box->is_delivered) {
            return $out('delivered', 'Delivered already', $tag.'. Give it to the office.', $more + ['btn' => 'OK, I\'ll give it to the office']);
        }
        // Part 121: the customer picks it up here: it goes on no trip
        if ($pk = \App\Support\Pickups\CustomerPickups::waitingOf($box)) {
            return $out('hold', 'FOR CUSTOMER PICKUP', $tag.'. '.\App\Support\Pickups\CustomerPickups::line($pk).'. Keep it here, the customer is coming.', $more + ['btn' => 'OK, I\'ll keep it aside']);
        }
        // Part 65: a box on hold goes on no trip
        if ($hold = \App\Support\Boxes\Holds::of($box)) {
            return $out('hold', 'ON HOLD', $tag.'. '.\App\Support\Boxes\Holds::line($hold).'. Put it in section H.', $more + ['btn' => 'OK, I\'ll put it aside']);
        }
        $on = Tripinvoice::with('deliverylog')->where('invoice_id', $box->id)->whereHas('deliverylog')->latest('id')->first();
        // Part 68: a box already on a warehouse trip (not unloaded yet)
        $onWh = Whtripinvoice::with('whdeliverylog')->where('invoice_id', $box->id)->whereHas('whdeliverylog')->where('is_unloaded', false)->latest('id')->first();
        if ($kind === 'wh' && $onWh && in_array((int) $onWh->whdeliverylog_id, $ids, true)) {
            return $out('dup', '↺ Already scanned', 'It is on '.static::info($onWh->whdeliverylog)['name'].' already. Nothing changed.', $more + ['wh' => (int) $onWh->whdeliverylog_id]);
        }
        if ($onWh) {
            return $out('other_trip', 'On another trip', $tag.' is on warehouse trip '.$onWh->whdeliverylog?->trip_number.'. Put it back: '.$back.'.', $more + ['btn' => 'OK, I\'ll put it back']);
        }
        if ($kind !== 'wh' && $on && in_array((int) $on->deliverylog_id, $ids, true)) {
            $info = static::info($on->deliverylog);

            return $out('dup', '↺ Already scanned', 'It is on '.$info['name'].' already. Nothing changed.', $more + ['trip' => (int) $on->deliverylog_id]);
        }
        if ($on) {
            return $out('other_trip', 'On another trip', $tag.' is on trip '.$on->deliverylog?->trip_number.'. Put it back: '.$back.'.', $more + ['btn' => 'OK, I\'ll put it back']);
        }
        if ((int) $box->warehouse_id !== (int) $u->warehouse_id) {
            return $out('not_here', 'Not in this warehouse', $tag.' belongs to another warehouse. Give it to the office.', $more + ['btn' => 'OK, I\'ll give it to the office']);
        }
        if (! $box->is_verified) {
            return $out('not_unloaded', 'Not unloaded yet', $tag.' was not scanned at Unload container. Unload it first.', $more + ['btn' => 'OK']);
        }
        if ($kind !== 'direct') {
            return static::scanTo($u, $ids, $box, $kind, $out, $more, $tag, $where, $back);
        }
        $rid = Routes::routeIdFor((int) $u->warehouse_id, $box->receiver_province, $box->receiver_city);
        if (! $rid && ($other = static::goesBy($u, $box, 'direct'))) {
            return $out('wrong_kind', 'Not Direct · goes by '.$other, $tag.' goes by '.$other.'. Put it back: '.$back.'. Sort it when '.Str::before($other, ' ·').' is chosen.', $more + ['btn' => 'OK, I\'ll put it back']);
        }
        if (! $rid) {
            return $out('no_route', 'No route for '.(Str::title((string) $box->receiver_city) ?: 'this city'), $tag.' is on no route. Put it aside; the office is told.', $more + ['btn' => 'OK, I\'ll put it aside']);
        }
        $trips = Deliverylog::with('truck')->whereIn('id', $ids)->get()->sortBy(fn ($t) => array_search((int) $t->id, $ids, true))->values();
        $mine = $trips->where('route_id', $rid);
        $route = Routes::find((int) $u->warehouse_id, $rid);
        if ($mine->isEmpty()) {
            $open = $trips->map(fn ($t) => Routes::ofTrip($t)?->name)->filter()->unique()->join(', ') ?: 'none';

            return $out('wrong_route', 'Not for these trips', $where.' is on route '.($route?->name ?? '?').'. The open trips are '.$open.'. Put it back: '.$back.'.', $more + ['route' => $rid, 'btn' => 'OK, I\'ll put it back']);
        }
        $size = BoxSizes::spaceOf($box->boxtype);
        // Part 113 (board 145): no stop when the trucks are full: the box goes on the trip with the most room, with a warning
        [$trip, $over] = static::pickTrip($mine, $size);
        if ($trip->is_lock) {
            return $out('locked', 'Trip locked', 'Trip '.$trip->trip_number.' is locked. Ask the office.', $more + ['btn' => 'OK']);
        }
        app(TripAssignment::class)->addToDeliveryTrip($trip, [$box]);
        $over && static::tellOver($trip, $u, $route?->name ?? $trip->trip_number);

        return $out('ok', '➜ '.($route?->name ?? $trip->trip_number), $tag.'. On trip '.$trip->trip_number.($trip->truck ? ' · truck '.$trip->truck->plate_no : '').'. Take it to the truck.',
            $more + ['over' => $over ? ['space' => static::spaceOn($trip), 'cap' => static::cap($trip)] : null, 'route' => $rid, 'trip' => (int) $trip->id, 'dock' => null, 'color' => $route?->color, 'combo' => static::comboText($box, $trip), 'set' => static::setInfo($box, $trip), 'rname' => $route?->name]);
    }

    /**
     * Part 68: Hub and Warehouse. The box goes to the open trip of its hub (Hub areas) or of the warehouse its
     * section goes to (the box's assigned warehouse, as in Warehouse load). Anything else is NOT ALLOWED.
     */
    protected static function scanTo(User $u, array $ids, Invoice $box, string $kind, \Closure $out, array $more, string $tag, string $where, string $back): array
    {
        $to = $kind === 'hub' ? HubAreas::hubOf($box) : ($box->whSection?->to_warehouse_id ? (int) $box->whSection->to_warehouse_id : null);
        $label = static::KINDS[$kind];
        if (! $to) {
            $other = static::goesBy($u, $box, $kind);
            if ($other) {
                return $out('wrong_kind', 'Not '.$label.' · goes by '.$other, $tag.' goes by '.$other.'. Put it back: '.$back.'. Sort it when '.Str::before($other, ' ·').' is chosen.', $more + ['btn' => 'OK, I\'ll put it back']);
            }
            $why = $kind === 'hub' ? 'No hub covers '.($where ?: 'this place').' (Hub areas).' : 'Its section goes to no other warehouse.';

            return $out('no_route', $kind === 'hub' ? 'No hub for '.(Str::title((string) $box->receiver_city) ?: 'this city') : 'Not for another warehouse', $tag.'. '.$why.' Put it aside; the office is told.', $more + ['btn' => 'OK, I\'ll put it aside']);
        }
        $trips = ($kind === 'wh' ? Whdeliverylog::with('truck', 'warehouse:id,name') : Deliverylog::with('truck'))->whereIn('id', $ids)->get()
            ->sortBy(fn ($t) => array_search((int) $t->id, $ids, true))->values();
        $mine = $trips->filter(fn ($t) => (int) ($kind === 'wh' ? $t->warehouse_id : $t->assigned_to) === $to)->values();
        $name = $kind === 'wh' ? 'To '.(\App\Models\Warehouse::whereKey($to)->value('name') ?? 'warehouse') : HubAreas::name($to);
        if ($mine->isEmpty()) {
            $open = $trips->map(fn ($t) => static::info($t)['name'])->unique()->join(', ') ?: 'none';

            return $out('wrong_route', 'Not for these trips', $where.' goes to '.$name.'. The open trips are '.$open.'. Put it back: '.$back.'.', $more + ['btn' => 'OK, I\'ll put it back']);
        }
        $size = BoxSizes::spaceOf($box->boxtype);
        [$trip, $over] = static::pickTrip($mine, $size); // Part 113: no stop when full
        if ($kind === 'wh') {
            app(TripAssignment::class)->addToWarehouseTrip($trip, [$box]);
        } else {
            app(TripAssignment::class)->addToDeliveryTrip($trip, [$box]);
        }
        $info = static::info($trip);
        $over && static::tellOver($trip, $u, $name);

        return $out('ok', '➜ '.$name, $tag.'. On trip '.$trip->trip_number.($trip->truck ? ' · truck '.$trip->truck->plate_no : '').'. Take it to the truck.',
            $more + ['over' => $over ? ['space' => static::spaceOn($trip), 'cap' => static::cap($trip)] : null, $kind === 'wh' ? 'wh' : 'trip' => (int) $trip->id, 'dock' => null, 'color' => $info['color'], 'rname' => $name,
                'combo' => $kind === 'wh' ? null : static::comboText($box, $trip), 'set' => $kind === 'wh' ? null : static::setInfo($box, $trip)]);
    }

    /**
     * Part 113: the first trip with room; when none has room, the one with the most room (over the space).
     * @return array{0: Deliverylog|Whdeliverylog, 1: bool}
     */
    protected static function pickTrip($mine, float $size): array
    {
        $fit = $mine->first(fn ($t) => static::spaceOn($t) + $size <= static::cap($t));
        if ($fit) {
            return [$fit, false];
        }

        return [$mine->sortBy(fn ($t) => static::spaceOn($t) / max(1, static::cap($t)))->first(), true];
    }

    /** Part 113: the office bell, once a trip, when a box goes over the truck space. */
    protected static function tellOver(Deliverylog|Whdeliverylog $trip, User $u, string $name): void
    {
        if (! \Illuminate\Support\Facades\Cache::add('sort-over:'.($trip instanceof Whdeliverylog ? 'w' : 'd').$trip->id, 1, now()->addDays(14))) {
            return;
        }
        try {
            $office = User::where('is_admin', true)->get()->merge(User::role('super_admin')->get())->unique('id');
            \Filament\Notifications\Notification::make()->title('Over the truck space · trip '.$trip->trip_number)
                ->body($name.': '.\App\Support\BoxSizes::fmt(static::spaceOn($trip)).' / '.static::cap($trip).' on '.($trip->truck?->plate_no ?? 'the truck').' (sorted by '.$u->first_name.'). Check it fits, or move boxes to another trip.')
                ->warning()->sendToDatabase($office);
        } catch (\Throwable $e) {
            report($e);
        }
    }

    /** Part 68: where else the box goes ("Hub · Baguio Hub"), for a box that is not for the kind being sorted. */
    public static function goesBy(User $u, Invoice $box, string $not): ?string
    {
        if ($not !== 'direct' && ($rid = Routes::routeIdFor((int) $u->warehouse_id, $box->receiver_province, $box->receiver_city))) {
            return 'Direct · '.(Routes::find((int) $u->warehouse_id, $rid)?->name ?? 'route');
        }
        if ($not !== 'hub' && ($hub = HubAreas::hubOf($box))) {
            return 'Hub · '.HubAreas::name($hub);
        }
        if ($not !== 'wh' && ($to = $box->whSection?->to_warehouse_id)) {
            return 'Warehouse · '.(\App\Models\Warehouse::whereKey($to)->value('name') ?? 'another warehouse');
        }

        return null;
    }

    /** "INV00412: 1 of 3 boxes of this customer. Find 2 more (Section C · Parañaque)." */
    public static function comboText(Invoice $box, Deliverylog $trip): ?string
    {
        if (! $box->set_key) {
            return null;
        }
        $set = Invoice::with('whSection')->where('set_key', $box->set_key)->where(fn ($q) => $q->where('is_delivered', false)->orWhereNull('is_delivered'))->get();
        if ($set->count() < 2) {
            return null;
        }
        $on = Tripinvoice::where('deliverylog_id', $trip->id)->whereIn('invoice_id', $set->pluck('id'))->pluck('invoice_id')->flip();
        $left = $set->reject(fn ($b) => isset($on[$b->id]));
        if ($left->isEmpty()) {
            return 'Combo of '.$set->count().' boxes: all '.$set->count().' on this truck ✓';
        }
        $where = $left->map(fn ($b) => $b->whSection ? 'Section '.$b->whSection->code : null)->filter()->unique()->join(', ');

        return 'Combo: '.count($on).' of '.$set->count().' boxes of this customer. Find '.$left->count().' more'.($where ? ' ('.$where.')' : '').'.';
    }

    /**
     * Part 63: this customer's boxes (set) on this trip: total, on the trip, left in the pile, and one dot per box
     * (ok = on the trip before, now = this scan, wait = still in the pile). Null for a box alone.
     */
    public static function setInfo(Invoice $box, Deliverylog $trip): ?array
    {
        if (! $box->set_key) {
            return null;
        }
        $set = Invoice::with('whSection:id,code')->where('set_key', $box->set_key)->where(fn ($q) => $q->where('is_delivered', false)->orWhereNull('is_delivered'))->orderBy('id')->get();
        if ($set->count() < 2) {
            return null;
        }
        $on = Tripinvoice::where('deliverylog_id', $trip->id)->whereIn('invoice_id', $set->pluck('id'))->pluck('invoice_id')->flip();
        $left = $set->reject(fn ($b) => isset($on[$b->id]));

        return [
            'name' => Str::title((string) $box->receiver_name),
            'total' => $set->count(),
            'on' => count($on),
            'left' => $left->count(),
            'dots' => $set->values()->map(fn ($b, $i) => ['n' => $i + 1, 'state' => $b->id === $box->id ? 'now' : (isset($on[$b->id]) ? 'ok' : 'wait')])->all(),
            'where' => $left->map(fn ($b) => $b->whSection ? 'section '.$b->whSection->code : (! $b->is_verified ? 'not unloaded yet' : null))->filter()->unique()->join(', '),
        ];
    }

    /**
     * Part 63: at Done, the sets on these trips that are not complete, with where the missing boxes were last seen.
     *
     * @return Collection<int, array{name: string, inv: string, have: int, total: int, trip: string, missing: list<array{inv: string, where: string}>}>
     */
    public static function incompleteSets(array $tripIds): Collection
    {
        if (! $tripIds) {
            return collect();
        }
        $tis = Tripinvoice::with('deliverylog:id,trip_number')->whereIn('deliverylog_id', $tripIds)->get(['invoice_id', 'deliverylog_id']);
        $on = Invoice::whereIn('id', $tis->pluck('invoice_id'))->whereNotNull('set_key')->get(['id', 'invoice', 'set_key', 'receiver_name']);
        if ($on->isEmpty()) {
            return collect();
        }
        $tripOf = $tis->mapWithKeys(fn ($t) => [$t->invoice_id => $t->deliverylog?->trip_number]);
        $all = Invoice::with('whSection:id,code')->whereIn('set_key', $on->pluck('set_key')->unique())
            ->where(fn ($q) => $q->where('is_delivered', false)->orWhereNull('is_delivered'))->get()->groupBy('set_key');

        return $on->groupBy('set_key')->map(function ($have, $key) use ($all, $tripOf) {
            $every = $all[$key] ?? collect();
            $missing = $every->reject(fn ($b) => $have->contains('id', $b->id));

            return ['name' => Str::title((string) $have->first()->receiver_name), 'inv' => $have->first()->invoice, 'have' => $have->count(), 'total' => $every->count(),
                'trip' => (string) ($tripOf[$have->first()->id] ?? ''),
                'missing' => $missing->map(fn ($b) => ['inv' => $b->invoice, 'where' => $b->whSection ? 'last seen in section '.$b->whSection->code : (! $b->is_verified ? 'not unloaded yet' : 'not in a section')])->values()->all()];
        })->filter(fn ($c) => $c['total'] > $c['have'])->sortByDesc(fn ($c) => $c['total'] - $c['have'])->values();
    }

    /** Take back the person's last box put on a trip (↶ Undo). */
    public static function undo(User $u): ?string
    {
        $last = SortScan::where('user_id', $u->id)->where('result', 'ok')->whereNull('undone_at')->where('created_at', '>=', now()->subHours(12))->latest('id')->first();
        if (! $last) {
            return null;
        }
        if (! empty($last->whdeliverylog_id)) { // Part 68: off the warehouse trip
            $row = Whtripinvoice::with('whdeliverylog')->where('invoice_id', $last->invoice_id)->where('whdeliverylog_id', $last->whdeliverylog_id)->where('is_unloaded', false)->first();
            if ($row && ! $row->is_loaded) {
                $row->delete();
                Invoice::whereKey($last->invoice_id)->update(['wh_is_assigned' => false]);
            }
            $last->update(['undone_at' => now()]);
            \App\Support\Boxes\BoxEvents::log($last->invoice_id, 'undo', 'Sort undone', ['user' => $u, 'code' => $last->code, 'result' => 'warn', 'ref_type' => 'wh_trip', 'ref_id' => $last->whdeliverylog_id,
                'detail' => 'Taken off '.($row?->whdeliverylog?->trip_number ? 'warehouse trip '.$row->whdeliverylog->trip_number : 'the warehouse trip')]);

            return $last->code;
        }
        $ti = Tripinvoice::with('deliverylog')->where('invoice_id', $last->invoice_id)->where('deliverylog_id', $last->deliverylog_id)->first();
        if ($ti && ! $ti->is_loaded) {
            app(TripAssignment::class)->removeFromDeliveryTrip($ti);
        }
        $last->update(['undone_at' => now()]);
        \App\Support\Boxes\BoxEvents::log($last->invoice_id, 'undo', 'Sort undone', ['user' => $u, 'code' => $last->code, 'result' => 'warn', 'ref_type' => 'trip', 'ref_id' => $last->deliverylog_id,
            'detail' => 'Taken off '.($ti?->deliverylog?->trip_number ? 'trip '.$ti->deliverylog->trip_number : 'the trip')]);

        return $last->code;
    }

    protected static function record(User $u, string $code, string $kind, array $more): array
    {
        SortScan::create(['user_id' => $u->id, 'warehouse_id' => $u->warehouse_id, 'logistichub_id' => $u->logistichub_id, 'invoice_id' => $more['invoice'] ?? null,
            'code' => Str::limit($code, 60, ''), 'deliverylog_id' => $more['trip'] ?? null, 'route_id' => $more['route'] ?? null, 'result' => $kind]
            + ((static::$kindCol ??= Schema::hasColumn('sort_scans', 'kind')) ? ['kind' => $more['kind'] ?? 'direct', 'whdeliverylog_id' => $more['wh'] ?? null] : []) + [
            'province' => isset($more['province']) ? Str::limit((string) $more['province'], 120, '') : null, 'city' => isset($more['city']) ? Str::limit((string) $more['city'], 120, '') : null]);
        if ($code !== '') {
            $ok = $kind === 'ok';
            \App\Support\Boxes\BoxEvents::log($more['invoice'] ?? null, 'sort', $ok ? 'Sorted to '.ltrim((string) ($more['big'] ?? ''), '➜ ') : 'Sort refused · '.($more['big'] ?? $kind),
                ['user' => $u, 'code' => $code, 'result' => $ok ? 'ok' : (in_array($kind, ['full', 'dup'], true) ? 'warn' : 'bad'), 'detail' => $more['sub'] ?? null,
                    'ref_type' => isset($more['trip']) ? 'trip' : (isset($more['wh']) ? 'wh_trip' : null), 'ref_id' => $more['trip'] ?? $more['wh'] ?? null]);
        }

        return [];
    }

    /**
     * Stops of a trip in delivery order (the order of the route's places, then the rest), with the load order:
     * the last stop goes on the truck first, so the first stop is at the door.
     *
     * @return list<array{city: string, province: string, boxes: int, load: int}>
     */
    public static function loadOrder(Deliverylog $t): array
    {
        $route = Routes::ofTrip($t);
        $order = $route ? $route->places()->orderBy('id')->get()->map(fn ($p) => $p->province_key.'|'.($p->city_key ?? ''))->values()->flip() : collect();
        $stops = DB::table('tripinvoices')->join('invoices', 'invoices.id', '=', 'tripinvoices.invoice_id')->where('tripinvoices.deliverylog_id', $t->id)
            ->get(['invoices.receiver_province as p', 'invoices.receiver_city as c'])
            ->groupBy(fn ($r) => Routes::pk($r->p).'|'.Routes::ck($r->c))
            ->map(fn ($g, $k) => ['city' => Str::title((string) $g->first()->c), 'province' => Str::title((string) $g->first()->p), 'boxes' => $g->count(),
                'rank' => $order[$k] ?? $order[Str::before($k, '|').'|'] ?? 999])
            ->sortBy(fn ($s) => [$s['rank'], $s['city']])->values();
        $n = $stops->count();

        return $stops->values()->map(fn ($s, $i) => ['city' => $s['city'], 'province' => $s['province'], 'boxes' => $s['boxes'], 'load' => $n - $i])->all();
    }

    /** Today's sorting of a warehouse hub: per trip, rejects, combos still missing (the office's live view). */
    public static function today(int $hubId, ?int $warehouseId = null): array
    {
        $scans = SortScan::where('logistichub_id', $hubId)->when($warehouseId, fn ($q) => $q->where('warehouse_id', $warehouseId))->whereDate('created_at', today())->whereNull('undone_at')->latest('id')->get();

        return [
            'scans' => $scans,
            'ok' => $scans->where('result', 'ok')->count(),
            'bad' => $scans->whereIn('result', static::BAD)->count(),
            'full' => $scans->where('result', 'full')->count(),
            'byTrip' => $scans->where('result', 'ok')->countBy('deliverylog_id')->all(),
            'noRoute' => $scans->where('result', 'no_route')->groupBy(fn ($s) => Routes::pk($s->province).'|'.Routes::ck($s->city))
                ->map(fn ($g) => ['province' => Str::title((string) $g->first()->province), 'city' => Str::title((string) $g->first()->city), 'n' => $g->count(), 'codes' => $g->pluck('code')->unique()->take(5)->values()->all()])
                ->sortByDesc('n')->values(),
            'people' => $scans->groupBy('user_id')->map(fn ($g) => ['name' => $g->first()->user?->first_name ?? 'Someone', 'n' => $g->where('result', 'ok')->count()])->values(),
        ];
    }

    /** Combos of the open trips that are not whole yet: customer, boxes on the trip / all, where the rest are. */
    public static function openCombos(array $tripIds): Collection
    {
        if (! $tripIds) {
            return collect();
        }
        $on = Invoice::with('whSection')->whereIn('id', Tripinvoice::whereIn('deliverylog_id', $tripIds)->pluck('invoice_id'))->whereNotNull('set_key')->get();
        $sets = $on->groupBy('set_key');
        $all = Invoice::with('whSection')->whereIn('set_key', $sets->keys())->where(fn ($q) => $q->where('is_delivered', false)->orWhereNull('is_delivered'))->get()->groupBy('set_key');

        return $sets->map(function ($g, $k) use ($all) {
            $every = $all[$k] ?? collect();
            $left = $every->reject(fn ($b) => $g->contains('id', $b->id));

            return ['name' => (string) $g->first()->receiver_name, 'inv' => $g->first()->invoice, 'have' => $g->count(), 'total' => $every->count(),
                'where' => $left->map(fn ($b) => $b->whSection ? 'Section '.$b->whSection->code : null)->filter()->unique()->join(', ')];
        })->filter(fn ($c) => $c['total'] > $c['have'])->values();
    }
}
DISPATCH_FILE_END_17

# ---------------------------------------------------------------- database/migrations/2026_12_26_000084_customer_pickups_part121.php
mkdir -p 'database/migrations'
cat > 'database/migrations/2026_12_26_000084_customer_pickups_part121.php' <<'DISPATCH_FILE_END_18'
<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

/**
 * Part 121 (boards 151–151d): the customer picks up the box at a warehouse or a partner hub (no trip).
 * customer_pickups: one row per box marked "For pickup" (waiting → released, or cancelled by Unmark).
 * customer_pickup_releases: one hand-over in the Scan app (who took the boxes, ID, photos, signature).
 */
return new class extends Migration
{
    public function up(): void
    {
        if (! Schema::hasTable('customer_pickup_releases')) {
            Schema::create('customer_pickup_releases', function (Blueprint $t) {
                $t->id();
                $t->string('place_type', 12);            // warehouse | hub
                $t->unsignedBigInteger('place_id');
                $t->string('picked_by', 120);            // who took the boxes
                $t->string('relationship', 30);          // Receiver | Family | Other
                $t->string('id_type', 60);
                $t->string('id_last4', 4);               // only the last 4 of the ID number
                $t->string('id_photo')->nullable();      // private disk
                $t->string('person_photo')->nullable();  // private disk
                $t->string('signature')->nullable();     // private disk (PNG)
                $t->unsignedInteger('boxes')->default(0);
                $t->unsignedBigInteger('user_id')->nullable(); // staff who released
                $t->timestamp('released_at')->nullable();
                $t->timestamps();
                $t->index(['place_type', 'place_id', 'released_at']);
            });
        }
        if (! Schema::hasTable('customer_pickups')) {
            Schema::create('customer_pickups', function (Blueprint $t) {
                $t->id();
                $t->unsignedBigInteger('invoice_id')->index();
                $t->string('invoice', 40)->nullable();
                $t->string('place_type', 12);
                $t->unsignedBigInteger('place_id');
                $t->string('state', 12)->default('waiting'); // waiting | released | cancelled
                $t->string('note', 255)->nullable();
                $t->unsignedBigInteger('marked_by')->nullable();
                $t->timestamp('marked_at')->nullable();
                $t->unsignedBigInteger('release_id')->nullable()->index();
                $t->string('condition', 12)->nullable();     // good | damaged
                $t->unsignedBigInteger('released_by')->nullable();
                $t->timestamp('released_at')->nullable();
                $t->unsignedBigInteger('cancelled_by')->nullable();
                $t->timestamp('cancelled_at')->nullable();
                $t->timestamps();
                $t->index(['state', 'place_type', 'place_id']);
            });
        }
    }

    public function down(): void
    {
        Schema::dropIfExists('customer_pickups');
        Schema::dropIfExists('customer_pickup_releases');
    }
};
DISPATCH_FILE_END_18

# ---------------------------------------------------------------- database/migrations/2026_12_26_000085_pickups_own_hub_to_warehouse_part121e.php
mkdir -p 'database/migrations'
cat > 'database/migrations/2026_12_26_000085_pickups_own_hub_to_warehouse_part121e.php' <<'DISPATCH_FILE_END_19'
<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schema;

/**
 * Part 121e: a pickup marked in Admin at one of the company's own hubs (not a partner hub) belongs to the
 * warehouse of that hub, so the warehouse panel and its Scan app see it. Moved by the warehouse its boxes are in.
 */
return new class extends Migration
{
    public function up(): void
    {
        if (! Schema::hasTable('customer_pickups')) {
            return;
        }
        $own = DB::table('logistichubs')->where(fn ($q) => $q->where('is_company', false)->orWhereNull('is_company'))->pluck('id')->all();
        if (! $own) {
            return;
        }
        $rows = DB::table('customer_pickups')->where('state', 'waiting')->where('place_type', 'hub')->whereIn('place_id', $own)->get(['id', 'invoice_id']);
        foreach ($rows as $r) {
            $wh = DB::table('invoices')->where('id', $r->invoice_id)->value('warehouse_id');
            if ($wh) {
                DB::table('customer_pickups')->where('id', $r->id)->update(['place_type' => 'warehouse', 'place_id' => $wh, 'updated_at' => now()]);
            }
        }
    }

    public function down(): void
    {
    }
};
DISPATCH_FILE_END_19

# ---------------------------------------------------------------- resources/views/filament/pickups/office.blade.php
mkdir -p 'resources/views/filament/pickups'
cat > 'resources/views/filament/pickups/office.blade.php' <<'DISPATCH_FILE_END_20'
<x-filament-panels::page>
{{-- Part 121 (boards 151b, 151d): Customer pickups · Waiting / Released, Mark for pickup, Unmark, 🖨 Receipt --}}
@php
    $card = 'background:#fff;border-radius:14px;box-shadow:0 0 0 1px #dde3e8';
    $chip = fn ($on) => 'padding:.4rem .8rem;border-radius:999px;font-weight:800;font-size:.85rem;border:0;cursor:pointer;'.($on ? 'background:#0e2433;color:#fff' : 'background:#eef1f4;color:#0e2433');
    $sent = ['sent' => ['✓ Sent', '#15803d'], 'waiting' => ['⏳ Waiting', '#b45309'], 'failed' => ['✗ Failed', '#c0392b']];
@endphp
<style>
    .pk-t { width: 100%; border-collapse: collapse; font-size: .9rem }
    .pk-t th { text-align: left; font-size: .75rem; color: #5b6b78; padding: .5rem .6rem; border-bottom: 1px solid #dde3e8 }
    .pk-t td { padding: .6rem; border-bottom: 1px solid #eef1f4; vertical-align: top }
    .pk-t small { color: #5b6b78 }
    .dark .pk-card { background: rgb(17 24 39) !important }
</style>
<div style="display:flex;flex-direction:column;gap:1rem">
    <div style="display:flex;gap:.75rem;align-items:center;flex-wrap:wrap">
        <span style="font-size:.9rem;color:#5b6b78">{{ $placeName }}</span>
        <span style="margin-left:auto">{{ $this->markAction }}</span>
    </div>

    <div style="display:grid;grid-template-columns:repeat(3,minmax(0,1fr));gap:.75rem">
        @foreach ([['Waiting', $waiting->count(), false], ['Over 7 days', $over7, $over7 > 0], ['Released today', $releasedToday, false]] as [$l, $n, $red])
            <div class="pk-card" style="{{ $card }};padding:.7rem .9rem"><small style="color:#5b6b78">{{ $l }}</small><br><b style="font-size:1.4rem;color:{{ $red ? '#c0392b' : 'inherit' }}">{{ $n }}</b></div>
        @endforeach
    </div>

    <div style="display:flex;gap:.4rem;flex-wrap:wrap;align-items:center">
        <button type="button" wire:click="setTab('waiting')" style="{{ $chip($tab === 'waiting') }}">Waiting · {{ $waiting->count() }}</button>
        <button type="button" wire:click="setTab('released')" style="{{ $chip($tab === 'released') }}">Released</button>
        @if ($tab === 'released')
            <select wire:model.live="when" style="border-radius:999px;padding:.35rem .8rem;font-size:.85rem;border:1px solid #dde3e8;background:transparent">
                <option value="today">Today</option><option value="week">Last 7 days</option><option value="all">All</option></select>
        @endif
        @if ($office)
            <select wire:model.live="where" style="border-radius:999px;padding:.35rem .8rem;font-size:.85rem;border:1px solid #dde3e8;background:transparent">
                <option value="">Where: All</option>@foreach ($places as $k => $n)<option value="{{ $k }}">{{ $n }}</option>@endforeach</select>
        @endif
        <input type="search" wire:model.live.debounce.400ms="find" placeholder="Search name, invoice, phone…" style="flex:1;min-width:200px;border-radius:999px;padding:.4rem .9rem;font-size:.85rem;border:1px solid #dde3e8;background:transparent">
    </div>

    <div class="pk-card" style="{{ $card }};overflow:auto">
        @if ($tab === 'waiting')
            <table class="pk-t">
                <tr><th>Customer</th>@if ($office)<th>Where</th>@endif<th>Boxes</th><th>Here</th><th>Since</th><th>Marked by</th><th></th></tr>
                @forelse ($waiting as $w)
                    <tr wire:key="w-{{ $w['ids'][0] }}">
                        <td><b>{{ $w['name'] }}</b><br><small>{{ implode(', ', array_slice($w['invoices'], 0, 6)) }}{{ count($w['invoices']) > 6 ? ' …' : '' }}{{ $w['note'] ? ' · '.$w['note'] : '' }}</small></td>
                        @if ($office)<td>{{ $w['place'] }}</td>@endif
                        <td>{{ $w['boxes'] }}</td>
                        <td>{{ $w['here'] }} of {{ $w['boxes'] }}</td>
                        <td style="color:{{ $w['days'] >= 7 ? '#c0392b' : 'inherit' }};font-weight:{{ $w['days'] >= 7 ? 800 : 400 }}">{{ $w['days'] }} {{ Str::plural('day', $w['days']) }}</td>
                        <td>{{ $w['by'] ?? '—' }}</td>
                        <td style="text-align:right;white-space:nowrap" x-data="{ ask: false }">
                            {{-- Part 121d (board 151e): the receipt before the pickup, signed by hand --}}
                            <a x-show="! ask" href="{{ route('pickups.waiting-receipt', ['pickup' => $w['ids'][0]]) }}" target="_blank" style="padding:.35rem .7rem;border-radius:.6rem;background:#fde68a;color:#0e2433;font-weight:900;font-size:.85rem;margin-right:.5rem">🖨 Receipt</a>
                            <button type="button" x-show="! ask" x-on:click="ask = true" style="color:#c0392b;font-weight:800;font-size:.85rem">Unmark</button>
                            <span x-show="ask" x-cloak style="display:inline-flex;gap:.4rem;align-items:center"><small>Back to trips?</small>
                                <button type="button" x-on:click="ask = false" style="font-weight:700;font-size:.8rem">No</button>
                                <button type="button" wire:click="unmark({{ $w['ids'][0] }})" x-on:click="ask = false" style="color:#fff;background:#c0392b;border-radius:.5rem;padding:.2rem .6rem;font-weight:800;font-size:.8rem">Yes</button></span>
                        </td>
                    </tr>
                @empty
                    <tr><td colspan="7" style="color:#5b6b78">No box is waiting for pickup. When a customer calls: + Mark for pickup.</td></tr>
                @endforelse
            </table>
            <p style="padding:.6rem;margin:0;font-size:.8rem;color:#5b6b78">Release is in the Scan app (Customer pickup): scan, take picture, ID, photos and signature. Unmark: the boxes go back to trips.</p>
        @else
            <table class="pk-t">
                <tr><th>Customer</th>@if ($office)<th>Where</th>@endif<th>Released</th><th>Status to consolidator</th><th></th></tr>
                @forelse ($released as $r)
                    @php($names = $r->pickups->map(fn ($p) => \Illuminate\Support\Str::title((string) $p->box?->receiver_name))->filter()->unique())
                    @php($st = \App\Support\Pickups\CustomerPickups::sentState($r))
                    <tr wire:key="r-{{ $r->id }}">
                        <td><b>{{ $names->join(', ') ?: '—' }}</b><br><small>{{ $r->boxes }} {{ Str::plural('box', $r->boxes) }} · {{ $r->pickups->pluck('invoice')->join(', ') }}</small></td>
                        @if ($office)<td>{{ \App\Support\Pickups\CustomerPickups::placeName($r->place_type, (int) $r->place_id) }}</td>@endif
                        <td>{{ $r->released_at?->format('M j, g:i A') }}<br><small>{{ $r->picked_by }} ({{ $r->relationship }}) · by {{ $r->staff?->full_name ?? '—' }}</small></td>
                        <td>@if ($st)<span style="color:{{ $sent[$st][1] }};font-weight:800">{{ $sent[$st][0] }}</span>@else<small>—</small>@endif</td>
                        <td style="text-align:right;white-space:nowrap" x-data="{ open: false }">
                            <a href="{{ route('pickups.receipt', ['release' => $r->id]) }}" target="_blank" style="padding:.4rem .8rem;border-radius:.6rem;background:#f6be00;color:#0e2433;font-weight:900;font-size:.85rem">🖨 Receipt</a>
                            <button type="button" x-on:click="open = ! open" style="margin-left:.3rem;font-weight:800;font-size:.85rem;color:#2563eb">▾</button>
                            <div x-show="open" x-cloak x-on:click.outside="open = false" style="position:absolute;right:1rem;z-index:20;margin-top:.3rem;background:#fff;border-radius:.75rem;box-shadow:0 10px 25px rgba(14,36,51,.18),0 0 0 1px #dde3e8;padding:.4rem;text-align:left;min-width:220px">
                                <a href="{{ route('pickups.receipt', ['release' => $r->id]) }}" target="_blank" style="display:block;padding:.45rem .6rem;font-weight:800">🖨 Print all · {{ $r->boxes }} {{ Str::plural('receipt', $r->boxes) }}</a>
                                @foreach ($r->pickups as $p)
                                    <a href="{{ route('pickups.receipt', ['release' => $r->id, 'box' => $p->invoice_id]) }}" target="_blank" style="display:block;padding:.4rem .6rem">🖨 Invoice {{ $p->invoice }}</a>
                                @endforeach
                                <span style="display:block;border-top:1px solid #eef1f4;margin-top:.3rem;padding:.4rem .6rem;font-weight:700;color:#2563eb">
                                    @if ($r->id_photo)<a href="{{ route('pickups.proof', ['release' => $r->id, 'what' => 'id']) }}" target="_blank">View ID</a> · @endif
                                    @if ($r->person_photo)<a href="{{ route('pickups.proof', ['release' => $r->id, 'what' => 'person']) }}" target="_blank">photo</a> · @endif
                                    @if ($r->signature)<a href="{{ route('pickups.proof', ['release' => $r->id, 'what' => 'signature']) }}" target="_blank">signature</a>@endif
                                </span>
                            </div>
                        </td>
                    </tr>
                @empty
                    <tr><td colspan="5" style="color:#5b6b78">Nothing released {{ $when === 'today' ? 'today' : ($when === 'week' ? 'in the last 7 days' : 'yet') }}.</td></tr>
                @endforelse
            </table>
            <p style="padding:.6rem;margin:0;font-size:.8rem;color:#5b6b78">🖨 Receipt: your delivery receipt of each box, filled and stamped “Picked up at …”. Print again any time.</p>
        @endif
    </div>
</div>
</x-filament-panels::page>
DISPATCH_FILE_END_20

# ---------------------------------------------------------------- resources/views/filament/scan/app.blade.php
mkdir -p 'resources/views/filament/scan'
cat > 'resources/views/filament/scan/app.blade.php' <<'DISPATCH_FILE_END_21'
@php
    $ring = fn (int $done, int $total, int $len = 289) => $len - ($total > 0 ? round($len * min($done, $total) / $total) : 0);
    $condOrder = array_keys($conditions);
@endphp
<x-filament-panels::page>
<div class="ds-sa" x-data x-on:scan-app-result.window="if (navigator.vibrate) navigator.vibrate($event.detail.status === 'success' ? 60 : [80, 60, 80])">

    {{-- ============================== start ============================== --}}
    @if ($screen === 'home')
        <section class="ds-sa__screen ds-sa__home" wire:key="home">
            <header class="ds-sa__hello">
                <span><small>{{ $place }}</small><strong>{{ $greeting }}, {{ $firstName }}</strong></span>
                @include('filament.chat.bubble', ['url' => \App\Filament\Scan\Pages\Chat::getUrl()])
                <button type="button" class="ds-sa__help" x-on:click="$dispatch('open-help', { slug: 'scan-tips' })" aria-label="Help">?</button>
                @include('filament.partials.app-me', ['initials' => $initials, 'name' => trim(auth()->user()?->first_name.' '.auth()->user()?->last_name), 'place' => $place, 'help' => 'scan-tips'])
            </header>

            @if (! $homeReady)
                <span class="hidden" wire:init="loadHome"></span>
            @endif
            @if ($resume)
                <button type="button" class="ds-sh__resume" wire:click="continueLast">
                    <span class="ds-sh__ring" style="--p: {{ $resume['pct'] }}"><b>{{ $resume['pct'] }}%</b></span>
                    <span class="ds-sh__resumetext"><small>Continue · {{ $resume['label'] }}</small><strong>{{ $resume['name'] }}</strong><small>{{ $resume['done'] }} of {{ $resume['total'] }} done · {{ $resume['total'] - $resume['done'] }} left</small></span>
                    <span class="ds-sh__go">Continue ›</span>
                </button>
            @endif
            <div class="ds-sh__stats">
                <span><b>{{ number_format($today['scans']) }}</b><small>scanned today</small></span>
                <span><b>{{ number_format($today['photos']) }}</b><small>photos</small></span>
                <span @class(['is-bad' => $today['problems'] > 0])><b>{{ $today['problems'] }}</b><small>{{ \Illuminate\Support\Str::plural('problem', $today['problems']) }}</small></span>
            </div>
            @if ($modes)
                @php
                    $tiles = collect($modes)->map(fn ($m, $key) => $m + ['key' => $key, 'n' => (int) ($waiting[$key] ?? 0)] + \App\Support\ScanModes::look($key));
                    // Part 57: Sort to trips (warehouse with routes) opens its own screen
                    if (\App\Support\Warehouses\Sorter::allowed(auth()->user())) {
                        $sortN = \App\Support\Warehouses\Sorter::openCount(auth()->user()); // Part 68: direct, hub and warehouse trips
                        $sortTile = ['key' => 'sort', 'label' => 'Sort to trips', 'sub' => 'Direct, hub or warehouse trips · scan any box', 'icon' => 'sort', 'n' => $sortN,
                            'url' => \App\Filament\Scan\Pages\SortTrips::getUrl(), 'group' => 'Daily work', 'color' => '#f2c94c'];
                        $after = $tiles->has('pick') ? 'pick' : 'unload';
                        $tiles = $tiles->flatMap(fn ($t, $k) => $k === $after ? [$k => $t, 'sort' => $sortTile] : [$k => $t]);
                        if (! $tiles->has('sort')) {
                            $tiles->put('sort', $sortTile);
                        }
                    }
                    // Part 121 (board 151): Customer pickup opens its own screen (the boxes waiting for their customer here)
                    if (\App\Filament\Scan\Pages\CustomerPickup::canAccess()) {
                        $tiles->put('pickup', ['key' => 'pickup', 'label' => 'Customer pickup', 'sub' => 'The customer gets the boxes here', 'icon' => 'pickup',
                            'n' => \App\Filament\Scan\Pages\CustomerPickup::waitingCount(), 'url' => \App\Filament\Scan\Pages\CustomerPickup::getUrl(), 'group' => 'Daily work', 'color' => '#e879a6']);
                    }
                    $groups = $tiles->groupBy('group');
                    $groupOrder = ['Daily work', 'Between warehouses', 'Port and hubs', 'In the warehouse'];
                    $groups = $groups->sortBy(fn ($g, $name) => array_search($name, $groupOrder, true));
                @endphp
                @foreach ($groups as $name => $group)
                    <p class="ds-sa__label">{{ $name }}</p>
                    <div class="ds-sh__grid">
                        @php
                            // Part 58b: cards always pair up in 2 columns. Sort to trips is a wide card on top,
                            // and if a group still has an odd count its last card spans the full row.
                            $list = $group->sortBy(fn ($t) => $t['key'] === 'sort' ? -1 : ($homeReady && $t['n'] > 0 ? 0 : 1))->values();
                            $paired = $list->reject(fn ($t) => $t['key'] === 'sort')->count();
                            $lastKey = $paired % 2 === 1 ? $list->last()['key'] : null;
                        @endphp
                        @foreach ($list as $t)
                            @php $wide = $t['key'] === 'sort' || $t['key'] === $lastKey; @endphp
                            @if (! empty($t['url']))
                            <a href="{{ $t['url'] }}" @class(['ds-sh__tile', 'is-wide' => $wide, 'is-done' => ! $t['n']]) style="--c: {{ $t['color'] }}" wire:key="tile-{{ $t['key'] }}">
                                <span class="ds-sh__chip">@include('filament.scan.icon', ['name' => $t['icon']])</span>
                                <strong>{{ $t['label'] }}</strong>
                                <small>{{ $t['sub'] }}</small>
                                <span @class(['ds-sh__badge', 'is-on' => $t['n']])>{{ $t['n'] ? $t['n'].' to do' : '✓' }}</span>
                            </a>
                            @else
                            <button type="button" @class(['ds-sh__tile', 'is-wide' => $wide, 'is-done' => $homeReady && ! $t['n']]) style="--c: {{ $t['color'] }}" wire:click="open('{{ $t['key'] }}')" wire:key="tile-{{ $t['key'] }}">
                                <span class="ds-sh__chip">@include('filament.scan.icon', ['name' => $t['icon']])</span>
                                <strong>{{ $t['label'] }}</strong>
                                <small>{{ $t['sub'] }}</small>
                                <span @class(['ds-sh__badge', 'is-wait' => ! $homeReady, 'is-on' => $homeReady && $t['n']])>{{ ! $homeReady ? '···' : ($t['n'] ? $t['n'].' to do' : '✓') }}</span>
                            </button>
                            @endif
                        @endforeach
                    </div>
                @endforeach
            @else
                <div class="ds-sa__note">Your account can't scan here. Ask the office to set your account to Warehouse or Company.</div>
            @endif
            <div class="ds-sh__opening" wire:loading.flex wire:target="open,continueLast">
                <i></i><i></i><i></i><i></i><small>Opening…</small>
            </div>
            <footer class="ds-sa__foot">
                <span class="ds-sa__online"><i></i>Online · every scan is saved</span>
                <span class="ds-sa__footlinks">
                    <button type="button" class="ds-pwa-install" onclick="window.dsInstallApp && window.dsInstallApp()">Install app</button>
                    <form method="POST" action="{{ filament()->getLogoutUrl() }}">@csrf<button type="submit">Sign out</button></form>
                </span>
            </footer>
        </section>
    @endif

    {{-- ============================== pick ============================== --}}
    @if ($screen === 'pick' && $def)
        <section class="ds-sa__screen ds-sa__pick" wire:key="pick-{{ $this->mode }}">
            <button type="button" class="ds-sa__pill" wire:click="home"><span aria-hidden="true">‹</span> Back</button>
            <header class="ds-sa__title ds-sa__title--help"><span><small>{{ $def['label'] }}{{ $this->mode === 'hub_load' && auth()->user()?->logistichub_id ? ' · '.\App\Support\Hubs\HubAreas::name((int) auth()->user()->logistichub_id) : '' }}</small><strong>Choose the {{ in_array($this->mode, ['load', 'hub_load'], true) ? 'truck' : $def['kind'] }}</strong></span><button type="button" class="ds-sa__help" x-on:click="$dispatch('open-help', { slug: '{{ \App\Support\Help\Help::forScanMode($this->mode) }}' })" aria-label="Help">?</button></header>

            @if ($this->mode === 'pick')
                @php($mineList = $choices->where('mine', true)->values())
                @php($openList = $choices->where('mine', false)->values())
                <p class="ds-sa__label">My trips</p>
                @forelse ($mineList as $i => $c)
                    <button type="button" class="ds-pk__mine" wire:click="pick({{ $c['id'] }})" x-on:click="window.dsWarmCamera && window.dsWarmCamera()" wire:key="pm-{{ $c['id'] }}">
                        <span class="ds-pk__row"><b>{{ $c['name'] }}</b><em>Open ›</em></span>
                        @if ($c['sub'])<small>{{ $c['sub'] }}</small>@endif
                        <span class="ds-pk__bar"><i style="width: {{ $c['total'] ? round($c['done'] / $c['total'] * 100) : 0 }}%"></i></span>
                        <small class="is-num">{{ $c['done'] }} of {{ $c['total'] }} picked</small>
                    </button>
                @empty
                    <div class="ds-sa__note">No trip given to you yet. Take one below, or ask the office.</div>
                @endforelse
                <p class="ds-sa__label">No picker yet · your hub</p>
                @forelse ($openList as $c)
                    <div class="ds-pk__open" wire:key="po-{{ $c['id'] }}">
                        <span><b>{{ $c['name'] }}</b><small>{{ $c['total'] }} {{ \Illuminate\Support\Str::plural('box', $c['total']) }}{{ $c['sub'] ? ' · '.$c['sub'] : '' }}</small></span>
                        <button type="button" wire:click="takeTrip({{ $c['id'] }})" x-on:click="window.dsWarmCamera && window.dsWarmCamera()" wire:loading.attr="disabled">Take this trip</button>
                    </div>
                @empty
                    <div class="ds-sa__note">Every trip has a picker.</div>
                @endforelse
                <small class="ds-pk__foot">Trips of other people and trips already picked are not shown here.</small>
            @elseif (in_array($this->mode, ['load', 'hub_load'], true) && $choices->every(fn ($c) => isset($c['plate'])))
                {{-- Part 69: Load truck · the truck in front of you, grouped, leaving first --}}
                @php($withBoxes = $choices->filter(fn ($c) => $c['total'] > 0))
                @php($noBoxes = $choices->filter(fn ($c) => $c['total'] === 0)->values())
                @php($groups = $this->mode === 'hub_load'
                    ? ['mine' => ['Your delivery trips', 'from your hub to the customer']]
                    : ['direct' => ['Direct · routes', 'your trucks deliver to the customer'], 'hub' => ['⇢ To hubs', 'hub or partner hub delivers']])
                <p class="ds-lt__lead">Leaving today first. Pick the truck in front of you.</p>
                @foreach ($groups as $g => [$gTitle, $gSub])
                    @php($rows = $withBoxes->where('group', $g)->values())
                    @if ($rows->isNotEmpty())
                        <p class="ds-lt__group"><b>{{ $gTitle }}</b><small>{{ $gSub }}</small></p>
                        @foreach ($rows as $c)
                            <button type="button" @class(['ds-lt__row', 'is-finished' => $c['finished']]) style="--lt: {{ $c['color'] }}" wire:click="pick({{ $c['id'] }})" x-on:click="window.dsWarmCamera && window.dsWarmCamera(@js(\App\Support\ScanModes::scanner()['formats']))" wire:key="lt-{{ $c['id'] }}">
                                <i class="ds-lt__bar" aria-hidden="true"></i>
                                <span class="ds-lt__text">
                                    <b class="ds-lt__plate">{{ $c['plate'] }}</b>
                                    <span class="ds-lt__where"><b>{{ $c['label'] }}</b></span>
                                    <small>Trip {{ $c['trip'] }} · <span @class(['is-late' => $c['late']])>{{ $c['when'] }}</span>@if ($c['sub'] && str_contains((string) $c['sub'], 'hubs:')) · {{ $c['sub'] }}@endif{{ $c['finished'] ? (($c['active'] ?? true) ? ' · loaded' : ' · closed') : '' }}</small>
                                </span>
                                <span class="ds-lt__count"><b>{{ $c['done'] }}/{{ $c['total'] }}</b><small>loaded</small><span class="ds-lt__prog"><i style="width: {{ $c['total'] ? round($c['done'] / $c['total'] * 100) : 0 }}%"></i></span></span>
                            </button>
                        @endforeach
                    @endif
                @endforeach
                @if ($withBoxes->isEmpty())
                    <div class="ds-sa__note">No truck has boxes to load yet. The office puts boxes on a trip first.</div>
                @endif
                @if ($noBoxes->isNotEmpty())
                    <div class="ds-lt__empty" x-data="{ open: false }">
                        <button type="button" x-on:click="open = ! open"><b>{{ $noBoxes->count() }} {{ \Illuminate\Support\Str::plural('trip', $noBoxes->count()) }} with no boxes yet</b><span x-text="open ? '˄' : '˅'">˅</span></button>
                        <div x-show="open" x-cloak>
                            @foreach ($noBoxes as $c)
                                <span class="ds-lt__none" wire:key="ltn-{{ $c['id'] }}"><b>{{ $c['plate'] }}</b>{{ $c['label'] }} · Trip {{ $c['trip'] }}<em>0 boxes</em></span>
                            @endforeach
                        </div>
                    </div>
                @endif
            @else
            @forelse ($choices as $i => $c)
                <button type="button" @class(['ds-sa__choice', 'is-finished' => $c['finished']]) style="animation-delay: {{ $i * 50 }}ms" wire:click="pick({{ $c['id'] }})" x-on:click="window.dsWarmCamera && window.dsWarmCamera(@js(\App\Support\ScanModes::scanner()['formats']))" wire:key="c-{{ $c['id'] }}">
                    <span class="ds-sa__choicetext">
                        <strong>{{ $c['name'] }}</strong>
                        @if ($c['sub'])<small>{{ $c['sub'] }}</small>@endif
                        <small class="is-num">{{ $c['done'] }} of {{ $c['total'] }} scanned{{ $c['finished'] ? (($c['active'] ?? true) ? ' · finished' : ' · closed') : '' }}</small>
                    </span>
                    <span class="ds-sa__ring is-small">
                        <svg viewBox="0 0 110 110"><circle cx="55" cy="55" r="46" class="is-track"/><circle cx="55" cy="55" r="46" class="is-fill" style="stroke-dashoffset: {{ $ring($c['done'], $c['total']) }}"/></svg>
                        <span><b>{{ $c['total'] ? round($c['done'] / $c['total'] * 100) : 0 }}%</b></span>
                    </span>
                </button>
            @empty
                <div class="ds-sa__note">Nothing left to scan for {{ strtolower($def['label']) }}. Everything open is 100% scanned.</div>
            @endforelse
            @endif

            @if ($finishedCount)
                <button type="button" class="ds-sa__more" wire:click="toggleFinished">
                    {{ $showFinished ? 'Hide finished' : 'Show finished ('.$finishedCount.')' }}
                </button>
            @endif
        </section>
    @endif

    {{-- ============================== scan ============================== --}}
    @if ($screen === 'scan' && $def)
        <section @class(['ds-sa__screen', 'ds-sa__scan', 'is-pick' => $this->mode === 'pick']) wire:key="scan-{{ $this->mode }}-{{ $choice }}">
            @if ($aiFlag)
                <div class="ds-sa__aiflag" wire:key="aiflag-{{ $aiFlag->id }}">
                    <span class="ds-sa__aibadge">AI</span>
                    <span><b>{{ $aiFlag->invoice }} looks {{ strtolower($aiFlag->label()) }}?</b><small>{{ $aiFlag->note }}</small></span>
                    <button type="button" wire:click="aiFlagAnswer({{ $aiFlag->id }}, true)">Yes, mark it</button>
                    <button type="button" class="is-plain" wire:click="aiFlagAnswer({{ $aiFlag->id }}, false)">It's fine</button>
                </div>
            @elseif ($aiPending)
                <span wire:poll.8s class="hidden"></span>
            @endif
            <div class="ds-sa__cam" wire:ignore
                 x-data="barcodeScanner(@js(\App\Support\ScanModes::scanner()))">
                <video x-ref="video" playsinline muted autoplay></video>
                <div class="ds-sa__frame" x-bind:class="{ 'is-hit': flash }"><i></i><i></i><i></i><i></i><span x-show="scanning" class="ds-sa__sweep"></span></div>
                <p class="ds-sa__camtext" x-show="loading" x-cloak>Starting camera…</p>
                <p class="ds-sa__camtext is-error" x-show="error" x-text="error" x-cloak></p>
                <p class="ds-sa__camtext is-hint" x-show="hint && ! error" x-text="hint" x-cloak></p>
                @include('filament.scan.cam-extras', ['uploads' => true])

                <div class="ds-sa__controls">
                    <label class="ds-sa__type">
                        <input type="text" x-model="manualCode" x-on:keydown.enter.prevent="submitManual()" placeholder="Type or use a handheld scanner" autocomplete="off" autocapitalize="characters" spellcheck="false" enterkeyhint="go" aria-label="Box number">
                        <button type="button" x-on:click="submitManual()" aria-label="Find">→</button>
                    </label>
                    <div class="ds-sa__buttons">
                        <button type="button" class="ds-sa__round" x-show="torchSupported && scanning" x-on:click="toggleTorch()" x-bind:class="{ 'is-on': torchOn }" aria-label="Flashlight" x-cloak>
                            <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M9 2h6l-1 6h-4zM10 8h4v12a2 2 0 0 1-4 0z"/></svg>
                        </button>
                        <button type="button" class="ds-sa__shutter" x-on:click="toggle()" x-bind:aria-label="scanning ? 'Stop camera' : 'Start camera'">
                            <span x-bind:class="{ 'is-live': scanning }"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round"><path d="M4 8V5a1 1 0 0 1 1-1h3M16 4h3a1 1 0 0 1 1 1v3M20 16v3a1 1 0 0 1-1 1h-3M8 20H5a1 1 0 0 1-1-1v-3M7 12h10"/></svg></span>
                        </button>
                        <button type="button" class="ds-sa__round" x-show="scanning && cameras.length > 1" x-on:click.stop="listCameras(true).then(() => camList = ! camList)" x-bind:class="{ 'is-on': camList }" aria-label="Switch camera" x-cloak><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M4 8h3l2-3h6l2 3h3v11H4z"/><path d="M9.5 12.5a2.6 2.6 0 0 1 4.6-1.4M14.5 14a2.6 2.6 0 0 1-4.6 1.4"/><path d="m14.4 9.6-.1 1.7-1.6-.2M9.6 16.4l.1-1.7 1.6.2"/></svg></button>
                        <button type="button" class="ds-sa__round is-text" wire:click="finish">Done</button>
                    </div>
                </div>
            </div>

            <header class="ds-sa__bar">
                <button type="button" class="ds-sa__back" wire:click="back" aria-label="Back">‹</button>
                <span class="ds-sa__bartext"><small>{{ $def['label'] }}</small><strong>{{ $target['name'] ?? '' }}{{ ! empty($target['sub']) ? ' · '.$target['sub'] : '' }}</strong></span>
                <span class="ds-sa__ring is-tiny">
                    <svg viewBox="0 0 110 110"><circle cx="55" cy="55" r="46" class="is-track"/><circle cx="55" cy="55" r="46" class="is-fill" style="stroke-dashoffset: {{ $ring($progress['loaded'] ?? 0, $progress['total'] ?? 0) }}"/></svg>
                </span>
                <span class="ds-sa__count"><strong>{{ $progress['loaded'] ?? 0 }}</strong><small>of {{ $progress['total'] ?? 0 }}</small>@if ($space)<small class="ds-sa__space">{{ \App\Support\BoxSizes::fmt($space['loaded']) }}{{ $space['cap'] ? ' / '.$space['cap'] : '' }} space</small>@endif</span>
                @include('filament.chat.bubble', ['url' => \App\Filament\Scan\Pages\Chat::getUrl()])
                @include('filament.voice.mute')
                <button type="button" class="ds-sa__help" x-on:click="$dispatch('open-help', { slug: '{{ \App\Support\Help\Help::forScanMode($this->mode) }}' })" aria-label="Help">?</button>
            </header>

            <span class="hidden" wire:key="pz-{{ $sessionScans }}-{{ $status ?? 'none' }}-{{ $paused ? 1 : 0 }}" x-init="$dispatch('ds-scanner', { paused: @js($paused) })"></span>
            @if (! $extrasReady)
                <div @class(['ds-sx__skel', 'hidden' => ! in_array($this->mode, ['load', 'hub_load'], true)]) wire:init="loadExtras"><i></i><i></i><i></i><small>Load next and space: coming… you can scan already</small></div>
            @endif

            @if (count($team) > 1)
                <div class="ds-sx__team" aria-label="Who scanned">
                    @foreach (array_slice($team, 0, 4) as $m)<span @class(['is-me' => $m['me']])>{{ $m['name'] }} <b>{{ $m['n'] }}</b></span>@endforeach
                </div>
            @endif

            @if (! empty($hubCounts))
                {{-- board 62: one truck for more hubs --}}
                <div class="ds-hc" aria-label="Boxes per hub">
                    @foreach ($hubCounts as $hc)<span @class(['is-done' => $hc['total'] && $hc['done'] >= $hc['total']])>{{ $hc['hub'] }} <b>{{ $hc['done'] }}/{{ $hc['total'] }}</b></span>@endforeach
                </div>
            @endif

            @if ($this->mode === 'unload' && $trucks)
                @foreach ($trucks as $tk)
                    <div class="ds-sx__here"><b>🚚 Truck to {{ $tk['to'] }} is here</b><span>{{ $tk['onTruck'] }} on truck</span></div>
                @endforeach
            @endif

            @if (! $status && $loadNext && $loadNext['stop'])
                @include('filament.partials.load-next', ['next' => $loadNext, 'dark' => true])
            @endif

            @if (! $status && ! $bypass && $cityTopUp)
                <div class="ds-sx__citytop" wire:key="citytop-{{ $cityTopUp['key'] }}">
                    <b>✦ Room for {{ $cityTopUp['room'] }} more boxes</b>
                    <span>{{ $cityTopUp['same'] ? 'Same way' : 'Next province' }}: <b>{{ $cityTopUp['city'] }}, {{ $cityTopUp['province'] }}</b> · {{ $cityTopUp['boxes'] }} {{ Str::plural('box', $cityTopUp['boxes']) }}{{ $cityTopUp['days'] ? ', '.$cityTopUp['days'].' '.Str::plural('day', $cityTopUp['days']).' old' : '' }}.@if ($cityTopUp['section']) In section <b>{{ $cityTopUp['section'] }}</b>.@endif</span>
                    <button type="button" class="ds-sa__primary" wire:click="cityTopUpAdd(@js($cityTopUp['key']))">Scan them now</button>
                    <button type="button" class="ds-sa__secondary" wire:click="cityTopUpSkip">No thanks</button>
                </div>
            @endif

            {{-- Part 78 (board 117): the unmanifested box was recorded --}}
            @if ($unmDone && ! $status)
                @php([$unmT, $unmM] = array_pad(explode('|', $unmDone, 2), 2, ''))
                <div class="ds-um__done" wire:key="umdone">
                    <b>{{ $unmT }}</b>
                    @if ($unmM !== '')<p class="ds-snap__mail">{{ $unmM }}</p>@endif
                </div>
            @endif

            @if ($which)
                @include('filament.partials.which-box', ['which' => $which, 'phone' => true, 'choose' => 'chooseBox', 'cancel' => 'skipBox'])
            @endif

            @if ($this->mode === 'pick')
                @php($allPicked = ($progress['total'] ?? 0) > 0 && ($progress['loaded'] ?? 0) >= $progress['total'])
                @php($nextGroup = collect($pickGroups)->first(fn ($g) => collect($g['boxes'])->contains(fn ($b) => ! $b['picked'] && ! $b['missing'])))
                @php($nextBox = $nextGroup ? collect($nextGroup['boxes'])->first(fn ($b) => ! $b['picked'] && ! $b['missing']) : null)
                @php($hereLeft = $nextGroup ? collect($nextGroup['boxes'])->filter(fn ($b) => ! $b['picked'] && ! $b['missing'])->count() : 0)
                @php($allLeft = max(0, ($progress['total'] ?? 0) - ($progress['loaded'] ?? 0)))
                {{-- board 55: the next box on the camera, a short message after each scan, the list in a pull-up sheet --}}
                @if ($nextBox)
                    <span class="ds-pk__next" wire:key="pk-next-{{ $nextBox['id'] }}">Next: {{ \Illuminate\Support\Str::before($nextGroup['name'], ' · ') }} · {{ $nextBox['code'] }}</span>
                @endif
                @if ($pickResult)
                    {{-- board 56: dark glass; Picked goes small after 4 s (📌 Keep holds it); yellow and red stay until OK or the next scan --}}
                    @php($tone = $pickResult['tone'])
                    <div class="ds-pk__msg" wire:key="pk-msg-{{ $pickSeq }}"
                         x-data="{ on: true, small: false, pinned: false, left: 4000, sticky: @js($tone !== 'ok') }"
                         x-init="window.dsResultSound && window.dsResultSound(@js($tone)); if (! sticky) { const t = setInterval(() => { if (pinned) return; left -= 250; if (left <= 0) { clearInterval(t); small = true; } }, 250); }">
                        <div @class(['ds-pk__toast', 'is-ok' => $tone === 'ok', 'is-warn' => $tone === 'warn', 'is-bad' => $tone === 'bad']) x-show="on && ! small" x-transition.opacity>
                            <span class="ds-pk__sign">{{ $tone === 'ok' ? '✓' : ($tone === 'bad' ? '✕' : '!') }}</span>
                            <span class="ds-pk__words"><b>{{ preg_replace('/^✕\s*/u', '', $pickResult['title']) }}</b><small>{{ $pickResult['code'] ? $pickResult['code'].' · ' : '' }}{{ $pickResult['why'] }}</small></span>
                            @if ($pickResult['undo'])
                                <button type="button" class="ds-pk__undo2" wire:click="undoPick({{ $pickResult['undo'] }})">↶ Undo</button>
                            @endif
                            @if ($tone !== 'ok')
                                <button type="button" class="ds-pk__ok" x-on:click="on = false">OK</button>
                            @endif
                        </div>
                        <div class="ds-pk__after" x-show="on && ! small">
                            <template x-if="! sticky && ! pinned"><span class="ds-pk__timer"><i x-bind:style="'width:' + (left / 40) + '%'"></i></span></template>
                            <small x-text="sticky ? 'Stays until the next scan or OK' : (pinned ? 'Kept on screen' : 'Goes small in 4 s')"></small>
                            <template x-if="! sticky"><button type="button" x-on:click="pinned = ! pinned" x-text="pinned ? 'Let it go' : '📌 Keep'"></button></template>
                        </div>
                        @if ($tone === 'ok')
                            <span class="ds-pk__last" x-show="on && small" x-cloak>
                                <b>Last: {{ $pickResult['code'] }} ✓</b>
                                @if ($pickResult['undo'])
                                    <button type="button" wire:click="undoPick({{ $pickResult['undo'] }})">↶ Undo</button>
                                @endif
                            </span>
                        @endif
                    </div>
                @endif
                <div class="ds-pk__sheet2" x-data="{ open: false }" x-bind:class="{ 'is-open': open }" wire:key="pk-sheet" wire:poll.6s.visible>
                    <button type="button" class="ds-pk__peek" x-on:click="open = ! open">
                        <span class="ds-sa__grab"></span>
                        <span class="ds-pk__peekrow">
                            <span>
                                @if ($allPicked)
                                    <b>✓ All {{ $progress['total'] }} boxes picked</b><small>Bring them to the truck</small>
                                @elseif ($nextGroup)
                                    <b>Next: {{ $nextGroup['name'] }}</b><small>{{ $hereLeft }} {{ \Illuminate\Support\Str::plural('box', $hereLeft) }} here · {{ $allLeft }} left in all</small>
                                @else
                                    <b>{{ $allLeft }} left</b><small>The rest are marked not found</small>
                                @endif
                            </span>
                            <em x-text="open ? 'Hide ˅' : 'List ˄'">List ˄</em>
                        </span>
                        <span class="ds-pk__bar"><i style="width: {{ ($progress['total'] ?? 0) ? round(($progress['loaded'] ?? 0) / $progress['total'] * 100) : 0 }}%"></i></span>
                    </button>
                    @if ($allPicked)
                        <button type="button" class="ds-sa__primary ds-pk__goload" wire:click="goLoad">Go to Load truck</button>
                    @endif
                    <div class="ds-pk__list" x-show="open" x-cloak>
                        @foreach ($pickGroups as $g)
                            <div class="ds-pk__group" wire:key="pg-{{ md5($g['name']) }}">
                                <span class="ds-pk__gh"><b><i style="background: {{ $g['color'] }}"></i>{{ $g['name'] }}</b><small @class(['is-done' => $g['done'] >= $g['total']])>{{ $g['done'] }} of {{ $g['total'] }}</small></span>
                                <span class="ds-pk__boxes">
                                    @foreach ($g['boxes'] as $b)
                                        @if ($b['picked'])
                                            <span @class(['ds-pk__box', 'is-picked', 'is-mine' => $b['byId'] === auth()->id()]) title="Picked by {{ $b['by'] }}">✓ {{ $b['code'] }}<small>{{ $b['byId'] === auth()->id() ? 'you' : $b['by'] }}</small></span>
                                        @elseif ($b['missing'])
                                            <span class="ds-pk__box is-missing" title="Not found by {{ $b['missBy'] }}">? {{ $b['code'] }}<small>not found</small></span>
                                        @else
                                            <button type="button" @class(['ds-pk__box', 'is-combo' => $b['combo']]) wire:click="notFound({{ $b['id'] }})" wire:confirm="Can't find {{ $b['code'] }} in its place? Mark it not found.">{{ $b['code'] }}@if ($b['combo'])<small>combo</small>@endif</button>
                                        @endif
                                    @endforeach
                                </span>
                            </div>
                        @endforeach
                        <small class="ds-pk__foot">Scan each box you take. Tap a box you cannot find to mark it not found. Every phone on this trip sees the same list.</small>
                    </div>
                </div>
            @elseif ($bypass)
                <div class="ds-sa__sheet is-warn" wire:key="bypass-{{ $bypass['code'] }}">
                    <span class="ds-sa__grab"></span>
                    @if ($bypass['need'] === 'office')
                        <p class="ds-sa__msg"><b>{{ $bypass['title'] }}: office only.</b> Ask the office to allow {{ $bypass['code'] }}. Keep the box aside until they answer.</p>
                        <button type="button" class="ds-sa__primary" wire:click="askOffice">Ask the office</button>
                    @else
                        <span class="ds-sa__hit"><span><small class="ds-ld__kicker">{{ $bypass['title'] }} · load anyway</small><strong>{{ $bypass['code'] }}</strong></span></span>
                        <p class="ds-sa__msg"><b>Why? (the office sees this)</b></p>
                        <div class="ds-sx__reasons">@foreach ($bypassReasons as $r)<button type="button" wire:click="bypassWith(@js($r))">{{ $r }}</button>@endforeach</div>
                    @endif
                    <button type="button" class="ds-sa__secondary" wire:click="cancelBypass">Cancel</button>
                </div>
            @elseif (($status === 'success' || $addPhoto) && $box)
                <div @class(['ds-sa__sheet', 'is-ok' => ! $addPhoto, 'is-warn' => $addPhoto]) wire:key="ok-{{ $invoiceId }}-{{ $sessionScans }}{{ $addPhoto ? '-later' : '' }}">
                    <span class="ds-sa__grab"></span>
                    @if ($addPhoto)
                        {{-- Part 78 (board 117): verified before, the phone hung: add the photo now --}}
                        <div class="ds-sa__hit ds-ap">
                            <span class="ds-sa__mark is-warn">↺</span>
                            <span><strong>{{ $box->invoice }}</strong><small>{{ $message }}</small></span>
                        </div>
                        <p class="ds-ap__note">{{ $shots->isEmpty() ? 'No photo yet for this box.' : $shots->count().' '.\Illuminate\Support\Str::plural('photo', $shots->count()).' already.' }} Add one now: saved as the Unload photo, marked “added later”. Not counted again.</p>
                    @else
                    <div class="ds-sa__hit">
                        <span class="ds-sa__mark is-ok"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="3" stroke-linecap="round" stroke-linejoin="round"><path d="m5 12.5 4.5 4.5L19 7.5"/></svg></span>
                        <span><strong>{{ $box->invoice }}</strong><small>{{ $def['ok'] }}@if (preg_match('/ · (\d+) of (\d+)/', (string) $message, $sameM)) <b class="ds-which__of">{{ $sameM[1] }} of {{ $sameM[2] }} with this number</b>@endif</small></span>
                        @if ($boxSize && $boxSize['space'] != 1)<em class="ds-sa__size">{{ $boxSize['name'] }} · takes {{ \App\Support\BoxSizes::fmt($boxSize['space']) }} space</em>@elseif ($box->boxtype)<em>{{ $box->boxtype }}</em>@endif
                    </div>
                    @endif
                    @if ($this->mode === 'count')<p class="ds-sa__msg">{{ $message }}</p>@endif
                    @if (\App\Support\Chat\Chats::ready())
                        <a href="{{ \App\Filament\Scan\Pages\Chat::getUrl(['box' => $box->invoice]) }}" class="ds-sa__boxchat">💬 Chat tungkol sa box na ito</a>
                    @endif
                    @if ($route)
                        <div @class(['ds-sx__tile', 'is-truck' => ($route['kind'] ?? '') === 'truck']) style="--sx: {{ $route['color'] ?? '#1d6fb8' }}">
                            <small>{{ match ($route['kind'] ?? '') { 'truck' => 'Carry this box to', 'wrong' => 'Careful', default => 'Put this box in' } }}</small>
                            <strong @class([\App\Support\Boxes\Sections::codeSize(($route['kind'] ?? '') === 'truck' ? 'TR' : ($route['code'] ?? ''))])>{{ ($route['kind'] ?? '') === 'truck' ? 'TRUCK' : $route['code'] }}</strong>
                            <span>{{ ($route['kind'] ?? '') === 'truck' ? $route['name'].(! empty($route['plate']) ? ' · '.$route['plate'] : '') : $route['name'] }}</span>
                            @if (($route['kind'] ?? '') === 'truck')<em>✓ Already loaded on trip {{ $route['trip'] }}. No need to scan it again.</em>@endif
                            @if (! empty($route['why']))<em>{{ $route['why'] }}</em>@endif
                            {{-- Part 89 (board 124), shown on the phone too (Part 120b): which lane of the section --}}
                            @if (($route['kind'] ?? '') !== 'truck' && ! empty($route['lane']))<em style="font-weight: 900">{{ $route['lane'] === 'combo' ? '🟧 COMBO LANE' : '🟦 SINGLE LANE' }}</em>@endif
                            @if (! empty($route['pending']))<em>Then scan the QR on section {{ $route['code'] }}.</em>@endif
                            @if (! empty($route['spot']) && $route['spot'] !== 'skip')<em>✓ Spot {{ $route['spot'] }}</em>@elseif (($route['spot'] ?? null) === 'skip')<em>No spot · in section {{ $route['code'] }}</em>@endif
                        </div>
                        @if (! empty($route['spots']) && empty($route['spot']))
                            <span class="ds-sx__spoth">Spot? scan its QR, tap one, or skip</span>
                            <span class="ds-sx__spots">@foreach ($route['spots'] as $sp)<button type="button" wire:click="setSpot({{ $sp['id'] }})">{{ $sp['code'] }}</button>@endforeach</span>
                            <button type="button" class="ds-sx__skip" wire:click="setSpot">Skip · just section {{ $route['code'] }}</button>
                        @endif
                        @if (($route['kind'] ?? '') === 'truck')
                            <button type="button" class="ds-sx__link" wire:click="putInSection">Put in section instead</button>
                        @endif
                    @endif
                    @if ($hubTrip)
                        <div @class(['ds-ws__trip', 'is-new' => $hubTrip['kind'] === 'new', 'is-anyway' => $hubTrip['kind'] === 'anyway'])>
                            <small>{{ $hubTrip['kind'] === 'new' ? 'Trip full · goes on a new trip' : 'Goes on trip' }}</small>
                            <b class="ds-ws__to">→ {{ $hubTrip['trip'] }}</b>
                            <small>{{ $hubTrip['why'] }}</small>
                            @if ($hubTrip['kind'] === 'new' && ! empty($hubTrip['full']))
                                <button type="button" wire:click="hubAnyway" wire:loading.attr="disabled">Add anyway to {{ $hubTrip['full']['number'] }}</button>
                            @endif
                        </div>
                    @endif
                    @if ($setInfo)
                        <div @class(['ds-sx__set', 'is-'.$setInfo['kind']])>
                            <span><b>{{ $setInfo['name'] }}</b> · box {{ $setInfo['n'] }} of {{ $setInfo['of'] }}</span>
                            <span class="ds-sx__dots">@for ($i = 1; $i <= min(12, $setInfo['of']); $i++)<i @class(['is-on' => $i <= $setInfo['n']])></i>@endfor</span>
                            <small>{{ $setInfo['text'] }}</small>
                            @if (! empty($setInfo['rows']))
                                <ul class="ds-sx__setrows">@foreach ($setInfo['rows'] as $sr)<li><span>{{ $sr['i'] }}</span>{{ $sr['t'] }}</li>@endforeach</ul>
                            @endif
                            @foreach ($setInfo['add'] ?? [] as $sa)
                                <button type="button" class="ds-sx__setadd" wire:click="addSetBox({{ $sa['id'] }})">Bring {{ $sa['invoice'] }} from section {{ $sa['section'] ?? '?' }} · add to truck</button>
                            @endforeach
                        </div>
                    @endif
                    @if ($spot)
                        <div @class(['ds-ld__spot', 'is-'.$spot['zone'], 'is-sea' => ! empty($spot['hub'])])><strong>{{ ! empty($spot['hub']) ? 'Put at the '.mb_strtoupper(\App\Models\Maps\TripStop::ZONES[$spot['zone']] ?? $spot['zone']) : (\App\Models\Maps\TripStop::ZONES[$spot['zone']] ?? '') }}</strong><span>{{ ! empty($spot['hub']) ? $spot['hub'].' (stop '.$spot['stop'].')' : 'Stop '.$spot['stop'] }} · {{ ['front' => 'deep inside, next to the cab', 'middle' => 'in the middle', 'back' => 'near the door'][$spot['zone']] ?? '' }}</span></div>
                    @endif
                    <div class="ds-sa__who">
                        <span>{{ mb_strtoupper(mb_substr($box->receiver_name ?? '?', 0, 2)) }}</span>
                        <span><strong>{{ \Illuminate\Support\Str::title($box->receiver_name) }}</strong><small>{{ collect([$box->receiver_barangay, $box->receiver_city, $this->mode === 'unload' ? $box->receiver_province : null])->filter()->map(fn ($p) => \Illuminate\Support\Str::title($p))->join(', ') }}</small></span>
                    </div>
                    @if ($this->mode === 'unload' && ! $addPhoto && \App\Support\Boxes\LabelChecks::ready())
                        @if ($labelOpen)
                            <div class="ds-lc" wire:key="lc-{{ $invoiceId }}">
                                <b>What is different on the box?</b>
                                <small>System says: {{ \Illuminate\Support\Str::title($box->receiver_name) }} · {{ collect([$box->receiver_city, $box->receiver_province])->filter()->map(fn ($p) => \Illuminate\Support\Str::title($p))->join(', ') ?: 'no city' }}</small>
                                <span class="ds-lc__kinds">
                                    @foreach (\App\Models\Boxes\BoxLabelCheck::KINDS as $k => $l)
                                        <button type="button" wire:click="setLabelKind('{{ $k }}')" @class(['is-on' => $labelKind === $k])>{{ $l }}</button>
                                    @endforeach
                                </span>
                                @if ($labelKind !== 'place')
                                    <input type="text" wire:model="labelName" placeholder="Name on the box" aria-label="Name on the box">
                                    @error('labelName')<small class="ds-lc__err">{{ $message }}</small>@enderror
                                @endif
                                @if ($labelKind !== 'name')
                                    <span class="ds-lc__two"><input type="text" wire:model="labelCity" placeholder="City on the box" aria-label="City on the box"><input type="text" wire:model="labelProvince" placeholder="Province on the box" aria-label="Province on the box"></span>
                                    @error('labelCity')<small class="ds-lc__err">{{ $message }}</small>@enderror
                                @endif
                                <small class="ds-lc__hint">Take a photo of the label with the photo buttons below{{ $this->photoRequired() ? ' (required)' : ' (optional)' }}.</small>
                                <button type="button" class="ds-sa__primary ds-lc__go" wire:click="saveLabel">Put in Check address</button>
                                <button type="button" class="ds-lc__cancel" wire:click="cancelLabel">Cancel</button>
                            </div>
                        @elseif ($labelSent)
                            <p class="ds-lc__sent">✓ Office told: the label on this box is different.</p>
                        @else
                            <button type="button" class="ds-lc__open" wire:click="openLabel">Box says different</button>
                        @endif
                    @endif
                    {{-- Part 66: put on hold from the phone --}}
                    @if (\App\Support\Boxes\Holds::ready() && in_array($this->mode, ['unload', 'ship_receive', 'truck_receive'], true) && $status === 'success')
                        @if ($holdOpen)
                            <div class="ds-lc ds-hd" wire:key="hd-{{ $invoiceId }}">
                                <b>⏸ Put on hold</b>
                                <small>Customer or office asked. All boxes of this customer go on hold.</small>
                                <span class="ds-hd__types">
                                    @foreach ($this->holdTypes() as $t)
                                        <button type="button" wire:click="$set('holdType', {{ $t->id }})" @class(['is-on' => $holdType === $t->id])>{{ $t->issue_type }}</button>
                                    @endforeach
                                </span>
                                @error('holdType')<small class="ds-lc__err">{{ $message }}</small>@enderror
                                <label class="ds-hd__row"><span>Until</span><input type="date" wire:model="holdUntil" min="{{ now()->toDateString() }}" aria-label="Until"><small>empty: until released</small></label>
                                {{-- Part 73 (board 110): the same big camera as Unload; one photo at a time, up to 5 --}}
                                @if ($holdPhotos)
                                    <span class="ds-hd__shots">
                                        @foreach ($holdPhotos as $i => $hp)
                                            <span class="ds-hd__shot" wire:key="hp-{{ $i }}">@if (method_exists($hp, 'temporaryUrl'))<img src="{{ $hp->temporaryUrl() }}" alt="Hold photo {{ $i + 1 }}">@endif<button type="button" wire:click="removeHoldPhoto({{ $i }})" aria-label="Remove photo {{ $i + 1 }}">✕</button></span>
                                        @endforeach
                                    </span>
                                @endif
                                <div x-data="{ busy: false,
                                        async take() {
                                            if (this.busy) return;
                                            if (! window.dsTakePhoto) { this.$refs.file.value = ''; return this.$refs.file.click(); }
                                            this.busy = true;
                                            const f = await window.dsTakePhoto({ title: @js(($box->invoice ?? '').' · Hold · '.(count($holdPhotos) + 1).' of 5'), count: {{ count($holdPhotos) }}, auto: {{ (int) \App\Models\AppSetting::get('photos.auto_use', 3) }}, blurLimit: {{ (int) \App\Models\AppSetting::get('photos.blur_limit', 60) }} });
                                            if (! f) { this.busy = false; return; }
                                            const out = window.dsShrinkPhoto ? await window.dsShrinkPhoto(f) : f;
                                            $wire.upload('holdShot', out, () => $wire.addHoldShot().then(() => { this.busy = false }), () => { this.busy = false });
                                        } }">
                                    <input type="file" accept="image/*" capture="environment" x-ref="file" class="hidden" x-on:change="const f = $event.target.files[0]; if (f) { busy = true; $wire.upload('holdShot', f, () => $wire.addHoldShot().then(() => { busy = false }), () => { busy = false }) }">
                                    @if (count($holdPhotos) < 5)
                                        <button type="button" class="ds-hd__cam" x-on:click="take()" x-bind:disabled="busy"><span x-show="! busy">📷 Take photo ({{ count($holdPhotos) }}/5)</span><span x-show="busy" x-cloak>Uploading…</span></button>
                                        <small class="ds-hd__camtip">Big camera, same as Unload · tap to focus</small>
                                    @endif
                                </div>
                                @error('holdPhotos')<small class="ds-lc__err">{{ $message }}</small>@enderror
                                <input type="text" wire:model="holdNote" placeholder="Note · e.g. back on Dec 20" aria-label="Note">
                                <button type="button" class="ds-sa__primary ds-lc__go" wire:click="saveHold" wire:target="saveHold,holdPhotos" wire:loading.attr="disabled">Save · put on hold</button>
                                <button type="button" class="ds-lc__cancel" wire:click="cancelHold">Cancel</button>
                            </div>
                        @elseif (! \App\Support\Boxes\Holds::of($invoiceId) && $this->holdTypes()->isNotEmpty() && ! $labelOpen)
                            <button type="button" class="ds-lc__open ds-hd__open" wire:click="openHold">⏸ Put on hold</button>
                        @endif
                    @endif
                    @if ($needPhoto)
                        <p @class(['ds-lc__need', 'is-nag' => $photoNag > 0]) wire:key="need-{{ $photoNag }}">📷 A photo of this box is required. Take one, then scan the next box.</p>
                    @endif

                    @if ($this->photosOn())
                        @php($ci = max(0, (int) array_search($condition ?? 'good', $condOrder, true)))
                        <div class="ds-sa__seg" role="group" aria-label="How does the box look?">
                            <span class="ds-sa__segthumb is-{{ $condition ?? 'good' }}" style="left: calc(4px + {{ $ci }} * (100% - 8px) / 4)"></span>
                            @foreach ($conditions as $key => $label)
                                <button type="button" wire:click="setCondition('{{ $key }}')" @class(['is-on' => ($condition ?? 'good') === $key]) aria-pressed="{{ ($condition ?? 'good') === $key ? 'true' : 'false' }}"><i class="is-{{ $key }}"></i>{{ $label }}</button>
                            @endforeach
                        </div>
                        @if (in_array($condition, ['damaged', 'wet', 'open'], true))
                            <input type="text" class="ds-sa__note-in" wire:model.blur="note" maxlength="250" placeholder="What is wrong? (optional)" aria-label="What is wrong?">
                        @endif

                        <div class="ds-sa__photos ds-snap" wire:ignore data-ds-gallery
                             x-data="{ rendered: @js($shots->pluck('id')->all()), inv: {{ (int) $box->id }}, code: @js($box->invoice), busy: false, msg: null,
                                mine() { return window.dsPhotos ? window.dsPhotos.of(this.inv).filter((i) => ! this.rendered.includes(i.serverId)) : [] },
                                info() { return { invoiceId: this.inv, code: this.code, condition: $wire.condition, note: $wire.note, url: @js(route('scan.box-photo')) } },
                                async here() {
                                    if (this.busy) return; this.busy = true; this.msg = null;
                                    // Part 72 (board 108): the big camera over everything; the photo is taken only on the white button
                                    if (! window.dsPhotoCam) { this.busy = false; return this.app(); }
                                    const cond = { good: 'Good', damaged: 'Damaged', wet: 'Wet', open: 'Open' }[$wire.condition] || '';
                                    for (;;) {
                                        const f = await window.dsPhotoCam.open({ title: this.code + (cond ? ' · ' + cond : ''), count: this.mine().length + this.rendered.length });
                                        if (! f) { this.msg = 'Not saved. Tap Take photo again.'; break; }
                                        // Board 68: the photo big first · sharpness check · Retake or Use photo (used by itself only when sharp)
                                        const said = window.dsPhotoCheck ? await window.dsPhotoCheck(f, { auto: {{ (int) \App\Models\AppSetting::get('photos.auto_use', 3) }}, sharp: true, blurLimit: {{ (int) \App\Models\AppSetting::get('photos.blur_limit', 60) }} }) : 'use';
                                        if (said === 'use') { window.dsPhotos.add(f, this.info()); $wire.photoQueued(this.inv); break; }
                                    }
                                    this.busy = false;
                                },
                                app() { window.dispatchEvent(new CustomEvent('ds-scanner', { detail: { release: true } })); this.$refs.file.value = ''; this.$refs.file.click() },
                                picked(e) { const f = e.target.files[0]; if (f) { window.dsPhotos.add(f, this.info()); $wire.photoQueued(this.inv) } } }">
                            <input type="file" accept="image/*" capture="environment" x-ref="file" class="hidden" x-on:change="picked($event)">
                            @foreach ($shots as $shot)
                                <span class="ds-sa__shot" data-ds-photo="{{ $shot->url() }}"><img src="{{ $shot->url() }}" alt="Photo {{ $loop->iteration }}"><b class="is-done">✓</b></span>
                            @endforeach
                            <template x-for="it in mine()" :key="it.id">
                                <span class="ds-sa__shot" x-bind:data-ds-photo="it.failed ? null : it.thumb" x-on:click="it.failed && window.dsPhotos.retry(it)"><img :src="it.thumb" alt="Photo"><b :class="{ 'is-done': it.done, 'is-bad': it.failed }" x-text="it.failed ? 'Retry' : (it.done ? '✓' : it.p + '%')"></b></span>
                            </template>
                            <button type="button" class="ds-snap__here" x-on:click="here()" x-bind:disabled="busy">📷 Take photo</button>
                            <button type="button" class="ds-snap__app" x-on:click="app()">Camera app<small>close-up</small></button>
                            <p class="ds-snap__note" x-text="msg || (mine().length ? 'Uploads in the back. You can scan the next box now.' : (['damaged', 'wet', 'open'].includes($wire.condition) ? 'Damaged: take a photo. Camera app for a close-up with flash.' : (@js((bool) $needPhoto) ? 'Photo required · Take photo opens the big camera: aim, tap to focus, then the white button. More photos are fine.' : 'Photo optional · Take photo opens the big camera: aim, tap to focus, then the white button.')))"></p>

                        </div>
                        {{-- Part 72: a photo that is not Good made an Invoice issue --}}
                        <span class="hidden" x-data x-on:ds-photo-issue.window="$wire.$refresh()"></span>
                            @if (\App\Support\Boxes\DamageIssues::ready() && ($madeIssue = \App\Models\Invoiceissue::where('invoice_id', $box->id)->where('source', 'like', 'scan:%')->where('created_at', '>=', now()->subDay())->latest('id')->first()))
                                <p class="ds-snap__issue">→ Invoice issue made · {{ $madeIssue->boxissue?->issue_type ?? 'issue' }} · the office is told</p>
                                {{-- Part 75 (board 112): the damage email to the consolidator --}}
                                @if ($mailLine = \App\Support\Mail\DamageEmails::pendingFor($box->id))
                                    <p class="ds-snap__mail">{{ $mailLine }}<small>Photos you add now go in the same email.</small></p>
                                @endif
                            @endif
                    @endif
                    <button type="button" @class(['ds-sa__primary', 'is-light' => $this->photosOn() && ! $needPhoto]) wire:click="dismiss">{{ $needPhoto ? 'Take a photo first' : 'Scan next box' }}</button>
                </div>
            @elseif ($status === 'success' && $route)
                <div class="ds-sa__sheet is-ok" wire:key="placed-{{ $sessionScans }}">
                    <span class="ds-sa__grab"></span>
                    <div class="ds-sx__tile" style="--sx: {{ $route['color'] ?? '#1d6fb8' }}"><small>Saved in</small><strong>{{ $route['code'] }}</strong><span>{{ $route['name'] }}</span></div>
                    <p class="ds-sa__msg">{{ $message }}</p>
                    <button type="button" class="ds-sa__primary" wire:click="dismiss">Scan next box</button>
                </div>
            @elseif ($status === 'warning' && $wrongHub)
                <div class="ds-sa__sheet is-bad" wire:key="wronghub-{{ $sessionScans }}-{{ $wrongHub['code'] }}">
                    <span class="ds-sa__grab"></span>
                    <div class="ds-sa__hit is-shake">
                        <span class="ds-sa__mark is-bad">⛔</span>
                        <span><small class="ds-ld__kicker">{{ ['city' => 'Other city', 'wh' => 'Not for '.($wrongHub['trip'] ?? ''), 'full' => 'Truck full', 'hub' => 'Not for this trip'][$wrongHub['kind'] ?? ''] ?? 'Wrong hub' }}</small><strong>{{ ($wrongHub['kind'] ?? null) === 'full' ? $wrongHub['code'].' does not fit' : $wrongHub['code'].' is for '.$wrongHub['for'] }}</strong></span>
                    </div>
                    @if (($wrongHub['kind'] ?? null) === 'full')
                        <p class="ds-sa__msg">{{ $wrongHub['for'] }}. This box takes {{ $wrongHub['space'] }} space: it waits for the next {{ $wrongHub['province'] }} trip. Put it back{{ $wrongHub['section'] !== '—' ? ' in section '.$wrongHub['section'] : '' }}.</p>
                        <button type="button" class="ds-sa__primary" wire:click="dismiss">OK, put it back</button>
                        <button type="button" class="ds-sa__secondary" wire:click="loadAnyway">It still fits · load anyway</button>
                    @elseif (($wrongHub['kind'] ?? null) === 'wh')
                        <p class="ds-sa__msg">{{ $wrongHub['for'] }} is delivered from {{ $wrongHub['home'] }}. Not loaded: it stays here{{ $wrongHub['section'] !== '—' ? ', section '.$wrongHub['section'] : '' }}.</p>
                        <button type="button" class="ds-sa__primary" wire:click="dismiss">OK, put it back</button>
                        <button type="button" class="ds-sa__secondary" wire:click="loadAnyway">The office says load it</button>
                    @elseif (($wrongHub['kind'] ?? null) === 'hub')
                        <p class="ds-sa__msg">{{ $wrongHub['for'] }} goes {{ str_contains($wrongHub['home'], 'own trucks') ? 'with '.$wrongHub['home'] : 'to '.$wrongHub['home'] }}. Not loaded on {{ $wrongHub['trip'] }}: put it back{{ $wrongHub['section'] !== '—' ? ' in section '.$wrongHub['section'] : '' }}.</p>
                        <button type="button" class="ds-sa__primary" wire:click="dismiss">OK, put it back</button>
                        <button type="button" class="ds-sa__secondary" wire:click="loadAnyway">Deliver it on this trip anyway</button>
                    @elseif (($wrongHub['kind'] ?? null) === 'city')
                        <p class="ds-sa__msg">This trip goes to {{ $wrongHub['trip'] }}. Not loaded. Put it back in section {{ $wrongHub['section'] }}; it goes on a trip to its own city.</p>
                        <button type="button" class="ds-sa__primary" wire:click="dismiss">OK, put it back</button>
                        <button type="button" class="ds-sa__secondary" wire:click="loadAnyway">Add it to this trip anyway</button>
                    @else
                    <p class="ds-sa__msg">This trip goes to {{ $wrongHub['trip'] }}. Not loaded. Put it back in section {{ $wrongHub['section'] }} and tell the office.</p>
                    <button type="button" class="ds-sa__primary" wire:click="dismiss">OK, put it back</button>
                    <button type="button" class="ds-sa__secondary" wire:click="loadAnyway">The office says load it</button>
                    @endif
                </div>
            @elseif ($status === 'warning' && $early)
                <div class="ds-sa__sheet is-warn" wire:key="early-{{ $sessionScans }}-{{ $early['code'] }}">
                    <span class="ds-sa__grab"></span>
                    <div class="ds-sa__hit">
                        <span class="ds-sa__mark is-warn">!</span>
                        <span><small class="ds-ld__kicker">Too early</small><strong>{{ $early['code'] }} is for stop {{ $early['stop'] }}{{ $early['place'] ? ' ('.$early['place'].')' : '' }}</strong></span>
                    </div>
                    <p class="ds-sa__msg">It's delivered earlier, so it goes in later, {{ $early['zone'] === 'back' ? 'at the door' : 'in the middle' }}. Put it aside and load stop {{ $early['nextStop'] }} now.</p>
                    <button type="button" class="ds-sa__primary" wire:click="dismiss">OK, put aside</button>
                    <button type="button" class="ds-sa__secondary" wire:click="loadAnyway">Load it anyway</button>
                </div>
            @elseif ($status === 'warning')
                <div class="ds-sa__sheet is-warn" wire:key="warn-{{ $sessionScans }}-{{ md5($message) }}">
                    <span class="ds-sa__grab"></span>
                    <div class="ds-sa__hit">
                        <span class="ds-sa__mark is-warn">!</span>
                        <span><strong>{{ $box?->invoice ?? 'Check this box' }}</strong><small>{{ $message }}</small></span>
                    </div>
                    <button type="button" class="ds-sa__secondary" wire:click="dismiss">OK, scan next</button>
                </div>
            @elseif ($status === 'danger')
                <div class="ds-sa__sheet is-bad" wire:key="bad-{{ $sessionScans }}-{{ md5($message) }}">
                    <span class="ds-sa__grab"></span>
                    <div class="ds-sa__hit is-shake">
                        <span class="ds-sa__mark is-bad"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="3" stroke-linecap="round"><path d="M6 6l12 12M18 6 6 18"/></svg></span>
                        <span><strong>{{ $missing ?? $box?->invoice ?? 'Wrong box' }}</strong><small>Not on this {{ $def['kind'] }}</small></span>
                    </div>
                    <p class="ds-sa__msg">{{ $message }}</p>
                    @if ($missing && $this->mode === 'unload')
                        {{-- Part 78 (board 117): big camera + note; the email goes to the container's consolidator --}}
                        @if (! $unmOpen)
                            <button type="button" class="ds-sa__primary" wire:click="openUnm">📦 Record as unmanifested</button>
                        @else
                            @php($unmCon = ($unmC = \App\Models\Container::query()->find($this->choice)) && $unmC->consolidator_id ? \App\Models\Consolidator::whereKey($unmC->consolidator_id)->value('company_name') : null)
                            <div class="ds-lc ds-hd ds-um" wire:key="um-{{ $missing }}">
                                <b>Unmanifested box {{ $missing }}</b>
                                <small>{{ $unmC?->container_no }}{{ $unmCon ? ' · email goes to '.$unmCon.' (the container\'s consolidator)' : ' · no consolidator on this container: recorded, no email' }}</small>
                                @if ($unmPhotos)
                                    <span class="ds-hd__shots">
                                        @foreach ($unmPhotos as $i => $up)
                                            <span class="ds-hd__shot" wire:key="up-{{ $i }}">@if (method_exists($up, 'temporaryUrl'))<img src="{{ $up->temporaryUrl() }}" alt="Photo {{ $i + 1 }}">@endif<button type="button" wire:click="removeUnmPhoto({{ $i }})" aria-label="Remove photo {{ $i + 1 }}">✕</button></span>
                                        @endforeach
                                    </span>
                                @endif
                                <div x-data="{ busy: false,
                                        async take() {
                                            if (this.busy) return;
                                            if (! window.dsTakePhoto) { this.$refs.file.value = ''; return this.$refs.file.click(); }
                                            this.busy = true;
                                            const f = await window.dsTakePhoto({ title: @js($missing.' · Unmanifested · '.(count($unmPhotos) + 1)), note: 'The label first, then the box', count: {{ count($unmPhotos) }}, auto: {{ (int) \App\Models\AppSetting::get('photos.auto_use', 3) }}, blurLimit: {{ (int) \App\Models\AppSetting::get('photos.blur_limit', 60) }} });
                                            if (! f) { this.busy = false; return; }
                                            const out = window.dsShrinkPhoto ? await window.dsShrinkPhoto(f) : f;
                                            $wire.upload('unmShot', out, () => $wire.addUnmShot().then(() => { this.busy = false }), () => { this.busy = false });
                                        } }">
                                    <input type="file" accept="image/*" capture="environment" x-ref="file" class="hidden" x-on:change="const f = $event.target.files[0]; if (f) { busy = true; $wire.upload('unmShot', f, () => $wire.addUnmShot().then(() => { busy = false }), () => { busy = false }) }">
                                    @if (count($unmPhotos) < 8)
                                        <button type="button" class="ds-hd__cam" x-on:click="take()" x-bind:disabled="busy"><span x-show="! busy">📷 Take photo ({{ count($unmPhotos) }})</span><span x-show="busy" x-cloak>Uploading…</span></button>
                                        <small class="ds-hd__camtip">Big camera · photo of the label first</small>
                                    @endif
                                </div>
                                @error('unmPhotos')<small class="ds-lc__err">{{ $message }}</small>@enderror
                                <textarea wire:model="unmNote" rows="2" maxlength="500" placeholder="Note · e.g. label torn, no sticker" aria-label="Note"></textarea>
                                <button type="button" class="ds-sa__primary ds-lc__go" wire:click="saveUnm" wire:loading.attr="disabled" wire:target="saveUnm">Save</button>
                            </div>
                        @endif
                    @endif
                    <button type="button" class="ds-sa__secondary" wire:click="dismiss">Keep it aside, scan next</button>
                </div>
            @endif
        </section>
    @endif

    {{-- ============================== done ============================== --}}
    @if ($screen === 'done' && $def)
        <section class="ds-sa__screen ds-sa__done" wire:key="done">
            <span class="ds-sa__ring is-big">
                <svg viewBox="0 0 110 110"><circle cx="55" cy="55" r="48" class="is-track"/><circle cx="55" cy="55" r="48" class="is-fill is-ok" style="stroke-dasharray: 302; stroke-dashoffset: {{ $ring($progress['loaded'] ?? 0, $progress['total'] ?? 0, 302) }}"/></svg>
                <span><i><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.6" stroke-linecap="round" stroke-linejoin="round"><path d="m5 12.5 4.5 4.5L19 7.5"/></svg></i></span>
            </span>
            @php($complete = ($progress['total'] ?? 0) > 0 && ($progress['loaded'] ?? 0) >= $progress['total'])
            <h2>{{ $complete ? $def['done'] : ($progress['loaded'] ?? 0).' of '.($progress['total'] ?? 0).' scanned' }}</h2>
            <p>{{ $target['name'] ?? '' }}{{ ! empty($target['sub']) ? ' · '.$target['sub'] : '' }}</p>
            <div class="ds-sa__totals">
                <span><strong>{{ $sessionScans }}</strong><small>scanned now</small></span>
                <span><strong>{{ $today['photos'] }}</strong><small>photos today</small></span>
                <span><strong class="is-bad">{{ $today['problems'] }}</strong><small>problems today</small></span>
            </div>
            <p class="ds-sa__note">{{ $complete ? 'Everything on this '.$def['kind'].' is scanned. The office sees it right away.' : 'You can come back and finish later; every scan is already saved.' }}</p>
            @if ($topUp && $topUp['room'] >= 1)
                <div class="ds-sx__topup">
                    <strong>Room for about {{ \App\Support\BoxSizes::fmt($topUp['room']) }} more on the truck</strong>
                    @forelse ($topUp['boxes'] as $tb)
                        <div class="ds-sx__toprow" wire:key="tu-{{ $tb['id'] }}">
                            <span><b>{{ $tb['invoice'] }} · {{ $tb['name'] }}</b><small>{{ $tb['place'] }}{{ $tb['section'] ? ' · section '.$tb['section'] : '' }}{{ $tb['space'] != 1 ? ' · takes '.\App\Support\BoxSizes::fmt($tb['space']) : '' }}</small></span>
                            <button type="button" wire:click="topUpAdd({{ $tb['id'] }})">Add</button>
                        </div>
                    @empty
                        <small>No waiting boxes for these provinces.</small>
                    @endforelse
                    <small>Waiting boxes for the same provinces, oldest and priority first. Add one, then scan it onto the truck.</small>
                </div>
            @endif
            @if ($receiveResult)
                <div class="ds-sx__open">
                    <strong>{{ $receiveResult['got'] }} of {{ $receiveResult['of'] }} boxes received</strong>
                    @if (count($receiveResult['missing']))
                        <span>{{ $receiveResult['of'] - $receiveResult['got'] }} not scanned:</span>
                        @foreach ($receiveResult['missing'] as $rm)
                            <span class="ds-sx__miss"><span>{{ $rm['code'] }} <small>{{ $rm['sub'] }}</small></span></span>
                        @endforeach
                        <small>Look in the truck once more. Found it? Keep scanning.</small>
                    @else
                        <span>✓ Every box arrived.</span>
                    @endif
                    @if ($receiveResult['finished'])
                        <span>✓ Receiving finished.</span>
                    @else
                        <button type="button" class="ds-sa__secondary" wire:click="finishReceiving" wire:confirm="Finish receiving? Boxes not scanned get a Missing box issue each.">Finish receiving{{ ! empty($receiveResult['next']) ? ' · pass on to '.$receiveResult['next'] : '' }}</button>
                    @endif
                </div>
            @endif
            @if ($countResult)
                <div class="ds-sx__open">
                    <strong>{{ isset($countResult['title']) ? $countResult['code'].' · '.$countResult['title'] : 'Section '.$countResult['code'] }}: {{ $countResult['found'] }} found{{ $countResult['moved'] ? ' · '.$countResult['moved'].' moved in' : '' }}</strong>
                    @if (! empty($countResult['needs']))
                        <span>{{ count($countResult['needs']) }} saved for the office: {{ collect($countResult['needs'])->take(6)->map(fn ($n) => $n['code'].' ('.$n['kind'].')')->join(', ') }}{{ count($countResult['needs']) > 6 ? '…' : '' }}</span>
                    @endif
                    @if (count($countResult['missing']))
                        <span>{{ count($countResult['missing']) }} missing: {{ implode(', ', array_slice($countResult['missing'], 0, 12)) }}{{ count($countResult['missing']) > 12 ? '…' : '' }}</span>
                    @else
                        <span>✓ Nothing missing.</span>
                    @endif
                    <button type="button" class="ds-sa__secondary" wire:click="closeCount" wire:confirm="Close the count{{ isset($countResult['title']) ? '' : ' of section '.$countResult['code'] }}?">Close the count</button>
                </div>
            @endif
            @php($sameSets = collect($openSets)->filter(fn ($o) => count($o['missing']))->values())
            @php($otherSets = collect($openSets)->filter(fn ($o) => count($o['other'] ?? []))->values())
            @if ($sameSets->isNotEmpty())
                @if ($noReason)<p class="ds-sx__stop">⚠ {{ $noReason }} {{ $noReason === 1 ? 'customer has' : 'customers have' }} boxes left behind. You can still go: the office is told when the container is sealed.</p>@endif
                <div class="ds-sx__open">
                    <strong>{{ $sameSets->count() }} {{ $sameSets->count() === 1 ? 'customer is' : 'customers are' }} missing boxes</strong>
                    @foreach ($sameSets as $os)
                        <div class="ds-sx__openrow" wire:key="os-{{ $os['key'] }}">
                            <span><b>{{ $os['name'] }}</b> · {{ $os['have'] }} of {{ $os['of'] }} on the truck</span>
                            @foreach ($os['missing'] as $mb)
                                <span class="ds-sx__miss"><span>{{ $mb['invoice'] }} <small>{{ $mb['where'] }}</small></span>
                                    <span class="ds-sx__why">@foreach ($splitReasons as $rk => $rl)<button type="button" wire:click="splitReason({{ $mb['id'] }}, '{{ $rk }}')" @class(['is-on' => $mb['reason'] === $rk])>{{ $rl }}</button>@endforeach</span>
                                </span>
                            @endforeach
                        </div>
                    @endforeach
                    <small>Find the boxes, or pick why each one stays behind. The office sees it on the trip.</small>
                </div>
            @endif
            {{-- Part 103 (board 139): another batch: info only, no reason needed --}}
            @foreach ($otherSets as $os)
                <p wire:key="oth-{{ $os['key'] }}" style="margin: .4rem 0 0; padding: .6rem .8rem; border-radius: .9rem; background: rgb(29 111 184 / .18); font-size: .9rem">ℹ <b>{{ $os['name'] }}</b>: {{ collect($os['other'])->pluck('invoice')->implode(', ') }} · other batch{{ collect($os['other'])->pluck('container')->filter()->unique()->isNotEmpty() ? ' ('.collect($os['other'])->pluck('container')->filter()->unique()->implode(', ').')' : '' }}. No reason needed.</p>
            @endforeach
            <button type="button" class="ds-sa__primary" wire:click="pick({{ $choice }})">Keep scanning</button>
            <button type="button" class="ds-sa__secondary" wire:click="home">Back to start</button>
        </section>
    @endif
</div>
<x-filament-actions::modals />
</x-filament-panels::page>
DISPATCH_FILE_END_21

# ---------------------------------------------------------------- resources/views/filament/scan/icon.blade.php
mkdir -p 'resources/views/filament/scan'
cat > 'resources/views/filament/scan/icon.blade.php' <<'DISPATCH_FILE_END_22'
@switch($name)
    @case('pickup'){{-- Part 121: customer pickup --}}
        <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><circle cx="8" cy="5.5" r="2.5"/><path d="M3.5 20v-5.5A4.5 4.5 0 0 1 8 10h0a4.5 4.5 0 0 1 4.5 4.5V16"/><path d="M13 13h8v7h-8zM13 16.5h8M17 13v3.5"/></svg>
        @break
    @case('container')
        <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><rect x="2.5" y="6" width="19" height="13" rx="1.5"/><path d="M7 6v13M12 6v13M17 6v13"/></svg>
        @break
    @case('truck')
        <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M2.5 6.5h11v9h-11zM13.5 9.5h4l3 3v3h-7"/><circle cx="6.5" cy="17.5" r="1.8"/><circle cx="16.5" cy="17.5" r="1.8"/></svg>
        @break
    @case('out')
        <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M3 20V9l6-4 6 4v11"/><path d="M13 14h8m-3-3 3 3-3 3"/></svg>
        @break
    @case('in')
        <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M21 20V9l-6-4-6 4v11"/><path d="M11 14H3m3-3-3 3 3 3"/></svg>
        @break
    @case('return')
        <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M9 14 4 9l5-5"/><path d="M4 9h10.5a5.5 5.5 0 0 1 0 11H11"/></svg>
        @break
    @case('pick')
        <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M4 8.5 12 4l8 4.5v7L12 20l-8-4.5z"/><path d="M4 8.5 12 13l8-4.5M12 13v7"/><path d="m15.5 2.5 2 2 3.5-3.5"/></svg>
        @break
    @case('sort')
        <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M4 7h9m0 0-3-3m3 3-3 3"/><path d="M4 17h9m0 0-3-3m3 3-3 3"/><rect x="15.5" y="4" width="5" height="6" rx="1"/><rect x="15.5" y="14" width="5" height="6" rx="1"/></svg>
        @break
@endswitch
DISPATCH_FILE_END_22

# ---------------------------------------------------------------- resources/views/filament/scan/pickup.blade.php
mkdir -p 'resources/views/filament/scan'
cat > 'resources/views/filament/scan/pickup.blade.php' <<'DISPATCH_FILE_END_23'
<x-filament-panels::page>
{{-- Part 121g (board 152): Scan app › Customer pickup, the same look as Unload. Camera first; the box scanned to find
     the customer counts already; Take picture = the big camera of Unload; then who takes them; Release. --}}
@php
    $stateColor = ['here' => '#6ee7a8', 'coming' => '#ff8a7a', 'trip' => '#fcd34d', 'delivered' => '#9fb2c2'];
    $dark = 'background: #0b141b; color: #eef3f6; min-height: 100dvh; padding: 1rem 1rem calc(env(safe-area-inset-bottom) + 1.5rem); display: flex; flex-direction: column; gap: .8rem; max-width: 34rem; margin: 0 auto';
    $glass = 'background: rgb(255 255 255 / .06); border-radius: 1rem; padding: .75rem .85rem';
    $sec = fn ($code) => '<b style="display:inline-grid;place-items:center;min-width:2.1rem;height:2.1rem;padding:0 .4rem;border-radius:.6rem;background:#1d6fb8;color:#fff;font-weight:900;font-size:1rem">'.e($code ?: '—').'</b>';
    $scannedN = collect($picked)->where('scanned', true)->count();
@endphp
<div class="ds-sa ds-so"
     x-data="{
        beep(f, ms, at) { try { const c = this.ctx || (this.ctx = new (window.AudioContext || window.webkitAudioContext)()); const o = c.createOscillator(); const g = c.createGain(); o.frequency.value = f; o.type = 'square'; g.gain.value = 0.08; o.connect(g); g.connect(c.destination); o.start(c.currentTime + at); o.stop(c.currentTime + at + ms / 1000); } catch (e) {} },
        feedback(k) {
            if (k === 'bad') { if (navigator.vibrate) navigator.vibrate([200, 80, 200]); this.beep(380, 180, 0); this.beep(380, 180, 0.28); }
            else if (k === 'warn') { if (navigator.vibrate) navigator.vibrate([120, 60, 120]); this.beep(520, 160, 0); }
            else if (navigator.vibrate) navigator.vibrate(60);
        }
     }"
     x-on:ds-pickup-result.window="feedback($event.detail.kind)">

    {{-- ============================== camera: find the customer, then scan their boxes ============================== --}}
    @if ($screen === 'scan')
        <section class="ds-sa__screen ds-sa__scan" wire:key="pk-scan">
            <div class="ds-sa__cam" wire:ignore x-data="barcodeScanner(@js($scanner))">
                <video x-ref="video" playsinline muted autoplay></video>
                <div class="ds-sa__frame" x-bind:class="{ 'is-hit': flash }"><i></i><i></i><i></i><i></i><span x-show="scanning" class="ds-sa__sweep"></span></div>
                <p class="ds-sa__camtext" x-show="loading" x-cloak>Starting camera…</p>
                <p class="ds-sa__camtext is-error" x-show="error" x-text="error" x-cloak></p>
                <p class="ds-sa__camtext is-hint" x-show="hint && ! error" x-text="hint" x-cloak></p>
                <div class="ds-sa__controls">
                    <label class="ds-sa__type">
                        <input type="text" x-model="manualCode" x-on:keydown.enter.prevent="submitManual()" placeholder="Type the box number" autocomplete="off" autocapitalize="characters" spellcheck="false" enterkeyhint="go" aria-label="Box number">
                        <button type="button" x-on:click="submitManual()" aria-label="Find">→</button>
                    </label>
                    <div class="ds-sa__buttons">
                        <button type="button" class="ds-sa__round" x-show="torchSupported && scanning" x-on:click="toggleTorch()" x-bind:class="{ 'is-on': torchOn }" aria-label="Flashlight" x-cloak>
                            <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M9 2h6l-1 6h-4zM10 8h4v12a2 2 0 0 1-4 0z"/></svg>
                        </button>
                        <button type="button" class="ds-sa__shutter" x-on:click="toggle()" x-bind:aria-label="scanning ? 'Stop camera' : 'Start camera'">
                            <span x-bind:class="{ 'is-live': scanning }"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round"><path d="M4 8V5a1 1 0 0 1 1-1h3M16 4h3a1 1 0 0 1 1 1v3M20 16v3a1 1 0 0 1-1 1h-3M8 20H5a1 1 0 0 1-1-1v-3M7 12h10"/></svg></span>
                        </button>
                    </div>
                </div>
            </div>

            <header class="ds-sa__bar">
                @if ($customerBox)
                    <button type="button" class="ds-sa__back" wire:click="backToList" aria-label="Back">‹</button>
                    <span class="ds-sa__bartext"><small>🙋 {{ $customer['name'] ?? '' }}{{ ! empty($customer['city']) ? ' · '.$customer['city'] : '' }}</small><strong>Scan · picture · condition</strong></span>
                    <span class="ds-sa__count"><strong>{{ $scannedN }}</strong><small>of {{ count($picked) }}</small></span>
                @else
                    <a href="{{ $homeUrl }}" class="ds-sa__back" aria-label="Back">‹</a>
                    <span class="ds-sa__bartext"><small>🙋 Customer pickup · {{ $placeName }}</small><strong>Scan a box of the customer</strong></span>
                    <span class="ds-sa__count"><strong>{{ $waiting->count() }}</strong><small>waiting</small></span>
                @endif
            </header>

            {{-- -------- no customer yet: waiting list and search -------- --}}
            @if (! $customerBox)
                <div @class(['ds-sa__sheet', 'is-bad' => ($msg['tone'] ?? '') === 'bad']) wire:key="pk-find" style="max-height: 58dvh; overflow-y: auto">
                    <span class="ds-sa__grab"></span>
                    @if ($msg)<p style="margin: 0; font-weight: 700; color: {{ $msg['tone'] === 'bad' ? '#ff9d93' : '#f3c98a' }}">{{ $msg['text'] }}</p>@endif
                    <input type="search" wire:model.live.debounce.400ms="find" placeholder="⌨ Or type invoice, name or phone" aria-label="Find the customer"
                           style="width: 100%; padding: .8rem .95rem; border-radius: 1rem; border: 0; font-size: 1rem; background: rgb(255 255 255 / .08); color: #eef3f6">
                    @if (mb_strlen(trim($find)) >= 3)
                        @forelse ($results as $r)
                            <button type="button" wire:click="openCustomer({{ $r['boxes']->first()['id'] ?? 0 }})" wire:key="pk-r-{{ $r['key'] }}" style="{{ $glass }}; text-align: left; border: 0; color: inherit; display: flex; flex-direction: column; gap: .15rem">
                                <b>{{ $r['name'] }}</b>
                                <small style="color: #9fb2c2">{{ $r['city'] }}{{ $r['phone4'] ? ' · phone ••'.$r['phone4'] : '' }} · {{ $r['boxes']->count() }} {{ Str::plural('box', $r['boxes']->count()) }} · {{ $r['boxes']->where('state', 'here')->count() }} here</small>
                            </button>
                        @empty
                            <small style="color: #9fb2c2">No box for {{ $placeName }} matches. Try the invoice number or the last digits of the phone.</small>
                        @endforelse
                    @endif
                    <small style="color: #9fb2c2; font-weight: 800; letter-spacing: .02em">WAITING HERE · {{ $waiting->count() }}</small>
                    @forelse ($waiting as $w)
                        <button type="button" wire:click="openCustomer({{ $w['box_id'] }})" wire:key="pk-w-{{ $w['ids'][0] }}" style="{{ $glass }}; text-align: left; border: 0; color: inherit; display: flex; flex-direction: column; gap: .15rem">
                            <span style="display: flex; gap: .5rem; align-items: baseline"><b style="flex: 1">{{ $w['name'] }}</b>
                                <small style="color: {{ $w['days'] >= 7 ? '#ff8a7a' : '#9fb2c2' }}; font-weight: 800">{{ $w['days'] }} {{ Str::plural('day', $w['days']) }}</small></span>
                            <small style="color: #9fb2c2">{{ $w['boxes'] }} {{ Str::plural('box', $w['boxes']) }} · {{ $w['here'] }} here{{ $w['by'] ? ' · marked by '.$w['by'] : '' }}{{ $w['here'] === 0 ? ' · not unloaded yet' : '' }}</small>
                        </button>
                    @empty
                        <small style="color: #9fb2c2">No box is marked for pickup here. A walk-in customer: scan a box or type above.</small>
                    @endforelse
                </div>

            {{-- -------- the customer's boxes: the box just scanned, its picture and condition -------- --}}
            @else
                @php($cur = $currentBox && isset($picked[$currentBox->id]) ? $currentBox : null)
                @php($bad = ($msg['tone'] ?? '') === 'bad')
                <div @class(['ds-sa__sheet', 'is-ok' => $cur && ! $bad, 'is-bad' => $bad]) wire:key="pk-sheet-{{ $cur?->id ?? 'none' }}-{{ $scannedN }}" style="max-height: 70dvh; overflow-y: auto">
                    <span class="ds-sa__grab"></span>
                    @if ($bad || ! $cur)
                        <div class="ds-sa__hit">
                            <span class="ds-sa__mark {{ $bad ? 'is-bad' : 'is-ok' }}">{{ $bad ? '✗' : '▣' }}</span>
                            <span><strong>{{ $bad ? 'Not this box' : 'Scan a box of '.($customer['name'] ?? 'the customer') }}</strong><small>{{ $msg['text'] ?? 'Scan each box you hand over. Each one needs a picture.' }}</small></span>
                        </div>
                    @endif
                    @if ($cur)
                        <div class="ds-sa__hit">
                            <span class="ds-sa__mark is-ok"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="3" stroke-linecap="round" stroke-linejoin="round"><path d="m5 12.5 4.5 4.5L19 7.5"/></svg></span>
                            <span><strong>{{ $cur->invoice }} · box {{ $scannedN }} of {{ count($picked) }}</strong><small>{{ Str::title(trim((string) $cur->boxtype)) ?: 'Box' }} · take its picture</small></span>
                            {!! $sec($boxes[$cur->id]['section'] ?? null) !!}
                        </div>

                        <div style="display: grid; grid-template-columns: 1fr 1fr; gap: .5rem" role="group" aria-label="How does the box look?">
                            @foreach (['good' => '✓ Good', 'damaged' => 'Damaged'] as $k => $label)
                                @php($on = ($picked[$cur->id]['cond'] ?? 'good') === $k)
                                <button type="button" wire:click="setCond({{ $cur->id }}, '{{ $k }}')" aria-pressed="{{ $on ? 'true' : 'false' }}"
                                        style="height: 3rem; border-radius: 1rem; font-weight: 900; {{ $on ? ($k === 'good' ? 'background: #16a34a; color: #fff' : 'background: #c2410c; color: #fff') : 'background: rgb(255 255 255 / .06); color: #eef3f6' }}">{{ $label }}</button>
                            @endforeach
                        </div>

                        @php($shots = \App\Models\BoxPhoto::where('invoice_id', $cur->id)->where('step', 'pickup')->where('created_at', '>=', now()->setTimestamp($startedAt ?? now()->timestamp)->subMinute())->get())
                        <div class="ds-sa__photos ds-snap" wire:ignore data-ds-gallery wire:key="pk-shots-{{ $cur->id }}"
                             x-data="{ rendered: @js($shots->pluck('id')->all()), inv: {{ (int) $cur->id }}, code: @js($cur->invoice), busy: false, msg: null,
                                mine() { return window.dsPhotos ? window.dsPhotos.of(this.inv).filter((i) => ! this.rendered.includes(i.serverId)) : [] },
                                info() { return { invoiceId: this.inv, code: this.code, url: @js(route('scan.box-photo')) } },
                                async here() {
                                    if (this.busy) return; this.busy = true; this.msg = null;
                                    if (! window.dsPhotoCam) { this.busy = false; return this.app(); }
                                    for (;;) {
                                        const f = await window.dsPhotoCam.open({ title: this.code + ' · Customer pickup', count: this.mine().length + this.rendered.length });
                                        if (! f) { this.msg = 'Not saved. Tap Take picture again.'; break; }
                                        const said = window.dsPhotoCheck ? await window.dsPhotoCheck(f, { auto: {{ (int) \App\Models\AppSetting::get('photos.auto_use', 3) }}, sharp: true, blurLimit: {{ (int) \App\Models\AppSetting::get('photos.blur_limit', 60) }} }) : 'use';
                                        if (said === 'use') { window.dsPhotos.add(f, this.info()); $wire.photoQueued(this.inv); break; }
                                    }
                                    this.busy = false;
                                },
                                app() { window.dispatchEvent(new CustomEvent('ds-scanner', { detail: { release: true } })); this.$refs.file.value = ''; this.$refs.file.click() },
                                picked(e) { const f = e.target.files[0]; if (f) { window.dsPhotos.add(f, this.info()); $wire.photoQueued(this.inv) } } }">
                            <input type="file" accept="image/*" capture="environment" x-ref="file" class="hidden" x-on:change="picked($event)">
                            @foreach ($shots as $shot)
                                <span class="ds-sa__shot" data-ds-photo="{{ $shot->url() }}"><img src="{{ $shot->url() }}" alt="Photo {{ $loop->iteration }}"><b class="is-done">✓</b></span>
                            @endforeach
                            <template x-for="it in mine()" :key="it.id">
                                <span class="ds-sa__shot" x-bind:data-ds-photo="it.failed ? null : it.thumb" x-on:click="it.failed && window.dsPhotos.retry(it)"><img :src="it.thumb" alt="Photo"><b :class="{ 'is-done': it.done, 'is-bad': it.failed }" x-text="it.failed ? 'Retry' : (it.done ? '✓' : it.p + '%')"></b></span>
                            </template>
                            <button type="button" class="ds-snap__here" x-on:click="here()" x-bind:disabled="busy">📷 Take picture</button>
                            <button type="button" class="ds-snap__app" x-on:click="app()">Camera app<small>close-up</small></button>
                            <p class="ds-snap__note" x-text="msg || 'Take picture opens the big camera, the same as Unload. Then scan the next box.'"></p>
                        </div>
                    @endif

                    {{-- every box of the customer: scanned, picture, section --}}
                    <div style="display: flex; flex-direction: column; gap: .35rem">
                        @foreach ($boxes as $id => $b)
                            @php($in = isset($picked[$id]))
                            @php($p = $picked[$id] ?? null)
                            @php($photoOk = $in && $this->hasPhoto((int) $id))
                            <span wire:key="pk-row-{{ $id }}" style="display: flex; gap: .6rem; align-items: center; padding: .45rem .6rem; border-radius: .8rem; font-size: .9rem;
                                background: {{ ! $in ? 'rgb(255 255 255 / .03)' : ($p['scanned'] ? ($photoOk ? 'rgb(22 163 74 / .22)' : 'rgb(234 179 8 / .18)') : 'rgb(255 255 255 / .06)') }}">
                                {!! $sec($b['section']) !!}
                                <span style="flex: 1"><b>{{ $b['invoice'] }}</b> @if ($b['type'])<small style="color: #c4b5fd">{{ $b['type'] }}</small>@endif{{ $p && $p['cond'] === 'damaged' ? ' · Damaged' : '' }}</span>
                                @if (! $in)
                                    <small style="color: {{ $stateColor[$b['state']] }}; font-weight: 800">{{ \App\Support\Pickups\CustomerPickups::STATE_TEXT[$b['state']] }}</small>
                                @elseif ($p['scanned'])
                                    <small style="font-weight: 800">{{ $photoOk ? '✅ 📷 ✓' : '✅ 📷 now' }}</small>
                                @else
                                    <small style="color: #9fb2c2">not yet</small>
                                    <button type="button" wire:click="leaveOut({{ $id }})" style="color: #9fb2c2; font-size: .75rem; text-decoration: underline">not now</button>
                                @endif
                            </span>
                        @endforeach
                    </div>
                    @php($left = collect($boxes)->filter(fn ($b, $id) => isset($picked[$id]) && ! $picked[$id]['scanned'])->groupBy('section')->map->count())
                    @if ($left->isNotEmpty())
                        <div style="{{ $glass }}; background: rgb(29 111 184 / .22)"><b>Next: go to the sections</b><br><small style="color: #9fb2c2">{{ $left->map(fn ($n, $s) => ($s ?: '—').': '.$n.' '.Str::plural('box', $n))->join(' · ') }}</small></div>
                    @endif
                    <button type="button" class="ds-sa__primary" wire:click="toProof" @disabled(! $this->readyForProof())
                            style="{{ $this->readyForProof() ? '' : 'background: rgb(255 255 255 / .1); color: #9fb2c2' }}">Next: who takes them</button>
                </div>
            @endif
        </section>
    @endif

    {{-- ============================== who takes them ============================== --}}
    @if ($screen === 'proof')
        <section class="ds-sa__screen ds-sa__scan" wire:key="pk-proof" style="{{ $dark }}">
            <header style="display: flex; align-items: center; gap: .75rem">
                <button type="button" class="ds-sa__back" wire:click="backToScan" aria-label="Back" style="position: static">‹</button>
                <span style="line-height: 1.2"><small style="color: #9fb2c2">🙋 {{ count($picked) }} {{ Str::plural('box', count($picked)) }} for {{ $customer['name'] ?? '' }}</small><br><strong style="font-size: 1.15rem">Who takes them?</strong></span>
            </header>
            <label style="display: flex; flex-direction: column; gap: .3rem"><small style="color: #9fb2c2">Picked up by</small>
                <input type="text" wire:model.blur="pickedBy" maxlength="120" placeholder="Full name" style="padding: .8rem .9rem; border-radius: .9rem; border: 0; color: #0e2433; background: #fff; font-weight: 600">
                @error('pickedBy')<small style="color: #ff8a7a">{{ $message }}</small>@enderror</label>
            <div style="display: grid; grid-template-columns: repeat(3, 1fr); gap: .4rem">
                @foreach ($relations as $r)
                    <button type="button" wire:click="$set('relationship', '{{ $r }}')" style="padding: .65rem .3rem; border-radius: 999px; font-weight: 800; {{ $relationship === $r ? 'background: #f6be00; color: #0e2433' : 'background: rgb(255 255 255 / .07); color: #eef3f6' }}">{{ $r }}</button>
                @endforeach
            </div>
            <div style="display: grid; grid-template-columns: 1.5fr 1fr; gap: .5rem">
                <label style="display: flex; flex-direction: column; gap: .3rem"><small style="color: #9fb2c2">ID type</small>
                    <select wire:model="idType" style="padding: .75rem; border-radius: .9rem; color: #0e2433; background: #fff; font-weight: 600"><option value="">Choose…</option>@foreach ($idTypes as $t)<option value="{{ $t }}">{{ $t }}</option>@endforeach</select>
                    @error('idType')<small style="color: #ff8a7a">{{ $message }}</small>@enderror</label>
                <label style="display: flex; flex-direction: column; gap: .3rem"><small style="color: #9fb2c2">Last 4 of ID</small>
                    <input type="text" wire:model.blur="idLast4" maxlength="4" autocapitalize="characters" style="padding: .75rem; border-radius: .9rem; border: 0; color: #0e2433; background: #fff; letter-spacing: .3em; font-weight: 700">
                    @error('idLast4')<small style="color: #ff8a7a">{{ $message }}</small>@enderror</label>
            </div>
            <div style="display: grid; grid-template-columns: 1fr 1fr; gap: .5rem">
                @foreach (['idShot' => ['Photo of the ID', $idPhoto, 'addIdShot'], 'personShot' => ['Person with the boxes', $personPhoto, 'addPersonShot']] as $prop => [$label, $have, $method])
                    <div wire:key="pk-{{ $prop }}" x-data="{ busy: false,
                            async take() {
                                if (this.busy) return;
                                if (! window.dsTakePhoto) { this.$refs.file.value = ''; return this.$refs.file.click(); }
                                this.busy = true;
                                const f = await window.dsTakePhoto({ title: @js($label), count: 0, auto: {{ (int) \App\Models\AppSetting::get('photos.auto_use', 3) }}, blurLimit: {{ (int) \App\Models\AppSetting::get('photos.blur_limit', 60) }} });
                                if (! f) { this.busy = false; return; }
                                const out = window.dsShrinkPhoto ? await window.dsShrinkPhoto(f) : f;
                                $wire.upload('{{ $prop }}', out, () => $wire.{{ $method }}().then(() => { this.busy = false }), () => { this.busy = false });
                            } }">
                        <input type="file" accept="image/*" capture="environment" x-ref="file" class="hidden" x-on:change="const f = $event.target.files[0]; if (f) { busy = true; $wire.upload('{{ $prop }}', f, () => $wire.{{ $method }}().then(() => { busy = false }), () => { busy = false }) }">
                        <button type="button" x-on:click="take()" x-bind:disabled="busy" style="width: 100%; height: 6.5rem; border-radius: 1rem; display: flex; flex-direction: column; align-items: center; justify-content: center; gap: .25rem; font-weight: 800; font-size: .85rem;
                                {{ $have ? 'background: linear-gradient(135deg, #334155, #0f172a); color: #6ee7a8' : 'border: 2px dashed #3b5468; color: #9fb2c2' }}">
                            <span x-show="! busy" style="font-size: 1.5rem">{{ $have ? '✓' : '📷' }}</span><span x-show="! busy">{{ $label }}{{ $have ? ' · again' : '' }}</span><span x-show="busy" x-cloak>Uploading…</span></button>
                    </div>
                @endforeach
            </div>
            <small style="color: #9fb2c2; margin-top: -.4rem">Big camera, the same as Unload</small>
            @foreach (['idPhoto', 'personPhoto', 'idShot', 'personShot'] as $f)@error($f)<small style="color: #ff8a7a">{{ $message }}</small>@enderror @endforeach
            <div wire:ignore wire:key="pk-sign" x-data="dsSignPad(false)" style="background: #fff; border-radius: 1rem; position: relative; color: #0e2433">
                <canvas x-ref="pad" aria-label="Sign here with your finger" style="width: 100%; height: 150px; display: block; touch-action: none"></canvas>
                <span x-show="empty" style="position: absolute; inset: 0; display: flex; align-items: center; justify-content: center; color: #94a3b8; pointer-events: none">✍ Sign here with your finger</span>
                <div style="display: flex; justify-content: space-between; padding: .3rem .7rem .5rem; font-size: .8rem"><button type="button" x-on:click="clear()">Clear</button><span x-show="! empty" x-cloak>✓ Signed</span></div>
            </div>
            @error('signature')<small style="color: #ff8a7a">{{ $message }}</small>@enderror
            @if ($msg && ($msg['tone'] ?? '') === 'bad')<small style="color: #ff8a7a">{{ $msg['text'] }}</small>@endif
            <button type="button" class="ds-sa__primary" style="margin-top: auto" wire:click="release" wire:loading.attr="disabled" wire:target="release,idShot,personShot">Release {{ count($picked) }} {{ Str::plural('box', count($picked)) }}{{ trim($pickedBy) !== '' ? ' to '.$pickedBy : '' }}</button>
        </section>
    @endif

    {{-- ============================== done ============================== --}}
    @if ($screen === 'done' && $done)
        <section class="ds-sa__screen ds-sa__scan" wire:key="pk-done" style="{{ $dark }}">
            <small style="color: #9fb2c2">🙋 Customer pickup · {{ $placeName }}</small>
            <div style="flex: 1; display: flex; flex-direction: column; align-items: center; justify-content: center; gap: .8rem; text-align: center">
                <div style="width: 6rem; height: 6rem; border-radius: 50%; background: #16a34a; display: grid; place-items: center; font-size: 3rem; color: #fff">✓</div>
                <strong style="font-size: 1.45rem">{{ $done['n'] }} {{ Str::plural('box', $done['n']) }} released</strong>
                <small style="color: #9fb2c2">to {{ $done['by'] }} ({{ $done['rel'] }}) for {{ $done['name'] }}</small>
            </div>
            <div style="{{ $glass }}; background: rgb(22 163 74 / .2)"><span style="color: #6ee7a8">✓ Delivered · picked up at {{ $placeName }}</span><br><small style="color: #9fb2c2">Status · Box history · Activity · the office prints the receipt</small></div>
            @if ($done['left'])
                <div style="{{ $glass }}; background: rgb(234 179 8 / .16)"><span style="color: #fcd34d">⏳ {{ count($done['left']) }} {{ Str::plural('box', count($done['left'])) }} {{ count($done['left']) === 1 ? 'stays' : 'stay' }} For pickup</span><br><small style="color: #9fb2c2">{{ implode(' · ', $done['left']) }}</small></div>
            @endif
            <button type="button" class="ds-sa__primary" wire:click="nextCustomer">▣ Next customer</button>
        </section>
    @endif
</div>
</x-filament-panels::page>
DISPATCH_FILE_END_23

# ---------------------------------------------------------------- resources/views/invoices/pdfinvoice.blade.php
mkdir -p 'resources/views/invoices'
cat > 'resources/views/invoices/pdfinvoice.blade.php' <<'DISPATCH_FILE_END_24'
<!DOCTYPE html>
<html>

<head>
    <meta charset="UTF-8">
    <title>{{ $invoice->invoice}} Delivery Receipt</title>
    <style>
        body {
            font-family: Arial, Helvetica, sans-serif;
            font-weight:bold;
            box-sizing: border-box;
        }

        .logo-left {
            width: 150px;
            height: 50px;
            margin: 0px;
            padding: 0px;
        }

        .logo-center {
            width: 150px;
            height: 50px;
            margin: 0px;
            padding: 0px;
        }

        .table-main,
        .table-inner {
            width: 100%;
            border-collapse: collapse;

        }

        .table-main td,
        .table-inner td {
            /* border: 1px solid #ccc;  */
            padding: 4px;
            text-align: left;
            /* vertical-align: top; */
            vertical-align: middle;
        }

        /* Inner table column widths */
        .table-inner.two-col td {
            font-size: 12px;
            font-weight: bold;
            font-family: Arial, Helvetica, sans-serif;
            width: 50%;
        }

        .td-head {
            font-weight: bold;
            margin-bottom: 4px;
            /* space between head and content */
        }

        .table-inner.three-col td {
            vertical-align:top;
            width: 33.33%;
        }

        .table-inner.one-col td {
            color: red;
            width: 100%;
        }

        .half {
            width: 100;
            height: 50%;
            /* border: 1px solid #000; just to see the border */
            box-sizing: border-box;
            padding: 15px;
        }

        .cut-guide {
            /* position: absolute; */
            top: 50%;
            left: 0;
            width: 100%;
            border-top: 2px dashed #000;
            text-align: center;
            font-size: 12px;
            color: #555;
        }

        .page-container {
            width: 100%;
            /* set the desired page width */
            margin: 0 auto;
            /* horizontally center */
            background-color: #fff;
            position: relative;
            display: flex;
            flex-direction: column;
          /* //  padding-top: 5px; */
            /* optional padding */
        }

        .line {
            display: inline-block;
            width: 120px;
            /* set underline length */
            border-bottom: 1px solid #000;
            margin-left: 5px;
            text-align:left;
        }
    </style>
</head>

<body>

    
    <div class="page-container">
        <!-- section 1 -->
        <div class="half">
            <table class="table-main">

                <table class="table-inner three-col">
                    <td>
                        @if($consolidator?->logo)<img class="logo-left" src="{{ public_path('storage/'.$consolidator->logo) }}" alt="logo" />@endif<br>
                        <span style="font-size:12px !important;"> {{$consolidator?->website }}<br>
                            {{ $consolidator?->email }}<br>
                           {{$consolidator?->mobile_no}}</span>
                    </td>
                    <td style="text-align:center;">
                        <img class="logo-center" src="{{ public_path('storage/logo/icargologo.png') }}"
                            alt="logo" /><br>
                       <span style="font-size:18px;font-weight:bold;">DELIVERY RECEIPT</span>{{-- Part 121: pickup stamp --}}@if (! empty($signed['stamp']))<br><span style="display:inline-block;margin-top:4px;border:2px solid {{ $signed['stamp_color'] ?? '#1f8a5b' }};color:{{ $signed['stamp_color'] ?? '#1f8a5b' }};border-radius:6px;padding:2px 8px;font-size:12px;font-weight:bold;">{{ $signed['stamp'] }}@if (! empty($signed['stamp_at']))<br><span style="font-size:10px;">{{ $signed['stamp_at'] }}</span>@endif</span>@endif
                       <br>
                       <span style="font-size:15px;font-weight:bold;">TRACKING NO.<span style="font-size:25px;font-weight:bold;text-decoration:underline"> {{$invoice->invoice}}</span></span>
                    </td>
                    <td style="font-size:12px !important">
                        www.icargoxpress.net<br>
                        Unit D, Riverside, Tanzang Luma VI, Imus City, Cavite 4103 <br>
                        046-8510819/09173142634<br>
                        inquiries@icargoxpress.com</span>
                        <div id="barcode" class="padding:10px">{!!  DNS1D::getBarcodeHTML("$invoice->invoice", 'C39',2,40, 'black',true) !!}</div>
                    </td>
                    </tr>
                </table>

            </table>
            <table class="table-main">
                <tr>
                    <!-- First main td: split into 2 -->
                    <td>
                        <table class="table-inner two-col">
                            <tr>
                                <td class="td-head">SENDER INFORMATION</td>
                            </tr>
                        
                                <td>NAME<span style="text-align:center; margin-left:5px;border-bottom: 1px solid #000;">{{ $invoice->sender_name ?? '' }}</span></td>
                            </tr>
                            {{-- <tr>
                                <td>TRACKING NO<span class="line">{{ $invoice->invoice ?? '' }}</span></td>
                            </tr> --}}
                            <tr>
                                <td>ORIGIN<span style="text-align:center; margin-left:5px;border-bottom: 1px solid #000;">{{$consolidator?->company_name ?? '' }}</span></td>
                            </tr>
                            <tr>
                                <td>BATCH NO<span class="line">{{ $invoice->batchno ?? '' }}</span></td>
                            </tr>
                            <tr>
                                <td>BOX TYPE<span class="line">{{ $invoice->boxtype ?? '' }}</span> </td>
                            </tr>
                        </table>
                    </td>

                    <!-- Second main td: split into 2 -->
                    <td>
                        <table class="table-inner two-col">
                            <tr>
                                <td class="td-head">RECEIVER INFORMATION</td>
                            </tr>
                            <tr>
                                <td>NAME<span style="text-align:center; margin-left:5px;border-bottom: 1px solid #000;">{{ $invoice->receiver_name ?? '' }}</span></td>
                            </tr>               
                            <tr>
                                 <td colspan="2">ADDRESS<span style="text-align:center; margin-left:5px;border-bottom: 1px solid #000;">{{ $invoice->receiver_address ?? '' }}</span></td>
                            </tr>
                            <tr>
                                <td>PROVINCE <span style="text-align:center; margin-left:5px;border-bottom: 1px solid #000;">{{ $invoice->receiver_province ?? '' }}</span></td>
                                <td>CITY:<span style="text-align:center; margin-left:5px;border-bottom: 1px solid #000;">{{ $invoice->receiver_city ?? '' }}</span></td>
                            </tr>
                            <tr>
                                <td>BARANGAY<span style="text-align:center; margin-left:5px;border-bottom: 1px solid #000;">{{ $invoice->receiver_barangay ?? '' }}</span></td>
                                <td>POSTALCODE<span class="line">{{ $invoice->receiver_postalcode ?? '' }}</span></td>
                            </tr>
                            <tr>
                                <td>EMAIL<span class="line">{{ $invoice->receiver_email ?? '' }}</span></td>
                                <td>PHONE <span class="line">{{ $invoice->receiver_mobile_no ?? '' }}</span></td>
                            </tr>
                        </table>
                    </td>
                </tr>
            </table>

            <table class="table-main">
                <br>
                <span>Acknowledgement Receipt</span>
                <p style="text-align:justify; font-size:12px;">
                    This is to formally acknowledge that I have received the box/item(s) delivered by iCargoxpress
                    Delivery Inc.,
                    or picked up from our warehouse, in good condition. The package has been inspected upon delivery and
                    found
                    free of visible damage. By signing below, I confirm that the delivery was completed satisfactorily.
                </p>
            </table>
            <table class="table-main">
                <tr>
                    <td>
                        <table class="table-inner two-col">
                            <tr>
                                <td class="td-head">STATUS OF THE BOX UPON DELIVERY</td>
                            </tr>
                            <tr>
                                <td><input type="checkbox" id="sixside" name="sixside" @if (! empty($signed) && empty($signed['blank'])) checked @endif />
                                    <label for="sixside">SIX SIDE INSPECTED</label>
                                </td>
                            </tr>
                            <tr>
                                <td><input type="checkbox" id="good" name="good" @if (! empty($signed) && empty($signed['damaged']) && empty($signed['blank'])) checked @endif />
                                    <label for="good">IN GOOD CONDITION</label>
                                </td>
                            </tr>
                        </table>
                    </td>
                    <td>
                        <table class="table-inner two-col">
                            <tr>
                                <td>

                                    <textarea id="story" name="story" rows="5" cols="75">
REMARKS
{{ $signed['remarks'] ?? '' }}</textarea>
                                </td>

                            </tr>
                        </table>
                    </td>
                </tr>
            </table>


            <table class="table-main">
                <tr>
                    <td>
                        <table class="table-inner two-col">
                            <tr>
                                <td>DRIVER NAME<span class="line">{{ $driver->full_name ?? '' }}</span></td>
                                <td>ASSISTANT<span class="line">{{ $leadman->full_name ?? '' }}</span></td>
                            </tr>
                            <tr>
                                <td>DELIVERY DATE<span class="line">{{ $signed['date'] ?? '' }}</span></td>
                                <td>PLATE NO<span class="line">{{ $truck->plate_no ?? '' }}</span></td>
                            </tr>
                            <tr>
                                <td>TIME<span class="line">{{ $signed['time'] ?? '' }}</span></td>
                                <td>TRUCK<span class="line">{{ $signed['truck'] ?? '' }}</span></td>
                            </tr>
                            <tr>
                                <td colspan="2">SIGNATURE<span class="line">{{ $signed['staff'] ?? '' }}</span></td>
                            </tr>
                        </table>
                    </td>
                    <td>
                        <table class="table-inner two-col">
                            <tr>
                                <td colspan="2">RECIPIENT NAME<span class="line">{{ $signed['name'] ?? '' }}</span></td>

                            </tr>
                            <tr>
                                <td colspan="2">RELATIONSHIP TO SENDER <span class="line">{{ $signed['relationship'] ?? '' }}</span></td>
                            </tr>
                            <tr>
                                <td>ID TYPE<span class="line">{{ $signed['id_type'] ?? '' }}</span></td>
                                <td>ID NUMBER <span class="line">{{ $signed['id_number'] ?? '' }}</span></td>
                            </tr>
                            <tr>
                                <td colspan="2">SIGNATURE <span class="line">@if (! empty($signed['sig']))<img src="{{ $signed['sig'] }}" alt="" style="height: 34px; vertical-align: bottom;">@endif</span></td>
                            </tr>
                        </table>
                    </td>
                </tr>
            </table>
        </div>

        {{-- secton 2 --}}
        <br>
        <div class="cut-guide"></div>
        <br>
        <div class="half">
            <table class="table-main">

                <table class="table-inner three-col">
                    <td>
                        @if($consolidator?->logo)<img class="logo-left" src="{{ public_path('storage/'.$consolidator->logo) }}" alt="logo" />@endif<br>
                        <span style="font-size:12px !important;"> {{$consolidator?->website }}<br>
                            {{ $consolidator?->email }}<br>
                           {{$consolidator?->mobile_no}}</span>
                    </td>
                    <td>
                        <img class="logo-center" src="{{ public_path('storage/logo/icargologo.png') }}"
                            alt="logo" /><br>
                        <span style="font-size:18px;font-weight:bold;">DELIVERY RECEIPT</span>{{-- Part 121: pickup stamp --}}@if (! empty($signed['stamp']))<br><span style="display:inline-block;margin-top:4px;border:2px solid {{ $signed['stamp_color'] ?? '#1f8a5b' }};color:{{ $signed['stamp_color'] ?? '#1f8a5b' }};border-radius:6px;padding:2px 8px;font-size:12px;font-weight:bold;">{{ $signed['stamp'] }}@if (! empty($signed['stamp_at']))<br><span style="font-size:10px;">{{ $signed['stamp_at'] }}</span>@endif</span>@endif
                         <br>
                       <span style="font-size:15px;font-weight:bold;">TRACKING NO.<span style="font-size:25px;font-weight:bold;text-decoration:underline"> {{$invoice->invoice}}</span></span>
                    </td>
                    <td style="font-size:12px !important" >
                         www.icargoxpress.net<br>
                        Unit D, Riverside, Tanzang Luma VI, Imus City, Cavite 4103<br>
                        046-8510819/09173142634<br>
                        inquiries@icargoxpress.com
                        <div id="barcode" class="padding:10px">{!!  DNS1D::getBarcodeHTML("$invoice->invoice", 'C39',2,40, 'black',true) !!}</div>
                    </td>
                    </tr>
                </table>

            </table>
            <table class="table-main">
                <tr>
                    <!-- First main td: split into 2 -->
                    <td>
                        <table class="table-inner two-col">
                            <tr>
                                <td class="td-head">SENDER INFORMATION</td>
                            </tr>
                        
                                <td>NAME<span style="text-align:center; margin-left:5px;border-bottom: 1px solid #000;">{{ $invoice->sender_name ?? '' }}</span></td>
                            </tr>
                            {{-- <tr>
                                <td>TRACKING NO<span class="line">{{ $invoice->invoice ?? '' }}</span></td>
                            </tr> --}}
                            <tr>
                                <td>ORIGIN<span style="text-align:center; margin-left:5px;border-bottom: 1px solid #000;">{{$consolidator?->company_name ?? '' }}</span></td>
                            </tr>
                            <tr>
                                <td>BATCH NO<span class="line">{{ $invoice->batchno ?? '' }}</span></td>
                            </tr>
                            <tr>
                                <td>BOX TYPE<span class="line">{{ $invoice->boxtype ?? '' }}</span> </td>
                            </tr>
                        </table>
                    </td>

                    <!-- Second main td: split into 2 -->
                    <td>
                        <table class="table-inner two-col">
                            <tr>
                                <td class="td-head">RECEIVER INFORMATION</td>
                            </tr>
                            <tr>
                                <td>NAME<span style="text-align:center; margin-left:5px;border-bottom: 1px solid #000;">{{ $invoice->receiver_name ?? '' }}</span></td>
                            </tr>               
                            <tr>
                                 <td colspan="2">ADDRESS<span style="text-align:center; margin-left:5px;border-bottom: 1px solid #000;">{{ $invoice->receiver_address ?? '' }}</span></td>
                            </tr>
                            <tr>
                                <td>PROVINCE <span style="text-align:center; margin-left:5px;border-bottom: 1px solid #000;">{{ $invoice->receiver_province ?? '' }}</span></td>
                                <td>CITY:<span style="text-align:center; margin-left:5px;border-bottom: 1px solid #000;">{{ $invoice->receiver_city ?? '' }}</span></td>
                            </tr>
                            <tr>
                                <td>BARANGAY<span style="text-align:center; margin-left:5px;border-bottom: 1px solid #000;">{{ $invoice->receiver_barangay ?? '' }}</span></td>
                                <td>POSTALCODE<span class="line">{{ $invoice->receiver_postalcode ?? '' }}</span></td>
                            </tr>
                            <tr>
                                <td>EMAIL<span class="line">{{ $invoice->receiver_email ?? '' }}</span></td>
                                <td>PHONE <span class="line">{{ $invoice->receiver_mobile_no ?? '' }}</span></td>
                            </tr>
                        </table>
                    </td>
                </tr>
            </table>

            <table class="table-main">
                <br>
                <span>Acknowledgement Receipt</span>
                <p style="text-align:justify; font-size:12px;">
                    This is to formally acknowledge that I have received the box/item(s) delivered by iCargoxpress
                    Delivery Inc.,
                    or picked up from our warehouse, in good condition. The package has been inspected upon delivery and
                    found
                    free of visible damage. By signing below, I confirm that the delivery was completed satisfactorily.
                </p>
            </table>
            <table class="table-main">
                <tr>
                    <td>
                        <table class="table-inner two-col">
                            <tr>
                                <td class="td-head">STATUS OF THE BOX UPON DELIVERY</td>
                            </tr>
                            <tr>
                                <td><input type="checkbox" id="sixside" name="sixside" @if (! empty($signed) && empty($signed['blank'])) checked @endif />
                                    <label for="sixside">SIX SIDE INSPECTED</label>
                                </td>
                            </tr>
                            <tr>
                                <td><input type="checkbox" id="good" name="good" @if (! empty($signed) && empty($signed['damaged']) && empty($signed['blank'])) checked @endif />
                                    <label for="good">IN GOOD CONDITION</label>
                                </td>
                            </tr>
                        </table>
                    </td>
                    <td>
                        <table class="table-inner two-col">
                            <tr>
                                <td>

                                    <textarea id="story" name="story" rows="5" cols="75">
REMARKS
{{ $signed['remarks'] ?? '' }}</textarea>
                                </td>

                            </tr>
                        </table>
                    </td>
                </tr>
            </table>


            <table class="table-main">
                <tr>
                    <td>
                        <table class="table-inner two-col">
                            <tr>
                                <td>DRIVER NAME<span class="line">{{ $driver->full_name ?? '' }}</span></td>
                                <td>ASSISTANT<span class="line">{{ $leadman->full_name ?? '' }}</span></td>
                            </tr>
                            <tr>
                                <td>DELIVERY DATE<span class="line">{{ $signed['date'] ?? '' }}</span></td>
                                <td>PLATE NO<span class="line">{{ $truck->plate_no ?? '' }}</span></td>
                            </tr>
                            <tr>
                                <td>TIME<span class="line">{{ $signed['time'] ?? '' }}</span></td>
                                <td>TRUCK<span class="line">{{ $signed['truck'] ?? '' }}</span></td>
                            </tr>
                            <tr>
                                <td colspan="2">SIGNATURE<span class="line">{{ $signed['staff'] ?? '' }}</span></td>
                            </tr>
                        </table>
                    </td>
                    <td>
                        <table class="table-inner two-col">
                            <tr>
                                <td colspan="2">RECIPIENT NAME<span class="line">{{ $signed['name'] ?? '' }}</span></td>

                            </tr>
                            <tr>
                                <td colspan="2">RELATIONSHIP TO SENDER <span class="line">{{ $signed['relationship'] ?? '' }}</span></td>
                            </tr>
                            <tr>
                                <td>ID TYPE<span class="line">{{ $signed['id_type'] ?? '' }}</span></td>
                                <td>ID NUMBER<span class="line">{{ $signed['id_number'] ?? '' }}</span></td>
                            </tr>
                            <tr>
                                <td colspan="2">SIGNATURE<span class="line">@if (! empty($signed['sig']))<img src="{{ $signed['sig'] }}" alt="" style="height: 34px; vertical-align: bottom;">@endif</span></td>
                            </tr>
                        </table>
                    </td>
                </tr>
            </table>
        </div>
    </div>
</body>

</html>
DISPATCH_FILE_END_24

# ---------------------------------------------------------------- routes/web.php
mkdir -p 'routes'
cat > 'routes/web.php' <<'DISPATCH_FILE_END_25'
<?php

use App\Http\Controllers\AiChatController;
use App\Http\Controllers\BoxPhotoController;
use App\Http\Controllers\DriverOfflineController;
use App\Http\Controllers\FuelController;
use App\Http\Controllers\InstallQrController;
use App\Http\Controllers\InvoiceController;
use App\Http\Controllers\LoadingListController;
use App\Http\Controllers\PwaController;
use App\Http\Controllers\TrackController;
use Illuminate\Foundation\Http\Middleware\ValidateCsrfToken;
use Illuminate\Foundation\Http\Middleware\VerifyCsrfToken;
use Illuminate\Support\Facades\Route;

// Printable delivery receipt. Only signed-in users (any panel) may print.
Route::get('/tripinv/{invoice}/printpdf', [InvoiceController::class, 'tripinvoice'])
    ->middleware('auth')
    ->whereNumber('invoice')
    ->name('invoicepdf');

// Several receipts at once (at most 15), one per page: /tripinv/print?ids=1,2,3
Route::get('/tripinv/print', [InvoiceController::class, 'bulk'])
    ->middleware('auth')
    ->name('invoicepdf.bulk');

// Part 121 (boards 151c, 151d): the receipt of a customer pickup (office only) and its proof photos
Route::get('/pickups/{release}/receipt', [App\Http\Controllers\PickupReceiptController::class, 'receipt'])
    ->middleware('auth')->whereNumber('release')->name('pickups.receipt');
Route::get('/pickups/waiting/{pickup}/receipt', [App\Http\Controllers\PickupReceiptController::class, 'waiting'])
    ->middleware('auth')->whereNumber('pickup')->name('pickups.waiting-receipt'); // Part 121d: before the pickup
Route::get('/pickups/{release}/proof/{what}', [App\Http\Controllers\PickupReceiptController::class, 'proof'])
    ->middleware('auth')->whereNumber('release')->whereIn('what', ['id', 'person', 'signature'])->name('pickups.proof');

// Install the Delivery panel as an app (PWA): manifest, icons, service worker and offline page.
Route::controller(PwaController::class)->group(function () {
    Route::get('/sw.js', 'serviceWorker')->name('pwa.sw');
    Route::get('/pwa/offline', 'offline')->name('pwa.offline');
    Route::get('/pwa/{panel}/manifest.webmanifest', 'manifest')->whereIn('panel', ['delivery', 'scan'])->name('pwa.manifest');
    Route::get('/pwa/{panel}/icon-{size}.png', 'icon')->whereIn('panel', ['delivery', 'scan'])->whereNumber('size')->name('pwa.icon');
    // Same files without a file ending: Plesk's nginx serves .js / .png / .webmanifest from disk
    // and never asks Laravel, so phones get a 404 and Android does not offer to install.
    Route::get('/pwa/sw', 'serviceWorker')->name('pwa.sw.plain');
    Route::get('/pwa/{panel}/manifest', 'manifest')->whereIn('panel', ['delivery', 'scan'])->name('pwa.manifest.plain');
    Route::get('/pwa/{panel}/icon/{size}', 'icon')->whereIn('panel', ['delivery', 'scan'])->whereNumber('size')->name('pwa.icon.plain');
});

Route::middleware('web')->group(function () {
    Route::get('/box-photos/{photo}.jpg', [BoxPhotoController::class, 'show'])->whereNumber('photo')->name('box-photos.show');
    Route::get('/box-photos/{photo}/download', [BoxPhotoController::class, 'download'])->whereNumber('photo')->name('box-photos.download');
});

// Driver app without signal: today's boxes for the phone, sending what was saved offline, and the offline page.
Route::middleware('web')->group(function () {
    Route::get('/delivery-offline/trip', [DriverOfflineController::class, 'trip'])->name('driver-offline.trip');
    Route::post('/delivery-offline/sync', [DriverOfflineController::class, 'sync'])->name('driver-offline.sync');
    Route::get('/delivery-offline', [DriverOfflineController::class, 'shell'])->name('driver-offline.shell');
});

// Customer chat: receivers ask about their own box (only while "Customer chat" is on in Admin → Settings → AI).
Route::middleware(['web', 'throttle:30,60'])->controller(AiChatController::class)->group(function () {
    Route::get('/ask-box', 'show')->name('ai-chat.show');
    Route::post('/ask-box', 'start')->name('ai-chat.start');
    Route::get('/ask-box/{token}', 'chat')->name('ai-chat.chat');
    Route::post('/ask-box/{token}', 'ask')->name('ai-chat.ask');
});

// Install QR codes for the phone apps (signed-in staff only): download, poster, stickers.
Route::middleware(['web', 'auth'])->controller(InstallQrController::class)->group(function () {
    Route::get('/install-qr/{app}.png', 'png')->whereIn('app', ['scan', 'driver'])->name('install-qr.png');
    Route::get('/install-qr/{app}/poster', 'poster')->whereIn('app', ['scan', 'driver'])->name('install-qr.poster');
    Route::get('/install-qr/{app}/stickers', 'stickers')->whereIn('app', ['scan', 'driver'])->name('install-qr.stickers');
});

// Part 97 (board 132c): warehouse transfer receipts in parts, and transfer lists
Route::middleware(['web', 'auth'])->get('/transfer-print/{trip}', [App\Http\Controllers\TransferPrintController::class, 'receipts'])
    ->whereNumber('trip')->name('transfer.print-receipts');
Route::middleware(['web', 'auth'])->get('/transfer-print/{trip}/choose', [App\Http\Controllers\TransferPrintController::class, 'choose'])
    ->whereNumber('trip')->name('transfer.print'); // Part 97e: the Print page in its own tab
Route::middleware(['web', 'auth'])->get('/transfer-lists', [App\Http\Controllers\TransferPrintController::class, 'lists'])->name('transfer.lists');

// Part 94 (board 130): a trip's receipts in load order, one part at a time (print limit); loading list as loaded (board 128).
Route::middleware(['web', 'auth'])->get('/trip-print/{trip}', [App\Http\Controllers\TripPrintController::class, 'receipts'])
    ->whereNumber('trip')->name('trip.print-receipts');
Route::middleware(['web', 'auth'])->get('/trip-loading/{trip}/as-loaded', [App\Http\Controllers\TripPrintController::class, 'loadedList'])
    ->whereNumber('trip')->name('trip.loading-list.as-loaded');

// Maps & routes: printed loading list of a trip (FRONT → MIDDLE → BACK).
Route::middleware(['web', 'auth'])->get('/trip-loading/{trip}', [LoadingListController::class, 'show'])
    ->whereNumber('trip')->name('trip.loading-list');

// Truck tracking: the Driver app sends locations during a trip; GPS trackers send to a secret link.
Route::middleware(['web', 'auth', 'throttle:240,1'])->post('/scan/box-photo', [App\Http\Controllers\ScanPhotoController::class, 'store'])->name('scan.box-photo');
Route::middleware(['web', 'auth', 'throttle:120,1'])->post('/delivery-track', [TrackController::class, 'driver'])->name('track.driver');
Route::middleware(['throttle:600,1'])->match(['get', 'post'], '/track/in/{token}', [TrackController::class, 'tracker'])
    ->withoutMiddleware([ValidateCsrfToken::class, VerifyCsrfToken::class, 'Illuminate\Foundation\Http\Middleware\PreventRequestForgery'])
    ->name('track.tracker');

// Part 47 · consolidator connectors call us (pull mode, hello). Signed with the pairing secret, no session.
Route::middleware(['throttle:240,1'])->prefix('api/connector/v1')->controller(App\Http\Controllers\ConnectorApiController::class)
    ->withoutMiddleware([ValidateCsrfToken::class, VerifyCsrfToken::class, 'Illuminate\Foundation\Http\Middleware\PreventRequestForgery'])
    ->group(function () {
        Route::get('/events', 'events')->name('connector-api.events');
        Route::post('/results', 'results')->name('connector-api.results');
        Route::get('/hello', 'hello')->name('connector-api.hello');
        Route::post('/explain', 'explain')->name('connector-api.explain');
    });

// Fuel › VAT: the month's fuel receipts for the accountant (signed-in staff, their own hub).
Route::get('/fuel/vat-export', [FuelController::class, 'vatExport'])->middleware(['web', 'auth'])->name('fuel.vat-export');
// Part 48 · Excel of section counts and hub counts
Route::get('/counts/export/{what}', [\App\Http\Controllers\CountExportController::class, 'download'])->middleware(['web', 'auth'])->whereIn('what', ['day', 'count', 'nowhere', 'hub', 'hubs'])->name('counts.export');

// Printable QR labels for the warehouse sections.
Route::get('/sections/labels', App\Http\Controllers\SectionLabelsController::class)->middleware(['web', 'auth'])->name('sections.labels');
// Part 89 (board 124): COMBO / SINGLE lane signs for the floor, and the combos of a container
Route::get('/sections/lane-signs', [App\Http\Controllers\LanesController::class, 'signs'])->middleware(['web', 'auth'])->name('sections.lane-signs');
Route::get('/containers/{container}/combos', [App\Http\Controllers\LanesController::class, 'combos'])->middleware(['web', 'auth'])->whereNumber('container')->name('containers.combos');

// Settings → Photo storage: open a copied photo (a temporary link to the bucket, or the file on this server).
Route::get('/photo-storage/open/{item}', function (int $item) {
    abort_unless(\Illuminate\Support\Facades\Auth::user()?->is_admin, 403);
    $i = \App\Models\Photos\PhotoTaskItem::findOrFail($item);
    $disk = str_starts_with($i->path, 'wms-v1/') ? 'old' : 'public';
    $key = $i->new_path ?: $i->path;
    $place = \App\Support\Photos\Storage\PhotoStore::placeOf($disk, $key);
    if ($place !== 'server') {
        return redirect()->away(\App\Support\Photos\Storage\PhotoStore::link($place, $key, 1));
    }

    return $i->source && is_file($i->source) ? response()->file($i->source) : abort(404);
})->name('photo-storage.open');

// Local only (PHOTOS_FAKE_BUCKETS=1): show a photo from a bucket that is a folder.
if (app()->environment('local') && env('PHOTOS_FAKE_BUCKETS')) {
    Route::get('/photo-storage/fake/{slot}/{key}', function (string $slot, string $key) {
        return response(\App\Support\Photos\Storage\PhotoStore::fs($slot)->get($key) ?? abort(404), 200, ['Content-Type' => 'image/jpeg']);
    })->where('key', '.*');
}

// Part 44: the signed delivery receipt, from the link in the receiver's SMS (no sign-in; the 10-letter code is the key).
Route::get('/r/{token}', function (string $token) {
    $s = \App\Models\DeliverySignature::where('token', strtolower($token))->firstOrFail();
    if (! $s->receipt_pdf || ! \Illuminate\Support\Facades\Storage::disk('public')->exists($s->receipt_pdf)) {
        \App\Support\Deliveries\SignedReceipt::make($s);
        $s->refresh();
    }
    if ($s->receipt_pdf && \Illuminate\Support\Facades\Storage::disk('public')->exists($s->receipt_pdf)) {
        return response(\Illuminate\Support\Facades\Storage::disk('public')->get($s->receipt_pdf), 200, [
            'Content-Type' => 'application/pdf',
            'Content-Disposition' => 'inline; filename="receipt-'.($s->tripinvoice?->invoice ?? $s->invoice_id).'.pdf"',
            'Cache-Control' => 'private, max-age=600',
            'X-Robots-Tag' => 'noindex',
        ]);
    }

    return response(\App\Support\Deliveries\SignedReceipt::html($s))->header('X-Robots-Tag', 'noindex');
})->where('token', '[A-Za-z0-9]{10}')->middleware('throttle:30,1')->name('signed-receipt');

// Part 51: a chat photo, only for the people who may see that chat (the file is on the photo disk: R2 when set up).
Route::middleware(['auth'])->get('/chat/photo/{message}/{n}', function (int $message, int $n) {
    $m = \App\Models\Chat\ChatMessage::with('thread')->findOrFail($message);
    abort_unless($m->thread && \App\Support\Chat\Chats::canSee(auth()->user(), $m->thread), 403);
    $path = ((array) $m->photos)[$n] ?? null;
    abort_unless($path && \Illuminate\Support\Facades\Storage::disk('box')->exists($path), 404);

    return response(\Illuminate\Support\Facades\Storage::disk('box')->get($path), 200, ['Content-Type' => 'image/jpeg', 'Cache-Control' => 'private, max-age=86400']);
})->whereNumber(['message', 'n'])->name('chat.photo');

// Part 52: the number on 💬 (Scan app and Driver app ask every 20 seconds); also marks the person online.
Route::middleware(['auth'])->get('/chat/unread', function () {
    $u = auth()->user();
    \App\Support\Chat\People::touch($u);

    return response()->json(['n' => \App\Support\Chat\Chats::ready() ? array_sum(\App\Support\Chat\Chats::unread($u)) : 0]);
})->name('chat.unread');
DISPATCH_FILE_END_25

# ---------------------------------------------------------------- tests/Feature/CustomerPickupPart121Test.php
mkdir -p 'tests/Feature'
cat > 'tests/Feature/CustomerPickupPart121Test.php' <<'DISPATCH_FILE_END_26'
<?php

use App\Filament\Scan\Pages\CustomerPickup as ScanPickup;
use App\Models\Boxes\BoxEvent;
use App\Models\Invoice;
use App\Models\Logistichub;
use App\Models\Pickups\CustomerPickup;
use App\Models\Tripinvoice;
use App\Models\User;
use App\Support\Boxes\Holds;
use App\Support\Pickups\CustomerPickups;
use Database\Seeders\DemoSeeder;
use Filament\Facades\Filament;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Illuminate\Http\UploadedFile;
use Illuminate\Support\Facades\Storage;
use Livewire\Livewire;

uses(RefreshDatabase::class);

/** Part 121 (boards 151–151d): customer pickup at a warehouse or partner hub, no trip. */
beforeEach(function () {
    $this->seed(DemoSeeder::class);
    Storage::fake('local');
    $this->admin = User::where('email', 'admin@example.com')->firstOrFail();
    $this->wh = User::where('email', 'warehouse@example.com')->firstOrFail();
    $this->co = User::where('email', 'company@example.com')->firstOrFail();
    // one customer with two boxes, both off the container and on no trip
    $this->b7 = Invoice::where('invoice', 'INV00007')->firstOrFail();
    $this->b8 = Invoice::where('invoice', 'INV00008')->firstOrFail();
    Invoice::whereIn('id', [$this->b7->id, $this->b8->id])->update(['set_key' => 'set-121', 'receiver_name' => 'Ana Ramos', 'is_assigned' => false, 'is_verified' => true]);
    $this->place = CustomerPickups::placeOf($this->wh);
    $this->sig = 'data:image/png;base64,'.base64_encode(base64_decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMB/6XqZ1sAAAAASUVORK5CYII='));
});

it('marks a customer for pickup, keeps the boxes off trips, and unmarks', function () {
    expect($this->place['type'])->toBe('warehouse');
    $n = CustomerPickups::mark(Invoice::whereIn('id', [$this->b7->id, $this->b8->id])->get(), $this->place, $this->wh, 'Called, coming Saturday');
    expect($n)->toBe(2)
        ->and(Holds::exclude(Invoice::query())->pluck('id')->all())->not->toContain($this->b7->id)->not->toContain($this->b8->id)
        ->and(CustomerPickups::waitingList($this->place)->first()['boxes'])->toBe(2)
        ->and(CustomerPickups::stateOf($this->b7->fresh(), $this->place))->toBe('here');

    // marking again does nothing
    expect(CustomerPickups::mark(Invoice::whereIn('id', [$this->b7->id])->get(), $this->place, $this->wh))->toBe(0);

    CustomerPickups::unmark(CustomerPickups::waitingOf($this->b7), $this->wh);
    expect(Holds::exclude(Invoice::query())->pluck('id')->all())->toContain($this->b7->id)->not->toContain($this->b8->id);
});

it('opens Customer pickups in Admin, Warehouse and the partner hub panel, and marks from the page', function () {
    $this->actingAs($this->wh);
    Filament::setCurrentPanel(Filament::getPanel('warehouse'));
    Livewire::test(\App\Filament\Warehouse\Pages\CustomerPickups::class)->assertOk()->assertSee('Customer pickups')
        ->callAction('mark', data: ['box' => $this->b7->id, 'boxes' => [$this->b7->id, $this->b8->id], 'note' => 'coming Saturday'])
        ->assertHasNoActionErrors()->assertSee('Ana Ramos')->call('setTab', 'released')->assertOk();
    expect(CustomerPickup::where('state', 'waiting')->count())->toBe(2);

    $this->actingAs($this->co);
    Filament::setCurrentPanel(Filament::getPanel('company'));
    Livewire::test(\App\Filament\Company\Pages\CustomerPickups::class)->assertOk()->assertDontSee('Ana Ramos'); // not their place

    $this->actingAs($this->admin);
    Filament::setCurrentPanel(Filament::getPanel('admin'));
    Livewire::test(\App\Filament\Pages\CustomerPickups::class)->assertOk()->assertSee('Ana Ramos')->assertSee('Where: All');
});

it('releases in the Scan app: scan + picture each box, ID, photos, signature → delivered, and the receipt is filled', function () {
    CustomerPickups::mark(Invoice::whereIn('id', [$this->b7->id, $this->b8->id])->get(), $this->place, $this->wh);
    $this->actingAs($this->wh);
    Filament::setCurrentPanel(Filament::getPanel('scan'));

    $page = Livewire::test(ScanPickup::class)->assertOk()->assertSee('Ana Ramos')
        ->call('openCustomer', $this->b7->id)->assertSet('screen', 'scan')->assertSet('customerBox', $this->b7->id)
        ->call('scanBox', 'INV00001')->assertSet('msg.tone', 'bad')                    // not her box
        ->call('scanBox', 'INV00007')->assertSet('msg.tone', 'ok')->call('photoQueued', $this->b7->id)
        ->call('toProof')->assertSet('screen', 'scan')                                  // INV00008 not scanned yet
        ->call('scanBox', 'INV00008')->call('photoQueued', $this->b8->id)->call('setCond', $this->b8->id, 'damaged')
        ->call('toProof')->assertSet('screen', 'proof')
        ->call('release')->assertHasErrors(['pickedBy', 'idType', 'idLast4', 'idPhoto', 'personPhoto', 'signature']);

    $page->set('pickedBy', 'Ben Ramos')->set('relationship', 'Family')->set('idType', 'Passport')->set('idLast4', '4821')
        ->set('idShot', UploadedFile::fake()->image('id.jpg'))->call('addIdShot')
        ->set('personShot', UploadedFile::fake()->image('p.jpg'))->call('addPersonShot')
        ->set('signature', $this->sig)
        ->call('release')->assertHasNoErrors()->assertSet('screen', 'done')->assertSee('2 boxes released');

    expect($this->b7->fresh()->is_delivered)->toBeTrue()->and($this->b8->fresh()->is_delivered)->toBeTrue()
        ->and(CustomerPickup::where('state', 'released')->count())->toBe(2)
        ->and(BoxEvent::where('invoice_id', $this->b7->id)->where('step', 'deliver')->where('title', 'like', 'Picked up at%')->exists())->toBeTrue();

    $fill = CustomerPickups::receiptFill($this->b8->fresh());
    expect($fill['name'])->toBe('Ben Ramos')->and($fill['id_number'])->toBe('•••• 4821')->and($fill['damaged'])->toBeTrue()
        ->and($fill['stamp'])->toStartWith('PICKED UP AT')->and($fill['sig'])->toStartWith('data:image/png');

    // as the receipt controller does: the driver, assistant and truck lines replaced (array_merge, not +)
    $html = view('invoices.pdfinvoice', array_merge(\App\Http\Controllers\InvoiceController::receiptData($this->b7->fresh()), [
        'driver' => (object) ['full_name' => 'Customer pickup'], 'leadman' => (object) ['full_name' => '—'],
        'truck' => (object) ['plate_no' => '—'], 'signed' => CustomerPickups::receiptFill($this->b7->fresh())]))->render();
    expect($html)->toContain('PICKED UP AT')->toContain('Customer pickup')->toContain('Passport')->toContain('Ben Ramos');

    // the plain delivery receipt has no stamp
    $plain = view('invoices.pdfinvoice', \App\Http\Controllers\InvoiceController::receiptData(Invoice::where('invoice', 'INV00001')->first()))->render();
    expect($plain)->not->toContain('PICKED UP AT');

    // the proof is for the office and this warehouse only
    $rel = \App\Models\Pickups\CustomerPickupRelease::firstOrFail();
    $this->get(route('pickups.proof', ['release' => $rel->id, 'what' => 'id']))->assertOk();
    $this->actingAs($this->co)->get(route('pickups.proof', ['release' => $rel->id, 'what' => 'id']))->assertForbidden();
});

it('releases at a partner hub: the hub box is delivered on its hub row', function () {
    $hub = Logistichub::findOrFail($this->co->logistichub_id);
    $box = Invoice::where('invoice', 'INV00011')->firstOrFail();
    // the box came to the hub on a trip from the warehouse
    $t = Tripinvoice::create(['invoice' => $box->invoice, 'invoice_id' => $box->id, 'deliverylog_id' => \App\Models\Deliverylog::firstOrFail()->id, 'is_loaded' => true, 'logistichub_id' => $hub->id]);
    $place = CustomerPickups::placeOf($this->co);
    expect($place)->toBe(['type' => 'hub', 'id' => $hub->id])->and(CustomerPickups::stateOf($box, $place))->toBe('here');

    $rel = CustomerPickups::release($place, [$box->id => 'good'], ['picked_by' => 'Elmer Sy', 'relationship' => 'Receiver', 'id_type' => 'UMID', 'id_last4' => '1234'], $this->co);
    expect($rel->boxes)->toBe(1)->and($t->fresh()->is_delivered)->toBeTrue()->and($box->fresh()->is_delivered)->toBeTrue()
        ->and(CustomerPickup::where('invoice_id', $box->id)->value('note'))->toBe('Walk-in');

    // a box not here cannot be released
    $far = Invoice::where('invoice', 'INV00012')->firstOrFail();
    expect(fn () => CustomerPickups::release($place, [$far->id => 'good'], ['picked_by' => 'X', 'relationship' => 'Other', 'id_type' => 'UMID', 'id_last4' => '9999'], $this->co))
        ->toThrow(InvalidArgumentException::class);
});

it('prints the receipt before the pickup from Waiting: stamped FOR PICKUP, lines blank (Part 121d, board 151e)', function () {
    CustomerPickups::mark(Invoice::whereIn('id', [$this->b7->id, $this->b8->id])->get(), $this->place, $this->wh, 'Coming Saturday');
    $p = CustomerPickup::where('state', 'waiting')->orderBy('id')->firstOrFail();

    $pages = \App\Http\Controllers\PickupReceiptController::waitingPages($p);
    expect($pages)->toHaveCount(2)
        ->and($pages[0])->toContain('FOR PICKUP AT')->toContain('Customer pickup')->toContain('For customer pickup at')->toContain('Coming Saturday')
        ->not->toContain('PICKED UP AT')->not->toMatch('/name="sixside"\s+checked/');

    // the office page shows the button; another place may not print it
    $this->actingAs($this->wh);
    Filament::setCurrentPanel(Filament::getPanel('warehouse'));
    Livewire::test(\App\Filament\Warehouse\Pages\CustomerPickups::class)->assertSee(route('pickups.waiting-receipt', ['pickup' => $p->id]), false);
    $this->actingAs($this->co)->get(route('pickups.waiting-receipt', ['pickup' => $p->id]))->assertForbidden();
});

it('lets Admin pick a warehouse or a partner hub, not the company’s own hub (Part 121e)', function () {
    $own = Logistichub::where('is_company', false)->firstOrFail();
    $partner = Logistichub::where('is_company', true)->firstOrFail();
    $keys = array_keys(CustomerPickups::places());
    expect($keys)->toContain('warehouse:'.$this->wh->warehouse_id)->toContain('hub:'.$partner->id)->not->toContain('hub:'.$own->id);

    // marked by Admin for the warehouse: the warehouse panel sees it
    CustomerPickups::mark(Invoice::whereIn('id', [$this->b7->id])->get(), ['type' => 'warehouse', 'id' => (int) $this->wh->warehouse_id], $this->admin);
    expect(CustomerPickups::waitingList(CustomerPickups::placeOf($this->wh))->count())->toBe(1);
});

it('counts the box scanned to find the customer: camera first, no Start step (Part 121g, board 152)', function () {
    CustomerPickups::mark(Invoice::whereIn('id', [$this->b7->id, $this->b8->id])->get(), $this->place, $this->wh);
    $this->actingAs($this->wh);
    Filament::setCurrentPanel(Filament::getPanel('scan'));
    $page = Livewire::test(ScanPickup::class)->assertOk()->assertSee('Scan a box of the customer')
        ->call('scanCode', 'INV00008')->assertSet('customerBox', $this->b8->id)->assertSet('screen', 'scan')
        ->assertSee('box 1 of 2')->assertSee('Take picture');
    expect($page->get('picked')[$this->b8->id]['scanned'])->toBeTrue()
        ->and($page->get('picked')[$this->b7->id]['scanned'])->toBeFalse();
    $page->call('scanCode', 'INV00007')->assertSee('box 2 of 2')->call('backToList')->assertSet('customerBox', null);
});
DISPATCH_FILE_END_26

# ---------------------------------------------------------------- tests/Feature/PickingTest.php
mkdir -p 'tests/Feature'
cat > 'tests/Feature/PickingTest.php' <<'DISPATCH_FILE_END_27'
<?php

use App\Filament\Scan\Pages\ScanApp;
use App\Filament\Warehouse\Pages\Picking as WarehousePicking;
use App\Models\Boxes\WhSection;
use App\Models\Deliverylog;
use App\Models\Invoice;
use App\Models\Tripinvoice;
use App\Models\Truck;
use App\Models\User;
use App\Support\ScanModes;
use App\Support\Trips\Picking;
use Database\Seeders\DemoSeeder;
use Filament\Facades\Filament;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Illuminate\Support\Facades\DB;
use Livewire\Livewire;

uses(RefreshDatabase::class);

beforeEach(function () {
    $this->seed(DemoSeeder::class);
    $this->wh = User::with('panelcategory')->where('email', 'warehouse@example.com')->firstOrFail();
    $this->ben = $this->wh->replicate()->forceFill(['email' => 'ben@pick.test', 'first_name' => 'Ben']);
    $this->ben->save();
    $this->carla = $this->wh->replicate()->forceFill(['email' => 'carla@pick.test', 'first_name' => 'Carla']);
    $this->carla->save();
    $hub = (int) $this->wh->logistichub_id;
    $this->sec = WhSection::create(['warehouse_id' => $this->wh->warehouse_id, 'code' => 'C', 'name' => 'Nueva Ecija', 'color' => '#1d6fb8', 'sort' => 1, 'is_active' => true]);
    $this->trip = Deliverylog::create(['trip_number' => 'PK1', 'logistichub_id' => $hub, 'assigned_to' => $hub, 'truck_id' => Truck::where('logistichub_id', $hub)->value('id'),
        'is_active' => true, 'departure_date' => today(), 'trip_day' => today(), 'eta' => today(), 'user_id' => $this->wh->id]);
    $base = Invoice::firstOrFail();
    $this->rows = collect(['PK01' => '09170000001', 'PK02' => '09170000001', 'PK03' => '09170000003', 'PK04' => '09170000004'])->map(function ($phone, $no) use ($base) {
        $i = $base->replicate();
        $i->forceFill(['invoice' => $no, 'receiver_mobile_no' => $phone, 'receiver_name' => 'R '.$phone, 'wh_section_id' => $this->sec->id, 'set_key' => null, 'is_delivered' => false])->save();

        return Tripinvoice::create(['invoice' => $no, 'invoice_id' => $i->id, 'deliverylog_id' => $this->trip->id, 'logistichub_id' => $this->trip->logistichub_id, 'is_loaded' => false, 'is_delivered' => false]);
    });
    $this->other = Deliverylog::create(['trip_number' => 'PK2', 'logistichub_id' => $hub, 'assigned_to' => $hub, 'is_active' => true, 'departure_date' => today(), 'trip_day' => today(), 'eta' => today(), 'user_id' => $this->wh->id]);
    $i = $base->replicate();
    $i->forceFill(['invoice' => 'PK99', 'wh_section_id' => $this->sec->id])->save();
    Tripinvoice::create(['invoice' => 'PK99', 'invoice_id' => $i->id, 'deliverylog_id' => $this->other->id, 'logistichub_id' => $hub, 'is_loaded' => false]);
});

it('adds Pick boxes to the Scan app for the warehouse and partner hubs', function () {
    expect(ScanModes::for($this->wh))->toHaveKey('pick')
        ->and(ScanModes::for(tap($this->wh->replicate()->forceFill(['email' => 'hub@pick.test', 'panelcategory_id' => \App\Models\Panelcategory::where('code', 'co')->value('id')]))->save()->load('panelcategory')))->toHaveKey('pick');
});

it('suggests free pickers, about one for 40 boxes, the truck crew first', function () {
    DB::table('truckcrews')->insert(['truck_id' => $this->trip->truck_id, 'crew' => $this->carla->id, 'user_id' => $this->wh->id]);
    $s = Picking::suggest($this->trip);
    expect($s['ids'])->toBe([$this->carla->id])->and($s['why'])->toContain('4 boxes: 1 picker');

    Picking::assign($this->other, [$this->carla->id], $this->wh);
    expect(Picking::suggest($this->trip)['ids'])->not->toContain($this->carla->id); // busy on PK2
});

it('picks on many phones: combo n of m, already picked, not for this trip, undo, not found', function () {
    Picking::assign($this->trip, [$this->ben->id, $this->carla->id], $this->wh);

    $r = Picking::scan($this->trip, $this->ben, 'PK01');
    expect($r['title'])->toBe('Picked · combo 1 of 2')->and($r['why'])->toContain('PK02 in section C');
    expect(Picking::scan($this->trip, $this->carla, 'PK02')['title'])->toBe('Picked · combo complete (2)');
    expect(Picking::scan($this->trip, $this->carla, 'PK01')['title'])->toBe('Already picked by Ben');
    expect(Picking::scan($this->trip, $this->ben, 'PK01')['title'])->toBe('You already picked this');
    $bad = Picking::scan($this->trip, $this->ben, 'PK99');
    expect($bad['tone'])->toBe('bad')->and($bad['why'])->toContain('PK2')->and($bad['why'])->toContain('section C');

    $row = $this->rows['PK03'];
    Picking::scan($this->trip, $this->ben, 'PK03');
    expect(Picking::undo($this->trip, $row->id, $this->ben))->toBeTrue()
        ->and($row->fresh()->picked_at)->toBeNull();
    Picking::notFound($this->trip, $this->rows['PK04']->id, $this->carla);
    expect(Picking::progress($this->trip))->toBe(['total' => 4, 'picked' => 2, 'missing' => 1])
        ->and(DB::table('pick_logs')->where('deliverylog_id', $this->trip->id)->pluck('what')->all())
        ->toContain('picked', 'undone', 'not_found', 'wrong', 'assigned');
});

it('lets a picker take a trip with no picker in the Scan app, and scan there', function () {
    $this->actingAs($this->ben);
    Filament::setCurrentPanel(Filament::getPanel('scan'));
    Picking::assign($this->other, [$this->carla->id], $this->wh); // PK2 is Carla's: not shown to Ben

    $lw = Livewire::test(ScanApp::class)->call('open', 'pick')->assertSet('screen', 'pick')
        ->assertSee('Take this trip')->assertSee('PK1')->assertDontSee('PK2');
    $lw->call('takeTrip', $this->trip->id)->assertSet('screen', 'scan')->assertSee('Section C')->assertSee('Next: Section C')->assertSee('List ˄')->assertSee('4 left in all');
    expect(Picking::isPicker($this->trip, $this->ben))->toBeTrue()
        ->and(Picking::take($this->trip, $this->carla))->toBeFalse(); // already taken

    $lw->call('scan', 'PK03')->assertSet('pickResult.title', 'Picked ✓')->assertSee('↶ Undo')->assertSee('Last: PK03 ✓')->assertSet('pickSeq', 1);
    $lw->call('scan', 'PK99')->assertSee('Stays until the next scan or OK')->assertSee('OK')->assertSet('pickSeq', 2);
    $lw->call('scan', 'PK99')->assertSet('pickSeq', 3); // the same message again still shows again
    $lw->call('undoPick', $this->rows['PK03']->id)->assertSet('pickResult.title', '↶ Undone · back on the list');

    // next time: his one trip opens by itself
    Livewire::test(ScanApp::class)->call('open', 'pick')->assertSet('screen', 'scan')->assertSet('choice', $this->trip->id);
});

it('shows the office Picking page with Use suggestion, pickers and status', function () {
    $this->actingAs($this->wh);
    Filament::setCurrentPanel(Filament::getPanel('warehouse'));
    Livewire::test(WarehousePicking::class)->assertSee('PK1')->assertSee('Give it a picker')->assertSee('✦ Suggested')
        ->call('useSuggestion', $this->trip->id)->assertSee('Waiting for pickers');
    expect(Picking::pickers($this->trip))->toHaveCount(1);

    $p = Picking::pickers($this->trip)->first();
    Picking::scan($this->trip, $p, 'PK01');
    Livewire::test(WarehousePicking::class)->assertSee('Picking')->assertSee('PK01 picked')
        ->call('undo', $this->rows['PK01']->id);
    expect($this->rows['PK01']->fresh()->picked_at)->toBeNull();
});

it('picks the boxes of a warehouse trip even when its hub row is flagged as a company hub (Part 121f)', function () {
    \App\Models\Logistichub::whereKey($this->trip->logistichub_id)->update(['is_company' => true]);
    $r = Picking::scan($this->trip->fresh(), $this->wh, 'PK01');
    expect($r['status'])->toBe('success')->and($r['title'])->not->toContain('Not for');

    // a box already loaded on this trip is not "Not for this trip"
    $this->rows['PK03']->forceFill(['is_loaded' => true])->save();
    $r = Picking::scan($this->trip->fresh(), $this->wh, 'PK03');
    expect($r['title'])->toBe('Already loaded on PK1');
});
DISPATCH_FILE_END_27

echo "▶ Updating the database"
php artisan migrate --force

echo "▶ Clearing caches"
php artisan optimize:clear
php artisan filament:optimize-clear >/dev/null 2>&1 || true   # Part 119: new pages show up
php artisan queue:restart >/dev/null 2>&1 || true   # the worker picks up the new code

echo "▶ Running the tests"
if php artisan list --raw 2>/dev/null | grep -q "^test "; then php artisan test --filter="CustomerPickupPart121Test|PickingTest" || echo "Some tests failed — send the red text for help."; else echo "  (tests skipped: the test tools are not installed here)"; fi

# Part 119: on the server, cache settings, routes, views and Filament again (faster pages). Never on a computer with the test tools.
echo "▶ Caching for speed"
if php artisan list --raw 2>/dev/null | grep -q "^test "; then echo "  (skipped here: only on the server)"; elif [ "${NO_CACHE:-0}" = 1 ]; then echo "  (left off: see above)"; else
  if php artisan optimize >/dev/null 2>&1 && php artisan filament:optimize >/dev/null 2>&1 && php artisan route:list >/dev/null 2>&1; then echo "  ✓ settings, routes, views and Filament cached"
  else php artisan optimize:clear >/dev/null 2>&1 || true; php artisan filament:optimize-clear >/dev/null 2>&1 || true; echo "  ⚠ caching did not work, so it is left off (the system works as before)"; fi
fi

echo
echo "✓ Done. Backup: $BACKUP"
