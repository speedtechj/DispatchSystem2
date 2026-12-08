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
        $html = view('refresh-busy', ['steps' => DbRefresh::busySteps()])->render();

        return response($html, 503, ['Retry-After' => '10', 'Cache-Control' => 'no-store']);
    }
}
