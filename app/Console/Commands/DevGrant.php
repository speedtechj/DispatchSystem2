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
