#!/usr/bin/env bash
#
# Dispatch System — Part 51a · Chat send hindi na nagha-hang
# Only the files changed in this step; the rest of your project is left as it is.
#
#   cd ~/Desktop/Project/DispatchSystem
#   bash ~/Desktop/Project/part51a-chat-no-hang.sh

set -euo pipefail
[ -f artisan ] || { echo "Run this from inside your DispatchSystem project folder (the one with 'artisan')."; exit 1; }

STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP="../DispatchSystem-backup-$STAMP.tar.gz"
echo "▶ Backing up the project to $BACKUP"
tar -czf "$BACKUP" --exclude=vendor --exclude=node_modules --exclude=storage/logs .

echo "▶ Writing 6 files"

# ---------------------------------------------------------------- app/Filament/Chat/ChatInbox.php
mkdir -p 'app/Filament/Chat'
cat > 'app/Filament/Chat/ChatInbox.php' <<'DISPATCH_FILE_END_0'
<?php

namespace App\Filament\Chat;

use App\Models\BoxPhoto;
use App\Models\Boxissue;
use App\Models\Chat\ChatMessage;
use App\Models\Chat\ChatThread;
use App\Models\Invoice;
use App\Models\Invoiceissue;
use App\Models\Logistichub;
use App\Support\Chat\ChatPhotos;
use App\Support\Chat\Chats;
use App\Support\Live\Live;
use BackedEnum;
use Filament\Notifications\Notification;
use Filament\Pages\Page;
use Filament\Support\Icons\Heroicon;
use Illuminate\Support\Facades\Auth;
use Illuminate\Support\Facades\Storage;
use Illuminate\Support\Str;
use Livewire\Attributes\Url;
use Livewire\WithFileUploads;

/**
 * Part 51 (board 94): Chats for the office, a partner hub and a warehouse. One page, three panels;
 * each person sees only the chats they may (Chats::visible).
 */
abstract class ChatInbox extends Page
{
    use WithFileUploads;

    protected string $view = 'filament.chat.inbox';

    protected static string|BackedEnum|null $navigationIcon = Heroicon::OutlinedChatBubbleLeftRight;

    protected static ?string $navigationLabel = 'Chats';

    protected static ?string $title = 'Chats';

    protected static ?string $slug = 'chats';

    #[Url]
    public ?int $t = null;

    #[Url]
    public string $show = 'all';

    public string $search = '';

    public string $body = '';

    /** @var array<int, mixed> */
    public array $photos = [];

    /** @var array<int, mixed> new photos from the phone (made small there), added to $photos */
    public array $incoming = [];

    public ?int $newHub = null;

    public string $newBox = '';

    public static function canAccess(): bool
    {
        return Chats::ready() && (bool) Auth::user();
    }

    public function mount(): void
    {
        if ($this->t && ! $this->thread()) {
            $this->t = null;
        }
        if ($this->thread()) {
            Chats::markRead($this->thread(), Auth::user());
        }
    }

    public function thread(): ?ChatThread
    {
        return $this->t ? Chats::visible(Auth::user())->find($this->t) : null;
    }

    public function open(int $id): void
    {
        $this->t = $id;
        $this->body = '';
        $this->photos = [];
        if ($t = $this->thread()) {
            Chats::markRead($t, Auth::user());
        } else {
            $this->t = null;
        }
    }

    public function back(): void
    {
        $this->t = null;
    }

    /** Called by the poll and by Live: mark what is on screen as read. */
    public function tick(): void
    {
        if ($t = $this->thread()) {
            Chats::markRead($t, Auth::user());
        }
    }

    public function send(): void
    {
        $t = $this->thread();
        if (! $t) {
            Notification::make()->title('Hindi na maipadala: wala ka na sa chat na ito (ibang trip na, o pinatay ng office ang chat).')->warning()->send();
            $this->t = null;

            return;
        }
        $max = Chats::maxPhotos();
        $this->validate(['body' => 'nullable|string|max:2000', 'photos' => 'array|max:'.$max, 'photos.*' => 'image|max:12288'],
            ['photos.max' => 'Hanggang '.$max.' na larawan lang bawat mensahe.']);
        if (trim($this->body) === '' && ! $this->photos) {
            return;
        }
        try {
            $paths = array_map(fn ($f) => ChatPhotos::store($f), $this->photos);
            Chats::send($t, Auth::user(), $this->body, $paths);
        } catch (\Throwable $e) {
            report($e);
            Notification::make()->title('Hindi naipadala. Subukan ulit.')->body(Str::limit($e->getMessage(), 120))->danger()->send();

            return;
        }
        $this->body = '';
        $this->photos = [];
        $this->dispatch('chat-sent');
    }

    public function quick(int $i): void
    {
        $q = Chats::quick()[$i] ?? null;
        if ($q) {
            $this->body = $q[1];
            $this->send();
        }
    }

    public function updatedIncoming(): void
    {
        $this->validate(['incoming.*' => 'image|max:12288']);
        $this->photos = array_slice(array_merge($this->photos, $this->incoming), 0, Chats::maxPhotos());
        $this->incoming = [];
    }

    public function dropPhoto(int $i): void
    {
        unset($this->photos[$i]);
        $this->photos = array_values($this->photos);
    }

    /** “+ Box photos”: the chat's photos become box photos of that box (Box photos page). */
    public function toBoxPhotos(): void
    {
        $t = $this->thread();
        $inv = $t?->invoice_id ? Invoice::find($t->invoice_id) : null;
        if (! $inv) {
            return;
        }
        $have = BoxPhoto::where('invoice_id', $inv->id)->where('step', 'chat')->pluck('note')->all();
        $n = 0;
        foreach (ChatMessage::where('chat_thread_id', $t->id)->whereNotNull('photos')->get() as $m) {
            foreach ((array) $m->photos as $i => $p) {
                $key = 'chat:'.$m->id.':'.$i;
                if (in_array($key, $have, true) || ! Storage::disk('box')->exists($p)) {
                    continue;
                }
                $copy = preg_replace('#^chat/#', 'scan/chat/', $p);
                Storage::disk('box')->copy($p, $copy);
                BoxPhoto::create(['invoice_id' => $inv->id, 'invoice' => $inv->invoice, 'step' => 'chat', 'note' => $key, 'is_batch' => false, 'path' => $copy,
                    'size' => Storage::disk('box')->size($copy), 'deliverylog_id' => $t->deliverylog_id, 'warehouse_id' => $t->warehouse_id,
                    'logistichub_id' => $t->logistichub_id, 'user_id' => $m->user_id, 'taken_at' => $m->created_at]);
                $n++;
            }
        }
        Notification::make()->title($n ? $n.' larawan ang nasa Box photos na ng '.$inv->invoice : 'Wala nang bagong larawan na ilalagay.')->success()->send();
    }

    /** “+ Box issue”: a Box issue for the box, with the chat as remarks. */
    public function toBoxIssue(): void
    {
        $t = $this->thread();
        $inv = $t?->invoice_id ? Invoice::find($t->invoice_id) : null;
        if (! $inv) {
            return;
        }
        $type = Boxissue::firstOrCreate(['issue_type' => 'Reported in chat']);
        $text = ChatMessage::with('user:id,first_name')->where('chat_thread_id', $t->id)->latest('id')->limit(5)->get()->reverse()
            ->map(fn ($m) => ($m->user?->first_name ?: '?').': '.($m->body ?: '📷'))->join(' / ');
        $issue = Invoiceissue::create(['invoice' => $inv->invoice, 'invoice_id' => $inv->id, 'container_id' => $inv->container_id, 'boxissue_id' => $type->id,
            'remarks' => Str::limit('From chat: '.$text, 900), 'user_id' => Auth::id()]);
        Chats::send($t, Auth::user(), '📋 Ginawang Box issue #'.$issue->id);
        Notification::make()->title('Box issue #'.$issue->id.' ginawa')->success()->send();
    }

