<?php

namespace App\Models\Warehouses;

use Illuminate\Database\Eloquent\Model;
use Illuminate\Database\Eloquent\Relations\BelongsTo;

/** One city (or a whole province when city is empty) of a warehouse route. */
class WarehouseRoutePlace extends Model
{
    protected $guarded = [];

    public function route(): BelongsTo
    {
        return $this->belongsTo(WarehouseRoute::class, 'warehouse_route_id');
    }
}
