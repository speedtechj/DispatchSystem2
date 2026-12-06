#!/usr/bin/env bash
#
# Dispatch System — Part 52b · Chat: Ipadala laging nandiyan, mabilis kahit walang Live
# Only the files changed in this step; the rest of your project is left as it is.
#
#   cd ~/Desktop/Project/DispatchSystem
#   bash ~/Desktop/Project/part52b-chat-fix.sh

set -euo pipefail
[ -f artisan ] || { echo "Run this from inside your DispatchSystem project folder (the one with 'artisan')."; exit 1; }

STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP="../DispatchSystem-backup-$STAMP.tar.gz"
echo "▶ Backing up the project to $BACKUP"
tar -czf "$BACKUP" --exclude=vendor --exclude=node_modules --exclude=storage/logs .
rm -f 'resources/views/filament/chat/script.blade.php'

echo "▶ Writing 5 files"

# ---------------------------------------------------------------- app/Filament/Chat/ChatInbox.php
mkdir -p 'app/Filament/Chat'
# Part 52b: undo the 52a line in AppServiceProvider (it needed a file that 52a did not include: the 500 error)
if grep -q "filament.chat.head" app/Providers/AppServiceProvider.php; then
  sed -i.bak52b -e "/Part 52a: the chat helpers in the head of every panel/d" -e "/filament.chat.head/d" app/Providers/AppServiceProvider.php && rm -f app/Providers/AppServiceProvider.php.bak52b
  echo "  ✓ AppServiceProvider: tinanggal ang linya ng 52a"
fi

cat > 'app/Filament/Chat/ChatInbox.php' <<'DISPATCH_FILE_END_0'
<?php

namespace App\Filament\Chat;

