#!/usr/bin/env bash
#
# Dispatch System — Part 99i: Take trip odometer sheet shows
# Only the files changed in this step; the rest of your project is left as it is.
#
#   cd /var/www/vhosts/icargoxpress.net/wmsv2.icargoxpress.net   (or your project folder)
#   bash part99i-take-trip-fix.sh

set -euo pipefail
[ -f artisan ] || { echo "Run this from inside your DispatchSystem project folder (the one with 'artisan')."; exit 1; }

STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP="../DispatchSystem-backup-$STAMP.tar.gz"
echo "▶ Backing up the project to $BACKUP"
tar -czf "$BACKUP" --exclude=vendor --exclude=node_modules --exclude=storage/logs .

echo "▶ Writing 2 files"

# ---------------------------------------------------------------- app/Filament/Delivery/Pages/Dashboard.php
mkdir -p 'app/Filament/Delivery/Pages'
cat > 'app/Filament/Delivery/Pages/Dashboard.php' <<'DISPATCH_FILE_END_0'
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

    /** Part 86: the photos (paths) that came from the gallery, while the office allows it. */
    #[Locked]
    public array $galleryPhotos = [];

    /** Part 86: "Delivered at" (Y-m-d\\TH:i), taken from the gallery photo; the driver can change it. */
    public ?string $deliveredAt = null;

    /** @var TemporaryUploadedFile|null */
    public $upload = null;

    /** Part 96 (board 128b): the odometer photo at "I take the trip" / "Back at the hub". */
    public $odoUpload = null;

    public ?string $odoPhoto = null;

    public ?string $reason = null;

    public string $note = '';

    /** Just delivered: shows the green bar with Undo. */
    #[Locked]
    public ?int $justDelivered = null;

    #[Locked]
    public int $justPhotos = 0;

    public function mount(): void
    {
        // Part 87: signed in with the office's one-time code: make a new PIN first
        if (session('pin.must_set') && \App\Support\Auth\DriverPins::ready()) {
            $this->redirect(SetPin::getUrl());

            return;
        }
        if (request()->boolean('scan')) {
            $this->screen = 'scan';
        } elseif (request()->boolean('list')) {
            $this->screen = 'list';
        }
        if (! in_array($this->screen, ['home', 'list', 'scan'], true)) {
            $this->screen = 'home';
        }
    }

    /** Part 87 (board 123 · P1b): "Not now" on "Sign in faster next time?" (asked again in 14 days). */
    public function pinLater(): void
    {
        \Illuminate\Support\Facades\Cookie::queue(\App\Support\Auth\DriverPins::LATER_COOKIE, '1', 60 * 24 * 14);
        $this->pinAsked = true;
    }

    #[Locked]
    public bool $pinAsked = false;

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
        $this->reset('condition', 'damage', 'damageNote', 'receipt', 'paperWhy', 'signName', 'signRel', 'signature', 'cantSign', 'signLat', 'signLng', 'nextOn', 'galleryPhotos', 'deliveredAt');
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
        $this->reset('galleryPhotos', 'deliveredAt');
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

    /**
     * Part 86 (board 122): a photo picked from the gallery, only while the office allows it for this box.
     * $takenMs: when the photo was taken (read from the photo on the phone; null when it does not say).
     */
    public function saveGalleryPhoto(?int $takenMs = null): void
    {
        $box = $this->box();
        $allow = $box && $this->sheet === 'deliver' ? \App\Support\Deliveries\GalleryPhotos::forBox($this->driverTrip()->trip, $box->id) : null;
        if (! $allow) {
            $this->reset('upload');
            Notification::make()->title('Gallery photos are off')->body('Take the photo with the camera, or call the office.')->warning()->send();

            return;
        }
        $taken = $takenMs ? \Illuminate\Support\Carbon::createFromTimestampMs($takenMs)->setTimezone(config('app.timezone')) : null;
        if ($taken && $taken->lt(\App\Support\Deliveries\GalleryPhotos::earliest($this->driverTrip()->trip)->copy()->startOfMinute())) {
            $this->reset('upload');
            Notification::make()->title('Not used: this photo is from before the trip')
                ->body('Taken '.$taken->format('M j, g:i A').'. The trip left '.\App\Support\Deliveries\GalleryPhotos::earliest($this->driverTrip()->trip)->format('M j, g:i A').'.')->warning()->send();

            return;
        }

        $this->validate(['upload' => 'required|image|max:12288'], ['upload.image' => 'That file is not a photo.']);
        $path = $this->upload->store(\App\Support\Photos\Storage\PhotoFolders::dir('delivery', $box->invoice), 'public');
        PhotoShrinker::file('public', $path);
        $this->photos[] = $path;
        $this->galleryPhotos[] = $path;
        $this->reset('upload');
        if ($taken && $taken->lte(now()->addMinute())) {
            $current = $this->deliveredAt ? \Illuminate\Support\Carbon::parse($this->deliveredAt) : null;
            if (! $current || $taken->lt($current)) {
                $this->deliveredAt = $taken->format('Y-m-d\\TH:i'); // the earliest photo
            }
        }
    }

    public function removePhoto(int $index): void
    {
        if (isset($this->photos[$index])) {
            $this->galleryPhotos = array_values(array_diff($this->galleryPhotos, [$this->photos[$index]]));
            if ($this->galleryPhotos === []) {
                $this->deliveredAt = null;
            }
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
        // Part 86: gallery photos need the office's allow and a real delivery time
        $gallery = null;
        $at = null;
        if ($this->galleryPhotos !== []) {
            $gallery = \App\Support\Deliveries\GalleryPhotos::forBox($this->driverTrip()->trip, $box->id);
            if (! $gallery) {
                Notification::make()->title('Gallery photos are off now')->body('Remove them and take a photo with the camera, or call the office.')->warning()->send();

                return;
            }
            $at = $this->deliveredAt ? rescue(fn () => \Illuminate\Support\Carbon::parse($this->deliveredAt, config('app.timezone')), null, false) : null;
            if ($bad = \App\Support\Deliveries\GalleryPhotos::badTime($at, $this->driverTrip()->trip)) {
                Notification::make()->title($bad)->warning()->send();

                return;
            }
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
        app(TripAssignment::class)->markDelivered($box, $this->photos, null, $at);
        if ($gallery) {
            $n = count($this->galleryPhotos);
            \App\Support\Boxes\BoxEvents::log((int) $box->invoice_id, 'deliver', 'Gallery photo'.($gallery->allowedBy ? ' · allowed by '.\App\Support\People\People::name($gallery->allowedBy) : ''), [
                'result' => 'info', 'code' => $box->invoice, 'ref_type' => 'gallery_allow', 'ref_id' => $gallery->id,
                'detail' => $n.' '.str('photo')->plural($n).' from the gallery · delivered '.$at->format('M j, g:i A').' · saved '.now()->format('g:i A').' · '.$gallery->reason,
            ]);
        }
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

    /** Part 96: the odometer photo, uploaded before tapping "I take the trip" / "Back at the hub". */
    public function saveOdoPhoto(): void
    {
        $trip = $this->driverTrip()->trip;
        if (! $trip || ! $this->odoUpload) {
            return;
        }
        $this->validate(['odoUpload' => 'required|image|max:12288'], ['odoUpload.image' => 'That file is not a photo.']);
        $dir = \App\Support\Photos\Storage\PhotoFolders::dir('odometer', (string) $trip->trip_number);
        $path = $this->odoUpload->store($dir, 'public');
        PhotoShrinker::file('public', $path);
        $this->odoPhoto = $path;
        $this->reset('odoUpload');
    }

    /** Part 96: a number typed in the odometer sheet, or null (Skip). */
    protected function odoNumber(mixed $odometer): ?int
    {
        $n = (int) preg_replace('/\D/', '', (string) $odometer);

        return $n > 0 ? $n : null;
    }

    /** "I take the trip": the leadman confirms the box count; the trip is on the road. Part 96: with the odometer (optional). */
    public function takeTrip(mixed $odometer = null): void
    {
        $trip = $this->driverTrip()->trip;
        if (! $trip) {
            return;
        }
        if (! \App\Support\TripFlow::canTake($trip, Auth::user())) {
            // Part 99i: say why, not nothing
            $lead = \App\Support\TripFlow::crew($trip)->first(fn ($c) => \App\Support\TripFlow::isLead($c));
            Notification::make()->title('You can’t take this trip')
                ->body($lead ? 'Only the leadman ('.($lead->user?->first_name ?? 'leadman').') takes the trip.' : 'You are not on this trip’s crew. Ask the office to add you.')
                ->warning()->send();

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
        if (($km = $this->odoNumber($odometer)) && ($why = \App\Support\Trips\Odometer::problem($trip, 'start', $km))) {
            Notification::make()->title('Check the odometer')->body($why)->warning()->send();

            return;
        }
        \App\Support\TripFlow::take($trip, Auth::user());
        if ($km && $trip->fresh()->taken_at) {
            \App\Support\Trips\Odometer::set($trip->fresh(), 'start', $km, $this->odoPhoto);
        }
        $this->odoPhoto = null;
        Notification::make()->title('Trip '.$trip->trip_number.' is yours · '.$trip->fresh()->taken_boxes.' boxes')->body('Drive safe. Customers see you are on the way.')->success()->send();
    }

    /** "Back at the hub": boxes not delivered are scanned back; then the trip closes by itself. Part 96: with the odometer (optional). */
    public function backAtHub(mixed $odometer = null): void
    {
        $trip = $this->driverTrip()->trip;
        if (! $trip) {
            return;
        }
        if (($km = $this->odoNumber($odometer)) && ($why = \App\Support\Trips\Odometer::problem($trip, 'end', $km))) {
            Notification::make()->title('Check the odometer')->body($why)->warning()->send();

            return;
        }
        if ($km) {
            \App\Support\Trips\Odometer::set($trip, 'end', $km, $this->odoPhoto);
        }
        $this->odoPhoto = null;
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
            // Part 86: gallery photos only while the office allows them
            'galleryTrip' => $galleryTrip = $has ? \App\Support\Deliveries\GalleryPhotos::active($trip->trip) : null,
            'gallery' => $galleryTrip && $box && $this->sheet === 'deliver' && $galleryTrip->allowsBox($box->id) ? $galleryTrip : null,
            'galleryIdx' => array_keys(array_intersect($this->photos, $this->galleryPhotos)),
            'atMin' => \App\Support\Deliveries\GalleryPhotos::earliest($trip->trip)->format('Y-m-d\\TH:i'),
            'atMax' => now()->format('Y-m-d\\TH:i'),
            'just' => $this->justDelivered ? $trip->boxes()->find($this->justDelivered) : null,
            // Part 87: ask once to set a PIN (email + password stays the default)
            'pinOffer' => $this->screen === 'home' && ! $this->sheet && ! $this->pinAsked && \App\Support\Auth\DriverPins::ready()
                && ! request()->cookie(\App\Support\Auth\DriverPins::LATER_COOKIE) && ! \App\Support\Auth\DriverPins::hasPin(Auth::user()),
            'pinUrl' => \App\Support\Auth\DriverPins::ready() ? SetPin::getUrl() : null,
            // Part 88: a copy in the phone's memory of who signs in here, for after Sign out
            'pinToken' => \App\Support\Auth\DriverPins::ready() && \App\Support\Auth\DriverPins::hasPin(Auth::user()) ? \App\Support\Auth\DriverPins::token(Auth::user()) : null,
            'pinWho' => (string) request()->cookie(\App\Support\Auth\DriverPins::WHO_COOKIE),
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
DISPATCH_FILE_END_0

# ---------------------------------------------------------------- resources/views/filament/delivery/partials/odometer-sheet.blade.php
mkdir -p 'resources/views/filament/delivery/partials'
cat > 'resources/views/filament/delivery/partials/odometer-sheet.blade.php' <<'DISPATCH_FILE_END_1'
{{--
    Part 96 (board 128b): "Odometer now" before "I take the trip" (start) and "Back at the hub" (end).
    The number and a photo are optional: Skip does what the button did before.
    $kind: start | end · $label: the button · $call: takeTrip | backAtHub · $secondary: the end button's look
--}}
@php($start = (int) ($trip->odo_start ?? 0))
<div x-data="{
        open: false, km: '', busy: false, photo: false, failed: false,
        start: {{ $start }}, kind: @js($kind),
        get n() { return parseInt(String(this.km).replace(/\D/g, '')) || 0 },
        get smaller() { return this.kind === 'end' && this.start > 0 && this.n > 0 && this.n < this.start },
        async shot(e) {
            const file = e.target.files[0]; if (! file) return;
            this.busy = true; this.failed = false;
            const out = window.dsShrinkPhoto ? await window.dsShrinkPhoto(file) : file;
            $wire.upload('odoUpload', out, () => $wire.saveOdoPhoto().then(() => { this.photo = true; this.busy = false }), () => { this.failed = true; this.busy = false });
            e.target.value = '';
        },
     }">
    <button type="button" @class(['ds-sa__secondary' => $secondary ?? false, 'ds-sa__primary' => ! ($secondary ?? false)]) style="width: 100%" x-on:click="open = true">{{ $label }}</button>

    <template x-teleport="body">
        <div x-show="open" x-cloak>
            {{-- Part 99i: above the driver app (.ds-sa.ds-dr is z-index 32); it was hidden behind it --}}
            <div x-on:click="open = false" style="position: fixed; inset: 0; z-index: 44; background: rgb(0 0 0 / 0.45)"></div>
            <div class="ds-sa__sheet" style="z-index: 45; color: #eef3f6" x-bind:style="document.documentElement.dataset.appTheme === 'light' ? 'z-index: 45; color: #0e2433' : 'z-index: 45; color: #eef3f6'" wire:key="odo-{{ $kind }}-{{ $trip->id }}">
                <span class="ds-sa__grab"></span>
                <span class="ds-dr__sheethead">
                    <small style="opacity: .7">Trip {{ $trip->trip_number }}{{ $trip->truck?->plate_no ? ' · '.$trip->truck->plate_no : '' }}</small>
                    <strong>Odometer now</strong>
                    <span>{{ $hint }}</span>
                </span>
                <div style="display: grid; grid-template-columns: 1fr auto; gap: .6rem; align-items: stretch">
                    <label style="display: flex; align-items: baseline; gap: .4rem; padding: .7rem 1rem; border-radius: 1rem; background: rgb(255 255 255 / .06)"
                           x-bind:style="smaller ? 'box-shadow: inset 0 0 0 2px #e5534b' : ''">
                        <input type="text" inputmode="numeric" autocomplete="off" x-model="km" placeholder="{{ $start && $kind === 'end' ? number_format($start) : '45,210' }}"
                               style="width: 100%; border: 0; background: transparent; color: inherit; font-size: 1.9rem; font-weight: 800; letter-spacing: .02em; outline: none">
                        <small style="opacity: .7">km</small>
                    </label>
                    <label style="display: flex; align-items: center; justify-content: center; min-width: 5.5rem; padding: 0 .8rem; border-radius: 1rem; background: rgb(255 255 255 / .1); font-weight: 700; font-size: .9rem; cursor: pointer">
                        <input type="file" accept="image/*" capture="environment" class="sr-only" x-on:change="shot($event)">
                        <span x-show="! busy && ! photo">📷 photo</span>
                        <span x-show="busy" x-cloak>…</span>
                        <span x-show="! busy && photo" x-cloak>✓ photo</span>
                    </label>
                </div>
                <p x-show="smaller" x-cloak style="margin: 0; color: #ff8a80; font-weight: 700">This number is smaller than when you left ({{ number_format($start) }}). Check the odometer again.</p>
                <p x-show="failed" x-cloak class="ds-sa__err">The photo did not upload. Try again, or go on without it.</p>
                <button type="button" class="ds-sa__primary" x-bind:disabled="smaller || busy" x-bind:style="smaller || busy ? 'opacity:.45' : ''"
                        x-on:click="open = false; $wire.{{ $call }}(n || null)">✓ {{ $label }}</button>
                <button type="button" class="ds-sa__secondary" x-on:click="open = false; $wire.{{ $call }}(null)">Skip · no odometer</button>
            </div>
        </div>
    </template>
</div>
DISPATCH_FILE_END_1

echo "▶ Clearing caches"
php artisan optimize:clear
php artisan queue:restart >/dev/null 2>&1 || true   # the worker picks up the new code

echo "▶ Running the tests"
php artisan test --filter="Odometer|DriverApp" || echo "Some tests failed — send the red text for help."

echo
echo "✓ Done. Backup: $BACKUP"
