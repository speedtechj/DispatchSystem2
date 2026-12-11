#!/usr/bin/env bash
#
# Dispatch System — Part 76: PDF printing fix
# Only the files changed in this step; the rest of your project is left as it is.
#
#   cd ~/Desktop/Project/DispatchSystem
#   bash ~/Desktop/Project/part76-pdf-printing-fix.sh

set -euo pipefail
[ -f artisan ] || { echo "Run this from inside your DispatchSystem project folder (the one with 'artisan')."; exit 1; }

STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP="../DispatchSystem-backup-$STAMP.tar.gz"
echo "▶ Backing up the project to $BACKUP"
tar -czf "$BACKUP" --exclude=vendor --exclude=node_modules --exclude=storage/logs .

echo "▶ Writing 6 files"

# ---------------------------------------------------------------- app/Filament/Dev/Pages/SystemStatus.php
mkdir -p 'app/Filament/Dev/Pages'
cat > 'app/Filament/Dev/Pages/SystemStatus.php' <<'DISPATCH_FILE_END_0'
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
DISPATCH_FILE_END_0

# ---------------------------------------------------------------- app/Http/Controllers/InvoiceController.php
mkdir -p 'app/Http/Controllers'
cat > 'app/Http/Controllers/InvoiceController.php' <<'DISPATCH_FILE_END_1'
<?php

namespace App\Http\Controllers;

use App\Models\AppSetting;
use App\Models\Consolidator;
use App\Models\Invoice;
use App\Models\Tripinvoice;
use App\Models\Truckcrew;
use App\Models\User;
use Barryvdh\Snappy\Facades\SnappyPdf as PDF;
use Illuminate\Http\Request;
use Illuminate\Support\Str;
use Symfony\Component\HttpFoundation\Response;

class InvoiceController extends Controller
{
    /** Used until Admin sets another number in Settings → Printing. */
    public const BULK_LIMIT = 15;

    /** The most receipts one bulk print may hold (Admin → Settings → Printing). */
    public static function bulkLimit(): int
    {
        return max(1, min(100, (int) AppSetting::get('print.bulk_limit', self::BULK_LIMIT)));
    }

    /**
     * Printable delivery receipt for one invoice, including the truck and
     * crew of the most recent trip the invoice was loaded on.
     */
    public function tripinvoice(int $invoice): Response
    {
        $invoice = Invoice::findOrFail($invoice);

        return $this->pdf([$this->receiptHtml($invoice)], "invoice-{$invoice->invoice}.pdf");
    }

    /** Several receipts in one PDF, one receipt per page (at most the number set in Settings → Printing). */
    public function bulk(Request $request): Response
    {
        $ids = collect(explode(',', (string) $request->query('ids')))
            ->map(fn ($id) => (int) trim($id))->filter()->unique()->values();

        if ($ids->isEmpty()) {
            abort(422, 'Select the boxes to print.');
        }
        if ($ids->count() > static::bulkLimit()) {
            abort(422, 'You can print at most '.static::bulkLimit().' receipts at once.');
        }

        $invoices = Invoice::whereKey($ids)->get()->sortBy(fn ($i) => $ids->search($i->id))->values();
        abort_if($invoices->isEmpty(), 404);

        return $this->pdf($invoices->map(fn (Invoice $i) => $this->receiptHtml($i))->all(), 'receipts-'.now()->format('Ymd-His').'.pdf');
    }

    protected function receiptHtml(Invoice $invoice): string
    {
        return view('invoices.pdfinvoice', static::receiptData($invoice))->render();
    }

    /** What the printed receipt shows (Part 44: the signed receipt uses the same, with its blank lines filled). */
    public static function receiptData(Invoice $invoice): array
    {
        $trip = Tripinvoice::with('deliverylog.truck')
            ->where('invoice_id', $invoice->id)
            ->latest('id')
            ->first()
            ?->deliverylog;

        $truck = $trip?->truck;

        $crew = $truck
            ? User::with('workposition')
                ->whereIn('id', Truckcrew::where('truck_id', $truck->id)->pluck('crew'))
                ->get()
            : collect();

        // The crew member whose position mentions "driver" is the driver; the next one is the assistant.
        $isDriver = fn (User $user) => Str::contains(
            Str::lower(($user->workposition?->code ?? '').' '.($user->workposition?->position_description ?? '')),
            ['driver', 'drv'],
        );

        $driver = $crew->first($isDriver) ?? $crew->first();
        $leadman = $crew->reject(fn (User $user) => $user->is($driver))->first();

        return [
            'invoice' => $invoice,
            'truck' => $truck,
            'driver' => $driver,
            'leadman' => $leadman,
            'consolidator' => Consolidator::where('code', $invoice->location_code)->first(),
        ];
    }

