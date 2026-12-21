<?php

namespace App\Models\Pickups;

use App\Models\User;
use Illuminate\Database\Eloquent\Model;
use Illuminate\Database\Eloquent\Relations\BelongsTo;
use Illuminate\Database\Eloquent\Relations\HasMany;
use Illuminate\Support\Facades\Storage;

/** Part 121: one hand-over in the Scan app: who took the boxes, the ID (last 4), photos and signature. */
class CustomerPickupRelease extends Model
{
    protected $guarded = ['id'];

    protected function casts(): array
    {
        return ['released_at' => 'datetime'];
    }

    public function staff(): BelongsTo
    {
        return $this->belongsTo(User::class, 'user_id');
    }

    public function pickups(): HasMany
    {
        return $this->hasMany(CustomerPickup::class, 'release_id');
    }

    /** The signature as a data URL for the receipt (the file is private). */
    public function signatureData(): ?string
    {
        if (! $this->signature || ! Storage::disk('local')->exists($this->signature)) {
            return null;
        }

        return 'data:image/png;base64,'.base64_encode(Storage::disk('local')->get($this->signature));
    }
}
