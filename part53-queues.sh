#!/usr/bin/env bash
#
# Dispatch System — Part 53 · Hiwalay na pila: chat at export una, larawan huli
# Only the files changed in this step; the rest of your project is left as it is.
#
#   cd ~/Desktop/Project/DispatchSystem
#   bash ~/Desktop/Project/part53-queues.sh

set -euo pipefail
[ -f artisan ] || { echo "Run this from inside your DispatchSystem project folder (the one with 'artisan')."; exit 1; }

STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP="../DispatchSystem-backup-$STAMP.tar.gz"
echo "▶ Backing up the project to $BACKUP"
tar -czf "$BACKUP" --exclude=vendor --exclude=node_modules --exclude=storage/logs .

echo "▶ Writing 14 files"

# ---------------------------------------------------------------- app/Events/ChatMessageSent.php
mkdir -p 'app/Events'
cat > 'app/Events/ChatMessageSent.php' <<'DISPATCH_FILE_END_0'
<?php

namespace App\Events;

use Illuminate\Broadcasting\PrivateChannel;
use Illuminate\Contracts\Broadcasting\ShouldBroadcast;

/** Part 51/52d: a new chat message (sent by the queue worker). Only the people who may see that chat can listen (routes/channels.php). */
class ChatMessageSent implements ShouldBroadcast
{
    /** Part 52d: sent by the queue worker, a few tries, never waiting long on Reverb. */
    public int $tries = 2;

    public int $timeout = 15;

    public function __construct(public int $threadId, public int $messageId) {}

    /** Part 53: its own queue, taken first. */
    public function broadcastQueue(): string
    {
        return \App\Support\Queues::for(\App\Support\Queues::LIVE);
    }

    public function broadcastOn(): array
    {
        return [new PrivateChannel('chat.'.$this->threadId)];
    }

    public function broadcastAs(): string
    {
        return 'message';
    }

    public function broadcastWith(): array
    {
        return ['id' => $this->messageId];
    }
}
DISPATCH_FILE_END_0

# ---------------------------------------------------------------- app/Filament/Exports/DeliveryinvExporter.php
mkdir -p 'app/Filament/Exports'
cat > 'app/Filament/Exports/DeliveryinvExporter.php' <<'DISPATCH_FILE_END_1'
<?php

namespace App\Filament\Exports;

use App\Models\Consolidator;
use App\Models\Deliveryinv;
use Filament\Actions\Exports\ExportColumn;
use Filament\Actions\Exports\Exporter;
use Filament\Actions\Exports\Models\Export;
use Illuminate\Database\Eloquent\Model;
use Illuminate\Support\Number;

class DeliveryinvExporter extends Exporter
{
    protected static ?string $model = Deliveryinv::class;

    public static function getColumns(): array
    {
        return [
            ExportColumn::make('company')
                ->label('Company')
                ->state(function (Model $record) {
                    return Consolidator::nameForCode($record->invdata->location_code);
                }),
            ExportColumn::make('invdata.invoice')->label('Invoice No.'),
            ExportColumn::make('invdata.batchno')->label('Batch No.'),
            ExportColumn::make('invdata.sender_name')->label('Sender'),
            ExportColumn::make('invdata.receiver_name')->label('Receiver'),
            ExportColumn::make('invdata.receiver_address')->label('Receiver Address'),
            ExportColumn::make('invdata.receiver_barangay')->label('Receiver Barangay'),
            ExportColumn::make('invdata.receiver_city')->label('Receiver City'),
            ExportColumn::make('invdata.receiver_province')->label('Receiver Province'),
            ExportColumn::make('invdata.boxtype')->label('Box Type'),
            ExportColumn::make('is_delivered')->label('Delivered')
                ->state(function (Model $record) {
                    return $record->is_delivered ? 'Delivered' : 'Not Delivered';
                }),

            // ExportColumn::make('deliverylog_id'),
            // ExportColumn::make('invoice_id'),
            // ExportColumn::make('is_loaded'),
            // ExportColumn::make('is_delivered'),
            // ExportColumn::make('logistichub_id'),
            // ExportColumn::make('delivery_picture'),
            // ExportColumn::make('created_at'),
            // ExportColumn::make('updated_at'),
            // ExportColumn::make('deliveryloghub_id'),
            // ExportColumn::make('is_loaded_hub'),
            // ExportColumn::make('hub_assigned'),
        ];
    }

