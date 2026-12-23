#!/usr/bin/env bash
# Read-only: did Truck left save, and the consolidator statuses of one transfer trip. Prints ids and counts only.
# Usage: bash check-truck-left.sh 254
set -euo pipefail
[ -f artisan ] || { echo "Run this in the project folder"; exit 1; }
TRIP="${1:?trip number, e.g. 254}"
php artisan tinker --execute='
$t = App\Models\Whdeliverylog::where("trip_number", "'"$TRIP"'")->latest("id")->first();
if (! $t) { echo "trip not found\n"; return; }
echo "trip id {$t->id} · active ".($t->is_active ? "yes" : "no")." · locked ".($t->is_lock ? "yes" : "no")." · truck left: ".($t->left_at ? $t->left_at : "NOT YET")."\n";
$rows = App\Models\Whtripinvoice::where("whdeliverylog_id", $t->id);
echo "boxes ".(clone $rows)->count()." · loaded ".(clone $rows)->where("is_loaded", true)->count()." · received ".(clone $rows)->where("is_unloaded", true)->count()."\n";
$src = (clone $rows)->pluck("id")->map(fn ($i) => "whload:".$i);
$ev = App\Models\Connectors\ConnectorEvent::where("code", "ds.transfer_out")->whereIn("source", $src);
foreach ((clone $ev)->selectRaw("state, count(*) n")->groupBy("state")->pluck("n", "state") as $s => $n) { echo "In transit status · {$s}: {$n}\n"; }
$noLink = App\Models\Invoice::whereIn("id", (clone $rows)->where("is_loaded", true)->pluck("invoice_id"))->get()->filter(fn ($i) => ! App\Support\Connectors\Recorder::linkIdFor($i->location_code))->count();
echo "loaded boxes of a consolidator with no connection (no status to send): {$noLink}\n";
'
