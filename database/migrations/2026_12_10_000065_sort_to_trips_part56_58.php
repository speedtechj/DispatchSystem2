<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

/**
 * Parts 56–58 (boards 98, 99): every scan of Scan app › Sort to trips (which trip it went on, or why not),
 * for Undo, the office's live view and the end-of-sort summary.
 */
return new class extends Migration
{
    public function up(): void
    {
        if (! Schema::hasTable('sort_scans')) {
            Schema::create('sort_scans', function (Blueprint $t) {
                $t->id();
                $t->unsignedBigInteger('user_id')->index();
                $t->unsignedBigInteger('warehouse_id')->nullable()->index();
                $t->unsignedBigInteger('logistichub_id')->nullable()->index();
                $t->unsignedBigInteger('invoice_id')->nullable()->index();
                $t->string('code', 60);
                $t->unsignedBigInteger('deliverylog_id')->nullable()->index();
                $t->unsignedBigInteger('route_id')->nullable();
                $t->string('result', 20);
                $t->string('province', 120)->nullable();
                $t->string('city', 120)->nullable();
                $t->timestamp('undone_at')->nullable();
                $t->timestamps();
            });
        }
    }

    public function down(): void
    {
        Schema::dropIfExists('sort_scans');
    }
};
