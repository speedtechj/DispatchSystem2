<?php

namespace App\Support\Voice;

use App\Models\AppSetting;
use App\Models\User;
use Illuminate\Support\Str;

/**
 * Part 62: what the phone or computer says after a scan (the phone's own text-to-speech, nothing to install).
 * Settings: Admin = default for all; a warehouse for its staff; a hub (Company) for its staff and drivers.
 * Each person can still mute their own phone (kept on the phone).
 */
class Voice
{
    /** step => [label, English sample, Taglish sample] */
    public const STEPS = [
        'unload' => ['Unload container', 'C B, Cebu', 'Sa C B, Cebu'],
        'count' => ['Section count', 'Counted', 'Nabilang'],
        'pick' => ['Pick boxes', 'Picked', 'Nakuha'],
        'sort' => ['Sort to trips', 'M M South', 'Papuntang M M South'],
        'load' => ['Load truck', 'Loaded', 'Naikarga'],
        'return' => ['Return boxes', 'Returned', 'Naibalik'],
        'receive' => ['Receive at hub', 'Received', 'Natanggap'],
        'problems' => ['Problems (already scanned, not allowed, wrong truck)', 'Not allowed', 'Hindi pwede'],
    ];

    public const DEFAULTS = [
        'on' => true,
        'lang' => 'en',          // en, tl (Taglish: the Filipino voice when the phone has one)
        'speed' => 'normal',     // slow, normal, fast
        'volume' => 90,          // 10..100
        'names' => true,         // "C B, Cebu" (true) or "C B" (false)
        'steps' => ['unload' => true, 'count' => true, 'pick' => true, 'sort' => true, 'load' => true, 'return' => true, 'receive' => true, 'problems' => true],
        'driver_scan' => true,
        'driver_next' => false,
    ];

    public static function key(string $scope, ?int $id = null): string
    {
        return 'voice.'.($scope === 'default' ? 'default' : $scope.'.'.(int) $id);
    }

    /** The saved settings of a scope, over the Admin default, over the built-in default. */
    public static function get(string $scope = 'default', ?int $id = null): array
    {
        $base = static::merge(static::DEFAULTS, static::read('default'));

        return $scope === 'default' ? $base : static::merge($base, static::read($scope, $id));
    }

    public static function put(string $scope, ?int $id, array $s): void
    {
        $clean = [
            'on' => (bool) ($s['on'] ?? true),
            'lang' => ($s['lang'] ?? 'en') === 'tl' ? 'tl' : 'en',
            'speed' => in_array($s['speed'] ?? 'normal', ['slow', 'normal', 'fast'], true) ? $s['speed'] : 'normal',
            'volume' => max(10, min(100, (int) ($s['volume'] ?? 90))),
            'names' => (bool) ($s['names'] ?? true),
            'steps' => collect(static::STEPS)->mapWithKeys(fn ($v, $k) => [$k => (bool) (($s['steps'] ?? [])[$k] ?? true)])->all(),
            'driver_scan' => (bool) ($s['driver_scan'] ?? true),
            'driver_next' => (bool) ($s['driver_next'] ?? false),
        ];
        AppSetting::put(static::key($scope, $id), json_encode($clean));
    }

    protected static function read(string $scope, ?int $id = null): array
    {
        $v = AppSetting::get(static::key($scope, $id));
        $a = is_string($v) ? json_decode($v, true) : (is_array($v) ? $v : null);

        return is_array($a) ? $a : [];
    }

    protected static function merge(array $a, array $b): array
    {
        $out = array_merge($a, array_intersect_key($b, $a));
        $out['steps'] = array_merge($a['steps'], (array) ($b['steps'] ?? []));

        return $out;
    }

    /** The settings for this person: their warehouse, else their hub, else the Admin default. */
    public static function forUser(?User $u): array
    {
        if (! $u) {
            return static::get();
        }
        if ($u->warehouse_id) {
            return static::get('wh', (int) $u->warehouse_id);
        }

        return $u->logistichub_id ? static::get('hub', (int) $u->logistichub_id) : static::get();
    }

