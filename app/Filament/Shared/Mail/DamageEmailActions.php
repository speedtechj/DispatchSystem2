<?php

namespace App\Filament\Shared\Mail;

use App\Models\Invoiceissue;
use App\Models\Mail\DamageEmail;
use App\Support\Mail\DamageEmails;
use Filament\Actions\Action;
use Filament\Forms\Components\Textarea;
use Filament\Forms\Components\TextInput;
use Filament\Notifications\Notification;
use Filament\Tables\Columns\TextColumn;
use Illuminate\Support\Facades\Auth;

/** Part 75 (board 112): the "Email" column of Invoice issues and its buttons. */
class DamageEmailActions
{
    public static function column(): TextColumn
    {
        return TextColumn::make('damage_email')->label('Email')->placeholder('—')->badge()->wrap()
            ->getStateUsing(fn (Invoiceissue $r) => DamageEmails::label(DamageEmails::latestFor($r->id))[0] ?? null)
            ->color(fn (Invoiceissue $r) => DamageEmails::label(DamageEmails::latestFor($r->id))[1] ?? 'gray')
            ->tooltip(fn (Invoiceissue $r) => ($e = DamageEmails::latestFor($r->id)) ? trim(($e->to ? 'To '.$e->to : '').($e->error ? ' · '.$e->error : '')) : null);
    }

    /** @return array<int, Action> */
    public static function actions(): array
    {
        $e = fn (Invoiceissue $r): ?DamageEmail => DamageEmails::latestFor($r->id);

        return [
            Action::make('dmgSendNow')->label('Send now')->icon('heroicon-o-paper-airplane')->color('info')
                ->visible(fn (Invoiceissue $r) => $e($r)?->state === 'hold')
                ->action(fn (Invoiceissue $r) => static::done(DamageEmails::send($e($r), Auth::user()), $e($r))),
            Action::make('dmgCancel')->label('Cancel email')->icon('heroicon-o-x-mark')->color('gray')->requiresConfirmation()
                ->visible(fn (Invoiceissue $r) => in_array($e($r)?->state, ['hold', 'check'], true))
                ->action(function (Invoiceissue $r) use ($e) {
                    DamageEmails::cancel($e($r), Auth::user());
                    Notification::make()->title('Email cancelled')->success()->send();
                }),
            Action::make('dmgReview')->label('Review & send')->icon('heroicon-o-envelope')->color('warning')
                ->visible(fn (Invoiceissue $r) => $e($r)?->state === 'check')
                ->modalHeading(fn (Invoiceissue $r) => 'Damage email · box '.$r->invoice)->modalSubmitActionLabel('Send email')->modalWidth('2xl')
                ->fillForm(function (Invoiceissue $r) use ($e) {
                    $row = $e($r);
                    $m = DamageEmails::compose($r, $row->consolidator_id, $row->kind, $row->writer);

                    return ['to' => $row->to, 'subject' => $m['subject'], 'body' => $m['body']];
                })
                ->schema([
                    TextInput::make('to')->label('To')->required(),
                    TextInput::make('subject')->required()->maxLength(250),
                    Textarea::make('body')->label('Email')->rows(12)->required(),
                ])
                ->action(function (Invoiceissue $r, array $data) use ($e) {
                    $row = $e($r);
                    $row->update(['to' => $data['to']]);
                    static::done(DamageEmails::send($row, Auth::user(), ['subject' => $data['subject'], 'body' => $data['body'], 'writer' => $row->writer]), $row->fresh());
                }),
            Action::make('dmgRetry')->label('Try again')->icon('heroicon-o-arrow-path')->color('danger')
                ->visible(fn (Invoiceissue $r) => $e($r)?->state === 'failed')
                ->action(fn (Invoiceissue $r) => static::done(DamageEmails::send($e($r), Auth::user()), $e($r))),
        ];
    }

    protected static function done(bool $ok, ?DamageEmail $row): void
    {
        $row = $row?->fresh();
        $ok ? Notification::make()->title('Email sent to '.$row?->to)->success()->send()
            : Notification::make()->title('Not sent')->body($row?->error)->danger()->send();
    }
}
