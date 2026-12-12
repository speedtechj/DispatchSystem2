<?php

namespace App\Support\Auth;

use App\Models\AppSetting;
use App\Models\DriverPin;
use App\Models\User;
use App\Support\People\People;
use DomainException;
use Illuminate\Database\Eloquent\Builder;
use Illuminate\Support\Collection;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Hash;
use Illuminate\Support\Facades\Schema;
use Illuminate\Support\Str;

/**
 * Part 87 (board 123): drivers sign in with their mobile number or email and a 6-digit PIN.
 * Email + password stays the default; a driver chooses to set a PIN. Later the admin can hide
 * email + password in the Driver app ("PIN only") once every driver has a PIN.
 */
class DriverPins
{
    public const LENGTH = 6;

    public const MAX_TRIES = 5;

    public const LOCK_MINUTES = 15;

    public const CODE_MINUTES = 30;

    /** The cookie that remembers who signs in on this phone (user id; encrypted like every cookie). */
    public const COOKIE = 'ds_pin_user';

    public const LATER_COOKIE = 'ds_pin_later';

    /** Part 88: the last mobile number or email used to sign in on this phone (to fill it in). */
    public const WHO_COOKIE = 'ds_who';

    /** Part 88: a copy of "who signs in on this phone" kept in the phone's own memory (localStorage). */
    public static function token(User $u): string
    {
        return \Illuminate\Support\Facades\Crypt::encryptString('pin:'.$u->getKey());
    }

    public static function fromToken(?string $token): ?User
    {
        try {
            $v = $token ? \Illuminate\Support\Facades\Crypt::decryptString($token) : '';
        } catch (\Throwable) {
            return null;
        }
        $id = str_starts_with($v, 'pin:') ? (int) substr($v, 4) : 0;
        $u = $id ? static::drivers()->find($id) : null;

        return $u && static::hasPin($u) ? $u : null;
    }

    protected static ?bool $ready = null;

    public static function ready(): bool
    {
        return static::$ready ??= Schema::hasTable('driver_pins');
    }

    public static function forget(): void
    {
        static::$ready = null;
    }

    /** "password" (email + password, PIN if the driver sets one) or "pin_only". */
    public static function mode(): string
    {
        return AppSetting::get('driver.sign_in', 'password') === 'pin_only' && static::ready() ? 'pin_only' : 'password';
    }

    /** Every driver who signs in to the Driver app (active). */
    public static function drivers(): Builder
    {
        return User::query()->where('is_active', true)->where(fn ($q) => $q->where('is_admin', false)->orWhereNull('is_admin'))
            ->whereHas('panelcategory', fn ($q) => $q->where('code', 'drv'));
    }

    public static function row(User $u): ?DriverPin
    {
        return static::ready() ? DriverPin::firstWhere('user_id', $u->getKey()) : null;
    }

    public static function hasPin(User $u): bool
    {
        return (bool) static::row($u)?->pin_hash;
    }

    /** @return Collection<int, User> drivers without a PIN (they could not sign in with "PIN only") */
    public static function withoutPin(): Collection
    {
        $with = static::ready() ? DriverPin::whereNotNull('pin_hash')->pluck('user_id') : collect();

        return static::drivers()->whereNotIn('id', $with)->orderBy('first_name')->get();
    }

    // ------------------------------------------------------------------ the PIN itself

    /** Why this PIN is not allowed (null = fine). */
    public static function weak(string $pin, ?string $mobile = null): ?string
    {
        if (! preg_match('/^\d{'.self::LENGTH.'}$/', $pin)) {
            return 'Use '.self::LENGTH.' numbers.';
        }
        $d = array_map('intval', str_split($pin));
        $steps = array_map(fn ($i) => ($d[$i + 1] - $d[$i] + 10) % 10, range(0, self::LENGTH - 2));
        if (count(array_unique($d)) <= 2 || count(array_unique($steps)) === 1
            || substr($pin, 0, 3) === substr($pin, 3, 3)) {
            return 'Too easy to guess. Pick other numbers.';
        }
        $m = preg_replace('/\D/', '', (string) $mobile);
        if (strlen($m) >= self::LENGTH && str_ends_with($m, $pin)) {
            return 'Don’t use the end of your mobile number.';
        }

        return null;
    }

