<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

/**
 * Part 86 (board 122): the office lets a driver use gallery photos for a while (the app logged out,
 * no signal), and a delivery saved later keeps the time it was saved, so Undo still works.
 */
return new class extends Migration
{
    public function up(): void
    {
        if (! Schema::hasTable('gallery_allows')) {
            Schema::create('gallery_allows', function (Blueprint $t) {
                $t->id();
                $t->unsignedBigInteger('deliverylog_id')->index();
                $t->json('boxes')->nullable(); // tripinvoice ids; null = every box of the trip
                $t->dateTime('until');
                $t->string('reason', 160);
                $t->unsignedBigInteger('allowed_by')->nullable();
                $t->dateTime('ended_at')->nullable();
                $t->unsignedBigInteger('ended_by')->nullable();
                $t->timestamps();
            });
        }
        if (! Schema::hasColumn('tripinvoices', 'delivered_saved_at')) {
            Schema::table('tripinvoices', fn (Blueprint $t) => $t->dateTime('delivered_saved_at')->nullable());
        }
    }

    public function down(): void
    {
        Schema::dropIfExists('gallery_allows');
        if (Schema::hasColumn('tripinvoices', 'delivered_saved_at')) {
            Schema::table('tripinvoices', fn (Blueprint $t) => $t->dropColumn('delivered_saved_at'));
        }
    }
};
