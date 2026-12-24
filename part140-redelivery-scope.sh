#!/usr/bin/env bash
#
# Dispatch System — Part 140: Redelivery per warehouse
# Only the files changed in this step; the rest of your project is left as it is.
#
#   cd /var/www/vhosts/icargoxpress.net/wmsv2.icargoxpress.net   (or your project folder)
#   bash part140-redelivery-scope.sh

set -euo pipefail
[ -f artisan ] || { echo "Run this from inside your DispatchSystem project folder (the one with 'artisan')."; exit 1; }

STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP="../DispatchSystem-backup-$STAMP.tar.gz"
echo "▶ Backing up the project to $BACKUP"
tar -czf "$BACKUP" --exclude=vendor --exclude=node_modules --exclude=storage/logs .

echo "▶ Writing 3 files"

# ---------------------------------------------------------------- app/Filament/Shared/Deliveries/RedeliveryPage.php
mkdir -p 'app/Filament/Shared/Deliveries'
cat > 'app/Filament/Shared/Deliveries/RedeliveryPage.php' <<'DISPATCH_FILE_END_0'
<?php

namespace App\Filament\Shared\Deliveries;

use App\Models\DeliveryAttempt;
use App\Support\Deliveries\NextTry;
use Carbon\Carbon;
use Filament\Notifications\Notification;
use Filament\Pages\Page;
use Filament\Support\Icons\Heroicon;
use Illuminate\Support\Facades\Auth;
use Illuminate\Support\Facades\Schema;
use Livewire\Attributes\Url;

/**
 * Part 44 (board 69): boxes that could not be delivered, so none is forgotten.
 * Due today / Overdue / On hold (a later day) / Needs office (after 3 tries, or only the office can fix it).
 */
class RedeliveryPage extends Page
{
    protected string $view = 'filament.deliveries.redelivery';

    protected static ?string $slug = 'redelivery';

    protected static string|\BackedEnum|null $navigationIcon = Heroicon::OutlinedArrowPath;

    protected static ?string $title = 'Redelivery';

    #[Url]
    public string $tab = 'today';

    public static function canAccess(): bool
    {
        return Schema::hasColumn('delivery_attempts', 'next_try_on') && (bool) Auth::user();
    }

    public static function getNavigationBadge(): ?string
    {
        if (! static::canAccess()) {
            return null;
        }
        $c = NextTry::counts(NextTry::mine()->get(['id', 'next_try_on', 'needs_office']));
        $n = $c['today'] + $c['overdue'] + $c['office'];

        return $n ? (string) $n : null;
    }

    public static function getNavigationBadgeColor(): ?string
    {
        return 'warning';
    }

    public function setTab(string $t): void
    {
        $this->tab = in_array($t, ['today', 'overdue', 'hold', 'office'], true) ? $t : 'today';
    }

    /** The office picks the day of the next try (also takes it off "Needs office"). */
    public function setDay(int $id, string $day): void
    {
        $a = NextTry::mine()->find($id);
        $d = rescue(fn () => Carbon::parse($day)->startOfDay(), null, false);
        if (! $a || ! $d) {
            return;
        }
        if ($d->lt(today())) {
            $d = today();
        }
        $a->update(['next_try_on' => $d->toDateString(), 'needs_office' => false]);
        Notification::make()->title("{$a->invoice?->invoice}: next try ".$d->format('D M j'))->success()->send();
    }

    public function toOffice(int $id): void
    {
        NextTry::mine()->find($id)?->update(['needs_office' => true, 'next_try_on' => null]);
    }

    /** Closed by the office (returned to the sender, picked up, cancelled): off the list. */
    public function close(int $id): void
    {
        $a = NextTry::mine()->find($id);
        if ($a) {
            $a->update(['handled_at' => now(), 'handled_by' => Auth::id()]);
            Notification::make()->title("{$a->invoice?->invoice} is off the redelivery list")->send();
        }
    }

