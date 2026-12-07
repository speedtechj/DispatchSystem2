<?php

namespace App\Support\Dev;

use App\Models\User;
use Illuminate\Support\Collection;
use Illuminate\Support\Facades\Cache;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schema;

/**
 * Part 49 (board 90 v2): looks at the data and says, for each step of the Setup guide,
 * ok (tapos) · miss (kulang: no data yet) · bad (mali: data that will cause trouble) · todo (hindi pa) · opt (optional, not used).
 * Only reads. Kept for 5 minutes; “Tingnan ulit” clears it.
 */
class SetupGuide
{
    public const SEV = ['Mataas' => 3, 'Katamtaman' => 2, 'Mababa' => 1];

    /** @return array<string, array{st: string, probs: list<array{k: string, sev: string, t: string, why: string}>}> */
    public static function results(bool $fresh = false): array
    {
        if ($fresh) {
            Cache::forget('dev.setup');
        }

        return Cache::remember('dev.setup', 300, function () {
            $out = [];
            foreach (array_keys(SetupSteps::ALL) as $key) {
                try {
                    $out[$key] = static::check($key);
                } catch (\Throwable $e) {
                    $out[$key] = ['st' => 'todo', 'probs' => []];
                }
            }

            return $out;
        });
    }

    /** Problems of all steps, worst first. @return Collection<int, array> */
    public static function problems(?string $kind = null): Collection
    {
        return collect(static::results())->flatMap(fn ($r, $key) => collect($r['probs'])->map(fn ($p) => $p + ['step' => $key]))
            ->when($kind, fn ($c) => $c->where('k', $kind))->sortByDesc(fn ($p) => self::SEV[$p['sev']] ?? 0)->values();
    }

    /** Ready for the final refresh (go-live): nothing missing or wrong, and the test run done. */
    public static function readyToGoLive(): bool
    {
        $r = static::results();

        return static::problems()->isEmpty() && ($r['testrun']['st'] ?? '') === 'ok';
    }

    protected static function p(string $k, string $sev, string $t, string $why): array
    {
        return ['k' => $k, 'sev' => $sev, 't' => $t, 'why' => $why];
    }

    protected static function res(array $probs, bool $has, bool $optional = false): array
    {
        $st = collect($probs)->contains('k', 'bad') ? 'bad' : (collect($probs)->contains('k', 'miss') ? 'miss' : ($has ? 'ok' : ($optional ? 'opt' : 'todo')));

        return ['st' => $st, 'probs' => $probs];
    }

    protected static function has(string $t): bool
    {
        return Schema::hasTable($t) && DB::table($t)->exists();
    }

    protected static function setting(string $prefix): bool
    {
        return Schema::hasTable('app_settings') && DB::table('app_settings')->where('key', 'like', $prefix.'%')->whereNotNull('value')->exists();
    }

    /** Users by account code, developers left out. */
    protected static function users(string $code)
    {
        return User::query()->where('is_active', true)->whereHas('panelcategory', fn ($q) => $q->where('code', $code))
            ->when(Schema::hasColumn('users', 'is_developer'), fn ($q) => $q->where(fn ($w) => $w->where('is_developer', false)->orWhereNull('is_developer')));
    }

    protected static function norm(?string $s): string
    {
        return trim(preg_replace('/\s+/', ' ', mb_strtoupper((string) $s)));
    }

    protected static function names(Collection $c, int $n = 3): string
    {
        return $c->take($n)->join(', ').($c->count() > $n ? ' at '.($c->count() - $n).' pa' : '');
    }