    /** Office: start a chat with a hub. A hub: the chat with the office. */
    public function startHub(): void
    {
        $u = Auth::user();
        $hubId = Chats::isOffice($u) ? $this->newHub : $u->logistichub_id;
        $hub = $hubId ? Logistichub::find($hubId) : null;
        if (! $hub) {
            return;
        }
        $this->open(Chats::forHub($hub)->id);
        $this->newHub = null;
    }

    /** Start (or open) the chat of a box by its invoice number. */
    public function startBox(): void
    {
        $inv = Invoice::where('invoice', trim($this->newBox))->first();
        if (! $inv) {
            Notification::make()->title('Walang box na '.trim($this->newBox))->warning()->send();

            return;
        }
        $t = Chats::forBox($inv);
        if (! Chats::canSee(Auth::user(), $t)) {
            Notification::make()->title('Hindi sakop ng '.(Auth::user()->panelcategory?->code === 'co' ? 'hub' : 'warehouse').' mo ang box na ito.')->warning()->send();

            return;
        }
        $this->newBox = '';
        $this->open($t->id);
    }

    protected function getViewData(): array
    {
        $u = Auth::user();
        $q = Chats::visible($u)->orderByDesc('last_message_at')->orderByDesc('id')
            ->when($this->search !== '', fn ($w) => $w->where(fn ($x) => $x->where('title', 'like', '%'.$this->search.'%')->orWhere('context', 'like', '%'.$this->search.'%')))
            ->when(in_array($this->show, ['stop', 'trip', 'box', 'hub'], true), fn ($w) => $w->where('kind', $this->show));
        $threads = $q->limit(80)->get();
        $unread = Chats::unread($u, $threads->pluck('id')->all());
        if ($this->show === 'unread') {
            $threads = $threads->filter(fn ($t) => ($unread[$t->id] ?? 0) > 0)->values();
        }
        $last = ChatMessage::with('user:id,first_name')->whereIn('id', ChatMessage::selectRaw('max(id)')->whereIn('chat_thread_id', $threads->pluck('id'))->groupBy('chat_thread_id'))->get()->keyBy('chat_thread_id');
        $t = $this->thread();
        $messages = $t ? ChatMessage::with('user:id,first_name,last_name,panelcategory_id', 'user.panelcategory:id,code')->where('chat_thread_id', $t->id)->latest('id')->limit(100)->get()->reverse()->values() : collect();
        $mineLast = $messages->where('user_id', $u->id)->last();

        return [
            'me' => $u,
            'office' => Chats::isOffice($u),
            'threads' => $threads,
            'unread' => $unread,
            'last' => $last,
            'thread' => $t,
            'messages' => $messages,
            'seenBy' => $mineLast && $mineLast->id === $messages->last()?->id ? Chats::readers($mineLast) : collect(),
            'quick' => Chats::quick(),
            'maxPhotos' => Chats::maxPhotos(),
            'hubs' => Chats::isOffice($u) ? Logistichub::orderBy('hub_name')->pluck('hub_name', 'id') : collect(),
            'poll' => Live::poll(),
            'live' => Live::client(),
            'kinds' => ['all' => 'Lahat', 'unread' => 'Hindi pa nababasa', 'stop' => 'Stops', 'trip' => 'Trips', 'box' => 'Boxes', 'hub' => 'Hubs'],
        ];
    }
}
DISPATCH_FILE_END_0

# ---------------------------------------------------------------- app/Providers/AppServiceProvider.php
mkdir -p 'app/Providers'
cat > 'app/Providers/AppServiceProvider.php' <<'DISPATCH_FILE_END_1'
<?php

namespace App\Providers;

use App\Models\Consolidator;
use App\Support\Navigation\DispatchNavigationManager;
use App\Support\Photos\PhotoShrinker;
use App\Support\SchemaMemo;
use Filament\Actions\DeleteAction;
use Filament\Forms\Components\FileUpload;
use Filament\Navigation\NavigationManager;
use Filament\Notifications\Notification;
use Filament\Schemas\Components\Section;
use Filament\Support\Assets\Css;
use Filament\Support\Assets\Js;
use Filament\Support\Facades\FilamentAsset;
use Filament\Tables\Table;
use Illuminate\Console\Events\CommandFinished;
use Illuminate\Database\Eloquent\Model;
use Illuminate\Database\Events\MigrationEnded;
use Illuminate\Database\Events\MigrationsEnded;
use Illuminate\Database\Events\SchemaLoaded;
use Illuminate\Database\QueryException;
use Illuminate\Database\Schema\Builder;
use Illuminate\Support\Facades\Event;
use Illuminate\Support\Facades\Queue;
use Illuminate\Support\ServiceProvider;

class AppServiceProvider extends ServiceProvider
{
    public function register(): void
    {
        // Speed: Schema::hasTable / hasColumn answers are remembered (App\Support\SchemaMemo); forgotten when migrations run.
        $this->app->extend('db.schema', fn ($schema) => $schema instanceof Builder ? new SchemaMemo($schema) : $schema);

        // Part 49: the whole system off (Developer panel): every panel checks it, on Livewire calls too.
        \Filament\Panel::configureUsing(fn (\Filament\Panel $panel) => $panel->authMiddleware([\App\Http\Middleware\SystemOffGate::class], isPersistent: true));
    }

    public function boot(): void
    {
        // Part 51: Live (Reverb) channels, only when the package is installed
        if (\App\Support\Live\Live::installed()) {
            \App\Support\Live\Live::useLocal();
            \Illuminate\Support\Facades\Broadcast::routes(['middleware' => ['web', 'auth']]);
            require base_path('routes/channels.php');
        }

        // Side menus: groups in the order of the work, clear names, numbers on what waits (App\Support\Navigation\Menu).
        $this->app->scoped(NavigationManager::class, fn () => new DispatchNavigationManager);

        // Forms are built with Filament schemas, which only pass the fields they render.
        Model::unguard();

        // Photos on this server or in a bucket (Settings → Photo storage): the public and box disks.
        \Illuminate\Support\Facades\Storage::extend('routed', function ($app, array $config) {
            $adapter = new \App\Support\Photos\Storage\RoutedAdapter($config['name'], $config);

            return new \Illuminate\Filesystem\FilesystemAdapter(new \League\Flysystem\Filesystem($adapter, $config), $adapter, $config);
        });
        // Local only: buckets as folders, to try the page without R2 (PHOTOS_FAKE_BUCKETS=1 in .env).
        if ($this->app->environment('local') && env('PHOTOS_FAKE_BUCKETS')) {
            \App\Support\Photos\Storage\PhotoStore::$fake = true;
        }
        // The page shows if a queue worker runs (Supervisor or Plesk): it is seen here.
        Event::listen(\Illuminate\Queue\Events\Looping::class, function () {
            static $last = 0;
            if (time() - $last > 60) {
                $last = time();
                \Illuminate\Support\Facades\Cache::put('photos.queue.seen', $last, 3600);
            }
        });

        Section::configureUsing(fn (Section $section) => $section->columnSpanFull());

        // Photos are made smaller on the phone before upload (longest side 1600 px), like the
        // Scan app and the Driver app. A 3 MB phone photo becomes a few hundred KB.
        // Non-photo files are not touched; small pictures (logos) are never made bigger.
        FileUpload::configureUsing(fn (FileUpload $upload) => $upload
            ->automaticallyResizeImagesMode('contain')
            ->automaticallyResizeImagesToWidth((string) PhotoShrinker::MAX_SIDE)
            ->automaticallyResizeImagesToHeight((string) PhotoShrinker::MAX_SIDE)
            ->imageResizeUpscale(false));

        // Consistent, roomier tables in every panel.
        Table::configureUsing(fn (Table $table) => $table
            ->paginationPageOptions([10, 25, 50, 100])
            ->defaultPaginationPageOption(25)
            ->striped());

        // Deleting something that is still in use (e.g. a truck that has trips) used to end in a
        // database error page. Show a clear message instead.
        DeleteAction::configureUsing(fn (DeleteAction $action) => $action->using(
            function (Model $record, DeleteAction $action): bool {
                try {
                    return (bool) $record->delete();
                } catch (QueryException $exception) {
                    if (! in_array($exception->getCode(), ['23000', '23503'], true)) {
                        throw $exception;
                    }

                    Notification::make()
                        ->title('Cannot delete this record')
                        ->body('It is still used by other records (for example trips or invoices). Remove those first.')
                        ->danger()
                        ->persistent()
                        ->send();

                    $action->halt();

                    return false;
                }
            },
        ));

        // Queue workers live for hours; start every job with fresh lookups.
        Queue::looping(function () {
            Consolidator::flushNameCache();
            SchemaMemo::reset();
        });

        // Tables changed: forget the remembered Schema answers.
        Event::listen([MigrationsEnded::class, MigrationEnded::class, SchemaLoaded::class], fn () => SchemaMemo::flush());
        Event::listen(CommandFinished::class, function ($e) {
            if (in_array($e->command, ['optimize:clear', 'cache:clear', 'migrate', 'migrate:fresh', 'migrate:rollback', 'migrate:refresh', 'migrate:reset', 'db:wipe'], true)) {
                SchemaMemo::flush();
            }
        });

        FilamentAsset::register([
            Js::make('barcode-scanner', resource_path('js/barcode-scanner.js')),
            Js::make('driver-offline', resource_path('js/driver-offline.js')),
            // Check photos: full screen with zoom, and Use photo / Retake right after a photo (board 68).
            Js::make('photo-viewer', resource_path('js/photo-viewer.js')),
            // The receiver signs on the driver's phone (Part 44).
            Js::make('sign-pad', resource_path('js/sign-pad.js')),
            // Table searches wait for Enter or the scanner (Part 45).
            Js::make('search-enter', resource_path('js/search-enter.js')),
            // Maps & routes: the stops map (Leaflet 1.9.4 + OpenStreetMap), only on the pages that show it.
            // Kept in resources/vendor so the server does not need node_modules (composer runs
            // filament:upgrade, which publishes these files, before any npm step).
            Js::make('leaflet', resource_path('vendor/leaflet/leaflet.js'))->loadedOnRequest(),
            Css::make('leaflet', resource_path('vendor/leaflet/leaflet.css'))->loadedOnRequest(),
            Js::make('trip-map', resource_path('js/trip-map.js'))->loadedOnRequest(),
            Js::make('truck-map', resource_path('js/truck-map.js'))->loadedOnRequest(),
        ]);
    }
}
DISPATCH_FILE_END_1

