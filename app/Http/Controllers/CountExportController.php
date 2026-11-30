<?php

namespace App\Http\Controllers;

use App\Models\Boxes\HubCount;
use App\Models\Boxes\WhCount;
use App\Models\User;
use App\Support\Boxes\CountExport;
use Illuminate\Http\Request;
use Illuminate\Support\Carbon;
use Symfony\Component\HttpFoundation\BinaryFileResponse;

/** Part 48 · Excel of section counts (board 88) and hub counts (board 89). Each person only gets their own place. */
class CountExportController extends Controller
{
    public static function isOffice(?User $u): bool
    {
        // hub and warehouse people are never the office, whatever their role
        return (bool) $u && ($u->is_admin || $u->panelcategory?->code === 'adm');
    }

    public function download(Request $request, string $what): BinaryFileResponse
    {
        $u = $request->user();
        $office = static::isOffice($u);
        $wh = (int) $request->query('warehouse', $u?->warehouse_id);
        $date = rescue(fn () => Carbon::parse((string) $request->query('date', today()->toDateString())), today(), false);
        $file = match ($what) {
            'day' => $this->own($office, $u?->warehouse_id, $wh) ? CountExport::day($wh, $date) : null,
            'nowhere' => $this->own($office, $u?->warehouse_id, $wh) ? CountExport::nowhere($wh, $date) : null,
            'count' => ($c = WhCount::with('section')->find((int) $request->query('id'))) && $this->own($office, $u?->warehouse_id, (int) $c->section?->warehouse_id) ? CountExport::count($c) : null,
            'hub' => ($c = HubCount::with('hub')->find((int) $request->query('id'))) && ($office || (int) $u?->logistichub_id === (int) $c->logistichub_id) ? CountExport::hub($c) : null,
            'hubs' => $office ? CountExport::hubs() : null,
            default => null,
        };
        abort_unless($file, 403);
        $path = CountExport::write($file['sheets']);

        return response()->download($path, $file['name'], ['Content-Type' => 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet'])->deleteFileAfterSend();
    }

    protected function own(bool $office, ?int $mine, int $wh): bool
    {
        return $wh > 0 && ($office || (int) $mine === $wh);
    }
}
