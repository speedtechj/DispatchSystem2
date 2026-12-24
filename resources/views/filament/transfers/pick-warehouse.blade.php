{{-- Part 136 (board 163d): the other warehouses as cards: boxes waiting, sections, oldest box, last trip. --}}
@php($plan = $plan ?? [])
@php($path = $getStatePath())
@php($picked = (int) $getState())
<x-dynamic-component :component="$getFieldWrapperView()" :field="$field">
    <div style="display: grid; grid-template-columns: repeat(auto-fit, minmax(16rem, 1fr)); gap: .8rem">
        @forelse ($plan as $w)
            @php($on = $picked === $w['id'])
            <button type="button" wire:click="$set('{{ $path }}', {{ $w['id'] }})" wire:key="pw-{{ $w['id'] }}"
                style="text-align: left; border-radius: .9rem; padding: 1rem; background: #fff; cursor: pointer; display: flex; flex-direction: column; gap: .55rem; {{ $on ? 'box-shadow: 0 0 0 2.5px #0e2433, 0 .5rem 1.2rem rgb(14 36 51 / .1)' : 'box-shadow: 0 0 0 1px #dde3e8' }}">
                <span style="display: flex; align-items: center; gap: .6rem">
                    <span style="width: 1.35rem; height: 1.35rem; border-radius: 50%; display: grid; place-items: center; font-size: .8rem; font-weight: 900; {{ $on ? 'background: #0e2433; color: #fff' : 'box-shadow: inset 0 0 0 2px #dde3e8' }}">{{ $on ? '✓' : '' }}</span>
                    <b style="font-size: 1.05rem; color: #0e2433">{{ $w['name'] }}</b>
                </span>
                <span><b style="font-size: 2rem; line-height: 1; color: #0e2433">{{ number_format($w['boxes']) }}</b> <span style="color: #5b6b78; font-weight: 700">{{ $w['boxes'] === 1 ? 'box' : 'boxes' }} waiting</span></span>
                @if ($w['sections'])
                    <span style="display: flex; flex-wrap: wrap; gap: .35rem">
                        @foreach ($w['sections'] as $s)
                            <span style="display: inline-flex; align-items: center; gap: .35rem; padding: .2rem .6rem; border-radius: 999px; box-shadow: inset 0 0 0 1px #dde3e8; font-size: .78rem; font-weight: 800; color: #0e2433"><i style="width: .55rem; height: .55rem; border-radius: 3px; background: {{ $s['color'] ?: '#94a3b8' }}"></i>{{ $s['code'] }} {{ number_format($s['n']) }}</span>
                        @endforeach
                    </span>
                @else
                    <small style="color: #5b6b78">No section goes to this warehouse yet (Settings › Warehouse sections).</small>
                @endif
                <small style="color: #5b6b78; line-height: 1.6">
                    @if ($w['oldest'] !== null)
                        Oldest box waiting: <b style="color: {{ $w['oldest'] >= 2 ? '#c0392b' : '#0e2433' }}">{{ $w['oldest'] === 0 ? 'today' : $w['oldest'].' '.($w['oldest'] === 1 ? 'day' : 'days') }}</b><br>
                    @endif
                    Last trip: {{ $w['last'] ?? 'none yet' }}
                </small>
            </button>
        @empty
            <small style="color: #5b6b78">No other warehouse.</small>
        @endforelse
    </div>
    @if ($here ?? null)
        <small style="display: block; margin-top: .5rem; color: #5b6b78">You are in <b>{{ $here }}</b>, so it is not listed: a truck cannot go to its own warehouse.</small>
    @endif
</x-dynamic-component>
