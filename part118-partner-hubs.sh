#!/usr/bin/env bash
#
# Dispatch System — Part 118: Partner hubs page
# Only the files changed in this step; the rest of your project is left as it is.
#
#   cd /var/www/vhosts/icargoxpress.net/wmsv2.icargoxpress.net   (or your project folder)
#   bash part118-partner-hubs.sh

set -euo pipefail
[ -f artisan ] || { echo "Run this from inside your DispatchSystem project folder (the one with 'artisan')."; exit 1; }

STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP="../DispatchSystem-backup-$STAMP.tar.gz"
echo "▶ Backing up the project to $BACKUP"
tar -czf "$BACKUP" --exclude=vendor --exclude=node_modules --exclude=storage/logs .

echo "▶ Writing 4 files"

# ---------------------------------------------------------------- app/Filament/Pages/PartnerHubs.php
mkdir -p 'app/Filament/Pages'
cat > 'app/Filament/Pages/PartnerHubs.php' <<'DISPATCH_FILE_END_0'
<?php

namespace App\Filament\Pages;

use App\Filament\Shared\Trips\TripActions;
use App\Models\Deliverylog;
use App\Models\Logistichub;
use App\Support\Hubs\PartnerHubBoard;
use App\Support\TripFlow;
use BackedEnum;
use Filament\Actions\Action;
use Filament\Actions\ActionGroup;
use Filament\Forms\Components\DatePicker;
use Filament\Forms\Components\Select;
use Filament\Forms\Components\TextInput;
use Filament\Notifications\Notification;
use Filament\Pages\Page;
use Filament\Support\Icons\Heroicon;
use Filament\Tables\Columns\TextColumn;
use Filament\Tables\Concerns\InteractsWithTable;
use Filament\Tables\Contracts\HasTable;
use Filament\Tables\Enums\RecordActionsPosition;
use Filament\Tables\Filters\SelectFilter;
use Filament\Tables\Table;
use Illuminate\Support\Facades\Auth;
use Illuminate\Support\Facades\Schema;
use Livewire\Attributes\Url;
use UnitEnum;

/**
 * Part 118 (board 147): Admin › Partner hubs. One place to watch and help each partner hub:
 * the hub list on the left, the chosen hub on the right (Trips · Trucks · Crew · Boxes waiting · Activity).
 * A separate page: the existing Admin pages are not changed. Actions are the same ones the lists use,
 * with a heading that names the partner hub; what the office does is marked "for <hub>" in Activity.
 */
class PartnerHubs extends Page implements HasTable
{
    use InteractsWithTable;

    protected string $view = 'filament.hubs.partner-hubs';

    protected static string|BackedEnum|null $navigationIcon = Heroicon::OutlinedBuildingStorefront;

    protected static ?string $navigationLabel = 'Partner hubs';

    protected static ?string $title = 'Partner hubs';

    protected static ?string $slug = 'partner-hubs';

    protected static ?int $navigationSort = 3;

    #[Url(as: 'hub')]
    public ?int $hubId = null;

    #[Url]
    public string $tab = 'trips';

    public string $find = '';

    public bool $favOnly = false;

    public const TABS = ['trips' => 'Trips', 'trucks' => 'Trucks', 'crew' => 'Crew', 'boxes' => 'Boxes waiting', 'activity' => 'Activity'];

    public static function canAccess(): bool
    {
        $u = Auth::user();

        return $u && ($u->is_admin || $u->hasRole('super_admin'));
    }

    public function mount(): void
    {
        $hubs = PartnerHubBoard::hubs();
        if (! $this->hubId || ! $hubs->contains('id', $this->hubId)) {
            $fav = PartnerHubBoard::favs(Auth::id());
            $this->hubId = $hubs->first(fn ($h) => in_array((int) $h->id, $fav, true))?->id ?? $hubs->first()?->id;
        }
        if (! isset(self::TABS[$this->tab])) {
            $this->tab = 'trips';
        }
    }

    public function pick(int $id): void
    {
        $this->hubId = $id;
        $this->resetTable();
    }

    public function setTab(string $tab): void
    {
        $this->tab = isset(self::TABS[$tab]) ? $tab : 'trips';
    }

    public function fav(int $id): void
    {
        PartnerHubBoard::toggleFav((int) Auth::id(), $id);
    }

    public function hub(): ?Logistichub
    {
        return $this->hubId ? Logistichub::find($this->hubId) : null;
    }

    protected function hubName(): string
    {
        return (string) ($this->hub()?->hub_name ?? 'the partner hub');
    }

    /** "You are changing Bayeta Hub's trip B-0412" (+ who of the partner is signed in now). */
    protected function changing(Deliverylog $t, string $what): string
    {
        return 'You are changing '.$this->hubName().'’s trip '.$t->trip_number.' · '.$what;
    }