    public static function getCompletedNotificationBody(Export $export): string
    {
        $body = 'Your deliveryinv export has completed and '.Number::format($export->successful_rows).' '.str('row')->plural($export->successful_rows).' exported.';

        if ($failedRowsCount = $export->getFailedRowsCount()) {
            $body .= ' '.Number::format($failedRowsCount).' '.str('row')->plural($failedRowsCount).' failed to export.';
        }

        return $body;
    }

    /** Part 53: exports have their own queue, before photos. */
    public function getJobQueue(): ?string
    {
        return \App\Support\Queues::for(\App\Support\Queues::EXPORTS);
    }
}
DISPATCH_FILE_END_1

# ---------------------------------------------------------------- app/Filament/Exports/InvoiceExporter.php
mkdir -p 'app/Filament/Exports'
cat > 'app/Filament/Exports/InvoiceExporter.php' <<'DISPATCH_FILE_END_2'
<?php

namespace App\Filament\Exports;

use App\Models\Consolidator;
use App\Models\Invoice;
use Filament\Actions\Exports\ExportColumn;
use Filament\Actions\Exports\Exporter;
use Filament\Actions\Exports\Models\Export;
use Illuminate\Database\Eloquent\Model;
use Illuminate\Support\Number;

class InvoiceExporter extends Exporter
{
    protected static ?string $model = Invoice::class;

    public static function getColumns(): array
    {
        return [
            ExportColumn::make('company')
                ->label('Company')
                ->state(function (Model $record) {
                    return Consolidator::nameForCode($record->location_code);

                }),
            //  ExportColumn::make('container_id'),
            ExportColumn::make('invoice'),
            ExportColumn::make('batchno'),
            ExportColumn::make('sender_name'),
            ExportColumn::make('receiver_name'),
            ExportColumn::make('receiver_address'),
            ExportColumn::make('receiver_barangay'),
            ExportColumn::make('receiver_city'),
            ExportColumn::make('receiver_province'),
            ExportColumn::make('receiver_mobile_no'),
            ExportColumn::make('receiver_home_no'),
            ExportColumn::make('boxtype'),

        ];
    }

    public static function getCompletedNotificationBody(Export $export): string
    {
        $body = 'Your invoice export has completed and '.Number::format($export->successful_rows).' '.str('row')->plural($export->successful_rows).' exported.';

        if ($failedRowsCount = $export->getFailedRowsCount()) {
            $body .= ' '.Number::format($failedRowsCount).' '.str('row')->plural($failedRowsCount).' failed to export.';
        }

        return $body;
    }

    /** Part 53: exports have their own queue, before photos. */
    public function getJobQueue(): ?string
    {
        return \App\Support\Queues::for(\App\Support\Queues::EXPORTS);
    }
}
DISPATCH_FILE_END_2

# ---------------------------------------------------------------- app/Filament/Exports/RouteinvoiceExporter.php
mkdir -p 'app/Filament/Exports'
cat > 'app/Filament/Exports/RouteinvoiceExporter.php' <<'DISPATCH_FILE_END_3'
<?php

namespace App\Filament\Exports;

use App\Models\Consolidator;
use App\Models\Routeinvoice;
use Filament\Actions\Exports\ExportColumn;
use Filament\Actions\Exports\Exporter;
use Filament\Actions\Exports\Models\Export;
use Illuminate\Database\Eloquent\Model;
use Illuminate\Support\Number;

class RouteinvoiceExporter extends Exporter
{
    protected static ?string $model = Routeinvoice::class;

    public static function getColumns(): array
    {
        return [
            ExportColumn::make('company')
                ->label('Company')
                ->state(function (Model $record) {
                    return Consolidator::nameForCode($record->location_code);
                }),
            ExportColumn::make('invoice'),
            ExportColumn::make('batchno'),
            ExportColumn::make('sender_name'),
            ExportColumn::make('receiver_name'),
            ExportColumn::make('receiver_address'),
            ExportColumn::make('receiver_barangay'),
            ExportColumn::make('receiver_city'),
            ExportColumn::make('receiver_province'),

        ];
    }

    public static function getCompletedNotificationBody(Export $export): string
    {
        $body = 'Your routeinvoice export has completed and '.Number::format($export->successful_rows).' '.str('row')->plural($export->successful_rows).' exported.';

        if ($failedRowsCount = $export->getFailedRowsCount()) {
            $body .= ' '.Number::format($failedRowsCount).' '.str('row')->plural($failedRowsCount).' failed to export.';
        }

        return $body;
    }

