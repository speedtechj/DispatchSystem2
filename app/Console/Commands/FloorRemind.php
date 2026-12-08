<?php

namespace App\Console\Commands;

use App\Models\User;
use App\Support\Inventory\FloorReasons;
use Filament\Actions\Action;
use Filament\Notifications\Notification;
use Illuminate\Console\Command;

/**
 * Part 66: every morning, tell the office and each warehouse how many boxes are “on the floor” only in the system:
 * no scan in 30+ days, or left on a trip that is over. They open Inventory › Why on floor.
 */
class FloorRemind extends Command
{
    protected $signature = 'floor:remind';

    protected $description = 'Remind the office about boxes with no scan in 30+ days or left on closed trips';

    public function handle(): int
    {
        FloorReasons::flush();
        $users = User::with('panelcategory')->where(fn ($q) => $q->where('is_active', true)->orWhereNull('is_active'))->get()->filter(fn (User $u) => in_array($u->panelcategory?->code, ['adm', 'whse'], true));
        $sent = 0;
        $memo = [];
        foreach ($users as $u) {
            $admin = $u->panelcategory?->code === 'adm';
            $wid = $admin ? null : ($u->warehouse_id ?: null);
            if (! $admin && ! $wid) {
                continue;
            }
            $c = $memo[$wid ?? 'all'] ??= FloorReasons::counts($wid);
            $old = $c['old'] ?? 0;
            $trip = $c['trip'] ?? 0;
            $nowh = $c['nowh'] ?? 0;
            if ($old + $trip + $nowh === 0) {
                continue;
            }
            $parts = array_filter([
                $old ? $old.' with no scan in 30+ days' : null,
                $trip ? $trip.' left on trips that are over' : null,
                $nowh ? $nowh.' with no warehouse' : null,
            ]);
            Notification::make()
                ->title('Inventory check: '.($old + $trip + $nowh).' '.str('box')->plural($old + $trip + $nowh).' may not be on the floor')
                ->body(implode(' · ', $parts).'. Open Why on floor to fix them.')
                ->icon('heroicon-o-archive-box')->warning()
                ->actions([Action::make('open')->label('Open Why on floor')->url(url(($admin ? '' : '/warehouse').'/inventories'))])
                ->sendToDatabase($u);
            $sent++;
        }
        $this->info('Told '.$sent.' people');

        return self::SUCCESS;
    }
}
