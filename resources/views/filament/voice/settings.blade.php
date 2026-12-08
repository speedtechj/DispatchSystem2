<x-filament-panels::page>
@php($play = fn (string $text) => 'window.dsVoice && window.dsVoice.say('.\Illuminate\Support\Js::from($text).', Object.assign({ force: true, on: true }, '.\Illuminate\Support\Js::from($cfg).'))')
<form wire:submit="save" class="ds-vo">
    <div class="ds-vo__grid">
        <section class="ds-board__panel ds-vo__card">
            <h3>Scans that speak</h3>
            @foreach ($steps as $k => $st)
                <div class="ds-vo__row" wire:key="vo-{{ $k }}">
                    <span class="ds-vo__t">{{ $st['label'] }}</span>
                    <em>“{{ $st['say'] }}”</em>
                    <button type="button" class="ds-vo__play" x-on:click="{{ $play($st['say']) }}">▶ Play</button>
                    <label class="ds-vo__sw"><input type="checkbox" wire:model.live="s.steps.{{ $k }}"><span></span></label>
                </div>
            @endforeach
        </section>
        <div class="ds-vo__col">
            <section class="ds-board__panel ds-vo__card">
                <h3>How it sounds</h3>
                <div class="ds-vo__row"><span class="ds-vo__t">Voice<small>Off: no phone or computer speaks</small></span><label class="ds-vo__sw"><input type="checkbox" wire:model.live="s.on"><span></span></label></div>
                <div class="ds-vo__row"><span class="ds-vo__t">Language<small>Taglish uses the Filipino voice if the phone has one, else English</small></span>
                    <span class="ds-vo__seg"><button type="button" wire:click="$set('s.lang', 'en')" @class(['is-on' => ($s['lang'] ?? 'en') === 'en'])>English</button><button type="button" wire:click="$set('s.lang', 'tl')" @class(['is-on' => ($s['lang'] ?? 'en') === 'tl'])>Taglish</button></span></div>
                <div class="ds-vo__row"><span class="ds-vo__t">Section name at unload<small>“C B, Cebu” or just “C B”</small></span><label class="ds-vo__sw"><input type="checkbox" wire:model.live="s.names"><span></span></label></div>
                <div class="ds-vo__row"><span class="ds-vo__t">Loudness · {{ (int) ($s['volume'] ?? 90) }}%</span><input type="range" min="10" max="100" step="10" wire:model.live="s.volume" aria-label="Loudness"></div>
                <div class="ds-vo__row"><span class="ds-vo__t">Speed</span>
                    <span class="ds-vo__seg">@foreach (['slow' => 'Slow', 'normal' => 'Normal', 'fast' => 'Fast'] as $k => $l)<button type="button" wire:click="$set('s.speed', '{{ $k }}')" @class(['is-on' => ($s['speed'] ?? 'normal') === $k])>{{ $l }}</button>@endforeach</span></div>
            </section>
            @if ($panel !== 'warehouse')
                <section class="ds-board__panel ds-vo__card">
                    <h3>Drivers · Delivery app</h3>
                    <div class="ds-vo__row"><span class="ds-vo__t">Load and deliver scans<small>“{{ $driverSay }}”</small></span><button type="button" class="ds-vo__play" x-on:click="{{ $play($driverSay) }}">▶ Play</button><label class="ds-vo__sw"><input type="checkbox" wire:model.live="s.driver_scan"><span></span></label></div>
                    <div class="ds-vo__row"><span class="ds-vo__t">Next stop reminder<small>Coming later · only when the truck stops</small></span><label class="ds-vo__sw"><input type="checkbox" wire:model.live="s.driver_next"><span></span></label></div>
                    <p class="ds-board__muted">The phone speaks only after the driver scans or taps, never while driving.</p>
                </section>
            @endif
            <section class="ds-board__panel ds-vo__card ds-vo__who">
                <h3>Who sets what</h3>
                <p><b>Admin</b> default for all · <b>Warehouse</b> its own staff · <b>Company</b> its hub staff and drivers · <b>Each person</b> mutes their own phone with 🔊 in the Scan app or the Delivery app.</p>
                <p class="ds-board__muted">iPhone: the voice starts after the first tap on the screen (an Apple rule). Noisy place: use a Bluetooth earphone or raise the loudness.</p>
            </section>
        </div>
    </div>
    <div><x-filament::button type="submit">Save</x-filament::button></div>
</form>
</x-filament-panels::page>
