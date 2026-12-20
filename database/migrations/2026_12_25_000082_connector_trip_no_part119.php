<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schema;

/**
 * Part 119 (speed): connector_events gets trip_no, a column the database fills by itself from payload.trip,
 * with an index. "Was a status sent for this trip?" then reads the index instead of every event's JSON.
 * Our own table (the Outbox), nothing in the consolidator changes. If the database cannot add it,
 * nothing breaks: the app keeps the old (slower) way.
 */
return new class extends Migration
{
    public function up(): void
    {
        if (! Schema::hasTable('connector_events') || Schema::hasColumn('connector_events', 'trip_no')) {
            return;
        }
        try {
            $driver = DB::connection()->getDriverName();
            if (in_array($driver, ['mysql', 'mariadb'], true)) {
                DB::statement("ALTER TABLE connector_events ADD COLUMN trip_no VARCHAR(191) AS (LEFT(JSON_UNQUOTE(JSON_EXTRACT(payload, '$.trip')), 191)) STORED NULL");
                DB::statement('CREATE INDEX connector_events_trip_no_index ON connector_events (trip_no)');
            } elseif ($driver === 'sqlite') {
                // SQLite only adds VIRTUAL generated columns to an existing table
                DB::statement("ALTER TABLE connector_events ADD COLUMN trip_no TEXT AS (CAST(json_extract(payload, '$.trip') AS TEXT)) VIRTUAL");
                DB::statement('CREATE INDEX connector_events_trip_no_index ON connector_events (trip_no)');
            }
        } catch (\Throwable $e) {
            report($e); // the old way keeps working
        }
    }

    public function down(): void
    {
        if (Schema::hasTable('connector_events') && Schema::hasColumn('connector_events', 'trip_no')) {
            try {
                DB::statement('DROP INDEX connector_events_trip_no_index ON connector_events');
            } catch (\Throwable) {
                try {
                    DB::statement('DROP INDEX connector_events_trip_no_index');
                } catch (\Throwable) {
                }
            }
            Schema::table('connector_events', fn ($t) => $t->dropColumn('trip_no'));
        }
    }
};
