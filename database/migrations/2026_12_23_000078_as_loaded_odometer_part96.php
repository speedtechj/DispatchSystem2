<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

/**
 * Part 96 (boards 128 + 128b): the Driver app follows the order the truck was really loaded (unless the
 * office picks Planned), and the odometer when the trip starts and ends.
 */
return new class extends Migration
{
    public function up(): void
    {
        if (Schema::hasTable('trip_routes') && ! Schema::hasColumn('trip_routes', 'follow')) {
            Schema::table('trip_routes', function (Blueprint $t) {
                $t->string('follow', 10)->nullable(); // null = automatic (as loaded once loading is done), planned = the office's choice
            });
        }
        if (! Schema::hasColumn('deliverylogs', 'odo_start')) {
            Schema::table('deliverylogs', function (Blueprint $t) {
                $t->unsignedInteger('odo_start')->nullable();
                $t->dateTime('odo_start_at')->nullable();
                $t->string('odo_start_photo')->nullable();
                $t->unsignedInteger('odo_end')->nullable();
                $t->dateTime('odo_end_at')->nullable();
                $t->string('odo_end_photo')->nullable();
            });
        }
    }

    public function down(): void
    {
        if (Schema::hasColumn('trip_routes', 'follow')) {
            Schema::table('trip_routes', fn (Blueprint $t) => $t->dropColumn('follow'));
        }
        if (Schema::hasColumn('deliverylogs', 'odo_start')) {
            Schema::table('deliverylogs', fn (Blueprint $t) => $t->dropColumn(['odo_start', 'odo_start_at', 'odo_start_photo', 'odo_end', 'odo_end_at', 'odo_end_photo']));
        }
    }
};
