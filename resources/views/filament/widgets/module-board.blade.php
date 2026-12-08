<x-filament-widgets::widget>
    <div class="ds-board" wire:poll.120s>
        <div class="ds-board__cards">
            @foreach ($cards as $card)
                <div class="ds-board__card ds-board__card--static">
                    <span class="ds-board__card-head">
                        <span>{{ $card['label'] }}</span>
                        <span class="ds-board__dot ds-board__dot--{{ $card['tone'] }}"></span>
                    </span>
                    <span @class(['ds-board__card-value', 'is-alert' => $card['alert'] ?? false])>{{ $card['value'] }}</span>
                    @if (($card['pct'] ?? null) !== null)
                        <span class="ds-board__bar"><span class="ds-board__bar-fill ds-board__bar-fill--{{ $card['tone'] }}" style="width: {{ $card['pct'] }}%"></span></span>
                    @endif
                    <span class="ds-board__card-sub">{{ $card['sub'] }}</span>
                </div>
            @endforeach
        </div>

        @if ($attention->isNotEmpty())
            <section class="ds-board__panel">
                <div class="ds-board__panel-head">
                    <h2>Needs attention</h2>
                    <span>{{ $attention->count() }} {{ Str::plural('item', $attention->count()) }}</span>
                </div>
                <ul class="ds-board__attention">
                    @foreach ($attention as $item)
                        <li>
                            <span class="ds-board__tag ds-board__tag--{{ $item['tone'] }}">{{ $item['tag'] }}</span>
                            <span class="ds-board__attention-text">
                                <strong>{{ $item['title'] }}</strong>
                                @if ($item['sub'] ?? null) <span class="ds-board__muted">· {{ $item['sub'] }}</span> @endif
                                <span class="ds-board__detail">{{ $item['detail'] }}</span>
                            </span>
                            <span class="ds-board__muted ds-board__truck">{{ $item['meta'] ?? '' }}</span>
                            @if ($item['url'] ?? null)
                                <x-filament::button size="sm" tag="a" :href="$item['url']" :color="($item['primary'] ?? false) ? 'primary' : 'gray'" :outlined="! ($item['primary'] ?? false)">
                                    {{ $item['action'] }}
                                </x-filament::button>
                            @else
                                <span></span>
                            @endif
                        </li>
                    @endforeach
                </ul>
            </section>
        @endif

        @if ($charts)
            <div @class(['ds-board__trends', 'ds-board__trends--even' => collect($charts)->every(fn ($c) => $c['type'] === 'bars')])>
                @foreach ($charts as $chart)
                    <section class="ds-board__panel">
                        <div class="ds-board__panel-head">
                            <h2>{{ $chart['title'] }}</h2>
                            <span>{{ $chart['note'] }}</span>
                        </div>

                        @if ($chart['type'] === 'days')
                            @php($max = max(1, $chart['rows']->max('boxes')))
                            <div class="ds-board__chart" role="img" aria-label="{{ $chart['title'] }}: {{ $chart['rows']->map(fn ($d) => $d['date']->format('M j').' '.$d['boxes'])->join(', ') }}">
                                @foreach ($chart['rows'] as $day)
                                    <span class="ds-board__col" title="{{ $day['date']->format('D, M j') }}: {{ $day['boxes'] }}">
                                        <span class="ds-board__col-n">{{ $day['boxes'] ?: '' }}</span>
                                        <span @class(['ds-board__col-bar', 'is-today' => $day['date']->isToday(), 'is-zero' => ! $day['boxes']]) style="height: {{ max(2, round($day['boxes'] / $max * 120)) }}px"></span>
                                        <span class="ds-board__col-day">{{ $day['date']->isToday() ? 'Today' : $day['date']->format('j') }}</span>
                                    </span>
                                @endforeach
                            </div>
                        @else
                            @php($max = max(1, $chart['rows']->max('count') ?? 0))
                            @forelse ($chart['rows'] as $row)
                                <div class="ds-board__reason">
                                    <span class="ds-board__reason-row"><span>{{ $row['label'] }}</span><strong>{{ number_format($row['count']) }}</strong></span>
                                    <span class="ds-board__bar"><span class="ds-board__bar-fill ds-board__bar-fill--{{ $chart['tone'] ?? 'navy' }}" style="width: {{ round($row['count'] / $max * 100) }}%"></span></span>
                                </div>
                            @empty
                                <p class="ds-board__muted">{{ $chart['empty'] }}</p>
                            @endforelse
                        @endif
                    </section>
                @endforeach
            </div>
        @endif

        @if ($openCount !== null || $photos->isNotEmpty())
            <section class="ds-board__panel">
                <div class="ds-board__panel-head">
                    <h2>{{ $photosTitle }}</h2>
                    @if ($chips)
                        {{-- Part 65: holds --}}
                        <span class="ds-hold__chips">
                            @foreach (['all' => 'All open', 'hold' => '⏸ On hold', 'due' => 'Ends today or past'] as $k => $t)
                                <button type="button" wire:click="pickChip('{{ $k }}')" @class(['ds-hold__chip', 'is-on' => $chip === $k])>{{ $t }} · {{ $chips[$k] ?? 0 }}</button>
                            @endforeach
                            @if ($holdTypes->isNotEmpty())
                                <button type="button" class="ds-hold__put" wire:click="openHold">⏸ Put on hold</button>
                            @endif
                        </span>
                    @else
                        <span>{{ $openCount !== null ? trans_choice('{0} None open|{1} 1 open, newest first|[2,*] :count open, newest first', $openCount, ['count' => $openCount]) : 'Newest first' }}</span>
                    @endif
                </div>

                @if ($holdOpen)
                    <form class="ds-hold__form" wire:submit="putOnHold">
                        <b>⏸ Put on hold</b>
                        <div class="ds-hold__grid">
                            <label class="ds-hold__field"><span>Box number</span>
                                <input type="text" wire:model="holdCode" placeholder="CV00017" autocomplete="off">
                                @error('holdCode')<small class="is-err">{{ $message }}</small>@enderror
                                <label class="ds-hold__check"><input type="checkbox" wire:model="holdSet"> All boxes of the same customer (set)</label>
                            </label>
                            <div class="ds-hold__field"><span>Issue type (types that hold the box)</span>
                                @foreach ($holdTypes as $t)
                                    <label @class(['ds-hold__type', 'is-on' => $holdType === $t->id])>
                                        <input type="radio" wire:model.live="holdType" value="{{ $t->id }}">
                                        <span>{{ $t->issue_type }}</span>
                                        <small class="is-{{ $t->asked_by ?? 'office' }}">{{ \App\Support\Boxes\Holds::WHO[$t->asked_by] ?? 'Office' }}</small>
                                    </label>
                                @endforeach
                                @error('holdType')<small class="is-err">{{ $message }}</small>@enderror
                            </div>
                            <label class="ds-hold__field"><span>Until (empty: until released)</span>
                                <input type="date" wire:model="holdUntil" min="{{ now()->toDateString() }}">
                                @error('holdUntil')<small class="is-err">{{ $message }}</small>@enderror
                                @if (optional($holdTypes->firstWhere('id', $holdType))->asked_by === 'customer')
                                    <label class="ds-hold__check"><input type="checkbox" wire:model="holdTell"> Tell the receiver it is on hold (SMS)</label>
                                @endif
                            </label>
                            <label class="ds-hold__field"><span>Photos · at least 1, up to 5 (box + label, message, proof)</span>
                                <input type="file" wire:model="holdPhotos" accept="image/*" multiple>
                                <span class="ds-hold__thumbs">
                                    @foreach ($holdPhotos as $f)
                                        @if (method_exists($f, 'isPreviewable') && $f->isPreviewable())<img src="{{ $f->temporaryUrl() }}" alt="Photo {{ $loop->iteration }}">@endif
                                    @endforeach
                                </span>
                                <small wire:loading wire:target="holdPhotos">Uploading…</small>
                                @error('holdPhotos')<small class="is-err">{{ $message }}</small>@enderror
                                @error('holdPhotos.*')<small class="is-err">{{ $message }}</small>@enderror
                            </label>
                        </div>
                        <label class="ds-hold__field"><span>Remarks</span><input type="text" wire:model="holdNote" placeholder="Customer called, back from Manila on Dec 20"></label>
                        <span class="ds-hold__btns"><x-filament::button type="submit" wire:target="putOnHold,holdPhotos">Save · put on hold</x-filament::button><x-filament::button color="gray" outlined wire:click="closeHold">Cancel</x-filament::button></span>
                    </form>
                @endif

                @if ($photos->isEmpty())
                    <p class="ds-slider__empty">
                        <x-filament::icon icon="heroicon-m-check-circle" class="h-5 w-5" />
                        No open issues. Every reported box is resolved.
                    </p>
                @else
                    <div class="ds-slider"
                         wire:key="slider-{{ $photos->pluck('id')->join('-') }}"
                         x-data="{
                            index: 0,
                            count: {{ $photos->count() }},
                            perView: 4,
                            timer: null,
                            paused: false,
                            get last() { return Math.max(0, this.count - this.perView) },
                            init() {
                                this.measure();
                                window.addEventListener('resize', () => this.measure());
                                if (! window.matchMedia('(prefers-reduced-motion: reduce)').matches) {
                                    this.timer = setInterval(() => { if (! this.paused && ! document.hidden) this.next(true) }, 4000);
                                }
                            },
                            destroy() { clearInterval(this.timer) },
                            measure() {
                                const w = this.$refs.viewport.clientWidth;
                                this.perView = w < 520 ? 1 : w < 820 ? 2 : w < 1100 ? 3 : 4;
                                this.index = Math.min(this.index, this.last);
                            },
                            next(auto = false) { this.index = this.index >= this.last ? 0 : this.index + 1 },
                            prev() { this.index = this.index <= 0 ? this.last : this.index - 1 },
                         }"
                         x-on:mouseenter="paused = true"
                         x-on:mouseleave="paused = false"
                         x-on:focusin="paused = true"
                         x-on:focusout="paused = false"
                         role="region"
                         aria-roledescription="carousel"
                         aria-label="{{ $photosTitle }}">
                        <div class="ds-slider__viewport" x-ref="viewport">
                            <div class="ds-slider__track" x-bind:style="`transform: translateX(-${index * (100 / perView)}%)`">
                                @foreach ($photos as $i => $photo)
                                    <figure class="ds-slider__slide" x-bind:style="`flex-basis: ${100 / perView}%`" wire:key="issue-{{ $photo['id'] }}"
                                            role="group" aria-roledescription="slide" aria-label="{{ $i + 1 }} of {{ $photos->count() }}">
                                        <div class="ds-slider__card">
                                            <div class="ds-slider__photo">
                                                @if ($photo['url'])
                                                    <a data-ds-photo href="{{ $photo['url'] }}" target="_blank" rel="noopener"><img src="{{ $photo['url'] }}" alt="Photo of {{ $photo['title'] }}" loading="lazy"></a>
                                                @else
                                                    <span class="ds-board__photo-none">No photo</span>
                                                @endif
                                                <span class="ds-board__tag ds-board__tag--warn">{{ $photo['label'] }}</span>
                                            </div>
                                            @if ($photo['hold'] ?? null)
                                                <span @class(['ds-hold__band', 'is-due' => $photo['hold']['due']])>⏸ ON HOLD · {{ $photo['hold']['line'] }}</span>
                                            @endif
                                            <figcaption>
                                                <strong>{{ $photo['title'] }}</strong>
                                                <span>{{ $photo['meta'] }}</span>
                                                @if ($photo['note'] ?? null)
                                                    <span class="ds-slider__note">{{ $photo['note'] }}</span>
                                                @endif
                                            </figcaption>
                                            @if ($photo['hold'] ?? null)
                                                {{-- Part 65: a hold is released, extended or picked up, not resolved --}}
                                                <span class="ds-hold__acts">
                                                    @if ($photo['hold']['consolidator'] && ! $isAdmin)
                                                        <small>Only the Admin releases a consolidator’s hold.</small>
                                                    @else
                                                        @if ($photo['hold']['pickup'])
                                                            <x-filament::button size="sm" color="success" wire:click="releaseHold({{ $photo['id'] }}, 'picked')" wire:confirm="{{ $photo['title'] }} was picked up at the warehouse? It leaves the inventory.">Picked up</x-filament::button>
                                                        @endif
                                                        <x-filament::button size="sm" wire:click="releaseHold({{ $photo['id'] }})" wire:confirm="Release {{ $photo['title'] }}? It goes on the next trip of its route.">Release</x-filament::button>
                                                        <x-filament::button size="sm" color="gray" outlined wire:click="extendHold({{ $photo['id'] }})">Extend 1 week</x-filament::button>
                                                    @endif
                                                </span>
                                            @elseif (isset($photo['id']))
                                                <span class="ds-hold__acts">
                                                    <x-filament::button size="sm" color="success" outlined icon="heroicon-m-check"
                                                        wire:click="resolveIssue({{ $photo['id'] }})"
                                                        wire:confirm="Mark {{ $photo['title'] }} as resolved? It will leave the slider.">
                                                        Mark resolved
                                                    </x-filament::button>
                                                    @if (($photo['canHold'] ?? false) && $holdTypes->isNotEmpty())
                                                        <x-filament::button size="sm" color="warning" outlined wire:click="openHold({{ $photo['id'] }})">⏸ Hold</x-filament::button>
                                                    @endif
                                                </span>
                                            @endif
                                        </div>
                                    </figure>
                                @endforeach
                            </div>
                        </div>

                        <div class="ds-slider__controls" x-show="count > perView">
                            <button type="button" class="ds-slider__arrow" x-on:click="prev()" aria-label="Previous issues">
                                <x-filament::icon icon="heroicon-m-chevron-left" class="h-5 w-5" />
                            </button>
                            <span class="ds-slider__counter" x-show="last + 1 > 10" x-text="`${index + 1} / ${last + 1}`" aria-live="polite"></span>
                            <div class="ds-slider__dots" x-show="last + 1 <= 10">
                                <template x-for="n in last + 1" :key="n">
                                    <button type="button" class="ds-slider__dot" x-bind:class="{ 'is-active': n - 1 === index }"
                                            x-on:click="index = n - 1" x-bind:aria-label="`Go to slide ${n}`" x-bind:aria-current="n - 1 === index"></button>
                                </template>
                            </div>
                            <button type="button" class="ds-slider__arrow" x-on:click="next()" aria-label="Next issues">
                                <x-filament::icon icon="heroicon-m-chevron-right" class="h-5 w-5" />
                            </button>
                        </div>
                    </div>
                @endif
            </section>
        @endif
    </div>
</x-filament-widgets::widget>
