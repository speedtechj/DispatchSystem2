#!/usr/bin/env bash
#
# Dispatch System — Part 145+146: Map app Change, Scan Home 3D tiles
# Only the files changed in this step; the rest of your project is left as it is.
#
#   cd /var/www/vhosts/icargoxpress.net/wmsv2.icargoxpress.net   (or your project folder)
#   bash part145-146-map-tiles.sh

set -euo pipefail
[ -f artisan ] || { echo "Run this from inside your DispatchSystem project folder (the one with 'artisan')."; exit 1; }

STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP="../DispatchSystem-backup-$STAMP.tar.gz"
echo "▶ Backing up the project to $BACKUP"
tar -czf "$BACKUP" --exclude=vendor --exclude=node_modules --exclude=storage/logs .

echo "▶ Writing 6 files"

# ---------------------------------------------------------------- resources/views/filament/delivery/pages/driver-app.blade.php
mkdir -p 'resources/views/filament/delivery/pages'
cat > 'resources/views/filament/delivery/pages/driver-app.blade.php' <<'DISPATCH_FILE_END_0'
@php
    $ring = fn (int $done, int $total, int $len = 289) => $len - ($total > 0 ? round($len * min($done, $total) / $total) : 0);
    $p = $progress ?? ['total' => 0, 'delivered' => 0, 'notDelivered' => 0, 'left' => 0];
    $user = auth()->user();
    $initials = mb_strtoupper(mb_substr($user?->first_name ?? '', 0, 1).mb_substr($user?->last_name ?? '', 0, 1)) ?: '·';
    $photoJs = "{ busy: false, failed: false, pct: 0,
        view(i, urls) { window.dsPhotoViewer && window.dsPhotoViewer.open(urls, i, { onDelete: (k) => \$wire.removePhoto(k), onRetake: (k) => \$wire.removePhoto(k).then(() => this.take()) }) },
        async take() {
            this.failed = false;
            if (window.dsTakePhoto) { /* Part 73 (board 110): the same big camera and sharpness check as Unload */
                if (this.busy) return;
                const f = await window.dsTakePhoto({ title: ".\Illuminate\Support\Js::from('Photo'.(isset($box) && $box ? ' · '.$box->invoice : '')).", note: 'The house, the box at the door, the receiver', auto: ".(int) \App\Models\AppSetting::get('photos.auto_use', 3).", blurLimit: ".(int) \App\Models\AppSetting::get('photos.blur_limit', 60)." });
                if (f) this.send({ target: { files: [f] } });
                return;
            }
            window.dispatchEvent(new CustomEvent('ds-scanner', { detail: { release: true } })); this.\$refs.file.value = ''; this.\$refs.file.click() },
        async when(file) { /* Part 86: when the photo was taken (EXIF), else null */
            try {
                const b = new DataView(await file.slice(0, 131072).arrayBuffer());
                if (b.getUint16(0) !== 0xFFD8) return null;
                let o = 2;
                while (o < b.byteLength - 4) {
                    const m = b.getUint16(o), len = b.getUint16(o + 2);
                    if (m === 0xFFE1 && b.getUint32(o + 4) === 0x45786966) {
                        const t = o + 10, le = b.getUint16(t) === 0x4949;
                        const u16 = (p) => b.getUint16(t + p, le), u32 = (p) => b.getUint32(t + p, le);
                        const ifd = (p) => { const n = u16(p), out = {}; for (let i = 0; i < n; i++) { const e = p + 2 + i * 12; out[u16(e)] = e; } return out; };
                        const str = (e) => { const c = u32(e + 4), p = u32(e + 8); let x = ''; for (let i = 0; i < c - 1; i++) x += String.fromCharCode(b.getUint8(t + p + i)); return x; };
                        const ifd0 = ifd(u32(4)); let x = null;
                        if (ifd0[0x8769]) { const ex = ifd(u32(ifd0[0x8769] + 8)); if (ex[0x9003]) x = str(ex[0x9003]); }
                        if (! x && ifd0[0x0132]) x = str(ifd0[0x0132]);
                        const d = x && x.match(/(\d{4}):(\d\d):(\d\d) (\d\d):(\d\d)/);
                        return d ? new Date(+d[1], d[2] - 1, +d[3], +d[4], +d[5]).getTime() : null;
                    }
                    if ((m & 0xFF00) !== 0xFF00) break;
                    o += 2 + len;
                }
            } catch (e) { /* no time in the photo */ }
            return null;
        },
        async pick(e) { /* Part 86: photos from the gallery, only while the office allows it */
            const files = [...e.target.files]; if (! files.length) return;
            this.failed = false;
            for (const file of files) {
                this.busy = true; this.pct = 0;
                const taken = (await this.when(file)) || file.lastModified || null;
                const out = window.dsShrinkPhoto ? await window.dsShrinkPhoto(file) : file;
                await new Promise(done => \$wire.upload('upload', out, () => \$wire.saveGalleryPhoto(taken).then(done), () => { this.failed = true; done() }, (ev) => { this.pct = ev.detail.progress }));
            }
            this.busy = false; e.target.value = '';
        },
        async send(e) {
            const files = [...e.target.files]; if (! files.length) return;
            for (const file of files) {
                this.busy = true; this.pct = 0; let out = file;
                out = window.dsShrinkPhoto ? await window.dsShrinkPhoto(file) : file;
                await new Promise(done => \$wire.upload('upload', out, () => \$wire.savePhoto().then(done), () => { this.failed = true; done() }, (ev) => { this.pct = ev.detail.progress }));
            }
            this.busy = false;
        } }";
