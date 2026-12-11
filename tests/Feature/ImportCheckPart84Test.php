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
