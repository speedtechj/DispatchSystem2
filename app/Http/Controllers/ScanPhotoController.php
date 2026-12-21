<?php

namespace App\Http\Controllers;

use App\Models\BoxPhoto;
use App\Models\Invoice;
use App\Models\PhotoSetting;
use App\Support\Photos\BoxPhotos;
use App\Support\ScanModes;
use Illuminate\Http\JsonResponse;
use Illuminate\Http\Request;

/**
 * Scan app: a box photo sent in the back (board 51), so the crew scans the next box while it uploads.
 * Only for a box this person just scanned in the Scan app (kept in the session for 2 hours).
 */
class ScanPhotoController extends Controller
{
    public function store(Request $request): JsonResponse
    {
        $data = $request->validate([
            'photo' => 'required|image|max:12288',
            'invoice_id' => 'required|integer',
            'condition' => 'nullable|string|in:'.implode(',', array_keys(BoxPhoto::CONDITIONS)),
            'note' => 'nullable|string|max:250',
        ], ['photo.image' => 'That file is not a photo.']);

        $ok = session('scan-app.photo-ok', [])[(int) $data['invoice_id']] ?? null;
        $user = $request->user();
        // Part 105: a box sorted in Sort to trips (no scan mode: the step and trip come with it)
        if ($ok && ($ok['mode'] ?? null) === 'sort' && ($ok['at'] ?? 0) >= now()->subHours(2)->timestamp) {
            $step = (string) ($ok['step'] ?? 'load');
            if (! PhotoSetting::current()->allows($step)) {
                return response()->json(['message' => 'Photos are off for this scan.'], 403);
            }
            $note = trim('Sort to trips'.(! empty($data['note']) ? ' · '.$data['note'] : ''));
            $photo = BoxPhotos::store($request->file('photo'), $step, Invoice::findOrFail((int) $data['invoice_id']), (array) ($ok['context'] ?? []), $user, $data['condition'] ?? null, $note);

            return response()->json(['id' => $photo->id, 'issue' => $photo->condition && $photo->condition !== 'good']);
        }
        // Part 121: a box handed to the customer (Customer pickup in the Scan app)
        if ($ok && ($ok['mode'] ?? null) === 'pickup' && ($ok['at'] ?? 0) >= now()->subHours(2)->timestamp) {
            $note = trim('Customer pickup'.(! empty($data['note']) ? ' · '.$data['note'] : ''));
            $photo = BoxPhotos::store($request->file('photo'), 'pickup', Invoice::findOrFail((int) $data['invoice_id']), (array) ($ok['context'] ?? []), $user, $data['condition'] ?? null, $note);

            return response()->json(['id' => $photo->id, 'issue' => false]);
        }
        $mode = $ok ? (ScanModes::for($user)[$ok['mode']] ?? null) : null;
        if (! $ok || ! $mode || ($ok['at'] ?? 0) < now()->subHours(2)->timestamp) {
            return response()->json(['message' => 'Scan the box again, then take the photo.'], 403);
        }
        $station = app($mode['class']);
        $station->data = [$mode['field'] => $ok['choice']];
        $step = $station->photoStep();
        if (! $step || ! PhotoSetting::current()->allows($step)) {
            return response()->json(['message' => 'Photos are off for this scan.'], 403);
        }
        $invoice = Invoice::findOrFail((int) $data['invoice_id']);
        // Part 78 (board 117): a photo of a box verified before (the phone hung) is marked "added later"
        $note = $data['note'] ?? null;
        if (! empty($ok['later'])) {
            $note = trim(($note ? $note.' · ' : '').'added later');
        }
        $photo = BoxPhotos::store($request->file('photo'), $step, $invoice, $station->photoContext(), $user, $data['condition'] ?? null, $note);

        // Part 72: tell the phone when a photo that is not Good made (or joined) an Invoice issue
        return response()->json(['id' => $photo->id, 'issue' => $photo->condition && $photo->condition !== 'good']);
    }
}