    protected function crossWarning(): ?string
    {
        $on = $this->hubId ? PartnerHubBoard::online($this->hubId) : [];

        return $on ? '👤 '.implode(', ', array_slice($on, 0, 3)).' of '.$this->hubName().' '.(count($on) === 1 ? 'is' : 'are').' signed in now · changes may cross. ' : null;
    }

    public function table(Table $table): Table
    {
        return $table
            ->query(fn () => Deliverylog::query()->where('logistichub_id', $this->hubId ?? 0)->with('truck:id,plate_no'))
            ->defaultSort('id', 'desc')
            ->paginated([10, 25, 50])
            ->defaultPaginationPageOption(10)
            ->emptyStateHeading('No trips here')
            ->columns([
                TextColumn::make('trip_number')->label('Trip')->weight('bold')->searchable(),
                TextColumn::make('truck.plate_no')->label('Truck')->placeholder('—')
                    ->description(fn (Deliverylog $r) => $r->departure_date ? 'Leaves '.\Illuminate\Support\Carbon::parse($r->departure_date)->format('M j') : null),
                TextColumn::make('trip_crew')->label('Crew')->placeholder('—')->wrap()
                    ->getStateUsing(fn (Deliverylog $r) => TripFlow::ready() ? TripFlow::crew($r)->map(fn ($c) => $c->user?->full_name)->filter()->join(', ') : null),
                TripActions::stageColumn(),
                TextColumn::make('boxes')->label('Boxes')->alignEnd()
                    ->getStateUsing(fn (Deliverylog $r) => \App\Models\Tripinvoice::where(fn ($q) => $q->where('deliveryloghub_id', $r->id)->orWhere('deliverylog_id', $r->id))->count()),
            ])
            ->recordUrl(fn (Deliverylog $r) => rescue(fn () => Trip::getUrl(['trip' => $r->id]), null, false))
            ->filters([
                SelectFilter::make('show')->label('Show')->default('open')
                    ->options(['open' => 'Open trips', 'week' => 'Open + closed this week', 'all' => 'All'])
                    ->query(fn ($query, array $data) => match ($data['value'] ?? 'open') {
                        'week' => $query->where(fn ($q) => $q->where('is_active', true)->orWhere('updated_at', '>=', now()->subDays(7))),
                        'all' => $query,
                        default => $query->where('is_active', true),
                    }),
            ])
            ->recordActions([
                ActionGroup::make([
                    Action::make('openTrip')->label('Open trip')->icon(Heroicon::ArrowTopRightOnSquare)
                        ->url(fn (Deliverylog $r) => rescue(fn () => Trip::getUrl(['trip' => $r->id]), null, false)),
                    $this->editAction(),
                    TripActions::crew()
                        ->modalHeading(fn (Deliverylog $record) => $this->changing($record, 'crew'))
                        ->modalDescription(fn () => $this->crossWarning().'Copied from the truck team. Change it for this trip only: the truck team stays the same.'),
                    TripActions::markLeft(),
                    TripActions::release()
                        ->modalHeading(fn (Deliverylog $record) => $this->changing($record, 'release the truck?'))
                        ->modalDescription(fn () => $this->crossWarning()),
                    TripActions::deleteEmpty()
                        ->modalHeading(fn (Deliverylog $record) => $this->changing($record, 'delete it?'))
                        ->modalDescription(fn (Deliverylog $record) => $this->crossWarning().'It has no boxes, no crew took it and no status was sent.'),
                ]),
            ], position: RecordActionsPosition::AfterColumns);
    }

    /** Edit truck and dates (the Admin edit page only opens the office's own trips). */
    protected function editAction(): Action
    {
        return Action::make('editPartnerTrip')
            ->label('Edit truck and dates')
            ->icon(Heroicon::PencilSquare)
            ->hidden(fn (Deliverylog $record) => (bool) $record->is_lock || ! $record->is_active)
            ->modalHeading(fn (Deliverylog $record) => $this->changing($record, 'truck and dates'))
            ->modalDescription(fn () => $this->crossWarning())
            ->fillForm(fn (Deliverylog $record) => ['truck_id' => $record->truck_id, 'departure_date' => $record->departure_date, 'eta' => $record->eta, 'trip_day' => $record->trip_day ?: 1])
            ->schema(fn (Deliverylog $record) => $this->tripFields($record->id))
            ->modalSubmitActionLabel('Save')
            ->action(function (Deliverylog $record, array $data): void {
                $record->update(['truck_id' => $data['truck_id'] ?: null, 'departure_date' => $data['departure_date'], 'eta' => $data['eta'], 'trip_day' => (int) $data['trip_day']]);
                Notification::make()->title('Trip '.$record->trip_number.' saved')->success()->send();
            });
    }

