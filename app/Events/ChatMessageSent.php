<?php

namespace App\Events;

use Illuminate\Broadcasting\PrivateChannel;
use Illuminate\Contracts\Broadcasting\ShouldBroadcastNow;

/** Part 51: a new chat message. Only the people who may see that chat can listen (routes/channels.php). */
class ChatMessageSent implements ShouldBroadcastNow
{
    public function __construct(public int $threadId, public int $messageId) {}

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