    /**
     * Join several receipts into one document, each starting on a new page.
     * (One document, because many wkhtmltopdf builds can't take several.)
     *
     * @param  list<string>  $pages
     */
    protected function onePerPage(array $pages): string
    {
        $head = preg_match('~<head[^>]*>.*?</head>~is', $pages[0], $m) ? $m[0] : '<head><meta charset="UTF-8"></head>';
        $bodies = array_map(fn ($html) => preg_match('~<body[^>]*>(.*)</body>~is', $html, $b) ? $b[1] : $html, $pages);
        $last = count($bodies) - 1;

        return '<!DOCTYPE html><html>'.$head.'<body>'
            .implode('', array_map(fn ($body, $i) => '<div style="'.($i < $last ? 'page-break-after: always;' : '').'">'.$body.'</div>', $bodies, array_keys($bodies)))
            .'</body></html>';
    }

    /** @param  list<string>  $pages  one receipt per page */
    protected function pdf(array $pages, string $name): Response
    {
        $binary = \App\Support\Pdf\WkBinary::find();

        // Part 76 (board 113): a clear message instead of a 500 when the PDF program can't be used here.
        if (! $binary) {
            \App\Support\Pdf\WkBinary::remember('pdf.last_print', false, ['n' => count($pages), 'error' => 'No usable PDF program']);

            return static::cannotPrint();
        }
        config(['snappy.pdf.binary' => $binary]);

        $pdf = PDF::loadHTML(count($pages) === 1 ? $pages[0] : $this->onePerPage($pages));

        foreach (['margin-top', 'margin-bottom', 'margin-right', 'margin-left'] as $margin) {
            $pdf->setOption($margin, '5mm');
        }

        // The receipt loads logos and the barcode from files on this server.
        $pdf->setOption('enable-local-file-access', true);

        // A missing logo or image must not stop the whole receipt from printing.
        $pdf->setOption('load-error-handling', 'ignore');
        $pdf->setOption('load-media-error-handling', 'ignore');

        try {
            $out = $pdf->inline($name);
        } catch (\Throwable $e) {
            report($e);
            \App\Support\Pdf\WkBinary::remember('pdf.last_print', false, ['n' => count($pages), 'error' => \Illuminate\Support\Str::limit($e->getMessage(), 200)]);
            \App\Support\Pdf\WkBinary::forget();

            return static::cannotPrint();
        }
        \App\Support\Pdf\WkBinary::remember('pdf.last_print', true, ['n' => count($pages)]);

        return $out;
    }

    /** What the user sees when the receipt can't be made (no 500). */
    public static function cannotPrint(): Response
    {
        return response(
            '<!DOCTYPE html><html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>Can’t make the PDF</title></head>'
            .'<body style="font-family: system-ui, sans-serif; background: #f3f5f7; color: #0e2433; display: grid; place-items: center; min-height: 100vh; margin: 0">'
            .'<div style="max-width: 520px; margin: 20px; padding: 22px 24px; border-radius: 16px; background: #fdecea; line-height: 1.6">'
            .'<b style="font-size: 18px">Can’t make the PDF receipt right now.</b><br>The PDF program is not set up on this site. Ask a developer to open '
            .'<b>Dev panel › System status › PDF printing</b> and press <b>Fix for me</b>.<br><small style="color: #5b6b78">Your boxes are not changed.</small></div></body></html>',
            503,
            ['Content-Type' => 'text/html; charset=utf-8'],
        );
    }
}
DISPATCH_FILE_END_1

# ---------------------------------------------------------------- app/Support/Pdf/WkBinary.php
mkdir -p 'app/Support/Pdf'
cat > 'app/Support/Pdf/WkBinary.php' <<'DISPATCH_FILE_END_2'
<?php

namespace App\Support\Pdf;

use App\Models\AppSetting;
use App\Models\User;
use App\Support\Dev\Dev;
use Illuminate\Support\Facades\Cache;
use Symfony\Component\Process\Process;
use Throwable;

/**
 * Finds the PDF program (wkhtmltopdf) on any computer or domain.
 *
 * Plesk keeps each domain in /var/www/vhosts/<domain>/ (open_basedir): PHP may not even look at a file
 * outside it, and the PDF library checks the file before running it, so a program outside that folder
 * cannot be used by the website even when it runs. Part 76 (board 113): only places PHP may look at are
 * used, in this order: the one saved by Dev panel › System status › Fix for me, WKHTML_PDF_BINARY in .env,
 * <this domain>/bin, the project's bin folder, then the usual system places. The answer is kept for a day,
 * apart for each open_basedir (the command line has none, the website has one).
 */
