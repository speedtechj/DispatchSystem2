<?php

namespace App\Console\Commands;

use App\Support\Live\Live;
use Illuminate\Console\Command;
use Illuminate\Support\Facades\Cache;
use Symfony\Component\Process\Process;

/** Part 51: keep Reverb running (the scheduler runs this every minute). */
class ReverbKeep extends Command
{
    protected $signature = 'reverb:keep';

    protected $description = 'Start Reverb when it is set up and not running (Live updates)';

    public function handle(): int
    {
        if (! Live::installed() || ! Live::configured() || ! Live::enabled()) {
            return self::SUCCESS;
        }
        if (Live::up(true)) {
            Cache::put('live.keep.seen', time(), 7200);

            return self::SUCCESS;
        }
        $cmd = 'setsid nohup '.escapeshellarg(PHP_BINARY).' artisan reverb:start --host='.escapeshellarg(Live::serverHost()).' --port='.Live::serverPort()
            .' >> '.escapeshellarg(storage_path('logs/reverb.log')).' 2>&1 < /dev/null &';
        Process::fromShellCommandline($cmd, base_path())->run();
        Cache::put('live.keep.seen', time(), 7200);
        Cache::put('live.keep.started', now()->toIso8601String(), 86400);
        $this->info('Reverb started on '.Live::serverHost().':'.Live::serverPort());

        return self::SUCCESS;
    }
}
