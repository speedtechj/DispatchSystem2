<!DOCTYPE html>
<html lang="tl">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Naka-maintenance · Dispatch System</title>
<style>
  body { margin: 0; min-height: 100vh; display: grid; place-items: center; background: #f3f6f8; color: #0e2433; font: 16px/1.5 system-ui, -apple-system, "Segoe UI", sans-serif; }
  main { max-width: 560px; padding: 40px 28px; text-align: center; }
  .ic { width: 64px; height: 64px; margin: 0 auto 18px; border-radius: 50%; background: #fff1dc; display: grid; place-items: center; font-size: 28px; }
  h1 { margin: 0 0 10px; font-size: 26px; font-weight: 900; }
  p { margin: 0 0 18px; color: #4a5d6b; }
  .until { display: inline-block; padding: 6px 16px; border-radius: 999px; background: #fff; border: 1px solid #dbe3e9; font-weight: 700; font-size: 14px; }
  small { display: block; margin-top: 18px; color: #8a9aa6; }
</style>
</head>
<body>
<main>
  <div class="ic" aria-hidden="true">🔧</div>
  <h1>Naka-maintenance ang system</h1>
  <p>{{ $message }}</p>
  @if ($until)<span class="until">Babalik bandang {{ \Illuminate\Support\Carbon::parse($until)->format('g:i A · M j') }}</span>@endif
  <small>Walang nawawalang data. I-refresh ang page pagkatapos.</small>
</main>
</body>
</html>
