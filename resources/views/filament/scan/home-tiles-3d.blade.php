{{--
    Part 146 (boards 168, 168c): the Home tiles of the Scan app in 3D. Looks only: same tiles, counts and taps.
    Dark (default) = glass cards with a tilted glowing icon; Light = soft "clay" cards with a raised icon block.
    Hover (mouse) lifts a card; a tap presses it in. No motion when the phone asks for reduced motion.
--}}
<style>
    .ds-sh__grid .ds-sh__tile { border-radius: 1.35rem; padding: 0.95rem; background: linear-gradient(160deg, rgb(255 255 255 / .14), rgb(255 255 255 / .04)); box-shadow: inset 0 0 0 1px rgb(255 255 255 / .12), 0 14px 28px rgb(0 0 0 / .35); transition: transform .18s ease, box-shadow .18s ease, filter .18s ease; animation: ds-tile-in .35s ease both; -webkit-tap-highlight-color: transparent; }
    .ds-sh__grid .ds-sh__tile.is-done { background: linear-gradient(160deg, rgb(255 255 255 / .08), rgb(255 255 255 / .02)); }
    .ds-sh__grid .ds-sh__chip { width: 2.9rem; height: 2.9rem; border-radius: 0.95rem; color: #fff; background: linear-gradient(145deg, var(--c), color-mix(in srgb, var(--c) 60%, #000)); box-shadow: inset 0 0 0 1px rgb(255 255 255 / .25), 0 8px 18px color-mix(in srgb, var(--c) 45%, transparent); transform: perspective(200px) rotateX(10deg); transition: transform .18s ease; }
    /* Part 147 (board 168d): the group name inside the tile (no group headings, no gaps) */
    .ds-sh__grid .ds-sh__group { margin-top: 0.35rem; font-style: normal; font-size: 0.66rem; font-weight: 800; letter-spacing: .01em; color: color-mix(in srgb, var(--c) 75%, #ffffff); }
    html[data-app-theme="light"] .ds-sh__grid .ds-sh__group { color: color-mix(in srgb, var(--c) 70%, #000000); }
    .ds-sh__grid .ds-sh__group + strong { margin-top: 0; }
    .ds-sh__grid .ds-sh__chip svg { color: #ffffff; stroke: currentColor; }
    .ds-sh__grid .ds-sh__badge.is-on { box-shadow: 0 0 14px color-mix(in srgb, var(--c) 60%, transparent); }
    .ds-sh__grid .ds-sh__tile.is-done .ds-sh__chip { filter: saturate(.55); }

    html[data-app-theme="light"] .ds-sh__grid .ds-sh__tile { background: linear-gradient(160deg, #ffffff, color-mix(in srgb, var(--c) 12%, #ffffff)); box-shadow: 0 6px 0 color-mix(in srgb, var(--c) 18%, #e8edf2), 0 12px 22px rgb(14 36 51 / .10), inset 0 1px 0 #ffffff; }
    html[data-app-theme="light"] .ds-sh__grid .ds-sh__tile.is-done { background: linear-gradient(160deg, #ffffff, #f3f6f9); box-shadow: 0 6px 0 #e8edf2, 0 12px 22px rgb(14 36 51 / .08), inset 0 1px 0 #ffffff; }
    html[data-app-theme="light"] .ds-sh__grid .ds-sh__chip { color: #ffffff; background: linear-gradient(145deg, var(--c), color-mix(in srgb, var(--c) 80%, #000)); box-shadow: 0 5px 0 color-mix(in srgb, var(--c) 45%, transparent), 0 10px 18px color-mix(in srgb, var(--c) 30%, transparent), inset 0 2px 0 rgb(255 255 255 / .45); transform: translateY(-2px); }
    html[data-app-theme="light"] .ds-sh__grid .ds-sh__badge.is-on { box-shadow: 0 3px 0 color-mix(in srgb, var(--c) 55%, #000), inset 0 1px 0 rgb(255 255 255 / .5); }

    .ds-sh__grid .ds-sh__tile:active { transform: translateY(5px) scale(.97); box-shadow: 0 1px 0 rgb(14 36 51 / .12); filter: brightness(.96); }
    @media (hover: hover) {
        .ds-sh__grid .ds-sh__tile:hover { transform: perspective(600px) translateY(-6px) rotateX(5deg); filter: brightness(1.04); }
        .ds-sh__grid .ds-sh__tile:hover .ds-sh__chip { transform: translateY(-4px) rotate(-6deg) scale(1.06); }
        .ds-sh__grid .ds-sh__tile:active { transform: translateY(5px) scale(.97); }
    }
    @keyframes ds-tile-in { from { opacity: 0; transform: translateY(8px); } }
    @media (prefers-reduced-motion: reduce) {
        .ds-sh__grid .ds-sh__tile, .ds-sh__grid .ds-sh__chip { animation: none; transition: none; }
        .ds-sh__grid .ds-sh__tile:hover, .ds-sh__grid .ds-sh__tile:active, .ds-sh__grid .ds-sh__tile:hover .ds-sh__chip { transform: none; }
    }
</style>
