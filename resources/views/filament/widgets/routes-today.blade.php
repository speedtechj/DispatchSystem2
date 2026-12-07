<x-filament-widgets::widget>
<section class="ds-cb__card ds-rd">
    <span class="ds-rd__head"><b>🛣️ Ngayong araw ayon sa ruta</b><small>{{ now()->format('D, M j') }} · pindutin ang ruta para makita lang ang mga trip nito</small><a href="{{ $routesUrl }}">Mga ruta ›</a></span>
    <div class="ds-rd__grid">
        @foreach ($cards as $c)
            <button type="button" wire:click="pick({{ $c['id'] }})" @class(['ds-rd__card', 'is-off' => ! $c['day']])>
                <span class="ds-rd__name"><i style="background: {{ $c['color'] }}"></i><b>{{ $c['name'] }}</b></span>
                <small>{{ $c['day'] || $c['trips'] ? $c['trips'].' trip · '.$c['boxes'].' box' : 'Walang biyahe ngayon' }}</small>
                <span class="ds-rd__bar"><i style="width: {{ $c['pct'] }}%; background: {{ $c['color'] }}"></i></span>
                @if (! $c['day'] && ! $c['trips'])
                    <small class="ds-rd__muted">{{ $c['days'] }} · {{ $c['wait'] }} box naghihintay</small>
                @elseif ($c['wait'])
                    <small class="ds-rd__warn">⚠️ {{ $c['wait'] }} box wala pang trip</small>
                @else
                    <small class="ds-rd__ok">✓ lahat ng box may trip</small>
                @endif
            </button>
        @endforeach
    </div>
    @if ($none)<small class="ds-rd__muted">{{ $none }} box na walang ruta · <a href="{{ $routesUrl }}">lagyan ng ruta ›</a></small>@endif
</section>
</x-filament-widgets::widget>
