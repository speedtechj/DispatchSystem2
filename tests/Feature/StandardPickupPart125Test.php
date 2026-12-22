<?php

use App\Filament\Pages\ConsolidatorConnections;
use App\Support\Connectors\Codes;

/** Part 125 (board 157): customer pickup gets standard names; the button counts the missing ones. */
it('has standard names for customer pickup', function () {
    expect(Codes::STANDARD['ds.ready_for_pickup'])->toBe('Ready for pickup')
        ->and(Codes::STANDARD['ds.customer_pickup'])->toBe('Picked up by customer');
});

it('counts the standard names their list does not have yet', function () {
    $page = new ConsolidatorConnections;
    $all = collect(Codes::STANDARD)->except(['ds.delivered_damaged', 'ds.back_to_hub.3'])->unique();
    $list = $all->reject(fn ($n) => in_array($n, ['Ready for pickup', 'Picked up by customer'], true))
        ->values()->map(fn ($n, $i) => ['id' => $i + 1, 'name' => strtoupper($n)])->all();

    expect($page->standardMissing($list))->toBe(2)
        ->and($page->standardMissing([]))->toBe($all->count());
});
