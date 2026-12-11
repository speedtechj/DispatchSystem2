<?php

namespace App\Filament\Shared\Mail;

use App\Models\Mail\DamageEmail;
use App\Models\Unmanifested;
use App\Support\Mail\DamageEmails;
use Filament\Actions\Action;
use Filament\Forms\Components\Textarea;
use Filament\Forms\Components\TextInput;
use Filament\Notifications\Notification;
use Filament\Tables\Columns\TextColumn;
use Illuminate\Support\Facades\Auth;

/** Part 78 (board 117): the "Email" column of Unmanifested and its buttons (email to the container's consolidator). */
class UnmanifestedEmailActions
{
    public static function column(): TextColumn
    {
        return TextColumn::make('unm_email')->label('Email')->placeholder('—')->badge()->wrap()
            ->getStateUsing(fn (Unmanifested $r) => DamageEmails::label(DamageEmails::latestForUnm($r->id))[0] ?? null)
            ->color(fn (Unmanifested $r) => DamageEmails::label(DamageEmails::latestForUnm($r->id))[1] ?? 'gray')
            ->tooltip(fn (Unmanifested $r) => ($e = DamageEmails::latestForUnm($r->id)) ? trim(($e->to ? 'To '.$e->to : '').($e->error ? ' · '.$e->error : '')) : null);
    }

    /** @return array<int, Action> */
    public static function actions(): array
    {
        $e = fn (Unmanifested $r): ?DamageEmail => DamageEmails::latestForUnm($r->id);

        return [
            Action::make('unmSendNow')->label('Send now')->icon('heroicon-o-paper-airplane')->color('info')
                ->visible(fn (Unmanifested $r) => $e($r)?->state === 'hold')
                ->action(fn (Unmanifested $r) => static::done(DamageEmails::send($e($r), Auth::user()), $e($r))),
            Action::make('unmCancel')->label('Cancel email')->icon('heroicon-o-x-mark')->color('gray')->requiresConfirmation()
                ->visible(fn (Unmanifested $r) => in_array($e($r)?->state, ['hold', 'check'], true))
                ->action(function (Unmanifested $r) use ($e) {
                    DamageEmails::cancel($e($r), Auth::user());
                    Notification::make()->title('Email cancelled')->success()->send();
                }),
            Action::make('unmReview')->label('Review & send')->icon('heroicon-o-envelope')->color('warning')
                ->visible(fn (Unmanifested $r) => $e($r)?->state === 'check')
                ->modalHeading(fn (Unmanifested $r) => 'Unmanifested box '.$r->invoice)->modalSubmitActionLabel('Send email')->modalWidth('2xl')
                ->fillForm(function (Unmanifested $r) use ($e) {
                    $row = $e($r);
                    $m = DamageEmails::composeUnm($r, $row->consolidator_id);

                    return ['to' => $row->to, 'subject' => $m['subject'], 'body' => $m['body']];
                })
                ->schema([
                    TextInput::make('to')->label('To')->required(),
                    TextInput::make('subject')->required()->maxLength(250),
                    Textarea::make('body')->label('Email')->rows(12)->required(),
                ])
                ->action(function (Unmanifested $r, array $data) use ($e) {
                    $row = $e($r);
                    $row->update(['to' => $data['to']]);
                    static::done(DamageEmails::send($row, Auth::user(), ['subject' => $data['subject'], 'body' => $data['body'], 'writer' => 'template']), $row->fresh());
                }),
            Action::make('unmRetry')->label('Try again')->icon('heroicon-o-arrow-path')->color('danger')
                ->visible(fn (Unmanifested $r) => $e($r)?->state === 'failed')
                ->action(fn (Unmanifested $r) => static::done(DamageEmails::send($e($r), Auth::user()), $e($r))),
        ];
    }

    protected static function done(bool $ok, ?DamageEmail $row): void
    {
        $row = $row?->fresh();
        $ok ? Notification::make()->title('Email sent to '.$row?->to)->success()->send()
            : Notification::make()->title('Not sent')->body($row?->error)->danger()->send();
    }
}
