<x-filament-panels::page>
<div class="flex flex-col gap-5 text-[#0e2433] dark:text-white">
    <div class="grid gap-3 md:grid-cols-3">
        @foreach ($tiles as $t)
            <span @class(['flex flex-col gap-0.5 rounded-xl px-4 py-3 ring-1', 'bg-[#fff1dc] ring-[#f0a93b]/50 dark:bg-[#f0a93b]/10' => $t['warn'], 'bg-white ring-slate-200 dark:bg-white/5 dark:ring-white/10' => ! $t['warn']])><small class="text-[12px] font-bold text-slate-500">{{ $t['t'] }}</small><b class="text-[18px]">{{ $t['v'] }}</b><small class="text-[12px] text-slate-500">{{ $t['d'] }}</small></span>
        @endforeach
    </div>
    <div class="flex flex-col gap-2">
        <b class="text-[15px]">Settings check · naka-set o kulang lang, hindi ipinapakita ang value</b>
        <div class="grid gap-2 md:grid-cols-3">
            @foreach ($settings as $e)
                <span class="flex items-center justify-between gap-3 rounded-lg bg-white px-3 py-2 text-[13px] ring-1 ring-slate-200 dark:bg-white/5 dark:ring-white/10"><span class="flex flex-col"><span class="font-mono">{{ $e['k'] }}</span><small class="text-[11.5px] text-slate-500">{{ $e['note'] }}</small></span><span class="flex shrink-0 items-center gap-2">@if ($e['k'] === 'Laravel cache' && ! $e['ok'])<button type="button" wire:click="turnOnCache" wire:loading.attr="disabled" wire:target="turnOnCache" class="rounded-md bg-[#0e2433] px-2.5 py-1 text-[12px] font-bold text-white disabled:opacity-50 dark:bg-white dark:text-[#0e2433]"><span wire:loading.remove wire:target="turnOnCache">⚡ Turn on cache</span><span wire:loading wire:target="turnOnCache">Turning on…</span></button>@endif<b @class(['text-[#17895e]' => $e['ok'], 'text-[#d64236]' => ! $e['ok']])>{{ $e['ok'] ? 'naka-set' : 'kulang' }}</b></span></span>
            @endforeach
        </div>
    </div>
    <div class="flex flex-col gap-2">
        <b class="text-[15px]">Mga huling error (storage/logs)</b>
        @forelse ($errors as $e)
            <span class="flex gap-3 rounded-lg bg-[#fde7e4]/60 px-3 py-2 font-mono text-[12.5px] dark:bg-[#d64236]/10"><b class="w-[130px] shrink-0">{{ $e['t'] }}</b><span class="break-all">{{ $e['m'] }}</span></span>
        @empty
            <span class="rounded-lg bg-[#17895e]/5 px-3 py-2 text-[13px] text-[#17895e]">Walang error sa log. ✓</span>
        @endforelse
    </div>
</div>
</x-filament-panels::page>
