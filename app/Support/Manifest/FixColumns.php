<?php

namespace App\Support\Manifest;

use App\Models\Container;
use App\Models\Invoice;
use App\Models\User;
use App\Support\Boxes\BoxEvents;
use Illuminate\Support\Facades\DB;
use OpenSpout\Reader\CSV\Reader as CsvReader;
use OpenSpout\Reader\XLSX\Reader as XlsxReader;

/**
 * Part 83 (board 119): Dev panel › Maintenance › Fix columns from manifest.
 * A container imported with the wrong columns (e.g. the mobile in Boxtype) is fixed from its manifest file:
 * only the ticked columns change, matched by invoice number (and receiver when two boxes share a number).
 * Nothing is deleted or added, no status is sent.
 */
class FixColumns
{
    public const FIELDS = [
        'receiver_mobile_no' => 'Mobile No',
        'boxtype' => 'Boxtype',
        'receiver_home_no' => 'Home No',
        'receiver_name' => 'Receiver',
        'receiver_address' => 'Address',
        'receiver_province' => 'Province',
        'receiver_city' => 'City',
        'receiver_barangay' => 'Barangay',
    ];

    /** Ticked at first: the two columns that were mixed up. */
    public const DEFAULT_ON = ['receiver_mobile_no', 'boxtype'];

    /** Words in a header that point to a column. */
    protected const GUESS = [
        'invoice' => ['invoice', 'inv no', 'inv#', 'box no', 'box #', 'tracking', 'hawb', 'waybill'],
        'receiver_name' => ['receiver name', 'consignee name', 'receiver', 'consignee', 'recipient'],
        'receiver_mobile_no' => ['mobile', 'cell', 'contact', 'phone', 'cp no', 'cp#'],
        'receiver_home_no' => ['home', 'landline', 'tel'],
        'boxtype' => ['box type', 'boxtype', 'box size', 'type of box', 'box'],
        'receiver_address' => ['address', 'street'],
        'receiver_province' => ['province'],
        'receiver_city' => ['city', 'municipality', 'town'],
        'receiver_barangay' => ['barangay', 'brgy'],
    ];

    /**
     * The first sheet: the header row (the first row with 3 or more filled cells) and the rows under it.
     *
     * @return array{headers: list<string>, rows: list<list<string>>}
     */
    public static function read(string $path, string $ext): array
    {
        $ext = strtolower($ext);
        if (! in_array($ext, ['xlsx', 'csv', 'txt'], true)) {
            throw new \InvalidArgumentException('Use the manifest as Excel (.xlsx) or CSV. For an old .xls file, open it in Excel and save it as .xlsx.');
        }
        if ($ext === 'xlsx') {
            $reader = new XlsxReader;
        } else {
            // CSV: comma, semicolon or tab, whichever the first line uses most
            $first = (string) fgets(fopen($path, 'r'));
            $opt = new \OpenSpout\Reader\CSV\Options;
            $opt->FIELD_DELIMITER = collect([',' => substr_count($first, ','), ';' => substr_count($first, ';'), "\t" => substr_count($first, "\t")])->sortDesc()->keys()->first() ?: ',';
            $reader = new CsvReader($opt);
        }
        $reader->open($path);
        $headers = null;
        $rows = [];
        foreach ($reader->getSheetIterator() as $sheet) {
            foreach ($sheet->getRowIterator() as $row) {
                $cells = array_map(fn ($v) => $v instanceof \DateTimeInterface ? $v->format('Y-m-d') : trim((string) $v), $row->toArray());
                if (count(array_filter($cells, fn ($c) => $c !== '')) === 0) {
                    continue;
                }
                if ($headers === null) {
                    if (count(array_filter($cells, fn ($c) => $c !== '')) >= 3) {
                        $headers = $cells;
                    }

                    continue;
                }
                $rows[] = $cells;
                if (count($rows) >= 10000) {
                    break 2;
                }
            }
            break; // first sheet only
        }
        $reader->close();

        return ['headers' => array_values($headers ?? []), 'rows' => $rows];
    }

