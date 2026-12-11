<?php

namespace App\Filament\Dev\Pages;

use App\Filament\Dev\Concerns\DevOnly;
use App\Models\Invoice;
use App\Models\User;
use App\Support\Dev\Dev;
use BackedEnum;
use Filament\Notifications\Notification;
use Filament\Pages\Page;
use Filament\Support\Icons\Heroicon;
use Illuminate\Support\Facades\Artisan;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schema;

/** Part 49 (board 91, Maintenance at accounts). */
class Maintenance extends Page
{
    use DevOnly;

    protected string $view = 'filament.dev.maintenance';

    protected static string|BackedEnum|null $navigationIcon = Heroicon::OutlinedWrenchScrewdriver;

    protected static ?string $navigationLabel = 'Maintenance at accounts';

    protected static ?string $title = 'Maintenance at accounts';

    protected static ?string $slug = 'maintenance';

    protected static ?int $navigationSort = 4;

    /** Part 81 (board 118): Clean old trips. Check first (nothing changes), then Fix. */
    public ?array $stale = null;

    public ?array $staleDone = null;

    public function checkStale(): void
    {
        $this->stale = \App\Support\Trips\StaleTrips::check();
        $this->staleDone = null;
        \App\Models\AppSetting::put('dev.stale_checked', now()->toIso8601String());
    }

    public function fixStale(): void
    {
        if (! $this->stale) {
            Notification::make()->title('Check old trips first.')->warning()->send();

            return;
        }
        $this->staleDone = \App\Support\Trips\StaleTrips::fix(\Illuminate\Support\Facades\Auth::user());
        $this->staleDone['by'] = \Illuminate\Support\Facades\Auth::user()?->first_name;
        $this->staleDone['at'] = now()->format('g:i A');
        $this->staleDone['office'] = $this->stale['office'] ?? 0;
        $this->stale = null;
        Notification::make()->title($this->staleDone['total'].' fixed')->body('Backup: '.$this->staleDone['file'])->success()->send();
    }

    public function clearCache(): void
    {
        Artisan::call('optimize:clear');
        if (app()->environment('production')) {
            Artisan::call('optimize');
        }
        Dev::log('tool', ['tool' => 'clear_cache']);
        Notification::make()->title('Na-clear ang cache.')->success()->send();
    }

    public function retryFailed(): void
    {
        $n = Schema::hasTable('failed_jobs') ? DB::table('failed_jobs')->count() : 0;
        if ($n) {
            Artisan::call('queue:retry', ['id' => ['all']]);
        }
        Dev::log('tool', ['tool' => 'retry_failed', 'n' => $n]);
        Notification::make()->title($n ? $n.' job ang ibinalik sa queue.' : 'Walang bumagsak na job.')->success()->send();
    }

    /** Demo data: local only, and only in an empty database (a fresh Mac install). */
    public static function canDemo(): bool
    {
        return app()->environment('local') && Schema::hasTable('invoices') && Invoice::count() === 0;
    }

    public function demo(): void
    {
        abort_unless(static::canDemo(), 403);
        Artisan::call('db:seed', ['--class' => 'Database\\Seeders\\DemoSeeder', '--force' => true]);
        Dev::log('tool', ['tool' => 'demo_data']);
        Notification::make()->title('Nailagay ang demo data. Password ng lahat: password')->success()->send();
    }

    protected function getViewData(): array
    {
        return [
            'staleChecked' => rescue(fn () => ($v = \App\Models\AppSetting::get('dev.stale_checked')) ? \Illuminate\Support\Carbon::parse($v)->format('M j · g:i A') : null, null, false),
            'failed' => Schema::hasTable('failed_jobs') ? DB::table('failed_jobs')->count() : 0,
            'canDemo' => static::canDemo(),
            'devs' => Dev::ready() ? User::where('is_developer', true)->orderBy('email')->get(['id', 'email', 'first_name', 'is_active', 'updated_at']) : collect(),
        ];
    }
}
