#!/usr/bin/env bash
#
# Dispatch System — Part 49 · Developer panel (/dev), System off, Setup guide, Health, Database refresh
# Only the files changed in this step; the rest of your project is left as it is.
#
#   cd ~/Desktop/Project/DispatchSystem
#   bash ~/Desktop/Project/part49-developer-panel.sh

set -euo pipefail
[ -f artisan ] || { echo "Run this from inside your DispatchSystem project folder (the one with 'artisan')."; exit 1; }

STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP="../DispatchSystem-backup-$STAMP.tar.gz"
echo "▶ Backing up the project to $BACKUP"
tar -czf "$BACKUP" --exclude=vendor --exclude=node_modules --exclude=storage/logs .

echo "▶ Writing 36 files"

# ---------------------------------------------------------------- app/Console/Commands/DevGrant.php
mkdir -p 'app/Console/Commands'
cat > 'app/Console/Commands/DevGrant.php' <<'DISPATCH_FILE_END_0'
<?php

namespace App\Console\Commands;

use App\Models\Panelcategory;
use App\Models\User;
use App\Support\Dev\Dev;
use Illuminate\Console\Command;
use Illuminate\Support\Facades\Hash;
use Illuminate\Support\Str;

/**
 * Part 49: the only way to make a developer account (never from Admin › Users).
 *   php artisan dev:grant you@email.com          an existing account becomes a developer
 *   php artisan dev:grant dev@email.com --new    a new hidden account (named "Developer")
 *   php artisan dev:grant you@email.com --revoke
 */
class DevGrant extends Command
{
    protected $signature = 'dev:grant {email} {--new : make a new account} {--revoke : take the developer access away}';

    protected $description = 'Give (or take away) access to the Developer panel at /dev';

    public function handle(): int
    {
        if (! Dev::ready()) {
            $this->error('Run php artisan migrate first.');

            return self::FAILURE;
        }
        $email = strtolower(trim($this->argument('email')));
        $u = User::where('email', $email)->first();
        if ($this->option('revoke')) {
            if (! $u) {
                $this->error("No account {$email}.");

                return self::FAILURE;
            }
            $u->forceFill(['is_developer' => false])->save();
            Dev::log('dev_revoke', ['email' => $email], 'done', null);
            $this->info("{$email} is no longer a developer.");

            return self::SUCCESS;
        }
        if (! $u && ! $this->option('new')) {
            $this->error("No account {$email}. Add --new to make one.");

            return self::FAILURE;
        }
        $password = null;
        if (! $u) {
            // copy the office fields every account needs (company, hub, position) from the first office admin
            $base = User::where('is_admin', true)->whereHas('panelcategory', fn ($q) => $q->where('code', 'adm'))->orderBy('id')->first() ?? User::orderBy('id')->firstOrFail();
            $password = Str::password(16, symbols: false);
            $u = $base->replicate(['email', 'password', 'remember_token', 'profile_picture', 'mobile_number', 'tracking_consent_at']);
            $u->forceFill(['first_name' => 'Developer', 'middle_name' => null, 'last_name' => '', 'email' => $email, 'password' => Hash::make($password),
                'is_admin' => true, 'is_active' => true, 'is_crew' => false, 'is_assigned' => false,
                'panelcategory_id' => Panelcategory::where('code', 'adm')->value('id') ?? $base->panelcategory_id])->save();
        }
        $u->forceFill(['is_developer' => true, 'is_active' => true])->save();
        Dev::log('dev_grant', ['email' => $email, 'new' => (bool) $password], 'done', null);
        $this->info("{$email} is a developer. Open /dev to sign in.");
        if ($password) {
            $this->warn("Password (shown once, change it after you sign in): {$password}");
        }

        return self::SUCCESS;
    }
}
DISPATCH_FILE_END_0

# ---------------------------------------------------------------- app/Console/Commands/DevRefresh.php
mkdir -p 'app/Console/Commands'
cat > 'app/Console/Commands/DevRefresh.php' <<'DISPATCH_FILE_END_1'
<?php

namespace App\Console\Commands;

use App\Models\DevEvent;
use App\Support\Dev\DbRefresh;
use Illuminate\Console\Command;

/**
 * Part 49 (board 92 v2): copy the old system's database into this one. Same as Developer panel › Database refresh.
 *   bash refresh-db.sh                 test refresh, settings kept
 *   bash refresh-db.sh --no-settings   test refresh, everything replaced
 *   bash refresh-db.sh --final         the last refresh at go-live (then it is locked)
 */
class DevRefresh extends Command
{
    protected $signature = 'dev:refresh {--event= : run a refresh started from the Developer panel} {--no-settings : do not keep the settings of the new system} {--final : the last refresh (go-live), locks it after} {--yes : do not ask}';

    protected $description = 'Copy the old database (warehouse) into this system\'s database (warehouse2)';

    public function handle(): int
    {
        if (! DbRefresh::supported()) {
            $this->error('Database refresh needs MySQL/MariaDB and mysqldump on this server.');
            if ($id = $this->option('event')) {
                DevEvent::whereKey((int) $id)->where('status', 'running')->update(['status' => 'failed', 'data' => json_encode(['error' => 'Walang mysqldump o hindi MySQL ang database ng server.'])]);
            }

            return self::FAILURE;
        }
        if ($id = $this->option('event')) {
            $e = DevEvent::find((int) $id);
            if (! $e || $e->status !== 'running') {
                return self::FAILURE;
            }
        } else {
            $src = DbRefresh::source();
            if (! $src) {
                $this->error('No old site found next to this one (a folder with .env, artisan and an invoices table).');

                return self::FAILURE;
            }
            $dst = DbRefresh::target();
            $this->line("Old (only read): <info>{$src['db']}</info> · {$src['site']}");
            $this->line("This system:     <info>{$dst['db']}</info> · {$dst['site']}");
            foreach (DbRefresh::compare($src) as $k => $r) {
                $this->line(sprintf('  %-12s old %-10s new %s', DbRefresh::COMPARE[$k] ?? $k, $r['a'] ?? '—', $r['b'] ?? '—'));
            }
            $this->warn('Everything in '.$dst['db'].' is replaced by a copy of '.$src['db'].($this->option('no-settings') ? '.' : ' (settings of the new system are kept).').' A backup is made first.');
            if (! $this->option('yes') && ! $this->confirm('Refresh now?')) {
                return self::SUCCESS;
            }
            try {
                $e = DbRefresh::start(! $this->option('no-settings'), (bool) $this->option('final'), null);
            } catch (\Throwable $ex) {
                $this->error($ex->getMessage());

                return self::FAILURE;
            }
        }
        $e = DbRefresh::run($e, fn ($k, $note) => $k === 'error' ? $this->error('✗ '.$note) : $this->line('✓ '.(DbRefresh::STEPS[$k][0] ?? $k).($note ? ' · '.$note : '')));
        $this->line(match ($e->status) {
            'done' => '<info>Done.</info>',
            'rolled_back' => '<comment>Not done: the database was put back as it was.</comment>',
            default => '<error>Failed. Send the red text.</error>',
        });

        return $e->status === 'done' ? self::SUCCESS : self::FAILURE;
    }
}
DISPATCH_FILE_END_1

# ---------------------------------------------------------------- app/Console/Commands/DevResetPassword.php
mkdir -p 'app/Console/Commands'
cat > 'app/Console/Commands/DevResetPassword.php' <<'DISPATCH_FILE_END_2'
<?php

namespace App\Console\Commands;

use App\Models\User;
use App\Support\Dev\Dev;
use Illuminate\Console\Command;
use Illuminate\Support\Facades\Hash;
use Illuminate\Support\Str;

/** Part 49: a developer who lost the password (the office cannot reset it from Admin). */
class DevResetPassword extends Command
{
    protected $signature = 'dev:reset-password {email}';

    protected $description = 'New password for a developer account (shown once)';

    public function handle(): int
    {
        $u = User::where('email', strtolower(trim($this->argument('email'))))->first();
        if (! $u || ! Dev::is($u)) {
            $this->error('That is not a developer account.');

            return self::FAILURE;
        }
        $password = Str::password(16, symbols: false);
        $u->forceFill(['password' => Hash::make($password), 'remember_token' => null])->save();
        Dev::log('dev_password', ['email' => $u->email], 'done', null);
        $this->warn("New password (shown once): {$password}");

        return self::SUCCESS;
    }
}
DISPATCH_FILE_END_2

# ---------------------------------------------------------------- app/Console/Commands/SystemOnOff.php
mkdir -p 'app/Console/Commands'
cat > 'app/Console/Commands/SystemOnOff.php' <<'DISPATCH_FILE_END_3'
<?php

namespace App\Console\Commands;

use App\Support\Dev\SystemSwitch;
use Illuminate\Console\Command;

/** Part 49: turn the whole system on again from the server, when /dev cannot be opened. */
class SystemOnOff extends Command
{
    protected $signature = 'system:on {--status : only show whether it is on or off}';

    protected $description = 'Turn the whole system on again (the switch of Developer panel › System status)';

    public function handle(): int
    {
        $s = SystemSwitch::state();
        if ($this->option('status')) {
            $this->info('System: '.['on' => 'ON (normal)', 'off' => 'OFF', 'pending' => 'turning off after today\'s trips'][$s['mode']] ?? $s['mode']);

            return self::SUCCESS;
        }
        SystemSwitch::turnOn(null, 'Binuksan mula sa server (system:on)');
        $this->info('The system is on again.');

        return self::SUCCESS;
    }
}
DISPATCH_FILE_END_3

# ---------------------------------------------------------------- app/Filament/Auth/DevLogin.php
mkdir -p 'app/Filament/Auth'
cat > 'app/Filament/Auth/DevLogin.php' <<'DISPATCH_FILE_END_4'
<?php

namespace App\Filament\Auth;

class DevLogin extends BrandedLogin
{
    protected string $view = 'filament.auth.login-dev';

    public function panelLabel(): string
    {
        return 'Developer';
    }
}
DISPATCH_FILE_END_4

# ---------------------------------------------------------------- app/Filament/Dev/Concerns/DevOnly.php
mkdir -p 'app/Filament/Dev/Concerns'
cat > 'app/Filament/Dev/Concerns/DevOnly.php' <<'DISPATCH_FILE_END_5'
<?php

namespace App\Filament\Dev\Concerns;

use App\Support\Dev\Dev;
use Illuminate\Support\Facades\Auth;

/** Part 49: every page of the Developer panel is for developers only. */
trait DevOnly
{
    public static function canAccess(): bool
    {
        return Dev::is(Auth::user());
    }
}
DISPATCH_FILE_END_5

# ---------------------------------------------------------------- app/Filament/Dev/Pages/DatabaseRefresh.php
mkdir -p 'app/Filament/Dev/Pages'
cat > 'app/Filament/Dev/Pages/DatabaseRefresh.php' <<'DISPATCH_FILE_END_6'
<?php

namespace App\Filament\Dev\Pages;

use App\Filament\Dev\Concerns\DevOnly;
use App\Models\DevEvent;
use App\Support\Dev\DbRefresh;
use App\Support\Dev\SetupGuide;
use BackedEnum;
use Filament\Notifications\Notification;
use Filament\Pages\Page;
use Filament\Support\Icons\Heroicon;
use Illuminate\Support\Facades\Auth;
use Illuminate\Support\Facades\Cache;
use Livewire\Attributes\Url;

/** Part 49 (board 92 v2): Database refresh, warehouse → warehouse2, one button. */
class DatabaseRefresh extends Page
{
    use DevOnly;

    protected string $view = 'filament.dev.database-refresh';

    protected static string|BackedEnum|null $navigationIcon = Heroicon::OutlinedCircleStack;

    protected static ?string $navigationLabel = 'Database refresh';

    protected static ?string $title = 'Database refresh';

    protected static ?string $slug = 'refresh';

    protected static ?int $navigationSort = 5;

    public string $mode = 'test';

    public bool $asking = false;

    public bool $keep = true;

    public bool $dl = true;

    #[Url]
    public ?int $run = null;

    public function mount(): void
    {
        $this->run ??= DbRefresh::running()?->id;
    }

    public function ask(): void
    {
        $this->asking = true;
    }

    public function cancel(): void
    {
        $this->asking = false;
    }

    public function start(): void
    {
        try {
            $e = DbRefresh::start($this->keep, $this->mode === 'final', Auth::user());
        } catch (\Throwable $ex) {
            Notification::make()->title($ex->getMessage())->danger()->send();

            return;
        }
        $this->asking = false;
        $this->run = $e->id;
        if (! DbRefresh::launch($e)) {
            $e->forceFill(['status' => 'failed', 'data' => ['error' => 'Hindi mapatakbo mula sa page. Sa SSH: bash refresh-db.sh']])->save();
            Notification::make()->title('Hindi mapatakbo mula sa page. Sa SSH: bash refresh-db.sh')->warning()->send();
        }
    }

    public function startOver(): void
    {
        $this->run = null;
        Cache::forget('dev.refresh.compare');
    }

    public function download(string $name)
    {
        $p = DbRefresh::backupPath($name);
        abort_unless($p, 404);

        return response()->download($p);
    }

    protected function getViewData(): array
    {
        $supported = DbRefresh::supported();
        $src = $supported ? rescue(fn () => DbRefresh::source(), null, false) : null;
        $p = $this->run ? DbRefresh::progress($this->run) : null;
        $running = $p && $p['status'] === 'running';
        $cmp = $src && ! $running ? rescue(fn () => Cache::remember('dev.refresh.compare', 60, fn () => DbRefresh::compare($src, \App\Models\User::where('is_developer', true)->count())), null, false) : null;
        if ($p && in_array($p['status'], ['done'], true) && ! empty($p['data']['compare'])) {
            $cmp = $p['data']['compare'];
        }

        return [
            'supported' => $supported, 'src' => $src, 'dst' => DbRefresh::target(), 'cmp' => $cmp,
            'locked' => DbRefresh::locked(), 'testMode' => DbRefresh::testMode(), 'ready' => SetupGuide::readyToGoLive(),
            'blockers' => SetupGuide::problems()->take(6), 'testrun' => (SetupGuide::results()['testrun']['st'] ?? '') === 'ok',
            'p' => $p, 'running' => $running, 'steps' => DbRefresh::STEPS,
            'history' => rescue(fn () => DevEvent::with('user:id,first_name')->where('kind', 'refresh')->latest('id')->limit(6)->get(), collect(), false),
            'last' => rescue(fn () => DevEvent::where('kind', 'refresh')->where('status', 'done')->latest('id')->first(), null, false),
        ];
    }
}
DISPATCH_FILE_END_6

# ---------------------------------------------------------------- app/Filament/Dev/Pages/Health.php
mkdir -p 'app/Filament/Dev/Pages'
cat > 'app/Filament/Dev/Pages/Health.php' <<'DISPATCH_FILE_END_7'
<?php

namespace App\Filament\Dev\Pages;

use App\Filament\Dev\Concerns\DevOnly;
use App\Support\Dev\Health as H;
use BackedEnum;
use Filament\Pages\Page;
use Filament\Support\Icons\Heroicon;

/** Part 49 (board 91, Health at errors). */
class Health extends Page
{
    use DevOnly;

    protected string $view = 'filament.dev.health';

    protected static string|BackedEnum|null $navigationIcon = Heroicon::OutlinedHeart;

    protected static ?string $navigationLabel = 'Health at errors';

    protected static ?string $title = 'Health at errors';

    protected static ?string $slug = 'health';

    protected static ?int $navigationSort = 3;

    protected function getViewData(): array
    {
        return ['tiles' => H::tiles(), 'settings' => H::settings(), 'errors' => H::errors()];
    }
}
DISPATCH_FILE_END_7

# ---------------------------------------------------------------- app/Filament/Dev/Pages/Maintenance.php
mkdir -p 'app/Filament/Dev/Pages'
cat > 'app/Filament/Dev/Pages/Maintenance.php' <<'DISPATCH_FILE_END_8'
<?php

namespace App\Filament\Dev\Pages;

use App\Filament\Dev\Concerns\DevOnly;
use App\Models\Invoice;
use App\Models\User;
use App\Support\Dev\Dev;
use BackedEnum;
use Filament\Notifications\Notification;
use Filament\Pages\Page;
use Filament\Support\Icons\Heroicon;
use Illuminate\Support\Facades\Artisan;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schema;

/** Part 49 (board 91, Maintenance at accounts). */
class Maintenance extends Page
{
    use DevOnly;

    protected string $view = 'filament.dev.maintenance';

    protected static string|BackedEnum|null $navigationIcon = Heroicon::OutlinedWrenchScrewdriver;

    protected static ?string $navigationLabel = 'Maintenance at accounts';

    protected static ?string $title = 'Maintenance at accounts';

    protected static ?string $slug = 'maintenance';

    protected static ?int $navigationSort = 4;

    public function clearCache(): void
    {
        Artisan::call('optimize:clear');
        if (app()->environment('production')) {
            Artisan::call('optimize');
        }
        Dev::log('tool', ['tool' => 'clear_cache']);
        Notification::make()->title('Na-clear ang cache.')->success()->send();
    }

    public function retryFailed(): void
    {
        $n = Schema::hasTable('failed_jobs') ? DB::table('failed_jobs')->count() : 0;
        if ($n) {
            Artisan::call('queue:retry', ['id' => ['all']]);
        }
        Dev::log('tool', ['tool' => 'retry_failed', 'n' => $n]);
        Notification::make()->title($n ? $n.' job ang ibinalik sa queue.' : 'Walang bumagsak na job.')->success()->send();
    }

    /** Demo data: local only, and only in an empty database (a fresh Mac install). */
    public static function canDemo(): bool
    {
        return app()->environment('local') && Schema::hasTable('invoices') && Invoice::count() === 0;
    }

    public function demo(): void
    {
        abort_unless(static::canDemo(), 403);
        Artisan::call('db:seed', ['--class' => 'Database\\Seeders\\DemoSeeder', '--force' => true]);
        Dev::log('tool', ['tool' => 'demo_data']);
        Notification::make()->title('Nailagay ang demo data. Password ng lahat: password')->success()->send();
    }

    protected function getViewData(): array
    {
        return [
            'failed' => Schema::hasTable('failed_jobs') ? DB::table('failed_jobs')->count() : 0,
            'canDemo' => static::canDemo(),
            'devs' => Dev::ready() ? User::where('is_developer', true)->orderBy('email')->get(['id', 'email', 'first_name', 'is_active', 'updated_at']) : collect(),
        ];
    }
}
DISPATCH_FILE_END_8

# ---------------------------------------------------------------- app/Filament/Dev/Pages/SetupGuide.php
mkdir -p 'app/Filament/Dev/Pages'
cat > 'app/Filament/Dev/Pages/SetupGuide.php' <<'DISPATCH_FILE_END_9'
<?php

namespace App\Filament\Dev\Pages;

use App\Filament\Dev\Concerns\DevOnly;
use App\Support\Ai\AiFeatures;
use App\Support\Dev\SetupGuide as Guide;
use App\Support\Dev\SetupSteps;
use BackedEnum;
use Filament\Pages\Page;
use Filament\Support\Icons\Heroicon;
use Illuminate\Support\Facades\Schema;
use Livewire\Attributes\Url;

/** Part 49 (board 90 v2): the Setup guide, 27 steps, with what is missing and what is wrong, from the data itself. */
class SetupGuide extends Page
{
    use DevOnly;

    protected string $view = 'filament.dev.setup-guide';

    protected static string|BackedEnum|null $navigationIcon = Heroicon::OutlinedListBullet;

    protected static ?string $navigationLabel = 'Setup guide';

    protected static ?string $title = 'Setup guide';

    protected static ?string $slug = 'setup';

    protected static ?int $navigationSort = 2;

    #[Url]
    public string $tab = 'step';

    #[Url]
    public string $sel = 'company';

    public string $aiF = 'all';

    public function pick(string $key): void
    {
        if (isset(SetupSteps::ALL[$key])) {
            $this->sel = $key;
            $this->tab = 'step';
        }
    }

    public function again(): void
    {
        Guide::results(true);
    }

    protected function getViewData(): array
    {
        $r = Guide::results();
        $keys = array_keys(SetupSteps::ALL);
        $i = array_search($this->sel, $keys, true);
        $i = $i === false ? 0 : $i;
        $cur = SetupSteps::ALL[$keys[$i]];
        $counted = collect($r)->reject(fn ($x) => $x['st'] === 'opt');
        $page = $cur[3] ? '\\App\\Filament\\'.$cur[3] : null;
        try {
            $url = $page && class_exists($page) ? $page::getUrl(panel: 'admin') : null;
        } catch (\Throwable) {
            $url = null;
        }
        $ai = Schema::hasTable('ai_settings') ? \App\Models\Ai\AiSetting::current() : null;

        return [
            'r' => $r, 'keys' => $keys, 'i' => $i, 'cur' => $cur, 'curKey' => $keys[$i], 'curUrl' => $url,
            'doneN' => $counted->where('st', 'ok')->count(), 'total' => $counted->count(),
            'bad' => Guide::problems('bad'), 'miss' => Guide::problems('miss'),
            'ai' => collect(AiFeatures::ALL)->map(fn ($f, $k) => ['t' => $f[0], 'd' => $f[1], 'w' => $f[2], 'key' => (bool) $f[3], 'on' => $ai?->isOn($k) ?? false])
                ->filter(fn ($a) => $this->aiF === 'all' || ($this->aiF === 'key' ? $a['key'] : ! $a['key'])),
            'aiKey' => $ai?->hasKey() ?? false,
            'canDemo' => Maintenance::canDemo(), 'demoUrl' => Maintenance::getUrl(),
        ];
    }
}
DISPATCH_FILE_END_9

# ---------------------------------------------------------------- app/Filament/Dev/Pages/SystemStatus.php
mkdir -p 'app/Filament/Dev/Pages'
cat > 'app/Filament/Dev/Pages/SystemStatus.php' <<'DISPATCH_FILE_END_10'
<?php

namespace App\Filament\Dev\Pages;

use App\Filament\Dev\Concerns\DevOnly;
use App\Models\DevEvent;
use App\Support\Dev\Dev;
use App\Support\Dev\SystemSwitch;
use BackedEnum;
use Filament\Notifications\Notification;
use Filament\Pages\Page;
use Filament\Support\Icons\Heroicon;
use Illuminate\Support\Facades\Auth;

/** Part 49 (board 91, A): turn the whole system off and on again. */
class SystemStatus extends Page
{
    use DevOnly;

    protected string $view = 'filament.dev.system-status';

    protected static string|BackedEnum|null $navigationIcon = Heroicon::OutlinedPower;

    protected static ?string $navigationLabel = 'System status';

    protected static ?string $title = 'System status';

    protected static ?string $slug = 'status';

    protected static ?int $navigationSort = 1;

    public bool $asking = false;

    public string $when = 'now';

    public string $message = SystemSwitch::MESSAGE;

    public ?string $until = null;

    public string $reason = '';

    public function ask(): void
    {
        $this->asking = true;
    }

    public function cancel(): void
    {
        $this->asking = false;
    }

    public function confirmOff(): void
    {
        $this->validate(['reason' => 'required|string|min:3|max:200', 'message' => 'required|string|max:300', 'until' => 'nullable|date']);
        SystemSwitch::turnOff(Auth::user(), $this->reason, $this->message, $this->until, $this->when === 'after');
        $this->asking = false;
        Notification::make()->title(SystemSwitch::isPending() ? 'Mag-o-off pagkatapos ng mga trip ngayong araw.' : 'Naka-off ang buong system.')->warning()->send();
    }

