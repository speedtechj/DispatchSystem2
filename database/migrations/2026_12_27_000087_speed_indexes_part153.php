<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

/**
 * Part 153 (speed): box history looked up by trip (Delivery trips page, 1.5 s) and fuel fills by truck.
 * Only adds indexes; no data changes.
 */
return new class extends Migration
{
    private function has(string $table, string $name): bool
    {
        return collect(Schema::getIndexes($table))->contains(fn ($i) => $i['name'] === $name);
    }

    public function up(): void
    {
        if (Schema::hasTable('box_events') && ! $this->has('box_events', 'box_events_ref_type_ref_id_index')) {
            Schema::table('box_events', fn (Blueprint $t) => $t->index(['ref_type', 'ref_id']));
        }
        if (Schema::hasTable('fuel_fills') && Schema::hasColumn('fuel_fills', 'km_since') && ! $this->has('fuel_fills', 'fuel_fills_truck_id_km_since_index')) {
            Schema::table('fuel_fills', fn (Blueprint $t) => $t->index(['truck_id', 'km_since']));
        }
    }

    public function down(): void
    {
        if (Schema::hasTable('box_events') && $this->has('box_events', 'box_events_ref_type_ref_id_index')) {
            Schema::table('box_events', fn (Blueprint $t) => $t->dropIndex(['ref_type', 'ref_id']));
        }
        if (Schema::hasTable('fuel_fills') && $this->has('fuel_fills', 'fuel_fills_truck_id_km_since_index')) {
            Schema::table('fuel_fills', fn (Blueprint $t) => $t->dropIndex(['truck_id', 'km_since']));
        }
    }
};
