#!/usr/bin/env bash
#
# Dispatch System — Part 161b: fix
# Only the files changed in this step; the rest of your project is left as it is.
#
#   cd /var/www/vhosts/icargoxpress.net/wmsv2.icargoxpress.net   (or your project folder)
#   bash part161b-fix.sh

set -euo pipefail
[ -f artisan ] || { echo "Run this from inside your DispatchSystem project folder (the one with 'artisan')."; exit 1; }

STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP="../DispatchSystem-backup-$STAMP.tar.gz"
echo "▶ Backing up the files this update changes to $BACKUP"
# Part 160: only the files this update changes (not the whole project and its photos): seconds, not minutes
DS_FILES=('app/Filament/Pages/OldOpenBoxes.php' 'app/Support/Boxes/OldBoxes.php' 'app/Support/Connectors/DeliveredGuard.php')
DS_HAVE=(); for f in "${DS_FILES[@]}"; do [ -e "$f" ] && DS_HAVE+=("$f"); done
if [ ${#DS_HAVE[@]} -gt 0 ]; then tar -czf "$BACKUP" "${DS_HAVE[@]}"; else tar -czf "$BACKUP" --files-from /dev/null; fi
{ ls -1t ../DispatchSystem-backup-*.tar.gz 2>/dev/null || true; } | tail -n +6 | while read -r f; do rm -f "$f"; done   # keep the last 5

echo "▶ Writing 3 files (next to the old ones first, then all at once)"

# ---------------------------------------------------------------- app/Filament/Pages/OldOpenBoxes.php
mkdir -p 'app/Filament/Pages'
cat > 'app/Filament/Pages/OldOpenBoxes.php.ds-new' <<'DISPATCH_FILE_END_0'
<?php

namespace App\Filament\Pages;

use App\Models\AppSetting;
use App\Models\Invoice;
use App\Support\Boxes\OldBoxes;
use App\Support\Connectors\DeliveredGuard;
use Filament\Notifications\Notification;
use Filament\Pages\Page;
use Illuminate\Support\Facades\Auth;

/**
 * Part 161 (board 170): same number on two boxes. Old open boxes (delivered long ago, still open here) are closed
 * so they are never planned, scanned or sent again. The switches for the connector check and the Scan app live here.
 */
class OldOpenBoxes extends Page
{
    protected string $view = 'filament.boxes.old-open-boxes';

    protected static string|\BackedEnum|null $navigationIcon = 'heroicon-o-archive-box-x-mark';

    protected static ?string $navigationLabel = 'Old open boxes';

    protected static ?string $title = 'Old open boxes';

    protected static ?string $slug = 'old-open-boxes';

    protected static ?int $navigationSort = 62;

    public int $days = 120;

    public bool $auto = false;

    public string $guard = 'watch';

    public bool $strict = true;

    public string $since = '';

    public static function canAccess(): bool
    {
        return OldBoxes::ready() && (bool) Auth::user()?->hasRole('super_admin');
    }

    public function mount(): void
    {
        $this->days = OldBoxes::days();
        $this->auto = OldBoxes::auto();
        $this->guard = DeliveredGuard::mode();
        $this->strict = (bool) AppSetting::get('scan.same_number_strict', true);
        $this->since = (string) request()->query('since', '');
    }

    public function saveSettings(): void
    {
        AppSetting::put('boxes.old_days', max(30, min(720, $this->days)));
        AppSetting::put('boxes.old_auto', $this->auto);
        AppSetting::put('connectors.delivered_guard', in_array($this->guard, ['off', 'watch', 'on'], true) ? $this->guard : 'watch');
        AppSetting::put('scan.same_number_strict', $this->strict);
        Notification::make()->title('Saved')->success()->send();
    }

    public function closeOne(int $id): void
    {
        $n = OldBoxes::close([$id], Auth::user(), 'Closed by hand: old open box');
        Notification::make()->title($n ? 'Box closed' : 'Not closed: it is no longer an old open box')->{$n ? 'success' : 'warning'}()->send();
    }

    public function closeAll(): void
    {
        $n = OldBoxes::close(OldBoxes::query()->limit(5000)->pluck('invoices.id')->all(), Auth::user(), 'Closed by hand: old open box', false);
        Notification::make()->title($n.' old boxes closed')->success()->send();
    }

    public function closeOldOfImport(): void
    {
        $pairs = $this->since ? OldBoxes::sameNumberSince(\Illuminate\Support\Carbon::parse($this->since))['old'] : collect();
        $n = OldBoxes::close($pairs->map(fn ($p) => $p[1]->id)->unique()->values()->all(), Auth::user(), 'Closed at import: a new box has the same number');
        Notification::make()->title($n.' old boxes closed')->success()->send();
    }

    public function reopen(int $id): void
    {
        $i = Invoice::query()->find($id);
        $ok = $i && OldBoxes::reopen($i, Auth::user());
        Notification::make()->title($ok ? 'Box open again' : 'Not changed')->{$ok ? 'success' : 'warning'}()->send();
    }

    protected function getViewData(): array
    {
        $q = OldBoxes::query();
        $names = \App\Models\Consolidator::query()->pluck('company_name', 'code');
        $byWho = (clone $q)->toBase()->selectRaw('location_code, count(*) as n')->groupBy('location_code')->orderByDesc('n')->pluck('n', 'location_code');
        $pairs = $this->since ? OldBoxes::sameNumberSince(\Illuminate\Support\Carbon::parse($this->since)) : null;

        return [
            'total' => (int) $byWho->sum(),
            'byWho' => $byWho->map(fn ($n, $c) => ['name' => $names[$c] ?? $c, 'n' => (int) $n])->values()->all(),
            'rows' => (clone $q)->with('container:id,container_no')->orderBy('invoices.id')->limit(100)->get(['invoices.id', 'invoice', 'location_code', 'container_id', 'created_at']),
            'names' => $names,
            'pairs' => $pairs,
            'closed' => Invoice::query()->whereNotNull('closed_at')->latest('closed_at')->limit(30)->get(['id', 'invoice', 'location_code', 'closed_at', 'closed_note']),
            'guardInfo' => DeliveredGuard::summary(),
            'lastAuto' => is_string($a = AppSetting::get('boxes.old_last_auto')) ? json_decode($a, true) : null,
        ];
    }
}
DISPATCH_FILE_END_0

# ---------------------------------------------------------------- app/Support/Boxes/OldBoxes.php
mkdir -p 'app/Support/Boxes'
cat > 'app/Support/Boxes/OldBoxes.php.ds-new' <<'DISPATCH_FILE_END_1'
<?php

namespace App\Support\Boxes;

use App\Models\AppSetting;
use App\Models\Invoice;
use App\Models\User;
use Illuminate\Database\Eloquent\Builder;
use Illuminate\Support\Collection;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schema;

/**
 * Part 161 (board 170): one number on two boxes. An old box that is still open here (delivered long ago, before
 * Dispatch System or outside it) can be picked by mistake: planned on a trip, scanned, and its status sent to the
 * wrong consolidator. Old open box = imported over 120 days ago and nothing happened to it for 60 days.
 * Closing it marks it delivered here (it was) and keeps all its history; it can be opened again.
 * Two new boxes with the same number are both kept: the Scan app asks which one.
 */
class OldBoxes
{
    public const QUIET = 60;

    public static function ready(): bool
    {
        return Schema::hasColumn('invoices', 'closed_at');
    }

    public static function days(): int
    {
        return max(30, (int) AppSetting::get('boxes.old_days', 120));
    }

    public static function auto(): bool
    {
        return (bool) AppSetting::get('boxes.old_auto', false);
    }

    /** Open boxes imported long ago with nothing done to them lately. */
    public static function query(): Builder
    {
        $quiet = now()->subDays(static::QUIET);

        return Invoice::query()
            ->where(fn ($q) => $q->where('is_delivered', false)->orWhereNull('is_delivered'))
            ->whereNull('closed_at')
            ->where('invoices.created_at', '<', now()->subDays(static::days()))
            ->whereNotExists(fn ($q) => $q->select(DB::raw(1))->from('box_events')->whereColumn('box_events.invoice_id', 'invoices.id')->where('box_events.created_at', '>=', $quiet))
            ->whereNotExists(fn ($q) => $q->select(DB::raw(1))->from('tripinvoices')->whereColumn('tripinvoices.invoice_id', 'invoices.id')
                ->where(fn ($w) => $w->where('tripinvoices.updated_at', '>=', $quiet)->orWhereExists(fn ($d) => $d->select(DB::raw(1))->from('deliverylogs')
                    ->whereColumn('deliverylogs.id', 'tripinvoices.deliverylog_id')->where('deliverylogs.is_active', true))))
            ->when(Schema::hasTable('whtripinvoices'), fn ($q) => $q->whereNotExists(fn ($w) => $w->select(DB::raw(1))->from('whtripinvoices')
                ->whereColumn('whtripinvoices.invoice_id', 'invoices.id')->where('whtripinvoices.updated_at', '>=', $quiet)));
    }

    public static function isOld(Invoice $i): bool
    {
        return static::ready() && static::query()->whereKey($i->id)->exists();
    }

    /** Close boxes (ids). Returns how many. Never a box on an open trip (the query checks). */
    public static function close(array $ids, ?User $by, string $note, bool $check = true): int
    {
        if (! static::ready() || ! $ids) {
            return 0;
        }
        $ids = $check ? static::query()->whereIn('invoices.id', $ids)->pluck('invoices.id')->all() : $ids;
        $n = 0;
        foreach (array_chunk($ids, 500) as $chunk) {
            $n += Invoice::query()->whereIn('id', $chunk)->whereNull('closed_at')
                ->update(['is_delivered' => true, 'closed_at' => now(), 'closed_by' => $by?->id, 'closed_note' => mb_substr($note, 0, 150), 'updated_at' => now()]);
            foreach ($chunk as $id) {
                BoxEvents::log((int) $id, 'closed', 'Closed: old open box', ['detail' => $note, 'user' => $by]);
            }
        }

        return $n;
    }

    public static function reopen(Invoice $i, ?User $by): bool
    {
        if (! static::ready() || ! $i->closed_at) {
            return false;
        }
        Invoice::query()->whereKey($i->id)->update(['is_delivered' => false, 'closed_at' => null, 'closed_by' => null, 'closed_note' => null, 'updated_at' => now()]);
        BoxEvents::log($i->id, 'closed', 'Opened again (was closed as an old box)', ['user' => $by]);

        return true;
    }

    /**
     * Boxes imported since $since whose number is also on another open box.
     *
     * @return array{old: Collection, new: Collection} pairs [new invoice, other invoice]
     */
    public static function sameNumberSince(\DateTimeInterface $since): array
    {
        $out = ['old' => collect(), 'new' => collect()];
        if (! static::ready()) {
            return $out;
        }
        $fresh = Invoice::query()->where('created_at', '>=', $since)->get(['id', 'invoice', 'location_code', 'container_id', 'created_at']);
        if ($fresh->isEmpty()) {
            return $out;
        }
        $others = Invoice::query()->whereIn('invoice', $fresh->pluck('invoice')->unique())->whereNotIn('id', $fresh->pluck('id'))
            ->where(fn ($q) => $q->where('is_delivered', false)->orWhereNull('is_delivered'))->whereNull('closed_at')
            ->get(['id', 'invoice', 'location_code', 'container_id', 'created_at'])->groupBy('invoice');
        if ($others->isEmpty()) {
            return $out;
        }
        $old = static::query()->whereIn('invoices.id', $others->flatten()->pluck('id'))->pluck('invoices.id')->flip();
        foreach ($fresh as $n) {
            foreach ($others->get($n->invoice, collect()) as $o) {
                $out[isset($old[$o->id]) ? 'old' : 'new']->push([$n, $o]);
            }
        }

        return $out;
    }

    /** Weekly (Monday): close the old open boxes when switched on. Returns how many. */
    public static function weekly(): int
    {
        if (! static::ready() || ! static::auto()) {
            return 0;
        }
        $n = static::close(static::query()->limit(5000)->pluck('invoices.id')->all(), null, 'Closed by itself: old open box (weekly)', false);
        AppSetting::put('boxes.old_last_auto', json_encode(['at' => now()->toDateTimeString(), 'n' => $n])); // settings keep text

        return $n;
    }
}
DISPATCH_FILE_END_1

# ---------------------------------------------------------------- app/Support/Connectors/DeliveredGuard.php
mkdir -p 'app/Support/Connectors'
cat > 'app/Support/Connectors/DeliveredGuard.php.ds-new' <<'DISPATCH_FILE_END_2'
<?php

namespace App\Support\Connectors;

use App\Models\AppSetting;
use App\Models\Connectors\ConnectorEvent;
use App\Models\Connectors\ConnectorLink;
use App\Models\Invoice;
use App\Models\User;
use App\Support\Boxes\OldBoxes;
use Filament\Notifications\Notification;
use Illuminate\Support\Facades\Cache;
use Throwable;

/**
 * Part 161 (board 170): the last safety check before the first status of an old box goes. If their CMS already
 * says Delivered, it is an old box with the same number as a new one.
 * Mode: off | watch (only counts what it would stop, nothing changes) | on (not sent, the old box closed, admins told).
 * When their CMS cannot be read, the status goes as before (never stuck).
 */
class DeliveredGuard
{
    public const OLD_DAYS = 60;

    public static function mode(): string
    {
        $m = (string) AppSetting::get('connectors.delivered_guard', 'watch');

        return in_array($m, ['off', 'watch', 'on'], true) ? $m : 'watch';
    }

    public static function looksDelivered(?string $status): bool
    {
        $s = strtolower(trim((string) $status));

        return $s !== '' && str_contains($s, 'deliver') && ! preg_match('/out for|reschedul|not deliver|undeliver|attempt|for delivery|to deliver/', $s);
    }

    /** Check the waiting statuses of one consolidator (a few per minute). Returns how many it would stop / stopped. */
    public static function check(ConnectorLink $link, int $max = 20): int
    {
        if (static::mode() === 'off' || ! $link->isPush()) {
            return 0;
        }
        $events = ConnectorEvent::query()->where('connector_link_id', $link->id)->where('state', 'ready')->whereNull('corrects')
            ->where('code', '!=', 'ds.delivered')->orderBy('id')->limit(200)->get();
        $n = 0;
        $asked = 0;
        foreach ($events as $e) {
            if ($asked >= $max || Cache::has('dguard:'.$e->id)) {
                continue;
            }
            Cache::put('dguard:'.$e->id, 1, now()->addDays(3));
            $inv = $e->invoice_id ? Invoice::query()->find($e->invoice_id) : null;
            if (! $inv || ! $inv->created_at || $inv->created_at->gt(now()->subDays(static::OLD_DAYS))) {
                continue; // a new box: nothing to check
            }
            $before = ConnectorEvent::query()->where('connector_link_id', $link->id)->where('invoice_id', $inv->id)
                ->where('id', '<', $e->id)->whereIn('state', ['sent', 'saved'])->exists();
            if ($before) {
                continue; // we already sent this box: not an old forgotten one
            }
            $asked++;
            try {
                $t = TheirTracking::box($inv, true);
            } catch (Throwable) {
                break; // their CMS does not answer: the statuses go as before
            }
            if (! $t['ok']) {
                break;
            }
            $newest = $t['ok'] && $t['found'] ? collect($t['rows'])->first() : null;
            if (! $newest || ! static::looksDelivered($newest['status'] ?? null)) {
                continue;
            }
            $n++;
            static::note($e, $inv, (string) ($newest['date'] ?? ''), $link);
        }

        return $n;
    }

    protected static function note(ConnectorEvent $e, Invoice $inv, string $date, ConnectorLink $link): void
    {
        $log = static::log();
        array_unshift($log, ['at' => now()->toDateTimeString(), 'box' => $inv->invoice, 'who' => $link->consolidatorName(), 'code' => $e->code,
            'delivered' => $date, 'mode' => static::mode()]);
        AppSetting::put('connectors.guard_log', json_encode(array_slice($log, 0, 50))); // settings keep text
        if (static::mode() !== 'on') {
            return; // watch: counted only, the status goes as before
        }
        $e->update(['state' => 'cancelled', 'message' => 'Not sent: delivered '.$date.' in their CMS (an old box with the same number?)']);
        OldBoxes::close([$inv->id], null, 'Delivered '.$date.' in their CMS: old box with the same number', false);
        $admins = User::where('is_active', true)->get()->filter(fn ($u) => $u->hasRole('super_admin'));
        if ($admins->isNotEmpty()) {
            Notification::make()->title('Status not sent: box already delivered')
                ->body($inv->invoice.' ('.$link->consolidatorName().') was delivered '.$date.' in their CMS. A newer box may have the same number. The old box is closed here.')
                ->warning()->icon('heroicon-o-shield-exclamation')
                ->actions([\Filament\Actions\Action::make('open')->label('Open the box')->url(url('/consolidator-tracking?box='.urlencode($inv->invoice)))])
                ->sendToDatabase($admins);
        }
    }

    /** For Dev › Health and the Old open boxes page. @return array{mode: string, count: int, last: ?array} */
    /** @return list<array<string, string>> */
    public static function log(): array
    {
        $v = AppSetting::get('connectors.guard_log');
        $v = is_string($v) ? json_decode($v, true) : $v;

        return is_array($v) ? $v : [];
    }

    public static function summary(): array
    {
        $log = static::log();

        return ['mode' => static::mode(), 'count' => count($log), 'last' => $log[0] ?? null, 'log' => $log];
    }
}
DISPATCH_FILE_END_2

# all new files go in place together (no half old, half new code while people work)
mv -f 'app/Filament/Pages/OldOpenBoxes.php.ds-new' 'app/Filament/Pages/OldOpenBoxes.php'
mv -f 'app/Support/Boxes/OldBoxes.php.ds-new' 'app/Support/Boxes/OldBoxes.php'
mv -f 'app/Support/Connectors/DeliveredGuard.php.ds-new' 'app/Support/Connectors/DeliveredGuard.php'

# Part 160: on the server the caches are not cleared here; they are replaced at the end, so pages stay fast
if php artisan list --raw 2>/dev/null | grep -q "^test "; then echo "▶ Clearing caches"; php artisan optimize:clear; php artisan filament:optimize-clear >/dev/null 2>&1 || true; else echo "▶ Caches stay on until they are replaced at the end"; fi
php artisan queue:restart >/dev/null 2>&1 || true   # the worker picks up the new code

echo "▶ Running the tests"
if php artisan list --raw 2>/dev/null | grep -q "^test "; then php artisan test --filter="OldOpenBoxesPart161" || echo "Some tests failed — send the red text for help."; else echo "  (tests skipped: the test tools are not installed here)"; fi

# Part 119: on the server, cache settings, routes, views and Filament again (faster pages). Never on a computer with the test tools.
echo "▶ Caching for speed"
if php artisan list --raw 2>/dev/null | grep -q "^test "; then echo "  (skipped here: only on the server)"; elif [ "${NO_CACHE:-0}" = 1 ]; then echo "  (left off: see above)"; else
  # Part 156: 512 MB (the command line has 128 MB), one more try after 5 s, and the error shown when it still fails
  ds_cache() { php -d memory_limit=512M artisan optimize >/tmp/ds-cache.log 2>&1 && php -d memory_limit=512M artisan filament:optimize >>/tmp/ds-cache.log 2>&1 && php -d memory_limit=512M artisan route:list >/dev/null 2>>/tmp/ds-cache.log; }
  if ds_cache || { sleep 5; ds_cache; }; then echo "  ✓ settings, routes, views and Filament cached"
  else php artisan optimize:clear >/dev/null 2>&1 || true; php artisan filament:optimize-clear >/dev/null 2>&1 || true; echo "  ⚠ caching did not work, so it is left off (it turns on by itself within 5 minutes). Why:"; grep -iE "error|exception|exhausted|fail" /tmp/ds-cache.log | head -3 | cut -c1-200 || true; fi
fi

echo
echo "✓ Done. Backup: $BACKUP"
