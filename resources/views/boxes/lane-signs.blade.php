<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<title>Lane signs · {{ $warehouse->name }}</title>
<style>
    @page { size: A4 landscape; margin: 12mm; }
    body { margin: 0; font-family: system-ui, -apple-system, "Segoe UI", sans-serif; color: #0b1620; }
    .bar { padding: 14px 18px; display: flex; gap: 12px; align-items: center; justify-content: space-between; background: #f3f5f7; }
    .bar button { padding: 10px 16px; border: 0; border-radius: 10px; background: #f6be00; font-weight: 800; cursor: pointer; }
    .sign { page-break-after: always; break-after: page; min-height: 180mm; box-sizing: border-box; display: flex; flex-direction: column; align-items: center; justify-content: center; gap: 8mm; padding: 10mm; }
    .code { padding: 6mm 18mm; border-radius: 10mm; color: #fff; font-size: 70mm; font-weight: 900; line-height: 1; }
    .lane { font-size: 34mm; font-weight: 900; letter-spacing: 2mm; }
    .lane.combo { color: #b35a00; }
    .lane.single { color: #1d6fb8; }
    .name { font-size: 12mm; font-weight: 700; color: #44525e; }
    .hint { font-size: 5mm; color: #6b7b88; }
    @media print { .bar { display: none; } }
</style>
</head>
<body>
{{-- Part 89 (board 124): one A4 per lane, for the floor or the wall --}}
<div class="bar"><strong>{{ $sections->count() * 2 }} lane signs · {{ $warehouse->name }}</strong><button type="button" onclick="window.print()">Print</button></div>
@forelse ($sections as $s)
    @foreach (['combo' => '🟧 COMBO', 'single' => '🟦 SINGLE'] as $k => $label)
        <div class="sign">
            <div class="code" style="background: {{ $s['color'] }}">{{ $s['code'] }}</div>
            <div class="lane {{ $k }}">{{ $label }}</div>
            <div class="name">{{ $s['name'] }}</div>
            <div class="hint">{{ $k === 'combo' ? '2 or more boxes of the same customer (the screen says COMBO LANE)' : 'One box (the screen says SINGLE LANE)' }}</div>
        </div>
    @endforeach
@empty
    <p style="padding: 20px">No sections yet.</p>
@endforelse
</body>
</html>