class WkBinary
{
    /** Tests only: pretend this open_basedir and this domain copy. */
    public static ?string $basedir = null;

    public static ?string $copyPath = null;

    public static function key(): string
    {
        return 'pdf.wk-binary.'.md5(implode('|', [base_path(), (string) (static::$basedir ?? ini_get('open_basedir')), (string) AppSetting::get('pdf.binary'),
            (string) env('WKHTML_PDF_BINARY'), json_encode(config('snappy.pdf.search')), (string) config('snappy.pdf.binary')]));
    }

    public static function find(): ?string
    {
        return Cache::remember(static::key(), 86400, function (): ?string {
            foreach (static::candidates() as $path) {
                if (static::works($path)) {
                    return $path;
                }
            }

            return null;
        }) ?: null;
    }

    public static function forget(): void
    {
        Cache::forget(static::key());
    }

    /** @return list<string> */
    public static function candidates(): array
    {
        if (config('snappy.pdf.search') === false) {
            return array_values(array_filter([config('snappy.pdf.binary')], 'is_string')); // only the set path (tests)
        }
        $list = [AppSetting::get('pdf.binary'), env('WKHTML_PDF_BINARY'), config('snappy.pdf.binary'), static::domainCopy()];
        $list[] = base_path('bin/wkhtmltopdf');
        $list[] = dirname(base_path()).'/bin/wkhtmltopdf';
        $list[] = '/var/www/vhosts/icargoxpress.net/bin/wkhtmltopdf';
        array_push($list, ...static::SYSTEM);

        return array_values(array_unique(array_filter($list, fn ($p) => is_string($p) && $p !== '')));
    }

    public const SYSTEM = ['/usr/local/bin/wkhtmltopdf', '/usr/bin/wkhtmltopdf', '/opt/homebrew/bin/wkhtmltopdf', '/opt/wkhtmltopdf/bin/wkhtmltopdf'];

    /** Where "Fix for me" puts the copy: <domain>/bin on Plesk, else the folder next to the project. */
    public static function domainCopy(): string
    {
        if (static::$copyPath) {
            return static::$copyPath;
        }

        return preg_match('~^(/var/www/vhosts/[^/]+)~', base_path(), $m) ? $m[1].'/bin/wkhtmltopdf' : dirname(base_path()).'/bin/wkhtmltopdf';
    }

    /** May PHP look at this file (open_basedir)? */
    public static function allowed(string $path): bool
    {
        $base = static::$basedir ?? (string) ini_get('open_basedir');
        if ($base === '') {
            return true;
        }
        foreach (explode(PATH_SEPARATOR, $base) as $dir) {
            $dir = rtrim($dir, '/');
            if ($dir !== '' && ($path === $dir || str_starts_with($path, $dir.'/'))) {
                return true;
            }
        }

        return false;
    }

    /** Usable by the website: PHP may look at it (the PDF library checks it), and it is a program. */
    public static function works(string $path): bool
    {
        return static::allowed($path) && @is_file($path) && @is_executable($path);
    }

    /** "wkhtmltopdf 0.12.6", or null when it does not run. Running is allowed even outside open_basedir. */
    public static function version(string $path): ?string
    {
        try {
            $p = new Process([$path, '--version']);
            $p->setTimeout(10);
            $p->run();
            $out = trim($p->getOutput().$p->getErrorOutput());

            return $p->isSuccessful() && str_contains(strtolower($out), 'wkhtmltopdf') ? (preg_match('/wkhtmltopdf\s+[\d.]+/i', $out, $m) ? $m[0] : 'wkhtmltopdf') : null;
        } catch (Throwable) {
            return null;
        }
    }

    // ---------------------------------------------------------------- Dev panel › System status (board 113)

    /** What the 🖨 PDF printing card shows. */
    public static function status(): array
    {
        static::forget();
        $using = static::find();
        $env = (string) env('WKHTML_PDF_BINARY');
        $copy = static::domainCopy();
        $outside = collect([$env, ...static::SYSTEM])->filter()->first(fn ($p) => ! static::allowed($p) && static::version($p));
        $last = AppSetting::get('pdf.last_print');
        $last = is_string($last) ? json_decode($last, true) : (is_array($last) ? $last : null);
        $test = AppSetting::get('pdf.last_test');
        $test = is_string($test) ? json_decode($test, true) : (is_array($test) ? $test : null);

        return [
            'ok' => (bool) $using && ! ($last && ! ($last['ok'] ?? true) && ($last['at'] ?? 0) > (int) AppSetting::get('pdf.fixed_at', 0) && ($last['path'] ?? null) === $using),
            'using' => $using, 'version' => $using ? static::version($using) : null,
            'env' => $env, 'envAllowed' => $env === '' || static::allowed($env), 'envWorks' => $env !== '' && static::works($env),
            'copy' => $copy, 'copyWorks' => static::works($copy), 'copyAllowed' => static::allowed($copy),
            'outside' => $outside, 'outsideVersion' => $outside ? static::version($outside) : null,
            'saved' => AppSetting::get('pdf.binary'),
            'last' => $last, 'test' => $test, 'basedir' => (string) (static::$basedir ?? ini_get('open_basedir')),
            'canFix' => ! $using && (bool) $outside && static::allowed($copy),
        ];
    }

