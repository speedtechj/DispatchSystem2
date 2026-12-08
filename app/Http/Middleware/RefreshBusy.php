<?php

namespace App\Http\Middleware;

use App\Support\Dev\DbRefresh;
use Closure;
use Illuminate\Http\Request;
use Symfony\Component\HttpFoundation\Response;

/**
 * Part 63a: while a Database refresh or a restore replaces the tables, every page answers
 * “Refresh in progress” (503, reloads itself) instead of a 500 error. Reads a file only, never the database.
 */
class RefreshBusy
{
    public function handle(Request $request, Closure $next): Response
    {
        if (! DbRefresh::busy()) {
            return $next($request);
        }
        // Part 63b: a Livewire request (a page asking the server) would show this page in a popup over the old page:
        // reload the whole browser page instead, so the person sees “Refresh in progress” full screen, then a clean page
        if ($request->hasHeader('X-Livewire')) {
            return response('<script>(window.top || window).location.reload()</script>', 503, ['Retry-After' => '10', 'Cache-Control' => 'no-store']);
        }
        $html = view('refresh-busy', ['steps' => DbRefresh::busySteps()])->render();

        return response($html, 503, ['Retry-After' => '10', 'Cache-Control' => 'no-store']);
    }
}
