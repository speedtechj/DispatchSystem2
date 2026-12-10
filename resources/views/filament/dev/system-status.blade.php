<x-filament-panels::page>
<div class="flex flex-col gap-5 text-[#0e2433] dark:text-white">
    @php
        $label = ['system_off' => ['OFF', 'text-[#d64236]'], 'system_on' => ['ON', 'text-[#17895e]'], 'system_pending' => ['MAMAYA', 'text-[#b97412]'], 'system_test_on' => ['TEST ON', 'text-[#b97412]'], 'system_test_off' => ['TEST OFF', 'text-[#17895e]']];
    @endphp
    <div @class(['flex flex-wrap items-center gap-4 rounded-2xl px-5 py-4 ring-1', 'bg-[#fde7e4] ring-[#d64236]/40' => $off, 'bg-[#fff1dc] ring-[#f0a93b]/50' => $pending, 'bg-[#17895e]/8 ring-[#17895e]/30' => ! $off && ! $pending])>
        <span @class(['grid size-12 shrink-0 place-items-center rounded-full text-[20px] font-black text-white', 'bg-[#d64236]' => $off, 'bg-[#f0a93b]' => $pending, 'bg-[#17895e]' => ! $off && ! $pending])>{{ $off ? '■' : ($pending ? '…' : '✓') }}</span>
        <span class="flex min-w-0 flex-1 flex-col">
            <b class="text-[20px] font-black">{{ $off ? 'Naka-OFF ang buong system' : ($pending ? 'Mag-o-off pagkatapos ng mga trip ngayong araw' : 'Normal · bukas ang lahat') }}</b>
            <small class="text-[13.5px]">
                @if ($off || $pending)
                    Mula {{ \Illuminate\Support\Carbon::parse($state['at'])->format('M j, g:i A') }} · dahilan: {{ $state['reason'] }}{{ $pending ? ' · '.$road['trips'].' trip pa ang nasa daan' : '' }}
                @else
                    Admin, Warehouse, Company, Scan app, Driver app, at ang scheduler: tumatakbo lahat.
                @endif
            </small>
        </span>
        @if ($off || $pending)
            <button type="button" wire:click="turnOn" wire:confirm="Buksan ulit ang buong system?" class="h-11 rounded-xl bg-[#17895e] px-5 text-[14px] font-black text-white">{{ $pending ? 'Huwag nang i-off' : 'I-on ulit ang system' }}</button>
        @elseif (! $asking)
            <button type="button" wire:click="ask" class="h-11 rounded-xl bg-[#d64236] px-5 text-[14px] font-black text-white">I-off ang buong system</button>
        @endif
    </div>

    {{-- Part 71 (board 106): Test mode --}}
    <div @class(['flex flex-wrap items-start gap-4 rounded-2xl px-5 py-4 ring-1', 'bg-[#fff1dc] ring-[#f0a93b]/50' => $testMode, 'bg-white ring-slate-200 dark:bg-white/5 dark:ring-white/10' => ! $testMode])>
        <span @class(['grid size-12 shrink-0 place-items-center rounded-full text-[20px] font-black text-white', 'bg-[#d98a00]' => $testMode, 'bg-[#17895e]' => ! $testMode])>{{ $testMode ? '⏸' : '▶' }}</span>
        <span class="flex min-w-0 flex-1 flex-col gap-1">
            <span class="flex items-center gap-2"><b class="text-[19px] font-black">Test mode</b><span @class(['rounded-full px-2.5 py-0.5 text-[12px] font-extrabold', 'bg-[#d98a00] text-white' => $testMode, 'bg-slate-200 text-slate-700' => ! $testMode])>{{ $testMode ? 'ON' : 'OFF' }}</span></span>
            <small class="text-[13.5px]">{{ $testMode ? 'Hindi nagpapadala ng status sa mga consolidator at ng SMS, para hindi makarating sa kanila ang test data.' : 'Tuloy ang pagpapadala ng status sa mga consolidator at ng SMS: totoong trabaho.' }}</small>
            <span class="flex flex-wrap gap-2 pt-1 text-[12.5px] font-bold">
                <span class="rounded-lg bg-white/80 px-2.5 py-1 ring-1 ring-black/10 dark:bg-white/10">{{ $holding['links'] }} {{ \Illuminate\Support\Str::plural('connection', $holding['links']) }} {{ $testMode ? 'waiting' : 'running' }}</span>
                <span class="rounded-lg bg-white/80 px-2.5 py-1 ring-1 ring-black/10 dark:bg-white/10">{{ $holding['hold'] }} in hold · {{ $holding['waiting'] }} waiting</span>
                <span class="rounded-lg bg-white/80 px-2.5 py-1 ring-1 ring-black/10 dark:bg-white/10">SMS {{ $testMode ? 'paused' : 'on' }}</span>
            </span>
            @if ($testMode && $testSince)<small class="text-[12px] text-slate-500">Naka-ON mula {{ \Illuminate\Support\Carbon::parse($testSince)->format('M j · g:i A') }}</small>@endif
        </span>
        @if ($testMode)
            <button type="button" wire:click="$set('askTest', true)" class="h-11 self-center rounded-xl bg-[#0e2433] px-5 text-[14px] font-black text-white">I-off ang Test mode</button>
        @else
            <button type="button" wire:click="testOn" wire:confirm="I-on ulit ang Test mode? Hihinto ang pagpapadala ng status at SMS." class="h-11 self-center rounded-xl bg-white px-5 text-[14px] font-black ring-1 ring-slate-300 dark:bg-white/5">I-on ulit ang Test mode</button>
        @endif
    </div>
    @if ($askTest && $testMode)
        <div class="flex flex-col gap-3 rounded-2xl bg-white p-5 ring-2 ring-[#f6be00] dark:bg-white/5">
            <b class="text-[17px]">I-off ang Test mode?</b>
            <span class="text-[14px] text-slate-600 dark:text-slate-300">Gawin ito kapag totoong trabaho na ang ginagawa sa bagong system.</span>
            <ul class="m-0 flex list-disc flex-col gap-1 pl-5 text-[14px]">
                <li>Tuloy ang pagpapadala sa <b>{{ $holding['links'] }} {{ \Illuminate\Support\Str::plural('connection', $holding['links']) }}</b>.</li>
                <li>Maipapadala sa CMS nila ang <b>{{ $holding['hold'] + $holding['waiting'] }} status</b> sa susunod na minuto, at makikita ng mga customer nila.</li>
                <li>Tuloy ulit ang <b>SMS</b> sa mga customer.</li>
                <li>Kapag nag-Test refresh ulit, babalik ang Test mode.</li>
            </ul>
            <label class="flex items-center gap-3 rounded-xl bg-[#fff8e6] px-4 py-3 text-[14px] font-bold ring-1 ring-[#f3d58a] dark:bg-white/5"><input type="checkbox" wire:model.live="realWork"> Totoong trabaho na ang mga scan sa bagong system</label>
            <span class="flex justify-end gap-2"><button type="button" wire:click="$set('askTest', false)" class="rounded-xl bg-white px-4 py-2.5 text-[13.5px] font-bold ring-1 ring-slate-200 dark:bg-white/5">Cancel</button><button type="button" wire:click="testOff" @disabled(! $realWork) class="rounded-xl bg-[#0e2433] px-5 py-2.5 text-[13.5px] font-black text-white disabled:opacity-40">I-off ang Test mode</button></span>
        </div>
    @endif

    @if ($asking && ! $off && ! $pending)
        <div class="flex flex-col gap-3 rounded-2xl bg-[#fff6f5] p-5 ring-2 ring-[#d64236] dark:bg-white/5">
            <b class="text-[17px]">I-off ang buong system?</b>
            @if ($road['trips'])
                <div class="rounded-xl bg-[#fff1dc] px-4 py-3 text-[14px] ring-1 ring-[#f0a93b] dark:bg-white/5"><b>⚠ {{ $road['trips'] }} trip ang nasa daan ngayon · {{ number_format($road['boxes']) }} box.</b> Hindi nila maise-save ang delivery kapag naka-off.</div>
            @endif
            <div class="grid gap-3 md:grid-cols-2">
                @foreach (['now' => ['Ngayon din', $road['trips'] ? 'Lahat, pati ang '.$road['trips'].' trip sa daan' : 'Walang trip sa daan ngayon'], 'after' => ['Pagkatapos ng mga trip ngayong araw', 'Kusang mag-o-off kapag nakabalik ang huling trip']] as $k => [$t, $d])
                    <button type="button" wire:click="$set('when', '{{ $k }}')" @class(['flex flex-col gap-0.5 rounded-xl bg-white px-4 py-3 text-left dark:bg-white/5', 'ring-2 ring-[#d64236]' => $when === $k, 'ring-1 ring-slate-200' => $when !== $k])><b class="text-[14.5px]">{{ $t }}</b><small class="text-[12.5px] text-slate-500">{{ $d }}</small></button>
                @endforeach
            </div>
            <label class="flex flex-col gap-1"><span class="text-[12.5px] font-bold text-slate-500">Mensahe sa lahat ng user</span><textarea wire:model="message" rows="2" class="rounded-xl border-0 bg-white px-4 py-3 text-[14px] ring-1 ring-slate-200 dark:bg-white/5"></textarea></label>
            <div class="grid gap-3 md:grid-cols-2">
                <label class="flex flex-col gap-1"><span class="text-[12.5px] font-bold text-slate-500">Babalik bandang (optional)</span><input type="datetime-local" wire:model="until" class="h-11 rounded-xl border-0 bg-white px-4 text-[14px] ring-1 ring-slate-200 dark:bg-white/5"></label>
                <label class="flex flex-col gap-1"><span class="text-[12.5px] font-bold text-slate-500">Dahilan (para sa record, kailangan)</span><input type="text" wire:model="reason" placeholder="hal. Update sa database · Part 49" class="h-11 rounded-xl border-0 bg-white px-4 text-[14px] ring-1 ring-slate-200 dark:bg-white/5">@error('reason')<small class="text-[12px] text-[#d64236]">Isulat ang dahilan.</small>@enderror</label>
            </div>
            <span class="flex gap-2"><button type="button" wire:click="cancel" class="rounded-xl bg-white px-4 py-2.5 text-[13.5px] font-bold ring-1 ring-slate-200 dark:bg-white/5">Huwag na</button><button type="button" wire:click="confirmOff" class="rounded-xl bg-[#d64236] px-5 py-2.5 text-[13.5px] font-black text-white">{{ $when === 'after' ? 'I-off pagkatapos ng mga trip' : 'I-off ngayon' }}</button></span>
        </div>
    @endif

    <div class="grid gap-4 md:grid-cols-2">
        <div class="flex flex-col gap-2 rounded-2xl bg-white p-5 ring-1 ring-slate-200 dark:bg-white/5 dark:ring-white/10">
            <b class="text-[15px]">Kapag naka-off</b>
            @foreach ([['Admin, Warehouse, Company', 'page na “Naka-maintenance”', false], ['Scan app', 'walang scan, may mensahe', false], ['Driver app', 'walang deliver, may mensahe', false], ['Scheduler', 'tigil ang photos, tracking, connector at paalala', false], ['Developer (/dev)', 'bukas pa rin, para ma-on mo ulit', true]] as [$t, $d, $okk])
                <span class="flex items-center gap-2 text-[13.5px]"><span @class(['size-2 shrink-0 rounded-full', 'bg-[#17895e]' => $okk, 'bg-[#d64236]' => ! $okk])></span><b class="w-[190px] shrink-0">{{ $t }}</b><span class="text-slate-600 dark:text-slate-300">{{ $d }}</span></span>
            @endforeach
        </div>
        <div class="flex flex-col gap-2 rounded-2xl bg-white p-5 ring-1 ring-slate-200 dark:bg-white/5 dark:ring-white/10">
            <b class="text-[15px]">History ng on at off</b>
            @forelse ($history as $h)
                <span class="flex gap-3 text-[13px]"><b class="w-[140px] shrink-0">{{ $h->created_at->format('M j · g:i A') }}</b><span class="w-[70px] shrink-0 font-extrabold {{ $label[$h->kind][1] ?? '' }}">{{ $label[$h->kind][0] ?? $h->kind }}</span><span class="text-slate-600 dark:text-slate-300">{{ $h->data['reason'] ?? '' }}{{ ! empty($h->data['auto']) ? ' · kusa, nakabalik ang mga trip' : '' }}</span></span>
            @empty
                <span class="text-[13px] text-slate-500">Wala pa.</span>
            @endforelse
            <small class="pt-1 text-[12px] text-slate-500">May abiso rin sa bell ng office sa bawat on at off.</small>
        </div>
    </div>
    <div class="flex flex-wrap items-center gap-3 rounded-xl bg-[#0b1620] px-4 py-3 font-mono text-[13px] text-slate-200"><span class="text-slate-400">Kung hindi mabuksan ang /dev, sa server:</span><span>php artisan system:on</span></div>
</div>
</x-filament-panels::page>
