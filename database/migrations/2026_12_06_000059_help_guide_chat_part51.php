<?php

use App\Support\Help\Help;
use Illuminate\Database\Migrations\Migration;

/** Part 51: the Help guide for Chat. */
return new class extends Migration
{
    public function up(): void
    {
        Help::installDefaults();
    }

    public function down(): void
    {
        // the guide stays: the office may have edited it
    }
};