@endphp
<x-filament-panels::page>
<div class="ds-sa ds-dr" x-data x-on:driver-app-buzz.window="if (navigator.vibrate) navigator.vibrate($event.detail.ok ? 60 : [80, 60, 80])">
    {{-- Part 88: the phone remembers who signs in here (and the last email or mobile), for after Sign out --}}
    <span class="hidden" wire:ignore x-init="try { @if ($pinToken) localStorage.setItem('ds_pin_user', @js($pinToken)); @else localStorage.removeItem('ds_pin_user'); @endif @if ($pinWho !== '') localStorage.setItem('ds_who', @js($pinWho)); @endif } catch (e) {}"></span>

    {{-- Signal bar: drawn by driver-offline.js (shows "No signal", "waiting to send", "needs attention"). --}}
    <div id="ds-net" class="dso-net" wire:ignore aria-live="polite"></div>

    {{-- Truck tracking: location during trips, after the driver agrees once. --}}
    @include('filament.delivery.partials.tracking', ['tracking' => $tracking])

    {{-- ============================== today ============================== --}}
    @if ($screen === 'home')
        <section class="ds-sa__screen" wire:key="home">
            <header class="ds-sa__hello">
                <span>
                    <small>{{ $trip ? 'Trip '.$trip->trip_number.($trip->truck?->plate_no ? ' · Truck '.$trip->truck->plate_no : '') : now()->format('l, F j') }}</small>
                    <strong>{{ $greeting }}, {{ $user?->first_name }}</strong>
                </span>
                @if ($chat)
                    @include('filament.chat.bubble', ['url' => \App\Filament\Delivery\Pages\Chat::getUrl(), 'n' => $chat['unread']])
                @endif
                @include('filament.voice.mute')
                <button type="button" class="ds-sa__help" x-on:click="$dispatch('open-help')" aria-label="Help">?</button>
                @include('filament.partials.app-me', ['initials' => $initials, 'name' => trim(($user?->first_name ?? '').' '.($user?->last_name ?? '')), 'place' => $trip ? 'Trip '.$trip->trip_number : 'Driver app', 'avatarClass' => 'is-green', 'pinUrl' => $pinUrl])
            </header>

            {{-- Part 86 (board 122): the office turned on gallery photos for this trip --}}
            @if ($galleryTrip)
                <div class="ds-dr__galbar" role="status"><b>Office allowed gallery photos until {{ $galleryTrip->until->format('g:i A') }}</b><small>{{ \App\Support\Deliveries\GalleryPhotos::line($galleryTrip) }}</small></div>
            @endif

            {{-- Part 54: an announcement not yet read: a strip at the top of the Driver app (opens Chats) --}}
            @if ($chat && ($ann = \App\Support\Chat\Announcements::forUser($user)->first(fn ($x) => ! $x->read_at || ($x->need_ack && ! $x->acked_at))))
                <a href="{{ \App\Filament\Delivery\Pages\Chat::getUrl() }}" class="ds-cht__ann ds-dr__annbar"><span><b>📢 ANUNSYO · {{ $ann->user?->first_name }}</b><small>Buksan ›</small></span><p>{{ \Illuminate\Support\Str::limit($ann->body, 110) }}</p></a>
            @endif

            @if ($seaCard)
                {{-- board 62: one trip for the truck, with every hub it carries --}}
                <div class="ds-sea">
                    <small>{{ $seaCard['code'] }} · {{ count($seaCard['hubs']) }} {{ \Illuminate\Support\Str::plural('trip', count($seaCard['hubs'])) }} · {{ $seaCard['total'] }} boxes</small>
                    <b>To {{ $seaCard['to'] }}</b>
                    <span class="ds-sea__hubs">@foreach ($seaCard['hubs'] as $h)<i>{{ $h['name'] }} {{ $h['n'] }}</i>@endforeach</span>
                    <a href="{{ \App\Filament\Delivery\Pages\AtPort::getUrl() }}" class="ds-sa__primary ds-sea__btn">{{ $seaCard['counted'] !== null ? 'Counted '.$seaCard['counted'].' · change' : ($seaCard['lcl'] ? 'Arrived at the forwarder' : 'Arrived at port') }}</a>
                    <small>{{ $seaCard['lcl'] ? 'Then: count the boxes, photo of the forwarder receipt and waybill.' : 'Then: count the boxes, photo of the port receipt.' }}</small>
                </div>
            @endif
            @if ($roro)
                {{-- board 62: our truck rides the ship and drops at each hub --}}
                <div class="ds-fd__home ds-roro">
                    <span aria-hidden="true">⛴️</span>
                    <span><b>RoRo · {{ $roro['code'] }}</b><small>{{ $roro['now'] }}</small></span>
                </div>
                @if ($roro['next'])
                    <button type="button" class="ds-sa__primary ds-roro__btn" wire:click="roroStep('{{ $roro['next'][0] }}')" wire:confirm="{{ $roro['next'][1] }}?">{{ $roro['next'][1] }}</button>
                @endif
            @endif
            @if (\App\Support\Fuel\Fuel::ready())
                <a href="{{ \App\Filament\Delivery\Pages\Fuel::getUrl() }}" class="ds-fd__home"><span aria-hidden="true">⛽</span><span><b>Add fuel</b><small>Photo of the receipt and the odometer</small></span><span class="ds-sa__chev">›</span></a>
            @endif

            @if (! $trip && $closedTrip)
                <div class="ds-ts ds-ts--closed">
                    <small>Trip {{ $closedTrip->trip_number }} done · truck released</small>
                    <strong>{{ $closedDelivered ? 'All '.$closedDelivered.' boxes delivered' : 'Trip closed' }}</strong>
                    <span>Every box is delivered or returned. Thank you! Your next trip shows here when the office makes it.</span>
                </div>
            @elseif (! $trip)
                <div class="ds-sa__empty">
                    <span class="ds-sa__empty-icon">@include('filament.scan.icon', ['name' => 'truck'])</span>
                    <strong>You're not on a trip right now</strong>
                    <p>When the office puts you on a truck, today's boxes show up here. Pull down or reopen the app to refresh.</p>
                </div>
            @else
                @if ($stageCard)
                        <div class="ds-ts ds-ts--{{ $stage }}">
                            <small>{{ $stageCard[0] }}</small>
                            <strong>Trip {{ $trip->trip_number }}</strong>
                            <span>{{ $stageCard[1] }}</span>
                            @if ($canTake)
                                @if (\App\Support\Trips\Odometer::ready())
                                    {{-- Part 96 (board 128b): the odometer first (optional: Skip) --}}
                                    @include('filament.delivery.partials.odometer-sheet', ['kind' => 'start', 'trip' => $trip, 'label' => 'I take the trip · '.$p['total'].' boxes', 'call' => 'takeTrip', 'hint' => 'Before you leave: the number on the odometer, and a photo of it.'])
                                @else
                                    <button type="button" class="ds-sa__primary" wire:click="takeTrip" wire:confirm="Take trip {{ $trip->trip_number }} with {{ $p['total'] }} boxes?">I take the trip · {{ $p['total'] }} boxes</button>
                                @endif
                            @endif
                        </div>
                @endif
                @if ($nextTrip)
                    <div class="ds-ts ds-ts--next">
                        <small>Next trip waiting for this truck</small>
                        <strong>Trip {{ $nextTrip->trip_number }}</strong>
                        <span>It shows here as soon as trip {{ $trip->trip_number }} is closed.</span>
                    </div>
                @endif
                @if ($finished)
                    <div class="ds-dr__celebrate">
                        <span class="ds-sa__ring is-big"><svg viewBox="0 0 110 110"><circle cx="55" cy="55" r="48" class="is-track"/><circle cx="55" cy="55" r="48" class="is-fill is-ok" style="stroke-dasharray: 302; stroke-dashoffset: 0"/></svg><span><i><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.6" stroke-linecap="round" stroke-linejoin="round"><path d="m5 12.5 4.5 4.5L19 7.5"/></svg></i></span></span>
                        <strong>All {{ $p['total'] }} boxes delivered</strong>
                        <p>Great work. The office can see every delivery and photo.</p>
                    </div>
                @else
                    <div class="ds-sa__today">
                        <span class="ds-sa__ring is-mid">
                            <svg viewBox="0 0 110 110"><circle cx="55" cy="55" r="46" class="is-track"/><circle cx="55" cy="55" r="46" class="is-fill is-green" style="stroke-dashoffset: {{ $ring($p['delivered'], $p['total']) }}"/></svg>
                            <span><strong>{{ $p['delivered'] }}</strong><small>of {{ $p['total'] }} delivered</small></span>
                        </span>
                        <dl>
                            <dt>Delivered</dt><dd class="is-ok">{{ $p['delivered'] }}</dd>
                            <dt>Still on the truck</dt><dd>{{ $p['left'] }} left</dd>
                            <dt>Not delivered</dt><dd class="is-warn">{{ $p['notDelivered'] }}</dd>
                        </dl>
                    </div>

                    <button type="button" class="ds-sa__primary ds-dr__scanbtn" wire:click="go('scan')" x-on:click="window.dsWarmCamera && window.dsWarmCamera()">
                        <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round"><path d="M4 8V5a1 1 0 0 1 1-1h3M16 4h3a1 1 0 0 1 1 1v3M20 16v3a1 1 0 0 1-1 1h-3M8 20H5a1 1 0 0 1-1-1v-3M7 12h10"/></svg>
                        Scan a box to deliver
                    </button>
                    @if ($stage === 'road' && $seaBack)
                        {{-- Part 100 (board 136): sea trip: the truck comes back, the boxes go on with the ship --}}
                        <div style="padding: .85rem 1rem; border-radius: 1.1rem; background: rgb(31 138 91 / .18); font-size: .92rem; line-height: 1.5">⛴️ {{ $seaBack }}: the boxes go on with the ship. You don’t deliver or scan them back.</div>
                        @if (\App\Support\Trips\Odometer::ready())
                            @include('filament.delivery.partials.odometer-sheet', ['kind' => 'end', 'trip' => $trip, 'label' => 'Back from the port', 'call' => 'backAtHub', 'hint' => 'Trip '.$trip->trip_number.' closes and the truck is free for the next trip. The boxes stay on sea shipment '.$seaBack.'.'])
                        @else
                            <button type="button" class="ds-sa__primary" wire:click="backAtHub" wire:confirm="Back from the port? Trip {{ $trip->trip_number }} closes and the truck is free. The boxes stay on sea shipment {{ $seaBack }}.">Back from the port</button>
                        @endif
                    @elseif ($stage === 'road')
                        @if (\App\Support\Trips\Odometer::ready())
                            {{-- Part 96 (board 128b): the odometer at the end (optional: Skip) --}}
                            @include('filament.delivery.partials.odometer-sheet', ['kind' => 'end', 'trip' => $trip, 'label' => 'Back at the hub', 'call' => 'backAtHub', 'secondary' => true, 'hint' => 'Back at the hub: the number on the odometer, and a photo. Boxes not delivered ('.$p['left'].') are given to the hub and scanned back.'])
                        @else
                            <button type="button" class="ds-sa__secondary" wire:click="backAtHub" wire:confirm="Back at the hub? Boxes not delivered ({{ $p['left'] }}) are given to the hub and scanned back.">Back at the hub</button>
                        @endif
                    @endif
                @endif

                @if ($priority->isNotEmpty())
                    <p class="ds-sa__label">Priority boxes</p>
                    <div class="ds-sa__list">
                        @foreach ($priority as $b)
                            <button type="button" class="ds-sa__row" wire:click="scan(@js($b['invoice']))"><span class="ds-sa__rowtext"><strong>{{ $b['invoice'] }} · {{ $b['name'] }}</strong><small>{{ $b['address'] }}</small></span><span class="ds-sa__chev">›</span></button>
                        @endforeach
                    </div>
                @endif

                @if ($problems->isNotEmpty())
                    <p class="ds-sa__label">Check before handing over</p>
                    <div class="ds-sa__list is-warn">
                        @foreach ($problems as $b)
                            <button type="button" class="ds-sa__row" wire:click="scan(@js($b['invoice']))"><span class="ds-sa__rowtext"><strong>{{ $b['invoice'] }} · {{ $b['issue'] }}</strong><small>{{ $b['name'] }}{{ $b['remarks'] ? ' · '.$b['remarks'] : '' }}</small></span><span class="ds-sa__chev">›</span></button>
                        @endforeach
                    </div>
                @endif

                @if ($stops->isNotEmpty())
                    @include('filament.delivery.partials.stops', ['stops' => $stops])
                @elseif ($areas->isNotEmpty())
                    <div class="ds-dr__labelrow"><p class="ds-sa__label">Where to go next</p><button type="button" wire:click="go('list')">All boxes ›</button></div>
                    <div class="ds-sa__list">
                        @foreach ($areas->take(6) as $a)
                            <button type="button" class="ds-sa__row" wire:click="area(@js($a['barangay'] ?: $a['city']))">
                                <span class="ds-sa__rowtext"><strong>{{ $a['barangay'] ? $a['barangay'].', ' : '' }}{{ $a['city'] }}</strong><small>{{ $a['boxes'] }} {{ str('box')->plural($a['boxes']) }} · {{ $a['stops']->count() }} {{ str('stop')->plural($a['stops']->count()) }}</small></span>
                                <span class="ds-sa__chev">›</span>
                            </button>
                        @endforeach
                    </div>
                @endif

                @if ($delivered->isNotEmpty())
                    <p class="ds-sa__label">Delivered today</p>
                    <div class="ds-sa__list">
                        @foreach ($delivered as $d)
                            <div class="ds-sa__row ds-dr__done">
                                @if ($d['photo'])<img src="{{ $d['photo'] }}" alt="" class="ds-dr__thumb">@endif
                                <span class="ds-sa__rowtext"><strong>{{ $d['invoice'] }} · {{ $d['name'] }}</strong><small>{{ $d['time'] }}</small></span>
                                @if ($d['undoMinutesLeft'])
                                    <button type="button" class="ds-dr__undo" wire:click="mountAction('undoDelivery', { tripinvoice: {{ $d['id'] }} })">Undo · {{ $d['undoMinutesLeft'] }} min left</button>
                                @else
                                    <span class="ds-dr__office">Office only</span>
                                @endif
                            </div>
                        @endforeach
                    </div>
                @endif

                @if ($crew->isNotEmpty())
                    <div class="ds-dr__crew">
                        @foreach ($crew as $c)
                            <span><i>{{ mb_strtoupper(mb_substr($c['name'], 0, 2)) }}</i>With {{ $c['name'] }}{{ $c['role'] ? ' ('.strtolower($c['role']).')' : '' }}</span>
                        @endforeach
                    </div>
                @endif
            @endif

            <footer class="ds-sa__foot">
                <span class="ds-sa__online"><i></i>Online · every delivery is saved</span>
                <span class="ds-sa__footlinks">
                    <button type="button" class="ds-pwa-install" onclick="window.dsInstallApp && window.dsInstallApp()">Install app</button>
                    {{-- Part 145: the map app saved on this phone, and Change (Navigate asks again: Waze, Google Maps, Apple Maps) --}}
                    <button type="button" x-data="{ app: (() => { try { return localStorage.getItem('ds.navApp') } catch (e) { return null } })(), names: { waze: 'Waze', google: 'Google Maps', apple: 'Apple Maps' } }"
                        x-on:ds-nav-saved.window="app = $event.detail"
                        x-on:click="if (app) { try { localStorage.removeItem('ds.navApp') } catch (e) {} app = null; window.dispatchEvent(new CustomEvent('ds-nav-forget')) }"
                        x-text="app ? 'Map app: ' + (names[app] || app) + ' · Change' : 'Map app: ask each time'"
                        x-bind:style="app ? '' : 'opacity: .6; cursor: default'">Map app</button>
                    <form method="POST" action="{{ filament()->getLogoutUrl() }}">@csrf<button type="submit">Sign out</button></form>
                </span>
            </footer>
            {{-- Part 87 (board 123 · P1b): after signing in with email + password, ask once (not forced) --}}
            @if ($pinOffer)
                <div class="ds-sa__sheet" wire:key="pin-offer">
                    <span class="ds-sa__grab"></span>
                    <span class="ds-dr__sheethead"><strong>🔢 Sign in faster next time?</strong><span>Set a 6-digit PIN. Next time on this phone you only type your PIN, no email or password.</span></span>
                    <a href="{{ $pinUrl }}" class="ds-sa__primary">Set a PIN</a>
                    <button type="button" class="ds-sa__secondary" wire:click="pinLater">Not now</button>
                    <small class="ds-pin__hint">You can also set it later: menu › Use a PIN</small>
                </div>
            @endif
        </section>
    @endif

    {{-- ============================== boxes ============================== --}}
    @if ($screen === 'list')
        <section class="ds-sa__screen" wire:key="list">
            <div class="ds-dr__listhead">
                <button type="button" class="ds-sa__back" wire:click="go('home')" aria-label="Back">‹</button>
                <strong>Boxes</strong>
                <button type="button" class="ds-dr__scanmini" wire:click="go('scan')" x-on:click="window.dsWarmCamera && window.dsWarmCamera()" aria-label="Scan a box"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round"><path d="M4 8V5a1 1 0 0 1 1-1h3M16 4h3a1 1 0 0 1 1 1v3M20 16v3a1 1 0 0 1-1 1h-3M8 20H5a1 1 0 0 1-1-1v-3M7 12h10"/></svg></button>
            </div>
            <label class="ds-dr__search"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round"><circle cx="11" cy="11" r="7"/><path d="m20 20-3.5-3.5"/></svg>
                <input type="search" wire:model.live.debounce.350ms="search" placeholder="Name, box number or barangay" aria-label="Search boxes">
            </label>
            @php($tabs = ['todo' => 'To deliver', 'delivered' => 'Delivered', 'missed' => 'Not delivered'])
            @php($ti = array_search($tab, array_keys($tabs), true) ?: 0)
            <div class="ds-sa__seg is-3">
                <span class="ds-sa__segthumb is-light" style="left: calc(4px + {{ $ti }} * (100% - 8px) / 3)"></span>
                @foreach ($tabs as $k => $l)
                    <button type="button" wire:click="setTab('{{ $k }}')" @class(['is-on' => $tab === $k])>{{ $l }} · {{ $counts[$k] ?? 0 }}</button>
                @endforeach
            </div>
            <div class="ds-dr__rows">
                @forelse ($rows as $r)
                    @php($inv = $r->invdata)
                    <div class="ds-dr__card" wire:key="r-{{ $r->id }}">
                        <button type="button" class="ds-dr__cardmain" @if (! $r->is_delivered) wire:click="openBox({{ $r->id }})" @endif>
                            <span class="ds-dr__cardtop"><strong>{{ $r->invoice }}</strong>
                                @if ($r->is_delivered)
                                    <em class="is-ok">{{ ($r->delivered_at ?? $r->updated_at)?->format('g:i A') }}</em>
                                @elseif ($r->latestDeliveryAttempt && $r->latestDeliveryAttempt->tripinvoice_id === $r->id)
                                    <em class="is-warn">{{ $r->latestDeliveryAttempt->reason->getLabel() }}</em>
                                @elseif ($r->delivery_attempts_count > 0)
                                    @php($n = $r->delivery_attempts_count + 1)
                                    <em class="is-try">{{ $n === 2 ? '2nd' : ($n === 3 ? '3rd' : $n.'th') }} try{{ $n >= \App\Support\Deliveries\NextTry::MAX_TRIES ? ' · last' : '' }}</em>
                                @else
                                    <em>To deliver</em>
                                @endif
                            </span>
                            <span class="ds-dr__name">{{ \Illuminate\Support\Str::title($inv?->receiver_name) }}</span>
                            <small>{{ collect([$inv?->receiver_address, $inv?->receiver_barangay, $inv?->receiver_city])->filter()->map(fn ($x) => \Illuminate\Support\Str::title($x))->join(', ') }}</small>
                        </button>
                        @if ($chat)
                            <a class="ds-dr__chat" href="{{ \App\Filament\Delivery\Pages\Chat::getUrl(['stop' => $r->id]) }}" aria-label="Chat tungkol sa {{ $r->invoice }}">💬@if ($chat['stops'][$r->id] ?? 0)<em>{{ $chat['stops'][$r->id] }}</em>@endif</a>
                        @endif
                        @if ($inv?->receiver_mobile_no)
                            <a class="ds-dr__call" href="tel:{{ preg_replace('/[^0-9+]/', '', $inv->receiver_mobile_no) }}" aria-label="Call {{ $inv->receiver_name }}"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M5 4h4l2 5-2.5 1.5a11 11 0 0 0 5 5L15 13l5 2v4a2 2 0 0 1-2 2A16 16 0 0 1 3 6a2 2 0 0 1 2-2"/></svg></a>
                        @endif
                    </div>
                @empty
                    <div class="ds-sa__note">{{ $search !== '' ? 'No boxes match “'.$search.'”.' : 'Nothing here.' }}</div>
                @endforelse
            </div>
        </section>
    @endif

    {{-- ============================== scan ============================== --}}
    @if ($screen === 'scan')
        <section class="ds-sa__screen ds-sa__scan" wire:key="scan">
            <div class="ds-sa__cam" wire:ignore
                 x-data="barcodeScanner(@js(\App\Support\ScanModes::scanner('scan', 3000)))">
                <video x-ref="video" playsinline muted autoplay></video>
                <div class="ds-sa__frame" x-bind:class="{ 'is-hit': flash }"><i></i><i></i><i></i><i></i><span x-show="scanning" class="ds-sa__sweep"></span></div>
                <p class="ds-sa__camtext" x-show="loading" x-cloak>Starting camera…</p>
                <p class="ds-sa__camtext is-error" x-show="error" x-text="error" x-cloak></p>
                <p class="ds-sa__camtext is-hint" x-show="hint && ! error" x-text="hint" x-cloak></p>
                @include('filament.scan.cam-extras')
                <div class="ds-sa__controls">
                    <label class="ds-sa__type">
                        <input type="text" x-model="manualCode" x-on:keydown.enter.prevent="submitManual()" placeholder="Type a box number" autocomplete="off" autocapitalize="characters" spellcheck="false" enterkeyhint="go" aria-label="Box number">
                        <button type="button" x-on:click="submitManual()" aria-label="Find">→</button>
                    </label>
                    <div class="ds-sa__buttons">
                        <button type="button" class="ds-sa__round" x-show="torchSupported && scanning" x-on:click="toggleTorch()" x-bind:class="{ 'is-on': torchOn }" aria-label="Flashlight" x-cloak><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M9 2h6l-1 6h-4zM10 8h4v12a2 2 0 0 1-4 0z"/></svg></button>
                        <button type="button" class="ds-sa__shutter" x-on:click="toggle()" x-bind:aria-label="scanning ? 'Stop camera' : 'Start camera'"><span x-bind:class="{ 'is-live': scanning }"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round"><path d="M4 8V5a1 1 0 0 1 1-1h3M16 4h3a1 1 0 0 1 1 1v3M20 16v3a1 1 0 0 1-1 1h-3M8 20H5a1 1 0 0 1-1-1v-3M7 12h10"/></svg></span></button>
                        <button type="button" class="ds-sa__round" x-show="scanning && cameras.length > 1" x-on:click.stop="listCameras(true).then(() => camList = ! camList)" x-bind:class="{ 'is-on': camList }" aria-label="Switch camera" x-cloak><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M4 8h3l2-3h6l2 3h3v11H4z"/><path d="M9.5 12.5a2.6 2.6 0 0 1 4.6-1.4M14.5 14a2.6 2.6 0 0 1-4.6 1.4"/><path d="m14.4 9.6-.1 1.7-1.6-.2M9.6 16.4l.1-1.7 1.6.2"/></svg></button>
                        <button type="button" class="ds-sa__round is-text" wire:click="go('list')" aria-label="Boxes"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round"><path d="M8 6h12M8 12h12M8 18h12M4 6h.01M4 12h.01M4 18h.01"/></svg></button>
                    </div>
                </div>
            </div>

            <header class="ds-sa__bar">
                <button type="button" class="ds-sa__back" wire:click="go('home')" aria-label="Back">‹</button>
                <span class="ds-sa__bartext"><small>Deliver</small><strong>{{ $trip ? 'Trip '.$trip->trip_number : 'No trip' }}</strong></span>
                <span class="ds-sa__ring is-tiny"><svg viewBox="0 0 110 110"><circle cx="55" cy="55" r="46" class="is-track"/><circle cx="55" cy="55" r="46" class="is-fill is-green" style="stroke-dashoffset: {{ $ring($p['delivered'], $p['total']) }}"/></svg></span>
                <span class="ds-sa__count"><strong>{{ $p['delivered'] }}</strong><small>of {{ $p['total'] }}</small></span>
            </header>

            <span class="hidden" wire:key="pz-{{ $sheet ?? 'none' }}-{{ $boxId ?? 0 }}" x-init="$dispatch('ds-scanner', { paused: @js((bool) $sheet) })"></span>

            @if ($just)
                <div class="ds-dr__toast" wire:key="toast-{{ $just->id }}" x-data="{ left: {{ $justLink ? 60 : 15 }} }" x-init="const t = setInterval(() => { left--; if (left <= 0) { clearInterval(t); $wire.set('justDelivered', null) } }, 1000)">
                    <span class="ds-sa__mark is-ok"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="3" stroke-linecap="round" stroke-linejoin="round"><path d="m5 12.5 4.5 4.5L19 7.5"/></svg></span>
                    <span><strong>{{ $just->invoice }} delivered</strong><small>{{ $justPhotos }} {{ str('photo')->plural($justPhotos) }} saved · undo for <span x-text="left"></span> s</small>@if ($justLink)<a class="ds-dr__receiptlink" href="{{ $justLink }}" target="_blank" rel="noopener">📄 Show the receipt to the receiver</a>@endif</span>
                    <button type="button" wire:click="undoJust"><svg viewBox="0 0 40 40"><circle cx="20" cy="20" r="18" class="is-track"/><circle cx="20" cy="20" r="18" class="is-fill"/></svg>Undo</button>
                </div>
            @endif

            @if ($sheet === 'found' && $box)
                @php($inv = $box->invdata)
                @php($addr = collect([$inv?->receiver_address, $inv?->receiver_barangay, $inv?->receiver_city, $inv?->receiver_province])->filter()->map(fn ($x) => \Illuminate\Support\Str::title($x))->join(', '))
                <div class="ds-sa__sheet" wire:key="found-{{ $box->id }}">
                    <span class="ds-sa__grab"></span>
                    <div class="ds-dr__tags"><span class="ds-dr__ontruck">On your truck</span><strong>{{ $box->invoice }}</strong>@if ($inv?->boxtype)<em>{{ $inv->boxtype }}</em>@endif</div>
                    <div class="ds-dr__receiver"><strong>{{ \Illuminate\Support\Str::title($inv?->receiver_name) }}</strong><span>{{ $addr }}</span></div>
                    <div class="ds-dr__two">
                        @if ($inv?->receiver_mobile_no)
                            <a href="tel:{{ preg_replace('/[^0-9+]/', '', $inv->receiver_mobile_no) }}"><svg viewBox="0 0 24 24" fill="none" stroke="#34c38f" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M5 4h4l2 5-2.5 1.5a11 11 0 0 0 5 5L15 13l5 2v4a2 2 0 0 1-2 2A16 16 0 0 1 3 6a2 2 0 0 1 2-2"/></svg>Call</a>
                        @endif
                        <a href="https://www.google.com/maps/search/?api=1&query={{ urlencode($addr.', Philippines') }}" target="_blank" rel="noopener"><svg viewBox="0 0 24 24" fill="none" stroke="#5aa8ff" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="m3 11 18-8-8 18-2-8z"/></svg>Directions</a>
                    </div>
                    <span class="ds-dr__meta">From {{ \Illuminate\Support\Str::title($inv?->sender_name) ?: 'sender' }}@if ($household && $household['count'] > 1) · {{ $household['count'] }} boxes for this house, {{ $household['delivered'] }} delivered @endif</span>
                    @if ($lastTry)
                        <div class="ds-dr__lasttry">
                            <span class="ds-dr__trybadge">{{ $tryNo === 2 ? '2nd' : ($tryNo === 3 ? '3rd' : $tryNo.'th') }} try{{ $tryNo >= \App\Support\Deliveries\NextTry::MAX_TRIES ? ' · last' : '' }}</span>
                            <b>Last time · {{ $lastTry->created_at->format('M j, g:i A') }}{{ filled($lastTry->user?->full_name) ? ' · '.$lastTry->user->full_name : '' }}</b>
                            <span>{{ $lastTry->reason->getLabel() }}</span>
                            @if ($lastTry->note)<q>{{ $lastTry->note }}</q>@endif
                            @if (in_array($lastTry->reason, [\App\Enums\FailedDeliveryReason::NoOneHome, \App\Enums\FailedDeliveryReason::PhoneUnreachable, \App\Enums\FailedDeliveryReason::Rescheduled], true) && $inv?->receiver_mobile_no)
                                <small>📞 Call before you go.</small>
                            @endif
                        </div>
                    @endif
                    @if ($risk && $risk['score'] >= 50)
                        <span class="ds-dr__risk"><b>Heads up · may not be delivered</b>{{ implode(' · ', $risk['reasons']) }}. {{ $inv?->receiver_mobile_no ? 'Call before you go.' : '' }}</span>
                    @endif
                    <button type="button" class="ds-sa__primary is-green" wire:click="startDeliver">Deliver this box</button>
                    <button type="button" class="ds-sa__secondary" wire:click="startMiss">Can't deliver</button>
                </div>
            @endif

            @if ($sheet === 'deliver' && $box)
                <div class="ds-sa__sheet" wire:key="deliver-{{ $box->id }}">
                    <span class="ds-sa__grab"></span>
                    <span class="ds-dr__sheethead"><small>{{ $box->invoice }} · {{ \Illuminate\Support\Str::title($box->invdata?->receiver_name) }}</small><strong>Proof of delivery</strong><span>Take as many photos as you need: the house, the box at the door, the receiver.</span></span>
                    @if ($otherCode)
                        <div class="ds-dr__other" role="status"><span><b>Another box read: {{ $otherCode }}</b><small>This delivery stays open.</small></span><button type="button" wire:click="openOther">Open it</button><button type="button" class="is-x" wire:click="$set('otherCode', null)" aria-label="Stay on this box">✕</button></div>
                    @endif
                    @if ($gallery)
                        <div class="ds-dr__galbar" role="status"><b>Gallery photos allowed until {{ $gallery->until->format('g:i A') }}</b></div>
                    @endif
                    <div class="ds-dr__grid is-big" x-data="{{ $photoJs }}">
                        <input type="file" accept="image/*" capture="environment" x-ref="file" class="hidden" x-on:change="send($event)">
                        @if ($gallery)
                            <input type="file" accept="image/*" multiple x-ref="gal" class="hidden" x-on:change="pick($event)">
                        @endif
                        @foreach ($photoUrls as $i => $url)
                            <span class="ds-dr__proof" wire:key="ph-{{ $i }}-{{ md5($url) }}"><img src="{{ $url }}" alt="Photo {{ $i + 1 }}" x-on:click="view({{ $i }}, @js(array_values($photoUrls)))"><b>{{ $i + 1 }} / {{ count($photoUrls) }}{{ in_array($i, $galleryIdx, true) ? ' · gallery' : '' }}</b><em x-on:click="view({{ $i }}, @js(array_values($photoUrls)))">⤢ Open</em><button type="button" wire:click="removePhoto({{ $i }})" aria-label="Remove photo {{ $i + 1 }}">✕</button></span>
                        @endforeach
                        <button type="button" class="ds-dr__add" x-on:click="take()" x-bind:disabled="busy">
                            <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M4 8h3l2-3h6l2 3h3v11H4z"/><circle cx="12" cy="13" r="3.5"/></svg>
                            <span x-show="! busy">{{ $photoUrls ? 'Add another' : 'Take photo' }}</span>
                            <span x-show="busy" x-cloak>Saving… <span x-text="pct + '%'"></span></span>
                        </button>
                        @if ($gallery)
                            <button type="button" class="ds-dr__add is-gallery" x-on:click="$refs.gal.click()" x-bind:disabled="busy">
                                <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><rect x="3" y="5" width="18" height="14" rx="2"/><circle cx="9" cy="10" r="1.6"/><path d="m21 16-5-5-8 8"/></svg>
                                <span>From gallery</span>
                            </button>
                        @endif
                        <p class="ds-sa__err" x-show="failed" x-cloak>The photo did not upload. Try again.</p>
                    </div>
                    @if ($galleryIdx)
                        {{-- Part 86: the real delivery time, from the gallery photo --}}
                        <label class="ds-dr__block ds-dr__at">
                            <span class="ds-dr__blocklabel">Delivered at</span>
                            <input type="datetime-local" class="ds-sa__note-in" wire:model="deliveredAt" min="{{ $atMin }}" max="{{ $atMax }}" required>
                            <small>{{ $deliveredAt ? 'From the photo. Change it if it is wrong.' : 'The photo does not say when. Set the time you delivered it.' }}</small>
                        </label>
                    @endif
                    {{-- Part 44 (boards 69, 70b): box condition, then the paper receipt or a signature on this phone --}}
                    @php($dmg = $condition === 'damaged')
                    @php($signing = $dmg || $receipt === 'phone')
                    <div class="ds-dr__block">
                        <span class="ds-dr__blocklabel">Box condition</span>
                        <div class="ds-sa__seg is-2" role="group" aria-label="Box condition">
                            <span @class(['ds-sa__segthumb', 'is-damaged' => $dmg]) style="left: calc(4px + {{ $dmg ? 1 : 0 }} * (100% - 8px) / 2)"></span>
                            <button type="button" wire:click="setCondition('good')" @class(['is-on' => ! $dmg])><i class="is-good"></i>Good</button>
                            <button type="button" wire:click="setCondition('damaged')" @class(['is-on' => $dmg])><i class="is-damaged"></i>Damaged</button>
                        </div>
                        @if ($dmg)
                            <p @class(['ds-dr__need', 'is-done' => count($photoUrls) >= 2])>{{ count($photoUrls) >= 2 ? '✓' : '⚠' }} Damaged: 2 photos needed · the whole box, and the damage up close ({{ min(2, count($photoUrls)) }} of 2)</p>
                            <span class="ds-dr__blocklabel">What is damaged?</span>
                            <div class="ds-dr__chips is-bad" role="group" aria-label="What is damaged">
                                @foreach ($damageList as $k => $l)
                                    <button type="button" wire:click="toggleDamage('{{ $k }}')" @class(['is-on' => in_array($k, $damage, true)]) aria-pressed="{{ in_array($k, $damage, true) ? 'true' : 'false' }}">{{ $l }}</button>
                                @endforeach
                            </div>
                            <input type="text" class="ds-sa__note-in" wire:model.blur="damageNote" maxlength="290" placeholder="Anything else? (optional)" aria-label="Damage note">
                        @endif
                    </div>

                    <div class="ds-dr__block">
                        <span class="ds-dr__blocklabel">Delivery receipt</span>
                        @if ($dmg)
                            <p class="ds-dr__hint">Damaged: the receiver signs on this phone that they saw the damage. They get an SMS with the link to the signed receipt.</p>
                        @else
                            <div class="ds-sa__seg is-2" role="group" aria-label="Delivery receipt">
                                <span class="ds-sa__segthumb is-light" style="left: calc(4px + {{ $receipt === 'phone' ? 1 : 0 }} * (100% - 8px) / 2)"></span>
                                <button type="button" wire:click="setReceipt('paper')" @class(['is-on' => $receipt !== 'phone'])>📄 Paper receipt</button>
                                <button type="button" wire:click="setReceipt('phone')" @class(['is-on' => $receipt === 'phone'])>✍ Sign on the phone</button>
                            </div>
                            @if ($receipt === 'phone')
                                <span class="ds-dr__blocklabel">Why no paper?</span>
                                <div class="ds-dr__chips" role="group" aria-label="Why no paper">
                                    @foreach ($paperList as $k => $l)
                                        <button type="button" wire:click="$set('paperWhy', '{{ $k }}')" @class(['is-on' => $paperWhy === $k])>{{ $l }}</button>
                                    @endforeach
                                </div>
                            @else
                                <p class="ds-dr__hint">The receiver signs your paper receipt, like today. Bring it back to the office.</p>
                            @endif
                        @endif

                        @if ($signing)
                            <label class="ds-dr__field"><span>Received by</span><input type="text" class="ds-sa__note-in" wire:model.blur="signName" maxlength="117" placeholder="Name of the person who received it" aria-label="Received by"></label>
                            <div class="ds-dr__chips is-light" role="group" aria-label="Relationship">
                                @foreach ($relList as $r)
                                    <button type="button" wire:click="$set('signRel', '{{ $r }}')" @class(['is-on' => $signRel === $r])>{{ $r }}</button>
                                @endforeach
                            </div>
                            <div class="ds-dr__sign" wire:ignore wire:key="sign-{{ $box->id }}-{{ $dmg ? 1 : 0 }}" x-data="dsSignPad(@js($dmg))" x-on:ds-sign-clear.window="clear()">
                                <p class="ds-dr__signtext" x-text="damaged ? 'I received this box damaged. I saw the damage before I signed.' : 'I received this box in good condition.'"></p>
                                <canvas x-ref="pad" aria-label="Sign here with your finger"></canvas>
                                <span class="ds-dr__signhint" x-show="empty">✍ Sign here with your finger</span>
                                <div class="ds-dr__signbar"><button type="button" x-on:click="clear()">Clear</button><span x-show="! empty" x-cloak>✓ Signed</span></div>
                            </div>
                            <label class="ds-dr__cant"><input type="checkbox" wire:model.live="cantSign"> The receiver can't sign (the receipt says so)</label>
                        @endif
                    </div>
                    @php($need = $dmg ? 2 : 1)
                    @php($ready = count($photoUrls) >= $need && (! $signing || (trim($signName) !== '' && ($signature || $cantSign) && ($dmg ? ($damage || trim($damageNote) !== '') : (bool) $paperWhy))))
                    <button type="button" @class(['ds-sa__primary', 'is-green' => $ready && ! $dmg, 'is-red' => $ready && $dmg, 'is-off' => ! $ready]) wire:click="confirmDelivered" @disabled(! $ready)>
                        @if (count($photoUrls) < $need)
                            {{ $dmg ? 'Take 2 photos' : 'Take at least 1 photo' }}
                        @elseif ($signing && ! $signature && ! $cantSign)
                            Ask the receiver to sign
                        @elseif (! $ready)
                            {{ $dmg ? 'Tap what is damaged' : (trim($signName) === '' ? 'Type who received it' : 'Tap why there is no paper') }}
                        @else
                            Delivered{{ $dmg ? ' · damaged' : '' }}{{ $signing ? ' · signed' : '' }} · {{ count($photoUrls) }} {{ str('photo')->plural(count($photoUrls)) }}
                        @endif
                    </button>
                    <button type="button" class="ds-dr__link" wire:click="backToBox">Back</button>
                </div>
            @endif

            @if ($sheet === 'miss' && $box)
                <div class="ds-sa__sheet is-warn" wire:key="miss-{{ $box->id }}">
                    <span class="ds-sa__grab"></span>
                    <span class="ds-dr__sheethead is-warn"><small>{{ $box->invoice }} · {{ \Illuminate\Support\Str::title($box->invdata?->receiver_name) }}</small><strong>Why couldn't you deliver it?</strong></span>
                    <div class="ds-dr__chips" role="group" aria-label="Reason">
                        @foreach ($reasons as $r)
                            <button type="button" wire:click="$set('reason', '{{ $r->value }}')" @class(['is-on' => $reason === $r->value])>{{ $r->getLabel() }}</button>
                        @endforeach
                    </div>
                    @if ($voiceOn)
                        <div class="ds-dr__voice" x-data="{
                            ok: !! (window.SpeechRecognition || window.webkitSpeechRecognition), on: false, busy: false, heard: '',
                            start() {
                                const R = window.SpeechRecognition || window.webkitSpeechRecognition; if (! R) return;
                                const r = new R(); r.lang = 'fil-PH'; r.interimResults = true; r.continuous = false;
                                this.heard = ''; this.on = true;
                                r.onresult = (e) => { this.heard = Array.from(e.results).map(x => x[0].transcript).join(' ') };
                                r.onerror = () => { this.on = false };
                                r.onend = () => { this.on = false; if (this.heard.trim()) { this.busy = true; $wire.voiceFill(this.heard).then(() => this.busy = false) } };
                                r.start(); this.rec = r;
                            },
                            stop() { this.rec && this.rec.stop() }
                        }" x-show="ok" x-cloak>
                            <button type="button" x-on:click="on ? stop() : start()" x-bind:class="{ 'is-on': on }" x-bind:disabled="busy" aria-label="Say what happened">
                                <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round"><rect x="9" y="3" width="6" height="11" rx="3"/><path d="M5 11a7 7 0 0 0 14 0M12 18v3"/></svg>
                            </button>
                            <span>
                                <b x-text="on ? 'Listening… tap to stop' : (busy ? 'Filling in…' : 'Say what happened')"></b>
                                <small x-text="heard || 'Tagalog, Bisaya or English. The reason and note are filled in for you.'"></small>
                            </span>
                        </div>
                    @endif
                    <input type="text" class="ds-sa__note-in" wire:model.blur="note" maxlength="500" placeholder="{{ $reasonCase?->notePrompt() ?? 'Note' }}{{ $reasonCase?->requiresNote() ? '' : ' (optional)' }}" aria-label="Note">
                    @if ($otherCode)
                        <div class="ds-dr__other" role="status"><span><b>Another box read: {{ $otherCode }}</b><small>This box stays open.</small></span><button type="button" wire:click="openOther">Open it</button><button type="button" class="is-x" wire:click="$set('otherCode', null)" aria-label="Stay on this box">✕</button></div>
                    @endif
                    <div class="ds-sa__photos" x-data="{{ $photoJs }}">
                        <input type="file" accept="image/*" capture="environment" x-ref="file" class="hidden" x-on:change="send($event)">
                        @foreach ($photoUrls as $i => $url)
                            <span class="ds-sa__shot ds-dr__proof is-small"><img src="{{ $url }}" alt="Photo {{ $i + 1 }}" x-on:click="view({{ $i }}, @js(array_values($photoUrls)))"><button type="button" wire:click="removePhoto({{ $i }})" aria-label="Remove photo">✕</button></span>
                        @endforeach
                        @if (count($photoUrls) < 3)
                            <button type="button" class="ds-sa__addphoto" x-on:click="take()" x-bind:disabled="busy">
                                <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M4 8h3l2-3h6l2 3h3v11H4z"/><circle cx="12" cy="13" r="3.5"/></svg>
                                <span x-show="! busy">{{ $reasonCase?->requiresPhoto() ? 'Add photo (needed)' : 'Add photo' }}</span><span x-show="busy" x-cloak>Saving…</span>
                            </button>
                        @endif
                    </div>
                    @if ($reasonCase === \App\Enums\FailedDeliveryReason::Rescheduled && $tryNo < \App\Support\Deliveries\NextTry::MAX_TRIES)
                        <span class="ds-dr__blocklabel">Which day did they ask for?</span>
                        <div class="ds-dr__chips" role="group" aria-label="Next try day">
                            @foreach ($nextChoices as $d => $l)
                                <button type="button" wire:click="$set('nextOn', '{{ $d }}')" @class(['is-on' => ($nextOn ?? array_key_first($nextChoices)) === $d])>{{ $l }}</button>
                            @endforeach
                        </div>
                    @endif
                    @if ($nextPlan)
                        <p @class(['ds-dr__next', 'is-office' => $nextPlan['office']])><b>{{ $nextPlan['office'] ? '🏢' : '📅' }} {{ $nextPlan['text'] }}</b><small>{{ $tryNo > 1 ? 'Try '.$tryNo.' of '.\App\Support\Deliveries\NextTry::MAX_TRIES.' · ' : '' }}{{ $nextPlan['office'] ? 'The box goes on the office list (Redelivery → Needs office).' : 'The box goes on the redelivery list for that day.' }}</small></p>
                    @endif
                    <button type="button" class="ds-sa__primary is-amber" wire:click="saveMissed">Keep it on the truck</button>
                    <button type="button" class="ds-dr__link" wire:click="backToBox">Back</button>
                </div>
            @endif

            @if ($sheet === 'which' && $which)
                {{-- board 57: two boxes with one number on the truck; pick the receiver on the sticker --}}
                <div class="ds-sa__sheet ds-which" wire:key="which-{{ $whichCode }}">
                    <span class="ds-sa__grab"></span>
                    <div class="ds-which__head"><span>{{ count($which) }}</span><span><strong>{{ count($which) }} boxes have number {{ $whichCode }}</strong><small>Which one? Look at the receiver on the sticker.</small></span></div>
                    @foreach ($which as $w)
                        <button type="button" class="ds-which__opt" wire:click="pickBox({{ $w['id'] }})" wire:key="w-{{ $w['id'] }}">
                            <span><strong>{{ $w['name'] }}</strong>@if ($w['place'])<small>{{ $w['place'] }}</small>@endif @if ($w['sender'])<em>from {{ $w['sender'] }}</em>@endif</span><b>›</b>
                        </button>
                    @endforeach
                    <button type="button" class="ds-sa__secondary" wire:click="closeSheet">Not this box · scan again</button>
                </div>
            @endif

            @if ($sheet === 'wrong')
                <div class="ds-sa__sheet is-bad" wire:key="wrong-{{ md5((string) $wrongText) }}">
                    <span class="ds-sa__grab"></span>
                    <div class="ds-sa__hit is-shake">
                        <span class="ds-sa__mark is-bad"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="3" stroke-linecap="round"><path d="M6 6l12 12M18 6 6 18"/></svg></span>
                        <span><strong>Not this box</strong><small>Check the label</small></span>
                    </div>
                    <p class="ds-sa__msg">{{ $wrongText }}</p>
                    <button type="button" class="ds-sa__secondary" wire:click="closeSheet">Scan another box</button>
                </div>
            @endif
        </section>
    @endif
