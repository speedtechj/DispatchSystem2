<x-filament-panels::page>
@php
    $DOT = ['ok' => ['✓', 'bg-[#17895e] text-white', 'Tapos', 'bg-[#17895e]/10 text-[#17895e]'], 'miss' => ['!', 'bg-[#f0a93b] text-[#0e2433]', 'Kulang', 'bg-[#fff1dc] text-[#8a5a00]'], 'bad' => ['✗', 'bg-[#d64236] text-white', 'Mali', 'bg-[#fde7e4] text-[#a3241b]'], 'todo' => ['', 'bg-slate-100 text-slate-500', 'Hindi pa', 'bg-slate-100 text-slate-500'], 'opt' => ['–', 'bg-slate-100 text-slate-400', 'Optional', 'bg-slate-100 text-slate-500']];
    $SEV = ['Mataas' => 'bg-[#fde7e4] text-[#a3241b]', 'Katamtaman' => 'bg-[#fff1dc] text-[#8a5a00]', 'Mababa' => 'bg-slate-100 text-slate-600'];
    $W = \App\Support\Dev\SetupSteps::WHO;
    [$cp, $cname, $cmenu, , $cwho, $cwhen, $cwhy, $cneed, $chow, $ccols, $crows, $cchecks, $coops] = $cur;
    $cst = $r[$curKey]['st'] ?? 'todo';
