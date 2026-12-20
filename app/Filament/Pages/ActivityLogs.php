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
