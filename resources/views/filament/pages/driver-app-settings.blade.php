{{-- Part 87 (board 123 · O4) --}}
<x-filament-panels::page>
@if ($pins)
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
@endif

{{-- Part 93 (board 129) --}}
<div class="ds-cot" style="max-width: 42rem; margin-top: 1.25rem">
    <b class="text-[18px]">Trip not taken by the driver</b>
    <small class="text-slate-500">A popup in Admin, Warehouse and Partner hub when a trip is ready but the driver has not tapped “I take the trip”.</small>
    <label class="flex items-start gap-3 text-[14px]">
        <input type="radio" wire:model.live="ntMode" value="after" class="mt-1">
        <span><b>After loading is done</b> · wait
            <input type="number" min="5" max="600" step="5" wire:model="ntWait" style="width:5rem;padding:2px 8px;border-radius:6px;border:1px solid #cbd5e1;font-size:14px;background:transparent"> min
            <br><small class="text-slate-500">For trucks that leave right after loading.</small></span>
    </label>
    <label class="flex items-start gap-3 text-[14px]">
        <input type="radio" wire:model.live="ntMode" value="day" class="mt-1">
        <span><b>On the departure day</b> · at
            <input type="time" wire:model="ntAt" style="padding:2px 8px;border-radius:6px;border:1px solid #cbd5e1;font-size:14px;background:transparent">
            <br><small class="text-slate-500">For trucks loaded the night before. A trip with no departure date uses “after loading”.</small></span>
    </label>
    <span class="text-[14px]">Show again every
        <select wire:model="ntEvery" style="padding:2px 8px;border-radius:6px;border:1px solid #cbd5e1;font-size:14px;background:transparent">
            @foreach ([30 => '30 min', 60 => '1 hour', 120 => '2 hours', 240 => '4 hours'] as $v => $l)
                <option value="{{ $v }}">{{ $l }}</option>
            @endforeach
        </select>
    </span>
    <span style="display:flex;flex-wrap:wrap;align-items:center;gap:1rem;font-size:14px">Popup for:
        @foreach (\App\Support\Trips\NotTaken::PANELS as $k => $l)
            <label style="display:flex;align-items:center;gap:.35rem"><input type="checkbox" wire:model="ntPanels" value="{{ $k }}"> {{ $l }}</label>
        @endforeach
    </span>
    <small class="text-slate-500">Each person sees their own hub’s trips. “Remind me in 30 min” hides it for that person only.</small>
    <button type="button" wire:click="saveNotTaken" class="ds-cot__btn is-dark">Save</button>
</div>
</x-filament-panels::page>
