{{-- Makes the current panel installable as its own app. --}}
<link rel="manifest" href="{{ url("/pwa/{$panel}/manifest") }}">
<meta name="theme-color" content="#0e2433">
<meta name="mobile-web-app-capable" content="yes">
<meta name="apple-mobile-web-app-capable" content="yes">
<meta name="apple-mobile-web-app-status-bar-style" content="black-translucent">
<meta name="apple-mobile-web-app-title" content="{{ $name }}">
<link rel="apple-touch-icon" href="{{ url("/pwa/{$panel}/icon/180?v={$version}") }}">
{{-- Part 50 (board 93): Light or Dark for the Scan app and the Driver app. Kept on the phone (not the account). Auto follows the phone. --}}
<script>
(function () {
    var KEY = 'ds-app-theme', mq = window.matchMedia ? matchMedia('(prefers-color-scheme: dark)') : null;
    function pick() { try { return localStorage.getItem(KEY) || 'auto'; } catch (e) { return 'auto'; } }
    function resolve(m) { return m === 'light' || m === 'dark' ? m : (mq && mq.matches ? 'dark' : 'light'); }
    window.dsTheme = pick;
    window.dsApplyTheme = function () {
        var t = resolve(pick()), root = document.documentElement, meta = document.querySelector('meta[name="theme-color"]');
        root.dataset.appTheme = t;
        root.classList.toggle('dark', t === 'dark');
        if (meta) meta.setAttribute('content', t === 'light' ? '#f3f6f8' : '#0e2433');
    };
    window.dsSetTheme = function (m) {
        try { localStorage.setItem(KEY, m); localStorage.setItem('theme', m === 'auto' ? 'system' : m); } catch (e) {}
        window.dsApplyTheme();
        window.dispatchEvent(new CustomEvent('ds-theme', { detail: m }));
    };
    window.dsApplyTheme();
    if (mq && mq.addEventListener) mq.addEventListener('change', window.dsApplyTheme);
    document.addEventListener('livewire:navigated', window.dsApplyTheme);
    document.addEventListener('DOMContentLoaded', window.dsApplyTheme);
})();
</script>
