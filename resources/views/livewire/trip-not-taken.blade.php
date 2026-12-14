{{-- Part 93 (board 129): trips ready but not taken by the driver --}}
<div wire:poll.120s>
@if ($show)
<style>
    .ds-ntk { position: fixed; inset: 0; z-index: 60; display: flex; align-items: center; justify-content: center; padding: 1rem; background: rgb(14 36 51 / 0.45); }
    .ds-ntk__box { width: 100%; max-width: 56rem; max-height: calc(100vh - 2rem); overflow: auto; display: flex; flex-direction: column; gap: 0.85rem; padding: 1.35rem; border-radius: 1rem; background: #fff; color: #0e2433; box-shadow: 0 30px 60px rgb(0 0 0 / 0.3); }
    .ds-ntk__head { display: flex; justify-content: space-between; align-items: center; gap: 1rem; }
    .ds-ntk__head b { font-size: 1.3rem; }
    .ds-ntk__x { font-size: 1.25rem; color: #5b6b78; padding: 0.25rem 0.5rem; border-radius: 0.5rem; }
    .ds-ntk__x:hover { background: #eef1f4; }
    .ds-ntk__note { color: #5b6b78; font-size: 0.9rem; }
    .ds-ntk__row { display: grid; grid-template-columns: 1fr auto; gap: 0.6rem; align-items: center; padding: 0.75rem 0.9rem; border-radius: 0.75rem; background: #fff8e1; box-shadow: inset 0 0 0 1px #f3dc8a; }
    .ds-ntk__row b { font-size: 1rem; }
    .ds-ntk__row small { color: #5b6b78; }
    .ds-ntk__row small strong { color: #0e2433; }
    .ds-ntk__late { color: #c0392b !important; font-weight: 700; }
    .ds-ntk__btns { display: flex; flex-wrap: wrap; gap: 0.4rem; }
    .ds-ntk__btn { display: inline-block; padding: 0.55rem 0.8rem; border-radius: 0.6rem; background: #fff; color: #0e2433; font-weight: 800; font-size: 0.85rem; box-shadow: 0 0 0 1px #dde3e8; white-space: nowrap; }
    .ds-ntk__btn:hover { background: #f5f6f8; }
    .ds-ntk__btn.is-dark { background: #0e2433; color: #fff; box-shadow: none; }
    .ds-ntk__btn.is-yellow { background: #f6be00; color: #0e2433; box-shadow: none; }
    .ds-ntk__foot { display: flex; justify-content: space-between; align-items: center; gap: 1rem; flex-wrap: wrap; }
    .ds-ntk__form { display: flex; flex-direction: column; gap: 0.6rem; }
    .ds-ntk__form label { display: flex; flex-direction: column; gap: 0.3rem; font-size: 0.85rem; font-weight: 600; color: #5b6b78; }
    .ds-ntk__form input { padding: 0.6rem 0.75rem; border-radius: 0.6rem; border: 0; box-shadow: 0 0 0 1px #dde3e8; color: #0e2433; font-size: 0.95rem; background: #fff; }
    .ds-ntk__err { color: #c0392b; font-size: 0.8rem; }
    @media (max-width: 720px) { .ds-ntk__row { grid-template-columns: 1fr; } }
</style>
<div class="ds-ntk" role="dialog" aria-modal="true" aria-labelledby="ds-ntk-title">
    <div class="ds-ntk__box">
        @if ($leavingRow)
            {{-- Mark as left: asks first --}}
            <div class="ds-ntk__head">
                <b id="ds-ntk-title">Mark Trip {{ $leavingRow['trip'] }} as left?</b>
                <button type="button" class="ds-ntk__x" wire:click="cancelLeft" aria-label="Back">✕</button>
            </div>
            <span class="ds-ntk__note">For when {{ $leavingRow['driver'] ?? 'the driver' }} can’t tap “I take the trip” (no signal, forgot). The trip goes On the road and “Out for delivery” is sent.</span>
            <form class="ds-ntk__form" wire:submit="markLeft">
                <label>Left at
                    <input type="datetime-local" wire:model="leftAt" max="{{ now()->format('Y-m-d\TH:i') }}">
                    @error('leftAt') <span class="ds-ntk__err">{{ $message }}</span> @enderror
                </label>
                <label>Why (required)
                    <input type="text" wire:model="why" maxlength="200" placeholder="Driver called: no signal at the hub">
                    @error('why') <span class="ds-ntk__err">{{ $message }}</span> @enderror
                </label>
                <span class="ds-ntk__btns">
                    <button type="submit" class="ds-ntk__btn is-yellow">✓ Mark as left</button>
                    <button type="button" class="ds-ntk__btn" wire:click="cancelLeft">Cancel</button>
                </span>
                <small class="ds-ntk__note">Written in the trip history: “Marked as left by {{ auth()->user()?->first_name ?? 'you' }} · time · why”.</small>
            </form>
        @else
            <div class="ds-ntk__head">
                <b id="ds-ntk-title">⚠ {{ $rows->count() }} {{ $rows->count() === 1 ? 'trip is' : 'trips are' }} ready but not taken by the driver</b>
                <button type="button" class="ds-ntk__x" wire:click="closePopup" aria-label="Close">✕</button>
            </div>
            <span class="ds-ntk__note">Until the driver taps “I take the trip”, the consolidators don’t get “Out for delivery”.</span>
            @foreach ($rows as $r)
                <div class="ds-ntk__row" wire:key="ntk-{{ $r['id'] }}">
                    <span>
                        <b>Trip {{ $r['trip'] }}</b> · {{ $r['to'] }}<br>
                        <small>
                            {{ $r['truck'] ?? 'No truck' }} ·
                            Driver <strong>{{ $r['driver'] ?? '—' }}</strong> ·
                            loaded {{ $r['loaded'] }} ·
                            <span class="ds-ntk__late">not taken for {{ $r['for'] }}</span>
                        </small>
                    </span>
                    <span class="ds-ntk__btns">
                        @if ($r['phone'])
                            <a class="ds-ntk__btn" href="tel:{{ preg_replace('/[^\d+]/', '', $r['phone']) }}">📞 Call {{ \Illuminate\Support\Str::before((string) $r['driver'], ' ') }}</a>
                        @endif
                        @if (\App\Support\Trips\NotTaken::tripUrl($panel, $r['id']))
                            <button type="button" class="ds-ntk__btn" wire:click="openTrip({{ $r['id'] }})">Open the trip</button>
                        @endif
                        <button type="button" class="ds-ntk__btn is-dark" wire:click="startLeft({{ $r['id'] }})">Mark as left</button>
                    </span>
                </div>
            @endforeach
            <div class="ds-ntk__foot">
                <small class="ds-ntk__note">Shows again every {{ $every >= 60 && $every % 60 === 0 ? ($every / 60).' '.str('hour')->plural($every / 60) : $every.' min' }} until taken. Gone when the driver takes the trip or the office marks it as left.</small>
                <button type="button" class="ds-ntk__btn" wire:click="remind">Remind me in {{ \App\Support\Trips\NotTaken::REMIND }} min</button>
            </div>
        @endif
    </div>
</div>
@endif
</div>