    /** "Fix for me": copy the program that runs into the domain, and use it from now on (saved here, not in .env). */
    public static function fix(?User $by = null): array
    {
        $dest = static::domainCopy();
        $src = collect([(string) env('WKHTML_PDF_BINARY'), ...static::SYSTEM])->filter()->first(fn ($p) => $p !== $dest && static::version($p));
        if (static::works($dest) && static::version($dest)) {
            $src = null; // already there
        } elseif (! $src) {
            return [false, 'No working wkhtmltopdf on this server to copy. Install it (apt install wkhtmltopdf), then press Fix again.'];
        } elseif (! static::allowed($dest)) {
            return [false, 'This site may not write to '.dirname($dest).'. Copy it there by hand.'];
        }
        if ($src) {
            try {
                @mkdir(dirname($dest), 0755, true);
                // cp runs as a program, so it may read the file outside open_basedir
                $p = new Process(['cp', $src, $dest]);
                $p->setTimeout(30);
                $p->run();
                if (! $p->isSuccessful()) {
                    return [false, 'Could not copy: '.trim($p->getErrorOutput() ?: $p->getOutput())];
                }
                @chmod($dest, 0755);
            } catch (Throwable $e) {
                return [false, 'Could not copy: '.$e->getMessage()];
            }
        }
        if (! static::works($dest) || ! static::version($dest)) {
            return [false, 'Copied, but it does not run from '.$dest.'.'];
        }
        // the signed receipt picture uses wkhtmltoimage next to it: copy that too when it is missing
        $img = dirname($dest).'/wkhtmltoimage';
        if (! static::works($img)) {
            foreach (array_filter([$src ? dirname($src).'/wkhtmltoimage' : null, '/usr/local/bin/wkhtmltoimage', '/usr/bin/wkhtmltoimage']) as $from) {
                try {
                    $p = new Process(['cp', $from, $img]);
                    $p->setTimeout(30);
                    $p->run();
                    if ($p->isSuccessful()) {
                        @chmod($img, 0755);
                        break;
                    }
                } catch (Throwable) {
                }
            }
        }
        AppSetting::put('pdf.binary', $dest);
        AppSetting::put('pdf.fixed_at', time());
        static::forget();
        Dev::log('pdf_fix', ['from' => $src, 'to' => $dest], 'done', $by);

        return [true, 'Fixed. Receipts use '.$dest.' from now on.'];
    }

    /** Remember the last print for the card (one small row, no box data). */
    public static function remember(string $key, bool $ok, array $extra = []): void
    {
        try {
            AppSetting::put($key, json_encode(['ok' => $ok, 'at' => time(), 'path' => static::find()] + $extra));
        } catch (Throwable) {
        }
    }
}
DISPATCH_FILE_END_2

