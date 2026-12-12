{{-- Part 86 (board 122): the office let this trip's driver use gallery photos --}}
@if ($allow)
    @php($used = \App\Support\Deliveries\GalleryPhotos::used($allow))
    <div class="ds-galoff" role="status">
        <span>
            <b>🖼 Gallery photos allowed until {{ $allow->until->format('g:i A') }}</b>
            <small>{{ \App\Support\Deliveries\GalleryPhotos::line($allow) }} · since {{ $allow->created_at->format('g:i A') }} · {{ $used }} delivered with gallery photos</small>
        </span>
        <small>Turn off: button at the top</small>
    </div>
@endif
