#!/usr/bin/env bash
#
# Dispatch System — Part 70: oras sa Pilipinas (Asia/Manila)
# Only the files changed in this step; the rest of your project is left as it is.
#
#   cd ~/Desktop/Project/DispatchSystem
#   bash ~/Desktop/Project/part70-ph-time.sh

set -euo pipefail
[ -f artisan ] || { echo "Run this from inside your DispatchSystem project folder (the one with 'artisan')."; exit 1; }

STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP="../DispatchSystem-backup-$STAMP.tar.gz"
echo "▶ Backing up the project to $BACKUP"
tar -czf "$BACKUP" --exclude=vendor --exclude=node_modules --exclude=storage/logs .

echo "▶ Writing 4 files"

# ---------------------------------------------------------------- .env.example
cat > '.env.example' <<'DISPATCH_FILE_END_0'
APP_NAME=Laravel
APP_ENV=local
APP_KEY=
APP_DEBUG=true
APP_URL=http://localhost
APP_TIMEZONE=Asia/Manila

APP_LOCALE=en
APP_FALLBACK_LOCALE=en
APP_FAKER_LOCALE=en_US

APP_MAINTENANCE_DRIVER=file
# APP_MAINTENANCE_STORE=database

PHP_CLI_SERVER_WORKERS=4

BCRYPT_ROUNDS=12

LOG_CHANNEL=stack
LOG_STACK=single
LOG_DEPRECATIONS_CHANNEL=null
LOG_LEVEL=debug

DB_CONNECTION=sqlite
# DB_HOST=127.0.0.1
# DB_PORT=3306
# DB_DATABASE=laravel
# DB_USERNAME=root
# DB_PASSWORD=

SESSION_DRIVER=database
SESSION_LIFETIME=120
SESSION_ENCRYPT=false
SESSION_PATH=/
SESSION_DOMAIN=null

BROADCAST_CONNECTION=log
FILESYSTEM_DISK=local
QUEUE_CONNECTION=database

CACHE_STORE=database
# CACHE_PREFIX=

MEMCACHED_HOST=127.0.0.1

REDIS_CLIENT=phpredis
REDIS_HOST=127.0.0.1
REDIS_PASSWORD=null
REDIS_PORT=6379

MAIL_MAILER=log
MAIL_SCHEME=null
MAIL_HOST=127.0.0.1
MAIL_PORT=2525
MAIL_USERNAME=null
MAIL_PASSWORD=null
MAIL_FROM_ADDRESS="hello@example.com"
MAIL_FROM_NAME="${APP_NAME}"

AWS_ACCESS_KEY_ID=
AWS_SECRET_ACCESS_KEY=
AWS_DEFAULT_REGION=us-east-1
AWS_BUCKET=
AWS_USE_PATH_STYLE_ENDPOINT=false

VITE_APP_NAME="${APP_NAME}"

# PDF receipts: path to wkhtmltopdf on this computer (Mac: /usr/local/bin/wkhtmltopdf)
WKHTML_PDF_BINARY=/usr/local/bin/wkhtmltopdf
DISPATCH_FILE_END_0

# ---------------------------------------------------------------- app/Support/Chat/Announcements.php
mkdir -p 'app/Support/Chat'
cat > 'app/Support/Chat/Announcements.php' <<'DISPATCH_FILE_END_1'
<?php

namespace App\Support\Chat;

use App\Models\Chat\Announcement;
use App\Models\Logistichub;
use App\Models\User;
use App\Support\Dev\Dev;
use Filament\Actions\Action;
use Filament\Notifications\Notification;
use Illuminate\Database\Eloquent\Builder;
use Illuminate\Support\Collection;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schema;
use Illuminate\Support\Str;

/**
 * Part 54 (board 97, B): announcements. One way: from the office (to everyone or chosen groups) or from a partner hub
 * (to its own people and drivers only). Pinned at the top of Chats; “Nabasa ko” when asked; the sender sees who read it.
 */
class Announcements
{
    public static function ready(): bool
    {
        return Schema::hasTable('announcements') && Schema::hasTable('announcement_reads');
    }

    public static function canSend(?User $u): bool
    {
        return (bool) $u && static::ready() && (Chats::isOffice($u) || ($u->panelcategory?->code === 'co' && $u->logistichub_id));
    }

