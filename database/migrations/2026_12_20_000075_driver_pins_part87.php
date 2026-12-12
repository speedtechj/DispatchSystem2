<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

/** Part 87 (board 123): drivers may sign in with a 6-digit PIN (hashed, like a password). */
return new class extends Migration
{
    public function up(): void
    {
        if (! Schema::hasTable('driver_pins')) {
            Schema::create('driver_pins', function (Blueprint $t) {
                $t->id();
                $t->unsignedBigInteger('user_id')->unique();
                $t->string('pin_hash')->nullable();
                $t->dateTime('set_at')->nullable();
                $t->unsignedSmallInteger('failed')->default(0);
                $t->dateTime('locked_until')->nullable();
                $t->dateTime('last_at')->nullable();
                $t->string('last_device', 80)->nullable();
                $t->string('code_hash')->nullable(); // one-time code from the office (PIN only)
                $t->dateTime('code_until')->nullable();
                $t->timestamps();
            });
        }
        if (! Schema::hasTable('driver_pin_events')) {
            Schema::create('driver_pin_events', function (Blueprint $t) {
                $t->id();
                $t->unsignedBigInteger('user_id')->index();
                $t->string('kind', 20); // set, sign_in, wrong, locked, reset, unlock, code, sign_out
                $t->unsignedBigInteger('by_id')->nullable();
                $t->string('device', 80)->nullable();
                $t->dateTime('created_at')->nullable();
            });
        }
    }

    public function down(): void
    {
        Schema::dropIfExists('driver_pin_events');
        Schema::dropIfExists('driver_pins');
    }
};
