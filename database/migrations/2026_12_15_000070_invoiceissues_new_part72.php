<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

/** Part 72: where an issue came from (Scan app, driver, AI) and who in the office saw it first (the NEW mark). */
return new class extends Migration
{
    public function up(): void
    {
        if (! Schema::hasTable('invoiceissues')) {
            return;
        }
        Schema::table('invoiceissues', function (Blueprint $t) {
            if (! Schema::hasColumn('invoiceissues', 'source')) {
                $t->string('source', 30)->nullable()->index();
            }
            if (! Schema::hasColumn('invoiceissues', 'seen_at')) {
                $t->timestamp('seen_at')->nullable();
            }
            if (! Schema::hasColumn('invoiceissues', 'seen_by')) {
                $t->unsignedBigInteger('seen_by')->nullable();
            }
        });
    }

    public function down(): void
    {
        if (! Schema::hasTable('invoiceissues')) {
            return;
        }
        Schema::table('invoiceissues', function (Blueprint $t) {
            foreach (['source', 'seen_at', 'seen_by'] as $c) {
                if (Schema::hasColumn('invoiceissues', $c)) {
                    $c === 'source' && $t->dropIndex(['source']);
                    $t->dropColumn($c);
                }
            }
        });
    }
};
