#!/usr/bin/env bash
# For every place row (Tarlac, ...): "loaded" becomes "In transit to <place> Hub" so it is never the same
# status as "arrived". Saves it in the ⭐ Standard and applies it to every consolidator
# (Use standard on those rows, missing names added). What was already sent does not change.
# Run in the project folder:  bash fix-transfer-names.sh
set -euo pipefail
cd "$(dirname "$0")"

run() {
  GO="$1" php artisan tinker --execute='
use App\Support\Connectors\Codes; use App\Support\Connectors\StandardMap;
$std=StandardMap::all(); $hidden=StandardMap::hidden(); $links=StandardMap::links();
$changed=[];
foreach(Codes::rows() as $r){
  if($r["place"]===null || !in_array($r["code"],["ds.transfer_out","ds.partner_out"],true)){continue;}
  $arrived=Codes::key($r["code"]==="ds.transfer_out"?"ds.transfer":"ds.partner_hub",$r["place"]);
  $mapped=$links->contains(fn($l)=>$l->mappings()->whereIn("key",[$r["key"],$arrived])->exists());
  if(!isset($std[$r["key"]]) && !isset($std[$arrived]) && !$mapped){continue;}
  $p=trim((string)$r["place"]);
  $name="In transit to ".$p.(preg_match("/\b(hub|warehouse)\b/i",$p)?"":" Hub");
  if(($std[$r["key"]]??null)===$name){continue;}
  echo "  ".$r["label"]." · ".$p.": ".($std[$r["key"]]??"(none)")."  ->  ".$name."\n";
  $std[$r["key"]]=$name; $changed[]=$r["key"];
}
echo count($changed)." rows to change\n";
if(getenv("GO")!=="1"||!$changed){return;}
StandardMap::save($std,$hidden);
foreach($links as $l){
  $x=StandardMap::apply($l,$changed,true);
  echo "  ".$l->consolidatorName().": ".$x["mapped"]." mapped, ".$x["added"]." added".($x["error"]?" · ".$x["error"]:"")."\n";
}
echo "Done. What was already sent did not change.\n";'
}

echo "== Preview (nothing changes) =="
run 0
read -r -p "Save and apply to every consolidator? (y/N): " OK
if [ "$OK" = "y" ] || [ "$OK" = "Y" ]; then run 1; else echo "Nothing changed."; fi
