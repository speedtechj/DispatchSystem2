<?php

namespace App\Models\Mail;

use Illuminate\Database\Eloquent\Model;

/** Part 75: every email the system sent (or could not send), for Dev panel › Email › Usage. */
class EmailLog extends Model
{
    public const UPDATED_AT = null;

    public const KINDS = ['damage' => 'Damage emails', 'issue' => 'Box issue emails', 'ai' => 'AI helper “Send email”', 'test' => 'Test emails', 'reset' => 'Password resets', 'other' => 'Other'];

    protected $table = 'email_logs';

    protected $guarded = ['id'];

    protected function casts(): array
    {
        return ['ok' => 'boolean', 'created_at' => 'datetime'];
    }
}
