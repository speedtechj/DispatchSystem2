#!/usr/bin/env bash
#
# Dispatch System — Part 99: delete driver photos in Box photos
# Only the files changed in this step; the rest of your project is left as it is.
#
#   cd /var/www/vhosts/icargoxpress.net/wmsv2.icargoxpress.net   (or your project folder)
#   bash part99-delete-driver-photos.sh

set -euo pipefail
[ -f artisan ] || { echo "Run this from inside your DispatchSystem project folder (the one with 'artisan')."; exit 1; }

STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP="../DispatchSystem-backup-$STAMP.tar.gz"
echo "▶ Backing up the project to $BACKUP"
tar -czf "$BACKUP" --exclude=vendor --exclude=node_modules --exclude=storage/logs .

echo "▶ Writing 4 files"

# ---------------------------------------------------------------- app/Filament/Shared/BoxPhotosPage.php
mkdir -p 'app/Filament/Shared'
cat > 'app/Filament/Shared/BoxPhotosPage.php' <<'DISPATCH_FILE_END_0'
<?php

namespace App\Filament\Shared;

use App\Mail\BoxPhotosMail;
use App\Models\BoxPhoto;
use App\Models\BoxPhotoEmail;
use App\Models\Consolidator;
use App\Models\Invoice;
use App\Support\Photos\BoxAlbum;
use BackedEnum;
use Filament\Actions\Action;
use App\Support\Ai\Ai;
use App\Support\Ai\AiUnavailable;
use App\Support\Ai\BoxEmailWriter;
use App\Support\Ai\EmailLanguages;
use Filament\Forms\Components\CheckboxList;
use Filament\Forms\Components\TagsInput;
use Filament\Forms\Components\Toggle;
use Filament\Forms\Components\ToggleButtons;
use Filament\Schemas\Components\Utilities\Get;
use Filament\Schemas\Components\Utilities\Set;
use Filament\Forms\Components\Textarea;
use Filament\Forms\Components\TextInput;
use Filament\Notifications\Notification;
use Filament\Pages\Page;
use Filament\Support\Icons\Heroicon;
use Illuminate\Support\Collection;
use Illuminate\Support\Facades\Auth;
use Illuminate\Support\Facades\Mail;
use Illuminate\Support\Facades\Storage;
use Livewire\Attributes\Url;
use Symfony\Component\HttpFoundation\Response;
use Throwable;
use ZipArchive;

/**
 * Every photo of a box, from container to doorstep: scan photos plus the driver's
 * delivered and not-delivered photos. Nothing is shown until you search.
 */
abstract class BoxPhotosPage extends Page
{
    protected string $view = 'filament.shared.box-photos';

    protected static string|BackedEnum|null $navigationIcon = Heroicon::OutlinedPhoto;

    protected static ?string $navigationLabel = 'Box Photos';

    protected static ?string $title = 'Box Photos';

    protected static ?string $slug = 'box-photos';

    /** Biggest email we try to send (attachments). */
    public const MAX_EMAIL_BYTES = 20 * 1024 * 1024;

    public const PLACES = [
        'unload' => 'Unload', 'wh_load' => 'WH transfer load', 'wh_unload' => 'WH transfer unload',
        'load' => 'Load', 'hub_load' => 'Hub load', 'return' => 'Return',
        'not_delivered' => 'Not delivered', 'delivered' => 'Delivered',
    ];

    #[Url]
    public string $q = '';

    #[Url]
    public string $place = '';

    #[Url]
    public string $cond = '';

    /** Board 71: 'box' = a card for each box, 'all' = one gallery of all photos by day. */
    #[Url]
    public string $arrange = 'box';

    /** @var list<string> keys like p:12, d:5:0, a:3:1 */
    public array $selected = [];

    public function getHeading(): string
    {
        return '';
    }

    protected function album(): BoxAlbum
    {
        return new BoxAlbum(Auth::user());
    }

    public function updatedQ(): void
    {
        $q = trim($this->q);
        if (mb_strlen($q) >= 3) {
            $recent = collect(session('box-photos.recent', []))->reject(fn ($r) => $r === $q)->prepend($q)->take(5)->values()->all();
            session(['box-photos.recent' => $recent]);
        }
    }

    /** Part 45: the search runs on Enter, the 🔍 button, a scan or a Recent chip, never on every key. */
    public function searchFor(string $q): void
    {
        $this->q = mb_substr(trim($q), 0, 60);
        $this->selected = [];
        $this->updatedQ();
    }

    public function clearSearch(): void
    {
        $this->reset('q', 'place', 'cond', 'selected');
    }

    public function clearSelection(): void
    {
        $this->selected = [];
    }

    protected function selectedItems(): Collection
    {
        return $this->selected === [] ? collect() : $this->album()->resolve($this->selected);
    }

    /** One photo downloads as is; several come as one ZIP file. */
    public function downloadSelected(array $keys = []): ?Response
    {
        $items = $keys ? $this->album()->resolve(array_map('strval', $keys)) : $this->selectedItems();
        if ($items->isEmpty()) {
            Notification::make()->title('Select photos first')->warning()->send();

            return null;
        }
        if ($items->count() === 1) {
            return Storage::disk($items[0]['disk'])->download($items[0]['path'], $items[0]['name']);
        }

        $tmp = tempnam(sys_get_temp_dir(), 'photos');
        $zip = new ZipArchive;
        $zip->open($tmp, ZipArchive::OVERWRITE);
        foreach ($items as $i) {
            // Part 46: read through the disk, so photos in the bucket (R2) are in the ZIP too
            $bytes = rescue(fn () => Storage::disk($i['disk'])->get($i['path']), null, false);
            if ($bytes !== null) {
                $zip->addFromString($i['name'], $bytes);
            }
        }
        $zip->close();

        $name = 'box-photos-'.($this->q !== '' ? str($this->q)->slug().'-' : '').now()->format('Ymd-His').'.zip';

        return response()->download($tmp, $name, ['Content-Type' => 'application/zip'])->deleteFileAfterSend();
    }

    /** Consolidator of the photos' boxes: from the box, else from its container. */
    protected function consolidatorFor(Collection $items): ?Consolidator
    {
        $boxes = Invoice::with('consolidator', 'container.consolidator')->whereIn('invoice', $items->pluck('invoice')->filter()->unique())->get();

        return $boxes->map(fn (Invoice $b) => $b->consolidator ?? $b->container?->consolidator)->filter()->first();
    }

    /** Part 45 (board 73): photos of one box (✉ on the box or in the viewer), else the selected ones. */
    protected function emailItems(array $arguments = []): Collection
    {
        $keys = array_values(array_filter(array_map('strval', (array) ($arguments['keys'] ?? []))));

        return $keys ? $this->album()->resolve($keys) : $this->selectedItems();
    }

    protected function plainMessage(Collection $items): string
    {
        $boxes = $items->pluck('invoice')->filter()->unique();
        $bad = $items->whereIn('condition', ['damaged', 'wet', 'open'])->pluck('invoice')->unique()->filter();

        return "Hello,\n\nAttached are the photos of ".($boxes->count() === 1 ? 'box '.$boxes->first() : $boxes->count().' boxes')
            .'. Each file name starts with the invoice number.'
            .($bad->isNotEmpty() ? "\nPlease check: ".$bad->join(', ').'.' : '')."\n\nThank you.";
    }

