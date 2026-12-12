<?php

namespace App\Filament\Shared\Trips;

use App\Models\Deliverylog;
use App\Support\Deliveries\GalleryPhotos;
use App\Support\Deliveries\OfficeDelivery;
use App\Support\Photos\Storage\PhotoFolders;
use DomainException;
use Filament\Actions\Action;
use Filament\Facades\Filament;
use Filament\Forms\Components\CheckboxList;
use Filament\Forms\Components\DateTimePicker;
use Filament\Forms\Components\FileUpload;
use Filament\Forms\Components\Radio;
use Filament\Forms\Components\Select;
use Filament\Forms\Components\TextInput;
use Filament\Notifications\Notification;
use Filament\Schemas\Components\Utilities\Get;
use Illuminate\Support\Carbon;
use Illuminate\Support\Facades\Auth;

/**
 * Part 86 (board 122): on the trip page, for the office (Admin and Warehouse) when the driver calls:
 * "Allow gallery photos" (and Turn off), and "Mark delivered for the driver".
 */
trait TripDeliveryActions
{
    protected function officeCanHelpDriver(): bool
    {
        return in_array(Filament::getCurrentPanel()?->getId(), ['admin', 'warehouse'], true);
    }

    protected function tripOnTheRoad(Deliverylog $trip): bool
    {
        return (bool) $trip->is_active && $trip->taken_at && ! $trip->back_at;
    }

    /** @return Action[] */
    protected function driverHelpActions(): array
    {
        if (! $this->officeCanHelpDriver() || ! GalleryPhotos::ready()) {
            return [];
        }

        return [$this->allowGalleryAction(), $this->turnOffGalleryAction(), $this->markForDriverAction()];
    }

    protected function why(): array
    {
        return [
            Select::make('why')->label('Why')->options(array_combine(GalleryPhotos::REASONS, GalleryPhotos::REASONS))
                ->default(GalleryPhotos::REASONS[0])->required()->live(),
            TextInput::make('other')->label('Say why')->maxLength(140)
                ->visible(fn (Get $get) => $get('why') === 'Other')->required(fn (Get $get) => $get('why') === 'Other'),
        ];
    }

    protected function whyText(array $data): string
    {
        return $data['why'] === 'Other' ? trim((string) ($data['other'] ?? '')) ?: 'Other' : $data['why'];
    }

    protected function allowGalleryAction(): Action
    {
        return Action::make('allowGallery')
            ->label('🖼 Allow gallery photos')->color('warning')
            ->visible(fn () => $this->tripOnTheRoad($this->record) && ! GalleryPhotos::active($this->record))
            ->modalHeading(fn () => 'Allow gallery photos · Trip '.$this->record->trip_number.(($d = OfficeDelivery::driverOf($this->record)) ? ' · '.$d->first_name : ''))
            ->modalDescription('For when the driver called: the app logged out or had no signal, and the photos were taken with the phone camera.')
            ->schema(fn () => [
                Radio::make('length')->label('For how long')->options(GalleryPhotos::LENGTHS)->default('eod')->inline()->required(),
                Radio::make('which')->label('Boxes')->options(['all' => 'All boxes of the trip ('.count(OfficeDelivery::options($this->record)).' left)', 'pick' => 'Pick boxes…'])
                    ->default('all')->inline()->required()->live(),
                CheckboxList::make('boxes')->label('Which boxes')->options(fn () => OfficeDelivery::options($this->record))
                    ->searchable()->columns(2)->visible(fn (Get $get) => $get('which') === 'pick')->required(fn (Get $get) => $get('which') === 'pick'),
                ...$this->why(),
            ])
            ->modalSubmitActionLabel('Allow')
            ->action(function (array $data): void {
                $a = GalleryPhotos::allow($this->record, Auth::user(), $data['length'], $data['which'] === 'pick' ? ($data['boxes'] ?? []) : null, $this->whyText($data));
                Notification::make()->title('Gallery photos allowed until '.$a->until->format('g:i A'))->body('The driver sees “From gallery” in Proof of delivery.')->success()->send();
            });
    }

    protected function turnOffGalleryAction(): Action
    {
        return Action::make('turnOffGallery')
            ->label('Turn off gallery photos')->color('gray')
            ->visible(fn () => (bool) GalleryPhotos::active($this->record))
            ->requiresConfirmation()->modalHeading('Turn off gallery photos?')
            ->modalDescription('The driver goes back to the camera only.')
            ->action(function (): void {
                GalleryPhotos::turnOff($this->record, Auth::user());
                Notification::make()->title('Gallery photos turned off')->success()->send();
            });
    }

    protected function markForDriverAction(): Action
    {
        return Action::make('markForDriver')
            ->label('Mark delivered for the driver')->color('gray')->icon('heroicon-m-check-badge')
            ->visible(fn () => (bool) $this->record->is_active && $this->record->taken_at && OfficeDelivery::options($this->record) !== [])
            ->modalHeading('Mark delivered for the driver')
            ->modalDescription('When the driver could not use the app. Add what the driver sent: the photos, the time, who received it.')
            ->schema(fn () => [
                CheckboxList::make('boxes')->label('Boxes')->options(fn () => OfficeDelivery::options($this->record))
                    ->searchable()->columns(2)->required(),
                DateTimePicker::make('at')->label('Delivered at')->seconds(false)->native(false)
                    ->default(now()->startOfMinute())->maxDate(now())->required(),
                TextInput::make('received_by')->label('Received by')->maxLength(120),
                FileUpload::make('photos')->label('Photos the driver sent')->image()->multiple()->maxFiles(10)->required()
                    ->disk('public')->directory(fn () => PhotoFolders::dir('delivery', 'office-'.$this->record->trip_number))->visibility('private'),
                ...$this->why(),
            ])
            ->modalSubmitActionLabel('✓ Mark delivered')
            ->action(function (array $data, Action $action): void {
                try {
                    $n = OfficeDelivery::markForDriver($this->record, array_map('intval', $data['boxes'] ?? []), Carbon::parse($data['at']),
                        array_values((array) $data['photos']), $data['received_by'] ?? null, $this->whyText($data), Auth::user());
                } catch (DomainException $e) {
                    Notification::make()->title($e->getMessage())->warning()->send();
                    $action->halt();

                    return;
                }
                Notification::make()->title($n.' '.str('box')->plural($n).' marked delivered')->body('Delivered status goes to the consolidator with the delivery time.')->success()->send();
            });
    }
}
