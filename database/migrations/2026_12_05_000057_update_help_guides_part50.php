<?php

use App\Support\Help\Help;
use Illuminate\Database\Migrations\Migration;

/** Part 50a: the Help guides for Section counts (newer version), Hub counts, Light or Dark, and “Naka-maintenance ang system”. */
return new class extends Migration
{
    public function up(): void
    {
        Help::installDefaults();
    }

    public function down(): void
    {
        // the guides stay: the office may have read or edited them
    }
};
