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
                    <em class="ds-cht__live" :class="sock === 'connected' && 'is-on'" x-text="sock === 'connected' ? '● Live' : '◌ 3s'">◌ 3s</em>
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
                @foreach ($pinned as $a)
                    <div wire:key="pa-{{ $a->id }}" class="ds-cht__ann" x-init="$wire.readAnn({{ $a->id }})">
                        <span><b>📢 ANUNSYO · {{ $a->user?->first_name }}</b>@if ($a->pinned_until)<small>📌 naka-pin</small>@endif</span>
                        <p>{{ $a->body }}</p>
                        @if ($a->need_ack)
                            @if ($a->acked_at)<small class="is-ok">✓ Nabasa mo na</small>
                            @else<button type="button" wire:click="ackAnn({{ $a->id }})">✅ Nabasa ko</button>@endif
                        @endif
                    </div>
                @endforeach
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
                @if ($callTo)<a href="tel:{{ $callTo['n'] }}" x-on:click="$wire.logCall()" class="ds-cht__call" aria-label="Tawagan si {{ $callTo['name'] }}">📞</a>@endif
            </header>

            <div x-ref="list" class="ds-cht__list">
                @forelse ($messages as $m)
                    @php($mine = $m->user_id === $me->id)
                    @php($big = \App\Support\Chat\People::onlyEmoji($m->body) && ! $m->photos)
                    @if ($m->kind === 'call')
                        <small wire:key="m-{{ $m->id }}" class="ds-cht__callnote">{{ $m->body }} · {{ $m->created_at->format('g:i A') }}</small>
                        @continue
                    @endif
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

            @if (! $canPost)
                <p class="ds-sa__note">📣 Ang gumawa ng channel at ang office lang ang nagpo-post dito.</p>
            @else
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
                {{-- Part 73 (board 110): 📷 Take photo with the big camera, or choose from the gallery --}}
                <span class="ds-cht__cam" x-data="{ menu: false }" x-on:click.outside="menu = false">
                    <button type="button" class="ds-cht__cambtn" aria-label="Larawan" x-on:click="window.dsTakePhoto ? (menu = ! menu) : $refs.gal.click()">📷</button>
                    <input type="file" accept="image/*" multiple hidden x-ref="gal" x-on:change="menu = false; pick($event)">
                    <div class="ds-cht__menu" x-show="menu" x-cloak>
                        <button type="button" x-on:click="menu = false; camera()">📷 Take photo<small>Big camera · tap to focus</small></button>
                        <button type="button" x-on:click="$refs.gal.click()">🖼 Choose from gallery<small>Many at once, same as now</small></button>
                    </div>
                </span>
                <span class="ds-cht__field"><input x-ref="box" wire:model="body" placeholder="Aa" autocomplete="off" x-on:input="draft = $event.target.value"><button type="button" x-on:click="emoji = ! emoji" :class="emoji && 'is-on'" aria-label="Emoji">😊</button></span>
                <button type="button" class="ds-cht__like" wire:click="like" wire:loading.attr="disabled" wire:target="send,like" aria-label="👍">👍</button>
                <button type="submit" wire:loading.attr="disabled" wire:target="send,like" aria-label="Ipadala" title="Ipadala"><span wire:loading.remove wire:target="send,like">➤</span><span wire:loading wire:target="send,like">…</span></button>
            </form>
            <div class="ds-cht__emoji" x-show="emoji" x-cloak>
                <span>@foreach (\App\Support\Chat\People::EMOJI as $k => $list)<button type="button" x-on:click="etab = @js($k)" :class="etab === @js($k) && 'is-on'">{{ $k }}</button>@endforeach</span>
                @foreach (\App\Support\Chat\People::EMOJI as $k => $list)
                    <div x-show="etab === @js($k)">@foreach ($list as $e)<button type="button" x-on:click="put(@js($e))">{{ $e }}</button>@endforeach</div>
                @endforeach
            </div>
            @endif
        @endif
    </section>
</div>
</x-filament-panels::page>
