<x-filament-panels::page>
<div class="ds-pg" wire:poll.10s.visible>
    <span class="ds-pt__head">
        <h1 class="ds-pt__title" style="font-size: 1.6rem; font-weight: 800; margin: 0">Picking</h1>
        <span style="color: #6b7b88">Anyone can pick any trip in the Scan app (Pick boxes). Here you see who is picking and what is left; then load it with Load truck.</span>
    </span>

    <section class="ds-pg__card">
        <div class="ds-pg__head"><span>Trip</span><span>Sections</span><span>Picking now</span><span>Picked</span><span>Next</span></div>
        @forelse ($rows as $t)
            <div class="ds-pg__row" wire:key="pg-{{ $t['id'] }}">
                <span class="ds-pg__trip"><b>{{ $t['no'] }}</b><small>{{ $t['to'] }} · {{ $t['truck'] }}</small></span>
                <span class="ds-pg__secs">{{ $t['secs'] }}</span>
                <span class="ds-pg__pickers">
                    {{-- Part 163 (board 172): watch only · who is picking, by itself from the scans --}}
                    @forelse ($t['who'] as $p)
                        <span class="ds-pg__chip" wire:key="pc-{{ $t['id'] }}-{{ $p['id'] }}">{{ $p['name'] }} {{ $p['n'] }}</span>
                    @empty
                        <small class="ds-pg__none" style="color: #94a3b8">nobody yet</small>
                    @endforelse
                </span>
                <span class="ds-pg__prog">
                    <span><i style="width: {{ $t['pct'] }}%"></i></span>
                    <small>{{ $t['p']['picked'] }} of {{ $t['p']['total'] }} picked</small>
                    @if ($t['missing']->isNotEmpty())
                        <span class="ds-pg__miss">Not found:
                            @foreach ($t['missing'] as $m)<span>{{ $m->invoice }} <button type="button" wire:click="found({{ $m->id }})">Found it</button></span>@endforeach
                        </span>
                    @endif
                </span>
                @php($st = ['ready' => ['Ready to load', 'is-ready'], 'picking' => ['Picking', 'is-picking'], 'wait' => ['Nobody yet', 'is-wait'], 'none' => ['Nobody yet', 'is-wait']][$t['status']])
                <span class="ds-pg__st {{ $st[1] }}">{{ $st[0] }}</span>
            </div>
        @empty
            <div class="ds-pg__empty">No trips to pick. Trips with boxes still in the sections show here.</div>
        @endforelse
    </section>

    <section class="ds-pg__card ds-pg__log">
        <b>Live · who is picking</b>
        @forelse ($log as $l)
            <span><small>{{ $l['t'] }}</small><span style="flex: 1">{{ $l['m'] }}</span>@if ($l['undo'])<button type="button" class="ds-pg__add" style="height: 24px" wire:click="undo({{ $l['undo'] }})" wire:confirm="Put this box back on the pick list?">↶ Undo</button>@endif</span>
        @empty
            <small style="width: auto">Nothing picked yet today.</small>
        @endforelse
    </section>
</div>
</x-filament-panels::page>
