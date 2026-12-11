#!/usr/bin/env bash
#
# Dispatch System — Part 84b: message order
# Only the files changed in this step; the rest of your project is left as it is.
#
#   cd /var/www/vhosts/icargoxpress.net/wmsv2.icargoxpress.net   (or your project folder)
#   bash part84b-import-check-fix.sh

set -euo pipefail
[ -f artisan ] || { echo "Run this from inside your DispatchSystem project folder (the one with 'artisan')."; exit 1; }

STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP="../DispatchSystem-backup-$STAMP.tar.gz"
echo "▶ Backing up the project to $BACKUP"
tar -czf "$BACKUP" --exclude=vendor --exclude=node_modules --exclude=storage/logs .

echo "▶ Writing 1 files"

# ---------------------------------------------------------------- app/Support/Manifest/ImportCheck.php
mkdir -p 'app/Support/Manifest'
cat > 'app/Support/Manifest/ImportCheck.php' <<'DISPATCH_FILE_END_0'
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
        foreach (self::LABELS as $field => $label) { // always in the same order as the form
            if (filled($col = $columnMap[$field] ?? null)) {
                $used[$col][] = $label;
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
DISPATCH_FILE_END_0

echo "▶ Clearing caches"
php artisan optimize:clear
php artisan queue:restart >/dev/null 2>&1 || true   # the worker picks up the new code

echo "▶ Running the tests"
php artisan test --filter="ImportCheckPart84Test" || echo "Some tests failed — send the red text for help."

echo
echo "✓ Done. Backup: $BACKUP"
