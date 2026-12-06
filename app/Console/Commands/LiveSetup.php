<?php

namespace App\Console\Commands;

use App\Support\Live\Live;
use Illuminate\Console\Command;

/** Part 51: make the Reverb keys and put them in .env (same as Developer › Live (Reverb) › I-setup). */
class LiveSetup extends Command
{
    protected $signature = 'live:setup {--test : only test}';

    protected $description = 'Set up Live updates (Reverb): keys in .env, then a test';

    public function handle(): int
    {
        if (! $this->option('test')) {
            if (! Live::installed()) {
                $this->error('laravel/reverb is not installed. Run: composer require laravel/reverb');

                return self::FAILURE;
            }
            $w = Live::setup();
            $this->info($w ? 'Written to .env: '.implode(', ', $w) : '.env already has the Reverb keys.');
        }
        $t = Live::test();
        foreach ($t['steps'] as $k => $s) {
            $this->line(($s['ok'] ? '<info>✓</info> ' : '<error>✗</error> ').str_pad($k, 10).$s['note']);
        }

        return $t['ok'] ? self::SUCCESS : self::FAILURE;
    }
}
