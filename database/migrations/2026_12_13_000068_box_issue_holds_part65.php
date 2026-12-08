<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

/**
 * Part 65 (board 103): a hold is a Box issue whose type “holds the box”. The box stays in the warehouse
 * but is not planned, sorted, loaded or delivered until the hold is released.
 */
return new class extends Migration
{
    public function up(): void
    {
        Schema::table('boxissues', function (Blueprint $t) {
            if (! Schema::hasColumn('boxissues', 'holds_box')) {
                $t->boolean('holds_box')->default(false);
            }
            if (! Schema::hasColumn('boxissues', 'asked_by')) {
                $t->string('asked_by', 20)->nullable(); // customer, consolidator, office
            }
        });
        Schema::table('invoiceissues', function (Blueprint $t) {
            if (! Schema::hasColumn('invoiceissues', 'hold_status')) {
                $t->string('hold_status', 12)->nullable()->index(); // on, released, picked
                $t->date('hold_until')->nullable();
                $t->timestamp('released_at')->nullable();
                $t->foreignId('released_by')->nullable();
            }
        });
    }

    public function down(): void
    {
        Schema::table('invoiceissues', fn (Blueprint $t) => $t->dropColumn(['hold_status', 'hold_until', 'released_at', 'released_by']));
        Schema::table('boxissues', fn (Blueprint $t) => $t->dropColumn(['holds_box', 'asked_by']));
    }
};
