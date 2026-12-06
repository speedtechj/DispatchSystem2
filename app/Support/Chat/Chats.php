<?php

namespace App\Support\Chat;

use App\Events\ChatMessageSent;
use App\Models\AppSetting;
use App\Models\Chat\ChatMessage;
use App\Models\Chat\ChatThread;
use App\Models\Deliverylog;
use App\Models\Invoice;
use App\Models\Logistichub;
use App\Models\Tripinvoice;
use App\Models\TripCrew;
use App\Models\Truckcrew;
use App\Models\User;
use App\Support\Dev\Dev;
use App\Support\Live\Live;
use Filament\Actions\Action;
use Filament\Notifications\Notification;
use Illuminate\Database\Eloquent\Builder;
use Illuminate\Support\Collection;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schema;
use Illuminate\Support\Facades\Storage;
use Illuminate\Support\Str;

/**
 * Part 51 (boards 94, 95): chats tied to the work. Who sees a chat follows the rule of the whole system:
 * the office sees all; a partner hub only its own hub; a driver only the trips they are on; nobody sees another hub's chat.
 */
class Chats
{
    public const DEFAULT_QUICK = [
        ['Ibalik sa hub', 'Sige, ibalik mo na lang sa hub. Gagawa ako ng Box issue.'],
        ['Hintay 5 min', 'Hintay ka pa 5 minuto, may sasagot na.'],
        ['Tatawagan ko', 'Tatawagan ko ang receiver ngayon.'],
        ['Salamat', 'Salamat, ayos na.'],
    ];

    public static function ready(): bool
    {
        return Schema::hasTable('chat_threads') && Schema::hasTable('chat_messages');
    }

    // ------------------------------------------------------------------ settings (Admin › Settings › Chat)

    public static function setting(string $key, mixed $default = null): mixed
    {
        return AppSetting::get('chat.'.$key, $default);
    }

    /** Driver, hub and warehouse chats can each be switched off; a hub can be switched off alone. */
    public static function on(string $who, ?int $hubId = null): bool
    {
        if (! (bool) static::setting('on.'.$who, true)) {
            return false;
        }

        return ! ($hubId && in_array($hubId, static::offHubs(), true));
    }

    /** @return list<int> */
    public static function offHubs(): array
    {
        return array_map('intval', (array) json_decode((string) static::setting('off_hubs', '[]'), true));
    }

    public static function keepDays(): int
    {
        return max(7, (int) static::setting('keep_days', 90));
    }

    public static function maxPhotos(): int
    {
        return min(8, max(1, (int) static::setting('max_photos', 4)));
    }

    /** @return list<array{0: string, 1: string}> */
    public static function quick(): array
    {
        $q = json_decode((string) static::setting('quick', ''), true);

        return is_array($q) && $q ? array_values($q) : self::DEFAULT_QUICK;
    }

    // ------------------------------------------------------------------ who sees what

    public static function isOffice(?User $u): bool
    {
        return (bool) $u && (Dev::is($u) || ($u->is_admin && $u->panelcategory?->code === 'adm'));
    }

    /** Trips this person drives or helps on: on its crew, or on the crew of its truck. */
    public static function tripIds(User $u): array
    {
        $ids = Schema::hasTable('trip_crews') ? TripCrew::where('user_id', $u->id)->pluck('deliverylog_id')->all() : [];
        $trucks = Truckcrew::where('crew', $u->getKey())->pluck('truck_id');
        if ($trucks->isNotEmpty()) {
            $ids = array_merge($ids, Deliverylog::whereIn('truck_id', $trucks)->where('created_at', '>=', now()->subDays(60))->pluck('id')->all());
        }

        return array_values(array_unique(array_map('intval', $ids)));
    }

    /** The chats this person may open. */
    public static function visible(User $u): Builder
    {
        $q = ChatThread::query();
        // Part 52: a chat with people (one person or a group) is seen by its members only, the office too
        $people = ['dm', 'group'];
        $member = fn ($w) => People::ready() ? $w->orWhereIn('id', DB::table('chat_members')->where('user_id', $u->id)->select('chat_thread_id')) : $w;
        if (static::isOffice($u)) {
            return $q->where(fn ($w) => $member($w->whereNotIn('kind', $people)));
        }
        $code = $u->panelcategory?->code;
        $on = match ($code) { 'co' => static::on('hub', $u->logistichub_id), 'drv' => static::on('driver'), 'whse' => static::on('warehouse'), default => true };
        if (! $on) {
            return $q->whereRaw('1 = 0');
        }

        return $q->where(fn ($w) => $member(match ($code) {
            'co' => $w->whereNotIn('kind', $people)->where('logistichub_id', $u->logistichub_id ?: -1),
            'drv' => $w->whereIn('kind', ['stop', 'trip'])->whereIn('deliverylog_id', static::tripIds($u) ?: [-1]),
            'whse' => $w->where('kind', 'box')->where('warehouse_id', $u->warehouse_id ?: -1),
            default => $w->whereRaw('1 = 0'),
        }));
    }

