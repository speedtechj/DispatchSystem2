<?php

use App\Models\Chat\ChatThread;
use App\Models\User;
use App\Support\Chat\Chats;
use Illuminate\Support\Facades\Broadcast;

// Part 51: the channels of the Live updates. A page may listen only where its user may look.
Broadcast::channel('chat.{id}', fn (User $user, int $id) => ($t = ChatThread::find($id)) && Chats::canSee($user, $t));