    protected function tripFields(?int $tripId = null): array
    {
        return [
            Select::make('truck_id')->label('Truck')->options(fn () => TripFlow::truckOptions($this->hubId, $tripId))->searchable()->required(),
            DatePicker::make('departure_date')->label('Leaves')->native(false)->closeOnDateSelection()->required(),
            DatePicker::make('eta')->label('ETA')->native(false)->closeOnDateSelection()->required(),
            TextInput::make('trip_day')->label('Trip days')->numeric()->minValue(1)->maxValue(9)->required(),
        ];
    }

    /** + New trip for <hub>: the partner's own trip (direct to its customers), made by the office. */
    public function newTripAction(): Action
    {
        return Action::make('newTrip')
            ->label(fn () => '+ New trip for '.$this->hubName())
            ->color('primary')
            ->visible(fn () => (bool) $this->hub())
            ->modalHeading(fn () => 'New trip for '.$this->hubName())
            ->modalDescription(fn () => $this->crossWarning().'It goes direct to the hub’s customers. Activity shows it as made by the office for '.$this->hubName().'.')
            ->fillForm(['departure_date' => today()->toDateString(), 'eta' => today()->addDay()->toDateString(), 'trip_day' => 1])
            ->schema(fn () => $this->tripFields())
            ->modalSubmitActionLabel('Create trip')
            ->action(function (array $data): void {
                $hub = $this->hub();
                if (! $hub) {
                    return;
                }
                $trip = Deliverylog::create([
                    // the number of the partner hub, not of the office account
                    'trip_number' => $hub->hub_code.$hub->nextTripNumber(),
                    'truck_id' => $data['truck_id'], 'trip_day' => (int) $data['trip_day'], 'eta' => $data['eta'], 'departure_date' => $data['departure_date'],
                    'assigned_to' => $hub->id, 'logistichub_id' => $hub->id, 'user_id' => Auth::id(),
                ] + (Schema::hasColumn('deliverylogs', 'made_by') ? ['made_by' => 'manual'] : []));
                $this->tab = 'trips';
                $this->resetTable();
                Notification::make()->title('Trip '.$trip->trip_number.' created for '.$hub->hub_name)->success()->send();
            });
    }

    protected function getViewData(): array
    {
        $hubs = PartnerHubBoard::hubs();
        $rows = PartnerHubBoard::rows($hubs);
        $favs = PartnerHubBoard::favs(Auth::id());
        $find = mb_strtolower(trim($this->find));
        $shown = collect($rows)->filter(fn ($r) => ($find === '' || str_contains(mb_strtolower($r['name']), $find))
            && (! $this->favOnly || in_array($r['id'], $favs, true)));
        $hub = $this->hub();
        $id = (int) $this->hubId;

        return [
            'favs' => $favs,
            'starred' => $shown->filter(fn ($r) => in_array($r['id'], $favs, true))->values(),
            'groups' => collect(PartnerHubBoard::GROUPS)->map(fn ($label, $g) => $shown->filter(fn ($r) => $r['group'] === $g && ! in_array($r['id'], $favs, true))->values())->filter->isNotEmpty(),
            'hub' => $hub,
            'row' => $rows[$id] ?? null,
            'today' => $hub ? PartnerHubBoard::today($id) : null,
            'online' => $hub ? PartnerHubBoard::online($id) : [],
            'trucks' => $hub && $this->tab === 'trucks' ? PartnerHubBoard::trucks($id) : [],
            'crew' => $hub && $this->tab === 'crew' ? PartnerHubBoard::crew($id) : [],
            'waiting' => $hub && $this->tab === 'boxes' ? PartnerHubBoard::waiting($id) : ['total' => 0, 'rows' => []],
            'activity' => $hub && $this->tab === 'activity' ? PartnerHubBoard::activity($id) : collect(),
            'activityUrl' => rescue(fn () => ActivityLogs::canAccess() ? ActivityLogs::getUrl().'?'.http_build_query(['tableFilters' => ['hub' => ['value' => $id]]]) : null, null, false),
        ];
    }
}
DISPATCH_FILE_END_0

# ---------------------------------------------------------------- app/Support/Hubs/PartnerHubBoard.php
mkdir -p 'app/Support/Hubs'
cat > 'app/Support/Hubs/PartnerHubBoard.php' <<'DISPATCH_FILE_END_1'
<?php

namespace App\Support\Hubs;

use App\Models\Activity\ActivityLog;
use App\Models\Deliverylog;
use App\Models\Logistichub;
use App\Models\TripCrew;
use App\Models\Truck;
use App\Models\Truckcrew;
use App\Models\User;
use App\Support\Activity\Activity;
use App\Support\HubBoxes;
use App\Support\Shipping\Islands;
use App\Support\TripFlow;
use App\Support\Trips\TripHealth;
use Illuminate\Support\Collection;
use Illuminate\Support\Facades\Cache;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schema;

/**
 * Part 118 (board 147): the numbers behind Admin › Partner hubs. Reads only; it changes nothing.
 */
class PartnerHubBoard
{
    public const BUCKETS = ['planned' => 'Planned', 'loading' => 'Loading', 'road' => 'Road', 'back' => 'Back'];

