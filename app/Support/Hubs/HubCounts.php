<?php

namespace App\Support\Hubs;

use App\Models\AppSetting;
use App\Models\Boxes\CountFlag;
use App\Models\Boxes\HubCount;
use App\Models\Boxes\HubCountScan;
use App\Models\Invoice;
use App\Models\Logistichub;
use App\Models\Tripinvoice;
use App\Models\User;
use App\Support\Boxes\CountFlags;
use App\Support\HubDesk;
use Filament\Notifications\Notification;
use Illuminate\Database\Eloquent\Builder;
use Illuminate\Support\Carbon;
use Illuminate\Support\Collection;
use Illuminate\Support\Facades\Auth;
use Illuminate\Support\Facades\Schema;

/**
 * Part 48b (board 89) · a partner hub counts the boxes it holds.
 * Per hub: Off (no tile), Optional (count any time) or Scheduled (the hub agreed: a day, a reminder,
 * overdue after the grace days, a badge in the Hub score). Every hub: one count when moving to the new system.
 * Nothing is ever blocked: a hub that does not count still delivers.
 */
class HubCounts
{
    public const MODES = ['off' => 'Off', 'optional' => 'Optional', 'scheduled' => 'Scheduled'];

    public const EVERY = ['week' => ['Weekly', 7, 'linggo'], '2weeks' => ['Every 2 weeks', 14, '2 linggo'], 'month' => ['Monthly', 28, 'buwan']];

    public const DAYS = [1 => 'Lunes', 2 => 'Martes', 3 => 'Miyerkules', 4 => 'Huwebes', 5 => 'Biyernes', 6 => 'Sabado', 7 => 'Linggo'];

    public const SCOPES = [7 => 'Lumang box · 7 araw pataas', 10 => 'Lumang box · 10 araw pataas', 14 => 'Lumang box · 14 araw pataas', 0 => 'Lahat ng box'];

    public static function ready(): bool
    {
        return Schema::hasTable('hub_counts') && Schema::hasColumn('logistichubs', 'count_mode');
    }

    /** One count at moving time, for every hub (Admin → Settings → Hub counts). */
    public static function cutoverOn(): bool
    {
        return (bool) AppSetting::get('hub_counts.cutover', false);
    }

    public static function setCutover(bool $on): void
    {
        AppSetting::put('hub_counts.cutover', $on);
    }

    public static function hubs(): Collection
    {
        return Logistichub::query()->where('is_company', true)->where('is_active', true)->orderBy('hub_name')->get();
    }

    public static function cutoverDone(int $hubId): bool
    {
        return HubCount::where('logistichub_id', $hubId)->where('kind', 'cutover')->whereNotNull('finished_at')->exists();
    }

    /** The boxes the system says the hub holds: handed to it, not on a hub trip, not delivered. */
    public static function holding(int $hubId): Builder
    {
        return (new HubDesk($hubId))->waiting();
    }

    /** Boxes at the hub this many days or more (since the main truck was loaded). */
    public static function older(int $hubId, int $days): Builder
    {
        return static::holding($hubId)->whereRaw('COALESCE(tripinvoices.loaded_at, tripinvoices.created_at) <= ?', [now()->subDays($days)]);
    }

    // ----------------------------------------------------------------- schedule

    /**
     * Where the hub's schedule stands today.
     *
     * @return array{state: string, due: ?Carbon, last: ?HubCount, overdueDays: int}
     */
    public static function status(Logistichub $hub, ?Carbon $today = null): array
    {
        $today = ($today ?? today())->copy()->startOfDay();
        $last = HubCount::where('logistichub_id', $hub->id)->whereIn('kind', ['scheduled', 'cutover'])->whereNotNull('finished_at')->latest('finished_at')->first();
        if (($hub->count_mode ?? 'off') !== 'scheduled') {
            return ['state' => 'none', 'due' => null, 'last' => $last, 'overdueDays' => 0];
        }
        $every = self::EVERY[$hub->count_every] ?? self::EVERY['week'];
        $day = (int) ($hub->count_day ?: 1);
        // the planned day on or before today
        $due = $today->copy();
        while ((int) $due->isoWeekday() !== $day) {
            $due->subDay();
        }
        if ($last && $last->finished_at->copy()->startOfDay()->gte($due->copy()->subDays($every[1] - 7))) {
            // done for this round: the next planned day after the last count + the interval
            $next = $last->finished_at->copy()->startOfDay()->addDays($every[1]);
            while ((int) $next->isoWeekday() !== $day) {
                $next->addDay();
            }
            if ($next->gt($today)) {
                return ['state' => 'done', 'due' => $next, 'last' => $last, 'overdueDays' => 0];
            }
            $due = $next;
        }
        $grace = (int) $hub->count_grace;
        $late = (int) $due->diffInDays($today, false);

        return ['state' => $late > $grace ? 'overdue' : 'due', 'due' => $due, 'last' => $last, 'overdueDays' => max(0, $late - $grace)];
    }

