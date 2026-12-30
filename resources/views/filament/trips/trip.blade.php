<x-filament-panels::page>
<div class="ds-tp">
    <section class="ds-tp__steps" aria-label="Trip steps">
        @foreach ($steps as $s)
            <span @class(['ds-tp__step', 'is-'.$s['state']])><b>{{ $s['n'] }} {{ $s['label'] }}</b><small>{{ $s['who'] }}</small></span>
        @endforeach
    </section>

    <section class="ds-board__panel ds-tp__card">
        <header class="ds-tp__head">
            <strong>{{ $trip->trip_number }}{{ $trip->destination ? ' → '.$trip->destination->hub_name : '' }}</strong>
            <span class="ds-cb__pill is-{{ $stage }}">{{ $stageInfo[0] }}</span>
        </header>
        @if (\App\Support\Trips\CityTrips::ready() && ($tc = $trip->cities()->get())->isNotEmpty())
            <p class="ds-tp__cities">📍 {{ $tc->first()->province }} › {{ $tc->pluck('city')->join(', ') }} · {{ $trip->is_lock ? 'locked: no more boxes join' : 'new boxes of these cities can still join (New boxes)' }}@if ($trip->plan_why)<small>✦ {{ $trip->plan_why }}</small>@endif</p>
        @endif

        <div class="ds-tp__tiles">
            <span><small>Truck</small><b>{{ $trip->truck?->plate_no ?? 'No truck yet' }}</b><small>{{ $rental ? 'Rental · '.($rental['company'] ?? '—').' · ' : '' }}{{ $truckState === 'Free' && $rental ? 'Returned' : $truckState }}</small></span>
            <span><small>Boxes</small><b>{{ $boxes }}</b></span>
            @if ($rental)
                <span><small>Rental cost</small><b>{{ $rental['cost'] !== null ? '₱'.number_format($rental['cost']).' · '.(\App\Support\Rentals::RATES[$rental['rate']] ?? '') : '—' }}</b><small>{{ $rental['perBox'] ? 'about ₱'.number_format($rental['perBox']).' per box' : 'not known yet' }}</small></span>
            @endif
            <span><small>Leadman took the trip</small><b>{{ $took ?? '—' }}</b></span>
        </div>

        <div class="ds-tp__crewhead"><b>Crew on this trip</b><small>Copied from the truck team · change it for this trip only with Crew on this trip (top right)</small></div>
        @forelse ($crew as $c)
            <span @class(['ds-tp__person', 'is-swap' => $c->replaces_user_id])>
                <i>{{ collect(explode(' ', (string) $c->user?->full_name))->map(fn ($w) => mb_substr($w, 0, 1))->take(2)->join('') }}</i>
                <span><b>{{ $c->user?->full_name }}</b><small>{{ $c->role ?? $c->user?->workposition?->position_description }}@if ($c->replaces_user_id) · this trip only, instead of {{ $c->replaces?->full_name }}{{ $c->reason ? ' ('.(\App\Support\TripFlow::SWAP_REASONS[$c->reason] ?? $c->reason).')' : '' }}@endif</small></span>
            </span>
        @empty
            <p class="ds-cb__none">{{ $trip->truck_id ? 'No crew on this trip. Click Crew on this trip (top right) to choose who goes.' : 'No truck and no crew yet. Pick the truck in Boxes & edit (top right): its team is copied here. Or click Crew on this trip to choose people now.' }}</p>
        @endforelse

        @if ($rental)
            <span class="ds-tp__person"><i>R</i><span><b>{{ $rental['driver'] ?: 'Rental driver' }}</b><small>Rental driver · written on the trip for the records · our leadman rides along with the driver app</small></span></span>
        @endif
        @if ($lockChecks)
            @php($allOk = collect($lockChecks)->every('ok'))
            <div @class(['ds-tp__lock', 'is-ok' => $allOk])>
                <span class="ds-tp__lockhead"><b>🔒 Lock the trip</b><small>Only here, on the Trip page · the button at the top right</small></span>
                @foreach ($lockChecks as $c)
                    <span @class(['ds-tp__check', 'is-ok' => $c['ok']])><i>{{ $c['ok'] ? '✓' : '!' }}</i><span><b>{{ $c['title'] }}</b><small>{{ $c['sub'] }}</small></span></span>
                @endforeach
                <small>{{ $allOk ? 'All green: lock it now.' : 'Not ready yet.' }}{{ $autoLock ? ' It also locks by itself when the lead man takes the trip with every check green.' : '' }}</small>
            </div>
        @endif
        @foreach ($warnings as $w)
            <p @class(['ds-tp__warn', 'is-'.$w['tone']])>{{ $w['text'] }}</p>
        @endforeach

        {{-- Part 115 (board 147): History of this trip --}}
        @if ($history->isNotEmpty())
            <details style="padding: .8rem 1rem; border-radius: 1rem; background: #fff; box-shadow: 0 0 0 1px #dde3e8; color: #0e2433">
                <summary style="cursor: pointer; font-weight: 800">History · {{ $history->count() }} {{ Str::plural('change', $history->count()) }}</summary>
                <div style="display: flex; flex-direction: column; gap: .3rem; margin-top: .6rem; font-size: .88rem">
                    @foreach ($history as $h)
                        <span><span style="color: #5b6b78">{{ $h->created_at?->format('M j g:i A') }}</span> · <b>{{ $h->who() }}</b> · {{ $h->whatChanged() }}</span>
                    @endforeach
                </div>
            </details>
        @endif

        {{-- Part 162 (board 171): Boxes on this trip, read only --}}
        @php($tb = $tripBoxes)
        @php($c = $tb['counts'])
        @php($pillSt = ['loaded' => ['Loaded', '#dcfce7', '#15803d'], 'not' => ['Not loaded', '#eef1f4', '#5b6b78'], 'delivered' => ['Delivered', '#dbeafe', '#1d4ed8'], 'returned' => ['Returned', '#fef3c7', '#b45309']])
        <div style="display: flex; flex-direction: column; gap: .8rem; padding: 1rem 1.1rem; border-radius: 1rem; background: #fff; box-shadow: 0 0 0 1px #dde3e8; color: #0e2433">
            <span style="display: flex; justify-content: space-between; align-items: flex-start; gap: 1rem; flex-wrap: wrap">
                <span><b style="font-size: 1.1rem">Boxes on this trip</b><br><small style="color: #5b6b78">Read only{{ $tb['history'] ? ' · click a box for its history' : '' }}</small></span>
                <span style="display: flex; gap: 1rem; flex-wrap: wrap; align-items: baseline">
                    <span><b style="font-size: 1.3rem">{{ $c['all'] }}</b> <small style="color: #5b6b78">boxes</small></span>
                    <span><b style="font-size: 1.3rem; color: #15803d">{{ $c['loaded'] }}</b> <small style="color: #5b6b78">loaded</small></span>
                    <span><b style="font-size: 1.3rem">{{ $c['not'] }}</b> <small style="color: #5b6b78">not loaded</small></span>
                    <span><b style="font-size: 1.3rem; color: #1d4ed8">{{ $c['delivered'] }}</b> <small style="color: #5b6b78">delivered</small></span>
                </span>
            </span>
            @php($done = $c['all'] ? round(($c['loaded'] + $c['delivered']) / $c['all'] * 100) : 0)
            <span style="height: 8px; border-radius: 9px; background: #eef1f4; overflow: hidden"><span style="display: block; height: 100%; width: {{ $done }}%; background: #15803d; border-radius: 9px"></span></span>
            <span style="display: flex; justify-content: space-between; gap: .8rem; flex-wrap: wrap; align-items: center">
                <span style="display: flex; gap: .4rem; flex-wrap: wrap">
                    @foreach (['all' => 'All', 'not' => 'Not loaded', 'loaded' => 'Loaded', 'delivered' => 'Delivered', 'returned' => 'Returned'] as $k => $label)
                        <button type="button" wire:click="setBoxTab('{{ $k }}')" style="padding: .4rem .75rem; border-radius: .6rem; font-weight: 800; font-size: .82rem; {{ $boxTab === $k ? 'background: #0e2433; color: #fff' : 'background: #eef1f4; color: #0e2433' }}">{{ $label }} <span style="opacity: .7">{{ $c[$k] }}</span></button>
                    @endforeach
                </span>
                <input type="search" wire:model.live.debounce.400ms="boxQ" placeholder="Find a box number" style="padding: .45rem .7rem; border-radius: .6rem; border: 1px solid #dde3e8; width: 15rem; background: #fff; color: #0e2433">
            </span>
            <div style="overflow-x: auto">
                <table style="width: 100%; border-collapse: collapse; font-size: .88rem">
                    <thead><tr style="text-align: left; color: #5b6b78; font-size: .75rem"><th style="padding: .3rem .4rem">Box</th><th style="padding: .3rem .4rem">Consolidator</th><th style="padding: .3rem .4rem">City</th><th style="padding: .3rem .4rem">Province</th><th style="padding: .3rem .4rem">Section</th><th style="padding: .3rem .4rem">On the truck</th></tr></thead>
                    <tbody>
                        @forelse ($tb['rows'] as $r)
                            @php([$t, $bg, $fg] = $pillSt[$r['state']])
                            <tr style="border-top: 1px solid #eef1f4">
                                <td style="padding: .45rem .4rem; font-weight: 800">@if ($tb['history'])<a href="{{ $tb['history']::getUrl(['box' => $r['box']]) }}" style="color: #0e2433; text-decoration: underline">{{ $r['box'] }}</a>@else{{ $r['box'] }}@endif</td>
                                <td style="padding: .45rem .4rem">{{ $r['who'] }}</td>
                                <td style="padding: .45rem .4rem">{{ $r['city'] }}</td>
                                <td style="padding: .45rem .4rem; color: #5b6b78">{{ $r['province'] }}</td>
                                <td style="padding: .45rem .4rem">{{ $r['section'] ?? '—' }}</td>
                                <td style="padding: .45rem .4rem"><span style="padding: .15rem .6rem; border-radius: 99px; font-weight: 800; font-size: .75rem; background: {{ $bg }}; color: {{ $fg }}">{{ $t }}</span></td>
                            </tr>
                        @empty
                            <tr><td colspan="6" style="padding: .8rem .4rem; color: #5b6b78">No boxes here.</td></tr>
                        @endforelse
                    </tbody>
                </table>
            </div>
            <span style="display: flex; justify-content: space-between; align-items: center"><small style="color: #5b6b78">Showing {{ $tb['shown'] }} of {{ $tb['matching'] }}</small>
                @if ($tb['matching'] > $tb['shown'])<button type="button" wire:click="moreBoxes" style="padding: .4rem .8rem; border-radius: .6rem; background: #eef1f4; font-weight: 800; font-size: .82rem">Show 25 more</button>@endif</span>
        </div>

        {{-- Part 112 (board 144): the partner's own truck takes the boxes here --}}
        @if ($pickupHub)
            @php($in = 'padding: .55rem .7rem; border-radius: .6rem; border: 1px solid #dde3e8; width: 100%; background: #fff; color: #0e2433')
            <div style="display: flex; flex-direction: column; gap: .7rem; padding: 1rem 1.1rem; border-radius: 1rem; background: #fff; box-shadow: 0 0 0 1px #dde3e8; color: #0e2433">
                <span style="display: flex; gap: .5rem; align-items: center; flex-wrap: wrap"><b style="font-size: 1.05rem">🤝 Hand over to {{ $pickupHub->hub_name }}</b>
                    <small style="padding: .15rem .5rem; border-radius: .4rem; background: #e8e0fb; color: #5b3fb5; font-weight: 800">Partner picks up</small></span>
                @if ($pickup)
                    <span style="font-size: .92rem">✓ Picked up {{ $pickup->picked_at?->format('M j g:i A') }} · truck <b>{{ $pickup->plate }}</b> · driver <b>{{ $pickup->driver }}</b> · <b>{{ $pickup->boxes }}</b> boxes{{ $pickup->signature ? ' · signed' : '' }}</span>
                    <span style="display: flex; gap: .4rem; flex-wrap: wrap">
                        @foreach ((array) $pickup->photos as $ph)<a href="{{ \Illuminate\Support\Facades\Storage::disk('public')->url($ph) }}" target="_blank" rel="noopener"><img src="{{ \Illuminate\Support\Facades\Storage::disk('public')->url($ph) }}" alt="Handover photo" style="width: 4rem; height: 4rem; object-fit: cover; border-radius: .5rem"></a>@endforeach
                        @if ($pickup->signature)<img src="{{ \Illuminate\Support\Facades\Storage::disk('public')->url($pickup->signature) }}" alt="Signature" style="height: 4rem; border-radius: .5rem; background: #f4f6f8">@endif
                    </span>
                @elseif ($trip->is_active)
                    <small style="color: #5b6b78">Their truck takes the boxes here. No sea shipment from us.</small>
                    <div style="display: grid; grid-template-columns: repeat(auto-fit, minmax(13rem, 1fr)); gap: .6rem">
                        <label style="display: flex; flex-direction: column; gap: .25rem"><small style="color: #5b6b78">Their truck plate</small><input type="text" wire:model="hoPlate" maxlength="40" style="{{ $in }}">@error('hoPlate')<small style="color: #c0392b">{{ $message }}</small>@enderror</label>
                        <label style="display: flex; flex-direction: column; gap: .25rem"><small style="color: #5b6b78">Their driver</small><input type="text" wire:model="hoDriver" maxlength="120" style="{{ $in }}">@error('hoDriver')<small style="color: #c0392b">{{ $message }}</small>@enderror</label>
                        <label style="display: flex; flex-direction: column; gap: .25rem"><small style="color: #5b6b78">Boxes handed over (count) · {{ $pickupCounts['loaded'] }} loaded</small><input type="number" wire:model="hoCount" min="0" placeholder="{{ $pickupCounts['loaded'] }}" style="{{ $in }}">@error('hoCount')<small style="color: #c0392b">{{ $message }}</small>@enderror</label>
                        <label style="display: flex; flex-direction: column; gap: .25rem"><small style="color: #5b6b78">Photo (up to 5)</small><input type="file" wire:model="hoPhotos" accept="image/*" capture="environment" multiple style="{{ $in }}">@error('hoPhotos.*')<small style="color: #c0392b">{{ $message }}</small>@enderror</label>
                    </div>
                    @if (count($pickupCounts['islands']) > 1 || $pickupCounts['unknown'])
                        <span style="display: flex; gap: .4rem; flex-wrap: wrap; align-items: center; font-size: .9rem"><b>By island:</b>
                            @foreach ($pickupCounts['islands'] as $isl => $n)<span style="padding: .2rem .55rem; border-radius: .45rem; background: #eef2f7; font-weight: 800">{{ \App\Support\Shipping\Islands::ISLANDS[$isl] ?? Str::title($isl) }} {{ $n }}</span>@endforeach
                            @if ($pickupCounts['unknown'])<span style="padding: .2rem .55rem; border-radius: .45rem; background: #fff4c6; color: #7a5a00; font-weight: 800">⚠ {{ $pickupCounts['unknown'] }} province not known → hub island</span>@endif
                        </span>
                    @endif
                    <div x-data="{ drawing: false, has: false,
                            pos(e) { const r = this.$refs.pad.getBoundingClientRect(); const p = e.touches ? e.touches[0] : e; return [p.clientX - r.left, p.clientY - r.top] },
                            start(e) { this.drawing = true; const c = this.$refs.pad.getContext('2d'); c.lineWidth = 2.5; c.lineCap = 'round'; c.strokeStyle = '#0e2433'; c.beginPath(); c.moveTo(...this.pos(e)) },
                            move(e) { if (! this.drawing) return; const c = this.$refs.pad.getContext('2d'); c.lineTo(...this.pos(e)); c.stroke(); this.has = true },
                            end() { if (! this.drawing) return; this.drawing = false; if (this.has) $wire.set('hoSign', this.$refs.pad.toDataURL('image/png'), false) },
                            clear() { const p = this.$refs.pad; p.getContext('2d').clearRect(0, 0, p.width, p.height); this.has = false; $wire.set('hoSign', null, false) } }"
                         wire:ignore style="display: flex; flex-direction: column; gap: .25rem">
                        <span style="display: flex; justify-content: space-between"><small style="color: #5b6b78">Signature of their driver</small><button type="button" x-on:click="clear()" style="font-size: .8rem; color: #1d6fb8; font-weight: 700">Clear</button></span>
                        <canvas x-ref="pad" width="600" height="140" style="width: 100%; max-width: 600px; height: 140px; border-radius: .6rem; border: 1px solid #dde3e8; background: #fff; touch-action: none"
                                x-on:mousedown="start($event)" x-on:mousemove="move($event)" x-on:mouseup="end()" x-on:mouseleave="end()"
                                x-on:touchstart.prevent="start($event)" x-on:touchmove.prevent="move($event)" x-on:touchend="end()"></canvas>
                    </div>
                    @if ($pickupLeft->isNotEmpty())
                        <span style="padding: .55rem .75rem; border-radius: .6rem; background: #fff4c6; font-size: .88rem">⚠ {{ $pickupLeft->count() }} {{ Str::plural('customer', $pickupLeft->count()) }} {{ $pickupLeft->count() === 1 ? 'has' : 'have' }} a box left behind ({{ $pickupLeft->map(fn ($o) => $o['have'].' of '.$o['of'])->join(', ') }}). You can still hand over: the office is told.</span>
                    @endif
                    <button type="button" wire:click="handover" wire:loading.attr="disabled" wire:target="handover,hoPhotos" style="padding: .7rem 1rem; border-radius: .7rem; background: #0e2433; color: #fff; font-weight: 800">Picked up by partner · {{ $pickupCounts['loaded'] }} {{ Str::plural('box', $pickupCounts['loaded']) }}</button>
                @endif
            </div>
        @endif

        @if ($next)
            <div class="ds-tp__next">
                <span><b>Next trip waiting for {{ $trip->truck?->plate_no }}</b><small>{{ $next->trip_number }}{{ $next->destination ? ' → '.$next->destination->hub_name : '' }} · {{ $nextBoxes }} boxes{{ $next->departure_date ? ' · '.$next->departure_date->format('M j') : '' }}</small></span>
                <a href="{{ static::getUrl(['trip' => $next->id]) }}" class="ds-cb__pill">Waits for {{ $trip->trip_number }} to close ›</a>
            </div>
        @endif
        <small class="ds-board__muted">Release truck now is a backup only. Normally the truck releases itself when every box is delivered or returned.</small>
    </section>
</div>
</x-filament-panels::page>