    /** Trip step → the four columns of the board. */
    protected const STAGE_BUCKET = ['waiting' => 'planned', 'planned' => 'planned', 'loading' => 'loading', 'ready' => 'loading', 'road' => 'road', 'back' => 'back'];

    public const GROUPS = ['truck' => 'By truck', 'sea' => 'By sea', 'pickup' => 'Partner picks up'];

    /** Partner hubs: is_company (the partner hub panel), or a hub whose own truck picks up at our warehouse. */
    public static function hubs(): Collection
    {
        return Logistichub::query()->where('is_active', true)
            ->where(fn ($q) => $q->where('is_company', true)
                ->when(Schema::hasColumn('logistichubs', 'partner_pickup'), fn ($q) => $q->orWhere('partner_pickup', true)))
            ->orderBy('hub_name')->get();
    }

    /** @return array<int, array<string, mixed>> one row per hub for the left list */
    public static function rows(Collection $hubs): array
    {
        $ids = $hubs->pluck('id')->all();
        $open = Deliverylog::query()->where('is_active', true)->whereIn('logistichub_id', $ids ?: [0])->get()->groupBy('logistichub_id');
        $rows = [];
        foreach ($hubs as $h) {
            $c = array_fill_keys(array_keys(self::BUCKETS), 0);
            foreach ($open[$h->id] ?? [] as $t) {
                $b = self::STAGE_BUCKET[TripFlow::ready() ? TripFlow::stage($t) : 'planned'] ?? null;
                if ($b) {
                    $c[$b]++;
                }
            }
            $island = rescue(fn () => Islands::ISLANDS[Islands::islandOf($h)] ?? null, null, false);
            if (rescue(fn () => Islands::perBox($h), false, false)) {
                $island = 'Per box';
            }
            $rows[$h->id] = [
                'id' => $h->id, 'name' => $h->hub_name, 'group' => static::group($h), 'island' => $island,
                'counts' => $c, 'problems' => static::problems($h->id),
                'line' => $c['road'] ? $c['road'].' on the road' : ($c['planned'] + $c['loading'] ? ($c['planned'] + $c['loading']).' getting ready' : 'nothing open'),
            ];
        }

        return $rows;
    }

    public static function group(Logistichub $h): string
    {
        if (rescue(fn () => Islands::pickup($h), false, false)) {
            return 'pickup';
        }

        return rescue(fn () => Islands::bySea($h), false, false) ? 'sea' : 'truck';
    }

    /** Problems of the Delivery trips warnings (Part 107), counted per hub, kept one minute. */
    public static function problems(int $hub): int
    {
        return (int) Cache::remember('partnerhubs.problems.'.$hub, 60, fn () => rescue(fn () => TripHealth::stacked($hub)->count() + TripHealth::noCrew($hub)->count()
            + count(TripHealth::otherHub($hub)) + count(TripHealth::onMany($hub)), 0, false));
    }

    /** Today at the hub: boxes and people. */
    public static function today(int $hub): array
    {
        $b = rescue(fn () => HubBoxes::forHub($hub), null, false);

        return [
            'waiting' => (int) ($b->boxes_waiting ?? 0), 'loading' => (int) ($b->boxes_loading ?? 0), 'out' => (int) ($b->boxes_out ?? 0),
            'delivered' => (int) ($b->boxes_today ?? 0), 'failed' => (int) ($b->failed_today ?? 0),
            'trucks' => Truck::where('logistichub_id', $hub)->where('is_active', true)->count(),
            'crew' => User::where('logistichub_id', $hub)->where('is_active', true)->where('is_crew', true)->count(),
        ];
    }

    /** People of the hub signed in during the last 10 minutes (partner panel open), names only. */
    public static function online(int $hub): array
    {
        if (config('session.driver') !== 'database' || ! Schema::hasTable('sessions')) {
            return [];
        }
        $ids = DB::table('sessions')->whereNotNull('user_id')->where('last_activity', '>=', now()->subMinutes(10)->getTimestamp())->distinct()->pluck('user_id');

        return User::whereIn('id', $ids)->where('logistichub_id', $hub)->get()->map(fn (User $u) => $u->first_name ?: $u->full_name)->filter()->values()->all();
    }

    public static function trucks(int $hub): array
    {
        $trucks = Truck::where('logistichub_id', $hub)->orderByDesc('is_active')->orderBy('plate_no')->get();
        $team = Truckcrew::with('member:id,first_name,last_name')->whereIn('truck_id', $trucks->pluck('id')->all() ?: [0])->get()->groupBy('truck_id');
        $open = Deliverylog::where('is_active', true)->whereIn('truck_id', $trucks->pluck('id')->all() ?: [0])->orderBy('id')->get()->groupBy('truck_id');

        return $trucks->map(fn (Truck $t) => [
            'id' => $t->id, 'plate' => $t->plate_no, 'active' => (bool) $t->is_active,
            'space' => rescue(fn () => \App\Support\TruckSpace::show(\App\Support\TruckSpace::capacity($t)), (string) ($t->capacity ?? ''), false),
            'team' => ($team[$t->id] ?? collect())->map(fn ($c) => $c->member?->full_name)->filter()->join(', '),
            'trips' => ($open[$t->id] ?? collect())->pluck('trip_number')->join(', '),
        ])->all();
    }

