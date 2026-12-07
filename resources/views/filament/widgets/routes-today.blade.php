<x-filament-widgets::widget>
<section class="ds-cb__card ds-rd">
    <span class="ds-rd__head"><b>🛣️ Today by route</b><small>{{ now()->format('D, M j') }} · tap a route to see only its trips</small><a href="{{ $routesUrl }}">Delivery routes ›</a></span>
    <div class="ds-rd__grid">
        @foreach ($cards as $c)
            <button type="button" wire:click="pick({{ $c['id'] }})" @class(['ds-rd__card', 'is-off' => ! $c['day']])>
                <span class="ds-rd__name"><i style="background: {{ $c['color'] }}"></i><b>{{ $c['name'] }}</b></span>
                <small>{{ $c['day'] || $c['trips'] ? $c['trips'].' '.($c['trips'] === 1 ? 'trip' : 'trips').' · '.$c['boxes'].' '.($c['boxes'] === 1 ? 'box' : 'boxes') : 'No trips today' }}</small>
                <span class="ds-rd__bar"><i style="width: {{ $c['pct'] }}%; background: {{ $c['color'] }}"></i></span>
                @if (! $c['day'] && ! $c['trips'])
                    <small class="ds-rd__muted">{{ $c['days'] }} · {{ $c['wait'] }} waiting</small>
                @elseif ($c['wait'])
                    <small class="ds-rd__warn">⚠️ {{ $c['wait'] }} {{ $c['wait'] === 1 ? 'box has' : 'boxes have' }} no trip yet</small>
                @else
                    <small class="ds-rd__ok">✓ every box has a trip</small>
                @endif
            </button>
        @endforeach
    </div>
    @if ($none)<small class="ds-rd__muted">{{ $none }} {{ $none === 1 ? 'box has' : 'boxes have' }} no route · <a href="{{ $routesUrl }}">give them a route ›</a></small>@endif
</section>
</x-filament-widgets::widget>
