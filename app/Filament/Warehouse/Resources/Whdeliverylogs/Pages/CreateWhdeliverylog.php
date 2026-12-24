<?php

namespace App\Filament\Warehouse\Resources\Whdeliverylogs\Pages;

use App\Filament\Warehouse\Resources\Whdeliverylogs\WhdeliverylogResource;
use Filament\Resources\Pages\CreateRecord;
use Illuminate\Support\Facades\Auth;

class CreateWhdeliverylog extends CreateRecord
{
    protected static string $resource = WhdeliverylogResource::class;

    // Part 136 (board 163d)
    protected static ?string $title = 'New warehouse transfer';

    protected static ?string $breadcrumb = 'New';

    protected function getCreateFormAction(): \Filament\Actions\Action
    {
        return parent::getCreateFormAction()->label('Create transfer');
    }
    protected function mutateFormDataBeforeCreate(array $data): array
    {

        $data['user_id'] = Auth::id();
        // Part 136: the office (no warehouse) picks where the truck leaves from
        $data['user_whid'] = Auth::user()->warehouse_id ?: ($data['user_whid'] ?? null);

        return $data;

    }
    protected function getRedirectUrl(): string
    {
        return $this->getResource()::getUrl('index');
    }
}
