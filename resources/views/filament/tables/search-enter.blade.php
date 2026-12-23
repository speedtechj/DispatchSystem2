{{-- Part 131: table searches that wait for the person (search on blur) search on Enter: the value is sent to the
     table straight away (Livewire 4 did not search on blur alone, Part 80), and the cursor stays in the box. --}}
<script>
    (() => {
        if (window.dsSearchEnterCells) return;
        window.dsSearchEnterCells = true;
        document.addEventListener('keydown', (e) => {
            const el = e.target;
            if (e.key !== 'Enter' || ! (el instanceof HTMLInputElement)) return;
            if (! el.closest('.fi-ta-search-field, .fi-ta-individual-search-cell')) return;
            const model = [...el.attributes].find((a) => a.name.startsWith('wire:model') && a.name.includes('.blur'));
            const root = el.closest('[wire\\:id]');
            if (! model || ! root || ! window.Livewire) return;
            e.preventDefault();
            e.stopImmediatePropagation();
            try { window.Livewire.find(root.getAttribute('wire:id')).set(model.value, el.value); } catch (x) {}
        }, true);
    })();
</script>
