<?php

namespace App\Http\Middleware;

use App\Support\Chat\People;
use Closure;
use Illuminate\Http\Request;
use Symfony\Component\HttpFoundation\Response;

/** Part 52: “online” in Chats = this person used the system in the last 2 minutes (written at most every 30 s). */
class ChatSeen
{
    public function handle(Request $request, Closure $next): Response
    {
        rescue(fn () => People::touch($request->user()), null, false);

        return $next($request);
    }
}
