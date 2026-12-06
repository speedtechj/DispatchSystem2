<?php

namespace App\Models\Chat;

use App\Models\User;
use Illuminate\Database\Eloquent\Model;
use Illuminate\Database\Eloquent\Relations\BelongsTo;

/** Part 51: one message, with up to 4 photos (kept on the photo disk: R2 when it is set up). */
class ChatMessage extends Model
{
    protected $guarded = [];

    protected $casts = ['photos' => 'array'];

    public function thread(): BelongsTo
    {
        return $this->belongsTo(ChatThread::class, 'chat_thread_id');
    }

    public function user(): BelongsTo
    {
        return $this->belongsTo(User::class);
    }

    public function photoUrl(int $i): string
    {
        return route('chat.photo', ['message' => $this->id, 'n' => $i]);
    }
}