    public function turnOn(): void
    {
        SystemSwitch::turnOn(Auth::user(), 'Binuksan mula sa Developer panel');
        $this->reason = '';
        Notification::make()->title('Bukas na ulit ang system.')->success()->send();
    }

    protected function getViewData(): array
    {
        $s = SystemSwitch::state();
        $off = SystemSwitch::isOff();

        return [
            'ready' => Dev::ready(), 'state' => $s, 'off' => $off, 'pending' => ! $off && $s['mode'] === 'pending', 'road' => SystemSwitch::onRoad(),
            'history' => Dev::ready() ? DevEvent::with('user:id,first_name')->where('kind', 'like', 'system_%')->latest('id')->limit(8)->get() : collect(),
        ];
    }
}
DISPATCH_FILE_END_10

# ---------------------------------------------------------------- app/Filament/Resources/UserResource.php
mkdir -p 'app/Filament/Resources'
cat > 'app/Filament/Resources/UserResource.php' <<'DISPATCH_FILE_END_11'
<?php

namespace App\Filament\Resources;

use App\Filament\Resources\UserResource\Pages\ListUsers;
use App\Models\Company;
use App\Models\Logistichub;
use App\Models\User;
use App\Models\Warehouse;
use App\Support\People\People;
use Filament\Actions\Action;
use Filament\Actions\BulkActionGroup;
use Filament\Actions\DeleteBulkAction;
use Filament\Actions\EditAction;
use Filament\Forms\Components\FileUpload;
use Filament\Forms\Components\Select;
use Filament\Forms\Components\TextInput;
use Filament\Forms\Components\Toggle;
use Filament\Forms\Components\ToggleButtons;
use Filament\Notifications\Notification;
use Filament\Resources\Resource;
use Filament\Schemas\Components\Grid;
use Filament\Schemas\Components\Section;
use Filament\Schemas\Components\Text;
use Filament\Schemas\Components\Utilities\Get;
use Filament\Schemas\Components\Utilities\Set;
use Filament\Schemas\Schema;
use Filament\Tables\Columns\TextColumn;
use Filament\Tables\Columns\ViewColumn;
use Filament\Tables\Table;
use Illuminate\Database\Eloquent\Builder;
use Illuminate\Support\Facades\Auth;
use Illuminate\Support\Facades\Hash;
use Illuminate\Support\HtmlString;
use Illuminate\Support\Str;
use UnitEnum;

/**
 * Users (board 59): a list with a tab per panel, and New user / Edit user in a panel on the right.
 * Panels and work positions come from Settings (Panel categories, Work positions): nothing is fixed here.
 */
class UserResource extends Resource
{
    protected static ?string $model = User::class;

    protected static string|UnitEnum|null $navigationGroup = 'Settings';

    public static function form(Schema $schema): Schema
    {
        return $schema->columns(1)->components([
            Section::make('Personal')->compact()->schema([
                FileUpload::make('profile_picture')
                    ->hiddenLabel()->image()->avatar()->imageEditor()->circleCropper()
                    ->getUploadedFileNameForStorageUsing(fn ($file, Get $get) => Str::slug($get('last_name') ?: 'user').'-'.Str::random(8).'.'.$file->getClientOriginalExtension())
                    ->maxSize(1024)->disk('public')->directory('people')->visibility('private')
                    ->extraAttributes(['class' => 'ds-us__photo']),
                Grid::make(3)->schema([
                    TextInput::make('first_name')->required()->maxLength(255),
                    TextInput::make('middle_name')->maxLength(255)->placeholder('Optional'),
                    TextInput::make('last_name')->required()->maxLength(255),
                ]),
                Grid::make(2)->schema([
                    TextInput::make('mobile_number')->label('Mobile')->tel()->maxLength(255),
                    TextInput::make('email')->label('Email · used to sign in')->email()->required()->maxLength(255)->unique(ignoreRecord: true),
                ]),
                TextInput::make('address')->required()->maxLength(255),
            ]),

            Section::make('Works in')->description('Which app they open · from Settings → Panel categories')->compact()->schema([
                ToggleButtons::make('panelcategory_id')->hiddenLabel()->required()->inline()->live()
                    ->options(fn () => People::panels()->mapWithKeys(fn ($p) => [$p->id => People::look($p)['label']])->all())
                    ->icons(fn () => People::panels()->mapWithKeys(fn ($p) => [$p->id => People::look($p)['icon']])->all())
                    ->afterStateUpdated(function (Set $set, Get $get, $state) {
                        // a position of another panel does not fit any more
                        if ($get('workposition_id') && ! array_key_exists((int) $get('workposition_id'), People::positions((int) $state))) {
                            $set('workposition_id', null);
                        }
                        if (People::panelCode((int) $state) === 'drv') {
                            $set('is_crew', true);
                            $set('is_admin', false);
                        }
                    })
                    ->extraAttributes(['class' => 'ds-us__panels']),
                Text::make(fn (Get $get) => new HtmlString('<span class="ds-us__noapp">⚠ This panel has no app yet: they can be saved, but cannot sign in anywhere.</span>'))
                    ->visible(fn (Get $get) => $get('panelcategory_id') && ! in_array(People::panelCode((int) $get('panelcategory_id')), People::WITH_APP, true)),
                Grid::make(2)->schema([
                    Select::make('logistichub_id')->label('Hub / location')->required()->searchable()
                        ->options(fn () => Logistichub::query()->orderBy('hub_name')->pluck('hub_name', 'id')->all())
                        ->helperText(fn (Get $get) => People::panelCode((int) $get('panelcategory_id')) === 'co' ? 'The partner hub: they only see its boxes and trips.' : 'Where they work. Drivers: the hub their truck goes out from.'),
                    Select::make('warehouse_id')->label('Warehouse')->searchable()
                        ->options(fn () => Warehouse::query()->orderBy('name')->pluck('name', 'id')->all())
                        ->visible(fn (Get $get) => People::panelCode((int) $get('panelcategory_id')) !== 'co'),
                    Select::make('company_id')->label('Company')->required()->searchable()
                        ->options(fn () => Company::query()->where('is_active', true)->orderBy('company_name')->pluck('company_name', 'id')->all())
                        ->default(fn () => Auth::user()?->company_id),
                ]),
                ToggleButtons::make('workposition_id')->label('Work position')->required()->inline()
                    ->hint('From Settings → Work positions')
                    // the panel's positions; a position they already have stays in the list (older data)
                    ->options(fn (Get $get, ?User $record) => People::positions($get('panelcategory_id') ? (int) $get('panelcategory_id') : null)
                        + ($record?->workposition ? [$record->workposition->id => $record->workposition->position_description] : []))
                    ->hintAction(static::newPositionAction())
                    ->extraAttributes(['class' => 'ds-us__chips']),
                Toggle::make('is_crew')->label('Truck crew')->helperText('Can be put on a truck as driver or helper')->default(false),
            ]),

            Section::make('Access')->compact()->schema([
                Toggle::make('is_active')->label('Active')->helperText('Can sign in. Off: cannot sign in, history is kept')->default(true),
                Toggle::make('is_admin')->label('Admin')
                    ->helperText(fn (Get $get) => match (People::panelCode((int) $get('panelcategory_id'))) {
                        'adm' => 'Opens the Admin app. Off: Scan app only.',
                        'drv' => 'Drivers cannot be admin: the Driver app opens only for non-admins.',
                        default => 'Full access to settings and other users',
                    })
                    ->disabled(fn (Get $get) => People::panelCode((int) $get('panelcategory_id')) === 'drv')
                    ->default(false),
                Toggle::make('can_send_status')->label('Send status manually')
                    ->helperText('Part 47: may send a box status to the consolidator by hand (a missed scan). Admins always may; drivers never.')
                    ->visible(fn (Get $get) => \Illuminate\Support\Facades\Schema::hasColumn('users', 'can_send_status') && People::panelCode((int) $get('panelcategory_id')) !== 'drv')
                    ->default(false),
                Select::make('roles')->label('Roles')->multiple()->relationship('roles', 'name')->preload(),
            ]),

            Section::make('Password')->compact()->schema([
                TextInput::make('password')
                    ->label(fn (string $operation) => $operation === 'create' ? 'Password' : 'New password · leave empty to keep it')
                    ->password()->revealable()
                    ->required(fn (string $operation) => $operation === 'create')
                    ->minLength(8)->maxLength(255)
                    ->dehydrateStateUsing(fn ($state) => Hash::make($state))
                    ->dehydrated(fn ($state) => filled($state))
                    ->hintAction(Action::make('makePassword')->label('Make one')->icon('heroicon-m-sparkles')
                        ->action(function (Set $set) {
                            $pw = People::randomPassword();
                            $set('password', $pw);
                            Notification::make()->title('Password made: '.$pw)->body('Give it to them, then press Save. Click the eye to see it.')->success()->persistent()->send();
                        })),
            ]),
        ]);
    }

    /** ＋ New position (admin): saved in Settings → Work positions for the chosen panel. */
    protected static function newPositionAction(): Action
    {
        return Action::make('newPosition')->label('＋ New position')->link()
            ->visible(fn () => (bool) Auth::user()?->is_admin)
            ->modalHeading('New work position')->modalWidth('md')->modalSubmitActionLabel('Add')
            ->schema([
                TextInput::make('name')->label('Position')->required()->maxLength(60)->placeholder('Forklift operator'),
                Toggle::make('crew')->label('Truck crew')->helperText('Shows in Crew, can be put on a truck'),
            ])
            ->action(function (array $data, Get $get, Set $set) {
                $panel = $get('panelcategory_id') ? (int) $get('panelcategory_id') : null;
                $w = People::addPosition($data['name'], $panel, (bool) ($data['crew'] ?? false), (int) Auth::id());
                $set('workposition_id', $w->id);
                Notification::make()->title($w->position_description.' added to Work positions')->success()->send();
            });
    }

    /** Part 49: developer accounts are not shown, edited or counted here (only in the Developer panel). */
    public static function getEloquentQuery(): Builder
    {
        $q = parent::getEloquentQuery();

        return \App\Support\Dev\Dev::ready() ? $q->where(fn (Builder $w) => $w->where('is_developer', false)->orWhereNull('is_developer')) : $q;
    }

    public static function table(Table $table): Table
    {
        return $table
            ->modifyQueryUsing(fn (Builder $query) => $query->with(['panelcategory', 'workposition', 'logistichub:id,hub_name', 'warehouse:id,name', 'company:id,company_name']))
            ->defaultSort('first_name')
            ->recordClasses(fn (User $r) => $r->is_active ? null : 'ds-us__off')
            ->recordAction('edit')
            ->columns([
                ViewColumn::make('person')->label('Person')->view('filament.people.user-cell')
                    ->searchable(query: fn (Builder $query, string $search) => $query->where(fn ($q) => $q
                        ->where('first_name', 'like', "%{$search}%")->orWhere('last_name', 'like', "%{$search}%")
                        ->orWhere('email', 'like', "%{$search}%")->orWhere('mobile_number', 'like', '%'.preg_replace('/\D/', '', $search).'%')))
                    ->sortable(query: fn (Builder $query, string $direction) => $query->orderBy('first_name', $direction)->orderBy('last_name', $direction)),
                ViewColumn::make('works')->label('Works as')->view('filament.people.works-cell'),
                TextColumn::make('where')->label('Where')->color('gray')
                    ->state(fn (User $r) => collect([$r->logistichub?->hub_name, $r->panelcategory?->code === 'co' ? $r->company?->company_name : $r->warehouse?->name])->filter()->unique()->join(' · ') ?: '—'),
                TextColumn::make('mobile_number')->label('Mobile')->color('gray'),
                ViewColumn::make('status')->label('Status')->view('filament.people.status-cell'),
                TextColumn::make('seen')->label('Last active')->color('gray')->size('sm')
                    ->state(fn (User $r, $livewire) => People::ago($livewire->lastActive()[$r->id] ?? null)),
            ])
            ->recordActions([
                EditAction::make()->iconButton()->slideOver()->modalWidth('2xl')
                    ->modalHeading(fn (User $r) => People::name($r))
                    ->modalDescription(fn (User $r) => 'Added '.$r->created_at?->format('M j, Y').($r->updated_at ? ' · changed '.$r->updated_at->diffForHumans() : ''))
                    ->modalSubmitActionLabel('Save changes'),
            ])
            ->toolbarActions([
                BulkActionGroup::make([
                    DeleteBulkAction::make(),
                ]),
            ]);
    }

    public static function getRelations(): array
    {
        return [];
    }

    public static function getPages(): array
    {
        // New user and Edit user open on the right of the list (board 59), not on their own page
        return [
            'index' => ListUsers::route('/'),
        ];
    }
}
DISPATCH_FILE_END_11

# ---------------------------------------------------------------- app/Filament/Resources/UserResource/Pages/ListUsers.php
mkdir -p 'app/Filament/Resources/UserResource/Pages'
cat > 'app/Filament/Resources/UserResource/Pages/ListUsers.php' <<'DISPATCH_FILE_END_12'
<?php

namespace App\Filament\Resources\UserResource\Pages;

use App\Filament\Resources\UserResource;
use App\Models\User;
use App\Support\People\People;
use Filament\Actions\CreateAction;
use Filament\Resources\Pages\ListRecords;
use Filament\Schemas\Components\Tabs\Tab;
use Illuminate\Contracts\Pagination\CursorPaginator;
use Illuminate\Contracts\Pagination\Paginator;
use Illuminate\Contracts\Support\Htmlable;
use Illuminate\Database\Eloquent\Builder;
use Illuminate\Database\Eloquent\Collection;

/** Users (board 59): a tab per panel (from Settings → Panel categories) and Turned off. */
class ListUsers extends ListRecords
{
    protected static string $resource = UserResource::class;

    /** @var array<int, int>|null last activity per user on this page */
    protected ?array $seen = null;

    public function getSubheading(): string|Htmlable|null
    {
        $all = \App\Filament\Resources\UserResource::getEloquentQuery()->count();

        return $all.' '.str('person')->plural($all).' · '.\App\Filament\Resources\UserResource::getEloquentQuery()->where('is_active', true)->count().' active';
    }

    protected function getHeaderActions(): array
    {
        return [
            CreateAction::make()->label('New user')->icon('heroicon-m-plus')
                ->slideOver()->modalWidth('2xl')->modalHeading('Add a person')
                ->modalDescription('They sign in with their email and password. You can change everything later.')
                ->modalSubmitActionLabel('Create user')->createAnother(false),
        ];
    }

    public function getTabs(): array
    {
        $count = fn (callable $q) => $q(\App\Filament\Resources\UserResource::getEloquentQuery())->count();
        $tabs = ['all' => Tab::make('All')->badge($count(fn ($q) => $q))];
        foreach (People::panels() as $p) {
            $n = $count(fn ($q) => $q->where('is_active', true)->where('panelcategory_id', $p->id));
            if ($n || in_array($p->code, People::WITH_APP, true)) {
                $tabs['p'.$p->id] = Tab::make(People::look($p)['label'])->badge($n)
                    ->modifyQueryUsing(fn (Builder $query) => $query->where('is_active', true)->where('panelcategory_id', $p->id));
            }
        }
        $tabs['off'] = Tab::make('Turned off')->badge($count(fn ($q) => $q->where('is_active', false)))
            ->modifyQueryUsing(fn (Builder $query) => $query->where('is_active', false));

        return $tabs;
    }

    /** Last activity of the people on this page, in one question. */
    public function lastActive(): array
    {
        return $this->seen ??= People::lastActive($this->pageIds());
    }

    protected function pageIds(): array
    {
        $records = $this->getTableRecords();
        $items = $records instanceof Paginator || $records instanceof CursorPaginator ? $records->items() : ($records instanceof Collection ? $records->all() : []);

        return array_map(fn ($u) => (int) $u->getKey(), $items);
    }
}
DISPATCH_FILE_END_12

# ---------------------------------------------------------------- app/Http/Middleware/SystemOffGate.php
mkdir -p 'app/Http/Middleware'
cat > 'app/Http/Middleware/SystemOffGate.php' <<'DISPATCH_FILE_END_13'
<?php

namespace App\Http\Middleware;

use App\Support\Dev\Dev;
use App\Support\Dev\SystemSwitch;
use Closure;
use Filament\Facades\Filament;
use Illuminate\Http\Request;
use Illuminate\Support\Facades\Auth;
use Symfony\Component\HttpFoundation\Response;

/** Part 49: when the whole system is off, every panel but the Developer panel shows the maintenance page. */
class SystemOffGate
{
    public function handle(Request $request, Closure $next): Response
    {
        if (Filament::getCurrentPanel()?->getId() === 'dev' || ! SystemSwitch::isOff() || Dev::is(Auth::user())) {
            return $next($request);
        }
        $s = SystemSwitch::state();

        return response()->view('dev.maintenance', ['message' => $s['message'], 'until' => $s['until']], 503)->header('Retry-After', '300');
    }
}
DISPATCH_FILE_END_13

# ---------------------------------------------------------------- app/Models/DevEvent.php
mkdir -p 'app/Models'
cat > 'app/Models/DevEvent.php' <<'DISPATCH_FILE_END_14'
<?php

namespace App\Models;

use Illuminate\Database\Eloquent\Model;
use Illuminate\Database\Eloquent\Relations\BelongsTo;

/** Part 49: one line of the Developer panel's history (system off/on, a database refresh, a tool used). */
class DevEvent extends Model
{
    protected $guarded = [];

    protected $casts = ['data' => 'array'];

    public function user(): BelongsTo
    {
        return $this->belongsTo(User::class);
    }
}
DISPATCH_FILE_END_14

# ---------------------------------------------------------------- app/Models/User.php
mkdir -p 'app/Models'
cat > 'app/Models/User.php' <<'DISPATCH_FILE_END_15'
<?php

namespace App\Models;

// use Illuminate\Contracts\Auth\MustVerifyEmail;
use Database\Factories\UserFactory;
use Filament\Models\Contracts\FilamentUser;
use Filament\Models\Contracts\HasAvatar;
use Filament\Models\Contracts\HasName;
use Filament\Panel;
use Illuminate\Database\Eloquent\Factories\HasFactory;
use Illuminate\Foundation\Auth\User as Authenticatable;
use Illuminate\Notifications\Notifiable;
use Illuminate\Support\Facades\Storage;
use Spatie\Permission\Traits\HasRoles;

class User extends Authenticatable implements FilamentUser, HasAvatar, HasName
{
    /** @use HasFactory<UserFactory> */
    use HasFactory, Notifiable;

    use HasRoles;
    /**
     * The attributes that are mass assignable.
     *
     * @var list<string>
     */
    // protected $fillable = [
    //     'name',
    //     'email',
    //     'password',
    // ];

    /**
     * The attributes that should be hidden for serialization.
     *
     * @var list<string>
     */
    protected $hidden = [
        'password',
        'remember_token',
    ];

    protected $appends = ['full_name'];

    /**
     * Get the attributes that should be cast.
     *
     * @return array<string, string>
     */
    protected function casts(): array
    {
        return [
            'email_verified_at' => 'datetime',
            'password' => 'hashed',
            'is_admin' => 'boolean',
            'is_active' => 'boolean',
            'is_developer' => 'boolean',
            //    'profile_picture' => 'array'
        ];
    }

    /**
     * Each panel belongs to one panel category (adm, co, whse, drv).
     * Deactivated users cannot sign in to any panel.
     */
    public function canAccessPanel(Panel $panel): bool
    {
        if (! $this->is_active) {
            return false;
        }

        $code = $this->panelcategory?->code;
        // Part 49: a developer opens the Developer panel and the Admin panel
        $dev = \App\Support\Dev\Dev::is($this);

        return match ($panel->getId()) {
            'dev' => $dev,
            'admin' => ($this->is_admin && $code === 'adm') || $dev,
            'company' => $code === 'co',
            'warehouse' => $code === 'whse',
            'delivery' => ! $this->is_admin && $code === 'drv',
            // Scan app: loading and unloading crews of warehouses, partner hubs and the office.
            'scan' => in_array($code, ['adm', 'whse', 'co'], true),
            default => false,
        };
    }

    public function getFilamentName(): string
    {
        return trim("{$this->first_name} {$this->last_name}");
    }

    public function getFullNameAttribute(): string
    {
        return trim("{$this->first_name} {$this->last_name}");
    }

    public function getFilamentAvatarUrl(): ?string
    {
        if (blank($this->profile_picture)) {
            return null;
        }

        if (str_starts_with($this->profile_picture, 'http')) {
            return $this->profile_picture;
        }

        return Storage::disk('public')->url($this->profile_picture);
    }

    public function panelcategory()
    {
        return $this->belongsTo(Panelcategory::class);
    }

    public function company()
    {
        return $this->belongsTo(Company::class);
    }

    public function workposition()
    {
        return $this->belongsTo(Workposition::class);
    }

    public function logistichub()
    {
        return $this->belongsTo(Logistichub::class);
    }

    public function warehouse()
    {
        return $this->belongsTo(Warehouse::class);
    }
}
DISPATCH_FILE_END_15

