<?php

namespace App\Filament\Warehouse\Pages;

use App\Models\Boxes\WhCount;
use App\Models\Invoice;
use App\Models\Tripinvoice;
use App\Models\Whtripinvoice;
use App\Support\Boxes\SectionCount;
use App\Support\Boxes\Sections as SectionList;
use BackedEnum;
use Filament\Pages\Page;
use Filament\Support\Icons\Heroicon;
use Illuminate\Support\Facades\Auth;
use UnitEnum;

/** Warehouse → Sections: the sections of this warehouse (set by Admin), boxes in each, find a box, print labels. */
class Sections extends Page
{
    protected string $view = 'filament.boxes.sections-view';

    protected static string|UnitEnum|null $navigationGroup = 'Warehouse';

    protected static string|BackedEnum|null $navigationIcon = Heroicon::OutlinedSquares2x2;

    protected static ?string $navigationLabel = 'Sections';

    protected static ?string $title = 'Warehouse sections';

    protected static ?string $slug = 'sections';

    public string $find = '';

    public static function canAccess(): bool
    {
        return SectionList::ready() && (bool) Auth::user()?->warehouse_id;
    }

    protected function getViewData(): array
    {
        $wh = Auth::user()?->warehouse_id;
        // Part 153: every section counted with two queries (one per section was 3.9 s)
        $list = SectionList::of($wh);
        $ids = $list->pluck('id')->all();
        $ready = SectionCount::ready();
        $boxes = $ready ? SectionCount::expectedCounts($ids)
            : Invoice::query()->whereIn('wh_section_id', $ids)->toBase()->selectRaw('wh_section_id as s, count(*) as n')->groupBy('wh_section_id')->pluck('n', 's')->all();
        $last = $ready && $ids ? WhCount::query()->whereIn('wh_section_id', $ids)->whereNotNull('finished_at')
            ->whereIn('id', WhCount::query()->toBase()->selectRaw('max(id)')->whereIn('wh_section_id', $ids)->whereNotNull('finished_at')->groupBy('wh_section_id'))
            ->get()->keyBy('wh_section_id') : collect();
        $sections = $list->map(fn ($s) => [
            's' => $s,
            'boxes' => (int) ($boxes[$s->id] ?? 0),
            'counted' => $last[$s->id] ?? null,
        ]);
        $hits = [];
        $code = mb_strtoupper(trim($this->find));
        if ($code !== '') {
            // two boxes can share a number (board 57): every box not delivered, this warehouse first; none open: the last one
            $all = Invoice::with(['whSection', 'verifiedBy:id,first_name,last_name', 'container:id,container_no,batch_no'])->where('invoice', $code)->latest('id')->get();
            $open = $all->reject(fn ($b) => (bool) $b->is_delivered)->sortBy(fn ($b) => $wh && (int) $b->warehouse_id === (int) $wh ? 0 : 1)->values();
            foreach (($open->isNotEmpty() ? $open : $all->take(1)) as $box) {
                $trip = Tripinvoice::with('deliverylog:id,trip_number')->where('invoice_id', $box->id)->latest('id')->first();
                $wtrip = Whtripinvoice::with('whdeliverylog:id,trip_number')->where('invoice_id', $box->id)->where('is_unloaded', false)->latest('id')->first();
                $hits[] = ['box' => $box, 'from' => $box->sender_name, 'where' => match (true) {
                    (bool) $box->is_delivered => 'Delivered',
                    (bool) $trip?->is_loaded => 'Loaded on trip '.$trip->deliverylog?->trip_number,
                    (bool) $wtrip?->is_loaded => 'On the truck to another warehouse (trip '.$wtrip->whdeliverylog?->trip_number.')',
                    (bool) $box->whSection => 'Section '.$box->whSection->code.' · '.$box->whSection->name.($trip ? ' · on trip '.$trip->deliverylog?->trip_number.', not loaded yet' : ''),
                    ! $box->is_verified => 'Not unloaded yet (container '.$box->container?->container_no.')',
                    default => 'In the warehouse, no section',
                }];
            }
        }

        return [
            'sections' => $sections,
            'labelScan' => SectionList::labelScan($wh),
            'labelsUrl' => $wh && $sections->isNotEmpty() ? route('sections.labels', ['warehouse' => $wh]) : null,
            'hits' => $hits, 'hit' => $hits[0] ?? null, 'code' => $code,
        ];
    }
}
