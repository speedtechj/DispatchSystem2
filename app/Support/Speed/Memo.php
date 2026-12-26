<?php

namespace App\Support\Speed;

/**
 * Part 153: remember a lookup for one page load (one request, one queue job, one test).
 * A page that asks the same thing for every row then asks the database once.
 * A group is named "table+table:what". Any insert, update or delete on one of its tables (Eloquent or not)
 * forgets the group at once, so a page never shows old data after a change in the same request.
 */
class Memo
{
    protected static array $data = [];

    /** The app (one per request or test) the data belongs to. An object id can be reused, a weak reference cannot. */
    protected static ?\WeakReference $app = null;

    public static function get(string $group, string|int $key, \Closure $load): mixed
    {
        static::fresh();
        if (! array_key_exists($group, static::$data) || ! array_key_exists($key, static::$data[$group])) {
            if (count(static::$data[$group] ?? []) > 5000) {
                static::$data[$group] = [];
            }
            static::$data[$group][$key] = $load();
        }

        return static::$data[$group][$key];
    }

    public static function forget(string ...$groups): void
    {
        static::fresh();
        foreach ($groups as $g) {
            unset(static::$data[$g]);
        }
    }

    public static function flush(): void
    {
        static::$data = [];
    }

    /** Watch every write (AppServiceProvider). MySQL quotes table names with `, SQLite (tests) with ". */
    public static function watch(): void
    {
        \Illuminate\Support\Facades\DB::listen(function ($q): void {
            if (static::$data === [] || ! preg_match('/^\s*(?:insert\s+(?:ignore\s+)?into|update|delete\s+from|replace\s+into)\s+[`"]?(\w+)[`"]?/i', $q->sql, $m)) {
                return;
            }
            static::forgetTable(strtolower($m[1]));
        });
    }

    public static function forgetTable(string $table): void
    {
        foreach (array_keys(static::$data) as $g) {
            if (in_array($table, explode('+', strstr($g, ':', true) ?: $g), true)) {
                unset(static::$data[$g]);
            }
        }
    }

    protected static function fresh(): void
    {
        $app = app();
        if (static::$app?->get() !== $app) {
            static::$app = \WeakReference::create($app);
            static::$data = [];
        }
    }
}
