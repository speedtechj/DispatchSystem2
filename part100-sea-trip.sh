#!/usr/bin/env bash
#
# Dispatch System — Part 100: sea trip take / left / back
# Only the files changed in this step; the rest of your project is left as it is.
#
#   cd /var/www/vhosts/icargoxpress.net/wmsv2.icargoxpress.net   (or your project folder)
#   bash part100-sea-trip.sh

set -euo pipefail
[ -f artisan ] || { echo "Run this from inside your DispatchSystem project folder (the one with 'artisan')."; exit 1; }

STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP="../DispatchSystem-backup-$STAMP.tar.gz"
echo "▶ Backing up the project to $BACKUP"
tar -czf "$BACKUP" --exclude=vendor --exclude=node_modules --exclude=storage/logs .

echo "▶ Writing 12 files"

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
        // Part 100 (board 136): back from the port: the boxes are on the sea shipment, so the trip closes and the truck is free
        if (\App\Support\Shipping\Shipments::backFromPort($trip) && $trip->fresh()->is_active) {
            \App\Support\TripFlow::release($trip->fresh(), 'done', auto: true);
        }
        $closed = ! $trip->fresh()->is_active;
        Notification::make()->title($closed ? 'Trip done · truck released' : 'Back at the hub')
            ->body($closed ? (($sea = \App\Support\Shipping\Shipments::backFromPort($trip)) ? 'The boxes go on with sea shipment '.$sea->code.'.' : 'Every box is delivered or returned.') : 'Give the boxes not delivered to the hub: they are scanned back with Return boxes. Then the trip closes by itself.')->success()->send();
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
            // Part 100 (board 136): a container / LCL trip: the truck comes back from the port, the boxes go on with the ship
            'seaBack' => $has ? \App\Support\Shipping\Shipments::backFromPort($trip->trip)?->code : null,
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

# ---------------------------------------------------------------- app/Filament/Shared/Shipping/SeaShipmentPage.php
mkdir -p 'app/Filament/Shared/Shipping'
cat > 'app/Filament/Shared/Shipping/SeaShipmentPage.php' <<'DISPATCH_FILE_END_1'
<?php

namespace App\Filament\Shared\Shipping;

use App\Models\Shipping\SeaShipment;
use App\Models\Shipping\WrongHubBox;
use App\Support\Boxes\BoxSets;
use App\Support\Photos\PhotoShrinker;
use App\Support\Shipping\Shipments;
use App\Support\Tracking\Tracker;
use Filament\Facades\Filament;
use Filament\Notifications\Notification;
use Filament\Pages\Page;
use Illuminate\Contracts\Support\Htmlable;
use Illuminate\Support\Facades\Auth;
use Livewire\Attributes\Locked;
use Livewire\Attributes\Url;
use Livewire\WithFileUploads;

/** One sea shipment: its steps, details, port check, cost, and receiving at the partner hub. */
abstract class SeaShipmentPage extends Page
{
    use WithFileUploads;

    protected string $view = 'filament.shipping.detail';

    protected static bool $shouldRegisterNavigation = false;

    protected static ?string $slug = 'sea-shipment';

    /** Partner hub panel: may only press Arrived, Picked up and finish receiving. */
    protected static bool $hubSide = false;

    #[Url(as: 'shipment')]
    #[Locked]
    public int $shipmentId = 0;

    public array $f = [];

    public $sealPhoto = null;

    public $receipt = null;

    /** The "Change trip" list is open. */
    public bool $changing = false;

    public string $changeSearch = '';

    public static function canAccess(): bool
    {
        return Shipments::ready() && parent::canAccess();
    }

    public function mount(): void
    {
        $this->shipmentId = (int) request()->query('shipment', $this->shipmentId);
        $s = $this->shipment();
        abort_unless($s, 404);
        $this->fillForm($s);
    }

    protected function shipment(): ?SeaShipment
    {
        $hub = Tracker::hubFor(Auth::user(), Filament::getCurrentPanel()?->getId());
        $mine = (int) Auth::user()?->logistichub_id;
        $q = Shipments::visible($hub)->when(static::$hubSide, fn ($q) => $q->where(fn ($q) => $q->where('logistichub_id', $mine)
            ->when(Shipments::stopsReady(), fn ($q) => $q->orWhereIn('id', \App\Models\Shipping\SeaShipmentStop::where('logistichub_id', $mine)->select('sea_shipment_id')))));

        return $q->find($this->shipmentId);
    }

    protected function fillForm(SeaShipment $s): void
    {
        $lcl = \App\Support\Shipping\SeaTrucks::ready() ? ['forwarder', 'waybill_no', 'charge_basis', 'charge_rate', 'hand_over_at', 'pick_up_at'] : [];
        if (\Illuminate\Support\Facades\Schema::hasColumn('sea_shipments', 'forwarder_id')) {
            $lcl = array_merge($lcl, ['forwarder_id', 'hand_over_branch_id', 'pick_up_branch_id']);
        }
        foreach (array_merge(['mode', 'van_no', 'van_size', 'seal_no', 'shipping_line', 'vessel', 'voyage', 'bl_no', 'port_from', 'port_to', 'port_check', 'port_count', 'port_reason', 'cost_freight', 'cost_trucking', 'cost_port', 'cost_other', 'note'], $lcl) as $k) {
            $this->f[$k] = (string) ($s->{$k} ?? '');
        }
        $this->truckCost = \App\Support\Shipping\SeaTrucks::ready()
            ? \App\Support\Shipping\SeaTrucks::trucks($s)->mapWithKeys(fn ($t) => [$t['tripId'] => $t['cost'] !== null ? (string) $t['cost'] : ''])->all() : [];
        $this->f['etd'] = $s->etd?->toDateString() ?? '';
        $this->f['eta'] = $s->eta?->toDateString() ?? '';
    }

    public function getTitle(): string|Htmlable
    {
        $s = $this->shipment();

        return $s ? $s->code.' → '.($s->hub?->hub_name ?? '') : 'Sea shipment';
    }

    public function save(): void
    {
        abort_if(static::$hubSide, 403);
        $s = $this->shipment();
        abort_unless($s, 404);
        foreach (['cost_freight', 'cost_trucking', 'cost_port', 'cost_other', 'charge_rate'] as $k) {
            if (array_key_exists($k, $this->f)) {
                $this->f[$k] = str_replace([',', '₱', ' '], '', (string) $this->f[$k]);
            }
        }
        $this->validate([
            'f.mode' => 'required|in:'.implode(',', array_keys(Shipments::MODES)),
            'f.port_check' => 'required|in:'.implode(',', array_keys(Shipments::PORT_CHECKS)),
            'f.van_no' => 'nullable|string|max:20', 'f.van_size' => 'nullable|string|max:10', 'f.seal_no' => 'nullable|string|max:30',
            'f.shipping_line' => 'nullable|string|max:80', 'f.vessel' => 'nullable|string|max:80', 'f.voyage' => 'nullable|string|max:30', 'f.bl_no' => 'nullable|string|max:40',
            'f.port_from' => 'nullable|string|max:80', 'f.port_to' => 'nullable|string|max:80', 'f.etd' => 'nullable|date', 'f.eta' => 'nullable|date',
            'f.port_count' => 'nullable|integer|min:0|max:100000', 'f.port_reason' => 'nullable|string|max:200',
            'f.cost_freight' => 'nullable|numeric|min:0', 'f.cost_trucking' => 'nullable|numeric|min:0', 'f.cost_port' => 'nullable|numeric|min:0', 'f.cost_other' => 'nullable|numeric|min:0',
            'f.note' => 'nullable|string|max:500',
            'f.forwarder' => 'nullable|string|max:80', 'f.waybill_no' => 'nullable|string|max:40', 'f.charge_basis' => 'nullable|in:'.implode(',', array_keys(Shipments::CHARGES)),
            'f.charge_rate' => 'nullable|numeric|min:0', 'f.hand_over_at' => 'nullable|string|max:160', 'f.pick_up_at' => 'nullable|string|max:160',
            'f.forwarder_id' => 'nullable|integer', 'f.hand_over_branch_id' => 'nullable|integer', 'f.pick_up_branch_id' => 'nullable|integer',
            'sealPhoto' => 'nullable|image|max:12288', 'receipt' => 'nullable|image|max:12288',
        ]);
        $data = collect($this->f)->map(fn ($v) => $v === '' ? null : $v)->all();
        // board 64: the forwarder and its branches come from Settings → Forwarders; the text follows them
        if (! empty($data['forwarder_id']) && ($fw = \App\Models\Shipping\Forwarder::find($data['forwarder_id']))) {
            $data['forwarder'] = $fw->name;
            foreach (['hand_over_branch_id' => 'hand_over_at', 'pick_up_branch_id' => 'pick_up_at'] as $id => $text) {
                $b = ! empty($data[$id]) ? \App\Models\Shipping\ForwarderBranch::where('forwarder_id', $fw->id)->find($data[$id]) : null;
                $data[$id] = $b?->id;
                if ($b) {
                    $data[$text] = $b->line();
                }
            }
        }
        if ($data['port_count'] !== null && (int) $data['port_count'] !== (int) $s->port_count) {
            $data['port_by'] = Auth::id();
            $data['port_at'] = now();
        }
        foreach (['sealPhoto' => 'seal_photo', 'receipt' => 'port_receipt'] as $prop => $col) {
            if ($this->{$prop}) {
                $path = $this->{$prop}->store(\App\Support\Photos\Storage\PhotoFolders::dir('shipments', $s->code ?? null), 'public');
                PhotoShrinker::file('public', $path);
                $data[$col] = $path;
                $this->{$prop} = null;
            }
        }
        $s->update($data);
        Notification::make()->title('Saved')->success()->send();
    }

    public function advance(): void
    {
        $s = $this->shipment();
        abort_unless($s, 404);
        $to = Shipments::next($s);
        if (! $to || ($to === 'received')) {
            return;
        }
        if (static::$hubSide && ! in_array($to, ['arrived', 'picked_up'], true)) {
            abort(403);
        }
        if (! Shipments::move($s, $to)) {
            Notification::make()->title('Not yet')->body(implode(' ', Shipments::blockers($s, $to)))->warning()->send();

            return;
        }
        Notification::make()->title(Shipments::label($s->fresh(), $to))->success()->send();
    }

    public function openChange(bool $open = true): void
    {
        $this->changing = $open && ! static::$hubSide;
        $this->changeSearch = '';
    }

    public function changeTrip(int $tripId): void
    {
        abort_if(static::$hubSide, 403);
        $s = $this->shipment();
        $trip = Shipments::tripsFor(Tracker::hubFor(Auth::user(), Filament::getCurrentPanel()?->getId()), true)->firstWhere('id', $tripId);
        if ($s && $trip && Shipments::changeTrip($s, $trip)) {
            $this->changing = false;
            Notification::make()->title($s->fresh()->code.' now uses trip '.$trip->trip_number)->success()->send();
        }
    }

    /** Part 100 (board 136): Mark as left, from the sea shipment page (office). */
    public function markLeftAction(): \Filament\Actions\Action
    {
        return \Filament\Actions\Action::make('markLeft')
            ->modalHeading(fn (array $arguments) => 'Mark trip '.(\App\Models\Deliverylog::find($arguments['trip'] ?? 0)?->trip_number).' as left?')
            ->modalDescription('For a trip with no Driver app (rental truck, driver without phone). The trip goes to On the road and the consolidator gets In transit with this time.')
            ->schema([
                \Filament\Forms\Components\DateTimePicker::make('at')->label('Left at')->seconds(false)->default(now())->maxDate(now()->addMinutes(5))->required(),
                \Filament\Forms\Components\Textarea::make('why')->label('Why')->rows(2)->maxLength(200)->required()->placeholder('e.g. rental truck, the driver has no app'),
            ])
            ->modalSubmitActionLabel('✓ Yes, mark as left')
            ->action(function (array $data, array $arguments): void {
                abort_if(static::$hubSide, 403);
                $s = $this->shipment();
                $trip = $s ? Shipments::notTaken($s)->firstWhere('id', (int) ($arguments['trip'] ?? 0)) : null;
                if (! $trip) {
                    Notification::make()->title('That trip was already taken')->warning()->send();

                    return;
                }
                \App\Support\Trips\NotTaken::markLeft($trip, \Illuminate\Support\Carbon::parse($data['at']), (string) $data['why'], Auth::user());
                Notification::make()->title('Trip '.$trip->trip_number.' marked as left')->body('Now you can mark Truck to port.')->success()->send();
            });
    }

    public function removeShipment(): void
    {
        abort_if(static::$hubSide, 403);
        $s = $this->shipment();
        if ($s && Shipments::remove($s)) {
            Notification::make()->title($s->code.' removed')->body('Trip '.$s->trip?->trip_number.' and its boxes stay as they are.')->success()->send();
            $this->redirect(str_replace('SeaShipment', 'SeaShipments', static::class)::getUrl());
        }
    }

    public function finishReceiving(): void
    {
        $s = $this->shipment();
        abort_unless($s && in_array($s->status, ['sailed', 'arrived', 'picked_up'], true), 404);
        abort_unless(static::$hubSide || Tracker::hubFor(Auth::user(), Filament::getCurrentPanel()?->getId()) === null, 403);
        $hubId = static::$hubSide ? (int) Auth::user()?->logistichub_id : null;
        $stop = $hubId ? Shipments::stopFor($s, $hubId) : Shipments::currentStop($s);
        abort_unless($stop && ! $stop->received_at && $this->isTurnOf($s, $stop), 403);
        $made = Shipments::finishReceiving($s, null, (int) $stop->logistichub_id);
        $next = Shipments::currentStop($s->fresh());
        Notification::make()->title(($stop->hub?->hub_name ?? $s->code).' received'.($next ? ' · passed on to '.$next->hub?->hub_name : ''))
            ->body($made ? "{$made} missing ".str('box')->plural($made).': an Invoice Issue was opened for each.' : 'Every box arrived.')->success()->send();
    }

    /** Every stop before this one is received (one container, more hubs). */
    protected function isTurnOf(SeaShipment $s, \App\Models\Shipping\SeaShipmentStop $stop): bool
    {
        return Shipments::stops($s)->every(fn ($x) => $x->stop >= $stop->stop || $x->received_at);
    }

    /** While preparing: put another hub's trip in this container (it unloads after the others). */
    public function addStop(int $tripId): void
    {
        abort_if(static::$hubSide, 403);
        $s = $this->shipment();
        $trip = Shipments::tripsFor(Tracker::hubFor(Auth::user(), Filament::getCurrentPanel()?->getId()), true)->firstWhere('id', $tripId);
        if (! $s || ! $trip) {
            return;
        }
        if ($clash = Shipments::portClash([$s->trip, $trip])) {
            Notification::make()->title('Different ports: '.implode(' and ', $clash))->body('One container goes to one port. Make another sea shipment for that trip.')->warning()->send();

            return;
        }
        if (Shipments::addStop($s, $trip)) {
            $this->changing = false;
            Notification::make()->title('Trip '.$trip->trip_number.' ('.$trip->destination?->hub_name.') is now in this container')->success()->send();
        }
    }

    public function removeStop(int $tripId): void
    {
        abort_if(static::$hubSide, 403);
        $s = $this->shipment();
        if ($s && Shipments::removeStop($s, $tripId)) {
            Notification::make()->title('Trip taken out of this container')->body('The trip and its boxes stay as they are.')->success()->send();
        }
    }

    public bool $adding = false;

    /** Board 62: Container, RoRo or LCL, from the buttons at the top (until the truck leaves). */
    public function setMode(string $mode): void
    {
        abort_if(static::$hubSide, 403);
        $s = $this->shipment();
        if (! $s || ! array_key_exists($mode, Shipments::MODES) || ! in_array($s->status, ['preparing', 'sealed'], true)) {
            return;
        }
        $s->update(match ($mode) {
            'roro' => ['mode' => 'roro', 'port_check' => 'off', 'port_reason' => $s->port_reason ?: 'RoRo: the truck drives onto the ferry'],
            'lcl' => ['mode' => 'lcl', 'port_check' => 'count'],
            default => ['mode' => 'container', 'port_check' => $s->port_check === 'off' && $s->mode === 'roro' ? 'count' : $s->port_check],
        });
        $this->fillForm($s->fresh());
    }

    /** Board 64: pick the forwarder; its usual rate fills in. */
    public function pickForwarder(int $id): void
    {
        abort_if(static::$hubSide, 403);
        $fw = \App\Models\Shipping\Forwarder::find($id);
        if (! $fw) {
            return;
        }
        $this->f['forwarder_id'] = (string) $fw->id;
        $this->f['forwarder'] = $fw->name;
        $this->f['charge_basis'] = $this->f['charge_basis'] ?: (string) $fw->charge_basis;
        $this->f['charge_rate'] = $this->f['charge_rate'] ?: (string) ($fw->charge_rate ?? '');
        $mine = $fw->branches()->pluck('id')->map(fn ($i) => (string) $i)->all();
        foreach (['hand_over_branch_id', 'pick_up_branch_id'] as $k) {
            if (! in_array((string) ($this->f[$k] ?? ''), $mine, true)) {
                $this->f[$k] = '';
            }
        }
    }

    /** Board 64: ＋ New branch for the chosen forwarder, right from the shipment. */
    public function newBranchAction(): \Filament\Actions\Action
    {
        return \Filament\Actions\Action::make('newBranch')->modalWidth('lg')
            ->modalHeading(fn () => 'New branch · '.(\App\Models\Shipping\Forwarder::find((int) ($this->f['forwarder_id'] ?? 0))?->name ?? ''))
            ->schema([
                \Filament\Forms\Components\Select::make('for')->label('Use it as')->options(['pick_up_branch_id' => 'Pick up at (the hub goes here)', 'hand_over_branch_id' => 'Hand over at (our truck goes here)'])->default('pick_up_branch_id')->required(),
                \Filament\Forms\Components\TextInput::make('name')->label('Branch')->required()->maxLength(80)->placeholder('Cebu · Pier 3'),
                \Filament\Forms\Components\TextInput::make('address')->maxLength(200),
                \Filament\Forms\Components\TextInput::make('hours')->maxLength(60)->placeholder('8 AM–5 PM'),
                \Filament\Forms\Components\TextInput::make('phone')->label('Contact no.')->maxLength(40),
            ])
            ->action(function (array $data) {
                $fid = (int) ($this->f['forwarder_id'] ?? 0);
                if (static::$hubSide || ! $fid) {
                    return;
                }
                $b = \App\Models\Shipping\ForwarderBranch::create(['forwarder_id' => $fid] + collect($data)->only(['name', 'address', 'hours', 'phone'])->all());
                $this->f[$data['for']] = (string) $b->id;
                Notification::make()->title($b->name.' added to the forwarder')->body('Press Save to keep it on this shipment.')->success()->send();
            });
    }

    /** "+ Add a second truck" list is open. */
    public bool $second = false;

    /** truck picked for a trip in that list */
    public array $secondTruck = [];

    public function useSecondTruck(int $tripId): void
    {
        abort_if(static::$hubSide, 403);
        $s = $this->shipment();
        $truck = (int) ($this->secondTruck[$tripId] ?? 0) ?: null;
        if ($s && \App\Support\Shipping\SeaTrucks::ownTruck($s, $tripId, $truck)) {
            $this->second = false;
            Notification::make()->title('Second truck added')->success()->send();
        } else {
            Notification::make()->title('Pick the truck for that trip first')->warning()->send();
        }
    }

    /** Board 62: this trip goes with the main truck. */
    public function goWithMain(int $tripId): void
    {
        abort_if(static::$hubSide, 403);
        $s = $this->shipment();
        if ($s && \App\Support\Shipping\SeaTrucks::goWithMain($s, $tripId)) {
            Notification::make()->title('It goes with the main truck now')->body('Load it on the main truck\'s trip in the Scan app.')->success()->send();
        }
    }

    /** Board 62: this trip keeps its own truck (a second truck). */
    public function ownTruck(int $tripId): void
    {
        abort_if(static::$hubSide, 403);
        $s = $this->shipment();
        if ($s && \App\Support\Shipping\SeaTrucks::ownTruck($s, $tripId)) {
            Notification::make()->title('Second truck: this trip uses its own truck')->success()->send();
        } else {
            Notification::make()->title('This trip has no truck of its own')->body('Give the trip a truck first (Delivery trips), then press this again.')->warning()->send();
        }
    }

    /** @var array<int, string> trucking per truck trip */
    public array $truckCost = [];

    public function saveTruckCost(int $tripId): void
    {
        abort_if(static::$hubSide, 403);
        $s = $this->shipment();
        $v = str_replace([',', '₱', ' '], '', (string) ($this->truckCost[$tripId] ?? ''));
        if (! $s || ($v !== '' && ! is_numeric($v))) {
            return;
        }
        \App\Support\Shipping\SeaTrucks::setCost($s, $tripId, $v === '' ? null : (float) $v);
        $this->fillForm($s->fresh());
        Notification::make()->title('Trucking saved')->success()->send();
    }

    public function openAdd(bool $open = true): void
    {
        $this->adding = $open && ! static::$hubSide;
        $this->changing = false;
        $this->changeSearch = '';
    }

    protected function getViewData(): array
    {
        $s = $this->shipment();
        $to = Shipments::next($s);

        return [
            's' => $s,
            'steps' => Shipments::steps($s),
            'stepKeys' => array_keys(Shipments::steps($s)),
            'next' => $to,
            'nextLabel' => $to ? Shipments::label($s, $to) : null,
            'blockers' => $to && $to !== 'received' ? Shipments::blockers($s, $to) : [],
            'counts' => Shipments::counts($s),
            'track' => Shipments::trackText($s),
            // Part 100 (board 136): trips nobody took yet (Truck to port waits for them)
            'notTaken' => ! static::$hubSide && in_array($s->status, ['preparing', 'sealed'], true) ? Shipments::notTaken($s) : collect(),
            'takenTrip' => ! static::$hubSide && in_array($s->status, ['preparing', 'sealed', 'to_port'], true) && $s->trip?->taken_at ? $s->trip : null,
            'openSets' => \App\Models\Deliverylog::whereIn('id', Shipments::tripIds($s))->get()->flatMap(fn ($t) => BoxSets::openOnTrip($t))->all(),
            'stops' => $stops = Shipments::stops($s),
            'wrong' => WrongHubBox::with('invoice', 'correctHub')->where('sea_shipment_id', $s->id)->get(),
            'modes' => Shipments::MODES,
            'charges' => Shipments::CHARGES,
            'forwarders' => \Illuminate\Support\Facades\Schema::hasTable('forwarders') ? \App\Models\Shipping\Forwarder::with('branches')->where(fn ($q) => $q->where('is_active', true)->orWhere('id', (int) ($this->f['forwarder_id'] ?? 0)))->orderBy('name')->get() : collect(),
            'ports' => \Illuminate\Support\Facades\Schema::hasTable('ports') ? \App\Models\Shipping\Port::where('is_active', true)->orderBy('name')->pluck('name') : collect(),
            'stopBoxes' => \App\Models\Tripinvoice::whereIn('deliverylog_id', Shipments::tripIds($s))->selectRaw('deliverylog_id, count(*) n')->groupBy('deliverylog_id')->pluck('n', 'deliverylog_id'),
            'hubTrucks' => $this->second ? \App\Models\Truck::where('is_active', 1)->where('logistichub_id', $s->trip?->logistichub_id)->orderBy('plate_no')->pluck('plate_no', 'id') : collect(),
            'trucks' => $trucks = \App\Support\Shipping\SeaTrucks::ready() ? \App\Support\Shipping\SeaTrucks::trucks($s) : collect(),
            'canTruck' => ! static::$hubSide && \App\Support\Shipping\SeaTrucks::ready() && \App\Support\Shipping\SeaTrucks::canChange($s),
            'carrierPlate' => fn ($st) => \App\Support\Shipping\SeaTrucks::ready() ? $trucks->first(fn ($t) => $t['stops']->contains('deliverylog_id', $st->deliverylog_id))['plate'] ?? null : null,
            'rides' => fn ($st) => \App\Support\Shipping\SeaTrucks::ready() && $st->exists && \App\Support\Shipping\SeaTrucks::rides($s, $st),
            'checks' => Shipments::PORT_CHECKS,
            'hubSide' => static::$hubSide,
            'canPress' => $to && $to !== 'received' && (! static::$hubSide || in_array($to, ['arrived', 'picked_up'], true)),
            'receiveStop' => $rs = in_array($s->status, ['sailed', 'arrived', 'picked_up'], true) && (static::$hubSide || Tracker::hubFor(Auth::user(), Filament::getCurrentPanel()?->getId()) === null)
                ? (static::$hubSide ? Shipments::stopFor($s, (int) Auth::user()?->logistichub_id) : Shipments::currentStop($s)) : null,
            'canReceive' => $rs && ! $rs->received_at && $this->isTurnOf($s, $rs),
            'nextAfter' => $rs ? $stops->first(fn ($x) => $x->stop > $rs->stop && ! $x->received_at)?->hub?->hub_name : null,
            'addTrips' => $this->adding ? Shipments::tripsFor(Tracker::hubFor(Auth::user(), Filament::getCurrentPanel()?->getId()))->filter(fn ($t) => ! Shipments::portClash([$s->trip, $t])) : collect(),
            'whenOf' => fn ($st) => Shipments::when($s, $st),
            'changeTrips' => $this->changing ? Shipments::tripsFor(Tracker::hubFor(Auth::user(), Filament::getCurrentPanel()?->getId()))
                ->filter(fn ($t) => $this->changeSearch === '' || collect(preg_split('/\s+/', mb_strtolower(trim($this->changeSearch))))->filter()
                    ->every(fn ($w) => str_contains(mb_strtolower($t->trip_number.' '.$t->destination?->hub_name.' '.$t->truck?->plate_no), $w)))->take(20) : collect(),
        ];
    }
}
DISPATCH_FILE_END_1

