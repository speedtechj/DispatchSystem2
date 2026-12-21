<x-filament-panels::page>
{{-- Part 121 (boards 151–151d): Scan app › Customer pickup. No trip; the office prints the receipt. --}}
@php
    $card = 'background: rgba(255,255,255,.06); border-radius: 14px; padding: .75rem .85rem; display: flex; flex-direction: column; gap: .35rem';
    $stateColor = ['here' => '#6ee7a8', 'coming' => '#fca5a5', 'trip' => '#fcd34d', 'delivered' => '#9fb2c2'];
@endphp
<div class="ds-sa ds-so"
     x-data="{
        beep(f, ms, at) { try { const c = this.ctx || (this.ctx = new (window.AudioContext || window.webkitAudioContext)()); const o = c.createOscillator(); const g = c.createGain(); o.frequency.value = f; o.type = 'square'; g.gain.value = 0.08; o.connect(g); g.connect(c.destination); o.start(c.currentTime + at); o.stop(c.currentTime + at + ms / 1000); } catch (e) {} },
        feedback(k) {
            if (k === 'bad') { if (navigator.vibrate) navigator.vibrate([200, 80, 200]); this.beep(380, 180, 0); this.beep(380, 180, 0.28); }
            else if (k === 'warn') { if (navigator.vibrate) navigator.vibrate([120, 60, 120]); this.beep(520, 160, 0); }
            else if (navigator.vibrate) navigator.vibrate(60);
        }
     }"
     x-on:ds-pickup-result.window="feedback($event.detail.kind)">

    @if ($msg)
        <div wire:key="pk-msg-{{ md5(json_encode($msg)) }}" style="margin: .25rem 0; padding: .6rem .8rem; border-radius: 12px; font-weight: 700;
            background: {{ $msg['tone'] === 'bad' ? '#3a1717' : ($msg['tone'] === 'ok' ? '#12392a' : '#14283a') }}; color: {{ $msg['tone'] === 'bad' ? '#ff8a7a' : ($msg['tone'] === 'ok' ? '#6ee7a8' : '#cbd5e1') }}">{{ $msg['text'] }}</div>
    @endif

    {{-- ============================== 1 · waiting here, or find ============================== --}}
    @if ($screen === 'list')
        <section class="ds-sa__screen" wire:key="pk-list" style="display: flex; flex-direction: column; gap: .7rem">
            <a href="{{ $homeUrl }}" class="ds-sa__pill"><span aria-hidden="true">‹</span> Back</a>
            <header class="ds-sa__title"><span><small>🙋 Customer pickup · {{ $placeName }}</small><strong>Who is picking up?</strong></span></header>
            <input type="search" wire:model.live.debounce.400ms="find" placeholder="Invoice, name or phone…" aria-label="Find the customer"
                   style="width: 100%; padding: .75rem .9rem; border-radius: 12px; border: 0; font-size: 1rem; color: #0e2433; background: #fff">
            <details wire:ignore.self>
                <summary class="ds-sa__primary" style="list-style: none; text-align: center; cursor: pointer" x-on:click="window.dsWarmCamera && window.dsWarmCamera(@js($findScanner['formats']))">📷 Scan a box of the customer</summary>
                <div class="ds-sa__cam" wire:ignore x-data="barcodeScanner(@js($findScanner))" style="margin-top: .5rem; min-height: 220px">
                    <video x-ref="video" playsinline muted autoplay></video>
                    <div class="ds-sa__frame" x-bind:class="{ 'is-hit': flash }"><i></i><i></i><i></i><i></i><span x-show="scanning" class="ds-sa__sweep"></span></div>
                    <p class="ds-sa__camtext" x-show="loading" x-cloak>Starting camera…</p>
                    <p class="ds-sa__camtext is-error" x-show="error" x-text="error" x-cloak></p>
                </div>
            </details>

            @if (mb_strlen(trim($find)) >= 3)
                <p class="ds-sa__label">Found</p>
                @forelse ($results as $r)
                    <button type="button" wire:click="openCustomer({{ $r['boxes']->first()['id'] ?? 0 }})" wire:key="pk-r-{{ $r['key'] }}" style="{{ $card }}; text-align: left; border: 0; color: inherit">
                        <b>{{ $r['name'] }}</b>
                        <small style="color: #9fb2c2">{{ $r['city'] }}{{ $r['phone4'] ? ' · phone ••'.$r['phone4'] : '' }} · {{ $r['boxes']->count() }} {{ Str::plural('box', $r['boxes']->count()) }} · {{ $r['boxes']->where('state', 'here')->count() }} here</small>
                    </button>
                @empty
                    <div class="ds-sa__note">No box for {{ $placeName }} matches. Try the invoice number or the last digits of the phone.</div>
                @endforelse
                @if (count($results) >= 20)<small style="color: #9fb2c2">Type more to narrow.</small>@endif
            @endif

            <p class="ds-sa__label">Waiting for pickup here · {{ $waiting->count() }}</p>
            @forelse ($waiting as $w)
                <div style="{{ $card }}" wire:key="pk-w-{{ $w['ids'][0] }}">
                    <span style="display: flex; gap: .5rem; align-items: baseline"><b style="flex: 1">{{ $w['name'] }}</b>
                        <small style="color: {{ $w['days'] >= 7 ? '#ff8a7a' : '#9fb2c2' }}; font-weight: 700">{{ $w['days'] }} {{ Str::plural('day', $w['days']) }}</small></span>
                    <small style="color: #9fb2c2">{{ $w['boxes'] }} {{ Str::plural('box', $w['boxes']) }} · {{ $w['here'] }} here{{ $w['by'] ? ' · marked by '.$w['by'] : '' }}{{ $w['note'] ? ' · '.$w['note'] : '' }}</small>
                    <button type="button" class="ds-sa__primary" style="margin-top: .25rem" wire:click="openCustomer({{ $w['box_id'] }})">Serve this customer</button>
                </div>
            @empty
                <div class="ds-sa__note">No box is marked for pickup here. A walk-in customer: find them above.</div>
            @endforelse
        </section>
    @endif

    {{-- ============================== 2 · the customer's boxes ============================== --}}
    @if ($screen === 'customer')
        <section class="ds-sa__screen" wire:key="pk-cust" style="display: flex; flex-direction: column; gap: .7rem">
            <button type="button" class="ds-sa__pill" wire:click="backToList"><span aria-hidden="true">‹</span> Back</button>
            <header class="ds-sa__title"><span><small>🙋 Customer pickup · {{ $placeName }}</small><strong>{{ $customer['name'] ?? '' }}</strong></span></header>
            <div style="{{ $card }}">
                <small style="color: #9fb2c2">{{ $customer['city'] ?? '' }}{{ ! empty($customer['phone4']) ? ' · phone ••'.$customer['phone4'] : '' }}</small>
                @foreach ($customer['boxes'] ?? [] as $b)
                    <span style="display: flex; gap: .5rem; align-items: center; padding: .35rem 0; border-top: 1px solid rgba(255,255,255,.08)" wire:key="pk-cb-{{ $b['id'] }}">
                        <b style="background: #2563eb; border-radius: 6px; padding: 0 .4rem; min-width: 1.6rem; text-align: center">{{ $b['section'] ?: '—' }}</b>
                        <span style="flex: 1">{{ $b['invoice'] }} @if ($b['type'])<small style="color: #c4b5fd">{{ $b['type'] }}</small>@endif</span>
                        <small style="color: {{ $stateColor[$b['state']] }}; font-weight: 700">{{ \App\Support\Pickups\CustomerPickups::STATE_TEXT[$b['state']] }}</small>
                    </span>
                @endforeach
                @php($here = collect($customer['boxes'] ?? [])->where('state', 'here')->count())
                @php($all = collect($customer['boxes'] ?? [])->count())
                @if ($here < $all)
                    <span style="margin-top: .35rem; padding: .45rem .6rem; border-radius: 9px; background: #3b2a10; color: #fcd34d; font-size: .85rem">⚠ {{ $here }} of {{ $all }} here · the others stay For pickup</span>
                @endif
            </div>
            <button type="button" class="ds-sa__primary" wire:click="start" @disabled(! $here)
                    x-on:click="window.dsWarmCamera && window.dsWarmCamera(@js($boxScanner['formats']))">Start: scan the {{ $here }} {{ Str::plural('box', $here) }}</button>
        </section>
    @endif

    {{-- ============================== 3 · scan + take picture ============================== --}}
    @if ($screen === 'scan')
        <section class="ds-sa__screen ds-sa__scan" wire:key="pk-scan">
            <div class="ds-sa__cam" wire:ignore x-data="barcodeScanner(@js($boxScanner))">
                <video x-ref="video" playsinline muted autoplay></video>
                <div class="ds-sa__frame" x-bind:class="{ 'is-hit': flash }"><i></i><i></i><i></i><i></i><span x-show="scanning" class="ds-sa__sweep"></span></div>
                <p class="ds-sa__camtext" x-show="loading" x-cloak>Starting camera…</p>
                <p class="ds-sa__camtext is-error" x-show="error" x-text="error" x-cloak></p>
                <div class="ds-sa__controls">
                    <label class="ds-sa__type">
                        <input type="text" x-model="manualCode" x-on:keydown.enter.prevent="submitManual()" placeholder="Type the box number" autocomplete="off" autocapitalize="characters" spellcheck="false" enterkeyhint="go" aria-label="Box number">
                        <button type="button" x-on:click="submitManual()" aria-label="Find">→</button>
                    </label>
                </div>
            </div>
            <header class="ds-sa__bar">
                <button type="button" class="ds-sa__back" wire:click="backToCustomer" aria-label="Back">‹</button>
                <span class="ds-sa__bartext"><small>🙋 Customer pickup</small><strong>{{ $customer['name'] ?? '' }}</strong></span>
                <span class="ds-sa__count"><strong>{{ collect($picked)->where('scanned', true)->count() }}/{{ count($picked) }}</strong><small>scanned</small></span>
            </header>

            @if ($currentBox && isset($picked[$currentBox->id]))
                @php($shots = \App\Models\BoxPhoto::where('invoice_id', $currentBox->id)->where('step', 'pickup')->where('created_at', '>=', now()->setTimestamp($startedAt ?? now()->timestamp)->subMinute())->get())
                <div class="ds-so__photo" style="display: flex; flex-direction: column; gap: .5rem; margin: .5rem 0" wire:key="pk-photo-{{ $currentBox->id }}">
                    <b>{{ $currentBox->invoice }} · take its picture</b>
                    <div class="ds-sa__photos ds-snap" wire:ignore data-ds-gallery
                         x-data="{ rendered: @js($shots->pluck('id')->all()), inv: {{ (int) $currentBox->id }}, code: @js($currentBox->invoice), busy: false, msg: null,
                            mine() { return window.dsPhotos ? window.dsPhotos.of(this.inv).filter((i) => ! this.rendered.includes(i.serverId)) : [] },
                            info() { return { invoiceId: this.inv, code: this.code, url: @js(route('scan.box-photo')) } },
                            async here() {
                                if (this.busy) return; this.busy = true; this.msg = null;
                                if (! window.dsPhotoCam) { this.busy = false; return this.app(); }
                                for (;;) {
                                    const f = await window.dsPhotoCam.open({ title: this.code + ' · Customer pickup', count: this.mine().length + this.rendered.length });
                                    if (! f) { this.msg = 'Not saved. Tap Take picture again.'; break; }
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
                        <button type="button" class="ds-snap__here" x-on:click="here()" x-bind:disabled="busy">📷 Take picture</button>
                        <button type="button" class="ds-snap__app" x-on:click="app()">Camera app<small>close-up</small></button>
                        <p class="ds-snap__note" x-text="msg || 'Take picture opens the big camera, the same as Unload.'"></p>
                    </div>
                    <div class="ds-sa__seg" role="group" aria-label="How does the box look?" style="display: flex; gap: .4rem">
                        @foreach (['good' => 'Good', 'damaged' => 'Damaged'] as $k => $label)
                            <button type="button" wire:click="setCond({{ $currentBox->id }}, '{{ $k }}')" @class(['is-on' => ($picked[$currentBox->id]['cond'] ?? 'good') === $k])
                                style="flex: 1; padding: .6rem; border-radius: 12px; font-weight: 900; {{ ($picked[$currentBox->id]['cond'] ?? 'good') === $k ? 'background: #f6be00; color: #0e2433' : 'background: #14283a; color: #fff' }}">{{ $label }}</button>
                        @endforeach
                    </div>
                </div>
            @endif

            <div style="display: flex; flex-direction: column; gap: .35rem; margin-top: .4rem">
                @foreach ($picked as $id => $p)
                    @php($photoOk = $this->hasPhoto((int) $id))
                    <span wire:key="pk-row-{{ $id }}" style="display: flex; gap: .5rem; align-items: center; padding: .5rem .7rem; border-radius: 10px; font-size: .9rem;
                        background: {{ $p['scanned'] ? ($photoOk ? '#12392a' : '#3b2a10') : '#14283a' }}">
                        <span>{{ $p['scanned'] ? '✅' : '⬜' }}</span>
                        <b>{{ $boxes[$id]['invoice'] ?? $id }}</b>
                        <small style="flex: 1; color: #9fb2c2">{{ ! empty($boxes[$id]['section']) ? 'Section '.$boxes[$id]['section'] : '' }}{{ $p['cond'] === 'damaged' ? ' · Damaged' : '' }}</small>
                        <small>{{ $p['scanned'] ? ($photoOk ? '📷 ✓' : '📷 needed') : 'not yet' }}</small>
                        @if (! $p['scanned'])<button type="button" wire:click="leaveOut({{ $id }})" style="color: #9fb2c2; font-size: .75rem" aria-label="Not now">Not now</button>@endif
                    </span>
                @endforeach
            </div>
            <button type="button" class="ds-sa__primary" style="margin-top: .6rem" wire:click="toProof" @disabled(! $this->readyForProof())>Next: proof of pickup</button>
        </section>
    @endif

    {{-- ============================== 4 · proof of pickup ============================== --}}
    @if ($screen === 'proof')
        <section class="ds-sa__screen" wire:key="pk-proof" style="display: flex; flex-direction: column; gap: .6rem">
            <button type="button" class="ds-sa__pill" wire:click="backToScan"><span aria-hidden="true">‹</span> Back</button>
            <header class="ds-sa__title"><span><small>🙋 {{ count($picked) }} {{ Str::plural('box', count($picked)) }} for {{ $customer['name'] ?? '' }}</small><strong>Proof of pickup</strong></span></header>
            <label style="display: flex; flex-direction: column; gap: .25rem"><small style="color: #9fb2c2">Picked up by</small>
                <input type="text" wire:model.blur="pickedBy" maxlength="120" placeholder="Full name" style="padding: .7rem .8rem; border-radius: 10px; border: 0; color: #0e2433; background: #fff">
                @error('pickedBy')<small style="color: #ff8a7a">{{ $message }}</small>@enderror</label>
            <small style="color: #9fb2c2">Who is it to the receiver?</small>
            <div style="display: flex; gap: .4rem">
                @foreach ($relations as $r)
                    <button type="button" wire:click="$set('relationship', '{{ $r }}')" style="flex: 1; padding: .55rem; border-radius: 999px; font-weight: 800; {{ $relationship === $r ? 'background: #f6be00; color: #0e2433' : 'background: #14283a; color: #fff' }}">{{ $r }}</button>
                @endforeach
            </div>
            <div style="display: flex; gap: .5rem">
                <label style="flex: 1.4; display: flex; flex-direction: column; gap: .25rem"><small style="color: #9fb2c2">ID type</small>
                    <select wire:model="idType" style="padding: .65rem; border-radius: 10px; color: #0e2433; background: #fff"><option value="">Choose…</option>@foreach ($idTypes as $t)<option value="{{ $t }}">{{ $t }}</option>@endforeach</select>
                    @error('idType')<small style="color: #ff8a7a">{{ $message }}</small>@enderror</label>
                <label style="flex: 1; display: flex; flex-direction: column; gap: .25rem"><small style="color: #9fb2c2">Last 4 of ID</small>
                    <input type="text" wire:model.blur="idLast4" maxlength="4" inputmode="text" autocapitalize="characters" style="padding: .65rem; border-radius: 10px; border: 0; color: #0e2433; background: #fff; letter-spacing: .2em">
                    @error('idLast4')<small style="color: #ff8a7a">{{ $message }}</small>@enderror</label>
            </div>
            <div style="display: flex; gap: .5rem">
                @foreach (['idShot' => ['Photo of the ID', $idPhoto, 'addIdShot'], 'personShot' => ['Person with the boxes', $personPhoto, 'addPersonShot']] as $prop => [$label, $have, $method])
                    <div style="flex: 1" wire:key="pk-{{ $prop }}" x-data="{ busy: false,
                            async take() {
                                if (this.busy) return;
                                if (! window.dsTakePhoto) { this.$refs.file.value = ''; return this.$refs.file.click(); }
                                this.busy = true;
                                const f = await window.dsTakePhoto({ title: @js($label), count: 0, auto: {{ (int) \App\Models\AppSetting::get('photos.auto_use', 3) }}, blurLimit: {{ (int) \App\Models\AppSetting::get('photos.blur_limit', 60) }} });
                                if (! f) { this.busy = false; return; }
                                const out = window.dsShrinkPhoto ? await window.dsShrinkPhoto(f) : f;
                                $wire.upload('{{ $prop }}', out, () => $wire.{{ $method }}().then(() => { this.busy = false }), () => { this.busy = false });
                            } }">
                        <input type="file" accept="image/*" capture="environment" x-ref="file" class="hidden" x-on:change="const f = $event.target.files[0]; if (f) { busy = true; $wire.upload('{{ $prop }}', f, () => $wire.{{ $method }}().then(() => { busy = false }), () => { busy = false }) }">
                        <button type="button" x-on:click="take()" x-bind:disabled="busy" style="width: 100%; min-height: 78px; border-radius: 12px; border: 2px dashed {{ $have ? '#6ee7a8' : '#3b5468' }}; color: {{ $have ? '#6ee7a8' : '#9fb2c2' }}; font-size: .85rem; font-weight: 700">
                            <span x-show="! busy">{{ $have ? '✓ ' : '📷 ' }}{{ $label }}{{ $have ? ' · again' : '' }}</span><span x-show="busy" x-cloak>Uploading…</span></button>
                    </div>
                @endforeach
            </div>
            @error('idPhoto')<small style="color: #ff8a7a">{{ $message }}</small>@enderror
            @error('personPhoto')<small style="color: #ff8a7a">{{ $message }}</small>@enderror
            @error('idShot')<small style="color: #ff8a7a">{{ $message }}</small>@enderror
            @error('personShot')<small style="color: #ff8a7a">{{ $message }}</small>@enderror
            <small style="color: #9fb2c2">Signature</small>
            <div class="ds-dr__sign" wire:ignore wire:key="pk-sign" x-data="dsSignPad(false)" style="background: #fff; border-radius: 12px; position: relative">
                <canvas x-ref="pad" aria-label="Sign here with your finger" style="width: 100%; height: 150px; display: block; touch-action: none"></canvas>
                <span x-show="empty" style="position: absolute; inset: 0; display: flex; align-items: center; justify-content: center; color: #94a3b8; pointer-events: none">✍ Sign here with your finger</span>
                <div style="display: flex; justify-content: space-between; padding: .3rem .6rem; color: #0e2433"><button type="button" x-on:click="clear()">Clear</button><span x-show="! empty" x-cloak>✓ Signed</span></div>
            </div>
            @error('signature')<small style="color: #ff8a7a">{{ $message }}</small>@enderror
            <button type="button" class="ds-sa__primary" wire:click="release" wire:loading.attr="disabled" wire:target="release,idShot,personShot">Release {{ count($picked) }} {{ Str::plural('box', count($picked)) }}{{ trim($pickedBy) !== '' ? ' to '.$pickedBy : '' }}</button>
        </section>
    @endif

    {{-- ============================== 5 · done ============================== --}}
    @if ($screen === 'done' && $done)
        <section class="ds-sa__screen" wire:key="pk-done" style="display: flex; flex-direction: column; gap: .7rem; text-align: center; padding-top: 2rem">
            <div style="font-size: 3.2rem">✅</div>
            <strong style="font-size: 1.3rem">{{ $done['n'] }} {{ Str::plural('box', $done['n']) }} released</strong>
            <small style="color: #9fb2c2">to {{ $done['by'] }} ({{ $done['rel'] }}) for {{ $done['name'] }}</small>
            <div style="{{ $card }}; background: #12392a"><span style="color: #6ee7a8">✓ Delivered · picked up at {{ $placeName }}</span><small style="color: #9fb2c2">Status to the consolidator · Box history · Activity</small></div>
            @if ($done['left'])
                <div style="{{ $card }}; background: #3b2a10"><span style="color: #fcd34d">⏳ {{ count($done['left']) }} {{ Str::plural('box', count($done['left'])) }} {{ count($done['left']) === 1 ? 'stays' : 'stay' }} For pickup</span><small style="color: #9fb2c2">{{ implode(' · ', $done['left']) }}</small></div>
            @endif
            <small style="color: #9fb2c2">The office prints the receipt.</small>
            <button type="button" class="ds-sa__primary" wire:click="nextCustomer">Next customer</button>
        </section>
    @endif
</div>
</x-filament-panels::page>
