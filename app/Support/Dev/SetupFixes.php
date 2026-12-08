<?php

namespace App\Support\Dev;

use App\Models\AppSetting;
use App\Models\Boxes\WhSection;
use App\Models\Boxissue;
use App\Models\User;
use App\Support\Boxes\Sections;
use Illuminate\Support\Collection;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schema;
use Illuminate\Support\Str;

/**
 * Part 66 (Setup guide › Fix for me): one-click fixes for “Mali” and “Kulang” problems the system can fix,
 * a choice where it needs one, and “you do it” for the rest. Every fix is saved and done again after each
 * Database refresh, because users, trucks and boxes come back from the old system then.
 */
class SetupFixes
{
    public const KEY = 'setup.fixes';

    public const PANELS = ['adm' => 'Admin', 'whse' => 'Warehouse', 'co' => 'Partner hub', 'drv' => 'Driver'];

    /**
     * What can be fixed now.
     *
     * @return Collection<int, array{id: string, step: string, sev: string, kind: string, t: string, fix: string, options: array<string, string>}>
     */
    public static function items(): Collection
    {
        $out = collect();
        $add = function (string $id, string $step, string $sev, string $kind, string $t, string $fix, array $options = []) use ($out) {
            $out->push(compact('id', 'step', 'sev', 'kind', 't', 'fix', 'options'));
        };

        // accounts
        $codes = DB::table('panelcategories')->pluck('code')->all();
        foreach (array_diff(array_keys(self::PANELS), $codes) as $c) {
            $add('acct:'.$c, 'accounts', 'bad', 'auto', 'Kulang ang account type: '.$c, 'Add the account type “'.self::PANELS[$c].'” ('.$c.')');
        }
        if (Schema::hasColumn('workpositions', 'is_crew') && ! DB::table('workpositions')->where('is_crew', true)->exists()) {
            $add('crewpos', 'accounts', 'miss', 'auto', 'Walang Job position na crew', 'Add Driver and Helper (crew)');
        }
        // default warehouse
        $wh = DB::table('warehouses')->orderBy('name')->get(['id', 'name']);
        if ($wh->isNotEmpty() && ! DB::table('warehouses')->where('is_default', true)->exists()) {
            $wh->count() === 1
                ? $add('defwh', 'warehouses', 'bad', 'auto', 'Walang default na bodega', 'Make '.$wh->first()->name.' the default')
                : $add('defwh', 'warehouses', 'bad', 'pick', 'Walang default na bodega', 'Choose the default warehouse', $wh->pluck('name', 'id')->mapWithKeys(fn ($n, $id) => [(string) $id => $n])->all());
        }
        // sections: one province in two sections
        if (Schema::hasTable('wh_sections')) {
            $secs = WhSection::where('is_active', true)->get(['id', 'warehouse_id', 'code', 'provinces']);
            foreach ($secs->groupBy('warehouse_id') as $wid => $list) {
                $seen = [];
                foreach ($list as $s) {
                    foreach ((array) $s->provinces as $p) {
                        $seen[static::norm($p)][(string) $s->id] = $s->code;
                    }
                }
                foreach ($seen as $p => $codes) {
                    if (count($codes) > 1) {
                        $add('secdup:'.$wid.':'.$p, 'sections', 'bad', 'pick', 'Section '.implode(' at ', $codes).': parehong may '.mb_convert_case($p, MB_CASE_TITLE), 'Choose the section that keeps '.mb_convert_case($p, MB_CASE_TITLE), $codes);
                    }
                }
            }
            if ($secs->isNotEmpty() && ($n = static::noSectionQuery()->count())) {
                $add('nosec', 'sections', 'miss', 'auto', number_format($n).' box sa bodega na walang section', 'Give each box its section (city first, then province)');
            }
        }
        // a Damaged box issue type
        $issues = DB::table('boxissues')->pluck('issue_type');
        if ($issues->isNotEmpty() && ! $issues->contains(fn ($t) => str_contains(mb_strtolower((string) $t), 'damag'))) {
            $add('damaged', 'boxes', 'miss', 'auto', 'Walang Box issue type na Damaged', 'Add “Damaged box”');
        }
        // drivers whose position is not crew
        foreach (static::users('drv')->whereHas('workposition', fn ($q) => $q->where('is_crew', false))->get() as $u) {
            $add('drv:'.$u->id, 'drivers', 'bad', 'auto', $u->first_name.' (drv): hindi crew ang posisyon', 'Set '.$u->first_name.'’s position to Driver');
        }
        // trucks with no crew
        $crewed = DB::table('truckcrews')->distinct()->pluck('truck_id');
        $drivers = static::users('drv')->orderBy('first_name')->get()->mapWithKeys(fn ($u) => [(string) $u->id => 'Driver: '.trim($u->first_name.' '.$u->last_name)])->all();
        foreach (DB::table('trucks')->where('is_active', true)->whereNotIn('id', $crewed)->orderBy('plate_no')->get(['id', 'plate_no']) as $t) {
            $add('truck:'.$t->id, 'trucks', 'bad', 'pick', 'Truck na walang crew: '.$t->plate_no, 'Choose its driver, or turn the truck off', $drivers + ['off' => 'Turn the truck off']);
        }
        // partner hub users on a hub that is not a partner
        $partners = DB::table('logistichubs')->where('is_active', true)->where('is_company', true)->orderBy('hub_name')->pluck('hub_name', 'id')->mapWithKeys(fn ($n, $id) => [(string) $id => $n])->all();
        foreach (static::users('co')->whereNotIn('logistichub_id', array_keys($partners))->get() as $u) {
            if ($partners) {
                $add('co:'.$u->id, 'hubusers', 'bad', 'pick', $u->first_name.' (co): naka-hub na hindi partner', 'Choose '.$u->first_name.'’s partner hub', $partners);
            }
        }

        return $out;
    }

