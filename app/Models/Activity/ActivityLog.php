<?php

namespace App\Models\Activity;

use Illuminate\Database\Eloquent\Model;

/** Part 115: one line of Activity. Read only: it is never updated or deleted from the app (only pruned after the keep time). */
class ActivityLog extends Model
{
    public const UPDATED_AT = null;

    public const KINDS = ['trip' => 'Trip', 'truck' => 'Truck', 'crew' => 'Crew', 'box' => 'Box status', 'settings' => 'Settings'];

    protected $guarded = ['id'];

    protected function casts(): array
    {
        return ['changes' => 'array', 'created_at' => 'datetime'];
    }

    /** "Ana Reyes" or "Jimmy (office) for Bayeta Hub". */
    public function who(): string
    {
        $name = $this->user_name ?: 'System';

        return $this->hub_id && $this->user_hub_id && (int) $this->hub_id !== (int) $this->user_hub_id ? $name.' (office)' : $name;
    }

    public function whatChanged(): string
    {
        // the column is read with getAttributeValue: inside a model, $this->changes is Eloquent's own list of changes
        $parts = collect($this->getAttributeValue('changes') ?? [])->map(fn ($c) => $c['field'].': '.(($c['from'] ?? '') === '' ? '—' : $c['from']).' → '.(($c['to'] ?? '') === '' ? '—' : $c['to']));

        return trim($this->label.($parts->isNotEmpty() ? ' · '.$parts->join(' · ') : '').($this->note ? ' · '.$this->note : ''));
    }
}