    /** What the browser needs (no secrets): on, BCP-47 language, speed, volume. */
    public static function config(?User $u): array
    {
        $s = static::forUser($u);

        return ['on' => $s['on'], 'lang' => $s['lang'] === 'tl' ? 'fil-PH' : 'en-US', 'rate' => ['slow' => 0.85, 'normal' => 1.0, 'fast' => 1.2][$s['speed']] ?? 1.0,
            'volume' => round($s['volume'] / 100, 2)];
    }

    // ------------------------------------------------------------------ phrases

    /** "CB" → "C B", "DVO1" → "D V O 1", "MM-South" → "M M South". Short codes are read letter by letter. */
    public static function spell(?string $code): string
    {
        $code = trim((string) $code);
        if ($code === '') {
            return '';
        }

        return collect(preg_split('/[\s\-_·\/]+/u', $code))->filter()->map(function ($w) {
            return (mb_strlen($w) <= 4 && preg_match('/^[A-Z0-9]+$/', $w)) || (mb_strlen($w) <= 3 && mb_strtoupper($w) === $w)
                ? implode(' ', mb_str_split($w)) : $w;
        })->join(' ');
    }

    /** "All area of Cebu" → "Cebu", "Iloilo area" → "Iloilo", "All Zamboanga City" → "Zamboanga City". */
    public static function short(?string $name): string
    {
        $n = trim((string) preg_replace('/^(all\s+(area|areas)\s+of\s+|all\s+)/i', '', (string) $name));
        $n = trim((string) preg_replace('/\s+(area|areas)$/i', '', $n));

        return Str::limit($n, 30, '');
    }

    /** True when this person's settings speak for this step (problems have their own switch). */
    public static function speaks(array $s, string $step, bool $problem = false): bool
    {
        if (! $s['on']) {
            return false;
        }

        return $problem ? (bool) ($s['steps']['problems'] ?? true) : (bool) ($s['steps'][$step] ?? true);
    }

    /** A scan station step (BoxEvents step names) → Voice step. */
    public static function stepOf(string $step): ?string
    {
        return match ($step) {
            'unload', 'wh_unload' => 'unload',
            'count', 'hub_count' => 'count',
            'pick' => 'pick',
            'sort' => 'sort',
            'load', 'hub_load', 'wh_load' => 'load',
            'return', 'return_receive' => 'return',
            'hub_receive', 'port_check' => 'receive',
            default => null,
        };
    }

    /**
     * The words for a scan result, or null when nothing is said.
     * $ctx: section [code, name, kind], route (name), message, left (int), set ('done'|'left' with n).
     */
    public static function phrase(?User $u, string $step, string $status, array $ctx = []): ?string
    {
        $s = static::forUser($u);
        $vstep = static::stepOf($step) ?? $step;
        $problem = $status !== 'success';
        if (! static::speaks($s, $vstep, $problem)) {
            return null;
        }
        $tl = $s['lang'] === 'tl';
        if ($problem) {
            return static::problem($status, (string) ($ctx['message'] ?? ''), $tl, $ctx);
        }
        $sec = $ctx['section'] ?? null;

        return match ($vstep) {
            'unload' => $sec ? static::sectionWords($sec, $s, $tl) : ($tl ? 'Na-scan' : 'Unloaded'),
            'count' => $tl ? 'Nabilang' : 'Counted',
            'pick' => ($tl ? 'Nakuha' : 'Picked').(isset($ctx['left']) ? ($tl ? ', '.$ctx['left'].' pa' : ', '.$ctx['left'].' left') : ''),
            'sort' => ($tl ? 'Papuntang ' : '').static::spell($ctx['route'] ?? '').static::setWords($ctx['set'] ?? null, $tl),
            'load' => ($tl ? 'Naikarga' : 'Loaded').static::setWords($ctx['set'] ?? null, $tl),
            'return' => $tl ? 'Naibalik' : 'Returned',
            'receive' => $tl ? 'Natanggap' : 'Received',
            default => null,
        };
    }

