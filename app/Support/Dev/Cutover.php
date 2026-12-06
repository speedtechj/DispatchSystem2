<?php

namespace App\Support\Dev;

use App\Models\AppSetting;
use App\Models\DevEvent;
use App\Models\User;
use App\Support\Chat\Announcements;

/**
 * Part 54 (board 97, C): Developer › Paglipat. The steps from the old system to the new one, in order.
 * A step opens only when the one before it is done. Done steps are remembered in AppSetting “cutover.done”.
 */
class Cutover
{
    public const STEPS = [
        'setup' => ['Tapos ang Setup guide', 'Lahat ng hakbang ay ✓ (Developer › Setup guide).'],
        'test' => ['Huling test refresh', 'Kopya ng lumang database papunta sa bago, para makita kung maayos.'],
        'tell' => ['Sabihan ang lahat', '📢 Anunsyo sa lahat: kailan lilipat, at huwag munang gumamit ng lumang system.'],
        'freeze' => ['Isara ang lumang system', 'Gawing read-only ang lumang site sa Plesk para wala nang bagong data doon. Mano-mano.'],
        'final' => ['Final refresh', 'Huling kopya ng lumang data (Developer › Database refresh › Final). Pagkatapos, naka-lock ang refresh.'],
        'compare' => ['Paghambingin ang bilang', 'Invoices, boxes na na-deliver, trips, containers, users: dapat pareho ang luma at bago.'],
        'open' => ['Buksan ang bagong system', 'System on: puwede nang mag-scan at mag-deliver.'],
        'watch' => ['Bantayan nang 24 oras', 'Health at errors, queue, at mga tawag ng users.'],
    ];

    /** @return array<string, string> step => when it was done */
    public static function done(): array
    {
        $d = (array) json_decode((string) AppSetting::get('cutover.done', '{}'), true);
        // the ones the system can see by itself
        if (! isset($d['setup']) && rescue(fn () => SetupGuide::readyToGoLive(), false, false)) {
            $d['setup'] = 'auto';
        }
        if (! isset($d['test']) && ($e = static::lastRefresh(false))) {
            $d['test'] = $e->updated_at->toIso8601String();
        }
        if (! isset($d['final']) && DbRefresh::locked() && ($e = static::lastRefresh(true))) {
            $d['final'] = $e->updated_at->toIso8601String();
        }

        return $d;
    }

    public static function lastRefresh(bool $final): ?DevEvent
    {
        return rescue(fn () => DevEvent::where('kind', 'refresh')->where('status', 'done')->latest('id')->get()
            ->first(fn ($e) => (bool) (($e->data['final'] ?? false)) === $final), null, false);
    }

    public static function mark(string $step, ?User $by, array $data = []): void
    {
        $d = (array) json_decode((string) AppSetting::get('cutover.done', '{}'), true);
        $d[$step] = now()->toIso8601String();
        AppSetting::put('cutover.done', json_encode($d));
        Dev::log('cutover.'.$step, $data, 'done', $by);
    }

    /** May this step be done now? (the one before it is done, and it is not done yet) */
    public static function open(string $step): bool
    {
        $keys = array_keys(self::STEPS);
        $i = array_search($step, $keys, true);
        $d = static::done();

        return $i !== false && ! isset($d[$step]) && ($i === 0 || isset($d[$keys[$i - 1]]));
    }

    public static function tell(User $by, string $text): ?int
    {
        $a = Announcements::send($by, ['all'], $text, 7, true);
        if ($a) {
            static::mark('tell', $by, ['announcement' => $a->id, 'to' => $a->total]);
        }

        return $a?->total;
    }

    /** Compare old and new; done when all are the same. @return array<string, array{a: ?int, b: ?int}> */
    public static function compare(User $by): array
    {
        $added = User::where('is_developer', true)->count();
        $r = DbRefresh::compare(null, $added);
        AppSetting::put('cutover.compare', json_encode(['at' => now()->toIso8601String(), 'r' => $r]));
        $same = collect($r)->except('newest')->every(fn ($x) => $x['a'] !== null && $x['a'] === $x['b']);
        if ($same) {
            static::mark('compare', $by);
        } else {
            Dev::log('cutover.compare', ['r' => $r], 'failed', $by);
        }

        return $r;
    }

    public static function lastCompare(): ?array
    {
        return json_decode((string) AppSetting::get('cutover.compare', ''), true) ?: null;
    }

    /** The backup made by the final refresh (to go back). */
    public static function finalBackup(): ?string
    {
        $e = static::lastRefresh(true);

        return $e && ($e->data['backup'] ?? null) ? DbRefresh::backupPath($e->data['backup']) : null;
    }
}