# ---------------------------------------------------------------- resources/views/filament/dev/system-status.blade.php
mkdir -p 'resources/views/filament/dev'
cat > 'resources/views/filament/dev/system-status.blade.php' <<'DISPATCH_FILE_END_3'
<x-filament-panels::page>
<div class="flex flex-col gap-5 text-[#0e2433] dark:text-white">
    @php
        $label = ['system_off' => ['OFF', 'text-[#d64236]'], 'system_on' => ['ON', 'text-[#17895e]'], 'system_pending' => ['MAMAYA', 'text-[#b97412]'], 'system_test_on' => ['TEST ON', 'text-[#b97412]'], 'system_test_off' => ['TEST OFF', 'text-[#17895e]']];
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

    {{-- Part 71 (board 106): Test mode --}}
    <div @class(['flex flex-wrap items-start gap-4 rounded-2xl px-5 py-4 ring-1', 'bg-[#fff1dc] ring-[#f0a93b]/50' => $testMode, 'bg-white ring-slate-200 dark:bg-white/5 dark:ring-white/10' => ! $testMode])>
        <span @class(['grid size-12 shrink-0 place-items-center rounded-full text-[20px] font-black text-white', 'bg-[#d98a00]' => $testMode, 'bg-[#17895e]' => ! $testMode])>{{ $testMode ? '⏸' : '▶' }}</span>
        <span class="flex min-w-0 flex-1 flex-col gap-1">
            <span class="flex items-center gap-2"><b class="text-[19px] font-black">Test mode</b><span @class(['rounded-full px-2.5 py-0.5 text-[12px] font-extrabold', 'bg-[#d98a00] text-white' => $testMode, 'bg-slate-200 text-slate-700' => ! $testMode])>{{ $testMode ? 'ON' : 'OFF' }}</span></span>
            <small class="text-[13.5px]">{{ $testMode ? 'Hindi nagpapadala ng status sa mga consolidator at ng SMS, para hindi makarating sa kanila ang test data.' : 'Tuloy ang pagpapadala ng status sa mga consolidator at ng SMS: totoong trabaho.' }}</small>
            <span class="flex flex-wrap gap-2 pt-1 text-[12.5px] font-bold">
                <span class="rounded-lg bg-white/80 px-2.5 py-1 ring-1 ring-black/10 dark:bg-white/10">{{ $holding['links'] }} {{ \Illuminate\Support\Str::plural('connection', $holding['links']) }} {{ $testMode ? 'waiting' : 'running' }}</span>
                <span class="rounded-lg bg-white/80 px-2.5 py-1 ring-1 ring-black/10 dark:bg-white/10">{{ $holding['hold'] }} in hold · {{ $holding['waiting'] }} waiting</span>
                <span class="rounded-lg bg-white/80 px-2.5 py-1 ring-1 ring-black/10 dark:bg-white/10">SMS {{ $testMode ? 'paused' : 'on' }}</span>
            </span>
            @if ($testMode && $testSince)<small class="text-[12px] text-slate-500">Naka-ON mula {{ \Illuminate\Support\Carbon::parse($testSince)->format('M j · g:i A') }}</small>@endif
        </span>
        @if ($testMode)
            <button type="button" wire:click="$set('askTest', true)" class="h-11 self-center rounded-xl bg-[#0e2433] px-5 text-[14px] font-black text-white">I-off ang Test mode</button>
        @else
            <button type="button" wire:click="testOn" wire:confirm="I-on ulit ang Test mode? Hihinto ang pagpapadala ng status at SMS." class="h-11 self-center rounded-xl bg-white px-5 text-[14px] font-black ring-1 ring-slate-300 dark:bg-white/5">I-on ulit ang Test mode</button>
        @endif
    </div>
    @if ($askTest && $testMode)
        <div class="flex flex-col gap-3 rounded-2xl bg-white p-5 ring-2 ring-[#f6be00] dark:bg-white/5">
            <b class="text-[17px]">I-off ang Test mode?</b>
            <span class="text-[14px] text-slate-600 dark:text-slate-300">Gawin ito kapag totoong trabaho na ang ginagawa sa bagong system.</span>
            <ul class="m-0 flex list-disc flex-col gap-1 pl-5 text-[14px]">
                <li>Tuloy ang pagpapadala sa <b>{{ $holding['links'] }} {{ \Illuminate\Support\Str::plural('connection', $holding['links']) }}</b>.</li>
                <li>Maipapadala sa CMS nila ang <b>{{ $holding['hold'] + $holding['waiting'] }} status</b> sa susunod na minuto, at makikita ng mga customer nila.</li>
                <li>Tuloy ulit ang <b>SMS</b> sa mga customer.</li>
                <li>Kapag nag-Test refresh ulit, babalik ang Test mode.</li>
            </ul>
            <label class="flex items-center gap-3 rounded-xl bg-[#fff8e6] px-4 py-3 text-[14px] font-bold ring-1 ring-[#f3d58a] dark:bg-white/5"><input type="checkbox" wire:model.live="realWork"> Totoong trabaho na ang mga scan sa bagong system</label>
            <span class="flex justify-end gap-2"><button type="button" wire:click="$set('askTest', false)" class="rounded-xl bg-white px-4 py-2.5 text-[13.5px] font-bold ring-1 ring-slate-200 dark:bg-white/5">Cancel</button><button type="button" wire:click="testOff" @disabled(! $realWork) class="rounded-xl bg-[#0e2433] px-5 py-2.5 text-[13.5px] font-black text-white disabled:opacity-40">I-off ang Test mode</button></span>
        </div>
    @endif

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
    {{-- Part 76 (board 113): 🖨 PDF printing --}}
    @php
        $pr = fn ($icon, $tone, $title, $sub) => ['icon' => $icon, 'tone' => $tone, 'title' => $title, 'sub' => $sub];
        $rows = [];
        if ($pdf['using']) {
            $rows[] = $pr('✓', 'ok', 'Using '.$pdf['using'], ($pdf['copyWorks'] && $pdf['using'] === $pdf['copy'] ? 'Inside the domain · ' : '').($pdf['version'] ?? ''));
        }
        if ($pdf['env'] !== '' && ! $pdf['envAllowed']) {
            $rows[] = $pr($pdf['using'] ? '!' : '✗', $pdf['using'] ? 'warn' : 'bad', '.env '.($pdf['using'] ? 'still ' : '').'says '.$pdf['env'], $pdf['using'] ? 'Not used: outside the allowed folder. Ignored safely, even after an upload from the Mac.' : 'Plesk does not let the website look outside '.str_replace(':', ', ', $pdf['basedir']).' (open_basedir). This made the 500 error.');
        }
        if (! $pdf['using'] && $pdf['outside']) {
            $rows[] = $pr('✓', 'ok', 'The program works on this server', ($pdf['outsideVersion'] ?? 'wkhtmltopdf').' found in '.dirname($pdf['outside']));
        }
        if (! $pdf['using'] && ! $pdf['copyWorks']) {
            $rows[] = $pr('–', 'warn', 'No copy inside the domain yet', $pdf['copy']);
        }
        if ($pdf['test']) {
            $t = $pdf['test'];
            $rows[] = $pr($t['ok'] ? '✓' : '✗', $t['ok'] ? 'ok' : 'bad', ($t['ok'] ? 'Test receipt printed' : 'Test failed').' · '.\Illuminate\Support\Carbon::createFromTimestamp($t['at'])->timezone(config('app.timezone'))->format('M j · g:i A'), $t['ok'] ? '1 page · '.number_format(($t['ms'] ?? 0) / 1000, 1).' s' : ($t['error'] ?? ''));
        }
        if ($pdf['last']) {
            $l = $pdf['last'];
            $rows[] = $pr($l['ok'] ? '✓' : '✗', $l['ok'] ? 'ok' : 'bad', ($l['ok'] ? 'Last print' : 'Last print failed').' · '.\Illuminate\Support\Carbon::createFromTimestamp($l['at'])->timezone(config('app.timezone'))->format('M j · g:i A'), ($l['n'] ?? 1).' '.\Illuminate\Support\Str::plural('receipt', $l['n'] ?? 1).($l['ok'] ? '' : ' · '.($l['error'] ?? '')));
        }
        if (! $pdf['using'] && ! $pdf['outside']) {
            $rows[] = $pr('✗', 'bad', 'wkhtmltopdf is not on this server', 'Install it on the server (apt install wkhtmltopdf), then press Check again.');
        }
    @endphp
    <div class="flex flex-col gap-2 rounded-2xl bg-white p-5 ring-1 ring-slate-200 dark:bg-white/5 dark:ring-white/10">
        <div class="flex items-center justify-between gap-3">
            <b class="text-[17px]">🖨 PDF printing (delivery receipts)</b>
            @if ($pdf['ok'])<span class="rounded-full bg-emerald-50 px-3 py-1 text-[13px] font-black text-emerald-700 dark:bg-emerald-500/10">✓ Working</span>@else<span class="rounded-full bg-red-50 px-3 py-1 text-[13px] font-black text-red-700 dark:bg-red-500/10">✗ Not working</span>@endif
        </div>
        @foreach ($rows as $r)
            <div class="flex items-start gap-3 border-t border-slate-100 py-2.5 text-[14px] dark:border-white/10">
                <b @class(['w-5 shrink-0 text-[17px]', 'text-emerald-700' => $r['tone'] === 'ok', 'text-red-700' => $r['tone'] === 'bad', 'text-amber-700' => $r['tone'] === 'warn'])>{{ $r['icon'] }}</b>
                <span><b class="break-all">{{ $r['title'] }}</b><br><small class="text-slate-500">{{ $r['sub'] }}</small></span>
            </div>
        @endforeach
        <div class="flex flex-wrap items-center gap-2.5 pt-1">
            @if (! $pdf['using'] && $pdf['canFix'])
                <button type="button" wire:click="fixPdf" wire:loading.attr="disabled" class="rounded-xl bg-[#f6be00] px-5 py-2.5 font-black text-[#0a1219]"><span wire:loading.remove wire:target="fixPdf">🛠 Fix for me</span><span wire:loading wire:target="fixPdf">Fixing…</span></button>
            @endif
            <button type="button" wire:click="testPdf" wire:loading.attr="disabled" class="rounded-xl border border-slate-200 bg-white px-4 py-2.5 font-bold dark:border-white/10 dark:bg-white/5"><span wire:loading.remove wire:target="testPdf">🧾 Print a test receipt</span><span wire:loading wire:target="testPdf">Printing…</span></button>
            <button type="button" wire:click="recheckPdf" class="rounded-xl border border-slate-200 bg-white px-4 py-2.5 font-bold dark:border-white/10 dark:bg-white/5">↺ Check again</button>
        </div>
        @if (! $pdf['using'] && $pdf['canFix'])
            <small class="text-[12.5px] text-slate-500">Fix for me: copies the program inside the domain ({{ $pdf['copy'] }}) and uses it from now on (saved in the system, not in .env). Nothing else changes.</small>
        @endif
    </div>
    <div class="flex flex-wrap items-center gap-3 rounded-xl bg-[#0b1620] px-4 py-3 font-mono text-[13px] text-slate-200"><span class="text-slate-400">Kung hindi mabuksan ang /dev, sa server:</span><span>php artisan system:on</span></div>
