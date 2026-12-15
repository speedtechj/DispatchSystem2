<?php

namespace App\Support\Photos;

use App\Models\BoxPhoto;
use App\Models\Tripinvoice;
use App\Models\User;
use App\Support\Boxes\BoxEvents;
use Illuminate\Support\Collection;
use Illuminate\Support\Facades\Storage;

/**
 * Part 99 (board 134): delete photos in Box photos, including the driver's proof of delivery.
 * Driver's photos (tripinvoices.delivery_picture): super_admin of the main hub only, with a reason,
 * written in the box history, the status stays Delivered, and one photo of each delivery always stays.
 * Scan photos: as Part 95 (PhotoRights::canDelete).
 */
class DriverPhotos
{
    /** Only the main hub's super_admin deletes the driver's photos (a partner hub never). */
    public static function canDelete(?User $user): bool
    {
        return $user && ! PhotoRights::hub($user) && $user->hasRole('super_admin');
    }

    /** "d:12:1" => [12, 1] */
    public static function parse(string $key): ?array
    {
        return preg_match('/^d:(\d+):(\d+)$/', $key, $m) ? [(int) $m[1], (int) $m[2]] : null;
    }

    /** The driver's photos of a delivery, numbered as Box photos numbers them. */
    public static function photos(Tripinvoice $row): Collection
    {
        return collect($row->delivery_picture)->filter()->values();
    }

    /**
     * What a delete of these items would do.
     *
     * @return array{scan: Collection, driver: array<int, int[]>, kept: int, skipped: int, driverCount: int}
     */
    public static function plan(Collection $items, ?User $user): array
    {
        $scan = collect();
        $driver = [];
        $skipped = 0;
        foreach ($items as $i) {
            if ($i['kind'] === 'scan' && isset($i['photo']) && PhotoRights::canDelete($user, $i['photo'])) {
                $scan->push($i['photo']);
            } elseif ($i['kind'] === 'delivered' && static::canDelete($user) && ($p = static::parse($i['key']))) {
                $driver[$p[0]][] = $p[1];
            } else {
                $skipped++;
            }
        }
        $kept = 0;
        $count = 0;
        foreach ($driver as $rowId => $ns) {
            $total = ($row = Tripinvoice::find($rowId)) ? static::photos($row)->count() : 0;
            $ns = array_values(array_unique(array_filter($ns, fn ($n) => $n < $total)));
            if ($ns !== [] && count($ns) >= $total) {
                // keep one: the last photo that is not the signed receipt, else the last one
                $photos = static::photos($row);
                $keep = $photos->keys()->reverse()->first(fn ($n) => ! str_contains((string) $photos[$n], '/receipt-')) ?? $total - 1;
                $ns = array_values(array_diff($ns, [$keep]));
                $kept++;
            }
            $driver[$rowId] = $ns;
            $count += count($ns);
        }

        return ['scan' => $scan, 'driver' => array_filter($driver), 'kept' => $kept, 'skipped' => $skipped, 'driverCount' => $count];
    }

    /** Delete as planned. Returns how many photos were deleted. */
    public static function run(array $plan, User $user, string $why): int
    {
        $why = trim($why);
        $done = 0;
        foreach ($plan['scan'] as $p) {
            /** @var BoxPhoto $p */
            if ($p->invoice_id) {
                BoxEvents::log((int) $p->invoice_id, 'photo', 'Photo deleted · '.(BoxPhoto::SHORT[$p->step] ?? $p->step), [
                    'user' => $user, 'code' => $p->invoice, 'result' => 'info',
                    'detail' => 'taken '.$p->taken_at?->format('M j, g:i A').' by '.($p->user?->full_name ?? '—').($why !== '' ? ' · why: '.$why : ''),
                ]);
            }
            $p->delete();
            $done++;
        }
        foreach ($plan['driver'] as $rowId => $ns) {
            $row = Tripinvoice::with('invdata:id,invoice')->find($rowId);
            if (! $row) {
                continue;
            }
            $photos = static::photos($row);
            $gone = $photos->only($ns);
            if ($gone->isEmpty() || $gone->count() >= $photos->count()) {
                continue; // one always stays
            }
            $row->forceFill(['delivery_picture' => $photos->except($ns)->values()->all()])->saveQuietly(); // the status is not touched
            foreach ($gone as $path) {
                rescue(fn () => Storage::disk('public')->delete($path), null, false);
                rescue(fn () => \App\Support\Photos\Storage\PhotoStore::forget('public', $path), null, false);
            }
            BoxEvents::log((int) $row->invoice_id, 'photo', 'Driver’s photo deleted ('.$gone->count().' of '.$photos->count().')', [
                'user' => $user, 'code' => $row->invdata?->invoice, 'result' => 'info',
                'detail' => ($photos->count() - $gone->count()).' stay · the box stays Delivered · why: '.$why,
            ]);
            $done += $gone->count();
        }

        return $done;
    }
}
