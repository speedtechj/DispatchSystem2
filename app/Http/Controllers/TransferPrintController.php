<?php

namespace App\Http\Controllers;

use App\Models\Invoice;
use App\Models\Whdeliverylog;
use App\Support\Transfers\TransferPrint;
use App\Support\Transfers\Transfers;
use Illuminate\Http\Request;
use Symfony\Component\HttpFoundation\Response;

/** Part 97 (board 132c): a transfer trip's receipts one part at a time, and transfer lists for one or more trips. */
class TransferPrintController extends InvoiceController
{
    /** /transfer-print/{trip}?order=place&part=1&only=0 */
    public function receipts(Request $request, int $trip): Response
    {
        $trip = Whdeliverylog::findOrFail($trip);
        abort_unless(Transfers::canSee($request->user(), $trip), 404);
        $order = TransferPrint::order($request->query('order'));
        $only = (bool) $request->query('only', 0);
        $parts = TransferPrint::parts($trip, $order, true, $only);
        $n = max(1, (int) $request->query('part', 1));
        abort_if(! isset($parts[$n - 1]), 404);

        $part = $parts[$n - 1];
        $total = array_sum(array_map('count', $parts));
        $first = 1 + array_sum(array_map('count', array_slice($parts, 0, $n - 1)));
        $invoices = Invoice::whereKey(array_column($part, 'invoice_id'))->get()->keyBy('id');
        $pages = [];
        foreach ($part as $i => $row) {
            if ($invoice = $invoices[$row['invoice_id']] ?? null) {
                $pages[] = TripPrintController::stamp($this->receiptHtml($invoice), ($first + $i).' of '.$total.' · Part '.$n.' · '.$row['place']);
            }
        }
        abort_if($pages === [], 404);
        $response = $this->pdf($pages, 'transfer-'.$trip->trip_number.'-part'.$n.'.pdf');
        if ($response->isSuccessful() && str_contains((string) $response->headers->get('Content-Type'), 'pdf')) {
            TransferPrint::markPrinted($trip, $order, true, $only, $part);
        }

        return $response;
    }

    /**
     * Part 97e: the Print page in its own tab (no popup over the trips list, which made the page hang):
     * the order, “only not received”, the parts with ✓ printed, Print next part, and the transfer list.
     */
    public function choose(Request $request, int $trip): \Illuminate\Http\Response
    {
        $trip = \App\Support\Transfers\Transfers::find($trip);
        abort_unless($trip && Transfers::canSee($request->user(), $trip), 404);
        $order = TransferPrint::order($request->query('order'));
        $only = (bool) $request->query('only', 0);
        $parts = TransferPrint::parts($trip, $order, true, $only);
        $from = 1;
        $list = [];
        foreach ($parts as $i => $p) {
            $list[] = ['n' => $i + 1, 'text' => TransferPrint::partText($p, $from), 'count' => count($p),
                'url' => route('transfer.print-receipts', ['trip' => $trip->id, 'order' => $order, 'part' => $i + 1, 'only' => (int) $only]),
                'printed' => TransferPrint::printed($trip, $order, true, $only, $p)];
            $from += count($p);
        }
        $all = TransferPrint::rows($trip);

        return response()->view('transfers.print-choose', [
            'trip' => $trip, 'order' => $order, 'only' => $only, 'parts' => $list, 'orders' => TransferPrint::ORDERS,
            'limit' => InvoiceController::bulkLimit(), 'total' => $all->count(), 'notReceived' => $all->where('received', false)->count(),
            'listUrl' => route('transfer.lists', ['ids' => $trip->id]),
        ]);
    }

    /** /transfer-lists?ids=1,2,3 — one short list per trip: places, boxes, a tick box (to check at the other warehouse). */
    public function lists(Request $request): \Illuminate\Http\Response
    {
        $ids = collect(explode(',', (string) $request->query('ids')))->map(fn ($v) => (int) $v)->filter()->unique()->take(50);
        $trips = $ids->map(fn ($id) => Transfers::find($id))->filter(fn ($t) => Transfers::canSee($request->user(), $t))->values();
        abort_if($trips->isEmpty(), 404);

        return response()->view('transfers.list-paper', [
            'trips' => $trips->map(fn ($t) => ['trip' => $t, 'driver' => Transfers::driver($t), 'places' => Transfers::places($t)]),
        ]);
    }
}
