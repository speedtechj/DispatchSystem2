<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<title>Combos · {{ $container->container_no }}</title>
<style>
    @page { size: A4; margin: 12mm; }
    body { margin: 0; font-family: system-ui, -apple-system, "Segoe UI", sans-serif; color: #0b1620; font-size: 14px; }
    .bar { padding: 14px 18px; display: flex; gap: 12px; align-items: center; justify-content: space-between; background: #f3f5f7; }
    .bar button { padding: 10px 16px; border: 0; border-radius: 10px; background: #f6be00; font-weight: 800; cursor: pointer; }
    main { padding: 18px; display: flex; flex-direction: column; gap: 14px; max-width: 900px; }
    .tiles { display: grid; grid-template-columns: repeat(3, 1fr); gap: 10px; }
    .tiles span { padding: 10px 12px; border-radius: 12px; background: #f5f6f8; }
    .tiles small { color: #5b6b78; display: block; }
    .tiles b { font-size: 20px; }
    h2 { margin: 6px 0 0; font-size: 16px; }
    table { width: 100%; border-collapse: collapse; }
    td, th { text-align: left; padding: 7px 8px; border-bottom: 1px solid #e6eaee; vertical-align: top; }
    th { font-size: 12px; color: #5b6b78; }
    .sec { font-weight: 900; color: #1d6fb8; }
    .miss { color: #c0392b; font-weight: 800; }
    .open h2 { color: #c0392b; }
    .ok h2 { color: #1f8a5b; }
    @media print { .bar { display: none; } }
</style>
</head>
<body>
{{-- Part 89 (board 124): customers with 2 or more boxes in this container, complete or not (read-only) --}}
<div class="bar"><strong>Combos · container {{ $container->container_no }}</strong><button type="button" onclick="window.print()">Print</button></div>
<main>
    <div class="tiles">
        <span><small>Customers with 2+ boxes</small><b>{{ $combos->count() }}</b></span>
        <span><small>Combo boxes</small><b>{{ $combos->sum('of') }}</b></span>
        <span><small>Not complete</small><b>{{ $open->count() }}</b></span>
    </div>
    @foreach (['open' => ['Not complete', $open], 'ok' => ['Complete', $done]] as $k => [$title, $rows])
        <section class="{{ $k }}">
            <h2>{{ $title }} · {{ $rows->count() }}</h2>
            @if ($rows->isEmpty())
                <p style="color:#5b6b78">None.</p>
            @else
                <table>
                    <tr><th>Section</th><th>Customer</th><th>Off the container</th><th>Boxes</th></tr>
                    @foreach ($rows as $r)
                        <tr>
                            <td class="sec">{{ $r['section'] ?? '—' }}</td>
                            <td>{{ $r['name'] }}</td>
                            <td>{{ $r['off'] }} of {{ $r['of'] }}</td>
                            <td>{{ implode(', ', $r['boxes']) }}@if ($r['missing'])<br><span class="miss">Missing: {{ implode(', ', $r['missing']) }}</span>@endif</td>
                        </tr>
                    @endforeach
                </table>
            @endif
        </section>
    @endforeach
</main>
</body>
</html>
