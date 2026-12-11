{{-- Part 81 (board 118 D5) --}}
<x-filament-panels::page>
<div class="ds-cot" style="max-width: 40rem">
    <b class="text-[18px]">Show trips made on or after</b>
    <div class="flex flex-wrap items-center gap-3">
        <input type="date" wire:model.live="from" aria-label="Show trips made on or after" class="rounded-lg border-0 px-3 py-2 font-bold ring-1 ring-slate-300 dark:bg-white/5 dark:ring-white/20">
        <small class="text-slate-500">The day the new system started. Empty: every trip.</small>
    </div>
    <div class="flex flex-col gap-1.5 text-[14px]">
        @foreach (\App\Support\Trips\ScanTrips::GROUPS as $k => $label)
            <label class="flex items-center gap-2"><input type="checkbox" wire:model="groups.{{ $k }}" class="rounded"> {{ $label }}</label>
        @endforeach
    </div>
    @if ($from)
        <div class="rounded-xl bg-slate-100 p-3 text-[13.5px] leading-relaxed dark:bg-white/5">
            Before {{ \Illuminate\Support\Carbon::parse($from)->format('M j') }}: <b>{{ number_format($hidden['total']) }} trips</b> hidden in the Scan app
            @if ($hidden['places'])({{ collect($hidden['places'])->map(fn ($n, $p) => $p.' '.$n)->join(' · ') }})@endif.<br>
            Not deleted: the office still has them in Trips, Box history and Find a box.
        </div>
    @endif
    <button type="button" wire:click="save" class="ds-cot__btn is-dark">Save</button>
</div>
</x-filament-panels::page>
