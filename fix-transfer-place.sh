#!/usr/bin/env bash
# Fix "Transfer to warehouse / hub · Cavite" that should say Tarlac (Part 85 bug).
#   bash fix-transfer-place.sh            → preview only, nothing changes
#   bash fix-transfer-place.sh --apply    → send the corrections
# - Waiting statuses (not sent yet): the place is changed before sending.
# - Sent statuses: a correction is sent with the same time and the same person as the wrong one,
#   marked "corrects" (like Undo). The wrong one is marked undone, so running again does nothing twice.
set -euo pipefail
cd /var/www/vhosts/icargoxpress.net/wmsv2.icargoxpress.net
OWNER=$(stat -c %U .)
APPLY=false
[ "${1:-}" = "--apply" ] && APPLY=true
echo "▶ $([ "$APPLY" = true ] && echo 'APPLY: sending corrections' || echo 'PREVIEW: nothing changes')"

PHPCODE='
$apply = '"$APPLY"';
$wh = \App\Models\Warehouse::pluck("name","id");
$fixed = 0; $sent = 0; $skip = 0;
$events = \App\Models\Connectors\ConnectorEvent::whereIn("code",["ds.transfer","ds.transfer_out"])
  ->whereNull("corrects")->whereNull("undone_by")->whereNotIn("state",["cancelled","refused","skipped"])
  ->where(fn($q)=>$q->where("source","like","transfer:%")->orWhere("source","like","whload:%"))->orderBy("id")->get();
foreach ($events as $e) {
  $row = \App\Models\Whtripinvoice::find((int) explode(":", (string) $e->source)[1]);
  if (! $row) { $skip++; continue; }
  $trip = \App\Models\Whdeliverylog::find($row->whdeliverylog_id);
  $right = $wh[$trip?->warehouse_id] ?? null;
  if (! $right || $right === $e->place) continue;
  $waiting = in_array($e->state, ["hold","trip","ready"], true) && ! $e->sent_at;
  $at = $e->happened_at ?? $e->created_at;
  echo ($waiting ? "fix before sending " : "send correction    ").$e->invoice." | ".$e->code." | ".$e->place." → ".$right." | trip ".$trip?->trip_number." | ".\Illuminate\Support\Carbon::parse($at)->format("M j g:i A").PHP_EOL;
  if ($waiting) {
    if ($apply) { $p = (array) $e->payload; $p["place"] = $right; $p["location"] = strtoupper($right); $p["label"] = \App\Support\Connectors\Codes::label($e->code, $right);
      $e->update(["place" => $right, "label" => $p["label"], "payload" => $p]); }
    $fixed++; continue;
  }
  if ($apply) {
    $inv = \App\Models\Invoice::find($e->invoice_id);
    if (! $inv) { $skip++; continue; }
    $new = \App\Support\Connectors\Recorder::record($inv, $e->code, $right, [
      "corrects" => $e->uid, "source" => "fix:".$e->id, "link_id" => $e->connector_link_id,
      "at" => \Illuminate\Support\Carbon::parse($at), "user" => $e->user_id ? (int) $e->user_id : null,
      "trip" => $trip?->trip_number, "location" => $right, "reason" => "Place corrected: ".$e->place." → ".$right]);
    if ($new) { $e->update(["undone_by" => $new->uid]); } else { $skip++; continue; }
  }
  $sent++;
}
echo PHP_EOL.($apply ? "DONE" : "PREVIEW")." · fixed before sending: ".$fixed." · corrections".($apply ? " sent: " : " to send: ").$sent." · skipped: ".$skip.PHP_EOL;
'
sudo -u "$OWNER" /opt/plesk/php/8.4/bin/php artisan tinker --execute="$PHPCODE"
[ "$APPLY" = true ] || echo "Looks right? Run again with:  bash fix-transfer-place.sh --apply"
