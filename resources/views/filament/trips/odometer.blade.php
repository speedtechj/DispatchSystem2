{{-- Part 96 (board 128b): odometer at the start and end of the trip, with ✎ Fix --}}
@php($driven = \App\Support\Trips\Odometer::driven($trip))
<div class="ds-tchg" style="gap: .6rem">
    <span style="flex-direction: row; justify-content: space-between; align-items: center"><b>Odometer</b> {{ $fix }}</span>
    <div style="display: grid; grid-template-columns: repeat(3, minmax(0, 1fr)); gap: .8rem">
        <span><small>Start</small><b style="font-size: 1.05rem">{{ $trip->odo_start ? number_format($trip->odo_start) : '—' }}</b>
            <small>{{ $trip->odo_start_at?->format('M j g:i A') ?? 'No start odometer' }}@if ($u = \App\Support\Trips\Odometer::photoUrl($trip->odo_start_photo)) · <a href="{{ $u }}" target="_blank" rel="noopener">📷 photo</a>@endif</small></span>
        <span><small>End</small><b style="font-size: 1.05rem">{{ $trip->odo_end ? number_format($trip->odo_end) : '—' }}</b>
            <small>{{ $trip->odo_end_at?->format('M j g:i A') ?? ($trip->back_at ? 'No end odometer' : 'Not back yet') }}@if ($u = \App\Support\Trips\Odometer::photoUrl($trip->odo_end_photo)) · <a href="{{ $u }}" target="_blank" rel="noopener">📷 photo</a>@endif</small></span>
        <span><small>Driven</small><b style="font-size: 1.05rem">{{ $driven !== null ? number_format($driven).' km' : '—' }}</b>
            @if ($km)<small>Planned ≈ {{ $km['planned'] !== null ? rtrim(rtrim(number_format($km['planned'], 1), '0'), '.') : '—' }} · As loaded ≈ {{ $km['loaded'] !== null ? rtrim(rtrim(number_format($km['loaded'], 1), '0'), '.') : '—' }}</small>@endif</span>
    </div>
    <small>Fixed by the office is written down in the trip history (who, old → new, why).</small>
</div>
