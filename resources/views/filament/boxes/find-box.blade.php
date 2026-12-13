{{-- Part 90 (board 125): Find box, new look --}}
<x-filament-panels::page>
<div class="ds-fb">
    {{-- Part 90d: searches on Enter, the Search button, or a scanner (it sends Enter); not while typing --}}
    <form class="ds-fb__search" wire:submit="search" role="search">
        <span aria-hidden="true">🔍</span>
        <input type="search" wire:model="q" placeholder="Invoice, name, mobile, container or batch" autofocus autocomplete="off" aria-label="Find a box" enterkeyhint="search">
        <small wire:loading.delay wire:target="search">Searching…</small>
        <button type="submit" class="ds-fb__go">Search</button>
    </form>
    <small class="ds-fb__tip">Press Enter or scan a box label.</small>

    <div class="ds-fb__chips" role="group" aria-label="Show">
        @foreach ($chips as $k => $label)
            <button type="button" wire:click="setChip('{{ $k }}')" @class(['is-on' => $chip === $k])>{{ $label }}</button>
        @endforeach
        @if ($oldUrl)<a href="{{ $oldUrl }}" class="ds-fb__old">Old table ›</a>@endif
    </div>

    @if ($tooShort)
        <p class="ds-fb__hint">Type at least 3 letters or numbers: an invoice, a name, a mobile, a container (MSKU…) or a batch (“batch 73”).</p>
    @elseif ($rows->isEmpty())
        <p class="ds-fb__hint">No box found for “{{ $searched }}”{{ $chip !== 'all' ? ' · '.$chips[$chip] : '' }}.</p>
    @else
        <small class="ds-fb__count">{{ $rows->count() }}{{ $more ? '+' : '' }} {{ str('box')->plural($rows->count()) }}</small>
        <div class="ds-fb__list">
            @foreach ($rows as $r)
                @php($c = $cards[$r->id] ?? [])
                <div wire:key="fb-{{ $r->id }}" @class(['ds-fb__row', 'is-open' => $open === $r->id, 'is-done' => ($c['stage'] ?? -1) === 4])>
                    <button type="button" class="ds-fb__main" wire:click="openBox({{ $r->id }})">
                        <span class="ds-fb__who">
                            <b>{{ $r->invoice }}</b>
                            <span>{{ \Illuminate\Support\Str::title((string) $r->receiver_name) }}</span>
                            <small>{{ collect([$r->receiver_city, $r->receiver_province])->filter()->join(', ') }}</small>
                        </span>
                        <span class="ds-fb__where">
                            <span class="ds-fb__steps">
                                @foreach (['Unloaded', 'Section', 'Loaded', 'Out for delivery', 'Delivered'] as $i => $step)
                                    <i @class(['is-done' => $i < ($c['stage'] ?? -1) || (($c['stage'] ?? -1) === 4), 'is-now' => $i === ($c['stage'] ?? -1) && $i < 4])>{{ $step }}</i>
                                @endforeach
                            </span>
                            <small>{{ $c['where'] ?? '' }}</small>
                        </span>
                    </button>
                    <span class="ds-fb__side">
                        <small>Container · batch</small>
                        <b @class(['is-batch' => $c['byBatch'] ?? false])>{{ ($c['byBatch'] ?? false) ? 'by batch: ' : '' }}{{ $c['container'] ?? '—' }}</b>
                        <span class="ds-fb__flags">
                            @if ($c['problem'] ?? null)<em class="ds-fb__prob">⚠ {{ $c['problem'] }}</em>@elseif ($c['resolved'] ?? false)<em class="ds-fb__ok">✓ Resolved</em>@endif
                            <label class="ds-fb__prio"><small>Priority</small>
                                <input type="checkbox" role="switch" @checked($r->is_priority) wire:click="togglePriority({{ $r->id }})" aria-label="Priority {{ $r->invoice }}"></label>
                        </span>
                    </span>
                </div>
            @endforeach
        </div>
        @if ($more)<button type="button" class="ds-fb__more" wire:click="more">Show more</button>@endif
    @endif

    {{-- the side panel --}}
    @if ($panel)
        @php($b = $panel['box'])
        <aside class="ds-fb__panel" wire:key="fb-panel-{{ $b->id }}" aria-label="Box {{ $b->invoice }}">
            <header><b>{{ $b->invoice }}</b><span class="ds-fb__state">{{ $panel['card']['where'] ?? '' }}</span>
                <button type="button" wire:click="openBox({{ $b->id }})" aria-label="Close">✕</button></header>
            <div class="ds-fb__facts">
                @foreach ([
                    'Receiver' => \Illuminate\Support\Str::title((string) $b->receiver_name).' · '.\App\Support\Boxes\BoxFinder::mask($b->receiver_mobile_no),
                    'Address' => collect([$b->receiver_address, $b->receiver_barangay, $b->receiver_city, $b->receiver_province])->filter()->join(', '),
                    'Sender' => \Illuminate\Support\Str::title((string) $b->sender_name),
                    'Container · batch' => $panel['card']['container'] ?? '—',
                    'Box type' => $b->boxtype ?: '—',
                    'Consolidator' => $b->consolidator?->company_name ?: ($b->location_code ?: '—'),
                ] as $k => $v)
                    <span><small>{{ $k }}</small><b>{{ $v }}</b></span>
                @endforeach
            </div>
            <div class="ds-fb__cols">
                <section>
                    <b>Box history</b>
                    @forelse ($panel['events'] as $e)
                        <span class="ds-fb__ev"><i></i><span><b>{{ $e['title'] }}</b><small>{{ $e['at']?->format('M j, g:i A') }}{{ $e['who'] && $e['who'] !== '—' ? ' · '.$e['who'] : '' }}{{ $e['detail'] ? ' · '.\Illuminate\Support\Str::limit($e['detail'], 70) : '' }}</small></span></span>
                    @empty
                        <small>No history yet.</small>
                    @endforelse
                </section>
                <section>
                    <b>Photos</b>
                    @if ($panel['photos']->isEmpty())<small>No photos.</small>@else
                        <span class="ds-fb__pics">@foreach ($panel['photos'] as $p)<a href="{{ $p['url'] }}" target="_blank" rel="noopener"><img src="{{ $p['url'] }}" alt="{{ $p['label'] ?? 'Photo' }}" loading="lazy"><i>{{ $p['label'] ?? '' }}</i></a>@endforeach</span>
                    @endif
                    <b>Same customer</b>
                    @forelse ($panel['others'] as $o)
                        <small class="ds-fb__combo">{{ $o->invoice }}{{ $o->container?->container_no ? ' · '.$o->container->container_no : '' }}{{ $o->is_delivered ? ' · delivered' : '' }}</small>
                    @empty
                        <small>No other boxes.</small>
                    @endforelse
                    <b>Problem</b>
                    @forelse ($panel['issues'] as $i)
                        <small>{{ $i->boxissue?->issue_type ?? 'Problem' }}{{ $b->is_resolved ? ' · resolved' : '' }}</small>
                    @empty
                        <small>None.</small>
                    @endforelse
                </section>
            </div>
            @if ($panel['history'])<a class="ds-fb__btn" href="{{ $panel['history'] }}">📜 Full box history</a>@endif
        </aside>
    @endif
</div>
</x-filament-panels::page>
