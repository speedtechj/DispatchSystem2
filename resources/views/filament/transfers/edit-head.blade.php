{{-- Part 97 (board 132d): the transfer trip on top --}}
@php
    $pill = fn ($t, $bg, $fg) => '<span style="padding:3px 10px;border-radius:999px;background:'.$bg.';color:'.$fg.';font-weight:700;font-size:13px;white-space:nowrap">'.e($t).'</span>';
    $stageName = ['loading' => 'Loading', 'road' => 'On the way', 'receiving' => 'Receiving', 'done' => 'Done', 'closed' => 'Closed', 'empty' => 'No boxes'][$stage] ?? $stage;
    $card = 'padding:.8rem 1rem;border-radius:1rem';
@endphp
<div style="background: #fff; border-radius: 1.1rem; box-shadow: 0 0 0 1px rgb(127 140 150 / .25); padding: 1.1rem 1.3rem; display: flex; flex-direction: column; gap: .8rem; color: #0e2433">
    <span>
        <a href="{{ $back }}" style="color: #5b6b78; font-size: .85rem">Warehouse transfers ›</a><br>
        <b style="font-size: 1.7rem">Trip {{ $trip->trip_number }} → {{ $trip->warehouse?->name ?? '—' }}</b><br>
        <small style="color: #5b6b78; font-size: .9rem">Truck <b style="color: #0e2433">{{ $trip->truck?->plate_no ?? '—' }}</b>
            @if ($driver) · Driver {{ \App\Support\People\People::name($driver) }}@if ($tel = \App\Support\Transfers\Transfers::tel($driver)) · <a href="{{ $tel }}" style="color: #1d6fb8; font-weight: 700">📞 Call</a>@endif @endif
            · {{ $why }} · made by {{ $trip->user?->first_name ?? '—' }}</small>
    </span>
    <span style="display: flex; gap: .4rem; flex-wrap: wrap">
        {!! $pill($stageName, '#fff4c6', '#8a6100') !!}
        @if ($late){!! $pill($late, '#fdecea', '#c0392b') !!}@endif
        @if ($trip->is_lock){!! $pill('Locked', '#eef1f4', '#0e2433') !!}@endif
        @if (! $trip->is_active){!! $pill('Closed', '#eef1f4', '#5b6b78') !!}@endif
    </span>
    <div style="display: grid; grid-template-columns: repeat(auto-fit, minmax(10rem, 1fr)); gap: .7rem">
        <div style="{{ $card }}; background: #f5f6f8"><b style="font-size: 1.6rem">{{ number_format($trip->boxes_loaded) }}</b><br><small style="color: #5b6b78">boxes loaded of {{ number_format($trip->boxes_total) }}</small></div>
        <div style="{{ $card }}; background: #e8f6ee"><b style="font-size: 1.6rem; color: #1f8a5b">{{ number_format($trip->boxes_done) }}</b><br><small style="color: #5b6b78">received at {{ $trip->warehouse?->name }}</small></div>
        <div style="{{ $card }}; background: {{ $missing && in_array($stage, ['receiving', 'closed'], true) ? '#fdecea' : '#f5f6f8' }}"><b style="font-size: 1.6rem; {{ $missing && in_array($stage, ['receiving', 'closed'], true) ? 'color:#c0392b' : '' }}">{{ number_format(max(0, $missing)) }}</b><br><small style="color: #5b6b78">not received yet · see the Missing tab</small></div>
        <div style="{{ $card }}; background: #f5f6f8"><b style="font-size: 1.6rem">{{ $places->count() }}</b><br><small style="color: #5b6b78">{{ str('place')->plural($places->count()) }} · {{ $places->keys()->take(3)->join(', ') }}{{ $places->count() > 3 ? '…' : '' }}</small></div>
    </div>
</div>