    public static function set(User $u, string $pin, ?User $by = null): void
    {
        if ($why = static::weak($pin, $u->mobile_number)) {
            throw new DomainException($why);
        }
        DriverPin::updateOrCreate(['user_id' => $u->getKey()], [
            'pin_hash' => Hash::make($pin), 'set_at' => now(), 'failed' => 0, 'locked_until' => null,
            'code_hash' => null, 'code_until' => null,
        ]);
        static::log($u, 'set', $by ?? $u);
    }

    // ------------------------------------------------------------------ signing in

    /** The driver for a mobile number (any format: 0917…, +63 917…) or an email. Null when none, or two share it. */
    public static function find(string $who): ?User
    {
        $who = trim($who);
        if ($who === '') {
            return null;
        }
        if (str_contains($who, '@')) {
            return static::drivers()->whereRaw('LOWER(email) = ?', [Str::lower($who)])->first();
        }
        $key = static::mobileKey($who);
        if (strlen($key) < 10) {
            return null;
        }
        $hits = static::drivers()->whereNotNull('mobile_number')->where('mobile_number', 'like', '%'.substr($key, -4))->get()
            ->filter(fn (User $u) => static::mobileKey($u->mobile_number) === $key);

        return $hits->count() === 1 ? $hits->first() : null;
    }

    /** The last 10 digits: 0917 123 4567, +63 917 123 4567 and 639171234567 are the same number. */
    public static function mobileKey(?string $mobile): string
    {
        $d = preg_replace('/\D/', '', (string) $mobile);

        return strlen($d) > 10 ? substr($d, -10) : $d;
    }

    /**
     * Check a PIN (or the office's one-time code). Returns [user, usedCode].
     *
     * @return array{0: User, 1: bool}
     */
    public static function attempt(string $who, string $pin, ?string $device = null): array
    {
        $u = static::find($who);
        $row = $u ? static::row($u) : null;
        if (! $u || ! $row || (! $row->pin_hash && ! $row->code_hash)) {
            throw new DomainException('Wrong mobile number, email or PIN.');
        }
        if ($row->isLocked()) {
            throw new DomainException(static::lockedText($row));
        }
        if ($row->code_hash && $row->code_until?->isFuture() && Hash::check($pin, $row->code_hash)) {
            $row->forceFill(['code_hash' => null, 'code_until' => null, 'failed' => 0, 'last_at' => now(), 'last_device' => $device])->save();
            static::log($u, 'code', $u, $device);

            return [$u, true];
        }
        if ($row->pin_hash && Hash::check($pin, $row->pin_hash)) {
            $row->forceFill(['failed' => 0, 'last_at' => now(), 'last_device' => $device])->save();
            static::log($u, 'sign_in', $u, $device);

            return [$u, false];
        }

        $failed = $row->failed + 1;
        if ($failed >= self::MAX_TRIES) {
            $row->forceFill(['failed' => 0, 'locked_until' => now()->addMinutes(self::LOCK_MINUTES)])->save();
            static::log($u, 'locked', $u, $device);
            throw new DomainException(static::lockedText($row));
        }
        $row->forceFill(['failed' => $failed])->save();
        static::log($u, 'wrong', $u, $device);
        $left = self::MAX_TRIES - $failed;
        throw new DomainException('Wrong PIN · '.$left.' '.Str::plural('try', $left).' left.');
    }

    public static function lockedText(DriverPin $row): string
    {
        return 'Too many tries. Try again at '.$row->locked_until->format('g:i A').', or call the office to unlock.';
    }

    // ------------------------------------------------------------------ the office

    public static function unlock(User $u, User $by): void
    {
        static::row($u)?->forceFill(['failed' => 0, 'locked_until' => null])->save();
        static::log($u, 'unlock', $by);
    }

    /**
     * Remove the PIN. With email + password the driver signs in that way and sets a new PIN.
     * With "PIN only" there is no password to use: the office gets a one-time code to tell the driver.
     */
    public static function reset(User $u, User $by): ?string
    {
        $code = null;
        $data = ['pin_hash' => null, 'set_at' => null, 'failed' => 0, 'locked_until' => null, 'code_hash' => null, 'code_until' => null];
        if (static::mode() === 'pin_only') {
            do {
                $code = str_pad((string) random_int(0, 999999), self::LENGTH, '0', STR_PAD_LEFT);
            } while (static::weak($code));
            $data['code_hash'] = Hash::make($code);
            $data['code_until'] = now()->addMinutes(self::CODE_MINUTES);
        }
        DriverPin::updateOrCreate(['user_id' => $u->getKey()], $data);
        static::log($u, 'reset', $by);

        return $code;
    }