    /** The groups this person may send to. @return array<string, string> */
    public static function audiences(User $u): array
    {
        if (! Chats::isOffice($u)) {
            $hub = Logistichub::find($u->logistichub_id);

            return ['hub:'.$u->logistichub_id => ($hub?->hub_name ?? 'Hub').' at mga driver nito'];
        }
        $out = ['all' => 'Lahat', 'drivers' => '🚚 Lahat ng driver', 'hubs' => '🏬 Lahat ng hub', 'wh' => '🏭 Warehouses'];
        foreach (Logistichub::orderBy('hub_name')->get(['id', 'hub_name']) as $h) {
            $out['hub:'.$h->id] = $h->hub_name.' at mga driver nito';
        }

        return $out;
    }

    protected static function people(): Builder
    {
        return User::query()->where('is_active', true)
            ->when(Schema::hasColumn('users', 'is_developer'), fn ($q) => $q->where(fn ($w) => $w->whereNull('is_developer')->orWhere('is_developer', false)));
    }

    /** @param list<string> $keys @return Collection<int, int> user ids */
    public static function recipients(User $by, array $keys): Collection
    {
        $allowed = array_keys(static::audiences($by));
        $keys = array_values(array_intersect($keys, $allowed));
        $code = fn (string $c) => static::people()->whereHas('panelcategory', fn ($q) => $q->where('code', $c))->pluck('id');
        $ids = collect();
        foreach ($keys as $k) {
            $ids = $ids->merge(match (true) {
                $k === 'all' => static::people()->pluck('id'),
                $k === 'drivers' => $code('drv'),
                $k === 'hubs' => $code('co'),
                $k === 'wh' => $code('whse'),
                str_starts_with($k, 'hub:') => static::people()->whereHas('panelcategory', fn ($q) => $q->where('code', 'co'))->where('logistichub_id', (int) substr($k, 4))->pluck('id')
                    ->merge(People::hubDrivers((int) substr($k, 4))),
                default => [],
            });
        }

        return $ids->map(fn ($v) => (int) $v)->unique()->reject(fn ($id) => $id === $by->id)->values();
    }

    /** @param list<string> $keys */
    public static function send(User $by, array $keys, string $body, int $pinDays = 7, bool $needAck = true): ?Announcement
    {
        $body = trim($body);
        $keys = array_values(array_intersect($keys, array_keys(static::audiences($by))));
        $to = static::recipients($by, $keys);
        if ($body === '' || $to->isEmpty()) {
            return null;
        }
        $a = Announcement::create(['user_id' => $by->id, 'logistichub_id' => Chats::isOffice($by) ? null : $by->logistichub_id, 'body' => Str::limit($body, 2000, ''),
            'audience' => array_values($keys), 'need_ack' => $needAck, 'pinned_until' => $pinDays > 0 ? now()->addDays($pinDays) : null, 'total' => $to->count()]);
        foreach ($to->chunk(500) as $chunk) {
            DB::table('announcement_reads')->insert($chunk->map(fn ($id) => ['announcement_id' => $a->id, 'user_id' => $id])->all());
        }
        static::bell($a, $to);

        return $a;
    }

    protected static function bell(Announcement $a, Collection $ids): void
    {
        try {
            foreach (User::with('panelcategory:id,code')->whereIn('id', $ids)->get() as $u) {
                Notification::make()->title('📢 Anunsyo')->body(Str::limit($a->body, 120))
                    ->actions([Action::make('open')->label('Buksan')->url(static::url($u))])->sendToDatabase($u);
            }
        } catch (\Throwable $e) {
            report($e);
        }
    }

    public static function url(User $u): string
    {
        return match ($u->panelcategory?->code) {
            'co' => \App\Filament\Company\Pages\Chats::getUrl(panel: 'company'),
            'whse' => \App\Filament\Warehouse\Pages\Chats::getUrl(panel: 'warehouse'),
            'drv' => \App\Filament\Delivery\Pages\Chat::getUrl(panel: 'delivery'),
            default => \App\Filament\Pages\Chats::getUrl(panel: 'admin'),
        };
    }

