<?php

namespace App\Filament\Shared;

use App\Filament\Concerns\ScansInvoices;
use App\Models\Boxes\CountFlag;
use App\Models\Boxes\HubCountScan;
use App\Models\Logistichub;
use App\Models\User;
use App\Support\Boxes\CountFlags;
use App\Support\Hubs\HubCounts;
use Filament\Pages\Page;
use Illuminate\Support\Collection;
use Illuminate\Support\Facades\Auth;

/** Part 48b (board 89) · Scan app · Count our boxes: the partner hub scans the boxes it holds. */
class HubCountStation extends Page
{
    use ScansInvoices;

    protected string $view = 'filament.pages.scaninvoice';

    protected static bool $shouldRegisterNavigation = false;

    protected function selectionField(): ?string
    {
        return 'logistichub_id';
    }

    protected function selectionLabel(): string
    {
        return 'the count';
    }

    protected function hub(): ?Logistichub
    {
        $id = (int) ($this->data['logistichub_id'] ?? 0);

        return $id && $id === (int) Auth::user()?->logistichub_id ? Logistichub::find($id) : null;
    }

    protected function handleScan(string $code): void
    {
        $hub = $this->hub();
        if (! $hub) {
            $this->scanResult('danger', 'That is not your hub.');

            return;
        }
        $r = HubCounts::scan(HubCounts::open($hub, Auth::user()), $code, $this->pinInvoice);
        if ($r['status'] === 'which') {
            $this->askWhich($code, $r['boxes']);

            return;
        }
        $this->scanResult($r['status'], $r['message'], $r['invoice']);
    }

    public function progress(): array
    {
        $hub = $this->hub();
        if (! $hub) {
            return ['loaded' => 0, 'total' => 0];
        }
        $c = HubCounts::current($hub->id);
        if (! $c) {
            $kind = HubCounts::kindFor($hub) ?? 'optional';

            return ['loaded' => 0, 'total' => HubCounts::scope($hub, $kind)->count()];
        }
        $r = HubCounts::result($c);

        return ['loaded' => $r['found'], 'total' => max($r['expected'], $r['found'])];
    }

    /** Done screen: counted, missing, what goes to the office; and close the count. */
    public function countResult(): ?array
    {
        $hub = $this->hub();
        $c = $hub ? HubCounts::current($hub->id) : null;
        if (! $c) {
            return null;
        }
        $r = HubCounts::result($c);
        $needs = CountFlags::ready() ? CountFlag::where('count_type', 'hub')->where('count_id', $c->id)->where('kind', '!=', 'missing')->get()
            ->map(fn ($f) => ['code' => $f->code, 'kind' => CountFlags::label($f->kind, 'hub')])->all() : [];

        return $r + ['code' => $hub->hub_name, 'title' => HubCounts::scopeText($c), 'moved' => 0, 'needs' => $needs];
    }

    public function closeCount(): ?array
    {
        $hub = $this->hub();
        $c = $hub ? HubCounts::current($hub->id) : null;

        return $c ? HubCounts::finish($c) + ['moved' => 0] : null;
    }

    public function team(): array
    {
        $hub = $this->hub();
        $c = $hub ? HubCounts::current($hub->id) : null;
        if (! $c) {
            return [];
        }
        $counts = HubCountScan::where('hub_count_id', $c->id)->whereNotNull('user_id')->selectRaw('user_id, count(*) n')->groupBy('user_id')->pluck('n', 'user_id');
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
        $tile = HubCounts::tile(Auth::user());
        if (! $tile) {
            return collect();
        }

        return collect([[
            'id' => $tile['hub']->id, 'name' => match ($tile['kind']) {
                'cutover' => 'Bilangan sa paglipat · lahat ng box', 'scheduled' => 'Ngayong '.HubCounts::EVERY[$tile['hub']->count_every][2].' · '.($tile['hub']->count_days ? 'lumang box ('.$tile['hub']->count_days.' araw pataas)' : 'lahat ng box'),
                default => 'Lahat ng box na hawak ng hub',
            },
            'active' => ! $tile['finished'], 'sub' => $tile['expected'].' boxes',
        ]]);
    }
}
