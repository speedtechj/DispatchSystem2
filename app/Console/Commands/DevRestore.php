<?php

namespace App\Console\Commands;

use App\Models\AppSetting;
use App\Support\Dev\DbRefresh;
use Illuminate\Console\Command;

/** Part 54: put back a backup of the new database (Developer › Paglipat › Ibalik). Run in the background by the page. */
class DevRestore extends Command
{
    protected $signature = 'dev:restore {file : a backup in storage/app/dev-backups} {--yes}';

    protected $description = 'Put back a backup of this database (all tables are replaced)';

    public function handle(): int
    {
        $path = DbRefresh::backupPath((string) $this->argument('file'));
        if (! $path) {
            $this->error('No such backup.');

            return self::FAILURE;
        }
        if (! $this->option('yes') && ! $this->confirm('Replace ALL tables of this database with '.basename($path).'?')) {
            return self::FAILURE;
        }
        // Part 63a: the cache table is dropped with the rest: use the file cache, and find mysql before dropping anything
        $cache = DbRefresh::cacheOff();
        if (! DbRefresh::bin('client')) {
            $this->error('No mysql program on this server.');

            return self::FAILURE;
        }
        $status = storage_path('app/'.DbRefresh::BACKUPS.'/.restore.json');
        file_put_contents($status, json_encode(['file' => basename($path), 'state' => 'running', 'at' => now()->toIso8601String()]));
        try {
            $c = DbRefresh::target();
            $pdo = new \PDO("mysql:host={$c['host']};port={$c['port']};dbname={$c['db']};charset=utf8mb4", $c['user'], $c['pass'], [\PDO::ATTR_ERRMODE => \PDO::ERRMODE_EXCEPTION]);
            DbRefresh::markBusy(true);
            $pdo->exec('SET FOREIGN_KEY_CHECKS=0');
            foreach ($pdo->query("SHOW FULL TABLES WHERE Table_type = 'BASE TABLE'")->fetchAll(\PDO::FETCH_NUM) as [$t]) {
                $pdo->exec('DROP TABLE `'.str_replace('`', '``', $t).'`');
            }
            $pdo->exec('SET FOREIGN_KEY_CHECKS=1');
            DbRefresh::load($c, $path);
            \App\Support\SchemaMemo::flush();
            \Illuminate\Support\Facades\DB::purge();
            \Illuminate\Support\Facades\DB::reconnect();
            DbRefresh::frameworkTables();
            AppSetting::put('dev.refresh.locked', false);
            file_put_contents($status, json_encode(['file' => basename($path), 'state' => 'done', 'at' => now()->toIso8601String()]));
            $this->info('Restored '.basename($path));

            return self::SUCCESS;
        } catch (\Throwable $e) {
            file_put_contents($status, json_encode(['file' => basename($path), 'state' => 'failed', 'error' => mb_substr($e->getMessage(), 0, 300), 'at' => now()->toIso8601String()]));
            $this->error($e->getMessage());

            return self::FAILURE;
        } finally {
            DbRefresh::markBusy(false);
            DbRefresh::cacheBack($cache, ['dev.setup', 'app.settings']);
        }
    }
}
