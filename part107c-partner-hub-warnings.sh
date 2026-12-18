#!/usr/bin/env bash
#
# Dispatch System — Part 107b+c: fix 500 + partner hub trip warnings
# Only the files changed in this step; the rest of your project is left as it is.
#
#   cd /var/www/vhosts/icargoxpress.net/wmsv2.icargoxpress.net   (or your project folder)
#   bash part107c-partner-hub-warnings.sh

set -euo pipefail
[ -f artisan ] || { echo "Run this from inside your DispatchSystem project folder (the one with 'artisan')."; exit 1; }

STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP="../DispatchSystem-backup-$STAMP.tar.gz"
echo "▶ Backing up the project to $BACKUP"
tar -czf "$BACKUP" --exclude=vendor --exclude=node_modules --exclude=storage/logs .

echo "▶ Writing 5 files"

# ---------------------------------------------------------------- app/Filament/Company/Resources/Deliverylogs/Pages/ListDeliverylogs.php
mkdir -p 'app/Filament/Company/Resources/Deliverylogs/Pages'
cat > 'app/Filament/Company/Resources/Deliverylogs/Pages/ListDeliverylogs.php' <<'DISPATCH_FILE_END_0'
<?php

namespace App\Filament\Company\Resources\Deliverylogs\Pages;

use App\Filament\Company\Resources\Deliverylogs\DeliverylogResource;
use App\Filament\Shared\Trips\ListsTrips;
use App\Filament\Shared\Widgets\TripBoard;
use Filament\Resources\Pages\ListRecords;

class ListDeliverylogs extends ListRecords
{
    use ListsTrips;

    protected static string $resource = DeliverylogResource::class;

    protected function getHeaderWidgets(): array
    {
        return [
            \App\Filament\Shared\Widgets\TripHealthWidget::class, // Part 107c: the same warnings for the partner hub
            TripBoard::make(['kind' => 'hub', 'resource' => DeliverylogResource::class]),
        ];
    }

    public function getWidgetData(): array
    {
        return ['activeCard' => data_get($this->tableFilters, 'board.value')];
    }
}
DISPATCH_FILE_END_0

# ---------------------------------------------------------------- app/Filament/Shared/Widgets/TripHealthWidget.php
mkdir -p 'app/Filament/Shared/Widgets'
cat > 'app/Filament/Shared/Widgets/TripHealthWidget.php' <<'DISPATCH_FILE_END_1'
<?php

namespace App\Filament\Shared\Widgets;

use App\Models\Deliverylog;
use App\Support\TripFlow;
use App\Support\Trips\TripHealth;
use Filament\Facades\Filament;
use Filament\Notifications\Notification;
use Filament\Widgets\Widget;
use Illuminate\Support\Facades\Auth;
use Illuminate\Support\Facades\Log;

/**
 * Part 107 (board 141): on top of Delivery trips, only when something keeps trips out of the driver app:
 * trucks with more than one open trip (Release truck… asks inside the page), trips with no crew, crew of another hub.
 */
class TripHealthWidget extends Widget
{
    protected string $view = 'filament.widgets.trip-health';

    protected int|string|array $columnSpan = 'full';

    protected static bool $isLazy = false;

    public bool $all = false;

    public bool $hidden = false;

    protected function hub(): ?int
    {
        return Filament::getCurrentPanel()?->getId() === 'admin' ? null : (Auth::user()?->logistichub_id ? (int) Auth::user()->logistichub_id : null);
    }

    protected function panelPage(string $name): ?string
    {
        $panel = ['warehouse' => 'Warehouse\\Pages\\', 'company' => 'Company\\Pages\\'][Filament::getCurrentPanel()?->getId()] ?? 'Pages\\';
        $class = 'App\\Filament\\'.$panel.$name;

        return class_exists($class) ? $class : null;
    }

    public function tripUrl(int $id): ?string
    {
        return ($c = $this->panelPage('Trip')) ? $c::getUrl(['trip' => $id]) : null;
    }

