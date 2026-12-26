<?php

use App\Support\Dev\KeepCached;

// Part 152: the Laravel cache turns itself back on (scheduled), never on the dev computer.

it('never caches on the computer with the test tools', function () {
    expect(KeepCached::devMachine())->toBeTrue()
        ->and(KeepCached::skipReason())->toBe('dev computer')
        ->and(KeepCached::run())->toBe('skipped: dev computer');
});

it('sees an update running from fresh files', function () {
    touch(base_path('routes/console.php'));
    expect(KeepCached::updating(time()))->toBeTrue()
        ->and(KeepCached::updating(time() + 10 * 365 * 86400))->toBeFalse();
});

it('shows the cache in Dev Health', function () {
    $row = collect(\App\Support\Dev\Health::settings())->firstWhere('k', 'Laravel cache');
    expect($row)->not->toBeNull()->and($row['ok'])->toBeTrue()->and($row['note'])->toContain('naka-');
});

it('is scheduled every 10 minutes', function () {
    $this->artisan('speed:keep-cached')->expectsOutputToContain('Laravel cache: skipped')->assertSuccessful();
    expect(file_get_contents(base_path('routes/console.php')))->toContain("command('speed:keep-cached')->everyTenMinutes()");
});
