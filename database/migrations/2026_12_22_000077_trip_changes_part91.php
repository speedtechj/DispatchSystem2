<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

/** Part 91 (board 126): who changed where a trip goes (Direct ↔ partner hub), when, and why. */
return new class extends Migration
{
    public function up(): void
    {
        if (! Schema::hasTable('trip_changes')) {
            Schema::create('trip_changes', function (Blueprint $t) {
                $t->id();
                $t->unsignedBigInteger('deliverylog_id')->index();
                $t->string('field', 30);
                $t->string('from', 120)->nullable();
                $t->string('to', 120)->nullable();
                $t->string('why', 200);
                $t->unsignedInteger('boxes')->default(0);
                $t->unsignedBigInteger('user_id')->nullable();
                $t->dateTime('created_at')->nullable();
            });
        }
    }

    public function down(): void
    {
        Schema::dropIfExists('trip_changes');
    }
};