# ---------------------------------------------------------------- app/Support/Live/Live.php
mkdir -p 'app/Support/Live'
cat > 'app/Support/Live/Live.php' <<'DISPATCH_FILE_END_2'
<?php

namespace App\Support\Live;

use App\Models\AppSetting;
use Illuminate\Support\Facades\Artisan;
use Illuminate\Support\Facades\Cache;
use Illuminate\Support\Facades\Http;
use Illuminate\Support\Str;

/**
 * Part 51 (board 95): Live updates with Laravel Reverb, on this server. The keys are made here, not fetched anywhere.
 * When Reverb is not installed, not set up, or down, everything still works by polling: only slower.
 */
class Live
{
    public static function installed(): bool
    {
        return class_exists(\Laravel\Reverb\ReverbServiceProvider::class);
    }

    public static function configured(): bool
    {
        return filled(config('broadcasting.connections.reverb.key')) && config('broadcasting.default') === 'reverb';
    }

    /** Switched on in Developer › Live (default on once it is set up). */
    public static function enabled(): bool
    {
        return (bool) AppSetting::get('live.on', true);
    }

    public static function on(): bool
    {
        return static::installed() && static::configured() && static::enabled();
    }

    public static function serverHost(): string
    {
        $h = (string) (config('reverb.servers.reverb.host') ?: env('REVERB_SERVER_HOST') ?: '127.0.0.1');

        return in_array($h, ['0.0.0.0', ''], true) ? '127.0.0.1' : $h;
    }

    public static function serverPort(): int
    {
        return (int) (config('reverb.servers.reverb.port') ?: env('REVERB_SERVER_PORT') ?: 8080);
    }

    /**
     * Part 51a: the server sends to Reverb on this machine (127.0.0.1:8080), never through the site's own address:
     * that way a missing nginx line or a blocked own address cannot make a send wait. The phones still use the site's address.
     */
    public static function useLocal(): void
    {
        $opts = (array) config('broadcasting.connections.reverb.options', []);
        if (config('live.public') === null) {
            config(['live.public' => $opts]);
        }
        config([
            'broadcasting.connections.reverb.options' => ['host' => static::serverHost(), 'port' => static::serverPort(), 'scheme' => 'http', 'useTLS' => false, 'timeout' => 3],
            'broadcasting.connections.reverb.client_options' => ['timeout' => 3, 'connect_timeout' => 2],
        ]);
    }

    /** @return array{host?: string, port?: int, scheme?: string} the site's address, as the phones reach Reverb */
    public static function publicOptions(): array
    {
        return (array) (config('live.public') ?? config('broadcasting.connections.reverb.options', []));
    }

    /** Is the Reverb server answering on this machine? (looked at for 15 seconds) */
    public static function up(bool $fresh = false): bool
    {
        if ($fresh) {
            Cache::forget('live.up');
        }

        return (bool) Cache::remember('live.up', 15, function () {
            $s = @fsockopen(static::serverHost(), static::serverPort(), $e, $es, 0.5);
            if ($s) {
                fclose($s);

                return true;
            }

            return false;
        });
    }

    public static function live(): bool
    {
        // after a failed send, rest for a minute (the pages poll meanwhile) instead of making every send wait
        return static::on() && ! Cache::has('live.resting') && static::up();
    }

    /** Seconds between polls: slow when Live works (the open chat comes at once; the list every 30 s), the chosen interval when it does not. */
    public static function poll(): int
    {
        return static::live() ? 30 : max(5, (int) AppSetting::get('live.poll', 10));
    }

    /** What the browser needs to connect (the public key only; never the secret). */
    public static function client(): ?array
    {
        if (! static::live()) {
            return null;
        }
        $o = static::publicOptions();

        return ['key' => config('broadcasting.connections.reverb.key'), 'host' => $o['host'] ?? parse_url((string) config('app.url'), PHP_URL_HOST),
            'port' => (int) ($o['port'] ?? 443), 'tls' => ($o['scheme'] ?? 'https') === 'https'];
    }

    /** Send an event to the open pages; when Reverb is down nothing breaks, the pages still poll. */
    public static function broadcast(callable $make): void
    {
        if (! static::live()) {
            return;
        }
        // after the answer is sent to the phone: the person never waits for Live
        app()->terminating(function () use ($make) {
            try {
                broadcast($make());
            } catch (\Throwable $e) {
                Cache::put('live.last_error', now()->format('M j g:i A').' · '.Str::limit($e->getMessage(), 200), 86400);
                Cache::put('live.resting', true, 60);
                Cache::forget('live.up');
            }
        });
    }

    // ------------------------------------------------------------------ set up (Developer › Live (Reverb) › I-setup, or live:setup)

