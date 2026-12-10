/*
 * Part 72 · Take photo (board 108), Scan app.
 *
 * window.dsPhotoCam.open({ title, note })  a full-screen camera over everything: the photo is taken only
 * when the big white button is pressed. Tap to focus, pinch or 1×/2× to zoom, ⚡ torch where the phone
 * allows it. It borrows the stream the barcode scanner already has (no second camera); the scanner rests
 * while it is open. Resolves a File, or null when Back is pressed.
 * window.dsTakePhoto({ title, note, count, auto, blurLimit })  Part 73 (board 110): the big camera and the
 * sharpness check together, the same everywhere (hold, chat, driver). Resolves a File, or null on Back.
 * window.dsSharpness(file)  how sharp a photo is (variance of the Laplacian on a small grey copy).
 */
(function () {
    if (window.dsPhotoCam) return;

    const css = `
.dspc{position:fixed;inset:0;z-index:95;background:#000;color:#fff;font-family:Archivo,system-ui,sans-serif;touch-action:none;-webkit-tap-highlight-color:transparent;user-select:none}
.dspc video{position:absolute;inset:0;width:100%;height:100%;object-fit:cover;transform-origin:center;transition:transform .12s ease-out}
.dspc__top{position:absolute;left:0;right:0;top:0;z-index:3;display:flex;align-items:center;gap:.6rem;padding:max(.8rem,env(safe-area-inset-top)) .9rem .7rem;background:linear-gradient(rgb(0 0 0/.65),rgb(0 0 0/0))}
.dspc__top b{flex:1;min-width:0;font-size:.95rem;overflow:hidden;text-overflow:ellipsis;white-space:nowrap;text-align:center}
.dspc__btn{height:2.5rem;padding:0 .9rem;border-radius:99px;background:rgb(255 255 255/.16);color:#fff;font-weight:800;font-size:.9rem}
.dspc__btn.is-on{background:#f6be00;color:#0a1219}
.dspc__guide{position:absolute;left:9%;right:9%;top:16%;bottom:27%;z-index:2;border:2px dashed rgb(255 255 255/.7);border-radius:1.2rem;pointer-events:none}
.dspc__guide span{position:absolute;left:.2rem;top:-1.6rem;font-size:.8rem;font-weight:800;text-shadow:0 1px 3px #000}
.dspc__tip{position:absolute;left:0;right:0;bottom:calc(8.6rem + env(safe-area-inset-bottom));z-index:3;text-align:center;font-size:.85rem;font-weight:700;text-shadow:0 1px 3px #000;pointer-events:none}
.dspc__focus{position:absolute;z-index:3;width:4.2rem;height:4.2rem;margin:-2.1rem 0 0 -2.1rem;border:2px solid #f6be00;border-radius:.6rem;pointer-events:none;opacity:0;transition:opacity .2s}
.dspc__focus.is-on{opacity:1}
.dspc__bar{position:absolute;left:0;right:0;bottom:0;z-index:3;display:grid;grid-template-columns:1fr auto 1fr;align-items:center;padding:1.1rem 1rem max(1.6rem,env(safe-area-inset-bottom));background:linear-gradient(rgb(0 0 0/0),rgb(0 0 0/.7) 35%)}
.dspc__zoom{display:flex;gap:.4rem;justify-self:start}
.dspc__zoom button{width:2.6rem;height:2.6rem;border-radius:99px;background:rgb(255 255 255/.16);color:#fff;font-weight:900;font-size:.85rem}
.dspc__zoom button.is-on{background:#fff;color:#0a1219}
.dspc__shutter{width:5rem;height:5rem;border-radius:99px;background:#fff;box-shadow:0 0 0 6px rgb(255 255 255/.3);display:grid;place-items:center}
.dspc__shutter i{width:4rem;height:4rem;border-radius:99px;border:2px solid #0a1219}
.dspc__shutter:active{transform:scale(.94)}
.dspc__count{justify-self:end;font-size:.85rem;font-weight:700;color:#dfe6ea}
.dspc__flash{position:absolute;inset:0;z-index:4;background:#fff;opacity:0;pointer-events:none;transition:opacity .15s}
.dspc__flash.is-on{opacity:.8;transition:none}
.dspc__err{position:absolute;inset:0;z-index:2;display:grid;place-items:center;padding:2rem;text-align:center;font-size:.95rem;color:#cfd8de}`;

    let styled = false;
    function el(tag, cls, text) { const n = document.createElement(tag); if (cls) n.className = cls; if (text != null) n.textContent = text; return n; }

    // Sharpness: variance of the Laplacian on a 360 px grey copy. Higher = sharper.
    window.dsSharpness = function (file) {
        return new Promise((resolve) => {
            const url = URL.createObjectURL(file);
            const img = new Image();
            img.onload = () => {
                try {
                    const w = 360, h = Math.max(1, Math.round(img.naturalHeight * (360 / Math.max(1, img.naturalWidth))));
                    const c = document.createElement('canvas'); c.width = w; c.height = h;
                    const x = c.getContext('2d', { willReadFrequently: true }); x.drawImage(img, 0, 0, w, h);
                    const d = x.getImageData(0, 0, w, h).data;
                    const g = new Float32Array(w * h);
                    for (let i = 0, j = 0; i < d.length; i += 4, j++) g[j] = 0.299 * d[i] + 0.587 * d[i + 1] + 0.114 * d[i + 2];
                    let sum = 0, sq = 0, n = 0;
                    for (let yy = 1; yy < h - 1; yy++) {
                        for (let xx = 1; xx < w - 1; xx++) {
                            const k = yy * w + xx;
                            const l = 4 * g[k] - g[k - 1] - g[k + 1] - g[k - w] - g[k + w];
                            sum += l; sq += l * l; n++;
                        }
                    }
                    const mean = sum / Math.max(1, n);
                    resolve({ variance: sq / Math.max(1, n) - mean * mean });
                } catch (e) { resolve({ variance: null }); }
                URL.revokeObjectURL(url);
            };
            img.onerror = () => { URL.revokeObjectURL(url); resolve({ variance: null }); };
            img.src = url;
        });
    };

    window.dsPhotoCam = {
        open(opts = {}) {
            return new Promise(async (resolve) => {
                if (!styled) { const s = el('style'); s.textContent = css; document.head.appendChild(s); styled = true; }
                const scanner = window.dsScanner || null;
                const wasPaused = scanner ? !!scanner.paused : true;
                if (scanner && scanner.setPaused) scanner.setPaused(true);
                let stream = scanner && scanner.liveStream ? scanner.liveStream() : null;
                let own = false;
                if (!stream && navigator.mediaDevices && navigator.mediaDevices.getUserMedia) {
                    try { stream = await navigator.mediaDevices.getUserMedia({ video: { facingMode: { ideal: 'environment' }, width: { ideal: 1920 }, height: { ideal: 1080 } }, audio: false }); own = true; } catch (e) { stream = null; }
                }
                const track = stream ? stream.getVideoTracks()[0] : null;
                const caps = track && track.getCapabilities ? (() => { try { return track.getCapabilities(); } catch (e) { return {}; } })() : {};
                const realZoom = !!(caps.zoom && caps.zoom.max > 1);
                let zoom = 1, torch = false, pinch = null;

                const root = el('div', 'dspc'); root.setAttribute('role', 'dialog'); root.setAttribute('aria-label', 'Take photo');
                const video = el('video'); video.setAttribute('playsinline', ''); video.muted = true; video.autoplay = true;
                const top = el('div', 'dspc__top');
                const back = el('button', 'dspc__btn', '✕ Back'); back.type = 'button';
                const title = el('b', '', opts.title || 'Take photo');
                const torchBtn = el('button', 'dspc__btn', '⚡ Off'); torchBtn.type = 'button';
                top.append(back, title);
                if (caps.torch) top.append(torchBtn);
                const guide = el('div', 'dspc__guide'); guide.append(el('span', '', opts.note || 'Fit the whole box · lapit sa sira'));
                const tip = el('div', 'dspc__tip', 'Tap the box to focus · hold steady');
                const focus = el('div', 'dspc__focus');
                const flash = el('div', 'dspc__flash');
                const bar = el('div', 'dspc__bar');
                const zoomBox = el('div', 'dspc__zoom');
                const z1 = el('button', 'is-on', '1×'); z1.type = 'button';
                const z2 = el('button', '', '2×'); z2.type = 'button';
                zoomBox.append(z1, z2);
                const shutter = el('button', 'dspc__shutter'); shutter.type = 'button'; shutter.setAttribute('aria-label', 'Take the photo'); shutter.append(el('i'));
                const count = el('span', 'dspc__count', opts.count ? opts.count + (opts.count === 1 ? ' photo' : ' photos') : '');
                bar.append(zoomBox, shutter, count);
                root.append(video, guide, focus, tip, top, bar, flash);
                if (!stream) { const er = el('div', 'dspc__err', 'The camera is off or not allowed. Press Back and use Camera app.'); root.append(er); shutter.disabled = true; }
                document.body.appendChild(root);
                if (stream) { video.srcObject = stream; video.play().catch(() => {}); }

                const finish = (file) => {
                    if (torch && track) { track.applyConstraints({ advanced: [{ torch: false }] }).catch(() => {}); }
                    if (realZoom && track) { track.applyConstraints({ advanced: [{ zoom: caps.zoom.min || 1 }] }).catch(() => {}); }
                    if (own && stream) stream.getTracks().forEach((t) => t.stop());
                    video.srcObject = null; root.remove();
                    if (scanner && scanner.setPaused) scanner.setPaused(wasPaused);
                    resolve(file);
                };
                const setZoom = (z) => {
                    const max = realZoom ? Math.min(caps.zoom.max, 4) : 3;
                    zoom = Math.max(1, Math.min(max, z));
                    z1.classList.toggle('is-on', zoom < 1.5); z2.classList.toggle('is-on', zoom >= 1.5);
                    if (realZoom) { track.applyConstraints({ advanced: [{ zoom: Math.max(caps.zoom.min || 1, zoom) }] }).catch(() => {}); video.style.transform = ''; }
                    else video.style.transform = `scale(${zoom})`;
                };
                z1.addEventListener('click', () => setZoom(1));
                z2.addEventListener('click', () => setZoom(2));
                torchBtn.addEventListener('click', () => {
                    torch = !torch; torchBtn.textContent = torch ? '⚡ On' : '⚡ Off'; torchBtn.classList.toggle('is-on', torch);
                    track && track.applyConstraints({ advanced: [{ torch }] }).catch(() => {});
                });
                back.addEventListener('click', () => finish(null));

                // tap to focus (where the phone allows it; iPhone focuses by itself)
                video.addEventListener('click', (e) => {
                    const r = video.getBoundingClientRect();
                    focus.style.left = (e.clientX - r.left) + 'px'; focus.style.top = (e.clientY - r.top) + 'px';
                    focus.classList.add('is-on'); setTimeout(() => focus.classList.remove('is-on'), 900);
                    tip.textContent = 'Focused · hold steady, then the white button';
                    if (track && caps.focusMode) {
                        const x = (e.clientX - r.left) / r.width, y = (e.clientY - r.top) / r.height;
                        const mode = caps.focusMode.includes('single-shot') ? 'single-shot' : (caps.focusMode.includes('continuous') ? 'continuous' : null);
                        if (mode) track.applyConstraints({ advanced: [{ focusMode: mode, pointsOfInterest: [{ x, y }] }] }).catch(() => {});
                    }
                });
                // pinch to zoom
                const dist = (t) => Math.hypot(t[0].clientX - t[1].clientX, t[0].clientY - t[1].clientY);
                root.addEventListener('touchstart', (e) => { if (e.touches.length === 2) pinch = { d: dist(e.touches), z: zoom }; }, { passive: true });
                root.addEventListener('touchmove', (e) => { if (pinch && e.touches.length === 2) setZoom(pinch.z * dist(e.touches) / pinch.d); }, { passive: true });
                root.addEventListener('touchend', () => { pinch = null; }, { passive: true });

                shutter.addEventListener('click', async () => {
                    if (shutter.disabled) return;
                    shutter.disabled = true;
                    flash.classList.add('is-on'); setTimeout(() => flash.classList.remove('is-on'), 120);
                    let file = null;
                    // full resolution when the phone allows it and no screen zoom is used
                    if (track && 'ImageCapture' in window && (realZoom || zoom < 1.05)) {
                        try { const b = await new window.ImageCapture(track).takePhoto(); if (b && b.size) file = new File([b], 'photo.jpg', { type: b.type || 'image/jpeg' }); } catch (e) {}
                    }
                    if (!file && video.videoWidth) {
                        const vw = video.videoWidth, vh = video.videoHeight;
                        const z = realZoom ? 1 : zoom;
                        const cw = Math.round(vw / z), ch = Math.round(vh / z);
                        const c = document.createElement('canvas'); c.width = cw; c.height = ch;
                        c.getContext('2d').drawImage(video, (vw - cw) / 2, (vh - ch) / 2, cw, ch, 0, 0, cw, ch);
                        const b = await new Promise((r) => c.toBlob(r, 'image/jpeg', 0.92));
                        if (b) file = new File([b], 'photo.jpg', { type: 'image/jpeg' });
                    }
                    shutter.disabled = false;
                    if (file) finish(file);
                });
            });
        },
    };

    window.dsTakePhoto = async function (o = {}) {
        for (;;) {
            const f = await window.dsPhotoCam.open({ title: o.title || 'Photo', note: o.note, count: o.count || 0 });
            if (! f) return null;
            const said = window.dsPhotoCheck ? await window.dsPhotoCheck(f, { auto: o.auto ?? 3, sharp: true, blurLimit: o.blurLimit ?? 60 }) : 'use';
            if (said === 'use') return f;
        }
    };
})();
