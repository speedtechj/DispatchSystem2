<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

/** Part 75 (board 112): automatic damage email to the consolidator, per box, and the count of every email sent. */
return new class extends Migration
{
    public function up(): void
    {
        if (! Schema::hasTable('damage_email_settings')) {
            Schema::create('damage_email_settings', function (Blueprint $table) {
                $table->id();
                $table->unsignedBigInteger('consolidator_id')->unique();
                $table->string('email_to')->nullable();
                $table->boolean('auto')->default(false);
                $table->string('mode', 10)->default('auto'); // auto: by itself after the wait · check: the office sends
                $table->string('writer', 10)->default('template'); // template · ai
                $table->timestamps();
            });
        }
        if (! Schema::hasTable('damage_email_templates')) {
            Schema::create('damage_email_templates', function (Blueprint $table) {
                $table->id();
                $table->unsignedBigInteger('consolidator_id')->nullable()->index(); // null = default for all
                $table->string('subject');
                $table->text('body');
                $table->timestamps();
            });
        }
        if (! Schema::hasTable('damage_emails')) {
            Schema::create('damage_emails', function (Blueprint $table) {
                $table->id();
                $table->unsignedBigInteger('invoiceissue_id')->index();
                $table->unsignedBigInteger('invoice_id')->nullable()->index();
                $table->string('invoice', 40)->nullable();
                $table->unsignedBigInteger('consolidator_id')->nullable()->index();
                $table->string('kind', 10)->default('first'); // first · more (photos after it was sent)
                $table->string('state', 12)->index(); // hold · check · sent · failed · cancelled · off
                $table->string('to')->nullable();
                $table->string('cc')->nullable();
                $table->timestamp('send_after')->nullable()->index();
                $table->timestamp('sent_at')->nullable();
                $table->string('writer', 10)->nullable();
                $table->string('subject')->nullable();
                $table->unsignedSmallInteger('photos')->default(0);
                $table->unsignedSmallInteger('photos_sent')->default(0);
                $table->string('error', 300)->nullable();
                $table->unsignedBigInteger('user_id')->nullable(); // who sent it now, cancelled or reviewed it
                $table->timestamps();
            });
        }
        if (! Schema::hasTable('email_logs')) {
            Schema::create('email_logs', function (Blueprint $table) {
                $table->id();
                $table->string('kind', 12)->index(); // damage · issue · ai · test · reset · other
                $table->string('to')->nullable();
                $table->string('subject')->nullable();
                $table->unsignedBigInteger('consolidator_id')->nullable()->index();
                $table->string('invoice', 40)->nullable()->index();
                $table->boolean('ok')->default(true)->index();
                $table->unsignedSmallInteger('photos')->default(0);
                $table->string('error', 300)->nullable();
                $table->timestamp('created_at')->nullable()->index();
            });
        }
    }

    public function down(): void
    {
        Schema::dropIfExists('email_logs');
        Schema::dropIfExists('damage_emails');
        Schema::dropIfExists('damage_email_templates');
        Schema::dropIfExists('damage_email_settings');
    }
};