    /** Make the keys and put them in .env (only the ones missing). Returns the names written. */
    public static function setup(): array
    {
        $file = base_path('.env');
        $env = is_file($file) ? (string) file_get_contents($file) : '';
        $url = (string) config('app.url');
        $want = [
            'BROADCAST_CONNECTION' => 'reverb',
            'REVERB_APP_ID' => (string) random_int(100000, 999999),
            'REVERB_APP_KEY' => Str::lower(Str::random(20)),
            'REVERB_APP_SECRET' => Str::lower(Str::random(32)),
            'REVERB_HOST' => parse_url($url, PHP_URL_HOST) ?: 'localhost',
            'REVERB_PORT' => str_starts_with($url, 'https') ? '443' : '80',
            'REVERB_SCHEME' => str_starts_with($url, 'https') ? 'https' : 'http',
            'REVERB_SERVER_HOST' => '127.0.0.1',
            'REVERB_SERVER_PORT' => '8080',
        ];
        $written = [];
        foreach ($want as $k => $v) {
            if (preg_match('/^'.$k.'=(.*)$/m', $env, $m)) {
                if ($k === 'BROADCAST_CONNECTION' && trim($m[1]) !== 'reverb') {
                    $env = preg_replace('/^BROADCAST_CONNECTION=.*$/m', 'BROADCAST_CONNECTION=reverb', $env);
                    $written[] = $k;
                }

                continue;
            }
            $env = rtrim($env)."\n".$k.'='.$v;
            $written[] = $k;
        }
        if ($written) {
            file_put_contents($file, rtrim($env)."\n");
        }
        $cached = app()->configurationIsCached();
        Artisan::call('config:clear');
        if ($cached) {
            Artisan::call('config:cache');
        }
        AppSetting::put('live.on', true);
        Cache::forget('live.up');

        return $written;
    }

    /** The lines for Plesk › Apache & nginx Settings › Additional nginx directives. */
    public static function nginx(): string
    {
        return "location ^~ /app/ {\n    proxy_http_version 1.1;\n    proxy_set_header Upgrade \$http_upgrade;\n    proxy_set_header Connection \"Upgrade\";\n    proxy_set_header Host \$host;\n    proxy_read_timeout 60s;\n    proxy_pass http://".static::serverHost().':'.static::serverPort().";\n}\n"
            ."location ^~ /apps/ {\n    proxy_set_header Host \$host;\n    proxy_pass http://".static::serverHost().':'.static::serverPort().";\n}";
    }

    /** A Pusher-style signed GET path (what Reverb checks on its HTTP API). */
    public static function signed(string $path, string $key, string $secret, ?int $at = null): string
    {
        $q = 'auth_key='.$key.'&auth_timestamp='.($at ?? time()).'&auth_version=1.0';

        return $path.'?'.$q.'&auth_signature='.hash_hmac('sha256', "GET\n".$path."\n".$q, $secret);
    }

    /** Test from the server: Reverb runs here, and the site sends /app to it (nginx). @return array{ok: bool, steps: array<string, array{ok: bool, note: string}>} */
    public static function test(): array
    {
        $steps = [];
        $steps['installed'] = ['ok' => static::installed(), 'note' => static::installed() ? 'laravel/reverb' : 'hindi pa naka-install (composer)'];
        $steps['keys'] = ['ok' => static::configured(), 'note' => static::configured() ? 'naka-set sa .env' : 'pindutin ang I-setup'];
        $steps['running'] = ['ok' => static::up(true), 'note' => static::up() ? static::serverHost().':'.static::serverPort() : 'hindi tumatakbo · pinapaandar ng scheduler bawat minuto'];
        if (static::configured()) {
            $c = config('broadcasting.connections.reverb');
            $o = static::publicOptions();
            $base = ($o['scheme'] ?? 'https').'://'.($o['host'] ?? 'localhost')
                .(in_array((int) ($o['port'] ?? 443), [80, 443], true) ? '' : ':'.$o['port']);
            try {
                // Reverb's own API, signed with our keys: only Reverb answers 200 with "channels"; the site would answer 404
                $r = Http::timeout(5)->withoutVerifying()->get($base.static::signed('/apps/'.$c['app_id'].'/channels', $c['key'], $c['secret']));
                $ok = $r->ok() && is_array($r->json('channels'));
                $note = $ok ? 'dumadaan sa nginx papunta sa Reverb ('.$base.')' : 'sumagot ang site ng '.$r->status().': idagdag ang nginx directives';
            } catch (\Throwable $e) {
                $ok = false;
                $note = 'hindi maabot: '.Str::limit($e->getMessage(), 80);
            }
            $steps['nginx'] = ['ok' => $ok, 'note' => $note];
        } else {
            $steps['nginx'] = ['ok' => false, 'note' => 'pagkatapos ng I-setup'];
        }

        return ['ok' => collect($steps)->every(fn ($s) => $s['ok']), 'steps' => $steps];
    }
}
DISPATCH_FILE_END_2

# ---------------------------------------------------------------- resources/views/filament/chat/inbox.blade.php
mkdir -p 'resources/views/filament/chat'
cat > 'resources/views/filament/chat/inbox.blade.php' <<'DISPATCH_FILE_END_3'
<x-filament-panels::page>
@php
    $icBg = ['stop' => 'bg-[#fff1dc]', 'trip' => 'bg-[#e8f1fb]', 'box' => 'bg-[#fde7e4]', 'hub' => 'bg-[#efe9ff]'];
    $when = fn ($d) => ! $d ? '' : ($d->isToday() ? $d->format('g:i A') : ($d->isYesterday() ? 'Kahapon' : ($d->gt(now()->subDays(6)) ? $d->format('D') : $d->format('M j'))));