    public function emailAction(): Action
    {
        return Action::make('email')
            ->label('Email to consolidator')
            ->icon(Heroicon::OutlinedEnvelope)
            ->modalHeading(function (array $arguments) {
                $boxes = $this->emailItems($arguments)->pluck('invoice')->filter()->unique();

                return 'Email photos'.($boxes->count() === 1 ? ' · '.$boxes->first() : ' · '.$boxes->count().' boxes');
            })
            ->modalSubmitActionLabel('Send email')
            ->modalWidth('3xl')
            ->fillForm(function (array $arguments) {
                $items = $this->emailItems($arguments);
                $con = $this->consolidatorFor($items);
                $boxes = $items->pluck('invoice')->filter()->unique();

                return [
                    'to' => array_values(array_filter([$con?->email])),
                    'lang' => EmailLanguages::for($con?->id),
                    'english' => false,
                    'subject' => 'Photos · '.$boxes->take(3)->join(', ').($boxes->count() > 3 ? ' +'.($boxes->count() - 3) : '').' · '.$items->count().' '.str('photo')->plural($items->count()),
                    'message' => $this->plainMessage($items),
                    'keys' => $items->pluck('key')->all(),
                ];
            })
            ->schema(fn (array $arguments) => [
                TagsInput::make('to')->label('To')->placeholder('Add an email and press Enter')
                    ->helperText("Filled from the consolidator's email. You can add more.")
                    ->nestedRecursiveRules(['email'])->required(),
                ToggleButtons::make('lang')->label('Language of the email')->options(EmailLanguages::options())->inline()->live()
                    ->helperText(fn (Get $get) => in_array($get('lang'), EmailLanguages::CHECK, true)
                        ? 'The AI writes this language less surely: read it before sending, or tick Add English below.'
                        : 'Remembered for this consolidator.'),
                Toggle::make('english')->label('Add English below')->inline(),
                TextInput::make('subject')->required()->maxLength(200),
                Textarea::make('message')->rows(10)
                    ->hintAction(Action::make('aiWrite')->label('✨ Write with AI')->color('info')
                        ->visible(fn () => Ai::switchedOn('issues'))
                        ->action(function (Get $get, Set $set) use ($arguments) {
                            $items = $this->emailItems($arguments)->whereIn('key', (array) $get('keys'))->values();
                            if ($items->isEmpty()) {
                                $items = $this->emailItems($arguments);
                            }
                            try {
                                $d = BoxEmailWriter::draft($items, (string) $get('lang'), (bool) $get('english'));
                            } catch (AiUnavailable $e) {
                                Notification::make()->title('The AI helper is not available')->body($e->getMessage())->warning()->send();

                                return;
                            }
                            if ($d['body'] !== '') {
                                $set('message', $d['body']);
                            }
                            if ($d['subject'] !== '') {
                                $set('subject', $d['subject']);
                            }
                        })),
                CheckboxList::make('keys')->label('Photos to attach')->allowHtml()->columns(4)->bulkToggleable()
                    ->options(fn () => $this->emailItems($arguments)->mapWithKeys(fn ($i) => [$i['key'] => '<span style="display:flex;gap:.5rem;align-items:center">'
                        .'<img src="'.e($i['url']).'" alt="" style="width:3.4rem;height:2.6rem;object-fit:cover;border-radius:.4rem">'
                        .'<span style="font-size:.75rem;line-height:1.2"><b>'.e($i['invoice']).'</b><br>'.e($i['label']).' · '.max(1, (int) round($i['size'] / 1024)).' KB</span></span>'])->all())
                    ->required(),
            ])
            ->action(function (array $data, array $arguments): void {
                $items = $this->emailItems($arguments)->whereIn('key', (array) ($data['keys'] ?? []))->values();
                if ($items->isEmpty()) {
                    Notification::make()->title('Select photos first')->warning()->send();

                    return;
                }
                $bytes = $items->sum('size');
                if ($bytes > self::MAX_EMAIL_BYTES) {
                    Notification::make()->title('Too many photos for one email')
                        ->body('About '.round($bytes / 1048576, 1).' MB selected. Keep it under 20 MB, or send in two emails.')->danger()->send();

                    return;
                }
                $con = $this->consolidatorFor($items);
                EmailLanguages::remember($con?->id, (string) ($data['lang'] ?? 'en'));

                $log = BoxPhotoEmail::create([
                    'user_id' => Auth::id(),
                    'consolidator_id' => $con?->id,
                    'recipients' => array_values($data['to']),
                    'subject' => $data['subject'],
                    'message' => $data['message'] ?? null,
                    'photo_ids' => $items->pluck('key')->all(),
                ]);

                try {
                    Mail::to($data['to'])->send(new BoxPhotosMail($data['subject'], $data['message'] ?? null, $items, Auth::user()?->full_name));
                } catch (Throwable $e) {
                    report($e);
                    $log->update(['status' => 'failed', 'error' => mb_substr($e->getMessage(), 0, 1000)]);
                    Notification::make()->title('The email was not sent')->body('Check the MAIL_ settings in .env. '.mb_substr($e->getMessage(), 0, 160))->danger()->persistent()->send();

                    return;
                }

                $this->selected = [];
                Notification::make()->title('Email sent to '.implode(', ', $data['to']))->body($items->count().' photos attached.')->success()->send();
            });
    }

    /**
     * Part 78 (board 117): ＋ Add photo from the office (the phone hung, or taken with another camera).
     * Part 95 (board 131): + Delivery (photo only, the status does not change); Partner hub may add to its
     * own boxes with the hub's steps, and delete what their hub uploaded.
     */
    public function addPhotoAction(): Action
    {
        return Action::make('addPhoto')->label('＋ Add photo')->color('warning')
            ->modalHeading('Add photos to a box')->modalSubmitActionLabel('Save photos')->modalWidth('xl')
            ->fillForm(fn () => ['invoice' => trim($this->q), 'step' => \App\Support\Photos\PhotoRights::hub(Auth::user()) ? 'hub_receive' : 'unload', 'condition' => 'good'])
            ->schema([
                TextInput::make('invoice')->label('Invoice')->required()->maxLength(40)->live(onBlur: true),
                \Filament\Forms\Components\Select::make('step')->label('Step')->options(fn () => \App\Support\Photos\PhotoRights::steps(Auth::user()))->required()->native(false)->live()
                    ->helperText(fn () => \App\Support\Photos\PhotoRights::hub(Auth::user()) ? 'Only the steps of a partner hub. Unload, Load and WH transfer are the main hub’s.' : null),
                \Filament\Schemas\Components\Text::make(fn (Get $get) => \App\Support\Photos\PhotoRights::deliveryStatus(static::findBox((string) $get('invoice')))['text'] ?? 'This box is not on a delivery trip: Delivery photos are only for boxes on a trip.')
                    ->color(fn (Get $get) => match (\App\Support\Photos\PhotoRights::deliveryStatus(static::findBox((string) $get('invoice')))['done'] ?? null) { true => 'success', false => 'warning', default => 'danger' })
                    ->visible(fn (Get $get) => $get('step') === 'delivery' && filled($get('invoice'))),
                ToggleButtons::make('condition')->label('Condition')->options(BoxPhoto::CONDITIONS)->inline()->required(),
                \Filament\Forms\Components\FileUpload::make('photos')->label('Photos')->image()->multiple()->maxFiles(10)->maxSize(12288)->storeFiles(false)->required(),
                TextInput::make('note')->label('Note')->placeholder('e.g. taken with another phone')->maxLength(200),
            ])
            ->action(function (array $data, Action $action): void {
                $user = Auth::user();
                $step = (string) $data['step'];
                $inv = static::findBox((string) $data['invoice']);
                $code = \App\Support\InvoiceLookup::normalize((string) $data['invoice']);
                $hub = \App\Support\Photos\PhotoRights::hub($user);
                $fail = match (true) {
                    ! $inv => ['No box '.$code, 'Check the invoice number.'],
                    ! array_key_exists($step, \App\Support\Photos\PhotoRights::steps($user)) => ['Pick another step', 'This step is not for your hub.'],
                    ! \App\Support\Photos\PhotoRights::ownsBox($user, $inv) => [$inv->invoice.' is not a box of '.$hub?->hub_name, 'You can add photos only to your hub’s boxes.'],
                    $step === 'delivery' && ! \App\Support\Photos\PhotoRights::deliveryRow($inv) => [$inv->invoice.' is not on a delivery trip', 'Delivery photos are only for boxes on a trip. Add it to a trip first, or pick another step.'],
                    default => null,
                };
                if ($fail) {
                    Notification::make()->title($fail[0])->body($fail[1])->danger()->send();
                    $action->halt();
                }
                $ctx = ['container_id' => $inv->container_id, 'warehouse_id' => $hub ? null : ($user?->warehouse_id ?? $inv->warehouse_id), 'logistichub_id' => $hub?->id];
                if ($step === 'delivery' && ($row = \App\Support\Photos\PhotoRights::deliveryRow($inv))) {
                    $ctx['deliverylog_id'] = $row->deliveryloghub_id ?: $row->deliverylog_id; // the trip, for the photo's reference
                }
                $note = trim(($data['note'] ? $data['note'].' · ' : '').'added later from the office');
                $n = 0;
                foreach ((array) ($data['photos'] ?? []) as $file) {
                    if ($file instanceof \Illuminate\Http\UploadedFile) {
                        \App\Support\Photos\BoxPhotos::store($file, $step, $inv, $ctx, $user, (string) $data['condition'], $note);
                        $n++;
                    }
                }
                Notification::make()->title($n.' '.\Illuminate\Support\Str::plural('photo', $n).' added to box '.$inv->invoice)
                    ->body($step === 'delivery' ? 'Photo only: the delivery status did not change.' : null)->success()->send();
                $this->searchFor($inv->invoice);
            });
    }

