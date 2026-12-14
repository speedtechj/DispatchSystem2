<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

/** Part 97 (boards 132b–d): when and by whom each box of a warehouse transfer was received at the other warehouse. */
return new class extends Migration
{
    public function up(): void
    {
        if (! Schema::hasColumn('whtripinvoices', 'received_at')) {
            Schema::table('whtripinvoices', function (Blueprint $t) {
                $t->timestamp('received_at')->nullable();
                $t->unsignedBigInteger('received_by')->nullable();
            });
        }
    }

    public function down(): void
    {
        if (Schema::hasColumn('whtripinvoices', 'received_at')) {
            Schema::table('whtripinvoices', fn (Blueprint $t) => $t->dropColumn(['received_at', 'received_by']));
        }
    }
};