# ---------------------------------------------------------------- app/Filament/Shared/Trips/TripActions.php
mkdir -p 'app/Filament/Shared/Trips'
cat > 'app/Filament/Shared/Trips/TripActions.php' <<'DISPATCH_FILE_END_2'
<?php

namespace App\Filament\Shared\Trips;

use App\Models\Deliverylog;
use App\Models\User;
use App\Support\TripFlow;
use Filament\Actions\Action;
use Filament\Forms\Components\CheckboxList;
use Filament\Forms\Components\Select;
use Filament\Notifications\Notification;
use Filament\Schemas\Components\Text;
use Filament\Support\Icons\Heroicon;
use Filament\Tables\Columns\TextColumn;
use Illuminate\Support\Facades\Auth;

/** Trip steps on the trip lists: the step column, "Crew on this trip" and "Release truck now". */
class TripActions
{
    public static function stageColumn(): TextColumn
    {
        return TextColumn::make('trip_stage')
            ->label('Step')
            ->badge()
            ->visible(fn () => TripFlow::ready())
            ->getStateUsing(fn (Deliverylog $record) => TripFlow::label($record))
            ->color(fn (Deliverylog $record) => TripFlow::STAGES[TripFlow::stage($record)][2] ?? 'gray')
            ->description(fn (Deliverylog $record) => match (TripFlow::stage($record)) {
                'road' => $record->taken_at ? 'Taken '.$record->taken_at->format('g:i A').($record->taken_boxes !== null ? ' · '.$record->taken_boxes.' boxes' : '') : null,
                'back' => TripFlow::left($record).' to return',
                'closed' => $record->closed_at ? ($record->release_reason === 'auto' ? 'Released by itself ' : 'Released ').$record->closed_at->format('M j g:i A') : null,
                default => null,
            });
    }

    /** Crew people that can be put on a trip (of this hub when the person works at a partner hub). */
    protected static function crewOptions(Deliverylog $trip): array
    {
        $hub = Auth::user()?->logistichub_id;

        return User::with('workposition')->where('is_crew', true)->where('is_active', true)
            ->when(\Filament\Facades\Filament::getCurrentPanel()?->getId() === 'company' && $hub, fn ($q) => $q->where('logistichub_id', $hub))
            ->orderBy('first_name')->get()
            ->mapWithKeys(fn (User $u) => [$u->id => $u->full_name.($u->workposition ? ' · '.$u->workposition->position_description : '')])->all();
    }

    public static function crew(): Action
    {
        return Action::make('tripCrew')
            ->label('Crew on this trip')
            ->icon(Heroicon::UserGroup)
            ->color('gray')
            ->visible(fn (Deliverylog $record) => TripFlow::ready() && $record->is_active)
            ->modalHeading(fn (Deliverylog $record) => 'Crew on trip '.$record->trip_number)
            ->modalDescription('Copied from the truck team. Change it for this trip only: the truck team stays the same.')
            ->fillForm(fn (Deliverylog $record) => ['crew' => TripFlow::crew($record)->pluck('user_id')->all()])
            ->schema(fn (Deliverylog $record) => [
                CheckboxList::make('crew')->label('On this trip')->options(static::crewOptions($record))->columns(2)->required()->searchable(),
                Select::make('reason')->label('Why someone else today (if you change the team)')->options(TripFlow::SWAP_REASONS),
            ])
            ->action(function (Deliverylog $record, array $data): void {
                TripFlow::setCrew($record, $data['crew'] ?? [], $data['reason'] ?? null);
                Notification::make()->title('Crew saved for trip '.$record->trip_number)->body(TripFlow::crew($record)->map(fn ($c) => $c->user?->full_name)->join(', '))->success()->send();
            });
    }

    /**
     * Part 100 (board 136): the office marks a trip as left when nobody can press I take the trip
     * (rental truck, driver without the app). The consolidator gets In transit with this time.
     */
    public static function markLeft(): Action
    {
        return Action::make('markLeft')
            ->label('Mark as left…')
            ->icon(Heroicon::Truck)
            ->color('gray')
            ->visible(fn (Deliverylog $record) => TripFlow::ready() && $record->is_active && $record->is_lock && ! $record->taken_at && ! $record->back_at
                && \App\Support\Trips\TripRules::isOffice(\Illuminate\Support\Facades\Auth::user()))
            ->modalHeading(fn (Deliverylog $record) => 'Mark trip '.$record->trip_number.' as left?')
            ->modalDescription('For a trip with no Driver app (rental truck, driver without phone). The trip goes to On the road and the consolidator gets In transit with this time.')
            ->schema([
                \Filament\Forms\Components\DateTimePicker::make('at')->label('Left at')->seconds(false)->default(now())->maxDate(now()->addMinutes(5))->required(),
                \Filament\Forms\Components\Textarea::make('why')->label('Why')->rows(2)->maxLength(200)->required()->placeholder('e.g. rental truck, the driver has no app'),
            ])
            ->modalSubmitActionLabel('✓ Yes, mark as left')
            ->action(function (Deliverylog $record, array $data): void {
                \App\Support\Trips\NotTaken::markLeft($record, \Illuminate\Support\Carbon::parse($data['at']), (string) $data['why'], \Illuminate\Support\Facades\Auth::user());
                Notification::make()->title('Trip '.$record->trip_number.' marked as left')->body('On the road since '.\Illuminate\Support\Carbon::parse($data['at'])->format('M j, g:i A').'.')->success()->send();
            });
    }

    /** Backup: release the truck by hand, with a reason. Normally the trip closes by itself. */
    public static function release(): Action
    {
        return Action::make('releasetruct')
            ->label('Release truck now')
            ->icon(Heroicon::Truck)
            ->color('info')
            ->visible(fn (Deliverylog $record) => $record->is_active && $record->truck_id)
            ->modalHeading(fn (Deliverylog $record) => 'Release the truck of trip '.$record->trip_number.'?')
            ->schema(fn (Deliverylog $record) => array_filter([
                ($left = TripFlow::ready() ? TripFlow::left($record) : 0) ? Text::make($left.' '.str('box')->plural($left).' still on the trip (not delivered or returned). Normally the truck releases itself when they are done.') : null,
                // Part 66: boxes never scanned at Load
                ($nl = TripFlow::notLoaded($record)->count()) ? Text::make('⚠ '.$nl.' '.str('box')->plural($nl).' never scanned at Load: '.TripFlow::notLoaded($record)->limit(6)->pluck('invoice')->join(', ').($nl > 6 ? ' …' : '').'. Were they on the truck?') : null,
                $nl ? \Filament\Forms\Components\Toggle::make('unload_unscanned')->label('They are still in the warehouse: take them off this trip (back on the floor)')->default(true)
                    ->helperText('Off: they stay on this closed trip and show as “Trip over, not loaded” in Inventory › Why on floor.') : null,
                Select::make('reason')->label('Why now')->options(TripFlow::RELEASE_REASONS)->default('done')->required(),
            ]))
            ->action(function (Deliverylog $record, array $data): void {
                $off = ($data['unload_unscanned'] ?? false) ? TripFlow::unloadUnscanned($record) : 0;
                TripFlow::release($record, $data['reason'] ?? 'done');
                Notification::make()->title('Truck released · trip '.$record->trip_number.' closed')
                    ->body($off ? $off.' '.str('box')->plural($off).' not scanned at Load went back on the floor.' : null)->success()->send();
            });
    }
}
DISPATCH_FILE_END_2

# ---------------------------------------------------------------- app/Filament/Shared/Trips/TripPage.php
mkdir -p 'app/Filament/Shared/Trips'
cat > 'app/Filament/Shared/Trips/TripPage.php' <<'DISPATCH_FILE_END_3'
<?php

namespace App\Filament\Shared\Trips;

use App\Models\Deliverylog;
use App\Models\Tripinvoice;
use App\Support\TripFlow;
use App\Support\Tracking\Tracker;
use Filament\Actions\Action;
use Filament\Facades\Filament;
use Filament\Notifications\Notification;
use Filament\Pages\Page;
use Filament\Support\Icons\Heroicon;
use Illuminate\Contracts\Support\Htmlable;
use Illuminate\Support\Facades\Auth;
use Livewire\Attributes\Url;

/** One trip on one page: its step, truck, boxes, who took it, the crew, warnings, release and the next trip. */
class TripPage extends Page
{
    protected string $view = 'filament.trips.trip';

    protected static ?string $slug = 'trip';

    protected static bool $shouldRegisterNavigation = false;

    #[Url(as: 'trip')]
    public ?int $tripId = null;

    public static function canAccess(): bool
    {
        return TripFlow::ready() && Tracker::hubFor(Auth::user(), Filament::getCurrentPanel()?->getId()) !== false;
    }

    public static function urlFor(Deliverylog $trip): ?string
    {
        return static::canAccess() ? static::getUrl(['trip' => $trip->id]) : null;
    }

    public function mount(): void
    {
        abort_unless($this->trip(), 404);
    }

    public function trip(): ?Deliverylog
    {
        $hub = Tracker::hubFor(Auth::user(), Filament::getCurrentPanel()?->getId());
        $trip = $this->tripId ? Deliverylog::with('truck', 'destination')->find($this->tripId) : null;
        if (! $trip || $hub === false) {
            return null;
        }

        return $hub === null || (int) $trip->logistichub_id === $hub || (int) $trip->assigned_to === $hub ? $trip : null;
    }

    public function getTitle(): string|Htmlable
    {
        $t = $this->trip();

        return 'Trip '.$t?->trip_number;
    }

    protected function getHeaderActions(): array
    {
        $trip = $this->trip();
        if (! $trip) {
            return [];
        }

        return [
            // Lock the trip: only here, and only when ready (all boxes loaded, truck here, lead man set); see Trip rules
            Action::make('lock')
                ->label(fn () => \App\Support\Trips\TripLock::isReady($trip) ? 'Lock trip' : 'Lock trip (not ready)')
                ->color(fn () => \App\Support\Trips\TripLock::isReady($trip) ? 'primary' : 'gray')
                ->icon(Heroicon::LockClosed)
                ->visible(fn () => $trip->is_active && ! $trip->is_lock && in_array(TripFlow::stage($trip), ['planned', 'loading'], true))
                ->requiresConfirmation()
                ->modalHeading('Lock trip '.$trip->trip_number)
                ->modalDescription(function () use ($trip): string {
                    if (\App\Support\Trips\TripLock::isReady($trip)) {
                        return 'Every check is green. The leadman sees "Trip ready" and takes the trip; no more boxes join.';
                    }
                    $need = \App\Support\Trips\TripRules::need(\App\Support\Trips\TripLock::RULE, Auth::user());

                    return 'Not ready: '.\App\Support\Trips\TripLock::missing($trip).'. '.match ($need) {
                        'office' => 'Only the office can lock it now: this asks Admin or Super admin.',
                        'reason' => 'Pick why you lock it anyway (saved in Overrides).',
                        default => 'You can lock it anyway.',
                    };
                })
                ->schema(fn () => ! \App\Support\Trips\TripLock::isReady($trip) && \App\Support\Trips\TripRules::need(\App\Support\Trips\TripLock::RULE, Auth::user()) === 'reason'
                    ? [\Filament\Forms\Components\Select::make('reason')->label('Why')->options(array_combine(\App\Support\Trips\TripRules::reasons(), \App\Support\Trips\TripRules::reasons()))->required()]
                    : [])
                ->modalSubmitActionLabel(fn () => ! \App\Support\Trips\TripLock::isReady($trip) && \App\Support\Trips\TripRules::need(\App\Support\Trips\TripLock::RULE, Auth::user()) === 'office' ? 'Ask the office' : 'Lock trip')
                ->action(function (array $data) use ($trip): void {
                    $r = \App\Support\Trips\TripLock::lock($trip, Auth::user(), $data['reason'] ?? null);
                    $r === 'office'
                        ? Notification::make()->title('Asked the office to lock '.$trip->trip_number)->body('It locks when an admin approves (Overrides).')->warning()->send()
                        : Notification::make()->title('Trip '.$trip->trip_number.' is locked')->body('The leadman sees "Trip ready".')->success()->send();
                }),
            TripActions::markLeft()->record($trip), // Part 100
            TripActions::crew()->record($trip),
            TripActions::release()->record($trip),
            Action::make('boxes')
                ->label('Boxes & edit')
                ->color('gray')
                ->icon(Heroicon::PencilSquare)
                ->url(fn () => $this->editUrl($trip)),
        ];
    }

    protected function editUrl(Deliverylog $trip): ?string
    {
        $resource = collect(Filament::getCurrentPanel()?->getResources() ?? [])->first(fn ($r) => $r::getModel() === Deliverylog::class);

        return $resource && $resource::hasPage('edit') ? $resource::getUrl('edit', ['record' => $trip]) : null;
    }

    protected function getViewData(): array
    {
        $trip = $this->trip();
        $stage = TripFlow::stage($trip);
        $rows = TripFlow::boxes($trip);
        $total = (clone $rows)->count();
        $loaded = Tripinvoice::where('deliverylog_id', $trip->id)->where('is_loaded', true)->count();
        $delivered = (clone $rows)->where('is_delivered', true)->count();
        $left = TripFlow::left($trip);
        $before = TripFlow::waitsFor($trip);
        $next = TripFlow::nextAfter($trip);
        $taker = $trip->taken_by ? \App\Models\User::find($trip->taken_by) : null;

        $warnings = [];
        if ($before) {
            $bl = TripFlow::left($before);
            $warnings[] = ['tone' => 'warn', 'text' => 'Truck '.$trip->truck?->plate_no.' is still on trip '.$before->trip_number.($bl ? ' ('.$bl.' '.str('box')->plural($bl).' not delivered or returned)' : '').'. '.$trip->trip_number.' starts when it closes.'];
        }
        if ($stage === 'ready' && $trip->ready_at?->lt(now()->subMinutes(30))) {
            $warnings[] = ['tone' => 'warn', 'text' => 'Ready since '.$trip->ready_at->format('g:i A').' · nobody took the trip yet.'];
        }
        if ($stage === 'back' && $left) {
            $warnings[] = ['tone' => 'warn', 'text' => $left.' '.str('box')->plural($left).' not returned yet: scan them back with Return boxes. Then the trip closes by itself.'];
        }
        if ($stage === 'closed') {
            $warnings[] = ['tone' => 'ok', 'text' => '✓ Closed'.($trip->closed_at ? ' '.$trip->closed_at->format('M j g:i A') : '').': '.($trip->release_reason === 'auto' ? 'every box delivered or returned. The truck was released by itself.' : 'released by the office · '.(TripFlow::RELEASE_REASONS[$trip->release_reason] ?? 'trip done').'.')];
        }

        $keys = array_keys(TripFlow::STAGES);
        $flow = array_values(array_diff($keys, ['waiting']));
        $at = array_search($stage === 'waiting' ? 'planned' : $stage, $flow, true);

        return [
            'trip' => $trip,
            'stage' => $stage,
            'steps' => collect($flow)->map(fn ($k, $i) => ['n' => $i + 1, 'label' => TripFlow::STAGES[$k][0], 'who' => TripFlow::STAGES[$k][1], 'state' => $stage === 'closed' || $i < $at ? 'done' : ($i === $at ? 'now' : 'todo')])->all(),
            'truckState' => match ($stage) {
                'waiting' => 'In use on '.$before?->trip_number,
                'closed' => $next ? 'On the next trip '.$next->trip_number : 'Free',
                'road' => 'On the road', 'back' => 'Back at the hub', default => 'On this trip',
            },
            'boxes' => match ($stage) {
                'planned', 'waiting' => $total.' on the trip',
                'loading', 'ready' => $loaded.' of '.$total.' loaded',
                'road' => $delivered.' of '.$total.' delivered',
                'back' => $delivered.' delivered · '.$left.' to return',
                default => $delivered.' delivered',
            },
            'took' => $trip->taken_at ? ($taker?->first_name ?? 'Crew').' · '.$trip->taken_at->format('g:i A').($trip->taken_boxes !== null ? ' · '.$trip->taken_boxes.' boxes' : '') : null,
            'crew' => TripFlow::crew($trip),
            'lockChecks' => $trip->is_active && ! $trip->is_lock && in_array($stage, ['planned', 'loading'], true) ? \App\Support\Trips\TripLock::checks($trip) : null,
            'autoLock' => \App\Support\Trips\TripLock::autoOnTake(),
            'warnings' => $warnings,
            'next' => $next,
            'nextBoxes' => $next ? TripFlow::boxes($next)->count() : 0,
            'stageInfo' => TripFlow::STAGES[$stage],
            'rental' => $trip->truck?->isRental() ? [
                'company' => $trip->truck->rentalCompany?->name, 'driver' => $trip->rental_driver,
                'cost' => $trip->rental_cost, 'rate' => $trip->rental_rate,
                'perBox' => $trip->rental_cost && $total ? round($trip->rental_cost / $total) : null,
            ] : null,
        ];
    }
}
DISPATCH_FILE_END_3

# ---------------------------------------------------------------- app/Livewire/TripNotTaken.php
mkdir -p 'app/Livewire'
cat > 'app/Livewire/TripNotTaken.php' <<'DISPATCH_FILE_END_4'
<?php

namespace App\Livewire;

use App\Models\Deliverylog;
use App\Support\Trips\NotTaken;
use Filament\Notifications\Notification;
use Illuminate\Support\Carbon;
use Illuminate\Support\Collection;
use Illuminate\Support\Facades\Auth;
use Livewire\Attributes\Locked;
use Livewire\Component;

/**
 * Part 93 (board 129): the popup "trips are ready but not taken by the driver", on every page of
 * Admin, Warehouse and Partner hub (own hub's trips only). Checks every 2 minutes.
 */
class TripNotTaken extends Component
{
    #[Locked]
    public string $panel = 'admin';

    /** The trip being marked as left (the confirm step). */
    public ?int $leaving = null;

    public string $leftAt = '';

    public string $why = '';

    public function mount(string $panel): void
    {
        $this->panel = array_key_exists($panel, NotTaken::PANELS) ? $panel : 'admin';
    }

    protected function rows(): Collection
    {
        // Part 100: in Admin and Warehouse everyone works as the main hub (same as Part 99b),
        // even when their account is linked to a partner hub; the Company panel shows its own hub's trips
        $hub = in_array($this->panel, ['admin', 'warehouse'], true)
            ? \App\Models\Logistichub::where(fn ($q) => $q->where('is_company', false)->orWhereNull('is_company'))->pluck('id')->map(fn ($i) => (int) $i)->all()
            : (int) Auth::user()?->logistichub_id;

        return NotTaken::on($this->panel) && $hub ? NotTaken::trips($hub) : collect();
    }

    /** ✕: shows again after "Show again every". */
    public function closePopup(): void
    {
        NotTaken::snooze(Auth::id(), NotTaken::settings()['every'], $this->rows()->pluck('id')->all());
        $this->leaving = null;
    }

    /** Open the trip: the popup steps aside (until "Show again every") so the trip page can be used. */
    public function openTrip(int $id): void
    {
        $url = $this->rows()->contains('id', $id) ? NotTaken::tripUrl($this->panel, $id) : null;
        if ($url) {
            $this->closePopup();
            $this->redirect($url);
        }
    }

    public function remind(): void
    {
        NotTaken::snooze(Auth::id(), NotTaken::REMIND, $this->rows()->pluck('id')->all());
        $this->leaving = null;
    }

    public function startLeft(int $id): void
    {
        if (! $this->rows()->contains('id', $id)) {
            return;
        }
        $this->leaving = $id;
        $this->leftAt = now()->format('Y-m-d\TH:i');
        $this->why = '';
        $this->resetErrorBag();
    }

    public function cancelLeft(): void
    {
        $this->leaving = null;
        $this->resetErrorBag();
    }

    public function markLeft(): void
    {
        $row = $this->rows()->firstWhere('id', $this->leaving);
        $trip = $row ? Deliverylog::find($row['id']) : null;
        if (! $trip) {
            $this->leaving = null;

            return;
        }
        $this->resetErrorBag();
        $at = rescue(fn () => Carbon::parse($this->leftAt), null, false);
        if (! $at) {
            $this->addError('leftAt', 'Enter when the truck left.');
        } elseif ($at->gt(now()->addMinute())) {
            $this->addError('leftAt', 'Left at can’t be later than now.');
        }
        if (trim($this->why) === '') {
            $this->addError('why', 'Write why the office marks it as left.');
        }
        if ($this->getErrorBag()->isNotEmpty()) {
            return;
        }
        NotTaken::markLeft($trip, $at, mb_substr($this->why, 0, 200), Auth::user());
        Notification::make()->title('Trip '.$trip->trip_number.' marked as left')
            ->body('It is On the road. “Out for delivery” is sent. Written in the trip history.')->success()->send();
        $this->leaving = null;
        $this->why = '';
    }

    public function render()
    {
        $rows = $this->rows();
        $show = $rows->isNotEmpty() && ($this->leaving !== null || ! NotTaken::snoozed(Auth::id(), $rows->pluck('id')->all()));

        return view('livewire.trip-not-taken', [
            'rows' => $rows,
            'show' => $show,
            'leavingRow' => $this->leaving ? $rows->firstWhere('id', $this->leaving) : null,
            'every' => NotTaken::settings()['every'],
        ]);
    }
}
DISPATCH_FILE_END_4

# ---------------------------------------------------------------- app/Support/Shipping/SeaTrucks.php
mkdir -p 'app/Support/Shipping'
cat > 'app/Support/Shipping/SeaTrucks.php' <<'DISPATCH_FILE_END_5'
<?php

namespace App\Support\Shipping;

use App\Models\Deliverylog;
use App\Models\Shipping\SeaShipment;
use App\Models\Shipping\SeaShipmentStop;
use App\Models\Tripinvoice;
use App\Models\TripCrew;
use Illuminate\Support\Collection;
use Illuminate\Support\Facades\Auth;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schema;

/**
 * Board 62: the trucks of a sea shipment. All its trips (one per partner hub) go with the main truck
 * (the truck of its main trip) unless a trip keeps its own truck (a second truck).
 * Only the carrying trip is loaded, driven and seen in the Driver app; the others "go with" it.
 */
class SeaTrucks
{
    public static function ready(): bool
    {
        static $ready;

        return $ready ??= Shipments::stopsReady() && Schema::hasColumn('sea_shipment_stops', 'carrier_trip_id');
    }

    /** The trip whose truck carries this stop. */
    public static function carrierOf(SeaShipment $s, SeaShipmentStop $stop): int
    {
        return (int) ($stop->carrier_trip_id ?: $s->deliverylog_id);
    }

    public static function rides(SeaShipment $s, SeaShipmentStop $stop): bool
    {
        return static::carrierOf($s, $stop) !== (int) $stop->deliverylog_id;
    }

    /**
     * Trips that go with another trip's truck and are still on their way (not received).
     *
     * @return list<int>
     */
    public static function riderTripIds(): array
    {
        if (! static::ready()) {
            return [];
        }

        return (DB::table('sea_shipment_stops as st')->join('sea_shipments as s', 's.id', '=', 'st.sea_shipment_id')
            ->whereNull('st.received_at')->where('s.status', '!=', 'received')
            ->whereRaw('coalesce(st.carrier_trip_id, s.deliverylog_id) <> st.deliverylog_id')
            ->pluck('st.deliverylog_id')->map(fn ($i) => (int) $i)->all());
    }

    /** @var array<int, list<int>> riders per app instance (request), for tables */
    protected static array $riderCache = [];

    /** Rider trips for a list (one question per request; a table renders many rows). */
    public static function riderIdsCached(): array
    {
        return static::$riderCache[spl_object_id(app())] ??= static::riderTripIds();
    }

    /**
     * The trips whose boxes this trip's truck carries: itself and the trips that go with it.
     *
     * @return list<int>
     */
    public static function carriedBy(int $tripId): array
    {
        if (! static::ready() || ! $tripId) {
            return [$tripId];
        }
        $s = Shipments::forTrip($tripId);
        if (! $s) {
            return [$tripId];
        }
        $ids = Shipments::stops($s)->filter(fn ($st) => static::carrierOf($s, $st) === $tripId)->pluck('deliverylog_id')->map(fn ($i) => (int) $i)->all();

        return in_array($tripId, $ids, true) ? $ids : array_merge([$tripId], $ids);
    }

    /** The carrying trip of a trip (itself when it drives). */
    public static function carrierTrip(int $tripId): int
    {
        if (! static::ready() || ! ($s = Shipments::forTrip($tripId)) || ! ($stop = Shipments::stopOf($s, $tripId))) {
            return $tripId;
        }

        return static::carrierOf($s, $stop);
    }

