<?php

namespace App\Support\Boxes;

use App\Models\Boxes\BoxEvent;
use App\Models\Invoice;
use App\Models\User;
use Illuminate\Support\Collection;
use Illuminate\Support\Facades\Auth;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schema;
use Illuminate\Support\Str;

/**
 * Part 60: Box history (audit trail). Every scan and office step of a box, one row each, never edited.
 * Writing is one small insert and never stops the work: a failure here is swallowed.
 * Shown only in the Admin, Warehouse and Company panels (not in the Scan app). Kept 1 year.
 */
class BoxEvents
{
    public const KEEP_DAYS = 365;

    /** step => [label, heroicon] */
    public const STEPS = [
        'arrived' => ['Arrived', 'heroicon-o-inbox-arrow-down'],
        'unload' => ['Unload', 'heroicon-o-arrow-down-tray'],
        'count' => ['Section count', 'heroicon-o-calculator'],
        'pick' => ['Pick', 'heroicon-o-hand-raised'],
        'sort' => ['Sort to trips', 'heroicon-o-arrows-right-left'],
        'load' => ['Load truck', 'heroicon-o-truck'],
        'hub_load' => ['Hub load', 'heroicon-o-truck'],
        'wh_load' => ['Warehouse transfer load', 'heroicon-o-arrow-up-tray'],
        'wh_unload' => ['Warehouse transfer unload', 'heroicon-o-arrow-down-tray'],
        'hub_receive' => ['Receive at hub', 'heroicon-o-building-storefront'],
        'hub_count' => ['Hub count', 'heroicon-o-calculator'],
        'port_check' => ['Port check', 'heroicon-o-clipboard-document-check'],
        'return' => ['Return', 'heroicon-o-arrow-uturn-left'],
        'return_receive' => ['Return received', 'heroicon-o-arrow-uturn-left'],
        'sea' => ['Sea shipment', 'heroicon-o-globe-asia-australia'],
        'trip' => ['Trip', 'heroicon-o-map'],
        'deliver' => ['Delivery', 'heroicon-o-check-badge'],
        'fail' => ['Not delivered', 'heroicon-o-no-symbol'],
        'undo' => ['Undo', 'heroicon-o-arrow-uturn-left'],
        'photo' => ['Photo', 'heroicon-o-camera'],
        'issue' => ['Issue', 'heroicon-o-exclamation-triangle'],
        'label' => ['Box says different', 'heroicon-o-tag'],
        'address' => ['Address', 'heroicon-o-map-pin'],
        'office' => ['Office', 'heroicon-o-computer-desktop'],
        'check' => ['Box check', 'heroicon-o-magnifying-glass'], // Part 129
    ];

    /** Steps that are a scan on a phone (the rest are office work or the system). */
    public const SCAN_STEPS = ['unload', 'count', 'pick', 'sort', 'load', 'hub_load', 'wh_load', 'wh_unload', 'hub_receive', 'hub_count', 'port_check', 'return', 'return_receive'];

    /** Set while a scan station works, so the model hooks do not write the same step twice. */
    public static bool $quiet = false;

    protected static ?bool $ready = null;

    public static function ready(): bool
    {
        return static::$ready ??= Schema::hasTable('box_events');
    }

    public static function forget(): void
    {
        static::$ready = null;
    }

    /**
     * Write one event. $o: result, detail, code, ref_type, ref_id, meta, user, warehouse_id, logistichub_id.
     */
    public static function log(Invoice|int|null $invoice, string $step, string $title, array $o = []): void
    {
        if (! static::ready()) {
            return;
        }
        try {
            BoxEvent::insert([static::row($invoice, $step, $title, $o)]);
        } catch (\Throwable $e) {
            report($e);
        }
    }

    /** The same event for many boxes at once (a sea shipment that sailed, a trip that left). */
    public static function many(iterable $invoiceIds, string $step, string $title, array $o = []): void
    {
        if (! static::ready()) {
            return;
        }
        $rows = collect($invoiceIds)->filter()->unique()->map(fn ($id) => static::row((int) $id, $step, $title, $o))->values();
        try {
            foreach ($rows->chunk(500) as $chunk) {
                BoxEvent::insert($chunk->all());
            }
        } catch (\Throwable $e) {
            report($e);
        }
    }

