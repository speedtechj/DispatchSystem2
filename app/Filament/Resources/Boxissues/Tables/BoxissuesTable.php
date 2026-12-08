<?php

namespace App\Filament\Resources\Boxissues\Tables;

use Filament\Actions\BulkActionGroup;
use Filament\Actions\DeleteBulkAction;
use Filament\Actions\EditAction;
use Filament\Tables\Columns\TextColumn;
use Filament\Tables\Table;

class BoxissuesTable
{
    public static function configure(Table $table): Table
    {
        return $table
            ->columns([
                TextColumn::make('issue_type')
                    ->label('Issue Type')
                    ->searchable(),
                // Part 65: a type that holds the box makes a hold (not planned, sorted, loaded or delivered)
                \Filament\Tables\Columns\ToggleColumn::make('holds_box')
                    ->label('Holds the box')
                    ->afterStateUpdated(fn () => \App\Support\Boxes\Holds::rememberTypes()),
                \Filament\Tables\Columns\SelectColumn::make('asked_by')
                    ->label('Asked by')
                    ->options(\App\Support\Boxes\Holds::WHO)
                    ->placeholder('—')
                    ->afterStateUpdated(fn () => \App\Support\Boxes\Holds::rememberTypes()),
                TextColumn::make('created_at')
                    ->dateTime()
                    ->sortable()
                    ->toggleable(isToggledHiddenByDefault: true),
                TextColumn::make('updated_at')
                    ->dateTime()
                    ->sortable()
                    ->toggleable(isToggledHiddenByDefault: true),
            ])
            ->filters([
                //
            ])
            ->recordActions([
                EditAction::make(),
            ])
            ->toolbarActions([
                BulkActionGroup::make([
                    DeleteBulkAction::make(),
                ]),
            ]);
    }
}
