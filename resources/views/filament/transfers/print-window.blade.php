{{-- Part 97 (board 132c): print a transfer trip's box receipts in parts of the print limit --}}
<div x-data="{ what: 'receipts', order: 'place', only: false }" style="display: flex; flex-direction: column; gap: .8rem; font-size: .9rem">
    @php($seg = 'display:inline-flex;border-radius:.6rem;overflow:hidden;box-shadow:0 0 0 1px rgb(127 140 150 / .4)')
    <div><small style="font-weight: 600; opacity: .7">What to print</small><br>
        <span style="{{ $seg }}; margin-top: .3rem">
            <button type="button" x-on:click="what = 'receipts'" style="padding: .4rem .8rem; font-weight: 700" x-bind:style="what === 'receipts' ? 'background:#0e2433;color:#fff' : ''">Box receipts</button>
            <button type="button" x-on:click="what = 'list'" style="padding: .4rem .8rem; font-weight: 700" x-bind:style="what === 'list' ? 'background:#0e2433;color:#fff' : ''">Transfer list</button>
        </span></div>

    <div x-show="what === 'list'" x-cloak style="display: flex; flex-direction: column; gap: .5rem">
        <span>One page: the places on this trip, how many boxes each, and a tick box to check them at {{ $trip->warehouse?->name ?? 'the other warehouse' }}.</span>
        <a href="{{ $listUrl }}" target="_blank" rel="noopener" style="align-self: flex-start; padding: .55rem 1rem; border-radius: .6rem; background: #f6be00; color: #0e2433; font-weight: 800">🖨 Print the transfer list</a>
    </div>

    <div x-show="what === 'receipts'" style="display: flex; flex-direction: column; gap: .7rem">
        <div><small style="font-weight: 600; opacity: .7">Order</small><br>
            <span style="{{ $seg }}; margin-top: .3rem">
                @foreach ($orders as $k => $l)
                    <button type="button" x-on:click="order = @js($k)" style="padding: .4rem .8rem; font-weight: 700" x-bind:style="order === @js($k) ? 'background:#0e2433;color:#fff' : ''">{{ $l }}</button>
                @endforeach
            </span></div>
        <label style="display: flex; gap: .5rem; align-items: center"><input type="checkbox" x-model="only"> <span><b>Only boxes not received yet</b> <small style="opacity: .7">· {{ $notReceived }}</small></span></label>
        <div style="padding: .55rem .75rem; border-radius: .6rem; background: #fff4c6; color: #7a5a00">
            {{ $total }} {{ str('receipt')->plural($total) }} · print limit <b>{{ $limit }} per print</b> (Admin › Print settings) · each place stays together (unless it alone is over the limit)
        </div>
        @foreach ($sets as $key => $parts)
            @php([$o, $isOnly] = [str($key)->before('_only')->value(), str_ends_with($key, '_only')])
            <div x-show="order === @js($o) && only === @js($isOnly)" x-cloak style="display: flex; flex-direction: column; gap: .4rem; max-height: 22rem; overflow-y: auto">
                @php($next = collect($parts)->firstWhere('printed', null))
                @forelse ($parts as $p)
                    <div style="display: grid; grid-template-columns: 1fr auto; gap: .6rem; align-items: center; padding: .55rem .75rem; border-radius: .6rem; {{ $p['printed'] ? 'background:#e8f6ee;box-shadow:inset 0 0 0 1px #bfe3cf' : ($next && $next['n'] === $p['n'] ? 'box-shadow:inset 0 0 0 2px #f6be00' : 'box-shadow:inset 0 0 0 1px rgb(127 140 150 / .35)') }}">
                        <span><b>{{ count($parts) > 1 ? 'Part '.$p['n'].' · ' : '' }}</b>{{ $p['text'] }}
                            @if ($p['printed'])<br><small style="color: #1f8a5b; font-weight: 700">✓ Printed {{ $p['printed'] }}</small>@endif</span>
                        <a href="{{ $p['url'] }}" target="_blank" rel="noopener" style="padding: .4rem .75rem; border-radius: .5rem; font-weight: 800; white-space: nowrap; {{ $p['printed'] ? 'box-shadow:0 0 0 1px rgb(127 140 150 / .4)' : 'background:#f6be00;color:#0e2433' }}">🖨 {{ $p['printed'] ? 'Print again' : (count($parts) > 1 ? 'Print part '.$p['n'] : 'Print') }}</a>
                    </div>
                @empty
                    <span style="opacity: .7">Nothing to print.</span>
                @endforelse
                @if ($next && count($parts) > 1)
                    <a href="{{ $next['url'] }}" target="_blank" rel="noopener" style="text-align: center; padding: .7rem; border-radius: .7rem; background: #f6be00; color: #0e2433; font-weight: 800; margin-top: .3rem">🖨 Print next part (Part {{ $next['n'] }})</a>
                @endif
            </div>
        @endforeach
        <small style="opacity: .7">Page numbers continue from part to part (for example “16 of 264”). The ✓ stays, so another person sees what is already printed. Close and open again to see a new ✓.</small>
    </div>
</div>