@endphp
<div class="ds-chat text-[#0e2433] dark:text-white"
     wire:poll.{{ $poll }}s="tick"
     x-data="dsChat(@js($live), @js($thread?->id))"
     x-on:chat-sent.window="$nextTick(() => scrollDown())">
    <div class="flex h-[calc(100vh-190px)] min-h-[520px] overflow-hidden rounded-2xl bg-white ring-1 ring-slate-200 dark:bg-white/5 dark:ring-white/10">

        {{-- the list --}}
        <aside @class(['w-full shrink-0 flex-col border-r border-slate-200 md:flex md:w-[340px] dark:border-white/10', 'hidden' => $thread, 'flex' => ! $thread])>
            <div class="flex items-center gap-2 px-4 pt-4">
                <b class="text-[20px] font-black">Chats</b>
                <span @class(['ml-auto rounded-full px-2.5 py-1 text-[11.5px] font-bold', 'bg-[#17895e]/10 text-[#17895e]' => $live, 'bg-[#fff1dc] text-[#8a5a00]' => ! $live])>{{ $live ? '● Live' : '◌ Bawat '.$poll.' seg' }}</span>
            </div>
            <div class="px-4 pt-3"><input type="search" wire:model.live.debounce.400ms="search" placeholder="Hanapin: pangalan, invoice, trip" class="h-10 w-full rounded-xl border-0 bg-[#f6f8fa] px-3 text-[13.5px] ring-1 ring-slate-200 dark:bg-white/5 dark:ring-white/10"></div>
            <div class="flex flex-wrap gap-1.5 px-4 py-3">
                @foreach ($kinds as $k => $l)
                    <button type="button" wire:click="$set('show', '{{ $k }}')" @class(['rounded-full px-3 py-1 text-[12px] font-bold', 'bg-[#0e2433] text-white dark:bg-white dark:text-[#0e2433]' => $show === $k, 'bg-[#f6f8fa] text-slate-600 ring-1 ring-slate-200 dark:bg-white/5 dark:text-slate-300 dark:ring-white/10' => $show !== $k])>{{ $l }}</button>
                @endforeach
            </div>
            <div class="flex-1 overflow-y-auto">
                @forelse ($threads as $t)
                    @php($n = $unread[$t->id] ?? 0)
                    @php($lm = $last[$t->id] ?? null)
                    <button type="button" wire:click="open({{ $t->id }})" wire:key="t-{{ $t->id }}" @class(['flex w-full items-start gap-3 border-t border-slate-100 px-4 py-3 text-left dark:border-white/5', 'bg-[#fff6d6] dark:bg-[#f6be00]/10' => $thread?->id === $t->id])>
                        <span class="grid size-10 shrink-0 place-items-center rounded-xl text-[16px] {{ $icBg[$t->kind] ?? 'bg-slate-100' }}">{{ $t->icon() }}</span>
                        <span class="flex min-w-0 flex-1 flex-col">
                            <span class="flex items-center gap-2"><b class="truncate text-[13.5px]">{{ $t->title }}</b><small class="ml-auto shrink-0 text-[11px] text-slate-400">{{ $when($t->last_message_at) }}</small></span>
                            <small class="truncate text-[12px] text-slate-500">{{ $t->context }}</small>
                            <span class="flex items-center gap-2">
                                <small @class(['truncate text-[12.5px]', 'font-bold text-[#0e2433] dark:text-white' => $n, 'text-slate-600 dark:text-slate-400' => ! $n])>{{ $lm ? (($lm->user_id === $me->id ? 'Ikaw' : ($lm->user?->first_name ?: '?')).': '.($lm->body ?: '📷 '.count((array) $lm->photos).' larawan')) : 'Wala pang mensahe' }}</small>
                                @if ($n)<span class="ml-auto shrink-0 rounded-full bg-[#d64236] px-1.5 text-[11px] font-black text-white">{{ $n }}</span>@endif
                            </span>
                        </span>
                    </button>
                @empty
                    <p class="px-6 py-10 text-center text-[13.5px] text-slate-500">Wala pang chat dito. Nagsisimula ang chat sa stop, box o trip: pindutin ang 💬 doon, o magsimula sa ibaba.</p>
                @endforelse
            </div>
            <div class="flex flex-col gap-2 border-t border-slate-200 p-3 dark:border-white/10">
                <form wire:submit="startBox" class="flex gap-2"><input wire:model="newBox" placeholder="Invoice ng box" class="h-9 min-w-0 flex-1 rounded-lg border-0 bg-[#f6f8fa] px-3 text-[13px] ring-1 ring-slate-200 dark:bg-white/5 dark:ring-white/10"><button class="h-9 rounded-lg bg-[#0e2433] px-3 text-[12.5px] font-bold text-white dark:bg-white dark:text-[#0e2433]">📦 Chat</button></form>
                @if ($office)
                    <form wire:submit="startHub" class="flex gap-2"><select wire:model="newHub" class="h-9 min-w-0 flex-1 rounded-lg border-0 bg-[#f6f8fa] px-2 text-[13px] ring-1 ring-slate-200 dark:bg-white/5 dark:ring-white/10"><option value="">Hub…</option>@foreach ($hubs as $id => $name)<option value="{{ $id }}">{{ $name }}</option>@endforeach</select><button class="h-9 rounded-lg bg-[#0e2433] px-3 text-[12.5px] font-bold text-white dark:bg-white dark:text-[#0e2433]">🏬 Chat</button></form>
                @elseif ($me->logistichub_id)
                    <button type="button" wire:click="startHub" class="h-9 rounded-lg bg-[#0e2433] px-3 text-[12.5px] font-bold text-white dark:bg-white dark:text-[#0e2433]">🏬 Chat sa office</button>
                @endif
            </div>
        </aside>

        {{-- the chat --}}
        <section @class(['min-w-0 flex-1 flex-col', 'flex' => $thread, 'hidden md:flex' => ! $thread])>
            @if ($thread)
                <header class="flex flex-wrap items-center gap-3 border-b border-slate-200 px-5 py-3.5 dark:border-white/10">
                    <button type="button" wire:click="back" class="grid size-9 place-items-center rounded-full bg-[#f6f8fa] md:hidden dark:bg-white/10" aria-label="Bumalik">‹</button>
                    <span class="grid size-11 place-items-center rounded-xl text-[18px] {{ $icBg[$thread->kind] ?? 'bg-slate-100' }}">{{ $thread->icon() }}</span>
                    <span class="flex min-w-0 flex-col"><b class="truncate text-[15.5px]">{{ $thread->title }}</b><small class="truncate text-[12.5px] text-slate-500">{{ $thread->context }}</small></span>
                    @if ($thread->invoice_id)
                        <span class="ml-auto flex gap-2">
                            <button type="button" wire:click="toBoxPhotos" class="rounded-lg bg-[#17895e]/10 px-3 py-1.5 text-[12.5px] font-bold text-[#17895e]">+ Box photos</button>
                            <button type="button" wire:click="toBoxIssue" wire:confirm="Gumawa ng Box issue para sa box na ito?" class="rounded-lg bg-[#fde7e4] px-3 py-1.5 text-[12.5px] font-bold text-[#a3241b]">+ Box issue</button>
                        </span>
                    @endif
                </header>
                <div x-ref="list" class="flex flex-1 flex-col gap-3 overflow-y-auto px-5 py-4">
                    @forelse ($messages as $m)
                        @php($mine = $m->user_id === $me->id)
                        <div wire:key="m-{{ $m->id }}" @class(['flex max-w-[78%] flex-col gap-1', 'items-end self-end' => $mine, 'items-start self-start' => ! $mine])>
                            <small class="text-[11px] text-slate-500">{{ $mine ? 'Ikaw' : trim(($m->user?->first_name ?: '?').' '.match ($m->user?->panelcategory?->code) { 'adm' => '(office)', 'co' => '(hub)', 'drv' => '(driver)', 'whse' => '(warehouse)', default => '' }) }} · {{ $m->created_at->format('g:i A') }}</small>
                            @if ($m->body)
                                <span @class(['whitespace-pre-line break-words rounded-2xl px-3.5 py-2 text-[14px]', 'bg-[#0e2433] text-white dark:bg-[#f6be00] dark:text-[#0e2433]' => $mine, 'bg-[#f6f8fa] ring-1 ring-slate-200 dark:bg-white/10 dark:ring-white/10' => ! $mine])>{{ $m->body }}</span>
                            @endif
                            @if ($m->photos)
                                <span class="flex flex-wrap gap-1.5">
                                    @foreach ((array) $m->photos as $i => $p)
                                        <a href="{{ $m->photoUrl($i) }}" target="_blank" class="block overflow-hidden rounded-xl ring-1 ring-slate-200 dark:ring-white/10"><img src="{{ $m->photoUrl($i) }}" alt="Larawan {{ $i + 1 }}" loading="lazy" class="h-[110px] w-[140px] object-cover"></a>
                                    @endforeach
                                </span>
                            @endif
                        </div>
                    @empty
                        <p class="m-auto text-center text-[13.5px] text-slate-500">Simulan ang usapan. Makikita ito ng {{ match ($thread->kind) { 'stop', 'trip' => 'office, ng hub at ng crew ng trip', 'box' => 'office, ng hub at ng warehouse ng box', default => 'office at ng hub' } }} lang.</p>
                    @endforelse
                    @if ($seenBy->isNotEmpty())
                        <small class="self-end text-[11px] text-[#17895e]">✓ Nabasa ni {{ $seenBy->pluck('first_name')->join(', ') }}</small>
                    @endif
                </div>
                <div class="flex flex-col gap-2 border-t border-slate-200 px-4 pb-4 pt-3 dark:border-white/10">
                    <div class="flex flex-wrap gap-1.5">
                        @foreach ($quick as $i => $q)
                            <button type="button" wire:click="quick({{ $i }})" class="h-8 rounded-full bg-[#f6f8fa] px-3 text-[12.5px] font-bold ring-1 ring-slate-200 dark:bg-white/5 dark:ring-white/10">{{ $q[0] }}</button>
                        @endforeach
                    </div>
                    @if ($photos)
                        <div class="flex flex-wrap gap-2">
                            @foreach ($photos as $i => $f)
                                <span class="relative" wire:key="p-{{ $i }}">
                                    @if (method_exists($f, 'isPreviewable') && $f->isPreviewable())<img src="{{ $f->temporaryUrl() }}" class="h-[64px] w-[80px] rounded-lg object-cover">@else<span class="grid h-[64px] w-[80px] place-items-center rounded-lg bg-slate-100">📷</span>@endif
                                    <button type="button" wire:click="dropPhoto({{ $i }})" class="absolute -right-1.5 -top-1.5 grid size-5 place-items-center rounded-full bg-[#0e2433] text-[11px] text-white">×</button>
                                </span>
                            @endforeach
                        </div>
                    @endif
                    @error('photos') <small class="text-[12px] text-[#d64236]">{{ $message }}</small> @enderror
                    @error('photos.*') <small class="text-[12px] text-[#d64236]">{{ $message }}</small> @enderror
                    @error('incoming.*') <small class="text-[12px] text-[#d64236]">{{ $message }}</small> @enderror
                    <form wire:submit="send" class="flex items-center gap-2">
                        <label class="grid size-11 shrink-0 cursor-pointer place-items-center rounded-full bg-[#f6f8fa] text-[18px] ring-1 ring-slate-200 dark:bg-white/10 dark:ring-white/10" title="Larawan (hanggang {{ $maxPhotos }})">
                            📷<input type="file" accept="image/*" multiple class="hidden" x-on:change="pick($event)">
                        </label>
                        <textarea wire:model="body" rows="1" placeholder="Mensahe…" x-on:keydown.enter="if (! $event.shiftKey) { $event.preventDefault(); $wire.send() }" class="min-h-11 min-w-0 flex-1 resize-none rounded-2xl border-0 bg-[#f6f8fa] px-4 py-2.5 text-[14px] ring-1 ring-slate-200 dark:bg-white/5 dark:ring-white/10"></textarea>
                        <button type="submit" wire:loading.attr="disabled" class="h-11 shrink-0 rounded-full bg-[#f6be00] px-5 text-[14px] font-black text-[#0e2433]">Ipadala</button>
                    </form>
                    <small x-show="busy" class="text-[12px] text-slate-500">Pinapaliit ang larawan…</small>
                </div>
            @else
                <div class="m-auto max-w-[380px] px-6 text-center text-[14px] text-slate-500">Pumili ng chat sa kaliwa. Bawat chat ay nakakabit sa stop, box, trip o hub, kaya alam agad kung ano ang pinag-uusapan.</div>
            @endif
        </section>
    </div>
