<?php

namespace App\Console\Commands;

use App\Models\DevEvent;
use App\Support\Dev\DbRefresh;
use Illuminate\Console\Command;

/**
 * Part 49 (board 92 v2): copy the old system's database into this one. Same as Developer panel › Database refresh.
 *   bash refresh-db.sh                 test refresh, settings kept
 *   bash refresh-db.sh --no-settings   test refresh, everything replaced
 *   bash refresh-db.sh --final         the last refresh at go-live (then it is locked)
 */
class DevRefresh extends Command
{
    protected $signature = 'dev:refresh {--event= : run a refresh started from the Developer panel} {--no-settings : do not keep the settings of the new system} {--final : the last refresh (go-live), locks it after} {--yes : do not ask}';

    protected $description = 'Copy the old database (warehouse) into this system\'s database (warehouse2)';

    public function handle(): int
    {
        if (! DbRefresh::supported()) {
            $this->error('Database refresh needs MySQL/MariaDB and mysqldump on this server.');
            if ($id = $this->option('event')) {
                DevEvent::whereKey((int) $id)->where('status', 'running')->update(['status' => 'failed', 'data' => json_encode(['error' => 'Walang mysqldump o hindi MySQL ang database ng server.'])]);
            }

            return self::FAILURE;
        }
        if ($id = $this->option('event')) {
            $e = DevEvent::find((int) $id);
            if (! $e || $e->status !== 'running') {
                return self::FAILURE;
            }
        } else {
            $src = DbRefresh::source();
            if (! $src) {
                $this->error('No old site found next to this one (a folder with .env, artisan and an invoices table).');

                return self::FAILURE;
            }
            $dst = DbRefresh::target();
            $this->line("Old (only read): <info>{$src['db']}</info> · {$src['site']}");
            $this->line("This system:     <info>{$dst['db']}</info> · {$dst['site']}");
            foreach (DbRefresh::compare($src) as $k => $r) {
                $this->line(sprintf('  %-12s old %-10s new %s', DbRefresh::COMPARE[$k] ?? $k, $r['a'] ?? '—', $r['b'] ?? '—'));
            }
            $this->warn('Everything in '.$dst['db'].' is replaced by a copy of '.$src['db'].($this->option('no-settings') ? '.' : ' (settings of the new system are kept).').' A backup is made first.');
            if (! $this->option('yes') && ! $this->confirm('Refresh now?')) {
                return self::SUCCESS;
            }
            try {
                $e = DbRefresh::start(! $this->option('no-settings'), (bool) $this->option('final'), null);
            } catch (\Throwable $ex) {
                $this->error($ex->getMessage());

                return self::FAILURE;
            }
        }
        $e = DbRefresh::run($e, fn ($k, $note) => $k === 'error' ? $this->error('✗ '.$note) : $this->line('✓ '.(DbRefresh::STEPS[$k][0] ?? $k).($note ? ' · '.$note : '')));
        $this->line(match ($e->status) {
            'done' => '<info>Done.</info>',
            'rolled_back' => '<comment>Not done: the database was put back as it was.</comment>',
            default => '<error>Failed. Send the red text.</error>',
        });

        return $e->status === 'done' ? self::SUCCESS : self::FAILURE;
    }
}
