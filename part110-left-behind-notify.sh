#!/usr/bin/env bash
#
# Dispatch System — Part 110: left behind warns, no block
# Only the files changed in this step; the rest of your project is left as it is.
#
#   cd /var/www/vhosts/icargoxpress.net/wmsv2.icargoxpress.net   (or your project folder)
#   bash part110-left-behind-notify.sh

set -euo pipefail
[ -f artisan ] || { echo "Run this from inside your DispatchSystem project folder (the one with 'artisan')."; exit 1; }

STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP="../DispatchSystem-backup-$STAMP.tar.gz"
echo "▶ Backing up the project to $BACKUP"
tar -czf "$BACKUP" --exclude=vendor --exclude=node_modules --exclude=storage/logs .

echo "▶ Writing 6 files"

# ---------------------------------------------------------------- app/Filament/Shared/Shipping/SeaShipmentPage.php
mkdir -p 'app/Filament/Shared/Shipping'
cat > 'app/Filament/Shared/Shipping/SeaShipmentPage.php' <<'DISPATCH_FILE_END_0'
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

    public function advance(bool $tellConsolidator = false): void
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
        // Part 110 (board 143): boxes left behind: Box history + the office bell (+ the consolidator when ticked)
        $left = $to === 'sealed' ? Shipments::noticeLeftBehind($s->fresh(), Auth::user(), $tellConsolidator && ! static::$hubSide) : 0;
        Notification::make()->title(Shipments::label($s->fresh(), $to))
            ->body($left ? $left.' '.str('box')->plural($left).' left behind: the office is told.' : null)->success()->send();
    }

    /** Part 109: save the suggested island of a hub from the preview (Settings › Hubs · island & sea). */
    public function saveIsland(int $hubId, string $island): void
    {
        abort_if(static::$hubSide, 403);
        $hub = \App\Models\Logistichub::find($hubId);
        if ($hub && \App\Support\Shipping\Islands::ready() && array_key_exists($island, \App\Support\Shipping\Islands::ISLANDS)) {
            $hub->forceFill(['island' => $island])->save();
            Notification::make()->title($hub->hub_name.': '.\Illuminate\Support\Str::title($island).' saved')->success()->send();
        }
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

    /** Part 103 (board 139): why a box of the same batch stays behind, from the sea shipment page (office). */
    public function splitReason(int $invoiceId, string $reason): void
    {
        abort_if(static::$hubSide, 403);
        $n = $this->saveSplits($reason, [$invoiceId]);
        if (! $n) {
            Notification::make()->title('That box is not left behind any more')->warning()->send();
        }
    }

    /** Part 103: one reason for every box of the same batch left behind with no reason. */
    public function sameReason(string $reason): void
    {
        abort_if(static::$hubSide, 403);
        $n = $this->saveSplits($reason, null);
        Notification::make()->title($n ? $n.' '.($n === 1 ? 'box' : 'boxes').': '.(\App\Models\Boxes\SetSplit::REASONS[$reason] ?? $reason) : 'Nothing without a reason')->success()->send();
    }

    /** @param  list<int>|null  $only  null = every box left behind with no reason */
    protected function saveSplits(string $reason, ?array $only): int
    {
        $s = $this->shipment();
        if (! $s || ! array_key_exists($reason, \App\Models\Boxes\SetSplit::REASONS)) {
            return 0;
        }
        $n = 0;
        foreach (\App\Models\Deliverylog::whereIn('id', Shipments::tripIds($s))->get() as $trip) {
            foreach (\App\Support\Boxes\BoxSets::openOnTrip($trip) as $o) {
                foreach ($o['missing'] as $m) {
                    if ($only !== null ? ! in_array((int) $m['id'], $only, true) : $m['reason'] !== null) {
                        continue;
                    }
                    $split = \App\Models\Boxes\SetSplit::updateOrCreate(['invoice_id' => $m['id'], 'deliverylog_id' => $trip->id],
                        ['reason' => $reason, 'user_id' => Auth::id(), 'set_key' => $o['key']]);
                    if ($split->wasRecentlyCreated) {
                        rescue(fn () => \App\Support\Boxes\BoxSets::textRestFollows($split, $trip), null, false);
                    }
                    $n++;
                }
            }
        }

        return $n;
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
            // Part 109 (board 142): what each consolidator will see before a sea step is sent
            'preview' => $to && ! static::$hubSide ? \App\Support\Connectors\FixStatus::preview($s, $to) : null,
            // Part 110: boxes left behind are asked about (Continue anyway), not blocked
            'leftBehind' => $to === 'sealed' && ! static::$hubSide ? Shipments::leftBehind($s) : collect(),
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
DISPATCH_FILE_END_0

# ---------------------------------------------------------------- app/Support/Connectors/Codes.php
mkdir -p 'app/Support/Connectors'
cat > 'app/Support/Connectors/Codes.php' <<'DISPATCH_FILE_END_1'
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
DISPATCH_FILE_END_1

# ---------------------------------------------------------------- app/Support/Shipping/Shipments.php
mkdir -p 'app/Support/Shipping'
cat > 'app/Support/Shipping/Shipments.php' <<'DISPATCH_FILE_END_2'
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
            // Part 110 (board 143): boxes left behind no longer stop Loaded & sealed (a warning and a notice instead)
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
        // Part 103 (board 139): the boxes of another batch get a note: they go with their own batch
        if ($to === 'sealed') {
            foreach (Deliverylog::whereIn('id', static::tripIds($s))->get() as $t) {
                foreach (\App\Support\Boxes\BoxSets::openOnTrip($t) as $o) {
                    foreach ($o['other'] ?? [] as $b) {
                        \App\Support\Boxes\BoxEvents::log((int) $b['id'], 'sea', 'Other batch: not on trip '.$t->trip_number, ['user' => $by ?? Auth::user(),
                            'ref_type' => 'sea', 'ref_id' => $s->id, 'detail' => 'The rest of '.$o['name'].'’s boxes left on '.$s->code.'; this one goes with its own batch.']);
                    }
                }
            }
        }

        return true;
    }

    /**
     * Part 110: customers with boxes of the same batch left behind (not loaded).
     * @return \Illuminate\Support\Collection<int, array{name: string, have: int, of: int, missing: list<array>}>
     */
    public static function leftBehind(SeaShipment $s)
    {
        return Deliverylog::whereIn('id', static::tripIds($s))->get()->flatMap(fn ($t) => BoxSets::openOnTrip($t))
            ->filter(fn ($o) => count($o['missing'] ?? []) > 0)->values();
    }

    /** Part 110: when the container is sealed: Box history and the office bell for each box left behind; the consolidator only when asked. */
    public static function noticeLeftBehind(SeaShipment $s, ?User $by = null, bool $tellConsolidator = false): int
    {
        $by ??= Auth::user();
        $n = 0;
        $names = [];
        foreach (static::leftBehind($s) as $o) {
            $names[] = $o['name'].' ('.$o['have'].' of '.$o['of'].')';
            foreach ($o['missing'] as $m) {
                \App\Support\Boxes\BoxEvents::log((int) $m['id'], 'sea', 'Left behind: not on '.$s->code, ['user' => $by, 'ref_type' => 'sea', 'ref_id' => $s->id,
                    'detail' => 'The other '.$o['have'].' of '.$o['of'].' boxes of '.$o['name'].' were sealed on '.$s->code.($m['reason'] ? ' · '.(\App\Models\Boxes\SetSplit::REASONS[$m['reason']] ?? $m['reason']) : ' · no reason given').'.']);
                if ($tellConsolidator && ($inv = \App\Models\Invoice::find((int) $m['id'])) && \App\Support\Connectors\Recorder::ready()) {
                    \App\Support\Connectors\Recorder::record($inv, 'ds.next_shipment', null, ['user' => $by, 'source' => 'left:'.$s->id.':'.$inv->id, 'trip' => $s->code]);
                }
                $n++;
            }
        }
        if ($n) {
            try {
                $office = \App\Models\User::where('is_admin', true)->get()->merge(\App\Models\User::role('super_admin')->get())->unique('id');
                \Filament\Notifications\Notification::make()->title('Box left behind · '.$s->code)
                    ->body($n.' '.str('box')->plural($n).' stayed: '.implode(', ', array_slice($names, 0, 4)).(count($names) > 4 ? ' …' : ''))
                    ->warning()->sendToDatabase($office);
            } catch (\Throwable $e) {
                report($e);
            }
        }

        return $n;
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
DISPATCH_FILE_END_2

# ---------------------------------------------------------------- resources/views/filament/scan/app.blade.php
mkdir -p 'resources/views/filament/scan'
cat > 'resources/views/filament/scan/app.blade.php' <<'DISPATCH_FILE_END_3'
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
DISPATCH_FILE_END_3

# ---------------------------------------------------------------- resources/views/filament/shipping/detail.blade.php
mkdir -p 'resources/views/filament/shipping'
cat > 'resources/views/filament/shipping/detail.blade.php' <<'DISPATCH_FILE_END_4'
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
                @if ($preview || $leftBehind->isNotEmpty())
                    {{-- Part 109 (board 142) / 110 (board 143): show what each consolidator will see, and who is left behind, first --}}
                    <x-filament::button x-on:click="$dispatch('ds-sea-preview')" :color="$blockers ? 'gray' : 'primary'">Mark: {{ $nextLabel }}</x-filament::button>
                @else
                    <x-filament::button wire:click="advance" :color="$blockers ? 'gray' : 'primary'">Mark: {{ $nextLabel }}</x-filament::button>
                @endif
            @endif
            @if ($canReceive)
                <x-filament::button color="success" wire:click="finishReceiving" wire:confirm="Finish receiving{{ $stops->count() > 1 ? ' at '.$receiveStop?->hub?->hub_name : '' }}? Boxes not scanned in get an Invoice Issue each.">Finish receiving{{ $stops->count() > 1 ? ' · '.$receiveStop?->hub?->hub_name : '' }}{{ $nextAfter ? ' · pass on to '.$nextAfter : '' }}</x-filament::button>
            @endif
        </span>
    </div>

    @if (($preview || $leftBehind->isNotEmpty()) && $canPress)
        <div x-data="{ show: false, tell: false }" x-on:ds-sea-preview.window="show = true" x-show="show" x-cloak wire:key="sea-preview-{{ $next }}"
             style="display: flex; flex-direction: column; gap: .7rem; padding: 1rem 1.1rem; border-radius: 1rem; background: #fff; box-shadow: 0 10px 30px rgba(14,36,51,.14), 0 0 0 1px #dde3e8; color: #0e2433">
            <b style="font-size: 1.05rem">{{ $leftBehind->isNotEmpty() ? 'Continue with boxes left behind?' : 'Mark '.$s->code.' as “'.$nextLabel.'”?' }}</b>
            @if ($leftBehind->isNotEmpty())
                @foreach ($leftBehind->take(6) as $lb)
                    <span style="font-size: .92rem">⚠ <b>{{ $lb['name'] }} · {{ $lb['have'] }} of {{ $lb['of'] }}</b> go on {{ $s->code }} · <b>{{ collect($lb['missing'])->pluck('invoice')->join(', ') }}</b> {{ count($lb['missing']) === 1 ? 'stays' : 'stay' }}.</span>
                @endforeach
                @if ($leftBehind->count() > 6)<small style="color: #5b6b78">+ {{ $leftBehind->count() - 6 }} more {{ Str::plural('customer', $leftBehind->count() - 6) }}</small>@endif
                <small style="color: #5b6b78">The office is told (🔔) and it is written in the box history. The box shows in “Left behind” until it goes on a trip.</small>
                <label style="display: flex; gap: .5rem; align-items: center; font-size: .9rem"><input type="checkbox" x-model="tell" class="rounded"> Also tell the consolidator: send <b>“Waiting for the next shipment”</b> for the boxes left behind</label>
            @endif
            @if ($preview)<small style="color: #5b6b78">Before it is sent: what each consolidator will see.</small>@endif
            @forelse ($preview['rows'] ?? [] as $r)
                @php($bad = $r['any'] || ! $r['name'])
                <div style="padding: .6rem .75rem; border-radius: .75rem; background: {{ $bad ? '#fff4c6' : '#eaf6ef' }}">
                    <span style="display: flex; gap: .5rem; align-items: center; flex-wrap: wrap"><b>{{ $bad ? '⚠' : '✓' }} {{ $r['link'] }}</b>
                        <small style="padding: .1rem .45rem; border-radius: .4rem; background: #fff; font-weight: 800">{{ $r['boxes'] }} {{ Str::plural('box', $r['boxes']) }}</small>
                        <small style="padding: .1rem .45rem; border-radius: .4rem; background: #fff; font-weight: 800">{{ $r['place'] ?? 'no island' }}</small></span>
                    <small style="color: {{ $bad ? '#7a5a00' : '#5b6b78' }}">
                        @if ($r['skip']) Not sent: this status is switched off in their Map.
                        @elseif (! $r['name']) No status mapped: it waits in the Outbox (needs mapping).
                        @elseif ($r['any']) No {{ $r['place'] ?? 'island' }} row: they would see the “any place” status: <b>{{ $r['name'] }}</b>
                        @else They see: <b style="color: #0e2433">{{ $r['name'] }}</b>@endif
                        @if ($bad && ($mapUrl = rescue(fn () => \App\Filament\Pages\ConsolidatorConnections::getUrl(panel: 'admin'), null, false))) · <a href="{{ $mapUrl }}" style="color: #1d6fb8; font-weight: 800">Fix in Map</a>@endif
                    </small>
                </div>
            @empty
                @if ($preview)<small style="color: #5b6b78">No consolidator connected for these boxes: nothing is sent.</small>@endif
            @endforelse
            @foreach ($preview['hubs'] ?? [] as $h)
                <div style="display: flex; gap: .5rem; align-items: center; flex-wrap: wrap; padding: .55rem .75rem; border-radius: .75rem; background: #fdecea; font-size: .88rem">
                    ⚠ Hub <b>{{ $h['name'] }}</b>: island not saved (suggested <b>{{ Str::title($h['island']) }}</b>).
                    <button type="button" wire:click="saveIsland({{ $h['id'] }}, @js($h['island']))" style="padding: .3rem .7rem; border-radius: .5rem; background: #fff; font-weight: 800; box-shadow: inset 0 0 0 1px #dde3e8">Save {{ Str::title($h['island']) }}</button>
                </div>
            @endforeach
            <span style="display: flex; gap: .5rem; justify-content: flex-end">
                <button type="button" x-on:click="show = false" style="padding: .45rem .9rem; border-radius: .6rem; font-weight: 800; box-shadow: inset 0 0 0 1px #dde3e8">Cancel</button>
                <button type="button" x-on:click="$wire.advance(tell); show = false" wire:loading.attr="disabled" style="padding: .45rem .9rem; border-radius: .6rem; font-weight: 800; background: #0e2433; color: #fff">{{ $leftBehind->isNotEmpty() ? 'Continue anyway' : 'Yes, '.Str::lower($nextLabel) }}</button>
            </span>
        </div>
    @endif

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
            @php($sameSets = collect($openSets)->filter(fn ($o) => count($o['missing']))->values())
            @php($otherSets = collect($openSets)->filter(fn ($o) => count($o['other'] ?? []))->values())
            @if ($sameSets->isNotEmpty())
                {{-- Part 103 (board 139): same batch: a reason is needed before Loaded & sealed --}}
                <div class="ds-sp__sets" style="background: #fff4c6; color: #0e2433">
                    <b>⚠ Left behind · same batch · {{ $sameSets->count() }} {{ $sameSets->count() === 1 ? 'customer' : 'customers' }}</b>
                    @foreach ($sameSets as $o)
                        <span wire:key="ss-{{ $o['key'] }}" style="display: flex; flex-direction: column; gap: .35rem; padding: .5rem .6rem; border-radius: .7rem; background: #fff">
                            <span><b>{{ $o['name'] }}</b> · {{ $o['have'] }} of {{ $o['of'] }}</span>
                            @foreach ($o['missing'] as $m)
                                <span style="display: flex; flex-wrap: wrap; gap: .35rem; align-items: center"><b>{{ $m['invoice'] }}</b> <small style="color: #5b6b78">({{ $m['where'] }})</small>
                                    @if ($canPress && ! $hubSide)
                                        @foreach (\App\Models\Boxes\SetSplit::REASONS as $rk => $rl)
                                            <button type="button" wire:click="splitReason({{ $m['id'] }}, '{{ $rk }}')" @class(['rounded-lg px-2 py-0.5 text-[12px] font-bold', 'bg-[#0e2433] text-white' => $m['reason'] === $rk, 'ring-1 ring-slate-300' => $m['reason'] !== $rk])>{{ $rl }}</button>
                                        @endforeach
                                    @else
                                        <small>{{ $m['reason'] ? \App\Models\Boxes\SetSplit::REASONS[$m['reason']] ?? $m['reason'] : 'no reason yet' }}</small>
                                    @endif
                                </span>
                            @endforeach
                        </span>
                    @endforeach
                    @if ($canPress && ! $hubSide)
                        <span style="display: flex; flex-wrap: wrap; gap: .35rem; align-items: center"><b>Same reason for all:</b>
                            @foreach (\App\Models\Boxes\SetSplit::REASONS as $rk => $rl)
                                <button type="button" wire:click="sameReason('{{ $rk }}')" wire:confirm="Use “{{ $rl }}” for every box left behind with no reason?" class="rounded-lg px-2 py-0.5 text-[12px] font-bold ring-1 ring-slate-300">{{ $rl }}</button>
                            @endforeach
                        </span>
                    @endif
                </div>
            @endif
            @if ($otherSets->isNotEmpty())
                {{-- Part 103 (board 139): another batch: info only, never stops the trip --}}
                <div class="ds-sp__sets" style="background: #f1f4f7">
                    <b>ℹ Other batch · not on this trip · {{ $otherSets->count() }} {{ $otherSets->count() === 1 ? 'customer' : 'customers' }} <small style="font-weight: 400; color: #5b6b78">· does not stop Loaded &amp; sealed</small></b>
                    @foreach ($otherSets as $o)
                        <span wire:key="os-{{ $o['key'] }}"><b>{{ $o['name'] }}</b> · {{ collect($o['other'])->pluck('invoice')->implode(', ') }} · <span style="color: #1d6fb8">other batch{{ collect($o['other'])->pluck('container')->filter()->unique()->isNotEmpty() ? ' · container '.collect($o['other'])->pluck('container')->filter()->unique()->implode(', ') : '' }}</span></span>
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
DISPATCH_FILE_END_4

# ---------------------------------------------------------------- tests/Feature/LeftBehindPart110Test.php
mkdir -p 'tests/Feature'
cat > 'tests/Feature/LeftBehindPart110Test.php' <<'DISPATCH_FILE_END_5'
<?php

use App\Models\Container;
use App\Models\Deliverylog;
use App\Models\Invoice;
use App\Models\Tripinvoice;
use App\Models\User;
use App\Support\Shipping\Shipments;
use Database\Seeders\DemoSeeder;
use Illuminate\Foundation\Testing\RefreshDatabase;

uses(RefreshDatabase::class);

/** Part 110 (board 143): a box of the same batch left behind no longer stops Loaded & sealed; it is noticed. */
beforeEach(function () {
    $this->seed(DemoSeeder::class);
    $this->actingAs(User::where('email', 'admin@example.com')->firstOrFail());
    $this->row = Tripinvoice::whereNotNull('deliverylog_id')->firstOrFail();
    $this->trip = Deliverylog::findOrFail($this->row->deliverylog_id);
    $box = Invoice::findOrFail($this->row->invoice_id);
    $c = Container::query()->firstOrFail();
    $box->forceFill(['set_key' => 'set-110', 'container_id' => $c->id])->saveQuietly();
    $this->row->forceFill(['is_loaded' => true])->saveQuietly();
    $this->left = $box->replicate();
    $this->left->forceFill(['invoice' => '9911001', 'set_key' => 'set-110', 'container_id' => $c->id, 'is_delivered' => false])->saveQuietly();
});

it('does not block sealing for a box left behind, and tells the office and the box history', function () {
    $s = Shipments::create($this->trip);
    expect(Shipments::leftBehind($s))->toHaveCount(1)
        ->and(collect(Shipments::blockers($s, 'sealed'))->filter(fn ($b) => str_contains($b, 'without a reason'))->all())->toBe([]);

    $n = Shipments::noticeLeftBehind($s);
    expect($n)->toBe(1);
    if (class_exists(\App\Models\Boxes\BoxEvent::class)) {
        expect(\App\Models\Boxes\BoxEvent::where('invoice_id', $this->left->id)->where('title', 'like', 'Left behind%')->exists())->toBeTrue();
    }
});
DISPATCH_FILE_END_5

echo "▶ Clearing caches"
php artisan optimize:clear
php artisan queue:restart >/dev/null 2>&1 || true   # the worker picks up the new code

echo "▶ Running the tests"
if php artisan list --raw 2>/dev/null | grep -q "^test "; then php artisan test --filter="LeftBehindPart110Test|OtherBatchPart103Test|SeaShipmentsTest|StandardMapPart101Test|FixStatusPart109Test" || echo "Some tests failed — send the red text for help."; else echo "  (tests skipped: the test tools are not installed here)"; fi

echo
echo "✓ Done. Backup: $BACKUP"
