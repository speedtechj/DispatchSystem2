<?php

namespace App\Filament\Shared\Counts;

use App\Http\Controllers\CountExportController;
use App\Models\Boxes\CountFlag;
use App\Models\Boxes\WhCount;
use App\Models\Invoice;
use App\Models\Warehouse;
use App\Support\Boxes\CountFlags;
use App\Support\Boxes\SectionCount;
use App\Support\Boxes\SectionCounts;
use App\Support\Boxes\Sections;
use BackedEnum;
use Filament\Notifications\Notification;
use Filament\Pages\Page;
use Filament\Support\Icons\Heroicon;
use Illuminate\Support\Carbon;
use Illuminate\Support\Facades\Auth;
use Livewire\Attributes\Url;

/**
 * Part 48 (board 88) · Section counts: each count (who, when, what it found), Needs office with one button
 * per box, Found / Moved / Missing, the boxes not counted anywhere since a date, and Excel.
 * Warehouse: its own warehouse. Admin: any warehouse.
 */
abstract class SectionCountsPage extends Page
{
    protected string $view = 'filament.counts.section-counts';

    protected static string|BackedEnum|null $navigationIcon = Heroicon::OutlinedClipboardDocumentCheck;

    protected static ?string $navigationLabel = 'Section counts';

    protected static ?string $title = 'Section counts';

    protected static ?string $slug = 'section-counts';

    #[Url]
    public string $date = '';

    #[Url]
    public ?int $warehouse = null;

    #[Url]
    public string $show = 'counts';

    #[Url]
    public ?int $sel = null;

    public string $tab = 'need';

    #[Url]
    public string $since = '';

    public ?int $foundSection = null;

    public static function canAccess(): bool
    {
        return SectionCount::ready() && CountFlags::ready() && (CountExportController::isOffice(Auth::user()) || (bool) Auth::user()?->warehouse_id);
    }

    public function mount(): void
    {
        $this->date = preg_match('/^\d{4}-\d{2}-\d{2}$/', $this->date) ? $this->date : today()->toDateString();
        $this->since = preg_match('/^\d{4}-\d{2}-\d{2}$/', $this->since) ? $this->since : (string) (WhCount::min('created_at') ? Carbon::parse(WhCount::min('created_at'))->toDateString() : today()->toDateString());
        if (! CountExportController::isOffice(Auth::user()) || ! $this->warehouse) {
            $this->warehouse = Auth::user()?->warehouse_id ?: Warehouse::query()->orderBy('id')->value('id');
        }
    }

    protected function wh(): ?int
    {
        return CountExportController::isOffice(Auth::user()) ? $this->warehouse : Auth::user()?->warehouse_id;
    }

    public function pick(int $id): void
    {
        $this->sel = $id;
        $this->tab = 'need';
    }

    public function fix(int $flagId, string $action): void
    {
        $f = CountFlag::find($flagId);
        if (! $f || ! $this->mine($f)) {
            return;
        }
        if ($action === 'see') {
            $this->redirect(static::findUrl($f->code));

            return;
        }
        try {
            $text = CountFlags::resolve($f, $action, Auth::user());
        } catch (\Throwable $e) {
            Notification::make()->title($e->getMessage())->danger()->send();

            return;
        }
        $text ? Notification::make()->title($f->code.': '.$text)->success()->send()
            : Notification::make()->title($f->code.': walang nagawa. Nagbago na ba ang box?')->warning()->send();
    }

    /** From the “not counted anywhere” list: found it (put it in a section) or a Missing box issue. */
    public function fixNowhere(int $invoiceId, string $action): void
    {
        $wh = $this->wh();
        $box = Invoice::find($invoiceId);
        if (! $box || ! $wh || (int) $box->warehouse_id !== (int) $wh || ! in_array($action, ['found', 'issue'], true)) {
            return;
        }
        if ($action === 'found' && ! Sections::of($wh)->firstWhere('id', $this->foundSection)) {
            Notification::make()->title('Pumili muna ng section sa itaas ng listahan.')->warning()->send();

            return;
        }
        $f = CountFlags::flag('nowhere', null, $box, $box->invoice, 'nowhere', 'Hindi na-scan sa kahit anong count mula '.Carbon::parse($this->since)->format('M j').'.', ['warehouse_id' => $wh]);
        $text = $f ? CountFlags::resolve($f, $action, Auth::user(), $this->foundSection) : null;
        $text ? Notification::make()->title($box->invoice.': '.$text)->success()->send() : null;
    }

    /** Find a box, searched for this number (Admin or Warehouse). */
    abstract protected static function findUrl(string $code): string;

    protected function mine(CountFlag $f): bool
    {
        return CountExportController::isOffice(Auth::user()) || (int) $f->warehouse_id === (int) Auth::user()?->warehouse_id;
    }

    protected function getViewData(): array
    {
        $wh = $this->wh();
        $date = Carbon::parse($this->date);
        $since = Carbon::parse($this->since);
        $rows = $wh ? SectionCounts::day($wh, $date) : collect();
        $cur = $this->sel ? WhCount::with('section')->find($this->sel) : null;
        if (! $cur || ! $rows->firstWhere('id', $cur->id)) {
            $cur = $rows->isNotEmpty() ? WhCount::with('section')->find($rows->first()['id']) : null;
        }
        $flags = $cur ? SectionCounts::flags($cur->id) : collect();
        $nowhereQ = $wh ? SectionCounts::nowhere($wh, $since) : null;
        $nowhereN = $nowhereQ ? (clone $nowhereQ)->count() : 0;
        $secs = $wh ? SectionCounts::sectionsDone($wh, $since) : collect();
        $isOffice = CountExportController::isOffice(Auth::user());

        return [
            'isOffice' => $isOffice, 'warehouses' => $isOffice ? Warehouse::orderBy('name')->pluck('name', 'id') : collect(),
            'rows' => $rows, 'cur' => $cur ? SectionCounts::row($cur) : null, 'curId' => $cur?->id,
            'need' => $flags->where('kind', '!=', 'missing')->values(), 'missing' => $flags->where('kind', 'missing')->values(),
            'found' => $cur && $this->tab === 'found' ? SectionCounts::scanned($cur) : collect(),
            'moved' => $cur && $this->tab === 'moved' ? SectionCounts::scanned($cur, true) : collect(),
            'kpi' => [
                'counts' => $rows->count(), 'done' => $rows->where('live', false)->count(), 'live' => $rows->where('live', true)->count(),
                'found' => $rows->sum('found'), 'moved' => $rows->sum('moved'), 'missing' => $rows->sum(fn ($r) => is_numeric($r['missing']) ? $r['missing'] : 0),
                'open' => $rows->sum('needOpen'),
            ],
            'nowhereN' => $nowhereN, 'secs' => $secs, 'left' => $secs->where('done', false)->pluck('code'),
            'nowhere' => $this->show === 'nowhere' && $nowhereQ ? (clone $nowhereQ)->with('container:id,container_no', 'whSection:id,code')->orderBy('invoice')->limit(100)->get() : collect(),
            'sections' => $wh ? Sections::of($wh) : collect(),
            'xls' => [
                'day' => route('counts.export', ['what' => 'day', 'warehouse' => $wh, 'date' => $this->date]),
                'count' => $cur ? route('counts.export', ['what' => 'count', 'id' => $cur->id]) : null,
                'nowhere' => route('counts.export', ['what' => 'nowhere', 'warehouse' => $wh, 'date' => $this->since]),
            ],
        ];
    }
}
