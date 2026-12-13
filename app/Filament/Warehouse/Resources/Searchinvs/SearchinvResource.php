<?php

namespace App\Filament\Warehouse\Resources\Searchinvs;

use App\Filament\Warehouse\Resources\Searchinvs\Pages\CreateSearchinv;
use App\Filament\Warehouse\Resources\Searchinvs\Pages\EditSearchinv;
use App\Filament\Warehouse\Resources\Searchinvs\Pages\ListSearchinvs;
use App\Filament\Warehouse\Resources\Searchinvs\Schemas\SearchinvForm;
use App\Filament\Warehouse\Resources\Searchinvs\Tables\SearchinvsTable;
use App\Models\Searchinv;
use BackedEnum;
use Filament\Resources\Resource;
use Filament\Schemas\Schema;
use Filament\Support\Icons\Heroicon;
use Filament\Tables\Table;
use UnitEnum;

class SearchinvResource extends Resource
{
    protected static ?string $model = Searchinv::class;
    protected static string | UnitEnum | null $navigationGroup = 'Invoice Management';

      protected static ?string $navigationLabel = 'Search Invoice';
    public static ?string $label = 'Search Invoice';


 //   protected static string|BackedEnum|null $navigationIcon = Heroicon::MagnifyingGlass;

    protected static ?string $recordTitleAttribute = 'invoice';

    public static function form(Schema $schema): Schema
    {
        return SearchinvForm::configure($schema);
    }

    public static function table(Table $table): Table
    {
        return SearchinvsTable::configure($table)->searchDebounce('800ms'); // Part 80: search a moment after typing stops (on blur, Enter did not search with Livewire 4)
    }

    public static function getRelations(): array
    {
        return [
            //
        ];
    }

    public static function getPages(): array
    {
        return [
            'index' => Pages\FindBox::route('/'), // Part 90 (board 125): new look
            'table' => ListSearchinvs::route('/table'), // the old table, kept
         //   'create' => CreateSearchinv::route('/create'),
        //    'edit' => EditSearchinv::route('/{record}/edit'),
        ];
    }
}
