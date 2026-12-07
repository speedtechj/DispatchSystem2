<x-filament-panels::page>
<div class="ds-rt">
    <span class="ds-rt__pill">🏭 {{ $whName }} · direct, walang hub · Warehouse panel lang ang may ruta</span>
    <div class="ds-rt__grid">
        {{-- left: the routes --}}
        <section class="ds-cb__card ds-rt__list">
            <span class="ds-rt__head"><b>Mga ruta</b><small>{{ $routes->count() }} ruta · {{ array_sum($waiting) }} box na naghihintay</small>
                <button type="button" wire:click="newRoute" class="ds-rt__add">+ Bagong ruta</button></span>
            @forelse ($routes as $r)
                <button type="button" wire:click="pick({{ $r->id }})" @class(['ds-rt__route', 'is-on' => $sel === $r->id])>
                    <i style="background: {{ $r->color }}"></i>
                    <span class="ds-rt__rname"><b>{{ $r->name }}</b><small>{{ $r->places->map(fn ($p) => $p->city ?: 'Buong '.$p->province)->take(6)->join(', ') ?: 'Wala pang lungsod' }}{{ $r->places->count() > 6 ? ' +'.($r->places->count() - 6) : '' }}</small></span>
                    <span class="ds-rt__rnum"><b>{{ $waiting[$r->id] ?? 0 }} box</b><small>{{ $daysText($r) }}</small></span>
                </button>
            @empty
                <span class="ds-rt__empty">Wala pang ruta. Gumawa ng una sa kanan: pangalan (hal. MM-South), araw, truck, tapos pindutin ang mga lungsod.</span>
            @endforelse
            @if ($lone->isNotEmpty())
                <div class="ds-rt__lone">
                    <b>⚠️ {{ $lone->count() }} lungsod na may box pero walang ruta</b>
                    @foreach ($lone as $l)
                        <span><em>{{ $l['city'] ?: 'Buong '.$l['province'] }}, {{ $l['province'] }} · {{ $l['n'] }} box</em>
                            @if ($selRoute)<button type="button" wire:click="addLone(@js($l['province']), @js($l['city']))">Idagdag sa {{ $selRoute->name }}</button>@endif</span>
                    @endforeach
                    <small>Lalabas pa rin sa Plan trips at Assign invoices ang box na walang ruta (“Walang ruta”), kaya walang box na maiiwan.</small>
                </div>
            @endif
        </section>

        {{-- right: the selected route --}}
        <section class="ds-cb__card ds-rt__edit">
            <span class="ds-rt__head"><i class="ds-rt__dot" style="background: {{ $color }}"></i><b>{{ $isNew ? 'Bagong ruta' : $name }}</b>
                @if ($selRoute)<small>{{ $waiting[$selRoute->id] ?? 0 }} box na naghihintay · {{ $selRoute->places->count() }} lugar</small>@endif</span>
            <div class="ds-rt__form">
                <label><b>Pangalan</b><input type="text" wire:model="name" class="ds-te__input" placeholder="MM-South" maxlength="60">@error('name')<small class="ds-nt__err">{{ $message }}</small>@enderror</label>
                <span><b>Araw ng biyahe</b><span class="ds-nt__chips">@foreach ($dayNames as $k => $d)<button type="button" wire:click="toggleDay('{{ $k }}')" @class(['ds-nt__chip', 'is-on' => in_array($k, $days, true)])>{{ $d }}</button>@endforeach</span><small class="ds-te__hint">Walang napili = araw-araw.</small></span>
                <label><b>Default na truck</b><select wire:model="truckId" class="ds-te__input"><option value="">— wala —</option>@foreach ($trucks as $t)<option value="{{ $t->id }}">{{ $t->plate_no }}{{ $t->category ? ' · '.$t->category : '' }}</option>@endforeach</select><small class="ds-te__hint">Kusang pipiliin sa New trip by hand; ang crew ng truck ang driver.</small></label>
                <span><b>Kulay</b><span class="ds-rt__colors">@foreach ($colors as $c)<button type="button" wire:click="pickColor('{{ $c }}')" @class(['is-on' => $color === $c]) style="background: {{ $c }}" title="{{ $c }}"></button>@endforeach</span></span>
            </div>
            <span class="ds-rt__save"><button type="button" wire:click="save" class="ds-nt__go">{{ $isNew ? 'Gawin ang ruta' : 'I-save ang ruta' }}</button>
                @if ($selRoute)<button type="button" wire:click="remove" wire:confirm="Alisin ang ruta {{ $selRoute->name }}? Hindi gagalaw ang mga trip na nagawa na." class="ds-rt__del">Alisin ang ruta</button>@endif</span>

            <div @class(['ds-rt__places', 'is-locked' => ! $selRoute])>
                <b>Mga lugar ng ruta</b>
                @if (! $selRoute)<small class="ds-te__hint">Gawin muna ang ruta, saka pumili ng mga lungsod.</small>@endif
                <span class="ds-nt__chips">
                    @foreach ($places as $pk => $p)
                        <button type="button" wire:click="pickProv(@js($pk))" @class(['ds-nt__chip', 'is-on' => $prov === $pk])>{{ $p['province'] }} <small>{{ $p['n'] }}</small></button>
                    @endforeach
                </span>
                @if ($prov && isset($places[$prov]))
                    @php($pp = $places[$prov])
                    <span class="ds-rt__whole">
                        <button type="button" wire:click="toggleProvince(@js($pp['province']))" @class(['ds-rt__city', 'is-mine' => $selRoute && $pp['route'] === $selRoute->id, 'is-other' => $pp['route'] && (! $selRoute || $pp['route'] !== $selRoute->id)])>
                            <em>{{ $selRoute && $pp['route'] === $selRoute->id ? '✓' : ($pp['route'] ? '●' : '+') }}</em>Buong {{ $pp['province'] }}
                            @if ($pp['route'] && isset($byId[$pp['route']]))<small style="color: {{ $byId[$pp['route']]->color }}">{{ $byId[$pp['route']]->name }}</small>@endif</button>
                        <small class="ds-te__hint">Lahat ng lungsod ng probinsya, maliban sa nasa ibang ruta.</small>
                    </span>
                    <span class="ds-rt__cities">
                        @foreach ($pp['cities'] as $ck => $c)
                            @php($own = $c['route'])
                            <button type="button" wire:click="toggleCity(@js($pp['province']), @js($c['city']))" @class(['ds-rt__city', 'is-mine' => $selRoute && $own === $selRoute->id, 'is-other' => $own && (! $selRoute || $own !== $selRoute->id), 'is-none' => ! $own && ! $pp['route']])>
                                <em>{{ $selRoute && $own === $selRoute->id ? '✓' : ($own ? '●' : '+') }}</em>{{ $c['city'] }} <small>{{ $c['n'] }}</small>
                                @if ($own && isset($byId[$own]) && (! $selRoute || $own !== $selRoute->id))<small style="color: {{ $byId[$own]->color }}">{{ $byId[$own]->name }}</small>@endif
                            </button>
                        @endforeach
                    </span>
                    <small class="ds-te__hint">✓ nasa rutang ito · ● nasa ibang ruta (pindutin para ilipat dito) · + wala pang ruta. Isang ruta lang bawat lungsod.</small>
                @elseif (empty($places))
                    <small class="ds-te__hint">Walang box na naghihintay sa bodegang ito ngayon.</small>
                @endif
                @if ($selRoute)
                    <span class="ds-rt__type"><input type="text" wire:model="newProv" class="ds-te__input" placeholder="Probinsya (hal. Cavite)"><input type="text" wire:model="newCity" class="ds-te__input" placeholder="Lungsod (blangko = buong probinsya)"><button type="button" wire:click="addPlace" class="ds-nt__chip">+ Idagdag</button></span>
                    @error('newProv')<small class="ds-nt__err">{{ $message }}</small>@enderror
                @endif
            </div>
        </section>
    </div>
</div>
</x-filament-panels::page>
