<?php

namespace App\Filament\Resources\Invoiceissues\Tables;

use App\Filament\Shared\Ai\IssueHelperAction;
use Filament\Actions\Action;
use Filament\Actions\BulkActionGroup;
use Filament\Actions\DeleteAction;
use Filament\Actions\DeleteBulkAction;
use Filament\Actions\EditAction;
use Filament\Tables\Columns\TextColumn;
use Filament\Tables\Columns\ToggleColumn;
use Filament\Tables\Table;

class InvoiceissuesTable
{
    public static function configure(Table $table): Table
    {
        return $table
            // Part 72 (board 109): new damage from the Scan app, driver or AI first, NEW until someone opens it
            ->modifyQueryUsing(fn ($query) => \App\Support\Boxes\DamageIssues::ready()
                ? $query->orderByRaw('CASE WHEN invoiceissues.source IS NOT NULL AND invoiceissues.seen_at IS NULL THEN 0 ELSE 1 END') : $query)
            ->recordClasses(fn ($record) => $record->source && ! $record->seen_at ? 'ds-iss-new' : null)
            ->columns([
                TextColumn::make('is_new')
                    ->label('')
                    ->getStateUsing(fn ($record) => $record->source && ! $record->seen_at ? 'NEW' : null)
                    ->badge()->color('warning'),
                TextColumn::make('invoice')
                    ->searchable()
                    ->sortable(),
                TextColumn::make('container.container_no')
                    ->sortable(),
                TextColumn::make('user.fullname')
                    ->label('Created By')
                    ->sortable(),
                TextColumn::make('boxissue.issue_type')
                    ->numeric()
                    ->sortable(),
                \App\Filament\Shared\Mail\DamageEmailActions::column(), // Part 75
                TextColumn::make('source')
                    ->label('From')
                    ->placeholder('—')
                    ->formatStateUsing(fn ($state) => \App\Support\Boxes\DamageIssues::sourceLabel($state))
                    ->description(fn ($record) => $record->remarks ? \Illuminate\Support\Str::limit($record->remarks, 60) : null),
                // Part 65
                TextColumn::make('hold_status')
                    ->label('⏸ Hold')
                    ->placeholder('—')
                    ->formatStateUsing(fn ($state, $record) => match ($state) {
                        'on' => '⏸ '.ucfirst(\App\Support\Boxes\Holds::until($record)),
                        'released' => 'Released',
                        'picked' => 'Picked up',
                        default => null,
                    })
                    ->color(fn ($state) => $state === 'on' ? 'warning' : 'gray')
                    ->badge(),
                ToggleColumn::make('invdata.is_resolved')
                    ->label('Resolved')
                    ->afterStateUpdated(fn ($livewire) => $livewire->dispatch('issue-resolved'))
                    ->sortable(),
                TextColumn::make('created_at')
                    ->dateTime()
                    ->sortable()
                    ->toggleable(isToggledHiddenByDefault: true),
                TextColumn::make('updated_at')
                    ->dateTime()
                    ->sortable()
                    ->toggleable(isToggledHiddenByDefault: true),
            ])->defaultSort('created_at', 'desc')
            ->filters([
                \Filament\Tables\Filters\Filter::make('new')->label('✨ New damage')->toggle()
                    ->query(fn ($query) => \App\Support\Boxes\DamageIssues::newOnes($query)),
                \Filament\Tables\Filters\Filter::make('scan')->label('📷 From Scan app')->toggle()
                    ->query(fn ($query) => $query->where('invoiceissues.source', 'like', 'scan:%')),
            ])
            ->recordActions([
                ...\App\Filament\Shared\Mail\DamageEmailActions::actions(), // Part 75: Send now · Cancel · Review & send · Try again
                IssueHelperAction::make(),
                EditAction::make(),
                DeleteAction::make(),
                //    ->slideOver(),
                //     Action::make('Send Email')
                //    ->icon('heroicon-o-envelope')
                //    ->color('info')
                //     ->label('Send Email')
            ])
            ->toolbarActions([
                BulkActionGroup::make([
                    //      DeleteBulkAction::make(),
                ]),
            ]);
    }
}
