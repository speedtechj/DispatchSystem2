#!/usr/bin/env bash
#
# Dispatch System — Part 94b: test fix
# Only the files changed in this step; the rest of your project is left as it is.
#
#   cd /var/www/vhosts/icargoxpress.net/wmsv2.icargoxpress.net   (or your project folder)
#   bash part94b-test-fix.sh

set -euo pipefail
[ -f artisan ] || { echo "Run this from inside your DispatchSystem project folder (the one with 'artisan')."; exit 1; }

STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP="../DispatchSystem-backup-$STAMP.tar.gz"
echo "▶ Backing up the project to $BACKUP"
tar -czf "$BACKUP" --exclude=vendor --exclude=node_modules --exclude=storage/logs .

echo "▶ Writing 1 files"

# ---------------------------------------------------------------- tests/Feature/AsLoadedPart94Test.php
mkdir -p 'tests/Feature'
cat > 'tests/Feature/AsLoadedPart94Test.php' <<'DISPATCH_FILE_END_0'
<?php

use App\Filament\Resources\Deliverylogs\Pages\EditDeliverylog;
use App\Filament\Resources\Deliverylogs\RelationManagers\TripinvoicesRelationManager;
use App\Http\Controllers\TripPrintController;
use App\Models\Deliverylog;
use App\Models\Invoice;
use App\Models\Tripinvoice;
use App\Models\User;
use App\Support\Trips\AsLoaded;
use Database\Seeders\DemoSeeder;
use Filament\Facades\Filament;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Livewire\Livewire;

uses(RefreshDatabase::class);

/** Part 94 (board 130): boxes in the order they were loaded; print door first in parts. */
beforeEach(function () {
    $this->seed(DemoSeeder::class);
    Filament::setCurrentPanel(Filament::getPanel('admin'));
    $this->admin = User::where('email', 'admin@example.com')->firstOrFail();
    $this->actingAs($this->admin);
    $this->trip = Deliverylog::whereHas('tripinvoices', null, '>=', 3)->firstOrFail();
    $this->boxes = Tripinvoice::where('deliverylog_id', $this->trip->id)->orderBy('id')->get();
    Tripinvoice::where('deliverylog_id', $this->trip->id)->update(['loaded_at' => null, 'deliveryloghub_id' => null]);
    // loaded: box 0 first (deep inside), box 1, then box 2 last (at the door); the rest not scanned
    foreach ([0 => 30, 1 => 20, 2 => 10] as $i => $ago) {
        $this->boxes[$i]->forceFill(['loaded_at' => now()->subMinutes($ago)])->saveQuietly();
    }
    // different receivers, so "together" does not move them
    foreach ($this->boxes as $i => $b) {
        Invoice::whereKey($b->invoice_id)->update(['receiver_name' => 'RECEIVER '.$i]);
    }
});

it('puts the last loaded box first (door), the not scanned at the end', function () {
    $door = AsLoaded::rows($this->trip, 'door', false)->pluck('id')->all();
    expect(array_slice($door, 0, 3))->toBe([$this->boxes[2]->id, $this->boxes[1]->id, $this->boxes[0]->id]);

    $front = AsLoaded::rows($this->trip, 'front', false)->pluck('id')->all();
    expect(array_slice($front, 0, 3))->toBe([$this->boxes[0]->id, $this->boxes[1]->id, $this->boxes[2]->id]);

    expect(AsLoaded::label($this->trip, $this->boxes[2]->id))->toBe('#1 · at the door')
        ->and(AsLoaded::label($this->trip, $this->boxes[0]->id))->toBe('#3 · front')
        ->and(AsLoaded::label($this->trip, $this->boxes[3]->id ?? 0))->toBeNull();
});

it('keeps the same receiver together', function () {
    // box 0 (front) belongs to the receiver of box 2 (door): it moves up next to it
    Invoice::whereKey($this->boxes[0]->invoice_id)->update(['receiver_name' => 'RECEIVER 2']);
    $ids = AsLoaded::rows($this->trip, 'door', true)->pluck('id')->all();
    expect(array_slice($ids, 0, 3))->toBe([$this->boxes[2]->id, $this->boxes[0]->id, $this->boxes[1]->id]);
});

it('cuts the print into parts of the print limit, without splitting a receiver', function () {
    $n = AsLoaded::rows($this->trip, 'door', false)->unique('invoice_id')->count();
    $parts = AsLoaded::parts($this->trip, 'door', true, 2);
    expect(count($parts))->toBe((int) ceil($n / 2))
        ->and(array_sum(array_map('count', $parts)))->toBe($n)
        ->and($parts[0][0]['id'])->toBe($this->boxes[2]->id);

    Invoice::whereKey([$this->boxes[1]->invoice_id, $this->boxes[0]->invoice_id])->update(['receiver_name' => 'SAME']);
    $parts = AsLoaded::parts($this->trip, 'door', true, 2);
    expect(collect($parts[0])->pluck('receiver')->all())->toBe(['RECEIVER 2']) // SAME (2 boxes) goes whole to part 2
        ->and(collect($parts[1])->pluck('receiver')->all())->toBe(['SAME', 'SAME']);

    expect(count(AsLoaded::parts($this->trip, 'door', true, 50)))->toBe(1);
});

it('stamps a small line above the receipt only', function () {
    $html = TripPrintController::stamp('<html><body class="x"><p>Receipt</p></body></html>', '1 of 37 · door');
    expect($html)->toContain('<body class="x"><div')->toContain('1 of 37 · door')->toContain('<p>Receipt</p>');
});

it('opens the print page and the loading list as loaded', function () {
    // a PDF, or the clear "Can't make the PDF" page when this machine has no PDF program
    $status = $this->get(route('trip.print-receipts', ['trip' => $this->trip->id, 'order' => 'door', 'part' => 1]))->status();
    expect($status)->not->toBe(404)->not->toBe(500);
    $this->get(route('trip.print-receipts', ['trip' => $this->trip->id, 'order' => 'door', 'part' => 99]))->assertNotFound();

    $this->get(route('trip.loading-list.as-loaded', $this->trip))->assertOk()
        ->assertSee('Loading list · as loaded')->assertSee('not scanned at Load');
});

it('adds Order, Load order and Print to Boxes on this trip', function () {
    Livewire::test(TripinvoicesRelationManager::class, ['ownerRecord' => $this->trip, 'pageClass' => EditDeliverylog::class])
        ->assertSee('Order: Planned stops')->assertSee('Print invoices · door first')
        ->call('setLoadOrder', 'door')
        ->assertSet('loadOrder', 'door')
        ->loadTable()
        ->assertSee('#1 · at the door')
        ->assertCanSeeTableRecords([$this->boxes[2], $this->boxes[1], $this->boxes[0]], inOrder: true)
        ->mountTableAction('printAsLoaded')
        ->assertTableActionMounted('printAsLoaded');

    // the window's content (a modal is not in the table's HTML): parts, limit, Door first
    $html = view('filament.trips.print-as-loaded', \App\Filament\Tables\TripLoadOrder::printData($this->trip, 'door'))->render();
    expect($html)->toContain('per print')->toContain('Door first')->toContain('trip-print/'.$this->trip->id);
});
DISPATCH_FILE_END_0

echo "▶ Clearing caches"
php artisan optimize:clear
php artisan queue:restart >/dev/null 2>&1 || true   # the worker picks up the new code

echo "▶ Running the tests"
php artisan test --filter="AsLoadedPart94" || echo "Some tests failed — send the red text for help."

echo
echo "✓ Done. Backup: $BACKUP"
