#!/usr/bin/env bash
#
# Dispatch System — Part 84: Upload Invoice checks
# Only the files changed in this step; the rest of your project is left as it is.
#
#   cd /var/www/vhosts/icargoxpress.net/wmsv2.icargoxpress.net   (or your project folder)
#   bash part84-import-check.sh

set -euo pipefail
[ -f artisan ] || { echo "Run this from inside your DispatchSystem project folder (the one with 'artisan')."; exit 1; }

STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP="../DispatchSystem-backup-$STAMP.tar.gz"
echo "▶ Backing up the project to $BACKUP"
tar -czf "$BACKUP" --exclude=vendor --exclude=node_modules --exclude=storage/logs .

echo "▶ Writing 4 files"

# ---------------------------------------------------------------- app/Filament/Imports/InvoiceImporter.php
mkdir -p 'app/Filament/Imports'
cat > 'app/Filament/Imports/InvoiceImporter.php' <<'DISPATCH_FILE_END_0'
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

        return $body;
    }

}
DISPATCH_FILE_END_0

# ---------------------------------------------------------------- app/Filament/Resources/ContainerResource/RelationManagers/InvoicesRelationManager.php
mkdir -p 'app/Filament/Resources/ContainerResource/RelationManagers'
cat > 'app/Filament/Resources/ContainerResource/RelationManagers/InvoicesRelationManager.php' <<'DISPATCH_FILE_END_1'
<?php

namespace App\Filament\Resources\ContainerResource\RelationManagers;

use App\Filament\Exports\InvoiceExporter;
use App\Filament\Imports\InvoiceImporter;
use App\Models\Consolidator;
use App\Models\Container;
use Filament\Actions\Action;
use Filament\Actions\ActionGroup;
use Filament\Actions\BulkAction;
use Filament\Actions\BulkActionGroup;
use Filament\Actions\CreateAction;
use Filament\Actions\DeleteAction;
use Filament\Actions\DeleteBulkAction;
use Filament\Actions\EditAction;
use Filament\Actions\ExportBulkAction;
use Filament\Actions\ImportAction;
use Filament\Forms\Components\Select;
use Filament\Forms\Components\TextInput;
use Filament\Notifications\Notification;
use Filament\Resources\RelationManagers\RelationManager;
use Filament\Schemas\Components\Callout;
use Filament\Schemas\Schema;
use Filament\Support\Enums\Size;
use Filament\Support\Icons\Heroicon;
use Filament\Tables\Columns\IconColumn;
use Filament\Tables\Columns\TextColumn;
use Filament\Tables\Filters\SelectFilter;
use Filament\Tables\Table;
use Illuminate\Support\Collection;
use Illuminate\Support\Facades\Auth;

class InvoicesRelationManager extends RelationManager
{
    protected static string $relationship = 'invoices';

    public function form(Schema $schema): Schema
    {
        return $schema
            ->components([
                TextInput::make('invoice')
                  //  ->unique()
                    ->label('Invoice Number')
                    ->required(),
                TextInput::make('sender_name')
                    ->label('Sender')
                    ->required(),
                TextInput::make('receiver_name')
                    ->label('Receiver')
                    ->required(),
                TextInput::make('receiver_address')
                    ->label('Receiver Address')
                    ->required(),
                TextInput::make('receiver_province')
                    ->label('Receiver Province')
                    ->required(),
                TextInput::make('receiver_city')
                    ->label('Receiver City')
                    ->required(),
                TextInput::make('receiver_barangay')
                    ->label('Receiver Barangay')
                    ->required(),
                TextInput::make('receiver_mobile_no')
                    ->label('Mobile Number')
                    ->required(),
                TextInput::make('receiver_home_no')
                    ->label('Hombe Number')
                    ->required(),
                TextInput::make('boxtype')
                    ->label('Type of Boxes')
                    ->required(),
                Select::make('location_code')
                    ->label('Consolidator')
                    ->relationship('consolidator', 'company_name')
                    ->required(),
                Select::make('routearea_id')
                    ->relationship(name: 'routearea', titleAttribute: 'code')
                    ->label('Route Area'),

            ]);
    }

