{{--
    Part 98 (board 133): our own "ask first" popup in place of the browser's "… says / OK" (wire:confirm),
    and a small "Working…" note when a click takes long. All panels. Plain JS, no build needed.
--}}
<div id="ds-confirm" hidden style="position: fixed; inset: 0; z-index: 60; display: flex; align-items: center; justify-content: center; padding: 1rem; background: rgb(14 36 51 / .45); font-family: Inter, system-ui, sans-serif">
    <div role="dialog" aria-modal="true" aria-labelledby="ds-confirm-title" style="width: min(32rem, 100%); background: #fff; color: #0e2433; border-radius: 1.25rem; box-shadow: 0 30px 70px rgb(14 36 51 / .28); padding: 1.5rem; display: flex; flex-direction: column; gap: .8rem">
        <span id="ds-confirm-icon" style="width: 3.2rem; height: 3.2rem; border-radius: 1rem; display: flex; align-items: center; justify-content: center; font-size: 1.4rem; font-weight: 900"></span>
        <b id="ds-confirm-title" style="font-size: 1.25rem; line-height: 1.3"></b>
        <span id="ds-confirm-body" style="color: #5b6b78; font-size: .95rem; line-height: 1.5"></span>
        <span style="display: flex; gap: .6rem; justify-content: flex-end; margin-top: .3rem; flex-wrap: wrap">
            <button type="button" id="ds-confirm-no" style="padding: .7rem 1.1rem; border-radius: .75rem; font-weight: 800; background: #fff; color: #0e2433; box-shadow: 0 0 0 1px #dde3e8">Cancel</button>
            <button type="button" id="ds-confirm-yes" style="padding: .7rem 1.1rem; border-radius: .75rem; font-weight: 800; color: #fff"></button>
        </span>
    </div>
</div>
<div id="ds-working" hidden style="position: fixed; right: 1rem; bottom: 1rem; z-index: 60; display: flex; gap: .7rem; align-items: center; padding: .75rem 1rem; border-radius: 1rem; background: #fff; color: #0e2433; box-shadow: 0 14px 34px rgb(14 36 51 / .16), 0 0 0 1px #dde3e8; font: 600 .92rem Inter, system-ui, sans-serif">
    <span style="width: 1.3rem; height: 1.3rem; border-radius: 50%; border: 3px solid #eef1f4; border-top-color: #f6be00; animation: ds-spin .8s linear infinite"></span>
    <span>Working… one moment</span>
</div>
<style>@keyframes ds-spin { to { transform: rotate(360deg) } }</style>
<script>
(() => {
    if (window.__dsConfirmReady) return;
    window.__dsConfirmReady = true;

    // ---------------------------------------------------------------- ask first (wire:confirm)
    const box = document.getElementById('ds-confirm');
    const $ = (id) => document.getElementById(id);
    const nativeConfirm = window.confirm.bind(window);
    let allowOnce = false;
    // Livewire asks the browser's confirm() after our popup said yes: answer yes once
    window.confirm = (message) => {
        if (allowOnce) { allowOnce = false; return true; }
        return nativeConfirm(message);
    };
    const danger = /\b(delete|remove|close|reset|sign out|report|cancel|unlock|release|take off)\b/i;
    let onYes = null;
    const close = () => { box.hidden = true; onYes = null; };
    const open = (message, yes) => {
        const bad = danger.test(message);
        const first = (message.match(/^\s*([A-Za-z]+)/) || [])[1];
        const icon = $('ds-confirm-icon');
        icon.textContent = bad ? '!' : '✓';
        icon.style.background = bad ? '#fdecea' : '#e8f6ee';
        icon.style.color = bad ? '#c0392b' : '#1f8a5b';
        const lines = String(message).split(/(?<=\?)\s+/);
        $('ds-confirm-title').textContent = lines[0];
        $('ds-confirm-body').textContent = lines.slice(1).join(' ') || 'Check before you go on.';
        const yesBtn = $('ds-confirm-yes');
        yesBtn.textContent = (bad ? '' : '✓ ') + (first && !/^(are|is|do|does|did|you|the|this)$/i.test(first) ? 'Yes, ' + first.toLowerCase() : 'Yes, go on');
        yesBtn.style.background = bad ? '#c0392b' : '#0e2433';
        onYes = yes;
        box.hidden = false;
        setTimeout(() => $('ds-confirm-no').focus(), 30);
    };
    $('ds-confirm-no').addEventListener('click', close);
    $('ds-confirm-yes').addEventListener('click', () => { const go = onYes; close(); go && go(); });
    box.addEventListener('click', (e) => { if (e.target === box) close(); });
    document.addEventListener('keydown', (e) => { if (! box.hidden && e.key === 'Escape') close(); });

    document.addEventListener('click', (e) => {
        const el = e.target.closest && e.target.closest('[wire\\:confirm]');
        if (! el) return;
        if (el.__dsOk) { el.__dsOk = false; return; } // our popup said yes: let Livewire go on
        if ([...el.attributes].some((a) => a.name.startsWith('wire:confirm.prompt'))) return; // typed answers: the browser's
        e.preventDefault();
        e.stopImmediatePropagation();
        open(el.getAttribute('wire:confirm') || 'Are you sure?', () => {
            el.__dsOk = true;
            allowOnce = true;
            el.click();
            setTimeout(() => { allowOnce = false; }, 800);
        });
    }, true);

    // ---------------------------------------------------------------- "Working…" when a click takes long
    const work = document.getElementById('ds-working');
    let busy = 0, timer = null;
    const start = () => { busy++; clearTimeout(timer); timer = setTimeout(() => { if (busy > 0) work.hidden = false; }, 1500); };
    const stop = () => { busy = Math.max(0, busy - 1); if (busy === 0) { clearTimeout(timer); work.hidden = true; } };
    const hook = () => {
        try {
            window.Livewire.hook('request', ({ respond, fail }) => { start(); respond(() => stop()); fail(() => stop()); });
        } catch (e) { /* older or newer Livewire: no note */ }
    };
    window.Livewire ? hook() : document.addEventListener('livewire:init', hook);
})();
</script>