    public static function canSee(?User $u, ChatThread $t): bool
    {
        return (bool) $u && static::visible($u)->whereKey($t->id)->exists();
    }

    // ------------------------------------------------------------------ the chat of a piece of work (made the first time it is opened)

    public static function forStop(Tripinvoice $ti, ?Deliverylog $trip = null): ChatThread
    {
        $trip ??= Deliverylog::find($ti->deliveryloghub_id ?: $ti->deliverylog_id);
        $inv = $ti->invoice_id ? Invoice::find($ti->invoice_id) : Invoice::where('invoice', $ti->invoice)->first();

        return static::make('stop', $ti->id, [
            'deliverylog_id' => $trip?->id, 'logistichub_id' => $trip?->logistichub_id ?? $ti->logistichub_id, 'warehouse_id' => $inv?->warehouse_id, 'invoice_id' => $inv?->id,
            'title' => 'Stop · '.(Str::title((string) $inv?->receiver_name) ?: $ti->invoice),
            'context' => collect([$ti->invoice, $trip?->trip_number ? 'Trip '.$trip->trip_number : null, $inv?->receiver_city ? Str::title($inv->receiver_city) : null])->filter()->join(' · '),
        ]);
    }

    public static function forTrip(Deliverylog $trip): ChatThread
    {
        $hub = Logistichub::find($trip->logistichub_id);

        return static::make('trip', $trip->id, ['deliverylog_id' => $trip->id, 'logistichub_id' => $trip->logistichub_id,
            'title' => 'Trip '.$trip->trip_number, 'context' => $hub?->hub_name]);
    }

    public static function forBox(Invoice $inv): ChatThread
    {
        $hubId = Tripinvoice::where(fn ($q) => $q->where('invoice_id', $inv->id)->orWhere('invoice', $inv->invoice))->latest('id')->value('logistichub_id');

        return static::make('box', $inv->id, ['invoice_id' => $inv->id, 'warehouse_id' => $inv->warehouse_id, 'logistichub_id' => $hubId,
            'title' => $inv->invoice.' · '.Str::title((string) $inv->receiver_name), 'context' => $inv->receiver_city]);
    }

    public static function forHub(Logistichub $hub): ChatThread
    {
        return static::make('hub', $hub->id, ['logistichub_id' => $hub->id, 'title' => 'Office ↔ '.$hub->hub_name, 'context' => 'Partner hub']);
    }

    protected static function make(string $kind, int $ref, array $attrs): ChatThread
    {
        return ChatThread::firstOrCreate(['kind' => $kind, 'ref_id' => $ref], $attrs);
    }

    // ------------------------------------------------------------------ messages

    /** @param list<string> $paths photos already stored by ChatPhotos */
    public static function send(ChatThread $t, User $by, ?string $body, array $paths = []): ChatMessage
    {
        $body = trim((string) $body);
        $m = ChatMessage::create(['chat_thread_id' => $t->id, 'user_id' => $by->id, 'body' => $body !== '' ? Str::limit($body, 2000, '') : null, 'photos' => $paths ?: null]);
        $t->forceFill(['last_message_at' => $m->created_at])->save();
        People::touch($by);
        static::markRead($t, $by);
        static::notify($t, $m, $by);
        Live::broadcast(fn () => new ChatMessageSent($t->id, $m->id));

        return $m;
    }

    public static function markRead(ChatThread $t, User $u): void
    {
        $last = (int) ChatMessage::where('chat_thread_id', $t->id)->max('id');
        DB::table('chat_reads')->updateOrInsert(['chat_thread_id' => $t->id, 'user_id' => $u->id], ['last_message_id' => $last, 'read_at' => now()]);
        \Illuminate\Support\Facades\Cache::forget('menu:chat:'.$u->id);
    }

    /** Unread messages per chat for this person (their own messages do not count). @return array<int, int> */
    public static function unread(User $u, ?array $threadIds = null): array
    {
        $q = ChatMessage::query()->selectRaw('chat_messages.chat_thread_id t, count(*) n')
            ->leftJoin('chat_reads as r', fn ($j) => $j->on('r.chat_thread_id', '=', 'chat_messages.chat_thread_id')->where('r.user_id', $u->id))
            ->where(fn ($w) => $w->whereNull('chat_messages.user_id')->orWhere('chat_messages.user_id', '!=', $u->id))
            ->whereRaw('chat_messages.id > coalesce(r.last_message_id, 0)')
            ->whereIn('chat_messages.chat_thread_id', $threadIds ?? static::visible($u)->select('id'))
            ->groupBy('chat_messages.chat_thread_id');

        return $q->pluck('n', 't')->map(fn ($n) => (int) $n)->all();
    }

