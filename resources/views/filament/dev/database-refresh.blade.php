<x-filament-panels::page>
@php
    $d = $p['data'] ?? [];
    $st = $p['status'] ?? null;
    $good = $st === 'done';
    $failed = in_array($st, ['failed', 'rolled_back'], true);
    $finished = $good || $failed;
@endphp
<div class="flex flex-col gap-5 text-[#0e2433] dark:text-white" @if ($running) wire:poll.2s @endif>
    @if (! $supported)
        <div class="rounded-2xl bg-[#f6f8fa] px-5 py-4 text-[14px] ring-1 ring-slate-200 dark:bg-white/5">{{ $whyNot }}</div>
    @else
    <div class="flex flex-wrap items-center gap-2">
        <small class="text-[13.5px] text-slate-500">Buong kopya ng luma papunta sa bago. Hindi binabago ang luma. May backup muna, at ibinabalik ang dati kapag may error.</small>
        <span class="ml-auto flex gap-2">
            @foreach (['test' => 'Test refresh', 'final' => 'Huling refresh (paglipat)'] as $k => $t)
                <button type="button" wire:click="$set('mode', '{{ $k }}')" @class(['h-9 rounded-xl px-3 text-[12.5px] font-bold', 'bg-[#0e2433] text-white' => $mode === $k, 'bg-[#f6f8fa] ring-1 ring-slate-200 dark:bg-white/5' => $mode !== $k])>{{ $t }}</button>
            @endforeach
        </span>
    </div>

    <div class="flex flex-col items-stretch gap-4 md:flex-row">
        <div class="flex flex-1 flex-col gap-1.5 rounded-2xl bg-white p-5 ring-1 ring-slate-200 dark:bg-white/5 dark:ring-white/10">
            <span class="flex flex-wrap items-center gap-2"><b class="text-[17px]">Luma · {{ $src['site'] ?? 'hindi makita' }}</b><span class="rounded-full bg-[#f6f8fa] px-2.5 py-0.5 text-[12px] font-extrabold ring-1 ring-slate-200 dark:bg-white/5">binabasa lang</span></span>
            <span class="font-mono text-[13.5px]">{{ $src['db'] ?? '—' }}</span>
            <small class="text-[13px] text-slate-500">{{ $src ? 'Nakita sa '.$src['path'].'/.env' : 'Walang nakitang lumang site sa tabi ng site na ito (folder na may .env, artisan at table na invoices).' }}</small>
        </div>
        <div class="hidden w-[110px] shrink-0 flex-col items-center justify-center text-center md:flex"><span class="text-[30px] text-slate-400">→</span><small class="text-[12px] font-bold text-slate-500">buong kopya</small></div>
        <div @class(['flex flex-1 flex-col gap-1.5 rounded-2xl p-5 ring-1', 'bg-[#17895e]/5 ring-[#17895e]/30' => $good, 'bg-white ring-slate-200 dark:bg-white/5 dark:ring-white/10' => ! $good])>
            <span class="flex flex-wrap items-center gap-2"><b class="text-[17px]">Bago · {{ $dst['site'] }}</b><span @class(['rounded-full px-2.5 py-0.5 text-[12px] font-extrabold', 'bg-[#17895e] text-white' => $good, 'bg-[#fff1dc] text-[#8a5a00]' => $testMode && ! $good, 'bg-[#f6f8fa] ring-1 ring-slate-200 dark:bg-white/5' => ! $good && ! $testMode])>{{ $good ? '✓ bagong kopya' : ($testMode ? 'test mode' : ($last ? 'kopya noong '.$last->updated_at->format('M j') : 'wala pang refresh')) }}</span></span>
            <span class="font-mono text-[13.5px]">{{ $dst['db'] }}</span>
            <small class="text-[13px] text-slate-500">{{ $testMode ? 'Test mode: naka-pause ang Connections at ang SMS hanggang sa huling refresh.' : 'Ang database ng bagong system.' }}@if ($testMode) <a href="{{ \App\Filament\Dev\Pages\SystemStatus::getUrl() }}" class="font-bold text-[#0e2433] underline dark:text-white">I-off sa System status</a>@endif</small>
        </div>
    </div>

    @if ($cmp)
        <div class="flex flex-col gap-2">
            <b class="text-[16px]">{{ $good ? 'Paghahambing pagkatapos ng refresh' : 'Ano ang bago sa luma (madadala ng refresh)' }}</b>
            <div class="overflow-x-auto rounded-xl ring-1 ring-slate-200 dark:ring-white/10">
                <table class="w-full min-w-[640px] text-left text-[13.5px]"><thead class="bg-[#f6f8fa] text-[12.5px] text-slate-500 dark:bg-white/5"><tr><th class="px-4 py-2.5">Table</th><th class="px-4 py-2.5">Luma ({{ $src['db'] ?? '' }})</th><th class="px-4 py-2.5">Bago ({{ $dst['db'] }})</th><th class="px-4 py-2.5">{{ $good ? 'Resulta' : 'Pagkakaiba' }}</th></tr></thead>
                <tbody>
                    @foreach (\App\Support\Dev\DbRefresh::COMPARE as $k => $label)
                        @php($a = $cmp[$k]['a'] ?? null)
                        @php($b = $cmp[$k]['b'] ?? null)
                        <tr class="border-t border-slate-100 dark:border-white/10"><td class="px-4 py-2.5 font-bold">{{ $label }}</td><td class="px-4 py-2.5 tabular-nums">{{ $a === null ? '—' : number_format($a) }}</td><td class="px-4 py-2.5 tabular-nums">{{ number_format($b) }}</td>
                            <td @class(['px-4 py-2.5 font-bold', 'text-[#17895e]' => $a === $b, 'text-[#b97412]' => $a !== $b])>{{ $a === $b ? '✓ tugma' : (($a - $b > 0 ? '+' : '').number_format($a - $b).($good ? ' · hindi tugma' : ' madadala')) }}</td></tr>
                    @endforeach
                    <tr class="border-t border-slate-100 dark:border-white/10"><td class="px-4 py-2.5 font-bold">Pinakabagong box</td><td class="px-4 py-2.5">{{ $cmp['newest']['a'] ? \Illuminate\Support\Carbon::parse($cmp['newest']['a'])->format('M j · g:i A') : '—' }}</td><td class="px-4 py-2.5">{{ $cmp['newest']['b'] ? \Illuminate\Support\Carbon::parse($cmp['newest']['b'])->format('M j · g:i A') : '—' }}</td><td></td></tr>
                </tbody></table>
            </div>
        </div>
    @endif

    @if ($locked)
        <div class="flex items-center gap-3 rounded-2xl bg-[#0b1620] px-5 py-4 text-white"><span class="text-[20px]">🔒</span><span class="flex flex-col"><b>Naka-lock na ang refresh</b><small class="text-slate-300">Tapos na ang huling refresh (paglipat). Totoong trabaho na ang nasa {{ $dst['db'] }}, kaya hindi na ito mabubura ng refresh.</small></span></div>
    @elseif ($mode === 'final' && ! $ready)
        <div class="flex flex-col gap-2 rounded-2xl bg-[#f6f8fa] p-5 ring-1 ring-slate-300 dark:bg-white/5">
            <span class="flex items-center gap-3"><span class="grid size-10 place-items-center rounded-full bg-[#0e2433] text-[16px] text-white">🔒</span><span class="flex flex-col"><b class="text-[16px]">Hindi pa puwede ang huling refresh</b><small class="text-[13px] text-slate-500">Tapusin muna ang setup: walang Kulang at walang Mali, at tapos ang Test run.</small></span></span>
            @foreach ($blockers as $b)
                <a href="{{ \App\Filament\Dev\Pages\SetupGuide::getUrl(['sel' => $b['step']]) }}" class="flex items-center gap-3 rounded-lg bg-white px-3 py-2 text-[13.5px] ring-1 ring-slate-200 dark:bg-white/5"><b @class(['text-[#d64236]' => $b['k'] === 'bad', 'text-[#b97412]' => $b['k'] === 'miss'])>{{ $b['k'] === 'bad' ? '✗ Mali' : '! Kulang' }}</b><span class="flex-1">{{ $b['t'] }}</span><span class="font-bold">Ayusin ›</span></a>
            @endforeach
            @if (! $testrun)<a href="{{ \App\Filament\Dev\Pages\SetupGuide::getUrl(['sel' => 'testrun']) }}" class="flex items-center gap-3 rounded-lg bg-white px-3 py-2 text-[13.5px] ring-1 ring-slate-200 dark:bg-white/5"><b class="text-slate-500">! Hindi pa</b><span class="flex-1">Test run: isang container hanggang customer</span><span class="font-bold">Ayusin ›</span></a>@endif
        </div>
    @endif

    @if (! $locked && ! $running && ! $asking && ! $finished && ($mode === 'test' || $ready))
        <div class="flex flex-wrap items-center gap-4 rounded-2xl bg-[#fff6d6] px-5 py-4 ring-1 ring-[#f6be00] dark:bg-[#f6be00]/10">
            <span class="flex flex-col"><b class="text-[16px]">{{ $last ? 'Huling refresh: '.$last->updated_at->format('M j · g:i A') : 'Wala pang refresh' }}</b><small class="text-[13px]">{{ $mode === 'test' && $blockers->isNotEmpty() ? 'May babala: '.$blockers->count().'+ Kulang o Mali sa Setup guide, pero puwede ang test refresh.' : ($mode === 'final' ? 'Huling refresh: pagkatapos nito, ititigil ang lumang system at naka-lock na ito.' : 'Puwede ang test refresh kahit kailan.') }}</small></span>
            <button type="button" wire:click="ask" @disabled(! $src) class="ml-auto h-11 rounded-xl bg-[#0e2433] px-5 text-[14px] font-black text-white disabled:opacity-40">{{ $mode === 'final' ? 'Huling refresh' : 'I-refresh ngayon' }}</button>
        </div>
    @endif

    @if ($asking && ! $running && ! $locked)
        <div class="flex flex-col gap-3 rounded-2xl bg-[#fff6f5] p-5 ring-2 ring-[#d64236] dark:bg-white/5">
            <b class="text-[17px]">I-refresh ang {{ $dst['db'] }}?</b>
            <span class="text-[14px]">Papalitan ang laman ng {{ $dst['db'] }} ng kopya ng {{ $src['db'] ?? '' }} ngayon. Mawawala ang mga test (trip, scan, count) na ginawa sa bago{{ $last ? ' mula '.$last->updated_at->format('M j') : '' }}.</span>
            <label class="flex cursor-pointer items-start gap-3 rounded-xl bg-white px-4 py-3 ring-1 ring-slate-200 dark:bg-white/5"><input type="checkbox" wire:model="keep" class="mt-1 size-4 rounded"><span class="flex flex-col"><b class="text-[14px]">Itago ang settings ng bagong system</b><small class="text-[12.5px] text-slate-500">Warehouse sections, Routes, Box sizes, Aging, Hub areas, Coverage, Ports, Hub counts, Photo storage, Help guides, Connections, at mga setting sa Admin. Hindi kasama ang SMS at ang mga test na box, trip at scan.</small></span></label>
            <label class="flex cursor-pointer items-start gap-3 rounded-xl bg-white px-4 py-3 ring-1 ring-slate-200 dark:bg-white/5"><input type="checkbox" wire:model="dl" class="mt-1 size-4 rounded"><span class="flex flex-col"><b class="text-[14px]">Ipakita ang download ng .sql ng {{ $dst['db'] }} pagkatapos ng backup</b><small class="text-[12.5px] text-slate-500">May backup din sa server, kusa (huling 5). Ito ay dagdag na kopya sa computer mo.</small></span></label>
            <span class="flex gap-2"><button type="button" wire:click="cancel" class="rounded-xl bg-white px-4 py-2.5 text-[13.5px] font-bold ring-1 ring-slate-200 dark:bg-white/5">Huwag na</button><button type="button" wire:click="start" wire:confirm="Simulan ang refresh ng {{ $dst['db'] }}?" class="rounded-xl bg-[#d64236] px-5 py-2.5 text-[13.5px] font-black text-white">Simulan ang refresh</button></span>
        </div>
    @endif

    @if ($p)
        <div @class(['flex flex-col gap-2 rounded-2xl p-5 ring-1', 'bg-[#17895e]/5 ring-[#17895e]/30' => $good, 'bg-[#fde7e4]/40 ring-[#d64236]/30' => $failed, 'bg-white ring-slate-200 dark:bg-white/5 dark:ring-white/10' => ! $finished])>
            <div class="flex flex-wrap items-center gap-3">
                <b class="text-[17px]">{{ $good ? '✓ Tapos ang refresh' : ($st === 'rolled_back' ? '✗ Hindi natuloy · ibinalik ang dati' : ($failed ? '✗ Hindi natuloy' : 'Tumatakbo ang refresh…')) }}</b>
                <small class="text-[13px] text-slate-500">{{ $failed ? ($d['error'] ?? '') : ($good ? 'Puwede nang mag-test.' : 'Puwedeng isara ang page · may record sa History') }}</small>
                @if ($finished)<button type="button" wire:click="startOver" class="ml-auto rounded-xl bg-[#f6f8fa] px-4 py-2 text-[13px] font-bold ring-1 ring-slate-200 dark:bg-white/5">Balik sa simula</button>@endif
            </div>
            @php($doneKeys = array_keys($d['steps'] ?? []))
            @foreach ($steps as $k => [$t, $sub])
                @php($ok = isset($d['steps'][$k]))
                @php($now = ! $finished && ! $ok && $k === (array_keys($steps)[count($doneKeys)] ?? null))
                <div @class(['flex items-center gap-3 rounded-xl px-4 py-2 ring-1', 'bg-[#17895e]/5 ring-[#17895e]/25' => $ok, 'bg-[#fff6d6] ring-[#f6be00]' => $now, 'ring-slate-200 dark:ring-white/10' => ! $ok && ! $now, 'opacity-60' => $failed && ! $ok])>
                    <span @class(['grid size-7 shrink-0 place-items-center rounded-full text-[12.5px] font-black', 'bg-[#17895e] text-white' => $ok, 'bg-[#f6be00] text-[#0e2433]' => $now, 'bg-slate-100 text-slate-500' => ! $ok && ! $now])>{{ $ok ? '✓' : ($now ? '…' : ($failed ? '–' : $loop->iteration)) }}</span>
                    <span class="flex min-w-0 flex-1 flex-col"><b class="text-[14px]">{{ $t }}</b><small class="text-[12.5px] text-slate-500">{{ $d['steps'][$k]['note'] ?? $sub }}</small></span>
                    <span class="shrink-0 font-mono text-[12.5px] text-slate-500">{{ $d['steps'][$k]['at'] ?? '' }}</span>
                    @if ($k === 'backup' && $ok && $dl && ! empty($d['backup']))<button type="button" wire:click="download('{{ $d['backup'] }}')" class="shrink-0 rounded-lg bg-[#17895e] px-3 py-1.5 text-[12.5px] font-bold text-white">⬇ .sql</button>@endif
                </div>
            @endforeach
            @if ($st === 'rolled_back')<div class="flex items-center gap-3 rounded-xl bg-[#fff1dc] px-4 py-2 text-[13.5px] ring-1 ring-[#f0a93b]/50"><b>↺ Ibinalik ang dating {{ $dst['db'] }}</b> mula sa backup. Walang nasira. Ipadala ang pulang text.</div>@endif
        </div>
    @endif

    <div class="grid gap-4 md:grid-cols-2">
        <div class="flex flex-col gap-2 rounded-2xl bg-white p-5 ring-1 ring-slate-200 dark:bg-white/5 dark:ring-white/10">
            <b class="text-[16px]">History</b>
            @forelse ($history as $h)
                <span class="flex flex-wrap items-center gap-3 rounded-lg bg-[#f6f8fa] px-3 py-2 text-[13px] ring-1 ring-slate-200 dark:bg-white/5"><b class="w-[130px] shrink-0">{{ $h->created_at->format('M j · g:i A') }}</b>
                    <span @class(['w-[90px] shrink-0 font-extrabold', 'text-[#17895e]' => $h->status === 'done', 'text-[#b97412]' => in_array($h->status, ['rolled_back', 'running'], true), 'text-[#d64236]' => $h->status === 'failed'])>{{ ['done' => '✓ Tapos', 'rolled_back' => '↺ Ibinalik', 'failed' => '✗ Bigo', 'running' => '… Tumatakbo'][$h->status] ?? $h->status }}</span>
                    <span class="text-slate-600 dark:text-slate-300">{{ ! empty($h->data['final']) ? 'Huling refresh · ' : '' }}{{ isset($h->data['compare']['invoices']['b']) ? number_format($h->data['compare']['invoices']['b']).' box' : ($h->data['error'] ?? '') }}</span>
                    @if (! empty($h->data['backup']) && \App\Support\Dev\DbRefresh::backupPath($h->data['backup']))<button type="button" wire:click="download('{{ $h->data['backup'] }}')" class="ml-auto font-bold text-[#17895e]">⬇ .sql</button>@endif
                </span>
            @empty
                <span class="text-[13px] text-slate-500">Wala pa.</span>
            @endforelse
        </div>
        <div class="flex flex-col gap-2 rounded-2xl bg-[#0b1620] p-5 text-white">
            <b class="text-[15px]">Walang configuration</b>
            @foreach (['Binabasa ang database ng luma at bago mula sa .env nila', 'Backup ng bago bago palitan (huling 5 ang itinatago)', 'Paghahambing ng luma at bago, kusa', 'Ibinabalik ang dati kapag may error, kusa', 'Test refresh: naka-pause ang Connections at SMS; huling refresh: tuloy na ulit'] as $t)
                <span class="text-[13.5px] text-slate-300">✓ {{ $t }}</span>
            @endforeach
            <span class="pt-1 font-mono text-[12.5px] text-slate-400">o sa SSH: bash refresh-db.sh</span>
        </div>
    </div>
    @endif
</div>
</x-filament-panels::page>
