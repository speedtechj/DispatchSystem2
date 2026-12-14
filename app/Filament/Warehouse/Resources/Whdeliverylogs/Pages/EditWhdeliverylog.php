<?php

namespace App\Filament\Warehouse\Resources\Whdeliverylogs\Pages;

use App\Filament\Warehouse\Resources\Whdeliverylogs\WhdeliverylogResource;
use App\Support\Transfers\TransferPrint;
use App\Support\Transfers\Transfers;
use Filament\Actions\Action;
use Filament\Actions\ActionGroup;
use Filament\Actions\DeleteAction;
use Filament\Notifications\Notification;
use Filament\Resources\Pages\EditRecord;
use Filament\Schemas\Components\Section;
use Filament\Schemas\Components\View;
use Filament\Schemas\Schema;
use Illuminate\Contracts\Support\Htmlable;
use Illuminate\Support\Facades\Auth;

/** Part 97 (board 132d): the trip on top (status, 4 numbers), the form folded under “✎ Edit details”, then Boxes on this trip. */
class EditWhdeliverylog extends EditRecord
{
    protected static string $resource = WhdeliverylogResource::class;

    public function getHeading(): string|Htmlable
    {
        return '';
    }

    public function getTitle(): string|Htmlable
    {
        return 'Trip '.$this->record->trip_number;
    }

    protected function getHeaderActions(): array
    {
        return [
            Action::make('printTrip')->label('🖨 Print…')->color('warning')
                ->modalHeading(fn () => 'Print · Trip '.$this->record->trip_number)->modalWidth('2xl')
                ->modalSubmitAction(false)->modalCancelActionLabel('Close')
                ->modalContent(fn () => view('filament.transfers.print-window', TransferPrint::windowData(Transfers::find($this->record->id)))),
            ActionGroup::make([
                \App\Filament\Warehouse\Resources\Whdeliverylogs\TruckHereAction::make(),
                DeleteAction::make()
                    ->before(function (DeleteAction $action): void {
                        $trip = $this->record;

                        if ($trip->whtripinvoices()->exists()) {
                            Notification::make()
                                ->title('This trip still has invoices')
                                ->body('Remove its invoices first, then delete the trip.')
                                ->danger()
                                ->send();

                            $action->cancel();
                        }
                    }),
            ]),
        ];
    }

    public function content(Schema $schema): Schema
    {
        return $schema->components([
            View::make('filament.transfers.edit-head')->viewData(function () {
                $t = Transfers::find($this->record->id);

                return ['trip' => $t, 'stage' => Transfers::stage($t), 'late' => Transfers::lateText($t), 'driver' => Transfers::driver($t),
                    'why' => Transfers::why($t), 'places' => Transfers::places($t), 'missing' => $t ? (int) $t->boxes_loaded - (int) $t->boxes_done : 0,
                    'back' => WhdeliverylogResource::getUrl('index')];
            }),
            Section::make('✎ Edit details')
                ->description(fn () => collect([
                    $this->record->truck?->plate_no ? 'Truck '.$this->record->truck->plate_no : null,
                    $this->record->warehouse?->name ? 'To '.$this->record->warehouse->name : null,
                    'Departure '.($this->record->departure_date?->format('M j, Y') ?? '—'),
                    'Delivery '.($this->record->delivery_date?->format('M j, Y') ?? '—'),
                ])->filter()->join(' · '))
                ->collapsible()->collapsed()->compact()
                ->schema([$this->getFormContentComponent()]),
            $this->getRelationManagersContentComponent(),
        ]);
    }

    protected function mutateFormDataBeforeSave(array $data): array
    {
        $data['user_whid'] = Auth::user()->warehouse_id;

        return $data;

    }

    protected function getCancelFormAction(): Action
    {
        return Action::make('cancel')
            ->label('Cancel')
            ->url($this->getResource()::getUrl('index'))
            ->color('gray');
    }
}
