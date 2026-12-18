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
