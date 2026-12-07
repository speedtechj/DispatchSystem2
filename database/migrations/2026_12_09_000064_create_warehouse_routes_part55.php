<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

/**
 * Part 55 (board 98): routes of a warehouse (Mga ruta). A route is a list of cities (or whole provinces)
 * that the warehouse delivers direct, with its days, default truck and colour. A trip may carry its route.
 */
return new class extends Migration
{
    public function up(): void
    {
        if (! Schema::hasTable('warehouse_routes')) {
            Schema::create('warehouse_routes', function (Blueprint $t) {
                $t->id();
                $t->unsignedBigInteger('warehouse_id')->index();
                $t->string('name', 60);
                $t->string('color', 9)->default('#2fb36b');
                $t->json('days')->nullable();
                $t->unsignedBigInteger('truck_id')->nullable();
                $t->unsignedInteger('sort')->default(0);
                $t->boolean('is_active')->default(true);
                $t->unsignedBigInteger('user_id')->nullable();
                $t->timestamps();
            });
        }
        if (! Schema::hasTable('warehouse_route_places')) {
            Schema::create('warehouse_route_places', function (Blueprint $t) {
                $t->id();
                $t->unsignedBigInteger('warehouse_route_id')->index();
                $t->unsignedBigInteger('warehouse_id')->index();
                $t->string('province', 120);
                $t->string('province_key', 120);
                $t->string('city', 120)->nullable();
                $t->string('city_key', 120)->nullable();
                $t->timestamps();
                $t->index(['warehouse_id', 'province_key', 'city_key'], 'wrp_place');
            });
        }
        if (Schema::hasTable('deliverylogs') && ! Schema::hasColumn('deliverylogs', 'route_id')) {
            Schema::table('deliverylogs', fn (Blueprint $t) => $t->unsignedBigInteger('route_id')->nullable()->index());
        }
    }

    public function down(): void
    {
        if (Schema::hasColumn('deliverylogs', 'route_id')) {
            Schema::table('deliverylogs', fn (Blueprint $t) => $t->dropColumn('route_id'));
        }
        Schema::dropIfExists('warehouse_route_places');
        Schema::dropIfExists('warehouse_routes');
    }
};
