<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

/**
 * Part 48 (boards 88 and 89).
 * count_flags: what a count found that the office must fix (delivered but here, loaded but here,
 * on a transfer but here, unknown, missing, for another hub), with who fixed it and how.
 * hub_counts: a partner hub counts the boxes it holds (Off, Optional or Scheduled per hub).
 */
return new class extends Migration
{
    public function up(): void
    {
        Schema::create('count_flags', function (Blueprint $t) {
            $t->id();
            $t->string('count_type', 10); // section | hub | nowhere
            $t->unsignedBigInteger('count_id')->nullable();
            $t->foreignId('warehouse_id')->nullable()->index();
            $t->foreignId('logistichub_id')->nullable()->index();
            $t->foreignId('invoice_id')->nullable()->index();
            $t->string('code', 64);
            $t->string('kind', 20); // delivered | trip | transfer | unknown | missing | truck | wrong
            $t->string('detail', 300)->nullable();
            $t->foreignId('user_id')->nullable();
            $t->string('resolution', 200)->nullable();
            $t->foreignId('resolved_by')->nullable();
            $t->timestamp('resolved_at')->nullable();
            $t->timestamps();
            $t->index(['count_type', 'count_id']);
        });

        Schema::create('hub_counts', function (Blueprint $t) {
            $t->id();
            $t->foreignId('logistichub_id')->index();
            $t->foreignId('user_id')->nullable();
            $t->string('kind', 12); // scheduled | optional | cutover
            $t->unsignedSmallInteger('min_days')->nullable(); // only boxes at the hub this many days or more
            $t->json('only_ids')->nullable(); // spot check: the boxes picked
            $t->unsignedInteger('expected')->nullable();
            $t->unsignedInteger('found')->nullable();
            $t->unsignedInteger('missing')->nullable();
            $t->unsignedInteger('flagged')->nullable();
            $t->timestamp('finished_at')->nullable();
            $t->timestamps();
        });

        Schema::create('hub_count_scans', function (Blueprint $t) {
            $t->id();
            $t->foreignId('hub_count_id');
            $t->foreignId('invoice_id');
            $t->foreignId('user_id')->nullable();
            $t->timestamp('created_at')->nullable();
            $t->unique(['hub_count_id', 'invoice_id']);
        });

        Schema::table('logistichubs', function (Blueprint $t) {
            $t->string('count_mode', 10)->default('off'); // off | optional | scheduled
            $t->string('count_every', 8)->default('week'); // week | 2weeks | month
            $t->unsignedTinyInteger('count_day')->default(1); // 1 = Monday … 7 = Sunday
            $t->unsignedSmallInteger('count_days')->nullable()->default(7); // null = every box
            $t->unsignedTinyInteger('count_grace')->default(2);
            $t->boolean('count_spot')->default(false);
        });
    }

    public function down(): void
    {
        Schema::table('logistichubs', function (Blueprint $t) {
            $t->dropColumn(['count_mode', 'count_every', 'count_day', 'count_days', 'count_grace', 'count_spot']);
        });
        Schema::dropIfExists('hub_count_scans');
        Schema::dropIfExists('hub_counts');
        Schema::dropIfExists('count_flags');
    }
};
