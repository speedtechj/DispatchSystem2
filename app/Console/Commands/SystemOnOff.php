<?php

namespace App\Console\Commands;

use App\Support\Dev\SystemSwitch;
use Illuminate\Console\Command;

/** Part 49: turn the whole system on again from the server, when /dev cannot be opened. */
class SystemOnOff extends Command
{
    protected $signature = 'system:on {--status : only show whether it is on or off}';

    protected $description = 'Turn the whole system on again (the switch of Developer panel › System status)';

    public function handle(): int
    {
        $s = SystemSwitch::state();
        if ($this->option('status')) {
            $this->info('System: '.['on' => 'ON (normal)', 'off' => 'OFF', 'pending' => 'turning off after today\'s trips'][$s['mode']] ?? $s['mode']);

            return self::SUCCESS;
        }
        SystemSwitch::turnOn(null, 'Binuksan mula sa server (system:on)');
        $this->info('The system is on again.');

        return self::SUCCESS;
    }
}
