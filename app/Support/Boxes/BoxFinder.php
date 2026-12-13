<?php

namespace App\Support\Boxes;

use App\Models\Container;
use App\Models\Invoice;
use App\Models\Invoiceissue;
use App\Models\Tripinvoice;
use Illuminate\Database\Eloquent\Builder;
use Illuminate\Support\Collection;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Str;

/**
 * Part 90 (board 125): Find box. One search box; it looks only where the text can be:
 * numbers → invoice (index) or mobile; letters → receiver and sender names (FULLTEXT on MySQL);
 * a container number or a batch → that container's boxes. 25 at a time, no slow total count.
 */
class BoxFinder
{
    public const PAGE = 25;

    public const CHIPS = [
        'all' => 'All', 'open' => 'Not delivered', 'problem' => '⚠ Has problem', 'priority' => '★ Priority',
        'warehouse' => 'In warehouse', 'truck' => 'On a truck', 'delivered' => 'Delivered',
    ];

    protected static ?bool $fulltext = null;

    /** MySQL with the FULLTEXT index on the names (else names are searched with LIKE). */
    public static function fulltext(): bool
    {
        return static::$fulltext ??= in_array(DB::getDriverName(), ['mysql', 'mariadb'], true)
            && collect(\Illuminate\Support\Facades\Schema::getIndexes('invoices'))->contains(fn ($i) => $i['name'] === 'ft_invoices_names');
    }

    /** What the text looks like: invoice, mobile, container, batch or name. */
    public static function kind(string $q): string
    {
        $q = trim($q);
        $digits = preg_replace('/[\s\-+]/', '', $q);
        if (preg_match('/^[A-Za-z]{4}\d{3,7}$/', $q)) {
            return 'container';
        }
        if (preg_match('/^batch\s*\d+$/i', $q)) {
            return 'batch';
        }
        if (ctype_digit($digits) && $digits !== '') {
            return (str_starts_with($digits, '09') || str_starts_with($digits, '639')) && strlen($digits) >= 7 ? 'mobile' : 'number';
        }

        return 'name';
    }

    /** Too short to search (a chip alone still lists Has problem and Priority). */
    public static function tooShort(string $q, string $chip): bool
    {
        return mb_strlen(trim($q)) < 3 && ! in_array($chip, ['problem', 'priority'], true);
    }

    public static function query(string $q, string $chip): Builder
    {
        $q = trim($q);
        $b = Invoice::query()->with('container:id,container_no,batch_no');
        if ($q !== '') {
            $b->where(fn (Builder $w) => static::match($w, $q));
        }
        static::chip($b, $chip);

        return $b->orderByDesc('id');
    }

    /** @return array{rows: Collection, more: bool} */
    public static function search(string $q, string $chip = 'all', int $limit = self::PAGE): array
    {
        if (static::tooShort($q, $chip)) {
            return ['rows' => collect(), 'more' => false];
        }
        $rows = static::query($q, $chip)->limit($limit + 1)->get();

        return ['rows' => $rows->take($limit)->values(), 'more' => $rows->count() > $limit];
    }

    protected static function match(Builder $w, string $q): void
    {
        $digits = preg_replace('/[\s\-+]/', '', $q);
        switch (static::kind($q)) {
            case 'container':
                $ids = Container::where('container_no', 'like', $q.'%')->limit(20)->pluck('id');
                $w->whereIn('container_id', $ids);
                break;
            case 'batch':
                $n = preg_replace('/\D/', '', $q);
                $w->where('batchno', $n)->orWhereIn('container_id', Container::where('batch_no', $n)->pluck('id'));
                break;
            case 'mobile':
                $local = str_starts_with($digits, '63') ? '0'.substr($digits, 2) : $digits;
                $w->where('receiver_mobile_no', 'like', $local.'%')->orWhere('receiver_mobile_no', 'like', '+63'.substr($local, 1).'%')
                    ->orWhere('receiver_mobile_no', 'like', $q.'%') // as typed, with its spaces
                    ->orWhere('invoice', 'like', $digits.'%');
                break;
            case 'number':
                $w->where('invoice', 'like', $digits.'%');
                if (strlen($digits) <= 4) {
                    $w->orWhere('batchno', $digits); // "73": a batch too
                }
                break;
            default: // names (and invoice numbers with letters: INV00012, S-101)
                if (preg_match('/\d/', $q) && ! str_contains($q, ' ')) {
                    $w->where('invoice', 'like', $q.'%');

                    break;
                }
                $words = collect(preg_split('/\s+/', Str::of($q)->replaceMatches('/[^\p{L}\p{N}\s.\'-]/u', ' ')->squish()->toString()))
                    ->filter(fn ($x) => mb_strlen($x) >= 2)->take(5);
                if ($words->isEmpty()) {
                    $w->whereRaw('1 = 0');
                } elseif (static::fulltext()) {
                    $against = $words->map(fn ($x) => '+'.preg_replace('/[+\-><()~*"@]/', '', $x).'*')->join(' ');
                    $w->whereRaw('MATCH(receiver_name, sender_name) AGAINST (? IN BOOLEAN MODE)', [$against]);
                } else {
                    foreach ($words as $x) {
                        $w->where(fn ($y) => $y->where('receiver_name', 'like', '%'.$x.'%')->orWhere('sender_name', 'like', '%'.$x.'%'));
                    }
                }
        }
    }

