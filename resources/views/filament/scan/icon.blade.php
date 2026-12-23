@switch($name)
    @case('boxcheck'){{-- Part 129: box check --}}
        <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M3 7.5 10 4l7 3.5v5"/><path d="M3 7.5v8L10 19l2-1"/><path d="M3 7.5 10 11l7-3.5M10 11v8"/><circle cx="17" cy="16" r="3"/><path d="m19.2 18.2 2.3 2.3"/></svg>
        @break
    @case('pickup'){{-- Part 121: customer pickup --}}
        <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><circle cx="8" cy="5.5" r="2.5"/><path d="M3.5 20v-5.5A4.5 4.5 0 0 1 8 10h0a4.5 4.5 0 0 1 4.5 4.5V16"/><path d="M13 13h8v7h-8zM13 16.5h8M17 13v3.5"/></svg>
        @break
    @case('container')
        <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><rect x="2.5" y="6" width="19" height="13" rx="1.5"/><path d="M7 6v13M12 6v13M17 6v13"/></svg>
        @break
    @case('truck')
        <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M2.5 6.5h11v9h-11zM13.5 9.5h4l3 3v3h-7"/><circle cx="6.5" cy="17.5" r="1.8"/><circle cx="16.5" cy="17.5" r="1.8"/></svg>
        @break
    @case('out')
        <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M3 20V9l6-4 6 4v11"/><path d="M13 14h8m-3-3 3 3-3 3"/></svg>
        @break
    @case('in')
        <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M21 20V9l-6-4-6 4v11"/><path d="M11 14H3m3-3-3 3 3 3"/></svg>
        @break
    @case('return')
        <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M9 14 4 9l5-5"/><path d="M4 9h10.5a5.5 5.5 0 0 1 0 11H11"/></svg>
        @break
    @case('pick')
        <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M4 8.5 12 4l8 4.5v7L12 20l-8-4.5z"/><path d="M4 8.5 12 13l8-4.5M12 13v7"/><path d="m15.5 2.5 2 2 3.5-3.5"/></svg>
        @break
    @case('sort')
        <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M4 7h9m0 0-3-3m3 3-3 3"/><path d="M4 17h9m0 0-3-3m3 3-3 3"/><rect x="15.5" y="4" width="5" height="6" rx="1"/><rect x="15.5" y="14" width="5" height="6" rx="1"/></svg>
        @break
@endswitch
