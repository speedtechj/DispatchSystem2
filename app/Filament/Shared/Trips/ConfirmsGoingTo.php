<?php

namespace App\Filament\Shared\Trips;

use App\Support\Trips\GoingTo;
use Filament\Actions\Action;
use Filament\Forms\Components\TextInput;
use Illuminate\Support\Facades\Auth;
use Illuminate\Support\HtmlString;

/**
 * Part 91 (board 126): Edit trip asks before "Going To" changes (all boxes of the trip move),
 * needs a reason, and writes it down. Cancel changes nothing.
 */
trait ConfirmsGoingTo
{
    public bool $goingToOk = false;

    public ?string $goingToWhy = null;

    /** Part 91b: the route when the trip becomes Direct (null = no route). */
    public ?int $goingToRoute = null;

    protected ?int $goingToFrom = null;

    /** Call from beforeSave(): stops the save and asks first when Going To changed. */
    protected function askBeforeGoingTo(): void
    {
        $from = (int) $this->record->getOriginal('assigned_to');
        $to = (int) ($this->data['assigned_to'] ?? 0);
        $this->goingToFrom = $from;
        if (! GoingTo::ready() || $from === $to || ! $to || $this->goingToOk) {
            return;
        }
        $this->mountAction('confirmGoingTo');
        $this->halt();
    }

    /** Call from afterSave(): set the route, then write it down once the boxes moved. */
    protected function noteGoingTo(): void
    {
        $to = (int) $this->record->assigned_to;
        if ($this->goingToOk && $this->goingToFrom !== null && $this->goingToFrom !== $to) {
            // Part 91b: Direct gets the route picked (or none); a partner hub has no route
            if (\App\Support\Warehouses\Routes::tripColumn()) {
                $direct = $to === (int) $this->record->logistichub_id;
                $route = $direct && $this->goingToRoute && \App\Support\Warehouses\Routes::find($this->routeWarehouse(), $this->goingToRoute) ? $this->goingToRoute : null;
                $this->record->forceFill(['route_id' => $route])->saveQuietly();
            }
            GoingTo::record($this->record, $this->goingToFrom, $to, (string) $this->goingToWhy, Auth::user());
        }
        $this->goingToOk = false;
        $this->goingToWhy = null;
        $this->goingToRoute = null;
    }

    /** The warehouse whose routes apply (the office user's, else the trip maker's). */
    protected function routeWarehouse(): ?int
    {
        return Auth::user()?->warehouse_id ?: \App\Models\User::whereKey($this->record->user_id)->value('warehouse_id');
    }

    protected function toDirect(): bool
    {
        return (int) ($this->data['assigned_to'] ?? 0) === (int) $this->record->logistichub_id;
    }

    public function confirmGoingToAction(): Action
    {
        return Action::make('confirmGoingTo')
            ->modalHeading(fn () => 'Change where Trip '.$this->record->trip_number.' goes?')
            ->modalDescription(function () {
                $c = GoingTo::counts($this->record);
                $from = GoingTo::label($this->record, (int) $this->record->getOriginal('assigned_to'));
                $to = GoingTo::label($this->record, (int) ($this->data['assigned_to'] ?? 0));

                return new HtmlString('<b>'.e($from).'</b> → <b>'.e($to).'</b><br><span style="color:#c0392b;font-weight:700">All '.$c['boxes'].' '.str('box')->plural($c['boxes']).' of this trip move to '.e($to).'.</span>'
                    .'<br><small>'.($c['delivered'] ? $c['delivered'].' already delivered stay delivered. ' : '').'The trip number stays '.e($this->record->trip_number).'.</small>');
            })
            ->schema(fn () => array_values(array_filter([
                // Part 91b: becoming Direct → which route (same routes as New trip › Direct to customers)
                $this->toDirect() && \App\Support\Warehouses\Routes::tripColumn() && \App\Support\Warehouses\Routes::has($this->routeWarehouse())
                    ? \Filament\Forms\Components\Select::make('route')->label('Route (direct to customers)')
                        ->options(\App\Support\Warehouses\Routes::of($this->routeWarehouse())->where('is_active', true)->pluck('name', 'id'))
                        ->placeholder('No route (Direct to customers)')->helperText('Optional, like New trip › Direct to customers.')
                    : null,
                TextInput::make('why')->label('Why')->required()->maxLength(200),
            ])))
            ->modalSubmitActionLabel(fn () => 'Yes, move '.GoingTo::counts($this->record)['boxes'].' boxes')
            ->color('warning')
            ->action(function (array $data): void {
                $this->goingToOk = true;
                $this->goingToWhy = $data['why'];
                $this->goingToRoute = isset($data['route']) ? (int) $data['route'] : null;
                $this->save();
            });
    }
}
