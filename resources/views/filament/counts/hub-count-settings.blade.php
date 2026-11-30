<x-filament-panels::page>
<div class="flex flex-col gap-5 text-[#0e2433] dark:text-white">
    <div class="flex flex-wrap items-center gap-4 rounded-2xl bg-white px-5 py-4 ring-1 ring-slate-200 dark:bg-white/5 dark:ring-white/10">
        <span class="flex min-w-0 flex-1 flex-col"><b class="text-[15.5px]">Bilangan sa paglipat (isang beses)</b><small class="text-[13px] text-slate-500">Lahat ng hub, lahat ng box, bago gamitin ang bagong system. Lalabas sa Scan app › Count our boxes hanggang matapos ng bawat hub.</small></span>
        <span class="text-[13px] font-semibold text-slate-500">{{ $cutDone->filter()->count() }} / {{ $hubs->count() }} tapos</span>
        <button type="button" wire:click="toggleCutover" @class(['h-10 rounded-xl px-4 text-[13.5px] font-extrabold', 'bg-[#f6be00] text-[#0e2433]' => $cutover, 'bg-[#f6f8fa] ring-1 ring-slate-200 dark:bg-white/5' => ! $cutover])>{{ $cutover ? 'Naka-on · i-off' : 'I-on' }}</button>
    </div>

    <div class="overflow-x-auto rounded-2xl bg-white ring-1 ring-slate-200 dark:bg-white/5 dark:ring-white/10">
        <div class="grid min-w-[1080px] grid-cols-[1fr_250px_150px_130px_190px_110px_90px] bg-[#f6f8fa] px-4 py-2.5 text-[12.5px] font-bold text-slate-500 dark:bg-white/5"><span>Hub</span><span>Bilangan</span><span>Gaano kadalas</span><span>Araw</span><span>Aling box</span><span>Palugit</span><span>Spot check</span></div>
        @foreach ($hubs as $id => $h)
            @php($v = $cfg[$id] ?? ['mode' => 'off'])
            <div wire:key="s-{{ $id }}" class="grid min-w-[1080px] grid-cols-[1fr_250px_150px_130px_190px_110px_90px] items-center gap-2 border-t border-slate-100 px-4 py-3 text-[14px] dark:border-white/10">
                <span class="flex flex-col"><b>{{ $h->hub_name }}</b><small class="text-[12px] text-slate-500">{{ $holding[$id] }} box hawak{{ $cutDone[$id] ? ' · ✓ paglipat' : '' }}</small></span>
                <span class="flex w-fit overflow-hidden rounded-xl ring-1 ring-slate-200 dark:ring-white/10">
                    @foreach (\App\Support\Hubs\HubCounts::MODES as $m => $label)
                        <button type="button" wire:click="setMode({{ $id }}, '{{ $m }}')" @class(['px-3 py-2 text-[12.5px] font-bold', 'bg-[#0e2433] text-white' => $v['mode'] === $m, 'bg-white dark:bg-white/5' => $v['mode'] !== $m])>{{ $label }}</button>
                    @endforeach
                </span>
                @if ($v['mode'] === 'scheduled')
                    <select wire:model="cfg.{{ $id }}.every" class="h-9 rounded-lg border-0 bg-[#f6f8fa] px-2 text-[13px] ring-1 ring-slate-200 dark:bg-white/5">@foreach (\App\Support\Hubs\HubCounts::EVERY as $k => $e)<option value="{{ $k }}">{{ $e[0] }}</option>@endforeach</select>
                    <select wire:model="cfg.{{ $id }}.day" class="h-9 rounded-lg border-0 bg-[#f6f8fa] px-2 text-[13px] ring-1 ring-slate-200 dark:bg-white/5">@foreach (\App\Support\Hubs\HubCounts::DAYS as $k => $d)<option value="{{ $k }}">{{ $d }}</option>@endforeach</select>
                    <select wire:model="cfg.{{ $id }}.days" class="h-9 rounded-lg border-0 bg-[#f6f8fa] px-2 text-[13px] ring-1 ring-slate-200 dark:bg-white/5">@foreach (\App\Support\Hubs\HubCounts::SCOPES as $k => $d)<option value="{{ $k }}">{{ $d }}</option>@endforeach</select>
                    <select wire:model="cfg.{{ $id }}.grace" class="h-9 rounded-lg border-0 bg-[#f6f8fa] px-2 text-[13px] ring-1 ring-slate-200 dark:bg-white/5">@foreach ([0, 1, 2, 3, 5, 7] as $g)<option value="{{ $g }}">{{ $g }} araw</option>@endforeach</select>
                    <input type="checkbox" wire:model="cfg.{{ $id }}.spot" aria-label="Spot check" class="size-5 rounded">
                @else
                    <span class="col-span-5 text-[13px] text-slate-500">{{ $v['mode'] === 'optional' ? 'Puwedeng magbilang kahit kailan. Walang schedule, walang overdue.' : 'Walang Count our boxes sa Scan app ng hub na ito.' }}</span>
                @endif
            </div>
        @endforeach
    </div>

    <div class="flex flex-wrap items-center gap-3">
        <small class="text-[13px] text-slate-500">Spot check: 10 random na box lang ang bibilangin bawat round. Hindi nito hinaharang ang delivery kahit overdue; abiso lang sa bell.</small>
        <span class="ml-auto flex gap-2">
            <a href="{{ $overviewUrl }}" class="rounded-xl bg-[#f6f8fa] px-4 py-2.5 text-[13.5px] font-bold ring-1 ring-slate-200 dark:bg-white/5">Tingnan ang Hub counts</a>
            <button type="button" wire:click="save" class="rounded-xl bg-[#0e2433] px-5 py-2.5 text-[13.5px] font-extrabold text-white">Save</button>
        </span>
    </div>
</div>
</x-filament-panels::page>
