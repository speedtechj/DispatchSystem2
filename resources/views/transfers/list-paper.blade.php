{{-- Part 97 (board 132c): transfer lists, one per trip: places, boxes, a tick box --}}
<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<title>Transfer lists</title>
<style>
    @page { size: A4; margin: 14mm; }
    * { box-sizing: border-box; }
    body { margin: 0; font: 13px/1.4 Archivo, "Helvetica Neue", Arial, sans-serif; color: #0e2433; }
    .trip { break-after: page; }
    .trip:last-child { break-after: auto; }
    header { border-bottom: 3px solid #0e2433; padding-bottom: 8px; display: flex; justify-content: space-between; align-items: flex-end; }
    h1 { margin: 0; font-size: 22px; font-weight: 900; }
    .muted { color: #5b6b78; }
    .row { display: grid; grid-template-columns: 22px 1fr 80px 90px; gap: 8px; align-items: center; padding: 6px 9px; border-bottom: 1px solid #e3e7ea; }
    .row.is-head { font-weight: 700; color: #5b6b78; border-bottom: 2px solid #0e2433; }
    .tick { width: 16px; height: 16px; border: 1.5px solid #0e2433; border-radius: 3px; }
    .num { text-align: right; }
    footer { display: flex; justify-content: space-between; margin-top: 26px; color: #5b6b78; }
    .noprint { margin: 12px 0; } @media print { .noprint { display: none; } }
</style>
</head>
<body>
<div class="noprint"><button onclick="window.print()">Print</button></div>
@foreach ($trips as $x)
    @php($t = $x['trip'])
    <section class="trip">
        <header>
            <div><h1>Transfer list · Trip {{ $t->trip_number }} → {{ $t->warehouse?->name }}</h1>
                <span class="muted">{{ $t->truck?->plate_no ?? 'No truck' }}{{ $x['driver'] ? ' · '.\App\Support\People\People::name($x['driver']) : '' }} · left {{ $t->departure_date?->format('M j, Y') ?? '—' }} · due {{ $t->delivery_date?->format('M j, Y') ?? '—' }}</span></div>
            <div class="muted" style="text-align: right"><b style="color: #0e2433; font-size: 18px">{{ number_format($t->boxes_total) }}</b> boxes<br>{{ $x['places']->count() }} places</div>
        </header>
        <p class="muted">Tick each place when its boxes are counted at {{ $t->warehouse?->name ?? 'the other warehouse' }}.</p>
        <div class="row is-head"><span></span><span>Place</span><span class="num">Boxes</span><span class="num">Counted</span></div>
        @foreach ($x['places'] as $place => $n)
            <div class="row"><span class="tick"></span><span>{{ $place }}</span><b class="num">{{ $n['total'] }}</b><span class="num">______</span></div>
        @endforeach
        <footer><span>Loaded by: ______________________</span><span>Checked at {{ $t->warehouse?->name }} by: ______________________</span></footer>
    </section>
@endforeach
</body>
</html>
