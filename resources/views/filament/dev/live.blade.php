<x-filament-panels::page>
@assets
@include('filament.chat.head')
@endassets
@php
    $card = 'flex flex-col gap-3 rounded-2xl bg-white p-5 ring-1 ring-slate-200 dark:bg-white/5 dark:ring-white/10';
    $dot = fn ($ok) => $ok ? 'bg-[#17895e] text-white' : 'bg-slate-200 text-slate-600 dark:bg-white/10 dark:text-slate-300';
    $copy = "{ ok: false, go(t) { navigator.clipboard.writeText(t).then(() => { this.ok = true; setTimeout(() => this.ok = false, 1500) }) } }";
    $steps = [
        ['n' => 1, 'ok' => $configured, 't' => 'Gumawa ng keys', 'd' => 'Ang system ang gagawa ng REVERB keys at ilalagay sa .env. Walang account sa labas; atin lang ang keys.'],
        ['n' => 2, 'ok' => $scheduler || $keepSeen, 't' => 'Plesk › Scheduled Tasks', 'd' => $scheduler ? 'Tumatakbo na ang scheduler (schedule:run), kasama na ang reverb:keep. Walang kailangang idagdag.' : 'Idagdag ang task na ito, bawat minuto (Run a command · Cron style * * * * *). Pinapaandar nito ang Reverb kapag patay.'],
        ['n' => 3, 'ok' => $test['steps']['nginx']['ok'] ?? false, 't' => 'Plesk › Apache & nginx Settings', 'd' => 'I-paste sa “Additional nginx directives”, tapos OK. Dinadala nito ang wss:// papunta sa Reverb.'],
        ['n' => 4, 'ok' => $test['ok'] ?? false, 't' => 'Subukan', 'd' => 'Titingnan kung naka-install, may keys, tumatakbo, at dumadaan sa nginx.'],
    ];
