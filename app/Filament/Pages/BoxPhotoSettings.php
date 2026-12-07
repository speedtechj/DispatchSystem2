<?php

namespace App\Filament\Pages;

use App\Models\BoxPhoto;
use App\Models\PhotoSetting;
use BackedEnum;
use Filament\Notifications\Notification;
use Filament\Pages\Page;
use Filament\Support\Icons\Heroicon;
use Illuminate\Support\Facades\Auth;
use UnitEnum;

/** Admin → Settings → Box photos: where staff can add photos, batch reminder, how long to keep them. */
class BoxPhotoSettings extends Page
{
    protected string $view = 'filament.pages.box-photo-settings';

    protected static string|UnitEnum|null $navigationGroup = 'Settings';

    protected static string|BackedEnum|null $navigationIcon = Heroicon::OutlinedCamera;

    protected static ?string $navigationLabel = 'Box photos';

    protected static ?string $title = 'Box photos';

    protected static ?string $slug = 'box-photo-settings';

    /** @var array<string, bool> */
    public array $places = [];

    /** Part 61: step => a photo is needed for every box. */
    public array $required = [];

    public int $batchEvery = 0;

    public int $keepMonths = 6;

    /** Board 68: Scan app · the photo is used by itself after … seconds (0 = wait for Use photo). */
    public int $autoUse = 3;

    public static function canAccess(): bool
    {
        return (bool) Auth::user()?->hasRole('super_admin');
    }

    public function getSubheading(): ?string
    {
        return 'Photos are optional, unless you tick Required for a step. Photos upload in the back, so scanning never waits for the upload.';
    }

    public function mount(): void
    {
        $s = PhotoSetting::current();
        foreach (array_keys(BoxPhoto::STEPS) as $step) {
            $this->places[$step] = $s->allows($step);
            $this->required[$step] = $s->requires($step);
        }
        $this->batchEvery = $s->batch_every;
        $this->keepMonths = $s->keep_months;
        $this->autoUse = (int) \App\Models\AppSetting::get('photos.auto_use', 3);
    }

    public function save(): void
    {
        $this->validate(['batchEvery' => 'required|integer|min:0|max:500', 'keepMonths' => 'required|integer|min:0|max:120', 'autoUse' => 'required|integer|min:0|max:10']);

        PhotoSetting::current()->update([
            'places' => array_map('boolval', array_intersect_key($this->places, BoxPhoto::STEPS)),
        ] + (\Illuminate\Support\Facades\Schema::hasColumn('photo_settings', 'required') ? [
            'required' => array_map('boolval', array_intersect_key($this->required, BoxPhoto::STEPS)),
        ] : []) + [
            'batch_every' => $this->batchEvery,
            'keep_months' => $this->keepMonths,
        ]);

        \App\Models\AppSetting::put('photos.auto_use', $this->autoUse);

        Notification::make()->title('Box photo settings saved')->success()->send();
    }

    protected function getViewData(): array
    {
        return [
            'steps' => BoxPhoto::STEPS,
            'count' => BoxPhoto::count(),
            'bytes' => (int) BoxPhoto::sum('size'),
            'byStep' => BoxPhoto::selectRaw('step, count(*) as n')->groupBy('step')->pluck('n', 'step'),
        ];
    }
}