    public static function crew(int $hub): array
    {
        $people = User::with('workposition')->where('logistichub_id', $hub)->where('is_crew', true)->orderByDesc('is_active')->orderBy('first_name')->get();
        $on = TripFlow::ready() ? TripCrew::query()->join('deliverylogs', 'deliverylogs.id', '=', 'trip_crews.deliverylog_id')
            ->where('deliverylogs.is_active', true)->whereIn('trip_crews.user_id', $people->pluck('id')->all() ?: [0])
            ->get(['trip_crews.user_id', 'deliverylogs.trip_number'])->groupBy('user_id') : collect();

        return $people->map(fn (User $u) => [
            'name' => $u->full_name, 'position' => $u->workposition?->position_description, 'active' => (bool) $u->is_active,
            'trips' => ($on[$u->id] ?? collect())->pluck('trip_number')->join(', '),
        ])->all();
    }

    /** Boxes at the partner hub, not on one of its trips yet (same as its Assign invoice list). */
    public static function waiting(int $hub, int $limit = 100): array
    {
        $q = \App\Models\Tripinvoice::query()->with('invdata:id,invoice,receiver_city,receiver_province')
            ->where('logistichub_id', $hub)->where('is_loaded', true)->where('hub_assigned', false)
            ->where(fn ($q) => $q->whereNull('is_delivered')->orWhere('is_delivered', false));

        return ['total' => (clone $q)->count(), 'rows' => $q->oldest('id')->limit($limit)->get()->map(fn ($r) => [
            'code' => $r->invdata?->invoice, 'place' => trim(collect([$r->invdata?->receiver_city, $r->invdata?->receiver_province])->filter()->join(', ')),
            'days' => $r->created_at ? (int) $r->created_at->diffInDays(now()) : null,
        ])->all()];
    }

    public static function activity(int $hub, int $limit = 30): Collection
    {
        if (! Activity::ready()) {
            return collect();
        }

        return ActivityLog::query()->where(fn ($q) => $q->where('hub_id', $hub)->orWhere(fn ($q) => $q->whereNull('hub_id')->where('user_hub_id', $hub)))
            ->latest('id')->limit($limit)->get();
    }

    /** Favourites of one office person. */
    public static function favs(?int $user): array
    {
        $v = $user ? \App\Models\AppSetting::get('partner_hubs.fav.'.$user) : null;
        $a = is_array($v) ? $v : (json_decode((string) $v, true) ?: []);

        return array_values(array_map('intval', $a));
    }

    public static function toggleFav(int $user, int $hub): array
    {
        $f = static::favs($user);
        $f = in_array($hub, $f, true) ? array_values(array_diff($f, [$hub])) : [...$f, $hub];
        \App\Models\AppSetting::put('partner_hubs.fav.'.$user, json_encode($f));

        return $f;
    }
}
DISPATCH_FILE_END_1

