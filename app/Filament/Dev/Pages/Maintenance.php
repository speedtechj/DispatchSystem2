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
    use \Livewire\WithFileUploads;

    /** Part 83 (board 119): Fix columns from manifest. */
    public string $fixSearch = '';

    public ?int $fixContainer = null;

    public $fixFile = null;

    public ?string $fixPath = null;

    public ?string $fixName = null;

    /** @var list<string> */
    public array $fixHeaders = [];

    public $fixInvoiceCol = null;

    public $fixReceiverCol = null;

    /** @var array<string, ?int> */
    public array $fixMap = [];

    /** @var array<string, bool> */
    public array $fixOn = [];

    public ?array $fixPlan = null;

    public bool $fixOnlyChanges = false;

    public ?array $fixDone = null;

    public function pickFixContainer(int $id): void
    {
        $this->fixContainer = $id;
        $this->fixPlan = null;
        $this->fixDone = null;
    }

    public function updatedFixFile(): void
    {
        $this->validate(['fixFile' => 'required|file|max:20480']);
        $ext = strtolower($this->fixFile->getClientOriginalExtension());
        try {
            $this->fixName = $this->fixFile->getClientOriginalName();
            $this->fixPath = $this->fixFile->storeAs('fix-columns', now()->format('YmdHis').'-'.\Illuminate\Support\Str::random(6).'.'.$ext, 'local');
            $read = \App\Support\Manifest\FixColumns::read(\Illuminate\Support\Facades\Storage::disk('local')->path($this->fixPath), $ext);
        } catch (\Throwable $e) {
            $this->fixPath = null;
            Notification::make()->title('Could not read the file')->body($e->getMessage())->danger()->send();

            return;
        }
        $this->fixHeaders = $read['headers'];
        $g = \App\Support\Manifest\FixColumns::guess($read['headers']);
        $this->fixInvoiceCol = $g['invoice'];
        $this->fixReceiverCol = $g['receiver_name'];
        foreach (array_keys(\App\Support\Manifest\FixColumns::FIELDS) as $f) {
            $this->fixMap[$f] = $g[$f] ?? null;
            $this->fixOn[$f] = in_array($f, \App\Support\Manifest\FixColumns::DEFAULT_ON, true);
        }
        $this->fixPlan = null;
        $this->fixDone = null;
        $this->fixFile = null;
    }

    /** @return array{0: ?\App\Models\Container, 1: array} */
    protected function fixBuild(): array
    {
        $c = $this->fixContainer ? \App\Models\Container::find($this->fixContainer) : null;
        $map = collect($this->fixOn)->filter()->keys()->mapWithKeys(fn ($f) => [$f => $this->fixMap[$f] ?? null])->filter(fn ($v) => $v !== null && $v !== '')->map(fn ($v) => (int) $v)->all();
        if (! $c || ! $this->fixPath || $this->fixInvoiceCol === null || $this->fixInvoiceCol === '' || ! $map) {
            return [$c, []];
        }
        $ext = pathinfo($this->fixPath, PATHINFO_EXTENSION);
        $rows = \App\Support\Manifest\FixColumns::read(\Illuminate\Support\Facades\Storage::disk('local')->path($this->fixPath), $ext)['rows'];

        return [$c, \App\Support\Manifest\FixColumns::plan($c, $rows, (int) $this->fixInvoiceCol, $this->fixReceiverCol === null || $this->fixReceiverCol === '' ? null : (int) $this->fixReceiverCol, $map)];
    }

    public function previewFix(): void
    {
        [$c, $plan] = $this->fixBuild();
        if (! $plan) {
            Notification::make()->title('Pick the container, the file, the invoice column and at least one column to fix.')->warning()->send();

            return;
        }
        $this->fixPlan = $plan;
        $this->fixDone = null;
    }

    public function applyFix(): void
    {
        [$c, $plan] = $this->fixBuild();
        if (! $plan || ! $this->fixPlan) {
            return;
        }
        $n = \App\Support\Manifest\FixColumns::apply($c, $plan, \Illuminate\Support\Facades\Auth::user(), (string) $this->fixName);
        $this->fixDone = ['n' => $n, 'fields' => collect($this->fixOn)->filter()->keys()->map(fn ($f) => \App\Support\Manifest\FixColumns::FIELDS[$f])->join(' and '),
            'file' => $this->fixName, 'by' => \Illuminate\Support\Facades\Auth::user()?->first_name, 'at' => now()->format('g:i A')];
        $this->fixPlan = null;
        Notification::make()->title($n.' boxes fixed')->success()->send();
    }

    protected string $view = 'filament.dev.maintenance';

    protected static string|BackedEnum|null $navigationIcon = Heroicon::OutlinedWrenchScrewdriver;

    protected static ?string $navigationLabel = 'Maintenance at accounts';

    protected static ?string $title = 'Maintenance at accounts';

    protected static ?string $slug = 'maintenance';

    protected static ?int $navigationSort = 4;

    /** Part 92 (board 127): Hide old trips: one date, and where (blank = show all). */
    public ?string $oldFrom = null;

    /** @var array<string, bool> */
    public array $oldWhere = [];

    public bool $oldLoaded = false;

    protected function loadOldTrips(): void
    {
        if ($this->oldLoaded) {
            return;
        }
        $this->oldFrom = \App\Support\Trips\ScanTrips::from()?->toDateString();
        $on = \App\Support\Trips\ScanTrips::groups();
        foreach (array_keys(\App\Support\Trips\ScanTrips::allGroups()) as $g) {
            $this->oldWhere[$g] = in_array($g, $on, true);
        }
        $this->oldLoaded = true;
    }

    public function saveOldTrips(): void
    {
        $this->validate(['oldFrom' => 'nullable|date']);
        \App\Support\Trips\ScanTrips::save($this->oldFrom ?: null, array_keys(array_filter($this->oldWhere)), array_keys(\App\Support\Trips\ScanTrips::allGroups()));
        Dev::log('tool', ['tool' => 'hide_old_trips', 'from' => $this->oldFrom, 'where' => array_keys(array_filter($this->oldWhere))]);
        Notification::make()->title($this->oldFrom ? 'Saved · trips made before '.\Illuminate\Support\Carbon::parse($this->oldFrom)->format('M j, Y').' are hidden' : 'Saved · every trip shows')->success()->send();
    }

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
        $this->loadOldTrips();

        return [
            'oldGroups' => \App\Support\Trips\ScanTrips::allGroups(),
            'oldHidden' => $this->oldFrom ? \App\Support\Trips\ScanTrips::hidden($this->oldFrom) : null,
            'oldOpen' => $this->oldFrom ? \App\Support\Trips\ScanTrips::stillOpen($this->oldFrom) : null,
            'fixContainers' => \App\Models\Container::query()->when(trim($this->fixSearch) !== '', fn ($q) => $q->where('container_no', 'like', '%'.trim($this->fixSearch).'%'))
                ->with(['consolidator:id,company_name'])->withCount('invoices')->latest('id')->take(6)->get(),
            'fixPicked' => $this->fixContainer ? \App\Models\Container::withCount('invoices')->find($this->fixContainer) : null,
            'staleChecked' => rescue(fn () => ($v = \App\Models\AppSetting::get('dev.stale_checked')) ? \Illuminate\Support\Carbon::parse($v)->format('M j · g:i A') : null, null, false),
            'failed' => Schema::hasTable('failed_jobs') ? DB::table('failed_jobs')->count() : 0,
            'canDemo' => static::canDemo(),
            'devs' => Dev::ready() ? User::where('is_developer', true)->orderBy('email')->get(['id', 'email', 'first_name', 'is_active', 'updated_at']) : collect(),
        ];
    }
}