# ---------------------------------------------------------------- app/Providers/AppServiceProvider.php
mkdir -p 'app/Providers'
cat > 'app/Providers/AppServiceProvider.php' <<'DISPATCH_FILE_END_16'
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
        \Filament\Panel::configureUsing(fn (\Filament\Panel $panel) => $panel->authMiddleware([\App\Http\Middleware\SystemOffGate::class], isPersistent: true));
    }

    public function boot(): void
    {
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
DISPATCH_FILE_END_16

# ---------------------------------------------------------------- app/Providers/Filament/DevPanelProvider.php
mkdir -p 'app/Providers/Filament'
cat > 'app/Providers/Filament/DevPanelProvider.php' <<'DISPATCH_FILE_END_17'
<?php

namespace App\Providers\Filament;

use App\Filament\Auth\DevLogin;
use App\Providers\Filament\Concerns\ConfiguresDispatchPanel;
use Filament\Panel;
use Filament\PanelProvider;
use Filament\Support\Colors\Color;
use Filament\View\PanelsRenderHook;
use Illuminate\Support\Facades\Blade;

/** Part 49 (board 91): the Developer panel at /dev. Only accounts with is_developer (php artisan dev:grant) can open it. */
class DevPanelProvider extends PanelProvider
{
    use ConfiguresDispatchPanel;

    public function panel(Panel $panel): Panel
    {
        return $this->dispatchPanel($panel, 'Developer', DevLogin::class)
            ->id('dev')
            ->path('dev')
            ->colors(['primary' => Color::hex('#d64236'), 'gray' => Color::Slate, 'success' => Color::hex('#17895e'), 'warning' => Color::hex('#e08a00'), 'danger' => Color::hex('#cf3b3b'), 'info' => Color::hex('#2f6f9f')])
            ->discoverPages(in: app_path('Filament/Dev/Pages'), for: 'App\\Filament\\Dev\\Pages')
            ->homeUrl(fn (): string => \App\Filament\Dev\Pages\SystemStatus::getUrl())
            ->renderHook(PanelsRenderHook::BODY_START, fn (): string => Blade::render('<div style="height:4px;background:#d64236"></div>'));
    }
}
DISPATCH_FILE_END_17

# ---------------------------------------------------------------- app/Support/Dev/DbRefresh.php
mkdir -p 'app/Support/Dev'
cat > 'app/Support/Dev/DbRefresh.php' <<'DISPATCH_FILE_END_18'
<?php

namespace App\Support\Dev;

use App\Models\AppSetting;
use App\Models\DevEvent;
use Dotenv\Dotenv;
use Illuminate\Support\Facades\Cache;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schema;
use RuntimeException;
use Symfony\Component\Process\Process;

/**
 * Part 49 (board 92 v2): a whole copy of the old system's database (warehouse) into this system's (warehouse2).
 * No configuration: the old database is read from the .env of the old site next to this one (wms beside wmsv2).
 * The old database is only read (mysqldump --single-transaction). This one is backed up first; on any error it is put back.
 */
class DbRefresh
{
    public const BACKUPS = 'dev-backups';

    public const COMPARE = ['invoices' => 'Box (invoices)', 'containers' => 'Container', 'deliverylogs' => 'Trip', 'delivered' => 'Delivered', 'users' => 'Users'];

    /** Settings of the new system, kept through a refresh when “Itago ang settings” is on (SMS and AI are not kept). */
    public const KEEP = ['wh_sections', 'wh_spots', 'box_sizes', 'app_settings', 'connector_links', 'connector_mappings', 'help_guides', 'brand_assets',
        'photo_settings', 'storage_buckets', 'ai_aging_limits', 'hub_areas', 'warehouse_coverages', 'ports', 'forwarders', 'forwarder_branches', 'rental_companies'];

    /** Kept always, even without “Itago ang settings”: this panel's history, and the sign-ins (no one is logged out). */
    public const ALWAYS = ['dev_events', 'sessions'];

    /** Emptied after the copy: the old system's cache and queued jobs are not for this system. */
    public const EMPTY = ['cache', 'cache_locks', 'jobs', 'job_batches'];

    /** logistichubs columns of the new system (Hub counts), kept per hub. */
    public const HUB_COLS = ['count_mode', 'count_every', 'count_day', 'count_days', 'count_grace', 'count_spot'];

    public const STEPS = [
        'env' => ['Basahin ang .env ng luma at bago', 'walang password na kailangan mo'],
        'backup' => ['Backup ng bago', ''],
        'dump' => ['Kopyahin ang luma', 'buong kopya · hindi binabago ang luma'],
        'load' => ['Ilagay ang kopya sa bago', ''],
        'migrate' => ['php artisan migrate --force', 'ang mga table at column ng bagong system'],
        'restore' => ['Ibalik ang settings at i-pause ang Connections', ''],
        'compare' => ['Ihambing ang luma at bago', 'bilang ng bawat table'],
    ];

    // ------------------------------------------------------------------ where

    public static function supported(): bool
    {
        return in_array(config('database.connections.'.config('database.default').'.driver'), ['mysql', 'mariadb'], true) && (bool) static::bin('dump');
    }

    public static function locked(): bool
    {
        return (bool) AppSetting::get('dev.refresh.locked', false);
    }

    public static function testMode(): bool
    {
        return (bool) AppSetting::get('dev.test_mode', false);
    }

    /** The database of this system. */
    public static function target(): array
    {
        $c = config('database.connections.'.config('database.default'));

        return ['db' => (string) ($c['database'] ?? ''), 'host' => $c['host'] ?? '127.0.0.1', 'port' => (string) ($c['port'] ?? 3306), 'user' => (string) ($c['username'] ?? ''), 'pass' => (string) ($c['password'] ?? ''), 'site' => parse_url((string) config('app.url'), PHP_URL_HOST) ?: basename(base_path())];
    }

    /** The old site's database, found by its .env in a folder next to this one. */
    public static function source(): ?array
    {
        return Cache::remember('dev.refresh.source', 300, function () {
            $me = static::target();
            $paths = ($env = env('DEV_REFRESH_SOURCE')) ? [$env] : array_map(fn ($d) => $d.'/.env', glob(dirname(base_path()).'/*', GLOB_ONLYDIR) ?: []);
            $found = [];
            foreach ($paths as $p) {
                if (realpath(dirname($p)) === realpath(base_path()) || ! is_file($p) || ! is_file(dirname($p).'/artisan')) {
                    continue;
                }
                try {
                    $e = Dotenv::parse((string) file_get_contents($p));
                } catch (\Throwable) {
                    continue;
                }
                $c = ['db' => $e['DB_DATABASE'] ?? '', 'host' => $e['DB_HOST'] ?? '127.0.0.1', 'port' => (string) ($e['DB_PORT'] ?? 3306), 'user' => $e['DB_USERNAME'] ?? '', 'pass' => (string) ($e['DB_PASSWORD'] ?? ''),
                    'site' => parse_url((string) ($e['APP_URL'] ?? ''), PHP_URL_HOST) ?: basename(dirname($p)), 'path' => dirname($p)];
                if (! in_array($e['DB_CONNECTION'] ?? 'mysql', ['mysql', 'mariadb'], true) || ! $c['db'] || $c['db'] === $me['db']) {
                    continue;
                }
                try {
                    if (! static::pdo($c)->query("SHOW TABLES LIKE 'invoices'")->fetch()) {
                        continue;
                    }
                } catch (\Throwable) {
                    continue;
                }
                $found[] = $c;
            }
            // more than one: the folder whose name starts this one's (wms for wmsv2)
            usort($found, fn ($a, $b) => (int) str_starts_with(basename(base_path()), basename($b['path'])) <=> (int) str_starts_with(basename(base_path()), basename($a['path'])));

            return $found[0] ?? null;
        });
    }

    protected static function pdo(array $c): \PDO
    {
        return new \PDO("mysql:host={$c['host']};port={$c['port']};dbname={$c['db']};charset=utf8mb4", $c['user'], $c['pass'], [\PDO::ATTR_ERRMODE => \PDO::ERRMODE_EXCEPTION, \PDO::ATTR_TIMEOUT => 5]);
    }

    /** @return array<string, array{a: ?int, b: ?int}> */
    public static function compare(?array $src = null, int $addedDevs = 0): array
    {
        $src ??= static::source();
        $q = fn (\PDO $p, string $sql) => (int) $p->query($sql)->fetchColumn();
        $sql = ['invoices' => 'select count(*) from invoices', 'containers' => 'select count(*) from containers', 'deliverylogs' => 'select count(*) from deliverylogs',
            'delivered' => 'select count(*) from invoices where is_delivered = 1', 'users' => 'select count(*) from users'];
        $a = $src ? static::pdo($src) : null;
        $b = DB::connection()->getPdo();
        $out = [];
        foreach ($sql as $k => $s) {
            $out[$k] = ['a' => $a ? $q($a, $s) : null, 'b' => $q($b, $s) - ($k === 'users' ? $addedDevs : 0)];
        }
        $out['newest'] = ['a' => $a ? $a->query('select max(created_at) from invoices')->fetchColumn() : null, 'b' => $b->query('select max(created_at) from invoices')->fetchColumn()];

        return $out;
    }

    // ------------------------------------------------------------------ run

    public static function running(): ?DevEvent
    {
        return DevEvent::where('kind', 'refresh')->where('status', 'running')->where('updated_at', '>=', now()->subMinutes(30))->latest('id')->first();
    }

    public static function start(bool $keep, bool $final, ?\App\Models\User $by): DevEvent
    {
        if (static::running()) {
            throw new RuntimeException('May tumatakbo nang refresh.');
        }
        if (static::locked()) {
            throw new RuntimeException('Naka-lock na ang refresh: tapos na ang paglipat.');
        }
        if ($final && ! SetupGuide::readyToGoLive()) {
            throw new RuntimeException('Hindi pa puwede ang huling refresh: may Kulang o Mali pa sa Setup guide.');
        }

        return Dev::log('refresh', ['keep' => $keep, 'final' => $final, 'steps' => []], 'running', $by);
    }

    /** Run the refresh in the background (from the page). Returns false when the server does not allow it. */
    public static function launch(DevEvent $e): bool
    {
        $php = is_file(PHP_BINDIR.'/php') ? PHP_BINDIR.'/php' : 'php';
        try {
            Process::fromShellCommandline('nohup '.escapeshellarg($php).' artisan dev:refresh --event='.$e->id.' >> '.escapeshellarg(storage_path('logs/dev-refresh.log')).' 2>&1 &', base_path())->run();

            return true;
        } catch (\Throwable $ex) {
            report($ex);

            return false;
        }
    }

    /** Do every step. $say gets each step as it finishes (the command prints it). */
    public static function run(DevEvent $e, ?callable $say = null): DevEvent
    {
        $d = $e->data ?? [];
        $keep = (bool) ($d['keep'] ?? true);
        $final = (bool) ($d['final'] ?? false);
        $dir = storage_path('app/'.self::BACKUPS);
        @mkdir($dir, 0700, true);
        $stamp = now()->format('Y-m-d-His');
        $tmp = [];
        $loaded = false;
        $backup = null;
        $step = function (string $k, string $note = '') use (&$d, $e, $say) {
            $d['steps'][$k] = ['at' => now()->format('H:i:s'), 'note' => $note];
            static::persist($e, 'running', $d);
            $say && $say($k, $note);
        };
        try {
            $src = static::source() ?? throw new RuntimeException('Walang nakitang lumang site sa tabi ng site na ito (folder na may .env at table na invoices).');
            $dst = static::target();
            $d['src'] = $src['db'].' · '.$src['site'];
            $d['dst'] = $dst['db'].' · '.$dst['site'];
            $step('env', $src['db'].' → '.$dst['db']);

            $backup = $dir.'/'.$dst['db'].'-'.$stamp.'.sql.gz';
            static::dump($dst, $backup);
            $d['backup'] = basename($backup);
            $step('backup', basename($backup).' · '.Health::size(filesize($backup)));

            $srcFile = $tmp[] = $dir.'/.source-'.$stamp.'.sql.gz';
            static::dump($src, $srcFile);
            $step('dump', Health::size(filesize($srcFile)).' · hindi binabago ang luma');

            // what is kept: the settings tables, Hub count settings, and the developer accounts
            $tables = array_values(array_filter(array_merge(self::ALWAYS, $keep ? self::KEEP : []), fn ($t) => Schema::hasTable($t)));
            $keepFile = $tmp[] = $dir.'/.keep-'.$stamp.'.sql';
            static::dump($dst, $keepFile, $tables, true);
            $kept = ['tables' => $tables, 'settings' => $keep, 'hubs' => $keep && Schema::hasColumn('logistichubs', 'count_mode') ? DB::table('logistichubs')->get(array_merge(['id'], self::HUB_COLS))->map(fn ($r) => (array) $r)->all() : []];
            $devs = Schema::hasColumn('users', 'is_developer') ? DB::table('users')->where('is_developer', true)->get()->map(fn ($r) => (array) $r)->all() : [];

            $loaded = true;
            static::dropAll($dst);
            static::load($dst, $srcFile);
            $step('load', $keep ? 'pinalitan ang laman' : 'pinalitan ang lahat ng laman');

            \App\Support\SchemaMemo::flush();
            static::artisan(['migrate', '--force']);
            \App\Support\SchemaMemo::flush();
            DB::purge();
            DB::reconnect();
            $d['steps']['load']['at'] ??= now()->format('H:i:s');
            $restored = static::restore($dst, $kept, $keepFile, $devs, $final);
            $d['added_devs'] = $restored['added'];
            static::persist($e, 'running', $d);
            $step('migrate', 'tapos');
            $step('restore', $restored['note']);

            $cmp = static::compare($src, $restored['added']);
            $bad = collect($cmp)->except('newest')->filter(fn ($r) => $r['a'] !== $r['b'])->keys();
            $d['compare'] = $cmp;
            if ($bad->isNotEmpty()) {
                throw new RuntimeException('Hindi tugma pagkatapos ng kopya: '.$bad->map(fn ($k) => self::COMPARE[$k] ?? $k)->join(', '));
            }
            $step('compare', 'tugma: '.number_format($cmp['invoices']['b']).' box, '.number_format($cmp['containers']['b']).' container, '.number_format($cmp['deliverylogs']['b']).' trip');

            if ($final) {
                AppSetting::put('dev.refresh.locked', true);
            }
            $d['done_at'] = now()->toIso8601String();
            static::persist($e, 'done', $d);
        } catch (\Throwable $ex) {
            $d['error'] = str($ex->getMessage())->limit(400)->toString();
            if ($loaded && $backup && is_file($backup)) {
                try {
                    static::dropAll(static::target());
                    static::load(static::target(), $backup);
                    $d['rolled_back'] = true;
                } catch (\Throwable $ex2) {
                    $d['error'] .= ' · Hindi naibalik: '.str($ex2->getMessage())->limit(200);
                }
            }
            \App\Support\SchemaMemo::flush();
            DB::purge();
            DB::reconnect();
            static::persist($e, ! empty($d['rolled_back']) ? 'rolled_back' : 'failed', $d);
            $say && $say('error', $d['error']);
        } finally {
            foreach ($tmp as $f) {
                @unlink($f);
            }
            static::prune($dir);
            Cache::forget('dev.setup');
            Cache::forget('dev.refresh.source');
        }

        return DevEvent::find($e->id) ?? $e;
    }

    /** The run's progress, in the database when the table is there, and always in a file (the tables are replaced while it runs). */
    protected static function persist(DevEvent $e, string $status, array $d): void
    {
        $row = ['kind' => 'refresh', 'status' => $status, 'data' => json_encode($d), 'user_id' => $e->user_id, 'created_at' => $e->created_at, 'updated_at' => now()];
        @file_put_contents(storage_path('app/'.self::BACKUPS.'/.run.json'), json_encode(['id' => $e->id] + $row));
        try {
            DB::table('dev_events')->updateOrInsert(['id' => $e->id], $row);
        } catch (\Throwable) {
            // the table is being replaced: the file has it
        }
    }

    /** The progress of a run, from the database or, while its tables are replaced, from the file. */
    public static function progress(int $id): ?array
    {
        try {
            if ($e = DevEvent::find($id)) {
                return ['status' => $e->status, 'data' => $e->data ?? [], 'at' => $e->updated_at];
            }
        } catch (\Throwable) {
        }
        $f = @json_decode((string) @file_get_contents(storage_path('app/'.self::BACKUPS.'/.run.json')), true);

        return $f && (int) $f['id'] === $id ? ['status' => $f['status'], 'data' => json_decode($f['data'], true) ?? [], 'at' => now()] : null;
    }

    // ------------------------------------------------------------------ the database work

    /** @return array{note: string, added: int} */
    protected static function restore(array $dst, array $kept, string $keepFile, array $devs, bool $final): array
    {
        $notes = [];
        $added = 0;
        if ($kept['tables']) {
            foreach ($kept['tables'] as $t) {
                if (Schema::hasTable($t)) {
                    DB::statement('SET FOREIGN_KEY_CHECKS=0');
                    DB::table($t)->truncate();
                }
            }
            static::load($dst, $keepFile);
            foreach ($kept['hubs'] as $h) {
                DB::table('logistichubs')->where('id', $h['id'])->update(array_intersect_key($h, array_flip(self::HUB_COLS)));
            }
            if (Schema::hasTable('app_settings')) {
                DB::table('app_settings')->where('key', 'like', 'sms.%')->delete();
            }
            if ($kept['settings']) {
                $notes[] = 'ibinalik ang settings ('.(count($kept['tables']) - count(array_intersect($kept['tables'], self::ALWAYS))).' table)';
            }
        }
        foreach (self::EMPTY as $t) {
            if (Schema::hasTable($t)) {
                DB::table($t)->truncate();
            }
        }
        // developer accounts: the old database has none
        foreach ($devs as $u) {
            $have = DB::table('users')->where('email', $u['email'])->first();
            if ($have) {
                DB::table('users')->where('id', $have->id)->update(['is_developer' => true, 'is_active' => true]);
            } else {
                unset($u['id']);
                DB::table('users')->insert(array_intersect_key($u, array_flip(Schema::getColumnListing('users'))));
                $added++;
            }
        }
        AppSetting::put('dev.test_mode', ! $final);
        if (Schema::hasTable('connector_links')) {
            $mine = array_map('intval', (array) json_decode((string) AppSetting::get('dev.paused_links', '[]'), true));
            if ($final) {
                // go-live: the connections this panel paused for testing run again
                DB::table('connector_links')->whereIn('id', $mine)->update(['paused_at' => null]);
                AppSetting::put('dev.paused_links', '[]');
                $mine && $notes[] = 'tuloy na ulit ang Connections';
            } else {
                $ids = DB::table('connector_links')->whereNull('paused_at')->pluck('id')->all();
                DB::table('connector_links')->whereIn('id', $ids)->update(['paused_at' => now()]);
                AppSetting::put('dev.paused_links', json_encode(array_values(array_unique(array_merge($mine, $ids)))));
                $notes[] = 'naka-pause ang Connections (test)';
            }
        }
        DB::statement('SET FOREIGN_KEY_CHECKS=1');

        return ['note' => implode(' · ', $notes) ?: 'tapos', 'added' => $added];
    }

    public static function bin(string $what): ?string
    {
        $names = $what === 'dump' ? ['mysqldump', 'mariadb-dump'] : ['mysql', 'mariadb'];
        foreach ($names as $n) {
            foreach (['/usr/bin/', '/usr/local/bin/', '/opt/plesk/mysql/bin/'] as $dir) {
                if (is_executable($dir.$n)) {
                    return $dir.$n;
                }
            }
        }

        return null;
    }

    /** A file with the login for the mysql tools, readable only by this user, so no password is on a command line. */
    protected static function cnf(array $c): string
    {
        $f = tempnam(sys_get_temp_dir(), 'devdb');
        chmod($f, 0600);
        $q = fn ($v) => '"'.str_replace(['\\', '"'], ['\\\\', '\\"'], (string) $v).'"';
        file_put_contents($f, "[client]\nuser={$q($c['user'])}\npassword={$q($c['pass'])}\nhost={$q($c['host'])}\nport={$c['port']}\n");

        return $f;
    }

    protected static function shell(string $cmd, string $cnf): void
    {
        $p = new Process(['bash', '-c', 'set -o pipefail; '.$cmd], base_path(), null, null, 3600);
        $p->run();
        @unlink($cnf);
        if (! $p->isSuccessful()) {
            throw new RuntimeException(str(trim($p->getErrorOutput()) ?: 'error '.$p->getExitCode())->replace(["\n"], ' ')->limit(300)->toString());
        }
    }

    public static function dump(array $c, string $file, array $tables = [], bool $dataOnly = false): void
    {
        $cnf = static::cnf($c);
        $opts = '--single-transaction --quick --routines --triggers --no-tablespaces --default-character-set=utf8mb4'.($dataOnly ? ' --no-create-info --complete-insert --skip-triggers' : '');
        $list = $tables ? ' '.implode(' ', array_map('escapeshellarg', $tables)) : '';
        $out = str_ends_with($file, '.gz') ? ' | gzip > '.escapeshellarg($file) : ' > '.escapeshellarg($file);
        static::shell(escapeshellarg(static::bin('dump')).' --defaults-extra-file='.escapeshellarg($cnf).' '.$opts.' '.escapeshellarg($c['db']).$list.$out, $cnf);
    }

    public static function load(array $c, string $file): void
    {
        $cnf = static::cnf($c);
        $in = str_ends_with($file, '.gz') ? 'gzip -dc '.escapeshellarg($file).' | ' : 'cat '.escapeshellarg($file).' | ';
        static::shell($in.escapeshellarg(static::bin('client')).' --defaults-extra-file='.escapeshellarg($cnf).' --init-command='.escapeshellarg('SET FOREIGN_KEY_CHECKS=0').' '.escapeshellarg($c['db']), $cnf);
    }

    protected static function dropAll(array $c): void
    {
        $pdo = static::pdo($c);
        $pdo->exec('SET FOREIGN_KEY_CHECKS=0');
        foreach ($pdo->query("SHOW FULL TABLES WHERE Table_type = 'BASE TABLE'")->fetchAll(\PDO::FETCH_NUM) as [$t]) {
            $pdo->exec('DROP TABLE `'.str_replace('`', '``', $t).'`');
        }
        foreach ($pdo->query("SHOW FULL TABLES WHERE Table_type = 'VIEW'")->fetchAll(\PDO::FETCH_NUM) as [$t]) {
            $pdo->exec('DROP VIEW `'.str_replace('`', '``', $t).'`');
        }
        $pdo->exec('SET FOREIGN_KEY_CHECKS=1');
    }

    protected static function artisan(array $args): void
    {
        $php = is_file(PHP_BINDIR.'/php') ? PHP_BINDIR.'/php' : PHP_BINARY;
        $p = new Process(array_merge([$php, 'artisan'], $args), base_path(), null, null, 1800);
        $p->run();
        if (! $p->isSuccessful()) {
            throw new RuntimeException('migrate: '.str(trim($p->getErrorOutput() ?: $p->getOutput()))->replace("\n", ' ')->limit(300));
        }
    }

    /** Keep the last 5 backups. */
    protected static function prune(string $dir): void
    {
        $files = glob($dir.'/*.sql.gz') ?: [];
        usort($files, fn ($a, $b) => filemtime($b) <=> filemtime($a));
        foreach (array_slice($files, 5) as $f) {
            @unlink($f);
        }
    }

    public static function backupPath(string $name): ?string
    {
        $p = storage_path('app/'.self::BACKUPS.'/'.basename($name));

        return is_file($p) && str_ends_with($p, '.sql.gz') ? $p : null;
    }
}
DISPATCH_FILE_END_18

# ---------------------------------------------------------------- app/Support/Dev/Dev.php
mkdir -p 'app/Support/Dev'
cat > 'app/Support/Dev/Dev.php' <<'DISPATCH_FILE_END_19'
<?php

namespace App\Support\Dev;

use App\Models\DevEvent;
use App\Models\User;
use Illuminate\Support\Facades\Auth;
use Illuminate\Support\Facades\Schema;

/** Part 49: who is a developer, and the panel's history. */
class Dev
{
    public static function ready(): bool
    {
        return Schema::hasColumn('users', 'is_developer') && Schema::hasTable('dev_events');
    }

    public static function is(?User $u): bool
    {
        return (bool) $u && static::ready() && (bool) $u->is_developer && (bool) $u->is_active;
    }

    public static function log(string $kind, array $data = [], string $status = 'done', ?User $by = null): ?DevEvent
    {
        if (! static::ready()) {
            return null;
        }

        return DevEvent::create(['kind' => $kind, 'status' => $status, 'data' => $data, 'user_id' => ($by ?? Auth::user())?->id]);
    }

    /** The name the office sees for something a developer did. */
    public static function shownName(?User $u): string
    {
        return static::is($u) ? 'Developer' : trim(($u?->first_name ?? '').' '.($u?->last_name ?? ''));
    }
}
DISPATCH_FILE_END_19

# ---------------------------------------------------------------- app/Support/Dev/Health.php
mkdir -p 'app/Support/Dev'
cat > 'app/Support/Dev/Health.php' <<'DISPATCH_FILE_END_20'
<?php

namespace App\Support\Dev;

use Illuminate\Support\Facades\Cache;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schema;

/** Part 49 (board 91, Health): how the server is doing, in one look. Never shows a password or key. */
class Health
{
    /** @return list<array{t: string, v: string, d: string, warn: bool}> */
    public static function tiles(): array
    {
        $seen = (int) (Cache::get('schedule.seen') ?: Cache::get('connectors.schedule.seen') ?: Cache::get('photos.schedule.seen') ?: 0);
        $mins = $seen ? (int) floor((time() - $seen) / 60) : null;
        $jobs = Schema::hasTable('jobs') ? DB::table('jobs')->count() : 0;
        $failed = Schema::hasTable('failed_jobs') ? DB::table('failed_jobs')->count() : 0;
        $worker = (int) Cache::get('photos.queue.seen', 0);
        [$pending, $last] = static::migrations();
        $free = @disk_free_space(base_path()) ?: 0;
        $total = @disk_total_space(base_path()) ?: 0;
        $log = static::logFile();
        $ssl = static::sslDays();

        return [
            ['t' => 'Scheduler', 'v' => $mins === null ? 'hindi pa nakikita' : ($mins <= 2 ? '✓ '.max(1, $mins).' min ang nakaraan' : $mins.' min ang nakaraan'), 'd' => 'schedule:run bawat minuto (Plesk › Scheduled Tasks)', 'warn' => $mins === null || $mins > 5],
            ['t' => 'Queue', 'v' => $jobs.' naghihintay · '.$failed.' bumagsak', 'd' => $worker ? 'huling worker: '.(int) floor((time() - $worker) / 60).' min ang nakaraan' : 'queue:work', 'warn' => $failed > 0 || $jobs > 50],
            ['t' => 'Migrations', 'v' => $pending ? $pending.' hindi pa tapos' : '✓ lahat na', 'd' => $pending ? 'php artisan migrate --force' : 'huli: '.$last, 'warn' => $pending > 0],
            ['t' => 'SSL', 'v' => $ssl === null ? '—' : ($ssl.' araw na lang'), 'd' => $ssl === null ? 'hindi masilip mula rito' : 'mag-e-expire '.now()->addDays($ssl)->format('M j, Y'), 'warn' => $ssl !== null && $ssl <= 21],
            ['t' => 'Disk', 'v' => $total ? round(100 - $free / $total * 100).'% gamit' : '—', 'd' => 'log: '.($log ? static::size(filesize($log)) : '0 B'), 'warn' => $total && $free / $total < 0.1],
            ['t' => 'Bersyon', 'v' => 'Laravel '.app()->version(), 'd' => 'PHP '.PHP_VERSION.' · '.config('app.env'), 'warn' => false],
        ];
    }

    /** @return array{0: int, 1: string} pending migrations, the last one that ran */
    public static function migrations(): array
    {
        try {
            $m = app('migrator');
            $files = array_keys($m->getMigrationFiles([database_path('migrations')]));
            $ran = $m->getRepository()->repositoryExists() ? $m->getRepository()->getRan() : [];
            $last = collect($ran)->sort()->last() ?? '—';

            return [count(array_diff($files, $ran)), str($last)->limit(48)->toString()];
        } catch (\Throwable) {
            return [0, '—'];
        }
    }

    /** Settings that are set or missing. Shows only “naka-set” or “kulang”, never the value. @return list<array{k: string, ok: bool, note: string}> */
    public static function settings(): array
    {
        $url = (string) config('app.url');
        $bucket = Schema::hasTable('storage_buckets') && \App\Models\Photos\StorageBucket::query()->get()->contains(fn ($b) => $b->isSet());

        return [
            ['k' => 'APP_KEY', 'ok' => filled(config('app.key')), 'note' => 'huwag palitan kapag may laman na'],
            ['k' => 'APP_URL', 'ok' => filled($url) && ! str_ends_with($url, '/'), 'note' => str_ends_with($url, '/') ? 'may “/” sa dulo: tanggalin' : $url],
            ['k' => 'APP_DEBUG', 'ok' => ! (config('app.debug') && app()->environment('production')), 'note' => config('app.debug') ? 'naka-on' : 'naka-off'],
            ['k' => 'Database', 'ok' => static::dbOk(), 'note' => config('database.connections.'.config('database.default').'.database')],
            ['k' => 'Mail', 'ok' => filled(config('mail.mailers.'.config('mail.default').'.host')) || config('mail.default') === 'log', 'note' => (string) config('mail.default')],
            ['k' => 'Photo storage (R2)', 'ok' => $bucket, 'note' => $bucket ? 'Settings › Photo storage' : 'wala pa: nasa server ang photos'],
        ];
    }

    /** The last errors in the log, newest first. @return list<array{t: string, m: string}> */
    public static function errors(int $n = 20): array
    {
        $f = static::logFile();
        if (! $f) {
            return [];
        }
        $size = filesize($f);
        $h = fopen($f, 'r');
        fseek($h, max(0, $size - 400000));
        $chunk = (string) stream_get_contents($h);
        fclose($h);
        preg_match_all('/^\[(\d{4}-\d\d-\d\d \d\d:\d\d:\d\d)\] \w+\.(ERROR|CRITICAL|ALERT|EMERGENCY): (.*)$/m', $chunk, $mm, PREG_SET_ORDER);
        $out = [];
        foreach (array_reverse($mm) as $m) {
            $msg = preg_replace('/ \{.*$/', '', $m[3]);
            $out[] = ['t' => \Illuminate\Support\Carbon::parse($m[1])->format('M j · g:i A'), 'm' => str($msg)->limit(220)->toString()];
            if (count($out) >= $n) {
                break;
            }
        }

        return $out;
    }

    protected static function logFile(): ?string
    {
        $files = glob(storage_path('logs/laravel*.log')) ?: [];
        usort($files, fn ($a, $b) => filemtime($b) <=> filemtime($a));

        return $files[0] ?? null;
    }

    protected static function dbOk(): bool
    {
        try {
            DB::select('select 1');

            return true;
        } catch (\Throwable) {
            return false;
        }
    }

    /** Days until the site's certificate runs out (looked at once every 6 hours). */
    public static function sslDays(): ?int
    {
        $host = parse_url((string) config('app.url'), PHP_URL_HOST);
        if (! $host || ! str_starts_with((string) config('app.url'), 'https') || in_array($host, ['localhost', '127.0.0.1'], true) || str_ends_with($host, '.test')) {
            return null;
        }

        return Cache::remember('dev.ssl.'.$host, 21600, function () use ($host) {
            try {
                $ctx = stream_context_create(['ssl' => ['capture_peer_cert' => true, 'verify_peer' => false, 'verify_peer_name' => false]]);
                $c = @stream_socket_client('ssl://'.$host.':443', $e, $es, 3, STREAM_CLIENT_CONNECT, $ctx);
                if (! $c) {
                    return null;
                }
                $cert = openssl_x509_parse(stream_context_get_params($c)['options']['ssl']['peer_certificate'] ?? null);

                return $cert ? (int) floor(($cert['validTo_time_t'] - time()) / 86400) : null;
            } catch (\Throwable) {
                return null;
            }
        });
    }

    public static function size(int $b): string
    {
        foreach (['B', 'KB', 'MB', 'GB'] as $u) {
            if ($b < 1024) {
                return round($b, 1).' '.$u;
            }
            $b /= 1024;
        }

        return round($b, 1).' TB';
    }
}
DISPATCH_FILE_END_20

# ---------------------------------------------------------------- app/Support/Dev/SetupGuide.php
mkdir -p 'app/Support/Dev'
cat > 'app/Support/Dev/SetupGuide.php' <<'DISPATCH_FILE_END_21'
<?php

namespace App\Support\Dev;

use App\Models\User;
use Illuminate\Support\Collection;
use Illuminate\Support\Facades\Cache;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schema;

/**
 * Part 49 (board 90 v2): looks at the data and says, for each step of the Setup guide,
 * ok (tapos) · miss (kulang: no data yet) · bad (mali: data that will cause trouble) · todo (hindi pa) · opt (optional, not used).
 * Only reads. Kept for 5 minutes; “Tingnan ulit” clears it.
 */
class SetupGuide
{
    public const SEV = ['Mataas' => 3, 'Katamtaman' => 2, 'Mababa' => 1];

    /** @return array<string, array{st: string, probs: list<array{k: string, sev: string, t: string, why: string}>}> */
    public static function results(bool $fresh = false): array
    {
        if ($fresh) {
            Cache::forget('dev.setup');
        }

        return Cache::remember('dev.setup', 300, function () {
            $out = [];
            foreach (array_keys(SetupSteps::ALL) as $key) {
                try {
                    $out[$key] = static::check($key);
                } catch (\Throwable $e) {
                    $out[$key] = ['st' => 'todo', 'probs' => []];
                }
            }

            return $out;
        });
    }

    /** Problems of all steps, worst first. @return Collection<int, array> */
    public static function problems(?string $kind = null): Collection
    {
        return collect(static::results())->flatMap(fn ($r, $key) => collect($r['probs'])->map(fn ($p) => $p + ['step' => $key]))
            ->when($kind, fn ($c) => $c->where('k', $kind))->sortByDesc(fn ($p) => self::SEV[$p['sev']] ?? 0)->values();
    }

    /** Ready for the final refresh (go-live): nothing missing or wrong, and the test run done. */
    public static function readyToGoLive(): bool
    {
        $r = static::results();

        return static::problems()->isEmpty() && ($r['testrun']['st'] ?? '') === 'ok';
    }

    protected static function p(string $k, string $sev, string $t, string $why): array
    {
        return ['k' => $k, 'sev' => $sev, 't' => $t, 'why' => $why];
    }

    protected static function res(array $probs, bool $has, bool $optional = false): array
    {
        $st = collect($probs)->contains('k', 'bad') ? 'bad' : (collect($probs)->contains('k', 'miss') ? 'miss' : ($has ? 'ok' : ($optional ? 'opt' : 'todo')));

        return ['st' => $st, 'probs' => $probs];
    }

    protected static function has(string $t): bool
    {
        return Schema::hasTable($t) && DB::table($t)->exists();
    }

    protected static function setting(string $prefix): bool
    {
        return Schema::hasTable('app_settings') && DB::table('app_settings')->where('key', 'like', $prefix.'%')->whereNotNull('value')->exists();
    }

    /** Users by account code, developers left out. */
    protected static function users(string $code)
    {
        return User::query()->where('is_active', true)->whereHas('panelcategory', fn ($q) => $q->where('code', $code))
            ->when(Schema::hasColumn('users', 'is_developer'), fn ($q) => $q->where(fn ($w) => $w->where('is_developer', false)->orWhereNull('is_developer')));
    }

    protected static function norm(?string $s): string
    {
        return trim(preg_replace('/\s+/', ' ', mb_strtoupper((string) $s)));
    }

    protected static function names(Collection $c, int $n = 3): string
    {
        return $c->take($n)->join(', ').($c->count() > $n ? ' at '.($c->count() - $n).' pa' : '');
    }

    protected static function check(string $key): array
    {
        $hubs = fn () => DB::table('logistichubs')->where('is_active', true)->where('is_company', true)->get(['id', 'hub_name']);

        return match ($key) {
            'company' => (function () {
                $c = Schema::hasTable('companyprofiles') ? DB::table('companyprofiles')->first() : null;
                $probs = $c && blank($c->company_logo) ? [static::p('miss', 'Mababa', 'Walang logo sa Company info', 'Walang logo ang resibo at ang panel.')] : [];

                return static::res($probs, (bool) $c);
            })(),
            'accounts' => (function () {
                $codes = DB::table('panelcategories')->pluck('code')->all();
                $miss = array_diff(['adm', 'whse', 'co', 'drv'], $codes);
                $probs = $miss ? [static::p('bad', 'Mataas', 'Kulang ang account type: '.implode(', ', $miss), 'Walang makakapag-login sa panel na iyon.')] : [];
                if (! DB::table('workpositions')->where('is_crew', true)->exists()) {
                    $probs[] = static::p('miss', 'Katamtaman', 'Walang Job position na crew (Driver o Helper)', 'Walang mapipiling crew sa truck.');
                }

                return static::res($probs, (bool) $codes);
            })(),
            'warehouses' => (function () {
                $n = DB::table('warehouses')->count();
                $probs = $n && ! DB::table('warehouses')->where('is_default', true)->exists() ? [static::p('bad', 'Katamtaman', 'Walang default na bodega', 'Hindi alam ng system kung saan ilalagay ang bagong container.')] : [];

                return static::res($probs, $n > 0);
            })(),
            'hubs' => static::res([], DB::table('logistichubs')->where('is_active', true)->exists()),
            'routeareas' => static::res([], static::has('routeareas')),
            'hubareas' => (function () use ($hubs) {
                if (! Schema::hasTable('hub_areas')) {
                    return static::res([], false);
                }
                $probs = [];
                $areaHubs = DB::table('hub_areas')->distinct()->pluck('logistichub_id')->all();
                $none = $hubs()->whereNotIn('id', $areaHubs)->pluck('hub_name');
                if ($none->isNotEmpty()) {
                    $probs[] = static::p('miss', 'Katamtaman', 'Walang Hub area: '.static::names($none), 'Walang box na mapupunta sa hub na iyon.');
                }
                $covered = DB::table('hub_areas')->pluck('province')->map(fn ($p) => static::norm($p))->filter()->unique()->flip();
                if ($covered->isNotEmpty()) {
                    $open = DB::table('invoices')->where(fn ($q) => $q->where('is_delivered', false)->orWhereNull('is_delivered'))->whereNotNull('receiver_province')
                        ->selectRaw('receiver_province p, count(*) n')->groupBy('receiver_province')->get()
                        ->filter(fn ($r) => ! $covered->has(static::norm($r->p)))->sortByDesc('n');
                    foreach ($open->take(3) as $r) {
                        $probs[] = static::p('bad', 'Mataas', number_format($r->n).' box sa '.$r->p.': walang Hub area', 'Mapupunta sa Addresses to check; walang hub na magde-deliver.');
                    }
                }

                return static::res($probs, DB::table('hub_areas')->exists());
            })(),
            'coverage' => static::res([], static::has('warehouse_coverages')),
            'sections' => (function () {
                if (! Schema::hasTable('wh_sections')) {
                    return static::res([], false);
                }
                $probs = [];
                $secs = DB::table('wh_sections')->where('is_active', true)->get(['warehouse_id', 'code', 'provinces']);
                foreach ($secs->groupBy('warehouse_id') as $list) {
                    $seen = [];
                    foreach ($list as $s) {
                        foreach ((array) json_decode((string) $s->provinces, true) as $p) {
                            $seen[static::norm($p)][] = $s->code;
                        }
                    }
                    foreach ($seen as $p => $codes) {
                        if (count(array_unique($codes)) > 1) {
                            $probs[] = static::p('bad', 'Mataas', 'Section '.implode(' at ', array_unique($codes)).': parehong may '.mb_convert_case($p, MB_CASE_TITLE), 'Hindi alam ng Scan app kung saan ilalagay ang box.');
                        }
                    }
                }
                if ($secs->isNotEmpty()) {
                    $n = DB::table('invoices')->where('is_verified', true)->where(fn ($q) => $q->where('is_delivered', false)->orWhereNull('is_delivered'))->whereNull('wh_section_id')->count();
                    if ($n) {
                        $probs[] = static::p('miss', 'Katamtaman', number_format($n).' box sa bodega na walang section', 'Lalabas sa “Hindi nabilang kahit saan” hanggang mabilang ang mga section.');
                    }
                }

                return static::res(array_slice($probs, 0, 5), $secs->isNotEmpty());
            })(),
            'ports' => (function () {
                $sea = Schema::hasColumn('logistichubs', 'by_sea') && DB::table('logistichubs')->where('is_active', true)->where('by_sea', true)->exists();
                $probs = $sea && ! static::has('ports') ? [static::p('miss', 'Katamtaman', 'May hub na by sea pero walang Port', 'Hindi makakagawa ng Sea shipment.')] : [];

                return static::res($probs, static::has('ports'), ! $sea);
            })(),
            'consolidators' => static::res([], DB::table('consolidators')->exists()),
            'boxes' => (function () {
                // Missing box, Left behind, Unmanifested box are made by the system when needed; Damaged is the one people need
                $issues = DB::table('boxissues')->pluck('issue_type');
                $probs = $issues->isNotEmpty() && ! $issues->contains(fn ($t) => str_contains(mb_strtolower((string) $t), 'damag')) ? [static::p('miss', 'Mababa', 'Walang Box issue type na Damaged', 'Ito ang gamit ng Driver app at ng photo check para sa sirang box.')] : [];

                return static::res($probs, static::has('box_sizes') || $issues->isNotEmpty());
            })(),
            'photos' => (function () {
                $set = Schema::hasTable('storage_buckets') && \App\Models\Photos\StorageBucket::query()->get()->contains(fn ($b) => $b->isSet());
                $photos = static::has('box_photos') || static::has('delivery_signatures');

                return static::res($set ? [] : ($photos ? [static::p('miss', 'Mataas', 'Walang Photo storage (R2)', 'Nasa server ang photos; mapupuno ang disk.')] : []), $set);
            })(),
            'users' => (function () {
                $probs = [];
                if (! static::users('whse')->exists()) {
                    $probs[] = static::p('miss', 'Katamtaman', 'Walang user ng bodega (whse)', 'Walang makakapag-unload sa Scan app.');
                }

                return static::res($probs, static::users('adm')->exists());
            })(),
            'drivers' => (function () {
                $bad = static::users('drv')->whereHas('workposition', fn ($q) => $q->where('is_crew', false))->pluck('first_name');
                $probs = $bad->isNotEmpty() ? [static::p('bad', 'Katamtaman', static::names($bad).' (drv): hindi crew ang posisyon', 'Hindi sila mapipili bilang crew ng truck.')] : [];

                return static::res($probs, static::users('drv')->exists());
            })(),
            'trucks' => (function () {
                $crewed = DB::table('truckcrews')->distinct()->pluck('truck_id');
                $bare = DB::table('trucks')->where('is_active', true)->whereNotIn('id', $crewed)->pluck('plate_no');
                $probs = $bare->isNotEmpty() ? [static::p('bad', 'Katamtaman', 'Truck na walang crew: '.static::names($bare), 'Walang makakakita ng trip ng truck na ito sa Driver app.')] : [];

                return static::res($probs, DB::table('trucks')->where('is_active', true)->exists());
            })(),
            'rules' => (function () {
                $probs = [];
                if (! static::has('ai_aging_limits')) {
                    $probs[] = static::p('miss', 'Mababa', 'Default pa ang Aging limits', 'Baka hindi tugma sa bilis ng inyong delivery; tingnan sa Aging limits.');
                }

                return static::res($probs, static::setting('rules.') || static::has('ai_aging_limits'));
            })(),
            'fuel' => static::res([], static::setting('fuel.') || static::setting('track.')),
            'hubusers' => (function () use ($hubs) {
                $company = $hubs()->pluck('id');
                $wrong = static::users('co')->whereNotIn('logistichub_id', $company)->pluck('first_name');
                $probs = $wrong->isNotEmpty() ? [static::p('bad', 'Mataas', static::names($wrong).' (co): naka-hub na hindi partner', 'Makikita nila ang box ng ibang hub. Ilagay ang tamang partner hub.')] : [];
                $none = $hubs()->reject(fn ($h) => static::users('co')->where('logistichub_id', $h->id)->exists())->pluck('hub_name');
                if ($none->isNotEmpty()) {
                    $probs[] = static::p('miss', 'Katamtaman', 'Walang user ang '.static::names($none), 'Walang tatanggap ng truck sa hub na iyon.');
                }

                return static::res($probs, static::users('co')->exists());
            })(),
            'hubfleet' => (function () use ($hubs) {
                $probs = [];
                $none = $hubs()->reject(fn ($h) => DB::table('trucks')->where('is_active', true)->where('logistichub_id', $h->id)->exists())->pluck('hub_name');
                if ($none->isNotEmpty()) {
                    $probs[] = static::p('miss', 'Katamtaman', 'Walang truck ang '.static::names($none), 'Hindi makakagawa ng sariling trip ang hub.');
                }

                return static::res($probs, $hubs()->isNotEmpty() && $none->count() < $hubs()->count());
            })(),
            'myarea' => (function () {
                $open = Schema::hasTable('hub_area_requests') ? DB::table('hub_area_requests')->where('status', 'pending')->count() : 0;
                $probs = $open ? [static::p('miss', 'Mababa', $open.' bukas na request sa Hub areas', 'May hub na humihingi ng pagbabago sa lugar nila.')] : [];

                return static::res($probs, static::has('hub_areas'));
            })(),
            'phones' => (function () {
                $people = static::users('drv')->pluck('first_name', 'id');
                $seen = \App\Support\People\People::lastActive($people->keys()->all());
                $never = $people->reject(fn ($n, $id) => isset($seen[$id]));
                $probs = $seen && $never->isNotEmpty() ? [static::p('miss', 'Katamtaman', $never->count().' driver: hindi pa nakaka-login', 'Hindi pa naka-install o hindi pa nasubukan ang Driver app.')] : [];

                return static::res($probs, (bool) $seen);
            })(),
            'hubcounts' => static::res([], Schema::hasColumn('logistichubs', 'count_mode') && DB::table('logistichubs')->where('count_mode', '!=', 'off')->exists(), true),
            'sms' => static::res([], static::setting('sms.key'), true),
            'ai' => static::res([], Schema::hasTable('ai_settings') && \App\Models\Ai\AiSetting::current()->hasKey(), true),
            'print' => static::res([], static::setting('print.') || static::has('brand_assets')),
            'connections' => static::res([], Schema::hasTable('connector_links') && DB::table('connector_links')->whereNotNull('paired_at')->exists()),
            'testrun' => static::res([], Schema::hasTable('delivery_signatures') && DB::table('delivery_signatures')->whereNotNull('signed_at')->exists()),
            default => ['st' => 'todo', 'probs' => []],
        };
    }
}
DISPATCH_FILE_END_21

# ---------------------------------------------------------------- app/Support/Dev/SetupSteps.php
mkdir -p 'app/Support/Dev'
cat > 'app/Support/Dev/SetupSteps.php' <<'DISPATCH_FILE_END_22'
<?php

namespace App\Support\Dev;

/**
 * Part 49 (board 90 v2): the 27 steps of the Setup guide, in order. Words only; the checks are in SetupGuide.
 * key => [phase, name, menu, page (admin class short name or null), who, when, why, need, how[], cols[], rows[][], checks[], oops[]]
 */
class SetupSteps
{
    public const PHASES = [
        ['Ang kumpanya', 'Araw 1'],
        ['Mga lugar at bodega', 'Bago ang 1st container'],
        ['Container at box', 'Bago ang 1st unload'],
        ['Mga tao at truck', 'Bago ang 1st trip'],
        ['Partner hub at phones', 'Bago sumali ang hub'],
        ['Resibo, connector, test run', 'Bago ang go-live'],
    ];

    public const WHO = ['dev' => ['Dev', 'Developer (ikaw)'], 'off' => ['Office', 'Office admin'], 'hub' => ['Hub', 'Partner hub, kasama ang office'], 'all' => ['Lahat', 'Office, bodega, hub at driver']];

    public const ALL = [
        'company' => [0, 'Company info', 'Admin › Settings · company & people › Company info', 'Pages\\Companyinfo', 'off', 'Araw 1, bago ang lahat.', 'Lumalabas sa bawat resibo at sa itaas ng bawat panel.', 'Wala, ito ang una.',
            ['Buksan ang Company info.', 'Ilagay ang pangalan, address, email at telepono.', 'I-upload ang logo (parisukat, 512×512).', 'Save.'],
            ['Field', 'Halimbawa'], [['Pangalan', 'Dispatch System Inc.'], ['Address', '1 Main St, Poblacion, Makati'], ['Telepono', '0917 000 0000'], ['Logo', 'logo.png · 512×512']],
            ['Lumalabas ang logo sa resibo ng test delivery'], ['Malabo o pahabang logo']],
        'accounts' => [0, 'Account types at Job positions', 'Admin › Settings · company & people › Account types', 'Resources\\PanelcategoryResource', 'dev', 'Araw 1, bago gumawa ng user.', 'Ang account type ang nagbubukas ng panel ng tao.', 'Company info',
            ['Tiyaking may adm, whse, co, drv (eksaktong ganito ang sulat).', 'Sa Job positions: gumawa ng Driver at Helper (i-check ang crew), at Staff.'],
            ['Code', 'Para kanino', 'Panel'], [['adm', 'Office', 'Admin /'], ['whse', 'Bodega', '/warehouse, /scan'], ['co', 'Partner hub', '/company, /scan'], ['drv', 'Driver at helper', '/delivery']],
            ['Apat na code, eksaktong ganito ang sulat'], ['Pinalitan ang code: wala nang makakapag-login']],
        'warehouses' => [0, 'Warehouses', 'Admin › Settings · places & routes › Warehouses', 'Resources\\Warehouses\\WarehouseResource', 'off', 'Araw 1.', 'Dito naka-unload ang bawat container.', 'Company info',
            ['New warehouse: pangalan, address, lungsod.', 'I-check ang Default sa pangunahing bodega.'],
            ['Pangalan', 'Lungsod', 'Default'], [['Manila Warehouse', 'Pasig', 'Oo'], ['Cebu Warehouse', 'Mandaue', 'Hindi']],
            ['Lumalabas sa Containers › New'], ['Walang default na bodega']],
        'hubs' => [0, 'Logistic hubs', 'Admin › Settings · places & routes › Logistic hubs', 'Resources\\Logistichubs\\LogistichubResource', 'off', 'Araw 1. Isang hub bawat partner.', 'Ang hub ang nagde-deliver; nakatali rito ang trip, user, truck at bilangan.', 'Warehouses',
            ['Gawin ang main hub (atin).', 'Gawin ang bawat partner hub: i-check ang Company hub at Active.', 'Ilagay ang address at contact ng hub.'],
            ['Code', 'Hub', 'Uri', 'Active'], [['MNL', 'Manila Main Hub', 'Main (atin)', 'Oo'], ['CEB', 'Cebu Partner Hub', 'Company hub ✓', 'Oo'], ['DVO', 'Davao Partner Hub', 'Company hub ✓', 'Oo']],
            ['Lumalabas ang hub sa Plan trips'], ['Hindi naka-check ang Company hub']],
        'routeareas' => [1, 'Route areas', 'Admin › Settings · places & routes › Route areas', 'Resources\\RouteareaResource', 'off', 'Bago ang 1st container.', 'Pinagpapangkat ang mga lugar para sa trip.', 'Logistic hubs',
            ['Gumawa ng route area bawat grupo ng lugar na sabay idine-deliver.'],
            ['Route area', 'Mga lugar'], [['Metro Manila North', 'QC, Caloocan, Valenzuela'], ['Cebu Metro', 'Cebu City, Mandaue, Lapu-Lapu']],
            ['Bawat box ay may route area pagkatapos ng unload'], ['Isang lungsod sa dalawang route area']],
        'hubareas' => [1, 'Hub areas at Hub islands', 'Admin › Settings · places & routes › Hub areas', 'Pages\\HubAreas', 'off', 'Bago ang 1st container.', 'Dito nalalaman kung aling hub ang magde-deliver sa address ng box.', 'Logistic hubs, Route areas',
            ['Piliin ang hub.', 'Idagdag ang mga probinsya at lungsod na sakop nito.', 'Sa Hub islands: aling isla ang bawat hub (para sa barko o RoRo).'],
            ['Probinsya', 'Hub', 'Isla'], [['Metro Manila', 'Manila Main Hub', 'Luzon'], ['Cebu, Bohol', 'Cebu Partner Hub', 'Visayas'], ['Davao del Sur', 'Davao Partner Hub', 'Mindanao']],
            ['Walang box sa Addresses to check pagkatapos ng unload'], ['May probinsyang naiwan']],
        'coverage' => [1, 'Maps at Warehouse coverage', 'Admin › Settings · places & routes › Warehouse coverage', 'Pages\\WarehouseCoverage', 'off', 'Bago ang 1st container.', 'Aling bodega ang humahawak sa bawat lugar, at ang mapa para sa trip.', 'Warehouses, Hub areas',
            ['Sa Warehouse coverage: itali ang mga probinsya sa bodega.', 'Sa Maps & routes: tingnan kung tama ang pin ng bawat hub.'],
            ['Bodega', 'Sakop'], [['Manila Warehouse', 'Luzon, Visayas, Mindanao'], ['Cebu Warehouse', 'Cebu, Bohol (direkta)']],
            ['Tama ang bodega sa bawat bagong container'], ['Maling pin ng hub sa mapa']],
        'sections' => [1, 'Warehouse sections', 'Admin › Settings · places & routes › Warehouse sections', 'Pages\\WarehouseSections', 'off', 'Bago ang 1st unload.', 'Sa unload, sinasabi ng Scan app kung saang section ilalagay ang box. Base rin ito ng Count a section.', 'Warehouses, Hub areas',
            ['Piliin ang bodega.', 'Gumawa ng section: code (A, B…), pangalan, kulay.', 'Idagdag ang mga probinsya ng bawat section. Isang probinsya, isang section lang.', 'I-print ang QR label ng bawat section at idikit sa sahig o rack.'],
            ['Section', 'Pangalan', 'Mga probinsya', 'Kulay'], [['A', 'Cebu', 'Cebu, Bohol', 'Dilaw'], ['B', 'Leyte', 'Leyte, Samar', 'Asul'], ['C', 'Davao', 'Davao del Sur', 'Berde'], ['D', 'Manila', 'Metro Manila, Rizal', 'Pula']],
            ['Sa Scan app › Unload: “Section A · Cebu” sa box na pang-Cebu', 'Walang box na “walang section”'], ['Dalawang section para sa iisang probinsya']],
        'ports' => [1, 'Ports at Forwarders (kung may barko)', 'Admin › Settings · places & routes › Ports, Forwarders', 'Pages\\Ports', 'off', 'Bago ang 1st sea shipment.', 'Para sa box na isinasakay sa barko papuntang partner hub.', 'Hub islands',
            ['Idagdag ang mga pantalan.', 'Idagdag ang forwarder at ang mga ruta nila.'],
            ['Port', 'Forwarder', 'Ruta'], [['Manila North Harbor', '2GO Freight', 'Manila → Cebu'], ['Cebu Pier 4', '2GO Freight', 'Cebu → Davao']],
            ['Lumalabas sa Sea shipments › New'], ['Walang port ang isla ng hub']],
        'consolidators' => [2, 'Consolidators at Agents', 'Admin › Settings · trucks & boxes › Consolidators', 'Resources\\ConsolidatorResource', 'off', 'Bago ang 1st container.', 'Galing sa consolidator ang container at listahan ng box.', 'Warehouses',
            ['Gumawa ng consolidator: code at pangalan.', 'Idagdag ang mga agent kung meron.'],
            ['Code', 'Consolidator', 'Lugar'], [['FX', 'Forex Cargo', 'Calgary, AB'], ['IX', 'Icargo Xpress', 'Calgary, AB']],
            ['Lumalabas sa Containers › New'], ['Hindi tugma ang code sa location code ng manifest']],
        'boxes' => [2, 'Box sizes at Box issue types', 'Admin › Settings · trucks & boxes › Box sizes', 'Pages\\BoxSizeSettings', 'off', 'Bago ang 1st unload.', 'Para sa espasyo sa truck at sa mga problema ng box.', 'Consolidators',
            ['Box sizes: pagsamahin ang pareho pero iba ang sulat (“Bulilit” = “Small”).', 'Box issue types: may Damaged. (Ang Missing box, Left behind at Unmanifested box ay kusang ginagawa ng system.)'],
            ['Box size', 'Espasyo', 'Kapareho'], [['Regular', '1.0', 'REG, Standard'], ['Jumbo', '1.8', 'XL, X-LARGE'], ['Bulilit', '0.5', 'Small']],
            ['Walang “hindi kilalang size” sa container'], ['Walang Damaged: walang uri para sa sirang box']],
        'photos' => [2, 'Box photos at Photo storage', 'Admin › Settings · trucks & boxes › Photo storage', 'Pages\\PhotoStorage', 'dev', 'Bago ang 1st unload.', 'Dito naka-save ang photo ng box at ng delivery.', 'Isang R2 bucket',
            ['Sa Photo storage: ilagay ang R2 bucket at i-test.', 'Sa Box photo settings: kailan kailangan ng photo, gaano katagal itatago.'],
            ['Setting', 'Halimbawa'], [['Storage', 'R2 · dispatch-photos'], ['Itago', '90 araw'], ['Photo sa unload', 'Optional · hindi humaharang']],
            ['May photo sa resibo ng test delivery'], ['Key na nailagay sa chat']],
        'users' => [3, 'Users ng office at bodega', 'Admin › Settings · company & people › Users', 'Resources\\UserResource', 'off', 'Bago ang 1st unload.', 'Bawat tao may sariling login; naka-record kung sino ang gumawa.', 'Account types, Warehouses, Hubs',
            ['New user: pangalan, email, account type.', 'Ilagay ang hub at bodega niya.', 'Active: on.'],
            ['Tao', 'Account', 'Hub', 'Bodega'], [['Ramon Cruz', 'adm', 'Manila Main Hub', 'Manila Warehouse'], ['Wade Santos', 'whse', 'Manila Main Hub', 'Manila Warehouse']],
            ['Nakakapag-login sa tamang panel'], ['Iisang account para sa lahat ng tao sa bodega']],
        'drivers' => [3, 'Mga driver at helper', 'Admin › Settings · company & people › Users', 'Resources\\UserResource', 'off', 'Bago ang 1st trip.', 'Ang driver ang makakakita ng trip sa Driver app.', 'Job positions (crew)',
            ['New user: account drv, posisyon Driver o Helper (crew).', 'Ilagay ang hub ng driver.', 'Mobile number para sa tawag ng office.'],
            ['Tao', 'Account', 'Posisyon', 'Hub'], [['Pedro Lim', 'drv', 'Driver', 'Manila Main Hub'], ['Jun Bautista', 'drv', 'Helper', 'Manila Main Hub']],
            ['Lumalabas sa Truck teams bilang crew'], ['Hindi crew ang posisyon: hindi mapipili sa truck']],
        'trucks' => [3, 'Trucks at Truck teams', 'Admin › Settings · trucks & boxes › Trucks', 'Pages\\Fleet', 'off', 'Bago ang 1st trip.', 'Kailangan ng truck at crew ang bawat trip.', 'Mga driver at helper',
            ['Trucks: plate, uri, kapasidad, hub.', 'Truck teams: itali ang driver at helper sa truck.', 'Rental trucks: kung may inuupahan, ilagay ang mga araw.'],
            ['Plate', 'Uri', 'Kapasidad', 'Crew'], [['GAB 5678', '6-wheeler', '150 box', 'Pedro + Jun'], ['NBC 2201', 'L300 van', '60 box', 'Carlo']],
            ['Lumalabas sa Plan trips', 'Nakikita ng driver ang trip'], ['Walang crew ang truck']],
        'rules' => [3, 'Trip rules at Aging limits', 'Admin › Settings · trucks & boxes › Trip rules, Aging limits', 'Pages\\TripRules', 'off', 'Bago ang 1st trip.', 'Ang mga patakaran ng Plan trips, at kailan “matagal na” ang box.', 'Trucks',
            ['Trip rules: sino ang puwedeng lumampas, at ang mga dahilan.', 'Aging limits: ilang araw sa bodega at sa hub bago magbabala.'],
            ['Setting', 'Halimbawa'], [['Lumampas sa kapasidad', 'Office lang'], ['Aging sa bodega', '5 araw'], ['Aging sa hub', '7 araw']],
            ['May “Aging” sa Dashboard', 'Hindi lumalampas ang trip sa kapasidad'], ['Default pa ang aging: baka hindi tugma sa inyo']],
        'fuel' => [3, 'Fuel at Truck tracking', 'Admin › Settings · trucks & boxes › Fuel settings', 'Pages\\FuelSettings', 'off', 'Bago ang 1st trip.', 'Para sa gastos sa fuel at kung nasaan ang truck.', 'Trucks',
            ['Fuel: presyo ng diesel at gasolina, limit bawat trip.', 'Tracking: gaano kadalas, at kailan magbabala.'],
            ['Setting', 'Halimbawa'], [['Diesel', '₱62 / L'], ['Tracking', 'bawat 5 minuto'], ['Babala', 'tumigil ng 30 minuto']],
            ['Nakikita ang truck sa Truck tracking'], ['Naka-off ang location sa phone ng driver']],
        'hubusers' => [4, 'Users ng partner hub', 'Admin › Settings · company & people › Users', 'Resources\\UserResource', 'off', 'Kapag pumayag ang hub, bago ang 1st trip papunta sa kanila.', 'Ang hub ang tatanggap, magpaplano at magde-deliver ng sarili nilang box.', 'Logistic hubs (company hub ✓)',
            ['New user: account co.', 'Hub: ang partner hub nila (hindi ang Manila).', 'Isang account bawat tao sa hub.'],
            ['Tao', 'Account', 'Hub'], [['Liza Reyes', 'co', 'Cebu Partner Hub'], ['Carla Diaz', 'co', 'Cebu Partner Hub']],
            ['Sa /company, mga box ng sariling hub lang ang makikita'], ['Naka-main hub: makikita ang box ng iba']],
        'hubfleet' => [4, 'Driver at truck ng hub', 'Company panel › Drivers, Fleet (gawa ng hub)', null, 'hub', 'Bago ang 1st Hub load ng hub.', 'Ang hub ang nagde-deliver gamit ang sarili nilang driver at truck.', 'Users ng partner hub',
            ['Ang hub mismo ang gagawa sa /company › Drivers at Fleet.', 'Itali ang driver sa truck nila.'],
            ['Truck', 'Uri', 'Driver'], [['CEB 1234', 'L300 van', 'Nonoy'], ['CEB 5566', 'Multicab', 'Boy']],
            ['Lumalabas sa Company › Plan trips'], ['Truck na walang driver']],
        'myarea' => [4, 'Lugar ng hub (My area)', 'Company panel › My area', null, 'hub', 'Bago ang 1st trip papunta sa hub.', 'Tinitingnan ng hub kung tama ang mga lungsod na sakop nila.', 'Hub areas',
            ['Buksan ng hub ang My area.', 'Sabihin sa office kung may kulang o sobra (request).'],
            ['Lungsod', 'Sakop'], [['Cebu City', 'Lahat ng barangay'], ['Lapu-Lapu', 'Lahat'], ['Bantayan', 'Hindi (barko pa)']],
            ['Walang bukas na request sa Hub areas'], ['Lungsod na sakop ng dalawang hub']],
        'phones' => [4, 'Scan app at Driver app sa phone', 'Company › Install apps · Warehouse › Install apps', null, 'all', 'Bago ang 1st unload (bodega) at 1st trip (driver).', 'Ang phone ang gamit sa pag-scan at pag-deliver.', 'Users',
            ['Buksan ang Install apps sa phone at sundan ang link (Add to Home Screen).', 'Payagan ang camera at location.', 'Mag-login: whse/co sa Scan app, drv sa Driver app.', 'Mag-scan ng isang test box.'],
            ['Phone ng', 'App', 'Pahintulot'], [['Wade (bodega)', 'Scan app', 'Camera'], ['Liza (Cebu hub)', 'Scan app', 'Camera'], ['Pedro (driver)', 'Driver app', 'Camera, location']],
            ['Lumalabas ang “Online · every scan is saved”'], ['Hindi pinayagan ang camera: walang scan']],
        'hubcounts' => [4, 'Hub counts (optional)', 'Admin › Settings · places & routes › Hub counts', 'Pages\\HubCountSettings', 'off', 'Kapag pumayag ang hub. Optional.', 'Bilangan ng box na hawak ng hub.', 'Users ng hub, Scan app',
            ['Piliin ang Off, Optional o Scheduled bawat hub.', 'Kung Scheduled: gaano kadalas, araw, aling box, palugit.'],
            ['Hub', 'Bilangan'], [['Cebu Partner Hub', 'Scheduled · Weekly · Lunes'], ['Davao Partner Hub', 'Optional']],
            ['Lumalabas ang Count our boxes sa Scan app ng hub'], ['In-Scheduled nang hindi kinakausap ang hub']],
        'sms' => [5, 'SMS (optional, may bayad)', 'Admin › Settings · messages & AI › SMS settings', 'Pages\\SmsSettings', 'dev', 'Kung gagamitin lang. Optional.', 'Text sa receiver kapag paparating at na-deliver ang box.', 'Account sa SMS provider',
            ['Ilagay ang key sa SMS settings.', 'I-on lang ang mga text na gusto.', 'Mag-test sa sariling number.'],
            ['Text', 'Halimbawa'], [['Paparating', 'Darating ang box mo bukas, Dec 1'], ['Na-deliver', 'Na-deliver ang INV00013. Salamat!']],
            ['Natanggap ang test SMS; nasa SMS log'], ['Hindi nag-test bago i-on']],
        'ai' => [5, 'AI (optional, may bayad)', 'Admin › Settings · messages & AI › AI', 'Pages\\AiSettings', 'dev', 'Kahit kailan. Optional.', 'Tumutulong sa trip, address, photos at manifest. Tingnan ang tab na “Paano gumagana ang AI”.', 'Account at key ng AI',
            ['Ilagay ang key sa Settings › AI.', 'I-on ang mga helper isa-isa, hindi lahat nang sabay.'],
            ['Helper', 'Simula'], [['AI address cleaning', 'On'], ['Trip helper', 'On'], ['AI photo check', 'Mamaya']],
            ['Hindi grey ang type box sa Plan trips'], ['Inasahang AI ang magpapasya: suhestiyon lang ito']],
        'print' => [5, 'Print at resibo', 'Admin › Settings · company & people › Print settings, App icons', 'Pages\\PrintSettings', 'off', 'Bago ang 1st delivery.', 'Hitsura ng resibo at ng icon ng app sa phone.', 'Company info',
            ['Piliin ang laki ng papel at ang mga ipapakita.', 'App icons: logo sa home screen ng phone.'],
            ['Setting', 'Halimbawa'], [['Papel', '80 mm thermal'], ['Ipakita', 'Pirma, photo, oras']],
            ['Tama ang resibo sa test delivery'], ['Maliit na logo sa icon']],
        'connections' => [5, 'Consolidator connections', 'Admin › Sea & partner hubs › Consolidator connections', 'Pages\\ConsolidatorConnections', 'dev', 'Huli, kapag gumagana na ang lahat.', 'Ipinapadala ang status ng box pabalik sa CMS ng consolidator.', 'Consolidators, connector sa CMS nila',
            ['I-install ang connector sa CMS (C10).', 'Status mapping: ✨ Suggest, saka i-check.', 'Mag-test ng isang status.'],
            ['Consolidator', 'Connector', 'Status'], [['Forex Cargo', 'C10', 'Arrived, Out for delivery, Delivered'], ['Icargo Xpress', 'wala pa', '—']],
            ['Lumalabas ang status sa CMS nila'], ['Inuna bago ang hub at section']],
        'testrun' => [5, 'Test run: isang container hanggang customer', 'Lahat ng panel', null, 'all', 'Isang araw bago ang go-live.', 'Dito mo makikita kung tama ang lahat bago ang totoong box.', 'Hakbang 1 hanggang 26',
            ['Admin › Containers: test container na may 10 box (o basahin ang manifest).', 'Scan app (bodega) › Unload: i-scan ang 10 box; tingnan ang section.', 'Admin › Plan trips: piliin ang hub at ang truck; Create trip.', 'Scan app › Pick boxes, tapos Load truck.', 'Scan app (hub) › Receive truck.', 'Company › Plan trips: trip ng hub; Hub load.', 'Driver app: Deliver, pirma at photo; tingnan ang resibo.', 'Count a section at Count our boxes: dapat 0 Missing.'],
            ['Hakbang', 'Sino', 'Inaasahan'], [['Unload', 'Bodega · Scan app', '10 / 10, may section'], ['Plan trips', 'Office · Admin', '1 trip, 10 box'], ['Receive truck', 'Hub · Scan app', '10 / 10'], ['Deliver', 'Driver app', 'resibo, pirma, photo']],
            ['May delivery na may pirma at photo', 'Walang pula sa Mali ang setup'], ['Sinimulan sa totoong container nang walang test']],
    ];
}
DISPATCH_FILE_END_22

# ---------------------------------------------------------------- app/Support/Dev/SystemSwitch.php
mkdir -p 'app/Support/Dev'
cat > 'app/Support/Dev/SystemSwitch.php' <<'DISPATCH_FILE_END_23'
<?php

namespace App\Support\Dev;

use App\Models\AppSetting;
use App\Models\Deliverylog;
use App\Models\Tripinvoice;
use App\Models\User;
use Filament\Notifications\Notification;
use Illuminate\Support\Facades\Schema;

/**
 * Part 49 (board 91): the whole system off, from the Developer panel.
 * Off = every panel shows the maintenance page and the scheduler stops; the Developer panel stays open.
 * "after" = it turns off by itself once the trips on the road are back.
 */
class SystemSwitch
{
    public const KEY = 'system.off';

    public const MESSAGE = 'May inaayos kami sa system. Pasensya na sa abala. Huwag munang mag-scan o mag-deliver.';

    /** @return array{mode: string, message: string, until: ?string, reason: string, by: ?int, at: ?string} */
    public static function state(): array
    {
        $v = AppSetting::get(self::KEY);
        $v = is_string($v) ? json_decode($v, true) : (is_array($v) ? $v : null);

        return ($v ?? []) + ['mode' => 'on', 'message' => self::MESSAGE, 'until' => null, 'reason' => '', 'by' => null, 'at' => null];
    }

    public static function isOff(): bool
    {
        if (! Schema::hasTable('app_settings')) {
            return false;
        }
        $s = static::state();
        if ($s['mode'] === 'pending' && static::onRoad()['trips'] === 0) {
            // "after today's trips": the last truck is back, so the system goes off now
            static::save(['mode' => 'off', 'at' => now()->toIso8601String()] + $s);
            Dev::log('system_off', ['reason' => $s['reason'], 'auto' => true], 'done', $s['by'] ? User::find($s['by']) : null);
            static::tellOffice('Naka-off na ang system', $s['message']);

            return true;
        }

        return $s['mode'] === 'off';
    }

    public static function isPending(): bool
    {
        return static::state()['mode'] === 'pending';
    }

    /** Trips out now (taken, not back) and the boxes still on them. @return array{trips: int, boxes: int} */
    public static function onRoad(): array
    {
        if (! Schema::hasColumn('deliverylogs', 'taken_at')) {
            return ['trips' => 0, 'boxes' => 0];
        }
        $ids = Deliverylog::whereNotNull('taken_at')->whereNull('back_at')->whereNull('closed_at')->where('taken_at', '>=', now()->subDay())->pluck('id');
        $boxes = $ids->isEmpty() ? 0 : Tripinvoice::where(fn ($q) => $q->whereIn('deliverylog_id', $ids)->orWhereIn('deliveryloghub_id', $ids))
            ->where('is_loaded', true)->where(fn ($q) => $q->where('is_delivered', false)->orWhereNull('is_delivered'))->count();

        return ['trips' => $ids->count(), 'boxes' => $boxes];
    }

    public static function turnOff(User $by, string $reason, ?string $message = null, ?string $until = null, bool $afterTrips = false): void
    {
        $mode = $afterTrips && static::onRoad()['trips'] > 0 ? 'pending' : 'off';
        static::save(['mode' => $mode, 'message' => trim((string) $message) ?: self::MESSAGE, 'until' => $until ?: null, 'reason' => $reason, 'by' => $by->id, 'at' => now()->toIso8601String()]);
        Dev::log($mode === 'off' ? 'system_off' : 'system_pending', ['reason' => $reason, 'until' => $until], 'done', $by);
        static::tellOffice($mode === 'off' ? 'Naka-off ang system' : 'Mag-o-off ang system pagkatapos ng mga trip ngayong araw', $reason);
    }

    public static function turnOn(?User $by, string $why = ''): void
    {
        $s = static::state();
        static::save(['mode' => 'on', 'at' => now()->toIso8601String(), 'by' => $by?->id] + $s);
        Dev::log('system_on', ['reason' => $why], 'done', $by);
        static::tellOffice('Bukas na ulit ang system', $why ?: 'Puwede nang mag-scan at mag-deliver.');
    }

    protected static function save(array $s): void
    {
        AppSetting::put(self::KEY, json_encode($s));
    }

    /** Every on and off is told in the bell of the office: nothing is switched in secret. */
    protected static function tellOffice(string $title, string $body): void
    {
        try {
            $office = User::where('is_admin', true)->where('is_active', true)->whereHas('panelcategory', fn ($q) => $q->where('code', 'adm'))->get();
            Notification::make()->title($title)->body($body.' · Developer')->warning()->sendToDatabase($office);
        } catch (\Throwable $e) {
            report($e);
        }
    }
}
DISPATCH_FILE_END_23

# ---------------------------------------------------------------- bootstrap/providers.php (only adds DevPanelProvider; your other providers stay)
if ! grep -q "DevPanelProvider" bootstrap/providers.php; then
  php -r '$f="bootstrap/providers.php"; $s=file_get_contents($f); $s=preg_replace("/return \\[/", "return [\n    App\\Providers\\Filament\\DevPanelProvider::class,", $s, 1); file_put_contents($f, $s);'
fi
grep -q "DevPanelProvider" bootstrap/providers.php && echo "  ✓ DevPanelProvider added to bootstrap/providers.php"

# ---------------------------------------------------------------- database/migrations/2026_11_30_000056_create_developer_panel.php
mkdir -p 'database/migrations'
cat > 'database/migrations/2026_11_30_000056_create_developer_panel.php' <<'DISPATCH_FILE_END_25'
<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

/** Part 49 (boards 90 v2, 91, 92): the Developer panel. Adds only; nothing old is changed or removed. */
return new class extends Migration
{
    public function up(): void
    {
        if (! Schema::hasColumn('users', 'is_developer')) {
            Schema::table('users', function (Blueprint $table) {
                // given only with `php artisan dev:grant`, never from Admin › Users
                $table->boolean('is_developer')->default(false);
            });
        }
        if (! Schema::hasTable('dev_events')) {
            // the history of the Developer panel: system off/on, database refreshes, tools used
            Schema::create('dev_events', function (Blueprint $table) {
                $table->id();
                $table->string('kind', 32)->index();
                $table->string('status', 24)->default('done');
                $table->json('data')->nullable();
                $table->foreignId('user_id')->nullable();
                $table->timestamps();
            });
        }
    }

    public function down(): void
    {
        Schema::dropIfExists('dev_events');
        if (Schema::hasColumn('users', 'is_developer')) {
            Schema::table('users', fn (Blueprint $table) => $table->dropColumn('is_developer'));
        }
    }
};
DISPATCH_FILE_END_25

# ---------------------------------------------------------------- refresh-db.sh
cat > 'refresh-db.sh' <<'DISPATCH_FILE_END_26'
#!/usr/bin/env bash
# Dispatch System · Part 49: copy the old database into this system's database (same as Developer panel › Database refresh).
# No configuration: the old database is read from the .env of the old site next to this one.
#   bash refresh-db.sh                 test refresh (settings of the new system kept)
#   bash refresh-db.sh --no-settings   test refresh, everything replaced
#   bash refresh-db.sh --final         last refresh at go-live (locked after)
set -euo pipefail
cd "$(dirname "$0")"
PHP="${PHP:-$(ls -d /opt/plesk/php/*/bin/php 2>/dev/null | sort -V | tail -1)}"
PHP="${PHP:-php}"
OWNER="$(stat -c %U .)"
if [ "$(id -u)" = "0" ] && [ "$OWNER" != "root" ]; then
  exec sudo -u "$OWNER" "$PHP" artisan dev:refresh "$@"
fi
exec "$PHP" artisan dev:refresh "$@"
DISPATCH_FILE_END_26

# ---------------------------------------------------------------- resources/views/dev/maintenance.blade.php
mkdir -p 'resources/views/dev'
cat > 'resources/views/dev/maintenance.blade.php' <<'DISPATCH_FILE_END_27'
<!DOCTYPE html>
<html lang="tl">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Naka-maintenance · Dispatch System</title>
<style>
  body { margin: 0; min-height: 100vh; display: grid; place-items: center; background: #f3f6f8; color: #0e2433; font: 16px/1.5 system-ui, -apple-system, "Segoe UI", sans-serif; }
  main { max-width: 560px; padding: 40px 28px; text-align: center; }
  .ic { width: 64px; height: 64px; margin: 0 auto 18px; border-radius: 50%; background: #fff1dc; display: grid; place-items: center; font-size: 28px; }
  h1 { margin: 0 0 10px; font-size: 26px; font-weight: 900; }
  p { margin: 0 0 18px; color: #4a5d6b; }
  .until { display: inline-block; padding: 6px 16px; border-radius: 999px; background: #fff; border: 1px solid #dbe3e9; font-weight: 700; font-size: 14px; }
  small { display: block; margin-top: 18px; color: #8a9aa6; }
</style>
</head>
<body>
<main>
  <div class="ic" aria-hidden="true">🔧</div>
  <h1>Naka-maintenance ang system</h1>
  <p>{{ $message }}</p>
  @if ($until)<span class="until">Babalik bandang {{ \Illuminate\Support\Carbon::parse($until)->format('g:i A · M j') }}</span>@endif
  <small>Walang nawawalang data. I-refresh ang page pagkatapos.</small>
</main>
</body>
</html>
DISPATCH_FILE_END_27

# ---------------------------------------------------------------- resources/views/filament/auth/login-dev.blade.php
mkdir -p 'resources/views/filament/auth'
cat > 'resources/views/filament/auth/login-dev.blade.php' <<'DISPATCH_FILE_END_28'
{{-- Part 49: Developer panel sign-in. Same layout as Admin, red chip so it is never mistaken for it. --}}
<div class="ds-auth ds-auth--admin">
    <section class="ds-auth-admin__story">
        <x-auth.company tone="dark">
            <span class="ds-company__sub ds-company__sub--accent">Developer</span>
        </x-auth.company>
        <div class="ds-auth-admin__pitch">
            <h1>Developer panel</h1>
            <p>System status, Setup guide, Health, and Database refresh. Only developer accounts can sign in here.</p>
        </div>
        <div class="ds-auth-admin__foot">Dispatch &amp; delivery system</div>
        <div class="ds-auth-admin__ribs" aria-hidden="true"></div>
    </section>
    <section class="ds-auth__form-side">
        <div class="ds-auth__form">
            <span class="ds-auth__chip" style="background:#d64236;color:#fff">Developer</span>
            <h2 class="ds-auth__title">Sign in</h2>
            <p class="ds-auth__lead">Developer accounts are made on the server with <code>php artisan dev:grant</code>.</p>
            {{ $this->content }}
            <p class="ds-auth__help">Lost the password? On the server: <code>php artisan dev:reset-password your@email</code></p>
        </div>
    </section>
</div>
DISPATCH_FILE_END_28

# ---------------------------------------------------------------- resources/views/filament/dev/database-refresh.blade.php
mkdir -p 'resources/views/filament/dev'
cat > 'resources/views/filament/dev/database-refresh.blade.php' <<'DISPATCH_FILE_END_29'
<x-filament-panels::page>
@php
    $d = $p['data'] ?? [];
    $st = $p['status'] ?? null;
    $good = $st === 'done';
    $failed = in_array($st, ['failed', 'rolled_back'], true);
    $finished = $good || $failed;
@endphp
<div class="flex flex-col gap-5 text-[#0e2433] dark:text-white" @if ($running) wire:poll.2s @endif>
    @if (! $supported)
        <div class="rounded-2xl bg-[#f6f8fa] px-5 py-4 text-[14px] ring-1 ring-slate-200 dark:bg-white/5">Sa server lang ito gumagana (MySQL o MariaDB, may <code>mysqldump</code>). Sa Mac na naka-SQLite, walang lumang database na makokopya.</div>
    @else
    <div class="flex flex-wrap items-center gap-2">
        <small class="text-[13.5px] text-slate-500">Buong kopya ng luma papunta sa bago. Hindi binabago ang luma. May backup muna, at ibinabalik ang dati kapag may error.</small>
        <span class="ml-auto flex gap-2">
            @foreach (['test' => 'Test refresh', 'final' => 'Huling refresh (paglipat)'] as $k => $t)
                <button type="button" wire:click="$set('mode', '{{ $k }}')" @class(['h-9 rounded-xl px-3 text-[12.5px] font-bold', 'bg-[#0e2433] text-white' => $mode === $k, 'bg-[#f6f8fa] ring-1 ring-slate-200 dark:bg-white/5' => $mode !== $k])>{{ $t }}</button>
            @endforeach
        </span>
    </div>

    <div class="flex flex-col items-stretch gap-4 md:flex-row">
        <div class="flex flex-1 flex-col gap-1.5 rounded-2xl bg-white p-5 ring-1 ring-slate-200 dark:bg-white/5 dark:ring-white/10">
            <span class="flex flex-wrap items-center gap-2"><b class="text-[17px]">Luma · {{ $src['site'] ?? 'hindi makita' }}</b><span class="rounded-full bg-[#f6f8fa] px-2.5 py-0.5 text-[12px] font-extrabold ring-1 ring-slate-200 dark:bg-white/5">binabasa lang</span></span>
            <span class="font-mono text-[13.5px]">{{ $src['db'] ?? '—' }}</span>
            <small class="text-[13px] text-slate-500">{{ $src ? 'Nakita sa '.$src['path'].'/.env' : 'Walang nakitang lumang site sa tabi ng site na ito (folder na may .env, artisan at table na invoices).' }}</small>
        </div>
        <div class="hidden w-[110px] shrink-0 flex-col items-center justify-center text-center md:flex"><span class="text-[30px] text-slate-400">→</span><small class="text-[12px] font-bold text-slate-500">buong kopya</small></div>
        <div @class(['flex flex-1 flex-col gap-1.5 rounded-2xl p-5 ring-1', 'bg-[#17895e]/5 ring-[#17895e]/30' => $good, 'bg-white ring-slate-200 dark:bg-white/5 dark:ring-white/10' => ! $good])>
            <span class="flex flex-wrap items-center gap-2"><b class="text-[17px]">Bago · {{ $dst['site'] }}</b><span @class(['rounded-full px-2.5 py-0.5 text-[12px] font-extrabold', 'bg-[#17895e] text-white' => $good, 'bg-[#fff1dc] text-[#8a5a00]' => $testMode && ! $good, 'bg-[#f6f8fa] ring-1 ring-slate-200 dark:bg-white/5' => ! $good && ! $testMode])>{{ $good ? '✓ bagong kopya' : ($testMode ? 'test mode' : ($last ? 'kopya noong '.$last->updated_at->format('M j') : 'wala pang refresh')) }}</span></span>
            <span class="font-mono text-[13.5px]">{{ $dst['db'] }}</span>
            <small class="text-[13px] text-slate-500">{{ $testMode ? 'Test mode: naka-pause ang Connections at ang SMS hanggang sa huling refresh.' : 'Ang database ng bagong system.' }}</small>
        </div>
    </div>

    @if ($cmp)
        <div class="flex flex-col gap-2">
            <b class="text-[16px]">{{ $good ? 'Paghahambing pagkatapos ng refresh' : 'Ano ang bago sa luma (madadala ng refresh)' }}</b>
            <div class="overflow-x-auto rounded-xl ring-1 ring-slate-200 dark:ring-white/10">
                <table class="w-full min-w-[640px] text-left text-[13.5px]"><thead class="bg-[#f6f8fa] text-[12.5px] text-slate-500 dark:bg-white/5"><tr><th class="px-4 py-2.5">Table</th><th class="px-4 py-2.5">Luma ({{ $src['db'] ?? '' }})</th><th class="px-4 py-2.5">Bago ({{ $dst['db'] }})</th><th class="px-4 py-2.5">{{ $good ? 'Resulta' : 'Pagkakaiba' }}</th></tr></thead>
                <tbody>
                    @foreach (\App\Support\Dev\DbRefresh::COMPARE as $k => $label)
                        @php($a = $cmp[$k]['a'] ?? null)
                        @php($b = $cmp[$k]['b'] ?? null)
                        <tr class="border-t border-slate-100 dark:border-white/10"><td class="px-4 py-2.5 font-bold">{{ $label }}</td><td class="px-4 py-2.5 tabular-nums">{{ $a === null ? '—' : number_format($a) }}</td><td class="px-4 py-2.5 tabular-nums">{{ number_format($b) }}</td>
                            <td @class(['px-4 py-2.5 font-bold', 'text-[#17895e]' => $a === $b, 'text-[#b97412]' => $a !== $b])>{{ $a === $b ? '✓ tugma' : (($a - $b > 0 ? '+' : '').number_format($a - $b).($good ? ' · hindi tugma' : ' madadala')) }}</td></tr>
                    @endforeach
                    <tr class="border-t border-slate-100 dark:border-white/10"><td class="px-4 py-2.5 font-bold">Pinakabagong box</td><td class="px-4 py-2.5">{{ $cmp['newest']['a'] ? \Illuminate\Support\Carbon::parse($cmp['newest']['a'])->format('M j · g:i A') : '—' }}</td><td class="px-4 py-2.5">{{ $cmp['newest']['b'] ? \Illuminate\Support\Carbon::parse($cmp['newest']['b'])->format('M j · g:i A') : '—' }}</td><td></td></tr>
                </tbody></table>
            </div>
        </div>
    @endif

    @if ($locked)
        <div class="flex items-center gap-3 rounded-2xl bg-[#0b1620] px-5 py-4 text-white"><span class="text-[20px]">🔒</span><span class="flex flex-col"><b>Naka-lock na ang refresh</b><small class="text-slate-300">Tapos na ang huling refresh (paglipat). Totoong trabaho na ang nasa {{ $dst['db'] }}, kaya hindi na ito mabubura ng refresh.</small></span></div>
    @elseif ($mode === 'final' && ! $ready)
        <div class="flex flex-col gap-2 rounded-2xl bg-[#f6f8fa] p-5 ring-1 ring-slate-300 dark:bg-white/5">
            <span class="flex items-center gap-3"><span class="grid size-10 place-items-center rounded-full bg-[#0e2433] text-[16px] text-white">🔒</span><span class="flex flex-col"><b class="text-[16px]">Hindi pa puwede ang huling refresh</b><small class="text-[13px] text-slate-500">Tapusin muna ang setup: walang Kulang at walang Mali, at tapos ang Test run.</small></span></span>
            @foreach ($blockers as $b)
                <a href="{{ \App\Filament\Dev\Pages\SetupGuide::getUrl(['sel' => $b['step']]) }}" class="flex items-center gap-3 rounded-lg bg-white px-3 py-2 text-[13.5px] ring-1 ring-slate-200 dark:bg-white/5"><b @class(['text-[#d64236]' => $b['k'] === 'bad', 'text-[#b97412]' => $b['k'] === 'miss'])>{{ $b['k'] === 'bad' ? '✗ Mali' : '! Kulang' }}</b><span class="flex-1">{{ $b['t'] }}</span><span class="font-bold">Ayusin ›</span></a>
            @endforeach
            @if (! $testrun)<a href="{{ \App\Filament\Dev\Pages\SetupGuide::getUrl(['sel' => 'testrun']) }}" class="flex items-center gap-3 rounded-lg bg-white px-3 py-2 text-[13.5px] ring-1 ring-slate-200 dark:bg-white/5"><b class="text-slate-500">! Hindi pa</b><span class="flex-1">Test run: isang container hanggang customer</span><span class="font-bold">Ayusin ›</span></a>@endif
        </div>
    @endif

    @if (! $locked && ! $running && ! $asking && ! $finished && ($mode === 'test' || $ready))
        <div class="flex flex-wrap items-center gap-4 rounded-2xl bg-[#fff6d6] px-5 py-4 ring-1 ring-[#f6be00] dark:bg-[#f6be00]/10">
            <span class="flex flex-col"><b class="text-[16px]">{{ $last ? 'Huling refresh: '.$last->updated_at->format('M j · g:i A') : 'Wala pang refresh' }}</b><small class="text-[13px]">{{ $mode === 'test' && $blockers->isNotEmpty() ? 'May babala: '.$blockers->count().'+ Kulang o Mali sa Setup guide, pero puwede ang test refresh.' : ($mode === 'final' ? 'Huling refresh: pagkatapos nito, ititigil ang lumang system at naka-lock na ito.' : 'Puwede ang test refresh kahit kailan.') }}</small></span>
            <button type="button" wire:click="ask" @disabled(! $src) class="ml-auto h-11 rounded-xl bg-[#0e2433] px-5 text-[14px] font-black text-white disabled:opacity-40">{{ $mode === 'final' ? 'Huling refresh' : 'I-refresh ngayon' }}</button>
        </div>
    @endif

    @if ($asking && ! $running && ! $locked)
        <div class="flex flex-col gap-3 rounded-2xl bg-[#fff6f5] p-5 ring-2 ring-[#d64236] dark:bg-white/5">
            <b class="text-[17px]">I-refresh ang {{ $dst['db'] }}?</b>
            <span class="text-[14px]">Papalitan ang laman ng {{ $dst['db'] }} ng kopya ng {{ $src['db'] ?? '' }} ngayon. Mawawala ang mga test (trip, scan, count) na ginawa sa bago{{ $last ? ' mula '.$last->updated_at->format('M j') : '' }}.</span>
            <label class="flex cursor-pointer items-start gap-3 rounded-xl bg-white px-4 py-3 ring-1 ring-slate-200 dark:bg-white/5"><input type="checkbox" wire:model="keep" class="mt-1 size-4 rounded"><span class="flex flex-col"><b class="text-[14px]">Itago ang settings ng bagong system</b><small class="text-[12.5px] text-slate-500">Warehouse sections, Box sizes, Aging, Hub areas, Coverage, Ports, Hub counts, Photo storage, Help guides, Connections, at mga setting sa Admin. Hindi kasama ang SMS at ang mga test na box, trip at scan.</small></span></label>
            <label class="flex cursor-pointer items-start gap-3 rounded-xl bg-white px-4 py-3 ring-1 ring-slate-200 dark:bg-white/5"><input type="checkbox" wire:model="dl" class="mt-1 size-4 rounded"><span class="flex flex-col"><b class="text-[14px]">Ipakita ang download ng .sql ng {{ $dst['db'] }} pagkatapos ng backup</b><small class="text-[12.5px] text-slate-500">May backup din sa server, kusa (huling 5). Ito ay dagdag na kopya sa computer mo.</small></span></label>
            <span class="flex gap-2"><button type="button" wire:click="cancel" class="rounded-xl bg-white px-4 py-2.5 text-[13.5px] font-bold ring-1 ring-slate-200 dark:bg-white/5">Huwag na</button><button type="button" wire:click="start" wire:confirm="Simulan ang refresh ng {{ $dst['db'] }}?" class="rounded-xl bg-[#d64236] px-5 py-2.5 text-[13.5px] font-black text-white">Simulan ang refresh</button></span>
        </div>
    @endif

    @if ($p)
        <div @class(['flex flex-col gap-2 rounded-2xl p-5 ring-1', 'bg-[#17895e]/5 ring-[#17895e]/30' => $good, 'bg-[#fde7e4]/40 ring-[#d64236]/30' => $failed, 'bg-white ring-slate-200 dark:bg-white/5 dark:ring-white/10' => ! $finished])>
            <div class="flex flex-wrap items-center gap-3">
                <b class="text-[17px]">{{ $good ? '✓ Tapos ang refresh' : ($st === 'rolled_back' ? '✗ Hindi natuloy · ibinalik ang dati' : ($failed ? '✗ Hindi natuloy' : 'Tumatakbo ang refresh…')) }}</b>
                <small class="text-[13px] text-slate-500">{{ $failed ? ($d['error'] ?? '') : ($good ? 'Puwede nang mag-test.' : 'Puwedeng isara ang page · may record sa History') }}</small>
                @if ($finished)<button type="button" wire:click="startOver" class="ml-auto rounded-xl bg-[#f6f8fa] px-4 py-2 text-[13px] font-bold ring-1 ring-slate-200 dark:bg-white/5">Balik sa simula</button>@endif
            </div>
            @php($doneKeys = array_keys($d['steps'] ?? []))
            @foreach ($steps as $k => [$t, $sub])
                @php($ok = isset($d['steps'][$k]))
                @php($now = ! $finished && ! $ok && $k === (array_keys($steps)[count($doneKeys)] ?? null))
                <div @class(['flex items-center gap-3 rounded-xl px-4 py-2 ring-1', 'bg-[#17895e]/5 ring-[#17895e]/25' => $ok, 'bg-[#fff6d6] ring-[#f6be00]' => $now, 'ring-slate-200 dark:ring-white/10' => ! $ok && ! $now, 'opacity-60' => $failed && ! $ok])>
                    <span @class(['grid size-7 shrink-0 place-items-center rounded-full text-[12.5px] font-black', 'bg-[#17895e] text-white' => $ok, 'bg-[#f6be00] text-[#0e2433]' => $now, 'bg-slate-100 text-slate-500' => ! $ok && ! $now])>{{ $ok ? '✓' : ($now ? '…' : ($failed ? '–' : $loop->iteration)) }}</span>
                    <span class="flex min-w-0 flex-1 flex-col"><b class="text-[14px]">{{ $t }}</b><small class="text-[12.5px] text-slate-500">{{ $d['steps'][$k]['note'] ?? $sub }}</small></span>
                    <span class="shrink-0 font-mono text-[12.5px] text-slate-500">{{ $d['steps'][$k]['at'] ?? '' }}</span>
                    @if ($k === 'backup' && $ok && $dl && ! empty($d['backup']))<button type="button" wire:click="download('{{ $d['backup'] }}')" class="shrink-0 rounded-lg bg-[#17895e] px-3 py-1.5 text-[12.5px] font-bold text-white">⬇ .sql</button>@endif
                </div>
            @endforeach
            @if ($st === 'rolled_back')<div class="flex items-center gap-3 rounded-xl bg-[#fff1dc] px-4 py-2 text-[13.5px] ring-1 ring-[#f0a93b]/50"><b>↺ Ibinalik ang dating {{ $dst['db'] }}</b> mula sa backup. Walang nasira. Ipadala ang pulang text.</div>@endif
        </div>
    @endif

    <div class="grid gap-4 md:grid-cols-2">
        <div class="flex flex-col gap-2 rounded-2xl bg-white p-5 ring-1 ring-slate-200 dark:bg-white/5 dark:ring-white/10">
            <b class="text-[16px]">History</b>
            @forelse ($history as $h)
                <span class="flex flex-wrap items-center gap-3 rounded-lg bg-[#f6f8fa] px-3 py-2 text-[13px] ring-1 ring-slate-200 dark:bg-white/5"><b class="w-[130px] shrink-0">{{ $h->created_at->format('M j · g:i A') }}</b>
                    <span @class(['w-[90px] shrink-0 font-extrabold', 'text-[#17895e]' => $h->status === 'done', 'text-[#b97412]' => in_array($h->status, ['rolled_back', 'running'], true), 'text-[#d64236]' => $h->status === 'failed'])>{{ ['done' => '✓ Tapos', 'rolled_back' => '↺ Ibinalik', 'failed' => '✗ Bigo', 'running' => '… Tumatakbo'][$h->status] ?? $h->status }}</span>
                    <span class="text-slate-600 dark:text-slate-300">{{ ! empty($h->data['final']) ? 'Huling refresh · ' : '' }}{{ isset($h->data['compare']['invoices']['b']) ? number_format($h->data['compare']['invoices']['b']).' box' : ($h->data['error'] ?? '') }}</span>
                    @if (! empty($h->data['backup']) && \App\Support\Dev\DbRefresh::backupPath($h->data['backup']))<button type="button" wire:click="download('{{ $h->data['backup'] }}')" class="ml-auto font-bold text-[#17895e]">⬇ .sql</button>@endif
                </span>
            @empty
                <span class="text-[13px] text-slate-500">Wala pa.</span>
            @endforelse
        </div>
        <div class="flex flex-col gap-2 rounded-2xl bg-[#0b1620] p-5 text-white">
            <b class="text-[15px]">Walang configuration</b>
            @foreach (['Binabasa ang database ng luma at bago mula sa .env nila', 'Backup ng bago bago palitan (huling 5 ang itinatago)', 'Paghahambing ng luma at bago, kusa', 'Ibinabalik ang dati kapag may error, kusa', 'Test refresh: naka-pause ang Connections at SMS; huling refresh: tuloy na ulit'] as $t)
                <span class="text-[13.5px] text-slate-300">✓ {{ $t }}</span>
            @endforeach
            <span class="pt-1 font-mono text-[12.5px] text-slate-400">o sa SSH: bash refresh-db.sh</span>
        </div>
    </div>
    @endif
</div>
</x-filament-panels::page>
DISPATCH_FILE_END_29

# ---------------------------------------------------------------- resources/views/filament/dev/health.blade.php
mkdir -p 'resources/views/filament/dev'
cat > 'resources/views/filament/dev/health.blade.php' <<'DISPATCH_FILE_END_30'
<x-filament-panels::page>
<div class="flex flex-col gap-5 text-[#0e2433] dark:text-white">
    <div class="grid gap-3 md:grid-cols-3">
        @foreach ($tiles as $t)
            <span @class(['flex flex-col gap-0.5 rounded-xl px-4 py-3 ring-1', 'bg-[#fff1dc] ring-[#f0a93b]/50 dark:bg-[#f0a93b]/10' => $t['warn'], 'bg-white ring-slate-200 dark:bg-white/5 dark:ring-white/10' => ! $t['warn']])><small class="text-[12px] font-bold text-slate-500">{{ $t['t'] }}</small><b class="text-[18px]">{{ $t['v'] }}</b><small class="text-[12px] text-slate-500">{{ $t['d'] }}</small></span>
        @endforeach
    </div>
    <div class="flex flex-col gap-2">
        <b class="text-[15px]">Settings check · naka-set o kulang lang, hindi ipinapakita ang value</b>
        <div class="grid gap-2 md:grid-cols-3">
            @foreach ($settings as $e)
                <span class="flex items-center justify-between gap-3 rounded-lg bg-white px-3 py-2 text-[13px] ring-1 ring-slate-200 dark:bg-white/5 dark:ring-white/10"><span class="flex flex-col"><span class="font-mono">{{ $e['k'] }}</span><small class="text-[11.5px] text-slate-500">{{ $e['note'] }}</small></span><b @class(['text-[#17895e]' => $e['ok'], 'text-[#d64236]' => ! $e['ok']])>{{ $e['ok'] ? 'naka-set' : 'kulang' }}</b></span>
            @endforeach
        </div>
    </div>
    <div class="flex flex-col gap-2">
        <b class="text-[15px]">Mga huling error (storage/logs)</b>
        @forelse ($errors as $e)
            <span class="flex gap-3 rounded-lg bg-[#fde7e4]/60 px-3 py-2 font-mono text-[12.5px] dark:bg-[#d64236]/10"><b class="w-[130px] shrink-0">{{ $e['t'] }}</b><span class="break-all">{{ $e['m'] }}</span></span>
        @empty
            <span class="rounded-lg bg-[#17895e]/5 px-3 py-2 text-[13px] text-[#17895e]">Walang error sa log. ✓</span>
        @endforelse
    </div>
</div>
</x-filament-panels::page>
DISPATCH_FILE_END_30

# ---------------------------------------------------------------- resources/views/filament/dev/maintenance.blade.php
mkdir -p 'resources/views/filament/dev'
cat > 'resources/views/filament/dev/maintenance.blade.php' <<'DISPATCH_FILE_END_31'
<x-filament-panels::page>
<div class="flex flex-col gap-5 text-[#0e2433] dark:text-white">
    <div class="grid gap-3 md:grid-cols-3">
        <span class="flex flex-col gap-2 rounded-xl bg-white p-4 ring-1 ring-slate-200 dark:bg-white/5 dark:ring-white/10"><b>Clear cache</b><small class="text-[12.5px] text-slate-500">Kapag hindi lumalabas ang bagong page o menu pagkatapos ng update.</small><button type="button" wire:click="clearCache" class="self-start rounded-lg bg-[#0e2433] px-3 py-1.5 text-[12.5px] font-bold text-white">I-clear</button></span>
        <span class="flex flex-col gap-2 rounded-xl bg-white p-4 ring-1 ring-slate-200 dark:bg-white/5 dark:ring-white/10"><b>Retry failed jobs</b><small class="text-[12.5px] text-slate-500">{{ $failed }} job ang bumagsak.</small><button type="button" wire:click="retryFailed" @disabled(! $failed) class="self-start rounded-lg bg-[#0e2433] px-3 py-1.5 text-[12.5px] font-bold text-white disabled:opacity-40">Retry</button></span>
        <span class="flex flex-col gap-2 rounded-xl bg-white p-4 ring-1 ring-slate-200 dark:bg-white/5 dark:ring-white/10"><b>Demo data</b><small class="text-[12.5px] text-slate-500">Sa Mac lang (local) at sa walang lamang database. Patay sa server.</small><button type="button" wire:click="demo" wire:confirm="Ilagay ang demo data?" @disabled(! $canDemo) class="self-start rounded-lg bg-[#0e2433] px-3 py-1.5 text-[12.5px] font-bold text-white disabled:opacity-40">Ilagay</button></span>
    </div>
    <div class="flex flex-col gap-2">
        <b class="text-[15px]">Developer accounts (dito lang makikita, wala sa Admin › Users)</b>
        @foreach ($devs as $d)
            <div class="flex flex-wrap items-center gap-3 rounded-xl bg-white px-4 py-3 text-[13.5px] ring-1 ring-slate-200 dark:bg-white/5 dark:ring-white/10"><b>{{ $d->email }}</b><span class="text-slate-500">{{ $d->first_name }} · {{ $d->is_active ? 'active' : 'naka-off' }}</span></div>
        @endforeach
        <div class="rounded-xl bg-[#0b1620] px-4 py-3 font-mono text-[12.5px] text-slate-200">php artisan dev:grant email@… [--new | --revoke] · php artisan dev:reset-password email@…</div>
    </div>
</div>
</x-filament-panels::page>
DISPATCH_FILE_END_31

# ---------------------------------------------------------------- resources/views/filament/dev/setup-guide.blade.php
mkdir -p 'resources/views/filament/dev'
cat > 'resources/views/filament/dev/setup-guide.blade.php' <<'DISPATCH_FILE_END_32'
<x-filament-panels::page>
@php
    $DOT = ['ok' => ['✓', 'bg-[#17895e] text-white', 'Tapos', 'bg-[#17895e]/10 text-[#17895e]'], 'miss' => ['!', 'bg-[#f0a93b] text-[#0e2433]', 'Kulang', 'bg-[#fff1dc] text-[#8a5a00]'], 'bad' => ['✗', 'bg-[#d64236] text-white', 'Mali', 'bg-[#fde7e4] text-[#a3241b]'], 'todo' => ['', 'bg-slate-100 text-slate-500', 'Hindi pa', 'bg-slate-100 text-slate-500'], 'opt' => ['–', 'bg-slate-100 text-slate-400', 'Optional', 'bg-slate-100 text-slate-500']];
    $SEV = ['Mataas' => 'bg-[#fde7e4] text-[#a3241b]', 'Katamtaman' => 'bg-[#fff1dc] text-[#8a5a00]', 'Mababa' => 'bg-slate-100 text-slate-600'];
    $W = \App\Support\Dev\SetupSteps::WHO;
    [$cp, $cname, $cmenu, , $cwho, $cwhen, $cwhy, $cneed, $chow, $ccols, $crows, $cchecks, $coops] = $cur;
    $cst = $r[$curKey]['st'] ?? 'todo';
@endphp
<div class="flex flex-col gap-5 text-[#0e2433] dark:text-white">
    <div class="flex flex-col gap-4 rounded-2xl bg-white p-5 ring-1 ring-slate-200 dark:bg-white/5 dark:ring-white/10">
        <div class="flex flex-wrap items-center gap-4">
            <small class="text-[13.5px] text-slate-500">Sundan mula 1 hanggang 27. Tinitingnan ng system ang data mismo (bawat 5 minuto, o pindutin ang Tingnan ulit).</small>
            <span class="ml-auto flex items-center gap-3"><b class="text-[15px] tabular-nums">{{ $doneN }} sa {{ $total }} tapos</b><span class="h-3 w-[240px] overflow-hidden rounded-full bg-slate-100"><span class="block h-full rounded-full bg-[#17895e]" style="width: {{ $total ? round($doneN / $total * 100) : 0 }}%"></span></span><button type="button" wire:click="again" class="rounded-lg bg-[#f6f8fa] px-3 py-1.5 text-[12.5px] font-bold ring-1 ring-slate-200 dark:bg-white/5">↻ Tingnan ulit</button></span>
        </div>
        <div class="grid grid-cols-2 gap-2 md:grid-cols-6">
            @foreach (\App\Support\Dev\SetupSteps::PHASES as $k => [$pn, $pw])
                @php($mine = collect(\App\Support\Dev\SetupSteps::ALL)->filter(fn ($s) => $s[0] === $k)->keys())
                @php($d = $mine->filter(fn ($x) => in_array($r[$x]['st'] ?? '', ['ok', 'opt'], true))->count())
                @php($b = $mine->filter(fn ($x) => ($r[$x]['st'] ?? '') === 'bad')->count())
                <span @class(['flex flex-col gap-0.5 rounded-xl px-3 py-2.5 ring-1', 'bg-[#17895e]/5 ring-[#17895e]/25' => $d === $mine->count(), 'bg-[#f6f8fa] ring-slate-200 dark:bg-white/5 dark:ring-white/10' => $d !== $mine->count()])><small class="text-[11.5px] font-bold text-slate-500">{{ $pw }}</small><b class="text-[14px]">{{ $pn }}</b><small @class(['text-[12px] font-semibold', 'text-[#17895e]' => $d === $mine->count(), 'text-[#d64236]' => $b && $d !== $mine->count(), 'text-[#b97412]' => ! $b && $d !== $mine->count()])>{{ $d }} / {{ $mine->count() }} tapos{{ $b ? ' · '.$b.' mali' : '' }}</small></span>
            @endforeach
        </div>
        <div class="flex flex-wrap gap-2">
            @foreach (['step' => ['Hakbang-hakbang', count($keys), false], 'miss' => ['Hindi pa naka-setup', $miss->count(), true], 'bad' => ['Mali ang setup', $bad->count(), true], 'ai' => ['Paano gumagana ang AI', count(\App\Support\Ai\AiFeatures::ALL), false]] as $k => [$t, $n, $w])
                <button type="button" wire:click="$set('tab', '{{ $k }}')" @class(['h-10 rounded-xl px-4 text-[13.5px] font-bold', 'bg-[#0e2433] text-white' => $tab === $k, 'bg-[#f6f8fa] ring-1 ring-slate-200 dark:bg-white/5' => $tab !== $k])>{{ $t }}<span @class(['ml-1.5 rounded-full px-1.5 text-[11px]', 'bg-[#d64236] text-white' => $w && $n, 'bg-slate-200 text-slate-600' => ! ($w && $n)])>{{ $n }}</span></button>
            @endforeach
        </div>
    </div>

    @if ($tab === 'step')
        <div class="flex flex-col items-start gap-5 lg:flex-row">
            <section class="flex w-full flex-col gap-1 rounded-2xl bg-white p-3 ring-1 ring-slate-200 lg:w-[440px] lg:shrink-0 dark:bg-white/5 dark:ring-white/10">
                @foreach (\App\Support\Dev\SetupSteps::PHASES as $k => [$pn, $pw])
                    <b class="px-2 pt-2 text-[12px] font-bold text-slate-500">{{ $k + 1 }} · {{ $pn }} · {{ $pw }}</b>
                    @foreach ($keys as $n => $key)
                        @continue(\App\Support\Dev\SetupSteps::ALL[$key][0] !== $k)
                        @php($st = $r[$key]['st'] ?? 'todo')
                        <button type="button" wire:click="pick('{{ $key }}')" wire:key="s-{{ $key }}" @class(['flex items-center gap-2.5 rounded-lg px-2.5 py-1.5 text-left', 'bg-[#fff6d6] ring-1 ring-[#f6be00] dark:bg-[#f6be00]/10' => $key === $curKey])>
                            <span class="grid size-6 shrink-0 place-items-center rounded-full text-[11.5px] font-black {{ $DOT[$st][1] }}">{{ $DOT[$st][0] ?: $n + 1 }}</span>
                            <b class="min-w-0 flex-1 truncate text-[13.5px]">{{ \App\Support\Dev\SetupSteps::ALL[$key][1] }}</b>
                            <span class="shrink-0 text-[11px] text-slate-400">{{ $W[\App\Support\Dev\SetupSteps::ALL[$key][4]][0] }}</span>
                            <span class="shrink-0 rounded-full px-2 py-0.5 text-[11px] font-extrabold {{ $DOT[$st][3] }}">{{ $DOT[$st][2] }}</span>
                        </button>
                    @endforeach
                @endforeach
            </section>

            <section class="flex w-full min-w-0 flex-1 flex-col gap-4 rounded-2xl bg-white p-6 ring-2 ring-[#f6be00] dark:bg-white/5">
                <div class="flex items-start gap-4">
                    <span class="grid size-12 shrink-0 place-items-center rounded-full bg-[#0e2433] text-[18px] font-black text-white">{{ $i + 1 }}</span>
                    <span class="flex min-w-0 flex-1 flex-col gap-1"><b class="text-[22px] font-black">{{ $cname }}</b><small class="text-[13.5px] text-slate-500">{{ $cmenu }}</small></span>
                    <span class="rounded-full px-3 py-1 text-[13px] font-extrabold {{ $DOT[$cst][3] }}">{{ $DOT[$cst][2] }}</span>
                </div>
                <div class="grid gap-3 md:grid-cols-4">
                    <span class="flex flex-col gap-1 rounded-xl bg-[#fff6d6] px-4 py-3 ring-1 ring-[#f6be00] dark:bg-[#f6be00]/10"><small class="text-[12px] font-bold text-[#6b5200] dark:text-[#f6be00]">Kailan</small><span class="text-[13.5px] font-semibold">{{ $cwhen }}</span></span>
                    <span class="flex flex-col gap-1 rounded-xl bg-[#f6f8fa] px-4 py-3 ring-1 ring-slate-200 dark:bg-white/5 dark:ring-white/10"><small class="text-[12px] font-bold text-slate-500">Sino ang gagawa</small><span class="text-[13.5px]">{{ $W[$cwho][1] }}</span></span>
                    <span class="flex flex-col gap-1 rounded-xl bg-[#f6f8fa] px-4 py-3 ring-1 ring-slate-200 dark:bg-white/5 dark:ring-white/10"><small class="text-[12px] font-bold text-slate-500">Bakit</small><span class="text-[13.5px]">{{ $cwhy }}</span></span>
                    <span class="flex flex-col gap-1 rounded-xl bg-[#f6f8fa] px-4 py-3 ring-1 ring-slate-200 dark:bg-white/5 dark:ring-white/10"><small class="text-[12px] font-bold text-slate-500">Kailangan muna</small><span class="text-[13.5px]">{{ $cneed }}</span></span>
                </div>
                @foreach ($r[$curKey]['probs'] ?? [] as $p)
                    <div @class(['rounded-xl px-4 py-2.5 text-[13.5px] font-semibold ring-1', 'bg-[#fde7e4] text-[#a3241b] ring-[#d64236]/30' => $p['k'] === 'bad', 'bg-[#fff1dc] text-[#8a5a00] ring-[#f0a93b]/40' => $p['k'] === 'miss'])><b>{{ $p['k'] === 'bad' ? '✗ Mali:' : '! Kulang:' }}</b> {{ $p['t'] }} — {{ $p['why'] }}</div>
                @endforeach
                <div class="flex flex-col gap-2">
                    <b class="text-[16px]">Paano gawin, hakbang-hakbang</b>
                    @foreach ($chow as $n => $h)
                        <span class="flex gap-3 text-[14px]"><b class="grid size-6 shrink-0 place-items-center rounded-full bg-[#f6f8fa] text-[12px] ring-1 ring-slate-200 dark:bg-white/5">{{ $n + 1 }}</b><span>{{ $h }}</span></span>
                    @endforeach
                </div>
                <div class="flex flex-col gap-2">
                    <div class="flex flex-wrap items-center gap-3"><b class="text-[16px]">Halimbawang data</b><small class="text-[13px] text-slate-500">Palitan ng totoong data ninyo</small>
                        <span class="ml-auto flex gap-2">
                            @if ($canDemo)<a href="{{ $demoUrl }}" class="rounded-xl bg-[#f6f8fa] px-4 py-2 text-[13px] font-bold ring-1 ring-slate-200 dark:bg-white/5">Ilagay ang halimbawa (local)</a>@endif
                            @if ($curUrl)<a href="{{ $curUrl }}" target="_blank" class="rounded-xl bg-[#0e2433] px-4 py-2 text-[13px] font-extrabold text-white">Buksan ang page ›</a>@endif
                        </span>
                    </div>
                    <div class="overflow-x-auto rounded-xl ring-1 ring-slate-200 dark:ring-white/10">
                        <table class="w-full text-left text-[13.5px]"><thead class="bg-[#f6f8fa] text-[12.5px] text-slate-500 dark:bg-white/5"><tr>@foreach ($ccols as $c)<th class="px-4 py-2.5 font-bold">{{ $c }}</th>@endforeach</tr></thead>
                        <tbody>@foreach ($crows as $row)<tr class="border-t border-slate-100 dark:border-white/10">@foreach ($row as $v)<td class="px-4 py-2.5">{{ $v }}</td>@endforeach</tr>@endforeach</tbody></table>
                    </div>
                </div>
                <div class="grid gap-4 md:grid-cols-2">
                    <div class="flex flex-col gap-1.5 rounded-xl bg-[#17895e]/5 px-4 py-3 ring-1 ring-[#17895e]/25"><b class="text-[14.5px] text-[#17895e]">Paano malalaman na tama</b>@foreach ($cchecks as $k)<span class="text-[13.5px]">✓ {{ $k }}</span>@endforeach</div>
                    <div class="flex flex-col gap-1.5 rounded-xl bg-[#f6f8fa] px-4 py-3 ring-1 ring-slate-200 dark:bg-white/5 dark:ring-white/10"><b class="text-[14.5px]">Karaniwang mali</b>@foreach ($coops as $k)<span class="text-[13.5px] text-slate-600 dark:text-slate-300">✗ {{ $k }}</span>@endforeach</div>
                </div>
                <div class="flex items-center gap-3 border-t border-slate-100 pt-3 dark:border-white/10">
                    @if ($i > 0)<button type="button" wire:click="pick('{{ $keys[$i - 1] }}')" class="rounded-xl bg-[#f6f8fa] px-4 py-2 text-[13px] font-bold ring-1 ring-slate-200 dark:bg-white/5">‹ {{ \App\Support\Dev\SetupSteps::ALL[$keys[$i - 1]][1] }}</button>@endif
                    @if ($i < count($keys) - 1)<button type="button" wire:click="pick('{{ $keys[$i + 1] }}')" class="ml-auto rounded-xl bg-[#f6be00] px-4 py-2 text-[13px] font-black text-[#0e2433]">{{ \App\Support\Dev\SetupSteps::ALL[$keys[$i + 1]][1] }} ›</button>@endif
                </div>
            </section>
        </div>
    @elseif (in_array($tab, ['miss', 'bad'], true))
        @php($list = $tab === 'bad' ? $bad : $miss)
        <section class="flex flex-col gap-3 rounded-2xl bg-white p-6 ring-1 ring-slate-200 dark:bg-white/5 dark:ring-white/10">
            <div class="flex flex-wrap items-center gap-3"><b class="text-[20px] font-black">{{ $tab === 'bad' ? 'Mali ang setup' : 'Hindi pa naka-setup' }} · {{ $list->count() }}</b><small class="text-[13.5px] text-slate-500">{{ $tab === 'bad' ? 'May data, pero magkakaproblema sa trabaho. Unahin ang Mataas.' : 'Wala pang data. Kailangan bago ang go-live.' }}</small></div>
            <div class="overflow-x-auto rounded-xl ring-1 ring-slate-200 dark:ring-white/10">
                <table class="w-full min-w-[900px] text-left text-[13.5px]"><thead class="bg-[#f6f8fa] text-[12.5px] text-slate-500 dark:bg-white/5"><tr><th class="px-4 py-2.5">Gaano kalala</th><th class="px-4 py-2.5">Ano</th><th class="px-4 py-2.5">Bakit problema</th><th class="px-4 py-2.5">Hakbang</th><th></th></tr></thead>
                <tbody>
                    @forelse ($list as $p)
                        <tr class="border-t border-slate-100 dark:border-white/10"><td class="px-4 py-3"><span class="rounded-full px-2.5 py-0.5 text-[12px] font-extrabold {{ $SEV[$p['sev']] }}">{{ $p['sev'] }}</span></td><td class="px-4 py-3 font-bold">{{ $p['t'] }}</td><td class="px-4 py-3 text-slate-600 dark:text-slate-300">{{ $p['why'] }}</td><td class="px-4 py-3 text-slate-500">{{ array_search($p['step'], $keys, true) + 1 }} · {{ \App\Support\Dev\SetupSteps::ALL[$p['step']][1] }}</td><td class="px-4 py-3 text-right"><button type="button" wire:click="pick('{{ $p['step'] }}')" class="rounded-lg bg-[#0e2433] px-3 py-1.5 text-[12.5px] font-bold text-white">Ayusin ›</button></td></tr>
                    @empty
                        <tr><td colspan="5" class="px-4 py-6 text-center text-[13.5px] text-[#17895e]">Wala. ✓</td></tr>
                    @endforelse
                </tbody></table>
            </div>
        </section>
    @else
        <section class="flex flex-col gap-4 rounded-2xl bg-white p-6 ring-1 ring-slate-200 dark:bg-white/5 dark:ring-white/10">
            <div class="flex flex-col gap-1"><b class="text-[20px] font-black">Paano gumagana ang AI</b><small class="text-[14px] text-slate-600 dark:text-slate-300">Optional at may bayad. Tumutulong lang ang AI: nagmumungkahi, nagbabasa at nagsusulat. Ang system rules pa rin ang nagpapasya, at ikaw ang pipindot ng Save o Create. Kapag naka-off, gumagana pa rin ang buong system. Key: {{ $aiKey ? 'naka-set' : 'wala pa' }}.</small></div>
            <div class="grid gap-3 md:grid-cols-4">
                @foreach ([['1 · Ang key', 'Nasa Settings › AI (naka-encrypt). Walang key, walang AI; tuloy pa rin ang system.'], ['2 · I-on isa-isa', 'Bawat helper ay may sariling switch at buwanang limit.'], ['3 · Mungkahi lang', 'Ikaw ang pipindot ng Save, Create o Send.'], ['4 · Sariling data lang', 'Ang partner hub ay sariling data lang ang nakikita. Walang password na napupunta sa AI.']] as [$t, $d])
                    <span class="flex flex-col gap-1 rounded-xl bg-[#f6f8fa] px-4 py-3 ring-1 ring-slate-200 dark:bg-white/5 dark:ring-white/10"><b class="text-[14.5px]">{{ $t }}</b><span class="text-[13px] text-slate-600 dark:text-slate-300">{{ $d }}</span></span>
                @endforeach
            </div>
            <div class="flex flex-col gap-2 rounded-xl bg-[#fff6d6] px-5 py-4 ring-1 ring-[#f6be00] dark:bg-[#f6be00]/10">
                <b class="text-[15px]">Halimbawa: Trip helper sa Plan trips</b>
                @foreach ([['Ikaw', 'Sa Plan trips, i-type: “Cebu muna bukas, iwan ang L300 para sa Rizal.”'], ['AI', 'Inaayos ang mga probinsya sa mga truck.'], ['System', 'Tinitingnan ang Trip rules at kapasidad, at ginagawa ang trip number.'], ['Ikaw', 'Tingnan, palitan kung gusto, at pindutin ang Create trips.']] as [$w, $t])
                    <span class="flex gap-3 text-[13.5px]"><b class="w-[90px] shrink-0">{{ $w }}</b><span>{{ $t }}</span></span>
                @endforeach
            </div>
            <div class="flex flex-wrap items-center gap-2"><b class="text-[16px]">Lahat ng AI helper</b>
                <span class="ml-auto flex gap-2">@foreach (['all' => 'Lahat', 'key' => 'Kailangan ng key', 'nokey' => 'Gumagana kahit walang key'] as $k => $t)<button type="button" wire:click="$set('aiF', '{{ $k }}')" @class(['h-8 rounded-lg px-3 text-[12.5px] font-bold', 'bg-[#0e2433] text-white' => $aiF === $k, 'bg-[#f6f8fa] ring-1 ring-slate-200 dark:bg-white/5' => $aiF !== $k])>{{ $t }}</button>@endforeach</span></div>
            <div class="overflow-x-auto rounded-xl ring-1 ring-slate-200 dark:ring-white/10">
                <table class="w-full min-w-[900px] text-left text-[13px]"><thead class="bg-[#f6f8fa] text-[12.5px] text-slate-500 dark:bg-white/5"><tr><th class="px-4 py-2.5">Helper</th><th class="px-4 py-2.5">Ano ang ginagawa</th><th class="px-4 py-2.5">Saan at sino</th><th class="px-4 py-2.5">Key</th><th class="px-4 py-2.5">Ngayon</th></tr></thead>
                <tbody>@foreach ($ai as $a)<tr class="border-t border-slate-100 align-top dark:border-white/10"><td class="px-4 py-2 font-bold">{{ $a['t'] }}</td><td class="px-4 py-2 text-slate-600 dark:text-slate-300">{{ $a['d'] }}</td><td class="px-4 py-2 text-slate-500">{{ $a['w'] }}</td><td @class(['px-4 py-2 font-bold', 'text-[#17895e]' => ! $a['key']])>{{ $a['key'] ? 'Oo' : 'Hindi' }}</td><td @class(['px-4 py-2 font-bold', 'text-[#17895e]' => $a['on'], 'text-slate-400' => ! $a['on']])>{{ $a['on'] ? 'naka-on' : 'naka-off' }}</td></tr>@endforeach</tbody></table>
            </div>
        </section>
    @endif
</div>
</x-filament-panels::page>
DISPATCH_FILE_END_32

# ---------------------------------------------------------------- resources/views/filament/dev/system-status.blade.php
mkdir -p 'resources/views/filament/dev'
cat > 'resources/views/filament/dev/system-status.blade.php' <<'DISPATCH_FILE_END_33'
<x-filament-panels::page>
<div class="flex flex-col gap-5 text-[#0e2433] dark:text-white">
    @php
        $label = ['system_off' => ['OFF', 'text-[#d64236]'], 'system_on' => ['ON', 'text-[#17895e]'], 'system_pending' => ['MAMAYA', 'text-[#b97412]']];
    @endphp
    <div @class(['flex flex-wrap items-center gap-4 rounded-2xl px-5 py-4 ring-1', 'bg-[#fde7e4] ring-[#d64236]/40' => $off, 'bg-[#fff1dc] ring-[#f0a93b]/50' => $pending, 'bg-[#17895e]/8 ring-[#17895e]/30' => ! $off && ! $pending])>
        <span @class(['grid size-12 shrink-0 place-items-center rounded-full text-[20px] font-black text-white', 'bg-[#d64236]' => $off, 'bg-[#f0a93b]' => $pending, 'bg-[#17895e]' => ! $off && ! $pending])>{{ $off ? '■' : ($pending ? '…' : '✓') }}</span>
        <span class="flex min-w-0 flex-1 flex-col">
            <b class="text-[20px] font-black">{{ $off ? 'Naka-OFF ang buong system' : ($pending ? 'Mag-o-off pagkatapos ng mga trip ngayong araw' : 'Normal · bukas ang lahat') }}</b>
            <small class="text-[13.5px]">
                @if ($off || $pending)
                    Mula {{ \Illuminate\Support\Carbon::parse($state['at'])->format('M j, g:i A') }} · dahilan: {{ $state['reason'] }}{{ $pending ? ' · '.$road['trips'].' trip pa ang nasa daan' : '' }}
                @else
                    Admin, Warehouse, Company, Scan app, Driver app, at ang scheduler: tumatakbo lahat.
                @endif
            </small>
        </span>
        @if ($off || $pending)
            <button type="button" wire:click="turnOn" wire:confirm="Buksan ulit ang buong system?" class="h-11 rounded-xl bg-[#17895e] px-5 text-[14px] font-black text-white">{{ $pending ? 'Huwag nang i-off' : 'I-on ulit ang system' }}</button>
        @elseif (! $asking)
            <button type="button" wire:click="ask" class="h-11 rounded-xl bg-[#d64236] px-5 text-[14px] font-black text-white">I-off ang buong system</button>
        @endif
    </div>

    @if ($asking && ! $off && ! $pending)
        <div class="flex flex-col gap-3 rounded-2xl bg-[#fff6f5] p-5 ring-2 ring-[#d64236] dark:bg-white/5">
            <b class="text-[17px]">I-off ang buong system?</b>
            @if ($road['trips'])
                <div class="rounded-xl bg-[#fff1dc] px-4 py-3 text-[14px] ring-1 ring-[#f0a93b] dark:bg-white/5"><b>⚠ {{ $road['trips'] }} trip ang nasa daan ngayon · {{ number_format($road['boxes']) }} box.</b> Hindi nila maise-save ang delivery kapag naka-off.</div>
            @endif
            <div class="grid gap-3 md:grid-cols-2">
                @foreach (['now' => ['Ngayon din', $road['trips'] ? 'Lahat, pati ang '.$road['trips'].' trip sa daan' : 'Walang trip sa daan ngayon'], 'after' => ['Pagkatapos ng mga trip ngayong araw', 'Kusang mag-o-off kapag nakabalik ang huling trip']] as $k => [$t, $d])
                    <button type="button" wire:click="$set('when', '{{ $k }}')" @class(['flex flex-col gap-0.5 rounded-xl bg-white px-4 py-3 text-left dark:bg-white/5', 'ring-2 ring-[#d64236]' => $when === $k, 'ring-1 ring-slate-200' => $when !== $k])><b class="text-[14.5px]">{{ $t }}</b><small class="text-[12.5px] text-slate-500">{{ $d }}</small></button>
                @endforeach
            </div>
            <label class="flex flex-col gap-1"><span class="text-[12.5px] font-bold text-slate-500">Mensahe sa lahat ng user</span><textarea wire:model="message" rows="2" class="rounded-xl border-0 bg-white px-4 py-3 text-[14px] ring-1 ring-slate-200 dark:bg-white/5"></textarea></label>
            <div class="grid gap-3 md:grid-cols-2">
                <label class="flex flex-col gap-1"><span class="text-[12.5px] font-bold text-slate-500">Babalik bandang (optional)</span><input type="datetime-local" wire:model="until" class="h-11 rounded-xl border-0 bg-white px-4 text-[14px] ring-1 ring-slate-200 dark:bg-white/5"></label>
                <label class="flex flex-col gap-1"><span class="text-[12.5px] font-bold text-slate-500">Dahilan (para sa record, kailangan)</span><input type="text" wire:model="reason" placeholder="hal. Update sa database · Part 49" class="h-11 rounded-xl border-0 bg-white px-4 text-[14px] ring-1 ring-slate-200 dark:bg-white/5">@error('reason')<small class="text-[12px] text-[#d64236]">Isulat ang dahilan.</small>@enderror</label>
            </div>
            <span class="flex gap-2"><button type="button" wire:click="cancel" class="rounded-xl bg-white px-4 py-2.5 text-[13.5px] font-bold ring-1 ring-slate-200 dark:bg-white/5">Huwag na</button><button type="button" wire:click="confirmOff" class="rounded-xl bg-[#d64236] px-5 py-2.5 text-[13.5px] font-black text-white">{{ $when === 'after' ? 'I-off pagkatapos ng mga trip' : 'I-off ngayon' }}</button></span>
        </div>
    @endif

    <div class="grid gap-4 md:grid-cols-2">
        <div class="flex flex-col gap-2 rounded-2xl bg-white p-5 ring-1 ring-slate-200 dark:bg-white/5 dark:ring-white/10">
            <b class="text-[15px]">Kapag naka-off</b>
            @foreach ([['Admin, Warehouse, Company', 'page na “Naka-maintenance”', false], ['Scan app', 'walang scan, may mensahe', false], ['Driver app', 'walang deliver, may mensahe', false], ['Scheduler', 'tigil ang photos, tracking, connector at paalala', false], ['Developer (/dev)', 'bukas pa rin, para ma-on mo ulit', true]] as [$t, $d, $okk])
                <span class="flex items-center gap-2 text-[13.5px]"><span @class(['size-2 shrink-0 rounded-full', 'bg-[#17895e]' => $okk, 'bg-[#d64236]' => ! $okk])></span><b class="w-[190px] shrink-0">{{ $t }}</b><span class="text-slate-600 dark:text-slate-300">{{ $d }}</span></span>
            @endforeach
        </div>
        <div class="flex flex-col gap-2 rounded-2xl bg-white p-5 ring-1 ring-slate-200 dark:bg-white/5 dark:ring-white/10">
            <b class="text-[15px]">History ng on at off</b>
            @forelse ($history as $h)
                <span class="flex gap-3 text-[13px]"><b class="w-[140px] shrink-0">{{ $h->created_at->format('M j · g:i A') }}</b><span class="w-[70px] shrink-0 font-extrabold {{ $label[$h->kind][1] ?? '' }}">{{ $label[$h->kind][0] ?? $h->kind }}</span><span class="text-slate-600 dark:text-slate-300">{{ $h->data['reason'] ?? '' }}{{ ! empty($h->data['auto']) ? ' · kusa, nakabalik ang mga trip' : '' }}</span></span>
            @empty
                <span class="text-[13px] text-slate-500">Wala pa.</span>
            @endforelse
            <small class="pt-1 text-[12px] text-slate-500">May abiso rin sa bell ng office sa bawat on at off.</small>
        </div>
    </div>
    <div class="flex flex-wrap items-center gap-3 rounded-xl bg-[#0b1620] px-4 py-3 font-mono text-[13px] text-slate-200"><span class="text-slate-400">Kung hindi mabuksan ang /dev, sa server:</span><span>php artisan system:on</span></div>
</div>
</x-filament-panels::page>
DISPATCH_FILE_END_33

# ---------------------------------------------------------------- routes/console.php
mkdir -p 'routes'
cat > 'routes/console.php' <<'DISPATCH_FILE_END_34'
<?php

use App\Support\Photos\BoxPhotos;
use Illuminate\Foundation\Inspiring;
use Illuminate\Support\Facades\Artisan;
use Illuminate\Support\Facades\Schedule;

Artisan::command('inspire', function () {
    $this->comment(Inspiring::quote());
})->purpose('Display an inspiring quote');

Artisan::command('photos:prune', function () {
    $this->info(BoxPhotos::prune().' old box photos deleted.');
})->purpose('Delete box photos older than the keep time in Settings → Box photos');

Artisan::command('photos:work {--seconds=50}', function () {
    \Illuminate\Support\Facades\Cache::put('photos.schedule.seen', time(), 3600);
    $n = \App\Support\Photos\Storage\PhotoWork::work((int) $this->option('seconds'));
    $n && $this->info($n.' photos moved or copied.');
})->purpose('Settings → Photo storage: go on with moves and copies (the scheduler runs it every minute)');

Artisan::command('connectors:send {--seconds=50}', function () {
    if (! \App\Support\Connectors\Recorder::ready()) {
        return;
    }
    \Illuminate\Support\Facades\Cache::put('connectors.schedule.seen', time(), 3600);
    $r = \App\Support\Connectors\Sender::run((int) $this->option('seconds'));
    ($r['sent'] || $r['released']) && $this->info("{$r['sent']} statuses sent ({$r['saved']} saved), {$r['released']} out of the hold.");
})->purpose('Settings → Consolidator connections: send the Outbox to the connectors (the scheduler runs it every minute)');

Schedule::command('photos:prune')->dailyAt('02:30')->skip(fn () => \App\Support\Dev\SystemSwitch::isOff());
Schedule::command('photos:work')->everyMinute()->withoutOverlapping(10)->skip(fn () => \App\Support\Dev\SystemSwitch::isOff());
Schedule::command('ai:work')->everyFifteenMinutes()->withoutOverlapping()->skip(fn () => \App\Support\Dev\SystemSwitch::isOff());
Schedule::command('aging:summary')->hourly()->withoutOverlapping()->skip(fn () => \App\Support\Dev\SystemSwitch::isOff());
Schedule::command('track:check')->everyFiveMinutes()->withoutOverlapping()->skip(fn () => \App\Support\Dev\SystemSwitch::isOff());
Schedule::command('sms:work')->everyFiveMinutes()->withoutOverlapping()->skip(fn () => \App\Support\Dev\SystemSwitch::isOff() || \App\Support\Dev\DbRefresh::testMode());
Schedule::command('track:summary')->dailyAt('18:00')->skip(fn () => \App\Support\Dev\SystemSwitch::isOff());
Schedule::command('photos:shrink')->everyTenMinutes()->withoutOverlapping()->skip(fn () => \App\Support\Dev\SystemSwitch::isOff());
Schedule::command('connectors:send')->everyMinute()->withoutOverlapping(10)->skip(fn () => \App\Support\Dev\SystemSwitch::isOff() || \App\Support\Dev\DbRefresh::testMode());
Schedule::command('hubcounts:check')->dailyAt('09:15')->skip(fn () => \App\Support\Dev\SystemSwitch::isOff());

// Part 49: the Developer panel's Health sees that the scheduler runs
Schedule::call(fn () => \Illuminate\Support\Facades\Cache::put('schedule.seen', time(), 7200))->everyMinute()->name('schedule-seen');
DISPATCH_FILE_END_34

# ---------------------------------------------------------------- tests/Feature/DeveloperPanelPart49Test.php
mkdir -p 'tests/Feature'
cat > 'tests/Feature/DeveloperPanelPart49Test.php' <<'DISPATCH_FILE_END_35'
<?php

use App\Filament\Dev\Pages\DatabaseRefresh;
use App\Filament\Dev\Pages\Health;
use App\Filament\Dev\Pages\Maintenance;
use App\Filament\Dev\Pages\SetupGuide as SetupGuidePage;
use App\Filament\Dev\Pages\SystemStatus;
use App\Filament\Resources\UserResource;
use App\Http\Middleware\SystemOffGate;
use App\Models\Boxes\WhSection;
use App\Models\DevEvent;
use App\Models\Logistichub;
use App\Models\User;
use App\Support\Dev\DbRefresh;
use App\Support\Dev\SetupGuide;
use App\Support\Dev\SystemSwitch;
use Database\Seeders\DemoSeeder;
use Filament\Facades\Filament;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Illuminate\Http\Request;
use Livewire\Livewire;

uses(RefreshDatabase::class);

beforeEach(function () {
    $this->seed(DemoSeeder::class);
    $this->admin = User::where('email', 'admin@example.com')->firstOrFail();
    $this->artisan('dev:grant', ['email' => 'dev@example.com', '--new' => true])->assertSuccessful();
    $this->dev = User::where('email', 'dev@example.com')->firstOrFail();
});

/** What the gate answers for this user on this panel (the middleware itself, no browser session needed). */
function gate(?User $u, string $panel): int
{
    Filament::setCurrentPanel(Filament::getPanel($panel));
    $u ? test()->actingAs($u) : auth()->logout();

    return (new SystemOffGate)->handle(Request::create('/x'), fn () => response('ok'))->getStatusCode();
}

it('gives the Developer panel only to a developer, and hides developers from Admin › Users', function () {
    expect($this->dev->is_developer)->toBeTrue()
        ->and($this->dev->canAccessPanel(Filament::getPanel('dev')))->toBeTrue()
        ->and($this->dev->canAccessPanel(Filament::getPanel('admin')))->toBeTrue()
        ->and($this->admin->canAccessPanel(Filament::getPanel('dev')))->toBeFalse()
        ->and(UserResource::getEloquentQuery()->pluck('email'))->not->toContain('dev@example.com')->toContain('admin@example.com');

    $this->actingAs($this->admin);
    expect(SystemStatus::canAccess())->toBeFalse();

    Filament::setCurrentPanel(Filament::getPanel('dev'));
    $this->actingAs($this->dev);
    foreach ([SystemStatus::class, SetupGuidePage::class, Health::class, Maintenance::class, DatabaseRefresh::class] as $page) {
        expect($page::canAccess())->toBeTrue();
        Livewire::test($page)->assertOk();
    }
    Livewire::test(DatabaseRefresh::class)->assertSee('Sa server lang ito gumagana');

    $this->artisan('dev:reset-password', ['email' => 'dev@example.com'])->assertSuccessful();
    $this->artisan('dev:reset-password', ['email' => 'admin@example.com'])->assertFailed();
});

it('turns the whole system off for everyone but the developer, and on again', function () {
    expect(gate($this->admin, 'admin'))->toBe(200);

    Filament::setCurrentPanel(Filament::getPanel('dev'));
    $this->actingAs($this->dev);
    Livewire::test(SystemStatus::class)->call('ask')->set('reason', '')->call('confirmOff')->assertHasErrors('reason')
        ->set('reason', 'Update sa database')->call('confirmOff')->assertSee('Naka-OFF ang buong system');

    expect(SystemSwitch::isOff())->toBeTrue()
        ->and(gate($this->admin, 'admin'))->toBe(503)
        ->and(gate(User::where('email', 'driver@example.com')->first(), 'delivery'))->toBe(503)
        ->and(gate($this->dev, 'admin'))->toBe(200)
        ->and(gate($this->dev, 'dev'))->toBe(200)
        ->and(DevEvent::where('kind', 'system_off')->exists())->toBeTrue()
        ->and($this->admin->notifications()->count())->toBeGreaterThan(0);

    $this->artisan('system:on')->assertSuccessful();
    expect(SystemSwitch::isOff())->toBeFalse()->and(gate($this->admin, 'admin'))->toBe(200);
});

it('waits for the trips on the road when asked to turn off after today\'s trips', function () {
    $trip = \App\Models\Deliverylog::firstOrFail();
    $trip->forceFill(['taken_at' => now()->subHour(), 'back_at' => null, 'closed_at' => null])->save();
    SystemSwitch::turnOff($this->dev, 'Gabi na update', null, null, true);
    expect(SystemSwitch::isPending())->toBeTrue()->and(SystemSwitch::isOff())->toBeFalse();

    $trip->forceFill(['back_at' => now()])->save();
    expect(SystemSwitch::isOff())->toBeTrue();
    SystemSwitch::turnOn($this->dev);
});

it('finds what is missing and what is wrong in the setup, from the data', function () {
    $wh = $this->admin->warehouse_id;
    WhSection::create(['warehouse_id' => $wh, 'code' => 'B', 'name' => 'Leyte', 'kind' => 'area', 'provinces' => ['Leyte']]);
    WhSection::create(['warehouse_id' => $wh, 'code' => 'C', 'name' => 'Samar', 'kind' => 'area', 'provinces' => ['Samar', 'Leyte']]);
    $main = Logistichub::where('is_company', false)->firstOrFail();
    User::where('email', 'company@example.com')->update(['logistichub_id' => $main->id]);

    $r = SetupGuide::results(true);
    $bad = SetupGuide::problems('bad')->pluck('t')->join(' | ');
    expect($r['sections']['st'])->toBe('bad')->and($r['hubusers']['st'])->toBe('bad')
        ->and($bad)->toContain('Section B at C: parehong may Leyte')->toContain('(co): naka-hub na hindi partner')
        ->and($r['sms']['st'])->toBe('opt')
        ->and(SetupGuide::readyToGoLive())->toBeFalse();

    Filament::setCurrentPanel(Filament::getPanel('dev'));
    $this->actingAs($this->dev);
    Livewire::test(SetupGuidePage::class)->set('tab', 'bad')->assertSee('parehong may Leyte')->call('pick', 'hubusers')->assertSet('tab', 'step')->assertSee('Users ng partner hub');
});

it('does not start a final refresh before the setup is done, and never after it is locked', function () {
    expect(fn () => DbRefresh::start(true, true, $this->dev))->toThrow(RuntimeException::class, 'Hindi pa puwede ang huling refresh');
    \App\Models\AppSetting::put('dev.refresh.locked', true);
    expect(fn () => DbRefresh::start(true, false, $this->dev))->toThrow(RuntimeException::class, 'Naka-lock');
});
DISPATCH_FILE_END_35

echo "▶ Updating the database (keeps your data)"
php artisan migrate --force

echo "▶ Rebuilding the design"
npm run build

echo "▶ Clearing caches"
php artisan optimize:clear

echo "▶ Running the tests"
chmod +x refresh-db.sh 2>/dev/null || true
php artisan test --filter=DeveloperPanelPart49 || echo "Some tests failed — send the red text for help."

echo
echo "✓ Done. Backup: $BACKUP"
echo "  Start the app with:  PHP_CLI_SERVER_WORKERS=4 php artisan serve   (or open https://dispatchsystem.test in Herd)"