    public function release(int $id, string $reason): void
    {
        $trip = Deliverylog::query()->where('is_active', true)->when($this->hub(), fn ($q, $h) => $q->where('logistichub_id', $h))->find($id);
        if (! $trip || ! $trip->truck_id || ! array_key_exists($reason, TripFlow::RELEASE_REASONS)) {
            Notification::make()->title('That trip is not open here')->warning()->send();

            return;
        }
        // as Release truck now: boxes never scanned at Load go back on the floor
        $off = TripFlow::notLoaded($trip)->count() ? TripFlow::unloadUnscanned($trip) : 0;
        TripFlow::release($trip, $reason);
        Log::info('Truck released from Delivery trips (Part 107)', ['trip' => $trip->trip_number, 'by' => Auth::id(), 'reason' => $reason]);
        $next = TripFlow::nextAfter($trip) ?? Deliverylog::where('truck_id', $trip->truck_id)->where('is_active', true)->orderBy('id')->first();
        Notification::make()->title('Truck released · trip '.$trip->trip_number.' closed')
            ->body(collect([$next ? 'Trip '.$next->trip_number.' now shows in the driver app.' : null, $off ? $off.' '.str('box')->plural($off).' not scanned at Load went back on the floor.' : null])->filter()->join(' '))
            ->success()->send();
    }

    protected function getViewData(): array
    {
        $hub = $this->hub();
        $stacked = TripHealth::stacked($hub);
        $none = TripHealth::noCrew($hub);
        $far = TripHealth::otherHub($hub);
        $multi = TripHealth::onMany($hub);

        return [
            'stacked' => $stacked, 'none' => $none, 'far' => $far, 'multi' => $multi, 'admin' => $hub === null,
            'reasons' => TripFlow::RELEASE_REASONS, 'crewUrl' => ($c = $this->panelPage('CrewBoard')) ? $c::getUrl() : null,
            'left' => fn (Deliverylog $t) => TripFlow::ready() ? TripFlow::left($t) : 0,
        ];
    }
}
DISPATCH_FILE_END_1

# ---------------------------------------------------------------- app/Support/Trips/TripHealth.php
mkdir -p 'app/Support/Trips'
cat > 'app/Support/Trips/TripHealth.php' <<'DISPATCH_FILE_END_2'
<?php

namespace App\Support\Trips;

use App\Models\Deliverylog;
use App\Models\Logistichub;
use App\Models\Truckcrew;
use App\Models\TripCrew;
use App\Models\User;
use App\Support\TripFlow;
use Illuminate\Support\Collection;

/**
 * Part 107 (board 141): what keeps open delivery trips out of the driver app.
 * - a truck with more than one open trip: the newer ones wait until the oldest is released
 * - open trips with no crew (no one sees them)
 * - a truck team or trip crew from another hub
 * $hub null = every hub (Admin).
 */
class TripHealth
{
    protected static function open(?int $hub)
    {
        return Deliverylog::query()->where('is_active', true)
            ->when($hub, fn ($q) => $q->where('logistichub_id', $hub))
            ->whereNotIn('id', \App\Support\Shipping\SeaTrucks::riderTripIds());
    }

    /** @return Collection<int, array{truck: int, plate: string, hub: ?string, n: int, oldest: Deliverylog, stage: string, done: int, total: int, waiting: list<string>}> */
    public static function stacked(?int $hub): Collection
    {
        $trips = static::open($hub)->whereNotNull('truck_id')->with('truck:id,plate_no')->orderBy('id')->get()->groupBy('truck_id')->filter(fn ($g) => $g->count() > 1);
        $hubs = Logistichub::pluck('hub_name', 'id');

        return $trips->map(function (Collection $g, $truck) use ($hubs) {
            $running = TripFlow::ready() ? (TripFlow::runningOn((int) $truck) ?? $g->first()) : $g->first();
            $boxes = \App\Models\Tripinvoice::where('deliverylog_id', $running->id)->selectRaw('count(*) as t, sum(case when is_delivered = 1 then 1 else 0 end) as d')->first();

            return [
                'truck' => (int) $truck, 'plate' => (string) ($running->truck?->plate_no ?? 'Truck '.$truck), 'hub' => $hubs[$running->logistichub_id] ?? null,
                'n' => $g->count(), 'oldest' => $running, 'stage' => TripFlow::ready() ? TripFlow::stage($running) : '',
                'done' => (int) ($boxes->d ?? 0), 'total' => (int) ($boxes->t ?? 0),
                'waiting' => $g->where('id', '!=', $running->id)->pluck('trip_number')->map(fn ($n) => (string) $n)->values()->all(),
            ];
        })->sortByDesc('n')->values();
    }

