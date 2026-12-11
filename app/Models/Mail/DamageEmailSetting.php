<?php

namespace App\Models\Mail;

use Illuminate\Database\Eloquent\Model;

/** Part 75: per consolidator, where damage emails go and how. */
class DamageEmailSetting extends Model
{
    protected $table = 'damage_email_settings';

    protected $guarded = ['id'];

    protected function casts(): array
    {
        return ['auto' => 'boolean'];
    }
}
