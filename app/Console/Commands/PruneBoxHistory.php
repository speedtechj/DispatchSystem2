<?php

namespace App\Console\Commands;

use App\Support\Boxes\BoxEvents;
use Illuminate\Console\Command;

/** Part 60: Box history is kept one year; older events are deleted every night. */
class PruneBoxHistory extends Command
{
    protected $signature = 'box-history:prune {--days=365}';

    protected $description = 'Delete Box history events older than a year';

    public function handle(): int
    {
        $n = BoxEvents::prune(max(30, (int) $this->option('days')));
        $this->info($n.' old box history events deleted.');

        return self::SUCCESS;
    }
}
