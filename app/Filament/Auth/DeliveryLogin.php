<?php

namespace App\Filament\Auth;

use App\Support\Auth\DriverPins;
use App\Support\Boxes\BoxEvents;
use DanHarrin\LivewireRateLimiting\Exceptions\TooManyRequestsException;
use DomainException;
use Filament\Auth\Http\Responses\Contracts\LoginResponse;
use Filament\Facades\Filament;
use Filament\Forms\Components\Hidden;
use Filament\Schemas\Components\Component;
use Filament\Support\Components\Attributes\Exposed;
use Illuminate\Support\Facades\Cookie;
use Illuminate\Validation\ValidationException;

class DeliveryLogin extends BrandedLogin
{
    /**
     * Part 86 (board 122): a driver stays signed in on the phone for 30 days. The session alone ends after
     * 2 hours; with no signal the driver could not sign in again, and the deliveries saved on the phone waited.
     */
    public const STAY_DAYS = 30;

    protected string $view = 'filament.auth.login-delivery';

    /** Part 87 (board 123): password | pin (mobile or email + PIN) | quick (this phone knows the driver: PIN only) */
    public string $mode = 'password';

    public string $who = '';

    public ?string $pinError = null;

    /** The driver this phone remembers (first name), for "Hi Carlo". */
    public ?string $quickName = null;

    public ?string $quickInitials = null;

    /** The driver of "Hi Carlo" (set by the server only). */
    #[\Livewire\Attributes\Locked]
    public ?int $quickId = null;

    public function panelLabel(): string
    {
        return 'Delivery';
    }

    public function mount(): void
    {
        parent::mount();
        if (! DriverPins::ready()) {
            return;
        }
        $u = $this->rememberedDriver();
        if ($u) {
            $this->quick($u);
        } elseif (DriverPins::mode() === 'pin_only') {
            $this->mode = 'pin';
        }
        // Part 88: the last mobile number or email used on this phone is filled in
        $who = trim((string) request()->cookie(DriverPins::WHO_COOKIE));
        if ($who !== '') {
            $this->fillWho($who);
        }
    }

    protected function quick(\App\Models\User $u): void
    {
        $this->mode = 'quick';
        $this->quickId = (int) $u->getKey();
        $this->quickName = \App\Support\People\People::nice($u->first_name);
        $this->quickInitials = \App\Support\People\People::initials($u);
    }

    protected function fillWho(string $who): void
    {
        $who = mb_substr($who, 0, 120);
        $this->who = $who;
        if (str_contains($who, '@')) {
            $this->form->fill(['email' => $who, 'remember' => true]);
        }
    }

    /**
     * Part 88: the cookie was lost (cleared, or the iPhone home-screen app keeps its own): the phone's
     * memory still has who signs in here, and the last mobile or email.
     */
    #[Exposed]
    public function fromPhone(?string $token, ?string $who = null): void
    {
        if ($this->mode !== 'quick' && ($u = DriverPins::fromToken($token))) {
            $this->quick($u);
            Cookie::queue(DriverPins::COOKIE, (string) $u->getKey(), 60 * 24 * 365);
        }
        if ($this->who === '' && filled($who)) {
            $this->fillWho(trim((string) $who));
        }
    }

    protected function rememberWho(string $who, \App\Models\User $u): void
    {
        Cookie::queue(DriverPins::WHO_COOKIE, mb_substr(trim($who) ?: (string) $u->email, 0, 120), 60 * 24 * 365);
        if (DriverPins::hasPin($u)) {
            Cookie::queue(DriverPins::COOKIE, (string) $u->getKey(), 60 * 24 * 365);
        }
    }

    /** The driver whose PIN this phone uses (set when they signed in with a PIN or set one here). */
    protected function rememberedDriver(): ?\App\Models\User
    {
        $id = (int) request()->cookie(DriverPins::COOKIE);
        $u = $id ? DriverPins::drivers()->find($id) : null;

        return $u && DriverPins::hasPin($u) ? $u : null;
    }

    public function usePin(): void
    {
        $this->mode = 'pin';
        $this->pinError = null;
    }

    public function usePassword(): void
    {
        $this->mode = DriverPins::mode() === 'pin_only' ? 'pin' : 'password';
        $this->pinError = null;
    }

    /** "Not Carlo?": forget who this phone signs in as. */
    public function notMe(): void
    {
        Cookie::queue(Cookie::forget(DriverPins::COOKIE));
        Cookie::queue(Cookie::forget(DriverPins::WHO_COOKIE));
        $this->reset('quickName', 'quickInitials', 'quickId', 'pinError', 'who');
        $this->form->fill(['remember' => true]);
        $this->mode = 'pin';
    }

    /** Always remembered (no checkbox to forget). */
    protected function getRememberFormComponent(): Component
    {
        return Hidden::make('remember')->default(true)->dehydrateStateUsing(fn () => true);
    }

    protected function stayLong(): void
    {
        $guard = Filament::auth();
        if (method_exists($guard, 'setRememberDuration')) {
            $guard->setRememberDuration(self::STAY_DAYS * 24 * 60);
        }
    }

    #[Exposed]
    public function authenticate(): ?LoginResponse
    {
        if (DriverPins::mode() === 'pin_only') {
            throw ValidationException::withMessages(['data.email' => 'Use your PIN to sign in.']);
        }
        $this->stayLong();
        $response = parent::authenticate();
        if ($response && ($u = Filament::auth()->user())) {
            $this->rememberWho((string) ($this->data['email'] ?? ''), $u);
        }

        return $response;
    }

    /** Part 87: mobile number or email (or the driver this phone remembers) and the PIN. */
    #[Exposed]
    public function pinSignIn(string $pin): ?LoginResponse
    {
        $this->pinError = null;
        try {
            $this->rateLimit(10);
        } catch (TooManyRequestsException $e) {
            $this->pinError = 'Too many tries from this phone. Wait '.ceil($e->secondsUntilAvailable / 60).' min.';

            return null;
        }
        $who = $this->mode === 'quick' ? (string) ($this->quickId ? DriverPins::drivers()->find($this->quickId)?->email : '') : $this->who;
        try {
            [$user, $usedCode] = DriverPins::attempt($who, preg_replace('/\D/', '', $pin), BoxEvents::device());
        } catch (DomainException $e) {
            $this->pinError = $e->getMessage();

            return null;
        }
        if (! $user->canAccessPanel(Filament::getCurrentOrDefaultPanel())) {
            $this->pinError = 'Wrong mobile number, email or PIN.';

            return null;
        }

        $this->stayLong();
        Filament::auth()->login($user, true);
        session()->regenerate();
        $this->rememberWho($this->mode === 'quick' ? (string) request()->cookie(DriverPins::WHO_COOKIE) : $this->who, $user);
        Cookie::queue(DriverPins::COOKIE, (string) $user->getKey(), 60 * 24 * 365);
        if ($usedCode) {
            session()->put('pin.must_set', true); // the office's one-time code: make a new PIN now
            $this->redirect(\App\Filament\Delivery\Pages\SetPin::getUrl());

            return null;
        }

        return app(LoginResponse::class);
    }

    protected function getViewData(): array
    {
        return ['pinOnly' => DriverPins::mode() === 'pin_only', 'pinReady' => DriverPins::ready()];
    }
}
