#!/usr/bin/env bash
# Read-only: why a trip closed (delivery trip and/or warehouse transfer with this number). Prints ids, counts, reasons and user ids only.
# Usage: bash check-trip-closed.sh 011634
set -euo pipefail
[ -f artisan ] || { echo "Run this in the project folder"; exit 1; }
TRIP="${1:?trip number, e.g. 011634}"
php artisan tinker --execute='
$no = "'"$TRIP"'";
$has = fn ($t, $c) => Illuminate\Support\Facades\Schema::hasColumn($t, $c);
$why = ["done" => "Release truck (office) · done", "hub" => "partner hub took the boxes (Partner picks up)", "auto" => "closed by itself: back from the port (sea shipment)"];
foreach (App\Models\Deliverylog::where("trip_number", $no)->get() as $t) {
    echo "\n== DELIVERY trip id {$t->id} · active ".($t->is_active ? "yes" : "NO")." · current ".($t->is_current ? "yes" : "no")."\n";
    if ($has("deliverylogs", "closed_at")) { echo "closed at: ".($t->closed_at ?? "-")." · reason: ".($t->release_reason ?? "-")." · ".($why[$t->release_reason] ?? ($t->release_reason ? "release reason picked: ".$t->release_reason : "no reason saved (old close, Dev clean, or other)"))."\n"; }
    $r = App\Models\Tripinvoice::where("deliverylog_id", $t->id);
    echo "boxes ".(clone $r)->count()." · loaded ".(clone $r)->where("is_loaded", true)->count()." · delivered ".(clone $r)->where("is_delivered", true)->count()."\n";
    if (Illuminate\Support\Facades\Schema::hasTable("activity_logs")) {
        foreach (DB::table("activity_logs")->where("trip_id", $t->id)->orderBy("id")->get() as $a) {
            $ch = collect(json_decode($a->changes ?? "[]", true))->map(fn ($c) => ($c["field"] ?? "?").": ".json_encode($c["from"] ?? null)." -> ".json_encode($c["to"] ?? null))->implode(" | ");
            echo "  {$a->created_at} · user id ".($a->user_id ?? "-")." · {$a->panel} · {$a->action}".($ch ? " · ".$ch : "").($a->note ? " · note: ".$a->note : "")."\n";
        }
    }
}
foreach (App\Models\Whdeliverylog::where("trip_number", $no)->get() as $t) {
    echo "\n== WAREHOUSE TRANSFER trip id {$t->id} · active ".($t->is_active ? "yes" : "NO")." · locked ".($t->is_lock ? "yes" : "no")." · last change ".$t->updated_at."\n";
    $r = App\Models\Whtripinvoice::where("whdeliverylog_id", $t->id);
    $n = (clone $r)->count(); $un = (clone $r)->where("is_unloaded", true)->count();
    echo "boxes {$n} · loaded ".(clone $r)->where("is_loaded", true)->count()." · received {$un}\n";
    if (! $t->is_active) {
        echo "likely reason: ".($n > 0 && $un === $n ? "every box received at the other warehouse: a transfer closes by itself (Part 81)" : ($n === 0 ? "empty trip: Dev › Clean old trips closes empty transfers after 2 days, or closed by hand" : "closed by hand (Close trip in Warehouse transfers) or Dev › Clean old trips"))."\n";
    }
}
$dev = rescue(fn () => App\Models\DevEvent::where("kind", "tool")->where("data", "like", "%clean_old_trips%")->latest("id")->limit(3)->pluck("created_at"), collect(), false);
echo "\nDev › Clean old trips last runs: ".($dev->isEmpty() ? "none found" : $dev->implode(", "))."\n";
'
