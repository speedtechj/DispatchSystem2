<?php

namespace App\Models;

use Illuminate\Database\Eloquent\Model;
use Illuminate\Database\Eloquent\Relations\BelongsTo;

/** Part 49: one line of the Developer panel's history (system off/on, a database refresh, a tool used). */
class DevEvent extends Model
{
    protected $guarded = [];

    protected $casts = ['data' => 'array'];

    public function user(): BelongsTo
    {
        return $this->belongsTo(User::class);
    }
}
