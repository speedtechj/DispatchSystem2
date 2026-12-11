{{-- Part 74 (board 111): Dev panel › Email --}}
@php
    $card = 'rounded-2xl bg-white p-5 ring-1 ring-slate-200 dark:bg-white/5 dark:ring-white/10';
    $field = 'w-full rounded-xl border border-slate-200 bg-white px-3.5 py-2.5 text-[14px] dark:border-white/10 dark:bg-white/5';
    $label = 'flex flex-col gap-1.5 text-[13.5px] font-bold';
    $hint = 'text-[12.5px] font-normal text-slate-500';
@endphp
<x-filament-panels::page>
<div class="ds-ml flex flex-col gap-5 text-[#0e2433] dark:text-white">
    <p class="-mt-2 text-[14px] text-slate-500">How the system sends email: Box issue emails, the AI helper “Send email”, and password resets.</p>

    @if ($status['ok'])
        <div class="flex items-center gap-3 rounded-2xl border border-emerald-200 bg-emerald-50 px-5 py-4 dark:border-emerald-500/30 dark:bg-emerald-500/10">
            <b class="text-[22px] text-emerald-700">✓</b>
            <div><b>{{ $status['title'] }}</b><br><small class="text-slate-500">{{ $status['why'] }}{{ $today ? ' · '.$today.' test '.\Illuminate\Support\Str::plural('email', $today).' today' : '' }}</small></div>
        </div>
    @else
        <div class="flex items-center gap-3 rounded-2xl border border-red-200 bg-red-50 px-5 py-4 dark:border-red-500/30 dark:bg-red-500/10">
            <b class="text-[22px] text-red-700">✗</b>
            <div><b>{{ $status['title'] }}</b> {{ $status['why'] }}<br><small class="text-slate-500">Choose Gmail or another mail server below, save, then send a test.</small></div>
        </div>
    @endif

    <section class="{{ $card }} flex flex-col gap-4">
        <b class="text-[17px]">Send with</b>
        <div class="flex flex-wrap gap-2.5">
            @foreach ($modes as $k => $name)
                <button type="button" wire:click="pick('{{ $k }}')" @class(['rounded-xl border-2 px-4 py-2.5 font-extrabold', 'border-[#0e2433] bg-white dark:border-white dark:bg-white/10' => $mode === $k, 'border-slate-200 bg-slate-50 text-slate-600 dark:border-white/10 dark:bg-white/5 dark:text-slate-300' => $mode !== $k])>{{ $name }}@if ($savedMode === $k)<small class="ml-1.5 font-semibold text-emerald-700">· in use</small>@endif</button>
            @endforeach
        </div>

        @if ($mode === 'gmail')
            <div class="grid gap-4 md:grid-cols-2">
                <label class="{{ $label }}">Gmail address<input type="email" wire:model="username" class="{{ $field }}" placeholder="dispatch@gmail.com" autocomplete="off"><span class="{{ $hint }}">Emails go out from this account.</span>@error('username')<span class="text-[12.5px] text-red-600">{{ $message }}</span>@enderror</label>
                <label class="{{ $label }}">From name<input type="text" wire:model="from_name" class="{{ $field }}"><span class="{{ $hint }}">What the receiver sees.</span></label>
                <div class="{{ $label }}">App password
                    @if ($hasPassword && ! $changePassword)
                        <span class="{{ $field }} flex items-center justify-between font-mono">●●●● ●●●● ●●●● ●●●●<button type="button" wire:click="$set('changePassword', true)" class="font-sans font-bold text-[#2f6fb0]">Change</button></span>
                    @else
                        <input type="password" wire:model="password" class="{{ $field }} font-mono" placeholder="16 letters from Google" autocomplete="new-password">
                    @endif
                    <span class="{{ $hint }}">16 letters from Google. Not your Gmail password. Saved locked (encrypted); never shown again.</span>
                    @error('password')<span class="text-[12.5px] text-red-600">{{ $message }}</span>@enderror
                </div>
                <div class="rounded-xl bg-[#eef5fb] px-4 py-3 text-[13.5px] leading-relaxed dark:bg-white/5"><b>How to get an App password</b><br>1. Google Account › Security › turn on <b>2-Step Verification</b><br>2. Open <b>myaccount.google.com/apppasswords</b> › name it “Dispatch” › Create<br>3. Copy the 16 letters here. Type it in this page only, not in chat.</div>
            </div>
            <small class="text-slate-500">Gmail: smtp.gmail.com · port 587 · TLS, set by itself. Gmail sends up to about 500 emails a day.</small>
        @elseif ($mode === 'smtp')
            <div class="grid gap-4 md:grid-cols-[1fr_140px]">
                <label class="{{ $label }}">Host<input type="text" wire:model="host" class="{{ $field }}" placeholder="mail.yourcompany.com">@error('host')<span class="text-[12.5px] text-red-600">{{ $message }}</span>@enderror</label>
                <label class="{{ $label }}">Port<input type="number" wire:model="port" class="{{ $field }}" placeholder="587">@error('port')<span class="text-[12.5px] text-red-600">{{ $message }}</span>@enderror</label>
            </div>
            <div class="flex gap-2">
                @foreach (['tls' => 'TLS', 'ssl' => 'SSL', 'none' => 'None'] as $k => $n)
                    <button type="button" wire:click="$set('encryption', '{{ $k }}')" @class(['rounded-xl border-2 px-4 py-2 font-extrabold', 'border-[#0e2433] dark:border-white' => $encryption === $k, 'border-slate-200 text-slate-500 dark:border-white/10' => $encryption !== $k])>{{ $n }}</button>
                @endforeach
                <small class="self-center text-slate-500">TLS uses port 587, SSL uses 465.</small>
            </div>
            <div class="grid gap-4 md:grid-cols-2">
                <label class="{{ $label }}">Username<input type="text" wire:model="username" class="{{ $field }}" autocomplete="off">@error('username')<span class="text-[12.5px] text-red-600">{{ $message }}</span>@enderror</label>
                <div class="{{ $label }}">Password
                    @if ($hasPassword && ! $changePassword)
                        <span class="{{ $field }} flex items-center justify-between">●●●●●●●●<button type="button" wire:click="$set('changePassword', true)" class="font-bold text-[#2f6fb0]">Change</button></span>
                    @else
                        <input type="password" wire:model="password" class="{{ $field }}" autocomplete="new-password">
                    @endif
                    <span class="{{ $hint }}">Saved locked (encrypted); never shown again.</span>
                    @error('password')<span class="text-[12.5px] text-red-600">{{ $message }}</span>@enderror
                </div>
                <label class="{{ $label }}">From address<input type="email" wire:model="from_address" class="{{ $field }}">@error('from_address')<span class="text-[12.5px] text-red-600">{{ $message }}</span>@enderror</label>
                <label class="{{ $label }}">From name<input type="text" wire:model="from_name" class="{{ $field }}"></label>
            </div>
        @else
            <p class="rounded-xl bg-slate-50 px-4 py-3 text-[13.5px] dark:bg-white/5">Uses the <code>MAIL_…</code> lines in the server <code>.env</code>, as before. Now: mailer <b>{{ config('mail.default') }}</b>{{ in_array(config('mail.default'), ['log', 'array'], true) ? ' (written to the log only, not sent)' : '' }}.</p>
        @endif

        <div class="flex gap-2.5">
            <button type="button" wire:click="save" wire:loading.attr="disabled" class="rounded-xl bg-[#0e2433] px-5 py-2.5 font-extrabold text-white dark:bg-white dark:text-[#0e2433]">Save</button>
            <button type="button" wire:click="cancel" class="rounded-xl border border-slate-200 bg-white px-4 py-2.5 font-bold dark:border-white/10 dark:bg-white/5">Cancel</button>
        </div>
    </section>

    <section class="{{ $card }} flex flex-col gap-4">
        <b class="text-[17px]">Send a test email</b>
        <div class="flex flex-wrap items-end gap-3">
            <label class="{{ $label }} w-full max-w-[420px]">Send to<input type="email" wire:model="testTo" class="{{ $field }}"><span class="{{ $hint }}">Your email is filled in. Uses the saved setting.</span>@error('testTo')<span class="text-[12.5px] text-red-600">{{ $message }}</span>@enderror</label>
            <button type="button" wire:click="sendTest" wire:loading.attr="disabled" wire:target="sendTest" class="mb-6 rounded-xl bg-[#f6be00] px-5 py-2.5 font-black text-[#0a1219]"><span wire:loading.remove wire:target="sendTest">✉️ Send test email</span><span wire:loading wire:target="sendTest">Sending…</span></button>
        </div>
        @if ($tests->isNotEmpty())
            <table class="w-full text-[13.5px]">
                <tr class="text-left text-slate-500"><th class="p-2">When</th><th class="p-2">To</th><th class="p-2">With</th><th class="p-2">Result</th></tr>
                @foreach ($tests as $t)
                    <tr class="border-t border-slate-100 dark:border-white/10">
                        <td class="p-2 whitespace-nowrap">{{ $t->created_at->format($t->created_at->isToday() ? 'g:i A' : 'M j · g:i A') }}</td>
                        <td class="p-2">{{ $t->to }}</td>
                        <td class="p-2 whitespace-nowrap">{{ preg_replace('/^\S+ /u', '', $modes[$t->mode] ?? $t->mode) }}</td>
                        <td @class(['p-2 font-bold', 'text-emerald-700' => $t->ok, 'text-red-700' => ! $t->ok])>{{ $t->ok ? '✓ Sent in '.number_format($t->ms / 1000, 1).' s · look in Inbox or Spam' : '✗ '.$t->message }}</td>
                    </tr>
                @endforeach
            </table>
        @endif
    </section>
    {{-- Part 75 (board 112): Usage --}}
    @php
        $u = $usage; $pct = min(100, round($u['today'] / max(1, $u['limit']) * 100));
        $barColor = $pct >= 96 ? '#c0392b' : ($pct >= 80 ? '#f6be00' : '#1f8a5b');
        $mx = max(1, max($u['days'] ?: [0]));
        $kindColor = ['damage' => '#c0392b', 'issue' => '#2f6fb0', 'ai' => '#7a5aa8', 'test' => '#9fb3c2', 'reset' => '#5b6b78', 'other' => '#cfd7dd'];
    @endphp
    <section class="{{ $card }} flex flex-col gap-4">
        <b class="text-[17px]">Usage</b>
        <div class="grid gap-3 md:grid-cols-3">
            <div class="rounded-xl bg-slate-50 p-4 dark:bg-white/5"><small class="text-slate-500">Today</small><div class="text-[30px] font-black leading-tight">{{ $u['today'] }} <span class="text-[16px] text-slate-500">/ {{ $u['limit'] }}</span></div>
                <div class="h-2.5 overflow-hidden rounded-full bg-slate-200 dark:bg-white/10"><span class="block h-full" style="width: {{ max(1, $pct) }}%; background: {{ $barColor }}"></span></div>
                <div class="mt-1.5 flex items-center gap-2 text-[12.5px] text-slate-500">Daily limit <input type="number" wire:model="dailyLimit" class="w-20 rounded-lg border border-slate-200 px-2 py-0.5 dark:border-white/10 dark:bg-white/5"><button type="button" wire:click="saveLimit" class="font-bold text-[#2f6fb0]">Save</button><span>· Gmail ≈ 500</span></div></div>
            <div class="rounded-xl bg-slate-50 p-4 dark:bg-white/5"><small class="text-slate-500">This month</small><div class="text-[30px] font-black leading-tight">{{ $u['month'] }}</div><small class="font-extrabold text-emerald-700">✓ {{ $u['monthOk'] }} sent</small> · <small class="font-extrabold text-red-700">✗ {{ $u['monthFail'] }} failed</small></div>
            <div class="rounded-xl bg-slate-50 p-4 dark:bg-white/5"><small class="text-slate-500">Damage emails waiting</small><div class="text-[30px] font-black leading-tight">{{ $u['waiting'] }}</div><small class="text-slate-500">{{ $u['next'] ? 'Next sends '.\Illuminate\Support\Carbon::parse($u['next'])->format('g:i A') : 'None waiting' }}</small></div>
        </div>
        <div class="grid gap-6 lg:grid-cols-[auto_1fr_1fr]">
            <div><small class="text-slate-500">Last 30 days</small>
                <div class="flex h-[110px] items-end gap-[4px]">@foreach ($u['days'] as $d => $n)<span title="{{ \Illuminate\Support\Carbon::parse($d)->format('M j') }} · {{ $n }}" class="w-[11px] rounded-t" style="height: {{ max(2, round($n / $mx * 110)) }}px; background: {{ $loop->last ? '#f6be00' : '#9fb3c2' }}"></span>@endforeach</div>
                <small class="text-slate-500">{{ \Illuminate\Support\Carbon::parse(array_key_first($u['days']) ?? now())->format('M j') }} → today</small></div>
            <div class="flex flex-col gap-1.5 text-[14px]"><b>By kind · this month</b>
                @forelse ($u['kinds'] as $k => $n)<div class="flex items-center gap-2"><span class="h-3 w-3 rounded" style="background: {{ $kindColor[$k] ?? '#cfd7dd' }}"></span><span class="flex-1">{{ $kinds[$k] ?? $k }}</span><b>{{ $n }}</b></div>@empty<small class="text-slate-500">No email sent yet this month.</small>@endforelse</div>
            <div class="flex flex-col gap-1.5 text-[14px]"><b>By consolidator · this month</b>
                @forelse ($u['cons'] as $name => $n)<div class="flex justify-between"><span>{{ $name }}</span><b>{{ $n }}</b></div>@empty<small class="text-slate-500">None yet.</small>@endforelse</div>
        </div>
        <div class="flex flex-wrap items-center gap-2">
            <input type="search" wire:model.live.debounce.300ms="logSearch" class="{{ $field }} max-w-[520px] flex-1" placeholder="🔎 Search invoice, email or subject">
            <button type="button" wire:click="$set('failedOnly', false)" @class(['rounded-full px-3 py-1 text-[12.5px] font-extrabold', 'bg-[#0e2433] text-white' => ! $failedOnly, 'bg-slate-100 dark:bg-white/10' => $failedOnly])>All</button>
            <button type="button" wire:click="$set('failedOnly', true)" @class(['rounded-full px-3 py-1 text-[12.5px] font-extrabold', 'bg-red-700 text-white' => $failedOnly, 'bg-red-50 text-red-700' => ! $failedOnly])>✗ Failed only</button>
        </div>
        @if ($logs->isNotEmpty())
            <table class="w-full text-[13.5px]">
                <tr class="text-left text-slate-500"><th class="p-2">When</th><th class="p-2">Kind</th><th class="p-2">To</th><th class="p-2">Box</th><th class="p-2">Result</th></tr>
                @foreach ($logs as $l)
                    <tr class="border-t border-slate-100 dark:border-white/10">
                        <td class="p-2 whitespace-nowrap">{{ $l->created_at?->isToday() ? $l->created_at->format('g:i A') : $l->created_at?->format('M j · g:i A') }}</td>
                        <td class="p-2">{{ preg_replace('/ emails?$/', '', $kinds[$l->kind] ?? $l->kind) }}</td>
                        <td class="p-2">{{ $l->to }}</td>
                        <td class="p-2">{{ $l->invoice ?: '—' }}</td>
                        <td @class(['p-2 font-bold', 'text-emerald-700' => $l->ok, 'text-red-700' => ! $l->ok])>{{ $l->ok ? '✓ Sent'.($l->photos ? ' · '.$l->photos.' '.\Illuminate\Support\Str::plural('photo', $l->photos) : '') : '✗ '.$l->error }}</td>
                    </tr>
                @endforeach
            </table>
        @else
            <small class="text-slate-500">No email yet{{ $failedOnly || $logSearch ? ' for this search' : '' }}.</small>
        @endif
        <small class="text-slate-500">Counts the emails this system sent. Emails sent by hand from the same Gmail are not counted here, but Gmail counts them in its 500 a day.</small>
    </section>
    <p class="text-[12.5px] text-slate-500">Kept after a Database refresh. Only developers see this page. Every save and test goes in the Dev log.</p>
</div>
</x-filament-panels::page>
