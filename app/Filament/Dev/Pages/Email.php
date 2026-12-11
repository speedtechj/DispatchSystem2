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
