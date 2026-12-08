<?php

namespace App\Console\Commands;

use App\Models\User;
use App\Support\Boxes\Holds;
use Filament\Actions\Action;
use Filament\Notifications\Notification;
use Illuminate\Console\Command;

/** Part 65: every morning, tell the office which holds end today or are past (Release, Extend or Picked up). */
class HoldsDue extends Command
{
    protected $signature = 'holds:due';

    protected $description = 'Tell the office which box holds end today or are past';

    public function handle(): int
    {
        if (! Holds::ready()) {
            return self::SUCCESS;
        }
        $due = Holds::dueQuery()->with('container:id,warehouse_id')->get();
        if ($due->isEmpty()) {
            $this->info('No hold ends today.');

            return self::SUCCESS;
        }
        $users = User::with('panelcategory')->get()->filter(fn (User $u) => in_array($u->panelcategory?->code, ['adm', 'whse'], true));
        $sent = 0;
        foreach ($users as $u) {
            $admin = $u->panelcategory?->code === 'adm';
            $mine = $admin ? $due : $due->filter(fn ($h) => (int) $h->container?->warehouse_id === (int) $u->warehouse_id);
            if ($mine->isEmpty()) {
                continue;
            }
            Notification::make()
                ->title($mine->count().' '.str('hold')->plural($mine->count()).' end today or are past')
                ->body($mine->take(5)->pluck('invoice')->join(', ').($mine->count() > 5 ? ' …' : '').'. Release, extend or picked up.')
                ->icon('heroicon-o-pause-circle')->warning()
                ->actions([Action::make('open')->label('Open Box issues')->url(url(($admin ? '' : '/warehouse').'/invoiceissues'))])
                ->sendToDatabase($u);
            $sent++;
        }
        $this->info($due->count().' due · told '.$sent.' people');

        return self::SUCCESS;
    }
}
