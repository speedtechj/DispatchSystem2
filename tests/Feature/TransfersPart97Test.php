<?php

use App\Filament\Warehouse\Resources\Whdeliverylogs\Pages\EditWhdeliverylog;
use App\Filament\Warehouse\Resources\Whdeliverylogs\Pages\ListWhdeliverylogs;
use App\Filament\Warehouse\Resources\Whdeliverylogs\RelationManagers\WhtripinvoicesRelationManager;
use App\Models\Boxes\BoxEvent;
use App\Models\Invoice;
use App\Models\User;
use App\Models\Whdeliverylog;
use App\Models\Whtripinvoice;
use App\Support\Transfers\TransferPrint;
use App\Support\Transfers\Transfers;
use Database\Seeders\DemoSeeder;
use Filament\Facades\Filament;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Livewire\Livewire;

uses(RefreshDatabase::class);

/** Part 97 (boards 132b–d): Warehouse transfers board, panel, print in parts, edit page. */
beforeEach(function () {
    $this->seed(DemoSeeder::class);
    Filament::setCurrentPanel(Filament::getPanel('warehouse'));
    $this->user = User::where('email', 'warehouse@example.com')->firstOrFail();
    $this->actingAs($this->user);
    $this->trip = Whdeliverylog::firstOrFail();
    $this->trip->forceFill(['is_active' => true, 'user_whid' => $this->user->warehouse_id, 'delivery_date' => now()->addDay()])->saveQuietly();
    $this->rows = Whtripinvoice::where('whdeliverylog_id', $this->trip->id)->orderBy('id')->get();
    foreach ($this->rows as $i => $r) {
        Invoice::whereKey($r->invoice_id)->update(['receiver_city' => $i < 2 ? 'ALAMINOS' : 'BAMBAN']);
    }
    $this->stage = fn () => Transfers::stage(Transfers::find($this->trip->id));
});

it('moves through Loading → On the way → Receiving → Done, and is late after the delivery date', function () {
    $this->rows[0]->update(['is_loaded' => true, 'loaded_at' => now()]);
    expect(($this->stage)())->toBe('loading');

    Whtripinvoice::where('whdeliverylog_id', $this->trip->id)->update(['is_loaded' => true, 'loaded_at' => now()]);
    expect(($this->stage)())->toBe('loading'); // Part 128: every box loaded, the truck not left yet
    \App\Support\Transfers\TruckLeft::mark($this->trip, $this->user);
    expect(($this->stage)())->toBe('road');

    $this->rows[0]->update(['is_unloaded' => true, 'received_at' => now()]);
    expect(($this->stage)())->toBe('receiving')
        ->and(Transfers::isLate(Transfers::find($this->trip->id)))->toBeFalse();

    $this->trip->forceFill(['delivery_date' => now()->subDay(), 'left_at' => now()->subDays(3)])->saveQuietly(); // Part 128c: left in time
    $t = Transfers::find($this->trip->id);
    expect(Transfers::lateText($t))->toBe('1 day late')
        ->and(Transfers::attention($this->user->warehouse_id)->first()['title'])->toContain('1 day late')
        ->and(Transfers::summary($this->user->warehouse_id)['late'])->toBe(1);

    Whtripinvoice::where('whdeliverylog_id', $this->trip->id)->update(['is_unloaded' => true]);
    expect(($this->stage)())->toBe('done');
});

it('lists the boxes not received, and the office can mark one received or report it', function () {
    Whtripinvoice::where('whdeliverylog_id', $this->trip->id)->update(['is_loaded' => true, 'loaded_at' => now()]);
    $this->rows[0]->update(['is_unloaded' => true]);
    $missing = Transfers::missing(Transfers::find($this->trip->id));
    expect($missing->pluck('id')->all())->toBe([$this->rows[1]->id, $this->rows[2]->id]);

    Transfers::markReceived($this->rows[1]->fresh(), $this->user);
    expect($this->rows[1]->fresh()->is_unloaded)->toBeTrue()->and($this->rows[1]->fresh()->received_at)->not->toBeNull();

    Transfers::reportMissing($this->rows[2]->fresh(), $this->user);
    expect(BoxEvent::where('title', 'like', 'Reported missing%')->count())->toBe(1);
});

