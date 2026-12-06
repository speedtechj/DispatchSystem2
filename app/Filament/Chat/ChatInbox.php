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

    /** Part 54: make it a channel (#name) instead of a group */
    public bool $chan = false;

    public string $chanName = '';

    public string $postMode = 'all';

    /** Part 54: 📢 Bagong anunsyo */
    public bool $annOpen = false;

    /** @var list<string> */
    public array $annAud = [];

    public string $annBody = '';

    public int $annPin = 7;

    public bool $annAck = true;

    /** the announcement shown on the right (sender view) */
    #[Url]
    public ?int $ann = null;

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
        $t = $this->chan ? People::channel($me, $ids, $this->chanName ?: $this->groupName ?: 'channel', $this->postMode)
            : (count($ids) === 1 ? People::direct($me, \App\Models\User::find($ids[0])) : People::group($me, $ids, trim($this->groupName) ?: null));
        $this->chan = false;
        $this->chanName = '';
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
        $this->tab = in_array($tab, ['all', 'unread', 'dm', 'group', 'channel', 'work', 'ann'], true) ? $tab : 'all';
        if ($tab !== 'ann') {
            $this->ann = null;
        }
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
        if (! People::canPost($t, Auth::user())) {
            Notification::make()->title('Ang gumawa ng channel at ang office lang ang puwedeng mag-post dito.')->warning()->send();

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

    // ------------------------------------------------------------------ Part 54: 📞 Tawagan, 📢 anunsyo

    /** 📞 Tawagan pressed: a note in the chat (the call itself is the phone's own). */
    public function logCall(): void
    {
        $t = $this->thread();
        $me = Auth::user();
        if (! $t || $t->kind !== 'dm') {
            return;
        }
        $other = \App\Models\User::whereIn('id', People::memberIds($t))->whereKeyNot($me->id)->first();
        if (! $other) {
            return;
        }
        $last = ChatMessage::where('chat_thread_id', $t->id)->where('kind', 'call')->where('user_id', $me->id)->where('created_at', '>=', now()->subMinute())->exists();
        if (! $last) {
            $m = ChatMessage::create(['chat_thread_id' => $t->id, 'user_id' => $me->id, 'kind' => 'call', 'body' => '📞 Tinawagan ni '.$me->first_name.' si '.$other->first_name]);
            $t->forceFill(['last_message_at' => $m->created_at])->save();
            Chats::markRead($t, $me);
        }
    }

    public function openAnnounce(): void
    {
        $this->annOpen = true;
        $this->annAud = Chats::isOffice(Auth::user()) ? ['drivers'] : array_keys(\App\Support\Chat\Announcements::audiences(Auth::user()));
        $this->annBody = '';
    }

    public function toggleAud(string $k): void
    {
        if (! Chats::isOffice(Auth::user())) {
            return;
        }
        if ($k === 'all') {
            $this->annAud = in_array('all', $this->annAud, true) ? [] : ['all'];

            return;
        }
        $a = array_values(array_diff($this->annAud, ['all']));
        $this->annAud = in_array($k, $a, true) ? array_values(array_diff($a, [$k])) : [...$a, $k];
    }

    public function sendAnnounce(): void
    {
        $this->validate(['annBody' => 'required|string|max:2000'], ['annBody.required' => 'Isulat ang anunsyo.']);
        $a = \App\Support\Chat\Announcements::send(Auth::user(), $this->annAud, $this->annBody, max(0, min(30, $this->annPin)), $this->annAck);
        if (! $a) {
            Notification::make()->title('Walang makakatanggap: pumili kung para kanino.')->warning()->send();

            return;
        }
        $this->annOpen = false;
        $this->tab = 'ann';
        $this->ann = $a->id;
        $this->t = null;
        Notification::make()->title('📢 Naipadala sa '.$a->total.' tao')->success()->send();
    }

    public function readAnn(int $id): void
    {
        \App\Support\Chat\Announcements::markRead($id, Auth::user());
    }

    public function ackAnn(int $id): void
    {
        \App\Support\Chat\Announcements::ack($id, Auth::user());
    }

    public function openAnn(int $id): void
    {
        $a = \App\Models\Chat\Announcement::find($id);
        if ($a && \App\Support\Chat\Announcements::canManage(Auth::user(), $a)) {
            $this->ann = $id;
            $this->t = null;
        }
    }

    public function remindAnn(): void
    {
        $a = $this->ann ? \App\Models\Chat\Announcement::find($this->ann) : null;
        if ($a && \App\Support\Chat\Announcements::canManage(Auth::user(), $a)) {
            $n = \App\Support\Chat\Announcements::remind($a);
            Notification::make()->title('🔔 Pinaalalahanan ang '.$n.' tao')->success()->send();
        }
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
            ->when($this->tab === 'channel', fn ($w) => $w->where('kind', 'channel'))
            ->when($this->tab === 'ann', fn ($w) => $w->whereRaw('1 = 0'))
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
            // Part 52c: an open chat always checks every 3 s, also with Live (Live only makes it sooner); the list every 10 s
            'poll' => $t ? 3 : Live::poll(),
            'live' => Live::client(),
            'tabs' => ['all' => 'Lahat', 'unread' => 'Hindi pa nababasa', 'dm' => '👤 Mga tao', 'group' => '👥 Grupo', 'channel' => '📣 Channel', 'work' => '📦 Box at stop']
                + (\App\Support\Chat\Announcements::canSend($u) ? ['ann' => '📢 Anunsyo'] : []),
            // Part 54
            'pinned' => \App\Support\Chat\Announcements::forUser($u),
            'canAnnounce' => \App\Support\Chat\Announcements::canSend($u),
            'audiences' => $this->annOpen ? \App\Support\Chat\Announcements::audiences($u) : [],
            'annCount' => $this->annOpen ? \App\Support\Chat\Announcements::recipients($u, $this->annAud)->count() : 0,
            'sentAnns' => $this->tab === 'ann' && \App\Support\Chat\Announcements::canSend($u) ? \App\Support\Chat\Announcements::sentBy($u)->limit(30)->get() : collect(),
            'annSel' => ($sel = $this->ann ? \App\Models\Chat\Announcement::find($this->ann) : null) && \App\Support\Chat\Announcements::canManage($u, $sel) ? $sel : null,
            'annStats' => $sel && \App\Support\Chat\Announcements::canManage($u, $sel) ? \App\Support\Chat\Announcements::stats($sel) : null,
            'canPost' => $t ? People::canPost($t, $u) : true,
            'callTo' => $t && $t->kind === 'dm' && ($o = \App\Models\User::whereIn('id', People::memberIds($t))->whereKeyNot($u->id)->first()) && ($n = People::phone($o)) ? ['n' => $n, 'shown' => People::phoneShown($n), 'name' => $o->first_name] : null,
            'chanCan' => count($this->picked) >= 1,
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