    /** “Nabasa ni …”: the others who have read this message. */
    public static function readers(ChatMessage $m): Collection
    {
        return User::whereIn('id', DB::table('chat_reads')->where('chat_thread_id', $m->chat_thread_id)->where('last_message_id', '>=', $m->id)->where('user_id', '!=', $m->user_id)->pluck('user_id'))->get(['id', 'first_name']);
    }

    /** Who gets a bell for a new message: the office, or the hub and the crew of the trip. */
    public static function recipients(ChatThread $t, User $by): Collection
    {
        if (in_array($t->kind, ['dm', 'group', 'channel'], true)) {
            return User::whereIn('id', People::memberIds($t))->where('is_active', true)->whereKeyNot($by->id)->get();
        }
        $people = collect();
        $active = fn ($code) => User::where('is_active', true)->whereHas('panelcategory', fn ($q) => $q->where('code', $code));
        if (! static::isOffice($by)) {
            $people = $people->merge($active('adm')->where('is_admin', true)->get());
        }
        if ($t->logistichub_id && static::on('hub', $t->logistichub_id) && $by->panelcategory?->code !== 'co') {
            $people = $people->merge($active('co')->where('logistichub_id', $t->logistichub_id)->get());
        }
        if (in_array($t->kind, ['stop', 'trip'], true) && $t->deliverylog_id && static::on('driver') && $by->panelcategory?->code !== 'drv') {
            $trip = Deliverylog::find($t->deliverylog_id);
            $crew = array_merge(Schema::hasTable('trip_crews') ? TripCrew::where('deliverylog_id', $t->deliverylog_id)->pluck('user_id')->all() : [],
                $trip?->truck_id ? Truckcrew::where('truck_id', $trip->truck_id)->pluck('crew')->all() : []);
            $people = $people->merge(User::whereIn('id', $crew)->where('is_active', true)->get());
        }
        if ($t->kind === 'box' && $t->warehouse_id && static::on('warehouse') && $by->panelcategory?->code !== 'whse') {
            $people = $people->merge($active('whse')->where('warehouse_id', $t->warehouse_id)->get());
        }

        return $people->unique('id')->reject(fn ($u) => $u->id === $by->id || Dev::is($u))->values();
    }

    protected static function notify(ChatThread $t, ChatMessage $m, User $by): void
    {
        try {
            foreach (static::recipients($t, $by) as $u) {
                Notification::make()->title('💬 '.($t->kind === 'dm' ? trim($by->first_name.' '.$by->last_name) : $t->title))->body(trim(($by->first_name ?: 'Office').': '.($m->body ? Str::limit($m->body, 90) : '📷 Larawan')))
                    ->actions([Action::make('open')->label('Buksan')->url(static::urlFor($u, $t))])
                    ->sendToDatabase($u);
            }
        } catch (\Throwable $e) {
            report($e);
        }
    }

    /** The chat page in this person's own panel. */
    public static function urlFor(User $u, ChatThread $t): string
    {
        return match ($u->panelcategory?->code) {
            'co' => \App\Filament\Company\Pages\Chats::getUrl(['t' => $t->id], panel: 'company'),
            'whse' => \App\Filament\Warehouse\Pages\Chats::getUrl(['t' => $t->id], panel: 'warehouse'),
            'drv' => \App\Filament\Delivery\Pages\Chat::getUrl(['t' => $t->id], panel: 'delivery'),
            default => \App\Filament\Pages\Chats::getUrl(['t' => $t->id], panel: 'admin'),
        };
    }

    /** Driver app: unread in all their chats, and per stop (box row id). Null when chat is off for drivers. */
    public static function driverBadge(User $u): ?array
    {
        if (! static::ready() || ! static::on('driver')) {
            return null;
        }
        $unread = static::unread($u);
        $stops = $unread ? ChatThread::whereIn('id', array_keys($unread))->where('kind', 'stop')->pluck('ref_id', 'id')->mapWithKeys(fn ($ref, $id) => [$ref => $unread[$id]])->all() : [];

        return ['unread' => array_sum($unread), 'stops' => $stops];
    }

    // ------------------------------------------------------------------ keep for N days

    public static function prune(): int
    {
        $n = 0;
        ChatMessage::where('created_at', '<', now()->subDays(static::keepDays()))->orderBy('id')->chunkById(200, function ($rows) use (&$n) {
            foreach ($rows as $m) {
                foreach ((array) $m->photos as $p) {
                    rescue(fn () => Storage::disk('box')->delete($p), null, false);
                }
                $m->delete();
                $n++;
            }
        });
        ChatThread::whereDoesntHave('messages')->where('updated_at', '<', now()->subDays(static::keepDays()))->delete();

        return $n;
    }
}
