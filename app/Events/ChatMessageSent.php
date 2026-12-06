<?php

namespace App\Events;

use Illuminate\Broadcasting\PrivateChannel;
use Illuminate\Contracts\Broadcasting\ShouldBroadcast;

/** Part 51/52d: a new chat message (sent by the queue worker). Only the people who may see that chat can listen (routes/channels.php). */
class ChatMessageSent implements ShouldBroadcast
{
    /** Part 52d: sent by the queue worker, a few tries, never waiting long on Reverb. */
    public int $tries = 2;

    public int $timeout = 15;

    public function __construct(public int $threadId, public int $messageId) {}

    /** Part 53: its own queue, taken first. */
    public function broadcastQueue(): string
    {
        return \App\Support\Queues::for(\App\Support\Queues::LIVE);
    }

    public function broadcastOn(): array
    {
        return [new PrivateChannel('chat.'.$this->threadId)];
    }

    public function broadcastAs(): string
    {
        return 'message';
    }

    public function broadcastWith(): array
    {
        return ['id' => $this->messageId];
    }
}
