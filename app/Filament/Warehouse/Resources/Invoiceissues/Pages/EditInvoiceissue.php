<?php

namespace App\Filament\Warehouse\Resources\Invoiceissues\Pages;

use App\Filament\Warehouse\Resources\Invoiceissues\InvoiceissueResource;
use Filament\Actions\DeleteAction;
use Filament\Actions\ViewAction;
use Filament\Resources\Pages\EditRecord;

class EditInvoiceissue extends EditRecord
{
    protected static string $resource = InvoiceissueResource::class;

    /** Part 72: opening it takes the NEW mark away (the first person is kept). */
    public function mount(int|string $record): void
    {
        parent::mount($record);
        \App\Support\Boxes\DamageIssues::seen($this->getRecord(), auth()->user());
    }

    protected function getHeaderActions(): array
    {
        return [
         //   ViewAction::make(),
         //   DeleteAction::make(),
        ];
    }
}