@endphp
<div class="flex flex-col gap-5 text-[#0e2433] dark:text-white">
    <div class="flex flex-col gap-4 rounded-2xl bg-white p-5 ring-1 ring-slate-200 dark:bg-white/5 dark:ring-white/10">
        <div class="flex flex-wrap items-center gap-4">
            <small class="text-[13.5px] text-slate-500">Sundan mula 1 hanggang 27. Tinitingnan ng system ang data mismo (bawat 5 minuto, o pindutin ang Tingnan ulit).</small>
            <span class="ml-auto flex items-center gap-3"><b class="text-[15px] tabular-nums">{{ $doneN }} sa {{ $total }} tapos</b><span class="h-3 w-[240px] overflow-hidden rounded-full bg-slate-100"><span class="block h-full rounded-full bg-[#17895e]" style="width: {{ $total ? round($doneN / $total * 100) : 0 }}%"></span></span><button type="button" wire:click="again" class="rounded-lg bg-[#f6f8fa] px-3 py-1.5 text-[12.5px] font-bold ring-1 ring-slate-200 dark:bg-white/5">↻ Tingnan ulit</button></span>
        </div>
        <div class="grid grid-cols-2 gap-2 md:grid-cols-6">
            @foreach (\App\Support\Dev\SetupSteps::PHASES as $k => [$pn, $pw])
                @php($mine = collect(\App\Support\Dev\SetupSteps::ALL)->filter(fn ($s) => $s[0] === $k)->keys())
                @php($d = $mine->filter(fn ($x) => in_array($r[$x]['st'] ?? '', ['ok', 'opt'], true))->count())
                @php($b = $mine->filter(fn ($x) => ($r[$x]['st'] ?? '') === 'bad')->count())
                <span @class(['flex flex-col gap-0.5 rounded-xl px-3 py-2.5 ring-1', 'bg-[#17895e]/5 ring-[#17895e]/25' => $d === $mine->count(), 'bg-[#f6f8fa] ring-slate-200 dark:bg-white/5 dark:ring-white/10' => $d !== $mine->count()])><small class="text-[11.5px] font-bold text-slate-500">{{ $pw }}</small><b class="text-[14px]">{{ $pn }}</b><small @class(['text-[12px] font-semibold', 'text-[#17895e]' => $d === $mine->count(), 'text-[#d64236]' => $b && $d !== $mine->count(), 'text-[#b97412]' => ! $b && $d !== $mine->count()])>{{ $d }} / {{ $mine->count() }} tapos{{ $b ? ' · '.$b.' mali' : '' }}</small></span>
            @endforeach
        </div>
        <div class="flex flex-wrap gap-2">
            @foreach (['step' => ['Hakbang-hakbang', count($keys), false], 'miss' => ['Hindi pa naka-setup', $miss->count(), true], 'bad' => ['Mali ang setup', $bad->count(), true], 'ai' => ['Paano gumagana ang AI', count(\App\Support\Ai\AiFeatures::ALL), false]] as $k => [$t, $n, $w])
                <button type="button" wire:click="$set('tab', '{{ $k }}')" @class(['h-10 rounded-xl px-4 text-[13.5px] font-bold', 'bg-[#0e2433] text-white' => $tab === $k, 'bg-[#f6f8fa] ring-1 ring-slate-200 dark:bg-white/5' => $tab !== $k])>{{ $t }}<span @class(['ml-1.5 rounded-full px-1.5 text-[11px]', 'bg-[#d64236] text-white' => $w && $n, 'bg-slate-200 text-slate-600' => ! ($w && $n)])>{{ $n }}</span></button>
            @endforeach
        </div>
    </div>

    @if ($tab === 'step')
        <div class="flex flex-col items-start gap-5 lg:flex-row">
            <section class="flex w-full flex-col gap-1 rounded-2xl bg-white p-3 ring-1 ring-slate-200 lg:w-[440px] lg:shrink-0 dark:bg-white/5 dark:ring-white/10">
                @foreach (\App\Support\Dev\SetupSteps::PHASES as $k => [$pn, $pw])
                    <b class="px-2 pt-2 text-[12px] font-bold text-slate-500">{{ $k + 1 }} · {{ $pn }} · {{ $pw }}</b>
                    @foreach ($keys as $n => $key)
                        @continue(\App\Support\Dev\SetupSteps::ALL[$key][0] !== $k)
                        @php($st = $r[$key]['st'] ?? 'todo')
                        <button type="button" wire:click="pick('{{ $key }}')" wire:key="s-{{ $key }}" @class(['flex items-center gap-2.5 rounded-lg px-2.5 py-1.5 text-left', 'bg-[#fff6d6] ring-1 ring-[#f6be00] dark:bg-[#f6be00]/10' => $key === $curKey])>
                            <span class="grid size-6 shrink-0 place-items-center rounded-full text-[11.5px] font-black {{ $DOT[$st][1] }}">{{ $DOT[$st][0] ?: $n + 1 }}</span>
                            <b class="min-w-0 flex-1 truncate text-[13.5px]">{{ \App\Support\Dev\SetupSteps::ALL[$key][1] }}</b>
                            <span class="shrink-0 text-[11px] text-slate-400">{{ $W[\App\Support\Dev\SetupSteps::ALL[$key][4]][0] }}</span>
                            <span class="shrink-0 rounded-full px-2 py-0.5 text-[11px] font-extrabold {{ $DOT[$st][3] }}">{{ $DOT[$st][2] }}</span>
                        </button>
                    @endforeach
                @endforeach
            </section>

            <section class="flex w-full min-w-0 flex-1 flex-col gap-4 rounded-2xl bg-white p-6 ring-2 ring-[#f6be00] dark:bg-white/5">
                <div class="flex items-start gap-4">
                    <span class="grid size-12 shrink-0 place-items-center rounded-full bg-[#0e2433] text-[18px] font-black text-white">{{ $i + 1 }}</span>
                    <span class="flex min-w-0 flex-1 flex-col gap-1"><b class="text-[22px] font-black">{{ $cname }}</b><small class="text-[13.5px] text-slate-500">{{ $cmenu }}</small></span>
                    <span class="rounded-full px-3 py-1 text-[13px] font-extrabold {{ $DOT[$cst][3] }}">{{ $DOT[$cst][2] }}</span>
                </div>
                <div class="grid gap-3 md:grid-cols-4">
                    <span class="flex flex-col gap-1 rounded-xl bg-[#fff6d6] px-4 py-3 ring-1 ring-[#f6be00] dark:bg-[#f6be00]/10"><small class="text-[12px] font-bold text-[#6b5200] dark:text-[#f6be00]">Kailan</small><span class="text-[13.5px] font-semibold">{{ $cwhen }}</span></span>
                    <span class="flex flex-col gap-1 rounded-xl bg-[#f6f8fa] px-4 py-3 ring-1 ring-slate-200 dark:bg-white/5 dark:ring-white/10"><small class="text-[12px] font-bold text-slate-500">Sino ang gagawa</small><span class="text-[13.5px]">{{ $W[$cwho][1] }}</span></span>
                    <span class="flex flex-col gap-1 rounded-xl bg-[#f6f8fa] px-4 py-3 ring-1 ring-slate-200 dark:bg-white/5 dark:ring-white/10"><small class="text-[12px] font-bold text-slate-500">Bakit</small><span class="text-[13.5px]">{{ $cwhy }}</span></span>
                    <span class="flex flex-col gap-1 rounded-xl bg-[#f6f8fa] px-4 py-3 ring-1 ring-slate-200 dark:bg-white/5 dark:ring-white/10"><small class="text-[12px] font-bold text-slate-500">Kailangan muna</small><span class="text-[13.5px]">{{ $cneed }}</span></span>
                </div>
                @foreach ($r[$curKey]['probs'] ?? [] as $p)
                    <div @class(['rounded-xl px-4 py-2.5 text-[13.5px] font-semibold ring-1', 'bg-[#fde7e4] text-[#a3241b] ring-[#d64236]/30' => $p['k'] === 'bad', 'bg-[#fff1dc] text-[#8a5a00] ring-[#f0a93b]/40' => $p['k'] === 'miss'])><b>{{ $p['k'] === 'bad' ? '✗ Mali:' : '! Kulang:' }}</b> {{ $p['t'] }} — {{ $p['why'] }}</div>
                @endforeach
                <div class="flex flex-col gap-2">
                    <b class="text-[16px]">Paano gawin, hakbang-hakbang</b>
                    @foreach ($chow as $n => $h)
                        <span class="flex gap-3 text-[14px]"><b class="grid size-6 shrink-0 place-items-center rounded-full bg-[#f6f8fa] text-[12px] ring-1 ring-slate-200 dark:bg-white/5">{{ $n + 1 }}</b><span>{{ $h }}</span></span>
                    @endforeach
                </div>
                <div class="flex flex-col gap-2">
                    <div class="flex flex-wrap items-center gap-3"><b class="text-[16px]">Halimbawang data</b><small class="text-[13px] text-slate-500">Palitan ng totoong data ninyo</small>
                        <span class="ml-auto flex gap-2">
                            @if ($canDemo)<a href="{{ $demoUrl }}" class="rounded-xl bg-[#f6f8fa] px-4 py-2 text-[13px] font-bold ring-1 ring-slate-200 dark:bg-white/5">Ilagay ang halimbawa (local)</a>@endif
                            @if ($curUrl)<a href="{{ $curUrl }}" target="_blank" class="rounded-xl bg-[#0e2433] px-4 py-2 text-[13px] font-extrabold text-white">Buksan ang page ›</a>@endif
                        </span>
                    </div>
                    <div class="overflow-x-auto rounded-xl ring-1 ring-slate-200 dark:ring-white/10">
                        <table class="w-full text-left text-[13.5px]"><thead class="bg-[#f6f8fa] text-[12.5px] text-slate-500 dark:bg-white/5"><tr>@foreach ($ccols as $c)<th class="px-4 py-2.5 font-bold">{{ $c }}</th>@endforeach</tr></thead>
                        <tbody>@foreach ($crows as $row)<tr class="border-t border-slate-100 dark:border-white/10">@foreach ($row as $v)<td class="px-4 py-2.5">{{ $v }}</td>@endforeach</tr>@endforeach</tbody></table>
                    </div>
                </div>
                <div class="grid gap-4 md:grid-cols-2">
                    <div class="flex flex-col gap-1.5 rounded-xl bg-[#17895e]/5 px-4 py-3 ring-1 ring-[#17895e]/25"><b class="text-[14.5px] text-[#17895e]">Paano malalaman na tama</b>@foreach ($cchecks as $k)<span class="text-[13.5px]">✓ {{ $k }}</span>@endforeach</div>
                    <div class="flex flex-col gap-1.5 rounded-xl bg-[#f6f8fa] px-4 py-3 ring-1 ring-slate-200 dark:bg-white/5 dark:ring-white/10"><b class="text-[14.5px]">Karaniwang mali</b>@foreach ($coops as $k)<span class="text-[13.5px] text-slate-600 dark:text-slate-300">✗ {{ $k }}</span>@endforeach</div>
                </div>
                <div class="flex items-center gap-3 border-t border-slate-100 pt-3 dark:border-white/10">
                    @if ($i > 0)<button type="button" wire:click="pick('{{ $keys[$i - 1] }}')" class="rounded-xl bg-[#f6f8fa] px-4 py-2 text-[13px] font-bold ring-1 ring-slate-200 dark:bg-white/5">‹ {{ \App\Support\Dev\SetupSteps::ALL[$keys[$i - 1]][1] }}</button>@endif
                    @if ($i < count($keys) - 1)<button type="button" wire:click="pick('{{ $keys[$i + 1] }}')" class="ml-auto rounded-xl bg-[#f6be00] px-4 py-2 text-[13px] font-black text-[#0e2433]">{{ \App\Support\Dev\SetupSteps::ALL[$keys[$i + 1]][1] }} ›</button>@endif
                </div>
            </section>
        </div>
    @elseif (in_array($tab, ['miss', 'bad'], true))
        @php($list = $tab === 'bad' ? $bad : $miss)
        <section class="flex flex-col gap-3 rounded-2xl bg-white p-6 ring-1 ring-slate-200 dark:bg-white/5 dark:ring-white/10">
            <div class="flex flex-wrap items-center gap-3"><b class="text-[20px] font-black">{{ $tab === 'bad' ? 'Mali ang setup' : 'Hindi pa naka-setup' }} · {{ $list->count() }}</b><small class="text-[13.5px] text-slate-500">{{ $tab === 'bad' ? 'May data, pero magkakaproblema sa trabaho. Unahin ang Mataas.' : 'Wala pang data. Kailangan bago ang go-live.' }}</small></div>
            {{-- Part 66: Fix for me --}}
            @php($mine = $fixes->where('sev', $tab))
            @php($autoN = $mine->where('kind', 'auto')->count())
            @php($pickN = $mine->where('kind', 'pick')->count())
            @php($youN = $list->reject(fn ($p) => $mine->pluck('step')->contains($p['step']))->count())
            <div class="flex flex-col gap-3 rounded-xl bg-[#fffaf0] p-4 ring-2 ring-[#f6be00]/70 dark:bg-[#f6be00]/10">
                <div class="flex flex-wrap items-center gap-3">
                    <b class="text-[16px]">Fix for me</b>
                    <span class="rounded-lg bg-[#17895e]/10 px-2.5 py-1 text-[12.5px] font-bold text-[#17895e]">{{ $autoN }} by itself</span>
                    <span class="rounded-lg bg-[#1d4fbf]/10 px-2.5 py-1 text-[12.5px] font-bold text-[#1d4fbf]">{{ $pickN }} need your choice</span>
                    <span class="rounded-lg bg-slate-100 px-2.5 py-1 text-[12.5px] font-bold text-slate-600 dark:bg-white/10 dark:text-slate-300">{{ $youN }} you do</span>
                    <small class="flex-1 text-[12.5px] text-slate-500">Every fix is saved and done again after each Database refresh.</small>
                    @if ($autoN)
                        <button type="button" wire:click="fixAll" wire:confirm="Do the {{ $autoN }} fixes that need no choice?" class="h-10 rounded-xl bg-[#0e2433] px-4 text-[13.5px] font-bold text-white">Fix {{ $autoN }} now</button>
                    @endif
                </div>
                @foreach ($mine as $f)
                    <div class="flex flex-wrap items-center gap-3 rounded-lg bg-white px-3 py-2.5 ring-1 ring-slate-200 dark:bg-white/5 dark:ring-white/10" wire:key="fix-{{ $f['id'] }}">
                        <span class="flex min-w-[260px] flex-1 flex-col"><b class="text-[13.5px]">{{ $f['t'] }}</b><small class="text-[12.5px] text-[#17895e]">→ {{ $f['fix'] }}</small></span>
                        @if ($f['kind'] === 'pick')
                            <select wire:model="choices.{{ $f['id'] }}" class="h-9 rounded-lg border-slate-300 text-[13px] dark:bg-white/5" aria-label="Choice for {{ $f['t'] }}">
                                <option value="">Choose…</option>
                                @foreach ($f['options'] as $v => $label)<option value="{{ $v }}">{{ $label }}</option>@endforeach
                            </select>
                        @endif
                        <span @class(['rounded-md px-2 py-0.5 text-[11.5px] font-bold', 'bg-[#17895e]/10 text-[#17895e]' => $f['kind'] === 'auto', 'bg-[#1d4fbf]/10 text-[#1d4fbf]' => $f['kind'] === 'pick'])>{{ $f['kind'] === 'auto' ? 'Automatic' : 'Choose' }}</span>
                        <button type="button" wire:click="fixOne('{{ $f['id'] }}')" class="h-9 rounded-lg bg-[#17895e] px-3 text-[12.5px] font-bold text-white">Fix</button>
                    </div>
                @endforeach
                @if ($savedFixes)
                    <details class="text-[12.5px] text-slate-600 dark:text-slate-300"><summary class="cursor-pointer font-bold">Saved fixes · {{ count($savedFixes) }} (done again after every Database refresh)</summary>
                        <ul class="mt-2 flex flex-col gap-1">
                            @foreach ($savedFixes as $id => $sv)
                                <li class="flex items-center gap-2"><code>{{ $id }}</code><span>{{ $sv['ref'] ?? '' }}{{ isset($sv['choice']) && $sv['choice'] ? ' → '.$sv['choice'] : '' }} · {{ $sv['by'] ?? '' }} {{ $sv['at'] ?? '' }}</span><button type="button" wire:click="forgetFix('{{ $id }}')" class="font-bold text-[#a3241b]">Forget</button></li>
                            @endforeach
                        </ul>
                    </details>
                @endif
            </div>
            <div class="overflow-x-auto rounded-xl ring-1 ring-slate-200 dark:ring-white/10">
                <table class="w-full min-w-[900px] text-left text-[13.5px]"><thead class="bg-[#f6f8fa] text-[12.5px] text-slate-500 dark:bg-white/5"><tr><th class="px-4 py-2.5">Gaano kalala</th><th class="px-4 py-2.5">Ano</th><th class="px-4 py-2.5">Bakit problema</th><th class="px-4 py-2.5">Hakbang</th><th></th></tr></thead>
                <tbody>
                    @forelse ($list as $p)
                        <tr class="border-t border-slate-100 dark:border-white/10"><td class="px-4 py-3"><span class="rounded-full px-2.5 py-0.5 text-[12px] font-extrabold {{ $SEV[$p['sev']] }}">{{ $p['sev'] }}</span></td><td class="px-4 py-3 font-bold">{{ $p['t'] }}</td><td class="px-4 py-3 text-slate-600 dark:text-slate-300">{{ $p['why'] }}</td><td class="px-4 py-3 text-slate-500">{{ array_search($p['step'], $keys, true) + 1 }} · {{ \App\Support\Dev\SetupSteps::ALL[$p['step']][1] }}</td><td class="px-4 py-3 text-right"><button type="button" wire:click="pick('{{ $p['step'] }}')" class="rounded-lg bg-[#0e2433] px-3 py-1.5 text-[12.5px] font-bold text-white">Ayusin ›</button></td></tr>
                    @empty
                        <tr><td colspan="5" class="px-4 py-6 text-center text-[13.5px] text-[#17895e]">Wala. ✓</td></tr>
                    @endforelse
                </tbody></table>
            </div>
        </section>
    @else
        <section class="flex flex-col gap-4 rounded-2xl bg-white p-6 ring-1 ring-slate-200 dark:bg-white/5 dark:ring-white/10">
            <div class="flex flex-col gap-1"><b class="text-[20px] font-black">Paano gumagana ang AI</b><small class="text-[14px] text-slate-600 dark:text-slate-300">Optional at may bayad. Tumutulong lang ang AI: nagmumungkahi, nagbabasa at nagsusulat. Ang system rules pa rin ang nagpapasya, at ikaw ang pipindot ng Save o Create. Kapag naka-off, gumagana pa rin ang buong system. Key: {{ $aiKey ? 'naka-set' : 'wala pa' }}.</small></div>
            <div class="grid gap-3 md:grid-cols-4">
                @foreach ([['1 · Ang key', 'Nasa Settings › AI (naka-encrypt). Walang key, walang AI; tuloy pa rin ang system.'], ['2 · I-on isa-isa', 'Bawat helper ay may sariling switch at buwanang limit.'], ['3 · Mungkahi lang', 'Ikaw ang pipindot ng Save, Create o Send.'], ['4 · Sariling data lang', 'Ang partner hub ay sariling data lang ang nakikita. Walang password na napupunta sa AI.']] as [$t, $d])
                    <span class="flex flex-col gap-1 rounded-xl bg-[#f6f8fa] px-4 py-3 ring-1 ring-slate-200 dark:bg-white/5 dark:ring-white/10"><b class="text-[14.5px]">{{ $t }}</b><span class="text-[13px] text-slate-600 dark:text-slate-300">{{ $d }}</span></span>
                @endforeach
            </div>
            <div class="flex flex-col gap-2 rounded-xl bg-[#fff6d6] px-5 py-4 ring-1 ring-[#f6be00] dark:bg-[#f6be00]/10">
                <b class="text-[15px]">Halimbawa: Trip helper sa Plan trips</b>
                @foreach ([['Ikaw', 'Sa Plan trips, i-type: “Cebu muna bukas, iwan ang L300 para sa Rizal.”'], ['AI', 'Inaayos ang mga probinsya sa mga truck.'], ['System', 'Tinitingnan ang Trip rules at kapasidad, at ginagawa ang trip number.'], ['Ikaw', 'Tingnan, palitan kung gusto, at pindutin ang Create trips.']] as [$w, $t])
                    <span class="flex gap-3 text-[13.5px]"><b class="w-[90px] shrink-0">{{ $w }}</b><span>{{ $t }}</span></span>
                @endforeach
            </div>
            <div class="flex flex-wrap items-center gap-2"><b class="text-[16px]">Lahat ng AI helper</b>
                <span class="ml-auto flex gap-2">@foreach (['all' => 'Lahat', 'key' => 'Kailangan ng key', 'nokey' => 'Gumagana kahit walang key'] as $k => $t)<button type="button" wire:click="$set('aiF', '{{ $k }}')" @class(['h-8 rounded-lg px-3 text-[12.5px] font-bold', 'bg-[#0e2433] text-white' => $aiF === $k, 'bg-[#f6f8fa] ring-1 ring-slate-200 dark:bg-white/5' => $aiF !== $k])>{{ $t }}</button>@endforeach</span></div>
            <div class="overflow-x-auto rounded-xl ring-1 ring-slate-200 dark:ring-white/10">
                <table class="w-full min-w-[900px] text-left text-[13px]"><thead class="bg-[#f6f8fa] text-[12.5px] text-slate-500 dark:bg-white/5"><tr><th class="px-4 py-2.5">Helper</th><th class="px-4 py-2.5">Ano ang ginagawa</th><th class="px-4 py-2.5">Saan at sino</th><th class="px-4 py-2.5">Key</th><th class="px-4 py-2.5">Ngayon</th></tr></thead>
                <tbody>@foreach ($ai as $a)<tr class="border-t border-slate-100 align-top dark:border-white/10"><td class="px-4 py-2 font-bold">{{ $a['t'] }}</td><td class="px-4 py-2 text-slate-600 dark:text-slate-300">{{ $a['d'] }}</td><td class="px-4 py-2 text-slate-500">{{ $a['w'] }}</td><td @class(['px-4 py-2 font-bold', 'text-[#17895e]' => ! $a['key']])>{{ $a['key'] ? 'Oo' : 'Hindi' }}</td><td @class(['px-4 py-2 font-bold', 'text-[#17895e]' => $a['on'], 'text-slate-400' => ! $a['on']])>{{ $a['on'] ? 'naka-on' : 'naka-off' }}</td></tr>@endforeach</tbody></table>
            </div>
        </section>
    @endif
</div>
</x-filament-panels::page>
