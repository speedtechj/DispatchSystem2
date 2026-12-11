<?php

namespace App\Filament\Resources\Unmanifesteds\Tables;

use Filament\Actions\Action;
use Filament\Actions\BulkActionGroup;
use Filament\Actions\DeleteBulkAction;
use Filament\Actions\EditAction;
use Filament\Actions\ViewAction;
use Filament\Tables\Columns\TextColumn;
use Filament\Tables\Table;

class UnmanifestedsTable
{
    public static function configure(Table $table): Table
    {
        return $table
            ->columns([
                TextColumn::make('invoice')
                    ->searchable(),
                TextColumn::make('container.container_no')
                    ->sortable(),
                TextColumn::make('container.consolidator.company_name')
                    ->sortable(),
                \App\Filament\Shared\Mail\UnmanifestedEmailActions::column(), // Part 78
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

                ...\App\Filament\Shared\Mail\UnmanifestedEmailActions::actions(), // Part 78: Review & send · Send now · Cancel · Try again
                ViewAction::make(),
                // TODO: not built yet — hidden so it can't dump debug output to users.
                Action::make('Send Email')
                    ->icon('heroicon-o-envelope')
                    ->color('info')
                    ->hidden()
                    ->action(function ($record) {
                        // Implement your email sending logic here
                        // For example, you can use Laravel's Mail facade
                        // Mail::to($record->email)->send(new YourMailableClass($record));
                    }),
                EditAction::make()
                    ->slideOver(),
            ])
            ->toolbarActions([
                BulkActionGroup::make([
                    //       DeleteBulkAction::make(),
                ]),
            ]);
    }
}
