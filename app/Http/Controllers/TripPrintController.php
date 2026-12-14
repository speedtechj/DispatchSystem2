<?php

namespace App\Http\Controllers;

use App\Models\Deliverylog;
use App\Models\Invoice;
use App\Support\Maps\TripSorter;
use App\Support\Trips\AsLoaded;
use Illuminate\Http\Request;
use Symfony\Component\HttpFoundation\Response;

/**
 * Part 94 (board 130): print a trip's receipts in the order they were loaded (door first), one part at
 * a time (at most the print limit), and the loading list as it was really loaded (board 128).
 */
class TripPrintController extends InvoiceController
{
    /** /trip-print/{trip}?order=door&part=1&together=1 */
    public function receipts(Request $request, int $trip): Response
    {
        $trip = Deliverylog::findOrFail($trip);
        abort_unless(TripSorter::canSee($request->user(), $trip), 404);
        $order = AsLoaded::order($request->query('order', 'door'));
        $together = (bool) $request->query('together', 1);
        $parts = AsLoaded::parts($trip, $order, $together);
        $n = max(1, (int) $request->query('part', 1));
        abort_if(! isset($parts[$n - 1]), 404);

        $part = $parts[$n - 1];
        $total = array_sum(array_map('count', $parts));
        $first = 1 + array_sum(array_map('count', array_slice($parts, 0, $n - 1)));
        $invoices = Invoice::whereKey(array_column($part, 'invoice_id'))->get()->keyBy('id');

        $pages = [];
        foreach ($part as $i => $row) {
            if (! ($invoice = $invoices[$row['invoice_id']] ?? null)) {
                continue;
            }
            $no = $first + $i;
            $stamp = $no.' of '.$total.($order === 'door' && $no === 1 ? ' · door' : '').($row['zone'] ? ' · '.strtoupper($row['zone']).' · stop '.$row['stop'] : '')
                .($row['loaded_at'] ? '' : ' · not scanned');
            $pages[] = static::stamp($this->receiptHtml($invoice), $stamp);
        }
        abort_if($pages === [], 404);
        $response = $this->pdf($pages, 'trip-'.$trip->trip_number.'-part'.$n.'.pdf');
        if ($response->isSuccessful() && str_contains((string) $response->headers->get('Content-Type'), 'pdf')) {
            AsLoaded::markPrinted($trip, $order, $together, $part); // the ✓ in the Print window
        }

        return $response;
    }

    /** A small line above the receipt: "1 of 37 · door · BACK · stop 1". The receipt itself is unchanged. */
    public static function stamp(string $html, string $text): string
    {
        $line = '<div style="text-align:right;font:bold 9px Arial,Helvetica,sans-serif;color:#000;margin:0 0 2px">'.e($text).'</div>';

        return preg_match('~<body[^>]*>~i', $html) ? preg_replace('~(<body[^>]*>)~i', '$1'.$line, $html, 1) : $line.$html;
    }

    /** Board 128: the loading list as really loaded (first loaded on top = deep inside). */
    public function loadedList(Request $request, int $trip): \Illuminate\Http\Response
    {
        $trip = Deliverylog::with('truck')->findOrFail($trip);
        abort_unless(TripSorter::canSee($request->user(), $trip), 404);
        $rows = AsLoaded::rows($trip, 'front', false);

        return response()->view('maps.loading-list-as-loaded', [
            'trip' => $trip,
            'rows' => $rows->filter(fn ($r) => $r['loaded_at'])->values(),
            'missing' => $rows->reject(fn ($r) => $r['loaded_at'])->values(),
        ]);
    }
}
