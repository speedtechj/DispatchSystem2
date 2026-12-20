<x-filament-panels::page>
@php($pct = fn ($a, $b) => $b ? min(100, (int) round($a / $b * 100)) : 0)
<div class="ds-sa ds-so"
     x-data="{
        beep(f, ms, at) { try { const c = this.ctx || (this.ctx = new (window.AudioContext || window.webkitAudioContext)()); const o = c.createOscillator(); const g = c.createGain(); o.frequency.value = f; o.type = 'square'; g.gain.value = 0.08; o.connect(g); g.connect(c.destination); o.start(c.currentTime + at); o.stop(c.currentTime + at + ms / 1000); } catch (e) {} },
        feedback(k) {
            if (k === 'bad') { if (navigator.vibrate) navigator.vibrate([200, 80, 200, 80, 200]); this.beep(380, 180, 0); this.beep(380, 180, 0.28); this.beep(380, 180, 0.56); }
            else if (k === 'warn') { if (navigator.vibrate) navigator.vibrate([120, 60, 120]); this.beep(520, 160, 0); this.beep(520, 160, 0.25); }
            else if (navigator.vibrate) navigator.vibrate(60);
        }
     }"
     x-on:ds-sort-result.window="feedback($event.detail.kind)">

    {{-- ============================== pick the trips ============================== --}}
    @if ($screen === 'pick')
        <section class="ds-sa__screen ds-so__pick" wire:key="so-pick">
            <a href="{{ $homeUrl }}" class="ds-sa__pill"><span aria-hidden="true">‹</span> Back</a>
            <header class="ds-sa__title ds-sa__title--help"><span><small>🛣️ Sort to trips</small><strong>Which trips are you filling?</strong></span>
                <button type="button" class="ds-sa__help" x-on:click="$dispatch('open-help', { slug: 'scan-tips' })" aria-label="Help">?</button></header>
            {{-- Part 68: what you fill now --}}
            <div class="ds-so__kinds" role="tablist" aria-label="Trips to fill">
                @foreach ($kinds as $k)
                    <button type="button" role="tab" wire:click="setKind(@js($k['key']))" aria-selected="{{ $kind === $k['key'] ? 'true' : 'false' }}" @class(['is-on' => $kind === $k['key']]) wire:key="so-k-{{ $k['key'] }}">
                        <b>{{ $k['label'] }}</b><small>{{ $k['n'] }} {{ Str::plural('trip', $k['n']) }}</small></button>
                @endforeach
            </div>
            <p class="ds-so__lead">{{ ['direct' => 'Trips on your routes: your trucks deliver to the customer.', 'hub' => 'Trips going to a hub or partner hub: they deliver.', 'wh' => 'Trips going to another warehouse.'][$kind] }} Tick every trip you fill now, then scan any box off the pile. A box for another kind is put back.</p>

            @if ($suggest && ($suggest['missing'] || $suggest['open']))
                <div class="ds-so__suggest">
                    <b>✦ Suggestion for today</b>
                    @foreach ($suggest['open'] as $s)<span><i style="background: {{ $s['color'] }}"></i>Open {{ $s['name'] }} · {{ $s['wait'] }} {{ Str::plural('box', $s['wait']) }} waiting</span>@endforeach
                    @foreach ($suggest['missing'] as $s)<span class="is-warn"><i style="background: {{ $s['color'] }}"></i>{{ $s['name'] }}: {{ $s['wait'] }} {{ Str::plural('box', $s['wait']) }} waiting, no trip yet. Ask the office (Plan trips › By route).</span>@endforeach
                </div>
            @endif

            @forelse ($open as $t)
                @php($on = in_array($t['id'], $tick, true))
                <button type="button" wire:click="toggle({{ $t['id'] }})" @class(['ds-so__trip', 'is-on' => $on]) wire:key="so-t-{{ $t['id'] }}">
                    <span class="ds-so__tick">{{ $on ? '✓' : '' }}</span>
                    <span class="ds-so__tname"><b><i style="background: {{ $t['color'] }}"></i>{{ $t['name'] }} · {{ $t['number'] }}</b>
                        <small>{{ $t['plate'] ? 'Truck '.$t['plate'] : 'No truck yet' }} · {{ $t['boxes'] }} {{ Str::plural('box', $t['boxes']) }} · {{ \App\Support\BoxSizes::fmt($t['space']) }}/{{ \App\Support\TruckSpace::show($t['cap']) }} space{{ $t['date'] ? ' · '.$t['date'] : '' }}</small></span>
                </button>
            @empty
                <div class="ds-sa__note">{{ ['direct' => 'No open route trips. The office makes them in Plan trips › 🛣️ By route, or New trip by hand with a route.', 'hub' => 'No open trips to a hub. The office makes them in New trip (deliver by: a hub).', 'wh' => 'No open trips to another warehouse. The office makes them in Warehouse trips.'][$kind] }}</div>
            @endforelse

            <button type="button" class="ds-sa__primary ds-so__start" wire:click="start" @disabled(! $tick) x-on:click="window.dsWarmCamera && window.dsWarmCamera(@js($scanner['formats']))">Start sorting ({{ count($tick) }} {{ Str::plural('trip', count($tick)) }})</button>
        </section>
    @endif

    {{-- ============================== scan ============================== --}}
    @if ($screen === 'scan')
        <section class="ds-sa__screen ds-sa__scan" wire:key="so-scan">
            <div class="ds-sa__cam" wire:ignore x-data="barcodeScanner(@js($scanner))">
                <video x-ref="video" playsinline muted autoplay></video>
                <div class="ds-sa__frame" x-bind:class="{ 'is-hit': flash }"><i></i><i></i><i></i><i></i><span x-show="scanning" class="ds-sa__sweep"></span></div>
                <p class="ds-sa__camtext" x-show="loading" x-cloak>Starting camera…</p>
                <p class="ds-sa__camtext is-error" x-show="error" x-text="error" x-cloak></p>
                <p class="ds-sa__camtext is-hint" x-show="hint && ! error" x-text="hint" x-cloak></p>
                {{-- Part 63: torch, 2× zoom for far labels, type the number when the label is torn --}}
                <div class="ds-so__tools">
                    <button type="button" x-show="torchSupported" x-cloak x-on:click="toggleTorch()" x-bind:class="{ 'is-on': torchOn }" aria-label="Torch">🔦</button>
                    <button type="button" x-show="zoomSupported" x-cloak x-on:click="toggleZoom()" x-bind:class="{ 'is-on': zoomOn }" aria-label="Zoom" x-text="zoomOn ? '2×' : '1×'">1×</button>
                    <button type="button" x-on:click="$root.querySelector('.ds-sa__type input')?.focus()" aria-label="Type the box number">⌨️</button>
                </div>
                <p class="ds-so__aim" x-show="scanning" x-cloak>Hold the label inside the box · it scans by itself</p>
                <div class="ds-sa__controls">
                    <label class="ds-sa__type">
                        <input type="text" x-model="manualCode" x-on:keydown.enter.prevent="submitManual()" placeholder="Type or use a handheld scanner" autocomplete="off" autocapitalize="characters" spellcheck="false" enterkeyhint="go" aria-label="Box number">
                        <button type="button" x-on:click="submitManual()" aria-label="Find">→</button>
                    </label>
                    <div class="ds-sa__buttons">
                        <button type="button" class="ds-sa__round is-text" wire:click="undo">↶ Undo</button>
                        <button type="button" class="ds-sa__shutter" x-on:click="toggle()" x-bind:aria-label="scanning ? 'Stop camera' : 'Start camera'">
                            <span x-bind:class="{ 'is-live': scanning }"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round"><path d="M4 8V5a1 1 0 0 1 1-1h3M16 4h3a1 1 0 0 1 1 1v3M20 16v3a1 1 0 0 1-1 1h-3M8 20H5a1 1 0 0 1-1-1v-3M7 12h10"/></svg></span>
                        </button>
                        <button type="button" class="ds-sa__round is-text" wire:click="done">Done</button>
                    </div>
                </div>
            </div>

            <header class="ds-sa__bar">
                <button type="button" class="ds-sa__back" wire:click="back" aria-label="Back">‹</button>
                <span class="ds-sa__bartext"><small>🛣️ Sort to trips</small><strong>{{ $kindLabel }} · {{ $mine->count() }} {{ Str::plural('trip', $mine->count()) }} · {{ $mine->pluck('name')->join(', ') }}</strong></span>
                <span class="ds-sa__count"><strong>{{ $mine->sum('boxes') }}</strong><small>on the trucks</small></span>
                @include('filament.voice.mute')
                @include('filament.chat.bubble', ['url' => \App\Filament\Scan\Pages\Chat::getUrl()])
            </header>
            <div class="ds-so__chips">
                @foreach ($mine as $i => $t)
                    @php($isOver = $t['cap'] && $t['space'] > $t['cap']) {{-- Part 113: red when over the truck space --}}
                    <span @if ($isOver) style="background: #fdecea; color: #c0392b" @endif><i style="background: {{ $t['color'] }}"></i><b>{{ $t['name'] }}</b><small>{{ \App\Support\BoxSizes::fmt($t['space']) }}{{ $t['cap'] >= \App\Support\TruckSpace::NO_LIMIT ? ' ∞' : '/'.$t['cap'] }}{{ $isOver ? ' ⚠ over' : '' }}</small><em><u style="width: {{ $pct($t['space'], $t['cap']) }}%; background: {{ $t['color'] }}"></u></em></span>
                @endforeach
            </div>

            @if ($res && ! $bad)
                <div @class(['ds-so__sheet', 'is-ok' => $res['kind'] === 'ok', 'is-warn' => $res['kind'] !== 'ok']) style="{{ $res['kind'] === 'ok' && $res['color'] ? '--c: '.$res['color'] : '' }}" wire:key="so-res-{{ $n }}">
                    <span class="ds-so__grab"></span>
                    <small>{{ $res['code'] }}{{ $res['kind'] === 'ok' ? ' · ✓ sorted' : '' }}</small>
                    @if ($res['kind'] === 'ok')<small class="ds-so__take">Take it to</small>@endif
                    <b @class(['ds-so__route' => $res['kind'] === 'ok'])>{{ $res['kind'] === 'ok' && ! empty($res['rname']) ? $res['rname'] : $res['big'] }}</b>
                    <span>{{ $res['sub'] }}</span>
                    @if (! empty($res['over']))
                        {{-- Part 113 (board 145): over the truck space: a warning, the box is on the trip --}}
                        <span style="padding: .55rem .7rem; border-radius: .7rem; background: #fff4c6; color: #7a5a00; font-size: .85rem; font-weight: 700">⚠ Over the truck space: {{ \App\Support\BoxSizes::fmt($res['over']['space']) }} / {{ $res['over']['cap'] }}. Check that it still fits. The office is told.</span>
                    @endif
                    @if (! empty($res['set']))
                        <span @class(['ds-so__set', 'is-done' => $res['set']['left'] === 0])>
                            <b>{{ $res['set']['left'] === 0 ? '✓ Set complete · '.$res['set']['total'].' of '.$res['set']['total'] : 'Box '.$res['set']['on'].' of '.$res['set']['total'].' · '.$res['set']['name'] }}</b>
                            <small>{{ $res['set']['left'] === 0 ? 'All of '.$res['set']['name'].'\'s boxes are on this trip' : $res['set']['left'].' more '.Str::plural('box', $res['set']['left']).' of this set still in the pile'.($res['set']['where'] ? ' · '.$res['set']['where'] : '') }}</small>
                            <span class="ds-so__dots">@foreach ($res['set']['dots'] as $d)<i @class(['is-'.$d['state']])>{{ $d['n'] }}{{ $d['state'] === 'ok' ? ' ✓' : ($d['state'] === 'now' ? ' now' : '') }}</i>@endforeach</span>
                        </span>
                    @elseif ($res['combo'])<span class="ds-so__combo">📦📦 {{ $res['combo'] }}</span>@endif
                    @if ($photoBox)
                        @include('filament.scan.sort-photo')
                    @endif
                    <button type="button" wire:click="ok">{{ $needPhoto ? 'Take a photo first' : $res['btn'] }}</button>
                </div>
            @endif

            @if ($res && $bad)
                <div class="ds-so__stop" wire:key="so-bad-{{ $n }}" role="alertdialog" aria-label="Not allowed">
                    <span class="ds-so__x"><svg viewBox="0 0 24 24" width="56" height="56" fill="none" stroke="currentColor" stroke-width="3.2" stroke-linecap="round"><path d="M6 6l12 12M18 6L6 18"/></svg></span>
                    <b class="ds-so__no">NOT ALLOWED</b>
                    <span class="ds-so__sound">🔊 “Not allowed. Put it back.” · 📳 vibrate</span>
                    <small>{{ $res['code'] }}</small>
                    <b class="ds-so__why">{{ $res['big'] }}</b>
                    <span>{{ $res['sub'] }}</span>
                    <span class="ds-so__rules">❌ <b>Not added</b> to any trip.<br>📋 The office sees it (Sort to trips).<br>🔒 Only the office can put it on a trip anyway.</span>
                    <button type="button" wire:click="ok">{{ $res['btn'] }}</button>
                    <small>You can scan again after you tap the button.</small>
                </div>
            @endif
        </section>
    @endif

    {{-- ============================== done: load order ============================== --}}
    @if ($screen === 'done')
        <section class="ds-sa__screen ds-so__done" wire:key="so-done">
            <button type="button" class="ds-sa__pill" wire:click="back"><span aria-hidden="true">‹</span> Back to sorting</button>
            <header class="ds-sa__title ds-sa__title--help"><span><small>🛣️ Sort to trips</small><strong>Load the trucks in this order</strong></span></header>
            @if ($sets->isNotEmpty())
                <div class="ds-so__sets">
                    <b>⚠ {{ $sets->count() }} {{ Str::plural('set', $sets->count()) }} not complete</b>
                    <small>Do not let the truck leave without these boxes.</small>
                    @foreach ($sets as $c)
                        <span wire:key="so-set-{{ $c['inv'] }}"><strong>{{ $c['name'] }} · {{ $c['inv'] }} · {{ $c['have'] }} of {{ $c['total'] }}{{ $c['trip'] ? ' · '.$c['trip'] : '' }}</strong>
                            @foreach ($c['missing'] as $m)<small>Missing {{ $m['inv'] }} · {{ $m['where'] }}</small>@endforeach</span>
                    @endforeach
                </div>
            @endif
            <p class="ds-so__lead">The last stop goes on the truck first, so the first stop is at the door. Then use Load truck as usual.</p>
            @foreach ($stops as $i => $s)
                <div class="ds-so__load" wire:key="so-l-{{ $s['info']['id'] }}">
                    <span class="ds-so__lhead"><i style="background: {{ $s['info']['color'] }}"></i><b>{{ $s['info']['name'] }}</b><small>{{ $s['info']['number'] }}{{ $s['info']['plate'] ? ' · '.$s['info']['plate'] : '' }} · {{ $s['info']['boxes'] }} {{ Str::plural('box', $s['info']['boxes']) }}</small></span>
                    @forelse (collect($s['stops'])->sortBy('load') as $st)
                        <span class="ds-so__stop-row"><em>{{ $st['load'] }}</em><span>Load {{ $st['city'] }}<small>{{ $st['province'] }} · stop {{ count($s['stops']) - $st['load'] + 1 }}</small></span><b>{{ $st['boxes'] }}</b></span>
                    @empty
                        <small class="ds-sa__note">No boxes on this trip yet.</small>
                    @endforelse
                </div>
            @endforeach
            <a href="{{ $homeUrl }}" class="ds-sa__primary ds-so__start">Finish · back to the Scan app</a>
        </section>
    @endif
</div>
</x-filament-panels::page>
