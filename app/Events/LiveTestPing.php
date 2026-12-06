<?php

namespace App\Events;

use Illuminate\Broadcasting\Channel;
use Illuminate\Contracts\Broadcasting\ShouldBroadcastNow;

/** Part 52c: Developer › Live (Reverb) › browser test: the server sends this, the open page should receive it. */
class LiveTestPing implements ShouldBroadcastNow
{
    public function __construct(public string $token) {}

    public function broadcastOn(): array
    {
        return [new Channel('live-test.'.$this->token)];
    }

    public function broadcastAs(): string
    {
        return 'ping';
    }
}
