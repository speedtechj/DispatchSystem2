#!/usr/bin/env bash
#
# Dispatch System — Part 107b: fix 500 on Delivery trips
# Only the files changed in this step; the rest of your project is left as it is.
#
#   cd /var/www/vhosts/icargoxpress.net/wmsv2.icargoxpress.net   (or your project folder)
#   bash part107b-trip-warnings-fix.sh

set -euo pipefail
[ -f artisan ] || { echo "Run this from inside your DispatchSystem project folder (the one with 'artisan')."; exit 1; }

STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP="../DispatchSystem-backup-$STAMP.tar.gz"
echo "▶ Backing up the project to $BACKUP"
tar -czf "$BACKUP" --exclude=vendor --exclude=node_modules --exclude=storage/logs .

echo "▶ Writing 1 files"

# ---------------------------------------------------------------- resources/views/filament/widgets/trip-health.blade.php
mkdir -p 'resources/views/filament/widgets'
cat > 'resources/views/filament/widgets/trip-health.blade.php' <<'DISPATCH_FILE_END_0'
{{-- Part 107 (board 141): what keeps open trips out of the driver app. Nothing shows when all is fine. --}}
@php
    $b = 'padding: .45rem .8rem; border-radius: .6rem; font-weight: 800; font-size: .85rem; background: #fff; box-shadow: inset 0 0 0 1px #dde3e8; color: #0e2433';
    $chip = 'padding: .2rem .55rem; border-radius: .5rem; font-size: .78rem; font-weight: 800';