    protected static function row(Invoice|int|null $invoice, string $step, string $title, array $o): array
    {
        $user = array_key_exists('user', $o) ? $o['user'] : Auth::user();
        $id = $invoice instanceof Invoice ? $invoice->getKey() : $invoice;
        $code = $o['code'] ?? ($invoice instanceof Invoice ? $invoice->invoice : null);

        return [
            'invoice_id' => $id,
            'code' => $code ? Str::limit((string) $code, 40, '') : null,
            'step' => Str::limit($step, 24, ''),
            'result' => in_array($o['result'] ?? 'ok', ['ok', 'warn', 'bad', 'info'], true) ? ($o['result'] ?? 'ok') : 'ok',
            'title' => Str::limit($title, 160, ''),
            'detail' => isset($o['detail']) && $o['detail'] !== '' ? Str::limit((string) $o['detail'], 255, '') : null,
            'user_id' => $user instanceof User ? $user->id : (is_int($user) ? $user : null),
            'warehouse_id' => $o['warehouse_id'] ?? ($user instanceof User ? $user->warehouse_id : null),
            'logistichub_id' => $o['logistichub_id'] ?? ($user instanceof User ? $user->logistichub_id : null),
            'ref_type' => $o['ref_type'] ?? null,
            'ref_id' => $o['ref_id'] ?? null,
            'device' => $o['device'] ?? static::device(),
            'meta' => isset($o['meta']) ? json_encode($o['meta']) : null,
            'created_at' => $o['at'] ?? now(),
        ];
    }

    /** "Samsung SM-A145F", "iPhone", "Laptop": short, from the browser's user agent. */
    public static function device(): ?string
    {
        if (app()->runningInConsole() && ! app()->runningUnitTests()) {
            return 'System';
        }
        $ua = (string) request()?->userAgent();
        if ($ua === '') {
            return null;
        }
        if (preg_match('/Android [\d.]+; ([^;)]+?)(?: Build|\))/', $ua, $m)) {
            $model = trim($m[1]);

            return Str::limit($model === 'K' ? 'Android phone' : $model, 60, '');
        }
        if (str_contains($ua, 'iPhone')) {
            return 'iPhone';
        }
        if (str_contains($ua, 'iPad')) {
            return 'iPad';
        }

        return str_contains($ua, 'Mobile') ? 'Phone' : 'Computer';
    }

    // ------------------------------------------------------------------ from the scan stations

    /** A scan station gave its result (ScansInvoices::scanResult): one event for the box. */
    public static function fromStation(object $station, string $status, string $message, ?Invoice $invoice): void
    {
        if (! $invoice && $status === 'success') {
            return;
        }
        $step = static::stationStep($station);
        [$refType, $refId] = static::stationRef($station);
        static::log($invoice, $step, $status === 'success' ? (static::okTitle($step, $station) ?? $message) : $message, [
            'result' => ['success' => 'ok', 'warning' => 'warn', 'danger' => 'bad'][$status] ?? 'info',
            'detail' => $status === 'success' ? static::stationDetail($station, $message) : null,
            'code' => $invoice?->invoice ?? (property_exists($station, 'lastCode') ? $station->lastCode : null),
            'ref_type' => $refType, 'ref_id' => $refId,
        ]);
    }

    public static function stationStep(object $station): string
    {
        $p = method_exists($station, 'photoStep') ? $station->photoStep() : null;

        return $p ?? match (class_basename($station)) {
            'PickStation' => 'pick',
            'SectionCountStation' => 'count',
            'HubCountStation' => 'hub_count',
            'ReturnReceiveStation' => 'return_receive',
            'ShipmentScanStation' => 'port_check',
            default => Str::limit(Str::snake(str_replace(['Station', 'Page'], '', class_basename($station))), 24, ''),
        };
    }

