<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

/** Part 54 (board 97): announcements, channels, and the call note in a chat. Adds only. */
return new class extends Migration
{
    public function up(): void
    {
        if (Schema::hasTable('chat_messages') && ! Schema::hasColumn('chat_messages', 'kind')) {
            Schema::table('chat_messages', fn (Blueprint $t) => $t->string('kind', 16)->nullable()->after('photos'));
        }
        if (Schema::hasTable('chat_threads') && ! Schema::hasColumn('chat_threads', 'created_by')) {
            Schema::table('chat_threads', function (Blueprint $t) {
                $t->foreignId('created_by')->nullable()->after('context');
                $t->string('post_mode', 8)->nullable()->after('created_by');
            });
        }
        if (! Schema::hasTable('announcements')) {
            Schema::create('announcements', function (Blueprint $t) {
                $t->id();
                $t->foreignId('user_id')->index();
                $t->foreignId('logistichub_id')->nullable()->index();
                $t->text('body');
                $t->json('audience');
                $t->boolean('need_ack')->default(true);
                $t->timestamp('pinned_until')->nullable();
                $t->unsignedInteger('total')->default(0);
                $t->timestamps();
            });
        }
        if (! Schema::hasTable('announcement_reads')) {
            Schema::create('announcement_reads', function (Blueprint $t) {
                $t->foreignId('announcement_id');
                $t->foreignId('user_id')->index();
                $t->timestamp('read_at')->nullable();
                $t->timestamp('acked_at')->nullable();
                $t->primary(['announcement_id', 'user_id']);
            });
        }
    }

    public function down(): void
    {
        Schema::dropIfExists('announcement_reads');
        Schema::dropIfExists('announcements');
    }
};
