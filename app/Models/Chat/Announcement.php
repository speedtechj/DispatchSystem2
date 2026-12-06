<?php

namespace App\Models\Chat;

use App\Models\User;
use Illuminate\Database\Eloquent\Model;
use Illuminate\Database\Eloquent\Relations\BelongsTo;

/** Part 54: an announcement from the office (to everyone or a group) or from a hub (to its own people). */
class Announcement extends Model
{
    protected $guarded = [];

    protected $casts = ['audience' => 'array', 'need_ack' => 'boolean', 'pinned_until' => 'datetime'];

    public function user(): BelongsTo
    {
        return $this->belongsTo(User::class);
    }
}
