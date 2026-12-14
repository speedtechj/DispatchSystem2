#!/usr/bin/env bash
#
# Dispatch System — Part 91b · route when a trip becomes Direct
# Only the files changed in this step; the rest of your project is left as it is.
#
#   cd /var/www/vhosts/icargoxpress.net/wmsv2.icargoxpress.net   (or your project folder)
#   bash part91b-going-to-route.sh

set -euo pipefail
[ -f artisan ] || { echo "Run this from inside your DispatchSystem project folder (the one with 'artisan')."; exit 1; }

STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP="../DispatchSystem-backup-$STAMP.tar.gz"
echo "▶ Backing up the project to $BACKUP"
tar -czf "$BACKUP" --exclude=vendor --exclude=node_modules --exclude=storage/logs .

echo "▶ Writing 3 files"

# ---------------------------------------------------------------- app/Filament/Shared/Trips/ConfirmsGoingTo.php
mkdir -p 'app/Filament/Shared/Trips'
cat > 'app/Filament/Shared/Trips/ConfirmsGoingTo.php' <<'DISPATCH_FILE_END_0'
<?php

namespace App\Filament\Shared\Trips;

use App\Support\Trips\GoingTo;
use Filament\Actions\Action;
use Filament\Forms\Components\TextInput;
use Illuminate\Support\Facades\Auth;
use Illuminate\Support\HtmlString;

/**
 * Part 91 (board 126): Edit trip asks before "Going To" changes (all boxes of the trip move),
 * needs a reason, and writes it down. Cancel changes nothing.
 */
trait ConfirmsGoingTo
{
    public bool $goingToOk = false;

    public ?string $goingToWhy = null;

    /** Part 91b: the route when the trip becomes Direct (null = no route). */
    public ?int $goingToRoute = null;

    protected ?int $goingToFrom = null;

    /** Call from beforeSave(): stops the save and asks first when Going To changed. */
    protected function askBeforeGoingTo(): void
    {
        $from = (int) $this->record->getOriginal('assigned_to');
        $to = (int) ($this->data['assigned_to'] ?? 0);
        $this->goingToFrom = $from;
        if (! GoingTo::ready() || $from === $to || ! $to || $this->goingToOk) {
            return;
        }
        $this->mountAction('confirmGoingTo');
        $this->halt();
    }

    /** Call from afterSave(): set the route, then write it down once the boxes moved. */
    protected function noteGoingTo(): void
    {
        $to = (int) $this->record->assigned_to;
        if ($this->goingToOk && $this->goingToFrom !== null && $this->goingToFrom !== $to) {
            // Part 91b: Direct gets the route picked (or none); a partner hub has no route
            if (\App\Support\Warehouses\Routes::tripColumn()) {
                $direct = $to === (int) $this->record->logistichub_id;
                $route = $direct && $this->goingToRoute && \App\Support\Warehouses\Routes::find($this->routeWarehouse(), $this->goingToRoute) ? $this->goingToRoute : null;
                $this->record->forceFill(['route_id' => $route])->saveQuietly();
            }
            GoingTo::record($this->record, $this->goingToFrom, $to, (string) $this->goingToWhy, Auth::user());
        }
        $this->goingToOk = false;
        $this->goingToWhy = null;
        $this->goingToRoute = null;
    }

    /** The warehouse whose routes apply (the office user's, else the trip maker's). */
    protected function routeWarehouse(): ?int
    {
        return Auth::user()?->warehouse_id ?: \App\Models\User::whereKey($this->record->user_id)->value('warehouse_id');
    }

    protected function toDirect(): bool
    {
        return (int) ($this->data['assigned_to'] ?? 0) === (int) $this->record->logistichub_id;
    }

    public function confirmGoingToAction(): Action
    {
        return Action::make('confirmGoingTo')
            ->modalHeading(fn () => 'Change where Trip '.$this->record->trip_number.' goes?')
            ->modalDescription(function () {
                $c = GoingTo::counts($this->record);
                $from = GoingTo::label($this->record, (int) $this->record->getOriginal('assigned_to'));
                $to = GoingTo::label($this->record, (int) ($this->data['assigned_to'] ?? 0));

                return new HtmlString('<b>'.e($from).'</b> → <b>'.e($to).'</b><br><span style="color:#c0392b;font-weight:700">All '.$c['boxes'].' '.str('box')->plural($c['boxes']).' of this trip move to '.e($to).'.</span>'
                    .'<br><small>'.($c['delivered'] ? $c['delivered'].' already delivered stay delivered. ' : '').'The trip number stays '.e($this->record->trip_number).'.</small>');
            })
            ->schema(fn () => array_values(array_filter([
                // Part 91b: becoming Direct → which route (same routes as New trip › Direct to customers)
                $this->toDirect() && \App\Support\Warehouses\Routes::tripColumn() && \App\Support\Warehouses\Routes::has($this->routeWarehouse())
                    ? \Filament\Forms\Components\Select::make('route')->label('Route (direct to customers)')
                        ->options(\App\Support\Warehouses\Routes::of($this->routeWarehouse())->where('is_active', true)->pluck('name', 'id'))
                        ->placeholder('No route (Direct to customers)')->helperText('Optional, like New trip › Direct to customers.')
                    : null,
                TextInput::make('why')->label('Why')->required()->maxLength(200),
            ])))
            ->modalSubmitActionLabel(fn () => 'Yes, move '.GoingTo::counts($this->record)['boxes'].' boxes')
            ->color('warning')
            ->action(function (array $data): void {
                $this->goingToOk = true;
                $this->goingToWhy = $data['why'];
                $this->goingToRoute = isset($data['route']) ? (int) $data['route'] : null;
                $this->save();
            });
    }
}
DISPATCH_FILE_END_0

