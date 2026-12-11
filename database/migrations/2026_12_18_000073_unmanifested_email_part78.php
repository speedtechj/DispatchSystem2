<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

/** Part 78 (board 117): unmanifested box → email to the container's consolidator. */
return new class extends Migration
{
    public function up(): void
    {
        Schema::table('unmanifesteds', function (Blueprint $t) {
            if (! Schema::hasColumn('unmanifesteds', 'consolidator_id')) {
                $t->unsignedBigInteger('consolidator_id')->nullable()->index();
            }
            if (! Schema::hasColumn('unmanifesteds', 'user_id')) {
                $t->unsignedBigInteger('user_id')->nullable();
            }
        });
        if (Schema::hasTable('damage_emails') && ! Schema::hasColumn('damage_emails', 'unmanifested_id')) {
            Schema::table('damage_emails', fn (Blueprint $t) => $t->unsignedBigInteger('unmanifested_id')->nullable()->index());
        }
        if (Schema::hasTable('damage_email_templates') && ! Schema::hasColumn('damage_email_templates', 'kind')) {
            Schema::table('damage_email_templates', fn (Blueprint $t) => $t->string('kind', 15)->default('damage')->index());
        }
    }

    public function down(): void
    {
        foreach (['damage_email_templates' => 'kind', 'damage_emails' => 'unmanifested_id', 'unmanifesteds' => 'user_id'] as $table => $col) {
            if (Schema::hasColumn($table, $col)) {
                Schema::table($table, fn (Blueprint $t) => $t->dropColumn($col));
            }
        }
        if (Schema::hasColumn('unmanifesteds', 'consolidator_id')) {
            Schema::table('unmanifesteds', function (Blueprint $t) {
                $t->dropIndex(['consolidator_id']);
                $t->dropColumn('consolidator_id');
            });
        }
    }
};
