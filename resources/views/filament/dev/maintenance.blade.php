<x-filament-panels::page>
<div class="flex flex-col gap-5 text-[#0e2433] dark:text-white">
    <div class="grid gap-3 md:grid-cols-3">
        <span class="flex flex-col gap-2 rounded-xl bg-white p-4 ring-1 ring-slate-200 dark:bg-white/5 dark:ring-white/10"><b>Clear cache</b><small class="text-[12.5px] text-slate-500">Kapag hindi lumalabas ang bagong page o menu pagkatapos ng update.</small><button type="button" wire:click="clearCache" class="self-start rounded-lg bg-[#0e2433] px-3 py-1.5 text-[12.5px] font-bold text-white">I-clear</button></span>
        <span class="flex flex-col gap-2 rounded-xl bg-white p-4 ring-1 ring-slate-200 dark:bg-white/5 dark:ring-white/10"><b>Retry failed jobs</b><small class="text-[12.5px] text-slate-500">{{ $failed }} job ang bumagsak.</small><button type="button" wire:click="retryFailed" @disabled(! $failed) class="self-start rounded-lg bg-[#0e2433] px-3 py-1.5 text-[12.5px] font-bold text-white disabled:opacity-40">Retry</button></span>
        <span class="flex flex-col gap-2 rounded-xl bg-white p-4 ring-1 ring-slate-200 dark:bg-white/5 dark:ring-white/10"><b>Demo data</b><small class="text-[12.5px] text-slate-500">Sa Mac lang (local) at sa walang lamang database. Patay sa server.</small><button type="button" wire:click="demo" wire:confirm="Ilagay ang demo data?" @disabled(! $canDemo) class="self-start rounded-lg bg-[#0e2433] px-3 py-1.5 text-[12.5px] font-bold text-white disabled:opacity-40">Ilagay</button></span>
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
