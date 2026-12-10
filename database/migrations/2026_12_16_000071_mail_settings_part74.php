<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

/** Part 74 (board 111): Dev panel › Email, how the system sends email, and the test emails. */
return new class extends Migration
{
    public function up(): void
    {
        if (! Schema::hasTable('mail_settings')) {
            Schema::create('mail_settings', function (Blueprint $table) {
                $table->id();
                $table->string('mode', 10)->default('env'); // gmail, smtp, env
                $table->string('host')->nullable();
                $table->unsignedInteger('port')->nullable();
                $table->string('encryption', 5)->nullable(); // tls, ssl, none
                $table->string('username')->nullable();
                $table->text('password')->nullable(); // encrypted
                $table->string('from_address')->nullable();
                $table->string('from_name')->nullable();
                $table->unsignedBigInteger('updated_by')->nullable();
                $table->timestamps();
            });
        }
        if (! Schema::hasTable('mail_tests')) {
            Schema::create('mail_tests', function (Blueprint $table) {
                $table->id();
                $table->unsignedBigInteger('user_id')->nullable();
                $table->string('to');
                $table->string('mode', 10);
                $table->boolean('ok')->default(false);
                $table->unsignedInteger('ms')->nullable();
                $table->text('message')->nullable();
                $table->timestamps();
            });
        }
    }

    public function down(): void
    {
        Schema::dropIfExists('mail_tests');
        Schema::dropIfExists('mail_settings');
    }
};
