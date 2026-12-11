#!/usr/bin/env bash
#
# Dispatch System — Part 79: sender name from Company info
# Only the files changed in this step; the rest of your project is left as it is.
#
#   cd /var/www/vhosts/icargoxpress.net/wmsv2.icargoxpress.net   (or your project folder)
#   bash part79-sender-name.sh

set -euo pipefail
[ -f artisan ] || { echo "Run this from inside your DispatchSystem project folder (the one with 'artisan')."; exit 1; }

STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP="../DispatchSystem-backup-$STAMP.tar.gz"
echo "▶ Backing up the project to $BACKUP"
tar -czf "$BACKUP" --exclude=vendor --exclude=node_modules --exclude=storage/logs .

echo "▶ Writing 8 files"

# ---------------------------------------------------------------- app/Filament/Dev/Pages/Email.php
mkdir -p 'app/Filament/Dev/Pages'
cat > 'app/Filament/Dev/Pages/Email.php' <<'DISPATCH_FILE_END_0'
<?php

namespace App\Filament\Dev\Pages;

use App\Filament\Dev\Concerns\DevOnly;
use App\Models\Mail\MailTest;
use App\Support\Mail\MailSettings;
use BackedEnum;
use Filament\Notifications\Notification;
use Filament\Pages\Page;
use Filament\Support\Icons\Heroicon;
use Illuminate\Support\Facades\Auth;

/** Part 74 (board 111): how the system sends email, and a test button. */
class Email extends Page
{
    use DevOnly;

    protected string $view = 'filament.dev.email';

    protected static string|BackedEnum|null $navigationIcon = Heroicon::OutlinedEnvelope;

    protected static ?string $navigationLabel = 'Email';

    protected static ?string $title = 'Email';

    protected static ?string $slug = 'email';

    protected static ?int $navigationSort = 5;

    public string $mode = 'env';

    public string $host = '';

    public string $port = '';

    public string $encryption = 'tls';

    public string $username = '';

    /** Typed only to change it: the saved password is never sent to the page. */
    public string $password = '';

    public bool $changePassword = false;

    public string $from_address = '';

    public string $from_name = '';

    public string $testTo = '';

    /** Part 75: Usage list */
    public string $logSearch = '';

    public bool $failedOnly = false;

    public string $dailyLimit = '500';

    public function mount(): void
    {
        $this->fillFromSaved();
        $this->testTo = (string) (Auth::user()?->email ?? '');
        $this->dailyLimit = (string) \App\Support\Mail\EmailUsage::limit();
    }

    public function saveLimit(): void
    {
        $this->validate(['dailyLimit' => 'required|integer|min:1|max:100000'], [], ['dailyLimit' => 'daily limit']);
        \App\Models\AppSetting::put('mail.daily_limit', (int) $this->dailyLimit);
        Notification::make()->title('Daily limit saved')->success()->send();
    }

    protected function fillFromSaved(): void
    {
        $s = MailSettings::current();
        $this->mode = MailSettings::mode();
        $this->host = (string) ($s?->host ?? '');
        $this->port = (string) ($s?->port ?? '');
        $this->encryption = (string) ($s?->encryption ?: 'tls');
        $this->username = (string) ($s?->username ?? '');
        $this->from_address = (string) ($s?->from_address ?? '');
        $this->from_name = \App\Support\Branding::mailName($s?->from_name); // Part 79
        $this->password = '';
        $this->changePassword = blank($s?->password);
    }

    public function pick(string $mode): void
    {
        if (isset(MailSettings::MODES[$mode])) {
            $this->mode = $mode;
            $this->resetErrorBag();
        }
    }

    public function save(): void
    {
        $saved = filled(MailSettings::current()?->password);
        $rules = match ($this->mode) {
            'gmail' => ['username' => 'required|email', 'from_name' => 'nullable|max:100', 'password' => ($saved ? 'nullable' : 'required').'|min:16|max:40'],
            'smtp' => ['host' => 'required|max:190', 'port' => 'required|integer|min:1|max:65535', 'encryption' => 'in:tls,ssl,none', 'username' => 'required|max:190', 'from_address' => 'required|email', 'from_name' => 'nullable|max:100', 'password' => ($saved ? 'nullable' : 'required').'|max:190'],
            default => [],
        };
        $this->validate($rules, [
            'password.min' => 'A Gmail App password has 16 letters.',
            'username.email' => 'Type the full Gmail address.',
        ], ['username' => $this->mode === 'gmail' ? 'Gmail address' : 'username', 'password' => $this->mode === 'gmail' ? 'App password' : 'password']);

        MailSettings::save([
            'mode' => $this->mode, 'host' => $this->host, 'port' => $this->port, 'encryption' => $this->encryption,
            'username' => $this->username, 'password' => $this->password, 'from_address' => $this->from_address, 'from_name' => $this->from_name,
        ], Auth::user());
        $this->fillFromSaved();
        Notification::make()->title('Saved. Send a test email to check.')->success()->send();
    }

    public function cancel(): void
    {
        $this->fillFromSaved();
        $this->resetErrorBag();
    }

    public function sendTest(): void
    {
        $this->validate(['testTo' => 'required|email'], [], ['testTo' => 'email']);
        $t = MailSettings::test($this->testTo, Auth::user());
        Notification::make()->title($t->ok ? 'Test email sent to '.$t->to : 'Not sent')->body($t->ok ? 'Look in Inbox or Spam.' : $t->message)
            ->{$t->ok ? 'success' : 'danger'}()->send();
    }

    protected function getViewData(): array
    {
        $saved = MailSettings::current();

        return [
            'status' => MailSettings::status(),
            'modes' => MailSettings::MODES,
            'hasPassword' => filled($saved?->password),
            'savedMode' => MailSettings::mode(),
            'tests' => MailSettings::ready() ? MailTest::latest('id')->limit(8)->get() : collect(),
            'today' => MailSettings::ready() ? MailTest::where('ok', true)->whereDate('created_at', today())->count() : 0,
            'usage' => \App\Support\Mail\EmailUsage::summary(),
            'kinds' => \App\Models\Mail\EmailLog::KINDS,
            'logs' => \App\Support\Mail\EmailUsage::ready() ? \App\Models\Mail\EmailLog::query()
                ->when($this->failedOnly, fn ($q) => $q->where('ok', false))
                ->when(trim($this->logSearch) !== '', fn ($q) => $q->where(fn ($w) => $w->where('to', 'like', '%'.trim($this->logSearch).'%')->orWhere('invoice', 'like', '%'.trim($this->logSearch).'%')->orWhere('subject', 'like', '%'.trim($this->logSearch).'%')))
                ->latest('id')->limit(30)->get() : collect(),
        ];
    }
}
DISPATCH_FILE_END_0

# ---------------------------------------------------------------- app/Providers/AppServiceProvider.php
mkdir -p 'app/Providers'
cat > 'app/Providers/AppServiceProvider.php' <<'DISPATCH_FILE_END_1'
<?php

namespace App\Providers;

