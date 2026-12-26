#!/usr/bin/env bash
#
# Dispatch System — Part 150+151: Customer pickup and trips
# Only the files changed in this step; the rest of your project is left as it is.
#
#   cd /var/www/vhosts/icargoxpress.net/wmsv2.icargoxpress.net   (or your project folder)
#   bash part151-pickup-trip-check.sh

set -euo pipefail
[ -f artisan ] || { echo "Run this from inside your DispatchSystem project folder (the one with 'artisan')."; exit 1; }

STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP="../DispatchSystem-backup-$STAMP.tar.gz"
echo "▶ Backing up the project to $BACKUP"
tar -czf "$BACKUP" --exclude=vendor --exclude=node_modules --exclude=storage/logs .

echo "▶ Writing 3 files"

# ---------------------------------------------------------------- app/Filament/Shared/Pickups/CustomerPickupsPage.php
mkdir -p 'app/Filament/Shared/Pickups'
cat > 'app/Filament/Shared/Pickups/CustomerPickupsPage.php' <<'DISPATCH_FILE_END_0'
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
                if (CustomerPickups::$refused) { // Part 151
                    Notification::make()->title('Not marked: '.count(CustomerPickups::$refused).' '.Str::plural('box', count(CustomerPickups::$refused)).' on a trip')
                        ->body(collect(CustomerPickups::$refused)->map(fn ($trip, $box) => $box.' is on trip '.$trip)->implode(' · ').'. Take it off the trip first (Delivery trips › the trip › Remove), then mark it.')
                        ->danger()->persistent()->send();
                }
                if ($n) {
                    Notification::make()->title($n.' '.Str::plural('box', $n).' marked for pickup at '.CustomerPickups::placeName($place['type'], $place['id']))->success()->send();
                }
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
DISPATCH_FILE_END_0

