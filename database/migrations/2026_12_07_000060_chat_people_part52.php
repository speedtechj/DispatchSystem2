<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

/** Part 52 (board 96): chat with people (one person or a group) and reactions. Adds only. */
return new class extends Migration
{
    public function up(): void
    {
        if (! Schema::hasTable('chat_members')) {
            Schema::create('chat_members', function (Blueprint $table) {
                $table->foreignId('chat_thread_id');
                $table->foreignId('user_id')->index();
                $table->timestamp('created_at')->nullable();
                $table->primary(['chat_thread_id', 'user_id']);
            });
        }
        if (! Schema::hasTable('chat_reactions')) {
            Schema::create('chat_reactions', function (Blueprint $table) {
                $table->foreignId('chat_message_id');
                $table->foreignId('user_id');
                $table->string('emoji', 16);
                $table->timestamp('created_at')->nullable();
                $table->primary(['chat_message_id', 'user_id']);
            });
        }
    }

    public function down(): void
    {
        Schema::dropIfExists('chat_reactions');
        Schema::dropIfExists('chat_members');
    }
};
