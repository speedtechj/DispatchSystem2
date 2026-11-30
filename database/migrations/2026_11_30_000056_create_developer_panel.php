<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

/** Part 49 (boards 90 v2, 91, 92): the Developer panel. Adds only; nothing old is changed or removed. */
return new class extends Migration
{
    public function up(): void
    {
        if (! Schema::hasColumn('users', 'is_developer')) {
            Schema::table('users', function (Blueprint $table) {
                // given only with `php artisan dev:grant`, never from Admin › Users
                $table->boolean('is_developer')->default(false);
            });
        }
        if (! Schema::hasTable('dev_events')) {
            // the history of the Developer panel: system off/on, database refreshes, tools used
            Schema::create('dev_events', function (Blueprint $table) {
                $table->id();
                $table->string('kind', 32)->index();
                $table->string('status', 24)->default('done');
                $table->json('data')->nullable();
                $table->foreignId('user_id')->nullable();
                $table->timestamps();
            });
        }
    }

    public function down(): void
    {
        Schema::dropIfExists('dev_events');
        if (Schema::hasColumn('users', 'is_developer')) {
            Schema::table('users', fn (Blueprint $table) => $table->dropColumn('is_developer'));
        }
    }
};