    public function table(Table $table): Table
    {
        return $table
            ->defaultSort('created_at', 'desc')
            // board 58: one number on 2 rows of this container (different receivers): the crew will be asked Which one?
            ->description(fn () => \App\Support\Boxes\SameNumber::inContainer((int) $this->getOwnerRecord()->getKey()))
            ->columns([
                TextColumn::make('company')
                    ->label('Company')
                    ->getStateUsing(function ($record) {
                        return Consolidator::nameForCode($record->location_code);
                    }),
                TextColumn::make('invoice')
                    ->searchable(isIndividual: true)
                    ->sortable()
                    ->label('Invoice'),
                TextColumn::make('is_priority')
                    ->label('Priority')
                    // ->badge()
                    ->formatStateUsing(fn ($state) => $state ? 'PRIORITY' : null)
                    ->color(fn ($state) => $state ? 'success' : null),
                TextColumn::make('sender_name')
                    ->label('Sender'),
                TextColumn::make('receiver_name')
                    ->label('Receiver'),
                TextColumn::make('receiver_address')
                    ->label('Address'),
                TextColumn::make('receiver_province')
                    ->label('Province'),
                TextColumn::make('receiver_city')
                    ->label('City'),
                TextColumn::make('receiver_barangay')
                    ->label('Barangay'),
                TextColumn::make('receiver_mobile_no')
                    ->label('Mobile No'),
                TextColumn::make('receiver_home_no')
                    ->label('Home No')
                    ->toggleable(isToggledHiddenByDefault: true),
                TextColumn::make('routearea.code')
                    ->label('Area'),
                TextColumn::make('boxtype'),
                IconColumn::make('is_verified')
                    ->label('Verified')
                    ->boolean()
                    ->toggleable(isToggledHiddenByDefault: true),
                IconColumn::make('is_delivered')
                    ->label('Deliverd')
                    ->boolean()
                    ->toggleable(isToggledHiddenByDefault: true),
                IconColumn::make('is_assigned')
                    ->label('Assigned')
                    ->boolean()
                    ->toggleable(isToggledHiddenByDefault: true),
                TextColumn::make('user.full_name')
                    ->label('Created By')
                    ->toggleable(isToggledHiddenByDefault: true),
            ])
            ->filters([
                SelectFilter::make('is_verified')
                    ->label('Is Verified')
                    ->options([
                        1 => 'Yes',
                        0 => 'No',
                    ])->default(0),
                SelectFilter::make('routearea_id')->label('Route Area'),
                SelectFilter::make('location_code')
                    ->options(function () {
                        return Consolidator::all()->pluck('company_name', 'code');
                    })
                    ->label('Consolidator'),
            ])->deferFilters(false)
            ->headerActions([
                ActionGroup::make([
                    CreateAction::make()
                        ->Icon('heroicon-o-plus')
                        ->color('primary')
                        ->mutateDataUsing(function (array $data): array {
                            $data['user_id'] = Auth::user()->id;

                            return $data;
                        })
                        ->slideOver()
                        ->modalHeading('Create Invoice'),
                    Action::make('dowload')
                        ->label('Download Invoice')
                        ->color('info')
                        ->Icon('heroicon-o-arrow-down-on-square')
                        ->disabled(),
                    ImportAction::make()
                        ->visible(function () {
                            return ! $this->getOwnerRecord()->is_unloaded;
                        })
                        ->importer(InvoiceImporter::class)
                        ->label('Upload Invoice')
                        ->color('warning')
                        ->Icon('heroicon-o-arrow-up-on-square')
                        ->options(['container_id' => $this->getOwnerRecord()->getKey(),
                            'warehouse_id' => $this->getOwnerRecord()->warehouse_id])
                        // Part 84: the whole file is checked first; one wrong box or a wrong column and nothing is imported
                        ->before(function (ImportAction $action, array $data): void {
                            $stream = $action->getUploadedFileStream($data['file']);
                            if (! $stream) {
                                return;
                            }
                            $reader = \League\Csv\Reader::from($stream);
                            if (filled($d = $action->getCsvDelimiter($reader))) {
                                $reader->setDelimiter($d);
                            }
                            $reader->setHeaderOffset($action->getHeaderOffset() ?? 0);
                            $problems = \App\Support\Manifest\ImportCheck::problems($reader->getRecords(), (array) ($data['columnMap'] ?? []));
                            if ($problems) {
                                \Filament\Notifications\Notification::make()->title('Not imported · fix these first')
                                    ->body(implode("\n", array_map(fn ($p) => '• '.$p, $problems)))->danger()->persistent()->send();
                                $action->halt();
                            }
                        }),

                    // Optional: Add any logic to be executed after importing
                ])->size(Size::Small)
                    ->label('Menu')
                    ->color('info')
                    ->button(),
            ])
            ->recordActions([
                ActionGroup::make([
                    EditAction::make()
                        ->color('primary')
                        ->slideOver(),
                    DeleteAction::make(),

                ]),
                // ->button()
                // ->color('info')
                // ->size(Size::Small)
                // ->label('Menu')
            ])
            ->toolbarActions([
                BulkActionGroup::make([
                    BulkAction::make('move')
                        ->label('Move to Container')
                        ->icon(Heroicon::ArrowTopRightOnSquare)
                        ->color('primary')
                        ->requiresConfirmation()
                        ->schema([
                            Callout::make('Instrucitons')
                                ->description('Please activate the container first before selecting it. Only active containers are available for selection')
                                ->info(),
                            Select::make('target_container_id')
                                ->label('Target Container')
                                ->options(function () {
                                    return Container::where('consolidator_id', $this->getOwnerRecord()->consolidator_id)
                                        ->where('is_active', true)
                                        ->pluck('container_no', 'id');
                                })
                                ->required(),
                        ])
                        ->action(function (Collection $records, $data) {

                            $container_data = Container::where('id', $data['target_container_id'])->first();

                            foreach ($records as $record) {
                                $record->update(
                                    [
                                        'container_id' => $data['target_container_id'],
                                        'batchno' => $container_data->batch_no,
                                    ]
                                );
                            }
                            Notification::make()
                                ->title('Invoices moved successfully')
                                ->success()
                                ->send();
                        }),
                    ExportBulkAction::make()
                        ->exporter(InvoiceExporter::class)
                        ->color('info')
                        ->icon('heroicon-o-document-arrow-up')
                        ->label('Export Invoices'),
                    DeleteBulkAction::make(),
                    BulkAction::make('is_priority')
                        ->label('Mark as Priority')
                        ->icon(Heroicon::ExclamationTriangle)
                        ->color('warning')
                        ->requiresConfirmation()
                        ->action(function (Collection $records) {
                            foreach ($records as $record) {
                                $record->update(['is_priority' => true]);
                            }
                        })
                        ->color('success'),
                ]),
            ]);
    }
}
DISPATCH_FILE_END_1

