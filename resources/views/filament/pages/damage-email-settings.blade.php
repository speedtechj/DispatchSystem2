{{-- Part 75 (board 112): Admin › Settings › Damage emails --}}
@php
    $card = 'rounded-2xl bg-white p-5 ring-1 ring-slate-200 dark:bg-white/5 dark:ring-white/10';
    $field = 'rounded-xl border border-slate-200 bg-white px-3 py-2 text-[14px] dark:border-white/10 dark:bg-white/5';
    $pill = 'rounded-full px-2.5 py-0.5 text-[12.5px] font-extrabold';
@endphp
<x-filament-panels::page>
<div class="ds-de flex flex-col gap-5 text-[#0e2433] dark:text-white">
    @unless ($mailOk)
        <div class="rounded-2xl border border-red-200 bg-red-50 px-5 py-3 text-[14px] dark:border-red-500/30 dark:bg-red-500/10"><b>✗ Email is not sending yet.</b> A developer sets it in Dev panel › Email (Gmail or another mail server) and sends a test. Damage emails wait until then.</div>
    @endunless

    <section class="{{ $card }} flex flex-wrap items-end gap-5">
        <label class="flex flex-col gap-1 text-[13.5px] font-bold">Wait before sending
            <select wire:model="wait" class="{{ $field }}">@foreach ([0, 5, 10, 15, 30, 60] as $m)<option value="{{ $m }}">{{ $m ? $m.' min' : 'No wait' }}</option>@endforeach</select>
        </label>
        <label class="flex min-w-[260px] flex-col gap-1 text-[13.5px] font-bold">Cc (optional)<input type="text" wire:model="cc" class="{{ $field }}" placeholder="ops@yourcompany.com">@error('cc')<span class="text-[12.5px] text-red-600">{{ $message }}</span>@enderror</label>
        <div class="flex flex-col gap-1 text-[13.5px] font-bold">Which
            <div class="flex gap-2">@foreach ($conditions as $k => $n)<label class="flex items-center gap-1.5 rounded-xl border border-slate-200 px-3 py-2 font-bold dark:border-white/10"><input type="checkbox" wire:model="conds" value="{{ $k }}"> {{ $n }}</label>@endforeach
                <label class="flex items-center gap-1.5 rounded-xl border border-slate-200 px-3 py-2 font-bold dark:border-white/10"><input type="checkbox" wire:model="unm"> Unmanifested</label></div>
        </div>
        <button type="button" wire:click="saveGeneral" class="rounded-xl bg-[#0e2433] px-5 py-2.5 font-extrabold text-white dark:bg-white dark:text-[#0e2433]">Save</button>
        <small class="w-full text-slate-500">Unmanifested: the email goes to the consolidator of the container. Photos added during the wait go in the same email. If the box is marked Good during the wait, no email goes out.</small>
    </section>

    <section class="{{ $card }} flex flex-col gap-3">
        <div class="flex flex-wrap items-center justify-between gap-3"><b class="text-[17px]">Per consolidator</b><input type="search" wire:model.live.debounce.300ms="search" class="{{ $field }} w-72" placeholder="🔎 Search consolidator or email"></div>
        <div class="overflow-x-auto">
        <table class="w-full text-[14px]">
            <tr class="text-left text-slate-500"><th class="p-2">Consolidator</th><th class="p-2">Send to</th><th class="p-2">Auto email</th><th class="p-2">How</th><th class="p-2">Written by</th></tr>
            @foreach ($list as $id => $name)
                <tr class="border-t border-slate-100 dark:border-white/10" wire:key="dc-{{ $id }}">
                    <td class="p-2 font-extrabold">{{ $name }}</td>
                    <td class="p-2"><input type="text" wire:model.blur="rows.{{ $id }}.email_to" class="{{ $field }} w-72" placeholder="— no email yet">@error("rows.$id.email_to")<div class="text-[12.5px] text-red-600">{{ $message }}</div>@enderror</td>
                    <td class="p-2"><label class="inline-flex cursor-pointer items-center gap-2"><input type="checkbox" wire:model.live="rows.{{ $id }}.auto" class="peer sr-only"><span class="relative h-6 w-11 rounded-full bg-slate-300 transition peer-checked:bg-emerald-600 after:absolute after:left-[3px] after:top-[3px] after:h-[18px] after:w-[18px] after:rounded-full after:bg-white after:transition peer-checked:after:translate-x-5"></span></label></td>
                    <td class="p-2"><select wire:model.live="rows.{{ $id }}.mode" class="{{ $field }}"><option value="auto">Send by itself after the wait</option><option value="check">Office checks first</option></select></td>
                    <td class="p-2"><select wire:model.live="rows.{{ $id }}.writer" class="{{ $field }}"><option value="template">📝 Template</option><option value="ai">✨ AI · {{ \App\Support\Ai\EmailLanguages::ALL[\App\Support\Ai\EmailLanguages::for($id)][0] ?? 'English' }}</option></select></td>
                </tr>
            @endforeach
        </table>
        </div>
        <small class="text-slate-500">✨ AI: the AI helper writes and translates it (a small cost per email, part of the AI monthly limit){{ $aiOn ? '' : ' · the AI “Box issues” helper is off now, so the Template is used' }}. If AI is off or over the limit, the Template goes out. “Office checks first”: it waits in Invoice issues with <b>Review &amp; send</b>.</small>
    </section>

    <section class="{{ $card }} flex flex-col gap-3">
        <div class="flex flex-wrap items-center justify-between gap-3">
            <span class="flex items-center gap-3"><b class="text-[17px]">Edit template</b>
                <select wire:model.live="tplKind" class="{{ $field }}"><option value="damage">Damaged · Wet · Open</option><option value="unmanifested">Unmanifested</option></select></span>
            <select wire:model.live="tplFor" class="{{ $field }}">
                <option value="">Default (all consolidators)</option>
                @foreach ($names as $id => $n)<option value="{{ $id }}">{{ $n }}{{ in_array($id, $own) ? ' · own template' : '' }}</option>@endforeach
            </select>
        </div>
        @if ($tplFor !== '' && ! in_array((int) $tplFor, $own))
            <small class="rounded-lg bg-[#eef5fb] px-3 py-2 text-[13px] dark:bg-white/5">This consolidator uses the default template now. Save to give it its own.</small>
        @endif
        <label class="flex flex-col gap-1 text-[13.5px] font-bold">Subject<input type="text" wire:model="tplSubject" class="{{ $field }}">@error('tplSubject')<span class="text-[12.5px] text-red-600">{{ $message }}</span>@enderror</label>
        <label class="flex flex-col gap-1 text-[13.5px] font-bold">Message<textarea wire:model="tplBody" rows="11" class="{{ $field }} font-mono text-[13px] leading-relaxed"></textarea>@error('tplBody')<span class="text-[12.5px] text-red-600">{{ $message }}</span>@enderror</label>
        <div class="flex flex-wrap items-center gap-1.5"><small class="text-slate-500">Tap to add:</small>
            @foreach ($placeholders as $p)<button type="button" wire:click="addPlaceholder('{{ $p }}')" class="rounded-md bg-[#fff4c6] px-2 py-0.5 font-mono text-[12.5px] text-[#0e2433]">{{ $p }}</button>@endforeach
        </div>
        <div class="flex flex-wrap items-center gap-2.5">
            <button type="button" wire:click="saveTemplate" class="rounded-xl bg-[#0e2433] px-5 py-2.5 font-extrabold text-white dark:bg-white dark:text-[#0e2433]">Save</button>
            <button type="button" wire:click="$toggle('showPreview')" class="rounded-xl border border-slate-200 bg-white px-4 py-2.5 font-bold dark:border-white/10 dark:bg-white/5">👁 {{ $showPreview ? 'Hide preview' : 'Preview with a real box' }}</button>
            <button type="button" wire:click="sendPreview" class="rounded-xl border border-slate-200 bg-white px-4 py-2.5 font-bold dark:border-white/10 dark:bg-white/5"><span wire:loading.remove wire:target="sendPreview">✉️ Send preview to me</span><span wire:loading wire:target="sendPreview">Sending…</span></button>
            <button type="button" wire:click="resetTemplate" wire:confirm="Go back to the default text?" class="ml-auto font-extrabold text-[#2f6fb0]">Reset to default</button>
        </div>
        @if ($preview)
            <div class="rounded-xl border border-slate-200 bg-[#f7f9fa] p-4 text-[14px] dark:border-white/10 dark:bg-white/5">
                <small class="text-slate-500">Preview with box {{ $preview['invoice'] }} (not sent)</small>
                <p class="mt-1 text-[17px] font-extrabold">{{ $preview['subject'] }}</p>
                <div class="mt-2 whitespace-pre-line leading-relaxed">{{ $preview['body'] }}</div>
                @if ($preview['photos'])<div class="mt-3 flex flex-wrap gap-2">@foreach (array_slice($preview['photos'], 0, 6) as $ph)<img src="{{ \Illuminate\Support\Facades\Storage::disk('public')->url($ph) }}" alt="Box photo" class="h-24 w-32 rounded-lg object-cover">@endforeach</div>@endif
            </div>
        @endif
        <small class="text-slate-500">With “✨ AI”, the template is the guide for what to say, but the AI writes and translates it.</small>
    </section>
</div>
</x-filament-panels::page>