    /** The open count of the hub, if one was started. */
    public static function current(int $hubId): ?HubCount
    {
        return HubCount::where('logistichub_id', $hubId)->whereNull('finished_at')->latest('id')->first();
    }

    /** What the Scan app tile should be for this person (null: no tile). */
    public static function tile(?User $user): ?array
    {
        if (! static::ready() || $user?->panelcategory?->code !== 'co' || ! $user->logistichub_id) {
            return null;
        }
        $hub = Logistichub::find($user->logistichub_id);
        if (! $hub) {
            return null;
        }
        $kind = static::kindFor($hub);
        if (! $kind) {
            return null;
        }
        $expected = static::scope($hub, $kind)->count();
        $st = static::status($hub);

        return [
            'kind' => $kind, 'hub' => $hub, 'expected' => $expected,
            'sub' => match ($kind) {
                'cutover' => 'Bilangan sa paglipat · lahat ng box ('.$expected.')',
                'scheduled' => $st['state'] === 'done' ? 'Tapos ngayong '.self::EVERY[$hub->count_every][2].' ✓' : 'Ngayong '.self::EVERY[$hub->count_every][2].' · '.$expected.' '.($hub->count_days ? 'lumang box' : 'box'),
                default => 'Optional · magbilang kahit kailan',
            },
            'finished' => $kind === 'scheduled' && $st['state'] === 'done',
        ];
    }

    /** cutover (moving time, not done yet) › scheduled › optional › none. */
    public static function kindFor(Logistichub $hub): ?string
    {
        if (static::cutoverOn() && ! static::cutoverDone($hub->id)) {
            return 'cutover';
        }

        return match ($hub->count_mode) {
            'scheduled' => 'scheduled',
            'optional' => 'optional',
            default => null,
        };
    }

    /** The boxes this kind of count covers. */
    public static function scope(Logistichub $hub, string $kind): Builder
    {
        if ($kind === 'scheduled' && $hub->count_days) {
            return static::older($hub->id, (int) $hub->count_days);
        }

        return static::holding($hub->id);
    }

    public static function scopeText(HubCount $c): string
    {
        return match (true) {
            $c->kind === 'cutover' => 'Bilangan sa paglipat · lahat ng box',
            (bool) $c->only_ids => 'Spot check · '.count($c->only_ids).' box',
            (bool) $c->min_days => 'Lumang box · '.$c->min_days.' araw pataas',
            default => 'Lahat ng box na hawak ng hub',
        };
    }

    // ----------------------------------------------------------------- counting

    /** The open count (every phone joins the same one), or a new one. */
    public static function open(Logistichub $hub, ?User $by = null): HubCount
    {
        if ($c = static::current($hub->id)) {
            return $c;
        }
        $kind = static::kindFor($hub) ?? 'optional';
        $only = null;
        if ($kind === 'scheduled' && $hub->count_spot) {
            // spot check: 10 boxes picked at random, the hub does not know which ones before
            $only = static::scope($hub, $kind)->inRandomOrder()->limit(10)->pluck('invoice_id')->all();
        }

        return HubCount::create(['logistichub_id' => $hub->id, 'user_id' => $by?->id ?? Auth::id(), 'kind' => $kind,
            'min_days' => $kind === 'scheduled' && $hub->count_days ? (int) $hub->count_days : null, 'only_ids' => $only ?: null]);
    }

    /** The boxes the count expects (tripinvoices). */
    public static function expected(HubCount $c): Builder
    {
        $q = $c->min_days ? static::older($c->logistichub_id, (int) $c->min_days) : static::holding($c->logistichub_id);

        return $c->only_ids ? $q->whereIn('tripinvoices.invoice_id', $c->only_ids) : $q;
    }

