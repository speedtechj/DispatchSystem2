<x-filament-panels::page>
{{-- Part 121g (board 152): Scan app › Customer pickup, the same look as Unload. Camera first; the box scanned to find
     the customer counts already; Take picture = the big camera of Unload; then who takes them; Release. --}}
@php
    $stateColor = ['here' => '#6ee7a8', 'coming' => '#ff8a7a', 'trip' => '#fcd34d', 'delivered' => '#9fb2c2'];
    $dark = 'background: #0b141b; color: #eef3f6; min-height: 100dvh; padding: 1rem 1rem calc(env(safe-area-inset-bottom) + 1.5rem); display: flex; flex-direction: column; gap: .8rem; max-width: 34rem; margin: 0 auto';
    $glass = 'background: rgb(255 255 255 / .06); border-radius: 1rem; padding: .75rem .85rem';
    $sec = fn ($code) => '<b style="display:inline-grid;place-items:center;min-width:2.1rem;height:2.1rem;padding:0 .4rem;border-radius:.6rem;background:#1d6fb8;color:#fff;font-weight:900;font-size:1rem">'.e($code ?: '—').'</b>';
    $scannedN = collect($picked)->where('scanned', true)->count();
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

    {{-- ============================== camera: find the customer, then scan their boxes ============================== --}}
    @if ($screen === 'scan')
        <section class="ds-sa__screen ds-sa__scan" wire:key="pk-scan">
            <div class="ds-sa__cam" wire:ignore x-data="barcodeScanner(@js($scanner))">
                <video x-ref="video" playsinline muted autoplay></video>
                <div class="ds-sa__frame" x-bind:class="{ 'is-hit': flash }"><i></i><i></i><i></i><i></i><span x-show="scanning" class="ds-sa__sweep"></span></div>
                <p class="ds-sa__camtext" x-show="loading" x-cloak>Starting camera…</p>
                <p class="ds-sa__camtext is-error" x-show="error" x-text="error" x-cloak></p>
                <p class="ds-sa__camtext is-hint" x-show="hint && ! error" x-text="hint" x-cloak></p>
                <div class="ds-sa__controls">
                    <label class="ds-sa__type">
                        <input type="text" x-model="manualCode" x-on:keydown.enter.prevent="submitManual()" placeholder="Type the box number" autocomplete="off" autocapitalize="characters" spellcheck="false" enterkeyhint="go" aria-label="Box number">
                        <button type="button" x-on:click="submitManual()" aria-label="Find">→</button>
                    </label>
                    <div class="ds-sa__buttons">
                        <button type="button" class="ds-sa__round" x-show="torchSupported && scanning" x-on:click="toggleTorch()" x-bind:class="{ 'is-on': torchOn }" aria-label="Flashlight" x-cloak>
                            <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M9 2h6l-1 6h-4zM10 8h4v12a2 2 0 0 1-4 0z"/></svg>
                        </button>
                        <button type="button" class="ds-sa__shutter" x-on:click="toggle()" x-bind:aria-label="scanning ? 'Stop camera' : 'Start camera'">
                            <span x-bind:class="{ 'is-live': scanning }"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round"><path d="M4 8V5a1 1 0 0 1 1-1h3M16 4h3a1 1 0 0 1 1 1v3M20 16v3a1 1 0 0 1-1 1h-3M8 20H5a1 1 0 0 1-1-1v-3M7 12h10"/></svg></span>
                        </button>
                    </div>
                </div>
            </div>

            <header class="ds-sa__bar">
                @if ($customerBox)
                    <button type="button" class="ds-sa__back" wire:click="backToList" aria-label="Back">‹</button>
                    <span class="ds-sa__bartext"><small>🙋 {{ $customer['name'] ?? '' }}{{ ! empty($customer['city']) ? ' · '.$customer['city'] : '' }}</small><strong>Scan · picture · condition</strong></span>
                    <span class="ds-sa__count"><strong>{{ $scannedN }}</strong><small>of {{ count($picked) }}</small></span>
                @else
                    <a href="{{ $homeUrl }}" class="ds-sa__back" aria-label="Back">‹</a>
                    <span class="ds-sa__bartext"><small>🙋 Customer pickup · {{ $placeName }}</small><strong>Scan a box of the customer</strong></span>
                    <span class="ds-sa__count"><strong>{{ $waiting->count() }}</strong><small>waiting</small></span>
                @endif
            </header>

            {{-- -------- no customer yet: waiting list and search -------- --}}
            @if (! $customerBox)
                <div @class(['ds-sa__sheet', 'is-bad' => ($msg['tone'] ?? '') === 'bad']) wire:key="pk-find" style="max-height: 58dvh; overflow-y: auto">
                    <span class="ds-sa__grab"></span>
                    @if ($msg)<p style="margin: 0; font-weight: 700; color: {{ $msg['tone'] === 'bad' ? '#ff9d93' : '#f3c98a' }}">{{ $msg['text'] }}</p>@endif
                    <input type="search" wire:model.live.debounce.400ms="find" placeholder="⌨ Or type invoice, name or phone" aria-label="Find the customer"
                           style="width: 100%; padding: .8rem .95rem; border-radius: 1rem; border: 0; font-size: 1rem; background: rgb(255 255 255 / .08); color: #eef3f6">
                    @if (mb_strlen(trim($find)) >= 3)
                        @forelse ($results as $r)
                            <button type="button" wire:click="openCustomer({{ $r['boxes']->first()['id'] ?? 0 }})" wire:key="pk-r-{{ $r['key'] }}" style="{{ $glass }}; text-align: left; border: 0; color: inherit; display: flex; flex-direction: column; gap: .15rem">
                                <b>{{ $r['name'] }}</b>
                                <small style="color: #9fb2c2">{{ $r['city'] }}{{ $r['phone4'] ? ' · phone ••'.$r['phone4'] : '' }} · {{ $r['boxes']->count() }} {{ Str::plural('box', $r['boxes']->count()) }} · {{ $r['boxes']->where('state', 'here')->count() }} here</small>
                            </button>
                        @empty
                            <small style="color: #9fb2c2">No box for {{ $placeName }} matches. Try the invoice number or the last digits of the phone.</small>
                        @endforelse
                    @endif
                    <small style="color: #9fb2c2; font-weight: 800; letter-spacing: .02em">WAITING HERE · {{ $waiting->count() }}</small>
                    @forelse ($waiting as $w)
                        <button type="button" wire:click="openCustomer({{ $w['box_id'] }})" wire:key="pk-w-{{ $w['ids'][0] }}" style="{{ $glass }}; text-align: left; border: 0; color: inherit; display: flex; flex-direction: column; gap: .15rem">
                            <span style="display: flex; gap: .5rem; align-items: baseline"><b style="flex: 1">{{ $w['name'] }}</b>
                                <small style="color: {{ $w['days'] >= 7 ? '#ff8a7a' : '#9fb2c2' }}; font-weight: 800">{{ $w['days'] }} {{ Str::plural('day', $w['days']) }}</small></span>
                            <small style="color: #9fb2c2">{{ $w['boxes'] }} {{ Str::plural('box', $w['boxes']) }} · {{ $w['here'] }} here{{ $w['by'] ? ' · marked by '.$w['by'] : '' }}{{ $w['here'] === 0 ? ' · not unloaded yet' : '' }}</small>
                        </button>
                    @empty
                        <small style="color: #9fb2c2">No box is marked for pickup here. A walk-in customer: scan a box or type above.</small>
                    @endforelse
                </div>

            {{-- -------- the customer's boxes: the box just scanned, its picture and condition -------- --}}
            @else
                @php($cur = $currentBox && isset($picked[$currentBox->id]) ? $currentBox : null)
                @php($bad = ($msg['tone'] ?? '') === 'bad')
                <div @class(['ds-sa__sheet', 'is-ok' => $cur && ! $bad, 'is-bad' => $bad]) wire:key="pk-sheet-{{ $cur?->id ?? 'none' }}-{{ $scannedN }}" style="max-height: 70dvh; overflow-y: auto">
                    <span class="ds-sa__grab"></span>
                    @if ($bad || ! $cur)
                        <div class="ds-sa__hit">
                            <span class="ds-sa__mark {{ $bad ? 'is-bad' : 'is-ok' }}">{{ $bad ? '✗' : '▣' }}</span>
                            <span><strong>{{ $bad ? 'Not this box' : 'Scan a box of '.($customer['name'] ?? 'the customer') }}</strong><small>{{ $msg['text'] ?? 'Scan each box you hand over. Each one needs a picture.' }}</small></span>
                        </div>
                    @endif
                    @if ($cur)
                        <div class="ds-sa__hit">
                            <span class="ds-sa__mark is-ok"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="3" stroke-linecap="round" stroke-linejoin="round"><path d="m5 12.5 4.5 4.5L19 7.5"/></svg></span>
                            <span><strong>{{ $cur->invoice }} · box {{ $scannedN }} of {{ count($picked) }}</strong><small>{{ Str::title(trim((string) $cur->boxtype)) ?: 'Box' }} · take its picture</small></span>
                            {!! $sec($boxes[$cur->id]['section'] ?? null) !!}
                        </div>

                        <div style="display: grid; grid-template-columns: 1fr 1fr; gap: .5rem" role="group" aria-label="How does the box look?">
                            @foreach (['good' => '✓ Good', 'damaged' => 'Damaged'] as $k => $label)
                                @php($on = ($picked[$cur->id]['cond'] ?? 'good') === $k)
                                <button type="button" wire:click="setCond({{ $cur->id }}, '{{ $k }}')" aria-pressed="{{ $on ? 'true' : 'false' }}"
                                        style="height: 3rem; border-radius: 1rem; font-weight: 900; {{ $on ? ($k === 'good' ? 'background: #16a34a; color: #fff' : 'background: #c2410c; color: #fff') : 'background: rgb(255 255 255 / .06); color: #eef3f6' }}">{{ $label }}</button>
                            @endforeach
                        </div>

                        @php($shots = \App\Models\BoxPhoto::where('invoice_id', $cur->id)->where('step', 'pickup')->where('created_at', '>=', now()->setTimestamp($startedAt ?? now()->timestamp)->subMinute())->get())
                        <div class="ds-sa__photos ds-snap" wire:ignore data-ds-gallery wire:key="pk-shots-{{ $cur->id }}"
                             x-data="{ rendered: @js($shots->pluck('id')->all()), inv: {{ (int) $cur->id }}, code: @js($cur->invoice), busy: false, msg: null,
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
                            <p class="ds-snap__note" x-text="msg || 'Take picture opens the big camera, the same as Unload. Then scan the next box.'"></p>
                        </div>
                    @endif

                    {{-- every box of the customer: scanned, picture, section --}}
                    <div style="display: flex; flex-direction: column; gap: .35rem">
                        @foreach ($boxes as $id => $b)
                            @php($in = isset($picked[$id]))
                            @php($p = $picked[$id] ?? null)
                            @php($photoOk = $in && $this->hasPhoto((int) $id))
                            <span wire:key="pk-row-{{ $id }}" style="display: flex; gap: .6rem; align-items: center; padding: .45rem .6rem; border-radius: .8rem; font-size: .9rem;
                                background: {{ ! $in ? 'rgb(255 255 255 / .03)' : ($p['scanned'] ? ($photoOk ? 'rgb(22 163 74 / .22)' : 'rgb(234 179 8 / .18)') : 'rgb(255 255 255 / .06)') }}">
                                {!! $sec($b['section']) !!}
                                <span style="flex: 1"><b>{{ $b['invoice'] }}</b> @if ($b['type'])<small style="color: #c4b5fd">{{ $b['type'] }}</small>@endif{{ $p && $p['cond'] === 'damaged' ? ' · Damaged' : '' }}</span>
                                @if (! $in)
                                    <small style="color: {{ $stateColor[$b['state']] }}; font-weight: 800">{{ \App\Support\Pickups\CustomerPickups::STATE_TEXT[$b['state']] }}</small>
                                @elseif ($p['scanned'])
                                    <small style="font-weight: 800">{{ $photoOk ? '✅ 📷 ✓' : '✅ 📷 now' }}</small>
                                @else
                                    <small style="color: #9fb2c2">not yet</small>
                                    <button type="button" wire:click="leaveOut({{ $id }})" style="color: #9fb2c2; font-size: .75rem; text-decoration: underline">not now</button>
                                @endif
                            </span>
                        @endforeach
                    </div>
                    @php($left = collect($boxes)->filter(fn ($b, $id) => isset($picked[$id]) && ! $picked[$id]['scanned'])->groupBy('section')->map->count())
                    @if ($left->isNotEmpty())
                        <div style="{{ $glass }}; background: rgb(29 111 184 / .22)"><b>Next: go to the sections</b><br><small style="color: #9fb2c2">{{ $left->map(fn ($n, $s) => ($s ?: '—').': '.$n.' '.Str::plural('box', $n))->join(' · ') }}</small></div>
                    @endif
                    <button type="button" class="ds-sa__primary" wire:click="toProof" @disabled(! $this->readyForProof())
                            style="{{ $this->readyForProof() ? '' : 'background: rgb(255 255 255 / .1); color: #9fb2c2' }}">Next: who takes them</button>
                </div>
            @endif
        </section>
    @endif

    {{-- ============================== who takes them ============================== --}}
    @if ($screen === 'proof')
        <section class="ds-sa__screen ds-sa__scan" wire:key="pk-proof" style="{{ $dark }}">
            <header style="display: flex; align-items: center; gap: .75rem">
                <button type="button" class="ds-sa__back" wire:click="backToScan" aria-label="Back" style="position: static">‹</button>
                <span style="line-height: 1.2"><small style="color: #9fb2c2">🙋 {{ count($picked) }} {{ Str::plural('box', count($picked)) }} for {{ $customer['name'] ?? '' }}</small><br><strong style="font-size: 1.15rem">Who takes them?</strong></span>
            </header>
            <label style="display: flex; flex-direction: column; gap: .3rem"><small style="color: #9fb2c2">Picked up by</small>
                <input type="text" wire:model.blur="pickedBy" maxlength="120" placeholder="Full name" style="padding: .8rem .9rem; border-radius: .9rem; border: 0; color: #0e2433; background: #fff; font-weight: 600">
                @error('pickedBy')<small style="color: #ff8a7a">{{ $message }}</small>@enderror</label>
            <div style="display: grid; grid-template-columns: repeat(3, 1fr); gap: .4rem">
                @foreach ($relations as $r)
                    <button type="button" wire:click="$set('relationship', '{{ $r }}')" style="padding: .65rem .3rem; border-radius: 999px; font-weight: 800; {{ $relationship === $r ? 'background: #f6be00; color: #0e2433' : 'background: rgb(255 255 255 / .07); color: #eef3f6' }}">{{ $r }}</button>
                @endforeach
            </div>
            <div style="display: grid; grid-template-columns: 1.5fr 1fr; gap: .5rem">
                <label style="display: flex; flex-direction: column; gap: .3rem"><small style="color: #9fb2c2">ID type</small>
                    <select wire:model="idType" style="padding: .75rem; border-radius: .9rem; color: #0e2433; background: #fff; font-weight: 600"><option value="">Choose…</option>@foreach ($idTypes as $t)<option value="{{ $t }}">{{ $t }}</option>@endforeach</select>
                    @error('idType')<small style="color: #ff8a7a">{{ $message }}</small>@enderror</label>
                <label style="display: flex; flex-direction: column; gap: .3rem"><small style="color: #9fb2c2">Last 4 of ID</small>
                    <input type="text" wire:model.blur="idLast4" maxlength="4" autocapitalize="characters" style="padding: .75rem; border-radius: .9rem; border: 0; color: #0e2433; background: #fff; letter-spacing: .3em; font-weight: 700">
                    @error('idLast4')<small style="color: #ff8a7a">{{ $message }}</small>@enderror</label>
            </div>
            <div style="display: grid; grid-template-columns: 1fr 1fr; gap: .5rem">
                @foreach (['idShot' => ['Photo of the ID', $idPhoto, 'addIdShot'], 'personShot' => ['Person with the boxes', $personPhoto, 'addPersonShot']] as $prop => [$label, $have, $method])
                    <div wire:key="pk-{{ $prop }}" x-data="{ busy: false,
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
                        <button type="button" x-on:click="take()" x-bind:disabled="busy" style="width: 100%; height: 6.5rem; border-radius: 1rem; display: flex; flex-direction: column; align-items: center; justify-content: center; gap: .25rem; font-weight: 800; font-size: .85rem;
                                {{ $have ? 'background: linear-gradient(135deg, #334155, #0f172a); color: #6ee7a8' : 'border: 2px dashed #3b5468; color: #9fb2c2' }}">
                            <span x-show="! busy" style="font-size: 1.5rem">{{ $have ? '✓' : '📷' }}</span><span x-show="! busy">{{ $label }}{{ $have ? ' · again' : '' }}</span><span x-show="busy" x-cloak>Uploading…</span></button>
                    </div>
                @endforeach
            </div>
            <small style="color: #9fb2c2; margin-top: -.4rem">Big camera, the same as Unload</small>
            @foreach (['idPhoto', 'personPhoto', 'idShot', 'personShot'] as $f)@error($f)<small style="color: #ff8a7a">{{ $message }}</small>@enderror @endforeach
            <div wire:ignore wire:key="pk-sign" x-data="dsSignPad(false)" style="background: #fff; border-radius: 1rem; position: relative; color: #0e2433">
                <canvas x-ref="pad" aria-label="Sign here with your finger" style="width: 100%; height: 150px; display: block; touch-action: none"></canvas>
                <span x-show="empty" style="position: absolute; inset: 0; display: flex; align-items: center; justify-content: center; color: #94a3b8; pointer-events: none">✍ Sign here with your finger</span>
                <div style="display: flex; justify-content: space-between; padding: .3rem .7rem .5rem; font-size: .8rem"><button type="button" x-on:click="clear()">Clear</button><span x-show="! empty" x-cloak>✓ Signed</span></div>
            </div>
            @error('signature')<small style="color: #ff8a7a">{{ $message }}</small>@enderror
            @if ($msg && ($msg['tone'] ?? '') === 'bad')<small style="color: #ff8a7a">{{ $msg['text'] }}</small>@endif
            <button type="button" class="ds-sa__primary" style="margin-top: auto" wire:click="release" wire:loading.attr="disabled" wire:target="release,idShot,personShot">Release {{ count($picked) }} {{ Str::plural('box', count($picked)) }}{{ trim($pickedBy) !== '' ? ' to '.$pickedBy : '' }}</button>
        </section>
    @endif

    {{-- ============================== done ============================== --}}
    @if ($screen === 'done' && $done)
        <section class="ds-sa__screen ds-sa__scan" wire:key="pk-done" style="{{ $dark }}">
            <small style="color: #9fb2c2">🙋 Customer pickup · {{ $placeName }}</small>
            <div style="flex: 1; display: flex; flex-direction: column; align-items: center; justify-content: center; gap: .8rem; text-align: center">
                <div style="width: 6rem; height: 6rem; border-radius: 50%; background: #16a34a; display: grid; place-items: center; font-size: 3rem; color: #fff">✓</div>
                <strong style="font-size: 1.45rem">{{ $done['n'] }} {{ Str::plural('box', $done['n']) }} released</strong>
                <small style="color: #9fb2c2">to {{ $done['by'] }} ({{ $done['rel'] }}) for {{ $done['name'] }}</small>
            </div>
            <div style="{{ $glass }}; background: rgb(22 163 74 / .2)"><span style="color: #6ee7a8">✓ Delivered · picked up at {{ $placeName }}</span><br><small style="color: #9fb2c2">Status · Box history · Activity · the office prints the receipt</small></div>
            @if ($done['left'])
                <div style="{{ $glass }}; background: rgb(234 179 8 / .16)"><span style="color: #fcd34d">⏳ {{ count($done['left']) }} {{ Str::plural('box', count($done['left'])) }} {{ count($done['left']) === 1 ? 'stays' : 'stay' }} For pickup</span><br><small style="color: #9fb2c2">{{ implode(' · ', $done['left']) }}</small></div>
            @endif
            <button type="button" class="ds-sa__primary" wire:click="nextCustomer">▣ Next customer</button>
        </section>
    @endif
</div>
</x-filament-panels::page>