# ---------------------------------------------------------------- app/Support/Trips/GoingTo.php
mkdir -p 'app/Support/Trips'
cat > 'app/Support/Trips/GoingTo.php' <<'DISPATCH_FILE_END_1'
<?php

namespace App\Support\Trips;

use App\Models\Deliverylog;
use App\Models\Logistichub;
use App\Models\Tripinvoice;
use App\Models\User;
use App\Support\Boxes\BoxEvents;
use App\Support\People\People;
use Illuminate\Support\Collection;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schema;

/**
 * Part 91 (board 126): changing where a trip goes (Direct ↔ partner hub) still moves all its boxes,
 * but the office confirms first (from → to, how many boxes, why) and it is written down: on the trip
 * and in every box's history.
 */
class GoingTo
{
    public static function ready(): bool
    {
        return Schema::hasTable('trip_changes');
    }

    /** "Main hub · Direct" or "Tarlac hub". */
    public static function label(Deliverylog $trip, ?int $hubId): string
    {
        $name = $hubId ? (string) Logistichub::whereKey($hubId)->value('hub_name') : '—';

        return (int) $hubId === (int) $trip->logistichub_id ? $name.' · Direct' : $name;
    }

    /** ['boxes' => 94, 'delivered' => 12] */
    public static function counts(Deliverylog $trip): array
    {
        $q = Tripinvoice::where('deliverylog_id', $trip->id);

        return ['boxes' => (clone $q)->count(), 'delivered' => (clone $q)->where('is_delivered', true)->count()];
    }

    /** Write it down, after the save moved the boxes. */
    public static function record(Deliverylog $trip, ?int $fromHub, ?int $toHub, string $why, ?User $by): void
    {
        $from = static::label($trip, $fromHub);
        $to = static::label($trip, $toHub);
        if ((int) $toHub === (int) $trip->logistichub_id && ($r = \App\Support\Warehouses\Routes::ofTrip($trip->fresh()))) {
            $to .= ' · route '.$r->name; // Part 91b
        }
        $ids = Tripinvoice::where('deliverylog_id', $trip->id)->pluck('invoice_id')->filter()->unique()->values();
        if (static::ready()) {
            DB::table('trip_changes')->insert([
                'deliverylog_id' => $trip->id, 'field' => 'going_to', 'from' => mb_substr($from, 0, 120), 'to' => mb_substr($to, 0, 120),
                'why' => mb_substr(trim($why), 0, 200), 'boxes' => $ids->count(), 'user_id' => $by?->getKey(), 'created_at' => now(),
            ]);
        }
        if ($ids->isNotEmpty()) {
            BoxEvents::many($ids, 'office', 'Moved to '.$to.' (Trip '.$trip->trip_number.')', [
                'user' => $by, 'result' => 'info', 'ref_type' => 'trip', 'ref_id' => $trip->id,
                'detail' => 'was '.$from.' · '.trim($why),
            ]);
        }
    }

    /** The changes of a trip, newest first: "Dec 14, 8:55 AM · Jay · 94 boxes moved · why". */
    public static function history(Deliverylog $trip): Collection
    {
        if (! static::ready()) {
            return collect();
        }
        $rows = DB::table('trip_changes')->where('deliverylog_id', $trip->id)->orderByDesc('id')->limit(20)->get();
        $users = User::whereIn('id', $rows->pluck('user_id')->filter()->unique())->get()->keyBy('id');

        return $rows->map(fn ($r) => [
            'title' => 'Going To changed: '.$r->from.' → '.$r->to,
            'meta' => collect([
                \Illuminate\Support\Carbon::parse($r->created_at)->format('M j, g:i A'),
                isset($users[$r->user_id]) ? People::name($users[$r->user_id]) : null,
                $r->boxes.' '.str('box')->plural($r->boxes).' moved',
                '“'.$r->why.'”',
            ])->filter()->join(' · '),
        ]);
    }
}
DISPATCH_FILE_END_1

# ---------------------------------------------------------------- tests/Feature/GoingToPart91Test.php
mkdir -p 'tests/Feature'
cat > 'tests/Feature/GoingToPart91Test.php' <<'DISPATCH_FILE_END_2'
<?php

use App\Filament\Resources\Deliverylogs\Pages\EditDeliverylog;
use App\Models\Boxes\BoxEvent;
use App\Models\Deliverylog;
use App\Models\Logistichub;
use App\Models\Tripinvoice;
use App\Models\User;
use App\Support\Trips\GoingTo;
use Database\Seeders\DemoSeeder;
use Filament\Facades\Filament;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Illuminate\Support\Facades\DB;
use Livewire\Livewire;