    /**
     * The trucks of a shipment: [trip, truck plate, crew, stops it carries, loaded, total, cost].
     *
     * @return Collection<int, array>
     */
    public static function trucks(SeaShipment $s): Collection
    {
        $stops = Shipments::stops($s);
        $byCarrier = $stops->groupBy(fn ($st) => static::ready() ? static::carrierOf($s, $st) : (int) $st->deliverylog_id);
        $trips = Deliverylog::with('truck:id,plate_no')->whereIn('id', $byCarrier->keys())->get()->keyBy('id');
        $crew = TripCrew::with('user:id,first_name,last_name')->whereIn('deliverylog_id', $byCarrier->keys())->get()->groupBy('deliverylog_id');
        $rows = Tripinvoice::whereIn('deliverylog_id', $stops->pluck('deliverylog_id'))->selectRaw('deliverylog_id, count(*) n, sum(case when is_loaded = 1 then 1 else 0 end) l')
            ->groupBy('deliverylog_id')->toBase()->get()->keyBy('deliverylog_id');

        return $byCarrier->map(function (Collection $carried, $tripId) use ($s, $trips, $crew, $rows, $stops) {
            $t = $trips[$tripId] ?? null;
            $own = $stops->firstWhere('deliverylog_id', (int) $tripId);
            $main = (int) $tripId === (int) $s->deliverylog_id;

            return [
                'trip' => $t, 'tripId' => (int) $tripId, 'main' => $main, 'plate' => $t?->truck?->plate_no,
                'crew' => ($crew[$tripId] ?? collect())->map(fn ($c) => trim($c->user?->first_name.' '.mb_substr((string) $c->user?->last_name, 0, 1)).($c->role ? ' ('.$c->role.')' : ''))->filter()->values()->all(),
                'stops' => $carried->sortBy('stop')->values(),
                'loaded' => (int) $carried->sum(fn ($st) => (int) ($rows[$st->deliverylog_id]->l ?? 0)),
                'total' => (int) $carried->sum(fn ($st) => (int) ($rows[$st->deliverylog_id]->n ?? 0)),
                'cost' => $main ? $s->cost_trucking : $own?->trucking_cost,
            ];
        })->sortByDesc('main')->values();
    }

    /** A trip goes with the main truck. Its own truck is kept to give back. */
    public static function goWithMain(SeaShipment $s, int $tripId): bool
    {
        $stop = Shipments::stopOf($s, $tripId);
        if (! static::ready() || ! $stop || ! $stop->exists || $tripId === (int) $s->deliverylog_id || ! static::canChange($s)) {
            return false;
        }
        $trip = Deliverylog::find($tripId);
        $main = Deliverylog::find($s->deliverylog_id);
        DB::transaction(function () use ($stop, $trip, $main) {
            $stop->update(['carrier_trip_id' => null, 'own_truck_id' => $stop->own_truck_id ?? $trip?->truck_id, 'trucking_cost' => null]);
            // the trip shows the truck it goes with; its own crew is not on it any more
            $trip?->forceFill(['truck_id' => $main?->truck_id])->saveQuietly();
        });

        return true;
    }

    /** A trip keeps (gets back) its own truck: a second truck. */
    public static function ownTruck(SeaShipment $s, int $tripId, ?int $truckId = null): bool
    {
        $stop = Shipments::stopOf($s, $tripId);
        if (! static::ready() || ! $stop || ! $stop->exists || $tripId === (int) $s->deliverylog_id || ! static::canChange($s)) {
            return false;
        }
        $truck = $truckId ?: $stop->own_truck_id;
        if (! $truck) {
            return false;
        }
        DB::transaction(function () use ($stop, $tripId, $truck) {
            $stop->update(['carrier_trip_id' => $tripId]);
            Deliverylog::whereKey($tripId)->update(['truck_id' => $truck]);
        });

        return true;
    }

    /** Trucks can change until the shipment leaves for the port. */
    public static function canChange(SeaShipment $s): bool
    {
        return in_array($s->status, ['preparing', 'sealed'], true);
    }

    /** The trucking of a second truck. */
    public static function setCost(SeaShipment $s, int $tripId, ?float $cost): void
    {
        if ($tripId === (int) $s->deliverylog_id) {
            $s->update(['cost_trucking' => $cost]);
        } elseif ($stop = Shipments::stopOf($s, $tripId)) {
            $stop->exists && $stop->update(['trucking_cost' => $cost]);
        }
    }

    // ------------------------------------------------------------------ driver (RoRo)

    /** A RoRo shipment this driver's trip carries, while it is on its way. */
    public static function roroFor(?Deliverylog $trip): ?SeaShipment
    {
        if (! $trip || ! Shipments::ready()) {
            return null;
        }
        $s = Shipments::forTrip($trip->id);
        if (! $s || $s->mode !== 'roro' || ! in_array($s->status, ['sealed', 'to_port', 'sailed', 'arrived'], true)) {
            return null;
        }

        return static::carrierTrip($trip->id) === (int) $trip->id ? $s : null;
    }

    /** Board 63: this truck carries an open RoRo shipment with a stop at this hub. */
    public static function roroTruckFor(int $hubId, int $truckId): bool
    {
        if (! Shipments::ready() || ! Shipments::stopsReady()) {
            return false;
        }

        return SeaShipment::where('mode', 'roro')->where('status', '!=', 'received')
            ->whereIn('id', SeaShipmentStop::where('logistichub_id', $hubId)->whereNull('received_at')->select('sea_shipment_id'))
            ->whereIn('deliverylog_id', Deliverylog::where('truck_id', $truckId)->select('id'))->exists();
    }

    /** What the RoRo driver presses next: [key, label] or null. */
    public static function roroNext(SeaShipment $s, int $tripId): ?array
    {
        return match ($s->status) {
            'sealed' => ['to_port', 'Leaving for the port'],
            'to_port' => ['sailed', 'On the ship'],
            'sailed' => ['arrived', 'Off the ship'],
            'arrived' => ($stop = static::nextDrop($s, $tripId)) ? ['stop:'.$stop->deliverylog_id, 'Arrived at '.$stop->hub?->hub_name] : null,
            default => null,
        };
    }

    /** The next hub our truck drops at (stops it carries, not arrived yet). */
    public static function nextDrop(SeaShipment $s, int $tripId): ?SeaShipmentStop
    {
        return Shipments::stops($s)->filter(fn ($st) => (! static::ready() || static::carrierOf($s, $st) === $tripId) && ! $st->arrived_at && ! $st->received_at)->sortBy('stop')->first();
    }

    /** The driver pressed the next RoRo step. The ship's details can come later from the office. */
    public static function roroStep(SeaShipment $s, int $tripId, string $key): bool
    {
        $next = static::roroNext($s, $tripId);
        if (! $next || $next[0] !== $key) {
            return false;
        }
        if (str_starts_with($key, 'stop:')) {
            $stop = Shipments::stopOf($s, (int) substr($key, 5));

            return (bool) $stop?->update(['arrived_at' => now()]);
        }
        // Part 100: "Leaving for the port" is the driver taking the trip
        if ($key === 'to_port' && ($t = \App\Models\Deliverylog::find($tripId)) && ! $t->taken_at) {
            \App\Support\TripFlow::take($t, Auth::user());
        }
        $log = (array) $s->status_log;
        $log[] = ['status' => $key, 'at' => now()->toIso8601String(), 'by' => Auth::id(), 'driver' => true];
        $s->update(['status' => $key, 'status_log' => $log]);

        return true;
    }
}
DISPATCH_FILE_END_5

# ---------------------------------------------------------------- app/Support/Shipping/Shipments.php
mkdir -p 'app/Support/Shipping'
cat > 'app/Support/Shipping/Shipments.php' <<'DISPATCH_FILE_END_6'
<?php

namespace App\Support\Shipping;

use App\Models\Boxes\SetSplit;
use App\Models\Boxissue;
use App\Models\Deliverylog;
use App\Models\Invoice;
use App\Models\Invoiceissue;
use App\Models\Logistichub;
use App\Models\Shipping\SeaShipment;
use App\Models\Shipping\SeaShipmentScan;
use App\Models\Shipping\SeaShipmentStop;
use App\Models\Shipping\WrongHubBox;
use App\Models\Tripinvoice;
use App\Models\User;
use App\Support\Boxes\BoxSets;
use Illuminate\Database\Eloquent\Builder;
use Illuminate\Support\Collection;
use Illuminate\Support\Facades\Auth;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schema;

/**
 * Sea shipments: a normal trip to the port (to a partner hub), then the van and seal,
 * the port check, the ship, and receiving at the partner hub.
 */
class Shipments
{
    public const MODES = ['container' => 'Container (truck to port → container)', 'roro' => 'RoRo (our truck rides the ferry)', 'lcl' => 'LCL (a forwarder carries a few boxes)'];

    /** LCL (board 62): our truck hands the boxes to a forwarder; the partner hub picks them up there. */
    public const LCL = [
        'preparing' => ['Preparing', 'Preparing to ship to {hub}'],
        'sealed' => ['Loaded', 'Loaded for {hub}'],
        'to_port' => ['Truck to the forwarder', 'On the way to the forwarder'],
        'at_port' => ['Handed to the forwarder', 'With the forwarder{fwd}'],
        'sailed' => ['Shipped by the forwarder', 'On the way to {hub} by sea{eta}'],
        'arrived' => ['Ready to pick up', 'Ready to pick up at {pickup}'],
        'picked_up' => ['Picked up', 'On the way to {hub}'],
        'received' => ['Received', 'At {hub}'],
    ];

    /** Fewer boxes than this in a container: suggest LCL. */
    public const LCL_HINT = 40;

    /** How the forwarder charges. */
    public const CHARGES = ['cbm' => 'Per CBM', 'kg' => 'Per kilo', 'box' => 'Per box'];

    public const PORT_CHECKS = ['full' => 'Full scan at the port', 'count' => 'Count only + photo of the receipt', 'off' => 'Off (with a reason)'];

    /** status => [label for container, label for RoRo, what the receiver sees] */
    public const STATUSES = [
        'preparing' => ['Preparing', 'Preparing', 'Preparing to ship to {hub}'],
        'sealed' => ['Loaded & sealed', 'Loaded, truck door sealed', 'Loaded for {hub}'],
        'to_port' => ['Truck to port', 'Driving to port', 'On the way to the port'],
        'at_port' => ['At the port', null, 'At the port, waiting to sail'],
        'sailed' => ['Sailed', 'On the ferry', 'On the way to {hub} by sea{eta}'],
        'arrived' => ['Arrived port', 'Off the ferry', 'Arrived at {port}'],
        'picked_up' => ['Picked up', null, 'On the way to {hub}'],
        'received' => ['Received', 'Received', 'At {hub}'],
    ];

    public static function ready(): bool
    {
        return Schema::hasTable('sea_shipments');
    }

    /** The steps of this shipment, in order. */
    public static function steps(SeaShipment $s): array
    {
        if ($s->mode === 'lcl') {
            return collect(static::LCL)->map(fn ($v) => $v[0])->all();
        }
        $i = $s->mode === 'roro' ? 1 : 0;

        return collect(static::STATUSES)->map(fn ($v) => $v[$i])->filter()->all();
    }

    public static function label(SeaShipment $s, ?string $status = null): string
    {
        return static::steps($s)[$status ?? $s->status] ?? ucfirst((string) ($status ?? $s->status));
    }

    public static function next(SeaShipment $s): ?string
    {
        $keys = array_keys(static::steps($s));
        $i = array_search($s->status, $keys, true);

        return $i === false ? $keys[0] : ($keys[$i + 1] ?? null);
    }

    /** Which steps the partner hub presses (the office presses the others). */
    public static function hubStep(string $status): bool
    {
        return in_array($status, ['picked_up', 'received'], true);
    }

    /** What the receiver sees on tracking. */
    public static function trackText(SeaShipment $s, ?int $tripId = null): string
    {
        $stop = $tripId ? static::stopOf($s, $tripId) : null;
        $hubName = $stop?->hub?->hub_name ?? $s->hub?->hub_name ?? 'the hub';
        if ($stop?->received_at) {
            return 'At '.$hubName;
        }
        $t = $s->mode === 'lcl' ? (static::LCL[$s->status][1] ?? '') : (static::STATUSES[$s->status][2] ?? '');
        if ($s->mode === 'roro' && $stop?->arrived_at && ! $stop->received_at) {
            return 'Our truck is at '.$hubName;
        }
        $before = $stop ? static::stops($s)->filter(fn ($x) => $x->stop < $stop->stop && ! $x->received_at) : collect();
        if ($stop && $stop->stop > 1 && $before->isEmpty() && in_array($s->status, ['arrived', 'picked_up', 'sailed'], true)) {
            return 'On the way to '.$hubName;
        }

        return strtr($t, ['{hub}' => $hubName, '{port}' => $s->port_to ?: 'the port', '{pickup}' => $s->pick_up_at ?: ($s->forwarder ?: 'the forwarder'),
            '{fwd}' => $s->forwarder ? ' ('.$s->forwarder.')' : '',
            '{eta}' => $s->eta && $s->status === 'sailed' ? ' · arriving about '.$s->eta->format('M j') : '']);
    }

    /** "CEB-0007" */
    public static function newCode(Logistichub $hub): string
    {
        $prefix = strtoupper(preg_replace('/[^A-Za-z]/', '', (string) $hub->hub_code)) ?: 'SEA';
        $n = SeaShipment::where('code', 'like', $prefix.'-%')->count() + 1;
        do {
            $code = $prefix.'-'.str_pad((string) $n++, 4, '0', STR_PAD_LEFT);
        } while (SeaShipment::where('code', $code)->exists());

        return $code;
    }

    /** Open trips to a partner hub reached by sea that are not a shipment yet ($all: every partner hub). */
    public static function tripsFor(int|false|null $hub, bool $all = false): Collection
    {
        if ($hub === false) {
            return collect();
        }
        $sea = ! $all && Islands::ready() ? (Islands::seaHubIds() ?: [0]) : null;

        return \App\Support\Trips\ScanTrips::limit(Deliverylog::query(), 'sea') // Part 92: Dev › Hide old trips
            ->with('destination', 'truck:id,plate_no')->withCount('tripinvoices')
            ->where('is_active', true)
            ->whereHas('destination', fn ($q) => $q->where('is_company', true)->when($sea, fn ($q) => $q->whereIn('id', $sea)))
            ->whereNotIn('id', SeaShipment::select('deliverylog_id'))
            ->when(static::stopsReady(), fn ($q) => $q->whereNotIn('id', SeaShipmentStop::select('deliverylog_id')))
            ->when($hub !== null, fn ($q) => $q->where('logistichub_id', $hub))
            ->latest('id')->limit(50)->get();
    }

    /**
     * One container. With more trips (one per hub) the first trip's hub unloads first.
     *
     * @param  Deliverylog|array<int, Deliverylog>  $trips
     */
    public static function create(Deliverylog|array $trips, string $mode = 'container', ?string $portCheck = null): SeaShipment
    {
        $trips = array_values(is_array($trips) ? $trips : [$trips]);
        $trip = $trips[0];
        $hub = Logistichub::findOrFail($trip->assigned_to);

        return DB::transaction(function () use ($trips, $trip, $hub, $mode, $portCheck) {
            $s = SeaShipment::create([
            'code' => static::newCode($hub), 'deliverylog_id' => $trip->id, 'logistichub_id' => $hub->id,
            'mode' => array_key_exists($mode, static::MODES) ? $mode : 'container',
            'port_check' => $mode === 'roro' ? 'off' : ($mode === 'lcl' ? 'count' : ($portCheck && isset(static::PORT_CHECKS[$portCheck]) ? $portCheck : 'count')),
            'port_reason' => $mode === 'roro' ? 'RoRo: the truck drives onto the ferry' : null,
            'status' => 'preparing', 'status_log' => [['status' => 'preparing', 'at' => now()->toIso8601String(), 'by' => Auth::id()]],
            'port_to' => Islands::port($hub), 'created_by' => Auth::id(),
            ]);
            if (static::stopsReady()) {
                foreach ($trips as $i => $t) {
                    SeaShipmentStop::create(['sea_shipment_id' => $s->id, 'deliverylog_id' => $t->id, 'logistichub_id' => (int) $t->assigned_to, 'stop' => $i + 1]);
                    // board 62: the other trips go with the main truck
                    if ($i > 0) {
                        SeaTrucks::goWithMain($s, (int) $t->id);
                    }
                }
            }

            return $s;
        });
    }

    /** More trips in one container must go to the same port. Returns the ports when they differ. */
    public static function portClash(array $trips): array
    {
        $ports = collect($trips)->map(fn ($t) => ($h = Logistichub::find($t->assigned_to)) ? (Islands::port($h) ?: $h->hub_name) : null)->filter()->unique()->values()->all();

        return count($ports) > 1 ? $ports : [];
    }

    // ------------------------------------------------------------------ stops (one container, more hubs)

    public static function stopsReady(): bool
    {
        static $ready;

        return $ready ??= Schema::hasTable('sea_shipment_stops');
    }

    /** The hubs of the container in unloading order. A shipment from before stops has one: its trip. */
    public static function stops(SeaShipment $s): Collection
    {
        $stops = static::stopsReady() ? $s->stops()->with('hub:id,hub_name,hub_code', 'trip:id,trip_number,truck_id')->get() : collect();

        return $stops->isNotEmpty() ? $stops : collect([new SeaShipmentStop(['sea_shipment_id' => $s->id, 'deliverylog_id' => $s->deliverylog_id, 'logistichub_id' => $s->logistichub_id, 'stop' => 1,
            'received_at' => $s->status === 'received' ? now() : null])]);
    }

    /** @return list<int> */
    public static function tripIds(SeaShipment $s): array
    {
        return static::stops($s)->pluck('deliverylog_id')->map(fn ($id) => (int) $id)->all();
    }

    public static function stopOf(SeaShipment $s, int $tripId): ?SeaShipmentStop
    {
        return static::stops($s)->first(fn ($x) => (int) $x->deliverylog_id === $tripId);
    }

    /** The stop of this hub, if the container goes there. */
    public static function stopFor(SeaShipment $s, int $hubId): ?SeaShipmentStop
    {
        return static::stops($s)->first(fn ($x) => (int) $x->logistichub_id === $hubId);
    }

    /** The hub that unloads now: the first stop not received yet. */
    public static function currentStop(SeaShipment $s): ?SeaShipmentStop
    {
        return static::stops($s)->first(fn ($x) => ! $x->received_at);
    }

    /** The shipment a trip goes on (as its main trip or another stop). */
    public static function forTrip(?int $tripId): ?SeaShipment
    {
        if (! $tripId || ! static::ready()) {
            return null;
        }
        $id = static::stopsReady() ? SeaShipmentStop::where('deliverylog_id', $tripId)->value('sea_shipment_id') : null;

        return $id ? SeaShipment::find($id) : SeaShipment::where('deliverylog_id', $tripId)->first();
    }

    /** All trips that are part of a sea shipment (for lists that must leave them out). */
    public static function allTripIds(): \Illuminate\Database\Query\Builder|array
    {
        if (! static::ready()) {
            return [];
        }

        return static::stopsReady()
            ? DB::table('sea_shipment_stops')->select('deliverylog_id')->union(DB::table('sea_shipments')->select('deliverylog_id'))
            : DB::table('sea_shipments')->select('deliverylog_id');
    }

    /** Loading the container: the hub that unloads last goes deep inside, the first near the door. */
    public static function loadZone(int $tripId): ?array
    {
        $s = static::forTrip($tripId);
        $stops = $s ? static::stops($s) : collect();
        if ($stops->count() < 2) {
            return null;
        }
        $stop = $stops->first(fn ($x) => (int) $x->deliverylog_id === $tripId);
        $zone = $stop->stop === 1 ? 'back' : ($stop->stop === $stops->count() ? 'front' : 'middle');

        return ['zone' => $zone, 'stop' => $stop->stop, 'hub' => $stop->hub?->hub_name];
    }

    /** While preparing: use another trip. The code stays when the hub is the same. */
    public static function changeTrip(SeaShipment $s, Deliverylog $trip): bool
    {
        if ($s->status !== 'preparing' || SeaShipment::where('deliverylog_id', $trip->id)->where('id', '!=', $s->id)->exists()
            || (static::stopsReady() && SeaShipmentStop::where('deliverylog_id', $trip->id)->exists())) {
            return false;
        }
        $hub = Logistichub::findOrFail($trip->assigned_to);
        if (static::stopsReady()) {
            SeaShipmentStop::where('sea_shipment_id', $s->id)->where('deliverylog_id', $s->deliverylog_id)->update(['deliverylog_id' => $trip->id, 'logistichub_id' => $hub->id]);
        }
        $s->update(['deliverylog_id' => $trip->id, 'logistichub_id' => $hub->id,
            'code' => (int) $hub->id === (int) $s->logistichub_id ? $s->code : static::newCode($hub),
            'port_to' => (int) $hub->id === (int) $s->logistichub_id ? $s->port_to : Islands::port($hub)]);

        return true;
    }

    /** While preparing: take the shipment away. The trip and its boxes stay as they are. */
    public static function remove(SeaShipment $s): bool
    {
        if ($s->status !== 'preparing') {
            return false;
        }
        DB::transaction(function () use ($s) {
            SeaShipmentScan::where('sea_shipment_id', $s->id)->delete();
            if (static::stopsReady()) {
                SeaShipmentStop::where('sea_shipment_id', $s->id)->delete();
            }
            $s->delete();
        });

        return true;
    }

    /** While preparing: add another hub's trip to the container (unloads after the others). */
    public static function addStop(SeaShipment $s, Deliverylog $trip): bool
    {
        if ($s->status !== 'preparing' || ! static::stopsReady() || static::forTrip($trip->id) || static::portClash([$s->trip, $trip])) {
            return false;
        }
        $n = (int) static::stops($s)->max('stop');
        SeaShipmentStop::create(['sea_shipment_id' => $s->id, 'deliverylog_id' => $trip->id, 'logistichub_id' => (int) $trip->assigned_to, 'stop' => $n + 1]);
        SeaTrucks::goWithMain($s, (int) $trip->id); // board 62: it goes with the main truck

        return true;
    }

    /** While preparing: take another hub's trip out of the container (not the first one). */
    public static function removeStop(SeaShipment $s, int $tripId): bool
    {
        if ($s->status !== 'preparing' || $tripId === (int) $s->deliverylog_id || ! static::stopsReady()) {
            return false;
        }
        $gone = SeaShipmentStop::where('sea_shipment_id', $s->id)->where('deliverylog_id', $tripId)->first();
        if ($gone?->own_truck_id) {
            Deliverylog::whereKey($tripId)->update(['truck_id' => $gone->own_truck_id]); // its own truck back
        }
        $deleted = SeaShipmentStop::where('sea_shipment_id', $s->id)->where('deliverylog_id', $tripId)->delete();
        foreach (SeaShipmentStop::where('sea_shipment_id', $s->id)->orderBy('stop')->get()->values() as $i => $x) {
            $x->update(['stop' => $i + 1]);
        }

        return $deleted > 0;
    }

    /** Shipments a person may see. null hub = all (Admin). */
    public static function visible(int|false|null $hub): Builder
    {
        return SeaShipment::query()->with(['hub:id,hub_name,hub_code', 'trip:id,trip_number,logistichub_id,truck_id', 'trip.truck:id,plate_no'])
            ->when($hub === false, fn ($q) => $q->whereRaw('1 = 0'))
            ->when(is_int($hub), fn ($q) => $q->where(fn ($q) => $q->where('logistichub_id', $hub)
                ->orWhereIn('deliverylog_id', Deliverylog::where('logistichub_id', $hub)->select('id'))
                ->when(static::stopsReady(), fn ($q) => $q->orWhereIn('id', SeaShipmentStop::where('logistichub_id', $hub)->select('sea_shipment_id')))));
    }

    // ------------------------------------------------------------------ counts

    /** @return array{onTrip: int, loaded: int, port: ?int, received: int, missingPort: Collection, missingHub: Collection, perBox: ?float} */
    public static function counts(SeaShipment $s): array
    {
        $stops = static::stops($s);
        $rows = Tripinvoice::whereIn('deliverylog_id', $stops->pluck('deliverylog_id'))->get();
        $loaded = $rows->where('is_loaded', true);
        $scans = SeaShipmentScan::where('sea_shipment_id', $s->id)->get()->groupBy('step');
        $portIds = ($scans['port'] ?? collect())->pluck('invoice_id')->all();
        $recIds = ($scans['received'] ?? collect())->pluck('invoice_id')->all();
        $port = match ($s->port_check) { 'full' => count($portIds), 'count' => $s->port_count, default => null };
        // Missing at a hub: only the stops that finished receiving (one stop: as before).
        $doneTrips = $stops->count() > 1 ? $stops->filter(fn ($x) => $x->received_at)->pluck('deliverylog_id')->map(fn ($i) => (int) $i)->all() : null;
        $atHub = $doneTrips !== null ? $doneTrips !== [] : (in_array($s->status, ['arrived', 'picked_up', 'received'], true) || count($recIds) > 0);
        if ($doneTrips !== null) {
            $loaded2 = $loaded->filter(fn ($r) => in_array((int) $r->deliverylog_id, $doneTrips, true));
        }

        return [
            'onTrip' => $rows->count(), 'loaded' => $loaded->count(), 'port' => $port, 'received' => count($recIds),
            'missingPort' => $s->port_check === 'full' && count($portIds) > 0 ? $loaded->reject(fn ($r) => in_array($r->invoice_id, $portIds, true))->pluck('invoice')->values() : collect(),
            'missingHub' => $atHub ? ($loaded2 ?? $loaded)->reject(fn ($r) => in_array($r->invoice_id, $recIds, true))->pluck('invoice')->values() : collect(),
            'perBox' => $loaded->count() > 0 && $s->cost() > 0 ? round($s->cost() / $loaded->count(), 2) : null,
        ];
    }