    /** Open trips that no one sees in the driver app: no trip crew and no truck team to copy. */
    public static function noCrew(?int $hub): Collection
    {
        if (! TripFlow::ready()) {
            return collect();
        }
        $teams = Truckcrew::query()->join('users', 'users.id', '=', 'truckcrews.crew')->where('users.is_active', true)->distinct()->pluck('truckcrews.truck_id')->all();

        return static::open($hub)->whereNotIn('id', TripCrew::query()->select('deliverylog_id'))
            ->where(fn ($q) => $q->whereNull('truck_id')->orWhereNotIn('truck_id', $teams ?: [0]))
            ->with('truck:id,plate_no')->latest('id')->get();
    }

    /** Truck teams and trip crews with people of another hub. @return list<array{kind: string, id: int, label: string, n: int, hub: string}> */
    public static function otherHub(?int $hub): array
    {
        if (! $hub) {
            return [];
        }
        $hubs = Logistichub::pluck('hub_name', 'id');
        $out = [];
        $trucks = \App\Models\Truck::where('logistichub_id', $hub)->pluck('plate_no', 'id');
        foreach (Truckcrew::whereIn('truck_id', $trucks->keys())->get()->groupBy('truck_id') as $truck => $rows) {
            $far = User::whereIn('id', $rows->pluck('crew'))->where('is_active', true)->whereNotNull('logistichub_id')->where('logistichub_id', '!=', $hub)->get();
            if ($far->isNotEmpty()) {
                $out[] = ['kind' => 'truck', 'id' => (int) $truck, 'label' => (string) $trucks[$truck], 'n' => $far->count(), 'hub' => $far->pluck('logistichub_id')->unique()->map(fn ($h) => $hubs[$h] ?? 'another hub')->join(', ')];
            }
        }
        if (TripFlow::ready()) {
            $open = static::open($hub)->pluck('trip_number', 'id');
            foreach (TripCrew::whereIn('deliverylog_id', $open->keys())->get()->groupBy('deliverylog_id') as $trip => $rows) {
                $far = User::whereIn('id', $rows->pluck('user_id'))->whereNotNull('logistichub_id')->where('logistichub_id', '!=', $hub)->get();
                if ($far->isNotEmpty()) {
                    $out[] = ['kind' => 'trip', 'id' => (int) $trip, 'label' => (string) $open[$trip], 'n' => $far->count(), 'hub' => $far->pluck('logistichub_id')->unique()->map(fn ($h) => $hubs[$h] ?? 'another hub')->join(', ')];
                }
            }
        }

        return $out;
    }

    /**
     * People on more than one open trip: the driver app shows only one of them (the newest that is not waiting),
     * so the other trips look "gone" for them. @return list<array{user: string, trips: list<array{id: int, number: string}>, shown: ?string}>
     */
    public static function onMany(?int $hub): array
    {
        if (! TripFlow::ready()) {
            return [];
        }
        $open = static::open($hub)->pluck('trip_number', 'id');
        $out = [];
        foreach (TripCrew::whereIn('deliverylog_id', $open->keys())->get()->groupBy('user_id') as $uid => $rows) {
            if ($rows->count() < 2 || ! ($u = User::find($uid)) || ! $u->is_active) {
                continue;
            }
            $out[] = ['user' => (string) $u->full_name, 'trips' => $rows->sortBy('deliverylog_id')->map(fn ($r) => ['id' => (int) $r->deliverylog_id, 'number' => (string) $open[$r->deliverylog_id]])->values()->all(),
                'shown' => TripFlow::tripFor($u)?->trip_number];
        }

        return $out;
    }
}
DISPATCH_FILE_END_2

