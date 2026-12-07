<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

/**
 * Parts 59–61.
 * box_events: Box history, every scan and office step of a box (kept 1 year, never edited).
 * box_label_checks: "Box says different" at unload, for the office to fix.
 * photo_settings.required: a photo is needed for every box at these scan steps.
 */
return new class extends Migration
{
    public function up(): void
    {
        if (! Schema::hasTable('box_events')) {
            Schema::create('box_events', function (Blueprint $t) {
                $t->id();
                $t->foreignId('invoice_id')->nullable();
                $t->string('code', 40)->nullable();
                $t->string('step', 24);
                $t->string('result', 8)->default('ok'); // ok, warn, bad, info
                $t->string('title', 160);
                $t->string('detail', 255)->nullable();
                $t->foreignId('user_id')->nullable();
                $t->foreignId('warehouse_id')->nullable();
                $t->foreignId('logistichub_id')->nullable();
                $t->string('ref_type', 24)->nullable();
                $t->unsignedBigInteger('ref_id')->nullable();
                $t->string('device', 60)->nullable();
                $t->json('meta')->nullable();
                $t->timestamp('created_at')->nullable();
                $t->index(['invoice_id', 'id']);
                $t->index('code');
                $t->index('created_at');
            });
        }
        if (! Schema::hasTable('box_label_checks')) {
            Schema::create('box_label_checks', function (Blueprint $t) {
                $t->id();
                $t->foreignId('invoice_id')->index();
                $t->string('invoice', 40)->nullable();
                $t->string('set_key', 40)->nullable();
                $t->foreignId('warehouse_id')->nullable()->index();
                $t->foreignId('container_id')->nullable();
                $t->string('kind', 8); // name, place, both
                $t->string('system_name', 160)->nullable();
                $t->string('system_city', 120)->nullable();
                $t->string('system_province', 120)->nullable();
                $t->string('box_name', 160)->nullable();
                $t->string('box_city', 120)->nullable();
                $t->string('box_province', 120)->nullable();
                $t->unsignedSmallInteger('boxes')->default(1);
                $t->foreignId('user_id')->nullable();
                $t->string('status', 8)->default('open'); // open, fixed, kept
                $t->foreignId('done_by')->nullable();
                $t->timestamp('done_at')->nullable();
                $t->timestamps();
                $t->index(['status', 'warehouse_id']);
            });
        }
        if (Schema::hasTable('photo_settings') && ! Schema::hasColumn('photo_settings', 'required')) {
            Schema::table('photo_settings', fn (Blueprint $t) => $t->json('required')->nullable());
        }
    }

    public function down(): void
    {
        if (Schema::hasColumn('photo_settings', 'required')) {
            Schema::table('photo_settings', fn (Blueprint $t) => $t->dropColumn('required'));
        }
        Schema::dropIfExists('box_label_checks');
        Schema::dropIfExists('box_events');
    }
};
