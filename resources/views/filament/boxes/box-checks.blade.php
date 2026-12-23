<x-filament-panels::page>
{{-- Part 129 (board 160b, D): who checked which box in the Scan app, and the problems found --}}
<div style="display: flex; flex-direction: column; gap: 1rem">
    <div style="display: flex; gap: .75rem; align-items: center; flex-wrap: wrap">
        <input type="date" wire:model.live="day" class="ds-te__input">
        <label style="display: flex; gap: .4rem; align-items: center"><input type="checkbox" wire:model.live="problems"> Problems only</label>
        <small style="color: #5b6b78">{{ $total }} {{ \Illuminate\Support\Str::plural('check', $total) }} this day · Scan app › 🔎 Box check</small>
    </div>
    <div style="background: #fff; border-radius: 1rem; box-shadow: 0 0 0 1px #e5e9ed; overflow: hidden">
        @forelse ($rows as $r)
            <div style="display: grid; grid-template-columns: 6rem 7rem 1.4fr 1.6fr 9rem; gap: .8rem; padding: .7rem 1rem; border-top: 1px solid #eef1f4; align-items: center; font-size: .9rem">
                <small style="color: #5b6b78">{{ $r['at']?->format('g:i A') }}</small>
                <a href="{{ $historyUrl($r['boxId']) }}" style="font-weight: 800; text-decoration: underline">{{ $r['box'] }}</a>
                <b style="color: {{ ['bad' => '#c0392b', 'warn' => '#b45309', 'ok' => '#1f8a5b'][$r['result']] ?? '#0e2433' }}">{{ $r['title'] }}</b>
                <span style="color: #5b6b78">{{ $r['todo'] }}</span>
                <small>{{ $r['who'] }}</small>
            </div>
        @empty
            <div style="padding: 1rem; color: #5b6b78">No box checks{{ $problems ? ' with a problem' : '' }} this day.</div>
        @endforelse
    </div>
</div>
</x-filament-panels::page>