# ---------------------------------------------------------------- app/Support/Manifest/ImportCheck.php
mkdir -p 'app/Support/Manifest'
cat > 'app/Support/Manifest/ImportCheck.php' <<'DISPATCH_FILE_END_2'
<?php

namespace App\Support\Manifest;

/**
 * Part 84: Container › Invoices › Menu › Upload Invoice checks the whole file before anything is saved.
 * One wrong box (or a wrong column) and nothing is imported: the window stays open and says what to fix.
 */
class ImportCheck
{
    public const LABELS = [
        'invoice' => 'Invoice',
        'sender_name' => 'Sender name',
        'receiver_name' => 'Receiver name',
        'receiver_mobile_no' => 'Receiver mobile no',
        'boxtype' => 'Boxtype',
        'receiver_province' => 'Receiver province',
        'receiver_city' => 'Receiver city',
    ];

    /** Only digits and phone signs: + ( ) - . and spaces. */
    public static function numberOnly(string $v): bool
    {
        return $v !== '' && preg_match('/^[\d\s+().\-]+$/', $v) === 1 && preg_match('/\d/', $v) === 1;
    }

    public static function looksLikePhone(string $v): bool
    {
        return static::numberOnly($v) && strlen(preg_replace('/\D/', '', $v)) >= 7;
    }