    /** Part 53: exports have their own queue, before photos. */
    public function getJobQueue(): ?string
    {
        return \App\Support\Queues::for(\App\Support\Queues::EXPORTS);
    }
}
DISPATCH_FILE_END_3

# ---------------------------------------------------------------- app/Filament/Exports/TripinvoiceExporter.php
mkdir -p 'app/Filament/Exports'
cat > 'app/Filament/Exports/TripinvoiceExporter.php' <<'DISPATCH_FILE_END_4'
<?php

namespace App\Filament\Exports;

use App\Models\Consolidator;
use App\Models\Deliverylog;
use App\Models\Invoice;
use App\Models\Tripinvoice;
use Filament\Actions\Exports\ExportColumn;
use Filament\Actions\Exports\Exporter;
use Filament\Actions\Exports\Models\Export;
use Illuminate\Database\Eloquent\Model;
use Illuminate\Support\Facades\Log;
use Illuminate\Support\Number;

// use Log;

class TripinvoiceExporter extends Exporter
{
    protected static ?string $model = Tripinvoice::class;

    public static function getColumns(): array
    {
        return [
            ExportColumn::make('trip_number')
                ->label('Trip Number')
                ->state(function (Model $record) {

                    if ($record->deliveryloghub_id) {
                        return Deliverylog::where('id', $record->deliveryloghub_id)->value('trip_number');
                    } else {
                        return $record->deliverylog->trip_number;
                    }

                    //   return $record->deliverylog->trip_number;
                }),
            // ExportColumn::make('invoice.container.consolidator.company_name')
            // ->label('Company'),
            ExportColumn::make('company')
                ->label('Company')
                ->state(function (Model $record) {
                    return Consolidator::nameForCode($record->invdata->location_code);

                }),
            ExportColumn::make('invoice')
                ->label('Invoice'),
            ExportColumn::make('invdata.is_priority')
                ->label('Is Priority')
                ->state(function (Model $record) {
                    return $record->invdata->is_priority ? 'Yes' : 'No';
                }),
            ExportColumn::make('invdata.batchno')
                ->label('Batch'),
            ExportColumn::make('invdata.receiver_name')
                ->label('Receiver'),
            ExportColumn::make('invdata.receiver_address')
                ->label('Address'),
            ExportColumn::make('invdata.receiver_barangay')
                ->label('Barangay'),
            ExportColumn::make('invdata.receiver_city')
                ->label('City'),
            ExportColumn::make('invdata.receiver_province')
                ->label('Province'),
            ExportColumn::make('invdata.boxtype')
                ->label('Boxtype'),
            ExportColumn::make('invoiceissue.boxissue.issue_type')
                ->label('Issue Type'),
            // ExportColumn::make('invoice.batchno')
            // ->label('Batch No'),
            // ExportColumn::make('invdata.routearea.description')
            // ->label('Route Area'),
        ];
    }

    public static function getCompletedNotificationBody(Export $export): string
    {
        $body = 'Your tripinvoice export has completed and '.Number::format($export->successful_rows).' '.str('row')->plural($export->successful_rows).' exported.';

        if ($failedRowsCount = $export->getFailedRowsCount()) {
            $body .= ' '.Number::format($failedRowsCount).' '.str('row')->plural($failedRowsCount).' failed to export.';
        }

        return $body;
    }

    /** Part 53: exports have their own queue, before photos. */
    public function getJobQueue(): ?string
    {
        return \App\Support\Queues::for(\App\Support\Queues::EXPORTS);
    }
}
DISPATCH_FILE_END_4

# ---------------------------------------------------------------- app/Filament/Exports/WhtripinvoiceExporter.php
mkdir -p 'app/Filament/Exports'
cat > 'app/Filament/Exports/WhtripinvoiceExporter.php' <<'DISPATCH_FILE_END_5'
<?php

namespace App\Filament\Exports;

use App\Models\Whtripinvoice;
use Filament\Actions\Exports\ExportColumn;
use Filament\Actions\Exports\Exporter;
use Filament\Actions\Exports\Models\Export;
use Illuminate\Database\Eloquent\Model;
use Illuminate\Support\Number;

class WhtripinvoiceExporter extends Exporter
{
    protected static ?string $model = Whtripinvoice::class;

