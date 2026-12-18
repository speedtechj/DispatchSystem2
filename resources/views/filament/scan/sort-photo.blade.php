{{-- Part 105 (board 140): a copy of the Load truck condition + photo, for the box just sorted --}}
@php($condOrder = array_keys($conditions))
@php($ci = max(0, (int) array_search($condition ?? 'good', $condOrder, true)))
<div class="ds-so__photo" style="display: flex; flex-direction: column; gap: .5rem; margin-top: .25rem" wire:key="so-photo-{{ $photoBox->id }}-{{ $n }}">
    <div class="ds-sa__seg" role="group" aria-label="How does the box look?">
        <span class="ds-sa__segthumb is-{{ $condition ?? 'good' }}" style="left: calc(4px + {{ $ci }} * (100% - 8px) / 4)"></span>
        @foreach ($conditions as $key => $label)
            <button type="button" wire:click="setCondition('{{ $key }}')" @class(['is-on' => ($condition ?? 'good') === $key]) aria-pressed="{{ ($condition ?? 'good') === $key ? 'true' : 'false' }}"><i class="is-{{ $key }}"></i>{{ $label }}</button>
        @endforeach
    </div>
    @if (in_array($condition, ['damaged', 'wet', 'open'], true))
        <input type="text" class="ds-sa__note-in" wire:model.blur="note" maxlength="250" placeholder="What is wrong? (optional)" aria-label="What is wrong?">
    @endif

    <div class="ds-sa__photos ds-snap" wire:ignore data-ds-gallery
         x-data="{ rendered: @js($shots->pluck('id')->all()), inv: {{ (int) $photoBox->id }}, code: @js($photoBox->invoice), busy: false, msg: null,
            mine() { return window.dsPhotos ? window.dsPhotos.of(this.inv).filter((i) => ! this.rendered.includes(i.serverId)) : [] },
            info() { return { invoiceId: this.inv, code: this.code, condition: $wire.condition, note: $wire.note, url: @js(route('scan.box-photo')) } },
            async here() {
                if (this.busy) return; this.busy = true; this.msg = null;
                if (! window.dsPhotoCam) { this.busy = false; return this.app(); }
                const cond = { good: 'Good', damaged: 'Damaged', wet: 'Wet', open: 'Open' }[$wire.condition] || '';
                for (;;) {
                    const f = await window.dsPhotoCam.open({ title: this.code + (cond ? ' · ' + cond : ''), count: this.mine().length + this.rendered.length });
                    if (! f) { this.msg = 'Not saved. Tap Take photo again.'; break; }
                    const said = window.dsPhotoCheck ? await window.dsPhotoCheck(f, { auto: {{ (int) \App\Models\AppSetting::get('photos.auto_use', 3) }}, sharp: true, blurLimit: {{ (int) \App\Models\AppSetting::get('photos.blur_limit', 60) }} }) : 'use';
                    if (said === 'use') { window.dsPhotos.add(f, this.info()); $wire.photoQueued(this.inv); break; }
                }
                this.busy = false;
            },
            app() { window.dispatchEvent(new CustomEvent('ds-scanner', { detail: { release: true } })); this.$refs.file.value = ''; this.$refs.file.click() },
            picked(e) { const f = e.target.files[0]; if (f) { window.dsPhotos.add(f, this.info()); $wire.photoQueued(this.inv) } } }">
        <input type="file" accept="image/*" capture="environment" x-ref="file" class="hidden" x-on:change="picked($event)">
        @foreach ($shots as $shot)
            <span class="ds-sa__shot" data-ds-photo="{{ $shot->url() }}"><img src="{{ $shot->url() }}" alt="Photo {{ $loop->iteration }}"><b class="is-done">✓</b></span>
        @endforeach
        <template x-for="it in mine()" :key="it.id">
            <span class="ds-sa__shot" x-bind:data-ds-photo="it.failed ? null : it.thumb" x-on:click="it.failed && window.dsPhotos.retry(it)"><img :src="it.thumb" alt="Photo"><b :class="{ 'is-done': it.done, 'is-bad': it.failed }" x-text="it.failed ? 'Retry' : (it.done ? '✓' : it.p + '%')"></b></span>
        </template>
        <button type="button" class="ds-snap__here" x-on:click="here()" x-bind:disabled="busy">📷 Take photo</button>
        <button type="button" class="ds-snap__app" x-on:click="app()">Camera app<small>close-up</small></button>
        <p class="ds-snap__note" x-text="msg || (mine().length ? 'Uploads in the back. You can scan the next box now.' : (['damaged', 'wet', 'open'].includes($wire.condition) ? 'Damaged: take a photo. Camera app for a close-up with flash.' : 'Photo optional · Take photo opens the big camera: aim, tap to focus, then the white button.'))"></p>
    </div>
    @if ($needPhoto)
        <p @class(['ds-lc__need', 'is-nag' => $photoNag > 0]) wire:key="so-need-{{ $photoNag }}">📷 A photo of this box is required. Take one, then scan the next box.</p>
    @endif
    {{-- a photo that is not Good made an Invoice issue (Part 72) --}}
    <span class="hidden" x-data x-on:ds-photo-issue.window="$wire.$refresh()"></span>
    @if (\App\Support\Boxes\DamageIssues::ready() && ($madeIssue = \App\Models\Invoiceissue::where('invoice_id', $photoBox->id)->where('source', 'like', 'scan:%')->where('created_at', '>=', now()->subDay())->latest('id')->first()))
        <p class="ds-snap__issue">→ Invoice issue made · {{ $madeIssue->boxissue?->issue_type ?? 'issue' }} · the office is told</p>
    @endif
</div>
