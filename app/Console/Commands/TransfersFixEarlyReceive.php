<?php

namespace App\Console\Commands;

use App\Models\Whdeliverylog;
use App\Models\Whtripinvoice;
use App\Support\Activity\Activity;
use App\Support\Boxes\BoxEvents;
use Illuminate\Console\Command;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schema;

/**
 * Part 149: a transfer counted as "left" because a box was scanned at the other warehouse while the truck was still
 * loading (boxes loaded after that time). It goes back to Loading: those receives are undone and "left" is cleared.
 * Statuses already sent to the consolidator stay as they are. Prints trip numbers and counts only.
 */
class TransfersFixEarlyReceive extends Command
{
    protected $signature = 'transfers:fix-early-receive {--dry : only show the counts}';

    protected $description = 'Put back to Loading the transfers received before the truck left';

    public function handle(): int
    {
        if (! Schema::hasColumn('whdeliverylogs', 'left_at') || ! Schema::hasColumn('whtripinvoices', 'loaded_at')) {
            $this->line('Nothing to do here.');

            return self::SUCCESS;
        }
        $trips = Whdeliverylog::query()->where('is_active', true)->whereNotNull('left_at')->whereNull('left_by')
            ->where(fn ($q) => $q->where('is_lock', false)->orWhereNull('is_lock'))
            ->whereExists(fn ($q) => $q->from('whtripinvoices')->whereColumn('whtripinvoices.whdeliverylog_id', 'whdeliverylogs.id')->whereColumn('whtripinvoices.loaded_at', '>', 'whdeliverylogs.left_at'))
            ->get();
        $fixed = 0;
        foreach ($trips as $t) {
            $rows = Whtripinvoice::where('whdeliverylog_id', $t->id)->where('is_unloaded', true)->get();
            $this->line('  Trip '.$t->trip_number.': '.$rows->count().' '.($rows->count() === 1 ? 'box' : 'boxes').' received before the truck left'.($this->option('dry') ? ' (would go back to Loading)' : ' · back to Loading'));
            if ($this->option('dry')) {
                continue;
            }
            DB::transaction(function () use ($t, $rows) {
                foreach ($rows as $r) {
                    $r->forceFill(['is_unloaded' => false] + (Schema::hasColumn('whtripinvoices', 'received_at') ? ['received_at' => null, 'received_by' => null] : []))->saveQuietly();
                    BoxEvents::log((int) $r->invoice_id, 'office', 'Receive undone', ['result' => 'ok',
                        'detail' => 'Transfer '.$t->trip_number.': scanned at the other warehouse before the truck left', 'ref_type' => 'whtrip', 'ref_id' => $t->id]);
                }
                $t->forceFill(['left_at' => null, 'left_by' => null])->saveQuietly();
            });
            Activity::write(['kind' => 'trip', 'action' => 'close_check', 'subject_type' => 'warehouse trip', 'subject_id' => $t->id,
                'label' => 'Transfer '.$t->trip_number, 'note' => 'Back to Loading: '.$rows->count().' received before the truck left (undone)']);
            $fixed++;
        }
        $this->info(($this->option('dry') ? 'Would fix ' : 'Fixed ').($this->option('dry') ? $trips->count() : $fixed).' transfers.');

        return self::SUCCESS;
    }
}