    // ------------------------------------------------------------------ moving on

    /** The sea shipment of the driver's trip, waiting for the count at the port (Count only). */
    public static function forDriverPort(?\App\Models\Deliverylog $trip): ?SeaShipment
    {
        if (! $trip || ! static::ready()) {
            return null;
        }

        $s = static::forTrip($trip->id);

        return $s && $s->port_check === 'count' && in_array($s->status, ['preparing', 'sealed', 'to_port', 'at_port'], true) ? $s->loadMissing('hub:id,hub_name') : null;
    }

    /** The driver typed the count at the port (and took the receipt photo). */
    public static function driverPort(SeaShipment $s, int $count, ?string $receipt, ?float $lat, ?float $lng): void
    {
        $s->update(array_filter([
            'port_count' => $count, 'port_receipt' => $receipt ?? $s->port_receipt, 'port_by' => Auth::id(), 'port_at' => now(),
            'port_lat' => $lat, 'port_lng' => $lng,
        ], fn ($v) => $v !== null));
        // the truck is at the port: move the shipment along when it was on its way there
        if ($s->status === 'to_port' && ! static::blockers($s->fresh(), 'at_port')) {
            static::move($s->fresh(), 'at_port');
        }
    }

    /**
     * Part 100 (board 136): the trips whose truck drives this shipment to the port and that
     * nobody took yet (driver: I take the trip · office: Mark as left).
     */
    public static function notTaken(SeaShipment $s): Collection
    {
        if (! \App\Support\TripFlow::ready()) {
            return collect();
        }
        $ids = [(int) $s->deliverylog_id];
        if (static::stopsReady()) {
            foreach (static::stops($s) as $st) {
                $ids[] = SeaTrucks::carrierOf($s, $st);
            }
        }

        return Deliverylog::whereIn('id', array_unique($ids))->whereNull('taken_at')->where('is_active', true)->orderBy('id')->get();
    }

    /** Part 100: a sea trip (container or LCL; RoRo rides the ship) whose truck comes back from the port. */
    public static function backFromPort(?Deliverylog $trip): ?SeaShipment
    {
        if (! $trip || ! static::ready()) {
            return null;
        }
        $s = static::forTrip($trip->id);

        return $s && $s->mode !== 'roro' && ! in_array((int) $trip->id, SeaTrucks::riderTripIds(), true) ? $s : null;
    }

    /** What stops the shipment going to the next step (empty = can go). */
    public static function blockers(SeaShipment $s, ?string $to = null): array
    {
        $to ??= static::next($s);
        $out = [];
        // Part 100 (board 136): Truck to port only after the trip was taken, so the consolidator gets In transit first
        if ($to === 'to_port') {
            foreach (static::notTaken($s) as $t) {
                $out[] = 'The driver has not taken trip '.$t->trip_number.'. Ask the leadman to press I take the trip, or Mark as left.';
            }
        }
        $c = static::counts($s);
        if ($to === 'sealed') {
            if ($c['onTrip'] === 0) {
                $out[] = 'No boxes on trip '.$s->trip?->trip_number.' yet.';
            } elseif ($c['loaded'] < $c['onTrip']) {
                $out[] = ($c['onTrip'] - $c['loaded']).' boxes on the trip are not loaded (scanned) yet.';
            }
            $open = Deliverylog::whereIn('id', static::tripIds($s))->get()->flatMap(fn ($t) => BoxSets::openOnTrip($t))->filter(fn ($o) => collect($o['missing'])->contains(fn ($m) => ! $m['reason']));
            if ($open->isNotEmpty()) {
                $out[] = $open->count().' '.str('customer')->plural($open->count()).' missing boxes without a reason: '.$open->take(3)->pluck('name')->join(', ').'.';
            }
            if (! $s->seal_no && $s->mode !== 'lcl') {
                $out[] = 'Type the seal number.';
            }
        }
        if ($to === 'at_port' || ($to === 'sailed' && $s->mode === 'roro')) {
            $out = array_merge($out, match ($s->port_check) {
                'full' => $c['port'] ? [] : ['Scan the boxes at the port first (Scan app → Port check).'],
                'count' => $s->port_count !== null ? [] : ['Type how many boxes were handed over at the port.'],
                default => $s->port_reason ? [] : ['Say why the port check is off.'],
            });
        }
        if ($to === 'sailed' && $s->mode === 'lcl') {
            if (! $s->forwarder || ! $s->waybill_no) {
                $out[] = 'Type the forwarder and the waybill number.';
            }
        } elseif ($to === 'sailed' && (! $s->vessel || ! $s->eta)) {
            $out[] = 'Type the vessel and the arrival date (ETA).';
        }

        return $out;
    }

    public static function move(SeaShipment $s, string $to, ?User $by = null): bool
    {
        if ($to !== static::next($s) || static::blockers($s, $to)) {
            return false;
        }
        $log = (array) $s->status_log;
        $log[] = ['status' => $to, 'at' => now()->toIso8601String(), 'by' => ($by ?? Auth::user())?->id];
        $s->update(['status' => $to, 'status_log' => $log]);
        // Part 60: every box on the shipment gets this step in its Box history
        \App\Support\Boxes\BoxEvents::many(Tripinvoice::whereIn('deliverylog_id', static::tripIds($s))->pluck('invoice_id'), 'sea',
            static::label($s, $to).' · '.$s->code, ['user' => $by ?? Auth::user(), 'ref_type' => 'sea', 'ref_id' => $s->id,
                'detail' => match ($to) { 'sealed' => $s->seal_no ? 'Seal '.$s->seal_no : null, 'sailed' => trim(($s->vessel ?? '').($s->eta ? ' · ETA '.$s->eta->format('M j') : ''), ' ·') ?: null, default => null }]);

        return true;
    }

    /** When a step was reached. */
    public static function when(SeaShipment $s, string $status): ?string
    {
        $e = collect((array) $s->status_log)->where('status', $status)->last();

        return $e ? \Illuminate\Support\Carbon::parse($e['at'])->format('M j · g:i A') : null;
    }

    // ------------------------------------------------------------------ boxes

    /** The open shipment a box is on (not received at the hub yet), if any. */
    public static function stillAtSea(Tripinvoice $row): ?SeaShipment
    {
        if (! static::ready() || ! $row->deliverylog_id) {
            return null;
        }
        $s = static::forTrip((int) $row->deliverylog_id);
        if (! $s || $s->status === 'received' || static::stopOf($s, (int) $row->deliverylog_id)?->received_at) {
            return null;
        }

        return SeaShipmentScan::where('sea_shipment_id', $s->id)->where('invoice_id', $row->invoice_id)->where('step', 'received')->exists() ? null : $s;
    }

    /** Scan a box at the port, or at the partner hub. */
    public static function scan(SeaShipment $s, Tripinvoice $row, string $step): bool
    {
        $created = SeaShipmentScan::firstOrCreate(['sea_shipment_id' => $s->id, 'invoice_id' => $row->invoice_id, 'step' => $step], ['user_id' => Auth::id(), 'created_at' => now()]);

        return $created->wasRecentlyCreated;
    }

    /** The section of this box is for another partner hub: put it on the Wrong hub list. */
    public static function checkWrongHub(SeaShipment $s, Tripinvoice $row): ?WrongHubBox
    {
        $section = $row->invdata?->whSection;
        $hubId = (int) (static::stopOf($s, (int) $row->deliverylog_id)?->logistichub_id ?? $s->logistichub_id);
        if (! $section?->logistichub_id || (int) $section->logistichub_id === $hubId) {
            return null;
        }

        return WrongHubBox::firstOrCreate(['invoice_id' => $row->invoice_id, 'logistichub_id' => $hubId, 'status' => 'waiting'], [
            'tripinvoice_id' => $row->id, 'correct_hub_id' => $section->logistichub_id, 'sea_shipment_id' => $s->id,
            'reason' => 'wrong_hub', 'created_by' => Auth::id(),
        ]);
    }

    /**
     * A partner hub finished receiving its part of the container: its missing boxes get an
     * Invoice Issue each. With more hubs the container is passed on to the next one; the
     * shipment is Received when the last hub finished. Returns how many issues were opened.
     */
    public static function finishReceiving(SeaShipment $s, ?User $by = null, ?int $hubId = null): int
    {
        $by ??= Auth::user();
        $stop = $hubId ? static::stopFor($s, $hubId) : static::currentStop($s);
        if (! $stop) {
            return 0;
        }
        $type = Boxissue::firstOrCreate(['issue_type' => 'Missing box']);
        $received = SeaShipmentScan::where('sea_shipment_id', $s->id)->where('step', 'received')->pluck('invoice_id')->all();
        $missing = Tripinvoice::where('deliverylog_id', $stop->deliverylog_id)->where('is_loaded', true)->whereNotIn('invoice_id', $received)->get();
        $hubName = $stop->hub?->hub_name ?? $s->hub?->hub_name;
        $made = 0;
        DB::transaction(function () use ($s, $stop, $missing, $type, $by, $hubName, &$made) {
            foreach ($missing as $row) {
                $exists = Invoiceissue::where('invoice_id', $row->invoice_id)->where('boxissue_id', $type->id)->where('remarks', 'like', '%'.$s->code.'%')->exists();
                if (! $exists) {
                    Invoiceissue::create(['invoice' => $row->invoice, 'invoice_id' => $row->invoice_id, 'container_id' => Invoice::whereKey($row->invoice_id)->value('container_id'), 'boxissue_id' => $type->id,
                        'remarks' => "Not in sea shipment {$s->code} when {$hubName} received it.", 'user_id' => $by?->id]);
                    $made++;
                }
            }
            if ($stop->exists) {
                $stop->update(['received_at' => now(), 'received_by' => $by?->id, 'missing' => $missing->count()]);
            }
            $next = $stop->exists ? static::currentStop($s->fresh()) : null;
            $log = (array) $s->status_log;
            if ($next) {
                $log[] = ['status' => 'passed', 'at' => now()->toIso8601String(), 'by' => $by?->id, 'to' => $next->hub?->hub_name, 'from' => $hubName];
                $s->update(['status_log' => $log]);
            } elseif ($s->status !== 'received') {
                $log[] = ['status' => 'received', 'at' => now()->toIso8601String(), 'by' => $by?->id];
                $s->update(['status' => 'received', 'status_log' => $log]);
                \App\Support\Boxes\BoxEvents::many(Tripinvoice::whereIn('deliverylog_id', static::tripIds($s))->pluck('invoice_id'), 'sea', static::label($s, 'received').' · '.$s->code,
                    ['user' => $by, 'ref_type' => 'sea', 'ref_id' => $s->id, 'detail' => $hubName]);
            }
        });

        return $made;
    }

    /** Set info for a box at the partner hub: "2 of 3 arrived · 1 still in Manila". */
    public static function setAtHub(SeaShipment $s, Invoice $invoice): ?array
    {
        $all = BoxSets::members($invoice);
        if ($all->count() < 2) {
            return null;
        }
        $rec = SeaShipmentScan::where('sea_shipment_id', $s->id)->where('step', 'received')->whereIn('invoice_id', $all->pluck('id'))->pluck('invoice_id')->all();
        $onShip = Tripinvoice::whereIn('deliverylog_id', static::tripIds($s))->whereIn('invoice_id', $all->pluck('id'))->pluck('invoice_id')->all();
        $here = count($rec);
        $notShipped = $all->reject(fn ($b) => in_array($b->id, $onShip, true));
        $toScan = count($onShip) - $here;
        $reasons = SetSplit::whereIn('invoice_id', $notShipped->pluck('id'))->pluck('reason', 'invoice_id');
        $parts = [];
        if ($toScan > 0) {
            $parts[] = $toScan.' more in this container';
        }
        if ($notShipped->isNotEmpty()) {
            $parts[] = $notShipped->count().' still in Manila ('.$notShipped->map(fn ($b) => $b->invoice.(isset($reasons[$b->id]) ? ' · '.(SetSplit::REASONS[$reasons[$b->id]] ?? $reasons[$b->id]) : ''))->join(', ').'), it follows';
        }

        return ['n' => $here, 'of' => $all->count(), 'name' => \Illuminate\Support\Str::title((string) $invoice->receiver_name),
            'text' => $parts ? implode(' · ', $parts) : '✓ All '.$all->count().' boxes arrived', 'kind' => $notShipped->isNotEmpty() ? 'split' : ($toScan ? 'wait' : 'done')];
    }
}
DISPATCH_FILE_END_6

# ---------------------------------------------------------------- app/Support/Trips/NotTaken.php
mkdir -p 'app/Support/Trips'
cat > 'app/Support/Trips/NotTaken.php' <<'DISPATCH_FILE_END_7'
<?php

namespace App\Support\Trips;

use App\Filament\Company\Resources\Deliverylogs\DeliverylogResource as CompanyTrips;
use App\Filament\Resources\Deliverylogs\DeliverylogResource as AdminTrips;
use App\Filament\Warehouse\Resources\Deliverylogs\DeliverylogResource as WarehouseTrips;
use App\Models\AppSetting;
use App\Models\Deliverylog;
use App\Models\Logistichub;
use App\Models\Tripinvoice;
use App\Models\User;
use App\Support\People\People;
use App\Support\TripFlow;
use Illuminate\Support\Carbon;
use Illuminate\Support\Collection;
use Illuminate\Support\Facades\Cache;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schema;
use Illuminate\Support\Str;

/**
 * Part 93 (board 129): a trip is Ready (locked, loaded) but the driver has not tapped "I take the trip".
 * Admin, Warehouse and Partner hub get a popup for their own trips after the set time, and can
 * call the driver, open the trip, or mark it as left (with a reason, written in the trip history).
 */
class NotTaken
{
    public const KEY = 'trips.not_taken';

    public const PANELS = ['admin' => 'Admin', 'warehouse' => 'Warehouse', 'company' => 'Partner hub'];

    public const DEFAULTS = ['mode' => 'after', 'wait' => 30, 'at' => '09:00', 'every' => 60, 'panels' => ['admin', 'warehouse', 'company']];

    /** Snooze for "Remind me in 30 min". */
    public const REMIND = 30;

    /** @return array{mode: string, wait: int, at: string, every: int, panels: list<string>} */
    public static function settings(): array
    {
        $v = json_decode((string) AppSetting::get(self::KEY, ''), true);

        return static::clean(array_merge(self::DEFAULTS, is_array($v) ? $v : []));
    }

    public static function save(array $s): void
    {
        AppSetting::put(self::KEY, json_encode(static::clean(array_merge(self::DEFAULTS, $s))));
    }

    protected static function clean(array $s): array
    {
        return [
            'mode' => $s['mode'] === 'day' ? 'day' : 'after',
            'wait' => max(5, min(600, (int) $s['wait'])),
            'at' => preg_match('/^([01]\d|2[0-3]):[0-5]\d$/', (string) $s['at']) ? (string) $s['at'] : '09:00',
            'every' => max(10, min(480, (int) $s['every'])),
            'panels' => array_values(array_intersect(array_keys(self::PANELS), (array) $s['panels'])),
        ];
    }

    /** The popup is on for this panel (admin, warehouse, company). */
    public static function on(?string $panel): bool
    {
        return TripFlow::ready() && in_array($panel, static::settings()['panels'], true);
    }

    /** When loading was done: the later of "locked" and the last box loaded. */
    public static function loadedAt(Deliverylog $trip): ?Carbon
    {
        $last = Schema::hasColumn('tripinvoices', 'loaded_at') ? Tripinvoice::where('deliverylog_id', $trip->id)->max('loaded_at') : null;

        return collect([$trip->ready_at, $last ? Carbon::parse($last) : null])->filter()->max();
    }

    /** From when the popup shows for this trip. */
    public static function dueAt(Deliverylog $trip, ?array $s = null, ?Carbon $loaded = null): ?Carbon
    {
        $s ??= static::settings();
        $loaded ??= static::loadedAt($trip);
        if ($s['mode'] === 'day' && $trip->departure_date) {
            return Carbon::parse($trip->departure_date->toDateString().' '.$s['at']);
        }

        return $loaded?->copy()->addMinutes($s['wait']);
    }

    /**
     * The hub's trips ready but not taken past the set time.
     *
     * @return Collection<int, array<string, mixed>>
     */
    /** @param  int|list<int>|null  $hub  one hub, or Part 100: the main hubs (Admin and Warehouse) */
    public static function trips(int|array|null $hub, ?Carbon $now = null): Collection
    {
        if (! $hub || ! TripFlow::ready()) {
            return collect();
        }
        $now ??= now();
        $s = static::settings();
        $q = Deliverylog::with('truck:id,plate_no')->whereIn('logistichub_id', (array) $hub)
            ->where('is_active', true)->where('is_lock', true)->whereNull('taken_at')->whereNull('back_at');
        if (TripFlow::queueReady()) {
            $q->whereNull('waits_for');
        }
        ScanTrips::limit($q, 'trips'); // Part 92: old trips stay hidden

        return $q->orderBy('ready_at')->limit(20)->get()->map(function (Deliverylog $t) use ($s, $now) {
            $loaded = static::loadedAt($t);
            $due = static::dueAt($t, $s, $loaded);
            if (! $due || $due->gt($now)) {
                return null;
            }
            $boxes = Tripinvoice::where('deliverylog_id', $t->id);
            $driver = static::driver($t);
            $since = $loaded && $loaded->gt($due) ? $loaded : ($s['mode'] === 'day' ? $due : ($loaded ?? $due));

            return [
                'id' => $t->id,
                'trip' => $t->trip_number,
                'to' => static::goingTo($t),
                'truck' => $t->truck?->plate_no,
                'driver' => $driver ? People::name($driver) : null,
                'phone' => $driver?->mobile_number ?: null,
                'loaded' => (clone $boxes)->where('is_loaded', true)->count().'/'.(clone $boxes)->count(),
                'for' => static::duration($since, $now),
                'since' => $since,
            ];
        })->filter()->values();
    }

    /** Who drives: the crew member who is a driver, else the leadman, else the first. */
    public static function driver(Deliverylog $trip): ?User
    {
        $crew = TripFlow::crew($trip);
        $role = fn ($c) => Str::lower((string) ($c->role ?? $c->user?->workposition?->position_description));

        return ($crew->first(fn ($c) => str_contains($role($c), 'driver'))
            ?? $crew->first(fn ($c) => TripFlow::isLead($c))
            ?? $crew->first())?->user;
    }

    public static function goingTo(Deliverylog $trip): string
    {
        if ((int) $trip->assigned_to && (int) $trip->assigned_to !== (int) $trip->logistichub_id) {
            return (string) Logistichub::whereKey($trip->assigned_to)->value('hub_name');
        }
        $route = rescue(fn () => \App\Support\Warehouses\Routes::ofTrip($trip), null, false);

        return $route ? 'Direct · '.$route->name : 'Direct';
    }

    /** "45 min", "1 h 10 min". */
    public static function duration(Carbon $from, Carbon $to): string
    {
        $m = (int) max(0, floor($from->diffInMinutes($to, true)));

        return $m < 60 ? $m.' min' : intdiv($m, 60).' h'.($m % 60 ? ' '.($m % 60).' min' : '');
    }

    // ------------------------------------------------------------------ snooze (per user)

    /** Hidden for this user: until the time is up, or a new trip comes in. */
    public static function snoozed(?int $userId, array $ids): bool
    {
        $v = $userId ? Cache::get('ntk.snooze.'.$userId) : null;
        if (! is_array($v) || ($v['until'] ?? 0) < now()->getTimestamp()) {
            return false;
        }

        return array_diff($ids, $v['ids'] ?? []) === [];
    }

    public static function snooze(?int $userId, int $minutes, array $ids): void
    {
        if ($userId) {
            Cache::put('ntk.snooze.'.$userId, ['until' => now()->addMinutes($minutes)->getTimestamp(), 'ids' => array_values($ids)], now()->addMinutes($minutes + 5));
        }
    }

    // ------------------------------------------------------------------ mark as left

    /**
     * The driver could not tap "I take the trip" (no signal, forgot): the office marks it as left.
     * Same as taking the trip (On the road, "Out for delivery" to the consolidators), at the time given.
     */
    public static function markLeft(Deliverylog $trip, Carbon $at, string $why, ?User $by): void
    {
        TripFlow::take($trip, $by, $at);
        $trip->refresh();
        if (GoingTo::ready()) {
            DB::table('trip_changes')->insert([
                'deliverylog_id' => $trip->id, 'field' => 'left', 'from' => null, 'to' => $at->format('M j, g:i A'),
                'why' => mb_substr(trim($why), 0, 200), 'boxes' => (int) $trip->taken_boxes, 'user_id' => $by?->getKey(), 'created_at' => now(),
            ]);
        }
    }

    /** The trip page in this panel. */
    public static function tripUrl(string $panel, int $id): ?string
    {
        $resource = ['admin' => AdminTrips::class, 'warehouse' => WarehouseTrips::class, 'company' => CompanyTrips::class][$panel] ?? null;

        return $resource ? rescue(fn () => $resource::getUrl('edit', ['record' => $id], panel: $panel), null, false) : null;
    }
}
DISPATCH_FILE_END_7

# ---------------------------------------------------------------- resources/views/filament/delivery/pages/driver-app.blade.php
mkdir -p 'resources/views/filament/delivery/pages'
cat > 'resources/views/filament/delivery/pages/driver-app.blade.php' <<'DISPATCH_FILE_END_8'
@php
    $ring = fn (int $done, int $total, int $len = 289) => $len - ($total > 0 ? round($len * min($done, $total) / $total) : 0);
    $p = $progress ?? ['total' => 0, 'delivered' => 0, 'notDelivered' => 0, 'left' => 0];
    $user = auth()->user();
    $initials = mb_strtoupper(mb_substr($user?->first_name ?? '', 0, 1).mb_substr($user?->last_name ?? '', 0, 1)) ?: '·';
    $photoJs = "{ busy: false, failed: false, pct: 0,
        view(i, urls) { window.dsPhotoViewer && window.dsPhotoViewer.open(urls, i, { onDelete: (k) => \$wire.removePhoto(k), onRetake: (k) => \$wire.removePhoto(k).then(() => this.take()) }) },
        async take() {
            this.failed = false;
            if (window.dsTakePhoto) { /* Part 73 (board 110): the same big camera and sharpness check as Unload */
                if (this.busy) return;
                const f = await window.dsTakePhoto({ title: ".\Illuminate\Support\Js::from('Photo'.(isset($box) && $box ? ' · '.$box->invoice : '')).", note: 'The house, the box at the door, the receiver', auto: ".(int) \App\Models\AppSetting::get('photos.auto_use', 3).", blurLimit: ".(int) \App\Models\AppSetting::get('photos.blur_limit', 60)." });
                if (f) this.send({ target: { files: [f] } });
                return;
            }
            window.dispatchEvent(new CustomEvent('ds-scanner', { detail: { release: true } })); this.\$refs.file.value = ''; this.\$refs.file.click() },
        async when(file) { /* Part 86: when the photo was taken (EXIF), else null */
            try {
                const b = new DataView(await file.slice(0, 131072).arrayBuffer());
                if (b.getUint16(0) !== 0xFFD8) return null;
                let o = 2;
                while (o < b.byteLength - 4) {
                    const m = b.getUint16(o), len = b.getUint16(o + 2);
                    if (m === 0xFFE1 && b.getUint32(o + 4) === 0x45786966) {
                        const t = o + 10, le = b.getUint16(t) === 0x4949;
                        const u16 = (p) => b.getUint16(t + p, le), u32 = (p) => b.getUint32(t + p, le);
                        const ifd = (p) => { const n = u16(p), out = {}; for (let i = 0; i < n; i++) { const e = p + 2 + i * 12; out[u16(e)] = e; } return out; };
                        const str = (e) => { const c = u32(e + 4), p = u32(e + 8); let x = ''; for (let i = 0; i < c - 1; i++) x += String.fromCharCode(b.getUint8(t + p + i)); return x; };
                        const ifd0 = ifd(u32(4)); let x = null;
                        if (ifd0[0x8769]) { const ex = ifd(u32(ifd0[0x8769] + 8)); if (ex[0x9003]) x = str(ex[0x9003]); }
                        if (! x && ifd0[0x0132]) x = str(ifd0[0x0132]);
                        const d = x && x.match(/(\d{4}):(\d\d):(\d\d) (\d\d):(\d\d)/);
                        return d ? new Date(+d[1], d[2] - 1, +d[3], +d[4], +d[5]).getTime() : null;
                    }
                    if ((m & 0xFF00) !== 0xFF00) break;
                    o += 2 + len;
                }
            } catch (e) { /* no time in the photo */ }
            return null;
        },
        async pick(e) { /* Part 86: photos from the gallery, only while the office allows it */
            const files = [...e.target.files]; if (! files.length) return;
            this.failed = false;
            for (const file of files) {
                this.busy = true; this.pct = 0;
                const taken = (await this.when(file)) || file.lastModified || null;
                const out = window.dsShrinkPhoto ? await window.dsShrinkPhoto(file) : file;
                await new Promise(done => \$wire.upload('upload', out, () => \$wire.saveGalleryPhoto(taken).then(done), () => { this.failed = true; done() }, (ev) => { this.pct = ev.detail.progress }));
            }
            this.busy = false; e.target.value = '';
        },
        async send(e) {
            const files = [...e.target.files]; if (! files.length) return;
            for (const file of files) {
                this.busy = true; this.pct = 0; let out = file;
                out = window.dsShrinkPhoto ? await window.dsShrinkPhoto(file) : file;
                await new Promise(done => \$wire.upload('upload', out, () => \$wire.savePhoto().then(done), () => { this.failed = true; done() }, (ev) => { this.pct = ev.detail.progress }));
            }
            this.busy = false;
        } }";
