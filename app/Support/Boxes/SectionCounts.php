<?php

namespace App\Support\Boxes;

use App\Models\Boxes\CountFlag;
use App\Models\Boxes\WhCount;
use App\Models\Boxes\WhCountScan;
use App\Models\Boxes\WhSection;
use App\Models\Invoice;
use App\Models\Tripinvoice;
use App\Models\User;
use App\Models\Whtripinvoice;
use Illuminate\Database\Eloquent\Builder;
use Illuminate\Support\Carbon;
use Illuminate\Support\Collection;

/**
 * Part 48 (board 88) · Section counts: every count of a day (who, when, what it found, what the office
 * must fix), and the boxes not counted anywhere since a date (from the old system, no section).
 */
class SectionCounts
{
    /** The counts of one warehouse on one day, newest first, finished or not. */
    public static function day(?int $warehouseId, Carbon $date): Collection
    {
        $sections = WhSection::query()->when($warehouseId, fn ($q) => $q->where('warehouse_id', $warehouseId))->pluck('id');

        return WhCount::with('section')->whereIn('wh_section_id', $sections)
            ->where(fn ($q) => $q->whereDate('created_at', $date)->orWhereDate('finished_at', $date))
            ->latest('id')->get()->map(fn (WhCount $c) => static::row($c));
    }

    /** One count as a row of the list (finished: saved numbers; going on: counted now). */
    public static function row(WhCount $c): array
    {
        $live = $c->finished_at === null;
        $r = $live ? SectionCount::result($c) : ['expected' => (int) $c->expected, 'found' => (int) $c->found, 'missing' => array_fill(0, (int) $c->missing, ''), 'moved' => (int) $c->moved_in];
        $flags = CountFlags::ready() ? CountFlag::where('count_type', 'section')->where('count_id', $c->id)->get(['kind', 'resolved_at']) : collect();
        $by = User::whereIn('id', WhCountScan::where('wh_count_id', $c->id)->whereNotNull('user_id')->distinct()->pluck('user_id')->push($c->user_id)->filter()->unique())
            ->get(['first_name', 'last_name'])->map(fn ($u) => trim($u->first_name.' '.$u->last_name))->join(', ');

        return [
            'id' => $c->id, 'section' => 'Section '.$c->section?->code, 'sectionName' => $c->section?->name, 'live' => $live,
            'time' => $live ? 'ongoing…' : $c->finished_at->format('g:i A'), 'started' => $c->created_at?->format('g:i A'), 'by' => $by ?: '—',
            'expected' => $r['expected'], 'found' => $r['found'], 'moved' => $r['moved'], 'missing' => $live ? '–' : count($r['missing']),
            'needOpen' => $flags->whereNull('resolved_at')->count(), 'needAll' => $flags->count(),
        ];
    }

    /** What the office must fix (and what was fixed) for one count. */
    public static function flags(int $countId, string $type = 'section'): Collection
    {
        if (! CountFlags::ready()) {
            return collect();
        }

        return CountFlag::with('resolver:id,first_name', 'scanner:id,first_name')->where('count_type', $type)->where('count_id', $countId)
            ->orderByRaw("case when kind = 'missing' then 1 else 0 end")->orderBy('id')->get();
    }

    /** Found and moved boxes of one count. */
    public static function scanned(WhCount $c, bool $movedOnly = false): Collection
    {
        $scans = WhCountScan::where('wh_count_id', $c->id)->when($movedOnly, fn ($q) => $q->whereNotNull('moved_from'))->orderBy('id')->get();
        $boxes = Invoice::whereIn('id', $scans->pluck('invoice_id'))->get(['id', 'invoice', 'receiver_name', 'receiver_city'])->keyBy('id');
        $from = WhSection::whereIn('id', $scans->pluck('moved_from')->filter())->pluck('code', 'id');
        $names = User::whereIn('id', $scans->pluck('user_id')->filter()->unique())->pluck('first_name', 'id');

        return $scans->map(fn ($sc) => [
            'code' => $boxes[$sc->invoice_id]->invoice ?? '?', 'to' => trim(($boxes[$sc->invoice_id]->receiver_name ?? '').' · '.($boxes[$sc->invoice_id]->receiver_city ?? ''), ' ·'),
            'was' => $sc->moved_from === null ? 'Section '.$c->section?->code : ((int) $sc->moved_from === 0 ? '(walang section)' : 'Section '.($from[$sc->moved_from] ?? '?')),
            'by' => $names[$sc->user_id] ?? '', 'at' => $sc->created_at ? Carbon::parse($sc->created_at)->format('g:i A') : '',
        ]);
    }

    /** Boxes in a warehouse's inventory: verified, not delivered, not on a loaded truck or transfer. */
    public static function inventory(int $warehouseId): Builder
    {
        return Invoice::query()->where('warehouse_id', $warehouseId)->where('is_verified', true)
            ->where(fn ($q) => $q->where('is_delivered', false)->orWhereNull('is_delivered'))
            ->whereNotIn('id', Tripinvoice::where('is_loaded', true)->select('invoice_id'))
            ->whereNotIn('id', Whtripinvoice::where('is_loaded', true)->where('is_unloaded', false)->select('invoice_id'))
            ->tap(fn ($q) => \App\Support\Inventory\FloorFixes::exclude($q)); // Part 64
    }

    /** Boxes not scanned in any count since the date (and not fixed from this list since then). */
    public static function nowhere(int $warehouseId, Carbon $since): Builder
    {
        $sections = WhSection::where('warehouse_id', $warehouseId)->pluck('id');
        $counts = WhCount::whereIn('wh_section_id', $sections)->where('created_at', '>=', $since->copy()->startOfDay())->pluck('id');

        return static::inventory($warehouseId)
            ->whereNotIn('id', WhCountScan::whereIn('wh_count_id', $counts)->select('invoice_id'))
            ->when(CountFlags::ready(), fn ($q) => $q->whereNotIn('id', CountFlag::where('count_type', 'nowhere')->where('warehouse_id', $warehouseId)
                ->whereNotNull('resolved_at')->where('created_at', '>=', $since->copy()->startOfDay())->whereNotNull('invoice_id')->select('invoice_id')));
    }

    /** Each section: counted (a finished count) since the date or not yet. */
    public static function sectionsDone(int $warehouseId, Carbon $since): Collection
    {
        return Sections::of($warehouseId)->map(fn (WhSection $s) => [
            'id' => $s->id, 'code' => $s->code, 'name' => $s->name,
            'done' => WhCount::where('wh_section_id', $s->id)->whereNotNull('finished_at')->where('finished_at', '>=', $since->copy()->startOfDay())->exists(),
        ])->values();
    }

    /** The last move of a box before the count (“Unload · Nov 22”). */
    public static function lastMove(Invoice $b): string
    {
        if ($b->is_returned) {
            return 'Return'.($b->updated_at ? ' · '.$b->updated_at->format('M j') : '');
        }

        return 'Unload'.($b->verified_at ? ' · '.Carbon::parse($b->verified_at)->format('M j') : '');
    }
}
