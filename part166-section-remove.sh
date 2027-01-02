#!/usr/bin/env bash
#
# Dispatch System — Part 166: section remove button
# Only the files changed in this step; the rest of your project is left as it is.
#
#   cd /var/www/vhosts/icargoxpress.net/wmsv2.icargoxpress.net   (or your project folder)
#   bash part166-section-remove.sh

set -euo pipefail
[ -f artisan ] || { echo "Run this from inside your DispatchSystem project folder (the one with 'artisan')."; exit 1; }

STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP="../DispatchSystem-backup-$STAMP.tar.gz"
echo "▶ Backing up the files this update changes to $BACKUP"
# Part 160: only the files this update changes (not the whole project and its photos): seconds, not minutes
DS_FILES=('resources/views/filament/boxes/sections.blade.php')
DS_HAVE=(); for f in "${DS_FILES[@]}"; do [ -e "$f" ] && DS_HAVE+=("$f"); done
if [ ${#DS_HAVE[@]} -gt 0 ]; then tar -czf "$BACKUP" "${DS_HAVE[@]}"; else tar -czf "$BACKUP" --files-from /dev/null; fi
{ ls -1t ../DispatchSystem-backup-*.tar.gz 2>/dev/null || true; } | tail -n +6 | while read -r f; do rm -f "$f"; done   # keep the last 5

echo "▶ Writing 1 files (next to the old ones first, then all at once)"

# ---------------------------------------------------------------- resources/views/filament/boxes/sections.blade.php
mkdir -p 'resources/views/filament/boxes'
cat > 'resources/views/filament/boxes/sections.blade.php.ds-new' <<'DISPATCH_FILE_END_0'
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

    <section class="ds-board__panel ds-ws__list">
        <div @class(['ds-ws__row', 'is-head', 'has-spots' => $spotsOn])><span>Code</span><span>Name</span><span>Kind</span><span>Goes to</span><span>{{ ['city' => 'Receiver cities and municipalities', 'both' => 'Receiver provinces and cities'][$by] ?? 'Receiver provinces' }}</span>@if ($spotsOn)<span class="ds-ws__new">Spots (optional)</span>@endif<span></span></div>
        @forelse ($rows as $i => $r)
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
                {{-- Part 166: asks on the page itself (a browser that blocks pop-ups made ✕ do nothing) --}}
                <span x-data="{ sure: false }" style="display: inline-flex; align-items: center; gap: .3rem">
                    <button type="button" class="ds-ws__del" x-show="! sure" x-on:click="sure = true; setTimeout(() => sure = false, 5000)" aria-label="Remove">✕</button>
                    <button type="button" x-show="sure" x-cloak wire:click="removeRow({{ $i }})" style="padding: .3rem .6rem; border-radius: .5rem; background: #d64236; color: #fff; font-weight: 800; font-size: .8rem; white-space: nowrap">Remove {{ $r['code'] }}?</button>
                </span>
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
DISPATCH_FILE_END_0

# all new files go in place together (no half old, half new code while people work)
mv -f 'resources/views/filament/boxes/sections.blade.php.ds-new' 'resources/views/filament/boxes/sections.blade.php'

# Part 160: on the server the caches are not cleared here; they are replaced at the end, so pages stay fast
if php artisan list --raw 2>/dev/null | grep -q "^test "; then echo "▶ Clearing caches"; php artisan optimize:clear; php artisan filament:optimize-clear >/dev/null 2>&1 || true; else echo "▶ Caches stay on until they are replaced at the end"; fi
php artisan queue:restart >/dev/null 2>&1 || true   # the worker picks up the new code

echo "▶ Running the tests"
if php artisan list --raw 2>/dev/null | grep -q "^test "; then php artisan test --filter="WarehouseSectionsTest" || echo "Some tests failed — send the red text for help."; else echo "  (tests skipped: the test tools are not installed here)"; fi

# Part 119: on the server, cache settings, routes, views and Filament again (faster pages). Never on a computer with the test tools.
echo "▶ Caching for speed"
if php artisan list --raw 2>/dev/null | grep -q "^test "; then echo "  (skipped here: only on the server)"; elif [ "${NO_CACHE:-0}" = 1 ]; then echo "  (left off: see above)"; else
  # Part 156: 512 MB (the command line has 128 MB), one more try after 5 s, and the error shown when it still fails
  ds_cache() { php -d memory_limit=512M artisan optimize >/tmp/ds-cache.log 2>&1 && php -d memory_limit=512M artisan filament:optimize >>/tmp/ds-cache.log 2>&1 && php -d memory_limit=512M artisan route:list >/dev/null 2>>/tmp/ds-cache.log; }
  if ds_cache || { sleep 5; ds_cache; }; then echo "  ✓ settings, routes, views and Filament cached"
  else php artisan optimize:clear >/dev/null 2>&1 || true; php artisan filament:optimize-clear >/dev/null 2>&1 || true; echo "  ⚠ caching did not work, so it is left off (it turns on by itself within 5 minutes). Why:"; grep -iE "error|exception|exhausted|fail" /tmp/ds-cache.log | head -3 | cut -c1-200 || true; fi
fi

echo
echo "✓ Done. Backup: $BACKUP"
