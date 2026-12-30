{{-- Part 161 (board 170): old open boxes with the same number as a new box --}}
<x-filament-panels::page>
    @php($pill = 'inline-flex items-center rounded-full px-2.5 py-0.5 text-[12px] font-bold')
    @if ($pairs)
        <section class="flex flex-col gap-3 rounded-2xl bg-white p-5 ring-1 ring-slate-200 dark:bg-white/5 dark:ring-white/10">
            <b class="text-[17px]">From the import</b>
            <div class="rounded-xl bg-amber-50 px-4 py-3 ring-1 ring-amber-200 dark:bg-amber-500/10"><b class="text-amber-700">⚠ {{ $pairs['old']->count() }} old open boxes: close them?</b><br><small class="text-slate-500">Not seen for months. Closed boxes stay in history; open again any time.</small></div>
            @foreach ($pairs['old'] as [$n, $o])
                <div class="grid grid-cols-[90px_1fr_1fr_120px] items-center gap-3 border-t border-slate-100 py-2 text-[13.5px] dark:border-white/10">
                    <b>{{ $n->invoice }}</b>
                    <span>{{ $names[$n->location_code] ?? $n->location_code }}<br><small class="text-slate-500">new · {{ $n->created_at?->format('M j') }}</small></span>
                    <span>{{ $names[$o->location_code] ?? $o->location_code }}<br><small class="text-slate-500">{{ $o->created_at?->format('M Y') }}</small></span>
                    <button type="button" wire:click="closeOne({{ $o->id }})" class="h-8 rounded-lg bg-[#0e2433] px-3 text-[12.5px] font-bold text-white">Close old</button>
                </div>
            @endforeach
            <div class="rounded-xl bg-sky-50 px-4 py-3 ring-1 ring-sky-200 dark:bg-sky-500/10"><b class="text-sky-700">ⓘ {{ $pairs['new']->count() }} numbers also on a new box: both kept</b><br><small class="text-slate-500">Both just arrived. The Scan app asks which box when it cannot tell.</small></div>
            @foreach ($pairs['new'] as [$n, $o])
                <div class="grid grid-cols-[90px_1fr_1fr_120px] items-center gap-3 border-t border-slate-100 py-2 text-[13.5px] dark:border-white/10">
                    <b>{{ $n->invoice }}</b>
                    <span>{{ $names[$n->location_code] ?? $n->location_code }}</span>
                    <span>{{ $names[$o->location_code] ?? $o->location_code }}<br><small class="text-slate-500">{{ $o->created_at?->format('M j') }}</small></span>
                    <span class="{{ $pill }} bg-sky-50 text-sky-700">Same number</span>
                </div>
            @endforeach
            @if ($pairs['old']->isNotEmpty())
                <div class="flex justify-end"><button type="button" wire:click="closeOldOfImport" wire:confirm="Close these old boxes? They stay in history and can be opened again." class="h-9 rounded-lg bg-[#0e2433] px-4 text-[13px] font-bold text-white">Close {{ $pairs['old']->count() }} old boxes</button></div>
            @endif
        </section>
    @endif

    <section class="flex flex-col gap-3 rounded-2xl bg-white p-5 ring-1 ring-slate-200 dark:bg-white/5 dark:ring-white/10">
        <span class="flex items-start justify-between gap-4"><span><b class="text-[17px]">Old open boxes</b><br><small class="text-slate-500">Imported over {{ $days }} days ago, nothing scanned, loaded or delivered for {{ \App\Support\Boxes\OldBoxes::QUIET }} days, not on an open trip</small></span><b class="text-[28px]">{{ number_format($total) }}</b></span>
        <span class="flex flex-wrap gap-2">@foreach ($byWho as $w)<span class="{{ $pill }} bg-slate-100 text-slate-700 dark:bg-white/10 dark:text-slate-200">{{ $w['name'] }} {{ $w['n'] }}</span>@endforeach</span>
        <div class="grid grid-cols-[100px_1fr_1fr_120px_100px] gap-3 text-[12px] font-bold text-slate-500"><span>Box</span><span>Consolidator</span><span>Container</span><span>Imported</span><span></span></div>
        @forelse ($rows as $r)
            <div class="grid grid-cols-[100px_1fr_1fr_120px_100px] items-center gap-3 border-t border-slate-100 py-1.5 text-[13.5px] dark:border-white/10">
                <b>{{ $r->invoice }}</b><span>{{ $names[$r->location_code] ?? $r->location_code }}</span><span>{{ $r->container?->container_no ?? '—' }}</span><span>{{ $r->created_at?->format('M j, Y') }}</span>
                <button type="button" wire:click="closeOne({{ $r->id }})" class="h-8 rounded-lg px-2 text-[12px] font-bold ring-1 ring-slate-300">Close</button>
            </div>
        @empty
            <small class="text-slate-500">No old open boxes.</small>
        @endforelse
        @if ($total > $rows->count())<small class="text-slate-500">… {{ number_format($total - $rows->count()) }} more</small>@endif
        <div class="rounded-xl bg-emerald-50 px-4 py-2.5 text-[13px] dark:bg-emerald-500/10">Closed boxes are not deleted: their history stays. They no longer show in scan, plan trips or the connector. Open again any time (below).</div>
        @if ($total)
            <div class="flex justify-end"><button type="button" wire:click="closeAll" wire:confirm="Close all {{ $total }} old open boxes? They stay in history and can be opened again." class="h-9 rounded-lg bg-[#0e2433] px-4 text-[13px] font-bold text-white">Close all {{ number_format($total) }}</button></div>
        @endif
    </section>

    <section class="flex flex-col gap-3 rounded-2xl bg-white p-5 ring-1 ring-slate-200 dark:bg-white/5 dark:ring-white/10">
        <b class="text-[17px]">Switches</b>
        <label class="flex items-center gap-3 text-[14px]">Old after <input type="number" min="30" max="720" wire:model="days" class="w-24 rounded-lg border-slate-300 text-[14px] dark:bg-white/5"> days</label>
        <label class="flex items-center gap-3 text-[14px]"><input type="checkbox" wire:model="auto" class="rounded"> Close old open boxes by itself every Monday @if ($lastAuto)<small class="text-slate-500">· last: {{ $lastAuto['n'] ?? 0 }} on {{ \Illuminate\Support\Carbon::parse($lastAuto['at'])->format('M j') }}</small>@endif</label>
        <label class="flex items-center gap-3 text-[14px]">Connector check (box already Delivered in their CMS)
            <select wire:model="guard" class="rounded-lg border-slate-300 text-[14px] dark:bg-white/5"><option value="off">Off</option><option value="watch">Watch only (count, send as before)</option><option value="on">On (do not send, close the old box)</option></select></label>
        <small class="text-slate-500">{{ $guardInfo['count'] }} {{ $guardInfo['mode'] === 'on' ? 'stopped' : 'would have been stopped' }} so far{{ $guardInfo['last'] ? ' · last: box '.$guardInfo['last']['box'].' ('.$guardInfo['last']['who'].'), delivered '.$guardInfo['last']['delivered'] : '' }}</small>
        <label class="flex items-center gap-3 text-[14px]"><input type="checkbox" wire:model="strict" class="rounded"> Load trip: never guess a box when two open boxes have its number and neither is on the trip</label>
        <div class="flex justify-end"><button type="button" wire:click="saveSettings" class="h-9 rounded-lg bg-[#0e2433] px-4 text-[13px] font-bold text-white">Save</button></div>
    </section>

    @if ($closed->isNotEmpty())
        <section class="flex flex-col gap-2 rounded-2xl bg-white p-5 ring-1 ring-slate-200 dark:bg-white/5 dark:ring-white/10">
            <b class="text-[17px]">Closed lately</b>
            @foreach ($closed as $c)
                <div class="grid grid-cols-[100px_1fr_1.5fr_120px] items-center gap-3 border-t border-slate-100 py-1.5 text-[13px] dark:border-white/10">
                    <b>{{ $c->invoice }}</b><span>{{ $names[$c->location_code] ?? $c->location_code }}</span><small class="text-slate-500">{{ $c->closed_at?->format('M j g:i A') }} · {{ $c->closed_note }}</small>
                    <button type="button" wire:click="reopen({{ $c->id }})" wire:confirm="Open this box again?" class="h-8 rounded-lg px-2 text-[12px] font-bold ring-1 ring-slate-300">Open again</button>
                </div>
            @endforeach
        </section>
    @endif
</x-filament-panels::page>
