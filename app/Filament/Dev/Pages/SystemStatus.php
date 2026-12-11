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

    /** Part 71 (board 106): Test mode off and on by hand. */
    public bool $askTest = false;

    public bool $realWork = false;

    public function testOff(): void
    {
        if (! $this->realWork) {
            $this->askTest = true;

            return;
        }
        \App\Support\Dev\TestMode::turnOff(Auth::user(), 'Developer › System status');
        $this->askTest = false;
        $this->realWork = false;
        Notification::make()->title('Test mode OFF')->body('Tuloy na ang pagpapadala ng status sa mga consolidator at ng SMS.')->success()->send();
    }

    public function testOn(): void
    {
        \App\Support\Dev\TestMode::turnOn(Auth::user(), 'Developer › System status');
        Notification::make()->title('Test mode ON')->body('Hindi muna nagpapadala ng status at SMS.')->warning()->send();
    }

    // ---------------------------------------------------------------- Part 76 (board 113): 🖨 PDF printing

    public function fixPdf(): void
    {
        [$ok, $msg] = \App\Support\Pdf\WkBinary::fix(Auth::user());
        Notification::make()->title($ok ? 'PDF printing fixed' : 'Not fixed')->body($msg)->{$ok ? 'success' : 'danger'}()->send();
    }

    public function testPdf(): void
    {
        $bin = \App\Support\Pdf\WkBinary::find();
        if (! $bin) {
            \App\Support\Pdf\WkBinary::remember('pdf.last_test', false, ['error' => 'No usable PDF program']);
            Notification::make()->title('No usable PDF program')->body('Press Fix for me first.')->danger()->send();

            return;
        }
        $t0 = microtime(true);
        try {
            config(['snappy.pdf.binary' => $bin]);
            $out = \Barryvdh\Snappy\Facades\SnappyPdf::loadHTML('<html><body><h1>Test receipt</h1><p>'.e(config('app.name')).' · '.now()->format('M j, Y g:i A').'</p></body></html>')->output();
            $ok = str_starts_with($out, '%PDF');
            $ms = (int) round((microtime(true) - $t0) * 1000);
            \App\Support\Pdf\WkBinary::remember('pdf.last_test', $ok, ['ms' => $ms]);
            Dev::log('pdf_test', ['ok' => $ok, 'ms' => $ms], $ok ? 'done' : 'failed', Auth::user());
            Notification::make()->title($ok ? 'Test receipt printed' : 'The PDF came out empty')->body($ok ? '1 page · '.number_format($ms / 1000, 1).' s' : null)->{$ok ? 'success' : 'danger'}()->send();
        } catch (\Throwable $e) {
            \App\Support\Pdf\WkBinary::remember('pdf.last_test', false, ['error' => \Illuminate\Support\Str::limit($e->getMessage(), 200)]);
            Notification::make()->title('Test failed')->body(\Illuminate\Support\Str::limit($e->getMessage(), 200))->danger()->send();
        }
    }

    public function recheckPdf(): void
    {
        \App\Support\Pdf\WkBinary::forget();
    }

    protected function getViewData(): array
    {
        $s = SystemSwitch::state();
        $off = SystemSwitch::isOff();

        return [
            'testMode' => \App\Support\Dev\TestMode::on(), 'testSince' => \App\Support\Dev\TestMode::since(), 'holding' => \App\Support\Dev\TestMode::holding(),
            'ready' => Dev::ready(), 'state' => $s, 'off' => $off, 'pending' => ! $off && $s['mode'] === 'pending', 'road' => SystemSwitch::onRoad(),
            'pdf' => \App\Support\Pdf\WkBinary::status(),
            'history' => Dev::ready() ? DevEvent::with('user:id,first_name')->where('kind', 'like', 'system_%')->latest('id')->limit(8)->get() : collect(),
        ];
    }
}
