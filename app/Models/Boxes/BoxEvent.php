<?php

namespace App\Models\Boxes;

use Illuminate\Database\Eloquent\Model;

/** Part 60: one step in a box's history (never edited; pruned after a year). */
class BoxEvent extends Model
{
    public const UPDATED_AT = null;

    protected $guarded = [];

    protected function casts(): array
    {
        return ['meta' => 'array', 'created_at' => 'datetime'];
    }
}
