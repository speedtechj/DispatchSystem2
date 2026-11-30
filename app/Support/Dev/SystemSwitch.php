<?php

namespace App\Support\Dev;

use App\Models\AppSetting;
use App\Models\Deliverylog;
use App\Models\Tripinvoice;
use App\Models\User;
use Filament\Notifications\Notification;
use Illuminate\Support\Facades\Schema;

/**
 * Part 49 (board 91): the whole system off, from the Developer panel.
 * Off = every panel shows the maintenance page and the scheduler stops; the Developer panel stays open.
 * "after" = it turns off by itself once the trips on the road are back.
 */
class SystemSwitch
{
    public const KEY = 'system.off';

    public const MESSAGE = 'May inaayos kami sa system. Pasensya na sa abala. Huwag munang mag-scan o mag-deliver.';

    /** @return array{mode: string, message: string, until: ?string, reason: string, by: ?int, at: ?string} */
    public static function state(): array
    {
        $v = AppSetting::get(self::KEY);
        $v = is_string($v) ? json_decode($v, true) : (is_array($v) ? $v : null);

        return ($v ?? []) + ['mode' => 'on', 'message' => self::MESSAGE, 'until' => null, 'reason' => '', 'by' => null, 'at' => null];
    }

    public static function isOff(): bool
    {
        if (! Schema::hasTable('app_settings')) {
            return false;
        }
        $s = static::state();
        if ($s['mode'] === 'pending' && static::onRoad()['trips'] === 0) {
            // "after today's trips": the last truck is back, so the system goes off now
            static::save(['mode' => 'off', 'at' => now()->toIso8601String()] + $s);
            Dev::log('system_off', ['reason' => $s['reason'], 'auto' => true], 'done', $s['by'] ? User::find($s['by']) : null);
            static::tellOffice('Naka-off na ang system', $s['message']);

            return true;
        }

        return $s['mode'] === 'off';
    }

    public static function isPending(): bool
    {
        return static::state()['mode'] === 'pending';
    }

    /** Trips out now (taken, not back) and the boxes still on them. @return array{trips: int, boxes: int} */
    public static function onRoad(): array
    {
        if (! Schema::hasColumn('deliverylogs', 'taken_at')) {
            return ['trips' => 0, 'boxes' => 0];
        }
        $ids = Deliverylog::whereNotNull('taken_at')->whereNull('back_at')->whereNull('closed_at')->where('taken_at', '>=', now()->subDay())->pluck('id');
        $boxes = $ids->isEmpty() ? 0 : Tripinvoice::where(fn ($q) => $q->whereIn('deliverylog_id', $ids)->orWhereIn('deliveryloghub_id', $ids))
            ->where('is_loaded', true)->where(fn ($q) => $q->where('is_delivered', false)->orWhereNull('is_delivered'))->count();

        return ['trips' => $ids->count(), 'boxes' => $boxes];
    }

    public static function turnOff(User $by, string $reason, ?string $message = null, ?string $until = null, bool $afterTrips = false): void
    {
        $mode = $afterTrips && static::onRoad()['trips'] > 0 ? 'pending' : 'off';
        static::save(['mode' => $mode, 'message' => trim((string) $message) ?: self::MESSAGE, 'until' => $until ?: null, 'reason' => $reason, 'by' => $by->id, 'at' => now()->toIso8601String()]);
        Dev::log($mode === 'off' ? 'system_off' : 'system_pending', ['reason' => $reason, 'until' => $until], 'done', $by);
        static::tellOffice($mode === 'off' ? 'Naka-off ang system' : 'Mag-o-off ang system pagkatapos ng mga trip ngayong araw', $reason);
    }

    public static function turnOn(?User $by, string $why = ''): void
    {
        $s = static::state();
        static::save(['mode' => 'on', 'at' => now()->toIso8601String(), 'by' => $by?->id] + $s);
        Dev::log('system_on', ['reason' => $why], 'done', $by);
        static::tellOffice('Bukas na ulit ang system', $why ?: 'Puwede nang mag-scan at mag-deliver.');
    }

    protected static function save(array $s): void
    {
        AppSetting::put(self::KEY, json_encode($s));
    }

    /** Every on and off is told in the bell of the office: nothing is switched in secret. */
    protected static function tellOffice(string $title, string $body): void
    {
        try {
            $office = User::where('is_admin', true)->where('is_active', true)->whereHas('panelcategory', fn ($q) => $q->where('code', 'adm'))->get();
            Notification::make()->title($title)->body($body.' · Developer')->warning()->sendToDatabase($office);
        } catch (\Throwable $e) {
            report($e);
        }
    }
}
