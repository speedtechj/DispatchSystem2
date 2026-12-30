<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

/** Part 161: an old open box (same number as a new one, delivered long ago) can be closed, and opened again. */
return new class extends Migration
{
    public function up(): void
    {
        if (! Schema::hasColumn('invoices', 'closed_at')) {
            Schema::table('invoices', function (Blueprint $t) {
                $t->timestamp('closed_at')->nullable();
                $t->unsignedBigInteger('closed_by')->nullable();
                $t->string('closed_note', 150)->nullable();
            });
        }
    }

    public function down(): void
    {
        if (Schema::hasColumn('invoices', 'closed_at')) {
            Schema::table('invoices', fn (Blueprint $t) => $t->dropColumn(['closed_at', 'closed_by', 'closed_note']));
        }
    }
};
