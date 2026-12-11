<x-filament-panels::page>
<div class="flex flex-col gap-5 text-[#0e2433] dark:text-white">
    <div class="grid gap-3 md:grid-cols-3">
        <span class="flex flex-col gap-2 rounded-xl bg-white p-4 ring-1 ring-slate-200 dark:bg-white/5 dark:ring-white/10"><b>Clear cache</b><small class="text-[12.5px] text-slate-500">Kapag hindi lumalabas ang bagong page o menu pagkatapos ng update.</small><button type="button" wire:click="clearCache" class="self-start rounded-lg bg-[#0e2433] px-3 py-1.5 text-[12.5px] font-bold text-white">I-clear</button></span>
        <span class="flex flex-col gap-2 rounded-xl bg-white p-4 ring-1 ring-slate-200 dark:bg-white/5 dark:ring-white/10"><b>Retry failed jobs</b><small class="text-[12.5px] text-slate-500">{{ $failed }} job ang bumagsak.</small><button type="button" wire:click="retryFailed" @disabled(! $failed) class="self-start rounded-lg bg-[#0e2433] px-3 py-1.5 text-[12.5px] font-bold text-white disabled:opacity-40">Retry</button></span>
        <span class="flex flex-col gap-2 rounded-xl bg-white p-4 ring-1 ring-slate-200 dark:bg-white/5 dark:ring-white/10"><b>Demo data</b><small class="text-[12.5px] text-slate-500">Sa Mac lang (local) at sa walang lamang database. Patay sa server.</small><button type="button" wire:click="demo" wire:confirm="Ilagay ang demo data?" @disabled(! $canDemo) class="self-start rounded-lg bg-[#0e2433] px-3 py-1.5 text-[12.5px] font-bold text-white disabled:opacity-40">Ilagay</button></span>
    </div>
    {{-- Part 81 (board 118 A3): Clean old trips: one button, no terminal --}}
    <div class="ds-cot">
        <div class="flex items-center justify-between gap-3"><b class="text-[18px]">Clean old trips</b><small class="text-slate-500">Last checked: {{ $staleChecked ?? 'never' }}</small></div>
        @if ($staleDone)
            <div class="ds-cot__ok"><b class="text-[15px]">✓ {{ $staleDone['total'] }} fixed</b><br><small>Backup: {{ $staleDone['file'] }} · by {{ $staleDone['by'] }} · {{ $staleDone['at'] }}</small></div>
            @if ($staleDone['office'] > 0)<small class="text-slate-500">{{ $staleDone['office'] }} left for the office: Inventory › Why on floor.</small>@endif
            <button type="button" wire:click="checkStale" class="ds-cot__btn" style="background:transparent;box-shadow:inset 0 0 0 1px rgb(127 140 150 / .4)">🔍 Check again</button>
        @elseif ($stale)
            <b class="text-[16px]">Found {{ $stale['fix'] }} to fix · {{ $stale['office'] }} for the office</b>
            @foreach (\App\Support\Trips\StaleTrips::GROUPS as $k => [$code, $label, $office])
                @isset($stale['groups'][$k])
                    <div class="ds-cot__grp"><span><b class="font-mono">{{ $code }}</b> · {{ $label }}</span><b @class(['is-office' => $office])>{{ $stale['groups'][$k]['n'] }}</b></div>
                @endisset
            @endforeach
            <small class="text-slate-500">@foreach ($stale['places'] as $p => $n){{ $p }} {{ $n }}@if (! $loop->last) · @endif @endforeach</small>
            <details><summary class="cursor-pointer font-bold text-[#2f6fb0]">See the list</summary>
                @foreach (\App\Support\Trips\StaleTrips::GROUPS as $k => [$code, $label])
                    @if (! empty($stale['groups'][$k]['items']))
                        <b class="mt-2 block">{{ $code }} · {{ $label }}</b>
                        @foreach ($stale['groups'][$k]['items'] as $line)<div class="font-mono">{{ $line }}</div>@endforeach
                        @if ($stale['groups'][$k]['n'] > count($stale['groups'][$k]['items']))<div>…and {{ $stale['groups'][$k]['n'] - count($stale['groups'][$k]['items']) }} more</div>@endif
                    @endif
                @endforeach
            </details>
            <div class="flex gap-2">
                <button type="button" wire:click="fixStale" wire:confirm="Fix {{ $stale['fix'] }} now? A backup is saved first. D and G are not touched." @disabled($stale['fix'] === 0) class="ds-cot__btn is-dark disabled:opacity-40">✓ Fix {{ $stale['fix'] }} now</button>
                <button type="button" wire:click="$set('stale', null)" class="ds-cot__btn" style="background:transparent;box-shadow:inset 0 0 0 1px rgb(127 140 150 / .4)">Cancel</button>
            </div>
            <small class="text-slate-500">A backup is saved before anything changes.</small>
        @else
            <small class="text-slate-500">Checks every warehouse. Nothing changes until you press Fix.</small>
            <button type="button" wire:click="checkStale" class="ds-cot__btn">🔍 Check old trips</button>
        @endif
    </div>

    <div class="flex flex-col gap-2">
        <b class="text-[15px]">Developer accounts (dito lang makikita, wala sa Admin › Users)</b>
        @foreach ($devs as $d)
            <div class="flex flex-wrap items-center gap-3 rounded-xl bg-white px-4 py-3 text-[13.5px] ring-1 ring-slate-200 dark:bg-white/5 dark:ring-white/10"><b>{{ $d->email }}</b><span class="text-slate-500">{{ $d->first_name }} · {{ $d->is_active ? 'active' : 'naka-off' }}</span></div>
        @endforeach
        <div class="rounded-xl bg-[#0b1620] px-4 py-3 font-mono text-[12.5px] text-slate-200">php artisan dev:grant email@… [--new | --revoke] · php artisan dev:reset-password email@…</div>
    </div>
</div>
</x-filament-panels::page>
