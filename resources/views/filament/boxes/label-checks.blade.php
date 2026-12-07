<x-filament-panels::page>
    <div class="ds-lcp__tabs">
        <button type="button" wire:click="setShow('open')" @class(['is-on' => $show === 'open'])>To fix · {{ $openCount }}</button>
        <button type="button" wire:click="setShow('done')" @class(['is-on' => $show === 'done'])>Done</button>
    </div>
    <section class="ds-board__panel">
        <div class="ds-lcp__row is-head"><span>Box</span><span>System says</span><span>Box says</span><span>Photo</span><span></span></div>
        @forelse ($rows as $c)
            <div class="ds-lcp__row" wire:key="lc-{{ $c->id }}">
                <span><b>{{ $c->invoice }}</b>@if ($c->boxes > 1) ×{{ $c->boxes }}@endif<small>{{ $c->created_at->format('M j, g:i A') }} · {{ $c->user?->full_name ?? '—' }}</small>@if ($u = $historyUrl($c->invoice))<small><a href="{{ $u }}" class="text-primary-600 underline">Box history</a></small>@endif</span>
                <span><s>{{ \App\Support\Boxes\LabelChecks::systemText($c) }}</s><small>{{ \App\Models\Boxes\BoxLabelCheck::KINDS[$c->kind] ?? $c->kind }} is different</small></span>
                <span><b>{{ \App\Support\Boxes\LabelChecks::saysText($c) }}</b></span>
                <span>@if ($p = $photos->get($c->invoice_id)?->first())<a href="{{ $p->url() }}" target="_blank"><img src="{{ $p->url() }}" alt="Photo of {{ $c->invoice }}" style="height: 3rem; border-radius: 0.4rem"></a>@else<small>No photo</small>@endif</span>
                <span class="ds-lcp__acts">
                    @if ($c->status === 'open')
                        <x-filament::button size="sm" wire:click="useBox({{ $c->id }})" wire:confirm="Change {{ $c->invoice }} to what the box says?">Use box {{ $c->kind === 'name' ? 'name' : 'address' }}</x-filament::button>
                        <x-filament::button size="sm" color="gray" wire:click="keep({{ $c->id }})">Keep system</x-filament::button>
                    @else
                        <small>{{ $c->status === 'fixed' ? 'Changed to the box' : 'Kept the system' }} · {{ $c->doneBy?->full_name ?? '—' }} · {{ $c->done_at?->format('M j') }}</small>
                    @endif
                </span>
            </div>
        @empty
            <p class="ds-board__muted" style="padding: 1rem">{{ $show === 'open' ? 'Nothing to fix. Every box label matched.' : 'Nothing done yet.' }}</p>
        @endforelse
    </section>
</x-filament-panels::page>
