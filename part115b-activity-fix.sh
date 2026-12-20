#!/usr/bin/env bash
#
# Dispatch System — Part 115b: Activity page fix
# Only the files changed in this step; the rest of your project is left as it is.
#
#   cd /var/www/vhosts/icargoxpress.net/wmsv2.icargoxpress.net   (or your project folder)
#   bash part115b-activity-fix.sh

set -euo pipefail
[ -f artisan ] || { echo "Run this from inside your DispatchSystem project folder (the one with 'artisan')."; exit 1; }

STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP="../DispatchSystem-backup-$STAMP.tar.gz"
echo "▶ Backing up the project to $BACKUP"
tar -czf "$BACKUP" --exclude=vendor --exclude=node_modules --exclude=storage/logs .

echo "▶ Writing 2 files"

# ---------------------------------------------------------------- app/Filament/Pages/ActivityLogs.php
mkdir -p 'app/Filament/Pages'
cat > 'app/Filament/Pages/ActivityLogs.php' <<'DISPATCH_FILE_END_0'
<?php

namespace App\Filament\Pages;

use App\Models\Activity\ActivityLog;
use App\Models\Logistichub;
use App\Support\Activity\Activity;
use BackedEnum;
use Filament\Actions\Action;
use Filament\Pages\Page;
use Filament\Support\Icons\Heroicon;
use Filament\Tables\Columns\TextColumn;
use Filament\Tables\Concerns\InteractsWithTable;
use Filament\Tables\Contracts\HasTable;
use Filament\Tables\Filters\SelectFilter;
use Filament\Tables\Table;
use Illuminate\Support\Facades\Auth;
use Symfony\Component\HttpFoundation\StreamedResponse;
use UnitEnum;

/** Part 115 (board 147): Activity, what each hub (and the office for a hub) did. Read only. */
class ActivityLogs extends Page implements HasTable
{
    use InteractsWithTable;

    protected string $view = 'filament.activity.log';

    protected static string|UnitEnum|null $navigationGroup = 'Settings';

    protected static string|BackedEnum|null $navigationIcon = Heroicon::OutlinedClipboardDocumentList;

    protected static ?string $navigationLabel = 'Activity';

    protected static ?string $title = 'Activity';

    protected static ?string $slug = 'activity';

    protected static ?int $navigationSort = 94;

    public static function canAccess(): bool
    {
        $u = Auth::user();

        return Activity::ready() && $u && ($u->is_admin || $u->hasRole('super_admin'));
    }

    public function table(Table $table): Table
    {
        $hubs = Logistichub::orderBy('hub_name')->pluck('hub_name', 'id');

        return $table
            ->query(ActivityLog::query())
            ->defaultSort('id', 'desc')
            ->paginated([25, 50, 100])
            ->columns([
                TextColumn::make('created_at')->label('When')->dateTime('M j, g:i A')->sortable(),
                TextColumn::make('user_name')->label('Who')->searchable()
                    ->formatStateUsing(fn ($state, ActivityLog $r) => $r->who())
                    ->description(fn (ActivityLog $r) => ($r->hub_id && $r->user_hub_id && (int) $r->hub_id !== (int) $r->user_hub_id ? 'for ' : '').($hubs[$r->hub_id] ?? $hubs[$r->user_hub_id] ?? '')),
                TextColumn::make('kind')->label('Kind')->badge()
                    ->formatStateUsing(fn ($state) => ActivityLog::KINDS[$state] ?? $state)
                    ->color(fn ($state, ActivityLog $r) => $r->action === 'deleted' ? 'danger' : ($r->hub_id && $r->user_hub_id && (int) $r->hub_id !== (int) $r->user_hub_id ? 'warning' : ($state === 'box' ? 'info' : 'gray'))),
                TextColumn::make('label')->label('What changed')->wrap()->searchable()
                    ->formatStateUsing(fn ($state, ActivityLog $r) => $r->whatChanged()),
            ])
            ->recordUrl(fn (ActivityLog $r) => match (true) {
                (bool) $r->trip_id => rescue(fn () => Trip::getUrl(['trip' => $r->trip_id]), null, false),
                $r->subject_type === 'box' && $r->subject_id => rescue(fn () => BoxHistory::getUrl(['code' => \App\Models\Invoice::whereKey($r->subject_id)->value('invoice')]), null, false),
                default => null,
            })
            ->filters([
                SelectFilter::make('hub')->label('Hub')->options($hubs->all())
                    ->query(fn ($query, array $data) => filled($data['value'] ?? null) ? $query->where(fn ($q) => $q->where('hub_id', $data['value'])->orWhere(fn ($q) => $q->whereNull('hub_id')->where('user_hub_id', $data['value']))) : $query),
                SelectFilter::make('user_id')->label('Who')->searchable()
                    ->options(fn () => ActivityLog::query()->whereNotNull('user_id')->distinct()->orderBy('user_name')->pluck('user_name', 'user_id')->all()),
                SelectFilter::make('kind')->label('Kind')->options(ActivityLog::KINDS),
                SelectFilter::make('when')->label('When')->default('week')
                    ->options(['today' => 'Today', 'week' => 'Last 7 days', 'month' => 'Last 30 days', 'all' => 'All'])
                    ->query(fn ($query, array $data) => match ($data['value'] ?? 'week') {
                        'today' => $query->whereDate('created_at', today()),
                        'month' => $query->where('created_at', '>=', now()->subDays(30)),
                        'all' => $query,
                        default => $query->where('created_at', '>=', now()->subDays(7)),
                    }),
            ], layout: \Filament\Tables\Enums\FiltersLayout::AboveContent)
            ->headerActions([
                Action::make('csv')->label('Export CSV')->icon('heroicon-o-arrow-down-tray')->color('gray')
                    ->action(fn () => $this->csv()),
            ]);
    }

