<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schema;

/**
 * Part 121e: a pickup marked in Admin at one of the company's own hubs (not a partner hub) belongs to the
 * warehouse of that hub, so the warehouse panel and its Scan app see it. Moved by the warehouse its boxes are in.
 */
return new class extends Migration
{
    public function up(): void
    {
        if (! Schema::hasTable('customer_pickups')) {
            return;
        }
        $own = DB::table('logistichubs')->where(fn ($q) => $q->where('is_company', false)->orWhereNull('is_company'))->pluck('id')->all();
        if (! $own) {
            return;
        }
        $rows = DB::table('customer_pickups')->where('state', 'waiting')->where('place_type', 'hub')->whereIn('place_id', $own)->get(['id', 'invoice_id']);
        foreach ($rows as $r) {
            $wh = DB::table('invoices')->where('id', $r->invoice_id)->value('warehouse_id');
            if ($wh) {
                DB::table('customer_pickups')->where('id', $r->id)->update(['place_type' => 'warehouse', 'place_id' => $wh, 'updated_at' => now()]);
            }
        }
    }

    public function down(): void
    {
    }
};
