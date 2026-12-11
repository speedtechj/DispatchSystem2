<?php

namespace App\Filament\Pages;

use App\Mail\DamageMail;
use App\Models\AppSetting;
use App\Models\Consolidator;
use App\Models\Invoiceissue;
use App\Models\Mail\DamageEmailSetting;
use App\Models\Mail\DamageEmailTemplate;
use App\Support\Ai\Ai;
use App\Support\Mail\DamageEmails;
use App\Support\Mail\MailSettings;
use BackedEnum;
use Filament\Notifications\Notification;
use Filament\Pages\Page;
use Filament\Support\Icons\Heroicon;
use Illuminate\Support\Facades\Auth;
use Illuminate\Support\Facades\Mail;
use Throwable;
use UnitEnum;

/** Part 75 (board 112): Admin › Settings › Damage emails, per consolidator, and the email template. */
class DamageEmailSettings extends Page
{
    protected string $view = 'filament.pages.damage-email-settings';

    protected static string|UnitEnum|null $navigationGroup = 'Settings';

    protected static string|BackedEnum|null $navigationIcon = Heroicon::OutlinedEnvelope;

    protected static ?string $navigationLabel = 'Damage emails';

    protected static ?string $title = 'Damage emails';

    protected static ?string $slug = 'damage-emails';

    public string $wait = '15';

    public string $cc = '';

    /** @var array<int, string> */
    public array $conds = [];

    /** consolidator id => [email_to, auto, mode, writer] */
    public array $rows = [];

    public string $search = '';

    /** '' = default for all, or a consolidator id */
    public string $tplFor = '';

    /** Part 78: which template: damage or unmanifested */
    public string $tplKind = 'damage';

    /** Part 78: email for unmanifested boxes too */
    public bool $unm = true;

    public string $tplSubject = '';

    public string $tplBody = '';

    public ?int $previewIssue = null;

    public bool $showPreview = false;

    public static function canAccess(): bool
    {
        return (bool) Auth::user()?->hasRole('super_admin');
    }

    public function getSubheading(): ?string
    {
        return 'Damaged, Wet or Open in a box photo → Invoice issue → after the wait, one email per box to the box’s own consolidator, with the photos.';
    }

    public function mount(): void
    {
        $this->wait = (string) DamageEmails::wait();
        $this->cc = (string) DamageEmails::cc();
        $this->conds = DamageEmails::conditions();
        $this->unm = DamageEmails::unmanifestedOn();
        foreach (Consolidator::query()->orderBy('company_name')->get(['id', 'email']) as $c) {
            $s = DamageEmailSetting::firstWhere('consolidator_id', $c->id);
            $this->rows[$c->id] = ['email_to' => (string) ($s?->email_to ?? $c->email ?? ''), 'auto' => (bool) ($s?->auto ?? false), 'mode' => $s?->mode ?? 'auto', 'writer' => $s?->writer ?? 'template'];
        }
        $this->loadTemplate();
        $this->previewIssue = Invoiceissue::where('source', 'like', 'scan:%')->latest('id')->value('id') ?? Invoiceissue::latest('id')->value('id');
    }

    public function saveGeneral(): void
    {
        $this->validate(['wait' => 'required|integer|min:0|max:240', 'cc' => ['nullable', 'string', 'max:250', function ($a, $v, $fail) {
            foreach (array_filter(array_map('trim', explode(',', (string) $v))) as $e) {
                if (! filter_var($e, FILTER_VALIDATE_EMAIL)) {
                    $fail('“'.$e.'” is not an email address.');
                }
            }
        }], 'conds' => 'array|min:1']);
        AppSetting::put('damage_email.wait', (int) $this->wait);
        AppSetting::put('damage_email.cc', trim($this->cc) ?: null);
        AppSetting::put('damage_email.unmanifested', $this->unm ? 1 : 0);
        AppSetting::put('damage_email.conditions', json_encode(array_values(array_intersect(array_keys(DamageEmails::CONDITIONS), $this->conds))));
        Notification::make()->title('Saved')->success()->send();
    }

    public function saveRow(int $id): void
    {
        $r = $this->rows[$id] ?? null;
        if (! $r) {
            return;
        }
        $this->validate(["rows.$id.email_to" => ['nullable', 'string', 'max:250', function ($a, $v, $fail) {
            foreach (array_filter(array_map('trim', explode(',', (string) $v))) as $e) {
                if (! filter_var($e, FILTER_VALIDATE_EMAIL)) {
                    $fail('“'.$e.'” is not an email address.');
                }
            }
        }]], [], ["rows.$id.email_to" => 'email']);
        if (($r['auto'] ?? false) && blank($r['email_to'])) {
            $this->rows[$id]['auto'] = false;
            $r['auto'] = false;
            Notification::make()->title('Add an email first to turn on Auto email')->warning()->send();
        }
        DamageEmailSetting::updateOrCreate(['consolidator_id' => $id], [
            'email_to' => trim((string) $r['email_to']) ?: null, 'auto' => (bool) $r['auto'],
            'mode' => ($r['mode'] ?? '') === 'check' ? 'check' : 'auto', 'writer' => ($r['writer'] ?? '') === 'ai' ? 'ai' : 'template',
        ]);
    }

