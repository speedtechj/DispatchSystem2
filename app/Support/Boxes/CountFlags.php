<?php

namespace App\Support\Boxes;

use App\Enums\UndoDeliveryReason;
use App\Models\Boxes\CountFlag;
use App\Models\Boxissue;
use App\Models\Invoice;
use App\Models\Invoiceissue;
use App\Models\Shipping\WrongHubBox;
use App\Models\Tripinvoice;
use App\Models\User;
use App\Models\Whtripinvoice;
use App\Services\TripAssignment;
use Filament\Notifications\Notification;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schema;

/**
 * Part 48 (boards 88/89) · what a count found that the office must fix: saved when it is
 * scanned (no one has to write it down), fixed with one button, with who and when. Nothing deleted.
 */
class CountFlags
{
    public const KINDS = [
        'delivered' => 'Delivered pero nandito',
        'trip' => 'Naka-load pero nandito',
        'transfer' => 'Nasa transfer pero nandito',
        'unknown' => 'Hindi kilala ng bodega',
        'missing' => 'Missing · wala sa sahig',
        'truck' => 'Nasa hub truck pero nandito',
        'wrong' => 'Ibang hub · ibalik',
        'nowhere' => 'Hindi nabilang kahit saan',
    ];

    public static function ready(): bool
    {
        return Schema::hasTable('count_flags');
    }

    /** Save what a scan found (once per count, box and kind). */
    public static function flag(string $type, ?int $countId, ?Invoice $box, string $code, string $kind, string $detail, array $place = []): ?CountFlag
    {
        if (! static::ready()) {
            return null;
        }

        return CountFlag::firstOrCreate(
            ['count_type' => $type, 'count_id' => $countId, 'code' => $code, 'kind' => $kind],
            ['invoice_id' => $box?->id, 'detail' => mb_substr($detail, 0, 300), 'user_id' => auth()->id(),
                'warehouse_id' => $place['warehouse_id'] ?? null, 'logistichub_id' => $place['logistichub_id'] ?? null],
        );
    }

    public static function label(string $kind, string $type = 'section'): string
    {
        if ($kind === 'missing' && $type === 'hub') {
            return 'Missing · wala sa hub';
        }
        if ($kind === 'unknown' && $type === 'hub') {
            return 'Hindi kilala';
        }

        return self::KINDS[$kind] ?? $kind;
    }

    /**
     * The buttons for one flag: [key => label]. The last one is the main button.
     *
     * @return array<string, string>
     */
    public static function actions(CountFlag $f): array
    {
        return match ($f->kind) {
            'delivered' => $f->count_type === 'hub' ? ['tell' => 'Sabihin sa admin'] : ['see' => 'Tingnan ang delivery', 'undo' => 'Undo delivery · balik sa inventory'],
            'trip' => ['issue' => 'Box issue', 'back' => 'Ibalik sa inventory (naiwan)'],
            'transfer' => ['next' => 'Isama sa susunod na transfer', 'untransfer' => 'Alisin sa transfer'],
            'unknown' => $f->count_type === 'hub' ? ['issue' => 'Box issue'] : ['see' => 'Hanapin ang box', 'issue' => 'Box issue · unmanifested'],
            'truck' => ['hubback' => 'Ibalik sa hub (naiwan)'],
            'wrong' => ['wronghub' => 'Ilagay sa Wrong hub & returns'],
            default => ['again' => 'Hanapin ulit', 'issue' => 'Box issue · missing'],
        };
    }