    /** "C B, Cebu" / "Sa C B, Cebu" / "X, check address" / "Truck, M M South" / "C B, spot 2". */
    public static function sectionWords(array $sec, array $s, bool $tl): string
    {
        $code = static::spell($sec['code'] ?? '');
        if (($sec['kind'] ?? '') === 'truck') {
            return ($tl ? 'Sa truck, ' : 'Truck, ').static::spell($sec['name'] ?? '');
        }
        if (($sec['kind'] ?? '') === 'check') {
            return ($tl ? 'Sa '.$code.', i-check ang address' : $code.', check address');
        }
        $tail = ! empty($sec['spot']) ? ', spot '.static::spell((string) $sec['spot']) : ($s['names'] && ! empty($sec['name']) ? ', '.static::short($sec['name']) : '');

        return ($tl ? 'Sa ' : '').$code.$tail;
    }

    protected static function setWords(?array $set, bool $tl): string
    {
        if (! $set || ($set['total'] ?? 0) < 2) {
            return '';
        }
        if ($set['left'] <= 0) {
            return $tl ? ', kumpleto na' : ', set complete';
        }

        return $tl ? ', '.$set['left'].' pa sa set' : ', '.$set['left'].' more in the set';
    }

    protected static function problem(string $status, string $message, bool $tl, array $ctx): string
    {
        $m = Str::lower($message);
        if (! empty($ctx['not_allowed'])) {
            return $tl ? 'Hindi pwede. Ibalik.' : 'Not allowed. Put it back.';
        }
        if (Str::contains($m, ['already', 'scanned twice', 'not counted again', 'na-scan na'])) {
            return $tl ? 'Na-scan na' : 'Already scanned';
        }
        if (Str::contains($m, ['wrong hub'])) {
            return $tl ? 'Maling hub, itabi' : 'Wrong hub, set aside';
        }
        if (Str::contains($m, ['wrong truck', 'other trip', 'another trip', 'not on this trip', 'not for this trip'])) {
            return $tl ? 'Hindi sa trip na ito' : 'Not for this trip';
        }
        if (Str::contains($m, ['wrong section'])) {
            $sec = $ctx['section'] ?? null;

            return ($tl ? 'Maling section' : 'Wrong section').($sec ? ', '.static::spell($sec['code'] ?? '') : '');
        }
        if (Str::contains($m, ['not found', 'unknown', 'no box', 'not in the system'])) {
            return $tl ? 'Walang ganitong box' : 'Box not found';
        }

        return $status === 'danger' ? ($tl ? 'Hindi pwede' : 'Not allowed') : ($tl ? 'Tingnan ang screen' : 'Check the screen');
    }

    /** Driver, Delivery app: "Delivered, 2 left here" / "Loaded, stop 4". */
    public static function driver(?User $u, string $what, array $ctx = []): ?string
    {
        $s = static::forUser($u);
        if (! $s['on'] || ! $s['driver_scan']) {
            return null;
        }
        $tl = $s['lang'] === 'tl';

        return match ($what) {
            'delivered' => ($tl ? 'Na-deliver' : 'Delivered').(isset($ctx['left']) ? ($ctx['left'] > 0 ? ($tl ? ', '.$ctx['left'].' pa dito' : ', '.$ctx['left'].' left here') : ($tl ? ', tapos ang stop' : ', stop done')) : ''),
            'loaded' => ($tl ? 'Naikarga' : 'Loaded').(isset($ctx['stop']) ? ', stop '.$ctx['stop'] : ''),
            'not_yours' => $tl ? 'Hindi sa trip mo' : 'Not your trip',
            'already' => $tl ? 'Na-deliver na' : 'Already delivered',
            default => null,
        };
    }
}
