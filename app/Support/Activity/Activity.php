<?php

namespace App\Support\Activity;

use App\Models\Activity\ActivityLog;
use App\Models\AppSetting;
use App\Models\Deliverylog;
use App\Models\Logistichub;
use App\Models\Truck;
use App\Models\Truckcrew;
use App\Models\User;
use Filament\Facades\Filament;
use Illuminate\Database\Eloquent\Model;
use Illuminate\Support\Carbon;
use Illuminate\Support\Facades\Auth;
use Illuminate\Support\Facades\Schema;

/**
 * Part 115 (board 147): Activity, an audit log. It only writes down what happens (model events and a few hooks);
 * it changes nothing in how the app works. A failure here never stops the user's work.
 */
class Activity
{
    /** What is written down for each model: field => label. */
    protected const WATCH = [
        Deliverylog::class => ['truck_id' => 'Truck', 'assigned_to' => 'Going to', 'route_id' => 'Route', 'departure_date' => 'Leaves', 'eta' => 'ETA',
            'is_lock' => 'Locked', 'is_active' => 'Open', 'release_reason' => 'Released', 'taken_at' => 'Taken'],
        Truck::class => ['plate_no' => 'Plate', 'capacity' => 'Capacity', 'reserve_pct' => 'Reserve %', 'is_active' => 'Active', 'logistichub_id' => 'Hub',
            'cargo_length_cm' => 'Cargo length', 'cargo_width_cm' => 'Cargo width', 'cargo_height_cm' => 'Cargo height'],
        User::class => ['is_active' => 'Active', 'is_crew' => 'Crew', 'logistichub_id' => 'Hub', 'warehouse_id' => 'Warehouse', 'workposition_id' => 'Position'],
        Logistichub::class => ['island' => 'Island', 'by_sea' => 'By sea', 'partner_pickup' => 'Partner picks up', 'port' => 'Port'],
    ];

    /** Box history steps that are a status (not every scan). */
    protected const BOX_STEPS = ['deliver', 'fail', 'undo', 'office', 'hub', 'issue'];

    protected static ?bool $ready = null;

    public static function ready(): bool
    {
        return static::$ready ??= Schema::hasTable('activity_logs');
    }

    public static function forget(): void
    {
        static::$ready = null;
    }

    public static function boot(): void
    {
        foreach (array_keys(static::WATCH) as $class) {
            $class::created(fn (Model $m) => static::model($m, 'created'));
            $class::updated(fn (Model $m) => static::model($m, 'changed'));
            $class::deleted(fn (Model $m) => static::model($m, 'deleted'));
        }
        Truckcrew::created(fn (Truckcrew $c) => static::team($c, '+'));
        Truckcrew::deleted(fn (Truckcrew $c) => static::team($c, '−'));
        // settings a person changed (not counters or states the app keeps by itself)
        AppSetting::saved(fn (AppSetting $s) => Auth::check() && ($s->wasChanged('value') || $s->wasRecentlyCreated)
            && ! preg_match('/(last|cache|state|seen|count|usage|token|secret|password|api|_key|key$|pass|smtp|_at$)/i', (string) $s->key) ? static::write([
            'kind' => 'settings', 'action' => 'changed', 'subject_type' => 'setting', 'label' => 'Setting '.$s->key,
            'changes' => [['field' => $s->key, 'from' => static::short($s->getOriginal('value')), 'to' => static::short($s->value)]],
        ]) : null);
        if (class_exists(\App\Models\Boxes\BoxEvent::class)) {
            \App\Models\Boxes\BoxEvent::created(function ($e) {
                if (in_array($e->step, static::BOX_STEPS, true)) {
                    static::write(['kind' => 'box', 'action' => $e->step, 'subject_type' => 'box', 'subject_id' => $e->invoice_id,
                        'hub_id' => $e->logistichub_id, 'trip_id' => $e->ref_type === 'trip' ? $e->ref_id : null,
                        'label' => (\App\Models\Invoice::whereKey($e->invoice_id)->value('invoice') ?? 'Box').' · '.$e->title,
                        'note' => $e->detail ? static::short($e->detail, 200) : null], (int) $e->user_id ?: null);
                }
            });
        }
    }