# ---------------------------------------------------------------- resources/views/filament/widgets/trip-health.blade.php
mkdir -p 'resources/views/filament/widgets'
cat > 'resources/views/filament/widgets/trip-health.blade.php' <<'DISPATCH_FILE_END_3'
{{-- Part 107 (board 141): what keeps open trips out of the driver app. Nothing shows when all is fine. --}}
@php
    $b = 'padding: .45rem .8rem; border-radius: .6rem; font-weight: 800; font-size: .85rem; background: #fff; box-shadow: inset 0 0 0 1px #dde3e8; color: #0e2433';
    $chip = 'padding: .2rem .55rem; border-radius: .5rem; font-size: .78rem; font-weight: 800';
@endphp
<x-filament-widgets::widget>
@if ($stacked->isNotEmpty() || $none->isNotEmpty() || $far || $multi)
<div x-data="{ off: false }" x-show="! off" style="display: flex; flex-direction: column; gap: .9rem; color: #0e2433">
    @if ($stacked->isNotEmpty())
        <div style="display: flex; flex-direction: column; gap: .7rem; padding: 1rem 1.1rem; border-radius: 1rem; background: #fff8e0; box-shadow: 0 0 0 1px #f1dc8a">
            <span style="display: flex; gap: .6rem; align-items: center; flex-wrap: wrap">
                <b style="font-size: 1.05rem">⚠ {{ $stacked->count() }} {{ Str::plural('truck', $stacked->count()) }} {{ $stacked->count() === 1 ? 'has' : 'have' }} more than one open trip</b>
                <span style="font-size: .88rem; color: #7a5a00">The newer trips wait and do <b>not</b> show in the driver app until the old one is released.</span>
                <button type="button" x-on:click="off = true" style="{{ $b }}; margin-left: auto">Hide</button>
            </span>
            @foreach ($all ? $stacked : $stacked->take(3) as $s)
                @php($t = $s['oldest'])
                @php($nl = \App\Support\TripFlow::ready() ? \App\Support\TripFlow::notLoaded($t)->count() : 0)
                <div x-data="{ ask: false, why: 'done' }" wire:key="th-{{ $t->id }}" style="display: flex; flex-direction: column; gap: .5rem; padding: .75rem .9rem; border-radius: .9rem; background: #fff; box-shadow: 0 0 0 1px #dde3e8">
                    <span style="display: flex; gap: .6rem; align-items: center; flex-wrap: wrap">
                        <b>🚚 {{ $s['plate'] }}</b>
                        <span style="{{ $chip }}; background: #fff4c6; color: #7a5a00">{{ $s['n'] }} open trips</span>
                        @if ($admin && $s['hub'])<span style="{{ $chip }}; background: #f4f6f8">{{ $s['hub'] }}</span>@endif
                        <span style="font-size: .85rem; color: #5b6b78">Oldest <b style="color: #0e2433">{{ $t->trip_number }}</b> · {{ ['planned' => 'Planned', 'waiting' => 'Waiting', 'loading' => 'Loading', 'ready' => 'Ready', 'road' => 'On the road', 'back' => 'Back at the hub'][$s['stage']] ?? Str::headline($s['stage']) }}{{ $t->departure_date ? ' · since '.\Illuminate\Support\Carbon::parse($t->departure_date)->format('M j') : '' }} · {{ $s['done'] }} of {{ $s['total'] }} delivered</span>
                        <span style="margin-left: auto; display: flex; gap: .5rem">
                            @if ($url = $this->tripUrl($t->id))<a href="{{ $url }}" style="{{ $b }}">Open {{ $t->trip_number }}</a>@endif
                            <button type="button" x-on:click="ask = ! ask" style="{{ $b }}; background: #0e2433; color: #fff; box-shadow: none">Release truck…</button>
                        </span>
                    </span>
                    <small style="color: #5b6b78">Waiting behind it (not in the driver app): {{ implode(', ', $s['waiting']) }}</small>
                    <div x-show="ask" x-cloak style="display: flex; flex-direction: column; gap: .5rem; padding: .75rem; border-radius: .75rem; background: #fdecea">
                        <b>Release {{ $s['plate'] }} from trip {{ $t->trip_number }}?</b>
                        @php($notDone = $left($t))
                        <small style="color: #5b6b78">{{ $t->trip_number }} closes. The next trip shows in the driver app.
                            @if ($notDone) Boxes not delivered on {{ $t->trip_number }}: <b style="color: #c0392b">{{ $notDone }}</b> (they stay on that trip: return them in Return boxes).@endif
                            @if ($nl) {{ $nl }} {{ Str::plural('box', $nl) }} never scanned at Load go back on the floor.@endif</small>
                        <span style="display: flex; gap: .4rem; flex-wrap: wrap">
                            @foreach ($reasons as $k => $label)
                                <button type="button" x-on:click="why = @js($k)" x-bind:style="why === @js($k) ? 'background: #0e2433; color: #fff' : 'background: #fff'" style="{{ $chip }}; box-shadow: inset 0 0 0 1px #dde3e8">{{ $label }}</button>
                            @endforeach
                        </span>
                        <span style="display: flex; gap: .5rem; justify-content: flex-end">
                            <button type="button" x-on:click="ask = false" style="{{ $b }}">Cancel</button>
                            <button type="button" x-on:click="$wire.release({{ $t->id }}, why); ask = false" wire:loading.attr="disabled" style="{{ $b }}; background: #c0392b; color: #fff; box-shadow: none">Yes, release</button>
                        </span>
                    </div>
                </div>
            @endforeach
            @if (! $all && $stacked->count() > 3)
                <button type="button" wire:click="$set('all', true)" style="align-self: flex-start; font-size: .88rem; color: #1d6fb8; font-weight: 800">+ {{ $stacked->count() - 3 }} more {{ Str::plural('truck', $stacked->count() - 3) }} · Show all</button>
            @endif
        </div>
    @endif

    @if ($none->isNotEmpty())
        <div style="display: flex; flex-direction: column; gap: .6rem; padding: 1rem 1.1rem; border-radius: 1rem; background: #eef5fc; box-shadow: 0 0 0 1px #c9def2">
            <b style="font-size: 1.05rem">👥 {{ $none->count() }} {{ Str::plural('trip', $none->count()) }} {{ $none->count() === 1 ? 'has' : 'have' }} no crew · no one sees {{ $none->count() === 1 ? 'it' : 'them' }} in the driver app</b>
            <span style="display: flex; gap: .5rem; flex-wrap: wrap; align-items: center">
                @foreach ($none->take(8) as $t)
                    <a href="{{ $this->tripUrl($t->id) }}" wire:key="nc-{{ $t->id }}" style="display: inline-flex; gap: .4rem; align-items: center; padding: .35rem .6rem; border-radius: .6rem; background: #fff; box-shadow: 0 0 0 1px #dde3e8; font-size: .85rem">
                        <b>{{ $t->trip_number }}</b><span style="{{ $chip }}; background: #f4f6f8">{{ $t->truck ? 'truck '.$t->truck->plate_no : 'no truck' }}</span><b style="color: #1d6fb8">Pick crew</b></a>
                @endforeach
                @if ($none->count() > 8)<span style="font-size: .85rem; color: #1d6fb8; font-weight: 800">+{{ $none->count() - 8 }} more</span>@endif
            </span>
            <small style="color: #5b6b78">Tip: give each truck a team on the @if ($crewUrl)<a href="{{ $crewUrl }}" style="color: #1d6fb8; font-weight: 700">Crew board</a>@else Crew board @endif: new trips copy it by themselves.</small>
        </div>
    @endif

    @if ($multi)
        <div style="display: flex; flex-direction: column; gap: .4rem; padding: 1rem 1.1rem; border-radius: 1rem; background: #f3f0fd; box-shadow: 0 0 0 1px #d8cff5">
            <b style="font-size: 1.05rem">🔁 {{ count($multi) }} {{ Str::plural('person', count($multi)) }} on more than one open trip · the driver app shows only one</b>
            @foreach ($multi as $i => $m)
                <span style="font-size: .9rem" wire:key="multi-{{ $i }}"><b>{{ $m['user'] }}</b>:
                    @foreach ($m['trips'] as $tr)<a href="{{ $this->tripUrl($tr['id']) }}" style="font-weight: 800; color: {{ $tr['number'] === $m['shown'] ? '#1f8a5b' : '#1d6fb8' }}">{{ $tr['number'] }}</a>{{ $loop->last ? '' : ', ' }}@endforeach
                    · app shows <b>{{ $m['shown'] ?? 'none' }}</b></span>
            @endforeach
            <small style="color: #5b6b78">Release the trips that are done, or change the crew of the others.</small>
        </div>
    @endif

    @if ($far)
        <div style="display: flex; flex-direction: column; gap: .4rem; padding: 1rem 1.1rem; border-radius: 1rem; background: #fdf0f6; box-shadow: 0 0 0 1px #f0c7da">
            <b style="font-size: 1.05rem">🔀 Crew from another hub</b>
            @foreach ($far as $f)
                <span style="font-size: .9rem" wire:key="far-{{ $f['kind'] }}-{{ $f['id'] }}">
                    @if ($f['kind'] === 'truck')
                        Truck <b>{{ $f['label'] }}</b> team: {{ $f['n'] }} {{ Str::plural('person', $f['n']) }} of <b>{{ $f['hub'] }}</b> · @if ($crewUrl)<a href="{{ $crewUrl }}" style="color: #1d6fb8; font-weight: 800">Change team</a>@endif
                    @else
                        Trip <b>{{ $f['label'] }}</b>: {{ $f['n'] }} {{ Str::plural('person', $f['n']) }} of <b>{{ $f['hub'] }}</b> · <a href="{{ $this->tripUrl($f['id']) }}" style="color: #1d6fb8; font-weight: 800">Change crew</a>
                    @endif
                </span>
            @endforeach
        </div>
    @endif
