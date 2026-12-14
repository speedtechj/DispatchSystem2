{{-- Part 91 (board 126): changes to where this trip goes --}}
<div class="ds-tchg">
    <b>Trip history</b>
    @foreach ($changes as $c)
        <span><b>{{ $c['title'] }}</b><small>{{ $c['meta'] }}</small></span>
    @endforeach
</div>
