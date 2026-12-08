<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta http-equiv="refresh" content="10">
<title>Refresh in progress</title>
<style>
body{margin:0;min-height:100vh;display:flex;align-items:center;justify-content:center;background:#f3f5f7;font-family:system-ui,-apple-system,Segoe UI,Roboto,sans-serif;color:#0e2433}
.card{background:#fff;border-radius:18px;padding:28px 32px;max-width:440px;width:calc(100% - 48px);box-shadow:0 0 0 1px #e2e8f0}
h1{font-size:20px;margin:0 0 6px}p{margin:0 0 18px;color:#5b6b78;font-size:14px;line-height:1.5}
li{list-style:none;display:flex;gap:10px;align-items:center;font-size:14px;padding:6px 0}ul{margin:0;padding:0}
.d{width:20px;height:20px;border-radius:50%;display:inline-flex;align-items:center;justify-content:center;font-size:12px;background:#eef2f5;color:#5b6b78}
.ok .d{background:#17895e;color:#fff}.now .d{background:#f0c043;color:#0e2433}
</style>
</head>
<body>
<div class="card">
<h1>Refresh in progress</h1>
<p>The database is being updated. This page opens again by itself when it is done, usually in a few minutes.</p>
<ul>
@php($cur = collect($steps)->search(fn ($s) => ! $s['done']))
@foreach ($steps as $k => $s)
<li class="{{ $s['done'] ? 'ok' : ($k === $cur ? 'now' : '') }}"><span class="d">{{ $s['done'] ? '✓' : ($k === $cur ? '…' : '') }}</span>{{ $s['t'] }}</li>
@endforeach
</ul>
</div>
</body>
</html>