</div>
@endif
</x-filament-widgets::widget>
DISPATCH_FILE_END_3

# ---------------------------------------------------------------- tests/Feature/TripHealthPart107Test.php
mkdir -p 'tests/Feature'
cat > 'tests/Feature/TripHealthPart107Test.php' <<'DISPATCH_FILE_END_4'
<?php

use App\Filament\Shared\Widgets\TripHealthWidget;
use App\Models\Deliverylog;
use App\Models\TripCrew;
use App\Models\User;
use App\Support\TripFlow;
use App\Support\Trips\TripHealth;
use Database\Seeders\DemoSeeder;
use Filament\Facades\Filament;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Livewire\Livewire;

uses(RefreshDatabase::class);

beforeEach(function () {
    $this->seed(DemoSeeder::class);
    $this->admin = User::where('email', 'admin@example.com')->firstOrFail();
    $this->trip = Deliverylog::firstOrFail();
    $this->actingAs($this->admin);
    Filament::setCurrentPanel(Filament::getPanel('admin'));
});

/** Part 107 (board 141) */
it('warns about a truck with two open trips and releases the old one so the next shows', function () {
    $next = Deliverylog::create(['truck_id' => $this->trip->truck_id, 'logistichub_id' => $this->trip->logistichub_id, 'assigned_to' => $this->trip->assigned_to,
        'user_id' => $this->admin->id, 'trip_day' => 1, 'eta' => today(), 'departure_date' => today(), 'is_active' => true]);
    $s = TripHealth::stacked(null)->firstWhere('truck', $this->trip->truck_id);
    expect($s)->not->toBeNull()->and($s['n'])->toBe(2)->and($s['oldest']->id)->toBe($this->trip->id)->and($s['waiting'])->toBe([(string) $next->trip_number]);

    Livewire::test(TripHealthWidget::class)->assertSee('more than one open trip')->assertSee('Release truck…')->assertSee($next->trip_number)
        ->call('release', $this->trip->id, 'nope')->call('release', $this->trip->id, 'done');
    expect((bool) $this->trip->fresh()->is_active)->toBeFalse()->and($this->trip->fresh()->release_reason)->toBe('done')
        ->and(TripHealth::stacked(null)->firstWhere('truck', $this->trip->truck_id))->toBeNull();
});