@endphp
<x-filament-panels::page>
<div class="ds-sa ds-dr" x-data x-on:driver-app-buzz.window="if (navigator.vibrate) navigator.vibrate($event.detail.ok ? 60 : [80, 60, 80])">
    {{-- Part 88: the phone remembers who signs in here (and the last email or mobile), for after Sign out --}}
    <span class="hidden" wire:ignore x-init="try { @if ($pinToken) localStorage.setItem('ds_pin_user', @js($pinToken)); @else localStorage.removeItem('ds_pin_user'); @endif @if ($pinWho !== '') localStorage.setItem('ds_who', @js($pinWho)); @endif } catch (e) {}"></span>

    {{-- Signal bar: drawn by driver-offline.js (shows "No signal", "waiting to send", "needs attention"). --}}
    <div id="ds-net" class="dso-net" wire:ignore aria-live="polite"></div>

    {{-- Truck tracking: location during trips, after the driver agrees once. --}}
    @include('filament.delivery.partials.tracking', ['tracking' => $tracking])

    {{-- ============================== today ============================== --}}
    @if ($screen === 'home')
        <section class="ds-sa__screen" wire:key="home">
            <header class="ds-sa__hello">
                <span>
                    <small>{{ $trip ? 'Trip '.$trip->trip_number.($trip->truck?->plate_no ? ' · Truck '.$trip->truck->plate_no : '') : now()->format('l, F j') }}</small>
                    <strong>{{ $greeting }}, {{ $user?->first_name }}</strong>
                </span>
                @if ($chat)
                    @include('filament.chat.bubble', ['url' => \App\Filament\Delivery\Pages\Chat::getUrl(), 'n' => $chat['unread']])
                @endif
                @include('filament.voice.mute')
                <button type="button" class="ds-sa__help" x-on:click="$dispatch('open-help')" aria-label="Help">?</button>
                @include('filament.partials.app-me', ['initials' => $initials, 'name' => trim(($user?->first_name ?? '').' '.($user?->last_name ?? '')), 'place' => $trip ? 'Trip '.$trip->trip_number : 'Driver app', 'avatarClass' => 'is-green', 'pinUrl' => $pinUrl])
            </header>

            {{-- Part 86 (board 122): the office turned on gallery photos for this trip --}}
            @if ($galleryTrip)
                <div class="ds-dr__galbar" role="status"><b>Office allowed gallery photos until {{ $galleryTrip->until->format('g:i A') }}</b><small>{{ \App\Support\Deliveries\GalleryPhotos::line($galleryTrip) }}</small></div>
            @endif

            {{-- Part 54: an announcement not yet read: a strip at the top of the Driver app (opens Chats) --}}
            @if ($chat && ($ann = \App\Support\Chat\Announcements::forUser($user)->first(fn ($x) => ! $x->read_at || ($x->need_ack && ! $x->acked_at))))
                <a href="{{ \App\Filament\Delivery\Pages\Chat::getUrl() }}" class="ds-cht__ann ds-dr__annbar"><span><b>📢 ANUNSYO · {{ $ann->user?->first_name }}</b><small>Buksan ›</small></span><p>{{ \Illuminate\Support\Str::limit($ann->body, 110) }}</p></a>
            @endif

            @if ($seaCard)
                {{-- board 62: one trip for the truck, with every hub it carries --}}
                <div class="ds-sea">
                    <small>{{ $seaCard['code'] }} · {{ count($seaCard['hubs']) }} {{ \Illuminate\Support\Str::plural('trip', count($seaCard['hubs'])) }} · {{ $seaCard['total'] }} boxes</small>
                    <b>To {{ $seaCard['to'] }}</b>
                    <span class="ds-sea__hubs">@foreach ($seaCard['hubs'] as $h)<i>{{ $h['name'] }} {{ $h['n'] }}</i>@endforeach</span>
                    <a href="{{ \App\Filament\Delivery\Pages\AtPort::getUrl() }}" class="ds-sa__primary ds-sea__btn">{{ $seaCard['counted'] !== null ? 'Counted '.$seaCard['counted'].' · change' : ($seaCard['lcl'] ? 'Arrived at the forwarder' : 'Arrived at port') }}</a>
                    <small>{{ $seaCard['lcl'] ? 'Then: count the boxes, photo of the forwarder receipt and waybill.' : 'Then: count the boxes, photo of the port receipt.' }}</small>
                </div>
            @endif
            @if ($roro)
                {{-- board 62: our truck rides the ship and drops at each hub --}}
                <div class="ds-fd__home ds-roro">
                    <span aria-hidden="true">⛴️</span>
                    <span><b>RoRo · {{ $roro['code'] }}</b><small>{{ $roro['now'] }}</small></span>
                </div>
                @if ($roro['next'])
                    <button type="button" class="ds-sa__primary ds-roro__btn" wire:click="roroStep('{{ $roro['next'][0] }}')" wire:confirm="{{ $roro['next'][1] }}?">{{ $roro['next'][1] }}</button>
                @endif
            @endif
            @if (\App\Support\Fuel\Fuel::ready())
                <a href="{{ \App\Filament\Delivery\Pages\Fuel::getUrl() }}" class="ds-fd__home"><span aria-hidden="true">⛽</span><span><b>Add fuel</b><small>Photo of the receipt and the odometer</small></span><span class="ds-sa__chev">›</span></a>
            @endif

            @if (! $trip && $closedTrip)
                <div class="ds-ts ds-ts--closed">
                    <small>Trip {{ $closedTrip->trip_number }} done · truck released</small>
                    <strong>{{ $closedDelivered ? 'All '.$closedDelivered.' boxes delivered' : 'Trip closed' }}</strong>
                    <span>Every box is delivered or returned. Thank you! Your next trip shows here when the office makes it.</span>
                </div>
            @elseif (! $trip)
                <div class="ds-sa__empty">
                    <span class="ds-sa__empty-icon">@include('filament.scan.icon', ['name' => 'truck'])</span>
                    <strong>You're not on a trip right now</strong>
                    <p>When the office puts you on a truck, today's boxes show up here. Pull down or reopen the app to refresh.</p>
                </div>
            @else
                @if ($stageCard)
                        <div class="ds-ts ds-ts--{{ $stage }}">
                            <small>{{ $stageCard[0] }}</small>
                            <strong>Trip {{ $trip->trip_number }}</strong>
                            <span>{{ $stageCard[1] }}</span>
                            @if ($canTake)
                                @if (\App\Support\Trips\Odometer::ready())
                                    {{-- Part 96 (board 128b): the odometer first (optional: Skip) --}}
                                    @include('filament.delivery.partials.odometer-sheet', ['kind' => 'start', 'trip' => $trip, 'label' => 'I take the trip · '.$p['total'].' boxes', 'call' => 'takeTrip', 'hint' => 'Before you leave: the number on the odometer, and a photo of it.'])
                                @else
                                    <button type="button" class="ds-sa__primary" wire:click="takeTrip" wire:confirm="Take trip {{ $trip->trip_number }} with {{ $p['total'] }} boxes?">I take the trip · {{ $p['total'] }} boxes</button>
                                @endif
                            @endif
                        </div>
                @endif
                @if ($nextTrip)
                    <div class="ds-ts ds-ts--next">
                        <small>Next trip waiting for this truck</small>
                        <strong>Trip {{ $nextTrip->trip_number }}</strong>
                        <span>It shows here as soon as trip {{ $trip->trip_number }} is closed.</span>
                    </div>
                @endif
                @if ($finished)
                    <div class="ds-dr__celebrate">
                        <span class="ds-sa__ring is-big"><svg viewBox="0 0 110 110"><circle cx="55" cy="55" r="48" class="is-track"/><circle cx="55" cy="55" r="48" class="is-fill is-ok" style="stroke-dasharray: 302; stroke-dashoffset: 0"/></svg><span><i><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.6" stroke-linecap="round" stroke-linejoin="round"><path d="m5 12.5 4.5 4.5L19 7.5"/></svg></i></span></span>
                        <strong>All {{ $p['total'] }} boxes delivered</strong>
                        <p>Great work. The office can see every delivery and photo.</p>
                    </div>
                @else
                    <div class="ds-sa__today">
                        <span class="ds-sa__ring is-mid">
                            <svg viewBox="0 0 110 110"><circle cx="55" cy="55" r="46" class="is-track"/><circle cx="55" cy="55" r="46" class="is-fill is-green" style="stroke-dashoffset: {{ $ring($p['delivered'], $p['total']) }}"/></svg>
                            <span><strong>{{ $p['delivered'] }}</strong><small>of {{ $p['total'] }} delivered</small></span>
                        </span>
                        <dl>
                            <dt>Delivered</dt><dd class="is-ok">{{ $p['delivered'] }}</dd>
                            <dt>Still on the truck</dt><dd>{{ $p['left'] }} left</dd>
                            <dt>Not delivered</dt><dd class="is-warn">{{ $p['notDelivered'] }}</dd>
                        </dl>
                    </div>

                    <button type="button" class="ds-sa__primary ds-dr__scanbtn" wire:click="go('scan')" x-on:click="window.dsWarmCamera && window.dsWarmCamera()">
                        <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round"><path d="M4 8V5a1 1 0 0 1 1-1h3M16 4h3a1 1 0 0 1 1 1v3M20 16v3a1 1 0 0 1-1 1h-3M8 20H5a1 1 0 0 1-1-1v-3M7 12h10"/></svg>
                        Scan a box to deliver
                    </button>
                    @if ($stage === 'road' && $seaBack)
                        {{-- Part 100 (board 136): sea trip: the truck comes back, the boxes go on with the ship --}}
                        <div style="padding: .85rem 1rem; border-radius: 1.1rem; background: rgb(31 138 91 / .18); font-size: .92rem; line-height: 1.5">⛴️ {{ $seaBack }}: the boxes go on with the ship. You don’t deliver or scan them back.</div>
                        @if (\App\Support\Trips\Odometer::ready())
                            @include('filament.delivery.partials.odometer-sheet', ['kind' => 'end', 'trip' => $trip, 'label' => 'Back from the port', 'call' => 'backAtHub', 'hint' => 'Trip '.$trip->trip_number.' closes and the truck is free for the next trip. The boxes stay on sea shipment '.$seaBack.'.'])
                        @else
                            <button type="button" class="ds-sa__primary" wire:click="backAtHub" wire:confirm="Back from the port? Trip {{ $trip->trip_number }} closes and the truck is free. The boxes stay on sea shipment {{ $seaBack }}.">Back from the port</button>
                        @endif
                    @elseif ($stage === 'road')
                        @if (\App\Support\Trips\Odometer::ready())
                            {{-- Part 96 (board 128b): the odometer at the end (optional: Skip) --}}
                            @include('filament.delivery.partials.odometer-sheet', ['kind' => 'end', 'trip' => $trip, 'label' => 'Back at the hub', 'call' => 'backAtHub', 'secondary' => true, 'hint' => 'Back at the hub: the number on the odometer, and a photo. Boxes not delivered ('.$p['left'].') are given to the hub and scanned back.'])
                        @else
                            <button type="button" class="ds-sa__secondary" wire:click="backAtHub" wire:confirm="Back at the hub? Boxes not delivered ({{ $p['left'] }}) are given to the hub and scanned back.">Back at the hub</button>
                        @endif
                    @endif
                @endif

                @if ($priority->isNotEmpty())
                    <p class="ds-sa__label">Priority boxes</p>
                    <div class="ds-sa__list">
                        @foreach ($priority as $b)
                            <button type="button" class="ds-sa__row" wire:click="scan(@js($b['invoice']))"><span class="ds-sa__rowtext"><strong>{{ $b['invoice'] }} · {{ $b['name'] }}</strong><small>{{ $b['address'] }}</small></span><span class="ds-sa__chev">›</span></button>
                        @endforeach
                    </div>
                @endif

                @if ($problems->isNotEmpty())
                    <p class="ds-sa__label">Check before handing over</p>
                    <div class="ds-sa__list is-warn">
                        @foreach ($problems as $b)
                            <button type="button" class="ds-sa__row" wire:click="scan(@js($b['invoice']))"><span class="ds-sa__rowtext"><strong>{{ $b['invoice'] }} · {{ $b['issue'] }}</strong><small>{{ $b['name'] }}{{ $b['remarks'] ? ' · '.$b['remarks'] : '' }}</small></span><span class="ds-sa__chev">›</span></button>
                        @endforeach
                    </div>
                @endif

                @if ($stops->isNotEmpty())
                    @include('filament.delivery.partials.stops', ['stops' => $stops])
                @elseif ($areas->isNotEmpty())
                    <div class="ds-dr__labelrow"><p class="ds-sa__label">Where to go next</p><button type="button" wire:click="go('list')">All boxes ›</button></div>
                    <div class="ds-sa__list">
                        @foreach ($areas->take(6) as $a)
                            <button type="button" class="ds-sa__row" wire:click="area(@js($a['barangay'] ?: $a['city']))">
                                <span class="ds-sa__rowtext"><strong>{{ $a['barangay'] ? $a['barangay'].', ' : '' }}{{ $a['city'] }}</strong><small>{{ $a['boxes'] }} {{ str('box')->plural($a['boxes']) }} · {{ $a['stops']->count() }} {{ str('stop')->plural($a['stops']->count()) }}</small></span>
                                <span class="ds-sa__chev">›</span>
                            </button>
                        @endforeach
                    </div>
                @endif

                @if ($delivered->isNotEmpty())
                    <p class="ds-sa__label">Delivered today</p>
                    <div class="ds-sa__list">
                        @foreach ($delivered as $d)
                            <div class="ds-sa__row ds-dr__done">
                                @if ($d['photo'])<img src="{{ $d['photo'] }}" alt="" class="ds-dr__thumb">@endif
                                <span class="ds-sa__rowtext"><strong>{{ $d['invoice'] }} · {{ $d['name'] }}</strong><small>{{ $d['time'] }}</small></span>
                                @if ($d['undoMinutesLeft'])
                                    <button type="button" class="ds-dr__undo" wire:click="mountAction('undoDelivery', { tripinvoice: {{ $d['id'] }} })">Undo · {{ $d['undoMinutesLeft'] }} min left</button>
                                @else
                                    <span class="ds-dr__office">Office only</span>
                                @endif
                            </div>
                        @endforeach
                    </div>
                @endif

                @if ($crew->isNotEmpty())
                    <div class="ds-dr__crew">
                        @foreach ($crew as $c)
                            <span><i>{{ mb_strtoupper(mb_substr($c['name'], 0, 2)) }}</i>With {{ $c['name'] }}{{ $c['role'] ? ' ('.strtolower($c['role']).')' : '' }}</span>
                        @endforeach
                    </div>
                @endif
            @endif

            <footer class="ds-sa__foot">
                <span class="ds-sa__online"><i></i>Online · every delivery is saved</span>
                <span class="ds-sa__footlinks">
                    <button type="button" class="ds-pwa-install" onclick="window.dsInstallApp && window.dsInstallApp()">Install app</button>
                    <form method="POST" action="{{ filament()->getLogoutUrl() }}">@csrf<button type="submit">Sign out</button></form>
                </span>
            </footer>
            {{-- Part 87 (board 123 · P1b): after signing in with email + password, ask once (not forced) --}}
            @if ($pinOffer)
                <div class="ds-sa__sheet" wire:key="pin-offer">
                    <span class="ds-sa__grab"></span>
                    <span class="ds-dr__sheethead"><strong>🔢 Sign in faster next time?</strong><span>Set a 6-digit PIN. Next time on this phone you only type your PIN, no email or password.</span></span>
                    <a href="{{ $pinUrl }}" class="ds-sa__primary">Set a PIN</a>
                    <button type="button" class="ds-sa__secondary" wire:click="pinLater">Not now</button>
                    <small class="ds-pin__hint">You can also set it later: menu › Use a PIN</small>
                </div>
            @endif
        </section>
    @endif

    {{-- ============================== boxes ============================== --}}
    @if ($screen === 'list')
        <section class="ds-sa__screen" wire:key="list">
            <div class="ds-dr__listhead">
                <button type="button" class="ds-sa__back" wire:click="go('home')" aria-label="Back">‹</button>
                <strong>Boxes</strong>
                <button type="button" class="ds-dr__scanmini" wire:click="go('scan')" x-on:click="window.dsWarmCamera && window.dsWarmCamera()" aria-label="Scan a box"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round"><path d="M4 8V5a1 1 0 0 1 1-1h3M16 4h3a1 1 0 0 1 1 1v3M20 16v3a1 1 0 0 1-1 1h-3M8 20H5a1 1 0 0 1-1-1v-3M7 12h10"/></svg></button>
            </div>
            <label class="ds-dr__search"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round"><circle cx="11" cy="11" r="7"/><path d="m20 20-3.5-3.5"/></svg>
                <input type="search" wire:model.live.debounce.350ms="search" placeholder="Name, box number or barangay" aria-label="Search boxes">
            </label>
            @php($tabs = ['todo' => 'To deliver', 'delivered' => 'Delivered', 'missed' => 'Not delivered'])
            @php($ti = array_search($tab, array_keys($tabs), true) ?: 0)
            <div class="ds-sa__seg is-3">
                <span class="ds-sa__segthumb is-light" style="left: calc(4px + {{ $ti }} * (100% - 8px) / 3)"></span>
                @foreach ($tabs as $k => $l)
                    <button type="button" wire:click="setTab('{{ $k }}')" @class(['is-on' => $tab === $k])>{{ $l }} · {{ $counts[$k] ?? 0 }}</button>
                @endforeach
            </div>
            <div class="ds-dr__rows">
                @forelse ($rows as $r)
                    @php($inv = $r->invdata)
                    <div class="ds-dr__card" wire:key="r-{{ $r->id }}">
                        <button type="button" class="ds-dr__cardmain" @if (! $r->is_delivered) wire:click="openBox({{ $r->id }})" @endif>
                            <span class="ds-dr__cardtop"><strong>{{ $r->invoice }}</strong>
                                @if ($r->is_delivered)
                                    <em class="is-ok">{{ ($r->delivered_at ?? $r->updated_at)?->format('g:i A') }}</em>
                                @elseif ($r->latestDeliveryAttempt && $r->latestDeliveryAttempt->tripinvoice_id === $r->id)
                                    <em class="is-warn">{{ $r->latestDeliveryAttempt->reason->getLabel() }}</em>
                                @elseif ($r->delivery_attempts_count > 0)
                                    @php($n = $r->delivery_attempts_count + 1)
                                    <em class="is-try">{{ $n === 2 ? '2nd' : ($n === 3 ? '3rd' : $n.'th') }} try{{ $n >= \App\Support\Deliveries\NextTry::MAX_TRIES ? ' · last' : '' }}</em>
                                @else
                                    <em>To deliver</em>
                                @endif
                            </span>
                            <span class="ds-dr__name">{{ \Illuminate\Support\Str::title($inv?->receiver_name) }}</span>
                            <small>{{ collect([$inv?->receiver_address, $inv?->receiver_barangay, $inv?->receiver_city])->filter()->map(fn ($x) => \Illuminate\Support\Str::title($x))->join(', ') }}</small>
                        </button>
                        @if ($chat)
                            <a class="ds-dr__chat" href="{{ \App\Filament\Delivery\Pages\Chat::getUrl(['stop' => $r->id]) }}" aria-label="Chat tungkol sa {{ $r->invoice }}">💬@if ($chat['stops'][$r->id] ?? 0)<em>{{ $chat['stops'][$r->id] }}</em>@endif</a>
                        @endif
                        @if ($inv?->receiver_mobile_no)
                            <a class="ds-dr__call" href="tel:{{ preg_replace('/[^0-9+]/', '', $inv->receiver_mobile_no) }}" aria-label="Call {{ $inv->receiver_name }}"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M5 4h4l2 5-2.5 1.5a11 11 0 0 0 5 5L15 13l5 2v4a2 2 0 0 1-2 2A16 16 0 0 1 3 6a2 2 0 0 1 2-2"/></svg></a>
                        @endif
                    </div>
                @empty
                    <div class="ds-sa__note">{{ $search !== '' ? 'No boxes match “'.$search.'”.' : 'Nothing here.' }}</div>
                @endforelse
            </div>
        </section>
    @endif

    {{-- ============================== scan ============================== --}}
    @if ($screen === 'scan')
        <section class="ds-sa__screen ds-sa__scan" wire:key="scan">
            <div class="ds-sa__cam" wire:ignore
                 x-data="barcodeScanner(@js(\App\Support\ScanModes::scanner('scan', 3000)))">
                <video x-ref="video" playsinline muted autoplay></video>
                <div class="ds-sa__frame" x-bind:class="{ 'is-hit': flash }"><i></i><i></i><i></i><i></i><span x-show="scanning" class="ds-sa__sweep"></span></div>
                <p class="ds-sa__camtext" x-show="loading" x-cloak>Starting camera…</p>
                <p class="ds-sa__camtext is-error" x-show="error" x-text="error" x-cloak></p>
                <p class="ds-sa__camtext is-hint" x-show="hint && ! error" x-text="hint" x-cloak></p>
                @include('filament.scan.cam-extras')
                <div class="ds-sa__controls">
                    <label class="ds-sa__type">
                        <input type="text" x-model="manualCode" x-on:keydown.enter.prevent="submitManual()" placeholder="Type a box number" autocomplete="off" autocapitalize="characters" spellcheck="false" enterkeyhint="go" aria-label="Box number">
                        <button type="button" x-on:click="submitManual()" aria-label="Find">→</button>
                    </label>
                    <div class="ds-sa__buttons">
                        <button type="button" class="ds-sa__round" x-show="torchSupported && scanning" x-on:click="toggleTorch()" x-bind:class="{ 'is-on': torchOn }" aria-label="Flashlight" x-cloak><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M9 2h6l-1 6h-4zM10 8h4v12a2 2 0 0 1-4 0z"/></svg></button>
                        <button type="button" class="ds-sa__shutter" x-on:click="toggle()" x-bind:aria-label="scanning ? 'Stop camera' : 'Start camera'"><span x-bind:class="{ 'is-live': scanning }"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round"><path d="M4 8V5a1 1 0 0 1 1-1h3M16 4h3a1 1 0 0 1 1 1v3M20 16v3a1 1 0 0 1-1 1h-3M8 20H5a1 1 0 0 1-1-1v-3M7 12h10"/></svg></span></button>
                        <button type="button" class="ds-sa__round" x-show="scanning && cameras.length > 1" x-on:click.stop="listCameras(true).then(() => camList = ! camList)" x-bind:class="{ 'is-on': camList }" aria-label="Switch camera" x-cloak><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M4 8h3l2-3h6l2 3h3v11H4z"/><path d="M9.5 12.5a2.6 2.6 0 0 1 4.6-1.4M14.5 14a2.6 2.6 0 0 1-4.6 1.4"/><path d="m14.4 9.6-.1 1.7-1.6-.2M9.6 16.4l.1-1.7 1.6.2"/></svg></button>
                        <button type="button" class="ds-sa__round is-text" wire:click="go('list')" aria-label="Boxes"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round"><path d="M8 6h12M8 12h12M8 18h12M4 6h.01M4 12h.01M4 18h.01"/></svg></button>
                    </div>
                </div>
            </div>

            <header class="ds-sa__bar">
                <button type="button" class="ds-sa__back" wire:click="go('home')" aria-label="Back">‹</button>
                <span class="ds-sa__bartext"><small>Deliver</small><strong>{{ $trip ? 'Trip '.$trip->trip_number : 'No trip' }}</strong></span>
                <span class="ds-sa__ring is-tiny"><svg viewBox="0 0 110 110"><circle cx="55" cy="55" r="46" class="is-track"/><circle cx="55" cy="55" r="46" class="is-fill is-green" style="stroke-dashoffset: {{ $ring($p['delivered'], $p['total']) }}"/></svg></span>
                <span class="ds-sa__count"><strong>{{ $p['delivered'] }}</strong><small>of {{ $p['total'] }}</small></span>
            </header>

            <span class="hidden" wire:key="pz-{{ $sheet ?? 'none' }}-{{ $boxId ?? 0 }}" x-init="$dispatch('ds-scanner', { paused: @js((bool) $sheet) })"></span>

            @if ($just)
                <div class="ds-dr__toast" wire:key="toast-{{ $just->id }}" x-data="{ left: {{ $justLink ? 60 : 15 }} }" x-init="const t = setInterval(() => { left--; if (left <= 0) { clearInterval(t); $wire.set('justDelivered', null) } }, 1000)">
                    <span class="ds-sa__mark is-ok"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="3" stroke-linecap="round" stroke-linejoin="round"><path d="m5 12.5 4.5 4.5L19 7.5"/></svg></span>
                    <span><strong>{{ $just->invoice }} delivered</strong><small>{{ $justPhotos }} {{ str('photo')->plural($justPhotos) }} saved · undo for <span x-text="left"></span> s</small>@if ($justLink)<a class="ds-dr__receiptlink" href="{{ $justLink }}" target="_blank" rel="noopener">📄 Show the receipt to the receiver</a>@endif</span>
                    <button type="button" wire:click="undoJust"><svg viewBox="0 0 40 40"><circle cx="20" cy="20" r="18" class="is-track"/><circle cx="20" cy="20" r="18" class="is-fill"/></svg>Undo</button>
                </div>
            @endif

            @if ($sheet === 'found' && $box)
                @php($inv = $box->invdata)
                @php($addr = collect([$inv?->receiver_address, $inv?->receiver_barangay, $inv?->receiver_city, $inv?->receiver_province])->filter()->map(fn ($x) => \Illuminate\Support\Str::title($x))->join(', '))
                <div class="ds-sa__sheet" wire:key="found-{{ $box->id }}">
                    <span class="ds-sa__grab"></span>
                    <div class="ds-dr__tags"><span class="ds-dr__ontruck">On your truck</span><strong>{{ $box->invoice }}</strong>@if ($inv?->boxtype)<em>{{ $inv->boxtype }}</em>@endif</div>
                    <div class="ds-dr__receiver"><strong>{{ \Illuminate\Support\Str::title($inv?->receiver_name) }}</strong><span>{{ $addr }}</span></div>
                    <div class="ds-dr__two">
                        @if ($inv?->receiver_mobile_no)
                            <a href="tel:{{ preg_replace('/[^0-9+]/', '', $inv->receiver_mobile_no) }}"><svg viewBox="0 0 24 24" fill="none" stroke="#34c38f" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M5 4h4l2 5-2.5 1.5a11 11 0 0 0 5 5L15 13l5 2v4a2 2 0 0 1-2 2A16 16 0 0 1 3 6a2 2 0 0 1 2-2"/></svg>Call</a>
                        @endif
                        <a href="https://www.google.com/maps/search/?api=1&query={{ urlencode($addr.', Philippines') }}" target="_blank" rel="noopener"><svg viewBox="0 0 24 24" fill="none" stroke="#5aa8ff" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="m3 11 18-8-8 18-2-8z"/></svg>Directions</a>
                    </div>
                    <span class="ds-dr__meta">From {{ \Illuminate\Support\Str::title($inv?->sender_name) ?: 'sender' }}@if ($household && $household['count'] > 1) · {{ $household['count'] }} boxes for this house, {{ $household['delivered'] }} delivered @endif</span>
                    @if ($lastTry)
                        <div class="ds-dr__lasttry">
                            <span class="ds-dr__trybadge">{{ $tryNo === 2 ? '2nd' : ($tryNo === 3 ? '3rd' : $tryNo.'th') }} try{{ $tryNo >= \App\Support\Deliveries\NextTry::MAX_TRIES ? ' · last' : '' }}</span>
                            <b>Last time · {{ $lastTry->created_at->format('M j, g:i A') }}{{ filled($lastTry->user?->full_name) ? ' · '.$lastTry->user->full_name : '' }}</b>
                            <span>{{ $lastTry->reason->getLabel() }}</span>
                            @if ($lastTry->note)<q>{{ $lastTry->note }}</q>@endif
                            @if (in_array($lastTry->reason, [\App\Enums\FailedDeliveryReason::NoOneHome, \App\Enums\FailedDeliveryReason::PhoneUnreachable, \App\Enums\FailedDeliveryReason::Rescheduled], true) && $inv?->receiver_mobile_no)
                                <small>📞 Call before you go.</small>
                            @endif
                        </div>
                    @endif
                    @if ($risk && $risk['score'] >= 50)
                        <span class="ds-dr__risk"><b>Heads up · may not be delivered</b>{{ implode(' · ', $risk['reasons']) }}. {{ $inv?->receiver_mobile_no ? 'Call before you go.' : '' }}</span>
                    @endif
                    <button type="button" class="ds-sa__primary is-green" wire:click="startDeliver">Deliver this box</button>
                    <button type="button" class="ds-sa__secondary" wire:click="startMiss">Can't deliver</button>
                </div>
            @endif

            @if ($sheet === 'deliver' && $box)
                <div class="ds-sa__sheet" wire:key="deliver-{{ $box->id }}">
                    <span class="ds-sa__grab"></span>
                    <span class="ds-dr__sheethead"><small>{{ $box->invoice }} · {{ \Illuminate\Support\Str::title($box->invdata?->receiver_name) }}</small><strong>Proof of delivery</strong><span>Take as many photos as you need: the house, the box at the door, the receiver.</span></span>
                    @if ($otherCode)
                        <div class="ds-dr__other" role="status"><span><b>Another box read: {{ $otherCode }}</b><small>This delivery stays open.</small></span><button type="button" wire:click="openOther">Open it</button><button type="button" class="is-x" wire:click="$set('otherCode', null)" aria-label="Stay on this box">✕</button></div>
                    @endif
                    @if ($gallery)
                        <div class="ds-dr__galbar" role="status"><b>Gallery photos allowed until {{ $gallery->until->format('g:i A') }}</b></div>
                    @endif
                    <div class="ds-dr__grid is-big" x-data="{{ $photoJs }}">
                        <input type="file" accept="image/*" capture="environment" x-ref="file" class="hidden" x-on:change="send($event)">
                        @if ($gallery)
                            <input type="file" accept="image/*" multiple x-ref="gal" class="hidden" x-on:change="pick($event)">
                        @endif
                        @foreach ($photoUrls as $i => $url)
                            <span class="ds-dr__proof" wire:key="ph-{{ $i }}-{{ md5($url) }}"><img src="{{ $url }}" alt="Photo {{ $i + 1 }}" x-on:click="view({{ $i }}, @js(array_values($photoUrls)))"><b>{{ $i + 1 }} / {{ count($photoUrls) }}{{ in_array($i, $galleryIdx, true) ? ' · gallery' : '' }}</b><em x-on:click="view({{ $i }}, @js(array_values($photoUrls)))">⤢ Open</em><button type="button" wire:click="removePhoto({{ $i }})" aria-label="Remove photo {{ $i + 1 }}">✕</button></span>
                        @endforeach
                        <button type="button" class="ds-dr__add" x-on:click="take()" x-bind:disabled="busy">
                            <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M4 8h3l2-3h6l2 3h3v11H4z"/><circle cx="12" cy="13" r="3.5"/></svg>
                            <span x-show="! busy">{{ $photoUrls ? 'Add another' : 'Take photo' }}</span>
                            <span x-show="busy" x-cloak>Saving… <span x-text="pct + '%'"></span></span>
                        </button>
                        @if ($gallery)
                            <button type="button" class="ds-dr__add is-gallery" x-on:click="$refs.gal.click()" x-bind:disabled="busy">
                                <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><rect x="3" y="5" width="18" height="14" rx="2"/><circle cx="9" cy="10" r="1.6"/><path d="m21 16-5-5-8 8"/></svg>
                                <span>From gallery</span>
                            </button>
                        @endif
                        <p class="ds-sa__err" x-show="failed" x-cloak>The photo did not upload. Try again.</p>
                    </div>
                    @if ($galleryIdx)
                        {{-- Part 86: the real delivery time, from the gallery photo --}}
                        <label class="ds-dr__block ds-dr__at">
                            <span class="ds-dr__blocklabel">Delivered at</span>
                            <input type="datetime-local" class="ds-sa__note-in" wire:model="deliveredAt" min="{{ $atMin }}" max="{{ $atMax }}" required>
                            <small>{{ $deliveredAt ? 'From the photo. Change it if it is wrong.' : 'The photo does not say when. Set the time you delivered it.' }}</small>
                        </label>
                    @endif
                    {{-- Part 44 (boards 69, 70b): box condition, then the paper receipt or a signature on this phone --}}
                    @php($dmg = $condition === 'damaged')
                    @php($signing = $dmg || $receipt === 'phone')
                    <div class="ds-dr__block">
                        <span class="ds-dr__blocklabel">Box condition</span>
                        <div class="ds-sa__seg is-2" role="group" aria-label="Box condition">
                            <span @class(['ds-sa__segthumb', 'is-damaged' => $dmg]) style="left: calc(4px + {{ $dmg ? 1 : 0 }} * (100% - 8px) / 2)"></span>
                            <button type="button" wire:click="setCondition('good')" @class(['is-on' => ! $dmg])><i class="is-good"></i>Good</button>
                            <button type="button" wire:click="setCondition('damaged')" @class(['is-on' => $dmg])><i class="is-damaged"></i>Damaged</button>
                        </div>
                        @if ($dmg)
                            <p @class(['ds-dr__need', 'is-done' => count($photoUrls) >= 2])>{{ count($photoUrls) >= 2 ? '✓' : '⚠' }} Damaged: 2 photos needed · the whole box, and the damage up close ({{ min(2, count($photoUrls)) }} of 2)</p>
                            <span class="ds-dr__blocklabel">What is damaged?</span>
                            <div class="ds-dr__chips is-bad" role="group" aria-label="What is damaged">
                                @foreach ($damageList as $k => $l)
                                    <button type="button" wire:click="toggleDamage('{{ $k }}')" @class(['is-on' => in_array($k, $damage, true)]) aria-pressed="{{ in_array($k, $damage, true) ? 'true' : 'false' }}">{{ $l }}</button>
                                @endforeach
                            </div>
                            <input type="text" class="ds-sa__note-in" wire:model.blur="damageNote" maxlength="290" placeholder="Anything else? (optional)" aria-label="Damage note">
                        @endif
                    </div>

                    <div class="ds-dr__block">
                        <span class="ds-dr__blocklabel">Delivery receipt</span>
                        @if ($dmg)
                            <p class="ds-dr__hint">Damaged: the receiver signs on this phone that they saw the damage. They get an SMS with the link to the signed receipt.</p>
                        @else
                            <div class="ds-sa__seg is-2" role="group" aria-label="Delivery receipt">
                                <span class="ds-sa__segthumb is-light" style="left: calc(4px + {{ $receipt === 'phone' ? 1 : 0 }} * (100% - 8px) / 2)"></span>
                                <button type="button" wire:click="setReceipt('paper')" @class(['is-on' => $receipt !== 'phone'])>📄 Paper receipt</button>
                                <button type="button" wire:click="setReceipt('phone')" @class(['is-on' => $receipt === 'phone'])>✍ Sign on the phone</button>
                            </div>
                            @if ($receipt === 'phone')
                                <span class="ds-dr__blocklabel">Why no paper?</span>
                                <div class="ds-dr__chips" role="group" aria-label="Why no paper">
                                    @foreach ($paperList as $k => $l)
                                        <button type="button" wire:click="$set('paperWhy', '{{ $k }}')" @class(['is-on' => $paperWhy === $k])>{{ $l }}</button>
                                    @endforeach
                                </div>
                            @else
                                <p class="ds-dr__hint">The receiver signs your paper receipt, like today. Bring it back to the office.</p>
                            @endif
                        @endif

                        @if ($signing)
                            <label class="ds-dr__field"><span>Received by</span><input type="text" class="ds-sa__note-in" wire:model.blur="signName" maxlength="117" placeholder="Name of the person who received it" aria-label="Received by"></label>
                            <div class="ds-dr__chips is-light" role="group" aria-label="Relationship">
                                @foreach ($relList as $r)
                                    <button type="button" wire:click="$set('signRel', '{{ $r }}')" @class(['is-on' => $signRel === $r])>{{ $r }}</button>
                                @endforeach
                            </div>
                            <div class="ds-dr__sign" wire:ignore wire:key="sign-{{ $box->id }}-{{ $dmg ? 1 : 0 }}" x-data="dsSignPad(@js($dmg))" x-on:ds-sign-clear.window="clear()">
                                <p class="ds-dr__signtext" x-text="damaged ? 'I received this box damaged. I saw the damage before I signed.' : 'I received this box in good condition.'"></p>
                                <canvas x-ref="pad" aria-label="Sign here with your finger"></canvas>
                                <span class="ds-dr__signhint" x-show="empty">✍ Sign here with your finger</span>
                                <div class="ds-dr__signbar"><button type="button" x-on:click="clear()">Clear</button><span x-show="! empty" x-cloak>✓ Signed</span></div>
                            </div>
                            <label class="ds-dr__cant"><input type="checkbox" wire:model.live="cantSign"> The receiver can't sign (the receipt says so)</label>
                        @endif
                    </div>
                    @php($need = $dmg ? 2 : 1)
                    @php($ready = count($photoUrls) >= $need && (! $signing || (trim($signName) !== '' && ($signature || $cantSign) && ($dmg ? ($damage || trim($damageNote) !== '') : (bool) $paperWhy))))
                    <button type="button" @class(['ds-sa__primary', 'is-green' => $ready && ! $dmg, 'is-red' => $ready && $dmg, 'is-off' => ! $ready]) wire:click="confirmDelivered" @disabled(! $ready)>
                        @if (count($photoUrls) < $need)
                            {{ $dmg ? 'Take 2 photos' : 'Take at least 1 photo' }}
                        @elseif ($signing && ! $signature && ! $cantSign)
                            Ask the receiver to sign
                        @elseif (! $ready)
                            {{ $dmg ? 'Tap what is damaged' : (trim($signName) === '' ? 'Type who received it' : 'Tap why there is no paper') }}
                        @else
                            Delivered{{ $dmg ? ' · damaged' : '' }}{{ $signing ? ' · signed' : '' }} · {{ count($photoUrls) }} {{ str('photo')->plural(count($photoUrls)) }}
                        @endif
                    </button>
                    <button type="button" class="ds-dr__link" wire:click="backToBox">Back</button>
                </div>
            @endif

            @if ($sheet === 'miss' && $box)
                <div class="ds-sa__sheet is-warn" wire:key="miss-{{ $box->id }}">
                    <span class="ds-sa__grab"></span>
                    <span class="ds-dr__sheethead is-warn"><small>{{ $box->invoice }} · {{ \Illuminate\Support\Str::title($box->invdata?->receiver_name) }}</small><strong>Why couldn't you deliver it?</strong></span>
                    <div class="ds-dr__chips" role="group" aria-label="Reason">
                        @foreach ($reasons as $r)
                            <button type="button" wire:click="$set('reason', '{{ $r->value }}')" @class(['is-on' => $reason === $r->value])>{{ $r->getLabel() }}</button>
                        @endforeach
                    </div>
                    @if ($voiceOn)
                        <div class="ds-dr__voice" x-data="{
                            ok: !! (window.SpeechRecognition || window.webkitSpeechRecognition), on: false, busy: false, heard: '',
                            start() {
                                const R = window.SpeechRecognition || window.webkitSpeechRecognition; if (! R) return;
                                const r = new R(); r.lang = 'fil-PH'; r.interimResults = true; r.continuous = false;
                                this.heard = ''; this.on = true;
                                r.onresult = (e) => { this.heard = Array.from(e.results).map(x => x[0].transcript).join(' ') };
                                r.onerror = () => { this.on = false };
                                r.onend = () => { this.on = false; if (this.heard.trim()) { this.busy = true; $wire.voiceFill(this.heard).then(() => this.busy = false) } };
                                r.start(); this.rec = r;
                            },
                            stop() { this.rec && this.rec.stop() }
                        }" x-show="ok" x-cloak>
                            <button type="button" x-on:click="on ? stop() : start()" x-bind:class="{ 'is-on': on }" x-bind:disabled="busy" aria-label="Say what happened">
                                <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round"><rect x="9" y="3" width="6" height="11" rx="3"/><path d="M5 11a7 7 0 0 0 14 0M12 18v3"/></svg>
                            </button>
                            <span>
                                <b x-text="on ? 'Listening… tap to stop' : (busy ? 'Filling in…' : 'Say what happened')"></b>
                                <small x-text="heard || 'Tagalog, Bisaya or English. The reason and note are filled in for you.'"></small>
                            </span>
                        </div>
                    @endif
                    <input type="text" class="ds-sa__note-in" wire:model.blur="note" maxlength="500" placeholder="{{ $reasonCase?->notePrompt() ?? 'Note' }}{{ $reasonCase?->requiresNote() ? '' : ' (optional)' }}" aria-label="Note">
                    @if ($otherCode)
                        <div class="ds-dr__other" role="status"><span><b>Another box read: {{ $otherCode }}</b><small>This box stays open.</small></span><button type="button" wire:click="openOther">Open it</button><button type="button" class="is-x" wire:click="$set('otherCode', null)" aria-label="Stay on this box">✕</button></div>
                    @endif
                    <div class="ds-sa__photos" x-data="{{ $photoJs }}">
                        <input type="file" accept="image/*" capture="environment" x-ref="file" class="hidden" x-on:change="send($event)">
                        @foreach ($photoUrls as $i => $url)
                            <span class="ds-sa__shot ds-dr__proof is-small"><img src="{{ $url }}" alt="Photo {{ $i + 1 }}" x-on:click="view({{ $i }}, @js(array_values($photoUrls)))"><button type="button" wire:click="removePhoto({{ $i }})" aria-label="Remove photo">✕</button></span>
                        @endforeach
                        @if (count($photoUrls) < 3)
                            <button type="button" class="ds-sa__addphoto" x-on:click="take()" x-bind:disabled="busy">
                                <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M4 8h3l2-3h6l2 3h3v11H4z"/><circle cx="12" cy="13" r="3.5"/></svg>
                                <span x-show="! busy">{{ $reasonCase?->requiresPhoto() ? 'Add photo (needed)' : 'Add photo' }}</span><span x-show="busy" x-cloak>Saving…</span>
                            </button>
                        @endif
                    </div>
                    @if ($reasonCase === \App\Enums\FailedDeliveryReason::Rescheduled && $tryNo < \App\Support\Deliveries\NextTry::MAX_TRIES)
                        <span class="ds-dr__blocklabel">Which day did they ask for?</span>
                        <div class="ds-dr__chips" role="group" aria-label="Next try day">
                            @foreach ($nextChoices as $d => $l)
                                <button type="button" wire:click="$set('nextOn', '{{ $d }}')" @class(['is-on' => ($nextOn ?? array_key_first($nextChoices)) === $d])>{{ $l }}</button>
                            @endforeach
                        </div>
                    @endif
                    @if ($nextPlan)
                        <p @class(['ds-dr__next', 'is-office' => $nextPlan['office']])><b>{{ $nextPlan['office'] ? '🏢' : '📅' }} {{ $nextPlan['text'] }}</b><small>{{ $tryNo > 1 ? 'Try '.$tryNo.' of '.\App\Support\Deliveries\NextTry::MAX_TRIES.' · ' : '' }}{{ $nextPlan['office'] ? 'The box goes on the office list (Redelivery → Needs office).' : 'The box goes on the redelivery list for that day.' }}</small></p>
                    @endif
                    <button type="button" class="ds-sa__primary is-amber" wire:click="saveMissed">Keep it on the truck</button>
                    <button type="button" class="ds-dr__link" wire:click="backToBox">Back</button>
                </div>
            @endif

            @if ($sheet === 'which' && $which)
                {{-- board 57: two boxes with one number on the truck; pick the receiver on the sticker --}}
                <div class="ds-sa__sheet ds-which" wire:key="which-{{ $whichCode }}">
                    <span class="ds-sa__grab"></span>
                    <div class="ds-which__head"><span>{{ count($which) }}</span><span><strong>{{ count($which) }} boxes have number {{ $whichCode }}</strong><small>Which one? Look at the receiver on the sticker.</small></span></div>
                    @foreach ($which as $w)
                        <button type="button" class="ds-which__opt" wire:click="pickBox({{ $w['id'] }})" wire:key="w-{{ $w['id'] }}">
                            <span><strong>{{ $w['name'] }}</strong>@if ($w['place'])<small>{{ $w['place'] }}</small>@endif @if ($w['sender'])<em>from {{ $w['sender'] }}</em>@endif</span><b>›</b>
                        </button>
                    @endforeach
                    <button type="button" class="ds-sa__secondary" wire:click="closeSheet">Not this box · scan again</button>
                </div>
            @endif

            @if ($sheet === 'wrong')
                <div class="ds-sa__sheet is-bad" wire:key="wrong-{{ md5((string) $wrongText) }}">
                    <span class="ds-sa__grab"></span>
                    <div class="ds-sa__hit is-shake">
                        <span class="ds-sa__mark is-bad"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="3" stroke-linecap="round"><path d="M6 6l12 12M18 6 6 18"/></svg></span>
                        <span><strong>Not this box</strong><small>Check the label</small></span>
                    </div>
                    <p class="ds-sa__msg">{{ $wrongText }}</p>
                    <button type="button" class="ds-sa__secondary" wire:click="closeSheet">Scan another box</button>
                </div>
            @endif
        </section>
    @endif
