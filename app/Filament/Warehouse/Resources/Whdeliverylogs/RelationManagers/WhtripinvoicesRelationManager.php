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
                // Part 126 (board 156): the section the box got when it was received here
                TextColumn::make('section_here')
                    ->label('Section here')
                    ->badge()
                    ->state(fn ($record) => $record->is_unloaded ? ($record->invoice?->whSection ? $record->invoice->whSection->code.' · '.($record->invoice->whSection->name ?: $record->invoice->whSection->goesTo()) : 'Receiving area') : '—')
                    ->color(fn (string $state) => $state === '—' ? 'gray' : ($state === 'Receiving area' ? 'warning' : 'info'))
                    ->toggleable(),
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
