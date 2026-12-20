<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Log;
use Illuminate\Support\Facades\Schema;

/**
 * Part 119d: the trip_no column of 000082 was not added on MariaDB (it does not accept "NULL" after a
 * generated column). Same column again in MariaDB's own words: PERSISTENT first, VIRTUAL as a fallback,
 * both with an index. If neither works the app keeps the old (slower) way, as before.
 */
return new class extends Migration
{
    public function up(): void
    {
        if (! Schema::hasTable('connector_events') || Schema::hasColumn('connector_events', 'trip_no')) {
            return;
        }
        if (! in_array(DB::connection()->getDriverName(), ['mysql', 'mariadb'], true)) {
            return;
        }
        $expr = "LEFT(JSON_UNQUOTE(JSON_EXTRACT(payload, '$.trip')), 191)";
        foreach (['STORED', 'PERSISTENT', 'VIRTUAL'] as $kind) {
            try {
                DB::statement("ALTER TABLE connector_events ADD COLUMN trip_no VARCHAR(191) AS ({$expr}) {$kind}");
                DB::statement('CREATE INDEX connector_events_trip_no_index ON connector_events (trip_no)');
                Log::info('Part 119d: connector_events.trip_no added', ['kind' => $kind]);

                return;
            } catch (\Throwable $e) {
                Log::warning('Part 119d: trip_no '.$kind.' not added', ['error' => mb_substr($e->getMessage(), 0, 300)]);
                if (Schema::hasColumn('connector_events', 'trip_no')) {
                    // the column went in but the index did not: take it out and try the next way
                    try {
                        DB::statement('ALTER TABLE connector_events DROP COLUMN trip_no');
                    } catch (\Throwable) {
                    }
                }
            }
        }
    }

    public function down(): void
    {
        // 000082's down() takes the column out
    }
};