</div>
</x-filament-panels::page>
DISPATCH_FILE_END_3

# ---------------------------------------------------------------- tests/Feature/BulkPrintTest.php
mkdir -p 'tests/Feature'
cat > 'tests/Feature/BulkPrintTest.php' <<'DISPATCH_FILE_END_4'
<?php

use App\Filament\Pages\PrintSettings;
use App\Filament\Resources\Deliverylogs\Pages\EditDeliverylog;
use App\Filament\Resources\Deliverylogs\RelationManagers\TripinvoicesRelationManager;
use App\Http\Controllers\InvoiceController;
use App\Models\Deliverylog;
use App\Models\Invoice;
use App\Models\Tripinvoice;
use App\Models\User;
use Database\Seeders\DemoSeeder;
use Filament\Facades\Filament;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Livewire\Livewire;

uses(RefreshDatabase::class);

beforeEach(function () {
    $this->seed(DemoSeeder::class);
    $this->admin = User::where('email', 'admin@example.com')->firstOrFail();
    $this->actingAs($this->admin);
    Filament::setCurrentPanel(Filament::getPanel('admin'));
    config(['snappy.pdf.binary' => '/nowhere/wkhtmltopdf', 'snappy.pdf.search' => false]);
});

it('prints up to 15 receipts in one go, and refuses more', function () {
    $ids = Invoice::limit(3)->pluck('id')->join(',');
    // the PDF program is not installed here: the page explains it instead of crashing
    $this->get('/tripinv/print?ids='.$ids)->assertStatus(503)->assertSee('Fix for me');
    $this->get('/tripinv/print?ids='.implode(',', range(1, 16)))->assertStatus(422);
    $this->get('/tripinv/print')->assertStatus(422);
    auth()->logout();
    $this->get('/tripinv/print?ids='.$ids)->assertRedirect();
});