</div>
<x-filament-actions::modals />
</x-filament-panels::page>
DISPATCH_FILE_END_0

# ---------------------------------------------------------------- resources/views/filament/delivery/partials/stops.blade.php
mkdir -p 'resources/views/filament/delivery/partials'
cat > 'resources/views/filament/delivery/partials/stops.blade.php' <<'DISPATCH_FILE_END_1'
{{--
    Your stops, in the order the office sorted them. Navigate opens Waze, Google Maps
    or Apple Maps with the route from where you are to the receiver's pin.
--}}
@php($next = $stops->first())
<div class="ds-nav" wire:key="stops-{{ $stops->pluck('id')->join('-') }}" x-on:ds-nav-forget.window="app = null" x-data="{
        open: null, back: null, remember: true, far: null, pinning: false,
        app: (() => { try { return localStorage.getItem('ds.navApp') } catch (e) { return null } })(),
        ios: /iPad|iPhone|iPod/.test(navigator.userAgent) || (navigator.platform === 'MacIntel' && navigator.maxTouchPoints > 1),
        stops: @js($stops->keyBy('id')),
        url(app, s) {
            const to = encodeURIComponent(s.go);
            if (app === 'waze') return s.lat !== null ? 'https://waze.com/ul?ll=' + to + '&navigate=yes' : 'https://waze.com/ul?q=' + to + '&navigate=yes';
            if (app === 'apple') return 'https://maps.apple.com/?daddr=' + to + '&dirflg=d';
            return 'https://www.google.com/maps/dir/?api=1&destination=' + to + '&travelmode=driving';
        },
        tap(id) { const s = this.stops[id]; if (this.app && (this.app !== 'apple' || this.ios)) { this.go(this.app, s) } else { this.open = s } },
        go(app, s) {
            if (this.remember) { try { localStorage.setItem('ds.navApp', app) } catch (e) {} this.app = app; window.dispatchEvent(new CustomEvent('ds-nav-saved', { detail: app })) }
            this.open = null; this.back = s; this.far = null;
            window.open(this.url(app, s), '_blank') || (window.location.href = this.url(app, s));
        },
        forget() { try { localStorage.removeItem('ds.navApp') } catch (e) {} this.app = null },
        where() {
            const s = this.back; if (! s || s.lat === null || ! navigator.geolocation) return;
            navigator.geolocation.getCurrentPosition((p) => {
                const r = Math.PI / 180, dLat = (s.lat - p.coords.latitude) * r, dLng = (s.lng - p.coords.longitude) * r;
                const h = Math.sin(dLat / 2) ** 2 + Math.cos(p.coords.latitude * r) * Math.cos(s.lat * r) * Math.sin(dLng / 2) ** 2;
                this.far = Math.round(12742000 * Math.asin(Math.min(1, Math.sqrt(h))));
            }, () => {}, { enableHighAccuracy: true, timeout: 8000 });
        },
        pin() {
            if (! navigator.geolocation) return; this.pinning = true;
            navigator.geolocation.getCurrentPosition((p) => { $wire.suggestPin(this.back.id, p.coords.latitude, p.coords.longitude); this.pinning = false },
                () => { this.pinning = false; alert('Turn on location for this app, then try again.') }, { enableHighAccuracy: true, timeout: 10000 });
        },
    }" x-on:visibilitychange.document="if (document.visibilityState === 'visible' && back) where()">

    {{-- back from the map --}}
    <template x-if="back">
        <div class="ds-nav__back">
            <small x-text="far !== null ? (far < 150 ? 'You\'re near stop ' + back.no + ' · ' + far + ' m away' : 'Stop ' + back.no + ' · ' + (far >= 1000 ? (far / 1000).toFixed(1) + ' km' : far + ' m') + ' away') : 'Going to stop ' + back.no"></small>
            <strong x-text="back.name + ' · ' + back.count + (back.count > 1 ? ' boxes' : ' box')"></strong>
            <span x-text="back.invoices"></span>
            <button type="button" class="ds-sa__primary" x-on:click="$wire.scan(back.invoice); back = null">I'm here · start delivery</button>
            <div class="ds-nav__two">
                <a x-show="back.tel" x-bind:href="back.tel" class="ds-nav__soft">Call</a>
                <button type="button" class="ds-nav__soft is-warn" x-on:click="pin()" x-bind:disabled="pinning" x-text="pinning ? 'Getting your location…' : 'Can\'t find it · pin where it is'"></button>
            </div>
            <button type="button" class="ds-nav__link" x-on:click="back = null">Close</button>
        </div>
    </template>

    <div class="ds-dr__labelrow"><p class="ds-sa__label">Your stops</p><button type="button" wire:click="go('list')">All boxes ›</button></div>

    <div class="ds-nav__next">
        <span><small>Next · stop {{ $next['no'] }}</small><strong>{{ $next['name'] }}</strong><em>{{ $next['place'] }} · {{ $next['count'] }} {{ str('box')->plural($next['count']) }}</em></span>
        <button type="button" x-on:click="tap({{ $next['id'] }})">Navigate</button>
    </div>

    <div class="ds-sa__list">
        @foreach ($stops->take(12) as $s)
            <div class="ds-sa__row ds-nav__row" wire:key="stop-{{ $s['id'] }}">
                <span @class(['ds-nav__no', 'is-next' => $loop->first, 'is-prio' => $s['priority']])>{{ $s['no'] }}</span>
                <button type="button" class="ds-sa__rowtext ds-nav__who" x-on:click="tap({{ $s['id'] }})">
                    <strong>{{ $s['name'] }}</strong>
                    <small>{{ $s['place'] }} · {{ $s['count'] }} {{ str('box')->plural($s['count']) }}@if ($s['priority']) · priority @endif @if (! $s['lat']) · approximate @endif</small>
                    @if (! empty($s['hold']))
                        {{-- Part 66 --}}
                        <em class="ds-nav__hold">⏸ ON HOLD · bring back: {{ implode(', ', $s['hold']) }}</em>
                    @endif
                </button>
                <button type="button" class="ds-nav__go" x-on:click="tap({{ $s['id'] }})">Navigate</button>
            </div>
        @endforeach
    </div>
    <p class="ds-nav__hint">The boxes for the next stop are nearest the door. <button type="button" x-show="app" x-on:click="forget()" x-cloak>Change map app</button></p>

    {{-- choose the map app --}}
    <template x-if="open">
        <div class="ds-nav__veil" x-on:click.self="open = null">
            <div class="ds-nav__sheet">
                <span class="ds-sa__grab"></span>
                <small x-text="'Stop ' + open.no + ' of {{ $stops->last()['no'] }}'"></small>
                <strong x-text="open.name"></strong>
                <span class="ds-nav__addr" x-text="open.address"></span>
                <span class="ds-nav__chips">
                    <em x-text="open.lat !== null ? (open.exact ? '📍 exact pin' : '📍 area pin') : 'no pin · uses the address'"></em>
                    <em x-text="open.count + (open.count > 1 ? ' boxes' : ' box')"></em>
                </span>
                <b class="ds-nav__ask">Get directions from where you are now with</b>
                <button type="button" class="ds-nav__app" x-on:click="go('waze', open)"><i class="is-waze">W</i><span><b>Waze</b><small>Best for traffic and shortcuts</small></span>›</button>
                <button type="button" class="ds-nav__app" x-on:click="go('google', open)"><i class="is-google">G</i><span><b>Google Maps</b><small>Best street and address detail</small></span>›</button>
                <button type="button" class="ds-nav__app" x-show="ios" x-on:click="go('apple', open)"><i class="is-apple">A</i><span><b>Apple Maps</b><small>Already on your iPhone</small></span>›</button>
                <label class="ds-nav__remember"><input type="checkbox" x-model="remember"> Remember my choice (next time it opens right away)</label>
                <div class="ds-nav__two">
                    <a x-show="open.tel" x-bind:href="open.tel" class="ds-nav__soft">Call</a>
                    <button type="button" class="ds-nav__soft" x-on:click="navigator.clipboard && navigator.clipboard.writeText(open.address)">Copy address</button>
                </div>
            </div>
        </div>
    </template>
</div>
DISPATCH_FILE_END_1

# ---------------------------------------------------------------- resources/views/filament/scan/app.blade.php
mkdir -p 'resources/views/filament/scan'
cat > 'resources/views/filament/scan/app.blade.php' <<'DISPATCH_FILE_END_2'
@php
    $ring = fn (int $done, int $total, int $len = 289) => $len - ($total > 0 ? round($len * min($done, $total) / $total) : 0);
    $condOrder = array_keys($conditions);