    public static function findBox(string $invoice): ?Invoice
    {
        $code = \App\Support\InvoiceLookup::normalize(trim($invoice));

        return $code === '' ? null : Invoice::query()->where('invoice', $code)->latest('id')->first();
    }

    public function deleteAction(): Action
    {
        return Action::make('delete')
            ->label('Delete photo')
            ->color('danger')
            ->link()
            ->requiresConfirmation()
            ->modalHeading('Delete this photo?')
            ->modalDescription(function (array $arguments) {
                $p = $this->photoFor($arguments);

                return $p ? $p->invoice.' · '.(BoxPhoto::SHORT[$p->step] ?? $p->step).' · added by '.($p->user?->full_name ?? '—').($p->logistichub?->hub_name ? ', '.$p->logistichub->hub_name : '').'. Written in the box history.'
                    : 'The photo file is removed for good.';
            })
            ->action(function (array $arguments): void {
                $p = $this->photoFor($arguments);
                $key = (string) ($arguments['key'] ?? '');
                if (! $p || ! \App\Support\Photos\PhotoRights::canDelete(Auth::user(), $p)) {
                    Notification::make()->title('You can’t delete this photo')->body('Only photos your hub uploaded.')->danger()->send();

                    return;
                }
                if ($p->invoice_id) {
                    \App\Support\Boxes\BoxEvents::log((int) $p->invoice_id, 'photo', 'Photo deleted · '.(BoxPhoto::SHORT[$p->step] ?? $p->step), [
                        'user' => Auth::user(), 'code' => $p->invoice, 'result' => 'info',
                        'detail' => 'taken '.$p->taken_at?->format('M j, g:i A').' by '.($p->user?->full_name ?? '—'),
                    ]);
                }
                $p->delete();
                $this->selected = array_values(array_diff($this->selected, [$key]));
                Notification::make()->title('Photo deleted')->send();
            });
    }

    /**
     * Part 99 (board 134): 🗑 Delete… on the "photos selected" bar and in the viewer for the driver's photos.
     * Asks why, skips what this user may not delete, and keeps one proof of delivery.
     */
    public function deletePhotosAction(): Action
    {
        $plan = fn (array $arguments) => \App\Support\Photos\DriverPhotos::plan($this->emailItems($arguments), Auth::user());
        $count = fn (array $p) => $p['scan']->count() + $p['driverCount'];

        return Action::make('deletePhotos')
            ->label('🗑 Delete…')
            ->color('danger')
            ->modalIcon('heroicon-o-trash')
            ->modalHeading(function (array $arguments) use ($plan, $count) {
                $n = $count($plan($arguments));

                return $n === 1 ? 'Delete 1 photo?' : 'Delete '.$n.' photos?';
            })
            ->modalDescription(function (array $arguments) use ($plan) {
                $p = $plan($arguments);
                $lines = [];
                if ($p['driverCount']) {
                    $lines[] = ($p['driverCount'] === 1 ? '1 is' : $p['driverCount'].' are').' the driver’s proof of delivery. The box stays Delivered.';
                }
                if ($p['scan']->isNotEmpty()) {
                    $lines[] = $p['scan']->count().' scan photo'.($p['scan']->count() === 1 ? '' : 's').'.';
                }
                if ($p['kept']) {
                    $lines[] = 'Keep at least one proof of delivery: one driver’s photo of '.($p['kept'] === 1 ? 'that box' : 'each box').' stays (🔒).';
                }
                if ($p['skipped']) {
                    $lines[] = $p['skipped'].' skipped: you can’t delete '.($p['skipped'] === 1 ? 'it' : 'them').'.';
                }

                return implode(' ', $lines).' The files are removed for good. Written in the box history.';
            })
            ->schema([
                \Filament\Forms\Components\Textarea::make('why')->label('Why')->required()->rows(2)->maxLength(300)
                    ->placeholder('e.g. photo shows the receiver’s ID, not the box'),
            ])
            ->modalSubmitActionLabel(function (array $arguments) use ($plan, $count) {
                $n = $count($plan($arguments));

                return $n === 1 ? 'Delete 1 photo' : 'Delete '.$n.' photos';
            })
            ->action(function (array $data, array $arguments) use ($plan, $count): void {
                $p = $plan($arguments);
                if ($count($p) === 0) {
                    Notification::make()->title('Nothing to delete')->body($p['kept'] ? 'A delivered box keeps at least one proof of delivery.' : 'You can’t delete these photos.')->warning()->send();

                    return;
                }
                $done = \App\Support\Photos\DriverPhotos::run($p, Auth::user(), (string) ($data['why'] ?? ''));
                $this->selected = [];
                Notification::make()->title($done === 1 ? '1 photo deleted' : $done.' photos deleted')
                    ->body(trim(($p['kept'] ? 'One proof of delivery stays. ' : '').($p['skipped'] ? $p['skipped'].' skipped.' : '')) ?: null)->success()->send();
            });
    }

    /** The scan photo a key like "p:12" points to (only one this user may see). */
    protected function photoFor(array $arguments): ?BoxPhoto
    {
        $key = (string) ($arguments['key'] ?? '');

        return str_starts_with($key, 'p:') ? BoxPhoto::visibleTo(Auth::user())->with('user', 'logistichub')->find((int) substr($key, 2)) : null;
    }

    protected function stats(): array
    {
        $week = BoxPhoto::visibleTo(Auth::user())->where('taken_at', '>=', now()->startOfWeek());

        return [
            'week' => (clone $week)->count(),
            'damaged' => (clone $week)->where('condition', 'damaged')->distinct()->count('invoice_id'),
            'wet' => (clone $week)->where('condition', 'wet')->distinct()->count('invoice_id'),
        ];
    }