it('opens the receipts of the ticked boxes from the trip, at most 15', function () {
    $trip = Deliverylog::firstOrFail();
    $boxes = Tripinvoice::where('deliverylog_id', $trip->id)->get();

    Livewire::test(TripinvoicesRelationManager::class, ['ownerRecord' => $trip, 'pageClass' => EditDeliverylog::class])
        ->assertTableBulkActionExists('printSelected')
        ->callTableBulkAction('printSelected', $boxes->take(2))
        ->assertHasNoTableBulkActionErrors();

    // more than 15 selected: a message instead of a print
    foreach (range(1, 16) as $i) {
        $b = $boxes->first()->replicate();
        $inv = Invoice::find($b->invoice_id)->replicate();
        $inv->invoice = 'P'.$i;
        $inv->save();
        $b->forceFill(['invoice_id' => $inv->id, 'invoice' => $inv->invoice])->save();
    }
    Livewire::test(TripinvoicesRelationManager::class, ['ownerRecord' => $trip, 'pageClass' => EditDeliverylog::class])
        ->callTableBulkAction('printSelected', Tripinvoice::where('deliverylog_id', $trip->id)->get())
        ->assertNotified();
});

it('lets Admin change how many receipts one print may hold', function () {
    Livewire::test(PrintSettings::class)->assertSet('bulkLimit', 15)
        ->set('bulkLimit', 500)->call('save')->assertHasErrors('bulkLimit')
        ->set('bulkLimit', 20)->call('save')->assertHasNoErrors();

    expect(InvoiceController::bulkLimit())->toBe(20);
    config(['snappy.pdf.binary' => '/nowhere/wkhtmltopdf', 'snappy.pdf.search' => false]);
    $this->get('/tripinv/print?ids='.implode(',', range(1, 16)))->assertStatus(503); // 16 is fine now (no PDF program here)
    $this->get('/tripinv/print?ids='.implode(',', range(1, 21)))->assertStatus(422);
});
DISPATCH_FILE_END_4

# ---------------------------------------------------------------- tests/Feature/PdfPrintingPart76Test.php
mkdir -p 'tests/Feature'
cat > 'tests/Feature/PdfPrintingPart76Test.php' <<'DISPATCH_FILE_END_5'
<?php

