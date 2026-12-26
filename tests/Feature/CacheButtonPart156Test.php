<?php

use App\Support\Dev\KeepCached;

// Part 156: the cache says why it failed, and Dev › Health has ⚡ Turn on cache.

it('keeps the line that says what went wrong', function () {
    $out = "\n  INFO  Caching...\n\n  PHP Fatal error:  Allowed memory size of 134217728 bytes exhausted (tried to allocate 2097152 bytes)\n  #0 vendor/x.php(12)\n";
    expect(KeepCached::firstError($out))->toStartWith('PHP Fatal error:  Allowed memory size')
        ->and(KeepCached::firstError("just one line"))->toBe('just one line')
        ->and(KeepCached::firstError(''))->toBe('no message');
});

it('does not cache by hand on the dev computer either', function () {
    expect(KeepCached::run(true))->toBe('skipped: dev computer');
});

it('has the button on the Laravel cache row and retries with more memory', function () {
    expect(file_get_contents(resource_path('views/filament/dev/health.blade.php')))->toContain('wire:click="turnOnCache"')->toContain('⚡ Turn on cache')
        ->and(file_get_contents(app_path('Filament/Dev/Pages/Health.php')))->toContain('KeepCached::run(true)')
        ->and(file_get_contents(app_path('Support/Dev/KeepCached.php')))->toContain("'memory_limit=512M'");
});
