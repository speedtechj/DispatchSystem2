<x-filament-panels::page>
@php
    $kindCls = ['delivered' => 'bg-[#fff1dc] text-[#8a5a00]', 'truck' => 'bg-[#fff1dc] text-[#8a5a00]', 'wrong' => 'bg-[#e8f1fb] text-[#2f6fb0]', 'unknown' => 'bg-[#fde7e4] text-[#a3241b]', 'missing' => 'bg-[#fde7e4] text-[#a3241b]'];
    [$bt, $bd, $bk] = $banner;
@endphp
<div class="flex flex-col gap-4 text-[#0e2433] dark:text-white">
    <div class="flex flex-wrap items-center gap-3">
        <small class="text-[13.5px] text-slate-500">Ang bilangan ng box na hawak ng hub ninyo. Patunay ninyo kung nasaan ang box noong araw na iyon.</small>
        @if ($xls)<a href="{{ $xls }}" class="ml-auto rounded-xl bg-[#17895e] px-4 py-2.5 text-[13.5px] font-extrabold text-white">⬇ Excel</a>@endif
    </div>
    <div @class(['flex items-center gap-4 rounded-2xl px-5 py-3.5 ring-1',
        'bg-[#fff6d6] ring-[#f6be00]' => $bk === 'due', 'bg-[#17895e]/8 ring-[#17895e]/30' => $bk === 'done', 'bg-[#fde7e4] ring-[#d64236]/40' => $bk === 'overdue', 'bg-[#f6f8fa] ring-slate-200 dark:bg-white/5' => in_array($bk, ['info', 'off'], true)])>
        <span @class(['grid size-10 shrink-0 place-items-center rounded-full text-[18px] font-black',
            'bg-[#f6be00] text-[#0e2433]' => $bk === 'due', 'bg-[#17895e] text-white' => $bk === 'done', 'bg-[#d64236] text-white' => $bk === 'overdue', 'bg-[#0e2433] text-white' => $bk === 'info', 'bg-slate-300 text-[#0e2433]' => $bk === 'off'])>{{ ['due' => '!', 'done' => '✓', 'overdue' => '!', 'info' => 'i', 'off' => '–'][$bk] }}</span>
        <span class="flex flex-col"><b class="text-[15px]">{{ $bt }}</b><small class="text-[13px]">{{ $bd }}</small></span>
    </div>

    @if ($on)
        <div class="overflow-x-auto rounded-2xl bg-white ring-1 ring-slate-200 dark:bg-white/5 dark:ring-white/10">
            <div class="grid min-w-[900px] grid-cols-[170px_250px_1fr_100px_100px_100px_140px] bg-[#f6f8fa] px-4 py-2.5 text-[12.5px] font-bold text-slate-500 dark:bg-white/5"><span>Petsa</span><span>Uri</span><span>Nagbilang</span><span>Expected</span><span>Counted</span><span>Missing</span><span>Needs office</span></div>
            @forelse ($counts as $c)
                <button type="button" wire:click="pick({{ $c['id'] }})" wire:key="h-{{ $c['id'] }}" @class(['grid w-full min-w-[900px] grid-cols-[170px_250px_1fr_100px_100px_100px_140px] items-center border-t border-slate-100 px-4 py-3 text-left text-[13.5px] dark:border-white/10', 'bg-[#fff6d6] dark:bg-[#f6be00]/10' => $curId === $c['id']])>
                    <b>{{ $c['date'] }}</b><span>{{ $c['kind'] }}{{ $c['live'] ? ' · ongoing' : '' }}</span><span>{{ $c['by'] ?: '—' }}</span><span class="tabular-nums">{{ $c['exp'] }}</span><span class="tabular-nums">{{ $c['found'] }}</span>
                    <span @class(['tabular-nums font-bold', 'text-[#d64236]' => is_numeric($c['miss']) && $c['miss'] > 0])>{{ $c['miss'] }}</span>
                    <span><span @class(['rounded-full px-2.5 py-0.5 text-[12.5px] font-extrabold', 'bg-[#fff1dc] text-[#8a5a00]' => $c['open'], 'bg-[#17895e]/10 text-[#17895e]' => ! $c['open']])>{{ $c['open'] ? $c['open'].' bukas' : ($c['all'] ? '✓ ayos na' : '0') }}</span></span>
                </button>
            @empty
                <p class="border-t border-slate-100 px-4 py-6 text-center text-[13.5px] text-slate-500">Wala pang bilangan. Sa Scan app: Count our boxes.</p>
            @endforelse
        </div>

        @if ($curId)
            <div class="flex flex-col gap-2 rounded-2xl bg-white p-5 ring-2 ring-[#f6be00] dark:bg-white/5">
                <b class="text-[17px]">Needs office at Missing</b>
                @forelse ($flags as $f)
                    <div wire:key="f-{{ $f->id }}" @class(['flex flex-wrap items-center gap-4 rounded-xl px-4 py-3 ring-1', 'bg-[#17895e]/5 ring-[#17895e]/30' => ! $f->isOpen(), 'ring-slate-200 dark:ring-white/10' => $f->isOpen()])>
                        <b class="w-[110px] shrink-0 text-[14.5px]">{{ $f->code }}</b>
                        <span class="w-[230px] shrink-0 rounded-full px-2.5 py-1 text-center text-[12.5px] font-extrabold {{ $kindCls[$f->kind] ?? 'bg-slate-100' }}">{{ \App\Support\Boxes\CountFlags::label($f->kind, 'hub') }}</span>
                        <span class="min-w-0 flex-1 text-[13.5px] text-slate-600 dark:text-slate-300">{{ $f->detail }}</span>
                        @if ($f->isOpen())
                            <span class="flex shrink-0 gap-2">
                                @foreach (\App\Support\Boxes\CountFlags::actions($f) as $a => $label)
                                    @if ($a !== 'again' || $loop->count === 1)
                                        <button type="button" wire:click="fix({{ $f->id }}, '{{ $a }}')" @if ($loop->last) wire:confirm="{{ $f->code }}: {{ $label }}?" @endif @class(['rounded-lg px-3 py-2 text-[12.5px] font-bold', 'bg-[#0e2433] text-white' => $loop->last, 'bg-[#f6f8fa] ring-1 ring-slate-200 dark:bg-white/5' => ! $loop->last])>{{ $label }}</button>
                                    @else
                                        <span class="rounded-lg bg-[#f6f8fa] px-3 py-2 text-[12.5px] font-bold text-slate-500 ring-1 ring-slate-200 dark:bg-white/5">Hanapin ulit</span>
                                    @endif
                                @endforeach
                            </span>
                        @else
                            <span class="shrink-0 rounded-lg bg-[#17895e]/10 px-3 py-2 text-[12.5px] font-bold text-[#17895e]">✓ {{ \App\Support\Boxes\CountFlags::doneText($f) }}</span>
                        @endif
                    </div>
                @empty
                    <span class="rounded-xl bg-[#f6f8fa] px-4 py-3 text-[13.5px] text-slate-500 dark:bg-white/5">Walang kailangang ayusin sa bilangang ito. ✓</span>
                @endforelse
            </div>
        @endif
    @endif
</div>
</x-filament-panels::page>
