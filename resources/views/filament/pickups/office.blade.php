<x-filament-panels::page>
{{-- Part 121 (boards 151b, 151d): Customer pickups · Waiting / Released, Mark for pickup, Unmark, 🖨 Receipt --}}
@php
    $card = 'background:#fff;border-radius:14px;box-shadow:0 0 0 1px #dde3e8';
    $chip = fn ($on) => 'padding:.4rem .8rem;border-radius:999px;font-weight:800;font-size:.85rem;border:0;cursor:pointer;'.($on ? 'background:#0e2433;color:#fff' : 'background:#eef1f4;color:#0e2433');
    $sent = ['sent' => ['✓ Sent', '#15803d'], 'waiting' => ['⏳ Waiting', '#b45309'], 'failed' => ['✗ Failed', '#c0392b']];
@endphp
<style>
    .pk-t { width: 100%; border-collapse: collapse; font-size: .9rem }
    .pk-t th { text-align: left; font-size: .75rem; color: #5b6b78; padding: .5rem .6rem; border-bottom: 1px solid #dde3e8 }
    .pk-t td { padding: .6rem; border-bottom: 1px solid #eef1f4; vertical-align: top }
    .pk-t small { color: #5b6b78 }
    .dark .pk-card { background: rgb(17 24 39) !important }
</style>
<div style="display:flex;flex-direction:column;gap:1rem">
    <div style="display:flex;gap:.75rem;align-items:center;flex-wrap:wrap">
        <span style="font-size:.9rem;color:#5b6b78">{{ $placeName }}</span>
        <span style="margin-left:auto">{{ $this->markAction }}</span>
    </div>

    <div style="display:grid;grid-template-columns:repeat(3,minmax(0,1fr));gap:.75rem">
        @foreach ([['Waiting', $waiting->count(), false], ['Over 7 days', $over7, $over7 > 0], ['Released today', $releasedToday, false]] as [$l, $n, $red])
            <div class="pk-card" style="{{ $card }};padding:.7rem .9rem"><small style="color:#5b6b78">{{ $l }}</small><br><b style="font-size:1.4rem;color:{{ $red ? '#c0392b' : 'inherit' }}">{{ $n }}</b></div>
        @endforeach
    </div>

    <div style="display:flex;gap:.4rem;flex-wrap:wrap;align-items:center">
        <button type="button" wire:click="setTab('waiting')" style="{{ $chip($tab === 'waiting') }}">Waiting · {{ $waiting->count() }}</button>
        <button type="button" wire:click="setTab('released')" style="{{ $chip($tab === 'released') }}">Released</button>
        @if ($tab === 'released')
            <select wire:model.live="when" style="border-radius:999px;padding:.35rem .8rem;font-size:.85rem;border:1px solid #dde3e8;background:transparent">
                <option value="today">Today</option><option value="week">Last 7 days</option><option value="all">All</option></select>
        @endif
        @if ($office)
            <select wire:model.live="where" style="border-radius:999px;padding:.35rem .8rem;font-size:.85rem;border:1px solid #dde3e8;background:transparent">
                <option value="">Where: All</option>@foreach ($places as $k => $n)<option value="{{ $k }}">{{ $n }}</option>@endforeach</select>
        @endif
        <input type="search" wire:model.live.debounce.400ms="find" placeholder="Search name, invoice, phone…" style="flex:1;min-width:200px;border-radius:999px;padding:.4rem .9rem;font-size:.85rem;border:1px solid #dde3e8;background:transparent">
    </div>

    <div class="pk-card" style="{{ $card }};overflow:auto">
        @if ($tab === 'waiting')
            <table class="pk-t">
                <tr><th>Customer</th>@if ($office)<th>Where</th>@endif<th>Boxes</th><th>Here</th><th>Since</th><th>Marked by</th><th></th></tr>
                @forelse ($waiting as $w)
                    <tr wire:key="w-{{ $w['ids'][0] }}">
                        <td><b>{{ $w['name'] }}</b><br><small>{{ implode(', ', array_slice($w['invoices'], 0, 6)) }}{{ count($w['invoices']) > 6 ? ' …' : '' }}{{ $w['note'] ? ' · '.$w['note'] : '' }}</small></td>
                        @if ($office)<td>{{ $w['place'] }}</td>@endif
                        <td>{{ $w['boxes'] }}</td>
                        <td>{{ $w['here'] }} of {{ $w['boxes'] }}</td>
                        <td style="color:{{ $w['days'] >= 7 ? '#c0392b' : 'inherit' }};font-weight:{{ $w['days'] >= 7 ? 800 : 400 }}">{{ $w['days'] }} {{ Str::plural('day', $w['days']) }}</td>
                        <td>{{ $w['by'] ?? '—' }}</td>
                        <td style="text-align:right;white-space:nowrap" x-data="{ ask: false }">
                            {{-- Part 121d (board 151e): the receipt before the pickup, signed by hand --}}
                            <a x-show="! ask" href="{{ route('pickups.waiting-receipt', ['pickup' => $w['ids'][0]]) }}" target="_blank" style="padding:.35rem .7rem;border-radius:.6rem;background:#fde68a;color:#0e2433;font-weight:900;font-size:.85rem;margin-right:.5rem">🖨 Receipt</a>
                            <button type="button" x-show="! ask" x-on:click="ask = true" style="color:#c0392b;font-weight:800;font-size:.85rem">Unmark</button>
                            <span x-show="ask" x-cloak style="display:inline-flex;gap:.4rem;align-items:center"><small>Back to trips?</small>
                                <button type="button" x-on:click="ask = false" style="font-weight:700;font-size:.8rem">No</button>
                                <button type="button" wire:click="unmark({{ $w['ids'][0] }})" x-on:click="ask = false" style="color:#fff;background:#c0392b;border-radius:.5rem;padding:.2rem .6rem;font-weight:800;font-size:.8rem">Yes</button></span>
                        </td>
                    </tr>
                @empty
                    <tr><td colspan="7" style="color:#5b6b78">No box is waiting for pickup. When a customer calls: + Mark for pickup.</td></tr>
                @endforelse
            </table>
            <p style="padding:.6rem;margin:0;font-size:.8rem;color:#5b6b78">Release is in the Scan app (Customer pickup): scan, take picture, ID, photos and signature. Unmark: the boxes go back to trips.</p>
        @else
            <table class="pk-t">
                <tr><th>Customer</th>@if ($office)<th>Where</th>@endif<th>Released</th><th>Status to consolidator</th><th></th></tr>
                @forelse ($released as $r)
                    @php($names = $r->pickups->map(fn ($p) => \Illuminate\Support\Str::title((string) $p->box?->receiver_name))->filter()->unique())
                    @php($st = \App\Support\Pickups\CustomerPickups::sentState($r))
                    <tr wire:key="r-{{ $r->id }}">
                        <td><b>{{ $names->join(', ') ?: '—' }}</b><br><small>{{ $r->boxes }} {{ Str::plural('box', $r->boxes) }} · {{ $r->pickups->pluck('invoice')->join(', ') }}</small></td>
                        @if ($office)<td>{{ \App\Support\Pickups\CustomerPickups::placeName($r->place_type, (int) $r->place_id) }}</td>@endif
                        <td>{{ $r->released_at?->format('M j, g:i A') }}<br><small>{{ $r->picked_by }} ({{ $r->relationship }}) · by {{ $r->staff?->full_name ?? '—' }}</small></td>
                        <td>@if ($st)<span style="color:{{ $sent[$st][1] }};font-weight:800">{{ $sent[$st][0] }}</span>@else<small>—</small>@endif</td>
                        <td style="text-align:right;white-space:nowrap" x-data="{ open: false }">
                            <a href="{{ route('pickups.receipt', ['release' => $r->id]) }}" target="_blank" style="padding:.4rem .8rem;border-radius:.6rem;background:#f6be00;color:#0e2433;font-weight:900;font-size:.85rem">🖨 Receipt</a>
                            <button type="button" x-on:click="open = ! open" style="margin-left:.3rem;font-weight:800;font-size:.85rem;color:#2563eb">▾</button>
                            <div x-show="open" x-cloak x-on:click.outside="open = false" style="position:absolute;right:1rem;z-index:20;margin-top:.3rem;background:#fff;border-radius:.75rem;box-shadow:0 10px 25px rgba(14,36,51,.18),0 0 0 1px #dde3e8;padding:.4rem;text-align:left;min-width:220px">
                                <a href="{{ route('pickups.receipt', ['release' => $r->id]) }}" target="_blank" style="display:block;padding:.45rem .6rem;font-weight:800">🖨 Print all · {{ $r->boxes }} {{ Str::plural('receipt', $r->boxes) }}</a>
                                @foreach ($r->pickups as $p)
                                    <a href="{{ route('pickups.receipt', ['release' => $r->id, 'box' => $p->invoice_id]) }}" target="_blank" style="display:block;padding:.4rem .6rem">🖨 Invoice {{ $p->invoice }}</a>
                                @endforeach
                                <span style="display:block;border-top:1px solid #eef1f4;margin-top:.3rem;padding:.4rem .6rem;font-weight:700;color:#2563eb">
                                    @if ($r->id_photo)<a href="{{ route('pickups.proof', ['release' => $r->id, 'what' => 'id']) }}" target="_blank">View ID</a> · @endif
                                    @if ($r->person_photo)<a href="{{ route('pickups.proof', ['release' => $r->id, 'what' => 'person']) }}" target="_blank">photo</a> · @endif
                                    @if ($r->signature)<a href="{{ route('pickups.proof', ['release' => $r->id, 'what' => 'signature']) }}" target="_blank">signature</a>@endif
                                </span>
                            </div>
                        </td>
                    </tr>
                @empty
                    <tr><td colspan="5" style="color:#5b6b78">Nothing released {{ $when === 'today' ? 'today' : ($when === 'week' ? 'in the last 7 days' : 'yet') }}.</td></tr>
                @endforelse
            </table>
            <p style="padding:.6rem;margin:0;font-size:.8rem;color:#5b6b78">🖨 Receipt: your delivery receipt of each box, filled and stamped “Picked up at …”. Print again any time.</p>
        @endif
    </div>
</div>
</x-filament-panels::page>