</div>
@include('filament.chat.script')
</x-filament-panels::page>
DISPATCH_FILE_END_3

# ---------------------------------------------------------------- resources/views/filament/delivery/pages/chat.blade.php
mkdir -p 'resources/views/filament/delivery/pages'
cat > 'resources/views/filament/delivery/pages/chat.blade.php' <<'DISPATCH_FILE_END_4'
<x-filament-panels::page>
<div class="ds-sa ds-dr ds-fd ds-cht" wire:poll.{{ $poll }}s="tick" x-data="dsChat(@js($live), @js($thread?->id))" x-on:chat-sent.window="$nextTick(() => scrollDown())">
    <section class="ds-sa__screen">
        <header class="ds-fd__top">
            <button type="button" wire:click="back" class="ds-fd__back" aria-label="Bumalik">‹</button>
            <span><small>{{ $thread ? $thread->context : 'Office at hub ng trip mo' }}</small><strong>{{ $thread ? $thread->icon().' '.$thread->title : 'Chat' }}</strong></span>
            <em @class(['ds-cht__live', 'is-on' => $live])>{{ $live ? '● Live' : '◌ '.$poll.'s' }}</em>
        </header>

        @if (! $thread)
            <a href="{{ static::getUrl(['trip' => 1]) }}" class="ds-cht__row is-new"><i>🚚</i><span><b>Chat ng trip</b><small>Sa office at sa hub, tungkol sa buong trip</small></span></a>
            @forelse ($threads as $t)
                @php($n = $unread[$t->id] ?? 0)
                @php($lm = $last[$t->id] ?? null)
                <button type="button" wire:click="open({{ $t->id }})" wire:key="t-{{ $t->id }}" class="ds-cht__row">
                    <i>{{ $t->icon() }}</i>
                    <span><b>{{ $t->title }}</b><small>{{ $lm ? (($lm->user_id === $me->id ? 'Ikaw' : ($lm->user?->first_name ?: '?')).': '.($lm->body ?: '📷 Larawan')) : $t->context }}</small></span>
                    @if ($n)<em>{{ $n }}</em>@endif
                </button>
            @empty
                <p class="ds-sa__note">Pindutin ang 💬 sa isang box para mag-chat tungkol sa stop na iyon.</p>
            @endforelse
        @else
            <div x-ref="list" class="ds-cht__list">
                @forelse ($messages as $m)
                    @php($mine = $m->user_id === $me->id)
                    <div wire:key="m-{{ $m->id }}" @class(['ds-cht__msg', 'is-me' => $mine])>
                        <small>{{ $mine ? 'Ikaw' : ($m->user?->first_name ?: '?').match ($m->user?->panelcategory?->code) { 'adm' => ' (office)', 'co' => ' (hub)', 'drv' => ' (driver)', default => '' } }} · {{ $m->created_at->format('g:i A') }}</small>
                        @if ($m->body)<span>{{ $m->body }}</span>@endif
                        @if ($m->photos)
                            <span class="ds-cht__pics">@foreach ((array) $m->photos as $i => $p)<a href="{{ $m->photoUrl($i) }}" target="_blank"><img src="{{ $m->photoUrl($i) }}" alt="Larawan {{ $i + 1 }}" loading="lazy"></a>@endforeach</span>
                        @endif
                    </div>
                @empty
                    <p class="ds-cht__empty">Simulan ang usapan. Makikita ito ng office at ng hub ng trip.</p>
                @endforelse
                @if ($seenBy->isNotEmpty())<small class="ds-cht__seen">✓ Nabasa ni {{ $seenBy->pluck('first_name')->join(', ') }}</small>@endif
            </div>

            <div class="ds-cht__quick">@foreach ($quick as $i => $q)<button type="button" wire:click="quick({{ $i }})">{{ $q[0] }}</button>@endforeach</div>
            @if ($photos)
                <div class="ds-cht__drafts">
                    @foreach ($photos as $i => $f)
                        <span wire:key="p-{{ $i }}">@if (method_exists($f, 'isPreviewable') && $f->isPreviewable())<img src="{{ $f->temporaryUrl() }}" alt="">@else<i>📷</i>@endif<button type="button" wire:click="dropPhoto({{ $i }})" aria-label="Alisin">×</button></span>
                    @endforeach
                </div>
            @endif
            @error('photos') <small class="ds-cht__err">{{ $message }}</small> @enderror
            @error('photos.*') <small class="ds-cht__err">{{ $message }}</small> @enderror
            @error('incoming.*') <small class="ds-cht__err">{{ $message }}</small> @enderror
            @error('body') <small class="ds-cht__err">{{ $message }}</small> @enderror
            <small x-show="busy" class="ds-cht__busy">Pinapaliit ang larawan…</small>
            <form wire:submit="send" class="ds-cht__bar">
                <label aria-label="Larawan">📷<input type="file" accept="image/*" multiple hidden x-on:change="pick($event)"></label>
                <input wire:model="body" placeholder="Mensahe…" autocomplete="off">
                <button type="submit" wire:loading.attr="disabled" wire:target="send,quick"><span wire:loading.remove wire:target="send,quick">Ipadala</span><span wire:loading wire:target="send,quick">…</span></button>
            </form>
        @endif
    </section>
</div>
@include('filament.chat.script')
</x-filament-panels::page>
DISPATCH_FILE_END_4

# ---------------------------------------------------------------- tests/Feature/ChatPart51Test.php
mkdir -p 'tests/Feature'
cat > 'tests/Feature/ChatPart51Test.php' <<'DISPATCH_FILE_END_5'
<?php

use App\Filament\Chat\ChatInbox;
use App\Filament\Company\Pages\Chats as CompanyChats;
use App\Filament\Delivery\Pages\Chat as DriverChat;
use App\Filament\Dev\Pages\LiveReverb;
use App\Filament\Pages\ChatSettings;
use App\Filament\Pages\Chats as AdminChats;
use App\Filament\Warehouse\Pages\Chats as WarehouseChats;
use App\Models\AppSetting;
use App\Models\BoxPhoto;
use App\Models\Chat\ChatMessage;
use App\Models\Chat\ChatThread;
use App\Models\Deliverylog;
use App\Models\Invoice;
use App\Models\Invoiceissue;
use App\Models\Logistichub;
use App\Models\Tripinvoice;
use App\Models\TripCrew;
use App\Models\User;
use App\Support\Chat\ChatPhotos;
use App\Support\Chat\Chats;
use App\Support\Live\Live;
use Database\Seeders\DemoSeeder;
use Filament\Facades\Filament;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Illuminate\Http\UploadedFile;
use Illuminate\Support\Facades\Storage;
use Livewire\Livewire;

