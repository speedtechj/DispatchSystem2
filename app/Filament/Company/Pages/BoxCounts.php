<?php

namespace App\Filament\Company\Pages;

use App\Models\Boxes\CountFlag;
use App\Models\Boxes\HubCount;
use App\Models\Logistichub;
use App\Support\Boxes\CountFlags;
use App\Support\Boxes\SectionCounts;
use App\Support\Hubs\HubCounts;
use BackedEnum;
use Filament\Notifications\Notification;
use Filament\Pages\Page;
use Filament\Support\Icons\Heroicon;
use Illuminate\Support\Facades\Auth;

/** Part 48b (board 89, C) · Box counts: the counts of the boxes this hub holds, what to fix, Excel. */
class BoxCounts extends Page
{
    protected string $view = 'filament.counts.box-counts';

    protected static string|BackedEnum|null $navigationIcon = Heroicon::OutlinedClipboardDocumentCheck;

    protected static ?string $navigationLabel = 'Box counts';

    protected static ?string $title = 'Box counts';

    protected static ?string $slug = 'box-counts';

    #[\Livewire\Attributes\Url]
    public ?int $sel = null;

    public static function canAccess(): bool
    {
        return HubCounts::ready() && CountFlags::ready() && (bool) Auth::user()?->logistichub_id;
    }

    public function pick(int $id): void
    {
        $this->sel = $id;
    }

    public function fix(int $flagId, string $action): void
    {
        $f = CountFlag::find($flagId);
        if (! $f || $f->count_type !== 'hub' || (int) $f->logistichub_id !== (int) Auth::user()?->logistichub_id || $action === 'again') {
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

    protected function getViewData(): array
    {
        $hub = Logistichub::find(Auth::user()?->logistichub_id);
        $mode = $hub?->count_mode ?? 'off';
        $kind = $hub ? HubCounts::kindFor($hub) : null;
        $counts = $hub ? HubCount::with('user:id,first_name,last_name')->where('logistichub_id', $hub->id)->latest('id')->limit(12)->get() : collect();
        $cur = ($this->sel ? $counts->firstWhere('id', $this->sel) : null) ?? $counts->first();
        $st = $hub ? HubCounts::status($hub) : ['state' => 'none'];
        $every = HubCounts::EVERY[$hub?->count_every ?? 'week'];
        $banner = match (true) {
            $kind === 'cutover' => ['Bilangan sa paglipat · lahat ng box', 'Isang beses, bago gamitin ang bagong system. Scan app › Count our boxes. Kasama ang tao ng office kung kailangan.', 'due'],
            $mode === 'scheduled' && $st['state'] === 'done' => ['Tapos ang bilangan ngayong '.$every[2].' ✓', 'Susunod: '.HubCounts::DAYS[$hub->count_day].', '.$st['due']?->format('M j').' · '.(HubCounts::SCOPES[(int) $hub->count_days] ?? 'Lahat ng box').'.', 'done'],
            $mode === 'scheduled' && $st['state'] === 'overdue' => ['Overdue ang bilangan · '.$st['overdueDays'].' araw', 'Scan app › Count our boxes. May abiso na sa admin.', 'overdue'],
            $mode === 'scheduled' => ['May bilangan ngayong '.$every[2].' · '.HubCounts::scope($hub, 'scheduled')->count().' box · '.HubCounts::DAYS[$hub->count_day].', '.$st['due']?->format('M j'),
                (HubCounts::SCOPES[(int) $hub->count_days] ?? 'Lahat ng box').'. Palugit: '.$hub->count_grace.' araw. Pagkatapos niyon, overdue at may abiso sa admin.', 'due'],
            $mode === 'optional' => ['Optional ang bilangan sa hub ninyo', 'Puwede kayong magbilang kahit kailan sa Scan app › Count our boxes. Patunay ninyo ito kapag may reklamo.', 'info'],
            default => ['Hindi naka-on ang bilangan sa hub ninyo', 'Kausapin ang admin kung gusto ninyong i-on. Walang magbabago sa delivery.', 'off'],
        };

        return [
            'hub' => $hub, 'on' => $kind !== null || $counts->isNotEmpty(), 'banner' => $banner,
            'counts' => $counts->map(fn (HubCount $c) => [
                'id' => $c->id, 'date' => $c->created_at->format('M j · g:i A'), 'kind' => HubCounts::scopeText($c), 'by' => trim(($c->user?->first_name ?? '').' '.($c->user?->last_name ?? '')),
                'live' => $c->finished_at === null, 'exp' => $c->finished_at ? $c->expected : HubCounts::result($c)['expected'], 'found' => $c->finished_at ? $c->found : HubCounts::result($c)['found'],
                'miss' => $c->finished_at ? $c->missing : '–',
                'open' => CountFlag::where('count_type', 'hub')->where('count_id', $c->id)->whereNull('resolved_at')->count(),
                'all' => CountFlag::where('count_type', 'hub')->where('count_id', $c->id)->count(),
            ]),
            'curId' => $cur?->id, 'flags' => $cur ? SectionCounts::flags($cur->id, 'hub') : collect(),
            'xls' => $cur ? route('counts.export', ['what' => 'hub', 'id' => $cur->id]) : null,
        ];
    }
}
