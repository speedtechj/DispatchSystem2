<?php

namespace App\Models;

use Illuminate\Database\Eloquent\Model;

class PhotoSetting extends Model
{
    protected $guarded = [];

    protected function casts(): array
    {
        return ['places' => 'array', 'required' => 'array', 'batch_every' => 'integer', 'keep_months' => 'integer'];
    }

    public static function current(): self
    {
        return once(fn () => static::query()->first() ?? static::create(['places' => array_fill_keys(array_keys(BoxPhoto::STEPS), true)])->refresh());
    }

    /** Part 61: a photo is needed for every box scanned at this point (photos must be on there too). */
    public function requires(string $step): bool
    {
        return $this->allows($step) && (bool) (((array) ($this->required ?? []))[$step] ?? false);
    }

    /** Photos can be added at this scan point. */
    public function allows(string $step): bool
    {
        return (bool) (($this->places ?? [])[$step] ?? true);
    }
}
