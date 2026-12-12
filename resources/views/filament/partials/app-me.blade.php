{{-- Part 50 (board 93): the avatar opens this sheet: who is signed in, Light or Dark, Help, Install, Sign out. --}}
@php($avatarClass ??= '')
@php($help ??= null)
@php($pinUrl ??= null)
<span class="ds-me" x-data="{ open: false, mode: (window.dsTheme ? window.dsTheme() : 'auto') }" x-on:ds-theme.window="mode = $event.detail">
    <button type="button" class="ds-sa__avatar {{ $avatarClass }}" x-on:click="open = true" aria-label="Menu">{{ $initials }}</button>
    <template x-teleport="body">
        <div class="ds-me__wrap" x-show="open" x-transition.opacity x-on:click.self="open = false" x-on:keydown.escape.window="open = false" style="display: none">
            <div class="ds-me__sheet" role="dialog" aria-label="Menu">
                <span class="ds-me__grab"></span>
                <span class="ds-me__who"><span class="ds-sa__avatar {{ $avatarClass }}">{{ $initials }}</span><span><b>{{ $name }}</b><small>{{ $place }}</small></span></span>
                <span class="ds-me__label">Itsura</span>
                <span class="ds-me__seg">
                    @foreach (['auto' => ['🌓', 'Auto'], 'light' => ['☀', 'Light'], 'dark' => ['☾', 'Dark']] as $k => [$ic, $t])
                        <button type="button" x-on:click="window.dsSetTheme && window.dsSetTheme('{{ $k }}'); mode = '{{ $k }}'" x-bind:class="mode === '{{ $k }}' && 'is-on'"><i>{{ $ic }}</i>{{ $t }}</button>
                    @endforeach
                </span>
                <small class="ds-me__note" x-text="mode === 'auto' ? 'Sinusundan ang phone: light sa araw, dark sa gabi.' : (mode === 'light' ? 'Laging Light sa phone na ito.' : 'Laging Dark sa phone na ito.')"></small>
                <span class="ds-me__list">
                    <button type="button" x-on:click="open = false; $dispatch('open-help'{{ $help ? ", { slug: '".$help."' }" : '' }})">Help <i>›</i></button>
                    <button type="button" x-on:click="open = false; window.dsInstallApp && window.dsInstallApp()">Install the app <i>›</i></button>
                    @if ($pinUrl)
                        <a href="{{ $pinUrl }}">Use a PIN <i>›</i></a> {{-- Part 87 --}}
                    @endif
                    <form method="POST" action="{{ filament()->getLogoutUrl() }}">@csrf<button type="submit">Sign out <i>›</i></button></form>
                </span>
            </div>
        </div>
    </template>
</span>
