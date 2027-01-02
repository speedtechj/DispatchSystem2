<x-filament-panels::page>
<div class="ds-ws">
    <section class="ds-board__panel ds-ws__box">
        <h3>Find a box</h3>
        <input type="text" wire:model.live.debounce.400ms="find" placeholder="Box number" aria-label="Box number">
        @if ($code !== '')
            @if ($hits)
                @if (count($hits) > 1)
                    <p class="ds-ws__same">⚠ {{ count($hits) }} boxes have number {{ $code }}. Check the receiver on the sticker.</p>
                @endif
                @foreach ($hits as $h)
                <div class="ds-ws__result" style="--c: {{ $h['box']->whSection?->color ?? '#6b7b88' }}" wire:key="hit-{{ $h['box']->id }}">
                    <strong>{{ $h['box']->whSection?->code ?? '?' }}</strong>
                    <span><b>{{ count($hits) > 1 ? \Illuminate\Support\Str::title($h['box']->receiver_name) : $h['box']->invoice.' · '.\Illuminate\Support\Str::title($h['box']->receiver_name) }}</b>
                        @if (count($hits) > 1 && $h['from'])<small>from {{ \Illuminate\Support\Str::title($h['from']) }}</small>@endif
                        <small>{{ $h['where'] }}</small>
                        <small>{{ $h['box']->sectioned_at ? 'Put there '.$h['box']->sectioned_at->format('M j, g:i A') : '' }}{{ $h['box']->verifiedBy ? ' · unloaded by '.$h['box']->verifiedBy->first_name : '' }}</small></span>
                </div>
                @endforeach
            @else
                <p class="ds-ws__muted">No box {{ $code }}.</p>
            @endif
        @endif
    </section>

    <section class="ds-board__panel ds-ws__list">
        <div class="ds-ws__row is-view is-head"><span>Section</span><span>Goes to</span><span>Receiver provinces</span><span>Boxes now</span><span>Last count</span></div>
        @forelse ($sections as $r)
            <div class="ds-ws__row is-view" wire:key="sv-{{ $r['s']->id }}" wire:click="openSection({{ $r['s']->id }})" style="cursor: pointer{{ $openSec === $r['s']->id ? '; background: #fff6d6' : '' }}">
                <span class="ds-ws__badge {{ \App\Support\Boxes\Sections::codeSize($r['s']->code) }}" style="--c: {{ $r['s']->color }}">{{ $r['s']->code }}</span>
                <span><b>{{ $r['s']->name }}</b><small class="ds-ws__muted">{{ $r['s']->goesTo() }}</small></span>
                <span class="ds-ws__muted">{{ implode(', ', array_merge((array) $r['s']->provinces, (array) $r['s']->cities)) ?: '—' }}</span>
                <b class="num">{{ $r['boxes'] }}</b>
                <span class="ds-ws__muted">@if ($r['open'])<b style="color: #15803d">Counting now</b> · @endif{{ $r['counted'] ? $r['counted']->finished_at->format('M j').' · '.$r['counted']->found.' found, '.$r['counted']->missing.' missing' : 'not counted yet' }}</span>
            </div>
            @if ($secDetail && $secDetail['s']->id === $r['s']->id)
                {{-- Part 164d (board 173): the boxes of this section · left to find while a count is open --}}
                @php($d = $secDetail)
                <div style="display: flex; flex-direction: column; gap: .6rem; padding: 1rem 1.1rem; margin: .2rem 0 .6rem; border-radius: .9rem; background: #fff; box-shadow: 0 0 0 1px #dde3e8; color: #0e2433" wire:key="sd-{{ $d['s']->id }}">
                    <span style="display: flex; gap: 1.2rem; align-items: baseline; flex-wrap: wrap">
                        <span><b style="font-size: 1.3rem">{{ $d['inSystem'] }}</b> <small style="color: #5b6b78">in the system</small></span>
                        <span><b style="font-size: 1.3rem; color: #15803d">{{ $d['counted'] }}</b> <small style="color: #5b6b78">counted</small></span>
                        <span><b style="font-size: 1.3rem; color: #d64236">{{ $d['left'] }}</b> <small style="color: #5b6b78">left</small></span>
                        <small style="color: #5b6b78">{{ $d['count'] ? 'Count open'.($d['who'] ? ' · '.$d['who'] : '').' · started '.$d['count']->created_at?->format('g:i A') : 'No count open: all boxes are left to count' }}</small>
                    </span>
                    <span style="display: flex; gap: .4rem; align-items: center; flex-wrap: wrap">
                        @foreach (['left' => 'Left '.$d['left'], 'counted' => 'Counted '.$d['counted'], 'all' => 'All '.$d['inSystem']] as $k => $label)
                            <button type="button" wire:click.stop="setSecTab('{{ $k }}')" style="padding: .35rem .7rem; border-radius: .55rem; font-weight: 800; font-size: .8rem; {{ $secTab === $k ? 'background: #0e2433; color: #fff' : 'background: #eef1f4; color: #0e2433' }}">{{ $label }}</button>
                        @endforeach
                        {{-- Part 165: this tab as a file for Excel --}}
                        <span style="margin-left: auto; display: inline-flex; align-items: center; gap: .35rem">
                            <small style="color: #5b6b78; font-weight: 700">⬇ Export {{ ['left' => 'left', 'counted' => 'counted', 'all' => 'all'][$secTab] ?? 'left' }}:</small>
                            <button type="button" wire:click.stop="exportSection('xlsx')" wire:loading.attr="disabled" style="padding: .35rem .8rem; border-radius: .55rem; font-weight: 800; font-size: .8rem; background: #1f6f43; color: #fff">Excel</button>
                            <button type="button" wire:click.stop="exportSection('csv')" wire:loading.attr="disabled" style="padding: .35rem .8rem; border-radius: .55rem; font-weight: 800; font-size: .8rem; background: #fff; color: #0e2433; box-shadow: inset 0 0 0 1px #c9d3db">CSV</button>
                        </span>
                    </span>
                    @forelse ($d['rows'] as $b)
                        <span style="display: flex; justify-content: space-between; border-top: 1px solid #eef1f4; padding: .4rem 0; font-size: .88rem"><b>{{ $b->invoice }}</b><span style="color: #5b6b78">{{ $b->consolidator?->company_name ?? $b->location_code }}{{ $b->receiver_city ? ' · '.$b->receiver_city : '' }}{{ $b->receiver_province ? ' · '.$b->receiver_province : '' }}</span></span>
                    @empty
                        <small style="color: #15803d; font-weight: 800">✓ None.</small>
                    @endforelse
                    @if ($d['rows']->count() >= 200)<small style="color: #5b6b78">First 200 shown · find a box with the search above.</small>@endif
                    <small style="color: #5b6b78">When the count is closed, what is still left becomes Missing.</small>
                </div>
            @endif
        @empty
            <p class="ds-ws__muted ds-ws__pad">No sections yet. Admin sets them in Settings → Warehouse sections.</p>
        @endforelse
    </section>

    <div class="ds-ws__two">
        <section class="ds-board__panel ds-ws__box">
            <h3>At unload</h3>
            <p class="ds-ws__muted">Section label scan is <b>{{ $labelScan ? 'on' : 'off' }}</b>. Admin changes it in Settings → Warehouse sections.</p>
            @if ($labelsUrl)<div><x-filament::button tag="a" :href="$labelsUrl" target="_blank" color="gray" icon="heroicon-o-printer">Print QR labels</x-filament::button></div>@endif
        </section>
        <section class="ds-board__panel ds-ws__box">
            <h3>Count a section</h3>
            <p class="ds-ws__muted">Scan app → Count a section → pick the section, and scan every box on it. A box that is in the wrong place is moved here; boxes not found are listed at the end.</p>
        </section>
    </div>
</div>
</x-filament-panels::page>
