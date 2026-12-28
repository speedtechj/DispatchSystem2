<?php

namespace App\Support\Connectors;

use App\Models\AppSetting;
use App\Models\Connectors\ConnectorLink;
use App\Models\Connectors\ConnectorMapping;
use App\Models\User;
use Illuminate\Support\Collection;
use Illuminate\Support\Facades\DB;
use Throwable;

/**
 * Part 101 (board 137): one standard mapping for every consolidator (sea, land, delivery).
 * Stored as  mapping key (code or code@place) => their status NAME. Each CMS numbers its statuses
 * differently, so it is applied by matching names. Applying changes only the mapping (the next
 * statuses); what was already sent is never touched. A consolidator may keep its own pick ("Own").
 */
class StandardMap
{
    public const KEY = 'connectors.standard';

    /** @return array<string, string> key => name */
    public static function all(): array
    {
        $v = AppSetting::get(static::KEY, []);
        $v = is_string($v) ? (json_decode($v, true) ?: []) : (array) $v;

        // Part 159: nothing named "Per_Box"
        return collect($v)->map(fn ($n) => trim((string) $n))->filter()->reject(fn ($n, $k) => str_ends_with((string) $k, '@per_box'))->all();
    }

    /**
     * Part 159: the standard to apply. An island row you set (Visayas) brings the same row for islands added later
     * (Mindanao of a per box hub), with our name. Only rows of a code you already set for an island.
     *
     * @return array<string, string>
     */
    public static function forUse(): array
    {
        $v = static::all();
        $codes = collect(array_keys($v))->filter(fn ($k) => str_contains($k, '@'))->map(fn ($k) => explode('@', $k)[0])
            ->filter(fn ($c) => (Codes::ALL[$c][2] ?? null) === 'island')->unique();
        if ($codes->isEmpty()) {
            return $v;
        }
        foreach (static::ourNames() as $key => $name) {
            if (! isset($v[$key]) && str_contains($key, '@') && $codes->contains(explode('@', $key)[0])) {
                $v[$key] = $name;
            }
        }

        return $v;
    }

    /** Part 101b: rows never shown to consolidators ("Don't send" at every consolidator). @return list<string> */
    public static function hidden(): array
    {
        $v = AppSetting::get(static::KEY.'.hidden', []);
        $v = is_string($v) ? (json_decode($v, true) ?: []) : (array) $v;

        return static::withIslandSiblings(array_values(array_unique(array_map('strval', $v))));
    }

    /**
     * Part 159: a sea status hidden for one island is hidden for every island (a new Mindanao row of a hidden
     * "Handed to shipping line" is hidden too, and never added to their CMS).
     *
     * @param  list<string>  $keys
     * @return list<string>
     */
    public static function withIslandSiblings(array $keys): array
    {
        $codes = collect($keys)->map(fn ($k) => explode('@', $k)[0])
            ->filter(fn ($c) => (Codes::ALL[$c][2] ?? null) === 'island')->unique();
        foreach ($codes as $code) {
            foreach (Codes::places('island') as $place) {
                $keys[] = Codes::key($code, $place);
            }
        }

        return array_values(array_unique($keys));
    }

    /** Part 159: island rows of this consolidator set to "Don't send" make the other islands' rows "Don't send" too. @return list<string> */
    public static function skippedFor(ConnectorLink $link): array
    {
        return static::withIslandSiblings($link->mappings()->where('skip', true)->pluck('key')->map(fn ($k) => (string) $k)->all());
    }

    /** @param array<string, string|null> $names  @param list<string>|null $hidden */
    public static function save(array $names, ?array $hidden = null): void
    {
        $known = collect(Codes::rows())->pluck('key')->all();
        $clean = collect($names)->only($known)->map(fn ($n) => trim((string) $n))->filter()->all();
        AppSetting::put(static::KEY, json_encode($clean, JSON_UNESCAPED_UNICODE));
        if ($hidden !== null) {
            AppSetting::put(static::KEY.'.hidden', json_encode(array_values(array_intersect(array_unique($hidden), $known))));
        }
    }

