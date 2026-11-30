<x-filament-panels::page>
@php
    $kindCls = ['delivered' => 'bg-[#fff1dc] text-[#8a5a00]', 'trip' => 'bg-[#fff1dc] text-[#8a5a00]', 'transfer' => 'bg-[#efe9ff] text-[#5b3fb5]', 'unknown' => 'bg-[#fde7e4] text-[#a3241b]', 'missing' => 'bg-[#fde7e4] text-[#a3241b]'];
@endphp
<div class="flex flex-col gap-5 text-[#0e2433] dark:text-white">
    <div class="flex flex-wrap items-center gap-3">
        <small class="text-[13.5px] text-slate-500">Bawat bilangan: sino, kailan, ano ang nakita, at ano ang dapat ayusin ng office.</small>
        <span class="ml-auto flex flex-wrap items-center gap-2">
            <input type="date" wire:model.live="date" aria-label="Petsa" class="h-10 rounded-xl border-0 bg-[#f6f8fa] px-3 text-[13.5px] font-semibold ring-1 ring-slate-200 dark:bg-white/5">
            @if ($isOffice)
                <select wire:model.live="warehouse" aria-label="Bodega" class="h-10 rounded-xl border-0 bg-[#f6f8fa] px-3 text-[13.5px] font-semibold ring-1 ring-slate-200 dark:bg-white/5">
                    @foreach ($warehouses as $id => $name)<option value="{{ $id }}">{{ $name }}</option>@endforeach
                </select>
            @endif
            <a href="{{ $xls['day'] }}" class="rounded-xl bg-[#17895e] px-4 py-2.5 text-[13.5px] font-extrabold text-white">⬇ Export Excel · buong araw</a>
        </span>
    </div>

    @if ($nowhereN > 0)
        <div class="flex flex-wrap items-center gap-4 rounded-2xl bg-[#fff6d6] px-5 py-3.5 ring-1 ring-[#f6be00]">
            <span class="grid size-10 shrink-0 place-items-center rounded-full bg-[#f6be00] text-[18px] font-black">!</span>
            <span class="flex min-w-0 flex-1 flex-col"><b class="text-[15px]">{{ number_format($nowhereN) }} box pa ang hindi nabilang kahit saan mula {{ \Illuminate\Support\Carbon::parse($since)->format('M j') }}</b><small class="text-[13px] text-[#6b5200]">Galing sa lumang system o walang section. Bilangin ang lahat ng section: ang matitira rito ang tunay na Missing ng buong bodega.</small></span>
            <span class="flex flex-wrap gap-1.5">
                @foreach ($secs as $s)
                    <span @class(['rounded-full px-2.5 py-1 text-[12px] font-extrabold', 'bg-[#17895e]/12 text-[#17895e]' => $s['done'], 'bg-white text-[#8a5a00] ring-1 ring-[#f6be00]' => ! $s['done']])>Section {{ $s['code'] }}{{ $s['done'] ? ' ✓' : ' · hindi pa' }}</span>
                @endforeach
            </span>
        </div>
    @endif

    <div class="flex gap-2">
        @foreach (['counts' => ['Mga count', $rows->count(), false], 'nowhere' => ['Hindi nabilang kahit saan', $nowhereN, true]] as $k => [$label, $badge, $warn])
            <button type="button" wire:click="$set('show', '{{ $k }}')" @class(['h-10 rounded-xl px-4 text-[13.5px] font-bold', 'bg-[#0e2433] text-white' => $show === $k, 'bg-[#f6f8fa] ring-1 ring-slate-200 dark:bg-white/5' => $show !== $k])>{{ $label }}<span @class(['ml-1.5 rounded-full px-1.5 text-[11px]', 'bg-[#d64236] text-white' => $warn && $badge, 'bg-slate-200 text-slate-600' => ! ($warn && $badge)])>{{ number_format($badge) }}</span></button>
        @endforeach
    </div>

    @if ($show === 'counts')
        <div class="grid grid-cols-2 gap-3 md:grid-cols-5">
            @foreach ([
                ['Counts', $kpi['counts'], $kpi['done'].' tapos · '.$kpi['live'].' ongoing', ''],
                ['Boxes counted', $kpi['found'], 'sa lahat ng section', ''],
                ['Moved (itinama)', $kpi['moved'], 'maling section dati', 'text-[#17895e]'],
                ['Missing', $kpi['missing'], 'nasa system, wala sa sahig', 'text-[#d64236]'],
                ['Needs office · bukas', $kpi['open'], 'kailangang ayusin', $kpi['open'] ? 'text-[#b97412]' : 'text-[#17895e]'],
            ] as [$t, $n, $d, $cls])
                <span class="flex flex-col gap-0.5 rounded-2xl bg-white px-4 py-3 ring-1 ring-slate-200 dark:bg-white/5 dark:ring-white/10"><small class="text-[12.5px] font-bold text-slate-500">{{ $t }}</small><b class="text-[26px] tabular-nums {{ $cls }}">{{ number_format($n) }}</b><small class="text-[12px] text-slate-500">{{ $d }}</small></span>
            @endforeach
        </div>

        <div class="overflow-x-auto rounded-2xl bg-white ring-1 ring-slate-200 dark:bg-white/5 dark:ring-white/10">
            <div class="grid min-w-[900px] grid-cols-[170px_120px_1fr_100px_100px_100px_100px_140px] bg-[#f6f8fa] px-4 py-2.5 text-[12.5px] font-bold text-slate-500 dark:bg-white/5"><span>Section</span><span>Oras</span><span>Nagbilang</span><span>Expected</span><span>Found</span><span>Moved</span><span>Missing</span><span>Needs office</span></div>
            @forelse ($rows as $r)
                <button type="button" wire:click="pick({{ $r['id'] }})" wire:key="c-{{ $r['id'] }}" @class(['grid w-full min-w-[900px] grid-cols-[170px_120px_1fr_100px_100px_100px_100px_140px] items-center border-t border-slate-100 px-4 py-3 text-left text-[14px] dark:border-white/10', 'bg-[#fff6d6] dark:bg-[#f6be00]/10' => $curId === $r['id']])>
                    <b>{{ $r['section'] }}</b><span class="tabular-nums">{{ $r['time'] }}</span><span class="truncate">{{ $r['by'] }}</span>
                    <span class="tabular-nums">{{ $r['expected'] }}</span><span class="tabular-nums">{{ $r['found'] }}</span><span class="tabular-nums">{{ $r['moved'] }}</span>
                    <span @class(['tabular-nums font-bold', 'text-[#d64236]' => is_numeric($r['missing']) && $r['missing'] > 0])>{{ $r['missing'] }}</span>
                    <span><span @class(['rounded-full px-2.5 py-0.5 text-[12.5px] font-extrabold', 'bg-[#fff1dc] text-[#8a5a00]' => $r['needOpen'], 'bg-[#17895e]/10 text-[#17895e]' => ! $r['needOpen']])>{{ $r['needOpen'] ? $r['needOpen'].' bukas' : ($r['needAll'] ? '✓ ayos na' : '0') }}</span></span>
                </button>
            @empty
                <p class="border-t border-slate-100 px-4 py-6 text-center text-[13.5px] text-slate-500">Walang count sa araw na ito. Sa Scan app: Count a section.</p>
            @endforelse
        </div>

        @if ($cur)
            <div class="flex flex-col gap-3 rounded-2xl bg-white p-5 ring-2 ring-[#f6be00] dark:bg-white/5">
                <div class="flex flex-wrap items-center gap-3">
                    <b class="text-[18px]">{{ $cur['section'] }} · {{ $cur['time'] }} · {{ $cur['by'] }}</b>
                    <span class="ml-auto flex flex-wrap gap-2">
                        @foreach (['need' => ['Needs office', $need->whereNull('resolved_at')->count(), true], 'found' => ['Found', $cur['found'], false], 'moved' => ['Moved', $cur['moved'], false], 'missing' => ['Missing', $missing->count(), true]] as $k => [$label, $badge, $warn])
                            <button type="button" wire:click="$set('tab', '{{ $k }}')" @class(['h-9 rounded-xl px-3.5 text-[13px] font-bold', 'bg-[#0e2433] text-white' => $tab === $k, 'bg-[#f6f8fa] ring-1 ring-slate-200 dark:bg-white/5' => $tab !== $k])>{{ $label }}<span @class(['ml-1.5 rounded-full px-1.5 text-[11px]', 'bg-[#d64236] text-white' => $warn && $badge, 'bg-slate-200 text-slate-600' => ! ($warn && $badge)])>{{ $badge }}</span></button>
                        @endforeach
                    </span>
                    @if ($xls['count'])<a href="{{ $xls['count'] }}" class="rounded-xl bg-[#17895e]/10 px-3.5 py-2 text-[13px] font-extrabold text-[#17895e]">⬇ Excel · count na ito</a>@endif
                </div>

                @if (in_array($tab, ['need', 'missing'], true))
                    @php($list = $tab === 'need' ? $need : $missing)
                    @forelse ($list as $f)
                        <div wire:key="f-{{ $f->id }}" @class(['flex flex-wrap items-center gap-4 rounded-xl px-4 py-3 ring-1', 'bg-[#17895e]/5 ring-[#17895e]/30' => ! $f->isOpen(), 'ring-slate-200 dark:ring-white/10' => $f->isOpen()])>
                            <span class="w-[110px] shrink-0"><b class="text-[14.5px]">{{ $f->code }}</b><small class="block text-[12px] text-slate-500">{{ $f->kind === 'missing' ? 'hindi na-scan' : 'na-scan '.$f->created_at?->format('g:i A').($f->scanner ? ' · '.$f->scanner->first_name : '') }}</small></span>
                            <span class="w-[230px] shrink-0 rounded-full px-2.5 py-1 text-center text-[12.5px] font-extrabold {{ $kindCls[$f->kind] ?? 'bg-slate-100' }}">{{ \App\Support\Boxes\CountFlags::label($f->kind) }}</span>
                            <span class="min-w-0 flex-1 text-[13.5px] text-slate-600 dark:text-slate-300">{{ $f->detail }}</span>
                            @if ($f->isOpen())
                                <span class="flex shrink-0 gap-2">
                                    @foreach (\App\Support\Boxes\CountFlags::actions($f) as $a => $label)
                                        <button type="button" wire:click="fix({{ $f->id }}, '{{ $a }}')" @if ($loop->last) wire:confirm="{{ $f->code }}: {{ $label }}?" @endif @class(['rounded-lg px-3 py-2 text-[12.5px] font-bold', 'bg-[#0e2433] text-white' => $loop->last, 'bg-[#f6f8fa] ring-1 ring-slate-200 dark:bg-white/5' => ! $loop->last])>{{ $label }}</button>
                                    @endforeach
                                </span>
                            @else
                                <span class="shrink-0 rounded-lg bg-[#17895e]/10 px-3 py-2 text-[12.5px] font-bold text-[#17895e]">✓ {{ \App\Support\Boxes\CountFlags::doneText($f) }}</span>
                            @endif
                        </div>
                    @empty
                        <p class="rounded-xl bg-[#f6f8fa] px-4 py-4 text-[13.5px] text-slate-500 dark:bg-white/5">{{ $tab === 'need' ? 'Walang kailangang ayusin sa count na ito. ✓' : ($cur['live'] ? 'Lalabas ang Missing kapag tapos na ang count (Finish sa Scan app).' : 'Walang Missing. ✓') }}</p>
                    @endforelse
                @else
                    @php($list = $tab === 'found' ? $found : $moved)
                    <div class="overflow-hidden rounded-xl ring-1 ring-slate-200 dark:ring-white/10">
                        <div class="grid grid-cols-[150px_1fr_220px_160px] bg-[#f6f8fa] px-4 py-2 text-[12.5px] font-bold text-slate-500 dark:bg-white/5"><span>Box</span><span>Receiver · lugar</span><span>{{ $tab === 'moved' ? 'Dati' : 'Section' }}</span><span>Nag-scan</span></div>
                        @forelse ($list as $r)
                            <div class="grid grid-cols-[150px_1fr_220px_160px] border-t border-slate-100 px-4 py-2.5 text-[13.5px] dark:border-white/10"><b>{{ $r['code'] }}</b><span>{{ $r['to'] }}</span><span @class(['text-slate-500' => $tab === 'found', 'font-bold text-[#17895e]' => $tab === 'moved'])>{{ $tab === 'moved' ? $r['was'].' → '.$cur['section'] : $cur['section'] }}</span><span class="text-slate-500">{{ $r['by'] }} · {{ $r['at'] }}</span></div>
                        @empty
                            <p class="border-t border-slate-100 px-4 py-4 text-[13.5px] text-slate-500">Wala.</p>
                        @endforelse
                    </div>
                @endif
                <p class="m-0 text-[12.5px] text-slate-500">{{ match ($tab) {
                    'need' => 'Bawat orange at red sa phone ay napupunta rito. Pindutin ang button para ayusin; naka-record kung sino at kailan. Walang nabubura.',
                    'found' => 'Lahat ng box na nakita sa section.',
                    'moved' => 'Kusang itinatama ng count ang section ng box.',
                    default => 'Nasa system bilang nasa section na ito, pero hindi na-scan.',
                } }}</p>
            </div>
        @endif
    @else
        <div class="flex flex-col gap-3 rounded-2xl bg-white p-5 ring-2 ring-[#f6be00] dark:bg-white/5">
            <div class="flex flex-wrap items-center gap-3">
                <span class="flex flex-col"><b class="text-[18px]">Hindi nabilang kahit saan</b><small class="text-[13px] text-slate-500">Nasa inventory ayon sa system (verified, hindi na-deliver, wala sa truck), pero hindi na-scan sa kahit anong count mula sa petsang ito.</small></span>
                <label class="ml-auto flex items-center gap-2 text-[13px] font-semibold">Mula: <input type="date" wire:model.live="since" class="h-10 rounded-xl border-0 bg-[#f6f8fa] px-3 ring-1 ring-slate-200 dark:bg-white/5"></label>
                <label class="flex items-center gap-2 text-[13px] font-semibold">Ilagay sa:
                    <select wire:model="foundSection" class="h-10 rounded-xl border-0 bg-[#f6f8fa] px-3 ring-1 ring-slate-200 dark:bg-white/5"><option value="">section…</option>@foreach ($sections as $s)<option value="{{ $s->id }}">Section {{ $s->code }}</option>@endforeach</select>
                </label>
                <a href="{{ $xls['nowhere'] }}" class="rounded-xl bg-[#17895e]/10 px-3.5 py-2 text-[13px] font-extrabold text-[#17895e]">⬇ Excel · listahang ito</a>
            </div>
            @if ($left->isNotEmpty())
                <span class="rounded-xl bg-[#f6f8fa] px-4 py-2.5 text-[13.5px] text-slate-600 dark:bg-white/5">⏳ Hindi pa tapos: <b>Section {{ $left->join(', ', ' at ') }}</b> pa ang hindi nabibilang. Puwedeng nasa mga section na iyon ang ilan sa mga box na ito, kaya huwag pa silang gawing Box issue.</span>
            @elseif ($nowhereN)
                <span class="rounded-xl bg-[#fde7e4] px-4 py-2.5 text-[13.5px] font-semibold text-[#a3241b]">✓ Nabilang na ang lahat ng section. Ang natitira rito ay ang tunay na Missing ng buong bodega.</span>
            @endif
            <div class="overflow-x-auto rounded-xl ring-1 ring-slate-200 dark:ring-white/10">
                <div class="grid min-w-[980px] grid-cols-[130px_1fr_180px_180px_340px] bg-[#f6f8fa] px-4 py-2 text-[12.5px] font-bold text-slate-500 dark:bg-white/5"><span>Box</span><span>Receiver · lugar</span><span>Container</span><span>Huling galaw</span><span>Gawin</span></div>
                @forelse ($nowhere as $b)
                    <div wire:key="n-{{ $b->id }}" class="grid min-w-[980px] grid-cols-[130px_1fr_180px_180px_340px] items-center border-t border-slate-100 px-4 py-2.5 text-[13.5px] dark:border-white/10">
                        <b>{{ $b->invoice }}</b><span class="truncate">{{ $b->receiver_name }} · {{ $b->receiver_city }}</span><span class="text-slate-500">{{ $b->container?->container_no }}</span><span class="text-slate-500">{{ \App\Support\Boxes\SectionCounts::lastMove($b) }}</span>
                        <span class="flex gap-2"><button type="button" wire:click="fixNowhere({{ $b->id }}, 'found')" class="rounded-lg bg-[#f6f8fa] px-3 py-1.5 text-[12.5px] font-bold ring-1 ring-slate-200 dark:bg-white/5">Nakita · ilagay sa section</button><button type="button" wire:click="fixNowhere({{ $b->id }}, 'issue')" wire:confirm="{{ $b->invoice }}: gumawa ng Box issue · missing?" class="rounded-lg bg-[#0e2433] px-3 py-1.5 text-[12.5px] font-bold text-white">Box issue · missing</button></span>
                    </div>
                @empty
                    <p class="border-t border-slate-100 px-4 py-6 text-center text-[13.5px] text-slate-500">Nabilang na ang lahat ng box sa inventory mula sa petsang ito. ✓</p>
                @endforelse
            </div>
            @if ($nowhereN > $nowhere->count())<small class="text-[12.5px] text-slate-500">Ipinapakita ang unang {{ $nowhere->count() }} sa {{ number_format($nowhereN) }}. Nasa Excel ang lahat.</small>@endif
            <p class="m-0 text-[12.5px] text-slate-500">Ang “Nakita · ilagay sa section” ay para sa box na nakita sa labas ng count (halimbawa, nasa loading area). Piliin ang section sa itaas. May record ang bawat pagpili: sino at kailan.</p>
        </div>
    @endif
</div>
</x-filament-panels::page>
