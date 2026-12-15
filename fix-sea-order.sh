#!/usr/bin/env bash
# Fix: a sea trip taken AFTER "to port" made "In transit to local hub" the newest status in the consolidator's CMS.
# Sends "to port" (Transfer to Shipping Line) again, dated now, only for those boxes. Adds one row; changes no old row.
# Run in the project folder:  bash fix-sea-order.sh [TRIP_NUMBER]
set -euo pipefail
cd "$(dirname "$0")"
TRIP="${1:-}"
if [ -z "$TRIP" ]; then read -r -p "Trip number (e.g. 011550): " TRIP; fi
[ -n "$TRIP" ] || { echo "No trip number."; exit 1; }

run() {
  TRIP="$TRIP" GO="$1" php artisan tinker --execute='
$t=App\Models\Deliverylog::where("trip_number",getenv("TRIP"))->first();
if(!$t){echo "No trip ".getenv("TRIP")."\n";return;}
$s=App\Support\Shipping\Shipments::forTrip($t->id);
if(!$s){echo "Trip ".$t->trip_number." is not on a sea shipment\n";return;}
$E=App\Models\Connectors\ConnectorEvent::class;
$ids=App\Models\Tripinvoice::whereIn("deliverylog_id",App\Support\Shipping\Shipments::tripIds($s))->pluck("invoice_id")->unique();
$need=$ids->filter(function($id) use($E){
  $tp=$E::where("invoice_id",$id)->where("code","ds.to_port")->whereIn("state",["saved","sent"])->latest("id")->first();
  if(!$tp){return false;}
  return $E::where("invoice_id",$id)->whereIn("code",["ds.partner_out","ds.transfer_out"])->whereNotIn("state",["cancelled","refused","skipped"])->where("happened_at",">",$tp->happened_at)->exists()
    && !$E::where("source","sea-fix:".$id)->exists();
});
echo $s->code." (trip ".$t->trip_number."): ".$need->count()." boxes show In transit to local hub as newest\n";
if(getenv("GO")!=="1"){return;}
$h=App\Models\Logistichub::find($s->logistichub_id);
$place=$h && $h->island ? Illuminate\Support\Str::title($h->island) : null;
$n=0;
foreach(App\Models\Invoice::whereKey($need->all())->get() as $i){
  if(App\Support\Connectors\Recorder::record($i,"ds.to_port",$place,["source"=>"sea-fix:".$i->id,"trip"=>$s->code,"location"=>$s->port_to ?: $place,"send_now"=>true])){$n++;}
}
echo "Sent again: ".$n." (Transfer to Shipping Line, dated now)\n";'
}

echo "== Preview (nothing is sent) =="
run 0
read -r -p "Send them again now? (y/N): " OK
if [ "$OK" = "y" ] || [ "$OK" = "Y" ]; then
  run 1
  echo "Done. Open Consolidator tracking and press Refresh on one box."
else
  echo "Nothing sent."
fi