it('lists open trips with no crew and none when all is fine', function () {
    $bare = Deliverylog::create(['truck_id' => null, 'logistichub_id' => $this->trip->logistichub_id, 'assigned_to' => $this->trip->assigned_to,
        'user_id' => $this->admin->id, 'trip_day' => 1, 'eta' => today(), 'departure_date' => today(), 'is_active' => true]);
    expect(TripHealth::noCrew(null)->pluck('id')->all())->toContain($bare->id);
    Livewire::test(TripHealthWidget::class)->assertSee('no crew')->assertSee('Pick crew');

    $bare->update(['is_active' => false]);
    if (TripFlow::ready()) {
        TripFlow::crew($this->trip);
    }
    expect(TripHealth::noCrew(null)->pluck('id')->all())->not->toContain($bare->id);
});

it('flags a trip crew of another hub for the hub', function () {
    if (! TripFlow::ready()) {
        $this->markTestSkipped('trip crew not set up');
    }
    $other = \App\Models\Logistichub::where('id', '!=', $this->trip->logistichub_id)->value('id');
    if (! $other) {
        $h = \App\Models\Logistichub::findOrFail($this->trip->logistichub_id)->replicate();
        $h->save();
        $other = $h->id;
    }
    $far = User::where('email', 'driver@example.com')->firstOrFail()->replicate()->fill(['email' => 'far107@example.com', 'logistichub_id' => $other, 'is_active' => true]);
    $far->save();
    TripCrew::create(['deliverylog_id' => $this->trip->id, 'user_id' => $far->id]);
    expect(collect(TripHealth::otherHub((int) $this->trip->logistichub_id))->where('kind', 'trip')->pluck('id')->all())->toContain($this->trip->id);
});

