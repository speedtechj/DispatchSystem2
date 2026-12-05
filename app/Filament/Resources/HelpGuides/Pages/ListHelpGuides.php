<?php

namespace App\Filament\Resources\HelpGuides\Pages;

use App\Filament\Resources\HelpGuides\HelpGuideResource;
use App\Support\Help\Help;
use Filament\Actions\Action;
use Filament\Actions\CreateAction;
use Filament\Notifications\Notification;
use Filament\Resources\Pages\ListRecords;

class ListHelpGuides extends ListRecords
{
    protected static string $resource = HelpGuideResource::class;

    protected function getHeaderActions(): array
    {
        return [
            Action::make('defaults')->label('Add missing built-in guides')->color('gray')
                ->requiresConfirmation()
                ->modalDescription('Guides you deleted come back, and guides you did not change get their newer version. Guides you changed are not touched.')
                ->action(function () {
                    $n = Help::installDefaults();
                    Notification::make()->title($n ? "{$n} guides added" : 'All built-in guides are already here')->success()->send();
                }),
            Action::make('newer')->label(fn () => 'May bagong bersyon: '.implode(', ', Help::newer()))->color('warning')
                ->visible(fn () => Help::newer() !== [])
                ->requiresConfirmation()
                ->modalHeading('Gamitin ang bagong bersyon?')
                ->modalDescription(fn () => 'Na-edit ninyo ang mga guide na ito: '.implode(', ', Help::newer()).'. Papalitan sila ng bagong bersyon ng system, at mawawala ang inyong edit.')
                ->action(function () {
                    $n = collect(Help::newer())->filter(fn ($slug) => Help::useNewer($slug))->count();
                    Notification::make()->title($n.' guide ang napalitan ng bagong bersyon')->success()->send();
                }),
            CreateAction::make()->label('New guide'),
        ];
    }
}
