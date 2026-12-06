<?php

use App\Support\Help\Help;
use Illuminate\Database\Migrations\Migration;

/** Part 54: the Help guide for Chat, newer version (announcements, channels, 📞). */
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
