<x-filament-panels::page>
<div class="ds-rt" x-data>
    <span class="ds-rt__pill">🏭 {{ $whName }} · delivers direct, no partner hub · only the Warehouse panel has routes</span>
    <div class="ds-rt__grid">
        {{-- left: the routes --}}
        <section class="ds-cb__card ds-rt__list">
            <span class="ds-rt__head"><b>Routes</b><small>{{ $routes->count() }} {{ $routes->count() === 1 ? 'route' : 'routes' }} · {{ array_sum($waiting) }} boxes waiting</small>
                <button type="button" wire:click="newRoute" wire:loading.attr="disabled" class="ds-rt__add">+ New route</button></span>
            @forelse ($routes as $r)
                <button type="button" wire:click="pick({{ $r->id }})" @class(['ds-rt__route', 'is-on' => $sel === $r->id])>
                    <i style="background: {{ $r->color }}"></i>
                    <span class="ds-rt__rname"><b>{{ $r->name }}</b><small>{{ $r->places->map(fn ($p) => $p->city ?: 'All of '.$p->province)->take(6)->join(', ') ?: 'No cities yet' }}{{ $r->places->count() > 6 ? ' +'.($r->places->count() - 6) : '' }}</small></span>
                    <span class="ds-rt__rnum"><b>{{ $waiting[$r->id] ?? 0 }} boxes</b><small>{{ $daysText($r) }}</small></span>
                </button>
            @empty
                <span class="ds-rt__empty">No routes yet. Tap <b>+ New route</b>, or type a name on the right (e.g. MM-South) and tap <b>Create route</b>. Then tap the cities of the route.</span>
            @endforelse
            @if ($lone->isNotEmpty())
                <div class="ds-rt__lone">
                    <b>⚠️ {{ $lone->count() }} {{ $lone->count() === 1 ? 'city has' : 'cities have' }} boxes but no route</b>
                    @foreach ($lone as $l)
                        <span><em>{{ $l['city'] ?: 'All of '.$l['province'] }}, {{ $l['province'] }} · {{ $l['n'] }} {{ $l['n'] === 1 ? 'box' : 'boxes' }}</em>
                            @if ($selRoute)<button type="button" wire:click="addLone(@js($l['province']), @js($l['city']))">Add to {{ $selRoute->name }}</button>@endif</span>
                    @endforeach
                    <small>Boxes with no route still show on Plan trips and Assign invoices (“No route”), so no box is left behind. If a partner hub delivers a province, add it to Hub areas instead.</small>
                </div>
            @endif
        </section>

        {{-- right: the selected route --}}
        <section class="ds-cb__card ds-rt__edit">
            <span class="ds-rt__head"><i class="ds-rt__dot" style="background: {{ $color }}"></i><b>{{ $selRoute ? $selRoute->name : 'New route' }}</b>
                @if ($selRoute)<small>{{ $waiting[$selRoute->id] ?? 0 }} boxes waiting · {{ $selRoute->places->count() }} {{ $selRoute->places->count() === 1 ? 'place' : 'places' }}</small>@endif</span>
            <div class="ds-rt__form">
                <label><b>Name</b><input type="text" wire:model="name" x-ref="routeName" x-on:ds-route-name.window="$nextTick(() => { $refs.routeName.focus(); $refs.routeName.select() })" class="ds-te__input" placeholder="Type a name, e.g. MM-South" maxlength="60">@error('name')<small class="ds-nt__err">{{ $message }}</small>@enderror</label>
                <span><b>Days of the trips</b><span class="ds-nt__chips">@foreach ($dayNames as $k => $d)<button type="button" wire:click="toggleDay('{{ $k }}')" @class(['ds-nt__chip', 'is-on' => in_array($k, $days, true)])>{{ $d }}</button>@endforeach</span><small class="ds-te__hint">None picked = every day.</small></span>
                <label><b>Default truck</b><select wire:model="truckId" class="ds-te__input"><option value="">— none —</option>@foreach ($trucks as $t)<option value="{{ $t->id }}">{{ $t->plate_no }}{{ $t->category ? ' · '.$t->category : '' }}</option>@endforeach</select><small class="ds-te__hint">Picked by itself on New trip by hand; the truck's crew is the driver.</small></label>
                <span><b>Colour</b><span class="ds-rt__colors">@foreach ($colors as $c)<button type="button" wire:click="pickColor('{{ $c }}')" @class(['is-on' => $color === $c]) style="background: {{ $c }}" title="{{ $c }}"></button>@endforeach</span></span>
            </div>
            <span class="ds-rt__save"><button type="button" wire:click="save" class="ds-nt__go">{{ $selRoute ? 'Save route' : 'Create route' }}</button>
                {{-- Part 119g: Remove route opens its own window (the in-page ask did not work for some) --}}
                @if ($selRoute)<span class="ds-rt__del" wire:key="rt-del-{{ $selRoute->id }}">{{ $this->removeRouteAction }}</span>@endif</span>

            <div @class(['ds-rt__places', 'is-locked' => ! $selRoute])>
                <b>Places of the route</b>
                @if (! $selRoute)<small class="ds-te__hint">Create the route first, then pick its cities.</small>@endif
                <span class="ds-nt__chips">
                    @foreach ($places as $pk => $p)
                        <button type="button" wire:click="pickProv(@js($pk))" @class(['ds-nt__chip', 'is-on' => $prov === $pk])>{{ $p['province'] }} <small>{{ $p['n'] }}</small></button>
                    @endforeach
                </span>
                @if ($prov && isset($places[$prov]))
                    @php($pp = $places[$prov])
                    <span class="ds-rt__whole">
                        <button type="button" wire:click="toggleProvince(@js($pp['province']))" @class(['ds-rt__city', 'is-mine' => $selRoute && $pp['route'] === $selRoute->id, 'is-other' => $pp['route'] && (! $selRoute || $pp['route'] !== $selRoute->id)])>
                            <em>{{ $selRoute && $pp['route'] === $selRoute->id ? '✓' : ($pp['route'] ? '●' : '+') }}</em>All of {{ $pp['province'] }}
                            @if ($pp['route'] && isset($byId[$pp['route']]))<small style="color: {{ $byId[$pp['route']]->color }}">{{ $byId[$pp['route']]->name }}</small>@endif</button>
                        <small class="ds-te__hint">Every city of the province, except cities on another route.</small>
                    </span>
                    <span class="ds-rt__cities">
                        @foreach ($pp['cities'] as $ck => $c)
                            @php($own = $c['route'])
                            <button type="button" wire:click="toggleCity(@js($pp['province']), @js($c['city']))" @class(['ds-rt__city', 'is-mine' => $selRoute && $own === $selRoute->id, 'is-other' => $own && (! $selRoute || $own !== $selRoute->id), 'is-none' => ! $own && ! $pp['route']])>
                                <em>{{ $selRoute && $own === $selRoute->id ? '✓' : ($own ? '●' : '+') }}</em>{{ $c['city'] }} <small>{{ $c['n'] }}</small>@if ($h = $hubOf($pp['province'], $c['city']))<i class="ds-rt__hub" title="Also covered by {{ $h }} (Hub areas). Sort to trips: Direct or Hub.">⇢ {{ $h }}</i>@endif
                                @if ($own && isset($byId[$own]) && (! $selRoute || $own !== $selRoute->id))<small style="color: {{ $byId[$own]->color }}">{{ $byId[$own]->name }}</small>@endif
                            </button>
                        @endforeach
                    </span>
                    <small class="ds-te__hint">✓ on this route · ● on another route (tap to move it here) · + no route yet · ⇢ a hub also covers it (Sort to trips: Direct or Hub). A city is on one route only.</small>
                @elseif (empty($places))
                    <small class="ds-te__hint">No boxes are waiting in this warehouse now. Type a place below.</small>
                @endif
                @if ($selRoute)
                    <span class="ds-rt__type"><input type="text" wire:model="newProv" class="ds-te__input" placeholder="Province (e.g. Cavite)"><input type="text" wire:model="newCity" class="ds-te__input" placeholder="City (empty = the whole province)"><button type="button" wire:click="addPlace" class="ds-nt__chip">+ Add</button></span>
                    @error('newProv')<small class="ds-nt__err">{{ $message }}</small>@enderror
                @endif
            </div>
        </section>
    </div>
</div>
</x-filament-panels::page>
