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
                <span class="ml-auto rounded-full px-2.5 py-1 text-[11.5px] font-bold" :class="sock === 'connected' ? 'bg-[#17895e]/10 text-[#17895e]' : 'bg-[#fff1dc] text-[#8a5a00]'" x-text="sock === 'connected' ? '● Live' : (sock === 'connecting' ? '◌ Kumokonekta…' : '◌ Bawat 3 seg')" title="Live: dumarating agad ang mensahe. Kapag wala, tumitingin bawat 3 segundo.">◌ Bawat 3 seg</span>
                @if ($canAnnounce)
                    <button type="button" wire:click="openAnnounce" class="grid size-10 place-items-center rounded-full bg-[#fff1dc] text-[17px]" title="Bagong anunsyo" aria-label="Bagong anunsyo">📢</button>
                @endif
                @if ($peopleOn)
                    <button type="button" wire:click="openNew" class="grid size-10 place-items-center rounded-full bg-[#f6be00] text-[17px]" title="Bagong mensahe" aria-label="Bagong mensahe">✏️</button>
                @endif
            </div>
            <div class="px-4 pt-3"><input type="search" wire:model.live.debounce.350ms="q" placeholder="🔍 Hanapin ang tao o invoice" class="h-11 w-full rounded-full px-4 text-[14px] {{ $field }}"></div>

            @if ($q === '')
                @foreach ($pinned as $a)
                    <div wire:key="pa-{{ $a->id }}" class="mx-3 mt-3 flex flex-col gap-1.5 rounded-2xl bg-[#fff6d6] px-3.5 py-3 ring-1 ring-[#f6be00]/60 dark:bg-[#3a2f0a]" x-init="$wire.readAnn({{ $a->id }})">
                        <span class="flex items-center gap-2"><b class="text-[12px] text-[#8a5a00] dark:text-[#f6be00]">📢 ANUNSYO · {{ $a->user?->first_name }}</b><small class="ml-auto text-[11px] text-slate-500">{{ $a->pinned_until ? '📌 '.$a->created_at->diffForHumans() : $a->created_at->diffForHumans() }}</small></span>
                        <span class="whitespace-pre-line text-[13.5px] leading-snug">{{ $a->body }}</span>
                        @if ($a->need_ack)
                            @if ($a->acked_at)<small class="text-[12px] font-bold text-[#17895e]">✓ Nabasa mo na</small>
                            @else<button type="button" wire:click="ackAnn({{ $a->id }})" class="h-9 rounded-xl bg-[#f6be00] text-[13px] font-black text-[#0e2433]">✅ Nabasa ko</button>@endif
                        @endif
                    </div>
                @endforeach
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
                @if ($tab === 'ann')
                    @forelse ($sentAnns as $a)
                        @php($st = \App\Support\Chat\Announcements::stats($a))
                        <button type="button" wire:click="openAnn({{ $a->id }})" wire:key="sa-{{ $a->id }}" @class(['flex w-full items-center gap-3 rounded-xl px-2.5 py-2.5 text-left', 'bg-[#e7f0ff] dark:bg-[#1877f2]/20' => $ann === $a->id, 'hover:bg-[#f6f8fa] dark:hover:bg-white/5' => $ann !== $a->id])>
                            <span class="grid size-12 shrink-0 place-items-center rounded-full bg-[#fff1dc] text-[18px]">📢</span>
                            <span class="flex min-w-0 flex-1 flex-col"><b class="truncate text-[14px]">{{ \Illuminate\Support\Str::limit($a->body, 60) }}</b>
                                <small class="text-[12.5px] text-slate-500">{{ $a->user?->first_name }} · {{ $a->created_at->diffForHumans() }} · {{ $a->need_ack ? 'Nabasa ko' : 'Nakita' }}: {{ $a->need_ack ? $st['acked'] : $st['read'] }}/{{ $st['total'] }}</small></span>
                        </button>
                    @empty
                        <p class="px-6 py-10 text-center text-[13.5px] text-slate-500">Wala pang anunsyo. Pindutin ang 📢 para magpadala.</p>
                    @endforelse
                @endif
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
                    @if ($tab !== 'ann')<p class="px-6 py-10 text-center text-[13.5px] text-slate-500">{{ $q !== '' ? ($found || $foundBox ? '' : 'Walang tao o box na “'.$q.'”.') : 'Wala pa. Pindutin ang ✏️ para mag-message sa isang tao o grupo.' }}</p>@endif
                @endforelse
            </div>
        </aside>

        {{-- the chat --}}
        <section @class(['min-w-0 flex-1 flex-col', 'flex' => $thread || $annSel, 'hidden md:flex' => ! $thread && ! $annSel])>
            @if (! $thread && $annSel)
                <header class="flex items-center gap-3 border-b border-slate-200 px-5 py-3 dark:border-white/10">
                    <button type="button" wire:click="$set('ann', null)" class="grid size-9 place-items-center rounded-full bg-[#f0f2f5] md:hidden dark:bg-white/10" aria-label="Bumalik">‹</button>
                    <span class="grid size-11 place-items-center rounded-full bg-[#fff1dc] text-[18px]">📢</span>
                    <span class="flex flex-col"><b class="text-[16px]">Anunsyo ni {{ $annSel->user?->first_name }}</b><small class="text-[12.5px] text-slate-500">{{ $annSel->created_at->format('M j, g:i A') }} · para sa {{ collect($annSel->audience)->map(fn ($k) => \App\Support\Chat\Announcements::audiences($me)[$k] ?? $k)->join(', ') }}{{ $annSel->pinned_until ? ' · 📌 hanggang '.$annSel->pinned_until->format('M j') : '' }}</small></span>
                </header>
                <div class="flex flex-1 flex-col gap-4 overflow-y-auto px-6 py-5">
                    <div class="whitespace-pre-line rounded-2xl bg-[#fff6d6] px-5 py-4 text-[15px] ring-1 ring-[#f6be00]/60 dark:bg-[#3a2f0a]">{{ $annSel->body }}</div>
                    @php($done = $annSel->need_ack ? $annStats['acked'] : $annStats['read'])
                    <span class="flex items-center gap-3"><b class="text-[15px]">📊 {{ $annSel->need_ack ? 'Sino ang nakabasa (pinindot ang “Nabasa ko”)' : 'Sino ang nakakita' }}</b><span class="ml-auto rounded-full bg-[#e6f6ee] px-3 py-1 text-[13px] font-black text-[#17895e]">{{ $done }} / {{ $annStats['total'] }}</span></span>
                    <div class="h-2.5 overflow-hidden rounded-full bg-slate-100 dark:bg-white/10"><div class="h-full rounded-full bg-[#31c46c]" style="width: {{ $annStats['total'] ? round($done / $annStats['total'] * 100) : 0 }}%"></div></div>
                    <div class="grid grid-cols-2 gap-1.5 lg:grid-cols-3">
                        @foreach ($annStats['people'] as $p)
                            @php($ok = $annSel->need_ack ? $p->acked_at : $p->read_at)
                            <span class="flex items-center gap-2 rounded-lg bg-[#f6f8fa] px-3 py-1.5 text-[13px] dark:bg-white/5"><b @class(['text-[#17895e]' => $ok, 'text-slate-400' => ! $ok])>{{ $ok ? '✓' : '·' }}</b>{{ trim($p->first_name.' '.$p->last_name) }}<small class="ml-auto text-slate-400">{{ $ok ? \Illuminate\Support\Carbon::parse($ok)->diffForHumans(short: true) : ($p->read_at ? 'nakita' : 'hindi pa') }}</small></span>
                        @endforeach
                    </div>
                    @if ($done < $annStats['total'])
                        <button type="button" wire:click="remindAnn" class="self-start rounded-lg bg-[#fff6d6] px-4 py-2 text-[13px] font-bold text-[#8a5a00]">🔔 Paalalahanan ang {{ $annStats['total'] - $done }} na hindi pa</button>
                    @endif
                </div>
            @elseif ($thread)
                <header class="flex flex-wrap items-center gap-3 border-b border-slate-200 px-5 py-3 dark:border-white/10">
                    <button type="button" wire:click="back" class="grid size-9 place-items-center rounded-full bg-[#f0f2f5] md:hidden dark:bg-white/10" aria-label="Bumalik">‹</button>
                    @include('filament.chat.avatar', ['a' => $look, 'size' => 'size-11 text-[16px]'])
                    <span class="flex min-w-0 flex-col"><b class="truncate text-[16px]">{{ $look['name'] }}</b><small class="truncate text-[12.5px] text-slate-500">{{ $look['sub'] }}</small></span>
                    <span class="ml-auto flex items-center gap-1.5">
                        @if ($thread->invoice_id)
                            <button type="button" wire:click="toBoxPhotos" class="rounded-lg bg-[#17895e]/10 px-3 py-1.5 text-[12.5px] font-bold text-[#17895e]">+ Box photos</button>
                            <button type="button" wire:click="toBoxIssue" wire:confirm="Gumawa ng Box issue para sa box na ito?" class="rounded-lg bg-[#fde7e4] px-3 py-1.5 text-[12.5px] font-bold text-[#a3241b]">+ Box issue</button>
                        @endif
                        @if ($callTo)
                            <span class="relative" x-data="{ open: false, copied: false }">
                                <button type="button" x-on:click="open = ! open" class="grid size-10 place-items-center rounded-full bg-[#e6f6ee] text-[16px]" title="Tawagan si {{ $callTo['name'] }}">📞</button>
                                <span x-show="open" x-cloak x-on:click.outside="open = false" class="absolute right-0 top-12 z-20 flex w-[300px] flex-col gap-2 rounded-2xl bg-white p-4 shadow-2xl ring-1 ring-slate-200 dark:bg-[#1c2a36] dark:ring-white/10">
                                    <b class="text-[14.5px]">Tawagan si {{ $callTo['name'] }}</b><span class="font-mono text-[19px] font-bold tracking-wide">{{ $callTo['shown'] }}</span>
                                    <span class="flex gap-2"><button type="button" x-on:click="navigator.clipboard.writeText(@js($callTo['n'])); copied = true" class="flex-1 rounded-lg bg-[#f0f2f5] px-3 py-2 text-[13px] font-bold dark:bg-white/10" x-text="copied ? '✓ Nakopya' : 'Kopyahin'"></button>
                                        <a href="tel:{{ $callTo['n'] }}" x-on:click="$wire.logCall(); open = false" class="flex-1 rounded-lg bg-[#31c46c] px-3 py-2 text-center text-[13px] font-black text-white">📞 Tawagan</a></span>
                                    <small class="text-[12px] text-slate-500">Normal na tawag. Sa computer: Phone Link / Viber / FaceTime kung mayroon.</small>
                                </span>
                            </span>
                        @endif
                    </span>
                </header>
                <div x-ref="list" class="flex flex-1 flex-col gap-1.5 overflow-y-auto px-6 py-4">
                    @forelse ($messages as $m)
                        @php($mine = $m->user_id === $me->id)
                        @php($big = \App\Support\Chat\People::onlyEmoji($m->body) && ! $m->photos)
                        @php($showWho = ! $mine && $thread->kind !== 'dm' && ($loop->first || $messages[$loop->index - 1]->user_id !== $m->user_id))
                        @if ($m->kind === 'call')
                            <span wire:key="m-{{ $m->id }}" class="self-center rounded-full bg-[#e6f6ee] px-3.5 py-1.5 text-[12.5px] font-bold text-[#17895e] dark:bg-[#17895e]/20">{{ $m->body }} · {{ $m->created_at->format('g:i A') }}</span>
                            @continue
                        @endif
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
                @if (! $canPost)
                    <p class="mx-4 mb-4 rounded-xl bg-[#f6f8fa] px-4 py-3 text-center text-[13px] text-slate-500 dark:bg-white/5">📣 Ang gumawa ng channel at ang office lang ang nagpo-post dito. Puwede kang mag-react sa mga mensahe.</p>
                @else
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
                @endif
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
                    @if ($chanCan)
                        <label class="flex items-center gap-2 text-[13.5px] font-bold"><input type="checkbox" wire:model.live="chan" class="rounded"> 📣 Gawing channel (#), may pangalan</label>
                    @endif
                    @if ($chan && $chanCan)
                        <div class="flex flex-col gap-2 rounded-xl p-3 ring-2 ring-[#f6be00]">
                            <input wire:model="chanName" placeholder="#pangalan, hal. #cebu-drivers" class="h-10 rounded-xl px-3 text-[13.5px] {{ $field }}">
                            <span class="flex flex-wrap items-center gap-2 text-[13px]"><b>Sino ang magpo-post:</b>
                                @foreach (['all' => 'Lahat ng kasali', 'admin' => 'Ako at ang office lang'] as $k => $l)
                                    <button type="button" wire:click="$set('postMode', '{{ $k }}')" @class(['rounded-full px-3 py-1 text-[12.5px] font-bold ring-1', 'bg-[#e7f0ff] text-[#1d5bbf] ring-[#1d5bbf]/30' => $postMode === $k, 'ring-slate-200' => $postMode !== $k])>{{ $l }}</button>
                                @endforeach
                            </span>
                        </div>
                    @elseif (count($picked) > 1)
                        <input wire:model="groupName" placeholder="Pangalan ng grupo (puwedeng wala)" class="h-10 rounded-xl px-3 text-[13.5px] {{ $field }}">
                    @endif
                    <small class="rounded-lg bg-[#f6f8fa] px-3 py-2 text-[12px] text-slate-500 dark:bg-white/5">{{ match ($me->panelcategory?->code) { 'co' => 'Lumalabas: office, kapwa sa hub mo, at mga driver ng hub mo. Hindi lumalabas ang ibang hub.', 'whse' => 'Lumalabas: office, kapwa sa warehouse mo, at driver ng trip na kinarga sa warehouse mo ngayon.', 'drv' => 'Lumalabas: office at ang hub mo.', default => 'Office: lahat ng tao ay puwede mong i-message.' } }}</small>
                    <button type="button" wire:click="start" @disabled(! $picked) @class(['h-11 rounded-xl text-[14px] font-black', 'bg-[#f6be00] text-[#0e2433]' => $picked, 'bg-[#f0f2f5] text-slate-400 dark:bg-white/10' => ! $picked])>{{ $chan && $picked ? 'Gumawa ng channel ('.(count($picked) + 1).' kasali)' : (count($picked) > 1 ? 'Gumawa ng grupo ('.(count($picked) + 1).' tao)' : ($picked ? 'Mag-message' : 'Pumili muna ng tao')) }}</button>
                </div>
            </div>
        @endif

        {{-- Part 54 · 📢 Bagong anunsyo --}}
        @if ($annOpen)
            <div class="absolute inset-0 z-30 grid place-items-center bg-[#0e2433]/35 p-4" wire:click.self="$set('annOpen', false)">
                <div class="flex max-h-full w-[580px] max-w-full flex-col gap-3 overflow-y-auto rounded-2xl bg-white p-5 shadow-2xl dark:bg-[#1c2a36]">
                    <span class="flex items-center"><b class="text-[18px]">📢 Bagong anunsyo</b><button type="button" wire:click="$set('annOpen', false)" class="ml-auto grid size-9 place-items-center rounded-full bg-[#f0f2f5] dark:bg-white/10" aria-label="Isara">✕</button></span>
                    <small class="text-[12px] font-bold text-slate-400">PARA KANINO</small>
                    <div class="flex flex-wrap gap-2">
                        @foreach ($audiences as $k => $l)
                            <button type="button" wire:click="toggleAud('{{ $k }}')" @class(['rounded-full px-3 py-1.5 text-[13px] font-bold ring-1', 'bg-[#e7f0ff] text-[#1d5bbf] ring-[#1d5bbf]/30' => in_array($k, $annAud, true), 'ring-slate-200' => ! in_array($k, $annAud, true)])>{{ $l }}</button>
                        @endforeach
                    </div>
                    <small class="text-[12.5px] text-slate-500">{{ $annCount }} tao ang makakatanggap{{ $office ?? false ? '' : '' }}</small>
                    <textarea wire:model="annBody" rows="4" placeholder="Isulat ang anunsyo…" class="rounded-xl px-4 py-3 text-[14.5px] {{ $field }}"></textarea>
                    @error('annBody') <small class="text-[12px] text-[#d64236]">{{ $message }}</small> @enderror
                    <span class="flex flex-wrap gap-2">
                        @foreach ([0 => 'Hindi naka-pin', 3 => '📌 3 araw', 7 => '📌 7 araw'] as $d => $l)
                            <button type="button" wire:click="$set('annPin', {{ $d }})" @class(['rounded-lg px-3 py-1.5 text-[13px] font-bold ring-1', 'bg-[#fff6d6] text-[#8a5a00] ring-[#f6be00]' => $annPin === $d, 'ring-slate-200' => $annPin !== $d])>{{ $l }}</button>
                        @endforeach
                        <button type="button" wire:click="$toggle('annAck')" @class(['rounded-lg px-3 py-1.5 text-[13px] font-bold ring-1', 'bg-[#e6f6ee] text-[#17895e] ring-[#31c46c]/50' => $annAck, 'ring-slate-200' => ! $annAck])>{{ $annAck ? '✅' : '◻️' }} Kailangang pindutin ang “Nabasa ko”</button>
                    </span>
                    <button type="button" wire:click="sendAnnounce" class="h-11 rounded-xl bg-[#f6be00] text-[14px] font-black text-[#0e2433]">Ipadala ang anunsyo sa {{ $annCount }} tao</button>
                </div>
            </div>
        @endif
    </div>
</div>
</x-filament-panels::page>