uses(RefreshDatabase::class);

beforeEach(function () {
    $this->seed(DemoSeeder::class);
    Storage::fake('box');
    $this->admin = User::where('email', 'admin@example.com')->firstOrFail();
    $this->co = User::where('email', 'company@example.com')->firstOrFail();
    $this->wh = User::where('email', 'warehouse@example.com')->firstOrFail();
    $this->drv = User::where('email', 'driver@example.com')->firstOrFail();
    $this->hub = Logistichub::findOrFail($this->co->logistichub_id);
    $this->other = tap($this->hub->replicate()->fill(['hub_name' => 'Davao Partner Hub']))->save();
    $this->coOther = tap($this->co->replicate()->fill(['email' => 'davao@example.com', 'logistichub_id' => $this->other->id]))->save();

    $tpl = Invoice::firstOrFail();
    $this->box = tap($tpl->replicate()->fill(['invoice' => 'CH51-1', 'receiver_name' => 'GRACE SANTOS', 'receiver_city' => 'CEBU CITY', 'warehouse_id' => $this->wh->warehouse_id]))->save();
    $this->trip = tap(Deliverylog::firstOrFail()->replicate()->fill(['trip_number' => 'CEB-H2', 'logistichub_id' => $this->hub->id]))->save();
    $this->stop = Tripinvoice::create(['invoice' => 'CH51-1', 'invoice_id' => $this->box->id, 'deliverylog_id' => $this->trip->id, 'logistichub_id' => $this->hub->id]);
    TripCrew::firstOrCreate(['deliverylog_id' => $this->trip->id, 'user_id' => $this->drv->id], ['role' => 'driver']);
    $this->otherTrip = tap(Deliverylog::firstOrFail()->replicate()->fill(['trip_number' => 'DVO-3', 'logistichub_id' => $this->other->id, 'truck_id' => null]))->save();
});

// the query of the Driver chat test must not stay for the next tests
afterEach(fn () => Livewire::withQueryParams([]));

it('makes the chat of the work once, with a label from the work', function () {
    $t = Chats::forStop($this->stop);
    expect($t->kind)->toBe('stop')
        ->and($t->title)->toBe('Stop · Grace Santos')
        ->and($t->context)->toContain('CH51-1')->toContain('Trip CEB-H2')
        ->and($t->logistichub_id)->toBe($this->hub->id)
        ->and(Chats::forStop($this->stop)->id)->toBe($t->id)
        ->and(Chats::forTrip($this->trip)->title)->toBe('Trip CEB-H2')
        ->and(Chats::forHub($this->hub)->title)->toContain($this->hub->hub_name)
        ->and(ChatThread::count())->toBe(3);
});

it('shows a chat only to the office, its own hub, the crew of the trip and the warehouse of the box', function () {
    $stop = Chats::forStop($this->stop);
    $box = Chats::forBox($this->box);
    $davao = Chats::forTrip($this->otherTrip);
    $davaoHub = Chats::forHub($this->other);

    expect(Chats::visible($this->admin)->count())->toBe(4)
        ->and(Chats::canSee($this->co, $stop))->toBeTrue()
        ->and(Chats::canSee($this->co, $davao))->toBeFalse()
        ->and(Chats::canSee($this->co, $davaoHub))->toBeFalse()
        ->and(Chats::canSee($this->coOther, $davao))->toBeTrue()
        ->and(Chats::canSee($this->coOther, $stop))->toBeFalse()
        ->and(Chats::canSee($this->drv, $stop))->toBeTrue()
        ->and(Chats::canSee($this->drv, $davao))->toBeFalse()
        ->and(Chats::canSee($this->drv, $box))->toBeFalse()
        ->and(Chats::canSee($this->wh, $box))->toBeTrue()
        ->and(Chats::canSee($this->wh, $stop))->toBeFalse();

    // the office switches one hub off: that hub sees nothing; switched off for drivers: drivers see nothing
    AppSetting::put('chat.off_hubs', json_encode([$this->hub->id]));
    expect(Chats::canSee($this->co, $stop))->toBeFalse()->and(Chats::canSee($this->coOther, $davao))->toBeTrue();
    AppSetting::put('chat.on.driver', false);
    expect(Chats::canSee($this->drv, $stop))->toBeFalse();
});

it('sends a message: bell to the others, unread until opened, and who read it', function () {
    $t = Chats::forStop($this->stop);
    Chats::send($t, $this->drv, 'Wala po tao sa bahay');

    expect(ChatMessage::where('chat_thread_id', $t->id)->count())->toBe(1)
        ->and($t->fresh()->last_message_at)->not->toBeNull()
        ->and(Chats::unread($this->drv))->toBe([])
        ->and(Chats::unread($this->co))->toBe([$t->id => 1])
        ->and(Chats::unread($this->admin))->toBe([$t->id => 1])
        ->and(Chats::unread($this->coOther))->toBe([])
        ->and($this->co->notifications()->count())->toBe(1)
        ->and($this->admin->notifications()->count())->toBe(1)
        ->and($this->coOther->notifications()->count())->toBe(0)
        ->and($this->drv->notifications()->count())->toBe(0);

    Chats::markRead($t, $this->co);
    $m = ChatMessage::latest('id')->first();
    expect(Chats::unread($this->co))->toBe([])->and(Chats::readers($m)->pluck('id')->all())->toBe([$this->co->id]);
});

it('keeps photos small on the photo disk and shows them only to the people of the chat', function () {
    $t = Chats::forStop($this->stop);
    $path = ChatPhotos::store(UploadedFile::fake()->image('box.jpg', 3000, 2000));
    Storage::disk('box')->assertExists($path);
    [$w, $h] = getimagesizefromstring(Storage::disk('box')->get($path));
    expect(max($w, $h))->toBe(1600)->and($path)->toStartWith('chat/');

    $m = Chats::send($t, $this->drv, null, [$path]);
    $this->actingAs($this->co)->get(route('chat.photo', ['message' => $m->id, 'n' => 0]))->assertOk()->assertHeader('Content-Type', 'image/jpeg');
    $this->actingAs($this->coOther)->get(route('chat.photo', ['message' => $m->id, 'n' => 0]))->assertForbidden();
    $this->actingAs($this->co)->get(route('chat.photo', ['message' => $m->id, 'n' => 3]))->assertNotFound();
});

it('chats on the Chats page: send, quick reply, and one tap for box photos and a box issue', function () {
    Filament::setCurrentPanel(Filament::getPanel('company'));
    $this->actingAs($this->co);
    $t = Chats::forBox($this->box);
    $m = Chats::send($t, $this->admin, 'Basa ba ang box?', [ChatPhotos::store(UploadedFile::fake()->image('a.jpg', 800, 600))]);

    Livewire::test(CompanyChats::class)
        ->assertSee($t->title)
        ->call('open', $t->id)
        ->assertSee('Basa ba ang box?')
        ->set('body', 'Oo, basa ang gilid')
        ->call('send')
        ->assertSet('body', '')
        ->call('quick', 3)
        ->call('toBoxPhotos')
        ->call('toBoxPhotos')
        ->call('toBoxIssue');

    expect(ChatMessage::where('chat_thread_id', $t->id)->pluck('body')->all())->toContain('Oo, basa ang gilid', 'Salamat, ayos na.')
        ->and(BoxPhoto::where('invoice_id', $this->box->id)->where('step', 'chat')->count())->toBe(1)
        ->and(Invoiceissue::where('invoice', 'CH51-1')->first()?->remarks)->toContain('Oo, basa ang gilid')
        ->and(Chats::unread($this->co))->toBe([]);

    // another hub's chat cannot be opened, even by its number
    $davao = Chats::forTrip($this->otherTrip);
    Livewire::test(CompanyChats::class)->call('open', $davao->id)->assertSet('t', null);
});

