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
