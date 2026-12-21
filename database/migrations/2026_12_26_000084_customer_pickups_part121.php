<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

/**
 * Part 121 (boards 151–151d): the customer picks up the box at a warehouse or a partner hub (no trip).
 * customer_pickups: one row per box marked "For pickup" (waiting → released, or cancelled by Unmark).
 * customer_pickup_releases: one hand-over in the Scan app (who took the boxes, ID, photos, signature).
 */
return new class extends Migration
{
    public function up(): void
    {
        if (! Schema::hasTable('customer_pickup_releases')) {
            Schema::create('customer_pickup_releases', function (Blueprint $t) {
                $t->id();
                $t->string('place_type', 12);            // warehouse | hub
                $t->unsignedBigInteger('place_id');
                $t->string('picked_by', 120);            // who took the boxes
                $t->string('relationship', 30);          // Receiver | Family | Other
                $t->string('id_type', 60);
                $t->string('id_last4', 4);               // only the last 4 of the ID number
                $t->string('id_photo')->nullable();      // private disk
                $t->string('person_photo')->nullable();  // private disk
                $t->string('signature')->nullable();     // private disk (PNG)
                $t->unsignedInteger('boxes')->default(0);
                $t->unsignedBigInteger('user_id')->nullable(); // staff who released
                $t->timestamp('released_at')->nullable();
                $t->timestamps();
                $t->index(['place_type', 'place_id', 'released_at']);
            });
        }
        if (! Schema::hasTable('customer_pickups')) {
            Schema::create('customer_pickups', function (Blueprint $t) {
                $t->id();
                $t->unsignedBigInteger('invoice_id')->index();
                $t->string('invoice', 40)->nullable();
                $t->string('place_type', 12);
                $t->unsignedBigInteger('place_id');
                $t->string('state', 12)->default('waiting'); // waiting | released | cancelled
                $t->string('note', 255)->nullable();
                $t->unsignedBigInteger('marked_by')->nullable();
                $t->timestamp('marked_at')->nullable();
                $t->unsignedBigInteger('release_id')->nullable()->index();
                $t->string('condition', 12)->nullable();     // good | damaged
                $t->unsignedBigInteger('released_by')->nullable();
                $t->timestamp('released_at')->nullable();
                $t->unsignedBigInteger('cancelled_by')->nullable();
                $t->timestamp('cancelled_at')->nullable();
                $t->timestamps();
                $t->index(['state', 'place_type', 'place_id']);
            });
        }
    }

    public function down(): void
    {
        Schema::dropIfExists('customer_pickups');
        Schema::dropIfExists('customer_pickup_releases');
    }
};
