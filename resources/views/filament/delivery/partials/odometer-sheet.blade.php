{{--
    Part 96 (board 128b): "Odometer now" before "I take the trip" (start) and "Back at the hub" (end).
    The number and a photo are optional: Skip does what the button did before.
    $kind: start | end · $label: the button · $call: takeTrip | backAtHub · $secondary: the end button's look
--}}
@php($start = (int) ($trip->odo_start ?? 0))
<div x-data="{
        open: false, km: '', busy: false, photo: false, failed: false,
        start: {{ $start }}, kind: @js($kind),
        get n() { return parseInt(String(this.km).replace(/\D/g, '')) || 0 },
        get smaller() { return this.kind === 'end' && this.start > 0 && this.n > 0 && this.n < this.start },
        async shot(e) {
            const file = e.target.files[0]; if (! file) return;
            this.busy = true; this.failed = false;
            const out = window.dsShrinkPhoto ? await window.dsShrinkPhoto(file) : file;
            $wire.upload('odoUpload', out, () => $wire.saveOdoPhoto().then(() => { this.photo = true; this.busy = false }), () => { this.failed = true; this.busy = false });
            e.target.value = '';
        },
     }">
    <button type="button" @class(['ds-sa__secondary' => $secondary ?? false, 'ds-sa__primary' => ! ($secondary ?? false)]) style="width: 100%" x-on:click="open = true">{{ $label }}</button>

    <template x-teleport="body">
        <div x-show="open" x-cloak>
            {{-- Part 99i: above the driver app (.ds-sa.ds-dr is z-index 32); it was hidden behind it --}}
            <div x-on:click="open = false" style="position: fixed; inset: 0; z-index: 44; background: rgb(0 0 0 / 0.45)"></div>
            <div class="ds-sa__sheet" style="z-index: 45; color: #eef3f6" x-bind:style="document.documentElement.dataset.appTheme === 'light' ? 'z-index: 45; color: #0e2433' : 'z-index: 45; color: #eef3f6'" wire:key="odo-{{ $kind }}-{{ $trip->id }}">
                <span class="ds-sa__grab"></span>
                <span class="ds-dr__sheethead">
                    <small style="opacity: .7">Trip {{ $trip->trip_number }}{{ $trip->truck?->plate_no ? ' · '.$trip->truck->plate_no : '' }}</small>
                    <strong>Odometer now</strong>
                    <span>{{ $hint }}</span>
                </span>
                <div style="display: grid; grid-template-columns: 1fr auto; gap: .6rem; align-items: stretch">
                    <label style="display: flex; align-items: baseline; gap: .4rem; padding: .7rem 1rem; border-radius: 1rem; background: rgb(255 255 255 / .06)"
                           x-bind:style="smaller ? 'box-shadow: inset 0 0 0 2px #e5534b' : ''">
                        <input type="text" inputmode="numeric" autocomplete="off" x-model="km" placeholder="{{ $start && $kind === 'end' ? number_format($start) : '45,210' }}"
                               style="width: 100%; border: 0; background: transparent; color: inherit; font-size: 1.9rem; font-weight: 800; letter-spacing: .02em; outline: none">
                        <small style="opacity: .7">km</small>
                    </label>
                    <label style="display: flex; align-items: center; justify-content: center; min-width: 5.5rem; padding: 0 .8rem; border-radius: 1rem; background: rgb(255 255 255 / .1); font-weight: 700; font-size: .9rem; cursor: pointer">
                        <input type="file" accept="image/*" capture="environment" class="sr-only" x-on:change="shot($event)">
                        <span x-show="! busy && ! photo">📷 photo</span>
                        <span x-show="busy" x-cloak>…</span>
                        <span x-show="! busy && photo" x-cloak>✓ photo</span>
                    </label>
                </div>
                <p x-show="smaller" x-cloak style="margin: 0; color: #ff8a80; font-weight: 700">This number is smaller than when you left ({{ number_format($start) }}). Check the odometer again.</p>
                <p x-show="failed" x-cloak class="ds-sa__err">The photo did not upload. Try again, or go on without it.</p>
                <button type="button" class="ds-sa__primary" x-bind:disabled="smaller || busy" x-bind:style="smaller || busy ? 'opacity:.45' : ''"
                        x-on:click="open = false; $wire.{{ $call }}(n || null)">✓ {{ $label }}</button>
                <button type="button" class="ds-sa__secondary" x-on:click="open = false; $wire.{{ $call }}(null)">Skip · no odometer</button>
            </div>
        </div>
    </template>
</div>
