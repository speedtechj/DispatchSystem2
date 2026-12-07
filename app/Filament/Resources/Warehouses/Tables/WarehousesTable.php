<?php

namespace App\Filament\Resources\Warehouses\Tables;

use App\Models\Warehouse;
use App\Support\Warehouses\Coverage;
use Filament\Actions\Action;
use Filament\Actions\BulkActionGroup;
use Filament\Actions\DeleteAction;
use Filament\Actions\DeleteBulkAction;
use Filament\Actions\EditAction;
use Filament\Notifications\Notification;
use Filament\Tables\Columns\IconColumn;
use Filament\Tables\Columns\TextColumn;
use Filament\Tables\Table;
use Illuminate\Support\Facades\Auth;
use Illuminate\Support\Facades\Schema;

class WarehousesTable
{
    public static function configure(Table $table): Table
    {
        return $table
            ->columns([
                TextColumn::make('name')
                    ->searchable(),
                // Part 55: which warehouse is the default (new containers, and every province not in Warehouse coverage)
                IconColumn::make('is_default')
                    ->label('Default')
                    ->boolean()
                    ->trueIcon('heroicon-o-check-circle')
                    ->falseIcon('heroicon-o-minus')
                    ->visible(fn () => Schema::hasColumn('warehouses', 'is_default')),
                TextColumn::make('city')
                    ->searchable(),
                TextColumn::make('province')
                    ->searchable(),
                TextColumn::make('zip_code')
                    ->searchable(),
                TextColumn::make('mobile_number')
                    ->searchable(),
                TextColumn::make('email')
                    ->label('Email address')
                    ->searchable(),
                TextColumn::make('user.full_name')
                    ->sortable(),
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
                Action::make('makeDefault')
                    ->label('Make default')
                    ->icon('heroicon-o-star')
                    ->color('warning')
                    ->visible(fn (Warehouse $record) => Schema::hasColumn('warehouses', 'is_default') && ! $record->is_default)
                    ->requiresConfirmation()
                    ->modalHeading(fn (Warehouse $record) => 'Make '.$record->name.' the default warehouse?')
                    ->modalDescription('New containers go here, and so does every province that is not in Warehouse coverage. Only one warehouse is the default.')
                    ->action(function (Warehouse $record) {
                        Warehouse::query()->update(['is_default' => false]);
                        Warehouse::whereKey($record->id)->update(['is_default' => true]);
                        Coverage::log($record->id, $record->name.' is now the default warehouse', Auth::user());
                        Coverage::forget();
                        Notification::make()->title($record->name.' is now the default warehouse')->success()->send();
                    }),
                EditAction::make(),
                DeleteAction::make(),

            ])
            ->toolbarActions([
                BulkActionGroup::make([
                    // DeleteBulkAction::make(),
                ]),
            ]);
    }
}