    /** @return array{0: ?string, 1: ?int} */
    protected static function stationRef(object $station): array
    {
        $data = property_exists($station, 'data') ? (array) $station->data : [];
        foreach (['container_id' => 'container', 'deliverylog_id' => 'trip', 'whdeliverylog_id' => 'wh_trip', 'sea_shipment_id' => 'sea', 'logistichub_id' => 'hub', 'wh_section_id' => 'section'] as $field => $type) {
            if (! empty($data[$field]) && is_numeric($data[$field])) {
                return [$type, (int) $data[$field]];
            }
        }

        return [null, null];
    }

    protected static function okTitle(string $step, object $station): ?string
    {
        return match ($step) {
            'unload' => 'Unloaded',
            'count' => 'Counted in the section',
            'pick' => 'Picked',
            'load' => 'Loaded on the truck',
            'hub_load' => 'Loaded on the hub truck',
            'wh_load' => 'Loaded for the warehouse transfer',
            'wh_unload' => 'Received from the warehouse transfer',
            'hub_receive' => 'Received at the hub',
            'hub_count' => 'Counted at the hub',
            'port_check' => 'Checked at the port',
            'return' => 'Returned',
            'return_receive' => 'Return received',
            default => null,
        };
    }

    protected static function stationDetail(object $station, string $message): ?string
    {
        $route = property_exists($station, 'route') ? $station->route : null;
        if (is_array($route) && ! empty($route['code']) && ($route['kind'] ?? '') !== 'truck') {
            return 'Section '.$route['code'].(! empty($route['name']) ? ' · '.$route['name'] : '');
        }

        return Str::limit($message, 255, '');
    }

    // ------------------------------------------------------------------ reading

    /** Events of a box, oldest first, with the people and the places named. */
    public static function timeline(Invoice $box): Collection
    {
        if (! static::ready()) {
            return collect();
        }
        $rows = BoxEvent::where('invoice_id', $box->id)->orderBy('created_at')->orderBy('id')->get();
        $users = \App\Models\User::whereIn('id', $rows->pluck('user_id')->filter()->unique())->get()->keyBy('id');
        $refs = static::refNames($rows);

        $out = $rows->map(fn (BoxEvent $e) => [
            'id' => $e->id, 'at' => $e->created_at, 'step' => $e->step, 'result' => $e->result,
            'title' => $e->title, 'detail' => $e->detail, 'ref' => $refs[$e->ref_type.':'.$e->ref_id] ?? null,
            'who' => $e->user_id ? ($users[$e->user_id]->full_name ?? 'User #'.$e->user_id) : 'System',
            'role' => $e->user_id ? static::roleOf($users[$e->user_id] ?? null) : '',
            'device' => $e->device, 'meta' => (array) $e->meta, 'old' => false,
        ]);

        // boxes from before Part 60: what the box itself still says
        $first = $rows->first()?->created_at;

        return static::before($box, $first)->concat($out)->values();
    }

    /** "Before history started": the last who and when the box row still has. */
    protected static function before(Invoice $box, $first): Collection
    {
        $old = collect();
        $add = function ($at, string $step, string $title, $userId = null, ?string $detail = null) use (&$old, $first) {
            if (! $at) {
                return;
            }
            $at = $at instanceof \DateTimeInterface ? \Illuminate\Support\Carbon::instance($at) : \Illuminate\Support\Carbon::parse((string) $at); // some box columns are plain text dates
            if ($first && $at >= $first) {
                return;
            }
            $u = $userId ? \App\Models\User::find($userId) : null;
            $old->push(['id' => null, 'at' => $at, 'step' => $step, 'result' => 'info', 'title' => $title, 'detail' => $detail, 'ref' => null,
                'who' => $u?->full_name ?? '—', 'role' => static::roleOf($u), 'device' => null, 'meta' => [], 'old' => true]);
        };
        $add($box->created_at, 'arrived', 'Added from the consolidator list', null, $box->container?->container_no ? 'Container '.$box->container->container_no : null);
        $add($box->verified_at ?? null, 'unload', 'Unloaded', $box->verified_by ?? null);
        foreach (\App\Models\Tripinvoice::with('deliverylog:id,trip_number')->where('invoice_id', $box->id)->get() as $t) {
            $add($t->loaded_at ?? null, 'load', 'Loaded on the truck', $t->loaded_by ?? null, $t->deliverylog?->trip_number ? 'Trip '.$t->deliverylog->trip_number : null);
            $add($t->delivered_at ?? null, 'deliver', 'Delivered', $t->delivered_by ?? null);
        }

        return $old->sortBy('at')->values();
    }

