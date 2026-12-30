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
