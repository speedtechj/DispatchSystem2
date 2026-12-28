<?php

namespace App\Console\Commands;

use App\Models\Connectors\ConnectorEvent;
use App\Models\Deliverylog;
use App\Models\Tripinvoice;
use App\Support\Connectors\Hooks;
use App\Support\Connectors\Recorder;
use Illuminate\Console\Command;

/**
 * Part 157 (once): "Loaded for partner hub / In transit" statuses that wait for a trip that went by sea.
 * They are cancelled here (ours only): nothing is sent to or removed from the consolidators' CMS.
 */
class ConnectorsSeaWaiting extends Command
{
    protected $signature = 'connectors:sea-waiting {--dry : only count}';

    protected $description = 'Cancel In transit statuses that wait for a sea trip (Part 157)';

    public function handle(): int
    {
        if (! Recorder::ready()) {
            $this->info('connectors not set up');

            return self::SUCCESS;
        }
        $waiting = ConnectorEvent::query()->where('state', 'trip')->whereIn('code', ['ds.partner_out', 'ds.transfer_out'])
            ->where('source', 'like', 'load:%')->get(['id', 'source']);
        $rows = Tripinvoice::query()->whereIn('id', $waiting->map(fn ($e) => (int) substr($e->source, 5)))->get(['id', 'deliverylog_id', 'deliveryloghub_id'])->keyBy('id');
        $trips = [];
        $cancel = [];
        foreach ($waiting as $e) {
            $row = $rows[(int) substr($e->source, 5)] ?? null;
            $tripId = $row ? (int) ($row->deliveryloghub_id ?: $row->deliverylog_id) : 0;
            if (! $tripId) {
                continue;
            }
            $sea = $trips[$tripId] ??= (($t = Deliverylog::query()->find($tripId)) ? Hooks::isSeaTrip($t) : false);
            if ($sea) {
                $cancel[$tripId][] = $e->id;
            }
        }
        $n = collect($cancel)->flatten()->count();
        $this->info('waiting: '.$waiting->count().' · on sea trips: '.$n.' (trips: '.implode(', ', array_keys($cancel)).')');
        if ($this->option('dry') || ! $n) {
            return self::SUCCESS;
        }
        $done = ConnectorEvent::query()->whereKey(collect($cancel)->flatten()->all())->where('state', 'trip')
            ->update(['state' => 'cancelled', 'message' => 'Sea trip: the sea statuses tell the trip', 'updated_at' => now()]);
        $this->info('cancelled: '.$done);

        return self::SUCCESS;
    }
}
