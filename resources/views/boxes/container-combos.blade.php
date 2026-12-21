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
    .bt { display: inline-block; margin-left: 3px; padding: 0 6px; border-radius: 999px; font-size: 11px; font-weight: 800; line-height: 17px; vertical-align: 1px; }
    .tiles.four { grid-template-columns: repeat(4, 1fr); }
    @media print { .bar { display: none; } .bt { border: 1px solid currentColor; } }
</style>
</head>
<body>
{{-- Part 89 (board 124): customers with 2 or more boxes in this container, complete or not (read-only) --}}
<div class="bar"><strong>Combos · container {{ $container->container_no }}</strong><button type="button" onclick="window.print()">Print</button></div>
@php
    // Part 120 (board 150 A): a box type tag after each box number; the same type always gets the same colour
    $palette = ['#7c3aed', '#0f766e', '#b45309', '#be185d', '#1d4ed8', '#15803d', '#9a3412', '#475569'];
    $tag = function (string $no, array $types) use ($palette): string {
        $t = $types[$no] ?? '';
        if ($t === '') {
            return e($no);
        }
        $c = $palette[crc32(strtolower($t)) % count($palette)];

        return e($no).'<span class="bt" style="background:'.$c.'1a;color:'.$c.'">'.e($t).'</span>';
    };
    $allTypes = $combos->flatMap(fn ($r) => array_values($r['types'] ?? []))->map(fn ($t) => $t === '' ? '—' : $t)->countBy()->sortDesc();
@endphp
<main>
    <div class="tiles four">
        <span><small>Customers with 2+ boxes</small><b>{{ $combos->count() }}</b></span>
        <span><small>Combo boxes</small><b>{{ $combos->sum('of') }}</b></span>
        <span><small>Not complete</small><b>{{ $open->count() }}</b></span>
        <span><small>Box types</small><b style="font-size:14px;line-height:1.35;display:block">{{ $allTypes->map(fn ($n, $t) => $n.' '.$t)->take(5)->join(' · ') ?: '—' }}</b></span>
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
                            <td>{!! collect($r['boxes'])->map(fn ($b) => $tag((string) $b, $r['types'] ?? []))->join(', ') !!}@if ($r['missing'])<br><span class="miss">Missing: {!! collect($r['missing'])->map(fn ($b) => $tag((string) $b, $r['types'] ?? []))->join(', ') !!}</span>@endif</td>
                        </tr>
                    @endforeach
                </table>
            @endif
        </section>
    @endforeach
</main>
</body>
</html>
