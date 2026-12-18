<?php

namespace App\Support\Connectors;

use App\Models\Connectors\ConnectorEvent;
use App\Models\Connectors\ConnectorLink;
use App\Models\Invoice;
use App\Models\Logistichub;
use App\Models\Shipping\SeaShipment;
use App\Models\Tripinvoice;
use App\Models\User;
use App\Support\Shipping\Islands;
use App\Support\Shipping\Shipments;

/**
 * Part 109 (board 142).
 * - preview(): before a sea step is marked, what each consolidator will see (their status name per island),
 *   and the hubs whose island is only suggested.
 * - Change status…: a status we SAVED in their CMS was wrong. The person picks the right one from that
 *   consolidator's Map (their status names); a correction goes through the connector (our wrong row is removed,
 *   the right one added). Their own rows, old invoices and their CMS are never touched.
 */
class FixStatus
{
    public const SEA = ['at_port' => 'ds.to_port', 'sailed' => 'ds.sailing', 'arrived' => 'ds.arrived_port'];

    /** "ds.to_port@visayas" => ["ds.to_port", "Visayas"]; null when it is not one of our codes. @return array{0: string, 1: ?string}|null */
    public static function parse(string $key): ?array
    {
        [$code, $slug] = array_pad(explode('@', $key, 2), 2, null);
        if (! isset(Codes::ALL[$code])) {
            return null;
        }
        if ($slug === null || $slug === '') {
            return [$code, null];
        }
        // the place as our rows name it (hub names keep their spelling), else from the key
        $row = collect(Codes::rows())->firstWhere('key', $key);

        return [$code, $row['place'] ?? \Illuminate\Support\Str::title(str_replace('_', ' ', $slug))];
    }

    /** The status their CMS gets for a code and place: the place row, else the "any place" row. @return array{name: ?string, any: bool, skip: bool} */
    public static function theirName(ConnectorLink $link, string $code, ?string $place): array
    {
        $rows = $link->relationLoaded('mappings') ? $link->mappings : $link->mappings()->get();
        $exact = $place !== null ? $rows->firstWhere('key', Codes::key($code, $place)) : null;
        if ($exact && ($exact->skip || $exact->status_name)) {
            return ['name' => $exact->skip ? null : (string) $exact->status_name, 'any' => false, 'skip' => (bool) $exact->skip];
        }
        $any = $rows->firstWhere('key', $code);

        return ['name' => $any && ! $any->skip ? (string) $any->status_name : null, 'any' => true, 'skip' => (bool) $any?->skip];
    }

    /**
     * @return array{rows: list<array{link: string, boxes: int, place: ?string, name: ?string, any: bool, skip: bool}>,
     *               hubs: list<array{id: int, name: string, island: string}>}|null
     */
    public static function preview(SeaShipment $s, string $to): ?array
    {
        $code = static::SEA[$to] ?? null;
        if (! $code || ! Recorder::ready() || ! Recorder::links()) {
            return null;
        }
        $rows = [];
        $hubs = [];
        $links = ConnectorLink::with('mappings', 'consolidator')->get()->keyBy('id');
        foreach (Shipments::stops($s) as $stop) {
            $hubId = (int) ($stop->logistichub_id ?: $s->logistichub_id);
            $hub = Logistichub::find($hubId);
            if ($hub && Islands::ready() && ! $hub->island) {
                $hubs[$hubId] = ['id' => $hubId, 'name' => (string) $hub->hub_name, 'island' => Islands::islandOf($hub)];
            }
            $ids = Tripinvoice::where('deliverylog_id', $stop->deliverylog_id)->pluck('invoice_id');
            foreach (Invoice::whereKey($ids)->get(['id', 'location_code', 'receiver_province']) as $box) {
                $linkId = Recorder::linkIdFor($box->location_code);
                if (! $linkId || ! ($link = $links[$linkId] ?? null)) {
                    continue;
                }
                $place = Hooks::seaIsland($hubId, $box); // Part 112: per box hubs split by island
                $k = $linkId.'|'.$place;
                $rows[$k] ??= ['link' => $link->consolidatorName(), 'boxes' => 0, 'place' => $place] + static::theirName($link, $code, $place);
                $rows[$k]['boxes']++;
            }
        }

        return ['rows' => array_values($rows), 'hubs' => array_values($hubs)];
    }

    /** May this row be changed? Only a status we saved, not undone and not a correction itself. */
    public static function canFix(ConnectorEvent $e): bool
    {
        return $e->state === 'saved' && ! $e->undone_by && ! $e->corrects;
    }

    /** Their statuses from this consolidator's Map, the same kind first. @return list<array{key: string, name: string, same: bool}> */
    public static function options(ConnectorEvent $e): array
    {
        return ConnectorLink::find($e->connector_link_id)?->mappings()->get()
            ->filter(fn ($m) => ! $m->skip && $m->status_name && static::parse((string) $m->key))
            ->map(fn ($m) => ['key' => (string) $m->key, 'name' => (string) $m->status_name, 'same' => static::parse((string) $m->key)[0] === $e->code])
            ->unique('name')->sortBy(fn ($o) => [$o['same'] ? 0 : 1, $o['name']])->values()->all() ?? [];
    }

    /** The same saved status on the other boxes of the same sea shipment or trip. */
    public static function others(ConnectorEvent $e)
    {
        $q = ConnectorEvent::query()->where('connector_link_id', $e->connector_link_id)->where('code', $e->code)
            ->where('state', 'saved')->whereNull('undone_by')->whereNull('corrects')->whereKeyNot($e->id);
        if ($e->place === null) {
            $q->whereNull('place');
        } else {
            $q->where('place', $e->place);
        }
        if (preg_match('/^sea:(\d+):/', (string) $e->source, $m)) {
            return $q->where('source', 'like', 'sea:'.$m[1].':%');
        }
        $trip = $e->payload['trip'] ?? null;

        return $trip ? $q->where('payload->trip', $trip) : $q->whereRaw('1 = 0');
    }

    /** Send the correction(s). Returns how many. */
    public static function send(ConnectorEvent $e, string $key, string $why, bool $all, ?User $by): int
    {
        $pair = static::parse($key);
        if (! $pair || ! static::canFix($e) || trim($why) === '' || ! collect(static::options($e))->contains('key', $key)) {
            return 0;
        }
        [$code, $place] = $pair;
        $n = 0;
        foreach (collect([$e])->concat($all ? static::others($e)->limit(2000)->get() : []) as $wrong) {
            $inv = Invoice::find($wrong->invoice_id);
            if (! $inv) {
                continue;
            }
            $u = Recorder::record($inv, $code, $place, ['corrects' => $wrong->uid, 'link_id' => $wrong->connector_link_id, 'user' => $by,
                'reason' => 'Changed: '.trim($why), 'source' => 'fix:'.$wrong->id,
                'trip' => $wrong->payload['trip'] ?? null, 'location' => $wrong->payload['location'] ?? null]);
            if ($u) {
                $wrong->update(['undone_by' => $u->uid]);
                $n++;
            }
        }

        return $n;
    }
}
