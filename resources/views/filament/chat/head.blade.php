{{-- Part 52a: the chat helpers, loaded once in the head of every panel. The panels open pages without a full reload,
     so a script inside a page would come too late for Alpine. --}}
<style>[x-cloak] { display: none !important; }</style>
<script>
    window.dsShrinkPhoto = window.dsShrinkPhoto || function (file, max = 1600, q = 0.8) {
        return new Promise((done) => {
            if (! file.type.startsWith('image/') || typeof createImageBitmap !== 'function') { done(file); return; }
            createImageBitmap(file, { imageOrientation: 'from-image' }).then((img) => {
                const k = Math.min(1, max / Math.max(img.width, img.height));
                const c = document.createElement('canvas');
                c.width = Math.round(img.width * k); c.height = Math.round(img.height * k);
                c.getContext('2d').drawImage(img, 0, 0, c.width, c.height);
                c.toBlob((b) => done(b ? new File([b], (file.name || 'photo').replace(/\.\w+$/, '') + '.jpg', { type: 'image/jpeg' }) : file), 'image/jpeg', q);
            }).catch(() => done(file));
        });
    };
    // Live (Reverb): connect once per page; dsLiveState says how it went: off · connecting · connected · failed
    window.dsLiveState = window.dsLiveState || 'off';
    window.dsLive = window.dsLive || function (cfg) {
        if (! cfg) return Promise.resolve(null);
        if (window.dsEcho) return Promise.resolve(window.dsEcho);
        if (window.dsEchoLoading) return window.dsEchoLoading;
        const set = (v, why) => { window.dsLiveState = v; if (why) window.dsLiveWhy = why; window.dispatchEvent(new CustomEvent('ds-live', { detail: v })); };
        const load = (src) => new Promise((ok, no) => { const s = document.createElement('script'); s.src = src; s.onload = ok; s.onerror = () => no(new Error('hindi ma-load: ' + src)); document.head.appendChild(s); });
        set('connecting');
        window.dsEchoLoading = load('https://cdn.jsdelivr.net/npm/pusher-js@8.4.0/dist/web/pusher.min.js')
            .then(() => load('https://cdn.jsdelivr.net/npm/laravel-echo@2.1.6/dist/echo.iife.js'))
            .then(() => {
                const E = window.Echo && window.Echo.default ? window.Echo.default : window.Echo;
                window.dsEcho = new E({ broadcaster: 'reverb', key: cfg.key, wsHost: cfg.host, wsPort: cfg.port, wssPort: cfg.port, forceTLS: cfg.tls,
                    enabledTransports: ['ws', 'wss'], authEndpoint: '/broadcasting/auth',
                    auth: { headers: { 'X-CSRF-TOKEN': document.querySelector('meta[name=csrf-token]')?.content || '' } } });
                // Part 53a: Livewire and Filament use window.Echo on every request (socketId) when it exists: it must be
                // the connected Echo itself, not the library (that made every send hang after the first one with Live on)
                window.Echo = window.dsEcho;
                const conn = window.dsEcho.connector.pusher.connection;
                conn.bind('state_change', (st) => set(st.current === 'connected' ? 'connected' : (['unavailable', 'failed', 'disconnected'].includes(st.current) ? 'failed' : 'connecting'), 'socket: ' + st.current));
                conn.bind('error', (e) => set('failed', 'socket error: ' + JSON.stringify((e && e.error && e.error.data) || e?.type || e).slice(0, 160)));
                return window.dsEcho;
            }).catch((e) => { set('failed', String(e && e.message || e)); return null; });
        return window.dsEchoLoading;
    };
    // Part 52a: a plain function, so x-data="dsChat(...)" works also when the page is opened without a full reload (the panels are SPA).
    window.dsChat = window.dsChat || ((live, threadId) => ({
            busy: false,
            channel: null,
            sock: live ? (window.dsLiveState || 'connecting') : 'off',
            draft: '',
            emoji: false,
            etab: '🕘',
            quickOpen: false,
            pickFor: null,
            put(e) {
                const box = this.$refs.box || this.$el.querySelector('[data-chat-box]');
                if (! box) return;
                const at = box.selectionStart ?? box.value.length;
                box.value = box.value.slice(0, at) + e + box.value.slice(box.selectionEnd ?? at);
                box.dispatchEvent(new Event('input', { bubbles: true }));
                this.draft = box.value;
                try { box.focus(); box.setSelectionRange(at + e.length, at + e.length); } catch (err) {}
            },
            init() {
                this.scrollDown();
                const list = () => this.$el.querySelector('[x-ref=list]');
                new MutationObserver(() => { const l = list(); if (l && l.scrollHeight - l.scrollTop - l.clientHeight < 240) this.scrollDown(); })
                    .observe(this.$el, { childList: true, subtree: true });
                this.listen(threadId);
                this.$wire.$watch('t', (id) => { this.listen(id); this.draft = ''; setTimeout(() => this.scrollDown(), 60); });
            },
            listen(id) {
                if (! live) return;
                if (! this.sockBound) { this.sockBound = true; window.addEventListener('ds-live', (e) => { this.sock = e.detail; }); this.sock = window.dsLiveState; }
                window.dsLive(live).then((echo) => {
                    if (! echo) return;
                    if (this.channel) echo.leave(this.channel);
                    this.channel = id ? 'chat.' + id : null;
                    if (id) echo.private(this.channel).listen('.message', () => this.$wire.tick())
                        .error((e) => { window.dsLiveWhy = 'channel: ' + JSON.stringify(e).slice(0, 160); console.warn('Live channel', e); });
                });
            },
            scrollDown() { const l = this.$el.querySelector('[x-ref=list]'); if (l) l.scrollTop = l.scrollHeight; },
            async pick(e) {
                const files = Array.from(e.target.files || []);
                e.target.value = '';
                if (! files.length) return;
                this.busy = true;
                const small = await Promise.all(files.map((f) => window.dsShrinkPhoto(f)));
                this.$wire.uploadMultiple('incoming', small, () => { this.busy = false; }, () => { this.busy = false; });
            },
            // Part 73 (board 110): the same big camera and sharpness check as Unload
            async camera() {
                if (! window.dsTakePhoto) return;
                const f = await window.dsTakePhoto({ title: 'Chat', note: 'Hold steady · tap to focus', auto: @js((int) \App\Models\AppSetting::get('photos.auto_use', 3)), blurLimit: @js((int) \App\Models\AppSetting::get('photos.blur_limit', 60)) });
                if (f) this.pick({ target: { files: [f], value: '' } });
            },
        }));
</script>