    public static function getColumns(): array
    {
        return [

            ExportColumn::make('whdeliverylog.trip_number')
            ->label('Trip Number'),
            ExportColumn::make('truck.plate_no')
            ->label('Plate Number'),
            ExportColumn::make('invoice.invoice')
            ->label('Invoice'),
             ExportColumn::make('invoice.sender_name')
            ->label('Sender'),
              ExportColumn::make('invoice.receiver_name')
            ->label('Receiver'),
              ExportColumn::make('invoice.receiver_address')
            ->label('Address'),
              ExportColumn::make('invoice.receiver_barangay')
            ->label('Barangay'),
              ExportColumn::make('invoice.receiver_city')
            ->label('City'),
              ExportColumn::make('invoice.receiver_province')
            ->label('Province'),
            ExportColumn::make('is_unloaded')
            ->label('Unloaded')
            ->state(function (Model $record) {
                return $record->is_unloaded ? 'Yes' : 'No';
            }),

        ];
    }

    public static function getCompletedNotificationBody(Export $export): string
    {
        $body = 'Your whtripinvoice export has completed and ' . Number::format($export->successful_rows) . ' ' . str('row')->plural($export->successful_rows) . ' exported.';

        if ($failedRowsCount = $export->getFailedRowsCount()) {
            $body .= ' ' . Number::format($failedRowsCount) . ' ' . str('row')->plural($failedRowsCount) . ' failed to export.';
        }

        return $body;
    }

    /** Part 53: exports have their own queue, before photos. */
    public function getJobQueue(): ?string
    {
        return \App\Support\Queues::for(\App\Support\Queues::EXPORTS);
    }
}
DISPATCH_FILE_END_5

# ---------------------------------------------------------------- app/Jobs/CheckPhotoWithAi.php
mkdir -p 'app/Jobs'
cat > 'app/Jobs/CheckPhotoWithAi.php' <<'DISPATCH_FILE_END_6'
<?php

namespace App\Jobs;

use App\Models\Ai\AiPhotoCheck;
use App\Support\Ai\PhotoCheck;
use Illuminate\Contracts\Queue\ShouldQueue;
use Illuminate\Foundation\Queue\Queueable;

class CheckPhotoWithAi implements ShouldQueue
{
    use Queueable;

    public function __construct(public int $checkId)
    {
        $this->onQueue(\App\Support\Queues::for(\App\Support\Queues::PHOTOS)); // Part 53: heavy, after exports and chat
    }

    public function handle(): void
    {
        if ($check = AiPhotoCheck::find($this->checkId)) {
            PhotoCheck::run($check);
        }
    }
}
DISPATCH_FILE_END_6

# ---------------------------------------------------------------- app/Jobs/MakeSignedReceipt.php
mkdir -p 'app/Jobs'
cat > 'app/Jobs/MakeSignedReceipt.php' <<'DISPATCH_FILE_END_7'
<?php

namespace App\Jobs;

use App\Models\DeliverySignature;
use App\Support\Deliveries\SignedReceipt;
use App\Support\Sms\SmsEvents;
use Illuminate\Contracts\Queue\ShouldQueue;
use Illuminate\Foundation\Queue\Queueable;
use Throwable;

/** Part 44: make the signed receipt (PDF + picture), put the picture in the delivery photos, text the receiver if damaged. */
class MakeSignedReceipt implements ShouldQueue
{
    use Queueable;

    public int $tries = 3;

    public function __construct(public int $signatureId)
    {
        $this->onQueue(\App\Support\Queues::for(\App\Support\Queues::EXPORTS)); // Part 53: the receiver waits for it
    }

    public function handle(): void
    {
        $s = DeliverySignature::with('tripinvoice')->find($this->signatureId);
        if (! $s) {
            return;
        }
        if (! $s->receipt_pdf) {
            SignedReceipt::make($s);
        }
        $box = $s->tripinvoice;
        if ($s->receipt_jpg && $box) {
            $photos = array_values((array) $box->delivery_picture);
            if (! in_array($s->receipt_jpg, $photos, true)) {
                $photos[] = $s->receipt_jpg; // the signed receipt as a picture, with the delivery photos
                $box->forceFill(['delivery_picture' => $photos])->saveQuietly();
            }
        }
        if ($s->isDamaged() && ! $s->sms_message_id) {
            try {
                SmsEvents::damaged($s->fresh());
            } catch (Throwable $e) {
                report($e);
            }
        }
    }
}
DISPATCH_FILE_END_7

# ---------------------------------------------------------------- app/Jobs/RunPhotoTasks.php
mkdir -p 'app/Jobs'
cat > 'app/Jobs/RunPhotoTasks.php' <<'DISPATCH_FILE_END_8'
<?php

namespace App\Jobs;

