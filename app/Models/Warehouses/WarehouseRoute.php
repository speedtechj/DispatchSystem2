<?php

namespace App\Models\Warehouses;

use App\Models\Truck;
use App\Models\Warehouse;
use Illuminate\Database\Eloquent\Model;
use Illuminate\Database\Eloquent\Relations\BelongsTo;
use Illuminate\Database\Eloquent\Relations\HasMany;

/** A route of a warehouse (Mga ruta, board 98): cities it delivers direct, days, default truck, colour. */
class WarehouseRoute extends Model
{
    protected $guarded = [];

    protected function casts(): array
    {
        return ['days' => 'array', 'is_active' => 'boolean'];
    }

    public function places(): HasMany
    {
        return $this->hasMany(WarehouseRoutePlace::class);
    }

    public function warehouse(): BelongsTo
    {
        return $this->belongsTo(Warehouse::class);
    }

    public function truck(): BelongsTo
    {
        return $this->belongsTo(Truck::class);
    }
}