    /** The crew of a trip was set (Crew on this trip). */
    public static function crew(Deliverylog $trip, array $before, array $after, ?string $reason): void
    {
        $add = array_diff($after, $before);
        $del = array_diff($before, $after);
        if (! $add && ! $del) {
            return;
        }
        $names = User::whereIn('id', array_merge($add, $del))->get()->keyBy('id');
        $changes = [];
        foreach ($add as $id) {
            $changes[] = ['field' => 'Crew', 'from' => '', 'to' => $names[$id]?->full_name];
        }
        foreach ($del as $id) {
            $changes[] = ['field' => 'Crew', 'from' => $names[$id]?->full_name, 'to' => ''];
        }
        static::write(['kind' => 'crew', 'action' => 'changed', 'subject_type' => 'trip', 'subject_id' => $trip->id, 'trip_id' => $trip->id,
            'hub_id' => $trip->logistichub_id, 'label' => 'Trip '.$trip->trip_number.' crew', 'changes' => $changes, 'note' => $reason]);
    }

    protected static function team(Truckcrew $c, string $sign): void
    {
        $truck = Truck::find($c->truck_id);
        static::write(['kind' => 'crew', 'action' => 'changed', 'subject_type' => 'truck', 'subject_id' => $c->truck_id, 'hub_id' => $truck?->logistichub_id,
            'label' => 'Truck '.($truck?->plate_no ?? $c->truck_id).' team',
            'changes' => [['field' => 'Team', 'from' => $sign === '−' ? User::find($c->crew)?->full_name : '', 'to' => $sign === '+' ? User::find($c->crew)?->full_name : '']]]);
    }

    protected static function model(Model $m, string $action): void
    {
        $watch = static::WATCH[$m::class] ?? [];
        $changes = [];
        if ($action === 'changed') {
            foreach ($watch as $field => $label) {
                if ($m->wasChanged($field)) {
                    $changes[] = ['field' => $label, 'from' => static::value($field, $m->getOriginal($field)), 'to' => static::value($field, $m->getAttribute($field))];
                }
            }
            if (! $changes) {
                return; // nothing we watch changed (counts, times, …)
            }
        }
        [$kind, $label, $hub, $trip] = match ($m::class) {
            Deliverylog::class => ['trip', 'Trip '.$m->trip_number, $m->logistichub_id, $m->id],
            Truck::class => ['truck', 'Truck '.$m->plate_no, $m->logistichub_id, null],
            User::class => ['crew', 'User '.$m->full_name, $m->logistichub_id, null],
            Logistichub::class => ['settings', 'Hub '.$m->hub_name, $m->id, null],
            default => ['settings', class_basename($m), null, null],
        };
        static::write(['kind' => $kind, 'action' => $action, 'subject_type' => strtolower(class_basename($m)), 'subject_id' => $m->getKey(),
            'hub_id' => $hub, 'trip_id' => $trip, 'label' => $label.($action === 'changed' ? '' : ' '.$action), 'changes' => $changes ?: null]);
    }

    /** A readable value (ids become names). */
    protected static function value(string $field, mixed $v): string
    {
        if ($v === null || $v === '') {
            return '';
        }
        try {
            return match ($field) {
                'truck_id' => (string) (Truck::whereKey($v)->value('plate_no') ?? $v),
                'assigned_to', 'logistichub_id' => (string) (Logistichub::whereKey($v)->value('hub_name') ?? $v),
                'warehouse_id' => (string) (\App\Models\Warehouse::whereKey($v)->value('name') ?? $v),
                'workposition_id' => (string) (\App\Models\Workposition::whereKey($v)->value('position_description') ?? $v),
                'route_id' => (string) (\Illuminate\Support\Facades\DB::table('warehouse_routes')->where('id', $v)->value('name') ?? $v),
                'is_lock', 'is_active', 'is_crew', 'by_sea', 'partner_pickup' => $v ? 'yes' : 'no',
                'departure_date', 'eta', 'taken_at' => Carbon::parse($v)->format('M j'),
                default => static::short((string) $v),
            };
        } catch (\Throwable) {
            return static::short((string) $v);
        }
    }

    protected static function short(?string $v, int $max = 80): string
    {
        return \Illuminate\Support\Str::limit((string) $v, $max);
    }

    /** Write one line. Never throws. */
    public static function write(array $row, ?int $userId = null): void
    {
        try {
            if (! static::ready()) {
                return;
            }
            $u = $userId ? User::find($userId) : Auth::user();
            ActivityLog::create($row + [
                'user_id' => $u?->id, 'user_name' => $u?->full_name, 'user_hub_id' => $u?->logistichub_id,
                'panel' => rescue(fn () => Filament::getCurrentPanel()?->getId(), null, false),
                'created_at' => now(),
            ]);
            // keep time (default one year); pruned now and then
            if (random_int(1, 500) === 1) {
                ActivityLog::where('created_at', '<', now()->subDays(max(30, (int) AppSetting::get('activity.keep_days', 365))))->delete();
            }
        } catch (\Throwable $e) {
            report($e);
        }
    }
}
