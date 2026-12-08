<?php

namespace App\Filament\Resources\Boxissues\Schemas;

use Filament\Forms\Components\TextInput;
use Filament\Schemas\Schema;

class BoxissueForm
{
    public static function configure(Schema $schema): Schema
    {
        return $schema
            ->components([
                TextInput::make('issue_type')
                ->label('Issue Type'),
                // Part 65
                \Filament\Forms\Components\Toggle::make('holds_box')
                    ->label('Holds the box')
                    ->helperText('While an issue of this type is on, the box is not planned, sorted, loaded or delivered.'),
                \Filament\Forms\Components\Select::make('asked_by')
                    ->label('Asked by')
                    ->options(\App\Support\Boxes\Holds::WHO)
                    ->helperText('A consolidator’s hold is released by the Admin only.'),
            ]);
    }
}
