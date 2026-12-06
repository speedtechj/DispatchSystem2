<?php

use App\Support\Help\Help;
use Illuminate\Database\Migrations\Migration;

/** Part 52: the Help guide for Chat, newer version (people, emoji, Scan app). */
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
