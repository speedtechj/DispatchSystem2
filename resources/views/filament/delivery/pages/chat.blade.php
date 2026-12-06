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
