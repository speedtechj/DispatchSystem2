#!/usr/bin/env bash
#
# Dispatch System — Part 122: transfer trip Mark as loaded
# Only the files changed in this step; the rest of your project is left as it is.
#
#   cd /var/www/vhosts/icargoxpress.net/wmsv2.icargoxpress.net   (or your project folder)
#   bash part122-mark-loaded.sh

set -euo pipefail
[ -f artisan ] || { echo "Run this from inside your DispatchSystem project folder (the one with 'artisan')."; exit 1; }

STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP="../DispatchSystem-backup-$STAMP.tar.gz"
echo "▶ Backing up the project to $BACKUP"
tar -czf "$BACKUP" --exclude=vendor --exclude=node_modules --exclude=storage/logs .

echo "▶ Writing 5 files"

# ---------------------------------------------------------------- app/Filament/Shared/Trips/TripRulesPage.php
mkdir -p 'app/Filament/Shared/Trips'
cat > 'app/Filament/Shared/Trips/TripRulesPage.php' <<'DISPATCH_FILE_END_0'
<?php

namespace App\Filament\Shared\Trips;

use App\Support\Trips\TripRules;
use Filament\Pages\Page;
use Illuminate\Contracts\Support\Htmlable;
use Illuminate\Support\Facades\Auth;

/** Settings → Trip rules: who can bypass each rule, and the reasons the crew picks from. */
class TripRulesPage extends Page
{
    protected string $view = 'filament.trips.rules';

    protected static ?string $slug = 'trip-rules';

    protected static ?string $title = 'Trip rules';

    protected static string|\BackedEnum|null $navigationIcon = 'heroicon-o-scale';

    public string $newReason = '';

    public static function canAccess(): bool
    {
        return TripRules::ready() && TripRules::isOffice(Auth::user());
    }

    public function getHeading(): string|Htmlable
    {
        return '';
    }

    public function setLevel(string $rule, string $level): void
    {
        TripRules::setLevel($rule, $level);
    }

    /** Part 122 (board 154) */
    public function setMarkLoaded(string $level): void
    {
        \App\Support\Transfers\MarkLoaded::setLevel($level);
    }

    public function toggleAutoLock(): void
    {
        \App\Support\Trips\TripLock::setAutoOnTake(! \App\Support\Trips\TripLock::autoOnTake());
    }

    public function addReason(): void
    {
        if (trim($this->newReason) !== '') {
            TripRules::setReasons(array_merge(TripRules::reasons(), [$this->newReason]));
            $this->newReason = '';
        }
    }

    public function removeReason(int $i): void
    {
        $r = TripRules::reasons();
        unset($r[$i]);
        TripRules::setReasons($r ?: TripRules::DEFAULT_REASONS);
    }

    protected function getViewData(): array
    {
        return [
            'rules' => collect(TripRules::RULES)->map(fn ($r, $k) => ['key' => $k, 'title' => $r[0], 'sub' => $r[1], 'level' => TripRules::level($k)]),
            'levels' => TripRules::LEVELS, 'reasons' => TripRules::reasons(), 'autoLock' => \App\Support\Trips\TripLock::autoOnTake(),
            'markLoaded' => \App\Support\Transfers\MarkLoaded::level(), 'markLevels' => \App\Support\Transfers\MarkLoaded::LEVELS,
        ];
    }
}
DISPATCH_FILE_END_0

# ---------------------------------------------------------------- app/Filament/Warehouse/Resources/Whdeliverylogs/RelationManagers/WhtripinvoicesRelationManager.php
mkdir -p 'app/Filament/Warehouse/Resources/Whdeliverylogs/RelationManagers'
cat > 'app/Filament/Warehouse/Resources/Whdeliverylogs/RelationManagers/WhtripinvoicesRelationManager.php' <<'DISPATCH_FILE_END_1'
<?php

namespace App\Filament\Warehouse\Resources\Whdeliverylogs\RelationManagers;