use App\Models\BoxPhoto;
use App\Models\Boxissue;
use App\Models\Chat\ChatMessage;
use App\Models\Chat\ChatThread;
use App\Models\Invoice;
use App\Models\Invoiceissue;
use App\Support\Chat\ChatPhotos;
use App\Support\Chat\Chats;
use App\Support\Chat\People;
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

    /** all · unread · dm · group · work (box, stop, trip, hub) */
    #[Url]
    public string $tab = 'all';

    /** One search: a person's name, or a box's invoice (board 96). */
    public string $q = '';

    public string $body = '';

    /** @var array<int, mixed> */
    public array $photos = [];

    /** @var array<int, mixed> new photos from the phone (made small there), added to $photos */
    public array $incoming = [];

    /** ✏️ Bagong mensahe */
    public bool $newOpen = false;

    public string $nTab = 'all';

    public string $nq = '';

    /** @var list<int> */
    public array $picked = [];

    public string $groupName = '';

    /** A photo just taken in the Scan app, sent with the first message of the box chat. */
    #[\Livewire\Attributes\Locked]
    public ?int $scanPhoto = null;

    public static function canAccess(): bool
    {
        return Chats::ready() && (bool) Auth::user();
    }

    public function mount(): void
    {
        People::touch(Auth::user());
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

    // ------------------------------------------------------------------ Part 52: people, like Messenger

    public function openNew(): void
    {
        $this->newOpen = true;
        $this->picked = [];
        $this->nTab = 'all';
        $this->nq = '';
        $this->groupName = '';
    }

    public function closeNew(): void
    {
        $this->newOpen = false;
    }

    public function pick(int $id): void
    {
        $this->picked = in_array($id, $this->picked, true) ? array_values(array_diff($this->picked, [$id])) : [...$this->picked, $id];
    }

    /** Start: one person = their chat (the same one every time); two or more = a new group. */
    public function start(): void
    {
        $me = Auth::user();
        $ids = People::contacts($me)->whereIn('id', $this->picked)->pluck('id')->all();
        if (! $ids) {
            return;
        }
        $t = count($ids) === 1 ? People::direct($me, \App\Models\User::find($ids[0])) : People::group($me, $ids, trim($this->groupName) ?: null);
        $this->newOpen = false;
        $this->q = '';
        $this->tab = 'all';
        $this->open($t->id);
    }

    /** Tap a person (search result or the “online now” row). */
    public function person(int $id): void
    {
        $other = People::contacts(Auth::user())->firstWhere('id', $id);
        if (! $other) {
            Notification::make()->title('Hindi mo puwedeng i-message ang taong ito.')->warning()->send();

            return;
        }
        $this->q = '';
        $this->open(People::direct(Auth::user(), $other)->id);
    }

    /** The search was an invoice: open (or start) the chat of that box. */
    public function box(): void
    {
        $inv = $this->findBox($this->q);
        if (! $inv) {
            return;
        }
        $t = Chats::forBox($inv);
        if (! Chats::canSee(Auth::user(), $t)) {
            Notification::make()->title('Hindi sakop ng '.(Auth::user()->panelcategory?->code === 'co' ? 'hub' : 'warehouse').' mo ang box na ito.')->warning()->send();

            return;
        }
        $this->q = '';
        $this->open($t->id);
    }

    protected function findBox(string $q): ?Invoice
    {
        $q = strtoupper(trim($q));
        if (strlen($q) < 4 || Auth::user()->panelcategory?->code === 'drv') {
            return null;
        }

        return Invoice::where('invoice', $q)->first() ?? (ctype_digit($q) ? Invoice::where('invoice', 'like', '%'.$q)->orderBy('id')->first() : null);
    }

    public function react(int $messageId, string $emoji): void
    {
        $t = $this->thread();
        if ($t && ChatMessage::where('chat_thread_id', $t->id)->whereKey($messageId)->exists()) {
            People::react($messageId, Auth::user(), $emoji);
        }
    }

    /** 👍 when nothing is typed. */
    public function like(): void
    {
        $this->body = '👍';
        $this->send();
    }

    public function setTab(string $tab): void
    {
        $this->tab = in_array($tab, ['all', 'unread', 'dm', 'group', 'work'], true) ? $tab : 'all';
    }

    /** Called by the poll and by Live: mark what is on screen as read. */
    public function tick(): void
    {
        People::touch(Auth::user());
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
            if ($this->scanPhoto && ($sp = ChatPhotos::fromBoxPhoto($this->scanPhoto, Auth::user()))) {
                array_unshift($paths, $sp);
            }
            $this->scanPhoto = null;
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

    public function dropScanPhoto(): void
    {
        $this->scanPhoto = null;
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

    protected function getViewData(): array
    {
        $u = Auth::user();
        $people = People::ready();
        $contacts = $people ? People::contacts($u) : collect();
        $q = trim($this->q);
        $list = Chats::visible($u)->orderByDesc('last_message_at')->orderByDesc('id')
            ->when($this->tab === 'dm', fn ($w) => $w->where('kind', 'dm'))
            ->when($this->tab === 'group', fn ($w) => $w->where('kind', 'group'))
            ->when($this->tab === 'work', fn ($w) => $w->whereIn('kind', ['stop', 'trip', 'box', 'hub']))
            ->when($q !== '', fn ($w) => $w->whereNotIn('kind', ['dm'])->where(fn ($x) => $x->where('title', 'like', '%'.$q.'%')->orWhere('context', 'like', '%'.$q.'%')))
            ->limit(60)->get();
        $unread = Chats::unread($u, $list->pluck('id')->all());
        if ($this->tab === 'unread') {
            $list = $list->filter(fn ($t) => ($unread[$t->id] ?? 0) > 0)->values();
        }
        $last = ChatMessage::with('user:id,first_name')->whereIn('id', ChatMessage::selectRaw('max(id)')->whereIn('chat_thread_id', $list->pluck('id'))->groupBy('chat_thread_id'))->get()->keyBy('chat_thread_id');
        $rows = $list->map(fn ($t) => ['t' => $t, 'look' => People::look($t, $u), 'last' => $last[$t->id] ?? null, 'n' => $unread[$t->id] ?? 0]);

        $t = $this->thread();
        $messages = $t ? ChatMessage::with('user:id,first_name,last_name,panelcategory_id', 'user.panelcategory:id,code')->where('chat_thread_id', $t->id)->latest('id')->limit(100)->get()->reverse()->values() : collect();
        $mineLast = $messages->where('user_id', $u->id)->last();
        $card = fn ($p) => People::card($p) + ['trip' => $p->panelcategory?->code === 'drv' ? People::driverTrip($p) : null];
        $drivers = $contacts->filter(fn ($p) => $p->panelcategory?->code === 'drv');
        $match = fn ($p, string $s) => $s === '' || str_contains(mb_strtolower(trim($p->first_name.' '.$p->last_name)), mb_strtolower($s));
        $sections = [];
        if ($this->newOpen) {
            $pool = $contacts->filter(fn ($p) => $match($p, trim($this->nq)));
            if ($this->nTab === 'drv') {
                $d = $pool->filter(fn ($p) => $p->panelcategory?->code === 'drv')->map($card);
                $sections = array_filter(['🟢 ONLINE NGAYON' => $d->where('on', true)->values()->all(), 'IBA PA' => $d->where('on', false)->values()->all()]);
            } else {
                foreach ($pool->groupBy(fn ($p) => match ($p->panelcategory?->code) { 'adm' => '0Office', 'co' => '1'.($p->logistichub?->hub_name ?? 'Partner hub'), 'whse' => '2'.($p->warehouse?->name ?? 'Warehouse'), 'drv' => '3Drivers', default => '4Iba pa' })->sortKeys() as $k => $g) {
                    $sections[mb_strtoupper(mb_substr($k, 1))] = $g->map($card)->sortByDesc('on')->values()->all();
                }
            }
        }

        return [
            'me' => $u,
            'peopleOn' => $people,
            'rows' => $rows,
            'thread' => $t,
            'look' => $t ? People::look($t, $u) : null,
            'messages' => $messages,
            'reacts' => People::reactions($messages->pluck('id')->all()),
            'seenBy' => $mineLast && $mineLast->id === $messages->last()?->id ? Chats::readers($mineLast) : collect(),
            'quick' => Chats::quick(),
            'maxPhotos' => Chats::maxPhotos(),
            'poll' => $t && ! Live::live() ? 3 : Live::poll(), // Part 52b: an open chat without Live checks every 3 s
            'live' => Live::client(),
            'tabs' => ['all' => 'Lahat', 'unread' => 'Hindi pa nababasa', 'dm' => '👤 Mga tao', 'group' => '👥 Grupo', 'work' => '📦 Box at stop'],
            'onlineDrivers' => $u->panelcategory?->code === 'drv' ? [] : $drivers->filter(fn ($p) => People::online($p->id))->take(10)->map($card)->values()->all(),
            'top' => $contacts->map($card)->sortByDesc('on')->take(8)->values()->all(),
            'found' => $q !== '' ? $contacts->filter(fn ($p) => $match($p, $q))->take(8)->map($card)->values()->all() : [],
            'foundBox' => $q !== '' ? $this->findBox($q) : null,
            'sections' => $sections,
            'driversTab' => $drivers->isNotEmpty(),
            'reactions' => People::REACTIONS,
            'scanPhotoUrl' => $this->scanPhoto ? route('box-photos.show', $this->scanPhoto) : null,
        ];
    }
}
DISPATCH_FILE_END_0

# ---------------------------------------------------------------- app/Support/Live/Live.php
mkdir -p 'app/Support/Live'
cat > 'app/Support/Live/Live.php' <<'DISPATCH_FILE_END_1'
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

    /** Seconds between polls: when Live works the open chat comes at once and the list is checked every 10 s, the chosen interval when it does not. */
    public static function poll(): int
    {
        return static::live() ? 10 : max(5, (int) AppSetting::get('live.poll', 10));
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
DISPATCH_FILE_END_1

# ---------------------------------------------------------------- resources/views/filament/chat/head.blade.php
mkdir -p 'resources/views/filament/chat'
cat > 'resources/views/filament/chat/head.blade.php' <<'DISPATCH_FILE_END_2'
{{-- Part 52a: the chat helpers, loaded once in the head of every panel. The panels open pages without a full reload,
     so a script inside a page would come too late for Alpine. --}}
<style>[x-cloak] { display: none !important; }</style>
<script>
    window.dsShrinkPhoto = window.dsShrinkPhoto || function (file, max = 1600, q = 0.8) {
        return new Promise((done) => {
            if (! file.type.startsWith('image/') || typeof createImageBitmap !== 'function') { done(file); return; }
            createImageBitmap(file, { imageOrientation: 'from-image' }).then((img) => {
                const k = Math.min(1, max / Math.max(img.width, img.height));
                const c = document.createElement('canvas');
                c.width = Math.round(img.width * k); c.height = Math.round(img.height * k);
                c.getContext('2d').drawImage(img, 0, 0, c.width, c.height);
                c.toBlob((b) => done(b ? new File([b], (file.name || 'photo').replace(/\.\w+$/, '') + '.jpg', { type: 'image/jpeg' }) : file), 'image/jpeg', q);
            }).catch(() => done(file));
        });
    };
    window.dsLive = window.dsLive || function (cfg) {
        if (! cfg) return Promise.resolve(null);
        if (window.dsEcho) return Promise.resolve(window.dsEcho);
        const load = (src) => new Promise((ok, no) => { const s = document.createElement('script'); s.src = src; s.onload = ok; s.onerror = no; document.head.appendChild(s); });
        return load('https://cdn.jsdelivr.net/npm/pusher-js@8.4.0/dist/web/pusher.min.js')
            .then(() => load('https://cdn.jsdelivr.net/npm/laravel-echo@2.1.6/dist/echo.iife.js'))
            .then(() => {
                const E = window.Echo && window.Echo.default ? window.Echo.default : window.Echo;
                window.dsEcho = new E({ broadcaster: 'reverb', key: cfg.key, wsHost: cfg.host, wsPort: cfg.port, wssPort: cfg.port, forceTLS: cfg.tls,
                    enabledTransports: ['ws', 'wss'], authEndpoint: '/broadcasting/auth',
                    auth: { headers: { 'X-CSRF-TOKEN': document.querySelector('meta[name=csrf-token]')?.content || '' } } });
                return window.dsEcho;
            }).catch(() => null);
    };
    // Part 52a: a plain function, so x-data="dsChat(...)" works also when the page is opened without a full reload (the panels are SPA).
    window.dsChat = window.dsChat || ((live, threadId) => ({
            busy: false,
            channel: null,
            draft: '',
            emoji: false,
            etab: '🕘',
            quickOpen: false,
            pickFor: null,
            put(e) {
                const box = this.$refs.box || this.$el.querySelector('[data-chat-box]');
                if (! box) return;
                const at = box.selectionStart ?? box.value.length;
                box.value = box.value.slice(0, at) + e + box.value.slice(box.selectionEnd ?? at);
                box.dispatchEvent(new Event('input', { bubbles: true }));
                this.draft = box.value;
                try { box.focus(); box.setSelectionRange(at + e.length, at + e.length); } catch (err) {}
            },
            init() {
                this.scrollDown();
                const list = () => this.$el.querySelector('[x-ref=list]');
                new MutationObserver(() => { const l = list(); if (l && l.scrollHeight - l.scrollTop - l.clientHeight < 240) this.scrollDown(); })
                    .observe(this.$el, { childList: true, subtree: true });
                this.listen(threadId);
                this.$wire.$watch('t', (id) => { this.listen(id); this.draft = ''; setTimeout(() => this.scrollDown(), 60); });
            },
            listen(id) {
                if (! live) return;
                window.dsLive(live).then((echo) => {
                    if (! echo) return;
                    if (this.channel) echo.leave(this.channel);
                    this.channel = id ? 'chat.' + id : null;
                    if (id) echo.private(this.channel).listen('.message', () => this.$wire.tick());
                });
            },
            scrollDown() { const l = this.$el.querySelector('[x-ref=list]'); if (l) l.scrollTop = l.scrollHeight; },
            async pick(e) {
                const files = Array.from(e.target.files || []);
                e.target.value = '';
                if (! files.length) return;
                this.busy = true;
                const small = await Promise.all(files.map((f) => window.dsShrinkPhoto(f)));
                this.$wire.uploadMultiple('incoming', small, () => { this.busy = false; }, () => { this.busy = false; });
            },
        }));
</script>
DISPATCH_FILE_END_2

# ---------------------------------------------------------------- resources/views/filament/chat/inbox.blade.php
mkdir -p 'resources/views/filament/chat'
cat > 'resources/views/filament/chat/inbox.blade.php' <<'DISPATCH_FILE_END_3'
<x-filament-panels::page>
{{-- Part 52b: loaded by Livewire before the page starts, also when it opens without a full reload --}}
@assets
@include('filament.chat.head')
@endassets
@php
    $when = fn ($d) => ! $d ? '' : ($d->isToday() ? $d->format('g:i A') : ($d->isYesterday() ? 'Kahapon' : ($d->gt(now()->subDays(6)) ? $d->format('D') : $d->format('M j'))));
    $field = 'border-0 bg-[#f0f2f5] ring-0 focus:ring-2 focus:ring-[#1877f2] dark:bg-white/10';
@endphp
<div class="ds-chat text-[#0e2433] dark:text-white"
     wire:poll.{{ $poll }}s="tick"
     x-data="dsChat(@js($live), @js($thread?->id))"
     x-on:chat-sent.window="draft = ''; emoji = false; $nextTick(() => scrollDown())">
    <div class="relative flex h-[calc(100vh-190px)] min-h-[560px] overflow-hidden rounded-2xl bg-white ring-1 ring-slate-200 dark:bg-white/5 dark:ring-white/10">

        {{-- A · the list --}}
        <aside @class(['w-full shrink-0 flex-col border-r border-slate-200 md:flex md:w-[380px] dark:border-white/10', 'hidden' => $thread, 'flex' => ! $thread])>
            <div class="flex items-center gap-2 px-4 pt-4">
                <b class="text-[22px] font-black">Chats</b>
                <span @class(['ml-auto rounded-full px-2.5 py-1 text-[11.5px] font-bold', 'bg-[#17895e]/10 text-[#17895e]' => $live, 'bg-[#fff1dc] text-[#8a5a00]' => ! $live])>{{ $live ? '● Live' : '◌ Bawat '.$poll.' seg' }}</span>
                @if ($peopleOn)
                    <button type="button" wire:click="openNew" class="grid size-10 place-items-center rounded-full bg-[#f6be00] text-[17px]" title="Bagong mensahe" aria-label="Bagong mensahe">✏️</button>
                @endif
            </div>
            <div class="px-4 pt-3"><input type="search" wire:model.live.debounce.350ms="q" placeholder="🔍 Hanapin ang tao o invoice" class="h-11 w-full rounded-full px-4 text-[14px] {{ $field }}"></div>

            @if ($q === '')
                @if ($onlineDrivers)
                    <div class="flex flex-col gap-1.5 px-4 pt-3">
                        <small class="text-[11.5px] font-bold text-slate-400">🟢 DRIVER NA ONLINE NGAYON</small>
                        <div class="flex gap-3 overflow-x-auto pb-1">
                            @foreach ($onlineDrivers as $p)
                                <button type="button" wire:click="person({{ $p['id'] }})" class="flex w-[60px] shrink-0 flex-col items-center gap-1" title="{{ $p['trip'] ?: $p['role'] }}">
                                    @include('filament.chat.avatar', ['a' => $p, 'size' => 'size-12 text-[16px]'])
                                    <small class="w-full truncate text-center text-[11px] text-slate-600 dark:text-slate-300">{{ $p['short'] }}</small>
                                </button>
                            @endforeach
                        </div>
                    </div>
                @endif
                <div class="flex flex-wrap gap-1.5 px-4 py-3">
                    @foreach ($tabs as $k => $l)
                        <button type="button" wire:click="setTab('{{ $k }}')" @class(['rounded-full px-3 py-1.5 text-[12.5px] font-bold', 'bg-[#e7f0ff] text-[#1d5bbf] dark:bg-[#1877f2]/25 dark:text-white' => $tab === $k, 'text-slate-600 hover:bg-[#f6f8fa] dark:text-slate-300 dark:hover:bg-white/5' => $tab !== $k])>{{ $l }}</button>
                    @endforeach
                </div>
            @else
                <div class="flex flex-col gap-1 px-2 pt-3">
                    @if ($found)
                        <small class="px-3 text-[11.5px] font-bold text-slate-400">MGA TAO</small>
                        @foreach ($found as $p)
                            <button type="button" wire:click="person({{ $p['id'] }})" class="flex items-center gap-3 rounded-xl px-2.5 py-2 text-left hover:bg-[#f6f8fa] dark:hover:bg-white/5">
                                @include('filament.chat.avatar', ['a' => $p, 'size' => 'size-10 text-[14px]'])
                                <span class="flex flex-col"><b class="text-[14px]">{{ $p['name'] }}</b><small class="text-[12px] text-slate-500">{{ $p['role'] }} · {{ $p['seen'] }}</small></span>
                            </button>
                        @endforeach
                    @endif
                    @if ($foundBox)
                        <small class="px-3 pt-2 text-[11.5px] font-bold text-slate-400">BOX</small>
                        <button type="button" wire:click="box" class="flex items-center gap-3 rounded-xl bg-[#fff6d6] px-2.5 py-2.5 text-left dark:bg-[#f6be00]/10">
                            <span class="grid size-10 place-items-center rounded-full bg-[#fff1dc] text-[17px]">📦</span>
                            <span class="flex flex-col"><b class="text-[14px]">Chat tungkol sa {{ $foundBox->invoice }}</b><small class="text-[12px] text-slate-500">{{ \Illuminate\Support\Str::title($foundBox->receiver_name) }} · {{ \Illuminate\Support\Str::title($foundBox->receiver_city) }}</small></span>
                        </button>
                    @endif
                    @if ($rows->isNotEmpty())<small class="px-3 pt-2 text-[11.5px] font-bold text-slate-400">MGA CHAT</small>@endif
                </div>
            @endif

            <div class="flex-1 overflow-y-auto px-2 pb-2">
                @forelse ($rows as $r)
                    @php($lm = $r['last'])
                    <button type="button" wire:click="open({{ $r['t']->id }})" wire:key="t-{{ $r['t']->id }}" @class(['flex w-full items-center gap-3 rounded-xl px-2.5 py-2.5 text-left', 'bg-[#e7f0ff] dark:bg-[#1877f2]/20' => $thread?->id === $r['t']->id, 'hover:bg-[#f6f8fa] dark:hover:bg-white/5' => $thread?->id !== $r['t']->id])>
                        @include('filament.chat.avatar', ['a' => $r['look'], 'size' => 'size-12 text-[16px]'])
                        <span class="flex min-w-0 flex-1 flex-col">
                            <span class="flex gap-2"><b @class(['truncate text-[14.5px]', 'font-black' => $r['n'], 'font-semibold' => ! $r['n']])>{{ $r['look']['name'] }}</b><small class="ml-auto shrink-0 text-[11.5px] text-slate-400">{{ $when($r['t']->last_message_at) }}</small></span>
                            <span class="flex items-center gap-2"><small @class(['truncate text-[13px]', 'font-bold text-[#0e2433] dark:text-white' => $r['n'], 'text-slate-500' => ! $r['n']])>{{ $lm ? (($lm->user_id === $me->id ? 'Ikaw: ' : (in_array($r['t']->kind, ['dm'], true) ? '' : ($lm->user?->first_name ?: '?').': ')).($lm->body ?: '📷 Larawan')) : ($r['look']['sub'] ?: 'Wala pang mensahe') }}</small>
                                @if ($r['n'])<i class="ml-auto size-2.5 shrink-0 rounded-full bg-[#1877f2]"></i>@endif</span>
                        </span>
                    </button>
                @empty
                    <p class="px-6 py-10 text-center text-[13.5px] text-slate-500">{{ $q !== '' ? ($found || $foundBox ? '' : 'Walang tao o box na “'.$q.'”.') : 'Wala pa. Pindutin ang ✏️ para mag-message sa isang tao o grupo.' }}</p>
                @endforelse
            </div>
        </aside>

        {{-- the chat --}}
        <section @class(['min-w-0 flex-1 flex-col', 'flex' => $thread, 'hidden md:flex' => ! $thread])>
            @if ($thread)
                <header class="flex flex-wrap items-center gap-3 border-b border-slate-200 px-5 py-3 dark:border-white/10">
                    <button type="button" wire:click="back" class="grid size-9 place-items-center rounded-full bg-[#f0f2f5] md:hidden dark:bg-white/10" aria-label="Bumalik">‹</button>
                    @include('filament.chat.avatar', ['a' => $look, 'size' => 'size-11 text-[16px]'])
                    <span class="flex min-w-0 flex-col"><b class="truncate text-[16px]">{{ $look['name'] }}</b><small class="truncate text-[12.5px] text-slate-500">{{ $look['sub'] }}</small></span>
                    <span class="ml-auto flex items-center gap-1.5">
                        @if ($thread->invoice_id)
                            <button type="button" wire:click="toBoxPhotos" class="rounded-lg bg-[#17895e]/10 px-3 py-1.5 text-[12.5px] font-bold text-[#17895e]">+ Box photos</button>
                            <button type="button" wire:click="toBoxIssue" wire:confirm="Gumawa ng Box issue para sa box na ito?" class="rounded-lg bg-[#fde7e4] px-3 py-1.5 text-[12.5px] font-bold text-[#a3241b]">+ Box issue</button>
                        @endif
                        <span class="grid size-10 place-items-center rounded-full bg-[#f0f2f5] text-[16px] opacity-40 dark:bg-white/10" title="Tawag: susunod">📞</span>
                        <span class="grid size-10 place-items-center rounded-full bg-[#f0f2f5] text-[16px] opacity-40 dark:bg-white/10" title="Video: susunod">🎥</span>
                    </span>
                </header>
                <div x-ref="list" class="flex flex-1 flex-col gap-1.5 overflow-y-auto px-6 py-4">
                    @forelse ($messages as $m)
                        @php($mine = $m->user_id === $me->id)
                        @php($big = \App\Support\Chat\People::onlyEmoji($m->body) && ! $m->photos)
                        @php($showWho = ! $mine && $thread->kind !== 'dm' && ($loop->first || $messages[$loop->index - 1]->user_id !== $m->user_id))
                        <div wire:key="m-{{ $m->id }}" @class(['group flex max-w-[66%] flex-col gap-0.5', 'items-end self-end' => $mine, 'items-start self-start' => ! $mine])>
                            @if ($showWho)<small class="px-3 text-[11.5px] text-slate-500">{{ $m->user?->first_name ?: '?' }}</small>@endif
                            @if ($m->body)
                                <button type="button" x-on:click="pickFor = pickFor === {{ $m->id }} ? null : {{ $m->id }}" title="{{ $m->created_at->format('M j, g:i A') }}"
                                    @class(['whitespace-pre-line break-words text-left', 'px-1 text-[40px] leading-none' => $big, 'rounded-[20px] px-4 py-2 text-[14.5px] leading-snug' => ! $big,
                                        'bg-[#1877f2] text-white' => $mine && ! $big, 'bg-[#f0f2f5] dark:bg-white/10' => ! $mine && ! $big])>{{ $m->body }}</button>
                            @endif
                            @if ($m->photos)
                                <span class="flex flex-wrap gap-1.5">
                                    @foreach ((array) $m->photos as $i => $p)
                                        <a href="{{ $m->photoUrl($i) }}" target="_blank" class="block overflow-hidden rounded-xl ring-1 ring-slate-200 dark:ring-white/10"><img src="{{ $m->photoUrl($i) }}" alt="Larawan {{ $i + 1 }}" loading="lazy" class="h-[120px] w-[150px] object-cover"></a>
                                    @endforeach
                                </span>
                            @endif
                            <span x-show="pickFor === {{ $m->id }}" x-cloak class="flex gap-0.5 rounded-full bg-white px-1.5 py-1 shadow-lg ring-1 ring-slate-200 dark:bg-[#1c2a36] dark:ring-white/10">
                                @foreach ($reactions as $e)<button type="button" x-on:click="$wire.react({{ $m->id }}, @js($e)); pickFor = null" class="grid size-8 place-items-center rounded-full text-[19px] hover:bg-[#f0f2f5] dark:hover:bg-white/10">{{ $e }}</button>@endforeach
                            </span>
                            @if ($reacts[$m->id] ?? null)<span class="-mt-2 rounded-full bg-white px-1.5 text-[13px] shadow ring-1 ring-slate-200 dark:bg-[#1c2a36] dark:ring-white/10">{{ $reacts[$m->id] }}</span>@endif
                        </div>
                    @empty
                        <p class="m-auto text-center text-[13.5px] text-slate-500">Simulan ang usapan. 👋</p>
                    @endforelse
                    @if ($seenBy->isNotEmpty())
                        <small class="self-end text-[11.5px] text-slate-400">✓✓ Nakita ni {{ $seenBy->pluck('first_name')->join(', ') }}</small>
                    @endif
                </div>
                <div class="flex flex-col gap-2 px-4 pb-4 pt-2">
                    @if ($scanPhotoUrl)
                        <span class="flex items-center gap-2 rounded-xl bg-[#f0f2f5] px-3 py-2 text-[12.5px] dark:bg-white/5"><img src="{{ $scanPhotoUrl }}" class="h-10 w-12 rounded-lg object-cover" alt="">Kasama ang larawang kinuha sa scan<button type="button" wire:click="dropScanPhoto" class="ml-auto px-2">✕</button></span>
                    @endif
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
                        <label class="grid size-11 shrink-0 cursor-pointer place-items-center rounded-full bg-[#f0f2f5] text-[18px] dark:bg-white/10" title="Larawan (hanggang {{ $maxPhotos }})">
                            📷<input type="file" accept="image/*" multiple class="hidden" x-on:change="pick($event)">
                        </label>
                        <span class="relative flex min-w-0 flex-1 items-center">
                            <textarea x-ref="box" wire:model="body" rows="1" placeholder="Aa" x-on:input="draft = $event.target.value" x-on:keydown.enter="if (! $event.shiftKey) { $event.preventDefault(); $wire.send() }" class="min-h-11 w-full resize-none rounded-[22px] py-2.5 pl-4 pr-20 text-[14.5px] {{ $field }}"></textarea>
                            <button type="button" x-on:click="quickOpen = ! quickOpen; emoji = false" class="absolute right-11 grid size-9 place-items-center rounded-full text-[17px]" title="Mabilis na sagot">⚡</button>
                            <button type="button" x-on:click="emoji = ! emoji; quickOpen = false" class="absolute right-1.5 grid size-9 place-items-center rounded-full text-[20px]" :class="emoji && 'bg-[#e7f0ff] dark:bg-white/10'" title="Emoji">😊</button>
                            <div x-show="emoji" x-cloak x-on:click.outside="emoji = false" class="absolute bottom-[54px] right-0 z-20 flex w-[360px] flex-col gap-2 rounded-2xl bg-white p-3 shadow-2xl ring-1 ring-slate-200 dark:bg-[#1c2a36] dark:ring-white/10">
                                <span class="flex gap-1">@foreach (\App\Support\Chat\People::EMOJI as $k => $list)<button type="button" x-on:click="etab = @js($k)" class="rounded-lg px-2.5 py-1 text-[16px]" :class="etab === @js($k) ? 'bg-[#e7f0ff] dark:bg-white/10' : 'opacity-60'">{{ $k }}</button>@endforeach</span>
                                @foreach (\App\Support\Chat\People::EMOJI as $k => $list)
                                    <div x-show="etab === @js($k)" class="grid grid-cols-8 gap-1">@foreach ($list as $e)<button type="button" x-on:click="put(@js($e))" class="grid size-9 place-items-center rounded-lg text-[22px] hover:bg-[#f0f2f5] dark:hover:bg-white/10">{{ $e }}</button>@endforeach</div>
                                @endforeach
                            </div>
                            <div x-show="quickOpen" x-cloak x-on:click.outside="quickOpen = false" class="absolute bottom-[54px] right-0 z-20 flex w-[360px] flex-col gap-1 rounded-2xl bg-white p-2 shadow-2xl ring-1 ring-slate-200 dark:bg-[#1c2a36] dark:ring-white/10">
                                @foreach ($quick as $i => $qr)<button type="button" wire:click="quick({{ $i }})" x-on:click="quickOpen = false" class="rounded-xl px-3 py-2 text-left text-[13px] hover:bg-[#f0f2f5] dark:hover:bg-white/10"><b>{{ $qr[0] }}</b> · <span class="text-slate-500">{{ $qr[1] }}</span></button>@endforeach
                            </div>
                        </span>
                        <button type="submit" wire:loading.attr="disabled" wire:target="send,like" class="h-11 shrink-0 rounded-full bg-[#f6be00] px-5 text-[14px] font-black text-[#0e2433]">Ipadala</button>
                        <button type="button" wire:click="like" wire:loading.attr="disabled" wire:target="send,like" class="grid size-11 shrink-0 place-items-center rounded-full text-[24px] hover:bg-[#f0f2f5] dark:hover:bg-white/10" title="Ipadala ang 👍">👍</button>
                    </form>
                    <small x-show="busy" class="text-[12px] text-slate-500">Pinapaliit ang larawan…</small>
                </div>
            @else
                <div class="m-auto flex max-w-[360px] flex-col items-center gap-3 px-6 text-center"><span class="text-[44px]">💬</span><b class="text-[18px]">Pumili ng chat</b><small class="text-[14px] text-slate-500">O pindutin ang ✏️ para mag-message sa isang tao o grupo.</small></div>
            @endif
        </section>

        {{-- B · ✏️ Bagong mensahe --}}
        @if ($newOpen)
            <div class="absolute inset-0 z-30 grid place-items-center bg-[#0e2433]/35 p-4" wire:click.self="closeNew">
                <div class="flex max-h-full w-[540px] max-w-full flex-col gap-3 rounded-2xl bg-white p-5 shadow-2xl dark:bg-[#1c2a36]">
                    <span class="flex items-center"><b class="text-[18px]">Bagong mensahe</b><button type="button" wire:click="closeNew" class="ml-auto grid size-9 place-items-center rounded-full bg-[#f0f2f5] dark:bg-white/10" aria-label="Isara">✕</button></span>
                    <input type="search" wire:model.live.debounce.300ms="nq" placeholder="Para kay: i-type ang pangalan" class="h-11 rounded-xl px-3 text-[14px] {{ $field }}">
                    @if ($picked)
                        <span class="flex flex-wrap gap-1.5">@foreach (\App\Models\User::whereIn('id', $picked)->get(['id', 'first_name', 'last_name']) as $p)<button type="button" wire:click="pick({{ $p->id }})" class="rounded-full bg-[#e7f0ff] px-2.5 py-0.5 text-[13px] font-bold text-[#1d5bbf]">{{ $p->first_name }} {{ $p->last_name }} ✕</button>@endforeach</span>
                    @endif
                    @if ($driversTab)
                        <span class="flex gap-1.5">
                            @foreach (['all' => 'Lahat', 'drv' => '🚚 Drivers'] as $k => $l)
                                <button type="button" wire:click="$set('nTab', '{{ $k }}')" @class(['rounded-full px-3 py-1.5 text-[13px] font-bold', 'bg-[#e7f0ff] text-[#1d5bbf]' => $nTab === $k, 'text-slate-600 hover:bg-[#f6f8fa] dark:text-slate-300' => $nTab !== $k])>{{ $l }}</button>
                            @endforeach
                        </span>
                    @endif
                    <div class="flex max-h-[420px] flex-col gap-1 overflow-y-auto">
                        @forelse ($sections as $title => $list)
                            <small class="px-2 pt-2 text-[11.5px] font-bold text-slate-400">{{ $title }}</small>
                            @foreach ($list as $p)
                                @php($on = in_array($p['id'], $picked, true))
                                <button type="button" wire:click="pick({{ $p['id'] }})" wire:key="np-{{ $p['id'] }}" @class(['flex items-center gap-3 rounded-xl px-2 py-1.5 text-left', 'bg-[#e7f0ff] dark:bg-[#1877f2]/20' => $on, 'hover:bg-[#f6f8fa] dark:hover:bg-white/5' => ! $on])>
                                    @include('filament.chat.avatar', ['a' => $p, 'size' => 'size-10 text-[14px]'])
                                    <span class="flex flex-1 flex-col"><b class="text-[14px]">{{ $p['name'] }}</b><small class="text-[12px] text-slate-500">{{ $p['role'] }}</small>
                                        @if ($p['driver'])<small @class(['text-[12px]', 'text-[#17895e]' => $p['on'], 'text-slate-400' => ! $p['on']])>{{ $p['trip'] ?: 'Walang trip ngayon' }} · {{ $p['seen'] }}</small>@endif</span>
                                    <span @class(['grid size-6 place-items-center rounded-full text-[13px] ring-2', 'bg-[#1877f2] text-white ring-[#1877f2]' => $on, 'ring-slate-300' => ! $on])>{{ $on ? '✓' : '' }}</span>
                                </button>
                            @endforeach
                        @empty
                            <p class="px-2 py-6 text-center text-[13px] text-slate-500">Walang makitang tao.</p>
                        @endforelse
                    </div>
                    @if (count($picked) > 1)
                        <input wire:model="groupName" placeholder="Pangalan ng grupo (puwedeng wala)" class="h-10 rounded-xl px-3 text-[13.5px] {{ $field }}">
                    @endif
                    <small class="rounded-lg bg-[#f6f8fa] px-3 py-2 text-[12px] text-slate-500 dark:bg-white/5">{{ match ($me->panelcategory?->code) { 'co' => 'Lumalabas: office, kapwa sa hub mo, at mga driver ng hub mo. Hindi lumalabas ang ibang hub.', 'whse' => 'Lumalabas: office, kapwa sa warehouse mo, at driver ng trip na kinarga sa warehouse mo ngayon.', 'drv' => 'Lumalabas: office at ang hub mo.', default => 'Office: lahat ng tao ay puwede mong i-message.' } }}</small>
                    <button type="button" wire:click="start" @disabled(! $picked) @class(['h-11 rounded-xl text-[14px] font-black', 'bg-[#f6be00] text-[#0e2433]' => $picked, 'bg-[#f0f2f5] text-slate-400 dark:bg-white/10' => ! $picked])>{{ count($picked) > 1 ? 'Gumawa ng grupo ('.(count($picked) + 1).' tao)' : ($picked ? 'Mag-message' : 'Pumili muna ng tao') }}</button>
                </div>
            </div>
        @endif
    </div>
</div>
</x-filament-panels::page>
DISPATCH_FILE_END_3

# ---------------------------------------------------------------- resources/views/filament/chat/phone.blade.php
mkdir -p 'resources/views/filament/chat'
cat > 'resources/views/filament/chat/phone.blade.php' <<'DISPATCH_FILE_END_4'
{{-- Part 52 (board 96, C and D): the chat on a phone, in the Driver app and in the Scan app. Same look as the app (light or dark). --}}
<x-filament-panels::page>
{{-- Part 52b: loaded by Livewire before the page starts, also when it opens without a full reload --}}
@assets
@include('filament.chat.head')
@endassets
<div class="ds-sa {{ $phone['cls'] }} ds-fd ds-cht" wire:poll.{{ $poll }}s="tick" x-data="dsChat(@js($live), @js($thread?->id))" x-on:chat-sent.window="draft = ''; emoji = false; $nextTick(() => scrollDown())">
    <section class="ds-sa__screen">
        @if (! $thread)
            <header class="ds-fd__top">
                <a href="{{ $phone['back'] }}" class="ds-fd__back" aria-label="Bumalik">‹</a>
                <span><small>{{ $phone['place'] }}</small><strong>Chats</strong></span>
                <span class="ds-cht__head">
                    <em @class(['ds-cht__live', 'is-on' => $live])>{{ $live ? '● Live' : '◌ '.$poll.'s' }}</em>
                    @if ($peopleOn)<button type="button" wire:click="openNew" class="ds-cht__new" aria-label="Bagong mensahe">✏️</button>@endif
                </span>
            </header>
            <input type="search" wire:model.live.debounce.350ms="q" placeholder="🔍 Hanapin" class="ds-cht__search">

            @if ($q !== '')
                @foreach ($found as $p)
                    <button type="button" wire:click="person({{ $p['id'] }})" class="ds-cht__row">@include('filament.chat.avatar', ['a' => $p, 'size' => 'size-11 text-[15px]'])<span><b>{{ $p['name'] }}</b><small>{{ $p['role'] }} · {{ $p['seen'] }}</small></span></button>
                @endforeach
                @if ($foundBox)
                    <button type="button" wire:click="box" class="ds-cht__row is-new"><i>📦</i><span><b>Chat tungkol sa {{ $foundBox->invoice }}</b><small>{{ \Illuminate\Support\Str::title($foundBox->receiver_name) }}</small></span></button>
                @endif
                @if (! $found && ! $foundBox && $rows->isEmpty())<p class="ds-sa__note">Walang tao o box na “{{ $q }}”.</p>@endif
            @else
                @if ($top)
                    <small class="ds-cht__label">🟢 ONLINE NGAYON{{ $phone['topNote'] }}</small>
                    <div class="ds-cht__top">
                        @foreach ($top as $p)
                            <button type="button" wire:click="person({{ $p['id'] }})">@include('filament.chat.avatar', ['a' => $p, 'size' => 'size-14 text-[18px]'])<small>{{ $p['short'] }}</small><small @class(['is-on' => $p['on']])>{{ $p['on'] ? 'online' : 'offline' }}</small></button>
                        @endforeach
                    </div>
                @endif
                @if ($phone['trip'])
                    <a href="{{ static::getUrl(['trip' => 1]) }}" class="ds-cht__row is-new"><i>🚚</i><span><b>Chat ng trip</b><small>Sa office at sa hub, tungkol sa buong trip</small></span></a>
                @endif
            @endif
            @forelse ($rows as $r)
                @php($lm = $r['last'])
                <button type="button" wire:click="open({{ $r['t']->id }})" wire:key="t-{{ $r['t']->id }}" class="ds-cht__row">
                    @include('filament.chat.avatar', ['a' => $r['look'], 'size' => 'size-12 text-[16px]'])
                    <span><b>{{ $r['look']['name'] }}</b><small @class(['is-unread' => $r['n']])>{{ $lm ? (($lm->user_id === $me->id ? 'Ikaw: ' : '').($lm->body ?: '📷 Larawan')) : $r['look']['sub'] }}</small></span>
                    @if ($r['n'])<em>{{ $r['n'] }}</em>@endif
                </button>
            @empty
                @if ($q === '')<p class="ds-sa__note">Pindutin ang isang tao sa itaas, o ✏️, para mag-chat.</p>@endif
            @endforelse

            @if ($newOpen)
                <div class="ds-cht__sheet">
                    <header class="ds-fd__top"><button type="button" wire:click="closeNew" class="ds-fd__back" aria-label="Isara">‹</button><span><small>Pumili ng isa, o 2 pataas para sa grupo</small><strong>Bagong mensahe</strong></span></header>
                    <input type="search" wire:model.live.debounce.300ms="nq" placeholder="Para kay: pangalan" class="ds-cht__search">
                    @if ($driversTab)
                        <span class="ds-cht__tabs">@foreach (['all' => 'Lahat', 'drv' => '🚚 Drivers'] as $k => $l)<button type="button" wire:click="$set('nTab', '{{ $k }}')" @class(['is-on' => $nTab === $k])>{{ $l }}</button>@endforeach</span>
                    @endif
                    <div class="ds-cht__pick">
                        @foreach ($sections as $title => $list)
                            <small class="ds-cht__label">{{ $title }}</small>
                            @foreach ($list as $p)
                                <button type="button" wire:click="pick({{ $p['id'] }})" wire:key="np-{{ $p['id'] }}" @class(['ds-cht__row', 'is-picked' => in_array($p['id'], $picked, true)])>
                                    @include('filament.chat.avatar', ['a' => $p, 'size' => 'size-11 text-[15px]'])
                                    <span><b>{{ $p['name'] }}</b><small>{{ $p['driver'] ? ($p['trip'] ?: 'Walang trip ngayon').' · '.$p['seen'] : $p['role'] }}</small></span>
                                    <em class="ds-cht__tick">{{ in_array($p['id'], $picked, true) ? '✓' : '' }}</em>
                                </button>
                            @endforeach
                        @endforeach
                    </div>
                    @if (count($picked) > 1)<input wire:model="groupName" placeholder="Pangalan ng grupo (puwedeng wala)" class="ds-cht__search">@endif
                    <button type="button" wire:click="start" @disabled(! $picked) class="ds-cht__go">{{ count($picked) > 1 ? 'Gumawa ng grupo ('.(count($picked) + 1).' tao)' : ($picked ? 'Mag-message' : 'Pumili muna ng tao') }}</button>
                </div>
            @endif
        @else
            <header class="ds-cht__bar2">
                <button type="button" wire:click="back" class="ds-fd__back" aria-label="Bumalik">‹</button>
                @include('filament.chat.avatar', ['a' => $look, 'size' => 'size-10 text-[14px]'])
                <span><b>{{ $look['name'] }}</b><small>{{ $look['sub'] }}</small></span>
            </header>

            <div x-ref="list" class="ds-cht__list">
                @forelse ($messages as $m)
                    @php($mine = $m->user_id === $me->id)
                    @php($big = \App\Support\Chat\People::onlyEmoji($m->body) && ! $m->photos)
                    <div wire:key="m-{{ $m->id }}" @class(['ds-cht__msg', 'is-me' => $mine, 'is-big' => $big])>
                        @if (! $mine && $thread->kind !== 'dm' && ($loop->first || $messages[$loop->index - 1]->user_id !== $m->user_id))<small>{{ $m->user?->first_name ?: '?' }}</small>@endif
                        @if ($m->body)<span x-on:click="pickFor = pickFor === {{ $m->id }} ? null : {{ $m->id }}">{{ $m->body }}</span>@endif
                        @if ($m->photos)
                            <span class="ds-cht__pics">@foreach ((array) $m->photos as $i => $p)<a href="{{ $m->photoUrl($i) }}" target="_blank"><img src="{{ $m->photoUrl($i) }}" alt="Larawan {{ $i + 1 }}" loading="lazy"></a>@endforeach</span>
                        @endif
                        <span class="ds-cht__react" x-show="pickFor === {{ $m->id }}" x-cloak>@foreach ($reactions as $e)<button type="button" x-on:click="$wire.react({{ $m->id }}, @js($e)); pickFor = null">{{ $e }}</button>@endforeach</span>
                        @if ($reacts[$m->id] ?? null)<em class="ds-cht__reacted">{{ $reacts[$m->id] }}</em>@endif
                    </div>
                @empty
                    <p class="ds-cht__empty">Simulan ang usapan. 👋</p>
                @endforelse
                @if ($seenBy->isNotEmpty())<small class="ds-cht__seen">✓✓ Nakita ni {{ $seenBy->pluck('first_name')->join(', ') }}</small>@endif
            </div>

            @if ($scanPhotoUrl)
                <span class="ds-cht__scanpic"><img src="{{ $scanPhotoUrl }}" alt="">Kasama ang larawang kinuha sa scan<button type="button" wire:click="dropScanPhoto" aria-label="Alisin">✕</button></span>
            @endif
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
                <span class="ds-cht__field"><input x-ref="box" wire:model="body" placeholder="Aa" autocomplete="off" x-on:input="draft = $event.target.value"><button type="button" x-on:click="emoji = ! emoji" :class="emoji && 'is-on'" aria-label="Emoji">😊</button></span>
                <button type="button" class="ds-cht__like" wire:click="like" wire:loading.attr="disabled" wire:target="send,like" aria-label="👍">👍</button>
                <button type="submit" wire:loading.attr="disabled" wire:target="send,like">Ipadala</button>
            </form>
            <div class="ds-cht__emoji" x-show="emoji" x-cloak>
                <span>@foreach (\App\Support\Chat\People::EMOJI as $k => $list)<button type="button" x-on:click="etab = @js($k)" :class="etab === @js($k) && 'is-on'">{{ $k }}</button>@endforeach</span>
                @foreach (\App\Support\Chat\People::EMOJI as $k => $list)
                    <div x-show="etab === @js($k)">@foreach ($list as $e)<button type="button" x-on:click="put(@js($e))">{{ $e }}</button>@endforeach</div>
                @endforeach
            </div>
        @endif
    </section>
</div>
</x-filament-panels::page>
DISPATCH_FILE_END_4

echo "▶ Rebuilding the design"
npm run build

echo "▶ Clearing caches"
php artisan optimize:clear

echo "▶ Running the tests"
php artisan test --filter=Chat || echo "Some tests failed — send the red text for help."

echo
echo "✓ Done. Backup: $BACKUP"
echo "  Start the app with:  PHP_CLI_SERVER_WORKERS=4 php artisan serve   (or open https://dispatchsystem.test in Herd)"