use App\Models\Consolidator;
use App\Support\Navigation\DispatchNavigationManager;
use App\Support\Photos\PhotoShrinker;
use App\Support\SchemaMemo;
use Filament\Actions\DeleteAction;
use Filament\Forms\Components\FileUpload;
use Filament\Navigation\NavigationManager;
use Filament\Notifications\Notification;
use Filament\Schemas\Components\Section;
use Filament\Support\Assets\Css;
use Filament\Support\Assets\Js;
use Filament\Support\Facades\FilamentAsset;
use Filament\Tables\Table;
use Illuminate\Console\Events\CommandFinished;
use Illuminate\Database\Eloquent\Model;
use Illuminate\Database\Events\MigrationEnded;
use Illuminate\Database\Events\MigrationsEnded;
use Illuminate\Database\Events\SchemaLoaded;
use Illuminate\Database\QueryException;
use Illuminate\Database\Schema\Builder;
use Illuminate\Support\Facades\Event;
use Illuminate\Support\Facades\Queue;
use Illuminate\Support\ServiceProvider;

class AppServiceProvider extends ServiceProvider
{
    public function register(): void
    {
        // Speed: Schema::hasTable / hasColumn answers are remembered (App\Support\SchemaMemo); forgotten when migrations run.
        $this->app->extend('db.schema', fn ($schema) => $schema instanceof Builder ? new SchemaMemo($schema) : $schema);

        // Part 49: the whole system off (Developer panel): every panel checks it, on Livewire calls too.
        \Filament\Panel::configureUsing(fn (\Filament\Panel $panel) => $panel->authMiddleware([\App\Http\Middleware\SystemOffGate::class, \App\Http\Middleware\ChatSeen::class], isPersistent: true));
    }

    public function boot(): void
    {
        // Part 54a: a developer may open every page the Setup guide points to (like the super admin), without a role
        \Illuminate\Support\Facades\Gate::before(fn ($user) => \App\Support\Dev\Dev::is($user) ? true : null);

        // Part 74 (board 111): Dev panel › Email (Gmail or another mail server), put in when mail is first used
        $this->app->afterResolving('mail.manager', fn () => \App\Support\Mail\MailSettings::apply());
        // Part 75 (board 112): count every email that leaves (Dev panel › Email › Usage)
        \Illuminate\Support\Facades\Event::listen(\Illuminate\Mail\Events\MessageSent::class, [\App\Support\Mail\EmailUsage::class, 'sent']);
        // Part 79: no email leaves as "Laravel": the sender name comes from Company info when the .env still has the default
        \Illuminate\Support\Facades\Event::listen(\Illuminate\Mail\Events\MessageSending::class, function (\Illuminate\Mail\Events\MessageSending $e): void {
            try {
                $from = $e->message->getFrom();
                if ($from && \App\Support\Branding::isDefaultName($from[0]->getName())) {
                    $e->message->from(new \Symfony\Component\Mime\Address($from[0]->getAddress(), \App\Support\Branding::companyName()));
                }
            } catch (\Throwable) {
                // never stop an email over its name
            }
        });

        // Part 60: Box history from the office and the Delivery app (scan stations write their own)
        \App\Support\Boxes\BoxEventHooks::register();

        // Part 62: the voice after a scan, on every panel (settings on the Voice page, mute per phone)
        \Filament\Support\Facades\FilamentView::registerRenderHook(\Filament\View\PanelsRenderHook::BODY_END, fn () => view('filament.voice.engine'));

        // Part 51: Live (Reverb) channels, only when the package is installed
        if (\App\Support\Live\Live::installed()) {
            \App\Support\Live\Live::useLocal();
            \Illuminate\Support\Facades\Broadcast::routes(['middleware' => ['web', 'auth']]);
            require base_path('routes/channels.php');
        }

        // Side menus: groups in the order of the work, clear names, numbers on what waits (App\Support\Navigation\Menu).
        $this->app->scoped(NavigationManager::class, fn () => new DispatchNavigationManager);

        // Forms are built with Filament schemas, which only pass the fields they render.
        Model::unguard();

        // Photos on this server or in a bucket (Settings → Photo storage): the public and box disks.
        \Illuminate\Support\Facades\Storage::extend('routed', function ($app, array $config) {
            $adapter = new \App\Support\Photos\Storage\RoutedAdapter($config['name'], $config);

            return new \Illuminate\Filesystem\FilesystemAdapter(new \League\Flysystem\Filesystem($adapter, $config), $adapter, $config);
        });
        // Local only: buckets as folders, to try the page without R2 (PHOTOS_FAKE_BUCKETS=1 in .env).
        if ($this->app->environment('local') && env('PHOTOS_FAKE_BUCKETS')) {
            \App\Support\Photos\Storage\PhotoStore::$fake = true;
        }
        // The page shows if a queue worker runs (Supervisor or Plesk): it is seen here.
        Event::listen(\Illuminate\Queue\Events\Looping::class, function () {
            static $last = 0;
            if (time() - $last > 60) {
                $last = time();
                \Illuminate\Support\Facades\Cache::put('photos.queue.seen', $last, 3600);
            }
        });

        Section::configureUsing(fn (Section $section) => $section->columnSpanFull());

        // Photos are made smaller on the phone before upload (longest side 1600 px), like the
        // Scan app and the Driver app. A 3 MB phone photo becomes a few hundred KB.
        // Non-photo files are not touched; small pictures (logos) are never made bigger.
        FileUpload::configureUsing(fn (FileUpload $upload) => $upload
            ->automaticallyResizeImagesMode('contain')
            ->automaticallyResizeImagesToWidth((string) PhotoShrinker::MAX_SIDE)
            ->automaticallyResizeImagesToHeight((string) PhotoShrinker::MAX_SIDE)
            ->imageResizeUpscale(false));

        // Consistent, roomier tables in every panel.
        Table::configureUsing(fn (Table $table) => $table
            ->paginationPageOptions([10, 25, 50, 100])
            ->defaultPaginationPageOption(25)
            ->striped());

        // Deleting something that is still in use (e.g. a truck that has trips) used to end in a
        // database error page. Show a clear message instead.
        DeleteAction::configureUsing(fn (DeleteAction $action) => $action->using(
            function (Model $record, DeleteAction $action): bool {
                try {
                    return (bool) $record->delete();
                } catch (QueryException $exception) {
                    if (! in_array($exception->getCode(), ['23000', '23503'], true)) {
                        throw $exception;
                    }

                    Notification::make()
                        ->title('Cannot delete this record')
                        ->body('It is still used by other records (for example trips or invoices). Remove those first.')
                        ->danger()
                        ->persistent()
                        ->send();

                    $action->halt();

                    return false;
                }
            },
        ));

        // Queue workers live for hours; start every job with fresh lookups.
        Queue::looping(function () {
            Consolidator::flushNameCache();
            SchemaMemo::reset();
        });

        // Tables changed: forget the remembered Schema answers.
        Event::listen([MigrationsEnded::class, MigrationEnded::class, SchemaLoaded::class], fn () => SchemaMemo::flush());
        Event::listen(CommandFinished::class, function ($e) {
            if (in_array($e->command, ['optimize:clear', 'cache:clear', 'migrate', 'migrate:fresh', 'migrate:rollback', 'migrate:refresh', 'migrate:reset', 'db:wipe'], true)) {
                SchemaMemo::flush();
            }
        });

        FilamentAsset::register([
            Js::make('barcode-scanner', resource_path('js/barcode-scanner.js')),
            Js::make('driver-offline', resource_path('js/driver-offline.js')),
            // Check photos: full screen with zoom, and Use photo / Retake right after a photo (board 68).
            Js::make('photo-viewer', resource_path('js/photo-viewer.js')),
            // Part 72: the big photo camera (board 108): taken only when the white button is pressed.
            Js::make('photo-camera', resource_path('js/photo-camera.js')),
            // The receiver signs on the driver's phone (Part 44).
            Js::make('sign-pad', resource_path('js/sign-pad.js')),
            // Table searches wait for Enter or the scanner (Part 45).
            Js::make('search-enter', resource_path('js/search-enter.js')),
            // Maps & routes: the stops map (Leaflet 1.9.4 + OpenStreetMap), only on the pages that show it.
            // Kept in resources/vendor so the server does not need node_modules (composer runs
            // filament:upgrade, which publishes these files, before any npm step).
            Js::make('leaflet', resource_path('vendor/leaflet/leaflet.js'))->loadedOnRequest(),
            Css::make('leaflet', resource_path('vendor/leaflet/leaflet.css'))->loadedOnRequest(),
            Js::make('trip-map', resource_path('js/trip-map.js'))->loadedOnRequest(),
            Js::make('truck-map', resource_path('js/truck-map.js'))->loadedOnRequest(),
        ]);
    }
}
DISPATCH_FILE_END_1