    /**
     * @return array{status: string, message: string, invoice: ?Invoice, boxes?: Collection}
     */
    public static function scan(HubCount $c, string $code, ?int $pin = null): array
    {
        $hubId = (int) $c->logistichub_id;
        $place = ['logistichub_id' => $hubId];
        $rows = Tripinvoice::with('invdata')->where('invoice', $code)->latest('id')->get();
        $mine = $rows->where('logistichub_id', $hubId)->values();
        $open = $mine->filter(fn ($r) => ! $r->is_delivered && ! HubCountScan::where('hub_count_id', $c->id)->where('invoice_id', $r->invoice_id)->exists())->values();
        if (! $pin && $open->count() > 1) {
            return ['status' => 'which', 'message' => $open->count()." boxes have number {$code}. Which one?", 'invoice' => null, 'boxes' => $open->map->invdata->filter()->values()];
        }
        $row = ($pin ? $mine->firstWhere('invoice_id', $pin) : null) ?? $open->first() ?? $mine->first();
        if (! $row) {
            $other = $rows->first(fn ($r) => $r->logistichub_id && (int) $r->logistichub_id !== $hubId && ! $r->is_delivered);
            if ($other) {
                $name = Logistichub::whereKey($other->logistichub_id)->value('hub_name');
                CountFlags::flag('hub', $c->id, $other->invdata, $code, 'wrong', 'Para sa '.$name.'. Ilagay sa return shipment.', $place);

                return ['status' => 'warning', 'message' => "{$code} is for {$name}, not yours. Put it in Wrong hub & returns. Saved for the office.", 'invoice' => $other->invdata];
            }
            CountFlags::flag('hub', $c->id, Invoice::where('invoice', $code)->latest('id')->first(), $code, 'unknown', 'Walang ganitong box para sa hub ninyo.', $place);

            return ['status' => 'danger', 'message' => "{$code} is not a box for your hub. Keep it aside. Saved for the office.", 'invoice' => null];
        }
        $box = $row->invdata;
        if ($row->is_delivered || $box?->is_delivered) {
            $who = $row->delivered_by ? User::whereKey($row->delivered_by)->value('first_name') : null;
            CountFlags::flag('hub', $c->id, $box, $code, 'delivered', 'Na-deliver'.($row->delivered_at ? ' noong '.$row->delivered_at->format('M j, g:i A') : '').($who ? ' ni '.$who : '').', pero nasa hub pa. Baka maling pindot.', $place);

            return ['status' => 'warning', 'message' => "{$code} was already delivered. Tell the office. Saved for the office.", 'invoice' => $box];
        }
        if ($row->hub_assigned && $row->deliveryloghub_id) {
            $no = \App\Models\Deliverylog::whereKey($row->deliveryloghub_id)->value('trip_number');
            CountFlags::flag('hub', $c->id, $box, $code, 'truck', 'Naka-load sa '.$no.'. Naiwan ang box.', $place);

            return ['status' => 'warning', 'message' => "{$code} is on hub trip {$no}. It should be on the truck. Saved for the office.", 'invoice' => $box];
        }
        if (HubCountScan::where('hub_count_id', $c->id)->where('invoice_id', $row->invoice_id)->exists()) {
            return ['status' => 'warning', 'message' => "{$code} was already counted. Not counted again.", 'invoice' => $box];
        }
        HubCountScan::create(['hub_count_id' => $c->id, 'invoice_id' => $row->invoice_id, 'user_id' => Auth::id(), 'created_at' => now()]);
        $inScope = static::expected($c)->where('tripinvoices.invoice_id', $row->invoice_id)->exists();

        return ['status' => 'success', 'message' => "{$code} counted. Box ng hub ninyo.".($inScope ? '' : ' (Hindi kasama sa listahan ngayon, pero nabilang.)'), 'invoice' => $box];
    }

    /** @return array{expected: int, found: int, missing: list<string>, flagged: int} */
    public static function result(HubCount $c): array
    {
        $scanned = HubCountScan::where('hub_count_id', $c->id)->pluck('invoice_id')->all();
        $exp = static::expected($c)->get(['tripinvoices.invoice_id', 'tripinvoices.invoice']);
        $missing = $exp->whereNotIn('invoice_id', $scanned)->pluck('invoice')->sort()->values()->all();
        $flagged = CountFlags::ready() ? CountFlag::where('count_type', 'hub')->where('count_id', $c->id)->where('kind', '!=', 'missing')->count() : 0;

        return ['expected' => $exp->count(), 'found' => count($scanned), 'missing' => $missing, 'flagged' => $flagged];
    }

