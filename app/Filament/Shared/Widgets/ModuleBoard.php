<?php

namespace App\Filament\Shared\Widgets;

use App\Support\Boards\Board;
use App\Support\Boards\ContainerBoard;
use App\Support\Boards\IssueBoard;
use App\Support\Boards\VehicleBoard;
use Filament\Facades\Filament;
use Filament\Notifications\Notification;
use Filament\Widgets\Widget;
use Illuminate\Database\Eloquent\Model;
use Illuminate\Support\Facades\Auth;
use Livewire\Attributes\Locked;
use Livewire\Attributes\On;

/**
 * Cards, "Needs attention" and charts on top of the Containers, Vehicles and
 * Invoice Issue lists. The numbers come from App\Support\Boards\*.
 *
 *   ModuleBoard::make(['board' => 'containers', 'resource' => ContainerResource::class])
 */
class ModuleBoard extends Widget
{
    use \Livewire\WithFileUploads;

    protected string $view = 'filament.widgets.module-board';

    protected int|string|array $columnSpan = 'full';

    protected static bool $isLazy = false;

    /** containers, vehicles or issues */
    #[Locked]
    public string $board = 'containers';

    /** The list's resource, for links to each record. */
    #[Locked]
    public string $resource = '';

    // ------------------------------------------------------------------ Part 65 (board 103): holds

    /** all, hold or due */
    public string $chip = 'all';

    public bool $holdOpen = false;

    public string $holdCode = '';

    public ?int $holdType = null;

    public string $holdUntil = '';

    public bool $holdSet = true;

    public bool $holdTell = true;

    public string $holdNote = '';

    /** @var array<int, \Livewire\Features\SupportFileUploads\TemporaryUploadedFile> */
    public array $holdPhotos = [];

    public function makeBoard(): Board
    {
        $user = Auth::user();
        $warehouse = Filament::getCurrentPanel()?->getId() === 'warehouse' ? (int) $user->warehouse_id : null;

        return match ($this->board) {
            'containers' => new ContainerBoard($warehouse, $this->recordUrl(...)),
            'vehicles' => new VehicleBoard((int) $user->logistichub_id, $this->recordUrl(...)),
            'issues' => new IssueBoard($warehouse),
        };
    }

    public function recordUrl(Model $record): ?string
    {
        if (! $this->resource || ! class_exists($this->resource)) {
            return null;
        }

        foreach (['edit', 'view'] as $page) {
            if ($this->resource::hasPage($page)) {
                return $this->resource::getUrl($page, ['record' => $record]);
            }
        }

        return null;
    }

    /** "Mark resolved" on a slide in the Invoice Issue widget. */
    public function resolveIssue(int $issueId): void
    {
        $board = $this->makeBoard();

        if (! $board instanceof IssueBoard) {
            return;
        }

        $invoice = $board->resolve($issueId);

        if (! $invoice) {
            Notification::make()->title('That issue is already resolved')->warning()->send();

            return;
        }

        Notification::make()->title("{$invoice} marked resolved")->success()->send();
        $this->dispatch('issue-resolved'); // refresh the list under the widget
    }

    protected function isAdmin(): bool
    {
        return Filament::getCurrentPanel()?->getId() === 'admin';
    }

    public function pickChip(string $chip): void
    {
        $this->chip = in_array($chip, ['all', 'hold', 'due'], true) ? $chip : 'all';
    }

    /** Open the Put on hold form (from a card: that box). */
    public function openHold(?int $issueId = null): void
    {
        $this->holdOpen = true;
        if ($issueId && ($i = \App\Models\Invoiceissue::find($issueId))) {
            $this->holdCode = (string) $i->invoice;
        }
        $this->holdType ??= \App\Support\Boxes\Holds::types()->first()?->id;
    }

    public function closeHold(): void
    {
        $this->reset('holdOpen', 'holdCode', 'holdUntil', 'holdNote', 'holdPhotos');
    }

