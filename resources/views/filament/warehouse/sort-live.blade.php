<x-filament-panels::page>
<div class="ds-sl" wire:poll.10s>
    @if ($noRoutes)
        <p class="ds-cb__card ds-pt__noai">This warehouse has no delivery routes yet. Make them in <a href="{{ $routesUrl }}" class="ds-te__link">Delivery routes ›</a>; then the pickers can use Scan app › 🛣️ Sort to trips.</p>
    @endif
    <div class="ds-sl__stats">
        <span><b>{{ $today['ok'] }}</b><small>sorted onto trips today</small></span>
        <span @class(['is-bad' => $today['bad']])><b>{{ $today['bad'] }}</b><small>not allowed (went back)</small></span>
        <span @class(['is-warn' => $today['full']])><b>{{ $today['full'] }}</b><small>truck full</small></span>
        <span><b>{{ $today['people']->count() }}</b><small>{{ $today['people']->pluck('name')->join(', ') ?: 'nobody sorting yet' }}</small></span>
    </div>

    <section class="ds-cb__card">
        <span class="ds-sl__head"><b>Trips filling up</b><small>Open route trips (not locked, not on the road). The picker ticks them in the Scan app.</small></span>
        <div class="ds-sl__trips">
            @forelse ($trips as $t)
                <div class="ds-sl__trip" x-data="{ open: false }" wire:key="sl-{{ $t['id'] }}">
                    <span class="ds-sl__tname"><i style="background: {{ $t['color'] }}"></i><b>{{ $t['name'] }}</b><small>{{ $t['number'] }}{{ $t['plate'] ? ' · '.$t['plate'] : '' }}</small></span>
                    <span class="ds-sl__bar"><i style="width: {{ $t['cap'] ? min(100, round($t['space'] / $t['cap'] * 100)) : 0 }}%; background: {{ $t['color'] }}"></i></span>
                    <small>{{ $t['boxes'] }} {{ Str::plural('box', $t['boxes']) }} · {{ \App\Support\BoxSizes::fmt($t['space']) }}/{{ \App\Support\TruckSpace::show($t['cap']) }} space · {{ $today['byTrip'][$t['id']] ?? 0 }} sorted today</small>
                    <button type="button" x-on:click="open = ! open" class="ds-te__link" x-text="open ? 'Hide load order' : 'Load order ›'"></button>
                    <div x-show="open" x-cloak class="ds-sl__load">
                        @forelse (collect($t['stops'])->sortBy('load') as $st)<span><em>{{ $st['load'] }}</em>Load {{ $st['city'] }} <small>stop {{ count($t['stops']) - $st['load'] + 1 }} · {{ $st['boxes'] }}</small></span>@empty<small>No boxes yet.</small>@endforelse
                        <small>The last stop goes on first, so the first stop is at the door.</small>
                    </div>
                </div>
            @empty
                <small class="ds-te__hint">No open route trips. Make them in Plan trips › 🛣️ By route, or New trip by hand with a route.</small>
            @endforelse
        </div>
    </section>

    <div class="ds-sl__two">
        <section class="ds-cb__card">
            <span class="ds-sl__head"><b>Not allowed today</b><small>Each one went back to its section. Only the office can put one on a trip anyway.</small></span>
            @forelse ($bad as $b)
                @php($s = $b['s'])
                <div class="ds-sl__bad" wire:key="slb-{{ $s->id }}">
                    <span><b class="ds-sl__code">{{ $s->code }}</b> {{ trim(Str::title((string) $s->city).', '.Str::title((string) $s->province), ', ') }} <em @class(['is-warn' => $s->result === 'full'])>{{ str_replace('_', ' ', $s->result) }}</em><small>{{ $s->created_at->format('g:i A') }} · {{ $s->user?->first_name }}</small></span>
                    @if ($b['route'])
                        <span class="ds-sl__ai">{{ $b['route']['ai'] ? '🤖 AI' : '✦ Suggestion' }}: <b style="color: {{ $b['route']['color'] }}">{{ $b['route']['name'] }}</b> · {{ $b['route']['why'] }}
                            <button type="button" wire:click="addPlace(@js((string) $s->province), @js((string) $s->city), {{ $b['route']['route'] }})">Add {{ Str::title((string) $s->city) ?: 'it' }} to {{ $b['route']['name'] }}</button></span>
                    @endif
                    @if ($s->invoice_id && $b['into'] && $s->result === 'full')
                        <button type="button" class="ds-sl__any" wire:click="putAnyway({{ $s->invoice_id }}, {{ $b['into']['id'] }})" wire:confirm="Put {{ $s->code }} on {{ $b['into']['name'] }} anyway? The truck is full.">Put on {{ $b['into']['name'] }} anyway</button>
                    @endif
                </div>
            @empty
                <small class="ds-te__hint">Nothing was refused today.</small>
            @endforelse
        </section>

        <section class="ds-cb__card">
            <span class="ds-sl__head"><b>Combos not whole</b><small>One customer, more boxes: the rest are still in the warehouse.</small></span>
            @forelse ($combos as $c)
                <span class="ds-sl__combo"><b class="ds-sl__code">{{ $c['inv'] }}</b>{{ $c['name'] }}<em>{{ $c['have'] }} / {{ $c['total'] }}</em><small>{{ $c['where'] ?: 'not in a section' }}</small></span>
            @empty
                <small class="ds-te__hint">Every combo on the trips is whole.</small>
            @endforelse
        </section>
    </div>

    <section class="ds-cb__card ds-sl__aibox">
        <span class="ds-sl__head"><b>{{ $aiOn ? '🤖' : '✦' }} Help for the routes</b><small>{{ $aiOn ? 'Sort to trips helper is on (Settings → AI): it reads the addresses.' : 'Suggestions from the rules (same province). Turn on “Sort to trips helper” in Settings → AI to read the full address.' }} You approve every change.</small></span>
        <div class="ds-sl__two">
            <div>
                <b class="ds-sl__sub">Cities refused as “no route” this week</b>
                @forelse ($fixes as $f)
                    <span class="ds-sl__fix"><span><b>{{ $f['city'] ?: 'All of '.$f['province'] }}</b>, {{ $f['province'] }} · {{ $f['n'] }} {{ Str::plural('box', $f['n']) }}</span>
                        @if ($f['route'])<button type="button" wire:click="addPlace(@js($f['province']), @js($f['city']), {{ $f['route']['route'] }})">Add to {{ $f['route']['name'] }}</button>@else<a href="{{ $routesUrl }}" class="ds-te__link">Delivery routes ›</a>@endif</span>
                @empty
                    <small class="ds-te__hint">No city was refused for “no route” this week.</small>
                @endforelse
            </div>
            <div>
                <b class="ds-sl__sub">End-of-sort note</b>
                @if ($note)
                    <div class="ds-sl__note">@foreach ($note as $l)<span>{{ $l }}</span>@endforeach<small>{{ $noteAi ? 'Written by the AI from today’s numbers.' : 'From today’s numbers.' }}</small></div>
                @endif
                <span class="ds-sl__btns"><button type="button" wire:click="writeNote(false)">Write the note</button>@if ($aiOn)<button type="button" wire:click="writeNote(true)" wire:loading.attr="disabled">🤖 Write it with AI</button>@endif</span>
            </div>
        </div>
    </section>

    <section class="ds-cb__card">
        <span class="ds-sl__head"><b>Every scan today</b><small>Newest first</small></span>
        @forelse ($log as $s)
            <span class="ds-sl__log"><em>{{ $s->result === 'ok' ? '✅' : (in_array($s->result, \App\Support\Warehouses\Sorter::BAD, true) ? '❌' : ($s->result === 'full' ? '⚠️' : '↺')) }}</em><b class="ds-sl__code">{{ $s->code }}</b><span>{{ str_replace('_', ' ', $s->result) }}{{ $s->trip ? ' · '.$s->trip->trip_number : '' }} · {{ trim(Str::title((string) $s->city).', '.Str::title((string) $s->province), ', ') }}</span><small>{{ $s->created_at->format('g:i A') }} · {{ $s->user?->first_name }}</small></span>
        @empty
            <small class="ds-te__hint">No scan yet today. The pickers use Scan app › 🛣️ Sort to trips.</small>
        @endforelse
    </section>
</div>
</x-filament-panels::page>