    protected static function check(string $key): array
    {
        $hubs = fn () => DB::table('logistichubs')->where('is_active', true)->where('is_company', true)->get(['id', 'hub_name']);

        return match ($key) {
            'company' => (function () {
                $c = Schema::hasTable('companyprofiles') ? DB::table('companyprofiles')->first() : null;
                $probs = $c && blank($c->company_logo) ? [static::p('miss', 'Mababa', 'Walang logo sa Company info', 'Walang logo ang resibo at ang panel.')] : [];

                return static::res($probs, (bool) $c);
            })(),
            'accounts' => (function () {
                $codes = DB::table('panelcategories')->pluck('code')->all();
                $miss = array_diff(['adm', 'whse', 'co', 'drv'], $codes);
                $probs = $miss ? [static::p('bad', 'Mataas', 'Kulang ang account type: '.implode(', ', $miss), 'Walang makakapag-login sa panel na iyon.')] : [];
                if (! DB::table('workpositions')->where('is_crew', true)->exists()) {
                    $probs[] = static::p('miss', 'Katamtaman', 'Walang Job position na crew (Driver o Helper)', 'Walang mapipiling crew sa truck.');
                }

                return static::res($probs, (bool) $codes);
            })(),
            'warehouses' => (function () {
                $n = DB::table('warehouses')->count();
                $probs = $n && ! DB::table('warehouses')->where('is_default', true)->exists() ? [static::p('bad', 'Katamtaman', 'Walang default na bodega', 'Hindi alam ng system kung saan ilalagay ang bagong container.')] : [];

                return static::res($probs, $n > 0);
            })(),
            'hubs' => static::res([], DB::table('logistichubs')->where('is_active', true)->exists()),
            'routeareas' => static::res([], static::has('routeareas')),
            'hubareas' => (function () use ($hubs) {
                if (! Schema::hasTable('hub_areas')) {
                    return static::res([], false);
                }
                $probs = [];
                $areaHubs = DB::table('hub_areas')->distinct()->pluck('logistichub_id')->all();
                $none = $hubs()->whereNotIn('id', $areaHubs)->pluck('hub_name');
                if ($none->isNotEmpty()) {
                    $probs[] = static::p('miss', 'Katamtaman', 'Walang Hub area: '.static::names($none), 'Walang box na mapupunta sa hub na iyon.');
                }
                $covered = DB::table('hub_areas')->pluck('province')->map(fn ($p) => static::norm($p))->filter()->unique()->flip();
                if ($covered->isNotEmpty()) {
                    // Part 55: a province in Warehouse coverage is delivered direct by that warehouse: not a problem
                    $direct = Schema::hasTable('warehouse_coverages')
                        ? DB::table('warehouse_coverages')->whereNull('city_key')->pluck('province_key')->map(fn ($k) => \App\Support\Warehouses\Coverage::key($k))->flip()
                        : collect();
                    $open = DB::table('invoices')->where(fn ($q) => $q->where('is_delivered', false)->orWhereNull('is_delivered'))->whereNotNull('receiver_province')
                        ->selectRaw('receiver_province p, count(*) n')->groupBy('receiver_province')->get()
                        ->filter(fn ($r) => ! $covered->has(static::norm($r->p)) && ! $direct->has(\App\Support\Warehouses\Coverage::key($r->p)))
                        ->groupBy(fn ($r) => \App\Support\Warehouses\Coverage::key($r->p))->map(fn ($g) => (object) ['p' => $g->first()->p, 'n' => $g->sum('n')])
                        ->sortByDesc('n');
                    $default = \App\Support\Warehouses\Coverage::name(\App\Support\Warehouses\Coverage::defaultId()) ?: 'ang default na bodega';
                    foreach ($open->take(3) as $r) {
                        $probs[] = static::p('miss', 'Katamtaman', number_format($r->n).' box sa '.$r->p.': walang Hub area at wala sa Warehouse coverage',
                            'Direktang dine-deliver ng '.$default.'. Kung tama iyon, idagdag sa Warehouse coverage; kung hub ang magde-deliver, idagdag sa Hub areas.');
                    }
                }

                return static::res($probs, DB::table('hub_areas')->exists());
            })(),
            'coverage' => static::res([], static::has('warehouse_coverages')),
            'sections' => (function () {
                if (! Schema::hasTable('wh_sections')) {
                    return static::res([], false);
                }
                $probs = [];
                $secs = DB::table('wh_sections')->where('is_active', true)->get(['warehouse_id', 'code', 'provinces']);
                foreach ($secs->groupBy('warehouse_id') as $list) {
                    $seen = [];
                    foreach ($list as $s) {
                        foreach ((array) json_decode((string) $s->provinces, true) as $p) {
                            $seen[static::norm($p)][] = $s->code;
                        }
                    }
                    foreach ($seen as $p => $codes) {
                        if (count(array_unique($codes)) > 1) {
                            $probs[] = static::p('bad', 'Mataas', 'Section '.implode(' at ', array_unique($codes)).': parehong may '.mb_convert_case($p, MB_CASE_TITLE), 'Hindi alam ng Scan app kung saan ilalagay ang box.');
                        }
                    }
                }
                if ($secs->isNotEmpty()) {
                    $n = DB::table('invoices')->where('is_verified', true)->where(fn ($q) => $q->where('is_delivered', false)->orWhereNull('is_delivered'))->whereNull('wh_section_id')->count();
                    if ($n) {
                        $probs[] = static::p('miss', 'Katamtaman', number_format($n).' box sa bodega na walang section', 'Lalabas sa “Hindi nabilang kahit saan” hanggang mabilang ang mga section.');
                    }
                }

                return static::res(array_slice($probs, 0, 5), $secs->isNotEmpty());
            })(),
            'ports' => (function () {
                $sea = Schema::hasColumn('logistichubs', 'by_sea') && DB::table('logistichubs')->where('is_active', true)->where('by_sea', true)->exists();
                $probs = $sea && ! static::has('ports') ? [static::p('miss', 'Katamtaman', 'May hub na by sea pero walang Port', 'Hindi makakagawa ng Sea shipment.')] : [];

                return static::res($probs, static::has('ports'), ! $sea);
            })(),
            'consolidators' => static::res([], DB::table('consolidators')->exists()),
            'boxes' => (function () {
                // Missing box, Left behind, Unmanifested box are made by the system when needed; Damaged is the one people need
                $issues = DB::table('boxissues')->pluck('issue_type');
                $probs = $issues->isNotEmpty() && ! $issues->contains(fn ($t) => str_contains(mb_strtolower((string) $t), 'damag')) ? [static::p('miss', 'Mababa', 'Walang Box issue type na Damaged', 'Ito ang gamit ng Driver app at ng photo check para sa sirang box.')] : [];

                return static::res($probs, static::has('box_sizes') || $issues->isNotEmpty());
            })(),
            'photos' => (function () {
                $set = Schema::hasTable('storage_buckets') && \App\Models\Photos\StorageBucket::query()->get()->contains(fn ($b) => $b->isSet());
                $photos = static::has('box_photos') || static::has('delivery_signatures');

                return static::res($set ? [] : ($photos ? [static::p('miss', 'Mataas', 'Walang Photo storage (R2)', 'Nasa server ang photos; mapupuno ang disk.')] : []), $set);
            })(),
            'users' => (function () {
                $probs = [];
                if (! static::users('whse')->exists()) {
                    $probs[] = static::p('miss', 'Katamtaman', 'Walang user ng bodega (whse)', 'Walang makakapag-unload sa Scan app.');
                }

                return static::res($probs, static::users('adm')->exists());
            })(),
            'drivers' => (function () {
                $bad = static::users('drv')->whereHas('workposition', fn ($q) => $q->where('is_crew', false))->pluck('first_name');
                $probs = $bad->isNotEmpty() ? [static::p('bad', 'Katamtaman', static::names($bad).' (drv): hindi crew ang posisyon', 'Hindi sila mapipili bilang crew ng truck.')] : [];

                return static::res($probs, static::users('drv')->exists());
            })(),
            'trucks' => (function () {
                $crewed = DB::table('truckcrews')->distinct()->pluck('truck_id');
                $bare = DB::table('trucks')->where('is_active', true)->whereNotIn('id', $crewed)->pluck('plate_no');
                $probs = $bare->isNotEmpty() ? [static::p('bad', 'Katamtaman', 'Truck na walang crew: '.static::names($bare), 'Walang makakakita ng trip ng truck na ito sa Driver app.')] : [];

                return static::res($probs, DB::table('trucks')->where('is_active', true)->exists());
            })(),
            'rules' => (function () {
                $probs = [];
                if (! static::has('ai_aging_limits')) {
                    $probs[] = static::p('miss', 'Mababa', 'Default pa ang Aging limits', 'Baka hindi tugma sa bilis ng inyong delivery; tingnan sa Aging limits.');
                }

                return static::res($probs, static::setting('rules.') || static::has('ai_aging_limits'));
            })(),
            'fuel' => static::res([], static::setting('fuel.') || static::setting('track.')),
            'hubusers' => (function () use ($hubs) {
                $company = $hubs()->pluck('id');
                $wrong = static::users('co')->whereNotIn('logistichub_id', $company)->pluck('first_name');
                $probs = $wrong->isNotEmpty() ? [static::p('bad', 'Mataas', static::names($wrong).' (co): naka-hub na hindi partner', 'Makikita nila ang box ng ibang hub. Ilagay ang tamang partner hub.')] : [];
                $none = $hubs()->reject(fn ($h) => static::users('co')->where('logistichub_id', $h->id)->exists())->pluck('hub_name');
                if ($none->isNotEmpty()) {
                    $probs[] = static::p('miss', 'Katamtaman', 'Walang user ang '.static::names($none), 'Walang tatanggap ng truck sa hub na iyon.');
                }

                return static::res($probs, static::users('co')->exists());
            })(),
            'hubfleet' => (function () use ($hubs) {
                $probs = [];
                $none = $hubs()->reject(fn ($h) => DB::table('trucks')->where('is_active', true)->where('logistichub_id', $h->id)->exists())->pluck('hub_name');
                if ($none->isNotEmpty()) {
                    $probs[] = static::p('miss', 'Katamtaman', 'Walang truck ang '.static::names($none), 'Hindi makakagawa ng sariling trip ang hub.');
                }

                return static::res($probs, $hubs()->isNotEmpty() && $none->count() < $hubs()->count());
            })(),
            'myarea' => (function () {
                $open = Schema::hasTable('hub_area_requests') ? DB::table('hub_area_requests')->where('status', 'pending')->count() : 0;
                $probs = $open ? [static::p('miss', 'Mababa', $open.' bukas na request sa Hub areas', 'May hub na humihingi ng pagbabago sa lugar nila.')] : [];

                return static::res($probs, static::has('hub_areas'));
            })(),
            'phones' => (function () {
                $people = static::users('drv')->pluck('first_name', 'id');
                $seen = \App\Support\People\People::lastActive($people->keys()->all());
                $never = $people->reject(fn ($n, $id) => isset($seen[$id]));
                $probs = $seen && $never->isNotEmpty() ? [static::p('miss', 'Katamtaman', $never->count().' driver: hindi pa nakaka-login', 'Hindi pa naka-install o hindi pa nasubukan ang Driver app.')] : [];

                return static::res($probs, (bool) $seen);
            })(),
            'hubcounts' => static::res([], Schema::hasColumn('logistichubs', 'count_mode') && DB::table('logistichubs')->where('count_mode', '!=', 'off')->exists(), true),
            'sms' => static::res([], static::setting('sms.key'), true),
            'ai' => static::res([], Schema::hasTable('ai_settings') && \App\Models\Ai\AiSetting::current()->hasKey(), true),
            'print' => static::res([], static::setting('print.') || static::has('brand_assets')),
            'connections' => static::res([], Schema::hasTable('connector_links') && DB::table('connector_links')->whereNotNull('paired_at')->exists()),
            'testrun' => static::res([], Schema::hasTable('delivery_signatures') && DB::table('delivery_signatures')->whereNotNull('signed_at')->exists()),
            default => ['st' => 'todo', 'probs' => []],
        };
    }
}
