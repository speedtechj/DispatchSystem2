<x-filament-panels::page>
<div class="ds-sp">
{{-- Part 127 (board 158c): Hubs · island & sea is a tab of Warehouse coverage --}}
@php($dsCovTabs = \Filament\Facades\Filament::getCurrentPanel()?->getId() === 'admin' && \App\Filament\Pages\HubIslands::canAccess() && \App\Filament\Pages\WarehouseCoverage::canAccess())
@if ($dsCovTabs)
    <span class="ds-nt__chips" style="margin-bottom: .75rem">
        <a href="{{ \App\Filament\Pages\WarehouseCoverage::getUrl() }}" @class(['ds-nt__chip', 'is-on' => false])>Provinces</a>
        <a href="{{ \App\Filament\Pages\HubIslands::getUrl() }}" @class(['ds-nt__chip', 'is-on' => true])>Hubs · island &amp; sea</a>
    </span>
@endif
    <p class="ds-board__muted">Only hubs reached <b>by sea</b> show in Sea shipments → trip to the port. Visayas and Mindanao start as By sea, Luzon as By truck. Change a hub if you reach it differently (for example a Luzon hub by RoRo, like Palawan or Mindoro).</p>
    <section class="ds-board__panel ds-sp__table">
        <div class="ds-sp__tr is-isl is-head"><span>Hub</span><span>Island group</span><span>How boxes get there</span><span>Usual port</span></div>
        @foreach ($hubs as $r)
            <div class="ds-sp__tr is-isl" wire:key="hi-{{ $r['h']->id }}">
                <span><b>{{ $r['h']->hub_name }}</b><small>{{ $r['h']->is_company ? 'Partner hub' : 'Main hub' }}{{ $r['set'] ? '' : ' · suggested from '.$r['suggest']['from'] }}</small></span>
                <span><select wire:change="setIsland({{ $r['h']->id }}, $event.target.value)" aria-label="Island of {{ $r['h']->hub_name }}">@foreach ($islands as $k => $l)<option value="{{ $k }}" @selected($r['island'] === $k)>{{ $l }}{{ ! $r['set'] && $r['island'] === $k ? ' (suggested)' : '' }}</option>@endforeach</select></span>
                <span>
                    @if ($r['h']->is_company)
                        @if ($canPick)
                            {{-- Part 112 (board 144): three ways --}}
                            <span style="display: flex; gap: .3rem; flex-wrap: wrap">
                                @foreach (['truck' => '🚚 By truck', 'sea' => '🚢 By sea', 'pick' => '🤝 Partner picks up'] as $wk => $wl)
                                    @php($on = $wk === 'pick' ? $r['pick'] : ($wk === 'sea' ? ($r['sea'] && ! $r['pick']) : (! $r['sea'] && ! $r['pick'])))
                                    <button type="button" wire:click="setWay({{ $r['h']->id }}, '{{ $wk }}')" @class(['ds-sp__way', 'is-sea' => $on]) style="flex: 1; white-space: nowrap">{{ $wl }}</button>
                                @endforeach
                            </span>
                            @if ($r['pick'])<small>Their truck takes the boxes at our warehouse. They ship them themselves.</small>@endif
                        @else
                            <button type="button" wire:click="toggleSea({{ $r['h']->id }})" @class(['ds-sp__way', 'is-sea' => $r['sea']])>{{ $r['sea'] ? '🚢 By sea · shows in Sea shipments' : '🚚 By truck' }}</button>
                        @endif
                    @else
                        <small>Main hub: the boxes start here</small>
                    @endif
                </span>
                <span>@if ($r['h']->is_company)<input type="text" value="{{ $r['port'] }}" placeholder="{{ $r['lastPort'] ?: 'e.g. Cebu Port' }}" wire:change="setPort({{ $r['h']->id }}, $event.target.value)" aria-label="Usual port">@endif</span>
            </div>
        @endforeach
    </section>
</div>
</x-filament-panels::page>