@endphp
<div class="flex max-w-[1100px] flex-col gap-4 text-[#0e2433] dark:text-white">
    <div class="grid gap-3 md:grid-cols-4">
        @foreach ([['Package', $installed ? 'Naka-install' : 'Wala pa', $installed], ['Keys sa .env', $configured ? 'Naka-set' : 'Wala pa', $configured], ['Reverb server', $up ? 'Tumatakbo' : 'Patay', $up], ['Live', $enabled ? 'Naka-on' : 'Naka-off', $enabled]] as [$t, $v, $ok])
            <span @class(['flex flex-col gap-0.5 rounded-xl px-4 py-3 ring-1', 'bg-[#17895e]/5 ring-[#17895e]/30' => $ok, 'bg-[#fff1dc] ring-[#f0a93b]/50 dark:bg-[#f0a93b]/10' => ! $ok])><small class="text-[12px] font-bold text-slate-500">{{ $t }}</small><b class="text-[17px]">{{ $v }}</b></span>
        @endforeach
    </div>
    @unless ($installed)
        <div class="rounded-2xl bg-[#fde7e4] px-5 py-3.5 text-[13.5px] text-[#a3241b] dark:bg-[#d64236]/10">Hindi pa naka-install ang <b>laravel/reverb</b>. Sa server: <code class="font-mono">composer require laravel/reverb</code> (tinatanong ito ng part51 script). Gumagana pa rin ang chat: bawat {{ $poll }} segundo.</div>
    @endunless
    @if ($lastError)
        <div class="rounded-xl bg-[#fde7e4]/60 px-4 py-2 font-mono text-[12.5px] dark:bg-[#d64236]/10">Huling error: {{ $lastError }}</div>
    @endif

    <div class="flex rounded-xl bg-white p-1 ring-1 ring-slate-200 dark:bg-white/5 dark:ring-white/10 self-start">
        <button type="button" wire:click="$set('way', 'a')" @class(['h-9 rounded-lg px-4 text-[13px] font-bold', 'bg-[#0e2433] text-white dark:bg-white dark:text-[#0e2433]' => $way === 'a'])>Paraan A · sa browser + Plesk</button>
        <button type="button" wire:click="$set('way', 'b')" @class(['h-9 rounded-lg px-4 text-[13px] font-bold', 'bg-[#0e2433] text-white dark:bg-white dark:text-[#0e2433]' => $way === 'b'])>Paraan B · isang script (SSH root)</button>
    </div>

    @if ($way === 'a')
        <section class="{{ $card }}">
            @foreach ($steps as $s)
                <div class="flex gap-4 border-t border-slate-100 pt-3 first:border-0 first:pt-0 dark:border-white/10">
                    <span class="grid size-9 shrink-0 place-items-center rounded-full text-[14px] font-black {{ $dot($s['ok']) }}">{{ $s['ok'] ? '✓' : $s['n'] }}</span>
                    <div class="flex min-w-0 flex-1 flex-col gap-2">
                        <b class="text-[15px]">{{ $s['t'] }}</b>
                        <small class="text-[13px] text-slate-500">{{ $s['d'] }}</small>
                        @if ($s['n'] === 1)
                            <button type="button" wire:click="setupKeys" class="self-start rounded-xl bg-[#f6be00] px-4 py-2 text-[13.5px] font-black text-[#0e2433]">{{ $configured ? 'Nasa .env na · suriin ulit' : 'I-setup' }}</button>
                        @elseif ($s['n'] === 2 && ! $scheduler)
                            <div class="flex items-start gap-2" x-data="{{ $copy }}"><pre class="min-w-0 flex-1 overflow-x-auto rounded-xl bg-[#0e2433] px-4 py-3 font-mono text-[12.5px] text-white">{{ $task }}</pre><button type="button" x-on:click="go(@js($task))" class="rounded-lg bg-[#f6f8fa] px-3 py-2 text-[12.5px] font-bold ring-1 ring-slate-200 dark:bg-white/10" x-text="ok ? '✓ Nakopya' : 'Kopyahin'"></button></div>
                        @elseif ($s['n'] === 3)
                            <div class="flex items-start gap-2" x-data="{{ $copy }}"><pre class="min-w-0 flex-1 overflow-x-auto rounded-xl bg-[#0e2433] px-4 py-3 font-mono text-[12.5px] text-white">{{ $nginx }}</pre><button type="button" x-on:click="go(@js($nginx))" class="rounded-lg bg-[#f6f8fa] px-3 py-2 text-[12.5px] font-bold ring-1 ring-slate-200 dark:bg-white/10" x-text="ok ? '✓ Nakopya' : 'Kopyahin'"></button></div>
                        @elseif ($s['n'] === 4)
                            <button type="button" wire:click="runTest" class="self-start rounded-xl bg-[#0e2433] px-4 py-2 text-[13.5px] font-bold text-white dark:bg-white dark:text-[#0e2433]"><span wire:loading.remove wire:target="runTest">Subukan</span><span wire:loading wire:target="runTest">Sinusubukan…</span></button>
                            @if ($test)
                                <div class="grid gap-1.5">
                                    @foreach ($test['steps'] as $k => $r)
                                        <span class="flex items-center gap-2 text-[13px]"><b @class(['w-5', 'text-[#17895e]' => $r['ok'], 'text-[#d64236]' => ! $r['ok']])>{{ $r['ok'] ? '✓' : '✕' }}</b><span class="w-24 font-mono">{{ $k }}</span><span class="text-slate-500">{{ $r['note'] }}</span></span>
                                    @endforeach
                                </div>
                            @endif
                        @endif
                    </div>
                </div>
            @endforeach
        </section>
    @else
        <section class="{{ $card }}">
            <b class="text-[15px]">Isang script, bilang root (SSH)</b>
            <small class="-mt-2 text-[13px] text-slate-500">Gagawa ng keys, systemd service (laging tumatakbo, bilang may-ari ng site), idadagdag ang nginx directives sa Plesk, ire-reload, at susubukan. Ligtas ulitin.</small>
            <div class="flex items-start gap-2" x-data="{{ $copy }}"><pre class="min-w-0 flex-1 overflow-x-auto rounded-xl bg-[#0e2433] px-4 py-3 font-mono text-[12.5px] text-white">{{ $script }}</pre><button type="button" x-on:click="go(@js($script))" class="rounded-lg bg-[#f6f8fa] px-3 py-2 text-[12.5px] font-bold ring-1 ring-slate-200 dark:bg-white/10" x-text="ok ? '✓ Nakopya' : 'Kopyahin'"></button></div>
            <button type="button" wire:click="runTest" class="self-start rounded-xl bg-[#0e2433] px-4 py-2 text-[13.5px] font-bold text-white dark:bg-white dark:text-[#0e2433]">Subukan pagkatapos</button>
            @if ($test)
                <div class="grid gap-1.5">@foreach ($test['steps'] as $k => $r)<span class="flex items-center gap-2 text-[13px]"><b @class(['w-5', 'text-[#17895e]' => $r['ok'], 'text-[#d64236]' => ! $r['ok']])>{{ $r['ok'] ? '✓' : '✕' }}</b><span class="w-24 font-mono">{{ $k }}</span><span class="text-slate-500">{{ $r['note'] }}</span></span>@endforeach</div>
            @endif
        </section>
    @endif


    {{-- Part 52c: test from this browser: does the socket connect through nginx, and does a message from the server arrive? --}}
    <section class="{{ $card }}" x-data="{ steps: [], busy: false,
        add(ok, t) { this.steps.push({ ok, t }) },
        async run() {
            this.steps = []; this.busy = true;
            const cfg = @js($browserCfg);
            if (! cfg) { this.add(false, 'Hindi pa naka-setup ang keys (step 1).'); this.busy = false; return; }
            const echo = await window.dsLive(cfg);
            if (! echo) { this.add(false, 'Hindi ma-load ang Echo/Pusher: ' + (window.dsLiveWhy || '?')); this.busy = false; return; }
            for (let i = 0; i < 16 && window.dsLiveState === 'connecting'; i++) await new Promise((r) => setTimeout(r, 500));
            if (window.dsLiveState !== 'connected') { this.add(false, 'Hindi kumonekta ang browser sa wss://' + cfg.host + '/app/… (' + (window.dsLiveWhy || window.dsLiveState) + '). Karaniwang dahilan: kulang ang nginx “location ^~ /app/” (step 3), o patay ang Reverb.'); this.busy = false; return; }
            this.add(true, 'Konektado ang browser sa Reverb (wss://' + cfg.host + ').');
            const token = Math.random().toString(36).slice(2, 10);
            let got = false;
            echo.channel('live-test.' + token).listen('.ping', () => { got = true; });
            await new Promise((r) => setTimeout(r, 800));
            const sent = await $wire.ping(token);
            if (sent !== 'ok') { this.add(false, sent); this.busy = false; return; }
            for (let i = 0; i < 10 && ! got; i++) await new Promise((r) => setTimeout(r, 500));
            this.add(got, got ? 'Dumating sa browser ang padala ng server: gumagana ang Live.' : 'Naipadala ng server pero hindi dumating sa browser sa loob ng 5 segundo.');
            echo.leave('live-test.' + token);
            this.busy = false;
        } }">
        <b class="text-[15px]">Subukan mula sa browser na ito</b>
        <small class="-mt-2 text-[13px] text-slate-500">Titingnan kung kumokonekta ang browser sa Reverb sa nginx, at kung dumarating ang padala ng server. Ito ang ginagawa ng chat.</small>
        <button type="button" x-on:click="run()" :disabled="busy" class="self-start rounded-xl bg-[#0e2433] px-4 py-2 text-[13.5px] font-bold text-white disabled:opacity-50 dark:bg-white dark:text-[#0e2433]"><span x-text="busy ? 'Sinusubukan…' : 'Subukan sa browser'"></span></button>
        <template x-for="(s, i) in steps" :key="i"><span class="flex gap-2 text-[13px]"><b :class="s.ok ? 'text-[#17895e]' : 'text-[#d64236]'" x-text="s.ok ? '✓' : '✕'"></b><span x-text="s.t"></span></span></template>
    </section>

    <div class="grid gap-4 md:grid-cols-2">
        <section class="{{ $card }}">
            <b class="text-[15px]">Saan gagamitin ang Live</b>
            <button type="button" wire:click="toggleLive" class="self-start rounded-xl px-4 py-2 text-[13.5px] font-bold {{ $dot($enabled) }}">{{ $enabled ? '✓ Naka-on ang Live' : 'Naka-off ang Live' }}</button>
            @foreach ($uses as [$t, $d, $ok])
                <span class="flex items-center gap-3 text-[13.5px]"><b @class(['w-5', 'text-[#17895e]' => $ok, 'text-slate-400' => ! $ok])>{{ $ok ? '✓' : '·' }}</b><span class="flex flex-col"><b>{{ $t }}</b><small class="text-slate-500">{{ $d }}</small></span></span>
            @endforeach
            <span class="flex flex-wrap items-center gap-2 border-t border-slate-100 pt-3 text-[13px] dark:border-white/10">Kapag walang Live, kumuha bawat
                @foreach ([5, 10, 30] as $s)<button type="button" wire:click="setPoll({{ $s }})" class="rounded-lg px-3 py-1 font-bold {{ $dot($poll === $s) }}">{{ $s }} seg</button>@endforeach
            </span>
        </section>
        <section class="{{ $card }}">
            <b class="text-[15px]">Mga channel</b>
            <small class="-mt-2 text-[13px] text-slate-500">Ang system ang gumagawa ng channel; ang pangalan ay galing sa trabaho (chat, trip, hub). Hindi nakakakita ang hub ng channel ng ibang hub.</small>
            @foreach ($channels as [$c, $t, $d, $ok])
                <span class="flex items-start gap-3 text-[13px]"><code class="w-[170px] shrink-0 font-mono text-[12px]">{{ $c }}</code><span class="flex flex-col"><b @class(['text-slate-400' => ! $ok])>{{ $t }}</b><small class="text-slate-500">{{ $d }}</small></span></span>
            @endforeach
        </section>
    </div>
</div>
</x-filament-panels::page>