use App\Filament\Actions\BulkPrintReceipts;
use App\Filament\Exports\WhtripinvoiceExporter;
use App\Filament\Warehouse\Pages\Routeinvoice;
use App\Models\Consolidator;
use App\Models\Invoice;
use App\Models\Whdeliverylog;
use Filament\Actions\Action;
use Filament\Actions\BulkAction;
use Filament\Actions\BulkActionGroup;
use Filament\Actions\DeleteAction;
use Filament\Actions\DissociateAction;
use Filament\Actions\EditAction;
use Filament\Actions\ExportAction;
use Filament\Forms\Components\Select;
use Filament\Forms\Components\TextInput;
use Filament\Notifications\Notification;
use Filament\Resources\RelationManagers\RelationManager;
use Filament\Schemas\Schema;
use Filament\Support\Icons\Heroicon;
use Filament\Tables\Columns\IconColumn;
use Filament\Tables\Columns\TextColumn;
use Filament\Tables\Enums\RecordActionsPosition;
use Filament\Tables\Filters\SelectFilter;
use Filament\Tables\Grouping\Group;
use Filament\Tables\Table;
use Illuminate\Database\Eloquent\Builder;
use Illuminate\Database\Eloquent\Collection;
use Illuminate\Database\Eloquent\Model;
use Illuminate\Support\Facades\Auth;

class WhtripinvoicesRelationManager extends RelationManager
{
    protected static string $relationship = 'whtripinvoices';

    // Part 97 (board 132d): was “Whtripinvoices”
    protected static ?string $title = 'Boxes on this trip';

    /** All · Not loaded · Loaded · Received · Missing (loaded, not received). */
    public function getTabs(): array
    {
        $base = fn () => \App\Models\Whtripinvoice::where('whdeliverylog_id', $this->ownerRecord->id);
        $not = fn ($q) => $q->where(fn ($w) => $w->where('is_unloaded', false)->orWhereNull('is_unloaded'));
        $tabs = [
            'all' => ['All', fn ($q) => $q],
            'not_loaded' => ['Not loaded', fn ($q) => $q->where(fn ($w) => $w->where('is_loaded', false)->orWhereNull('is_loaded'))],
            'loaded' => ['Loaded', fn ($q) => $q->where('is_loaded', true)],
            'received' => ['Received', fn ($q) => $q->where('is_unloaded', true)],
            'missing' => ['Missing', fn ($q) => $not($q->where('is_loaded', true))],
        ];

        return collect($tabs)->mapWithKeys(fn ($t, $k) => [$k => \Filament\Schemas\Components\Tabs\Tab::make($t[0])
            ->badge(fn () => $t[1]($base())->count())->badgeColor($k === 'missing' ? 'danger' : 'gray')
            ->modifyQueryUsing(fn (Builder $query) => $t[1]($query))])->all(); // Part 97b: Filament passes it by the name $query
    }

    public function form(Schema $schema): Schema
    {
        return $schema
            ->components([
                TextInput::make('id')
                    ->required()
                    ->maxLength(255),
            ]);
    }

