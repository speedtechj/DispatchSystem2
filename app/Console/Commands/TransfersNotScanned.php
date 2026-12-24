<?php

namespace App\Console\Commands;

use App\Support\Transfers\NotScanned;
use Illuminate\Console\Command;

/** Part 138 (board 164b): no scan for 30 minutes (setting transfers.not_scanned_alert) and boxes not scanned: tell the scanner and the office. */
class TransfersNotScanned extends Command
{
    protected $signature = 'transfers:not-scanned';

    protected $description = 'Alert when a warehouse transfer stops being received with boxes not scanned';

    public function handle(): int
    {
        $this->info('Trips told: '.NotScanned::alertIdle());

        return self::SUCCESS;
    }
}
