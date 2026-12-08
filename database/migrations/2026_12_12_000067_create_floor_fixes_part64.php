<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

/**
 * Part 64: Inventory › Why on floor. What the office decided about a box the system says is on the floor:
 * it is here, it is not here (out of inventory, delivered, left on its trip, missing), or its warehouse.
 * Kept through a Database refresh and done again after it, so the cleanup is not lost. Nothing is deleted.
 */
return new class extends Migration
{
    public function up(): void
    {
        if (! Schema::hasTable('floor_fixes')) {
            Schema::create('floor_fixes', function (Blueprint $t) {
                $t->id();
                $t->foreignId('invoice_id')->index();
                $t->string('code', 40)->nullable();
                $t->string('action', 20);       // here, out, delivered, left_on_trip, missing, warehouse
                $t->string('grp', 10)->nullable(); // the reason group it was in
                $t->string('detail', 255)->nullable();
                $t->unsignedBigInteger('ref_id')->nullable(); // trip, warehouse or box issue
                $t->date('on_date')->nullable(); // delivered on
                $t->foreignId('user_id')->nullable();
                $t->timestamp('created_at')->nullable();
                $t->timestamp('undone_at')->nullable();
                $t->foreignId('undone_by')->nullable();
                $t->index(['action', 'undone_at']);
            });
        }
    }

    public function down(): void
    {
        Schema::dropIfExists('floor_fixes');
    }
};
