<?php

namespace App\Models\Boxes;

use App\Models\Invoice;
use App\Models\User;
use Illuminate\Database\Eloquent\Model;
use Illuminate\Database\Eloquent\Relations\BelongsTo;

/** Part 61: at unload the label on the box said something else than the system ("Box says different"). */
class BoxLabelCheck extends Model
{
    public const KINDS = ['name' => 'Name', 'place' => 'City or province', 'both' => 'Both'];

    protected $guarded = [];

    protected function casts(): array
    {
        return ['done_at' => 'datetime'];
    }

    public function box(): BelongsTo
    {
        return $this->belongsTo(Invoice::class, 'invoice_id');
    }

    public function user(): BelongsTo
    {
        return $this->belongsTo(User::class);
    }

    public function doneBy(): BelongsTo
    {
        return $this->belongsTo(User::class, 'done_by');
    }
}
