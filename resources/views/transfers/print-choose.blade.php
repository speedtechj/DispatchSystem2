{{-- Part 97e (board 132c): Print a transfer trip, in its own tab — receipts in parts, or the transfer list --}}
@php($u = fn (array $q) => route('transfer.print', ['trip' => $trip->id] + $q))
<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Print · Trip {{ $trip->trip_number }}</title>
<style>
    * { box-sizing: border-box; }
    body { margin: 0; background: #eef1f4; font: 15px/1.45 Archivo, "Helvetica Neue", Arial, sans-serif; color: #0e2433; }
    main { max-width: 46rem; margin: 2rem auto; padding: 1.4rem; background: #fff; border-radius: 1.1rem; box-shadow: 0 10px 30px rgb(0 0 0 / .08); display: flex; flex-direction: column; gap: 1rem; }
    h1 { margin: 0; font-size: 1.4rem; }
    .muted { color: #5b6b78; }
    .seg { display: inline-flex; border-radius: .6rem; overflow: hidden; box-shadow: 0 0 0 1px #c9d1d8; }
    .seg a { padding: .45rem .85rem; font-weight: 700; color: #0e2433; text-decoration: none; }
    .seg a.on { background: #0e2433; color: #fff; }
    .note { padding: .6rem .8rem; border-radius: .6rem; background: #fff4c6; color: #7a5a00; }
    .part { display: grid; grid-template-columns: 1fr auto; gap: .7rem; align-items: center; padding: .6rem .8rem; border-radius: .65rem; box-shadow: inset 0 0 0 1px #dde3e8; }
    .part.done { background: #e8f6ee; box-shadow: inset 0 0 0 1px #bfe3cf; }
    .part.next { box-shadow: inset 0 0 0 2px #f6be00; }
    .btn { padding: .45rem .85rem; border-radius: .55rem; font-weight: 800; white-space: nowrap; text-decoration: none; color: #0e2433; background: #f6be00; }
    .btn.light { background: #fff; box-shadow: 0 0 0 1px #c9d1d8; }
    .big { text-align: center; padding: .8rem; border-radius: .75rem; font-size: 1.05rem; }
    .ok { color: #1f8a5b; font-weight: 700; font-size: .85rem; }
</style>
</head>
<body>
<main>
    <div><span class="muted">Print</span><h1>Trip {{ $trip->trip_number }} → {{ $trip->warehouse?->name }}</h1>
        <span class="muted">{{ $trip->truck?->plate_no ?? 'No truck' }} · {{ number_format($total) }} boxes</span></div>

    <div><b>Transfer list</b> <span class="muted">· one page: the places, how many boxes, a tick box to check at {{ $trip->warehouse?->name ?? 'the other warehouse' }}</span><br>
        <a class="btn light" style="display: inline-block; margin-top: .4rem" href="{{ $listUrl }}" target="_blank" rel="noopener">🖨 Print the transfer list</a></div>

    <hr style="border: 0; border-top: 1px solid #eef1f4; margin: 0">
    <b>Box receipts</b>
    <div><span class="muted">Order</span><br>
        <span class="seg" style="margin-top: .3rem">@foreach ($orders as $k => $l)<a href="{{ $u(['order' => $k, 'only' => (int) $only]) }}" @class(['on' => $order === $k])>{{ $l }}</a>@endforeach</span></div>
    <div><span class="seg">
        <a href="{{ $u(['order' => $order, 'only' => 0]) }}" @class(['on' => ! $only])>All boxes · {{ number_format($total) }}</a>
        <a href="{{ $u(['order' => $order, 'only' => 1]) }}" @class(['on' => $only])>Only not received · {{ number_format($notReceived) }}</a>
    </span></div>
    <div class="note">Print limit <b>{{ $limit }} per print</b> (Admin › Print settings) → <b>{{ count($parts) }} {{ str('part')->plural(count($parts)) }}</b>. Each place stays together (unless it alone is over the limit).</div>

    @php($next = collect($parts)->firstWhere('printed', null))
    @if ($next)
        <a class="btn big" href="{{ $next['url'] }}" target="_blank" rel="noopener" onclick="setTimeout(() => location.reload(), 4000)">🖨 Print next part (Part {{ $next['n'] }} of {{ count($parts) }})</a>
    @endif
    @forelse ($parts as $p)
        <div @class(['part', 'done' => $p['printed'], 'next' => $next && $next['n'] === $p['n']])>
            <span><b>Part {{ $p['n'] }}</b> · {{ $p['text'] }}@if ($p['printed'])<br><span class="ok">✓ Printed {{ $p['printed'] }}</span>@endif</span>
            <a @class(['btn', 'light' => $p['printed']]) href="{{ $p['url'] }}" target="_blank" rel="noopener" onclick="setTimeout(() => location.reload(), 4000)">🖨 {{ $p['printed'] ? 'Print again' : 'Print part '.$p['n'] }}</a>
        </div>
    @empty
        <span class="muted">Nothing to print.</span>
    @endforelse
    <small class="muted">Each part opens as a PDF in a new tab. Page numbers continue (for example “16 of {{ $total }}”). The ✓ shows after the PDF is made.</small>
</main>
</body>
</html>