uses(RefreshDatabase::class);

beforeEach(function () {
    $this->seed(DemoSeeder::class);
    Filament::setCurrentPanel(Filament::getPanel('admin'));
    $this->actingAs(User::where('email', 'admin@example.com')->firstOrFail());
    $this->trip = Deliverylog::firstOrFail();
    $this->trip->forceFill(['assigned_to' => $this->trip->logistichub_id])->save(); // Direct
    $this->partner = Logistichub::where('id', '!=', $this->trip->logistichub_id)->firstOrFail();
});

it('asks first, needs a reason, then moves all boxes and writes it down', function () {
    $n = Tripinvoice::where('deliverylog_id', $this->trip->id)->count();

    $page = Livewire::test(EditDeliverylog::class, ['record' => $this->trip->getRouteKey()])
        ->fillForm(['assigned_to' => $this->partner->id])
        ->call('save')
        ->assertActionMounted('confirmGoingTo');
    expect((int) $this->trip->fresh()->assigned_to)->toBe((int) $this->trip->logistichub_id); // not saved yet

    $page->setActionData(['why' => ''])->callMountedAction()->assertHasActionErrors(['why' => 'required']);
    $page->setActionData(['why' => 'Tarlac hub will deliver these'])->callMountedAction();

    $trip = $this->trip->fresh();
    expect((int) $trip->assigned_to)->toBe($this->partner->id)
        ->and(Tripinvoice::where('deliverylog_id', $trip->id)->where('logistichub_id', $this->partner->id)->count())->toBe($n);

    $row = DB::table('trip_changes')->where('deliverylog_id', $trip->id)->sole();
    expect($row->from)->toContain('· Direct')->and($row->to)->toBe($this->partner->hub_name)
        ->and($row->why)->toBe('Tarlac hub will deliver these')->and((int) $row->boxes)->toBeGreaterThan(0);
    expect(BoxEvent::where('title', 'like', 'Moved to '.$this->partner->hub_name.'%')->count())->toBe((int) $row->boxes);
    expect(GoingTo::history($trip)->first()['title'])->toContain('→ '.$this->partner->hub_name);
});

it('saves other changes without asking', function () {
    Livewire::test(EditDeliverylog::class, ['record' => $this->trip->getRouteKey()])
        ->fillForm(['trip_day' => 3])->call('save')
        ->assertActionNotMounted('confirmGoingTo');
    expect((int) $this->trip->fresh()->trip_day)->toBe(3)
        ->and(DB::table('trip_changes')->count())->toBe(0);
});

it('works back from a partner hub to Direct too', function () {
    $this->trip->forceFill(['assigned_to' => $this->partner->id])->save();
    Livewire::test(EditDeliverylog::class, ['record' => $this->trip->getRouteKey()])
        ->fillForm(['assigned_to' => $this->trip->logistichub_id])->call('save')
        ->assertActionMounted('confirmGoingTo')
        ->setActionData(['why' => 'Our own truck delivers'])->callMountedAction();
    expect(DB::table('trip_changes')->value('to'))->toContain('· Direct');
});

// Part 91b: the route of a Direct trip
it('asks for the route when the trip becomes Direct, and clears it for a partner hub', function () {
    if (! \App\Support\Warehouses\Routes::tripColumn()) {
        $this->markTestSkipped('No routes in this database.');
    }
    $admin = auth()->user();
    $wh = \App\Models\Warehouse::query()->value('id');
    $admin->forceFill(['warehouse_id' => $wh])->save();
    $route = \App\Models\Warehouses\WarehouseRoute::create(['warehouse_id' => $wh, 'name' => 'Laguna', 'is_active' => true]);
    $this->trip->forceFill(['assigned_to' => $this->partner->id, 'route_id' => null])->save();

    Livewire::test(EditDeliverylog::class, ['record' => $this->trip->getRouteKey()])
        ->fillForm(['assigned_to' => $this->trip->logistichub_id])->call('save')
        ->assertActionMounted('confirmGoingTo')
        ->setActionData(['route' => $route->id, 'why' => 'Our truck delivers'])->callMountedAction();
    expect((int) $this->trip->fresh()->route_id)->toBe($route->id)
        ->and(DB::table('trip_changes')->latest('id')->value('to'))->toContain('route Laguna');

    Livewire::test(EditDeliverylog::class, ['record' => $this->trip->getRouteKey()])
        ->fillForm(['assigned_to' => $this->partner->id])->call('save')
        ->setActionData(['why' => 'Cebu hub delivers'])->callMountedAction();
    expect($this->trip->fresh()->route_id)->toBeNull();
});
DISPATCH_FILE_END_2

echo "▶ Clearing caches"
php artisan optimize:clear
php artisan queue:restart >/dev/null 2>&1 || true   # the worker picks up the new code

echo "▶ Running the tests"
php artisan test --filter="GoingToPart91" || echo "Some tests failed — send the red text for help."

echo
echo "✓ Done. Backup: $BACKUP"