</div>
<x-filament-actions::modals />
</x-filament-panels::page>
DISPATCH_FILE_END_8

# ---------------------------------------------------------------- resources/views/filament/shipping/detail.blade.php
mkdir -p 'resources/views/filament/shipping'
cat > 'resources/views/filament/shipping/detail.blade.php' <<'DISPATCH_FILE_END_9'
@php
    $peso = fn ($n) => '₱'.number_format((float) $n, 2);
@endphp
<x-filament-panels::page>
<div class="ds-sp">
    @php
        $unit = $s->mode === 'lcl' ? 'LCL lot' : ($s->mode === 'roro' ? 'RoRo truck' : 'container');
        $to = $s->mode === 'lcl' ? 'the forwarder' : ($s->mode === 'roro' ? 'the ship' : 'the port');
        $allBoxes = (int) $stopBoxes->sum();
        $canMode = ! $hubSide && in_array($s->status, ['preparing', 'sealed'], true);
    @endphp
    {{-- board 62: what it is, and how it goes --}}
    <div class="ds-sv__head">
        <span><small>Sea shipment · {{ $s->port_from ?: 'Manila' }} → {{ $s->port_to ?: $s->hub?->hub_name }}</small>
            <b>{{ $stops->count() }} {{ \Illuminate\Support\Str::plural('trip', $stops->count()) }} · {{ $allBoxes }} boxes · {{ $trucks->count() ?: 1 }} {{ \Illuminate\Support\Str::plural('truck', $trucks->count() ?: 1) }} · {{ \App\Support\Shipping\Shipments::label($s) }}</b></span>
        <span class="ds-sv__modes" role="group" aria-label="How it is shipped">
            @foreach (['container' => 'Container', 'roro' => 'RoRo', 'lcl' => 'LCL'] as $mk => $ml)
                <button type="button" @class(['is-on' => $s->mode === $mk]) @if ($canMode) wire:click="setMode('{{ $mk }}')" @else disabled @endif>{{ $ml }}</button>
            @endforeach
        </span>
    </div>

    <section class="ds-board__panel ds-sp__steps">
        @foreach ($steps as $k => $label)
            @php
                $i = array_search($k, $stepKeys);
                $now = array_search($s->status, $stepKeys);
            @endphp
            <span @class(['ds-sp__step', 'is-done' => $i < $now, 'is-now' => $i === $now])><i></i><b>{{ $label }}</b><small>{{ $whenOf($k) ?? '' }}</small></span>
        @endforeach
    </section>

    <div class="ds-sp__head">
        <span class="ds-sp__track"><span aria-hidden="true">{{ $s->mode === 'roro' ? '⛴️' : ($s->mode === 'lcl' ? '📦' : '🚢') }}</span><span><b>{{ $track }}</b><small>What the receiver sees on tracking</small></span></span>
        <span class="ds-sp__acts">
            @if ($canPress)
                <x-filament::button wire:click="advance" :color="$blockers ? 'gray' : 'primary'">Mark: {{ $nextLabel }}</x-filament::button>
            @endif
            @if ($canReceive)
                <x-filament::button color="success" wire:click="finishReceiving" wire:confirm="Finish receiving{{ $stops->count() > 1 ? ' at '.$receiveStop?->hub?->hub_name : '' }}? Boxes not scanned in get an Invoice Issue each.">Finish receiving{{ $stops->count() > 1 ? ' · '.$receiveStop?->hub?->hub_name : '' }}{{ $nextAfter ? ' · pass on to '.$nextAfter : '' }}</x-filament::button>
            @endif
        </span>
    </div>

    {{-- Part 100 (board 136): Truck to port waits until the trip is taken --}}
    @foreach ($notTaken as $nt)
        @php($drv = \App\Support\Trips\NotTaken::driver($nt))
        <div wire:key="nt-{{ $nt->id }}" style="display: flex; gap: .9rem; align-items: center; flex-wrap: wrap; padding: .85rem 1rem; border-radius: 1rem; background: #fff4c6; color: #0e2433">
            <span aria-hidden="true" style="width: 2.6rem; height: 2.6rem; flex: none; border-radius: .75rem; background: #f6be00; display: flex; align-items: center; justify-content: center; font-size: 1.2rem">🚚</span>
            <span style="flex: 1; min-width: 14rem"><b>Trip {{ $nt->trip_number }} not taken yet</b><br>
                <small style="color: #7a5a00">Truck to port waits until the leadman presses <b>I take the trip</b> in the Driver app. No driver app? Mark it as left.</small></span>
            <button type="button" wire:click="mountAction('markLeft', { trip: {{ $nt->id }} })" style="padding: .6rem .9rem; border-radius: .7rem; background: #0e2433; color: #fff; font-weight: 800; white-space: nowrap">Mark as left…</button>
            @if ($drv?->mobile_number)<a href="tel:{{ $drv->mobile_number }}" style="padding: .6rem .9rem; border-radius: .7rem; box-shadow: inset 0 0 0 1px #e0c97a; font-weight: 800; white-space: nowrap">📞 {{ $drv->first_name }}</a>@endif
        </div>
    @endforeach
    @if ($notTaken->isEmpty() && $takenTrip)
        <p style="margin: 0; color: #1f8a5b; font-weight: 700">✓ {{ $takenTrip->taken_by ? (\App\Models\User::find($takenTrip->taken_by)?->first_name ?? 'The driver') : 'The driver' }} took trip {{ $takenTrip->trip_number }} · {{ $takenTrip->taken_at?->format('g:i A') }} · {{ (int) $takenTrip->taken_boxes }} boxes</p>
    @endif

    @if ($canMode && $s->mode === 'container' && $allBoxes > 0 && $allBoxes < \App\Support\Shipping\Shipments::LCL_HINT)
        <div class="ds-sv__hint"><span>Few boxes ({{ $allBoxes }}): LCL with a forwarder may cost less than a whole container.</span><button type="button" class="ds-fu__link" wire:click="setMode('lcl')">Send as LCL</button></div>
    @endif

    {{-- the key details of this kind --}}
    @if ($s->mode === 'lcl' && ! $hubSide)
        <section class="ds-board__panel ds-sp__box ds-sv__lcl">
            <h3>LCL · with a forwarder (no van, no seal)</h3>
            <span class="ds-sv__lbl">Forwarder</span>
            <span class="ds-sv__chips">
                @foreach ($forwarders as $fw)
                    <button type="button" @class(['is-on' => (string) $fw->id === (string) ($f['forwarder_id'] ?? '')]) wire:click="pickForwarder({{ $fw->id }})" wire:key="fw-{{ $fw->id }}">{{ $fw->name }}</button>
                @endforeach
                <a class="ds-sv__chipadd" href="{{ \App\Filament\Pages\Forwarders::getUrl() }}" target="_blank">＋ New forwarder</a>
            </span>
            @php($fwSel = $forwarders->firstWhere('id', (int) ($f['forwarder_id'] ?? 0)))
            <div class="ds-sp__fields">
                <label><span>Hand over at (our truck goes here)</span><select wire:model="f.hand_over_branch_id" @disabled(! $fwSel)><option value="">{{ $fwSel ? 'Choose a branch' : 'Pick the forwarder first' }}</option>@foreach ($fwSel?->branches ?? [] as $b)<option value="{{ $b->id }}">{{ $b->name }}</option>@endforeach</select></label>
                <label><span>Pick up at (the hub goes here)</span><select wire:model="f.pick_up_branch_id" @disabled(! $fwSel)><option value="">{{ $fwSel ? 'Choose a branch' : 'Pick the forwarder first' }}</option>@foreach ($fwSel?->branches ?? [] as $b)<option value="{{ $b->id }}">{{ $b->name }}</option>@endforeach</select></label>
                <label><span>Waybill / booking no.</span><input type="text" wire:model="f.waybill_no"></label>
                <label><span>Charged by</span><select wire:model="f.charge_basis"><option value="">—</option>@foreach ($charges as $k => $l)<option value="{{ $k }}">{{ $l }}</option>@endforeach</select></label>
                <label><span>Rate ₱</span><input type="text" inputmode="decimal" wire:model="f.charge_rate"></label>
            </div>
            <span class="ds-sv__row">
                @if ($fwSel)<button type="button" class="ds-fu__link" wire:click="mountAction('newBranch')">＋ New branch for {{ $fwSel->name }}</button>@endif
                <x-filament::button size="sm" wire:click="save">Save</x-filament::button>
            </span>
            @if ($s->pick_up_at)
                <p class="ds-sv__sees">The partner hub sees: pick up at {{ $s->pick_up_at }}.</p>
            @endif
        </section>
    @else
        @php($facts = match ($s->mode) {
            'lcl' => ['Forwarder' => $s->forwarder, 'Waybill / booking no.' => $s->waybill_no, 'Charged by' => $s->charge_rate ? '₱'.number_format($s->charge_rate, 2).' '.strtolower($charges[$s->charge_basis] ?? '') : null, 'Pick up at' => $s->pick_up_at],
            'roro' => ['Shipping line' => $s->shipping_line, 'Vessel · voyage' => trim($s->vessel.($s->voyage ? ' · '.$s->voyage : '')), 'Booking / ticket no.' => $s->bl_no, 'ETD → ETA' => trim(($s->etd?->format('M j') ?? '').' → '.($s->eta?->format('M j') ?? ''), ' →')],
            default => ['Van no. · size' => trim($s->van_no.($s->van_size ? ' · '.$s->van_size : '')), 'Seal no.' => $s->seal_no, 'Vessel · BL' => trim($s->vessel.($s->bl_no ? ' · '.$s->bl_no : '')), 'ETD → ETA' => trim(($s->etd?->format('M j') ?? '').' → '.($s->eta?->format('M j') ?? ''), ' →')],
        })
        <section class="ds-board__panel ds-sp__box">
            <h3>{{ ['container' => 'Container', 'roro' => 'RoRo · the truck rides the ship', 'lcl' => 'LCL · with a forwarder'][$s->mode] ?? 'Container' }} @if (! $hubSide)<a class="ds-fu__link" href="#details">Edit</a>@endif</h3>
            <div class="ds-sv__facts">@foreach ($facts as $l => $v)<span><small>{{ $l }}</small><b>{{ $v ?: '—' }}</b></span>@endforeach</div>
        </section>
    @endif

    <div class="ds-sv__grid">
        {{-- trips (one per partner hub) --}}
        <section class="ds-board__panel ds-sp__box">
            <h3>Trips in this {{ $unit }} <small>one per partner hub</small></h3>
            @foreach ($stops as $st)
                <div class="ds-sv__trip" wire:key="st-{{ $st->deliverylog_id }}">
                    <b>{{ $st->hub?->hub_name }}</b><b class="num">{{ (int) ($stopBoxes[$st->deliverylog_id] ?? 0) }} boxes</b>
                    <small>Trip {{ $st->trip?->trip_number }} · stop {{ $st->stop }}{{ $st->received_at ? ' · received '.$st->received_at->format('M j g:i A').($st->missing ? ' · '.$st->missing.' missing' : '') : ($st->arrived_at ? ' · truck arrived '.$st->arrived_at->format('M j g:i A') : '') }}</small>
                    <small @class(['ds-sv__goes', 'is-own' => ! $rides($st)])>{{ $carrierPlate($st) ? ($rides($st) ? 'Goes with '.$carrierPlate($st) : 'Truck '.$carrierPlate($st)) : 'No truck yet' }}</small>
                    @if (! $hubSide && ($canTruck || $s->status === 'preparing') && $st->deliverylog_id != $s->deliverylog_id)
                        <span class="ds-sv__tripacts">
                            @if ($canTruck && ! $rides($st))<button type="button" class="ds-fu__link" wire:click="goWithMain({{ $st->deliverylog_id }})">Go with the main truck</button>@endif
                            @if ($s->status === 'preparing')<button type="button" class="ds-fu__link" wire:click="removeStop({{ $st->deliverylog_id }})" wire:confirm="Take trip {{ $st->trip?->trip_number }} out of this {{ $unit }}? The trip and its boxes stay as they are.">Take out</button>@endif
                        </span>
                    @endif
                </div>
            @endforeach
            <small class="ds-board__muted">The hub trips do not pick a truck: they go with the truck of this {{ $unit }}.</small>
            @if ($s->status === 'preparing' && ! $hubSide)
                <x-filament::button color="gray" size="sm" wire:click="openAdd({{ $adding ? 'false' : 'true' }})" icon="heroicon-o-plus">Add another hub's trip</x-filament::button>
                @if ($adding)
                    @forelse ($addTrips as $at)
                        <button type="button" class="ds-sp__pick" wire:click="addStop({{ $at->id }})" wire:key="at-{{ $at->id }}"><i aria-hidden="true"></i><span><b>Trip {{ $at->trip_number }} → {{ $at->destination?->hub_name }}</b><small>{{ $at->truck?->plate_no ?? 'no truck yet' }} · same port</small></span><em>{{ $at->tripinvoices_count }} boxes</em></button>
                    @empty
                        <p class="ds-sp__none">No other open trip to a hub at the same port.</p>
                    @endforelse
                @endif
            @endif
        </section>

        {{-- trucks to the port / ship / forwarder --}}
        <section class="ds-board__panel ds-sp__box">
            <h3>{{ $trucks->count() > 1 ? $trucks->count().' trucks to '.$to : 'Truck to '.$to }}
                @if ($canTruck && $stops->count() > 1 && $trucks->count() < $stops->count())
                    <button type="button" class="ds-sv__add2" wire:click="$toggle('second')">{{ $second ? 'Close' : '+ Add a second truck' }}</button>
                @endif
            </h3>
            @if ($second)
                <div class="ds-sv__second">
                    <small>Which trip goes on the second truck?</small>
                    @foreach ($stops->filter(fn ($st) => $rides($st)) as $st)
                        <span class="ds-sv__secrow" wire:key="sec-{{ $st->deliverylog_id }}">
                            <b>{{ $st->hub?->hub_name }} · {{ (int) ($stopBoxes[$st->deliverylog_id] ?? 0) }} boxes</b>
                            <select wire:model="secondTruck.{{ $st->deliverylog_id }}"><option value="">{{ $st->own_truck_id ? 'Its own truck ('.\App\Models\Truck::whereKey($st->own_truck_id)->value('plate_no').')' : 'Choose a truck' }}</option>@foreach ($hubTrucks as $tid => $plate)<option value="{{ $tid }}">{{ $plate }}</option>@endforeach</select>
                            <x-filament::button size="xs" wire:click="useSecondTruck({{ $st->deliverylog_id }})">Use</x-filament::button>
                        </span>
                    @endforeach
                </div>
            @endif
            @foreach ($trucks as $tk)
                <div class="ds-sp__truck" wire:key="tk-{{ $tk['tripId'] }}">
                    <span class="ds-sp__truckhead"><b>{{ $tk['plate'] ?? 'No truck yet' }}</b><small>{{ $tk['crew'] ? implode(' · ', $tk['crew']) : 'No crew yet' }}</small>
                        <i @class(['ds-sv__tstate', 'is-ok' => $tk['total'] && $tk['loaded'] >= $tk['total']])>{{ $tk['total'] && $tk['loaded'] >= $tk['total'] ? 'Loaded' : 'Loading' }}</i></span>
                    <span class="ds-sp__truckline"><span>Loaded {{ $tk['loaded'] }} / {{ $tk['total'] }}</span><span>{{ $tk['stops']->count() > 1 ? 'All '.$tk['stops']->count().' trips' : $tk['stops']->first()?->hub?->hub_name }} · {{ $tk['total'] }} boxes</span></span>
                    <span class="ds-sv__tbar"><i style="width: {{ $tk['total'] ? round($tk['loaded'] * 100 / $tk['total']) : 0 }}%"></i></span>
                    @if (! $hubSide)
                        <label class="ds-sp__truckcost"><span>Trucking ₱</span><input type="text" inputmode="decimal" wire:model="truckCost.{{ $tk['tripId'] }}" placeholder="0"><button type="button" class="ds-fu__link" wire:click="saveTruckCost({{ $tk['tripId'] }})">Save</button></label>
                    @else
                        <span class="ds-sp__truckline"><span>Trucking</span><b>{{ $tk['cost'] ? '₱'.number_format($tk['cost'], 2) : '—' }}</b></span>
                    @endif
                </div>
            @endforeach
        </section>
    </div>

    @if ($trucks->sum(fn ($t) => (float) $t['cost']) > 0)
        <section class="ds-board__panel ds-sp__box">
            <h3>Trucking split by boxes <small>goes into each hub's Cost per box</small></h3>
            <div class="ds-sv__split">
                @foreach ($trucks as $tk)
                    @foreach ($tk['stops'] as $st)
                        @php($n = (int) ($stopBoxes[$st->deliverylog_id] ?? 0))
                        <span><span>{{ $st->hub?->hub_name }} · {{ $tk['stops']->count() > 1 ? $n.'/'.$tk['total'].' boxes' : 'its own truck' }}</span><b>₱{{ number_format($tk['total'] ? (float) $tk['cost'] * $n / $tk['total'] : (float) $tk['cost'], 0) }}</b></span>
                    @endforeach
                @endforeach
            </div>
        </section>
    @endif

    @if ($s->status === 'preparing' && ! $hubSide)
        <section class="ds-board__panel ds-sp__box">
            <h3>Picked the wrong trip, or made it by mistake?</h3>
            <p class="ds-board__muted">Nothing is sealed yet, so you can still change it.</p>
            <div class="ds-sp__acts">
                <x-filament::button color="gray" wire:click="openChange({{ $changing ? 'false' : 'true' }})" icon="heroicon-o-arrows-right-left">Change trip</x-filament::button>
                <x-filament::button color="danger" outlined wire:click="removeShipment" wire:confirm="Remove {{ $s->code }}? Only the shipment is removed. Trip {{ $s->trip?->trip_number }} and its boxes stay as they are.">Remove shipment</x-filament::button>
            </div>
            @if ($changing)
                <label class="ds-sp__search"><span aria-hidden="true">🔍</span><input type="text" wire:model.live.debounce.300ms="changeSearch" placeholder="Search trip no., hub or truck" aria-label="Search trips"></label>
                @forelse ($changeTrips as $ct)
                    <button type="button" class="ds-sp__pick" wire:click="changeTrip({{ $ct->id }})" wire:key="ct-{{ $ct->id }}"><i aria-hidden="true"></i><span><b>Trip {{ $ct->trip_number }} → {{ $ct->destination?->hub_name }}</b><small>{{ $ct->truck?->plate_no ?? 'no truck yet' }}</small></span><em>{{ $ct->tripinvoices_count }} boxes</em></button>
                @empty
                    <p class="ds-sp__none">No other open trip to a hub reached by sea.</p>
                @endforelse
            @endif
        </section>
    @endif
    @if ($blockers && $canPress)
        <div class="ds-sp__block">@foreach ($blockers as $b)<span>⚠ {{ $b }}</span>@endforeach</div>
    @endif

    <div class="ds-sp__grid">
        <section class="ds-board__panel ds-sp__box">
            <h3>Boxes</h3>
            <div class="ds-sp__nums4">
                <span><small>On trip {{ $s->trip?->trip_number }}</small><b class="num">{{ $counts['onTrip'] }}</b></span>
                <span><small>Left the warehouse</small><b class="num">{{ $counts['loaded'] }}</b></span>
                <span @class(['is-bad' => $counts['port'] !== null && $counts['port'] < $counts['loaded']])><small>At the port</small><b class="num">{{ $counts['port'] ?? '—' }}</b></span>
                <span @class(['is-bad' => $counts['missingHub']->isNotEmpty()])><small>Received at the hub</small><b class="num">{{ $counts['received'] }}</b></span>
            </div>
            @if ($counts['port'] !== null && $counts['port'] < $counts['loaded'])
                <p class="ds-sp__warn">⚠ {{ $counts['loaded'] - $counts['port'] }} {{ $counts['loaded'] - $counts['port'] === 1 ? 'box' : 'boxes' }} left the warehouse but {{ $counts['loaded'] - $counts['port'] === 1 ? 'was' : 'were' }} not handed over at the port{{ $counts['missingPort']->isNotEmpty() ? ': '.$counts['missingPort']->take(8)->join(', ') : '. Which ones is not known: only a full scan tells.' }}</p>
            @endif
            @if ($counts['missingHub']->isNotEmpty())
                <p class="ds-sp__warn">Not scanned in at the hub yet: {{ $counts['missingHub']->take(10)->join(', ') }}{{ $counts['missingHub']->count() > 10 ? '…' : '' }}</p>
            @endif
            @if ($openSets)
                <div class="ds-sp__sets">
                    <b>Customers with boxes left behind</b>
                    @foreach ($openSets as $o)
                        <span>{{ $o['name'] }} · {{ $o['have'] }} of {{ $o['of'] }} · @foreach ($o['missing'] as $m){{ $m['invoice'] }} ({{ $m['reason'] ? \App\Models\Boxes\SetSplit::REASONS[$m['reason']] ?? $m['reason'] : 'no reason yet' }}) @endforeach</span>
                    @endforeach
                </div>
            @endif
            @if ($wrong->isNotEmpty())
                <div class="ds-sp__sets">
                    <b>Not for {{ $s->hub?->hub_name }}</b>
                    @foreach ($wrong as $w)<span>{{ $w->invoice?->invoice }} → {{ $w->correctHub?->hub_name ?? '?' }} · {{ \App\Models\Shipping\WrongHubBox::STATUS[$w->status] ?? $w->status }}</span>@endforeach
                </div>
            @endif
            @if (! $hubSide)
                <p class="ds-board__muted">Load the boxes with Scan app → Load truck (trip {{ $s->trip?->trip_number }}). Sets and wrong hub are checked there.</p>
            @else
                <p class="ds-board__muted">Scan the boxes in with Scan app → Receive container, then press Finish receiving.</p>
            @endif
        </section>

        <section class="ds-board__panel ds-sp__box">
            <h3>Cost</h3>
            <dl class="ds-sp__dl">
                <dt>Freight</dt><dd>{{ $s->cost_freight !== null ? $peso($s->cost_freight) : '—' }}</dd>
                <dt>Trucking to {{ $s->mode === 'lcl' ? 'the forwarder' : 'port' }}{{ $trucks->count() > 1 ? ' ('.$trucks->count().' trucks)' : '' }}</dt><dd>{{ ($tc = $trucks->sum(fn ($t) => (float) $t['cost'])) > 0 ? $peso($tc) : ($s->cost_trucking !== null ? $peso($s->cost_trucking) : '—') }}</dd>
                @if ($s->mode === 'lcl' && $s->charge_rate)<dt>Forwarder rate</dt><dd>{{ $peso($s->charge_rate) }} {{ strtolower($charges[$s->charge_basis] ?? '') }}</dd>@endif
                <dt>Port fees (wharfage, arrastre)</dt><dd>{{ $s->cost_port !== null ? $peso($s->cost_port) : '—' }}</dd>
                <dt>Other</dt><dd>{{ $s->cost_other !== null ? $peso($s->cost_other) : '—' }}</dd>
            </dl>
            <p class="ds-sp__perbox"><span>Per box</span><b class="num">{{ $counts['perBox'] ? $peso($counts['perBox']) : '—' }}</b></p>
            @if (($s->pickup_count ?? null) !== null)
                <p class="ds-board__muted">Picked up at the forwarder: {{ $s->pickup_count }} boxes{{ $s->pickup_at ? ' · '.$s->pickup_at->format('M j g:i A') : '' }}</p>
            @endif
            @if ($s->seal_photo || $s->port_receipt || ($s->pickup_photo ?? null))
                <span class="ds-sp__pics">
                    @if ($s->seal_photo)<a data-ds-photo href="{{ $s->fileUrl($s->seal_photo) }}" target="_blank" rel="noopener"><img src="{{ $s->fileUrl($s->seal_photo) }}" alt="Seal"><small>Seal</small></a>@endif
                    @if ($s->port_receipt)<a data-ds-photo href="{{ $s->fileUrl($s->port_receipt) }}" target="_blank" rel="noopener"><img src="{{ $s->fileUrl($s->port_receipt) }}" alt="Port receipt"><small>{{ $s->mode === 'lcl' ? 'Forwarder receipt' : 'Port receipt' }}</small></a>@endif
                    @if ($s->pickup_photo ?? null)<a data-ds-photo href="{{ $s->fileUrl($s->pickup_photo) }}" target="_blank" rel="noopener"><img src="{{ $s->fileUrl($s->pickup_photo) }}" alt="Release at pick-up"><small>Release at pick-up</small></a>@endif
                </span>
            @endif
        </section>
    </div>

    @if (! $hubSide)
        <form wire:submit="save" class="ds-board__panel ds-sp__form" id="details">
            <h3>Details</h3>
            <div class="ds-sp__fields">
                @if ($f['mode'] !== 'lcl')
                <label><span>{{ $f['mode'] === 'roro' ? 'Truck door seal no.' : 'Seal no.' }}</span><input type="text" wire:model="f.seal_no"></label>
                @endif
                @if ($f['mode'] === 'container')
                    <label><span>Container van no.</span><input type="text" wire:model="f.van_no" placeholder="MSKU 220871"></label>
                    <label><span>Size</span><input type="text" wire:model="f.van_size" placeholder="20 ft"></label>
                @endif
                @if ($f['mode'] !== 'lcl')
                <label><span>{{ $f['mode'] === 'roro' ? 'Ferry company' : 'Shipping line' }}</span><input type="text" wire:model="f.shipping_line" placeholder="2GO"></label>
                <label><span>Vessel</span><input type="text" wire:model="f.vessel"></label>
                <label><span>Voyage</span><input type="text" wire:model="f.voyage"></label>
                <label><span>{{ $f['mode'] === 'roro' ? 'Ticket no.' : 'BL no.' }}</span><input type="text" wire:model="f.bl_no"></label>
                @endif
                @if ($f['mode'] !== 'lcl')
                <label><span>From port</span><input type="text" list="ds-ports" wire:model="f.port_from" placeholder="Manila North Harbor"></label>
                <label><span>To port</span><input type="text" list="ds-ports" wire:model="f.port_to" placeholder="Cebu Port"></label>
                <datalist id="ds-ports">@foreach ($ports as $pn)<option value="{{ $pn }}"></option>@endforeach</datalist>
                @endif
                <label><span>Leaves (ETD)</span><input type="date" wire:model="f.etd"></label>
                <label><span>Arrives (ETA)</span><input type="date" wire:model="f.eta"></label>
                @if ($f['mode'] !== 'lcl')
                <label class="is-file"><span>Seal photo</span><input type="file" wire:model="sealPhoto" accept="image/*"></label>
                @endif
            </div>
            <h3>Port check</h3>
            <div class="ds-sp__fields">
                <label><span>Port check</span><select wire:model.live="f.port_check">@foreach ($checks as $k => $l)<option value="{{ $k }}">{{ $l }}</option>@endforeach</select></label>
                @if ($f['port_check'] === 'count')
                    <label><span>Boxes handed over (count)</span><input type="number" min="0" wire:model="f.port_count"></label>
                    <label class="is-file"><span>Photo of the forwarder receipt</span><input type="file" wire:model="receipt" accept="image/*"></label>
                @elseif ($f['port_check'] === 'off')
                    <label class="is-wide"><span>Why is it off? (required)</span><input type="text" wire:model="f.port_reason" placeholder="Container sealed at our warehouse"></label>
                @else
                    <p class="ds-board__muted is-wide">The crew scans every box at the port: Scan app → Port check.</p>
                @endif
            </div>
            <h3>Cost</h3>
            <div class="ds-sp__fields">
                <label><span>Freight ₱</span><input type="text" inputmode="decimal" wire:model="f.cost_freight"></label>
                <label><span>Trucking to port ₱</span><input type="text" inputmode="decimal" wire:model="f.cost_trucking"></label>
                <label><span>Port fees ₱</span><input type="text" inputmode="decimal" wire:model="f.cost_port"></label>
                <label><span>Other ₱</span><input type="text" inputmode="decimal" wire:model="f.cost_other"></label>
                <label class="is-wide"><span>Note</span><input type="text" wire:model="f.note" maxlength="500"></label>
            </div>
            @if ($errors->any())<p class="ds-sp__err">{{ $errors->first() }}</p>@endif
            <div><x-filament::button type="submit" wire:loading.attr="disabled" wire:target="save,sealPhoto,receipt">Save details</x-filament::button></div>
        </form>
    @endif
