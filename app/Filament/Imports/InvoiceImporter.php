<?php

namespace App\Filament\Imports;


use App\Models\Invoice;
use App\Models\Container;
use Filament\Actions\Imports\Importer;
use Filament\Actions\Imports\ImportColumn;
use Filament\Actions\Imports\Models\Import;
use Filament\Resources\RelationManagers\RelationManager;

class InvoiceImporter extends Importer
{
    protected static ?string $model = Invoice::class;

    public static function getColumns(): array
    {
        return [
            // ImportColumn::make('container_id'),

//    ->castStateUsing(function (float $state): ?float {
//         if (blank($state)) {
//             return null;
//         }

//         return 3;
//     }),
            ImportColumn::make('invoice')->guess(['invoice', 'invoice no', 'invoice no.', 'invoice number', 'inv no', 'box no', 'box number']) // Part 84
            ->requiredMapping(),
            ImportColumn::make('batchno')->guess(['batch no', 'batch no.', 'batch', 'batch number'])
             ->requiredMapping()
                ->rules(['max:255']),
            ImportColumn::make('sender_name')->guess(['sender', 'sender name', 'shipper', 'shipper name'])
                ->requiredMapping()
                ->rules(['required', 'max:255']),
            ImportColumn::make('receiver_name')->guess(['receiver', 'receiver name', 'consignee', 'consignee name', 'recipient'])
                ->requiredMapping()
                ->rules(['required', 'max:255']),
            ImportColumn::make('receiver_address')->guess(['address', 'receiver address', 'street', 'consignee address'])
                ->requiredMapping()
                ->rules(['required', 'max:255']),
            ImportColumn::make('receiver_province')->guess(['province', 'receiver province'])
                ->requiredMapping()
                ->rules(['required', 'max:255']),
            ImportColumn::make('receiver_city')->guess(['city', 'receiver city', 'municipality', 'city/municipality', 'town'])
                ->requiredMapping()
                ->rules(['required', 'max:255']),
            ImportColumn::make('receiver_barangay')->guess(['barangay', 'brgy', 'receiver barangay'])
                ->requiredMapping()
                ->rules(['required', 'max:255']),
            ImportColumn::make('receiver_mobile_no')->guess(['mobile number', 'mobile no', 'mobile no.', 'mobile', 'cellphone', 'cell no', 'contact no', 'contact no.', 'contact number', 'phone'])
                ->requiredMapping()
                ->rules(['required', 'max:255']),
            ImportColumn::make('receiver_home_no')->guess(['home number', 'home no', 'home no.', 'home phone', 'landline', 'tel no'])
                ->requiredMapping(),
            ImportColumn::make('boxtype')->guess(['box type', 'boxtype', 'box_type', 'box size', 'type of box'])
                ->requiredMapping(),

            ImportColumn::make('routearea_id')->guess(['route id', 'route', 'route area', 'area'])
                ->requiredMapping(),
             ImportColumn::make('location_code')->guess(['location code', 'location'])
                ->requiredMapping()
            //     ->rules(['required', 'max:255']),
            // ImportColumn::make('routearea')
            //     ->numeric()
            //     ->rules(['integer']),
            // ImportColumn::make('is_verified')
            //     ->boolean()
            //     ->rules(['required', 'boolean']),
            // ImportColumn::make('is_delivered')

            //     ->boolean()
            //     ->rules(['required', 'boolean']),
            // ImportColumn::make('is_assigned')

            //     ->boolean()
            //     ->rules(['required', 'boolean']),
        ];
    }



    public function resolveRecord(): ?Invoice
    {

        // return Invoice::firstOrNew([
        //     // Update existing records, matching them by `$this->data['column_name']`
        //     // 'email' => $this->data['email'],
        // ],[
        //     'container_id' => 3,
        // ]);
        // dd($this->data['boxtype']);





        // the same box twice (same number, receiver and sender in this container): a copied row, skip it (board 58).
        // Same number with another receiver is a real second box: it is saved, and the scans ask Which one?
        if (Invoice::where('container_id', $this->options['container_id'])->where('invoice', trim((string) ($this->data['invoice'] ?? '')))
            ->where('receiver_name', trim((string) ($this->data['receiver_name'] ?? '')))->where('sender_name', trim((string) ($this->data['sender_name'] ?? '')))->exists()) {
            return null;
        }

        return new Invoice([
            'container_id' =>   $this->options['container_id'],
            'warehouse_id' =>   $this->options['warehouse_id'],

        ]);
        // return new Invoice();
    }


    public static function getCompletedNotificationBody(Import $import): string
    {
        $body = 'Your invoice import has completed and ' . number_format($import->successful_rows) . ' ' . str('row')->plural($import->successful_rows) . ' imported.';

        if ($failedRowsCount = $import->getFailedRowsCount()) {
            $body .= ' ' . number_format($failedRowsCount) . ' ' . str('row')->plural($failedRowsCount) . ' failed to import.';
        }
        // Part 161: a number already on another open box (an old one to close, or a new one: both kept)
        try {
            $same = \App\Support\Boxes\OldBoxes::sameNumberSince($import->created_at ?? now()->subHour());
            if ($same['old']->isNotEmpty() || $same['new']->isNotEmpty()) {
                $body .= ' Same number: ' . $same['old']->count() . ' old open ' . str('box')->plural($same['old']->count()) . ' to close, '
                    . $same['new']->count() . ' also on a new box. Open Old open boxes: ' . \App\Filament\Pages\OldOpenBoxes::getUrl(['since' => ($import->created_at ?? now()->subHour())->toDateTimeString()], panel: 'admin');
            }
        } catch (\Throwable $e) {
            report($e);
        }

        return $body;
    }

}
