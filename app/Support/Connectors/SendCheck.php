<?php

namespace App\Support\Connectors;

use App\Models\Connectors\ConnectorEvent;
use App\Models\Connectors\ConnectorLink;
use App\Models\User;
use App\Support\Dev\SystemSwitch;
use App\Support\Dev\TestMode;
use Illuminate\Support\Facades\Cache;

/**
 * Part 71 (board 107): "Why is it not sent?" One row per reason, each ok / bad / warn with what to do,
 * and one button that fixes what the app can fix and sends what is due now.
 */
class SendCheck
{
    /** Seconds since the scheduler last ran (any minute, even in Test mode), or null when it never did. */
    public static function schedulerAge(): ?int
    {
        $seen = max((int) Cache::get('schedule.seen', 0), (int) Cache::get('connectors.schedule.seen', 0));

        return $seen ? max(0, time() - $seen) : null;
    }

    /** @return list<array{key: string, name: string, state: string, now: string, why: string, fix: ?string}> */
    public static function rows(ConnectorLink $link): array
    {
        $age = static::schedulerAge();
        $test = TestMode::on();
        $hold = ConnectorEvent::where('connector_link_id', $link->id)->where('state', 'hold')->count();
        $map = ConnectorEvent::where('connector_link_id', $link->id)->where('state', 'needs_mapping')->count();
        $seen = $link->last_seen_at;
        $rows = [];
        $rows[] = SystemSwitch::isOff()
            ? ['key' => 'sys', 'name' => 'System switch', 'state' => 'bad', 'now' => 'OFF', 'why' => 'Naka-off ang buong system: walang nagpapadala. Buksan sa Dev › System status.', 'fix' => null]
            : ['key' => 'sys', 'name' => 'System switch', 'state' => 'ok', 'now' => 'ON', 'why' => 'Bukas ang system.', 'fix' => null];
        $rows[] = $test
            ? ['key' => 'test', 'name' => 'Test mode', 'state' => 'bad', 'now' => 'ON'.(TestMode::since() ? ' · since '.\Illuminate\Support\Carbon::parse(TestMode::since())->format('M j, g:i A') : ''),
                'why' => 'Habang naka-Test mode, hindi nagpapadala ang scheduler, para hindi makarating ang test data sa CMS nila.', 'fix' => 'test']
            : ['key' => 'test', 'name' => 'Test mode', 'state' => 'ok', 'now' => 'OFF', 'why' => 'Totoong trabaho: tuloy ang pagpapadala.', 'fix' => null];
        $rows[] = $age !== null && $age <= 600
            ? ['key' => 'cron', 'name' => 'Scheduler (cron)', 'state' => 'ok', 'now' => 'Huling takbo: '.($age < 90 ? 'ngayon lang' : intdiv($age, 60).' min ago'), 'why' => 'Tumatakbo bawat minuto.', 'fix' => null]
            : ['key' => 'cron', 'name' => 'Scheduler (cron)', 'state' => 'warn', 'now' => $age === null ? 'Huling takbo: hindi pa tumatakbo' : 'Huling takbo: '.static::ago($age),
                'why' => 'Walang nagpapatakbo ng schedule:run bawat minuto, kaya hindi kusa ang pagpapadala. Idagdag sa Plesk (linya sa ibaba). Gumagana pa rin ang button.', 'fix' => 'cron'];
        $rows[] = $link->isPaired()
            ? ['key' => 'pair', 'name' => 'Paired', 'state' => 'ok', 'now' => $link->paired_at ? 'Since '.$link->paired_at->format('M j, g:i A') : 'Yes', 'why' => 'May token: nakakausap ang connector nila.', 'fix' => null]
            : ['key' => 'pair', 'name' => 'Paired', 'state' => 'bad', 'now' => 'Not paired', 'why' => 'Mag-Pair muna sa Connection tab, gamit ang pairing code nila.', 'fix' => null];
        $rows[] = match (true) {
            $link->state === 'off' => ['key' => 'conn', 'name' => 'Connection', 'state' => 'bad', 'now' => 'Off', 'why' => 'Pinatigil ang pagpapadala sa '.$link->consolidatorName().'. Buksan ulit sa Connection tab kung tapos na ang dahilan.', 'fix' => null],
            in_array($link->state, ['paused', 'offline'], true) => ['key' => 'conn', 'name' => 'Connection', 'state' => 'bad', 'now' => $link->state === 'paused' ? 'Paused' : 'Offline',
                'why' => 'Hindi sumagot ang connector nila ('.($link->last_error ?: 'walang sagot').'). Susubukan ulit ng button.', 'fix' => 'retry'],
            default => ['key' => 'conn', 'name' => 'Connection', 'state' => 'ok', 'now' => 'Running', 'why' => 'Bukas ang pagpapadala.', 'fix' => null],
        };
        $rows[] = ! $link->isPush()
            ? ['key' => 'health', 'name' => 'Their connector', 'state' => $seen && $seen->gt(now()->subMinutes(15)) ? 'ok' : 'warn', 'now' => 'Pull · last ask '.($seen?->diffForHumans() ?? 'never'), 'why' => 'Sila ang nagtatanong bawat ilang minuto.', 'fix' => null]
            : ($seen && $seen->gt(now()->subMinutes(15))
                ? ['key' => 'health', 'name' => 'Their connector', 'state' => 'ok', 'now' => 'Online · '.$seen->diffForHumans(), 'why' => 'Sumagot kamakailan.', 'fix' => 'health']
                : ['key' => 'health', 'name' => 'Their connector', 'state' => 'warn', 'now' => 'Last answer '.($seen?->diffForHumans() ?? 'never'), 'why' => 'Matagal nang hindi sumasagot. Pindutin ang Check.', 'fix' => 'health']);
        $rows[] = $map
            ? ['key' => 'map', 'name' => 'Status mapping', 'state' => 'bad', 'now' => $map.' need mapping', 'why' => 'May status na walang katapat sa kanila. Naghihintay sila hanggang ma-map.', 'fix' => 'map']
            : ['key' => 'map', 'name' => 'Status mapping', 'state' => 'ok', 'now' => '0 need mapping', 'why' => 'Lahat ng status natin ay may katapat sa kanila.', 'fix' => null];
        $rows[] = ['key' => 'hold', 'name' => 'In 10-min hold', 'state' => 'ok', 'now' => $hold.' '.($hold === 1 ? 'status' : 'statuses'), 'why' => 'Normal: may 10 minuto para itama ang maling scan bago ipadala.', 'fix' => null];

        return $rows;
    }

