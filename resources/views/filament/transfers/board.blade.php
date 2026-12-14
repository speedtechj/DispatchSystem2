{{-- Part 97 (board 132b): Needs attention, Board (Loading → On the way → Receiving → Done), the trip panel --}}
@php
    $pill = fn ($t, $bg, $fg) => '<span style="padding:3px 9px;border-radius:999px;background:'.$bg.';color:'.$fg.';font-weight:700;font-size:12.5px;white-space:nowrap">'.e($t).'</span>';
    $box = 'background:#fff;border-radius:1rem;box-shadow:0 0 0 1px rgb(127 140 150 / .25)';
    $stageColor = ['loading' => '#5b6b78', 'road' => '#1d6fb8', 'receiving' => '#1f8a5b', 'done' => '#1f8a5b'];
@endphp
<div style="display: flex; flex-direction: column; gap: 1rem">
    {{-- the strip --}}
    <div style="{{ $box }}; display: flex; flex-wrap: wrap; gap: 1.6rem; align-items: center; padding: .85rem 1.2rem">
        <span><small style="color: #5b6b78">Received today</small><br><b style="font-size: 1.35rem">{{ number_format($sum['today']) }}</b></span>
        <span><small style="color: #5b6b78">Last 7 days</small><br><b style="font-size: 1.35rem">{{ number_format($sum['week']) }}</b> @if ($sum['weekTo'])<small style="color: #5b6b78">→ {{ $sum['weekTo'] }}</small>@endif</span>
        <span><small style="color: #5b6b78">Late</small><br><b style="font-size: 1.35rem; {{ $sum['late'] ? 'color:#c0392b' : '' }}">{{ $sum['late'] }} {{ str('trip')->plural($sum['late']) }}</b></span>
        <span><small style="color: #5b6b78">Not received (late trips)</small><br><b style="font-size: 1.35rem; {{ $sum['missing'] ? 'color:#c0392b' : '' }}">{{ number_format($sum['missing']) }} {{ str('box')->plural($sum['missing']) }}</b></span>
        <span style="margin-left: auto; display: flex; gap: .5rem; align-items: center; flex-wrap: wrap">
            <span style="display: inline-flex; border-radius: .6rem; overflow: hidden; box-shadow: 0 0 0 1px rgb(127 140 150 / .4); font-weight: 700; font-size: .88rem">
                <button type="button" wire:click="$set('show', 'board')" style="padding: .4rem .8rem; {{ $show === 'board' ? 'background:#0e2433;color:#fff' : '' }}">▦ Board</button>
                <button type="button" wire:click="$set('show', 'list')" style="padding: .4rem .8rem; {{ $show === 'list' ? 'background:#0e2433;color:#fff' : '' }}">☰ List</button>
            </span>
            <button type="button" wire:click="$toggle('charts')" style="font-weight: 700; color: #1d6fb8">📊 {{ $charts ? 'Hide charts' : 'Show charts' }}</button>
        </span>
    </div>

    {{-- needs attention --}}
    @if ($attention->isNotEmpty())
        <div style="{{ $box }}; padding: 1rem; display: flex; flex-direction: column; gap: .6rem">
            <b>⚠ Needs attention <span style="color: #5b6b78; font-weight: 600">{{ $attention->count() }}</span></b>
            <div style="display: grid; grid-template-columns: repeat(auto-fill, minmax(17rem, 1fr)); gap: .7rem">
                @foreach ($attention as $a)
                    <div style="padding: .75rem; border-radius: .8rem; display: flex; flex-direction: column; gap: .45rem; background: {{ ['bad' => '#fdecea', 'warn' => '#fff4c6', 'info' => '#e6f0fb'][$a['tone']] }}">
                        <b style="font-size: .92rem">{{ $a['title'] }}</b><small style="color: #5b6b78">{{ $a['text'] }}</small>
                        <span style="display: flex; gap: .4rem; flex-wrap: wrap">
                            <button type="button" wire:click="openTrip({{ $a['trip']->id }})" style="padding: .35rem .7rem; border-radius: .5rem; background: #0e2433; color: #fff; font-weight: 700; font-size: .85rem">Open</button>
                            @if ($tel = \App\Support\Transfers\Transfers::tel($a['driver']))<a href="{{ $tel }}" style="padding: .35rem .7rem; border-radius: .5rem; background: #fff; font-weight: 700; font-size: .85rem">📞 {{ \Illuminate\Support\Str::before(\App\Support\People\People::name($a['driver']), ' ') }}</a>@endif
                        </span>
                    </div>
                @endforeach
            </div>
        </div>
    @endif

    @if ($show === 'board')
        {{-- search and destination --}}
        <div style="display: flex; gap: .6rem; flex-wrap: wrap; align-items: center">
            <input type="search" wire:model.live.debounce.500ms="find" placeholder="🔍 Trip, truck or invoice (scan)" style="flex: 1; min-width: 16rem; padding: .55rem .8rem; border-radius: .7rem; border: 0; box-shadow: 0 0 0 1px rgb(127 140 150 / .4); background: #fff">
            <select wire:model.live="to" style="padding: .5rem .8rem; border-radius: .7rem; border: 0; box-shadow: 0 0 0 1px rgb(127 140 150 / .4); background: #fff; font-weight: 700">
                <option value="">To: all warehouses</option>
                @foreach ($destinations as $id => $name)<option value="{{ $id }}">To: {{ $name }}</option>@endforeach
            </select>
        </div>
        @if ($picked)
            <div style="display: flex; gap: .6rem; align-items: center; padding: .6rem .9rem; border-radius: .8rem; background: #0e2433; color: #fff">
                <b>{{ count($picked) }} {{ str('trip')->plural(count($picked)) }} selected</b>
                <a href="{{ route('transfer.lists', ['ids' => implode(',', $picked)]) }}" target="_blank" rel="noopener" style="padding: .4rem .8rem; border-radius: .5rem; background: #f6be00; color: #0e2433; font-weight: 800">🖨 Print transfer lists</a>
                <button type="button" wire:click="$set('picked', [])" style="margin-left: auto; opacity: .75">✕</button>
            </div>
        @endif
        <div style="display: grid; grid-template-columns: repeat(4, minmax(0, 1fr)); gap: .8rem; align-items: start">
            @foreach (['loading' => ['Loading', '#f3f5f7'], 'road' => ['On the way', '#eaf2fb'], 'receiving' => ['Receiving', '#fff8e1']] as $stage => [$label, $tint])
                <div style="padding: .7rem; border-radius: 1rem; background: {{ $tint }}; display: flex; flex-direction: column; gap: .6rem">
                    <b>{{ $label }} <span style="color: #5b6b78">{{ $board[$stage]->count() }}</span></b>
                    @forelse ($board[$stage] as $t)
                        @php($late = \App\Support\Transfers\Transfers::isLate($t))
                        @php($pct = (int) floor(($stage === 'loading' ? $t->boxes_loaded : $t->boxes_done) / max(1, $t->boxes_total) * 100))
                        @php($c = $late ? '#c0392b' : $stageColor[$stage])
                        <div wire:key="card-{{ $t->id }}" style="{{ $box }}; padding: .75rem; display: flex; flex-direction: column; gap: .55rem; cursor: pointer; {{ $open === $t->id ? 'box-shadow:0 0 0 2px #f6be00' : '' }}" wire:click="openTrip({{ $t->id }})">
                            <span style="display: flex; justify-content: space-between; align-items: center; gap: .5rem">
                                <span><b>Trip {{ $t->trip_number }}</b> <small style="color: #5b6b78">→ {{ $t->warehouse?->name }}</small><br><small style="color: #5b6b78">{{ $t->truck?->plate_no ?? 'No truck' }}</small></span>
                                <span style="display: flex; align-items: center; gap: .5rem">
                                    <svg width="46" height="46" viewBox="0 0 46 46"><circle cx="23" cy="23" r="18" fill="none" stroke="#eef1f4" stroke-width="5"/><circle cx="23" cy="23" r="18" fill="none" stroke="{{ $c }}" stroke-width="5" stroke-linecap="round" stroke-dasharray="113.1" stroke-dashoffset="{{ round(113.1 * (1 - $pct / 100), 1) }}" transform="rotate(-90 23 23)"/><text x="23" y="27" text-anchor="middle" font-size="11" font-weight="800" fill="#0e2433">{{ $pct }}%</text></svg>
                                    <input type="checkbox" wire:model.live="picked" value="{{ $t->id }}" x-on:click.stop title="Select for Print transfer lists">
                                </span>
                            </span>
                            {{-- the road: warehouse ●──🚚──● other warehouse --}}
                            @php($pos = ['loading' => 4, 'road' => 55, 'receiving' => 100][$stage])
                            <div style="position: relative; height: 20px"><span style="position: absolute; left: 6px; right: 6px; top: 9px; height: 3px; background: #e3e8ec; border-radius: 2px"></span><span style="position: absolute; left: 6px; top: 9px; height: 3px; width: calc({{ $pos }}% - 12px); background: {{ $c }}; border-radius: 2px"></span><span style="position: absolute; left: 0; top: 4px; width: 12px; height: 12px; border-radius: 50%; background: #0e2433"></span><span style="position: absolute; right: 0; top: 4px; width: 12px; height: 12px; border-radius: 50%; background: {{ $stage === 'receiving' ? $c : '#e3e8ec' }}"></span><span style="position: absolute; left: calc({{ $pos }}% - 12px); top: -3px; font-size: 16px">🚚</span></div>
                            <small style="{{ $late ? 'color:#c0392b;font-weight:700' : 'color:#5b6b78' }}">{{ \App\Support\Transfers\Transfers::why($t) }}</small>
                            <span style="display: flex; gap: .35rem; flex-wrap: wrap">
                                @if ($late){!! $pill('Late', '#fdecea', '#c0392b') !!}@endif
                                @if ($stage === 'receiving'){!! $pill(($t->boxes_total - $t->boxes_done).' left', '#fff4c6', '#8a6100') !!}@else{!! $pill($t->boxes_total.' boxes', '#eef1f4', '#0e2433') !!}@endif
                                @if ($t->is_lock){!! $pill('Locked', '#eef1f4', '#0e2433') !!}@endif
                            </span>
                        </div>
                    @empty
                        <small style="color: #5b6b78">None</small>
                    @endforelse
                </div>
            @endforeach
            <div style="padding: .7rem; border-radius: 1rem; background: #eef7f1; display: flex; flex-direction: column; gap: .6rem">
                <b>Done this week <span style="color: #5b6b78">{{ $board['done']['trips'] }}</span></b>
                <div style="{{ $box }}; padding: .75rem; color: #5b6b78; font-size: .9rem">{{ $board['done']['trips'] }} {{ str('trip')->plural($board['done']['trips']) }} · {{ number_format($board['done']['boxes']) }} boxes · all received<br>
                    <button type="button" wire:click="$set('show', 'list')" style="color: #1d6fb8; font-weight: 700">See all in the list ›</button></div>
            </div>
        </div>
    @endif
</div>

@if ($panel)
    @include('filament.transfers.panel', $panel)
@endif
