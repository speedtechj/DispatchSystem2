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
