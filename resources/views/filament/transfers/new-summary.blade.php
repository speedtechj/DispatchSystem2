{{-- Part 136 (board 163d): the summary of the new transfer, and what to do next. --}}
<div style="background: #0e2433; color: #fff; border-radius: 1rem; padding: 1.2rem; display: flex; flex-direction: column; gap: .75rem">
    <b style="font-size: .8rem; opacity: .7">This transfer</b>
    <b style="font-size: 1.3rem; line-height: 1.3">{{ $from ?: 'From ?' }} → {{ $to ?: 'pick a warehouse' }}</b>
    <div style="display: grid; grid-template-columns: auto 1fr; gap: .35rem .9rem; font-size: .92rem">
        <span style="opacity: .7">Truck</span><b>{{ $truck ?: '—' }}</b>
        <span style="opacity: .7">Leaves</span><b>{{ $leaves ?: '—' }}</b>
        <span style="opacity: .7">Arrives</span><b>{{ $arrives ?: '—' }}</b>
        <span style="opacity: .7">Waiting</span><b>{{ $waiting ?: '—' }}</b>
    </div>
    <div style="font-size: .82rem; line-height: 1.6; background: rgb(255 255 255 / .08); border-radius: .6rem; padding: .6rem .75rem">
        Next: load the boxes with <b>Scan app › Sort to trips</b>, then tap <b>Truck left</b> when it goes.
    </div>
</div>