    /**
     * Part 101b: Dispatch System's names, written for the customer (board 137 list):
     * every "any" row, the island rows (Visayas / Mindanao), and "In transit to <place>" on the place rows
     * that already have an "arrived" name (so loaded and arrived are never the same status).
     *
     * @param  array<string, string>  $now
     * @return array<string, string>
     */
    public static function ourNames(array $now = []): array
    {
        $out = $now;
        foreach (Codes::rows() as $r) {
            [$code, $place, $key] = [$r['code'], $r['place'], $r['key']];
            if ($code === 'ds.correction') {
                continue;
            }
            if ($place === null) {
                $out[$key] = Codes::STANDARD[$code] ?? ($out[$key] ?? null);

                continue;
            }
            $kind = Codes::ALL[$code][2] ?? null;
            if ($kind === 'island') {
                $out[$key] = match ($code) {
                    'ds.to_port' => 'Handed to shipping line for '.$place,
                    'ds.sailing' => 'In transit by sea to '.$place,
                    'ds.arrived_port' => 'Arrived at '.$place.' port',
                    'ds.partner_pickup' => 'Picked up by partner hub for shipping to '.$place,
                    default => $out[$key] ?? null,
                };
            } elseif (in_array($code, ['ds.transfer_out', 'ds.partner_out'], true)) {
                $arrived = $code === 'ds.transfer_out' ? 'ds.transfer' : 'ds.partner_hub';
                if (isset($out[$key]) || isset($out[Codes::key($arrived, $place)])) {
                    $out[$key] = 'In transit to '.$place;
                }
            }
        }

        return collect($out)->filter()->map(fn ($n) => (string) $n)->all();
    }

    /** The standard from a consolidator whose mapping is already right. @return array<string, string> */
    public static function fromLink(ConnectorLink $link): array
    {
        return $link->mappings()->get()->filter(fn ($m) => ! $m->skip && $m->status_name)
            ->mapWithKeys(fn ($m) => [$m->key => (string) $m->status_name])->all();
    }

    /** Their active statuses (Philippines list), by lower-case name. */
    public static function theirs(ConnectorLink $link): Collection
    {
        $s = $link->statuses ?? [];
        $ph = $s['ph_branch_id'] ?? null;

        return collect($s['list'] ?? [])
            ->filter(fn ($x) => ($x['active'] ?? true) && ($ph === null || ($x['branch_id'] ?? null) === null || (int) $x['branch_id'] === (int) $ph))
            ->keyBy(fn ($x) => static::norm((string) $x['name']));
    }

    public static function norm(string $name): string
    {
        return mb_strtolower(preg_replace('/\s+/', ' ', trim($name)));
    }

    /** Is this row of a consolidator the standard one? */
    public static function follows(?string $theirName, string $key, ?array $std = null): bool
    {
        $std ??= static::forUse(); // Part 159

        return isset($std[$key]) && $theirName !== null && static::norm($theirName) === static::norm($std[$key]);
    }

    /** The consolidators to apply to: paired connectors. */
    public static function links(): Collection
    {
        return ConnectorLink::query()->with('consolidator')->get()->filter(fn ($l) => $l->isPaired())->values();
    }

    /**
     * What applying would do for one consolidator.
     *
     * @return array{match: list<string>, set: list<string>, add: list<string>, different: list<array{key: string, now: string, std: string}>}
     */
    public static function plan(ConnectorLink $link, ?array $std = null): array
    {
        $std ??= static::forUse(); // Part 159
        $theirs = static::theirs($link);
        $now = $link->mappings()->get()->keyBy('key');
        $out = ['match' => [], 'set' => [], 'add' => [], 'different' => []];
        // Part 101b: hidden rows become "Don't send" (Part 159: and the other islands of a row they do not send)
        $hidden = array_values(array_unique(array_merge(static::hidden(), static::skippedFor($link))));
        foreach ($hidden as $key) {
            $m = $now->get($key);
            if ($m && $m->skip) {
                $out['match'][] = $key;
            } elseif ($m && $m->status_name) {
                $out['different'][] = ['key' => $key, 'now' => (string) $m->status_name, 'std' => '🚫 Not sent'];
            } else {
                $out['set'][] = $key;
            }
        }
        $std = array_diff_key($std, array_flip($hidden));
        foreach ($std as $key => $name) {
            $m = $now->get($key);
            $cur = $m && ! $m->skip ? $m->status_name : null;
            if ($cur !== null && static::norm($cur) === static::norm($name)) {
                $out['match'][] = $key;
            } elseif ($cur !== null || ($m && $m->skip)) {
                $out['different'][] = ['key' => $key, 'now' => $m->skip ? '(not sent)' : (string) $cur, 'std' => $name,
                    'new' => ! $theirs->has(static::norm($name))]; // Part 101d: Use standard will add this name
            } elseif ($theirs->has(static::norm($name))) {
                $out['set'][] = $key;
            } else {
                $out['add'][] = $key;
            }
        }

        return $out;
    }

    /** "3 of 4" for a standard name: how many consolidators have that status in their CMS. */
    public static function usage(string $name, ?Collection $links = null): array
    {
        $links ??= static::links();
        $has = $links->filter(fn ($l) => static::theirs($l)->has(static::norm($name)))->count();

        return [$has, $links->count()];
    }