use App\Filament\Dev\Pages\SystemStatus;
use App\Models\AppSetting;
use App\Models\Invoice;
use App\Models\User;
use App\Support\Pdf\WkBinary;
use Database\Seeders\DemoSeeder;
use Filament\Facades\Filament;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Livewire\Livewire;

uses(RefreshDatabase::class);

beforeEach(function () {
    $this->root = sys_get_temp_dir().'/pdf76-'.uniqid();
    mkdir($this->root.'/site', 0777, true);
    mkdir($this->root.'/outside', 0777, true);
    // a pretend wkhtmltopdf that answers --version, outside the site
    $this->prog = $this->root.'/outside/wkhtmltopdf';
    file_put_contents($this->prog, "#!/bin/sh\necho 'wkhtmltopdf 0.12.6 (with patched qt)'\n");
    chmod($this->prog, 0755);
    config(['snappy.pdf.search' => true, 'snappy.pdf.binary' => $this->prog]);
    putenv('WKHTML_PDF_BINARY='.$this->prog);
    WkBinary::$basedir = $this->root.'/site/:/nowhere-tmp/';
    WkBinary::$copyPath = $this->root.'/site/bin/wkhtmltopdf';
    WkBinary::forget();
});

afterEach(function () {
    WkBinary::$basedir = null;
    WkBinary::$copyPath = null;
    putenv('WKHTML_PDF_BINARY');
    exec('rm -rf '.escapeshellarg($this->root));
});

it('does not use a program outside the allowed folder, even when .env names it and it runs', function () {
    expect(WkBinary::allowed($this->prog))->toBeFalse()
        ->and(WkBinary::version($this->prog))->toBe('wkhtmltopdf 0.12.6')
        ->and(WkBinary::works($this->prog))->toBeFalse()
        ->and(WkBinary::find())->toBeNull();

    $s = WkBinary::status();
    expect($s['ok'])->toBeFalse()->and($s['envAllowed'])->toBeFalse()->and($s['outside'])->not->toBeNull()->and($s['canFix'])->toBeTrue();
});

it('Fix for me copies it inside the domain and uses it from now on, saved in the system', function () {
    [$ok, $msg] = WkBinary::fix();
    expect($ok)->toBeTrue()->and($msg)->toContain('Fixed')
        ->and(AppSetting::get('pdf.binary'))->toBe($this->root.'/site/bin/wkhtmltopdf')
        ->and(WkBinary::find())->toBe($this->root.'/site/bin/wkhtmltopdf');

    $s = WkBinary::status();
    expect($s['ok'])->toBeTrue()->and($s['using'])->toBe($this->root.'/site/bin/wkhtmltopdf')->and($s['envAllowed'])->toBeFalse();
});

it('shows a clear page instead of a 500 when the receipt cannot be made', function () {
    $this->seed(DemoSeeder::class);
    $this->actingAs(User::where('email', 'warehouse@example.com')->firstOrFail());
    $id = Invoice::query()->value('id');

    $this->get(route('invoicepdf', $id))->assertStatus(503)->assertSee('Can’t make the PDF receipt right now.', false)->assertSee('Fix for me');
    $this->get(route('invoicepdf.bulk', ['ids' => $id]))->assertStatus(503);
    expect(json_decode(AppSetting::get('pdf.last_print'), true)['ok'])->toBeFalse();
});

it('has the 🖨 card in Dev panel › System status with Fix for me', function () {
    $this->seed(DemoSeeder::class);
    $this->artisan('dev:grant', ['email' => 'dev@example.com', '--new' => true])->assertSuccessful();
    $this->actingAs(User::where('email', 'dev@example.com')->firstOrFail());
    Filament::setCurrentPanel(Filament::getPanel('dev'));

    Livewire::test(SystemStatus::class)->assertSee('PDF printing (delivery receipts)')->assertSee('Not working')->assertSee('Fix for me')
        ->call('fixPdf')->assertSee('Working')->assertSee('Using '.$this->root.'/site/bin/wkhtmltopdf')->assertDontSee('🛠 Fix for me');
});
DISPATCH_FILE_END_5

echo "▶ Rebuilding the design"
npm run build

echo "▶ Clearing caches"
php artisan optimize:clear
php artisan queue:restart >/dev/null 2>&1 || true   # the worker picks up the new code

echo "▶ Running the tests"
php artisan test --filter="PdfPrintingPart76Test|WkBinaryTest|BulkPrintTest" || echo "Some tests failed — send the red text for help."

echo
echo "✓ Done. Backup: $BACKUP"
echo "  On the server after deploying:  php artisan optimize:clear && php artisan queue:restart"
echo "  Start the app with:  PHP_CLI_SERVER_WORKERS=4 php artisan serve   (or open https://dispatchsystem.test in Herd)"
