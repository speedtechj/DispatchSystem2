<?php

namespace App\Models\Boxes;

use App\Models\Invoice;
use App\Models\User;
use Illuminate\Database\Eloquent\Builder;
use Illuminate\Database\Eloquent\Model;
use Illuminate\Database\Eloquent\Relations\BelongsTo;

/** Part 64: what the office decided about a box in Inventory › Why on floor. */
class FloorFix extends Model
{
    public const UPDATED_AT = null;

    /** The decisions that take a box out of the inventory. */
    public const OUT = ['out', 'delivered', 'left_on_trip', 'missing'];

    protected $guarded = [];

    protected function casts(): array
    {
        return ['on_date' => 'date', 'undone_at' => 'datetime'];
    }

    public function scopeActive(Builder $q): Builder
    {
        return $q->whereNull('undone_at');
    }

    public function scopeOut(Builder $q): Builder
    {
        return $q->whereIn('action', self::OUT);
    }

    public function invoice(): BelongsTo
    {
        return $this->belongsTo(Invoice::class);
    }

    public function user(): BelongsTo
    {
        return $this->belongsTo(User::class);
    }
}
