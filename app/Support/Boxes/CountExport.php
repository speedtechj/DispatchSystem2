<?php

namespace App\Support\Boxes;

use App\Models\Boxes\CountFlag;
use App\Models\Boxes\HubCount;
use App\Models\Boxes\WhCount;
use App\Models\Warehouse;
use App\Support\Hubs\HubCounts;
use Illuminate\Support\Carbon;
use OpenSpout\Common\Entity\Row;
use OpenSpout\Common\Entity\Style\Style;
use OpenSpout\Writer\XLSX\Writer;

/**
 * Part 48 · the Excel files of boards 88/89: a day of section counts, one count, the boxes not counted
 * anywhere, one hub's count, all hubs. One sheet per list (Summary, Needs office, Missing, Moved, Found…).
 */
class CountExport
{
    /** @param  array<string, list<list<mixed>>>  $sheets  name => rows (first row = header) */
    public static function write(array $sheets): string
    {
        $tmp = tempnam(sys_get_temp_dir(), 'cnt');
        @unlink($tmp);
        $path = $tmp.'.xlsx';
        $w = new Writer;
        $w->openToFile($path);
        $head = (new Style)->setFontBold();
        $first = true;
        foreach ($sheets as $name => $rows) {
            $sheet = $first ? $w->getCurrentSheet() : $w->addNewSheetAndMakeItCurrent();
            $sheet->setName(mb_substr(preg_replace('/[\\\\\/?*\[\]:]/', ' ', $name), 0, 31));
            foreach ($rows as $i => $r) {
                $w->addRow(Row::fromValues(array_map(fn ($v) => is_scalar($v) || $v === null ? $v : (string) $v, $r), $i === 0 ? $head : null));
            }
            $first = false;
        }
        $w->close();

        return $path;
    }

    protected static function flagRows(iterable $flags, string $type): array
    {
        $rows = [];
        foreach ($flags as $f) {
            $rows[] = [$f->code, CountFlags::label($f->kind, $type), $f->detail, $f->scanner?->first_name, $f->created_at?->format('Y-m-d H:i'),
                $f->resolution ?? 'bukas pa', $f->resolver?->first_name, $f->resolved_at?->format('Y-m-d H:i')];
        }

        return $rows;
    }

    protected const FLAG_HEAD = ['Box', 'Uri', 'Detalye', 'Nag-scan', 'Kailan na-scan', 'Ginawa', 'Inayos ni', 'Kailan inayos'];

    /** Section counts · one warehouse · one day. */
    public static function day(int $warehouseId, Carbon $date): array
    {
        $rows = SectionCounts::day($warehouseId, $date);
        $ids = $rows->pluck('id');
        $flags = CountFlags::ready() ? CountFlag::with('scanner', 'resolver')->where('count_type', 'section')->whereIn('count_id', $ids)->orderBy('id')->get() : collect();
        $name = Warehouse::whereKey($warehouseId)->value('name') ?? 'Warehouse';

        return [
            'name' => 'Section counts · '.$name.' · '.$date->toDateString().'.xlsx',
            'sheets' => [
                'Summary' => array_merge([['Section', 'Tapos', 'Nagbilang', 'Expected', 'Found', 'Moved', 'Missing', 'Needs office (bukas)']],
                    $rows->map(fn ($r) => [$r['section'], $r['time'], $r['by'], $r['expected'], $r['found'], $r['moved'], $r['missing'], $r['needOpen']])->all()),
                'Needs office' => array_merge([self::FLAG_HEAD], static::flagRows($flags->where('kind', '!=', 'missing'), 'section')),
                'Missing' => array_merge([self::FLAG_HEAD], static::flagRows($flags->where('kind', 'missing'), 'section')),
            ],
        ];
    }

