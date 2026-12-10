<?php

namespace App\Support\Dev;

use App\Models\AppSetting;
use App\Models\User;
use Filament\Notifications\Notification;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schema;

/**
 * Part 71 (board 106): Test mode on and off by hand. While it is on, the scheduler does not send statuses
 * to the consolidators or SMS to customers, so test data never reaches them. A Test refresh still turns it
 * on, and the last refresh (go-live) still turns it off.
 */
class TestMode
{
    public static function on(): bool
    {
        return DbRefresh::testMode();
    }

    /** What it holds back now. @return array{links: int, hold: int, waiting: int} */
    public static function holding(): array
    {
        $links = Schema::hasTable('connector_links') ? DB::table('connector_links')->whereNotNull('key_id')->where('state', '!=', 'off')->count() : 0;
        $ev = Schema::hasTable('connector_events');

        return ['links' => $links, 'hold' => $ev ? DB::table('connector_events')->where('state', 'hold')->count() : 0,
            'waiting' => $ev ? DB::table('connector_events')->whereIn('state', ['ready', 'retry'])->count() : 0];
    }

    /** When it was turned on (the last Test refresh or the last "on" by hand). */
    public static function since(): ?string
    {
        return AppSetting::get('dev.test_mode_at');
    }

    public static function turnOff(?User $by, string $where = 'Developer'): void
    {
        AppSetting::put('dev.test_mode', false);
        AppSetting::put('dev.test_mode_at', null);
        // the connections the Test refresh paused go again
        if (Schema::hasTable('connector_links')) {
            $ids = array_map('intval', (array) json_decode((string) AppSetting::get('dev.paused_links', '[]'), true));
            $ids && DB::table('connector_links')->whereIn('id', $ids)->update(['paused_at' => null]);
            AppSetting::put('dev.paused_links', '[]');
        }
        Dev::log('system_test_off', ['reason' => 'Test mode off · '.$where], 'done', $by);
        static::tellOffice('Test mode OFF', 'Tuloy na ang pagpapadala ng status sa mga consolidator at ng SMS · '.($by?->first_name ?? $where));
    }

    public static function turnOn(?User $by, string $where = 'Developer'): void
    {
        AppSetting::put('dev.test_mode', true);
        AppSetting::put('dev.test_mode_at', now()->toIso8601String());
        Dev::log('system_test_on', ['reason' => 'Test mode on · '.$where], 'done', $by);
        static::tellOffice('Test mode ON', 'Hindi muna nagpapadala ng status sa mga consolidator at ng SMS · '.($by?->first_name ?? $where));
    }

    protected static function tellOffice(string $title, string $body): void
    {
        try {
            $office = User::where('is_admin', true)->where('is_active', true)->whereHas('panelcategory', fn ($q) => $q->where('code', 'adm'))->get();
            Notification::make()->title($title)->body($body)->warning()->sendToDatabase($office);
        } catch (\Throwable $e) {
            report($e);
        }
    }
}