    /**
     * Apply to one consolidator: map the rows that match by name, the different rows you chose,
     * and (if asked) add the missing names to their CMS first. Returns what was done.
     *
     * @param  list<string>  $replace  keys of "different" rows to replace with the standard
     * @return array{mapped: int, added: int, missing: int, pushed: bool, error: ?string}
     */
    public static function apply(ConnectorLink $link, array $replace = [], bool $addMissing = false, ?User $by = null, ?array $std = null): array
    {
        $std ??= static::forUse(); // Part 159
        $plan = static::plan($link, $std);
        $added = 0;
        $error = null;
        $got = []; // Part 101c: the ids from their answer (like "＋ Add our standard statuses"), by lower-case name
        // Part 101d: also the names of the ⚠ rows you chose "Use standard" for, when their CMS does not have them yet
        $theirsNow = static::theirs($link);
        $hiddenNow = array_values(array_unique(array_merge(static::hidden(), static::skippedFor($link)))); // Part 159
        $toAdd = collect($plan['add'])->merge(array_values(array_intersect($replace, array_column($plan['different'], 'key'))))
            ->reject(fn ($k) => in_array($k, $hiddenNow, true) || ! isset($std[$k]) || $theirsNow->has(static::norm($std[$k])))
            ->unique()->values()->all();
        if ($addMissing && $toAdd) {
            if (! $link->isPush()) {
                $error = 'Pull mode: missing names cannot be added from here; add them in their CMS.';
            } else {
                // the connector takes the status code as key (no place), one row per name
                $names = collect($toAdd)->map(fn ($k) => ['name' => $std[$k], 'key' => explode('@', $k)[0]])->unique('name')->values()->all();
                try {
                    $res = (new Client($link))->send('POST', '/api/v1/statuses', [
                        'statuses' => $names, 'by' => array_filter(['name' => $by?->full_name, 'role' => $by ? Recorder::role($by) : null]),
                    ]);
                    foreach ($res['statuses'] ?? [] as $x) {
                        if (! isset($x['id'], $x['name']) || ($x['result'] ?? '') === 'exists_off') {
                            continue; // turned off in their CMS: not used
                        }
                        $got[static::norm((string) $x['name'])] = ['id' => (int) $x['id'], 'name' => (string) $x['name'], 'active' => true];
                        $added += ($x['result'] ?? '') === 'added' ? 1 : 0;
                    }
                } catch (ConnectorError $e) {
                    $error = match ((int) $e->getCode()) {
                        404 => 'Their connector is older than 2.6 and cannot add statuses: update it first.',
                        403 => 'Their connector may not add statuses yet: their IT runs the grant once (Status mapping › Add our standard statuses shows it).',
                        default => 'Could not add the missing names: '.$e->getMessage(),
                    };
                } catch (Throwable $e) {
                    $error = 'Could not add the missing names: '.$e->getMessage();
                }
                try {
                    Sender::refreshStatuses($link);
                    $link->refresh();
                } catch (Throwable) {
                    // the ids from the answer are enough
                }
            }
        }
        $theirs = static::theirs($link)->union($got);
        $keys = array_merge($plan['set'], $plan['add'], array_values(array_intersect($replace, array_column($plan['different'], 'key'))));
        $mapped = 0;
        $missing = 0;
        $hidden = $hiddenNow; // Part 159: with the islands of rows this consolidator does not send
        DB::transaction(function () use ($link, $keys, $std, $theirs, $hidden, &$mapped, &$missing) {
            foreach ($keys as $key) {
                if (in_array($key, $hidden, true)) { // Part 101b: never shown to this consolidator
                    ConnectorMapping::query()->updateOrCreate(['connector_link_id' => $link->id, 'key' => $key],
                        ['trackstatus_id' => null, 'status_name' => null, 'skip' => true]);
                    $mapped++;

                    continue;
                }
                $t = $theirs->get(static::norm($std[$key]));
                if (! $t) {
                    $missing++;

                    continue; // not in their CMS (not added): the row stays as it is
                }
                ConnectorMapping::query()->updateOrCreate(['connector_link_id' => $link->id, 'key' => $key],
                    ['trackstatus_id' => (int) $t['id'], 'status_name' => (string) $t['name'], 'skip' => false]);
                $mapped++;
            }
        });
        $pushed = false;
        if ($mapped && $link->isPush()) {
            try {
                Sender::pushMapping($link);
                $pushed = true;
            } catch (Throwable $e) {
                $error = trim(($error ? $error.' ' : '').'Saved here, but their connector did not take it: '.$e->getMessage());
            }
        }

        return ['mapped' => $mapped, 'added' => $added, 'missing' => $missing, 'pushed' => $pushed, 'error' => $error];
    }
}