    /** One section count: every list. */
    public static function count(WhCount $c): array
    {
        $flags = SectionCounts::flags($c->id);
        $found = SectionCounts::scanned($c);
        $moved = SectionCounts::scanned($c, true);

        return [
            'name' => 'Section count · Section '.$c->section?->code.' · '.$c->created_at->toDateString().'.xlsx',
            'sheets' => [
                'Summary' => [['Section', 'Simula', 'Tapos', 'Expected', 'Found', 'Moved', 'Missing'], array_values(array_intersect_key(SectionCounts::row($c), array_flip(['section', 'started', 'time', 'expected', 'found', 'moved', 'missing'])))],
                'Needs office' => array_merge([self::FLAG_HEAD], static::flagRows($flags->where('kind', '!=', 'missing'), 'section')),
                'Missing' => array_merge([self::FLAG_HEAD], static::flagRows($flags->where('kind', 'missing'), 'section')),
                'Moved' => array_merge([['Box', 'Receiver · lugar', 'Dating section', 'Nag-scan', 'Oras']], $moved->map(fn ($m) => [$m['code'], $m['to'], $m['was'], $m['by'], $m['at']])->all()),
                'Found' => array_merge([['Box', 'Receiver · lugar', 'Nag-scan', 'Oras']], $found->map(fn ($m) => [$m['code'], $m['to'], $m['by'], $m['at']])->all()),
            ],
        ];
    }

    /** Boxes not counted anywhere since a date. */
    public static function nowhere(int $warehouseId, Carbon $since): array
    {
        $boxes = SectionCounts::nowhere($warehouseId, $since)->with('container:id,container_no')->orderBy('invoice')->get();
        $name = Warehouse::whereKey($warehouseId)->value('name') ?? 'Warehouse';

        return [
            'name' => 'Hindi nabilang kahit saan · '.$name.' · mula '.$since->toDateString().'.xlsx',
            'sheets' => [
                'Hindi nabilang' => array_merge([['Box', 'Receiver', 'Lugar', 'Container', 'Huling galaw', 'Section']],
                    $boxes->map(fn ($b) => [$b->invoice, $b->receiver_name, trim($b->receiver_city.', '.$b->receiver_province, ', '), $b->container?->container_no, SectionCounts::lastMove($b), $b->whSection?->code ? 'Section '.$b->whSection->code : '(wala)'])->all()),
            ],
        ];
    }

    /** One hub's count. */
    public static function hub(HubCount $c): array
    {
        $flags = SectionCounts::flags($c->id, 'hub');

        return [
            'name' => 'Box count · '.$c->hub?->hub_name.' · '.$c->created_at->toDateString().'.xlsx',
            'sheets' => [
                'Summary' => [['Hub', 'Uri', 'Nagbilang', 'Tapos', 'Expected', 'Counted', 'Missing', 'Needs office'],
                    [$c->hub?->hub_name, HubCounts::scopeText($c), $c->user?->first_name, $c->finished_at?->format('Y-m-d H:i') ?? 'ongoing', $c->expected, $c->found, $c->missing, $c->flagged]],
                'Needs office' => array_merge([self::FLAG_HEAD], static::flagRows($flags->where('kind', '!=', 'missing'), 'hub')),
                'Missing' => array_merge([self::FLAG_HEAD], static::flagRows($flags->where('kind', 'missing'), 'hub')),
            ],
        ];
    }

    /** All hubs this week (Admin → Hub counts). */
    public static function hubs(): array
    {
        $rows = HubCounts::overview();

        return [
            'name' => 'Hub counts · lahat ng hub · '.today()->toDateString().'.xlsx',
            'sheets' => [
                'Hub counts' => array_merge([['Hub', 'Setting', 'Bilangan', 'Huling bilang', 'Expected', 'Counted', 'Missing', 'Needs office (bukas)', 'Paglipat', 'Hub score']],
                    $rows->map(fn ($r) => [$r['hub']->hub_name, HubCounts::MODES[$r['mode']] ?? $r['mode'], $r['text'], $r['last']?->finished_at?->format('Y-m-d'),
                        $r['last']?->expected, $r['last']?->found, $r['last']?->missing, $r['openFlags'], $r['cutover'] ? 'tapos' : 'hindi pa', $r['badge']['text']])->all()),
            ],
        ];
    }
}
