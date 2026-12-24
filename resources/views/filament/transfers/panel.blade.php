{{-- Part 97 (board 132b): one transfer trip, on the right --}}
@php
    $pill = fn ($t, $bg, $fg) => '<span style="padding:3px 9px;border-radius:999px;background:'.$bg.';color:'.$fg.';font-weight:700;font-size:12.5px;white-space:nowrap">'.e($t).'</span>';
    $stageName = ['loading' => 'Loading', 'road' => 'On the way', 'receiving' => 'Receiving', 'done' => 'Done', 'closed' => 'Closed', 'empty' => 'No boxes'][$stage] ?? $stage;
    $step = fn ($title, $sub, $color) => '<div style="display:grid;grid-template-columns:16px 1fr;gap:.6rem"><span style="width:13px;height:13px;border-radius:50%;background:'.$color.';margin-top:.2rem"></span><span><b style="font-size:.92rem">'.e($title).'</b><br><small style="color:#5b6b78">'.e($sub).'</small></span></div>';
    $btn = 'padding:.5rem .8rem;border-radius:.6rem;font-weight:700;font-size:.88rem;text-align:center;box-shadow:0 0 0 1px rgb(127 140 150 / .35);background:#fff';
@endphp
<div wire:key="panel-{{ $trip->id }}" style="position: fixed; inset: 0; z-index: 35; display: flex; justify-content: flex-end">
    <div wire:click="closePanel" style="position: absolute; inset: 0; background: rgb(14 36 51 / .35)"></div>
    <aside wire:key="tp-{{ $trip->id }}-{{ $this->askLeft ? 'l' : 'n' }}" x-data="{ ask: @js($this->askLeft ? 'left' : null), why: '', leftover: 'missing' }" style="position: relative; width: min(36rem, 100%); height: 100%; overflow-y: auto; background: #fff; color: #0e2433; padding: 1.3rem; display: flex; flex-direction: column; gap: 1rem; box-shadow: -20px 0 50px rgb(0 0 0 / .2)">
        <span style="display: flex; justify-content: space-between; align-items: flex-start">
            <span><b style="font-size: 1.35rem">Trip {{ $trip->trip_number }} → {{ $trip->warehouse?->name }}</b><br>
                <small style="color: #5b6b78">{{ $trip->truck?->plate_no ?? 'No truck' }}{{ $driver ? ' · '.\App\Support\People\People::name($driver) : '' }} · made by {{ $trip->user?->first_name ?? '—' }}</small></span>
            <button type="button" wire:click="closePanel" style="font-size: 1.3rem; color: #5b6b78" aria-label="Close">✕</button>
        </span>
        <span style="display: flex; gap: .4rem; flex-wrap: wrap">
            {!! $pill($stageName, '#fff4c6', '#8a6100') !!}
            @if ($late){!! $pill($late, '#fdecea', '#c0392b') !!}@endif
            @if ($trip->is_lock){!! $pill('Locked', '#eef1f4', '#0e2433') !!}@endif
        </span>
        <div style="display: grid; grid-template-columns: repeat(3, 1fr); gap: .6rem; text-align: center">
            <div style="padding: .6rem; border-radius: .8rem; background: #f5f6f8"><b style="font-size: 1.4rem">{{ number_format($trip->boxes_loaded) }}</b><br><small style="color: #5b6b78">loaded of {{ number_format($trip->boxes_total) }}</small></div>
            <div style="padding: .6rem; border-radius: .8rem; background: #e8f6ee"><b style="font-size: 1.4rem; color: #1f8a5b">{{ number_format($trip->boxes_done) }}</b><br><small style="color: #5b6b78">received</small></div>
            <div style="padding: .6rem; border-radius: .8rem; background: {{ $missing->isNotEmpty() ? '#fdecea' : '#f5f6f8' }}"><b style="font-size: 1.4rem; {{ $missing->isNotEmpty() ? 'color:#c0392b' : '' }}">{{ $missing->isNotEmpty() ? number_format($trip->boxes_loaded - $trip->boxes_done) : 0 }}</b><br><small style="color: #5b6b78">not received</small></div>
        </div>

        <div style="display: flex; flex-direction: column; gap: .6rem"><b style="font-size: .75rem; color: #5b6b78; letter-spacing: .04em">JOURNEY</b>
            {!! $step('Loaded at '.($trip->user_whid ? (\App\Models\Warehouse::whereKey($trip->user_whid)->value('name') ?? 'the warehouse') : 'the warehouse'),
                $times['first_load'] ? $times['first_load']->format('M j g:i A').' – '.$times['last_load']?->format('g:i A').' · '.$trip->boxes_loaded.' of '.$trip->boxes_total : 'Not loaded yet', $trip->boxes_loaded ? '#1f8a5b' : '#c9d1d8') !!}
            {!! $step('Leaves', ($trip->departure_date?->format('M j, Y') ?? '—').' · due '.($trip->delivery_date?->format('M j, Y') ?? '—'), $trip->boxes_loaded && $trip->boxes_loaded == $trip->boxes_total ? '#1f8a5b' : '#c9d1d8') !!}
            {!! $step('Arrived at '.$trip->warehouse?->name, $times['first_in'] ? $times['first_in']->format('M j g:i A').($late ? ' · '.$late : '') : 'Not yet', $times['first_in'] ? ($late ? '#c0392b' : '#1f8a5b') : '#c9d1d8') !!}
            {!! $step('Receiving', $trip->boxes_done.' of '.$trip->boxes_total.' scanned'.($times['last_in'] ? ' · last scan '.$times['last_in']->format('M j g:i A') : ''), $trip->boxes_total && $trip->boxes_done == $trip->boxes_total ? '#1f8a5b' : '#c9d1d8') !!}
        </div>

        @if ($missing->isNotEmpty())
            <div style="padding: .8rem; border-radius: .9rem; background: #fdecea; display: flex; flex-direction: column; gap: .6rem">
                <b style="color: #c0392b">{{ $trip->boxes_loaded - $trip->boxes_done }} {{ str('box')->plural($trip->boxes_loaded - $trip->boxes_done) }} not received yet</b>
                @php($nsReported = \App\Support\Transfers\NotScanned::reported($trip)) {{-- Part 137 --}}
                @foreach ($missing as $m)
                    <div wire:key="miss-{{ $m->id }}" style="display: flex; flex-direction: column; gap: .35rem; padding-top: .4rem; border-top: 1px solid rgb(192 57 43 / .15)">
                        <span style="display: flex; justify-content: space-between; gap: .5rem"><span><b>{{ $m->invoice?->invoice }}</b> · {{ $m->invoice?->receiver_name }} · {{ \Illuminate\Support\Str::title(\Illuminate\Support\Str::lower((string) $m->invoice?->receiver_city)) }}</span>
                            <a href="{{ \App\Filament\Warehouse\Pages\BoxHistory::getUrl(['code' => $m->invoice?->invoice, 'box' => $m->invoice_id]) }}" target="_blank" style="color: #1d6fb8; font-weight: 700; white-space: nowrap">Box history ›</a></span>
                        @if (isset($nsReported[$m->invoice_id]))<small style="color: #c0392b; font-weight: 800">{{ \Illuminate\Support\Str::before($nsReported[$m->invoice_id], ' · transfer trip') }}</small>@endif
                        <small style="color: #5b6b78">Loaded {{ $m->loaded_at ? \Illuminate\Support\Carbon::parse($m->loaded_at)->format('M j g:i A') : '—' }}{{ ($n = \App\Support\Transfers\Transfers::name($m->loaded_by)) ? ' by '.$n : '' }} · not scanned at {{ $trip->warehouse?->name }}</small>
                        <span style="display: flex; gap: .35rem; flex-wrap: wrap">
                            <button type="button" wire:click="markReceived({{ $m->id }})" wire:confirm="Mark {{ $m->invoice?->invoice }} as received at {{ $trip->warehouse?->name }}?" style="{{ $btn }}; background: #0e2433; color: #fff; box-shadow: none">✓ Found it · received</button>
                            <button type="button" wire:click="stillOnTruck({{ $m->id }})" style="{{ $btn }}">Still on the truck</button>
                            <button type="button" wire:click="reportMissing({{ $m->id }})" wire:confirm="Report {{ $m->invoice?->invoice }} as missing? It is written in the box history." style="{{ $btn }}; color: #c0392b">Report missing</button>
                        </span>
                    </div>
                @endforeach
            </div>
        @endif

        @if ($places->isNotEmpty())
            <div style="display: flex; flex-direction: column; gap: .4rem"><b style="font-size: .75rem; color: #5b6b78; letter-spacing: .04em">RECEIVED BY PLACE · {{ $places->count() }}</b>
                @foreach ($places->take($allPlaces ? 200 : 6) as $city => $n)
                    <div style="display: grid; grid-template-columns: 8rem 1fr 4rem; gap: .5rem; align-items: center; font-size: .88rem">
                        <span>{{ $city }}</span>
                        <span style="height: 7px; border-radius: 99px; background: #eef1f4; overflow: hidden"><span style="display: block; height: 100%; width: {{ $n['total'] ? floor($n['done'] / $n['total'] * 100) : 0 }}%; background: {{ $n['done'] === $n['total'] ? '#1f8a5b' : '#b88a00' }}"></span></span>
                        <span style="text-align: right; color: #5b6b78">{{ $n['done'] }}/{{ $n['total'] }}</span>
                    </div>
                @endforeach
                @if ($places->count() > 6 && ! $allPlaces)<button type="button" wire:click="$set('allPlaces', true)" style="align-self: flex-start; color: #1d6fb8; font-weight: 700; font-size: .88rem">+ {{ $places->count() - 6 }} places ›</button>@endif
            </div>
        @endif

        <div style="display: grid; grid-template-columns: repeat(4, 1fr); gap: .5rem; margin-top: auto">
            <a href="{{ $editUrl }}" style="{{ $btn }}; background: #0e2433; color: #fff; box-shadow: none">✎ Edit</a>
            <a href="{{ route('transfer.print', $trip->id) }}" target="_blank" rel="noopener" style="{{ $btn }}">🖨 Print</a>
            @if ($tel = \App\Support\Transfers\Transfers::tel($driver))<a href="{{ $tel }}" style="{{ $btn }}">📞 {{ \Illuminate\Support\Str::before(\App\Support\People\People::name($driver), ' ') }}</a>@else<span style="{{ $btn }}; opacity: .45">📞 —</span>@endif
            <button type="button" x-on:click="ask = ask === 'lock' ? null : 'lock'" style="{{ $btn }}">{{ $trip->is_lock ? '🔓 Unlock…' : '🔒 Lock…' }}</button>
        </div>
        {{-- Part 128 (board 159): the truck left / not yet --}}
        @if (\App\Support\Transfers\TruckLeft::ready() && $trip->is_active && (int) $trip->boxes_done === 0 && (int) $trip->boxes_loaded > 0)
            @if (! $trip->left_at)
                <button type="button" x-on:click="ask = ask === 'left' ? null : 'left'" style="{{ $btn }}; background: #0e2433; color: #fff; box-shadow: none">🚚 Truck left…</button>
                <div x-show="ask === 'left'" x-cloak style="display: flex; flex-direction: column; gap: .6rem; padding: .9rem; border-radius: .9rem; background: #f4f6f8">
                    <b>Trip {{ $trip->trip_number }} · truck left?</b>
                    <small style="color: #5b6b78">{{ (int) $trip->boxes_loaded }} boxes loaded: On the way, and the consolidators get “In transit to provincial hub”.@if ((int) $trip->boxes_loaded < (int) $trip->boxes_total) ⚠ {{ (int) $trip->boxes_total - (int) $trip->boxes_loaded }} not loaded stay behind.@endif</small>
                    <span style="display: flex; gap: .5rem; justify-content: flex-end"><button type="button" x-on:click="ask = null" style="{{ $btn }}">Cancel</button>
                        <button type="button" wire:click="truckLeft({{ $trip->id }})" x-on:click="ask = null" wire:loading.attr="disabled" style="{{ $btn }}; background: #0e2433; color: #fff; box-shadow: none">🚚 Truck left</button></span>
                </div>
            @else
                <small style="color: #5b6b78">🚚 Left {{ $trip->left_at->format('M j g:i A') }}@if ($trip->left_by) · {{ \App\Models\User::find($trip->left_by)?->first_name }}@endif · <button type="button" wire:click="notLeft({{ $trip->id }})" style="text-decoration: underline">Not left yet</button></small>
            @endif
        @endif
        @if ($trip->is_active)
            <button type="button" x-on:click="ask = ask === 'close' ? null : 'close'" style="{{ $btn }}; color: #c0392b">Close the trip…</button>
        @else
            <button type="button" x-on:click="ask = ask === 'reopen' ? null : 'reopen'" style="{{ $btn }}">Open the trip again…</button>
        @endif
        {{-- Part 114c: delete an empty trip (hidden when it has anything) --}}
        @php($row = \App\Models\Whdeliverylog::find($trip->id))
        @if ($row && \App\Support\Trips\TripDelete::whBlocker($row) === null)
            <button type="button" x-on:click="ask = ask === 'delete' ? null : 'delete'" style="{{ $btn }}; color: #c0392b">🗑 Delete trip…</button>
            <div x-show="ask === 'delete'" x-cloak style="display: flex; flex-direction: column; gap: .6rem; padding: .9rem; border-radius: .9rem; background: #fdecea">
                <b>Delete trip {{ $trip->trip_number }}?</b>
                <small style="color: #5b6b78">It has no boxes and no status was sent.</small>
                <span style="display: flex; gap: .5rem; justify-content: flex-end"><button type="button" x-on:click="ask = null" style="{{ $btn }}">Cancel</button>
                    <button type="button" wire:click="deleteEmpty({{ $trip->id }})" x-on:click="ask = null" style="{{ $btn }}; background: #c0392b; color: #fff; box-shadow: none">Yes, delete</button></span>
            </div>
        @endif
        {{-- Part 103f: the question is asked inside the panel (a modal over the panel hung) --}}
        <div x-show="ask === 'lock'" x-cloak style="display: flex; flex-direction: column; gap: .6rem; padding: .9rem; border-radius: .9rem; background: #f4f6f8">
            <b>{{ $trip->is_lock ? 'Unlock' : 'Lock' }} trip {{ $trip->trip_number }}?</b>
            <small style="color: #5b6b78">{{ $trip->is_lock ? 'Boxes can be added or removed again.' : 'No more boxes can be added or removed.' }}</small>
            <span style="display: flex; gap: .5rem; justify-content: flex-end"><button type="button" x-on:click="ask = null" style="{{ $btn }}">Cancel</button>
                <button type="button" wire:click="toggleLock({{ $trip->id }})" x-on:click="ask = null" wire:loading.attr="disabled" style="{{ $btn }}; background: #0e2433; color: #fff; box-shadow: none">{{ $trip->is_lock ? 'Yes, unlock' : 'Yes, lock' }}</button></span>
        </div>
        @if ($trip->is_active)
            @php($left = (int) $trip->boxes_total - (int) $trip->boxes_done)
            <div x-show="ask === 'close'" x-cloak style="display: flex; flex-direction: column; gap: .6rem; padding: .9rem; border-radius: .9rem; background: #fdecea">
                <b>Close trip {{ $trip->trip_number }}?</b>
                <small style="color: #5b6b78">{{ $left ? $left.' '.str('box')->plural($left).' not received yet. ' : '' }}Closing hides the trip from the open list.</small>
                {{-- Part 132 (board 161): loaded but not received --}}
                @php($nr = \App\Support\Trips\CloseCheck::notReceived(\App\Models\Whdeliverylog::find($trip->id))->count())
                @if ($nr)
                    <b style="font-size: .9rem">⚠ {{ $nr }} {{ str('box')->plural($nr) }} loaded, not received. What happened to them?</b>
                    @foreach (['look' => ['🔎 Still on the truck: look again', 'Do not close yet. Scan them at Receive transfer when found.'], 'missing' => ['⚠ Report them missing', 'Close; they go to Missing and the office follows up.'], 'back' => ['↩ Back to the sending warehouse', 'They never left: off this transfer, back on the floor.']] as $k => [$t1, $t2])
                        <label style="display: flex; gap: .55rem; align-items: flex-start; padding: .5rem .6rem; border-radius: .6rem; background: #fff; cursor: pointer"><input type="radio" value="{{ $k }}" x-model="leftover" style="margin-top: .25rem"><span><b style="font-size: .88rem">{{ $t1 }}</b><br><small style="color: #5b6b78">{{ $t2 }}</small></span></label>
                    @endforeach
                @endif
                <input type="text" x-model="why" maxlength="200" placeholder="Why (required)" x-show="leftover !== 'look' || {{ $nr ? 'false' : 'true' }}" style="padding: .55rem .7rem; border-radius: .6rem; border: 1px solid #dde3e8; color: #0e2433; background: #fff">
                <span style="display: flex; gap: .5rem; justify-content: flex-end"><button type="button" x-on:click="ask = null" style="{{ $btn }}">Cancel</button>
                    <button type="button" x-show="leftover === 'look' && {{ $nr ? 'true' : 'false' }}" x-on:click="ask = null" style="{{ $btn }}; background: #0e2433; color: #fff; box-shadow: none">Keep it open</button>
                    <button type="button" x-show="leftover !== 'look' || {{ $nr ? 'false' : 'true' }}" x-bind:disabled="! why.trim()" x-bind:class="! why.trim() ? 'opacity-50' : ''" x-on:click="$wire.closeTripWhy({{ $trip->id }}, why, leftover); ask = null; why = ''" style="{{ $btn }}; background: #c0392b; color: #fff; box-shadow: none">Close the trip</button></span>
            </div>
        @else
            <div x-show="ask === 'reopen'" x-cloak style="display: flex; flex-direction: column; gap: .6rem; padding: .9rem; border-radius: .9rem; background: #f4f6f8">
                <b>Open trip {{ $trip->trip_number }} again?</b>
                <span style="display: flex; gap: .5rem; justify-content: flex-end"><button type="button" x-on:click="ask = null" style="{{ $btn }}">Cancel</button>
                    <button type="button" wire:click="reopenTrip({{ $trip->id }})" x-on:click="ask = null" style="{{ $btn }}; background: #0e2433; color: #fff; box-shadow: none">Yes, open it</button></span>
            </div>
        @endif
        <small style="color: #5b6b78">Lock and Close ask first.</small>
    </aside>
</div>
