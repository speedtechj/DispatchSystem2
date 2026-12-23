{{-- Part 97c (board 132): Warehouse transfers — the strip, tabs, one clean row per trip, the panel on the right --}}
@php
    $pill = fn ($t, $bg, $fg) => '<span style="padding:3px 10px;border-radius:999px;background:'.$bg.';color:'.$fg.';font-weight:700;font-size:12.5px;white-space:nowrap">'.e($t).'</span>';
    $box = 'background:#fff;border-radius:1rem;box-shadow:0 0 0 1px rgb(127 140 150 / .25)';
    $stagePill = ['loading' => ['Loading', '#eef1f4', '#5b6b78'], 'road' => ['On the way', '#e6f0fb', '#1d6fb8'], 'receiving' => ['Receiving', '#fff4c6', '#8a6100'], 'done' => ['Done', '#e8f6ee', '#1f8a5b'], 'closed' => ['Closed', '#eef1f4', '#5b6b78'], 'empty' => ['No boxes', '#eef1f4', '#5b6b78']];
@endphp
<div style="display: flex; flex-direction: column; gap: 1rem">
    {{-- the strip --}}
    <div style="{{ $box }}; display: flex; flex-wrap: wrap; gap: 1.6rem; align-items: center; padding: .85rem 1.2rem">
        <span><small style="color: #5b6b78">Received today</small><br><b style="font-size: 1.35rem">{{ number_format($sum['today']) }}</b></span>
        <span><small style="color: #5b6b78">Last 7 days</small><br><b style="font-size: 1.35rem">{{ number_format($sum['week']) }}</b> @if ($sum['weekTo'])<small style="color: #5b6b78">→ {{ $sum['weekTo'] }}</small>@endif</span>
        <span><small style="color: #5b6b78">Late</small><br><b style="font-size: 1.35rem; {{ $sum['late'] ? 'color:#c0392b' : '' }}">{{ $sum['late'] }} {{ str('trip')->plural($sum['late']) }}</b></span>
        <span><small style="color: #5b6b78">Missing</small><br><b style="font-size: 1.35rem; {{ $sum['missing'] ? 'color:#c0392b' : '' }}">{{ number_format($sum['missing']) }} {{ str('box')->plural($sum['missing']) }}</b></span>
        <span style="margin-left: auto; display: flex; gap: 1rem; align-items: center">
            <button type="button" wire:click="$toggle('charts')" style="font-weight: 700; color: #1d6fb8">📊 {{ $charts ? 'Hide charts' : 'Show charts' }}</button>
            <button type="button" wire:click="$set('show', '{{ $show === 'table' ? 'rows' : 'table' }}')" style="font-size: .85rem; color: #5b6b78">{{ $show === 'table' ? '← Back to the new list' : 'Old table' }}</button>
        </span>
    </div>

    @if ($show !== 'table')
        {{-- tabs and search --}}
        <div style="display: flex; gap: .6rem; flex-wrap: wrap; align-items: center">
            <span style="display: flex; gap: .4rem; flex-wrap: wrap">
                @foreach (['open' => 'All open', 'loading' => 'Loading', 'road' => 'On the way', 'receiving' => 'Receiving', 'done' => 'Done'] as $k => $l)
                    <button type="button" wire:click="$set('tab', '{{ $k }}')" style="padding: .45rem .9rem; border-radius: 999px; font-weight: 700; font-size: .9rem; {{ $tab === $k ? 'background:#0e2433;color:#fff' : 'background:#fff;box-shadow:0 0 0 1px rgb(127 140 150 / .35)' }}">{{ $l }} <span style="opacity: .7">{{ $counts[$k] ?? 0 }}</span></button>
                @endforeach
            </span>
            <input type="search" wire:model.live.debounce.500ms="find" placeholder="🔍 Trip, truck or invoice" style="margin-left: auto; min-width: 16rem; padding: .55rem .8rem; border-radius: .7rem; border: 0; box-shadow: 0 0 0 1px rgb(127 140 150 / .4); background: #fff">
        </div>

        {{-- one row per trip --}}
        <div style="{{ $box }}; overflow: hidden">
            @forelse ($rows as $t)
                @php
                    $stage = \App\Support\Transfers\Transfers::stage($t);
                    $late = \App\Support\Transfers\Transfers::isLate($t);
                    $driver = \App\Support\Transfers\Transfers::driverOfTruck($t);
                    $count = $stage === 'loading' ? (int) $t->boxes_loaded : (int) $t->boxes_done;
                    $pct = $t->boxes_total ? floor($count / $t->boxes_total * 100) : 0;
                    $miss = in_array($stage, ['receiving', 'closed'], true) ? max(0, (int) $t->boxes_loaded - (int) $t->boxes_done) : 0; // Part 128c: on the road = not missing
                    $cities = array_keys($places[$t->id] ?? []);
                    [$sl, $sbg, $sfg] = $late ? [($stage === 'road' ? 'On the way · late' : 'Late'), '#fdecea', '#c0392b'] : $stagePill[$stage]; // Part 128c
                @endphp
                <div wire:key="row-{{ $t->id }}" wire:click="openTrip({{ $t->id }})" style="display: grid; grid-template-columns: 7rem minmax(11rem, 1fr) minmax(12rem, 1.1fr) minmax(11rem, 1fr) minmax(12rem, 1.3fr) auto; gap: 1rem; align-items: center; padding: .9rem 1.2rem; border-top: 1px solid #eef1f4; cursor: pointer; {{ $open === $t->id ? 'background:#fff8e1;box-shadow:inset 4px 0 0 #f6be00' : '' }}">
                    <b style="font-size: 1.05rem">Trip {{ $t->trip_number }}</b>
                    <span><b>→ {{ $t->warehouse?->name ?? '—' }}</b><br><small style="color: #5b6b78">{{ $t->truck?->plate_no ?? 'No truck' }}{{ $driver ? ' · '.\Illuminate\Support\Str::before(\App\Support\People\People::name($driver), ' ') : '' }}</small></span>
                    <span style="display: flex; flex-direction: column; gap: .25rem; align-items: flex-start">{!! $pill($sl, $sbg, $sfg) !!}<small style="color: #5b6b78">{{ \App\Support\Transfers\Transfers::why($t) }}</small></span>
                    <span style="display: flex; flex-direction: column; gap: .3rem">
                        <span style="font-size: .9rem"><b>{{ number_format($count) }}</b> / {{ number_format($t->boxes_total) }} {{ $stage === 'loading' ? 'loaded' : 'received' }}</span>
                        <span style="height: 7px; border-radius: 99px; background: #eef1f4; overflow: hidden"><span style="display: block; height: 100%; width: {{ $pct }}%; background: {{ $late ? '#c0392b' : ($stage === 'loading' ? '#5b6b78' : '#1f8a5b') }}"></span></span>
                    </span>
                    <span style="display: flex; gap: .35rem; flex-wrap: wrap; align-items: center">
                        @foreach (array_slice($cities, 0, 3) as $c){!! $pill($c, '#eef1f4', '#0e2433') !!}@endforeach
                        @if (count($cities) > 3)<small style="color: #5b6b78; font-weight: 700">+{{ count($cities) - 3 }}</small>@endif
                    </span>
                    <span style="display: flex; gap: .5rem; align-items: center">@if ($miss){!! $pill($miss.' missing', '#fdecea', '#c0392b') !!}@endif
                        {{-- Part 128 (board 159) --}}
                        @if ($stage === 'loading' && (int) $t->boxes_loaded > 0 && \App\Support\Transfers\TruckLeft::ready())<button type="button" wire:click.stop="askTruckLeft({{ $t->id }})" style="padding: .45rem .8rem; border-radius: .6rem; font-weight: 800; font-size: .85rem; {{ (int) $t->boxes_loaded >= (int) $t->boxes_total ? 'background:#0e2433;color:#fff' : 'background:#fff;color:#0e2433;box-shadow:inset 0 0 0 1px #d7dde2' }}">🚚 Truck left</button>@endif
                        <span style="color: #5b6b78; font-size: 1.2rem">›</span></span>
                </div>
            @empty
                <div style="padding: 1.2rem; color: #5b6b78">No trips here.</div>
            @endforelse
        </div>
        <small style="color: #5b6b78">Click a trip → the panel on the right (journey, boxes not received, places, Edit, Print, Lock, Close).</small>
    @endif
</div>

@if ($panel)
    @include('filament.transfers.panel', $panel)
@endif
