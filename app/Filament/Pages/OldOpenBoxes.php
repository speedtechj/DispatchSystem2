<?php

namespace App\Filament\Pages;

use App\Models\AppSetting;
use App\Models\Invoice;
use App\Support\Boxes\OldBoxes;
use App\Support\Connectors\DeliveredGuard;
use Filament\Notifications\Notification;
use Filament\Pages\Page;
use Illuminate\Support\Facades\Auth;

/**
 * Part 161 (board 170): same number on two boxes. Old open boxes (delivered long ago, still open here) are closed
 * so they are never planned, scanned or sent again. The switches for the connector check and the Scan app live here.
 */
class OldOpenBoxes extends Page
{
    protected string $view = 'filament.boxes.old-open-boxes';

    protected static string|\BackedEnum|null $navigationIcon = 'heroicon-o-archive-box-x-mark';

    protected static ?string $navigationLabel = 'Old open boxes';

    protected static ?string $title = 'Old open boxes';

    protected static ?string $slug = 'old-open-boxes';

    protected static ?int $navigationSort = 62;

    public int $days = 120;

    public bool $auto = false;

    public string $guard = 'watch';

    public bool $strict = true;

    public string $since = '';

    public static function canAccess(): bool
    {
        return OldBoxes::ready() && (bool) Auth::user()?->hasRole('super_admin');
    }

    public function mount(): void
    {
        $this->days = OldBoxes::days();
        $this->auto = OldBoxes::auto();
        $this->guard = DeliveredGuard::mode();
        $this->strict = (bool) AppSetting::get('scan.same_number_strict', true);
        $this->since = (string) request()->query('since', '');
    }

    public function saveSettings(): void
    {
        AppSetting::put('boxes.old_days', max(30, min(720, $this->days)));
        AppSetting::put('boxes.old_auto', $this->auto);
        AppSetting::put('connectors.delivered_guard', in_array($this->guard, ['off', 'watch', 'on'], true) ? $this->guard : 'watch');
        AppSetting::put('scan.same_number_strict', $this->strict);
        Notification::make()->title('Saved')->success()->send();
    }

    public function closeOne(int $id): void
    {
        $n = OldBoxes::close([$id], Auth::user(), 'Closed by hand: old open box');
        Notification::make()->title($n ? 'Box closed' : 'Not closed: it is no longer an old open box')->{$n ? 'success' : 'warning'}()->send();
    }

    public function closeAll(): void
    {
        $n = OldBoxes::close(OldBoxes::query()->limit(5000)->pluck('invoices.id')->all(), Auth::user(), 'Closed by hand: old open box', false);
        Notification::make()->title($n.' old boxes closed')->success()->send();
    }

    public function closeOldOfImport(): void
    {
        $pairs = $this->since ? OldBoxes::sameNumberSince(\Illuminate\Support\Carbon::parse($this->since))['old'] : collect();
        $n = OldBoxes::close($pairs->map(fn ($p) => $p[1]->id)->unique()->values()->all(), Auth::user(), 'Closed at import: a new box has the same number');
        Notification::make()->title($n.' old boxes closed')->success()->send();
    }

    public function reopen(int $id): void
    {
        $i = Invoice::query()->find($id);
        $ok = $i && OldBoxes::reopen($i, Auth::user());
        Notification::make()->title($ok ? 'Box open again' : 'Not changed')->{$ok ? 'success' : 'warning'}()->send();
    }

    protected function getViewData(): array
    {
        $q = OldBoxes::query();
        $names = \App\Models\Consolidator::query()->pluck('company_name', 'code');
        $byWho = (clone $q)->toBase()->selectRaw('location_code, count(*) as n')->groupBy('location_code')->orderByDesc('n')->pluck('n', 'location_code');
        $pairs = $this->since ? OldBoxes::sameNumberSince(\Illuminate\Support\Carbon::parse($this->since)) : null;

        return [
            'total' => (int) $byWho->sum(),
            'byWho' => $byWho->map(fn ($n, $c) => ['name' => $names[$c] ?? $c, 'n' => (int) $n])->values()->all(),
            'rows' => (clone $q)->with('container:id,container_no')->orderBy('invoices.id')->limit(100)->get(['invoices.id', 'invoice', 'location_code', 'container_id', 'created_at']),
            'names' => $names,
            'pairs' => $pairs,
            'closed' => Invoice::query()->whereNotNull('closed_at')->latest('closed_at')->limit(30)->get(['id', 'invoice', 'location_code', 'closed_at', 'closed_note']),
            'guardInfo' => DeliveredGuard::summary(),
            'lastAuto' => is_string($a = AppSetting::get('boxes.old_last_auto')) ? json_decode($a, true) : null,
        ];
    }
}
