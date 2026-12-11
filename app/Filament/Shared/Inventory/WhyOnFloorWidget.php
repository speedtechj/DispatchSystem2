<?php

namespace App\Filament\Shared\Inventory;

use App\Models\Boxes\FloorFix;
use App\Models\Invoice;
use App\Support\Boxes\BoxEvents;
use App\Support\Inventory\FloorFixes;
use App\Support\Inventory\FloorReasons;
use Filament\Facades\Filament;
use Filament\Notifications\Notification;
use Filament\Widgets\Widget;
use Illuminate\Support\Facades\Auth;

/**
 * Part 64 (board 102): Inventory › Why on floor, in Admin (every warehouse, with No warehouse) and in the
 * Warehouse panel (its own boxes). Groups by the likely reason, says what to do, and fixes with one click.
 */
class WhyOnFloorWidget extends Widget
{
    protected string $view = 'filament.inventory.why-on-floor';

    protected int|string|array $columnSpan = 'full';

    protected static bool $isLazy = false;

    public string $grp = '';

    public ?int $sel = null;

    public string $date = '';

    public ?int $toWh = null;

    /** box id => the line shown after a fix, until the page is opened again */
    public array $done = [];

    protected function admin(): bool
    {
        return Filament::getCurrentPanel()?->getId() === 'admin';
    }

    protected function wid(): ?int
    {
        return $this->admin() ? null : (Auth::user()?->warehouse_id ?: -1);
    }

    public function pickGroup(string $g): void
    {
        if (isset(FloorReasons::GROUPS[$g]) || $g === 'out') {
            $this->grp = $g;
            $this->sel = null;
        }
    }

    public function pick(int $id): void
    {
        $this->sel = $id;
    }

    /** One box. */
    public function fix(int $id, string $action): void
    {
        if (! $this->mine($id)) {
            return;
        }
        if ($action === 'warehouse' && ! $this->admin()) {
            return;
        }
        $text = FloorFixes::apply($id, $action, Auth::user(), ['grp' => $this->grp, 'date' => $this->date, 'warehouse_id' => $this->toWh]);
        if ($text === null) {
            Notification::make()->title($action === 'warehouse' ? 'Choose a warehouse first' : 'This does not fit the box now')->warning()->send();

            return;
        }
        $this->done[$id] = $text;
        $this->changed();
    }

    /** Every box shown in the group. */
    public function fixAll(string $action): void
    {
        if ($action === 'warehouse' && ! $this->admin()) {
            return;
        }
        $n = 0;
        foreach (FloorReasons::rows($this->wid(), $this->current(), 500)->pluck('id') as $id) {
            if ($text = FloorFixes::apply($id, $action, Auth::user(), ['grp' => $this->grp, 'date' => $this->date, 'warehouse_id' => $this->toWh])) {
                $this->done[$id] = $text;
                $n++;
            }
        }
        Notification::make()->title($n ? $n.' '.str('box')->plural($n).' · '.(FloorFixes::ACTIONS[$action] ?? $action) : 'Nothing changed')->{$n ? 'success' : 'warning'}()->send();
        $this->changed();
    }

    /** Part 81 (board 118 C): Loaded on a closed trip › It is here · Delivered (office) · Missing. */
    public function fixLoaded(int $id, string $action): void
    {
        if (! $this->mine($id) || ! in_array($action, ['here', 'delivered', 'missing'], true) || ($action === 'delivered' && ! $this->admin())) {
            return;
        }
        $text = $action === 'here'
            ? \App\Support\Trips\StaleTrips::hereFromLoaded($id, Auth::user())
            : FloorFixes::apply($id, $action, Auth::user(), ['grp' => 'loaded', 'date' => $this->date]);
        if ($text === null) {
            Notification::make()->title('This does not fit the box now')->warning()->send();

            return;
        }
        $this->done[$id] = $text;
        Notification::make()->title($text)->success()->send();
        $this->changed();
    }

    public function undo(int $fixId): void
    {
        $f = FloorFix::find($fixId);
        if ($f && $this->mine($f->invoice_id) && FloorFixes::undo($f, Auth::user())) {
            Notification::make()->title('Back in inventory: '.$f->code)->success()->send();
            $this->changed();
        }
    }

    protected function changed(): void
    {
        FloorReasons::flush();
        $this->dispatch('floor-fixed');
    }

    /** A box this panel may change: Admin every box, a warehouse its own. */
    protected function mine(int $id): bool
    {
        $wid = $this->wid();

        return $wid === null || Invoice::whereKey($id)->where('warehouse_id', $wid)->exists();
    }

    protected function current(): string
    {
        $counts = FloorReasons::counts($this->wid());
        if ($this->grp === 'out' || isset($counts[$this->grp])) {
            return $this->grp;
        }
        foreach ($counts as $g => $n) {
            if ($n > 0 && $g !== 'ok') {
                return $g;
            }
        }

        return array_key_first($counts) ?? 'ok';
    }

    protected function getViewData(): array
    {
        $wid = $this->wid();
        $counts = FloorReasons::counts($wid);
        $g = $this->current();
        $rows = $g === 'out' ? collect() : FloorReasons::rows($wid, $g);
        $sel = $g === 'out' ? null : ($rows->firstWhere('id', $this->sel) ?? $rows->first());
        $box = $sel ? Invoice::find($sel['id']) : null;
        $hist = $box ? BoxEvents::timeline($box)->reverse()->take(4)->values() : collect();

        return [
            'loadedRows' => \App\Support\Trips\StaleTrips::officeRows($wid, 30), 'loadedN' => \App\Support\Trips\StaleTrips::officeCount($wid), // Part 81
            'admin' => $this->admin(), 'counts' => $counts, 'total' => array_sum($counts), 'g' => $g,
            'info' => FloorReasons::GROUPS[$g] ?? null, 'rows' => $rows, 'shown' => $rows->count(), 'more' => max(0, ($counts[$g] ?? 0) - $rows->count()),
            'row' => $sel, 'hist' => $hist, 'outN' => FloorReasons::outCount($wid), 'outRows' => $g === 'out' ? FloorReasons::outRows($wid) : collect(),
            'warehouses' => $this->admin() ? FloorReasons::warehouses() : collect(),
            'issuesUrl' => rescue(fn () => ($this->admin() ? \App\Filament\Resources\Invoiceissues\InvoiceissueResource::class : \App\Filament\Warehouse\Resources\Invoiceissues\InvoiceissueResource::class)::getUrl(), null, false),
            'countsUrl' => rescue(fn () => ($this->admin() ? \App\Filament\Pages\SectionCounts::class : \App\Filament\Warehouse\Pages\SectionCounts::class)::getUrl(), null, false),
        ];
    }
}
