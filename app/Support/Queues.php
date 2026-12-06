<?php

namespace App\Support;

use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schema;

/**
 * Part 53: the queues, in the order the workers take them. A queue is only taken when the ones before it are empty,
 * so a long line of photos never makes an export or a chat message wait.
 */
class Queues
{
    public const LIVE = 'live';       // chat (Live): tiny, first

    public const EXPORTS = 'exports'; // exports, signed receipts: people are waiting for them

    public const DEFAULT = 'default'; // anything else

    public const PHOTOS = 'photos';   // photos, R2, AI checks: heavy, last

    public const ORDER = [self::LIVE, self::EXPORTS, self::DEFAULT, self::PHOTOS];

    /** The queue to use: the named one when the worker takes them all (QUEUE_SPLIT=true), else “default”. */
    public static function for(string $queue): string
    {
        return config('queue.split') ? $queue : self::DEFAULT;
    }

    /** The --queue value for queue:work. */
    public static function workerArg(): string
    {
        return implode(',', self::ORDER);
    }

    /** Waiting jobs per queue (Developer › Health). @return array<string, int> */
    public static function waiting(): array
    {
        if (! Schema::hasTable('jobs')) {
            return [];
        }
        $n = DB::table('jobs')->selectRaw('queue, count(*) n')->groupBy('queue')->pluck('n', 'queue')->map(fn ($v) => (int) $v)->all();

        return array_replace(array_fill_keys(self::ORDER, 0), $n);
    }
}
