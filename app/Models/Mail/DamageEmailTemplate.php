<?php

namespace App\Models\Mail;

use Illuminate\Database\Eloquent\Model;

/** Part 75: the damage email text, for all (consolidator_id null) or for one consolidator. */
class DamageEmailTemplate extends Model
{
    protected $table = 'damage_email_templates';

    protected $guarded = ['id'];
}
