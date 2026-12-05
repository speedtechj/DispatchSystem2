<?php

use App\Models\Help\HelpGuide;
use App\Support\Help\DefaultGuides;
use App\Support\Help\Help;
use Illuminate\Foundation\Testing\RefreshDatabase;

uses(RefreshDatabase::class);

it('adds the new guides and gives the newer Section count guide to a database that has the old one', function () {
    // as on a server installed before Part 50a: the old guide, never edited, and no revision noted
    HelpGuide::where('slug', 'section-count')->update(['title_en' => 'Count a section and move boxes', 'steps' => json_encode([]), 'created_at' => now()->subDays(3), 'updated_at' => now()->subDays(3)]);
    HelpGuide::whereIn('slug', ['hub-counts', 'app-theme', 'system-off'])->delete();
    \App\Models\AppSetting::put('help.rev.section-count', 1);

    Help::installDefaults();

    $g = HelpGuide::where('slug', 'section-count')->first();
    expect($g->title_en)->toBe('Count a section, and what the office fixes')
        ->and(collect($g->steps)->pluck('title_en'))->toContain('The office fixes it')->toContain('Counted nowhere')
        ->and($g->pages)->toContain('pages.section-counts')
        ->and(HelpGuide::whereIn('slug', ['hub-counts', 'app-theme', 'system-off'])->count())->toBe(3)
        ->and(HelpGuide::where('slug', 'app-theme')->first()->apps)->toBe(['scan', 'driver'])
        ->and(Help::newer())->toBe([]);
});

it('does not touch a guide the office edited, and offers the newer version instead', function () {
    HelpGuide::where('slug', 'section-count')->update(['title_en' => 'Our own words', 'created_at' => now()->subDays(3), 'updated_at' => now()->subDay()]);
    \App\Models\AppSetting::put('help.rev.section-count', 1);

    Help::installDefaults();
    expect(HelpGuide::where('slug', 'section-count')->value('title_en'))->toBe('Our own words')
        ->and(Help::newer())->toBe(['section-count']);

    expect(Help::useNewer('section-count'))->toBeTrue();
    expect(HelpGuide::where('slug', 'section-count')->value('title_en'))->toBe('Count a section, and what the office fixes')
        ->and(Help::newer())->toBe([])
        ->and(DefaultGuides::REVISIONS['section-count'])->toBe(2);
});
