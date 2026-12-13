<?php

namespace App\Filament\Shared\Boxes;

use App\Models\Invoice;
use App\Models\Invoiceissue;
use App\Support\Boxes\BoxEvents;
use App\Support\Boxes\BoxFinder;
use App\Support\Boxes\BoxSets;
use App\Support\Photos\BoxAlbum;
use Filament\Facades\Filament;
use Filament\Resources\Pages\Page;
use Illuminate\Contracts\Support\Htmlable;
use Illuminate\Support\Facades\Auth;
use Livewire\Attributes\Url;

/**
 * Part 90 (board 125): Find box, new look. One search, chips, one clear row per box (where it is now,
 * container · batch, problem, priority), and a side panel with history, photos, the customer's other
 * boxes and the problem. The old table stays at "Old table".
 */
abstract class FindBoxPage extends Page
{
    protected string $view = 'filament.boxes.find-box';

    /** What is typed (not searched yet). */
    public string $q = '';

    /** Part 90d: what was searched, on Enter, the Search button, or a scanner (it sends Enter). */
    #[Url(as: 'q')]
    public string $searched = '';

    #[Url]
    public string $chip = 'all';

    public int $limit = BoxFinder::PAGE;

    public ?int $open = null;

    public function getTitle(): string|Htmlable
    {
        return 'Find box';
    }

    public function mount(): void
    {
        $this->q = $this->searched;
    }

    public function search(): void
    {
        $this->searched = trim($this->q);
        $this->limit = BoxFinder::PAGE;
        $this->open = null;
    }

    public function setChip(string $chip): void
    {
        $this->chip = array_key_exists($chip, BoxFinder::CHIPS) ? $chip : 'all';
        $this->limit = BoxFinder::PAGE;
    }

    public function more(): void
    {
        $this->limit = min($this->limit + BoxFinder::PAGE, 200);
    }

    public function openBox(int $id): void
    {
        $this->open = $this->open === $id ? null : $id;
    }

    public function togglePriority(int $id): void
    {
        $box = Invoice::find($id);
        if ($box) {
            $box->forceFill(['is_priority' => ! $box->is_priority])->save();
        }
    }

    /** The Box history page of this panel. */
    protected function historyUrl(Invoice $box): ?string
    {
        $class = match (Filament::getCurrentPanel()?->getId()) {
            'warehouse' => \App\Filament\Warehouse\Pages\BoxHistory::class,
            'company' => \App\Filament\Company\Pages\BoxHistory::class,
            default => \App\Filament\Pages\BoxHistory::class,
        };

        return BoxEvents::ready() ? $class::getUrl(['code' => $box->invoice, 'box' => $box->id]) : null;
    }

    /** The old table (kept, for the columns that are not here). */
    abstract protected function oldTableUrl(): ?string;

    protected function panel(): ?array
    {
        $box = $this->open ? Invoice::with(['container:id,container_no,batch_no', 'consolidator:id,code,company_name'])->find($this->open) : null;
        if (! $box) {
            return null;
        }
        $card = BoxFinder::cards(collect([$box]))[$box->id] ?? [];
        $events = BoxEvents::timeline($box)->sortByDesc('at')->take(6)->values();
        $photos = (new BoxAlbum(Auth::user()))->forInvoice($box->id)->take(9)->values();
        $others = BoxSets::members($box)->where('id', '!=', $box->id)->values();
        $issues = Invoiceissue::with('boxissue:id,issue_type')->where('invoice_id', $box->id)->get();

        return compact('box', 'card', 'events', 'photos', 'others', 'issues') + ['history' => $this->historyUrl($box)];
    }

    protected function getViewData(): array
    {
        $found = BoxFinder::search($this->searched, $this->chip, $this->limit);

        return [
            'rows' => $found['rows'], 'more' => $found['more'], 'cards' => BoxFinder::cards($found['rows']),
            'tooShort' => BoxFinder::tooShort($this->searched, $this->chip), 'chips' => BoxFinder::CHIPS,
            'panel' => $this->panel(), 'oldUrl' => $this->oldTableUrl(),
        ];
    }
}
