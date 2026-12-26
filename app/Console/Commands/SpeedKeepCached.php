<?php

namespace App\Console\Commands;

use App\Support\Dev\KeepCached;
use Illuminate\Console\Command;

/** Part 152: turn the Laravel cache back on when an update left it off. */
class SpeedKeepCached extends Command
{
    protected $signature = 'speed:keep-cached';

    protected $description = 'Turn the Laravel cache (settings, routes, views) back on when it is off';

    public function handle(): int
    {
        $this->info('Laravel cache: '.KeepCached::run());

        return self::SUCCESS;
    }
}
