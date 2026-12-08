<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

/** Part 68: Sort to trips for every trip: direct (route), to a hub, or to another warehouse. */
return new class extends Migration
{
    public function up(): void
    {
        if (! Schema::hasTable('sort_scans')) {
            return;
        }
        Schema::table('sort_scans', function (Blueprint $t) {
            if (! Schema::hasColumn('sort_scans', 'kind')) {
                $t->string('kind', 10)->default('direct')->after('result');
            }
            if (! Schema::hasColumn('sort_scans', 'whdeliverylog_id')) {
                $t->unsignedBigInteger('whdeliverylog_id')->nullable()->after('deliverylog_id')->index();
            }
        });
    }

    public function down(): void
    {
        if (! Schema::hasTable('sort_scans')) {
            return;
        }
        Schema::table('sort_scans', function (Blueprint $t) {
            foreach (['kind', 'whdeliverylog_id'] as $c) {
                if (Schema::hasColumn('sort_scans', $c)) {
                    $t->dropColumn($c);
                }
            }
        });
    }
};
