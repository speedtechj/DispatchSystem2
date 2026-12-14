<x-filament-panels::page>
<div class="flex flex-col gap-5 text-[#0e2433] dark:text-white">
    <div class="grid gap-3 md:grid-cols-3">
        <span class="flex flex-col gap-2 rounded-xl bg-white p-4 ring-1 ring-slate-200 dark:bg-white/5 dark:ring-white/10"><b>Clear cache</b><small class="text-[12.5px] text-slate-500">Kapag hindi lumalabas ang bagong page o menu pagkatapos ng update.</small><button type="button" wire:click="clearCache" class="self-start rounded-lg bg-[#0e2433] px-3 py-1.5 text-[12.5px] font-bold text-white">I-clear</button></span>
        <span class="flex flex-col gap-2 rounded-xl bg-white p-4 ring-1 ring-slate-200 dark:bg-white/5 dark:ring-white/10"><b>Retry failed jobs</b><small class="text-[12.5px] text-slate-500">{{ $failed }} job ang bumagsak.</small><button type="button" wire:click="retryFailed" @disabled(! $failed) class="self-start rounded-lg bg-[#0e2433] px-3 py-1.5 text-[12.5px] font-bold text-white disabled:opacity-40">Retry</button></span>
        <span class="flex flex-col gap-2 rounded-xl bg-white p-4 ring-1 ring-slate-200 dark:bg-white/5 dark:ring-white/10"><b>Demo data</b><small class="text-[12.5px] text-slate-500">Sa Mac lang (local) at sa walang lamang database. Patay sa server.</small><button type="button" wire:click="demo" wire:confirm="Ilagay ang demo data?" @disabled(! $canDemo) class="self-start rounded-lg bg-[#0e2433] px-3 py-1.5 text-[12.5px] font-bold text-white disabled:opacity-40">Ilagay</button></span>
    </div>
    {{-- Part 83 (board 119): Fix columns from manifest (developer only) --}}
    <div class="ds-cot">
        <div class="flex items-center justify-between gap-3"><b class="text-[18px]">Fix columns from manifest</b><small class="rounded-full bg-slate-100 px-2 py-0.5 font-bold text-slate-500 dark:bg-white/10">Developer only</small></div>
        <small class="text-slate-500">For a container imported with the wrong columns. Nothing is deleted or added, no status is sent.</small>

        <b class="text-[14px]">1 · Container</b>
        @if ($fixPicked)
            <div class="ds-cot__grp"><span><b>{{ $fixPicked->container_no }}</b> · {{ $fixPicked->invoices_count }} boxes</span><button type="button" wire:click="$set('fixContainer', null)" class="font-bold text-[#2f6fb0]">Change</button></div>
        @else
            <input type="search" wire:model.live.debounce.500ms="fixSearch" placeholder="Container number" class="rounded-lg border-0 px-3 py-2 ring-1 ring-slate-300 dark:bg-white/5 dark:ring-white/20">
            <div class="flex flex-col gap-1">
                @foreach ($fixContainers as $c)
                    <button type="button" wire:click="pickFixContainer({{ $c->id }})" class="ds-cot__grp text-left"><span><b>{{ $c->container_no }}</b> · {{ $c->consolidator?->company_name ?? '—' }} · {{ $c->invoices_count }} boxes</span><small>{{ $c->created_at?->format('M j') }}</small></button>
                @endforeach
            </div>
        @endif

        @if ($fixPicked)
            <b class="text-[14px]">2 · The manifest of {{ $fixPicked->container_no }} (Excel .xlsx or CSV)</b>
            <input type="file" wire:model="fixFile" accept=".xlsx,.csv,.txt">
            <div wire:loading wire:target="fixFile"><small>Reading the file…</small></div>
            @if ($fixPath && $fixHeaders)
                <small class="text-slate-500">📄 {{ $fixName }} · {{ count($fixHeaders) }} columns</small>
                <div class="grid grid-cols-[11rem_1fr] items-center gap-2 text-[14px]">
                    <b>Match by invoice</b>
                    <select wire:model="fixInvoiceCol" class="rounded-lg border-0 py-1.5 ring-1 ring-slate-300 dark:bg-white/5"><option value="">Column…</option>@foreach ($fixHeaders as $i => $h)<option value="{{ $i }}">{{ $h !== '' ? $h : 'Column '.($i + 1) }}</option>@endforeach</select>
                    <span>+ Receiver <small class="text-slate-500">(two boxes, same number)</small></span>
                    <select wire:model="fixReceiverCol" class="rounded-lg border-0 py-1.5 ring-1 ring-slate-300 dark:bg-white/5"><option value="">None</option>@foreach ($fixHeaders as $i => $h)<option value="{{ $i }}">{{ $h !== '' ? $h : 'Column '.($i + 1) }}</option>@endforeach</select>
                    <b class="col-span-2 mt-1">Fix these columns</b>
                    @foreach (\App\Support\Manifest\FixColumns::FIELDS as $f => $label)
                        <label class="flex items-center gap-2"><input type="checkbox" wire:model.live="fixOn.{{ $f }}" class="rounded"> {{ $label }}</label>
                        @if ($fixOn[$f] ?? false)
                            <select wire:model="fixMap.{{ $f }}" class="rounded-lg border-0 py-1.5 ring-1 ring-slate-300 dark:bg-white/5"><option value="">Column…</option>@foreach ($fixHeaders as $i => $h)<option value="{{ $i }}">{{ $h !== '' ? $h : 'Column '.($i + 1) }}</option>@endforeach</select>
                        @else
                            <span class="text-slate-400">—</span>
                        @endif
                    @endforeach
                </div>
                <small class="text-slate-500">Columns not ticked are not touched.</small>
                <button type="button" wire:click="previewFix" class="ds-cot__btn is-dark">Preview</button>
            @endif
        @endif

        @if ($fixPlan)
            <b class="text-[14px]">3 · Preview: nothing changed yet</b>
            <div class="flex flex-wrap gap-2 text-[13px] font-bold">
                <span class="rounded-full bg-amber-100 px-2.5 py-1 text-amber-800">{{ $fixPlan['change'] }} will change</span>
                <span class="rounded-full bg-emerald-100 px-2.5 py-1 text-emerald-800">{{ $fixPlan['same'] }} same</span>
                <span class="rounded-full bg-slate-100 px-2.5 py-1 text-slate-600">{{ $fixPlan['missing'] }} not in the file</span>
                <span class="rounded-full bg-slate-100 px-2.5 py-1 text-slate-600">{{ $fixPlan['extra'] }} in the file, not in this container</span>
            </div>
            <label class="flex items-center gap-2 text-[13px]"><input type="checkbox" wire:model.live="fixOnlyChanges" class="rounded"> Show only the ones that change</label>
            <div class="overflow-x-auto">
                <table class="w-full text-[13px]">
                    <tr class="text-left text-slate-500"><th class="p-1.5">Invoice</th><th class="p-1.5">Receiver</th><th class="p-1.5">Changes</th><th class="p-1.5"></th></tr>
                    @foreach (collect($fixPlan['rows'])->when($fixOnlyChanges, fn ($r) => $r->where('state', 'change'))->take(60) as $r)
                        <tr class="border-t border-slate-100 dark:border-white/10">
                            <td class="p-1.5 font-bold">{{ $r['invoice'] }}</td>
                            <td class="p-1.5">{{ $r['receiver'] }}</td>
                            <td class="p-1.5">
                                @forelse ($r['diff'] as $f => [$old, $new])
                                    <div>{{ \App\Support\Manifest\FixColumns::FIELDS[$f] }}: <span class="text-red-600 line-through">{{ $old !== '' ? $old : '—' }}</span> → <b>{{ $new }}</b></div>
                                @empty
                                    <span class="text-slate-400">{{ $r['state'] === 'missing' ? 'Not in the file · stays as it is' : '—' }}</span>
                                @endforelse
                            </td>
                            <td class="p-1.5"><span @class(['rounded-full px-2 py-0.5 text-[12px] font-bold', 'bg-amber-100 text-amber-800' => $r['state'] === 'change', 'bg-emerald-100 text-emerald-800' => $r['state'] === 'same', 'bg-slate-100 text-slate-600' => $r['state'] === 'missing'])>{{ ['change' => 'will change', 'same' => 'same', 'missing' => 'not in file'][$r['state']] }}</span></td>
                        </tr>
                    @endforeach
                </table>
            </div>
            <small class="text-slate-500">Showing up to 60 of {{ count($fixPlan['rows']) }}.</small>
            <div class="flex gap-2">
                <button type="button" wire:click="applyFix" wire:confirm="Fix {{ $fixPlan['change'] }} boxes now?" @disabled($fixPlan['change'] === 0) class="ds-cot__btn is-dark disabled:opacity-40">✓ Fix {{ $fixPlan['change'] }} boxes</button>
                <button type="button" wire:click="$set('fixPlan', null)" class="ds-cot__btn" style="background:transparent;box-shadow:inset 0 0 0 1px rgb(127 140 150 / .4)">Back</button>
            </div>
        @endif

        @if ($fixDone)
            <div class="ds-cot__ok"><b class="text-[15px]">✓ {{ $fixDone['n'] }} boxes fixed</b><br><small>{{ $fixDone['fields'] }} from {{ $fixDone['file'] }} · by {{ $fixDone['by'] }} · {{ $fixDone['at'] }}</small></div>
            <small>Box history of each box: “Fixed from manifest” (old → new). You can run it again: boxes already right show as same.</small>
        @endif
    </div>

    {{-- Part 92 (board 127): Hide old trips: nothing deleted, blank = show all --}}
    <div class="ds-cot">
        <b class="text-[18px]">Hide old trips</b>
        <small class="text-slate-500">Trips made before this day are hidden from the places checked below. Nothing is deleted: Box history, Find box and the trip itself (by its link) still have them. Blank = show all.</small>
        <div class="flex flex-wrap items-center gap-3">
            <label class="font-bold">Hide trips made before</label>
            <input type="date" wire:model.live="oldFrom" class="rounded-lg border-slate-300">
            @if ($oldFrom)<button type="button" wire:click="$set('oldFrom', null)" class="text-slate-500">✕ clear</button>@endif
        </div>
        <div class="grid gap-1 sm:grid-cols-2">
            @foreach ($oldGroups as $k => $label)
                <label class="flex items-center gap-2 text-[14px]"><input type="checkbox" wire:model="oldWhere.{{ $k }}"> {{ $label }}</label>
            @endforeach
        </div>
        @if ($oldHidden)
            <div class="rounded-xl bg-[#fff4c6] p-3 text-[13.5px] leading-relaxed text-[#7a5a00]">
                <b>Hidden: {{ $oldHidden['total'] }} trips</b> made before {{ \Illuminate\Support\Carbon::parse($oldFrom)->format('M j, Y') }}
                ({{ collect($oldHidden['places'])->take(6)->map(fn ($n, $p) => $p.' '.$n)->join(' · ') }}).
                @if (($oldOpen['n'] ?? 0) > 0)
                    <br><b>{{ $oldOpen['n'] }} of them still have boxes not delivered:</b> {{ implode(', ', $oldOpen['trips']) }}{{ $oldOpen['n'] > count($oldOpen['trips']) ? ', …' : '' }}
                @endif
            </div>
        @endif
        <button type="button" wire:click="saveOldTrips" class="ds-cot__btn is-dark">Save</button>
    </div>

    {{-- Part 81 (board 118 A3): Clean old trips: one button, no terminal --}}
    <div class="ds-cot">
        <div class="flex items-center justify-between gap-3"><b class="text-[18px]">Clean old trips</b><small class="text-slate-500">Last checked: {{ $staleChecked ?? 'never' }}</small></div>
        @if ($staleDone)
            <div class="ds-cot__ok"><b class="text-[15px]">✓ {{ $staleDone['total'] }} fixed</b><br><small>Backup: {{ $staleDone['file'] }} · by {{ $staleDone['by'] }} · {{ $staleDone['at'] }}</small></div>
            @if ($staleDone['office'] > 0)<small class="text-slate-500">{{ $staleDone['office'] }} left for the office: Inventory › Why on floor.</small>@endif
            <button type="button" wire:click="checkStale" class="ds-cot__btn" style="background:transparent;box-shadow:inset 0 0 0 1px rgb(127 140 150 / .4)">🔍 Check again</button>
        @elseif ($stale)
            <b class="text-[16px]">Found {{ $stale['fix'] }} to fix · {{ $stale['office'] }} for the office</b>
            @foreach (\App\Support\Trips\StaleTrips::GROUPS as $k => [$code, $label, $office])
                @isset($stale['groups'][$k])
                    <div class="ds-cot__grp"><span><b class="font-mono">{{ $code }}</b> · {{ $label }}</span><b @class(['is-office' => $office])>{{ $stale['groups'][$k]['n'] }}</b></div>
                @endisset
            @endforeach
            <small class="text-slate-500">@foreach ($stale['places'] as $p => $n){{ $p }} {{ $n }}@if (! $loop->last) · @endif @endforeach</small>
            <details><summary class="cursor-pointer font-bold text-[#2f6fb0]">See the list</summary>
                @foreach (\App\Support\Trips\StaleTrips::GROUPS as $k => [$code, $label])
                    @if (! empty($stale['groups'][$k]['items']))
                        <b class="mt-2 block">{{ $code }} · {{ $label }}</b>
                        @foreach ($stale['groups'][$k]['items'] as $line)<div class="font-mono">{{ $line }}</div>@endforeach
                        @if ($stale['groups'][$k]['n'] > count($stale['groups'][$k]['items']))<div>…and {{ $stale['groups'][$k]['n'] - count($stale['groups'][$k]['items']) }} more</div>@endif
                    @endif
                @endforeach
            </details>
            <div class="flex gap-2">
                <button type="button" wire:click="fixStale" wire:confirm="Fix {{ $stale['fix'] }} now? A backup is saved first. D and G are not touched." @disabled($stale['fix'] === 0) class="ds-cot__btn is-dark disabled:opacity-40">✓ Fix {{ $stale['fix'] }} now</button>
                <button type="button" wire:click="$set('stale', null)" class="ds-cot__btn" style="background:transparent;box-shadow:inset 0 0 0 1px rgb(127 140 150 / .4)">Cancel</button>
            </div>
            <small class="text-slate-500">A backup is saved before anything changes.</small>
        @else
            <small class="text-slate-500">Checks every warehouse. Nothing changes until you press Fix.</small>
            <button type="button" wire:click="checkStale" class="ds-cot__btn">🔍 Check old trips</button>
        @endif
    </div>

    <div class="flex flex-col gap-2">
        <b class="text-[15px]">Developer accounts (dito lang makikita, wala sa Admin › Users)</b>
        @foreach ($devs as $d)
            <div class="flex flex-wrap items-center gap-3 rounded-xl bg-white px-4 py-3 text-[13.5px] ring-1 ring-slate-200 dark:bg-white/5 dark:ring-white/10"><b>{{ $d->email }}</b><span class="text-slate-500">{{ $d->first_name }} · {{ $d->is_active ? 'active' : 'naka-off' }}</span></div>
        @endforeach
        <div class="rounded-xl bg-[#0b1620] px-4 py-3 font-mono text-[12.5px] text-slate-200">php artisan dev:grant email@… [--new | --revoke] · php artisan dev:reset-password email@…</div>
    </div>
</div>
</x-filament-panels::page>
