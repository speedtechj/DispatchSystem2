{{-- Part 96 (board 128 · 3): kilometres per trip --}}
@php($f = fn ($v) => $v === null ? '—' : rtrim(rtrim(number_format((float) $v, 1), '0'), '.'))
<x-filament-panels::page>
<div class="ds-cot" style="max-width: 72rem">
    <div style="display: flex; justify-content: space-between; align-items: center; gap: 1rem; flex-wrap: wrap">
        <b class="text-[18px]">{{ $from->format('M j') }} – {{ $to->format('M j, Y') }}</b>
        <span style="display: flex; gap: .5rem">
            <x-filament::button size="sm" color="gray" wire:click="$set('week', {{ $week + 1 }})">‹ Week before</x-filament::button>
            @if ($week > 0)<x-filament::button size="sm" color="gray" wire:click="$set('week', {{ $week - 1 }})">Next week ›</x-filament::button>@endif
        </span>
    </div>
    <small class="text-slate-500">Planned and As loaded: ≈ from the stop pins (straight lines × 1.35, the same way for both, so they can be compared). Driven: odometer at “I take the trip” and “Back at the hub”.</small>
    <div style="overflow-x: auto">
        <table style="width: 100%; border-collapse: collapse; font-size: .9rem">
            <thead><tr style="text-align: left; color: #5b6b78">
                <th style="padding: .5rem">Trip</th><th style="padding: .5rem">Truck</th><th style="padding: .5rem">Driver</th>
                <th style="padding: .5rem; text-align: right">Planned</th><th style="padding: .5rem; text-align: right">As loaded</th><th style="padding: .5rem; text-align: right">Driven</th><th style="padding: .5rem">Note</th>
            </tr></thead>
            <tbody>
                @forelse ($rows as $r)
                    <tr style="border-top: 1px solid rgb(127 140 150 / .25)">
                        <td style="padding: .5rem"><b>{{ $r['trip']->trip_number }}</b><br><small class="text-slate-500">{{ $r['trip']->taken_at?->format('D M j') }}</small></td>
                        <td style="padding: .5rem">{{ $r['truck'] ?? '—' }}</td>
                        <td style="padding: .5rem">{{ $r['driver'] }}</td>
                        <td style="padding: .5rem; text-align: right">{{ $f($r['planned']) }} km</td>
                        <td style="padding: .5rem; text-align: right; {{ ($r['diff'] ?? 0) > 0 ? 'color:#c0392b;font-weight:700' : '' }}">{{ $f($r['loaded']) }} km{{ ($r['diff'] ?? 0) > 0 ? ' (+'.$f($r['diff']).')' : '' }}</td>
                        <td style="padding: .5rem; text-align: right">{{ $r['driven'] !== null ? number_format($r['driven']).' km' : '—' }}</td>
                        <td style="padding: .5rem"><small class="text-slate-500">{{ $r['note'] }}</small></td>
                    </tr>
                @empty
                    <tr><td colspan="7" style="padding: 1rem" class="text-slate-500">No trips left this week.</td></tr>
                @endforelse
            </tbody>
            @if ($rows->isNotEmpty())
                <tfoot><tr style="border-top: 2px solid rgb(127 140 150 / .5); font-weight: 700">
                    <td style="padding: .5rem" colspan="3">{{ $rows->count() }} {{ str('trip')->plural($rows->count()) }}</td>
                    <td style="padding: .5rem; text-align: right">{{ $f($total['planned']) }} km</td>
                    <td style="padding: .5rem; text-align: right">{{ $f($total['loaded']) }} km</td>
                    <td style="padding: .5rem; text-align: right">{{ number_format($total['driven']) }} km</td><td></td>
                </tr></tfoot>
            @endif
        </table>
    </div>
</div>
</x-filament-panels::page>
