<?php

namespace App\Models\Warehouses;

use App\Models\Deliverylog;
use App\Models\Invoice;
use App\Models\User;
use Illuminate\Database\Eloquent\Model;
use Illuminate\Database\Eloquent\Relations\BelongsTo;

/** One scan of Scan app › Sort to trips (Part 57): the trip it went on, or why it did not. */
class SortScan extends Model
{
    protected $guarded = [];

    protected function casts(): array
    {
        return ['undone_at' => 'datetime'];
    }

    public function user(): BelongsTo
    {
        return $this->belongsTo(User::class);
    }

    public function invoice(): BelongsTo
    {
        return $this->belongsTo(Invoice::class);
    }

    public function trip(): BelongsTo
    {
        return $this->belongsTo(Deliverylog::class, 'deliverylog_id');
    }
}
