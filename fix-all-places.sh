#!/usr/bin/env bash
# Every place row (Tarlac, Isabela, ...) at EVERY consolidator:
#   loaded  -> "In transit to <place> Hub"     arrived -> "Arrived at <place> Hub"
# Saved in the ⭐ Standard, applied to every consolidator (missing names added), then a check list is printed.
# What was already sent does not change.
# Run in the project folder:  bash fix-all-places.sh        (check only:  bash fix-all-places.sh check)
set -euo pipefail
cd "$(dirname "$0")"

run() {
  GO="$1" php artisan tinker --execute='
use App\Support\Connectors\Codes; use App\Support\Connectors\StandardMap;
$std=StandardMap::all(); $hidden=StandardMap::hidden(); $links=StandardMap::links();
$pairs=["ds.transfer_out"=>"ds.transfer","ds.partner_out"=>"ds.partner_hub"];
$rows=collect(Codes::rows())->keyBy("key");
$changed=[];
if(getenv("GO")!=="check"){
  foreach(Codes::rows() as $r){
    if($r["place"]===null || !isset($pairs[$r["code"]])){continue;}
    $arrKey=Codes::key($pairs[$r["code"]],$r["place"]);
    $used=isset($std[$r["key"]])||isset($std[$arrKey])||$links->contains(fn($l)=>$l->mappings()->whereIn("key",[$r["key"],$arrKey])->exists());
    if(!$used){continue;}
    $p=trim((string)$r["place"]); $hub=preg_match("/\b(hub|warehouse)\b/i",$p)?$p:$p." Hub";
    foreach([$r["key"]=>"In transit to ".$hub, $arrKey=>"Arrived at ".$hub] as $k=>$name){
      if(in_array($k,$hidden,true)||($std[$k]??null)===$name){continue;}
      echo "  ".($rows[$k]["label"]??$k)." · ".$p.": ".($std[$k]??"(none)")."  ->  ".$name."\n";
      $std[$k]=$name; $changed[]=$k;
    }
  }
  echo count($changed)." rows to change\n";
}
if(getenv("GO")==="1" && $changed){
  StandardMap::save($std,$hidden);
  foreach($links as $l){
    $x=StandardMap::apply($l,$changed,true);
    echo "  ".$l->consolidatorName().": ".$x["mapped"]." mapped, ".$x["added"]." added".($x["error"]?" · ".$x["error"]:"")."\n";
  }
}
if(getenv("GO")==="1"||getenv("GO")==="check"){
  $std=StandardMap::all();
  echo "\n== Check: place rows at every consolidator (* = follows the standard) ==\n";
  foreach($links as $l){
    echo $l->consolidatorName()."\n";
    foreach($l->mappings()->get()->filter(fn($m)=>str_contains($m->key,"@"))->sortBy("key") as $m){
      $ok=StandardMap::follows($m->status_name,$m->key,$std);
      echo "   ".($ok?"*":"!")." ".str_pad(($rows[$m->key]["label"]??$m->key)." · ".($rows[$m->key]["place"]??""),48)." ".($m->skip?"(not sent)":"#".$m->trackstatus_id." ".$m->status_name)."\n";
    }
  }
}'
}

if [ "${1:-}" = "check" ]; then run check; exit 0; fi
echo "== Preview (nothing changes) =="
run 0
read -r -p "Save and apply to every consolidator? (y/N): " OK
if [ "$OK" = "y" ] || [ "$OK" = "Y" ]; then run 1; else echo "Nothing changed."; fi
