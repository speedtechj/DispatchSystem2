<?php

namespace App\Models;

use Illuminate\Database\Eloquent\Model;

class Boxissue extends Model
{
    protected function casts(): array
    {
        return ['holds_box' => 'boolean'];
    }

    /** Part 65: keep the hold types through a Database refresh. */
    protected static function booted(): void
    {
        static::saved(fn () => \App\Support\Boxes\Holds::rememberTypes());
    }
}
