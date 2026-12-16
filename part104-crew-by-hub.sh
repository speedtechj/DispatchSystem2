#!/usr/bin/env bash
#
# Dispatch System — Part 104: crew list by trip hub
# Only the files changed in this step; the rest of your project is left as it is.
#
#   cd /var/www/vhosts/icargoxpress.net/wmsv2.icargoxpress.net   (or your project folder)
#   bash part104-crew-by-hub.sh

set -euo pipefail
[ -f artisan ] || { echo "Run this from inside your DispatchSystem project folder (the one with 'artisan')."; exit 1; }

STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP="../DispatchSystem-backup-$STAMP.tar.gz"
echo "▶ Backing up the project to $BACKUP"
tar -czf "$BACKUP" --exclude=vendor --exclude=node_modules --exclude=storage/logs .

echo "▶ Writing 2 files"

# ---------------------------------------------------------------- app/Filament/Shared/Trips/TripActions.php
mkdir -p 'app/Filament/Shared/Trips'
cat > 'app/Filament/Shared/Trips/TripActions.php' <<'DISPATCH_FILE_END_0'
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
    /** Part 104: only the crew of the trip's own hub (Tarlac sees Tarlac), plus anyone already on the trip. */
    protected static function crewOptions(Deliverylog $trip): array
    {
        $hub = $trip->logistichub_id ?: Auth::user()?->logistichub_id;
        $on = TripFlow::crew($trip)->pluck('user_id')->filter()->all();
        $ofHub = fn () => User::with('workposition')->where('is_active', true)
            ->where(fn ($q) => $q->where(fn ($q) => $q->where('is_crew', true)->when($hub, fn ($q) => $q->where('logistichub_id', $hub)))
                ->orWhereIn('id', $on ?: [0]))
            ->orderBy('first_name')->get();
        $people = $ofHub();
        if ($hub && $people->whereNotIn('id', $on)->isEmpty()) {
            $hub = null; // no crew set up for this hub yet: show everyone, as before
            $people = $ofHub();
        }

        return $people->mapWithKeys(fn (User $u) => [$u->id => $u->full_name.($u->workposition ? ' · '.$u->workposition->position_description : '')])->all();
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
DISPATCH_FILE_END_0

# ---------------------------------------------------------------- tests/Feature/TripStepsTest.php
mkdir -p 'tests/Feature'
cat > 'tests/Feature/TripStepsTest.php' <<'DISPATCH_FILE_END_1'
<?php

use App\Filament\Delivery\Pages\Dashboard as DriverDashboard;
use App\Filament\Resources\Deliverylogs\Pages\ListDeliverylogs;
use App\Models\Deliverylog;
use App\Models\TripCrew;
use App\Models\Tripinvoice;
use App\Models\Truckcrew;
use App\Models\User;
use App\Services\TripAssignment;
use App\Support\DriverTrip;
use App\Support\TripFlow;
use Database\Seeders\DemoSeeder;
use Filament\Facades\Filament;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Livewire\Livewire;

uses(RefreshDatabase::class);

beforeEach(function () {
    $this->seed(DemoSeeder::class);
    $this->admin = User::where('email', 'admin@example.com')->firstOrFail();
    $this->driver = User::where('email', 'driver@example.com')->firstOrFail();
    $this->trip = Deliverylog::firstOrFail();
    $this->sub = $this->driver->replicate()->fill(['email' => 'mark@example.com', 'first_name' => 'Mark']);
    $this->sub->save();
});

it('copies the truck team onto a new trip, follows team changes until the trip leaves, and swaps for one trip only', function () {
    $trip = Deliverylog::create(['truck_id' => $this->trip->truck_id, 'logistichub_id' => $this->trip->logistichub_id, 'assigned_to' => $this->trip->assigned_to, 'user_id' => $this->admin->id, 'trip_day' => 1, 'eta' => today(), 'departure_date' => today(), 'is_active' => true]);
    // Truck A is still on the demo trip: the new trip is the next trip waiting.
    expect(TripFlow::crew($trip)->pluck('user_id')->all())->toBe([$this->driver->id])
        ->and(TripFlow::stage($trip))->toBe('waiting')
        ->and(TripFlow::nextAfter($this->trip)?->id)->toBe($trip->id);

    // Mark is sick-cover for this trip only: the truck team stays the same.
    TripFlow::setCrew($trip, [$this->sub->id], 'sick');
    $row = TripCrew::where('deliverylog_id', $trip->id)->sole();
    expect($row->user_id)->toBe($this->sub->id)->and($row->replaces_user_id)->toBe($this->driver->id)->and($row->reason)->toBe('sick')
        ->and(Truckcrew::where('truck_id', $trip->truck_id)->pluck('crew')->all())->toBe([$this->driver->id])
        ->and(TripFlow::tripFor($this->sub))->toBeNull()                    // waits for the truck
        ->and(TripFlow::tripFor($this->driver)?->id)->toBe($this->trip->id);

    // The demo trip closes: the next trip starts, Mark sees it.
    TripFlow::release($this->trip, 'done');
    expect(TripFlow::stage($trip->fresh()))->toBe('planned')
        ->and($trip->fresh()->truck->is_assigned)->toBeTrue()
        ->and(TripFlow::tripFor($this->sub)?->id)->toBe($trip->id)
        ->and(TripFlow::tripFor($this->driver))->toBeNull();
});

it('goes Ready → On the road → Back → Closed, and the truck releases itself', function () {
    $this->trip->truck->update(['is_assigned' => true]);
    Filament::setCurrentPanel(Filament::getPanel('delivery'));
    $this->actingAs($this->driver);

    expect(TripFlow::stage($this->trip))->toBe('loading');
    Livewire::test(DriverDashboard::class)->assertSee('Being loaded')->assertDontSee('I take the trip');

    $this->trip->update(['is_lock' => true]);
    Livewire::test(DriverDashboard::class)->assertSee('Trip ready')->assertSee('I take the trip · 6 boxes')->call('takeTrip');
    $trip = $this->trip->fresh();
    expect(TripFlow::stage($trip))->toBe('road')->and($trip->taken_by)->toBe($this->driver->id)->and($trip->taken_boxes)->toBe(6);

    $rows = Tripinvoice::where('deliverylog_id', $trip->id)->orderBy('id')->get();
    foreach ($rows->take(5) as $r) {
        app(TripAssignment::class)->markDelivered($r, ['p.jpg']);
    }
    expect($trip->fresh()->is_active)->toBeTrue();
    Livewire::test(DriverDashboard::class)->assertSee('Back at the hub')->call('backAtHub');
    expect(TripFlow::stage($trip->fresh()))->toBe('back');

    // The last box is scanned back at the hub: the trip closes by itself.
    app(TripAssignment::class)->returnToInventory($rows->last());
    $trip = $trip->fresh();
    expect($trip->is_active)->toBeFalse()->and($trip->release_reason)->toBe('auto')->and($trip->truck->fresh()->is_assigned)->toBeFalse();

    Livewire::test(DriverDashboard::class)->assertSee('done · truck released')->assertSee('All 5 boxes delivered');
});

it('closes the trip when the last box is delivered, even without Back at the hub', function () {
    foreach (Tripinvoice::where('deliverylog_id', $this->trip->id)->get() as $r) {
        app(TripAssignment::class)->markDelivered($r, ['p.jpg']);
    }
    expect($this->trip->fresh()->is_active)->toBeFalse()->and($this->trip->fresh()->closed_at)->not->toBeNull();
});

it('lets the office change the crew of a trip and release the truck with a reason', function () {
    $this->actingAs($this->admin);
    Filament::setCurrentPanel(Filament::getPanel('admin'));
    Livewire::test(ListDeliverylogs::class)->assertSee('Loading')
        ->callTableAction('tripCrew', $this->trip, data: ['crew' => [$this->sub->id], 'reason' => 'day_off'])->assertHasNoTableActionErrors();
    expect(TripFlow::crew($this->trip)->pluck('user_id')->all())->toBe([$this->sub->id])
        ->and(DriverTrip::currentTrip($this->sub)?->id)->toBe($this->trip->id)
        ->and(DriverTrip::currentTrip($this->driver))->toBeNull();

    Livewire::test(ListDeliverylogs::class)->callTableAction('releasetruct', $this->trip, data: ['reason' => 'broke_down'])->assertHasNoTableActionErrors();
    expect($this->trip->fresh()->is_active)->toBeFalse()->and($this->trip->fresh()->release_reason)->toBe('broke_down');
});

it('shows today\'s crew board with the warnings, and puts people on trucks', function () {
    $this->actingAs($this->admin);
    Filament::setCurrentPanel(Filament::getPanel('admin'));
    $this->sub->update(['is_crew' => true]);
    $this->trip->update(['is_lock' => true]);
    $this->trip->forceFill(['ready_at' => now()->subHour()])->saveQuietly();

    Livewire::test(\App\Filament\Pages\CrewBoard::class)
        ->assertSee($this->trip->truck->plate_no)->assertSee($this->trip->trip_number.' · Ready')
        ->assertSee('ready, nobody took it')->assertSeeInOrder(['Crew without a truck', $this->sub->full_name])
        ->call('addCrew', $this->trip->truck_id, $this->sub->id)
        ->assertSeeInOrder([$this->trip->truck->plate_no, $this->sub->full_name, 'Crew without a truck']);
    expect(Truckcrew::where('truck_id', $this->trip->truck_id)->pluck('crew')->sort()->values()->all())->toBe(collect([$this->driver->id, $this->sub->id])->sort()->values()->all())
        ->and(TripFlow::crew($this->trip)->pluck('user_id')->all())->toContain($this->sub->id); // the trip did not leave yet: it follows
});

it('plans more trips for one truck: they start one after the other', function () {
    $mk = fn () => Deliverylog::create(['truck_id' => $this->trip->truck_id, 'logistichub_id' => $this->trip->logistichub_id, 'assigned_to' => $this->trip->assigned_to, 'user_id' => $this->admin->id, 'trip_day' => 1, 'eta' => today(), 'departure_date' => today(), 'is_active' => true]);
    $second = $mk();
    $third = $mk();
    expect(TripFlow::stage($second))->toBe('waiting')->and(TripFlow::stage($third))->toBe('waiting')
        ->and(TripFlow::tripFor($this->driver)?->id)->toBe($this->trip->id);

    TripFlow::release($this->trip, 'done');
    expect(TripFlow::tripFor($this->driver)?->id)->toBe($second->id)
        ->and(TripFlow::stage($third->fresh()))->toBe('waiting')
        ->and(TripFlow::nextAfter($second->fresh())?->id)->toBe($third->id);

    TripFlow::release($second->fresh(), 'done');
    expect(TripFlow::tripFor($this->driver)?->id)->toBe($third->id)->and(TripFlow::stage($third->fresh()))->not->toBe('waiting');
});

it('shows one trip on one page: steps, crew, warnings, next trip, and the office buttons', function () {
    $this->actingAs($this->admin);
    Filament::setCurrentPanel(Filament::getPanel('admin'));
    $next = Deliverylog::create(['truck_id' => $this->trip->truck_id, 'logistichub_id' => $this->trip->logistichub_id, 'assigned_to' => $this->trip->assigned_to, 'user_id' => $this->admin->id, 'trip_day' => 1, 'eta' => today(), 'departure_date' => today(), 'is_active' => true]);

    $this->get(\App\Filament\Pages\Trip::getUrl(['trip' => $this->trip->id]))->assertOk()
        ->assertSee('1 Planned')->assertSee('Leadman took the trip')->assertSee('Crew on this trip')
        ->assertSee($this->driver->full_name)->assertSee('Next trip waiting for')->assertSee($next->trip_number);
    $this->get(\App\Filament\Pages\Trip::getUrl(['trip' => $next->id]))->assertOk()
        ->assertSee('is still on trip '.$this->trip->trip_number)->assertSee('Next trip · waits for the truck');

    Livewire::withQueryParams(['trip' => $this->trip->id])->test(\App\Filament\Pages\Trip::class)
        ->callAction('lock', data: ['reason' => 'Customer called'])->callAction('tripCrew', data: ['crew' => [$this->sub->id], 'reason' => 'sick'])
        ->assertSee('instead of '.$this->driver->full_name);
    expect($this->trip->fresh()->is_lock)->toBeTrue()->and(TripFlow::stage($this->trip->fresh()))->toBe('ready');

    Livewire::withQueryParams(['trip' => $this->trip->id])->test(\App\Filament\Pages\Trip::class)
        ->callAction('releasetruct', data: ['reason' => 'cancelled']);
    expect($this->trip->fresh()->release_reason)->toBe('cancelled')->and(TripFlow::stage($next->fresh()))->toBe('planned');

    // The trip list opens the page.
    Livewire::test(ListDeliverylogs::class)->assertSee(\App\Filament\Pages\Trip::getUrl(['trip' => $next->id]), false);
});

it('lets the office pick the crew of a trip that has no truck yet, and keeps it when the truck is picked', function () {
    $this->actingAs($this->admin);
    Filament::setCurrentPanel(Filament::getPanel('admin'));
    $trip = Deliverylog::create(['truck_id' => null, 'logistichub_id' => $this->trip->logistichub_id, 'assigned_to' => $this->trip->assigned_to, 'user_id' => $this->admin->id, 'trip_day' => 1, 'eta' => today(), 'departure_date' => today(), 'is_active' => true]);

    Livewire::withQueryParams(['trip' => $trip->id])->test(\App\Filament\Pages\Trip::class)
        ->assertSee('No truck and no crew yet')->assertActionVisible('tripCrew')
        ->callAction('tripCrew', data: ['crew' => [$this->sub->id]]);
    $trip->update(['truck_id' => \App\Models\Truck::where('id', '!=', $this->trip->truck_id)->value('id') ?? $this->trip->truck_id]);
    expect(TripFlow::crew($trip->fresh())->pluck('user_id')->all())->toContain($this->sub->id);
});

it('leaves inactive people off trips and crew lists, and shows the crew member (not who added them) on the crew board', function () {
    $this->actingAs($this->admin);
    Filament::setCurrentPanel(Filament::getPanel('admin'));
    $this->sub->update(['is_crew' => true, 'is_active' => false]);
    Truckcrew::create(['truck_id' => $this->trip->truck_id, 'crew' => $this->sub->id, 'user_id' => $this->admin->id]);

    $trip = Deliverylog::create(['truck_id' => $this->trip->truck_id, 'logistichub_id' => $this->trip->logistichub_id, 'assigned_to' => $this->trip->assigned_to, 'user_id' => $this->admin->id, 'trip_day' => 1, 'eta' => today(), 'departure_date' => today(), 'is_active' => true]);
    expect(TripFlow::crew($trip)->pluck('user_id')->all())->toBe([$this->driver->id])
        ->and(TripFlow::crewPeople(null)->pluck('id')->all())->not->toContain($this->sub->id);

    Livewire::test(\App\Filament\Pages\CrewBoard::class)
        ->assertSee($this->driver->full_name)->assertSee('1 inactive person still on a truck team')->assertSee('inactive but still on the team')
        ->call('removeCrew', $this->trip->truck_id, $this->sub->id)->assertDontSee('inactive but still on the team');
});

it('counts people on an inactive truck as without a truck', function () {
    $this->actingAs($this->admin);
    Filament::setCurrentPanel(Filament::getPanel('admin'));
    $this->driver->update(['is_crew' => true]);
    $this->trip->truck->update(['is_active' => false]);

    Livewire::test(\App\Filament\Pages\CrewBoard::class)->assertSeeInOrder(['Crew without a truck', $this->driver->full_name])
        ->assertDontSee($this->trip->truck->plate_no);
});

/** Part 104: the crew list of a trip shows only its own hub (plus who is already on it). */
it('lists only the crew of the trip hub in Crew on this trip', function () {
    $other = \App\Models\Logistichub::where('id', '!=', $this->trip->logistichub_id)->value('id');
    if (! $other) {
        $hub = \App\Models\Logistichub::findOrFail($this->trip->logistichub_id)->replicate();
        $hub->save();
        $other = $hub->id;
    }
    $this->sub->update(['is_crew' => true, 'is_active' => true, 'logistichub_id' => $this->trip->logistichub_id]);
    $far = $this->driver->replicate()->fill(['email' => 'far@example.com', 'first_name' => 'Faraway', 'is_crew' => true, 'is_active' => true, 'logistichub_id' => $other]);
    $far->save();
    $options = (fn ($t) => static::crewOptions($t))->call(new \App\Filament\Shared\Trips\TripActions, $this->trip);
    expect($options)->toHaveKey($this->sub->id)->not->toHaveKey($far->id);
    foreach (TripFlow::crew($this->trip)->pluck('user_id') as $id) {
        expect($options)->toHaveKey($id);
    }
});
DISPATCH_FILE_END_1

echo "▶ Clearing caches"
php artisan optimize:clear
php artisan queue:restart >/dev/null 2>&1 || true   # the worker picks up the new code

echo "▶ Running the tests"
php artisan test --filter="TripStepsTest" || echo "Some tests failed — send the red text for help."

echo
echo "✓ Done. Backup: $BACKUP"
