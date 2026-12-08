<?php

use Illuminate\Foundation\Application;
use Illuminate\Foundation\Configuration\Exceptions;
use Illuminate\Foundation\Configuration\Middleware;

return Application::configure(basePath: dirname(__DIR__))
    ->withRouting(
        web: __DIR__.'/../routes/web.php',
        commands: __DIR__.'/../routes/console.php',
        health: '/up',
    )
    ->withMiddleware(function (Middleware $middleware) {
        // Plain Laravel routes (e.g. the PDF receipt) send guests to the Filament login.
        $middleware->redirectGuestsTo(fn () => route('filament.admin.auth.login'));
        // Part 63a: “Refresh in progress” instead of a 500 while a Database refresh replaces the tables
        $middleware->prepend(\App\Http\Middleware\RefreshBusy::class);
    })
    ->withExceptions(function (Exceptions $exceptions) {
        //
    })->create();
