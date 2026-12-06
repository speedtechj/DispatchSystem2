<?php

namespace App\Support\Chat;

use App\Models\Chat\ChatThread;
use App\Models\Deliverylog;
use App\Models\Invoice;
use App\Models\Tripinvoice;
use App\Models\TripCrew;
use App\Models\Truckcrew;
use App\Models\User;
use Illuminate\Database\Eloquent\Builder;
use Illuminate\Support\Collection;
use Illuminate\Support\Facades\Cache;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schema;

/**
 * Part 52 (board 96): chat with people, like Messenger. Who may message whom (board 96, E):
 *   office: everyone · warehouse: office, its own warehouse, drivers of trips loaded there now
 *   partner hub: office, its own hub, its drivers · driver: office and the hub of the driver.
 * A hub never sees the people of another hub.
 */
class People
{
    public const ONLINE_SECONDS = 120;

    public static function ready(): bool
    {
        return Chats::ready() && Schema::hasTable('chat_members');
    }

    /** @var array<int, Collection<int, User>> */
    protected static array $memo = [];

    protected static function base(): Builder
    {
        return User::query()->where('is_active', true)
            ->when(Schema::hasColumn('users', 'is_developer'), fn ($q) => $q->where(fn ($w) => $w->whereNull('is_developer')->orWhere('is_developer', false)))
            ->with('panelcategory:id,code');
    }

    protected static function code(string $code): Builder
    {
        return static::base()->whereHas('panelcategory', fn ($q) => $q->where('code', $code));
    }

    /** Active trips (not older than 3 days). */
    protected static function activeTrips(): Builder
    {
        return Deliverylog::query()->where('is_active', true)->where('created_at', '>=', now()->subDays(3));
    }

    /** @param  iterable<int>  $tripIds  @return list<int> the crew of these trips (trip crew, or the team of the truck) */
    protected static function crewOf(iterable $tripIds): array
    {
        $tripIds = collect($tripIds)->all();
        if (! $tripIds) {
            return [];
        }
        $ids = Schema::hasTable('trip_crews') ? TripCrew::whereIn('deliverylog_id', $tripIds)->pluck('user_id')->all() : [];
        $trucks = Deliverylog::whereIn('id', $tripIds)->whereNotNull('truck_id')->pluck('truck_id');

        return array_values(array_unique(array_merge($ids, Truckcrew::whereIn('truck_id', $trucks)->pluck('crew')->all())));
    }

    /** Drivers a hub may message: its drivers, and the crew of its trips now. @return list<int> */
    public static function hubDrivers(int $hubId): array
    {
        return array_values(array_unique(array_merge(
            static::code('drv')->where('logistichub_id', $hubId)->pluck('id')->all(),
            static::crewOf(static::activeTrips()->where('logistichub_id', $hubId)->pluck('id')),
        )));
    }

    /** Drivers of trips loaded with boxes of this warehouse now. @return list<int> */
    public static function warehouseDrivers(int $whId): array
    {
        $trips = static::activeTrips()->whereIn('id', Tripinvoice::query()->whereIn('invoice_id', Invoice::where('warehouse_id', $whId)->select('id'))->select('deliverylog_id'))->pluck('id');

        return static::crewOf($trips);
    }

    /** The hubs of a driver: their own, and the hub of the trip they are on. @return list<int> */
    public static function driverHubs(User $u): array
    {
        $trip = rescue(fn () => \App\Support\TripFlow::tripFor($u), null, false);

        return array_values(array_filter(array_unique([(int) $u->logistichub_id, (int) $trip?->logistichub_id])));
    }

