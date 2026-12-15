#!/usr/bin/env bash
# Fix 2: "In transit to local hub" was sent after "to port" and is the newest status in the consolidator's CMS.
# Sends a CORRECTION (the same kind as Undo in the Outbox): it corrects that "In transit" row,
# and the box's status becomes "to port" (Transfer to Shipping Line) again.
# Try ONE box first:   bash fix-sea-order2.sh 011550 327458
# Then every box:      bash fix-sea-order2.sh 011550
set -euo pipefail
cd "$(dirname "$0")"
TRIP="${1:-}"; BOX="${2:-}"
if [ -z "$TRIP" ]; then read -r -p "Trip number (e.g. 011550): " TRIP; fi
[ -n "$TRIP" ] || { echo "No trip number."; exit 1; }

run() {
  TRIP="$TRIP" BOX="$BOX" GO="$1" php artisan tinker --execute='
$t=App\Models\Deliverylog::where("trip_number",getenv("TRIP"))->first();
if(!$t){echo "No trip ".getenv("TRIP")."\n";return;}
$s=App\Support\Shipping\Shipments::forTrip($t->id);
if(!$s){echo "Trip ".$t->trip_number." is not on a sea shipment\n";return;}
$E=App\Models\Connectors\ConnectorEvent::class;
$ids=App\Models\Tripinvoice::whereIn("deliverylog_id",App\Support\Shipping\Shipments::tripIds($s))->pluck("invoice_id")->unique();
if(getenv("BOX")){ $ids=$ids->intersect(App\Models\Invoice::where("invoice",getenv("BOX"))->pluck("id")); }
$fix=collect();
foreach($ids as $id){
  $tp=$E::where("invoice_id",$id)->where("code","ds.to_port")->where("state","saved")->whereNull("corrects")->oldest("id")->first();
  if(!$tp){continue;}
  $wrong=$E::where("invoice_id",$id)->whereIn("code",["ds.partner_out","ds.transfer_out"])->where("state","saved")
    ->whereNull("corrects")->whereNull("undone_by")->where("happened_at",">",$tp->happened_at)->latest("id")->first();
  if($wrong){$fix->push([$wrong,$tp]);}
}
echo $s->code." (trip ".$t->trip_number.(getenv("BOX")?", box ".getenv("BOX"):"")."): ".$fix->count()." boxes to correct\n";
if(getenv("GO")!=="1"){return;}
$n=0;
foreach($fix as [$wrong,$tp]){
  $inv=App\Models\Invoice::find($wrong->invoice_id); if(!$inv){continue;}
  $u=App\Support\Connectors\Recorder::record($inv,"ds.to_port",$tp->place,[
    "corrects"=>$wrong->uid,"link_id"=>$wrong->connector_link_id,"reason"=>"Order fix: In transit was sent after the box was at the port",
    "source"=>"sea-undo:".$wrong->id,"trip"=>$tp->payload["trip"]??$s->code,"location"=>$tp->payload["location"]??null]);
  if($u){$wrong->update(["undone_by"=>$u->uid]);$n++;}
}
echo "Corrections made: ".$n." (they go first, in the next send)\n";'
}

echo "== Preview (nothing is sent) =="
run 0
read -r -p "Send the correction(s) now? (y/N): " OK
if [ "$OK" = "y" ] || [ "$OK" = "Y" ]; then
  run 1
  echo "Done. Wait a minute, then open Consolidator tracking and press Refresh."
else
  echo "Nothing sent."
fi
