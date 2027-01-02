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

    /** Part 164d (board 173): the section opened below the list, and its tab (left / counted / all). */
    public ?int $openSec = null;

    public string $secTab = 'left';

    public function openSection(?int $id): void
    {
        $this->openSec = $this->openSec === $id ? null : $id;
        $this->secTab = 'left';
    }

    public function setSecTab(string $t): void
    {
        $this->secTab = in_array($t, ['left', 'counted', 'all'], true) ? $t : 'left';
    }

    /** Part 165: the open section's boxes of this tab (left / counted / all) as a file for Excel. */
    /** Part 165/175/176: this tab as a file: 'xlsx' (Excel) or 'csv'. */
    public function exportSection(string $as = 'xlsx'): \Symfony\Component\HttpFoundation\Response|null
    {
        $d = $this->openSec ? $this->sectionDetail(SectionList::of(Auth::user()?->warehouse_id), 5000) : null;
        if (! $d) {
            return null;
        }
        $tab = ['left' => 'left', 'counted' => 'counted', 'all' => 'all'][$this->secTab] ?? 'left';
        $code = preg_replace('/[^A-Za-z0-9]+/', '', $d['s']->code);
        $name = 'section-'.$code.'-'.$tab.'-'.now()->format('Ymd-Hi');
        $more = static::exportDetails($d['rows']->pluck('id')->all());
        $rows = [['Box', 'Consolidator', 'Container', 'Batch', 'Sender', 'Receiver', 'Address', 'Barangay', 'City', 'Province', 'Section', 'State', 'Trip', 'Trip type', 'Loaded']];
        foreach ($d['rows'] as $b) {
            $m = $more[$b->id] ?? [];
            $rows[] = [(string) $b->invoice, (string) ($b->consolidator?->company_name ?? $b->location_code), $m['container'] ?? '', $m['batch'] ?? '',
                $m['sender'] ?? '', $m['receiver'] ?? '', $m['address'] ?? '', $m['barangay'] ?? '', (string) $b->receiver_city, (string) $b->receiver_province,
                (string) $d['s']->code, $tab === 'all' ? '' : ucfirst($tab), $m['trip'] ?? '', $m['tripType'] ?? '', $m['loaded'] ?? ''];
        }

        if ($as === 'csv') {
            return response()->streamDownload(function () use ($rows) {
                $out = fopen('php://output', 'w');
                fwrite($out, "\xEF\xBB\xBF"); // Excel reads the letters right
                foreach ($rows as $r) {
                    fputcsv($out, $r);
                }
                fclose($out);
            }, $name.'.csv', ['Content-Type' => 'text/csv; charset=UTF-8']);
        }

        $path = \App\Support\Boxes\CountExport::write(['Section '.$code.' '.$tab => $rows]);

        return response()->download($path, $name.'.xlsx', ['Content-Type' => 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet'])->deleteFileAfterSend();
    }

    /**
     * Part 175: more columns for the export, read in a few queries for all boxes at once:
     * container, batch, sender, receiver, address, barangay, and the open trip the box is on.
     *
     * @param  array<int, int>  $ids
     * @return array<int, array<string, string>>
     */
    public static function exportDetails(array $ids): array
    {
        $out = [];
        foreach (array_chunk($ids, 1000) as $chunk) {
            $boxes = \Illuminate\Support\Facades\DB::table('invoices')->leftJoin('containers', 'containers.id', '=', 'invoices.container_id')->whereIn('invoices.id', $chunk)
                ->get(['invoices.id', 'invoices.sender_name', 'invoices.receiver_name', 'invoices.receiver_address', 'invoices.receiver_barangay', 'invoices.batchno', 'containers.container_no', 'containers.batch_no']);
            foreach ($boxes as $b) {
                $out[$b->id] = ['container' => (string) $b->container_no, 'batch' => (string) ($b->batchno ?: $b->batch_no),
                    'sender' => (string) $b->sender_name, 'receiver' => (string) $b->receiver_name, 'address' => (string) $b->receiver_address, 'barangay' => (string) $b->receiver_barangay];
            }
            foreach (\Illuminate\Support\Facades\DB::table('tripinvoices')->join('deliverylogs', 'deliverylogs.id', '=', 'tripinvoices.deliverylog_id')
                ->whereIn('tripinvoices.invoice_id', $chunk)->where('deliverylogs.is_active', true)->orderBy('tripinvoices.id')->get(['tripinvoices.invoice_id', 'tripinvoices.is_loaded', 'deliverylogs.trip_number']) as $t) {
                $out[$t->invoice_id]['trip'] = (string) $t->trip_number;
                $out[$t->invoice_id]['tripType'] = 'Delivery trip';
                $out[$t->invoice_id]['loaded'] = $t->is_loaded ? 'Loaded' : 'Not loaded yet';
            }
            if (\Illuminate\Support\Facades\Schema::hasTable('whtripinvoices')) {
                foreach (\Illuminate\Support\Facades\DB::table('whtripinvoices')->join('whdeliverylogs', 'whdeliverylogs.id', '=', 'whtripinvoices.whdeliverylog_id')
                    ->whereIn('whtripinvoices.invoice_id', $chunk)->where('whdeliverylogs.is_active', true)->orderBy('whtripinvoices.id')->get(['whtripinvoices.invoice_id', 'whtripinvoices.is_loaded', 'whtripinvoices.is_unloaded', 'whdeliverylogs.trip_number']) as $t) {
                    if (empty($out[$t->invoice_id]['trip'])) {
                        $out[$t->invoice_id]['trip'] = (string) $t->trip_number;
                        $out[$t->invoice_id]['tripType'] = 'Warehouse trip';
                        $out[$t->invoice_id]['loaded'] = $t->is_unloaded ? 'Unloaded' : ($t->is_loaded ? 'Loaded' : 'Not loaded yet');
                    }
                }
            }
        }

        return $out;
    }

    /** @return array<string, mixed>|null */
    protected function sectionDetail(\Illuminate\Support\Collection $list, int $limit = 200): ?array
    {
        $s = $this->openSec ? $list->firstWhere('id', $this->openSec) : null;
        if (! $s || ! SectionCount::ready()) {
            return null;
        }
        $c = SectionCount::current($s);
        $scanned = $c ? \App\Models\Boxes\WhCountScan::where('wh_count_id', $c->id)->pluck('invoice_id')->all() : [];
        $cols = ['invoices.id', 'invoices.invoice', 'invoices.location_code', 'invoices.receiver_city', 'invoices.receiver_province'];
        $all = SectionCount::expected($s);
        $left = (clone $all)->whereNotIn('invoices.id', $scanned ?: [0]);
        $q = match ($this->secTab) {
            'counted' => Invoice::query()->whereIn('id', $scanned ?: [0]),
            'all' => clone $all,
            default => clone $left,
        };

        return ['s' => $s, 'count' => $c, 'who' => $c?->user_id ? \App\Models\User::whereKey($c->user_id)->value('first_name') : null,
            'inSystem' => (clone $all)->count(), 'counted' => count($scanned), 'left' => (clone $left)->count(),
            'rows' => $q->with('consolidator:id,code,company_name')->orderBy('invoice')->limit($limit)->get($this->secTab === 'counted' ? ['id', 'invoice', 'location_code', 'receiver_city', 'receiver_province'] : $cols)];
    }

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
        $open = $ready && $ids ? WhCount::query()->whereIn('wh_section_id', $ids)->whereNull('finished_at')->get()->keyBy('wh_section_id') : collect();
        $sections = $list->map(fn ($s) => [
            's' => $s,
            'boxes' => (int) ($boxes[$s->id] ?? 0),
            'counted' => $last[$s->id] ?? null,
            'open' => $open[$s->id] ?? null, // Part 164d: a count going on now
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

        $secDetail = $this->sectionDetail($list);

        return [
            'secDetail' => $secDetail, // Part 164d
            'sections' => $sections,
            'labelScan' => SectionList::labelScan($wh),
            'labelsUrl' => $wh && $sections->isNotEmpty() ? route('sections.labels', ['warehouse' => $wh]) : null,
            'hits' => $hits, 'hit' => $hits[0] ?? null, 'code' => $code,
        ];
    }
}
