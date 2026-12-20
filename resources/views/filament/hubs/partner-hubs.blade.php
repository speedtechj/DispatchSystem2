<x-filament-panels::page>
    {{-- Part 118 (board 147): Admin › Partner hubs --}}
    @php
        $chip = fn ($n, $label, $color) => '<span style="display:inline-flex;gap:4px;align-items:baseline;font-size:12px;color:#5b6b78">'.e($label).' <b style="font-size:14px;color:'.($n ? $color : '#9aa7b2').'">'.(int) $n.'</b></span>';
        $colors = ['planned' => '#2563eb', 'loading' => '#d97706', 'road' => '#15803d', 'back' => '#b45309'];
        $card = 'background:#fff;border-radius:14px;box-shadow:0 0 0 1px #dde3e8';
    @endphp
    <style>
        .ph-wrap { display: grid; grid-template-columns: 340px 1fr; gap: 18px; align-items: start }
        @media (max-width: 1000px) { .ph-wrap { grid-template-columns: 1fr } }
        .ph-hub { display: block; width: 100%; text-align: left; padding: 10px 12px; border-radius: 12px; border: 0; background: transparent; cursor: pointer }
        .ph-hub:hover { background: #f3f6f8 }
        .ph-hub.on { background: #e8f0fe; box-shadow: inset 3px 0 0 #2563eb }
        .ph-tab { padding: 8px 14px; border-radius: 999px; border: 0; cursor: pointer; font-weight: 700; font-size: 14px; background: transparent; color: #5b6b78 }
        .ph-tab.on { background: #0e2433; color: #fff }
        .ph-t { width: 100%; border-collapse: collapse; font-size: 14px }
        .ph-t th { text-align: left; font-size: 12px; color: #5b6b78; padding: 8px 10px; border-bottom: 1px solid #dde3e8 }
        .ph-t td { padding: 9px 10px; border-bottom: 1px solid #eef1f4; vertical-align: top }
        .dark .ph-hub:hover { background: rgba(255,255,255,.05) } .dark .ph-hub.on { background: rgba(37,99,235,.2) }
    </style>

    <div class="ph-wrap">
        {{-- left: the hubs --}}
        <div style="{{ $card }};padding:12px;display:flex;flex-direction:column;gap:8px" class="dark:!bg-gray-900">
            <input type="search" wire:model.live.debounce.300ms="find" placeholder="🔍 Search a hub…"
                   style="width:100%;padding:9px 12px;border-radius:10px;border:1px solid #dde3e8;font-size:14px;background:transparent">
            <label style="display:flex;gap:6px;align-items:center;font-size:13px;color:#5b6b78;padding:0 4px">
                <input type="checkbox" wire:model.live="favOnly"> ⭐ Favorites only
            </label>

            @php
                $sections = collect();
                if ($starred->isNotEmpty()) { $sections->put('⭐ Favorites', $starred); }
                foreach ($groups as $g => $list) { $sections->put(\App\Support\Hubs\PartnerHubBoard::GROUPS[$g], $list); }
            @endphp
            @forelse ($sections as $title => $list)
                <div style="font-size:12px;font-weight:800;color:#5b6b78;padding:6px 4px 0">{{ $title }}</div>
                @foreach ($list as $r)
                    <div wire:key="hub-{{ $r['id'] }}" style="position:relative">
                        <button type="button" wire:click="pick({{ $r['id'] }})" class="ph-hub {{ (int) $this->hubId === $r['id'] ? 'on' : '' }}">
                            <div style="display:flex;gap:8px;align-items:center;padding-right:28px">
                                <b style="font-size:15px">{{ $r['name'] }}</b>
                                @if ($r['problems'])
                                    <span style="margin-left:auto;font-size:12px;font-weight:800;color:#c0392b">{{ $r['problems'] }} ⚠</span>
                                @endif
                            </div>
                            <div style="font-size:12.5px;color:#5b6b78;margin:2px 0 6px">{{ $r['island'] ? $r['island'].' · ' : '' }}{{ $r['line'] }}</div>
                            <div style="display:flex;gap:12px;flex-wrap:wrap">
                                @foreach (\App\Support\Hubs\PartnerHubBoard::BUCKETS as $k => $label)
                                    {!! $chip($r['counts'][$k], $label, $colors[$k]) !!}
                                @endforeach
                            </div>
                        </button>
                        <button type="button" wire:click="fav({{ $r['id'] }})" title="Favorite"
                                style="position:absolute;top:8px;right:8px;border:0;background:transparent;cursor:pointer;font-size:16px;opacity:{{ in_array($r['id'], $favs, true) ? 1 : .35 }}">⭐</button>
                    </div>
                @endforeach
            @empty
                <p style="font-size:14px;color:#5b6b78;padding:8px 4px">No partner hub found. A partner hub is a hub with its own panel (Logistic hubs › Is company) or one whose truck picks up at our warehouse.</p>
            @endforelse
        </div>

        {{-- right: the chosen hub --}}
        <div style="display:flex;flex-direction:column;gap:14px;min-width:0">
            @if ($hub)
                <div style="{{ $card }};padding:16px 18px;display:flex;flex-direction:column;gap:10px" class="dark:!bg-gray-900">
                    <div style="display:flex;gap:12px;align-items:center;flex-wrap:wrap">
                        <span style="font-size:20px">{{ ($row['problems'] ?? 0) ? '🔴' : '🟢' }}</span>
                        <b style="font-size:20px">{{ $hub->hub_name }}</b>
                        <span style="font-size:13.5px;color:#5b6b78">
                            {{ $row['island'] ?? '' }}{{ isset($row) ? ' · '.\App\Support\Hubs\PartnerHubBoard::GROUPS[$row['group']] : '' }}
                            · {{ $today['trucks'] }} {{ str('truck')->plural($today['trucks']) }} · {{ $today['crew'] }} crew
                            · what you do here is marked “for {{ $hub->hub_name }}”
                        </span>
                        <span style="margin-left:auto">{{ $this->newTripAction }}</span>
                    </div>
                    <div style="display:flex;gap:18px;flex-wrap:wrap;align-items:baseline;font-size:14px">
                        <b style="font-size:13px;color:#5b6b78">Today:</b>
                        @foreach (\App\Support\Hubs\PartnerHubBoard::BUCKETS as $k => $label)
                            {!! $chip($row['counts'][$k] ?? 0, $k === 'road' ? 'On the road' : $label, $colors[$k]) !!}
                        @endforeach
                        <span>📦 <b>{{ $today['waiting'] }}</b> waiting</span>
                        <span><b>{{ $today['out'] }}</b> out</span>
                        <span style="color:#15803d"><b>{{ $today['delivered'] }}</b> delivered</span>
                        <span style="color:{{ $today['failed'] ? '#c0392b' : 'inherit' }}"><b>{{ $today['failed'] }}</b> failed</span>
                    </div>
                    @if ($online)
                        <div style="padding:8px 12px;border-radius:10px;background:#fff4c6;color:#7a5a00;font-size:13.5px">
                            👤 {{ implode(', ', array_slice($online, 0, 4)) }} of {{ $hub->hub_name }} {{ count($online) === 1 ? 'is' : 'are' }} signed in now · changes may cross
                        </div>
                    @endif
                </div>

                <div style="display:flex;gap:6px;flex-wrap:wrap">
                    @foreach (\App\Filament\Pages\PartnerHubs::TABS as $k => $label)
                        <button type="button" wire:click="setTab('{{ $k }}')" class="ph-tab {{ $this->tab === $k ? 'on' : '' }}">{{ $label }}</button>
                    @endforeach
                </div>

                @if ($this->tab === 'trips')
                    {{ $this->table }}
                @elseif ($this->tab === 'trucks')
                    <div style="{{ $card }};overflow:auto" class="dark:!bg-gray-900">
                        <table class="ph-t">
                            <tr><th>Truck</th><th>Space</th><th>Team</th><th>Open trips</th><th></th></tr>
                            @forelse ($trucks as $t)
                                <tr style="opacity:{{ $t['active'] ? 1 : .5 }}">
                                    <td><b>{{ $t['plate'] }}</b>{{ $t['active'] ? '' : ' · inactive' }}</td>
                                    <td>{{ $t['space'] === '∞' ? '∞ No limit' : $t['space'] }}</td>
                                    <td>{{ $t['team'] ?: '— no team' }}</td>
                                    <td>{{ $t['trips'] ?: '—' }}</td>
                                    <td style="text-align:right"><a href="{{ \App\Filament\Pages\TruckProfile::getUrl(['truck' => $t['id']]) }}" style="color:#2563eb;font-weight:700">Open</a></td>
                                </tr>
                            @empty
                                <tr><td colspan="5" style="color:#5b6b78">No trucks for this hub.</td></tr>
                            @endforelse
                        </table>
                    </div>
                @elseif ($this->tab === 'crew')
                    <div style="{{ $card }};overflow:auto" class="dark:!bg-gray-900">
                        <table class="ph-t">
                            <tr><th>Name</th><th>Position</th><th>On open trips</th></tr>
                            @forelse ($crew as $c)
                                <tr style="opacity:{{ $c['active'] ? 1 : .5 }}">
                                    <td><b>{{ $c['name'] }}</b>{{ $c['active'] ? '' : ' · inactive' }}</td>
                                    <td>{{ $c['position'] ?: '—' }}</td>
                                    <td>{{ $c['trips'] ?: '—' }}@if (substr_count((string) $c['trips'], ',') >= 1) <span style="color:#c0392b;font-weight:700"> · on many trips</span>@endif</td>
                                </tr>
                            @empty
                                <tr><td colspan="3" style="color:#5b6b78">No crew for this hub.</td></tr>
                            @endforelse
                        </table>
                    </div>
                @elseif ($this->tab === 'boxes')
                    <div style="{{ $card }};overflow:auto" class="dark:!bg-gray-900">
                        <div style="padding:10px 12px;font-size:13.5px;color:#5b6b78">At the hub, not on one of its trips yet: <b>{{ $waiting['total'] }}</b>{{ $waiting['total'] > count($waiting['rows']) ? ' · oldest '.count($waiting['rows']).' shown' : '' }}</div>
                        <table class="ph-t">
                            <tr><th>Box</th><th>Place</th><th>Days waiting</th></tr>
                            @forelse ($waiting['rows'] as $b)
                                <tr>
                                    <td><b>{{ $b['code'] }}</b></td>
                                    <td>{{ $b['place'] ?: '—' }}</td>
                                    <td style="color:{{ ($b['days'] ?? 0) >= 7 ? '#c0392b' : 'inherit' }}">{{ $b['days'] ?? '—' }}</td>
                                </tr>
                            @empty
                                <tr><td colspan="3" style="color:#5b6b78">No boxes waiting.</td></tr>
                            @endforelse
                        </table>
                    </div>
                @else
                    <div style="{{ $card }};overflow:auto" class="dark:!bg-gray-900">
                        <div style="padding:10px 12px;font-size:13.5px;color:#5b6b78;display:flex;gap:10px">
                            Last 30 lines for this hub · read only
                            @if ($activityUrl)<a href="{{ $activityUrl }}" style="margin-left:auto;color:#2563eb;font-weight:700">Open all in Activity</a>@endif
                        </div>
                        <table class="ph-t">
                            <tr><th>When</th><th>Who</th><th>What changed</th></tr>
                            @forelse ($activity as $a)
                                <tr>
                                    <td style="white-space:nowrap">{{ $a->created_at?->format('M j, g:i A') }}</td>
                                    <td>{{ $a->who() }}@if ($a->hub_id && $a->user_hub_id && (int) $a->hub_id !== (int) $a->user_hub_id)<span style="color:#b45309"> · for {{ $hub->hub_name }}</span>@endif</td>
                                    <td>{{ $a->whatChanged() }}</td>
                                </tr>
                            @empty
                                <tr><td colspan="3" style="color:#5b6b78">Nothing written down yet.</td></tr>
                            @endforelse
                        </table>
                    </div>
                @endif
            @else
                <div style="{{ $card }};padding:18px;color:#5b6b78" class="dark:!bg-gray-900">Pick a hub on the left.</div>
            @endif
        </div>
    </div>
</x-filament-panels::page>