@endphp
<x-filament-panels::page>
<div class="ds-sa" x-data x-on:scan-app-result.window="if (navigator.vibrate) navigator.vibrate($event.detail.status === 'success' ? 60 : [80, 60, 80])">

    {{-- ============================== start ============================== --}}
    @if ($screen === 'home')
        <section class="ds-sa__screen ds-sa__home" wire:key="home">
            <header class="ds-sa__hello">
                <span><small>{{ $place }}</small><strong>{{ $greeting }}, {{ $firstName }}</strong></span>
                @include('filament.chat.bubble', ['url' => \App\Filament\Scan\Pages\Chat::getUrl()])
                <button type="button" class="ds-sa__help" x-on:click="$dispatch('open-help', { slug: 'scan-tips' })" aria-label="Help">?</button>
                @include('filament.partials.app-me', ['initials' => $initials, 'name' => trim(auth()->user()?->first_name.' '.auth()->user()?->last_name), 'place' => $place, 'help' => 'scan-tips'])
            </header>

            @if (! $homeReady)
                <span class="hidden" wire:init="loadHome"></span>
            @endif
            {{-- Part 138 (board 164b): trips arriving here with boxes not scanned yet --}}
            @foreach ($nsHome as $nh)
                <button type="button" wire:click="openNotScannedHome({{ $nh['id'] }})" wire:key="nsh-{{ $nh['id'] }}" style="text-align: left; padding: .75rem .9rem; border-radius: .9rem; background: #fef2f2; border: 0; display: block; width: 100%">
                    <b style="color: #c0392b">⚠ {{ $nh['name'] }}: {{ $nh['n'] }} not scanned ›</b><br>
                    <small style="color: #5b6b78">{{ $nh['from'] ? 'From '.$nh['from'].' · ' : '' }}tap to see the boxes</small>
                </button>
            @endforeach
            @if ($resume)
                <button type="button" class="ds-sh__resume" wire:click="continueLast">
                    <span class="ds-sh__ring" style="--p: {{ $resume['pct'] }}"><b>{{ $resume['pct'] }}%</b></span>
                    <span class="ds-sh__resumetext"><small>Continue · {{ $resume['label'] }}</small><strong>{{ $resume['name'] }}</strong><small>{{ $resume['done'] }} of {{ $resume['total'] }} done · {{ $resume['total'] - $resume['done'] }} left</small></span>
                    <span class="ds-sh__go">Continue ›</span>
                </button>
            @endif
            <div class="ds-sh__stats">
                <span><b>{{ number_format($today['scans']) }}</b><small>scanned today</small></span>
                <span><b>{{ number_format($today['photos']) }}</b><small>photos</small></span>
                <span @class(['is-bad' => $today['problems'] > 0])><b>{{ $today['problems'] }}</b><small>{{ \Illuminate\Support\Str::plural('problem', $today['problems']) }}</small></span>
            </div>
            @if ($modes)
                @php
                    $tiles = collect($modes)->map(fn ($m, $key) => $m + ['key' => $key, 'n' => (int) ($waiting[$key] ?? 0)] + \App\Support\ScanModes::look($key));
                    // Part 57: Sort to trips (warehouse with routes) opens its own screen
                    if (\App\Support\Warehouses\Sorter::allowed(auth()->user())) {
                        $sortN = cache()->remember('scan-app.sort-n.'.auth()->id(), 60, fn () => \App\Support\Warehouses\Sorter::openCount(auth()->user())); // Part 68: direct, hub and warehouse trips · Part 130: kept a minute
                        $sortTile = ['key' => 'sort', 'label' => 'Sort to trips', 'sub' => 'Direct, hub or warehouse trips · scan any box', 'icon' => 'sort', 'n' => $sortN,
                            'url' => \App\Filament\Scan\Pages\SortTrips::getUrl(), 'group' => 'Daily work', 'color' => '#f2c94c'];
                        $after = $tiles->has('pick') ? 'pick' : 'unload';
                        $tiles = $tiles->flatMap(fn ($t, $k) => $k === $after ? [$k => $t, 'sort' => $sortTile] : [$k => $t]);
                        if (! $tiles->has('sort')) {
                            $tiles->put('sort', $sortTile);
                        }
                    }
                    // Part 121 (board 151): Customer pickup opens its own screen (the boxes waiting for their customer here)
                    if (\App\Filament\Scan\Pages\CustomerPickup::canAccess()) {
                        $tiles->put('pickup', ['key' => 'pickup', 'label' => 'Customer pickup', 'sub' => 'The customer gets the boxes here', 'icon' => 'pickup',
                            'n' => cache()->remember('scan-app.pickup-n.'.auth()->id(), 60, fn () => \App\Filament\Scan\Pages\CustomerPickup::waitingCount()), 'url' => \App\Filament\Scan\Pages\CustomerPickup::getUrl(), 'group' => 'Daily work', 'color' => '#e879a6']);
                    }
                    // Part 129 (boards 160–160c): Box check — scan one box, see why it cannot be loaded or received
                    if (\App\Filament\Scan\Pages\BoxCheck::canAccess()) {
                        $tiles->put('boxcheck', ['key' => 'boxcheck', 'label' => 'Box check', 'sub' => 'Why it cannot be loaded or received', 'icon' => 'boxcheck',
                            'n' => null, 'url' => \App\Filament\Scan\Pages\BoxCheck::getUrl(), 'group' => 'Daily work', 'color' => '#38bdf8']);
                    }
                    $groups = $tiles->groupBy('group');
                    $groupOrder = ['Daily work', 'Between warehouses', 'Port and hubs', 'In the warehouse'];
                    $groups = $groups->sortBy(fn ($g, $name) => array_search($name, $groupOrder, true));
                @endphp
                @include('filament.scan.home-tiles-3d') {{-- Part 146 (boards 168, 168c): 3D tiles, Light = soft clay, Dark = glass --}}
                @foreach ($groups as $name => $group)
                    <p class="ds-sa__label">{{ $name }}</p>
                    <div class="ds-sh__grid">
                        @php
                            // Part 58b: cards always pair up in 2 columns. Sort to trips is a wide card on top,
                            // and if a group still has an odd count its last card spans the full row.
                            $list = $group->sortBy(fn ($t) => $t['key'] === 'sort' ? -1 : ($homeReady && $t['n'] > 0 ? 0 : 1))->values();
                            $paired = $list->reject(fn ($t) => $t['key'] === 'sort')->count();
                            $lastKey = $paired % 2 === 1 ? $list->last()['key'] : null;
                        @endphp
                        @foreach ($list as $t)
                            @php $wide = false; // Part 146 (board 168): every tile the same size; Sort to trips first, new tiles at the end, same size @endphp
                            @if (! empty($t['url']))
                            <a href="{{ $t['url'] }}" @class(['ds-sh__tile', 'is-wide' => $wide, 'is-done' => ! $t['n']]) style="--c: {{ $t['color'] }}" wire:key="tile-{{ $t['key'] }}">
                                <span class="ds-sh__chip">@include('filament.scan.icon', ['name' => $t['icon']])</span>
                                <strong>{{ $t['label'] }}</strong>
                                <small>{{ $t['sub'] }}</small>
                                <span @class(['ds-sh__badge', 'is-on' => $t['n']])>{{ $t['n'] ? $t['n'].' to do' : '✓' }}</span>
                            </a>
                            @else
                            <button type="button" @class(['ds-sh__tile', 'is-wide' => $wide, 'is-done' => $homeReady && ! $t['n']]) style="--c: {{ $t['color'] }}" wire:click="open('{{ $t['key'] }}')" wire:key="tile-{{ $t['key'] }}">
                                <span class="ds-sh__chip">@include('filament.scan.icon', ['name' => $t['icon']])</span>
                                <strong>{{ $t['label'] }}</strong>
                                <small>{{ $t['sub'] }}</small>
                                <span @class(['ds-sh__badge', 'is-wait' => ! $homeReady, 'is-on' => $homeReady && $t['n']])>{{ ! $homeReady ? '···' : ($t['n'] ? $t['n'].' to do' : '✓') }}</span>
                            </button>
                            @endif
                        @endforeach
                    </div>
                @endforeach
            @else
                <div class="ds-sa__note">Your account can't scan here. Ask the office to set your account to Warehouse or Company.</div>
            @endif
            <div class="ds-sh__opening" wire:loading.flex wire:target="open,continueLast">
                <i></i><i></i><i></i><i></i><small>Opening…</small>
            </div>
            <footer class="ds-sa__foot">
                <span class="ds-sa__online"><i></i>Online · every scan is saved</span>
                <span class="ds-sa__footlinks">
                    <button type="button" class="ds-pwa-install" onclick="window.dsInstallApp && window.dsInstallApp()">Install app</button>
                    <form method="POST" action="{{ filament()->getLogoutUrl() }}">@csrf<button type="submit">Sign out</button></form>
                </span>
            </footer>
        </section>
    @endif

    {{-- ============================== pick ============================== --}}
    @if ($screen === 'pick' && $def)
        <section class="ds-sa__screen ds-sa__pick" wire:key="pick-{{ $this->mode }}">
            <button type="button" class="ds-sa__pill" wire:click="home"><span aria-hidden="true">‹</span> Back</button>
            <header class="ds-sa__title ds-sa__title--help"><span><small>{{ $def['label'] }}{{ $this->mode === 'hub_load' && auth()->user()?->logistichub_id ? ' · '.\App\Support\Hubs\HubAreas::name((int) auth()->user()->logistichub_id) : '' }}</small><strong>Choose the {{ in_array($this->mode, ['load', 'hub_load'], true) ? 'truck' : $def['kind'] }}</strong></span><button type="button" class="ds-sa__help" x-on:click="$dispatch('open-help', { slug: '{{ \App\Support\Help\Help::forScanMode($this->mode) }}' })" aria-label="Help">?</button></header>

            @if ($this->mode === 'pick')
                @php($mineList = $choices->where('mine', true)->values())
                @php($openList = $choices->where('mine', false)->values())
                <p class="ds-sa__label">My trips</p>
                @forelse ($mineList as $i => $c)
                    <button type="button" class="ds-pk__mine" wire:click="pick({{ $c['id'] }})" x-on:click="window.dsWarmCamera && window.dsWarmCamera()" wire:key="pm-{{ $c['id'] }}">
                        <span class="ds-pk__row"><b>{{ $c['name'] }}</b><em>Open ›</em></span>
                        @if ($c['sub'])<small>{{ $c['sub'] }}</small>@endif
                        <span class="ds-pk__bar"><i style="width: {{ $c['total'] ? round($c['done'] / $c['total'] * 100) : 0 }}%"></i></span>
                        <small class="is-num">{{ $c['done'] }} of {{ $c['total'] }} picked</small>
                    </button>
                @empty
                    <div class="ds-sa__note">No trip given to you yet. Take one below, or ask the office.</div>
                @endforelse
                <p class="ds-sa__label">No picker yet · your hub</p>
                @forelse ($openList as $c)
                    <div class="ds-pk__open" wire:key="po-{{ $c['id'] }}">
                        <span><b>{{ $c['name'] }}</b><small>{{ $c['total'] }} {{ \Illuminate\Support\Str::plural('box', $c['total']) }}{{ $c['sub'] ? ' · '.$c['sub'] : '' }}</small></span>
                        <button type="button" wire:click="takeTrip({{ $c['id'] }})" x-on:click="window.dsWarmCamera && window.dsWarmCamera()" wire:loading.attr="disabled">Take this trip</button>
                    </div>
                @empty
                    <div class="ds-sa__note">Every trip has a picker.</div>
                @endforelse
                <small class="ds-pk__foot">Trips of other people and trips already picked are not shown here.</small>
            @elseif (in_array($this->mode, ['load', 'hub_load'], true) && $choices->every(fn ($c) => isset($c['plate'])))
                {{-- Part 69: Load truck · the truck in front of you, grouped, leaving first --}}
                @php($withBoxes = $choices->filter(fn ($c) => $c['total'] > 0))
                @php($noBoxes = $choices->filter(fn ($c) => $c['total'] === 0)->values())
                @php($groups = $this->mode === 'hub_load'
                    ? ['mine' => ['Your delivery trips', 'from your hub to the customer']]
                    : ['direct' => ['Direct · routes', 'your trucks deliver to the customer'], 'hub' => ['⇢ To hubs', 'hub or partner hub delivers']])
                <p class="ds-lt__lead">Leaving today first. Pick the truck in front of you.</p>
                @foreach ($groups as $g => [$gTitle, $gSub])
                    @php($rows = $withBoxes->where('group', $g)->values())
                    @if ($rows->isNotEmpty())
                        <p class="ds-lt__group"><b>{{ $gTitle }}</b><small>{{ $gSub }}</small></p>
                        @foreach ($rows as $c)
                            <button type="button" @class(['ds-lt__row', 'is-finished' => $c['finished']]) style="--lt: {{ $c['color'] }}" wire:click="pick({{ $c['id'] }})" x-on:click="window.dsWarmCamera && window.dsWarmCamera(@js(\App\Support\ScanModes::scanner()['formats']))" wire:key="lt-{{ $c['id'] }}">
                                <i class="ds-lt__bar" aria-hidden="true"></i>
                                <span class="ds-lt__text">
                                    <b class="ds-lt__plate">{{ $c['plate'] }}</b>
                                    <span class="ds-lt__where"><b>{{ $c['label'] }}</b></span>
                                    <small>Trip {{ $c['trip'] }} · <span @class(['is-late' => $c['late']])>{{ $c['when'] }}</span>@if ($c['sub'] && str_contains((string) $c['sub'], 'hubs:')) · {{ $c['sub'] }}@endif{{ $c['finished'] ? (($c['active'] ?? true) ? ' · loaded' : ' · closed') : '' }}</small>
                                </span>
                                <span class="ds-lt__count"><b>{{ $c['done'] }}/{{ $c['total'] }}</b><small>loaded</small><span class="ds-lt__prog"><i style="width: {{ $c['total'] ? round($c['done'] / $c['total'] * 100) : 0 }}%"></i></span></span>
                            </button>
                        @endforeach
                    @endif
                @endforeach
                @if ($withBoxes->isEmpty())
                    <div class="ds-sa__note">No truck has boxes to load yet. The office puts boxes on a trip first.</div>
                @endif
                @if ($noBoxes->isNotEmpty())
                    <div class="ds-lt__empty" x-data="{ open: false }">
                        <button type="button" x-on:click="open = ! open"><b>{{ $noBoxes->count() }} {{ \Illuminate\Support\Str::plural('trip', $noBoxes->count()) }} with no boxes yet</b><span x-text="open ? '˄' : '˅'">˅</span></button>
                        <div x-show="open" x-cloak>
                            @foreach ($noBoxes as $c)
                                <span class="ds-lt__none" wire:key="ltn-{{ $c['id'] }}"><b>{{ $c['plate'] }}</b>{{ $c['label'] }} · Trip {{ $c['trip'] }}<em>0 boxes</em></span>
                            @endforeach
                        </div>
                    </div>
                @endif
            @else
            @forelse ($choices as $i => $c)
                <button type="button" @class(['ds-sa__choice', 'is-finished' => $c['finished']]) style="animation-delay: {{ $i * 50 }}ms" wire:click="pick({{ $c['id'] }})" x-on:click="window.dsWarmCamera && window.dsWarmCamera(@js(\App\Support\ScanModes::scanner()['formats']))" wire:key="c-{{ $c['id'] }}">
                    <span class="ds-sa__choicetext">
                        <strong>{{ $c['name'] }}</strong>
                        @if ($c['sub'])<small>{{ $c['sub'] }}</small>@endif
                        <small class="is-num">{{ $c['done'] }} of {{ $c['total'] }} scanned{{ $c['finished'] ? (($c['active'] ?? true) ? ' · finished' : ' · closed') : '' }}</small>
                    </span>
                    <span class="ds-sa__ring is-small">
                        <svg viewBox="0 0 110 110"><circle cx="55" cy="55" r="46" class="is-track"/><circle cx="55" cy="55" r="46" class="is-fill" style="stroke-dashoffset: {{ $ring($c['done'], $c['total']) }}"/></svg>
                        <span><b>{{ $c['total'] ? round($c['done'] / $c['total'] * 100) : 0 }}%</b></span>
                    </span>
                </button>
                {{-- Part 137 (board 164): boxes loaded but not scanned here, on a page of their own (the unload screen stays as it is) --}}
                @if ($this->mode === 'wh_unload' && $c['done'] > 0 && $c['done'] < $c['total'])
                    <button type="button" wire:click="openNotScanned({{ $c['id'] }})" wire:key="ns-{{ $c['id'] }}" style="margin: -.35rem 0 .2rem; padding: .55rem .8rem; border-radius: .7rem; background: #fef2f2; color: #c0392b; font-weight: 900; text-align: left; border: 0">{{ $c['total'] - $c['done'] }} not scanned ›</button>
                @endif
            @empty
                <div class="ds-sa__note">Nothing left to scan for {{ strtolower($def['label']) }}. Everything open is 100% scanned.</div>
            @endforelse
            @endif

            @if ($nsRows !== null)
                {{-- Part 137 (board 164): Not scanned · loaded at the other warehouse, not scanned here yet --}}
                <div wire:key="ns-page-{{ $this->nsTrip }}" style="position: fixed; inset: 0; z-index: 60; background: #f3f5f7; overflow-y: auto; display: flex; flex-direction: column">
                    <div style="background: #f6be00; padding: calc(env(safe-area-inset-top) + 1rem) 1rem .9rem; display: flex; align-items: center; gap: .7rem">
                        <button type="button" wire:click="closeNotScanned" aria-label="Back" style="font-size: 1.4rem; font-weight: 900; background: none; border: 0; color: #0e2433">‹</button>
                        <span><small style="font-weight: 800; opacity: .7">{{ $nsName }}</small><br><b style="font-size: 1.2rem; color: #0e2433">Not scanned · {{ $nsRows->where('reported', false)->count() }}</b></span>
                    </div>
                    <div style="padding: 1rem; display: flex; flex-direction: column; gap: .7rem; color: #0e2433">
                        <small style="color: #5b6b78">Loaded at the other warehouse, not scanned here yet. Find each box and scan it, or report it.</small>
                        @forelse ($nsRows as $r)
                            <div wire:key="nsr-{{ $r['id'] }}" style="background: #fff; border-radius: .9rem; padding: .75rem .85rem; box-shadow: 0 0 0 1px #dde3e8; display: flex; flex-direction: column; gap: .55rem">
                                <span style="display: flex; align-items: center; gap: .65rem">
                                    <span style="width: 2.1rem; height: 2.1rem; flex: none; border-radius: .55rem; background: {{ $r['section']['color'] ?? '#94a3b8' }}; color: #fff; font-weight: 900; display: grid; place-items: center; font-size: .8rem">{{ $r['section']['code'] ?? '?' }}</span>
                                    <span style="flex: 1"><b>{{ $r['box'] }}</b><br><small style="color: #5b6b78">{{ $r['loaded'] ? 'Loaded '.$r['loaded'] : 'Loaded' }}</small></span>
                                    @if ($r['reported'])<small style="color: #c0392b; font-weight: 800">Reported missing</small>@endif
                                </span>
                                @unless ($r['reported'])
                                    <span style="display: flex; gap: .45rem">
                                        <button type="button" wire:click="foundNotScanned" style="flex: 1; padding: .6rem; border-radius: .6rem; background: #0e2433; color: #fff; font-weight: 800; border: 0">Found · scan it</button>
                                        <button type="button" wire:click="notOnTruck({{ $r['id'] }})" wire:confirm="Report {{ $r['box'] }} as not on the truck? The warehouse that sent it is told." style="flex: 1; padding: .6rem; border-radius: .6rem; background: #fff; color: #c0392b; font-weight: 800; border: 0; box-shadow: inset 0 0 0 1px #dde3e8">Not on the truck</button>
                                    </span>
                                @endunless
                            </div>
                        @empty
                            <div class="ds-sa__note">Every box was scanned.</div>
                        @endforelse
                        <button type="button" wire:click="closeNotScanned" style="padding: .8rem; border-radius: .8rem; background: #fff; font-weight: 800; border: 0; box-shadow: inset 0 0 0 1px #dde3e8">‹ Back to the trips</button>
                    </div>
                </div>
            @endif

            @if ($finishedCount)
                <button type="button" class="ds-sa__more" wire:click="toggleFinished">
                    {{ $showFinished ? 'Hide finished' : 'Show finished ('.$finishedCount.')' }}
                </button>
            @endif
        </section>
    @endif

    {{-- ============================== scan ============================== --}}
    @if ($screen === 'scan' && $def)
        <section @class(['ds-sa__screen', 'ds-sa__scan', 'is-pick' => $this->mode === 'pick']) wire:key="scan-{{ $this->mode }}-{{ $choice }}">
            @if ($aiFlag)
                <div class="ds-sa__aiflag" wire:key="aiflag-{{ $aiFlag->id }}">
                    <span class="ds-sa__aibadge">AI</span>
                    <span><b>{{ $aiFlag->invoice }} looks {{ strtolower($aiFlag->label()) }}?</b><small>{{ $aiFlag->note }}</small></span>
                    <button type="button" wire:click="aiFlagAnswer({{ $aiFlag->id }}, true)">Yes, mark it</button>
                    <button type="button" class="is-plain" wire:click="aiFlagAnswer({{ $aiFlag->id }}, false)">It's fine</button>
                </div>
            @elseif ($aiPending)
                {{-- Part 141: refresh, but never while a scan is on its way --}}<span class="hidden" x-data="{ t: null, init() { this.t = setInterval(() => { if (! window.__dsBusy && document.visibilityState === 'visible') this.$wire.$refresh() }, 8000) }, destroy() { clearInterval(this.t) } }"></span>
            @endif
            <div class="ds-sa__cam" wire:ignore
                 x-data="barcodeScanner(@js(\App\Support\ScanModes::scanner()))">
                <video x-ref="video" playsinline muted autoplay></video>
                <div class="ds-sa__frame" x-bind:class="{ 'is-hit': flash }"><i></i><i></i><i></i><i></i><span x-show="scanning" class="ds-sa__sweep"></span></div>
                <p class="ds-sa__camtext" x-show="loading" x-cloak>Starting camera…</p>
                <p class="ds-sa__camtext is-error" x-show="error" x-text="error" x-cloak></p>
                <p class="ds-sa__camtext is-hint" x-show="hint && ! error" x-text="hint" x-cloak></p>
                @include('filament.scan.cam-extras', ['uploads' => true])

                <div class="ds-sa__controls">
                    <label class="ds-sa__type">
                        <input type="text" x-model="manualCode" x-on:keydown.enter.prevent="submitManual()" placeholder="Type or use a handheld scanner" autocomplete="off" autocapitalize="characters" spellcheck="false" enterkeyhint="go" aria-label="Box number">
                        <button type="button" x-on:click="submitManual()" aria-label="Find">→</button>
                    </label>
                    <div class="ds-sa__buttons">
                        <button type="button" class="ds-sa__round" x-show="torchSupported && scanning" x-on:click="toggleTorch()" x-bind:class="{ 'is-on': torchOn }" aria-label="Flashlight" x-cloak>
                            <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M9 2h6l-1 6h-4zM10 8h4v12a2 2 0 0 1-4 0z"/></svg>
                        </button>
                        <button type="button" class="ds-sa__shutter" x-on:click="toggle()" x-bind:aria-label="scanning ? 'Stop camera' : 'Start camera'">
                            <span x-bind:class="{ 'is-live': scanning }"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round"><path d="M4 8V5a1 1 0 0 1 1-1h3M16 4h3a1 1 0 0 1 1 1v3M20 16v3a1 1 0 0 1-1 1h-3M8 20H5a1 1 0 0 1-1-1v-3M7 12h10"/></svg></span>
                        </button>
                        <button type="button" class="ds-sa__round" x-show="scanning && cameras.length > 1" x-on:click.stop="listCameras(true).then(() => camList = ! camList)" x-bind:class="{ 'is-on': camList }" aria-label="Switch camera" x-cloak><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M4 8h3l2-3h6l2 3h3v11H4z"/><path d="M9.5 12.5a2.6 2.6 0 0 1 4.6-1.4M14.5 14a2.6 2.6 0 0 1-4.6 1.4"/><path d="m14.4 9.6-.1 1.7-1.6-.2M9.6 16.4l.1-1.7 1.6.2"/></svg></button>
                        <button type="button" class="ds-sa__round is-text" wire:click="finish">Done</button>
                    </div>
                </div>
            </div>

            @if ($this->leaveAsk)
                {{-- Part 138 (board 164b): leaving Warehouse unload with boxes not scanned --}}
                <div wire:key="leave-ask" style="position: fixed; inset: 0; z-index: 70; background: rgb(0 0 0 / .45); display: flex; align-items: flex-end">
                    <div style="width: 100%; background: #fff; border-radius: 1.4rem 1.4rem 0 0; padding: 1.1rem 1rem calc(env(safe-area-inset-bottom) + 1.2rem); display: flex; flex-direction: column; gap: .6rem; color: #0e2433">
                        <b style="font-size: 1.15rem; color: #c0392b">{{ $this->leaveAsk['n'] }} {{ $this->leaveAsk['n'] === 1 ? 'box' : 'boxes' }} not scanned yet</b>
                        <small style="color: #5b6b78; line-height: 1.5">{{ implode(', ', $this->leaveAsk['boxes']) }}{{ $this->leaveAsk['n'] > count($this->leaveAsk['boxes']) ? ' …' : '' }} {{ $this->leaveAsk['n'] === 1 ? 'was' : 'were' }} loaded at the other warehouse but not scanned here.</small>
                        <button type="button" wire:click="keepScanning" style="padding: .8rem; border-radius: .8rem; background: #0e2433; color: #fff; font-weight: 900; border: 0">Keep scanning</button>
                        <button type="button" wire:click="leaveSeeList" style="padding: .8rem; border-radius: .8rem; background: #fef2f2; color: #c0392b; font-weight: 900; border: 0">See the list ›</button>
                        <button type="button" wire:click="leaveAnyway" style="padding: .8rem; border-radius: .8rem; background: #fff; color: #5b6b78; font-weight: 800; border: 0; box-shadow: inset 0 0 0 1px #dde3e8">Leave anyway</button>
                    </div>
                </div>
            @endif

            <header class="ds-sa__bar">
                <button type="button" class="ds-sa__back" wire:click="back" aria-label="Back">‹</button>
                <span class="ds-sa__bartext"><small>{{ $def['label'] }}</small><strong>{{ $target['name'] ?? '' }}{{ ! empty($target['sub']) ? ' · '.$target['sub'] : '' }}</strong></span>
                <span class="ds-sa__ring is-tiny">
                    <svg viewBox="0 0 110 110"><circle cx="55" cy="55" r="46" class="is-track"/><circle cx="55" cy="55" r="46" class="is-fill" style="stroke-dashoffset: {{ $ring($progress['loaded'] ?? 0, $progress['total'] ?? 0) }}"/></svg>
                </span>
                <span class="ds-sa__count"><strong>{{ $progress['loaded'] ?? 0 }}</strong><small>of {{ $progress['total'] ?? 0 }}</small>@if ($space)<small class="ds-sa__space">{{ \App\Support\BoxSizes::fmt($space['loaded']) }}{{ $space['cap'] ? ' / '.$space['cap'] : '' }} space</small>@endif</span>
                @include('filament.chat.bubble', ['url' => \App\Filament\Scan\Pages\Chat::getUrl()])
                @include('filament.voice.mute')
                <button type="button" class="ds-sa__help" x-on:click="$dispatch('open-help', { slug: '{{ \App\Support\Help\Help::forScanMode($this->mode) }}' })" aria-label="Help">?</button>
            </header>

            <span class="hidden" wire:key="pz-{{ $sessionScans }}-{{ $status ?? 'none' }}-{{ $paused ? 1 : 0 }}" x-init="$dispatch('ds-scanner', { paused: @js($paused) })"></span>
            @if (! $extrasReady)
                <div @class(['ds-sx__skel', 'hidden' => ! in_array($this->mode, ['load', 'hub_load'], true)]) wire:init="loadExtras"><i></i><i></i><i></i><small>Load next and space: coming… you can scan already</small></div>
            @endif

            @if (count($team) > 1)
                <div class="ds-sx__team" aria-label="Who scanned">
                    @foreach (array_slice($team, 0, 4) as $m)<span @class(['is-me' => $m['me']])>{{ $m['name'] }} <b>{{ $m['n'] }}</b></span>@endforeach
                </div>
            @endif

            @if (! empty($hubCounts))
                {{-- board 62: one truck for more hubs --}}
                <div class="ds-hc" aria-label="Boxes per hub">
                    @foreach ($hubCounts as $hc)<span @class(['is-done' => $hc['total'] && $hc['done'] >= $hc['total']])>{{ $hc['hub'] }} <b>{{ $hc['done'] }}/{{ $hc['total'] }}</b></span>@endforeach
                </div>
            @endif

            @if ($this->mode === 'unload' && $trucks)
                @foreach ($trucks as $tk)
                    <div class="ds-sx__here"><b>🚚 Truck to {{ $tk['to'] }} is here</b><span>{{ $tk['onTruck'] }} on truck</span></div>
                @endforeach
            @endif

            @if (! $status && $loadNext && $loadNext['stop'])
                @include('filament.partials.load-next', ['next' => $loadNext, 'dark' => true])
            @endif

            @if (! $status && ! $bypass && $cityTopUp)
                <div class="ds-sx__citytop" wire:key="citytop-{{ $cityTopUp['key'] }}">
                    <b>✦ Room for {{ $cityTopUp['room'] }} more boxes</b>
                    <span>{{ $cityTopUp['same'] ? 'Same way' : 'Next province' }}: <b>{{ $cityTopUp['city'] }}, {{ $cityTopUp['province'] }}</b> · {{ $cityTopUp['boxes'] }} {{ Str::plural('box', $cityTopUp['boxes']) }}{{ $cityTopUp['days'] ? ', '.$cityTopUp['days'].' '.Str::plural('day', $cityTopUp['days']).' old' : '' }}.@if ($cityTopUp['section']) In section <b>{{ $cityTopUp['section'] }}</b>.@endif</span>
                    <button type="button" class="ds-sa__primary" wire:click="cityTopUpAdd(@js($cityTopUp['key']))">Scan them now</button>
                    <button type="button" class="ds-sa__secondary" wire:click="cityTopUpSkip">No thanks</button>
                </div>
            @endif

            {{-- Part 78 (board 117): the unmanifested box was recorded --}}
            @if ($unmDone && ! $status)
                @php([$unmT, $unmM] = array_pad(explode('|', $unmDone, 2), 2, ''))
                <div class="ds-um__done" wire:key="umdone">
                    <b>{{ $unmT }}</b>
                    @if ($unmM !== '')<p class="ds-snap__mail">{{ $unmM }}</p>@endif
                </div>
            @endif

            @if ($which)
                @include('filament.partials.which-box', ['which' => $which, 'phone' => true, 'choose' => 'chooseBox', 'cancel' => 'skipBox'])
            @endif

            @if ($this->mode === 'pick')
                @php($allPicked = ($progress['total'] ?? 0) > 0 && ($progress['loaded'] ?? 0) >= $progress['total'])
                @php($nextGroup = collect($pickGroups)->first(fn ($g) => collect($g['boxes'])->contains(fn ($b) => ! $b['picked'] && ! $b['missing'])))
                @php($nextBox = $nextGroup ? collect($nextGroup['boxes'])->first(fn ($b) => ! $b['picked'] && ! $b['missing']) : null)
                @php($hereLeft = $nextGroup ? collect($nextGroup['boxes'])->filter(fn ($b) => ! $b['picked'] && ! $b['missing'])->count() : 0)
                @php($allLeft = max(0, ($progress['total'] ?? 0) - ($progress['loaded'] ?? 0)))
                {{-- board 55: the next box on the camera, a short message after each scan, the list in a pull-up sheet --}}
                @if ($nextBox)
                    <span class="ds-pk__next" wire:key="pk-next-{{ $nextBox['id'] }}">Next: {{ \Illuminate\Support\Str::before($nextGroup['name'], ' · ') }} · {{ $nextBox['code'] }}</span>
                @endif
                @if ($pickResult)
                    {{-- board 56: dark glass; Picked goes small after 4 s (📌 Keep holds it); yellow and red stay until OK or the next scan --}}
                    @php($tone = $pickResult['tone'])
                    <div class="ds-pk__msg" wire:key="pk-msg-{{ $pickSeq }}"
                         x-data="{ on: true, small: false, pinned: false, left: 4000, sticky: @js($tone !== 'ok') }"
                         x-init="window.dsResultSound && window.dsResultSound(@js($tone)); if (! sticky) { const t = setInterval(() => { if (pinned) return; left -= 250; if (left <= 0) { clearInterval(t); small = true; } }, 250); }">
                        <div @class(['ds-pk__toast', 'is-ok' => $tone === 'ok', 'is-warn' => $tone === 'warn', 'is-bad' => $tone === 'bad']) x-show="on && ! small" x-transition.opacity>
                            <span class="ds-pk__sign">{{ $tone === 'ok' ? '✓' : ($tone === 'bad' ? '✕' : '!') }}</span>
                            <span class="ds-pk__words"><b>{{ preg_replace('/^✕\s*/u', '', $pickResult['title']) }}</b><small>{{ $pickResult['code'] ? $pickResult['code'].' · ' : '' }}{{ $pickResult['why'] }}</small></span>
                            @if ($pickResult['undo'])
                                <button type="button" class="ds-pk__undo2" wire:click="undoPick({{ $pickResult['undo'] }})">↶ Undo</button>
                            @endif
                            @if ($tone !== 'ok')
                                <button type="button" class="ds-pk__ok" x-on:click="on = false">OK</button>
                            @endif
                        </div>
                        <div class="ds-pk__after" x-show="on && ! small">
                            <template x-if="! sticky && ! pinned"><span class="ds-pk__timer"><i x-bind:style="'width:' + (left / 40) + '%'"></i></span></template>
                            <small x-text="sticky ? 'Stays until the next scan or OK' : (pinned ? 'Kept on screen' : 'Goes small in 4 s')"></small>
                            <template x-if="! sticky"><button type="button" x-on:click="pinned = ! pinned" x-text="pinned ? 'Let it go' : '📌 Keep'"></button></template>
                        </div>
                        @if ($tone === 'ok')
                            <span class="ds-pk__last" x-show="on && small" x-cloak>
                                <b>Last: {{ $pickResult['code'] }} ✓</b>
                                @if ($pickResult['undo'])
                                    <button type="button" wire:click="undoPick({{ $pickResult['undo'] }})">↶ Undo</button>
                                @endif
                            </span>
                        @endif
                    </div>
                @endif
                <div class="ds-pk__sheet2" x-data="{ open: false }" x-bind:class="{ 'is-open': open }" wire:key="pk-sheet">
                    <span class="hidden" x-data="{ t: null, init() { this.t = setInterval(() => { if (! window.__dsBusy && document.visibilityState === 'visible') this.$wire.$refresh() }, 6000) }, destroy() { clearInterval(this.t) } }"></span> {{-- Part 141 --}}
                    <button type="button" class="ds-pk__peek" x-on:click="open = ! open">
                        <span class="ds-sa__grab"></span>
                        <span class="ds-pk__peekrow">
                            <span>
                                @if ($allPicked)
                                    <b>✓ All {{ $progress['total'] }} boxes picked</b><small>Bring them to the truck</small>
                                @elseif ($nextGroup)
                                    <b>Next: {{ $nextGroup['name'] }}</b><small>{{ $hereLeft }} {{ \Illuminate\Support\Str::plural('box', $hereLeft) }} here · {{ $allLeft }} left in all</small>
                                @else
                                    <b>{{ $allLeft }} left</b><small>The rest are marked not found</small>
                                @endif
                            </span>
                            <em x-text="open ? 'Hide ˅' : 'List ˄'">List ˄</em>
                        </span>
                        <span class="ds-pk__bar"><i style="width: {{ ($progress['total'] ?? 0) ? round(($progress['loaded'] ?? 0) / $progress['total'] * 100) : 0 }}%"></i></span>
                    </button>
                    @if ($allPicked)
                        <button type="button" class="ds-sa__primary ds-pk__goload" wire:click="goLoad">Go to Load truck</button>
                    @endif
                    <div class="ds-pk__list" x-show="open" x-cloak>
                        @foreach ($pickGroups as $g)
                            <div class="ds-pk__group" wire:key="pg-{{ md5($g['name']) }}">
                                <span class="ds-pk__gh"><b><i style="background: {{ $g['color'] }}"></i>{{ $g['name'] }}</b><small @class(['is-done' => $g['done'] >= $g['total']])>{{ $g['done'] }} of {{ $g['total'] }}</small></span>
                                <span class="ds-pk__boxes">
                                    @foreach ($g['boxes'] as $b)
                                        @if ($b['picked'])
                                            <span @class(['ds-pk__box', 'is-picked', 'is-mine' => $b['byId'] === auth()->id()]) title="Picked by {{ $b['by'] }}">✓ {{ $b['code'] }}<small>{{ $b['byId'] === auth()->id() ? 'you' : $b['by'] }}</small></span>
                                        @elseif ($b['missing'])
                                            <span class="ds-pk__box is-missing" title="Not found by {{ $b['missBy'] }}">? {{ $b['code'] }}<small>not found</small></span>
                                        @else
                                            <button type="button" @class(['ds-pk__box', 'is-combo' => $b['combo']]) wire:click="notFound({{ $b['id'] }})" wire:confirm="Can't find {{ $b['code'] }} in its place? Mark it not found.">{{ $b['code'] }}@if ($b['combo'])<small>combo</small>@endif</button>
                                        @endif
                                    @endforeach
                                </span>
                            </div>
                        @endforeach
                        <small class="ds-pk__foot">Scan each box you take. Tap a box you cannot find to mark it not found. Every phone on this trip sees the same list.</small>
                    </div>
                </div>
            @elseif ($bypass)
                <div class="ds-sa__sheet is-warn" wire:key="bypass-{{ $bypass['code'] }}">
                    <span class="ds-sa__grab"></span>
                    @if ($bypass['need'] === 'office')
                        <p class="ds-sa__msg"><b>{{ $bypass['title'] }}: office only.</b> Ask the office to allow {{ $bypass['code'] }}. Keep the box aside until they answer.</p>
                        <button type="button" class="ds-sa__primary" wire:click="askOffice">Ask the office</button>
                    @else
                        <span class="ds-sa__hit"><span><small class="ds-ld__kicker">{{ $bypass['title'] }} · load anyway</small><strong>{{ $bypass['code'] }}</strong></span></span>
                        <p class="ds-sa__msg"><b>Why? (the office sees this)</b></p>
                        <div class="ds-sx__reasons">@foreach ($bypassReasons as $r)<button type="button" wire:click="bypassWith(@js($r))">{{ $r }}</button>@endforeach</div>
                    @endif
                    <button type="button" class="ds-sa__secondary" wire:click="cancelBypass">Cancel</button>
                </div>
            @elseif (($status === 'success' || $addPhoto) && $box)
                <div @class(['ds-sa__sheet', 'is-ok' => ! $addPhoto, 'is-warn' => $addPhoto]) wire:key="ok-{{ $invoiceId }}-{{ $sessionScans }}{{ $addPhoto ? '-later' : '' }}">
                    <span class="ds-sa__grab"></span>
                    @if ($addPhoto)
                        {{-- Part 78 (board 117): verified before, the phone hung: add the photo now --}}
                        <div class="ds-sa__hit ds-ap">
                            <span class="ds-sa__mark is-warn">↺</span>
                            <span><strong>{{ $box->invoice }}</strong><small>{{ $message }}</small></span>
                        </div>
                        <p class="ds-ap__note">{{ $shots->isEmpty() ? 'No photo yet for this box.' : $shots->count().' '.\Illuminate\Support\Str::plural('photo', $shots->count()).' already.' }} Add one now: saved as the Unload photo, marked “added later”. Not counted again.</p>
                    @else
                    <div class="ds-sa__hit">
                        <span class="ds-sa__mark is-ok"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="3" stroke-linecap="round" stroke-linejoin="round"><path d="m5 12.5 4.5 4.5L19 7.5"/></svg></span>
                        <span><strong>{{ $box->invoice }}</strong><small>{{ $def['ok'] }}@if (preg_match('/ · (\d+) of (\d+)/', (string) $message, $sameM)) <b class="ds-which__of">{{ $sameM[1] }} of {{ $sameM[2] }} with this number</b>@endif</small></span>
                        @if ($boxSize && $boxSize['space'] != 1)<em class="ds-sa__size">{{ $boxSize['name'] }} · takes {{ \App\Support\BoxSizes::fmt($boxSize['space']) }} space</em>@elseif ($box->boxtype)<em>{{ $box->boxtype }}</em>@endif
                    </div>
                    @endif
                    @if ($this->mode === 'count')<p class="ds-sa__msg">{{ $message }}</p>@endif
                    @if (\App\Support\Chat\Chats::ready())
                        <a href="{{ \App\Filament\Scan\Pages\Chat::getUrl(['box' => $box->invoice]) }}" class="ds-sa__boxchat">💬 Chat tungkol sa box na ito</a>
                    @endif
                    @if ($route)
                        <div @class(['ds-sx__tile', 'is-truck' => ($route['kind'] ?? '') === 'truck']) style="--sx: {{ $route['color'] ?? '#1d6fb8' }}">
                            <small>{{ match ($route['kind'] ?? '') { 'truck' => 'Carry this box to', 'wrong' => 'Careful', default => 'Put this box in' } }}</small>
                            <strong @class([\App\Support\Boxes\Sections::codeSize(($route['kind'] ?? '') === 'truck' ? 'TR' : ($route['code'] ?? ''))])>{{ ($route['kind'] ?? '') === 'truck' ? 'TRUCK' : $route['code'] }}</strong>
                            <span>{{ ($route['kind'] ?? '') === 'truck' ? $route['name'].(! empty($route['plate']) ? ' · '.$route['plate'] : '') : $route['name'] }}</span>
                            @if (($route['kind'] ?? '') === 'truck')<em>✓ Already loaded on trip {{ $route['trip'] }}. No need to scan it again.</em>@endif
                            @if (! empty($route['why']))<em>{{ $route['why'] }}</em>@endif
                            {{-- Part 89 (board 124), shown on the phone too (Part 120b): which lane of the section --}}
                            @if (($route['kind'] ?? '') !== 'truck' && ! empty($route['lane']))<em style="font-weight: 900">{{ $route['lane'] === 'combo' ? '🟧 COMBO LANE' : '🟦 SINGLE LANE' }}</em>@endif
                            @if (! empty($route['pending']))<em>Then scan the QR on section {{ $route['code'] }}.</em>@endif
                            @if (! empty($route['spot']) && $route['spot'] !== 'skip')<em>✓ Spot {{ $route['spot'] }}</em>@elseif (($route['spot'] ?? null) === 'skip')<em>No spot · in section {{ $route['code'] }}</em>@endif
                        </div>
                        @if (! empty($route['spots']) && empty($route['spot']))
                            <span class="ds-sx__spoth">Spot? scan its QR, tap one, or skip</span>
                            <span class="ds-sx__spots">@foreach ($route['spots'] as $sp)<button type="button" wire:click="setSpot({{ $sp['id'] }})">{{ $sp['code'] }}</button>@endforeach</span>
                            <button type="button" class="ds-sx__skip" wire:click="setSpot">Skip · just section {{ $route['code'] }}</button>
                        @endif
                        @if (($route['kind'] ?? '') === 'truck')
                            <button type="button" class="ds-sx__link" wire:click="putInSection">Put in section instead</button>
                        @endif
                    @endif
                    @if ($hubTrip)
                        <div @class(['ds-ws__trip', 'is-new' => $hubTrip['kind'] === 'new', 'is-anyway' => $hubTrip['kind'] === 'anyway'])>
                            <small>{{ $hubTrip['kind'] === 'new' ? 'Trip full · goes on a new trip' : 'Goes on trip' }}</small>
                            <b class="ds-ws__to">→ {{ $hubTrip['trip'] }}</b>
                            <small>{{ $hubTrip['why'] }}</small>
                            @if ($hubTrip['kind'] === 'new' && ! empty($hubTrip['full']))
                                <button type="button" wire:click="hubAnyway" wire:loading.attr="disabled">Add anyway to {{ $hubTrip['full']['number'] }}</button>
                            @endif
                        </div>
                    @endif
                    @if ($setInfo)
                        <div @class(['ds-sx__set', 'is-'.$setInfo['kind']])>
                            <span><b>{{ $setInfo['name'] }}</b> · box {{ $setInfo['n'] }} of {{ $setInfo['of'] }}</span>
                            <span class="ds-sx__dots">@for ($i = 1; $i <= min(12, $setInfo['of']); $i++)<i @class(['is-on' => $i <= $setInfo['n']])></i>@endfor</span>
                            <small>{{ $setInfo['text'] }}</small>
                            @if (! empty($setInfo['rows']))
                                <ul class="ds-sx__setrows">@foreach ($setInfo['rows'] as $sr)<li><span>{{ $sr['i'] }}</span>{{ $sr['t'] }}</li>@endforeach</ul>
                            @endif
                            @foreach ($setInfo['add'] ?? [] as $sa)
                                <button type="button" class="ds-sx__setadd" wire:click="addSetBox({{ $sa['id'] }})">Bring {{ $sa['invoice'] }} from section {{ $sa['section'] ?? '?' }} · add to truck</button>
                            @endforeach
                        </div>
                    @endif
                    @if ($spot)
                        <div @class(['ds-ld__spot', 'is-'.$spot['zone'], 'is-sea' => ! empty($spot['hub'])])><strong>{{ ! empty($spot['hub']) ? 'Put at the '.mb_strtoupper(\App\Models\Maps\TripStop::ZONES[$spot['zone']] ?? $spot['zone']) : (\App\Models\Maps\TripStop::ZONES[$spot['zone']] ?? '') }}</strong><span>{{ ! empty($spot['hub']) ? $spot['hub'].' (stop '.$spot['stop'].')' : 'Stop '.$spot['stop'] }} · {{ ['front' => 'deep inside, next to the cab', 'middle' => 'in the middle', 'back' => 'near the door'][$spot['zone']] ?? '' }}</span></div>
                    @endif
                    <div class="ds-sa__who">
                        <span>{{ mb_strtoupper(mb_substr($box->receiver_name ?? '?', 0, 2)) }}</span>
                        <span><strong>{{ \Illuminate\Support\Str::title($box->receiver_name) }}</strong><small>{{ collect([$box->receiver_barangay, $box->receiver_city, $this->mode === 'unload' ? $box->receiver_province : null])->filter()->map(fn ($p) => \Illuminate\Support\Str::title($p))->join(', ') }}</small></span>
                    </div>
                    @if ($this->mode === 'unload' && ! $addPhoto && \App\Support\Boxes\LabelChecks::ready())
                        @if ($labelOpen)
                            <div class="ds-lc" wire:key="lc-{{ $invoiceId }}">
                                <b>What is different on the box?</b>
                                <small>System says: {{ \Illuminate\Support\Str::title($box->receiver_name) }} · {{ collect([$box->receiver_city, $box->receiver_province])->filter()->map(fn ($p) => \Illuminate\Support\Str::title($p))->join(', ') ?: 'no city' }}</small>
                                <span class="ds-lc__kinds">
                                    @foreach (\App\Models\Boxes\BoxLabelCheck::KINDS as $k => $l)
                                        <button type="button" wire:click="setLabelKind('{{ $k }}')" @class(['is-on' => $labelKind === $k])>{{ $l }}</button>
                                    @endforeach
                                </span>
                                @if ($labelKind !== 'place')
                                    <input type="text" wire:model="labelName" placeholder="Name on the box" aria-label="Name on the box">
                                    @error('labelName')<small class="ds-lc__err">{{ $message }}</small>@enderror
                                @endif
                                @if ($labelKind !== 'name')
                                    <span class="ds-lc__two"><input type="text" wire:model="labelCity" placeholder="City on the box" aria-label="City on the box"><input type="text" wire:model="labelProvince" placeholder="Province on the box" aria-label="Province on the box"></span>
                                    @error('labelCity')<small class="ds-lc__err">{{ $message }}</small>@enderror
                                @endif
                                <small class="ds-lc__hint">Take a photo of the label with the photo buttons below{{ $this->photoRequired() ? ' (required)' : ' (optional)' }}.</small>
                                <button type="button" class="ds-sa__primary ds-lc__go" wire:click="saveLabel">Put in Check address</button>
                                <button type="button" class="ds-lc__cancel" wire:click="cancelLabel">Cancel</button>
                            </div>
                        @elseif ($labelSent)
                            <p class="ds-lc__sent">✓ Office told: the label on this box is different.</p>
                        @else
                            <button type="button" class="ds-lc__open" wire:click="openLabel">Box says different</button>
                        @endif
                    @endif
                    {{-- Part 66: put on hold from the phone --}}
                    @if (\App\Support\Boxes\Holds::ready() && in_array($this->mode, ['unload', 'ship_receive', 'truck_receive'], true) && $status === 'success')
                        @if ($holdOpen)
                            <div class="ds-lc ds-hd" wire:key="hd-{{ $invoiceId }}">
                                <b>⏸ Put on hold</b>
                                <small>Customer or office asked. All boxes of this customer go on hold.</small>
                                <span class="ds-hd__types">
                                    @foreach ($this->holdTypes() as $t)
                                        <button type="button" wire:click="$set('holdType', {{ $t->id }})" @class(['is-on' => $holdType === $t->id])>{{ $t->issue_type }}</button>
                                    @endforeach
                                </span>
                                @error('holdType')<small class="ds-lc__err">{{ $message }}</small>@enderror
                                <label class="ds-hd__row"><span>Until</span><input type="date" wire:model="holdUntil" min="{{ now()->toDateString() }}" aria-label="Until"><small>empty: until released</small></label>
                                {{-- Part 73 (board 110): the same big camera as Unload; one photo at a time, up to 5 --}}
                                @if ($holdPhotos)
                                    <span class="ds-hd__shots">
                                        @foreach ($holdPhotos as $i => $hp)
                                            <span class="ds-hd__shot" wire:key="hp-{{ $i }}">@if (method_exists($hp, 'temporaryUrl'))<img src="{{ $hp->temporaryUrl() }}" alt="Hold photo {{ $i + 1 }}">@endif<button type="button" wire:click="removeHoldPhoto({{ $i }})" aria-label="Remove photo {{ $i + 1 }}">✕</button></span>
                                        @endforeach
                                    </span>
                                @endif
                                <div x-data="{ busy: false,
                                        async take() {
                                            if (this.busy) return;
                                            if (! window.dsTakePhoto) { this.$refs.file.value = ''; return this.$refs.file.click(); }
                                            this.busy = true;
                                            const f = await window.dsTakePhoto({ title: @js(($box->invoice ?? '').' · Hold · '.(count($holdPhotos) + 1).' of 5'), count: {{ count($holdPhotos) }}, auto: {{ (int) \App\Models\AppSetting::get('photos.auto_use', 3) }}, blurLimit: {{ (int) \App\Models\AppSetting::get('photos.blur_limit', 60) }} });
                                            if (! f) { this.busy = false; return; }
                                            const out = window.dsShrinkPhoto ? await window.dsShrinkPhoto(f) : f;
                                            $wire.upload('holdShot', out, () => $wire.addHoldShot().then(() => { this.busy = false }), () => { this.busy = false });
                                        } }">
                                    <input type="file" accept="image/*" capture="environment" x-ref="file" class="hidden" x-on:change="const f = $event.target.files[0]; if (f) { busy = true; $wire.upload('holdShot', f, () => $wire.addHoldShot().then(() => { busy = false }), () => { busy = false }) }">
                                    @if (count($holdPhotos) < 5)
                                        <button type="button" class="ds-hd__cam" x-on:click="take()" x-bind:disabled="busy"><span x-show="! busy">📷 Take photo ({{ count($holdPhotos) }}/5)</span><span x-show="busy" x-cloak>Uploading…</span></button>
                                        <small class="ds-hd__camtip">Big camera, same as Unload · tap to focus</small>
                                    @endif
                                </div>
                                @error('holdPhotos')<small class="ds-lc__err">{{ $message }}</small>@enderror
                                <input type="text" wire:model="holdNote" placeholder="Note · e.g. back on Dec 20" aria-label="Note">
                                <button type="button" class="ds-sa__primary ds-lc__go" wire:click="saveHold" wire:target="saveHold,holdPhotos" wire:loading.attr="disabled">Save · put on hold</button>
                                <button type="button" class="ds-lc__cancel" wire:click="cancelHold">Cancel</button>
                            </div>
                        @elseif (! \App\Support\Boxes\Holds::of($invoiceId) && $this->holdTypes()->isNotEmpty() && ! $labelOpen)
                            <button type="button" class="ds-lc__open ds-hd__open" wire:click="openHold">⏸ Put on hold</button>
                        @endif
                    @endif
                    @if ($needPhoto)
                        <p @class(['ds-lc__need', 'is-nag' => $photoNag > 0]) wire:key="need-{{ $photoNag }}">📷 A photo of this box is required. Take one, then scan the next box.</p>
                    @endif

                    @if ($this->photosOn())
                        @php($ci = max(0, (int) array_search($condition ?? 'good', $condOrder, true)))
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
                             x-data="{ rendered: @js($shots->pluck('id')->all()), inv: {{ (int) $box->id }}, code: @js($box->invoice), busy: false, msg: null,
                                mine() { return window.dsPhotos ? window.dsPhotos.of(this.inv).filter((i) => ! this.rendered.includes(i.serverId)) : [] },
                                info() { return { invoiceId: this.inv, code: this.code, condition: $wire.condition, note: $wire.note, url: @js(route('scan.box-photo')) } },
                                async here() {
                                    if (this.busy) return; this.busy = true; this.msg = null;
                                    // Part 72 (board 108): the big camera over everything; the photo is taken only on the white button
                                    if (! window.dsPhotoCam) { this.busy = false; return this.app(); }
                                    const cond = { good: 'Good', damaged: 'Damaged', wet: 'Wet', open: 'Open' }[$wire.condition] || '';
                                    for (;;) {
                                        const f = await window.dsPhotoCam.open({ title: this.code + (cond ? ' · ' + cond : ''), count: this.mine().length + this.rendered.length });
                                        if (! f) { this.msg = 'Not saved. Tap Take photo again.'; break; }
                                        // Board 68: the photo big first · sharpness check · Retake or Use photo (used by itself only when sharp)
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
                            <p class="ds-snap__note" x-text="msg || (mine().length ? 'Uploads in the back. You can scan the next box now.' : (['damaged', 'wet', 'open'].includes($wire.condition) ? 'Damaged: take a photo. Camera app for a close-up with flash.' : (@js((bool) $needPhoto) ? 'Photo required · Take photo opens the big camera: aim, tap to focus, then the white button. More photos are fine.' : 'Photo optional · Take photo opens the big camera: aim, tap to focus, then the white button.')))"></p>

                        </div>
                        {{-- Part 72: a photo that is not Good made an Invoice issue --}}
                        <span class="hidden" x-data x-on:ds-photo-issue.window="$wire.$refresh()"></span>
                            @if (\App\Support\Boxes\DamageIssues::ready() && ($madeIssue = \App\Models\Invoiceissue::where('invoice_id', $box->id)->where('source', 'like', 'scan:%')->where('created_at', '>=', now()->subDay())->latest('id')->first()))
                                <p class="ds-snap__issue">→ Invoice issue made · {{ $madeIssue->boxissue?->issue_type ?? 'issue' }} · the office is told</p>
                                {{-- Part 75 (board 112): the damage email to the consolidator --}}
                                @if ($mailLine = \App\Support\Mail\DamageEmails::pendingFor($box->id))
                                    <p class="ds-snap__mail">{{ $mailLine }}<small>Photos you add now go in the same email.</small></p>
                                @endif
                            @endif
                    @endif
                    <button type="button" @class(['ds-sa__primary', 'is-light' => $this->photosOn() && ! $needPhoto]) wire:click="dismiss">{{ $needPhoto ? 'Take a photo first' : 'Scan next box' }}</button>
                </div>
            @elseif ($status === 'success' && $route)
                <div class="ds-sa__sheet is-ok" wire:key="placed-{{ $sessionScans }}">
                    <span class="ds-sa__grab"></span>
                    <div class="ds-sx__tile" style="--sx: {{ $route['color'] ?? '#1d6fb8' }}"><small>Saved in</small><strong>{{ $route['code'] }}</strong><span>{{ $route['name'] }}</span></div>
                    <p class="ds-sa__msg">{{ $message }}</p>
                    <button type="button" class="ds-sa__primary" wire:click="dismiss">Scan next box</button>
                </div>
            @elseif ($status === 'warning' && $wrongHub)
                <div class="ds-sa__sheet is-bad" wire:key="wronghub-{{ $sessionScans }}-{{ $wrongHub['code'] }}">
                    <span class="ds-sa__grab"></span>
                    <div class="ds-sa__hit is-shake">
                        <span class="ds-sa__mark is-bad">⛔</span>
                        <span><small class="ds-ld__kicker">{{ ['city' => 'Other city', 'wh' => 'Not for '.($wrongHub['trip'] ?? ''), 'full' => 'Truck full', 'hub' => 'Not for this trip'][$wrongHub['kind'] ?? ''] ?? 'Wrong hub' }}</small><strong>{{ ($wrongHub['kind'] ?? null) === 'full' ? $wrongHub['code'].' does not fit' : $wrongHub['code'].' is for '.$wrongHub['for'] }}</strong></span>
                    </div>
                    @if (($wrongHub['kind'] ?? null) === 'full')
                        <p class="ds-sa__msg">{{ $wrongHub['for'] }}. This box takes {{ $wrongHub['space'] }} space: it waits for the next {{ $wrongHub['province'] }} trip. Put it back{{ $wrongHub['section'] !== '—' ? ' in section '.$wrongHub['section'] : '' }}.</p>
                        <button type="button" class="ds-sa__primary" wire:click="dismiss">OK, put it back</button>
                        <button type="button" class="ds-sa__secondary" wire:click="loadAnyway">It still fits · load anyway</button>
                    @elseif (($wrongHub['kind'] ?? null) === 'wh')
                        <p class="ds-sa__msg">{{ $wrongHub['for'] }} is delivered from {{ $wrongHub['home'] }}. Not loaded: it stays here{{ $wrongHub['section'] !== '—' ? ', section '.$wrongHub['section'] : '' }}.</p>
                        <button type="button" class="ds-sa__primary" wire:click="dismiss">OK, put it back</button>
                        <button type="button" class="ds-sa__secondary" wire:click="loadAnyway">The office says load it</button>
                    @elseif (($wrongHub['kind'] ?? null) === 'hub')
                        <p class="ds-sa__msg">{{ $wrongHub['for'] }} goes {{ str_contains($wrongHub['home'], 'own trucks') ? 'with '.$wrongHub['home'] : 'to '.$wrongHub['home'] }}. Not loaded on {{ $wrongHub['trip'] }}: put it back{{ $wrongHub['section'] !== '—' ? ' in section '.$wrongHub['section'] : '' }}.</p>
                        <button type="button" class="ds-sa__primary" wire:click="dismiss">OK, put it back</button>
                        <button type="button" class="ds-sa__secondary" wire:click="loadAnyway">Deliver it on this trip anyway</button>
                    @elseif (($wrongHub['kind'] ?? null) === 'city')
                        <p class="ds-sa__msg">This trip goes to {{ $wrongHub['trip'] }}. Not loaded. Put it back in section {{ $wrongHub['section'] }}; it goes on a trip to its own city.</p>
                        <button type="button" class="ds-sa__primary" wire:click="dismiss">OK, put it back</button>
                        <button type="button" class="ds-sa__secondary" wire:click="loadAnyway">Add it to this trip anyway</button>
                    @else
                    <p class="ds-sa__msg">This trip goes to {{ $wrongHub['trip'] }}. Not loaded. Put it back in section {{ $wrongHub['section'] }} and tell the office.</p>
                    <button type="button" class="ds-sa__primary" wire:click="dismiss">OK, put it back</button>
                    <button type="button" class="ds-sa__secondary" wire:click="loadAnyway">The office says load it</button>
                    @endif
                </div>
            @elseif ($status === 'warning' && $early)
                <div class="ds-sa__sheet is-warn" wire:key="early-{{ $sessionScans }}-{{ $early['code'] }}">
                    <span class="ds-sa__grab"></span>
                    <div class="ds-sa__hit">
                        <span class="ds-sa__mark is-warn">!</span>
                        <span><small class="ds-ld__kicker">Too early</small><strong>{{ $early['code'] }} is for stop {{ $early['stop'] }}{{ $early['place'] ? ' ('.$early['place'].')' : '' }}</strong></span>
                    </div>
                    <p class="ds-sa__msg">It's delivered earlier, so it goes in later, {{ $early['zone'] === 'back' ? 'at the door' : 'in the middle' }}. Put it aside and load stop {{ $early['nextStop'] }} now.</p>
                    <button type="button" class="ds-sa__primary" wire:click="dismiss">OK, put aside</button>
                    <button type="button" class="ds-sa__secondary" wire:click="loadAnyway">Load it anyway</button>
                </div>
            @elseif ($status === 'warning')
                <div class="ds-sa__sheet is-warn" wire:key="warn-{{ $sessionScans }}-{{ md5($message) }}">
                    <span class="ds-sa__grab"></span>
                    <div class="ds-sa__hit">
                        <span class="ds-sa__mark is-warn">!</span>
                        <span><strong>{{ $box?->invoice ?? 'Check this box' }}</strong><small>{{ $message }}</small></span>
                    </div>
                    <button type="button" class="ds-sa__secondary" wire:click="dismiss">OK, scan next</button>
                </div>
            @elseif ($status === 'danger')
                <div class="ds-sa__sheet is-bad" wire:key="bad-{{ $sessionScans }}-{{ md5($message) }}">
                    <span class="ds-sa__grab"></span>
                    <div class="ds-sa__hit is-shake">
                        <span class="ds-sa__mark is-bad"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="3" stroke-linecap="round"><path d="M6 6l12 12M18 6 6 18"/></svg></span>
                        <span><strong>{{ $missing ?? $box?->invoice ?? 'Wrong box' }}</strong><small>Not on this {{ $def['kind'] }}</small></span>
                    </div>
                    <p class="ds-sa__msg">{{ $message }}</p>
                    @if ($missing && $this->mode === 'unload')
                        {{-- Part 78 (board 117): big camera + note; the email goes to the container's consolidator --}}
                        @if (! $unmOpen)
                            <button type="button" class="ds-sa__primary" wire:click="openUnm">📦 Record as unmanifested</button>
                        @else
                            @php($unmCon = ($unmC = \App\Models\Container::query()->find($this->choice)) && $unmC->consolidator_id ? \App\Models\Consolidator::whereKey($unmC->consolidator_id)->value('company_name') : null)
                            <div class="ds-lc ds-hd ds-um" wire:key="um-{{ $missing }}">
                                <b>Unmanifested box {{ $missing }}</b>
                                <small>{{ $unmC?->container_no }}{{ $unmCon ? ' · email goes to '.$unmCon.' (the container\'s consolidator)' : ' · no consolidator on this container: recorded, no email' }}</small>
                                @if ($unmPhotos)
                                    <span class="ds-hd__shots">
                                        @foreach ($unmPhotos as $i => $up)
                                            <span class="ds-hd__shot" wire:key="up-{{ $i }}">@if (method_exists($up, 'temporaryUrl'))<img src="{{ $up->temporaryUrl() }}" alt="Photo {{ $i + 1 }}">@endif<button type="button" wire:click="removeUnmPhoto({{ $i }})" aria-label="Remove photo {{ $i + 1 }}">✕</button></span>
                                        @endforeach
                                    </span>
                                @endif
                                <div x-data="{ busy: false,
                                        async take() {
                                            if (this.busy) return;
                                            if (! window.dsTakePhoto) { this.$refs.file.value = ''; return this.$refs.file.click(); }
                                            this.busy = true;
                                            const f = await window.dsTakePhoto({ title: @js($missing.' · Unmanifested · '.(count($unmPhotos) + 1)), note: 'The label first, then the box', count: {{ count($unmPhotos) }}, auto: {{ (int) \App\Models\AppSetting::get('photos.auto_use', 3) }}, blurLimit: {{ (int) \App\Models\AppSetting::get('photos.blur_limit', 60) }} });
                                            if (! f) { this.busy = false; return; }
                                            const out = window.dsShrinkPhoto ? await window.dsShrinkPhoto(f) : f;
                                            $wire.upload('unmShot', out, () => $wire.addUnmShot().then(() => { this.busy = false }), () => { this.busy = false });
                                        } }">
                                    <input type="file" accept="image/*" capture="environment" x-ref="file" class="hidden" x-on:change="const f = $event.target.files[0]; if (f) { busy = true; $wire.upload('unmShot', f, () => $wire.addUnmShot().then(() => { busy = false }), () => { busy = false }) }">
                                    @if (count($unmPhotos) < 8)
                                        <button type="button" class="ds-hd__cam" x-on:click="take()" x-bind:disabled="busy"><span x-show="! busy">📷 Take photo ({{ count($unmPhotos) }})</span><span x-show="busy" x-cloak>Uploading…</span></button>
                                        <small class="ds-hd__camtip">Big camera · photo of the label first</small>
                                    @endif
                                </div>
                                @error('unmPhotos')<small class="ds-lc__err">{{ $message }}</small>@enderror
                                <textarea wire:model="unmNote" rows="2" maxlength="500" placeholder="Note · e.g. label torn, no sticker" aria-label="Note"></textarea>
                                <button type="button" class="ds-sa__primary ds-lc__go" wire:click="saveUnm" wire:loading.attr="disabled" wire:target="saveUnm">Save</button>
                            </div>
                        @endif
                    @endif
                    <button type="button" class="ds-sa__secondary" wire:click="dismiss">Keep it aside, scan next</button>
                </div>
            @endif
        </section>
    @endif

    {{-- ============================== done ============================== --}}
    @if ($screen === 'done' && $def)
        <section class="ds-sa__screen ds-sa__done" wire:key="done">
            <span class="ds-sa__ring is-big">
                <svg viewBox="0 0 110 110"><circle cx="55" cy="55" r="48" class="is-track"/><circle cx="55" cy="55" r="48" class="is-fill is-ok" style="stroke-dasharray: 302; stroke-dashoffset: {{ $ring($progress['loaded'] ?? 0, $progress['total'] ?? 0, 302) }}"/></svg>
                <span><i><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.6" stroke-linecap="round" stroke-linejoin="round"><path d="m5 12.5 4.5 4.5L19 7.5"/></svg></i></span>
            </span>
            @php($complete = ($progress['total'] ?? 0) > 0 && ($progress['loaded'] ?? 0) >= $progress['total'])
            <h2>{{ $complete ? $def['done'] : ($progress['loaded'] ?? 0).' of '.($progress['total'] ?? 0).' scanned' }}</h2>
            <p>{{ $target['name'] ?? '' }}{{ ! empty($target['sub']) ? ' · '.$target['sub'] : '' }}</p>
            <div class="ds-sa__totals">
                <span><strong>{{ $sessionScans }}</strong><small>scanned now</small></span>
                <span><strong>{{ $today['photos'] }}</strong><small>photos today</small></span>
                <span><strong class="is-bad">{{ $today['problems'] }}</strong><small>problems today</small></span>
            </div>
            <p class="ds-sa__note">{{ $complete ? 'Everything on this '.$def['kind'].' is scanned. The office sees it right away.' : 'You can come back and finish later; every scan is already saved.' }}</p>
            @if ($topUp && $topUp['room'] >= 1)
                <div class="ds-sx__topup">
                    <strong>Room for about {{ \App\Support\BoxSizes::fmt($topUp['room']) }} more on the truck</strong>
                    @forelse ($topUp['boxes'] as $tb)
                        <div class="ds-sx__toprow" wire:key="tu-{{ $tb['id'] }}">
                            <span><b>{{ $tb['invoice'] }} · {{ $tb['name'] }}</b><small>{{ $tb['place'] }}{{ $tb['section'] ? ' · section '.$tb['section'] : '' }}{{ $tb['space'] != 1 ? ' · takes '.\App\Support\BoxSizes::fmt($tb['space']) : '' }}</small></span>
                            <button type="button" wire:click="topUpAdd({{ $tb['id'] }})">Add</button>
                        </div>
                    @empty
                        <small>No waiting boxes for these provinces.</small>
                    @endforelse
                    <small>Waiting boxes for the same provinces, oldest and priority first. Add one, then scan it onto the truck.</small>
                </div>
            @endif
            @if ($receiveResult)
                <div class="ds-sx__open">
                    <strong>{{ $receiveResult['got'] }} of {{ $receiveResult['of'] }} boxes received</strong>
                    @if (count($receiveResult['missing']))
                        <span>{{ $receiveResult['of'] - $receiveResult['got'] }} not scanned:</span>
                        @foreach ($receiveResult['missing'] as $rm)
                            <span class="ds-sx__miss"><span>{{ $rm['code'] }} <small>{{ $rm['sub'] }}</small></span></span>
                        @endforeach
                        <small>Look in the truck once more. Found it? Keep scanning.</small>
                    @else
                        <span>✓ Every box arrived.</span>
                    @endif
                    @if ($receiveResult['finished'])
                        <span>✓ Receiving finished.</span>
                    @else
                        <button type="button" class="ds-sa__secondary" wire:click="finishReceiving" wire:confirm="Finish receiving? Boxes not scanned get a Missing box issue each.">Finish receiving{{ ! empty($receiveResult['next']) ? ' · pass on to '.$receiveResult['next'] : '' }}</button>
                    @endif
                </div>
            @endif
            @if ($countResult)
                <div class="ds-sx__open">
                    <strong>{{ isset($countResult['title']) ? $countResult['code'].' · '.$countResult['title'] : 'Section '.$countResult['code'] }}: {{ $countResult['found'] }} found{{ $countResult['moved'] ? ' · '.$countResult['moved'].' moved in' : '' }}</strong>
                    @if (! empty($countResult['needs']))
                        <span>{{ count($countResult['needs']) }} saved for the office: {{ collect($countResult['needs'])->take(6)->map(fn ($n) => $n['code'].' ('.$n['kind'].')')->join(', ') }}{{ count($countResult['needs']) > 6 ? '…' : '' }}</span>
                    @endif
                    @if (count($countResult['missing']))
                        <span>{{ count($countResult['missing']) }} missing: {{ implode(', ', array_slice($countResult['missing'], 0, 12)) }}{{ count($countResult['missing']) > 12 ? '…' : '' }}</span>
                    @else
                        <span>✓ Nothing missing.</span>
                    @endif
                    <button type="button" class="ds-sa__secondary" wire:click="closeCount" wire:confirm="Close the count{{ isset($countResult['title']) ? '' : ' of section '.$countResult['code'] }}?">Close the count</button>
                </div>
            @endif
            @php($sameSets = collect($openSets)->filter(fn ($o) => count($o['missing']))->values())
            @php($otherSets = collect($openSets)->filter(fn ($o) => count($o['other'] ?? []))->values())
            @if ($sameSets->isNotEmpty())
                @if ($noReason)<p class="ds-sx__stop">⚠ {{ $noReason }} {{ $noReason === 1 ? 'customer has' : 'customers have' }} boxes left behind. You can still go: the office is told when the container is sealed.</p>@endif
                <div class="ds-sx__open">
                    <strong>{{ $sameSets->count() }} {{ $sameSets->count() === 1 ? 'customer is' : 'customers are' }} missing boxes</strong>
                    @foreach ($sameSets as $os)
                        <div class="ds-sx__openrow" wire:key="os-{{ $os['key'] }}">
                            <span><b>{{ $os['name'] }}</b> · {{ $os['have'] }} of {{ $os['of'] }} on the truck</span>
                            @foreach ($os['missing'] as $mb)
                                <span class="ds-sx__miss"><span>{{ $mb['invoice'] }} <small>{{ $mb['where'] }}</small></span>
                                    <span class="ds-sx__why">@foreach ($splitReasons as $rk => $rl)<button type="button" wire:click="splitReason({{ $mb['id'] }}, '{{ $rk }}')" @class(['is-on' => $mb['reason'] === $rk])>{{ $rl }}</button>@endforeach</span>
                                </span>
                            @endforeach
                        </div>
                    @endforeach
                    <small>Find the boxes, or pick why each one stays behind. The office sees it on the trip.</small>
                </div>
            @endif
            {{-- Part 103 (board 139): another batch: info only, no reason needed --}}
            @foreach ($otherSets as $os)
                <p wire:key="oth-{{ $os['key'] }}" style="margin: .4rem 0 0; padding: .6rem .8rem; border-radius: .9rem; background: rgb(29 111 184 / .18); font-size: .9rem">ℹ <b>{{ $os['name'] }}</b>: {{ collect($os['other'])->pluck('invoice')->implode(', ') }} · other batch{{ collect($os['other'])->pluck('container')->filter()->unique()->isNotEmpty() ? ' ('.collect($os['other'])->pluck('container')->filter()->unique()->implode(', ').')' : '' }}. No reason needed.</p>
            @endforeach
            <button type="button" class="ds-sa__primary" wire:click="pick({{ $choice }})">Keep scanning</button>
            <button type="button" class="ds-sa__secondary" wire:click="home">Back to start</button>
        </section>
    @endif
</div>
<x-filament-actions::modals />
</x-filament-panels::page>
DISPATCH_FILE_END_2

# ---------------------------------------------------------------- resources/views/filament/scan/home-tiles-3d.blade.php
mkdir -p 'resources/views/filament/scan'
cat > 'resources/views/filament/scan/home-tiles-3d.blade.php' <<'DISPATCH_FILE_END_3'
{{--
    Part 146 (boards 168, 168c): the Home tiles of the Scan app in 3D. Looks only: same tiles, counts and taps.
    Dark (default) = glass cards with a tilted glowing icon; Light = soft "clay" cards with a raised icon block.
    Hover (mouse) lifts a card; a tap presses it in. No motion when the phone asks for reduced motion.
--}}
<style>
    .ds-sh__grid .ds-sh__tile { border-radius: 1.35rem; padding: 0.95rem; background: linear-gradient(160deg, rgb(255 255 255 / .14), rgb(255 255 255 / .04)); box-shadow: inset 0 0 0 1px rgb(255 255 255 / .12), 0 14px 28px rgb(0 0 0 / .35); transition: transform .18s ease, box-shadow .18s ease, filter .18s ease; animation: ds-tile-in .35s ease both; -webkit-tap-highlight-color: transparent; }
    .ds-sh__grid .ds-sh__tile.is-done { background: linear-gradient(160deg, rgb(255 255 255 / .08), rgb(255 255 255 / .02)); }
    .ds-sh__grid .ds-sh__chip { width: 2.9rem; height: 2.9rem; border-radius: 0.95rem; color: #fff; background: linear-gradient(145deg, var(--c), color-mix(in srgb, var(--c) 60%, #000)); box-shadow: inset 0 0 0 1px rgb(255 255 255 / .25), 0 8px 18px color-mix(in srgb, var(--c) 45%, transparent); transform: perspective(200px) rotateX(10deg); transition: transform .18s ease; }
    .ds-sh__grid .ds-sh__badge.is-on { box-shadow: 0 0 14px color-mix(in srgb, var(--c) 60%, transparent); }
    .ds-sh__grid .ds-sh__tile.is-done .ds-sh__chip { filter: saturate(.55); }

    html[data-app-theme="light"] .ds-sh__grid .ds-sh__tile { background: linear-gradient(160deg, #ffffff, color-mix(in srgb, var(--c) 12%, #ffffff)); box-shadow: 0 6px 0 color-mix(in srgb, var(--c) 18%, #e8edf2), 0 12px 22px rgb(14 36 51 / .10), inset 0 1px 0 #ffffff; }
    html[data-app-theme="light"] .ds-sh__grid .ds-sh__tile.is-done { background: linear-gradient(160deg, #ffffff, #f3f6f9); box-shadow: 0 6px 0 #e8edf2, 0 12px 22px rgb(14 36 51 / .08), inset 0 1px 0 #ffffff; }
    html[data-app-theme="light"] .ds-sh__grid .ds-sh__chip { background: linear-gradient(145deg, var(--c), color-mix(in srgb, var(--c) 80%, #000)); box-shadow: 0 5px 0 color-mix(in srgb, var(--c) 45%, transparent), 0 10px 18px color-mix(in srgb, var(--c) 30%, transparent), inset 0 2px 0 rgb(255 255 255 / .45); transform: translateY(-2px); }
    html[data-app-theme="light"] .ds-sh__grid .ds-sh__badge.is-on { box-shadow: 0 3px 0 color-mix(in srgb, var(--c) 55%, #000), inset 0 1px 0 rgb(255 255 255 / .5); }

    .ds-sh__grid .ds-sh__tile:active { transform: translateY(5px) scale(.97); box-shadow: 0 1px 0 rgb(14 36 51 / .12); filter: brightness(.96); }
    @media (hover: hover) {
        .ds-sh__grid .ds-sh__tile:hover { transform: perspective(600px) translateY(-6px) rotateX(5deg); filter: brightness(1.04); }
        .ds-sh__grid .ds-sh__tile:hover .ds-sh__chip { transform: translateY(-4px) rotate(-6deg) scale(1.06); }
        .ds-sh__grid .ds-sh__tile:active { transform: translateY(5px) scale(.97); }
    }
    @keyframes ds-tile-in { from { opacity: 0; transform: translateY(8px); } }
    @media (prefers-reduced-motion: reduce) {
        .ds-sh__grid .ds-sh__tile, .ds-sh__grid .ds-sh__chip { animation: none; transition: none; }
        .ds-sh__grid .ds-sh__tile:hover, .ds-sh__grid .ds-sh__tile:active, .ds-sh__grid .ds-sh__tile:hover .ds-sh__chip { transform: none; }
    }
</style>
DISPATCH_FILE_END_3

# ---------------------------------------------------------------- tests/Feature/HomeTilesMapAppPart145Test.php
mkdir -p 'tests/Feature'
cat > 'tests/Feature/HomeTilesMapAppPart145Test.php' <<'DISPATCH_FILE_END_4'
<?php

/** Part 145: Map app · Change next to Sign out in the Driver app. Part 146: Scan app Home tiles in 3D, all the same size. */
it('shows the saved map app with Change next to Sign out, and the stops list follows it', function () {
    $app = file_get_contents(resource_path('views/filament/delivery/pages/driver-app.blade.php'));
    $stops = file_get_contents(resource_path('views/filament/delivery/partials/stops.blade.php'));
    expect($app)->toContain("'Map app: ' + (names[app] || app) + ' · Change'")->toContain("new CustomEvent('ds-nav-forget')")
        ->and($stops)->toContain('x-on:ds-nav-forget.window="app = null"')->toContain("new CustomEvent('ds-nav-saved'");
});

it('styles the Scan app Home tiles in 3D for Light and Dark, with no wide tile', function () {
    $css = file_get_contents(resource_path('views/filament/scan/home-tiles-3d.blade.php'));
    $home = file_get_contents(resource_path('views/filament/scan/app.blade.php'));
    expect($css)->toContain('html[data-app-theme="light"] .ds-sh__grid .ds-sh__tile')->toContain('@media (hover: hover)')->toContain('prefers-reduced-motion')
        ->and($home)->toContain("@include('filament.scan.home-tiles-3d')")->toContain('$wide = false;');
});
DISPATCH_FILE_END_4

# ---------------------------------------------------------------- tests/Feature/SortTripsPart56Test.php
mkdir -p 'tests/Feature'
cat > 'tests/Feature/SortTripsPart56Test.php' <<'DISPATCH_FILE_END_5'
<?php

use App\Filament\Scan\Pages\ScanApp;
use App\Filament\Scan\Pages\SortTrips;
use App\Filament\Warehouse\Pages\PlanTrips;
use App\Filament\Warehouse\Pages\SortLive;
use App\Models\Deliverylog;
use App\Models\Invoice;
use App\Models\Tripinvoice;
use App\Models\Truck;
use App\Models\User;
use App\Models\Warehouse;
use App\Models\Warehouses\SortScan;
use App\Models\Warehouses\WarehouseRoute;
use App\Services\TripAssignment;
use App\Support\Warehouses\RoutePlan;
use App\Support\Warehouses\Routes;
use App\Support\Warehouses\SortAi;
use App\Support\Warehouses\Sorter;
use Database\Seeders\DemoSeeder;
use Filament\Facades\Filament;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Illuminate\Support\Facades\Cache;
use Illuminate\Support\Facades\DB;
use Livewire\Livewire;

uses(RefreshDatabase::class);

beforeEach(function () {
    $this->seed(DemoSeeder::class);
    Routes::forget();
    Cache::flush();
    $this->wh = Warehouse::firstOrFail();
    $this->user = User::where('email', 'warehouse@example.com')->firstOrFail();
    $this->user->forceFill(['warehouse_id' => $this->wh->id])->save();
    $this->actingAs($this->user);
    Filament::setCurrentPanel(Filament::getPanel('warehouse'));
    Invoice::query()->update(['is_assigned' => true]);
    Truck::query()->update(['is_assigned' => false, 'is_active' => true]);
    DB::table('hub_areas')->delete();
    $trucks = Truck::where('logistichub_id', $this->user->logistichub_id)->orderBy('id')->get();
    $this->t1 = $trucks[0];
    $this->t2 = $trucks[1] ?? $trucks[0];
    $base = Invoice::firstOrFail();
    $n = 0;
    $this->box = function (string $prov, string $city, ?string $no = null, array $more = []) use ($base, &$n) {
        $n++;
        $i = $base->replicate();
        $i->forceFill(array_merge(['invoice' => $no ?? 'S'.str_pad((string) $n, 5, '0', STR_PAD_LEFT), 'receiver_province' => $prov, 'receiver_city' => $city, 'is_verified' => true,
            'is_assigned' => false, 'wh_is_assigned' => false, 'is_delivered' => false, 'warehouse_id' => $this->wh->id, 'boxtype' => 'Regular',
            'receiver_name' => 'Customer '.$n, 'receiver_mobile_no' => '0917'.str_pad((string) $n, 7, '0', STR_PAD_LEFT), 'set_key' => null], $more))->save();

        return $i->fresh();
    };
    $this->south = Routes::save($this->wh->id, null, ['name' => 'MM-South', 'color' => '#2fb36b', 'days' => [], 'truck_id' => $this->t1->id], $this->user);
    $this->cav = Routes::save($this->wh->id, null, ['name' => 'Cavite', 'color' => '#f59e0b', 'days' => [], 'truck_id' => $this->t2->id], $this->user);
    $off = collect(Routes::DAYS)->keys()->reject(fn ($d) => $d === strtolower(today()->format('D')))->values()->all();
    $this->bat = Routes::save($this->wh->id, null, ['name' => 'Batangas', 'color' => '#0ea5a4', 'days' => array_slice($off, 0, 2), 'truck_id' => null], $this->user);
    Routes::setPlace($this->wh->id, $this->south->id, 'Metro Manila', 'Parañaque', true, $this->user);
    Routes::setPlace($this->wh->id, $this->south->id, 'Metro Manila', 'Pasay', true, $this->user);
    Routes::setPlace($this->wh->id, $this->cav->id, 'Cavite', null, true, $this->user);
    Routes::setPlace($this->wh->id, $this->bat->id, 'Batangas', 'Lipa', true, $this->user);
    Routes::forget();
});

it('plans Direct by route on Plan trips: one trip per route, off-day routes switched off with a suggestion, and creates trips with their route', function () {
    foreach (range(1, 3) as $i) {
        ($this->box)('Metro Manila', 'Parañaque');
    }
    ($this->box)('Metro Manila', 'Pasay');
    ($this->box)('Cavite', 'Bacoor');
    ($this->box)('Cavite', 'Imus');
    ($this->box)('Batangas', 'Lipa');
    ($this->box)('Laguna', 'Calamba'); // no route

    $page = Livewire::test(PlanTrips::class)->assertSee('By route')->assertSet('planMode', 'route')
        ->assertSee('MM-South')->assertSee('Cavite')->assertSee('Not a day of this route')->assertSee('No route · 1 box');
    $trips = collect($page->get('routeTrips'));
    $south = $trips->firstWhere('route', $this->south->id);
    $bat = $trips->firstWhere('route', $this->bat->id);
    expect($south['boxes'])->toBe(4)->and($south['on'])->toBeTrue()->and($south['truck_id'])->toBe($this->t1->id)
        ->and($bat['on'])->toBeFalse()->and($bat['mergeInto'])->not->toBeNull();

    $page->call('mergeRouteTrip', $trips->search(fn ($t) => $t['route'] === $this->bat->id));
    expect(collect($page->get('routeTrips'))->pluck('name')->join('|'))->toContain(' + Batangas');

    $page->call('createRouteAll')->assertHasNoErrors();
    $made = Deliverylog::whereNotNull('route_id')->get();
    expect($made)->toHaveCount(2)->and($made->pluck('route_id')->sort()->values()->all())->toBe([$this->south->id, $this->cav->id])
        ->and(Tripinvoice::where('deliverylog_id', $made->firstWhere('route_id', $this->south->id)->id)->count())->toBe(5) // 4 + Lipa (Batangas put on MM-South)
        ->and(Invoice::where('receiver_city', 'Lipa')->value('is_assigned'))->toBeTruthy()
        ->and(Invoice::where('receiver_city', 'Calamba')->value('is_assigned'))->toBeFalsy();

    $page->call('setPlanMode', 'ai')->assertSet('planMode', 'ai');
    expect(RoutePlan::byRoute($this->wh->id))->toBeFalse();
});

it('splits a route that is bigger than its truck', function () {
    $this->t1->forceFill(['capacity' => 2, 'reserve_pct' => 0])->save();
    ($this->box)('Metro Manila', 'Parañaque');
    ($this->box)('Metro Manila', 'Parañaque');
    ($this->box)('Metro Manila', 'Pasay');
    $page = Livewire::test(PlanTrips::class);
    $south = collect($page->get('routeTrips'))->where('route', $this->south->id)->values();
    expect($south)->toHaveCount(2)->and($south[0]['name'])->toBe('MM-South · 1/2')->and($south[0]['split'])->toBeTrue();
});

function routeTrip(object $t, int $routeId, ?int $truckId): Deliverylog
{
    return Deliverylog::create(['trip_day' => 1, 'eta' => today()->addDay(), 'departure_date' => today(), 'logistichub_id' => $t->user->logistichub_id,
        'assigned_to' => $t->user->logistichub_id, 'user_id' => $t->user->id, 'made_by' => 'manual', 'route_id' => $routeId, 'truck_id' => $truckId]);
}

it('sorts a scanned box onto the trip of its route, and refuses the rest', function () {
    $a = routeTrip($this, $this->south->id, $this->t1->id);
    $b = routeTrip($this, $this->cav->id, $this->t2->id);
    $ids = Sorter::select($this->user, [$a->id, $b->id]);
    $p = ($this->box)('NCR', 'Paranaque City', 'SRT001');
    ($this->box)('Cavite', 'Bacoor', 'SRT002');
    ($this->box)('Batangas', 'Lipa', 'SRT003');
    ($this->box)('Laguna', 'Calamba', 'SRT004');
    $other = routeTrip($this, $this->south->id, null);
    $on = ($this->box)('Metro Manila', 'Pasay', 'SRT005');
    app(TripAssignment::class)->addToDeliveryTrip($other, [$on]);

    $r = Sorter::scan($this->user, $ids, 'srt001');
    expect($r['kind'])->toBe('ok')->and($r['big'])->toBe('➜ MM-South')->and($r['trip'])->toBe($a->id)
        ->and(Tripinvoice::where('deliverylog_id', $a->id)->where('invoice_id', $p->id)->exists())->toBeTrue();
    expect(Sorter::scan($this->user, $ids, 'SRT002')['big'])->toBe('➜ Cavite')
        ->and(Sorter::scan($this->user, $ids, 'SRT001')['kind'])->toBe('dup')
        ->and(Sorter::scan($this->user, $ids, 'SRT003'))->toMatchArray(['kind' => 'wrong_route', 'big' => 'Not for these trips', 'btn' => 'OK, I\'ll put it back'])
        ->and(Sorter::scan($this->user, $ids, 'SRT004')['kind'])->toBe('no_route')
        ->and(Sorter::scan($this->user, $ids, 'SRT005')['kind'])->toBe('other_trip')
        ->and(Sorter::scan($this->user, $ids, 'NOPE1')['kind'])->toBe('unknown');

    // Part 113 (board 145): the truck is full: added anyway, with a warning
    $this->t1->forceFill(['capacity' => 1, 'reserve_pct' => 0])->save();
    ($this->box)('Metro Manila', 'Pasay', 'SRT006');
    $full = Sorter::scan($this->user, $ids, 'SRT006');
    expect($full['kind'])->toBe('ok')->and($full['over'])->not->toBeNull()->and($full['over']['cap'])->toBe(1)
        ->and(Invoice::where('invoice', 'SRT006')->value('is_assigned'))->toBeTruthy();
    expect(Sorter::undo($this->user))->toBe('SRT006');

    // undo takes the last box back off its trip
    expect(Sorter::undo($this->user))->toBe('SRT002')
        ->and(Invoice::where('invoice', 'SRT002')->value('is_assigned'))->toBeFalsy()
        ->and(SortScan::where('result', 'ok')->whereNotNull('undone_at')->count())->toBe(2);
});

it('tells the picker about a combo that is not whole, and gives the load order', function () {
    $a = routeTrip($this, $this->south->id, $this->t1->id);
    $ids = Sorter::select($this->user, [$a->id]);
    $same = ['receiver_name' => 'Ana Cruz', 'receiver_mobile_no' => '09170000001'];
    ($this->box)('Metro Manila', 'Parañaque', 'CMB001', $same);
    ($this->box)('Metro Manila', 'Parañaque', 'CMB002', $same);
    ($this->box)('Metro Manila', 'Pasay', 'CMB003');
    $r = Sorter::scan($this->user, $ids, 'CMB001');
    expect($r['combo'])->toContain('1 of 2 boxes')->and($r['combo'])->toContain('Find 1 more');
    expect(Sorter::scan($this->user, $ids, 'CMB002')['combo'])->toContain('all 2 on this truck');
    Sorter::scan($this->user, $ids, 'CMB003');
    $order = Sorter::loadOrder($a);
    expect(collect($order)->pluck('city')->all())->toBe(['Parañaque', 'Pasay'])
        ->and($order[0]['load'])->toBe(2)->and($order[1]['load'])->toBe(1);
});

it('runs Sort to trips in the Scan app: pick the trips, scan, NOT ALLOWED blocks until OK, done shows the load order', function () {
    Filament::setCurrentPanel(Filament::getPanel('scan'));
    $a = routeTrip($this, $this->south->id, $this->t1->id);
    $b = routeTrip($this, $this->cav->id, $this->t2->id);
    ($this->box)('Metro Manila', 'Pasay', 'APP001');
    ($this->box)('Batangas', 'Lipa', 'APP002');
    ($this->box)('Cavite', 'Imus', 'APP003');

    Livewire::test(ScanApp::class)->call('loadHome')->assertSee('Sort to trips')->assertSee('Direct, hub or warehouse trips'); // Part 68
    $page = Livewire::test(SortTrips::class)->assertSee('Which trips are you filling?')->assertSee('MM-South')->assertDontSee('Dock 1')
        ->set('tick', [])->call('toggle', $b->id)->call('toggle', $a->id)->call('start')->assertSet('screen', 'scan')->assertSet('picked', [$b->id, $a->id])
        ->call('sortScan', 'APP001')->assertSee('Take it to')->assertSee('MM-South')->assertDontSee('DOCK')->assertDispatched('ds-sort-result', kind: 'ok')
        ->call('sortScan', 'APP002')->assertSee('NOT ALLOWED')->assertSee('Not for these trips')->assertDispatched('ds-scanner', paused: true)
        ->call('sortScan', 'APP003'); // blocked until OK
    expect(Invoice::where('invoice', 'APP003')->value('is_assigned'))->toBeFalsy();
    $page->call('ok')->call('sortScan', 'APP003')->assertSee('Take it to')->assertSee('Cavite');
    $page->call('done')->assertSee('Load the trucks in this order')->assertSee('Load Pasay');
    expect(Sorter::selection($this->user))->toBe([$b->id, $a->id]);
});

it('shows the office the live view, suggests a route for a no-route box, and writes the end-of-sort note', function () {
    $a = routeTrip($this, $this->cav->id, $this->t2->id);
    $ids = Sorter::select($this->user, [$a->id]);
    ($this->box)('Cavite', 'Silang', 'LIV001');
    Routes::setPlace($this->wh->id, $this->cav->id, 'Cavite', null, false, $this->user); // Cavite has only its cities now
    Routes::setPlace($this->wh->id, $this->cav->id, 'Cavite', 'Bacoor', true, $this->user);
    Routes::forget();
    expect(Sorter::scan($this->user, $ids, 'LIV001')['kind'])->toBe('no_route');
    $s = SortAi::routeFor($this->wh->id, 'Cavite', 'Silang');
    expect($s['route'])->toBe($this->cav->id)->and($s['ai'])->toBeFalse();
    expect(SortAi::routeFixes($this->wh->id, $this->user->logistichub_id)[0]['city'])->toBe('Silang');

    Livewire::test(SortLive::class)->assertSee('Sort to trips')->assertSee('Trips filling up')->assertSee('Not allowed today')->assertSee('LIV001')
        ->assertSee('Add Silang to Cavite')->call('addPlace', 'Cavite', 'Silang', $this->cav->id)
        ->call('writeNote')->assertSee('1 not allowed (1 no route)');
    Routes::forget();
    expect(Routes::routeIdFor($this->wh->id, 'Cavite', 'Silang'))->toBe($this->cav->id);

    $sug = SortAi::tripsToOpen($this->user, [Sorter::info($a)], ['x' => 0] + [$this->south->id => 3, $this->cav->id => 2]);
    expect(collect($sug['missing'])->pluck('name')->all())->toContain('MM-South')->and(collect($sug['open'])->pluck('name')->all())->toContain('Cavite');
});

it('keeps Sort to trips and By route out of other panels and warehouses without routes', function () {
    WarehouseRoute::query()->update(['is_active' => false]);
    Routes::forget();
    // Part 68: Sort also shows for trips to a hub or another warehouse; none open here
    Deliverylog::query()->update(['is_active' => false]);
    \App\Models\Whdeliverylog::query()->update(['is_active' => false]);
    expect(Sorter::allowed($this->user))->toBeFalse();
    Livewire::test(PlanTrips::class)->assertDontSee('By route');
});

it('puts Sort to trips first in Daily work, every tile the same size (Part 146, was a wide card)', function () {
    Filament::setCurrentPanel(Filament::getPanel('scan'));
    routeTrip($this, $this->south->id, $this->t1->id);

    $html = Livewire::test(ScanApp::class)->call('loadHome')->html();
    $daily = \Illuminate\Support\Str::between($html, 'Daily work', 'ds-sa__label');
    expect(substr_count($daily, 'is-wide'))->toBe(0)
        ->and(strpos($daily, 'Sort to trips'))->toBeLessThan(strpos($daily, 'Unload container') ?: PHP_INT_MAX)
        ->and($html)->toContain('ds-tile-in');
});

it('shows only trips of the user own warehouse routes when two warehouses share one hub (Part 58d)', function () {
    $tarlac = $this->wh->replicate();
    $tarlac->forceFill(['name' => 'Tarlac'])->save();
    $tarlacUser = $this->user->replicate();
    $tarlacUser->forceFill(['email' => 'tarlac@example.com', 'warehouse_id' => $tarlac->id])->save();
    $tc = Routes::save($tarlac->id, null, ['name' => 'Tarlac City', 'color' => '#7c3aed', 'days' => [], 'truck_id' => null], $tarlacUser);
    Routes::forget();

    $cavTrip = routeTrip($this, $this->south->id, $this->t1->id);
    $tarTrip = routeTrip($this, $tc->id, $this->t2->id);

    expect(Sorter::openTrips($this->user)->pluck('id')->all())->toBe([$cavTrip->id])
        ->and(Sorter::openTrips($tarlacUser)->pluck('id')->all())->toBe([$tarTrip->id])
        ->and(Sorter::select($this->user, [$cavTrip->id, $tarTrip->id]))->toBe([$cavTrip->id]);
});

it('Part 63: a customer set shows its dots, says set complete by voice, and Done lists the sets not complete (Part 62 voice)', function () {
    $trip = routeTrip($this, $this->south->id, $this->t1->id);
    $a = ($this->box)('Metro Manila', 'Parañaque', 'SET-1', ['receiver_mobile_no' => '09170009999', 'receiver_name' => 'Juan Cruz']);
    $b = ($this->box)('Metro Manila', 'Parañaque', 'SET-2', ['receiver_mobile_no' => '09170009999', 'receiver_name' => 'Juan Cruz']);
    $c = ($this->box)('Metro Manila', 'Parañaque', 'SET-3', ['receiver_mobile_no' => '09170009999', 'receiver_name' => 'Juan Cruz', 'is_verified' => false]);
    Filament::setCurrentPanel(Filament::getPanel('scan'));

    $page = Livewire::test(SortTrips::class)->set('tick', [$trip->id])->call('start')->call('sortScan', 'SET-1');
    expect($page->get('res.set.total'))->toBe(3)->and($page->get('res.set.left'))->toBe(2)
        ->and(collect($page->get('res.set.dots'))->pluck('state')->all())->toBe(['now', 'wait', 'wait'])
        ->and($page->get('res.set.where'))->toContain('not unloaded yet');
    $page->assertSee('Box 1 of 3 · Juan Cruz')->assertDispatched('ds-voice', text: 'M M South, 2 more in the set');

    $page->call('sortScan', 'SET-2')->assertDispatched('ds-voice', text: 'M M South, 1 more in the set');
    $page->call('done')->assertSee('1 set not complete')->assertSee('Missing SET-3 · not unloaded yet')
        ->assertDispatched('ds-voice', text: '1 set not complete');

    $c->forceFill(['is_verified' => true])->save();
    $page->call('back')->call('start')->call('sortScan', 'SET-3');
    expect($page->get('res.set.left'))->toBe(0);
    $page->assertSee('Set complete · 3 of 3')->assertDispatched('ds-voice', text: 'M M South, set complete');
    expect(Sorter::incompleteSets([$trip->id]))->toBeEmpty();

    // not allowed: by voice too
    ($this->box)('Laguna', 'Calamba', 'NOROUTE-1');
    $page->call('ok')->call('sortScan', 'NOROUTE-1')->assertDispatched('ds-voice', text: 'Not allowed. Put it back.');
});

it('Part 62: Voice settings per warehouse and hub, spelled codes, section words, and the Scan app says the section', function () {
    expect(\App\Support\Voice\Voice::spell('CB'))->toBe('C B')->and(\App\Support\Voice\Voice::spell('DVO1'))->toBe('D V O 1')
        ->and(\App\Support\Voice\Voice::spell('MM-South'))->toBe('M M South')->and(\App\Support\Voice\Voice::short('All area of Cebu'))->toBe('Cebu')
        ->and(\App\Support\Voice\Voice::short('Iloilo area'))->toBe('Iloilo');

    Filament::setCurrentPanel(Filament::getPanel('warehouse'));
    $this->get(\App\Filament\Warehouse\Pages\Voice::getUrl())->assertOk()->assertSee('Scans that speak')->assertSee('C B, Cebu');
    Livewire::test(\App\Filament\Warehouse\Pages\Voice::class)->set('s.lang', 'tl')->set('s.steps.pick', false)->call('save');
    $v = \App\Support\Voice\Voice::forUser($this->user);
    expect($v['lang'])->toBe('tl')->and($v['steps']['pick'])->toBeFalse()
        ->and(\App\Support\Voice\Voice::phrase($this->user, 'pick', 'success'))->toBeNull()
        ->and(\App\Support\Voice\Voice::phrase($this->user, 'unload', 'success', ['section' => ['code' => 'CB', 'name' => 'All area of Cebu', 'kind' => 'area']]))->toBe('Sa C B, Cebu')
        ->and(\App\Support\Voice\Voice::phrase($this->user, 'unload', 'warning', ['message' => 'CV1 was already verified by Mark']))->toBe('Na-scan na')
        ->and(\App\Support\Voice\Voice::config($this->user)['lang'])->toBe('fil-PH');

    // the hub (Company) and the Admin default are separate
    $hubUser = User::where('email', 'warehouse@example.com')->firstOrFail()->replicate()->fill(['email' => 'p62-hub@example.com']);
    $hubUser->warehouse_id = null;
    $hubUser->save();
    expect(\App\Support\Voice\Voice::forUser($hubUser)['lang'])->toBe('en')
        ->and(\App\Support\Voice\Voice::driver($hubUser, 'delivered', ['left' => 2]))->toBe('Delivered, 2 left here')
        ->and(\App\Support\Voice\Voice::driver($hubUser, 'delivered', ['left' => 0]))->toBe('Delivered, stop done');
    $this->actingAs(User::where('email', 'admin@example.com')->firstOrFail());
    Filament::setCurrentPanel(Filament::getPanel('admin'));
    Livewire::test(\App\Filament\Pages\Voice::class)->set('s.on', false)->call('save');
    expect(\App\Support\Voice\Voice::forUser($hubUser)['on'])->toBeFalse()
        ->and(\App\Support\Voice\Voice::forUser($this->user)['on'])->toBeTrue(); // Cavite saved its own

    // the Scan app says the section after an unload scan
    $this->actingAs($this->user);
    \App\Models\Boxes\WhSection::create(['warehouse_id' => $this->wh->id, 'code' => 'CB', 'name' => 'All area of Cebu', 'kind' => 'area', 'provinces' => ['Cebu'], 'color' => '#1d6fb8']);
    \App\Support\Boxes\Sections::forget();
    $cont = \App\Models\Container::where('warehouse_id', $this->wh->id)->firstOrFail()->replicate()->fill(['container_no' => 'V62', 'is_unloaded' => false, 'is_active' => true]);
    $cont->save();
    ($this->box)('Cebu', 'Mandaue', 'V62-1', ['container_id' => $cont->id, 'is_verified' => false, 'is_assigned' => false]);
    Filament::setCurrentPanel(Filament::getPanel('scan'));
    Livewire::test(ScanApp::class)->call('open', 'unload')->call('pick', $cont->id)->call('scan', 'V62-1')
        ->assertSet('status', 'success')->assertDispatched('ds-voice', text: 'Sa C B, Cebu');
});

/** Part 105 (board 140): Good / Damaged + Take photo after a box is sorted, as on Load truck. */
it('asks how the sorted box looks, needs a photo for Damaged, and takes it in the back', function () {
    Filament::setCurrentPanel(Filament::getPanel('scan'));
    $a = routeTrip($this, $this->south->id, $this->t1->id);
    $box = ($this->box)('Metro Manila', 'Pasay', 'PH0001');
    ($this->box)('Metro Manila', 'Pasay', 'PH0002');

    $page = Livewire::test(SortTrips::class)->set('tick', [$a->id])->call('start')
        ->call('sortScan', 'PH0001')->assertSee('Take it to')->assertSee('How does the box look?', false)->assertSee('Take photo')
        ->call('setCondition', 'damaged')->assertSet('needPhoto', $box->id)->assertSee('Take a photo first')->assertDispatched('ds-scanner', paused: true)
        ->call('sortScan', 'PH0002')->assertSet('photoNag', 1);
    expect(Invoice::where('invoice', 'PH0002')->value('is_assigned'))->toBeFalsy();

    // the photo is sent in the back: the controller knows the box was sorted on this trip
    \Illuminate\Support\Facades\Storage::fake('box');
    $ok = session('scan-app.photo-ok')[$box->id] ?? null;
    expect($ok['mode'] ?? null)->toBe('sort')->and($ok['context']['deliverylog_id'] ?? null)->toBe($a->id);
    $this->withSession(['scan-app.photo-ok' => [$box->id => $ok]])->post(route('scan.box-photo'), [
        'photo' => \Illuminate\Http\UploadedFile::fake()->image('box.jpg', 800, 600), 'invoice_id' => $box->id, 'condition' => 'damaged', 'note' => 'corner crushed',
    ])->assertOk();
    $photo = \App\Models\BoxPhoto::where('invoice_id', $box->id)->sole();
    expect($photo->step)->toBe('load')->and($photo->condition)->toBe('damaged')->and($photo->deliverylog_id)->toBe($a->id)->and($photo->note)->toContain('Sort to trips');

    $page->call('sortScan', 'PH0002')->assertSet('needPhoto', null)->assertSee('Take it to');
    expect(Invoice::where('invoice', 'PH0002')->value('is_assigned'))->toBeTruthy();
});
DISPATCH_FILE_END_5

echo "▶ Clearing caches"
php artisan optimize:clear
php artisan filament:optimize-clear >/dev/null 2>&1 || true   # Part 119: new pages show up
php artisan queue:restart >/dev/null 2>&1 || true   # the worker picks up the new code

echo "▶ Running the tests"
if php artisan list --raw 2>/dev/null | grep -q "^test "; then php artisan test --filter="HomeTilesMapAppPart145Test|SortTripsPart56Test" || echo "Some tests failed — send the red text for help."; else echo "  (tests skipped: the test tools are not installed here)"; fi

# Part 119: on the server, cache settings, routes, views and Filament again (faster pages). Never on a computer with the test tools.
echo "▶ Caching for speed"
if php artisan list --raw 2>/dev/null | grep -q "^test "; then echo "  (skipped here: only on the server)"; elif [ "${NO_CACHE:-0}" = 1 ]; then echo "  (left off: see above)"; else
  if php artisan optimize >/dev/null 2>&1 && php artisan filament:optimize >/dev/null 2>&1 && php artisan route:list >/dev/null 2>&1; then echo "  ✓ settings, routes, views and Filament cached"
  else php artisan optimize:clear >/dev/null 2>&1 || true; php artisan filament:optimize-clear >/dev/null 2>&1 || true; echo "  ⚠ caching did not work, so it is left off (the system works as before)"; fi
fi

echo
echo "✓ Done. Backup: $BACKUP"