    /** Why one value is wrong for its column, or null. */
    public static function why(string $field, string $v): ?string
    {
        $v = trim($v);

        return match ($field) {
            'invoice' => $v === '' ? 'is empty' : null,
            'sender_name', 'receiver_name', 'receiver_province', 'receiver_city' => $v === '' ? 'is empty' : (static::numberOnly($v) ? 'is a number, not a name' : null),
            'receiver_mobile_no' => preg_match('/\p{L}/u', $v) === 1 ? 'has letters, not a phone number' : null,
            'boxtype' => $v === '' ? 'is empty' : (static::looksLikePhone($v) ? 'looks like a phone number' : null),
            default => null,
        };
    }

    /**
     * @param  iterable<int, array<string, mixed>>  $records  rows keyed by the file's column names (header row not included)
     * @param  array<string, ?string>  $columnMap  field => column of the file
     * @return list<string> what to fix; empty = fine
     */
    public static function problems(iterable $records, array $columnMap): array
    {
        $out = [];
        // one column of the file used for two fields
        $used = [];
        foreach ($columnMap as $field => $col) {
            if (filled($col) && isset(self::LABELS[$field])) {
                $used[$col][] = self::LABELS[$field];
            }
        }
        foreach ($used as $col => $fields) {
            if (count($fields) > 1) {
                $out[] = implode(' and ', $fields).' both use the column “'.$col.'”. Pick the right column for each.';
            }
        }

        $bad = []; // field|why => [count, first rows]
        $n = 0;
        foreach ($records as $i => $row) {
            $n++;
            $line = (int) $i + 1; // the file's line (line 1 is the header)
            foreach (self::LABELS as $field => $label) {
                $col = $columnMap[$field] ?? null;
                if (blank($col)) {
                    continue;
                }
                $why = static::why($field, (string) ($row[$col] ?? ''));
                if ($why === null) {
                    continue;
                }
                $k = $field.'|'.$why;
                $bad[$k] ??= [0, []];
                $bad[$k][0]++;
                if (count($bad[$k][1]) < 3) {
                    $bad[$k][1][] = 'row '.$line.(trim((string) ($row[$col] ?? '')) !== '' ? ': '.mb_strimwidth(trim((string) $row[$col]), 0, 24, '…') : '');
                }
            }
        }
        foreach ($bad as $k => [$count, $rows]) {
            [$field, $why] = explode('|', $k, 2);
            $tip = match (true) {
                $field === 'boxtype' && $why === 'looks like a phone number' => ' Pick the column with Regular, Bulilit, Bagahe…',
                $field === 'receiver_mobile_no' => ' Pick the column with the mobile numbers.',
                $why === 'is a number, not a name' => ' Pick the column with the names.',
                default => '',
            };
            $out[] = self::LABELS[$field].' '.$why.' in '.$count.' of '.$n.' rows ('.implode('; ', $rows).').'.$tip;
        }

        return $out;
    }
}
DISPATCH_FILE_END_2

# ---------------------------------------------------------------- tests/Feature/ImportCheckPart84Test.php
mkdir -p 'tests/Feature'
cat > 'tests/Feature/ImportCheckPart84Test.php' <<'DISPATCH_FILE_END_3'
<?php

use App\Filament\Imports\InvoiceImporter;
use App\Support\Manifest\ImportCheck;
use Filament\Actions\Imports\ImportColumn;

$header = ['Invoice', 'Batch No', 'Box Type', 'Quantity', 'Sender', 'Receiver', 'Mobile Number', 'Home Number', 'Address', 'Barangay', 'Route id', 'Province', 'City', 'Location code'];

