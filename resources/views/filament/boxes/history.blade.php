<x-filament-panels::page>
<div class="ds-bh">
    <form wire:submit="find" class="ds-bh__find">
        <span class="ds-bh__in"><x-filament::icon icon="heroicon-o-magnifying-glass" class="h-5 w-5" /><input type="text" wire:model="search" placeholder="Box number, e.g. CV00017 · or scan it with a handheld scanner" aria-label="Box number" autofocus></span>
        <x-filament::button type="submit">Find</x-filament::button>
    </form>
    <p class="ds-bh__scope">{{ $scope }}</p>

    @if ($code !== '' && ! $box)
        <div class="ds-bh__empty">
            <x-filament::icon icon="heroicon-o-question-mark-circle" class="h-8 w-8" />
            <strong>No box {{ $code }} here</strong>
            <span>{{ $panel === 'admin' ? 'Check the number.' : 'Check the number. You see only the boxes of your '.($panel === 'company' ? 'hub' : 'warehouse').'.' }}</span>
        </div>
    @elseif ($box)
        @if ($boxes->count() > 1)
            <div class="ds-bh__boxes">
                <small>{{ $boxes->count() }} boxes have this number:</small>
                @foreach ($boxes as $n => $b)
                    <button type="button" wire:click="pickBox({{ $b->id }})" @class(['is-on' => $b->id === $box->id])>Box {{ $n + 1 }} of {{ $boxes->count() }}</button>
                @endforeach
            </div>
        @endif

        <section class="ds-bh__card">
            <span>
                <b>{{ $box->invoice }}@if ($boxes->count() > 1) · box {{ $boxes->search(fn ($b) => $b->id === $box->id) + 1 }} of {{ $boxes->count() }}@endif</b>
                <small>{{ collect([\Illuminate\Support\Str::title((string) $box->receiver_name), collect([$box->receiver_barangay, $box->receiver_city, $box->receiver_province])->filter()->map(fn ($p) => \Illuminate\Support\Str::title($p))->join(', '), $box->container?->container_no ? 'container '.$box->container->container_no : null])->filter()->join(' · ') }}</small>
                <small>{{ $events->count() }} {{ str('event')->plural($events->count()) }} · {{ $people }} {{ str('person')->plural($people) }} · {{ $photos }} {{ str('photo')->plural($photos) }}@if ($events->isNotEmpty()) · from {{ $events->first()['at']?->format('M j') }} to {{ $events->last()['at']?->format('M j') }}@endif</small>
            </span>
            @if ($delivered)
                <em class="is-ok">✓ Delivered · {{ $delivered['at']?->format('M j, g:i A') }}</em>
            @elseif ($events->isNotEmpty())
                <em>{{ $events->last()['title'] }}</em>
            @endif
        </section>

        @if (count($legs))
            <div class="ds-bh__legs">
                @foreach ($legs as $l)
                    <span @class(['is-done' => $l['done']])><i></i><b>{{ $l['t'] }}</b><small>{{ $l['d'] }}</small></span>
                @endforeach
            </div>
        @endif

        <div class="ds-bh__filters">
            @foreach (['all' => 'All · '.$events->count(), 'scan' => 'Scans', 'office' => 'Office', 'problem' => 'Problems, rejects, undo', 'photo' => 'With photos'] as $k => $l)
                <button type="button" wire:click="setFilter('{{ $k }}')" @class(['is-on' => $filter === $k])>{{ $l }}</button>
            @endforeach
            <small>Oldest at the top</small>
        </div>

        <div class="ds-bh__grid">
            <section class="ds-bh__list">
                @forelse ($shown as $e)
                    <button type="button" wire:click="select({{ $e['i'] }})" @class(['ds-bh__ev', 'is-sel' => $selEv && $e['i'] === $this->sel, 'is-'.$e['result'], 'is-old' => $e['old']]) wire:key="ev-{{ $e['i'] }}">
                        <span class="ds-bh__when"><b>{{ $e['at']?->format('M j') }}</b><small>{{ $e['at']?->format('g:i A') }}</small></span>
                        <span class="ds-bh__ic"><x-filament::icon :icon="$steps[$e['step']][1] ?? 'heroicon-o-ellipsis-horizontal-circle'" class="h-4 w-4" /></span>
                        <span class="ds-bh__what"><b>{{ $e['title'] }}</b><small>{{ collect([$e['ref'], $e['detail'], $e['old'] ? 'before history started' : null])->filter()->join(' · ') }}</small></span>
                        <span class="ds-bh__who"><b>{{ $e['who'] }}</b><small>{{ $e['role'] }}</small></span>
                        <span class="ds-bh__dev">{{ $e['device'] }}</span>
                    </button>
                @empty
                    <p class="ds-bh__none">Nothing here with this filter.</p>
                @endforelse
            </section>

            <aside class="ds-bh__side">
                @if ($selEv)
                    <h3>{{ $selEv['title'] }}</h3>
                    <small>{{ $selEv['at']?->format('M j, Y · g:i:s A') }}</small>
                    <dl>
                        <dt>Who</dt><dd>{{ $selEv['who'] }}{{ $selEv['role'] ? ' · '.$selEv['role'] : '' }}</dd>
                        <dt>Step</dt><dd>{{ $steps[$selEv['step']][0] ?? $selEv['step'] }}</dd>
                        @if ($selEv['ref'])<dt>Where</dt><dd>{{ $selEv['ref'] }}</dd>@endif
                        @if ($selEv['detail'])<dt>Details</dt><dd>{{ $selEv['detail'] }}</dd>@endif
                        @if ($selEv['device'])<dt>Device</dt><dd>{{ $selEv['device'] }}</dd>@endif
                        <dt>Kept until</dt><dd>{{ $selEv['old'] ? 'From the box itself (before history started)' : $selEv['at']?->copy()->addYear()->format('M j, Y') }}</dd>
                    </dl>
                    @if ($photo)
                        <a href="{{ $photo->url() }}" target="_blank" class="ds-bh__photo"><img src="{{ $photo->url() }}" alt="Photo of {{ $box->invoice }}" loading="lazy"></a>
                    @endif
                @else
                    <h3>Details</h3>
                    <p class="ds-bh__none">Click an event to see who, where, which phone, and the photo.</p>
                @endif
            </aside>
        </div>
    @else
        <div class="ds-bh__empty">
            <x-filament::icon icon="heroicon-o-clock" class="h-8 w-8" />
            <strong>Find a box</strong>
            <span>Type or scan a box number to see its whole trip, from unload to delivery.</span>
        </div>
    @endif
</div>
</x-filament-panels::page>