it('prints in parts by place, a place kept together', function () {
    $parts = TransferPrint::parts($this->trip, 'place', true, false, 2);
    expect(count($parts))->toBe(2)
        ->and(array_column($parts[0], 'place'))->toBe(['Alaminos', 'Alaminos'])
        ->and(array_column($parts[1], 'place'))->toBe(['Bamban'])
        ->and(TransferPrint::partText($parts[0], 1))->toBe('#1–2 · Alaminos (2)');

    $status = $this->get(route('transfer.print-receipts', ['trip' => $this->trip->id, 'order' => 'place', 'part' => 1]))->status();
    expect($status)->not->toBe(404)->not->toBe(500);
    $this->get(route('transfer.lists', ['ids' => $this->trip->id]))->assertOk()->assertSee('Transfer list · Trip '.$this->trip->trip_number)->assertSee('Alaminos');

    // Part 97e: the Print page in its own tab
    $this->get(route('transfer.print', ['trip' => $this->trip->id, 'order' => 'place']))->assertOk()
        ->assertSee('Part 1')->assertSee('Print again')->assertSee('Transfer list')->assertSee('Only not received'); // Part 1 was printed above

    $html = view('filament.transfers.print-window', TransferPrint::windowData(Transfers::find($this->trip->id)))->render();
    expect($html)->toContain('per print')->toContain('By place');
});

it('shows the list (board 132), opens the panel, and keeps the old table', function () {
    Whtripinvoice::where('whdeliverylog_id', $this->trip->id)->update(['is_loaded' => true, 'loaded_at' => now()]);
    $this->rows[0]->update(['is_unloaded' => true, 'received_at' => now()]);

    // Part 97c (board 132): strip, tabs, one row per trip; the panel; the old table under “Old table”
    Livewire::test(ListWhdeliverylogs::class)
        ->assertSee('Received today')->assertSee('All open')->assertSee('On the way')->assertSee('Trip '.$this->trip->trip_number)
        ->assertSee('3 received', false)->assertSee('2 missing')->assertSee('Alaminos')
        ->set('tab', 'loading')->assertDontSee('2 missing')
        ->set('tab', 'receiving')->assertSee('2 missing')
        ->call('openTrip', $this->trip->id)->assertSee('JOURNEY')->assertSee('2 boxes not received yet')
        ->call('markReceived', $this->rows[1]->id)
        ->set('show', 'table')->assertSee('Back to the new list');
    expect($this->rows[1]->fresh()->is_unloaded)->toBeTrue();
});

it('shows the trip on top of the edit page, the form folded, and Boxes on this trip with a Missing tab', function () {
    Livewire::test(EditWhdeliverylog::class, ['record' => $this->trip->getRouteKey()])
        ->assertSee('Trip '.$this->trip->trip_number.' →')->assertSee('✎ Edit details');

    Whtripinvoice::where('whdeliverylog_id', $this->trip->id)->update(['is_loaded' => true]);
    $this->rows[0]->update(['is_unloaded' => true]);
    Livewire::test(WhtripinvoicesRelationManager::class, ['ownerRecord' => $this->trip, 'pageClass' => EditWhdeliverylog::class])
        ->assertSee('Boxes on this trip')->assertSee('Missing')->assertSee('Print in parts')
        ->set('activeTab', 'missing')->assertCanSeeTableRecords([$this->rows[1], $this->rows[2]])->assertCanNotSeeTableRecords([$this->rows[0]]);
});

