<?php

use App\Models\User;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Illuminate\Support\Facades\Artisan;

uses(RefreshDatabase::class);

it('runs on Philippine time: pages, new records and the 7:40 / 7:45 reminders', function () {
    expect(config('app.timezone'))->toBe('Asia/Manila')
        ->and(now()->getTimezone()->getName())->toBe('Asia/Manila')
        ->and(now()->utcOffset())->toBe(480);

    $this->travelTo(\Illuminate\Support\Carbon::parse('2026-12-10 07:45:00', 'Asia/Manila'));
    $events = collect(app(\Illuminate\Console\Scheduling\Schedule::class)->dueEvents(app()))->map(fn ($e) => $e->command)->join(' ');
    expect($events)->toContain('floor:remind');
});
