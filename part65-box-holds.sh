#!/usr/bin/env bash
#
# Dispatch System — Part 65: box holds in Box issues
# Only the files changed in this step; the rest of your project is left as it is.
#
#   cd ~/Desktop/Project/DispatchSystem
#   bash ~/Desktop/Project/part65-box-holds.sh

set -euo pipefail
[ -f artisan ] || { echo "Run this from inside your DispatchSystem project folder (the one with 'artisan')."; exit 1; }

STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP="../DispatchSystem-backup-$STAMP.tar.gz"
echo "▶ Backing up the project to $BACKUP"
tar -czf "$BACKUP" --exclude=vendor --exclude=node_modules --exclude=storage/logs .

echo "▶ Writing 28 files"

# ---------------------------------------------------------------- app/Console/Commands/HoldsDue.php
mkdir -p 'app/Console/Commands'
cat > 'app/Console/Commands/HoldsDue.php' <<'DISPATCH_FILE_END_0'
<?php

namespace App\Console\Commands;

use App\Models\User;
use App\Support\Boxes\Holds;
use Filament\Actions\Action;
use Filament\Notifications\Notification;
use Illuminate\Console\Command;

/** Part 65: every morning, tell the office which holds end today or are past (Release, Extend or Picked up). */
class HoldsDue extends Command
{
    protected $signature = 'holds:due';

    protected $description = 'Tell the office which box holds end today or are past';

    public function handle(): int
    {
        if (! Holds::ready()) {
            return self::SUCCESS;
        }
        $due = Holds::dueQuery()->with('container:id,warehouse_id')->get();
        if ($due->isEmpty()) {
            $this->info('No hold ends today.');

            return self::SUCCESS;
        }
        $users = User::with('panelcategory')->get()->filter(fn (User $u) => in_array($u->panelcategory?->code, ['adm', 'whse'], true));
        $sent = 0;
        foreach ($users as $u) {
            $admin = $u->panelcategory?->code === 'adm';
            $mine = $admin ? $due : $due->filter(fn ($h) => (int) $h->container?->warehouse_id === (int) $u->warehouse_id);
            if ($mine->isEmpty()) {
                continue;
            }
            Notification::make()
                ->title($mine->count().' '.str('hold')->plural($mine->count()).' end today or are past')
                ->body($mine->take(5)->pluck('invoice')->join(', ').($mine->count() > 5 ? ' …' : '').'. Release, extend or picked up.')
                ->icon('heroicon-o-pause-circle')->warning()
                ->actions([Action::make('open')->label('Open Box issues')->url(url(($admin ? '' : '/warehouse').'/invoiceissues'))])
                ->sendToDatabase($u);
            $sent++;
        }
        $this->info($due->count().' due · told '.$sent.' people');

        return self::SUCCESS;
    }
}
DISPATCH_FILE_END_0

# ---------------------------------------------------------------- app/Filament/Concerns/ScansInvoices.php
mkdir -p 'app/Filament/Concerns'
cat > 'app/Filament/Concerns/ScansInvoices.php' <<'DISPATCH_FILE_END_1'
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
            // Part 65: a box on hold is not picked, sorted or loaded
            if ($this->holdStep() === 'block' && ($hold = $this->heldFor($code))) {
                $this->scanResult('danger', 'ON HOLD · do not load. Put it aside. '.\App\Support\Boxes\Holds::line($hold).'.', Invoice::find($hold->invoice_id));
            } else {
                $this->handleScan($code);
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
            default => null,
        };
    }

    /** Part 65: the hold on the scanned box, when every box with this number not delivered is on hold. */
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
DISPATCH_FILE_END_1

# ---------------------------------------------------------------- app/Filament/Delivery/Pages/Dashboard.php
mkdir -p 'app/Filament/Delivery/Pages'
cat > 'app/Filament/Delivery/Pages/Dashboard.php' <<'DISPATCH_FILE_END_2'
<?php

namespace App\Filament\Delivery\Pages;

use App\Enums\FailedDeliveryReason;
use App\Enums\UndoDeliveryReason;
use App\Models\Maps\GeoPlace;
use App\Models\Maps\TripStop;
use App\Models\Tripinvoice;
use App\Services\TripAssignment;
use App\Support\Ai\Ai;
use App\Support\Ai\AiUnavailable;
use App\Support\Ai\Risk;
use App\Support\Ai\VoiceNote;
use App\Support\DriverTrip;
use App\Support\Photos\PhotoShrinker;
use App\Support\Tracking\TrackSettings;
use BackedEnum;
use Filament\Actions\Action;
use Filament\Forms\Components\Radio;
use Filament\Forms\Components\Textarea;
use Filament\Notifications\Notification;
use Filament\Pages\Dashboard as BaseDashboard;
use Filament\Schemas\Components\Utilities\Get;
use Filament\Support\Icons\Heroicon;
use Illuminate\Contracts\Support\Htmlable;
use Illuminate\Support\Facades\Auth;
use Illuminate\Support\Facades\Storage;
use Illuminate\Support\Str;
use Livewire\Attributes\Locked;
use Livewire\Attributes\Url;
use Livewire\Features\SupportFileUploads\TemporaryUploadedFile;

/**
 * The Driver app: one phone screen. Today (trip, progress, where to go next),
 * Boxes (to deliver / delivered / not delivered), and Scan → deliver with
 * several proof photos, or can't deliver with a reason. Delivering, not-delivered
 * and undo go through App\Services\TripAssignment like everywhere else.
 */
class Dashboard extends BaseDashboard
{
    protected string $view = 'filament.delivery.pages.driver-app';

    /** home, list, scan */
    #[Url(as: 'view')]
    public string $screen = 'home';

    /** Boxes list: todo, delivered, missed */
    public string $tab = 'todo';

    public string $search = '';

    /** The scanned box (tripinvoice id) and what the bottom sheet shows: found, deliver, miss, wrong */
    #[Locked]
    public ?int $boxId = null;

    #[Locked]
    public ?string $sheet = null;

    #[Locked]
    public ?string $wrongText = null;

    /** Two boxes with one number on the trip (board 57): the tripinvoice ids to pick from by receiver. */
    public array $whichIds = [];

    /** The scanned number while asking Which one? */
    public ?string $whichCode = null;

    /** Board 68: another box was read while a delivery was open; the open sheet stays. */
    public ?string $otherCode = null;

    // Part 44 (boards 69, 70, 70b): box condition, and the receipt signed on the phone
    public string $condition = 'good';

    public array $damage = [];

    public string $damageNote = '';

    /** paper = the receiver signs the paper receipt (like today) · phone = signs on this phone */
    public string $receipt = 'paper';

    public ?string $paperWhy = null;

    public string $signName = '';

    public ?string $signRel = null;

    /** The signature pad as a PNG data URL. */
    public ?string $signature = null;

    public bool $cantSign = false;

    public ?float $signLat = null;

    public ?float $signLng = null;

    /** Can't deliver · asked for another day: the day the receiver picked. */
    public ?string $nextOn = null;

    /** The signed receipt of the box just delivered (its link code). */
    public ?string $justReceipt = null;

    /** Photos already uploaded for the open sheet (paths on the public disk). */
    #[Locked]
    public array $photos = [];

    /** @var TemporaryUploadedFile|null */
    public $upload = null;

    public ?string $reason = null;

    public string $note = '';

    /** Just delivered: shows the green bar with Undo. */
    #[Locked]
    public ?int $justDelivered = null;

    #[Locked]
    public int $justPhotos = 0;

    public function mount(): void
    {
        if (request()->boolean('scan')) {
            $this->screen = 'scan';
        } elseif (request()->boolean('list')) {
            $this->screen = 'list';
        }
        if (! in_array($this->screen, ['home', 'list', 'scan'], true)) {
            $this->screen = 'home';
        }
    }

    protected function driverTrip(): DriverTrip
    {
        return once(fn () => DriverTrip::for(Auth::user()));
    }

    // ------------------------------------------------------------------ moving around

    public function go(string $screen): void
    {
        if (in_array($screen, ['home', 'list', 'scan'], true)) {
            $this->screen = $screen;
            $this->closeSheet();
            $this->justDelivered = null;
        }
    }

    /** Tap an area on Today: open the boxes list filtered to it. */
    public function area(string $term): void
    {
        $this->search = $term;
        $this->tab = 'todo';
        $this->go('list');
    }

    public function setTab(string $tab): void
    {
        $this->tab = in_array($tab, ['todo', 'delivered', 'missed'], true) ? $tab : 'todo';
    }

    public function closeSheet(): void
    {
        $this->deleteUnusedPhotos();
        $this->reset('boxId', 'sheet', 'wrongText', 'photos', 'upload', 'reason', 'note', 'whichIds', 'whichCode', 'otherCode');
        $this->resetProof();
    }

    protected function resetProof(): void
    {
        $this->reset('condition', 'damage', 'damageNote', 'receipt', 'paperWhy', 'signName', 'signRel', 'signature', 'cantSign', 'signLat', 'signLng', 'nextOn');
    }

    public function setCondition(string $c): void
    {
        $this->condition = $c === 'damaged' ? 'damaged' : 'good';
        if ($this->condition === 'damaged') {
            $this->receipt = 'phone'; // the receiver signs that they saw the damage
        }
    }

    public function toggleDamage(string $d): void
    {
        if (! isset(\App\Models\DeliverySignature::DAMAGE[$d])) {
            return;
        }
        $this->damage = in_array($d, $this->damage, true) ? array_values(array_diff($this->damage, [$d])) : [...$this->damage, $d];
    }

    public function setReceipt(string $r): void
    {
        $this->receipt = $this->condition === 'damaged' || $r === 'phone' ? 'phone' : 'paper';
    }

    /** Board 68: the driver chose to leave the open delivery and open the other box that was read. */
    public function openOther(): void
    {
        $code = $this->otherCode;
        $this->otherCode = null;
        if ($code) {
            $this->closeSheet();
            $this->scan($code);
        }
    }

    /** Board 62: the RoRo driver pressed the next step (Leaving for the port, On the ship, Off the ship, Arrived at a hub). */
    public function roroStep(string $key): void
    {
        $trip = $this->driverTrip()->trip;
        $s = \App\Support\Shipping\SeaTrucks::roroFor($trip);
        if ($s && \App\Support\Shipping\SeaTrucks::roroStep($s, (int) $trip->id, $key)) {
            \Filament\Notifications\Notification::make()->title('Saved: '.(\App\Support\Shipping\SeaTrucks::roroNext($s->fresh(), (int) $trip->id)[1] ?? 'all hubs reached').' is next')->success()->send();
        }
    }

    /** Which one? The driver picked the receiver's name. */
    public function pickBox(int $id): void
    {
        $box = in_array($id, $this->whichIds, true) ? $this->driverTrip()->boxes()->whereKey($id)->first() : null;
        if (! $box || $box->is_delivered) {
            return;
        }
        $this->reset('whichIds', 'whichCode');
        $this->boxId = $box->id;
        $this->sheet = 'found';
    }

    /** The open box, re-checked to be on this driver's trip. */
    protected function box(): ?Tripinvoice
    {
        return $this->boxId ? $this->driverTrip()->boxes()->with('invdata')->find($this->boxId) : null;
    }

    // ------------------------------------------------------------------ scan

    /** Called by the camera, the typed box number, or a tap on a box in the list. */
    public function scan(string $code): void
    {
        $code = trim(preg_replace('/[\x00-\x1F\x7F]+/u', '', $code));
        if ($code === '') {
            return;
        }

        // Board 68: a box read by accident never closes a delivery that is being done.
        if (in_array($this->sheet, ['deliver', 'miss'], true) && ($open = $this->box())) {
            $same = strcasecmp($code, (string) $open->invoice) === 0
                || strcasecmp($code, (string) $open->invdata?->invoice) === 0;
            if (! $same) {
                $this->otherCode = $code;
                $this->dispatch('driver-app-buzz', ok: false);
            }

            return;
        }

        $this->closeSheet();
        $this->justDelivered = null;
        $this->screen = 'scan';

        if (! $this->driverTrip()->trip) {
            $this->wrongText = "You're not on a trip right now.";
            $this->sheet = 'wrong';
            $this->sayDriver('not_yours');

            return;
        }

        $all = $this->driverTrip()->boxes()->with('invdata')
            ->where(fn ($q) => $q->where('invoice', $code)->orWhereHas('invdata', fn ($r) => $r->where('invoice', $code)))
            ->latest('id')->get();
        $open = $all->reject(fn ($b) => $b->is_delivered);
        if ($open->count() > 1) {
            // two boxes with this number on the truck: the driver picks the receiver on the sticker (board 57)
            $this->whichIds = $open->pluck('id')->map(fn ($i) => (int) $i)->values()->all();
            $this->whichCode = $code;
            $this->sheet = 'which';
            $this->dispatch('driver-app-buzz', ok: true);

            return;
        }
        $box = $open->first() ?? $all->first();

        if (! $box) {
            $this->wrongText = "{$code} is not on your truck. Keep it aside and tell the office.";
            $this->sheet = 'wrong';
            $this->dispatch('driver-app-buzz', ok: false);
            $this->sayDriver('not_yours');

            return;
        }
        if ($box->is_delivered) {
            $this->wrongText = "{$code} is already delivered.";
            $this->sheet = 'wrong';
            $this->dispatch('driver-app-buzz', ok: false);
            $this->sayDriver('already');

            return;
        }

        $this->boxId = $box->id;
        $this->sheet = 'found';
        $this->dispatch('driver-app-buzz', ok: true);
    }

    public function openBox(int $id): void
    {
        $box = $this->driverTrip()->boxes()->find($id);
        if ($box) {
            // straight to this box, even when another box shares its number
            $this->closeSheet();
            $this->screen = 'scan';
            if ($box->is_delivered) {
                $this->scan($box->invoice);

                return;
            }
            $this->boxId = $box->id;
            $this->sheet = 'found';
        }
    }

    public function startDeliver(): void
    {
        if ($this->box() && ! $this->box()->is_delivered) {
            $this->sheet = 'deliver';
            $this->photos = [];
            $this->resetProof();
            $this->signName = Str::title((string) $this->box()->invdata?->receiver_name);
        }
    }

    public function startMiss(): void
    {
        if ($this->box() && ! $this->box()->is_delivered) {
            $this->sheet = 'miss';
            $this->photos = [];
            $this->reason = FailedDeliveryReason::NoOneHome->value;
            $this->nextOn = null;
        }
    }

    /** Driver voice note: what the driver said becomes the reason and the note. */
    public function voiceFill(string $said): void
    {
        $said = trim($said);
        if ($said === '' || $this->sheet !== 'miss') {
            return;
        }
        try {
            $out = VoiceNote::parse($said);
            if ($out['reason']) {
                $this->reason = $out['reason'];
            }
            $this->note = $out['note'] ?: $said;
        } catch (AiUnavailable $e) {
            $this->note = Str::limit($said, 480, '');
            Notification::make()->title('Saved what you said as the note')->body($e->getMessage())->warning()->send();
        }
    }

    public function backToBox(): void
    {
        $this->deleteUnusedPhotos();
        $this->photos = [];
        $this->sheet = $this->box() ? 'found' : null;
    }

    // ------------------------------------------------------------------ photos

    /** Called by the browser after a (shrunk) photo is uploaded. */
    public function savePhoto(): void
    {
        $box = $this->box();
        if (! $box || ! in_array($this->sheet, ['deliver', 'miss'], true)) {
            $this->reset('upload');

            return;
        }
        if ($this->sheet === 'miss' && count($this->photos) >= 3) {
            $this->reset('upload');

            return;
        }

        $this->validate(['upload' => 'required|image|max:12288'], ['upload.image' => 'That file is not a photo.']);

        $dir = \App\Support\Photos\Storage\PhotoFolders::dir($this->sheet === 'deliver' ? 'delivery' : 'not-delivered', $box->invoice);
        $path = $this->upload->store($dir, 'public');
        PhotoShrinker::file('public', $path); // the phone could not make it smaller: do it here
        $this->photos[] = $path;
        $this->reset('upload');
    }

    public function removePhoto(int $index): void
    {
        if (isset($this->photos[$index])) {
            Storage::disk('public')->delete($this->photos[$index]);
            unset($this->photos[$index]);
            $this->photos = array_values($this->photos);
        }
    }

    protected function deleteUnusedPhotos(): void
    {
        foreach ($this->photos as $path) {
            Storage::disk('public')->delete($path);
        }
    }

    // ------------------------------------------------------------------ deliver / can't deliver

    public function confirmDelivered(): void
    {
        $box = $this->box();
        if (! $box || $box->is_delivered) {
            $this->closeSheet();

            return;
        }
        // Part 65: on hold: not delivered, it goes back to the warehouse
        if ($hold = \App\Support\Boxes\Holds::of((int) $box->invoice_id)) {
            Notification::make()->title('ON HOLD · do not deliver')->body('Bring it back to the warehouse. '.\App\Support\Boxes\Holds::line($hold).'.')->danger()->persistent()->send();

            return;
        }
        if ($this->photos === []) {
            Notification::make()->title('Take at least one photo first')->warning()->send();

            return;
        }
        $damaged = $this->condition === 'damaged';
        if ($damaged && count($this->photos) < 2) {
            Notification::make()->title('Damaged: take 2 photos')->body('The whole box, and the damage up close.')->warning()->send();

            return;
        }
        $sig = null;
        if ($damaged || $this->receipt === 'phone') {
            if (! $damaged && ! $this->paperWhy) {
                Notification::make()->title('Why is there no paper receipt?')->warning()->send();

                return;
            }
            try {
                $sig = \App\Support\Deliveries\DeliveryProof::record($box, Auth::user(), [
                    'why' => $damaged ? 'damaged' : 'no_paper', 'paper_reason' => $this->paperWhy,
                    'recipient_name' => $this->signName, 'relationship' => $this->signRel,
                    'damage' => $this->damage, 'damage_note' => $this->damageNote,
                    'cant_sign' => $this->cantSign, 'signature' => $this->signature,
                    'lat' => $this->signLat, 'lng' => $this->signLng,
                ]);
            } catch (\DomainException $e) {
                Notification::make()->title($e->getMessage())->warning()->send();

                return;
            }
        }

        // Delivering means the trip is on the road, even if nobody tapped "I take the trip".
        if ($this->driverTrip()->trip) {
            \App\Support\TripFlow::take($this->driverTrip()->trip, Auth::user());
        }
        app(TripAssignment::class)->markDelivered($box, $this->photos);
        if ($sig) {
            \App\Support\Deliveries\DeliveryProof::after($sig);
        }

        $this->justDelivered = $box->id;
        $this->justReceipt = $sig?->token;
        $this->resetProof();
        $this->justPhotos = count($this->photos);
        $this->photos = []; // they belong to the box now
        $this->reset('boxId', 'sheet', 'reason', 'note', 'upload');
        $this->dispatch('driver-app-buzz', ok: true);
        // Part 62: "Delivered, 2 left here" (boxes of the same receiver still on the truck)
        $key = $box->invdata?->set_key;
        $left = $key ? $this->driverTrip()->boxes()->where('is_delivered', false)->whereHas('invdata', fn ($q) => $q->where('set_key', $key))->count() : 0;
        $this->sayDriver('delivered', ['left' => $left]);
    }

    /** Part 62: the driver's phone says it (only after a scan or a tap, never while driving). */
    protected function sayDriver(string $what, array $ctx = []): void
    {
        if ($text = \App\Support\Voice\Voice::driver(Auth::user(), $what, $ctx)) {
            $this->dispatch('ds-voice', text: $text);
        }
    }

    /** Undo on the green bar right after delivering. */
    public function undoJust(): void
    {
        $box = $this->justDelivered ? $this->driverTrip()->boxes()->find($this->justDelivered) : null;
        $this->justDelivered = null;
        if (! $box) {
            return;
        }

        try {
            app(TripAssignment::class)->undoDelivery($box, Auth::user(), UndoDeliveryReason::TappedByMistake);
        } catch (\DomainException $e) {
            Notification::make()->title($e->getMessage())->danger()->send();

            return;
        }

        $this->boxId = $box->id;
        $this->sheet = 'found';
    }

    public function saveMissed(): void
    {
        $box = $this->box();
        $reason = FailedDeliveryReason::tryFrom((string) $this->reason);
        if (! $box || ! $reason) {
            return;
        }
        if ($this->driverTrip()->trip) {
            \App\Support\TripFlow::take($this->driverTrip()->trip, Auth::user());
        }

        try {
            $attempt = app(TripAssignment::class)->recordFailedAttempt($box, Auth::user(), $reason, $this->note ?: null, $this->photos, $this->nextOn);
        } catch (\DomainException $e) {
            Notification::make()->title($e->getMessage())->warning()->send();

            return;
        }

        $this->photos = [];
        $this->closeSheet();
        $next = $attempt->needs_office ? 'The office decides the next try.' : ($attempt->next_try_on ? 'Next try: '.\Carbon\Carbon::parse($attempt->next_try_on)->format('D M j').'.' : '');
        Notification::make()->title("{$box->invoice} stays on your truck")->body(trim('The office has been told. '.$next))->warning()->send();
    }

    protected static ?string $navigationLabel = 'Today';

    protected static string|BackedEnum|null $navigationIcon = Heroicon::OutlinedHome;

    protected static ?int $navigationSort = 1;

    // ------------------------------------------------------------------ trip steps

    /** "I take the trip": the leadman confirms the box count; the trip is on the road. */
    public function takeTrip(): void
    {
        $trip = $this->driverTrip()->trip;
        if (! $trip || ! \App\Support\TripFlow::canTake($trip, Auth::user())) {
            return;
        }
        // not locked yet: it locks by itself when every check is green (Trip rules); otherwise the office locks it
        if (! $trip->is_lock) {
            if (! \App\Support\Trips\TripLock::autoOnTake() || ! \App\Support\Trips\TripLock::isReady($trip)) {
                Notification::make()->title('Trip not ready')->body('Not ready: '.\App\Support\Trips\TripLock::missing($trip).'. Call the office.')->warning()->send();

                return;
            }
            \App\Support\Trips\TripLock::lock($trip, Auth::user());
        }
        \App\Support\TripFlow::take($trip, Auth::user());
        Notification::make()->title('Trip '.$trip->trip_number.' is yours · '.$trip->fresh()->taken_boxes.' boxes')->body('Drive safe. Customers see you are on the way.')->success()->send();
    }

    /** "Back at the hub": boxes not delivered are scanned back; then the trip closes by itself. */
    public function backAtHub(): void
    {
        $trip = $this->driverTrip()->trip;
        if (! $trip) {
            return;
        }
        \App\Support\TripFlow::back($trip);
        $closed = ! $trip->fresh()->is_active;
        Notification::make()->title($closed ? 'Trip done · truck released' : 'Back at the hub')
            ->body($closed ? 'Every box is delivered or returned.' : 'Give the boxes not delivered to the hub: they are scanned back with Return boxes. Then the trip closes by itself.')->success()->send();
    }

    /** The card at the top of Today for the trip step (none while on the road). */
    protected function stageCard(string $stage, array $p, bool $canTake, string $missing = ''): ?array
    {
        return [
            'planned' => ['Your next trip', 'Planned. You will see the boxes when the truck is loaded.'],
            'loading' => $canTake
                ? ['Trip ready', 'Every box is loaded, the truck and crew are set. Tap when you take the trip: it locks by itself and you confirm '.$p['total'].' boxes.']
                : ['Being loaded', $p['total'].' boxes on the trip so far.'.($missing ? ' Not ready: '.$missing.'.' : '').' Wait for “Trip ready”.'],
            'ready' => ['Trip ready', 'Check the truck. '.($canTake ? 'Tap when you take the trip: you confirm '.$p['total'].' boxes.' : 'The leadman takes the trip.')],
            'back' => ['Back at the hub', $p['left'] ? $p['left'].' not delivered: give them to the hub, they are scanned back with Return boxes. Then the trip closes by itself.' : 'The trip closes by itself.'],
        ][$stage] ?? null;
    }

    public function getTitle(): string|Htmlable
    {
        return 'Today';
    }

    public function getHeading(): string|Htmlable
    {
        $hour = (int) now()->format('G');
        $greeting = $hour < 12 ? 'Good morning' : ($hour < 18 ? 'Good afternoon' : 'Good evening');

        return "{$greeting}, ".Auth::user()?->first_name;
    }

    public function getSubheading(): ?string
    {
        return now()->format('l, F j');
    }

    /** Undo one of today's deliveries (only the driver's own, within 30 minutes). */
    public function undoDeliveryAction(): Action
    {
        return Action::make('undoDelivery')
            ->label('Undo')
            ->icon(Heroicon::OutlinedArrowUturnLeft)
            ->color('gray')
            ->outlined()
            ->size('sm')
            ->modalHeading(fn (array $arguments) => 'Undo delivery of '.$this->ownBox($arguments)?->invoice.'?')
            ->modalDescription('The box goes back on your list. Your photo is kept.')
            ->modalIcon(Heroicon::OutlinedArrowUturnLeft)
            ->modalSubmitActionLabel('Undo delivery')
            ->modalCancelActionLabel('Keep delivered')
            ->modalWidth('md')
            ->schema([
                Radio::make('reason')
                    ->label('Why?')
                    ->options(UndoDeliveryReason::driverOptions())
                    ->default(UndoDeliveryReason::WrongBox->value)
                    ->required()
                    ->live(),
                Textarea::make('note')
                    ->label('Note')
                    ->rows(2)
                    ->maxLength(500)
                    ->required(fn (Get $get) => $get('reason') === UndoDeliveryReason::Other->value),
            ])
            ->action(function (array $data, array $arguments): void {
                $box = $this->ownBox($arguments);

                if (! $box) {
                    Notification::make()->title('That box is not on your trip')->danger()->send();

                    return;
                }

                try {
                    app(TripAssignment::class)->undoDelivery($box, Auth::user(), UndoDeliveryReason::from($data['reason']), $data['note'] ?? null);
                } catch (\DomainException $exception) {
                    Notification::make()->title($exception->getMessage())->danger()->send();

                    return;
                }

                Notification::make()->title('Delivery undone')->body("{$box->invoice} is back on your list.")->success()->send();
            });
    }

    /** The box from the button, re-checked to be on this driver's own trip. */
    protected function ownBox(array $arguments): ?Tripinvoice
    {
        return DriverTrip::for(Auth::user())->boxes()->find($arguments['tripinvoice'] ?? null);
    }

    /** Truck tracking: the driver agrees once to share their location during trips. */
    public function agreeTracking(): void
    {
        Auth::user()->forceFill(['tracking_consent_at' => now()])->save();
    }

    /** "Can't find it" on a stop: the driver's pin, checked by the office in Maps & routes. */
    public function suggestPin(int $stopId, float $lat, float $lng): void
    {
        $trip = $this->driverTrip()->trip;
        $stop = $trip ? TripStop::where('deliverylog_id', $trip->id)->find($stopId) : null;
        if (! $stop?->geo_place_id || abs($lat) > 90 || abs($lng) > 180) {
            return;
        }
        GeoPlace::whereKey($stop->geo_place_id)->update([
            'suggested_lat' => $lat, 'suggested_lng' => $lng, 'suggested_by' => Auth::id(), 'suggested_at' => now(),
        ]);
        Notification::make()->title('Pin sent')->body('The office will check it. Next time the map goes there.')->success()->send();
    }

    public function getWidgets(): array
    {
        return [];
    }

    protected function getViewData(): array
    {
        $trip = $this->driverTrip();
        $has = (bool) $trip->trip;
        $box = $this->box();
        $which = $this->sheet === 'which' && $this->whichIds
            ? $this->driverTrip()->boxes()->with('invdata.container:id,container_no,batch_no')->whereIn('id', $this->whichIds)->get()
                ->map(fn ($t) => ['id' => $t->id] + ($t->invdata ? \App\Support\Boxes\SameNumber::choice($t->invdata) : ['name' => $t->invoice, 'place' => '', 'sender' => '', 'container' => '']))->all()
            : [];

        $household = null;
        if ($box?->invdata) {
            $same = $trip->boxes()->whereHas('invdata', fn ($q) => $q
                ->where('receiver_name', $box->invdata->receiver_name)
                ->where('receiver_address', $box->invdata->receiver_address))->get(['id', 'is_delivered']);
            $household = ['count' => $same->count(), 'delivered' => $same->where('is_delivered', true)->count()];
        }

        $stage = $has && \App\Support\TripFlow::ready() ? \App\Support\TripFlow::stage($trip->trip) : null;
        $prog = $has ? $trip->progress() : null; // once per tap

        return [
            'chat' => $has ? \App\Support\Chat\Chats::driverBadge(Auth::user()) : null,
            'which' => $which,
            'seaCard' => ($ps = \App\Support\Shipping\Shipments::forDriverPort($trip->trip)) ? (function () use ($ps, $trip) {
                $ids = \App\Support\Shipping\SeaTrucks::carriedBy((int) $trip->trip->id);
                $n = \App\Models\Tripinvoice::whereIn('deliverylog_id', $ids)->selectRaw('deliverylog_id, count(*) c')->groupBy('deliverylog_id')->pluck('c', 'deliverylog_id');

                return ['code' => $ps->code, 'lcl' => $ps->mode === 'lcl', 'counted' => $ps->port_count,
                    'to' => $ps->mode === 'lcl' ? ($ps->hand_over_at ?: ($ps->forwarder ?: 'the forwarder')) : ($ps->port_from ?: 'the port'),
                    'hubs' => \App\Support\Shipping\Shipments::stops($ps)->whereIn('deliverylog_id', $ids)->sortBy('stop')->map(fn ($x) => ['name' => $x->hub?->hub_name, 'n' => (int) ($n[$x->deliverylog_id] ?? 0)])->values()->all(),
                    'total' => (int) $n->sum()];
            })() : null,
            'roro' => ($rs = \App\Support\Shipping\SeaTrucks::roroFor($trip->trip)) ? ['code' => $rs->code,
                'now' => \App\Support\Shipping\Shipments::label($rs).' · '.\App\Support\Shipping\Shipments::stops($rs)->sortBy('stop')->map(fn ($x) => $x->hub?->hub_name.($x->arrived_at ? ' ✓' : ''))->join(' → '),
                'next' => \App\Support\Shipping\SeaTrucks::roroNext($rs, (int) $trip->trip->id)] : null,
            'trip' => $trip->trip,
            'stage' => $stage,
            'canTake' => $canTake = ($stage === 'ready' || ($stage === 'loading' && (\App\Support\Trips\TripLock::autoOnTake() && \App\Support\Trips\TripLock::isReady($trip->trip))))
                && \App\Support\TripFlow::canTake($trip->trip, Auth::user()),
            'stageCard' => $has && $stage ? $this->stageCard($stage, $prog, $canTake, $stage === 'loading' ? \App\Support\Trips\TripLock::missing($trip->trip) : '') : null,
            'nextTrip' => $has && \App\Support\TripFlow::queueReady() ? \App\Support\TripFlow::nextAfter($trip->trip) : null,
            'closedTrip' => $closedTrip = ! $has && Auth::user() ? \App\Support\TripFlow::justClosedFor(Auth::user()) : null,
            'closedDelivered' => $closedTrip ? \App\Support\TripFlow::boxes($closedTrip)->where('is_delivered', true)->count() : 0,
            'progress' => $prog,
            'finished' => $has && $prog['total'] > 0 && $prog['left'] === 0,
            'crew' => $trip->crewmates(),
            'priority' => $has && $this->screen === 'home' ? $trip->priority() : collect(),
            'areas' => $has && $this->screen === 'home' ? $trip->areas() : collect(),
            'stops' => $has && $this->screen === 'home' ? $trip->stops() : collect(),
            'tracking' => [
                'trip' => $has && TrackSettings::source((int) $trip->trip->truck_id) !== 'tracker' ? $trip->trip->trip_number : null,
                'consent' => (bool) Auth::user()?->tracking_consent_at,
                'interval' => TrackSettings::int('interval'),
            ],
            'problems' => $has && $this->screen === 'home' ? $trip->problems() : collect(),
            'delivered' => $has && $this->screen === 'home' ? $trip->deliveredToday() : collect(),
            'rows' => $has && $this->screen === 'list' ? $this->listRows() : collect(),
            'counts' => $has && $this->screen === 'list' ? ['todo' => $prog['left'], 'delivered' => $prog['delivered'], 'missed' => $prog['notDelivered']] : [],
            'box' => $box,
            'risk' => $box && ! $box->is_delivered && Ai::switchedOn('risky') ? Risk::of($box) : null,
            'voiceOn' => Ai::enabled('voice'),
            'household' => $household,
            'reasons' => FailedDeliveryReason::cases(),
            'reasonCase' => $reasonCase = FailedDeliveryReason::tryFrom((string) $this->reason),
            'tryNo' => $tryNo = $box ? $box->deliveryAttempts()->count() + 1 : 1,
            'lastTry' => $box && $tryNo > 1 ? $box->latestDeliveryAttempt()->with('user')->first() : null,
            'nextPlan' => $box && $reasonCase && $this->sheet === 'miss' ? \App\Support\Deliveries\NextTry::plan($reasonCase, $tryNo, $this->nextOn) : null,
            'nextChoices' => $this->sheet === 'miss' ? \App\Support\Deliveries\NextTry::choices() : [],
            'damageList' => \App\Models\DeliverySignature::DAMAGE,
            'paperList' => \App\Models\DeliverySignature::PAPER,
            'relList' => \App\Models\DeliverySignature::RELATIONSHIP,
            'justLink' => $this->justReceipt ? url('/r/'.$this->justReceipt) : null,
            'photoUrls' => array_map(fn ($p) => Storage::disk('public')->url($p), $this->photos),
            'just' => $this->justDelivered ? $trip->boxes()->find($this->justDelivered) : null,
            'greeting' => (int) now()->format('G') < 12 ? 'Good morning' : ((int) now()->format('G') < 18 ? 'Good afternoon' : 'Good evening'),
        ];
    }

    protected function listQuery()
    {
        $q = $this->driverTrip()->boxes()->with('invdata', 'latestDeliveryAttempt')->withCount('deliveryAttempts');
        $term = trim($this->search);
        if ($term !== '') {
            $q->where(fn ($w) => $w->where('invoice', 'like', "%{$term}%")->orWhereHas('invdata', fn ($i) => $i
                ->where('receiver_name', 'like', "%{$term}%")->orWhere('receiver_barangay', 'like', "%{$term}%")->orWhere('receiver_city', 'like', "%{$term}%")));
        }

        return $q;
    }

    protected function listRows()
    {
        $q = $this->listQuery();
        match ($this->tab) {
            'delivered' => $q->where('is_delivered', true)->orderByRaw('COALESCE(delivered_at, updated_at) DESC'),
            'missed' => $q->where('is_delivered', false)->has('deliveryAttempts')->orderBy('invoice'),
            default => $q->where('is_delivered', false)->orderBy('invoice'),
        };

        return $q->limit(200)->get();
    }

    protected function listCounts(): array
    {
        $p = $this->driverTrip()->progress();

        return ['todo' => $p['left'], 'delivered' => $p['delivered'], 'missed' => $p['notDelivered']];
    }
}
DISPATCH_FILE_END_2

# ---------------------------------------------------------------- app/Filament/Delivery/Pages/Deliveryinv.php
mkdir -p 'app/Filament/Delivery/Pages'
cat > 'app/Filament/Delivery/Pages/Deliveryinv.php' <<'DISPATCH_FILE_END_3'
<?php

namespace App\Filament\Delivery\Pages;

use App\Enums\FailedDeliveryReason;
use App\Enums\UndoDeliveryReason;
use App\Models\Deliverylog;
use App\Models\Tripinvoice;
use App\Services\TripAssignment;
use App\Support\DriverTrip;
use BackedEnum;
use Filament\Actions\Action;
use Filament\Actions\Concerns\InteractsWithActions;
use Filament\Actions\Contracts\HasActions;
use Filament\Forms\Components\FileUpload;
use Filament\Forms\Components\Radio;
use Filament\Forms\Components\Textarea;
use Filament\Notifications\Notification;
use Filament\Pages\Page;
use Filament\Schemas\Components\Utilities\Get;
use Filament\Schemas\Concerns\InteractsWithSchemas;
use Filament\Schemas\Contracts\HasSchemas;
use Filament\Support\Enums\FontWeight;
use Filament\Support\Enums\Size;
use Filament\Support\Enums\TextSize;
use Filament\Support\Icons\Heroicon;
use Filament\Tables\Columns\Layout\Stack;
use Filament\Tables\Columns\TextColumn;
use Filament\Tables\Concerns\InteractsWithTable;
use Filament\Tables\Contracts\HasTable;
use Filament\Tables\Enums\PaginationMode;
use Filament\Tables\Filters\SelectFilter;
use Filament\Tables\Filters\TernaryFilter;
use Filament\Tables\Table;
use Illuminate\Contracts\Database\Eloquent\Builder;
use Illuminate\Support\Facades\Auth;
use Illuminate\Support\Str;
use Livewire\Attributes\Locked;
use Livewire\Attributes\On;

class Deliveryinv extends Page implements HasActions, HasSchemas, HasTable
{
    use InteractsWithActions;
    use InteractsWithSchemas;
    use InteractsWithTable;

    // Locked = cannot be changed from the browser
    #[Locked]
    public ?int $deliveryid = null;

    #[Locked]
    public ?string $tripNumber = null;

    #[Locked]
    public ?int $scannedId = null;

    protected string $view = 'filament.delivery.pages.deliveryinv';

    protected static ?string $navigationLabel = 'My deliveries';

    protected static ?int $navigationSort = 2;

    protected static string|BackedEnum|null $navigationIcon = Heroicon::OutlinedTruck;

    /**
     * The current trip the logged-in user is assigned to as crew
     * (driver / leadman / helper). Works with multiple crew per trip.
     */
    protected static function currentDelivery(): ?Deliverylog
    {
        return once(fn () => Auth::user() ? DriverTrip::currentTrip(Auth::user()) : null);
    }

    public function mount(): void
    {
        $deliverylog = static::currentDelivery();
        $this->deliveryid = $deliverylog?->id;
        $this->tripNumber = $deliverylog?->trip_number;

    }

    public function getHeading(): string
    {
        return $this->tripNumber ? "Trip {$this->tripNumber}" : 'Deliveries';
    }

    public function getSubheading(): ?string
    {
        if (! $this->deliveryid) {
            return 'You are not assigned to a trip right now.';
        }

        $left = $this->deliveryQuery()->count();

        if ($left === 0) {
            return 'All boxes on this trip are delivered.';
        }

        $attempted = $this->deliveryQuery()->has('deliveryAttempts')->count();

        return trans_choice('{1} 1 box left to deliver|[2,*] :count boxes left to deliver', $left, ['count' => $left])
            .($attempted ? " · {$attempted} not delivered yet" : '');
    }

    /**
     * Invoices loaded on the user's current trip.
     * Used by the table AND the scanner.
     */
    protected function deliveryQuery(): Builder
    {
        $trip = static::currentDelivery();

        if (! $trip) {
            return Tripinvoice::query()->whereRaw('1 = 0'); // no trip → no invoices
        }

        // Boxes on the driver's own trip, or handed over to it by a partner hub — and not yet delivered.
        return Tripinvoice::query()
            ->with(['invdata', 'latestDeliveryAttempt'])
            ->withCount('deliveryAttempts')
            ->where('is_delivered', false)
            ->where(fn (Builder $query) => $query
                ->where('deliverylog_id', $trip->id)
                ->orWhere('deliveryloghub_id', $trip->id));
    }

    /**
     * Called by <x-barcode-scanner method="scanInvoice" />
     */
    public function scanInvoice(string $code): void
    {
        $code = trim(preg_replace('/[\x00-\x1F\x7F]+/u', '', $code));

        if ($code === '') {
            return;
        }

        if (! $this->deliveryid) {
            Notification::make()
                ->title('No active delivery')
                ->body('You are not assigned to any current delivery trip.')
                ->warning()
                ->send();

            return;
        }

        $record = $this->deliveryQuery()
            ->where(fn ($q) => $q
                ->where('invoice', $code)
                ->orWhereHas('invdata', fn ($r) => $r->where('invoice', $code)))
            ->first();

        if (! $record) {
            Notification::make()
                ->title('Invoice not found')
                ->body("“{$code}” is not loaded on your current trip.")
                ->danger()
                ->send();

            return;
        }

        $this->scannedId = $record->getKey();
        $this->mountAction('deliverScanned');
    }

    // Always re-check the scanned invoice belongs to this user's trip
    protected function scannedRecord(): ?Tripinvoice
    {
        if (! $this->scannedId) {
            return null;
        }

        return $this->deliveryQuery()
            ->with('invdata')
            ->whereKey($this->scannedId)
            ->first();
    }

    // Shared upload field (used by scan modal, Picture and Edit)
    protected static function pictureUpload(callable $directory): FileUpload
    {
        return FileUpload::make('delivery_picture')
            ->label('Delivery Picture')
            ->multiple()
            ->panelLayout('grid')
            ->uploadingMessage('Uploading ...')
            ->image()
            ->openable()
            ->disk('public')
            ->directory($directory)
            ->visibility('private')
            ->required()
            ->removeUploadedFileButtonPosition('right');
    }

    public function deliverScannedAction(): Action
    {
        return Action::make('deliverScanned')
            ->modalIcon(Heroicon::Camera)
            ->modalWidth('lg')
            ->modalHeading(function () {
                $record = $this->scannedRecord();
                $invoice = ucwords((string) ($record?->invdata?->invoice ?? $record?->invoice));

                return $record?->is_delivered
                    ? "Invoice {$invoice} — already delivered"
                    : "Deliver invoice {$invoice}";
            })
            ->modalDescription(function () {
                $data = $this->scannedRecord()?->invdata;

                return $data
                    ? ucwords(trim(($data->receiver_name ?? '').' — '.($data->receiver_province ?? ''), ' —'))
                    : null;
            })
            ->modalSubmitActionLabel(fn () => $this->scannedRecord()?->is_delivered ? 'Update pictures' : 'Mark as delivered')
            ->extraModalFooterActions(fn () => $this->scannedRecord()?->is_delivered ? [] : [
                Action::make('switchToCantDeliver')
                    ->label("Can't deliver")
                    ->color('danger')
                    ->outlined()
                    ->action(fn () => $this->replaceMountedAction('cantDeliverScanned')),
            ])
            ->fillForm(fn (): array => [
                'delivery_picture' => $this->scannedRecord()?->delivery_picture,
            ])
            ->schema([
                static::pictureUpload(fn () => \App\Support\Photos\Storage\PhotoFolders::dir('delivery', $this->scannedRecord()?->invoice)),
            ])
            ->action(function (array $data): void {
                $record = $this->scannedRecord();

                if (! $record) {
                    Notification::make()->title('Invoice not found')->danger()->send();

                    return;
                }
                // Part 65: on hold: not delivered
                if (! $record->is_delivered && ($hold = \App\Support\Boxes\Holds::of((int) $record->invoice_id))) {
                    Notification::make()->title('ON HOLD · do not deliver')->body('Bring it back to the warehouse. '.\App\Support\Boxes\Holds::line($hold).'.')->danger()->persistent()->send();

                    return;
                }

                $wasDelivered = (bool) $record->is_delivered;
                app(TripAssignment::class)->markDelivered($record, (array) $data['delivery_picture']);

                $notification = Notification::make()
                    ->title('Invoice '.ucwords((string) ($record->invdata?->invoice ?? $record->invoice)).($wasDelivered ? ' photos updated' : ' delivered'))
                    ->success();

                // A short window to take back a delivery tapped by mistake.
                if (! $wasDelivered) {
                    $notification
                        ->body('Wrong box? Tap Undo.')
                        ->duration(15000)
                        ->actions([
                            Action::make('undo')
                                ->label('Undo')
                                ->button()
                                ->color('warning')
                                ->dispatch('undo-delivery', ['tripinvoiceId' => $record->getKey()])
                                ->close(),
                        ]);
                }

                $notification->send();

                $this->scannedId = null;
            });
    }

    /**
     * Reason picker, note and photo for a box that could not be delivered.
     * The note and the photo become required for the reasons that need them.
     */
    protected static function failedDeliverySchema(callable $directory): array
    {
        $reason = fn (Get $get): ?FailedDeliveryReason => $get('reason') instanceof FailedDeliveryReason
            ? $get('reason')
            : FailedDeliveryReason::tryFrom((string) $get('reason'));

        return [
            Radio::make('reason')
                ->label('Why could you not deliver it?')
                ->options(FailedDeliveryReason::class)
                ->descriptions(collect(FailedDeliveryReason::cases())
                    ->mapWithKeys(fn (FailedDeliveryReason $case) => [$case->value => $case->getDescription()])
                    ->all())
                ->required()
                ->live(),
            Textarea::make('note')
                ->label(fn (Get $get) => $reason($get)?->notePrompt() ?? 'Note')
                ->placeholder('Optional')
                ->rows(2)
                ->maxLength(500)
                ->required(fn (Get $get) => (bool) $reason($get)?->requiresNote()),
            FileUpload::make('photos')
                ->label('Photo')
                ->helperText(fn (Get $get) => $reason($get)?->requiresPhoto()
                    ? 'Required: take a photo of the house, gate, road or damage.'
                    : 'Optional')
                ->multiple()
                ->maxFiles(3)
                ->image()
                ->disk('public')
                ->directory($directory)
                ->visibility('private')
                ->required(fn (Get $get) => (bool) $reason($get)?->requiresPhoto()),
        ];
    }

    protected function recordFailure(?Tripinvoice $record, array $data): void
    {
        if (! $record) {
            Notification::make()->title('Invoice not found on your trip')->danger()->send();

            return;
        }

        try {
            app(TripAssignment::class)->recordFailedAttempt(
                $record,
                Auth::user(),
                $data['reason'] instanceof FailedDeliveryReason ? $data['reason'] : FailedDeliveryReason::from($data['reason']),
                $data['note'] ?? null,
                (array) ($data['photos'] ?? []),
            );
        } catch (\DomainException $exception) {
            Notification::make()->title($exception->getMessage())->danger()->send();

            return;
        }

        Notification::make()
            ->title("{$record->invoice} marked as not delivered")
            ->body('The box stays on your truck. The office has been told.')
            ->warning()
            ->send();
    }

    public function cantDeliverScannedAction(): Action
    {
        return Action::make('cantDeliverScanned')
            ->modalHeading(fn () => "Can't deliver ".$this->scannedRecord()?->invoice)
            ->modalDescription(fn () => Str::title((string) $this->scannedRecord()?->invdata?->receiver_name))
            ->modalIcon(Heroicon::OutlinedNoSymbol)
            ->modalIconColor('danger')
            ->modalWidth('lg')
            ->modalSubmitActionLabel('Save reason')
            ->schema(static::failedDeliverySchema(fn () => \App\Support\Photos\Storage\PhotoFolders::dir('not-delivered', $this->scannedRecord()?->invoice)))
            ->action(function (array $data): void {
                $this->recordFailure($this->scannedRecord(), $data);
                $this->scannedId = null;
            });
    }

    /** "Undo" on the toast shown right after delivering. */
    #[On('undo-delivery')]
    public function undoDelivery(int $tripinvoiceId): void
    {
        $trip = static::currentDelivery();

        $record = $trip
            ? Tripinvoice::query()
                ->where(fn ($query) => $query->where('deliverylog_id', $trip->id)->orWhere('deliveryloghub_id', $trip->id))
                ->find($tripinvoiceId)
            : null;

        if (! $record) {
            Notification::make()->title('That box is not on your trip')->danger()->send();

            return;
        }

        try {
            app(TripAssignment::class)->undoDelivery($record, Auth::user(), UndoDeliveryReason::TappedByMistake);
        } catch (\DomainException $exception) {
            Notification::make()->title($exception->getMessage())->danger()->send();

            return;
        }

        Notification::make()
            ->title('Delivery undone')
            ->body("{$record->invoice} is back on your list.")
            ->success()
            ->send();
    }

    public function table(Table $table): Table
    {
        return $table
            ->emptyStateHeading('No Invoice Available')
            ->emptyStateDescription(fn () => $this->deliveryid
                ? 'No loaded invoices on this trip.'
                : 'You are not assigned to any current delivery trip.')
           // ->deferLoading()
            ->paginationMode(PaginationMode::Simple)
            ->query($this->deliveryQuery())
            ->columns([
                Stack::make([
                    TextColumn::make('invdata.invoice')
                        ->icon(Heroicon::OutlinedArchiveBox)
                        ->iconColor('primary')
                        ->size(TextSize::Large)
                        ->weight(FontWeight::ExtraBold),
                    TextColumn::make('invdata.receiver_name')
                        ->formatStateUsing(fn ($state) => Str::title($state))
                        ->weight(FontWeight::Bold),
                    TextColumn::make('address')
                        ->state(fn (Tripinvoice $record) => collect([
                            $record->invdata?->receiver_address,
                            $record->invdata?->receiver_barangay,
                            $record->invdata?->receiver_city,
                            $record->invdata?->receiver_province,
                        ])->filter()->map(fn ($part) => Str::title($part))->join(', '))
                        ->color('gray')
                        ->wrap(),
                    TextColumn::make('invdata.receiver_mobile_no')
                        ->icon(Heroicon::OutlinedPhone)
                        ->color('info')
                        ->url(fn (Tripinvoice $record) => $record->invdata?->receiver_mobile_no
                            ? 'tel:'.preg_replace('/[^0-9+]/', '', $record->invdata->receiver_mobile_no)
                            : null),
                    TextColumn::make('latestDeliveryAttempt.reason')
                        ->badge()
                        ->formatStateUsing(fn ($state, Tripinvoice $record) => 'Not delivered · '.$state->getLabel()
                            .($record->delivery_attempts_count > 1 ? " ({$record->delivery_attempts_count} tries)" : ''))
                        ->icon(fn ($state) => $state?->getIcon())
                        ->color('danger'),
                ])->space(1),
            ])
            ->filters([
                // TernaryFilter::make('is_delivered')
                //     ->label('Status')
                //     ->trueLabel('Delivered')
                //     ->falseLabel('Not delivered')
                //     ->placeholder('All')
                //     ->default(false),
                // SelectFilter::make('routearea_id')
                //     ->label('Route Area')
                //     ->relationship('route', 'description')
                //     ->preload()
                //     ->searchable(),
            ])
            ->deferFilters(false)
            ->recordActions([
                Action::make('cantDeliver')
                    ->label("Can't deliver")
                    ->icon(Heroicon::OutlinedNoSymbol)
                    ->color('danger')
                    ->button()
                    ->outlined()
                    ->size(Size::Large)
                    ->modalHeading(fn (Tripinvoice $record) => "Can't deliver {$record->invoice}")
                    ->modalDescription(fn (Tripinvoice $record) => Str::title((string) $record->invdata?->receiver_name))
                    ->modalIcon(Heroicon::OutlinedNoSymbol)
                    ->modalIconColor('danger')
                    ->modalWidth('lg')
                    ->modalSubmitActionLabel('Save reason')
                    ->schema(static::failedDeliverySchema(fn (Tripinvoice $record) => \App\Support\Photos\Storage\PhotoFolders::dir('not-delivered', $record->invoice)))
                    ->action(fn (array $data, Tripinvoice $record) => $this->recordFailure(
                        $this->deliveryQuery()->whereKey($record->getKey())->first(),
                        $data,
                    )),
            ]);
    }
}
DISPATCH_FILE_END_3

# ---------------------------------------------------------------- app/Filament/Resources/Boxissues/Schemas/BoxissueForm.php
mkdir -p 'app/Filament/Resources/Boxissues/Schemas'
cat > 'app/Filament/Resources/Boxissues/Schemas/BoxissueForm.php' <<'DISPATCH_FILE_END_4'
<?php

namespace App\Filament\Resources\Boxissues\Schemas;

use Filament\Forms\Components\TextInput;
use Filament\Schemas\Schema;

class BoxissueForm
{
    public static function configure(Schema $schema): Schema
    {
        return $schema
            ->components([
                TextInput::make('issue_type')
                ->label('Issue Type'),
                // Part 65
                \Filament\Forms\Components\Toggle::make('holds_box')
                    ->label('Holds the box')
                    ->helperText('While an issue of this type is on, the box is not planned, sorted, loaded or delivered.'),
                \Filament\Forms\Components\Select::make('asked_by')
                    ->label('Asked by')
                    ->options(\App\Support\Boxes\Holds::WHO)
                    ->helperText('A consolidator’s hold is released by the Admin only.'),
            ]);
    }
}
DISPATCH_FILE_END_4

# ---------------------------------------------------------------- app/Filament/Resources/Boxissues/Tables/BoxissuesTable.php
mkdir -p 'app/Filament/Resources/Boxissues/Tables'
cat > 'app/Filament/Resources/Boxissues/Tables/BoxissuesTable.php' <<'DISPATCH_FILE_END_5'
<?php

namespace App\Filament\Resources\Boxissues\Tables;

use Filament\Actions\BulkActionGroup;
use Filament\Actions\DeleteBulkAction;
use Filament\Actions\EditAction;
use Filament\Tables\Columns\TextColumn;
use Filament\Tables\Table;

class BoxissuesTable
{
    public static function configure(Table $table): Table
    {
        return $table
            ->columns([
                TextColumn::make('issue_type')
                    ->label('Issue Type')
                    ->searchable(),
                // Part 65: a type that holds the box makes a hold (not planned, sorted, loaded or delivered)
                \Filament\Tables\Columns\ToggleColumn::make('holds_box')
                    ->label('Holds the box')
                    ->afterStateUpdated(fn () => \App\Support\Boxes\Holds::rememberTypes()),
                \Filament\Tables\Columns\SelectColumn::make('asked_by')
                    ->label('Asked by')
                    ->options(\App\Support\Boxes\Holds::WHO)
                    ->placeholder('—')
                    ->afterStateUpdated(fn () => \App\Support\Boxes\Holds::rememberTypes()),
                TextColumn::make('created_at')
                    ->dateTime()
                    ->sortable()
                    ->toggleable(isToggledHiddenByDefault: true),
                TextColumn::make('updated_at')
                    ->dateTime()
                    ->sortable()
                    ->toggleable(isToggledHiddenByDefault: true),
            ])
            ->filters([
                //
            ])
            ->recordActions([
                EditAction::make(),
            ])
            ->toolbarActions([
                BulkActionGroup::make([
                    DeleteBulkAction::make(),
                ]),
            ]);
    }
}
DISPATCH_FILE_END_5

# ---------------------------------------------------------------- app/Filament/Resources/Invoiceissues/Tables/InvoiceissuesTable.php
mkdir -p 'app/Filament/Resources/Invoiceissues/Tables'
cat > 'app/Filament/Resources/Invoiceissues/Tables/InvoiceissuesTable.php' <<'DISPATCH_FILE_END_6'
<?php

namespace App\Filament\Resources\Invoiceissues\Tables;

use App\Filament\Shared\Ai\IssueHelperAction;
use Filament\Actions\Action;
use Filament\Actions\BulkActionGroup;
use Filament\Actions\DeleteAction;
use Filament\Actions\DeleteBulkAction;
use Filament\Actions\EditAction;
use Filament\Tables\Columns\TextColumn;
use Filament\Tables\Columns\ToggleColumn;
use Filament\Tables\Table;

class InvoiceissuesTable
{
    public static function configure(Table $table): Table
    {
        return $table
            ->columns([
                TextColumn::make('invoice')
                    ->searchable()
                    ->sortable(),
                TextColumn::make('container.container_no')
                    ->sortable(),
                TextColumn::make('user.fullname')
                    ->label('Created By')
                    ->sortable(),
                TextColumn::make('boxissue.issue_type')
                    ->numeric()
                    ->sortable(),
                // Part 65
                TextColumn::make('hold_status')
                    ->label('⏸ Hold')
                    ->placeholder('—')
                    ->formatStateUsing(fn ($state, $record) => match ($state) {
                        'on' => '⏸ '.ucfirst(\App\Support\Boxes\Holds::until($record)),
                        'released' => 'Released',
                        'picked' => 'Picked up',
                        default => null,
                    })
                    ->color(fn ($state) => $state === 'on' ? 'warning' : 'gray')
                    ->badge(),
                ToggleColumn::make('invdata.is_resolved')
                    ->label('Resolved')
                    ->afterStateUpdated(fn ($livewire) => $livewire->dispatch('issue-resolved'))
                    ->sortable(),
                TextColumn::make('created_at')
                    ->dateTime()
                    ->sortable()
                    ->toggleable(isToggledHiddenByDefault: true),
                TextColumn::make('updated_at')
                    ->dateTime()
                    ->sortable()
                    ->toggleable(isToggledHiddenByDefault: true),
            ])->defaultSort('created_at', 'desc')
            ->filters([
                //
            ])
            ->recordActions([
                IssueHelperAction::make(),
                EditAction::make(),
                DeleteAction::make(),
                //    ->slideOver(),
                //     Action::make('Send Email')
                //    ->icon('heroicon-o-envelope')
                //    ->color('info')
                //     ->label('Send Email')
            ])
            ->toolbarActions([
                BulkActionGroup::make([
                    //      DeleteBulkAction::make(),
                ]),
            ]);
    }
}
DISPATCH_FILE_END_6

# ---------------------------------------------------------------- app/Filament/Shared/Inventory/WhyOnFloorWidget.php
mkdir -p 'app/Filament/Shared/Inventory'
cat > 'app/Filament/Shared/Inventory/WhyOnFloorWidget.php' <<'DISPATCH_FILE_END_7'
<?php

namespace App\Filament\Shared\Inventory;

use App\Models\Boxes\FloorFix;
use App\Models\Invoice;
use App\Support\Boxes\BoxEvents;
use App\Support\Inventory\FloorFixes;
use App\Support\Inventory\FloorReasons;
use Filament\Facades\Filament;
use Filament\Notifications\Notification;
use Filament\Widgets\Widget;
use Illuminate\Support\Facades\Auth;

/**
 * Part 64 (board 102): Inventory › Why on floor, in Admin (every warehouse, with No warehouse) and in the
 * Warehouse panel (its own boxes). Groups by the likely reason, says what to do, and fixes with one click.
 */
class WhyOnFloorWidget extends Widget
{
    protected string $view = 'filament.inventory.why-on-floor';

    protected int|string|array $columnSpan = 'full';

    protected static bool $isLazy = false;

    public string $grp = '';

    public ?int $sel = null;

    public string $date = '';

    public ?int $toWh = null;

    /** box id => the line shown after a fix, until the page is opened again */
    public array $done = [];

    protected function admin(): bool
    {
        return Filament::getCurrentPanel()?->getId() === 'admin';
    }

    protected function wid(): ?int
    {
        return $this->admin() ? null : (Auth::user()?->warehouse_id ?: -1);
    }

    public function pickGroup(string $g): void
    {
        if (isset(FloorReasons::GROUPS[$g]) || $g === 'out') {
            $this->grp = $g;
            $this->sel = null;
        }
    }

    public function pick(int $id): void
    {
        $this->sel = $id;
    }

    /** One box. */
    public function fix(int $id, string $action): void
    {
        if (! $this->mine($id)) {
            return;
        }
        if ($action === 'warehouse' && ! $this->admin()) {
            return;
        }
        $text = FloorFixes::apply($id, $action, Auth::user(), ['grp' => $this->grp, 'date' => $this->date, 'warehouse_id' => $this->toWh]);
        if ($text === null) {
            Notification::make()->title($action === 'warehouse' ? 'Choose a warehouse first' : 'This does not fit the box now')->warning()->send();

            return;
        }
        $this->done[$id] = $text;
        $this->changed();
    }

    /** Every box shown in the group. */
    public function fixAll(string $action): void
    {
        if ($action === 'warehouse' && ! $this->admin()) {
            return;
        }
        $n = 0;
        foreach (FloorReasons::rows($this->wid(), $this->current(), 500)->pluck('id') as $id) {
            if ($text = FloorFixes::apply($id, $action, Auth::user(), ['grp' => $this->grp, 'date' => $this->date, 'warehouse_id' => $this->toWh])) {
                $this->done[$id] = $text;
                $n++;
            }
        }
        Notification::make()->title($n ? $n.' '.str('box')->plural($n).' · '.(FloorFixes::ACTIONS[$action] ?? $action) : 'Nothing changed')->{$n ? 'success' : 'warning'}()->send();
        $this->changed();
    }

    public function undo(int $fixId): void
    {
        $f = FloorFix::find($fixId);
        if ($f && $this->mine($f->invoice_id) && FloorFixes::undo($f, Auth::user())) {
            Notification::make()->title('Back in inventory: '.$f->code)->success()->send();
            $this->changed();
        }
    }

    protected function changed(): void
    {
        FloorReasons::flush();
        $this->dispatch('floor-fixed');
    }

    /** A box this panel may change: Admin every box, a warehouse its own. */
    protected function mine(int $id): bool
    {
        $wid = $this->wid();

        return $wid === null || Invoice::whereKey($id)->where('warehouse_id', $wid)->exists();
    }

    protected function current(): string
    {
        $counts = FloorReasons::counts($this->wid());
        if ($this->grp === 'out' || isset($counts[$this->grp])) {
            return $this->grp;
        }
        foreach ($counts as $g => $n) {
            if ($n > 0 && $g !== 'ok') {
                return $g;
            }
        }

        return array_key_first($counts) ?? 'ok';
    }

    protected function getViewData(): array
    {
        $wid = $this->wid();
        $counts = FloorReasons::counts($wid);
        $g = $this->current();
        $rows = $g === 'out' ? collect() : FloorReasons::rows($wid, $g);
        $sel = $g === 'out' ? null : ($rows->firstWhere('id', $this->sel) ?? $rows->first());
        $box = $sel ? Invoice::find($sel['id']) : null;
        $hist = $box ? BoxEvents::timeline($box)->reverse()->take(4)->values() : collect();

        return [
            'admin' => $this->admin(), 'counts' => $counts, 'total' => array_sum($counts), 'g' => $g,
            'info' => FloorReasons::GROUPS[$g] ?? null, 'rows' => $rows, 'shown' => $rows->count(), 'more' => max(0, ($counts[$g] ?? 0) - $rows->count()),
            'row' => $sel, 'hist' => $hist, 'outN' => FloorReasons::outCount($wid), 'outRows' => $g === 'out' ? FloorReasons::outRows($wid) : collect(),
            'warehouses' => $this->admin() ? FloorReasons::warehouses() : collect(),
            'issuesUrl' => rescue(fn () => ($this->admin() ? \App\Filament\Resources\Invoiceissues\InvoiceissueResource::class : \App\Filament\Warehouse\Resources\Invoiceissues\InvoiceissueResource::class)::getUrl(), null, false),
            'countsUrl' => rescue(fn () => ($this->admin() ? \App\Filament\Pages\SectionCounts::class : \App\Filament\Warehouse\Pages\SectionCounts::class)::getUrl(), null, false),
        ];
    }
}
DISPATCH_FILE_END_7

# ---------------------------------------------------------------- app/Filament/Shared/Widgets/ModuleBoard.php
mkdir -p 'app/Filament/Shared/Widgets'
cat > 'app/Filament/Shared/Widgets/ModuleBoard.php' <<'DISPATCH_FILE_END_8'
<?php

namespace App\Filament\Shared\Widgets;

use App\Support\Boards\Board;
use App\Support\Boards\ContainerBoard;
use App\Support\Boards\IssueBoard;
use App\Support\Boards\VehicleBoard;
use Filament\Facades\Filament;
use Filament\Notifications\Notification;
use Filament\Widgets\Widget;
use Illuminate\Database\Eloquent\Model;
use Illuminate\Support\Facades\Auth;
use Livewire\Attributes\Locked;
use Livewire\Attributes\On;

/**
 * Cards, "Needs attention" and charts on top of the Containers, Vehicles and
 * Invoice Issue lists. The numbers come from App\Support\Boards\*.
 *
 *   ModuleBoard::make(['board' => 'containers', 'resource' => ContainerResource::class])
 */
class ModuleBoard extends Widget
{
    use \Livewire\WithFileUploads;

    protected string $view = 'filament.widgets.module-board';

    protected int|string|array $columnSpan = 'full';

    protected static bool $isLazy = false;

    /** containers, vehicles or issues */
    #[Locked]
    public string $board = 'containers';

    /** The list's resource, for links to each record. */
    #[Locked]
    public string $resource = '';

    // ------------------------------------------------------------------ Part 65 (board 103): holds

    /** all, hold or due */
    public string $chip = 'all';

    public bool $holdOpen = false;

    public string $holdCode = '';

    public ?int $holdType = null;

    public string $holdUntil = '';

    public bool $holdSet = true;

    public bool $holdTell = true;

    public string $holdNote = '';

    /** @var array<int, \Livewire\Features\SupportFileUploads\TemporaryUploadedFile> */
    public array $holdPhotos = [];

    public function makeBoard(): Board
    {
        $user = Auth::user();
        $warehouse = Filament::getCurrentPanel()?->getId() === 'warehouse' ? (int) $user->warehouse_id : null;

        return match ($this->board) {
            'containers' => new ContainerBoard($warehouse, $this->recordUrl(...)),
            'vehicles' => new VehicleBoard((int) $user->logistichub_id, $this->recordUrl(...)),
            'issues' => new IssueBoard($warehouse),
        };
    }

    public function recordUrl(Model $record): ?string
    {
        if (! $this->resource || ! class_exists($this->resource)) {
            return null;
        }

        foreach (['edit', 'view'] as $page) {
            if ($this->resource::hasPage($page)) {
                return $this->resource::getUrl($page, ['record' => $record]);
            }
        }

        return null;
    }

    /** "Mark resolved" on a slide in the Invoice Issue widget. */
    public function resolveIssue(int $issueId): void
    {
        $board = $this->makeBoard();

        if (! $board instanceof IssueBoard) {
            return;
        }

        $invoice = $board->resolve($issueId);

        if (! $invoice) {
            Notification::make()->title('That issue is already resolved')->warning()->send();

            return;
        }

        Notification::make()->title("{$invoice} marked resolved")->success()->send();
        $this->dispatch('issue-resolved'); // refresh the list under the widget
    }

    protected function isAdmin(): bool
    {
        return Filament::getCurrentPanel()?->getId() === 'admin';
    }

    public function pickChip(string $chip): void
    {
        $this->chip = in_array($chip, ['all', 'hold', 'due'], true) ? $chip : 'all';
    }

    /** Open the Put on hold form (from a card: that box). */
    public function openHold(?int $issueId = null): void
    {
        $this->holdOpen = true;
        if ($issueId && ($i = \App\Models\Invoiceissue::find($issueId))) {
            $this->holdCode = (string) $i->invoice;
        }
        $this->holdType ??= \App\Support\Boxes\Holds::types()->first()?->id;
    }

    public function closeHold(): void
    {
        $this->reset('holdOpen', 'holdCode', 'holdUntil', 'holdNote', 'holdPhotos');
    }

    public function putOnHold(): void
    {
        $this->validate([
            'holdCode' => 'required|string|max:60',
            'holdType' => 'required|integer',
            'holdUntil' => 'nullable|date|after_or_equal:today',
            'holdPhotos' => 'required|array|min:1|max:5',
            'holdPhotos.*' => 'image|max:5120',
        ], ['holdPhotos.required' => 'Add at least 1 photo.', 'holdPhotos.min' => 'Add at least 1 photo.']);

        $user = Auth::user();
        $box = \App\Models\Invoice::where('invoice', \App\Support\InvoiceLookup::normalize($this->holdCode))
            ->where(fn ($q) => $q->where('is_delivered', false)->orWhereNull('is_delivered'))
            ->when(! $this->isAdmin(), fn ($q) => $q->where('warehouse_id', $user->warehouse_id))
            ->latest('id')->first();
        if (! $box) {
            $this->addError('holdCode', 'No box with that number here (or it is delivered).');

            return;
        }
        $type = \App\Models\Boxissue::where('holds_box', true)->find($this->holdType);
        if (! $type) {
            $this->addError('holdType', 'Choose a type that holds the box.');

            return;
        }
        if ($type->asked_by === 'consolidator' && ! $this->isAdmin()) {
            $this->addError('holdType', 'Only the Admin puts a consolidator’s hold.');

            return;
        }
        $paths = collect($this->holdPhotos)->map(fn ($f) => $f->store('invoiceissue-attachments', 'public'))->filter()->values()->all();
        $made = \App\Support\Boxes\Holds::put($box, $type, $user, $this->holdUntil ?: null, trim($this->holdNote), $paths, $this->holdSet, $this->holdTell);

        Notification::make()->title('On hold: '.$made->count().' '.str('box')->plural($made->count()))->body($type->issue_type)->success()->send();
        $this->closeHold();
        $this->chip = 'hold';
        $this->dispatch('issue-resolved');
    }

    protected function holdIssue(int $issueId): ?\App\Models\Invoiceissue
    {
        $i = \App\Models\Invoiceissue::with('boxissue')->where('hold_status', 'on')->find($issueId);
        $board = $this->makeBoard();
        if (! $i || ! $board instanceof IssueBoard || ! $board->openIssues()->whereKey($i->id)->exists()) {
            return null;
        }
        if (! \App\Support\Boxes\Holds::canRelease($i, $this->isAdmin())) {
            Notification::make()->title('Only the Admin releases a consolidator’s hold')->warning()->send();

            return null;
        }

        return $i;
    }

    public function releaseHold(int $issueId, string $how = 'released'): void
    {
        if (($i = $this->holdIssue($issueId)) && \App\Support\Boxes\Holds::release($i, Auth::user(), $how === 'picked' ? 'picked' : 'released')) {
            Notification::make()->title($how === 'picked' ? $i->invoice.' picked up · out of the inventory' : $i->invoice.' released · goes on the next trip')->success()->send();
            $this->dispatch('issue-resolved');
        }
    }

    public function extendHold(int $issueId): void
    {
        if ($i = $this->holdIssue($issueId)) {
            $from = $i->hold_until && \Illuminate\Support\Carbon::parse($i->hold_until)->isFuture() ? \Illuminate\Support\Carbon::parse($i->hold_until) : today();
            \App\Support\Boxes\Holds::extend($i, Auth::user(), $from->addWeek()->toDateString());
            Notification::make()->title($i->invoice.' on hold until '.$from->format('M j'))->success()->send();
            $this->dispatch('issue-resolved');
        }
    }

    /** The Resolved switch in the list was changed: redraw so the slide appears or disappears. */
    #[On('issue-resolved')]
    public function refreshBoard(): void {}

    protected function getViewData(): array
    {
        $board = $this->makeBoard();

        return [
            'cards' => $board->cards(),
            'attention' => $board->attention(),
            'charts' => $board->charts(),
            'photos' => $board instanceof IssueBoard ? $board->photos($this->chip) : $board->photos(),
            'chips' => $board instanceof IssueBoard ? $board->chipCounts() : [],
            'holdTypes' => $board instanceof IssueBoard ? \App\Support\Boxes\Holds::types() : collect(),
            'isAdmin' => $this->isAdmin(),
            'photosTitle' => $board->photosTitle(),
            'openCount' => $board instanceof IssueBoard ? $board->openCount() : null,
        ];
    }
}
DISPATCH_FILE_END_8

# ---------------------------------------------------------------- app/Filament/Tables/InvoicePickerTable.php
mkdir -p 'app/Filament/Tables'
cat > 'app/Filament/Tables/InvoicePickerTable.php' <<'DISPATCH_FILE_END_9'
<?php

namespace App\Filament\Tables;

use App\Models\Consolidator;
use App\Models\Invoice;
use Filament\Tables\Columns\Summarizers\Count;
use Filament\Tables\Columns\TextColumn;
use Filament\Tables\Filters\Filter;
use Filament\Tables\Filters\SelectFilter;
use Filament\Tables\Grouping\Group;
use Illuminate\Database\Eloquent\Builder;
use Illuminate\Database\Eloquent\Model;

/**
 * The "pick invoices for a trip" table shared by the admin, warehouse and hub
 * assignment screens. Relationship data is eager-loaded once per page instead
 * of being queried again for every row.
 */
class InvoicePickerTable
{
    /** Relations every column below needs. */
    public const EAGER_LOAD = ['consolidator:id,code,company_name', 'invoiceissue.boxissue', 'container', 'routearea', 'latestDeliveryAttempt'];

    public static function query(): Builder
    {
        return Invoice::query()->with(self::EAGER_LOAD);
    }

    /** @return array<int, Group|string> */
    public static function groups(): array
    {
        return [
            Group::make('receiver_name')->label('Receiver'),
            Group::make('receiver_barangay')->label('Barangay'),
            Group::make('receiver_city')->label('City'),
            Group::make('receiver_province')->label('Province'),
            Group::make('boxtype')->label('Box type'),
            Group::make('routearea.description')->label('Route area'),
            Group::make('container.batch_no')->label('Batch no.'),
        ];
    }

    /**
     * Searching for an invoice number also brings up every other box for the
     * same receiver, so a whole household can be added in one go.
     */
    public static function searchable(): array
    {
        return [
            'invoice',
            function (Builder $query, string $search): Builder {
                $receiver = Invoice::where('invoice', $search)->value('receiver_name');

                return filled($receiver)
                    ? $query->orWhere('receiver_name', 'like', '%'.$receiver.'%')
                    : $query;
            },
        ];
    }

    public static function columns(): array
    {
        return [
            TextColumn::make('invoice')
                ->label('Invoice')
                ->weight('bold')
                ->copyable()
                ->description(fn (Invoice $record) => $record->consolidator?->company_name),
            TextColumn::make('problem')
                ->label('Issue')
                ->badge()
                ->color('danger')
                ->icon('heroicon-m-exclamation-triangle')
                ->getStateUsing(fn (Invoice $record) => $record->invoiceissue
                    ->pluck('boxissue.issue_type')
                    ->filter()
                    ->unique()
                    ->join(', ') ?: null),
            TextColumn::make('flags')
                ->label('Status')
                ->badge()
                ->state(fn (Invoice $record) => array_values(array_filter([
                    $record->is_priority ? 'Priority' : null,
                    $record->is_returned ? 'Returned' : null,
                    $record->is_resolved ? 'Resolved' : null,
                ])))
                ->color(fn (string $state) => match ($state) {
                    'Priority' => 'warning',
                    'Returned' => 'info',
                    default => 'success',
                }),
            TextColumn::make('latestDeliveryAttempt.reason')
                ->label('Last delivery attempt')
                ->badge()
                ->formatStateUsing(fn ($state) => $state->getLabel())
                ->icon(fn ($state) => $state?->getIcon())
                ->color(fn ($state) => $state?->getColor() ?? 'gray')
                ->tooltip(fn (Invoice $record) => collect([
                    $record->latestDeliveryAttempt?->note,
                    $record->latestDeliveryAttempt?->created_at?->format('M j, g:i A'),
                ])->filter()->join(' — ') ?: null),
            TextColumn::make('batchno')
                ->label('Batch')
                ->sortable(query: fn (Builder $query, string $direction): Builder => $query
                    ->orderByRaw('CAST(batchno AS UNSIGNED) '.($direction === 'desc' ? 'desc' : 'asc'))),
            TextColumn::make('container.batch_year')
                ->label('Batch year')
                ->toggleable(isToggledHiddenByDefault: true),
            TextColumn::make('sender_name')->label('Sender')->searchable(),
            TextColumn::make('receiver_name')->label('Receiver')->searchable()->weight('medium'),
            TextColumn::make('receiver_address')->label('Address')->wrap()->limit(40),
            TextColumn::make('receiver_province')->label('Province')->toggleable(isToggledHiddenByDefault: true),
            TextColumn::make('receiver_city')->label('City / Municipality')->toggleable(isToggledHiddenByDefault: true),
            TextColumn::make('receiver_barangay')->label('Barangay')->toggleable(isToggledHiddenByDefault: true),
            TextColumn::make('boxtype')
                ->label('Box type')
                ->badge()
                ->color('gray')
                ->summarize(Count::make()->label('Boxes')),
            TextColumn::make('routearea.description')->label('Route area'),
        ];
    }

    public static function filters(bool $verifiedByDefault = false): array
    {
        return array_values(array_filter([
            $verifiedByDefault
                ? Filter::make('is_verified')
                    ->label('Verified only')
                    ->toggle()
                    ->query(fn (Builder $query): Builder => \App\Support\Boxes\Holds::exclude(\App\Support\Inventory\FloorFixes::exclude($query->where('is_verified', true), $query->qualifyColumn('id')), $query->qualifyColumn('id')))
                    ->default()
                : null,
            Filter::make('is_returned')
                ->label('Returned only')
                ->toggle()
                ->query(fn (Builder $query): Builder => $query->where('is_returned', true)),
            SelectFilter::make('container_id')
                ->label('Container')
                ->multiple()
                ->searchable()
                ->preload()
                ->relationship('container', 'container_no', fn (Builder $query) => $query->where('is_active', true))
                ->getOptionLabelFromRecordUsing(fn (Model $record) => trim("{$record->container_no} · batch {$record->batch_no} {$record->batch_year}")),
            SelectFilter::make('routearea_id')
                ->label('Route area')
                ->multiple()
                ->searchable()
                ->preload()
                ->relationship('routearea', 'description'),
            SelectFilter::make('receiver_province')
                ->label('Province')
                ->multiple()
                ->searchable()
                ->options(fn () => Invoice::query()
                    ->whereNotNull('receiver_province')
                    ->distinct()
                    ->orderBy('receiver_province')
                    ->pluck('receiver_province', 'receiver_province')),
            SelectFilter::make('location_code')
                ->label('Company')
                ->multiple()
                ->searchable()
                ->options(fn () => Consolidator::query()->orderBy('company_name')->pluck('company_name', 'code')),
        ]));
    }
}
DISPATCH_FILE_END_9

# ---------------------------------------------------------------- app/Filament/Warehouse/Resources/Invoiceissues/Tables/InvoiceissuesTable.php
mkdir -p 'app/Filament/Warehouse/Resources/Invoiceissues/Tables'
cat > 'app/Filament/Warehouse/Resources/Invoiceissues/Tables/InvoiceissuesTable.php' <<'DISPATCH_FILE_END_10'
<?php

namespace App\Filament\Warehouse\Resources\Invoiceissues\Tables;

use App\Filament\Shared\Ai\IssueHelperAction;
use Filament\Actions\BulkActionGroup;
use Filament\Actions\DeleteAction;
use Filament\Actions\DeleteBulkAction;
use Filament\Actions\EditAction;
use Filament\Tables\Columns\TextColumn;
use Filament\Tables\Columns\ToggleColumn;
use Filament\Tables\Table;

class InvoiceissuesTable
{
    public static function configure(Table $table): Table
    {
        return $table
            ->columns([
                TextColumn::make('invoice')
                    ->searchable()
                    ->sortable(),
                TextColumn::make('container.container_no')
                    ->sortable(),
                TextColumn::make('user.fullname')
                    ->label('Created By')
                    ->sortable(),
                TextColumn::make('boxissue.issue_type')
                    ->numeric()
                    ->sortable(),
                // Part 65
                TextColumn::make('hold_status')
                    ->label('⏸ Hold')
                    ->placeholder('—')
                    ->formatStateUsing(fn ($state, $record) => match ($state) {
                        'on' => '⏸ '.ucfirst(\App\Support\Boxes\Holds::until($record)),
                        'released' => 'Released',
                        'picked' => 'Picked up',
                        default => null,
                    })
                    ->color(fn ($state) => $state === 'on' ? 'warning' : 'gray')
                    ->badge(),
                ToggleColumn::make('invdata.is_resolved')
                    ->label('Resolved')
                    ->afterStateUpdated(fn ($livewire) => $livewire->dispatch('issue-resolved'))
                    ->sortable(),
                TextColumn::make('created_at')
                    ->dateTime()
                    ->sortable()
                    ->toggleable(isToggledHiddenByDefault: true),
                TextColumn::make('updated_at')
                    ->dateTime()
                    ->sortable()
                    ->toggleable(isToggledHiddenByDefault: true),
            ])->defaultSort('created_at', 'desc')
            ->filters([
                //
            ])
            ->recordActions([
                IssueHelperAction::make(),
                EditAction::make(),
                DeleteAction::make(),
                //    ->slideOver(),
                //     Action::make('Send Email')
                //    ->icon('heroicon-o-envelope')
                //    ->color('info')
                //     ->label('Send Email')
            ])
            ->toolbarActions([
                BulkActionGroup::make([
                    //      DeleteBulkAction::make(),
                ]),
            ]);
    }
}
DISPATCH_FILE_END_10

# ---------------------------------------------------------------- app/Models/Boxissue.php
mkdir -p 'app/Models'
cat > 'app/Models/Boxissue.php' <<'DISPATCH_FILE_END_11'
<?php

namespace App\Models;

use Illuminate\Database\Eloquent\Model;

class Boxissue extends Model
{
    protected function casts(): array
    {
        return ['holds_box' => 'boolean'];
    }

    /** Part 65: keep the hold types through a Database refresh. */
    protected static function booted(): void
    {
        static::saved(fn () => \App\Support\Boxes\Holds::rememberTypes());
    }
}
DISPATCH_FILE_END_11

# ---------------------------------------------------------------- app/Models/Invoiceissue.php
mkdir -p 'app/Models'
cat > 'app/Models/Invoiceissue.php' <<'DISPATCH_FILE_END_12'
<?php

namespace App\Models;

use Illuminate\Database\Eloquent\Model;

class Invoiceissue extends Model
{
   protected function casts(): array
    {
        return [

            'attachment_pic' => 'array',
            'hold_until' => 'date', // Part 65
            'released_at' => 'datetime',
        ];
    }
     public function container()
    {
        return $this->belongsTo(Container::class);
    }
     public function consolidator()
    {
        return $this->belongsTo(Consolidator::class);
    }
    public function user()
    {
        return $this->belongsTo(User::class);
    }
    public function boxissue()
    {
        return $this->belongsTo(Boxissue::class);
    }
        public function invdata()
        {
            return $this->belongsTo(Invoice::class, 'invoice', 'invoice');
        }

}
DISPATCH_FILE_END_12

# ---------------------------------------------------------------- app/Support/Ai/TripPlanner.php
mkdir -p 'app/Support/Ai'
cat > 'app/Support/Ai/TripPlanner.php' <<'DISPATCH_FILE_END_13'
<?php

namespace App\Support\Ai;

use App\Models\DeliveryAttempt;
use App\Models\Deliverylog;
use App\Models\Invoice;
use App\Models\Logistichub;
use App\Models\Tripinvoice;
use App\Models\Truck;
use App\Models\User;
use App\Models\Warehouse;
use App\Models\Whdeliverylog;
use App\Services\TripAssignment;
use App\Support\BoxSizes;
use Filament\Facades\Filament;
use Illuminate\Support\Carbon;
use Illuminate\Support\Collection;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Str;

/**
 * AI trip helper. The AI only decides which places go together on which truck;
 * the rules are kept here in code:
 *  - boxes for the same receiver are never split,
 *  - priority and tried-before boxes go first,
 *  - a truck is never filled over its capacity (in space: Settings → Box sizes; a big box takes more),
 *  - only free trucks of your own hub, only boxes that are not on a trip yet.
 * Trip numbers are given by the system when the trips are created, as always.
 */
class TripPlanner
{
    /** Used when a truck has no capacity set. */
    public const DEFAULT_CAPACITY = 50;

    public const MODES = [
        'delivery' => 'Delivery trips',
        'transfer' => 'Warehouse transfer',
        'hub' => 'Hub trips',
    ];

    /** $here: transfers made from this warehouse (an admin can look from either); null = the user's warehouse. */
    public function __construct(public readonly User $user, public readonly string $mode, public readonly ?int $here = null) {}

    /** Which kinds of trips this person can make in the panel they are in. */
    public static function modesFor(User $user, ?string $panel = null): array
    {
        $panel ??= Filament::getCurrentPanel()?->getId();
        $hub = AiScope::hubId($user);
        if ($hub === false || ! $user->logistichub_id) {
            return [];
        }

        return match (true) {
            $panel === 'company' || (bool) $hub => Logistichub::whereKey($user->logistichub_id)->value('is_company') ? ['hub'] : [],
            $panel === 'warehouse' => $user->warehouse_id ? ['delivery', 'transfer'] : [],
            default => ['delivery'],
        };
    }

    /** In the warehouse panel only that warehouse's boxes are used. */
    protected function warehouseOnly(): ?int
    {
        if ($this->mode === 'transfer' && $this->here) {
            return $this->here;
        }

        return Filament::getCurrentPanel()?->getId() === 'warehouse' || $this->mode === 'transfer'
            ? ($this->user->warehouse_id ?: -1)
            : null;
    }

    /**
     * Ready boxes, grouped per receiver (one "unit" = all boxes of one receiver).
     *
     * @return Collection<string, array{key: string, name: string, province: string, city: string, barangay: string, ids: list<int>, n: int, prio: int, retry: int}>
     */
    /** Memo for this request; the result is also cached across requests while the waiting boxes do not change. */
    protected ?Collection $unitsMemo = null;

    public function units(): Collection
    {
        if ($this->unitsMemo) {
            return $this->unitsMemo;
        }
        $key = 'planner-units:'.$this->mode.':'.$this->user->logistichub_id.':'.($this->warehouseOnly() ?? 'all').':'.($this->user->warehouse_id ?: 0).':'.$this->stamp();

        return $this->unitsMemo = collect(\Illuminate\Support\Facades\Cache::remember($key, 600, fn () => $this->freshUnits()->all()));
    }

    /** Changes when a waiting box changes (scan, unload, trip, edit), a delivery is tried, or the warehouse areas change. */
    protected function stamp(): string
    {
        try {
            $q = $this->mode === 'hub'
                ? Tripinvoice::query()->where('logistichub_id', $this->user->logistichub_id)->where('is_loaded', true)->where('hub_assigned', false)->where('is_delivered', false)
                : Invoice::query()->where('is_verified', true)->where('is_delivered', false)->where('is_assigned', false)->tap(fn ($q) => \App\Support\Inventory\FloorFixes::exclude($q))->tap(fn ($q) => \App\Support\Boxes\Holds::exclude($q));
            $row = $q->selectRaw('count(*) as n, max(id) as m, max(updated_at) as u')->first();
            $extra = [
                DeliveryAttempt::max('id'),
                \App\Support\Hubs\HubAreas::version(),
                \Illuminate\Support\Facades\Schema::hasTable('coverage_log') ? \Illuminate\Support\Facades\DB::table('coverage_log')->max('id') : 0,
            ];

            return md5(json_encode([$row?->n, $row?->m, (string) $row?->u, $extra]));
        } catch (\Throwable) {
            return (string) microtime(true);
        }
    }

    protected function freshUnits(): Collection
    {
        if ($this->mode === 'hub') {
            $rows = Tripinvoice::query()->with('invdata')
                ->where('logistichub_id', $this->user->logistichub_id)
                ->where('is_loaded', true)->where('hub_assigned', false)->where('is_delivered', false)
                ->limit(3000)->get();
            $boxes = $rows->filter(fn ($t) => $t->invdata)->map(fn ($t) => ['id' => $t->id, 'inv' => $t->invdata]);
        } else {
            $q = Invoice::query()->where('is_verified', true)->where('is_delivered', false)->where('is_assigned', false)->tap(fn ($q) => \App\Support\Inventory\FloorFixes::exclude($q))->tap(fn ($q) => \App\Support\Boxes\Holds::exclude($q));
            if ($this->mode === 'transfer') {
                $q->where('wh_is_assigned', false);
            }
            if ($wh = $this->warehouseOnly()) {
                $q->where('warehouse_id', $wh);
            }
            $boxes = $q->limit(3000)->get()->map(fn ($i) => ['id' => $i->id, 'inv' => $i]);
            // Two warehouses: deliveries only of this warehouse's provinces (from boxes that are here);
            // transfers only of boxes that another warehouse delivers.
            $here = $this->warehouseOnly() ?? ($this->user->warehouse_id ?: null);
            if ($here && $here > 0 && \App\Support\Warehouses\Coverage::active()) {
                $boxes = $boxes->filter(function ($b) use ($here) {
                    $home = \App\Support\Warehouses\Coverage::home($b['inv']);

                    return $this->mode === 'transfer' ? $home && $home !== (int) $here
                        : (int) $b['inv']->warehouse_id === (int) $here && (! $home || $home === (int) $here);
                })->values();
            }
        }

        $tried = DeliveryAttempt::whereIn('invoice_id', $boxes->map(fn ($b) => $b['inv']->id))->distinct()->pluck('invoice_id')->flip();
        // the partner hub that delivers each receiver (null: the warehouse delivers direct)
        $hubMap = \App\Support\Hubs\HubAreas::map();
        $clean = fn ($v) => Str::of((string) $v)->squish()->title()->toString();

        return $boxes->groupBy(fn ($b) => static::receiverKey($b['inv']))->map(function (Collection $g, string $key) use ($tried, $clean, $hubMap) {
            $first = $g->first()['inv'];

            return [
                'key' => $key,
                'name' => $clean($first->receiver_name),
                'province' => $clean($first->receiver_province) ?: 'No province',
                'city' => $clean($first->receiver_city) ?: 'No city',
                'barangay' => $clean(\App\Support\Maps\Barangays::of($first)) ?: 'No barangay',
                'ids' => $g->pluck('id')->values()->all(),
                'n' => $g->count(),
                'space' => BoxSizes::half($g->sum(fn ($b) => BoxSizes::spaceOf($b['inv']->boxtype))),
                'mix' => $g->countBy(fn ($b) => BoxSizes::nameOfType($b['inv']->boxtype))->all(),
                'prio' => $g->filter(fn ($b) => $b['inv']->is_priority)->count(),
                'retry' => $g->filter(fn ($b) => isset($tried[$b['inv']->id]))->count(),
                'hub' => $hubMap ? \App\Support\Hubs\HubAreas::hubOf($first, $hubMap) : null,
            ];
        });
    }

    /** Same receiver = same name and address, or same phone number. */
    public static function receiverKey(Invoice $i): string
    {
        $phone = substr(preg_replace('/\D+/', '', (string) $i->receiver_mobile_no), -10);
        if (strlen($phone) >= 9) {
            return 'p'.$phone;
        }

        return 'n'.md5(Str::lower(Str::squish($i->receiver_name.'|'.$i->receiver_address.'|'.$i->receiver_barangay.'|'.$i->receiver_city)));
    }

    public static function placeKey(array $u): string
    {
        return $u['province'].' › '.$u['city'].' › '.$u['barangay'];
    }

    /** Free trucks of this hub (only trucks; drivers are not assigned). */
    public function trucks(): Collection
    {
        // Own trucks first; rental trucks only on days they are booked.
        return \App\Support\Rentals::usable(Truck::where('is_active', true)->where('is_assigned', false)
            ->where('logistichub_id', $this->user->logistichub_id))->get()->sortBy(fn ($t) => [$t->isRental() ? 1 : 0, $t->plate_no])->values()
            ->map(fn (Truck $t) => ['id' => $t->id, 'plate' => $t->plate_no, 'capacity' => \App\Support\TruckSpace::usable($t, self::DEFAULT_CAPACITY), 'set' => (bool) ($t->capacity ?: \App\Support\TruckSpace::fit($t)), 'kind' => $t->description ?: $t->category]);
    }

    /** Where a trip can go: hubs for delivery trips, other warehouses for transfers. */
    public function destinations(): Collection
    {
        return match ($this->mode) {
            'transfer' => Warehouse::where('id', '!=', $this->here ?? $this->user->warehouse_id)->orderBy('name')->get()
                ->map(fn ($w) => ['id' => $w->id, 'name' => $w->name, 'place' => trim($w->city.', '.$w->province, ', ')]),
            'delivery' => Logistichub::where('is_active', true)->orderBy('hub_name')->get()
                ->map(fn ($h) => ['id' => $h->id, 'name' => $h->hub_name, 'place' => $h->hub_code]),
            default => collect(),
        };
    }

    /**
     * Make a draft. Returns trips with places (each place = a barangay with its receiver groups) and what was left out.
     *
     * @return array{trips: list<array>, left: list<string>, note: string, ai: bool}
     */
    public function suggest(string $instruction = ''): array
    {
        $units = $this->units();
        $trucks = $this->trucks();
        if ($units->isEmpty()) {
            return ['trips' => [], 'left' => [], 'note' => 'No boxes are waiting for a trip.', 'ai' => false];
        }
        if ($trucks->isEmpty()) {
            return ['trips' => [], 'left' => [], 'note' => 'No free trucks. Release a truck from a finished trip first.', 'ai' => false];
        }

        $places = $units->groupBy(fn ($u) => static::placeKey($u))->map(fn ($g, $k) => [
            'place' => $k, 'boxes' => $g->sum('n'), 'space' => $g->sum('space'), 'receivers' => $g->count(), 'biggest_receiver' => $g->max('space'),
            'priority' => $g->sum('prio'), 'tried_before' => $g->sum('retry'),
        ])->sortBy('place')->values();

        $ai = false;
        $note = '';
        $plan = null;
        if (Ai::enabled('trips')) {
            try {
                $out = Ai::json('trips',
                    'You plan delivery trips for a Philippine balikbayan box cargo company. Group places that are close together '
                    .'(same province first, then same or neighbouring city/municipality, then barangays) onto the free trucks. '
                    .(BoxSizes::on()
                        ? 'Each truck has a capacity in space (a normal box is 1, bigger boxes take more): the total "space" of the places on a truck must not go over its capacity. '
                        : 'Each truck has a capacity in boxes: do not plan more boxes than the capacity. ')
                    .'Places with priority or tried-before boxes must be planned first. '
                    .'You may leave places out when there is no room (they wait for the next day). Use each truck at most once. '
                    .($this->mode === 'transfer' ? 'These are transfers to other warehouses: also pick the destination warehouse id closest to the places. ' : '')
                    .'Return {"trips": [{"truck_id": id, '.($this->mode === 'transfer' ? '"warehouse_id": id, ' : '').'"places": ["exact place text", ...], "why": "one short reason"}], "note": "one or two short sentences: what was planned and what was left for later"}.',
                    json_encode([
                        'instruction_from_staff' => $instruction ?: 'Plan trips for the ready boxes.',
                        'places' => $places, 'trucks' => $trucks->map(fn ($t) => ['truck_id' => $t['id'], 'plate' => $t['plate'], 'capacity' => $t['capacity']]),
                        'warehouses' => $this->mode === 'transfer' ? $this->destinations() : null,
                    ], JSON_UNESCAPED_UNICODE),
                    'smart', 2500);
                $plan = collect($out['trips'] ?? [])->map(fn ($t) => [
                    'truck_id' => (int) ($t['truck_id'] ?? 0), 'dest' => isset($t['warehouse_id']) ? (int) $t['warehouse_id'] : null,
                    'places' => array_values(array_filter((array) ($t['places'] ?? []), 'is_string')), 'why' => (string) ($t['why'] ?? ''),
                ])->all();
                $note = (string) ($out['note'] ?? '');
                $ai = true;
            } catch (AiUnavailable $e) {
                $note = 'Made without AI ('.$e->getMessage().') by grouping province, city and barangay in order.';
            }
        } else {
            $note = 'Made without AI by grouping province, city and barangay in order. '.Ai::whyOff('trips');
        }

        $plan ??= $this->simplePlan($places, $trucks);

        return $this->fill($plan, $units, $trucks, $note, $ai);
    }

    /** Without AI: one province per truck, places with priority first, then city and barangay in order. */
    protected function simplePlan(Collection $places, Collection $trucks): array
    {
        $prov = fn ($p) => Str::before($p['place'], ' › ');
        $urgentProv = $places->filter(fn ($p) => $p['priority'] + $p['tried_before'] > 0)->map($prov)->unique()->flip();
        $order = $places->sortBy(fn ($p) => [isset($urgentProv[$prov($p)]) ? 0 : 1, $prov($p), ($p['priority'] + $p['tried_before']) > 0 ? 0 : 1, $p['place']])->values();
        $plan = [];
        $ti = -1;
        $load = 0;
        $current = null;
        foreach ($order as $p) {
            $needNew = $ti < 0 || $prov($p) !== $current || $load + $p['biggest_receiver'] > $trucks[$ti]['capacity'];
            if ($needNew) {
                $ti++;
                $load = 0;
                $current = $prov($p);
            }
            if ($ti >= $trucks->count()) {
                break;
            }
            $plan[$ti] ??= ['truck_id' => $trucks[$ti]['id'], 'dest' => null, 'places' => [], 'why' => 'Places in '.$current.', next to each other in the list.'];
            $plan[$ti]['places'][] = $p['place'];
            $load += min($p['space'], $trucks[$ti]['capacity'] - $load);
        }

        return array_values($plan);
    }

    /** Put the receiver groups into the planned trips, keeping every rule. */
    public function fill(array $plan, Collection $units, Collection $trucks, string $note, bool $ai): array
    {
        $byPlace = $units->groupBy(fn ($u) => static::placeKey($u));
        $index = $byPlace->keys()->mapWithKeys(fn ($k) => [mb_strtolower($k) => $k]);
        $resolve = fn (string $name) => $index[mb_strtolower(trim($name))]
            ?? $byPlace->keys()->first(fn ($k) => str_ends_with(mb_strtolower($k), mb_strtolower(trim(Str::afterLast($name, '›')))));
        $usedTrucks = [];
        $usedUnits = [];
        $trips = [];
        $dests = $this->destinations()->keyBy('id');

        foreach ($plan as $p) {
            $truck = $trucks->firstWhere('id', $p['truck_id']);
            if (! $truck || isset($usedTrucks[$truck['id']])) {
                continue;
            }
            $usedTrucks[$truck['id']] = true;
            $trip = ['truck_id' => $truck['id'], 'dest' => $p['dest'] && $dests->has($p['dest']) ? $p['dest'] : $this->defaultDest(), 'why' => $p['why'], 'places' => []];
            $load = 0;
            // priority and tried-before receivers first, then the biggest groups
            foreach ($p['places'] as $asked) {
                $placeName = $resolve((string) $asked);
                if (! $placeName) {
                    continue;
                }
                $group = ($byPlace[$placeName] ?? collect())->reject(fn ($u) => isset($usedUnits[$u['key']]))
                    ->sortBy(fn ($u) => [-($u['prio'] + $u['retry']), -$u['space']]);
                $keys = [];
                foreach ($group as $u) {
                    if ($load + $u['space'] > $truck['capacity']) {
                        continue; // the whole receiver waits; never split
                    }
                    $keys[] = $u['key'];
                    $usedUnits[$u['key']] = true;
                    $load += $u['space'];
                }
                if ($keys) {
                    $trip['places'][] = ['place' => $placeName, 'units' => $keys];
                }
            }
            if ($trip['places']) {
                $trip['load'] = $load;
                $trip['capacity'] = $truck['capacity'];
                $trips[] = $trip;
            }
        }

        // boxes that were not planned: put them on a trip with room in the same province (priority and tried-before first)
        $waiting = $units->reject(fn ($u) => isset($usedUnits[$u['key']]))->sortBy(fn ($u) => [-($u['prio'] + $u['retry']), -$u['space']]);
        foreach ($waiting as $u) {
            $place = static::placeKey($u);
            $sameProvince = collect($trips)->keys()->filter(fn ($i) => collect($trips[$i]['places'])->contains(fn ($pl) => str_starts_with($pl['place'], $u['province'].' ›')));
            // a place already on a trip goes there first
            $order = $sameProvince->sortBy(fn ($i) => collect($trips[$i]['places'])->contains('place', $place) ? 0 : 1);
            foreach ($order as $i) {
                if ($trips[$i]['load'] + $u['space'] <= $trips[$i]['capacity']) {
                    $slot = collect($trips[$i]['places'])->search(fn ($pl) => $pl['place'] === $place);
                    if ($slot === false) {
                        $trips[$i]['places'][] = ['place' => $place, 'units' => [$u['key']]];
                    } else {
                        $trips[$i]['places'][$slot]['units'][] = $u['key'];
                    }
                    $trips[$i]['load'] += $u['space'];
                    $usedUnits[$u['key']] = true;
                    break;
                }
            }
        }

        $left = $units->reject(fn ($u) => isset($usedUnits[$u['key']]));

        return [
            'trips' => $trips,
            'left' => $left->groupBy(fn ($u) => static::placeKey($u))->map(fn ($g, $k) => $k.' ('.$g->sum('n').(BoxSizes::on() && $g->sum('space') != $g->sum('n') ? ' · '.BoxSizes::fmt($g->sum('space')).' space' : '').')')->values()->all(),
            'leftPrio' => $left->sum('prio'),
            'note' => $note,
            'ai' => $ai,
        ];
    }

    /** Two warehouses: the warehouse most of the waiting transfer boxes belong to. */
    protected function transferHome(): ?int
    {
        if (! \App\Support\Warehouses\Coverage::active()) {
            return null;
        }

        return $this->units()->flatMap(fn ($u) => $u['ids'])->map(fn ($id) => \App\Support\Warehouses\Coverage::home(Invoice::find($id)))
            ->filter()->countBy()->sortDesc()->keys()->first();
    }

    public function defaultDest(): ?int
    {
        return match ($this->mode) {
            'delivery' => $this->user->logistichub_id,
            'transfer' => $this->transferHome() ?? $this->destinations()->first()['id'] ?? null,
            default => null,
        };
    }

    /**
     * Create the trips of the draft. Trip numbers come from the system as usual.
     *
     * @return list<array{number: string, truck: string, boxes: int, skipped: int}>
     */
    public function create(array $trips, Carbon $date): array
    {
        $units = $this->units()->keyBy('key');
        $service = app(TripAssignment::class);
        $made = [];

        foreach ($trips as $t) {
            $ids = collect($t['places'])->flatMap(fn ($p) => $p['units'])->flatMap(fn ($k) => $units[$k]['ids'] ?? [])->unique()->values();
            if ($ids->isEmpty()) {
                continue;
            }

            $made[] = DB::transaction(function () use ($t, $ids, $date, $service) {
                $truck = Truck::whereKey($t['truck_id'])->where('logistichub_id', $this->user->logistichub_id)
                    ->where('is_active', true)->lockForUpdate()->first();
                if (! $truck || ($this->mode !== 'transfer' && $truck->is_assigned)) {
                    throw new \DomainException('Truck '.($truck?->plate_no ?? '#'.$t['truck_id']).' is no longer free. Suggest again.');
                }

                if ($this->mode === 'transfer') {
                    $trip = Whdeliverylog::create([
                        'truck_id' => $truck->id, 'warehouse_id' => $t['dest'] ?: $this->defaultDest(),
                        'departure_date' => $date->toDateString(), 'delivery_date' => $date->toDateString(),
                        'user_id' => $this->user->id, 'user_whid' => $this->here ?? $this->user->warehouse_id,
                    ]);
                    $added = $service->addToWarehouseTrip($trip, Invoice::whereKey($ids)->get());
                } else {
                    $trip = Deliverylog::create([
                        'truck_id' => $truck->id, 'trip_day' => 1, 'eta' => $date->toDateString(), 'departure_date' => $date->toDateString(),
                        'logistichub_id' => $this->user->logistichub_id,
                        'assigned_to' => $this->mode === 'hub' ? $this->user->logistichub_id : ($t['dest'] ?: $this->user->logistichub_id),
                        'user_id' => $this->user->id,
                    ] + (\Illuminate\Support\Facades\Schema::hasColumn('deliverylogs', 'made_by') ? ['made_by' => 'plan', 'made_note' => 'Old AI trip helper'] : []));
                    $truck->update(['is_assigned' => true]);
                    $added = $this->mode === 'hub'
                        ? $service->addToHubTrip($trip, Tripinvoice::whereKey($ids)->get())
                        : $service->addToDeliveryTrip($trip, Invoice::whereKey($ids)->get());
                }

                return ['number' => (string) $trip->trip_number, 'truck' => (string) $truck->plate_no, 'boxes' => $added, 'skipped' => $ids->count() - $added,
                    'places' => collect($t['places'])->map(fn ($p) => Str::afterLast($p['place'], ' › '))->join(', ')];
            });
        }

        return $made;
    }
}
DISPATCH_FILE_END_13

# ---------------------------------------------------------------- app/Support/Boards/IssueBoard.php
mkdir -p 'app/Support/Boards'
cat > 'app/Support/Boards/IssueBoard.php' <<'DISPATCH_FILE_END_14'
<?php

namespace App\Support\Boards;

use App\Models\Invoice;
use App\Models\Invoiceissue;
use App\Models\Unmanifested;
use Illuminate\Database\Eloquent\Builder;
use Illuminate\Support\Collection;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Storage;

/** Box problems reported while unloading, and unmanifested boxes. Cards: this week. Charts: last 30 days. */
class IssueBoard extends Board
{
    public function __construct(protected ?int $warehouseId = null) {}

    protected function inScope(Builder $query): Builder
    {
        return $query->when($this->warehouseId, fn (Builder $q) => $q->whereHas('container', fn (Builder $c) => $c->where('warehouse_id', $this->warehouseId)));
    }

    protected function issues(): Builder
    {
        return $this->inScope(Invoiceissue::query());
    }

    public function cards(): array
    {
        $week = now()->startOfWeek();
        $lastWeek = $week->copy()->subWeek();

        $thisWeek = $this->issues()->where('created_at', '>=', $week)->count();
        $before = $this->issues()->whereBetween('created_at', [$lastWeek, $week])->count();
        $unmanifested = $this->inScope(Unmanifested::query())->where('created_at', '>=', $week)->count();
        $containers = $this->issues()->where('created_at', '>=', $week)->distinct()->count('container_id');

        $scanned = Invoice::where('verified_at', '>=', $week)
            ->when($this->warehouseId, fn (Builder $q) => $q->whereHas('container', fn (Builder $c) => $c->where('warehouse_id', $this->warehouseId)))
            ->count();

        $diff = $thisWeek - $before;

        return [
            static::card('Issues this week', $thisWeek, $diff === 0 ? 'Same as last week' : abs($diff).($diff > 0 ? ' more' : ' fewer').' than last week', 'warn'),
            static::card('Unmanifested boxes', $unmanifested, 'Scanned but not on a manifest', 'bad'),
            static::card('Containers with issues', $containers, 'This week', 'navy'),
            // Too few boxes give a misleading rate (1 issue in 1 box = 1,000 per 1,000).
            $scanned >= 100
                ? static::card('Issues per 1,000 boxes', round($thisWeek / $scanned * 1000, 1), number_format($scanned).' boxes scanned this week', 'steel')
                : static::card('Issues per 1,000 boxes', '—', 'Shows after 100 boxes are scanned this week ('.number_format($scanned).' so far)', 'steel'),
            ...($this->holdCard() ? [$this->holdCard()] : []),
        ];
    }

    /** Part 65: boxes on hold, and how many end today or are past. */
    protected function holdCard(): ?array
    {
        if (! \App\Support\Boxes\Holds::ready()) {
            return null;
        }
        $on = $this->issues()->where('hold_status', 'on')->count();
        $due = $this->issues()->where('hold_status', 'on')->whereNotNull('hold_until')->whereDate('hold_until', '<=', today())->count();

        return static::card('⏸ On hold', $on, $due ? $due.' end today or past' : 'Not on any trip', 'warn', null, $due > 0);
    }

    /** Part 65: counts for the chips above Open issues. */
    public function chipCounts(): array
    {
        if (! \App\Support\Boxes\Holds::ready()) {
            return [];
        }
        $q = fn () => $this->openIssues()->where('hold_status', 'on');

        return ['all' => $this->openCount(), 'hold' => $q()->count(), 'due' => $q()->whereNotNull('hold_until')->whereDate('hold_until', '<=', today())->count()];
    }

    public function charts(): array
    {
        $since = now()->subDays(30);

        $byType = DB::table('invoiceissues')
            ->leftJoin('boxissues', 'boxissues.id', '=', 'invoiceissues.boxissue_id')
            ->when($this->warehouseId, fn ($q) => $q->join('containers', 'containers.id', '=', 'invoiceissues.container_id')->where('containers.warehouse_id', $this->warehouseId))
            ->where('invoiceissues.created_at', '>=', $since)
            ->selectRaw("COALESCE(boxissues.issue_type, 'Other') as label, count(*) as n")
            ->groupBy('label')->orderByDesc('n')->limit(5)->get()
            ->map(fn ($r) => ['label' => $r->label, 'count' => (int) $r->n]);

        $byContainer = DB::table('invoiceissues')
            ->join('containers', 'containers.id', '=', 'invoiceissues.container_id')
            ->leftJoin('consolidators', 'consolidators.id', '=', 'containers.consolidator_id')
            ->when($this->warehouseId, fn ($q) => $q->where('containers.warehouse_id', $this->warehouseId))
            ->where('invoiceissues.created_at', '>=', $since)
            ->selectRaw("containers.container_no as no, COALESCE(consolidators.company_name, '') as by_name, count(*) as n")
            ->groupBy('containers.container_no', 'consolidators.company_name')->orderByDesc('n')->limit(5)->get()
            ->map(fn ($r) => ['label' => trim($r->no.($r->by_name ? ' · '.$r->by_name : '')), 'count' => (int) $r->n]);

        return [
            ['type' => 'bars', 'title' => 'Issues by type', 'note' => 'Last 30 days', 'rows' => $byType, 'tone' => 'warn', 'empty' => 'No problems reported in the last 30 days.'],
            ['type' => 'bars', 'title' => 'Containers with the most issues', 'note' => 'Last 30 days', 'rows' => $byContainer, 'tone' => 'bad', 'empty' => 'No problems reported in the last 30 days.'],
        ];
    }

    public function photosTitle(): string
    {
        return 'Open issues';
    }

    /** Issues whose box is not marked resolved yet (Resolved switch in the list). */
    public function openIssues(): Builder
    {
        return $this->issues()->whereDoesntHave('invdata', fn (Builder $q) => $q->where('is_resolved', true));
    }

    /** Every open issue, newest first, for the slider. Resolved ones drop out. */
    public function photos(string $chip = 'all'): Collection
    {
        $holds = \App\Support\Boxes\Holds::ready();

        return $this->openIssues()->with(['boxissue', 'container:id,container_no'])
            ->when($holds && $chip !== 'all', fn ($q) => $q->where('hold_status', 'on'))
            ->when($holds && $chip === 'due', fn ($q) => $q->whereNotNull('hold_until')->whereDate('hold_until', '<=', today()))
            // holds first, the ones ending soonest first
            ->when($holds, fn ($q) => $q->orderByRaw("CASE WHEN hold_status = 'on' THEN 0 ELSE 1 END")->orderByRaw('hold_until IS NULL')->orderBy('hold_until'))
            ->latest()->get()
            ->map(function (Invoiceissue $issue) use ($holds) {
                $pic = $issue->attachment_pic;
                $path = is_array($pic) ? (array_values($pic)[0] ?? null) : $pic;

                return [
                    'id' => $issue->id,
                    'url' => $path && Storage::disk('public')->exists($path) ? Storage::disk('public')->url($path) : null,
                    'title' => $issue->invoice,
                    'label' => $issue->boxissue?->issue_type ?? 'Problem',
                    'meta' => trim(($issue->container?->container_no ?? '').' · '.$issue->created_at?->diffForHumans(['parts' => 1]), ' ·'),
                    'note' => str(strip_tags((string) $issue->remarks))->squish()->limit(90)->toString(),
                    'photoCount' => is_array($pic) ? count($pic) : ($pic ? 1 : 0),
                    // Part 65
                    'hold' => $holds && $issue->hold_status === 'on' ? [
                        'line' => \App\Support\Boxes\Holds::until($issue).' · '.(\App\Support\Boxes\Holds::WHO[$issue->boxissue?->asked_by] ?? 'Office'),
                        'due' => \App\Support\Boxes\Holds::due($issue),
                        'pickup' => str_contains(strtolower((string) $issue->boxissue?->issue_type), 'pick'),
                        'consolidator' => $issue->boxissue?->asked_by === 'consolidator',
                    ] : null,
                    'canHold' => $holds && ! $issue->hold_status,
                ];
            });
    }

    /** Mark the box of one open issue resolved. Returns the invoice number, or null if not found. */
    public function resolve(int $issueId): ?string
    {
        $issue = $this->openIssues()->with('invdata')->find($issueId);

        if (! $issue || ! $issue->invdata) {
            return null;
        }

        $issue->invdata->forceFill(['is_resolved' => true])->save();

        return $issue->invoice;
    }

    public function openCount(): int
    {
        return $this->openIssues()->count();
    }
}
DISPATCH_FILE_END_14

# ---------------------------------------------------------------- app/Support/Boxes/Holds.php
mkdir -p 'app/Support/Boxes'
cat > 'app/Support/Boxes/Holds.php' <<'DISPATCH_FILE_END_15'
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
        return static::ready() ? $q->whereNotIn($col, static::heldIds()) : $q;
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
DISPATCH_FILE_END_15

# ---------------------------------------------------------------- app/Support/Dev/DbRefresh.php
mkdir -p 'app/Support/Dev'
cat > 'app/Support/Dev/DbRefresh.php' <<'DISPATCH_FILE_END_16'
<?php

namespace App\Support\Dev;

use App\Models\AppSetting;
use App\Models\DevEvent;
use Dotenv\Dotenv;
use Illuminate\Support\Facades\Cache;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schema;
use RuntimeException;
use Symfony\Component\Process\Process;

/**
 * Part 49 (board 92 v2): a whole copy of the old system's database (warehouse) into this system's (warehouse2).
 * No configuration: the old database is read from the .env of the old site next to this one (wms beside wmsv2).
 * The old database is only read (mysqldump --single-transaction). This one is backed up first; on any error it is put back.
 */
class DbRefresh
{
    public const BACKUPS = 'dev-backups';

    public const COMPARE = ['invoices' => 'Box (invoices)', 'containers' => 'Container', 'deliverylogs' => 'Trip', 'delivered' => 'Delivered', 'users' => 'Users'];

    /** Settings of the new system, kept through a refresh when “Itago ang settings” is on (SMS and AI are not kept). */
    public const KEEP = ['wh_sections', 'wh_spots', 'box_sizes', 'app_settings', 'connector_links', 'connector_mappings', 'help_guides', 'brand_assets',
        'photo_settings', 'storage_buckets', 'ai_aging_limits', 'hub_areas', 'warehouse_coverages', 'ports', 'forwarders', 'forwarder_branches', 'rental_companies',
        'floor_fixes']; // Part 64: Why on floor decisions, done again after the copy

    /** Kept always, even without “Itago ang settings”: this panel's history, and the sign-ins (no one is logged out). */
    public const ALWAYS = ['dev_events', 'sessions'];

    /** Part 63a: while the tables are being replaced, every web page shows “Refresh in progress” instead of an error. */
    public const BUSY = '.busy';

    /** Part 63a: the paths of mysql and mysqldump, found once per run, never in the database cache (its table is dropped). */
    protected static array $bins = [];

    /** Emptied after the copy: the old system's cache and queued jobs are not for this system. */
    public const EMPTY = ['cache', 'cache_locks', 'jobs', 'job_batches'];

    /** logistichubs columns of the new system (Hub counts), kept per hub. */
    public const HUB_COLS = ['count_mode', 'count_every', 'count_day', 'count_days', 'count_grace', 'count_spot'];

    public const STEPS = [
        'env' => ['Basahin ang .env ng luma at bago', 'walang password na kailangan mo'],
        'backup' => ['Backup ng bago', ''],
        'dump' => ['Kopyahin ang luma', 'buong kopya · hindi binabago ang luma'],
        'load' => ['Ilagay ang kopya sa bago', ''],
        'migrate' => ['php artisan migrate --force', 'ang mga table at column ng bagong system'],
        'restore' => ['Ibalik ang settings at i-pause ang Connections', ''],
        'compare' => ['Ihambing ang luma at bago', 'bilang ng bawat table'],
    ];

    // ------------------------------------------------------------------ where

    /** Why it cannot run here, in plain words, or null when it can. */
    public static function whyNot(): ?string
    {
        if (! in_array(config('database.connections.'.config('database.default').'.driver'), ['mysql', 'mariadb'], true)) {
            return 'Sa server lang ito gumagana (MySQL o MariaDB). Sa Mac na naka-SQLite, walang lumang database na makokopya.';
        }
        if (! function_exists('proc_open') || in_array('proc_open', array_map('trim', explode(',', (string) ini_get('disable_functions'))), true)) {
            return 'Hindi pinapayagan ng PHP ng website na magpatakbo ng command (proc_open). Gamitin sa SSH: bash refresh-db.sh';
        }
        if (! static::bin('dump')) {
            return 'Walang mysqldump na makita sa server. Sa SSH, tingnan: command -v mysqldump';
        }

        return null;
    }

    public static function supported(): bool
    {
        return in_array(config('database.connections.'.config('database.default').'.driver'), ['mysql', 'mariadb'], true) && (bool) static::bin('dump');
    }

    public static function locked(): bool
    {
        return (bool) AppSetting::get('dev.refresh.locked', false);
    }

    public static function testMode(): bool
    {
        return (bool) AppSetting::get('dev.test_mode', false);
    }

    /** The database of this system. */
    public static function target(): array
    {
        $c = config('database.connections.'.config('database.default'));

        return ['db' => (string) ($c['database'] ?? ''), 'host' => $c['host'] ?? '127.0.0.1', 'port' => (string) ($c['port'] ?? 3306), 'user' => (string) ($c['username'] ?? ''), 'pass' => (string) ($c['password'] ?? ''), 'site' => parse_url((string) config('app.url'), PHP_URL_HOST) ?: basename(base_path())];
    }

    /** The old site's database, found by its .env in a folder next to this one. */
    public static function source(): ?array
    {
        return Cache::remember('dev.refresh.source', 300, function () {
            $me = static::target();
            $paths = ($env = env('DEV_REFRESH_SOURCE')) ? [$env] : array_map(fn ($d) => $d.'/.env', glob(dirname(base_path()).'/*', GLOB_ONLYDIR) ?: []);
            $found = [];
            foreach ($paths as $p) {
                if (realpath(dirname($p)) === realpath(base_path()) || ! is_file($p) || ! is_file(dirname($p).'/artisan')) {
                    continue;
                }
                try {
                    $e = Dotenv::parse((string) file_get_contents($p));
                } catch (\Throwable) {
                    continue;
                }
                $c = ['db' => $e['DB_DATABASE'] ?? '', 'host' => $e['DB_HOST'] ?? '127.0.0.1', 'port' => (string) ($e['DB_PORT'] ?? 3306), 'user' => $e['DB_USERNAME'] ?? '', 'pass' => (string) ($e['DB_PASSWORD'] ?? ''),
                    'site' => parse_url((string) ($e['APP_URL'] ?? ''), PHP_URL_HOST) ?: basename(dirname($p)), 'path' => dirname($p)];
                if (! in_array($e['DB_CONNECTION'] ?? 'mysql', ['mysql', 'mariadb'], true) || ! $c['db'] || $c['db'] === $me['db']) {
                    continue;
                }
                try {
                    if (! static::pdo($c)->query("SHOW TABLES LIKE 'invoices'")->fetch()) {
                        continue;
                    }
                } catch (\Throwable) {
                    continue;
                }
                $found[] = $c;
            }
            // more than one: the folder whose name starts this one's (wms for wmsv2)
            usort($found, fn ($a, $b) => (int) str_starts_with(basename(base_path()), basename($b['path'])) <=> (int) str_starts_with(basename(base_path()), basename($a['path'])));

            return $found[0] ?? null;
        });
    }

    protected static function pdo(array $c): \PDO
    {
        return new \PDO("mysql:host={$c['host']};port={$c['port']};dbname={$c['db']};charset=utf8mb4", $c['user'], $c['pass'], [\PDO::ATTR_ERRMODE => \PDO::ERRMODE_EXCEPTION, \PDO::ATTR_TIMEOUT => 5]);
    }

    /** @return array<string, array{a: ?int, b: ?int}> */
    public static function compare(?array $src = null, int $addedDevs = 0): array
    {
        $src ??= static::source();
        $q = fn (\PDO $p, string $sql) => (int) $p->query($sql)->fetchColumn();
        $sql = ['invoices' => 'select count(*) from invoices', 'containers' => 'select count(*) from containers', 'deliverylogs' => 'select count(*) from deliverylogs',
            'delivered' => 'select count(*) from invoices where is_delivered = 1', 'users' => 'select count(*) from users'];
        $a = $src ? static::pdo($src) : null;
        $b = DB::connection()->getPdo();
        $out = [];
        foreach ($sql as $k => $s) {
            $out[$k] = ['a' => $a ? $q($a, $s) : null, 'b' => $q($b, $s) - ($k === 'users' ? $addedDevs : 0)];
        }
        $out['newest'] = ['a' => $a ? $a->query('select max(created_at) from invoices')->fetchColumn() : null, 'b' => $b->query('select max(created_at) from invoices')->fetchColumn()];

        return $out;
    }

    // ------------------------------------------------------------------ run

    public static function running(): ?DevEvent
    {
        return DevEvent::where('kind', 'refresh')->where('status', 'running')->where('updated_at', '>=', now()->subMinutes(30))->latest('id')->first();
    }

    public static function start(bool $keep, bool $final, ?\App\Models\User $by): DevEvent
    {
        if (static::running()) {
            throw new RuntimeException('May tumatakbo nang refresh.');
        }
        if (static::locked()) {
            throw new RuntimeException('Naka-lock na ang refresh: tapos na ang paglipat.');
        }
        if ($final && ! SetupGuide::readyToGoLive()) {
            throw new RuntimeException('Hindi pa puwede ang huling refresh: may Kulang o Mali pa sa Setup guide.');
        }

        return Dev::log('refresh', ['keep' => $keep, 'final' => $final, 'steps' => []], 'running', $by);
    }

    /** Run the refresh in the background (from the page). Returns false when the server does not allow it. */
    public static function launch(DevEvent $e): bool
    {
        $php = static::php();
        try {
            Process::fromShellCommandline('nohup '.escapeshellarg($php).' artisan dev:refresh --event='.$e->id.' >> '.escapeshellarg(storage_path('logs/dev-refresh.log')).' 2>&1 &', base_path())->run();

            return true;
        } catch (\Throwable $ex) {
            report($ex);

            return false;
        }
    }

    /** Do every step. $say gets each step as it finishes (the command prints it). */
    public static function run(DevEvent $e, ?callable $say = null): DevEvent
    {
        $d = $e->data ?? [];
        $keep = (bool) ($d['keep'] ?? true);
        $final = (bool) ($d['final'] ?? false);
        $dir = storage_path('app/'.self::BACKUPS);
        @mkdir($dir, 0700, true);
        $stamp = now()->format('Y-m-d-His');
        $tmp = [];
        $loaded = false;
        $backup = null;
        $step = function (string $k, string $note = '') use (&$d, $e, $say) {
            $d['steps'][$k] = ['at' => now()->format('H:i:s'), 'note' => $note];
            static::persist($e, 'running', $d);
            static::busy() && static::markBusy(true);
            $say && $say($k, $note);
        };
        // Part 63a: the database cache is dropped with the other tables, so nothing here may use it
        $cache = static::cacheOff();
        try {
            if (! static::bin('client') || ! static::bin('dump')) {
                throw new RuntimeException('Walang mysql o mysqldump na makita sa server.');
            }
            $src = static::source() ?? throw new RuntimeException('Walang nakitang lumang site sa tabi ng site na ito (folder na may .env at table na invoices).');
            $dst = static::target();
            $d['src'] = $src['db'].' · '.$src['site'];
            $d['dst'] = $dst['db'].' · '.$dst['site'];
            $step('env', $src['db'].' → '.$dst['db']);

            $backup = $dir.'/'.$dst['db'].'-'.$stamp.'.sql.gz';
            static::dump($dst, $backup);
            $d['backup'] = basename($backup);
            $step('backup', basename($backup).' · '.Health::size(filesize($backup)));

            $srcFile = $tmp[] = $dir.'/.source-'.$stamp.'.sql.gz';
            static::dump($src, $srcFile);
            $step('dump', Health::size(filesize($srcFile)).' · hindi binabago ang luma');

            // what is kept: the settings tables, Hub count settings, and the developer accounts
            $tables = array_values(array_filter(array_merge(self::ALWAYS, $keep ? self::KEEP : []), fn ($t) => Schema::hasTable($t)));
            $keepFile = $tmp[] = $dir.'/.keep-'.$stamp.'.sql';
            static::dump($dst, $keepFile, $tables, true);
            $kept = ['tables' => $tables, 'settings' => $keep, 'hubs' => $keep && Schema::hasColumn('logistichubs', 'count_mode') ? DB::table('logistichubs')->get(array_merge(['id'], self::HUB_COLS))->map(fn ($r) => (array) $r)->all() : []];
            $devs = Schema::hasColumn('users', 'is_developer') ? DB::table('users')->where('is_developer', true)->get()->map(fn ($r) => (array) $r)->all() : [];

            $loaded = true;
            static::markBusy(true);
            static::dropAll($dst);
            static::load($dst, $srcFile);
            $step('load', $keep ? 'pinalitan ang laman' : 'pinalitan ang lahat ng laman');

            \App\Support\SchemaMemo::flush();
            static::artisan(['migrate', '--force']);
            \App\Support\SchemaMemo::flush();
            DB::purge();
            DB::reconnect();
            static::frameworkTables();
            $d['steps']['load']['at'] ??= now()->format('H:i:s');
            $restored = static::restore($dst, $kept, $keepFile, $devs, $final);
            $d['added_devs'] = $restored['added'];
            static::persist($e, 'running', $d);
            $step('migrate', 'tapos');
            $step('restore', $restored['note']);

            $cmp = static::compare($src, $restored['added']);
            $bad = collect($cmp)->except('newest')->filter(fn ($r) => $r['a'] !== $r['b'])->keys();
            $d['compare'] = $cmp;
            if ($bad->isNotEmpty()) {
                throw new RuntimeException('Hindi tugma pagkatapos ng kopya: '.$bad->map(fn ($k) => self::COMPARE[$k] ?? $k)->join(', '));
            }
            $step('compare', 'tugma: '.number_format($cmp['invoices']['b']).' box, '.number_format($cmp['containers']['b']).' container, '.number_format($cmp['deliverylogs']['b']).' trip');

            if ($final) {
                AppSetting::put('dev.refresh.locked', true);
            }
            $d['done_at'] = now()->toIso8601String();
            static::persist($e, 'done', $d);
        } catch (\Throwable $ex) {
            $d['error'] = str($ex->getMessage())->limit(400)->toString();
            if ($loaded && $backup && is_file($backup)) {
                try {
                    static::dropAll(static::target());
                    static::load(static::target(), $backup);
                    \App\Support\SchemaMemo::flush();
                    DB::purge();
                    DB::reconnect();
                    static::frameworkTables();
                    $d['rolled_back'] = true;
                } catch (\Throwable $ex2) {
                    $d['error'] .= ' · Hindi naibalik: '.str($ex2->getMessage())->limit(200);
                }
            }
            \App\Support\SchemaMemo::flush();
            DB::purge();
            DB::reconnect();
            static::persist($e, ! empty($d['rolled_back']) ? 'rolled_back' : 'failed', $d);
            $say && $say('error', $d['error']);
        } finally {
            foreach ($tmp as $f) {
                @unlink($f);
            }
            static::prune($dir);
            static::markBusy(false);
            static::cacheBack($cache, ['dev.setup', 'dev.refresh.source', 'app.settings']);
        }

        return DevEvent::find($e->id) ?? $e;
    }

    /** The run's progress, in the database when the table is there, and always in a file (the tables are replaced while it runs). */
    protected static function persist(DevEvent $e, string $status, array $d): void
    {
        $row = ['kind' => 'refresh', 'status' => $status, 'data' => json_encode($d), 'user_id' => $e->user_id, 'created_at' => $e->created_at, 'updated_at' => now()];
        @file_put_contents(storage_path('app/'.self::BACKUPS.'/.run.json'), json_encode(['id' => $e->id] + $row));
        try {
            DB::table('dev_events')->updateOrInsert(['id' => $e->id], $row);
        } catch (\Throwable) {
            // the table is being replaced: the file has it
        }
    }

    /** The progress of a run, from the database or, while its tables are replaced, from the file. */
    public static function progress(int $id): ?array
    {
        try {
            if ($e = DevEvent::find($id)) {
                return ['status' => $e->status, 'data' => $e->data ?? [], 'at' => $e->updated_at];
            }
        } catch (\Throwable) {
        }
        $f = @json_decode((string) @file_get_contents(storage_path('app/'.self::BACKUPS.'/.run.json')), true);

        return $f && (int) $f['id'] === $id ? ['status' => $f['status'], 'data' => json_decode($f['data'], true) ?? [], 'at' => now()] : null;
    }

    // ------------------------------------------------------------------ the database work

    /** @return array{note: string, added: int} */
    protected static function restore(array $dst, array $kept, string $keepFile, array $devs, bool $final): array
    {
        $notes = [];
        $added = 0;
        if ($kept['tables']) {
            foreach ($kept['tables'] as $t) {
                if (Schema::hasTable($t)) {
                    DB::statement('SET FOREIGN_KEY_CHECKS=0');
                    DB::table($t)->truncate();
                }
            }
            static::load($dst, $keepFile);
            foreach ($kept['hubs'] as $h) {
                DB::table('logistichubs')->where('id', $h['id'])->update(array_intersect_key($h, array_flip(self::HUB_COLS)));
            }
            if (Schema::hasTable('app_settings')) {
                DB::table('app_settings')->where('key', 'like', 'sms.%')->delete();
            }
            if ($kept['settings']) {
                $notes[] = 'ibinalik ang settings ('.(count($kept['tables']) - count(array_intersect($kept['tables'], self::ALWAYS))).' table)';
            }
        }
        // Part 64: the Why on floor fixes on the old system's boxes again
        if ($kept['settings'] && ($n = rescue(fn () => \App\Support\Inventory\FloorFixes::reapply(), 0, false))) {
            $notes[] = $n.' Why on floor fix'.($n === 1 ? '' : 'es').' done again';
        }
        // Part 65: which Box issue types hold the box
        if ($kept['settings'] && ($n = rescue(fn () => \App\Support\Boxes\Holds::reapplyTypes(), 0, false))) {
            $notes[] = $n.' hold type'.($n === 1 ? '' : 's').' set again';
        }
        foreach (self::EMPTY as $t) {
            if (Schema::hasTable($t)) {
                DB::table($t)->truncate();
            }
        }
        // developer accounts: the old database has none
        foreach ($devs as $u) {
            $have = DB::table('users')->where('email', $u['email'])->first();
            if ($have) {
                DB::table('users')->where('id', $have->id)->update(['is_developer' => true, 'is_active' => true]);
            } else {
                unset($u['id']);
                DB::table('users')->insert(array_intersect_key($u, array_flip(Schema::getColumnListing('users'))));
                $added++;
            }
        }
        AppSetting::put('dev.test_mode', ! $final);
        if (Schema::hasTable('connector_links')) {
            $mine = array_map('intval', (array) json_decode((string) AppSetting::get('dev.paused_links', '[]'), true));
            if ($final) {
                // go-live: the connections this panel paused for testing run again
                DB::table('connector_links')->whereIn('id', $mine)->update(['paused_at' => null]);
                AppSetting::put('dev.paused_links', '[]');
                $mine && $notes[] = 'tuloy na ulit ang Connections';
            } else {
                $ids = DB::table('connector_links')->whereNull('paused_at')->pluck('id')->all();
                DB::table('connector_links')->whereIn('id', $ids)->update(['paused_at' => now()]);
                AppSetting::put('dev.paused_links', json_encode(array_values(array_unique(array_merge($mine, $ids)))));
                $notes[] = 'naka-pause ang Connections (test)';
            }
        }
        DB::statement('SET FOREIGN_KEY_CHECKS=1');

        return ['note' => implode(' · ', $notes) ?: 'tapos', 'added' => $added];
    }

    public static function bin(string $what): ?string
    {
        $names = $what === 'dump' ? ['mysqldump', 'mariadb-dump'] : ['mysql', 'mariadb'];

        if (array_key_exists($what, static::$bins)) {
            return static::$bins[$what];
        }
        foreach ($names as $n) {
            foreach (['/usr/bin/', '/usr/local/bin/', '/opt/plesk/mysql/bin/', ''] as $dir) {
                if ($found = static::runnable($dir.$n)) {
                    return static::$bins[$what] = $found;
                }
            }
        }

        return static::$bins[$what] = null;
    }

    /**
     * The full path of a program that can be run, or null. Asked through the shell, because Plesk's open_basedir
     * does not let PHP itself look at /usr/bin or /opt/plesk (is_file would fail there).
     */
    protected static function runnable(string $path): ?string
    {
        try {
            $p = new Process(['bash', '-c', str_contains($path, '/') ? 'test -x '.escapeshellarg($path).' && echo '.escapeshellarg($path) : 'command -v '.escapeshellarg($path)]);
            $p->run();
            $out = trim($p->getOutput());

            return $p->isSuccessful() && $out !== '' ? $out : null;
        } catch (\Throwable) {
            return null;
        }
    }

    /** The command-line PHP (the web runs PHP-FPM, so PHP_BINARY is not it there). */
    public static function php(): string
    {
        if (PHP_SAPI === 'cli') {
            return PHP_BINARY;
        }

        return static::$bins['php'] ??= static::runnable(PHP_BINDIR.'/php') ?? static::runnable('php') ?? 'php';
    }

    /** A file with the login for the mysql tools, readable only by this user, so no password is on a command line. */
    protected static function cnf(array $c): string
    {
        $f = tempnam(sys_get_temp_dir(), 'devdb');
        chmod($f, 0600);
        $q = fn ($v) => '"'.str_replace(['\\', '"'], ['\\\\', '\\"'], (string) $v).'"';
        file_put_contents($f, "[client]\nuser={$q($c['user'])}\npassword={$q($c['pass'])}\nhost={$q($c['host'])}\nport={$c['port']}\n");

        return $f;
    }

    protected static function shell(string $cmd, string $cnf): void
    {
        $p = new Process(['bash', '-c', 'set -o pipefail; '.$cmd], base_path(), null, null, 3600);
        $p->run();
        @unlink($cnf);
        if (! $p->isSuccessful()) {
            throw new RuntimeException(str(trim($p->getErrorOutput()) ?: 'error '.$p->getExitCode())->replace(["\n"], ' ')->limit(300)->toString());
        }
    }

    public static function dump(array $c, string $file, array $tables = [], bool $dataOnly = false): void
    {
        $cnf = static::cnf($c);
        $opts = '--single-transaction --quick --routines --triggers --no-tablespaces --default-character-set=utf8mb4'.($dataOnly ? ' --no-create-info --complete-insert --skip-triggers' : '');
        $list = $tables ? ' '.implode(' ', array_map('escapeshellarg', $tables)) : '';
        $out = str_ends_with($file, '.gz') ? ' | gzip > '.escapeshellarg($file) : ' > '.escapeshellarg($file);
        static::shell(escapeshellarg(static::bin('dump')).' --defaults-extra-file='.escapeshellarg($cnf).' '.$opts.' '.escapeshellarg($c['db']).$list.$out, $cnf);
    }

    public static function load(array $c, string $file): void
    {
        $cnf = static::cnf($c);
        $in = str_ends_with($file, '.gz') ? 'gzip -dc '.escapeshellarg($file).' | ' : 'cat '.escapeshellarg($file).' | ';
        static::shell($in.escapeshellarg(static::bin('client')).' --defaults-extra-file='.escapeshellarg($cnf).' --init-command='.escapeshellarg('SET FOREIGN_KEY_CHECKS=0').' '.escapeshellarg($c['db']), $cnf);
    }

    protected static function dropAll(array $c): void
    {
        $pdo = static::pdo($c);
        $pdo->exec('SET FOREIGN_KEY_CHECKS=0');
        foreach ($pdo->query("SHOW FULL TABLES WHERE Table_type = 'BASE TABLE'")->fetchAll(\PDO::FETCH_NUM) as [$t]) {
            $pdo->exec('DROP TABLE `'.str_replace('`', '``', $t).'`');
        }
        foreach ($pdo->query("SHOW FULL TABLES WHERE Table_type = 'VIEW'")->fetchAll(\PDO::FETCH_NUM) as [$t]) {
            $pdo->exec('DROP VIEW `'.str_replace('`', '``', $t).'`');
        }
        $pdo->exec('SET FOREIGN_KEY_CHECKS=1');
    }

    protected static function artisan(array $args): void
    {
        $php = static::php();
        // the cache table may not be there yet: migrate uses the file cache
        $p = new Process(array_merge([$php, 'artisan'], $args), base_path(), ['CACHE_STORE' => 'file'], null, 1800);
        $p->run();
        if (! $p->isSuccessful()) {
            throw new RuntimeException('migrate: '.str(trim($p->getErrorOutput() ?: $p->getOutput()))->replace("\n", ' ')->limit(300));
        }
    }

    // ------------------------------------------------------------------ Part 63a: safe while the tables are replaced

    /** Use the file cache from here on when the cache is in the database. Returns the store to go back to. */
    public static function cacheOff(): ?string
    {
        $was = config('cache.default');
        if (config('cache.stores.'.$was.'.driver') !== 'database') {
            return null;
        }
        app('cache')->setDefaultDriver('file');
        \App\Models\AppSetting::forgetMemo();

        return $was;
    }

    /** Back to the database cache, and forget these keys in both stores; never fails, even with no cache table. */
    public static function cacheBack(?string $was, array $forget = []): void
    {
        foreach ($forget as $k) {
            rescue(fn () => Cache::forget($k), null, false);
        }
        if ($was) {
            app('cache')->setDefaultDriver($was);
            \App\Models\AppSetting::forgetMemo();
            foreach ($forget as $k) {
                rescue(fn () => Cache::forget($k), null, false);
            }
        }
    }

    /** Laravel's own tables (cache, sessions, jobs): the old database may not have them. */
    public static function frameworkTables(): void
    {
        $s = Schema::connection(null);
        if (! $s->hasTable('cache')) {
            $s->create('cache', function ($t) {
                $t->string('key')->primary();
                $t->mediumText('value');
                $t->integer('expiration')->index();
            });
        }
        if (! $s->hasTable('cache_locks')) {
            $s->create('cache_locks', function ($t) {
                $t->string('key')->primary();
                $t->string('owner');
                $t->integer('expiration')->index();
            });
        }
        if (! $s->hasTable('sessions')) {
            $s->create('sessions', function ($t) {
                $t->string('id')->primary();
                $t->foreignId('user_id')->nullable()->index();
                $t->string('ip_address', 45)->nullable();
                $t->text('user_agent')->nullable();
                $t->longText('payload');
                $t->integer('last_activity')->index();
            });
        }
        if (! $s->hasTable('jobs')) {
            $s->create('jobs', function ($t) {
                $t->id();
                $t->string('queue')->index();
                $t->longText('payload');
                $t->unsignedTinyInteger('attempts');
                $t->unsignedInteger('reserved_at')->nullable();
                $t->unsignedInteger('available_at');
                $t->unsignedInteger('created_at');
            });
        }
        if (! $s->hasTable('job_batches')) {
            $s->create('job_batches', function ($t) {
                $t->string('id')->primary();
                $t->string('name');
                $t->integer('total_jobs');
                $t->integer('pending_jobs');
                $t->integer('failed_jobs');
                $t->longText('failed_job_ids');
                $t->mediumText('options')->nullable();
                $t->integer('cancelled_at')->nullable();
                $t->integer('created_at');
                $t->integer('finished_at')->nullable();
            });
        }
        if (! $s->hasTable('failed_jobs')) {
            $s->create('failed_jobs', function ($t) {
                $t->id();
                $t->string('uuid')->unique();
                $t->text('connection');
                $t->text('queue');
                $t->longText('payload');
                $t->longText('exception');
                $t->timestamp('failed_at')->useCurrent();
            });
        }
    }

    public static function busyPath(): string
    {
        return storage_path('app/'.self::BACKUPS.'/'.self::BUSY);
    }

    /** Mark (or clear) the time the tables are being replaced. Touched at every step, so a stopped run frees the site after 30 minutes. */
    public static function markBusy(bool $on): void
    {
        $f = static::busyPath();
        if ($on) {
            @mkdir(dirname($f), 0700, true);
            @touch($f);
        } else {
            @unlink($f);
        }
    }

    /** True while a refresh or a restore is replacing the tables (and it was alive in the last 30 minutes). */
    public static function busy(): bool
    {
        $f = static::busyPath();
        clearstatcache(true, $f);

        return is_file($f) && filemtime($f) >= time() - 1800;
    }

    /** The steps done so far, for the “Refresh in progress” page: read from the file only, never the database. */
    public static function busySteps(): array
    {
        $f = @json_decode((string) @file_get_contents(storage_path('app/'.self::BACKUPS.'/.run.json')), true);
        $d = is_array($f) ? (json_decode((string) ($f['data'] ?? ''), true) ?? []) : [];

        return collect(self::STEPS)->map(fn ($s, $k) => ['t' => $s[0], 'done' => isset($d['steps'][$k])])->all();
    }

    /** Keep the last 5 backups. */
    protected static function prune(string $dir): void
    {
        $files = glob($dir.'/*.sql.gz') ?: [];
        usort($files, fn ($a, $b) => filemtime($b) <=> filemtime($a));
        foreach (array_slice($files, 5) as $f) {
            @unlink($f);
        }
    }

    public static function backupPath(string $name): ?string
    {
        $p = storage_path('app/'.self::BACKUPS.'/'.basename($name));

        return is_file($p) && str_ends_with($p, '.sql.gz') ? $p : null;
    }
}
DISPATCH_FILE_END_16

# ---------------------------------------------------------------- app/Support/Inventory/FloorReasons.php
mkdir -p 'app/Support/Inventory'
cat > 'app/Support/Inventory/FloorReasons.php' <<'DISPATCH_FILE_END_17'
<?php

namespace App\Support\Inventory;

use App\Models\Boxes\BoxEvent;
use App\Models\Boxes\CountFlag;
use App\Models\Boxes\FloorFix;
use App\Models\Boxes\WhSection;
use App\Models\Deliverylog;
use App\Models\Inventory;
use App\Models\Tripinvoice;
use App\Models\Warehouse;
use App\Support\Boxes\CountFlags;
use Illuminate\Database\Eloquent\Builder;
use Illuminate\Support\Carbon;
use Illuminate\Support\Collection;
use Illuminate\Support\Facades\Schema;

/**
 * Part 64 (board 102): Inventory › Why on floor. For every box the system says is on the floor, the likely
 * reason, read from the data and the Box history. Nothing to type. The first group that fits wins.
 */
class FloorReasons
{
    public const OLD_DAYS = 30;

    /** key => [label, small line, hint, what to do (steps), so it does not happen again] */
    public const GROUPS = [
        'hold' => ['On hold', 'a Box issue holds it',
            'Naka-hold sa Box issues (hiling ng customer, consolidator o office). Nasa sahig talaga, sa section H.',
            ['Nasa section H dapat ang box. Huwag isakay.', 'Sa Box issues › On hold: “Release” pagdating ng petsa, o “Extend”.', 'Kinuha ng customer sa warehouse: “Picked up”. Lalabas sa inventory.'],
            'Laging may petsa ang hold, para kusang ipaalala ng system.'],
        'nowh' => ['No warehouse', 'from the old data',
            'Na-unload sa lumang system na walang warehouse. Tingnan muna ang 2 o 3 sa sahig.',
            ['Tingnan sa sahig ang 2 o 3 box (hanapin ang box number).', 'Kung nandoon: “Put in warehouse”. Papasok sa tamang warehouse.', 'Kung wala: “Not here: out of inventory”. Lalabas sa inventory, may tala sa Box history (hindi binubura).'],
            'Lahat ng bagong unload ay sa Scan app na: laging may warehouse ang box.'],
        'trip' => ['Trip over, not loaded', 'on a trip, never scanned loaded',
            'Nasa trip pero walang Load scan, at tapos na ang trip. Kadalasan: naisakay nang hindi na-scan.',
            ['Tanungin ang driver o tingnan ang resibo ng trip: naisakay ba?', 'Kung naisakay: “Left on its trip”. Lalabas sa inventory (walang status na ipapadala sa receiver).', 'Kung nasa sahig pa: “It is here”. Aalisin sa lumang trip at isasama sa susunod.'],
            'I-scan ang bawat box sa Load bago umalis ang truck.'],
        'miss' => ['Missing in count', 'section count, not found',
            'Hinanap sa Section count pero wala sa section niya.',
            ['Hanapin sa ibang section at sa X (Check address).', 'Kung nahanap: i-scan sa tamang section, o “It is here”.', 'Kung wala talaga: “Missing”. Bubuksan ang Missing box issue, at lalabas sa inventory.'],
            'Kapag nawala ang box, may sino at kailan na sa Box history, kaya madaling hanapin.'],
        'old' => ['No scan in 30+ days', 'last seen long ago',
            'Walang kahit anong scan nang 30+ araw. Malamang nailabas o na-deliver sa lumang system.',
            ['Bilangin ang mga section sa Scan app (Section count).', 'Ang hindi nahanap ay lilipat sa “Missing in count”.', 'Ang alam ninyong na-deliver na sa luma: “Delivered (date)”.'],
            'Section count bawat linggo, para walang box na tumatanda sa listahan.'],
        'none' => ['Not in any section', 'never counted',
            'Walang section ang box, kaya hindi pa ito nabibilang.',
            ['Buksan ang Section counts.', 'Bilangin ang mga section sa Scan app (Section count).', 'Ang hindi nahanap ay lilipat sa “Missing in count”.'],
            'Sa Unload, laging may section na ang box (Warehouse sections).'],
        'ok' => ['Looks fine', 'seen in the last 30 days',
            'Bagong scan. Malamang nasa sahig talaga.',
            ['Walang kailangang gawin. Nasa sahig talaga ang mga ito.', 'Isasama sa susunod na trip ng ruta nila (Plan trips).'],
            'Ilagay agad sa trip ang box na 7+ araw na sa sahig.'],
    ];

    /** @var array<string, array<int, string>> */
    protected static array $memo = [];

    public static function flush(): void
    {
        static::$memo = [];
    }

    /** The boxes on the floor of one warehouse (null: every warehouse). */
    public static function base(?int $warehouseId): Builder
    {
        return Inventory::onFloor($warehouseId);
    }

    /** box id => group key */
    public static function classify(?int $warehouseId): array
    {
        $key = (string) ($warehouseId ?? 'all');
        if (isset(static::$memo[$key])) {
            return static::$memo[$key];
        }
        $boxes = static::base($warehouseId)->get(array_filter(['invoices.id', 'invoices.warehouse_id', 'invoices.updated_at',
            Schema::hasColumn('invoices', 'wh_section_id') ? 'invoices.wh_section_id' : null,
            Schema::hasColumn('invoices', 'verified_at') ? 'invoices.verified_at' : null]));
        $ids = $boxes->pluck('id');
        $stale = static::staleTrips($ids);
        $missing = CountFlags::ready() ? CountFlag::whereNull('resolved_at')->where('kind', 'missing')->whereIn('invoice_id', $ids)->pluck('invoice_id')->flip() : collect();
        $seen = static::lastEvents($ids);
        $held = \App\Support\Boxes\Holds::among($ids);
        $withSections = Schema::hasTable('wh_sections') ? WhSection::where('is_active', true)->distinct()->pluck('warehouse_id')->flip() : collect();
        $old = now()->subDays(self::OLD_DAYS);

        $out = [];
        foreach ($boxes as $b) {
            $last = static::lastSeenAt($b, $seen[$b->id] ?? null);
            $out[$b->id] = match (true) {
                isset($held[$b->id]) => 'hold',
                ! $b->warehouse_id => 'nowh',
                isset($stale[$b->id]) => 'trip',
                isset($missing[$b->id]) => 'miss',
                ! $last || $last->lt($old) => 'old',
                isset($withSections[$b->warehouse_id]) && empty($b->wh_section_id) => 'none',
                default => 'ok',
            };
        }

        return static::$memo[$key] = $out;
    }

    /** group => count, in GROUPS order (No warehouse only for the whole inventory). */
    public static function counts(?int $warehouseId): array
    {
        $c = array_count_values(static::classify($warehouseId));
        $out = [];
        foreach (array_keys(self::GROUPS) as $g) {
            if ($g === 'nowh' && $warehouseId !== null) {
                continue;
            }
            $out[$g] = $c[$g] ?? 0;
        }

        return $out;
    }

    /** The boxes of one group, with when they were last seen and why. */
    public static function rows(?int $warehouseId, string $group, int $limit = 60): Collection
    {
        $ids = collect(static::classify($warehouseId))->filter(fn ($g) => $g === $group)->keys();
        $boxes = Inventory::whereIn('id', $ids->take($limit))->with('warehouse:id,name')->orderBy('id')->get();
        $last = static::latestEvents($boxes->pluck('id'));
        $stale = $group === 'trip' ? static::staleTrips($boxes->pluck('id'), true) : collect();
        $holds = $group === 'hold' ? \App\Support\Boxes\Holds::among($boxes->pluck('id')) : collect();

        return $boxes->map(function ($b) use ($last, $stale, $holds) {
            $e = $last[$b->id] ?? null;
            $t = $stale[$b->id] ?? null;
            $at = static::lastSeenAt($b, $e?->created_at);
            $h = $holds[$b->id] ?? null;
            [$seen, $sub] = match (true) {
                (bool) $h => [($h->boxissue?->issue_type ?? 'On hold').' · '.$h->created_at?->format('M j'), \App\Support\Boxes\Holds::until($h).' · '.(\App\Support\Boxes\Holds::WHO[$h->boxissue?->asked_by] ?? 'Office').' asked'],
                (bool) $t => ['On trip '.$t->trip_number.($t->delivery_date ? ' · '.Carbon::parse($t->delivery_date)->format('M j') : ''), 'trip over, never scanned loaded'],
                (bool) $e => [$e->title.' · '.$e->created_at->format('M j'), $e->created_at->diffForHumans()],
                (bool) $at => ['Unloaded · '.$at->format('M j'), $at->diffForHumans().' · before Box history'],
                default => ['No date', 'old system'],
            };

            return ['id' => $b->id, 'code' => $b->invoice, 'to' => (string) $b->receiver_name, 'place' => trim(collect([$b->receiver_city, $b->receiver_province])->filter()->join(', ')),
                'wh' => $b->warehouse?->name ?? 'No warehouse', 'seen' => $seen, 'sub' => $sub, 'trip' => $t?->id];
        })->values();
    }

    /** Boxes taken out of the inventory from this page (not undone). */
    public static function outRows(?int $warehouseId, int $limit = 60): Collection
    {
        if (! FloorFixes::ready()) {
            return collect();
        }

        return FloorFix::active()->out()->with(['invoice:id,invoice,receiver_name,receiver_province,warehouse_id', 'user:id,first_name'])
            ->when($warehouseId !== null, fn ($q) => $q->whereHas('invoice', fn ($i) => $i->where('warehouse_id', $warehouseId)))
            ->latest('id')->limit($limit)->get()
            ->map(fn (FloorFix $f) => ['id' => $f->id, 'code' => $f->code ?? $f->invoice?->invoice, 'to' => (string) $f->invoice?->receiver_name,
                'place' => (string) $f->invoice?->receiver_province, 'what' => FloorFixes::label($f), 'who' => trim(($f->user?->first_name ?? '').' · '.$f->created_at?->format('M j g:i A'), ' ·')]);
    }

    public static function outCount(?int $warehouseId): int
    {
        if (! FloorFixes::ready()) {
            return 0;
        }

        return FloorFix::active()->out()->when($warehouseId !== null, fn ($q) => $q->whereHas('invoice', fn ($i) => $i->where('warehouse_id', $warehouseId)))->count();
    }

    /** A trip is over: closed, back at the hub, or its delivery day has passed. */
    public static function tripOver(Builder $q): Builder
    {
        return $q->where(function ($t) {
            $t->whereDate('delivery_date', '<', today());
            if (Schema::hasColumn('deliverylogs', 'closed_at')) {
                $t->orWhereNotNull('closed_at')->orWhereNotNull('back_at');
            }
        });
    }

    /** box id => its trip, for boxes on a delivery trip that is over but never scanned loaded. */
    public static function staleTrips(iterable $ids, bool $withTrip = false): Collection
    {
        $ids = collect($ids)->all();
        if (! $ids) {
            return collect();
        }
        $rows = Tripinvoice::query()->whereIn('invoice_id', $ids)
            ->where(fn ($q) => $q->where('is_loaded', false)->orWhereNull('is_loaded'))
            ->where(fn ($q) => $q->where('is_delivered', false)->orWhereNull('is_delivered'))
            ->whereNotNull('deliverylog_id')
            ->whereIn('deliverylog_id', static::tripOver(Deliverylog::query())->select('id'))
            ->orderBy('id')->get(['id', 'invoice_id', 'deliverylog_id']);
        if (! $withTrip) {
            return $rows->pluck('deliverylog_id', 'invoice_id');
        }
        $trips = Deliverylog::whereIn('id', $rows->pluck('deliverylog_id'))->get(['id', 'trip_number', 'delivery_date'])->keyBy('id');

        return $rows->mapWithKeys(fn ($r) => [$r->invoice_id => $trips[$r->deliverylog_id] ?? null])->filter();
    }

    /** box id => newest Box history time */
    protected static function lastEvents(Collection $ids): Collection
    {
        if ($ids->isEmpty() || ! Schema::hasTable('box_events')) {
            return collect();
        }

        return $ids->chunk(2000)->flatMap(fn ($c) => BoxEvent::whereIn('invoice_id', $c->all())->groupBy('invoice_id')->selectRaw('invoice_id, max(created_at) as m')->pluck('m', 'invoice_id'));
    }

    /** box id => its newest Box history event */
    protected static function latestEvents(Collection $ids): Collection
    {
        if ($ids->isEmpty() || ! Schema::hasTable('box_events')) {
            return collect();
        }

        return BoxEvent::whereIn('id', BoxEvent::whereIn('invoice_id', $ids->all())->groupBy('invoice_id')->selectRaw('max(id)'))->get()->keyBy('invoice_id');
    }

    /** The newest of: Box history, unload, last change of the box row. */
    protected static function lastSeenAt($box, $event): ?Carbon
    {
        $best = null;
        foreach ([$event, $box->verified_at ?? null, $box->updated_at] as $v) {
            if (! $v) {
                continue;
            }
            try {
                $at = $v instanceof \DateTimeInterface ? Carbon::instance($v) : Carbon::parse((string) $v);
            } catch (\Throwable) {
                continue;
            }
            $best = $best && $best->gt($at) ? $best : $at;
        }

        return $best;
    }

    public static function warehouses(): Collection
    {
        return Warehouse::orderBy('name')->get(['id', 'name']);
    }
}
DISPATCH_FILE_END_17

# ---------------------------------------------------------------- app/Support/TruckSpace.php
mkdir -p 'app/Support'
cat > 'app/Support/TruckSpace.php' <<'DISPATCH_FILE_END_18'
<?php

namespace App\Support;

use App\Models\Boxes\BoxSize;
use App\Models\Deliverylog;
use App\Models\Invoice;
use App\Models\Truck;
use App\Models\Tripinvoice;
use Illuminate\Support\Collection;
use Illuminate\Support\Facades\Schema;

/**
 * Space from real sizes: box dimensions give each box type its space (next to the normal box),
 * the truck's cargo box gives how many normal boxes fit (packed about 85% full), and a reserve
 * keeps room for odd items (bikes, TVs). At loading, room left can be topped up with more boxes.
 */
class TruckSpace
{
    public const FILL = 85;

    public static function ready(): bool
    {
        static $ready = null;

        return $ready ??= Schema::hasColumn('trucks', 'reserve_pct');
    }

    public static function volume(?int $l, ?int $w, ?int $h): ?float
    {
        return $l && $w && $h ? (float) $l * $w * $h : null;
    }

    public static function boxVolume(?BoxSize $s): ?float
    {
        return $s ? static::volume($s->length_cm, $s->width_cm, $s->height_cm) : null;
    }

    /** Space from dimensions, next to the normal box (rounded to a half). */
    public static function spaceFromDims(BoxSize $s): ?float
    {
        $base = static::boxVolume(BoxSizes::base());
        $v = static::boxVolume($s);

        return $base && $v ? max(0.5, BoxSizes::half($v / $base)) : null;
    }

    /** How many normal boxes fit in the truck's cargo box, packed fill% full. */
    public static function fit(Truck $t): ?int
    {
        $base = static::boxVolume(BoxSizes::base());
        $cargo = static::ready() ? static::volume($t->cargo_length_cm, $t->cargo_width_cm, $t->cargo_height_cm) : null;

        return $base && $cargo ? (int) floor($cargo * (($t->fill_pct ?: self::FILL) / 100) / $base) : null;
    }

    /** The truck's space: set by hand, else from its cargo box, else 50. */
    public static function capacity(Truck $t, int $default = 50): int
    {
        return (int) ($t->capacity ?: static::fit($t) ?: $default);
    }

    /** Space the planner may fill: capacity minus the reserve. */
    public static function usable(Truck $t, int $default = 50): int
    {
        $r = static::ready() ? (int) ($t->reserve_pct ?? 0) : 0;

        return max(1, (int) floor(static::capacity($t, $default) * (1 - min(90, $r) / 100)));
    }

    /**
     * Room left on a trip once its boxes are loaded, and waiting boxes that fit, same provinces first.
     *
     * @return array{room: float, cap: int, boxes: Collection}
     */
    public static function topUp(Deliverylog $trip, int $max = 8): array
    {
        $truck = $trip->truck;
        if (! $truck) {
            return ['room' => 0.0, 'cap' => 0, 'boxes' => collect()];
        }
        $rows = Tripinvoice::with('invdata:id,boxtype,receiver_province,warehouse_id')->where('deliverylog_id', $trip->id)->get();
        $used = $rows->sum(fn ($r) => BoxSizes::spaceOf($r->invdata?->boxtype));
        $cap = static::capacity($truck);
        $room = BoxSizes::half(max(0, $cap - $used));
        if ($room < 1) {
            return ['room' => $room, 'cap' => $cap, 'boxes' => collect()];
        }
        $provinces = $rows->pluck('invdata.receiver_province')->filter()->map(fn ($p) => mb_strtolower(trim($p)))->unique()->values();
        $wh = $rows->pluck('invdata.warehouse_id')->filter()->mode()[0] ?? null;
        $cands = Invoice::query()->where('is_verified', true)->where('is_assigned', false)->where('wh_is_assigned', false)
            ->tap(fn ($q) => \App\Support\Inventory\FloorFixes::exclude($q)) // Part 64
            ->tap(fn ($q) => \App\Support\Boxes\Holds::exclude($q)) // Part 65: not while on hold
            ->where(fn ($q) => $q->where('is_delivered', false)->orWhereNull('is_delivered'))
            ->when($wh, fn ($q) => $q->where('warehouse_id', $wh))
            ->when($provinces->isNotEmpty(), fn ($q) => $q->whereIn(\Illuminate\Support\Facades\DB::raw('lower(trim(receiver_province))'), $provinces->all()))
            ->orderByDesc('is_priority')->orderBy('id')->limit(60)->get();
        $out = collect();
        $left = $room;
        foreach ($cands as $b) {
            $sp = BoxSizes::spaceOf($b->boxtype);
            if ($sp <= $left) {
                $out->push(['id' => $b->id, 'invoice' => $b->invoice, 'name' => \Illuminate\Support\Str::title((string) $b->receiver_name),
                    'place' => collect([$b->receiver_city, $b->receiver_province])->filter()->join(', '), 'space' => $sp, 'section' => $b->whSection?->code]);
                $left -= $sp;
            }
            if ($out->count() >= $max) {
                break;
            }
        }

        return ['room' => $room, 'cap' => $cap, 'boxes' => $out];
    }
}
DISPATCH_FILE_END_18

# ---------------------------------------------------------------- app/Support/Warehouses/Routes.php
mkdir -p 'app/Support/Warehouses'
cat > 'app/Support/Warehouses/Routes.php' <<'DISPATCH_FILE_END_19'
<?php

namespace App\Support\Warehouses;

use App\Models\Deliverylog;
use App\Models\Invoice;
use App\Models\User;
use App\Models\Warehouses\WarehouseRoute;
use App\Models\Warehouses\WarehouseRoutePlace;
use App\Support\Hubs\HubAreas;
use App\Support\Maps\Barangays;
use Illuminate\Support\Carbon;
use Illuminate\Support\Collection;
use Illuminate\Support\Facades\Schema;
use Illuminate\Support\Str;

/**
 * Routes (Part 55, board 98): the routes of a warehouse. A route is a list of cities (or whole provinces)
 * that the warehouse delivers direct (no partner hub). A city belongs to one route of a warehouse; a city
 * route wins over a whole-province route. Only the Warehouse panel uses routes.
 */
class Routes
{
    public const DAYS = ['mon' => 'Mon', 'tue' => 'Tue', 'wed' => 'Wed', 'thu' => 'Thu', 'fri' => 'Fri', 'sat' => 'Sat', 'sun' => 'Sun'];

    public const COLORS = ['#2fb36b', '#1d6fe0', '#8b5cf6', '#f59e0b', '#ec4899', '#0ea5a4', '#e5483b', '#64748b'];

    /** @var array<string, mixed> per-request memo */
    protected static array $memo = [];

    /** The memo lives for one app instance (one request, one test). */
    protected static function fresh(): void
    {
        if ((static::$memo['app'] ?? null) !== spl_object_id(app())) {
            static::$memo = ['app' => spl_object_id(app())];
        }
    }

    public static function ready(): bool
    {
        static::fresh();

        return static::$memo['ready'] ??= Schema::hasTable('warehouse_routes') && Schema::hasTable('warehouse_route_places');
    }

    public static function forget(): void
    {
        static::$memo = ['app' => spl_object_id(app())];
    }

    /** Province key: "NCR", "Metro Manila" and "Manila" are one; accents do not matter (Parañaque = Paranaque). */
    public static function pk(?string $province): string
    {
        return Coverage::key(Str::ascii((string) $province));
    }

    public static function ck(?string $city): string
    {
        return Barangays::cityKey(Str::ascii((string) $city));
    }

    /** Active routes of a warehouse, with their places, in order. */
    public static function of(?int $warehouseId): Collection
    {
        if (! $warehouseId || ! static::ready()) {
            return collect();
        }

        return static::$memo['of'][$warehouseId] ??= WarehouseRoute::with('places', 'truck:id,plate_no')
            ->where('warehouse_id', $warehouseId)->where('is_active', true)->orderBy('sort')->orderBy('id')->get();
    }

    public static function has(?int $warehouseId): bool
    {
        return static::of($warehouseId)->isNotEmpty();
    }

    public static function find(?int $warehouseId, ?int $routeId): ?WarehouseRoute
    {
        return $routeId ? static::of($warehouseId)->firstWhere('id', $routeId) : null;
    }

    /** place key => route id, for one warehouse: "pk|ck" (a city) and "pk|" (a whole province). */
    protected static function index(int $warehouseId): array
    {
        static::fresh();

        return static::$memo['index'][$warehouseId] ??= static::of($warehouseId)
            ->flatMap(fn (WarehouseRoute $r) => $r->places->mapWithKeys(fn ($p) => [$p->province_key.'|'.($p->city_key ?? '') => (int) $r->id]))
            ->all();
    }

    /** The route of a place in this warehouse (a city route wins over a whole-province route). */
    public static function routeIdFor(?int $warehouseId, ?string $province, ?string $city): ?int
    {
        if (! $warehouseId || ! static::ready()) {
            return null;
        }
        $ix = static::index($warehouseId);
        $pk = static::pk($province);
        $ck = static::ck($city);

        return $ix[$pk.'|'.$ck] ?? $ix[$pk.'|'] ?? null;
    }

    public static function routeFor(?int $warehouseId, ?string $province, ?string $city): ?WarehouseRoute
    {
        return static::find($warehouseId, static::routeIdFor($warehouseId, $province, $city));
    }

    /**
     * Boxes waiting in this warehouse for a direct trip (verified, not delivered, not on a trip, no partner hub).
     *
     * @return Collection<int, array{id: int, province: string, city: string, pk: string, ck: string, route: ?int}>
     */
    public static function pool(int $warehouseId, ?int $ownHub = null): Collection
    {
        static::fresh();

        return static::$memo['pool'][$warehouseId.'|'.$ownHub] ??= (function () use ($warehouseId, $ownHub) {
            $map = HubAreas::ready() ? HubAreas::map() : [];

            return Invoice::query()->where('warehouse_id', $warehouseId)->where('is_verified', true)
                ->tap(fn ($q) => \App\Support\Inventory\FloorFixes::exclude($q)) // Part 64
                ->tap(fn ($q) => \App\Support\Boxes\Holds::exclude($q)) // Part 65
                ->where(fn ($q) => $q->where('is_delivered', false)->orWhereNull('is_delivered'))
                ->where(fn ($q) => $q->where('is_assigned', false)->orWhereNull('is_assigned'))
                ->get(['id', 'receiver_province', 'receiver_city', 'receiver_barangay'])
                ->filter(function (Invoice $i) use ($map, $ownHub) {
                    if ($map === []) {
                        return true;
                    }
                    $i->setRelation('barangayFill', null);
                    $hub = HubAreas::hubOf($i, $map);

                    return $hub === null || $hub === $ownHub;
                })
                ->map(fn (Invoice $i) => ['id' => (int) $i->id, 'province' => Str::title(Str::squish((string) $i->receiver_province)),
                    'city' => Str::title(Str::squish((string) $i->receiver_city)), 'pk' => static::pk($i->receiver_province), 'ck' => static::ck($i->receiver_city),
                    'route' => static::routeIdFor($warehouseId, $i->receiver_province, $i->receiver_city)])
                ->values();
        })();
    }

    /** Boxes waiting per route: route id => count (0 = no route). */
    public static function waiting(int $warehouseId, ?int $ownHub = null): array
    {
        return static::pool($warehouseId, $ownHub)->countBy(fn ($b) => $b['route'] ?? 0)->all();
    }

    /** Invoice ids of the waiting boxes of a route (0 = the boxes with no route). */
    public static function ids(int $warehouseId, ?int $ownHub, int $routeId): array
    {
        return static::pool($warehouseId, $ownHub)->filter(fn ($b) => (int) ($b['route'] ?? 0) === $routeId)->pluck('id')->all();
    }

    /**
     * Provinces and their cities for the Routes page: from the waiting boxes and the routes' own places.
     *
     * @return array<string, array{province: string, n: int, route: ?int, cities: array<string, array{city: string, n: int, route: ?int}>}>
     */
    public static function places(int $warehouseId, ?int $ownHub = null): array
    {
        $out = [];
        foreach (static::pool($warehouseId, $ownHub) as $b) {
            if ($b['pk'] === '') {
                continue;
            }
            $out[$b['pk']] ??= ['province' => $b['province'], 'n' => 0, 'cities' => []];
            $out[$b['pk']]['n']++;
            if ($b['ck'] !== '') {
                $out[$b['pk']]['cities'][$b['ck']] ??= ['city' => $b['city'], 'n' => 0];
                $out[$b['pk']]['cities'][$b['ck']]['n']++;
            }
        }
        foreach (static::of($warehouseId) as $r) {
            foreach ($r->places as $p) {
                $out[$p->province_key] ??= ['province' => $p->province, 'n' => 0, 'cities' => []];
                if ($p->city_key) {
                    $out[$p->province_key]['cities'][$p->city_key] ??= ['city' => $p->city, 'n' => 0];
                }
            }
        }
        $ix = static::index($warehouseId);
        foreach ($out as $pk => &$p) {
            $p['route'] = $ix[$pk.'|'] ?? null;
            foreach ($p['cities'] as $ck => &$c) {
                $c['route'] = $ix[$pk.'|'.$ck] ?? null;
            }
            unset($c);
            uasort($p['cities'], fn ($a, $b) => [$b['n'], $a['city']] <=> [$a['n'], $b['city']]);
        }
        unset($p);
        uasort($out, fn ($a, $b) => [$b['n'], $a['province']] <=> [$a['n'], $b['province']]);

        return $out;
    }

    /** Cities with waiting boxes but no route (and not inside a whole-province route). */
    public static function lone(int $warehouseId, ?int $ownHub = null): Collection
    {
        return static::pool($warehouseId, $ownHub)->whereNull('route')->filter(fn ($b) => $b['pk'] !== '')
            ->groupBy(fn ($b) => $b['pk'].'|'.$b['ck'])
            ->map(fn ($g) => ['province' => $g->first()['province'], 'city' => $g->first()['city'], 'n' => $g->count()])
            ->sortByDesc('n')->values();
    }

    /** Create or change a route. */
    public static function save(int $warehouseId, ?int $routeId, array $data, ?User $by): WarehouseRoute
    {
        $name = Str::limit(Str::squish((string) ($data['name'] ?? '')), 60, '') ?: 'New route';
        $days = array_values(array_intersect(array_keys(static::DAYS), (array) ($data['days'] ?? [])));
        $color = in_array($data['color'] ?? null, static::COLORS, true) ? $data['color'] : static::COLORS[0];
        $route = $routeId ? WarehouseRoute::where('warehouse_id', $warehouseId)->findOrFail($routeId) : new WarehouseRoute(['warehouse_id' => $warehouseId,
            'sort' => (int) WarehouseRoute::where('warehouse_id', $warehouseId)->max('sort') + 1, 'user_id' => $by?->id]);
        $route->fill(['name' => $name, 'color' => $color, 'days' => $days, 'truck_id' => ($data['truck_id'] ?? null) ?: null, 'is_active' => true])->save();
        Coverage::log($warehouseId, Coverage::name($warehouseId).' · route '.$name.($routeId ? ' changed' : ' added'), $by);
        static::forget();

        return $route;
    }

    /**
     * Put a city (or a whole province, $city null) on a route, or take it off ($on false).
     * A place belongs to one route of the warehouse: putting it on moves it from any other route.
     */
    public static function setPlace(int $warehouseId, int $routeId, string $province, ?string $city, bool $on, ?User $by): void
    {
        $route = WarehouseRoute::where('warehouse_id', $warehouseId)->findOrFail($routeId);
        $pk = static::pk($province);
        $ck = filled($city) ? static::ck($city) : null;
        if ($pk === '') {
            return;
        }
        $same = fn ($q) => $ck ? $q->where('city_key', $ck) : $q->whereNull('city_key');
        if (! $on) {
            WarehouseRoutePlace::where('warehouse_route_id', $route->id)->where('province_key', $pk)->where($same)->delete();
        } else {
            WarehouseRoutePlace::where('warehouse_id', $warehouseId)->where('province_key', $pk)->where($same)->delete();
            WarehouseRoutePlace::create(['warehouse_route_id' => $route->id, 'warehouse_id' => $warehouseId,
                'province' => Str::title(Str::squish($province)), 'province_key' => $pk,
                'city' => $ck ? Str::title(Str::squish((string) $city)) : null, 'city_key' => $ck]);
        }
        Coverage::log($warehouseId, 'Route '.$route->name.': '.($on ? '+ ' : '− ').($ck ? Str::title((string) $city).', ' : '').Str::title($province), $by);
        static::forget();
    }

    public static function remove(int $warehouseId, int $routeId, ?User $by): void
    {
        $route = WarehouseRoute::where('warehouse_id', $warehouseId)->findOrFail($routeId);
        WarehouseRoutePlace::where('warehouse_route_id', $route->id)->delete();
        $route->update(['is_active' => false]);
        Coverage::log($warehouseId, 'Route '.$route->name.' removed', $by);
        static::forget();
    }

    /** Is it a day of the route? No days set = every day. */
    public static function isDay(WarehouseRoute $r, ?Carbon $date = null): bool
    {
        $days = (array) ($r->days ?? []);

        return $days === [] || in_array(Str::lower(($date ?? today())->format('D')), $days, true);
    }

    public static function daysText(WarehouseRoute $r): string
    {
        $days = (array) ($r->days ?? []);

        return $days === [] ? 'Every day' : collect(static::DAYS)->only($days)->values()->join(' · ');
    }

    /** The route of a trip (Warehouse panel only). */
    public static function ofTrip(Deliverylog $trip): ?WarehouseRoute
    {
        if (! static::ready() || ! static::tripColumn() || ! $trip->route_id) {
            return null;
        }

        return static::$memo['trip'][$trip->route_id] ??= WarehouseRoute::find($trip->route_id);
    }

    public static function tripColumn(): bool
    {
        static::fresh();

        return static::$memo['col'] ??= Schema::hasTable('deliverylogs') && Schema::hasColumn('deliverylogs', 'route_id');
    }
}
DISPATCH_FILE_END_19

# ---------------------------------------------------------------- app/Support/Warehouses/Sorter.php
mkdir -p 'app/Support/Warehouses'
cat > 'app/Support/Warehouses/Sorter.php' <<'DISPATCH_FILE_END_20'
<?php

namespace App\Support\Warehouses;

use App\Models\Deliverylog;
use App\Models\Invoice;
use App\Models\Tripinvoice;
use App\Models\User;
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
    public const BAD = ['wrong_route', 'no_route', 'other_trip', 'delivered', 'unknown', 'not_here', 'not_unloaded', 'locked', 'hold'];

    public static function ready(): bool
    {
        return Schema::hasTable('sort_scans') && Routes::ready() && Routes::tripColumn();
    }

    /** May this person sort? A warehouse person whose warehouse has routes. */
    public static function allowed(?User $u): bool
    {
        return $u && static::ready() && $u->warehouse_id && $u->logistichub_id && Routes::has((int) $u->warehouse_id);
    }

    /** Open route trips of the person's warehouse: direct, with a route, not locked, not on the road. */
    public static function openTrips(User $u): Collection
    {
        // Part 58d: only trips whose route belongs to the user's own warehouse, so two warehouses on one hub never mix
        $routeIds = \App\Models\Warehouses\WarehouseRoute::where('warehouse_id', (int) $u->warehouse_id)->pluck('id');

        return Deliverylog::with('truck')->where('logistichub_id', $u->logistichub_id)->whereColumn('assigned_to', 'logistichub_id')
            ->whereIn('route_id', $routeIds)->where('is_active', true)->where(fn ($q) => $q->where('is_lock', false)->orWhereNull('is_lock'))
            ->when(Schema::hasColumn('deliverylogs', 'taken_at'), fn ($q) => $q->whereNull('taken_at'))
            ->orderBy('departure_date')->orderBy('id')->get();
    }

    /** What the picker sees of a trip. */
    public static function info(Deliverylog $t): array
    {
        $r = Routes::ofTrip($t);
        $space = static::spaceOn($t);

        return ['id' => (int) $t->id, 'number' => (string) $t->trip_number, 'route' => $r?->id, 'name' => $r?->name ?? 'Route', 'color' => $r?->color ?? '#64748b',
            'plate' => $t->truck?->plate_no, 'cap' => static::cap($t), 'space' => $space, 'boxes' => Tripinvoice::where('deliverylog_id', $t->id)->count(),
            'date' => $t->departure_date?->format('D, M j')];
    }

    public static function cap(Deliverylog $t): int
    {
        return $t->truck ? TruckSpace::usable($t->truck, CityTrips::DEFAULT_CAPACITY) : CityTrips::DEFAULT_CAPACITY;
    }

    /** Space taken on a trip (box sizes when they are on, else 1 a box). */
    public static function spaceOn(Deliverylog $t): float
    {
        return (float) DB::table('tripinvoices')->join('invoices', 'invoices.id', '=', 'tripinvoices.invoice_id')->where('tripinvoices.deliverylog_id', $t->id)
            ->pluck('invoices.boxtype')->sum(fn ($b) => BoxSizes::spaceOf($b));
    }

    /** The trips this person is filling now (kept for the day). */
    public static function selection(User $u): array
    {
        return array_values(array_map('intval', (array) Cache::get('sort.open.'.$u->id, [])));
    }

    public static function select(User $u, array $ids): array
    {
        $ok = static::openTrips($u)->pluck('id')->map(fn ($i) => (int) $i)->all();
        $ids = array_values(array_unique(array_filter(array_map('intval', $ids), fn ($i) => in_array($i, $ok, true))));
        Cache::put('sort.open.'.$u->id, $ids, now()->endOfDay());

        return $ids;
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
    public static function scan(User $u, array $ids, string $code): array
    {
        // Part 60: this scan writes its own Box history event; the model hooks stay quiet meanwhile
        \App\Support\Boxes\BoxEvents::$quiet = true;
        try {
            return static::scanBox($u, $ids, $code);
        } finally {
            \App\Support\Boxes\BoxEvents::$quiet = false;
        }
    }

    protected static function scanBox(User $u, array $ids, string $code): array
    {
        $code = Str::upper(trim($code));
        $out = fn (string $kind, string $big, string $sub, array $more = []) => static::record($u, $code, $kind, $more + ['big' => $big, 'sub' => $sub]) + ['kind' => $kind, 'code' => $code, 'big' => $big, 'sub' => $sub,
            'combo' => $more['combo'] ?? null, 'btn' => $more['btn'] ?? 'OK, scan next', 'dock' => $more['dock'] ?? null, 'color' => $more['color'] ?? null, 'trip' => $more['trip'] ?? null, 'set' => $more['set'] ?? null, 'rname' => $more['rname'] ?? null];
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
        $more = ['invoice' => $box->id, 'province' => $box->receiver_province, 'city' => $box->receiver_city];
        $back = $box->whSection ? 'Section '.$box->whSection->code.' · '.$box->whSection->name : 'its place in the warehouse';
        if ($box->is_delivered) {
            return $out('delivered', 'Delivered already', $tag.'. Give it to the office.', $more + ['btn' => 'OK, I\'ll give it to the office']);
        }
        // Part 65: a box on hold goes on no trip
        if ($hold = \App\Support\Boxes\Holds::of($box)) {
            return $out('hold', 'ON HOLD', $tag.'. '.\App\Support\Boxes\Holds::line($hold).'. Put it in section H.', $more + ['btn' => 'OK, I\'ll put it aside']);
        }
        $on = Tripinvoice::with('deliverylog')->where('invoice_id', $box->id)->whereHas('deliverylog')->latest('id')->first();
        if ($on && in_array((int) $on->deliverylog_id, $ids, true)) {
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
        $rid = Routes::routeIdFor((int) $u->warehouse_id, $box->receiver_province, $box->receiver_city);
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
        $trip = $mine->first(fn ($t) => static::spaceOn($t) + $size <= static::cap($t));
        if (! $trip) {
            $t = $mine->first();

            return $out('full', '⚠ Truck full: '.($route?->name ?? 'route'), static::spaceOn($t).' / '.static::cap($t).' space on '.($t->truck?->plate_no ?? 'the truck').'. Put it aside for the next '.($route?->name ?? '').' trip, or ask the office for one more trip.',
                $more + ['route' => $rid, 'trip' => (int) $t->id, 'btn' => 'OK, I\'ll put it aside']);
        }
        if ($trip->is_lock) {
            return $out('locked', 'Trip locked', 'Trip '.$trip->trip_number.' is locked. Ask the office.', $more + ['btn' => 'OK']);
        }
        app(TripAssignment::class)->addToDeliveryTrip($trip, [$box]);

        return $out('ok', '➜ '.($route?->name ?? $trip->trip_number), $tag.'. On trip '.$trip->trip_number.($trip->truck ? ' · truck '.$trip->truck->plate_no : '').'. Take it to the truck.',
            $more + ['route' => $rid, 'trip' => (int) $trip->id, 'dock' => null, 'color' => $route?->color, 'combo' => static::comboText($box, $trip), 'set' => static::setInfo($box, $trip), 'rname' => $route?->name]);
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
            'code' => Str::limit($code, 60, ''), 'deliverylog_id' => $more['trip'] ?? null, 'route_id' => $more['route'] ?? null, 'result' => $kind,
            'province' => isset($more['province']) ? Str::limit((string) $more['province'], 120, '') : null, 'city' => isset($more['city']) ? Str::limit((string) $more['city'], 120, '') : null]);
        if ($code !== '') {
            $ok = $kind === 'ok';
            \App\Support\Boxes\BoxEvents::log($more['invoice'] ?? null, 'sort', $ok ? 'Sorted to '.ltrim((string) ($more['big'] ?? ''), '➜ ') : 'Sort refused · '.($more['big'] ?? $kind),
                ['user' => $u, 'code' => $code, 'result' => $ok ? 'ok' : (in_array($kind, ['full', 'dup'], true) ? 'warn' : 'bad'), 'detail' => $more['sub'] ?? null, 'ref_type' => isset($more['trip']) ? 'trip' : null, 'ref_id' => $more['trip'] ?? null]);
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
DISPATCH_FILE_END_20

# ---------------------------------------------------------------- database/migrations/2026_12_13_000068_box_issue_holds_part65.php
mkdir -p 'database/migrations'
cat > 'database/migrations/2026_12_13_000068_box_issue_holds_part65.php' <<'DISPATCH_FILE_END_21'
<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

/**
 * Part 65 (board 103): a hold is a Box issue whose type “holds the box”. The box stays in the warehouse
 * but is not planned, sorted, loaded or delivered until the hold is released.
 */
return new class extends Migration
{
    public function up(): void
    {
        Schema::table('boxissues', function (Blueprint $t) {
            if (! Schema::hasColumn('boxissues', 'holds_box')) {
                $t->boolean('holds_box')->default(false);
            }
            if (! Schema::hasColumn('boxissues', 'asked_by')) {
                $t->string('asked_by', 20)->nullable(); // customer, consolidator, office
            }
        });
        Schema::table('invoiceissues', function (Blueprint $t) {
            if (! Schema::hasColumn('invoiceissues', 'hold_status')) {
                $t->string('hold_status', 12)->nullable()->index(); // on, released, picked
                $t->date('hold_until')->nullable();
                $t->timestamp('released_at')->nullable();
                $t->foreignId('released_by')->nullable();
            }
        });
    }

    public function down(): void
    {
        Schema::table('invoiceissues', fn (Blueprint $t) => $t->dropColumn(['hold_status', 'hold_until', 'released_at', 'released_by']));
        Schema::table('boxissues', fn (Blueprint $t) => $t->dropColumn(['holds_box', 'asked_by']));
    }
};
DISPATCH_FILE_END_21

# ---------------------------------------------------------------- resources/css/filament/admin/theme.css
mkdir -p 'resources/css/filament/admin'
cat > 'resources/css/filament/admin/theme.css' <<'DISPATCH_FILE_END_22'
@import '../../../../vendor/filament/filament/resources/css/theme.css';

/* The Archivo font comes with the app (no internet needed): pages open fast even on a slow connection. */
@import '@fontsource/archivo/latin-400.css';
@import '@fontsource/archivo/latin-500.css';
@import '@fontsource/archivo/latin-600.css';
@import '@fontsource/archivo/latin-700.css';
@import '@fontsource/archivo/latin-800.css';
@import '@fontsource/archivo/latin-900.css';

@source '../../../../app/Filament/**/*';
@source '../../../../resources/views/filament/**/*';
@source '../../../../resources/views/components/**/*';

/*
 * Dispatch theme — "manifest & signal".
 * Harbour navy for the frame, signal yellow for action, colour only where it
 * carries meaning (scan outcomes, progress). Shared by all four panels.
 */
:root {
    --ds-navy: #0e2433;
    --ds-navy-2: #16334a;
    --ds-navy-3: #24465f;
    --ds-signal: #f6be00;
    --ds-steel: #5b6b78;
    --ds-deck: #f3f5f7;
    --ds-ok: #17895e;
    --ds-warn: #e08a00;
    --ds-bad: #cf3b3b;
    --ds-radius-lg: 0.875rem;
    --ds-radius: 0.625rem;
}

body {
    font-feature-settings: 'tnum' 1, 'ss01' 1;
}

/* ------------------------------------------------------------------ frame */

.fi-body {
    background: var(--ds-deck);
}

.dark .fi-body {
    background: #0a1a26;
}

.fi-sidebar {
    background: var(--ds-navy);
    border-inline-end: 0;
}

.fi-sidebar-header {
    background: var(--ds-navy);
    box-shadow: none;
    border-bottom: 1px solid rgb(255 255 255 / 0.06);
}

.fi-sidebar .fi-sidebar-group-label,
.fi-sidebar .fi-sidebar-group-btn {
    color: rgb(255 255 255 / 0.5);
}

.fi-sidebar .fi-sidebar-item-btn {
    color: rgb(255 255 255 / 0.78);
    border-radius: var(--ds-radius);
}

.fi-sidebar .fi-sidebar-item-icon {
    color: rgb(255 255 255 / 0.45);
}

.fi-sidebar .fi-sidebar-item-label {
    color: inherit;
}

.fi-sidebar .fi-sidebar-item-btn:hover,
.fi-sidebar .fi-sidebar-item-btn:focus-visible {
    background: var(--ds-navy-2);
    color: #fff;
}

/* Active item: a signal-yellow tab on the left edge, like a door stripe. */
.fi-sidebar .fi-sidebar-item.fi-active > .fi-sidebar-item-btn {
    background: var(--ds-navy-3);
    color: #fff;
    box-shadow: inset 3px 0 0 var(--ds-signal);
}

.fi-sidebar .fi-sidebar-item.fi-active .fi-sidebar-item-icon {
    color: var(--ds-signal);
}

.fi-sidebar .fi-sidebar-item-grouped-border-part {
    background: rgb(255 255 255 / 0.18);
}

.fi-sidebar-footer,
.ds-sidebar-footer {
    color: rgb(255 255 255 / 0.4);
    font-size: 0.75rem;
    padding: 0.75rem 1.25rem 1rem;
}

.fi-topbar > nav,
.fi-topbar {
    background: rgb(255 255 255 / 0.92);
    backdrop-filter: blur(8px);
    box-shadow: 0 1px 0 rgb(14 36 51 / 0.08);
}

.dark .fi-topbar > nav,
.dark .fi-topbar {
    background: rgb(14 36 51 / 0.92);
}

/* Brand mark */
.ds-brand {
    display: inline-flex;
    align-items: center;
    gap: 0.625rem;
    line-height: 1;
}

.ds-brand__mark {
    width: 2.1rem;
    height: 2.1rem;
    flex: none;
}

.ds-brand__text {
    display: flex;
    flex-direction: column;
    gap: 0.2rem;
}

.ds-brand__name {
    font-weight: 800;
    font-size: 1.05rem;
    letter-spacing: -0.01em;
    color: var(--ds-navy);
}

.ds-brand__area {
    font-size: 0.72rem;
    font-weight: 600;
    color: var(--ds-steel);
}

.fi-sidebar .ds-brand__name,
.dark .ds-brand__name {
    color: #fff;
}

.fi-sidebar .ds-brand__area,
.dark .ds-brand__area {
    color: var(--ds-signal);
}

.fi-sidebar .ds-brand__mark rect:first-child {
    fill: #23435b;
}

/* ---------------------------------------------------------------- content */

.fi-header-heading {
    letter-spacing: -0.02em;
    font-weight: 800;
}

.fi-section,
.fi-ta-ctn,
.fi-wi-stats-overview-stat {
    border-radius: var(--ds-radius-lg);
    box-shadow: 0 1px 2px rgb(14 36 51 / 0.06);
}

.fi-ta-header-cell {
    font-weight: 600;
    color: var(--ds-steel);
}

.fi-wi-stats-overview-stat {
    position: relative;
    overflow: hidden;
}

.fi-wi-stats-overview-stat-value {
    font-weight: 800;
    letter-spacing: -0.02em;
}

/* --------------------------------------------------------------- sign-in */

.fi-simple-layout {
    background:
        repeating-linear-gradient(90deg, transparent 0 46px, rgb(255 255 255 / 0.035) 46px 48px),
        var(--ds-navy);
}

.fi-simple-main {
    border-radius: 1.25rem;
    box-shadow: 0 30px 60px -20px rgb(0 0 0 / 0.45);
    border-top: 6px solid var(--ds-signal);
}

/* ------------------------------------------------------------ scan station */

.ds-station {
    display: grid;
    gap: 1.25rem;
    align-items: start;
}

@media (min-width: 1100px) {
    .ds-station {
        grid-template-columns: minmax(22rem, 2fr) 3fr;
    }
}

.ds-station__panel,
.ds-station__result {
    display: flex;
    flex-direction: column;
    gap: 1.25rem;
}

.ds-station__panel {
    background: #fff;
    border-radius: var(--ds-radius-lg);
    padding: 1.25rem;
    box-shadow: 0 1px 2px rgb(14 36 51 / 0.06), 0 0 0 1px rgb(14 36 51 / 0.05);
}

.dark .ds-station__panel {
    background: rgb(255 255 255 / 0.04);
    box-shadow: 0 0 0 1px rgb(255 255 255 / 0.08);
}

.ds-station__title {
    display: flex;
    gap: 0.875rem;
    align-items: center;
}

.ds-station__title h2 {
    font-size: 1.125rem;
    font-weight: 750;
    color: var(--ds-navy);
}

.dark .ds-station__title h2 {
    color: #fff;
}

.ds-station__title p {
    font-size: 0.875rem;
    color: var(--ds-steel);
    max-width: 38ch;
}

.ds-station__badge {
    display: grid;
    place-items: center;
    width: 2.75rem;
    height: 2.75rem;
    border-radius: 0.75rem;
    background: var(--ds-navy);
    color: var(--ds-signal);
    flex: none;
}

/* Progress */
.ds-progress__head {
    display: flex;
    justify-content: space-between;
    align-items: baseline;
    gap: 1rem;
    margin-bottom: 0.5rem;
    font-size: 0.875rem;
}

.ds-progress__label {
    color: var(--ds-steel);
    font-weight: 600;
}

.ds-progress__count strong {
    font-size: 1.5rem;
    font-weight: 800;
    color: var(--ds-navy);
}

.dark .ds-progress__count strong {
    color: #fff;
}

.ds-progress__pct {
    margin-inline-start: 0.5rem;
    color: var(--ds-steel);
}

.ds-progress__track {
    height: 0.75rem;
    border-radius: 999px;
    background: rgb(14 36 51 / 0.08);
    overflow: hidden;
}

.dark .ds-progress__track {
    background: rgb(255 255 255 / 0.1);
}

.ds-progress__bar {
    height: 100%;
    border-radius: inherit;
    background: var(--ds-signal);
    transition: width 0.35s ease;
}

.ds-progress.is-done .ds-progress__bar {
    background: var(--ds-ok);
}

.ds-progress__done {
    display: flex;
    align-items: center;
    gap: 0.4rem;
    margin-top: 0.625rem;
    color: var(--ds-ok);
    font-weight: 600;
    font-size: 0.875rem;
}

/* Result card — the invoice number painted large, like on a container door. */
.ds-result {
    --ds-tone: var(--ds-ok);
    background: #fff;
    border-radius: var(--ds-radius-lg);
    box-shadow: 0 1px 2px rgb(14 36 51 / 0.06), 0 0 0 1px rgb(14 36 51 / 0.05);
    border-inline-start: 0.6rem solid var(--ds-tone);
    padding: 1.25rem 1.5rem 1.5rem;
}

.dark .ds-result {
    background: rgb(255 255 255 / 0.04);
}

.ds-result--warning {
    --ds-tone: var(--ds-warn);
}

.ds-result--danger {
    --ds-tone: var(--ds-bad);
}

.ds-result__head {
    display: flex;
    align-items: center;
    gap: 1rem;
}

.ds-result__icon {
    color: var(--ds-tone);
    flex: none;
}

.ds-result__eyebrow {
    font-size: 0.875rem;
    font-weight: 600;
    color: var(--ds-tone);
}

.ds-result__invoice {
    font-size: clamp(2.25rem, 5vw, 3.5rem);
    line-height: 1;
    font-weight: 900;
    letter-spacing: 0.01em;
    color: var(--ds-navy);
    word-break: break-all;
}

.dark .ds-result__invoice {
    color: #fff;
}

.ds-result__message {
    font-size: 1.25rem;
    font-weight: 700;
    color: var(--ds-navy);
}

.dark .ds-result__message {
    color: #fff;
}

.ds-result__chip {
    margin-inline-start: auto;
    align-self: flex-start;
    padding: 0.3rem 0.7rem;
    border-radius: 999px;
    background: var(--ds-navy);
    color: var(--ds-signal);
    font-size: 0.8rem;
    font-weight: 700;
    white-space: nowrap;
}

.ds-result__grid {
    display: grid;
    gap: 0.875rem 1.5rem;
    margin-top: 1.25rem;
    padding-top: 1.25rem;
    border-top: 1px dashed rgb(14 36 51 / 0.15);
}

@media (min-width: 640px) {
    .ds-result__grid {
        grid-template-columns: 1fr 1fr;
    }
}

.ds-result__grid dt {
    font-size: 0.78rem;
    color: var(--ds-steel);
}

.ds-result__grid dd {
    font-size: 1rem;
    color: rgb(14 36 51 / 0.9);
}

.dark .ds-result__grid dd {
    color: rgb(255 255 255 / 0.88);
}

.ds-result__strong {
    font-size: 1.2rem !important;
    font-weight: 700;
}

.ds-result__actions {
    display: flex;
    flex-wrap: wrap;
    gap: 0.5rem;
    margin-top: 1.25rem;
}

.ds-result__actions:empty {
    display: none;
}

/* Household list */
.ds-household {
    background: #fff;
    border-radius: var(--ds-radius-lg);
    box-shadow: 0 0 0 1px rgb(14 36 51 / 0.06);
    padding: 1rem 1.25rem;
}

.dark .ds-household {
    background: rgb(255 255 255 / 0.04);
}

.ds-household__head {
    display: flex;
    align-items: center;
    gap: 0.5rem;
    font-weight: 700;
    color: var(--ds-navy);
}

.dark .ds-household__head {
    color: #fff;
}

.ds-household__sub {
    margin-inline-start: auto;
    font-weight: 500;
    font-size: 0.85rem;
    color: var(--ds-steel);
}

.ds-household__list {
    margin-top: 0.75rem;
    display: grid;
    gap: 0.25rem;
}

.ds-household__list li {
    display: grid;
    grid-template-columns: auto 1fr auto auto;
    gap: 0.75rem;
    align-items: center;
    padding: 0.5rem 0.25rem;
    border-top: 1px solid rgb(14 36 51 / 0.06);
    color: var(--ds-steel);
    font-size: 0.9rem;
}

.ds-household__list li.is-done {
    color: var(--ds-ok);
}

.ds-household__invoice {
    font-weight: 700;
    color: var(--ds-navy);
}

.dark .ds-household__invoice {
    color: #fff;
}

/* Empty state */
.ds-empty {
    display: grid;
    justify-items: center;
    text-align: center;
    gap: 0.5rem;
    padding: 3.5rem 1.5rem;
    border-radius: var(--ds-radius-lg);
    border: 2px dashed rgb(14 36 51 / 0.14);
    color: var(--ds-steel);
}

.ds-empty__title {
    font-size: 1.125rem;
    font-weight: 700;
    color: var(--ds-navy);
}

.dark .ds-empty__title {
    color: #fff;
}

.ds-empty__text {
    max-width: 36ch;
    font-size: 0.9rem;
}

/* Trip progress (dashboard table) */
.ds-trip-progress {
    display: flex;
    align-items: center;
    gap: 0.75rem;
    min-width: 12rem;
    padding-inline: 0.75rem;
}

.ds-trip-progress__track {
    position: relative;
    flex: 1;
    height: 0.5rem;
    border-radius: 999px;
    background: rgb(14 36 51 / 0.08);
    overflow: hidden;
}

.ds-trip-progress__track > span {
    position: absolute;
    inset-block: 0;
    left: 0;
    border-radius: inherit;
}

.ds-trip-progress__loaded {
    background: var(--ds-signal);
}

.ds-trip-progress__delivered {
    background: var(--ds-ok);
}

.ds-trip-progress__nums {
    font-size: 0.85rem;
    font-weight: 700;
    white-space: nowrap;
}

.ds-trip-progress__nums span {
    font-weight: 400;
    color: var(--ds-steel);
}

@media (prefers-reduced-motion: reduce) {
    .ds-progress__bar {
        transition: none;
    }
}

/* Larger stat labels on the inventory widget (kept from the original theme). */
.fi-wi-stats-overview-stat-label {
    font-weight: 600;
}

/* The station's result card already shows the last scan (with the right colour). */
.ds-station .bb-scanner__last {
    display: none;
}

/* =================================================================
 * Sign-in pages — one design per panel (Admin, Partner hub,
 * Warehouse, Delivery). Filament's own form is placed inside.
 * ================================================================= */

.ds-auth-main {
    min-height: 100vh;
    min-height: 100dvh;
}

.ds-auth {
    --ds-input-h: 3.25rem;
    min-height: 100vh;
    min-height: 100dvh;
    color: var(--ds-navy);
    font-family: Archivo, ui-sans-serif, system-ui, sans-serif;
}

/* Company name + logo */
.ds-company {
    display: inline-flex;
    align-items: center;
    gap: 0.875rem;
}

.ds-company__logo {
    width: 3.25rem;
    height: 3.25rem;
    border-radius: 0.75rem;
    object-fit: contain;
    background: #fff;
    flex: none;
}

.ds-company__logo--initials {
    display: grid;
    place-items: center;
    background: var(--ds-signal);
    color: var(--ds-navy);
    font-weight: 900;
    font-size: 1.1rem;
}

.ds-company--sm .ds-company__logo {
    width: 2.5rem;
    height: 2.5rem;
    border-radius: 0.6rem;
    font-size: 0.9rem;
}

.ds-company--lg .ds-company__logo {
    width: 3.75rem;
    height: 3.75rem;
}

.ds-company__text {
    display: flex;
    flex-direction: column;
    gap: 0.2rem;
}

.ds-company__name {
    font-size: 1.2rem;
    font-weight: 800;
    letter-spacing: -0.01em;
    line-height: 1.15;
}

.ds-company--lg .ds-company__name {
    font-size: 1.75rem;
}

.ds-company--sm .ds-company__name {
    font-size: 1.05rem;
}

.ds-company__sub {
    font-size: 0.8rem;
    font-weight: 600;
    color: var(--ds-steel);
}

.ds-company--dark {
    color: #fff;
}

.ds-company--dark .ds-company__sub {
    color: #8fa3b3;
}

.ds-company__sub--accent,
.ds-company--dark .ds-company__sub--accent {
    color: var(--ds-signal);
}

/* Shared form styling */
.ds-auth__form {
    width: 100%;
    max-width: 26.5rem;
    display: flex;
    flex-direction: column;
    gap: 0.5rem;
}

.ds-auth__chip {
    align-self: flex-start;
    font-size: 0.8rem;
    font-weight: 700;
    padding: 0.35rem 0.75rem;
    border-radius: 999px;
    background: var(--ds-navy);
    color: var(--ds-signal);
}

.ds-auth__title {
    margin: 0.5rem 0 0;
    font-size: 2.1rem;
    font-weight: 800;
    letter-spacing: -0.02em;
    line-height: 1.1;
}

.ds-auth__title--xl {
    font-size: clamp(2.2rem, 4vw, 2.75rem);
    letter-spacing: -0.03em;
}

.ds-auth__lead {
    margin: 0 0 1.25rem;
    font-size: 1rem;
    color: var(--ds-steel);
}

.ds-auth__help {
    margin: 1.25rem 0 0;
    font-size: 0.82rem;
    line-height: 1.5;
    color: var(--ds-steel);
    max-width: 26.5rem;
}

.ds-auth .fi-fo-field-label-content {
    font-weight: 600;
    color: var(--ds-navy);
}

.ds-auth .fi-input-wrp {
    min-height: var(--ds-input-h);
    border-radius: 0.65rem;
    align-items: center;
}

.ds-auth .fi-input {
    font-size: 1rem;
}

.ds-auth form .fi-btn {
    min-height: 3.4rem;
    border-radius: 0.65rem;
    font-size: 1.05rem;
    font-weight: 800;
}

.ds-auth--company form .fi-btn,
.ds-auth--warehouse form .fi-btn,
.ds-auth--delivery form .fi-btn {
    background: var(--ds-navy);
    color: #fff;
}

.ds-auth--company form .fi-btn:hover,
.ds-auth--warehouse form .fi-btn:hover,
.ds-auth--delivery form .fi-btn:hover {
    background: var(--ds-navy-3);
}

.ds-auth--company form .fi-btn,
.ds-auth--delivery form .fi-btn {
    border-radius: 999px;
}

/* ---------- Admin: navy story + form */
.ds-auth--admin {
    display: grid;
    background: var(--ds-deck);
}

@media (min-width: 1024px) {
    .ds-auth--admin {
        grid-template-columns: minmax(28rem, 44%) 1fr;
    }
}

.ds-auth-admin__story {
    position: relative;
    overflow: hidden;
    background: var(--ds-navy);
    color: #fff;
    padding: 2.5rem 1.75rem;
    display: flex;
    flex-direction: column;
    gap: 2rem;
}

@media (min-width: 1024px) {
    .ds-auth-admin__story {
        padding: 3.5rem 4rem;
        justify-content: space-between;
    }
}

.ds-auth-admin__pitch {
    position: relative;
    z-index: 1;
    display: flex;
    flex-direction: column;
    gap: 1.5rem;
}

.ds-auth-admin__pitch h1 {
    margin: 0;
    font-size: clamp(2.1rem, 4.2vw, 3.5rem);
    line-height: 1.03;
    font-weight: 800;
    letter-spacing: -0.03em;
    max-width: 14ch;
}

.ds-auth-admin__pitch p {
    margin: 0;
    font-size: 1.05rem;
    line-height: 1.55;
    color: #b7c4cf;
    max-width: 34ch;
}

.ds-auth-admin__foot {
    position: relative;
    z-index: 1;
    padding-top: 1.25rem;
    border-top: 1px solid rgb(255 255 255 / 0.12);
    font-size: 0.9rem;
    color: #8fa3b3;
}

.ds-auth-admin__ribs {
    position: absolute;
    right: -9rem;
    top: 7rem;
    width: 26rem;
    height: 35rem;
    border-radius: 1.75rem;
    background: repeating-linear-gradient(90deg, #12304a 0 34px, var(--ds-navy) 34px 46px);
    opacity: 0.7;
}

@media (max-width: 1023px) {
    .ds-auth-admin__foot,
    .ds-auth-admin__pitch p {
        display: none;
    }

    .ds-auth-admin__ribs {
        display: none;
    }
}

@media (max-width: 1023px) {
    /* On small screens the card already shows the company. */
    .ds-auth-warehouse__brand {
        display: none;
    }
}

.ds-auth__form-side {
    display: flex;
    align-items: center;
    justify-content: center;
    padding: 2.5rem 1.75rem 3rem;
}

/* ---------- Partner hub: form + yellow steps */
.ds-auth--company {
    display: grid;
    background: var(--ds-signal);
}

@media (min-width: 1024px) {
    .ds-auth--company {
        grid-template-columns: minmax(30rem, 42%) 1fr;
    }
}

.ds-auth__form-side--white {
    background: #fff;
    flex-direction: column;
    align-items: stretch;
    justify-content: space-between;
    gap: 2.5rem;
}

@media (min-width: 1024px) {
    .ds-auth__form-side--white {
        padding: 4rem 5.5rem;
    }
}

.ds-auth-company__story {
    padding: 3rem 1.75rem;
    display: flex;
    flex-direction: column;
    justify-content: center;
    gap: 2.5rem;
}

@media (min-width: 1024px) {
    .ds-auth-company__story {
        padding: 4.5rem 5rem;
    }
}

.ds-auth-company__story h1 {
    margin: 0;
    font-size: clamp(2.25rem, 4.5vw, 4rem);
    line-height: 0.98;
    font-weight: 900;
    letter-spacing: -0.035em;
    max-width: 14ch;
}

.ds-auth-company__steps {
    margin: 0;
    padding: 0;
    list-style: none;
    display: flex;
    flex-direction: column;
    max-width: 35rem;
}

.ds-auth-company__steps li {
    position: relative;
    display: grid;
    grid-template-columns: 2.75rem 1fr;
    gap: 1.25rem;
    padding-bottom: 1.6rem;
}

.ds-auth-company__steps li:not(:last-child)::before {
    content: '';
    position: absolute;
    left: calc(1.375rem - 1.5px);
    top: 2.9rem;
    bottom: 0.3rem;
    width: 3px;
    background: rgb(14 36 51 / 0.35);
}

.ds-auth-company__num {
    width: 2.75rem;
    height: 2.75rem;
    border-radius: 999px;
    display: grid;
    place-items: center;
    background: var(--ds-navy);
    color: var(--ds-signal);
    font-weight: 800;
    font-size: 1.1rem;
}

.ds-auth-company__steps strong {
    display: block;
    padding-top: 0.45rem;
    font-size: 1.25rem;
    font-weight: 800;
}

.ds-auth-company__steps span:not(.ds-auth-company__num) {
    display: block;
    margin-top: 0.25rem;
    font-size: 0.95rem;
    color: #3b3000;
}

/* ---------- Warehouse: container side + card */
.ds-auth--warehouse {
    position: relative;
    overflow: hidden;
    display: flex;
    flex-direction: column;
    align-items: center;
    justify-content: center;
    gap: 2rem;
    padding: 2.5rem 1.25rem;
    background: repeating-linear-gradient(90deg, var(--ds-navy) 0 52px, #12304a 52px 60px, #0b1f2d 60px 64px);
}

.ds-auth-warehouse__stripe {
    position: absolute;
    inset-block: 0;
    left: 0;
    width: 1.125rem;
    background: var(--ds-signal);
}

@media (min-width: 1024px) {
    .ds-auth-warehouse__brand {
        position: absolute;
        left: 4.5rem;
        top: 4rem;
    }
}

.ds-auth-warehouse__card {
    position: relative;
    width: 100%;
    max-width: 30rem;
    background: #fff;
    border-radius: 1.4rem;
    padding: 2.75rem 2rem 2.25rem;
    box-shadow: 0 40px 80px -30px rgb(0 0 0 / 0.6);
    display: flex;
    flex-direction: column;
    gap: 0.75rem;
}

@media (min-width: 640px) {
    .ds-auth-warehouse__card {
        padding: 2.75rem 3rem 2.5rem;
    }
}

.ds-auth-warehouse__tab {
    position: absolute;
    left: 3rem;
    right: 3rem;
    top: 0;
    height: 6px;
    border-radius: 0 0 6px 6px;
    background: var(--ds-signal);
}

.ds-auth-warehouse__card .ds-auth__title {
    margin-bottom: 0.75rem;
    font-size: 1.6rem;
}

/* ---------- Delivery: phone first */
.ds-auth--delivery {
    display: flex;
    flex-direction: column;
    background: #fff;
    max-width: 34rem;
    margin-inline: auto;
}

@media (min-width: 640px) {
    .ds-auth-main:has(.ds-auth--delivery) {
        background: var(--ds-navy);
        padding: 3rem 1rem;
    }

    .ds-auth--delivery {
        min-height: auto;
        border-radius: 1.5rem;
        overflow: hidden;
        box-shadow: 0 40px 80px -30px rgb(0 0 0 / 0.6);
    }
}

.ds-auth-delivery__top {
    background: var(--ds-signal);
    padding: 2.25rem 1.75rem 2rem;
    display: flex;
    flex-direction: column;
    gap: 1.4rem;
}

.ds-auth-delivery__top .ds-company__sub {
    color: var(--ds-navy);
    font-weight: 700;
}

.ds-auth-delivery__top h1 {
    margin: 0;
    font-size: 2.25rem;
    line-height: 1;
    font-weight: 900;
    letter-spacing: -0.035em;
    max-width: 12ch;
}

.ds-auth-delivery__form {
    flex: 1;
    padding: 1.75rem 1.75rem 2.5rem;
    display: flex;
    flex-direction: column;
    gap: 0.5rem;
}

.ds-auth-delivery__form .ds-auth__title {
    margin-top: 0;
    font-size: 1.75rem;
}

.ds-auth--delivery {
    --ds-input-h: 3.5rem;
}

.dark .ds-auth--admin .ds-auth__form-side,
.dark .ds-auth__form-side--white,
.dark .ds-auth-warehouse__card,
.dark .ds-auth--delivery {
    color-scheme: light;
}

/* On yellow backgrounds the initials badge flips to navy. */
.ds-auth-delivery__top .ds-company__logo--initials {
    background: var(--ds-navy);
    color: var(--ds-signal);
}

/* Sign-in pages are always light: readable text even if dark mode slips through. */
.ds-auth {
    color-scheme: light;
}

.ds-auth .fi-input-wrp {
    background-color: #fff;
}

.ds-auth .fi-input,
.ds-auth .fi-input-wrp input {
    color: var(--ds-navy);
    -webkit-text-fill-color: var(--ds-navy);
    caret-color: var(--ds-navy);
}

.ds-auth .fi-input::placeholder {
    color: #8b98a3;
    -webkit-text-fill-color: #8b98a3;
}

/* Safari / Chrome autofill keeps a readable white box. */
.ds-auth input:-webkit-autofill {
    -webkit-box-shadow: 0 0 0 1000px #fff inset;
    -webkit-text-fill-color: var(--ds-navy);
}

/* Uploaded company logo in the panel header. */
.ds-brand__mark--image {
    object-fit: contain;
    border-radius: 0.5rem;
    background: #fff;
}

.ds-brand__name {
    max-width: 11rem;
    overflow: hidden;
    text-overflow: ellipsis;
    white-space: nowrap;
}

/* Delivery attempts history (dispatcher view). */
.ds-attempts {
    display: flex;
    flex-direction: column;
    gap: 0.75rem;
}

.ds-attempts__item {
    padding: 0.875rem 1rem;
    border-radius: var(--ds-radius);
    background: rgb(14 36 51 / 0.04);
}

.dark .ds-attempts__item {
    background: rgb(255 255 255 / 0.05);
}

.ds-attempts__head {
    display: flex;
    flex-wrap: wrap;
    align-items: center;
    justify-content: space-between;
    gap: 0.5rem;
}

.ds-attempts__when,
.ds-attempts__who {
    font-size: 0.85rem;
    color: var(--ds-steel);
}

.ds-attempts__who {
    margin-top: 0.4rem;
}

.ds-attempts__note {
    margin-top: 0.4rem;
    font-size: 0.95rem;
}

.ds-attempts__photos {
    display: flex;
    flex-wrap: wrap;
    gap: 0.5rem;
    margin-top: 0.6rem;
}

.ds-attempts__photos img {
    width: 6rem;
    height: 6rem;
    object-fit: cover;
    border-radius: 0.5rem;
}

/* =================================================================
 * Driver dashboard (Delivery panel) — phone first.
 * ================================================================= */
.ds-driver {
    display: flex;
    flex-direction: column;
    gap: 1.25rem;
    max-width: 40rem;
    color: var(--ds-navy);
}

.dark .ds-driver {
    color: #fff;
}

.ds-driver h2 {
    margin: 0;
    font-size: 1.15rem;
    font-weight: 800;
    display: flex;
    align-items: center;
    gap: 0.5rem;
}

.ds-driver__muted {
    display: block;
    font-size: 0.78rem;
    color: #8fa3b3;
}

.ds-driver__soft {
    display: block;
    font-size: 0.85rem;
    color: var(--ds-steel);
}

/* Trip card */
.ds-driver__trip {
    background: var(--ds-navy);
    color: #fff;
    border-radius: 1.1rem;
    padding: 1.25rem;
    display: flex;
    flex-direction: column;
    gap: 1rem;
}

.ds-driver__trip .ds-driver__soft {
    color: #b7c4cf;
}

.ds-driver__trip-head {
    display: flex;
    justify-content: space-between;
    align-items: flex-start;
    gap: 0.75rem;
}

.ds-driver__trip-no {
    display: block;
    font-size: 1.9rem;
    font-weight: 900;
    letter-spacing: 0.01em;
    line-height: 1.1;
}

.ds-driver__pill {
    padding: 0.35rem 0.8rem;
    border-radius: 999px;
    background: var(--ds-signal);
    color: var(--ds-navy);
    font-size: 0.8rem;
    font-weight: 800;
    white-space: nowrap;
}

.ds-driver__trip-grid {
    display: grid;
    grid-template-columns: repeat(2, minmax(0, 1fr));
    gap: 0.75rem;
    font-size: 0.9rem;
}

.ds-driver__trip-grid strong {
    display: block;
    font-weight: 700;
}

.ds-driver__progress-head {
    display: flex;
    justify-content: space-between;
    align-items: baseline;
    margin-bottom: 0.5rem;
    color: #b7c4cf;
}

.ds-driver__progress-head strong {
    font-size: 1.75rem;
    font-weight: 900;
    color: #fff;
}

.ds-driver__left {
    font-weight: 700;
    color: var(--ds-signal);
}

.ds-driver__bar {
    height: 0.75rem;
    border-radius: 999px;
    background: rgb(255 255 255 / 0.12);
    overflow: hidden;
}

.ds-driver__bar > span {
    display: block;
    height: 100%;
    border-radius: inherit;
    background: var(--ds-signal);
}

.ds-driver__warn {
    margin-top: 0.6rem;
    font-size: 0.85rem;
    color: #ffd7d7;
}

/* All delivered */
.ds-driver__trip--done {
    background: var(--ds-ok);
}

.ds-driver__trip--done .ds-driver__bar {
    background: rgb(255 255 255 / 0.25);
}

.ds-driver__trip--done .ds-driver__bar > span {
    background: #fff;
}

.ds-driver__done-title {
    font-size: 1.8rem;
    font-weight: 900;
    line-height: 1.05;
}

.ds-driver__done-sub {
    color: #d4f0e4;
}

.ds-driver__card {
    background: #fff;
    border-radius: 1rem;
    padding: 1.1rem;
    box-shadow: 0 0 0 1px rgb(14 36 51 / 0.06);
    display: flex;
    flex-direction: column;
    gap: 0.6rem;
}

.dark .ds-driver__card {
    background: rgb(255 255 255 / 0.05);
}

/* Big buttons */
.ds-driver__actions {
    display: grid;
    grid-template-columns: repeat(2, minmax(0, 1fr));
    gap: 0.75rem;
}

.ds-driver__action {
    min-height: 4rem;
    border-radius: 0.9rem;
    display: flex;
    align-items: center;
    justify-content: center;
    gap: 0.6rem;
    font-weight: 800;
    font-size: 1rem;
    background: #fff;
    color: var(--ds-navy);
    box-shadow: inset 0 0 0 1.5px #d5dde3;
}

.ds-driver__action--primary {
    background: var(--ds-signal);
    box-shadow: none;
}

.ds-driver__action:focus-visible {
    outline: 3px solid var(--ds-navy);
    outline-offset: 2px;
}

/* Sections */
.ds-driver__section {
    display: flex;
    flex-direction: column;
    gap: 0.6rem;
}

.ds-driver__section-head {
    display: flex;
    justify-content: space-between;
    align-items: baseline;
    gap: 1rem;
}

.ds-driver__count {
    font-size: 0.8rem;
    padding: 0.1rem 0.55rem;
    border-radius: 999px;
    background: var(--ds-signal);
    color: var(--ds-navy);
}

/* Stop card */
.ds-stop {
    display: flex;
    align-items: center;
    gap: 0.75rem;
    padding: 0.85rem 0.9rem;
    border-radius: 0.9rem;
    background: #fff;
    box-shadow: 0 0 0 1px rgb(14 36 51 / 0.06);
}

.dark .ds-stop {
    background: rgb(255 255 255 / 0.05);
}

.ds-stop--priority {
    background: #fff8db;
    box-shadow: inset 0 0 0 1.5px var(--ds-signal);
}

.ds-stop--problem {
    box-shadow: inset 0 0 0 1.5px #f2c4c4;
}

.ds-stop--soft {
    background: var(--ds-deck);
    box-shadow: none;
}

.dark .ds-stop--priority,
.dark .ds-stop--soft {
    background: rgb(255 255 255 / 0.06);
}

.ds-stop__text {
    flex: 1;
    min-width: 0;
    display: flex;
    flex-direction: column;
    gap: 0.15rem;
}

.ds-stop__label {
    font-size: 0.8rem;
    font-weight: 700;
    color: #b02e2e;
}

.ds-stop__invoice {
    font-weight: 900;
    font-size: 1.02rem;
    word-break: break-word;
}

.ds-stop__name {
    font-weight: 700;
}

.ds-stop__address,
.ds-stop__remark {
    font-size: 0.88rem;
    color: #4a5865;
}

.dark .ds-stop__address,
.dark .ds-stop__remark {
    color: #b7c4cf;
}

.ds-stop__count {
    font-size: 0.82rem;
    font-weight: 700;
    color: #2f6f9f;
}

.ds-stop__call {
    width: 3rem;
    height: 3rem;
    flex: none;
    border-radius: 999px;
    display: grid;
    place-items: center;
    background: var(--ds-navy);
    color: #fff;
}

/* Areas */
.ds-driver__areas {
    background: #fff;
    border-radius: 1rem;
    overflow: hidden;
    box-shadow: 0 0 0 1px rgb(14 36 51 / 0.06);
}

.dark .ds-driver__areas {
    background: rgb(255 255 255 / 0.04);
}

.ds-driver__area + .ds-driver__area {
    border-top: 1px solid #e8edf1;
}

.ds-driver__area-btn {
    width: 100%;
    min-height: 4rem;
    padding: 0.75rem 1rem;
    display: flex;
    align-items: center;
    gap: 0.75rem;
    text-align: left;
}

.ds-driver__area-name {
    flex: 1;
    display: flex;
    flex-direction: column;
    gap: 0.1rem;
}

.ds-driver__area-name span,
.ds-driver__area-count span {
    font-size: 0.85rem;
    color: var(--ds-steel);
}

.ds-driver__area-count {
    display: flex;
    flex-direction: column;
    align-items: flex-end;
}

.ds-driver__area-count strong {
    font-size: 1.15rem;
    font-weight: 900;
}

.ds-driver__chev {
    color: var(--ds-steel);
    transition: transform 0.2s;
}

.ds-driver__chev.is-open {
    transform: rotate(180deg);
}

.ds-driver__stops {
    padding: 0 1rem 0.9rem;
    display: flex;
    flex-direction: column;
    gap: 0.5rem;
}

/* Delivered today */
.ds-driver__list {
    background: #fff;
    border-radius: 1rem;
    padding: 0.25rem 1rem;
    box-shadow: 0 0 0 1px rgb(14 36 51 / 0.06);
}

.dark .ds-driver__list {
    background: rgb(255 255 255 / 0.04);
}

.ds-driver__done-row {
    display: flex;
    align-items: center;
    gap: 0.75rem;
    padding: 0.75rem 0;
}

.ds-driver__done-row + .ds-driver__done-row {
    border-top: 1px solid #e8edf1;
}

.ds-driver__done-row img,
.ds-driver__nophoto {
    width: 3.25rem;
    height: 3.25rem;
    border-radius: 0.6rem;
    object-fit: cover;
    flex: none;
}

.ds-driver__nophoto {
    display: grid;
    place-items: center;
    background: #e4e9ed;
    color: var(--ds-steel);
}

.ds-driver__done-text {
    flex: 1;
    min-width: 0;
    display: flex;
    flex-direction: column;
}

.ds-driver__done-text span,
.ds-driver__done-when span:last-child {
    font-size: 0.85rem;
    color: var(--ds-steel);
}

.ds-driver__done-when {
    display: flex;
    flex-direction: column;
    align-items: flex-end;
}

.ds-driver__ok {
    font-size: 0.82rem;
    font-weight: 700;
    color: var(--ds-ok);
}

/* Not on a trip */
.ds-driver__empty {
    border: 2px dashed #c9d3da;
    border-radius: 1.1rem;
    padding: 2.25rem 1.5rem;
    display: flex;
    flex-direction: column;
    align-items: center;
    text-align: center;
    gap: 0.85rem;
}

.ds-driver__empty h2 {
    font-size: 1.35rem;
}

.ds-driver__empty p {
    max-width: 30ch;
    color: #4a5865;
}

.dark .ds-driver__empty p {
    color: #b7c4cf;
}

.ds-driver__empty-icon {
    width: 4.5rem;
    height: 4.5rem;
    border-radius: 1.25rem;
    display: grid;
    place-items: center;
    background: var(--ds-navy);
    color: var(--ds-signal);
}

@media (prefers-reduced-motion: reduce) {
    .ds-driver__chev {
        transition: none;
    }
}

/* Undo on "Delivered today" */
.ds-driver__done-when {
    gap: 0.3rem;
}

.ds-driver__undo {
    display: flex;
    align-items: center;
    gap: 0.4rem;
}

.ds-driver__undo > span {
    font-size: 0.75rem;
    color: var(--ds-steel);
}

.ds-driver__locked {
    display: inline-flex;
    align-items: center;
    gap: 0.25rem;
    font-size: 0.78rem;
    color: var(--ds-steel);
}

.ds-attempts__item--undo {
    border-left: 3px solid var(--ds-warn, #e08a00);
}

/* ------------------------------------------------------------------ trip board (Delivery Log widgets) */

.ds-board {
    display: flex;
    flex-direction: column;
    gap: 1rem;
}

.ds-board__cards {
    display: grid;
    grid-template-columns: repeat(4, minmax(0, 1fr));
    gap: 0.875rem;
}

@media (max-width: 1024px) {
    .ds-board__cards { grid-template-columns: repeat(2, minmax(0, 1fr)); }
}

.ds-board__card {
    display: flex;
    flex-direction: column;
    gap: 0.6rem;
    padding: 1rem 1.1rem;
    border-radius: var(--ds-radius-lg);
    background: #fff;
    box-shadow: 0 0 0 1px rgb(14 36 51 / 0.06);
    color: var(--ds-navy);
    text-decoration: none;
    transition: box-shadow 0.15s;
}

.ds-board__card:hover { box-shadow: 0 0 0 1px rgb(14 36 51 / 0.2); }
.ds-board__card:focus-visible { outline: 3px solid var(--ds-signal); outline-offset: 2px; }
.ds-board__card.is-active { box-shadow: inset 0 0 0 2px var(--ds-navy); }

.ds-board__card-head {
    display: flex;
    justify-content: space-between;
    align-items: center;
    font-size: 0.875rem;
    font-weight: 600;
    color: #4a5865;
}

.ds-board__card-value {
    font-size: 2.1rem;
    font-weight: 800;
    line-height: 1;
}

.ds-board__card-sub,
.ds-board__muted {
    font-size: 0.8rem;
    color: var(--ds-steel);
}

.ds-board__dot { width: 0.6rem; height: 0.6rem; border-radius: 999px; }
.ds-board__dot--navy { background: var(--ds-navy); }
.ds-board__dot--yellow { background: var(--ds-signal); }
.ds-board__dot--ok { background: var(--ds-ok); }
.ds-board__dot--bad { background: var(--ds-bad); }

.ds-board__bar {
    display: block;
    width: 100%;
    height: 0.4rem;
    border-radius: 999px;
    background: #e8edf1;
    overflow: hidden;
}

.ds-board__bar-fill { display: block; height: 100%; border-radius: 999px; background: var(--ds-navy); }
.ds-board__bar-fill--yellow { background: var(--ds-signal); }
.ds-board__bar-fill--ok { background: var(--ds-ok); }
.ds-board__bar-fill--warn { background: var(--ds-warn); }

.ds-board__panel {
    padding: 1.1rem 1.25rem;
    border-radius: var(--ds-radius-lg);
    background: #fff;
    box-shadow: 0 0 0 1px rgb(14 36 51 / 0.06);
    display: flex;
    flex-direction: column;
    gap: 0.75rem;
}

.ds-board__panel-head {
    display: flex;
    justify-content: space-between;
    align-items: baseline;
}

.ds-board__panel-head h2 { font-size: 1.05rem; font-weight: 800; color: var(--ds-navy); }
.ds-board__panel-head span { font-size: 0.8rem; color: var(--ds-steel); }

.ds-board__attention li {
    display: grid;
    grid-template-columns: 9.5rem minmax(0, 1fr) auto auto;
    gap: 1rem;
    align-items: center;
    padding: 0.7rem 0;
}

.ds-board__attention li + li { border-top: 1px solid #eef1f4; }

.ds-board__attention-text { font-size: 0.9rem; color: var(--ds-navy); }
.ds-board__detail { display: block; font-size: 0.8rem; color: #4a5865; }
.ds-board__truck { white-space: nowrap; }

@media (max-width: 768px) {
    .ds-board__attention li { grid-template-columns: 1fr auto; }
    .ds-board__attention-text { grid-column: 1 / -1; }
    .ds-board__truck { display: none; }
}

.ds-board__tag {
    padding: 0.2rem 0.6rem;
    border-radius: 999px;
    font-size: 0.75rem;
    font-weight: 700;
    text-align: center;
    background: #eef1f4;
    color: #4a5865;
}

.ds-board__tag--bad { background: #fdecea; color: var(--ds-bad); }
.ds-board__tag--warn { background: #fff1dc; color: #9a5b00; }

.ds-board__trends {
    display: grid;
    grid-template-columns: minmax(0, 1.6fr) minmax(0, 1fr);
    gap: 0.875rem;
}

@media (max-width: 1024px) {
    .ds-board__trends { grid-template-columns: 1fr; }
}

.ds-board__chart {
    display: flex;
    align-items: flex-end;
    gap: 0.4rem;
    height: 11rem;
}

.ds-board__col {
    flex: 1;
    display: flex;
    flex-direction: column;
    align-items: center;
    justify-content: flex-end;
    gap: 0.25rem;
    height: 100%;
}

.ds-board__col-n,
.ds-board__col-day { font-size: 0.7rem; color: var(--ds-steel); }

.ds-board__col-bar {
    width: 100%;
    max-width: 1.75rem;
    border-radius: 4px 4px 0 0;
    background: var(--ds-navy);
}

.ds-board__col-bar.is-today { background: var(--ds-signal); }
.ds-board__col-bar.is-zero { background: #d5dde3; }

.ds-board__reason { display: flex; flex-direction: column; gap: 0.25rem; }
.ds-board__reason .ds-board__bar { height: 0.5rem; background: #eef1f4; }
.ds-board__reason-row { display: flex; justify-content: space-between; font-size: 0.875rem; color: var(--ds-navy); }

.dark .ds-board__card,
.dark .ds-board__panel { background: #10283a; box-shadow: 0 0 0 1px rgb(255 255 255 / 0.08); color: #e6edf3; }
.dark .ds-board__card.is-active { box-shadow: inset 0 0 0 2px var(--ds-signal); }
.dark .ds-board__card-head,
.dark .ds-board__detail { color: #b7c4cf; }
.dark .ds-board__panel-head h2,
.dark .ds-board__attention-text,
.dark .ds-board__reason-row { color: #e6edf3; }
.dark .ds-board__attention li + li { border-color: rgb(255 255 255 / 0.08); }
.dark .ds-board__col-bar { background: #7fa3bf; }
.dark .ds-board__col-bar.is-today { background: var(--ds-signal); }

/* ------------------------------------------------------------------ install as an app (PWA) */

.ds-pwa-install { display: none; }
html[data-pwa-installable] .ds-pwa-install { display: block; }

.ds-pwa-sheet:not([hidden]) {
    position: fixed;
    inset: 0;
    z-index: 60;
    display: flex;
    align-items: flex-end;
    justify-content: center;
}

.ds-pwa-sheet__backdrop { position: absolute; inset: 0; background: rgb(14 36 51 / 0.45); }

.ds-pwa-sheet__panel {
    position: relative;
    width: 100%;
    max-width: 30rem;
    padding: 1.4rem 1.4rem calc(1.9rem + env(safe-area-inset-bottom));
    border-radius: 1.4rem 1.4rem 0 0;
    background: #fff;
    color: var(--ds-navy);
    display: flex;
    flex-direction: column;
    gap: 1rem;
}

.ds-pwa-sheet__grip { align-self: center; width: 2.5rem; height: 0.3rem; border-radius: 999px; background: #d5dde3; }
.ds-pwa-sheet__head { display: flex; gap: 0.9rem; align-items: center; }
.ds-pwa-sheet__head img { width: 3.5rem; height: 3.5rem; border-radius: 0.9rem; flex: none; }
.ds-pwa-sheet__head > span { display: flex; flex-direction: column; gap: 0.15rem; }
.ds-pwa-sheet__head strong { font-size: 1.1rem; }
.ds-pwa-sheet__head span span { font-size: 0.875rem; color: #4a5865; }

.ds-pwa-sheet__steps { display: flex; flex-direction: column; gap: 0.6rem; }

.ds-pwa-sheet__steps li {
    display: flex;
    gap: 0.75rem;
    align-items: center;
    padding: 0.75rem 0.9rem;
    border-radius: 0.75rem;
    background: var(--ds-deck);
    font-size: 0.95rem;
}

.ds-pwa-sheet__steps li > span:first-child {
    width: 1.75rem;
    height: 1.75rem;
    flex: none;
    border-radius: 999px;
    background: var(--ds-navy);
    color: var(--ds-signal);
    font-weight: 800;
    display: flex;
    align-items: center;
    justify-content: center;
}

.ds-pwa-share { display: inline-block; padding: 0 0.35rem; border: 1.5px solid #0a84ff; border-radius: 0.35rem; color: #0a84ff; font-size: 0.8rem; }

.ds-pwa-sheet__close,
.ds-pwa-offline button {
    height: 3.1rem;
    border-radius: 0.75rem;
    font: inherit;
    font-weight: 700;
    font-size: 1rem;
    cursor: pointer;
}

.ds-pwa-sheet__close { border: 1.5px solid #d5dde3; background: #fff; color: var(--ds-navy); }

.ds-pwa-offline:not([hidden]) {
    position: fixed;
    inset: 0;
    z-index: 70;
    display: flex;
    align-items: center;
    justify-content: center;
    padding: 1.75rem;
    background: var(--ds-deck);
    color: var(--ds-navy);
}

.ds-pwa-offline__body { width: 100%; max-width: 28rem; display: flex; flex-direction: column; gap: 1.1rem; }

.ds-pwa-offline__icon {
    width: 4.5rem;
    height: 4.5rem;
    border-radius: 1.4rem;
    background: #fff1dc;
    color: var(--ds-warn);
    display: flex;
    align-items: center;
    justify-content: center;
}

.ds-pwa-offline h2 { font-size: 1.75rem; font-weight: 800; line-height: 1.15; }
.ds-pwa-offline p { font-size: 1rem; line-height: 1.5; color: #4a5865; }

.ds-pwa-offline ul {
    padding: 0.9rem 1rem;
    border-radius: 0.9rem;
    background: #fff;
    box-shadow: 0 0 0 1px rgb(14 36 51 / 0.06);
    display: flex;
    flex-direction: column;
    gap: 0.6rem;
    font-size: 0.95rem;
}

.ds-pwa-offline li { display: flex; gap: 0.6rem; }
.ds-pwa-offline .is-ok { color: var(--ds-ok); font-weight: 800; }
.ds-pwa-offline .is-warn { color: var(--ds-warn); font-weight: 800; }
.ds-pwa-offline button { border: 0; background: var(--ds-signal); color: var(--ds-navy); font-weight: 800; height: 3.5rem; }
.ds-pwa-offline button[disabled] { background: #d5dde3; color: #4a5865; }

.ds-pwa-sheet button:focus-visible,
.ds-pwa-offline button:focus-visible { outline: 3px solid var(--ds-navy); outline-offset: 3px; }

/* App icon & favicon page */
.ds-icons-preview {
    display: flex;
    flex-wrap: wrap;
    align-items: center;
    gap: 1.25rem 2rem;
    padding: 1rem 1.25rem;
    border-radius: var(--ds-radius-lg);
    background: #fff;
    box-shadow: 0 0 0 1px rgb(14 36 51 / 0.06);
}

.ds-icons-preview__tab {
    display: flex;
    align-items: center;
    gap: 0.5rem;
    min-width: 12rem;
    padding: 0.5rem 0.9rem;
    border-radius: 0.6rem 0.6rem 0 0;
    background: var(--ds-deck);
    font-size: 0.85rem;
    color: var(--ds-navy);
}

.ds-icons-preview__phone {
    display: flex;
    flex-direction: column;
    align-items: center;
    gap: 0.4rem;
    padding: 0.9rem 1.2rem;
    border-radius: 1rem;
    background: linear-gradient(160deg, #2b4d66, #0e2433);
    color: #fff;
    font-size: 0.75rem;
}

.ds-icons-preview__phone img { border-radius: 0.9rem; }

.ds-icons-preview p {
    flex: 1 1 18rem;
    font-size: 0.85rem;
    line-height: 1.5;
    color: var(--ds-steel);
}

.dark .ds-icons-preview { background: #10283a; box-shadow: 0 0 0 1px rgb(255 255 255 / 0.08); }
.dark .ds-icons-preview__tab { background: #0e2433; color: #e6edf3; }
.dark .ds-icons-preview p { color: #b7c4cf; }

/* Scan progress: left, last scan, problems */
.ds-progress__meta {
    display: flex;
    flex-wrap: wrap;
    gap: 0.35rem 1rem;
    margin-top: 0.6rem;
    font-size: 0.85rem;
    color: var(--ds-steel);
}

.ds-progress__left { font-weight: 700; color: var(--ds-navy); }
.dark .ds-progress__left { color: var(--ds-signal); }
.ds-progress__problems { color: var(--ds-bad); font-weight: 600; }

/* Module boards (Containers, Vehicles, Invoice Issue) — extend the trip board styles */
.ds-board__card--static:hover { box-shadow: 0 0 0 1px rgb(14 36 51 / 0.06); }
.ds-board__card-value.is-alert { color: var(--ds-bad); }
.ds-board__dot--steel { background: var(--ds-steel); }
.ds-board__dot--warn { background: var(--ds-warn); }
.ds-board__bar-fill--teal { background: #3fa7b9; }
.ds-board__bar-fill--bad { background: var(--ds-bad); }
.ds-board__trends--even { grid-template-columns: repeat(2, minmax(0, 1fr)); }

@media (max-width: 1024px) {
    .ds-board__trends--even { grid-template-columns: 1fr; }
}

.ds-board__photos {
    display: grid;
    grid-template-columns: repeat(5, minmax(0, 1fr));
    gap: 0.75rem;
}

@media (max-width: 1024px) {
    .ds-board__photos { grid-template-columns: repeat(2, minmax(0, 1fr)); }
}

.ds-board__photos figure { position: relative; display: flex; flex-direction: column; gap: 0.4rem; margin: 0; }
.ds-board__photos img,
.ds-board__photo-none { width: 100%; height: 7rem; border-radius: 0.6rem; object-fit: cover; background: var(--ds-deck); }
.ds-board__photo-none { display: flex; align-items: center; justify-content: center; font-size: 0.8rem; color: var(--ds-steel); }
.ds-board__photos .ds-board__tag { position: absolute; left: 0.4rem; top: 0.4rem; }
.ds-board__photos figcaption { display: flex; flex-direction: column; font-size: 0.8rem; color: var(--ds-steel); }
.ds-board__photos figcaption strong { font-size: 0.9rem; color: var(--ds-navy); }
.dark .ds-board__photos figcaption strong { color: #e6edf3; }

/* Open issues slider (Invoice Issue widget) */
.ds-slider { display: flex; flex-direction: column; gap: 0.75rem; }
.ds-slider__viewport { overflow: hidden; margin: 0 -0.4rem; }
.ds-slider__track { display: flex; transition: transform 0.5s ease; }
.ds-slider__slide { flex: 0 0 25%; margin: 0; padding: 0 0.4rem; box-sizing: border-box; }

.ds-slider__card {
    height: 100%;
    display: flex;
    flex-direction: column;
    gap: 0.5rem;
    padding: 0.6rem;
    border-radius: 0.8rem;
    background: var(--ds-deck);
}

.ds-slider__photo { position: relative; }
.ds-slider__photo img,
.ds-slider__photo .ds-board__photo-none { width: 100%; height: 8.5rem; border-radius: 0.6rem; object-fit: cover; background: #e3e8ec; display: flex; }
.ds-slider__photo .ds-board__tag { position: absolute; left: 0.4rem; top: 0.4rem; }
.ds-slider__card figcaption { display: flex; flex-direction: column; gap: 0.15rem; font-size: 0.8rem; color: var(--ds-steel); flex: 1; }
.ds-slider__card figcaption strong { font-size: 0.95rem; color: var(--ds-navy); }
.ds-slider__note { color: #4a5865; line-height: 1.35; }

.ds-slider__controls { display: flex; align-items: center; justify-content: center; gap: 0.75rem; }

.ds-slider__arrow {
    width: 2.25rem;
    height: 2.25rem;
    border-radius: 999px;
    border: 1.5px solid #d5dde3;
    background: #fff;
    color: var(--ds-navy);
    display: flex;
    align-items: center;
    justify-content: center;
    cursor: pointer;
}

.ds-slider__dots { display: flex; gap: 0.4rem; }
.ds-slider__dot { width: 0.55rem; height: 0.55rem; border-radius: 999px; border: 0; padding: 0; background: #d5dde3; cursor: pointer; }
.ds-slider__dot.is-active { width: 1.4rem; background: var(--ds-navy); }
.ds-slider__arrow:focus-visible,
.ds-slider__dot:focus-visible { outline: 3px solid var(--ds-signal); outline-offset: 2px; }

.ds-slider__empty { display: flex; align-items: center; gap: 0.5rem; font-size: 0.9rem; color: var(--ds-ok); }

@media (prefers-reduced-motion: reduce) {
    .ds-slider__track { transition: none; }
}

.dark .ds-slider__card { background: #0e2433; }
.dark .ds-slider__card figcaption strong { color: #e6edf3; }
.dark .ds-slider__note { color: #b7c4cf; }
.dark .ds-slider__arrow { background: #10283a; border-color: rgb(255 255 255 / 0.15); color: #e6edf3; }
.dark .ds-slider__dot.is-active { background: var(--ds-signal); }
.ds-slider__counter { min-width: 4.5rem; text-align: center; font-size: 0.85rem; font-weight: 700; color: var(--ds-navy); font-variant-numeric: tabular-nums; }
.dark .ds-slider__counter { color: #e6edf3; }

/* Boxes by hub (Admin dashboard) */
.ds-board__dot--teal { background: #3fa7b9; }
.ds-hubs__head { display: flex; justify-content: space-between; align-items: flex-start; gap: 1rem; flex-wrap: wrap; }
.ds-hubs__head h2 { font-size: 1.05rem; font-weight: 800; color: var(--ds-navy); }
.ds-hubs__legend { display: flex; flex-wrap: wrap; gap: 0.35rem 1rem; margin-top: 0.35rem; font-size: 0.8rem; color: #4a5865; }
.ds-hubs__legend span { display: inline-flex; align-items: center; gap: 0.35rem; }
.ds-hubs__legend i { width: 0.75rem; height: 0.75rem; border-radius: 3px; }
.ds-hubs .is-wait { background: #3fa7b9; }
.ds-hubs .is-load { background: var(--ds-signal); }
.ds-hubs .is-out { background: var(--ds-navy); }
.ds-hubs .is-done { background: var(--ds-ok); }
.ds-hubs__sort { display: flex; gap: 0.35rem; }
.ds-hubs__sort button { height: 2rem; padding: 0 0.75rem; border-radius: 0.5rem; border: 0; background: #eef1f4; color: #4a5865; font-size: 0.8rem; font-weight: 700; cursor: pointer; }
.ds-hubs__sort button.is-active { background: var(--ds-navy); color: #fff; }
.ds-hubs__sort button:focus-visible, .ds-hubs__row:focus-visible { outline: 3px solid var(--ds-signal); outline-offset: 2px; }

.ds-hubs__table { display: flex; flex-direction: column; overflow-x: auto; }
.ds-hubs__row {
    display: grid;
    grid-template-columns: 13rem minmax(8rem, 1fr) 5rem 5rem 5.5rem 5.5rem 6.5rem 5rem;
    align-items: center;
    min-width: 54rem;
    padding: 0.7rem 0.25rem;
    border-top: 1px solid #f0f3f5;
    font-size: 0.9rem;
    color: var(--ds-navy);
    text-decoration: none;
    font-variant-numeric: tabular-nums;
}
.ds-hubs__row > span:nth-child(n + 3) { text-align: right; }
a.ds-hubs__row:hover { background: #f8fafb; }
.ds-hubs__row--head { border-top: 0; font-size: 0.75rem; font-weight: 600; color: var(--ds-steel); }
.ds-hubs__row--total { font-weight: 800; background: #f8fafb; border-top: 1px solid #e8edf1; }
.ds-hubs__name { display: flex; flex-direction: column; }
.ds-hubs__name small { font-size: 0.75rem; color: var(--ds-steel); }
.ds-hubs__bar { display: flex; align-items: center; gap: 0.6rem; padding-right: 1rem; }
.ds-hubs__bar b { min-width: 2.5rem; text-align: right; font-size: 0.85rem; }
.ds-hubs__track { flex: 1; display: flex; height: 0.85rem; border-radius: 4px; overflow: hidden; background: var(--ds-deck); }
.ds-hubs__track span { display: block; height: 100%; }
.ds-hubs .is-good { color: var(--ds-ok); font-weight: 700; background: none; }
.ds-hubs .is-muted { color: #4a5865; }
.ds-hubs .is-bad { color: var(--ds-bad); font-weight: 700; }

.dark .ds-hubs__row { color: #e6edf3; border-color: rgb(255 255 255 / 0.08); }
.dark a.ds-hubs__row:hover, .dark .ds-hubs__row--total { background: #0e2433; }
.dark .ds-hubs__head h2 { color: #e6edf3; }
.dark .ds-hubs .is-out { background: #7fa3bf; }
.dark .ds-hubs__track { background: #0e2433; }
.dark .ds-hubs__sort button { background: #0e2433; color: #b7c4cf; }
.dark .ds-hubs__sort button.is-active { background: var(--ds-signal); color: var(--ds-navy); }
.dark .ds-hubs .is-muted { color: #b7c4cf; }

/* Partner hub: your boxes as steps */
.ds-hubsteps { display: flex; flex-direction: column; gap: 0.75rem; }
.ds-hubsteps h2 { font-size: 1.05rem; font-weight: 800; color: var(--ds-navy); }
.ds-hubsteps__row { display: grid; grid-template-columns: repeat(4, minmax(0, 1fr)); gap: 0.75rem; counter-reset: step; }
@media (max-width: 900px) { .ds-hubsteps__row { grid-template-columns: repeat(2, minmax(0, 1fr)); } }
.ds-hubsteps__step {
    display: flex; flex-direction: column; gap: 0.35rem;
    padding: 1rem 1.1rem; border-radius: var(--ds-radius-lg); background: #fff;
    box-shadow: 0 0 0 1px rgb(14 36 51 / 0.06); border-top: 4px solid var(--ds-navy);
}
.ds-hubsteps__step.is-wait { border-top-color: #3fa7b9; }
.ds-hubsteps__step.is-load { border-top-color: var(--ds-signal); }
.ds-hubsteps__step.is-done { border-top-color: var(--ds-ok); }
.ds-hubsteps__label { font-size: 0.85rem; font-weight: 600; color: #4a5865; }
.ds-hubsteps__value { font-size: 2rem; font-weight: 800; line-height: 1; color: var(--ds-navy); font-variant-numeric: tabular-nums; }
.ds-hubsteps__sub, .ds-hubsteps__note { font-size: 0.8rem; color: var(--ds-steel); }
.ds-hubsteps__alert {
    display: flex; align-items: center; gap: 1rem; padding: 1rem 1.1rem;
    border-radius: var(--ds-radius-lg); background: #fff8db; box-shadow: 0 0 0 1px #f3d77a; color: var(--ds-navy);
}
.ds-hubsteps__alert > span { flex: 1; display: flex; flex-direction: column; gap: 0.15rem; font-size: 0.9rem; }
.ds-hubsteps__alert > span > span { color: #4a5865; }
@media (max-width: 640px) { .ds-hubsteps__alert { flex-wrap: wrap; } }
.dark .ds-hubsteps h2, .dark .ds-hubsteps__value { color: #e6edf3; }
.dark .ds-hubsteps__step { background: #10283a; box-shadow: 0 0 0 1px rgb(255 255 255 / 0.08); }
.dark .ds-hubsteps__label { color: #b7c4cf; }
.dark .ds-hubsteps__alert { background: rgb(120 90 0 / 0.25); box-shadow: 0 0 0 1px rgb(243 215 122 / 0.4); color: #e6edf3; }
.dark .ds-hubsteps__alert > span > span { color: #d8c690; }

/* ------------------------------------------------------------------ partner hub (Company) panel */
.ds-co { display: flex; flex-direction: column; gap: 1rem; }
.ds-co__h2 { font-size: 1.05rem; font-weight: 800; color: var(--ds-navy); margin-bottom: 1rem; }
.ds-co__link { font-size: 0.85rem; font-weight: 700; color: #2f6f9f; white-space: nowrap; }
.ds-co__num { font-variant-numeric: tabular-nums; }

.ds-co__tabs { display: flex; gap: 0.35rem; }
.ds-co__tabs button { height: 2.1rem; padding: 0 0.85rem; border-radius: 0.5rem; border: 0; background: #eef1f4; color: #4a5865; font-size: 0.85rem; font-weight: 700; cursor: pointer; }
.ds-co__tabs button.is-active { background: var(--ds-navy); color: #fff; }

.ds-co__empty { display: flex; flex-direction: column; align-items: center; gap: 0.35rem; padding: 2.5rem 1rem; border-radius: var(--ds-radius-lg); background: #fff; color: var(--ds-steel); text-align: center; box-shadow: 0 0 0 1px rgb(14 36 51 / 0.06); }
.ds-co__empty strong { color: var(--ds-navy); font-size: 1rem; }

/* incoming boxes */
.ds-co__areas { display: flex; flex-direction: column; gap: 0.5rem; }
.ds-co__area {
    display: grid; grid-template-columns: 1.4rem minmax(0, 1fr) minmax(6rem, 12rem) 4rem 8.5rem; gap: 1rem; align-items: center;
    width: 100%; padding: 0.8rem 1rem; border: 0; border-radius: 0.8rem; background: #fff; color: var(--ds-navy); text-align: left; cursor: pointer;
    box-shadow: 0 0 0 1px rgb(14 36 51 / 0.06);
}
.ds-co__area.is-on { background: #fff8db; box-shadow: inset 0 0 0 2px var(--ds-signal); }
.ds-co__area:focus-visible { outline: 3px solid var(--ds-signal); outline-offset: 2px; }
.ds-co__check { width: 1.4rem; height: 1.4rem; border-radius: 0.4rem; display: flex; align-items: center; justify-content: center; font-weight: 900; color: transparent; box-shadow: inset 0 0 0 2px #b7c4cf; }
.ds-co__area.is-on .ds-co__check { background: var(--ds-navy); color: var(--ds-signal); box-shadow: none; }
.ds-co__area-name { display: flex; flex-direction: column; min-width: 0; }
.ds-co__area-name small { font-size: 0.75rem; color: var(--ds-steel); overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.ds-co__age { justify-self: end; padding: 0.2rem 0.6rem; border-radius: 999px; font-size: 0.75rem; font-weight: 700; white-space: nowrap; }
.ds-co__age.is-ok { background: #e3f5ed; color: var(--ds-ok); }
.ds-co__age.is-warn { background: #fff1dc; color: #9a5b00; }
.ds-co__age.is-bad { background: #fdecea; color: var(--ds-bad); }
@media (max-width: 768px) { .ds-co__area { grid-template-columns: 1.4rem 1fr 3rem; } .ds-co__area .ds-board__bar, .ds-co__area .ds-co__age { display: none; } }

.ds-co__oldest { display: grid; grid-template-columns: 8rem 1fr 1.2fr 7rem 6rem; gap: 0.75rem; align-items: center; padding: 0.6rem 0; border-top: 1px solid #eef1f4; font-size: 0.9rem; }
.ds-co__oldest--head { border-top: 0; font-size: 0.75rem; font-weight: 600; color: var(--ds-steel); }

.ds-co__tripbar {
    position: sticky; bottom: 0.75rem; z-index: 5; display: flex; align-items: center; gap: 0.75rem;
    padding: 0.9rem 1.1rem; border-radius: var(--ds-radius-lg); background: var(--ds-navy); color: #fff;
}
.ds-co__tripbar > span { flex: 1; display: flex; flex-direction: column; }
.ds-co__tripbar strong { font-size: 1.05rem; }
.ds-co__tripbar small { color: #b7c4cf; font-size: 0.8rem; }

/* drivers */
.ds-co__driver { display: grid; grid-template-columns: 2rem 2.5rem minmax(0, 1fr) 5.5rem 9rem 6.5rem minmax(0, 1fr); gap: 0.85rem; align-items: center; padding: 0.7rem 0; border-top: 1px solid #eef1f4; font-size: 0.9rem; }
.ds-co__driver--head { border-top: 0; font-size: 0.75rem; font-weight: 600; color: var(--ds-steel); }
.ds-co__rank { font-weight: 800; color: #8a97a2; text-align: center; }
.ds-co__avatar { width: 2.5rem; height: 2.5rem; border-radius: 999px; background: #24465f; color: #fff; display: flex; align-items: center; justify-content: center; font-weight: 800; font-size: 0.85rem; text-transform: uppercase; }
.ds-co__rate { display: flex; flex-direction: column; gap: 0.25rem; }
.ds-co__rate b.is-ok { color: var(--ds-ok); }
.ds-co__rate b.is-warn { color: var(--ds-warn); }
@media (max-width: 900px) { .ds-co__driver { grid-template-columns: 2rem 2.5rem 1fr 4rem; } .ds-co__driver > :nth-child(n + 5) { display: none; } }

/* not delivered */
.ds-co__group { border-left: 4px solid var(--ds-warn); }
.ds-co__group.is-danger { border-left-color: var(--ds-bad); }
.ds-co__group.is-info, .ds-co__group.is-gray { border-left-color: #3fa7b9; }
.ds-co__group-head { display: flex; align-items: center; gap: 1rem; flex-wrap: wrap; }
.ds-co__group-head h2 { font-size: 1.05rem; font-weight: 800; color: var(--ds-navy); }
.ds-co__group-head h2 span { font-weight: 600; font-size: 0.9rem; color: var(--ds-steel); }
.ds-co__tip { flex: 1; font-size: 0.85rem; color: #4a5865; }
.ds-co__retry { display: grid; grid-template-columns: 7.5rem minmax(0, 1fr) minmax(0, 1fr) 4.5rem 7.5rem auto; gap: 0.75rem; align-items: center; padding: 0.55rem 0; border-top: 1px solid #eef1f4; font-size: 0.9rem; }
.ds-co__tries { font-size: 0.75rem; font-weight: 700; color: var(--ds-steel); }
.ds-co__tries.is-bad { color: var(--ds-bad); }
.ds-co__retry-actions { display: flex; gap: 0.4rem; justify-content: flex-end; }
@media (max-width: 900px) { .ds-co__retry { grid-template-columns: 1fr auto; } .ds-co__retry > :nth-child(n + 2):not(.ds-co__retry-actions) { display: none; } }

/* track a box */
.ds-co__search { display: flex; align-items: center; gap: 0.6rem; padding: 0.4rem 0.4rem 0.4rem 0.9rem; border-radius: 0.8rem; background: #fff; box-shadow: 0 0 0 2px var(--ds-signal); color: var(--ds-steel); }
.ds-co__search input { flex: 1; min-width: 0; border: 0; background: transparent; font-size: 1.05rem; font-weight: 600; color: var(--ds-navy); outline: none; box-shadow: none; }
.ds-co__search--small { box-shadow: 0 0 0 1px #d5dde3; padding: 0.15rem 0.75rem; width: 15rem; }
.ds-co__search--small input { font-size: 0.9rem; font-weight: 500; padding: 0.45rem 0; }
.ds-co__track { display: grid; grid-template-columns: minmax(0, 1fr) 20rem; gap: 1rem; align-items: start; }
@media (max-width: 1024px) { .ds-co__track { grid-template-columns: 1fr; } }
.ds-co__timeline { display: flex; flex-direction: column; }
.ds-co__timeline li { position: relative; display: grid; grid-template-columns: 1.6rem minmax(0, 1fr) auto; gap: 0.75rem; padding-bottom: 1.1rem; }
.ds-co__timeline li:not(:last-child)::before { content: ''; position: absolute; left: 0.5rem; top: 1.2rem; bottom: 0; width: 2px; background: #e3e8ec; }
.ds-co__dot { width: 1.1rem; height: 1.1rem; margin-top: 0.15rem; border-radius: 999px; background: #fff; box-shadow: inset 0 0 0 3px #b7c4cf; z-index: 1; }
.ds-co__timeline li.is-ok .ds-co__dot { background: var(--ds-ok); box-shadow: none; }
.ds-co__timeline li.is-warn .ds-co__dot { background: var(--ds-warn); box-shadow: none; }
.ds-co__event { display: flex; flex-direction: column; gap: 0.15rem; font-size: 0.9rem; color: var(--ds-navy); }
.ds-co__event > span { color: #4a5865; font-size: 0.85rem; }
.ds-co__event img { margin-top: 0.4rem; width: 10rem; height: 6.5rem; object-fit: cover; border-radius: 0.6rem; }
.ds-co__timeline time { font-size: 0.8rem; white-space: nowrap; }
.ds-co__boxcard { gap: 0.4rem; }
.ds-co__boxno { font-size: 1.3rem; color: var(--ds-navy); }
.ds-co__boxcard dl { display: grid; gap: 0.2rem; margin-top: 0.5rem; padding-top: 0.75rem; border-top: 1px solid #eef1f4; font-size: 0.9rem; }
.ds-co__boxcard dt { color: var(--ds-steel); font-size: 0.8rem; margin-top: 0.4rem; }
.ds-co__boxcard dd { color: var(--ds-navy); }
.ds-co__boxcard dd a { font-weight: 700; color: #2f6f9f; margin-left: 0.4rem; }
.ds-co__status { align-self: flex-start; padding: 0.2rem 0.7rem; border-radius: 999px; font-size: 0.8rem; font-weight: 800; background: #e6edf3; color: var(--ds-navy); white-space: nowrap; }
.ds-co__status.is-ok, .ds-co__status.is-done { background: #e3f5ed; color: var(--ds-ok); }
.ds-co__status.is-loading { background: #fff6d6; color: #8a6a00; }

/* dashboard */
.ds-co__hello { display: flex; align-items: center; gap: 0.75rem; flex-wrap: wrap; margin-bottom: 0.5rem; }
.ds-co__hello > div { flex: 1; min-width: 14rem; }
.ds-co__hello-title { font-size: 1.6rem; font-weight: 800; color: var(--ds-navy); line-height: 1.2; }
.ds-co__today { display: grid; grid-template-columns: minmax(0, 1.5fr) minmax(0, 1fr); gap: 0.875rem; align-items: start; }
.ds-co__today--even { grid-template-columns: repeat(2, minmax(0, 1fr)); }
@media (max-width: 1024px) { .ds-co__today, .ds-co__today--even { grid-template-columns: 1fr; } }
.ds-co__trip { display: grid; grid-template-columns: 2.5rem minmax(0, 1fr) 10rem 6.5rem; gap: 0.85rem; align-items: center; padding: 0.65rem 0; border-top: 1px solid #eef1f4; }
.ds-co__trip .ds-co__status { justify-self: end; }
@media (max-width: 640px) { .ds-co__trip { grid-template-columns: 2.5rem 1fr; } .ds-co__trip > :nth-child(n + 3) { grid-column: 2; justify-self: start; } }
.ds-co__attn { display: grid; grid-template-columns: auto minmax(0, 1fr) auto; gap: 0.75rem; align-items: center; padding: 0.55rem 0; border-top: 1px solid #eef1f4; font-size: 0.85rem; }

.dark .ds-co__area, .dark .ds-co__empty { background: #10283a; color: #e6edf3; box-shadow: 0 0 0 1px rgb(255 255 255 / 0.08); }
.dark .ds-co__area.is-on { background: rgb(246 190 0 / 0.12); }
.dark .ds-co__hello-title, .dark .ds-co__h2, .dark .ds-co__group-head h2, .dark .ds-co__event, .dark .ds-co__boxno, .dark .ds-co__boxcard dd, .dark .ds-co__empty strong { color: #e6edf3; }
.dark .ds-co__search { background: #10283a; }
.dark .ds-co__search input { color: #e6edf3; }
.dark .ds-co__tabs button { background: #0e2433; color: #b7c4cf; }
.dark .ds-co__tabs button.is-active { background: var(--ds-signal); color: var(--ds-navy); }
.dark .ds-co__driver, .dark .ds-co__retry, .dark .ds-co__trip, .dark .ds-co__attn, .dark .ds-co__oldest { border-color: rgb(255 255 255 / 0.08); }
.ds-co__clear { height: 2.25rem; padding: 0 0.9rem; border-radius: 0.5rem; border: 1.5px solid rgb(255 255 255 / 0.35); background: transparent; color: #fff; font-weight: 700; font-size: 0.85rem; cursor: pointer; }
.ds-co__clear:hover { background: rgb(255 255 255 / 0.1); }

/* ------------------------------------------------------------------ box photos */
.ds-ph { display: flex; flex-direction: column; gap: 0.7rem; margin-top: 0.9rem; padding: 0.9rem 1rem; border-radius: var(--ds-radius); background: #fff; box-shadow: 0 0 0 1px rgb(14 36 51 / 0.08); }
.ds-ph__cond > span { display: block; font-size: 0.8rem; font-weight: 700; color: var(--ds-navy); margin-bottom: 0.4rem; }
.ds-ph__cond > div { display: grid; grid-template-columns: repeat(4, 1fr); gap: 0.4rem; }
.ds-ph__chip { min-height: 2.5rem; border-radius: 0.6rem; font-size: 0.85rem; font-weight: 700; background: #e3f5ed; color: #17895e; }
.ds-ph__chip.is-damaged { background: #fdecea; color: #cf3b3b; }
.ds-ph__chip.is-wet { background: #e3f0fb; color: #1f6fb2; }
.ds-ph__chip.is-open { background: #fff1dc; color: #9a5b00; }
.ds-ph__chip.is-on { color: #fff; background: #17895e; }
.ds-ph__chip.is-damaged.is-on { background: #cf3b3b; }
.ds-ph__chip.is-wet.is-on { background: #1f6fb2; }
.ds-ph__chip.is-open.is-on { background: #9a5b00; }
.ds-ph__tip { margin: 0; padding: 0.55rem 0.75rem; border-radius: 0.6rem; background: #fff8db; color: #6b4a00; font-size: 0.82rem; }
.ds-ph__note { width: 100%; border: 1px solid #d5dce2; border-radius: 0.6rem; padding: 0.5rem 0.7rem; font-size: 0.875rem; background: #fff; color: var(--ds-navy); }
.ds-ph__shots { display: flex; flex-wrap: wrap; align-items: center; gap: 0.4rem; }
.ds-ph__shots img { width: 3.5rem; height: 3.5rem; object-fit: cover; border-radius: 0.5rem; }
.ds-ph__shots span { font-size: 0.78rem; color: var(--ds-steel); margin-left: 0.25rem; }
.ds-ph__add { display: flex; align-items: center; justify-content: center; gap: 0.5rem; min-height: 2.9rem; border-radius: 0.7rem; background: var(--ds-navy); color: #fff; font-weight: 700; }
.ds-ph__add:disabled { opacity: 0.7; }
.ds-ph__batch { display: flex; align-items: center; gap: 0.5rem; padding: 0.6rem 0.75rem; border-radius: 0.6rem; background: var(--ds-navy); color: #fff; font-size: 0.82rem; }
.ds-ph__batch span { flex: 1; }
.ds-ph__batch button { padding: 0.4rem 0.8rem; border-radius: 0.5rem; background: var(--ds-signal); color: var(--ds-navy); font-weight: 800; }
.ds-ph__batch button.is-skip { background: #24465f; color: #fff; }
.ds-ph__err { margin: 0; color: var(--ds-bad); font-size: 0.82rem; }
.ds-gm__status.is-good { color: var(--ds-ok); }
.ds-gm__status.is-damaged { color: var(--ds-bad); }
.ds-gm__status.is-wet { color: #1f6fb2; }
.ds-gm__status.is-open { color: var(--ds-warn); }
.ds-phs { display: flex; flex-direction: column; gap: 0.75rem; }
.ds-phs__big { width: 100%; max-height: 26rem; object-fit: contain; border-radius: var(--ds-radius); background: #000; }
.ds-phs__thumbs { display: flex; flex-wrap: wrap; gap: 0.5rem; }
.ds-phs__thumbs button { width: 6rem; border-radius: 0.5rem; overflow: hidden; opacity: 0.7; text-align: left; font-size: 0.7rem; background: var(--ds-deck); }
.ds-phs__thumbs button.is-on { opacity: 1; box-shadow: 0 0 0 3px var(--ds-signal); }
.ds-phs__thumbs img { width: 100%; height: 4.2rem; object-fit: cover; }
.ds-phs__thumbs span { display: block; padding: 0.15rem 0.35rem; color: var(--ds-navy); }
.ds-ps__row { display: grid; grid-template-columns: auto 1fr auto; align-items: center; padding: 0.55rem 0; border-top: 1px solid #eef1f4; }
/* layout helpers used by the photo pages */
.ds-tp { display: flex; flex-direction: column; gap: 1rem; }
.ds-tp__recent { display: flex; flex-direction: column; margin: 0; padding: 0; list-style: none; }
.ds-tp__recent li { display: grid; grid-template-columns: minmax(0, 1fr) auto minmax(0, 1fr); gap: 0.75rem; padding: 0.45rem 0; border-top: 1px solid #eef1f4; font-size: 0.85rem; }
.ds-gm input[type=number] { border: 1px solid #d5dce2; border-radius: 0.5rem; padding: 0.4rem 0.6rem; background: #fff; color: var(--ds-navy); font-size: 0.875rem; }
.ds-gm__field { display: flex; flex-direction: column; gap: 0.3rem; font-size: 0.8rem; color: var(--ds-steel); }
.ds-gm__grid { display: grid; grid-template-columns: repeat(auto-fill, minmax(14rem, 1fr)); gap: 0.9rem; }
.ds-gm__check { display: flex; align-items: center; gap: 0.6rem; font-size: 0.875rem; }
.ds-gm__save { display: flex; justify-content: flex-end; }
.ds-gm__status { font-size: 0.78rem; font-weight: 600; color: var(--ds-steel); }

/* ------------------------------------------------------------------ Box Photos (v2) */
.ds-bp {
    --bp-bg: #f3f5f7; --bp-surf: #ffffff; --bp-raised: #f6f8fa; --bp-line: rgb(14 36 51 / 0.09);
    --bp-text: #0e2433; --bp-muted: #5b6b78; --bp-pill-on: #0e2433; --bp-pill-on-text: #ffffff;
    --bp-ok: #17895e; --bp-bad: #d64236; --bp-wet: #2f7fc4; --bp-warn: #b97412; --bp-gold: #f6be00;
    --bp-shadow: 0 18px 40px rgb(14 36 51 / 0.08);
    display: flex; flex-direction: column; gap: 1.1rem; color: var(--bp-text); padding-bottom: 6rem;
}
.dark .ds-bp {
    --bp-surf: #122230; --bp-raised: #172b3a; --bp-line: rgb(255 255 255 / 0.08);
    --bp-text: #e9eff3; --bp-muted: #8ea2b0; --bp-pill-on: #e9eff3; --bp-pill-on-text: #0b1620;
    --bp-ok: #2fb37f; --bp-bad: #ef5a4f; --bp-wet: #4f9be0; --bp-warn: #e8a33a; --bp-shadow: 0 18px 40px rgb(0 0 0 / 0.35);
}
.ds-bp__head { display: flex; align-items: flex-end; justify-content: space-between; gap: 1.25rem; flex-wrap: wrap; }
.ds-bp__head h1 { margin: 0; font-size: 2.1rem; font-weight: 900; letter-spacing: -0.02em; line-height: 1.1; }
.ds-bp__head p { margin: 0.35rem 0 0; color: var(--bp-muted); }
.ds-bp__stats { display: flex; gap: 0.5rem; }
.ds-bp__stats span { display: flex; flex-direction: column; align-items: flex-end; padding: 0.5rem 0.9rem; border-radius: 0.9rem; background: var(--bp-surf); box-shadow: inset 0 0 0 1px var(--bp-line); }
.ds-bp__stats strong { font-size: 1.25rem; font-variant-numeric: tabular-nums; line-height: 1.1; }
.ds-bp__stats small { font-size: 0.72rem; color: var(--bp-muted); }
.ds-bp__stats .is-bad strong { color: var(--bp-bad); }
.ds-bp__stats .is-wet strong { color: var(--bp-wet); }
.ds-bp__search { display: flex; align-items: center; gap: 0.85rem; height: 3.9rem; padding: 0 1.2rem; border-radius: 1.1rem; background: var(--bp-surf); color: var(--bp-muted);
    box-shadow: inset 0 0 0 1px var(--bp-line), 0 0 0 4px rgb(246 190 0 / 0.12); }
.ds-bp__search:focus-within { box-shadow: inset 0 0 0 2px var(--bp-gold), 0 0 0 5px rgb(246 190 0 / 0.18); }
.ds-bp__search input { flex: 1; min-width: 0; border: 0; outline: 0; background: transparent; color: var(--bp-text); font-size: 1.15rem; font-weight: 700; letter-spacing: 0.01em; }
.ds-bp__search input::placeholder { color: var(--bp-muted); font-weight: 500; }
.ds-bp__search input::-webkit-search-cancel-button { display: none; }
.ds-bp__clear { width: 1.9rem; height: 1.9rem; border-radius: 50%; background: var(--bp-raised); color: var(--bp-muted); font-size: 0.75rem; }
.ds-bp__hint { font-size: 0.75rem; padding: 0.3rem 0.6rem; border-radius: 0.5rem; background: var(--bp-raised); white-space: nowrap; }
.ds-bp__empty { display: flex; flex-direction: column; align-items: center; gap: 0.6rem; padding: 4.5rem 1.25rem; border-radius: 1.5rem; background: var(--bp-surf); box-shadow: inset 0 0 0 1px var(--bp-line); text-align: center; }
.ds-bp__empty.is-small { padding: 2.5rem 1.25rem; }
.ds-bp__empty-icon { display: grid; place-items: center; width: 4rem; height: 4rem; border-radius: 1.25rem; background: var(--bp-raised); color: var(--bp-gold); margin-bottom: 0.4rem; }
.ds-bp__empty h2 { margin: 0; font-size: 1.35rem; font-weight: 800; letter-spacing: -0.01em; }
.ds-bp__empty p { margin: 0; max-width: 30rem; color: var(--bp-muted); line-height: 1.5; }
.ds-bp__recent { display: flex; flex-wrap: wrap; justify-content: center; align-items: center; gap: 0.45rem; margin-top: 0.5rem; }
.ds-bp__recent span { font-size: 0.8rem; color: var(--bp-muted); }
.ds-bp__recent button { height: 2.1rem; padding: 0 0.85rem; border-radius: 0.65rem; background: var(--bp-raised); box-shadow: inset 0 0 0 1px var(--bp-line); font-weight: 700; font-size: 0.85rem; color: var(--bp-text); }
.ds-bp__pills { display: flex; flex-wrap: wrap; align-items: center; gap: 0.45rem; }
.ds-bp__pills button { display: inline-flex; align-items: center; gap: 0.4rem; height: 2.2rem; padding: 0 0.9rem; border-radius: 999px; font-size: 0.82rem; font-weight: 700;
    background: var(--bp-surf); color: var(--bp-text); box-shadow: inset 0 0 0 1px var(--bp-line); }
.ds-bp__pills button.is-on { background: var(--bp-pill-on); color: var(--bp-pill-on-text); box-shadow: none; }
.ds-bp__sep { width: 1px; height: 1.4rem; margin: 0 0.3rem; background: var(--bp-line); }
.ds-bp__dot { display: inline-block; width: 0.55rem; height: 0.55rem; border-radius: 50%; background: var(--bp-muted); flex: none; }
.ds-bp__dot.is-ok { background: var(--bp-ok); box-shadow: 0 0 0 3px color-mix(in srgb, var(--bp-ok) 22%, transparent); }
.ds-bp__dot.is-bad { background: var(--bp-bad); box-shadow: 0 0 0 3px color-mix(in srgb, var(--bp-bad) 22%, transparent); }
.ds-bp__dot.is-wet { background: var(--bp-wet); box-shadow: 0 0 0 3px color-mix(in srgb, var(--bp-wet) 22%, transparent); }
.ds-bp__dot.is-warn { background: var(--bp-warn); box-shadow: 0 0 0 3px color-mix(in srgb, var(--bp-warn) 22%, transparent); }
.ds-bp__count { margin: 0; font-size: 0.82rem; color: var(--bp-muted); }
.ds-bp__layout { display: grid; grid-template-columns: minmax(0, 1fr) minmax(20rem, 29rem); gap: 1.25rem; align-items: start; }
.ds-bp__list { display: flex; flex-direction: column; gap: 0.8rem; min-width: 0; }
.ds-bp__box { display: flex; flex-direction: column; gap: 0.9rem; padding: 1.1rem 1.25rem; border-radius: 1.15rem; background: var(--bp-surf); box-shadow: inset 0 0 0 1px var(--bp-line); transition: box-shadow 0.15s; }
.ds-bp__box.is-open { box-shadow: 0 0 0 2px var(--bp-gold), var(--bp-shadow); }
.ds-bp__boxhead { display: grid; grid-template-columns: auto auto auto 1fr; align-items: center; gap: 0.3rem 0.6rem; text-align: left; color: inherit; }
.ds-bp__inv { font-size: 1.3rem; font-weight: 800; letter-spacing: -0.01em; font-variant-numeric: tabular-nums; }
.ds-bp__n { justify-self: end; grid-column: 4; font-size: 0.78rem; color: var(--bp-muted); }
.ds-bp__who { grid-column: 1 / -1; font-size: 0.82rem; color: var(--bp-muted); }
.ds-bp__chip { display: inline-flex; align-items: center; padding: 0.15rem 0.6rem; border-radius: 999px; font-size: 0.72rem; font-weight: 800; color: var(--bp-muted); background: var(--bp-raised); }
.ds-bp__chip.is-ok { color: var(--bp-ok); background: color-mix(in srgb, var(--bp-ok) 14%, transparent); }
.ds-bp__chip.is-bad { color: var(--bp-bad); background: color-mix(in srgb, var(--bp-bad) 14%, transparent); }
.ds-bp__chip.is-wet { color: var(--bp-wet); background: color-mix(in srgb, var(--bp-wet) 14%, transparent); }
.ds-bp__chip.is-warn { color: var(--bp-warn); background: color-mix(in srgb, var(--bp-warn) 14%, transparent); }
.ds-bp__journey { display: flex; flex-wrap: wrap; align-items: center; gap: 0.4rem 0; margin: 0; padding: 0; list-style: none; }
.ds-bp__journey li { display: inline-flex; align-items: center; gap: 0.45rem; font-size: 0.76rem; font-weight: 600; color: var(--bp-muted); }
.ds-bp__journey li + li::before { content: ''; width: 1.4rem; height: 2px; margin: 0 0.45rem; background: var(--bp-line); border-radius: 2px; }
.ds-bp__thumbs { display: flex; flex-wrap: wrap; gap: 0.6rem; }
.ds-bp__thumb { position: relative; display: flex; flex-direction: column; gap: 0.3rem; width: 6.5rem; }
.ds-bp__img { position: relative; display: block; width: 6.5rem; height: 4.8rem; border-radius: 0.75rem; overflow: hidden; background: var(--bp-raised); }
.ds-bp__img img { width: 100%; height: 100%; object-fit: cover; }
.ds-bp__img .ds-bp__dot { position: absolute; left: 0.45rem; bottom: 0.45rem; }
.ds-bp__thumb.is-cur .ds-bp__img { outline: 2px solid var(--bp-gold); outline-offset: 2px; }
.ds-bp__thumb small { font-size: 0.68rem; color: var(--bp-muted); white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
.ds-bp__tick { position: absolute; right: 0.35rem; top: 0.35rem; display: grid; place-items: center; width: 1.4rem; height: 1.4rem; border-radius: 0.45rem; font-size: 0.75rem; font-weight: 900;
    background: rgb(11 22 32 / 0.5); color: transparent; box-shadow: inset 0 0 0 1.5px rgb(255 255 255 / 0.85); }
.ds-bp__thumb.is-sel .ds-bp__tick { background: var(--bp-gold); color: #0e2433; box-shadow: none; }
.ds-bp__card { display: flex; flex-direction: column; gap: 0.75rem; padding: 0.85rem 0.95rem; border-radius: 0.95rem; }
.ds-bp__card.is-ok { --c: var(--bp-ok); }
.ds-bp__card.is-warn { --c: var(--bp-warn); }
.ds-bp__card { background: color-mix(in srgb, var(--c) 9%, transparent); box-shadow: inset 0 0 0 1px color-mix(in srgb, var(--c) 35%, transparent); }
.ds-bp__cardhead { display: flex; align-items: center; gap: 0.7rem; }
.ds-bp__cardhead > span:nth-child(2) { flex: 1; min-width: 0; display: flex; flex-direction: column; }
.ds-bp__cardhead strong { color: var(--c); font-size: 0.92rem; }
.ds-bp__cardhead small { font-size: 0.75rem; color: var(--bp-muted); white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
.ds-bp__cardhead em { font-style: normal; font-size: 0.75rem; color: var(--bp-muted); }
.ds-bp__badge { display: grid; place-items: center; width: 2rem; height: 2rem; border-radius: 0.65rem; background: var(--c); color: #0b1620; font-weight: 900; flex: none; }
.ds-bp__cardnote { margin: 0; font-size: 0.8rem; color: var(--bp-muted); font-style: italic; }
.ds-bp__viewer { position: sticky; top: 5rem; display: flex; flex-direction: column; gap: 0.85rem; padding: 0.9rem; border-radius: 1.35rem; background: var(--bp-surf); box-shadow: inset 0 0 0 1px var(--bp-line); }
.ds-bp__big { position: relative; aspect-ratio: 4 / 3; border-radius: 0.9rem; overflow: hidden; background: #000; }
.ds-bp__big img { width: 100%; height: 100%; object-fit: contain; }
.ds-bp__pos { position: absolute; right: 0.6rem; top: 0.6rem; padding: 0.2rem 0.55rem; border-radius: 999px; background: rgb(14 36 51 / 0.72); color: #fff; font-size: 0.75rem; font-variant-numeric: tabular-nums; }
.ds-bp__nav { position: absolute; top: 50%; transform: translateY(-50%); width: 2.2rem; height: 2.2rem; border-radius: 50%; background: rgb(14 36 51 / 0.6); color: #fff; font-size: 1.3rem; line-height: 1; }
.ds-bp__nav.is-prev { left: 0.6rem; }
.ds-bp__nav.is-next { right: 0.6rem; }
.ds-bp__strip { display: flex; gap: 0.45rem; overflow-x: auto; }
.ds-bp__strip button { flex: none; width: 4.4rem; height: 3.3rem; border-radius: 0.6rem; overflow: hidden; opacity: 0.55; }
.ds-bp__strip button.is-on { opacity: 1; outline: 2px solid var(--bp-gold); outline-offset: 2px; }
.ds-bp__strip img { width: 100%; height: 100%; object-fit: cover; }
.ds-bp__vhead { display: flex; align-items: flex-start; justify-content: space-between; gap: 0.75rem; }
.ds-bp__vhead > span:first-child { display: flex; flex-direction: column; gap: 0.15rem; min-width: 0; }
.ds-bp__vhead strong { font-size: 1.05rem; }
.ds-bp__vhead small { font-size: 0.8rem; color: var(--bp-muted); }
.ds-bp__quote { margin: 0; padding: 0.6rem 0.85rem; border-radius: 0.7rem; background: var(--bp-raised); font-style: italic; font-size: 0.88rem; border-left: 3px solid var(--bp-gold); }
.ds-bp__meta { display: grid; grid-template-columns: 6rem 1fr; gap: 0.45rem 0.75rem; margin: 0; font-size: 0.85rem; }
.ds-bp__meta dt { color: var(--bp-muted); }
.ds-bp__meta dd { margin: 0; overflow-wrap: anywhere; }
.ds-bp__meta .is-mono { font-family: ui-monospace, SFMono-Regular, Menlo, monospace; font-size: 0.8rem; }
.ds-bp__vactions { display: grid; grid-template-columns: 1fr 1fr; gap: 0.5rem; }
.ds-bp__vactions a, .ds-bp__vactions button { display: flex; align-items: center; justify-content: center; height: 2.6rem; border-radius: 0.75rem; font-size: 0.88rem; font-weight: 700;
    background: var(--bp-raised); color: var(--bp-text); box-shadow: inset 0 0 0 1px var(--bp-line); }
.ds-bp__del { align-self: flex-start; font-size: 0.8rem; color: var(--bp-bad); text-decoration: underline; }
.ds-bp__dock { position: fixed; left: 50%; bottom: 1.5rem; z-index: 40; transform: translateX(-50%); display: flex; align-items: center; gap: 0.6rem; padding: 0.55rem 0.55rem 0.55rem 0.85rem;
    border-radius: 1.25rem; background: #0e2433; color: #fff; box-shadow: 0 24px 60px rgb(0 0 0 / 0.4), inset 0 0 0 1px rgb(255 255 255 / 0.08); }
.ds-bp__dockn { display: grid; place-items: center; min-width: 1.9rem; height: 1.9rem; padding: 0 0.4rem; border-radius: 999px; background: var(--bp-gold); color: #0e2433; font-weight: 900; font-variant-numeric: tabular-nums; }
.ds-bp__docktext { display: flex; flex-direction: column; margin-right: 1rem; }
.ds-bp__docktext small { font-size: 0.72rem; color: #9fb3c1; }
.ds-bp__dock > button { height: 2.5rem; padding: 0 0.95rem; border-radius: 0.8rem; font-weight: 700; font-size: 0.88rem; }
.ds-bp__dock > .is-ghost { color: #9fb3c1; }
.ds-bp__dock > .is-dark { background: #24465f; color: #fff; }
.ds-bp__panel { padding: 1rem 1.2rem; border-radius: 1.15rem; background: var(--bp-surf); box-shadow: inset 0 0 0 1px var(--bp-line); }
.ds-bp__panel h3 { margin: 0 0 0.4rem; font-size: 0.95rem; font-weight: 800; }
.ds-bp__mails { margin: 0; padding: 0; list-style: none; }
.ds-bp__mails li { display: grid; grid-template-columns: minmax(0, 1fr) auto minmax(0, 1fr); gap: 0.75rem; padding: 0.5rem 0; border-top: 1px solid var(--bp-line); font-size: 0.85rem; }
.ds-bp__mails small { color: var(--bp-muted); text-align: right; }
@media (max-width: 64rem) { .ds-bp__layout { grid-template-columns: 1fr; } .ds-bp__viewer { position: static; order: -1; } }
@media (max-width: 40rem) { .ds-bp__hint, .ds-bp__stats { display: none; } .ds-bp__dock { left: 0.75rem; right: 0.75rem; transform: none; flex-wrap: wrap; } }
.ds-phs__link { font-size: 0.8rem; text-decoration: underline; }

/* ------------------------------------------------------------------ Scan app (/scan) */
.fi-panel-scan, .fi-panel-scan .fi-layout, .fi-panel-scan .fi-main-ctn { background: #0a1219; }
.fi-panel-scan .fi-main { padding: 0 !important; max-width: none !important; }
.fi-panel-scan .fi-page > .fi-header, .fi-panel-scan .fi-page-header-main-ctn > .fi-header { display: none; }
.fi-panel-scan .fi-page-content, .fi-panel-scan .fi-page-main { gap: 0 !important; }
.ds-sa {
    --sa-text: #eef3f6; --sa-muted: #7f93a1; --sa-line: rgb(255 255 255 / 0.07); --sa-glass: rgb(255 255 255 / 0.045);
    --sa-gold: #f6be00; --sa-ok: #34c38f; --sa-bad: #ff6b5e; --sa-wet: #5aa8ff; --sa-warn: #f0a93b;
    position: fixed; inset: 0; z-index: 20; overflow: hidden auto; color: var(--sa-text); font-feature-settings: 'tnum';
    background: radial-gradient(120% 70% at 0% 0%, #15293a 0%, #0a1219 55%);
    -webkit-tap-highlight-color: transparent;
}
.ds-sa button { cursor: pointer; }
.ds-sa__screen { min-height: 100%; box-sizing: border-box; display: flex; flex-direction: column; gap: 1.25rem; max-width: 34rem; margin: 0 auto;
    padding: calc(env(safe-area-inset-top) + 1.25rem) 1.35rem calc(env(safe-area-inset-bottom) + 1.5rem); animation: sa-in .35s ease-out; }
@keyframes sa-in { from { opacity: 0; transform: translateY(8px); } to { opacity: 1; transform: none; } }
@keyframes sa-up { from { transform: translateY(100%); } to { transform: none; } }
@keyframes sa-pulse { from { box-shadow: 0 0 0 0 rgb(52 195 143 / 0.55); } to { box-shadow: 0 0 0 22px rgb(52 195 143 / 0); } }
@keyframes sa-shake { 0%,100% { transform: none; } 20% { transform: translateX(-8px); } 40% { transform: translateX(7px); } 60% { transform: translateX(-5px); } 80% { transform: translateX(3px); } }
@keyframes sa-sweep { 0% { top: 12%; opacity: 0; } 15%, 85% { opacity: 1; } 100% { top: 86%; opacity: 0; } }
@keyframes sa-ring { from { stroke-dashoffset: 302; } }
.ds-sa__hello { display: flex; align-items: center; justify-content: space-between; gap: 1rem; }
.ds-sa__hello > span:first-child { display: flex; flex-direction: column; gap: 0.25rem; }
.ds-sa__hello small { font-size: 0.875rem; color: var(--sa-muted); }
.ds-sa__hello strong { font-size: 1.85rem; font-weight: 700; letter-spacing: -0.025em; line-height: 1.15; }
.ds-sa__avatar { display: grid; place-items: center; width: 2.75rem; height: 2.75rem; border-radius: 50%; flex: none; font-weight: 800; color: #0a1219; background: linear-gradient(135deg, #f6be00, #e08a00); }
.ds-sa__today { display: flex; align-items: center; gap: 1.1rem; padding: 1.1rem; border-radius: 1.6rem; background: var(--sa-glass); box-shadow: inset 0 0 0 1px var(--sa-line); }
.ds-sa__today dl { flex: 1; display: grid; grid-template-columns: 1fr auto; gap: 0.6rem 0.75rem; margin: 0; font-size: 0.9rem; }
.ds-sa__today dt { color: var(--sa-muted); }
.ds-sa__today dd { margin: 0; font-weight: 700; }
.ds-sa .is-bad { color: #ff8a7e; }
.ds-sa__ring { position: relative; flex: none; width: 5.25rem; height: 5.25rem; }
.ds-sa__ring svg { width: 100%; height: 100%; transform: rotate(-90deg); }
.ds-sa__ring circle { fill: none; stroke-width: 9; }
.ds-sa__ring .is-track { stroke: rgb(255 255 255 / 0.08); }
.ds-sa__ring .is-fill { stroke: var(--sa-gold); stroke-linecap: round; stroke-dasharray: 289; transition: stroke-dashoffset .6s cubic-bezier(.2,.8,.2,1); }
.ds-sa__ring .is-fill.is-ok { stroke: var(--sa-ok); animation: sa-ring 1.1s cubic-bezier(.2,.8,.2,1); }
.ds-sa__ring > span { position: absolute; inset: 0; display: flex; flex-direction: column; align-items: center; justify-content: center; }
.ds-sa__ring > span strong { font-size: 1.35rem; letter-spacing: -0.02em; }
.ds-sa__ring > span small { font-size: 0.65rem; color: var(--sa-muted); }
.ds-sa__ring.is-small { width: 3.25rem; height: 3.25rem; }
.ds-sa__ring.is-small circle { stroke-width: 10; }
.ds-sa__ring.is-small b { font-size: 0.72rem; }
.ds-sa__ring.is-tiny { width: 3rem; height: 3rem; }
.ds-sa__ring.is-tiny circle { stroke-width: 11; }
.ds-sa__ring.is-big { width: 9.5rem; height: 9.5rem; align-self: center; margin-top: 1.5rem; }
.ds-sa__ring.is-big circle { stroke-width: 7; }
.ds-sa__ring.is-big i { display: grid; place-items: center; width: 4.75rem; height: 4.75rem; border-radius: 50%; background: rgb(52 195 143 / 0.14); color: var(--sa-ok); }
.ds-sa__ring.is-big i svg { width: 2.4rem; height: 2.4rem; transform: none; }
.ds-sa__label { margin: 0 0 -0.6rem; font-size: 0.8rem; font-weight: 600; color: var(--sa-muted); }
.ds-sa__list { display: flex; flex-direction: column; border-radius: 1.6rem; background: var(--sa-glass); box-shadow: inset 0 0 0 1px var(--sa-line); overflow: hidden; }
.ds-sa__row { display: flex; align-items: center; gap: 0.9rem; width: 100%; padding: 0.95rem 1rem; text-align: left; color: inherit; transition: background .2s, transform .12s; }
.ds-sa__row + .ds-sa__row { box-shadow: inset 0 1px 0 var(--sa-line); }
.ds-sa__row:active { background: rgb(255 255 255 / 0.05); transform: scale(.99); }
.ds-sa__chip { display: grid; place-items: center; width: 2.65rem; height: 2.65rem; border-radius: 0.9rem; flex: none; color: var(--sa-gold); background: rgb(246 190 0 / 0.1); box-shadow: inset 0 0 0 1px rgb(246 190 0 / 0.18); }
.ds-sa__chip svg { width: 1.25rem; height: 1.25rem; }
.ds-sa__rowtext { flex: 1; display: flex; flex-direction: column; gap: 0.1rem; }
.ds-sa__rowtext strong { font-size: 1rem; }
.ds-sa__rowtext small { font-size: 0.8rem; color: var(--sa-muted); }
.ds-sa__chev { font-size: 1.5rem; color: #4f6472; line-height: 1; }
.ds-sa__foot { margin-top: auto; display: flex; align-items: center; justify-content: space-between; gap: 0.75rem; font-size: 0.8rem; color: var(--sa-muted); }
.ds-sa__online { display: inline-flex; align-items: center; gap: 0.5rem; }
.ds-sa__online i { width: 0.45rem; height: 0.45rem; border-radius: 50%; background: var(--sa-ok); box-shadow: 0 0 0 4px rgb(52 195 143 / 0.18); }
.ds-sa__footlinks { display: flex; gap: 0.9rem; }
.ds-sa__footlinks button { color: var(--sa-muted); text-decoration: underline; }
.ds-sa__footlinks .ds-pwa-install { display: none; }
html[data-pwa-installable] .ds-sa__footlinks .ds-pwa-install { display: inline; }
.ds-sa__note { padding: 0.9rem 1rem; border-radius: 1.1rem; background: rgb(255 255 255 / 0.035); font-size: 0.875rem; color: #a9b8c2; line-height: 1.5; }
.ds-sa__pill { align-self: flex-start; display: inline-flex; align-items: center; gap: 0.4rem; height: 2.4rem; padding: 0 0.9rem 0 0.7rem; border-radius: 999px; background: rgb(255 255 255 / 0.06); color: inherit; font-weight: 600; font-size: 0.875rem; }
.ds-sa__title { display: flex; flex-direction: column; gap: 0.25rem; }
.ds-sa__title small { font-size: 0.875rem; color: var(--sa-muted); }
.ds-sa__title strong { font-size: 1.75rem; font-weight: 700; letter-spacing: -0.025em; }
.ds-sa__choice { display: flex; align-items: center; gap: 0.9rem; width: 100%; padding: 1.1rem; border-radius: 1.5rem; text-align: left; color: inherit; background: var(--sa-glass); box-shadow: inset 0 0 0 1px var(--sa-line); animation: sa-in .35s ease-out both; transition: transform .12s; }
.ds-sa__choice:active { transform: scale(.98); }
.ds-sa__choicetext { flex: 1; min-width: 0; display: flex; flex-direction: column; gap: 0.3rem; }
.ds-sa__choicetext strong { font-size: 1.1rem; letter-spacing: -0.01em; }
.ds-sa__choicetext small { font-size: 0.8rem; color: var(--sa-muted); }
.ds-sa__choicetext .is-num { color: #c9d5dc; }
.ds-sa__scan { padding: 0; max-width: none; gap: 0; position: relative; min-height: 100dvh; }
.ds-sa__cam { position: absolute; inset: 0; background: radial-gradient(90% 60% at 50% 38%, #2a3a45, #0b141b 75%); overflow: hidden; }
.ds-sa__cam video { position: absolute; inset: 0; width: 100%; height: 100%; object-fit: cover; }
.ds-sa__frame { position: absolute; left: 50%; top: 38%; width: min(72vw, 17rem); height: min(46vw, 11rem); transform: translate(-50%, -50%); }
.ds-sa__frame i { position: absolute; width: 2.1rem; height: 2.1rem; border: 3px solid #fff; transition: border-color .15s; }
.ds-sa__frame i:nth-child(1) { left: 0; top: 0; border-right: 0; border-bottom: 0; border-top-left-radius: 1.1rem; }
.ds-sa__frame i:nth-child(2) { right: 0; top: 0; border-left: 0; border-bottom: 0; border-top-right-radius: 1.1rem; }
.ds-sa__frame i:nth-child(3) { left: 0; bottom: 0; border-right: 0; border-top: 0; border-bottom-left-radius: 1.1rem; }
.ds-sa__frame i:nth-child(4) { right: 0; bottom: 0; border-left: 0; border-top: 0; border-bottom-right-radius: 1.1rem; }
.ds-sa__frame.is-hit i { border-color: var(--sa-ok); }
.ds-sa__sweep { position: absolute; left: 0.75rem; right: 0.75rem; height: 2px; border-radius: 2px; background: linear-gradient(90deg, transparent, var(--sa-gold), transparent); box-shadow: 0 0 14px var(--sa-gold); animation: sa-sweep 2.4s ease-in-out infinite; }
.ds-sa__camtext { position: absolute; left: 1.5rem; right: 1.5rem; top: 58%; margin: 0; text-align: center; font-size: 0.875rem; color: rgb(238 243 246 / 0.8); }
.ds-sa__camtext.is-error, .ds-sa__camtext.is-hint { top: 60%; padding: 0.6rem 0.8rem; border-radius: 0.8rem; background: rgb(10 18 25 / 0.75); color: #ffd8d3; }
.ds-sa__controls { position: absolute; left: 0; right: 0; bottom: 0; display: flex; flex-direction: column; gap: 1rem; padding: 1rem 1.25rem calc(env(safe-area-inset-bottom) + 1.6rem); background: linear-gradient(180deg, transparent, rgb(10 18 25 / 0.85) 40%); }
.ds-sa__type { display: flex; align-items: center; height: 3rem; padding: 0 0.35rem 0 1rem; border-radius: 1rem; background: rgb(10 18 25 / 0.6); backdrop-filter: blur(14px); -webkit-backdrop-filter: blur(14px); box-shadow: inset 0 0 0 1px rgb(255 255 255 / 0.1); }
.ds-sa__type input { flex: 1; min-width: 0; border: 0; outline: 0; background: transparent; color: var(--sa-text); font-size: 1rem; font-weight: 600; }
.ds-sa__type input::placeholder { color: var(--sa-muted); font-weight: 500; }
.ds-sa__type button { width: 2.4rem; height: 2.4rem; border-radius: 0.75rem; background: rgb(255 255 255 / 0.1); color: var(--sa-text); font-size: 1.1rem; }
.ds-sa__buttons { display: grid; grid-template-columns: 1fr auto 1fr; align-items: center; justify-items: center; }
.ds-sa__round { grid-column: 1; display: grid; place-items: center; width: 3.25rem; height: 3.25rem; border-radius: 50%; background: rgb(255 255 255 / 0.1); backdrop-filter: blur(10px); color: var(--sa-text); }
.ds-sa__round svg { width: 1.35rem; height: 1.35rem; }
.ds-sa__round.is-on { background: var(--sa-gold); color: #0a1219; }
.ds-sa__round.is-text { grid-column: 3; font-size: 0.78rem; font-weight: 700; }
.ds-sa__shutter { grid-column: 2; display: grid; place-items: center; width: 5.4rem; height: 5.4rem; border-radius: 50%; box-shadow: 0 0 0 4px rgb(255 255 255 / 0.9); transition: transform .12s; }
.ds-sa__shutter:active { transform: scale(.94); }
.ds-sa__shutter > span { display: grid; place-items: center; width: 4.4rem; height: 4.4rem; border-radius: 50%; background: rgb(255 255 255 / 0.15); color: #fff; transition: background .25s; }
.ds-sa__shutter > span.is-live { background: var(--sa-gold); color: #0a1219; }
.ds-sa__shutter svg { width: 1.75rem; height: 1.75rem; }
.ds-sa__bar { position: absolute; top: calc(env(safe-area-inset-top) + 0.75rem); left: 1rem; right: 1rem; z-index: 2; display: flex; align-items: center; gap: 0.75rem; padding: 0.5rem; border-radius: 1.5rem;
    background: rgb(10 18 25 / 0.55); backdrop-filter: blur(18px); -webkit-backdrop-filter: blur(18px); box-shadow: inset 0 0 0 1px rgb(255 255 255 / 0.08); }
.ds-sa__back { display: grid; place-items: center; width: 2.5rem; height: 2.5rem; border-radius: 50%; flex: none; background: rgb(255 255 255 / 0.08); color: var(--sa-text); font-size: 1.3rem; }
.ds-sa__bartext { flex: 1; min-width: 0; display: flex; flex-direction: column; }
.ds-sa__bartext small { font-size: 0.75rem; color: #9fb0bc; }
.ds-sa__bartext strong { font-size: 0.95rem; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
.ds-sa__count { display: flex; flex-direction: column; align-items: flex-end; padding-right: 0.5rem; }
.ds-sa__count strong { font-size: 1.05rem; }
.ds-sa__count small { font-size: 0.7rem; color: #9fb0bc; }
.ds-sa__sheet { position: fixed; left: 0; right: 0; bottom: 0; z-index: 25; max-width: 34rem; margin: 0 auto; display: flex; flex-direction: column; gap: 0.95rem; padding: 0.6rem 1.25rem calc(env(safe-area-inset-bottom) + 1.6rem);
    border-radius: 1.9rem 1.9rem 0 0; background: rgb(15 24 32 / 0.985); backdrop-filter: blur(24px); -webkit-backdrop-filter: blur(24px);
    box-shadow: 0 -20px 50px rgb(0 0 0 / 0.45), inset 0 1px 0 rgb(255 255 255 / 0.08); animation: sa-up .38s cubic-bezier(.2,.9,.2,1); }
.ds-sa__sheet.is-bad { background: rgb(32 16 18 / 0.985); box-shadow: 0 -20px 50px rgb(0 0 0 / 0.45), inset 0 1px 0 rgb(255 107 94 / 0.25); }
.ds-sa__sheet.is-warn { background: rgb(34 26 12 / 0.985); }
.ds-sa__grab { align-self: center; width: 2.5rem; height: 0.3rem; border-radius: 3px; background: rgb(255 255 255 / 0.2); }
.ds-sa__hit { display: flex; align-items: center; gap: 0.85rem; }
.ds-sa__hit > span:nth-child(2) { flex: 1; min-width: 0; display: flex; flex-direction: column; gap: 0.15rem; }
.ds-sa__hit strong { font-size: 1.7rem; letter-spacing: -0.02em; line-height: 1.05; overflow-wrap: anywhere; }
.ds-sa__hit small { font-size: 0.82rem; color: #6fd6ad; }
.ds-sa__sheet.is-bad .ds-sa__hit small { color: #ff9d93; }
.ds-sa__sheet.is-warn .ds-sa__hit small { color: #f3c98a; }
.ds-sa__hit em { font-style: normal; padding: 0.3rem 0.7rem; border-radius: 999px; background: rgb(255 255 255 / 0.07); font-size: 0.75rem; font-weight: 600; color: #c9d5dc; }
.ds-sa__hit.is-shake { animation: sa-shake .45s ease-in-out .3s; }
.ds-sa__mark { display: grid; place-items: center; width: 3.1rem; height: 3.1rem; border-radius: 50%; flex: none; font-weight: 900; font-size: 1.4rem; }
.ds-sa__mark svg { width: 1.5rem; height: 1.5rem; }
.ds-sa__mark.is-ok { background: var(--sa-ok); color: #0a1219; animation: sa-pulse 1s ease-out; }
.ds-sa__mark.is-bad { background: var(--sa-bad); color: #fff; }
.ds-sa__mark.is-warn { background: var(--sa-warn); color: #0a1219; }
.ds-sa__msg { margin: 0; font-size: 0.95rem; line-height: 1.5; color: #e9cfcc; }
.ds-sa__who { display: flex; align-items: center; gap: 0.75rem; padding: 0.75rem 0.9rem; border-radius: 1.1rem; background: rgb(255 255 255 / 0.04); }
.ds-sa__who > span:first-child { display: grid; place-items: center; width: 2.25rem; height: 2.25rem; border-radius: 50%; flex: none; background: rgb(255 255 255 / 0.08); font-size: 0.8rem; font-weight: 700; }
.ds-sa__who > span:last-child { display: flex; flex-direction: column; min-width: 0; }
.ds-sa__who small { font-size: 0.8rem; color: var(--sa-muted); }
.ds-sa__seg { position: relative; display: grid; grid-template-columns: repeat(4, 1fr); padding: 4px; border-radius: 1rem; background: rgb(255 255 255 / 0.05); }
.ds-sa__segthumb { position: absolute; top: 4px; bottom: 4px; width: calc((100% - 8px) / 4); border-radius: 0.75rem; transition: left .28s cubic-bezier(.2,.9,.2,1), background .28s; background: var(--sa-ok); }
.ds-sa__segthumb.is-damaged { background: var(--sa-bad); }
.ds-sa__segthumb.is-wet { background: var(--sa-wet); }
.ds-sa__segthumb.is-open { background: var(--sa-warn); }
.ds-sa__seg button { position: relative; z-index: 1; display: flex; align-items: center; justify-content: center; gap: 0.35rem; height: 2.65rem; font-size: 0.8rem; font-weight: 700; color: #c9d5dc; transition: color .2s; }
.ds-sa__seg button.is-on { color: #0a1219; }
.ds-sa__seg i { width: 0.45rem; height: 0.45rem; border-radius: 50%; }
.ds-sa__seg i.is-good { background: var(--sa-ok); }
.ds-sa__seg i.is-damaged { background: var(--sa-bad); }
.ds-sa__seg i.is-wet { background: var(--sa-wet); }
.ds-sa__seg i.is-open { background: var(--sa-warn); }
.ds-sa__seg button.is-on i { background: #0a1219; }
.ds-sa__note-in { height: 2.9rem; padding: 0 1rem; border: 0; border-radius: 0.9rem; background: rgb(255 255 255 / 0.06); color: var(--sa-text); font-size: 0.95rem; box-shadow: inset 0 0 0 1px rgb(255 255 255 / 0.08); }
.ds-sa__photos { display: flex; flex-wrap: wrap; align-items: center; gap: 0.6rem; }
.ds-sa__shot img { width: 3.5rem; height: 3.5rem; border-radius: 0.9rem; object-fit: cover; box-shadow: inset 0 0 0 1px rgb(255 255 255 / 0.15); animation: sa-in .25s ease-out; }
.ds-sa__addphoto { flex: 1; min-width: 10rem; display: flex; align-items: center; justify-content: center; gap: 0.5rem; height: 3.5rem; border-radius: 1rem; background: rgb(255 255 255 / 0.06); box-shadow: inset 0 0 0 1px rgb(255 255 255 / 0.1); color: var(--sa-text); font-weight: 600; }
.ds-sa__addphoto svg { width: 1.25rem; height: 1.25rem; }
.ds-sa__err { width: 100%; margin: 0; font-size: 0.8rem; color: #ff9d93; }
.ds-sa__primary { height: 3.6rem; border-radius: 1.15rem; background: var(--sa-gold); color: #0a1219; font-size: 1.05rem; font-weight: 700; transition: transform .12s; }
.ds-sa__secondary { height: 3rem; border-radius: 1rem; background: rgb(255 255 255 / 0.06); color: var(--sa-text); font-size: 0.95rem; font-weight: 600; }
.ds-sa__primary:active, .ds-sa__secondary:active { transform: scale(.98); }
.ds-sa__sheet .fi-btn { height: 3.4rem; border-radius: 1.1rem; }
.ds-sa__done { align-items: stretch; text-align: center; }
.ds-sa__done h2 { margin: 0.5rem 0 0; font-size: 1.75rem; font-weight: 700; letter-spacing: -0.025em; }
.ds-sa__done > p { margin: 0; color: var(--sa-muted); }
.ds-sa__totals { display: grid; grid-template-columns: repeat(3, 1fr); margin-top: 0.75rem; border-radius: 1.4rem; background: var(--sa-glass); box-shadow: inset 0 0 0 1px var(--sa-line); }
.ds-sa__totals span { display: flex; flex-direction: column; gap: 0.15rem; padding: 1rem 0.4rem; }
.ds-sa__totals span + span { box-shadow: inset 1px 0 0 var(--sa-line); }
.ds-sa__totals strong { font-size: 1.5rem; }
.ds-sa__totals small { font-size: 0.75rem; color: var(--sa-muted); }
.ds-sa__done .ds-sa__note { text-align: left; }
.ds-sa__done .ds-sa__primary { margin-top: auto; }
@media (prefers-reduced-motion: reduce) { .ds-sa *, .ds-sa *::before { animation: none !important; transition: none !important; } }
/* scan app sign-in */
.ds-auth--scan .ds-auth-delivery__top h1 { max-width: 14ch; }
.ds-sa__waiting { padding: 0.2rem 0.6rem; border-radius: 999px; font-size: 0.72rem; font-weight: 700; color: var(--sa-gold); background: rgb(246 190 0 / 0.12); white-space: nowrap; }
.ds-sa__waiting.is-none { color: var(--sa-muted); background: rgb(255 255 255 / 0.05); }
.ds-sa__choice.is-finished { opacity: 0.5; }
.ds-sa__choice.is-finished .ds-sa__ring .is-fill { stroke: var(--sa-ok); }
.ds-sa__more { align-self: center; padding: 0.5rem 1rem; border-radius: 999px; font-size: 0.85rem; font-weight: 600; color: var(--sa-muted); text-decoration: underline; }

/* ------------------------------------------------------------------ Driver app (delivery home) */
.fi-panel-delivery .fi-main:has(.ds-dr) { padding: 0 !important; max-width: none !important; }
.fi-panel-delivery .fi-page:has(.ds-dr) .fi-header { display: none; }
.ds-sa__avatar.is-green { background: linear-gradient(135deg, #34c38f, #1f9a6c); }
.ds-sa__ring.is-mid { width: 6rem; height: 6rem; }
.ds-sa__ring.is-mid > span strong { font-size: 1.5rem; }
.ds-sa__ring.is-mid > span small { font-size: 0.6rem; text-align: center; max-width: 4.5rem; line-height: 1.2; }
.ds-sa__ring .is-fill.is-green { stroke: var(--sa-ok); }
.ds-sa__today dd.is-ok { color: #6fd6ad; }
.ds-sa__today dd.is-warn { color: var(--sa-warn); }
.ds-dr__scanbtn { display: flex; align-items: center; justify-content: center; gap: 0.6rem; height: 4rem; border-radius: 1.4rem; font-size: 1.1rem; font-weight: 800; box-shadow: 0 14px 34px rgb(246 190 0 / 0.22); }
.ds-dr__scanbtn svg { width: 1.5rem; height: 1.5rem; }
.ds-dr__labelrow { display: flex; justify-content: space-between; align-items: baseline; margin-bottom: -0.6rem; }
.ds-dr__labelrow .ds-sa__label { margin: 0; }
.ds-dr__labelrow button { color: var(--sa-gold); font-size: 0.82rem; font-weight: 700; }
.ds-sa__list.is-warn { box-shadow: inset 0 0 0 1px rgb(240 169 59 / 0.35); }
.ds-sa__list.is-warn .ds-sa__rowtext strong { color: #f3c98a; }
.ds-dr__done { cursor: default; }
.ds-dr__thumb { width: 2.6rem; height: 2.6rem; border-radius: 0.7rem; object-fit: cover; flex: none; }
.ds-dr__undo { padding: 0.45rem 0.7rem; border-radius: 0.7rem; background: rgb(255 255 255 / 0.08); color: var(--sa-text); font-size: 0.75rem; font-weight: 700; white-space: nowrap; }
.ds-dr__office { font-size: 0.72rem; color: var(--sa-muted); white-space: nowrap; }
.ds-dr__crew { display: flex; flex-direction: column; gap: 0.5rem; padding: 0.75rem 0.9rem; border-radius: 1.1rem; background: rgb(255 255 255 / 0.035); font-size: 0.82rem; color: #a9b8c2; }
.ds-dr__crew span { display: flex; align-items: center; gap: 0.6rem; }
.ds-dr__crew i { display: grid; place-items: center; width: 1.9rem; height: 1.9rem; border-radius: 50%; background: rgb(255 255 255 / 0.08); font-style: normal; font-weight: 700; font-size: 0.7rem; color: var(--sa-text); }
.ds-dr__celebrate { display: flex; flex-direction: column; align-items: center; gap: 0.5rem; text-align: center; padding: 1rem 0; }
.ds-dr__celebrate strong { font-size: 1.5rem; letter-spacing: -0.02em; }
.ds-dr__celebrate p { margin: 0; color: var(--sa-muted); }
.ds-sa__empty { display: flex; flex-direction: column; align-items: center; gap: 0.6rem; padding: 3rem 1rem; text-align: center; border-radius: 1.6rem; background: var(--sa-glass); box-shadow: inset 0 0 0 1px var(--sa-line); }
.ds-sa__empty-icon { display: grid; place-items: center; width: 3.5rem; height: 3.5rem; border-radius: 1.1rem; background: rgb(246 190 0 / 0.1); color: var(--sa-gold); }
.ds-sa__empty-icon svg { width: 1.6rem; height: 1.6rem; }
.ds-sa__empty strong { font-size: 1.2rem; }
.ds-sa__empty p { margin: 0; color: var(--sa-muted); font-size: 0.9rem; line-height: 1.5; }
.ds-dr__listhead { display: flex; align-items: center; gap: 0.7rem; }
.ds-dr__listhead strong { flex: 1; font-size: 1.6rem; font-weight: 700; letter-spacing: -0.025em; }
.ds-dr__scanmini { display: grid; place-items: center; width: 2.75rem; height: 2.75rem; border-radius: 0.9rem; background: var(--sa-gold); color: #0a1219; }
.ds-dr__scanmini svg { width: 1.25rem; height: 1.25rem; }
.ds-dr__search { display: flex; align-items: center; gap: 0.6rem; height: 3rem; padding: 0 0.9rem; border-radius: 1rem; background: rgb(255 255 255 / 0.05); box-shadow: inset 0 0 0 1px var(--sa-line); color: var(--sa-muted); }
.ds-dr__search svg { width: 1.1rem; height: 1.1rem; flex: none; }
.ds-dr__search input { flex: 1; min-width: 0; border: 0; outline: 0; background: transparent; color: var(--sa-text); font-size: 1rem; }
.ds-dr__search input::-webkit-search-cancel-button { filter: invert(1); }
.ds-sa__seg.is-3 { grid-template-columns: repeat(3, 1fr); }
.ds-sa__seg.is-3 .ds-sa__segthumb { width: calc((100% - 8px) / 3); }
.ds-sa__segthumb.is-light { background: var(--sa-text); }
.ds-sa__seg.is-3 button { font-size: 0.74rem; }
.ds-dr__rows { display: flex; flex-direction: column; gap: 0.6rem; }
.ds-dr__card { display: flex; align-items: center; gap: 0.75rem; padding: 0.85rem 1rem; border-radius: 1.25rem; background: var(--sa-glass); box-shadow: inset 0 0 0 1px var(--sa-line); animation: sa-in .3s ease-out both; }
.ds-dr__cardmain { flex: 1; min-width: 0; display: flex; flex-direction: column; gap: 0.15rem; text-align: left; color: inherit; }
.ds-dr__cardtop { display: flex; align-items: baseline; gap: 0.5rem; }
.ds-dr__cardtop strong { font-size: 1rem; }
.ds-dr__cardtop em { font-style: normal; font-size: 0.7rem; font-weight: 700; padding: 0.1rem 0.5rem; border-radius: 999px; color: #c9d5dc; background: rgb(255 255 255 / 0.07); }
.ds-dr__cardtop em.is-ok { color: #6fd6ad; background: rgb(52 195 143 / 0.14); }
.ds-dr__cardtop em.is-warn { color: #f3c98a; background: rgb(240 169 59 / 0.14); }
.ds-dr__name { font-size: 0.9rem; }
.ds-dr__cardmain small { font-size: 0.75rem; color: var(--sa-muted); overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.ds-dr__call { display: grid; place-items: center; width: 2.5rem; height: 2.5rem; border-radius: 50%; flex: none; background: rgb(52 195 143 / 0.14); color: var(--sa-ok); }
.ds-dr__call svg { width: 1.1rem; height: 1.1rem; }
.ds-dr__toast { position: fixed; top: calc(env(safe-area-inset-top) + 5.5rem); left: 1rem; right: 1rem; z-index: 26; max-width: 32rem; margin: 0 auto; display: flex; align-items: center; gap: 0.75rem; padding: 0.75rem 0.75rem 0.75rem 0.9rem; border-radius: 1.25rem;
    background: rgb(15 43 35 / 0.96); backdrop-filter: blur(18px); box-shadow: 0 16px 40px rgb(0 0 0 / 0.4), inset 0 0 0 1px rgb(52 195 143 / 0.4); animation: dr-toast .35s cubic-bezier(.2,.9,.2,1); }
@keyframes dr-toast { from { transform: translateY(-140%); } to { transform: none; } }
@keyframes dr-count { from { stroke-dashoffset: 0; } to { stroke-dashoffset: 113; } }
.ds-dr__toast .ds-sa__mark { width: 2.2rem; height: 2.2rem; }
.ds-dr__toast .ds-sa__mark svg { width: 1.1rem; height: 1.1rem; }
.ds-dr__toast > span:nth-child(2) { flex: 1; display: flex; flex-direction: column; }
.ds-dr__toast small { font-size: 0.75rem; color: #9fd8c0; }
.ds-dr__toast button { display: flex; align-items: center; gap: 0.45rem; height: 2.5rem; padding: 0 0.85rem 0 0.6rem; border-radius: 0.8rem; background: rgb(255 255 255 / 0.1); color: var(--sa-text); font-weight: 700; }
.ds-dr__toast button svg { width: 1.35rem; height: 1.35rem; transform: rotate(-90deg); }
.ds-dr__toast circle { fill: none; stroke-width: 4; }
.ds-dr__toast .is-track { stroke: rgb(255 255 255 / 0.15); }
.ds-dr__toast .is-fill { stroke: var(--sa-gold); stroke-dasharray: 113; animation: dr-count 15s linear forwards; }
.ds-dr__tags { display: flex; align-items: center; gap: 0.6rem; }
.ds-dr__ontruck { padding: 0.25rem 0.65rem; border-radius: 999px; background: rgb(52 195 143 / 0.14); color: #6fd6ad; font-size: 0.75rem; font-weight: 700; }
.ds-dr__tags strong { font-size: 0.95rem; color: #c9d5dc; }
.ds-dr__tags em { margin-left: auto; font-style: normal; padding: 0.25rem 0.65rem; border-radius: 999px; background: rgb(255 255 255 / 0.07); font-size: 0.75rem; font-weight: 600; color: #c9d5dc; }
.ds-dr__receiver { display: flex; flex-direction: column; gap: 0.25rem; }
.ds-dr__receiver strong { font-size: 1.6rem; letter-spacing: -0.02em; line-height: 1.1; }
.ds-dr__receiver span { font-size: 0.9rem; color: #a9b8c2; line-height: 1.45; }
.ds-dr__two { display: grid; grid-template-columns: repeat(auto-fit, minmax(0, 1fr)); gap: 0.5rem; }
.ds-dr__two a { display: flex; align-items: center; justify-content: center; gap: 0.5rem; height: 3rem; border-radius: 0.9rem; background: rgb(255 255 255 / 0.06); color: var(--sa-text); font-weight: 600; font-size: 0.9rem; }
.ds-dr__two svg { width: 1.1rem; height: 1.1rem; }
.ds-dr__meta { font-size: 0.8rem; color: var(--sa-muted); }
.ds-dr__prev { font-size: 0.8rem; color: #f3c98a; }
.ds-sa__primary.is-green { background: var(--sa-ok); }
.ds-sa__primary.is-amber { background: var(--sa-warn); }
.ds-sa__primary.is-off { background: rgb(255 255 255 / 0.08); color: var(--sa-muted); }
.ds-dr__link { height: 2.6rem; color: var(--sa-muted); font-weight: 600; }
.ds-dr__sheethead { display: flex; flex-direction: column; gap: 0.25rem; }
.ds-dr__sheethead small { font-size: 0.8rem; color: var(--sa-muted); }
.ds-dr__sheethead.is-warn small { color: #c9b08a; }
.ds-dr__sheethead strong { font-size: 1.45rem; letter-spacing: -0.02em; }
.ds-dr__sheethead > span { font-size: 0.88rem; color: #a9b8c2; }
.ds-dr__grid { display: grid; grid-template-columns: repeat(3, 1fr); gap: 0.6rem; }
.ds-dr__proof { position: relative; aspect-ratio: 1; border-radius: 1.1rem; overflow: hidden; animation: sa-in .25s ease-out; }
.ds-dr__proof img { width: 100%; height: 100%; object-fit: cover; }
.ds-dr__proof b { position: absolute; left: 0.45rem; bottom: 0.45rem; padding: 0.05rem 0.5rem; border-radius: 999px; background: rgb(10 18 25 / 0.75); font-size: 0.7rem; }
.ds-dr__proof button { position: absolute; right: 0.35rem; top: 0.35rem; width: 1.6rem; height: 1.6rem; border-radius: 50%; background: rgb(10 18 25 / 0.7); color: #fff; font-size: 0.7rem; }
.ds-dr__proof.is-small { width: 3.5rem; height: 3.5rem; aspect-ratio: auto; border-radius: 0.9rem; }
/* Board 68: bigger proof photos (2 a row), tap to open full screen */
.ds-dr__grid.is-big { grid-template-columns: repeat(2, 1fr); }
.ds-dr__grid.is-big .ds-dr__proof, .ds-dr__grid.is-big .ds-dr__add { aspect-ratio: 4 / 3; }
.ds-dr__proof img { cursor: zoom-in; }
.ds-dr__proof em { position: absolute; right: 0.45rem; bottom: 0.45rem; padding: 0.15rem 0.55rem; border-radius: 999px; background: rgb(10 18 25 / 0.75); color: #fff; font-size: 0.72rem; font-style: normal; font-weight: 700; cursor: pointer; }
.ds-dr__proof.is-small img { cursor: zoom-in; }
.ds-dr__other { display: flex; align-items: center; gap: 0.5rem; padding: 0.65rem 0.75rem; border-radius: 1rem; background: rgb(255 196 61 / 0.14); box-shadow: inset 0 0 0 1px rgb(255 196 61 / 0.45); animation: sa-in .2s ease-out; }
.ds-dr__other > span { flex: 1; display: flex; flex-direction: column; gap: 0.1rem; min-width: 0; }
.ds-dr__other b { font-size: 0.85rem; color: #ffd27a; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.ds-dr__other small { font-size: 0.75rem; color: var(--sa-text); opacity: 0.8; }
.ds-dr__other button { padding: 0.45rem 0.8rem; border-radius: 999px; background: #ffc43d; color: #0a1219; font-weight: 800; font-size: 0.8rem; }
.ds-dr__other button.is-x { padding: 0; width: 2rem; height: 2rem; background: rgb(255 255 255 / 0.1); color: #fff; }
.ds-snap .ds-sa__shot { cursor: zoom-in; }
.ds-dr__add { aspect-ratio: 1; border-radius: 1.1rem; display: flex; flex-direction: column; align-items: center; justify-content: center; gap: 0.35rem; background: rgb(255 255 255 / 0.05); box-shadow: inset 0 0 0 1.5px rgb(255 255 255 / 0.18); color: var(--sa-text); font-size: 0.8rem; font-weight: 600; }
.ds-dr__add svg { width: 1.6rem; height: 1.6rem; }
.ds-dr__chips { display: flex; flex-wrap: wrap; gap: 0.45rem; }
.ds-dr__chips button { height: 2.35rem; padding: 0 0.85rem; border-radius: 999px; background: rgb(255 255 255 / 0.07); color: var(--sa-text); font-size: 0.8rem; font-weight: 700; transition: background .2s, color .2s; }
.ds-dr__chips button.is-on { background: var(--sa-warn); color: #0a1219; }
.ds-sa__sheet.is-warn .ds-sa__note-in { background: rgb(255 255 255 / 0.06); }
.ds-sa.ds-dr { z-index: 32; }

/* ===================================================================== AI helpers */
.ds-ai {
    --ai-surf: #fff; --ai-raised: #f6f8fa; --ai-line: #e8edf1; --ai-text: #0e2433; --ai-muted: #5b6b78;
    --ai-violet: #6c55d9; --ai-violet-soft: #f2efff; --ai-violet-text: #3f3380;
    --ai-ok: #17895e; --ai-ok-soft: #e5f6ee; --ai-bad: #c2382f; --ai-bad-soft: #fde8e6; --ai-warn: #a76400; --ai-warn-soft: #fff2d9;
    --ai-blue: #1f6fa5; --ai-blue-soft: #e5f1fa; --ai-gold: #d4a72c;
    display: flex; flex-direction: column; gap: 1rem; color: var(--ai-text);
}
.dark .ds-ai {
    --ai-surf: #142430; --ai-raised: #1a2d3b; --ai-line: rgb(255 255 255 / 0.08); --ai-text: #e9eff3; --ai-muted: #93a6b4;
    --ai-violet-soft: rgb(108 85 217 / 0.18); --ai-violet-text: #cdc3ff;
    --ai-ok-soft: rgb(23 137 94 / 0.2); --ai-bad-soft: rgb(194 56 47 / 0.2); --ai-warn-soft: rgb(167 100 0 / 0.22); --ai-blue-soft: rgb(31 111 165 / 0.22);
    --ai-ok: #4fd09d; --ai-bad: #ff8a7e; --ai-warn: #f3c06b; --ai-blue: #8cc4ff;
}
.ds-ai__card { background: var(--ai-surf); border-radius: 1rem; box-shadow: 0 0 0 1px var(--ai-line); padding: 1rem 1.1rem; display: flex; flex-direction: column; gap: 0.8rem; min-width: 0; }
.ds-ai__card-head { display: flex; align-items: center; justify-content: space-between; gap: 0.75rem; flex-wrap: wrap; }
.ds-ai__card-head b { font-size: 1rem; }
.ds-ai__bar { display: flex; align-items: center; justify-content: space-between; gap: 0.75rem; flex-wrap: wrap; }
.ds-ai__seg { display: inline-flex; flex-wrap: wrap; gap: 0.3rem; align-items: center; }
.ds-ai__seg button { height: 2.1rem; padding: 0 0.85rem; border-radius: 0.65rem; font-size: 0.85rem; font-weight: 700; color: var(--ai-text); background: var(--ai-surf); box-shadow: inset 0 0 0 1px var(--ai-line); }
.ds-ai__seg.is-small button { height: 1.85rem; padding: 0 0.65rem; font-size: 0.78rem; background: var(--ai-raised); box-shadow: none; }
.ds-ai__seg button.is-on { background: var(--ds-navy); color: #fff; box-shadow: none; }
.dark .ds-ai__seg button.is-on { background: #e9eff3; color: #0b1620; }
.ds-ai__seg button i { font-style: normal; margin-left: 0.3rem; padding: 0 0.4rem; border-radius: 999px; background: #f0a93b; color: #fff; font-size: 0.72rem; }
.ds-ai__stats { display: grid; grid-template-columns: repeat(auto-fit, minmax(10rem, 1fr)); gap: 0.75rem; }
.ds-ai__stats > div { background: var(--ai-surf); border-radius: 1rem; box-shadow: 0 0 0 1px var(--ai-line); padding: 0.85rem 1rem; display: flex; flex-direction: column; gap: 0.15rem; }
.ds-ai__stats.is-small > div { background: var(--ai-raised); box-shadow: none; }
.ds-ai__stats small { font-size: 0.8rem; color: var(--ai-muted); }
.ds-ai__stats b { font-size: 1.6rem; font-weight: 900; letter-spacing: -0.02em; font-variant-numeric: tabular-nums; }
.ds-ai__stats b span { font-size: 0.9rem; font-weight: 600; color: var(--ai-muted); }
.ds-ai__stats em { font-style: normal; font-size: 0.75rem; color: var(--ai-muted); }
.ds-ai .is-red { color: var(--ai-bad); } .ds-ai .is-amber { color: var(--ai-warn); } .ds-ai .is-green { color: var(--ai-ok); }
.ds-ai__split { display: grid; grid-template-columns: minmax(0, 1fr) 24rem; gap: 1rem; align-items: start; }
.ds-ai__split.is-even { grid-template-columns: repeat(auto-fit, minmax(22rem, 1fr)); }
@media (max-width: 1100px) { .ds-ai__split { grid-template-columns: 1fr; } }
.ds-ai__list { padding: 0; gap: 0; overflow: hidden; }
.ds-ai__list > .ds-ai__card-head { padding: 0.8rem 1rem; border-bottom: 1px solid var(--ai-line); }
.ds-ai__row { width: 100%; display: flex; align-items: center; gap: 0.8rem; padding: 0.7rem 1rem; text-align: left; border-top: 1px solid var(--ai-line); background: var(--ai-surf); color: inherit; }
.ds-ai__row:first-of-type { border-top: 0; }
.ds-ai__row:hover { background: var(--ai-raised); }
.ds-ai__row.is-sel { background: var(--ai-warn-soft); box-shadow: inset 3px 0 0 var(--ai-gold); }
.ds-ai__row img { width: 4.2rem; height: 3.2rem; border-radius: 0.55rem; object-fit: cover; flex: none; background: var(--ai-raised); }
.ds-ai__row-main { flex: 1; min-width: 0; display: flex; flex-direction: column; gap: 0.15rem; font-size: 0.85rem; }
.ds-ai__row-main b { font-size: 0.95rem; }
.ds-ai__row-main small { font-size: 0.75rem; color: var(--ai-muted); }
.ds-ai__tag { display: inline-block; font-style: normal; padding: 0.1rem 0.5rem; border-radius: 999px; font-size: 0.72rem; font-weight: 800; background: var(--ai-raised); color: var(--ai-muted); }
.ds-ai__tag.is-damaged, .ds-ai__tag.is-no_box { background: var(--ai-bad-soft); color: var(--ai-bad); }
.ds-ai__tag.is-wet { background: var(--ai-blue-soft); color: var(--ai-blue); }
.ds-ai__tag.is-open { background: var(--ai-warn-soft); color: var(--ai-warn); }
.ds-ai__tag.is-blurry { background: var(--ai-violet-soft); color: var(--ai-violet-text); }
.ds-ai__tag.is-ok { background: var(--ai-ok-soft); color: var(--ai-ok); }
.ds-ai__state { flex: none; padding: 0.15rem 0.6rem; border-radius: 999px; font-size: 0.75rem; font-weight: 700; background: var(--ai-raised); color: var(--ai-muted); }
.ds-ai__state.is-damaged, .ds-ai__state.is-removed { background: var(--ai-bad-soft); color: var(--ai-bad); }
.ds-ai__state.is-fine, .ds-ai__state.is-texted, .ds-ai__state.is-ok { background: var(--ai-ok-soft); color: var(--ai-ok); }
.ds-ai__state.is-open { background: var(--ai-warn-soft); color: var(--ai-warn); }
.ds-ai__empty { padding: 1.5rem 1rem; color: var(--ai-muted); text-align: center; margin: 0; }
.ds-ai__detail { position: sticky; top: 5rem; }
.ds-ai__photo { position: relative; display: block; border-radius: 0.8rem; overflow: hidden; background: var(--ai-raised); }
.ds-ai__photo img { width: 100%; max-height: 18rem; object-fit: contain; display: block; }
.ds-ai__photo span { position: absolute; left: 0.6rem; top: 0.6rem; padding: 0.15rem 0.55rem; border-radius: 999px; background: rgb(14 36 51 / 0.75); color: #fff; font-size: 0.75rem; font-weight: 700; }
.ds-ai__detail-head { display: flex; align-items: baseline; justify-content: space-between; gap: 0.5rem; }
.ds-ai__detail-head b { font-size: 1.15rem; } .ds-ai__detail-head small { color: var(--ai-muted); font-size: 0.8rem; }
.ds-ai__said { display: flex; gap: 0.7rem; padding: 0.8rem 0.9rem; border-radius: 0.8rem; background: var(--ai-violet-soft); color: var(--ai-violet-text); font-size: 0.9rem; line-height: 1.5; }
.ds-ai__said > span:last-child { display: flex; flex-direction: column; gap: 0.35rem; flex: 1; min-width: 0; }
.ds-ai__said small { font-size: 0.85rem; opacity: 0.9; }
.ds-ai__badge { width: 1.7rem; height: 1.7rem; flex: none; border-radius: 0.5rem; background: var(--ai-violet); color: #fff; display: grid; place-items: center; font-size: 0.7rem; font-weight: 900; }
.ds-ai__two { display: flex; flex-wrap: wrap; gap: 0.5rem; align-items: center; }
.ds-ai__two > * { flex: 1 1 auto; }
.ds-ai__done { margin: 0; padding: 0.7rem 0.85rem; border-radius: 0.7rem; font-size: 0.85rem; font-weight: 600; }
.ds-ai__done.is-damaged { background: var(--ai-bad-soft); color: var(--ai-bad); }
.ds-ai__done.is-fine { background: var(--ai-ok-soft); color: var(--ai-ok); }
.ds-ai__link { color: var(--ai-violet); font-weight: 700; font-size: 0.8rem; margin-left: 0.4rem; text-decoration: none; }
.dark .ds-ai__link { color: #b9a8ff; }
.ds-ai__err { margin: 0; padding: 0.6rem 0.8rem; border-radius: 0.6rem; background: var(--ai-bad-soft, #fde8e6); color: var(--ai-bad, #b3261e); font-size: 0.85rem; }
.ds-ai__test { margin: 0; padding: 0.6rem 0.8rem; border-radius: 0.6rem; font-size: 0.9rem; font-weight: 600; }
.ds-ai__test.is-ok { background: var(--ai-ok-soft); color: var(--ai-ok); }
.ds-ai__test.is-bad { background: var(--ai-bad-soft); color: var(--ai-bad); }
.ds-ai__paused { display: flex; gap: 0.6rem; align-items: center; padding: 0.7rem 0.9rem; border-radius: 0.8rem; background: var(--ai-warn-soft); color: var(--ai-warn); font-size: 0.9rem; }
.ds-ai__paused b { padding: 0.1rem 0.5rem; border-radius: 999px; background: #f0a93b; color: #fff; font-size: 0.75rem; }
.ds-ai__pill { padding: 0.15rem 0.6rem; border-radius: 999px; font-size: 0.75rem !important; font-weight: 700; }
.ds-ai__pill.is-ok { background: var(--ai-ok-soft); color: var(--ai-ok) !important; }
.ds-ai__pill.is-off { background: var(--ai-warn-soft); color: var(--ai-warn) !important; }
/* settings */
.ds-ai-set { gap: 1rem; }
.ds-ai-set__steps { margin: 0; padding-left: 1.2rem; display: flex; flex-direction: column; gap: 0.25rem; font-size: 0.9rem; }
.ds-ai-set__steps a, .ds-ai-set__notes a { color: var(--ai-violet); font-weight: 700; }
.ds-ai-set__key { display: flex; gap: 0.5rem; flex-wrap: wrap; }
.ds-ai-set__key input { flex: 1 1 18rem; min-width: 0; height: 2.6rem; padding: 0 0.8rem; border-radius: 0.6rem; border: 0; box-shadow: inset 0 0 0 1px var(--ai-line); background: var(--ai-surf); color: var(--ai-text); font-family: ui-monospace, monospace; }
.ds-ai-set__feat { display: grid; grid-template-columns: auto 1fr auto; gap: 0.8rem; align-items: start; padding: 0.75rem 0; border-top: 1px solid var(--ai-line); cursor: pointer; }
.ds-ai-set__feat input { margin-top: 0.25rem; }
.ds-ai-set__feat > span:nth-child(2) { display: flex; flex-direction: column; gap: 0.15rem; }
.ds-ai-set__feat small { font-size: 0.85rem; color: var(--ai-muted); }
.ds-ai-set__feat em { font-style: normal; font-size: 0.75rem; font-weight: 700; color: var(--ai-violet); }
.ds-ai-set__use { display: flex; flex-direction: column; align-items: flex-end; font-variant-numeric: tabular-nums; }
.ds-ai-set__use small { font-size: 0.75rem; color: var(--ai-muted); }
.ds-ai-set__save { display: flex; justify-content: flex-end; }
.ds-ai-set__spend { display: flex; flex-direction: column; gap: 0.4rem; }
.ds-ai-set__spend i { display: block; height: 0.5rem; border-radius: 999px; background: var(--ai-raised); overflow: hidden; }
.ds-ai-set__spend s { display: block; height: 100%; background: var(--ai-ok); border-radius: 999px; text-decoration: none; }
.ds-ai-set__spend s.is-bad { background: var(--ai-bad); }
.ds-ai-set__notes { margin: 0; padding-left: 1.2rem; display: flex; flex-direction: column; gap: 0.3rem; font-size: 0.9rem; }
.ds-ai-set code, .ds-ai-set__steps code { font-size: 0.85em; padding: 0.05rem 0.3rem; border-radius: 0.3rem; background: var(--ai-raised); }
/* ask */
.ds-ai__chat { padding: 0; gap: 0; min-height: 34rem; }
.ds-ai__msgs { flex: 1; max-height: 60vh; min-height: 22rem; overflow: auto; padding: 1.2rem 1.4rem; display: flex; flex-direction: column; gap: 0.8rem; }
.ds-ai__hello { margin: auto; text-align: center; display: flex; flex-direction: column; gap: 0.3rem; color: var(--ai-muted); }
.ds-ai__hello b { font-size: 1.1rem; color: var(--ai-text); }
.ds-ai__msg { align-self: flex-start; max-width: 46rem; padding: 0.7rem 0.95rem; border-radius: 1rem 1rem 1rem 0.25rem; background: var(--ai-raised); font-size: 0.95rem; line-height: 1.55; }
.ds-ai__msg.is-me { align-self: flex-end; background: var(--ds-navy); color: #fff; border-radius: 1rem 1rem 0.25rem 1rem; }
.ds-ai__typing { align-self: flex-start; align-items: center; gap: 0.3rem; padding: 0.6rem 0.9rem; border-radius: 1rem; background: var(--ai-violet-soft); color: var(--ai-violet-text); font-size: 0.85rem; }
.ds-ai__typing i { width: 0.4rem; height: 0.4rem; border-radius: 50%; background: var(--ai-violet); animation: ds-ai-dot 1s infinite; }
.ds-ai__typing i:nth-child(2) { animation-delay: 0.15s; } .ds-ai__typing i:nth-child(3) { animation-delay: 0.3s; }
.ds-ai__typing span { margin-left: 0.3rem; }
@keyframes ds-ai-dot { 0%, 80%, 100% { opacity: 0.25; } 40% { opacity: 1; } }
.ds-ai__ask { border-top: 1px solid var(--ai-line); padding: 0.8rem 1rem 1rem; display: flex; flex-direction: column; gap: 0.6rem; }
.ds-ai__chips { display: flex; flex-wrap: wrap; gap: 0.35rem; }
.ds-ai__chips button { height: 1.9rem; padding: 0 0.75rem; border-radius: 999px; background: var(--ai-violet-soft); color: var(--ai-violet-text); font-size: 0.8rem; font-weight: 700; }
.ds-ai__chips button.is-plain { background: var(--ai-raised); color: var(--ai-muted); }
.ds-ai__askrow { display: flex; gap: 0.5rem; }
.ds-ai__askrow input, .ds-ai__text, .ds-ai__select { flex: 1; min-width: 0; height: 2.75rem; padding: 0 0.9rem; border-radius: 0.7rem; border: 0; box-shadow: inset 0 0 0 1px var(--ai-line); background: var(--ai-surf); color: var(--ai-text); font-size: 0.95rem; }
.ds-ai__text { height: auto; padding: 0.7rem 0.9rem; line-height: 1.5; resize: vertical; }
.ds-ai__select { flex: 0 1 14rem; height: 2.2rem; }
/* manifest */
.ds-ai__upload { max-width: 44rem; }
.ds-ai__upload select { height: 2.6rem; border-radius: 0.6rem; border: 0; box-shadow: inset 0 0 0 1px var(--ai-line); background: var(--ai-surf); color: var(--ai-text); padding: 0 0.7rem; }
.ds-ai__drop { display: flex; flex-direction: column; align-items: center; gap: 0.3rem; padding: 1.6rem 1rem; border-radius: 0.9rem; background: var(--ai-raised); box-shadow: inset 0 0 0 1.5px dashed var(--ai-line); border: 1.5px dashed #c9d3db; cursor: pointer; text-align: center; }
.ds-ai__drop input { max-width: 100%; font-size: 0.85rem; }
.ds-ai__drop small { color: var(--ai-muted); }
.ds-ai__table { overflow: auto; max-height: 62vh; border-radius: 0.7rem; box-shadow: 0 0 0 1px var(--ai-line); }
.ds-ai__tr { display: grid; grid-template-columns: 2rem 7rem minmax(10rem, 1.2fr) minmax(14rem, 2fr) 8rem 5rem minmax(12rem, 1.4fr); gap: 0.6rem; align-items: start; padding: 0.55rem 0.8rem; border-top: 1px solid var(--ai-line); font-size: 0.83rem; min-width: 64rem; }
.ds-ai__tr.is-head { position: sticky; top: 0; z-index: 1; background: var(--ai-raised); font-size: 0.75rem; font-weight: 700; color: var(--ai-muted); border-top: 0; }
.ds-ai__tr small { display: block; color: var(--ai-muted); font-size: 0.73rem; }
.ds-ai__tr.is-off { opacity: 0.55; }
.ds-ai__tr.is-warn { background: var(--ai-warn-soft); }
.ds-ai__notes { display: flex; flex-direction: column; gap: 0.2rem; align-items: flex-start; }
.ds-ai__notes .ds-ai__tag { white-space: normal; }
.ds-ai__foot { display: flex; align-items: center; gap: 0.6rem; flex-wrap: wrap; }
.ds-ai__foot > span { flex: 1 1 20rem; font-size: 0.85rem; color: var(--ai-muted); }
/* risky */
.ds-ai__score { width: 3rem; height: 3rem; flex: none; border-radius: 0.8rem; display: grid; place-items: center; font-weight: 900; font-size: 0.9rem; background: var(--ai-warn-soft); color: var(--ai-warn); }
.ds-ai__score.is-high { background: var(--ai-bad-soft); color: var(--ai-bad); }
.ds-ai__why { margin: 0; padding-left: 1.1rem; display: flex; flex-direction: column; gap: 0.2rem; font-size: 0.88rem; }
.ds-ai__label { font-size: 0.85rem; }
.ds-ai__btn { display: inline-flex; align-items: center; justify-content: center; height: 2.25rem; padding: 0 0.9rem; border-radius: 0.55rem; font-weight: 700; font-size: 0.875rem; text-decoration: none; }
.ds-ai__btn.is-green { background: var(--ai-ok); color: #fff; }
/* alerts */
.ds-ai__alert { display: flex; gap: 0.85rem; align-items: flex-start; padding: 0.9rem 0.2rem; border-top: 1px solid var(--ai-line); }
.ds-ai__alert:first-child { border-top: 0; }
.ds-ai__alert-ic { width: 2.5rem; height: 2.5rem; flex: none; border-radius: 0.75rem; display: grid; place-items: center; font-size: 1.1rem; background: var(--ai-blue-soft); }
.ds-ai__alert.is-high .ds-ai__alert-ic { background: var(--ai-bad-soft); }
.ds-ai__alert.is-mid .ds-ai__alert-ic { background: var(--ai-warn-soft); }
.ds-ai__alert-act { display: flex; flex-direction: column; gap: 0.35rem; align-items: stretch; width: 9rem; flex: none; }
.ds-ai__alert-act small { color: var(--ai-muted); font-size: 0.75rem; text-align: center; }
/* insights */
.ds-ai__bars { display: flex; align-items: flex-end; gap: 0.35rem; height: 13rem; padding-top: 0.5rem; overflow-x: auto; }
.ds-ai__barcol { flex: 1 0 2.4rem; display: flex; flex-direction: column; align-items: center; justify-content: flex-end; gap: 0.3rem; height: 100%; }
.ds-ai__barcol em { font-style: normal; font-size: 0.68rem; font-weight: 700; color: var(--ai-muted); font-variant-numeric: tabular-nums; }
.ds-ai__barcol i { position: relative; display: block; width: 1.3rem; border-radius: 0.3rem 0.3rem 0 0; min-height: 2px; }
.ds-ai__barcol i.is-past { background: #c9d3db; }
.dark .ds-ai__barcol i.is-past { background: #3a4f5f; }
.ds-ai__barcol i.is-next { background: #e9b730; }
.ds-ai__barcol i s { position: absolute; left: -0.25rem; right: -0.25rem; height: 2px; background: var(--ai-text); opacity: 0.55; }
.ds-ai__barcol small { font-size: 0.66rem; color: var(--ai-muted); white-space: nowrap; }
/* driver app + scan app */
.ds-dr__risk { display: flex; flex-direction: column; gap: 0.2rem; padding: 0.7rem 0.85rem; border-radius: 0.9rem; background: rgb(240 169 59 / 0.14); box-shadow: inset 0 0 0 1px rgb(240 169 59 / 0.4); color: #f3c98a; font-size: 0.82rem; line-height: 1.45; }
.ds-dr__risk b { color: #ffd28f; font-size: 0.85rem; }
.ds-dr__voice { display: flex; align-items: center; gap: 0.8rem; padding: 0.6rem 0.7rem; border-radius: 1rem; background: rgb(108 85 217 / 0.16); }
.ds-dr__voice button { width: 3.2rem; height: 3.2rem; flex: none; border-radius: 50%; display: grid; place-items: center; background: #8b78ff; color: #fff; }
.ds-dr__voice button.is-on { background: #ff6b5e; animation: ds-ai-pulse 1s infinite; }
.ds-dr__voice button svg { width: 1.5rem; height: 1.5rem; }
.ds-dr__voice > span { display: flex; flex-direction: column; gap: 0.1rem; min-width: 0; }
.ds-dr__voice b { font-size: 0.9rem; } .ds-dr__voice small { font-size: 0.75rem; color: #c9c0ff; }
@keyframes ds-ai-pulse { 0% { box-shadow: 0 0 0 0 rgb(255 107 94 / 0.55); } 100% { box-shadow: 0 0 0 16px rgb(255 107 94 / 0); } }
.ds-sa__aiflag { position: relative; z-index: 6; display: flex; align-items: center; flex-wrap: wrap; gap: 0.6rem; margin: 0 0 0.6rem; padding: 0.7rem 0.8rem; border-radius: 1rem; background: rgb(108 85 217 / 0.2); box-shadow: inset 0 0 0 1px rgb(139 120 255 / 0.5); color: #eef3f6; }
.ds-sa__aiflag > span:nth-child(2) { flex: 1 1 10rem; display: flex; flex-direction: column; font-size: 0.85rem; }
.ds-sa__aiflag small { color: #c9c0ff; font-size: 0.75rem; }
.ds-sa__aiflag button { height: 2.3rem; padding: 0 0.8rem; border-radius: 0.7rem; background: #ff6b5e; color: #fff; font-weight: 800; font-size: 0.8rem; }
.ds-sa__aiflag button.is-plain { background: rgb(255 255 255 / 0.1); }
.ds-sa__aibadge { width: 1.8rem; height: 1.8rem; flex: none; border-radius: 0.55rem; display: grid; place-items: center; background: #8b78ff; color: #fff; font-size: 0.7rem; font-weight: 900; }
/* AI trip helper */
.ds-ai__plan { flex-direction: row; align-items: center; gap: 0.6rem; flex-wrap: wrap; padding: 0.6rem; }
.ds-ai__plan > input { flex: 1 1 18rem; min-width: 0; height: 2.5rem; padding: 0 0.8rem; border-radius: 0.6rem; border: 0; background: var(--ai-raised); color: var(--ai-text); }
.ds-ai__date { display: flex; align-items: center; gap: 0.4rem; font-size: 0.8rem; color: var(--ai-muted); }
.ds-ai__date input { height: 2.5rem; padding: 0 0.6rem; border-radius: 0.6rem; border: 0; box-shadow: inset 0 0 0 1px var(--ai-line); background: var(--ai-surf); color: var(--ai-text); }
.ds-ai__split.is-trips { grid-template-columns: 20rem minmax(0, 1fr); }
@media (max-width: 1100px) { .ds-ai__split.is-trips { grid-template-columns: 1fr; } }
.ds-ai__tree { display: flex; flex-direction: column; gap: 0.7rem; max-height: 55vh; overflow: auto; }
.ds-ai__tree > div { display: flex; flex-direction: column; gap: 0.35rem; }
.ds-ai__tree > div > b { font-size: 0.85rem; }
.ds-ai__tree small { color: var(--ai-muted); font-weight: 600; }
.ds-ai__tree span { display: flex; flex-direction: column; gap: 0.1rem; padding-left: 0.6rem; border-left: 2px solid var(--ai-line); font-size: 0.82rem; }
.ds-ai__tree span small { font-weight: 400; line-height: 1.45; }
.ds-ai__two.is-left > * { flex: 0 0 auto; }
.ds-ai__tripcol { display: flex; flex-direction: column; gap: 0.8rem; min-width: 0; }
.ds-ai__trips { display: grid; grid-template-columns: repeat(auto-fill, minmax(17rem, 1fr)); gap: 0.8rem; }
.ds-ai__trip { display: flex; flex-direction: column; gap: 0.6rem; padding: 0.9rem; border-radius: 1rem; background: var(--ai-surf); box-shadow: 0 0 0 1px var(--ai-line); }
.ds-ai__trip.is-over { box-shadow: 0 0 0 1.5px var(--ai-bad); }
.ds-ai__select.is-full { flex: none; width: 100%; }
.ds-ai__dest { display: flex; align-items: center; gap: 0.5rem; font-size: 0.8rem; color: var(--ai-muted); }
.ds-ai__dest .ds-ai__select { flex: 1; }
.ds-ai__fill { display: flex; justify-content: space-between; font-size: 0.85rem; font-variant-numeric: tabular-nums; }
.ds-ai__meter { display: block; height: 0.45rem; border-radius: 999px; background: var(--ai-raised); overflow: hidden; }
.ds-ai__meter s { display: block; height: 100%; border-radius: 999px; background: var(--ai-ok); text-decoration: none; }
.ds-ai__meter s.is-warn { background: #e0a400; } .ds-ai__meter s.is-bad { background: var(--ai-bad); }
.ds-ai__place { display: flex; justify-content: space-between; align-items: center; gap: 0.5rem; padding: 0.45rem 0.65rem; border-radius: 0.6rem; background: var(--ai-raised); text-align: left; font-size: 0.85rem; color: var(--ai-text); }
.ds-ai__place:hover { box-shadow: inset 0 0 0 1px var(--ai-violet); }
.ds-ai__place > span:first-child { display: flex; flex-direction: column; min-width: 0; }
.ds-ai__place small { color: var(--ai-muted); font-size: 0.72rem; }
.ds-ai__place > span:last-child { color: var(--ai-muted); font-variant-numeric: tabular-nums; white-space: nowrap; }
.ds-ai__why1 { color: var(--ai-violet); font-size: 0.78rem; line-height: 1.4; }
.dark .ds-ai__why1 { color: #b9a8ff; }
.ds-ai__chipbtn { height: 1.9rem; padding: 0 0.7rem; border-radius: 999px; background: var(--ai-raised); font-size: 0.8rem; font-weight: 700; color: var(--ai-text); }
.ds-ai__chipbtn.is-prio { background: var(--ai-bad-soft); color: var(--ai-bad); }
.ds-ai__made { display: flex; align-items: center; gap: 0.8rem; }
.ds-ai__made > span:first-child { width: 2.6rem; height: 2.6rem; border-radius: 50%; background: var(--ai-ok); color: #fff; display: grid; place-items: center; font-size: 1.2rem; font-weight: 900; }
.ds-ai__made > span:last-child { display: flex; flex-direction: column; }
.ds-ai__made b { font-size: 1.15rem; } .ds-ai__made small { color: var(--ai-muted); }
.ds-ai__madeRow { display: grid; grid-template-columns: 8rem 9rem 1fr auto; gap: 0.8rem; align-items: center; padding: 0.6rem 0.8rem; border-radius: 0.7rem; background: var(--ai-raised); font-size: 0.9rem; }
.ds-ai__madeRow small { grid-column: 1 / -1; }
.ds-ai__card.ds-ai__foot { flex-direction: row; flex-wrap: wrap; align-items: center; }
.ds-ai__card.ds-ai__foot > span { flex: 1 1 20rem; }
/* Box aging */
.ds-ag .ds-ai__stats > button { text-align: left; background: var(--ai-surf); border-radius: 1rem; box-shadow: 0 0 0 1px var(--ai-line); padding: 0.85rem 1rem; display: flex; flex-direction: column; gap: 0.15rem; color: inherit; }
.ds-ag .ds-ai__stats > button:hover { box-shadow: 0 0 0 1.5px var(--ai-violet); }
.ds-ai__said > span:last-child > span { display: block; }
.ds-ag__table { padding: 0; gap: 0; overflow: auto; }
.ds-ag__tr { display: grid; grid-template-columns: minmax(15rem, 1.6fr) repeat(4, minmax(5rem, 1fr)) 6rem; align-items: center; padding: 0.6rem 1rem; border-top: 1px solid var(--ai-line); min-width: 44rem; }
.ds-ag__tr.is-head { border-top: 0; background: var(--ai-raised); font-size: 0.75rem; font-weight: 700; color: var(--ai-muted); }
.ds-ag__tr > span { display: flex; flex-direction: column; } .ds-ag__tr > span:not(:first-child) { align-items: center; }
.ds-ag__tr small { font-size: 0.75rem; color: var(--ai-muted); }
.ds-ag__cell { min-width: 3.4rem; height: 2rem; border-radius: 0.55rem; font-weight: 800; font-variant-numeric: tabular-nums; }
.ds-ag__cell.is-ok { background: var(--ai-ok-soft); color: var(--ai-ok); }
.ds-ag__cell.is-warn { background: var(--ai-warn-soft); color: var(--ai-warn); }
.ds-ag__cell.is-late { background: var(--ai-bad-soft); color: var(--ai-bad); }
.ds-ag__cell.is-zero { color: var(--ai-muted); opacity: 0.45; }
.ds-ag__cell.is-sel { box-shadow: 0 0 0 2px var(--ai-text); }
.ds-ag__late { text-align: right; font-size: 1.1rem; font-variant-numeric: tabular-nums; }
.ds-ag__box { display: grid; grid-template-columns: 6.5rem 1fr 4.5rem; gap: 0.6rem; align-items: center; padding: 0.5rem 0.7rem; border-radius: 0.6rem; background: var(--ai-raised); font-size: 0.85rem; }
.ds-ag__box > span:nth-child(2) { display: flex; flex-direction: column; min-width: 0; }
.ds-ag__box small { color: var(--ai-muted); font-size: 0.72rem; }
.ds-ag__age { display: flex; flex-direction: column; align-items: flex-end; font-weight: 800; font-variant-numeric: tabular-nums; }
.ds-ag__age.is-late { color: var(--ai-bad); } .ds-ag__age.is-warn { color: var(--ai-warn); } .ds-ag__age.is-ok { color: var(--ai-ok); }
.ds-ag__bar { display: grid; grid-template-columns: 1fr 10rem 4.5rem; gap: 0.6rem; align-items: center; font-size: 0.85rem; }
.ds-ag__bar small { color: var(--ai-muted); }
.ds-ag__bar i { display: flex; height: 0.6rem; border-radius: 999px; overflow: hidden; background: var(--ai-raised); }
.ds-ag__bar s { display: block; height: 100%; text-decoration: none; }
.ds-ag__bar s.is-ok { background: #34c38f; } .ds-ag__bar s.is-warn { background: #f0a93b; } .ds-ag__bar s.is-late { background: #d9534a; }
.ds-ag__bar b { text-align: right; font-size: 0.8rem; }
.ds-agl__tr { display: grid; grid-template-columns: minmax(14rem, 1.5fr) 6rem 9rem 9rem minmax(14rem, 2fr); gap: 0.7rem; align-items: center; padding: 0.6rem 1rem; border-top: 1px solid var(--ai-line); min-width: 56rem; }
.ds-agl__tr.is-head { border-top: 0; background: var(--ai-raised); font-size: 0.75rem; font-weight: 700; color: var(--ai-muted); }
.ds-agl__tr.is-changed { background: var(--ai-warn-soft); }
.ds-agl__tr > span:first-child { display: flex; flex-direction: column; } .ds-agl__tr small { color: var(--ai-muted); font-size: 0.75rem; }
.ds-agl__num { display: flex; align-items: center; gap: 0.35rem; }
.ds-agl__num button { width: 1.7rem; height: 1.7rem; border-radius: 0.45rem; background: var(--ai-raised); font-weight: 800; }
.ds-agl__num b { min-width: 3.4rem; text-align: center; font-variant-numeric: tabular-nums; }
.ds-agl__why { font-size: 0.78rem; color: var(--ai-violet); line-height: 1.4; }
.dark .ds-agl__why { color: #b9a8ff; }
.ds-ai .ds-gm__field input { height: 2.4rem; padding: 0 0.7rem; border-radius: 0.6rem; border: 0; box-shadow: inset 0 0 0 1px var(--ai-line); background: var(--ai-surf); color: var(--ai-text); }
/* Install QR codes */
.ds-qr { display: flex; flex-direction: column; gap: 0.8rem; }
.ds-qr__grid { display: grid; grid-template-columns: repeat(auto-fit, minmax(24rem, 1fr)); gap: 1rem; }
.ds-qr.is-compact .ds-qr__grid { grid-template-columns: repeat(auto-fit, minmax(20rem, 1fr)); }
.ds-qr__card { display: flex; gap: 1rem; align-items: center; padding: 1rem; border-radius: 1rem; background: #fff; box-shadow: 0 0 0 1px #e6ebef; }
.dark .ds-qr__card { background: rgb(255 255 255 / 0.04); box-shadow: 0 0 0 1px rgb(255 255 255 / 0.08); }
.ds-qr__code { flex: none; padding: 10px; border-radius: 0.8rem; background: #fff; box-shadow: inset 0 0 0 1px #e6ebef; line-height: 0; }
.ds-qr__code svg { display: block; }
.ds-qr.is-off .ds-qr__code { opacity: 0.25; filter: grayscale(1); }
.ds-qr__info { flex: 1; min-width: 0; display: flex; flex-direction: column; gap: 0.5rem; }
.ds-qr__title { display: flex; align-items: center; gap: 0.6rem; }
.ds-qr__title img { width: 36px; height: 36px; border-radius: 9px; }
.ds-qr__title b { font-size: 1.1rem; }
.ds-qr__info small { color: #5b6b78; font-size: 0.82rem; line-height: 1.45; }
.dark .ds-qr__info small { color: #93a6b4; }
.ds-qr__link { display: flex; align-items: center; gap: 0.5rem; padding: 0.4rem 0.4rem 0.4rem 0.7rem; border-radius: 0.6rem; background: #f3f5f7; }
.dark .ds-qr__link { background: rgb(255 255 255 / 0.06); }
.ds-qr__link code { flex: 1; min-width: 0; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; font-size: 0.8rem; }
.ds-qr__link button { padding: 0.25rem 0.6rem; border-radius: 0.45rem; background: #fff; box-shadow: inset 0 0 0 1px #dfe5ea; font-size: 0.75rem; font-weight: 700; color: #0e2433; }
.ds-qr__info ol { margin: 0; padding-left: 1.1rem; font-size: 0.82rem; line-height: 1.6; }
.ds-qr__actions { display: flex; flex-wrap: wrap; gap: 0.4rem; }
.ds-qr__actions a { padding: 0.45rem 0.8rem; border-radius: 0.6rem; background: #eef1f4; color: #0e2433; font-size: 0.82rem; font-weight: 700; text-decoration: none; }
.ds-qr__actions a.is-main { background: #d4a72c; color: #1d1600; }
.dark .ds-qr__actions a:not(.is-main) { background: rgb(255 255 255 / 0.08); color: #e9eff3; }
.ds-qr__warn { margin: 0; padding: 0.6rem 0.8rem; border-radius: 0.6rem; background: #fde8e6; color: #8f2a22; font-size: 0.85rem; }
.ds-qr__warn.is-amber { background: #fff2d9; color: #7a5200; }
.ds-qr__ok { margin: 0; padding: 0.6rem 0.8rem; border-radius: 0.6rem; background: #e5f6ee; color: #0f5c3f; font-size: 0.85rem; }
.ds-qr__note { color: #8a99a5; font-size: 0.78rem; }
.ds-qr__hide { font-size: 0.8rem; font-weight: 700; color: #5b6b78; }
.ds-qr-set { display: flex; flex-direction: column; gap: 0.8rem; }
.ds-qr-set__base { display: flex; gap: 0.6rem; align-items: flex-end; flex-wrap: wrap; }
.ds-qr-set__base .ds-gm__field { flex: 1 1 24rem; }
.ds-qr-set__base input { height: 2.5rem; padding: 0 0.7rem; border-radius: 0.6rem; border: 0; box-shadow: inset 0 0 0 1px #dfe5ea; width: 100%; }
.ds-qr__info ol { list-style: decimal; }

/* ============================================================ Maps & routes */
.ds-mp { display: flex; flex-direction: column; gap: 1rem; }
.ds-mp__chain { display: grid; grid-template-columns: repeat(3, minmax(0, 1fr)); gap: 0.6rem; }
.ds-mp__step { display: flex; flex-direction: column; gap: 0.3rem; padding: 0.75rem; border-radius: 0.8rem; background: #f3f5f7; color: #5b6b78; }
.ds-mp__step.is-on { background: #e5f6ee; color: #0f5c3f; }
.ds-mp__stephead { display: flex; align-items: center; gap: 0.5rem; font-size: 0.9rem; }
.ds-mp__stephead i { width: 1.5rem; height: 1.5rem; border-radius: 50%; display: inline-flex; align-items: center; justify-content: center; font-style: normal; font-size: 0.75rem; font-weight: 900; color: #fff; background: #c9d1d8; }
.ds-mp__step.is-on .ds-mp__stephead i { background: #17895e; }
.ds-mp__step strong { font-size: 0.85rem; }
.ds-mp__step small { font-size: 0.78rem; line-height: 1.4; opacity: .85; }
.ds-mp__warn { margin: 0; padding: 0.5rem 0.75rem; border-radius: 0.6rem; background: #fff1d6; color: #7a5200; font-size: 0.85rem; }
.ds-mp__providers { display: grid; grid-template-columns: repeat(3, minmax(0, 1fr)); gap: 0.75rem; }
.ds-mp__provider { display: flex; flex-direction: column; gap: 0.5rem; padding: 0.9rem; border-radius: 0.9rem; background: #f6f8fa; box-shadow: inset 0 0 0 1px #e6ebef; text-align: left; }
.ds-mp__provider.is-picked { background: #fff8e6; box-shadow: inset 0 0 0 2px #d4a72c; }
.ds-mp__provhead { display: flex; justify-content: space-between; align-items: center; gap: 0.5rem; }
.ds-mp__provhead em { font-style: normal; padding: 0.1rem 0.5rem; border-radius: 999px; font-size: 0.7rem; font-weight: 800; background: #eef1f4; color: #6b7b88; }
.ds-mp__provhead em.is-on { background: #17895e; color: #fff; }
.ds-mp__provider small { font-size: 0.8rem; color: #5b6b78; line-height: 1.45; }
.ds-mp__provider code { font-size: 0.75rem; color: #33424e; }
.ds-mp__keyrow { display: flex; gap: 0.5rem; flex-wrap: wrap; }
.ds-mp__keyrow input, .ds-mp__testaddr input, .ds-mp__starts input, .ds-mp__fix input { flex: 1; min-width: 12rem; height: 2.5rem; padding: 0 0.75rem; border-radius: 0.6rem; border: 0; box-shadow: inset 0 0 0 1px #dfe5ea; background: #fff; font-size: 0.9rem; }
.ds-mp__testaddr { display: flex; align-items: center; gap: 0.6rem; font-size: 0.85rem; color: #5b6b78; }
.ds-mp__result { margin: 0; padding: 0.55rem 0.75rem; border-radius: 0.6rem; background: #fde8e6; color: #8c1d18; font-size: 0.85rem; }
.ds-mp__result.is-ok { background: #e5f6ee; color: #0f5c3f; }
.ds-mp__two { display: grid; grid-template-columns: 1fr 1fr; gap: 1rem; }
.ds-mp__two.is-one { grid-template-columns: minmax(0, 40rem); }
.ds-mp__toggle { align-self: flex-start; height: 2.3rem; padding: 0 0.9rem; border-radius: 0.6rem; font-weight: 800; font-size: 0.85rem; background: #eef1f4; color: #5b6b78; }
.ds-mp__toggle.is-on { background: #e5f6ee; color: #17895e; }
.ds-mp__starts { display: flex; flex-direction: column; gap: 0.45rem; }
.ds-mp__starts label { display: flex; align-items: center; gap: 0.6rem; font-size: 0.85rem; }
.ds-mp__starts label > span { width: 45%; font-weight: 700; }
.ds-mp__starts small { font-weight: 400; color: #8a99a5; }
.ds-mp__stats { display: flex; flex-wrap: wrap; gap: 0.5rem 1.5rem; font-size: 0.85rem; }
.ds-mp__stats small { color: #8a99a5; }
.ds-mp__fix { display: flex; flex-direction: column; gap: 0.5rem; }
.ds-mp__fix > div { display: flex; align-items: center; gap: 0.6rem; flex-wrap: wrap; padding: 0.5rem 0.6rem; border-radius: 0.6rem; background: #f6f8fa; }
.ds-mp__fix > div > span { flex: 2; min-width: 14rem; display: flex; flex-direction: column; font-size: 0.85rem; }
.ds-mp__fix small { color: #6b7b88; }
.ds-mp__fix input { flex: 1; }

.ds-mp__badges { display: flex; flex-wrap: wrap; gap: 0.5rem; align-items: center; }
.ds-mp__badges > span:not(.ds-mp__badgeactions) { padding: 0.45rem 0.75rem; border-radius: 0.6rem; font-size: 0.82rem; font-weight: 700; background: #eef1f4; }
.ds-mp__badges .is-ok { background: #e5f6ee; color: #0f5c3f; }
.ds-mp__badges .is-ai { background: #f2efff; color: #4b3aa8; }
.ds-mp__badges .is-warn { background: #fff1d6; color: #7a5200; }
.ds-mp__badgeactions { margin-left: auto; display: flex; gap: 0.5rem; flex-wrap: wrap; }
.ds-mp__truck { flex-direction: row; align-items: stretch; gap: 0; padding: 0.75rem; }
.ds-mp__cab { width: 4rem; border-radius: 1rem 0.3rem 0.3rem 1rem; background: #0e2433; color: #f6be00; font-size: 0.75rem; font-weight: 900; display: flex; align-items: center; justify-content: center; }
.ds-mp__zone { flex: 1; display: flex; flex-direction: column; justify-content: center; gap: 0.15rem; padding: 0.6rem 0.8rem; min-height: 4.5rem; box-shadow: inset -2px 0 0 #fff; }
.ds-mp__zone b { font-size: 0.9rem; }
.ds-mp__zone small { font-size: 0.75rem; opacity: .85; }
.ds-mp__zone.is-front { background: #e7f0fb; color: #1f5f9e; }
.ds-mp__zone.is-middle { background: #f2efff; color: #4b3aa8; }
.ds-mp__zone.is-back { background: #fff1d6; color: #8a5a00; }
.ds-mp__door { width: 3.5rem; display: flex; align-items: center; justify-content: center; font-size: 0.7rem; font-weight: 800; color: #6b7b88; border-left: 4px dashed #0e2433; }
.ds-mp__grid { display: grid; grid-template-columns: minmax(0, 1.1fr) minmax(0, 1fr); gap: 1rem; align-items: start; }
.ds-mp__map { height: 30rem; border-radius: 0.8rem; overflow: hidden; background: #e8eef2; z-index: 0; }
.ds-mp__legend { margin: 0; display: flex; flex-wrap: wrap; gap: 0.4rem 1rem; font-size: 0.75rem; color: #5b6b78; }
.ds-mp__legend .is-ok { color: #17895e; } .ds-mp__legend .is-area { color: #9a6400; } .ds-mp__legend .is-prio { color: #b3261e; }
.ds-mp__stops { margin: 0; padding: 0; list-style: none; display: flex; flex-direction: column; gap: 0.4rem; }
.ds-mp__stops li { display: grid; grid-template-columns: 1rem 1.8rem minmax(0, 1fr) auto auto auto auto; gap: 0.5rem; align-items: center; padding: 0.5rem 0.6rem; border-radius: 0.6rem; background: #f6f8fa; }
.ds-mp__stops li.is-over { box-shadow: inset 0 0 0 2px #d4a72c; }
.ds-mp__grab { color: #a8b3bb; cursor: grab; }
.ds-mp__no { width: 1.7rem; height: 1.7rem; border-radius: 50%; background: #0e2433; color: #fff; display: flex; align-items: center; justify-content: center; font-weight: 900; font-size: 0.78rem; }
.ds-mp__who { font-size: 0.85rem; min-width: 0; }
.ds-mp__tags { display: flex; gap: 0.25rem; flex-wrap: wrap; margin-top: 0.15rem; }
.ds-mp__tags em { font-style: normal; padding: 0 0.45rem; border-radius: 999px; font-size: 0.68rem; font-weight: 800; }
.ds-mp__tags .is-prio { background: #fde8e6; color: #b3261e; }
.ds-mp__tags .is-warn, .ds-mp__tags .is-area { background: #fff1d6; color: #9a6400; }
.ds-mp__n { font-size: 0.8rem; white-space: nowrap; }
.ds-mp__spot { padding: 0.15rem 0.55rem; border-radius: 999px; font-size: 0.7rem; font-weight: 900; }
.ds-mp__spot.is-front { background: #e7f0fb; color: #1f5f9e; } .ds-mp__spot.is-middle { background: #f2efff; color: #4b3aa8; } .ds-mp__spot.is-back { background: #fff1d6; color: #8a5a00; }
.ds-mp__load { font-size: 0.75rem; font-weight: 800; color: #1f6fa5; white-space: nowrap; }
.ds-mp__updown { display: flex; flex-direction: column; }
.ds-mp__updown button { font-size: 0.6rem; line-height: 1; padding: 0.1rem 0.3rem; color: #6b7b88; }
.ds-mp__updown button:disabled { opacity: .25; }
.ds-map__pin { display: flex !important; align-items: center; justify-content: center; border-radius: 50%; color: #fff; font: 900 13px/1 Archivo, sans-serif; border: 3px solid #fff; box-shadow: 0 1px 4px rgb(0 0 0 / .35); background: #17895e; }
.ds-map__pin.is-area { background: #f0a93b; } .ds-map__pin.is-prio { background: #d9534a; }
.ds-map__pin.is-start { border-radius: 0.5rem; background: #0e2433; color: #f6be00; font-size: 11px; }
.dark .ds-mp__step, .dark .ds-mp__provider, .dark .ds-mp__stops li, .dark .ds-mp__fix > div { background: rgb(255 255 255 / 0.05); color: #e6edf3; box-shadow: none; }
.dark .ds-mp__step.is-on { background: rgb(23 137 94 / .2); color: #8ee0bd; }
.dark .ds-mp__provider.is-picked { box-shadow: inset 0 0 0 2px #d4a72c; }
.dark .ds-mp__keyrow input, .dark .ds-mp__testaddr input, .dark .ds-mp__starts input, .dark .ds-mp__fix input { background: rgb(255 255 255 / .06); color: #e6edf3; box-shadow: inset 0 0 0 1px rgb(255 255 255 / .15); }
@media (max-width: 1024px) { .ds-mp__grid, .ds-mp__two, .ds-mp__chain, .ds-mp__providers { grid-template-columns: 1fr; } }

/* Load truck: what to load next, and "too early" */
.ds-ld__next { display: flex; flex-direction: column; gap: 0.3rem; padding: 0.8rem 0.9rem; border-radius: 0.9rem; background: #eef4fb; box-shadow: inset 0 0 0 1px #c8dcf2; color: #0e2433; }
.ds-ld__next small { font-size: 0.72rem; font-weight: 800; letter-spacing: .04em; color: #1f5f9e; }
.ds-ld__next small b { padding: 0 0.4rem; border-radius: 999px; background: #1f5f9e; color: #fff; }
.ds-ld__next small b.is-middle { background: #4b3aa8; } .ds-ld__next small b.is-back { background: #8a5a00; }
.ds-ld__next strong { font-size: 1.15rem; }
.ds-ld__next > span { font-size: 0.85rem; opacity: .85; }
.ds-ld__bar { display: flex; gap: 0.25rem; margin-top: 0.2rem; }
.ds-ld__bar i { flex: 1; height: 0.45rem; border-radius: 999px; background: rgb(14 36 51 / .12); }
.ds-ld__bar i.is-done { background: #34c38f; } .ds-ld__bar i.is-now { background: #3b8fe0; }
.ds-ld__ends { display: flex; justify-content: space-between; font-size: 0.68rem; opacity: .7; }
.ds-ld__next.is-dark { position: absolute; top: calc(env(safe-area-inset-top) + 5.2rem); left: 1rem; right: 1rem; z-index: 3; background: rgb(10 18 25 / .82); box-shadow: inset 0 0 0 1px rgb(140 196 255 / .35); color: #eef3f6; backdrop-filter: blur(8px); }
.ds-ld__next.is-dark small { color: #8cc4ff; }
.ds-ld__next.is-dark .ds-ld__bar i { background: rgb(255 255 255 / .14); }
.ds-ld__next.is-dark .ds-ld__bar i.is-done { background: #34c38f; } .ds-ld__next.is-dark .ds-ld__bar i.is-now { background: #8cc4ff; }
.ds-ld__early { display: flex; flex-wrap: wrap; align-items: center; gap: 0.4rem 0.8rem; padding: 0.7rem 0.9rem; border-radius: 0.8rem; background: #fff1d6; color: #7a5200; font-size: 0.9rem; }
.ds-ld__kicker { display: block; font-size: 0.72rem; font-weight: 900; letter-spacing: .06em; color: #f3c98a; }
.ds-ld__spot { display: flex; align-items: baseline; gap: 0.6rem; padding: 0.55rem 0.8rem; border-radius: 0.8rem; background: rgb(140 196 255 / .14); color: #8cc4ff; }
.ds-ld__spot strong { font-size: 1.4rem; font-weight: 900; letter-spacing: .02em; }
.ds-ld__spot span { font-size: 0.85rem; color: #c9d5dc; }
.ds-ld__spot.is-middle { background: rgb(176 160 255 / .14); color: #c2b6ff; }
.ds-ld__spot.is-back { background: rgb(240 169 59 / .14); color: #f3c98a; }

/* Driver app: your stops and Navigate */
.ds-nav { display: contents; }
.ds-nav__next { display: flex; align-items: center; gap: 0.7rem; padding: 0.8rem 0.9rem; border-radius: 1rem; background: rgb(246 190 0 / .1); box-shadow: inset 0 0 0 1px rgb(246 190 0 / .35); }
.ds-nav__next > span { flex: 1; display: flex; flex-direction: column; min-width: 0; }
.ds-nav__next small { font-size: 0.75rem; color: #f6d36b; font-weight: 700; }
.ds-nav__next strong { font-size: 1rem; }
.ds-nav__next em { font-style: normal; font-size: 0.8rem; color: #a9b8c2; }
.ds-nav__next button { height: 2.5rem; padding: 0 1rem; border-radius: 0.7rem; background: var(--sa-gold, #f6be00); color: #0a1219; font-weight: 800; }
.ds-nav__row { gap: 0.7rem; }
.ds-nav__no { width: 2rem; height: 2rem; flex: none; border-radius: 50%; display: flex; align-items: center; justify-content: center; font-weight: 900; font-size: 0.85rem; background: rgb(255 255 255 / .1); }
.ds-nav__no.is-next { background: #f6be00; color: #0a1219; }
.ds-nav__no.is-prio { box-shadow: 0 0 0 2px #d9534a; }
.ds-nav__who { flex: 1; padding: 0; min-width: 0; display: flex; flex-direction: column; align-items: flex-start; text-align: left; }
.ds-nav__go { height: 2.1rem; padding: 0 0.75rem; border-radius: 0.6rem; background: rgb(140 196 255 / .14); color: #8cc4ff; font-size: 0.8rem; font-weight: 800; }
.ds-nav__hint { margin: 0; font-size: 0.78rem; color: #7f93a1; text-align: center; }
.ds-nav__hint button { color: #8cc4ff; font-weight: 700; }
.ds-nav__veil { position: fixed; inset: 0; z-index: 60; background: rgb(0 0 0 / .55); display: flex; align-items: flex-end; }
.ds-nav__sheet { width: 100%; max-width: 32rem; margin: 0 auto; padding: 1rem 1.1rem 1.6rem; border-radius: 1.6rem 1.6rem 0 0; background: #101c25; color: #eef3f6; display: flex; flex-direction: column; gap: 0.6rem; }
.ds-nav__sheet > small { font-size: 0.75rem; color: #7f93a1; }
.ds-nav__sheet > strong { font-size: 1.3rem; }
.ds-nav__addr { font-size: 0.9rem; color: #c9d5dc; line-height: 1.45; }
.ds-nav__chips { display: flex; gap: 0.4rem; flex-wrap: wrap; }
.ds-nav__chips em { font-style: normal; padding: 0.2rem 0.6rem; border-radius: 999px; background: rgb(255 255 255 / .08); font-size: 0.78rem; }
.ds-nav__ask { margin-top: 0.3rem; font-size: 0.85rem; }
.ds-nav__app { display: flex; align-items: center; gap: 0.75rem; height: 3.6rem; padding: 0 0.9rem; border-radius: 0.9rem; background: rgb(255 255 255 / .07); color: #fff; text-align: left; font-size: 1.2rem; }
.ds-nav__app > span { flex: 1; display: flex; flex-direction: column; font-size: 1rem; }
.ds-nav__app small { font-size: 0.75rem; color: #a9b8c2; }
.ds-nav__app i { width: 2.4rem; height: 2.4rem; flex: none; border-radius: 0.7rem; display: flex; align-items: center; justify-content: center; font-style: normal; font-weight: 900; font-size: 1.1rem; }
.ds-nav__app .is-waze { background: #33ccff; color: #0a1219; } .ds-nav__app .is-google { background: #fff; color: #1a73e8; } .ds-nav__app .is-apple { background: #e9eef2; color: #0e2433; }
.ds-nav__remember { display: flex; align-items: center; gap: 0.5rem; font-size: 0.82rem; color: #a9b8c2; }
.ds-nav__two { display: grid; grid-template-columns: 1fr 1fr; gap: 0.5rem; }
.ds-nav__soft { height: 2.8rem; border-radius: 0.8rem; background: rgb(140 196 255 / .12); color: #8cc4ff; font-weight: 800; font-size: 0.88rem; display: flex; align-items: center; justify-content: center; }
.ds-nav__soft.is-warn { background: rgb(240 169 59 / .14); color: #f3c98a; }
.ds-nav__back { display: flex; flex-direction: column; gap: 0.5rem; padding: 1rem; border-radius: 1.2rem; background: rgb(52 195 143 / .1); box-shadow: inset 0 0 0 1px rgb(52 195 143 / .4); }
.ds-nav__back small { font-size: 0.78rem; font-weight: 800; color: #6fe0b5; }
.ds-nav__back strong { font-size: 1.2rem; }
.ds-nav__back > span { font-size: 0.85rem; color: #c9d5dc; }
.ds-nav__link { font-size: 0.8rem; color: #7f93a1; }

/* ============================================================ Truck tracking */
.ds-tm { display: flex; flex-direction: column; gap: 0.9rem; }
.ds-tm__top { display: flex; justify-content: space-between; align-items: center; gap: 1rem; flex-wrap: wrap; }
.ds-tm__tabs { display: inline-flex; gap: 0.25rem; padding: 0.25rem; border-radius: 0.75rem; background: #e6ebef; }
.ds-tm__tabs button { height: 2rem; padding: 0 0.9rem; border-radius: 0.55rem; font-size: 0.82rem; font-weight: 800; color: #5b6b78; }
.ds-tm__tabs button.is-on { background: #fff; color: #0e2433; box-shadow: 0 1px 2px rgb(0 0 0 / .12); }
.ds-mp__badges .is-bad { background: #fde8e6; color: #8c1d18; }
.ds-tm__grid { display: grid; grid-template-columns: minmax(0, 1fr) 22rem; gap: 0.9rem; align-items: start; }
.ds-tm__map { height: 36rem; border-radius: 0.8rem; overflow: hidden; background: #e8eef2; z-index: 0; }
.ds-tm__map.is-small { height: 30rem; }
.ds-tm__side { display: flex; flex-direction: column; gap: 0.75rem; min-width: 0; }
.ds-tm__list { padding: 0.5rem; gap: 0.3rem; max-height: 22rem; overflow: auto; }
.ds-tm__row { display: flex; flex-direction: column; align-items: flex-start; gap: 0.15rem; width: 100%; padding: 0.55rem 0.65rem; border-radius: 0.6rem; background: #f6f8fa; text-align: left; }
.ds-tm__row.is-sel { background: #fff8e6; box-shadow: inset 0 0 0 2px #d4a72c; }
.ds-tm__row > span { display: flex; justify-content: space-between; gap: 0.5rem; width: 100%; font-size: 0.85rem; }
.ds-tm__row small { font-size: 0.75rem; color: #5b6b78; }
.ds-tm em.is-ok, .ds-tm em.is-warn, .ds-tm em.is-bad { font-style: normal; padding: 0.1rem 0.5rem; border-radius: 999px; font-size: 0.7rem; font-weight: 800; white-space: nowrap; }
.ds-tm em.is-ok { background: #e5f6ee; color: #17895e; } .ds-tm em.is-warn { background: #fff1d6; color: #9a6400; } .ds-tm em.is-bad { background: #fde8e6; color: #b3261e; }
.ds-tm__cardhead { display: flex; justify-content: space-between; align-items: center; gap: 0.5rem; font-size: 0.95rem; }
.ds-tm__crew { font-size: 0.82rem; color: #33424e; }
.ds-tm__facts { display: grid; grid-template-columns: 1fr 1fr; gap: 0.4rem; }
.ds-tm__facts span { display: flex; flex-direction: column; padding: 0.5rem 0.6rem; border-radius: 0.55rem; background: #f6f8fa; font-size: 0.72rem; color: #6b7b88; }
.ds-tm__facts b { font-size: 0.82rem; color: #0e2433; }
.ds-tm__btns { display: flex; gap: 0.4rem; flex-wrap: wrap; }
.ds-tm__replay { display: flex; align-items: center; gap: 0.7rem; padding: 0.2rem 0.3rem; }
.ds-tm__replay button { width: 2.1rem; height: 2.1rem; border-radius: 50%; background: #0e2433; color: #fff; flex: none; }
.ds-tm__replay input { flex: 1; accent-color: #1f6fa5; }
.ds-tm__replay small { color: #5b6b78; font-size: 0.75rem; }
.ds-tm__who { display: flex; align-items: center; gap: 0.8rem; }
.ds-tm__who b { font-size: 1.15rem; }
.ds-tm__who small { color: #5b6b78; font-size: 0.82rem; }
.ds-tm__who small b { font-size: 0.82rem; color: #0e2433; }
.ds-tm__icon { width: 3rem; height: 3rem; border-radius: 0.9rem; background: #0e2433; display: grid; place-items: center; font-size: 1.4rem; flex: none; }
.ds-tm__stats { display: grid; grid-template-columns: repeat(6, minmax(0, 1fr)); gap: 0.5rem; }
.ds-tm__stats.is-four { grid-template-columns: repeat(4, minmax(0, 1fr)); }
.ds-tm__stats > span { padding: 0.65rem 0.8rem; gap: 0.1rem; }
.ds-tm__stats small { font-size: 0.72rem; color: #6b7b88; }
.ds-tm__stats b { font-size: 1.2rem; }
.ds-tm__stats b.is-ok { color: #17895e; }
.ds-tm__stats em { font-style: normal; font-size: 0.7rem; color: #8a99a5; }
.ds-tm__now { margin: 0; font-size: 0.85rem; line-height: 1.6; }
.ds-tm__events { margin: 0; padding: 0; list-style: none; display: flex; flex-direction: column; }
.ds-tm__events li { display: grid; grid-template-columns: 2.6rem 0.8rem 1fr; gap: 0.5rem; align-items: start; min-height: 2rem; font-size: 0.8rem; line-height: 1.35; }
.ds-tm__events small { color: #6b7b88; font-size: 0.75rem; }
.ds-tm__events i { width: 0.7rem; height: 0.7rem; margin-top: 0.2rem; border-radius: 50%; background: #c9d1d8; box-shadow: 0 0 0 3px #fff; }
.ds-tm__events .is-start i { background: #0e2433; } .ds-tm__events .is-ok i { background: #17895e; } .ds-tm__events .is-warn i { background: #f0a93b; }
.ds-tm__events .is-bad i { background: #d9534a; } .ds-tm__events .is-now i { background: #1f6fa5; }
.ds-tm__table { display: flex; flex-direction: column; gap: 0.35rem; }
.ds-tm__table > div { display: grid; grid-template-columns: 6rem 6rem 9rem 4rem 5rem 5.5rem minmax(0, 1fr) 5.5rem; gap: 0.5rem; align-items: center; padding: 0.55rem 0.7rem; border-radius: 0.6rem; background: #f6f8fa; font-size: 0.82rem; }
.ds-tm__table > div.is-head { background: none; font-size: 0.72rem; font-weight: 800; color: #6b7b88; padding-top: 0; padding-bottom: 0; }
.ds-tm__table > div.is-sel { box-shadow: inset 0 0 0 2px #1f6fa5; }
.ds-tm__table .is-ok { color: #17895e; font-weight: 800; } .ds-tm__table .is-warn { color: #9a6400; font-weight: 800; }
.ds-tm__table small { color: #5b6b78; font-size: 0.75rem; }
.ds-tm__table button { color: #1f6fa5; font-weight: 800; font-size: 0.8rem; }
.ds-tm__alerts { display: flex; flex-direction: column; gap: 0.45rem; }
.ds-tm__alerts > div { display: flex; align-items: center; gap: 0.7rem; flex-wrap: wrap; padding: 0.65rem 0.75rem; border-radius: 0.7rem; background: #f6f8fa; }
.ds-tm__aicon { font-size: 1.1rem; }
.ds-tm__atext { flex: 1; min-width: 14rem; display: flex; flex-direction: column; gap: 0.1rem; font-size: 0.85rem; }
.ds-tm__atext small { color: #5b6b78; font-size: 0.75rem; }
.ds-tm__when { color: #6b7b88; font-size: 0.75rem; white-space: nowrap; }
.ds-tm__alerts input { height: 2.1rem; min-width: 12rem; padding: 0 0.6rem; border-radius: 0.5rem; border: 0; box-shadow: inset 0 0 0 1px #dfe5ea; background: #fff; font-size: 0.8rem; }
.ds-tm__srcs { display: grid; grid-template-columns: repeat(auto-fill, minmax(16rem, 1fr)); gap: 0.4rem; }
.ds-tm__srcs label, .ds-tm__form label { display: flex; justify-content: space-between; align-items: center; gap: 0.6rem; padding: 0.5rem 0.7rem; border-radius: 0.6rem; background: #f6f8fa; font-size: 0.85rem; }
.ds-tm__srcs small { color: #8a99a5; }
.ds-tm__srcs select, .ds-tm__form select, .ds-tm__form input { height: 2.1rem; padding: 0 0.5rem; border-radius: 0.5rem; border: 0; box-shadow: inset 0 0 0 1px #dfe5ea; background: #fff; font-size: 0.82rem; }
.ds-tm__form .is-ok, .ds-tm__srcs .is-ok { color: #17895e; }
.ds-tm__link { display: flex; flex-direction: column; gap: 0.4rem; padding: 0.75rem; border-radius: 0.7rem; background: #f3f5f7; font-size: 0.82rem; }
.ds-tm__link code { font-size: 0.75rem; word-break: break-all; }
.ds-tm__pin { display: flex !important; align-items: center; justify-content: center; border-radius: 999px; color: #fff; font: 900 12px/1 Archivo, sans-serif; border: 2px solid #fff; box-shadow: 0 1px 4px rgb(0 0 0 / .35); background: #0e2433; white-space: nowrap; }
.ds-tm__pin.is-done { background: #17895e; } .ds-tm__pin.is-mark { background: #f0a93b; }
.ds-tm__pin.is-start { border-radius: 0.5rem; color: #f6be00; font-size: 11px; }
.ds-tm__pin.is-truck { padding: 0 0.5rem; font-size: 12px; }
.ds-tm__pin.is-truck.is-warn { background: #9a6400; } .ds-tm__pin.is-truck.is-bad { background: #b3261e; }
.ds-tm__pin.is-truck.is-sel { box-shadow: 0 0 0 3px #f6be00, 0 2px 6px rgb(0 0 0 / .3); z-index: 1000 !important; }
.ds-tm__pin.is-ghost { background: #1f6fa5; font-size: 16px; }
.dark .ds-tm__row, .dark .ds-tm__facts span, .dark .ds-tm__table > div:not(.is-head), .dark .ds-tm__alerts > div, .dark .ds-tm__srcs label, .dark .ds-tm__form label, .dark .ds-tm__link { background: rgb(255 255 255 / .05); color: #e6edf3; }
.dark .ds-tm__facts b { color: #e6edf3; }
@media (max-width: 1100px) { .ds-tm__grid { grid-template-columns: 1fr; } .ds-tm__stats { grid-template-columns: repeat(3, 1fr); } .ds-tm__table > div { grid-template-columns: repeat(4, 1fr); } }

/* Driver app: tracking */
.ds-trk__ask { display: flex; flex-direction: column; gap: 0.7rem; margin: 0 0 1rem; padding: 1.2rem; border-radius: 1.5rem; background: rgb(140 196 255 / .07); box-shadow: inset 0 0 0 1px rgb(140 196 255 / .25); }
.ds-trk__pin { width: 3.2rem; height: 3.2rem; border-radius: 1rem; background: rgb(140 196 255 / .14); display: grid; place-items: center; font-size: 1.5rem; }
.ds-trk__ask strong { font-size: 1.35rem; letter-spacing: -0.02em; }
.ds-trk__ask p { margin: 0; font-size: 0.9rem; color: #c9d5dc; line-height: 1.5; }
.ds-trk__ask ul { margin: 0; padding: 0; list-style: none; display: flex; flex-direction: column; gap: 0.4rem; }
.ds-trk__ask li { display: flex; gap: 0.6rem; padding: 0.6rem 0.75rem; border-radius: 0.8rem; background: rgb(255 255 255 / .05); font-size: 0.85rem; }
.ds-trk__ask li b { color: #6fe0b5; } .ds-trk__ask li i { color: #8cc4ff; font-style: normal; font-weight: 900; }
.ds-trk__ask small { font-size: 0.75rem; color: #7f93a1; text-align: center; }
.ds-trk__bar { display: flex; align-items: center; gap: 0.6rem; width: 100%; margin: 0 0 0.8rem; padding: 0.55rem 0.8rem; border-radius: 0.9rem; background: rgb(52 195 143 / .1); box-shadow: inset 0 0 0 1px rgb(52 195 143 / .35); text-align: left; color: inherit; }
.ds-trk__bar i { width: 0.6rem; height: 0.6rem; flex: none; border-radius: 50%; background: #34c38f; box-shadow: 0 0 0 4px rgb(52 195 143 / .2); }
.ds-trk__bar > span { display: flex; flex-direction: column; }
.ds-trk__bar b { font-size: 0.82rem; } .ds-trk__bar small { font-size: 0.72rem; color: #a9b8c2; }
.ds-trk__bar.is-off { background: rgb(240 169 59 / .1); box-shadow: inset 0 0 0 1px rgb(240 169 59 / .4); }
.ds-trk__bar.is-off i { background: #f0a93b; box-shadow: 0 0 0 4px rgb(240 169 59 / .2); }

/* ============================================================ SMS + AI helpers */
.ds-sms__providers { grid-template-columns: repeat(4, minmax(0, 1fr)); }
.ds-sms__fields { display: grid; grid-template-columns: repeat(auto-fill, minmax(15rem, 1fr)); gap: 0.6rem; }
.ds-sms__fields label { display: flex; flex-direction: column; gap: 0.25rem; font-size: 0.8rem; font-weight: 700; }
.ds-sms__fields small { font-weight: 400; }
.ds-sms__fields small.is-ok { color: #17895e; font-weight: 700; }
.ds-sms__fields input, .ds-sms__fields select, .ds-sms__test input, .ds-sms__text { height: 2.5rem; padding: 0 0.75rem; border-radius: 0.6rem; border: 0; box-shadow: inset 0 0 0 1px #dfe5ea; background: #fff; font-size: 0.88rem; font-weight: 400; }
.ds-sms__test { display: inline-flex; gap: 0.4rem; margin-left: auto; }
.ds-sms__grid { display: grid; grid-template-columns: minmax(0, 1fr) minmax(0, 1.15fr); gap: 1rem; align-items: start; }
.ds-sms__kind { display: flex; align-items: center; gap: 0.7rem; padding: 0.65rem 0.75rem; border-radius: 0.75rem; background: #f6f8fa; }
.ds-sms__kind.is-sel { background: #fff8e6; box-shadow: inset 0 0 0 2px #d4a72c; }
.ds-sms__kind > small { color: #6b7b88; font-size: 0.75rem; white-space: nowrap; }
.ds-sms__kindtext { flex: 1; display: flex; flex-direction: column; text-align: left; font-size: 0.88rem; }
.ds-sms__kindtext small { color: #5b6b78; font-size: 0.75rem; }
.ds-sms__switch { width: 2.5rem; height: 1.5rem; flex: none; padding: 0.15rem; border-radius: 999px; background: #c9d1d8; display: flex; justify-content: flex-start; }
.ds-sms__switch.is-on { background: #17895e; justify-content: flex-end; }
.ds-sms__switch i { width: 1.2rem; height: 1.2rem; border-radius: 50%; background: #fff; box-shadow: 0 1px 2px rgb(0 0 0 / .2); }
.ds-sms__text { height: auto; padding: 0.7rem 0.8rem; line-height: 1.5; font-family: ui-monospace, Menlo, monospace; resize: vertical; width: 100%; }
.ds-sms__blanks { display: flex; flex-wrap: wrap; gap: 0.3rem; }
.ds-sms__blanks em { font-style: normal; padding: 0.1rem 0.5rem; border-radius: 999px; background: #f2efff; color: #4b3aa8; font-size: 0.7rem; font-weight: 800; }
.ds-sms__ai { display: flex; flex-wrap: wrap; gap: 0.35rem; align-items: center; }
.ds-sms__ai button { height: 2.1rem; padding: 0 0.75rem; border-radius: 0.55rem; background: #f2efff; color: #4b3aa8; font-weight: 800; font-size: 0.8rem; }
.ds-sms__ai small { color: #6b7b88; font-size: 0.75rem; }
.ds-sms__ainote { display: flex; align-items: center; gap: 0.6rem; padding: 0.6rem 0.75rem; border-radius: 0.65rem; background: #f2efff; color: #4b3aa8; font-size: 0.82rem; font-weight: 700; }
.ds-sms__ainote button { margin-left: auto; padding: 0.25rem 0.6rem; border-radius: 0.45rem; background: #fff; font-weight: 800; }
.ds-sms__checks { display: flex; flex-direction: column; gap: 0.3rem; }
.ds-sms__checks span { padding: 0.4rem 0.6rem; border-radius: 0.5rem; font-size: 0.8rem; }
.ds-sms__checks .is-ok { background: #e5f6ee; color: #0f5c3f; } .ds-sms__checks .is-warn { background: #fff1d6; color: #7a5200; }
.ds-sms__label { font-size: 0.82rem; margin-top: 0.3rem; }
.ds-sms__phone { display: flex; flex-direction: column; gap: 0.4rem; padding: 0.8rem; border-radius: 1rem; background: #eef1f4; }
.ds-sms__phone small { text-align: center; font-size: 0.7rem; color: #6b7b88; }
.ds-sms__phone span { align-self: flex-start; max-width: 92%; padding: 0.6rem 0.75rem; border-radius: 1rem 1rem 1rem 0.3rem; background: #fff; font-size: 0.88rem; line-height: 1.45; color: #0e2433; }
.ds-sms__other { display: grid; grid-template-columns: 5rem 1fr; gap: 0.6rem; padding: 0.5rem 0.7rem; border-radius: 0.6rem; background: #f6f8fa; text-align: left; font-size: 0.8rem; }
.ds-sms__other span { color: #33424e; }
.ds-tm__stats.is-five { grid-template-columns: repeat(5, minmax(0, 1fr)); }
.ds-tm__stats b em { font-style: normal; font-size: 0.75rem; color: #6b7b88; font-weight: 400; }
.ds-tm__stats b.is-bad { color: #b3261e; }
.ds-tm__ainote { display: flex; flex-direction: column; gap: 0.1rem; margin-top: 0.3rem; padding: 0.5rem 0.65rem; border-radius: 0.55rem; background: #f2efff; color: #2c2470; font-size: 0.8rem; line-height: 1.45; }
.ds-tm__ainote small { color: #4b3aa8; font-weight: 800; font-size: 0.7rem; }
.ds-tm__aiacts { display: flex; flex-wrap: wrap; gap: 0.3rem; margin-top: 0.25rem; }
.ds-tm__aiacts i { font-style: normal; padding: 0.15rem 0.5rem; border-radius: 0.4rem; background: #eef1f4; font-size: 0.72rem; font-weight: 700; }
.ds-tm__daytext { background: #f2efff; }
.ds-tm__daytext small { color: #4b3aa8; font-weight: 800; font-size: 0.75rem; }
.ds-tm__daytext p { margin: 0; font-size: 0.98rem; line-height: 1.55; color: #2c2470; }
.ds-tm__daygrid { display: grid; grid-template-columns: repeat(auto-fill, minmax(17rem, 1fr)); gap: 0.6rem; }
.ds-tm__daycard { display: flex; flex-direction: column; align-items: flex-start; gap: 0.25rem; padding: 0.8rem; border-radius: 0.9rem; background: #fff; box-shadow: 0 0 0 1px #e6ebef; text-align: left; }
.ds-tm__daycard.is-sel { background: #fff8e6; box-shadow: inset 0 0 0 2px #d4a72c; }
.ds-tm__daycard > span:first-child { display: flex; justify-content: space-between; width: 100%; }
.ds-tm__daycard small { color: #5b6b78; font-size: 0.78rem; }
.ds-tm__daycard em { font-style: normal; padding: 0.1rem 0.5rem; border-radius: 999px; font-size: 0.7rem; font-weight: 800; }
.ds-tm__daycard em.is-ok { background: #e5f6ee; color: #17895e; } .ds-tm__daycard em.is-mid { background: #eef4fb; color: #1f5f9e; } .ds-tm__daycard em.is-warn { background: #fff1d6; color: #9a6400; }
.ds-tm__daynums { display: grid; grid-template-columns: repeat(4, 1fr); gap: 0.25rem; width: 100%; margin-top: 0.2rem; }
.ds-tm__daynums i { font-style: normal; display: flex; flex-direction: column; padding: 0.35rem; border-radius: 0.45rem; background: #f6f8fa; font-size: 0.65rem; color: #6b7b88; }
.ds-tm__daynums b { font-size: 0.85rem; color: #0e2433; }
.ds-tm__aibox { margin: 0; display: flex; flex-direction: column; gap: 0.15rem; padding: 0.7rem 0.85rem; border-radius: 0.7rem; background: #f2efff; color: #2c2470; line-height: 1.55; }
.ds-tm__aibox small { color: #4b3aa8; font-weight: 800; font-size: 0.7rem; }
.ds-tm__goodbad { display: grid; grid-template-columns: 1fr 1fr; gap: 0.6rem; }
.ds-tm__goodbad span { display: flex; flex-direction: column; padding: 0.6rem 0.75rem; border-radius: 0.6rem; font-size: 0.82rem; line-height: 1.45; }
.ds-tm__goodbad .is-ok { background: #e5f6ee; color: #0f5c3f; } .ds-tm__goodbad .is-warn { background: #fff1d6; color: #7a5200; }
.dark .ds-sms__kind, .dark .ds-sms__other, .dark .ds-tm__daycard, .dark .ds-tm__daynums i { background: rgb(255 255 255 / .05); color: #e6edf3; box-shadow: none; }
.dark .ds-sms__fields input, .dark .ds-sms__fields select, .dark .ds-sms__test input, .dark .ds-sms__text { background: rgb(255 255 255 / .06); color: #e6edf3; }
@media (max-width: 1100px) { .ds-sms__grid, .ds-sms__providers { grid-template-columns: 1fr; } .ds-tm__stats.is-five { grid-template-columns: repeat(2, 1fr); } }

/* ============================== Help guide ============================== */
.ds-help { --h-ink: var(--ds-navy); --h-muted: #5b6b77; --h-card: #fff; --h-line: rgb(14 36 51 / 0.1); --h-soft: #f3f6f8; --h-accent: var(--ds-signal);
    display: flex; flex-direction: column; gap: 1rem; color: var(--h-ink); max-width: 60rem; }
.dark .ds-help { --h-ink: #e6edf3; --h-muted: #93a5b3; --h-card: #10283a; --h-line: rgb(255 255 255 / 0.09); --h-soft: rgb(255 255 255 / 0.04); }
.ds-help button { cursor: pointer; }
.ds-help__hero { display: flex; align-items: flex-start; justify-content: space-between; gap: 1rem; flex-wrap: wrap; }
.ds-help__hero h1 { font-size: 1.75rem; font-weight: 800; letter-spacing: -0.02em; line-height: 1.15; margin: 0; }
.ds-help__hero p { margin: 0.3rem 0 0; color: var(--h-muted); }
.ds-help__lang { display: inline-flex; padding: 0.2rem; border-radius: 999px; background: var(--h-soft); box-shadow: inset 0 0 0 1px var(--h-line); flex: none; }
.ds-help__lang button { padding: 0.3rem 0.8rem; border-radius: 999px; font-size: 0.8rem; font-weight: 700; color: var(--h-muted); }
.ds-help__lang button.is-on { background: var(--ds-navy); color: #fff; }
.dark .ds-help__lang button.is-on { background: var(--ds-signal); color: #0e2433; }
.ds-help__search { display: flex; align-items: center; gap: 0.5rem; padding: 0.4rem 0.4rem 0.4rem 0.9rem; border-radius: 1rem; background: var(--h-card); box-shadow: 0 0 0 1px var(--h-line), 0 6px 20px -12px rgb(14 36 51 / 0.35); }
.ds-help__search:focus-within { box-shadow: 0 0 0 2px var(--ds-signal), 0 6px 20px -12px rgb(14 36 51 / 0.35); }
.ds-help__search-icon { color: var(--h-muted); display: flex; }
.ds-help__search input { flex: 1; min-width: 0; border: 0; background: transparent; font-size: 1rem; padding: 0.55rem 0; color: inherit; outline: none; box-shadow: none; }
.ds-help__search input::-webkit-search-cancel-button { display: none; }
.ds-help__clear { width: 2rem; height: 2rem; border-radius: 50%; color: var(--h-muted); font-size: 1.2rem; }
.ds-help__ask { padding: 0.6rem 1.1rem; border-radius: 0.75rem; font-weight: 800; background: var(--ds-navy); color: #fff; white-space: nowrap; }
.dark .ds-help__ask { background: var(--ds-signal); color: #0e2433; }
.ds-help__tries { display: flex; flex-wrap: wrap; align-items: center; gap: 0.4rem; margin: -0.25rem 0 0; font-size: 0.85rem; color: var(--h-muted); }
.ds-help__tries button { padding: 0.3rem 0.7rem; border-radius: 999px; background: var(--h-soft); box-shadow: inset 0 0 0 1px var(--h-line); color: var(--h-ink); }
.ds-help__tries button:hover { box-shadow: inset 0 0 0 1px var(--ds-signal); }
.ds-help__ai { display: flex; gap: 0.85rem; align-items: flex-start; padding: 1rem 1.1rem; border-radius: 1rem; background: linear-gradient(120deg, rgb(246 190 0 / 0.16), rgb(246 190 0 / 0.04)); box-shadow: inset 0 0 0 1px rgb(246 190 0 / 0.45); }
.ds-help__ai.is-off { background: var(--h-soft); box-shadow: inset 0 0 0 1px var(--h-line); }
.ds-help__ai-icon { font-size: 1.4rem; line-height: 1; }
.ds-help__ai strong { display: block; font-weight: 800; }
.ds-help__ai p { margin: 0.2rem 0 0; color: var(--h-muted); font-size: 0.9rem; }
.ds-help__answer { padding: 1rem 1.1rem; border-radius: 1rem; background: var(--h-card); box-shadow: 0 0 0 1px var(--h-line); }
.ds-help__answer.is-ai { box-shadow: inset 4px 0 0 var(--ds-signal), 0 0 0 1px var(--h-line); }
.ds-help__answer small { font-size: 0.75rem; font-weight: 800; color: var(--h-muted); }
.ds-help__answer p { margin: 0.35rem 0 0.6rem; font-size: 1.02rem; line-height: 1.5; }
.ds-help__answer-open { font-weight: 800; color: var(--ds-navy); text-decoration: underline; text-underline-offset: 3px; text-align: left; }
.dark .ds-help__answer-open { color: var(--ds-signal); }
.ds-help__results, .ds-help__related { display: flex; flex-direction: column; gap: 0.4rem; }
.ds-help h3 { font-size: 0.85rem; font-weight: 800; color: var(--h-muted); margin: 0.25rem 0; }
.ds-help__muted { color: var(--h-muted); font-size: 0.9rem; margin: 0; }
.ds-help__row { display: flex; align-items: center; gap: 0.8rem; width: 100%; padding: 0.75rem 0.9rem; border-radius: 0.9rem; background: var(--h-card); box-shadow: 0 0 0 1px var(--h-line); text-align: left; color: inherit; }
.ds-help__row:hover { box-shadow: 0 0 0 1px var(--ds-signal); }
.ds-help__row-icon { width: 2.25rem; height: 2.25rem; display: grid; place-items: center; border-radius: 0.7rem; background: var(--h-soft); flex: none; font-size: 1.1rem; }
.ds-help__row-text { flex: 1; min-width: 0; display: flex; flex-direction: column; gap: 0.1rem; }
.ds-help__row-text strong { font-weight: 750; }
.ds-help__row-text small { color: var(--h-muted); font-size: 0.82rem; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.ds-help__row-n { font-size: 0.75rem; color: var(--h-muted); white-space: nowrap; }
.ds-help__chev { color: var(--h-muted); font-size: 1.2rem; }
.ds-help__topics { display: grid; grid-template-columns: repeat(auto-fill, minmax(16rem, 1fr)); gap: 0.75rem; }
.ds-help__topic { padding: 1rem; border-radius: 1rem; background: var(--h-card); box-shadow: 0 0 0 1px var(--h-line); }
.ds-help__topic h3 { display: flex; align-items: center; gap: 0.45rem; color: var(--h-ink); font-size: 0.95rem; margin: 0 0 0.5rem; }
.ds-help__topic h3 small { margin-left: auto; font-size: 0.75rem; color: var(--h-muted); font-weight: 700; }
.ds-help__topic ul { list-style: none; margin: 0; padding: 0; display: flex; flex-direction: column; }
.ds-help__topic li button { width: 100%; text-align: left; padding: 0.35rem 0; font-size: 0.9rem; color: inherit; border-top: 1px solid var(--h-line); }
.ds-help__topic li:first-child button { border-top: 0; }
.ds-help__topic li button:hover { color: #b48800; }
.dark .ds-help__topic li button:hover { color: var(--ds-signal); }
.ds-help__bar { display: flex; align-items: center; gap: 0.6rem; }
.ds-help__bar > .ds-help__lang { margin-left: auto; }
.ds-help__bar-title { font-size: 1.15rem; font-weight: 800; }
.ds-help__back { font-weight: 800; color: var(--h-ink); padding: 0.35rem 0.2rem; }
.ds-help__x { width: 2.2rem; height: 2.2rem; border-radius: 50%; background: var(--h-soft); font-size: 1.3rem; line-height: 1; color: var(--h-ink); }
.ds-help__guide { display: flex; flex-direction: column; gap: 1rem; }
.ds-help__ghead { display: flex; align-items: flex-start; gap: 0.9rem; flex-wrap: wrap; }
.ds-help__ghead > div { flex: 1; min-width: 14rem; }
.ds-help__gicon { width: 3rem; height: 3rem; display: grid; place-items: center; border-radius: 0.9rem; font-size: 1.5rem; background: rgb(246 190 0 / 0.18); flex: none; }
.ds-help__ghead h2 { font-size: 1.45rem; font-weight: 800; letter-spacing: -0.015em; line-height: 1.2; margin: 0; }
.ds-help__ghead p { margin: 0.3rem 0 0; color: var(--h-muted); line-height: 1.5; }
.ds-help__doit { padding: 0.6rem 1rem; border-radius: 0.75rem; background: var(--ds-signal); color: #0e2433; font-weight: 800; white-space: nowrap; }
.ds-help__when, .ds-help__result { margin: 0; padding: 0.75rem 0.9rem; border-radius: 0.8rem; background: var(--h-soft); line-height: 1.5; }
.ds-help__when strong, .ds-help__result strong { display: block; font-size: 0.8rem; color: var(--h-muted); }
.ds-help__result { background: rgb(23 137 94 / 0.1); }
.ds-help__result strong { color: var(--ds-ok); }
.ds-help__steps { list-style: none; margin: 0; padding: 0; display: flex; flex-direction: column; gap: 0; }
.ds-help__steps li { display: flex; gap: 0.9rem; padding-bottom: 1.1rem; position: relative; }
.ds-help__steps li:not(:last-child)::before { content: ''; position: absolute; left: 0.95rem; top: 2.1rem; bottom: 0.2rem; width: 2px; background: var(--h-line); }
.ds-help__n { width: 1.9rem; height: 1.9rem; flex: none; display: grid; place-items: center; border-radius: 50%; background: var(--ds-navy); color: #fff; font-weight: 800; font-size: 0.9rem; }
.dark .ds-help__n { background: var(--ds-signal); color: #0e2433; }
.ds-help__steps strong { display: block; font-weight: 800; margin-top: 0.2rem; }
.ds-help__steps p { margin: 0.2rem 0 0; line-height: 1.55; max-width: 40rem; }
.ds-help__shot { display: block; width: fit-content; margin-top: 0.6rem; max-width: min(100%, 26rem); border-radius: 0.8rem; overflow: hidden; box-shadow: 0 0 0 1px var(--h-line), 0 8px 24px -14px rgb(0 0 0 / 0.5); }
.ds-help__shot img { display: block; max-width: 100%; max-height: 30rem; width: auto; height: auto; }
.ds-help__problems details { border-radius: 0.8rem; background: var(--h-card); box-shadow: 0 0 0 1px var(--h-line); margin-bottom: 0.4rem; }
.ds-help__problems summary { padding: 0.7rem 0.9rem; font-weight: 700; cursor: pointer; }
.ds-help__problems details p { margin: 0; padding: 0 0.9rem 0.8rem; line-height: 1.5; color: var(--h-muted); }
.ds-help__vote { display: flex; align-items: center; gap: 0.5rem; flex-wrap: wrap; padding-top: 0.75rem; border-top: 1px solid var(--h-line); font-size: 0.9rem; color: var(--h-muted); }
.ds-help__vote button { padding: 0.35rem 0.8rem; border-radius: 999px; background: var(--h-soft); box-shadow: inset 0 0 0 1px var(--h-line); color: var(--h-ink); font-weight: 700; }
.ds-help__center-link { margin-top: auto; padding-top: 0.75rem; font-weight: 800; font-size: 0.9rem; color: var(--h-muted); }
/* "?" in the top bar */
.ds-help-q { width: 2.1rem; height: 2.1rem; border-radius: 50%; display: grid; place-items: center; font-weight: 900; font-size: 1rem; color: var(--ds-navy); background: rgb(246 190 0 / 0.25); box-shadow: inset 0 0 0 1px rgb(246 190 0 / 0.7); margin-right: 0.35rem; }
.ds-help-q:hover { background: var(--ds-signal); }
.dark .ds-help-q { color: var(--ds-signal); background: rgb(246 190 0 / 0.12); }
/* the panel that "?" opens */
.ds-help-drawer { position: fixed; inset: 0; z-index: 60; display: flex; justify-content: flex-end; }
.ds-help-drawer__shade { position: absolute; inset: 0; background: rgb(6 16 24 / 0.45); border: 0; }
.ds-help-drawer__panel { position: relative; width: min(30rem, 100%); max-width: none; height: 100%; overflow-y: auto; box-sizing: border-box; padding: 1.1rem 1.2rem 1.5rem; background: #f7f9fa; box-shadow: -20px 0 50px -20px rgb(0 0 0 / 0.45); animation: help-in .22s ease-out; }
.dark .ds-help-drawer__panel { background: #0b1c28; }
@keyframes help-in { from { transform: translateX(24px); opacity: 0; } to { transform: none; opacity: 1; } }
.ds-help-drawer__panel .ds-help__topics { grid-template-columns: 1fr; }
.ds-help-drawer__panel .ds-help__shot { max-width: 100%; }
/* Scan app and Driver app: the whole phone screen, dark like the apps */
.ds-help-drawer.is-phone .ds-help-drawer__panel { width: 100%; max-width: 34rem; margin: 0 auto; box-shadow: none; animation: sa-up .25s ease-out;
    padding: calc(env(safe-area-inset-top) + 1rem) 1.2rem calc(env(safe-area-inset-bottom) + 1.5rem);
    --h-ink: #eef3f6; --h-muted: #8fa3b1; --h-card: rgb(255 255 255 / 0.05); --h-line: rgb(255 255 255 / 0.08); --h-soft: rgb(255 255 255 / 0.05); }
.ds-help-drawer.is-phone { background: radial-gradient(120% 70% at 0% 0%, #15293a 0%, #0a1219 55%); justify-content: center; }
.ds-help-drawer.is-phone .ds-help-drawer__panel { background: transparent; }
.ds-help-drawer.is-phone .ds-help__lang button.is-on, .ds-help-drawer.is-phone .ds-help__ask, .ds-help-drawer.is-phone .ds-help__n { background: var(--ds-signal); color: #0a1219; }
.ds-help-drawer.is-phone .ds-help__answer-open { color: var(--ds-signal); }
.ds-help-drawer.is-phone .ds-help__search { box-shadow: inset 0 0 0 1px rgb(255 255 255 / 0.12); }
.ds-help-drawer.is-phone .ds-help__row, .ds-help-drawer.is-phone .ds-help__topic li button { min-height: 2.75rem; }
.ds-help-drawer.is-phone .ds-help__topic li button:hover { color: var(--ds-signal); }
.ds-help-drawer.is-phone .ds-help__row-text small { white-space: normal; }
.ds-sa__help { display: grid; place-items: center; width: 2.5rem; height: 2.5rem; border-radius: 50%; flex: none; font-weight: 900; font-size: 1.05rem; color: var(--sa-gold); background: rgb(246 190 0 / 0.12); box-shadow: inset 0 0 0 1px rgb(246 190 0 / 0.35); }
.ds-sa__hello .ds-sa__help { margin-left: auto; margin-right: -0.4rem; }
.ds-sa__title--help { flex-direction: row; align-items: center; justify-content: space-between; }
.ds-sa__title--help > span { display: flex; flex-direction: column; gap: 0.25rem; }
@media (max-width: 40rem) { .ds-help__row-n { display: none; } .ds-help__hero h1 { font-size: 1.45rem; } }
@media (prefers-reduced-motion: reduce) { .ds-help-drawer__panel { animation: none !important; } }

/* ------------------------------------------------------------------ Fuel (office) */
.ds-fu { display: flex; flex-direction: column; gap: 1rem; }
.ds-fu__top { display: flex; flex-wrap: wrap; align-items: center; justify-content: space-between; gap: 0.75rem; }
.ds-fu__month, .ds-fu__form select, .ds-fu__form input[type=text], .ds-fu__tr select, .ds-fu__tr input { height: 2.25rem; padding: 0 0.7rem; border-radius: 0.55rem; border: 1px solid #d5dde3; background: #fff; font-size: 0.85rem; color: inherit; }
.dark .ds-fu__month, .dark .ds-fu__form select, .dark .ds-fu__form input[type=text], .dark .ds-fu__tr select, .dark .ds-fu__tr input { background: #0b1d2a; border-color: rgb(255 255 255 / .12); }
.ds-fu .ds-tm__stats em { display: block; }
.ds-fu .is-bad { color: #c8372d; }
.ds-fu .is-ok { color: #17895e; }
.dark .ds-fu .is-bad { color: #ff8a7e; }
.dark .ds-fu .is-ok { color: #4fd3a0; }
.ds-fu__alertbar { text-align: left; padding: 0.7rem 1rem; border-radius: 0.75rem; background: #fff4e0; color: #7a4a00; font-weight: 700; font-size: 0.88rem; }
.dark .ds-fu__alertbar { background: rgb(240 169 59 / .14); color: #f6c46b; }
.ds-fu__table { padding: 0.25rem 0; overflow-x: auto; }
.ds-fu__tr { display: grid; gap: 0.75rem; align-items: center; width: 100%; padding: 0.65rem 1rem; text-align: left; font-size: 0.88rem; border-top: 1px solid rgb(0 0 0 / .06); min-width: 40rem; }
.dark .ds-fu__tr { border-color: rgb(255 255 255 / .07); }
.ds-fu__tr.is-head { border-top: 0; font-size: 0.72rem; font-weight: 700; color: #6b7b88; }
button.ds-fu__tr:hover { background: rgb(0 0 0 / .025); }
.dark button.ds-fu__tr:hover { background: rgb(255 255 255 / .03); }
.ds-fu__tr small { display: block; font-size: 0.74rem; color: #6b7b88; }
.ds-fu__tr.is-trucks { grid-template-columns: 2fr 1fr 1fr 1.2fr 1fr 1.6fr; }
.ds-fu__tr.is-weeks { grid-template-columns: 1fr 1fr 1fr; min-width: 0; }
.ds-fu__tr.is-vat { grid-template-columns: 0.7fr 2fr 1fr 1fr 1fr 1fr 1fr; }
.ds-fu__tr.is-set { grid-template-columns: 2fr 1fr 1fr 1fr; }
.ds-fu__chg { margin-left: 0.35rem; font-style: normal; font-size: 0.74rem; font-weight: 700; color: #6b7b88; }
.ds-fu__filter { margin: 0; font-size: 0.88rem; }
.ds-fu__filter button, .ds-fu__link { text-decoration: underline; color: #1d6fb8; }
.ds-fu__fills { display: flex; flex-direction: column; gap: 0.6rem; }
.ds-fu__fill { display: grid; grid-template-columns: 4.5rem 1fr auto; gap: 1rem; align-items: center; padding: 0.75rem 1rem; }
.ds-fu__photo { width: 4.5rem; height: 4.5rem; border-radius: 0.6rem; overflow: hidden; background: #eef2f5; display: grid; place-items: center; font-size: 0.7rem; color: #8a99a5; }
.dark .ds-fu__photo { background: rgb(255 255 255 / .05); }
.ds-fu__photo img { width: 100%; height: 100%; object-fit: cover; }
.ds-fu__fillmain { display: flex; flex-direction: column; gap: 0.2rem; min-width: 0; }
.ds-fu__fillmain small { color: #6b7b88; font-size: 0.78rem; }
.ds-fu__chips { display: flex; flex-wrap: wrap; gap: 0.3rem; margin-top: 0.2rem; }
.ds-fu__chips em, .ds-fu__line em { font-style: normal; font-size: 0.72rem; font-weight: 700; padding: 0.15rem 0.5rem; border-radius: 999px; background: #eef2f5; color: #3d4f5c; }
.dark .ds-fu__chips em, .dark .ds-fu__line em { background: rgb(255 255 255 / .06); color: #c9d5de; }
.ds-fu__chips em.is-bad, .ds-fu__line em.is-bad { background: #fde8e6; }
.ds-fu__chips em.is-ok, .ds-fu__line em.is-ok { background: #e2f5ec; }
.dark .ds-fu__chips em.is-bad, .dark .ds-fu__line em.is-bad { background: rgb(255 107 94 / .14); }
.dark .ds-fu__chips em.is-ok, .dark .ds-fu__line em.is-ok { background: rgb(52 195 143 / .14); }
.ds-fu__fillnums { display: flex; flex-direction: column; align-items: flex-end; gap: 0.1rem; font-size: 0.8rem; color: #6b7b88; }
.ds-fu__fillnums b { font-size: 1.05rem; color: inherit; }
.ds-fu__fillnums b { color: #0e2433; }
.dark .ds-fu__fillnums b { color: #e6edf3; }
.ds-fu__alerts { display: flex; flex-direction: column; gap: 0.5rem; }
.ds-fu__alert { display: grid; grid-template-columns: 2.25rem 1fr auto; gap: 0.75rem; align-items: start; padding: 0.8rem 1rem; border-radius: 0.8rem; background: #fff8ec; box-shadow: inset 3px 0 0 #f0a93b; }
.ds-fu__alert.is-red { background: #fff1ef; box-shadow: inset 3px 0 0 #e0473b; }
.dark .ds-fu__alert { background: rgb(240 169 59 / .08); }
.dark .ds-fu__alert.is-red { background: rgb(255 107 94 / .09); }
.ds-fu__alert b { display: block; font-size: 0.9rem; }
.ds-fu__alert small { display: block; font-size: 0.8rem; color: #5b6b78; margin-top: 0.15rem; }
.dark .ds-fu__alert small { color: #a9b8c3; }
.ds-fu__alerticon { font-size: 1.25rem; line-height: 1.5rem; }
.ds-fu__when { white-space: nowrap; font-size: 0.74rem; color: #8a99a5; }
.ds-fu__two { display: grid; grid-template-columns: minmax(0, 1fr) minmax(0, 1.4fr); gap: 1rem; align-items: start; }
.ds-fu__two > section, .ds-fu__steps > section { padding: 1rem 1.15rem; display: flex; flex-direction: column; gap: 0.7rem; }
.ds-fu h3 { margin: 0; font-size: 0.98rem; font-weight: 800; }
.ds-fu__where { margin: 0; padding-left: 1.1rem; font-size: 0.82rem; list-style: disc; display: flex; flex-direction: column; gap: 0.2rem; }
.ds-fu__form { display: flex; flex-wrap: wrap; gap: 0.5rem; align-items: center; }
.ds-fu__form input[type=file] { font-size: 0.8rem; max-width: 100%; }
.ds-fu__form.is-stack { flex-direction: column; align-items: stretch; }
.ds-fu__form.is-stack label { display: flex; flex-direction: column; gap: 0.2rem; font-size: 0.78rem; color: #6b7b88; }
.ds-fu__err { margin: 0; color: #c8372d; font-size: 0.8rem; }
.ds-fu__counts { display: flex; flex-wrap: wrap; gap: 0.3rem; }
.ds-fu__counts button { padding: 0.25rem 0.65rem; border-radius: 999px; font-size: 0.75rem; font-weight: 700; background: #eef2f5; color: #3d4f5c; }
.ds-fu__counts button.is-on { background: #0e2433; color: #fff; }
.dark .ds-fu__counts button { background: rgb(255 255 255 / .06); color: #c9d5de; }
.dark .ds-fu__counts button.is-on { background: #e6edf3; color: #0e2433; }
.ds-fu__lines { display: flex; flex-direction: column; max-height: 32rem; overflow-y: auto; }
.ds-fu__line { display: grid; grid-template-columns: 1fr auto auto; gap: 0.75rem; align-items: center; padding: 0.5rem 0; border-top: 1px solid rgb(0 0 0 / .06); font-size: 0.84rem; }
.dark .ds-fu__line { border-color: rgb(255 255 255 / .07); }
.ds-fu__line small { color: #6b7b88; font-size: 0.75rem; }
.ds-fu__prices { display: grid; grid-template-columns: 1fr 1fr; gap: 0.6rem; }
.ds-fu__prices span { display: flex; flex-direction: column; padding: 0.75rem; border-radius: 0.7rem; background: #f3f6f8; }
.dark .ds-fu__prices span { background: rgb(255 255 255 / .04); }
.ds-fu__prices small, .ds-fu__prices em { font-size: 0.74rem; color: #6b7b88; font-style: normal; }
.ds-fu__prices b { font-size: 1.4rem; }
.ds-fu__vat { display: grid; grid-template-columns: repeat(3, minmax(0, 1fr)) auto; gap: 0.6rem; align-items: stretch; }
.ds-fu__vat > span { padding: 0.7rem 0.9rem; display: flex; flex-direction: column; gap: 0.1rem; }
.ds-fu__vat small, .ds-fu__vat em { font-size: 0.74rem; color: #6b7b88; font-style: normal; }
.ds-fu__vat b { font-size: 1.2rem; }
.ds-fu__vat > span.is-ok b { color: #17895e; }
.ds-fu__vat > span.is-bad b { color: #c8372d; }
.ds-fu__export { display: grid; place-items: center; padding: 0 1.1rem; border-radius: 0.75rem; background: #17895e; color: #fff; font-weight: 800; font-size: 0.88rem; }
.ds-fu__steps { display: grid; grid-template-columns: repeat(4, minmax(0, 1fr)); gap: 0.8rem; align-items: start; }
.ds-fu__num { display: inline-grid; place-items: center; width: 1.5rem; height: 1.5rem; margin-right: 0.35rem; border-radius: 50%; background: #0e2433; color: #fff; font-size: 0.75rem; }
.dark .ds-fu__num { background: #e6edf3; color: #0e2433; }
.ds-fu__calc { display: grid; grid-template-columns: auto 1fr; gap: 0.35rem 0.75rem; margin: 0; font-size: 0.84rem; }
.ds-fu__calc dt { color: #6b7b88; }
.ds-fu__calc dd { margin: 0; text-align: right; }
.ds-fu__calc small { display: block; font-size: 0.7rem; color: #8a99a5; }
.ds-fu__big { margin: 0; font-size: 1.9rem; font-weight: 800; letter-spacing: -0.02em; }
.ds-fu__hint { margin: 0; padding: 0.5rem 0.7rem; border-radius: 0.6rem; background: #eef5fb; font-size: 0.8rem; }
.dark .ds-fu__hint { background: rgb(90 168 255 / .1); }
@media (max-width: 1100px) { .ds-fu__two, .ds-fu__steps { grid-template-columns: 1fr; } .ds-fu__vat { grid-template-columns: 1fr 1fr; } }
@media (max-width: 640px) { .ds-fu__fill { grid-template-columns: 3.5rem 1fr; } .ds-fu__fillnums { grid-column: 2; align-items: flex-start; } .ds-fu__photo { width: 3.5rem; height: 3.5rem; } }

/* ------------------------------------------------------------------ Fuel (Driver app) */
.ds-fd__home { display: grid; grid-template-columns: 2.6rem 1fr auto; gap: 0.8rem; align-items: center; padding: 0.85rem 1rem; border-radius: 1.2rem; background: var(--sa-glass); box-shadow: inset 0 0 0 1px var(--sa-line); color: var(--sa-text); }
.ds-fd__home > span:first-child { display: grid; place-items: center; width: 2.6rem; height: 2.6rem; border-radius: 0.8rem; background: rgb(246 190 0 / .14); font-size: 1.3rem; }
.ds-fd__home b { display: block; font-size: 1rem; }
.ds-fd__home small { color: var(--sa-muted); font-size: 0.8rem; }
.ds-fd__top { display: grid; grid-template-columns: 2.5rem 1fr auto; gap: 0.75rem; align-items: center; }
.ds-fd__top > span:nth-child(2) { display: flex; flex-direction: column; }
.ds-fd__top small { color: var(--sa-muted); font-size: 0.8rem; }
.ds-fd__top strong { font-size: 1.5rem; font-weight: 700; letter-spacing: -0.02em; }
.ds-fd__back { display: grid; place-items: center; width: 2.5rem; height: 2.5rem; border-radius: 50%; background: rgb(255 255 255 / .06); color: var(--sa-text); font-size: 1.6rem; line-height: 1; }
.ds-fd__dots { display: flex; gap: 0.3rem; }
.ds-fd__dots i { width: 0.5rem; height: 0.5rem; border-radius: 50%; background: rgb(255 255 255 / .15); }
.ds-fd__dots i.is-done { background: var(--sa-ok); }
.ds-fd__dots i.is-on { background: var(--sa-gold); width: 1.3rem; border-radius: 999px; }
.ds-fd__cash { padding: 0.75rem 0.95rem; border-radius: 1rem; background: rgb(52 195 143 / .1); font-size: 0.9rem; }
.ds-fd__cash small { display: block; color: var(--sa-muted); font-size: 0.76rem; margin-top: 0.15rem; }
.ds-fd__intro { display: flex; flex-direction: column; align-items: center; text-align: center; gap: 0.5rem; margin-top: 1.5rem; }
.ds-fd__intro strong { font-size: 1.35rem; }
.ds-fd__intro p { margin: 0; color: var(--sa-muted); font-size: 0.92rem; max-width: 26rem; }
.ds-fd__big { display: grid; place-items: center; width: 5rem; height: 5rem; border-radius: 50%; background: rgb(255 255 255 / .06); font-size: 2.3rem; }
.ds-fd__big.is-ok { background: rgb(52 195 143 / .16); color: var(--sa-ok); font-weight: 800; }
.ds-fd__tin { padding: 0.6rem 0.8rem; border-radius: 0.8rem; background: rgb(246 190 0 / .1); color: var(--sa-text) !important; }
.ds-fd__actions { display: flex; flex-direction: column; gap: 0.6rem; margin-top: auto; }
.ds-fd__actions .ds-sa__primary, .ds-fd__actions .ds-sa__secondary { width: 100%; }
.ds-fd__thumb { display: grid; grid-template-columns: 4rem 1fr; gap: 0.8rem; align-items: center; padding: 0.5rem; border-radius: 1rem; background: var(--sa-glass); color: var(--sa-muted); font-size: 0.85rem; }
.ds-fd__thumb img { width: 4rem; height: 4rem; object-fit: cover; border-radius: 0.65rem; }
.ds-fd__odo { width: 100%; max-height: 14rem; object-fit: cover; border-radius: 1rem; }
.ds-fd__warn { padding: 0.7rem 0.9rem; border-radius: 0.9rem; background: rgb(240 169 59 / .14); color: #f6c46b; font-size: 0.88rem; }
.ds-fd__warn.is-bad { background: rgb(255 107 94 / .15); color: #ff9d93; }
.ds-fd__seg { display: grid; grid-auto-flow: column; grid-auto-columns: 1fr; gap: 0.3rem; padding: 0.3rem; border-radius: 1rem; background: rgb(255 255 255 / .05); }
.ds-fd__seg button { height: 2.9rem; border-radius: 0.75rem; color: var(--sa-muted); font-weight: 700; }
.ds-fd__seg button.is-on { background: var(--sa-gold); color: #0a1219; }
.ds-fd__seg.is-small button { height: 2.3rem; padding: 0 0.8rem; font-size: 0.85rem; }
.ds-fd__form { display: grid; grid-template-columns: 1fr 1fr; gap: 0.6rem; }
.ds-fd__form label { display: flex; flex-direction: column; gap: 0.25rem; }
.ds-fd__form label.is-wide, .ds-fd__form .ds-sa__err { grid-column: 1 / -1; }
.ds-fd__form small { font-size: 0.76rem; color: var(--sa-muted); }
.ds-fd__form input { height: 3rem; padding: 0 0.85rem; border-radius: 0.85rem; border: 0; background: rgb(255 255 255 / .07); color: var(--sa-text); font-size: 1rem; color-scheme: dark; }
.ds-fd__form input:focus { outline: 2px solid var(--sa-gold); }
.ds-fd__form .is-total input { height: 3.4rem; font-size: 1.35rem; font-weight: 700; }
.ds-fd__ask { display: flex; align-items: center; justify-content: space-between; gap: 0.75rem; font-size: 0.9rem; }
.ds-fd__kml { display: grid; grid-template-columns: 1fr 1fr; border-radius: 1rem; background: var(--sa-glass); box-shadow: inset 0 0 0 1px var(--sa-line); }
.ds-fd__kml span { display: flex; flex-direction: column; padding: 0.8rem 1rem; }
.ds-fd__kml span + span { box-shadow: inset 1px 0 0 var(--sa-line); }
.ds-fd__kml small { color: var(--sa-muted); font-size: 0.76rem; }
.ds-fd__kml b { font-size: 1.4rem; }
.ds-fd__btn { display: grid; place-items: center; margin-top: auto; }

/* ------------------------------------------------------------------ Warehouse sections, sets, truck waiting (Scan app) */
.ds-sx__tile { display: flex; flex-direction: column; align-items: center; gap: 0.15rem; padding: 0.9rem 1rem; border-radius: 1.2rem; background: var(--sx, #1d6fb8); color: #fff; text-align: center; animation: ds-sx-in .2s ease-out; }
.ds-sx__tile small { font-size: 0.8rem; font-weight: 700; opacity: .85; }
.ds-sx__tile strong { font-size: 3.6rem; line-height: 1; font-weight: 900; letter-spacing: -0.02em; }
.ds-sx__tile span { font-size: 1.05rem; font-weight: 800; }
.ds-sx__tile em { font-style: normal; font-size: 0.8rem; opacity: .9; }
.ds-sx__tile.is-truck strong { font-size: 3.6rem; letter-spacing: 0.02em; }
.ds-sx__setrows { list-style: none; margin: 0.25rem 0 0; padding: 0; display: flex; flex-direction: column; gap: 0.3rem; font-size: 0.8rem; color: var(--sa-text); }
.ds-sx__setrows li { display: grid; grid-template-columns: 1.4rem 1fr; }
.ds-sx__setadd { margin-top: 0.35rem; min-height: 2.8rem; border-radius: 0.75rem; background: #f6be00; color: #0a1219; font-weight: 800; font-size: 0.9rem; padding: 0 0.8rem; }
.ds-sx__here { display: flex; justify-content: space-between; align-items: center; gap: 0.5rem; padding: 0.55rem 0.8rem; border-radius: 0.8rem; background: rgb(246 140 0 / .16); color: #ffd39a; font-size: 0.85rem; }
@keyframes ds-sx-in { from { transform: scale(.96); opacity: .4; } to { transform: none; opacity: 1; } }
@media (prefers-reduced-motion: reduce) { .ds-sx__tile { animation: none; } }
.ds-sx__set { display: flex; flex-direction: column; gap: 0.35rem; padding: 0.7rem 0.9rem; border-radius: 1rem; background: rgb(255 255 255 / .06); font-size: 0.92rem; }
.ds-sx__set small { color: var(--sa-muted); font-size: 0.8rem; }
.ds-sx__set.is-done { background: rgb(52 195 143 / .14); }
.ds-sx__set.is-split { background: rgb(240 169 59 / .14); }
.ds-sx__set.is-split small { color: #f6c46b; }
.ds-sx__dots { display: flex; gap: 0.25rem; }
.ds-sx__dots i { flex: 1; max-width: 2.2rem; height: 0.4rem; border-radius: 999px; background: rgb(255 255 255 / .15); }
.ds-sx__dots i.is-on { background: var(--sa-ok); }
.ds-sx__link { align-self: center; padding: 0.35rem 0.6rem; color: var(--sa-gold); font-size: 0.88rem; font-weight: 700; text-decoration: underline; text-underline-offset: 3px; }
.ds-sx__team { display: flex; flex-wrap: wrap; gap: 0.35rem; }
.ds-sx__team span { padding: 0.25rem 0.65rem; border-radius: 999px; background: rgb(255 255 255 / .06); font-size: 0.8rem; color: var(--sa-muted); }
.ds-sx__team span.is-me { color: var(--sa-gold); box-shadow: inset 0 0 0 1px rgb(246 190 0 / .4); }
.ds-sx__team b { color: var(--sa-text); margin-left: 0.2rem; }
.ds-sx__truck { display: flex; flex-direction: column; gap: 0.5rem; padding: 0.75rem 0.9rem; border-radius: 1rem; background: rgb(232 89 12 / .16); box-shadow: inset 0 0 0 1px rgb(232 89 12 / .5); }
.ds-sx__truck.is-paused { background: rgb(255 255 255 / .05); box-shadow: inset 0 0 0 1px var(--sa-line); }
.ds-sx__truckhead { display: flex; justify-content: space-between; align-items: center; gap: 0.5rem; font-size: 0.9rem; }
.ds-sx__truckhead button { padding: 0.3rem 0.6rem; border-radius: 0.6rem; background: rgb(255 255 255 / .1); color: var(--sa-text); font-size: 0.78rem; font-weight: 700; margin-left: 0.25rem; }
.ds-sx__truckn { display: grid; grid-template-columns: repeat(3, 1fr); gap: 0.4rem; font-size: 0.74rem; color: var(--sa-muted); }
.ds-sx__truckn b { display: block; font-size: 1.15rem; color: var(--sa-text); }
.ds-sx__picker { display: flex; flex-direction: column; gap: 0.45rem; padding: 0.8rem; border-radius: 1rem; background: rgb(255 255 255 / .05); }
.ds-sx__picker > button:not(.ds-sx__link) { display: flex; flex-direction: column; align-items: flex-start; padding: 0.65rem 0.8rem; border-radius: 0.8rem; background: rgb(255 255 255 / .07); color: var(--sa-text); text-align: left; }
.ds-sx__picker small, .ds-sx__picker p { color: var(--sa-muted); font-size: 0.8rem; margin: 0; }
.ds-sx__open { display: flex; flex-direction: column; gap: 0.6rem; width: 100%; padding: 0.9rem; border-radius: 1rem; background: rgb(240 169 59 / .1); box-shadow: inset 0 0 0 1px rgb(240 169 59 / .4); text-align: left; }
.ds-sx__open > small { color: var(--sa-muted); font-size: 0.78rem; }
.ds-sx__openrow { display: flex; flex-direction: column; gap: 0.35rem; font-size: 0.9rem; }
.ds-sx__miss { display: flex; flex-direction: column; gap: 0.3rem; padding: 0.5rem 0.6rem; border-radius: 0.7rem; background: rgb(255 255 255 / .05); }
.ds-sx__miss small { color: var(--sa-muted); }
.ds-sx__why { display: flex; flex-wrap: wrap; gap: 0.3rem; }
.ds-sx__why button { padding: 0.3rem 0.55rem; border-radius: 999px; background: rgb(255 255 255 / .08); color: var(--sa-muted); font-size: 0.74rem; font-weight: 700; }
.ds-sx__why button.is-on { background: var(--sa-gold); color: #0a1219; }

/* ------------------------------------------------------------------ Settings · Warehouse sections */
.ds-ws { display: flex; flex-direction: column; gap: 1rem; }
.ds-ws__top { display: flex; flex-wrap: wrap; justify-content: space-between; align-items: flex-end; gap: 0.75rem; }
.ds-ws__wh { display: flex; flex-direction: column; gap: 0.25rem; font-size: 0.8rem; color: #6b7b88; }
.ds-ws__acts { display: flex; gap: 0.5rem; flex-wrap: wrap; }
.ds-ws select, .ds-ws input[type=text], .ds-ws textarea { min-height: 2.25rem; padding: 0.35rem 0.6rem; border-radius: 0.55rem; border: 1px solid #d5dde3; background: #fff; font-size: 0.85rem; color: inherit; width: 100%; box-sizing: border-box; }
.dark .ds-ws select, .dark .ds-ws input[type=text], .dark .ds-ws textarea { background: #0b1d2a; border-color: rgb(255 255 255 / .12); }
.ds-ws__list { padding: 0.25rem 0; overflow-x: auto; }
.ds-ws__row { display: grid; grid-template-columns: 7.5rem 1.2fr 0.9fr 1.3fr 2fr 4rem 2rem; gap: 0.6rem; align-items: center; padding: 0.6rem 1rem; border-top: 1px solid rgb(0 0 0 / .06); min-width: 62rem; }
.dark .ds-ws__row { border-color: rgb(255 255 255 / .07); }
.ds-ws__row.is-head { border-top: 0; font-size: 0.72rem; font-weight: 700; color: #6b7b88; }
.ds-ws__code { display: grid; grid-template-columns: 2.6rem 1fr; gap: 0.3rem; align-items: center; }
.ds-ws__code input { text-align: center; font-weight: 900; font-size: 1.05rem !important; color: #fff !important; background: var(--c) !important; border-color: var(--c) !important; }
.ds-ws__code select { font-size: 0.7rem !important; padding: 0.2rem !important; }
.ds-ws__muted { color: #6b7b88; font-size: 0.8rem; margin: 0; }
.ds-ws__del { width: 2rem; height: 2rem; border-radius: 0.5rem; color: #c8372d; }
.ds-ws__del:hover { background: #fde8e6; }
.ds-ws__empty { padding: 1.25rem; display: flex; flex-direction: column; align-items: flex-start; gap: 0.75rem; }
.ds-ws__empty p { margin: 0; color: #6b7b88; }
.ds-ws__err { margin: 0.5rem 1rem; color: #c8372d; font-size: 0.85rem; }
.ds-ws__two { display: grid; grid-template-columns: 1fr 1fr; gap: 1rem; }
.ds-ws__box { padding: 1rem 1.15rem; display: flex; flex-direction: column; gap: 0.6rem; }
.ds-ws__box h3 { margin: 0; font-size: 0.98rem; font-weight: 800; }
.ds-ws__toggle { display: flex; gap: 0.7rem; align-items: flex-start; cursor: pointer; }
.ds-ws__toggle input { margin-top: 0.25rem; width: 1.1rem; height: 1.1rem; }
.ds-ws__toggle small { display: block; color: #6b7b88; font-size: 0.8rem; margin-top: 0.15rem; }
@media (max-width: 900px) { .ds-ws__two { grid-template-columns: 1fr; } }
.ds-ws__result { display: flex; gap: 0.9rem; align-items: center; margin-top: 0.75rem; padding: 0.75rem 1rem; border-radius: 0.9rem; background: color-mix(in srgb, var(--c) 12%, transparent); box-shadow: inset 0 0 0 1px color-mix(in srgb, var(--c) 40%, transparent); }
.ds-ws__result > strong { display: grid; place-items: center; min-width: 3rem; height: 3rem; padding: 0 0.4rem; border-radius: 0.7rem; background: var(--c); color: #fff; font-size: 1.6rem; font-weight: 900; }
.ds-ws__result small { display: block; color: #6b7b88; font-size: 0.8rem; }

/* ------------------------------------------------------------------ Sea shipments, wrong hub & returns */
.ds-sp { display: flex; flex-direction: column; gap: 1rem; }
.ds-sp h3 { margin: 0; font-size: 0.98rem; font-weight: 800; }
.ds-sp select, .ds-sp input[type=text], .ds-sp input[type=number], .ds-sp input[type=date] { min-height: 2.25rem; padding: 0.35rem 0.6rem; border-radius: 0.55rem; border: 1px solid #d5dde3; background: #fff; font-size: 0.85rem; color: inherit; box-sizing: border-box; }
.dark .ds-sp select, .dark .ds-sp input[type=text], .dark .ds-sp input[type=number], .dark .ds-sp input[type=date] { background: #0b1d2a; border-color: rgb(255 255 255 / .12); }
.ds-sp__new { padding: 1rem 1.15rem; display: flex; flex-direction: column; gap: 0.6rem; }
.ds-sp__newrow { display: flex; flex-wrap: wrap; gap: 0.5rem; align-items: center; }
.ds-sp__newrow select, .ds-sp__newrow input { flex: 1 1 12rem; }
.ds-sp__err { margin: 0; color: #c8372d; font-size: 0.85rem; }
.ds-sp__filter { display: flex; gap: 0.35rem; }
.ds-sp__filter button { padding: 0.35rem 0.85rem; border-radius: 999px; font-size: 0.8rem; font-weight: 700; background: #eef2f5; color: #3d4f5c; }
.ds-sp__filter button.is-on { background: #0e2433; color: #fff; }
.dark .ds-sp__filter button { background: rgb(255 255 255 / .06); color: #c9d5de; }
.dark .ds-sp__filter button.is-on { background: #e6edf3; color: #0e2433; }
.ds-sp__list { display: flex; flex-direction: column; gap: 0.5rem; }
.ds-sp__item { display: grid; grid-template-columns: 2.5rem 1fr auto auto; gap: 1rem; align-items: center; padding: 0.8rem 1rem; }
.ds-sp__icon { font-size: 1.5rem; }
.ds-sp__main { display: flex; flex-direction: column; gap: 0.2rem; min-width: 0; }
.ds-sp__main small, .ds-sp__nums small { color: #6b7b88; font-size: 0.78rem; }
.ds-sp__bar { display: flex; gap: 0.2rem; margin-top: 0.25rem; max-width: 20rem; }
.ds-sp__bar i { flex: 1; height: 0.35rem; border-radius: 999px; background: #dfe5ea; }
.ds-sp__bar i.is-done { background: #17895e; }
.ds-sp__bar i.is-now { background: #f6be00; }
.dark .ds-sp__bar i { background: rgb(255 255 255 / .1); }
.ds-sp__nums { display: flex; flex-direction: column; align-items: flex-end; }
.ds-sp__nums b { font-size: 1.2rem; }
.ds-sp__state { padding: 0.25rem 0.7rem; border-radius: 999px; font-size: 0.75rem; font-weight: 800; background: #eef5fb; color: #1d6fb8; white-space: nowrap; }
.ds-sp__state.is-received { background: #e2f5ec; color: #17895e; }
.ds-sp__state.is-preparing { background: #eef2f5; color: #3d4f5c; }
.ds-sp__steps { display: grid; grid-auto-flow: column; grid-auto-columns: 1fr; gap: 0.5rem; padding: 1rem; overflow-x: auto; }
.ds-sp__step { display: flex; flex-direction: column; gap: 0.3rem; min-width: 6rem; font-size: 0.85rem; color: #8a99a5; }
.ds-sp__step i { height: 0.4rem; border-radius: 999px; background: #dfe5ea; }
.ds-sp__step.is-done { color: inherit; }
.ds-sp__step.is-done i { background: #17895e; }
.ds-sp__step.is-now { color: inherit; }
.ds-sp__step.is-now i { background: #f6be00; }
.ds-sp__step small { font-size: 0.72rem; color: #8a99a5; }
.ds-sp__head { display: flex; flex-wrap: wrap; justify-content: space-between; align-items: center; gap: 0.75rem; }
.ds-sp__track { display: flex; gap: 0.75rem; align-items: center; font-size: 1rem; }
.ds-sp__track > span:first-child { font-size: 1.6rem; }
.ds-sp__track small { display: block; color: #6b7b88; font-size: 0.78rem; }
.ds-sp__acts { display: flex; gap: 0.5rem; flex-wrap: wrap; }
.ds-sp__block { display: flex; flex-direction: column; gap: 0.25rem; padding: 0.7rem 1rem; border-radius: 0.75rem; background: #fff4e0; color: #7a4a00; font-size: 0.88rem; }
.dark .ds-sp__block { background: rgb(240 169 59 / .14); color: #f6c46b; }
.ds-sp__grid { display: grid; grid-template-columns: 1.4fr 1fr; gap: 1rem; align-items: start; }
.ds-sp__box { padding: 1rem 1.15rem; display: flex; flex-direction: column; gap: 0.7rem; }
.ds-sp__nums4 { display: grid; grid-template-columns: repeat(4, 1fr); gap: 0.5rem; }
.ds-sp__nums4 span { display: flex; flex-direction: column; padding: 0.7rem; border-radius: 0.7rem; background: #f3f6f8; }
.dark .ds-sp__nums4 span { background: rgb(255 255 255 / .04); }
.ds-sp__nums4 small { font-size: 0.72rem; color: #6b7b88; }
.ds-sp__nums4 b { font-size: 1.4rem; }
.ds-sp__nums4 .is-bad b { color: #c8372d; }
.ds-sp__warn { margin: 0; padding: 0.55rem 0.75rem; border-radius: 0.6rem; background: #fde8e6; color: #a3281f; font-size: 0.85rem; }
.dark .ds-sp__warn { background: rgb(255 107 94 / .12); color: #ff9d93; }
.ds-sp__sets { display: flex; flex-direction: column; gap: 0.25rem; font-size: 0.85rem; padding: 0.6rem 0.75rem; border-radius: 0.6rem; background: #eef5fb; }
.dark .ds-sp__sets { background: rgb(90 168 255 / .08); }
.ds-sp__dl { display: grid; grid-template-columns: 1fr auto; gap: 0.35rem 0.75rem; margin: 0; font-size: 0.88rem; }
.ds-sp__dl dt { color: #6b7b88; }
.ds-sp__dl dd { margin: 0; text-align: right; font-variant-numeric: tabular-nums; }
.ds-sp__perbox { display: flex; justify-content: space-between; align-items: baseline; margin: 0; padding: 0.7rem 0.9rem; border-radius: 0.7rem; background: #eef5fb; font-weight: 800; }
.ds-sp__perbox b { font-size: 1.4rem; }
.dark .ds-sp__perbox { background: rgb(90 168 255 / .08); }
.ds-sp__pics { display: flex; gap: 0.5rem; }
.ds-sp__pics a { display: flex; flex-direction: column; gap: 0.2rem; font-size: 0.72rem; color: #6b7b88; }
.ds-sp__pics img { width: 5rem; height: 5rem; object-fit: cover; border-radius: 0.6rem; }
.ds-sp__form { padding: 1rem 1.15rem; display: flex; flex-direction: column; gap: 0.8rem; }
.ds-sp__fields { display: grid; grid-template-columns: repeat(4, minmax(0, 1fr)); gap: 0.6rem; }
.ds-sp__fields label { display: flex; flex-direction: column; gap: 0.25rem; font-size: 0.75rem; color: #6b7b88; }
.ds-sp__fields .is-wide { grid-column: span 2; }
.ds-sp__fields input[type=file] { font-size: 0.78rem; }
.ds-sp__table { padding: 0.25rem 0; overflow-x: auto; }
.ds-sp__tr { display: grid; grid-template-columns: 1.4fr 1fr 1.6fr auto; gap: 0.8rem; align-items: center; padding: 0.7rem 1rem; border-top: 1px solid rgb(0 0 0 / .06); min-width: 46rem; font-size: 0.88rem; }
.dark .ds-sp__tr { border-color: rgb(255 255 255 / .07); }
.ds-sp__tr.is-head { border-top: 0; font-size: 0.72rem; font-weight: 700; color: #6b7b88; }
.ds-sp__tr > span { display: flex; flex-direction: column; gap: 0.2rem; }
.ds-sp__tr small { color: #6b7b88; font-size: 0.76rem; }
.ds-sp__tr select { font-size: 0.75rem; min-height: 1.9rem; }
.ds-sp__tag { align-self: flex-start; font-style: normal; font-size: 0.72rem; font-weight: 800; padding: 0.15rem 0.55rem; border-radius: 999px; background: #eef2f5; color: #3d4f5c; }
.ds-sp__tag.is-bad { background: #fde8e6; color: #a3281f; }
.ds-sp__ok { color: #17895e; }
.ds-sp__btns { flex-direction: row !important; gap: 0.35rem; flex-wrap: wrap; justify-content: flex-end; }
.ds-sp__pad { padding: 1rem; }
.ds-sp__barrow { display: grid; grid-template-columns: 11rem 1fr 2.5rem; gap: 0.6rem; align-items: center; font-size: 0.86rem; }
.ds-sp__barrow i { height: 0.7rem; border-radius: 999px; background: #eef2f5; overflow: hidden; }
.ds-sp__barrow i b { display: block; height: 100%; background: #1d6fb8; border-radius: 999px; }
@media (max-width: 1000px) { .ds-sp__grid { grid-template-columns: 1fr; } .ds-sp__fields { grid-template-columns: 1fr 1fr; } .ds-sp__nums4 { grid-template-columns: 1fr 1fr; } }
.ds-sx__stop { margin: 0; padding: 0.7rem 0.9rem; border-radius: 0.9rem; background: rgb(255 107 94 / .15); color: #ff9d93; font-weight: 700; font-size: 0.9rem; text-align: left; }
.ds-ws__row.is-view { grid-template-columns: 4rem 1.3fr 2fr 6rem 1.6fr; min-width: 48rem; }
.ds-ws__row.is-view > span { display: flex; flex-direction: column; }
.ds-ws__badge { display: grid !important; place-items: center; width: 2.6rem; height: 2.6rem; border-radius: 0.6rem; background: var(--c); color: #fff; font-weight: 900; font-size: 1.15rem; }
.ds-ws__pad { padding: 1rem; }
.ds-ws__box input[type=text] { max-width: 22rem; }
.ds-sp__tr.is-cost { grid-template-columns: 1.6fr 1fr 1.2fr 1.2fr 1fr; min-width: 40rem; }
.ds-sp__barrow.is-plain { grid-template-columns: 1fr auto auto; }
/* ============================== Box sizes ============================== */
.ds-bx { display: flex; flex-direction: column; gap: 1rem; }
.ds-bx__head { display: flex; align-items: center; justify-content: space-between; gap: 1rem; flex-wrap: wrap; }
.ds-bx__head p { margin: 0; max-width: 46rem; color: var(--ds-steel); }
.ds-bx__switch { display: inline-flex; align-items: center; gap: 0.6rem; padding: 0.5rem 0.9rem 0.5rem 0.5rem; border-radius: 0.8rem; font-weight: 800; background: #fff; color: var(--ds-steel); box-shadow: inset 0 0 0 1px rgb(14 36 51 / 0.12); cursor: pointer; }
.ds-bx__switch i { position: relative; width: 2.4rem; height: 1.4rem; border-radius: 999px; background: #c7d0d7; }
.ds-bx__switch i::after { content: ''; position: absolute; top: 0.2rem; left: 0.2rem; width: 1rem; height: 1rem; border-radius: 50%; background: #fff; transition: left .15s; }
.ds-bx__switch.is-on { background: #e7f5ee; color: #17694a; box-shadow: none; }
.ds-bx__switch.is-on i { background: var(--ds-ok); }
.ds-bx__switch.is-on i::after { left: 1.2rem; }
.ds-bx__two { display: grid; grid-template-columns: minmax(0, 1.25fr) minmax(0, 1fr); gap: 1rem; align-items: start; }
@media (max-width: 64rem) { .ds-bx__two { grid-template-columns: 1fr; } }
.ds-bx__types, .ds-bx__trucks, .ds-bx__same { display: flex; flex-direction: column; gap: 0.5rem; }
.ds-bx__side { display: flex; flex-direction: column; gap: 1rem; }
.ds-bx__type { display: grid; grid-template-columns: minmax(0, 1fr) auto 4rem; align-items: center; gap: 0.75rem; padding: 0.7rem 0.8rem; border-radius: 0.8rem; box-shadow: inset 0 0 0 1px rgb(14 36 51 / 0.08); }
.ds-bx__type.is-new { background: #fff8e0; box-shadow: inset 0 0 0 1px #f2dc8c; }
.ds-bx__type.is-plain { background: rgb(14 36 51 / 0.03); box-shadow: none; }
.ds-bx__name { display: flex; flex-direction: column; gap: 0.2rem; min-width: 0; }
.ds-bx__name > span:first-child { display: flex; align-items: center; gap: 0.5rem; flex-wrap: wrap; }
.ds-bx__name small { color: var(--ds-steel); font-size: 0.78rem; }
.ds-bx__tag { font-style: normal; font-size: 0.65rem; font-weight: 800; padding: 0.1rem 0.45rem; border-radius: 999px; }
.ds-bx__tag.is-base { background: var(--ds-navy); color: #fff; }
.ds-bx__tag.is-new { background: #fff1c2; color: #7a5600; }
.ds-bx__links { display: flex; gap: 0.75rem; }
.ds-bx__links button { font-size: 0.75rem; font-weight: 700; color: var(--ds-steel); text-decoration: underline; text-underline-offset: 2px; }
.ds-bx__step { display: inline-flex; align-items: center; gap: 0.35rem; }
.ds-bx__step button { width: 2rem; height: 2rem; border-radius: 0.5rem; background: rgb(14 36 51 / 0.07); font-weight: 800; font-size: 1.05rem; }
.ds-bx__step b { min-width: 2.2rem; text-align: center; font-size: 1.05rem; font-variant-numeric: tabular-nums; }
.ds-bx__step input { width: 4rem; text-align: center; padding: 0.3rem; border-radius: 0.5rem; border: 1px solid rgb(14 36 51 / 0.15); font-weight: 800; background: transparent; }
.ds-bx__pic { display: flex; align-items: flex-end; justify-content: center; height: 2.6rem; }
.ds-bx__pic i { display: block; border-radius: 4px; background: var(--ds-navy-3); }
.ds-bx__same > div, .ds-bx__trucks > div { display: flex; align-items: center; gap: 0.6rem; padding: 0.55rem 0; border-top: 1px solid rgb(14 36 51 / 0.08); }
.ds-bx__same > div > span, .ds-bx__trucks > div > span:first-child { flex: 1; display: flex; flex-direction: column; gap: 0.15rem; min-width: 0; }
.ds-bx__same small, .ds-bx__trucks small { color: var(--ds-steel); font-size: 0.78rem; }
.ds-bx__trucks small.ds-bx__past { color: #5b46c2; }
.ds-bx__ai { align-self: flex-start; padding: 0.55rem 0.9rem; border-radius: 0.7rem; font-weight: 800; background: #f1eefc; color: #3b2f7a; box-shadow: inset 0 0 0 1px #d9d1f7; }
.dark .ds-bx__type { box-shadow: inset 0 0 0 1px rgb(255 255 255 / 0.08); }
.dark .ds-bx__type.is-new { background: rgb(246 190 0 / 0.08); }
.dark .ds-bx__switch { background: #10283a; }
.dark .ds-bx__step button { background: rgb(255 255 255 / 0.08); }
.dark .ds-bx__pic i { background: var(--ds-signal); }
.ds-sa__size { background: rgb(246 190 0 / 0.18) !important; color: #f6be00 !important; font-weight: 800; }
.ds-sa__count small.ds-sa__space { color: #f6be00; font-weight: 700; }
.ds-bx__note { margin: 0; padding: 0.6rem 0.8rem; border-radius: 0.7rem; background: #fff8e0; color: #7a5600; font-size: 0.9rem; }
.ds-bx__dims { display: flex; flex-wrap: wrap; align-items: center; gap: 0.25rem; font-size: 0.75rem; color: #6b7b88; margin-top: 0.25rem; }
.ds-bx__dims input { width: 3.6rem; height: 1.8rem; padding: 0 0.35rem; border-radius: 0.4rem; border: 1px solid #d5dde3; background: #fff; font-size: 0.78rem; color: inherit; }
.dark .ds-bx__dims input { background: #0b1d2a; border-color: rgb(255 255 255 / .12); }
.ds-bx__dims button { margin-left: 0.25rem; padding: 0.15rem 0.5rem; border-radius: 999px; background: #eef5fb; color: #1d6fb8; font-weight: 700; font-size: 0.72rem; }
.ds-sx__topup { display: flex; flex-direction: column; gap: 0.45rem; width: 100%; padding: 0.9rem; border-radius: 1rem; background: rgb(52 195 143 / .1); box-shadow: inset 0 0 0 1px rgb(52 195 143 / .4); text-align: left; }
.ds-sx__topup > small { color: var(--sa-muted); font-size: 0.78rem; }
.ds-sx__toprow { display: grid; grid-template-columns: 1fr auto; gap: 0.5rem; align-items: center; padding: 0.5rem 0.6rem; border-radius: 0.7rem; background: rgb(255 255 255 / .05); font-size: 0.86rem; }
.ds-sx__toprow small { display: block; color: var(--sa-muted); font-size: 0.76rem; }
.ds-sx__toprow button { padding: 0.35rem 0.7rem; border-radius: 0.6rem; background: var(--sa-ok); color: #0a1219; font-weight: 800; font-size: 0.78rem; }
.ds-sp__lines { display: flex; flex-wrap: wrap; gap: 0.35rem; }
.ds-sp__line { display: inline-flex; align-items: center; gap: 0.35rem; padding: 0.3rem 0.4rem 0.3rem 0.7rem; border-radius: 999px; background: #eef2f5; font-size: 0.8rem; }
.dark .ds-sp__line { background: rgb(255 255 255 / .06); }
.ds-sp__x { width: 1.4rem; height: 1.4rem; border-radius: 50%; color: #c8372d; }
.ds-sp__search { display: flex; align-items: center; gap: 0.5rem; padding: 0 0.75rem; min-height: 2.6rem; border-radius: 0.7rem; box-shadow: inset 0 0 0 1.5px #0e2433; background: #fff; }
.dark .ds-sp__search { background: #0b1d2a; box-shadow: inset 0 0 0 1.5px rgb(255 255 255 / .3); }
.ds-sp__search input { flex: 1; border: 0 !important; box-shadow: none !important; background: transparent !important; outline: none; font-size: 0.92rem; padding: 0 !important; }
.ds-sp__search button { width: 1.5rem; height: 1.5rem; border-radius: 50%; background: #eef2f5; font-size: 0.7rem; }
.ds-sp__group { margin-top: 0.4rem; font-size: 0.72rem; color: #6b7b88; }
.ds-sp__pick { display: grid; grid-template-columns: 1.1rem 1fr auto; gap: 0.7rem; align-items: center; padding: 0.7rem 0.8rem; border-radius: 0.75rem; text-align: left; box-shadow: inset 0 0 0 1px #e6ebef; }
.dark .ds-sp__pick { box-shadow: inset 0 0 0 1px rgb(255 255 255 / .1); }
.ds-sp__pick i { width: 1.1rem; height: 1.1rem; border-radius: 50%; box-shadow: inset 0 0 0 2px #b7c4cf; }
.ds-sp__pick.is-on { box-shadow: inset 0 0 0 2px #0e2433; background: #f3f6f8; }
.dark .ds-sp__pick.is-on { box-shadow: inset 0 0 0 2px #e6edf3; background: rgb(255 255 255 / .04); }
.ds-sp__pick.is-on i { box-shadow: inset 0 0 0 6px #0e2433; }
.ds-sp__pick span { display: flex; flex-direction: column; }
.ds-sp__pick small { color: #6b7b88; font-size: 0.76rem; }
.ds-sp__pick em { font-style: normal; font-size: 0.78rem; font-weight: 800; color: #3d4f5c; }
.ds-sp__none { margin: 0; padding: 0.8rem; border-radius: 0.7rem; background: #f6f8fa; color: #5b6b78; font-size: 0.88rem; }
.dark .ds-sp__none { background: rgb(255 255 255 / .04); }
.ds-sp__lbl { display: flex; flex-direction: column; gap: 0.25rem; font-size: 0.75rem; color: #6b7b88; }
.ds-sp__tr.is-isl { grid-template-columns: 1.6fr 1fr 1.6fr 1.2fr; }
.ds-sp__way { justify-self: start; padding: 0.35rem 0.8rem; border-radius: 999px; font-size: 0.8rem; font-weight: 800; box-shadow: inset 0 0 0 1px #dfe5ea; color: #33424e; }
.ds-sp__way.is-sea { background: #0e2433; color: #fff; box-shadow: none; }
.dark .ds-sp__way.is-sea { background: #e6edf3; color: #0e2433; }
.ds-pt__q { font-size: 1.25rem; }
.ds-pt__count { display: grid; grid-template-columns: 3.5rem 1fr 3.5rem; gap: 0.8rem; align-items: center; padding: 1rem; border-radius: 1.3rem; background: rgb(255 255 255 / .05); }
.ds-pt__count button { height: 3.5rem; border-radius: 1rem; background: rgb(255 255 255 / .08); color: var(--sa-text); font-size: 1.6rem; }
.ds-pt__count input { width: 100%; text-align: center; border: 0; background: transparent; color: var(--sa-text); font-size: 3.2rem; font-weight: 800; font-variant-numeric: tabular-nums; outline: none; }
.ds-pt__hint { margin: 0; text-align: center; color: var(--sa-muted); font-size: 0.82rem; }

/* Sea shipment: one container, more hubs */
.ds-sp__stop { display: flex; align-items: center; gap: 0.6rem; padding: 0.55rem 0.7rem; border-radius: 0.75rem; background: rgb(127 147 161 / .1); }
.ds-sp__stop > span { flex: 1; display: flex; flex-direction: column; }
.ds-sp__stop small { color: rgb(107 123 136); font-size: 0.78rem; }
.ds-sp__stopn { width: 1.75rem; height: 1.75rem; flex: none; border-radius: 999px; background: #0e2433; color: #fff; display: flex; align-items: center; justify-content: center; font-size: 0.85rem; }

/* Driver app · trip steps */
.ds-ts { display: flex; flex-direction: column; gap: 0.35rem; padding: 1rem 1.1rem; border-radius: 1.2rem; background: #1d3a52; color: #fff; margin-bottom: 0.75rem; }
.ds-ts small { opacity: .8; font-weight: 700; }
.ds-ts strong { font-size: 1.35rem; line-height: 1.2; }
.ds-ts span { font-size: 0.9rem; opacity: .92; }
.ds-ts .ds-sa__primary { margin-top: 0.5rem; }
.ds-ts--loading, .ds-ts--back { background: #8a5a00; }
.ds-ts--ready { background: #5b2f99; }
.ds-ts--closed { background: #0e2433; }
.ds-ts--next { background: #eef6ff; color: #1d5f99; }

/* Today's crew board (matches mockup boards 29 and 32) */
.ds-cb { display: flex; flex-direction: column; gap: 1.25rem; }
.ds-cb__groups { display: flex; flex-wrap: wrap; gap: 0.75rem; align-items: flex-start; }
.ds-cb__group { min-width: 18rem; flex: 0 1 auto; border-radius: 14px; background: #fff4d6; color: #6b4e00; }
.ds-cb__group.is-bad { background: #fde8e8; color: #8a1f1f; }
.ds-cb__group summary { display: flex; align-items: center; gap: 0.6rem; padding: 0.7rem 0.9rem; cursor: pointer; list-style: none; font-size: 0.9rem; }
.ds-cb__group summary::-webkit-details-marker { display: none; }
.ds-cb__gicon { font-size: 1rem; }
.ds-cb__gshow { margin-left: auto; font-size: 0.78rem; font-weight: 700; opacity: .75; }
.ds-cb__group[open] .ds-cb__gshow { visibility: hidden; }
.ds-cb__group ul { list-style: none; margin: 0; padding: 0 0.9rem 0.8rem; display: flex; flex-direction: column; gap: 0.35rem; max-height: 16rem; overflow: auto; }
.ds-cb__group li { display: flex; justify-content: space-between; align-items: center; gap: 0.75rem; padding: 0.45rem 0.6rem; border-radius: 10px; background: rgb(255 255 255 / .7); font-size: 0.85rem; }
.ds-cb__group li a, .ds-cb__group li button { flex: none; font-weight: 800; font-size: 0.8rem; color: #0e2433; }
.ds-cb__grid { display: grid; grid-template-columns: repeat(auto-fill, minmax(20rem, 1fr)); gap: 1.25rem; align-items: start; }
.ds-cb__card { display: flex; flex-direction: column; gap: 0.5rem; padding: 18px; border-radius: 20px; background: #fff; box-shadow: 0 1px 0 #e3e8ec, 0 12px 32px -18px rgb(14 36 51 / .25); color: #0e2433; }
.ds-cb__card header { display: flex; justify-content: space-between; align-items: center; gap: 0.5rem; font-size: 17px; }
.ds-cb__label, .ds-cb__muted, .ds-cb__note { color: #6b7b88; font-size: 0.8rem; margin: 0; }
.ds-cb__pill { font-size: 11px; font-weight: 800; padding: 3px 9px; border-radius: 999px; background: #e6f4ff; color: #1d5f99; white-space: nowrap; }
.ds-cb__pill.is-free, .ds-cb__pill.is-waiting, .ds-cb__pill.is-closed { background: #eef1f4; color: #33424e; }
.ds-cb__pill.is-loading, .ds-cb__pill.is-back { background: #fff0d1; color: #8a5a00; }
.ds-cb__pill.is-ready { background: #efe6fb; color: #5b2f99; }
.ds-cb__pill.is-road { background: #e6f6ef; color: #17895e; }
.ds-cb__count { font-size: 11px; font-weight: 800; padding: 3px 9px; border-radius: 999px; background: #eef1f4; color: #33424e; }
.ds-cb__person { display: flex; justify-content: space-between; align-items: center; gap: 0.5rem; padding: 8px 12px; border-radius: 12px; background: #f6f8fa; }
.ds-cb__person > span { display: flex; flex-direction: column; min-width: 0; }
.ds-cb__person b { font-size: 14px; }
.ds-cb__person small { color: #6b7b88; font-size: 12px; }
.ds-cb__person > button { color: #6b7b88; padding: 0 0.25rem; }
.ds-cb__person.is-inactive { background: #fff8ea; box-shadow: inset 0 0 0 1px #f39a1e; }
.ds-cb__none { color: #8a1f1f; font-size: 0.85rem; margin: 0; }
.ds-cb__add, .ds-cb__put { border: 0; border-radius: 10px; box-shadow: inset 0 0 0 1px #c3ccd4; background: transparent; color: #6b7b88; font-size: 13px; padding: 8px 12px; }
.ds-cb__put { padding: 6px 10px; flex: none; }
.ds-cb__same { align-self: flex-start; font-size: 13px; font-weight: 700; padding: 6px 12px; border-radius: 10px; background: #eef1f4; color: #33424e; }
.ds-cb__next { padding: 8px 12px; border-radius: 12px; background: #eef6ff; color: #1d5f99; font-size: 13px; box-shadow: inset 0 0 0 1px #9cc7f0; }
.dark .ds-cb__card { background: rgb(255 255 255 / .05); box-shadow: inset 0 0 0 1px rgb(255 255 255 / .08); color: inherit; }
.dark .ds-cb__person { background: rgb(255 255 255 / .06); }
.dark .ds-cb__person.is-inactive { background: rgb(243 154 30 / .12); }
.dark .ds-cb__group li { background: rgb(255 255 255 / .5); }

/* Trip page */
.ds-tp { display: flex; flex-direction: column; gap: 1rem; max-width: 60rem; }
.ds-tp__steps { display: flex; gap: 0.4rem; flex-wrap: wrap; }
.ds-tp__step { display: flex; flex-direction: column; min-width: 8.5rem; padding: 0.45rem 0.8rem; border-radius: 0.75rem; box-shadow: inset 0 0 0 1px rgb(127 147 161 / .35); }
.ds-tp__step small { font-size: 0.75rem; opacity: .75; }
.ds-tp__step.is-now { background: #0e2433; color: #fff; box-shadow: none; }
.ds-tp__step.is-done { background: #e6f6ef; color: #17895e; box-shadow: none; }
.ds-tp__card { display: flex; flex-direction: column; gap: 0.7rem; }
.ds-tp__head { display: flex; justify-content: space-between; align-items: center; gap: 0.75rem; font-size: 1.3rem; }
.ds-tp__tiles { display: grid; grid-template-columns: repeat(auto-fit, minmax(11rem, 1fr)); gap: 0.6rem; }
.ds-tp__tiles > span { display: flex; flex-direction: column; padding: 0.6rem 0.75rem; border-radius: 0.75rem; background: rgb(127 147 161 / .1); }
.ds-tp__tiles small, .ds-tp__crewhead small, .ds-tp__person small, .ds-tp__next small { color: rgb(107 123 136); font-size: 0.78rem; }
.ds-tp__crewhead { display: flex; justify-content: space-between; align-items: baseline; gap: 0.5rem; flex-wrap: wrap; margin-top: 0.25rem; }
.ds-tp__person { display: flex; align-items: center; gap: 0.75rem; padding: 0.55rem 0.75rem; border-radius: 0.75rem; box-shadow: inset 0 0 0 1px rgb(127 147 161 / .3); }
.ds-tp__person.is-swap { box-shadow: inset 0 0 0 1px #f39a1e; background: #fff8ea; }
.ds-tp__person > span { display: flex; flex-direction: column; }
.ds-tp__person i { width: 2.25rem; height: 2.25rem; flex: none; border-radius: 999px; background: #0e2433; color: #fff; display: flex; align-items: center; justify-content: center; font-style: normal; font-weight: 800; font-size: 0.85rem; }
.ds-tp__warn { margin: 0; padding: 0.6rem 0.8rem; border-radius: 0.75rem; background: #fff4d6; color: #6b4e00; font-size: 0.875rem; }
.ds-tp__warn.is-ok { background: #e6f6ef; color: #17895e; }
.ds-tp__next { display: flex; justify-content: space-between; align-items: center; gap: 0.75rem; padding: 0.7rem 0.9rem; border-radius: 0.75rem; background: #eef6ff; box-shadow: inset 0 0 0 1px #9cc7f0; }
.ds-tp__next > span { display: flex; flex-direction: column; }
@media (max-width: 640px) { .ds-tp__tiles { grid-template-columns: 1fr; } }

/* Trucks (board 34) and rental trucks (board 33) */
.ds-fl { display: flex; flex-direction: column; gap: 1.1rem; }
.ds-fl__top { display: flex; justify-content: space-between; align-items: center; gap: 1rem; flex-wrap: wrap; }
.ds-fl__summary { color: #6b7b88; }
.ds-fl__tools { display: flex; gap: 0.6rem; align-items: center; }
.ds-fl__search { width: 17.5rem; height: 42px; border: 0; border-radius: 12px; background: #fff; box-shadow: inset 0 0 0 1px #dfe5ea; padding: 0 14px; font-size: 14px; }
.ds-fl__add { height: 42px; padding: 0 18px; border-radius: 12px; background: #0e2433; color: #fff; font-weight: 800; display: inline-flex; align-items: center; }
.ds-fl__chips { display: flex; gap: 0.5rem; flex-wrap: wrap; }
.ds-fl__chip { height: 34px; padding: 0 14px; border-radius: 999px; font-weight: 700; font-size: 13px; background: #fff; color: #33424e; box-shadow: inset 0 0 0 1px #dfe5ea; }
.ds-fl__chip span { opacity: .6; margin-left: 4px; }
.ds-fl__chip.is-on { background: #0e2433; color: #fff; box-shadow: none; }
.ds-fl__grid { display: grid; grid-template-columns: repeat(auto-fill, minmax(19rem, 1fr)); gap: 1.1rem; }
.ds-fl__card { gap: 0.75rem; transition: transform .15s ease, box-shadow .15s ease; }
.ds-fl__card:hover { transform: translateY(-2px); box-shadow: 0 1px 0 #e3e8ec, 0 18px 36px -18px rgb(14 36 51 / .35); }
.ds-fl__card.is-dim { opacity: .72; }
.ds-fl__head { display: flex; justify-content: space-between; align-items: flex-start; gap: 0.5rem; }
.ds-fl__head > span:first-child { display: flex; flex-direction: column; }
.ds-fl__head small, .ds-tk__id small { color: #6b7b88; font-size: 12px; }
.ds-fl__plate { font-size: 22px; letter-spacing: .02em; }
.ds-fl__plate.is-big { font-size: 30px; }
.ds-fl__tags { display: flex; flex-direction: column; align-items: flex-end; gap: 6px; }
.ds-cb__pill.is-own { background: #e6f6ef; color: #17895e; }
.ds-cb__pill.is-rent, .ds-cb__pill.is-warn { background: #fff0d1; color: #8a5a00; }
.ds-cb__pill.is-info { background: #e6f4ff; color: #1d5f99; }
.ds-cb__pill.is-bad { background: #fde8e8; color: #8a1f1f; }
.ds-cb__pill.is-muted { background: #eef1f4; color: #6b7b88; }
.ds-fl__mid { display: flex; justify-content: space-between; align-items: flex-end; }
.ds-fl__truck { position: relative; width: 120px; height: 56px; flex: none; }
.ds-fl__truck i { position: absolute; display: block; }
.ds-fl__truck .b { left: 2px; top: 8px; width: 74px; height: 34px; border-radius: 5px; background: var(--tc); }
.ds-fl__truck .c { left: 78px; top: 18px; width: 34px; height: 24px; border-radius: 4px 12px 2px 2px; background: #0e2433; }
.ds-fl__truck .w { left: 84px; top: 22px; width: 13px; height: 9px; border-radius: 2px; background: #9cc7f0; }
.ds-fl__truck .r1, .ds-fl__truck .r2 { top: 39px; width: 14px; height: 14px; border-radius: 50%; background: #0e2433; box-shadow: inset 0 0 0 4px #0e2433, inset 0 0 0 7px #c3ccd4; }
.ds-fl__truck .r1 { left: 15px; } .ds-fl__truck .r2 { left: 87px; }
.ds-fl__truck.is-big { transform: scale(1.4); transform-origin: left center; margin-right: 50px; }
.ds-fl__crew { display: flex; align-items: center; }
.ds-fl__crew span { width: 30px; height: 30px; border-radius: 50%; background: #0e2433; color: #fff; display: flex; align-items: center; justify-content: center; font-size: 11px; font-weight: 800; box-shadow: 0 0 0 2px #fff; }
.ds-fl__crew span + span { margin-left: -4px; }
.ds-fl__load { display: flex; justify-content: space-between; font-size: 12px; color: #6b7b88; }
.ds-fl__bar { height: 8px; border-radius: 999px; background: #eef1f4; overflow: hidden; }
.ds-fl__bar i { display: block; height: 100%; border-radius: 999px; background: #34c38f; }
.ds-fl__bar i.is-full { background: #f6be00; }
.ds-fl__note { font-size: 12px; padding: 6px 10px; border-radius: 10px; background: #f6f8fa; color: #33424e; }
.ds-fl__note.is-warn { background: #fff4d6; color: #6b4e00; }
.ds-fl__note.is-bad { background: #fde8e8; color: #8a1f1f; }
.ds-fl__note.is-muted { color: #6b7b88; }
.ds-fl__seg { display: inline-flex; gap: 6px; padding: 4px; border-radius: 12px; background: #e8ecef; align-self: flex-start; }
.ds-fl__seg button { height: 34px; padding: 0 14px; border-radius: 9px; font-weight: 800; color: #6b7b88; }
.ds-fl__seg button.is-on { background: #fff; color: #0e2433; box-shadow: 0 1px 2px rgb(0 0 0 / .08); }
.ds-tk__back { align-self: flex-start; color: #6b7b88; font-size: 14px; }
.ds-tk__head { flex-direction: row; align-items: center; gap: 1.5rem; padding: 22px 24px; }
.ds-tk__id { flex: 1; display: flex; flex-direction: column; gap: 6px; }
.ds-tk__line { display: flex; align-items: center; gap: 10px; flex-wrap: wrap; }
.ds-tk__btn { height: 40px; padding: 0 16px; border-radius: 10px; box-shadow: inset 0 0 0 1px #c3ccd4; display: inline-flex; align-items: center; font-weight: 700; flex: none; }
.ds-tk__tiles { display: grid; grid-template-columns: repeat(4, 1fr); gap: 14px; }
.ds-tk__tiles .ds-cb__card { gap: 4px; padding: 16px 18px; }
.ds-tk__big { font-size: 20px; }
.ds-tk__two { display: grid; grid-template-columns: 1fr 1fr; gap: 18px; align-items: start; }
.ds-tk__narrow { max-width: 45rem; }
.ds-tk__details { display: grid; grid-template-columns: repeat(3, 1fr); gap: 16px; max-width: 70rem; }
.ds-tk__field { display: flex; flex-direction: column; gap: 4px; }
.ds-tk__field small { color: #6b7b88; font-size: 12px; }
.ds-tk__row { grid-column: 1 / -1; display: flex; justify-content: space-between; align-items: center; gap: 1rem; padding: 12px 14px; border-radius: 12px; background: #f6f8fa; }
.ds-tk__row > span { display: flex; flex-direction: column; }
.ds-tk__row small { color: #6b7b88; font-size: 12px; }
.ds-tk__switch { width: 46px; height: 26px; border-radius: 999px; background: #c3ccd4; position: relative; flex: none; }
.ds-tk__switch i { position: absolute; top: 3px; left: 3px; width: 20px; height: 20px; border-radius: 50%; background: #fff; transition: left .15s; }
.ds-tk__switch.is-on { background: #17895e; } .ds-tk__switch.is-on i { left: 23px; }
.ds-tk__table { padding: 8px 18px; gap: 0; max-width: 78rem; }
.ds-tk__tr { display: grid; grid-template-columns: 1fr 1.5fr 1.2fr .7fr 1.4fr; gap: 10px; padding: 11px 0; font-size: 14px; border-bottom: 1px solid #eef1f4; }
.ds-tk__table.is-rent .ds-tk__tr { grid-template-columns: .8fr 1.5fr 1.5fr 1fr .7fr .8fr; }
.ds-tk__tr.is-head { font-size: 12px; color: #6b7b88; font-weight: 700; border-bottom-color: #e3e8ec; }
.ds-tk__tr .is-ok { color: #17895e; font-weight: 700; }
.ds-tk__tr .is-bad { color: #8a1f1f; font-weight: 700; }
.ds-tk__month { display: inline-flex; align-items: center; gap: 0.5rem; font-weight: 700; color: #33424e; }
.ds-tk__month.is-big { font-size: 1.25rem; }
.ds-tk__month button { width: 28px; height: 28px; border-radius: 8px; background: #eef1f4; }
.ds-tk__cal { display: grid; grid-template-columns: repeat(7, 1fr); gap: 4px; text-align: center; }
.ds-tk__cal small { color: #6b7b88; font-size: 12px; }
.ds-tk__cal button { height: 34px; border-radius: 8px; background: #f6f8fa; font-size: 13px; font-weight: 700; color: #33424e; }
.ds-tk__cal button.is-today { background: #eef6ff; }
.ds-tk__cal button.is-on { background: #0e2433; color: #fff; }
.ds-tk__ai { max-width: 78rem; padding: 14px 16px; font-size: 14px; }
.ds-tk__addco { display: flex; gap: 0.5rem; flex-wrap: wrap; }
.ds-tk__addco input { height: 40px; border: 0; border-radius: 10px; box-shadow: inset 0 0 0 1px #c3ccd4; padding: 0 12px; font-size: 14px; flex: 1; min-width: 9rem; }
@media (max-width: 900px) { .ds-tk__tiles, .ds-tk__two, .ds-tk__details { grid-template-columns: 1fr; } }
.dark .ds-fl__search, .dark .ds-fl__chip { background: rgb(255 255 255 / .05); color: inherit; }

/* ───── Part 19b · Edit / Add truck (board 35) ───── */
.ds-te { display: flex; flex-direction: column; gap: 16px; color: #0e2433; }
.ds-te [x-cloak] { display: none; }
.ds-te__top { display: flex; justify-content: space-between; align-items: flex-end; gap: 1rem; flex-wrap: wrap; }
.ds-te__title { display: flex; flex-direction: column; gap: 4px; }
.ds-te__title small { color: #6b7b88; font-size: 13px; }
.ds-te__title h1 { margin: 0; font-size: 28px; font-weight: 900; letter-spacing: -0.02em; }
.ds-te__actions { display: flex; align-items: center; gap: 10px; }
.ds-te__dirty { color: #8a5a00; font-size: 13px; }
.ds-te__btn { height: 40px; padding: 0 16px; border-radius: 10px; font-weight: 800; background: #fff; box-shadow: inset 0 0 0 1px #dfe5ea; color: #33424e; display: inline-flex; align-items: center; flex: none; }
.ds-te__btn.is-main { background: #0e2433; color: #fff; box-shadow: none; }
.ds-te__btn:disabled { opacity: .6; }
.ds-te__errors { padding: 10px 14px; border-radius: 12px; background: #fde8e8; color: #8a1f1f; font-size: 14px; }
.ds-te__grid { display: grid; grid-template-columns: 340px 1fr; gap: 20px; align-items: start; }
.ds-te__side, .ds-te__form { display: flex; flex-direction: column; gap: 16px; min-width: 0; }
.ds-te__card { gap: 14px; padding: 20px; }
.ds-te__muted { color: #6b7b88; font-size: 12px; }
.ds-te__stage { height: 120px; border-radius: 16px; background: linear-gradient(180deg, #eef3f7, #f8fafb); display: flex; align-items: center; justify-content: center; }
.ds-te__truck { position: relative; width: calc(var(--bw) + 50px); height: 70px; display: block; transition: width .2s; }
.ds-te__truck i { position: absolute; display: block; transition: left .2s, width .2s, background .2s; }
.ds-te__truck .b { left: 0; top: 6px; width: var(--bw); height: 44px; border-radius: 7px; background: var(--tc); }
.ds-te__truck .c { left: calc(var(--bw) + 4px); top: 18px; width: 44px; height: 32px; border-radius: 5px 16px 3px 3px; background: #0e2433; }
.ds-te__truck .w { left: calc(var(--bw) + 12px); top: 24px; width: 16px; height: 11px; border-radius: 3px; background: #9cc7f0; }
.ds-te__truck .r1, .ds-te__truck .r2 { top: 44px; width: 20px; height: 20px; border-radius: 50%; background: #0e2433; box-shadow: inset 0 0 0 6px #0e2433, inset 0 0 0 10px #c3ccd4; }
.ds-te__truck .r1 { left: 14px; } .ds-te__truck .r2 { left: calc(var(--bw) + 16px); }
.ds-te__id { display: flex; justify-content: space-between; align-items: flex-start; gap: .5rem; }
.ds-te__id > span:first-child { display: flex; flex-direction: column; gap: 2px; min-width: 0; }
.ds-te__plate { font-size: 26px; letter-spacing: .02em; overflow-wrap: anywhere; }
.ds-te__plate.is-empty, .ds-te .is-empty { color: #9aa7b2; }
.ds-te__facts { display: flex; flex-direction: column; gap: 8px; }
.ds-te__facts > span { display: flex; justify-content: space-between; gap: .5rem; padding: 9px 12px; border-radius: 12px; background: #f6f8fa; color: #33424e; font-size: 13px; }
.ds-te__facts > span.is-rent { background: #fff8ea; color: #6b4e00; }
.ds-te__facts > span.is-warn { background: #fff4d6; color: #6b4e00; }
.ds-te__facts > span.is-bad { background: #fde8e8; color: #8a1f1f; }
.ds-te__facts > span.is-muted { color: #9aa7b2; }
.ds-te__drop { min-height: 130px; border-radius: 14px; border: 2px dashed #c9d3db; display: flex; flex-direction: column; align-items: center; justify-content: center; gap: 4px; color: #6b7b88; font-size: 13px; cursor: pointer; overflow: hidden; text-align: center; padding: 8px; }
.ds-te__drop:hover { border-color: #0e2433; }
.ds-te__drop b { color: #0e2433; }
.ds-te__drop img { width: 100%; max-height: 180px; object-fit: cover; border-radius: 10px; }
.ds-te__drop-icon { font-size: 26px; }
.ds-te__photo-tools { display: flex; gap: 14px; }
.ds-te__link { border: 0; background: transparent; padding: 0; text-align: left; font-size: 13px; font-weight: 700; color: #1d5f99; cursor: pointer; }
.ds-te__link.is-bad { color: #8a1f1f; }
.ds-te__active { flex-direction: row; align-items: center; justify-content: space-between; gap: 12px; padding: 16px 18px; }
.ds-te__active > span { display: flex; flex-direction: column; gap: 2px; }
.ds-te__switch { flex: none; width: 50px; height: 28px; border-radius: 999px; background: #c3ccd4; position: relative; }
.ds-te__switch i { position: absolute; top: 4px; left: 4px; width: 20px; height: 20px; border-radius: 50%; background: #fff; transition: left .15s; }
.ds-te__switch.is-on { background: #17895e; }
.ds-te__switch.is-on i { left: 26px; }
.ds-te__sec { gap: 14px; padding: 20px 22px; }
.ds-te__head { display: flex; flex-direction: column; gap: 2px; }
.ds-te__head b { font-size: 17px; }
.ds-te__head small { color: #6b7b88; font-size: 12px; }
.ds-te__cols3 { display: grid; grid-template-columns: repeat(3, 1fr); gap: 14px; }
.ds-te__cols2 { display: grid; grid-template-columns: 1fr 1fr; gap: 12px; }
.ds-te__cols12 { display: grid; grid-template-columns: 1fr 2fr; gap: 14px; }
.ds-te__cols-r { display: grid; grid-template-columns: 1.3fr 1fr; gap: 14px; }
.ds-te__field { display: flex; flex-direction: column; gap: 6px; font-size: 13px; font-weight: 700; color: #33424e; min-width: 0; }
.ds-te__input { height: 42px; width: 100%; border: 0; border-radius: 12px; background: #f6f8fa; box-shadow: inset 0 0 0 1px #e1e7ec; padding: 0 14px; font-size: 15px; font-weight: 400; color: #0e2433; }
.ds-te__input:focus { outline: none; background: #fff; box-shadow: inset 0 0 0 2px #0e2433; }
.ds-te__input::placeholder { color: #9aa7b2; }
.ds-te__input.is-fixed { display: flex; align-items: center; color: #33424e; }
.ds-te__text { height: auto; min-height: 76px; padding: 12px 14px; line-height: 1.5; resize: vertical; }
.ds-te__hint { font-size: 12px; font-weight: 400; color: #6b7b88; }
.ds-te__err { font-size: 12px; font-weight: 600; color: #b42318; }
.ds-te__kinds { display: grid; grid-template-columns: repeat(5, 1fr); gap: 10px; }
.ds-te__kind { display: flex; flex-direction: column; align-items: flex-start; gap: 4px; padding: 12px; border-radius: 14px; text-align: left; color: #0e2433; background: #f6f8fa; box-shadow: inset 0 0 0 1px #e1e7ec; }
.ds-te__kind:hover { box-shadow: inset 0 0 0 1px #9aa7b2; }
.ds-te__kind.is-on { background: #fffaeb; box-shadow: inset 0 0 0 2px #f6be00; }
.ds-te__kind b { font-size: 13px; }
.ds-te__kind small { color: #6b7b88; font-weight: 400; font-size: 12px; }
.ds-te__mini { display: flex; align-items: flex-end; gap: 2px; height: 22px; }
.ds-te__mini i { display: block; height: 16px; border-radius: 3px; }
.ds-te__mini i + i { width: 10px; height: 11px; border-radius: 2px 5px 1px 1px; background: #0e2433; }
.ds-te__owners { display: grid; grid-template-columns: 1fr 1fr; gap: 12px; }
.ds-te__owner { display: flex; align-items: center; gap: 12px; padding: 14px 16px; border-radius: 14px; text-align: left; color: #0e2433; background: #f6f8fa; box-shadow: inset 0 0 0 1px #e1e7ec; }
.ds-te__owner.is-on { background: #fff; box-shadow: inset 0 0 0 2px #0e2433; }
.ds-te__owner > span:nth-child(2) { display: flex; flex-direction: column; gap: 2px; }
.ds-te__owner b { font-size: 15px; }
.ds-te__owner small { color: #6b7b88; font-size: 12px; }
.ds-te__owner-icon { font-size: 22px; }
.ds-te__radio { margin-left: auto; flex: none; width: 20px; height: 20px; border-radius: 50%; box-shadow: inset 0 0 0 2px #c3ccd4; }
.ds-te__owner.is-on .ds-te__radio { box-shadow: inset 0 0 0 6px #0e2433; }
.ds-te__row { display: flex; gap: 8px; align-items: center; }
.ds-te__row.hidden { display: none; }
.ds-te__charge { display: flex; align-items: center; gap: 12px; flex-wrap: wrap; }
.ds-te__money { height: 42px; width: 200px; border-radius: 12px; background: #fff; box-shadow: inset 0 0 0 2px #0e2433; display: flex; align-items: center; gap: 8px; padding: 0 14px; }
.ds-te__money > span { color: #6b7b88; }
.ds-te__money input { flex: 1; min-width: 0; border: 0; padding: 0; background: transparent; font-size: 15px; font-weight: 800; color: #0e2433; }
.ds-te__money input:focus { outline: none; box-shadow: none; }
.ds-te__money small { color: #6b7b88; font-weight: 400; font-size: 12px; white-space: nowrap; }
.ds-te__booked { display: flex; justify-content: space-between; align-items: center; gap: 1rem; flex-wrap: wrap; padding: 10px 14px; border-radius: 12px; background: #eef6ff; color: #1d5f99; font-size: 13px; }
.ds-te__pair { display: grid; grid-template-columns: 1fr 1fr; gap: 16px; align-items: stretch; }
.ds-te__note { padding: 9px 12px; border-radius: 12px; font-size: 13px; background: #f6f8fa; color: #6b7b88; }
.ds-te__note.is-ok { background: #e6f6ef; color: #17895e; }
.ds-te__note.is-warn { background: #fff4d6; color: #6b4e00; }
.ds-te__note.is-bad { background: #fde8e8; color: #8a1f1f; }
.ds-te__stepper { display: flex; align-items: center; gap: 12px; }
.ds-te__stepper button { width: 42px; height: 42px; flex: none; border-radius: 12px; background: #e8ecef; font-size: 20px; font-weight: 800; color: #0e2433; }
.ds-te__stepper button:hover { background: #dfe5ea; }
.ds-te__stepper > span { display: flex; flex-direction: column; align-items: center; min-width: 90px; }
.ds-te__stepper > span b { font-size: 30px; }
.ds-te__stepper > span small { color: #6b7b88; font-size: 12px; }
.ds-te__stepper .ds-te__hint { flex: 1; }
.ds-te__size { display: flex; align-items: center; gap: 8px; font-size: 13px; color: #6b7b88; }
.ds-te__size .ds-te__input { width: 76px; padding: 0 10px; }
.ds-te__size .ds-te__input.is-pct { width: 64px; }
.ds-te button:focus-visible, .ds-te a:focus-visible, .ds-te__drop:focus-within { outline: 3px solid #f6be00; outline-offset: 2px; }
@media (max-width: 1100px) {
  .ds-te__grid, .ds-te__pair { grid-template-columns: 1fr; }
  .ds-te__kinds { grid-template-columns: repeat(3, 1fr); }
}
@media (max-width: 640px) {
  .ds-te__cols3, .ds-te__cols12, .ds-te__cols-r, .ds-te__owners, .ds-te__cols2 { grid-template-columns: 1fr; }
  .ds-te__kinds { grid-template-columns: repeat(2, 1fr); }
}

/* ───── Part 19c · Duplicate trucks (board 36) ───── */
.ds-fl__dupes { display: flex; flex-direction: column; gap: 12px; padding: 18px 20px; box-shadow: inset 0 0 0 2px #f6be00, 0 12px 32px -18px rgb(14 36 51 / .25); }
.ds-fl__dupes-head { display: flex; justify-content: space-between; align-items: center; gap: 1rem; flex-wrap: wrap; }
.ds-fl__dupes-head > span { display: flex; flex-direction: column; gap: 2px; }
.ds-fl__dupes-head b { font-size: 17px; }
.ds-fl__dupes-head small { color: #6b7b88; font-size: 12px; }
.ds-fl__dupe { display: flex; align-items: center; gap: 14px; padding: 12px 14px; border-radius: 14px; background: #fffaeb; flex-wrap: wrap; }
.ds-fl__dupe > b { font-size: 18px; min-width: 110px; }
.ds-fl__dupe-copies { flex: 1; display: flex; gap: 8px; flex-wrap: wrap; }
.ds-fl__dupe-copies span { padding: 6px 10px; border-radius: 10px; background: #fff; box-shadow: inset 0 0 0 1px #f3d58a; font-size: 13px; }
.ds-fl__card.is-dupe { box-shadow: inset 0 0 0 2px #f6be00, 0 12px 32px -18px rgb(14 36 51 / .25); }
.ds-dp__grid { display: grid; grid-template-columns: repeat(auto-fit, minmax(26rem, 1fr)); gap: 20px; }
.ds-dp__copy { display: flex; flex-direction: column; gap: 16px; padding: 22px; border-radius: 20px; background: #fff; color: #0e2433; text-align: left; box-shadow: inset 0 0 0 1px #e1e7ec, 0 12px 32px -18px rgb(14 36 51 / .25); }
.ds-dp__copy.is-on { box-shadow: inset 0 0 0 3px #0e2433, 0 12px 32px -18px rgb(14 36 51 / .25); }
.ds-dp__copy.is-on .ds-te__radio { box-shadow: inset 0 0 0 7px #0e2433; }
.ds-dp__copy .ds-te__radio { width: 24px; height: 24px; }
.ds-dp__top { display: flex; align-items: center; gap: 16px; }
.ds-dp__id { flex: 1; display: flex; flex-direction: column; gap: 4px; min-width: 0; }
.ds-dp__id small { color: #6b7b88; font-size: 12px; }
.ds-dp__plate { font-size: 26px; letter-spacing: .02em; }
.ds-dp__stats { display: grid; grid-template-columns: repeat(3, 1fr); gap: 10px; }
.ds-dp__stats > span { padding: 10px 12px; border-radius: 12px; background: #f6f8fa; display: flex; flex-direction: column; min-width: 0; }
.ds-dp__stats small { color: #6b7b88; font-size: 12px; }
.ds-dp__stats b { font-size: 18px; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.ds-dp__foot { color: #6b7b88; font-size: 12px; }
.ds-dp__foot.is-ok { color: #17895e; }
.ds-dp__what { flex-direction: row; align-items: center; gap: 20px; padding: 18px 20px; flex-wrap: wrap; }
.ds-dp__what-text { flex: 1; display: flex; flex-direction: column; gap: 6px; min-width: 18rem; font-size: 14px; color: #33424e; }
.ds-dp__what-text > b { font-size: 16px; color: #0e2433; }
.ds-dp__what-text small { color: #6b7b88; font-size: 13px; }
.ds-dp__btns { display: flex; gap: 10px; flex-wrap: wrap; justify-content: center; }
.ds-dp__go { height: 48px; padding: 0 22px; font-size: 15px; }
.ds-dp__done { align-items: center; gap: 12px; max-width: 760px; align-self: center; margin-top: 40px; padding: 28px; text-align: center; color: #33424e; }
.ds-dp__tick { width: 64px; height: 64px; border-radius: 50%; background: #e6f6ef; color: #17895e; font-size: 30px; display: flex; align-items: center; justify-content: center; }
.ds-dp__done-title { font-size: 24px; color: #0e2433; }
.ds-dp__soft { padding: 10px 14px; border-radius: 12px; background: #f6f8fa; color: #6b7b88; font-size: 13px; }
.ds-te__exists { display: flex; align-items: center; gap: 14px; padding: 14px 16px; border-radius: 14px; background: #fff4d6; color: #6b4e00; flex-wrap: wrap; }
.ds-te__exists.is-info { background: #eef6ff; color: #1d5f99; }
.ds-te__exists > span:nth-child(2) { flex: 1; display: flex; flex-direction: column; gap: 2px; min-width: 14rem; }
.ds-te__exists small { font-size: 12px; }
.ds-te__exists-icon { font-size: 22px; }
.ds-te__input.is-clash { box-shadow: inset 0 0 0 2px #f39a1e; }
.ds-te__input.is-free { box-shadow: inset 0 0 0 2px #17895e; }
.ds-te__okline { padding: 10px 14px; border-radius: 12px; background: #e6f6ef; color: #17895e; font-size: 13px; }

/* ───── Part 20a · Missing barangay (boards 37, 38) ───── */
.ds-ad { gap: 18px; }
.ds-ad__top { display: flex; justify-content: space-between; align-items: flex-end; gap: 1rem; flex-wrap: wrap; }
.ds-ad__pick { width: auto; min-width: 14rem; background: #fff; }
.ds-ad__tile { gap: 4px; padding: 16px 18px; }
.ds-ad__tile.is-ring { box-shadow: inset 0 0 0 2px #f6be00, 0 12px 32px -18px rgb(14 36 51 / .25); }
.ds-ad__big { font-size: 26px; }
.ds-ad__pending { display: flex; justify-content: space-between; align-items: center; gap: 1rem; padding: 10px 14px; border-radius: 14px; background: #eef6ff; color: #1d5f99; font-size: 13px; flex-wrap: wrap; }
.ds-ad__table { padding: 6px 18px; gap: 0; }
.ds-ad__row { display: grid; grid-template-columns: 1.1fr 2.2fr 1.5fr 1.3fr 1.2fr; gap: 12px; padding: 12px 0; border-bottom: 1px solid #eef1f4; align-items: center; font-size: 14px; }
.ds-ad__row.is-head { padding: 10px 0; font-size: 12px; color: #6b7b88; font-weight: 700; border-bottom-color: #e3e8ec; }
.ds-ad__who { display: flex; flex-direction: column; min-width: 0; }
.ds-ad__who small, .ds-ad__as small, .ds-ad__how small { color: #6b7b88; font-size: 12px; }
.ds-ad__who b.is-empty { color: #9aa7b2; }
.ds-ad__as { color: #33424e; display: flex; flex-direction: column; min-width: 0; overflow-wrap: anywhere; }
.ds-ad__how { display: flex; flex-direction: column; gap: 4px; align-items: flex-start; }
.ds-ad__act { display: flex; gap: 6px; justify-content: flex-end; flex-wrap: wrap; }
.ds-ad__sm { height: 34px; }
.ds-ad__done { color: #17895e; font-weight: 700; font-size: 12px; text-align: right; }
.ds-ad__done.is-muted { color: #6b7b88; font-weight: 400; }
.ds-ad__empty { padding: 18px 0; }
.ds-ad__moreb { padding: 12px 0; }
.ds-cb__pill.is-warn { background: #fff4d6; color: #8a5a00; }
.ds-ad__one { display: grid; grid-template-columns: 1.15fr 1fr; gap: 20px; align-items: start; }
.ds-ad__col { display: flex; flex-direction: column; gap: 16px; min-width: 0; }
.ds-ad__card { gap: 12px; padding: 20px 22px; }
.ds-ad__h { font-size: 16px; }
.ds-ad__addr { padding: 14px 16px; border-radius: 14px; background: #f6f8fa; font-size: 17px; line-height: 1.7; }
.ds-ad__mark { background: #e6f6ef; border-radius: 4px; padding: 0 4px; color: inherit; }
.ds-ad__mark.is-subdivision { background: #fff0d1; }
.ds-ad__mark.is-landmark { background: #e6f4ff; }
.ds-ad__opt { display: flex; align-items: center; gap: 12px; padding: 12px 14px; border-radius: 14px; color: #0e2433; background: #f6f8fa; box-shadow: inset 0 0 0 1px #e1e7ec; text-align: left; }
.ds-ad__opt > span:nth-child(2) { flex: 1; display: flex; flex-direction: column; }
.ds-ad__opt small { color: #6b7b88; font-size: 12px; }
.ds-ad__opt.is-on { background: #fff; box-shadow: inset 0 0 0 2px #0e2433; }
.ds-ad__opt.is-on .ds-te__radio { box-shadow: inset 0 0 0 6px #0e2433; }
.ds-ad__use { display: flex; gap: 12px; align-items: center; flex-wrap: wrap; margin-top: 4px; }
.ds-ad__go { height: 44px; }
.ds-ad__go:disabled { opacity: .5; }
.ds-ad__also { display: flex; gap: 8px; align-items: center; font-size: 13px; color: #33424e; }
.ds-ad__map { width: 100%; height: 380px; border: 0; border-radius: 14px; background: #e9efe6; }
.ds-ad__nomap { height: 380px; border-radius: 14px; background: linear-gradient(135deg, #e9efe6, #dfe9f0); display: flex; align-items: center; justify-content: center; text-align: center; padding: 20px; color: #33424e; }
.ds-ad__more { display: inline-block; margin-top: 4px; font-size: 12px; font-weight: 700; color: #1d5f99; }
.ds-ad__master { display: flex; align-items: center; gap: 12px; }
.ds-ad__model { font-size: 12px; padding: 5px 12px; }
.ds-ad__bigswitch { width: 54px; height: 30px; }
.ds-ad__bigswitch i { width: 22px; height: 22px; }
.ds-ad__bigswitch.is-on i { left: 28px; }
.ds-ad__set { display: grid; grid-template-columns: 1.4fr 1fr; gap: 20px; align-items: start; }
.ds-ad__set.is-off { opacity: .5; }
.ds-ad__optrow { display: flex; align-items: center; gap: 14px; padding: 13px 4px; border-top: 1px solid #eef1f4; color: #0e2433; text-align: left; }
.ds-ad__icon { font-size: 20px; width: 28px; flex: none; }
.ds-ad__optt { flex: 1; display: flex; flex-direction: column; gap: 2px; }
.ds-ad__optt > span { display: flex; gap: 8px; align-items: center; }
.ds-ad__optt small { color: #6b7b88; font-size: 12px; }
.ds-ad__smswitch { width: 44px; height: 24px; }
.ds-ad__smswitch i { top: 3px; left: 3px; width: 18px; height: 18px; }
.ds-ad__smswitch.is-on i { left: 23px; }
.ds-ad__level { display: flex; align-items: center; gap: 12px; padding: 14px 4px 4px; border-top: 1px solid #eef1f4; flex-wrap: wrap; }
.ds-ad__level > span:first-child { flex: 1; display: flex; flex-direction: column; gap: 2px; min-width: 14rem; }
.ds-ad__level small { color: #6b7b88; font-size: 12px; }
.ds-ad__step { display: flex; align-items: center; gap: 12px; padding: 10px 12px; border-radius: 12px; background: #f6f8fa; }
.ds-ad__step.is-ai { background: #fffaeb; }
.ds-ad__step > span:nth-child(2) { flex: 1; display: flex; flex-direction: column; }
.ds-ad__step small { color: #6b7b88; font-size: 12px; }
.ds-ad__step .ds-cb__pill { background: #fff; }
.ds-ad__num { width: 26px; height: 26px; border-radius: 50%; background: #0e2433; color: #fff; display: flex; align-items: center; justify-content: center; font-size: 12px; flex: none; }
.ds-ad__month { display: grid; grid-template-columns: 1fr 1fr; gap: 10px; }
.ds-ad__month > span { padding: 10px 12px; border-radius: 12px; background: #f6f8fa; display: flex; flex-direction: column; }
.ds-ad__month small { color: #6b7b88; font-size: 12px; }
.ds-ad__month b { font-size: 20px; }
.ds-ad__try { display: grid; grid-template-columns: 1fr 1.2fr; gap: 20px; align-items: start; }
.ds-ad__sample { display: flex; flex-direction: column; gap: 2px; padding: 12px 14px; border-radius: 14px; color: #0e2433; text-align: left; background: #f6f8fa; box-shadow: inset 0 0 0 1px #e1e7ec; }
.ds-ad__sample.is-on { background: #fff; box-shadow: inset 0 0 0 2px #0e2433; }
.ds-ad__sample small { color: #6b7b88; font-size: 12px; }
.ds-ad__rhead { display: flex; justify-content: space-between; align-items: center; gap: 1rem; }
.ds-ad__tag { font-size: 12px; padding: 5px 12px; }
.ds-ad__tag.is-used, .ds-ad__kv.is-used, .ds-ad__next.is-used { background: #e6f6ef; color: #17895e; }
.ds-ad__tag.is-check, .ds-ad__kv.is-check { background: #fff4d6; color: #8a5a00; }
.ds-ad__tag.is-none, .ds-ad__kv.is-none { background: #eef1f4; color: #6b7b88; }
.ds-ad__kv { display: flex; flex-direction: column; gap: 4px; }
.ds-ad__kv > span, .ds-ad__kv > b { padding: 12px 14px; border-radius: 12px; background: #f6f8fa; font-size: 15px; }
.ds-ad__kv.is-plain > span { background: transparent; padding: 0; font-size: 14px; color: #33424e; }
.ds-ad__kv small { color: #6b7b88; font-size: 12px; }
.ds-ad__two { display: grid; grid-template-columns: 1fr 1fr; gap: 10px; }
.ds-ad__two .ds-ad__kv { padding: 12px 14px; border-radius: 12px; background: #f6f8fa; }
.ds-ad__two .ds-ad__kv > b { padding: 0; background: transparent; font-size: 22px; color: #0e2433; }
.ds-ad__two .ds-ad__kv.is-used { background: #e6f6ef; } .ds-ad__two .ds-ad__kv.is-check { background: #fff4d6; } .ds-ad__two .ds-ad__kv.is-none { background: #eef1f4; }
.ds-ad__next { padding: 10px 14px; border-radius: 12px; font-size: 13px; background: #f6f8fa; color: #6b7b88; }
.ds-ad__next.is-check { background: #fff4d6; color: #6b4e00; }
.ds-ad__cmp { display: grid; grid-template-columns: 1.1fr 1.2fr 1.2fr; gap: 16px; padding: 13px 0; border-bottom: 1px solid #eef1f4; font-size: 14px; align-items: center; }
.ds-ad__cmp.is-head { padding: 12px 0; font-size: 12px; color: #6b7b88; font-weight: 700; border-bottom-color: #e3e8ec; }
.ds-ad__muted { color: #6b7b88; }
.ds-ad__tick { color: #17895e; font-weight: 800; margin-right: 8px; }
.ds-ad__info { padding: 12px 16px; border-radius: 14px; background: #eef6ff; color: #1d5f99; font-size: 14px; }
.ds-mp__brgy { font-style: normal; font-size: 11px; font-weight: 700; padding: 1px 6px; border-radius: 999px; background: #eef1f4; color: #6b7b88; }
.ds-mp__brgy.is-ai { background: #fff4d6; color: #8a5a00; }
.ds-mp__brgy.is-ok { background: #e6f6ef; color: #17895e; }
@media (max-width: 1100px) {
  .ds-ad__one, .ds-ad__set, .ds-ad__try { grid-template-columns: 1fr; }
  .ds-ad__row { grid-template-columns: 1fr 1fr; }
  .ds-ad__row.is-head { display: none; }
}

/* ───── Part 20b · Plan trips by city (board 30b) ───── */
.ds-pt { display: flex; flex-direction: column; gap: 18px; color: #0e2433; }
.ds-pt__top { display: flex; align-items: flex-end; justify-content: space-between; gap: 24px; flex-wrap: wrap; }
.ds-pt__title { display: flex; flex-direction: column; gap: 6px; flex: 1; min-width: 20rem; max-width: 64rem; }
.ds-pt__days { flex: none; }
.ds-pt__title small { color: #6b7b88; font-size: 15px; }
.ds-pt__h { display: flex; align-items: center; gap: 10px; }
.ds-pt__h h1 { margin: 0; font-size: 28px; font-weight: 900; letter-spacing: -0.02em; }
.ds-pt__logo { width: 34px; height: 34px; border-radius: 10px; background: #0e2433; color: #f6be00; display: flex; align-items: center; justify-content: center; font-weight: 900; }
.ds-pt__days { display: flex; gap: 8px; align-items: center; }
.ds-pt__date { width: auto; background: #fff; }
.ds-pt__ask { flex-direction: row; align-items: center; gap: 14px; padding: 14px 16px; flex-wrap: wrap; }
.ds-pt__spark { font-size: 20px; }
.ds-pt__asktext { flex: 1; display: flex; flex-direction: column; gap: 8px; min-width: 18rem; }
.ds-pt__asktext b { font-size: 14px; }
.ds-pt__chips { display: flex; gap: 8px; flex-wrap: wrap; }
.ds-pt__chip { height: 34px; padding: 0 14px; border-radius: 999px; font-weight: 700; font-size: 13px; background: #eef1f4; color: #33424e; }
.ds-pt__chip.is-on { background: #0e2433; color: #fff; }
.ds-pt__type { width: 360px; max-width: 100%; }
.ds-pt__type .ds-te__input { background: #fff; box-shadow: inset 0 0 0 1px #e3e8ec; font-size: 14px; }
.ds-pt__grid { display: grid; grid-template-columns: 330px 1fr 340px; gap: 20px; align-items: start; }
.ds-pt__left { gap: 10px; }
.ds-pt__lhead { display: flex; justify-content: space-between; align-items: baseline; gap: 8px; }
.ds-pt__lhead b { font-size: 17px; }
.ds-pt__lhead small, .ds-pt__muted { color: #6b7b88; font-size: 12px; }
.ds-pt__big { font-size: 18px !important; }
.ds-pt__prov { display: flex; flex-direction: column; gap: 6px; padding: 10px 12px; border-radius: 14px; background: #fff; box-shadow: inset 0 0 0 1px #eef1f4; }
.ds-pt__prov.is-planned { background: #f6f8fa; box-shadow: none; }
.ds-pt__provhead { display: flex; justify-content: space-between; align-items: baseline; color: #0e2433; text-align: left; }
.ds-pt__provhead b { font-size: 14px; }
.ds-pt__provhead span { font-size: 13px; color: #6b7b88; }
.ds-pt__bar { height: 6px; border-radius: 999px; background: #eef1f4; overflow: hidden; }
.ds-pt__bar i { display: block; height: 100%; border-radius: 999px; background: #1d9e75; }
.ds-pt__bar i.is-mid { background: #ef9f27; } .ds-pt__bar i.is-old { background: #e24b4a; }
.ds-pt__provfoot { display: flex; justify-content: space-between; font-size: 12px; color: #6b7b88; }
.ds-pt__provfoot b { color: #8a5a00; } .ds-pt__provfoot b.is-in { color: #17895e; }
.ds-pt__cities { display: flex; flex-direction: column; gap: 4px; padding-top: 4px; border-top: 1px dashed #dfe5ea; }
.ds-pt__cities > span { display: flex; justify-content: space-between; gap: 8px; font-size: 13px; }
.ds-pt__cities em { font-style: normal; color: #17895e; font-size: 12px; }
.ds-pt__unclear { display: flex; justify-content: space-between; align-items: center; gap: 8px; padding: 9px 12px; border-radius: 12px; background: #fff4d6; color: #6b4e00; font-size: 12px; }
.ds-pt__mid { display: flex; flex-direction: column; gap: 14px; min-width: 0; }
.ds-pt__made { padding: 14px 16px; border-radius: 16px; background: #e6f6ef; color: #17895e; font-weight: 700; }
.ds-pt__trip { gap: 12px; }
.ds-pt__trip.is-off { opacity: .45; }
.ds-pt__trow { display: flex; align-items: center; gap: 12px; }
.ds-pt__tname { flex: 1; display: flex; flex-direction: column; min-width: 0; }
.ds-pt__tname b { font-size: 18px; }
.ds-pt__tname b span { color: #6b7b88; font-weight: 700; }
.ds-pt__tname small { color: #6b7b88; font-size: 12px; }
.ds-pt__truck { display: flex; align-items: center; gap: 8px; height: 38px; padding: 0 12px; border-radius: 12px; background: #eef1f4; color: #33424e; font-weight: 800; flex: none; }
.ds-pt__truck span { opacity: .6; }
.ds-pt__truck.is-free { background: #e6f6ef; color: #17895e; }
.ds-pt__truck.is-busy { background: #fff0d1; color: #8a5a00; }
.ds-pt__stops { display: flex; align-items: flex-start; flex-wrap: wrap; padding: 4px 0 2px; row-gap: 8px; }
.ds-pt__stop { display: flex; flex-direction: column; align-items: center; gap: 4px; min-width: 96px; font-size: 12px; text-align: center; }
.ds-pt__dot { width: 12px; height: 12px; border-radius: 50%; background: #0e2433; box-shadow: 0 0 0 4px #e8ecef; }
.ds-pt__line { width: 48px; height: 2px; background: #c9d2d9; margin-top: 5px; }
.ds-pt__fillrow { display: flex; align-items: center; gap: 12px; }
.ds-pt__fill { flex: 1; height: 34px; border-radius: 10px; background: #eef1f4; position: relative; overflow: hidden; }
.ds-pt__fill i { position: absolute; inset: 0 auto 0 0; background: #bfe6d4; }
.ds-pt__fill i.is-full { background: #f6d77a; }
.ds-pt__fill span { position: absolute; inset: 0; display: flex; align-items: center; padding: 0 12px; font-size: 13px; font-weight: 800; }
.ds-pt__age { font-size: 12px; font-weight: 800; padding: 6px 10px; border-radius: 999px; background: #eef1f4; color: #33424e; white-space: nowrap; }
.ds-pt__age.is-mid { background: #fff0d1; color: #8a5a00; } .ds-pt__age.is-old { background: #fde8e8; color: #8a1f1f; }
.ds-pt__why { display: flex; gap: 8px; align-items: flex-start; font-size: 13px; color: #33424e; }
.ds-pt__why > span:first-child { color: #c99a00; }
.ds-pt__sum { display: flex; align-items: center; justify-content: space-between; gap: 12px; padding: 14px 16px; border-radius: 16px; background: #0e2433; color: #fff; flex-wrap: wrap; }
.ds-pt__sum > span { display: flex; flex-direction: column; }
.ds-pt__sum small { opacity: .7; font-size: 12px; }
.ds-pt__sum button { height: 46px; padding: 0 22px; border-radius: 12px; background: #f6be00; color: #0a1219; font-weight: 900; font-size: 15px; }
.ds-pt__sum button:disabled { opacity: .5; }
.ds-pt__side { display: flex; flex-direction: column; gap: 14px; min-width: 0; }
.ds-pt__card { gap: 10px; }
.ds-pt__h3 { font-size: 17px; }
.ds-pt__trk { display: flex; align-items: center; gap: 10px; padding: 10px 12px; border-radius: 14px; background: #f6f8fa; }
.ds-pt__trk > i { width: 10px; height: 10px; border-radius: 50%; flex: none; }
.ds-pt__trk > span { flex: 1; display: flex; flex-direction: column; min-width: 0; }
.ds-pt__trk > span b { font-size: 14px; }
.ds-pt__trk > span small { color: #6b7b88; font-size: 12px; }
.ds-pt__trk > small { font-weight: 800; font-size: 12px; }
.ds-pt__trk .is-free { background: #17895e; color: #17895e; } .ds-pt__trk .is-busy { background: #c97a00; color: #c97a00; }
.ds-pt__trk .is-kept { background: #6b7b88; color: #6b7b88; } .ds-pt__trk .is-off { background: #c3ccd4; color: #9aa7b2; }
.ds-pt__trk > small.is-free, .ds-pt__trk > small.is-busy, .ds-pt__trk > small.is-kept, .ds-pt__trk > small.is-off { background: transparent; }
.ds-pt__free { border-radius: 20px; padding: 18px; display: flex; flex-direction: column; gap: 10px; background: #fff8e1; box-shadow: inset 0 0 0 1px #f6d77a; font-size: 14px; color: #33424e; }
.ds-pt__free .ds-te__btn { align-self: flex-start; }
.ds-pt__fhead { display: flex; align-items: center; gap: 8px; color: #0e2433; }
.ds-pt__fhead span { color: #c99a00; }
.ds-pt__un { display: flex; justify-content: space-between; gap: 8px; font-size: 13px; padding: 6px 0; border-bottom: 1px solid #e3e8ec; }
.ds-pt__un b { color: #33424e; } .ds-pt__un b.is-here { color: #17895e; }
@media (max-width: 1280px) { .ds-pt__grid { grid-template-columns: 1fr 1fr; } .ds-pt__mid { grid-column: 1 / -1; order: -1; } }
@media (max-width: 800px) { .ds-pt__grid { grid-template-columns: 1fr; } }
.ds-tp__cities { margin: 0; padding: 10px 14px; border-radius: 12px; background: #eef6ff; color: #1d5f99; font-size: 13px; display: flex; flex-direction: column; gap: 2px; }
.ds-tp__cities small { color: #33424e; }

/* ───── Two warehouses (board 40) ───── */
.ds-wc { gap: 16px; }
.ds-wc__grid { display: grid; grid-template-columns: repeat(auto-fit, minmax(22rem, 1fr)); gap: 18px; align-items: start; }
.ds-wc__card { gap: 12px; padding: 18px 20px; }
.ds-wc__head { display: flex; justify-content: space-between; align-items: center; gap: 8px; }
.ds-wc__head > span:first-child { display: flex; flex-direction: column; }
.ds-wc__head b { font-size: 19px; }
.ds-wc__head small { color: #6b7b88; font-size: 12px; }
.ds-cb__pill.is-info { background: #e6f4ff; color: #1d5f99; }
.ds-wc__chips { display: flex; flex-wrap: wrap; gap: 8px; }
.ds-wc__chip { height: 32px; padding: 0 12px; border-radius: 999px; background: #eef1f4; color: #33424e; font-size: 13px; font-weight: 700; display: inline-flex; align-items: center; gap: 6px; }
.ds-wc__chip.is-own { background: #fff0d1; color: #8a5a00; }
.ds-wc__chip button { opacity: .5; font-size: 12px; } .ds-wc__chip button:hover { opacity: 1; }
.ds-wc__add { display: flex; gap: 8px; flex-wrap: wrap; align-items: center; }
.ds-wc__plus { height: 32px; padding: 0 12px; border-radius: 999px; box-shadow: inset 0 0 0 1px #c3ccd4; background: #fff; font-size: 13px; font-weight: 700; color: #33424e; }
.ds-wc__form { display: flex; gap: 8px; flex: 1; min-width: 14rem; }
.ds-wc__form .ds-te__input { height: 36px; font-size: 14px; }
.ds-wc__towns { display: flex; flex-direction: column; gap: 6px; padding: 12px; border-radius: 14px; background: #f6f8fa; font-size: 13px; }
.ds-wc__towns > span { display: flex; justify-content: space-between; gap: 8px; }
.ds-wc__towns .ds-te__input { background: #fff; }
.ds-wc__side { display: flex; flex-direction: column; gap: 14px; }
.ds-wc__conflict { border-radius: 20px; padding: 18px; display: flex; flex-direction: column; gap: 10px; background: #fff4d6; box-shadow: inset 0 0 0 1px #f6d77a; color: #6b4e00; font-size: 13px; }
.ds-wc__conflict b { color: #0e2433; font-size: 15px; }
.ds-wc__btns { display: flex; gap: 8px; }
.ds-wc__ghost { background: transparent; box-shadow: none; color: #6b4e00; }
.ds-wc__asked { padding: 12px 14px; border-radius: 14px; background: #eef6ff; color: #1d5f99; font-size: 13px; }
.ds-wc__req { display: flex; justify-content: space-between; align-items: center; gap: 8px; padding: 10px 0; border-top: 1px solid #eef1f4; font-size: 13px; flex-wrap: wrap; }
.ds-wc__req > span:first-child { display: flex; flex-direction: column; }
.ds-wc__req small { color: #6b7b88; }
.ds-wc__ok { padding: 9px 12px; border-radius: 12px; background: #e6f6ef; color: #17895e; font-size: 13px; }
.ds-wc__info { padding: 9px 12px; border-radius: 12px; background: #f6f8fa; color: #33424e; font-size: 13px; }
.ds-wc__tgrid { display: grid; grid-template-columns: 1.3fr 1fr; gap: 20px; align-items: start; }
.ds-wc__prow { display: flex; flex-direction: column; gap: 6px; padding: 10px 12px; border-radius: 14px; background: #f6f8fa; }
.ds-wc__prow b { font-size: 14px; }
.ds-wc__pick { display: flex; gap: 8px; margin-top: 6px; }
.ds-wc__sel { height: 34px; border-radius: 10px; border: 0; background: rgb(255 255 255 / .12); color: #fff; padding: 0 10px; font-size: 13px; }
.ds-wc__sel option { color: #0e2433; }
.ds-wc__stop { border-radius: 20px; padding: 18px; display: flex; flex-direction: column; gap: 8px; background: #fde8e8; color: #8a1f1f; font-size: 13px; }
.ds-wc__stop b { font-size: 15px; }
.ds-wc__row { display: grid; grid-template-columns: 1.2fr .7fr 2fr 1.6fr 1.3fr; gap: 12px; padding: 14px 0; border-bottom: 1px solid #eef1f4; align-items: center; font-size: 14px; }
.ds-wc__row.is-head { padding: 12px 0; font-size: 12px; color: #6b7b88; font-weight: 700; border-bottom-color: #e3e8ec; }
.ds-wc__split { display: flex; flex-direction: column; gap: 6px; }
.ds-wc__bar { display: flex; height: 12px; border-radius: 999px; overflow: hidden; background: #eef1f4; }
.ds-wc__bar i { display: block; height: 100%; }
.ds-wc__tip { font-size: 13px; }
.ds-wc__row .ds-fl__seg button { height: 30px; font-size: 12px; }
.ds-pt__transfer { display: flex; justify-content: space-between; align-items: center; gap: 8px; padding: 9px 12px; border-radius: 12px; background: #eef6ff; color: #1d5f99; font-size: 12px; }
@media (max-width: 1100px) { .ds-wc__tgrid { grid-template-columns: 1fr; } .ds-wc__row { grid-template-columns: 1fr 1fr; } .ds-wc__row.is-head { display: none; } }

/* ───── Part 21 · top-up, truck full, bypass (board 39) ───── */
.ds-ld__early.is-full { background: #fde8e8; color: #8a1f1f; }
.ds-ld__bypass, .ds-ld__citytop { display: flex; flex-wrap: wrap; align-items: center; gap: .4rem .8rem; padding: .7rem .9rem; border-radius: .8rem; font-size: .9rem; }
.ds-ld__bypass { background: #eef6ff; color: #1d5f99; }
.ds-ld__citytop { background: #fff8e1; color: #6b4e00; box-shadow: inset 0 0 0 1px #f6d77a; }
.ds-ld__reasons { display: flex; gap: .4rem; flex-wrap: wrap; }
.ds-sx__citytop { margin: 10px 0; padding: 16px; border-radius: 18px; background: #2a2410; box-shadow: inset 0 0 0 1px #6b5a1c; display: flex; flex-direction: column; gap: 10px; color: #eef3f6; }
.ds-sx__citytop > b { color: #f6d77a; }
.ds-sx__reasons { display: flex; flex-direction: column; gap: 8px; }
.ds-sx__reasons button { height: 46px; border-radius: 12px; background: rgb(255 255 255 / .08); color: #eef3f6; font-weight: 700; text-align: left; padding: 0 14px; }
.ds-pt__top { display: flex; flex-direction: column; gap: 10px; padding: 14px; border-radius: 14px; background: #fff8e1; box-shadow: inset 0 0 0 1px #f6d77a; }
.ds-pt__top > b span { color: #c99a00; }
.ds-pt__topopt { display: flex; align-items: center; gap: 12px; padding: 10px 12px; border-radius: 12px; text-align: left; color: #0e2433; }
.ds-pt__topopt.is-on { background: #fff; }
.ds-pt__topopt .ds-te__radio { box-shadow: inset 0 0 0 2px #c9a64a; width: 18px; height: 18px; }
.ds-pt__topopt.is-on .ds-te__radio { box-shadow: inset 0 0 0 6px #0e2433; }
.ds-pt__topopt > span:nth-child(2) { flex: 1; display: flex; flex-direction: column; }
.ds-pt__topopt small { color: #6b4e00; font-size: 12px; }
.ds-pt__topopt .ds-cb__pill { background: #fff; color: #6b4e00; }
.ds-pt__topbtns { display: flex; gap: 8px; }
.ds-pt__ok { color: #17895e; font-weight: 700; font-size: 13px; }
.ds-pt__sets { display: flex; flex-direction: column; gap: 6px; padding: 12px 14px; border-radius: 14px; background: #f6f8fa; }
.ds-pt__set { display: flex; justify-content: space-between; align-items: center; gap: 8px; font-size: 13px; padding: 6px 0; border-top: 1px solid #e3e8ec; }
.ds-pt__how { display: flex; gap: 10px; font-size: 13px; color: #33424e; }
.ds-pt__how b { width: 24px; height: 24px; border-radius: 50%; background: #0e2433; color: #fff; display: flex; align-items: center; justify-content: center; font-size: 12px; flex: none; }
.ds-pt__sum .ds-wc__sel { max-width: 15rem; }
.ds-tr__grid { display: grid; grid-template-columns: 1.5fr 1fr; gap: 20px; align-items: start; }
.ds-tr__row { display: grid; grid-template-columns: 1.4fr 2fr; gap: 14px; padding: 14px 0; border-bottom: 1px solid #eef1f4; align-items: center; }
.ds-tr__row.is-head { padding: 12px 0; font-size: 12px; color: #6b7b88; font-weight: 700; border-bottom-color: #e3e8ec; }
.ds-tr__row .ds-fl__seg button { height: 32px; font-size: 12px; }
.ds-tr__note { padding: 12px 0; }
.ds-tr__reason { display: flex; justify-content: space-between; padding: 8px 12px; border-radius: 12px; background: #f6f8fa; font-size: 14px; }
.ds-ov__row { display: grid; grid-template-columns: .9fr 1.3fr .8fr 1.5fr 1.3fr; gap: 10px; padding: 11px 0; border-bottom: 1px solid #eef1f4; font-size: 13px; align-items: center; }
.ds-ov__row.is-head { font-size: 12px; color: #6b7b88; font-weight: 700; border-bottom-color: #e3e8ec; }
.ds-ov__row > span { display: flex; flex-direction: column; }
.ds-ov__row small { color: #6b7b88; font-size: 12px; }
.ds-ov__row .ds-ad__act { flex-direction: row; }
.ds-ov__bar { display: flex; flex-direction: column; gap: 4px; font-size: 13px; }
@media (max-width: 1100px) { .ds-tr__grid { grid-template-columns: 1fr; } .ds-ov__row { grid-template-columns: 1fr 1fr; } .ds-ov__row.is-head { display: none; } }
.ds-pt__top, .ds-pt__sets { align-self: stretch; align-items: stretch; text-align: left; width: 100%; }
.ds-pt__topopt { width: 100%; }
.ds-pt__topbtns { justify-content: flex-start; }
.ds-ov__row .ds-ad__act { flex-wrap: nowrap; gap: 6px; justify-content: flex-end; }
.ds-ov__row { grid-template-columns: .9fr 1.2fr .7fr 1.4fr 1.6fr; }
.ds-pt__provs { display: flex; flex-direction: column; gap: inherit; }
.ds-ha__grid { display: grid; grid-template-columns: 1fr 1fr 380px; gap: 18px; align-items: start; }
.ds-ha__name { display: flex; align-items: center; gap: 10px; }
.ds-ha__name i { width: 14px; height: 14px; border-radius: 4px; background: var(--hub, #1d6fb8); flex: none; }
.ds-ha__name > span { display: flex; flex-direction: column; }
.ds-ha__chip { background: color-mix(in srgb, var(--hub, #1d6fb8) 12%, #fff); color: color-mix(in srgb, var(--hub, #1d6fb8) 80%, #000); }
.ds-ha__add { display: grid; grid-template-columns: 1fr 1fr 1fr auto; gap: 6px; }
.ds-ha__split { display: flex; height: 14px; border-radius: 999px; overflow: hidden; background: #e8ecef; }
.ds-ha__split i { background: #1d6fb8; }
.ds-ha__split i.is-b { background: #c97a00; }
.ds-ha__req { display: flex; flex-direction: column; gap: 6px; padding: 12px; border-radius: 14px; background: #f6f8fa; }
.ds-ha__ok { padding: 9px 12px; border-radius: 12px; background: #e6f6ef; color: #17895e; font-size: 13px; }
.ds-ha__warn { padding: 9px 12px; border-radius: 12px; background: #fff4d6; color: #6b4e00; font-size: 13px; }
.ds-ha__off { display: flex; flex-direction: column; gap: 8px; padding: 14px 16px; border-radius: 16px; background: #fde8e8; color: #8a1f1f; font-size: 13px; }
.ds-ha__off b { font-size: 14px; }
.ds-ha__btnbad { background: #8a1f1f !important; color: #fff !important; }
@media (max-width: 1200px) { .ds-ha__grid { grid-template-columns: 1fr; } .ds-ha__add { grid-template-columns: 1fr; } }
.ds-hs__grid { display: grid; grid-template-columns: 380px 1fr 380px; gap: 18px; align-items: start; }
.ds-hs__form { display: flex; flex-direction: column; gap: 10px; }
.ds-hs__form label { display: flex; flex-direction: column; gap: 4px; }
.ds-hs__form small { color: #6b7b88; font-weight: 700; font-size: 12px; }
.ds-hs__sug { display: flex; align-items: center; gap: 12px; padding: 10px 12px; border-radius: 12px; background: #eef6ff; text-align: left; width: 100%; }
.ds-hs__sug.is-off { background: #f6f8fa; opacity: .6; }
.ds-hs__sug i { width: 20px; height: 20px; border-radius: 6px; background: #1d6fb8; color: #fff; display: flex; align-items: center; justify-content: center; font-style: normal; font-size: 13px; flex: none; }
.ds-hs__sug.is-off i { background: #c3ccd4; }
.ds-hs__sug > span { flex: 1; display: flex; flex-direction: column; }
.ds-hs__sug small { color: #6b7b88; font-size: 12px; }
.ds-hs__switch { display: flex; justify-content: space-between; align-items: center; padding: 10px 12px; border-radius: 12px; background: #f6f8fa; }
.ds-hs__sw { width: 44px; height: 24px; border-radius: 999px; background: #c3ccd4; position: relative; }
.ds-hs__sw i { position: absolute; top: 3px; left: 3px; width: 18px; height: 18px; border-radius: 50%; background: #fff; transition: left .15s; }
.ds-hs__sw.is-on { background: #17895e; }
.ds-hs__sw.is-on i { left: 23px; }
@media (max-width: 1200px) { .ds-hs__grid { grid-template-columns: 1fr; } }
.ds-ma__grid { display: grid; grid-template-columns: 1fr 420px; gap: 20px; align-items: start; }
.ds-ma__row { display: flex; justify-content: space-between; padding: 12px 14px; border-radius: 14px; background: #f6f8fa; font-size: 14px; }
.ds-ma__row.is-prov { background: #fff0d1; color: #8a5a00; }
@media (max-width: 1100px) { .ds-ma__grid { grid-template-columns: 1fr; } }
.ds-pt__tabs { display: flex; gap: 8px; border-bottom: 1px solid #dfe5ea; }
.ds-pt__tabs button { height: 44px; padding: 0 16px; display: flex; align-items: center; gap: 8px; font-weight: 800; color: #6b7b88; }
.ds-pt__tabs button.is-on { color: #0e2433; box-shadow: inset 0 -3px 0 #f6be00; }
.ds-pt__tabs button span { padding: 2px 9px; border-radius: 999px; background: #e8ecef; color: #6b7b88; font-size: 12px; }
.ds-pt__tabs button.is-on span { background: #0e2433; color: #fff; }
.ds-pt__sms { display: flex; align-items: center; gap: 8px; font-size: 13px; font-weight: 700; color: #0e2433; text-align: left; }
.ds-pt__sms i { width: 18px; height: 18px; border-radius: 5px; background: #c3ccd4; color: #fff; display: flex; align-items: center; justify-content: center; font-style: normal; font-size: 12px; flex: none; }
.ds-pt__sms.is-on i { background: #1d6fb8; }
.ds-pt__sms small { font-weight: 400; color: #6b7b88; }
.ds-pt__sms:disabled { opacity: .5; }
.ds-pt__smslink { text-decoration: underline; color: inherit; }
.ds-ph__ai { display: flex; gap: 14px; padding: 14px 18px; border-radius: 18px; background: #fff8e1; box-shadow: inset 0 0 0 1px #f6d77a; }
.ds-ph__aitext { display: flex; flex-direction: column; gap: 4px; font-size: 14px; color: #4a3800; }
.ds-ph__why { display: flex; flex-direction: column; gap: 8px; padding: 12px 16px; border-radius: 14px; background: #fff4d6; }
.ds-ph__reasons { display: flex; gap: 6px; flex-wrap: wrap; }
.ds-ph__reasons button { height: 32px; padding: 0 12px; border-radius: 999px; background: #fff; box-shadow: inset 0 0 0 1px #e5c46a; font-size: 13px; font-weight: 700; color: #6b4e00; }
.ds-ph__reasons button.is-cancel { box-shadow: none; background: transparent; }
.ds-ph__grid { display: grid; grid-template-columns: repeat(auto-fill, minmax(340px, 1fr)); gap: 14px; align-items: start; }
.ds-ph__card { display: flex; flex-direction: column; gap: 10px; padding: 16px 18px; box-shadow: inset 4px 0 0 var(--hub, #1d6fb8), 0 1px 0 #e3e8ec, 0 12px 32px -18px rgb(14 36 51 / .25); }
.ds-ph__head { display: flex; justify-content: space-between; align-items: center; gap: 8px; }
.ds-ph__head > span:first-child { display: flex; flex-direction: column; }
.ds-ph__head b { font-size: 17px; }
.ds-ph__head small { color: #6b7b88; font-size: 12px; }
.ds-ph__cities { display: flex; flex-direction: column; gap: 4px; }
.ds-ph__cities > span { display: flex; justify-content: space-between; align-items: center; gap: 8px; padding: 6px 10px; border-radius: 10px; background: #f6f8fa; font-size: 13px; }
.ds-ph__cities button { font-size: 12px; font-weight: 700; color: #1d6fb8; white-space: nowrap; }
.ds-ph__when { align-self: flex-start; }
.ds-ph__when button { height: 30px; font-size: 12px; }
.ds-ph__part { display: flex; flex-direction: column; gap: 6px; padding: 10px 12px; border-radius: 12px; background: #f6f8fa; }
.ds-ph__part .ds-ph__head b { font-size: 14px; }
.ds-ph__part small { font-size: 12px; color: #33424e; }
.ds-ph__bar { height: 24px; border-radius: 8px; background: #e3e8ec; overflow: hidden; display: flex; }
.ds-ph__bar i { background: #bfe6d4; display: flex; align-items: center; padding-left: 10px; font-size: 12px; font-weight: 700; font-style: normal; white-space: nowrap; }
.ds-ph__truck { align-self: flex-start; }
.ds-ph__tip { color: #33424e; font-size: 13px; }
.ds-ph__btns { display: flex; gap: 8px; flex-wrap: wrap; }
.ds-ph__done { padding: 9px 12px; border-radius: 10px; background: #eef1f4; color: #33424e; font-size: 13px; font-weight: 700; }
.ds-ph__done.is-made { background: #e6f6ef; color: #17895e; }
.ds-pt__transfer.is-bad { background: #fde8e8; color: #8a1f1f; }
.ds-sms__follow { display: block; margin: -2px 0 6px; padding: 8px 12px; border-radius: 10px; background: #f6f8fa; color: #6b7b88; font-size: 12px; }
.ds-wc__head > span.ds-ha__name:first-child { flex-direction: row; align-items: center; }
.ds-ha__add { grid-template-columns: 1fr 1fr; }
.ds-ha__add .ds-te__btn { justify-self: start; }
.ds-wc__towns .ds-wc__chips { justify-content: flex-start; }
.ds-ph__truck.is-none { background: #eef1f4; color: #6b7b88; }
.ds-tp__lock { display: flex; flex-direction: column; gap: 8px; padding: 14px 16px; border-radius: 14px; background: #f6f8fa; }
.ds-tp__lock.is-ok { background: #eefaf4; box-shadow: inset 0 0 0 1px #bfe6d4; }
.ds-tp__lockhead { display: flex; justify-content: space-between; align-items: baseline; gap: 8px; }
.ds-tp__lockhead small, .ds-tp__lock > small { color: #6b7b88; font-size: 12px; }
.ds-tp__check { display: flex; gap: 10px; align-items: center; font-size: 14px; }
.ds-tp__check i { width: 22px; height: 22px; border-radius: 50%; background: #fde8e8; color: #8a1f1f; display: flex; align-items: center; justify-content: center; font-style: normal; font-size: 12px; font-weight: 900; flex: none; }
.ds-tp__check.is-ok i { background: #e6f6ef; color: #17895e; }
.ds-tp__check > span { display: flex; flex-direction: column; }
.ds-tp__check small { color: #6b7b88; font-size: 12px; }
.ds-tl__trip { display: flex; flex-direction: column; gap: 4px; align-items: flex-start; }
.ds-tl__trip b { font-size: 15px; color: #0e2433; }
.ds-tl__trip small, .ds-tl__goes small, .ds-tl__truck small, .ds-tl__boxes small, .ds-tl__status small { color: #6b7b88; font-size: 12px; }
.ds-tl__made { display: inline-flex; align-items: center; height: 22px; padding: 0 8px; border-radius: 999px; font-size: 11px; font-weight: 800; white-space: nowrap; }
.ds-tl__made.is-ai { background: #fff0d1; color: #8a5a00; }
.ds-tl__made.is-plan { background: #e6f4ff; color: #1d5f99; }
.ds-tl__made.is-changed { background: #efeafd; color: #5b3fc4; }
.ds-tl__made.is-manual { background: #eef1f4; color: #33424e; }
.ds-tl__goes { display: flex; flex-direction: column; gap: 2px; min-width: 180px; }
.ds-tl__goes > span { display: flex; align-items: center; gap: 6px; }
.ds-tl__goes i { width: 8px; height: 8px; border-radius: 50%; flex: none; }
.ds-tl__truck { display: flex; align-items: center; gap: 8px; }
.ds-tl__truck > i { width: 32px; height: 32px; border-radius: 50%; background: #eef1f4; display: flex; align-items: center; justify-content: center; font-size: 11px; font-weight: 800; font-style: normal; flex: none; }
.ds-tl__truck > span { display: flex; flex-direction: column; }
.ds-tl__boxes { display: flex; flex-direction: column; gap: 5px; min-width: 190px; }
.ds-tl__bar { height: 8px; border-radius: 999px; background: #e8ecef; display: flex; overflow: hidden; }
.ds-tl__bar i { background: #17895e; }
.ds-tl__bar i.is-l { background: #8fd3b4; }
.ds-tl__status { display: flex; flex-direction: column; gap: 3px; align-items: flex-start; }
.ds-tl__pill { display: inline-flex; align-items: center; height: 26px; padding: 0 10px; border-radius: 999px; font-size: 12px; font-weight: 800; white-space: nowrap; background: #eef1f4; color: #33424e; }
.ds-tl__pill.is-planned, .ds-tl__pill.is-ready { background: #eef6ff; color: #1d5f99; }
.ds-tl__pill.is-loading, .ds-tl__pill.is-back { background: #fff4d6; color: #8a5a00; }
.ds-tl__pill.is-road { background: #e6f4ff; color: #1d5f99; }
.ds-tl__pill.is-closed { background: #e6f6ef; color: #17895e; }
.ds-tl__det { display: flex; flex-direction: column; gap: 14px; }
.ds-tl__detpills { display: flex; gap: 6px; }
.ds-tl__how { display: flex; flex-direction: column; gap: 8px; padding: 14px; border-radius: 14px; background: #fff8e1; }
.ds-tl__how.is-manual { background: #f6f8fa; }
.ds-tl__how > span { display: flex; gap: 8px; font-size: 13px; color: #33424e; }
.ds-tl__how em { width: 18px; flex: none; font-style: normal; }
.ds-tl__facts { display: grid; grid-template-columns: 1fr 1fr; gap: 10px; }
.ds-tl__facts > span { display: flex; flex-direction: column; padding: 10px 12px; border-radius: 12px; background: #f6f8fa; }
.ds-tl__facts small { color: #6b7b88; font-size: 12px; }
.ds-tl__facts b { font-size: 14px; }
.ds-tl__cities { display: flex; flex-direction: column; gap: 6px; }
.ds-tl__cities > span { display: flex; flex-wrap: wrap; gap: 6px; }
.ds-tl__cities > b small { float: right; font-weight: 600; color: #6b7b88; }
/* board 47b: 4 columns, top to bottom then the next column */
.ds-tl__cities ul { margin: 0; padding: 12px 14px 12px 30px; list-style: disc; columns: 4; column-gap: 20px; font-size: 13px; font-weight: 700; background: #f8fafb; border-radius: 14px; }
.ds-tl__cities li { break-inside: avoid; padding: 3px 0; line-height: 1.3; }
.dark .ds-tl__cities ul { background: rgb(255 255 255 / .04); }
@media (max-width: 640px) { .ds-tl__cities ul { columns: 2; } }
.ds-tl__cities li::marker { color: #6b7b88; }
.ds-tl__cities i { height: 28px; padding: 0 10px; border-radius: 999px; background: #eef6ff; color: #1d5f99; font-size: 13px; font-weight: 700; font-style: normal; display: flex; align-items: center; }
.ds-tl__btns { display: flex; gap: 8px; flex-wrap: wrap; }
.ds-tl__hint { color: #6b7b88; font-size: 12px; }
.ds-tl__no { font-size: 15px; font-weight: 800; color: #0e2433; text-decoration: none; }
.ds-tl__no:hover { color: #1d6fb8; text-decoration: underline; }

/* ── Part 22e · New trip and Edit trip (boards 44, 44b) ─────────────────────────────── */
.ds-et__head { display: flex; flex-direction: column; gap: 6px; }
.ds-et__head .ds-te__link { font-size: 13px; font-weight: 700; text-decoration: none; }
.ds-et__line { display: flex; align-items: center; gap: 10px; flex-wrap: wrap; }
.ds-et__line .ds-tl__made { height: 26px; font-size: 12px; padding: 0 10px; }
.ds-et__tiles { display: grid; grid-template-columns: repeat(5, minmax(0, 1fr)); gap: 12px; }
.ds-et__tile { gap: 2px; padding: 12px 16px; }
.ds-et__tile small { color: #6b7b88; font-size: 13px; }
.ds-et__tile b { font-size: 24px; font-weight: 900; letter-spacing: -0.01em; }
.ds-et__tile.is-ok b { color: #17895e; }
.ds-et__tile.is-bad b { color: #c0392b; }
.ds-et__tile.is-warn b { color: #8a5a00; }
@media (max-width: 900px) { .ds-et__tiles { grid-template-columns: repeat(2, minmax(0, 1fr)); } }
.dark .ds-et__tile small { color: #9aa7b2; }

.ds-nt { display: flex; flex-direction: column; gap: 18px; }
.ds-nt__top { display: flex; justify-content: space-between; align-items: flex-end; gap: 1rem; flex-wrap: wrap; }
.ds-nt__top .ds-te__link { text-decoration: none; }
.ds-nt__plan { height: 40px; padding: 0 16px; border-radius: 10px; font-weight: 800; background: #fff4d6; color: #8a5a00; display: inline-flex; align-items: center; text-decoration: none; }
.ds-nt__grid { display: grid; grid-template-columns: minmax(0, 1fr) 340px; gap: 20px; align-items: start; }
.ds-nt__steps { display: flex; flex-direction: column; gap: 16px; min-width: 0; }
.ds-nt__card { gap: 14px; padding: 20px; }
.ds-nt__h { display: flex; align-items: center; gap: 10px; flex-wrap: wrap; }
.ds-nt__h i { width: 26px; height: 26px; border-radius: 999px; background: #0e2433; color: #fff; font-style: normal; font-size: 13px; font-weight: 800; display: inline-flex; align-items: center; justify-content: center; }
.ds-nt__h b { font-size: 17px; }
.ds-nt__h small { color: #6b7b88; font-size: 13px; }
.ds-nt__two { display: grid; grid-template-columns: repeat(2, minmax(0, 1fr)); gap: 12px; }
.ds-nt__two label, .ds-nt__when label { display: flex; flex-direction: column; gap: 6px; font-weight: 700; }
.ds-nt__two label > small, .ds-nt__when label > small { color: #6b7b88; font-size: 13px; }
.ds-nt__opt { display: flex; gap: 12px; align-items: center; text-align: left; padding: 14px 16px; border: 0; border-radius: 14px; background: #f6f8fa; box-shadow: inset 0 0 0 1px #e1e7ec; cursor: pointer; color: #0e2433; }
.ds-nt__opt em { font-style: normal; font-size: 22px; width: 40px; height: 40px; border-radius: 12px; background: #fff; display: flex; align-items: center; justify-content: center; flex: none; }
.ds-nt__opt span { display: flex; flex-direction: column; gap: 2px; }
.ds-nt__opt small { color: #6b7b88; font-size: 13px; }
.ds-nt__opt.is-on { background: #eef6ff; box-shadow: inset 0 0 0 2px #1d6fb8; }
.ds-nt__chips { display: flex; gap: 8px; flex-wrap: wrap; }
.ds-nt__chip { height: 36px; padding: 0 14px; border: 0; border-radius: 999px; background: #f1f4f6; color: #33424e; font-weight: 700; font-size: 14px; cursor: pointer; display: inline-flex; align-items: center; gap: 8px; }
.ds-nt__chip i { width: 10px; height: 10px; border-radius: 3px; }
.ds-nt__chip.is-on { background: #0e2433; color: #fff; }
.ds-nt__trucks { display: grid; grid-template-columns: repeat(auto-fill, minmax(190px, 1fr)); gap: 10px; }
.ds-nt__truck { display: flex; flex-direction: column; gap: 4px; text-align: left; padding: 12px 14px; border: 0; border-radius: 14px; background: #f6f8fa; box-shadow: inset 0 0 0 1px #e1e7ec; cursor: pointer; color: #0e2433; }
.ds-nt__truck small { color: #6b7b88; font-size: 12px; }
.ds-nt__truck.is-on { background: #eef6ff; box-shadow: inset 0 0 0 2px #1d6fb8; }
.ds-nt__truck.is-off { opacity: .5; cursor: not-allowed; }
.ds-nt__trow { display: flex; justify-content: space-between; align-items: center; gap: 6px; }
.ds-nt__trow em { font-style: normal; font-size: 11px; font-weight: 800; padding: 2px 8px; border-radius: 999px; background: #eef1f4; color: #33424e; white-space: nowrap; }
.ds-nt__trow em.is-free { background: #e6f6ef; color: #17895e; }
.ds-nt__trow em.is-busy { background: #fff4d6; color: #8a5a00; }
.ds-nt__crew { white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
.ds-nt__when { display: grid; grid-template-columns: 1.3fr 1fr 1fr; gap: 14px; align-items: start; }
.ds-nt__field { display: flex; flex-direction: column; gap: 4px; }
.ds-nt__field em { font-style: normal; font-size: 12px; font-weight: 700; }
.ds-nt__field em.is-ok { color: #17895e; }
.ds-nt__field em.is-bad { color: #c0392b; }
.ds-nt__err { color: #c0392b; font-weight: 700; }
.ds-nt__sum { gap: 10px; padding: 20px; position: sticky; top: 84px; }
.ds-nt__sumh { font-size: 17px; }
.ds-nt__row { display: flex; justify-content: space-between; gap: 10px; font-size: 14px; padding: 4px 0; border-bottom: 1px solid #eef1f4; }
.ds-nt__row > span { color: #6b7b88; }
.ds-nt__row b { text-align: right; }
.ds-nt__space { display: flex; flex-direction: column; gap: 6px; padding: 6px 0; }
.ds-nt__space small { color: #6b7b88; font-size: 12px; }
.ds-nt__go, .ds-nt__only { height: 44px; border: 0; border-radius: 12px; font-weight: 800; font-size: 15px; cursor: pointer; }
.ds-nt__go { background: #e5b94a; color: #0e2433; }
.ds-nt__only { background: #fff; box-shadow: inset 0 0 0 1px #dfe5ea; color: #33424e; }
.ds-nt__go:disabled, .ds-nt__only:disabled { opacity: .6; }
.ds-nt__cancel { text-align: center; color: #6b7b88; font-weight: 700; text-decoration: none; font-size: 14px; }
@media (max-width: 1100px) { .ds-nt__grid { grid-template-columns: 1fr; } .ds-nt__sum { position: static; } .ds-nt__when, .ds-nt__two { grid-template-columns: 1fr; } }
.dark .ds-nt__opt, .dark .ds-nt__truck, .dark .ds-nt__chip { background: rgb(255 255 255 / .06); color: inherit; box-shadow: inset 0 0 0 1px rgb(255 255 255 / .1); }
.dark .ds-nt__opt.is-on, .dark .ds-nt__truck.is-on { box-shadow: inset 0 0 0 2px #5aa7e6; }
.dark .ds-nt__chip.is-on { background: #fff; color: #0e2433; }
.dark .ds-nt__row { border-color: rgb(255 255 255 / .08); }

/* ── New boxes since the trips were made (board 45b) ── */
.ds-nb { display: flex; flex-direction: column; gap: 14px; }
.ds-nb__empty { align-items: flex-start; }
.ds-nb__empty small { color: #6b7b88; }
.ds-nb__apply { flex-direction: row; align-items: center; gap: 14px; box-shadow: inset 0 0 0 2px #e5b94a, 0 12px 32px -18px rgb(14 36 51 / .25); }
.ds-nb__apply > span { flex: 1; display: flex; flex-direction: column; gap: 3px; }
.ds-nb__apply b { font-size: 17px; }
.ds-nb__apply small { color: #6b7b88; }
.ds-nb__apply .ds-nt__go { padding: 0 22px; }
.ds-nb__list { padding: 0; gap: 0; overflow: hidden; }
.ds-nb__row { display: grid; grid-template-columns: 1.3fr 90px 1.8fr 1.6fr; gap: 14px; align-items: center; padding: 14px 18px; border-top: 1px solid #f1f4f6; }
.ds-nb__head { border-top: 0; font-size: 12px; font-weight: 800; color: #6b7b88; padding: 12px 18px; }
.ds-nb__city { display: flex; flex-direction: column; }
.ds-nb__city small { color: #6b7b88; }
.ds-nb__n { font-size: 18px; }
.ds-nb__trip { display: flex; flex-direction: column; gap: 6px; }
.ds-nb__tline { display: flex; gap: 8px; align-items: center; }
.ds-nb__pill { font-size: 11px; font-weight: 800; padding: 3px 9px; border-radius: 999px; background: #eef1f4; color: #33424e; }
.ds-nb__pill.is-open { background: #e6f6ef; color: #17895e; }
.ds-nb__pill.is-full { background: #fff1c2; color: #8a5a00; }
.ds-nb__space { display: flex; align-items: center; gap: 8px; }
.ds-nb__space .ds-tl__bar { flex: 1; }
.ds-nb__space .ds-tl__bar i { background: #8fd3b4; }
.ds-nb__space small { font-weight: 700; color: #33424e; white-space: nowrap; }
.ds-nb__acts { display: flex; gap: 8px; justify-content: flex-end; flex-wrap: wrap; }
.ds-nb__btn { height: 36px; padding: 0 14px; font-size: 13px; }
.ds-nb__btn.is-anyway { color: #8a5a00; box-shadow: inset 0 0 0 1px #e8c873; }
.ds-nt__go.ds-nb__btn.is-anyway { background: #f2c46b; color: #0e2433; box-shadow: none; }
.ds-nb__modal { position: fixed; inset: 0; z-index: 50; background: rgb(14 36 51 / .35); display: flex; align-items: center; justify-content: center; padding: 20px; }
.ds-nb__pick { width: min(640px, 100%); max-height: calc(100vh - 40px); gap: 12px; }
.ds-nb__ph { display: flex; flex-direction: column; gap: 3px; }
.ds-nb__ph b { font-size: 19px; }
.ds-nb__ph small { color: #6b7b88; }
.ds-nb__meter { display: flex; flex-direction: column; gap: 6px; }
.ds-nb__meter .ds-tl__bar { height: 10px; }
.ds-nb__meter i.is-used { background: #b8c3cc; }
.ds-nb__meter i.is-new { background: #17895e; }
.ds-nb__meter i.is-over { background: #e2a23b; }
.ds-nb__meter small { font-weight: 800; color: #17895e; }
.ds-nb__meter small.is-over { color: #8a5a00; }
.ds-nb__items { display: flex; flex-direction: column; max-height: 340px; overflow: auto; border-radius: 12px; box-shadow: inset 0 0 0 1px #e3e8ec; }
.ds-nb__item { display: flex; align-items: center; gap: 12px; padding: 11px 14px; border: 0; border-bottom: 1px solid #f1f4f6; background: #fff; text-align: left; cursor: pointer; font: inherit; color: inherit; }
.ds-nb__item.is-on { background: #fffbea; }
.ds-nb__item > span { flex: 1; display: flex; flex-direction: column; }
.ds-nb__item small { color: #6b7b88; }
.ds-nb__check { width: 20px; height: 20px; border-radius: 6px; flex: none; display: flex; align-items: center; justify-content: center; font-style: normal; font-size: 12px; font-weight: 900; color: #fff; background: #fff; box-shadow: inset 0 0 0 1px #c3ccd4; }
.ds-nb__item.is-on .ds-nb__check { background: #c99a00; box-shadow: none; }
.ds-nb__tag { font-style: normal; font-size: 11px; font-weight: 800; padding: 3px 9px; border-radius: 999px; background: #eef1f4; color: #33424e; white-space: nowrap; }
.ds-nb__tag.is-combo { background: #f3e9ff; color: #6a2fb0; }
.ds-nb__warn { display: flex; flex-direction: column; gap: 8px; padding: 10px 12px; border-radius: 12px; background: #fff1c2; color: #7a5600; font-size: 13px; font-weight: 700; }
.ds-nb__foot { display: flex; justify-content: space-between; align-items: center; gap: 8px; }
.ds-nb__foot > span { display: flex; gap: 8px; align-items: center; }
.dark .ds-nb__item { background: transparent; }
.dark .ds-nb__item.is-on { background: rgb(201 154 0 / .12); }
@media (max-width: 900px) { .ds-nb__row { grid-template-columns: 1fr 60px; } .ds-nb__trip, .ds-nb__acts { grid-column: 1 / -1; } }

/* ── Scan app · Receive truck: the box goes on a hub trip (board 45d) ── */
.ds-ws__trip { display: flex; flex-direction: column; gap: 6px; padding: 14px; border-radius: 16px; background: #d9f2e6; color: #0e2433; }
.ds-ws__trip.is-new { background: #fff1c2; }
.ds-ws__trip.is-anyway { background: #ffe2b8; }
.ds-ws__trip b.ds-ws__to { font-size: 20px; }
.ds-ws__trip small { font-size: 13px; }
.ds-ws__trip button { height: 40px; border: 0; border-radius: 12px; background: #fff; font: inherit; font-weight: 800; color: #8a5a00; cursor: pointer; }

/* ── Plan trips: Create this trip (board 46) ── */
.ds-pt__one { display: flex; justify-content: flex-end; align-items: center; gap: 12px; border-top: 1px solid #eef1f4; padding-top: 12px; }
.ds-pt__one .ds-nt__go { height: 38px; padding: 0 18px; font-size: 13px; }
.ds-pt__one.is-made { justify-content: space-between; }
.ds-pt__madeone { font-size: 13px; font-weight: 800; padding: 7px 12px; border-radius: 999px; background: #e6f6ef; color: #17895e; }
.ds-pt__trip.is-made { box-shadow: inset 0 0 0 2px #8fd3b4, 0 12px 32px -18px rgb(14 36 51 / .25); }
.dark .ds-pt__one { border-color: rgb(255 255 255 / .08); }

/* ── AI settings · Who can use AI (board 48) ── */
.ds-aa__tabs { display: flex; gap: 6px; margin-bottom: 14px; }
.ds-aa__tabs button { height: 36px; padding: 0 14px; border: 0; border-radius: 10px; background: transparent; font: inherit; font-weight: 800; color: #33424e; cursor: pointer; }
.ds-aa__tabs button.is-on { background: #0e2433; color: #fff; }
.ds-aa { display: grid; grid-template-columns: minmax(0, 1fr) 420px; gap: 18px; align-items: start; }
.ds-aa__main, .ds-aa__side { display: flex; flex-direction: column; gap: 14px; }
.ds-aa__card { display: flex; flex-direction: column; gap: 12px; }
.ds-aa__h { display: flex; flex-direction: column; gap: 2px; }
.ds-aa__h b { font-size: 16px; }
.ds-aa__h small, .ds-aa__add > small, .ds-aa__f small { color: #6b7b88; }
.ds-aa__modes { display: flex; gap: 8px; flex-wrap: wrap; }
.ds-aa__modes button { display: flex; flex-direction: column; align-items: flex-start; gap: 2px; padding: 10px 14px; border: 0; border-radius: 12px; background: #fff; box-shadow: inset 0 0 0 1px #d3dae0; font: inherit; text-align: left; cursor: pointer; color: inherit; }
.ds-aa__modes button small { opacity: .75; }
.ds-aa__modes button.is-on { background: #fff7dc; box-shadow: inset 0 0 0 2px #e5b94a; }
.ds-aa__chips { display: flex; flex-wrap: wrap; gap: 8px; align-items: center; }
.ds-aa__chip { height: 32px; padding: 0 6px 0 12px; border-radius: 999px; background: #fff7dc; box-shadow: inset 0 0 0 1px #ecd58a; display: inline-flex; align-items: center; gap: 6px; font-weight: 700; font-size: 13px; }
.ds-aa__chip small { color: #6b7b88; font-weight: 600; }
.ds-aa__chip button { width: 22px; height: 22px; border: 0; border-radius: 50%; background: #fff; cursor: pointer; font-weight: 900; color: #8a5a00; }
.ds-aa__chips.is-small .ds-aa__chip { height: 28px; font-size: 12px; }
.ds-aa__warn { color: #8a5a00; font-weight: 700; }
.ds-aa__add { display: flex; flex-direction: column; gap: 8px; padding: 10px 12px; border-radius: 12px; background: #f6f8fa; }
.ds-aa__sel { height: 34px; border-radius: 10px; border: 0; box-shadow: inset 0 0 0 1px #d3dae0; padding: 0 10px; font: inherit; font-size: 13px; font-weight: 700; background: #fff; max-width: 100%; }
.ds-aa__sel.is-all { background: #e6f6ef; box-shadow: inset 0 0 0 1px #8fd3b4; }
.ds-aa__sel.is-own { background: #fff1c2; box-shadow: inset 0 0 0 1px #e8c873; }
.ds-aa__sel.is-mini { height: 28px; font-size: 12px; }
.ds-aa__groups { display: flex; flex-wrap: wrap; gap: 6px; }
.ds-aa__groups button { height: 30px; padding: 0 12px; border: 0; border-radius: 10px; background: #fff; box-shadow: inset 0 0 0 1px #b9cfe6; color: #1d5f99; font: inherit; font-size: 12px; font-weight: 800; cursor: pointer; }
.ds-aa__list { padding: 0 !important; overflow: hidden; gap: 0; }
.ds-aa__row { display: grid; grid-template-columns: 1.5fr 1.1fr 1.8fr; gap: 12px; align-items: center; padding: 9px 18px; border-top: 1px solid #f3f5f7; }
.ds-aa__head { border-top: 0; font-size: 12px; font-weight: 800; color: #6b7b88; padding: 12px 18px; }
.ds-aa__f { display: flex; flex-direction: column; }
.ds-aa__where { color: #33424e; }
.ds-aa__who { display: flex; flex-direction: column; gap: 6px; align-items: flex-start; }
.ds-aa__fixed { font-size: 12px; font-weight: 700; color: #6b7b88; }
.ds-aa__verdict { padding: 10px 12px; border-radius: 12px; font-size: 13px; font-weight: 700; background: #fff1c2; color: #7a5600; }
.ds-aa__verdict.is-ok { background: #e6f6ef; color: #17895e; }
.ds-aa__prev { display: flex; flex-direction: column; gap: 6px; padding: 10px 12px; border-radius: 12px; background: #f3f5f7; color: #6b7b88; font-size: 13px; }
.ds-aa__prev.is-ai { background: #fff7dc; color: #0e2433; }
.ds-aa__prev em { font-style: normal; color: #6b7b88; padding: 6px 10px; border-radius: 10px; background: #fff; }
.ds-aa__spot { display: flex; justify-content: space-between; font-size: 13px; padding: 4px 0; border-bottom: 1px solid #f3f5f7; }
.ds-aa__spot b { color: #8a1f1f; }
.ds-aa__spot b.is-ok { color: #17895e; }
.dark .ds-aa__modes button, .dark .ds-aa__sel, .dark .ds-aa__groups button { background: transparent; }
@media (max-width: 1100px) { .ds-aa { grid-template-columns: 1fr; } }
.ds-pt__noai { color: #6b7b88; font-size: 14px; }

/* ── Warehouse sections: province or city, optional spots (boards 50, 50b) ── */
.ds-ws__row { grid-template-columns: 7.5rem 1.1fr 0.9fr 1.2fr 2.4fr 2rem; }
.ds-ws__row.has-spots { grid-template-columns: 7.5rem 1fr 0.9fr 1.1fr 2.2fr 1.6fr 2rem; min-width: 72rem; }
.ds-ws__row.is-view { grid-template-columns: 4rem 1.3fr 2fr 6rem 1.6fr; }
.ds-ws__row { align-items: start; }
.ds-ws__by { display: flex; justify-content: flex-end; margin-bottom: 0.5rem; }
.ds-ws__by > span { display: flex; flex-direction: column; gap: 4px; align-items: flex-end; }
.ds-ws__by small { font-weight: 800; color: #6b7b88; }
.ds-ws__seg { display: flex; padding: 4px; border-radius: 12px; background: #fff; box-shadow: inset 0 0 0 1px #d3dae0; }
.ds-ws__seg button { height: 34px; padding: 0 14px; border: 0; border-radius: 9px; font: inherit; font-size: 13px; font-weight: 800; cursor: pointer; background: transparent; color: #33424e; }
.ds-ws__seg button.is-on { background: #0e2433; color: #fff; }
.ds-ws__citynote { padding: 10px 14px; border-radius: 12px; background: #eef6ff; color: #1d5f99; font-size: 13px; font-weight: 700; margin-bottom: 0.75rem; }
.ds-ws__places { position: relative; display: block; }
.ds-ws__field { min-height: 40px; border-radius: 10px; box-shadow: inset 0 0 0 1px #d3dae0; background: #fff; display: flex; flex-wrap: wrap; align-items: center; gap: 6px; padding: 6px 8px; }
.ds-ws__field.is-open { box-shadow: inset 0 0 0 2px #1d6fb8; }
.ds-ws__chip { height: 28px; padding: 0 4px 0 10px; border-radius: 8px; background: #eef6ff; color: #1d5f99; font-size: 13px; font-weight: 800; display: inline-flex; align-items: center; gap: 4px; }
.ds-ws__chip.is-city { background: #eefaf3; color: #17895e; }
.ds-ws__chip button, .ds-ws__spot button { width: 22px; height: 22px; border: 0; border-radius: 6px; background: transparent; color: inherit; font: inherit; font-weight: 900; cursor: pointer; }
.ds-ws__add { flex: 1; min-width: 120px; height: 28px; border: 0; background: transparent; text-align: left; font: inherit; font-size: 13px; color: #6b7b88; cursor: pointer; }
.ds-ws__pop { position: absolute; top: calc(100% + 6px); left: 0; right: 0; z-index: 30; background: #fff; border-radius: 12px; box-shadow: 0 24px 48px -16px rgb(14 36 51 / .4), inset 0 0 0 1px #e3e8ec; display: flex; flex-direction: column; overflow: hidden; min-width: 18rem; }
.ds-ws__pop input { height: 40px; border: 0; border-bottom: 1px solid #eef1f4; padding: 0 12px; font: inherit; background: #fff; }
.ds-ws__opts { max-height: 300px; overflow: auto; display: flex; flex-direction: column; }
.ds-ws__opts button { display: flex; flex-direction: column; align-items: flex-start; gap: 1px; padding: 9px 12px; border: 0; border-bottom: 1px solid #f5f7f9; background: #fff; font: inherit; text-align: left; cursor: pointer; color: inherit; }
.ds-ws__opts button:hover { background: #f6f8fa; }
.ds-ws__opts small { color: #8a5a00; font-weight: 700; }
.ds-ws__none { padding: 12px; color: #6b7b88; }
.ds-ws__done { height: 38px; border: 0; border-top: 1px solid #eef1f4; background: #f6f8fa; font: inherit; font-weight: 800; cursor: pointer; }
.ds-ws__new { color: #1d5f99; }
.ds-ws__spots { display: flex; flex-direction: column; gap: 6px; }
.ds-ws__spotsw { display: flex; align-items: center; gap: 8px; }
.ds-ws__spotsw small { font-weight: 800; color: #33424e; }
.ds-ws__spotlist { display: flex; flex-wrap: wrap; gap: 4px; align-items: center; }
.ds-ws__spot { height: 26px; padding: 0 2px 0 8px; border-radius: 7px; background: #f3f5f7; box-shadow: inset 0 0 0 1px #d3dae0; font-size: 12px; font-weight: 800; display: inline-flex; align-items: center; }
.ds-ws__addspot { height: 26px; padding: 0 10px; border: 0; border-radius: 7px; background: #fff; box-shadow: inset 0 0 0 1px #b9cfe6; color: #1d5f99; font: inherit; font-size: 12px; font-weight: 800; cursor: pointer; }
.ds-ws__toggle.is-new { margin-top: 0.6rem; padding: 10px; border-radius: 12px; background: #f4f9ff; box-shadow: inset 0 0 0 1px #b9cfe6; }
.ds-ws__newpill { font-style: normal; font-size: 11px; font-weight: 800; padding: 2px 8px; border-radius: 999px; background: #e8f1fb; color: #1d5f99; margin-left: 4px; }
.ds-ws__spotnote { color: #1d5f99; }
.dark .ds-ws__field, .dark .ds-ws__pop, .dark .ds-ws__pop input, .dark .ds-ws__opts button, .dark .ds-ws__seg { background: rgb(255 255 255 / .04); }
/* Scan app · unload: optional spot (board 50) */
.ds-sx__spoth { display: block; font-size: 13px; color: #9fb0bc; font-weight: 800; margin-top: 10px; }
.ds-sx__spots { display: grid; grid-template-columns: repeat(3, 1fr); gap: 8px; margin-top: 6px; }
.ds-sx__spots button { height: 54px; border: 0; border-radius: 14px; background: rgb(255 255 255 / .08); color: #fff; font: inherit; font-weight: 900; font-size: 18px; cursor: pointer; }
.ds-sx__skip { width: 100%; height: 46px; margin-top: 8px; border: 0; border-radius: 14px; background: rgb(255 255 255 / .06); color: #c8d3dc; font: inherit; font-weight: 800; cursor: pointer; }

/* Scan app · Pick boxes (board 49) */
.ds-pk__mine { display: flex; flex-direction: column; gap: 0.4rem; width: 100%; padding: 0.9rem; border-radius: 1.2rem; text-align: left; color: inherit; background: rgb(246 190 0 / .14); box-shadow: inset 0 0 0 1px rgb(246 190 0 / .5); }
.ds-pk__mine small { color: #9fb0bc; font-size: 0.8rem; }
.ds-pk__row { display: flex; justify-content: space-between; align-items: center; }
.ds-pk__row b { font-size: 1.15rem; }
.ds-pk__row em { font-style: normal; font-size: 0.75rem; font-weight: 800; color: var(--sa-gold); }
.ds-pk__bar { height: 6px; border-radius: 99px; background: rgb(255 255 255 / .1); overflow: hidden; }
.ds-pk__bar i { display: block; height: 100%; background: var(--sa-ok); }
.ds-pk__open { display: flex; align-items: center; gap: 0.6rem; padding: 0.75rem 0.9rem; border-radius: 1.2rem; background: rgb(255 255 255 / .05); }
.ds-pk__open > span { flex: 1; display: flex; flex-direction: column; gap: 2px; min-width: 0; }
.ds-pk__open small { color: #9fb0bc; font-size: 0.8rem; }
.ds-pk__open button { height: 2.5rem; padding: 0 0.9rem; border-radius: 0.75rem; background: var(--sa-gold); color: #0e2433; font-weight: 900; flex: none; }
.ds-pk__foot { display: block; color: #7f93a1; font-size: 0.78rem; line-height: 1.45; }
.ds-pk__list { display: flex; flex-direction: column; gap: 0.5rem; }
.ds-pk__group { display: flex; flex-direction: column; gap: 0.4rem; padding: 0.65rem 0.75rem; border-radius: 0.9rem; background: rgb(255 255 255 / .05); }
.ds-pk__gh { display: flex; justify-content: space-between; align-items: center; gap: 0.5rem; }
.ds-pk__gh b { font-size: 0.9rem; }
.ds-pk__gh b i { display: inline-block; width: 10px; height: 10px; border-radius: 3px; margin-right: 6px; }
.ds-pk__gh small { font-weight: 800; color: #9fb0bc; }
.ds-pk__gh small.is-done { color: var(--sa-ok); }
.ds-pk__boxes { display: flex; flex-wrap: wrap; gap: 5px; }
.ds-pk__box { height: 28px; padding: 0 9px; border-radius: 8px; font-size: 0.78rem; font-weight: 800; display: inline-flex; align-items: center; gap: 5px; background: rgb(255 255 255 / .08); color: #fff; }
.ds-pk__box small { font-weight: 700; opacity: .75; font-size: 0.68rem; }
.ds-pk__box.is-combo { box-shadow: inset 0 0 0 1px rgb(90 168 255 / .7); }
.ds-pk__box.is-picked { background: rgb(52 195 143 / .16); color: #7fe0b8; }
.ds-pk__box.is-mine { background: rgb(52 195 143 / .3); color: #fff; }
.ds-pk__box.is-missing { background: rgb(240 169 59 / .2); color: #f3c98a; }
.ds-pk__hit { display: flex; justify-content: space-between; align-items: center; }
.ds-pk__hit small { font-weight: 800; color: #c8d3dc; }
.ds-pk__sheet strong { font-size: 1.2rem; }
.ds-pk__sheet.is-ok strong { color: #7fe0b8; }
.ds-pk__sheet.is-warn strong { color: #f3c98a; }
.ds-pk__sheet.is-bad strong { color: #ff9d93; }
.ds-pk__undo { height: 2.6rem; border-radius: 0.8rem; background: #fff; color: #8a1f1f; font-weight: 800; }
.ds-pk__ready { display: flex; flex-direction: column; gap: 0.45rem; padding: 0.9rem; border-radius: 1.1rem; background: rgb(52 195 143 / .14); box-shadow: inset 0 0 0 1px rgb(52 195 143 / .45); }
.ds-pk__ready b { color: #7fe0b8; font-size: 1.05rem; }
.ds-pk__ready span { color: #c8d3dc; font-size: 0.88rem; }

/* Picking (office, board 49) */
.ds-pg { display: flex; flex-direction: column; gap: 1rem; }
.ds-pg__card { background: #fff; border-radius: 1rem; box-shadow: 0 1px 0 #e3e8ec, 0 12px 32px -20px rgb(14 36 51 / .25); overflow: hidden; }
.dark .ds-pg__card { background: rgb(255 255 255 / .04); box-shadow: inset 0 0 0 1px rgb(255 255 255 / .08); }
.ds-pg__head, .ds-pg__row { display: grid; grid-template-columns: 150px 1.1fr 1.6fr 1.3fr 140px; gap: 12px; padding: 11px 16px; align-items: center; }
.ds-pg__head { font-size: 12px; font-weight: 800; color: #6b7b88; border-bottom: 1px solid #eef1f4; }
.ds-pg__row { border-bottom: 1px solid #f3f5f7; }
.dark .ds-pg__head, .dark .ds-pg__row { border-color: rgb(255 255 255 / .06); }
.ds-pg__trip { display: flex; flex-direction: column; }
.ds-pg__trip b { font-size: 15px; }
.ds-pg__trip small, .ds-pg__secs { color: #6b7b88; font-size: 12px; }
.ds-pg__pickers { display: flex; flex-wrap: wrap; gap: 6px; align-items: center; position: relative; }
.ds-pg__chip { height: 28px; padding: 0 5px 0 10px; border-radius: 999px; background: #fff7dc; box-shadow: inset 0 0 0 1px #ecd58a; display: inline-flex; align-items: center; gap: 5px; font-size: 12px; font-weight: 800; color: #0e2433; }
.ds-pg__chip button { width: 20px; height: 20px; border-radius: 50%; background: #fff; font-weight: 900; color: #8a5a00; }
.ds-pg__add { height: 28px; padding: 0 10px; border-radius: 10px; font-size: 12px; font-weight: 800; box-shadow: inset 0 0 0 1px #b9cfe6; color: #1d5f99; background: #fff; }
.ds-pg__none { color: #8a5a00; font-weight: 700; font-size: 12px; }
.ds-pg__sug { width: 100%; display: flex; gap: 6px; align-items: center; padding: 6px 8px; border-radius: 10px; background: #fff7dc; color: #0e2433; }
.ds-pg__sug small { flex: 1; font-weight: 700; }
.ds-pg__sug small span { color: #6b7b88; font-weight: 600; }
.ds-pg__sug button { height: 26px; padding: 0 12px; border-radius: 10px; background: #e5b94a; font-size: 12px; font-weight: 800; color: #0e2433; }
.ds-pg__pop { position: absolute; z-index: 30; top: 32px; left: 0; width: 240px; max-height: 260px; overflow: auto; background: #fff; border-radius: 12px; box-shadow: 0 18px 40px -16px rgb(14 36 51 / .45), inset 0 0 0 1px #e3e8ec; padding: 6px; display: flex; flex-direction: column; }
.dark .ds-pg__pop { background: #1b2a36; }
.ds-pg__pop button { text-align: left; padding: 7px 10px; border-radius: 8px; font-size: 13px; display: flex; justify-content: space-between; gap: 8px; }
.ds-pg__pop button:hover { background: #f3f5f7; }
.dark .ds-pg__pop button:hover { background: rgb(255 255 255 / .06); }
.ds-pg__pop small { color: #6b7b88; }
.ds-pg__prog { display: flex; flex-direction: column; gap: 5px; }
.ds-pg__prog > span:first-child { height: 8px; border-radius: 99px; background: #eef1f4; overflow: hidden; }
.ds-pg__prog > span:first-child i { display: block; height: 100%; background: #17895e; }
.ds-pg__prog > small { font-weight: 700; color: #33424e; font-size: 12px; }
.dark .ds-pg__prog > small { color: #c8d3dc; }
.ds-pg__miss { color: #8a5a00; font-weight: 700; font-size: 12px; display: flex; flex-wrap: wrap; gap: 4px; align-items: center; }
.ds-pg__miss button { font-size: 11px; font-weight: 800; color: #1d5f99; text-decoration: underline; }
.ds-pg__st { justify-self: start; height: 26px; padding: 0 10px; border-radius: 999px; font-size: 12px; font-weight: 800; display: inline-flex; align-items: center; }
.ds-pg__st.is-ready { background: #e6f6ef; color: #17895e; }
.ds-pg__st.is-picking { background: #e8f1fb; color: #1d5f99; }
.ds-pg__st.is-wait { background: #fff1c2; color: #8a5a00; }
.ds-pg__log { padding: 14px 16px; display: flex; flex-direction: column; gap: 4px; }
.ds-pg__log > span { display: flex; gap: 10px; font-size: 13px; padding: 3px 0; border-bottom: 1px solid #f3f5f7; }
.dark .ds-pg__log > span { border-color: rgb(255 255 255 / .06); }
.ds-pg__log small { color: #6b7b88; width: 64px; flex: none; }
.ds-pg__empty { padding: 28px 16px; color: #6b7b88; text-align: center; }
@media (max-width: 900px) { .ds-pg__head { display: none; } .ds-pg__row { grid-template-columns: 1fr; } }

/* Pick boxes: a shorter camera, the pick list under it */

/* Scan app and Driver app camera (board 51): wide frame for the stickers, camera off, dark, hard to read, photos */
.ds-sa__cam .ds-sa__frame { width: min(86vw, 21rem); height: min(30vw, 7.5rem); }
.ds-cx__off { position: absolute; inset: 0; z-index: 4; display: flex; flex-direction: column; align-items: center; justify-content: center; gap: 0.5rem; background: #05090c; color: #fff; text-align: center; padding: 1.5rem; }
.ds-cx__off span { display: grid; place-items: center; width: 4rem; height: 4rem; border-radius: 50%; background: rgb(255 255 255 / .1); font-size: 1.6rem; }
.ds-cx__off b { font-size: 1rem; }
.ds-cx__off small { max-width: 17rem; color: #9fb0bc; font-size: 0.8rem; line-height: 1.4; }
.ds-cx__dark { position: absolute; left: 1rem; right: 1rem; top: 52%; z-index: 3; display: flex; align-items: center; gap: 0.5rem; padding: 0.5rem 0.65rem; border-radius: 0.8rem; background: rgb(10 18 25 / .88); box-shadow: inset 0 0 0 1px rgb(246 190 0 / .5); }
.ds-cx__dark span { flex: 1; font-size: 0.82rem; font-weight: 800; color: #ffe08a; }
.ds-cx__dark button { height: 2rem; padding: 0 0.8rem; border-radius: 0.6rem; background: var(--sa-gold); color: #0a1219; font-weight: 900; }
.ds-cx__hard { position: absolute; left: 1rem; right: 1rem; top: 60%; z-index: 3; height: 3.4rem; border-radius: 1rem; background: var(--sa-gold); color: #0a1219; font-size: 1rem; font-weight: 900; }
.ds-cx__type { position: absolute; left: 0; right: 0; bottom: 0; z-index: 5; display: flex; flex-direction: column; gap: 0.5rem; padding: 0.9rem 1rem calc(env(safe-area-inset-bottom) + 1rem); border-radius: 1.5rem 1.5rem 0 0; background: #0f1d27; box-shadow: 0 -16px 40px rgb(0 0 0 / .45); }
.ds-cx__type > small { color: #9fb0bc; font-size: 0.8rem; }
.ds-cx__field { display: flex; align-items: center; gap: 0.5rem; height: 3.2rem; padding-left: 0.9rem; border-radius: 0.9rem; box-shadow: inset 0 0 0 2px var(--sa-gold); }
.ds-cx__field b { font-size: 1.4rem; font-weight: 900; letter-spacing: .08em; }
.ds-cx__field i { width: 2px; height: 1.6rem; background: var(--sa-gold); margin-right: auto; animation: ds-blink 1s steps(2) infinite; }
.ds-cx__field button { height: 100%; padding: 0 1.2rem; border-radius: 0.9rem; background: var(--sa-gold); color: #0a1219; font-weight: 900; font-size: 1rem; }
@keyframes ds-blink { 50% { opacity: 0; } }
.ds-cx__keys { display: grid; grid-template-columns: repeat(3, 1fr); gap: 0.4rem; }
.ds-cx__keys button { height: 3rem; border-radius: 0.8rem; background: rgb(255 255 255 / .1); color: #fff; font-size: 1.3rem; font-weight: 800; }
.ds-cx__keys button:active { background: rgb(255 255 255 / .2); }
.ds-cx__back { height: 2.4rem; color: #9fb0bc; font-weight: 800; }
.ds-cx__chips { position: absolute; left: 1rem; right: 1rem; top: 50%; z-index: 2; display: flex; flex-wrap: wrap; gap: 0.35rem; pointer-events: none; }
.ds-cx__chips span { height: 1.7rem; padding: 0 0.7rem; border-radius: 999px; font-size: 0.78rem; font-weight: 800; display: inline-flex; align-items: center; pointer-events: auto; }
.ds-cx__chips .is-up { background: rgb(90 168 255 / .22); color: #a8d0ff; }
.ds-cx__chips .is-ok { background: rgb(52 195 143 / .2); color: #7fe0b8; }
.ds-cx__chips .is-bad { background: rgb(255 107 94 / .25); color: #ffb3ab; }
.ds-cx__chips .is-torch { background: rgb(246 190 0 / .2); color: #ffe08a; }
.ds-snap { display: flex; flex-wrap: wrap; align-items: center; gap: 0.5rem; }
.ds-snap .ds-sa__shot { position: relative; width: 3.6rem; height: 3.6rem; flex: none; border-radius: 0.75rem; overflow: hidden; }
.ds-snap .ds-sa__shot img { width: 100%; height: 100%; object-fit: cover; }
.ds-snap .ds-sa__shot b { position: absolute; left: 0; right: 0; bottom: 0; text-align: center; font-size: 0.65rem; font-weight: 900; padding: 1px 0; background: rgb(0 0 0 / .6); color: #a8d0ff; }
.ds-snap .ds-sa__shot b.is-done { color: #7fe0b8; }
.ds-snap .ds-sa__shot b.is-bad { color: #ffb3ab; }
.ds-snap__here { flex: 1; min-width: 9rem; height: 3.6rem; border-radius: 0.9rem; background: var(--sa-gold); color: #0a1219; font-size: 0.95rem; font-weight: 900; }
.ds-snap__app { width: 5.5rem; height: 3.6rem; flex: none; border-radius: 0.9rem; background: rgb(255 255 255 / .1); color: #fff; font-size: 0.78rem; font-weight: 800; line-height: 1.2; display: flex; flex-direction: column; align-items: center; justify-content: center; }
.ds-snap__app small { color: #9fb0bc; font-weight: 700; }
.ds-snap__note { width: 100%; margin: 0; color: #9fb0bc; font-size: 0.8rem; }
.ds-sa__primary.is-light { background: rgb(255 255 255 / .92); color: #0a1219; }
.ds-sx__skel { position: absolute; top: calc(env(safe-area-inset-top) + 5.2rem); left: 1rem; right: 1rem; z-index: 3; display: flex; flex-direction: column; gap: 0.45rem; padding: 0.8rem 0.9rem; border-radius: 0.9rem; background: rgb(10 18 25 / .82); backdrop-filter: blur(8px); }
.ds-sx__skel i { display: block; height: 0.7rem; border-radius: 0.35rem; background: rgb(255 255 255 / .1); animation: ds-skel 1.2s ease-in-out infinite; }
.ds-sx__skel i:nth-child(1) { width: 60%; } .ds-sx__skel i:nth-child(2) { width: 85%; } .ds-sx__skel i:nth-child(3) { width: 40%; }
.ds-sx__skel small { color: #7f93a1; font-size: 0.75rem; }
@keyframes ds-skel { 50% { opacity: .45; } }

/* Which camera (board 52) */
.ds-cx__cam { position: absolute; left: 1rem; top: 26%; z-index: 2; height: 1.75rem; padding: 0 0.7rem; border-radius: 999px; display: inline-flex; align-items: center; font-size: 0.78rem; font-weight: 800; background: rgb(255 255 255 / .12); color: #e6edf2; backdrop-filter: blur(6px); }
.ds-cx__cam.is-front { background: rgb(255 107 94 / .25); color: #ffb3ab; }
.ds-cx__dark.is-front { box-shadow: inset 0 0 0 1px rgb(255 107 94 / .6); }
.ds-cx__dark.is-front span { color: #ffb3ab; }
.ds-cx__cams > b { font-size: 1.05rem; }
.ds-cx__cams > button:not(.ds-cx__back) { display: flex; align-items: center; gap: 0.6rem; padding: 0.75rem; border-radius: 0.9rem; text-align: left; color: #fff; background: rgb(255 255 255 / .05); }
.ds-cx__cams > button.is-on { background: rgb(52 195 143 / .14); box-shadow: inset 0 0 0 1px rgb(52 195 143 / .5); }
.ds-cx__cams > button.is-front { opacity: .75; }
.ds-cx__cams > button > span:first-child { font-size: 1.1rem; }
.ds-cx__cams > button > span:nth-child(2) { flex: 1; display: flex; flex-direction: column; }
.ds-cx__cams > button small { color: #9fb0bc; font-size: 0.78rem; }
.ds-cx__cams > button em { font-style: normal; font-weight: 900; color: #34c38f; }

/* Scan app start screen (board 54) */
.ds-sh__resume { display: flex; align-items: center; gap: 0.8rem; width: 100%; padding: 0.9rem 1rem; border-radius: 1.4rem; text-align: left; background: var(--sa-gold); color: #0a1219; box-shadow: 0 16px 30px -18px rgb(246 190 0 / .8); transition: transform .12s; }
.ds-sh__resume:active, .ds-sh__tile:active { transform: scale(.96); }
.ds-sh__ring { position: relative; width: 3.3rem; height: 3.3rem; flex: none; border-radius: 50%; background: conic-gradient(#0a1219 calc(var(--p) * 1%), rgb(10 18 25 / .15) 0); display: grid; place-items: center; }
.ds-sh__ring::before { content: ''; position: absolute; inset: 6px; border-radius: 50%; background: var(--sa-gold); }
.ds-sh__ring b { position: relative; font-size: 0.8rem; font-weight: 900; }
.ds-sh__resumetext { flex: 1; min-width: 0; display: flex; flex-direction: column; gap: 1px; }
.ds-sh__resumetext small { font-size: 0.74rem; font-weight: 800; opacity: .7; }
.ds-sh__resumetext strong { font-size: 1.02rem; font-weight: 900; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
.ds-sh__go { flex: none; height: 2rem; padding: 0 0.8rem; border-radius: 999px; background: #0a1219; color: var(--sa-gold); font-size: 0.8rem; font-weight: 900; display: inline-flex; align-items: center; }
.ds-sh__stats { display: grid; grid-template-columns: repeat(3, 1fr); gap: 0.5rem; }
.ds-sh__stats > span { display: flex; flex-direction: column; gap: 2px; padding: 0.6rem 0.75rem; border-radius: 1rem; background: var(--sa-glass); box-shadow: inset 0 0 0 1px var(--sa-line); }
.ds-sh__stats b { font-size: 1.25rem; font-weight: 800; }
.ds-sh__stats small { color: var(--sa-muted); font-size: 0.7rem; font-weight: 700; }
.ds-sh__stats .is-bad b { color: #ff9d93; }
.ds-sh__grid { display: grid; grid-template-columns: 1fr 1fr; gap: 0.65rem; }
.ds-sh__tile { position: relative; min-height: 8rem; display: flex; flex-direction: column; align-items: flex-start; gap: 0.35rem; padding: 0.9rem; border-radius: 1.25rem; text-align: left; color: inherit; background: linear-gradient(160deg, rgb(255 255 255 / .09), rgb(255 255 255 / .03)); box-shadow: inset 0 0 0 1px rgb(255 255 255 / .07); transition: transform .12s, opacity .2s; }
.ds-sh__tile.is-done { background: rgb(255 255 255 / .03); }
.ds-sh__tile.is-done strong, .ds-sh__tile.is-done .ds-sh__chip { opacity: .7; }
.ds-sh__chip { width: 2.6rem; height: 2.6rem; border-radius: 0.85rem; display: grid; place-items: center; color: var(--c); background: color-mix(in srgb, var(--c) 16%, transparent); }
.ds-sh__chip svg { width: 1.35rem; height: 1.35rem; }
.ds-sh__tile strong { margin-top: 0.25rem; font-size: 1rem; font-weight: 800; line-height: 1.2; }
.ds-sh__tile small { color: var(--sa-muted); font-size: 0.75rem; line-height: 1.3; }
.ds-sh__badge { position: absolute; top: 0.75rem; right: 0.75rem; min-width: 2.1rem; height: 1.5rem; padding: 0 0.55rem; border-radius: 999px; display: inline-flex; align-items: center; justify-content: center; font-size: 0.7rem; font-weight: 900; color: var(--sa-muted); background: rgb(255 255 255 / .06); }
.ds-sh__badge.is-on { background: var(--c); color: #0a1219; }
.ds-sh__badge.is-wait { animation: ds-skel 1.2s ease-in-out infinite; }
.ds-sh__opening { position: fixed; inset: 0; z-index: 60; flex-direction: column; gap: 0.7rem; padding: calc(env(safe-area-inset-top) + 5.5rem) 1rem 1rem; background: #0b1620; }
.ds-sh__opening i { display: block; height: 5.2rem; border-radius: 1.25rem; background: rgb(255 255 255 / .05); animation: ds-skel 1.2s ease-in-out infinite; }
.ds-sh__opening small { color: var(--sa-muted); text-align: center; }

/* Pick boxes (board 55): full-screen camera, next box on it, short messages, the list in a pull-up sheet */
.ds-sa__scan.is-pick .ds-sa__controls { bottom: calc(env(safe-area-inset-bottom) + 7.4rem); transition: bottom .25s; }
.ds-sa__scan.is-pick:has(.ds-pk__sheet2.is-open) .ds-sa__controls { bottom: calc(62dvh + 0.5rem); }
.ds-sa__scan.is-pick:has(.ds-pk__sheet2.is-open) .ds-sa__frame { top: 22%; }
.ds-pk__next { position: absolute; left: 1rem; top: calc(env(safe-area-inset-top) + 5.2rem); z-index: 3; max-width: calc(100% - 2rem); height: 1.9rem; padding: 0 0.8rem; border-radius: 999px; display: inline-flex; align-items: center; font-size: 0.8rem; font-weight: 800; color: #9ef0e6; background: rgb(46 196 182 / .22); backdrop-filter: blur(6px); white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
/* board 56: dark glass messages; only the title, the sign and the edge have the colour */
.ds-pk__msg { position: absolute; left: 1rem; right: 1rem; top: 46%; z-index: 6; display: flex; flex-direction: column; gap: 0.4rem; pointer-events: none; }
.ds-pk__msg > * { pointer-events: auto; }
.ds-sa .ds-pk__toast { --c: #5be3a8; display: flex; align-items: center; gap: 0.6rem; padding: 0.75rem 0.75rem 0.75rem 0.85rem; border-radius: 1.1rem; color: #fff; background: rgb(10 18 25 / .8); -webkit-backdrop-filter: blur(14px) saturate(140%); backdrop-filter: blur(14px) saturate(140%); box-shadow: inset 3px 0 0 var(--c), inset 0 0 0 1px rgb(255 255 255 / .08), 0 16px 30px -18px rgb(0 0 0 / .55); }
.ds-sa .ds-pk__toast.is-warn { --c: #ffd24d; color: #fff; }
.ds-sa .ds-pk__toast.is-bad { --c: #ff8a80; color: #fff; }
.ds-sa .ds-pk__toast.is-ok { color: #fff; }
.ds-pk__sign { width: 2.2rem; height: 2.2rem; flex: none; border-radius: 50%; display: grid; place-items: center; background: var(--c); color: #0a1219; font-weight: 900; font-size: 1.05rem; }
.ds-pk__words { flex: 1; min-width: 0; display: flex; flex-direction: column; gap: 2px; }
.ds-pk__words b { font-size: 1.06rem; font-weight: 900; color: var(--c); }
.ds-pk__words small { font-size: 0.8rem; font-weight: 600; color: rgb(255 255 255 / .92); }
.ds-pk__undo2 { flex: none; height: 2.2rem; padding: 0 0.75rem; border-radius: 0.65rem; background: rgb(255 255 255 / .92); color: #0a1219; font-weight: 800; font-size: 0.8rem; }
.ds-pk__ok { flex: none; height: 2.2rem; padding: 0 0.9rem; border-radius: 0.65rem; background: var(--c); color: #0a1219; font-weight: 900; font-size: 0.85rem; }
.ds-pk__after { align-self: center; display: flex; align-items: center; gap: 0.5rem; }
.ds-pk__after small { color: #fff; font-size: 0.7rem; font-weight: 800; text-shadow: 0 1px 2px rgb(0 0 0 / .6); }
.ds-pk__after button { height: 1.6rem; padding: 0 0.6rem; border-radius: 999px; background: rgb(10 18 25 / .75); color: #fff; font-size: 0.7rem; font-weight: 800; }
.ds-pk__timer { width: 3.5rem; height: 4px; border-radius: 9px; background: rgb(255 255 255 / .25); overflow: hidden; }
.ds-pk__timer i { display: block; height: 100%; background: #5be3a8; transition: width .25s linear; }
.ds-pk__last { position: fixed; left: 1rem; top: calc(env(safe-area-inset-top) + 7.6rem); display: inline-flex; align-items: center; gap: 0.5rem; height: 2rem; padding: 0 0.3rem 0 0.8rem; border-radius: 999px; background: rgb(10 18 25 / .8); box-shadow: inset 0 0 0 1px rgb(91 227 168 / .5); color: #5be3a8; font-size: 0.78rem; }
.ds-pk__last button { height: 1.5rem; padding: 0 0.6rem; border-radius: 999px; background: rgb(255 255 255 / .9); color: #0a1219; font-weight: 800; font-size: 0.72rem; }
.ds-pk__sheet2 { position: fixed; left: 0; right: 0; bottom: 0; z-index: 5; display: flex; flex-direction: column; max-height: 62dvh; padding-bottom: env(safe-area-inset-bottom); border-radius: 1.5rem 1.5rem 0 0; background: #0f1d27; box-shadow: 0 -16px 40px rgb(0 0 0 / .45); }
.ds-pk__sheet2.is-open { height: 62dvh; }
.ds-pk__peek { display: flex; flex-direction: column; gap: 0.5rem; width: 100%; padding: 0.5rem 1rem 0.8rem; text-align: left; color: #fff; }
.ds-pk__peek .ds-sa__grab { align-self: center; }
.ds-pk__peekrow { display: flex; align-items: center; gap: 0.6rem; }
.ds-pk__peekrow > span { flex: 1; min-width: 0; display: flex; flex-direction: column; gap: 1px; }
.ds-pk__peekrow b { font-size: 0.95rem; font-weight: 800; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
.ds-pk__peekrow small { color: #9fb0bc; font-size: 0.8rem; }
.ds-pk__peekrow em { flex: none; font-style: normal; height: 2rem; padding: 0 0.8rem; border-radius: 999px; background: rgb(255 255 255 / .1); display: inline-flex; align-items: center; font-weight: 800; font-size: 0.82rem; }
.ds-pk__peek .ds-pk__bar i { background: #2ec4b6; }
.ds-pk__goload { margin: 0 1rem 0.8rem; }
.ds-pk__sheet2 .ds-pk__list { flex: 1; overflow-y: auto; padding: 0.2rem 1rem 1rem; }
@media (min-width: 700px) { .ds-pk__sheet2 { left: 50%; right: auto; width: 34rem; transform: translateX(-50%); } }
.ds-sa__scan.is-pick:has(.ds-pk__sheet2.is-open) .ds-sa__type, .ds-sa__scan.is-pick:has(.ds-pk__sheet2.is-open) .ds-cx__cam { display: none; }
.ds-sa__scan.is-pick:has(.ds-pk__sheet2.is-open) .ds-sa__frame { top: 17%; transform: translate(-50%, -50%) scale(.85); }
.ds-sa__scan.is-pick:has(.ds-pk__sheet2.is-open) .ds-pk__msg { top: 5.4rem; }
.ds-sa__scan.is-pick:has(.ds-pk__sheet2.is-open) .ds-pk__next { display: none; }

/* Same number on two boxes (board 57): pick the receiver */
.ds-which { gap: 0.6rem; }
.ds-which__head { display: flex; align-items: center; gap: 0.6rem; }
.ds-which__head > span:first-child { width: 2.3rem; height: 2.3rem; flex: none; border-radius: 50%; display: grid; place-items: center; background: #ffd24d; color: #0a1219; font-weight: 900; }
.ds-which__head > span:last-child { display: flex; flex-direction: column; gap: 2px; }
.ds-which__head strong { color: #ffd24d; font-size: 1.05rem; }
.ds-which__head small { color: #c8d3dc; font-size: 0.82rem; }
.ds-which__opt { display: flex; align-items: center; gap: 0.75rem; width: 100%; padding: 0.85rem 0.95rem; border-radius: 1rem; text-align: left; color: #fff; background: rgb(255 255 255 / .06); box-shadow: inset 0 0 0 1px rgb(255 255 255 / .1); }
.ds-which__opt:active { transform: scale(.98); }
.ds-which__opt > span { flex: 1; min-width: 0; display: flex; flex-direction: column; gap: 2px; }
.ds-which__opt strong { font-size: 1.3rem; font-weight: 800; letter-spacing: -0.01em; }
.ds-which__opt small { color: #c8d3dc; font-size: 0.82rem; }
.ds-which__opt em { font-style: normal; color: #8fa2b0; font-size: 0.75rem; }
.ds-which__opt > b { color: #9fb0bc; font-size: 1.4rem; }
.ds-ws__same { margin: 0.4rem 0 0.2rem; padding: 0.45rem 0.7rem; border-radius: 0.6rem; background: #fff6db; color: #7a5300; font-weight: 700; font-size: 0.85rem; }
.dark .ds-ws__same { background: rgb(255 210 77 / .14); color: #ffd24d; }
.ds-ws__result + .ds-ws__result { margin-top: 0.45rem; }
/* Search Invoices: delivered rows greyed, shared numbers flagged (board 57) */
.fi-ta-row.ds-row-delivered > td { opacity: .5; }
.fi-ta-row.ds-row-delivered:hover > td { opacity: .8; }
.ds-same-no .fi-ta-text-description, .ds-same-no p:last-child { color: #b45309 !important; font-weight: 700; }

/* Which one? on a desk scanner (board 58) */
.ds-which-desk { display: flex; flex-direction: column; gap: 0.7rem; padding: 1rem; margin-bottom: 0.75rem; border-radius: 1rem; background: #fff8e1; box-shadow: inset 0 0 0 1px #f3d37a; }
.dark .ds-which-desk { background: rgb(255 210 77 / .08); box-shadow: inset 0 0 0 1px rgb(255 210 77 / .3); }
.ds-which-desk__head { display: flex; align-items: center; gap: 0.6rem; }
.ds-which-desk__head > span:first-child { width: 2rem; height: 2rem; flex: none; border-radius: 50%; display: grid; place-items: center; background: #ffd24d; color: #0a1219; font-weight: 900; }
.ds-which-desk__head > span:last-child { display: flex; flex-direction: column; }
.ds-which-desk__head strong { font-size: 1rem; }
.ds-which-desk__head small, .ds-which-desk__hint { color: #6b7b88; font-size: 0.8rem; }
.ds-which-desk__grid { display: grid; grid-template-columns: repeat(auto-fit, minmax(14rem, 1fr)); gap: 0.6rem; }
.ds-which-desk__opt { position: relative; display: flex; flex-direction: column; gap: 2px; padding: 0.8rem 0.9rem 0.8rem 2.6rem; border-radius: 0.8rem; text-align: left; background: #fff; box-shadow: 0 1px 0 #e3e8ec, 0 8px 20px -16px rgb(14 36 51 / .4); }
.dark .ds-which-desk__opt { background: rgb(255 255 255 / .05); }
.ds-which-desk__opt:hover { box-shadow: inset 0 0 0 2px #f6be00; }
.ds-which-desk__opt kbd { position: absolute; left: 0.8rem; top: 0.85rem; width: 1.3rem; height: 1.3rem; border-radius: 0.35rem; display: grid; place-items: center; font-size: 0.75rem; font-weight: 800; background: #0e2433; color: #fff; }
.ds-which-desk__opt strong { font-size: 1.1rem; }
.ds-which-desk__opt small { color: #33424e; font-size: 0.82rem; }
.ds-which-desk__opt em { font-style: normal; color: #6b7b88; font-size: 0.75rem; }
.ds-sa .ds-which { z-index: 60; }
.ds-which__of { display: inline-block; margin-left: 0.35rem; padding: 0 0.45rem; border-radius: 999px; background: #ffd24d; color: #0a1219; font-weight: 800; font-size: 0.72rem; }

/* Users and Crew (board 59/60) */
.ds-us__person { display: flex; align-items: center; gap: 0.7rem; min-width: 14rem; }
.ds-us__av { width: 2.4rem; height: 2.4rem; flex: none; border-radius: 50%; display: grid; place-items: center; font-weight: 800; font-size: 0.8rem; color: #fff; object-fit: cover; }
.ds-us__who { display: flex; flex-direction: column; gap: 1px; min-width: 0; }
.ds-us__who > span { display: flex; align-items: center; gap: 0.4rem; }
.ds-us__who b { font-size: 0.92rem; color: #0e2433; }
.dark .ds-us__who b { color: #fff; }
.ds-us__who small { color: #6b7b88; font-size: 0.78rem; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; max-width: 18rem; }
.ds-us__admin { font-style: normal; font-size: 0.68rem; font-weight: 800; padding: 1px 7px; border-radius: 999px; background: #0e2433; color: #f6be00; }
.ds-us__works { display: flex; flex-direction: column; align-items: flex-start; gap: 3px; }
.ds-us__chip { font-size: 0.72rem; font-weight: 800; padding: 2px 9px; border-radius: 999px; white-space: nowrap; }
.ds-us__works small { color: #51616d; font-size: 0.78rem; }
.ds-us__status { display: inline-flex; align-items: center; gap: 0.4rem; font-size: 0.82rem; font-weight: 700; color: #17895e; }
.ds-us__status i { width: 0.5rem; height: 0.5rem; border-radius: 50%; background: currentColor; }
.ds-us__status.is-off { color: #9aa7b1; }
.fi-ta-row.ds-us__off > td { opacity: .6; }
.ds-us__noapp { display: block; padding: 0.5rem 0.75rem; border-radius: 0.6rem; background: #fff6db; color: #7a5300; font-weight: 700; font-size: 0.82rem; }
.ds-us__panels .fi-fo-toggle-buttons-btn, .ds-us__chips .fi-fo-toggle-buttons-btn { border-radius: 999px; }
.ds-us__av.is-sm { width: 1.8rem; height: 1.8rem; font-size: 0.68rem; }
.ds-cr { display: flex; flex-direction: column; gap: 1rem; }
.ds-cr__top { display: flex; align-items: center; gap: 0.75rem; flex-wrap: wrap; }
.ds-cr__sum { color: #6b7b88; margin-right: auto; }
.ds-cr__tabs { display: flex; gap: 4px; padding: 4px; border-radius: 0.8rem; background: #e9eef2; }
.dark .ds-cr__tabs { background: rgb(255 255 255 / .06); }
.ds-cr__tabs button { height: 2.1rem; padding: 0 0.9rem; border-radius: 0.6rem; font-weight: 800; font-size: 0.85rem; color: #51616d; }
.ds-cr__tabs button.is-on { background: #fff; color: #0e2433; box-shadow: 0 1px 3px rgb(14 36 51 / .15); }
.ds-cr__grid { display: grid; grid-template-columns: repeat(auto-fill, minmax(19rem, 1fr)); gap: 0.9rem; align-items: start; }
.ds-cr__truck { display: flex; flex-direction: column; gap: 0.6rem; padding: 1rem; border-radius: 1.1rem; background: #fff; box-shadow: 0 0 0 1px #e6ebef, 0 14px 34px -28px rgb(14 36 51 / .4); }
.dark .ds-cr__truck, .dark .ds-cr__list { background: rgb(255 255 255 / .04); box-shadow: 0 0 0 1px rgb(255 255 255 / .08); }
.ds-cr__truck header { display: flex; align-items: center; gap: 0.6rem; }
.ds-cr__truck header > span:nth-child(2) { flex: 1; display: flex; flex-direction: column; }
.ds-cr__truck header b { font-size: 1.05rem; }
.ds-cr__truck header small, .ds-cr__muted { color: #6b7b88; font-size: 0.8rem; }
.ds-cr__ico { width: 2.6rem; height: 2.6rem; border-radius: 0.75rem; background: #0e2433; display: grid; place-items: center; font-size: 1.2rem; }
.ds-cr__state { font-style: normal; font-size: 0.7rem; font-weight: 800; padding: 2px 9px; border-radius: 999px; background: #fff1c2; color: #7a5600; }
.ds-cr__state.is-ok { background: #e6f6ef; color: #17895e; }
.ds-cr__m { display: flex; align-items: center; gap: 0.6rem; padding: 0.5rem 0.6rem; border-radius: 0.75rem; background: #f6f8fa; }
.dark .ds-cr__m { background: rgb(255 255 255 / .05); }
.ds-cr__who { flex: 1; display: flex; flex-direction: column; text-align: left; min-width: 0; }
.ds-cr__who b { font-size: 0.88rem; }
.ds-cr__who small { color: #6b7b88; font-size: 0.76rem; }
.ds-cr__x { width: 1.75rem; height: 1.75rem; border-radius: 50%; background: #fff; color: #8a99a5; box-shadow: inset 0 0 0 1px #e1e7ec; }
.ds-cr__none { padding: 0.75rem; border-radius: 0.75rem; border: 1.5px dashed #d4dde3; color: #6b7b88; font-size: 0.82rem; text-align: center; }
.ds-cr__add { height: 2.4rem; border-radius: 0.65rem; background: #eef2f5; font-weight: 800; color: #0e2433; }
.ds-cr__add.is-on { background: #f6be00; color: #0a1219; }
.ds-cr__free { display: flex; flex-direction: column; gap: 0.35rem; padding: 0.6rem; border-radius: 0.75rem; background: #fff8e1; box-shadow: inset 0 0 0 1px #f3d37a; }
.ds-cr__free > small { font-weight: 800; color: #7a5600; }
.ds-cr__free button { display: flex; align-items: center; gap: 0.5rem; padding: 0.35rem 0.5rem; border-radius: 0.6rem; background: #fff; text-align: left; }
.ds-cr__free button b { flex: 1; font-size: 0.85rem; color: #0e2433; }
.ds-cr__free button i, .ds-cr__pos { font-style: normal; font-size: 0.7rem; font-weight: 800; padding: 2px 8px; border-radius: 999px; background: #eef2f5; color: #33424e; }
.ds-cr__pos.is-app { background: #fff1c2; color: #7a5600; }
.ds-cr__list { display: flex; flex-direction: column; border-radius: 1.1rem; background: #fff; box-shadow: 0 0 0 1px #e6ebef; overflow: hidden; }
.ds-cr__row { display: grid; grid-template-columns: 2.6rem 1.6fr 1fr 1fr 1fr 0.9fr 0.9fr; gap: 0.75rem; align-items: center; padding: 0.6rem 1rem; border-top: 1px solid #f0f3f6; text-align: left; font-size: 0.85rem; }
.ds-cr__row.is-head { font-size: 0.75rem; font-weight: 800; color: #6b7b88; background: #fafbfc; border-top: 0; }
.dark .ds-cr__row.is-head { background: transparent; }
.ds-cr__row:not(.is-head):hover { background: #fffbea; }
.ds-cr__row.is-off { opacity: .6; }
.ds-cr__row small { color: #6b7b88; }
.ds-cr__hint { color: #6b7b88; }
.ds-cr__where { display: block; padding: 0.6rem 0.75rem; border-radius: 0.75rem; background: #f1f6fb; color: #1d5fa8; font-weight: 700; font-size: 0.82rem; }
.ds-us__photo { width: 5.5rem !important; max-width: 5.5rem; } .ds-us__photo .filepond--root { width: 5.5rem !important; height: 5.5rem !important; } .ds-us__photo .filepond--drop-label { font-size: 0.65rem; }

/* Sea shipment trucks (board 62) */
.ds-sp__goes { display: inline-block; margin-top: 3px; font-style: normal; font-size: 0.72rem; font-weight: 800; padding: 1px 8px; border-radius: 999px; background: #e7f0fb; color: #1d5fa8; }
.ds-sp__goes.is-own { background: #fff1c2; color: #7a5600; }
.ds-sp__trucks { display: grid; grid-template-columns: repeat(auto-fill, minmax(18rem, 1fr)); gap: 0.75rem; }
.ds-sp__truck { display: flex; flex-direction: column; gap: 0.45rem; padding: 0.8rem; border-radius: 0.8rem; background: #f6f8fa; }
.dark .ds-sp__truck { background: rgb(255 255 255 / .05); }
.ds-sp__truckhead { display: flex; flex-direction: column; }
.ds-sp__truckhead b { font-size: 1rem; }
.ds-sp__truckhead small, .ds-sp__truckline span { color: #6b7b88; font-size: 0.8rem; }
.ds-sp__truckline { display: flex; justify-content: space-between; gap: 0.5rem; font-size: 0.82rem; }
.ds-sp__truckcost { display: flex; align-items: center; gap: 0.5rem; font-size: 0.8rem; color: #51616d; }
.ds-sp__truckcost input { width: 7rem; height: 2rem; border-radius: 0.5rem; border: 1px solid #d4dde3; padding: 0 0.5rem; background: #fff; }
.dark .ds-sp__truckcost input { background: transparent; }
.ds-roro { cursor: default; }
.ds-roro__btn { width: 100%; margin: 0.25rem 0 0.75rem; }
.ds-sp__goes { align-self: flex-start; }

/* Forwarders and ports (board 64) */
.ds-fw { display: flex; flex-direction: column; gap: 1rem; }
.ds-fw__top { display: flex; justify-content: space-between; align-items: center; gap: 1rem; }
.ds-fw__grid { display: grid; grid-template-columns: repeat(auto-fill, minmax(22rem, 1fr)); gap: 0.9rem; align-items: start; }
.ds-fw__card { display: flex; flex-direction: column; gap: 0.5rem; padding: 1rem; border-radius: 1rem; background: #fff; box-shadow: 0 0 0 1px #e6ebef, 0 14px 30px -26px rgb(14 36 51 / .45); }
.dark .ds-fw__card, .dark .ds-fw__port { background: rgb(255 255 255 / .04); box-shadow: 0 0 0 1px rgb(255 255 255 / .08); }
.ds-fw__card.is-off, .ds-fw__port.is-off { opacity: .6; }
.ds-fw__card header { display: flex; align-items: center; gap: 0.65rem; }
.ds-fw__card header > span:nth-child(2) { flex: 1; display: flex; flex-direction: column; }
.ds-fw__card header b { font-size: 1rem; }
.ds-fw__card small { color: #6b7b88; font-size: 0.78rem; }
.ds-fw__ini { width: 2.5rem; height: 2.5rem; border-radius: 0.7rem; display: grid; place-items: center; background: #e7f0fb; color: #1d5fa8; font-weight: 900; }
.ds-fw__state { font-style: normal; font-size: 0.7rem; font-weight: 800; padding: 2px 9px; border-radius: 999px; background: #eef2f5; color: #5b6b78; }
.ds-fw__state.is-on { background: #e6f6ef; color: #17895e; }
.ds-fw__branch { display: grid; grid-template-columns: 1fr auto; gap: 2px 0.6rem; padding: 0.55rem 0.7rem; border-radius: 0.7rem; background: #f6f8fa; }
.dark .ds-fw__branch { background: rgb(255 255 255 / .05); }
.ds-fw__branch b { font-size: 0.86rem; }
.ds-fw__branch small:nth-of-type(odd) { text-align: right; }
.ds-fw__card footer { display: flex; justify-content: space-between; align-items: center; }
.ds-fw__ports { display: grid; grid-template-columns: repeat(auto-fill, minmax(16rem, 1fr)); gap: 0.6rem; }
.ds-fw__port { display: flex; flex-direction: column; gap: 2px; padding: 0.75rem 0.9rem; border-radius: 0.8rem; background: #fff; box-shadow: 0 0 0 1px #e6ebef; text-align: left; }
.ds-fw__port small { color: #6b7b88; font-size: 0.78rem; }

/* Sea shipment page laid out as board 62 */
.ds-sv__head { display: flex; justify-content: space-between; align-items: flex-end; gap: 1rem; flex-wrap: wrap; }
.ds-sv__head > span:first-child { display: flex; flex-direction: column; gap: 2px; }
.ds-sv__head small { color: #6b7b88; font-weight: 700; font-size: 0.8rem; }
.ds-sv__head b { color: #33424e; font-weight: 600; font-size: 0.92rem; }
.dark .ds-sv__head b { color: #c8d3dc; }
.ds-sv__modes { display: flex; gap: 4px; padding: 4px; border-radius: 0.8rem; background: #e9eef2; }
.dark .ds-sv__modes { background: rgb(255 255 255 / .06); }
.ds-sv__modes button { height: 2.1rem; padding: 0 1rem; border-radius: 0.6rem; font-weight: 800; font-size: 0.88rem; color: #51616d; }
.ds-sv__modes button.is-on { background: #fff; color: #0e2433; box-shadow: 0 1px 3px rgb(14 36 51 / .15); }
.ds-sv__modes button:disabled:not(.is-on) { opacity: .5; cursor: not-allowed; }
.ds-sv__facts { display: grid; grid-template-columns: repeat(4, minmax(0, 1fr)); gap: 0.6rem; }
.ds-sv__facts > span { display: flex; flex-direction: column; gap: 3px; padding: 0.55rem 0.7rem; border-radius: 0.6rem; background: #f6f8fa; }
.dark .ds-sv__facts > span, .dark .ds-sv__trip { background: rgb(255 255 255 / .05); }
.ds-sv__facts small, .ds-sv__lbl { color: #51616d; font-size: 0.75rem; font-weight: 700; }
.ds-sv__grid { display: grid; grid-template-columns: 1fr 1.15fr; gap: 1rem; align-items: start; }
@media (max-width: 1100px) { .ds-sv__grid, .ds-sv__facts { grid-template-columns: 1fr 1fr; } }
.ds-sp__box h3 small { font-weight: 600; color: #6b7b88; font-size: 0.78rem; margin-left: 0.4rem; }
.ds-sp__box h3 .ds-fu__link { float: right; font-size: 0.82rem; }
.ds-sv__trip { display: grid; grid-template-columns: 1fr auto; gap: 2px 0.75rem; padding: 0.65rem 0.8rem; border-radius: 0.75rem; background: #f6f8fa; }
.ds-sv__trip > small:first-of-type { color: #6b7b88; font-size: 0.78rem; }
.ds-sv__goes { text-align: right; font-weight: 800; color: #1d5fa8; font-size: 0.78rem; }
.ds-sv__goes.is-own { color: #7a5600; }
.ds-sv__tripacts { grid-column: 1 / -1; display: flex; gap: 0.8rem; }
.ds-sv__add2 { float: right; height: 2rem; padding: 0 0.8rem; border-radius: 0.55rem; background: #eef2f5; font-weight: 800; font-size: 0.82rem; color: #0e2433; }
.ds-sv__second { display: flex; flex-direction: column; gap: 0.4rem; padding: 0.7rem; border-radius: 0.75rem; background: #fff8e1; box-shadow: inset 0 0 0 1px #f3d37a; }
.ds-sv__second small { font-weight: 800; color: #7a5600; }
.ds-sv__secrow { display: flex; align-items: center; gap: 0.5rem; }
.ds-sv__secrow b { flex: 1; font-size: 0.85rem; color: #0e2433; }
.ds-sv__secrow select { height: 2rem; border-radius: 0.5rem; border: 1px solid #d4dde3; padding: 0 0.5rem; background: #fff; }
.ds-sv__tstate { margin-left: auto; font-style: normal; font-size: 0.7rem; font-weight: 800; padding: 2px 9px; border-radius: 999px; background: #fff1c2; color: #7a5600; align-self: flex-start; }
.ds-sv__tstate.is-ok { background: #e6f6ef; color: #17895e; }
.ds-sp__truckhead { flex-direction: row !important; flex-wrap: wrap; align-items: baseline; gap: 0 0.5rem; }
.ds-sp__truckhead small { flex-basis: 100%; order: 3; }
.ds-sv__tbar { height: 0.45rem; border-radius: 9px; background: #e3e8ec; overflow: hidden; }
.ds-sv__tbar i { display: block; height: 100%; background: #17895e; }
.ds-sv__split { display: grid; grid-template-columns: 1fr 1fr; gap: 0.5rem; }
.ds-sv__split > span { display: flex; justify-content: space-between; padding: 0.55rem 0.75rem; border-radius: 0.6rem; background: #f6f8fa; font-size: 0.88rem; }
.dark .ds-sv__split > span { background: rgb(255 255 255 / .05); }
.ds-sv__chips { display: flex; flex-wrap: wrap; gap: 0.4rem; }
.ds-sv__chips button, .ds-sv__chipadd { height: 2.1rem; padding: 0 0.85rem; border-radius: 999px; font-weight: 800; font-size: 0.85rem; background: #f6f8fa; box-shadow: inset 0 0 0 1px #e1e7ec; color: #0e2433; display: inline-flex; align-items: center; }
.ds-sv__chips button.is-on { background: #fff8e1; box-shadow: inset 0 0 0 2px #f6be00; }
.ds-sv__chipadd { color: #51616d; background: transparent; box-shadow: inset 0 0 0 1px #d4dde3; }
.ds-sv__row { display: flex; justify-content: space-between; align-items: center; }
.ds-sv__sees { padding: 0.6rem 0.75rem; border-radius: 0.6rem; background: #f1f6fb; color: #1d5fa8; font-weight: 700; font-size: 0.82rem; margin: 0; }

/* Partner hub · Incoming shipments (board 63) */
.ds-hi { display: flex; flex-direction: column; gap: 0.9rem; }
.ds-hi__top { display: flex; justify-content: space-between; align-items: center; gap: 1rem; flex-wrap: wrap; }
.ds-hi__top small { color: #6b7b88; margin-left: 2px; }
.ds-hi__card { display: flex; flex-direction: column; gap: 0.75rem; padding: 1rem 1.1rem; border-radius: 1rem; background: #fff; box-shadow: 0 0 0 1px #e6ebef, 0 14px 30px -26px rgb(14 36 51 / .45); }
.dark .ds-hi__card { background: rgb(255 255 255 / .04); box-shadow: 0 0 0 1px rgb(255 255 255 / .08); }
.ds-hi__card header { display: flex; align-items: center; gap: 0.75rem; }
.ds-hi__card header > span:last-child { display: flex; flex-direction: column; gap: 2px; }
.ds-hi__card header small { color: #6b7b88; font-size: 0.8rem; }
.ds-hi__ico { width: 2.75rem; height: 2.75rem; border-radius: 0.75rem; background: #0e2433; display: grid; place-items: center; font-size: 1.25rem; }
.ds-hi__t { display: flex; align-items: center; gap: 0.5rem; }
.ds-hi__t b { font-size: 1.05rem; }
.ds-hi__tag { font-style: normal; font-size: 0.7rem; font-weight: 800; padding: 2px 9px; border-radius: 999px; background: #e7f0fb; color: #1d5fa8; }
.ds-hi__tag.is-roro { background: #fff1c2; color: #7a5600; }
.ds-hi__tag.is-lcl { background: #f1eafb; color: #7a4fb0; }
.ds-hi__facts { display: grid; grid-template-columns: repeat(4, minmax(0, 1fr)); gap: 0.6rem; padding: 0.6rem 0.75rem; border-radius: 0.75rem; background: #f6f8fa; }
.dark .ds-hi__facts { background: rgb(255 255 255 / .05); }
.ds-hi__facts > span { display: flex; flex-direction: column; gap: 2px; min-width: 0; }
.ds-hi__facts small { color: #6b7b88; font-size: 0.72rem; font-weight: 700; }
.ds-hi__facts b { font-size: 0.86rem; overflow-wrap: anywhere; }
.ds-hi__steps { display: flex; align-items: center; gap: 0.4rem; flex-wrap: wrap; }
.ds-hi__steps > span { display: flex; align-items: center; gap: 0.4rem; font-size: 0.8rem; font-weight: 600; color: #8a99a5; }
.ds-hi__steps > span i { width: 1.4rem; height: 1.4rem; border-radius: 50%; display: grid; place-items: center; font-style: normal; font-size: 0.7rem; font-weight: 900; color: #fff; background: #b8c3cc; }
.ds-hi__steps > span.is-done { color: #0e2433; }
.ds-hi__steps > span.is-done i { background: #17895e; }
.ds-hi__steps > span.is-now { color: #0e2433; font-weight: 800; }
.ds-hi__steps > span.is-now i { background: #0e2433; }
.dark .ds-hi__steps > span.is-done, .dark .ds-hi__steps > span.is-now { color: #fff; }
.ds-hi__steps em { flex: 1; min-width: 0.9rem; height: 2px; background: #e1e7ec; }
.ds-hi__steps em.is-done { background: #17895e; }
.ds-hi__todo { display: flex; align-items: center; gap: 0.6rem; flex-wrap: wrap; padding: 0.65rem 0.8rem; border-radius: 0.75rem; background: #fff8e1; box-shadow: inset 0 0 0 1px #f3d37a; }
.ds-hi__todo > span { flex: 1; min-width: 14rem; font-size: 0.85rem; color: #5a4300; }
.ds-hi__btn { height: 2.25rem; padding: 0 0.9rem; border-radius: 0.6rem; background: #eef2f5; color: #0e2433; font-weight: 800; font-size: 0.85rem; display: inline-flex; align-items: center; }
.ds-hi__btn.is-primary { background: #f6be00; color: #0a1219; }
@media (max-width: 900px) { .ds-hi__facts { grid-template-columns: 1fr 1fr; } }
.ds-hc { display: flex; flex-wrap: wrap; gap: 0.35rem; margin: 0 0 0.4rem; }
.ds-hc span { padding: 0.25rem 0.6rem; border-radius: 999px; background: rgb(255 255 255 / .1); color: #dbe5ec; font-size: 0.78rem; font-weight: 700; }
.ds-hc span b { color: #fff; margin-left: 2px; }
.ds-hc span.is-done { background: rgb(91 227 168 / .18); color: #5be3a8; }
.ds-ld__spot.is-sea { background: #ffd24d; color: #0a1219; }
.ds-ld__spot.is-sea span { color: #3a2e00; }
.ds-sea { display: flex; flex-direction: column; gap: 0.45rem; padding: 1rem; border-radius: 1.2rem; background: rgb(255 255 255 / .06); box-shadow: inset 0 0 0 1px rgb(255 255 255 / .1); margin-bottom: 0.75rem; }
.ds-sea > small { color: #9fb0bc; font-weight: 700; }
.ds-sea > b { font-size: 1.25rem; color: #fff; }
.ds-sea__hubs { display: flex; flex-wrap: wrap; gap: 0.35rem; }
.ds-sea__hubs i { font-style: normal; font-size: 0.75rem; font-weight: 800; padding: 2px 9px; border-radius: 999px; background: rgb(140 196 255 / .16); color: #8cc4ff; }
.ds-sea__btn { display: flex; align-items: center; justify-content: center; text-decoration: none; }
.ds-sv__hint { display: flex; justify-content: space-between; align-items: center; gap: 0.75rem; padding: 0.6rem 0.8rem; border-radius: 0.7rem; background: #fff6db; color: #7a5300; font-weight: 700; font-size: 0.85rem; margin: 0; }
.dark .ds-sv__hint { background: rgb(255 210 77 / .12); color: #ffd24d; }

/* Part 39 · Transfers to warehouses: manual with space bar + Ask the AI */
.ds-tx { display: flex; flex-direction: column; gap: 0.9rem; }
.ds-tx__tools { display: flex; align-items: center; gap: 0.5rem; flex-wrap: wrap; }
.ds-tx__tools > small { color: #6b7b88; }
.ds-tx__ask { height: 2.6rem; padding: 0 1rem; border-radius: 0.7rem; font-weight: 800; display: inline-flex; align-items: center; gap: 0.5rem; background: #7a4fb0; color: #fff; }
.ds-tx__ask.is-back { background: #eef2f5; color: #0e2433; }
.ds-tx__ask:disabled { opacity: .5; cursor: not-allowed; }
.ds-tx__note, .ds-tx__ai { display: flex; gap: 0.6rem; align-items: center; padding: 0.65rem 0.9rem; border-radius: 0.75rem; background: #eef2f5; color: #33424e; font-size: 0.88rem; }
.ds-tx__note > span, .ds-tx__ai > span { flex: 1; }
.ds-tx__ai { background: #f1eafb; color: #4c2f7a; }
.ds-tx__ai small { color: #7a4fb0; }
.dark .ds-tx__note { background: rgb(255 255 255 / .06); color: inherit; }
.dark .ds-tx__ai { background: rgb(122 79 176 / .2); color: #e2d4f6; }
.ds-tx__grid { display: grid; grid-template-columns: repeat(auto-fill, minmax(22rem, 1fr)); gap: 0.9rem; align-items: start; }
.ds-tx__card { display: flex; flex-direction: column; gap: 0.55rem; padding: 0.9rem 1rem; }
.ds-tx__head { display: flex; justify-content: space-between; align-items: center; gap: 0.5rem; font-size: 1rem; }
.ds-tx__row { display: flex; justify-content: space-between; gap: 0.5rem; font-size: 0.85rem; padding: 0.35rem 0; border-top: 1px solid #f0f3f6; }
.ds-tx__row small { color: #6b7b88; }
.dark .ds-tx__row { border-color: rgb(255 255 255 / .08); }
.ds-tx__lbl { color: #6b7b88; font-weight: 700; }
.ds-tx__space { display: flex; justify-content: space-between; font-size: 0.82rem; }
.ds-tx__ok { color: #17895e; }
.ds-tx__bad { color: #c8372d; }
.ds-tx__why { color: #4c2f7a; }
.dark .ds-tx__why { color: #cdb6ef; }
.ds-tx__pill { font-size: 0.75rem; font-weight: 800; padding: 0.2rem 0.6rem; border-radius: 999px; background: #e7f0fb; color: #1d5fa8; white-space: nowrap; }
.ds-tx__pill.is-over { background: #fdecea; color: #c8372d; }
.ds-tx__pill.is-made { background: #e6f6ef; color: #17895e; }
.ds-tx__go { height: 2.6rem; border-radius: 0.7rem; font-weight: 800; background: #0e2433; color: #fff; }
.ds-tx__go.is-warn { background: #fff1c7; color: #7a5600; }
.ds-tx__go.is-off { background: #eef2f5; color: #8a99a5; cursor: not-allowed; }
.ds-tx__go.is-made { background: #e6f6ef; color: #17895e; }
.ds-tx__go:disabled:not(.is-made):not(.is-off) { opacity: .5; }
.ds-tx__only { border-radius: 1rem; border: 2px dashed #d5dde3; padding: 1.1rem; display: flex; flex-direction: column; gap: 0.35rem; justify-content: center; color: #6b7b88; font-size: 0.88rem; }
.ds-tx__only b { color: #33424e; }
.dark .ds-tx__only { border-color: rgb(255 255 255 / .15); }
.dark .ds-tx__only b { color: inherit; }
.ds-tx__later { display: flex; gap: 0.75rem; align-items: center; padding: 0.75rem 1rem; flex-wrap: wrap; }
.ds-tx__later small { flex: 1; color: #6b7b88; }
.ds-tx__all { height: 2.5rem; padding: 0 1rem; border-radius: 0.7rem; font-weight: 800; background: #f6be00; color: #0e2433; }
.ds-tx__all:disabled { background: #e6f6ef; color: #17895e; }
.ds-tx__rules { color: #6b7b88; }
.ds-tx__tools .ds-wc__sel { height: 2.6rem; background: #fff; color: #0e2433; }
.dark .ds-tx__tools .ds-wc__sel { background: rgb(255 255 255 / .06); color: inherit; }
.ds-tx__head b:first-child { flex: 1; }
.ds-tx__head > b:last-child { font-size: 0.85rem; text-align: right; }
.ds-tx .ds-tx__later { flex-direction: row; text-align: left; justify-content: flex-start; }

/* Part 40 · Settings → Photo storage (board 66) */
.ds-pst { display: flex; flex-direction: column; gap: 0.9rem; }
.ds-pst__title { display: flex; flex-direction: column; gap: 0.2rem; }
.ds-pst__title h1 { font-size: 1.65rem; font-weight: 800; }
.ds-pst__title small, .ds-pst__mute { color: #6b7b88; }
.ds-pst__card { background: #fff; border-radius: 1rem; box-shadow: 0 0 0 1px #e6ebef, 0 14px 30px -26px rgb(14 36 51 / .45); padding: 1rem 1.1rem; display: flex; flex-direction: column; gap: 0.65rem; min-width: 0; }
.dark .ds-pst__card { background: rgb(255 255 255 / .04); box-shadow: 0 0 0 1px rgb(255 255 255 / .08); }
.ds-pst__card.is-off { opacity: .6; }
.ds-pst__row { display: flex; justify-content: space-between; align-items: center; gap: 0.75rem; flex-wrap: wrap; }
.ds-pst__col { display: flex; flex-direction: column; gap: 0.15rem; min-width: 0; flex: 1; }
.ds-pst__h { font-size: 1rem; font-weight: 800; }
.ds-pst__h2 { font-size: 1.2rem; font-weight: 800; }
.ds-pst__lbl { font-size: 0.75rem; font-weight: 700; color: #6b7b88; }
.ds-pst__grid4 { display: grid; grid-template-columns: repeat(4, minmax(0, 1fr)); gap: 0.5rem; }
.ds-pst__grid3 { display: grid; grid-template-columns: repeat(3, minmax(0, 1fr)); gap: 0.5rem; }
.ds-pst__two { display: grid; grid-template-columns: repeat(2, minmax(0, 1fr)); gap: 0.9rem; }
.ds-pst__two.is-tight { gap: 0.4rem; }
@media (max-width: 900px) { .ds-pst__grid4, .ds-pst__grid3, .ds-pst__two { grid-template-columns: 1fr; } }
.ds-pst__chk { padding: 0.6rem 0.75rem; border-radius: 0.75rem; background: #fdecea; display: flex; flex-direction: column; gap: 0.15rem; }
.ds-pst__chk b { color: #c8372d; }
.ds-pst__chk small { color: #33424e; }
.ds-pst__chk.is-ok { background: #e6f6ef; }
.ds-pst__chk.is-ok b { color: #17895e; }
.dark .ds-pst__chk small { color: inherit; }
.ds-pst__tabs { display: flex; gap: 0.35rem; padding: 0.25rem; border-radius: 0.75rem; background: #e8edf1; align-self: flex-start; flex-wrap: wrap; }
.dark .ds-pst__tabs { background: rgb(255 255 255 / .06); }
.ds-pst__tabs button { height: 2.4rem; padding: 0 1rem; border-radius: 0.55rem; font-weight: 800; font-size: 0.9rem; }
.ds-pst__tabs button.is-on { background: #fff; box-shadow: 0 1px 3px rgb(14 36 51 / .15); color: #0e2433; }
.ds-pst__go, .ds-pst__btn { height: 2.5rem; padding: 0 1rem; border-radius: 0.65rem; font-weight: 800; white-space: nowrap; display: inline-flex; align-items: center; justify-content: center; }
.ds-pst__go { background: #0e2433; color: #fff; }
.ds-pst__go.is-yellow { background: #f6be00; color: #0e2433; height: 2.9rem; padding: 0 1.25rem; }
.ds-pst__go.is-blue { background: #1d5fa8; }
.ds-pst__go.is-purple { background: #7a4fb0; }
.ds-pst__go.is-redbg { background: #c8372d; }
.ds-pst__btn { background: #eef2f5; color: #0e2433; }
.ds-pst__btn.is-red { background: #fdecea; color: #c8372d; }
.ds-pst__go:disabled, .ds-pst__btn:disabled { opacity: .45; cursor: not-allowed; }
.ds-pst__acts { display: flex; gap: 0.5rem; align-items: center; flex-wrap: wrap; }
.ds-pst__pill { font-size: 0.72rem; font-weight: 800; padding: 0.2rem 0.6rem; border-radius: 999px; background: #eef2f5; color: #6b7b88; white-space: nowrap; justify-self: start; }
.ds-pst__pill.is-ok { background: #e6f6ef; color: #17895e; }
.ds-pst__pill.is-warn { background: #fff8e1; color: #a35a00; }
.ds-pst__pill.is-blue { background: #e7f0fb; color: #1d5fa8; }
.ds-pst__where { display: flex; gap: 0.5rem; flex-wrap: wrap; }
.ds-pst__where button { flex: 1; min-width: 12rem; min-height: 4rem; padding: 0.6rem 0.9rem; border-radius: 0.75rem; text-align: left; background: #f6f8fa; box-shadow: inset 0 0 0 1px #e1e7ec; display: flex; flex-direction: column; gap: 0.15rem; }
.ds-pst__where button small { color: #6b7b88; }
.ds-pst__where button.is-on { background: #fff8e1; box-shadow: inset 0 0 0 2px #f6be00; }
.ds-pst__where button:disabled { opacity: .5; cursor: not-allowed; }
.dark .ds-pst__where button { background: rgb(255 255 255 / .05); }
.ds-pst__chips { display: flex; gap: 0.35rem; align-items: center; flex-wrap: wrap; }
.ds-pst__chips button, .ds-pst__chip { height: 2rem; padding: 0 0.75rem; border-radius: 999px; font-size: 0.8rem; font-weight: 800; background: #f6f8fa; box-shadow: inset 0 0 0 1px #e1e7ec; }
.ds-pst__chips button.is-on, .ds-pst__chip.is-on { background: #fff8e1; box-shadow: inset 0 0 0 2px #f6be00; }
.ds-pst__fields { display: grid; grid-template-columns: repeat(2, minmax(0, 1fr)); gap: 0.6rem; }
.ds-pst__fields label, .ds-pst__fields > span { display: flex; flex-direction: column; gap: 0.25rem; min-width: 0; }
.ds-pst__fields input, .ds-pst__inp { height: 2.4rem; border-radius: 0.55rem; background: #f6f8fa; border: 0; box-shadow: inset 0 0 0 1px #e1e7ec; padding: 0 0.7rem; font-family: ui-monospace, monospace; font-size: 0.85rem; min-width: 0; }
.ds-pst__inp { flex: 1; min-width: 14rem; }
.ds-pst__inp.is-short { flex: 0 1 14rem; min-width: 10rem; font-family: inherit; }
.dark .ds-pst__fields input, .dark .ds-pst__inp { background: rgb(255 255 255 / .06); color: inherit; }
.ds-pst__in { min-height: 2.4rem; border-radius: 0.55rem; background: #f6f8fa; box-shadow: inset 0 0 0 1px #e1e7ec; display: flex; align-items: center; padding: 0 0.7rem; font-family: ui-monospace, monospace; font-size: 0.85rem; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.dark .ds-pst__in { background: rgb(255 255 255 / .06); }
.ds-pst__res { font-weight: 700; color: #6b7b88; }
.ds-pst__res.is-ok, .ds-pst__ok { color: #17895e; }
.ds-pst__res.is-bad, .ds-pst__bad { color: #c8372d; }
.ds-pst__warn, .ds-pst__mute.is-warn { color: #a35a00; }
.ds-pst__stat { padding: 0.6rem 0.75rem; border-radius: 0.75rem; background: #f6f8fa; display: flex; flex-direction: column; gap: 0.1rem; }
.ds-pst__stat > b:first-child { font-size: 1.35rem; }
.ds-pst__stat .ds-pst__sm { font-size: 0.85rem; }
.ds-pst__stat.is-ok { background: #e6f6ef; } .ds-pst__stat.is-ok > b:first-child { color: #17895e; }
.ds-pst__stat.is-warn { background: #fff8e1; } .ds-pst__stat.is-warn > b:first-child { color: #a35a00; }
.ds-pst__stat.is-bad { background: #fdecea; } .ds-pst__stat.is-bad > b:first-child { color: #c8372d; }
.dark .ds-pst__stat { background: rgb(255 255 255 / .05); }
.ds-pst__bar { height: 0.5rem; border-radius: 9px; background: #edf1f4; overflow: hidden; display: block; }
.ds-pst__bar i { display: block; height: 100%; background: #17895e; transition: width .4s; }
.ds-pst__bar.is-blue i { background: #1d5fa8; } .ds-pst__bar.is-purple i { background: #7a4fb0; }
.ds-pst__bar.is-dark { background: rgb(255 255 255 / .12); } .ds-pst__bar.is-dark i { background: #f6be00; }
.ds-pst__mv { display: grid; grid-template-columns: 13rem 1fr auto; gap: 0.75rem; align-items: center; padding-top: 0.6rem; border-top: 1px solid #f0f3f6; }
.ds-pst__switch { border-radius: 1rem; padding: 1rem 1.1rem; display: flex; flex-direction: column; gap: 0.65rem; background: #0e2433; color: #fff; }
.ds-pst__switch small { color: #b9c6d0; }
.ds-pst__sstep { padding: 0.55rem 0.7rem; border-radius: 0.6rem; background: rgb(255 255 255 / .07); display: flex; flex-direction: column; gap: 0.1rem; }
.ds-pst__sstep b { color: #b9c6d0; } .ds-pst__sstep b.is-ok { color: #3ddc97; } .ds-pst__sstep b.is-on { color: #f6be00; }
.ds-pst__tog { display: flex; gap: 0.6rem; align-items: center; text-align: left; padding: 0.6rem 0.75rem; border-radius: 0.75rem; background: #f6f8fa; }
.ds-pst__tog.is-dark { background: rgb(255 255 255 / .07); }
.dark .ds-pst__tog { background: rgb(255 255 255 / .05); }
.ds-pst__tog span { display: flex; flex-direction: column; }
.ds-pst__sw { width: 2.5rem; height: 1.5rem; border-radius: 99px; background: #c5ced6; position: relative; flex: none; }
.ds-pst__sw i { position: absolute; top: 3px; left: 3px; width: 1.125rem; height: 1.125rem; border-radius: 99px; background: #fff; transition: left .2s; }
.ds-pst__sw.is-on { background: #17895e; } .ds-pst__sw.is-on i { left: calc(100% - 1.125rem - 3px); }
.ds-pst__runner { flex-direction: row; align-items: center; gap: 0.9rem; }
.ds-pst__dot { width: 0.75rem; height: 0.75rem; border-radius: 99px; background: #c8372d; flex: none; }
.ds-pst__dot.is-ok { background: #17895e; }
.ds-pst__steps { display: grid; grid-template-columns: 18rem minmax(0, 1fr); gap: 0.9rem; align-items: start; }
@media (max-width: 1000px) { .ds-pst__steps { grid-template-columns: 1fr; } }
.ds-pst__nav { gap: 0.2rem; padding: 0.75rem; }
.ds-pst__nav > button { padding: 0.55rem 0.6rem; border-radius: 0.6rem; display: flex; gap: 0.6rem; align-items: center; text-align: left; }
.ds-pst__nav > button.is-on { background: #fff8e1; }
.dark .ds-pst__nav > button.is-on { background: rgb(246 190 0 / .12); }
.ds-pst__nav small { color: #6b7b88; }
.ds-pst__num { width: 1.65rem; height: 1.65rem; border-radius: 99px; flex: none; display: flex; align-items: center; justify-content: center; font-size: 0.8rem; font-weight: 800; background: #e8edf1; color: #0e2433; }
.ds-pst__num.is-ok { background: #17895e; color: #fff; } .ds-pst__num.is-on { background: #f6be00; }
.ds-pst__body { gap: 0.75rem; }
.ds-pst__tr4, .ds-pst__tr5, .ds-pst__tr2 { display: grid; gap: 0.6rem; align-items: center; font-size: 0.83rem; padding: 0.4rem 0; border-top: 1px solid #f0f3f6; }
.dark .ds-pst__tr4, .dark .ds-pst__tr5, .dark .ds-pst__tr2, .dark .ds-pst__mv { border-color: rgb(255 255 255 / .08); }
.ds-pst__tr4 { grid-template-columns: minmax(0, 1.6fr) minmax(0, 1fr) minmax(0, 1fr) 9rem; }
.ds-pst__tr4.is-head { font-size: 0.75rem; font-weight: 700; color: #6b7b88; border: 0; padding: 0; }
.ds-pst__tr5 { grid-template-columns: minmax(0, 1fr) 1rem minmax(0, 1fr) 8rem 7rem; font-size: 0.78rem; }
.ds-pst__tr2 { grid-template-columns: 1.2rem 1fr auto; font-size: 0.9rem; }
.ds-pst__mono { font-family: ui-monospace, monospace; }
.ds-pst__cut { overflow: hidden; text-overflow: ellipsis; white-space: nowrap; min-width: 0; }
.ds-pst__link { color: #1d5fa8; font-weight: 700; }
.ds-pst__pair { display: flex; flex-direction: column; gap: 0.35rem; }
.ds-pst__pair a { position: relative; display: block; height: 8rem; border-radius: 0.6rem; overflow: hidden; background: #3c2f1f; }
.ds-pst__pair img { width: 100%; height: 100%; object-fit: cover; }
.ds-pst__pair em { position: absolute; left: 0.35rem; bottom: 0.35rem; font-style: normal; font-size: 0.7rem; font-weight: 800; padding: 0.15rem 0.5rem; border-radius: 999px; background: rgb(0 0 0 / .55); color: #fff; }
.ds-pst__pair em.is-ok { background: #17895e; }
/* Part 41 · folder map */
.ds-pst__fmap { display: grid; grid-template-columns: repeat(2, minmax(0, 1fr)); gap: 0.35rem 1.2rem; }
.ds-pst__fmap > span { display: flex; justify-content: space-between; gap: 0.75rem; font-size: 0.83rem; padding: 0.3rem 0; border-top: 1px solid #f0f3f6; }
.ds-pst__fmap code { font-family: ui-monospace, monospace; color: #17895e; font-weight: 700; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
.dark .ds-pst__fmap > span { border-color: rgb(255 255 255 / .08); }
@media (max-width: 900px) { .ds-pst__fmap { grid-template-columns: 1fr; } }

/* ───────── Part 44 · damaged delivery, receipt signed on the phone, next try (boards 69, 70, 70b) ───────── */
.ds-sa__seg.is-2 { grid-template-columns: repeat(2, 1fr); }
.ds-sa__seg.is-2 .ds-sa__segthumb { width: calc((100% - 8px) / 2); }
.ds-sa__primary.is-red { background: var(--sa-bad); color: #fff; }
.ds-dr__block { display: flex; flex-direction: column; gap: 0.55rem; padding: 0.8rem; border-radius: 1.1rem; background: rgb(255 255 255 / 0.035); box-shadow: inset 0 0 0 1px var(--sa-line); }
.ds-dr__blocklabel { font-size: 0.74rem; font-weight: 800; color: var(--sa-muted); letter-spacing: 0.02em; }
.ds-dr__hint { margin: 0; font-size: 0.8rem; line-height: 1.4; color: #c9d5dc; }
.ds-dr__need { margin: 0; padding: 0.55rem 0.7rem; border-radius: 0.8rem; background: rgb(255 107 94 / 0.12); color: #ffb3aa; font-size: 0.8rem; font-weight: 700; }
.ds-dr__need.is-done { background: rgb(52 195 143 / 0.12); color: #8fe3c2; }
.ds-dr__chips.is-bad button.is-on { background: var(--sa-bad); color: #fff; }
.ds-dr__chips.is-light button.is-on { background: var(--sa-text); color: #0a1219; }
.ds-dr__field { display: flex; flex-direction: column; gap: 0.3rem; }
.ds-dr__field > span { font-size: 0.74rem; font-weight: 800; color: var(--sa-muted); }
.ds-dr__sign { position: relative; display: flex; flex-direction: column; gap: 0.35rem; }
.ds-dr__signtext { margin: 0; font-size: 0.78rem; color: #c9d5dc; }
.ds-dr__sign canvas { width: 100%; height: 170px; border-radius: 0.9rem; background: #fbfaf6; touch-action: none; box-shadow: inset 0 -2px 0 rgb(14 36 51 / 0.12); }
.ds-dr__signhint { position: absolute; left: 0; right: 0; top: 50%; text-align: center; color: #8a96a0; font-size: 0.9rem; font-weight: 700; pointer-events: none; }
.ds-dr__signbar { display: flex; justify-content: space-between; align-items: center; font-size: 0.8rem; }
.ds-dr__signbar button { padding: 0.3rem 0.8rem; border-radius: 999px; background: rgb(255 255 255 / 0.08); color: var(--sa-text); font-weight: 700; }
.ds-dr__signbar span { color: var(--sa-ok); font-weight: 800; }
.ds-dr__cant { display: flex; align-items: center; gap: 0.5rem; font-size: 0.78rem; color: var(--sa-muted); }
.ds-dr__cant input { width: 1.1rem; height: 1.1rem; accent-color: var(--sa-gold); }
.ds-dr__receiptlink { display: inline-block; margin-top: 0.35rem; padding: 0.35rem 0.75rem; border-radius: 999px; background: var(--sa-gold); color: #0a1219; font-size: 0.78rem; font-weight: 800; }
.ds-dr__next { display: flex; flex-direction: column; gap: 0.15rem; margin: 0; padding: 0.65rem 0.8rem; border-radius: 0.9rem; background: rgb(90 168 255 / 0.12); }
.ds-dr__next b { font-size: 0.88rem; color: #bcdcff; }
.ds-dr__next small { font-size: 0.75rem; color: #c9d5dc; }
.ds-dr__next.is-office { background: rgb(240 169 59 / 0.14); }
.ds-dr__next.is-office b { color: #f6cf8c; }
.ds-dr__lasttry { display: flex; flex-direction: column; gap: 0.2rem; padding: 0.7rem 0.8rem; border-radius: 0.9rem; background: rgb(240 169 59 / 0.1); box-shadow: inset 3px 0 0 var(--sa-warn); font-size: 0.8rem; color: #e8d3ad; }
.ds-dr__lasttry b { color: #f6cf8c; font-size: 0.8rem; }
.ds-dr__lasttry q { font-style: italic; color: #d9e2e8; }
.ds-dr__lasttry small { color: var(--sa-text); font-weight: 700; }
.ds-dr__trybadge { align-self: flex-start; padding: 0.1rem 0.55rem; border-radius: 999px; background: var(--sa-warn); color: #0a1219; font-size: 0.7rem; font-weight: 900; }
.ds-dr__cardtop em.is-try { background: rgb(240 169 59 / 0.18); color: #f6cf8c; }
/* Part 44: a tall sheet (damaged + signature) scrolls inside itself, so its top is never cut off */
.ds-sa__sheet { max-height: calc(100dvh - 0.75rem); overflow-y: auto; overscroll-behavior: contain; -webkit-overflow-scrolling: touch; }
.ds-sa__sheet > * { flex-shrink: 0; }

/* Part 50 (board 93): the avatar sheet of the Scan app and the Driver app */
.ds-me { display: contents; }
.ds-me > .ds-sa__avatar { border: 0; cursor: pointer; }
.ds-me__wrap { position: fixed; inset: 0; z-index: 80; display: flex; align-items: flex-end; justify-content: center; background: rgb(5 10 14 / 0.55); -webkit-backdrop-filter: blur(4px); backdrop-filter: blur(4px); }
.ds-me__sheet { width: 100%; max-width: 34rem; box-sizing: border-box; display: flex; flex-direction: column; gap: 0.85rem; padding: 0.7rem 1.25rem calc(env(safe-area-inset-bottom) + 1.25rem); border-radius: 1.75rem 1.75rem 0 0; color: #eef3f6; background: #142230; box-shadow: inset 0 0 0 1px rgb(255 255 255 / 0.08), 0 -20px 40px -20px rgb(0 0 0 / 0.5); animation: sa-up .25s ease-out; font-family: inherit; }
.ds-me__grab { align-self: center; width: 3rem; height: 0.35rem; border-radius: 999px; background: rgb(255 255 255 / 0.18); }
.ds-me__who { display: flex; align-items: center; gap: 0.8rem; }
.ds-me__who > span:last-child { display: flex; flex-direction: column; }
.ds-me__who b { font-size: 1.05rem; }
.ds-me__who small { font-size: 0.82rem; color: #7f93a1; }
.ds-me__label { font-size: 0.9rem; font-weight: 700; }
.ds-me__seg { display: flex; gap: 0.3rem; padding: 0.3rem; border-radius: 1rem; background: rgb(255 255 255 / 0.06); }
.ds-me__seg button { flex: 1; display: flex; flex-direction: column; align-items: center; gap: 0.15rem; padding: 0.6rem 0.25rem; border: 0; border-radius: 0.75rem; font: inherit; font-size: 0.85rem; font-weight: 700; color: #eef3f6; background: transparent; cursor: pointer; }
.ds-me__seg button i { font-style: normal; font-size: 1.1rem; }
.ds-me__seg button.is-on { color: #0a1219; background: #f6be00; }
.ds-me__note { font-size: 0.8rem; color: #7f93a1; }
.ds-me__list { display: flex; flex-direction: column; overflow: hidden; border-radius: 1rem; box-shadow: inset 0 0 0 1px rgb(255 255 255 / 0.08); }
.ds-me__list form { margin: 0; }
.ds-me__list button { width: 100%; display: flex; justify-content: space-between; padding: 0.85rem 1rem; border: 0; border-top: 1px solid rgb(255 255 255 / 0.07); font: inherit; font-size: 0.95rem; font-weight: 700; color: #eef3f6; background: transparent; cursor: pointer; text-align: left; }
.ds-me__list > button:first-child { border-top: 0; }
.ds-me__list button i { font-style: normal; color: #7f93a1; }

/* ===== Part 51: Driver app › Chat (board 94 A). Colours come from the app's variables, so light and dark both work. ===== */
.ds-cht .ds-fd__top strong { font-size: 1.2rem; line-height: 1.25; }
.ds-cht .ds-sa__screen { display: flex; flex-direction: column; gap: 0.75rem; min-height: calc(100dvh - 2rem); }
.ds-cht__live { font-style: normal; font-size: 0.72rem; font-weight: 700; padding: 0.25rem 0.55rem; border-radius: 999px; background: rgb(240 169 59 / 0.18); color: var(--sa-warn); }
.ds-cht__live.is-on { background: rgb(52 195 143 / 0.18); color: var(--sa-ok); }
.ds-cht__row { display: flex; align-items: center; gap: 0.75rem; width: 100%; text-align: left; padding: 0.8rem 0.9rem; border-radius: 1rem; background: var(--sa-glass); box-shadow: inset 0 0 0 1px var(--sa-line); color: var(--sa-text); }
.ds-cht__row > i { font-style: normal; display: grid; place-items: center; width: 2.5rem; height: 2.5rem; border-radius: 0.75rem; background: rgb(246 190 0 / 0.14); font-size: 1.1rem; flex: none; }
.ds-cht__row > span { display: flex; flex-direction: column; min-width: 0; flex: 1; }
.ds-cht__row b { font-size: 0.95rem; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.ds-cht__row small { color: var(--sa-muted); font-size: 0.8rem; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.ds-cht__row > em { font-style: normal; min-width: 1.4rem; padding: 0 0.35rem; border-radius: 999px; background: var(--sa-bad); color: #fff; font-size: 0.75rem; font-weight: 900; text-align: center; }
.ds-cht__row.is-new { box-shadow: inset 0 0 0 1px rgb(246 190 0 / 0.45); }
.ds-cht__list { flex: 1; display: flex; flex-direction: column; gap: 0.6rem; overflow-y: auto; max-height: calc(100dvh - 15rem); padding: 0.25rem 0.1rem; }
.ds-cht__msg { display: flex; flex-direction: column; gap: 0.2rem; max-width: 86%; align-self: flex-start; align-items: flex-start; }
.ds-cht__msg.is-me { align-self: flex-end; align-items: flex-end; }
.ds-cht__msg > small { color: var(--sa-muted); font-size: 0.7rem; }
.ds-cht__msg > span:not(.ds-cht__pics) { white-space: pre-line; overflow-wrap: anywhere; padding: 0.5rem 0.8rem; border-radius: 1rem; font-size: 0.9rem; line-height: 1.35; background: var(--sa-glass); box-shadow: inset 0 0 0 1px var(--sa-line); color: var(--sa-text); }
.ds-cht__msg.is-me > span:not(.ds-cht__pics) { background: var(--sa-gold); color: #0e2433; box-shadow: none; }
.ds-cht__pics { display: flex; flex-wrap: wrap; gap: 0.35rem; }
.ds-cht__pics img { width: 7.5rem; height: 6rem; object-fit: cover; border-radius: 0.75rem; }
.ds-cht__empty { margin: auto; text-align: center; color: var(--sa-muted); font-size: 0.85rem; }
.ds-cht__seen { align-self: flex-end; color: var(--sa-ok); font-size: 0.7rem; }
.ds-cht__quick { display: flex; gap: 0.4rem; overflow-x: auto; padding-bottom: 0.1rem; }
.ds-cht__quick button { flex: none; height: 2.25rem; padding: 0 0.85rem; border-radius: 999px; font-size: 0.8rem; font-weight: 700; background: var(--sa-glass); box-shadow: inset 0 0 0 1px var(--sa-line); color: var(--sa-text); }
.ds-cht__drafts { display: flex; gap: 0.5rem; flex-wrap: wrap; }
.ds-cht__drafts span { position: relative; }
.ds-cht__drafts img, .ds-cht__drafts i { display: grid; place-items: center; width: 4.5rem; height: 3.6rem; object-fit: cover; border-radius: 0.6rem; background: var(--sa-glass); font-style: normal; }
.ds-cht__drafts button { position: absolute; top: -0.4rem; right: -0.4rem; width: 1.3rem; height: 1.3rem; border-radius: 50%; background: #0e2433; color: #fff; font-size: 0.75rem; }
.ds-cht__err { color: var(--sa-bad); font-size: 0.78rem; }
.ds-cht__busy { color: var(--sa-muted); font-size: 0.78rem; }
.ds-cht__bar { display: flex; align-items: center; gap: 0.5rem; }
.ds-cht__bar label { display: grid; place-items: center; width: 2.75rem; height: 2.75rem; border-radius: 50%; flex: none; background: var(--sa-glass); box-shadow: inset 0 0 0 1px var(--sa-line); font-size: 1.1rem; cursor: pointer; }
.ds-cht__bar input { flex: 1; min-width: 0; height: 2.75rem; border: 0; border-radius: 999px; padding: 0 1rem; background: var(--sa-glass); box-shadow: inset 0 0 0 1px var(--sa-line); color: var(--sa-text); font-size: 0.9rem; }
.ds-cht__bar button { flex: none; height: 2.75rem; padding: 0 1.1rem; border-radius: 999px; background: var(--sa-gold); color: #0e2433; font-weight: 900; font-size: 0.9rem; }
.ds-dr__chat { display: grid; place-items: center; width: 2.5rem; height: 2.5rem; border-radius: 50%; flex: none; background: rgb(246 190 0 / 0.14); color: var(--sa-gold); font-size: 1rem; position: relative; }
.ds-dr__chat em { position: absolute; top: -0.2rem; right: -0.2rem; font-style: normal; min-width: 1.1rem; height: 1.1rem; padding: 0 0.25rem; border-radius: 999px; background: var(--sa-bad); color: #fff; font-size: 0.65rem; font-weight: 900; line-height: 1.1rem; text-align: center; }
.ds-sa__hello .ds-dr__chat { margin-left: auto; }
.ds-sa__hello .ds-dr__chat + .ds-sa__help { margin-left: 0.5rem; }

/* ===== Part 52: chat like Messenger on the phone (board 96 C, D) ===== */
.ds-cht__row > .ds-av, .ds-cht__bar2 > .ds-av { flex: none; display: grid; min-width: 0; }
.ds-cht__head { display: flex; align-items: center; gap: 0.5rem; }
.ds-cht__new { display: grid; place-items: center; width: 2.4rem; height: 2.4rem; border-radius: 50%; background: var(--sa-gold); font-size: 1rem; }
.ds-cht__search { height: 2.6rem; width: 100%; border: 0; border-radius: 999px; padding: 0 1rem; background: var(--sa-glass); box-shadow: inset 0 0 0 1px var(--sa-line); color: var(--sa-text); font-size: 0.9rem; }
.ds-cht__label { color: var(--sa-muted); font-size: 0.7rem; font-weight: 800; letter-spacing: 0.02em; margin-top: 0.25rem; }
.ds-cht__top { display: flex; gap: 0.9rem; overflow-x: auto; padding-bottom: 0.25rem; }
.ds-cht__top button { display: flex; flex-direction: column; align-items: center; gap: 0.2rem; width: 3.9rem; flex: none; }
.ds-cht__top small { width: 100%; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; text-align: center; font-size: 0.7rem; color: var(--sa-text); }
.ds-cht__top small + small { margin-top: -0.25rem; font-size: 0.6rem; color: var(--sa-muted); }
.ds-cht__top small.is-on { color: var(--sa-ok); }
.ds-cht__row small.is-unread { color: var(--sa-text); font-weight: 800; }
.ds-cht__row.is-picked { box-shadow: inset 0 0 0 2px #1877f2; }
.ds-cht__tick { background: transparent !important; width: 1.5rem; height: 1.5rem; min-width: 1.5rem !important; border-radius: 50%; box-shadow: inset 0 0 0 2px var(--sa-line); color: #fff !important; display: grid; place-items: center; }
.ds-cht__row.is-picked .ds-cht__tick { background: #1877f2 !important; box-shadow: none; }
.ds-cht__sheet { position: fixed; inset: 0; z-index: 40; display: flex; flex-direction: column; gap: 0.7rem; padding: calc(env(safe-area-inset-top) + 1rem) 1rem 1rem; background: var(--sa-bg, #0b1620); overflow: hidden; }
html[data-app-theme="light"] .ds-cht__sheet { background: #ffffff; }
.ds-cht__pick { flex: 1; overflow-y: auto; display: flex; flex-direction: column; gap: 0.4rem; }
.ds-cht__tabs { display: flex; gap: 0.4rem; }
.ds-cht__tabs button { padding: 0.35rem 0.85rem; border-radius: 999px; font-size: 0.8rem; font-weight: 700; color: var(--sa-muted); }
.ds-cht__tabs button.is-on { background: rgb(24 119 242 / 0.18); color: var(--sa-text); }
.ds-cht__go { height: 3rem; border-radius: 0.9rem; background: var(--sa-gold); color: #0e2433; font-weight: 900; font-size: 0.95rem; }
.ds-cht__go:disabled { opacity: 0.4; }
.ds-cht__bar2 { display: flex; align-items: center; gap: 0.6rem; }
.ds-cht__bar2 > span:last-child { display: flex; flex-direction: column; min-width: 0; }
.ds-cht__bar2 b { font-size: 1rem; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.ds-cht__bar2 small { color: var(--sa-muted); font-size: 0.72rem; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.ds-cht__msg > span:not(.ds-cht__pics):not(.ds-cht__react) { cursor: pointer; }
.ds-cht__msg.is-big > span:not(.ds-cht__pics):not(.ds-cht__react) { background: transparent !important; box-shadow: none !important; font-size: 2.4rem; line-height: 1.1; padding: 0 0.1rem; }
.ds-cht__react { display: flex; gap: 0.1rem; padding: 0.2rem 0.35rem; border-radius: 999px; background: var(--sa-glass); box-shadow: 0 6px 18px -8px rgb(0 0 0 / 0.5), inset 0 0 0 1px var(--sa-line); }
.ds-cht__react button { width: 2.1rem; height: 2.1rem; font-size: 1.2rem; }
.ds-cht__reacted { font-style: normal; margin-top: -0.45rem; padding: 0 0.35rem; border-radius: 999px; font-size: 0.8rem; background: var(--sa-glass); box-shadow: inset 0 0 0 1px var(--sa-line); }
.ds-cht__field { position: relative; flex: 1; min-width: 0; display: flex; align-items: center; }
.ds-cht__bar .ds-cht__field input { padding-right: 2.6rem; width: 100%; }
.ds-cht__field button { position: absolute; right: 0.25rem; width: 2.2rem; height: 2.2rem; border-radius: 50%; font-size: 1.15rem; background: transparent; }
.ds-cht__field button.is-on { background: rgb(255 255 255 / 0.12); }
.ds-cht__bar button.ds-cht__like { background: transparent; padding: 0; width: 2.75rem; font-size: 1.5rem; }
.ds-cht__emoji { display: flex; flex-direction: column; gap: 0.4rem; padding: 0.5rem; border-radius: 1rem; background: var(--sa-glass); box-shadow: inset 0 0 0 1px var(--sa-line); }
.ds-cht__emoji > span { display: flex; gap: 0.25rem; }
.ds-cht__emoji > span button { padding: 0.2rem 0.5rem; border-radius: 0.5rem; font-size: 1rem; opacity: 0.6; }
.ds-cht__emoji > span button.is-on { opacity: 1; background: rgb(255 255 255 / 0.1); }
.ds-cht__emoji > div { display: grid; grid-template-columns: repeat(8, 1fr); gap: 0.1rem; }
.ds-cht__emoji > div button { height: 2.4rem; font-size: 1.45rem; border-radius: 0.5rem; }
.ds-cht__scanpic { display: flex; align-items: center; gap: 0.5rem; padding: 0.4rem 0.6rem; border-radius: 0.8rem; background: var(--sa-glass); box-shadow: inset 0 0 0 1px var(--sa-line); font-size: 0.78rem; color: var(--sa-muted); }
.ds-cht__scanpic img { width: 3rem; height: 2.4rem; object-fit: cover; border-radius: 0.5rem; }
.ds-cht__scanpic button { margin-left: auto; padding: 0 0.4rem; }
.ds-sa__boxchat { display: grid; place-items: center; height: 2.75rem; margin-top: 0.5rem; border-radius: 0.9rem; font-weight: 800; font-size: 0.9rem; background: var(--sa-glass); box-shadow: inset 0 0 0 1px var(--sa-line); color: var(--sa-text); }
.ds-sa .ds-dr__chat { display: grid; place-items: center; width: 2.5rem; height: 2.5rem; border-radius: 50%; flex: none; background: rgb(246 190 0 / 0.14); color: var(--sa-gold); font-size: 1rem; position: relative; }
.ds-sa .ds-dr__chat em { position: absolute; top: -0.2rem; right: -0.2rem; font-style: normal; min-width: 1.1rem; height: 1.1rem; padding: 0 0.25rem; border-radius: 999px; background: var(--sa-bad); color: #fff; font-size: 0.65rem; font-weight: 900; line-height: 1.1rem; text-align: center; }
.ds-sa__hello .ds-dr__chat { margin-left: auto; }

/* ===== Part 52d: phone chat: 16 px fields (an iPhone zooms in on smaller ones and the screen gets wide), round send button, no sideways scroll ===== */
.ds-cht { overflow-x: hidden; max-width: 100vw; }
.ds-cht .ds-sa__screen { max-width: 40rem; margin-inline: auto; }
.ds-cht input, .ds-cht textarea, .ds-cht__search, .ds-cht__bar .ds-cht__field input { font-size: 16px !important; }
.ds-cht__bar { gap: 0.4rem; }
.ds-cht__bar button[type="submit"] { width: 2.75rem; padding: 0; display: grid; place-items: center; font-size: 1.15rem; }
.ds-cht__bar label, .ds-cht__bar button.ds-cht__like { width: 2.5rem; height: 2.75rem; }
.ds-cht__top { max-width: 100%; }
.ds-cht__msg { max-width: 82%; }
.ds-cht__pics img { max-width: 100%; }

/* ===== Part 54: announcements, normal call (board 97) ===== */
.ds-cht__ann { display: flex; flex-direction: column; gap: 0.4rem; padding: 0.75rem; border-radius: 1rem; background: rgb(246 190 0 / 0.14); box-shadow: inset 0 0 0 1px rgb(246 190 0 / 0.5); color: var(--sa-text); }
.ds-cht__ann > span { display: flex; align-items: center; gap: 0.5rem; }
.ds-cht__ann b { font-size: 0.75rem; color: var(--sa-gold); }
.ds-cht__ann small { margin-left: auto; font-size: 0.7rem; color: var(--sa-muted); }
.ds-cht__ann small.is-ok { margin-left: 0; color: var(--sa-ok); font-weight: 800; }
.ds-cht__ann p { margin: 0; font-size: 0.88rem; line-height: 1.35; white-space: pre-line; }
.ds-cht__ann button { height: 2.5rem; border-radius: 0.8rem; background: var(--sa-gold); color: #0e2433; font-weight: 900; font-size: 0.88rem; }
.ds-dr__annbar { text-decoration: none; margin-bottom: 0.25rem; }
.ds-cht__call { margin-left: auto; display: grid; place-items: center; width: 2.5rem; height: 2.5rem; border-radius: 50%; background: rgb(52 195 143 / 0.18); font-size: 1rem; flex: none; }
.ds-cht__callnote { align-self: center; padding: 0.3rem 0.8rem; border-radius: 999px; background: rgb(52 195 143 / 0.14); color: var(--sa-ok); font-size: 0.72rem; font-weight: 700; }

/* ===== Part 55: Mga ruta, route on New trip and Delivery trips (board 98) ===== */
.ds-rt { display: flex; flex-direction: column; gap: 14px; }
.ds-rt__pill { align-self: flex-start; padding: 6px 12px; border-radius: 999px; background: #fff1dc; color: #8a5a00; font-size: 13px; font-weight: 800; }
.ds-rt__grid { display: grid; grid-template-columns: minmax(300px, 0.9fr) minmax(0, 1.6fr); gap: 16px; align-items: start; }
@media (max-width: 1100px) { .ds-rt__grid { grid-template-columns: 1fr; } }
.ds-rt__head { display: flex; align-items: center; gap: 10px; flex-wrap: wrap; }
.ds-rt__head b { font-size: 17px; }
.ds-rt__head small { color: #6b7b88; font-size: 13px; }
.ds-rt__dot { width: 14px; height: 14px; border-radius: 50%; flex: none; }
.ds-rt__add { margin-left: auto; height: 34px; padding: 0 14px; border-radius: 10px; background: #f6be00; color: #0e2433; font-weight: 900; font-size: 13px; }
.ds-rt__route { display: flex; align-items: center; gap: 12px; padding: 12px 14px; border-radius: 14px; background: #fff; box-shadow: inset 0 0 0 1px #e1e7ec; text-align: left; color: #0e2433; }
.ds-rt__route.is-on { background: #f6fbff; box-shadow: inset 0 0 0 2px #1d6fb8; }
.ds-rt__route > i { width: 14px; height: 14px; border-radius: 50%; flex: none; }
.ds-rt__rname { display: flex; flex-direction: column; min-width: 0; flex: 1; }
.ds-rt__rname small { color: #6b7b88; font-size: 12.5px; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
.ds-rt__rnum { display: flex; flex-direction: column; align-items: flex-end; flex: none; }
.ds-rt__rnum small { color: #6b7b88; font-size: 12px; }
.ds-rt__empty { padding: 14px; border-radius: 14px; background: #f6f8fa; color: #6b7b88; font-size: 13.5px; }
.ds-rt__lone { display: flex; flex-direction: column; gap: 6px; padding: 12px 14px; border-radius: 14px; background: #fff6e5; box-shadow: inset 0 0 0 1px rgb(246 190 0 / .6); }
.ds-rt__lone b { color: #8a5a00; font-size: 14px; }
.ds-rt__lone span { display: flex; align-items: center; gap: 8px; font-size: 13.5px; }
.ds-rt__lone em { font-style: normal; flex: 1; }
.ds-rt__lone button { padding: 4px 10px; border-radius: 8px; background: #fff; box-shadow: inset 0 0 0 1px #e1e7ec; font-size: 12.5px; font-weight: 700; }
.ds-rt__lone small { color: #6b7b88; font-size: 12px; }
.ds-rt__form { display: grid; grid-template-columns: 1fr 1fr; gap: 12px 18px; }
.ds-rt__form > label, .ds-rt__form > span { display: flex; flex-direction: column; gap: 6px; font-size: 14px; }
@media (max-width: 760px) { .ds-rt__form { grid-template-columns: 1fr; } }
.ds-rt__colors { display: flex; gap: 8px; }
.ds-rt__colors button { width: 28px; height: 28px; border-radius: 50%; box-shadow: 0 0 0 2px #fff; }
.ds-rt__colors button.is-on { box-shadow: 0 0 0 2px #fff, 0 0 0 4px #0e2433; }
.ds-rt__save { display: flex; align-items: center; gap: 10px; }
.ds-rt__save .ds-nt__go { width: auto; padding: 0 20px; }
.ds-rt__del { margin-left: auto; padding: 8px 12px; border-radius: 10px; color: #a3241b; font-size: 13px; font-weight: 700; }
.ds-rt__places { display: flex; flex-direction: column; gap: 10px; padding-top: 12px; border-top: 1px solid #eef1f4; }
.ds-rt__places.is-locked { opacity: .55; }
.ds-rt__places .ds-nt__chip small { opacity: .7; font-weight: 600; }
.ds-rt__whole { display: flex; align-items: center; gap: 10px; flex-wrap: wrap; }
.ds-rt__cities { display: flex; flex-wrap: wrap; gap: 8px; }
.ds-rt__city { display: inline-flex; align-items: center; gap: 6px; height: 36px; padding: 0 12px; border-radius: 999px; background: #fff; box-shadow: inset 0 0 0 1px #e1e7ec; color: #33424e; font-weight: 700; font-size: 13.5px; }
.ds-rt__city em { font-style: normal; font-weight: 900; }
.ds-rt__city small { font-weight: 600; opacity: .75; }
.ds-rt__city.is-mine { background: #0e2433; color: #fff; box-shadow: none; }
.ds-rt__city.is-none { background: #fff6e5; color: #8a5a00; box-shadow: inset 0 0 0 1px rgb(246 190 0 / .6); }
.ds-rt__type { display: flex; gap: 8px; flex-wrap: wrap; }
.ds-rt__type .ds-te__input { flex: 1; min-width: 160px; }
.ds-nt__route { display: flex; flex-direction: column; gap: 8px; margin-top: 4px; padding: 12px 14px; border-radius: 14px; background: #fffaf0; box-shadow: inset 0 0 0 2px #f6be00; }
.ds-nt__route > b { font-size: 14.5px; }
.ds-nt__route > b em { font-style: normal; font-weight: 600; color: #6b7b88; font-size: 12.5px; }
.ds-nt__route .ds-nt__chip small { opacity: .7; font-weight: 600; }
.ds-nt__route .ds-nt__chip.is-offday:not(.is-on) { opacity: .6; }
.ds-nt__route .ds-nt__chip i { border-radius: 50%; }
.ds-nt__offday { color: #8a5a00; font-weight: 700; font-size: 12.5px; }
.ds-nt__def { align-self: flex-start; padding: 2px 8px; border-radius: 999px; background: #fff1dc; color: #8a5a00 !important; font-weight: 800; }
.ds-rd { gap: 12px; box-shadow: inset 0 0 0 2px #f6be00, 0 12px 32px -18px rgb(14 36 51 / .25); }
.ds-rd__head { display: flex; align-items: center; gap: 10px; flex-wrap: wrap; }
.ds-rd__head b { font-size: 16px; }
.ds-rd__head small { color: #6b7b88; font-size: 13px; }
.ds-rd__head a { margin-left: auto; color: #1d6fb8; font-weight: 700; font-size: 13px; }
.ds-rd__grid { display: grid; grid-template-columns: repeat(auto-fill, minmax(170px, 1fr)); gap: 10px; }
.ds-rd__card { display: flex; flex-direction: column; gap: 6px; padding: 12px; border-radius: 14px; background: #fff; box-shadow: inset 0 0 0 1px #e1e7ec; text-align: left; color: #0e2433; }
.ds-rd__card.is-off { background: #f8fafc; }
.ds-rd__card small { font-size: 12px; color: #4b5b68; }
.ds-rd__name { display: flex; align-items: center; gap: 6px; }
.ds-rd__name i { width: 10px; height: 10px; border-radius: 50%; }
.ds-rd__bar { height: 6px; border-radius: 999px; background: #eef1f4; overflow: hidden; }
.ds-rd__bar i { display: block; height: 100%; border-radius: 999px; }
.ds-rd__warn { color: #8a5a00 !important; font-weight: 800; }
.ds-rd__ok { color: #17895e !important; }
.ds-rd__muted { color: #6b7b88 !important; }
.dark .ds-rt__route, .dark .ds-rt__city, .dark .ds-rd__card { background: rgb(255 255 255 / .05); color: inherit; box-shadow: inset 0 0 0 1px rgb(255 255 255 / .1); }
.dark .ds-rt__route.is-on { box-shadow: inset 0 0 0 2px #5aa7e6; }
.dark .ds-rt__city.is-mine { background: #fff; color: #0e2433; }
.dark .ds-nt__route, .dark .ds-rt__lone { background: rgb(246 190 0 / .08); }
.dark .ds-rd__card.is-off { background: rgb(255 255 255 / .02); }

/* ===== Parts 56–58: Plan trips by route, Scan app › Sort to trips, office live view (boards 98, 99) ===== */
.ds-pr__mode { display: flex; align-items: center; gap: 12px; flex-wrap: wrap; }
.ds-pr__mode small { color: #6b7b88; font-size: 13px; }
.ds-pr { display: flex; flex-direction: column; gap: 14px; }
.ds-pr__head { flex-direction: row; align-items: center; gap: 12px; }
.ds-pr__head > span { display: flex; flex-direction: column; gap: 2px; flex: 1; }
.ds-pr__head small { color: #6b7b88; font-size: 13px; }
.ds-pr__grid { display: grid; grid-template-columns: repeat(auto-fill, minmax(300px, 1fr)); gap: 12px; }
.ds-pr__card { display: flex; flex-direction: column; gap: 8px; padding: 16px; border-radius: 18px; background: #fff; box-shadow: 0 1px 0 #e3e8ec, 0 12px 32px -18px rgb(14 36 51 / .25); color: #0e2433; }
.ds-pr__card.is-off { background: #f8fafc; }
.ds-pr__card.is-made { box-shadow: inset 0 0 0 2px rgb(49 196 108 / .4); }
.ds-pr__top { display: flex; align-items: center; gap: 8px; }
.ds-pr__top i { width: 12px; height: 12px; border-radius: 50%; flex: none; }
.ds-pr__top b { font-size: 15.5px; }
.ds-pr__top em { margin-left: auto; padding: 2px 8px; border-radius: 999px; background: #e7f0ff; color: #1d5bbf; font-style: normal; font-weight: 800; font-size: 11.5px; }
.ds-pr__top em.is-off { background: #eef1f4; color: #6b7b88; }
.ds-pr__top em.is-made { background: #e6f6ee; color: #17895e; }
.ds-pr__cities { color: #6b7b88; font-size: 12.5px; }
.ds-pr__load { display: flex; align-items: center; gap: 8px; font-size: 13px; }
.ds-pr__load .ds-tl__bar { flex: 1; }
.ds-pr__load small { color: #6b7b88; white-space: nowrap; }
.ds-pr__row { display: flex; align-items: center; gap: 8px; }
.ds-pr__switch { margin-left: auto; display: inline-flex; align-items: center; gap: 6px; font-size: 13px; font-weight: 700; }
.ds-pr__note { color: #6b7b88; font-size: 12px; }
.ds-pr__note.is-warn { color: #8a5a00; font-weight: 700; }
.ds-pr__merge { align-self: flex-start; padding: 6px 10px; border-radius: 10px; background: #fff6d6; color: #8a5a00; font-weight: 800; font-size: 12.5px; text-align: left; }
.ds-pr__make { height: 38px; border-radius: 12px; background: #0e2433; color: #fff; font-weight: 800; font-size: 13.5px; }
.ds-pr__done { display: flex; flex-direction: column; gap: 4px; padding: 8px 10px; border-radius: 12px; background: #e6f6ee; color: #17895e; font-weight: 800; font-size: 13px; }
.ds-pr__none { flex-direction: row; flex-wrap: wrap; align-items: baseline; gap: 8px; }
.ds-pr__none small { color: #6b7b88; }
.ds-pr__foot { flex-direction: row; align-items: center; gap: 12px; }
.ds-pr__foot > span { display: flex; flex-direction: column; gap: 2px; flex: 1; }
.ds-pr__foot small { color: #6b7b88; font-size: 12.5px; }
.ds-pr__all { height: 42px; padding: 0 20px; border-radius: 12px; background: #f6be00; color: #0e2433; font-weight: 900; }
.ds-pr__all:disabled { opacity: .5; }
.dark .ds-pr__card { background: rgb(255 255 255 / .05); color: inherit; box-shadow: inset 0 0 0 1px rgb(255 255 255 / .08); }
.dark .ds-pr__card.is-off { background: rgb(255 255 255 / .02); }

.ds-sh__grid a.ds-sh__tile { text-decoration: none; }
/* Part 58b: wide card (Sort to trips on top, or the odd last card) */
.ds-sh__tile.is-wide { grid-column: 1 / -1; min-height: 0; display: grid; grid-template-columns: auto minmax(0, 1fr) auto; grid-template-rows: auto auto; column-gap: 0.85rem; row-gap: 0.15rem; align-items: center; }
.ds-sh__tile.is-wide .ds-sh__chip { grid-row: 1 / 3; }
.ds-sh__tile.is-wide strong { margin-top: 0; grid-column: 2; align-self: end; }
.ds-sh__tile.is-wide small { grid-column: 2; align-self: start; }
.ds-sh__tile.is-wide .ds-sh__badge { position: static; grid-column: 3; grid-row: 1 / 3; }
.ds-so__lead { margin: 0; font-size: 0.86rem; line-height: 1.45; color: var(--sa-muted); }
.ds-so__suggest { display: flex; flex-direction: column; gap: 0.35rem; padding: 0.8rem 0.9rem; border-radius: 1rem; background: rgb(246 190 0 / 0.1); box-shadow: inset 0 0 0 1px rgb(246 190 0 / 0.35); font-size: 0.82rem; }
.ds-so__suggest b { color: var(--sa-gold); }
.ds-so__suggest span { display: flex; align-items: center; gap: 0.45rem; }
.ds-so__suggest span.is-warn { color: var(--sa-warn); font-weight: 700; }
.ds-so__suggest i, .ds-so__tname i, .ds-so__chips i, .ds-so__lhead i { width: 0.6rem; height: 0.6rem; border-radius: 50%; flex: none; display: inline-block; }
.ds-so__trip { display: flex; align-items: center; gap: 0.75rem; padding: 0.85rem 0.9rem; border-radius: 1.1rem; text-align: left; color: inherit; background: rgb(255 255 255 / 0.05); box-shadow: inset 0 0 0 1px rgb(255 255 255 / 0.08); }
.ds-so__trip.is-on { background: rgb(246 190 0 / 0.1); box-shadow: inset 0 0 0 2px rgb(246 190 0 / 0.6); }
.ds-so__tick { width: 1.5rem; height: 1.5rem; border-radius: 0.45rem; display: grid; place-items: center; background: rgb(255 255 255 / 0.1); font-weight: 900; color: #0a1219; flex: none; }
.ds-so__trip.is-on .ds-so__tick { background: var(--sa-gold); }
.ds-so__tname { display: flex; flex-direction: column; gap: 0.15rem; min-width: 0; flex: 1; }
.ds-so__tname b { display: flex; align-items: center; gap: 0.4rem; font-size: 0.95rem; }
.ds-so__tname small { color: var(--sa-muted); font-size: 0.75rem; }
.ds-so__dock { font-style: normal; padding: 0.2rem 0.55rem; border-radius: 999px; background: var(--sa-gold); color: #0a1219; font-weight: 900; font-size: 0.75rem; flex: none; }
.ds-so__start { margin-top: 0.5rem; display: grid; place-items: center; text-decoration: none; }
.ds-so__start:disabled { opacity: .45; }
.ds-so__chips { position: absolute; z-index: 6; top: 5.2rem; left: 0.75rem; right: 0.75rem; display: flex; gap: 0.4rem; }
.ds-so__chips span { flex: 1; min-width: 0; display: flex; flex-wrap: wrap; align-items: center; gap: 0.3rem; padding: 0.35rem 0.55rem; border-radius: 0.8rem; background: rgb(11 22 32 / 0.82); box-shadow: inset 0 0 0 1px rgb(255 255 255 / 0.1); color: #fff; }
.ds-so__chips b { font-size: 0.68rem; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; max-width: 70%; }
.ds-so__chips small { margin-left: auto; font-size: 0.64rem; color: #93a4b3; }
.ds-so__chips em { flex-basis: 100%; height: 0.25rem; border-radius: 999px; background: rgb(255 255 255 / 0.12); overflow: hidden; }
.ds-so__chips u { display: block; height: 100%; border-radius: 999px; }
.ds-so__sheet { position: absolute; z-index: 20; left: 0; right: 0; bottom: 0; display: flex; flex-direction: column; gap: 0.5rem; padding: 0.75rem 1.25rem 1.5rem; border-radius: 1.75rem 1.75rem 0 0; color: #fff; background: #3a2f0a; box-shadow: 0 -20px 50px -20px rgb(0 0 0 / .6); animation: dsSoUp .18s ease-out; }
.ds-so__sheet.is-ok { background: color-mix(in srgb, var(--c, #1f7a4a) 72%, #0b1620); }
.ds-so__sheet > small { font-size: 0.75rem; font-weight: 700; opacity: .85; }
.ds-so__sheet > b { font-size: 1.85rem; line-height: 1.1; }
.ds-so__sheet > span { font-size: 0.92rem; line-height: 1.35; }
.ds-so__sheet button { height: 3.2rem; border-radius: 1rem; background: #fff; color: #0a1219; font-weight: 900; font-size: 0.95rem; margin-top: 0.25rem; }
.ds-so__grab { align-self: center; width: 3rem; height: 0.35rem; border-radius: 999px; background: rgb(255 255 255 / 0.4); }
.ds-so__combo { padding: 0.5rem 0.75rem; border-radius: 0.8rem; background: rgb(0 0 0 / 0.25); font-size: 0.85rem !important; }
.ds-so__stop { position: absolute; z-index: 30; inset: 0; display: flex; flex-direction: column; align-items: center; gap: 0.6rem; padding: 4rem 1.5rem 1.75rem; text-align: center; background: #b3261e; color: #fff; animation: dsSoFlash .5s ease-out; }
.ds-so__x { width: 6.5rem; height: 6.5rem; border-radius: 50%; display: grid; place-items: center; font-size: 3.8rem; font-weight: 900; background: rgb(255 255 255 / 0.15); box-shadow: 0 0 0 0.6rem rgb(255 255 255 / 0.08); }
.ds-so__no { font-size: 2.1rem; letter-spacing: 0.02em; }
.ds-so__sound { padding: 0.3rem 0.9rem; border-radius: 999px; background: rgb(0 0 0 / 0.25); font-size: 0.78rem; font-weight: 700; }
.ds-so__why { font-size: 1.25rem; }
.ds-so__stop > span { font-size: 0.92rem; line-height: 1.4; }
.ds-so__rules { width: 100%; padding: 0.8rem 1rem; border-radius: 1rem; background: rgb(0 0 0 / 0.25); text-align: left; font-size: 0.84rem !important; }
.ds-so__stop button { margin-top: auto; width: 100%; height: 3.6rem; border-radius: 1.1rem; background: #fff; color: #b3261e; font-weight: 900; font-size: 1.05rem; }
.ds-so__stop > small { font-size: 0.75rem; opacity: .85; }
@keyframes dsSoUp { from { transform: translateY(40%); opacity: 0; } to { transform: none; opacity: 1; } }
@keyframes dsSoFlash { 0% { background: #ff4b3e; } 100% { background: #b3261e; } }
.ds-so__load { display: flex; flex-direction: column; gap: 0.4rem; padding: 0.85rem 0.9rem; border-radius: 1.1rem; background: rgb(255 255 255 / 0.05); box-shadow: inset 0 0 0 1px rgb(255 255 255 / 0.08); }
.ds-so__lhead { display: flex; align-items: center; gap: 0.45rem; flex-wrap: wrap; }
.ds-so__lhead small { color: var(--sa-muted); font-size: 0.75rem; }
.ds-so__stop-row { display: flex; align-items: center; gap: 0.6rem; font-size: 0.9rem; }
.ds-so__stop-row em { width: 1.6rem; height: 1.6rem; border-radius: 50%; display: grid; place-items: center; background: var(--sa-gold); color: #0a1219; font-style: normal; font-weight: 900; font-size: 0.78rem; flex: none; }
.ds-so__stop-row span { display: flex; flex-direction: column; flex: 1; }
.ds-so__stop-row small { color: var(--sa-muted); font-size: 0.72rem; }
html[data-app-theme="light"] .ds-so__trip, html[data-app-theme="light"] .ds-so__load { background: #fff; box-shadow: inset 0 0 0 1px #e1e7ec; }
html[data-app-theme="light"] .ds-so__trip.is-on { background: #fffaf0; box-shadow: inset 0 0 0 2px #f6be00; }
html[data-app-theme="light"] .ds-so__tick { background: #eef1f4; }
.ds-so__x svg { display: block; }

.ds-sl { display: flex; flex-direction: column; gap: 14px; }
.ds-sl__stats { display: grid; grid-template-columns: repeat(4, minmax(0, 1fr)); gap: 12px; }
.ds-sl__stats span { display: flex; flex-direction: column; gap: 4px; padding: 16px; border-radius: 18px; background: #fff; box-shadow: 0 1px 0 #e3e8ec, 0 12px 32px -18px rgb(14 36 51 / .25); }
.ds-sl__stats b { font-size: 28px; line-height: 1; }
.ds-sl__stats small { color: #6b7b88; font-size: 12.5px; }
.ds-sl__stats .is-bad b { color: #b3261e; }
.ds-sl__stats .is-warn b { color: #8a5a00; }
.ds-sl__head { display: flex; flex-direction: column; gap: 2px; }
.ds-sl__head b { font-size: 16px; }
.ds-sl__head small { color: #6b7b88; font-size: 13px; }
.ds-sl__trips { display: grid; grid-template-columns: repeat(auto-fill, minmax(260px, 1fr)); gap: 10px; }
.ds-sl__trip { display: flex; flex-direction: column; gap: 6px; padding: 12px 14px; border-radius: 14px; box-shadow: inset 0 0 0 1px #e1e7ec; }
.ds-sl__trip > small { color: #4b5b68; font-size: 12.5px; }
.ds-sl__trip .ds-te__link { align-self: flex-start; font-size: 12.5px; }
.ds-sl__tname { display: flex; align-items: center; gap: 6px; }
.ds-sl__tname i { width: 10px; height: 10px; border-radius: 50%; }
.ds-sl__tname small { margin-left: auto; color: #6b7b88; font-size: 12px; }
.ds-sl__bar { height: 8px; border-radius: 999px; background: #eef1f4; overflow: hidden; }
.ds-sl__bar i { display: block; height: 100%; border-radius: 999px; }
.ds-sl__load { display: flex; flex-direction: column; gap: 4px; padding: 8px 10px; border-radius: 10px; background: #f6f8fa; font-size: 13px; }
.ds-sl__load em { display: inline-grid; place-items: center; width: 20px; height: 20px; margin-right: 6px; border-radius: 50%; background: #f6be00; font-style: normal; font-weight: 900; font-size: 11px; }
.ds-sl__load small { color: #6b7b88; font-size: 11.5px; }
.ds-sl__two { display: grid; grid-template-columns: repeat(2, minmax(0, 1fr)); gap: 14px; }
@media (max-width: 1000px) { .ds-sl__two, .ds-sl__stats { grid-template-columns: 1fr 1fr; } }
.ds-sl__bad { display: flex; flex-direction: column; gap: 6px; padding: 10px 12px; border-radius: 12px; background: #fff6f5; box-shadow: inset 0 0 0 1px rgb(229 72 59 / .25); font-size: 13.5px; }
.ds-sl__bad em { margin-left: 6px; padding: 1px 7px; border-radius: 999px; background: #fde7e4; color: #a3241b; font-style: normal; font-weight: 800; font-size: 11.5px; }
.ds-sl__bad em.is-warn { background: #fff1dc; color: #8a5a00; }
.ds-sl__bad small { margin-left: 6px; color: #6b7b88; font-size: 12px; }
.ds-sl__code { font-family: ui-monospace, monospace; font-size: 12.5px; margin-right: 6px; }
.ds-sl__ai { padding: 8px 10px; border-radius: 10px; background: #f6f2ff; box-shadow: inset 0 0 0 1px rgb(139 92 246 / .3); font-size: 13px; }
.ds-sl__ai button, .ds-sl__fix button, .ds-sl__any, .ds-sl__btns button { margin-left: 8px; padding: 5px 10px; border-radius: 9px; background: #6d3fd6; color: #fff; font-weight: 800; font-size: 12.5px; }
.ds-sl__any { align-self: flex-start; margin-left: 0; background: #0e2433; }
.ds-sl__combo { display: flex; align-items: center; gap: 8px; padding: 8px 10px; border-radius: 10px; background: #fff6e5; font-size: 13.5px; }
.ds-sl__combo em { margin-left: auto; font-style: normal; font-weight: 900; color: #8a5a00; }
.ds-sl__combo small { color: #6b7b88; font-size: 12px; }
.ds-sl__aibox { box-shadow: inset 0 0 0 2px rgb(139 92 246 / .35), 0 12px 32px -18px rgb(14 36 51 / .25); }
.ds-sl__sub { display: block; margin: 8px 0 6px; font-size: 14px; }
.ds-sl__fix { display: flex; align-items: center; gap: 8px; padding: 8px 10px; border-radius: 10px; background: #f6f2ff; font-size: 13.5px; margin-bottom: 6px; }
.ds-sl__fix > span { flex: 1; }
.ds-sl__note { display: flex; flex-direction: column; gap: 6px; padding: 10px 12px; border-radius: 12px; background: #f6f2ff; font-size: 13.5px; margin-bottom: 8px; }
.ds-sl__note small { color: #6b7b88; font-size: 12px; }
.ds-sl__btns { display: flex; gap: 6px; }
.ds-sl__btns button:first-child { margin-left: 0; background: #0e2433; }
.ds-sl__log { display: flex; align-items: center; gap: 8px; padding: 6px 0; border-bottom: 1px solid #eef1f4; font-size: 13px; }
.ds-sl__log em { font-style: normal; width: 22px; }
.ds-sl__log span { flex: 1; color: #33424e; }
.ds-sl__log small { color: #6b7b88; font-size: 12px; }
.dark .ds-sl__stats span, .dark .ds-sl__trip { background: rgb(255 255 255 / .05); box-shadow: inset 0 0 0 1px rgb(255 255 255 / .08); }
.dark .ds-sl__bad, .dark .ds-sl__ai, .dark .ds-sl__combo, .dark .ds-sl__fix, .dark .ds-sl__note, .dark .ds-sl__load { background: rgb(255 255 255 / .05); }
.dark .ds-sl__log span { color: inherit; }

/* ===== Parts 59–61: section codes, province and city, box history, unload check, required photos ===== */
.ds-ws__row { grid-template-columns: 11.5rem 1.1fr 0.9fr 1.2fr 2.4fr 2rem; }
.ds-ws__row.has-spots { grid-template-columns: 11.5rem 1fr 0.9fr 1.1fr 2.2fr 1.6fr 2rem; }
.ds-ws__row.is-view { grid-template-columns: 4rem 1.3fr 2fr 6rem 1.6fr; }
.ds-ws__code { grid-template-columns: 2.6rem 1fr 2.4rem; align-items: center; row-gap: 0.25rem; }
.ds-ws__code .ds-ws__badge { width: 2.6rem; height: 2.6rem; white-space: nowrap; overflow: hidden; }
.ds-ws__badge.is-len3 { font-size: 0.9rem !important; }
.ds-ws__badge.is-len4 { font-size: 0.72rem !important; letter-spacing: -0.02em; }
.ds-ws__codein { position: relative; display: block; }
html .ds-ws__code .ds-ws__codein input, html[data-app-theme="light"] .ds-ws__code .ds-ws__codein input { width: 100%; text-align: left; text-transform: uppercase; font-weight: 800; letter-spacing: 0.04em; font-size: 0.95rem !important; color: inherit !important; background: transparent !important; border: 1px solid rgb(127 140 150 / .55) !important; border-radius: 0.5rem; padding: 0.35rem 1.6rem 0.35rem 0.5rem !important; }
.ds-ws__codein svg { position: absolute; right: 0.45rem; top: 50%; width: 0.9rem; height: 0.9rem; transform: translateY(-50%); color: #8796a3; pointer-events: none; }
.ds-ws__code.is-dupe .ds-ws__codein input { border-color: #d64545 !important; }
.ds-ws__codeerr { grid-column: 1 / -1; color: #d64545; font-size: 0.72rem; line-height: 1.25; }
.ds-ws__lk { width: 100%; font-size: 0.68rem; font-weight: 700; color: #8796a3; }
.ds-ws__places { display: flex; flex-direction: column; gap: 0.35rem; }
.ds-ws__addcity { align-self: flex-start; }
.ds-ws__newrow { display: flex; flex-wrap: wrap; align-items: flex-end; gap: 0.75rem; padding: 0.85rem 1rem; border-top: 1px dashed rgb(127 140 150 / .45); }
.ds-ws__newrow > b { align-self: center; font-size: 0.85rem; }
.ds-ws__newrow label { display: flex; flex-direction: column; gap: 0.2rem; }
.ds-ws__newrow label small { font-size: 0.7rem; color: #8796a3; }
.ds-ws__newrow label input { width: 6rem; text-transform: uppercase; font-weight: 800; }
.ds-ws__newrow label input::placeholder, .ds-ws__codein input::placeholder { text-transform: none; font-weight: 400; }
.ds-ws__newrow label.is-name input { width: 16rem; text-transform: none; font-weight: 400; }
.ds-ws__newrow .ds-ws__codeerr { width: 100%; }
.ds-ws__two { grid-template-columns: repeat(auto-fit, minmax(18rem, 1fr)); }
.ds-ws__tryin { display: grid; grid-template-columns: 1fr 1fr; gap: 0.5rem; margin-top: 0.4rem; }
.ds-ws__tryout { display: flex; align-items: center; gap: 0.7rem; margin-top: 0.7rem; padding: 0.6rem; border-radius: 0.8rem; background: rgb(127 140 150 / .1); }
.ds-ws__tryout strong { display: block; font-size: 0.9rem; }
.ds-ws__tryout small { font-size: 0.75rem; color: #8796a3; }
.ds-sx__tile strong.is-len3 { font-size: 2.8rem; }
.ds-sx__tile strong.is-len4 { font-size: 2.2rem; letter-spacing: -0.01em; }
.ds-sx__tile strong { white-space: nowrap; }

/* Part 60: Box history */
.ds-bh { display: flex; flex-direction: column; gap: 0.9rem; }
.ds-bh__find { display: flex; gap: 0.6rem; }
.ds-bh__in { flex: 1; display: flex; align-items: center; gap: 0.5rem; padding: 0 0.8rem; border-radius: 0.75rem; border: 1px solid rgb(127 140 150 / .45); background: rgb(255 255 255 / .03); }
.ds-bh__in input { flex: 1; border: 0 !important; background: transparent !important; box-shadow: none !important; padding: 0.6rem 0 !important; font-size: 0.95rem; }
.ds-bh__scope { margin: -0.4rem 0 0; font-size: 0.8rem; color: #8796a3; }
.ds-bh__empty { display: flex; flex-direction: column; align-items: center; gap: 0.3rem; padding: 2.5rem 1rem; text-align: center; color: #8796a3; border: 1px dashed rgb(127 140 150 / .4); border-radius: 1rem; }
.ds-bh__empty strong { color: inherit; font-size: 1rem; }
.ds-bh__boxes { display: flex; flex-wrap: wrap; align-items: center; gap: 0.4rem; font-size: 0.8rem; }
.ds-bh__boxes button, .ds-bh__filters button { padding: 0.3rem 0.8rem; border-radius: 999px; border: 1px solid rgb(127 140 150 / .45); font-size: 0.8rem; font-weight: 600; }
.ds-bh__boxes button.is-on, .ds-bh__filters button.is-on { background: #0e2433; border-color: #0e2433; color: #fff; }
.dark .ds-bh__boxes button.is-on, .dark .ds-bh__filters button.is-on { background: #f6be00; border-color: #f6be00; color: #0e2433; }
.ds-bh__card { display: flex; align-items: flex-start; gap: 1rem; padding: 1rem 1.2rem; border-radius: 1rem; border: 1px solid rgb(127 140 150 / .3); background: rgb(255 255 255 / .03); }
.ds-bh__card > span { flex: 1; display: flex; flex-direction: column; gap: 0.15rem; }
.ds-bh__card b { font-size: 1.15rem; }
.ds-bh__card small { font-size: 0.82rem; color: #8796a3; }
.ds-bh__card em { font-style: normal; font-size: 0.8rem; font-weight: 700; padding: 0.3rem 0.8rem; border-radius: 999px; background: rgb(127 140 150 / .15); }
.ds-bh__card em.is-ok { background: #e3f6ec; color: #11733f; }
.ds-bh__legs { display: flex; gap: 0; padding: 0.8rem 1rem; border-radius: 1rem; border: 1px solid rgb(127 140 150 / .3); }
.ds-bh__legs > span { flex: 1; display: grid; grid-template-columns: auto 1fr; column-gap: 0.5rem; align-items: center; position: relative; }
.ds-bh__legs i { grid-row: 1 / 3; width: 0.8rem; height: 0.8rem; border-radius: 50%; background: rgb(127 140 150 / .5); }
.ds-bh__legs .is-done i { background: #2fb36b; }
.ds-bh__legs b { font-size: 0.85rem; }
.ds-bh__legs small { font-size: 0.75rem; color: #8796a3; }
.ds-bh__filters { display: flex; flex-wrap: wrap; align-items: center; gap: 0.4rem; }
.ds-bh__filters small { margin-left: auto; font-size: 0.75rem; color: #8796a3; }
.ds-bh__grid { display: grid; grid-template-columns: minmax(0, 1fr) 20rem; gap: 1rem; align-items: start; }
@media (max-width: 1100px) { .ds-bh__grid { grid-template-columns: 1fr; } }
.ds-bh__list { border-radius: 1rem; border: 1px solid rgb(127 140 150 / .3); overflow: hidden; }
.ds-bh__ev { width: 100%; display: grid; grid-template-columns: 4.6rem 2rem minmax(0, 1fr) 11rem 7rem; gap: 0.7rem; align-items: center; padding: 0.6rem 1rem; text-align: left; border-top: 1px solid rgb(127 140 150 / .18); }
.ds-bh__ev:first-child { border-top: 0; }
.ds-bh__ev:hover { background: rgb(127 140 150 / .07); }
.ds-bh__ev.is-sel { background: rgb(246 190 0 / .14); }
.ds-bh__ev.is-old { opacity: 0.75; }
.ds-bh__ev b { display: block; font-size: 0.85rem; }
.ds-bh__ev small { display: block; font-size: 0.75rem; color: #8796a3; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.ds-bh__ic { display: grid; place-items: center; width: 2rem; height: 2rem; border-radius: 50%; background: #e3f6ec; color: #11733f; }
.ds-bh__ev.is-info .ds-bh__ic { background: #e8f0fe; color: #1d4fbf; }
.ds-bh__ev.is-warn .ds-bh__ic { background: #fff3d6; color: #a06a00; }
.ds-bh__ev.is-bad .ds-bh__ic { background: #fdecea; color: #a3241b; }
.ds-bh__dev { font-size: 0.72rem; color: #8796a3; text-align: right; }
.ds-bh__side { position: sticky; top: 5rem; display: flex; flex-direction: column; gap: 0.4rem; padding: 1rem; border-radius: 1rem; border: 1px solid rgb(127 140 150 / .3); }
.ds-bh__side h3 { margin: 0; font-size: 1rem; font-weight: 700; }
.ds-bh__side > small { font-size: 0.78rem; color: #8796a3; }
.ds-bh__side dl { display: grid; grid-template-columns: 5.5rem 1fr; gap: 0.35rem 0.5rem; margin: 0.4rem 0 0; font-size: 0.82rem; }
.ds-bh__side dt { color: #8796a3; }
.ds-bh__side dd { margin: 0; font-weight: 600; }
.ds-bh__photo img { width: 100%; border-radius: 0.7rem; margin-top: 0.5rem; }
.ds-bh__none { padding: 1rem; font-size: 0.85rem; color: #8796a3; }

/* Part 61: Box says different, required photo, photo settings */
.ds-lc__open { width: 100%; margin-top: 0.4rem; padding: 0.6rem; border-radius: 0.9rem; border: 1.5px solid #ef9f27; color: #c77a00; font-weight: 800; font-size: 0.9rem; background: #fffaf0; position: relative; z-index: 1; }
.ds-lc__sent { margin: 0.4rem 0 0; padding: 0.55rem 0.75rem; border-radius: 0.8rem; background: #faeeda; color: #633806; font-size: 0.85rem; font-weight: 700; }
.dark .ds-lc__open { color: #fac775; background: #2a2416; }
.ds-lc { display: flex; flex-direction: column; gap: 0.45rem; margin-top: 0.4rem; padding: 0.8rem; border-radius: 1rem; background: #f1efe8; color: #2c2c2a; }
.ds-lc b { font-size: 0.95rem; }
.ds-lc > small { font-size: 0.78rem; color: #5f5e5a; }
.ds-lc__kinds { display: flex; flex-wrap: wrap; gap: 0.35rem; }
.ds-lc__kinds button { padding: 0.35rem 0.8rem; border-radius: 999px; border: 1px solid #b4b2a9; font-size: 0.8rem; font-weight: 700; color: #444441; background: #fff; }
.ds-lc__kinds button.is-on { background: #faeeda; border-color: #ba7517; color: #633806; }
.ds-lc input { width: 100%; padding: 0.55rem 0.7rem !important; border-radius: 0.6rem !important; border: 1px solid #b4b2a9 !important; background: #fff !important; color: #2c2c2a !important; font-size: 0.9rem !important; }
.ds-lc__two { display: grid; grid-template-columns: 1fr 1fr; gap: 0.4rem; }
.ds-lc__err { color: #a3241b !important; font-weight: 700; }
.ds-lc__hint { font-size: 0.75rem !important; }
.ds-lc__go { background: #ef9f27 !important; color: #412402 !important; }
.ds-lc__cancel { font-size: 0.85rem; font-weight: 700; color: #5f5e5a; padding: 0.3rem; }
.ds-lc__need { margin: 0.4rem 0 0; padding: 0.55rem 0.75rem; border-radius: 0.8rem; background: rgb(246 190 0 / .16); color: #8a6200; font-size: 0.85rem; font-weight: 700; }
.dark .ds-lc__need { color: #fac775; }
.ds-lc__need.is-nag { background: #fdecea; color: #a3241b; animation: ds-lc-shake .35s ease-in-out; }
@keyframes ds-lc-shake { 0%, 100% { transform: translateX(0); } 25% { transform: translateX(-6px); } 75% { transform: translateX(6px); } }
@media (prefers-reduced-motion: reduce) { .ds-lc__need.is-nag { animation: none; } }
.ds-ps__line { display: flex; align-items: center; gap: 1rem; flex-wrap: wrap; }
.ds-ps__line > .ds-ps__row { flex: 1; }
.ds-ps__req { display: flex; align-items: center; gap: 0.4rem; font-size: 0.82rem; font-weight: 600; }
.ds-ps__req.is-off { opacity: 0.45; }
.ds-lcp__row { display: grid; grid-template-columns: 9rem minmax(0, 1fr) minmax(0, 1fr) 6rem 16rem; gap: 0.8rem; align-items: center; padding: 0.7rem 1rem; border-top: 1px solid rgb(127 140 150 / .2); font-size: 0.85rem; }
.ds-lcp__row.is-head { border-top: 0; font-size: 0.72rem; font-weight: 700; color: #8796a3; }
.ds-lcp__row s { color: #8796a3; }
.ds-lcp__row small { display: block; font-size: 0.75rem; color: #8796a3; }
.ds-lcp__acts { display: flex; gap: 0.4rem; justify-content: flex-end; }
.ds-lcp__tabs { display: flex; gap: 0.4rem; margin-bottom: 0.6rem; }
.ds-lcp__tabs button { padding: 0.3rem 0.8rem; border-radius: 999px; border: 1px solid rgb(127 140 150 / .45); font-size: 0.8rem; font-weight: 600; }
.ds-lcp__tabs button.is-on { background: #0e2433; border-color: #0e2433; color: #fff; }

/* ===== Parts 62–63: voice, Sort to trips camera tools, route colour, sets ===== */
.ds-vm { display: grid; place-items: center; width: 2.4rem; height: 2.4rem; flex: none; border-radius: 50%; background: rgb(29 158 117 / .9); color: #fff; font-size: 1rem; box-shadow: inset 0 0 0 1px rgb(255 255 255 / .15); }
.ds-vm.is-off { background: rgb(120 130 140 / .55); }
.ds-vo { display: flex; flex-direction: column; gap: 1rem; }
.ds-vo__grid { display: grid; grid-template-columns: minmax(0, 1.25fr) minmax(0, 1fr); gap: 1rem; align-items: start; }
@media (max-width: 1100px) { .ds-vo__grid { grid-template-columns: 1fr; } }
.ds-vo__col { display: flex; flex-direction: column; gap: 1rem; }
.ds-vo__card { padding: 1rem 1.1rem; }
.ds-vo__card h3 { margin: 0 0 0.4rem; font-size: 0.95rem; font-weight: 700; }
.ds-vo__row { display: flex; align-items: center; gap: 0.7rem; padding: 0.55rem 0; border-top: 1px solid rgb(127 140 150 / .18); font-size: 0.88rem; }
.ds-vo__row:first-of-type { border-top: 0; }
.ds-vo__t { flex: 1; min-width: 0; }
.ds-vo__t small { display: block; font-size: 0.75rem; color: #8796a3; }
.ds-vo__row em { font-size: 0.8rem; color: #8796a3; white-space: nowrap; }
.ds-vo__play { flex: none; padding: 0.25rem 0.6rem; border-radius: 0.5rem; border: 1px solid rgb(127 140 150 / .45); font-size: 0.75rem; font-weight: 700; white-space: nowrap; }
.ds-vo__sw { position: relative; flex: none; width: 2.3rem; height: 1.35rem; }
.ds-vo__sw input { position: absolute; opacity: 0; inset: 0; margin: 0; cursor: pointer; z-index: 1; }
.ds-vo__sw span { position: absolute; inset: 0; border-radius: 999px; background: rgb(127 140 150 / .45); transition: background .15s; }
.ds-vo__sw span::after { content: ""; position: absolute; top: 2px; left: 2px; width: calc(1.35rem - 4px); height: calc(1.35rem - 4px); border-radius: 50%; background: #fff; transition: transform .15s; }
.ds-vo__sw input:checked + span { background: #1d9e75; }
.ds-vo__sw input:checked + span::after { transform: translateX(0.95rem); }
.ds-vo__sw input:focus-visible + span { outline: 2px solid #f6be00; outline-offset: 2px; }
.ds-vo__seg { display: flex; flex: none; border: 1px solid rgb(127 140 150 / .45); border-radius: 0.5rem; overflow: hidden; }
.ds-vo__seg button { padding: 0.25rem 0.65rem; font-size: 0.78rem; font-weight: 600; color: #8796a3; }
.ds-vo__seg button.is-on { background: #0e2433; color: #fff; }
.dark .ds-vo__seg button.is-on { background: #f6be00; color: #0e2433; }
.ds-vo__row input[type=range] { width: 9rem; accent-color: #1d9e75; }
.ds-vo__who p { margin: 0 0 0.4rem; font-size: 0.85rem; }
.ds-so__tools { position: absolute; z-index: 7; right: 0.75rem; top: 9.2rem; display: flex; flex-direction: column; gap: 0.5rem; }
.ds-so__tools button { width: 2.6rem; height: 2.6rem; border-radius: 50%; background: rgb(0 0 0 / .5); color: #fff; font-size: 0.95rem; font-weight: 800; box-shadow: inset 0 0 0 1px rgb(255 255 255 / .2); }
.ds-so__tools button.is-on { background: #f6be00; color: #0e2433; }
.ds-so__aim { position: absolute; z-index: 6; left: 0; right: 0; top: calc(50% + 4.4rem); margin: 0; text-align: center; font-size: 0.78rem; font-weight: 700; color: #fff; text-shadow: 0 1px 3px rgb(0 0 0 / .7); }
.ds-so__sheet.is-ok { background: var(--c, #1f7a4a); top: 42%; justify-content: center; text-align: center; border-radius: 1.75rem 1.75rem 0 0; animation: dsSoBig 1.5s ease-in-out both; }
/* the route colour fills the screen for a moment, then slides down so the camera shows again for the next box */
@keyframes dsSoBig { 0%, 60% { top: 7.6rem; } 100% { top: 42%; } }
@media (prefers-reduced-motion: reduce) { .ds-so__sheet.is-ok { animation: none; } }
.ds-so__sheet.is-ok .ds-so__grab { align-self: center; }
.ds-so__take { font-size: 0.85rem !important; opacity: .9; }
.ds-so__route { font-size: clamp(2.4rem, 12vw, 3.6rem) !important; font-weight: 900; letter-spacing: 0.01em; line-height: 1 !important; text-transform: uppercase; }
.ds-so__set { display: flex; flex-direction: column; gap: 0.2rem; padding: 0.65rem 0.8rem; border-radius: 0.9rem; background: #f1efe8; color: #2c2c2a; text-align: left; }
.ds-so__set > b { font-size: 0.92rem; }
.ds-so__set > small { font-size: 0.78rem; color: #5f5e5a; }
.ds-so__set.is-done { background: #e1f5ee; color: #085041; }
.ds-so__dots { display: flex; gap: 0.3rem; margin-top: 0.3rem; }
.ds-so__dots i { flex: 1; padding: 0.3rem 0; border-radius: 0.5rem; border: 1px dashed #b4b2a9; text-align: center; font-style: normal; font-size: 0.72rem; font-weight: 700; color: #5f5e5a; }
.ds-so__dots i.is-ok { border: 0; background: #1d9e75; color: #fff; }
.ds-so__dots i.is-now { border: 0; background: #185fa5; color: #fff; }
.ds-so__sets { display: flex; flex-direction: column; gap: 0.4rem; padding: 0.85rem 1rem; margin-bottom: 0.8rem; border-radius: 1rem; background: #faeeda; color: #633806; }
.ds-so__sets > b { font-size: 1rem; }
.ds-so__sets > small { font-size: 0.8rem; }
.ds-so__sets > span { display: flex; flex-direction: column; padding: 0.5rem 0.65rem; border-radius: 0.7rem; background: rgb(255 255 255 / .6); }
.ds-so__sets strong { font-size: 0.85rem; }
.ds-so__sets span small { font-size: 0.75rem; color: #854f0b; }

/* ===== Part 50: light theme of the Scan app and Driver app (generated by tools/lighttheme.py, do not edit by hand) ===== */
html[data-app-theme="light"] .ds-sa { background: radial-gradient(120% 70% at 0% 0%, #ffffff 0%, #eef2f5 60%); color-scheme: light; --sa-ok: #17a673; --sa-bad: #c8372b; --sa-wet: #2f6fb0; --sa-warn: #b26b00; }
html[data-app-theme="light"] .ds-result { background: #ffffff; box-shadow: 0 1px 2px rgb(14 36 51 / 0.06), 0 0 0 1px rgb(14 36 51 / 0.05); }
html[data-app-theme="light"] .dark .ds-result { background: #ffffff; }
html[data-app-theme="light"] .ds-result__icon { color: var(--ds-tone); }
html[data-app-theme="light"] .ds-result__eyebrow { color: var(--ds-tone); }
html[data-app-theme="light"] .ds-result__invoice { color: var(--ds-navy); }
html[data-app-theme="light"] .dark .ds-result__invoice { color: #0e2433; }
html[data-app-theme="light"] .ds-result__message { color: var(--ds-navy); }
html[data-app-theme="light"] .dark .ds-result__message { color: #0e2433; }
html[data-app-theme="light"] .ds-result__chip { background: var(--ds-navy); color: var(--ds-signal); }
html[data-app-theme="light"] .ds-result__grid { border-top: 1px dashed rgb(14 36 51 / 0.15); }
html[data-app-theme="light"] .ds-result__grid dt { color: var(--ds-steel); }
html[data-app-theme="light"] .ds-result__grid dd { color: rgb(14 36 51 / 0.18); }
html[data-app-theme="light"] .dark .ds-result__grid dd { color: rgb(14 36 51 / 0.18); }
html[data-app-theme="light"] .ds-driver { color: var(--ds-navy); }
html[data-app-theme="light"] .dark .ds-driver { color: #0e2433; }
html[data-app-theme="light"] .ds-driver__muted { color: #5b6e7c; }
html[data-app-theme="light"] .ds-driver__soft { color: var(--ds-steel); }
html[data-app-theme="light"] .ds-driver__trip { background: var(--ds-navy); color: #0e2433; }
html[data-app-theme="light"] .ds-driver__trip .ds-driver__soft { color: #5b6e7c; }
html[data-app-theme="light"] .ds-driver__pill { background: var(--ds-signal); color: var(--ds-navy); }
html[data-app-theme="light"] .ds-driver__progress-head { color: #5b6e7c; }
html[data-app-theme="light"] .ds-driver__progress-head strong { color: #0e2433; }
html[data-app-theme="light"] .ds-driver__left { color: var(--ds-signal); }
html[data-app-theme="light"] .ds-driver__warn { color: #a30000; }
html[data-app-theme="light"] .ds-driver__trip--done { background: var(--ds-ok); }
html[data-app-theme="light"] .ds-driver__done-sub { color: #0e2433; }
html[data-app-theme="light"] .ds-driver__card { background: #ffffff; box-shadow: 0 0 0 1px rgb(14 36 51 / 0.06); }
html[data-app-theme="light"] .dark .ds-driver__card { background: #ffffff; }
html[data-app-theme="light"] .ds-driver__action { background: #ffffff; color: var(--ds-navy); box-shadow: inset 0 0 0 1.5px #d5dde3; }
html[data-app-theme="light"] .ds-driver__action--primary { background: var(--ds-signal); box-shadow: none; }
html[data-app-theme="light"] .ds-driver__action:focus-visible { outline: 3px solid var(--ds-navy); }
html[data-app-theme="light"] .ds-driver__count { background: var(--ds-signal); color: var(--ds-navy); }
html[data-app-theme="light"] .ds-stop { background: #ffffff; box-shadow: 0 0 0 1px rgb(14 36 51 / 0.06); }
html[data-app-theme="light"] .dark .ds-stop { background: #ffffff; }
html[data-app-theme="light"] .ds-stop--priority { background: #fff8db; box-shadow: inset 0 0 0 1.5px var(--ds-signal); }
html[data-app-theme="light"] .ds-stop--problem { box-shadow: inset 0 0 0 1.5px #f2c4c4; }
html[data-app-theme="light"] .ds-stop--soft { background: var(--ds-deck); box-shadow: none; }
html[data-app-theme="light"] .dark .ds-stop--priority, html[data-app-theme="light"] .dark .ds-stop--soft { background: #ffffff; }
html[data-app-theme="light"] .ds-stop__label { color: #b02e2e; }
html[data-app-theme="light"] .ds-stop__address, html[data-app-theme="light"] .ds-stop__remark { color: #5b6e7c; }
html[data-app-theme="light"] .dark .ds-stop__address, html[data-app-theme="light"] .dark .ds-stop__remark { color: #5b6e7c; }
html[data-app-theme="light"] .ds-stop__count { color: #2f6f9f; }
html[data-app-theme="light"] .ds-stop__call { background: var(--ds-navy); color: #0e2433; }
html[data-app-theme="light"] .ds-driver__areas { background: #ffffff; box-shadow: 0 0 0 1px rgb(14 36 51 / 0.06); }
html[data-app-theme="light"] .dark .ds-driver__areas { background: #ffffff; }
html[data-app-theme="light"] .ds-driver__area + .ds-driver__area { border-top: 1px solid #e8edf1; }
html[data-app-theme="light"] .ds-driver__area-name span, html[data-app-theme="light"] .ds-driver__area-count span { color: var(--ds-steel); }
html[data-app-theme="light"] .ds-driver__chev { color: var(--ds-steel); }
html[data-app-theme="light"] .ds-driver__list { background: #ffffff; box-shadow: 0 0 0 1px rgb(14 36 51 / 0.06); }
html[data-app-theme="light"] .dark .ds-driver__list { background: #ffffff; }
html[data-app-theme="light"] .ds-driver__done-row + .ds-driver__done-row { border-top: 1px solid #e8edf1; }
html[data-app-theme="light"] .ds-driver__nophoto { background: #e4e9ed; color: var(--ds-steel); }
html[data-app-theme="light"] .ds-driver__done-text span, html[data-app-theme="light"] .ds-driver__done-when span:last-child { color: var(--ds-steel); }
html[data-app-theme="light"] .ds-driver__ok { color: var(--ds-ok); }
html[data-app-theme="light"] .ds-driver__empty { border: 2px dashed #c9d3da; }
html[data-app-theme="light"] .ds-driver__empty p { color: #5b6e7c; }
html[data-app-theme="light"] .dark .ds-driver__empty p { color: #5b6e7c; }
html[data-app-theme="light"] .ds-driver__empty-icon { background: var(--ds-navy); color: var(--ds-signal); }
html[data-app-theme="light"] .ds-driver__undo > span { color: var(--ds-steel); }
html[data-app-theme="light"] .ds-driver__locked { color: var(--ds-steel); }
html[data-app-theme="light"] .ds-sa { --sa-text: #0e2433; --sa-muted: #5b6e7c; --sa-line: rgb(14 36 51 / 0.12); --sa-glass: #ffffff; --sa-gold: #f6be00; --sa-ok: #34c38f; --sa-bad: #ff6b5e; --sa-wet: #5aa8ff; --sa-warn: #f0a93b; color: var(--sa-text); background: radial-gradient(120% 70% at 0% 0%, #ffffff 0%, #ffffff 55%); }
html[data-app-theme="light"] .ds-sa__hello small { color: var(--sa-muted); }
html[data-app-theme="light"] .ds-sa__avatar { color: #0a1219; background: linear-gradient(135deg, #f6be00, #e08a00); }
html[data-app-theme="light"] .ds-sa__today { background: var(--sa-glass); box-shadow: inset 0 0 0 1px var(--sa-line); }
html[data-app-theme="light"] .ds-sa__today dt { color: var(--sa-muted); }
html[data-app-theme="light"] .ds-sa .is-bad { color: #c8372b; }
html[data-app-theme="light"] .ds-sa__ring circle { fill: none; }
html[data-app-theme="light"] .ds-sa__ring .is-track { stroke: rgb(14 36 51 / 0.13); }
html[data-app-theme="light"] .ds-sa__ring .is-fill { stroke: var(--sa-gold); }
html[data-app-theme="light"] .ds-sa__ring .is-fill.is-ok { stroke: var(--sa-ok); }
html[data-app-theme="light"] .ds-sa__ring > span small { color: var(--sa-muted); }
html[data-app-theme="light"] .ds-sa__ring.is-big i { background: rgb(52 195 143 / 0.14); color: var(--sa-ok); }
html[data-app-theme="light"] .ds-sa__label { color: var(--sa-muted); }
html[data-app-theme="light"] .ds-sa__list { background: var(--sa-glass); box-shadow: inset 0 0 0 1px var(--sa-line); }
html[data-app-theme="light"] .ds-sa__row { color: inherit; }
html[data-app-theme="light"] .ds-sa__row + .ds-sa__row { box-shadow: inset 0 1px 0 var(--sa-line); }
html[data-app-theme="light"] .ds-sa__row:active { background: #ffffff; }
html[data-app-theme="light"] .ds-sa__chip { color: var(--sa-gold); background: rgb(246 190 0 / 0.1); box-shadow: inset 0 0 0 1px rgb(246 190 0 / 0.18); }
html[data-app-theme="light"] .ds-sa__rowtext small { color: var(--sa-muted); }
html[data-app-theme="light"] .ds-sa__chev { color: #5b6e7c; }
html[data-app-theme="light"] .ds-sa__foot { color: var(--sa-muted); }
html[data-app-theme="light"] .ds-sa__online i { background: var(--sa-ok); box-shadow: 0 0 0 4px rgb(52 195 143 / 0.18); }
html[data-app-theme="light"] .ds-sa__footlinks button { color: var(--sa-muted); }
html[data-app-theme="light"] .ds-sa__note { background: #ffffff; color: #5b6e7c; }
html[data-app-theme="light"] .ds-sa__pill { background: #ffffff; color: inherit; }
html[data-app-theme="light"] .ds-sa__title small { color: var(--sa-muted); }
html[data-app-theme="light"] .ds-sa__choice { color: inherit; background: var(--sa-glass); box-shadow: inset 0 0 0 1px var(--sa-line); }
html[data-app-theme="light"] .ds-sa__choicetext small { color: var(--sa-muted); }
html[data-app-theme="light"] .ds-sa__choicetext .is-num { color: #5b6e7c; }
html[data-app-theme="light"] .ds-sa__back { background: rgb(14 36 51 / 0.35); color: var(--sa-text); }
html[data-app-theme="light"] .ds-sa__count small { color: #5b6e7c; }
html[data-app-theme="light"] .ds-sa__sheet { background: rgb(255 255 255 / 0.98); box-shadow: 0 -20px 50px rgb(14 36 51 / 0.18), inset 0 1px 0 rgb(14 36 51 / 0.13); }
html[data-app-theme="light"] .ds-sa__sheet.is-bad { background: rgb(255 255 255 / 0.98); box-shadow: 0 -20px 50px rgb(14 36 51 / 0.18), inset 0 1px 0 rgb(255 107 94 / 0.25); }
html[data-app-theme="light"] .ds-sa__sheet.is-warn { background: rgb(255 255 255 / 0.98); }
html[data-app-theme="light"] .ds-sa__grab { background: rgb(14 36 51 / 0.35); }
html[data-app-theme="light"] .ds-sa__hit small { color: #10935f; }
html[data-app-theme="light"] .ds-sa__sheet.is-bad .ds-sa__hit small { color: #a30f00; }
html[data-app-theme="light"] .ds-sa__sheet.is-warn .ds-sa__hit small { color: #a36200; }
html[data-app-theme="light"] .ds-sa__hit em { background: #ffffff; color: #5b6e7c; }
html[data-app-theme="light"] .ds-sa__mark.is-ok { background: var(--sa-ok); color: #0a1219; }
html[data-app-theme="light"] .ds-sa__mark.is-bad { background: var(--sa-bad); color: #ffffff; }
html[data-app-theme="light"] .ds-sa__mark.is-warn { background: var(--sa-warn); color: #0a1219; }
html[data-app-theme="light"] .ds-sa__msg { color: #5b6e7c; }
html[data-app-theme="light"] .ds-sa__who { background: #ffffff; }
html[data-app-theme="light"] .ds-sa__who > span:first-child { background: rgb(14 36 51 / 0.35); }
html[data-app-theme="light"] .ds-sa__who small { color: var(--sa-muted); }
html[data-app-theme="light"] .ds-sa__seg { background: #ffffff; }
html[data-app-theme="light"] .ds-sa__segthumb { background: var(--sa-ok); }
html[data-app-theme="light"] .ds-sa__segthumb.is-damaged { background: var(--sa-bad); }
html[data-app-theme="light"] .ds-sa__segthumb.is-wet { background: var(--sa-wet); }
html[data-app-theme="light"] .ds-sa__segthumb.is-open { background: var(--sa-warn); }
html[data-app-theme="light"] .ds-sa__seg button { color: #5b6e7c; }
html[data-app-theme="light"] .ds-sa__seg button.is-on { color: #0a1219; }
html[data-app-theme="light"] .ds-sa__seg i.is-good { background: var(--sa-ok); }
html[data-app-theme="light"] .ds-sa__seg i.is-damaged { background: var(--sa-bad); }
html[data-app-theme="light"] .ds-sa__seg i.is-wet { background: var(--sa-wet); }
html[data-app-theme="light"] .ds-sa__seg i.is-open { background: var(--sa-warn); }
html[data-app-theme="light"] .ds-sa__seg button.is-on i { background: #ffffff; }
html[data-app-theme="light"] .ds-sa__note-in { border: 0; background: #ffffff; color: var(--sa-text); box-shadow: inset 0 0 0 1px rgb(14 36 51 / 0.13); }
html[data-app-theme="light"] .ds-sa__addphoto { background: #ffffff; box-shadow: inset 0 0 0 1px rgb(14 36 51 / 0.16); color: var(--sa-text); }
html[data-app-theme="light"] .ds-sa__err { color: #a30f00; }
html[data-app-theme="light"] .ds-sa__primary { background: var(--sa-gold); color: #0a1219; }
html[data-app-theme="light"] .ds-sa__secondary { background: #ffffff; color: var(--sa-text); }
html[data-app-theme="light"] .ds-sa__done > p { color: var(--sa-muted); }
html[data-app-theme="light"] .ds-sa__totals { background: var(--sa-glass); box-shadow: inset 0 0 0 1px var(--sa-line); }
html[data-app-theme="light"] .ds-sa__totals span + span { box-shadow: inset 1px 0 0 var(--sa-line); }
html[data-app-theme="light"] .ds-sa__totals small { color: var(--sa-muted); }
html[data-app-theme="light"] .ds-sa__waiting { color: var(--sa-gold); background: rgb(246 190 0 / 0.12); }
html[data-app-theme="light"] .ds-sa__waiting.is-none { color: var(--sa-muted); background: #ffffff; }
html[data-app-theme="light"] .ds-sa__choice.is-finished .ds-sa__ring .is-fill { stroke: var(--sa-ok); }
html[data-app-theme="light"] .ds-sa__more { color: var(--sa-muted); }
html[data-app-theme="light"] .ds-sa__avatar.is-green { background: linear-gradient(135deg, #34c38f, #1f9a6c); }
html[data-app-theme="light"] .ds-sa__ring .is-fill.is-green { stroke: var(--sa-ok); }
html[data-app-theme="light"] .ds-sa__today dd.is-ok { color: #10935f; }
html[data-app-theme="light"] .ds-sa__today dd.is-warn { color: var(--sa-warn); }
html[data-app-theme="light"] .ds-dr__scanbtn { box-shadow: 0 14px 34px rgb(246 190 0 / 0.22); }
html[data-app-theme="light"] .ds-dr__labelrow button { color: var(--sa-gold); }
html[data-app-theme="light"] .ds-sa__list.is-warn { box-shadow: inset 0 0 0 1px rgb(240 169 59 / 0.35); }
html[data-app-theme="light"] .ds-sa__list.is-warn .ds-sa__rowtext strong { color: #a36200; }
html[data-app-theme="light"] .ds-dr__undo { background: rgb(14 36 51 / 0.35); color: var(--sa-text); }
html[data-app-theme="light"] .ds-dr__office { color: var(--sa-muted); }
html[data-app-theme="light"] .ds-dr__crew { background: #ffffff; color: #5b6e7c; }
html[data-app-theme="light"] .ds-dr__crew i { background: rgb(14 36 51 / 0.35); color: var(--sa-text); }
html[data-app-theme="light"] .ds-dr__celebrate p { color: var(--sa-muted); }
html[data-app-theme="light"] .ds-sa__empty { background: var(--sa-glass); box-shadow: inset 0 0 0 1px var(--sa-line); }
html[data-app-theme="light"] .ds-sa__empty-icon { background: rgb(246 190 0 / 0.1); color: var(--sa-gold); }
html[data-app-theme="light"] .ds-sa__empty p { color: var(--sa-muted); }
html[data-app-theme="light"] .ds-dr__scanmini { background: var(--sa-gold); color: #0a1219; }
html[data-app-theme="light"] .ds-dr__search { background: #ffffff; box-shadow: inset 0 0 0 1px var(--sa-line); color: var(--sa-muted); }
html[data-app-theme="light"] .ds-dr__search input { border: 0; outline: 0; background: transparent; color: var(--sa-text); }
html[data-app-theme="light"] .ds-sa__segthumb.is-light { background: var(--sa-text); }
html[data-app-theme="light"] .ds-dr__card { background: var(--sa-glass); box-shadow: inset 0 0 0 1px var(--sa-line); }
html[data-app-theme="light"] .ds-dr__cardmain { color: inherit; }
html[data-app-theme="light"] .ds-dr__cardtop em { color: #5b6e7c; background: #ffffff; }
html[data-app-theme="light"] .ds-dr__cardtop em.is-ok { color: #10935f; background: rgb(52 195 143 / 0.14); }
html[data-app-theme="light"] .ds-dr__cardtop em.is-warn { color: #a36200; background: rgb(240 169 59 / 0.14); }
html[data-app-theme="light"] .ds-dr__cardmain small { color: var(--sa-muted); }
html[data-app-theme="light"] .ds-dr__call { background: rgb(52 195 143 / 0.14); color: var(--sa-ok); }
html[data-app-theme="light"] .ds-dr__toast { background: rgb(255 255 255 / 0.96); box-shadow: 0 16px 40px rgb(14 36 51 / 0.18), inset 0 0 0 1px rgb(52 195 143 / 0.4); }
html[data-app-theme="light"] .ds-dr__toast small { color: #1b885a; }
html[data-app-theme="light"] .ds-dr__toast button { background: rgb(14 36 51 / 0.35); color: var(--sa-text); }
html[data-app-theme="light"] .ds-dr__toast circle { fill: none; }
html[data-app-theme="light"] .ds-dr__toast .is-track { stroke: rgb(14 36 51 / 0.18); }
html[data-app-theme="light"] .ds-dr__toast .is-fill { stroke: var(--sa-gold); }
html[data-app-theme="light"] .ds-dr__ontruck { background: rgb(52 195 143 / 0.14); color: #10935f; }
html[data-app-theme="light"] .ds-dr__tags strong { color: #5b6e7c; }
html[data-app-theme="light"] .ds-dr__tags em { background: #ffffff; color: #5b6e7c; }
html[data-app-theme="light"] .ds-dr__receiver span { color: #5b6e7c; }
html[data-app-theme="light"] .ds-dr__two a { background: #ffffff; color: var(--sa-text); }
html[data-app-theme="light"] .ds-dr__meta { color: var(--sa-muted); }
html[data-app-theme="light"] .ds-dr__prev { color: #a36200; }
html[data-app-theme="light"] .ds-sa__primary.is-green { background: var(--sa-ok); }
html[data-app-theme="light"] .ds-sa__primary.is-amber { background: var(--sa-warn); }
html[data-app-theme="light"] .ds-sa__primary.is-off { background: rgb(14 36 51 / 0.35); color: var(--sa-muted); }
html[data-app-theme="light"] .ds-dr__link { color: var(--sa-muted); }
html[data-app-theme="light"] .ds-dr__sheethead small { color: var(--sa-muted); }
html[data-app-theme="light"] .ds-dr__sheethead.is-warn small { color: #845c1f; }
html[data-app-theme="light"] .ds-dr__sheethead > span { color: #5b6e7c; }
html[data-app-theme="light"] .ds-dr__proof b { background: rgb(255 255 255 / 0.90); }
html[data-app-theme="light"] .ds-dr__proof button { background: rgb(255 255 255 / 0.90); color: #0e2433; }
html[data-app-theme="light"] .ds-dr__proof em { background: rgb(255 255 255 / 0.90); color: #0e2433; }
html[data-app-theme="light"] .ds-dr__other { background: rgb(255 196 61 / 0.14); box-shadow: inset 0 0 0 1px rgb(255 196 61 / 0.45); }
html[data-app-theme="light"] .ds-dr__other b { color: #a36c00; }
html[data-app-theme="light"] .ds-dr__other small { color: var(--sa-text); }
html[data-app-theme="light"] .ds-dr__other button { background: #ffc43d; color: #0a1219; }
html[data-app-theme="light"] .ds-dr__other button.is-x { background: rgb(14 36 51 / 0.35); color: #0e2433; }
html[data-app-theme="light"] .ds-dr__add { background: #ffffff; box-shadow: inset 0 0 0 1.5px rgb(14 36 51 / 0.18); color: var(--sa-text); }
html[data-app-theme="light"] .ds-dr__chips button { background: #ffffff; color: var(--sa-text); }
html[data-app-theme="light"] .ds-dr__chips button.is-on { background: var(--sa-warn); color: #0a1219; }
html[data-app-theme="light"] .ds-sa__sheet.is-warn .ds-sa__note-in { background: #ffffff; }
html[data-app-theme="light"] .ds-dr__risk { background: rgb(240 169 59 / 0.14); box-shadow: inset 0 0 0 1px rgb(240 169 59 / 0.4); color: #a36200; }
html[data-app-theme="light"] .ds-dr__risk b { color: #a36200; }
html[data-app-theme="light"] .ds-dr__voice { background: rgb(108 85 217 / 0.16); }
html[data-app-theme="light"] .ds-dr__voice button { background: #8b78ff; color: #ffffff; }
html[data-app-theme="light"] .ds-dr__voice button.is-on { background: #ff6b5e; }
html[data-app-theme="light"] .ds-dr__voice small { color: #1700a3; }
html[data-app-theme="light"] .ds-sa__aiflag { background: rgb(108 85 217 / 0.2); box-shadow: inset 0 0 0 1px rgb(139 120 255 / 0.5); color: #0e2433; }
html[data-app-theme="light"] .ds-sa__aiflag small { color: #1700a3; }
html[data-app-theme="light"] .ds-sa__aiflag button { background: #ff6b5e; color: #ffffff; }
html[data-app-theme="light"] .ds-sa__aiflag button.is-plain { background: rgb(14 36 51 / 0.35); }
html[data-app-theme="light"] .ds-sa__aibadge { background: #8b78ff; color: #ffffff; }
html[data-app-theme="light"] .ds-ld__next { background: #eef4fb; box-shadow: inset 0 0 0 1px #c8dcf2; color: #0e2433; }
html[data-app-theme="light"] .ds-ld__next small { color: #1f5f9e; }
html[data-app-theme="light"] .ds-ld__next small b { background: #1f5f9e; color: #ffffff; }
html[data-app-theme="light"] .ds-ld__next small b.is-middle { background: #4b3aa8; }
html[data-app-theme="light"] .ds-ld__next small b.is-back { background: #8a5a00; }
html[data-app-theme="light"] .ds-ld__next.is-dark { background: rgb(255 255 255 / 0.90); box-shadow: inset 0 0 0 1px rgb(140 196 255 / .35); color: #0e2433; }
html[data-app-theme="light"] .ds-ld__next.is-dark small { color: #004fa3; }
html[data-app-theme="light"] .ds-ld__early { background: #fff1d6; color: #7a5200; }
html[data-app-theme="light"] .ds-ld__kicker { color: #a36200; }
html[data-app-theme="light"] .ds-ld__spot { background: rgb(140 196 255 / .14); color: #004fa3; }
html[data-app-theme="light"] .ds-ld__spot span { color: #5b6e7c; }
html[data-app-theme="light"] .ds-ld__spot.is-middle { background: rgb(176 160 255 / .14); color: #1b00a3; }
html[data-app-theme="light"] .ds-ld__spot.is-back { background: rgb(240 169 59 / .14); color: #a36200; }
html[data-app-theme="light"] .ds-nav__next { background: rgb(246 190 0 / .1); box-shadow: inset 0 0 0 1px rgb(246 190 0 / .35); }
html[data-app-theme="light"] .ds-nav__next small { color: #a37a00; }
html[data-app-theme="light"] .ds-nav__next em { color: #5b6e7c; }
html[data-app-theme="light"] .ds-nav__next button { background: var(--sa-gold, #f6be00); color: #0a1219; }
html[data-app-theme="light"] .ds-nav__no { background: rgb(14 36 51 / 0.35); }
html[data-app-theme="light"] .ds-nav__no.is-next { background: #f6be00; color: #0a1219; }
html[data-app-theme="light"] .ds-nav__no.is-prio { box-shadow: 0 0 0 2px #d9534a; }
html[data-app-theme="light"] .ds-nav__go { background: rgb(140 196 255 / .14); color: #004fa3; }
html[data-app-theme="light"] .ds-nav__hint { color: #5b6e7c; }
html[data-app-theme="light"] .ds-nav__hint button { color: #004fa3; }
html[data-app-theme="light"] .ds-nav__veil { background: rgb(14 36 51 / 0.35); }
html[data-app-theme="light"] .ds-nav__sheet { background: #ffffff; color: #0e2433; }
html[data-app-theme="light"] .ds-nav__sheet > small { color: #5b6e7c; }
html[data-app-theme="light"] .ds-nav__addr { color: #5b6e7c; }
html[data-app-theme="light"] .ds-nav__chips em { background: rgb(14 36 51 / 0.35); }
html[data-app-theme="light"] .ds-nav__app { background: #ffffff; color: #0e2433; }
html[data-app-theme="light"] .ds-nav__app small { color: #5b6e7c; }
html[data-app-theme="light"] .ds-nav__app .is-waze { background: #33ccff; color: #0a1219; }
html[data-app-theme="light"] .ds-nav__app .is-google { background: #ffffff; color: #1a73e8; }
html[data-app-theme="light"] .ds-nav__app .is-apple { background: #e9eef2; color: #0e2433; }
html[data-app-theme="light"] .ds-nav__remember { color: #5b6e7c; }
html[data-app-theme="light"] .ds-nav__soft { background: rgb(140 196 255 / .12); color: #004fa3; }
html[data-app-theme="light"] .ds-nav__soft.is-warn { background: rgb(240 169 59 / .14); color: #a36200; }
html[data-app-theme="light"] .ds-nav__back { background: rgb(52 195 143 / .1); box-shadow: inset 0 0 0 1px rgb(52 195 143 / .4); }
html[data-app-theme="light"] .ds-nav__back small { color: #099b63; }
html[data-app-theme="light"] .ds-nav__back > span { color: #5b6e7c; }
html[data-app-theme="light"] .ds-nav__link { color: #5b6e7c; }
html[data-app-theme="light"] .ds-trk__ask { background: rgb(140 196 255 / .07); box-shadow: inset 0 0 0 1px rgb(140 196 255 / .25); }
html[data-app-theme="light"] .ds-trk__pin { background: rgb(140 196 255 / .14); }
html[data-app-theme="light"] .ds-trk__ask p { color: #5b6e7c; }
html[data-app-theme="light"] .ds-trk__ask li { background: #ffffff; }
html[data-app-theme="light"] .ds-trk__ask li b { color: #099b63; }
html[data-app-theme="light"] .ds-trk__ask li i { color: #004fa3; }
html[data-app-theme="light"] .ds-trk__ask small { color: #5b6e7c; }
html[data-app-theme="light"] .ds-sa__help { color: var(--sa-gold); background: rgb(246 190 0 / 0.12); box-shadow: inset 0 0 0 1px rgb(246 190 0 / 0.35); }
html[data-app-theme="light"] .ds-fd__home { background: var(--sa-glass); box-shadow: inset 0 0 0 1px var(--sa-line); color: var(--sa-text); }
html[data-app-theme="light"] .ds-fd__home > span:first-child { background: rgb(246 190 0 / .14); }
html[data-app-theme="light"] .ds-fd__home small { color: var(--sa-muted); }
html[data-app-theme="light"] .ds-fd__top small { color: var(--sa-muted); }
html[data-app-theme="light"] .ds-fd__back { background: #ffffff; color: var(--sa-text); }
html[data-app-theme="light"] .ds-fd__dots i { background: rgb(14 36 51 / 0.35); }
html[data-app-theme="light"] .ds-fd__dots i.is-done { background: var(--sa-ok); }
html[data-app-theme="light"] .ds-fd__dots i.is-on { background: var(--sa-gold); }
html[data-app-theme="light"] .ds-fd__cash { background: rgb(52 195 143 / .1); }
html[data-app-theme="light"] .ds-fd__cash small { color: var(--sa-muted); }
html[data-app-theme="light"] .ds-fd__intro p { color: var(--sa-muted); }
html[data-app-theme="light"] .ds-fd__big { background: #ffffff; }
html[data-app-theme="light"] .ds-fd__big.is-ok { background: rgb(52 195 143 / .16); color: var(--sa-ok); }
html[data-app-theme="light"] .ds-fd__tin { background: rgb(246 190 0 / .1); color: var(--sa-text) !important; }
html[data-app-theme="light"] .ds-fd__thumb { background: var(--sa-glass); color: var(--sa-muted); }
html[data-app-theme="light"] .ds-fd__warn { background: rgb(240 169 59 / .14); color: #a36800; }
html[data-app-theme="light"] .ds-fd__warn.is-bad { background: rgb(255 107 94 / .15); color: #a30f00; }
html[data-app-theme="light"] .ds-fd__seg { background: #ffffff; }
html[data-app-theme="light"] .ds-fd__seg button { color: var(--sa-muted); }
html[data-app-theme="light"] .ds-fd__seg button.is-on { background: var(--sa-gold); color: #0a1219; }
html[data-app-theme="light"] .ds-fd__form small { color: var(--sa-muted); }
html[data-app-theme="light"] .ds-fd__form input { border: 0; background: #ffffff; color: var(--sa-text); }
html[data-app-theme="light"] .ds-fd__form input:focus { outline: 2px solid var(--sa-gold); }
html[data-app-theme="light"] .ds-fd__kml { background: var(--sa-glass); box-shadow: inset 0 0 0 1px var(--sa-line); }
html[data-app-theme="light"] .ds-fd__kml span + span { box-shadow: inset 1px 0 0 var(--sa-line); }
html[data-app-theme="light"] .ds-fd__kml small { color: var(--sa-muted); }
html[data-app-theme="light"] .ds-sx__tile { background: var(--sx, #1d6fb8); color: #ffffff; }
html[data-app-theme="light"] .ds-sx__setrows { color: var(--sa-text); }
html[data-app-theme="light"] .ds-sx__setadd { background: #f6be00; color: #0a1219; }
html[data-app-theme="light"] .ds-sx__here { background: rgb(246 140 0 / .16); color: #a35c00; }
html[data-app-theme="light"] .ds-sx__set { background: #ffffff; }
html[data-app-theme="light"] .ds-sx__set small { color: var(--sa-muted); }
html[data-app-theme="light"] .ds-sx__set.is-done { background: rgb(52 195 143 / .14); }
html[data-app-theme="light"] .ds-sx__set.is-split { background: rgb(240 169 59 / .14); }
html[data-app-theme="light"] .ds-sx__set.is-split small { color: #a36800; }
html[data-app-theme="light"] .ds-sx__dots i { background: rgb(14 36 51 / 0.35); }
html[data-app-theme="light"] .ds-sx__dots i.is-on { background: var(--sa-ok); }
html[data-app-theme="light"] .ds-sx__link { color: var(--sa-gold); }
html[data-app-theme="light"] .ds-sx__team span { background: #ffffff; color: var(--sa-muted); }
html[data-app-theme="light"] .ds-sx__team span.is-me { color: var(--sa-gold); box-shadow: inset 0 0 0 1px rgb(246 190 0 / .4); }
html[data-app-theme="light"] .ds-sx__team b { color: var(--sa-text); }
html[data-app-theme="light"] .ds-sx__truck { background: rgb(232 89 12 / .16); box-shadow: inset 0 0 0 1px rgb(232 89 12 / .5); }
html[data-app-theme="light"] .ds-sx__truck.is-paused { background: #ffffff; box-shadow: inset 0 0 0 1px var(--sa-line); }
html[data-app-theme="light"] .ds-sx__truckhead button { background: rgb(14 36 51 / 0.35); color: var(--sa-text); }
html[data-app-theme="light"] .ds-sx__truckn { color: var(--sa-muted); }
html[data-app-theme="light"] .ds-sx__truckn b { color: var(--sa-text); }
html[data-app-theme="light"] .ds-sx__picker { background: #ffffff; }
html[data-app-theme="light"] .ds-sx__picker > button:not(.ds-sx__link) { background: #ffffff; color: var(--sa-text); }
html[data-app-theme="light"] .ds-sx__picker small, html[data-app-theme="light"] .ds-sx__picker p { color: var(--sa-muted); }
html[data-app-theme="light"] .ds-sx__open { background: rgb(240 169 59 / .1); box-shadow: inset 0 0 0 1px rgb(240 169 59 / .4); }
html[data-app-theme="light"] .ds-sx__open > small { color: var(--sa-muted); }
html[data-app-theme="light"] .ds-sx__miss { background: #ffffff; }
html[data-app-theme="light"] .ds-sx__miss small { color: var(--sa-muted); }
html[data-app-theme="light"] .ds-sx__why button { background: rgb(14 36 51 / 0.35); color: var(--sa-muted); }
html[data-app-theme="light"] .ds-sx__why button.is-on { background: var(--sa-gold); color: #0a1219; }
html[data-app-theme="light"] .ds-ws__wh { color: #5b6e7c; }
html[data-app-theme="light"] .ds-ws select, html[data-app-theme="light"] .ds-ws input[type=text], html[data-app-theme="light"] .ds-ws textarea { border: 1px solid #d5dde3; background: #ffffff; color: inherit; }
html[data-app-theme="light"] .dark .ds-ws select, html[data-app-theme="light"] .dark .ds-ws input[type=text], html[data-app-theme="light"] .dark .ds-ws textarea { background: #ffffff; border-color: rgb(14 36 51 / 0.18); }
html[data-app-theme="light"] .ds-ws__row { border-top: 1px solid rgb(14 36 51 / 0.06); }
html[data-app-theme="light"] .dark .ds-ws__row { border-color: rgb(14 36 51 / 0.11); }
html[data-app-theme="light"] .ds-ws__row.is-head { border-top: 0; color: #5b6e7c; }
html[data-app-theme="light"] .ds-ws__code input { color: #0e2433 !important; background: var(--c) !important; border-color: var(--c) !important; }
html[data-app-theme="light"] .ds-ws__muted { color: #5b6e7c; }
html[data-app-theme="light"] .ds-ws__del { color: #c8372d; }
html[data-app-theme="light"] .ds-ws__del:hover { background: #fde8e6; }
html[data-app-theme="light"] .ds-ws__empty p { color: #5b6e7c; }
html[data-app-theme="light"] .ds-ws__err { color: #c8372d; }
html[data-app-theme="light"] .ds-ws__toggle small { color: #5b6e7c; }
html[data-app-theme="light"] .ds-ws__result { background: color-mix(in srgb, var(--c) 12%, transparent); box-shadow: inset 0 0 0 1px color-mix(in srgb, var(--c) 40%, transparent); }
html[data-app-theme="light"] .ds-ws__result > strong { background: var(--c); color: #0e2433; }
html[data-app-theme="light"] .ds-ws__result small { color: #5b6e7c; }
html[data-app-theme="light"] .ds-sx__stop { background: rgb(255 107 94 / .15); color: #a30f00; }
html[data-app-theme="light"] .ds-ws__badge { background: var(--c); color: #0e2433; }
html[data-app-theme="light"] .ds-sa__size { background: rgb(246 190 0 / 0.18) !important; color: #9a6f00 !important; }
html[data-app-theme="light"] .ds-sa__count small.ds-sa__space { color: #9a6f00; }
html[data-app-theme="light"] .ds-sx__topup { background: rgb(52 195 143 / .1); box-shadow: inset 0 0 0 1px rgb(52 195 143 / .4); }
html[data-app-theme="light"] .ds-sx__topup > small { color: var(--sa-muted); }
html[data-app-theme="light"] .ds-sx__toprow { background: #ffffff; }
html[data-app-theme="light"] .ds-sx__toprow small { color: var(--sa-muted); }
html[data-app-theme="light"] .ds-sx__toprow button { background: var(--sa-ok); color: #0a1219; }
html[data-app-theme="light"] .ds-pt__count { background: #ffffff; }
html[data-app-theme="light"] .ds-pt__count button { background: rgb(14 36 51 / 0.35); color: var(--sa-text); }
html[data-app-theme="light"] .ds-pt__count input { border: 0; background: transparent; color: var(--sa-text); outline: none; }
html[data-app-theme="light"] .ds-pt__hint { color: var(--sa-muted); }
html[data-app-theme="light"] .ds-pt { color: #0e2433; }
html[data-app-theme="light"] .ds-pt__title small { color: #5b6e7c; }
html[data-app-theme="light"] .ds-pt__logo { background: #ffffff; color: #9a6f00; }
html[data-app-theme="light"] .ds-pt__date { background: #ffffff; }
html[data-app-theme="light"] .ds-pt__chip { background: #eef1f4; color: #33424e; }
html[data-app-theme="light"] .ds-pt__chip.is-on { background: #ffffff; color: #0e2433; }
html[data-app-theme="light"] .ds-pt__lhead small, html[data-app-theme="light"] .ds-pt__muted { color: #5b6e7c; }
html[data-app-theme="light"] .ds-pt__prov { background: #ffffff; box-shadow: inset 0 0 0 1px #eef1f4; }
html[data-app-theme="light"] .ds-pt__prov.is-planned { background: #f6f8fa; box-shadow: none; }
html[data-app-theme="light"] .ds-pt__provhead { color: #0e2433; }
html[data-app-theme="light"] .ds-pt__provhead span { color: #5b6e7c; }
html[data-app-theme="light"] .ds-pt__provfoot { color: #5b6e7c; }
html[data-app-theme="light"] .ds-pt__provfoot b { color: #8a5a00; }
html[data-app-theme="light"] .ds-pt__provfoot b.is-in { color: #17895e; }
html[data-app-theme="light"] .ds-pt__cities { border-top: 1px dashed #dfe5ea; }
html[data-app-theme="light"] .ds-pt__cities em { color: #17895e; }
html[data-app-theme="light"] .ds-pt__unclear { background: #fff4d6; color: #6b4e00; }
html[data-app-theme="light"] .ds-pt__made { background: #e6f6ef; color: #17895e; }
html[data-app-theme="light"] .ds-pt__tname b span { color: #5b6e7c; }
html[data-app-theme="light"] .ds-pt__tname small { color: #5b6e7c; }
html[data-app-theme="light"] .ds-pt__truck { background: #eef1f4; color: #33424e; }
html[data-app-theme="light"] .ds-pt__truck.is-free { background: #e6f6ef; color: #17895e; }
html[data-app-theme="light"] .ds-pt__truck.is-busy { background: #fff0d1; color: #8a5a00; }
html[data-app-theme="light"] .ds-pt__dot { background: #ffffff; box-shadow: 0 0 0 4px #e8ecef; }
html[data-app-theme="light"] .ds-pt__line { background: #c9d2d9; }
html[data-app-theme="light"] .ds-pt__fill { background: #eef1f4; }
html[data-app-theme="light"] .ds-pt__fill i { background: #bfe6d4; }
html[data-app-theme="light"] .ds-pt__fill i.is-full { background: #f6d77a; }
html[data-app-theme="light"] .ds-pt__age { background: #eef1f4; color: #33424e; }
html[data-app-theme="light"] .ds-pt__age.is-mid { background: #fff0d1; color: #8a5a00; }
html[data-app-theme="light"] .ds-pt__age.is-old { background: #fde8e8; color: #8a1f1f; }
html[data-app-theme="light"] .ds-pt__why { color: #33424e; }
html[data-app-theme="light"] .ds-pt__why > span:first-child { color: #a37d00; }
html[data-app-theme="light"] .ds-pt__sum { background: #ffffff; color: #0e2433; }
html[data-app-theme="light"] .ds-pt__sum button { background: #f6be00; color: #0a1219; }
html[data-app-theme="light"] .ds-pt__trk { background: #f6f8fa; }
html[data-app-theme="light"] .ds-pt__trk > span small { color: #5b6e7c; }
html[data-app-theme="light"] .ds-pt__trk .is-free { background: #17895e; color: #17895e; }
html[data-app-theme="light"] .ds-pt__trk .is-busy { background: #c97a00; color: #c97a00; }
html[data-app-theme="light"] .ds-pt__trk .is-kept { background: #6b7b88; color: #6b7b88; }
html[data-app-theme="light"] .ds-pt__trk .is-off { background: #c3ccd4; color: #5b6e7c; }
html[data-app-theme="light"] .ds-pt__trk > small.is-free, html[data-app-theme="light"] .ds-pt__trk > small.is-busy, html[data-app-theme="light"] .ds-pt__trk > small.is-kept, html[data-app-theme="light"] .ds-pt__trk > small.is-off { background: transparent; }
html[data-app-theme="light"] .ds-pt__free { background: #fff8e1; box-shadow: inset 0 0 0 1px #f6d77a; color: #33424e; }
html[data-app-theme="light"] .ds-pt__fhead { color: #0e2433; }
html[data-app-theme="light"] .ds-pt__fhead span { color: #a37d00; }
html[data-app-theme="light"] .ds-pt__un { border-bottom: 1px solid #e3e8ec; }
html[data-app-theme="light"] .ds-pt__un b { color: #33424e; }
html[data-app-theme="light"] .ds-pt__un b.is-here { color: #17895e; }
html[data-app-theme="light"] .ds-pt__transfer { background: #eef6ff; color: #1d5f99; }
html[data-app-theme="light"] .ds-ld__early.is-full { background: #fde8e8; color: #8a1f1f; }
html[data-app-theme="light"] .ds-ld__bypass { background: #eef6ff; color: #1d5f99; }
html[data-app-theme="light"] .ds-ld__citytop { background: #fff8e1; color: #6b4e00; box-shadow: inset 0 0 0 1px #f6d77a; }
html[data-app-theme="light"] .ds-sx__citytop { background: #ffffff; box-shadow: inset 0 0 0 1px #6b5a1c; color: #eef3f6; }
html[data-app-theme="light"] .ds-sx__citytop > b { color: #a37a00; }
html[data-app-theme="light"] .ds-sx__reasons button { background: rgb(14 36 51 / 0.35); color: #0e2433; }
html[data-app-theme="light"] .ds-pt__top { background: #fff8e1; box-shadow: inset 0 0 0 1px #f6d77a; }
html[data-app-theme="light"] .ds-pt__top > b span { color: #a37d00; }
html[data-app-theme="light"] .ds-pt__topopt { color: #0e2433; }
html[data-app-theme="light"] .ds-pt__topopt.is-on { background: #ffffff; }
html[data-app-theme="light"] .ds-pt__topopt .ds-te__radio { box-shadow: inset 0 0 0 2px #c9a64a; }
html[data-app-theme="light"] .ds-pt__topopt.is-on .ds-te__radio { box-shadow: inset 0 0 0 6px #dbe3e9; }
html[data-app-theme="light"] .ds-pt__topopt small { color: #6b4e00; }
html[data-app-theme="light"] .ds-pt__topopt .ds-cb__pill { background: #ffffff; color: #6b4e00; }
html[data-app-theme="light"] .ds-pt__ok { color: #17895e; }
html[data-app-theme="light"] .ds-pt__sets { background: #f6f8fa; }
html[data-app-theme="light"] .ds-pt__set { border-top: 1px solid #e3e8ec; }
html[data-app-theme="light"] .ds-pt__how { color: #33424e; }
html[data-app-theme="light"] .ds-pt__how b { background: #ffffff; color: #0e2433; }
html[data-app-theme="light"] .ds-pt__tabs { border-bottom: 1px solid #dfe5ea; }
html[data-app-theme="light"] .ds-pt__tabs button { color: #5b6e7c; }
html[data-app-theme="light"] .ds-pt__tabs button.is-on { color: #0e2433; box-shadow: inset 0 -3px 0 #f6be00; }
html[data-app-theme="light"] .ds-pt__tabs button span { background: #e8ecef; color: #5b6e7c; }
html[data-app-theme="light"] .ds-pt__tabs button.is-on span { background: #ffffff; color: #0e2433; }
html[data-app-theme="light"] .ds-pt__sms { color: #0e2433; }
html[data-app-theme="light"] .ds-pt__sms i { background: #c3ccd4; color: #0e2433; }
html[data-app-theme="light"] .ds-pt__sms.is-on i { background: #1d6fb8; }
html[data-app-theme="light"] .ds-pt__sms small { color: #5b6e7c; }
html[data-app-theme="light"] .ds-pt__smslink { color: inherit; }
html[data-app-theme="light"] .ds-pt__transfer.is-bad { background: #fde8e8; color: #8a1f1f; }
html[data-app-theme="light"] .ds-ws__trip { background: #d9f2e6; color: #0e2433; }
html[data-app-theme="light"] .ds-ws__trip.is-new { background: #fff1c2; }
html[data-app-theme="light"] .ds-ws__trip.is-anyway { background: #ffe2b8; }
html[data-app-theme="light"] .ds-ws__trip button { border: 0; background: #ffffff; color: #8a5a00; }
html[data-app-theme="light"] .ds-pt__one { border-top: 1px solid #eef1f4; }
html[data-app-theme="light"] .ds-pt__madeone { background: #e6f6ef; color: #17895e; }
html[data-app-theme="light"] .ds-pt__trip.is-made { box-shadow: inset 0 0 0 2px #8fd3b4, 0 12px 32px -18px rgb(14 36 51 / 0.18); }
html[data-app-theme="light"] .dark .ds-pt__one { border-color: rgb(14 36 51 / 0.13); }
html[data-app-theme="light"] .ds-pt__noai { color: #5b6e7c; }
html[data-app-theme="light"] .ds-ws__by small { color: #5b6e7c; }
html[data-app-theme="light"] .ds-ws__seg { background: #ffffff; box-shadow: inset 0 0 0 1px #d3dae0; }
html[data-app-theme="light"] .ds-ws__seg button { border: 0; background: transparent; color: #33424e; }
html[data-app-theme="light"] .ds-ws__seg button.is-on { background: #ffffff; color: #0e2433; }
html[data-app-theme="light"] .ds-ws__citynote { background: #eef6ff; color: #1d5f99; }
html[data-app-theme="light"] .ds-ws__field { box-shadow: inset 0 0 0 1px #d3dae0; background: #ffffff; }
html[data-app-theme="light"] .ds-ws__field.is-open { box-shadow: inset 0 0 0 2px #1d6fb8; }
html[data-app-theme="light"] .ds-ws__chip { background: #eef6ff; color: #1d5f99; }
html[data-app-theme="light"] .ds-ws__chip.is-city { background: #eefaf3; color: #17895e; }
html[data-app-theme="light"] .ds-ws__chip button, html[data-app-theme="light"] .ds-ws__spot button { border: 0; background: transparent; color: inherit; }
html[data-app-theme="light"] .ds-ws__add { border: 0; background: transparent; color: #5b6e7c; }
html[data-app-theme="light"] .ds-ws__pop { background: #ffffff; box-shadow: 0 24px 48px -16px rgb(14 36 51 / 0.18), inset 0 0 0 1px #e3e8ec; }
html[data-app-theme="light"] .ds-ws__pop input { border: 0; border-bottom: 1px solid #eef1f4; background: #ffffff; }
html[data-app-theme="light"] .ds-ws__opts button { border: 0; border-bottom: 1px solid #f5f7f9; background: #ffffff; color: inherit; }
html[data-app-theme="light"] .ds-ws__opts button:hover { background: #f6f8fa; }
html[data-app-theme="light"] .ds-ws__opts small { color: #8a5a00; }
html[data-app-theme="light"] .ds-ws__none { color: #5b6e7c; }
html[data-app-theme="light"] .ds-ws__done { border: 0; border-top: 1px solid #eef1f4; background: #f6f8fa; }
html[data-app-theme="light"] .ds-ws__new { color: #1d5f99; }
html[data-app-theme="light"] .ds-ws__spotsw small { color: #33424e; }
html[data-app-theme="light"] .ds-ws__spot { background: #f3f5f7; box-shadow: inset 0 0 0 1px #d3dae0; }
html[data-app-theme="light"] .ds-ws__addspot { border: 0; background: #ffffff; box-shadow: inset 0 0 0 1px #b9cfe6; color: #1d5f99; }
html[data-app-theme="light"] .ds-ws__toggle.is-new { background: #f4f9ff; box-shadow: inset 0 0 0 1px #b9cfe6; }
html[data-app-theme="light"] .ds-ws__newpill { background: #e8f1fb; color: #1d5f99; }
html[data-app-theme="light"] .ds-ws__spotnote { color: #1d5f99; }
html[data-app-theme="light"] .dark .ds-ws__field, html[data-app-theme="light"] .dark .ds-ws__pop, html[data-app-theme="light"] .dark .ds-ws__pop input, html[data-app-theme="light"] .dark .ds-ws__opts button, html[data-app-theme="light"] .dark .ds-ws__seg { background: #ffffff; }
html[data-app-theme="light"] .ds-sx__spoth { color: #5b6e7c; }
html[data-app-theme="light"] .ds-sx__spots button { border: 0; background: rgb(14 36 51 / 0.35); color: #0e2433; }
html[data-app-theme="light"] .ds-sx__skip { border: 0; background: #ffffff; color: #5b6e7c; }
html[data-app-theme="light"] .ds-pk__mine { color: inherit; background: rgb(246 190 0 / .14); box-shadow: inset 0 0 0 1px rgb(246 190 0 / .5); }
html[data-app-theme="light"] .ds-pk__mine small { color: #5b6e7c; }
html[data-app-theme="light"] .ds-pk__row em { color: var(--sa-gold); }
html[data-app-theme="light"] .ds-pk__open { background: #ffffff; }
html[data-app-theme="light"] .ds-pk__open small { color: #5b6e7c; }
html[data-app-theme="light"] .ds-pk__open button { background: var(--sa-gold); color: #0e2433; }
html[data-app-theme="light"] .ds-pk__foot { color: #5b6e7c; }
html[data-app-theme="light"] .ds-pk__group { background: #ffffff; }
html[data-app-theme="light"] .ds-pk__gh small { color: #5b6e7c; }
html[data-app-theme="light"] .ds-pk__gh small.is-done { color: var(--sa-ok); }
html[data-app-theme="light"] .ds-pk__box { background: rgb(14 36 51 / 0.35); color: #0e2433; }
html[data-app-theme="light"] .ds-pk__box.is-combo { box-shadow: inset 0 0 0 1px rgb(90 168 255 / .7); }
html[data-app-theme="light"] .ds-pk__box.is-picked { background: rgb(52 195 143 / .16); color: #0b985e; }
html[data-app-theme="light"] .ds-pk__box.is-mine { background: rgb(52 195 143 / .3); color: #0e2433; }
html[data-app-theme="light"] .ds-pk__box.is-missing { background: rgb(240 169 59 / .2); color: #a36200; }
html[data-app-theme="light"] .ds-pk__hit small { color: #5b6e7c; }
html[data-app-theme="light"] .ds-pk__sheet.is-ok strong { color: #0b985e; }
html[data-app-theme="light"] .ds-pk__sheet.is-warn strong { color: #a36200; }
html[data-app-theme="light"] .ds-pk__sheet.is-bad strong { color: #a30f00; }
html[data-app-theme="light"] .ds-pk__undo { background: #ffffff; color: #8a1f1f; }
html[data-app-theme="light"] .ds-pk__ready { background: rgb(52 195 143 / .14); box-shadow: inset 0 0 0 1px rgb(52 195 143 / .45); }
html[data-app-theme="light"] .ds-pk__ready b { color: #0b985e; }
html[data-app-theme="light"] .ds-pk__ready span { color: #5b6e7c; }
html[data-app-theme="light"] .ds-sa__primary.is-light { background: rgb(14 36 51 / 0.35); color: #0a1219; }
html[data-app-theme="light"] .ds-sx__skel { background: rgb(255 255 255 / 0.90); }
html[data-app-theme="light"] .ds-sx__skel i { background: rgb(14 36 51 / 0.35); }
html[data-app-theme="light"] .ds-sx__skel small { color: #5b6e7c; }
html[data-app-theme="light"] .ds-sh__resume { background: var(--sa-gold); color: #0a1219; box-shadow: 0 16px 30px -18px rgb(246 190 0 / .8); }
html[data-app-theme="light"] .ds-sh__ring { background: conic-gradient(#ffffff calc(var(--p) * 1%), rgb(14 36 51 / 0.35) 0); }
html[data-app-theme="light"] .ds-sh__ring::before { background: var(--sa-gold); }
html[data-app-theme="light"] .ds-sh__stats > span { background: var(--sa-glass); box-shadow: inset 0 0 0 1px var(--sa-line); }
html[data-app-theme="light"] .ds-sh__stats small { color: var(--sa-muted); }
html[data-app-theme="light"] .ds-sh__stats .is-bad b { color: #a30f00; }
html[data-app-theme="light"] .ds-sh__tile { color: inherit; background: #ffffff; box-shadow: inset 0 0 0 1px rgb(14 36 51 / 0.11); }
html[data-app-theme="light"] .ds-sh__tile.is-done { background: #ffffff; }
html[data-app-theme="light"] .ds-sh__chip { color: var(--c); background: color-mix(in srgb, var(--c) 16%, transparent); }
html[data-app-theme="light"] .ds-sh__tile small { color: var(--sa-muted); }
html[data-app-theme="light"] .ds-sh__badge { color: var(--sa-muted); background: #ffffff; }
html[data-app-theme="light"] .ds-sh__badge.is-on { background: var(--c); color: #0a1219; }
html[data-app-theme="light"] .ds-sh__opening { background: #ffffff; }
html[data-app-theme="light"] .ds-sh__opening i { background: #ffffff; }
html[data-app-theme="light"] .ds-sh__opening small { color: var(--sa-muted); }
html[data-app-theme="light"] .ds-pk__next { color: #01a28e; background: rgb(46 196 182 / .22); }
html[data-app-theme="light"] .ds-sa .ds-pk__toast { color: #0e2433; background: rgb(255 255 255 / 0.90); box-shadow: inset 3px 0 0 var(--c), inset 0 0 0 1px rgb(14 36 51 / 0.13), 0 16px 30px -18px rgb(14 36 51 / 0.18); }
html[data-app-theme="light"] .ds-sa .ds-pk__toast.is-warn { color: #0e2433; }
html[data-app-theme="light"] .ds-sa .ds-pk__toast.is-bad { color: #0e2433; }
html[data-app-theme="light"] .ds-sa .ds-pk__toast.is-ok { color: #0e2433; }
html[data-app-theme="light"] .ds-pk__sign { background: var(--c); color: #0a1219; }
html[data-app-theme="light"] .ds-pk__words b { color: var(--c); }
html[data-app-theme="light"] .ds-pk__words small { color: rgb(14 36 51 / 0.18); }
html[data-app-theme="light"] .ds-pk__undo2 { background: rgb(14 36 51 / 0.35); color: #0a1219; }
html[data-app-theme="light"] .ds-pk__ok { background: var(--c); color: #0a1219; }
html[data-app-theme="light"] .ds-pk__after small { color: #0e2433; text-shadow: 0 1px 2px rgb(14 36 51 / 0.18); }
html[data-app-theme="light"] .ds-pk__after button { background: rgb(255 255 255 / 0.90); color: #0e2433; }
html[data-app-theme="light"] .ds-pk__timer { background: rgb(14 36 51 / 0.35); }
html[data-app-theme="light"] .ds-pk__timer i { background: #5be3a8; }
html[data-app-theme="light"] .ds-pk__last { background: rgb(255 255 255 / 0.90); box-shadow: inset 0 0 0 1px rgb(91 227 168 / .5); color: #138a5e; }
html[data-app-theme="light"] .ds-pk__last button { background: rgb(14 36 51 / 0.35); color: #0a1219; }
html[data-app-theme="light"] .ds-pk__sheet2 { background: #ffffff; box-shadow: 0 -16px 40px rgb(14 36 51 / 0.18); }
html[data-app-theme="light"] .ds-pk__peek { color: #0e2433; }
html[data-app-theme="light"] .ds-pk__peekrow small { color: #5b6e7c; }
html[data-app-theme="light"] .ds-pk__peekrow em { background: rgb(14 36 51 / 0.35); }
html[data-app-theme="light"] .ds-which__head > span:first-child { background: #ffd24d; color: #0a1219; }
html[data-app-theme="light"] .ds-which__head strong { color: #9a6f00; }
html[data-app-theme="light"] .ds-which__head small { color: #5b6e7c; }
html[data-app-theme="light"] .ds-which__opt { color: #0e2433; background: #ffffff; box-shadow: inset 0 0 0 1px rgb(14 36 51 / 0.16); }
html[data-app-theme="light"] .ds-which__opt small { color: #5b6e7c; }
html[data-app-theme="light"] .ds-which__opt em { color: #5b6e7c; }
html[data-app-theme="light"] .ds-which__opt > b { color: #5b6e7c; }
html[data-app-theme="light"] .ds-ws__same { background: #fff6db; color: #7a5300; }
html[data-app-theme="light"] .dark .ds-ws__same { background: rgb(255 210 77 / .14); color: #9a6f00; }
html[data-app-theme="light"] .ds-which-desk { background: #fff8e1; box-shadow: inset 0 0 0 1px #f3d37a; }
html[data-app-theme="light"] .dark .ds-which-desk { background: rgb(255 210 77 / .08); box-shadow: inset 0 0 0 1px rgb(255 210 77 / .3); }
html[data-app-theme="light"] .ds-which-desk__head > span:first-child { background: #ffd24d; color: #0a1219; }
html[data-app-theme="light"] .ds-which-desk__head small, html[data-app-theme="light"] .ds-which-desk__hint { color: #5b6e7c; }
html[data-app-theme="light"] .ds-which-desk__opt { background: #ffffff; box-shadow: 0 1px 0 #e3e8ec, 0 8px 20px -16px rgb(14 36 51 / 0.18); }
html[data-app-theme="light"] .dark .ds-which-desk__opt { background: #ffffff; }
html[data-app-theme="light"] .ds-which-desk__opt:hover { box-shadow: inset 0 0 0 2px #f6be00; }
html[data-app-theme="light"] .ds-which-desk__opt kbd { background: #ffffff; color: #0e2433; }
html[data-app-theme="light"] .ds-which-desk__opt small { color: #33424e; }
html[data-app-theme="light"] .ds-which-desk__opt em { color: #5b6e7c; }
html[data-app-theme="light"] .ds-which__of { background: #ffd24d; color: #0a1219; }
html[data-app-theme="light"] .ds-hc span { background: rgb(14 36 51 / 0.35); color: #0e2433; }
html[data-app-theme="light"] .ds-hc span b { color: #0e2433; }
html[data-app-theme="light"] .ds-hc span.is-done { background: rgb(91 227 168 / .18); color: #138a5e; }
html[data-app-theme="light"] .ds-ld__spot.is-sea { background: #ffd24d; color: #0a1219; }
html[data-app-theme="light"] .ds-ld__spot.is-sea span { color: #3a2e00; }
html[data-app-theme="light"] .ds-sea { background: #ffffff; box-shadow: inset 0 0 0 1px rgb(14 36 51 / 0.16); }
html[data-app-theme="light"] .ds-sea > small { color: #5b6e7c; }
html[data-app-theme="light"] .ds-sea > b { color: #0e2433; }
html[data-app-theme="light"] .ds-sea__hubs i { background: rgb(140 196 255 / .16); color: #004fa3; }
html[data-app-theme="light"] .ds-sa__primary.is-red { background: var(--sa-bad); color: #ffffff; }
html[data-app-theme="light"] .ds-dr__block { background: #ffffff; box-shadow: inset 0 0 0 1px var(--sa-line); }
html[data-app-theme="light"] .ds-dr__blocklabel { color: var(--sa-muted); }
html[data-app-theme="light"] .ds-dr__hint { color: #5b6e7c; }
html[data-app-theme="light"] .ds-dr__need { background: rgb(255 107 94 / 0.12); color: #a31100; }
html[data-app-theme="light"] .ds-dr__need.is-done { background: rgb(52 195 143 / 0.12); color: #0c9760; }
html[data-app-theme="light"] .ds-dr__chips.is-bad button.is-on { background: var(--sa-bad); color: #ffffff; }
html[data-app-theme="light"] .ds-dr__chips.is-light button.is-on { background: var(--sa-text); color: #0a1219; }
html[data-app-theme="light"] .ds-dr__field > span { color: var(--sa-muted); }
html[data-app-theme="light"] .ds-dr__signtext { color: #5b6e7c; }
html[data-app-theme="light"] .ds-dr__sign canvas { background: #fbfaf6; box-shadow: inset 0 -2px 0 rgb(14 36 51 / 0.12); }
html[data-app-theme="light"] .ds-dr__signhint { color: #5b6e7c; }
html[data-app-theme="light"] .ds-dr__signbar button { background: rgb(14 36 51 / 0.35); color: var(--sa-text); }
html[data-app-theme="light"] .ds-dr__signbar span { color: var(--sa-ok); }
html[data-app-theme="light"] .ds-dr__cant { color: var(--sa-muted); }
html[data-app-theme="light"] .ds-dr__cant input { accent-color: var(--sa-gold); }
html[data-app-theme="light"] .ds-dr__receiptlink { background: var(--sa-gold); color: #0a1219; }
html[data-app-theme="light"] .ds-dr__next { background: rgb(90 168 255 / 0.12); }
html[data-app-theme="light"] .ds-dr__next b { color: #004ea3; }
html[data-app-theme="light"] .ds-dr__next small { color: #5b6e7c; }
html[data-app-theme="light"] .ds-dr__next.is-office { background: rgb(240 169 59 / 0.14); }
html[data-app-theme="light"] .ds-dr__next.is-office b { color: #a36700; }
html[data-app-theme="light"] .ds-dr__lasttry { background: rgb(240 169 59 / 0.1); box-shadow: inset 3px 0 0 var(--sa-warn); color: #94650f; }
html[data-app-theme="light"] .ds-dr__lasttry b { color: #a36700; }
html[data-app-theme="light"] .ds-dr__lasttry q { color: #0e2433; }
html[data-app-theme="light"] .ds-dr__lasttry small { color: var(--sa-text); }
html[data-app-theme="light"] .ds-dr__trybadge { background: var(--sa-warn); color: #0a1219; }
html[data-app-theme="light"] .ds-dr__cardtop em.is-try { background: rgb(240 169 59 / 0.18); color: #a36700; }
html[data-app-theme="light"] .ds-me > .ds-sa__avatar { border: 0; }
html[data-app-theme="light"] .ds-me__wrap { background: rgb(14 36 51 / 0.35); }
html[data-app-theme="light"] .ds-me__sheet { color: #0e2433; background: #ffffff; box-shadow: inset 0 0 0 1px rgb(14 36 51 / 0.13), 0 -20px 40px -20px rgb(14 36 51 / 0.18); }
html[data-app-theme="light"] .ds-me__grab { background: rgb(14 36 51 / 0.35); }
html[data-app-theme="light"] .ds-me__who small { color: #5b6e7c; }
html[data-app-theme="light"] .ds-me__seg { background: #ffffff; }
html[data-app-theme="light"] .ds-me__seg button { border: 0; color: #0e2433; background: transparent; }
html[data-app-theme="light"] .ds-me__seg button.is-on { color: #0a1219; background: #f6be00; }
html[data-app-theme="light"] .ds-me__note { color: #5b6e7c; }
html[data-app-theme="light"] .ds-me__list { box-shadow: inset 0 0 0 1px rgb(14 36 51 / 0.13); }
html[data-app-theme="light"] .ds-me__list button { border: 0; border-top: 1px solid rgb(14 36 51 / 0.11); color: #0e2433; background: transparent; }
html[data-app-theme="light"] .ds-me__list > button:first-child { border-top: 0; }
html[data-app-theme="light"] .ds-me__list button i { color: #5b6e7c; }
html[data-app-theme="light"] .ds-sa__scan { --sa-text: #eef3f6; --sa-muted: #7f93a1; --sa-line: rgb(255 255 255 / 0.07); --sa-glass: rgb(255 255 255 / 0.045); --sa-ok: #34c38f; --sa-bad: #ff6b5e; --sa-wet: #5aa8ff; --sa-warn: #f0a93b; color: #eef3f6; }
html[data-app-theme="light"] .ds-sa__scan .ds-sa__sheet { --sa-text: #0e2433; --sa-muted: #5b6e7c; --sa-line: rgb(14 36 51 / 0.12); --sa-glass: #ffffff; --sa-ok: #17a673; --sa-bad: #c8372b; --sa-wet: #2f6fb0; --sa-warn: #b26b00; color: #0e2433; }

/* Part 64 (board 102): Inventory › Why on floor */
.ds-wf { display: flex; flex-direction: column; gap: 0.9rem; }
.ds-wf__head { display: flex; flex-wrap: wrap; align-items: baseline; gap: 0.6rem; }
.ds-wf__head b { font-size: 1.1rem; }
.ds-wf__head small, .ds-wf small { color: #8796a3; font-size: 0.8rem; }
.ds-wf__groups { display: grid; grid-template-columns: repeat(8, minmax(0, 1fr)); gap: 0.6rem; }
.ds-wf__groups.is-wh { grid-template-columns: repeat(7, minmax(0, 1fr)); }
.ds-wf__grp { display: flex; flex-direction: column; align-items: flex-start; gap: 0.1rem; padding: 0.75rem 0.9rem; border-radius: 0.9rem; text-align: left; background: rgb(127 140 150 / .07); box-shadow: inset 0 0 0 1px rgb(127 140 150 / .25); }
.ds-wf__grp b { font-size: 1.5rem; font-weight: 900; line-height: 1.1; }
.ds-wf__grp span { font-size: 0.85rem; font-weight: 700; }
.ds-wf__grp.is-on { background: #fff8dc; box-shadow: inset 0 0 0 2px #f6be00; color: #0e2433; }
.ds-wf__grp.is-zero:not(.is-on) { opacity: .55; }
.ds-wf__grp.is-out b { color: #8796a3; }
.ds-wf__main { display: flex; gap: 0.9rem; align-items: flex-start; }
.ds-wf__list { flex: 1; min-width: 0; display: flex; flex-direction: column; border-radius: 1rem; overflow: hidden; box-shadow: inset 0 0 0 1px rgb(127 140 150 / .3); }
.ds-wf__bar { display: flex; flex-wrap: wrap; align-items: center; gap: 0.5rem; padding: 0.8rem 1rem; border-bottom: 1px solid rgb(127 140 150 / .25); }
.ds-wf__bar > span { flex: 1; min-width: 16rem; display: flex; flex-direction: column; }
.ds-wf__bar button, .ds-wf__bar a, .ds-wf__bar select { height: 2.4rem; padding: 0 0.9rem; border-radius: 0.7rem; font-size: 0.85rem; font-weight: 700; box-shadow: inset 0 0 0 1px rgb(127 140 150 / .4); display: inline-flex; align-items: center; }
.ds-wf__bar .is-dark { background: #0e2433; color: #fff; box-shadow: none; }
.ds-wf__todo { display: flex; flex-wrap: wrap; gap: 0.9rem; padding: 0.8rem 1rem; background: rgb(29 79 191 / .06); border-bottom: 1px solid rgb(127 140 150 / .25); }
.ds-wf__todo > span:first-child { flex: 1; min-width: 18rem; display: flex; flex-direction: column; gap: 0.35rem; }
.ds-wf__todo b { font-size: 0.85rem; color: #1d4fbf; }
.ds-wf__step { display: flex; gap: 0.5rem; font-size: 0.85rem; }
.ds-wf__step i { flex: 0 0 1.2rem; height: 1.2rem; border-radius: 50%; background: #1d4fbf; color: #fff; font-style: normal; font-size: 0.7rem; font-weight: 700; display: grid; place-items: center; }
.ds-wf__prevent { width: 20rem; display: flex; flex-direction: column; gap: 0.2rem; padding: 0.6rem 0.8rem; border-radius: 0.7rem; font-size: 0.82rem; box-shadow: inset 0 0 0 1px rgb(29 79 191 / .25); }
.ds-wf__prevent b { color: #11733f; }
.ds-wf__row { display: grid; grid-template-columns: 8rem minmax(0, 1fr) minmax(0, 1.3fr) 12rem; gap: 0.8rem; align-items: start; padding: 0.65rem 1rem; text-align: left; border-bottom: 1px solid rgb(127 140 150 / .15); font-size: 0.86rem; width: 100%; }
.ds-wf__row.is-head { font-size: 0.78rem; font-weight: 700; color: #8796a3; background: rgb(127 140 150 / .06); }
.ds-wf__row.is-sel { background: #fff8dc; color: #0e2433; }
.ds-wf__row > span, .ds-wf__out > span { display: flex; flex-direction: column; min-width: 0; }
.ds-wf em { font-style: normal; width: fit-content; font-size: 0.75rem; font-weight: 700; padding: 0.2rem 0.6rem; border-radius: 0.5rem; background: rgb(127 140 150 / .15); }
.ds-wf em.is-trip, .ds-wf em.is-old { background: #fff1d6; color: #8a5a00; }
.ds-wf em.is-hold { background: #fff1d6; color: #8a5a00; }
.ds-wf em.is-miss { background: #fdecea; color: #a3241b; }
.ds-wf em.is-ok { background: #e3f6ec; color: #11733f; }
.ds-wf small.is-done { color: #17895e; font-weight: 700; }
.ds-wf__empty { margin: 0; padding: 1rem; font-size: 0.85rem; color: #8796a3; }
.ds-wf__out { display: grid; grid-template-columns: 8rem minmax(0, 1fr) minmax(0, 1fr) auto; gap: 0.8rem; align-items: center; padding: 0.65rem 1rem; border-bottom: 1px solid rgb(127 140 150 / .15); font-size: 0.86rem; }
.ds-wf__out button { height: 2.2rem; padding: 0 0.8rem; border-radius: 0.6rem; font-weight: 700; font-size: 0.82rem; box-shadow: inset 0 0 0 1px rgb(127 140 150 / .4); }
.ds-wf__side { width: 22rem; flex: 0 0 22rem; display: flex; flex-direction: column; gap: 0.45rem; padding: 1rem; border-radius: 1rem; box-shadow: inset 0 0 0 1px rgb(127 140 150 / .3); }
.ds-wf__side > b { font-size: 1.05rem; }
.ds-wf__label { margin-top: 0.4rem; font-size: 0.78rem; font-weight: 700; color: #8796a3; }
.ds-wf__ev { display: flex; flex-direction: column; padding: 0.45rem 0.7rem; border-radius: 0.6rem; background: rgb(127 140 150 / .08); font-size: 0.82rem; }
.ds-wf__side button { display: flex; flex-direction: column; align-items: flex-start; width: 100%; padding: 0.55rem 0.8rem; border-radius: 0.7rem; text-align: left; font-size: 0.86rem; box-shadow: inset 0 0 0 1px rgb(127 140 150 / .3); background: rgb(127 140 150 / .05); }
.ds-wf__side button:hover { box-shadow: inset 0 0 0 2px #17895e; }
.ds-wf__date { display: flex; gap: 0.4rem; align-items: stretch; }
.ds-wf__date input, .ds-wf__date select { width: 8.5rem; flex: 0 0 8.5rem; border-radius: 0.7rem; font-size: 0.8rem; }
@media (max-width: 1100px) { .ds-wf__groups, .ds-wf__groups.is-wh { grid-template-columns: repeat(3, minmax(0, 1fr)); } .ds-wf__main { flex-direction: column; } .ds-wf__side { width: 100%; flex-basis: auto; } .ds-wf__row { grid-template-columns: 6rem 1fr; } }

/* Part 65 (board 103): holds on the Box issues board */
.ds-hold__chips { display: flex; flex-wrap: wrap; align-items: center; gap: 0.4rem; }
.ds-hold__chip { height: 2.1rem; padding: 0 0.8rem; border-radius: 0.6rem; font-size: 0.8rem; font-weight: 700; box-shadow: inset 0 0 0 1px rgb(127 140 150 / .35); }
.ds-hold__chip.is-on { background: #0e2433; color: #fff; box-shadow: none; }
.ds-hold__put { height: 2.1rem; padding: 0 0.9rem; border-radius: 0.6rem; font-size: 0.82rem; font-weight: 800; background: #f6be00; color: #0e2433; }
.ds-hold__form { display: flex; flex-direction: column; gap: 0.75rem; margin-bottom: 1rem; padding: 1rem; border-radius: 1rem; background: rgb(246 190 0 / .08); box-shadow: inset 0 0 0 2px #f6be00; }
.ds-hold__grid { display: grid; grid-template-columns: repeat(4, minmax(0, 1fr)); gap: 0.9rem; align-items: start; }
.ds-hold__field { display: flex; flex-direction: column; gap: 0.35rem; font-size: 0.85rem; }
.ds-hold__field > span:first-child { font-size: 0.78rem; font-weight: 700; color: #8796a3; }
.ds-hold__field input[type=text], .ds-hold__field input[type=date] { height: 2.4rem; border-radius: 0.6rem; padding: 0 0.7rem; font-size: 0.88rem; border: 1px solid rgb(127 140 150 / .4); background: transparent; }
.ds-hold__type { display: flex; align-items: center; gap: 0.5rem; padding: 0.45rem 0.6rem; border-radius: 0.6rem; box-shadow: inset 0 0 0 1px rgb(127 140 150 / .3); cursor: pointer; }
.ds-hold__type.is-on { box-shadow: inset 0 0 0 2px #f6be00; font-weight: 700; }
.ds-hold__type span { flex: 1; }
.ds-hold__type small, .ds-hold__check { font-size: 0.75rem; }
.ds-hold__type small.is-customer { color: #1d4fbf; } .ds-hold__type small.is-consolidator { color: #a3241b; } .ds-hold__type small.is-office { color: #8796a3; }
.ds-hold__check { display: flex; gap: 0.4rem; align-items: center; }
.ds-hold__thumbs { display: flex; gap: 0.35rem; flex-wrap: wrap; }
.ds-hold__thumbs img { width: 3.5rem; height: 3.5rem; object-fit: cover; border-radius: 0.5rem; }
.ds-hold__btns { display: flex; gap: 0.5rem; }
.ds-hold__band { display: block; margin: 0.5rem 0 0; padding: 0.35rem 0.6rem; border-radius: 0.5rem; font-size: 0.78rem; font-weight: 700; background: #fff1d6; color: #8a5a00; }
.ds-hold__band.is-due { background: #fdecea; color: #a3241b; }
.ds-hold__acts { display: flex; flex-wrap: wrap; gap: 0.35rem; }
.ds-hold__acts small { font-size: 0.75rem; color: #8796a3; }
.ds-hold__form .is-err { color: #c0392b; font-weight: 700; }
.ds-board__cards:has(> :nth-child(5)) { grid-template-columns: repeat(5, minmax(0, 1fr)); }
@media (max-width: 1100px) { .ds-hold__grid { grid-template-columns: 1fr 1fr; } .ds-board__cards:has(> :nth-child(5)) { grid-template-columns: repeat(2, minmax(0, 1fr)); } }
DISPATCH_FILE_END_22

# ---------------------------------------------------------------- resources/views/filament/inventory/why-on-floor.blade.php
mkdir -p 'resources/views/filament/inventory'
cat > 'resources/views/filament/inventory/why-on-floor.blade.php' <<'DISPATCH_FILE_END_23'
<x-filament-widgets::widget>
<div class="ds-wf">
    <div class="ds-wf__head">
        <b>Why on floor?</b>
        <small>{{ number_format($total) }} {{ str('box')->plural($total) }} the system says are on the floor, grouped by the likely reason</small>
    </div>

    <div @class(['ds-wf__groups', 'is-wh' => ! $admin])>
        @foreach ($counts as $k => $n)
            <button type="button" wire:click="pickGroup('{{ $k }}')" @class(['ds-wf__grp', 'is-on' => $g === $k, 'is-zero' => $n === 0])>
                <b>{{ number_format($n) }}</b>
                <span>{{ \App\Support\Inventory\FloorReasons::GROUPS[$k][0] }}</span>
                <small>{{ \App\Support\Inventory\FloorReasons::GROUPS[$k][1] }}</small>
            </button>
        @endforeach
        <button type="button" wire:click="pickGroup('out')" @class(['ds-wf__grp', 'is-out', 'is-on' => $g === 'out', 'is-zero' => $outN === 0])>
            <b>{{ number_format($outN) }}</b>
            <span>Out of inventory</span>
            <small>taken out here · can put back</small>
        </button>
    </div>

    @if ($g === 'out')
        <section class="ds-wf__list">
            <div class="ds-wf__bar"><span><b>Out of inventory · {{ $outN }}</b><small>Boxes taken out from this page. Nothing was deleted: “Put back” returns a box to the inventory.</small></span></div>
            @forelse ($outRows as $r)
                <div class="ds-wf__out">
                    <b>{{ $r['code'] }}</b>
                    <span>{{ \Illuminate\Support\Str::title($r['to']) }}<small>{{ \Illuminate\Support\Str::title($r['place']) }}</small></span>
                    <span>{{ $r['what'] }}<small>{{ $r['who'] }}</small></span>
                    <button type="button" wire:click="undo({{ $r['id'] }})" wire:confirm="Put {{ $r['code'] }} back in the inventory?">Put back</button>
                </div>
            @empty
                <p class="ds-wf__empty">No box taken out yet.</p>
            @endforelse
        </section>
    @elseif ($info)
        <div class="ds-wf__main">
            <section class="ds-wf__list">
                <div class="ds-wf__bar">
                    <span><b>{{ $info[0] }} · {{ number_format($counts[$g] ?? 0) }}</b><small>{{ $info[2] }}</small></span>
                    @if (($counts[$g] ?? 0) > 0)
                        @if ($g === 'nowh')
                            <select wire:model="toWh" aria-label="Warehouse"><option value="">Warehouse…</option>@foreach ($warehouses as $w)<option value="{{ $w->id }}">{{ $w->name }}</option>@endforeach</select>
                            <button type="button" wire:click="fixAll('warehouse')" wire:confirm="Put the {{ $shown }} boxes shown in the chosen warehouse?">Put in warehouse</button>
                            <button type="button" class="is-dark" wire:click="fixAll('out')" wire:confirm="Take the {{ $shown }} boxes shown out of the inventory? You can put them back.">Not here: out of inventory</button>
                        @elseif ($g === 'trip')
                            <button type="button" wire:click="fixAll('here')" wire:confirm="The {{ $shown }} boxes shown are on the floor: take them off their old trips?">All here</button>
                            <button type="button" class="is-dark" wire:click="fixAll('left_on_trip')" wire:confirm="The {{ $shown }} boxes shown left on their trips? They go out of the inventory. No status is sent.">Left on their trips</button>
                        @elseif ($g === 'old')
                            <button type="button" class="is-dark" wire:click="fixAll('out')" wire:confirm="Take the {{ $shown }} boxes shown out of the inventory? Count the sections first if you can. You can put them back.">Not here: out of inventory</button>
                        @elseif ($g === 'miss')
                            <button type="button" class="is-dark" wire:click="fixAll('missing')" wire:confirm="Open a Missing box issue for the {{ $shown }} boxes shown?">Make Missing issues</button>
                        @elseif ($g === 'hold' && $issuesUrl)
                            <a class="is-dark" href="{{ $issuesUrl }}">Open Box issues › On hold</a>
                        @elseif ($g === 'none' && $countsUrl)
                            <a class="is-dark" href="{{ $countsUrl }}">Count sections</a>
                        @endif
                    @endif
                </div>

                <div class="ds-wf__todo">
                    <span><b>What to do · para mawala sa inventory</b>
                        @foreach ($info[3] as $i => $t)<span class="ds-wf__step"><i>{{ $i + 1 }}</i>{{ $t }}</span>@endforeach
                    </span>
                    <span class="ds-wf__prevent"><b>Para hindi na maulit</b>{{ $info[4] }}</span>
                </div>

                <div class="ds-wf__row is-head"><span>Box</span><span>Receiver</span><span>Last seen (Box history)</span><span>Why on floor</span></div>
                @forelse ($rows as $r)
                    <button type="button" wire:click="pick({{ $r['id'] }})" @class(['ds-wf__row', 'is-sel' => $row && $row['id'] === $r['id']])>
                        <b>{{ $r['code'] }}</b>
                        <span>{{ \Illuminate\Support\Str::title($r['to']) }}<small>{{ \Illuminate\Support\Str::title($r['place']) }} · {{ $r['wh'] }}</small></span>
                        <span>{{ $r['seen'] }}<small>{{ $r['sub'] }}</small></span>
                        <span><em class="is-{{ $g }}">{{ $info[0] }}</em>@if (isset($done[$r['id']]))<small class="is-done">✓ {{ $done[$r['id']] }}</small>@endif</span>
                    </button>
                @empty
                    <p class="ds-wf__empty">No box here.</p>
                @endforelse
                @if ($more > 0)<p class="ds-wf__empty">Showing {{ $shown }} of {{ number_format($counts[$g]) }}. Fix these and the next ones show.</p>@endif
            </section>

            @if ($row)
                <aside class="ds-wf__side">
                    <small>Selected box</small>
                    <b>{{ $row['code'] }} · {{ \Illuminate\Support\Str::title($row['to']) }}</b>
                    <small>{{ \Illuminate\Support\Str::title($row['place']) }} · {{ $row['wh'] }}</small>
                    <em class="is-{{ $g }}">{{ $info[0] }}</em>
                    <span class="ds-wf__label">Box history</span>
                    @forelse ($hist as $h)
                        <span class="ds-wf__ev"><b>{{ $h['title'] }}</b><small>{{ $h['at']?->format('M j · g:i A') }} · {{ $h['who'] }}</small></span>
                    @empty
                        <span class="ds-wf__ev"><small>No history yet</small></span>
                    @endforelse
                    <span class="ds-wf__label">Where is it really?</span>
                    <button type="button" wire:click="fix({{ $row['id'] }}, 'here')"><b>It is here</b><small>{{ $g === 'trip' ? 'Off the old trip, goes on the next one' : 'Found on the floor · stays in the inventory' }}</small></button>
                    @if ($g === 'trip')
                        <button type="button" wire:click="fix({{ $row['id'] }}, 'left_on_trip')"><b>Left on its trip</b><small>Out of the inventory · no status sent</small></button>
                    @endif
                    <span class="ds-wf__date"><input type="date" wire:model="date" aria-label="Delivered on" max="{{ now()->toDateString() }}"><button type="button" wire:click="fix({{ $row['id'] }}, 'delivered')"><b>Delivered</b><small>Out of the inventory · no status sent</small></button></span>
                    <button type="button" wire:click="fix({{ $row['id'] }}, 'missing')" wire:confirm="Open a Missing box issue for {{ $row['code'] }}?"><b>Missing</b><small>Opens a Missing box issue</small></button>
                    <button type="button" wire:click="fix({{ $row['id'] }}, 'out')"><b>Not here: out of inventory</b><small>Can be put back</small></button>
                    @if ($admin)
                        <span class="ds-wf__date"><select wire:model="toWh" aria-label="Warehouse"><option value="">Warehouse…</option>@foreach ($warehouses as $w)<option value="{{ $w->id }}">{{ $w->name }}</option>@endforeach</select><button type="button" wire:click="fix({{ $row['id'] }}, 'warehouse')"><b>Put in warehouse</b><small>Stays in the inventory</small></button></span>
                    @endif
                    @if (isset($done[$row['id']]))<small class="is-done">✓ {{ $done[$row['id']] }}</small>@endif
                    <small>Every fix is in the Box history with who and when. Nothing is deleted.</small>
                </aside>
            @endif
        </div>
    @endif
</div>
</x-filament-widgets::widget>
DISPATCH_FILE_END_23

# ---------------------------------------------------------------- resources/views/filament/widgets/module-board.blade.php
mkdir -p 'resources/views/filament/widgets'
cat > 'resources/views/filament/widgets/module-board.blade.php' <<'DISPATCH_FILE_END_24'
<x-filament-widgets::widget>
    <div class="ds-board" wire:poll.120s>
        <div class="ds-board__cards">
            @foreach ($cards as $card)
                <div class="ds-board__card ds-board__card--static">
                    <span class="ds-board__card-head">
                        <span>{{ $card['label'] }}</span>
                        <span class="ds-board__dot ds-board__dot--{{ $card['tone'] }}"></span>
                    </span>
                    <span @class(['ds-board__card-value', 'is-alert' => $card['alert'] ?? false])>{{ $card['value'] }}</span>
                    @if (($card['pct'] ?? null) !== null)
                        <span class="ds-board__bar"><span class="ds-board__bar-fill ds-board__bar-fill--{{ $card['tone'] }}" style="width: {{ $card['pct'] }}%"></span></span>
                    @endif
                    <span class="ds-board__card-sub">{{ $card['sub'] }}</span>
                </div>
            @endforeach
        </div>

        @if ($attention->isNotEmpty())
            <section class="ds-board__panel">
                <div class="ds-board__panel-head">
                    <h2>Needs attention</h2>
                    <span>{{ $attention->count() }} {{ Str::plural('item', $attention->count()) }}</span>
                </div>
                <ul class="ds-board__attention">
                    @foreach ($attention as $item)
                        <li>
                            <span class="ds-board__tag ds-board__tag--{{ $item['tone'] }}">{{ $item['tag'] }}</span>
                            <span class="ds-board__attention-text">
                                <strong>{{ $item['title'] }}</strong>
                                @if ($item['sub'] ?? null) <span class="ds-board__muted">· {{ $item['sub'] }}</span> @endif
                                <span class="ds-board__detail">{{ $item['detail'] }}</span>
                            </span>
                            <span class="ds-board__muted ds-board__truck">{{ $item['meta'] ?? '' }}</span>
                            @if ($item['url'] ?? null)
                                <x-filament::button size="sm" tag="a" :href="$item['url']" :color="($item['primary'] ?? false) ? 'primary' : 'gray'" :outlined="! ($item['primary'] ?? false)">
                                    {{ $item['action'] }}
                                </x-filament::button>
                            @else
                                <span></span>
                            @endif
                        </li>
                    @endforeach
                </ul>
            </section>
        @endif

        @if ($charts)
            <div @class(['ds-board__trends', 'ds-board__trends--even' => collect($charts)->every(fn ($c) => $c['type'] === 'bars')])>
                @foreach ($charts as $chart)
                    <section class="ds-board__panel">
                        <div class="ds-board__panel-head">
                            <h2>{{ $chart['title'] }}</h2>
                            <span>{{ $chart['note'] }}</span>
                        </div>

                        @if ($chart['type'] === 'days')
                            @php($max = max(1, $chart['rows']->max('boxes')))
                            <div class="ds-board__chart" role="img" aria-label="{{ $chart['title'] }}: {{ $chart['rows']->map(fn ($d) => $d['date']->format('M j').' '.$d['boxes'])->join(', ') }}">
                                @foreach ($chart['rows'] as $day)
                                    <span class="ds-board__col" title="{{ $day['date']->format('D, M j') }}: {{ $day['boxes'] }}">
                                        <span class="ds-board__col-n">{{ $day['boxes'] ?: '' }}</span>
                                        <span @class(['ds-board__col-bar', 'is-today' => $day['date']->isToday(), 'is-zero' => ! $day['boxes']]) style="height: {{ max(2, round($day['boxes'] / $max * 120)) }}px"></span>
                                        <span class="ds-board__col-day">{{ $day['date']->isToday() ? 'Today' : $day['date']->format('j') }}</span>
                                    </span>
                                @endforeach
                            </div>
                        @else
                            @php($max = max(1, $chart['rows']->max('count') ?? 0))
                            @forelse ($chart['rows'] as $row)
                                <div class="ds-board__reason">
                                    <span class="ds-board__reason-row"><span>{{ $row['label'] }}</span><strong>{{ number_format($row['count']) }}</strong></span>
                                    <span class="ds-board__bar"><span class="ds-board__bar-fill ds-board__bar-fill--{{ $chart['tone'] ?? 'navy' }}" style="width: {{ round($row['count'] / $max * 100) }}%"></span></span>
                                </div>
                            @empty
                                <p class="ds-board__muted">{{ $chart['empty'] }}</p>
                            @endforelse
                        @endif
                    </section>
                @endforeach
            </div>
        @endif

        @if ($openCount !== null || $photos->isNotEmpty())
            <section class="ds-board__panel">
                <div class="ds-board__panel-head">
                    <h2>{{ $photosTitle }}</h2>
                    @if ($chips)
                        {{-- Part 65: holds --}}
                        <span class="ds-hold__chips">
                            @foreach (['all' => 'All open', 'hold' => '⏸ On hold', 'due' => 'Ends today or past'] as $k => $t)
                                <button type="button" wire:click="pickChip('{{ $k }}')" @class(['ds-hold__chip', 'is-on' => $chip === $k])>{{ $t }} · {{ $chips[$k] ?? 0 }}</button>
                            @endforeach
                            @if ($holdTypes->isNotEmpty())
                                <button type="button" class="ds-hold__put" wire:click="openHold">⏸ Put on hold</button>
                            @endif
                        </span>
                    @else
                        <span>{{ $openCount !== null ? trans_choice('{0} None open|{1} 1 open, newest first|[2,*] :count open, newest first', $openCount, ['count' => $openCount]) : 'Newest first' }}</span>
                    @endif
                </div>

                @if ($holdOpen)
                    <form class="ds-hold__form" wire:submit="putOnHold">
                        <b>⏸ Put on hold</b>
                        <div class="ds-hold__grid">
                            <label class="ds-hold__field"><span>Box number</span>
                                <input type="text" wire:model="holdCode" placeholder="CV00017" autocomplete="off">
                                @error('holdCode')<small class="is-err">{{ $message }}</small>@enderror
                                <label class="ds-hold__check"><input type="checkbox" wire:model="holdSet"> All boxes of the same customer (set)</label>
                            </label>
                            <div class="ds-hold__field"><span>Issue type (types that hold the box)</span>
                                @foreach ($holdTypes as $t)
                                    <label @class(['ds-hold__type', 'is-on' => $holdType === $t->id])>
                                        <input type="radio" wire:model.live="holdType" value="{{ $t->id }}">
                                        <span>{{ $t->issue_type }}</span>
                                        <small class="is-{{ $t->asked_by ?? 'office' }}">{{ \App\Support\Boxes\Holds::WHO[$t->asked_by] ?? 'Office' }}</small>
                                    </label>
                                @endforeach
                                @error('holdType')<small class="is-err">{{ $message }}</small>@enderror
                            </div>
                            <label class="ds-hold__field"><span>Until (empty: until released)</span>
                                <input type="date" wire:model="holdUntil" min="{{ now()->toDateString() }}">
                                @error('holdUntil')<small class="is-err">{{ $message }}</small>@enderror
                                @if (optional($holdTypes->firstWhere('id', $holdType))->asked_by === 'customer')
                                    <label class="ds-hold__check"><input type="checkbox" wire:model="holdTell"> Tell the receiver it is on hold (SMS)</label>
                                @endif
                            </label>
                            <label class="ds-hold__field"><span>Photos · at least 1, up to 5 (box + label, message, proof)</span>
                                <input type="file" wire:model="holdPhotos" accept="image/*" multiple>
                                <span class="ds-hold__thumbs">
                                    @foreach ($holdPhotos as $f)
                                        @if (method_exists($f, 'isPreviewable') && $f->isPreviewable())<img src="{{ $f->temporaryUrl() }}" alt="Photo {{ $loop->iteration }}">@endif
                                    @endforeach
                                </span>
                                <small wire:loading wire:target="holdPhotos">Uploading…</small>
                                @error('holdPhotos')<small class="is-err">{{ $message }}</small>@enderror
                                @error('holdPhotos.*')<small class="is-err">{{ $message }}</small>@enderror
                            </label>
                        </div>
                        <label class="ds-hold__field"><span>Remarks</span><input type="text" wire:model="holdNote" placeholder="Customer called, back from Manila on Dec 20"></label>
                        <span class="ds-hold__btns"><x-filament::button type="submit" wire:target="putOnHold,holdPhotos">Save · put on hold</x-filament::button><x-filament::button color="gray" outlined wire:click="closeHold">Cancel</x-filament::button></span>
                    </form>
                @endif

                @if ($photos->isEmpty())
                    <p class="ds-slider__empty">
                        <x-filament::icon icon="heroicon-m-check-circle" class="h-5 w-5" />
                        No open issues. Every reported box is resolved.
                    </p>
                @else
                    <div class="ds-slider"
                         wire:key="slider-{{ $photos->pluck('id')->join('-') }}"
                         x-data="{
                            index: 0,
                            count: {{ $photos->count() }},
                            perView: 4,
                            timer: null,
                            paused: false,
                            get last() { return Math.max(0, this.count - this.perView) },
                            init() {
                                this.measure();
                                window.addEventListener('resize', () => this.measure());
                                if (! window.matchMedia('(prefers-reduced-motion: reduce)').matches) {
                                    this.timer = setInterval(() => { if (! this.paused && ! document.hidden) this.next(true) }, 4000);
                                }
                            },
                            destroy() { clearInterval(this.timer) },
                            measure() {
                                const w = this.$refs.viewport.clientWidth;
                                this.perView = w < 520 ? 1 : w < 820 ? 2 : w < 1100 ? 3 : 4;
                                this.index = Math.min(this.index, this.last);
                            },
                            next(auto = false) { this.index = this.index >= this.last ? 0 : this.index + 1 },
                            prev() { this.index = this.index <= 0 ? this.last : this.index - 1 },
                         }"
                         x-on:mouseenter="paused = true"
                         x-on:mouseleave="paused = false"
                         x-on:focusin="paused = true"
                         x-on:focusout="paused = false"
                         role="region"
                         aria-roledescription="carousel"
                         aria-label="{{ $photosTitle }}">
                        <div class="ds-slider__viewport" x-ref="viewport">
                            <div class="ds-slider__track" x-bind:style="`transform: translateX(-${index * (100 / perView)}%)`">
                                @foreach ($photos as $i => $photo)
                                    <figure class="ds-slider__slide" x-bind:style="`flex-basis: ${100 / perView}%`" wire:key="issue-{{ $photo['id'] }}"
                                            role="group" aria-roledescription="slide" aria-label="{{ $i + 1 }} of {{ $photos->count() }}">
                                        <div class="ds-slider__card">
                                            <div class="ds-slider__photo">
                                                @if ($photo['url'])
                                                    <a data-ds-photo href="{{ $photo['url'] }}" target="_blank" rel="noopener"><img src="{{ $photo['url'] }}" alt="Photo of {{ $photo['title'] }}" loading="lazy"></a>
                                                @else
                                                    <span class="ds-board__photo-none">No photo</span>
                                                @endif
                                                <span class="ds-board__tag ds-board__tag--warn">{{ $photo['label'] }}</span>
                                            </div>
                                            @if ($photo['hold'] ?? null)
                                                <span @class(['ds-hold__band', 'is-due' => $photo['hold']['due']])>⏸ ON HOLD · {{ $photo['hold']['line'] }}</span>
                                            @endif
                                            <figcaption>
                                                <strong>{{ $photo['title'] }}</strong>
                                                <span>{{ $photo['meta'] }}</span>
                                                @if ($photo['note'] ?? null)
                                                    <span class="ds-slider__note">{{ $photo['note'] }}</span>
                                                @endif
                                            </figcaption>
                                            @if ($photo['hold'] ?? null)
                                                {{-- Part 65: a hold is released, extended or picked up, not resolved --}}
                                                <span class="ds-hold__acts">
                                                    @if ($photo['hold']['consolidator'] && ! $isAdmin)
                                                        <small>Only the Admin releases a consolidator’s hold.</small>
                                                    @else
                                                        @if ($photo['hold']['pickup'])
                                                            <x-filament::button size="sm" color="success" wire:click="releaseHold({{ $photo['id'] }}, 'picked')" wire:confirm="{{ $photo['title'] }} was picked up at the warehouse? It leaves the inventory.">Picked up</x-filament::button>
                                                        @endif
                                                        <x-filament::button size="sm" wire:click="releaseHold({{ $photo['id'] }})" wire:confirm="Release {{ $photo['title'] }}? It goes on the next trip of its route.">Release</x-filament::button>
                                                        <x-filament::button size="sm" color="gray" outlined wire:click="extendHold({{ $photo['id'] }})">Extend 1 week</x-filament::button>
                                                    @endif
                                                </span>
                                            @elseif (isset($photo['id']))
                                                <span class="ds-hold__acts">
                                                    <x-filament::button size="sm" color="success" outlined icon="heroicon-m-check"
                                                        wire:click="resolveIssue({{ $photo['id'] }})"
                                                        wire:confirm="Mark {{ $photo['title'] }} as resolved? It will leave the slider.">
                                                        Mark resolved
                                                    </x-filament::button>
                                                    @if (($photo['canHold'] ?? false) && $holdTypes->isNotEmpty())
                                                        <x-filament::button size="sm" color="warning" outlined wire:click="openHold({{ $photo['id'] }})">⏸ Hold</x-filament::button>
                                                    @endif
                                                </span>
                                            @endif
                                        </div>
                                    </figure>
                                @endforeach
                            </div>
                        </div>

                        <div class="ds-slider__controls" x-show="count > perView">
                            <button type="button" class="ds-slider__arrow" x-on:click="prev()" aria-label="Previous issues">
                                <x-filament::icon icon="heroicon-m-chevron-left" class="h-5 w-5" />
                            </button>
                            <span class="ds-slider__counter" x-show="last + 1 > 10" x-text="`${index + 1} / ${last + 1}`" aria-live="polite"></span>
                            <div class="ds-slider__dots" x-show="last + 1 <= 10">
                                <template x-for="n in last + 1" :key="n">
                                    <button type="button" class="ds-slider__dot" x-bind:class="{ 'is-active': n - 1 === index }"
                                            x-on:click="index = n - 1" x-bind:aria-label="`Go to slide ${n}`" x-bind:aria-current="n - 1 === index"></button>
                                </template>
                            </div>
                            <button type="button" class="ds-slider__arrow" x-on:click="next()" aria-label="Next issues">
                                <x-filament::icon icon="heroicon-m-chevron-right" class="h-5 w-5" />
                            </button>
                        </div>
                    </div>
                @endif
            </section>
        @endif
    </div>
</x-filament-widgets::widget>
DISPATCH_FILE_END_24

# ---------------------------------------------------------------- routes/console.php
mkdir -p 'routes'
cat > 'routes/console.php' <<'DISPATCH_FILE_END_25'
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

Artisan::command('connectors:send {--seconds=50}', function () {
    if (! \App\Support\Connectors\Recorder::ready()) {
        return;
    }
    \Illuminate\Support\Facades\Cache::put('connectors.schedule.seen', time(), 3600);
    $r = \App\Support\Connectors\Sender::run((int) $this->option('seconds'));
    ($r['sent'] || $r['released']) && $this->info("{$r['sent']} statuses sent ({$r['saved']} saved), {$r['released']} out of the hold.");
})->purpose('Settings → Consolidator connections: send the Outbox to the connectors (the scheduler runs it every minute)');

Schedule::command('photos:prune')->dailyAt('02:30')->skip(fn () => \App\Support\Dev\SystemSwitch::isOff());
Schedule::command('holds:due')->dailyAt('07:40')->skip(fn () => \App\Support\Dev\SystemSwitch::isOff()); // Part 65: holds that end today
Schedule::command('box-history:prune')->dailyAt('02:10')->skip(fn () => \App\Support\Dev\SystemSwitch::isOff()); // Part 60: Box history kept 1 year
Schedule::command('photos:work')->everyMinute()->withoutOverlapping(10)->skip(fn () => \App\Support\Dev\SystemSwitch::isOff());
Schedule::command('ai:work')->everyFifteenMinutes()->withoutOverlapping()->skip(fn () => \App\Support\Dev\SystemSwitch::isOff());
Schedule::command('aging:summary')->hourly()->withoutOverlapping()->skip(fn () => \App\Support\Dev\SystemSwitch::isOff());
Schedule::command('track:check')->everyFiveMinutes()->withoutOverlapping()->skip(fn () => \App\Support\Dev\SystemSwitch::isOff());
Schedule::command('sms:work')->everyFiveMinutes()->withoutOverlapping()->skip(fn () => \App\Support\Dev\SystemSwitch::isOff() || \App\Support\Dev\DbRefresh::testMode());
Schedule::command('track:summary')->dailyAt('18:00')->skip(fn () => \App\Support\Dev\SystemSwitch::isOff());
Schedule::command('photos:shrink')->everyTenMinutes()->withoutOverlapping()->skip(fn () => \App\Support\Dev\SystemSwitch::isOff());
Schedule::command('connectors:send')->everyMinute()->withoutOverlapping(10)->skip(fn () => \App\Support\Dev\SystemSwitch::isOff() || \App\Support\Dev\DbRefresh::testMode());
Schedule::command('hubcounts:check')->dailyAt('09:15')->skip(fn () => \App\Support\Dev\SystemSwitch::isOff());

// Part 49: the Developer panel's Health sees that the scheduler runs
Schedule::call(fn () => \Illuminate\Support\Facades\Cache::put('schedule.seen', time(), 7200))->everyMinute()->name('schedule-seen');

// Part 51: keep Reverb running when Live is set up (does nothing otherwise), and keep chats for the days set
Schedule::command('reverb:keep')->everyMinute()->withoutOverlapping(5)->runInBackground();
Schedule::command('chat:prune')->dailyAt('03:10')->skip(fn () => \App\Support\Dev\SystemSwitch::isOff());
DISPATCH_FILE_END_25

# ---------------------------------------------------------------- tests/Feature/BoxHoldsPart65Test.php
mkdir -p 'tests/Feature'
cat > 'tests/Feature/BoxHoldsPart65Test.php' <<'DISPATCH_FILE_END_26'
<?php

use App\Filament\Pages\Scaninvoice;
use App\Filament\Pages\Scanload;
use App\Filament\Resources\Invoiceissues\InvoiceissueResource;
use App\Filament\Shared\Widgets\ModuleBoard;
use App\Models\Boxes\BoxEvent;
use App\Models\Boxissue;
use App\Models\Container;
use App\Models\Invoice;
use App\Models\Invoiceissue;
use App\Models\Tripinvoice;
use App\Models\User;
use App\Support\Boxes\BoxEvents;
use App\Support\Boxes\Holds;
use App\Support\Inventory\FloorReasons;
use App\Support\Warehouses\Routes;
use Database\Seeders\DemoSeeder;
use Filament\Facades\Filament;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Illuminate\Http\UploadedFile;
use Illuminate\Support\Facades\Storage;
use Livewire\Livewire;

uses(RefreshDatabase::class);

beforeEach(function () {
    $this->seed(DemoSeeder::class);
    Storage::fake('public');
    Holds::forget();
    BoxEvents::forget();
    Filament::setCurrentPanel(Filament::getPanel('admin'));
    $this->admin = User::where('email', 'admin@example.com')->firstOrFail();
    $this->actingAs($this->admin);
    $this->notHome = Boxissue::create(['issue_type' => 'Hold · customer not home', 'holds_box' => true, 'asked_by' => 'customer']);
    $this->unpaid = Boxissue::create(['issue_type' => 'Hold · unpaid balance', 'holds_box' => true, 'asked_by' => 'consolidator']);
    $this->damaged = Boxissue::where('issue_type', 'Damaged box')->firstOrFail();
});

function holdBox(Invoice $box, Boxissue $type, ?string $until = null): Invoiceissue
{
    return Holds::put($box, $type, User::where('email', 'admin@example.com')->first(), $until, 'Customer called', ['invoiceissue-attachments/a.jpg'], false)->first();
}

it('puts a box on hold with photos only through a type that holds the box', function () {
    $box = Invoice::where('invoice', 'INV00007')->firstOrFail();
    expect(fn () => Holds::put($box, $this->notHome, $this->admin, null, '', [], false))->toThrow(InvalidArgumentException::class)
        ->and(fn () => Holds::put($box, $this->damaged, $this->admin, null, '', ['x.jpg'], false))->toThrow(InvalidArgumentException::class);

    $h = holdBox($box, $this->notHome, today()->addDays(12)->toDateString());
    expect($h->hold_status)->toBe('on')->and($h->attachment_pic)->toBe(['invoiceissue-attachments/a.jpg'])
        ->and(Holds::of($box)?->id)->toBe($h->id)
        ->and(BoxEvent::where('invoice_id', $box->id)->latest('id')->value('title'))->toBe('On hold: Hold · customer not home')
        ->and(Holds::line($h))->toContain('until '.today()->addDays(12)->format('M j'))->toContain('Customer');

    // on the floor for Why on floor, but not planned
    FloorReasons::flush();
    expect(FloorReasons::classify(null)[$box->id])->toBe('hold')
        ->and(Holds::exclude(Invoice::query())->pluck('invoice'))->not->toContain('INV00007');
});

it('refuses a box on hold at Load, and loads it again after Release', function () {
    $tripId = Tripinvoice::where('invoice', 'INV00004')->value('deliverylog_id');
    $h = holdBox(Invoice::where('invoice', 'INV00004')->firstOrFail(), $this->notHome);

    $load = Livewire::test(Scanload::class)->set('data.deliverylog_id', $tripId)->call('scan', 'INV00004')
        ->assertSet('lastStatus', 'danger');
    expect($load->get('lastMessage'))->toStartWith('ON HOLD · do not load')
        ->and($load->instance()->voiceText())->toBe('On hold. Put it aside.')
        ->and(Tripinvoice::where('invoice', 'INV00004')->value('is_loaded'))->toBeFalsy();

    Holds::release($h, $this->admin);
    Livewire::test(Scanload::class)->set('data.deliverylog_id', $tripId)->call('scan', 'INV00004')->assertSet('lastStatus', 'success');
});

it('shows H at Unload for a box on hold', function () {
    $c = Container::firstOrFail();
    $box = Invoice::where('container_id', $c->id)->where('is_verified', false)->firstOrFail();
    holdBox($box, $this->notHome);

    $page = Livewire::test(Scaninvoice::class)->set('data.container_id', $c->id)->call('scan', $box->invoice)->assertSet('lastStatus', 'success');
    expect($page->get('route')['code'])->toBe('H')->and($page->get('lastMessage'))->toStartWith('ON HOLD · put it in H');
});

it('lets only the Admin release a consolidator hold; picked up takes the box out', function () {
    $box = Invoice::where('invoice', 'INV00008')->firstOrFail();
    $h = holdBox($box, $this->unpaid);
    expect(Holds::canRelease($h->load('boxissue'), false))->toBeFalse()->and(Holds::canRelease($h, true))->toBeTrue();

    $seven = holdBox(Invoice::where('invoice', 'INV00007')->firstOrFail(), $this->notHome);
    Holds::release($seven, $this->admin, 'picked');
    expect($seven->fresh()->hold_status)->toBe('picked')
        ->and(\App\Models\Inventory::onFloor()->pluck('invoice'))->not->toContain('INV00007');
});

it('puts on hold from the Box issues board with a photo, then releases and extends there', function () {
    $w = Livewire::test(ModuleBoard::class, ['board' => 'issues', 'resource' => InvoiceissueResource::class])
        ->assertSee('⏸ On hold')->assertSee('⏸ Put on hold')
        ->call('openHold')->set('holdCode', 'INV00007')->set('holdType', $this->notHome->id)->set('holdSet', false)
        ->call('putOnHold')->assertHasErrors('holdPhotos')
        ->set('holdPhotos', [UploadedFile::fake()->image('box.jpg')])->set('holdUntil', today()->addDays(3)->toDateString())
        ->call('putOnHold')->assertHasNoErrors();

    $h = Invoiceissue::where('hold_status', 'on')->sole();
    expect($h->invoice)->toBe('INV00007')->and($h->attachment_pic)->toHaveCount(1);
    Storage::disk('public')->assertExists($h->attachment_pic[0]);

    $w->set('chip', 'hold')->assertSee('ON HOLD')->call('extendHold', $h->id);
    expect($h->fresh()->hold_until->toDateString())->toBe(today()->addDays(10)->toDateString());
    $w->call('releaseHold', $h->id);
    expect($h->fresh()->hold_status)->toBe('released');
});

it('keeps the hold types through a Database refresh and tells the office about holds that end today', function () {
    Holds::rememberTypes();
    Boxissue::query()->update(['holds_box' => false, 'asked_by' => null]);
    expect(Holds::reapplyTypes())->toBe(2)->and(Holds::types()->pluck('issue_type')->all())->toContain('Hold · unpaid balance');

    holdBox(Invoice::where('invoice', 'INV00007')->firstOrFail(), $this->notHome, today()->toDateString());
    $this->artisan('holds:due')->expectsOutputToContain('1 due')->assertSuccessful();
    expect($this->admin->notifications()->count())->toBeGreaterThan(0);
});
DISPATCH_FILE_END_26

# ---------------------------------------------------------------- tests/Feature/DamagedDeliveryTest.php
mkdir -p 'tests/Feature'
cat > 'tests/Feature/DamagedDeliveryTest.php' <<'DISPATCH_FILE_END_27'
<?php

use App\Enums\FailedDeliveryReason;
use App\Filament\Delivery\Pages\Dashboard;
use App\Filament\Pages\Redelivery;
use App\Http\Controllers\InvoiceController;
use App\Models\DeliveryAttempt;
use App\Models\DeliverySignature;
use App\Models\Deliverylog;
use App\Models\Invoice;
use App\Models\Invoiceissue;
use App\Models\Sms\SmsMessage;
use App\Models\Tripinvoice;
use App\Models\User;
use App\Services\TripAssignment;
use App\Support\Deliveries\NextTry;
use App\Support\Deliveries\SignedReceipt;
use App\Support\Sms\SmsSettings;
use Carbon\Carbon;
use Database\Seeders\DemoSeeder;
use Filament\Facades\Filament;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Illuminate\Http\Client\Request;
use Illuminate\Http\UploadedFile;
use Illuminate\Support\Facades\Http;
use Illuminate\Support\Facades\Storage;
use Livewire\Livewire;

uses(RefreshDatabase::class);

beforeEach(function () {
    $this->seed(DemoSeeder::class);
    Storage::fake('public');
    SignedReceipt::$fake = true;
    $this->driver = User::where('email', 'driver@example.com')->firstOrFail();
    $this->trip = Deliverylog::firstOrFail();
    $this->box = Tripinvoice::where('deliverylog_id', $this->trip->id)->where('is_delivered', false)->firstOrFail();
    Invoice::whereKey($this->box->invoice_id)->update(['receiver_mobile_no' => '0917 123 4567', 'receiver_name' => 'juan dela cruz']);
    $img = imagecreatetruecolor(120, 40);
    imageline($img, 5, 30, 110, 8, imagecolorallocate($img, 255, 255, 255));
    ob_start();
    imagepng($img);
    $this->sig = 'data:image/png;base64,'.base64_encode(ob_get_clean());
});

afterEach(fn () => SignedReceipt::$fake = false);

function driverPage()
{
    Filament::setCurrentPanel(Filament::getPanel('delivery'));
    test()->actingAs(test()->driver);

    return Livewire::test(Dashboard::class)->call('scan', test()->box->invoice)->call('startDeliver');
}

function photo(string $n = 'p.jpg')
{
    return UploadedFile::fake()->image($n, 800, 600);
}

it('hands over a damaged box: 2 photos, what is damaged, the receiver signs, office and receiver told', function () {
    SmsSettings::putKey('semaphore', 'sema-key');
    Http::fake(fn (Request $r) => Http::response([['message_id' => 1, 'status' => 'Pending']]));

    $page = driverPage()
        ->assertSet('signName', 'Juan Dela Cruz')->assertSee('Box condition')->assertSee('📄 Paper receipt')
        ->call('setCondition', 'damaged')->assertSet('receipt', 'phone')
        ->assertSee('Damaged: 2 photos needed')->assertSee('Damaged: the receiver signs on this phone')
        ->set('upload', photo())->call('savePhoto')
        ->assertSee('Take 2 photos');

    // one photo is not enough
    $page->call('confirmDelivered');
    expect($this->box->fresh()->is_delivered)->toBeFalse();

    $page->set('upload', photo('b.jpg'))->call('savePhoto')
        ->call('toggleDamage', 'torn')->call('toggleDamage', 'crushed')
        ->set('signName', 'Maria Dela Cruz')->set('signRel', 'Sibling')
        ->assertSee('Ask the receiver to sign')
        ->set('signature', $this->sig)
        ->assertSee('Delivered · damaged · signed · 2 photos')
        ->call('confirmDelivered')
        ->assertSee('📄 Show the receipt to the receiver');

    $box = $this->box->fresh();
    $s = DeliverySignature::firstOrFail();
    expect($box->is_delivered)->toBeTrue()
        ->and($s->why)->toBe('damaged')->and($s->recipient_name)->toBe('Maria Dela Cruz')->and($s->relationship)->toBe('Sibling')
        ->and($s->damage)->toBe(['torn', 'crushed'])->and($s->damageText())->toBe('Torn, Crushed')
        ->and(Storage::disk('public')->exists($s->signature))->toBeTrue()
        ->and($s->receipt_pdf)->toEndWith('.pdf')->and($s->receipt_jpg)->toEndWith('.jpg')
        ->and($box->delivery_picture)->toHaveCount(3)->and(collect($box->delivery_picture)->last())->toBe($s->receipt_jpg);

    $issue = Invoiceissue::findOrFail($s->invoiceissue_id);
    expect($issue->boxissue->issue_type)->toBe('Damaged on delivery')->and($issue->remarks)->toContain('Torn, Crushed')->toContain('Maria Dela Cruz');

    $sms = SmsMessage::where('kind', 'delivered_damaged')->firstOrFail();
    expect($sms->message)->toContain('Maria Dela Cruz')->toContain('torn, crushed')->toContain('/r/'.$s->token)
        ->and($s->fresh()->sms_message_id)->toBe($sms->id);
});

it('lets a receiver who cannot sign be written on the receipt', function () {
    driverPage()->call('setCondition', 'damaged')
        ->set('upload', photo())->call('savePhoto')->set('upload', photo('b.jpg'))->call('savePhoto')
        ->call('toggleDamage', 'wet')->set('cantSign', true)->call('confirmDelivered');

    expect(DeliverySignature::firstOrFail())->cant_sign->toBeTrue()->signature->toBeNull()
        ->and(SignedReceipt::html(DeliverySignature::first()))->toContain('The receiver could not sign.');
});

it('signs on the phone when there is no paper receipt, without a damage issue or text', function () {
    $page = driverPage()->set('upload', photo())->call('savePhoto')
        ->call('setReceipt', 'phone')->assertSee('Why no paper?')->assertSee('Left at the hub')
        ->set('signature', $this->sig)->assertSee('Tap why there is no paper');
    $page->call('confirmDelivered');
    expect($this->box->fresh()->is_delivered)->toBeFalse();

    $page->set('paperWhy', 'left_at_hub')->call('confirmDelivered');
    $s = DeliverySignature::firstOrFail();
    expect($this->box->fresh()->is_delivered)->toBeTrue()->and($s->why)->toBe('no_paper')->and($s->paper_reason)->toBe('left_at_hub')
        ->and($s->invoiceissue_id)->toBeNull()->and(SmsMessage::where('kind', 'delivered_damaged')->exists())->toBeFalse();
});

it('keeps the normal delivery with the paper receipt as it is', function () {
    driverPage()->set('upload', photo())->call('savePhoto')->assertSee('The receiver signs your paper receipt, like today.')
        ->assertSee('Delivered · 1 photo')->call('confirmDelivered');

    expect($this->box->fresh()->is_delivered)->toBeTrue()->and(DeliverySignature::count())->toBe(0);
});

it('fills only the blank lines of your own receipt', function () {
    $inv = Invoice::findOrFail($this->box->invoice_id);
    $plain = view('invoices.pdfinvoice', InvoiceController::receiptData($inv))->render();
    expect($plain)->not->toContain('checked')->not->toContain('data:image/png');

    driverPage()->call('setCondition', 'damaged')
        ->set('upload', photo())->call('savePhoto')->set('upload', photo('b.jpg'))->call('savePhoto')
        ->call('toggleDamage', 'torn')->set('signName', 'Maria Dela Cruz')->set('signRel', 'Sibling')->set('signature', $this->sig)
        ->call('confirmDelivered');
    $html = SignedReceipt::html(DeliverySignature::firstOrFail());

    // the same template: same text, only the blanks filled
    expect($html)->toContain('Acknowledgement Receipt')->toContain('STATUS OF THE BOX UPON DELIVERY')
        ->toContain('Maria Dela Cruz')->toContain('Sibling')->toContain('Damaged: Torn. The receiver saw the damage before signing.')
        ->toContain('data:image/png;base64,')->toContain(now()->format('M j, Y'))
        ->and(preg_match_all('/name="sixside"\s+checked/', $html))->toBe(2)
        ->and(preg_match_all('/name="good"\s+checked/', $html))->toBe(0);
});

it('opens the signed receipt from the SMS link', function () {
    driverPage()->set('upload', photo())->call('savePhoto')->call('setReceipt', 'phone')->set('paperWhy', 'no_more')
        ->set('signature', $this->sig)->call('confirmDelivered');
    $s = DeliverySignature::firstOrFail();
    auth()->logout();

    $this->get('/r/'.$s->token)->assertOk()->assertHeader('Content-Type', 'application/pdf');
    $this->get('/r/abcdefghij')->assertNotFound();
});

it('sets the next try from the reason, and the office takes over after 3 tries', function () {
    Carbon::setTestNow(Carbon::parse('2026-11-28 10:00')); // a Saturday: the next working day is Monday
    $t = app(TripAssignment::class);

    $a = $t->recordFailedAttempt($this->box, $this->driver, FailedDeliveryReason::NoOneHome, null, ['gate.jpg']);
    expect($a->next_try_on)->toStartWith('2026-11-30')->and($a->needs_office)->toBeFalse();

    $b = $t->recordFailedAttempt($this->box, $this->driver, FailedDeliveryReason::Rescheduled, 'Wednesday please', [], '2026-12-02');
    expect($b->next_try_on)->toStartWith('2026-12-02');

    $c = $t->recordFailedAttempt($this->box, $this->driver, FailedDeliveryReason::NoOneHome, null, ['gate.jpg']);
    expect($c->needs_office)->toBeTrue()->and($c->next_try_on)->toBeNull();

    expect(NextTry::plan(FailedDeliveryReason::Refused, 1)['office'])->toBeTrue()
        ->and(NextTry::plan(FailedDeliveryReason::AreaInaccessible, 1)['on']->toDateString())->toBe('2026-12-01');
    Carbon::setTestNow();
});

it('shows the next try when the driver cannot deliver, and the 2nd try after', function () {
    Filament::setCurrentPanel(Filament::getPanel('delivery'));
    $this->actingAs($this->driver);

    Livewire::test(Dashboard::class)->call('scan', $this->box->invoice)->call('startMiss')
        ->assertSee('Next try: '.NextTry::workday()->format('D M j'))
        ->set('reason', FailedDeliveryReason::Rescheduled->value)->assertSee('Which day did they ask for?')
        ->set('nextOn', NextTry::workday(null, 3)->toDateString())->assertSee('Next try: '.NextTry::workday(null, 3)->format('D M j'))
        ->set('note', 'Asked for later')
        ->call('saveMissed')
        ->call('scan', $this->box->invoice)->assertSee('2nd try')->assertSee('Last time')->assertSee('Asked for another day');

    expect(DeliveryAttempt::first()->next_try_on)->toStartWith(NextTry::workday(null, 3)->toDateString());
});

it('lists the boxes to try again for the office', function () {
    $admin = User::where('email', 'admin@example.com')->firstOrFail();
    $admin->assignRole('super_admin');
    $t = app(TripAssignment::class);
    $a = $t->recordFailedAttempt($this->box, $this->driver, FailedDeliveryReason::NoOneHome, null, ['gate.jpg']);
    $a->update(['next_try_on' => today()->toDateString()]);
    $other = Tripinvoice::where('deliverylog_id', $this->trip->id)->where('is_delivered', false)->where('id', '!=', $this->box->id)->firstOrFail();
    $b = $t->recordFailedAttempt($other, $this->driver, FailedDeliveryReason::AddressNotFound, 'No such street', ['street.jpg']);

    Filament::setCurrentPanel(Filament::getPanel('admin'));
    $this->actingAs($admin);
    $page = Livewire::test(Redelivery::class)
        ->assertSee('Due today')->assertSee('Needs office')->assertSee($this->box->invoice)->assertDontSee($other->invoice)
        ->call('setTab', 'office')->assertSee($other->invoice)->assertSee('Office decides');

    $page->call('setDay', $b->id, NextTry::workday()->toDateString());
    expect($b->fresh()->needs_office)->toBeFalse()->and($b->fresh()->next_try_on)->toStartWith(NextTry::workday()->toDateString());

    $page->call('close', $a->id);
    expect($a->fresh()->handled_at)->not->toBeNull()
        ->and(NextTry::open()->pluck('id')->all())->toBe([$b->id]);
});

it('does not let the driver deliver a box on hold (Part 65)', function () {
    $type = \App\Models\Boxissue::create(['issue_type' => 'Hold · customer not home', 'holds_box' => true, 'asked_by' => 'customer']);
    \App\Support\Boxes\Holds::put(Invoice::findOrFail($this->box->invoice_id), $type, User::where('email', 'admin@example.com')->first(), null, 'away', ['a.jpg'], false);

    driverPage()->set('upload', photo())->call('savePhoto')->call('confirmDelivered')->assertNotified('ON HOLD · do not deliver');
    expect($this->box->fresh()->is_delivered)->toBeFalse();
});
DISPATCH_FILE_END_27

echo "▶ Updating the database (keeps your data)"
php artisan migrate --force

echo "▶ Rebuilding the design"
npm run build

echo "▶ Clearing caches"
php artisan optimize:clear
php artisan queue:restart >/dev/null 2>&1 || true   # the worker picks up the new code

echo "▶ Running the tests"
php artisan test --filter='BoxHoldsPart65Test|DamagedDeliveryTest|WhyOnFloorPart64Test' || echo "Some tests failed — send the red text for help."

echo
echo "✓ Done. Backup: $BACKUP"
echo "  On the server after deploying:  php artisan optimize:clear && php artisan queue:restart"
echo "  Start the app with:  PHP_CLI_SERVER_WORKERS=4 php artisan serve   (or open https://dispatchsystem.test in Herd)"
