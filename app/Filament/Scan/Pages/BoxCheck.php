<?php

namespace App\Filament\Scan\Pages;

use App\Models\Invoice;
use App\Support\Boxes\BoxCheck as Check;
use App\Support\Boxes\BoxEvents;
use App\Support\ScanModes;
use Filament\Pages\Page;
use Illuminate\Support\Facades\Auth;
use Livewire\Attributes\Locked;

/**
 * Scan app › 🔎 Box check (Part 129, boards 160–160c). Scan one box: the problem, what to do, where it is now,
 * its flow and its history. It only looks. "Tell the office" sends the box and the problem to the office chat.
 */
class BoxCheck extends Page
{
    protected string $view = 'filament.scan.box-check';

    protected static bool $shouldRegisterNavigation = false;

    protected static ?string $slug = 'box-check';

    protected static ?string $title = 'Box check';

    #[Locked]
    public ?array $result = null;

    public bool $history = false;

    #[Locked]
    public bool $told = false;

    public static function canAccess(): bool
    {
        $u = Auth::user();

        return (bool) ($u && ($u->warehouse_id || $u->logistichub_id));
    }

    public function getHeading(): string
    {
        return '';
    }

    public function scanCode(string $code): void
    {
        $code = trim($code);
        if ($code === '') {
            return;
        }
        $this->result = Check::run($code, Auth::user());
        $this->history = false;
        $this->told = false;
        $v = $this->result['verdict'];
        // the office sees every check (Box checks today) and it is in the box history
        if ($this->result['boxId']) {
            BoxEvents::log($this->result['boxId'], 'check', 'Box check: '.$v['title'], ['user' => Auth::user(),
                'result' => ['ok' => 'ok', 'warn' => 'warn', 'bad' => 'bad'][$v['tone']] ?? 'info', 'detail' => $this->result['todo']]);
        }
        $this->dispatch('ds-boxcheck-result', kind: $v['tone']);
        $this->dispatch('ds-voice', text: $v['title']);
    }

    /** Part 129c: clear the result and scan the next box. */
    public function nextBox(): void
    {
        $this->result = null;
        $this->history = false;
        $this->told = false;
        $this->dispatch('ds-scanner', paused: false);
    }

    public function toggleHistory(): void
    {
        $this->history = ! $this->history;
    }

    /** B · the box and the problem, to the office chat of this box. */
    public function tellOffice(): void
    {
        if (! $this->result || ! $this->result['boxId'] || $this->told || ! \App\Support\Chat\Chats::ready()) {
            return;
        }
        $box = Invoice::find($this->result['boxId']);
        if (! $box) {
            return;
        }
        $v = $this->result['verdict'];
        \App\Support\Chat\Chats::send(\App\Support\Chat\Chats::forBox($box), Auth::user(),
            '🔎 Box check · '.$box->invoice.': '.$v['title'].($v['why'] ? ' ('.$v['why'].')' : '').' → '.$this->result['todo']);
        $this->told = true;
    }

    protected function getViewData(): array
    {
        $box = $this->history && ($this->result['boxId'] ?? null) ? Invoice::find($this->result['boxId']) : null;

        return [
            'homeUrl' => ScanApp::getUrl(),
            'scanner' => ScanModes::scanner('scanCode', 1500),
            'timeline' => $box ? BoxEvents::timeline($box)->reverse()->take(40)->values() : collect(),
            'chatOn' => \App\Support\Chat\Chats::ready(),
        ];
    }
}
