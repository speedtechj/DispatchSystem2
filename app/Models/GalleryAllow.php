<?php

namespace App\Models;

use Illuminate\Database\Eloquent\Model;
use Illuminate\Database\Eloquent\Relations\BelongsTo;

/** Part 86 (board 122): the office let the driver of a trip use gallery photos until a time. */
class GalleryAllow extends Model
{
    protected function casts(): array
    {
        return [
            'boxes' => 'array',
            'until' => 'datetime',
            'ended_at' => 'datetime',
        ];
    }

    public function trip(): BelongsTo
    {
        return $this->belongsTo(Deliverylog::class, 'deliverylog_id');
    }

    public function allowedBy(): BelongsTo
    {
        return $this->belongsTo(User::class, 'allowed_by');
    }

    public function allowsBox(int $tripinvoiceId): bool
    {
        return $this->boxes === null || in_array($tripinvoiceId, array_map('intval', $this->boxes), true);
    }
}