    public static function finish(HubCount $c): array
    {
        $r = static::result($c);
        foreach (static::expected($c)->whereIn('tripinvoices.invoice', $r['missing'] ?: ['-'])->with('invdata')->get() as $row) {
            CountFlags::flag('hub', $c->id, $row->invdata, $row->invoice, 'missing', 'Nasa system bilang nasa hub ninyo, pero hindi na-scan.', ['logistichub_id' => $c->logistichub_id]);
        }
        $c->update(['expected' => $r['expected'], 'found' => $r['found'], 'missing' => count($r['missing']), 'flagged' => $r['flagged'], 'finished_at' => now()]);
        if ($r['missing']) {
            static::tellOffice('Box count: '.count($r['missing']).' missing at '.$c->hub?->hub_name, implode(', ', array_slice($r['missing'], 0, 10)));
        }

        return $r;
    }

    // ----------------------------------------------------------------- admin view, score, reminders

    /** “★ Laging tugma”: Scheduled, and the last 4 counts were on time with nothing missing. */
    public static function badge(Logistichub $hub): array
    {
        if ($hub->count_mode !== 'scheduled') {
            return ['text' => 'Hindi kasali', 'good' => null];
        }
        $last = HubCount::where('logistichub_id', $hub->id)->whereIn('kind', ['scheduled', 'cutover'])->whereNotNull('finished_at')->latest('finished_at')->limit(4)->get();
        if ($last->count() >= 4 && $last->every(fn ($c) => (int) $c->missing === 0) && static::status($hub)['state'] !== 'overdue') {
            return ['text' => '★ Laging tugma (4 '.self::EVERY[$hub->count_every][2].')', 'good' => true];
        }

        return ['text' => 'Kasali', 'good' => false];
    }

    /** One row per hub for Admin → Hub counts. */
    public static function overview(): Collection
    {
        return static::hubs()->map(function (Logistichub $h) {
            $st = static::status($h);
            $last = HubCount::where('logistichub_id', $h->id)->whereNotNull('finished_at')->latest('finished_at')->first();
            $open = CountFlags::ready() && $last ? CountFlag::where('count_type', 'hub')->where('count_id', $last->id)->whereNull('resolved_at')->count() : 0;

            return [
                'hub' => $h, 'mode' => $h->count_mode ?? 'off', 'status' => $st, 'last' => $last, 'openFlags' => $open,
                'cutover' => static::cutoverDone($h->id), 'badge' => static::badge($h),
                'text' => match ($st['state']) {
                    'done' => '✓ Tapos · '.$st['last']?->finished_at?->format('M j'),
                    'due' => 'Ngayon · hindi pa',
                    'overdue' => 'Overdue · '.$st['overdueDays'].' araw',
                    default => $last ? 'Huling: '.$last->finished_at->format('M j') : '—',
                },
            ];
        });
    }

    /** Daily: overdue hubs get a reminder in the bell (the hub and the admin), once a day. */
    public static function remind(): int
    {
        if (! static::ready()) {
            return 0;
        }
        $n = 0;
        foreach (static::hubs()->where('count_mode', 'scheduled') as $h) {
            $st = static::status($h);
            if ($st['state'] !== 'overdue' || ! cache()->add('hubcount.remind.'.$h->id.'.'.today()->toDateString(), 1, now()->addDay())) {
                continue;
            }
            $hubUsers = User::where('logistichub_id', $h->id)->whereHas('panelcategory', fn ($q) => $q->where('code', 'co'))->get();
            try {
                Notification::make()->title('May bilangan na overdue · '.$h->hub_name)->body('Scan app › Count our boxes. Overdue nang '.$st['overdueDays'].' araw.')->warning()->sendToDatabase($hubUsers);
            } catch (\Throwable $e) {
                report($e);
            }
            static::tellOffice($h->hub_name.': overdue ang bilangan ('.$st['overdueDays'].' araw)', 'Scheduled · '.self::EVERY[$h->count_every][0]);
            $n++;
        }

        return $n;
    }

    protected static function tellOffice(string $title, string $body): void
    {
        try {
            $office = User::where('is_admin', true)->get()->merge(User::role('super_admin')->get())->unique('id');
            Notification::make()->title($title)->body($body)->warning()->sendToDatabase($office);
        } catch (\Throwable $e) {
            report($e);
        }
    }
}
