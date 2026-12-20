<?php

namespace App\Filament\Tables;

use App\Support\Trips\TripDelete;
use Filament\Actions\BulkAction;
use Filament\Notifications\Notification;
use Illuminate\Support\Collection;
use Illuminate\Support\Facades\Auth;
use Illuminate\Support\HtmlString;

/**
 * Part 117 (board 149): the old bulk Delete for trips, but it only deletes empty trips
 * (same rules as Part 114: no boxes, photos, cross-dock, sent status, not locked). Trips with something on them stay.
 */
class EmptyTripsBulkDelete
{
    public static function make(): BulkAction
    {
        return BulkAction::make('deleteEmptyTrips')
            ->label('Delete selected')
            ->icon('heroicon-o-trash')
            ->color('danger')
            ->requiresConfirmation()
            ->modalHeading(function (Collection $records): string {
                $n = TripDelete::split($records)['empty']->count();

                return $n > 0 ? 'Delete '.$n.' empty '.str('trip')->plural($n).'?' : 'None of the '.$records->count().' trips is empty';
            })
            ->modalDescription(fn (Collection $records): HtmlString => static::describe($records))
            ->modalSubmitActionLabel(function (Collection $records): string {
                $n = TripDelete::split($records)['empty']->count();

                return $n > 0 ? 'Delete '.$n.' empty '.str('trip')->plural($n) : 'OK';
            })
            ->action(function (Collection $records): void {
                [$done, $kept] = TripDelete::bulk($records, Auth::user());
                if ($done === 0) {
                    Notification::make()->title('None of the '.$records->count().' trips is empty. Nothing was deleted.')->warning()->send();

                    return;
                }
                Notification::make()
                    ->title($done.' empty '.str('trip')->plural($done).' deleted')
                    ->body($kept ? count($kept).' kept (not empty): '.e(implode(', ', array_slice(array_keys($kept), 0, 10))).(count($kept) > 10 ? ' …' : '') : null)
                    ->success()->send();
            })
            ->deselectRecordsAfterCompletion();
    }

    protected static function describe(Collection $records): HtmlString
    {
        ['empty' => $empty, 'kept' => $kept] = TripDelete::split($records);
        $list = fn (array $a): string => e(implode(', ', array_slice($a, 0, 10))).(count($a) > 10 ? ' and '.(count($a) - 10).' more' : '');
        $html = '';
        if ($empty->isNotEmpty()) {
            $html .= '<div>✓ <b>'.$list($empty->map(fn ($t) => TripDelete::number($t))->all()).'</b>: no boxes, no status sent · will be deleted</div>';
        }
        if ($kept) {
            $lines = [];
            foreach (array_slice($kept, 0, 10, true) as $no => $why) {
                $lines[] = e($no).' · '.e(strtolower($why));
            }
            $html .= '<div style="margin-top:8px;padding:8px 10px;border-radius:10px;background:#fff4c6;color:#7a5a00">⚠ <b>'.count($kept).' '.str('trip')->plural(count($kept)).' '.(count($kept) === 1 ? 'is' : 'are').' kept</b> (not empty): '
                .implode(' · ', $lines).(count($kept) > 10 ? ' …' : '').'</div>';
        }
        $html .= '<div style="margin-top:8px;font-size:12px;opacity:.7">A trip with boxes, photos or a sent status is never deleted here.</div>';

        return new HtmlString($html);
    }
}