    /** Everyone this person may message (active, never a developer, never themselves). @return Collection<int, User> */
    public static function contacts(User $u): Collection
    {
        if (isset(static::$memo[$u->id])) {
            return static::$memo[$u->id];
        }
        $q = static::base()->whereKeyNot($u->id);
        if (! Chats::isOffice($u)) {
            $office = static::code('adm')->pluck('id')->all();
            $ids = match ($u->panelcategory?->code) {
                'co' => array_merge($office, static::code('co')->where('logistichub_id', $u->logistichub_id ?: -1)->pluck('id')->all(), $u->logistichub_id ? static::hubDrivers((int) $u->logistichub_id) : []),
                'whse' => array_merge($office, static::code('whse')->where('warehouse_id', $u->warehouse_id ?: -1)->pluck('id')->all(), $u->warehouse_id ? static::warehouseDrivers((int) $u->warehouse_id) : []),
                'drv' => array_merge($office, static::code('co')->whereIn('logistichub_id', static::driverHubs($u) ?: [-1])->pluck('id')->all()),
                default => $office,
            };
            $q->whereIn('id', $ids ?: [-1]);
        }

        return static::$memo[$u->id] = $q->orderBy('first_name')->get();
    }

    public static function forget(): void
    {
        static::$memo = [];
    }

    public static function canMessage(User $a, User $b): bool
    {
        return static::contacts($a)->contains('id', $b->id);
    }

    // ------------------------------------------------------------------ online (the app is open now, or was used in the last 2 minutes)

    public static function touch(?User $u): void
    {
        if (! $u) {
            return;
        }
        $k = 'chat.seen.'.$u->id;
        if ((int) Cache::get($k) < time() - 30) {
            Cache::put($k, time(), 86400 * 7);
        }
    }

    public static function seenAt(int $id): ?int
    {
        return Cache::get('chat.seen.'.$id) ?: null;
    }

    public static function online(int $id): bool
    {
        return ($t = static::seenAt($id)) !== null && $t >= time() - self::ONLINE_SECONDS;
    }

    public static function seenText(int $id): string
    {
        $t = static::seenAt($id);
        if (! $t) {
            return 'offline';
        }
        if ($t >= time() - self::ONLINE_SECONDS) {
            return 'online ngayon';
        }
        $m = intdiv(time() - $t, 60);

        return 'aktibo '.($m < 60 ? $m.' min' : ($m < 1440 ? intdiv($m, 60).' oras' : intdiv($m, 1440).' araw')).' na ang nakalipas';
    }

    // ------------------------------------------------------------------ chats with people

    public static function direct(User $a, User $b): ChatThread
    {
        $ref = min($a->id, $b->id) * 10_000_000 + max($a->id, $b->id);
        $t = ChatThread::firstOrCreate(['kind' => 'dm', 'ref_id' => $ref], ['title' => trim($a->first_name.' ↔ '.$b->first_name), 'context' => 'Chat']);
        static::addMembers($t, [$a->id, $b->id]);

        return $t;
    }

    /** @param list<int> $ids the others (the creator is added) */
    public static function group(User $by, array $ids, ?string $name = null): ChatThread
    {
        $ids = array_values(array_unique(array_map('intval', $ids)));
        $names = User::whereIn('id', $ids)->orderBy('first_name')->pluck('first_name')->prepend($by->first_name)->filter()->join(', ');
        $t = ChatThread::create(['kind' => 'group', 'ref_id' => (int) (microtime(true) * 1000) * 100 + random_int(0, 99), 'title' => trim($name ?: $names) ?: 'Grupo', 'context' => count($ids) + 1 .' tao']);
        static::addMembers($t, array_merge([$by->id], $ids));

        return $t;
    }

    /**
     * Part 54: a channel (#name): a group with a name, made by the office (anyone) or a partner hub (its own people and drivers).
     * post_mode “admin”: only the maker and the office post. @param list<int> $ids
     */
    public static function channel(User $by, array $ids, string $name, string $postMode = 'all'): ChatThread
    {
        $name = '#'.trim(preg_replace('/[^a-z0-9\-]+/', '-', mb_strtolower(ltrim(trim($name), '#'))), '-');
        $t = ChatThread::create(['kind' => 'channel', 'ref_id' => (int) (microtime(true) * 1000) * 100 + random_int(0, 99), 'title' => $name !== '#' ? $name : '#channel',
            'context' => count(array_unique($ids)) + 1 .' kasali', 'created_by' => $by->id, 'post_mode' => $postMode === 'admin' ? 'admin' : 'all',
            'logistichub_id' => Chats::isOffice($by) ? null : $by->logistichub_id]);
        static::addMembers($t, array_merge([$by->id], $ids));

        return $t;
    }