    /** Do one fix now. Returns the line shown, or null when it does not fit any more. */
    public static function apply(string $id, ?string $choice, User $by): ?string
    {
        $item = static::items()->firstWhere('id', $id);
        if (! $item || ($item['kind'] === 'pick' && ($choice === null || ! array_key_exists($choice, $item['options'])))) {
            return null;
        }
        $done = static::run($id, $choice, $by);
        if ($done) {
            static::remember($id, $choice, $by);
            SetupGuide::results(true);
        }

        return $done;
    }

    /** Every fix that needs no choice. */
    public static function applyAll(User $by): int
    {
        $n = 0;
        foreach (static::items()->where('kind', 'auto') as $i) {
            if (static::run($i['id'], null, $by)) {
                static::remember($i['id'], null, $by);
                $n++;
            }
        }
        SetupGuide::results(true);

        return $n;
    }

    protected static function run(string $id, ?string $choice, User $by): ?string
    {
        [$kind, $a, $b] = array_pad(explode(':', $id, 3), 3, null);

        return match ($kind) {
            'acct' => static::account($a, $by),
            'crewpos' => static::crewPositions($by) ? 'Driver and Helper added' : null,
            'defwh' => static::defaultWarehouse($choice ? (int) $choice : (int) DB::table('warehouses')->value('id')),
            'secdup' => static::keepProvince((int) $a, (string) $b, (int) $choice),
            'nosec' => ($n = static::giveSections()) ? number_format($n).' boxes got a section' : null,
            'damaged' => Boxissue::firstOrCreate(['issue_type' => 'Damaged box']) ? 'Damaged box added' : null,
            'drv' => static::driverPosition((int) $a, $by),
            'truck' => static::truckCrew((int) $a, (string) $choice, $by),
            'co' => static::hubOf((int) $a, (int) $choice),
            default => null,
        };
    }

    // ------------------------------------------------------------------ the fixes

    protected static function account(?string $code, User $by): ?string
    {
        if (! isset(self::PANELS[$code]) || DB::table('panelcategories')->where('code', $code)->exists()) {
            return null;
        }
        DB::table('panelcategories')->insert(['code' => $code, 'description' => self::PANELS[$code], 'user_id' => $by->id, 'created_at' => now(), 'updated_at' => now()]);

        return 'Account type '.$code.' added';
    }