    /** What this person sees at the top of Chats: pinned ones, and any not yet “Nabasa ko”. */
    public static function forUser(User $u): Collection
    {
        if (! static::ready()) {
            return collect();
        }

        return Announcement::query()->with('user:id,first_name,last_name')
            ->join('announcement_reads as r', fn ($j) => $j->on('r.announcement_id', '=', 'announcements.id')->where('r.user_id', $u->id))
            ->where(fn ($w) => $w->where('pinned_until', '>=', now())->orWhere(fn ($x) => $x->where('need_ack', true)->whereNull('r.acked_at')))
            ->where('announcements.created_at', '>=', now()->subDays(30))
            ->orderByDesc('announcements.id')->limit(5)
            ->get(['announcements.*', 'r.read_at', 'r.acked_at']);
    }

    public static function unreadCount(User $u): int
    {
        return static::ready() ? DB::table('announcement_reads')->where('user_id', $u->id)->whereNull('read_at')->count() : 0;
    }

    public static function markRead(int $id, User $u): void
    {
        DB::table('announcement_reads')->where('announcement_id', $id)->where('user_id', $u->id)->whereNull('read_at')->update(['read_at' => now()]);
    }

    public static function ack(int $id, User $u): void
    {
        DB::table('announcement_reads')->where('announcement_id', $id)->where('user_id', $u->id)->update(['read_at' => DB::raw('coalesce(read_at, '.DB::getPdo()->quote(now()->toDateTimeString()).')'), 'acked_at' => now()]);
    }

    /** The ones this person sent (the office sees all). */
    public static function sentBy(User $u): Builder
    {
        return Announcement::query()->with('user:id,first_name,last_name')->latest('id')
            ->when(! Chats::isOffice($u), fn ($q) => $q->where('logistichub_id', $u->logistichub_id ?: -1));
    }

    /** @return array{total: int, read: int, acked: int, people: Collection} */
    public static function stats(Announcement $a): array
    {
        $rows = DB::table('announcement_reads as r')->join('users as u', 'u.id', '=', 'r.user_id')->where('r.announcement_id', $a->id)
            ->orderByRaw('case when r.acked_at is null and r.read_at is null then 0 when r.acked_at is null then 1 else 2 end')->orderBy('u.first_name')
            ->get(['u.id', 'u.first_name', 'u.last_name', 'r.read_at', 'r.acked_at']);

        return ['total' => $rows->count(), 'read' => $rows->whereNotNull('read_at')->count(), 'acked' => $rows->whereNotNull('acked_at')->count(), 'people' => $rows];
    }

    /** 🔔 to those who have not read (or not pressed “Nabasa ko”). */
    public static function remind(Announcement $a): int
    {
        $ids = DB::table('announcement_reads')->where('announcement_id', $a->id)
            ->where(fn ($w) => $a->need_ack ? $w->whereNull('acked_at') : $w->whereNull('read_at'))->pluck('user_id');
        static::bell($a, $ids);

        return $ids->count();
    }

    public static function canManage(User $u, Announcement $a): bool
    {
        return Chats::isOffice($u) || ($u->panelcategory?->code === 'co' && (int) $a->logistichub_id === (int) $u->logistichub_id);
    }
}
DISPATCH_FILE_END_1

# ---------------------------------------------------------------- config/app.php
mkdir -p 'config'
cat > 'config/app.php' <<'DISPATCH_FILE_END_2'
<?php