    public function table(Table $table): Table
    {
        return $table
            ->defaultGroup('invoice.receiver_city') // Part 97: by place, as the other warehouse receives them
            ->groups([
                Group::make('invoice.receiver_city')
                    ->label('Place')
                    ->getDescriptionFromRecordUsing(function ($record) {
                        $n = $this->placeCounts()[\Illuminate\Support\Str::title(\Illuminate\Support\Str::lower(trim((string) $record->invoice?->receiver_city))) ?: '—'] ?? null;

                        return $n ? $n['done'].'/'.$n['total'].' received' : null;
                    }),
                Group::make('invoice.receiver_name')
                    ->label('Receiver Name'),
                Group::make('invoice.boxtype')
                    ->label('Box Type'),
                Group::make('invoice.routearea.description')
                    ->label('Route Area'),
                Group::make('invoice.container.batch_no')
                    ->label('Batch No'),
                Group::make('invoice.receiver_barangay')
                    ->label('Barangay'),
                Group::make('invoice.receiver_province')
                    ->label('Province'),
            ])
            ->recordTitleAttribute('id')
            ->columns([
                // Part 97 (board 132d): Invoice · Box type · Receiver · Place · Loaded · Received; the rest under the columns menu
                TextColumn::make('invoice.invoice')
                    ->searchable(isIndividual: true, isGlobal: false)
                    ->sortable()
                    ->weight('bold')
                    ->label('Invoice'),
                TextColumn::make('invoice.boxtype')
                    ->label('Box type'),
                TextColumn::make('invoice.receiver_name')
                    ->label('Receiver')
                    ->searchable(isIndividual: true, isGlobal: false),
                TextColumn::make('invoice.receiver_city')
                    ->label('Place'),
                TextColumn::make('loaded_state')
                    ->label('Loaded')
                    ->state(fn ($record) => $record->is_loaded
                        ? ($record->loaded_at ? \Illuminate\Support\Carbon::parse($record->loaded_at)->format('M j g:i A') : 'Loaded').(($n = \App\Support\Transfers\Transfers::name($record->loaded_by)) ? ' · '.$n : '')
                        : 'Not loaded')
                    ->color(fn ($record) => $record->is_loaded ? 'gray' : 'warning'),
                TextColumn::make('received_state')
                    ->label('Received')
                    ->badge()
                    ->state(fn ($record) => match (true) {
                        (bool) $record->is_unloaded => '✓ '.(($at = $record->received_at ?? $record->updated_at) ? \Illuminate\Support\Carbon::parse($at)->format('M j g:i A') : 'Received'),
                        (bool) $record->is_loaded && $this->receivingStarted() => 'Missing',
                        default => 'Not yet',
                    })
                    ->color(fn (string $state) => str_starts_with($state, '✓') ? 'success' : ($state === 'Missing' ? 'danger' : 'gray')),
                TextColumn::make('company')
                    ->label('Company')
                    ->toggleable(isToggledHiddenByDefault: true)
                    ->getStateUsing(function ($record) {
                        return Consolidator::nameForCode($record->invoice->location_code);
                    }),
                TextColumn::make('invoice.sender_name')
                    ->label('Sender')
                    ->toggleable(isToggledHiddenByDefault: true),
                TextColumn::make('invoice.receiver_address')
                    ->label('Address')
                    ->toggleable(isToggledHiddenByDefault: true),
                TextColumn::make('invoice.receiver_barangay')
                    ->label('Barangay')
                    ->toggleable(isToggledHiddenByDefault: true),
                TextColumn::make('invoice.receiver_province')
                    ->label('Province')
                    ->toggleable(isToggledHiddenByDefault: true),
                TextColumn::make('user.full_name')
                    ->label('Created By')
                    ->toggleable(isToggledHiddenByDefault: true),

            ])->searchDebounce('800ms') // Part 80: was searchOnBlur, where Enter did not search
            //   ->persistSearchInSession()
            //  ->persistColumnSearchesInSession()
            ->filters([
                SelectFilter::make('is_loaded')
                    ->label('Is Loaded')
                    ->options([
                        1 => 'Yes',
                        0 => 'No',
                    ]),
                SelectFilter::make('is_unloaded')
                    ->label('Is Unloaded')
                    ->options([
                        1 => 'Yes',
                        0 => 'No',
                    ]),

                SelectFilter::make('receiver_province')
                    ->label('Province')
                    ->multiple()
                    ->searchable()
                    ->options(
                        Invoice::query()
                            ->select('receiver_province')
                            ->distinct()
                            ->orderBy('receiver_province')
                            ->pluck('receiver_province', 'receiver_province')
                    )
                    ->query(function (Builder $query, array $data) {
                        if (empty($data['values'])) {
                            return $query;
                        }

                        return $query->whereHas('invoice', function (Builder $q) use ($data) {
                            $q->whereIn('receiver_province', $data['values']);
                        });
                    }),
            ])->deferFilters(false)
            ->headerActions([
                // Part 122 (board 154): mark every box not loaded yet as loaded, by hand (Settings › Trip rules can turn it off)
                Action::make('markAllLoaded')
                    ->label(fn ($livewire) => '✓ Mark all as loaded · '.$livewire->ownerRecord->whtripinvoices()->where(fn ($q) => $q->where('is_loaded', false)->orWhereNull('is_loaded'))->count())
                    ->color('success')
                    ->visible(fn ($livewire) => \App\Support\Transfers\MarkLoaded::allowed(Auth::user()) && \App\Support\Transfers\MarkLoaded::open($livewire->ownerRecord)
                        && $livewire->ownerRecord->whtripinvoices()->where(fn ($q) => $q->where('is_loaded', false)->orWhereNull('is_loaded'))->exists())
                    ->requiresConfirmation()
                    ->modalHeading(fn ($livewire) => 'Mark '.$livewire->ownerRecord->whtripinvoices()->where(fn ($q) => $q->where('is_loaded', false)->orWhereNull('is_loaded'))->count().' boxes as loaded on '.$livewire->ownerRecord->trip_number.'?')
                    ->modalDescription('Only if they are on the truck already. Saved as loaded by you, now, “by hand”.')
                    ->schema([TextInput::make('reason')->label('Reason (optional)')->maxLength(200)->placeholder('Sorted with Sort to trips, already on the truck')])
                    ->modalSubmitActionLabel('Mark as loaded')
                    ->action(function (array $data, $livewire) {
                        $rows = $livewire->ownerRecord->whtripinvoices()->with('whdeliverylog')->where(fn ($q) => $q->where('is_loaded', false)->orWhereNull('is_loaded'))->get();
                        $n = \App\Support\Transfers\MarkLoaded::mark($rows, Auth::user(), $data['reason'] ?? null);
                        Notification::make()->title($n.' '.\Illuminate\Support\Str::plural('box', $n).' marked as loaded')->success()->send();
                    }),

                // Part 97 (board 132c): the whole trip in parts of the print limit, or the transfer list
                Action::make('printParts')
                    ->label('🖨 Print in parts')
                    ->color('warning')
                    ->url(fn ($livewire) => route('transfer.print', $livewire->ownerRecord->id))->openUrlInNewTab(), // Part 97e: own tab
                Action::make('Assign Invoice')
                    ->label('＋ Assign boxes')
                    ->url(fn ($livewire) => Routeinvoice::getUrl(['ownerRecord' => $livewire->ownerRecord->getKey()])),
                ExportAction::make()
                    ->label('Export')
                    ->exporter(WhtripinvoiceExporter::class)
                    ->color('info')
                    ->icon('heroicon-o-arrow-down-tray'),

            ])
            ->recordActions([
                // Part 97 (board 132d): one ⋮ menu per box; a box not received has what the office can do
                \Filament\Actions\ActionGroup::make([
                    // Part 122 (board 154)
                    Action::make('markLoaded')
                        ->label('Mark loaded')
                        ->icon('heroicon-o-check')
                        ->color('success')
                        ->visible(fn (Model $record) => ! $record->is_loaded && \App\Support\Transfers\MarkLoaded::allowed(Auth::user()) && \App\Support\Transfers\MarkLoaded::open($this->getOwnerRecord()))
                        ->requiresConfirmation()
                        ->modalHeading(fn (Model $record) => 'Mark '.($record->invoice?->invoice ?? 'this box').' as loaded?')
                        ->modalDescription('Only if it is on the truck already. Saved as loaded by you, now, “by hand”.')
                        ->action(function (Model $record) {
                            \App\Support\Transfers\MarkLoaded::mark([$record->loadMissing('whdeliverylog')], Auth::user());
                            Notification::make()->title('Marked as loaded')->success()->send();
                        }),
                    Action::make('Print')
                        ->label('Print receipt')
                        ->icon('heroicon-o-printer')
                        ->url(fn (Model $record) => route('invoicepdf', $record->invoice_id))
                        ->openUrlInNewTab(),
                    Action::make('history')
                        ->label('Box history')
                        ->icon('heroicon-o-clock')
                        ->url(fn (Model $record) => \App\Filament\Warehouse\Pages\BoxHistory::getUrl(['code' => $record->invoice?->invoice, 'box' => $record->invoice_id]))
                        ->openUrlInNewTab(),
                    Action::make('found')
                        ->label('Found it · received')
                        ->icon('heroicon-o-check-circle')
                        ->color('success')
                        ->visible(fn (Model $record) => $record->is_loaded && ! $record->is_unloaded)
                        ->requiresConfirmation()
                        ->action(function (Model $record) {
                            \App\Support\Transfers\Transfers::markReceived($record, Auth::user());
                            Notification::make()->title('Received')->body('Written in the box history.')->success()->send();
                        }),
                    Action::make('stillOnTruck')
                        ->label('Still on the truck')
                        ->icon('heroicon-o-truck')
                        ->visible(fn (Model $record) => $record->is_loaded && ! $record->is_unloaded)
                        ->action(function (Model $record) {
                            \App\Support\Transfers\Transfers::stillOnTruck($record, Auth::user());
                            Notification::make()->title('Noted: still on the truck')->send();
                        }),
                    Action::make('reportMissing')
                        ->label('Report missing')
                        ->icon('heroicon-o-exclamation-triangle')
                        ->color('danger')
                        ->visible(fn (Model $record) => $record->is_loaded && ! $record->is_unloaded)
                        ->requiresConfirmation()
                        ->action(function (Model $record) {
                            \App\Support\Transfers\Transfers::reportMissing($record, Auth::user());
                            Notification::make()->title('Reported missing')->body('Written in the box history.')->warning()->send();
                        }),
                ]),
            ])
            ->toolbarActions([
                BulkPrintReceipts::make(),
                BulkActionGroup::make([
                    BulkAction::make('UnLoad')
                        ->label('UnLoad')
                        ->icon(Heroicon::Truck)
                        ->color('info')
                        ->action(function ($records) {
                            $wh_owner_id = $this->getOwnerRecord()->warehouse_id;
                            foreach ($records as $record) {
                                $record->update([
                                    'is_unloaded' => true,
                                    'user_id' => Auth::user()->id,
                                ] + (\App\Support\Transfers\Transfers::ready() && ! $record->is_unloaded ? ['received_at' => now(), 'received_by' => Auth::id()] : []) + [
                                    //     'warehouse_id' => $wh_owner_id,
                                ]);
                                $invoicedata = Invoice::where('id', $record->invoice_id)->first();

                                $invoicedata->update([
                                    'warehouse_id' => $wh_owner_id,
                                ]);

                            }
                            Notification::make()
                                ->title('Invoice unloaded successfully')
                                ->success()
                                ->send();
                        })
                        ->requiresConfirmation()
                        ->color('warning'),
                    BulkAction::make('Load')
                        ->label('✓ Mark selected as loaded') // Part 122 (board 154): who and when, and the Trip rules setting
                        ->icon(Heroicon::Truck)
                        ->visible(fn () => \App\Support\Transfers\MarkLoaded::allowed(Auth::user()) && \App\Support\Transfers\MarkLoaded::open($this->getOwnerRecord()))
                        ->action(function ($records) {
                            $n = \App\Support\Transfers\MarkLoaded::mark($records->load('whdeliverylog'), Auth::user());
                            Notification::make()
                                ->title($n.' '.\Illuminate\Support\Str::plural('box', $n).' marked as loaded')
                                ->success()
                                ->send();
                        })
                        ->requiresConfirmation()
                        ->color('warning'),
                    BulkAction::make('delete')
                        ->label('Remove ')
                        ->action(function ($records) {

                            foreach ($records as $record) {
                                Invoice::find($record->invoice_id)?->update([
                                    //         'warehouse_id' => Auth::user()->warehouse_id,
                                    'wh_is_assigned' => false,
                                ]);
                                $record->delete();
                            }
                            Notification::make()
                                ->title('Invoice removed successfully')
                                ->success()
                                ->send();
                        })
                        ->requiresConfirmation()
                        ->color('danger')
                        ->icon('heroicon-o-trash'),

                    BulkAction::make('Move')
                        ->label('Move to Another Trip')
                        ->icon(Heroicon::ArrowRight)
                        ->modalHeading('Move Invoices to Another Trip')
                        ->requiresConfirmation()
                        ->color('info')
                        ->schema([
                            Select::make('whdeliverylog_id')
                                ->label('Select Target Trip')
                                ->searchable()
                                ->options(Whdeliverylog::query()
                                    ->where('is_active', true)
                                    ->where('user_whid', Auth::user()->warehouse_id)
                                    ->pluck('trip_number', 'id'))
                                ->required(),

                        ])
                        ->action(function (Collection $records, array $data) {
                            foreach ($records as $record) {
                                $record->update([
                                    'whdeliverylog_id' => $data['whdeliverylog_id'],
                                ]);
                            }
                            Notification::make()
                                ->title('Invoices moved successfully')
                                ->success()
                                ->send();
                        }),
                ]),
            ]);
    }