    /**
     * Fix a flag with one of its buttons. Returns the text shown in its row, or null when nothing was done
     * (a link, or a box that changed meanwhile). The work itself uses the same code as the rest of the system.
     */
    public static function resolve(CountFlag $f, string $action, User $by, ?int $sectionId = null): ?string
    {
        if (! $f->isOpen() || ! array_key_exists($action, static::actions($f) + ['found' => ''])) {
            return null;
        }
        if (in_array($action, ['see', 'again'], true)) {
            return null;
        }
        $trips = app(TripAssignment::class);
        $box = $f->invoice_id ? Invoice::find($f->invoice_id) : null;
        $text = DB::transaction(function () use ($f, $action, $by, $box, $trips, $sectionId): ?string {
            switch ($action) {
                case 'undo':
                    $row = $box ? Tripinvoice::where('invoice_id', $box->id)->where('is_delivered', true)->latest('id')->first() : null;
                    if (! $row) {
                        return null;
                    }
                    $trips->undoDelivery($row, $by, UndoDeliveryReason::NotHandedOver, 'Found in the warehouse when counting a section.', true);

                    return 'Undo: balik sa inventory';
                case 'back':
                    $row = $box ? Tripinvoice::where('invoice_id', $box->id)->where('is_loaded', true)->where(fn ($q) => $q->where('is_delivered', false)->orWhereNull('is_delivered'))->latest('id')->first() : null;
                    if (! $row) {
                        return null;
                    }
                    $trips->returnToInventory($row);

                    return 'Balik sa inventory · isasama sa susunod na trip';
                case 'hubback':
                    $row = $box ? Tripinvoice::where('invoice_id', $box->id)->where('logistichub_id', $f->logistichub_id)->whereNotNull('deliveryloghub_id')->latest('id')->first() : null;
                    if (! $row) {
                        return null;
                    }
                    $trips->returnToHubInventory($row);

                    return 'Balik sa hub · susunod na trip';
                case 'untransfer':
                    $n = $box ? Whtripinvoice::where('invoice_id', $box->id)->where('is_loaded', true)->where('is_unloaded', false)->delete() : 0;

                    return $n ? 'Inalis sa transfer · nasa bodega' : null;
                case 'next':
                    return 'Isasama sa susunod na transfer';
                case 'tell':
                    try {
                        $office = User::where('is_admin', true)->get()->merge(User::role('super_admin')->get())->unique('id');
                        Notification::make()->title('Box count: '.$f->code.' is delivered, but the hub still has it')->body($f->detail)->warning()->sendToDatabase($office);
                    } catch (\Throwable $e) {
                        report($e);
                    }

                    return 'Ipinaalam sa admin';
                case 'wronghub':
                    $row = $box ? Tripinvoice::where('invoice_id', $box->id)->where(fn ($q) => $q->where('is_delivered', false)->orWhereNull('is_delivered'))->latest('id')->first() : null;
                    if (! $row || ! $f->logistichub_id) {
                        return null;
                    }
                    WrongHubBox::firstOrCreate(['invoice_id' => $row->invoice_id, 'logistichub_id' => $f->logistichub_id, 'status' => 'waiting'], [
                        'tripinvoice_id' => $row->id, 'reason' => 'wrong_hub', 'note' => 'Found in a box count.', 'correct_hub_id' => $row->logistichub_id, 'created_by' => $by->id,
                    ]);

                    return 'Nasa Wrong hub & returns';
                case 'found':
                    if (! $box || ! $sectionId) {
                        return null;
                    }
                    $box->forceFill(['wh_section_id' => $sectionId, 'sectioned_at' => now()])->save();

                    return 'Nakita · Section '.(\App\Models\Boxes\WhSection::whereKey($sectionId)->value('code') ?? '?');
                case 'issue':
                    $type = Boxissue::firstOrCreate(['issue_type' => match ($f->kind) {
                        'unknown' => 'Unmanifested box', 'trip' => 'Left behind', default => 'Missing box',
                    }]);
                    $issue = Invoiceissue::create(['invoice' => $f->code, 'invoice_id' => $box?->id, 'container_id' => $box?->container_id, 'boxissue_id' => $type->id,
                        'remarks' => 'From a count: '.$f->detail, 'user_id' => $by->id]);

                    return 'Box issue #'.$issue->id;
            }

            return null;
        });
        if ($text === null) {
            return null;
        }
        $f->update(['resolution' => $text, 'resolved_by' => $by->id, 'resolved_at' => now()]);

        return $text;
    }

    /** “Undo: balik sa inventory · Ramon (office)” */
    public static function doneText(CountFlag $f): string
    {
        $who = $f->resolver?->first_name;

        return $f->resolution.($who ? ' · '.$who : '').' · '.$f->resolved_at?->format('g:i A');
    }
}
