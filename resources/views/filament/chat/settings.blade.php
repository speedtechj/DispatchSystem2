<x-filament-panels::page>
@php
    $tog = fn ($on) => $on ? 'bg-[#17895e] text-white' : 'bg-slate-200 text-slate-600 dark:bg-white/10 dark:text-slate-300';
    $card = 'flex flex-col gap-3 rounded-2xl bg-white p-5 ring-1 ring-slate-200 dark:bg-white/5 dark:ring-white/10';
@endphp
<form wire:submit="save" class="flex max-w-[980px] flex-col gap-4 text-[#0e2433] dark:text-white">
    <div @class(['flex items-center gap-3 rounded-2xl px-5 py-3.5 ring-1', 'bg-[#17895e]/8 ring-[#17895e]/30' => $live, 'bg-[#fff6d6] ring-[#f6be00]' => ! $live])>
        <span class="text-[18px]">{{ $live ? '●' : '◌' }}</span>
        <span class="flex flex-col"><b class="text-[14.5px]">{{ $live ? 'Live: dumarating agad ang mensahe' : 'Walang Live: dumarating ang mensahe bawat '.$poll.' segundo' }}</b>
            <small class="text-[13px] text-slate-500">Gumagana ang chat kahit walang Live. Ang Live (Reverb) ay inaayos ng developer sa Developer › Live (Reverb).</small></span>
    </div>

    <section class="{{ $card }}">
        <b class="text-[15px]">Sino ang puwedeng mag-chat</b>
        <small class="-mt-2 text-[13px] text-slate-500">Laging puwede ang office. Ang hub ay nakakakita lang ng chat ng sarili niyang hub; ang driver, ng trip niya lang.</small>
        <div class="flex flex-wrap gap-2">
            @foreach (['driver' => 'Drivers (Driver app)', 'hub' => 'Partner hubs', 'warehouse' => 'Warehouses'] as $k => $l)
                <button type="button" wire:click="$toggle('{{ $k }}')" class="rounded-xl px-4 py-2 text-[13.5px] font-bold {{ $tog($this->{$k}) }}">{{ $this->{$k} ? '✓ ' : '' }}{{ $l }}</button>
            @endforeach
        </div>
    </section>

    @if ($hub)
        <section class="{{ $card }}">
            <b class="text-[15px]">Hubs na naka-off ang chat</b>
            <small class="-mt-2 text-[13px] text-slate-500">Pindutin para i-off ang chat ng isang hub lang (pati ang driver ng trip nila).</small>
            <div class="flex flex-wrap gap-2">
                @foreach ($hubs as $h)
                    @php($off = in_array($h->id, $offHubs, true))
                    <button type="button" wire:click="toggleHub({{ $h->id }})" @class(['rounded-full px-3 py-1.5 text-[13px] font-bold', 'bg-[#fde7e4] text-[#a3241b]' => $off, 'bg-[#f6f8fa] ring-1 ring-slate-200 dark:bg-white/5 dark:ring-white/10' => ! $off])>{{ $off ? '✕ ' : '' }}{{ $h->hub_name }}</button>
                @endforeach
            </div>
        </section>
    @endif

    <section class="{{ $card }} sm:flex-row sm:gap-8">
        <label class="flex flex-col gap-1.5 text-[13.5px] font-bold">Itago ang chat nang ilang araw
            <span class="flex items-center gap-2"><input type="number" min="7" max="730" wire:model="keepDays" class="h-10 w-28 rounded-xl border-0 bg-[#f6f8fa] px-3 ring-1 ring-slate-200 dark:bg-white/5 dark:ring-white/10"><small class="font-normal text-slate-500">araw · pagkatapos, buburahin pati larawan</small></span>
            @error('keepDays') <small class="text-[#d64236]">{{ $message }}</small> @enderror
        </label>
        <label class="flex flex-col gap-1.5 text-[13.5px] font-bold">Larawan bawat mensahe
            <span class="flex items-center gap-2"><input type="number" min="1" max="8" wire:model="maxPhotos" class="h-10 w-20 rounded-xl border-0 bg-[#f6f8fa] px-3 ring-1 ring-slate-200 dark:bg-white/5 dark:ring-white/10"><small class="font-normal text-slate-500">pinapaliit sa phone at sa server · nasa R2</small></span>
        </label>
    </section>

    <section class="{{ $card }}">
        <b class="text-[15px]">Mabilis na sagot</b>
        <small class="-mt-2 text-[13px] text-slate-500">Mga pindutan sa ilalim ng chat. Maikling pangalan, at ang buong mensahe.</small>
        @foreach ($quick as $i => $q)
            <div class="flex gap-2" wire:key="q-{{ $i }}">
                <input wire:model="quick.{{ $i }}.0" placeholder="Pangalan" class="h-10 w-44 rounded-xl border-0 bg-[#f6f8fa] px-3 text-[13.5px] ring-1 ring-slate-200 dark:bg-white/5 dark:ring-white/10">
                <input wire:model="quick.{{ $i }}.1" placeholder="Buong mensahe" class="h-10 min-w-0 flex-1 rounded-xl border-0 bg-[#f6f8fa] px-3 text-[13.5px] ring-1 ring-slate-200 dark:bg-white/5 dark:ring-white/10">
                <button type="button" wire:click="dropQuick({{ $i }})" class="h-10 rounded-xl px-3 text-[13px] font-bold text-[#a3241b]">Alisin</button>
            </div>
        @endforeach
        <button type="button" wire:click="addQuick" class="self-start rounded-xl bg-[#f6f8fa] px-3 py-2 text-[13px] font-bold ring-1 ring-slate-200 dark:bg-white/5 dark:ring-white/10">+ Dagdag</button>
    </section>

    <button type="submit" class="self-start rounded-xl bg-[#f6be00] px-6 py-3 text-[14px] font-black text-[#0e2433]">I-save</button>
</form>
</x-filament-panels::page>