use App\Support\Photos\Storage\PhotoStore;
use App\Support\Photos\Storage\PhotoWork;
use Illuminate\Bus\Queueable;
use Illuminate\Contracts\Queue\ShouldBeUnique;
use Illuminate\Contracts\Queue\ShouldQueue;
use Illuminate\Foundation\Bus\Dispatchable;
use Illuminate\Queue\InteractsWithQueue;
use Illuminate\Support\Facades\Cache;

/** Settings → Photo storage: moves and copies, about 50 seconds at a time, until done. */
class RunPhotoTasks implements ShouldQueue, ShouldBeUnique
{
    use Dispatchable, InteractsWithQueue, Queueable;

    public int $timeout = 300;

    public int $uniqueFor = 120;

    public function __construct()
    {
        $this->onQueue(\App\Support\Queues::for(\App\Support\Queues::PHOTOS)); // Part 53: heavy, after exports and chat
    }

    public function handle(): void
    {
        Cache::put('photos.queue.seen', time(), 3600);
        PhotoWork::work(50);
        if (PhotoWork::active()) {
            static::dispatch()->delay(now()->addSeconds(2));
        }
        PhotoStore::forgetMemo();
    }
}
DISPATCH_FILE_END_8

# ---------------------------------------------------------------- app/Support/Dev/Health.php
mkdir -p 'app/Support/Dev'
cat > 'app/Support/Dev/Health.php' <<'DISPATCH_FILE_END_9'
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
            ['t' => 'Queue', 'v' => $jobs.' naghihintay · '.$failed.' bumagsak', 'd' => (config('queue.split') ? collect(\App\Support\Queues::waiting())->map(fn ($n, $q) => $q.': '.$n)->join(' · ') : 'iisang pila (patakbuhin ang setup-worker.sh para hiwalay)').' · '.($worker ? 'huling worker: '.(int) floor((time() - $worker) / 60).' min ang nakaraan' : 'queue:work'), 'warn' => $failed > 0 || $jobs > 50],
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
DISPATCH_FILE_END_9

# ---------------------------------------------------------------- app/Support/Queues.php
mkdir -p 'app/Support'
cat > 'app/Support/Queues.php' <<'DISPATCH_FILE_END_10'
<?php

namespace App\Support;

use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schema;

/**
 * Part 53: the queues, in the order the workers take them. A queue is only taken when the ones before it are empty,
 * so a long line of photos never makes an export or a chat message wait.
 */
class Queues
{
    public const LIVE = 'live';       // chat (Live): tiny, first

    public const EXPORTS = 'exports'; // exports, signed receipts: people are waiting for them

    public const DEFAULT = 'default'; // anything else

    public const PHOTOS = 'photos';   // photos, R2, AI checks: heavy, last

    public const ORDER = [self::LIVE, self::EXPORTS, self::DEFAULT, self::PHOTOS];

    /** The queue to use: the named one when the worker takes them all (QUEUE_SPLIT=true), else “default”. */
    public static function for(string $queue): string
    {
        return config('queue.split') ? $queue : self::DEFAULT;
    }

    /** The --queue value for queue:work. */
    public static function workerArg(): string
    {
        return implode(',', self::ORDER);
    }

    /** Waiting jobs per queue (Developer › Health). @return array<string, int> */
    public static function waiting(): array
    {
        if (! Schema::hasTable('jobs')) {
            return [];
        }
        $n = DB::table('jobs')->selectRaw('queue, count(*) n')->groupBy('queue')->pluck('n', 'queue')->map(fn ($v) => (int) $v)->all();

        return array_replace(array_fill_keys(self::ORDER, 0), $n);
    }
}
DISPATCH_FILE_END_10

# ---------------------------------------------------------------- config/queue.php
mkdir -p 'config'
cat > 'config/queue.php' <<'DISPATCH_FILE_END_11'
<?php