    /** A lost phone: every phone that stays signed in has to sign in again. */
    public static function signOutEverywhere(User $u, User $by): void
    {
        $u->forceFill(['remember_token' => Str::random(60)])->saveQuietly();
        if (config('session.driver') === 'database' && Schema::hasTable(config('session.table', 'sessions'))) {
            DB::table(config('session.table', 'sessions'))->where('user_id', $u->getKey())->delete();
        }
        static::log($u, 'sign_out', $by);
    }

    /** "PIN", "Password" or "Locked until 4:55 PM", for the office. */
    public static function status(User $u): array
    {
        $row = static::row($u);
        if ($row?->isLocked()) {
            return ['kind' => 'locked', 'text' => '🔒 Locked until '.$row->locked_until->format('g:i A')];
        }
        if ($row?->pin_hash) {
            return ['kind' => 'pin', 'text' => 'PIN · set '.$row->set_at?->format('M j')];
        }
        if ($row?->code_hash && $row->code_until?->isFuture()) {
            return ['kind' => 'code', 'text' => 'One-time code until '.$row->code_until->format('g:i A')];
        }

        return ['kind' => 'password', 'text' => 'Password'];
    }

    /**
     * Mobile numbers the PIN sign-in can't use: missing, or the same as another driver's.
     *
     * @param  iterable<User>  $people
     * @return array<int, string> user id => problem
     */
    public static function mobileProblems(iterable $people): array
    {
        $byKey = static::drivers()->whereNotNull('mobile_number')->get(['id', 'first_name', 'last_name', 'mobile_number'])
            ->groupBy(fn (User $u) => static::mobileKey($u->mobile_number));
        $out = [];
        foreach ($people as $u) {
            $key = static::mobileKey($u->mobile_number);
            if (strlen($key) < 10) {
                $out[$u->id] = 'No mobile';

                continue;
            }
            $other = ($byKey[$key] ?? collect())->first(fn (User $x) => $x->id !== $u->id);
            if ($other) {
                $out[$u->id] = 'Same mobile as '.People::name($other);
            }
        }

        return $out;
    }

    public static function log(User $u, string $kind, ?User $by = null, ?string $device = null): void
    {
        if (! Schema::hasTable('driver_pin_events')) {
            return;
        }
        DB::table('driver_pin_events')->insert([
            'user_id' => $u->getKey(), 'kind' => $kind, 'by_id' => $by?->getKey(),
            'device' => $device ? Str::limit($device, 80, '') : null, 'created_at' => now(),
        ]);
    }

    /** The last few PIN events of a driver, for the office: "Dec 12 4:40 PM · Wrong PIN · Vivo Y21". */
    public static function history(User $u, int $limit = 6): Collection
    {
        if (! Schema::hasTable('driver_pin_events')) {
            return collect();
        }
        $labels = ['set' => 'PIN set', 'sign_in' => 'Signed in with PIN', 'wrong' => 'Wrong PIN', 'locked' => 'Locked (5 wrong PINs)',
            'reset' => 'PIN reset', 'unlock' => 'Unlocked', 'code' => 'Signed in with the one-time code', 'sign_out' => 'Signed out of all phones'];
        $rows = DB::table('driver_pin_events')->where('user_id', $u->getKey())->orderByDesc('id')->limit($limit)->get();
        $names = User::whereIn('id', $rows->pluck('by_id')->filter()->unique())->get()->keyBy('id');

        return $rows->map(fn ($r) => collect([
            \Illuminate\Support\Carbon::parse($r->created_at)->format('M j g:i A'),
            $labels[$r->kind] ?? $r->kind,
            $r->by_id && (int) $r->by_id !== (int) $u->getKey() && isset($names[$r->by_id]) ? 'by '.People::name($names[$r->by_id]) : null,
            $r->device,
        ])->filter()->join(' · '));
    }
}
