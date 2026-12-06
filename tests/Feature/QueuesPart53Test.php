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
