<?php

namespace App\Console\Commands;

use App\Models\Connectors\ConnectorEvent;
use App\Models\Deliverylog;
use App\Models\Tripinvoice;
use App\Support\Connectors\Codes;
use App\Support\Connectors\Recorder;
use Illuminate\Console\Command;

/**
 * Part 158 (once): boxes whose newest status in the consolidator CMS is "Returned to warehouse" (sent when Release
 * took them off a trip) while they are loaded on a trip again (put back, reopened or a second trip).
 * The return is undone: not sent yet = cancelled; sent = the box goes back to its status before.
 * Prints box numbers and trips only.
 */
class ConnectorsFixReturned extends Command
{
    protected $signature = 'connectors:fix-returned {--dry : only list}';

    protected $description = 'Undo "Returned to warehouse" for boxes that are on a trip again (Part 158)';

    public function handle(): int
    {
        if (! Recorder::ready()) {
            $this->info('connectors not set up');

            return self::SUCCESS;
        }
        $ids = ConnectorEvent::query()->where('code', 'ds.return_to_warehouse')->whereNull('corrects')->whereNull('undone_by')
            ->whereIn('state', ['hold', 'trip', 'ready', 'busy', 'retry', 'sent', 'saved'])->distinct()->pluck('invoice_id')->filter();
        $todo = [];
        foreach ($ids as $invId) {
            $wrong = Recorder::wrongReturn((int) $invId);
            if (! $wrong) {
                continue; // a later status went: their newest is not the return
            }
            // on a trip again after the return: loaded, not delivered, on an open trip, added or loaded after it
            $row = Tripinvoice::query()->where('invoice_id', $invId)->where(fn ($q) => $q->where('is_loaded', true)->orWhere('is_loaded_hub', true))
                ->where(fn ($q) => $q->where('is_delivered', false)->orWhereNull('is_delivered'))
                ->where('updated_at', '>=', $wrong->created_at->copy()->subMinutes(2))
                ->latest('id')->first();
            $trip = $row ? Deliverylog::query()->whereKey($row->deliveryloghub_id ?: $row->deliverylog_id)->where('is_active', true)->first() : null;
            if (! $trip) {
                continue; // really back in the warehouse: the return is right
            }
            $prev = ConnectorEvent::query()->where('connector_link_id', $wrong->connector_link_id)->where('invoice_id', $invId)
                ->where('id', '<', $wrong->id)->whereNull('corrects')->whereNull('undone_by')->whereIn('state', ['saved', 'sent'])->latest('id')->first();
            $todo[] = [$wrong, $trip, $prev];
            $this->line(sprintf('  box %s · trip %s · %s · will show: %s', $wrong->invoice, $trip->trip_number,
                $wrong->sent_at || $wrong->state === 'saved' ? 'sent' : 'not sent yet',
                $prev ? (Codes::ALL[$prev->code][0] ?? $prev->code).($prev->place ? ' · '.$prev->place : '') : 'its status now'));
        }
        $this->info('returned to warehouse but on a trip again: '.count($todo));
        if ($this->option('dry') || ! $todo) {
            return self::SUCCESS;
        }
        $n = 0;
        foreach ($todo as [$wrong, $trip]) {
            try {
                Recorder::undo($wrong, null, 'Trip '.$trip->trip_number.': the box is on the trip (Release took it off by mistake)');
                $n++;
            } catch (\Throwable $e) {
                report($e);
                $this->warn('  box '.$wrong->invoice.': '.class_basename($e));
            }
        }
        $this->info('fixed: '.$n);

        return self::SUCCESS;
    }
}
