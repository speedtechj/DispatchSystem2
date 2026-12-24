<?php

namespace App\Filament\Shared\Trips;

use App\Models\Deliverylog;
use App\Support\Deliveries\GalleryPhotos;
use App\Support\Deliveries\OfficeDelivery;
use Filament\Actions\Action;
use Filament\Facades\Filament;
use Filament\Forms\Components\CheckboxList;
use Filament\Forms\Components\Radio;
use Filament\Forms\Components\Select;
use Filament\Forms\Components\TextInput;
use Filament\Notifications\Notification;
use Filament\Schemas\Components\Utilities\Get;
use Illuminate\Support\Facades\Auth;

/**
 * Part 86/88 (board 122): "Allow gallery photos" and "Turn off" for a trip, when the driver calls
 * (the app logged out or had no signal). On the Edit trip page and in the trip's panel in Trips.
 */
class GalleryActions
{
    /** Admin and Warehouse, and (Part 142, board 167) partner hubs and company hubs for their own trips, while the trip is on the road. */
    public static function canHelp(): bool
    {
        return GalleryPhotos::ready() && in_array(Filament::getCurrentPanel()?->getId(), ['admin', 'warehouse', 'company'], true);
    }

    /** Part 142: in the company page only the trips of the person's own hub (made by it, or delivered by it). */
    public static function ownsTrip(?Deliverylog $trip): bool
    {
        if (! $trip) {
            return false;
        }
        if (Filament::getCurrentPanel()?->getId() !== 'company') {
            return true;
        }
        $hub = Auth::user()?->logistichub_id;

        return $hub && in_array((int) $hub, [(int) $trip->logistichub_id, (int) $trip->assigned_to], true);
    }

    public static function onTheRoad(?Deliverylog $trip): bool
    {
        return $trip && (bool) $trip->is_active && $trip->taken_at && ! $trip->back_at;
    }

    /** The trip's panel shows the box, or the yellow bar when it is on. */
    public static function show(?Deliverylog $trip): bool
    {
        return static::canHelp() && static::onTheRoad($trip) && static::ownsTrip($trip);
    }

    public static function allow(): Action
    {
        return Action::make('allowGallery')
            ->label('🖼 Allow gallery photos')->color('warning')
            ->visible(fn (Deliverylog $record) => static::show($record) && ! GalleryPhotos::active($record))
            ->modalHeading(fn (Deliverylog $record) => 'Allow gallery photos · Trip '.$record->trip_number.(($d = OfficeDelivery::driverOf($record)) ? ' · '.$d->first_name : ''))
            ->modalDescription('For when the driver called: the app logged out or had no signal, and the photos were taken with the phone camera.')
            ->schema(fn (Deliverylog $record) => [
                Radio::make('length')->label('For how long')->options(GalleryPhotos::LENGTHS)->default('eod')->inline()->required(),
                Radio::make('which')->label('Boxes')->options(['all' => 'All boxes of the trip ('.count(OfficeDelivery::options($record)).' left)', 'pick' => 'Pick boxes…'])
                    ->default('all')->inline()->required()->live(),
                CheckboxList::make('boxes')->label('Which boxes')->options(fn () => OfficeDelivery::options($record))
                    ->searchable()->columns(2)->visible(fn (Get $get) => $get('which') === 'pick')->required(fn (Get $get) => $get('which') === 'pick'),
                Select::make('why')->label('Why')->options(array_combine(GalleryPhotos::REASONS, GalleryPhotos::REASONS))
                    ->default(GalleryPhotos::REASONS[0])->required()->live(),
                TextInput::make('other')->label('Say why')->maxLength(140)
                    ->visible(fn (Get $get) => $get('why') === 'Other')->required(fn (Get $get) => $get('why') === 'Other'),
            ])
            ->modalSubmitActionLabel('Allow')
            ->action(function (array $data, Deliverylog $record): void {
                if (! static::show($record)) {
                    return;
                }
                $why = $data['why'] === 'Other' ? (trim((string) ($data['other'] ?? '')) ?: 'Other') : $data['why'];
                $a = GalleryPhotos::allow($record, Auth::user(), $data['length'], $data['which'] === 'pick' ? ($data['boxes'] ?? []) : null, $why);
                Notification::make()->title('Gallery photos allowed until '.$a->until->format('g:i A'))->body('The driver sees “From gallery” in Proof of delivery.')->success()->send();
            });
    }

    public static function turnOff(): Action
    {
        return Action::make('turnOffGallery')
            ->label('Turn off')->color('gray')
            ->visible(fn (Deliverylog $record) => static::canHelp() && static::ownsTrip($record) && GalleryPhotos::active($record) !== null)
            ->requiresConfirmation()->modalHeading('Turn off gallery photos?')
            ->modalDescription('The driver goes back to the camera only.')
            ->action(function (Deliverylog $record): void {
                if (! static::canHelp() || ! static::ownsTrip($record)) {
                    return;
                }
                GalleryPhotos::turnOff($record, Auth::user());
                Notification::make()->title('Gallery photos turned off')->success()->send();
            });
    }
}