# ---------------------------------------------------------------- app/Support/Pickups/CustomerPickups.php
mkdir -p 'app/Support/Pickups'
cat > 'app/Support/Pickups/CustomerPickups.php' <<'DISPATCH_FILE_END_1'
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
        // Part 150: "on a trip" only while the trip is open; a box left on a closed (released) trip is back here
        if ($box->is_assigned && static::onOpenTrip($box)) {
            return 'trip';
        }
        // Part 151: loaded on a transfer truck to another warehouse (not received there yet): not here any more
        if (\App\Models\Whtripinvoice::where('invoice_id', $box->id)->where('is_loaded', true)
            ->where(fn ($q) => $q->where('is_unloaded', false)->orWhereNull('is_unloaded'))
            ->whereHas('whdeliverylog', fn ($d) => $d->where('is_active', true))->exists()) {
            return 'trip';
        }

        return $box->is_verified ? 'here' : 'coming';
    }

    /** Part 151: the box is on an open delivery trip, not delivered (the truck may have it). */
    public static function onOpenTrip(Invoice $box): ?\App\Models\Deliverylog
    {
        return Tripinvoice::with('deliverylog:id,trip_number')->where('invoice_id', $box->id)->where(fn ($q) => $q->where('is_delivered', false)->orWhereNull('is_delivered'))
            ->whereHas('deliverylog', fn ($d) => $d->where('is_active', true))->latest('id')->first()?->deliverylog;
    }

    /** Part 151: boxes Mark for pickup refuses: on an open delivery trip. @var array<string, string> box => trip number */
    public static array $refused = [];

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
        static::$refused = [];
        foreach ($boxes as $b) {
            if ($b->is_delivered || static::waitingOf($b)) {
                continue;
            }
            // Part 151: not while it is on an open delivery trip: take it off the trip first
            if ($trip = static::onOpenTrip($b)) {
                static::$refused[(string) $b->invoice] = (string) $trip->trip_number;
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
DISPATCH_FILE_END_1

# ---------------------------------------------------------------- tests/Feature/PickupClosedTripPart150Test.php
mkdir -p 'tests/Feature'
cat > 'tests/Feature/PickupClosedTripPart150Test.php' <<'DISPATCH_FILE_END_2'
<?php

use App\Models\Deliverylog;
use App\Models\Invoice;
use App\Models\Tripinvoice;
use App\Support\Pickups\CustomerPickups;
use Database\Seeders\DemoSeeder;
use Illuminate\Foundation\Testing\RefreshDatabase;

uses(RefreshDatabase::class);

/** Part 150: Customer pickup: a box is "on a trip" only while that trip is open; on a closed (released) trip it is here. */
it('lets the customer pick up a box left on a closed trip, not one on an open trip', function () {
    $this->seed(DemoSeeder::class);
    $row = Tripinvoice::query()->firstOrFail();
    $row->forceFill(['is_delivered' => false])->saveQuietly();
    $box = Invoice::findOrFail($row->invoice_id);
    $box->forceFill(['is_assigned' => true, 'is_delivered' => false, 'is_verified' => true])->saveQuietly();
    $place = ['type' => 'warehouse', 'id' => (int) $box->warehouse_id];

    Deliverylog::whereKey($row->deliverylog_id)->update(['is_active' => true]);
    expect(CustomerPickups::stateOf($box->fresh(), $place))->toBe('trip');

    Deliverylog::whereKey($row->deliverylog_id)->update(['is_active' => false]);
    expect(CustomerPickups::stateOf($box->fresh(), $place))->toBe('here');
});

it('Part 151: Mark for pickup refuses a box on an open trip and says which trip', function () {
    $this->seed(DemoSeeder::class);
    $admin = \App\Models\User::where('email', 'admin@example.com')->firstOrFail();
    $row = Tripinvoice::query()->firstOrFail();
    $row->forceFill(['is_delivered' => false])->saveQuietly();
    $box = Invoice::findOrFail($row->invoice_id);
    $box->forceFill(['is_assigned' => true, 'is_delivered' => false])->saveQuietly();
    $trip = Deliverylog::findOrFail($row->deliverylog_id);
    $trip->forceFill(['is_active' => true])->saveQuietly();

    $n = CustomerPickups::mark(collect([$box->fresh()]), ['type' => 'warehouse', 'id' => (int) $box->warehouse_id], $admin);
    expect($n)->toBe(0)->and(CustomerPickups::$refused)->toBe([(string) $box->invoice => (string) $trip->trip_number]);
});
DISPATCH_FILE_END_2

echo "▶ Clearing caches"
php artisan optimize:clear
php artisan filament:optimize-clear >/dev/null 2>&1 || true   # Part 119: new pages show up
php artisan queue:restart >/dev/null 2>&1 || true   # the worker picks up the new code

echo "▶ Running the tests"
if php artisan list --raw 2>/dev/null | grep -q "^test "; then php artisan test --filter="PickupClosedTripPart150Test|CustomerPickupPart121Test|StandardPickupPart125Test" || echo "Some tests failed — send the red text for help."; else echo "  (tests skipped: the test tools are not installed here)"; fi

# Part 119: on the server, cache settings, routes, views and Filament again (faster pages). Never on a computer with the test tools.
echo "▶ Caching for speed"
if php artisan list --raw 2>/dev/null | grep -q "^test "; then echo "  (skipped here: only on the server)"; elif [ "${NO_CACHE:-0}" = 1 ]; then echo "  (left off: see above)"; else
  if php artisan optimize >/dev/null 2>&1 && php artisan filament:optimize >/dev/null 2>&1 && php artisan route:list >/dev/null 2>&1; then echo "  ✓ settings, routes, views and Filament cached"
  else php artisan optimize:clear >/dev/null 2>&1 || true; php artisan filament:optimize-clear >/dev/null 2>&1 || true; echo "  ⚠ caching did not work, so it is left off (the system works as before)"; fi
fi

echo
echo "✓ Done. Backup: $BACKUP"
