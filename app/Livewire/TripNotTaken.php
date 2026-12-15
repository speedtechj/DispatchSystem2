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
