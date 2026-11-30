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