# ---------------------------------------------------------------- resources/views/filament/hubs/partner-hubs.blade.php
mkdir -p 'resources/views/filament/hubs'
cat > 'resources/views/filament/hubs/partner-hubs.blade.php' <<'DISPATCH_FILE_END_2'
<x-filament-panels::page>
    {{-- Part 118 (board 147): Admin › Partner hubs --}}
    @php
        $chip = fn ($n, $label, $color) => '<span style="display:inline-flex;gap:4px;align-items:baseline;font-size:12px;color:#5b6b78">'.e($label).' <b style="font-size:14px;color:'.($n ? $color : '#9aa7b2').'">'.(int) $n.'</b></span>';
        $colors = ['planned' => '#2563eb', 'loading' => '#d97706', 'road' => '#15803d', 'back' => '#b45309'];
        $card = 'background:#fff;border-radius:14px;box-shadow:0 0 0 1px #dde3e8';
    @endphp
    <style>
        .ph-wrap { display: grid; grid-template-columns: 340px 1fr; gap: 18px; align-items: start }
        @media (max-width: 1000px) { .ph-wrap { grid-template-columns: 1fr } }
        .ph-hub { display: block; width: 100%; text-align: left; padding: 10px 12px; border-radius: 12px; border: 0; background: transparent; cursor: pointer }
        .ph-hub:hover { background: #f3f6f8 }
        .ph-hub.on { background: #e8f0fe; box-shadow: inset 3px 0 0 #2563eb }
        .ph-tab { padding: 8px 14px; border-radius: 999px; border: 0; cursor: pointer; font-weight: 700; font-size: 14px; background: transparent; color: #5b6b78 }
        .ph-tab.on { background: #0e2433; color: #fff }
        .ph-t { width: 100%; border-collapse: collapse; font-size: 14px }
        .ph-t th { text-align: left; font-size: 12px; color: #5b6b78; padding: 8px 10px; border-bottom: 1px solid #dde3e8 }
        .ph-t td { padding: 9px 10px; border-bottom: 1px solid #eef1f4; vertical-align: top }
        .dark .ph-hub:hover { background: rgba(255,255,255,.05) } .dark .ph-hub.on { background: rgba(37,99,235,.2) }
    </style>

    <div class="ph-wrap">
        {{-- left: the hubs --}}
        <div style="{{ $card }};padding:12px;display:flex;flex-direction:column;gap:8px" class="dark:!bg-gray-900">
            <input type="search" wire:model.live.debounce.300ms="find" placeholder="🔍 Search a hub…"
                   style="width:100%;padding:9px 12px;border-radius:10px;border:1px solid #dde3e8;font-size:14px;background:transparent">
            <label style="display:flex;gap:6px;align-items:center;font-size:13px;color:#5b6b78;padding:0 4px">
                <input type="checkbox" wire:model.live="favOnly"> ⭐ Favorites only
            </label>

            @php
                $sections = collect();
                if ($starred->isNotEmpty()) { $sections->put('⭐ Favorites', $starred); }
                foreach ($groups as $g => $list) { $sections->put(\App\Support\Hubs\PartnerHubBoard::GROUPS[$g], $list); }
            @endphp
            @forelse ($sections as $title => $list)
                <div style="font-size:12px;font-weight:800;color:#5b6b78;padding:6px 4px 0">{{ $title }}</div>
                @foreach ($list as $r)
                    <div wire:key="hub-{{ $r['id'] }}" style="position:relative">
                        <button type="button" wire:click="pick({{ $r['id'] }})" class="ph-hub {{ (int) $this->hubId === $r['id'] ? 'on' : '' }}">
                            <div style="display:flex;gap:8px;align-items:center;padding-right:28px">
                                <b style="font-size:15px">{{ $r['name'] }}</b>
                                @if ($r['problems'])
                                    <span style="margin-left:auto;font-size:12px;font-weight:800;color:#c0392b">{{ $r['problems'] }} ⚠</span>
                                @endif
                            </div>
                            <div style="font-size:12.5px;color:#5b6b78;margin:2px 0 6px">{{ $r['island'] ? $r['island'].' · ' : '' }}{{ $r['line'] }}</div>
                            <div style="display:flex;gap:12px;flex-wrap:wrap">
                                @foreach (\App\Support\Hubs\PartnerHubBoard::BUCKETS as $k => $label)
                                    {!! $chip($r['counts'][$k], $label, $colors[$k]) !!}
                                @endforeach
                            </div>
                        </button>
                        <button type="button" wire:click="fav({{ $r['id'] }})" title="Favorite"
                                style="position:absolute;top:8px;right:8px;border:0;background:transparent;cursor:pointer;font-size:16px;opacity:{{ in_array($r['id'], $favs, true) ? 1 : .35 }}">⭐</button>
                    </div>
                @endforeach
            @empty
                <p style="font-size:14px;color:#5b6b78;padding:8px 4px">No partner hub found. A partner hub is a hub with its own panel (Logistic hubs › Is company) or one whose truck picks up at our warehouse.</p>
            @endforelse
        </div>

        {{-- right: the chosen hub --}}
        <div style="display:flex;flex-direction:column;gap:14px;min-width:0">
            @if ($hub)
                <div style="{{ $card }};padding:16px 18px;display:flex;flex-direction:column;gap:10px" class="dark:!bg-gray-900">
                    <div style="display:flex;gap:12px;align-items:center;flex-wrap:wrap">
                        <span style="font-size:20px">{{ ($row['problems'] ?? 0) ? '🔴' : '🟢' }}</span>
                        <b style="font-size:20px">{{ $hub->hub_name }}</b>
                        <span style="font-size:13.5px;color:#5b6b78">
                            {{ $row['island'] ?? '' }}{{ isset($row) ? ' · '.\App\Support\Hubs\PartnerHubBoard::GROUPS[$row['group']] : '' }}
                            · {{ $today['trucks'] }} {{ str('truck')->plural($today['trucks']) }} · {{ $today['crew'] }} crew
                            · what you do here is marked “for {{ $hub->hub_name }}”
                        </span>
                        <span style="margin-left:auto">{{ $this->newTripAction }}</span>
                    </div>
                    <div style="display:flex;gap:18px;flex-wrap:wrap;align-items:baseline;font-size:14px">
                        <b style="font-size:13px;color:#5b6b78">Today:</b>
                        @foreach (\App\Support\Hubs\PartnerHubBoard::BUCKETS as $k => $label)
                            {!! $chip($row['counts'][$k] ?? 0, $k === 'road' ? 'On the road' : $label, $colors[$k]) !!}
                        @endforeach
                        <span>📦 <b>{{ $today['waiting'] }}</b> waiting</span>
                        <span><b>{{ $today['out'] }}</b> out</span>
                        <span style="color:#15803d"><b>{{ $today['delivered'] }}</b> delivered</span>
                        <span style="color:{{ $today['failed'] ? '#c0392b' : 'inherit' }}"><b>{{ $today['failed'] }}</b> failed</span>
                    </div>
                    @if ($online)
                        <div style="padding:8px 12px;border-radius:10px;background:#fff4c6;color:#7a5a00;font-size:13.5px">
                            👤 {{ implode(', ', array_slice($online, 0, 4)) }} of {{ $hub->hub_name }} {{ count($online) === 1 ? 'is' : 'are' }} signed in now · changes may cross
                        </div>
                    @endif
                </div>

                <div style="display:flex;gap:6px;flex-wrap:wrap">
                    @foreach (\App\Filament\Pages\PartnerHubs::TABS as $k => $label)
                        <button type="button" wire:click="setTab('{{ $k }}')" class="ph-tab {{ $this->tab === $k ? 'on' : '' }}">{{ $label }}</button>
                    @endforeach
                </div>

                @if ($this->tab === 'trips')
                    {{ $this->table }}
                @elseif ($this->tab === 'trucks')
                    <div style="{{ $card }};overflow:auto" class="dark:!bg-gray-900">
                        <table class="ph-t">
                            <tr><th>Truck</th><th>Space</th><th>Team</th><th>Open trips</th><th></th></tr>
                            @forelse ($trucks as $t)
                                <tr style="opacity:{{ $t['active'] ? 1 : .5 }}">
                                    <td><b>{{ $t['plate'] }}</b>{{ $t['active'] ? '' : ' · inactive' }}</td>
                                    <td>{{ $t['space'] === '∞' ? '∞ No limit' : $t['space'] }}</td>
                                    <td>{{ $t['team'] ?: '— no team' }}</td>
                                    <td>{{ $t['trips'] ?: '—' }}</td>
                                    <td style="text-align:right"><a href="{{ \App\Filament\Pages\TruckProfile::getUrl(['truck' => $t['id']]) }}" style="color:#2563eb;font-weight:700">Open</a></td>
                                </tr>
                            @empty
                                <tr><td colspan="5" style="color:#5b6b78">No trucks for this hub.</td></tr>
                            @endforelse
                        </table>
                    </div>
                @elseif ($this->tab === 'crew')
                    <div style="{{ $card }};overflow:auto" class="dark:!bg-gray-900">
                        <table class="ph-t">
                            <tr><th>Name</th><th>Position</th><th>On open trips</th></tr>
                            @forelse ($crew as $c)
                                <tr style="opacity:{{ $c['active'] ? 1 : .5 }}">
                                    <td><b>{{ $c['name'] }}</b>{{ $c['active'] ? '' : ' · inactive' }}</td>
                                    <td>{{ $c['position'] ?: '—' }}</td>
                                    <td>{{ $c['trips'] ?: '—' }}@if (substr_count((string) $c['trips'], ',') >= 1) <span style="color:#c0392b;font-weight:700"> · on many trips</span>@endif</td>
                                </tr>
                            @empty
                                <tr><td colspan="3" style="color:#5b6b78">No crew for this hub.</td></tr>
                            @endforelse
                        </table>
                    </div>
                @elseif ($this->tab === 'boxes')
                    <div style="{{ $card }};overflow:auto" class="dark:!bg-gray-900">
                        <div style="padding:10px 12px;font-size:13.5px;color:#5b6b78">At the hub, not on one of its trips yet: <b>{{ $waiting['total'] }}</b>{{ $waiting['total'] > count($waiting['rows']) ? ' · oldest '.count($waiting['rows']).' shown' : '' }}</div>
                        <table class="ph-t">
                            <tr><th>Box</th><th>Place</th><th>Days waiting</th></tr>
                            @forelse ($waiting['rows'] as $b)
                                <tr>
                                    <td><b>{{ $b['code'] }}</b></td>
                                    <td>{{ $b['place'] ?: '—' }}</td>
                                    <td style="color:{{ ($b['days'] ?? 0) >= 7 ? '#c0392b' : 'inherit' }}">{{ $b['days'] ?? '—' }}</td>
                                </tr>
                            @empty
                                <tr><td colspan="3" style="color:#5b6b78">No boxes waiting.</td></tr>
                            @endforelse
                        </table>
                    </div>
                @else
                    <div style="{{ $card }};overflow:auto" class="dark:!bg-gray-900">
                        <div style="padding:10px 12px;font-size:13.5px;color:#5b6b78;display:flex;gap:10px">
                            Last 30 lines for this hub · read only
                            @if ($activityUrl)<a href="{{ $activityUrl }}" style="margin-left:auto;color:#2563eb;font-weight:700">Open all in Activity</a>@endif
                        </div>
                        <table class="ph-t">
                            <tr><th>When</th><th>Who</th><th>What changed</th></tr>
                            @forelse ($activity as $a)
                                <tr>
                                    <td style="white-space:nowrap">{{ $a->created_at?->format('M j, g:i A') }}</td>
                                    <td>{{ $a->who() }}@if ($a->hub_id && $a->user_hub_id && (int) $a->hub_id !== (int) $a->user_hub_id)<span style="color:#b45309"> · for {{ $hub->hub_name }}</span>@endif</td>
                                    <td>{{ $a->whatChanged() }}</td>
                                </tr>
                            @empty
                                <tr><td colspan="3" style="color:#5b6b78">Nothing written down yet.</td></tr>
                            @endforelse
                        </table>
                    </div>
                @endif
            @else
                <div style="{{ $card }};padding:18px;color:#5b6b78" class="dark:!bg-gray-900">Pick a hub on the left.</div>
            @endif
        </div>
    </div>
</x-filament-panels::page>
DISPATCH_FILE_END_2

# ---------------------------------------------------------------- tests/Feature/PartnerHubsPart118Test.php
mkdir -p 'tests/Feature'
cat > 'tests/Feature/PartnerHubsPart118Test.php' <<'DISPATCH_FILE_END_3'
<?php

use App\Filament\Pages\PartnerHubs;
use App\Models\Deliverylog;
use App\Models\Logistichub;
use App\Models\Truck;
use App\Models\User;
use App\Support\Activity\Activity;
use App\Support\Hubs\PartnerHubBoard;
use Database\Seeders\DemoSeeder;
use Filament\Facades\Filament;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Livewire\Livewire;

uses(RefreshDatabase::class);

/** Part 118 (board 147): Admin › Partner hubs, a separate page to watch and help each partner hub. */
beforeEach(function () {
    $this->seed(DemoSeeder::class);
    Activity::forget();
    $this->admin = User::where('email', 'admin@example.com')->firstOrFail();
    $this->actingAs($this->admin);
    Filament::setCurrentPanel(Filament::getPanel('admin'));
    $this->partner = Logistichub::where('is_company', true)->firstOrFail();
    $this->main = Logistichub::where('is_company', false)->firstOrFail();
});

it('lists partner hubs only and opens every tab', function () {
    $ids = PartnerHubBoard::hubs()->pluck('id')->all();
    expect($ids)->toContain($this->partner->id)->not->toContain($this->main->id);

    $page = Livewire::test(PartnerHubs::class)->assertOk()->assertSee($this->partner->hub_name)->assertSet('hubId', $this->partner->id);
    foreach (array_keys(PartnerHubs::TABS) as $tab) {
        $page->call('setTab', $tab)->assertOk()->assertSet('tab', $tab);
    }
});

it('creates a trip for the partner hub with the hub number, and marks a favorite', function () {
    $truck = Truck::firstOrFail()->replicate();
    $truck->forceFill(['plate_no' => 'PHB 118', 'registration_no' => 'REG-118', 'logistichub_id' => $this->partner->id, 'is_active' => 1, 'is_assigned' => 0])->save();

    Livewire::test(PartnerHubs::class)->call('pick', $this->partner->id)
        ->callAction('newTrip', data: ['truck_id' => $truck->id, 'departure_date' => today()->toDateString(), 'eta' => today()->addDay()->toDateString(), 'trip_day' => 1])
        ->assertHasNoActionErrors();

    $trip = Deliverylog::where('logistichub_id', $this->partner->id)->latest('id')->firstOrFail();
    expect($trip->trip_number)->toStartWith($this->partner->hub_code)
        ->and((int) $trip->truck_id)->toBe($truck->id)
        ->and((int) $trip->assigned_to)->toBe($this->partner->id);

    $row = PartnerHubBoard::rows(collect([$this->partner]))[$this->partner->id];
    expect(array_sum($row['counts']))->toBeGreaterThanOrEqual(1);

    Livewire::test(PartnerHubs::class)->call('fav', $this->partner->id);
    \App\Models\AppSetting::forgetMemo();
    expect(PartnerHubBoard::favs($this->admin->id))->toContain($this->partner->id);
});
DISPATCH_FILE_END_3

echo "▶ Clearing caches"
php artisan optimize:clear
php artisan queue:restart >/dev/null 2>&1 || true   # the worker picks up the new code

echo "▶ Running the tests"
if php artisan list --raw 2>/dev/null | grep -q "^test "; then php artisan test --filter="PartnerHubsPart118Test|ActivityPart115Test|TripBulkDeletePart117Test|TripListTest" || echo "Some tests failed — send the red text for help."; else echo "  (tests skipped: the test tools are not installed here)"; fi

echo
echo "✓ Done. Backup: $BACKUP"
