<?php

namespace App\Console\Commands;

use App\Models\Boxes\BoxEvent;
use App\Models\Deliverylog;
use App\Models\User;
use App\Support\Trips\CloseCheck;
use Illuminate\Console\Command;

/**
 * Part 148c: one time, every trip: the loaded boxes the old Release took off ("Returned when the trip closed")
 * go back on their trip, loaded. Boxes delivered or on another open trip since are left as they are.
 * Prints trip numbers and counts only. --dry shows what would happen.
 */
class TripsPutBackReleased extends Command
{
    protected $signature = 'trips:put-back-released {--dry : only show the counts}';

    protected $description = 'Put back on their trip the loaded boxes the old Release took off';

    public function handle(): int
    {
        $by = User::query()->where('is_admin', true)->orderBy('id')->first();
        if (! $by) {
            $this->error('No admin user to write the history with.');

            return self::FAILURE;
        }
        $tripIds = BoxEvent::query()->where('ref_type', 'trip')->where('title', 'Returned when the trip closed')->distinct()->pluck('ref_id');
        $total = 0;
        foreach (Deliverylog::whereIn('id', $tripIds)->orderBy('id')->get() as $t) {
            $n = CloseCheck::returnedByRelease($t)->count();
            if (! $n) {
                continue;
            }
            $done = $this->option('dry') ? $n : CloseCheck::putBack($t, $by);
            $total += $done;
            $this->line('  Trip '.$t->trip_number.': '.$done.' '.($done === 1 ? 'box' : 'boxes').($this->option('dry') ? ' would go back' : ' back on the trip'));
        }
        $this->info(($this->option('dry') ? 'Would put back ' : 'Put back ').$total.' boxes on '.$tripIds->count().' trips checked.');

        return self::SUCCESS;
    }
}