return [

    /*
    |--------------------------------------------------------------------------
    | Default Queue Connection Name
    |--------------------------------------------------------------------------
    |
    | Laravel's queue supports a variety of backends via a single, unified
    | API, giving you convenient access to each backend using identical
    | syntax for each. The default queue connection is defined below.
    |
    */

    'default' => env('QUEUE_CONNECTION', 'database'),

    // Part 53: separate queues (live, exports, default, photos). On only after setup-worker.sh has set the worker
    // to take them all (it writes QUEUE_SPLIT=true); until then every job stays on “default”, as before.
    'split' => (bool) env('QUEUE_SPLIT', false),

    /*
    |--------------------------------------------------------------------------
    | Queue Connections
    |--------------------------------------------------------------------------
    |
    | Here you may configure the connection options for every queue backend
    | used by your application. An example configuration is provided for
    | each backend supported by Laravel. You're also free to add more.
    |
    | Drivers: "sync", "database", "beanstalkd", "sqs", "redis", "null"
    |
    */

    'connections' => [

        'sync' => [
            'driver' => 'sync',
        ],

        'database' => [
            'driver' => 'database',
            'connection' => env('DB_QUEUE_CONNECTION'),
            'table' => env('DB_QUEUE_TABLE', 'jobs'),
            'queue' => env('DB_QUEUE', 'default'),
            'retry_after' => (int) env('DB_QUEUE_RETRY_AFTER', 90),
            'after_commit' => false,
        ],

        'beanstalkd' => [
            'driver' => 'beanstalkd',
            'host' => env('BEANSTALKD_QUEUE_HOST', 'localhost'),
            'queue' => env('BEANSTALKD_QUEUE', 'default'),
            'retry_after' => (int) env('BEANSTALKD_QUEUE_RETRY_AFTER', 90),
            'block_for' => 0,
            'after_commit' => false,
        ],

        'sqs' => [
            'driver' => 'sqs',
            'key' => env('AWS_ACCESS_KEY_ID'),
            'secret' => env('AWS_SECRET_ACCESS_KEY'),
            'prefix' => env('SQS_PREFIX', 'https://sqs.us-east-1.amazonaws.com/your-account-id'),
            'queue' => env('SQS_QUEUE', 'default'),
            'suffix' => env('SQS_SUFFIX'),
            'region' => env('AWS_DEFAULT_REGION', 'us-east-1'),
            'after_commit' => false,
        ],

        'redis' => [
            'driver' => 'redis',
            'connection' => env('REDIS_QUEUE_CONNECTION', 'default'),
            'queue' => env('REDIS_QUEUE', 'default'),
            'retry_after' => (int) env('REDIS_QUEUE_RETRY_AFTER', 90),
            'block_for' => null,
            'after_commit' => false,
        ],

    ],

    /*
    |--------------------------------------------------------------------------
    | Job Batching
    |--------------------------------------------------------------------------
    |
    | The following options configure the database and table that store job
    | batching information. These options can be updated to any database
    | connection and table which has been defined by your application.
    |
    */

    'batching' => [
        'database' => env('DB_CONNECTION', 'sqlite'),
        'table' => 'job_batches',
    ],

    /*
    |--------------------------------------------------------------------------
    | Failed Queue Jobs
    |--------------------------------------------------------------------------
    |
    | These options configure the behavior of failed queue job logging so you
    | can control how and where failed jobs are stored. Laravel ships with
    | support for storing failed jobs in a simple file or in a database.
    |
    | Supported drivers: "database-uuids", "dynamodb", "file", "null"
    |
    */

    'failed' => [
        'driver' => env('QUEUE_FAILED_DRIVER', 'database-uuids'),
        'database' => env('DB_CONNECTION', 'sqlite'),
        'table' => 'failed_jobs',
    ],

];
DISPATCH_FILE_END_11

# ---------------------------------------------------------------- setup-worker.sh
cat > 'setup-worker.sh' <<'DISPATCH_FILE_END_12'
#!/usr/bin/env bash
# Part 40 · Settings → Photo storage: a background worker with Supervisor.
# Run once on the server as root, in the wmsv2 folder:   sudo bash setup-worker.sh
# Safe to run again: it only fixes what is missing. Nothing in the app files is changed
# (only QUEUE_CONNECTION in .env when it is not "database", with a backup first).
set -euo pipefail

APP_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
NAME="${NAME:-wmsv2-worker}"
CONF="/etc/supervisor/conf.d/${NAME}.conf"
ok()   { printf '\033[32m✓\033[0m %s\n' "$*"; }
info() { printf '  %s\n' "$*"; }
fail() { printf '\033[31m✗\033[0m %s\n' "$*"; exit 1; }

[ "$(id -u)" -eq 0 ] || fail "Run it as root: sudo bash setup-worker.sh"
[ -f "$APP_DIR/artisan" ] || fail "artisan not found in $APP_DIR (run it from the wmsv2 folder)"

# 1 · The user that owns the site (Plesk system user), never root
RUN_AS="$(stat -c '%U' "$APP_DIR")"
[ "$RUN_AS" != "root" ] || RUN_AS="$(stat -c '%U' "$APP_DIR/storage")"
ok "Site user: $RUN_AS"

