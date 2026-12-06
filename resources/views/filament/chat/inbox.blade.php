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