# ---------------------------------------------------------------- app/Support/Branding.php
mkdir -p 'app/Support'
cat > 'app/Support/Branding.php' <<'DISPATCH_FILE_END_2'
<?php

namespace App\Support;

use App\Models\Companyprofile;
use Illuminate\Support\Facades\Schema;
use Illuminate\Support\Facades\Storage;
use Throwable;

/**
 * Company name and logo, taken from the Company Info page (companyprofiles table).
 * Used on the sign-in pages so changing them there updates every panel.
 */
class Branding
{
    /** Looked up once per request. */
    protected static function profile(): ?Companyprofile
    {
        return once(function (): ?Companyprofile {
            try {
                return Schema::hasTable('companyprofiles') ? Companyprofile::query()->first() : null;
            } catch (Throwable) {
                return null; // database not reachable yet: fall back to the app name
            }
        });
    }

    public static function companyName(): string
    {
        return static::profile()?->company_name ?: config('app.name', 'Dispatch');
    }

    /** Part 79: the sender name of every email. "Laravel" (the default .env) or empty means: use the name on Company info. */
    public static function mailName(?string $name = null): string
    {
        $name = trim((string) ($name ?? config('mail.from.name')));

        return static::isDefaultName($name) ? static::companyName() : $name;
    }

    public static function isDefaultName(?string $name): bool
    {
        return in_array(strtolower(trim((string) $name)), ['', 'laravel', 'example', '${app_name}'], true);
    }

    public static function logoUrl(): ?string
    {
        $logo = static::profile()?->company_logo;
        $path = is_array($logo) ? (array_values($logo)[0] ?? null) : $logo;

        return filled($path) ? Storage::disk('public')->url($path) : null;
    }

    /** Up to two letters for when no logo has been uploaded. */
    public static function initials(): string
    {
        return collect(preg_split('/\s+/', trim(static::companyName())))
            ->filter()
            ->take(2)
            ->map(fn (string $word) => mb_strtoupper(mb_substr($word, 0, 1)))
            ->join('');
    }
}
DISPATCH_FILE_END_2

# ---------------------------------------------------------------- app/Support/Mail/DamageEmails.php
mkdir -p 'app/Support/Mail'
cat > 'app/Support/Mail/DamageEmails.php' <<'DISPATCH_FILE_END_3'
<?php

namespace App\Support\Mail;

use App\Mail\DamageMail;
use App\Models\AppSetting;
use App\Models\BoxPhoto;
use App\Models\Consolidator;
use App\Models\Container;
use App\Models\Invoice;
use App\Models\Invoiceissue;
use App\Models\Unmanifested;
use App\Models\Mail\DamageEmail;
use App\Models\Mail\DamageEmailSetting;
use App\Models\Mail\DamageEmailTemplate;
use App\Models\User;
use App\Support\Ai\Ai;
use App\Support\Ai\EmailLanguages;
use App\Support\Ai\IssueHelper;
use App\Support\Dev\Dev;
use Illuminate\Support\Facades\Mail;
use Illuminate\Support\Facades\Schema;
use Illuminate\Support\Facades\Storage;
use Illuminate\Support\Str;
use Throwable;

/**
 * Part 75 (board 112): a damage photo (Damaged, Wet, Open) → the Invoice issue (Part 72) → after a short wait,
 * one email per box and kind to the box's own consolidator, with the photos. Settings per consolidator:
 * auto on/off, send by itself or office checks first, written by the template or by AI.
 */
class DamageEmails
{
    public const DEFAULT_SUBJECT = 'Box {invoice} · {condition} · {container}';

    public const DEFAULT_BODY = "Good day {consolidator} team,\n\nBox {invoice} was found {condition_lower} when we {step_words} {container} at {warehouse} on {date}.\n\n{details}\n{photos}\n\nThe box is kept at the warehouse. Please reply to this email if you need more photos.\n\n{company}";

    public const PLACEHOLDERS = ['{invoice}', '{container}', '{warehouse}', '{condition}', '{note}', '{receiver}', '{taken_by}', '{date}', '{step}', '{photos}', '{details}', '{consolidator}', '{company}'];

    public const CONDITIONS = ['damaged' => 'Damaged', 'wet' => 'Wet', 'open' => 'Open'];

    /** All photos of one email together stay under Gmail's 25 MB. */
    public const MAX_BYTES = 20 * 1024 * 1024;

    public static function ready(): bool
    {
        try {
            return Schema::hasTable('damage_emails');
        } catch (Throwable) {
            return false;
        }
    }

    // ---------------------------------------------------------------- settings

    public static function wait(): int
    {
        return max(0, (int) AppSetting::get('damage_email.wait', 15));
    }

    public static function cc(): ?string
    {
        return filled($v = AppSetting::get('damage_email.cc')) ? (string) $v : null;
    }

    /** @return array<int, string> */
    public static function conditions(): array
    {
        $v = AppSetting::get('damage_email.conditions');
        $v = is_string($v) ? (json_decode($v, true) ?: explode(',', $v)) : (array) $v;
        $v = array_values(array_intersect(array_keys(self::CONDITIONS), $v));

        return $v ?: array_keys(self::CONDITIONS);
    }

    public static function settingFor(?int $consolidatorId): DamageEmailSetting
    {
        $s = $consolidatorId ? DamageEmailSetting::firstWhere('consolidator_id', $consolidatorId) : null;

        return $s ?? new DamageEmailSetting([
            'consolidator_id' => $consolidatorId, 'auto' => false, 'mode' => 'auto', 'writer' => 'template',
            'email_to' => $consolidatorId ? Consolidator::whereKey($consolidatorId)->value('email') : null,
        ]);
    }

    /** ['subject' => …, 'body' => …, 'own' => bool] */
    public static function template(?int $consolidatorId, string $kind = 'damage'): array
    {
        $q = fn () => DamageEmailTemplate::query()->when(static::kinds(), fn ($w) => $w->where('kind', $kind));
        $t = ($consolidatorId ? $q()->where('consolidator_id', $consolidatorId)->first() : null)
            ?? $q()->whereNull('consolidator_id')->first();
        [$subject, $body] = $kind === 'unmanifested' ? [self::UNM_SUBJECT, self::UNM_BODY] : [self::DEFAULT_SUBJECT, self::DEFAULT_BODY];

        return ['subject' => $t->subject ?? $subject, 'body' => $t->body ?? $body, 'own' => (bool) ($t?->consolidator_id && $t->consolidator_id === $consolidatorId)];
    }

    /** Part 78: templates have a kind (damage, unmanifested). */
    public static function kinds(): bool
    {
        static $has = null;

        return $has ??= Schema::hasColumn('damage_email_templates', 'kind');
    }