    protected function csv(): StreamedResponse
    {
        $rows = $this->getFilteredSortedTableQuery()->limit(20000)->get();
        $hubs = Logistichub::pluck('hub_name', 'id');

        return response()->streamDownload(function () use ($rows, $hubs) {
            $out = fopen('php://output', 'w');
            fputcsv($out, ['When', 'Who', 'Hub', 'For hub', 'Kind', 'What changed']);
            foreach ($rows as $r) {
                fputcsv($out, [$r->created_at?->format('Y-m-d H:i'), $r->who(), $hubs[$r->user_hub_id] ?? '', $hubs[$r->hub_id] ?? '',
                    ActivityLog::KINDS[$r->kind] ?? $r->kind, $r->whatChanged()]);
            }
            fclose($out);
        }, 'activity-'.now()->format('Ymd-His').'.csv', ['Content-Type' => 'text/csv']);
    }
}
DISPATCH_FILE_END_0

# ---------------------------------------------------------------- tests/Feature/ActivityPart115Test.php
mkdir -p 'tests/Feature'
cat > 'tests/Feature/ActivityPart115Test.php' <<'DISPATCH_FILE_END_1'
<?php

use App\Models\Activity\ActivityLog;
use App\Models\Deliverylog;
use App\Models\Logistichub;
use App\Models\Truck;
use App\Models\User;
use App\Support\Activity\Activity;
use App\Support\TripFlow;
use Database\Seeders\DemoSeeder;
use Filament\Facades\Filament;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Livewire\Livewire;

uses(RefreshDatabase::class);

/** Part 115 (board 147): Activity writes down what changed, with from → to. */
beforeEach(function () {
    $this->seed(DemoSeeder::class);
    Activity::forget();
    $this->admin = User::where('email', 'admin@example.com')->firstOrFail();
    $this->actingAs($this->admin);
    Filament::setCurrentPanel(Filament::getPanel('admin'));
    $this->trip = Deliverylog::firstOrFail();
});

it('writes trip and truck changes with from and to, and skips fields it does not watch', function () {
    $before = ActivityLog::count();
    $this->trip->update(['is_lock' => ! $this->trip->is_lock]);
    $line = ActivityLog::latest('id')->first();
    expect($line->kind)->toBe('trip')->and($line->trip_id)->toBe($this->trip->id)
        ->and($line->changes[0]['field'])->toBe('Locked')->and($line->user_name)->toBe($this->admin->full_name);

    $truck = Truck::firstOrFail();
    $cap = (int) $truck->capacity + 7;
    $truck->update(['capacity' => $cap]);
    $line = ActivityLog::where('subject_type', 'truck')->where('subject_id', $truck->id)->latest('id')->first();
    expect($line?->whatChanged())->toContain('Capacity')->toContain((string) $cap);

    $n = ActivityLog::count();
    $this->trip->touch();
    expect(ActivityLog::count())->toBe($n)->and($n)->toBeGreaterThan($before);
});

it('marks what the office did for another hub', function () {
    $other = Logistichub::where('id', '!=', $this->admin->logistichub_id)->value('id');
    if (! $other) {
        $h = Logistichub::findOrFail($this->admin->logistichub_id)->replicate();
        $h->save();
        $other = $h->id;
    }
    $this->trip->forceFill(['logistichub_id' => $other])->saveQuietly();
    $this->trip->update(['is_lock' => ! $this->trip->is_lock]);
    expect(ActivityLog::latest('id')->first()->who())->toContain('(office)');
});

it('writes the crew change and shows the Activity page and the trip history', function () {
    if (TripFlow::ready()) {
        $driver = User::where('email', 'driver@example.com')->firstOrFail();
        TripFlow::setCrew($this->trip, [$driver->id]);
        TripFlow::setCrew($this->trip, []);
        expect(ActivityLog::where('kind', 'crew')->where('trip_id', $this->trip->id)->count())->toBeGreaterThanOrEqual(1);
    }
    $this->trip->update(['is_lock' => ! $this->trip->is_lock]);
    Livewire::test(\App\Filament\Pages\ActivityLogs::class)->assertOk()->assertSee('Trip '.$this->trip->trip_number);
});
DISPATCH_FILE_END_1

echo "▶ Clearing caches"
php artisan optimize:clear
php artisan queue:restart >/dev/null 2>&1 || true   # the worker picks up the new code

echo "▶ Running the tests"
if php artisan list --raw 2>/dev/null | grep -q "^test "; then php artisan test --filter="ActivityPart115Test" || echo "Some tests failed — send the red text for help."; else echo "  (tests skipped: the test tools are not installed here)"; fi

echo
echo "✓ Done. Backup: $BACKUP"