it('lets each panel start the right chats', function () {
    Filament::setCurrentPanel(Filament::getPanel('admin'));
    $this->actingAs($this->admin);
    Livewire::test(AdminChats::class)->set('newHub', $this->other->id)->call('startHub')->assertSet('t', Chats::forHub($this->other)->id);

    Filament::setCurrentPanel(Filament::getPanel('warehouse'));
    $this->actingAs($this->wh);
    Livewire::test(WarehouseChats::class)->set('newBox', 'CH51-1')->call('startBox')->assertSet('t', Chats::forBox($this->box)->id);

    Filament::setCurrentPanel(Filament::getPanel('company'));
    $this->actingAs($this->coOther);
    Livewire::test(CompanyChats::class)->set('newBox', 'CH51-1')->call('startBox')->assertSet('t', null);
    Livewire::test(CompanyChats::class)->call('startHub')->assertSet('t', Chats::forHub($this->other)->id);
});

it('opens the chat of a stop from the 💬 in the Driver app', function () {
    $this->trip->forceFill(['is_current' => true, 'is_active' => true, 'truck_id' => \App\Models\Truckcrew::where('crew', $this->drv->id)->value('truck_id') ?? $this->trip->truck_id])->save();
    $dt = \App\Support\DriverTrip::for($this->drv);
    if (! $dt->trip || ! $dt->boxes()->whereKey($this->stop->id)->exists()) {
        $this->stop->update(['deliverylog_id' => $dt->trip?->id ?? $this->trip->id]);
    }
    Filament::setCurrentPanel(Filament::getPanel('delivery'));
    $this->actingAs($this->drv);
    $tripId = \App\Support\DriverTrip::for($this->drv)->trip?->id;
    expect($tripId)->not->toBeNull();

    $c = Livewire::withQueryParams(['stop' => $this->stop->id])->test(DriverChat::class);
    $t = ChatThread::where('kind', 'stop')->where('ref_id', $this->stop->id)->firstOrFail();
    $c->assertSet('t', $t->id)->set('body', 'Nandito na po ako')->call('send');
    expect($t->messages()->first()->body)->toBe('Nandito na po ako');

    Livewire::withQueryParams(['trip' => 1])->test(DriverChat::class)->assertSet('t', ChatThread::where('kind', 'trip')->where('ref_id', $tripId)->value('id'));
});

it('deletes chats after the days kept, with their photos', function () {
    $t = Chats::forStop($this->stop);
    $p = ChatPhotos::store(UploadedFile::fake()->image('x.jpg', 100, 100));
    $old = Chats::send($t, $this->drv, 'luma', [$p]);
    $old->forceFill(['created_at' => now()->subDays(100)])->save();
    Chats::send($t, $this->drv, 'bago');

    $this->artisan('chat:prune')->assertSuccessful();
    expect(ChatMessage::pluck('body')->all())->toBe(['bago']);
    Storage::disk('box')->assertMissing($p);
});

it('saves Settings › Chat', function () {
    Filament::setCurrentPanel(Filament::getPanel('admin'));
    $this->actingAs($this->admin);
    Livewire::test(ChatSettings::class)
        ->set('warehouse', false)->call('toggleHub', $this->other->id)->set('keepDays', 30)->set('maxPhotos', 2)
        ->set('quick', [['Ok', 'Sige po'], ['', '']])
        ->call('save')->assertHasNoErrors();

    expect(Chats::on('warehouse'))->toBeFalse()->and(Chats::offHubs())->toBe([$this->other->id])
        ->and(Chats::keepDays())->toBe(30)->and(Chats::maxPhotos())->toBe(2)->and(Chats::quick())->toBe([['Ok', 'Sige po']]);

    $this->actingAs($this->co);
    expect(ChatSettings::canAccess())->toBeFalse();
});

it('works without Reverb: Live is off, sending still works, the developer page explains', function () {
    expect(Live::on())->toBe(Live::installed() && Live::configured())
        ->and(Live::nginx())->toContain('location ^~ /app/ {')->toContain('proxy_pass http://127.0.0.1:8080');
    AppSetting::put('live.poll', 5);
    if (! Live::live()) {
        expect(Live::poll())->toBe(5)->and(Live::client())->toBeNull();
    }
    Live::broadcast(fn () => throw new RuntimeException('must not be called when Live is off'));

    $this->artisan('reverb:keep')->assertSuccessful();
    if (! Live::installed()) {
        $this->artisan('live:setup')->assertFailed();
    }
    $test = Live::test();
    expect($test['steps'])->toHaveKeys(['installed', 'keys', 'running', 'nginx']);

    $this->artisan('dev:grant', ['email' => 'dev@example.com', '--new' => true])->assertSuccessful();
    Filament::setCurrentPanel(Filament::getPanel('dev'));
    $this->actingAs(User::where('email', 'dev@example.com')->first());
    Livewire::test(LiveReverb::class)->assertSee('Live (Reverb)')->assertSee('location ^~ /app/', false)->call('setPoll', 30)->call('runTest')->call('$set', 'way', 'b')->assertSee('setup-reverb.sh');
    expect((int) AppSetting::get('live.poll'))->toBe(30);
});

it('signs the Reverb API check the way Pusher does, and sends only /app/ and /apps/ to Reverb', function () {
    $p = Live::signed('/apps/123/channels', 'kkk', 'sss', 1700000000);
    expect($p)->toBe('/apps/123/channels?auth_key=kkk&auth_timestamp=1700000000&auth_version=1.0&auth_signature='
        .hash_hmac('sha256', "GET\n/apps/123/channels\nauth_key=kkk&auth_timestamp=1700000000&auth_version=1.0", 'sss'))
        ->and(Live::nginx())->not->toContain('location /app {')->toContain('location ^~ /apps/ {');
});

it('51a: the server sends to Reverb on this machine with a short wait; the phones keep the site address', function () {
    config(['live.public' => null, 'broadcasting.connections.reverb.options' => ['host' => 'wmsv2.example.net', 'port' => 443, 'scheme' => 'https']]);
    Live::useLocal();
    Live::useLocal(); // twice is fine: the site address is kept from the first time
    expect(config('broadcasting.connections.reverb.options'))->toMatchArray(['host' => '127.0.0.1', 'port' => 8080, 'scheme' => 'http', 'timeout' => 3])
        ->and(config('broadcasting.connections.reverb.client_options.connect_timeout'))->toBe(2)
        ->and(Live::publicOptions())->toBe(['host' => 'wmsv2.example.net', 'port' => 443, 'scheme' => 'https']);

    \Illuminate\Support\Facades\Cache::put('live.resting', true, 60);
    expect(Live::live())->toBeFalse();
});

it('51a: says so when a message cannot be sent, instead of doing nothing', function () {
    $davao = Chats::forTrip($this->otherTrip);
    Filament::setCurrentPanel(Filament::getPanel('delivery'));
    $this->actingAs($this->drv);
    Livewire::test(DriverChat::class)->set('t', $davao->id)->set('body', 'hello')->call('send')
        ->assertSet('t', null)->assertNotified();
    expect(ChatMessage::count())->toBe(0);
});
DISPATCH_FILE_END_5

echo "▶ Rebuilding the design"
npm run build

echo "▶ Clearing caches"
php artisan optimize:clear

echo "▶ Running the tests"
php artisan test --filter=ChatPart51 || echo "Some tests failed — send the red text for help."

echo
echo "✓ Done. Backup: $BACKUP"
echo "  Start the app with:  PHP_CLI_SERVER_WORKERS=4 php artisan serve   (or open https://dispatchsystem.test in Herd)"
