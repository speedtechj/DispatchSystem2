{{-- Part 62: the voice after a scan. The phone's own text-to-speech; settings come from the Voice page, mute is per phone. --}}
@auth
<script>
window.dsVoiceCfg = @js(\App\Support\Voice\Voice::config(auth()->user()));
(function () {
    if (window.dsVoice) return;
    const KEY = 'ds-voice-mute';
    const can = 'speechSynthesis' in window;
    let voices = [];
    const load = () => { try { voices = window.speechSynthesis.getVoices(); } catch (e) {} };
    if (can) { load(); window.speechSynthesis.onvoiceschanged = load; }
    function pick(lang) {
        const l = String(lang || 'en-US').toLowerCase(), base = l.split('-')[0];
        return voices.find((v) => v.lang.toLowerCase() === l)
            || (base === 'fil' ? voices.find((v) => /^(fil|tl)/i.test(v.lang)) : null)
            || voices.find((v) => v.lang.toLowerCase().startsWith(base))
            || voices.find((v) => /^en/i.test(v.lang)) || null;
    }
    window.dsVoice = {
        can,
        muted() { try { return localStorage.getItem(KEY) === '1'; } catch (e) { return false; } },
        setMuted(m) {
            try { m ? localStorage.setItem(KEY, '1') : localStorage.removeItem(KEY); } catch (e) {}
            if (m && can) { try { window.speechSynthesis.cancel(); } catch (e) {} }
            window.dispatchEvent(new CustomEvent('ds-voice-mute', { detail: { muted: m } }));
        },
        /** opts: on, lang, rate, volume, force (the ▶ Play button speaks even when muted) */
        say(text, opts = {}) {
            const c = Object.assign({}, window.dsVoiceCfg || {}, opts);
            if (!text || !can) return;
            if (!opts.force && (!c.on || this.muted())) return;
            try {
                window.speechSynthesis.cancel();
                const u = new SpeechSynthesisUtterance(String(text));
                const v = pick(c.lang);
                if (v) { u.voice = v; u.lang = v.lang; } else { u.lang = c.lang || 'en-US'; }
                u.rate = c.rate || 1;
                u.volume = c.volume ?? 0.9;
                window.speechSynthesis.speak(u);
            } catch (e) {}
        },
    };
    window.addEventListener('ds-voice', (e) => { const d = e.detail || {}; window.dsVoice.say(d.text); });
    // iPhone: speech works only after the first tap on the page
    const unlock = () => { if (!can) return; try { const u = new SpeechSynthesisUtterance(' '); u.volume = 0; window.speechSynthesis.speak(u); } catch (e) {} };
    window.addEventListener('touchend', unlock, { once: true });
    window.addEventListener('click', unlock, { once: true });
})();
</script>
@endauth
