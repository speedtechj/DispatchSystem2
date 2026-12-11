<x-filament-widgets::widget>
<div class="ds-wf">
    <div class="ds-wf__head">
        <b>Why on floor?</b>
        <small>{{ number_format($total) }} {{ str('box')->plural($total) }} the system says are on the floor, grouped by the likely reason</small>
    </div>

    <div @class(['ds-wf__groups', 'is-wh' => ! $admin])>
        @foreach ($counts as $k => $n)
            <button type="button" wire:click="pickGroup('{{ $k }}')" @class(['ds-wf__grp', 'is-on' => $g === $k, 'is-zero' => $n === 0])>
                <b>{{ number_format($n) }}</b>
                <span>{{ \App\Support\Inventory\FloorReasons::GROUPS[$k][0] }}</span>
                <small>{{ \App\Support\Inventory\FloorReasons::GROUPS[$k][1] }}</small>
            </button>
        @endforeach
        <button type="button" wire:click="pickGroup('out')" @class(['ds-wf__grp', 'is-out', 'is-on' => $g === 'out', 'is-zero' => $outN === 0])>
            <b>{{ number_format($outN) }}</b>
            <span>Out of inventory</span>
            <small>taken out here · can put back</small>
        </button>
    </div>

    {{-- Part 81 (board 118 C): loaded on a trip that is closed, never delivered, not returned --}}
    @if ($loadedN > 0)
        <section class="ds-wf__list ds-wf__loaded">
            <div class="ds-wf__bar"><span><b>Loaded on a closed trip · {{ $loadedN }}</b><small>Na-load, sarado na ang trip, hindi na-deliver at hindi naka-Returned. Saan talaga ang box?</small></span></div>
            @foreach ($loadedRows as $r)
                <div class="ds-wf__out">
                    <b>{{ $r['code'] }}</b>
                    <span>Trip {{ $r['trip'] }}<small>closed {{ $r['closed'] }} · {{ $r['city'] }}</small></span>
                    <span>{{ $r['loaded'] }}<small>@if (isset($done[$r['id']]))<span class="is-done">✓ {{ $done[$r['id']] }}</span>@else load scan @endif</small></span>
                    <span class="ds-wf__acts">
                        <button type="button" class="is-yellow" wire:click="fixLoaded({{ $r['id'] }}, 'here')" wire:confirm="{{ $r['code'] }} is in the warehouse? It comes off trip {{ $r['trip'] }} and can go on the next trip.">It is here</button>
                        @if ($admin)<button type="button" wire:click="fixLoaded({{ $r['id'] }}, 'delivered')" wire:confirm="{{ $r['code'] }} was delivered? It goes out of the inventory. No status is sent.">Delivered</button>@endif
                        <button type="button" class="is-red" wire:click="fixLoaded({{ $r['id'] }}, 'missing')" wire:confirm="Open a Missing box issue for {{ $r['code'] }}?">Missing</button>
                    </span>
                </div>
            @endforeach
            @if ($loadedN > $loadedRows->count())<p class="ds-wf__empty">Showing {{ $loadedRows->count() }} of {{ $loadedN }}. Fix these and the next ones show.</p>@endif
        </section>
    @endif

    @if ($g === 'out')
        <section class="ds-wf__list">
            <div class="ds-wf__bar"><span><b>Out of inventory · {{ $outN }}</b><small>Boxes taken out from this page. Nothing was deleted: “Put back” returns a box to the inventory.</small></span></div>
            @forelse ($outRows as $r)
                <div class="ds-wf__out">
                    <b>{{ $r['code'] }}</b>
                    <span>{{ \Illuminate\Support\Str::title($r['to']) }}<small>{{ \Illuminate\Support\Str::title($r['place']) }}</small></span>
                    <span>{{ $r['what'] }}<small>{{ $r['who'] }}</small></span>
                    <button type="button" wire:click="undo({{ $r['id'] }})" wire:confirm="Put {{ $r['code'] }} back in the inventory?">Put back</button>
                </div>
            @empty
                <p class="ds-wf__empty">No box taken out yet.</p>
            @endforelse
        </section>
    @elseif ($info)
        <div class="ds-wf__main">
            <section class="ds-wf__list">
                <div class="ds-wf__bar">
                    <span><b>{{ $info[0] }} · {{ number_format($counts[$g] ?? 0) }}</b><small>{{ $info[2] }}</small></span>
                    @if (($counts[$g] ?? 0) > 0)
                        @if ($g === 'nowh')
                            <select wire:model="toWh" aria-label="Warehouse"><option value="">Warehouse…</option>@foreach ($warehouses as $w)<option value="{{ $w->id }}">{{ $w->name }}</option>@endforeach</select>
                            <button type="button" wire:click="fixAll('warehouse')" wire:confirm="Put the {{ $shown }} boxes shown in the chosen warehouse?">Put in warehouse</button>
                            <button type="button" class="is-dark" wire:click="fixAll('out')" wire:confirm="Take the {{ $shown }} boxes shown out of the inventory? You can put them back.">Not here: out of inventory</button>
                        @elseif ($g === 'trip')
                            <button type="button" wire:click="fixAll('here')" wire:confirm="The {{ $shown }} boxes shown are on the floor: take them off their old trips?">All here</button>
                            <button type="button" class="is-dark" wire:click="fixAll('left_on_trip')" wire:confirm="The {{ $shown }} boxes shown left on their trips? They go out of the inventory. No status is sent.">Left on their trips</button>
                        @elseif ($g === 'old')
                            <button type="button" class="is-dark" wire:click="fixAll('out')" wire:confirm="Take the {{ $shown }} boxes shown out of the inventory? Count the sections first if you can. You can put them back.">Not here: out of inventory</button>
                        @elseif ($g === 'miss')
                            <button type="button" class="is-dark" wire:click="fixAll('missing')" wire:confirm="Open a Missing box issue for the {{ $shown }} boxes shown?">Make Missing issues</button>
                        @elseif ($g === 'hold' && $issuesUrl)
                            <a class="is-dark" href="{{ $issuesUrl }}">Open Box issues › On hold</a>
                        @elseif ($g === 'none' && $countsUrl)
                            <a class="is-dark" href="{{ $countsUrl }}">Count sections</a>
                        @endif
                    @endif
                </div>

                <div class="ds-wf__todo">
                    <span><b>What to do · para mawala sa inventory</b>
                        @foreach ($info[3] as $i => $t)<span class="ds-wf__step"><i>{{ $i + 1 }}</i>{{ $t }}</span>@endforeach
                    </span>
                    <span class="ds-wf__prevent"><b>Para hindi na maulit</b>{{ $info[4] }}</span>
                </div>

                <div class="ds-wf__row is-head"><span>Box</span><span>Receiver</span><span>Last seen (Box history)</span><span>Why on floor</span></div>
                @forelse ($rows as $r)
                    <button type="button" wire:click="pick({{ $r['id'] }})" @class(['ds-wf__row', 'is-sel' => $row && $row['id'] === $r['id']])>
                        <b>{{ $r['code'] }}</b>
                        <span>{{ \Illuminate\Support\Str::title($r['to']) }}<small>{{ \Illuminate\Support\Str::title($r['place']) }} · {{ $r['wh'] }}</small></span>
                        <span>{{ $r['seen'] }}<small>{{ $r['sub'] }}</small></span>
                        <span><em class="is-{{ $g }}">{{ $info[0] }}</em>@if (isset($done[$r['id']]))<small class="is-done">✓ {{ $done[$r['id']] }}</small>@endif</span>
                    </button>
                @empty
                    <p class="ds-wf__empty">No box here.</p>
                @endforelse
                @if ($more > 0)<p class="ds-wf__empty">Showing {{ $shown }} of {{ number_format($counts[$g]) }}. Fix these and the next ones show.</p>@endif
            </section>

            @if ($row)
                <aside class="ds-wf__side">
                    <small>Selected box</small>
                    <b>{{ $row['code'] }} · {{ \Illuminate\Support\Str::title($row['to']) }}</b>
                    <small>{{ \Illuminate\Support\Str::title($row['place']) }} · {{ $row['wh'] }}</small>
                    <em class="is-{{ $g }}">{{ $info[0] }}</em>
                    <span class="ds-wf__label">Box history</span>
                    @forelse ($hist as $h)
                        <span class="ds-wf__ev"><b>{{ $h['title'] }}</b><small>{{ $h['at']?->format('M j · g:i A') }} · {{ $h['who'] }}</small></span>
                    @empty
                        <span class="ds-wf__ev"><small>No history yet</small></span>
                    @endforelse
                    <span class="ds-wf__label">Where is it really?</span>
                    <button type="button" wire:click="fix({{ $row['id'] }}, 'here')"><b>It is here</b><small>{{ $g === 'trip' ? 'Off the old trip, goes on the next one' : 'Found on the floor · stays in the inventory' }}</small></button>
                    @if ($g === 'trip')
                        <button type="button" wire:click="fix({{ $row['id'] }}, 'left_on_trip')"><b>Left on its trip</b><small>Out of the inventory · no status sent</small></button>
                    @endif
                    <span class="ds-wf__date"><input type="date" wire:model="date" aria-label="Delivered on" max="{{ now()->toDateString() }}"><button type="button" wire:click="fix({{ $row['id'] }}, 'delivered')"><b>Delivered</b><small>Out of the inventory · no status sent</small></button></span>
                    <button type="button" wire:click="fix({{ $row['id'] }}, 'missing')" wire:confirm="Open a Missing box issue for {{ $row['code'] }}?"><b>Missing</b><small>Opens a Missing box issue</small></button>
                    <button type="button" wire:click="fix({{ $row['id'] }}, 'out')"><b>Not here: out of inventory</b><small>Can be put back</small></button>
                    @if ($admin)
                        <span class="ds-wf__date"><select wire:model="toWh" aria-label="Warehouse"><option value="">Warehouse…</option>@foreach ($warehouses as $w)<option value="{{ $w->id }}">{{ $w->name }}</option>@endforeach</select><button type="button" wire:click="fix({{ $row['id'] }}, 'warehouse')"><b>Put in warehouse</b><small>Stays in the inventory</small></button></span>
                    @endif
                    @if (isset($done[$row['id']]))<small class="is-done">✓ {{ $done[$row['id']] }}</small>@endif
                    <small>Every fix is in the Box history with who and when. Nothing is deleted.</small>
                </aside>
            @endif
        </div>
    @endif
</div>
</x-filament-widgets::widget>
