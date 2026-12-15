<?php

use App\Models\Boxes\BoxEvent;
use App\Models\BoxPhoto;
use App\Models\Logistichub;
use App\Models\Tripinvoice;
use App\Models\User;
use App\Support\Photos\PhotoRights;
use Database\Seeders\DemoSeeder;
use Filament\Facades\Filament;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Illuminate\Http\UploadedFile;
use Illuminate\Support\Facades\Storage;
use Livewire\Livewire;

uses(RefreshDatabase::class);

/** Part 95 (board 131): Delivery step in Add photo (photo only); partner hub adds and deletes its own. */
beforeEach(function () {
    $this->seed(DemoSeeder::class);
    Storage::fake('box');
    $this->row = Tripinvoice::whereNotNull('deliverylog_id')->with('invdata')->firstOrFail();
    $this->row->forceFill(['is_delivered' => false])->saveQuietly();
    $this->box = $this->row->invdata;
    $this->admin = User::where('email', 'admin@example.com')->firstOrFail()->assignRole('super_admin');
    $this->hubUser = User::where('email', 'company@example.com')->firstOrFail();
    $this->hub = Logistichub::findOrFail($this->hubUser->logistichub_id);
});

it('adds a Delivery photo without changing the status', function () {
    Filament::setCurrentPanel(Filament::getPanel('admin'));
    $this->actingAs($this->admin);

    Livewire::test(\App\Filament\Pages\BoxPhotos::class)
        ->callAction('addPhoto', data: ['invoice' => $this->box->invoice, 'step' => 'delivery', 'condition' => 'good',
            'photos' => [UploadedFile::fake()->image('d.jpg', 640, 480)], 'note' => 'Messenger'])
        ->assertHasNoActionErrors();

    $p = BoxPhoto::where('invoice_id', $this->box->id)->sole();
    expect($p->step)->toBe('delivery')->and((int) $p->deliverylog_id)->toBe((int) $this->row->deliverylog_id)
        ->and((bool) $this->row->fresh()->is_delivered)->toBeFalse(); // photo only
    expect(BoxPhoto::SHORT['delivery'])->toBe('Delivery')
        ->and(PhotoRights::deliveryStatus($this->box)['done'])->toBeFalse();
});

it('says Delivery is only for boxes on a delivery trip', function () {
    Filament::setCurrentPanel(Filament::getPanel('admin'));
    $this->actingAs($this->admin);
    Tripinvoice::where('invoice_id', $this->box->id)->delete();

    Livewire::test(\App\Filament\Pages\BoxPhotos::class)
        ->callAction('addPhoto', data: ['invoice' => $this->box->invoice, 'step' => 'delivery', 'condition' => 'good',
            'photos' => [UploadedFile::fake()->image('d.jpg', 640, 480)]]);
    expect(BoxPhoto::count())->toBe(0);
});

it('gives a partner hub only its steps and its own boxes', function () {
    Filament::setCurrentPanel(Filament::getPanel('company'));
    expect(array_keys(PhotoRights::steps($this->hubUser)))->toEqualCanonicalizing(PhotoRights::HUB_STEPS)
        ->and(array_keys(PhotoRights::steps($this->admin)))->toContain('unload', 'delivery');

    expect(PhotoRights::ownsBox($this->hubUser, $this->box))->toBeFalse();
    $this->row->forceFill(['logistichub_id' => $this->hub->id])->saveQuietly();
    expect(PhotoRights::ownsBox($this->hubUser, $this->box))->toBeTrue();

    Filament::setCurrentPanel(Filament::getPanel('company'));
    $this->actingAs($this->hubUser);
    Livewire::test(\App\Filament\Company\Pages\BoxPhotos::class)
        ->callAction('addPhoto', data: ['invoice' => $this->box->invoice, 'step' => 'hub_receive', 'condition' => 'good',
            'photos' => [UploadedFile::fake()->image('h.jpg', 640, 480)]])
        ->assertHasNoActionErrors();
    $p = BoxPhoto::where('invoice_id', $this->box->id)->sole();
    expect((int) $p->logistichub_id)->toBe($this->hub->id)->and($p->step)->toBe('hub_receive');
});

it('lets a partner hub delete only what their hub uploaded', function () {
    $this->row->forceFill(['logistichub_id' => $this->hub->id])->saveQuietly();
    $mine = BoxPhoto::create(['invoice_id' => $this->box->id, 'invoice' => $this->box->invoice, 'step' => 'hub_receive', 'path' => 'x/a.jpg',
        'user_id' => $this->hubUser->id, 'logistichub_id' => $this->hub->id, 'taken_at' => now()]);
    $main = BoxPhoto::create(['invoice_id' => $this->box->id, 'invoice' => $this->box->invoice, 'step' => 'unload', 'path' => 'x/b.jpg',
        'user_id' => $this->admin->id, 'taken_at' => now()]);

    Filament::setCurrentPanel(Filament::getPanel('company'));
    expect(PhotoRights::canDelete($this->hubUser, $mine))->toBeTrue()
        ->and(PhotoRights::canDelete($this->hubUser, $main))->toBeFalse();
    Filament::setCurrentPanel(Filament::getPanel('admin'));
    expect(PhotoRights::canDelete($this->admin, $main))->toBeTrue();

    Filament::setCurrentPanel(Filament::getPanel('company'));
    $this->actingAs($this->hubUser);
    Livewire::test(\App\Filament\Company\Pages\BoxPhotos::class)
        ->callAction('delete', arguments: ['key' => 'p:'.$main->id])
        ->callAction('delete', arguments: ['key' => 'p:'.$mine->id]);

    expect(BoxPhoto::find($mine->id))->toBeNull()->and(BoxPhoto::find($main->id))->not->toBeNull();
    expect(BoxEvent::where('title', 'like', 'Photo deleted%')->count())->toBe(1);
});

it('shows only the photos of the chosen place, not every photo of the box', function () {
    Filament::setCurrentPanel(Filament::getPanel('admin'));
    $this->actingAs($this->admin);
    foreach (['unload', 'load', 'load'] as $i => $step) {
        Storage::disk('box')->put("x/$i.jpg", 'jpg');
        BoxPhoto::create(['invoice_id' => $this->box->id, 'invoice' => $this->box->invoice, 'step' => $step, 'path' => "x/$i.jpg",
            'user_id' => $this->admin->id, 'taken_at' => now()]);
    }

    $page = Livewire::test(\App\Filament\Pages\BoxPhotos::class)->set('q', $this->box->invoice);
    expect($page->viewData('boxes')->first()['items'])->toHaveCount(3);

    $page->set('place', 'unload');
    expect($page->viewData('boxes')->first()['items']->pluck('step')->unique()->all())->toBe(['unload'])
        ->and($page->viewData('photoCount'))->toBe(1);

    $page->set('place', 'return');
    expect($page->viewData('boxes'))->toBeEmpty();
});