    // ---------------------------------------------------------------- Part 78 (board 117): unmanifested box

    public const UNM_SUBJECT = 'Unmanifested box {invoice} · {container}';

    public const UNM_BODY = "Good day {consolidator} team,\n\nWhile unloading container {container} at {warehouse} on {date}, we found box {invoice}. It is not on the manifest of this container.\n\n{details}\n{photos}\n\nPlease tell us the details of this box. It is kept at the warehouse.\n\n{company}";

    public static function unmanifestedOn(): bool
    {
        return (bool) AppSetting::get('damage_email.unmanifested', true);
    }

    /** Recorded in the Scan app: the email goes to the consolidator of the container. */
    public static function queueUnmanifested(Unmanifested $u): ?DamageEmail
    {
        if (! static::ready() || ! Schema::hasColumn('damage_emails', 'unmanifested_id') || ! static::unmanifestedOn()) {
            return null;
        }
        $cid = $u->consolidator_id ?: Container::query()->whereKey($u->container_id)->value('consolidator_id');
        $base = ['invoiceissue_id' => 0, 'unmanifested_id' => $u->id, 'invoice' => $u->invoice, 'consolidator_id' => $cid ?: null, 'kind' => 'unm'];
        if (! $cid) {
            return DamageEmail::create($base + ['state' => 'off', 'error' => 'No consolidator on the container']);
        }
        $s = static::settingFor((int) $cid);
        if (! $s->auto || blank($s->email_to)) {
            return DamageEmail::create($base + ['state' => 'off', 'error' => blank($s->email_to) ? 'No email for this consolidator' : 'Auto email is off']);
        }

        return DamageEmail::create($base + [
            'state' => $s->mode === 'check' ? 'check' : 'hold', 'to' => $s->email_to, 'cc' => static::cc(),
            'send_after' => now()->addMinutes(static::wait()), 'writer' => 'template',
        ]);
    }

    /** @return array<int, string> */
    public static function unmPhotos(Unmanifested $u): array
    {
        return collect((array) $u->attachment_pic)->filter(fn ($p) => is_string($p) && $p !== '' && Storage::disk('public')->exists($p))->values()->all();
    }

    public static function unmFacts(Unmanifested $u): array
    {
        $c = Container::query()->find($u->container_id);
        $cid = $u->consolidator_id ?: $c?->consolidator_id;
        $wh = $c?->warehouse_id ? (string) \App\Models\Warehouse::query()->whereKey($c->warehouse_id)->value('name') : '';
        $by = ($u->user_id ?? null) ? User::query()->find($u->user_id) : null;
        $taken = $by ? trim($by->full_name ?? $by->first_name) : null;
        $n = count(static::unmPhotos($u));

        return [
            '{invoice}' => (string) $u->invoice, '{container}' => (string) ($c?->container_no ?? '—'), '{warehouse}' => $wh ?: 'our warehouse',
            '{condition}' => 'Unmanifested', '{condition_lower}' => 'unmanifested', '{note}' => (string) ($u->remarks ?? ''), '{receiver}' => '—',
            '{taken_by}' => $taken ?: '—', '{date}' => ($u->created_at ?? now())->format('M j, Y g:i A'), '{step}' => 'Unload', '{step_words}' => 'unloaded container',
            '{photos}' => $n ? $n.' '.Str::plural('photo', $n).' attached' : 'No photo',
            '{details}' => collect(['Note' => $u->remarks, 'Scanned by' => $taken])->filter()->map(fn ($v, $k) => str_pad($k, 10).': '.$v)->join("\n"),
            '{consolidator}' => $cid ? (string) Consolidator::whereKey($cid)->value('company_name') : 'the',
            '{company}' => \App\Support\Branding::mailName(), // Part 79
        ];
    }

    public static function composeUnm(Unmanifested $u, ?int $cid): array
    {
        $t = static::template($cid, 'unmanifested');
        $f = static::unmFacts($u);

        return ['subject' => static::fill($t['subject'], $f), 'body' => static::fill($t['body'], $f), 'writer' => 'template'];
    }

    protected static function sendUnm(DamageEmail $e, ?User $by, ?array $edited): bool
    {
        $u = Unmanifested::query()->find($e->unmanifested_id);
        if (! $u) {
            $e->update(['state' => 'cancelled', 'error' => 'The unmanifested record was removed']);

            return false;
        }
        if (EmailUsage::full()) {
            $e->update(['state' => 'failed', 'error' => 'Gmail daily limit reached ('.EmailUsage::limit().'). Try again tomorrow.']);
            EmailUsage::log('damage', $e->to, null, false, ['error' => $e->error, 'consolidator_id' => $e->consolidator_id, 'invoice' => $e->invoice]);

            return false;
        }
        $msg = $edited ?? static::composeUnm($u, $e->consolidator_id);
        $all = static::unmPhotos($u);
        [$files, $left] = static::fit($all, (string) $e->invoice);
        $note = $left ? $left.' more '.Str::plural('photo', $left).' did not fit in this email. Reply and we will send them.' : null;
        try {
            Mail::to(array_map('trim', explode(',', (string) $e->to)))
                ->cc($e->cc ? array_map('trim', explode(',', $e->cc)) : [])
                ->send((new DamageMail($msg['subject'], $msg['body'], $files, $note))->withSymfonyMessage(function ($m) use ($e) {
                    $m->getHeaders()->addTextHeader('X-DS-Invoice', (string) $e->invoice);
                    if ($e->consolidator_id) {
                        $m->getHeaders()->addTextHeader('X-DS-Consolidator', (string) $e->consolidator_id);
                    }
                }));
        } catch (Throwable $ex) {
            $why = MailSettings::why($ex->getMessage(), MailSettings::mode());
            $e->update(['state' => 'failed', 'error' => Str::limit($why, 290, ''), 'user_id' => $by?->id ?? $e->user_id, 'subject' => Str::limit($msg['subject'], 250, '')]);
            EmailUsage::log('damage', $e->to, $msg['subject'], false, ['error' => $why, 'consolidator_id' => $e->consolidator_id, 'invoice' => $e->invoice]);

            return false;
        }
        $e->update(['state' => 'sent', 'sent_at' => now(), 'error' => null, 'subject' => Str::limit($msg['subject'], 250, ''), 'writer' => 'template',
            'photos' => count($files), 'photos_sent' => count($all), 'user_id' => $by?->id ?? $e->user_id]);
        if ($by) {
            Dev::log('unmanifested_email', ['invoice' => $e->invoice, 'to' => $e->to], 'done', $by);
        }

        return true;
    }

    public static function latestForUnm(int $unmanifestedId): ?DamageEmail
    {
        return static::ready() && Schema::hasColumn('damage_emails', 'unmanifested_id')
            ? DamageEmail::where('unmanifested_id', $unmanifestedId)->latest('id')->first() : null;
    }

    /** "✉️ Email to STAR in 15 min" for one email row. */
    public static function pendingLine(DamageEmail $e): ?string
    {
        if (! in_array($e->state, ['hold', 'check'], true)) {
            return $e->state === 'off' ? 'No email: '.Str::lower((string) $e->error).'.' : null;
        }
        $who = $e->consolidator_id ? (string) Consolidator::whereKey($e->consolidator_id)->value('company_name') : 'the consolidator';
        if ($e->state === 'check') {
            return '✉️ Email to '.$who.' after the office checks';
        }

        return '✉️ Email to '.$who.' in '.max(1, (int) ceil(now()->diffInSeconds($e->send_after, false) / 60)).' min';
    }

