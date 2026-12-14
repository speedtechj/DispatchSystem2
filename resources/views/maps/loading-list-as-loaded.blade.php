{{-- Part 94 (board 128/130): the loading list as the boxes were really loaded --}}
@php($zone = ['front' => 'FRONT', 'middle' => 'MIDDLE', 'back' => 'BACK'])
<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<title>Loading list as loaded · {{ $trip->trip_number }}</title>
<style>
    @page { size: A4; margin: 14mm; }
    * { box-sizing: border-box; }
    body { margin: 0; font: 13px/1.4 Archivo, "Helvetica Neue", Arial, sans-serif; color: #0e2433; }
    header { display: flex; justify-content: space-between; align-items: flex-end; border-bottom: 3px solid #0e2433; padding-bottom: 8px; }
    h1 { margin: 0; font-size: 22px; font-weight: 900; }
    .muted { color: #5b6b78; }
    .how { margin: 10px 0 4px; }
    .row { display: grid; grid-template-columns: 22px 48px 120px 1fr 110px 70px; gap: 8px; align-items: center; padding: 6px 9px; border-bottom: 1px solid #e3e7ea; }
    .row.is-head { font-weight: 700; color: #5b6b78; border-bottom: 2px solid #0e2433; }
    .tick { width: 16px; height: 16px; border: 1.5px solid #0e2433; border-radius: 3px; }
    .code { font-family: ui-monospace, Menlo, monospace; }
    .end { margin-top: 14px; padding: 8px 10px; background: #fff4c6; -webkit-print-color-adjust: exact; print-color-adjust: exact; }
    footer { display: flex; justify-content: space-between; margin-top: 26px; color: #5b6b78; }
    .noprint { margin: 12px 0; } @media print { .noprint { display: none; } }
</style>
</head>
<body>
<div class="noprint"><button onclick="window.print()">Print</button></div>
<header>
    <div><h1>Loading list · as loaded</h1><span class="muted">Trip {{ $trip->trip_number }}{{ $trip->truck?->plate_no ? ' · '.$trip->truck->plate_no : '' }} · {{ ($trip->departure_date ?? $trip->eta)?->format('M j, Y') }}</span></div>
    <div class="muted" style="text-align: right">{{ $rows->count() }} boxes scanned at Load<br>Top = loaded first (front) · bottom = at the door</div>
</header>
<p class="how">This is how the truck was really loaded (Load scan time). The last box on this list is at the door: it comes out first.</p>
<div class="row is-head"><span></span><span>#</span><span>Invoice</span><span>Receiver</span><span>Planned spot</span><span>Loaded</span></div>
@foreach ($rows as $i => $r)
    <div class="row">
        <span class="tick"></span>
        <b>{{ $i + 1 }}</b>
        <span class="code">{{ $r['code'] }}</span>
        <span>{{ $r['receiver'] }}</span>
        <span>{{ $r['zone'] ? ($zone[$r['zone']] ?? strtoupper($r['zone'])).' · stop '.$r['stop'] : '—' }}</span>
        <span class="muted">{{ $r['loaded_at']->format('g:i A') }}</span>
    </div>
@endforeach
@if ($missing->isNotEmpty())
    <div class="end"><b>{{ $missing->count() }} not scanned at Load:</b> {{ $missing->pluck('code')->join(', ') }}</div>
@endif
<footer><span>Checked by: ______________________</span><span>Printed {{ now()->format('M j, Y g:i A') }}</span></footer>
</body>
</html>
