<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schema;

/**
 * Part 128 (board 159): a warehouse transfer trip is "On the way" only when the truck has left (🚚 Truck left,
 * Lock, or Tarlac starts receiving). Trips already on the road or further are marked as left.
 */
return new class extends Migration
{
    public function up(): void
    {
        if (! Schema::hasColumn('whdeliverylogs', 'left_at')) {
            Schema::table('whdeliverylogs', function (Blueprint $t) {
                $t->timestamp('left_at')->nullable();
                $t->unsignedBigInteger('left_by')->nullable();
            });
        }
        $loaded = 'exists (select 1 from whtripinvoices w where w.whdeliverylog_id = whdeliverylogs.id and w.is_loaded = 1)';
        $received = 'exists (select 1 from whtripinvoices w where w.whdeliverylog_id = whdeliverylogs.id and w.is_unloaded = 1)';
        DB::table('whdeliverylogs')->whereNull('left_at')
            ->where(fn ($q) => $q->whereRaw($received)
                ->orWhere(fn ($x) => $x->whereRaw($loaded)->where(fn ($y) => $y->where('is_lock', true)->orWhere('is_active', false)
                    ->orWhere('departure_date', '<', now()->toDateString()))))
            ->update(['left_at' => DB::raw('COALESCE(departure_date, updated_at)')]);
    }

    public function down(): void
    {
        if (Schema::hasColumn('whdeliverylogs', 'left_at')) {
            Schema::table('whdeliverylogs', fn (Blueprint $t) => $t->dropColumn(['left_at', 'left_by']));
        }
    }
};
