<?php

use App\Models\User;
use Database\Seeders\DemoSeeder;
use Filament\Facades\Filament;
use Illuminate\Foundation\Testing\RefreshDatabase;

uses(RefreshDatabase::class);

/** Temporary: shows where the 302 goes (delete after). */
it('shows where the driver app page redirects to', function () {
    $this->seed(DemoSeeder::class);
    Filament::setCurrentPanel(Filament::getPanel('delivery'));
    $this->actingAs(User::where('email', 'driver@example.com')->firstOrFail());
    $r = $this->get('/delivery?view=scan');
    fwrite(STDERR, "\n>>> /delivery?view=scan → ".$r->getStatusCode().' '.($r->headers->get('Location') ?? '').' '.substr(strip_tags((string) $r->getContent()), 0, 300)."\n");
    expect(true)->toBeTrue();
});
