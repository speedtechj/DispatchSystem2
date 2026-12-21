<?php

namespace App\Http\Controllers;

use App\Models\Invoice;
use App\Models\Pickups\CustomerPickupRelease;
use App\Support\Pickups\CustomerPickups;
use Illuminate\Http\Request;
use Illuminate\Support\Facades\Storage;
use Symfony\Component\HttpFoundation\Response;

/**
 * Part 121 (boards 151c, 151d): the delivery receipt of picked-up boxes, printed in the office.
 * The same template as a delivery; the lines are filled from the Scan app and stamped "Picked up at …".
 */
class PickupReceiptController extends InvoiceController
{
    protected function allowed(Request $request, CustomerPickupRelease $r): bool
    {
        $u = $request->user();
        if (! $u) {
            return false;
        }
        // the office: an admin account (the super_admin role alone is not enough: every demo account has it)
        if ($u->is_admin || $u->panelcategory?->code === 'adm') {
            return true;
        }
        $p = CustomerPickups::placeOf($u);

        return $p && $p['type'] === $r->place_type && $p['id'] === (int) $r->place_id;
    }

    public function receipt(Request $request, int $release): Response
    {
        $r = CustomerPickupRelease::with('pickups')->findOrFail($release);
        abort_unless($this->allowed($request, $r), 403);
        $ids = $r->pickups->pluck('invoice_id');
        if ($request->filled('box')) {
            $ids = $ids->intersect([(int) $request->query('box')]);
        }
        $boxes = Invoice::whereIn('id', $ids)->orderBy('invoice')->get();
        abort_if($boxes->isEmpty(), 404);

        $pages = $boxes->map(function (Invoice $box) {
            $data = static::receiptData($box);
            // no truck, no driver: the customer took it at the warehouse or hub
            $data['driver'] = (object) ['full_name' => 'Customer pickup'];
            $data['leadman'] = (object) ['full_name' => '—'];
            $data['truck'] = (object) ['plate_no' => '—', 'description' => '—'];
            $data['signed'] = CustomerPickups::receiptFill($box);

            return view('invoices.pdfinvoice', $data)->render();
        })->all();

        return $this->pdf($pages, 'pickup-'.$r->id.'.pdf');
    }

    /** The ID photo, the photo of the person or the signature (private files). */
    public function proof(Request $request, int $release, string $what): Response
    {
        $r = CustomerPickupRelease::findOrFail($release);
        abort_unless($this->allowed($request, $r), 403);
        $path = match ($what) {
            'id' => $r->id_photo, 'person' => $r->person_photo, 'signature' => $r->signature, default => null,
        };
        abort_unless($path && Storage::disk('local')->exists($path), 404);

        return response(Storage::disk('local')->get($path), 200, [
            'Content-Type' => str_ends_with($path, '.png') ? 'image/png' : 'image/jpeg',
            'Cache-Control' => 'private, max-age=600',
            'X-Robots-Tag' => 'noindex',
        ]);
    }
}