# 2 · PHP: PHP=/path/to/php to choose; else the newest Plesk PHP; else php
PHP_BIN="${PHP:-}"
if [ -z "$PHP_BIN" ] && [ -d /opt/plesk/php ]; then
  for v in $(ls -1 /opt/plesk/php | sort -rV); do
    if [ -x "/opt/plesk/php/$v/bin/php" ]; then PHP_BIN="/opt/plesk/php/$v/bin/php"; break; fi
  done
fi
PHP_BIN="${PHP_BIN:-$(command -v php || true)}"
[ -n "$PHP_BIN" ] && [ -x "$PHP_BIN" ] || fail "PHP not found. Run: PHP=/opt/plesk/php/8.3/bin/php bash setup-worker.sh"
"$PHP_BIN" -r 'exit(version_compare(PHP_VERSION, "8.2", "<") ? 1 : 0);' || fail "$PHP_BIN is older than 8.2. Run: PHP=/opt/plesk/php/8.3/bin/php bash setup-worker.sh"
ok "PHP: $PHP_BIN ($("$PHP_BIN" -r 'echo PHP_VERSION;'))"

# 3 · The queue uses the database
ENV_FILE="$APP_DIR/.env"
if grep -qE '^QUEUE_CONNECTION=database\s*$' "$ENV_FILE"; then
  ok "QUEUE_CONNECTION=database"
else
  cp "$ENV_FILE" "$ENV_FILE.before-worker-$(date +%Y%m%d%H%M%S)"
  if grep -qE '^QUEUE_CONNECTION=' "$ENV_FILE"; then
    sed -i 's/^QUEUE_CONNECTION=.*/QUEUE_CONNECTION=database/' "$ENV_FILE"
  else
    printf '\nQUEUE_CONNECTION=database\n' >> "$ENV_FILE"
  fi
  sudo -u "$RUN_AS" "$PHP_BIN" "$APP_DIR/artisan" config:cache >/dev/null 2>&1 || true
  ok "QUEUE_CONNECTION set to database (old .env kept as a backup)"
fi

# 4 · Supervisor
if ! command -v supervisorctl >/dev/null 2>&1; then
  info "Installing Supervisor…"
  if command -v apt-get >/dev/null 2>&1; then
    DEBIAN_FRONTEND=noninteractive apt-get update -qq && DEBIAN_FRONTEND=noninteractive apt-get install -y -qq supervisor
  elif command -v dnf >/dev/null 2>&1; then
    dnf install -y -q supervisor
  elif command -v yum >/dev/null 2>&1; then
    yum install -y -q supervisor
  else
    fail "Could not install Supervisor (no apt-get, dnf or yum). Install it, then run this again."
  fi
fi
for svc in supervisor supervisord; do
  systemctl enable --now "$svc" >/dev/null 2>&1 && break || true
done
ok "Supervisor installed and on"

# RHEL keeps the programs in /etc/supervisord.d
if [ ! -d /etc/supervisor/conf.d ] && [ -d /etc/supervisord.d ]; then CONF="/etc/supervisord.d/${NAME}.ini"; fi
mkdir -p "$(dirname "$CONF")"

# 5 · The worker
NEW_CONF="[program:${NAME}]
command=${PHP_BIN} ${APP_DIR}/artisan queue:work --queue=live,exports,default,photos --sleep=3 --tries=3 --timeout=600 --max-time=3600
directory=${APP_DIR}
user=${RUN_AS}
numprocs=2
process_name=%(program_name)s_%(process_num)02d
autostart=true
autorestart=true
stopasgroup=true
killasgroup=true
stopwaitsecs=620
redirect_stderr=true
stdout_logfile=${APP_DIR}/storage/logs/worker.log
stdout_logfile_maxbytes=5MB
stdout_logfile_backups=2
"
if [ -f "$CONF" ] && [ "$(cat "$CONF")" = "$(printf '%s' "$NEW_CONF")" ]; then
  ok "Worker config already set ($CONF)"
else
  printf '%s' "$NEW_CONF" > "$CONF"
  ok "Worker config written ($CONF)"
fi
touch "$APP_DIR/storage/logs/worker.log" && chown "$RUN_AS" "$APP_DIR/storage/logs/worker.log" || true

# Part 53: the worker now takes the queues in order (live, exports, default, photos): turn the separate queues on
ENV_OWNER="$(stat -c '%U:%G' "$APP_DIR/.env")"
if grep -q '^QUEUE_SPLIT=' "$APP_DIR/.env"; then
  sed -i 's/^QUEUE_SPLIT=.*/QUEUE_SPLIT=true/' "$APP_DIR/.env"
