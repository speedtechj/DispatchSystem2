{{-- Part 94 (board 130): print the trip's invoices in load order, in parts of the print limit --}}
<div x-data="{ order: @js($start) }" style="display: flex; flex-direction: column; gap: 0.8rem; font-size: 0.9rem">
    <div>
        <small style="font-weight: 600; opacity: 0.7">Order</small>
        <div style="display: inline-flex; margin-left: 0.5rem; border-radius: 0.6rem; overflow: hidden; box-shadow: 0 0 0 1px rgb(127 140 150 / 0.4)">
            @foreach (['door' => 'Door first', 'front' => 'Front first', 'planned' => 'Planned stops'] as $k => $l)
                <button type="button" x-on:click="order = @js($k)" style="padding: 0.4rem 0.8rem; font-weight: 700"
                        x-bind:style="order === @js($k) ? 'background:#0e2433;color:#fff' : ''">{{ $l }}</button>
            @endforeach
        </div>
    </div>

    @php($n = count($sets['door'] ?? []))
    <div style="padding: 0.55rem 0.75rem; border-radius: 0.6rem; background: #fff4c6; color: #7a5a00">
        {{ $total }} {{ str('invoice')->plural($total) }} · print limit <b>{{ $limit }} per print</b> (Admin › Print settings)
        @if ($n > 1) → <b>{{ $n }} parts</b> @endif
        @if ($notScanned) · {{ $notScanned }} not scanned at Load: at the end @endif
    </div>

    @foreach ($sets as $order => $parts)
        <div x-show="order === @js($order)" x-cloak style="display: flex; flex-direction: column; gap: 0.45rem">
            @forelse ($parts as $p)
                <div style="display: grid; grid-template-columns: 1fr auto; gap: 0.6rem; align-items: center; padding: 0.6rem 0.75rem; border-radius: 0.6rem; {{ $p['printed'] ? 'background:#e8f6ee;box-shadow:inset 0 0 0 1px #bfe3cf' : 'box-shadow:inset 0 0 0 1px rgb(127 140 150 / 0.35)' }}">
                    <span>
                        <b>{{ count($parts) > 1 ? 'Part '.$p['n'].' · ' : '' }}{{ $p['count'] }} {{ str('invoice')->plural($p['count']) }}</b>
                        <small style="opacity: 0.7">· {{ $p['text'] }}</small>
                        @if ($p['printed'])<br><small style="color: #1f8a5b; font-weight: 700">✓ Printed {{ $p['printed'] }}</small>@endif
                    </span>
                    <a href="{{ $p['url'] }}" target="_blank" rel="noopener"
                       style="padding: 0.45rem 0.8rem; border-radius: 0.55rem; font-weight: 800; white-space: nowrap; {{ $p['printed'] ? 'box-shadow:0 0 0 1px rgb(127 140 150 / 0.4)' : 'background:#f6be00;color:#0e2433' }}">
                        🖨 {{ $p['printed'] ? 'Print again' : (count($parts) > 1 ? 'Print part '.$p['n'] : 'Print') }}
                    </a>
                </div>
            @empty
                <span style="opacity: 0.7">No boxes on this trip.</span>
            @endforelse
        </div>
    @endforeach

    <small style="opacity: 0.7">The same receiver stays together (never split between parts). Page numbers continue from part to part, for example “16 of 37”. Close and open again to see the ✓.</small>
</div>