it('picks every column of the Forex manifest by its name', function () use ($header) {
    $lower = array_map('strtolower', $header);
    $map = [];
    foreach (InvoiceImporter::getColumns() as $col) {
        /** @var ImportColumn $col */
        // the same as Filament's ImportAction: the first column of the file that is one of the guesses
        $hit = \Illuminate\Support\Arr::first(array_intersect($lower, $col->getGuesses()));
        $map[$col->getName()] = $hit === null ? null : $header[array_search($hit, $lower, true)];
    }
    expect($map)->toBe([
        'invoice' => 'Invoice', 'batchno' => 'Batch No', 'sender_name' => 'Sender', 'receiver_name' => 'Receiver',
        'receiver_address' => 'Address', 'receiver_province' => 'Province', 'receiver_city' => 'City', 'receiver_barangay' => 'Barangay',
        'receiver_mobile_no' => 'Mobile Number', 'receiver_home_no' => 'Home Number', 'boxtype' => 'Box Type',
        'routearea_id' => 'Route id', 'location_code' => 'Location code',
    ]);
});

$rows = function () use ($header) {
    $data = [
        ['0141764', '72', 'Regular', '1', 'ANA CRUZ', 'BEN REYES', '+639171234567', '0', '12 MAIN ST', 'San Antonio', '10', 'Laguna', 'Bay', '03'],
        ['0141765', '72', 'Bulilit', '1', 'ANA CRUZ', 'BEN REYES', '+63(917)123-4567', '', 'BRGY', 'San Antonio', '', 'Laguna', 'Bay', '03'],
        ['0141766', '72', 'UMAC', '1', 'ANA CRUZ', 'CARL SY', '0', '00 000', '1', 'Poblacion', '18', 'Zambales', 'Olongapo', '03'],
        ['0141767', '72', 'Regular Extended', '1', 'ANA CRUZ', 'CARL SY', '123', '', 'PUROK 2', 'Poblacion', '18', 'Zambales', 'Olongapo', '03'],
    ];
    $out = [];
    foreach ($data as $i => $r) {
        $out[$i + 1] = array_combine($header, $r);
    }

    return $out;
};
$right = ['invoice' => 'Invoice', 'sender_name' => 'Sender', 'receiver_name' => 'Receiver', 'receiver_mobile_no' => 'Mobile Number',
    'boxtype' => 'Box Type', 'receiver_province' => 'Province', 'receiver_city' => 'City'];

it('lets a good file through, with placeholder phones and box types not in the list', function () use ($rows, $right) {
    expect(ImportCheck::problems($rows(), $right))->toBe([]);
});

it('stops the whole file when the columns are mixed up, and says what to fix', function () use ($rows, $right) {
    $wrong = ['receiver_mobile_no' => 'Receiver', 'boxtype' => 'Mobile Number'] + $right;
    $p = ImportCheck::problems($rows(), $wrong);
    expect(implode("\n", $p))
        ->toContain('Receiver name and Receiver mobile no both use the column “Receiver”')
        ->toContain('Receiver mobile no has letters, not a phone number in 4 of 4 rows (row 2: BEN REYES')
        ->toContain('Boxtype looks like a phone number in 2 of 4 rows (row 2: +639171234567');
});

it('stops the file for one box with no receiver, naming the row', function () use ($rows, $right) {
    $r = $rows();
    $r[3]['Receiver'] = '';
    expect(ImportCheck::problems($r, $right))->toBe(['Receiver name is empty in 1 of 4 rows (row 4).']);
});
DISPATCH_FILE_END_3

echo "▶ Clearing caches"
php artisan optimize:clear
php artisan queue:restart >/dev/null 2>&1 || true   # the worker picks up the new code

echo "▶ Running the tests"
php artisan test --filter="ImportCheckPart84Test|FixColumnsPart83Test|Import" || echo "Some tests failed — send the red text for help."

echo
echo "✓ Done. Backup: $BACKUP"
