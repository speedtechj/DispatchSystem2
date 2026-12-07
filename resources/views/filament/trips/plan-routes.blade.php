{{-- Part 56 (board 98 B): Plan trips › Direct › 🛣️ By route --}}
<div class="ds-pr">
    <section class="ds-cb__card ds-pr__head">
        <span><b>{{ $routeCards->count() }} {{ Str::plural('trip', $routeCards->count()) }} by route</b>
            <small>{{ $routeCards->where('day', true)->count() }} on today's routes · {{ $routeCards->sum('boxes') }} boxes · the boxes go on the trip when you press Create (combos together)</small></span>
        @if ($routesUrl)<a href="{{ $routesUrl }}" class="ds-te__link">Delivery routes ›</a>@endif
    </section>

    @if ($routeCards->isEmpty())
        <p class="ds-cb__card ds-pt__noai">No boxes of a route are waiting for a trip.@if ($routeNone['boxes']) {{ $routeNone['boxes'] }} {{ Str::plural('box', $routeNone['boxes']) }} have no route: use ✦ By AI, or give their cities a route.@endif</p>
    @endif

    <div class="ds-pr__grid">
        @foreach ($routeCards as $t)
            <div @class(['ds-pr__card', 'is-off' => ! $t['on'] && ! $t['madeAs'], 'is-made' => (bool) $t['madeAs']]) wire:key="rt-{{ $t['i'] }}-{{ $t['name'] }}">
                <span class="ds-pr__top"><i style="background: {{ $t['color'] }}"></i><b>{{ $t['name'] }}</b>
                    <em @class(['is-made' => (bool) $t['madeAs'], 'is-off' => ! $t['day'] && ! $t['madeAs']])>{{ $t['madeAs'] ? 'Made' : ($t['day'] ? 'Ready' : 'Not a day of this route') }}</em></span>
                <small class="ds-pr__cities">{{ collect($t['cities'])->pluck('city')->join(', ') }}</small>
                <span class="ds-pr__load"><b>{{ $t['boxes'] }} {{ Str::plural('box', $t['boxes']) }}</b><span class="ds-tl__bar"><i style="width: {{ $t['pct'] }}%; background: {{ $t['color'] }}"></i></span><small>{{ $t['load'] }} / {{ $t['cap'] }} space</small></span>
                @if ($t['madeAs'])
                    <span class="ds-pr__done">✓ Trip {{ $t['madeAs']['number'] }} · {{ $t['madeAs']['boxes'] }} {{ Str::plural('box', $t['madeAs']['boxes']) }}{{ $t['madeAs']['truck'] ? ' · '.$t['madeAs']['truck'] : '' }}
                        @if ($tripsPage)<a href="{{ $tripsPage::getUrl('index') }}" class="ds-te__link">Open in Delivery trips ›</a>@endif</span>
                @else
                    <span class="ds-pr__row">
                        <button type="button" wire:click="cycleRouteTruck({{ $t['i'] }})" @class(['ds-pt__truck', 'is-free' => $t['truck'] && $t['truck']['state'] === 'free', 'is-busy' => $t['truck'] && $t['truck']['state'] === 'busy'])>🚚 {{ $t['truck'] ? $t['truck']['plate'] : 'No truck yet' }}@if ($t['truck'] && $t['truck']['state'] === 'busy') · after {{ $t['truck']['on'] }}@endif <span>▾</span></button>
                        <label class="ds-pr__switch"><input type="checkbox" wire:click="toggleRouteTrip({{ $t['i'] }})" @checked($t['on'])> {{ $t['on'] ? 'On' : 'Off' }}</label>
                    </span>
                    @if ($t['split'])<small class="ds-pr__note">Bigger than one truck: split, nearby cities together.</small>@endif
                    @if (! $t['day'])<small class="ds-pr__note is-warn">Days of this route: {{ $t['daysText'] }}. Switch it on to send it anyway.</small>@endif
                    @if ($t['mergeInto'] !== null)<button type="button" wire:click="mergeRouteTrip({{ $t['i'] }})" class="ds-pr__merge">➕ {{ $t['mergeText'] }}</button>@endif
                    <button type="button" wire:click="createRouteTrip({{ $t['i'] }})" wire:loading.attr="disabled" class="ds-pr__make">Create this trip</button>
                @endif
            </div>
        @endforeach
    </div>

    @if ($routeNone['boxes'])
        <span class="ds-cb__card ds-pr__none"><b>No route · {{ $routeNone['boxes'] }} {{ Str::plural('box', $routeNone['boxes']) }}</b><small>{{ implode(', ', $routeNone['cities']) }}</small><small>Plan them with ✦ By AI, or give their cities a route @if ($routesUrl) on <a href="{{ $routesUrl }}" class="ds-te__link">Delivery routes ›</a>@endif.</small></span>
    @endif

    @php($onRoute = $routeCards->filter(fn ($t) => $t['on'] && ! $t['madeAs']))
    <footer class="ds-cb__card ds-pr__foot">
        <span><b>{{ $onRoute->count() }} {{ Str::plural('trip', $onRoute->count()) }} switched on · about {{ $onRoute->sum('boxes') }} boxes</b><small>Create this trip makes one · Create all makes every trip switched on · each trip keeps its route</small></span>
        <button type="button" wire:click="createRouteAll" wire:loading.attr="disabled" class="ds-pr__all" @disabled($onRoute->isEmpty())>Create all ({{ $onRoute->count() }})</button>
    </footer>
</div>
