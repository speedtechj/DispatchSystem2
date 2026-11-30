<?php

namespace App\Support\Dev;

use App\Models\DevEvent;
use App\Models\User;
use Illuminate\Support\Facades\Auth;
use Illuminate\Support\Facades\Schema;

/** Part 49: who is a developer, and the panel's history. */
class Dev
{
    public static function ready(): bool
    {
        return Schema::hasColumn('users', 'is_developer') && Schema::hasTable('dev_events');
    }

    public static function is(?User $u): bool
    {
        return (bool) $u && static::ready() && (bool) $u->is_developer && (bool) $u->is_active;
    }

    public static function log(string $kind, array $data = [], string $status = 'done', ?User $by = null): ?DevEvent
    {
        if (! static::ready()) {
            return null;
        }

        return DevEvent::create(['kind' => $kind, 'status' => $status, 'data' => $data, 'user_id' => ($by ?? Auth::user())?->id]);
    }

    /** The name the office sees for something a developer did. */
    public static function shownName(?User $u): string
    {
        return static::is($u) ? 'Developer' : trim(($u?->first_name ?? '').' '.($u?->last_name ?? ''));
    }
}
