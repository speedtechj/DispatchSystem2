{{-- Part 87 (board 123 · P5): make a PIN, then type it again --}}
<x-filament-panels::page>
<div class="ds-sa ds-dr ds-fd">
    <section class="ds-sa__screen">
        <header class="ds-fd__top">
            @unless ($mustSet)
                <a href="{{ \App\Filament\Delivery\Pages\Dashboard::getUrl() }}" class="ds-fd__back" aria-label="Back to today">‹</a>
            @endunless
            <span><small>Driver app</small><strong>{{ $hadPin ? 'Change your PIN' : 'Make your PIN' }}</strong></span>
        </header>

        <div class="ds-pin is-dark" x-data="{ step: 1, first: '', pin: '', busy: false,
                add(d) { if (this.busy || this.pin.length >= 6) return; this.pin += d; if (this.pin.length === 6) this.next() },
                back() { this.pin = this.pin.slice(0, -1) },
                next() {
                    if (this.step === 1) { this.first = this.pin; this.pin = ''; this.step = 2; return }
                    this.busy = true;
                    $wire.save(this.first, this.pin).then(() => { this.pin = ''; this.first = ''; this.step = 1; this.busy = false })
                } }"
            x-on:keydown.window="if (/^\d$/.test($event.key)) add($event.key); if ($event.key === 'Backspace') back()">
            @if ($mustSet)
                <p class="ds-fd__warn">You signed in with the office's one-time code. Make a new PIN now.</p>
            @endif
            <p class="ds-pin__hint" x-text="step === 1 ? '6 numbers you will remember. Don\'t share it.' : 'Type it again'"></p>
            <span @class(['ds-pin__dots', 'is-bad' => $error])>
                @for ($i = 0; $i < 6; $i++)<i x-bind:class="pin.length > {{ $i }} && 'is-on'"></i>@endfor
            </span>
            @if ($error)
                <p class="ds-pin__err" role="alert">{{ $error }}</p>
            @endif
            <p class="ds-pin__rule">Not allowed: 123456, 111111, 123123 and other easy PINs, or the end of your mobile number.</p>
            <div class="ds-pin__pad" role="group" aria-label="PIN keypad">
                @foreach (['1', '2', '3', '4', '5', '6', '7', '8', '9'] as $d)
                    <button type="button" x-on:click="add('{{ $d }}')">{{ $d }}</button>
                @endforeach
                <span></span>
                <button type="button" x-on:click="add('0')">0</button>
                <button type="button" x-on:click="back()" aria-label="Delete">⌫</button>
            </div>
        </div>
    </section>
</div>
</x-filament-panels::page>
