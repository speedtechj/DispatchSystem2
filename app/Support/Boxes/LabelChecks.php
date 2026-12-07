<?php

namespace App\Support\Boxes;

use App\Models\Boxes\BoxLabelCheck;
use App\Models\Boxes\WhSection;
use App\Models\Invoice;
use App\Models\User;
use Illuminate\Support\Collection;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schema;
use Illuminate\Support\Str;

/**
 * Part 61: "Box says different". At unload the label on the box does not match the system (name, city or province).
 * The box, and the other boxes with its number in the same container, go to Check address; the office fixes it.
 */
class LabelChecks
{
    public static function ready(): bool
    {
        return Schema::hasTable('box_label_checks');
    }

    /** Boxes with this number in the same container (a customer's 3 boxes), this one first. */
    public static function siblings(Invoice $box): Collection
    {
        return Invoice::where('invoice', $box->invoice)
            ->when($box->container_id, fn ($q) => $q->where('container_id', $box->container_id))
            ->orderByRaw('id = ? desc', [$box->id])->orderBy('id')->get();
    }

    /**
     * Write it down and move the boxes to Check address. Returns the check, and the section they went to (or null).
     *
     * @return array{0: BoxLabelCheck, 1: ?WhSection}
     */
    public static function report(Invoice $box, string $kind, ?string $name, ?string $city, ?string $province, ?User $by): array
    {
        $kind = array_key_exists($kind, BoxLabelCheck::KINDS) ? $kind : 'place';
        $boxes = static::siblings($box);
        $wh = (int) ($box->warehouse_id ?: $by?->warehouse_id);
        $check = Sections::of($wh)->firstWhere('kind', 'check');

        $row = DB::transaction(function () use ($box, $boxes, $kind, $name, $city, $province, $by, $wh, $check) {
            $row = BoxLabelCheck::create([
                'invoice_id' => $box->id, 'invoice' => $box->invoice, 'set_key' => $box->set_key, 'warehouse_id' => $wh ?: null, 'container_id' => $box->container_id,
                'kind' => $kind,
                'system_name' => $box->receiver_name, 'system_city' => $box->receiver_city, 'system_province' => $box->receiver_province,
                'box_name' => $kind !== 'place' ? static::clean($name) : null,
                'box_city' => $kind !== 'name' ? static::clean($city) : null,
                'box_province' => $kind !== 'name' ? static::clean($province) : null,
                'boxes' => $boxes->count(), 'user_id' => $by?->id, 'status' => 'open',
            ]);
            if ($check) {
                Invoice::whereIn('id', $boxes->pluck('id'))->update(['wh_section_id' => $check->id] + (Schema::hasColumn('invoices', 'wh_spot_id') ? ['wh_spot_id' => null] : []));
            }

            return $row;
        });

        BoxEvents::many($boxes->pluck('id'), 'label', 'Box says different · '.static::saysText($row), [
            'user' => $by, 'result' => 'warn', 'detail' => 'System: '.static::systemText($row).($check ? ' · moved to section '.$check->code : ''),
            'ref_type' => $box->container_id ? 'container' : null, 'ref_id' => $box->container_id,
        ]);

        return [$row, $check];
    }

    /** The office uses what the box says: the address (or name) is changed, and the boxes go to their right section. */
    public static function useBox(BoxLabelCheck $c, ?User $by): int
    {
        $boxes = static::boxesOf($c);
        DB::transaction(function () use ($c, $boxes, $by) {
            foreach ($boxes as $b) {
                $old = static::systemText($c);
                $b->fill(array_filter([
                    'receiver_name' => $c->box_name, 'receiver_city' => $c->box_city, 'receiver_province' => $c->box_province,
                ], fn ($v) => filled($v)))->save();
                $sec = Sections::forInvoice($b->fresh());
                Invoice::whereKey($b->id)->update(['wh_section_id' => $sec?->id]);
                BoxEvents::log($b->fresh(), 'address', 'Address changed to what the box says', ['user' => $by,
                    'detail' => 'Was '.$old.' · now '.static::saysText($c).($sec ? ' · section '.$sec->code : '')]);
            }
            $c->update(['status' => 'fixed', 'done_by' => $by?->id, 'done_at' => now()]);
        });

        return $boxes->count();
    }

    /** The office keeps the system's address: the boxes go back to the section of that address. */
    public static function keepSystem(BoxLabelCheck $c, ?User $by): int
    {
        $boxes = static::boxesOf($c);
        foreach ($boxes as $b) {
            $sec = Sections::forInvoice($b);
            Invoice::whereKey($b->id)->update(['wh_section_id' => $sec?->id]);
            BoxEvents::log($b, 'address', 'Kept the address in the system', ['user' => $by, 'result' => 'info',
                'detail' => static::systemText($c).($sec ? ' · back to section '.$sec->code : '')]);
        }
        $c->update(['status' => 'kept', 'done_by' => $by?->id, 'done_at' => now()]);

        return $boxes->count();
    }

    protected static function boxesOf(BoxLabelCheck $c): Collection
    {
        $box = Invoice::find($c->invoice_id);

        return $box ? static::siblings($box) : collect();
    }

    public static function systemText(BoxLabelCheck $c): string
    {
        return static::text($c->kind, $c->system_name, $c->system_city, $c->system_province);
    }

    public static function saysText(BoxLabelCheck $c): string
    {
        return static::text($c->kind, $c->box_name, $c->box_city, $c->box_province);
    }

    protected static function text(string $kind, ?string $name, ?string $city, ?string $province): string
    {
        $place = collect([$city, $province])->filter()->map(fn ($p) => Str::title((string) $p))->join(', ');

        return match ($kind) {
            'name' => Str::title((string) $name) ?: '—',
            'both' => trim(Str::title((string) $name).' · '.$place, ' ·') ?: '—',
            default => $place ?: 'no city or province',
        };
    }

    protected static function clean(?string $v): ?string
    {
        $v = Str::squish((string) $v);

        return $v === '' ? null : Str::limit($v, 120, '');
    }
}
