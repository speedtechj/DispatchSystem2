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
