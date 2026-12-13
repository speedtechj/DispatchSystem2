<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schema;

/**
 * Part 90 (board 125): Find box searches by name, mobile and batch with indexes (the invoice number
 * already had one). On MySQL a FULLTEXT index on the names finds any word (a surname too) quickly.
 * Indexes only: no data changes.
 */
return new class extends Migration
{
    protected function has(string $name): bool
    {
        return collect(Schema::getIndexes('invoices'))->contains(fn ($i) => $i['name'] === $name);
    }

    public function up(): void
    {
        $add = [
            'idx_invoices_receiver_name' => 'receiver_name',
            'idx_invoices_sender_name' => 'sender_name',
            'idx_invoices_receiver_mobile' => 'receiver_mobile_no',
            'idx_invoices_batchno' => 'batchno',
        ];
        foreach ($add as $name => $col) {
            if (Schema::hasColumn('invoices', $col) && ! $this->has($name)) {
                Schema::table('invoices', fn (Blueprint $t) => $t->index($col, $name));
            }
        }
        if (in_array(DB::getDriverName(), ['mysql', 'mariadb'], true) && ! $this->has('ft_invoices_names')) {
            // LOCK=SHARED: no box changes while the index is built (an online build with boxes changing at the
            // same time can stop with a false "Duplicate entry"). If it still fails, Find box searches names
            // without it (slower), and the next migrate tries again.
            try {
                DB::statement('ALTER TABLE invoices ADD FULLTEXT ft_invoices_names (receiver_name, sender_name), ALGORITHM=INPLACE, LOCK=SHARED');
            } catch (\Throwable $e) {
                try {
                    DB::statement('ALTER TABLE invoices ADD FULLTEXT ft_invoices_names (receiver_name, sender_name), ALGORITHM=COPY');
                } catch (\Throwable $e2) {
                    logger()->warning('Part 90: FULLTEXT index on invoice names not added: '.$e2->getMessage());
                    echo "  ! Name index (FULLTEXT) not added: Find box still works, names search a bit slower.\n";
                }
            }
        }
    }

    public function down(): void
    {
        foreach (['idx_invoices_receiver_name', 'idx_invoices_sender_name', 'idx_invoices_receiver_mobile', 'idx_invoices_batchno', 'ft_invoices_names'] as $name) {
            if ($this->has($name)) {
                Schema::table('invoices', fn (Blueprint $t) => $t->dropIndex($name));
            }
        }
    }
};
