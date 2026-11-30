<x-filament-panels::page>
<div class="flex flex-col gap-5 text-[#0e2433] dark:text-white">
    <div class="flex flex-wrap items-center gap-3">
        <small class="text-[13.5px] text-slate-500">Bilangan ng box sa bawat partner hub at company hub. Optional sa bawat hub; hindi nito hinaharang ang delivery.</small>
        <span class="ml-auto flex gap-2">
            <a href="{{ $settingsUrl }}" class="rounded-xl bg-[#f6f8fa] px-4 py-2.5 text-[13.5px] font-bold ring-1 ring-slate-200 dark:bg-white/5">⚙ Settings</a>
            <a href="{{ $xls }}" class="rounded-xl bg-[#17895e] px-4 py-2.5 text-[13.5px] font-extrabold text-white">⬇ Excel · lahat ng hub</a>
        </span>
    </div>

    @if ($cutover)
        <div class="flex items-center gap-4 rounded-2xl bg-[#fff6d6] px-5 py-3.5 ring-1 ring-[#f6be00]">
            <span class="grid size-10 shrink-0 place-items-center rounded-full bg-[#f6be00] text-[18px] font-black">!</span>
            <span class="flex flex-col"><b class="text-[15px]">Bilangan sa paglipat · {{ $kpi['cut'] }} sa {{ $kpi['all'] }} hub ang tapos</b><small class="text-[13px] text-[#6b5200]">Isang beses lang, lahat ng box. Kasali ang lahat ng hub, kahit Off ang setting nila.</small></span>
        </div>
    @endif

    <div class="grid grid-cols-2 gap-3 md:grid-cols-5">
        @foreach ([
            ['Kasali', $kpi['on'].' / '.$kpi['all'], $kpi['sched'].' scheduled · '.$kpi['opt'].' optional', ''],
            ['Tapos ngayong round', $kpi['done'], 'scheduled hubs', 'text-[#17895e]'],
            ['Overdue', $kpi['overdue'], 'may abiso sa bell', $kpi['overdue'] ? 'text-[#d64236]' : ''],
            ['Missing · huling count', $kpi['missing'], 'sa lahat ng hub', $kpi['missing'] ? 'text-[#d64236]' : ''],
            ['Needs office · bukas', $kpi['open'], 'kailangang ayusin', $kpi['open'] ? 'text-[#b97412]' : 'text-[#17895e]'],
        ] as [$t, $n, $d, $cls])
            <span class="flex flex-col gap-0.5 rounded-2xl bg-white px-4 py-3 ring-1 ring-slate-200 dark:bg-white/5 dark:ring-white/10"><small class="text-[12.5px] font-bold text-slate-500">{{ $t }}</small><b class="text-[26px] tabular-nums {{ $cls }}">{{ $n }}</b><small class="text-[12px] text-slate-500">{{ $d }}</small></span>
        @endforeach
    </div>

    <div class="overflow-x-auto rounded-2xl bg-white ring-1 ring-slate-200 dark:bg-white/5 dark:ring-white/10">
        <div class="grid min-w-[980px] grid-cols-[1fr_130px_190px_110px_100px_120px_210px] bg-[#f6f8fa] px-4 py-2.5 text-[12.5px] font-bold text-slate-500 dark:bg-white/5"><span>Hub</span><span>Setting</span><span>Status</span><span>Counted</span><span>Missing</span><span>Needs office</span><span>Score</span></div>
        @forelse ($rows as $r)
            @php($st = $r['status']['state'])
            <div wire:key="h-{{ $r['hub']->id }}" class="grid min-w-[980px] grid-cols-[1fr_130px_190px_110px_100px_120px_210px] items-center border-t border-slate-100 px-4 py-3 text-[14px] dark:border-white/10">
                <b class="truncate">{{ $r['hub']->hub_name }}</b>
                <span><span @class(['rounded-full px-2.5 py-0.5 text-[12.5px] font-extrabold', 'bg-[#0e2433] text-white' => $r['mode'] === 'scheduled', 'bg-[#e8f1fb] text-[#2f6fb0]' => $r['mode'] === 'optional', 'bg-slate-100 text-slate-500' => $r['mode'] === 'off'])>{{ \App\Support\Hubs\HubCounts::MODES[$r['mode']] ?? 'Off' }}</span></span>
                <span @class(['text-[13.5px] font-semibold', 'text-[#17895e]' => $st === 'done', 'text-[#b97412]' => $st === 'due', 'text-[#d64236]' => $st === 'overdue', 'text-slate-500' => $st === 'none'])>{{ $r['text'] }}</span>
                <span class="tabular-nums">{{ $r['last'] ? $r['last']->found.' / '.$r['last']->expected : '—' }}</span>
                <span @class(['tabular-nums font-bold', 'text-[#d64236]' => ($r['last']?->missing ?? 0) > 0])>{{ $r['last'] ? $r['last']->missing : '—' }}</span>
                <span><span @class(['rounded-full px-2.5 py-0.5 text-[12.5px] font-extrabold', 'bg-[#fff1dc] text-[#8a5a00]' => $r['openFlags'], 'bg-slate-100 text-slate-500' => ! $r['openFlags']])>{{ $r['openFlags'] ? $r['openFlags'].' bukas' : '0' }}</span></span>
                <span @class(['text-[13px] font-bold', 'text-[#b97412]' => $r['badge']['good'] === true, 'text-slate-600' => $r['badge']['good'] === false, 'text-slate-400' => $r['badge']['good'] === null])>{{ $r['badge']['text'] }}</span>
            </div>
        @empty
            <p class="border-t border-slate-100 px-4 py-6 text-center text-[13.5px] text-slate-500">Walang aktibong partner o company hub.</p>
        @endforelse
    </div>

    <div class="flex flex-col gap-2 rounded-2xl bg-white p-5 ring-1 ring-slate-200 dark:bg-white/5 dark:ring-white/10">
        <b class="text-[16px]">Mga huling bilangan</b>
        @forelse ($recent as $c)
            <div class="flex flex-wrap items-center gap-3 rounded-xl bg-[#f6f8fa] px-4 py-2.5 text-[13.5px] dark:bg-white/5">
                <b class="w-[180px]">{{ $c->hub?->hub_name }}</b><span class="w-[140px] text-slate-500">{{ $c->finished_at->format('M j · g:i A') }}</span><span class="flex-1">{{ \App\Support\Hubs\HubCounts::scopeText($c) }} · {{ $c->user?->first_name }}</span>
                <span class="tabular-nums">{{ $c->found }} / {{ $c->expected }}</span>@if ($c->missing)<span class="font-bold text-[#d64236]">{{ $c->missing }} missing</span>@endif
                <a href="{{ route('counts.export', ['what' => 'hub', 'id' => $c->id]) }}" class="font-bold text-[#17895e]">⬇ Excel</a>
            </div>
        @empty
            <span class="text-[13.5px] text-slate-500">Wala pang natapos na bilangan.</span>
        @endforelse
    </div>
</div>
</x-filament-panels::page>
