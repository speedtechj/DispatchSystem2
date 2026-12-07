<?php

namespace App\Filament\Shared\Boxes;

use App\Models\Boxes\BoxLabelCheck;
use App\Models\BoxPhoto;
use App\Support\Boxes\LabelChecks;
use Filament\Facades\Filament;
use Filament\Notifications\Notification;
use Filament\Pages\Page;
use Illuminate\Support\Facades\Auth;
use Livewire\Attributes\Url;

/**
 * Part 61: "Box says different" at unload. The office sees what the system says and what the box says,
 * and with one click uses the box's address (the boxes go to their right section) or keeps the system's.
 */
class LabelChecksPage extends Page
{
    protected string $view = 'filament.boxes.label-checks';

    protected static ?string $slug = 'box-labels-to-check';

    protected static string|\BackedEnum|null $navigationIcon = 'heroicon-o-tag';

    protected static ?string $title = 'Box labels to check';

    #[Url]
    public string $show = 'open';

    public static function canAccess(): bool
    {
        return LabelChecks::ready() && Auth::check();
    }

    public static function getNavigationBadge(): ?string
    {
        if (! LabelChecks::ready()) {
            return null;
        }
        $n = static::scoped()->where('status', 'open')->count();

        return $n ? (string) $n : null;
    }

    public function getSubheading(): ?string
    {
        return 'At unload the crew pressed "Box says different": the label on the box does not match the system. The boxes wait in Check address.';
    }

    protected static function scoped()
    {
        $u = Auth::user();
        $admin = (Filament::getCurrentPanel()?->getId() ?? 'admin') === 'admin';

        return BoxLabelCheck::query()->when(! $admin, fn ($q) => $q->where('warehouse_id', (int) $u?->warehouse_id));
    }

    public function setShow(string $s): void
    {
        $this->show = in_array($s, ['open', 'done'], true) ? $s : 'open';
    }

    public function useBox(int $id): void
    {
        $c = static::scoped()->where('status', 'open')->find($id);
        if (! $c) {
            return;
        }
        $n = LabelChecks::useBox($c, Auth::user());
        Notification::make()->title($c->invoice.': changed to what the box says')->body($n.' '.str('box')->plural($n).' moved to their section.')->success()->send();
    }

    public function keep(int $id): void
    {
        $c = static::scoped()->where('status', 'open')->find($id);
        if (! $c) {
            return;
        }
        $n = LabelChecks::keepSystem($c, Auth::user());
        Notification::make()->title($c->invoice.': kept the system address')->body($n.' '.str('box')->plural($n).' back in their section.')->success()->send();
    }

    protected function getViewData(): array
    {
        $rows = static::scoped()->with(['user:id,first_name,last_name', 'doneBy:id,first_name,last_name'])
            ->when($this->show === 'open', fn ($q) => $q->where('status', 'open'), fn ($q) => $q->where('status', '!=', 'open'))
            ->latest('id')->limit(200)->get();
        $photos = BoxPhoto::whereIn('invoice_id', $rows->pluck('invoice_id'))->where('step', 'unload')->latest('id')->get()->groupBy('invoice_id');
        $history = collect(Filament::getCurrentPanel()?->getPages() ?? [])->first(fn ($p) => is_subclass_of($p, BoxHistoryPage::class));

        return [
            'rows' => $rows,
            'photos' => $photos,
            'historyUrl' => fn (string $code) => $history ? $history::getUrl(['code' => $code]) : null,
            'openCount' => static::scoped()->where('status', 'open')->count(),
        ];
    }
}
