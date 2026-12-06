<?php

namespace App\Models\Chat;

use App\Models\Deliverylog;
use App\Models\Logistichub;
use Illuminate\Database\Eloquent\Model;
use Illuminate\Database\Eloquent\Relations\BelongsTo;
use Illuminate\Database\Eloquent\Relations\HasMany;

/** Part 51: one chat, tied to a stop, a trip, a box or a hub. */
class ChatThread extends Model
{
    protected $guarded = [];

    protected $casts = ['last_message_at' => 'datetime'];

    public const ICON = ['stop' => '📍', 'trip' => '🚚', 'box' => '📦', 'hub' => '🏬', 'group' => '👥', 'channel' => '#'];

    public function messages(): HasMany
    {
        return $this->hasMany(ChatMessage::class)->orderBy('id');
    }

    public function trip(): BelongsTo
    {
        return $this->belongsTo(Deliverylog::class, 'deliverylog_id');
    }

    public function hub(): BelongsTo
    {
        return $this->belongsTo(Logistichub::class, 'logistichub_id');
    }

    public function icon(): string
    {
        return self::ICON[$this->kind] ?? '💬';
    }
}
