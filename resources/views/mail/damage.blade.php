{{-- Part 75: damage email. The photos are embedded (shown in the email and kept as attachments). --}}
<div style="font-family: Arial, sans-serif; font-size: 14px; color: #0e2433; line-height: 1.55; max-width: 640px">
    {!! nl2br(e($body)) !!}
    @if ($photos)
        <div style="margin-top: 16px">
            @foreach ($photos as $i => $ph)
                <img src="{{ $message->embedData($ph['data'], $ph['name'], 'image/jpeg') }}" alt="Photo {{ $i + 1 }}" style="width: 190px; height: 150px; object-fit: cover; border-radius: 8px; margin: 0 6px 6px 0">
            @endforeach
        </div>
    @endif
    @if ($note)
        <p style="color: #5b6b78; font-size: 12.5px">{{ $note }}</p>
    @endif
</div>
