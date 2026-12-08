{{-- Part 62: 🔊 / 🔇 for this phone only --}}
<button type="button" class="ds-vm" x-data="{ m: window.dsVoice ? window.dsVoice.muted() : false }" x-on:ds-voice-mute.window="m = $event.detail.muted"
        x-on:click="window.dsVoice && window.dsVoice.setMuted(! m); m = ! m" x-bind:aria-label="m ? 'Voice off on this phone · tap to turn on' : 'Voice on · tap to mute this phone'" x-bind:class="{ 'is-off': m }">
    <span x-text="m ? '🔇' : '🔊'">🔊</span>
</button>
