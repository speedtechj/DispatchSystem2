<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

/** Part 115 (board 147): Activity, an audit log of what each hub (and the office for a hub) did. Read only. */
return new class extends Migration
{
    public function up(): void
    {
        if (Schema::hasTable('activity_logs')) {
            return;
        }
        Schema::create('activity_logs', function (Blueprint $t) {
            $t->id();
            $t->unsignedBigInteger('user_id')->nullable()->index();
            $t->string('user_name', 120)->nullable();
            $t->unsignedBigInteger('user_hub_id')->nullable();
            $t->string('panel', 20)->nullable();
            $t->unsignedBigInteger('hub_id')->nullable(); // the hub the record belongs to
            $t->string('kind', 20);                       // trip, truck, crew, box, settings
            $t->string('action', 20);                     // created, changed, deleted, …
            $t->string('subject_type', 40)->nullable();
            $t->unsignedBigInteger('subject_id')->nullable();
            $t->unsignedBigInteger('trip_id')->nullable()->index();
            $t->string('label', 160);
            $t->json('changes')->nullable();               // [{field, from, to}]
            $t->string('note', 255)->nullable();
            $t->timestamp('created_at')->nullable()->index();
            $t->index(['hub_id', 'created_at']);
            $t->index(['subject_type', 'subject_id']);
        });
    }

    public function down(): void
    {
        Schema::dropIfExists('activity_logs');
    }
};
