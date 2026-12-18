<?php

namespace App\Models\Shipping;

use Illuminate\Database\Eloquent\Model;

/** Part 112: the handover of a trip to the partner hub's own truck, at our warehouse. */
class PartnerPickup extends Model
{
    protected $guarded = ['id'];

    protected function casts(): array
    {
        return ['photos' => 'array', 'picked_at' => 'datetime'];
    }
}