    public static function consolidatorOf(Invoiceissue $i): ?int
    {
        $inv = $i->invoice_id ? Invoice::with('consolidator:id,code', 'container:id,consolidator_id')->find($i->invoice_id) : null;

        return $inv ? ($inv->consolidator?->id ?? $inv->container?->consolidator_id) : null;
    }

    // ---------------------------------------------------------------- from a photo

    /** Called after Part 72 made or added to the issue. One email per box and kind; photos added in the wait go along. */
    public static function queue(Invoiceissue $issue, BoxPhoto $p): ?DamageEmail
    {
        if (! static::ready() || ! in_array($p->condition, static::conditions(), true)) {
            return null;
        }
        $cid = static::consolidatorOf($issue);
        $s = static::settingFor($cid);
        $rows = DamageEmail::where('invoiceissue_id', $issue->id)->orderBy('id')->get();
        $base = ['invoiceissue_id' => $issue->id, 'invoice_id' => $issue->invoice_id, 'invoice' => $issue->invoice, 'consolidator_id' => $cid];

        if (! $s->auto || blank($s->email_to)) {
            return $rows->isEmpty() ? DamageEmail::create($base + ['state' => 'off', 'error' => blank($s->email_to) ? 'No email for this consolidator' : 'Auto email is off']) : null;
        }
        if ($open = $rows->first(fn ($r) => in_array($r->state, ['hold', 'check'], true))) {
            return $open; // the new photo goes in that email
        }
        $first = $rows->where('kind', 'first')->first();
        if ($first && $first->state === 'off') {
            $first->delete(); // switched on since: this photo sends it
            $first = null;
        }
        $kind = $first && $first->state === 'sent' ? 'more' : 'first';
        if ($first && $kind === 'first' && in_array($first->state, ['failed', 'cancelled'], true)) {
            return $first; // the office decides (Try again)
        }

        return DamageEmail::create($base + [
            'kind' => $kind, 'state' => $s->mode === 'check' ? 'check' : 'hold', 'to' => $s->email_to, 'cc' => static::cc(),
            'send_after' => now()->addMinutes(static::wait()), 'writer' => $s->writer,
        ]);
    }

    // ---------------------------------------------------------------- the email

    /** @return array<int, string> public-disk paths of the issue photos */
    public static function photosOf(Invoiceissue $i): array
    {
        return collect((array) $i->attachment_pic)->filter(fn ($p) => is_string($p) && $p !== '' && Storage::disk('public')->exists($p))->values()->all();
    }

    /** The facts the template and the AI use. */
    public static function facts(Invoiceissue $i): array
    {
        $inv = $i->invoice_id ? Invoice::find($i->invoice_id) : null;
        $p = $i->invoice_id ? BoxPhoto::where('invoice_id', $i->invoice_id)->whereIn('condition', array_keys(self::CONDITIONS))->latest('id')->first() : null;
        $cid = static::consolidatorOf($i);
        $cond = $p ? (BoxPhoto::CONDITIONS[$p->condition] ?? ucfirst((string) $p->condition)) : ($i->boxissue?->issue_type ?? 'Damaged');
        $container = $p?->container?->container_no ?? ($i->container_id ? Container::whereKey($i->container_id)->value('container_no') : null);
        $step = $p ? (BoxPhoto::SHORT[$p->step] ?? $p->step) : 'Check';
        $receiver = trim(($inv->receiver_name ?? '').($inv?->receiver_city ? ' · '.$inv->receiver_city : ''));
        $taken = $p?->user ? trim($p->user->full_name ?? $p->user->first_name) : null;
        $photos = count(static::photosOf($i));

        return [
            '{invoice}' => (string) $i->invoice, '{container}' => $container ?: ($p ? $p->reference() : '—'), '{warehouse}' => $p?->place() ?: ($inv?->warehouse?->name ?? 'our warehouse'),
            '{condition}' => $cond, '{condition_lower}' => Str::lower($cond), '{note}' => (string) ($p->note ?? ''), '{receiver}' => $receiver ?: '—',
            '{taken_by}' => $taken ?: '—', '{date}' => ($p?->taken_at ?? $i->created_at ?? now())->format('M j, Y g:i A'), '{step}' => $step,
            '{step_words}' => match ($p?->step) { 'unload' => 'unloaded container', 'load', 'hub_load', 'wh_load' => 'loaded it for trip', 'return' => 'got it back from', default => 'checked it at' },
            '{photos}' => $photos ? $photos.' '.Str::plural('photo', $photos).' attached' : 'No photo',
            '{details}' => collect(['Receiver' => $receiver, 'Condition' => $cond.($p?->note ? ' · “'.$p->note.'”' : ''), 'Taken by' => $taken, 'Step' => $step])
                ->filter()->map(fn ($v, $k) => str_pad($k, 10).': '.$v)->join("\n"),
            '{consolidator}' => $cid ? (string) Consolidator::whereKey($cid)->value('company_name') : 'the',
            '{company}' => \App\Support\Branding::mailName(), // Part 79
        ];
    }

    public static function fill(string $text, array $facts): string
    {
        return strtr($text, $facts);
    }

    /** ['subject', 'body', 'writer'] — AI when chosen and available, else the template. */
    public static function compose(Invoiceissue $i, ?int $cid, string $kind = 'first', ?string $writer = null): array
    {
        $facts = static::facts($i);
        $t = static::template($cid);
        $out = ['subject' => static::fill($t['subject'], $facts), 'body' => static::fill($t['body'], $facts), 'writer' => 'template'];
        if (($writer ?? static::settingFor($cid)->writer) === 'ai' && Ai::switchedOn('issues')) {
            try {
                $d = IssueHelper::draft($i, EmailLanguages::for($cid));
                if (filled($d['subject'] ?? null) && filled($d['body'] ?? null)) {
                    $out = ['subject' => $d['subject'], 'body' => $d['body'], 'writer' => 'ai'];
                }
            } catch (Throwable $e) {
                report($e); // the template goes out instead
            }
        }
        if ($kind === 'more') {
            $out['subject'] = 'More photos · '.$out['subject'];
            $out['body'] = 'More photos of box '.$i->invoice.", taken after our first email.\n\n".static::fill('{details}', $facts)."\n\n".static::fill('{company}', $facts);
        }

        return $out;
    }

    // ---------------------------------------------------------------- sending

    /** The scheduler: send the emails whose wait is over. */
    public static function sendDue(int $max = 40): int
    {
        if (! static::ready()) {
            return 0;
        }
        $n = 0;
        foreach (DamageEmail::where('state', 'hold')->where('send_after', '<=', now())->orderBy('send_after')->limit($max)->get() as $e) {
            $n += static::send($e) ? 1 : 0;
        }

        return $n;
    }

