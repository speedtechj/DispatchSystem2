<?php

namespace App\Models\Mail;

use Illuminate\Database\Eloquent\Model;

/** Part 74: one row, how the system sends email. The password is stored encrypted and never shown. */
class MailSetting extends Model
{
    protected $table = 'mail_settings';

    protected $guarded = ['id'];

    protected $hidden = ['password'];

    protected function casts(): array
    {
        return ['password' => 'encrypted', 'port' => 'integer'];
    }
}
