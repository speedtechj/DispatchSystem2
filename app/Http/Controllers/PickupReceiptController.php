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
        return $this->allowedAt($request, (string) $r->place_type, (int) $r->place_id);
    }

    protected function allowedAt(Request $request, string $type, int $id): bool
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

        return $p && $p['type'] === $type && $p['id'] === $id;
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

    /**
     * Part 121d (board 151e): before the pickup, from Waiting. Each box of the customer waiting at this place:
     * the receipt stamped FOR PICKUP, the lines blank for the customer to fill and sign by hand.
     */
    public function waiting(Request $request, int $pickup): Response
    {
        $p = \App\Models\Pickups\CustomerPickup::with('box', 'marker')->where('state', 'waiting')->findOrFail($pickup);
        abort_unless($this->allowedAt($request, (string) $p->place_type, (int) $p->place_id), 403);

        return $this->pdf(static::waitingPages($p), 'for-pickup-'.$p->id.'.pdf');
    }

    /** The pages of the receipt before the pickup (one per waiting box of the customer). @return list<string> */
    public static function waitingPages(\App\Models\Pickups\CustomerPickup $p): array
    {
        $set = $p->box?->set_key;
        $rows = $set ? \App\Models\Pickups\CustomerPickup::with('box', 'marker')->where('state', 'waiting')->where('place_type', $p->place_type)->where('place_id', $p->place_id)
            ->whereIn('invoice_id', Invoice::where('set_key', $set)->select('id'))->get() : collect([$p]);
        $rows = $rows->filter(fn ($r) => $r->box)->sortBy('invoice')->values();
        $place = CustomerPickups::placeName((string) $p->place_type, (int) $p->place_id);

        return $rows->map(function ($r) use ($rows, $place) {
            $data = static::receiptData($r->box);
            $data['driver'] = (object) ['full_name' => 'Customer pickup'];
            $data['leadman'] = (object) ['full_name' => '—'];
            $data['truck'] = (object) ['plate_no' => '—', 'description' => '—'];
            $data['signed'] = ['blank' => true, 'stamp' => 'FOR PICKUP AT '.\Illuminate\Support\Str::upper($place), 'stamp_color' => '#b45309',
                'stamp_at' => 'marked '.$r->marked_at?->format('M j, Y'), 'truck' => '—',
                'remarks' => 'For customer pickup at '.$place.' · marked by '.($r->marker?->full_name ?? '—').' · '.$rows->count().' '.\Illuminate\Support\Str::plural('box', $rows->count()).($r->note ? ' · “'.$r->note.'”' : '')];

            return view('invoices.pdfinvoice', $data)->render();
        })->all();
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
