<?php

namespace App\Console\Commands;

use App\Support\Chat\Chats;
use Illuminate\Console\Command;

/** Part 51: delete chat messages and their photos after the days set in Settings › Chat (90 by default). */
class ChatPrune extends Command
{
    protected $signature = 'chat:prune';

    protected $description = 'Delete chat messages and photos older than the days kept';

    public function handle(): int
    {
        $this->info('Deleted: '.(Chats::ready() ? Chats::prune() : 0));

        return self::SUCCESS;
    }
}
