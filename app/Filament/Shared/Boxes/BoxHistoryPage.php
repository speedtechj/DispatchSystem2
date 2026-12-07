<?php

namespace App\Filament\Shared\Boxes;

use App\Models\BoxPhoto;
use App\Models\Invoice;
use App\Support\Boxes\BoxEvents;
use App\Support\InvoiceLookup;
use Filament\Facades\Filament;
use Filament\Pages\Page;
use Illuminate\Support\Collection;
use Illuminate\Support\Facades\Auth;
use Livewire\Attributes\Url;

/**
 * Part 60: Box history (audit trail). Type or scan a box: every step, who, when, where, on which phone, with photos.
 * Admin: every box. Warehouse: boxes of its warehouse. Company: boxes of its hub. Not in the Scan app.
 */
class BoxHistoryPage extends Page
{
    protected string $view = 'filament.boxes.history';

    protected static ?string $slug = 'box-history';

    protected static string|\BackedEnum|null $navigationIcon = 'heroicon-o-clock';

    protected static ?string $title = 'Box history';

    protected static ?string $navigationLabel = 'Box history';

    #[Url]
    public string $code = '';

    #[Url(as: 'box')]
    public ?int $boxId = null;

    public string $search = '';

    public string $filter = 'all';

    public ?int $sel = null;

    public static function canAccess(): bool
    {
        return BoxEvents::ready() && Auth::check();
    }

    public function mount(): void
    {
        $this->search = $this->code;
    }

    public function getSubheading(): ?string
    {
        return 'Type or scan a box number: every scan and office step, who did it, when, where, and the photos. Kept for 1 year.';
    }

    public static function panelId(): string
    {
        return Filament::getCurrentPanel()?->getId() ?? 'admin';
    }

    public function find(): void
    {
        $this->code = InvoiceLookup::normalize($this->search);
        $this->search = $this->code;
        $this->boxId = null;
        $this->sel = null;
        $this->filter = 'all';
    }

    /** Called by the scanner box (camera or typed). */
    public function scanCode(string $code): void
    {
        $this->search = $code;
        $this->find();
    }

    public function pickBox(int $id): void
    {
        $this->boxId = $id;
        $this->sel = null;
    }

    public function setFilter(string $f): void
    {
        $this->filter = in_array($f, ['all', 'scan', 'office', 'problem', 'photo'], true) ? $f : 'all';
    }

    public function select(?int $i): void
    {
        $this->sel = $i;
    }

    /** Boxes with this number that this user may see (a customer's 3 boxes can share one number). */
    protected function boxes(): Collection
    {
        if ($this->code === '') {
            return collect();
        }
        $u = Auth::user();

        return Invoice::with('container:id,container_no')->where('invoice', $this->code)->orderBy('id')->limit(30)->get()
            ->filter(fn (Invoice $b) => BoxEvents::canSee($u, $b, static::panelId()))->values();
    }

    public static function keep(array $e, string $f): bool
    {
        return match ($f) {
            'scan' => in_array($e['step'], BoxEvents::SCAN_STEPS, true),
            'office' => ! in_array($e['step'], BoxEvents::SCAN_STEPS, true) && ! in_array($e['step'], ['photo', 'deliver', 'fail'], true),
            'problem' => in_array($e['result'], ['warn', 'bad'], true) || in_array($e['step'], ['fail', 'undo', 'issue', 'label'], true),
            'photo' => $e['step'] === 'photo' || ! empty($e['meta']['photos']),
            default => true,
        };
    }

    protected function getViewData(): array
    {
        $boxes = $this->boxes();
        $box = $boxes->firstWhere('id', $this->boxId) ?? $boxes->first();
        $events = $box ? BoxEvents::timeline($box) : collect();
        $shown = $events->map(fn ($e, $i) => $e + ['i' => $i])->filter(fn ($e) => static::keep($e, $this->filter))->values();
        $sel = $this->sel !== null ? $events->get($this->sel) : null;
        $photo = $sel && ! empty($sel['meta']['photo']) ? BoxPhoto::find($sel['meta']['photo']) : null;

        $legs = [];
        if ($box) {
            $has = fn (array $steps) => $events->first(fn ($e) => in_array($e['step'], $steps, true));
            foreach ([
                ['Warehouse', ['unload', 'count', 'pick', 'sort', 'load', 'arrived']],
                ['Sea', ['sea', 'port_check']],
                ['Partner hub', ['hub_receive', 'hub_load', 'hub_count']],
                ['Delivery', ['deliver', 'fail']],
            ] as [$name, $steps]) {
                if ($e = $has($steps)) {
                    $n = $events->filter(fn ($x) => in_array($x['step'], $steps, true));
                    $legs[] = ['t' => $name, 'd' => $e['at']?->format('M j').' · '.$n->count().' '.str('event')->plural($n->count()), 'done' => $name !== 'Delivery' || $events->contains('step', 'deliver')];
                }
            }
        }
        $delivered = $box ? $events->where('step', 'deliver')->last() : null;

        return [
            'boxes' => $boxes,
            'box' => $box,
            'events' => $events,
            'shown' => $shown,
            'selEv' => $sel,
            'photo' => $photo,
            'legs' => $legs,
            'delivered' => $delivered,
            'people' => $events->pluck('who')->filter(fn ($w) => $w && $w !== 'System' && $w !== '—')->unique()->count(),
            'photos' => $events->where('step', 'photo')->count(),
            'steps' => BoxEvents::STEPS,
            'panel' => static::panelId(),
            'scope' => match (static::panelId()) {
                'warehouse' => 'Boxes of your warehouse, with their whole trip (also after they left).',
                'company' => 'Boxes that came to your hub, with their whole trip.',
                default => 'Every box, every warehouse and hub.',
            },
        ];
    }
}