</div>
</x-filament-panels::page>
DISPATCH_FILE_END_9

# ---------------------------------------------------------------- tests/Feature/SeaShipmentsTest.php
mkdir -p 'tests/Feature'
cat > 'tests/Feature/SeaShipmentsTest.php' <<'DISPATCH_FILE_END_10'
<?php

use App\Filament\Company\Pages\IncomingShipments;
use App\Filament\Company\Pages\SeaShipment as HubShipmentPage;
use App\Filament\Company\Pages\WrongHub as HubWrongHub;
use App\Filament\Pages\SeaShipment as AdminShipmentPage;
use App\Filament\Pages\SeaShipments as AdminShipments;
use App\Filament\Scan\Pages\ScanApp;
use App\Models\Boxes\SetSplit;
use App\Models\Boxes\WhSection;
use App\Models\Container;
use App\Models\Deliverylog;
use App\Models\Invoice;
use App\Models\Invoiceissue;
use App\Models\Logistichub;
use App\Models\Shipping\SeaShipment;
use App\Models\Shipping\WrongHubBox;
use App\Models\Truck;
use App\Models\Tripinvoice;
use App\Models\User;
use App\Services\TripAssignment;
use App\Support\HubDesk;
use App\Support\Shipping\Shipments;
use Database\Seeders\DemoSeeder;
use Filament\Facades\Filament;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Livewire\Livewire;

uses(RefreshDatabase::class);

