<?php

namespace App\Support\Boxes;

use App\Models\BoxPhoto;
use App\Models\DeliveryAttempt;
use App\Models\DeliveryReversal;
use App\Models\Invoiceissue;
use App\Models\Tripinvoice;
use Illuminate\Support\Facades\DB;

/**
 * Part 60: Box history from the office and the Delivery app, by model hooks.
 * A scan station writes its own event (BoxEvents::$quiet is on meanwhile), so a box loaded by a scan is not written twice.
 */
class BoxEventHooks
{
    public static function register(): void
    {
        $trip = fn (?int $id) => $id ? DB::table('deliverylogs')->where('id', $id)->value('trip_number') : null;

        Tripinvoice::created(function (Tripinvoice $t) use ($trip) {
            if (BoxEvents::$quiet || ! $t->invoice_id) {
                return;
            }
            $no = $trip($t->deliverylog_id);
            BoxEvents::log((int) $t->invoice_id, 'trip', 'Put on '.($no ? 'trip '.$no : 'a trip'), ['code' => $t->invoice, 'ref_type' => 'trip', 'ref_id' => $t->deliverylog_id]);
        });

        Tripinvoice::deleted(function (Tripinvoice $t) use ($trip) {
            if (BoxEvents::$quiet || ! $t->invoice_id) {
                return;
            }
            $no = $trip($t->deliverylog_id);
            BoxEvents::log((int) $t->invoice_id, 'trip', 'Taken off '.($no ? 'trip '.$no : 'the trip'), ['code' => $t->invoice, 'result' => 'warn', 'ref_type' => 'trip', 'ref_id' => $t->deliverylog_id]);
        });

        Tripinvoice::updated(function (Tripinvoice $t) use ($trip) {
            if (BoxEvents::$quiet || ! $t->invoice_id) {
                return;
            }
            $id = (int) $t->invoice_id;
            $ref = ['code' => $t->invoice, 'ref_type' => 'trip', 'ref_id' => $t->deliveryloghub_id ?: $t->deliverylog_id];
            if ($t->wasChanged('is_delivered') && $t->is_delivered) {
                BoxEvents::log($id, 'deliver', 'Delivered', $ref + ['user' => $t->delivered_by ? (int) $t->delivered_by : \Illuminate\Support\Facades\Auth::user()]);
            }
            if ($t->wasChanged('is_loaded')) {
                $no = $trip($t->deliverylog_id);
                $t->is_loaded
                    ? BoxEvents::log($id, 'load', 'Loaded on '.($no ? 'trip '.$no : 'the truck'), $ref)
                    : BoxEvents::log($id, 'undo', 'Load undone', $ref + ['result' => 'warn', 'detail' => $no ? 'Trip '.$no : null]);
            }
            if ($t->wasChanged('deliveryloghub_id') && $t->deliveryloghub_id) {
                $no = $trip($t->deliveryloghub_id);
                BoxEvents::log($id, 'trip', 'Put on hub trip '.($no ?? ''), $ref);
            }
        });

        DeliveryAttempt::created(function (DeliveryAttempt $a) {
            BoxEvents::log((int) $a->invoice_id, 'fail', 'Not delivered · '.($a->reason?->getLabel() ?? 'no reason'), [
                'user' => $a->user_id ? (int) $a->user_id : null, 'result' => 'warn', 'detail' => $a->note ? '"'.$a->note.'"' : null,
                'ref_type' => 'trip', 'ref_id' => $a->deliverylog_id, 'meta' => ['photos' => count((array) $a->photos)],
            ]);
        });

        DeliveryReversal::created(function (DeliveryReversal $r) {
            BoxEvents::log((int) $r->invoice_id, 'undo', 'Delivery undone · '.($r->reason?->getLabel() ?? ''), [
                'user' => $r->user_id ? (int) $r->user_id : null, 'result' => 'warn', 'detail' => $r->note ? '"'.$r->note.'"' : null,
                'ref_type' => 'trip', 'ref_id' => $r->deliverylog_id,
            ]);
        });

        BoxPhoto::created(function (BoxPhoto $p) {
            if (! $p->invoice_id) {
                return;
            }
            $cond = $p->condition ? (BoxPhoto::CONDITIONS[$p->condition] ?? $p->condition) : null;
            BoxEvents::log((int) $p->invoice_id, 'photo', 'Photo · '.(BoxPhoto::SHORT[$p->step] ?? $p->step).($cond && $p->condition !== 'good' ? ' · '.$cond : ''), [
                'user' => $p->user_id ? (int) $p->user_id : null, 'code' => $p->invoice,
                'result' => $p->condition && $p->condition !== 'good' ? 'warn' : 'ok', 'detail' => $p->note,
                'meta' => ['photo' => $p->id],
            ]);
        });

        Invoiceissue::created(function (Invoiceissue $i) {
            if (! $i->invoice_id) {
                return;
            }
            $type = $i->boxissue_id ? DB::table('boxissues')->where('id', $i->boxissue_id)->value('issue_type') : null;
            BoxEvents::log((int) $i->invoice_id, 'issue', 'Issue · '.($type ?? 'opened'), ['code' => $i->invoice, 'result' => 'warn', 'detail' => $i->remarks,
                'user' => $i->user_id ? (int) $i->user_id : \Illuminate\Support\Facades\Auth::user()]);
        });
    }
}
