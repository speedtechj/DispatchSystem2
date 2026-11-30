<?php

namespace App\Console\Commands;

use App\Support\Hubs\HubCounts;
use Illuminate\Console\Command;

/** Part 48b: once a day, a bell for hubs whose scheduled count is overdue (never blocks delivery). */
class HubCountsCheck extends Command
{
    protected $signature = 'hubcounts:check';

    protected $description = 'Remind hubs (and the office) about overdue scheduled box counts';

    public function handle(): int
    {
        $this->info('Overdue hubs reminded: '.HubCounts::remind());

        return self::SUCCESS;
    }
}