    /** Part 97: some boxes of this trip were received (then a loaded box not received is "Missing"). */
    protected ?bool $started = null;

    protected function receivingStarted(): bool
    {
        return $this->started ??= $this->ownerRecord->whtripinvoices()->where('is_unloaded', true)->exists();
    }

    protected ?\Illuminate\Support\Collection $placeMemo = null;

    protected function placeCounts(): \Illuminate\Support\Collection
    {
        return $this->placeMemo ??= \App\Support\Transfers\Transfers::places($this->ownerRecord);
    }

    public static function getEloquentQuery(): Builder
    {
        return parent::getEloquentQuery()->where('wh_is_assigned', true);
    }
}
DISPATCH_FILE_END_1

# ---------------------------------------------------------------- app/Support/Transfers/MarkLoaded.php
mkdir -p 'app/Support/Transfers'
cat > 'app/Support/Transfers/MarkLoaded.php' <<'DISPATCH_FILE_END_2'
<?php

namespace App\Support\Transfers;

use App\Models\AppSetting;
use App\Models\User;
use App\Models\Whdeliverylog;
use App\Support\Activity\Activity;
use App\Support\Boxes\BoxEvents;
use Illuminate\Support\Str;

/**
 * Part 122 (board 154): a warehouse transfer trip can mark boxes as loaded by hand (e.g. sorted with Sort to trips,
 * already on the truck). Settings › Trip rules: Off (scan only) · Anyone · Office only.
 */