beforeEach(function () {
    $this->seed(DemoSeeder::class);
    \App\Support\Boxes\Sections::forget();
    $this->admin = User::where('email', 'admin@example.com')->firstOrFail();
    $base = User::where('email', 'company@example.com')->firstOrFail();
    $this->hubUser = $base->replicate()->fill(['email' => 'cebu-crew@example.com', 'first_name' => 'Carla']);
    $this->hubUser->save();
    $this->main = Logistichub::where('hub_code', 'MNL')->firstOrFail();
    $this->cebu = Logistichub::where('hub_code', 'CEB')->firstOrFail();
    $this->davao = Logistichub::create(['hub_code' => 'DVO', 'hub_name' => 'Davao Hub', 'is_active' => true, 'is_company' => true, 'trip_counter' => 0, 'user_id' => $this->admin->id]);
    $wh = $this->admin->warehouse_id ?? Container::value('warehouse_id');
    WhSection::create(['warehouse_id' => $wh, 'code' => 'C', 'name' => 'Cebu hub', 'kind' => 'area', 'provinces' => ['Cebu'], 'logistichub_id' => $this->cebu->id]);
    WhSection::create(['warehouse_id' => $wh, 'code' => 'D', 'name' => 'Davao hub', 'kind' => 'area', 'provinces' => ['Davao del Sur'], 'logistichub_id' => $this->davao->id]);

    $tpl = Invoice::firstOrFail();
    $mk = function (string $no, string $name, string $prov) use ($tpl, $wh) {
        $b = $tpl->replicate()->fill(['invoice' => $no, 'receiver_name' => $name, 'receiver_mobile_no' => '0917'.crc32($name), 'receiver_province' => $prov, 'receiver_city' => 'Somewhere',
            'is_verified' => true, 'is_assigned' => false, 'wh_is_assigned' => false, 'is_delivered' => false, 'warehouse_id' => $wh, 'set_key' => null]);
        $b->save();
        $b->update(['wh_section_id' => \App\Support\Boxes\Sections::forInvoice($b, $wh)?->id]);

        return $b->fresh();
    };
    $this->b1 = $mk('SEA-1', 'Maria Santos', 'Cebu');
    $this->b2 = $mk('SEA-2', 'Maria Santos', 'Cebu');       // stays behind
    $this->b3 = $mk('SEA-3', 'Ana Reyes', 'Cebu');          // lost at the port
    $this->b4 = $mk('SEA-4', 'Joy Lim', 'Davao del Sur');   // wrong hub
    $this->b5 = $mk('SEA-5', 'Ken Sy', 'Cebu');

    $this->actingAs($this->admin);
    Filament::setCurrentPanel(Filament::getPanel('admin'));
    $this->trip = Deliverylog::create(['truck_id' => Truck::value('id'), 'logistichub_id' => $this->admin->logistichub_id, 'assigned_to' => $this->cebu->id, 'user_id' => $this->admin->id, 'trip_day' => 1, 'eta' => today(), 'departure_date' => today(), 'is_active' => true]);
    app(TripAssignment::class)->addToDeliveryTrip($this->trip, collect([$this->b1, $this->b3, $this->b4, $this->b5]));
});

function loadAll($test): void
{
    foreach (Tripinvoice::where('deliverylog_id', $test->trip->id)->get() as $r) {
        app(TripAssignment::class)->markLoaded($r);
    }
}

it('makes a sea shipment from a trip, and only seals it when everything is loaded', function () {
    Livewire::test(AdminShipments::class)->assertSee('Trip '.$this->trip->trip_number)
        ->set('tripId', $this->trip->id)->set('portCheck', 'count')->call('create')->assertRedirect();
    $s = SeaShipment::sole();
    expect($s->code)->toBe('CEB-0001')->and($s->status)->toBe('preparing')->and($s->logistichub_id)->toBe($this->cebu->id);

    $page = Livewire::test(AdminShipmentPage::class, ['shipmentId' => $s->id])->assertSee('4 boxes on the trip are not loaded')->assertSee('Type the seal number');
    loadAll($this);
    SetSplit::create(['invoice_id' => $this->b2->id, 'deliverylog_id' => $this->trip->id, 'reason' => 'not_found', 'set_key' => $this->b2->set_key]);

    $page->set('f.seal_no', '0048213')->set('f.van_no', 'MSKU220871')->set('f.cost_freight', '32,500')->set('f.cost_trucking', '3800')->call('save')
        ->call('advance')->call('advance')
        ->assertSee('The driver has not taken trip '.$this->trip->fresh()->trip_number); // Part 100: take the trip first
    expect($s->fresh()->status)->toBe('sealed');
    \App\Support\TripFlow::take($this->trip->fresh(), $this->admin);
    $page->call('advance');
    expect($s->fresh()->status)->toBe('to_port');

    // count only: 3 of 4 handed over
    $page->call('advance')->assertSee('Type how many boxes were handed over');
    $page->set('f.port_count', '3')->call('save')->call('advance')->assertSee('left the warehouse but was not handed over at the port');
    expect($s->fresh()->status)->toBe('at_port');

    $page->call('advance')->assertSee('Type the vessel');
    $page->set('f.vessel', 'MV 2GO Masagana')->set('f.eta', today()->addDays(2)->toDateString())->call('save')->call('advance');
    $s->refresh();
    expect($s->status)->toBe('sailed')->and(Shipments::trackText($s))->toContain('by sea · arriving about')
        ->and(Shipments::counts($s)['perBox'])->toBe(9075.0);
});

it('lets the partner hub receive the container, flags wrong-hub and missing boxes', function () {
    loadAll($this);
    $s = Shipments::create($this->trip);
    $s->update(['status' => 'sailed', 'seal_no' => '1', 'vessel' => 'MV X', 'eta' => today()]);

    // the hub cannot put a box on its own truck while it is at sea
    $row = Tripinvoice::where('invoice_id', $this->b1->id)->firstOrFail();
    expect(Shipments::stillAtSea($row)?->id)->toBe($s->id);
    expect((new HubDesk($this->cebu->id))->track('SEA-1')['status'])->toContain('by sea');

    $this->actingAs($this->hubUser);
    Filament::setCurrentPanel(Filament::getPanel('scan'));
    Livewire::test(ScanApp::class)->call('open', 'ship_receive')->assertSee($s->code)->call('pick', $s->id)
        ->call('scan', 'SEA-1')->assertSet('status', 'success')->assertSee('box 1 of 2')->assertSee('still in Manila')
        ->call('dismiss')->call('scan', 'SEA-4')->assertSet('status', 'warning')->assertSee('is for Davao Hub')
        ->call('dismiss')->call('scan', 'SEA-5')
        ->call('dismiss')->call('scan', 'SEA-5')->assertSee('already scanned');
    expect(Shipments::stillAtSea($row))->toBeNull();

    Filament::setCurrentPanel(Filament::getPanel('company'));
    $this->get(IncomingShipments::getUrl())->assertOk()->assertSee($s->code);
    Livewire::test(HubShipmentPage::class, ['shipmentId' => $s->id])->assertSee('Not scanned in at the hub yet: SEA-3')
        ->call('finishReceiving');
    expect($s->fresh()->status)->toBe('received')
        ->and(Invoiceissue::where('invoice', 'SEA-3')->count())->toBe(1);

    // wrong hub: send it straight to Davao
    $w = WrongHubBox::sole();
    expect($w->correct_hub_id)->toBe($this->davao->id);
    Livewire::test(HubWrongHub::class)->assertSee('Send to Davao Hub direct')->call('sendToHub', $w->id);
    expect(Tripinvoice::where('invoice_id', $this->b4->id)->value('logistichub_id'))->toBe($this->davao->id)
        ->and($w->fresh()->status)->toBe('sent_hub');

    // a refused box goes back to the warehouse on a return shipment
    Livewire::test(HubWrongHub::class)->set('code', 'SEA-5')->set('reason', 'refused')->call('addBox')->assertHasNoErrors()
        ->call('sendBack', WrongHubBox::where('reason', 'refused')->value('id'))
        ->set('tab', 'return')->assertSee('RET-0001')->assertSee('SEA-5')
        ->set('rf.vessel', 'MV Back')->call('saveReturn')->call('sendReturn')
        ->set('tab', 'report')->assertSee('Refused by receiver');
    $rs = \App\Models\Shipping\ReturnShipment::sole();
    expect($rs->status)->toBe('sent')->and($rs->vessel)->toBe('MV Back')
        ->and(Tripinvoice::where('invoice_id', $this->b5->id)->exists())->toBeTrue(); // still on its trip until it is back

    // the warehouse scans it in: back in the pool, in section C
    $wh = User::where('email', 'warehouse@example.com')->firstOrFail()->replicate()->fill(['email' => 'ret-wh@example.com', 'warehouse_id' => $this->admin->warehouse_id ?? Container::value('warehouse_id')]);
    $wh->save();
    $this->flushSession();
    $this->actingAs($wh);
    Filament::setCurrentPanel(Filament::getPanel('scan'));
    Livewire::test(ScanApp::class)->call('open', 'ret_receive')->assertSee('RET-0001')->call('pick', $rs->id)
        ->call('scan', 'SEA-5')->assertSet('status', 'success')->assertSet('route.code', 'C')
        ->call('dismiss')->call('scan', 'SEA-1')->assertSet('status', 'danger');
    expect(Tripinvoice::where('invoice_id', $this->b5->id)->exists())->toBeFalse()
        ->and($this->b5->fresh())->is_returned->toBeTruthy()->is_assigned->toBeFalsy()
        ->and(WrongHubBox::where('invoice_id', $this->b5->id)->value('status'))->toBe('back');

    Filament::setCurrentPanel(Filament::getPanel('warehouse'));
    Livewire::test(\App\Filament\Warehouse\Pages\ComingBack::class)->set('tab', 'return')->assertSee('RET-0001')->assertSee('1 / 1 back')
        ->call('finishReturn', $rs->id);
    expect($rs->fresh()->status)->toBe('received');
});

it('serves the app files at addresses Plesk does not serve from disk', function () {
    $this->get('/pwa/sw')->assertOk()->assertHeader('Service-Worker-Allowed', '/');
    $this->get('/pwa/delivery/manifest')->assertOk()->assertJsonPath('icons.0.src', fn ($src) => str_contains($src, '/pwa/delivery/icon/192'));
    $this->get('/pwa/delivery/icon/192')->assertOk();
});

it('scans boxes at the port for a full-scan shipment', function () {
    loadAll($this);
    $s = Shipments::create($this->trip, 'container', 'full');
    $s->update(['status' => 'to_port', 'seal_no' => '1']);
    Filament::setCurrentPanel(Filament::getPanel('scan'));
    Livewire::test(ScanApp::class)->call('open', 'port')->call('pick', $s->id)
        ->call('scan', 'SEA-1')->assertSet('status', 'success')->assertSee('Handed over at the port')
        ->call('dismiss')->call('scan', 'SEA-2')->assertSet('status', 'danger');
    $c = Shipments::counts($s);
    expect($c['port'])->toBe(1)->and($c['missingPort']->all())->toBe(['SEA-3', 'SEA-4', 'SEA-5']);
    expect(Shipments::blockers($s, 'at_port'))->toBe([]);
});

it('runs RoRo without the port and pick-up steps', function () {
    $s = Shipments::create($this->trip, 'roro');
    expect(array_keys(Shipments::steps($s)))->toBe(['preparing', 'sealed', 'to_port', 'sailed', 'arrived', 'received'])
        ->and(Shipments::label($s, 'sailed'))->toBe('On the ferry')
        ->and($s->port_check)->toBe('off');
});

it('lists only trips to hubs reached by sea, searchable, and lets you change the trip or remove the shipment', function () {
    $luzon = Logistichub::create(['hub_code' => 'PAM', 'hub_name' => 'Pampanga Hub', 'is_active' => true, 'is_company' => true, 'trip_counter' => 0, 'user_id' => $this->admin->id]);
    $mk = fn ($hub) => Deliverylog::create(['truck_id' => Truck::value('id'), 'logistichub_id' => $this->admin->logistichub_id, 'assigned_to' => $hub->id, 'user_id' => $this->admin->id, 'trip_day' => 1, 'eta' => today(), 'departure_date' => today(), 'is_active' => true]);
    $toLuzon = $mk($luzon);
    $toDavao = $mk($this->davao);

    expect(\App\Support\Shipping\Islands::islandOf($this->cebu))->toBe('visayas')
        ->and(\App\Support\Shipping\Islands::islandOf($this->davao))->toBe('mindanao')
        ->and(\App\Support\Shipping\Islands::bySea($luzon))->toBeFalse();

    Livewire::test(AdminShipments::class)
        ->assertSee('Trip '.$this->trip->trip_number)->assertSee('Trip '.$toDavao->trip_number)->assertDontSee('Pampanga Hub')
        ->assertSee('1 trip to hubs reached by truck is not listed')
        ->set('tripSearch', 'davao')->assertDontSee('Trip '.$this->trip->trip_number.' →')->assertSee('Trip '.$toDavao->trip_number)
        ->set('tripSearch', '')->set('island', 'visayas')->assertDontSee('Trip '.$toDavao->trip_number.' →')
        ->set('island', '')->set('allTrips', true)->assertSee('Pampanga Hub')
        ->set('allTrips', false)->call('pickTrip', $this->trip->id)->assertSee('Visayas')->call('create');

    // the admin marks Pampanga as reached by sea (RoRo): now it is listed
    Livewire::test(\App\Filament\Pages\HubIslands::class)->assertSee('Pampanga Hub')->call('toggleSea', $luzon->id)->call('setPort', $this->davao->id, 'Davao Sasa Port');
    expect(\App\Support\Shipping\Islands::bySea($luzon->fresh()))->toBeTrue()
        ->and(\App\Support\Shipping\Islands::port($this->davao->fresh()))->toBe('Davao Sasa Port');

    // wrong trip: change it to the Davao trip, then remove the shipment
    $s = SeaShipment::sole();
    Livewire::test(AdminShipmentPage::class, ['shipmentId' => $s->id])->assertSee('Change trip')
        ->call('openChange')->assertSee('Trip '.$toDavao->trip_number)->call('changeTrip', $toDavao->id);
    $s->refresh();
    expect($s->deliverylog_id)->toBe($toDavao->id)->and($s->logistichub_id)->toBe($this->davao->id)->and($s->code)->toStartWith('DVO-')
        ->and($s->port_to)->toBe('Davao Sasa Port');

    Livewire::test(AdminShipmentPage::class, ['shipmentId' => $s->id])->call('removeShipment')->assertRedirect();
    expect(SeaShipment::count())->toBe(0)->and(Deliverylog::find($toDavao->id))->not->toBeNull()
        ->and(Tripinvoice::where('deliverylog_id', $this->trip->id)->count())->toBe(4);

    // after sealing there is no change or remove
    $s2 = Shipments::create($this->trip);
    $s2->update(['status' => 'sealed']);
    expect(Shipments::remove($s2))->toBeFalse();
    Livewire::test(AdminShipmentPage::class, ['shipmentId' => $s2->id])->assertDontSee('Remove shipment');
});

it('lets the driver type the count at the port and take the receipt photo', function () {
    \Illuminate\Support\Facades\Storage::fake('public');
    loadAll($this);
    $s = Shipments::create($this->trip, 'container', 'count');
    $s->update(['status' => 'to_port', 'seal_no' => '1', 'shipping_line' => '2GO', 'port_from' => 'Manila North Harbor']);
    Deliverylog::where('id', '!=', $this->trip->id)->update(['is_active' => false]);
    $driver = User::where('email', 'driver@example.com')->firstOrFail();
    \App\Models\Truckcrew::create(['truck_id' => $this->trip->truck_id, 'crew' => $driver->id, 'user_id' => $this->admin->id]);
    $this->flushSession();
    $this->actingAs($driver);
    Filament::setCurrentPanel(Filament::getPanel('delivery'));

    Livewire::test(\App\Filament\Delivery\Pages\Dashboard::class)->assertSee($s->code)->assertSee('Arrived at port');
    Livewire::test(\App\Filament\Delivery\Pages\AtPort::class)
        ->assertSee('Left the warehouse: 4 boxes')->call('start')->assertSet('count', '4')
        ->call('bump', -1)->assertSee('1 box short')
        ->call('toPhoto')->assertSet('step', 'photo')
        ->set('upload', \Illuminate\Http\UploadedFile::fake()->image('slip.jpg', 800, 1200))->call('savePhoto')
        ->assertSet('step', 'done')->assertSee('3 of 4 boxes');
    $s->refresh();
    expect($s->port_count)->toBe(3)->and($s->port_by)->toBe($driver->id)->and($s->port_receipt)->toStartWith('shipments/')
        ->and($s->status)->toBe('at_port');
    expect(Shipments::counts($s)['port'])->toBe(3);
});

it('puts more hubs in one container: each hub receives only its own boxes, then passes it on', function () {
    $this->cebu->forceFill(['by_sea' => true, 'port' => 'Port of Cebu'])->save();
    $this->davao->forceFill(['by_sea' => true, 'port' => 'Port of Davao'])->save();
    $bohol = Logistichub::create(['hub_code' => 'BOH', 'hub_name' => 'Bohol Hub', 'is_active' => true, 'is_company' => true, 'trip_counter' => 0, 'user_id' => $this->admin->id]);
    $bohol->forceFill(['by_sea' => true, 'port' => 'Port of Cebu'])->save();
    $mkTrip = fn ($hub) => Deliverylog::create(['truck_id' => Truck::value('id'), 'logistichub_id' => $this->admin->logistichub_id, 'assigned_to' => $hub->id, 'user_id' => $this->admin->id, 'trip_day' => 1, 'eta' => today(), 'departure_date' => today(), 'is_active' => true]);
    $tripB = $mkTrip($bohol);
    $tripD = $mkTrip($this->davao);
    $b6 = Invoice::where('invoice', 'SEA-5')->first()->replicate()->fill(['invoice' => 'SEA-6', 'receiver_name' => 'Jun Cruz', 'receiver_mobile_no' => '0917000', 'receiver_province' => 'Bohol', 'wh_is_assigned' => false, 'is_assigned' => false, 'set_key' => null, 'wh_section_id' => null]);
    $b6->save();
    app(TripAssignment::class)->addToDeliveryTrip($tripB, collect([$b6]));
    Tripinvoice::where('deliverylog_id', $tripB->id)->update(['logistichub_id' => $bohol->id]);

    // Different ports cannot share a container.
    Livewire::test(AdminShipments::class)->call('pickTrip', $this->trip->id)->call('pickTrip', $tripD->id)
        ->assertSee('Different ports')->call('create')->assertHasErrors('tripId');
    expect(SeaShipment::count())->toBe(0);

    Livewire::test(AdminShipments::class)->call('pickTrip', $this->trip->id)->call('pickTrip', $tripB->id)
        ->assertSee('One container for 2 hubs')->assertSee('Make 1 shipment · 2 hubs')->call('create')->assertRedirect();
    $s = SeaShipment::sole();
    expect(Shipments::tripIds($s))->toBe([$this->trip->id, $tripB->id])
        ->and(Shipments::loadZone($tripB->id))->toMatchArray(['zone' => 'front', 'stop' => 2])
        ->and(Shipments::loadZone($this->trip->id))->toMatchArray(['zone' => 'back', 'stop' => 1])
        ->and(Shipments::counts($s)['onTrip'])->toBe(5);

    loadAll($this);
    Tripinvoice::where('deliverylog_id', $tripB->id)->update(['is_loaded' => true]);
    $s->update(['status' => 'sailed']);

    // Cebu: only its own boxes; the Bohol box stays in the container.
    Filament::setCurrentPanel(Filament::getPanel('scan'));
    $this->actingAs($this->hubUser);
    Livewire::test(ScanApp::class)->call('open', 'ship_receive')->call('pick', $s->id)
        ->call('scan', 'SEA-6')->assertSet('status', 'warning')->assertSet('route.name', 'For Bohol Hub: leave it in the container')
        ->call('dismiss')->call('scan', 'SEA-1')->assertSet('status', 'success')
        ->call('finish')->assertSee('pass on to Bohol Hub')->call('finishReceiving');
    $s->refresh();
    expect($s->status)->toBe('sailed')
        ->and(Shipments::currentStop($s)->logistichub_id)->toBe($bohol->id)
        ->and(collect($s->status_log)->last()['status'])->toBe('passed')
        ->and(Invoiceissue::where('invoice', 'SEA-6')->exists())->toBeFalse()
        ->and(Invoiceissue::where('invoice', 'SEA-3')->exists())->toBeTrue();

    // Bohol: its turn now.
    $boholUser = $this->hubUser->replicate()->fill(['email' => 'bohol@example.com', 'logistichub_id' => $bohol->id]);
    $boholUser->save();
    $this->actingAs($boholUser);
    Livewire::test(ScanApp::class)->call('open', 'ship_receive')->call('pick', $s->id)
        ->call('scan', 'SEA-1')->assertSet('status', 'warning')->assertSet('message', fn ($m) => str_contains($m, 'already received at Cebu'))
        ->call('dismiss')->call('scan', 'SEA-6')->assertSet('status', 'success')
        ->call('finish')->call('finishReceiving');
    expect($s->fresh()->status)->toBe('received');
});
DISPATCH_FILE_END_10

# ---------------------------------------------------------------- tests/Feature/SeaTripPart100Test.php
mkdir -p 'tests/Feature'
cat > 'tests/Feature/SeaTripPart100Test.php' <<'DISPATCH_FILE_END_11'
<?php

use App\Filament\Shared\Trips\TripActions;
use App\Models\Deliverylog;
use App\Models\Logistichub;
use App\Models\Shipping\SeaShipment;
use App\Models\Tripinvoice;
use App\Models\Truck;
use App\Models\User;
use App\Services\TripAssignment;
use App\Support\Shipping\Shipments;
use App\Support\TripFlow;
use Database\Seeders\DemoSeeder;
use Filament\Facades\Filament;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Livewire\Livewire;

uses(RefreshDatabase::class);

/** Part 100 (board 136): Truck to port only after the trip is taken; Mark as left; Back from the port closes the trip. */
beforeEach(function () {
    $this->seed(DemoSeeder::class);
    $this->admin = User::where('email', 'admin@example.com')->firstOrFail();
    $this->actingAs($this->admin);
    Filament::setCurrentPanel(Filament::getPanel('admin'));
    $this->cebu = Logistichub::where('is_company', true)->firstOrFail();
    $this->cebu->forceFill(['by_sea' => true, 'port' => 'Port of Cebu', 'is_active' => true])->save();
    $this->trip = Deliverylog::create(['truck_id' => Truck::value('id'), 'logistichub_id' => $this->admin->logistichub_id, 'assigned_to' => $this->cebu->id,
        'user_id' => $this->admin->id, 'trip_day' => 1, 'eta' => today(), 'departure_date' => today(), 'is_active' => true]);
    $this->s = Shipments::create($this->trip);
    $this->s->update(['status' => 'sealed', 'seal_no' => '52969']);
});

it('keeps Truck to port until the trip is taken', function () {
    expect(Shipments::notTaken($this->s->fresh())->pluck('id')->all())->toBe([$this->trip->id])
        ->and(Shipments::blockers($this->s->fresh(), 'to_port'))->toContain('The driver has not taken trip '.$this->trip->trip_number.'. Ask the leadman to press I take the trip, or Mark as left.')
        ->and(Shipments::move($this->s->fresh(), 'to_port'))->toBeFalse();

    TripFlow::take($this->trip->fresh(), $this->admin);
    expect(Shipments::notTaken($this->s->fresh()))->toBeEmpty()
        ->and(Shipments::move($this->s->fresh(), 'to_port'))->toBeTrue();
});

it('lets the office mark the trip as left from the sea shipment page', function () {
    $this->trip->forceFill(['is_lock' => true])->saveQuietly();
    Livewire::test(\App\Filament\Pages\SeaShipment::class, ['shipmentId' => $this->s->id])
        ->assertSee('Trip '.$this->trip->trip_number.' not taken yet')
        ->callAction('markLeft', data: ['at' => now()->subMinutes(20)->format('Y-m-d H:i'), 'why' => 'Rental truck, no app'], arguments: ['trip' => $this->trip->id])
        ->assertHasNoActionErrors();
    expect($this->trip->fresh()->taken_at)->not->toBeNull()
        ->and(TripFlow::stage($this->trip->fresh()))->toBe('road');
});

it('shows Mark as left on the trip page only while ready and not taken', function () {
    $this->trip->forceFill(['is_lock' => true])->saveQuietly();
    expect(TripActions::markLeft()->record($this->trip->fresh())->isVisible())->toBeTrue();
    TripFlow::take($this->trip->fresh(), $this->admin);
    expect(TripActions::markLeft()->record($this->trip->fresh())->isVisible())->toBeFalse();
});

it('closes a sea trip and frees the truck when the driver is back from the port', function () {
    TripFlow::take($this->trip->fresh(), $this->admin);
    expect(Shipments::backFromPort($this->trip->fresh())?->id)->toBe($this->s->id);

    TripFlow::back($this->trip->fresh());
    if (Shipments::backFromPort($this->trip) && $this->trip->fresh()->is_active) {
        TripFlow::release($this->trip->fresh(), 'done', auto: true); // what the driver app does
    }
    expect((bool) $this->trip->fresh()->is_active)->toBeFalse();
    // the shipment is not touched: the hub still receives it
    expect($this->s->fresh()->status)->toBe('sealed');
});
DISPATCH_FILE_END_11

echo "▶ Clearing caches"
php artisan optimize:clear
php artisan queue:restart >/dev/null 2>&1 || true   # the worker picks up the new code

echo "▶ Running the tests"
php artisan test --filter="SeaTripPart100Test|SeaShipmentsTest|SeaTrucksTest|NotTakenPart93Test" || echo "Some tests failed — send the red text for help."

echo
echo "✓ Done. Backup: $BACKUP"
