<?php

namespace App\Support\Deliveries;

use App\Models\Boxes\BoxEvent;
use App\Models\Deliverylog;
use App\Models\GalleryAllow;
use App\Models\User;
use Carbon\CarbonInterface;
use Illuminate\Support\Carbon;
use Illuminate\Support\Facades\Schema;

/**
 * Part 86 (board 122): gallery photos in the Driver app are hidden. The office turns them on for one
 * trip (all boxes or some), for 2 hours or until the end of the day, when the driver calls: the app
 * logged out or had no signal, and the photos were taken with the phone's own camera.
 */
class GalleryPhotos
{
    public const REASONS = [
        'App logged out, no signal',
        'The app would not open',
        'Phone camera only',
        'Other',
    ];

    public const LENGTHS = ['2h' => '2 hours', 'eod' => 'Until end of today'];

    protected static ?bool $ready = null;

    public static function ready(): bool
    {
        return static::$ready ??= Schema::hasTable('gallery_allows');
    }

    public static function forget(): void
    {
        static::$ready = null;
    }

    /** The allow that is on now for this trip (null when gallery photos are hidden). */
    public static function active(?Deliverylog $trip): ?GalleryAllow
    {
        if (! $trip || ! static::ready()) {
            return null;
        }

        return GalleryAllow::with('allowedBy')->where('deliverylog_id', $trip->getKey())
            ->whereNull('ended_at')->where('until', '>', now())->latest('id')->first();
    }

    /** The allow that lets the driver use gallery photos for this box of the trip. */
    public static function forBox(?Deliverylog $trip, int $tripinvoiceId): ?GalleryAllow
    {
        $allow = static::active($trip);

        return $allow && $allow->allowsBox($tripinvoiceId) ? $allow : null;
    }

    public static function until(string $length): CarbonInterface
    {
        return $length === '2h' ? now()->addHours(2) : now()->endOfDay()->startOfMinute();
    }

    /** @param  int[]|null  $boxIds  null = every box of the trip */
    public static function allow(Deliverylog $trip, User $by, string $length, ?array $boxIds, string $why): GalleryAllow
    {
        static::turnOff($trip, $by);

        return GalleryAllow::create([
            'deliverylog_id' => $trip->getKey(),
            'boxes' => $boxIds ? array_values(array_map('intval', $boxIds)) : null,
            'until' => static::until($length),
            'reason' => mb_substr(trim($why) ?: 'Other', 0, 160),
            'allowed_by' => $by->getKey(),
        ]);
    }

    public static function turnOff(Deliverylog $trip, User $by): int
    {
        if (! static::ready()) {
            return 0;
        }

        return GalleryAllow::where('deliverylog_id', $trip->getKey())->whereNull('ended_at')->where('until', '>', now())
            ->update(['ended_at' => now(), 'ended_by' => $by->getKey(), 'updated_at' => now()]);
    }

    /** The earliest "Delivered at": when the trip left (or the start of today when it was never taken). */
    public static function earliest(?Deliverylog $trip): CarbonInterface
    {
        return $trip?->taken_at ? Carbon::parse($trip->taken_at) : today();
    }

    /** Why this time can't be the delivery time (null = fine). */
    public static function badTime(?CarbonInterface $at, ?Deliverylog $trip): ?string
    {
        if (! $at) {
            return 'When was it delivered? Set “Delivered at”.';
        }
        if ($at->lt(static::earliest($trip)->copy()->startOfMinute())) {
            return 'Too early: the trip left at '.static::earliest($trip)->format('M j, g:i A').'.';
        }
        if ($at->gt(now()->addMinute())) {
            return 'That time has not come yet.';
        }

        return null;
    }

    /** "by Jay · App logged out, no signal · all boxes" */
    public static function line(GalleryAllow $a): string
    {
        return collect([
            $a->allowedBy ? 'by '.(($h = $a->allowedBy->logistichub) && ! $a->allowedBy->is_admin && $a->allowedBy->panelcategory?->code === 'co' ? $h->hub_name.' · ' : '').\App\Support\People\People::name($a->allowedBy) : null, // Part 142: a partner hub shows its hub
            $a->reason,
            $a->boxes === null ? 'all boxes' : count($a->boxes).' '.str('box')->plural(count($a->boxes)),
        ])->filter()->join(' · ');
    }

    /** How many boxes were delivered with gallery photos under this allow. */
    public static function used(GalleryAllow $a): int
    {
        return BoxEvent::query()->where('ref_type', 'gallery_allow')->where('ref_id', $a->getKey())->count();
    }
}
