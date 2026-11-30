{{-- Part 49: Developer panel sign-in. Same layout as Admin, red chip so it is never mistaken for it. --}}
<div class="ds-auth ds-auth--admin">
    <section class="ds-auth-admin__story">
        <x-auth.company tone="dark">
            <span class="ds-company__sub ds-company__sub--accent">Developer</span>
        </x-auth.company>
        <div class="ds-auth-admin__pitch">
            <h1>Developer panel</h1>
            <p>System status, Setup guide, Health, and Database refresh. Only developer accounts can sign in here.</p>
        </div>
        <div class="ds-auth-admin__foot">Dispatch &amp; delivery system</div>
        <div class="ds-auth-admin__ribs" aria-hidden="true"></div>
    </section>
    <section class="ds-auth__form-side">
        <div class="ds-auth__form">
            <span class="ds-auth__chip" style="background:#d64236;color:#fff">Developer</span>
            <h2 class="ds-auth__title">Sign in</h2>
            <p class="ds-auth__lead">Developer accounts are made on the server with <code>php artisan dev:grant</code>.</p>
            {{ $this->content }}
            <p class="ds-auth__help">Lost the password? On the server: <code>php artisan dev:reset-password your@email</code></p>
        </div>
    </section>
</div>
