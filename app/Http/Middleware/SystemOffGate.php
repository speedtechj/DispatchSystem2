<?php

namespace App\Http\Middleware;

use App\Support\Dev\Dev;
use App\Support\Dev\SystemSwitch;
use Closure;
use Filament\Facades\Filament;
use Illuminate\Http\Request;
use Illuminate\Support\Facades\Auth;
use Symfony\Component\HttpFoundation\Response;

/** Part 49: when the whole system is off, every panel but the Developer panel shows the maintenance page. */
class SystemOffGate
{
    public function handle(Request $request, Closure $next): Response
    {
        if (Filament::getCurrentPanel()?->getId() === 'dev' || ! SystemSwitch::isOff() || Dev::is(Auth::user())) {
            return $next($request);
        }
        $s = SystemSwitch::state();

        return response()->view('dev.maintenance', ['message' => $s['message'], 'until' => $s['until']], 503)->header('Retry-After', '300');
    }
}
