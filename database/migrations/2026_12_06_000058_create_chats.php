<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

/** Part 51 (boards 94, 95): chats tied to the work (a stop, a trip, a box, a hub). Adds only. */
return new class extends Migration
{
    public function up(): void
    {
        if (! Schema::hasTable('chat_threads')) {
            Schema::create('chat_threads', function (Blueprint $table) {
                $table->id();
                $table->string('kind', 16);            // stop · trip · box · hub
                $table->unsignedBigInteger('ref_id');  // tripinvoice · deliverylog · invoice · logistichub
                $table->foreignId('deliverylog_id')->nullable()->index();
                $table->foreignId('logistichub_id')->nullable()->index();
                $table->foreignId('warehouse_id')->nullable()->index();
                $table->foreignId('invoice_id')->nullable()->index();
                $table->string('title', 160);
                $table->string('context', 200)->nullable();
                $table->timestamp('last_message_at')->nullable()->index();
                $table->timestamps();
                $table->unique(['kind', 'ref_id']);
            });
        }
        if (! Schema::hasTable('chat_messages')) {
            Schema::create('chat_messages', function (Blueprint $table) {
                $table->id();
                $table->foreignId('chat_thread_id')->index();
                $table->foreignId('user_id')->nullable();
                $table->text('body')->nullable();
                $table->json('photos')->nullable();    // paths on the photo disk (R2 when it is set up)
                $table->timestamps();
            });
        }
        if (! Schema::hasTable('chat_reads')) {
            Schema::create('chat_reads', function (Blueprint $table) {
                $table->foreignId('chat_thread_id');
                $table->foreignId('user_id');
                $table->unsignedBigInteger('last_message_id')->default(0);
                $table->timestamp('read_at')->nullable();
                $table->primary(['chat_thread_id', 'user_id']);
            });
        }
    }

    public function down(): void
    {
        Schema::dropIfExists('chat_reads');
        Schema::dropIfExists('chat_messages');
        Schema::dropIfExists('chat_threads');
    }
};