    protected function getViewData(): array
    {
        $all = NextTry::mine()->with(['invoice:id,invoice,receiver_name,receiver_barangay,receiver_city,receiver_mobile_no', 'user', 'deliverylog:id,trip_number'])
            ->orderBy('next_try_on')->orderBy('id')->get();
        $tries = DeliveryAttempt::whereIn('invoice_id', $all->pluck('invoice_id'))->selectRaw('invoice_id, count(*) n')->groupBy('invoice_id')->pluck('n', 'invoice_id');
        $rows = $all->filter(fn ($a) => NextTry::tab($a) === $this->tab)->values();

        return [
            'counts' => NextTry::counts($all),
            'rows' => $rows,
            'tries' => $tries,
            'choices' => NextTry::choices(),
            'tabs' => ['today' => 'Due today', 'overdue' => 'Overdue', 'hold' => 'On hold', 'office' => 'Needs office'],
        ];
    }
}
DISPATCH_FILE_END_0

# ---------------------------------------------------------------- app/Support/Deliveries/NextTry.php
mkdir -p 'app/Support/Deliveries'
cat > 'app/Support/Deliveries/NextTry.php' <<'DISPATCH_FILE_END_1'
<?php

namespace App\Support\Deliveries;

use App\Enums\FailedDeliveryReason as R;
use App\Models\DeliveryAttempt;
use Carbon\Carbon;
use Illuminate\Database\Eloquent\Builder;
use Illuminate\Support\Collection;

/**
 * Part 44 (board 69): when a box that could not be delivered is tried again.
 * The reason sets the date; after 3 tries, or when only the office can fix it, the office decides.
 */
class NextTry
{
    public const MAX_TRIES = 3;

    /** Reasons the driver cannot fix by coming back: the office calls or fixes the address first. */
    public const OFFICE = [R::AddressNotFound, R::PhoneUnreachable, R::Refused, R::BoxDamaged];

    /** The next working day (no Sundays). */
    public static function workday(?Carbon $from = null, int $days = 1): Carbon
    {
        $d = ($from ?? today())->copy()->startOfDay();
        for ($i = 0; $i < $days; $i++) {
            $d->addDay();
            if ($d->isSunday()) {
                $d->addDay();
            }
        }

        return $d;
    }

    /**
     * @return array{on: ?Carbon, office: bool, text: string}
     */
    public static function plan(R $reason, int $tryNumber, ?string $picked = null): array
    {
        if ($tryNumber >= self::MAX_TRIES) {
            return ['on' => null, 'office' => true, 'text' => "Try {$tryNumber} of ".self::MAX_TRIES.': the office takes over'];
        }
        if (in_array($reason, self::OFFICE, true)) {
            return ['on' => null, 'office' => true, 'text' => match ($reason) {
                R::AddressNotFound => 'The office fixes the address first',
                R::PhoneUnreachable => 'The office calls the receiver first',
                R::Refused => 'The office calls the sender first',
                default => 'The office decides',
            }];
        }
        $on = match ($reason) {
            R::Rescheduled => $picked ? Carbon::parse($picked)->startOfDay() : static::workday(),
            R::AreaInaccessible => static::workday(null, 2),
            default => static::workday(),
        };
        if ($on->lte(today())) {
            $on = static::workday();
        }

        return ['on' => $on, 'office' => false, 'text' => 'Next try: '.$on->format('D M j')];
    }

    /** Days the receiver can pick when they ask for another day. */
    public static function choices(): array
    {
        return collect([1, 2, 3, 5])->mapWithKeys(fn ($n) => [static::workday(null, $n)->toDateString() => $n === 1 ? 'Tomorrow · '.static::workday()->format('D') : static::workday(null, $n)->format('D M j')])->all();
    }

    /** The latest try of each box that is still not delivered. */
    public static function open(): Builder
    {
        return DeliveryAttempt::query()
            ->whereIn('id', DeliveryAttempt::selectRaw('MAX(id)')->groupBy('invoice_id'))
            ->whereNull('handled_at')
            ->whereHas('invoice', fn ($q) => $q->where('is_delivered', false));
    }

    /**
     * Part 140: the open list of one warehouse: boxes of the user's warehouse (or, when a box has none, a trip of the
     * user's hub). An account with no warehouse (head office) sees every warehouse.
     */
    public static function mine(?\App\Models\User $u = null): Builder
    {
        $u ??= \Illuminate\Support\Facades\Auth::user();
        $wh = $u?->warehouse_id;

        return static::open()->when($wh, fn ($q) => $q->where(fn ($w) => $w
            ->whereHas('invoice', fn ($i) => $i->where('warehouse_id', $wh))
            ->orWhere(fn ($x) => $x->whereHas('invoice', fn ($i) => $i->whereNull('warehouse_id'))
                ->whereHas('deliverylog', fn ($d) => $d->where('logistichub_id', $u->logistichub_id)))));
    }