class MarkLoaded
{
    public const KEY = 'transfers.mark_loaded';

    public const LEVELS = ['off' => 'Off', 'anyone' => 'Anyone', 'office' => 'Office only'];

    public static function level(): string
    {
        $v = (string) (AppSetting::get(static::KEY, 'anyone') ?? 'anyone');

        return isset(static::LEVELS[$v]) ? $v : 'anyone';
    }

    public static function setLevel(string $level): void
    {
        AppSetting::put(static::KEY, isset(static::LEVELS[$level]) ? $level : 'anyone');
    }

    /** The office: an admin account (the super_admin role alone is not enough). */
    public static function isOffice(?User $u): bool
    {
        return (bool) ($u && ($u->is_admin || $u->panelcategory?->code === 'adm'));
    }

    public static function allowed(?User $u): bool
    {
        return match (static::level()) {
            'off' => false,
            'office' => static::isOffice($u),
            default => (bool) $u,
        };
    }

    /** Not when the trip is locked, closed, or the other warehouse started receiving it. */
    public static function open(Whdeliverylog $trip): bool
    {
        return $trip->is_active && ! $trip->is_lock && ! $trip->whtripinvoices()->where('is_unloaded', true)->exists();
    }

    /** Mark these rows (whtripinvoices) loaded: by this person, now, "by hand". Returns how many changed. */
    public static function mark(iterable $rows, User $by, ?string $reason = null): int
    {
        $n = 0;
        $reason = filled($reason) ? Str::limit(trim($reason), 200, '') : null;
        foreach ($rows as $row) {
            if ($row->is_loaded || $row->is_unloaded) {
                continue;
            }
            $row->forceFill(['is_loaded' => true, 'loaded_by' => $by->id, 'loaded_at' => now(), 'user_id' => $by->id])->save();
            $trip = $row->whdeliverylog;
            BoxEvents::log($row->invoice_id, 'office', 'Loaded by hand', ['user' => $by, 'result' => 'ok',
                'detail' => 'On transfer '.($trip?->trip_number ?? '#'.$row->whdeliverylog_id).' · marked by hand'.($reason ? ' · '.$reason : ''),
                'ref_type' => 'whtrip', 'ref_id' => $row->whdeliverylog_id]);
            $n++;
        }
        if ($n) {
            $first = collect($rows)->first();
            Activity::write(['kind' => 'trip', 'action' => 'mark_loaded', 'subject_type' => 'warehouse trip', 'subject_id' => $first?->whdeliverylog_id,
                'label' => 'Transfer '.($first?->whdeliverylog?->trip_number ?? ''), 'note' => $n.' '.Str::plural('box', $n).' marked loaded by hand'.($reason ? ' · '.$reason : '')], $by->id);
        }

        return $n;
    }
}
DISPATCH_FILE_END_2

