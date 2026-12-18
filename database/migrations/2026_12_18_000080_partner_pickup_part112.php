<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

/** Part 112 (board 144): a partner hub whose own truck takes the boxes at our warehouse; the handover record. */
return new class extends Migration
{
    public function up(): void
    {
        if (Schema::hasTable('logistichubs') && ! Schema::hasColumn('logistichubs', 'partner_pickup')) {
            Schema::table('logistichubs', fn (Blueprint $t) => $t->boolean('partner_pickup')->nullable());
        }
        if (! Schema::hasTable('partner_pickups')) {
            Schema::create('partner_pickups', function (Blueprint $t) {
                $t->id();
                $t->unsignedBigInteger('deliverylog_id')->unique();
                $t->unsignedBigInteger('logistichub_id')->index();
                $t->string('plate', 40)->nullable();
                $t->string('driver', 120)->nullable();
                $t->unsignedInteger('boxes')->default(0);
                $t->json('photos')->nullable();
                $t->string('signature', 255)->nullable();
                $t->unsignedBigInteger('user_id')->nullable();
                $t->timestamp('picked_at')->nullable();
                $t->timestamps();
            });
        }
    }

    public function down(): void
    {
        Schema::dropIfExists('partner_pickups');
        if (Schema::hasColumn('logistichubs', 'partner_pickup')) {
            Schema::table('logistichubs', fn (Blueprint $t) => $t->dropColumn('partner_pickup'));
        }
    }
};
