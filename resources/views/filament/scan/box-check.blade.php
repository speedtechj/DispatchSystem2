<x-filament-panels::page>
{{-- Part 129 (boards 160–160c): Scan app › 🔎 Box check. It only looks. --}}
@php
    $glass = 'background: rgb(255 255 255 / .06); border-radius: 1rem; padding: .75rem .85rem';
    $tone = ['ok' => '#166534', 'warn' => '#b45309', 'bad' => '#991b1b'];
    $mark = ['ok' => ['✓', '#6ee7a8'], 'bad' => ['✗', '#ff8a7a'], 'no' => ['—', '#64748b']];
    $r = $result;
@endphp
<div class="ds-sa ds-so"
     x-data="{
        beep(f, ms, at) { try { const c = this.ctx || (this.ctx = new (window.AudioContext || window.webkitAudioContext)()); const o = c.createOscillator(); const g = c.createGain(); o.frequency.value = f; o.type = 'square'; g.gain.value = 0.08; o.connect(g); g.connect(c.destination); o.start(c.currentTime + at); o.stop(c.currentTime + at + ms / 1000); } catch (e) {} },
        feedback(k) {
            if (k === 'bad') { if (navigator.vibrate) navigator.vibrate([200, 80, 200]); this.beep(380, 180, 0); this.beep(380, 180, 0.28); }
            else if (k === 'warn') { if (navigator.vibrate) navigator.vibrate([120, 60, 120]); this.beep(520, 160, 0); }
            else if (navigator.vibrate) navigator.vibrate(60);
        }
     }"
     x-on:ds-boxcheck-result.window="feedback($event.detail.kind)">
    <section class="ds-sa__screen ds-sa__scan" wire:key="bc-scan">
        <div class="ds-sa__cam" wire:ignore x-data="barcodeScanner(@js($scanner))">
            <video x-ref="video" playsinline muted autoplay></video>
            <div class="ds-sa__frame" x-bind:class="{ 'is-hit': flash }"><i></i><i></i><i></i><i></i><span x-show="scanning" class="ds-sa__sweep"></span></div>
            <p class="ds-sa__camtext" x-show="loading" x-cloak>Starting camera…</p>
            <p class="ds-sa__camtext is-error" x-show="error" x-text="error" x-cloak></p>
            <p class="ds-sa__camtext is-hint" x-show="hint && ! error" x-text="hint" x-cloak></p>
            <div class="ds-sa__controls">
                <label class="ds-sa__type">
                    <input type="text" x-model="manualCode" x-on:keydown.enter.prevent="submitManual()" placeholder="Type the box number" autocomplete="off" autocapitalize="characters" spellcheck="false" enterkeyhint="go" aria-label="Box number">
                    <button type="button" x-on:click="submitManual()" aria-label="Check">→</button>
                </label>
                <div class="ds-sa__buttons">
                    <button type="button" class="ds-sa__round" x-show="torchSupported && scanning" x-on:click="toggleTorch()" x-bind:class="{ 'is-on': torchOn }" aria-label="Flashlight" x-cloak>
                        <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M9 2h6l-1 6h-4zM10 8h4v12a2 2 0 0 1-4 0z"/></svg>
                    </button>
                    <button type="button" class="ds-sa__shutter" x-on:click="toggle()" x-bind:aria-label="scanning ? 'Stop camera' : 'Start camera'">
                        <span x-bind:class="{ 'is-live': scanning }"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round"><path d="M4 8V5a1 1 0 0 1 1-1h3M16 4h3a1 1 0 0 1 1 1v3M20 16v3a1 1 0 0 1-1 1h-3M8 20H5a1 1 0 0 1-1-1v-3M7 12h10"/></svg></span>
                    </button>
                </div>
            </div>
        </div>

        <header class="ds-sa__bar">
            <a href="{{ $homeUrl }}" class="ds-sa__back" aria-label="Back">‹</a>
            <span class="ds-sa__bartext"><small>🔎 Box check</small><strong>Scan a box: what is wrong and what to do</strong></span>
        </header>

        <div class="ds-sa__sheet" wire:key="bc-sheet" style="max-height: 62dvh; overflow-y: auto; display: flex; flex-direction: column; gap: .6rem">
            <span class="ds-sa__grab"></span>
            @if (! $r)
                <small style="color: #9fb2c2">Scan a box, or type its number. It only looks: nothing is loaded, received or sent.</small>
            @else
                @if (! empty($r['box']))
                    <div style="{{ $glass }}">
                        <span style="display: flex; gap: .5rem; align-items: baseline"><b style="font-size: 1.25rem">{{ $r['box']['code'] }}</b>
                            <small style="color: #9fb2c2">{{ collect([$r['box']['type'], $r['box']['consolidator'], $r['box']['city'] ? '→ '.$r['box']['city'] : null])->filter()->join(' · ') }}</small></span>
                        @if ($r['box']['set'])<small style="color: #cbd5e1">{{ $r['box']['set'] }}</small>@endif
                    </div>
                @endif
                <div style="border-radius: 1rem; padding: .8rem .9rem; background: {{ $tone[$r['verdict']['tone']] ?? '#334155' }}; color: #fff">
                    <div style="font-size: 1.35rem; font-weight: 900; line-height: 1.2">{{ $r['verdict']['icon'] }} {{ $r['verdict']['title'] }}</div>
                    @if ($r['verdict']['why'])<small style="opacity: .95">{{ $r['verdict']['why'] }}</small>@endif
                    @if ($r['also'])<div style="margin-top: .35rem; font-size: .8rem">Also: <b>{{ implode(' · ', $r['also']) }}</b></div>@endif
                </div>
                <div style="{{ $glass }}">
                    <small style="color: #9fb2c2; font-weight: 800">WHAT TO DO</small><br><b>{{ $r['todo'] }}</b>
                    @if (! empty($r['why']))<ul style="margin: .35rem 0 0 1rem; color: #cbd5e1; font-size: .82rem; list-style: disc">@foreach ($r['why'] as $w)<li>{{ $w }}</li>@endforeach</ul>@endif
                    <div style="display: flex; gap: .45rem; flex-wrap: wrap; margin-top: .55rem">
                        @if ($chatOn && $r['boxId'] && $r['verdict']['tone'] !== 'ok')
                            <button type="button" wire:click="tellOffice" @disabled($told) style="padding: .5rem .8rem; border-radius: .7rem; background: {{ $told ? '#1f2937' : '#f6be00' }}; color: {{ $told ? '#9fb2c2' : '#0e2433' }}; font-weight: 800">{{ $told ? '✓ Sent to the office' : '📣 Tell the office' }}</button>
                        @endif
                        @if ($r['boxId'])<button type="button" wire:click="toggleHistory" style="padding: .5rem .8rem; border-radius: .7rem; background: #334155; color: #fff; font-weight: 800">{{ $history ? 'Hide history' : '🕘 Full history' }}</button>@endif
                    </div>
                </div>
                @if ($r['now'])
                    <div style="{{ $glass }}">
                        @foreach ($r['now'] as [$k, $val])
                            <div style="display: flex; gap: .5rem; font-size: .85rem; padding: .1rem 0"><span style="color: #9fb2c2; width: 7.2rem; flex: none">{{ $k }}</span><b style="flex: 1">{{ $val }}</b></div>
                        @endforeach
                    </div>
                @endif
                @if ($r['flow'])
                    <div style="{{ $glass }}">
                        <small style="color: #9fb2c2; font-weight: 800">BOX FLOW</small>
                        @foreach ($r['flow'] as [$label, $when, $st])
                            <div style="display: flex; gap: .5rem; font-size: .85rem; padding: .12rem 0"><b style="width: 1rem; color: {{ $mark[$st][1] }}">{{ $mark[$st][0] }}</b><span style="flex: 1; color: {{ $st === 'no' ? '#94a3b8' : '#eef3f6' }}">{{ $label }}</span><small style="color: #94a3b8">{{ $when }}</small></div>
                        @endforeach
                    </div>
                @endif
                @if ($history)
                    <div style="{{ $glass }}">
                        <small style="color: #9fb2c2; font-weight: 800">FULL HISTORY · newest first</small>
                        @forelse ($timeline as $e)
                            <div style="padding: .3rem 0; border-top: 1px solid rgb(255 255 255 / .08); font-size: .82rem"><b>{{ $e['title'] }}</b>@if ($e['detail'])<br><span style="color: #cbd5e1">{{ \Illuminate\Support\Str::limit($e['detail'], 120) }}</span>@endif<br><small style="color: #94a3b8">{{ $e['at']?->format('M j g:i A') }} · {{ $e['who'] }}</small></div>
                        @empty
                            <small style="color: #9fb2c2">No history yet.</small>
                        @endforelse
                        @if ($r['statuses'])
                            <small style="display: block; margin-top: .5rem; color: #9fb2c2; font-weight: 800">CONSOLIDATOR</small>
                            @foreach ($r['statuses'] as $s)<div style="font-size: .82rem">{{ $s['sent'] ? '✓' : '⏳' }} {{ $s['label'] }} <small style="color: #94a3b8">{{ $s['at'] ?: 'waiting' }}</small></div>@endforeach
                        @endif
                    </div>
                @endif
                {{-- Part 129c: next box --}}
                <button type="button" class="ds-sa__primary" wire:click="nextBox" style="margin-top: .2rem">▣ Scan next box</button>
            @endif
        </div>
    </section>
</div>
</x-filament-panels::page>
