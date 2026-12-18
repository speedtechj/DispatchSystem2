#!/usr/bin/env bash
# Read only: compare the Tarlac and Cavite set-up (users, trucks, trips, routes) to find why Tarlac acts differently.
# Usage: bash check-tarlac.sh [tarlac] [cavite]   -- prints ids, yes/no and counts only (no names, phones, emails)
set -euo pipefail
A="${1:-tarlac}" B="${2:-cavite}" php artisan tinker --execute='
use App\Models\User; use App\Models\Truck; use App\Models\Truckcrew; use App\Models\Deliverylog; use App\Models\Warehouse; use App\Models\Logistichub; use App\Support\TripFlow;
use Illuminate\Support\Facades\DB; use Illuminate\Support\Facades\Schema;
DB::beginTransaction(); // read only: undo anything a check writes
$panel = \Filament\Facades\Filament::getPanel("delivery");
$yn = fn ($b) => $b ? "yes" : "NO";
foreach ([getenv("A"), getenv("B")] as $word) {
  $w = Warehouse::where("name", "like", "%".$word."%")->first();
  echo "\n================ ".strtoupper($word)." ================\n";
  if (! $w) { echo "No warehouse named like \"$word\". Warehouses: ".Warehouse::pluck("name", "id")->map(fn ($n, $i) => "$i=$n")->join(", ")."\n"; continue; }
  $whUsers = User::where("warehouse_id", $w->id)->get();
  $hubIds = $whUsers->pluck("logistichub_id")->filter()->countBy();
  echo "Warehouse id ".$w->id." · users ".$whUsers->count()."\n";
  echo "  hubs of its users: ".$hubIds->map(fn ($n, $h) => "hub $h (".(Logistichub::find($h)?->hub_name ?? "?").") x$n")->join(", ")."\n";
  echo "  users with NO hub: ".$whUsers->whereNull("logistichub_id")->count()."\n";
  $hub = (int) ($hubIds->sortDesc()->keys()->first() ?? 0);
  echo "  main hub used below: $hub\n";

  $crew = User::with("workposition")->where("is_crew", true)->where(fn ($q) => $q->where("warehouse_id", $w->id)->orWhere("logistichub_id", $hub))->get();
  echo "\n  Crew (crew flag on) of this warehouse or hub: ".$crew->count()."\n";
  foreach ($crew as $u) {
    $trip = rescue(fn () => TripFlow::tripFor($u), null, false);
    printf("   - user %-5s %-10s active %-3s hub %-4s wh %-4s driver-app %-3s truck-team %-3s | app trip: %s\n", $u->id,
      substr((string) ($u->workposition?->position_description ?? "-"), 0, 10), $yn($u->is_active), $u->logistichub_id ?? "-", $u->warehouse_id ?? "-",
      $yn(rescue(fn () => $u->canAccessPanel($panel), false, false)), Truckcrew::where("crew", $u->id)->exists() ? "yes" : "NO",
      $trip ? $trip->trip_number." (hub ".$trip->logistichub_id.")" : "none");
  }
  $notCrew = User::with("workposition")->where("warehouse_id", $w->id)->where(fn ($q) => $q->where("is_crew", false)->orWhereNull("is_crew"))->get()
    ->filter(fn ($u) => preg_match("/driver|lead/i", (string) $u->workposition?->position_description));
  echo "  Driver/Lead Man users WITHOUT the crew flag: ".$notCrew->count().($notCrew->count() ? " (ids ".$notCrew->pluck("id")->join(", ").")" : "")."\n";

  $trucks = Truck::where("logistichub_id", $hub)->get();
  echo "\n  Trucks of hub $hub: ".$trucks->count()."\n";
  foreach ($trucks as $tr) {
    $team = Truckcrew::where("truck_id", $tr->id)->pluck("crew");
    $run = Deliverylog::where("truck_id", $tr->id)->where("is_active", true)->orderBy("id")->get();
    printf("   - truck %-5s active %-3s team %d (other hub: %d) · open trips %d %s\n", $tr->id, $yn($tr->is_active), $team->count(),
      User::whereIn("id", $team)->where("logistichub_id", "!=", $hub)->count(), $run->count(),
      $run->count() > 1 ? "(oldest ".$run->first()->trip_number." must close first; newer ones wait)" : "");
  }

  $trips = Deliverylog::where("is_active", true)->where("logistichub_id", $hub)->latest("id")->limit(8)->get();
  echo "\n  Open trips of hub $hub (newest 8):\n";
  foreach ($trips as $t) {
    $c = TripFlow::crew($t);
    printf("   - trip %-8s id %-6s truck %-5s stage %-8s crew %d (other hub: %d) made by user-hub %s\n", $t->trip_number, $t->id, $t->truck_id ?: "NONE",
      TripFlow::ready() ? TripFlow::stage($t) : "-", $c->count(), $c->filter(fn ($x) => (int) $x->user?->logistichub_id !== $hub)->count(),
      User::find($t->user_id)?->logistichub_id ?? "-");
  }
  $otherHub = Deliverylog::where("is_active", true)->whereIn("user_id", $whUsers->pluck("id"))->where("logistichub_id", "!=", $hub)->count();
  echo "  Open trips made by this warehouse but saved on ANOTHER hub: $otherHub\n";
  if (Schema::hasTable("warehouse_routes")) {
    echo "  Routes: ".DB::table("warehouse_routes")->where("warehouse_id", $w->id)->where("is_active", true)->count()." active\n";
  }
}
$from = \App\Support\Trips\ScanTrips::from();
echo "\nDev > Hide old trips: ".($from ? "trips before ".$from->toDateString()." hidden" : "off")."\n";
DB::rollBack();
'