@endphp
<x-filament-widgets::widget>
@if ($stacked->isNotEmpty() || $none->isNotEmpty() || $far)
<div x-data="{ off: false }" x-show="! off" style="display: flex; flex-direction: column; gap: .9rem; color: #0e2433">
    @if ($stacked->isNotEmpty())
        <div style="display: flex; flex-direction: column; gap: .7rem; padding: 1rem 1.1rem; border-radius: 1rem; background: #fff8e0; box-shadow: 0 0 0 1px #f1dc8a">
            <span style="display: flex; gap: .6rem; align-items: center; flex-wrap: wrap">
                <b style="font-size: 1.05rem">⚠ {{ $stacked->count() }} {{ Str::plural('truck', $stacked->count()) }} {{ $stacked->count() === 1 ? 'has' : 'have' }} more than one open trip</b>
                <span style="font-size: .88rem; color: #7a5a00">The newer trips wait and do <b>not</b> show in the driver app until the old one is released.</span>
                <button type="button" x-on:click="off = true" style="{{ $b }}; margin-left: auto">Hide</button>
            </span>
            @foreach ($all ? $stacked : $stacked->take(3) as $s)
                @php($t = $s['oldest'])
                @php($nl = \App\Support\TripFlow::ready() ? \App\Support\TripFlow::notLoaded($t)->count() : 0)
                <div x-data="{ ask: false, why: 'done' }" wire:key="th-{{ $t->id }}" style="display: flex; flex-direction: column; gap: .5rem; padding: .75rem .9rem; border-radius: .9rem; background: #fff; box-shadow: 0 0 0 1px #dde3e8">
                    <span style="display: flex; gap: .6rem; align-items: center; flex-wrap: wrap">
                        <b>🚚 {{ $s['plate'] }}</b>
                        <span style="{{ $chip }}; background: #fff4c6; color: #7a5a00">{{ $s['n'] }} open trips</span>
                        @if ($admin && $s['hub'])<span style="{{ $chip }}; background: #f4f6f8">{{ $s['hub'] }}</span>@endif
                        <span style="font-size: .85rem; color: #5b6b78">Oldest <b style="color: #0e2433">{{ $t->trip_number }}</b> · {{ ['planned' => 'Planned', 'waiting' => 'Waiting', 'loading' => 'Loading', 'ready' => 'Ready', 'road' => 'On the road', 'back' => 'Back at the hub'][$s['stage']] ?? Str::headline($s['stage']) }}{{ $t->departure_date ? ' · since '.\Illuminate\Support\Carbon::parse($t->departure_date)->format('M j') : '' }} · {{ $s['done'] }} of {{ $s['total'] }} delivered</span>
                        <span style="margin-left: auto; display: flex; gap: .5rem">
                            @if ($url = $this->tripUrl($t->id))<a href="{{ $url }}" style="{{ $b }}">Open {{ $t->trip_number }}</a>@endif
                            <button type="button" x-on:click="ask = ! ask" style="{{ $b }}; background: #0e2433; color: #fff; box-shadow: none">Release truck…</button>
                        </span>
                    </span>
                    <small style="color: #5b6b78">Waiting behind it (not in the driver app): {{ implode(', ', $s['waiting']) }}</small>
                    <div x-show="ask" x-cloak style="display: flex; flex-direction: column; gap: .5rem; padding: .75rem; border-radius: .75rem; background: #fdecea">
                        <b>Release {{ $s['plate'] }} from trip {{ $t->trip_number }}?</b>
                        @php($notDone = $left($t))
                        <small style="color: #5b6b78">{{ $t->trip_number }} closes. The next trip shows in the driver app.
                            @if ($notDone) Boxes not delivered on {{ $t->trip_number }}: <b style="color: #c0392b">{{ $notDone }}</b> (they stay on that trip: return them in Return boxes).@endif
                            @if ($nl) {{ $nl }} {{ Str::plural('box', $nl) }} never scanned at Load go back on the floor.@endif</small>
                        <span style="display: flex; gap: .4rem; flex-wrap: wrap">
                            @foreach ($reasons as $k => $label)
                                <button type="button" x-on:click="why = @js($k)" x-bind:style="why === @js($k) ? 'background: #0e2433; color: #fff' : 'background: #fff'" style="{{ $chip }}; box-shadow: inset 0 0 0 1px #dde3e8">{{ $label }}</button>
                            @endforeach
                        </span>
                        <span style="display: flex; gap: .5rem; justify-content: flex-end">
                            <button type="button" x-on:click="ask = false" style="{{ $b }}">Cancel</button>
                            <button type="button" x-on:click="$wire.release({{ $t->id }}, why); ask = false" wire:loading.attr="disabled" style="{{ $b }}; background: #c0392b; color: #fff; box-shadow: none">Yes, release</button>
                        </span>
                    </div>
                </div>
            @endforeach
            @if (! $all && $stacked->count() > 3)
                <button type="button" wire:click="$set('all', true)" style="align-self: flex-start; font-size: .88rem; color: #1d6fb8; font-weight: 800">+ {{ $stacked->count() - 3 }} more {{ Str::plural('truck', $stacked->count() - 3) }} · Show all</button>
            @endif
        </div>
    @endif

    @if ($none->isNotEmpty())
        <div style="display: flex; flex-direction: column; gap: .6rem; padding: 1rem 1.1rem; border-radius: 1rem; background: #eef5fc; box-shadow: 0 0 0 1px #c9def2">
            <b style="font-size: 1.05rem">👥 {{ $none->count() }} {{ Str::plural('trip', $none->count()) }} {{ $none->count() === 1 ? 'has' : 'have' }} no crew · no one sees {{ $none->count() === 1 ? 'it' : 'them' }} in the driver app</b>
            <span style="display: flex; gap: .5rem; flex-wrap: wrap; align-items: center">
                @foreach ($none->take(8) as $t)
                    <a href="{{ $this->tripUrl($t->id) }}" wire:key="nc-{{ $t->id }}" style="display: inline-flex; gap: .4rem; align-items: center; padding: .35rem .6rem; border-radius: .6rem; background: #fff; box-shadow: 0 0 0 1px #dde3e8; font-size: .85rem">
                        <b>{{ $t->trip_number }}</b><span style="{{ $chip }}; background: #f4f6f8">{{ $t->truck ? 'truck '.$t->truck->plate_no : 'no truck' }}</span><b style="color: #1d6fb8">Pick crew</b></a>
                @endforeach
                @if ($none->count() > 8)<span style="font-size: .85rem; color: #1d6fb8; font-weight: 800">+{{ $none->count() - 8 }} more</span>@endif
            </span>
            <small style="color: #5b6b78">Tip: give each truck a team on the @if ($crewUrl)<a href="{{ $crewUrl }}" style="color: #1d6fb8; font-weight: 700">Crew board</a>@else Crew board @endif: new trips copy it by themselves.</small>
        </div>
    @endif

    @if ($far)
        <div style="display: flex; flex-direction: column; gap: .4rem; padding: 1rem 1.1rem; border-radius: 1rem; background: #fdf0f6; box-shadow: 0 0 0 1px #f0c7da">
            <b style="font-size: 1.05rem">🔀 Crew from another hub</b>
            @foreach ($far as $f)
                <span style="font-size: .9rem" wire:key="far-{{ $f['kind'] }}-{{ $f['id'] }}">
                    @if ($f['kind'] === 'truck')
                        Truck <b>{{ $f['label'] }}</b> team: {{ $f['n'] }} {{ Str::plural('person', $f['n']) }} of <b>{{ $f['hub'] }}</b> · @if ($crewUrl)<a href="{{ $crewUrl }}" style="color: #1d6fb8; font-weight: 800">Change team</a>@endif
                    @else
                        Trip <b>{{ $f['label'] }}</b>: {{ $f['n'] }} {{ Str::plural('person', $f['n']) }} of <b>{{ $f['hub'] }}</b> · <a href="{{ $this->tripUrl($f['id']) }}" style="color: #1d6fb8; font-weight: 800">Change crew</a>
                    @endif
                </span>
            @endforeach
        </div>
    @endif
</div>
@endif
</x-filament-widgets::widget>
DISPATCH_FILE_END_0

echo "▶ Clearing caches"
php artisan optimize:clear
php artisan queue:restart >/dev/null 2>&1 || true   # the worker picks up the new code

echo "▶ Running the tests"
if php artisan list --raw 2>/dev/null | grep -q "^test "; then php artisan test --filter="TripHealthPart107Test" || echo "Some tests failed — send the red text for help."; else echo "  (tests skipped: the test tools are not installed here)"; fi

echo
echo "✓ Done. Backup: $BACKUP"