# ---------------------------------------------------------------- resources/views/filament/trips/rules.blade.php
mkdir -p 'resources/views/filament/trips'
cat > 'resources/views/filament/trips/rules.blade.php' <<'DISPATCH_FILE_END_3'
<x-filament-panels::page>
<div class="ds-fl ds-wc">
    <span class="ds-te__title"><small>Settings › Trip rules</small><h1>Trip rules and who can bypass</h1><small>Click the level of each rule. Every bypass is saved with who and why (Overrides).</small></span>
    <div class="ds-tr__grid">
        <section class="ds-cb__card ds-ad__table">
            <span class="ds-tr__row is-head"><span>Rule</span><span>Who can bypass</span></span>
            @foreach ($rules as $r)
                <span class="ds-tr__row" wire:key="r-{{ $r['key'] }}">
                    <span class="ds-ad__who"><b>{{ $r['title'] }}</b><small>{{ $r['sub'] }}</small></span>
                    <span class="ds-fl__seg">@foreach ($levels as $lk => $ll)<button type="button" wire:click="setLevel('{{ $r['key'] }}', '{{ $lk }}')" @class(['is-on' => $r['level'] === $lk])>{{ $ll }}</button>@endforeach</span>
                </span>
            @endforeach
            <small class="ds-te__hint ds-tr__note">Off: the check still shows, anyone can go on without a reason. Anyone with a reason: they pick a reason. Office only: the crew asks, the office approves in the bell or in Overrides.</small>
        </section>
        <div class="ds-ad__col">
            <section class="ds-cb__card ds-ad__card">
                <b class="ds-ad__h">Reasons the crew can pick</b>
                @foreach ($reasons as $i => $r)
                    <span class="ds-tr__reason"><span>{{ $r }}</span><button type="button" class="ds-te__link is-bad" wire:click="removeReason({{ $i }})" aria-label="Remove {{ $r }}">✕</button></span>
                @endforeach
                <form wire:submit="addReason" class="ds-wc__form"><input type="text" wire:model="newReason" class="ds-te__input" placeholder="+ Add a reason"><button type="submit" class="ds-te__btn">Add</button></form>
            </section>
            <section class="ds-cb__card ds-ad__card">
                <b class="ds-ad__h">Lock the trip</b>
                <span class="ds-hs__switch"><span>Lock by itself when the lead man takes the trip</span><button type="button" role="switch" aria-checked="{{ $autoLock ? 'true' : 'false' }}" wire:click="toggleAutoLock" @class(['ds-hs__sw', 'is-on' => $autoLock])><i></i></button></span>
                <span class="ds-te__hint">The office locks a trip on the Trip page. With this on, the trip also locks when the lead man taps “I take the trip” in the Driver app, if every check is green: all boxes loaded, truck here, lead man set.</span>
            </section>
            {{-- Part 122 (board 154) --}}
            <section class="ds-cb__card ds-ad__card">
                <b class="ds-ad__h">Mark loaded by hand (transfers)</b>
                <span class="ds-fl__seg">@foreach ($markLevels as $lk => $ll)<button type="button" wire:click="setMarkLoaded('{{ $lk }}')" @class(['is-on' => $markLoaded === $lk])>{{ $ll }}</button>@endforeach</span>
                <span class="ds-te__hint">The “Mark all as loaded” and “Mark loaded” buttons on a warehouse transfer trip. Off: boxes are loaded only by scanning (Warehouse load). Office only: admin accounts.</span>
            </section>
            <section class="ds-cb__card ds-ad__card">
                <b class="ds-ad__h">Who is “the office”</b>
                <span class="ds-te__hint">Users who are <b>Admin</b> or <b>Super admin</b>. They get each request in the bell and approve it with one click in Overrides.</span>
            </section>
        </div>
    </div>
