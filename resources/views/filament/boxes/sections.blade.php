<x-filament-panels::page>
<form wire:submit="save" class="ds-ws">
    <div class="ds-ws__by">
        <span><small>Sections by</small>
            <span class="ds-ws__seg">
                <button type="button" wire:click="setBy('province')" @class(['is-on' => $by === 'province'])>Province · default</button>
                <button type="button" wire:click="setBy('city')" @class(['is-on' => $by === 'city'])>City</button>
                <button type="button" wire:click="setBy('both')" @class(['is-on' => $by === 'both'])>Province and city</button>
            </span></span>
    </div>
    @if ($by === 'both')
        <p class="ds-ws__citynote">Province and city: add provinces, cities, or both to a section. A city always wins over its province, so a Zamboanga City box goes to the section that has Zamboanga City even if another section has Zamboanga del Sur.</p>
    @elseif ($by === 'city')
        <p class="ds-ws__citynote">City mode: each section lists cities and municipalities, always with their province (San Jose, Nueva Ecija is not San Jose, Batangas). Your province choices are kept: switch back to Province any time.</p>
    @endif
    <div class="ds-ws__top">
        <label class="ds-ws__wh"><span>Warehouse</span>
            <select wire:model.live="warehouseId">@foreach ($warehouses as $id => $name)<option value="{{ $id }}">{{ $name }}</option>@endforeach</select>
        </label>
        <span class="ds-ws__acts">
            @if ($labelsUrl && count($rows))<x-filament::button tag="a" :href="$labelsUrl" target="_blank" color="gray" icon="heroicon-o-printer">Print QR labels</x-filament::button>@endif
            {{-- Part 89 (board 124) --}}
            @if ($labelsUrl && count($rows))<x-filament::button tag="a" :href="route('sections.lane-signs', ['warehouse' => $this->warehouseId])" target="_blank" color="warning" icon="heroicon-o-printer">Print lane signs</x-filament::button>@endif
        </span>
    </div>

    {{-- Part 127 (board 158c): the partner hubs of this warehouse, and the hubs no section goes to yet --}}
    <section class="ds-board__panel ds-ws__box" style="display: grid; gap: .6rem">
        <b>⌂ Partner hubs of {{ $warehouses[$this->warehouseId] ?? 'this warehouse' }} · {{ $hubBoard->count() }} <small class="ds-te__hint">boxes waiting here, not on a trip</small></b>
        <span class="ds-nt__chips">
            @forelse ($hubBoard as $hid => $r)
                <span class="ds-nt__chip"><i style="background: {{ \App\Support\Hubs\HubAreas::color($hid) }}"></i>{{ $r['hub']->hub_name }} · {{ implode(', ', $r['sections']) }} <small>{{ $r['boxes'] }}</small></span>
            @empty
                <small class="ds-te__hint">No section here goes to a hub yet (“Goes to”).</small>
            @endforelse
        </span>
        @if ($noSection->isNotEmpty())
            <div style="border-radius: .6rem; background: #fff7ed; padding: .6rem .8rem; display: grid; gap: .4rem">
                <b>⚠ Hubs with no section yet · {{ $noSection->count() }} <small class="ds-te__hint">not in Create trip until a section goes to them</small></b>
                <span class="ds-nt__chips">@foreach ($noSection as $h)<button type="button" class="ds-nt__chip" wire:click="addHubSection({{ $h->id }})">{{ $h->hub_name }} <small>+ Add section</small></button>@endforeach</span>
            </div>
        @endif
    </section>

    {{-- Part 166d: confirm box for removing a section --}}
    <div x-data="{ open: false, i: null, code: '', name: '' }" x-cloak
         x-on:ds-ask-remove.window="i = $event.detail.i; code = ($wire.rows[i] || {}).code || '?'; name = ($wire.rows[i] || {}).name || ''; open = true"
         x-on:keydown.escape.window="open = false">
        <div x-show="open" x-transition.opacity style="position: fixed; inset: 0; z-index: 60; display: grid; place-items: center; background: rgba(15, 23, 42, .45); padding: 1rem" x-on:click.self="open = false">
            <div role="dialog" aria-modal="true" aria-labelledby="ds-rm-title" style="width: 100%; max-width: 24rem; background: #fff; color: #1f2937; border-radius: .9rem; padding: 1.25rem; box-shadow: 0 20px 50px rgba(0,0,0,.25)">
                <h3 id="ds-rm-title" style="font-size: 1.1rem; font-weight: 800; margin: 0 0 .4rem">Remove section <span x-text="code"></span>?</h3>
                <p style="margin: 0 0 .3rem; font-weight: 600" x-text="name"></p>
                <p style="margin: 0 0 1rem; font-size: .9rem; color: #4b5563">It is removed when you press Save. Boxes in it move to the section that has their province, or to Check address.</p>
                <div style="display: flex; justify-content: flex-end; gap: .5rem">
                    <button type="button" x-on:click="open = false" style="padding: .5rem 1rem; border-radius: .6rem; border: 1px solid #d1d5db; font-weight: 700">Cancel</button>
                    <button type="button" x-on:click="$wire.removeRow(i); open = false" style="padding: .5rem 1rem; border-radius: .6rem; background: #d64236; color: #fff; font-weight: 800">Remove</button>
                </div>
            </div>
        </div>
    </div>

    <section class="ds-board__panel ds-ws__list">
        <div @class(['ds-ws__row', 'is-head', 'has-spots' => $spotsOn])><span>Code</span><span>Name</span><span>Kind</span><span>Goes to</span><span>{{ ['city' => 'Receiver cities and municipalities', 'both' => 'Receiver provinces and cities'][$by] ?? 'Receiver provinces' }}</span>@if ($spotsOn)<span class="ds-ws__new">Spots (optional)</span>@endif<span></span></div>
        @forelse ($rows as $i => $r)
            @continue(! empty($r['gone']))
            <div @class(['ds-ws__row', 'has-spots' => $spotsOn]) wire:key="sec-{{ $r['id'] ?? 'n'.$i }}">
                <span @class(['ds-ws__code', 'is-dupe' => isset($dupes[$i])]) style="--c: {{ $r['color'] }}">
                    <b @class(['ds-ws__badge', \App\Support\Boxes\Sections::codeSize($r['code'])])>{{ $r['code'] ?: '?' }}</b>
                    <span class="ds-ws__codein"><input type="text" wire:model.live.debounce.400ms="rows.{{ $i }}.code" maxlength="{{ $codeMax }}" aria-label="Code" placeholder="Code"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M4 20h4L19 9l-4-4L4 16v4Z"/><path d="m13.5 6.5 4 4"/></svg></span>
                    <select wire:model.live="rows.{{ $i }}.color" aria-label="Color">@foreach ($colors as $c)<option value="{{ $c }}">{{ $c }}</option>@endforeach</select>
                    @if (isset($dupes[$i]))<small class="ds-ws__codeerr">{{ $dupes[$i] }}</small>@endif
                </span>
                <input type="text" wire:model="rows.{{ $i }}.name" placeholder="Cebu hub" aria-label="Name">
                <select wire:model.live="rows.{{ $i }}.kind" aria-label="Kind">@foreach ($kinds as $k => $l)<option value="{{ $k }}">{{ $l }}</option>@endforeach</select>
                <select wire:model="rows.{{ $i }}.to" aria-label="Goes to">@foreach ($targets as $k => $l)<option value="{{ $k }}">{{ $l }}</option>@endforeach</select>
                @if ($r['kind'] === 'area')
                    <span class="ds-ws__places">
                        @foreach ($by === 'both' ? ['provinces', 'cities'] : [$by === 'city' ? 'cities' : 'provinces'] as $lk)
                            @php($list = $r[$lk] ?? [])
                            @php($isCity = $lk === 'cities')
                            @if ($by !== 'both' || $list || $lk === 'provinces' || ($pickRow === $i && $pickKind === 'cities'))
                            <span @class(['ds-ws__field', 'is-open' => $pickRow === $i && ($by !== 'both' || $pickKind === $lk)])>
                                @if ($by === 'both')<small class="ds-ws__lk">{{ $isCity ? 'Cities' : 'Provinces' }}</small>@endif
                                @foreach ($list as $v)
                                    <span @class(['ds-ws__chip', 'is-city' => $isCity])>{{ $isCity ? '📍 ' : '' }}{{ $v }}<button type="button" wire:click="removePlace({{ $i }}, @js($v), '{{ $lk }}')" aria-label="Remove {{ $v }}">✕</button></span>
                                @endforeach
                                <button type="button" class="ds-ws__add" wire:click="openPick({{ $i }}, '{{ $lk }}')">{{ $list ? ($isCity ? '+ add a city' : '+ add a province') : ($isCity ? 'Pick cities…' : 'Pick provinces…') }}</button>
                            </span>
                            @endif
                        @endforeach
                        @if ($by === 'both' && empty($r['cities']) && ! ($pickRow === $i && $pickKind === 'cities'))
                            <button type="button" class="ds-ws__add ds-ws__addcity" wire:click="openPick({{ $i }}, 'cities')">+ City</button>
                        @endif
                        @if ($pickRow === $i)
                            <span class="ds-ws__pop">
                                <input type="text" wire:model.live.debounce.250ms="pickQ" placeholder="{{ ($by === 'city' || ($by === 'both' && $pickKind === 'cities')) ? 'Type to search: san jose…' : 'Type to search: nue…' }}" aria-label="Search" autofocus>
                                <span class="ds-ws__opts">
                                    @forelse ($options as $o)
                                        <button type="button" wire:click="addPlace(@js($o['value']))" @if (! empty($o['fromBoxes'])) style="background: #eff6ff" @endif><b>{{ $o['value'] }}@if (! empty($o['fromBoxes'])) <span style="font-size: .65rem; font-weight: 900; color: #fff; background: #2563eb; border-radius: 999px; padding: 1px 7px; margin-left: 4px; vertical-align: middle">FROM BOXES</span>@endif @if (($o['boxes'] ?? null) !== null)<span style="float: right; font-weight: 800; color: {{ $o['boxes'] ? '#15803d' : '#5b6b78' }}">{{ $o['boxes'] }} {{ $o['boxes'] === 1 ? 'box' : 'boxes' }}</span>@endif</b>@if ($o['in'])<small>In Section {{ $o['in'] }} · pick to move it here</small>@endif</button>
                                    @empty
                                        <small class="ds-ws__none">{{ ($by === 'city' || ($by === 'both' && $pickKind === 'cities')) ? 'No city with that name.' : 'No province with that name.' }}</small>
                                    @endforelse
                                </span>
                                <button type="button" class="ds-ws__done" wire:click="closePick">Done</button>
                            </span>
                        @endif
                    </span>
                @else
                    <small class="ds-ws__muted">{{ $r['kind'] === 'check' ? 'Boxes with no '.(['city' => 'city', 'both' => 'city or province'][$by] ?? 'province').', or one no section has.' : 'Boxes coming back from the hubs.' }}</small>
                @endif
                @if ($spotsOn)
                    <span class="ds-ws__spots">
                        <span class="ds-ws__spotsw"><button type="button" role="switch" aria-checked="{{ $r['use_spots'] ? 'true' : 'false' }}" wire:click="toggleSpots({{ $i }})" @class(['ds-te__switch', 'is-on' => $r['use_spots']])><i></i></button><small>{{ $r['use_spots'] ? count($r['spots']).' '.Str::plural('spot', count($r['spots'])) : 'No spots · one area' }}</small></span>
                        @if ($r['use_spots'])
                            <span class="ds-ws__spotlist">@foreach ($r['spots'] as $sp)<span class="ds-ws__spot">{{ $sp }}<button type="button" wire:click="removeSpot({{ $i }}, @js($sp))" aria-label="Remove spot {{ $sp }}">✕</button></span>@endforeach<button type="button" class="ds-ws__addspot" wire:click="addSpot({{ $i }})">+ add</button></span>
                        @endif
                    </span>
                @endif
                {{-- Part 166d: ✕ always opens a confirm box on the page (no browser pop-up) --}}
                <button type="button" class="ds-ws__del" x-data x-on:click="$dispatch('ds-ask-remove', { i: {{ $i }} })" aria-label="Remove">✕</button>
            </div>
        @empty
            <div class="ds-ws__empty">
                <p>No sections yet for this warehouse. Without sections, unloading works as before.</p>
                <x-filament::button type="button" wire:click="suggest">Start with one section per hub</x-filament::button>
            </div>
        @endforelse
        <div class="ds-ws__newrow">
            <b>New section</b>
            <label><small>Code</small><input type="text" wire:model="newCode" maxlength="{{ $codeMax }}" placeholder="e.g. DV" aria-label="New section code" wire:keydown.enter.prevent="addRow"></label>
            <label class="is-name"><small>Name</small><input type="text" wire:model="newName" placeholder="e.g. Davao area" aria-label="New section name" wire:keydown.enter.prevent="addRow"></label>
            <x-filament::button type="button" color="gray" wire:click="addRow" icon="heroicon-o-plus">Add section</x-filament::button>
            @error('newCode')<small class="ds-ws__codeerr">{{ $message }}</small>@enderror
        </div>
        @error('rows')<p class="ds-ws__err">{{ $message }}</p>@enderror
        @foreach ($errors->get('rows.*') as $msgs)<p class="ds-ws__err">{{ $msgs[0] }}</p>@break @endforeach
    </section>

    <div class="ds-ws__two">
        <section class="ds-board__panel ds-ws__box">
            <h3>At unload</h3>
            <label class="ds-ws__toggle"><input type="checkbox" wire:model="labelScan"><span><b>Also scan the section label</b><small>Off: a box is saved in its section when it is scanned at the container. On: the crew also scans the QR on the section (once for a cartful of boxes).</small></span></label>
            <label class="ds-ws__toggle is-new"><input type="checkbox" wire:model.live="spotsOn"><span><b>Use spots inside sections (C1, C2…) <em class="ds-ws__newpill">new</em></b><small>{{ $spotsOn ? 'On: switch spots on for the sections that have racks (Spots column). At unload the crew scans the spot’s QR, taps it, or presses Skip.' : 'Off: sections only, like today.' }}</small></span></label>
            <p class="ds-ws__muted">Start with this off, for speed. Switch it on if boxes are often not where the system says.</p>
        </section>
        <section class="ds-board__panel ds-ws__box ds-ws__try">
            <h3>Try an address</h3>
            <p class="ds-ws__muted">Which section a box goes to, with the sections on this page (saved or not).</p>
            <span class="ds-ws__tryin"><input type="text" wire:model.live.debounce.400ms="tryCity" placeholder="City, e.g. Zamboanga City" aria-label="City"><input type="text" wire:model.live.debounce.400ms="tryProvince" placeholder="Province, e.g. Zamboanga del Sur" aria-label="Province"></span>
            @if ($try)
                <span class="ds-ws__tryout" style="--c: {{ $try['color'] }}"><b @class(['ds-ws__badge', \App\Support\Boxes\Sections::codeSize($try['code'])])>{{ $try['code'] }}</b><span><strong>{{ $try['name'] }}</strong><small>{{ $try['why'] }}</small></span></span>
            @endif
        </section>
        <section class="ds-board__panel ds-ws__box">
            <h3>How it works</h3>
            <p class="ds-ws__muted">At unload the Scan app shows the section for each box, from the receiver's {{ ['city' => 'city', 'both' => 'city (or else its province)'][$by] ?? 'province' }}, and keeps a customer's boxes together ("box 2 of 3"). A box with no {{ ['city' => 'city', 'both' => 'city or province'][$by] ?? 'province' }}, or one no section has, goes to <b>Check address</b>. Boxes for another warehouse can go straight onto a waiting truck.</p>
            <p class="ds-ws__muted ds-ws__spotnote"><b>Spots:</b> only in the sections where you switch them on. At unload the crew scans the spot’s QR, taps it, or presses Skip; a box with no spot is still in its section.</p>
        </section>
    </div>
    <div><x-filament::button type="submit">Save</x-filament::button></div>
</form>
</x-filament-panels::page>