    public function updatedRows($value, string $key): void
    {
        $this->saveRow((int) explode('.', $key)[0]);
    }

    public function loadTemplate(): void
    {
        $cid = $this->tplFor !== '' ? (int) $this->tplFor : null;
        $own = $this->tplQuery($cid)->first();
        $t = $own ?? (object) DamageEmails::template(null, $this->tplKind);
        $this->tplSubject = (string) $t->subject;
        $this->tplBody = (string) $t->body;
        $this->resetErrorBag();
    }

    public function updatedTplFor(): void
    {
        $this->loadTemplate();
    }

    public function updatedTplKind(): void
    {
        $this->tplKind = $this->tplKind === 'unmanifested' ? 'unmanifested' : 'damage';
        $this->showPreview = false;
        $this->loadTemplate();
    }

    protected function tplQuery(?int $cid)
    {
        return DamageEmailTemplate::query()->when(DamageEmails::kinds(), fn ($q) => $q->where('kind', $this->tplKind))
            ->when($cid, fn ($q) => $q->where('consolidator_id', $cid), fn ($q) => $q->whereNull('consolidator_id'));
    }

    public function addPlaceholder(string $p): void
    {
        if (in_array($p, DamageEmails::PLACEHOLDERS, true)) {
            $this->tplBody = rtrim($this->tplBody).' '.$p;
        }
    }

    public function saveTemplate(): void
    {
        $this->validate(['tplSubject' => 'required|max:250', 'tplBody' => 'required|max:5000'], [], ['tplSubject' => 'subject', 'tplBody' => 'message']);
        $cid = $this->tplFor !== '' ? (int) $this->tplFor : null;
        DamageEmailTemplate::updateOrCreate(['consolidator_id' => $cid] + (DamageEmails::kinds() ? ['kind' => $this->tplKind] : []), ['subject' => $this->tplSubject, 'body' => $this->tplBody]);
        Notification::make()->title('Template saved'.($cid ? ' for '.Consolidator::whereKey($cid)->value('company_name') : ''))->success()->send();
    }

    public function resetTemplate(): void
    {
        $cid = $this->tplFor !== '' ? (int) $this->tplFor : null;
        $this->tplQuery($cid)->delete();
        $this->loadTemplate();
        Notification::make()->title($cid ? 'This consolidator uses the default template again' : 'Back to the default text')->success()->send();
    }

    /** @return array{subject: string, body: string, photos: array}|null */
    public function preview(): ?array
    {
        if ($this->tplKind === 'unmanifested') {
            $u = \App\Models\Unmanifested::query()->latest('id')->first();
            if (! $u) {
                return null;
            }
            $f = DamageEmails::unmFacts($u);

            return ['subject' => DamageEmails::fill($this->tplSubject, $f), 'body' => DamageEmails::fill($this->tplBody, $f), 'photos' => DamageEmails::unmPhotos($u), 'invoice' => $u->invoice];
        }
        $issue = $this->previewIssue ? Invoiceissue::find($this->previewIssue) : null;
        if (! $issue) {
            return null;
        }
        $facts = DamageEmails::facts($issue);

        return ['subject' => DamageEmails::fill($this->tplSubject, $facts), 'body' => DamageEmails::fill($this->tplBody, $facts), 'photos' => DamageEmails::photosOf($issue), 'invoice' => $issue->invoice];
    }

    public function sendPreview(): void
    {
        $p = $this->preview();
        $to = Auth::user()?->email;
        if (! $p || ! $to) {
            Notification::make()->title('No box to preview yet')->warning()->send();

            return;
        }
        try {
            Mail::to($to)->send(new DamageMail('[Preview] '.$p['subject'], $p['body'], DamageEmails::fit(array_slice($p['photos'], 0, 6), (string) $p['invoice'])[0], null, 'test'));
            Notification::make()->title('Preview sent to '.$to)->body('Look in Inbox or Spam.')->success()->send();
        } catch (Throwable $e) {
            Notification::make()->title('Not sent')->body(MailSettings::why($e->getMessage(), MailSettings::mode()))->danger()->send();
        }
    }

    protected function getViewData(): array
    {
        $names = Consolidator::query()->orderBy('company_name')->pluck('company_name', 'id');
        $q = mb_strtolower(trim($this->search));
        $list = $names->filter(fn ($n, $id) => $q === '' || str_contains(mb_strtolower((string) $n), $q) || str_contains(mb_strtolower((string) ($this->rows[$id]['email_to'] ?? '')), $q))
            ->sortBy(fn ($n, $id) => [($this->rows[$id]['auto'] ?? false) ? 0 : 1, $n]);

        return [
            'names' => $names, 'list' => $list, 'conditions' => DamageEmails::CONDITIONS, 'placeholders' => DamageEmails::PLACEHOLDERS,
            'aiOn' => Ai::switchedOn('issues'), 'mailMode' => MailSettings::mode(), 'mailOk' => MailSettings::status()['ok'],
            'preview' => $this->showPreview ? $this->preview() : null,
            'own' => DamageEmailTemplate::whereNotNull('consolidator_id')->when(DamageEmails::kinds(), fn ($q) => $q->where('kind', $this->tplKind))->pluck('consolidator_id')->all(),
        ];
    }
}