/** Part 103b: a new transfer trip with no boxes yet shows in All open and Loading (it showed only in the old table). */
it('shows a new trip with no boxes in All open and Loading', function () {
    $new = $this->trip->replicate();
    $new->forceFill(['trip_number' => 'T103B', 'is_active' => true, 'user_whid' => $this->user->warehouse_id])->save();
    $ids = fn (string $tab) => Transfers::listFor($this->user->warehouse_id, $tab)->pluck('id')->all();
    expect($ids('open'))->toContain($new->id)
        ->and($ids('loading'))->toContain($new->id)
        ->and($ids('done'))->not->toContain($new->id)
        ->and(Transfers::stage(Transfers::find($new->id)))->toBe('empty');
});

/** Part 103d: Lock, Unlock, Close and Open again from the panel open their modals and work. */
it('locks, closes and opens the trip again from the panel', function () {
    $id = $this->trip->id;
    Livewire::test(ListWhdeliverylogs::class)
        ->call('openTrip', $id)
        ->call('ask', 'lockTrip', $id)->assertSet('open', null)->assertActionMounted('lockTrip') // Part 103e: panel closed under the modal
        ->callMountedAction()->assertSet('open', $id); // and back after
    expect((bool) $this->trip->fresh()->is_lock)->toBeTrue();

    Livewire::test(ListWhdeliverylogs::class)
        ->call('openTrip', $id)->call('ask', 'closeTrip', $id)
        ->call('unmountAction')->assertSet('open', $id); // cancelled: the panel comes back
    expect((bool) $this->trip->fresh()->is_active)->toBeTrue();

    Livewire::test(ListWhdeliverylogs::class)
        ->callAction('lockTrip', arguments: ['trip' => $id]);
    expect((bool) $this->trip->fresh()->is_lock)->toBeFalse();

    Livewire::test(ListWhdeliverylogs::class)
        ->callAction('closeTrip', data: ['why' => 'Done by hand'], arguments: ['trip' => $id])->assertHasNoActionErrors();
    expect((bool) $this->trip->fresh()->is_active)->toBeFalse();

    Livewire::test(ListWhdeliverylogs::class)
        ->callAction('reopenTrip', arguments: ['trip' => $id]);
    expect((bool) $this->trip->fresh()->is_active)->toBeTrue();
});

/** Part 103f: the panel asks inside itself (no modal) and closes with why. */
it('closes the trip from the panel question, why required', function () {
    $id = $this->trip->id;
    Livewire::test(ListWhdeliverylogs::class)->call('openTrip', $id)
        ->assertSee('Close trip '.$this->trip->trip_number.'?')->assertSee('Yes, lock')
        ->call('closeTripWhy', $id, '  ');
    expect((bool) $this->trip->fresh()->is_active)->toBeTrue();
    Livewire::test(ListWhdeliverylogs::class)->call('closeTripWhy', $id, 'Done by hand')->call('toggleLock', $id);
    expect((bool) $this->trip->fresh()->is_active)->toBeFalse()->and((bool) $this->trip->fresh()->is_lock)->toBeTrue();
});


/** Part 114c: an empty warehouse trip can be deleted from the panel; one with boxes cannot. */
it('deletes an empty warehouse trip and keeps one with boxes', function () {
    expect(\App\Support\Trips\TripDelete::whBlocker($this->trip))->toBe('Has boxes');
    $empty = $this->trip->replicate();
    $empty->forceFill(['trip_number' => 'WT-114', 'is_lock' => false])->saveQuietly();
    expect(\App\Support\Trips\TripDelete::whBlocker($empty))->toBeNull();
    Livewire::test(ListWhdeliverylogs::class)->call('openTrip', $empty->id)->assertSee('Delete trip')->call('deleteEmpty', $empty->id)
        ->call('deleteEmpty', $this->trip->id);
    expect(Whdeliverylog::find($empty->id))->toBeNull()->and(Whdeliverylog::find($this->trip->id))->not->toBeNull();
});
