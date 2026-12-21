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
