<?php

namespace App\Filament\Shared;

use App\Filament\Concerns\ScansInvoices;
use App\Models\Boxes\WhCountScan;
use App\Models\Boxes\WhSection;
use App\Models\User;
use App\Support\Boxes\SectionCount;
use App\Support\Boxes\Sections;
use Filament\Pages\Page;
use Illuminate\Support\Collection;
use Illuminate\Support\Facades\Auth;

/** Scan app · Count a section: scan the boxes on it; boxes from elsewhere are moved here. */
class SectionCountStation extends Page
{
    use ScansInvoices;

    protected string $view = 'filament.pages.scaninvoice';

    protected static bool $shouldRegisterNavigation = false;

    public ?array $route = null;

    protected function selectionField(): ?string
    {
        return 'wh_section_id';
    }

    protected function selectionLabel(): string
    {
        return 'a section';
    }

    protected function section(): ?WhSection
    {
        return Sections::of(Auth::user()?->warehouse_id)->firstWhere('id', (int) ($this->data['wh_section_id'] ?? 0));
    }

    protected function handleScan(string $code): void
    {
        $s = $this->section();
        if (! $s) {
            $this->scanResult('danger', 'That section is not in your warehouse.');

            return;
        }
        if (str_starts_with($code, 'SEC-')) {
            $this->scanResult('warning', 'That is a section label. Scan the boxes on this section.');

            return;
        }
        $r = SectionCount::scan(SectionCount::open($s), $code, Auth::user()?->warehouse_id, $this->pinInvoice);
        if ($r['status'] === 'which') {
            $this->askWhich($code, $r['boxes']);

            return;
        }
        $this->route = Sections::tile($s);
        $this->scanResult($r['status'], $r['message'], $r['invoice']);
    }

    public function progress(): array
    {
        $s = $this->section();
        if (! $s) {
            return ['loaded' => 0, 'total' => 0];
        }
        $c = SectionCount::current($s);
        if (! $c) {
            return ['loaded' => 0, 'total' => SectionCount::expected($s)->count()];
        }
        $r = SectionCount::result($c);

        return ['loaded' => $r['found'], 'total' => max($r['expected'], $r['found'])];
    }

    /**
     * Part 164 (board 173): the boxes the system says are on this section and not scanned yet in the open count.
     *
     * @return array{n: int, rows: Collection}|null
     */
    public function leftBoxes(bool $rows = false, string $q = ''): ?array
    {
        $s = $this->section();
        if (! $s) {
            return null;
        }
        $c = SectionCount::current($s);
        $scanned = $c ? WhCountScan::where('wh_count_id', $c->id)->pluck('invoice_id')->all() : [];
        $left = SectionCount::expected($s)->whereNotIn('invoices.id', $scanned ?: [0]);
        $n = (clone $left)->count();

        return ['n' => $n, 'rows' => $rows ? $left->when(trim($q) !== '', fn ($w) => $w->where('invoices.invoice', 'like', trim($q).'%'))
            ->with('consolidator:id,code,company_name')->orderBy('invoices.invoice')->limit(100)
            ->get(['invoices.id', 'invoices.invoice', 'invoices.location_code', 'invoices.receiver_city']) : collect()];
    }

    /** Done screen: what is missing, and close the count. */
    public function countResult(): ?array
    {
        $s = $this->section();

        $c = $s ? SectionCount::current($s) : null;

        if (! $c) {
            return null;
        }
        // part 48 (board 88): what was saved for the office while counting
        $needs = \App\Support\Boxes\CountFlags::ready() ? \App\Models\Boxes\CountFlag::where('count_type', 'section')->where('count_id', $c->id)->where('kind', '!=', 'missing')->get()
            ->map(fn ($f) => ['code' => $f->code, 'kind' => \App\Support\Boxes\CountFlags::label($f->kind)])->all() : [];

        return SectionCount::result($c) + ['code' => $s->code, 'needs' => $needs];
    }

    public function closeCount(): ?array
    {
        $s = $this->section();

        $c = $s ? SectionCount::current($s) : null;

        return $c ? SectionCount::finish($c) : null;
    }

    public function team(): array
    {
        $s = $this->section();
        if (! $s) {
            return [];
        }
        $c = SectionCount::current($s);
        if (! $c) {
            return [];
        }
        $counts = WhCountScan::where('wh_count_id', $c->id)->whereNotNull('user_id')->selectRaw('user_id, count(*) n')->groupBy('user_id')->pluck('n', 'user_id');
        $names = User::whereIn('id', $counts->keys())->pluck('first_name', 'id');

        return $counts->sortDesc()->map(fn ($n, $uid) => ['name' => (int) $uid === Auth::id() ? 'You' : ($names[$uid] ?? '?'), 'n' => (int) $n, 'me' => (int) $uid === Auth::id()])->values()->all();
    }

    public function household(): array
    {
        return [];
    }

    public function photoStep(): ?string
    {
        return null;
    }

    public function photoContext(): array
    {
        return [];
    }

    public function appChoices(): Collection
    {
        $secs = Sections::of(Auth::user()?->warehouse_id);
        $n = SectionCount::expectedCounts($secs->pluck('id')->all()); // Part 130: one question for all

        return $secs->map(fn (WhSection $s) => [
            'id' => $s->id, 'name' => 'Section '.$s->code.' · '.$s->name, 'active' => true,
            'sub' => ($n[$s->id] ?? 0).' boxes here',
        ])->values();
    }

    /** Part 130 (speed): progress of every section of the list together; only an open count asks more. */
    public function progressMany(array $ids): array
    {
        if (! $ids) {
            return [];
        }
        $n = SectionCount::expectedCounts($ids);
        $open = \App\Models\Boxes\WhCount::query()->whereIn('wh_section_id', $ids)->whereNull('finished_at')->pluck('wh_section_id')->unique()->all();
        $out = [];
        foreach ($ids as $id) {
            $out[(int) $id] = ['loaded' => 0, 'total' => $n[$id] ?? 0];
        }
        foreach ($open as $sid) {
            if (($s = WhSection::find($sid)) && ($c = SectionCount::current($s))) {
                $r = SectionCount::result($c);
                $out[(int) $sid] = ['loaded' => $r['found'], 'total' => max($r['expected'], $r['found'])];
            }
        }

        return $out;
    }
}