    protected static function chip(Builder $b, string $chip): void
    {
        $loaded = fn ($t) => $t->select(DB::raw(1))->from('tripinvoices')->whereColumn('tripinvoices.invoice_id', 'invoices.id')->where('tripinvoices.is_loaded', true);
        match ($chip) {
            'open' => $b->where(fn ($w) => $w->where('is_delivered', false)->orWhereNull('is_delivered')),
            'delivered' => $b->where('is_delivered', true),
            'priority' => $b->where('is_priority', true),
            'problem' => $b->where(fn ($w) => $w->where('is_resolved', false)->orWhereNull('is_resolved'))
                ->whereExists(fn ($t) => $t->select(DB::raw(1))->from('invoiceissues')->whereColumn('invoiceissues.invoice_id', 'invoices.id')),
            'warehouse' => $b->where('is_verified', true)->where(fn ($w) => $w->where('is_delivered', false)->orWhereNull('is_delivered'))->whereNotExists($loaded),
            'truck' => $b->where(fn ($w) => $w->where('is_delivered', false)->orWhereNull('is_delivered'))->whereExists($loaded),
            default => null,
        };
    }

    // ------------------------------------------------------------------ the rows of one page

    /**
     * Where each box is now, its problem, and its container (by batch when it has no link). One query each
     * for the whole page, not one per box.
     *
     * @param  Collection<int, Invoice>  $rows
     * @return array<int, array>
     */
    public static function cards(Collection $rows): array
    {
        if ($rows->isEmpty()) {
            return [];
        }
        $ids = $rows->pluck('id');
        $trips = Tripinvoice::with(['deliverylog:id,trip_number,taken_at', 'deliverer:id,first_name'])
            ->whereIn('invoice_id', $ids)->orderByDesc('id')->get()->unique('invoice_id')->keyBy('invoice_id');
        $issues = Invoiceissue::with('boxissue:id,issue_type')->whereIn('invoice_id', $ids)->get()->groupBy('invoice_id');
        $sections = \App\Models\Boxes\WhSection::whereIn('id', $rows->pluck('wh_section_id')->filter()->unique())->pluck('code', 'id');
        $byBatch = static::byBatch($rows->filter(fn ($r) => ! $r->container && $r->batchno)->pluck('batchno')->unique()->values());

        return $rows->mapWithKeys(function (Invoice $r) use ($trips, $issues, $sections, $byBatch) {
            $t = $trips[$r->id] ?? null;
            $delivered = (bool) ($r->is_delivered || $t?->is_delivered);
            $stage = match (true) {
                $delivered => 4,
                $t && $t->is_loaded && $t->deliverylog?->taken_at => 3,
                $t && $t->is_loaded => 2,
                (bool) $r->wh_section_id => 1,
                (bool) $r->is_verified => 0,
                default => -1,
            };
            $trip = $t?->deliverylog?->trip_number;
            $where = match ($stage) {
                4 => 'Delivered'.($t?->delivered_at ? ' '.$t->delivered_at->format('M j, g:i A') : '').($trip ? ' · Trip '.$trip : '').($t?->deliverer ? ' · '.$t->deliverer->first_name : ''),
                3 => 'Out for delivery · Trip '.$trip,
                2 => 'Loaded · Trip '.$trip,
                1 => 'In section '.($sections[$r->wh_section_id] ?? '—'),
                0 => 'Unloaded',
                default => $r->container ? 'In the container (not unloaded yet)' : 'Not unloaded yet',
            };
            $problems = ($issues[$r->id] ?? collect())->pluck('boxissue.issue_type')->filter()->unique()->values();
            $cont = $r->container?->container_no;
            $batch = $r->container?->batch_no ?: $r->batchno;

            return [$r->id => [
                'stage' => $stage, 'where' => $where,
                'problem' => $problems->isNotEmpty() && ! $r->is_resolved ? $problems->join(', ') : null,
                'resolved' => $problems->isNotEmpty() && $r->is_resolved,
                'container' => $cont ? trim($cont.($batch ? ' · '.$batch : '')) : (($b = $byBatch[$r->batchno] ?? null) ? $b.' · '.$r->batchno : ($batch ? '— · '.$batch : '—')),
                'byBatch' => ! $cont && isset($byBatch[$r->batchno]),
            ]];
        })->all();
    }

    /** batch => container number, only when exactly one container has that batch. */
    protected static function byBatch(Collection $batches): array
    {
        if ($batches->isEmpty()) {
            return [];
        }

        return Container::whereIn('batch_no', $batches)->get(['container_no', 'batch_no'])->groupBy('batch_no')
            ->filter(fn ($g) => $g->count() === 1)->map(fn ($g) => $g->first()->container_no)->all();
    }

    /** 0917 *** 4567 */
    public static function mask(?string $mobile): string
    {
        $d = preg_replace('/\D/', '', (string) $mobile);
        if (strlen($d) < 7) {
            return (string) $mobile;
        }

        return substr($d, 0, 4).' *** '.substr($d, -4);
    }
}