    /** May this person write in this chat? (a channel can be for the maker and the office only) */
    public static function canPost(ChatThread $t, User $u): bool
    {
        return $t->kind !== 'channel' || $t->post_mode !== 'admin' || (int) $t->created_by === $u->id || Chats::isOffice($u);
    }

    /** Part 54: the mobile number of a person, for 📞 Tawagan (a normal call). */
    public static function phone(?User $u): ?string
    {
        $n = preg_replace('/[^0-9+]/', '', (string) $u?->mobile_number);

        return strlen($n) >= 7 ? $n : null;
    }

    public static function phoneShown(string $n): string
    {
        return preg_match('/^(09\d{2})(\d{3})(\d{4})$/', $n, $m) ? $m[1].' '.$m[2].' '.$m[3] : $n;
    }

    /** @param list<int> $ids */
    public static function addMembers(ChatThread $t, array $ids): void
    {
        foreach (array_unique($ids) as $id) {
            DB::table('chat_members')->insertOrIgnore(['chat_thread_id' => $t->id, 'user_id' => $id, 'created_at' => now()]);
        }
    }

    /** @return list<int> */
    public static function memberIds(ChatThread $t): array
    {
        return DB::table('chat_members')->where('chat_thread_id', $t->id)->pluck('user_id')->map(fn ($v) => (int) $v)->all();
    }

    // ------------------------------------------------------------------ how a person or a chat looks

    public const COLORS = [
        'adm' => 'bg-[#0e2433] text-white', 'co' => 'bg-[#efe9ff] text-[#5b3fb0]', 'drv' => 'bg-[#fff1dc] text-[#8a5a00]', 'whse' => 'bg-[#e8f1fb] text-[#2f6fb0]',
    ];

    public static function initials(?User $u): string
    {
        return mb_strtoupper(mb_substr((string) $u?->first_name, 0, 1).mb_substr((string) $u?->last_name, 0, 1)) ?: '?';
    }

    public static function roleText(User $u): string
    {
        return match ($u->panelcategory?->code) {
            'adm' => 'Office',
            'co' => $u->logistichub?->hub_name ?? 'Partner hub',
            'drv' => 'Driver'.($u->logistichub?->hub_name ? ' · '.$u->logistichub->hub_name : ''),
            'whse' => $u->warehouse?->name ?? $u->warehouse?->warehouse_name ?? 'Warehouse',
            default => 'Staff',
        };
    }

    /** @return array{id: int, name: string, short: string, ini: string, cls: string, on: bool, role: string, seen: string, driver: bool} */
    public static function card(User $u): array
    {
        return ['id' => $u->id, 'name' => trim($u->first_name.' '.$u->last_name), 'short' => (string) $u->first_name, 'ini' => static::initials($u),
            'cls' => self::COLORS[$u->panelcategory?->code] ?? 'bg-slate-200 text-slate-700', 'on' => static::online($u->id), 'role' => static::roleText($u),
            'seen' => static::seenText($u->id), 'driver' => $u->panelcategory?->code === 'drv'];
    }

    /** The trip a driver is on, for “🚚 Trip CEB-H2 · 5 stops na lang”. */
    public static function driverTrip(User $u): ?string
    {
        $trip = rescue(fn () => \App\Support\TripFlow::tripFor($u), null, false);
        if (! $trip) {
            return null;
        }
        $left = Tripinvoice::where(fn ($q) => $q->where('deliverylog_id', $trip->id)->orWhere('deliveryloghub_id', $trip->id))->where('is_delivered', false)->count();

        return '🚚 Trip '.$trip->trip_number.($left ? ' · '.$left.' stops na lang' : '');
    }

