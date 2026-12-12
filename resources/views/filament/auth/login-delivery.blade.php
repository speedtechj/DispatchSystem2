{{-- Driver sign-in: built for phones first. Part 87 (board 123): email + password, or the PIN. --}}
{{-- Part 88: if this browser lost its cookie, the phone's own memory still knows who signs in here --}}
<div class="ds-auth ds-auth--delivery" x-data x-init="try { const t = localStorage.getItem('ds_pin_user'), w = localStorage.getItem('ds_who'); if ((t && {{ $mode !== 'quick' ? 'true' : 'false' }}) || (w && {{ $who === '' ? 'true' : 'false' }})) $wire.fromPhone(t, w) } catch (e) {}">
    <section class="ds-auth-delivery__top">
        <x-auth.company size="sm">
            <span class="ds-company__sub">Driver app</span>
        </x-auth.company>
        <h1>Today's deliveries start here.</h1>
    </section>

    <section class="ds-auth-delivery__form">
        @if ($mode === 'password')
            <h2 class="ds-auth__title">Welcome back</h2>
            <p class="ds-auth__lead">Sign in to see the boxes on your truck.</p>

            {{ $this->content }}

            @if ($pinReady)
                <button type="button" class="ds-pin__link" wire:click="usePin">🔢 Sign in with PIN</button>
            @endif
        @else
            {{-- PIN: the keypad sends the 6 numbers; mobile/email first unless this phone knows the driver --}}
            <div class="ds-pin" x-data="{ pin: '', busy: false,
                    add(d) { if (this.busy || this.pin.length >= 6) return; this.pin += d; if (this.pin.length === 6) this.go() },
                    back() { this.pin = this.pin.slice(0, -1) },
                    go() { this.busy = true; $wire.pinSignIn(this.pin).then(() => { this.pin = ''; this.busy = false }) } }"
                x-on:keydown.window="if ($event.target.tagName === 'INPUT') return; if (/^\d$/.test($event.key)) add($event.key); if ($event.key === 'Backspace') back()">
                @if ($mode === 'quick')
                    <span class="ds-pin__me"><i>{{ $quickInitials }}</i><b>Hi {{ $quickName }} 👋</b><small>Enter your PIN</small></span>
                @else
                    <h2 class="ds-auth__title">Sign in with your PIN</h2>
                    <label class="ds-pin__who">
                        <span>Mobile number or email</span>
                        <input type="text" wire:model="who" name="username" autocomplete="username" inputmode="email" placeholder="0917 123 4567 or name@email.com">
                    </label>
                    <small class="ds-pin__hint">6-digit PIN</small>
                @endif

                <span @class(['ds-pin__dots', 'is-bad' => $pinError])>
                    @for ($i = 0; $i < 6; $i++)<i x-bind:class="pin.length > {{ $i }} && 'is-on'"></i>@endfor
                </span>
                @if ($pinError)
                    <p class="ds-pin__err" role="alert">{{ $pinError }}</p>
                @endif

                <div class="ds-pin__pad" role="group" aria-label="PIN keypad">
                    @foreach (['1', '2', '3', '4', '5', '6', '7', '8', '9'] as $d)
                        <button type="button" x-on:click="add('{{ $d }}')">{{ $d }}</button>
                    @endforeach
                    <span></span>
                    <button type="button" x-on:click="add('0')">0</button>
                    <button type="button" x-on:click="back()" aria-label="Delete">⌫</button>
                </div>

                <div class="ds-pin__links">
                    @if ($mode === 'quick')
                        <button type="button" x-on:click="try { localStorage.removeItem('ds_pin_user'); localStorage.removeItem('ds_who') } catch (e) {}" wire:click="notMe">Not {{ $quickName }}?</button>
                    @endif
                    @unless ($pinOnly)
                        <button type="button" wire:click="usePassword">Use email and password</button>
                    @endunless
                </div>
                <small class="ds-pin__hint">Forgot your PIN? Call the office.</small>
            </div>
        @endif

        <p class="ds-auth__lead" style="margin-top: 0.75rem; font-size: 0.8rem;">You stay signed in on this phone for 30 days, even with no signal.</p>
    </section>
</div>