    protected static function roleOf(?User $u): string
    {
        if (! $u) {
            return '';
        }
        try {
            $r = $u->getRoleNames()->first();
        } catch (\Throwable) {
            $r = null;
        }
        $r = $r ? Str::of($r)->replace('_', ' ')->title()->toString() : null;
        $where = $u->logistichub_id ? (\App\Models\Logistichub::whereKey($u->logistichub_id)->value('hub_name')) : null;

        return trim(($r ?? 'Staff').($where ? ' · '.$where : ''), ' ·');
    }

    /** "container:5" => "Container CNT-0412", "trip:9" => "Trip MNL16" … */
    protected static function refNames(Collection $rows): array
    {
        $out = [];
        $ids = fn (string $t) => $rows->where('ref_type', $t)->pluck('ref_id')->filter()->unique()->all();
        if ($c = $ids('container')) {
            foreach (DB::table('containers')->whereIn('id', $c)->pluck('container_no', 'id') as $id => $no) {
                $out['container:'.$id] = 'Container '.$no;
            }
        }
        if ($t = $ids('trip')) {
            foreach (DB::table('deliverylogs')->whereIn('id', $t)->pluck('trip_number', 'id') as $id => $no) {
                $out['trip:'.$id] = 'Trip '.$no;
            }
        }
        if (($s = $ids('sea')) && Schema::hasTable('sea_shipments')) {
            foreach (DB::table('sea_shipments')->whereIn('id', $s)->pluck('code', 'id') as $id => $no) {
                $out['sea:'.$id] = 'Sea shipment '.$no;
            }
        }
        if ($h = $ids('hub')) {
            foreach (DB::table('logistichubs')->whereIn('id', $h)->pluck('hub_name', 'id') as $id => $no) {
                $out['hub:'.$id] = $no;
            }
        }

        return $out;
    }

    /** Can this user see the history of this box (Admin: all; Warehouse: own warehouse; Company: own hub)? */
    public static function canSee(?User $u, Invoice $box, string $panel): bool
    {
        if (! $u) {
            return false;
        }

        return match ($panel) {
            'admin' => true,
            'warehouse' => $u->warehouse_id && ((int) $box->warehouse_id === (int) $u->warehouse_id
                || BoxEvent::where('invoice_id', $box->id)->where('warehouse_id', $u->warehouse_id)->exists()),
            'company' => $u->logistichub_id && \App\Models\Tripinvoice::where('invoice_id', $box->id)
                ->where(fn ($q) => $q->where('logistichub_id', $u->logistichub_id)
                    // also boxes on their way TO this hub (a trip or a sea shipment going to it)
                    ->orWhereHas('deliverylog', fn ($d) => $d->where('logistichub_id', $u->logistichub_id)->orWhere('assigned_to', $u->logistichub_id)))->exists(),
            default => false,
        };
    }

    /** Delete events older than a year (nightly). */
    public static function prune(int $days = self::KEEP_DAYS): int
    {
        if (! static::ready()) {
            return 0;
        }
        $n = 0;
        do {
            $ids = BoxEvent::where('created_at', '<', now()->subDays($days))->limit(5000)->pluck('id');
            $n += $ids->isEmpty() ? 0 : BoxEvent::whereIn('id', $ids)->delete();
        } while ($ids->count() === 5000);

        return $n;
    }
}