    /** How a chat looks for this person: the other person for a chat of two, else the chat itself. */
    public static function look(ChatThread $t, User $viewer): array
    {
        if ($t->kind === 'dm') {
            $other = User::with('panelcategory:id,code', 'logistichub:id,hub_name')->whereIn('id', static::memberIds($t))->whereKeyNot($viewer->id)->first();
            if ($other) {
                $c = static::card($other);

                return ['name' => $c['name'], 'sub' => $c['role'].' · '.$c['seen'], 'ini' => $c['ini'], 'cls' => $c['cls'], 'on' => $c['on'], 'other' => $other->id];
            }
        }
        if ($t->kind === 'channel') {
            return ['name' => $t->title, 'sub' => $t->context.($t->post_mode === 'admin' ? ' · admin lang ang nagpo-post' : ''), 'ini' => '#', 'cls' => 'bg-[#e7f0ff] text-[#1d5bbf]', 'on' => false, 'other' => null];
        }
        if ($t->kind === 'group') {
            $names = User::whereIn('id', static::memberIds($t))->whereKeyNot($viewer->id)->orderBy('first_name')->pluck('first_name')->join(', ');

            return ['name' => $t->title, 'sub' => $names, 'ini' => '👥', 'cls' => 'bg-[#e7f0ff]', 'on' => false, 'other' => null];
        }
        $bg = ['stop' => 'bg-[#fff1dc]', 'trip' => 'bg-[#e8f1fb]', 'box' => 'bg-[#fde7e4]', 'hub' => 'bg-[#efe9ff]'];

        return ['name' => $t->title, 'sub' => (string) $t->context, 'ini' => $t->icon(), 'cls' => $bg[$t->kind] ?? 'bg-slate-100', 'on' => false, 'other' => null];
    }

    // ------------------------------------------------------------------ reactions

    public const REACTIONS = ['❤️', '😂', '😮', '😢', '😡', '👍'];

    /** The 😊 panel (board 96): Madalas, Mukha, Kamay, Trabaho. */
    public const EMOJI = [
        '🕘' => ['👍', '🙏', '😊', '✅', '📦', '🚚', '❤️', '😂', '👌', '🙂', '😅', '⏰', '📍', '📷', '⚠️', '🫡'],
        '😊' => ['😀', '😁', '😂', '🤣', '😊', '😍', '🥰', '😎', '🤔', '😅', '😮', '😢', '😭', '😡', '🥵', '😴', '🙂', '😉', '😇', '🤗', '😬', '🙄', '😤', '🤯'],
        '👍' => ['👍', '👎', '👌', '🙏', '👏', '🙌', '💪', '✌️', '🤝', '👋', '☝️', '🫡', '✋', '🤞', '👊', '🫶'],
        '📦' => ['📦', '🚚', '🛻', '📍', '🏠', '📞', '📷', '✅', '❌', '⚠️', '⏰', '💧', '🔧', '🧾', '🛳️', '⛽', '🗺️', '🔑', '💰', '📝'],
    ];

    /** Only emoji (1 to 6): shown big, without a bubble. */
    public static function onlyEmoji(?string $text): bool
    {
        $t = preg_replace('/[\s\x{FE0F}\x{200D}]/u', '', (string) $text);

        return $t !== '' && mb_strlen($t) <= 8 && preg_match('/^\p{Extended_Pictographic}+$/u', $t) === 1;
    }

    public static function react(int $messageId, User $u, string $emoji): void
    {
        if (! in_array($emoji, self::REACTIONS, true)) {
            return;
        }
        $row = DB::table('chat_reactions')->where('chat_message_id', $messageId)->where('user_id', $u->id);
        if ($row->value('emoji') === $emoji) {
            $row->delete(); // the same again takes it back

            return;
        }
        DB::table('chat_reactions')->updateOrInsert(['chat_message_id' => $messageId, 'user_id' => $u->id], ['emoji' => $emoji, 'created_at' => now()]);
    }

    /** @param list<int> $messageIds @return array<int, string> message id => “❤️👍 2” */
    public static function reactions(array $messageIds): array
    {
        if (! $messageIds || ! Schema::hasTable('chat_reactions')) {
            return [];
        }

        return DB::table('chat_reactions')->whereIn('chat_message_id', $messageIds)->get(['chat_message_id', 'emoji'])->groupBy('chat_message_id')
            ->map(fn ($rows) => $rows->pluck('emoji')->unique()->take(3)->join('').($rows->count() > 1 ? ' '.$rows->count() : ''))->all();
    }
}