    public function putOnHold(): void
    {
        $this->validate([
            'holdCode' => 'required|string|max:60',
            'holdType' => 'required|integer',
            'holdUntil' => 'nullable|date|after_or_equal:today',
            'holdPhotos' => 'required|array|min:1|max:5',
            'holdPhotos.*' => 'image|max:5120',
        ], ['holdPhotos.required' => 'Add at least 1 photo.', 'holdPhotos.min' => 'Add at least 1 photo.']);

        $user = Auth::user();
        $box = \App\Models\Invoice::where('invoice', \App\Support\InvoiceLookup::normalize($this->holdCode))
            ->where(fn ($q) => $q->where('is_delivered', false)->orWhereNull('is_delivered'))
            ->when(! $this->isAdmin(), fn ($q) => $q->where('warehouse_id', $user->warehouse_id))
            ->latest('id')->first();
        if (! $box) {
            $this->addError('holdCode', 'No box with that number here (or it is delivered).');

            return;
        }
        $type = \App\Models\Boxissue::where('holds_box', true)->find($this->holdType);
        if (! $type) {
            $this->addError('holdType', 'Choose a type that holds the box.');

            return;
        }
        if ($type->asked_by === 'consolidator' && ! $this->isAdmin()) {
            $this->addError('holdType', 'Only the Admin puts a consolidator’s hold.');

            return;
        }
        $paths = collect($this->holdPhotos)->map(fn ($f) => $f->store('invoiceissue-attachments', 'public'))->filter()->values()->all();
        $made = \App\Support\Boxes\Holds::put($box, $type, $user, $this->holdUntil ?: null, trim($this->holdNote), $paths, $this->holdSet, $this->holdTell);

        Notification::make()->title('On hold: '.$made->count().' '.str('box')->plural($made->count()))->body($type->issue_type)->success()->send();
        $this->closeHold();
        $this->chip = 'hold';
        $this->dispatch('issue-resolved');
    }

    protected function holdIssue(int $issueId): ?\App\Models\Invoiceissue
    {
        $i = \App\Models\Invoiceissue::with('boxissue')->where('hold_status', 'on')->find($issueId);
        $board = $this->makeBoard();
        if (! $i || ! $board instanceof IssueBoard || ! $board->openIssues()->whereKey($i->id)->exists()) {
            return null;
        }
        if (! \App\Support\Boxes\Holds::canRelease($i, $this->isAdmin())) {
            Notification::make()->title('Only the Admin releases a consolidator’s hold')->warning()->send();

            return null;
        }

        return $i;
    }

    public function releaseHold(int $issueId, string $how = 'released'): void
    {
        if (($i = $this->holdIssue($issueId)) && \App\Support\Boxes\Holds::release($i, Auth::user(), $how === 'picked' ? 'picked' : 'released')) {
            Notification::make()->title($how === 'picked' ? $i->invoice.' picked up · out of the inventory' : $i->invoice.' released · goes on the next trip')->success()->send();
            $this->dispatch('issue-resolved');
        }
    }

    public function extendHold(int $issueId): void
    {
        if ($i = $this->holdIssue($issueId)) {
            $from = $i->hold_until && \Illuminate\Support\Carbon::parse($i->hold_until)->isFuture() ? \Illuminate\Support\Carbon::parse($i->hold_until) : today();
            \App\Support\Boxes\Holds::extend($i, Auth::user(), $from->addWeek()->toDateString());
            Notification::make()->title($i->invoice.' on hold until '.$from->format('M j'))->success()->send();
            $this->dispatch('issue-resolved');
        }
    }

    /** The Resolved switch in the list was changed: redraw so the slide appears or disappears. */
    #[On('issue-resolved')]
    public function refreshBoard(): void {}

    protected function getViewData(): array
    {
        $board = $this->makeBoard();

        return [
            'cards' => $board->cards(),
            'attention' => $board->attention(),
            'charts' => $board->charts(),
            'photos' => $board instanceof IssueBoard ? $board->photos($this->chip) : $board->photos(),
            'chips' => $board instanceof IssueBoard ? $board->chipCounts() : [],
            'holdTypes' => $board instanceof IssueBoard ? \App\Support\Boxes\Holds::types() : collect(),
            'isAdmin' => $this->isAdmin(),
            'photosTitle' => $board->photosTitle(),
            'openCount' => $board instanceof IssueBoard ? $board->openCount() : null,
        ];
    }
}
