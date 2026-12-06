<x-filament-panels::page>
@php($card = 'flex flex-col gap-3 rounded-2xl bg-white p-5 ring-1 ring-slate-200 dark:bg-white/5 dark:ring-white/10')
<div class="grid gap-5 text-[#0e2433] xl:grid-cols-[1.1fr_1fr] dark:text-white" @if ($running || ($restoreStatus['state'] ?? '') === 'running') wire:poll.3s @endif>
    {{-- the steps --}}
    <section class="{{ $card }}">
        <span class="flex flex-wrap items-center gap-3"><b class="text-[18px]">Mga hakbang</b>
            <span @class(['rounded-full px-3 py-1 text-[12.5px] font-black', 'bg-[#e6f6ee] text-[#17895e]' => $nDone === count($steps), 'bg-[#fff1dc] text-[#8a5a00]' => $nDone < count($steps)])>{{ $nDone === count($steps) ? '✓ Tapos ang paglipat' : $nDone.' / '.count($steps).' tapos' }}</span>
            <small class="text-[12.5px] text-slate-500">Isa-isa: bubukas ang bawat hakbang kapag tapos ang nauna.</small></span>
        @foreach ($steps as $s)
            <div wire:key="st-{{ $s['k'] }}" @class(['flex flex-col gap-2 rounded-xl px-4 py-3 ring-1', 'bg-[#e6f6ee]/50 ring-[#31c46c]/30 dark:bg-[#17895e]/10' => $s['done'], 'ring-[#f6be00] bg-white dark:bg-white/5' => $s['open'], 'bg-white ring-slate-200 dark:bg-white/5 dark:ring-white/10' => ! $s['done'] && ! $s['open']])>
                <span class="flex items-center gap-4">
                    <span @class(['grid size-9 shrink-0 place-items-center rounded-full text-[14px] font-black', 'bg-[#31c46c] text-white' => $s['done'], 'bg-[#f6be00] text-[#0e2433]' => $s['open'], 'bg-slate-200 text-slate-500 dark:bg-white/10' => ! $s['done'] && ! $s['open']])>{{ $s['done'] ? '✓' : $s['n'] }}</span>
                    <span class="flex min-w-0 flex-1 flex-col"><b class="text-[14.5px]">{{ $s['n'] }}. {{ $s['t'] }}</b>
                        <small class="text-[12.5px] text-slate-500">{{ $s['k'] === 'test' && $testAt ? 'Huling test refresh: '.$testAt->format('M j, g:i A').' · ' : '' }}{{ $s['done'] && $s['done'] !== 'auto' ? 'Tapos: '.\Illuminate\Support\Carbon::parse($s['done'])->format('M j, g:i A') : $s['d'] }}</small></span>
                    @if ($s['open'])
                        @switch($s['k'])
                            @case('setup') <a href="{{ $setupUrl }}" class="shrink-0 rounded-lg bg-[#0e2433] px-4 py-2 text-[13px] font-black text-white dark:bg-white dark:text-[#0e2433]">Buksan ang Setup guide</a> @break
                            @case('test') <a href="{{ $refreshUrl }}" class="shrink-0 rounded-lg bg-[#0e2433] px-4 py-2 text-[13px] font-black text-white dark:bg-white dark:text-[#0e2433]">Database refresh</a> @break
                            @case('final') <a href="{{ $refreshUrl }}" class="shrink-0 rounded-lg bg-[#e5483b] px-4 py-2 text-[13px] font-black text-white">Final refresh</a> @break
                            @case('tell') @break
                            @default <button type="button" wire:click="doStep('{{ $s['k'] }}')" @if (in_array($s['k'], ['freeze', 'open'], true)) wire:confirm="{{ $s['k'] === 'freeze' ? 'Naka-read-only na ba ang lumang site sa Plesk?' : 'Buksan na ang bagong system para sa lahat?' }}" @endif class="shrink-0 rounded-lg bg-[#0e2433] px-4 py-2 text-[13px] font-black text-white dark:bg-white dark:text-[#0e2433]">{{ ['freeze' => 'Tapos ko na', 'compare' => 'Paghambingin', 'open' => 'Buksan', 'watch' => 'Tapos'][$s['k']] ?? 'Gawin' }}</button>
                        @endswitch
                    @elseif (! $s['done'])
                        <small class="shrink-0 rounded-lg bg-slate-100 px-3 py-2 text-[12.5px] font-bold text-slate-400 dark:bg-white/10">🔒 Pagkatapos ng nauna</small>
                    @endif
                </span>
                @if ($s['k'] === 'tell' && $s['open'])
                    <textarea wire:model="tellText" rows="4" class="rounded-xl border-0 bg-[#f6f8fa] px-4 py-3 text-[14px] ring-1 ring-slate-200 dark:bg-white/5 dark:ring-white/10"></textarea>
                    <button type="button" wire:click="doStep('tell')" wire:confirm="Ipadala ang anunsyo sa lahat ng tao?" class="self-start rounded-lg bg-[#f6be00] px-4 py-2 text-[13px] font-black text-[#0e2433]">📢 Ipadala sa lahat</button>
                @endif
                @if ($s['k'] === 'final' && $running)
                    @php($last = collect($running['data']['steps'] ?? [])->keys()->last())
                    <span class="flex items-center gap-2 text-[13px] text-[#1d5bbf]"><span class="size-2.5 animate-pulse rounded-full bg-[#1877f2]"></span>Kinokopya… {{ $last ? 'huling natapos: '.$last : '' }} · huwag isara ang page</span>
                @endif
            </div>
        @endforeach
    </section>

    <div class="flex flex-col gap-5">
        <section class="{{ $card }}">
            <span class="flex items-center"><b class="text-[16px]">Paghahambing ng bilang: luma vs bago</b><small class="ml-auto text-[12.5px] text-slate-500">{{ $compare ? 'Ginawa '.\Illuminate\Support\Carbon::parse($compare['at'])->format('M j, g:i A') : 'Lalabas pagkatapos ng hakbang 6' }}</small></span>
            @if ($compare)
                <div class="grid grid-cols-[1.6fr_1fr_1fr_0.9fr] gap-x-4 gap-y-1.5 text-[13.5px]"><b class="text-slate-400">Talaan</b><b class="text-slate-400">Luma</b><b class="text-slate-400">Bago</b><b class="text-slate-400">Resulta</b>
                    @foreach ($compare['r'] as $k => $r)
                        @php($same = $r['a'] !== null && (string) $r['a'] === (string) $r['b'])
                        <span>{{ $labels[$k] ?? $k }}</span><span class="font-mono">{{ is_numeric($r['a']) ? number_format($r['a']) : ($r['a'] ?? '—') }}</span><span class="font-mono">{{ is_numeric($r['b']) ? number_format($r['b']) : ($r['b'] ?? '—') }}</span><b @class(['text-[#17895e]' => $same, 'text-[#d64236]' => ! $same])>{{ $same ? '✓ pareho' : '✕ iba' }}</b>
                    @endforeach
                </div>
            @endif
        </section>
        <section class="{{ $card }}">
            <b class="text-[16px]">Kapag may problema: ibalik</b>
            <span class="flex gap-2 text-[14px]"><b class="w-6 shrink-0">1</b><span>May backup ang bago bago ang Final refresh{{ $backup ? ' ('.$backup.')' : '' }}. Ibabalik ito ng pindutan sa ibaba (lahat ng table ay papalitan).</span></span>
            <span class="flex gap-2 text-[14px]"><b class="w-6 shrink-0">2</b><span>Hindi ginagalaw ng paglipat ang lumang database: buksan lang ulit ang lumang site (alisin ang read-only sa Plesk).</span></span>
            <span class="flex gap-2 text-[14px]"><b class="w-6 shrink-0">3</b><span>📢 Anunsyo sa lahat: “Bumalik muna tayo sa lumang system.”</span></span>
            <span class="flex gap-2 text-[14px]"><b class="w-6 shrink-0">4</b><span>Pagkatapos ayusin, puwedeng ulitin ang paglipat: bukas na ulit ang refresh pagkatapos ibalik.</span></span>
            @if ($restoreStatus)
                <small @class(['rounded-lg px-3 py-2 text-[12.5px] font-bold', 'bg-[#e7f0ff] text-[#1d5bbf]' => $restoreStatus['state'] === 'running', 'bg-[#e6f6ee] text-[#17895e]' => $restoreStatus['state'] === 'done', 'bg-[#fde7e4] text-[#a3241b]' => $restoreStatus['state'] === 'failed'])>
                    {{ ['running' => 'Ibinabalik…', 'done' => '✓ Naibalik', 'failed' => '✕ Hindi naibalik: '.($restoreStatus['error'] ?? '')][$restoreStatus['state']] ?? '' }} · {{ $restoreStatus['file'] }} · {{ \Illuminate\Support\Carbon::parse($restoreStatus['at'])->format('M j, g:i A') }}</small>
            @endif
            <button type="button" wire:click="restore" wire:confirm="Papalitan ang LAHAT ng table ng bagong database ng backup bago ang Final refresh. Sigurado?" @disabled(! $backup) class="self-start rounded-lg bg-[#fde7e4] px-4 py-2 text-[13px] font-black text-[#a3241b] disabled:opacity-40">↩ Ibalik sa backup</button>
        </section>
        <section class="{{ $card }}">
            <b class="text-[16px]">Talaan ng ginawa</b>
            @forelse ($log as $e)
                <span class="flex gap-3 font-mono text-[12.5px]"><span class="text-slate-400">{{ $e->created_at->format('M j g:i A') }}</span><span>{{ str_replace('cutover.', '', $e->kind) }} · {{ $e->status }} · {{ $e->user?->first_name }}</span></span>
            @empty
                <small class="text-[13px] text-slate-500">Wala pang ginagawa. Simulan sa hakbang 1.</small>
            @endforelse
        </section>
    </div>
</div>
</x-filament-panels::page>