    protected function getViewData(): array
    {
        $boxes = collect();
        $match = null;
        if (trim($this->q) !== '') {
            $album = $this->album();
            $match = $album->match($this->q);
            // Part 95e: a place or condition chip shows only those photos (not every photo of the box)
            $fits = fn ($i) => ($this->place === '' || $i['step'] === $this->place || ($this->place === 'delivered' && $i['step'] === 'delivery'))
                && ($this->cond === '' || $i['condition'] === $this->cond);
            $boxes = $album->boxes($match['ids'])
                ->map(function ($b) use ($fits) {
                    if ($this->place === '' && $this->cond === '') {
                        return $b;
                    }
                    $b['items'] = $b['items']->filter($fits);
                    $keep = fn (array $keys) => array_values(array_filter($keys, fn ($k) => $b['items']->has($k)));
                    $b['attempts'] = collect($b['attempts'])->map(fn ($a) => ['keys' => $keep($a['keys'])] + $a)->filter(fn ($a) => $a['keys'])->values();
                    if ($b['delivered']) {
                        $b['delivered']['keys'] = $keep($b['delivered']['keys']);
                        if (! $b['delivered']['keys']) {
                            $b['delivered'] = null;
                        }
                    }

                    return $b;
                })
                ->filter(fn ($b) => $b['items']->isNotEmpty())
                ->values();
        }

        $items = $boxes->flatMap(fn ($b) => $b['items']->values());
        $driverDel = \App\Support\Photos\DriverPhotos::canDelete(Auth::user());

        return [
            'boxes' => $boxes,
            'match' => $match['kind'] ?? null,
            'arrange' => $this->arrange === 'all' ? 'all' : 'box',
            'days' => $boxes->flatMap(fn ($b) => $b['items'])->sortByDesc(fn ($i) => $i['at']?->timestamp ?? 0)
                ->groupBy(fn ($i) => $i['at'] ? ($i['at']->isToday() ? 'Today · '.$i['at']->format('D d M Y') : $i['at']->format('D d M Y')) : 'No date', true),
            'photoCount' => $items->count(),
            'viewer' => $items->mapWithKeys(fn ($i) => [$i['key'] => [
                'src' => $i['url'], 'dl' => $i['download'], 'name' => $i['name'], 'invoice' => $i['invoice'],
                'title' => $i['kind'] === 'delivered' ? 'Proof of delivery · '.$i['n'].' of '.$i['of']
                    : ($i['kind'] === 'not_delivered' ? 'Not delivered · '.$i['n'].' of '.$i['of'] : $i['label'].' · '.$i['invoice']),
                'ref' => $i['ref'], 'who' => $i['who'], 'when' => $i['at']?->format('d M Y · g:i A'),
                'cond' => $i['condition'], 'condLabel' => BoxPhoto::CONDITIONS[$i['condition']] ?? null,
                'note' => $i['note'], 'size' => $i['size'], 'scan' => $i['kind'] === 'scan',
                'del' => ($i['kind'] === 'scan' && isset($i['photo']) && \App\Support\Photos\PhotoRights::canDelete(Auth::user(), $i['photo'])) // Part 95
                    || ($i['kind'] === 'delivered' && ($i['of'] ?? 0) > 1 && $driverDel), // Part 99: never the only proof of delivery
                'drv' => $i['kind'] === 'delivered',
                'lock' => $i['kind'] === 'delivered' && ($i['of'] ?? 0) <= 1 && $driverDel,
                'stamp' => collect([$i['invoice'], $i['label'], $i['condition'] ? strtoupper($i['condition']) : null, $i['at']?->format('d M H:i'), $i['who']])->filter()->join(' | '),
            ]])->all(),
            'places' => self::PLACES,
            'conditions' => BoxPhoto::CONDITIONS,
            'stats' => $this->stats(),
            'recent' => session('box-photos.recent', []),
            'emails' => BoxPhotoEmail::with('user:id,first_name,last_name')->when(! Auth::user()?->hasRole('super_admin'), fn ($q) => $q->where('user_id', Auth::id()))
                ->latest()->limit(5)->get(),
        ];
    }
}
DISPATCH_FILE_END_0

# ---------------------------------------------------------------- app/Support/Photos/DriverPhotos.php
mkdir -p 'app/Support/Photos'
cat > 'app/Support/Photos/DriverPhotos.php' <<'DISPATCH_FILE_END_1'
<?php

namespace App\Support\Photos;

use App\Models\BoxPhoto;
use App\Models\Tripinvoice;
use App\Models\User;
use App\Support\Boxes\BoxEvents;
use Illuminate\Support\Collection;
use Illuminate\Support\Facades\Storage;

/**
 * Part 99 (board 134): delete photos in Box photos, including the driver's proof of delivery.
 * Driver's photos (tripinvoices.delivery_picture): super_admin of the main hub only, with a reason,
 * written in the box history, the status stays Delivered, and one photo of each delivery always stays.
 * Scan photos: as Part 95 (PhotoRights::canDelete).
 */
class DriverPhotos
{
    /** Only the main hub's super_admin deletes the driver's photos (a partner hub never). */
    public static function canDelete(?User $user): bool
    {
        return $user && ! PhotoRights::hub($user) && $user->hasRole('super_admin');
    }

    /** "d:12:1" => [12, 1] */
    public static function parse(string $key): ?array
    {
        return preg_match('/^d:(\d+):(\d+)$/', $key, $m) ? [(int) $m[1], (int) $m[2]] : null;
    }

    /** The driver's photos of a delivery, numbered as Box photos numbers them. */
    public static function photos(Tripinvoice $row): Collection
    {
        return collect($row->delivery_picture)->filter()->values();
    }

    /**
     * What a delete of these items would do.
     *
     * @return array{scan: Collection, driver: array<int, int[]>, kept: int, skipped: int, driverCount: int}
     */
    public static function plan(Collection $items, ?User $user): array
    {
        $scan = collect();
        $driver = [];
        $skipped = 0;
        foreach ($items as $i) {
            if ($i['kind'] === 'scan' && isset($i['photo']) && PhotoRights::canDelete($user, $i['photo'])) {
                $scan->push($i['photo']);
            } elseif ($i['kind'] === 'delivered' && static::canDelete($user) && ($p = static::parse($i['key']))) {
                $driver[$p[0]][] = $p[1];
            } else {
                $skipped++;
            }
        }
        $kept = 0;
        $count = 0;
        foreach ($driver as $rowId => $ns) {
            $total = ($row = Tripinvoice::find($rowId)) ? static::photos($row)->count() : 0;
            $ns = array_values(array_unique(array_filter($ns, fn ($n) => $n < $total)));
            if ($ns !== [] && count($ns) >= $total) {
                // keep one: the last photo that is not the signed receipt, else the last one
                $photos = static::photos($row);
                $keep = $photos->keys()->reverse()->first(fn ($n) => ! str_contains((string) $photos[$n], '/receipt-')) ?? $total - 1;
                $ns = array_values(array_diff($ns, [$keep]));
                $kept++;
            }
            $driver[$rowId] = $ns;
            $count += count($ns);
        }

        return ['scan' => $scan, 'driver' => array_filter($driver), 'kept' => $kept, 'skipped' => $skipped, 'driverCount' => $count];
    }

    /** Delete as planned. Returns how many photos were deleted. */
    public static function run(array $plan, User $user, string $why): int
    {
        $why = trim($why);
        $done = 0;
        foreach ($plan['scan'] as $p) {
            /** @var BoxPhoto $p */
            if ($p->invoice_id) {
                BoxEvents::log((int) $p->invoice_id, 'photo', 'Photo deleted · '.(BoxPhoto::SHORT[$p->step] ?? $p->step), [
                    'user' => $user, 'code' => $p->invoice, 'result' => 'info',
                    'detail' => 'taken '.$p->taken_at?->format('M j, g:i A').' by '.($p->user?->full_name ?? '—').($why !== '' ? ' · why: '.$why : ''),
                ]);
            }
            $p->delete();
            $done++;
        }
        foreach ($plan['driver'] as $rowId => $ns) {
            $row = Tripinvoice::with('invdata:id,invoice')->find($rowId);
            if (! $row) {
                continue;
            }
            $photos = static::photos($row);
            $gone = $photos->only($ns);
            if ($gone->isEmpty() || $gone->count() >= $photos->count()) {
                continue; // one always stays
            }
            $row->forceFill(['delivery_picture' => $photos->except($ns)->values()->all()])->saveQuietly(); // the status is not touched
            foreach ($gone as $path) {
                rescue(fn () => Storage::disk('public')->delete($path), null, false);
                rescue(fn () => \App\Support\Photos\Storage\PhotoStore::forget('public', $path), null, false);
            }
            BoxEvents::log((int) $row->invoice_id, 'photo', 'Driver’s photo deleted ('.$gone->count().' of '.$photos->count().')', [
                'user' => $user, 'code' => $row->invdata?->invoice, 'result' => 'info',
                'detail' => ($photos->count() - $gone->count()).' stay · the box stays Delivered · why: '.$why,
            ]);
            $done += $gone->count();
        }

        return $done;
    }
}
DISPATCH_FILE_END_1

