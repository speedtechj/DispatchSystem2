<?php

namespace App\Models\Pickups;

use App\Models\Invoice;
use App\Models\User;
use Illuminate\Database\Eloquent\Model;
use Illuminate\Database\Eloquent\Relations\BelongsTo;

/** Part 121: one box marked "For pickup" at a warehouse or a partner hub. */
class CustomerPickup extends Model
{
    protected $guarded = ['id'];

    protected function casts(): array
    {
        return ['marked_at' => 'datetime', 'released_at' => 'datetime', 'cancelled_at' => 'datetime'];
    }

    public function box(): BelongsTo
    {
        return $this->belongsTo(Invoice::class, 'invoice_id');
    }

    public function release(): BelongsTo
    {
        return $this->belongsTo(CustomerPickupRelease::class, 'release_id');
    }

    public function marker(): BelongsTo
    {
        return $this->belongsTo(User::class, 'marked_by');
    }
}
