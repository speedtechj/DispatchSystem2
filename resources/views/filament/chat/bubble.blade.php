{{-- Part 52: 💬 with the number of unread messages (Scan app, Driver app). Asks every 20 s; a short buzz when a new one comes.
     Nothing covers the camera: only the number changes. --}}
@if (\App\Support\Chat\Chats::ready())
    <a href="{{ $url }}" class="ds-dr__chat" aria-label="Chat"
       x-data="{ n: {{ (int) ($n ?? array_sum(\App\Support\Chat\Chats::unread(auth()->user()))) }}, t: null,
           async ask() { try { const r = await fetch(@js(route('chat.unread')), { headers: { Accept: 'application/json' }, credentials: 'same-origin', cache: 'no-store' }); if (! r.ok) return; const j = await r.json(); if (j.n > this.n && navigator.vibrate) navigator.vibrate(120); this.n = j.n } catch (e) {} } }"
       x-init="t = setInterval(() => ask(), 20000)" x-on:livewire:navigating.window="clearInterval(t)">💬<em x-show="n > 0" x-text="n" x-cloak></em></a>
@endif