</div>
</x-filament-panels::page>
DISPATCH_FILE_END_3

# ---------------------------------------------------------------- tests/Feature/MarkLoadedPart122Test.php
mkdir -p 'tests/Feature'
cat > 'tests/Feature/MarkLoadedPart122Test.php' <<'DISPATCH_FILE_END_4'
<?php

use App\Filament\Warehouse\Resources\Whdeliverylogs\Pages\EditWhdeliverylog;
use App\Filament\Warehouse\Resources\Whdeliverylogs\RelationManagers\WhtripinvoicesRelationManager;
use App\Models\Boxes\BoxEvent;
use App\Models\User;
use App\Models\Whdeliverylog;
use App\Models\Whtripinvoice;
use App\Support\Transfers\MarkLoaded;
use Database\Seeders\DemoSeeder;
use Filament\Facades\Filament;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Livewire\Livewire;

uses(RefreshDatabase::class);

/** Part 122 (board 154): a transfer trip marks boxes as loaded by hand; Trip rules can turn it off. */
beforeEach(function () {
    $this->seed(DemoSeeder::class);
    Filament::setCurrentPanel(Filament::getPanel('warehouse'));
    $this->user = User::where('email', 'warehouse@example.com')->firstOrFail();
    $this->actingAs($this->user);
    $this->trip = Whdeliverylog::firstOrFail();
    $this->trip->forceFill(['is_active' => true, 'is_lock' => false, 'user_whid' => $this->user->warehouse_id])->saveQuietly();
    Whtripinvoice::where('whdeliverylog_id', $this->trip->id)->update(['is_loaded' => false, 'is_unloaded' => false, 'loaded_by' => null, 'loaded_at' => null]);
    $this->n = Whtripinvoice::where('whdeliverylog_id', $this->trip->id)->count();
});