    /** Send one now (the scheduler, "Send now", "Review & send", "Try again"). Never throws. */
    public static function send(DamageEmail $e, ?User $by = null, ?array $edited = null): bool
    {
        if (in_array($e->state, ['sent', 'cancelled'], true)) {
            return false;
        }
        if ($e->unmanifested_id ?? null) {
            return static::sendUnm($e, $by, $edited); // Part 78
        }
        $issue = Invoiceissue::find($e->invoiceissue_id);
        if (! $issue) {
            $e->update(['state' => 'cancelled', 'error' => 'The issue was removed']);

            return false;
        }
        $last = $issue->invoice_id ? BoxPhoto::where('invoice_id', $issue->invoice_id)->whereNotNull('condition')->where('step', '!=', 'chat')->latest('id')->value('condition') : null;
        if ($last === 'good' && ! $by) {
            $e->update(['state' => 'cancelled', 'error' => 'The box was marked Good']);

            return false;
        }
        if (EmailUsage::full()) {
            $e->update(['state' => 'failed', 'error' => 'Gmail daily limit reached ('.EmailUsage::limit().'). Try again tomorrow.']);
            EmailUsage::log('damage', $e->to, null, false, ['error' => $e->error, 'consolidator_id' => $e->consolidator_id, 'invoice' => $e->invoice]);

            return false;
        }
        $msg = $edited ?? static::compose($issue, $e->consolidator_id, $e->kind, $e->writer);
        $all = static::photosOf($issue);
        $new = $e->kind === 'more' ? array_slice($all, (int) DamageEmail::where('invoiceissue_id', $issue->id)->where('state', 'sent')->max('photos_sent')) : $all;
        [$paths, $left] = static::fit($new, (string) $e->invoice);
        $note = $left ? $left.' more '.Str::plural('photo', $left).' did not fit in this email. Reply and we will send them.' : null;
        try {
            Mail::to(array_map('trim', explode(',', (string) $e->to)))
                ->cc($e->cc ? array_map('trim', explode(',', $e->cc)) : [])
                ->send((new DamageMail($msg['subject'], $msg['body'], $paths, $note))->withSymfonyMessage(function ($m) use ($e) {
                    $m->getHeaders()->addTextHeader('X-DS-Invoice', (string) $e->invoice);
                    if ($e->consolidator_id) {
                        $m->getHeaders()->addTextHeader('X-DS-Consolidator', (string) $e->consolidator_id);
                    }
                }));
        } catch (Throwable $ex) {
            $why = MailSettings::why($ex->getMessage(), MailSettings::mode());
            $e->update(['state' => 'failed', 'error' => Str::limit($why, 290, ''), 'user_id' => $by?->id ?? $e->user_id, 'subject' => Str::limit($msg['subject'], 250, '')]);
            EmailUsage::log('damage', $e->to, $msg['subject'], false, ['error' => $why, 'consolidator_id' => $e->consolidator_id, 'invoice' => $e->invoice]);

            return false;
        }
        $e->update([
            'state' => 'sent', 'sent_at' => now(), 'error' => null, 'subject' => Str::limit($msg['subject'], 250, ''), 'writer' => $msg['writer'] ?? 'template',
            'photos' => count($paths), 'photos_sent' => count($all), 'user_id' => $by?->id ?? $e->user_id,
        ]);
        if ($by) {
            Dev::log('damage_email', ['invoice' => $e->invoice, 'to' => $e->to], 'done', $by);
        }

        return true;
    }

    /**
     * The photo files themselves (the public disk may live in R2, so no local path): name and bytes.
     *
     * @return array{0: array<int, array{name: string, data: string}>, 1: int} the photos that fit, and how many did not
     */
    public static function fit(array $paths, string $invoice = 'box'): array
    {
        $out = [];
        $bytes = 0;
        foreach (array_values($paths) as $n => $p) {
            try {
                $data = (string) Storage::disk('public')->get($p);
            } catch (Throwable) {
                continue;
            }
            if ($data === '' || $bytes + strlen($data) > self::MAX_BYTES) {
                if ($data !== '') {
                    break;
                }

                continue;
            }
            $bytes += strlen($data);
            $ext = strtolower(pathinfo($p, PATHINFO_EXTENSION)) ?: 'jpg';
            $out[] = ['name' => $invoice.'-'.($n + 1).'.'.$ext, 'data' => $data];
        }

        return [$out, count($paths) - count($out)];
    }

    public static function cancel(DamageEmail $e, ?User $by): void
    {
        if (in_array($e->state, ['hold', 'check', 'failed'], true)) {
            $e->update(['state' => 'cancelled', 'user_id' => $by?->id, 'error' => 'Cancelled'.($by ? ' by '.$by->first_name : '')]);
        }
    }

    // ---------------------------------------------------------------- shown in the office and the Scan app

    public static function latestFor(int $issueId): ?DamageEmail
    {
        return static::ready() ? DamageEmail::where('invoiceissue_id', $issueId)->latest('id')->first() : null;
    }

    /** [text, color] for the Invoice issues "Email" column. */
    public static function label(?DamageEmail $e): ?array
    {
        if (! $e) {
            return null;
        }
        $who = $e->consolidator_id ? (string) Consolidator::whereKey($e->consolidator_id)->value('company_name') : '';

        return match ($e->state) {
            'hold' => ['✉️ Sends '.$e->send_after?->format('g:i A'), 'info'],
            'check' => ['Office checks first', 'warning'],
            'sent' => ['✓ Emailed '.$who.' '.$e->sent_at?->format('g:i A').($e->kind === 'more' ? ' · more photos' : ''), 'success'],
            'failed' => ['✗ Not sent · '.Str::limit((string) $e->error, 40), 'danger'],
            'cancelled' => ['Cancelled', 'gray'],
            'off' => [$e->consolidator_id ? 'Auto email off'.($who ? ' · '.$who : '') : (string) ($e->error ?: 'Auto email off'), 'gray'],
            default => null,
        };
    }

    /** For the Scan app line: "✉️ Email to STAR in 15 min". */
    public static function pendingFor(int $invoiceId): ?string
    {
        if (! static::ready()) {
            return null;
        }
        $e = DamageEmail::where('invoice_id', $invoiceId)->whereIn('state', ['hold', 'check'])->where('created_at', '>=', now()->subDay())->latest('id')->first();
        if (! $e) {
            return null;
        }
        $who = $e->consolidator_id ? (string) Consolidator::whereKey($e->consolidator_id)->value('company_name') : 'the consolidator';
        if ($e->state === 'check') {
            return '✉️ Email to '.$who.' after the office checks';
        }
        $min = max(1, (int) ceil(now()->diffInSeconds($e->send_after, false) / 60));

        return '✉️ Email to '.$who.' in '.$min.' min';
    }
}
DISPATCH_FILE_END_3

# ---------------------------------------------------------------- app/Support/Mail/MailSettings.php
mkdir -p 'app/Support/Mail'
cat > 'app/Support/Mail/MailSettings.php' <<'DISPATCH_FILE_END_4'
<?php

namespace App\Support\Mail;

use App\Models\Mail\MailSetting;
use App\Models\Mail\MailTest;
use App\Models\User;
use App\Support\Dev\Dev;
use Illuminate\Support\Facades\Cache;
use Illuminate\Support\Facades\Mail;
use Illuminate\Support\Facades\Schema;
use Illuminate\Support\Str;
use Throwable;

/**
 * Part 74 (board 111): Dev panel › Email. Gmail, another mail server (SMTP), or the server .env as before.
 * The chosen setting is put into the mail config when mail is first used, so every email (Box issues,
 * AI helper "Send email", password resets) goes out the same way.
 */
class MailSettings
{
    public const MODES = ['gmail' => '📧 Gmail', 'smtp' => '🖧 Other mail server (SMTP)', 'env' => '📄 Server .env (as now)'];

    protected static ?MailSetting $memo = null;

    public static function ready(): bool
    {
        try {
            return Schema::hasTable('mail_settings');
        } catch (Throwable) {
            return false;
        }
    }

    public static function current(): ?MailSetting
    {
        if (static::$memo) {
            return static::$memo;
        }
        if (! static::ready()) {
            return null;
        }
        $id = Cache::remember('mail.settings.id', 300, fn () => (int) MailSetting::query()->value('id'));

        return static::$memo = $id ? MailSetting::find($id) : null;
    }