    protected static function crewPositions(User $by): bool
    {
        $made = false;
        foreach (['DRV' => 'Driver', 'HLP' => 'Helper'] as $code => $name) {
            $row = DB::table('workpositions')->where('position_description', $name)->first();
            if ($row) {
                DB::table('workpositions')->where('id', $row->id)->update(['is_crew' => true]);
            } else {
                DB::table('workpositions')->insert(['code' => $code, 'position_description' => $name, 'is_crew' => true, 'user_id' => $by->id, 'created_at' => now(), 'updated_at' => now()]);
            }
            $made = true;
        }

        return $made;
    }

    protected static function driverPositionId(User $by): int
    {
        $id = DB::table('workpositions')->where('is_crew', true)->where('position_description', 'like', '%driver%')->value('id')
            ?? DB::table('workpositions')->where('is_crew', true)->value('id');
        if (! $id) {
            static::crewPositions($by);
            $id = DB::table('workpositions')->where('position_description', 'Driver')->value('id');
        }

        return (int) $id;
    }

    protected static function defaultWarehouse(int $id): ?string
    {
        if (! $id || ! DB::table('warehouses')->where('id', $id)->exists()) {
            return null;
        }
        DB::table('warehouses')->update(['is_default' => false]);
        DB::table('warehouses')->where('id', $id)->update(['is_default' => true]);

        return DB::table('warehouses')->where('id', $id)->value('name').' is the default';
    }

    protected static function keepProvince(int $warehouseId, string $province, int $keepId): ?string
    {
        $keep = WhSection::where('warehouse_id', $warehouseId)->find($keepId);
        if (! $keep) {
            return null;
        }
        foreach (WhSection::where('warehouse_id', $warehouseId)->where('id', '!=', $keepId)->where('is_active', true)->get() as $s) {
            $list = collect((array) $s->provinces);
            $left = $list->reject(fn ($p) => static::norm($p) === $province)->values()->all();
            if (count($left) !== $list->count()) {
                $s->forceFill(['provinces' => $left])->save();
            }
        }

        return mb_convert_case($province, MB_CASE_TITLE).' stays in section '.$keep->code;
    }

    protected static function noSectionQuery()
    {
        return DB::table('invoices')->where('is_verified', true)->where(fn ($q) => $q->where('is_delivered', false)->orWhereNull('is_delivered'))
            ->whereNull('wh_section_id')->whereNotNull('warehouse_id');
    }

    /** Give boxes in the warehouse with no section the section of their place. */
    public static function giveSections(): int
    {
        if (! Schema::hasTable('wh_sections')) {
            return 0;
        }
        $n = 0;
        $byWh = WhSection::where('is_active', true)->get()->groupBy('warehouse_id');
        static::noSectionQuery()->orderBy('id')->select(['id', 'warehouse_id', 'receiver_city', 'receiver_province'])
            ->chunkById(500, function ($boxes) use ($byWh, &$n) {
                foreach ($boxes as $box) {
                    $secs = $byWh[$box->warehouse_id] ?? null;
                    if (! $secs) {
                        continue;
                    }
                    $hit = Sections::match($secs, Sections::by((int) $box->warehouse_id), $box->receiver_city, $box->receiver_province);
                    if ($hit) {
                        DB::table('invoices')->where('id', $box->id)->update(['wh_section_id' => is_object($hit) ? $hit->id : ($hit['id'] ?? null)]);
                        $n++;
                    }
                }
            });

        return $n;
    }

    protected static function driverPosition(int $userId, User $by): ?string
    {
        $u = User::find($userId);
        if (! $u) {
            return null;
        }
        $u->forceFill(['workposition_id' => static::driverPositionId($by)])->saveQuietly();

        return $u->first_name.' is a Driver';
    }

    protected static function truckCrew(int $truckId, string $choice, User $by): ?string
    {
        $truck = DB::table('trucks')->where('id', $truckId)->first();
        if (! $truck) {
            return null;
        }
        if ($choice === 'off') {
            DB::table('trucks')->where('id', $truckId)->update(['is_active' => false]);

            return $truck->plate_no.' turned off';
        }
        $driver = User::find((int) $choice);
        if (! $driver) {
            return null;
        }
        if (! DB::table('truckcrews')->where('truck_id', $truckId)->where('crew', $driver->id)->exists()) {
            DB::table('truckcrews')->insert(['truck_id' => $truckId, 'crew' => $driver->id, 'user_id' => $by->id, 'created_at' => now(), 'updated_at' => now()]);
        }

        return $driver->first_name.' drives '.$truck->plate_no;
    }