else
  printf '\nQUEUE_SPLIT=true\n' >> "$APP_DIR/.env"
fi
chown "$ENV_OWNER" "$APP_DIR/.env"
if [ -f "$APP_DIR/bootstrap/cache/config.php" ]; then sudo -u "$RUN_AS" "$PHP_BIN" "$APP_DIR/artisan" config:cache >/dev/null 2>&1 || true; fi
ok "Separate queues on (QUEUE_SPLIT=true): chat and exports first, photos last"

supervisorctl reread >/dev/null
supervisorctl update >/dev/null
sudo -u "$RUN_AS" "$PHP_BIN" "$APP_DIR/artisan" queue:restart >/dev/null 2>&1 || true
# Supervisor counts a worker as RUNNING after a few seconds: wait up to 20 s
for _ in $(seq 1 10); do
  sleep 2
  supervisorctl status "${NAME}:*" 2>/dev/null | grep -q STARTING || break
done
supervisorctl status "${NAME}:*" || true

if supervisorctl status "${NAME}:*" 2>/dev/null | grep -q RUNNING; then
  ok "Done. The worker starts by itself after a reboot."
  info "After each Part script:  php artisan queue:restart"
  info "Log: ${APP_DIR}/storage/logs/worker.log"
else
  fail "The worker is not RUNNING. See: tail -50 ${APP_DIR}/storage/logs/worker.log"
fi
DISPATCH_FILE_END_12

# ---------------------------------------------------------------- tests/Feature/QueuesPart53Test.php
mkdir -p 'tests/Feature'
cat > 'tests/Feature/QueuesPart53Test.php' <<'DISPATCH_FILE_END_13'
<?php

use App\Events\ChatMessageSent;
use App\Filament\Exports\InvoiceExporter;
use App\Jobs\CheckPhotoWithAi;
use App\Jobs\MakeSignedReceipt;
use App\Jobs\RunPhotoTasks;
use App\Support\Queues;
use Filament\Actions\Exports\Models\Export;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Illuminate\Support\Facades\DB;

uses(RefreshDatabase::class);

it('keeps every job on “default” until the worker takes the separate queues (QUEUE_SPLIT)', function () {
    config(['queue.split' => false]);
    expect((new RunPhotoTasks)->queue)->toBe('default')
        ->and((new CheckPhotoWithAi(1))->queue)->toBe('default')
        ->and((new MakeSignedReceipt(1))->queue)->toBe('default')
        ->and((new ChatMessageSent(1, 1))->broadcastQueue())->toBe('default');
});

it('puts chat first, exports next and photos last when the queues are separate', function () {
    config(['queue.split' => true]);
    $exporter = new InvoiceExporter(new Export, [], []);
    expect((new RunPhotoTasks)->queue)->toBe('photos')
        ->and((new CheckPhotoWithAi(1))->queue)->toBe('photos')
        ->and((new MakeSignedReceipt(1))->queue)->toBe('exports')
        ->and((new ChatMessageSent(1, 1))->broadcastQueue())->toBe('live')
        ->and($exporter->getJobQueue())->toBe('exports')
        ->and(Queues::workerArg())->toBe('live,exports,default,photos');

    DB::table('jobs')->insert([['queue' => 'photos', 'payload' => '{}', 'attempts' => 0, 'available_at' => time(), 'created_at' => time()], ['queue' => 'photos', 'payload' => '{}', 'attempts' => 0, 'available_at' => time(), 'created_at' => time()]]);
    expect(Queues::waiting())->toBe(['live' => 0, 'exports' => 0, 'default' => 0, 'photos' => 2]);
});

it('has the worker take the queues in that order', function () {
    expect(file_get_contents(base_path('setup-worker.sh')))->toContain('queue:work --queue=live,exports,default,photos')->toContain('QUEUE_SPLIT=true');
});
DISPATCH_FILE_END_13

echo "▶ Rebuilding the design"
npm run build

echo "▶ Clearing caches"
php artisan optimize:clear
php artisan queue:restart >/dev/null 2>&1 || true   # the worker picks up the new code

echo "▶ Running the tests"
php artisan test --filter=QueuesPart53 || echo "Some tests failed — send the red text for help."

echo
echo "✓ Done. Backup: $BACKUP"
echo "  On the server after deploying:  php artisan optimize:clear && php artisan queue:restart"
echo "  Start the app with:  PHP_CLI_SERVER_WORKERS=4 php artisan serve   (or open https://dispatchsystem.test in Herd)"