    public static function forget(): void
    {
        static::$memo = null;
        Cache::forget('mail.settings.id');
    }

    public static function mode(): string
    {
        $m = static::current()?->mode;

        return isset(self::MODES[$m]) ? $m : 'env';
    }

    /** Put the saved setting into the mail config. Nothing changes for "env". */
    public static function apply(?MailSetting $s = null): void
    {
        $s ??= static::current();
        if (! $s || ! in_array($s->mode, ['gmail', 'smtp'], true) || blank($s->username)) {
            return;
        }
        $gmail = $s->mode === 'gmail';
        $enc = $gmail ? 'tls' : ($s->encryption ?: 'tls');
        $port = $gmail ? 587 : ((int) $s->port ?: ($enc === 'ssl' ? 465 : 587));
        config([
            'mail.default' => 'smtp',
            'mail.mailers.smtp.transport' => 'smtp',
            'mail.mailers.smtp.url' => null,
            'mail.mailers.smtp.host' => $gmail ? 'smtp.gmail.com' : $s->host,
            'mail.mailers.smtp.port' => $port,
            'mail.mailers.smtp.scheme' => $enc === 'ssl' ? 'smtps' : 'smtp',
            'mail.mailers.smtp.username' => $s->username,
            'mail.mailers.smtp.password' => $s->password,
            'mail.mailers.smtp.timeout' => 20,
            'mail.from.address' => $gmail ? $s->username : ($s->from_address ?: $s->username),
            'mail.from.name' => \App\Support\Branding::mailName($s->from_name), // Part 79: Company info name when not set
        ]);
    }

    /** ['ok' => bool, 'title' => …, 'why' => …] for the status box. */
    public static function status(): array
    {
        $mode = static::mode();
        $mailer = $mode === 'env' ? config('mail.default') : 'smtp';
        $last = static::ready() && Schema::hasTable('mail_tests') ? MailTest::latest('id')->first() : null;
        if ($mode === 'env' && in_array($mailer, ['log', 'array'], true)) {
            return ['ok' => false, 'title' => 'Not sending.', 'why' => 'The server .env says MAIL_MAILER='.$mailer.': emails are only written to the log file.', 'last' => $last];
        }
        if ($mode !== 'env' && blank(static::current()?->password)) {
            return ['ok' => false, 'title' => 'Not ready.', 'why' => 'The password is missing. Type it below and save.', 'last' => $last];
        }
        if ($last && ! $last->ok && $last->mode === $mode) {
            return ['ok' => false, 'title' => 'Last test failed.', 'why' => $last->message, 'last' => $last];
        }
        $who = $mode === 'env' ? 'the server .env ('.$mailer.')' : (self::MODES[$mode].' · '.static::current()->username);

        return ['ok' => true, 'title' => 'Sending with '.preg_replace('/^\S+ /u', '', $who), 'why' => $last ? 'Last test '.$last->created_at->format('g:i A').($last->ok ? ' ✓' : ' ✗') : 'No test yet. Send one below.', 'last' => $last];
    }

    /** Save from the page. A blank password keeps the saved one. */
    public static function save(array $d, ?User $by = null): MailSetting
    {
        $s = MailSetting::query()->first() ?? new MailSetting;
        $mode = isset(self::MODES[$d['mode'] ?? '']) ? $d['mode'] : 'env';
        $s->fill([
            'mode' => $mode,
            'host' => $mode === 'gmail' ? 'smtp.gmail.com' : (Str::squish((string) ($d['host'] ?? '')) ?: null),
            'port' => $mode === 'gmail' ? 587 : ((int) ($d['port'] ?? 0) ?: null),
            'encryption' => $mode === 'gmail' ? 'tls' : (in_array($d['encryption'] ?? '', ['tls', 'ssl', 'none'], true) ? $d['encryption'] : 'tls'),
            'username' => Str::squish((string) ($d['username'] ?? '')) ?: null,
            'from_address' => Str::squish((string) ($d['from_address'] ?? '')) ?: null,
            'from_name' => Str::squish((string) ($d['from_name'] ?? '')) ?: null,
            'updated_by' => $by?->getKey(),
        ]);
        if (filled($d['password'] ?? null)) {
            // Gmail shows the App password in groups of 4: the spaces are not part of it
            $s->password = $mode === 'gmail' ? preg_replace('/\s+/', '', $d['password']) : $d['password'];
        }
        $s->save();
        static::forget();
        Dev::log('mail_saved', ['mode' => $mode, 'user' => $s->username], 'done', $by);

        return $s;
    }

    /** Send one test email now, with the saved setting. Never throws. */
    public static function test(string $to, ?User $by = null): MailTest
    {
        $mode = static::mode();
        $t0 = microtime(true);
        try {
            app('mail.manager')->forgetMailers();
            static::apply();
            if ($mode === 'env' && in_array(config('mail.default'), ['log', 'array'], true)) {
                throw new \RuntimeException('mailer-log');
            }
            Mail::raw("Test email from ".config('app.name')." (Dev panel › Email).\n\nSent with: ".self::MODES[$mode]."\nTime: ".now()->format('M j, Y g:i A')."\n\nIf you can read this, email is working.", function ($m) use ($to) {
                $m->to($to)->subject('Test email · '.config('app.name'));
                $m->getHeaders()->addTextHeader('X-DS-Kind', 'test');
            });
            $ok = true;
            $msg = 'Sent. Look in Inbox or Spam.';
        } catch (Throwable $e) {
            $ok = false;
            $msg = static::why($e->getMessage(), $mode);
            EmailUsage::log('test', $to, 'Test email', false, ['error' => $msg]);
        }
        $row = MailTest::create(['user_id' => $by?->getKey(), 'to' => $to, 'mode' => $mode, 'ok' => $ok, 'ms' => (int) round((microtime(true) - $t0) * 1000), 'message' => Str::limit($msg, 500)]);
        Dev::log('mail_test', ['to' => $to, 'mode' => $mode, 'ok' => $ok], $ok ? 'done' : 'failed', $by);

        return $row;
    }

    /** The mail server's answer in plain words. */
    public static function why(string $raw, string $mode): string
    {
        $r = Str::lower($raw);
        $gmail = $mode === 'gmail';

        return match (true) {
            $raw === 'mailer-log' => 'Not sent: mailer is "log" (written to the log only). Choose Gmail or another mail server.',
            str_contains($r, 'username and password not accepted') || str_contains($r, '535') => ($gmail ? 'Gmail said: username and password not accepted. Use an App password, not the Gmail password. Turn on 2-Step Verification first.' : 'The mail server did not accept the username or password.'),
            str_contains($r, 'application-specific password required') || str_contains($r, '534') => 'Gmail wants an App password. Turn on 2-Step Verification, then make an App password.',
            str_contains($r, 'timed out') || str_contains($r, 'timeout') => 'The mail server did not answer. The server may block port '.($gmail ? '587' : 'this port').', or the host is wrong.',
            str_contains($r, 'connection refused') || str_contains($r, 'could not be established') || str_contains($r, 'getaddrinfo') || str_contains($r, 'name or service not known') => 'Could not reach the mail server. Check the host and port.',
            str_contains($r, 'certificate') || str_contains($r, 'ssl') || str_contains($r, 'tls') => 'Secure connection failed. Try TLS with port 587, or SSL with port 465.',
            str_contains($r, 'daily') || str_contains($r, 'limit') || str_contains($r, '550 5.4.5') => 'The daily sending limit was reached. Try again tomorrow.',
            str_contains($r, 'rfc') || str_contains($r, 'address') => 'The email address looks wrong.',
            default => 'Not sent: '.Str::limit(Str::squish($raw), 200),
        };
    }
}
DISPATCH_FILE_END_4