    protected static function hubOf(int $userId, int $hubId): ?string
    {
        $u = User::find($userId);
        $hub = DB::table('logistichubs')->where('id', $hubId)->first();
        if (! $u || ! $hub) {
            return null;
        }
        $u->forceFill(['logistichub_id' => $hub->id])->saveQuietly();

        return $u->first_name.' is on '.$hub->hub_name;
    }

    // ------------------------------------------------------------------ saved, done again after a Database refresh

    /** @return array<string, array{choice: ?string, ref: ?string, at: string, by: ?string}> */
    public static function saved(): array
    {
        $v = AppSetting::get(self::KEY);

        return is_string($v) ? (json_decode($v, true) ?: []) : (array) $v;
    }

    protected static function remember(string $id, ?string $choice, User $by): void
    {
        [$kind, $a] = array_pad(explode(':', $id, 3), 2, null);
        // users and trucks come back from the old system with the same email and plate, not always the same id
        $ref = match ($kind) {
            'drv', 'co' => User::whereKey((int) $a)->value('email'),
            'truck' => DB::table('trucks')->where('id', (int) $a)->value('plate_no'),
            default => null,
        };
        if ($kind === 'truck' && $choice !== 'off') {
            $choice = 'user:'.User::whereKey((int) $choice)->value('email');
        }
        $all = static::saved();
        $all[$id] = ['choice' => $choice, 'ref' => $ref, 'at' => now()->toDateTimeString(), 'by' => $by->first_name];
        AppSetting::put(self::KEY, json_encode($all));
    }

    public static function forget(string $id): void
    {
        $all = static::saved();
        unset($all[$id]);
        AppSetting::put(self::KEY, json_encode($all));
    }

    /** After a Database refresh: every saved fix again, where it still fits. Returns how many were done. */
    public static function reapply(): int
    {
        $by = User::whereHas('panelcategory', fn ($q) => $q->where('code', 'adm'))->first() ?? User::first();
        if (! $by) {
            return 0;
        }
        $n = 0;
        foreach (static::saved() as $id => $s) {
            [$kind, $a, $b] = array_pad(explode(':', $id, 3), 3, null);
            $done = rescue(fn () => match ($kind) {
                'acct' => static::account($a, $by),
                'crewpos' => DB::table('workpositions')->where('is_crew', true)->exists() ? null : (static::crewPositions($by) ? 'ok' : null),
                'defwh' => DB::table('warehouses')->where('is_default', true)->exists() ? null : static::defaultWarehouse((int) ($s['choice'] ?? DB::table('warehouses')->value('id'))),
                'nosec' => static::giveSections() ? 'ok' : null,
                'damaged' => DB::table('boxissues')->where('issue_type', 'like', '%amag%')->exists() ? null : (Boxissue::create(['issue_type' => 'Damaged box']) ? 'ok' : null),
                'drv' => ($u = User::where('email', $s['ref'] ?? '')->first()) ? static::driverPosition($u->id, $by) : null,
                'truck' => ($t = DB::table('trucks')->where('plate_no', $s['ref'] ?? '')->first())
                    ? (($s['choice'] ?? '') === 'off' ? static::truckCrew($t->id, 'off', $by)
                        : (($d = User::where('email', Str::after((string) ($s['choice'] ?? ''), 'user:'))->first()) ? static::truckCrew($t->id, (string) $d->id, $by) : null))
                    : null,
                'co' => ($u = User::where('email', $s['ref'] ?? '')->first()) ? static::hubOf($u->id, (int) ($s['choice'] ?? 0)) : null,
                default => null, // sections are kept by the refresh itself
            }, null, false);
            if ($done) {
                $n++;
            }
        }
        SetupGuide::results(true);

        return $n;
    }

    protected static function users(string $code)
    {
        return User::query()->where('is_active', true)->whereHas('panelcategory', fn ($q) => $q->where('code', $code))
            ->when(Schema::hasColumn('users', 'is_developer'), fn ($q) => $q->where(fn ($w) => $w->where('is_developer', false)->orWhereNull('is_developer')));
    }

    protected static function norm(?string $s): string
    {
        return trim(preg_replace('/\s+/', ' ', mb_strtoupper((string) $s)));
    }
}