# ---------------------------------------------------------------- resources/views/filament/shared/box-photos.blade.php
mkdir -p 'resources/views/filament/shared'
cat > 'resources/views/filament/shared/box-photos.blade.php' <<'DISPATCH_FILE_END_2'
@php
    $condColor = ['good' => 'ok', 'damaged' => 'bad', 'wet' => 'wet', 'open' => 'warn'];
@endphp
<x-filament-panels::page>
    <div class="ds-bp" wire:key="bp-{{ md5($q.'|'.$place.'|'.$cond.'|'.implode(',', array_keys($viewer))) }}"
         x-data="{
            {{-- Part 46: the photos come from the data block below, read again after every search (never an old list) --}}
            _raw: null, _items: {},
            get items() { const t = this.$refs.bpdata?.textContent || '{}'; if (t !== this._raw) { this._raw = t; try { this._items = JSON.parse(t) } catch (e) { this._items = {} } } return this._items },
            cur: null, open: false, zoom: 1, playing: null, picking: false,
            sel: $wire.entangle('selected'),
            isSel(k) { return this.sel.includes(k) },
            toggle(k) { this.sel = this.isSel(k) ? this.sel.filter(x => x !== k) : [...this.sel, k] },
            get it() { return this.items[this.cur] || null },
            get strip() { const inv = this.it?.invoice; return Object.keys(this.items).filter(k => this.items[k].invoice === inv) },
            get pos() { return this.strip.indexOf(this.cur) + 1 },
            get selSize() { const b = this.sel.reduce((s, k) => s + (this.items[k]?.size || 0), 0); return b >= 1048576 ? (b / 1048576).toFixed(1) + ' MB' : Math.max(1, Math.round(b / 1024)) + ' KB' },
            step(d) { const s = this.strip; const i = s.indexOf(this.cur); if (s.length) { this.cur = s[(i + d + s.length) % s.length]; this.zoom = 1 } },
            show(k) { if (this.picking) { this.toggle(k); return } if (! this.items[k]) { return } this.cur = k; this.zoom = 1; this.open = true },
            close() { this.open = false; this.zoom = 1; this.play(false) },
            play(on) { clearInterval(this.playing); this.playing = null; if (on) this.playing = setInterval(() => this.step(1), 3000) },
            fit(e) { const i = e.target; if (i.naturalWidth && i.naturalHeight) { const r = Math.min(2.4, Math.max(0.5, i.naturalWidth / i.naturalHeight)); i.closest('[data-tile]').style.flex = Math.round(r * 100) + ' 1 ' + Math.round(r * 9.5) + 'rem' } },
         }"
         x-on:keydown.arrow-right.window="open && step(1)" x-on:keydown.arrow-left.window="open && step(-1)" x-on:keydown.escape.window="open && close()">
        <script type="application/json" x-ref="bpdata">{!! json_encode($viewer, JSON_HEX_TAG | JSON_HEX_AMP | JSON_UNESCAPED_UNICODE | JSON_INVALID_UTF8_SUBSTITUTE) !!}</script>

        <header class="ds-bp__head">
            <div>
                <h1>Box Photos</h1>
                <p>Every photo of every box, from container to doorstep.</p>
            </div>
            <div class="ds-bp__stats">
                <span><strong>{{ number_format($stats['week']) }}</strong><small>photos this week</small></span>
                <span class="is-bad"><strong>{{ $stats['damaged'] }}</strong><small>damaged</small></span>
                <span class="is-wet"><strong>{{ $stats['wet'] }}</strong><small>wet</small></span>
            </div>
        </header>

        {{-- Part 45 (board 72): nothing is searched while typing; Enter, 🔍 Search or the scanner (it sends Enter) starts it --}}
        <form class="ds-bp__search" x-data="{ draft: @js($q), get waiting() { return this.draft.trim() !== (this.$wire.q ?? '').trim() && this.draft.trim() !== '' } }"
              x-init="$watch('$wire.q', (v) => draft = v ?? '')" x-on:submit.prevent="$wire.searchFor(draft)" role="search">
            <x-filament::icon icon="heroicon-o-magnifying-glass" class="h-5 w-5" />
            <input type="search" x-model="draft" enterkeyhint="search" placeholder="Invoice, container or trip number…" autocomplete="off" autofocus aria-label="Search box photos">
            <span class="rounded-lg bg-[#fff6d6] px-2.5 py-1 text-[0.75rem] font-bold whitespace-nowrap text-[#8a6400]" x-show="waiting" x-cloak>Press Enter to search</span>
            @if ($q !== '')
                <button type="button" x-on:click="draft = ''; $wire.clearSearch()" class="ds-bp__clear" aria-label="Clear search">✕</button>
            @endif
            <span class="ds-bp__hint" x-show="! waiting">Type or scan</span>
            <button type="submit" class="h-10 shrink-0 rounded-xl px-4 text-[0.85rem] font-extrabold transition"
                    x-bind:class="draft.trim().length >= 3 ? 'bg-[#0e2433] text-white dark:bg-white dark:text-[#0e2433]' : 'bg-black/5 text-black/35 dark:bg-white/10 dark:text-white/40'">🔍 Search</button>
        </form>
        {{-- Part 78 (board 117) --}}
        <div class="flex justify-end">{{ $this->addPhotoAction }}</div>

        @if ($match === 'short')
            <section class="ds-bp__empty">
                <span class="grid size-12 place-items-center rounded-full bg-[#fff6d6] text-xl text-[#8a6400]">↵</span>
                <h2>Type at least 3 letters or numbers</h2>
                <p>Short searches would show almost every box. Finish the number, then press Enter.</p>
            </section>
        @elseif (trim($q) === '')
            <section class="ds-bp__empty">
                <span class="ds-bp__empty-icon"><x-filament::icon icon="heroicon-o-magnifying-glass" class="h-8 w-8" /></span>
                <h2>Search a box to see its photos</h2>
                <p>Type or scan an invoice, container or trip number, then press Enter. Photos stay hidden until you search.</p>
                @if ($recent)
                    <div class="ds-bp__recent">
                        <span>Recent</span>
                        @foreach ($recent as $r)
                            <button type="button" wire:click="searchFor(@js($r))">{{ $r }}</button>
                        @endforeach
                    </div>
                @endif
            </section>

            @if ($emails->isNotEmpty())
                <section class="ds-bp__panel">
                    <h3>Sent emails</h3>
                    <ul class="ds-bp__mails">
                        @foreach ($emails as $e)
                            <li>
                                <strong>{{ implode(', ', $e->recipients) }}</strong>
                                <span>{{ count($e->photo_ids) }} photos · {{ $e->status === 'sent' ? 'Sent' : 'Not sent' }}</span>
                                <small>{{ $e->user?->full_name }} · {{ $e->created_at->diffForHumans() }}</small>
                            </li>
                        @endforeach
                    </ul>
                </section>
            @endif
        @else
            <div class="ds-bp__pills" role="group" aria-label="Filters">
                <button type="button" wire:click="$set('place', '')" @class(['is-on' => $place === ''])>All places</button>
                @foreach ($places as $key => $label)
                    <button type="button" wire:click="$set('place', '{{ $key }}')" @class(['is-on' => $place === $key])>{{ $label }}</button>
                @endforeach
                <span class="ds-bp__sep" aria-hidden="true"></span>
                <button type="button" wire:click="$set('cond', '')" @class(['is-on' => $cond === ''])>Any condition</button>
                @foreach ($conditions as $key => $label)
                    <button type="button" wire:click="$set('cond', '{{ $key }}')" @class(['is-on' => $cond === $key])><i @class(['ds-bp__dot', 'is-'.$condColor[$key]])></i>{{ $label }}</button>
                @endforeach
            </div>

            @if ($boxes->isEmpty())
                <section class="ds-bp__empty is-small">
                    <h2>No photos found for “{{ $q }}”</h2>
                    <p>Check the number, or clear the filters. Photos appear here when staff add them while scanning, and when drivers deliver.</p>
                </section>
            @else
                {{-- Board 71: the photos as a gallery (rows that follow each photo), by box or all photos by day --}}
                <div class="flex flex-wrap items-center justify-between gap-3">
                    <p class="ds-bp__count">@if ($match)<span @class(['mr-1.5 rounded-full px-2 py-0.5 text-[0.7rem] font-extrabold', 'bg-[#fff6d6] text-[#8a6400]' => $match === 'like', 'bg-emerald-500/12 text-emerald-700 dark:text-emerald-300' => $match !== 'like'])>{{ ['exact' => 'Exact box', 'trip' => 'Trip', 'container' => 'Container', 'like' => 'Similar numbers'][$match] ?? '' }}</span>@endif{{ $boxes->count() }} {{ str('box')->plural($boxes->count()) }} · {{ $photoCount }} {{ str('photo')->plural($photoCount) }} · newest first</p>
                    <div class="flex items-center gap-2">
                        <span class="flex h-9 rounded-full bg-(--bp-surf) p-0.5 shadow-[inset_0_0_0_1px_var(--bp-line)]" role="group" aria-label="How to show the photos">
                            <button type="button" wire:click="$set('arrange', 'box')" @class(['rounded-full px-4 text-[0.8rem] font-bold', 'bg-(--bp-pill-on) text-(--bp-pill-on-text)' => $arrange !== 'all', 'text-(--bp-text)' => $arrange === 'all'])>By box</button>
                            <button type="button" wire:click="$set('arrange', 'all')" @class(['rounded-full px-4 text-[0.8rem] font-bold', 'bg-(--bp-pill-on) text-(--bp-pill-on-text)' => $arrange === 'all', 'text-(--bp-text)' => $arrange !== 'all'])>All photos</button>
                        </span>
                        <button type="button" x-on:click="picking = ! picking" class="h-9 rounded-full px-4 text-[0.8rem] font-extrabold transition"
                                x-bind:class="picking ? 'bg-(--bp-gold) text-[#0e2433]' : 'bg-(--bp-surf) text-(--bp-text) shadow-[inset_0_0_0_1px_var(--bp-line)]'"
                                x-text="picking ? 'Done' : '☑ Select'"></button>
                    </div>
                </div>

                @if ($arrange === 'all')
                    <div class="flex flex-col gap-5">
                        @foreach ($days as $day => $list)
                            <section class="flex flex-col gap-2" wire:key="day-{{ $day }}">
                                <h3 class="m-0 flex items-baseline gap-2 text-[0.95rem] font-extrabold">{{ $day }} <small class="text-[0.78rem] font-semibold text-(--bp-muted)">{{ $list->count() }} {{ str('photo')->plural($list->count()) }}</small></h3>
                                <div class="flex flex-wrap gap-2">
                                    @foreach ($list as $i)
                                        @include('filament.partials.box-photo-thumb', ['key' => $i['key'], 'i' => $i])
                                    @endforeach
                                    <span class="grow-[1000]" aria-hidden="true"></span>
                                </div>
                            </section>
                        @endforeach
                    </div>
                @else
                    <div class="flex flex-col gap-3.5">
                        @foreach ($boxes as $b)
                            @php($inv = $b['invoice'])
                            @php($scan = $b['items']->where('kind', 'scan'))
                            <article class="ds-bp__box" wire:key="box-{{ $inv->id }}">
                                <button type="button" class="ds-bp__boxhead" x-on:click="show(@js($b['items']->keys()->last()))">
                                    <span class="ds-bp__inv">{{ $inv->invoice }}</span>
                                    @if ($b['worst'])
                                        <span @class(['ds-bp__chip', 'is-'.$condColor[$b['worst']]])>{{ $conditions[$b['worst']] }}</span>
                                    @endif
                                    @if ($b['delivered'])
                                        <span class="ds-bp__chip is-ok">Delivered</span>
                                    @endif
                                    <span class="ds-bp__n">{{ $b['items']->count() }} {{ str('photo')->plural($b['items']->count()) }}</span>
                                    <span class="ds-bp__who">{{ collect([$inv->receiver_name, $inv->receiver_barangay, $inv->receiver_city])->filter()->map(fn ($p) => \Illuminate\Support\Str::title($p))->join(' · ') }}</span>
                                </button>

                                {{-- Part 45 (board 73): email or download the photos of this box in one tap --}}
                                <div class="flex flex-wrap gap-2">
                                    <button type="button" class="inline-flex h-9 items-center gap-1.5 rounded-full bg-[#f6be00] px-4 text-[0.8rem] font-extrabold text-[#0e2433]"
                                            x-on:click="$wire.mountAction('email', { keys: @js($b['items']->keys()->values()) })">✉ Email photos</button>
                                    <button type="button" class="inline-flex h-9 items-center gap-1.5 rounded-full bg-(--bp-raised) px-4 text-[0.8rem] font-bold text-(--bp-text) shadow-[inset_0_0_0_1px_var(--bp-line)]"
                                            x-on:click="$wire.downloadSelected(@js($b['items']->keys()->values()))">↓ Download</button>
                                </div>

                                <ol class="ds-bp__journey" aria-label="Where this box has been">
                                    @foreach ($b['journey'] as $j)
                                        @php($tone = $j['kind'] === 'delivered' ? ($j['condition'] === 'damaged' ? 'bad' : 'ok') : ($j['kind'] === 'not_delivered' ? 'warn' : ($condColor[$j['condition']] ?? 'none')))
                                        <li><i @class(['ds-bp__dot', 'is-'.$tone])></i>{{ $j['label'] }}{{ $j['kind'] === 'delivered' && $j['condition'] === 'damaged' ? ' · damaged' : '' }}</li>
                                    @endforeach
                                </ol>

                                @if ($scan->isNotEmpty())
                                    <div class="flex flex-col gap-2 rounded-2xl bg-(--bp-raised) p-2.5">
                                        <span class="flex items-center gap-2 px-0.5 text-[0.82rem]"><b>Scan photos</b><small class="text-(--bp-muted)">{{ $scan->count() }} {{ str('photo')->plural($scan->count()) }} · warehouse and hub</small></span>
                                        <div class="flex flex-wrap gap-2">
                                            @foreach ($scan as $key => $i)
                                                @include('filament.partials.box-photo-thumb', ['key' => $key, 'i' => $i])
                                            @endforeach
                                            <span class="grow-[1000]" aria-hidden="true"></span>
                                        </div>
                                    </div>
                                @endif

                                @foreach ($b['attempts'] as $a)
                                    <div class="ds-bp__card is-warn">
                                        <div class="ds-bp__cardhead">
                                            <span class="ds-bp__badge">!</span>
                                            <span><strong>Not delivered · {{ $a['reason'] }}</strong><small>{{ $a['at']?->format('d M Y · g:i A') }} · {{ $a['who'] ?? 'Driver' }}{{ $a['trip'] ? ' · Trip '.$a['trip'] : '' }}</small></span>
                                            <em>{{ count($a['keys']) }} {{ str('photo')->plural(count($a['keys'])) }}</em>
                                        </div>
                                        @if ($a['note'])<p class="ds-bp__cardnote">“{{ $a['note'] }}”</p>@endif
                                        @if ($a['keys'])
                                            <div class="flex flex-wrap gap-2">
                                                @foreach ($a['keys'] as $key)
                                                    @include('filament.partials.box-photo-thumb', ['key' => $key, 'i' => $b['items'][$key]])
                                                @endforeach
                                                <span class="grow-[1000]" aria-hidden="true"></span>
                                            </div>
                                        @endif
                                    </div>
                                @endforeach

                                @if ($d = $b['delivered'])
                                    <div class="ds-bp__card is-ok">
                                        <div class="ds-bp__cardhead">
                                            <span class="ds-bp__badge">✓</span>
                                            <span><strong>Delivered{{ ($d['signed']['damaged'] ?? false) ? ' · damaged' : '' }}</strong><small>{{ $d['at']?->format('d M Y · g:i A') }} · {{ $d['who'] ?? 'Driver' }}{{ $d['to'] ? ' · to '.\Illuminate\Support\Str::title($d['to']) : '' }}{{ $d['trip'] ? ' · Trip '.$d['trip'] : '' }}</small></span>
                                            <em>{{ count($d['keys']) }} {{ str('photo')->plural(count($d['keys'])) }}</em>
                                        </div>
                                        @if ($sg = $d['signed'] ?? null)
                                            <div class="flex flex-wrap items-center gap-x-3 gap-y-1 px-1 text-[0.8rem]">
                                                <span>✍ Signed on the phone by <b>{{ \Illuminate\Support\Str::title($sg['by']) }}</b>{{ $sg['rel'] ? ' ('.strtolower($sg['rel']).')' : '' }}{{ $sg['cant'] ? ' · could not sign' : '' }}</span>
                                                @if ($sg['damaged'])<span @class(['ds-bp__chip', 'is-bad'])>Damaged: {{ $sg['damage'] }}</span>@endif
                                                @if ($sg['paper'])<span class="text-(--bp-muted)">No paper receipt: {{ strtolower($sg['paper']) }}</span>@endif
                                                <a href="{{ $sg['link'] }}" target="_blank" rel="noopener" class="font-bold underline">📄 Signed receipt (PDF)</a>
                                            </div>
                                        @endif
                                        @if ($d['keys'])
                                            <div class="flex flex-wrap gap-2">
                                                @foreach ($d['keys'] as $key)
                                                    @include('filament.partials.box-photo-thumb', ['key' => $key, 'i' => $b['items'][$key]])
                                                @endforeach
                                                <span class="grow-[1000]" aria-hidden="true"></span>
                                            </div>
                                        @else
                                            <p class="ds-bp__cardnote">No delivery photo was taken.</p>
                                        @endif
                                    </div>
                                @endif
                            </article>
                        @endforeach
                    </div>
                @endif

                {{-- Board 71 C: full-screen viewer with a strip of the box's photos, slideshow, zoom, download --}}
                <div class="fixed inset-0 z-[60] flex flex-col bg-[#05090d] text-[#eef3f6]" x-show="open" x-cloak x-transition.opacity
                     x-effect="document.documentElement.style.overflow = open ? 'hidden' : ''" role="dialog" aria-modal="true" aria-label="Photo">
                    <div class="flex flex-wrap items-center gap-2 px-4 py-3 sm:px-6">
                        <span class="flex min-w-0 flex-1 flex-col">
                            <strong class="truncate text-[0.98rem]" x-text="it?.title"></strong>
                            <small class="truncate text-[0.78rem] text-white/65" x-text="[it?.ref, it?.when, it?.who].filter(Boolean).join(' · ')"></small>
                        </span>
                        <span class="ds-bp__chip" x-show="it?.condLabel" x-text="it?.condLabel" x-bind:class="{ 'is-ok': it?.cond === 'good', 'is-bad': it?.cond === 'damaged', 'is-wet': it?.cond === 'wet', 'is-warn': it?.cond === 'open' }"></span>
                        <span class="rounded-full bg-white/10 px-3 py-1 text-[0.75rem] font-extrabold tabular-nums" x-text="pos + ' / ' + strip.length"></span>
                        <button type="button" class="grid size-10 place-items-center rounded-full bg-white/10 hover:bg-white/20" x-on:click="zoom = zoom >= 2.5 ? 1 : zoom + 0.75" aria-label="Zoom">🔍</button>
                        <button type="button" class="h-10 rounded-full px-4 text-[0.8rem] font-extrabold" x-show="strip.length > 1" x-on:click="play(! playing)"
                                x-bind:class="playing ? 'bg-(--bp-gold) text-[#0e2433]' : 'bg-white/10 hover:bg-white/20'" x-text="playing ? '❚❚ Pause' : '▶ Slideshow'"></button>
                        <a class="grid size-10 place-items-center rounded-full bg-white/10 hover:bg-white/20" x-bind:href="it?.dl" x-bind:download="it?.name" aria-label="Download">⬇</a>
                        <button type="button" class="h-10 rounded-full bg-[#f6be00] px-4 text-[0.8rem] font-extrabold text-[#0e2433]" x-on:click="const k = cur; close(); $wire.mountAction('email', { keys: [k] })">✉ Email this photo</button>
                        <button type="button" class="h-10 rounded-full px-4 text-[0.8rem] font-extrabold" x-on:click="toggle(cur)"
                                x-bind:class="isSel(cur) ? 'bg-(--bp-gold) text-[#0e2433]' : 'bg-white/10 hover:bg-white/20'" x-text="isSel(cur) ? '✓ Selected' : 'Select'"></button>
                        <button type="button" class="grid size-10 place-items-center rounded-full bg-white/10 hover:bg-white/20" x-on:click="close()" aria-label="Close">✕</button>
                    </div>
                    <div class="relative flex min-h-0 flex-1 items-center justify-center overflow-hidden px-3 sm:px-16"
                         x-data="{ sx: null }" x-on:touchstart="sx = $event.touches[0].clientX" x-on:touchend="if (sx !== null && zoom === 1) { const dx = $event.changedTouches[0].clientX - sx; if (Math.abs(dx) > 60) step(dx < 0 ? 1 : -1) } sx = null">
                        <span class="absolute inset-0 grid place-items-center text-sm text-white/50" aria-hidden="true">Loading photo…</span>
                        <img x-bind:src="it?.src" x-bind:alt="it?.name" x-on:dblclick="zoom = zoom > 1 ? 1 : 2.5"
                             class="relative max-h-full max-w-full select-none object-contain transition-transform duration-200" x-bind:style="'transform: scale(' + zoom + ')'" x-bind:class="zoom > 1 ? 'cursor-zoom-out' : 'cursor-zoom-in'">
                        <button type="button" class="absolute left-3 top-1/2 grid size-12 -translate-y-1/2 place-items-center rounded-full bg-white/12 text-2xl hover:bg-white/25" x-show="strip.length > 1" x-on:click="step(-1)" aria-label="Previous photo">‹</button>
                        <button type="button" class="absolute right-3 top-1/2 grid size-12 -translate-y-1/2 place-items-center rounded-full bg-white/12 text-2xl hover:bg-white/25" x-show="strip.length > 1" x-on:click="step(1)" aria-label="Next photo">›</button>
                        <span class="absolute inset-x-0 bottom-0 h-1 bg-white/10" x-show="playing"><span class="block h-full w-full origin-left animate-pulse bg-(--bp-gold)"></span></span>
                    </div>
                    <blockquote class="mx-4 my-0 rounded-lg border-l-3 border-(--bp-gold) bg-white/6 px-3 py-2 text-[0.85rem] italic sm:mx-6" x-show="it?.note" x-text="it?.note"></blockquote>
                    <div class="flex gap-2 overflow-x-auto px-4 py-3 sm:px-6" x-show="strip.length > 1">
                        <template x-for="k in strip" x-bind:key="k">
                            <button type="button" x-on:click="cur = k; zoom = 1" class="h-14 w-20 shrink-0 overflow-hidden rounded-md transition"
                                    x-bind:class="k === cur ? 'opacity-100 ring-3 ring-(--bp-gold)' : 'opacity-45 hover:opacity-80'"><img x-bind:src="items[k].src" alt="" class="size-full object-cover" loading="lazy"></button>
                        </template>
                    </div>
                    <div class="flex items-center justify-between gap-3 border-t border-white/10 px-4 py-2.5 text-[0.75rem] text-white/55 sm:px-6">
                        <span class="truncate font-mono" x-text="it?.name"></span>
                        <span class="hidden sm:inline">Swipe or ‹ › · double-tap or 🔍 to zoom · Esc to close</span>
                        {{-- Part 95: super_admin, or a partner hub for what their hub uploaded --}}
                        <button type="button" class="text-(--bp-bad) underline" x-show="it?.del && ! it?.drv" x-on:click="close(); $wire.mountAction('delete', { key: cur })">Delete this photo</button>
                        {{-- Part 99: the driver's photo, super_admin only, with why --}}
                        <button type="button" class="text-(--bp-bad) underline" x-show="it?.del && it?.drv" x-on:click="const k = cur; close(); $wire.mountAction('deletePhotos', { keys: [k] })">Delete this photo…</button>
                        <span class="text-white/70" x-show="it?.lock" x-cloak>🔒 last proof of delivery</span>
                    </div>
                </div>
            @endif
        @endif

        <div class="ds-bp__dock" x-show="sel.length" x-cloak x-transition.opacity>
            <span class="ds-bp__dockn" x-text="sel.length"></span>
            <span class="ds-bp__docktext"><strong x-text="sel.length === 1 ? '1 photo selected' : sel.length + ' photos selected'"></strong><small x-text="'about ' + selSize"></small></span>
            <button type="button" class="is-ghost" x-on:click="sel = []">Clear</button>
            <button type="button" class="is-dark" wire:click="downloadSelected"><span x-text="sel.length > 1 ? '↓ Download ZIP' : '↓ Download'"></span></button>
            {{ $this->emailAction }}
            {{-- Part 99: only when something selected may be deleted by this user --}}
            <button type="button" style="background:#c0392b;color:#fff" x-show="sel.some(k => items[k]?.del)" x-on:click="$wire.mountAction('deletePhotos', { keys: [...sel] })">🗑 Delete…</button>
        </div>
    </div>

    <x-filament-actions::modals />
</x-filament-panels::page>
DISPATCH_FILE_END_2

# ---------------------------------------------------------------- tests/Feature/DriverPhotoDeletePart99Test.php
mkdir -p 'tests/Feature'
cat > 'tests/Feature/DriverPhotoDeletePart99Test.php' <<'DISPATCH_FILE_END_3'
<?php

use App\Models\Boxes\BoxEvent;
use App\Models\Tripinvoice;
use App\Models\User;
use App\Support\Photos\DriverPhotos;
use Database\Seeders\DemoSeeder;
use Filament\Facades\Filament;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Illuminate\Support\Facades\Storage;
use Livewire\Livewire;

uses(RefreshDatabase::class);

/** Part 99 (board 134): delete the driver's photos (super_admin, with why, one proof stays, still Delivered). */
beforeEach(function () {
    $this->seed(DemoSeeder::class);
    Storage::fake('public');
    Storage::fake('box');
    $this->row = Tripinvoice::whereNotNull('deliverylog_id')->with('invdata')->firstOrFail();
    $paths = [];
    foreach ([1, 2, 3, 4] as $n) {
        Storage::disk('public')->put($paths[] = 'delivery/drv-'.$n.'.jpg', 'x');
    }
    $this->row->forceFill(['is_delivered' => true, 'delivered_at' => now(), 'delivery_picture' => $paths])->saveQuietly();
    $this->admin = User::where('email', 'admin@example.com')->firstOrFail()->assignRole('super_admin');
    $this->hubUser = User::where('email', 'company@example.com')->firstOrFail();
    $this->keys = fn (array $ns) => array_map(fn ($n) => 'd:'.$this->row->id.':'.$n, $ns);
});

it('deletes the chosen driver photos, asks why, logs it and keeps Delivered', function () {
    Filament::setCurrentPanel(Filament::getPanel('admin'));
    $this->actingAs($this->admin);

    Livewire::test(\App\Filament\Pages\BoxPhotos::class)
        ->callAction('deletePhotos', data: ['why' => 'shows the receiver ID'], arguments: ['keys' => ($this->keys)([0, 2])])
        ->assertHasNoActionErrors();

    $row = $this->row->fresh();
    expect(array_values($row->delivery_picture))->toBe(['delivery/drv-2.jpg', 'delivery/drv-4.jpg'])
        ->and((bool) $row->is_delivered)->toBeTrue();
    Storage::disk('public')->assertMissing('delivery/drv-1.jpg');
    Storage::disk('public')->assertExists('delivery/drv-2.jpg');
    if (\App\Support\Boxes\BoxEvents::ready()) {
        expect(BoxEvent::where('invoice_id', $row->invoice_id)->where('title', 'like', 'Driver’s photo deleted%')->exists())->toBeTrue();
    }
});

it('needs a reason', function () {
    Filament::setCurrentPanel(Filament::getPanel('admin'));
    $this->actingAs($this->admin);

    Livewire::test(\App\Filament\Pages\BoxPhotos::class)
        ->callAction('deletePhotos', data: ['why' => ''], arguments: ['keys' => ($this->keys)([0])])
        ->assertHasActionErrors(['why' => 'required']);
    expect($this->row->fresh()->delivery_picture)->toHaveCount(4);
});

it('always keeps one proof of delivery', function () {
    $plan = DriverPhotos::plan(collect(($this->keys)([0, 1, 2, 3]))->map(fn ($k) => ['key' => $k, 'kind' => 'delivered']), $this->admin);
    expect($plan['driverCount'])->toBe(3)->and($plan['kept'])->toBe(1);

    DriverPhotos::run($plan, $this->admin, 'blurry');
    expect($this->row->fresh()->delivery_picture)->toHaveCount(1);
});

it('lets only the main hub super_admin delete the driver photos', function () {
    expect(DriverPhotos::canDelete($this->admin))->toBeTrue()
        ->and(DriverPhotos::canDelete($this->hubUser->assignRole('super_admin')))->toBeFalse()
        ->and(DriverPhotos::canDelete(null))->toBeFalse();

    $plan = DriverPhotos::plan(collect(($this->keys)([0]))->map(fn ($k) => ['key' => $k, 'kind' => 'delivered']), $this->hubUser);
    expect($plan['driverCount'])->toBe(0)->and($plan['skipped'])->toBe(1);
});
DISPATCH_FILE_END_3

echo "▶ Clearing caches"
php artisan optimize:clear
php artisan queue:restart >/dev/null 2>&1 || true   # the worker picks up the new code

echo "▶ Running the tests"
php artisan test --filter="DriverPhotoDeletePart99Test|DeliveryPhotoPart95Test" || echo "Some tests failed — send the red text for help."

echo
echo "✓ Done. Backup: $BACKUP"