# ---------------------------------------------------------------- resources/views/mail/aging-summary.blade.php
mkdir -p 'resources/views/mail'
cat > 'resources/views/mail/aging-summary.blade.php' <<'DISPATCH_FILE_END_5'
<div style="font-family: Arial, sans-serif; font-size: 14px; color: #0e2433; line-height: 1.55; max-width: 600px">
    <p>Good morning{{ $name ? ', '.$name : '' }},</p>
    <table style="border-collapse: separate; border-spacing: 8px 0; margin: 0 -8px 12px">
        <tr>
            <td style="padding: 12px 14px; border-radius: 10px; background: #fde8e6"><b style="font-size: 22px; color: #b3261e">{{ $sum['late'] }}</b><br><span style="font-size: 12px">late now</span></td>
            <td style="padding: 12px 14px; border-radius: 10px; background: #fff1d6"><b style="font-size: 22px; color: #9a6400">{{ $sum['tomorrow'] }}</b><br><span style="font-size: 12px">late tomorrow</span></td>
            <td style="padding: 12px 14px; border-radius: 10px; background: #e5f6ee"><b style="font-size: 22px; color: #17895e">{{ $sum['onTime'] !== null ? $sum['onTime'].'%' : '—' }}</b><br><span style="font-size: 12px">on time (30 days)</span></td>
        </tr>
    </table>
    @if ($advice)
        <p style="margin: 0 0 4px"><b>What to do today</b></p>
        <ol style="margin: 0 0 12px; padding-left: 20px">
            @foreach ($advice as $a)<li>{{ $a['t'] }} <b>{{ $a['act'] }}</b></li>@endforeach
        </ol>
    @endif
    @if ($sum['oldest'])
        <p style="color: #5b6b78">Oldest box: <b style="color: #0e2433">{{ $sum['oldest']['invoice'] }}</b> ({{ $sum['oldest']['name'] }}, {{ $sum['oldest']['place'] }}), {{ $sum['oldest']['total'] }} days since unload.</p>
    @endif
    <p><a href="{{ $url }}" style="display: inline-block; padding: 10px 16px; border-radius: 8px; background: #0e2433; color: #fff; text-decoration: none; font-weight: bold">Open Box aging</a></p>
    <p style="font-size: 12px; color: #8a99a5">{{ \App\Support\Branding::companyName() }} · you get this because Box aging emails are on in Admin → Settings → Aging limits.</p>
</div>
DISPATCH_FILE_END_5

# ---------------------------------------------------------------- resources/views/mail/box-photos.blade.php
mkdir -p 'resources/views/mail'
cat > 'resources/views/mail/box-photos.blade.php' <<'DISPATCH_FILE_END_6'
<div style="font-family: Arial, sans-serif; font-size: 14px; color: #0e2433; line-height: 1.5">
    {!! nl2br(e($body)) !!}
    <table style="margin-top: 16px; border-collapse: collapse; font-size: 13px">
        <tr style="background: #f3f5f7"><th style="text-align: left; padding: 6px 10px">Photo</th><th style="text-align: left; padding: 6px 10px">Invoice</th><th style="text-align: left; padding: 6px 10px">Where</th><th style="text-align: left; padding: 6px 10px">Condition</th><th style="text-align: left; padding: 6px 10px">Date</th></tr>
        @foreach ($photos as $p)
            <tr>
                <td style="padding: 6px 10px; border-top: 1px solid #eef1f4">{{ $p['name'] }}</td>
                <td style="padding: 6px 10px; border-top: 1px solid #eef1f4">{{ $p['invoice'] ?? 'Batch' }}</td>
                <td style="padding: 6px 10px; border-top: 1px solid #eef1f4">{{ $p['label'] }} · {{ $p['ref'] }}</td>
                <td style="padding: 6px 10px; border-top: 1px solid #eef1f4">{{ \App\Models\BoxPhoto::CONDITIONS[$p['condition']] ?? '—' }}{{ $p['note'] ? ' — '.$p['note'] : '' }}</td>
                <td style="padding: 6px 10px; border-top: 1px solid #eef1f4">{{ $p['at']?->format('d M Y g:i A') }}</td>
            </tr>
        @endforeach
    </table>
    @if ($senderName)
        <p style="margin-top: 16px">— {{ $senderName }}, {{ \App\Support\Branding::companyName() }}</p>
    @endif
</div>
DISPATCH_FILE_END_6

# ---------------------------------------------------------------- tests/Feature/SenderNamePart79Test.php
mkdir -p 'tests/Feature'
cat > 'tests/Feature/SenderNamePart79Test.php' <<'DISPATCH_FILE_END_7'
<?php

use App\Models\Companyprofile;
use App\Support\Branding;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Illuminate\Mail\Events\MessageSent;
use Illuminate\Support\Facades\Event;
use Illuminate\Support\Facades\Mail;

uses(RefreshDatabase::class);

beforeEach(function () {
    Companyprofile::create([
        'company_name' => 'iCargo Xpress', 'company_address' => '1 Main St', 'company_barangay' => 'Poblacion', 'company_city' => 'Makati',
        'company_province' => 'Metro Manila', 'company_zipcode' => '1200', 'company_email' => 'info@example.com',
        'company_mobile_no' => '09171112222', 'company_office_no' => '0281112222',
    ]);
});

it('uses the Company info name when the sender name is still Laravel or empty', function () {
    config(['mail.from.name' => 'Laravel']);
    expect(Branding::mailName())->toBe('iCargo Xpress')
        ->and(Branding::mailName(''))->toBe('iCargo Xpress')
        ->and(Branding::mailName('Cavite Dispatch'))->toBe('Cavite Dispatch');
});

it('sends no email as "Laravel"', function () {
    config(['mail.default' => 'array', 'mail.from.name' => 'Laravel', 'mail.from.address' => 'noreply@example.com']);
    $seen = null;
    Event::listen(MessageSent::class, function (MessageSent $e) use (&$seen) {
        $seen = $e->message->getFrom()[0];
    });

    Mail::raw('hello', fn ($m) => $m->to('a@example.com')->subject('Test'));

    expect($seen->getName())->toBe('iCargo Xpress')->and($seen->getAddress())->toBe('noreply@example.com');
});

it('keeps a sender name that was set on purpose', function () {
    config(['mail.default' => 'array', 'mail.from.name' => 'Cavite Dispatch', 'mail.from.address' => 'noreply@example.com']);
    $seen = null;
    Event::listen(MessageSent::class, function (MessageSent $e) use (&$seen) {
        $seen = $e->message->getFrom()[0];
    });

    Mail::raw('hello', fn ($m) => $m->to('a@example.com')->subject('Test'));

    expect($seen->getName())->toBe('Cavite Dispatch');
});
DISPATCH_FILE_END_7

echo "▶ Clearing caches"
php artisan optimize:clear
php artisan queue:restart >/dev/null 2>&1 || true   # the worker picks up the new code

echo "▶ Running the tests"
php artisan test --filter="SenderNamePart79Test|DamageEmailsPart75Test|EmailSettings|MailSettings" || echo "Some tests failed — send the red text for help."

echo
echo "✓ Done. Backup: $BACKUP"