    /** "Hindi naipapadala · 2 dahilan" counts the bad rows; the cron alone is a warning. */
    public static function blocked(array $rows): int
    {
        return collect($rows)->where('state', 'bad')->count();
    }

    /**
     * Fix what the app can fix, then send what is due. Test mode is turned off only when $testOff is true
     * (the person ticked that the scans are real work).
     *
     * @return array{done: list<string>, sent: int, saved: int, released: int, error: ?string}
     */
    public static function fixAndSend(ConnectorLink $link, ?User $by, bool $testOff): array
    {
        $done = [];
        if ($testOff && TestMode::on()) {
            TestMode::turnOff($by, 'Consolidator connections');
            $done[] = 'Test mode OFF';
        }
        if (in_array($link->state, ['paused', 'offline'], true)) {
            $link->forceFill(['next_try_at' => null])->save();
            if ($link->isPush() && Sender::health($link)) {
                $done[] = $link->consolidatorName().' resumed';
            }
            $link = $link->fresh();
        }
        if (SystemSwitch::isOff() || TestMode::on() || ! $link->isPaired() || $link->state === 'off') {
            return ['done' => $done, 'sent' => 0, 'saved' => 0, 'released' => 0, 'error' => 'Hindi pa maipadala: tingnan ang mga ✗ sa listahan.'];
        }
        $released = ConnectorEvent::query()->where('connector_link_id', $link->id)->where('state', 'hold')->where('send_after', '<=', now())
            ->update(['state' => 'ready', 'updated_at' => now()]);
        ConnectorEvent::query()->where('connector_link_id', $link->id)->whereIn('state', ['retry', 'busy'])->update(['next_try_at' => null, 'updated_at' => now()]);
        $sent = $saved = 0;
        $error = null;
        if ($link->isPush()) {
            for ($i = 0; $i < 10; $i++) {
                $r = Sender::sendBatch($link->fresh());
                $sent += $r['sent'];
                $saved += $r['saved'];
                $error ??= $r['error'];
                if ($r['stop'] || $r['sent'] < Rules::BATCH) {
                    break;
                }
            }
        }
        $released && $done[] = $released.' out of the hold';

        return compact('done', 'sent', 'saved', 'released', 'error');
    }

    protected static function ago(int $s): string
    {
        return $s < 3600 ? intdiv($s, 60).' min ago' : ($s < 86400 ? intdiv($s, 3600).' h ago' : intdiv($s, 86400).' days ago');
    }
}
