<?php

namespace App\Filament\Warehouse\Resources\Invoiceissues\Pages;

use App\Filament\Shared\Widgets\ModuleBoard;
use App\Filament\Warehouse\Resources\Invoiceissues\InvoiceissueResource;
use App\Models\Boxissue;
use App\Models\Consolidator;
use App\Models\Container;
use App\Models\Invoice;
use App\Models\Invoiceissue;
use App\Services\EmailService;
use Filament\Actions\CreateAction;
use Filament\Forms\Components\FileUpload;
use Filament\Forms\Components\MarkdownEditor;
use Filament\Forms\Components\Select;
use Filament\Forms\Components\TextInput;
use Filament\Notifications\Notification;
use Filament\Resources\Pages\ListRecords;
use Illuminate\Support\Facades\Auth;
use Illuminate\Support\Facades\Log;
use Livewire\Attributes\On;

class ListInvoiceissues extends ListRecords
{
    protected static string $resource = InvoiceissueResource::class;

    protected function getHeaderActions(): array
    {
        return [
            // Part 72: take the NEW mark off every new issue at once
            \Filament\Actions\Action::make('seenAll')->label('✓ Mark all seen')->color('gray')
                ->visible(fn () => \App\Support\Boxes\DamageIssues::newCount() > 0)
                ->action(function () {
                    $n = \App\Support\Boxes\DamageIssues::seenAll(auth()->user());
                    \Filament\Notifications\Notification::make()->title($n.' marked seen')->success()->send();
                }),
            CreateAction::make()
                ->createAnother(false)
                ->successNotification(null)
                ->label('Create Invoice Issue')
                ->slideOver()
                ->schema([
                    Select::make('container_id')
                        ->label('Container')
                        ->options(function () {
                            return Container::where('is_active', true)
                                ->where('warehouse_id', Auth::user()->warehouse_id)
                                ->pluck('container_no', 'id');
                        })
                        ->searchable()
                        ->required(),
                    TextInput::make('invoice')
                        ->label('Invoice Number')
                        ->required(),
                    Select::make('boxissue_id')
                        ->label('Box Issue')
                        ->options(function () {
                            return Boxissue::pluck('issue_type', 'id');
                        })
                        ->required()
                        ->searchable(),
                    MarkdownEditor::make('remarks')
                        ->columnSpanFull(),
                    FileUpload::make('attachment_pic')
                        ->label('Attachment')
                        ->uploadingMessage('Uploading attachment...')
                        ->multiple()
                        ->image()
                        ->disk('public')
                        ->directory('invoiceissue-attachments')
                      //  ->visibility('private')
                        ->required()
                        ->maxSize(5120), // 5MB
                ])
                ->action(function (array $data): void {

                    $exists = Invoice::where('container_id', $data['container_id'])
                        ->where('invoice', $data['invoice'])
                        ->exists();
                    // the box of that container: two boxes can share a number (board 57)
                    $invoice_id = Invoice::where('container_id', $data['container_id'])->where('invoice', $data['invoice'])
                        ->value('id');

                    if ($exists) {
                        $record = Invoiceissue::create([
                            'invoice_id' => $invoice_id,
                            'container_id' => $data['container_id'],
                            'invoice' => $data['invoice'],
                            'remarks' => $data['remarks'],
                            'boxissue_id' => $data['boxissue_id'],
                            'attachment_pic' => $data['attachment_pic'],
                            'user_id' => Auth::user()->id,
                        ]);

                        Notification::make()
                            ->title('Success')
                            ->body('Invoice issue created successfully.')
                            ->success()
                            ->send();
                        // Send email notification
                        $emailService = app(EmailService::class);

                        // Load relationships for email body
                        $record->load(['container', 'boxissue', 'invdata']);

                        // Build email body
                        $body = implode("\n", [
                            'A new invoice issue has been submitted.',
                            '',
                            '─────────────────────────────',
                            'Invoice Number : '.$record->invoice,
                            'Container No   : '.$record->container->container_no,
                            'Box Issue      : '.$record->boxissue->issue_type,
                            'Remarks        : '.($record->remarks ?? 'N/A'),
                            'Created By     : '.Auth::user()->name,
                            'Created At     : '.now()->format('d M Y, h:i A'),
                            '─────────────────────────────',
                            '',
                            'Please log in to review this issue.',
                        ]);
                        $attachments = [];
                        if (! empty($data['attachment_pic'])) {

                            foreach ($data['attachment_pic'] as $file) {

                                $filePath = storage_path('app/public/'.$file);

                                Log::info('Checking attachment', [
                                    'path' => $filePath,
                                    'exists' => file_exists($filePath),
                                ]);

                                if (file_exists($filePath)) {
                                    $attachments[] = $filePath; // ONLY STRING PATH
                                }
                            }
                            //   dd($attachments);

                        }

                        $consolidatoremail = Consolidator::where('code', $record->invdata->location_code)->first();
                        // Send the email
                        $emailService->send(
                            to: config('mail.invoice_issue_recipient', $consolidatoremail->email),
                            subject: 'New Invoice Issue - '.$record->invoice.' ['.$record->container->container_no.']',
                            record: $record,
                            attachments: $attachments,
                            cleanup: false,
                        );
                    } else {
                        Notification::make()
                            ->title('Error')
                            ->body('No matching invoice found for the given container and invoice number.')
                            ->danger()
                            ->send();
                    }

                    // $record->load(['container', 'boxissue']);

                }),
        ];
    }

    /** An issue was resolved from the widget: redraw the table so its Resolved switch shows it. */
    #[On('issue-resolved')]
    public function refreshAfterResolve(): void {}

    protected function getHeaderWidgets(): array
    {
        return [
            ModuleBoard::make(['board' => 'issues', 'resource' => InvoiceissueResource::class]),
        ];
    }
}
