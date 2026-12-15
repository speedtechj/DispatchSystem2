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

        return collect($v)->map(fn ($n) => trim((string) $n))->filter()->all();
    }

    /** @param array<string, string|null> $names */
    public static function save(array $names): void
    {
        $known = collect(Codes::rows())->pluck('key')->all();
        $clean = collect($names)->only($known)->map(fn ($n) => trim((string) $n))->filter()->all();
        AppSetting::put(static::KEY, json_encode($clean, JSON_UNESCAPED_UNICODE));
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
        $std ??= static::all();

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
        $std ??= static::all();
        $theirs = static::theirs($link);
        $now = $link->mappings()->get()->keyBy('key');
        $out = ['match' => [], 'set' => [], 'add' => [], 'different' => []];
        foreach ($std as $key => $name) {
            $m = $now->get($key);
            $cur = $m && ! $m->skip ? $m->status_name : null;
            if ($cur !== null && static::norm($cur) === static::norm($name)) {
                $out['match'][] = $key;
            } elseif ($cur !== null || ($m && $m->skip)) {
                $out['different'][] = ['key' => $key, 'now' => $m->skip ? '(not sent)' : (string) $cur, 'std' => $name];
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
        $std ??= static::all();
        $plan = static::plan($link, $std);
        $added = 0;
        $error = null;
        if ($addMissing && $plan['add'] && $link->isPush()) {
            $names = collect($plan['add'])->map(fn ($k) => ['name' => $std[$k], 'key' => $k])->unique('name')->values()->all();
            try {
                $res = (new Client($link))->send('POST', '/api/v1/statuses', [
                    'statuses' => $names, 'by' => array_filter(['name' => $by?->full_name, 'role' => $by ? Recorder::role($by) : null]),
                ]);
                $added = collect($res['statuses'] ?? [])->where('result', 'added')->count();
                Sender::refreshStatuses($link);
                $link->refresh();
            } catch (Throwable $e) {
                $error = 'Could not add the missing names: '.$e->getMessage();
            }
        }
        $theirs = static::theirs($link);
        $keys = array_merge($plan['set'], $plan['add'], array_values(array_intersect($replace, array_column($plan['different'], 'key'))));
        $mapped = 0;
        $missing = 0;
        DB::transaction(function () use ($link, $keys, $std, $theirs, &$mapped, &$missing) {
            foreach ($keys as $key) {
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
