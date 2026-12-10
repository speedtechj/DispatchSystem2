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
