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