it('marks all boxes as loaded by hand: who, when, box history', function () {
    expect($this->n)->toBeGreaterThan(0)->and(MarkLoaded::level())->toBe('anyone');
    Livewire::test(WhtripinvoicesRelationManager::class, ['ownerRecord' => $this->trip, 'pageClass' => EditWhdeliverylog::class])
        ->assertTableActionVisible('markAllLoaded')
        ->callTableAction('markAllLoaded', data: ['reason' => 'Sorted, on the truck'])
        ->assertHasNoTableActionErrors();

    $rows = Whtripinvoice::where('whdeliverylog_id', $this->trip->id)->get();
    expect($rows->every(fn ($r) => $r->is_loaded && (int) $r->loaded_by === $this->user->id && $r->loaded_at))->toBeTrue()
        ->and(BoxEvent::where('invoice_id', $rows->first()->invoice_id)->where('title', 'Loaded by hand')->exists())->toBeTrue();
});

it('hides the buttons when the setting is Off, Office only, or the trip is locked', function () {
    MarkLoaded::setLevel('off');
    expect(MarkLoaded::allowed($this->user))->toBeFalse();
    Livewire::test(WhtripinvoicesRelationManager::class, ['ownerRecord' => $this->trip, 'pageClass' => EditWhdeliverylog::class])
        ->assertTableActionHidden('markAllLoaded');

    MarkLoaded::setLevel('office');
    expect(MarkLoaded::allowed($this->user))->toBe((bool) $this->user->is_admin)
        ->and(MarkLoaded::allowed(User::where('email', 'admin@example.com')->first()))->toBeTrue();

    MarkLoaded::setLevel('anyone');
    $this->trip->forceFill(['is_lock' => true])->saveQuietly();
    expect(MarkLoaded::open($this->trip->fresh()))->toBeFalse();
});
DISPATCH_FILE_END_4

echo "▶ Clearing caches"
php artisan optimize:clear
php artisan filament:optimize-clear >/dev/null 2>&1 || true   # Part 119: new pages show up
php artisan queue:restart >/dev/null 2>&1 || true   # the worker picks up the new code

echo "▶ Running the tests"
if php artisan list --raw 2>/dev/null | grep -q "^test "; then php artisan test --filter="MarkLoadedPart122Test|TransfersPart97Test|TripRules" || echo "Some tests failed — send the red text for help."; else echo "  (tests skipped: the test tools are not installed here)"; fi

# Part 119: on the server, cache settings, routes, views and Filament again (faster pages). Never on a computer with the test tools.
echo "▶ Caching for speed"
if php artisan list --raw 2>/dev/null | grep -q "^test "; then echo "  (skipped here: only on the server)"; elif [ "${NO_CACHE:-0}" = 1 ]; then echo "  (left off: see above)"; else
  if php artisan optimize >/dev/null 2>&1 && php artisan filament:optimize >/dev/null 2>&1 && php artisan route:list >/dev/null 2>&1; then echo "  ✓ settings, routes, views and Filament cached"
  else php artisan optimize:clear >/dev/null 2>&1 || true; php artisan filament:optimize-clear >/dev/null 2>&1 || true; echo "  ⚠ caching did not work, so it is left off (the system works as before)"; fi
fi

echo
echo "✓ Done. Backup: $BACKUP"