return [

    /*
    |--------------------------------------------------------------------------
    | Application Name
    |--------------------------------------------------------------------------
    |
    | This value is the name of your application, which will be used when the
    | framework needs to place the application's name in a notification or
    | other UI elements where an application name needs to be displayed.
    |
    */

    'name' => env('APP_NAME', 'Laravel'),

    /*
    |--------------------------------------------------------------------------
    | Application Environment
    |--------------------------------------------------------------------------
    |
    | This value determines the "environment" your application is currently
    | running in. This may determine how you prefer to configure various
    | services the application utilizes. Set this in your ".env" file.
    |
    */

    'env' => env('APP_ENV', 'production'),

    /*
    |--------------------------------------------------------------------------
    | Application Debug Mode
    |--------------------------------------------------------------------------
    |
    | When your application is in debug mode, detailed error messages with
    | stack traces will be shown on every error that occurs within your
    | application. If disabled, a simple generic error page is shown.
    |
    */

    'debug' => (bool) env('APP_DEBUG', false),

    /*
    |--------------------------------------------------------------------------
    | Application URL
    |--------------------------------------------------------------------------
    |
    | This URL is used by the console to properly generate URLs when using
    | the Artisan command line tool. You should set this to the root of
    | the application so that it's available within Artisan commands.
    |
    */

    'url' => env('APP_URL', 'http://localhost'),

    /*
    |--------------------------------------------------------------------------
    | Application Timezone
    |--------------------------------------------------------------------------
    |
    | Here you may specify the default timezone for your application, which
    | will be used by the PHP date and date-time functions. The timezone
    | is set to "UTC" by default as it is suitable for most use cases.
    |
    */

    // Part 70: Philippine time for every page, the scheduler (07:40 / 07:45 reminders) and new records
    'timezone' => env('APP_TIMEZONE', 'Asia/Manila'),

    /*
    |--------------------------------------------------------------------------
    | Application Locale Configuration
    |--------------------------------------------------------------------------
    |
    | The application locale determines the default locale that will be used
    | by Laravel's translation / localization methods. This option can be
    | set to any locale for which you plan to have translation strings.
    |
    */

    'locale' => env('APP_LOCALE', 'en'),

    'fallback_locale' => env('APP_FALLBACK_LOCALE', 'en'),

    'faker_locale' => env('APP_FAKER_LOCALE', 'en_US'),

    /*
    |--------------------------------------------------------------------------
    | Encryption Key
    |--------------------------------------------------------------------------
    |
    | This key is utilized by Laravel's encryption services and should be set
    | to a random, 32 character string to ensure that all encrypted values
    | are secure. You should do this prior to deploying the application.
    |
    */

    'cipher' => 'AES-256-CBC',

    'key' => env('APP_KEY'),

    'previous_keys' => [
        ...array_filter(
            explode(',', env('APP_PREVIOUS_KEYS', ''))
        ),
    ],

    /*
    |--------------------------------------------------------------------------
    | Maintenance Mode Driver
    |--------------------------------------------------------------------------
    |
    | These configuration options determine the driver used to determine and
    | manage Laravel's "maintenance mode" status. The "cache" driver will
    | allow maintenance mode to be controlled across multiple machines.
    |
    | Supported drivers: "file", "cache"
    |
    */

    'maintenance' => [
        'driver' => env('APP_MAINTENANCE_DRIVER', 'file'),
        'store' => env('APP_MAINTENANCE_STORE', 'database'),
    ],

];
DISPATCH_FILE_END_2

# ---------------------------------------------------------------- tests/Feature/PhTimePart70Test.php
mkdir -p 'tests/Feature'
cat > 'tests/Feature/PhTimePart70Test.php' <<'DISPATCH_FILE_END_3'
<?php

use App\Models\User;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Illuminate\Support\Facades\Artisan;

uses(RefreshDatabase::class);

it('runs on Philippine time: pages, new records and the 7:40 / 7:45 reminders', function () {
    expect(config('app.timezone'))->toBe('Asia/Manila')
        ->and(now()->getTimezone()->getName())->toBe('Asia/Manila')
        ->and(now()->utcOffset())->toBe(480);

    $this->travelTo(\Illuminate\Support\Carbon::parse('2026-12-10 07:45:00', 'Asia/Manila'));
    $events = collect(app(\Illuminate\Console\Scheduling\Schedule::class)->dueEvents(app()))->map(fn ($e) => $e->command)->join(' ');
    expect($events)->toContain('floor:remind');
});
DISPATCH_FILE_END_3

echo "▶ Rebuilding the design"
npm run build

echo "▶ Clearing caches"
php artisan optimize:clear
php artisan queue:restart >/dev/null 2>&1 || true   # the worker picks up the new code

echo "▶ Running the tests"
php artisan test --filter='PhTimePart70Test' || echo "Some tests failed — send the red text for help."

echo
echo "✓ Done. Backup: $BACKUP"
echo "  On the server after deploying:  php artisan optimize:clear && php artisan queue:restart"
echo "  Start the app with:  PHP_CLI_SERVER_WORKERS=4 php artisan serve   (or open https://dispatchsystem.test in Herd)"