/** Part 107b/c: two trucks with stacked trips (the 500), and a person on two open trips. */
it('shows two stacked trucks without error and who is on more than one open trip', function () {
    $other = \App\Models\Truck::where('id', '!=', $this->trip->truck_id)->firstOrFail();
    $mk = fn ($truck) => Deliverylog::create(['truck_id' => $truck, 'logistichub_id' => $this->trip->logistichub_id, 'assigned_to' => $this->trip->assigned_to,
        'user_id' => $this->admin->id, 'trip_day' => 1, 'eta' => today(), 'departure_date' => today(), 'is_active' => true]);
    $mk($this->trip->truck_id);
    $a = $mk($other->id);
    $b = $mk($other->id);
    Livewire::test(TripHealthWidget::class)->assertOk()->assertSee('2 trucks have more than one open trip');

    if (TripFlow::ready()) {
        $driver = User::where('email', 'driver@example.com')->firstOrFail();
        TripFlow::setCrew($a, [$driver->id], 'other');
        TripFlow::setCrew($b, [$driver->id], 'other');
        $m = collect(TripHealth::onMany(null))->firstWhere('user', $driver->full_name);
        expect($m)->not->toBeNull()->and(count($m['trips']))->toBeGreaterThanOrEqual(2);
        Livewire::test(TripHealthWidget::class)->assertSee('on more than one open trip');
    }
});
DISPATCH_FILE_END_4

echo "▶ Clearing caches"
php artisan optimize:clear
php artisan queue:restart >/dev/null 2>&1 || true   # the worker picks up the new code

echo "▶ Running the tests"
if php artisan list --raw 2>/dev/null | grep -q "^test "; then php artisan test --filter="TripHealthPart107Test" || echo "Some tests failed — send the red text for help."; else echo "  (tests skipped: the test tools are not installed here)"; fi

echo
echo "✓ Done. Backup: $BACKUP"