    /** Due today / Overdue / On hold (a later day) / Needs office. */
    public static function tab(DeliveryAttempt $a): string
    {
        return match (true) {
            $a->needs_office || ! $a->next_try_on => 'office',
            Carbon::parse($a->next_try_on)->lt(today()) => 'overdue',
            Carbon::parse($a->next_try_on)->isToday() => 'today',
            default => 'hold',
        };
    }

    /** @return Collection<string, int> */
    public static function counts(Collection $rows): Collection
    {
        return collect(['today' => 0, 'overdue' => 0, 'hold' => 0, 'office' => 0])->merge($rows->countBy(fn ($a) => static::tab($a)));
    }
}
DISPATCH_FILE_END_1

# ---------------------------------------------------------------- tests/Feature/RedeliveryScopePart140Test.php
mkdir -p 'tests/Feature'
cat > 'tests/Feature/RedeliveryScopePart140Test.php' <<'DISPATCH_FILE_END_2'
<?php

use App\Models\DeliveryAttempt;
use App\Models\Invoice;
use App\Models\User;
use App\Models\Warehouse;
use App\Support\Deliveries\NextTry;
use Database\Seeders\DemoSeeder;
use Illuminate\Foundation\Testing\RefreshDatabase;

uses(RefreshDatabase::class);

/** Part 140: Redelivery shows only the boxes of the user's warehouse; head office (no warehouse) sees all. */
it('hides another warehouse boxes from Redelivery', function () {
    $this->seed(DemoSeeder::class);
    $u = User::where('email', 'warehouse@example.com')->firstOrFail();
    $other = Warehouse::where('id', '!=', $u->warehouse_id)->first() ?? tap(Warehouse::findOrFail($u->warehouse_id)->replicate()->fill(['name' => 'Zqv Warehouse']))->save();
    $t = \App\Models\Tripinvoice::query()->firstOrFail();
    $box = Invoice::findOrFail($t->invoice_id);
    $box->forceFill(['warehouse_id' => $other->id, 'is_delivered' => false])->saveQuietly();
    $a = DeliveryAttempt::create(['tripinvoice_id' => $t->id, 'invoice_id' => $t->invoice_id, 'deliverylog_id' => $t->deliverylog_id, 'user_id' => $u->id, 'reason' => 'no_one_home', 'next_try_on' => today()]);

    expect(NextTry::mine($u)->pluck('id'))->not->toContain($a->id)
        ->and(NextTry::open()->pluck('id'))->toContain($a->id);

    $box->forceFill(['warehouse_id' => $u->warehouse_id])->saveQuietly();
    expect(NextTry::mine($u)->pluck('id'))->toContain($a->id);

    $head = User::where('email', 'admin@example.com')->firstOrFail()->forceFill(['warehouse_id' => null]);
    expect(NextTry::mine($head)->pluck('id'))->toContain($a->id);
});
DISPATCH_FILE_END_2

echo "▶ Clearing caches"
php artisan optimize:clear
php artisan filament:optimize-clear >/dev/null 2>&1 || true   # Part 119: new pages show up
php artisan queue:restart >/dev/null 2>&1 || true   # the worker picks up the new code

echo "▶ Running the tests"
if php artisan list --raw 2>/dev/null | grep -q "^test "; then php artisan test --filter="RedeliveryScopePart140Test|Redeliver|NextTry" || echo "Some tests failed — send the red text for help."; else echo "  (tests skipped: the test tools are not installed here)"; fi

# Part 119: on the server, cache settings, routes, views and Filament again (faster pages). Never on a computer with the test tools.
echo "▶ Caching for speed"
if php artisan list --raw 2>/dev/null | grep -q "^test "; then echo "  (skipped here: only on the server)"; elif [ "${NO_CACHE:-0}" = 1 ]; then echo "  (left off: see above)"; else
  if php artisan optimize >/dev/null 2>&1 && php artisan filament:optimize >/dev/null 2>&1 && php artisan route:list >/dev/null 2>&1; then echo "  ✓ settings, routes, views and Filament cached"
  else php artisan optimize:clear >/dev/null 2>&1 || true; php artisan filament:optimize-clear >/dev/null 2>&1 || true; echo "  ⚠ caching did not work, so it is left off (the system works as before)"; fi
fi

echo
echo "✓ Done. Backup: $BACKUP"
