<?php

namespace App\Models;

use Illuminate\Database\Eloquent\Model;
use Illuminate\Database\Eloquent\Relations\BelongsTo;

/** Part 87 (board 123): a driver's sign-in PIN (only the hash is kept). */
class DriverPin extends Model
{
    protected $hidden = ['pin_hash', 'code_hash'];

    protected function casts(): array
    {
        return [
            'set_at' => 'datetime',
            'locked_until' => 'datetime',
            'last_at' => 'datetime',
            'code_until' => 'datetime',
        ];
    }

    public function user(): BelongsTo
    {
        return $this->belongsTo(User::class);
    }

    public function isLocked(): bool
    {
        return $this->locked_until !== null && $this->locked_until->isFuture();
    }
}
