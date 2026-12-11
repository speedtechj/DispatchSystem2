<?php

namespace App\Models\Mail;

use App\Models\Consolidator;
use App\Models\Invoiceissue;
use Illuminate\Database\Eloquent\Model;
use Illuminate\Database\Eloquent\Relations\BelongsTo;

/** Part 75: one damage email for one box (hold → sent, or check, failed, cancelled, off). */
class DamageEmail extends Model
{
    protected $table = 'damage_emails';

    protected $guarded = ['id'];

    protected function casts(): array
    {
        return ['send_after' => 'datetime', 'sent_at' => 'datetime'];
    }

    public function issue(): BelongsTo
    {
        return $this->belongsTo(Invoiceissue::class, 'invoiceissue_id');
    }

    public function consolidator(): BelongsTo
    {
        return $this->belongsTo(Consolidator::class);
    }
}
