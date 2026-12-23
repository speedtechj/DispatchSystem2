{{-- Makes the current panel installable as its own app. --}}
<link rel="manifest" href="{{ url("/pwa/{$panel}/manifest") }}">
<meta name="theme-color" content="#0e2433">
<meta name="mobile-web-app-capable" content="yes">
<meta name="apple-mobile-web-app-capable" content="yes">
<meta name="apple-mobile-web-app-status-bar-style" content="black-translucent">
<meta name="apple-mobile-web-app-title" content="{{ $name }}">
<link rel="apple-touch-icon" href="{{ url("/pwa/{$panel}/icon/180?v={$version}") }}">
{{-- Part 133 (board 162c): the iPhone / iPad opening picture (the 3D splash), one per screen size; files in public/img/splash --}}
@foreach ([[430, 932, 3], [393, 852, 3], [428, 926, 3], [390, 844, 3], [375, 812, 3], [414, 896, 3], [414, 896, 2], [375, 667, 2], [414, 736, 3], [360, 780, 3], [1024, 1366, 2], [820, 1180, 2], [834, 1194, 2], [768, 1024, 2]] as [$sw, $sh, $sr])
    @if (is_file(public_path("img/splash/{$panel}-{$sw}x{$sh}@{$sr}.png")))
<link rel="apple-touch-startup-image" media="(device-width: {{ $sw }}px) and (device-height: {{ $sh }}px) and (-webkit-device-pixel-ratio: {{ $sr }}) and (orientation: portrait)" href="{{ url("img/splash/{$panel}-{$sw}x{$sh}@{$sr}.png") }}">
    @endif
@endforeach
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
