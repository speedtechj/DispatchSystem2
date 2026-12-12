{{-- Part 87 (board 123 · O4) --}}
<x-filament-panels::page>
<div class="ds-cot" style="max-width: 42rem">
    <b class="text-[18px]">Driver sign-in</b>
    <label class="flex items-start gap-3 text-[14px]">
        <input type="radio" wire:model.live="signIn" value="password" class="mt-1">
        <span><b>Email + password, PIN if the driver sets one</b><br><small class="text-slate-500">The Driver app shows “Use email and password”. After signing in, drivers are asked once to set a PIN.</small></span>
    </label>
    <label class="flex items-start gap-3 text-[14px]">
        <input type="radio" wire:model.live="signIn" value="pin_only" class="mt-1">
        <span><b>PIN only</b><br><small class="text-slate-500">Email + password is hidden in the Driver app. A driver who forgets the PIN gets a one-time code from the office (Crew › the driver › Reset PIN).</small></span>
    </label>
    <div class="rounded-xl bg-[#fff4c6] p-3 text-[13.5px] leading-relaxed text-[#7a5a00]">
        <b>{{ $with }} of {{ $all }} drivers have a PIN.</b>
        @if ($without->isNotEmpty())
            {{ $without->count() }} without:
            {{ $without->take(12)->map(fn ($u) => \App\Support\People\People::name($u))->join(', ') }}{{ $without->count() > 12 ? ', …' : '' }}.
            <br><small>PIN only turns on when every driver has a PIN.</small>
        @endif
    </div>
    <small class="text-slate-500">Office, Admin and Warehouse always sign in with email + password. Drivers stay signed in on their phone for 30 days.</small>
    <button type="button" wire:click="save" class="ds-cot__btn is-dark">Save</button>
</div>
</x-filament-panels::page>
