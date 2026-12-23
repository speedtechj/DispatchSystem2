#!/usr/bin/env bash
# Read-only: where the Scan app and the Driver app spend their time. Prints settings, ids and milliseconds only.
set -euo pipefail
[ -f artisan ] || { echo "Run this in the project folder"; exit 1; }
echo "== settings"
grep -E '^(APP_ENV|APP_DEBUG|SESSION_DRIVER|CACHE_STORE|QUEUE_CONNECTION|LOG_LEVEL|DB_CONNECTION)=' .env || true
ls bootstrap/cache/config.php >/dev/null 2>&1 && echo "config cached: yes" || echo "config cached: NO"
ls bootstrap/cache/routes-v7.php >/dev/null 2>&1 && echo "routes cached: yes" || echo "routes cached: NO"
ls bootstrap/cache/filament >/dev/null 2>&1 && echo "filament cached: yes" || echo "filament cached: NO"
echo "views compiled: $(ls storage/framework/views 2>/dev/null | wc -l)"
echo "sessions files: $(ls storage/framework/sessions 2>/dev/null | wc -l)"
php artisan tinker --execute='
$GLOBALS["dsq"] = [0, 0]; Illuminate\Support\Facades\DB::listen(function ($e) { $GLOBALS["dsq"][0]++; $GLOBALS["dsq"][1] += $e->time; });
$t = function ($label, $fn) { $GLOBALS["dsq"] = [0, 0];
  $s = microtime(true); try { $fn(); $err = ""; } catch (Throwable $e) { $err = " ERROR ".class_basename($e); }
  printf("%-38s %7.0f ms  %4d queries %6.0f ms in db%s\n", $label, (microtime(true) - $s) * 1000, $GLOBALS["dsq"][0], $GLOBALS["dsq"][1], $err); };
$s = microtime(true); Illuminate\Support\Facades\DB::select("select 1"); printf("db ping %.1f ms\n", (microtime(true) - $s) * 1000);
echo "== Scan app (a warehouse user)\n";
$u = App\Models\User::whereNotNull("warehouse_id")->whereHas("roles")->orderBy("id")->first();
if ($u) { Illuminate\Support\Facades\Auth::login($u); echo "user id {$u->id}\n";
  $app = app(App\Filament\Scan\Pages\ScanApp::class);
  $modes = (new ReflectionMethod($app, "modes"))->invoke($app);
  foreach (array_keys($modes) as $k) { $t("trip list: ".$k, fn () => $app->choiceList($k)); }
  $t("Sort to trips count", fn () => App\Support\Warehouses\Sorter::openCount($u));
  $t("Customer pickup count", fn () => App\Filament\Scan\Pages\CustomerPickup::waitingCount());
}
echo "== Scan app (a company hub user)\n";
$h = App\Models\User::whereNull("warehouse_id")->whereNotNull("logistichub_id")->whereHas("roles")->orderBy("id")->first();
if ($h) { Illuminate\Support\Facades\Auth::login($h); echo "user id {$h->id}\n";
  $app = app(App\Filament\Scan\Pages\ScanApp::class);
  $modes = (new ReflectionMethod($app, "modes"))->invoke($app);
  foreach (array_keys($modes) as $k) { $t("trip list: ".$k, fn () => $app->choiceList($k)); }
}
echo "== Driver app (the driver of the last trip taken)\n";
$d = App\Models\User::find(App\Models\Deliverylog::whereNotNull("taken_by")->latest("taken_at")->value("taken_by"));
if ($d) { Illuminate\Support\Facades\Auth::login($d); echo "user id {$d->id}\n";
  $p = app(App\Filament\Delivery\Pages\Dashboard::class);
  $t("Driver app: open", function () use ($p) { $p->mount(); (new ReflectionMethod($p, "getViewData"))->invoke($p); });
}
'