    /** @return array<string, ?int> field (and 'invoice') => the column it most likely is */
    public static function guess(array $headers): array
    {
        $out = [];
        $taken = [];
        foreach (self::GUESS as $field => $words) {
            $out[$field] = null;
            foreach ($words as $w) {
                foreach ($headers as $i => $h) {
                    $h = strtolower(trim((string) $h));
                    if ($h !== '' && ! in_array($i, $taken, true) && str_contains($h, $w)) {
                        $out[$field] = $i;
                        $taken[] = $i;
                        break 2;
                    }
                }
            }
        }

        return $out;
    }

    /** Invoice numbers match even when Excel dropped the leading zeros (0141764 = 141764). */
    public static function key(?string $v): string
    {
        $v = strtoupper(preg_replace('/\s+/', '', trim((string) $v)));

        return ctype_digit($v) ? (ltrim($v, '0') ?: '0') : $v;
    }

    protected static function norm(?string $v): string
    {
        return strtoupper(preg_replace('/\s+/', ' ', trim((string) $v)));
    }

    /**
     * What would change. Nothing is saved.
     *
     * @param  array<string, int>  $map  field => column of the file (ticked fields only)
     * @return array{change: int, same: int, missing: int, extra: int, rows: list<array>}
     */
    public static function plan(Container $c, array $rows, int $invoiceCol, ?int $receiverCol, array $map): array
    {
        $byInvoice = [];
        foreach ($rows as $r) {
            $no = trim((string) ($r[$invoiceCol] ?? ''));
            if ($no !== '') {
                $byInvoice[self::key($no)][] = $r;
            }
        }
        $boxes = Invoice::where('container_id', $c->id)->orderBy('id')->get(array_merge(['id', 'invoice', 'receiver_name'], array_keys($map)));
        $seen = [];
        $out = ['change' => 0, 'same' => 0, 'missing' => 0, 'extra' => 0, 'rows' => []];
        foreach ($boxes as $box) {
            $key = self::key($box->invoice);
            $cands = $byInvoice[$key] ?? [];
            if (count($cands) > 1 && $receiverCol !== null) {
                $cands = array_values(array_filter($cands, fn ($r) => self::norm($r[$receiverCol] ?? '') === self::norm($box->receiver_name))) ?: $cands;
            }
            if (! $cands) {
                $out['missing']++;
                $out['rows'][] = ['id' => $box->id, 'invoice' => $box->invoice, 'receiver' => $box->receiver_name, 'state' => 'missing', 'diff' => []];

                continue;
            }
            $seen[$key] = true;
            $file = $cands[0];
            $diff = [];
            foreach ($map as $field => $col) {
                $new = trim((string) ($file[$col] ?? ''));
                $old = (string) $box->{$field};
                if ($new !== '' && $new !== trim($old)) {
                    $diff[$field] = [$old, mb_substr($new, 0, 255)];
                }
            }
            $diff ? $out['change']++ : $out['same']++;
            $out['rows'][] = ['id' => $box->id, 'invoice' => $box->invoice, 'receiver' => $box->receiver_name, 'state' => $diff ? 'change' : 'same', 'diff' => $diff];
        }
        $out['extra'] = count(array_diff_key($byInvoice, $seen));

        return $out;
    }

    /** Save the changes of a plan; one Box history line per box. Returns how many boxes changed. */
    public static function apply(Container $c, array $plan, ?User $by, string $file): int
    {
        $n = 0;
        DB::transaction(function () use ($c, $plan, $by, $file, &$n) {
            foreach ($plan['rows'] as $r) {
                if ($r['state'] !== 'change') {
                    continue;
                }
                // a query update: no model events, so no status goes to the consolidator
                Invoice::whereKey($r['id'])->where('container_id', $c->id)->update(array_map(fn ($d) => $d[1], $r['diff']));
                $what = collect($r['diff'])->map(fn ($d, $f) => (self::FIELDS[$f] ?? $f).': '.($d[0] === '' ? '—' : $d[0]).' → '.$d[1])->join(' · ');
                BoxEvents::log((int) $r['id'], 'office', 'Fixed from manifest: '.collect(array_keys($r['diff']))->map(fn ($f) => self::FIELDS[$f] ?? $f)->join(', '),
                    ['user' => $by, 'detail' => mb_substr($what.' · '.$file, 0, 250), 'result' => 'info']);
                $n++;
            }
        });
        \App\Support\Dev\Dev::log('tool', ['tool' => 'fix_columns', 'container' => $c->container_no, 'changed' => $n, 'file' => $file]);

        return $n;
    }
}
