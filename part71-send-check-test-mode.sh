#!/usr/bin/env bash
#
# Dispatch System — Part 71: Send check sa Outbox, Test mode sa System status
# Only the files changed in this step; the rest of your project is left as it is.
#
#   cd ~/Desktop/Project/DispatchSystem
#   bash ~/Desktop/Project/part71-send-check-test-mode.sh

set -euo pipefail
[ -f artisan ] || { echo "Run this from inside your DispatchSystem project folder (the one with 'artisan')."; exit 1; }

STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP="../DispatchSystem-backup-$STAMP.tar.gz"
echo "▶ Backing up the project to $BACKUP"
tar -czf "$BACKUP" --exclude=vendor --exclude=node_modules --exclude=storage/logs .

echo "▶ Writing 12 files"

# ---------------------------------------------------------------- app/Filament/Dev/Pages/SystemStatus.php
mkdir -p 'app/Filament/Dev/Pages'
cat > 'app/Filament/Dev/Pages/SystemStatus.php' <<'DISPATCH_FILE_END_0'
<?php

namespace App\Filament\Dev\Pages;

use App\Filament\Dev\Concerns\DevOnly;
use App\Models\DevEvent;
use App\Support\Dev\Dev;
use App\Support\Dev\SystemSwitch;
use BackedEnum;
use Filament\Notifications\Notification;
use Filament\Pages\Page;
use Filament\Support\Icons\Heroicon;
use Illuminate\Support\Facades\Auth;

/** Part 49 (board 91, A): turn the whole system off and on again. */
class SystemStatus extends Page
{
    use DevOnly;

    protected string $view = 'filament.dev.system-status';

    protected static string|BackedEnum|null $navigationIcon = Heroicon::OutlinedPower;

    protected static ?string $navigationLabel = 'System status';

    protected static ?string $title = 'System status';

    protected static ?string $slug = 'status';

    protected static ?int $navigationSort = 1;

    public bool $asking = false;

    public string $when = 'now';

    public string $message = SystemSwitch::MESSAGE;

    public ?string $until = null;

    public string $reason = '';

    public function ask(): void
    {
        $this->asking = true;
    }

    public function cancel(): void
    {
        $this->asking = false;
    }

    public function confirmOff(): void
    {
        $this->validate(['reason' => 'required|string|min:3|max:200', 'message' => 'required|string|max:300', 'until' => 'nullable|date']);
        SystemSwitch::turnOff(Auth::user(), $this->reason, $this->message, $this->until, $this->when === 'after');
        $this->asking = false;
        Notification::make()->title(SystemSwitch::isPending() ? 'Mag-o-off pagkatapos ng mga trip ngayong araw.' : 'Naka-off ang buong system.')->warning()->send();
    }

    public function turnOn(): void
    {
        SystemSwitch::turnOn(Auth::user(), 'Binuksan mula sa Developer panel');
        $this->reason = '';
        Notification::make()->title('Bukas na ulit ang system.')->success()->send();
    }

    /** Part 71 (board 106): Test mode off and on by hand. */
    public bool $askTest = false;

    public bool $realWork = false;

    public function testOff(): void
    {
        if (! $this->realWork) {
            $this->askTest = true;

            return;
        }
        \App\Support\Dev\TestMode::turnOff(Auth::user(), 'Developer › System status');
        $this->askTest = false;
        $this->realWork = false;
        Notification::make()->title('Test mode OFF')->body('Tuloy na ang pagpapadala ng status sa mga consolidator at ng SMS.')->success()->send();
    }

    public function testOn(): void
    {
        \App\Support\Dev\TestMode::turnOn(Auth::user(), 'Developer › System status');
        Notification::make()->title('Test mode ON')->body('Hindi muna nagpapadala ng status at SMS.')->warning()->send();
    }

    protected function getViewData(): array
    {
        $s = SystemSwitch::state();
        $off = SystemSwitch::isOff();

        return [
            'testMode' => \App\Support\Dev\TestMode::on(), 'testSince' => \App\Support\Dev\TestMode::since(), 'holding' => \App\Support\Dev\TestMode::holding(),
            'ready' => Dev::ready(), 'state' => $s, 'off' => $off, 'pending' => ! $off && $s['mode'] === 'pending', 'road' => SystemSwitch::onRoad(),
            'history' => Dev::ready() ? DevEvent::with('user:id,first_name')->where('kind', 'like', 'system_%')->latest('id')->limit(8)->get() : collect(),
        ];
    }
}
DISPATCH_FILE_END_0

# ---------------------------------------------------------------- app/Filament/Pages/ConsolidatorConnections.php
mkdir -p 'app/Filament/Pages'
cat > 'app/Filament/Pages/ConsolidatorConnections.php' <<'DISPATCH_FILE_END_1'
<?php

namespace App\Filament\Pages;

use App\Models\Connectors\ConnectorEvent;
use App\Models\Connectors\ConnectorLink;
use App\Models\Connectors\ConnectorMapping;
use App\Models\Consolidator;
use App\Support\Ai\Ai;
use App\Support\Ai\AiUnavailable;
use App\Support\Connectors\Backfill;
use App\Support\Connectors\Client;
use App\Support\Connectors\Codes;
use App\Support\Connectors\ConnectorError;
use App\Support\Connectors\Recorder;
use App\Support\Connectors\Rules;
use App\Support\Connectors\Sender;
use App\Support\Connectors\Suggest;
use BackedEnum;
use Filament\Notifications\Notification;
use Filament\Pages\Page;
use Filament\Support\Icons\Heroicon;
use Illuminate\Support\Facades\Auth;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Str;
use Livewire\Attributes\Url;
use Throwable;
use UnitEnum;

/**
 * Admin → Settings → Consolidator connections (Part 47, boards 74, 77 and 79).
 * One card per consolidator. Pair with their connector, map our events to their
 * own statuses, set when to send, and watch the Outbox.
 */
class ConsolidatorConnections extends Page
{
    protected string $view = 'filament.pages.consolidator-connections';

    protected static string|UnitEnum|null $navigationGroup = 'Settings';

    protected static string|BackedEnum|null $navigationIcon = Heroicon::OutlinedArrowsRightLeft;

    protected static ?string $navigationLabel = 'Consolidator connections';

    protected static ?string $title = 'Consolidator connections';

    protected static ?string $slug = 'consolidator-connections';

    protected static ?int $navigationSort = 93;

    #[Url]
    public ?int $con = null;

    /** conn · map · rules · outbox */
    #[Url]
    public string $tab = 'conn';

    public string $url = '';

    public string $mode = 'push';

    public string $code = '';

    public string $testBox = '';

    public ?array $testResult = null;

    /** Mapping being edited: key => ['id' => ?int, 'name' => ?string, 'skip' => bool] */
    public array $draft = [];

    public bool $draftChanged = false;

    public ?string $selKey = null;

    public string $statusSearch = '';

    /** Rows for each place (Tarlac, Bacolod…) are hidden until asked. */
    public bool $showPlaces = false;

    /** "Add our standard statuses" (board 85) */
    public bool $stdOpen = false;

    /** code => ours | theirs */
    public array $stdChoice = [];

    public ?string $stdGrant = null;

    /** Backfill (board 79, C): way · container · dates */
    public string $bfMode = 'way';

    public string $bfContainer = '';

    public string $bfFrom = '';

    public string $bfTo = '';

    public bool $bfDelivered = false;

    public ?array $bfPreview = null;

    /** Consolidators switched off in Consolidators (Active) are hidden until asked. */
    public bool $showInactive = false;

    /** Outbox "Why?" answers: event id => text */
    public array $why = [];

    /** @var array<string, bool> */
    public array $rules = [];

    /** Outbox filter */
    public string $filter = 'all';

    public string $boxSearch = '';

    public static function canAccess(): bool
    {
        return (bool) Auth::user()?->hasRole('super_admin');
    }

    public function getSubheading(): ?string
    {
        return 'Our side. One card per consolidator. Their database password is never here: it stays in the connector on their server.';
    }

    public function mount(): void
    {
        $this->con ??= Consolidator::query()->where('is_active', true)->orderBy('company_name')->value('id')
            ?? Consolidator::query()->orderBy('company_name')->value('id');
        $this->rules = Rules::all();
        $this->tab = in_array($this->tab, ['conn', 'map', 'rules', 'outbox'], true) ? $this->tab : 'conn';
        $this->loadCon();
    }

    protected function loadCon(): void
    {
        $link = $this->link();
        $this->url = (string) ($link?->url ?? '');
        $this->mode = $link?->mode ?? 'push';
        $this->code = '';
        $this->testResult = null;
        $this->selKey = null;
        $this->loadDraft();
    }

    public function link(): ?ConnectorLink
    {
        return $this->con ? ConnectorLink::query()->where('consolidator_id', $this->con)->first() : null;
    }

    public function pickCon(int $id): void
    {
        if (! Consolidator::query()->whereKey($id)->exists()) {
            return;
        }
        $this->con = $id;
        $this->loadCon();
    }

    public function toggleInactive(): void
    {
        $this->showInactive = ! $this->showInactive;
    }

    public function setTab(string $tab): void
    {
        $this->tab = in_array($tab, ['conn', 'map', 'rules', 'outbox'], true) ? $tab : 'conn';
    }

    // ---------------------------------------------------------------- Connection

    public function saveConnection(): void
    {
        $this->validate([
            'url' => [$this->mode === 'push' ? 'required' : 'nullable', 'url:https,http', 'max:250'],
            'mode' => ['required', 'in:push,pull'],
        ], [], ['url' => 'connector address']);
        $link = ConnectorLink::query()->firstOrNew(['consolidator_id' => $this->con]);
        $link->fill(['url' => $this->url ? Client::base($this->url) : null, 'mode' => $this->mode])->save();
        $this->url = (string) $link->url;
        Notification::make()->title('Saved')->success()->send();
    }

    public function pair(): void
    {
        $this->validate([
            'url' => ['required', 'url:https,http', 'max:250'],
            'code' => ['required', 'string', 'max:20'],
        ], [], ['url' => 'connector address', 'code' => 'pairing code']);
        $con = Consolidator::query()->findOrFail($this->con);
        try {
            $data = Client::pair($this->url, $this->code);
        } catch (Throwable $e) {
            $this->addError('code', 'Not paired: '.$e->getMessage());

            return;
        }
        $about = $data['connector'] ?? [];
        $link = ConnectorLink::query()->firstOrNew(['consolidator_id' => $con->id]);
        $link->fill([
            'url' => Client::base($this->url),
            'mode' => ($about['mode'] ?? 'push') === 'pull' ? 'pull' : 'push',
            'token' => $data['token'], 'secret' => $data['secret'], 'key_id' => $data['key_id'],
            'connector_name' => $about['name'] ?? null, 'version' => $about['version'] ?? null,
            'location_code' => $about['location_code'] ?? null,
            'state' => 'online', 'last_seen_at' => now(), 'paired_at' => now(), 'paired_by' => Auth::id(),
            'fails' => 0, 'paused_at' => null, 'next_try_at' => null, 'last_error' => null,
        ])->save();
        $this->code = '';
        $this->mode = $link->mode;

        $warn = filled($link->location_code) && (string) $link->location_code !== (string) $con->code
            ? " Their connector says location code {$link->location_code}, but {$con->company_name} is {$con->code} here: fix one of them, or every status is refused."
            : '';
        try {
            Sender::refreshStatuses($link);
            Sender::health($link);
            $this->loadDraft();
            $this->suggestAll(false);
        } catch (Throwable $e) {
            $warn .= ' Their statuses could not be read yet: '.$e->getMessage();
        }
        Notification::make()->title('Paired with '.$con->company_name)
            ->body('Token and secret were exchanged by themselves and kept encrypted.'.$warn.' Next: check the Status mapping and Save.')
            ->{$warn ? 'warning' : 'success'}()->persistent()->send();
        $this->tab = 'map';
    }

    public function revoke(): void
    {
        $link = $this->link();
        if (! $link) {
            return;
        }
        $link->forceFill(['token' => null, 'secret' => null, 'key_id' => null, 'state' => 'setup', 'paired_at' => null])->save();
        ConnectorEvent::query()->where('connector_link_id', $link->id)->whereIn('state', ['hold', 'trip', 'ready', 'retry', 'busy'])
            ->update(['state' => 'cancelled', 'message' => 'Pairing revoked', 'updated_at' => now()]);
        Notification::make()->title('Pairing revoked')->body('Nothing more is sent. Pair again with a new code from their connector.')->warning()->send();
    }

    public function toggleOff(): void
    {
        $link = $this->link();
        if (! $link || ! $link->isPaired()) {
            return;
        }
        $link->forceFill(['state' => $link->state === 'off' ? 'online' : 'off'])->save();
        Notification::make()->title($link->state === 'off' ? 'Sending stopped for this consolidator' : 'Sending again')->success()->send();
    }

    public function checkHealth(): void
    {
        $link = $this->link();
        if (! $link?->isPaired()) {
            return;
        }
        if (! $link->isPush()) {
            Notification::make()->title('Pull mode')->body('Their connector asks us every few minutes. Last time: '.($link->last_seen_at?->diffForHumans() ?? 'never').'.')->info()->send();

            return;
        }
        $h = Sender::health($link);
        $h ? Notification::make()->title('Connector answered')->body('Version '.($h['version'] ?? '?').'.')->success()->send()
            : Notification::make()->title('No answer')->body((string) $link->fresh()->last_error)->danger()->send();
    }

    public function checkBox(): void
    {
        $this->validate(['testBox' => ['required', 'string', 'max:40']], [], ['testBox' => 'box number']);
        $link = $this->link();
        if (! $link?->isPaired() || ! $link->isPush()) {
            $this->addError('testBox', 'Needs a paired connector in push mode.');

            return;
        }
        try {
            $t = (new Client($link))->get('/api/v1/track?'.http_build_query(['invoice' => trim($this->testBox)]));
            $row = $t['rows'][0] ?? null;
            $this->testResult = ($t['found'] ?? false)
                ? ['ok' => true, 'text' => 'Found in their CMS: newest status "'.($row['status'] ?? '—').'" ('.($row['date'] ?? '').'), '.count($t['rows'] ?? []).' rows. Nothing was written.']
                : ['ok' => false, 'text' => 'Box '.trim($this->testBox).' is not in their CMS (yet).'];
        } catch (Throwable $e) {
            $this->testResult = ['ok' => false, 'text' => $e->getMessage()];
        }
    }

    // ---------------------------------------------------------------- Status mapping (board 77)

    protected function loadDraft(): void
    {
        $this->draft = [];
        $this->draftChanged = false;
        $link = $this->link();
        if (! $link) {
            return;
        }
        $names = $this->theirNames();
        foreach ($link->mappings()->get() as $m) {
            $this->draft[$m->key] = ['id' => $m->trackstatus_id ? (int) $m->trackstatus_id : null,
                'name' => $m->trackstatus_id ? ($names[$m->trackstatus_id] ?? $m->status_name) : null, 'skip' => (bool) $m->skip, 'tag' => 'Saved'];
        }
        // what the connector already has (mapped on their side), when nothing is saved here
        foreach ($link->statuses['mapping'] ?? [] as $m) {
            $k = $m['key'] ?? null;
            if ($k && ! isset($this->draft[$k]) && (! empty($m['trackstatus_id']) || ! empty($m['skip']))) {
                $this->draft[$k] = ['id' => ! empty($m['trackstatus_id']) ? (int) $m['trackstatus_id'] : null, 'name' => $names[$m['trackstatus_id'] ?? 0] ?? null,
                    'skip' => (bool) ($m['skip'] ?? false), 'tag' => 'On their side'];
            }
        }
        // Nothing saved yet: show the ✨ suggestions (saved only with Save).
        if (! $link->mappings()->exists() && $this->theirStatuses()) {
            $this->suggestAll(false);
        }
    }

    /** @return list<array{id: int, name: string, code: ?string, branch_id: ?int, active: bool}> */
    public function theirStatuses(): array
    {
        $s = $this->link()?->statuses ?? [];
        $ph = $s['ph_branch_id'] ?? null;

        return collect($s['list'] ?? [])->filter(fn ($x) => ($x['active'] ?? true) && ($ph === null || $x['branch_id'] === null || (int) $x['branch_id'] === (int) $ph))
            ->sortBy('id')->values()->all();
    }

    /** @return array<int, string> */
    protected function theirNames(): array
    {
        return collect($this->link()?->statuses['list'] ?? [])->mapWithKeys(fn ($x) => [(int) $x['id'] => (string) $x['name']])->all();
    }

    public function refreshStatuses(): void
    {
        $link = $this->link();
        if (! $link?->isPaired() || ! $link->isPush()) {
            return;
        }
        try {
            $n = count(Sender::refreshStatuses($link));
            Notification::make()->title("Read $n statuses from their CMS")->success()->send();
        } catch (Throwable $e) {
            Notification::make()->title('Could not read their statuses')->body($e->getMessage())->danger()->send();
        }
    }

    public function selectRow(string $key): void
    {
        $this->selKey = $key;
        $this->statusSearch = '';
    }

    public function pickStatus(int $id): void
    {
        if (! $this->selKey) {
            return;
        }
        $name = $this->theirNames()[$id] ?? null;
        if ($name === null) {
            return;
        }
        $this->draft[$this->selKey] = ['id' => $id, 'name' => $name, 'skip' => false, 'tag' => 'Changed'];
        $this->draftChanged = true;
        $this->selKey = $this->nextEmpty($this->selKey);
    }

    public function skipRow(): void
    {
        if ($this->selKey) {
            $this->draft[$this->selKey] = ['id' => null, 'name' => null, 'skip' => true, 'tag' => 'Changed'];
            $this->draftChanged = true;
        }
    }

    public function clearRow(): void
    {
        if ($this->selKey) {
            unset($this->draft[$this->selKey]);
            $this->draftChanged = true;
        }
    }

    /** ✨ Fill every empty row with its best match (not saved until Save). */
    public function suggestAll(bool $notify = true): void
    {
        $list = $this->theirStatuses();
        $n = 0;
        foreach (Codes::rows() as $r) {
            if (isset($this->draft[$r['key']])) {
                continue;
            }
            $best = Suggest::for($r['code'], $r['place'], $list)[0] ?? null;
            // a place row is only worth its own line when the place name is in their status
            if ($best && ($r['place'] === null || str_contains(Str::lower($best['name']), Str::lower((string) $r['place'])))) {
                $this->draft[$r['key']] = ['id' => $best['id'], 'name' => $best['name'], 'skip' => false, 'tag' => 'Suggested'];
                $n++;
            }
        }
        $this->draftChanged = $this->draftChanged || $n > 0;
        $notify && Notification::make()->title($n ? "$n suggestions: check them, then Save" : 'No new suggestions')->info()->send();
    }

    /** ✓ Accept all suggestions: fill the empty rows with the best match (saved with Save). */
    public function acceptAll(): void
    {
        $this->suggestAll(false);
        foreach ($this->draft as $k => $d) {
            if (($d['tag'] ?? '') === 'Suggested') {
                $this->draft[$k]['tag'] = 'Accepted';
                $this->draftChanged = true;
            }
        }
        $left = collect(Codes::rows())->whereNull('place')->reject(fn ($r) => isset($this->draft[$r['key']]))->count();
        Notification::make()->title('Suggestions accepted')
            ->body(($left ? "$left rows still need their status (or use ＋ Add our standard statuses). " : '').'Press Save mapping to keep them.')->success()->send();
    }

    /** ✨ Suggest with AI (Settings → AI → Status mapping with AI): fills the empty main rows. */
    public function aiSuggest(): void
    {
        $list = $this->theirStatuses();
        $empty = collect(Codes::rows())->whereNull('place')->reject(fn ($r) => isset($this->draft[$r['key']]) || $r['code'] === 'ds.correction');
        if ($empty->isEmpty() || ! $list) {
            Notification::make()->title('Nothing to suggest: every main row has a status')->info()->send();

            return;
        }
        $ours = $empty->map(fn ($r) => $r['code'].' = '.$r['label'])->implode("\n");
        $theirs = collect($list)->map(fn ($s) => '#'.$s['id'].' '.$s['name'])->implode("\n");
        try {
            $ans = Ai::json('conn_map', 'You map the events of a delivery company (Dispatch System, in the Philippines) to the tracking statuses of a balikbayan box consolidator. '
                .'For each of our events pick the ONE status of theirs that their customer should see, or null when none fits. Use only the ids given. '
                .'A 2nd or 3rd try must only get a status that says 2nd or 3rd. Answer as {"ds.code": id or null}.',
                "Our events:\n$ours\n\nTheir statuses (Philippines, active):\n$theirs", 'fast', 800);
        } catch (AiUnavailable $e) {
            Notification::make()->title('AI not available')->body($e->getMessage())->warning()->send();

            return;
        }
        $names = $this->theirNames();
        $n = 0;
        foreach ($empty as $r) {
            $id = $ans[$r['code']] ?? null;
            if (is_numeric($id) && isset($names[(int) $id])) {
                $this->draft[$r['key']] = ['id' => (int) $id, 'name' => $names[(int) $id], 'skip' => false, 'tag' => 'AI'];
                $n++;
            }
        }
        $this->draftChanged = $this->draftChanged || $n > 0;
        Notification::make()->title($n ? "AI filled $n rows: check them, then Save" : 'The AI found nothing that fits')->success()->send();
    }

    public function togglePlaces(): void
    {
        $this->showPlaces = ! $this->showPlaces;
    }

    // ---------------------------------------------------------------- ＋ Add our standard statuses (board 85)

    /**
     * One row per event: the standard name, theirs that is exactly the same, or their
     * similar one (used by default, so their customers keep seeing what they know).
     *
     * @return list<array{code: string, label: string, name: string, exact: ?array, similar: ?array, choice: string}>
     */
    public function standardRows(): array
    {
        $list = $this->theirStatuses();
        $byName = collect($list)->keyBy(fn ($s) => mb_strtolower(trim($s['name'])));
        $rows = [];
        foreach (Codes::STANDARD as $code => $name) {
            if ($code === 'ds.delivered_damaged' || $code === 'ds.back_to_hub.3') {
                continue; // follow Delivered and back to hub (2nd)
            }
            $exact = $byName->get(mb_strtolower($name));
            $now = $this->draft[$code] ?? null;
            $similar = $exact ? null : (($now && $now['id'] && ! $now['skip']) ? ['id' => $now['id'], 'name' => $now['name']] : (Suggest::for($code, null, $list)[0] ?? null));
            $choice = $exact ? 'exact' : ($this->stdChoice[$code] ?? ($similar ? 'theirs' : 'ours'));
            $rows[] = ['code' => $code, 'label' => Codes::label($code), 'name' => $name, 'exact' => $exact, 'similar' => $similar, 'choice' => $choice];
        }

        return $rows;
    }

    public function openStandard(): void
    {
        $this->stdOpen = ! $this->stdOpen;
        $this->stdGrant = null;
    }

    public function setStd(string $code, string $choice): void
    {
        if (isset(Codes::STANDARD[$code]) && in_array($choice, ['ours', 'theirs'], true)) {
            $this->stdChoice[$code] = $choice;
        }
    }

    public function addStandard(): void
    {
        $link = $this->link();
        if (! $link?->isPaired() || ! $link->isPush()) {
            Notification::make()->title('Needs a paired connector in push mode')->danger()->send();

            return;
        }
        $rows = $this->standardRows();
        $send = collect($rows)->where('choice', 'ours')->map(fn ($r) => ['name' => $r['name'], 'key' => $r['code']])->unique('name')->values()->all();
        $ids = [];
        $off = [];
        if ($send) {
            try {
                $res = (new Client($link))->send('POST', '/api/v1/statuses', [
                    'statuses' => $send, 'by' => array_filter(['name' => Auth::user()?->full_name, 'role' => Auth::user() ? Recorder::role(Auth::user()) : null]),
                ]);
            } catch (ConnectorError $e) {
                if ($e->getCode() === 404) {
                    Notification::make()->title('Update their connector first')->body('Their connector is older than 2.6 (C9) and cannot add statuses yet. Nothing was changed.')->warning()->persistent()->send();
                } elseif ($e->getCode() === 403) {
                    $this->stdGrant = (string) ($e->answer['grant'] ?? '');
                    Notification::make()->title('Their connector may not add statuses yet')->body($e->getMessage())->warning()->send();
                } else {
                    Notification::make()->title('Not added')->body($e->getMessage())->danger()->send();
                }

                return;
            } catch (Throwable $e) {
                Notification::make()->title('Not added')->body($e->getMessage())->danger()->send();

                return;
            }
            foreach ($res['statuses'] ?? [] as $s) {
                if (($s['result'] ?? '') === 'exists_off') {
                    $off[] = '#'.$s['id'].' '.$s['name'];
                } else {
                    $ids[mb_strtolower($s['name'])] = ['id' => (int) $s['id'], 'name' => $s['name'], 'added' => ($s['result'] ?? '') === 'added'];
                }
            }
        }
        try {
            Sender::refreshStatuses($link);
        } catch (Throwable) {
            // the ids from the answer are enough
        }

        // fill the mapping: ours, theirs or exactly the same
        $added = 0;
        foreach ($rows as $r) {
            $pick = match ($r['choice']) {
                'exact' => $r['exact'],
                'theirs' => $r['similar'],
                default => $ids[mb_strtolower($r['name'])] ?? null,
            };
            if (! $pick) {
                continue;
            }
            $added += ($pick['added'] ?? false) ? 1 : 0;
            $codes = match ($r['code']) {
                'ds.delivered' => ['ds.delivered', 'ds.delivered_damaged'],
                'ds.back_to_hub.2' => ['ds.back_to_hub.2', 'ds.back_to_hub.3'],
                default => [$r['code']],
            };
            foreach ($codes as $c) {
                $this->draft[$c] = ['id' => (int) $pick['id'], 'name' => $pick['name'], 'skip' => false, 'tag' => 'Standard'];
            }
        }
        $this->draftChanged = true;
        $this->stdOpen = false;
        $this->stdGrant = null;
        $this->saveMapping();
        $n = collect($ids)->where('added', true)->count();
        Notification::make()->title($n ? "Added $n statuses in their CMS and mapped everything" : 'Mapped to their statuses (nothing new was needed)')
            ->body($off ? 'Turned off in their CMS, so not used: '.implode(', ', $off).'. Turn it on there, or pick another.' : 'Their old statuses and the old rows of every box were not changed.')
            ->success()->persistent()->send();
    }

    public function clearAll(): void
    {
        $this->draft = [];
        $this->draftChanged = true;
    }

    public function saveMapping(): void
    {
        $link = $this->link();
        if (! $link) {
            return;
        }
        $known = collect(Codes::rows())->pluck('key')->all();
        DB::transaction(function () use ($link, $known) {
            ConnectorMapping::query()->where('connector_link_id', $link->id)->delete();
            foreach ($this->draft as $key => $d) {
                if (! in_array($key, $known, true) || (! $d['skip'] && ! $d['id'])) {
                    continue;
                }
                ConnectorMapping::query()->create(['connector_link_id' => $link->id, 'key' => $key,
                    'trackstatus_id' => $d['skip'] ? null : $d['id'], 'status_name' => $d['skip'] ? null : $d['name'], 'skip' => (bool) $d['skip']]);
            }
        });
        $text = 'Saved here.';
        if ($link->isPaired() && $link->isPush()) {
            try {
                $r = Sender::pushMapping($link);
                $text = "Saved here and on their connector ({$r['saved']} rows). ".($r['retried'] ? "{$r['retried']} statuses that waited for a mapping were written now." : '');
            } catch (Throwable $e) {
                Notification::make()->title('Saved here, but their connector did not take it')->body($e->getMessage())->danger()->persistent()->send();
                $this->loadDraft();

                return;
            }
        } elseif (! $link->isPush()) {
            $text = 'Saved here. Pull mode: set the same on their connector (Admin → Status mapping), it cannot be sent from here.';
        }
        $this->loadDraft();
        Notification::make()->title('Mapping saved')->body($text)->success()->send();
    }

    protected function nextEmpty(string $after): ?string
    {
        $keys = collect(Codes::rows())->pluck('key')->all();
        $i = array_search($after, $keys, true);
        foreach (array_slice($keys, $i === false ? 0 : $i + 1) as $k) {
            if (! isset($this->draft[$k])) {
                return $k;
            }
        }

        return null;
    }

    // ---------------------------------------------------------------- Rules

    public function toggleRule(string $key): void
    {
        if (array_key_exists($key, Rules::ALL)) {
            $this->rules[$key] = ! ($this->rules[$key] ?? false);
            Rules::save($this->rules);
            $this->rules = Rules::all();
        }
    }

    // ---------------------------------------------------------------- Outbox (board 79)

    public function setFilter(string $f): void
    {
        $this->filter = $f;
    }

    public function sendNow(): void
    {
        $link = $this->link();
        if (! $link?->isPaired()) {
            return;
        }
        $r = Sender::sendNow($link);
        $r['error']
            ? Notification::make()->title('Not sent')->body($r['error'].' · They wait in the Outbox and go by themselves later.')->danger()->send()
            : Notification::make()->title($link->isPush() ? "Sent {$r['sent']} · {$r['saved']} saved in their CMS" : 'Ready for their connector (pull)')->success()->send();
    }

    /** Part 71: the person ticked that the scans are real work (needed to turn Test mode off). */
    public bool $realWork = false;

    public bool $askTestOff = false;

    /** Part 71 (board 107): fix what the app can fix, then send what is due now. */
    public function fixAndSend(): void
    {
        $link = $this->link();
        if (! $link?->isPaired()) {
            return;
        }
        if (\App\Support\Dev\TestMode::on() && ! $this->realWork) {
            $this->askTestOff = true; // the tick comes first

            return;
        }
        $r = \App\Support\Connectors\SendCheck::fixAndSend($link, Auth::user(), $this->realWork);
        $this->askTestOff = false;
        $this->realWork = false;
        $this->lastFix = $r;
        $line = collect($r['done'])->push($link->isPush() ? "{$r['sent']} sent, {$r['saved']} saved in their CMS" : 'ready for their connector (pull)')->join(' · ');
        $r['error']
            ? Notification::make()->title('Hindi pa naipadala lahat')->body(($r['done'] ? collect($r['done'])->join(' · ').' · ' : '').$r['error'])->warning()->send()
            : Notification::make()->title('Naipadala')->body($line)->success()->send();
    }

    public function cancelTestOff(): void
    {
        $this->askTestOff = false;
        $this->realWork = false;
    }

    /** @var array<string, mixed>|null the last result of Ayusin at i-send ngayon */
    public ?array $lastFix = null;

    public function tryNow(): void
    {
        $link = $this->link();
        if (! $link?->isPaired()) {
            return;
        }
        $link->forceFill(['next_try_at' => null])->save();
        if ($link->isPush() && ! Sender::health($link)) {
            Notification::make()->title('Still no answer')->body((string) $link->fresh()->last_error)->danger()->send();

            return;
        }
        $this->sendNow();
    }

    public function resendFailed(): void
    {
        $link = $this->link();
        if ($link) {
            $n = Sender::resendFailed($link);
            Notification::make()->title("$n statuses will be sent again")->success()->send();
            $link->isPush() && $n && $this->sendNow();
        }
    }

    /** "Why?" on a waiting, refused or not-found status (Settings → AI → Outbox: why is it waiting?). */
    public function askWhy(int $id): void
    {
        $link = $this->link();
        $e = ConnectorEvent::query()->where('connector_link_id', $link?->id)->find($id);
        if (! $e) {
            return;
        }
        $facts = [
            'status' => $e->label, 'box' => $e->invoice, 'state' => $e->state, 'connector_answer' => $e->message, 'tries' => $e->tries,
            'made' => $e->created_at?->toDateTimeString(), 'sends_at' => Sender::sendsAt($e)?->toDateTimeString(), 'happened_at' => $e->happened_at?->toDateTimeString(),
            'connector' => ['state' => $link->state, 'last_error' => $link->last_error, 'last_seen' => $link->last_seen_at?->diffForHumans(), 'mode' => $link->mode],
            'mapped' => ConnectorMapping::query()->where('connector_link_id', $link->id)->whereIn('key', [Codes::key($e->code, $e->place), $e->code])->exists(),
            'backfill' => $e->priority === Backfill::PRIORITY, 'manual' => $e->manual,
        ];
        try {
            $this->why[$id] = Ai::text('conn_why', 'You explain to office staff of a delivery company, in 2 or 3 short plain sentences, why a box status sent to a consolidator\'s connector is waiting, refused or not found, and what to do next. '
                .'Facts: a 10-minute hold lets mistakes be cancelled; "not_found" means the box is not in their CMS yet and the connector tries again every 10 minutes for 7 days; "needs_mapping" means map the status in Status mapping; '
                .'a paused or offline connector is tried again by itself; nothing is lost. Do not invent facts.', json_encode($facts, JSON_UNESCAPED_SLASHES), 'fast', 250);
        } catch (AiUnavailable $ex) {
            $this->why[$id] = $ex->getMessage();
        }
    }

    public function rowAction(int $id): void
    {
        $e = ConnectorEvent::query()->where('connector_link_id', $this->link()?->id)->find($id);
        if (! $e) {
            return;
        }
        if (in_array($e->state, ['hold', 'trip', 'ready'], true)) {
            $e->update(['state' => 'cancelled', 'message' => 'Cancelled by '.Auth::user()?->full_name.' before sending']);
            Notification::make()->title('Cancelled before sending: their CMS never sees it')->success()->send();
        } elseif ($e->state === 'needs_mapping') {
            $this->tab = 'map';
            $this->selKey = Codes::key($e->code, $e->place);
            if (! collect(Codes::rows())->contains('key', $this->selKey)) {
                $this->selKey = $e->code;
            }
            $this->showPlaces = $this->showPlaces || $this->selKey !== $e->code;
        } elseif ($e->state === 'saved' && ! $e->corrects && ! $e->undone_by) {
            $u = Recorder::undo($e, Auth::user(), 'Undone in Outbox by '.Auth::user()?->full_name);
            Notification::make()->title($u ? 'Undo made: it goes first' : 'Nothing to undo')->success()->send();
        } elseif (in_array($e->state, ['failed', 'retry', 'busy', 'not_found', 'refused'], true)) {
            $e->update(['state' => 'ready', 'next_try_at' => null]);
            Notification::make()->title('It will be sent again')->success()->send();
        }
    }

    // ---------------------------------------------------------------- Backfill (board 79, C)

    public function bfPick(string $mode): void
    {
        $this->bfMode = in_array($mode, ['way', 'container', 'dates'], true) ? $mode : 'way';
        $this->bfPreview = null;
    }

    public function previewBackfill(): void
    {
        $link = $this->link();
        if (! $link?->isPaired()) {
            return;
        }
        if ($this->bfMode === 'container' && trim($this->bfContainer) === '') {
            $this->addError('bfContainer', 'Type the container number.');

            return;
        }
        $this->bfPreview = Backfill::preview($link, $this->bfMode, $this->bfContainer, $this->bfFrom ?: null, $this->bfTo ?: null, $this->bfDelivered);
    }

    public function startBackfill(): void
    {
        $link = $this->link();
        if (! $link?->isPaired()) {
            return;
        }
        $n = Backfill::start($link, $this->bfMode, $this->bfContainer, $this->bfFrom ?: null, $this->bfTo ?: null, $this->bfDelivered);
        $this->bfPreview = null;
        Notification::make()->title($n ? "Backfill started: $n statuses" : 'Nothing to send: their history is already there')
            ->body($n ? 'Sent slowly ('.Backfill::PER_MINUTE.' a minute) after the live statuses, oldest first, with their real dates.'.(Rules::on('night') ? ' Only at night (10 PM – 5 AM).' : '') : null)
            ->success()->send();
    }

    public function cancelBackfill(): void
    {
        $link = $this->link();
        if ($link) {
            $n = ConnectorEvent::query()->where('connector_link_id', $link->id)->where('priority', Backfill::PRIORITY)->whereIn('state', ['ready', 'retry', 'busy'])
                ->update(['state' => 'cancelled', 'message' => 'Backfill stopped', 'updated_at' => now()]);
            Notification::make()->title("Backfill stopped: $n statuses will not be sent")->success()->send();
        }
    }

    // ---------------------------------------------------------------- view

    protected function getViewData(): array
    {
        $all = Consolidator::query()->orderBy('company_name')->get(['id', 'company_name', 'code', 'is_active']);
        $links = ConnectorLink::query()->get()->keyBy('consolidator_id');
        // Active ones; an inactive one still paired stays in view (so it can be revoked); the picked one too
        $shown = fn ($c) => $c->is_active || $links->get($c->id)?->isPaired() || $c->id === $this->con;
        $hidden = $all->reject($shown)->count();
        $cons = $this->showInactive ? $all : $all->filter($shown)->values();
        $counts = ConnectorEvent::query()->selectRaw("connector_link_id as l,
                sum(case when state = 'saved' and updated_at >= ? then 1 else 0 end) as today,
                sum(case when state = 'hold' then 1 else 0 end) as hold,
                sum(case when state in ('ready','retry','busy','trip') then 1 else 0 end) as waiting,
                sum(case when state = 'needs_mapping' then 1 else 0 end) as map", [today()])
            ->groupBy('connector_link_id')->get()->keyBy('l');

        $link = $this->link();
        $con = $cons->firstWhere('id', $this->con);

        return [
            'cards' => $cons->map(function ($c) use ($links, $counts) {
                $l = $links->get($c->id);
                $n = $l ? $counts->get($l->id) : null;

                return ['id' => $c->id, 'code' => $c->code, 'name' => $c->company_name, 'link' => $l, 'active' => (bool) $c->is_active,
                    'state' => $l ? ($l->isPaired() ? $l->stateLabel() : 'Setup') : 'No connector',
                    'sub' => $l ? ($l->isPaired() ? trim(($l->version ? 'Connector '.$l->version.' · ' : '').$l->mode.($l->url ? ' · '.parse_url($l->url, PHP_URL_HOST) : '')) : 'Not paired yet') : 'not connected yet',
                    'nums' => [
                        [(int) ($n->today ?? 0), 'sent today', ''],
                        [(int) ($n->hold ?? 0), 'in hold', ''],
                        [(int) ($n->waiting ?? 0), 'waiting', ($n->waiting ?? 0) > 0 && in_array($l?->state, ['paused', 'offline'], true) ? 'is-warn' : ''],
                        [(int) ($n->map ?? 0), 'need map', ($n->map ?? 0) > 0 ? 'is-bad' : ''],
                    ]];
            }),
            'cur' => $con ?? $all->firstWhere('id', $this->con),
            'hiddenInactive' => $hidden,
            'link' => $link,
            'needs' => $link ? (int) ($counts->get($link->id)->map ?? 0) : 0,
            'aiMap' => Ai::switchedOn('conn_map'),
            'aiWhy' => Ai::switchedOn('conn_why'),
            'scheduleOk' => (int) \Illuminate\Support\Facades\Cache::get('connectors.schedule.seen', 0) > time() - 600,
            // Part 71: Send check (Outbox)
            'check' => $this->tab === 'outbox' && $link?->isPaired() ? \App\Support\Connectors\SendCheck::rows($link) : [],
            'testMode' => \App\Support\Dev\TestMode::on(), 'holding' => $this->tab === 'outbox' ? \App\Support\Dev\TestMode::holding() : ['links' => 0, 'hold' => 0, 'waiting' => 0],
        ] + match ($this->tab) {
            'map' => $this->mapView($link),
            'outbox' => $this->outboxView($link),
            default => [],
        };
    }

    protected function mapView(?ConnectorLink $link): array
    {
        $list = $this->theirStatuses();
        $rows = collect(Codes::rows())->map(function ($r) {
            $d = $this->draft[$r['key']] ?? null;

            return $r + ['their' => $d ? ($d['skip'] ? 'Don\'t send' : '#'.$d['id'].' '.$d['name']) : null,
                'tag' => $d['tag'] ?? ($r['place'] ? 'Uses "any place"' : ($r['code'] === 'ds.correction' ? 'Optional' : 'Needs mapping')), 'skip' => $d['skip'] ?? false, 'set' => (bool) $d];
        });
        $sel = $this->selKey ? $rows->firstWhere('key', $this->selKey) : null;
        $placeCount = $rows->whereNotNull('place')->count();
        $placesSet = $rows->whereNotNull('place')->where('set', true)->count();
        if (! $this->showPlaces) {
            $rows = $rows->filter(fn ($r) => $r['place'] === null || $r['set'] || $r['key'] === $this->selKey);
        }
        $q = Str::lower(trim($this->statusSearch));

        return [
            'groups' => $rows->groupBy('group'),
            'sel' => $sel,
            'suggest' => $sel ? collect(Suggest::for($sel['code'], $sel['place'], $list))->map(fn ($s) => $s + ['pct' => Suggest::percent($s['score'])]) : collect(),
            'statuses' => collect($list)->filter(fn ($s) => $q === '' || str_contains(Str::lower($s['name']), $q) || (string) $s['id'] === $q),
            'nMapped' => collect($this->draft)->filter(fn ($d) => $d['id'] && ! $d['skip'])->count(),
            'nSkip' => collect($this->draft)->where('skip', true)->count(),
            'nEmpty' => $rows->whereNull('place')->where('set', false)->where('code', '!=', 'ds.correction')->count(),
            'placeCount' => $placeCount, 'placesSet' => $placesSet,
            'std' => $this->stdOpen ? $this->standardRows() : [],
        ];
    }

    protected function outboxView(?ConnectorLink $link): array
    {
        if (! $link) {
            return ['rows' => collect(), 'filters' => [], 'bfWaiting' => 0];
        }
        $base = ConnectorEvent::query()->where('connector_link_id', $link->id)->where('created_at', '>=', now()->subDays(7));
        $groups = [
            'all' => ['All', null],
            'hold' => ['In hold', ['hold', 'trip']],
            'waiting' => ['Waiting', ['ready', 'not_found', 'sent']],
            'retry' => ['Will retry', ['retry', 'busy', 'failed']],
            'map' => ['Needs mapping', ['needs_mapping']],
            'sent' => ['Saved', ['saved']],
            'skipped' => ['Skipped', ['skipped', 'refused', 'cancelled']],
        ];
        $byState = (clone $base)->selectRaw('state, count(*) as n')->groupBy('state')->pluck('n', 'state');
        $filters = collect($groups)->map(fn ($g, $k) => ['k' => $k, 't' => $g[0], 'n' => $g[1] ? $byState->only($g[1])->sum() : $byState->sum()]);
        $states = $groups[$this->filter][1] ?? null;
        $box = trim($this->boxSearch);
        $rows = (clone $base)
            ->when($states, fn ($q) => $q->whereIn('state', $states))
            ->when($box !== '', fn ($q) => $q->where('invoice', 'like', '%'.$box.'%'))
            ->orderByRaw("case when state in ('hold','trip','ready','retry','busy') then 0 else 1 end")
            ->orderBy('priority')->orderByDesc('id')->limit(150)->get();
        $names = $this->theirNames();

        return [
            'bfWaiting' => Backfill::waiting($link),
            'filters' => $filters->values(),
            'rows' => $rows->map(fn (ConnectorEvent $e) => [
                'id' => $e->id, 'at' => $e->created_at, 'box' => $e->invoice, 'ev' => ($e->corrects ? 'Undo → ' : '').$e->label,
                'their' => $e->trackstatus_id ? '#'.$e->trackstatus_id.' '.($names[$e->trackstatus_id] ?? '') : ($e->state === 'needs_mapping' ? '— not mapped —' : ''),
                'who' => implode(' · ', array_filter([$e->payload['by']['name'] ?? null, $e->payload['by']['role'] ?? null, filled($e->payload['trip'] ?? null) ? 'Trip '.$e->payload['trip'] : null, $e->manual ? 'manual' : null])),
                'state' => $e->state, 'sends' => Sender::sendsAt($e), 'msg' => $e->message, 'row' => $e->row_id, 'ms' => $e->took_ms,
                'prio' => $e->priority === 1, 'undone' => (bool) $e->undone_by, 'undo' => (bool) $e->corrects,
            ]),
        ];
    }
}
DISPATCH_FILE_END_1

# ---------------------------------------------------------------- app/Models/Connectors/ConnectorLink.php
mkdir -p 'app/Models/Connectors'
cat > 'app/Models/Connectors/ConnectorLink.php' <<'DISPATCH_FILE_END_2'
<?php

namespace App\Models\Connectors;

use App\Models\Consolidator;
use Illuminate\Database\Eloquent\Model;
use Illuminate\Database\Eloquent\Relations\BelongsTo;
use Illuminate\Database\Eloquent\Relations\HasMany;

/**
 * One consolidator's connector (Part 47). The token and secret come from the
 * pairing and are kept encrypted; they are never shown again.
 */
class ConnectorLink extends Model
{
    protected $guarded = ['id'];

    protected $hidden = ['token', 'secret'];

    protected function casts(): array
    {
        return [
            'token' => 'encrypted',
            'secret' => 'encrypted',
            'health' => 'array',
            'statuses' => 'array',
            'statuses_at' => 'datetime',
            'last_seen_at' => 'datetime',
            'last_results_at' => 'datetime',
            'paused_at' => 'datetime',
            'next_try_at' => 'datetime',
            'mailed_at' => 'datetime',
            'paired_at' => 'datetime',
        ];
    }

    protected static function booted(): void
    {
        static::saved(fn () => \App\Support\Connectors\Recorder::forgetLinks());
        static::deleted(fn () => \App\Support\Connectors\Recorder::forgetLinks());
    }

    public function consolidator(): BelongsTo
    {
        return $this->belongsTo(Consolidator::class);
    }

    public function mappings(): HasMany
    {
        return $this->hasMany(ConnectorMapping::class);
    }

    public function events(): HasMany
    {
        return $this->hasMany(ConnectorEvent::class);
    }

    /** Part 71: the consolidator's name for messages. */
    public function consolidatorName(): string
    {
        return (string) ($this->consolidator?->company_name ?? 'the consolidator');
    }

    public function isPaired(): bool
    {
        return filled($this->key_id) && filled($this->secret);
    }

    public function isPush(): bool
    {
        return $this->mode !== 'pull';
    }

    /** Shown on the cards: Online, Offline, Paused, Setup, Off. */
    public function stateLabel(): string
    {
        return match ($this->state) {
            'online' => 'Online',
            'offline' => 'Offline',
            'paused' => 'Paused',
            'off' => 'Off',
            default => $this->isPaired() ? 'Paired' : 'Setup',
        };
    }
}
DISPATCH_FILE_END_2

# ---------------------------------------------------------------- app/Support/Connectors/SendCheck.php
mkdir -p 'app/Support/Connectors'
cat > 'app/Support/Connectors/SendCheck.php' <<'DISPATCH_FILE_END_3'
<?php

namespace App\Support\Connectors;

use App\Models\Connectors\ConnectorEvent;
use App\Models\Connectors\ConnectorLink;
use App\Models\User;
use App\Support\Dev\SystemSwitch;
use App\Support\Dev\TestMode;
use Illuminate\Support\Facades\Cache;

/**
 * Part 71 (board 107): "Why is it not sent?" One row per reason, each ok / bad / warn with what to do,
 * and one button that fixes what the app can fix and sends what is due now.
 */
class SendCheck
{
    /** Seconds since the scheduler last ran (any minute, even in Test mode), or null when it never did. */
    public static function schedulerAge(): ?int
    {
        $seen = max((int) Cache::get('schedule.seen', 0), (int) Cache::get('connectors.schedule.seen', 0));

        return $seen ? max(0, time() - $seen) : null;
    }

    /** @return list<array{key: string, name: string, state: string, now: string, why: string, fix: ?string}> */
    public static function rows(ConnectorLink $link): array
    {
        $age = static::schedulerAge();
        $test = TestMode::on();
        $hold = ConnectorEvent::where('connector_link_id', $link->id)->where('state', 'hold')->count();
        $map = ConnectorEvent::where('connector_link_id', $link->id)->where('state', 'needs_mapping')->count();
        $seen = $link->last_seen_at;
        $rows = [];
        $rows[] = SystemSwitch::isOff()
            ? ['key' => 'sys', 'name' => 'System switch', 'state' => 'bad', 'now' => 'OFF', 'why' => 'Naka-off ang buong system: walang nagpapadala. Buksan sa Dev › System status.', 'fix' => null]
            : ['key' => 'sys', 'name' => 'System switch', 'state' => 'ok', 'now' => 'ON', 'why' => 'Bukas ang system.', 'fix' => null];
        $rows[] = $test
            ? ['key' => 'test', 'name' => 'Test mode', 'state' => 'bad', 'now' => 'ON'.(TestMode::since() ? ' · since '.\Illuminate\Support\Carbon::parse(TestMode::since())->format('M j, g:i A') : ''),
                'why' => 'Habang naka-Test mode, hindi nagpapadala ang scheduler, para hindi makarating ang test data sa CMS nila.', 'fix' => 'test']
            : ['key' => 'test', 'name' => 'Test mode', 'state' => 'ok', 'now' => 'OFF', 'why' => 'Totoong trabaho: tuloy ang pagpapadala.', 'fix' => null];
        $rows[] = $age !== null && $age <= 600
            ? ['key' => 'cron', 'name' => 'Scheduler (cron)', 'state' => 'ok', 'now' => 'Huling takbo: '.($age < 90 ? 'ngayon lang' : intdiv($age, 60).' min ago'), 'why' => 'Tumatakbo bawat minuto.', 'fix' => null]
            : ['key' => 'cron', 'name' => 'Scheduler (cron)', 'state' => 'warn', 'now' => $age === null ? 'Huling takbo: hindi pa tumatakbo' : 'Huling takbo: '.static::ago($age),
                'why' => 'Walang nagpapatakbo ng schedule:run bawat minuto, kaya hindi kusa ang pagpapadala. Idagdag sa Plesk (linya sa ibaba). Gumagana pa rin ang button.', 'fix' => 'cron'];
        $rows[] = $link->isPaired()
            ? ['key' => 'pair', 'name' => 'Paired', 'state' => 'ok', 'now' => $link->paired_at ? 'Since '.$link->paired_at->format('M j, g:i A') : 'Yes', 'why' => 'May token: nakakausap ang connector nila.', 'fix' => null]
            : ['key' => 'pair', 'name' => 'Paired', 'state' => 'bad', 'now' => 'Not paired', 'why' => 'Mag-Pair muna sa Connection tab, gamit ang pairing code nila.', 'fix' => null];
        $rows[] = match (true) {
            $link->state === 'off' => ['key' => 'conn', 'name' => 'Connection', 'state' => 'bad', 'now' => 'Off', 'why' => 'Pinatigil ang pagpapadala sa '.$link->consolidatorName().'. Buksan ulit sa Connection tab kung tapos na ang dahilan.', 'fix' => null],
            in_array($link->state, ['paused', 'offline'], true) => ['key' => 'conn', 'name' => 'Connection', 'state' => 'bad', 'now' => $link->state === 'paused' ? 'Paused' : 'Offline',
                'why' => 'Hindi sumagot ang connector nila ('.($link->last_error ?: 'walang sagot').'). Susubukan ulit ng button.', 'fix' => 'retry'],
            default => ['key' => 'conn', 'name' => 'Connection', 'state' => 'ok', 'now' => 'Running', 'why' => 'Bukas ang pagpapadala.', 'fix' => null],
        };
        $rows[] = ! $link->isPush()
            ? ['key' => 'health', 'name' => 'Their connector', 'state' => $seen && $seen->gt(now()->subMinutes(15)) ? 'ok' : 'warn', 'now' => 'Pull · last ask '.($seen?->diffForHumans() ?? 'never'), 'why' => 'Sila ang nagtatanong bawat ilang minuto.', 'fix' => null]
            : ($seen && $seen->gt(now()->subMinutes(15))
                ? ['key' => 'health', 'name' => 'Their connector', 'state' => 'ok', 'now' => 'Online · '.$seen->diffForHumans(), 'why' => 'Sumagot kamakailan.', 'fix' => 'health']
                : ['key' => 'health', 'name' => 'Their connector', 'state' => 'warn', 'now' => 'Last answer '.($seen?->diffForHumans() ?? 'never'), 'why' => 'Matagal nang hindi sumasagot. Pindutin ang Check.', 'fix' => 'health']);
        $rows[] = $map
            ? ['key' => 'map', 'name' => 'Status mapping', 'state' => 'bad', 'now' => $map.' need mapping', 'why' => 'May status na walang katapat sa kanila. Naghihintay sila hanggang ma-map.', 'fix' => 'map']
            : ['key' => 'map', 'name' => 'Status mapping', 'state' => 'ok', 'now' => '0 need mapping', 'why' => 'Lahat ng status natin ay may katapat sa kanila.', 'fix' => null];
        $rows[] = ['key' => 'hold', 'name' => 'In 10-min hold', 'state' => 'ok', 'now' => $hold.' '.($hold === 1 ? 'status' : 'statuses'), 'why' => 'Normal: may 10 minuto para itama ang maling scan bago ipadala.', 'fix' => null];

        return $rows;
    }

    /** "Hindi naipapadala · 2 dahilan" counts the bad rows; the cron alone is a warning. */
    public static function blocked(array $rows): int
    {
        return collect($rows)->where('state', 'bad')->count();
    }

    /**
     * Fix what the app can fix, then send what is due. Test mode is turned off only when $testOff is true
     * (the person ticked that the scans are real work).
     *
     * @return array{done: list<string>, sent: int, saved: int, released: int, error: ?string}
     */
    public static function fixAndSend(ConnectorLink $link, ?User $by, bool $testOff): array
    {
        $done = [];
        if ($testOff && TestMode::on()) {
            TestMode::turnOff($by, 'Consolidator connections');
            $done[] = 'Test mode OFF';
        }
        if (in_array($link->state, ['paused', 'offline'], true)) {
            $link->forceFill(['next_try_at' => null])->save();
            if ($link->isPush() && Sender::health($link)) {
                $done[] = $link->consolidatorName().' resumed';
            }
            $link = $link->fresh();
        }
        if (SystemSwitch::isOff() || TestMode::on() || ! $link->isPaired() || $link->state === 'off') {
            return ['done' => $done, 'sent' => 0, 'saved' => 0, 'released' => 0, 'error' => 'Hindi pa maipadala: tingnan ang mga ✗ sa listahan.'];
        }
        $released = ConnectorEvent::query()->where('connector_link_id', $link->id)->where('state', 'hold')->where('send_after', '<=', now())
            ->update(['state' => 'ready', 'updated_at' => now()]);
        ConnectorEvent::query()->where('connector_link_id', $link->id)->whereIn('state', ['retry', 'busy'])->update(['next_try_at' => null, 'updated_at' => now()]);
        $sent = $saved = 0;
        $error = null;
        if ($link->isPush()) {
            for ($i = 0; $i < 10; $i++) {
                $r = Sender::sendBatch($link->fresh());
                $sent += $r['sent'];
                $saved += $r['saved'];
                $error ??= $r['error'];
                if ($r['stop'] || $r['sent'] < Rules::BATCH) {
                    break;
                }
            }
        }
        $released && $done[] = $released.' out of the hold';

        return compact('done', 'sent', 'saved', 'released', 'error');
    }

    protected static function ago(int $s): string
    {
        return $s < 3600 ? intdiv($s, 60).' min ago' : ($s < 86400 ? intdiv($s, 3600).' h ago' : intdiv($s, 86400).' days ago');
    }
}
DISPATCH_FILE_END_3

# ---------------------------------------------------------------- app/Support/Dev/DbRefresh.php
mkdir -p 'app/Support/Dev'
cat > 'app/Support/Dev/DbRefresh.php' <<'DISPATCH_FILE_END_4'
<?php

namespace App\Support\Dev;

use App\Models\AppSetting;
use App\Models\DevEvent;
use Dotenv\Dotenv;
use Illuminate\Support\Facades\Cache;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schema;
use RuntimeException;
use Symfony\Component\Process\Process;

/**
 * Part 49 (board 92 v2): a whole copy of the old system's database (warehouse) into this system's (warehouse2).
 * No configuration: the old database is read from the .env of the old site next to this one (wms beside wmsv2).
 * The old database is only read (mysqldump --single-transaction). This one is backed up first; on any error it is put back.
 */
class DbRefresh
{
    public const BACKUPS = 'dev-backups';

    public const COMPARE = ['invoices' => 'Box (invoices)', 'containers' => 'Container', 'deliverylogs' => 'Trip', 'delivered' => 'Delivered', 'users' => 'Users'];

    /** Settings of the new system, kept through a refresh when “Itago ang settings” is on (SMS and AI are not kept). */
    public const KEEP = ['wh_sections', 'wh_spots', 'box_sizes', 'app_settings', 'connector_links', 'connector_mappings', 'help_guides', 'brand_assets',
        'photo_settings', 'storage_buckets', 'ai_aging_limits', 'hub_areas', 'warehouse_coverages', 'ports', 'forwarders', 'forwarder_branches', 'rental_companies',
        'floor_fixes', // Part 64: Why on floor decisions, done again after the copy
        'warehouse_routes', 'warehouse_route_places']; // Part 67: routes and their places (Sort to trips needs them)

    /** Kept always, even without “Itago ang settings”: this panel's history, and the sign-ins (no one is logged out). */
    public const ALWAYS = ['dev_events', 'sessions'];

    /** Part 63a: while the tables are being replaced, every web page shows “Refresh in progress” instead of an error. */
    public const BUSY = '.busy';

    /** Part 63a: the paths of mysql and mysqldump, found once per run, never in the database cache (its table is dropped). */
    protected static array $bins = [];

    /** Emptied after the copy: the old system's cache and queued jobs are not for this system. */
    public const EMPTY = ['cache', 'cache_locks', 'jobs', 'job_batches'];

    /** logistichubs columns of the new system (Hub counts), kept per hub. */
    public const HUB_COLS = ['count_mode', 'count_every', 'count_day', 'count_days', 'count_grace', 'count_spot'];

    public const STEPS = [
        'env' => ['Basahin ang .env ng luma at bago', 'walang password na kailangan mo'],
        'backup' => ['Backup ng bago', ''],
        'dump' => ['Kopyahin ang luma', 'buong kopya · hindi binabago ang luma'],
        'load' => ['Ilagay ang kopya sa bago', ''],
        'migrate' => ['php artisan migrate --force', 'ang mga table at column ng bagong system'],
        'restore' => ['Ibalik ang settings at i-pause ang Connections', ''],
        'compare' => ['Ihambing ang luma at bago', 'bilang ng bawat table'],
    ];

    // ------------------------------------------------------------------ where

    /** Why it cannot run here, in plain words, or null when it can. */
    public static function whyNot(): ?string
    {
        if (! in_array(config('database.connections.'.config('database.default').'.driver'), ['mysql', 'mariadb'], true)) {
            return 'Sa server lang ito gumagana (MySQL o MariaDB). Sa Mac na naka-SQLite, walang lumang database na makokopya.';
        }
        if (! function_exists('proc_open') || in_array('proc_open', array_map('trim', explode(',', (string) ini_get('disable_functions'))), true)) {
            return 'Hindi pinapayagan ng PHP ng website na magpatakbo ng command (proc_open). Gamitin sa SSH: bash refresh-db.sh';
        }
        if (! static::bin('dump')) {
            return 'Walang mysqldump na makita sa server. Sa SSH, tingnan: command -v mysqldump';
        }

        return null;
    }

    public static function supported(): bool
    {
        return in_array(config('database.connections.'.config('database.default').'.driver'), ['mysql', 'mariadb'], true) && (bool) static::bin('dump');
    }

    public static function locked(): bool
    {
        return (bool) AppSetting::get('dev.refresh.locked', false);
    }

    public static function testMode(): bool
    {
        return (bool) AppSetting::get('dev.test_mode', false);
    }

    /** The database of this system. */
    public static function target(): array
    {
        $c = config('database.connections.'.config('database.default'));

        return ['db' => (string) ($c['database'] ?? ''), 'host' => $c['host'] ?? '127.0.0.1', 'port' => (string) ($c['port'] ?? 3306), 'user' => (string) ($c['username'] ?? ''), 'pass' => (string) ($c['password'] ?? ''), 'site' => parse_url((string) config('app.url'), PHP_URL_HOST) ?: basename(base_path())];
    }

    /** The old site's database, found by its .env in a folder next to this one. */
    public static function source(): ?array
    {
        return Cache::remember('dev.refresh.source', 300, function () {
            $me = static::target();
            $paths = ($env = env('DEV_REFRESH_SOURCE')) ? [$env] : array_map(fn ($d) => $d.'/.env', glob(dirname(base_path()).'/*', GLOB_ONLYDIR) ?: []);
            $found = [];
            foreach ($paths as $p) {
                if (realpath(dirname($p)) === realpath(base_path()) || ! is_file($p) || ! is_file(dirname($p).'/artisan')) {
                    continue;
                }
                try {
                    $e = Dotenv::parse((string) file_get_contents($p));
                } catch (\Throwable) {
                    continue;
                }
                $c = ['db' => $e['DB_DATABASE'] ?? '', 'host' => $e['DB_HOST'] ?? '127.0.0.1', 'port' => (string) ($e['DB_PORT'] ?? 3306), 'user' => $e['DB_USERNAME'] ?? '', 'pass' => (string) ($e['DB_PASSWORD'] ?? ''),
                    'site' => parse_url((string) ($e['APP_URL'] ?? ''), PHP_URL_HOST) ?: basename(dirname($p)), 'path' => dirname($p)];
                if (! in_array($e['DB_CONNECTION'] ?? 'mysql', ['mysql', 'mariadb'], true) || ! $c['db'] || $c['db'] === $me['db']) {
                    continue;
                }
                try {
                    if (! static::pdo($c)->query("SHOW TABLES LIKE 'invoices'")->fetch()) {
                        continue;
                    }
                } catch (\Throwable) {
                    continue;
                }
                $found[] = $c;
            }
            // more than one: the folder whose name starts this one's (wms for wmsv2)
            usort($found, fn ($a, $b) => (int) str_starts_with(basename(base_path()), basename($b['path'])) <=> (int) str_starts_with(basename(base_path()), basename($a['path'])));

            return $found[0] ?? null;
        });
    }

    protected static function pdo(array $c): \PDO
    {
        return new \PDO("mysql:host={$c['host']};port={$c['port']};dbname={$c['db']};charset=utf8mb4", $c['user'], $c['pass'], [\PDO::ATTR_ERRMODE => \PDO::ERRMODE_EXCEPTION, \PDO::ATTR_TIMEOUT => 5]);
    }

    /** @return array<string, array{a: ?int, b: ?int}> */
    public static function compare(?array $src = null, int $addedDevs = 0): array
    {
        $src ??= static::source();
        $q = fn (\PDO $p, string $sql) => (int) $p->query($sql)->fetchColumn();
        $sql = ['invoices' => 'select count(*) from invoices', 'containers' => 'select count(*) from containers', 'deliverylogs' => 'select count(*) from deliverylogs',
            'delivered' => 'select count(*) from invoices where is_delivered = 1', 'users' => 'select count(*) from users'];
        $a = $src ? static::pdo($src) : null;
        $b = DB::connection()->getPdo();
        $out = [];
        foreach ($sql as $k => $s) {
            $out[$k] = ['a' => $a ? $q($a, $s) : null, 'b' => $q($b, $s) - ($k === 'users' ? $addedDevs : 0)];
        }
        $out['newest'] = ['a' => $a ? $a->query('select max(created_at) from invoices')->fetchColumn() : null, 'b' => $b->query('select max(created_at) from invoices')->fetchColumn()];

        return $out;
    }

    // ------------------------------------------------------------------ run

    public static function running(): ?DevEvent
    {
        return DevEvent::where('kind', 'refresh')->where('status', 'running')->where('updated_at', '>=', now()->subMinutes(30))->latest('id')->first();
    }

    public static function start(bool $keep, bool $final, ?\App\Models\User $by): DevEvent
    {
        if (static::running()) {
            throw new RuntimeException('May tumatakbo nang refresh.');
        }
        if (static::locked()) {
            throw new RuntimeException('Naka-lock na ang refresh: tapos na ang paglipat.');
        }
        if ($final && ! SetupGuide::readyToGoLive()) {
            throw new RuntimeException('Hindi pa puwede ang huling refresh: may Kulang o Mali pa sa Setup guide.');
        }

        return Dev::log('refresh', ['keep' => $keep, 'final' => $final, 'steps' => []], 'running', $by);
    }

    /** Run the refresh in the background (from the page). Returns false when the server does not allow it. */
    public static function launch(DevEvent $e): bool
    {
        $php = static::php();
        try {
            Process::fromShellCommandline('nohup '.escapeshellarg($php).' artisan dev:refresh --event='.$e->id.' >> '.escapeshellarg(storage_path('logs/dev-refresh.log')).' 2>&1 &', base_path())->run();

            return true;
        } catch (\Throwable $ex) {
            report($ex);

            return false;
        }
    }

    /** Do every step. $say gets each step as it finishes (the command prints it). */
    public static function run(DevEvent $e, ?callable $say = null): DevEvent
    {
        $d = $e->data ?? [];
        $keep = (bool) ($d['keep'] ?? true);
        $final = (bool) ($d['final'] ?? false);
        $dir = storage_path('app/'.self::BACKUPS);
        @mkdir($dir, 0700, true);
        $stamp = now()->format('Y-m-d-His');
        $tmp = [];
        $loaded = false;
        $backup = null;
        $step = function (string $k, string $note = '') use (&$d, $e, $say) {
            $d['steps'][$k] = ['at' => now()->format('H:i:s'), 'note' => $note];
            static::persist($e, 'running', $d);
            static::busy() && static::markBusy(true);
            $say && $say($k, $note);
        };
        // Part 63a: the database cache is dropped with the other tables, so nothing here may use it
        $cache = static::cacheOff();
        try {
            if (! static::bin('client') || ! static::bin('dump')) {
                throw new RuntimeException('Walang mysql o mysqldump na makita sa server.');
            }
            $src = static::source() ?? throw new RuntimeException('Walang nakitang lumang site sa tabi ng site na ito (folder na may .env at table na invoices).');
            $dst = static::target();
            $d['src'] = $src['db'].' · '.$src['site'];
            $d['dst'] = $dst['db'].' · '.$dst['site'];
            $step('env', $src['db'].' → '.$dst['db']);

            $backup = $dir.'/'.$dst['db'].'-'.$stamp.'.sql.gz';
            static::dump($dst, $backup);
            $d['backup'] = basename($backup);
            $step('backup', basename($backup).' · '.Health::size(filesize($backup)));

            $srcFile = $tmp[] = $dir.'/.source-'.$stamp.'.sql.gz';
            static::dump($src, $srcFile);
            $step('dump', Health::size(filesize($srcFile)).' · hindi binabago ang luma');

            // what is kept: the settings tables, Hub count settings, and the developer accounts
            $tables = array_values(array_filter(array_merge(self::ALWAYS, $keep ? self::KEEP : []), fn ($t) => Schema::hasTable($t)));
            $keepFile = $tmp[] = $dir.'/.keep-'.$stamp.'.sql';
            static::dump($dst, $keepFile, $tables, true);
            $kept = ['tables' => $tables, 'settings' => $keep, 'hubs' => $keep && Schema::hasColumn('logistichubs', 'count_mode') ? DB::table('logistichubs')->get(array_merge(['id'], self::HUB_COLS))->map(fn ($r) => (array) $r)->all() : []];
            $devs = Schema::hasColumn('users', 'is_developer') ? DB::table('users')->where('is_developer', true)->get()->map(fn ($r) => (array) $r)->all() : [];

            $loaded = true;
            static::markBusy(true);
            static::dropAll($dst);
            static::load($dst, $srcFile);
            $step('load', $keep ? 'pinalitan ang laman' : 'pinalitan ang lahat ng laman');

            \App\Support\SchemaMemo::flush();
            static::artisan(['migrate', '--force']);
            \App\Support\SchemaMemo::flush();
            DB::purge();
            DB::reconnect();
            static::frameworkTables();
            $d['steps']['load']['at'] ??= now()->format('H:i:s');
            $restored = static::restore($dst, $kept, $keepFile, $devs, $final);
            $d['added_devs'] = $restored['added'];
            static::persist($e, 'running', $d);
            $step('migrate', 'tapos');
            $step('restore', $restored['note']);

            $cmp = static::compare($src, $restored['added']);
            $bad = collect($cmp)->except('newest')->filter(fn ($r) => $r['a'] !== $r['b'])->keys();
            $d['compare'] = $cmp;
            if ($bad->isNotEmpty()) {
                throw new RuntimeException('Hindi tugma pagkatapos ng kopya: '.$bad->map(fn ($k) => self::COMPARE[$k] ?? $k)->join(', '));
            }
            $step('compare', 'tugma: '.number_format($cmp['invoices']['b']).' box, '.number_format($cmp['containers']['b']).' container, '.number_format($cmp['deliverylogs']['b']).' trip');

            if ($final) {
                AppSetting::put('dev.refresh.locked', true);
            }
            $d['done_at'] = now()->toIso8601String();
            static::persist($e, 'done', $d);
        } catch (\Throwable $ex) {
            $d['error'] = str($ex->getMessage())->limit(400)->toString();
            if ($loaded && $backup && is_file($backup)) {
                try {
                    static::dropAll(static::target());
                    static::load(static::target(), $backup);
                    \App\Support\SchemaMemo::flush();
                    DB::purge();
                    DB::reconnect();
                    static::frameworkTables();
                    $d['rolled_back'] = true;
                } catch (\Throwable $ex2) {
                    $d['error'] .= ' · Hindi naibalik: '.str($ex2->getMessage())->limit(200);
                }
            }
            \App\Support\SchemaMemo::flush();
            DB::purge();
            DB::reconnect();
            static::persist($e, ! empty($d['rolled_back']) ? 'rolled_back' : 'failed', $d);
            $say && $say('error', $d['error']);
        } finally {
            foreach ($tmp as $f) {
                @unlink($f);
            }
            static::prune($dir);
            static::markBusy(false);
            static::cacheBack($cache, ['dev.setup', 'dev.refresh.source', 'app.settings']);
        }

        return DevEvent::find($e->id) ?? $e;
    }

    /** The run's progress, in the database when the table is there, and always in a file (the tables are replaced while it runs). */
    protected static function persist(DevEvent $e, string $status, array $d): void
    {
        $row = ['kind' => 'refresh', 'status' => $status, 'data' => json_encode($d), 'user_id' => $e->user_id, 'created_at' => $e->created_at, 'updated_at' => now()];
        @file_put_contents(storage_path('app/'.self::BACKUPS.'/.run.json'), json_encode(['id' => $e->id] + $row));
        try {
            DB::table('dev_events')->updateOrInsert(['id' => $e->id], $row);
        } catch (\Throwable) {
            // the table is being replaced: the file has it
        }
    }

    /** The progress of a run, from the database or, while its tables are replaced, from the file. */
    public static function progress(int $id): ?array
    {
        try {
            if ($e = DevEvent::find($id)) {
                return ['status' => $e->status, 'data' => $e->data ?? [], 'at' => $e->updated_at];
            }
        } catch (\Throwable) {
        }
        $f = @json_decode((string) @file_get_contents(storage_path('app/'.self::BACKUPS.'/.run.json')), true);

        return $f && (int) $f['id'] === $id ? ['status' => $f['status'], 'data' => json_decode($f['data'], true) ?? [], 'at' => now()] : null;
    }

    // ------------------------------------------------------------------ the database work

    /** @return array{note: string, added: int} */
    protected static function restore(array $dst, array $kept, string $keepFile, array $devs, bool $final): array
    {
        $notes = [];
        $added = 0;
        if ($kept['tables']) {
            foreach ($kept['tables'] as $t) {
                if (Schema::hasTable($t)) {
                    DB::statement('SET FOREIGN_KEY_CHECKS=0');
                    DB::table($t)->truncate();
                }
            }
            static::load($dst, $keepFile);
            foreach ($kept['hubs'] as $h) {
                DB::table('logistichubs')->where('id', $h['id'])->update(array_intersect_key($h, array_flip(self::HUB_COLS)));
            }
            if (Schema::hasTable('app_settings')) {
                DB::table('app_settings')->where('key', 'like', 'sms.%')->delete();
            }
            if ($kept['settings']) {
                $notes[] = 'ibinalik ang settings ('.(count($kept['tables']) - count(array_intersect($kept['tables'], self::ALWAYS))).' table)';
            }
        }
        // Part 64: the Why on floor fixes on the old system's boxes again
        if ($kept['settings'] && ($n = rescue(fn () => \App\Support\Inventory\FloorFixes::reapply(), 0, false))) {
            $notes[] = $n.' Why on floor fix'.($n === 1 ? '' : 'es').' done again';
        }
        // Part 66: Setup guide › Fix for me, saved fixes done again on the old system's users, trucks and boxes
        if ($kept['settings'] && ($n = rescue(fn () => \App\Support\Dev\SetupFixes::reapply(), 0, false))) {
            $notes[] = $n.' saved setup fix'.($n === 1 ? '' : 'es').' done again';
        }
        // Part 65: which Box issue types hold the box
        if ($kept['settings'] && ($n = rescue(fn () => \App\Support\Boxes\Holds::reapplyTypes(), 0, false))) {
            $notes[] = $n.' hold type'.($n === 1 ? '' : 's').' set again';
        }
        foreach (self::EMPTY as $t) {
            if (Schema::hasTable($t)) {
                DB::table($t)->truncate();
            }
        }
        // developer accounts: the old database has none
        foreach ($devs as $u) {
            $have = DB::table('users')->where('email', $u['email'])->first();
            if ($have) {
                DB::table('users')->where('id', $have->id)->update(['is_developer' => true, 'is_active' => true]);
            } else {
                unset($u['id']);
                DB::table('users')->insert(array_intersect_key($u, array_flip(Schema::getColumnListing('users'))));
                $added++;
            }
        }
        AppSetting::put('dev.test_mode', ! $final);
        AppSetting::put('dev.test_mode_at', $final ? null : now()->toIso8601String()); // Part 71: shown in Send check and System status
        if (Schema::hasTable('connector_links')) {
            $mine = array_map('intval', (array) json_decode((string) AppSetting::get('dev.paused_links', '[]'), true));
            if ($final) {
                // go-live: the connections this panel paused for testing run again
                DB::table('connector_links')->whereIn('id', $mine)->update(['paused_at' => null]);
                AppSetting::put('dev.paused_links', '[]');
                $mine && $notes[] = 'tuloy na ulit ang Connections';
            } else {
                $ids = DB::table('connector_links')->whereNull('paused_at')->pluck('id')->all();
                DB::table('connector_links')->whereIn('id', $ids)->update(['paused_at' => now()]);
                AppSetting::put('dev.paused_links', json_encode(array_values(array_unique(array_merge($mine, $ids)))));
                $notes[] = 'naka-pause ang Connections (test)';
            }
        }
        DB::statement('SET FOREIGN_KEY_CHECKS=1');

        return ['note' => implode(' · ', $notes) ?: 'tapos', 'added' => $added];
    }

    public static function bin(string $what): ?string
    {
        $names = $what === 'dump' ? ['mysqldump', 'mariadb-dump'] : ['mysql', 'mariadb'];

        if (array_key_exists($what, static::$bins)) {
            return static::$bins[$what];
        }
        foreach ($names as $n) {
            foreach (['/usr/bin/', '/usr/local/bin/', '/opt/plesk/mysql/bin/', ''] as $dir) {
                if ($found = static::runnable($dir.$n)) {
                    return static::$bins[$what] = $found;
                }
            }
        }

        return static::$bins[$what] = null;
    }

    /**
     * The full path of a program that can be run, or null. Asked through the shell, because Plesk's open_basedir
     * does not let PHP itself look at /usr/bin or /opt/plesk (is_file would fail there).
     */
    protected static function runnable(string $path): ?string
    {
        try {
            $p = new Process(['bash', '-c', str_contains($path, '/') ? 'test -x '.escapeshellarg($path).' && echo '.escapeshellarg($path) : 'command -v '.escapeshellarg($path)]);
            $p->run();
            $out = trim($p->getOutput());

            return $p->isSuccessful() && $out !== '' ? $out : null;
        } catch (\Throwable) {
            return null;
        }
    }

    /** The command-line PHP (the web runs PHP-FPM, so PHP_BINARY is not it there). */
    public static function php(): string
    {
        if (PHP_SAPI === 'cli') {
            return PHP_BINARY;
        }

        return static::$bins['php'] ??= static::runnable(PHP_BINDIR.'/php') ?? static::runnable('php') ?? 'php';
    }

    /** A file with the login for the mysql tools, readable only by this user, so no password is on a command line. */
    protected static function cnf(array $c): string
    {
        $f = tempnam(sys_get_temp_dir(), 'devdb');
        chmod($f, 0600);
        $q = fn ($v) => '"'.str_replace(['\\', '"'], ['\\\\', '\\"'], (string) $v).'"';
        file_put_contents($f, "[client]\nuser={$q($c['user'])}\npassword={$q($c['pass'])}\nhost={$q($c['host'])}\nport={$c['port']}\n");

        return $f;
    }

    protected static function shell(string $cmd, string $cnf): void
    {
        $p = new Process(['bash', '-c', 'set -o pipefail; '.$cmd], base_path(), null, null, 3600);
        $p->run();
        @unlink($cnf);
        if (! $p->isSuccessful()) {
            throw new RuntimeException(str(trim($p->getErrorOutput()) ?: 'error '.$p->getExitCode())->replace(["\n"], ' ')->limit(300)->toString());
        }
    }

    public static function dump(array $c, string $file, array $tables = [], bool $dataOnly = false): void
    {
        $cnf = static::cnf($c);
        $opts = '--single-transaction --quick --routines --triggers --no-tablespaces --default-character-set=utf8mb4'.($dataOnly ? ' --no-create-info --complete-insert --skip-triggers' : '');
        $list = $tables ? ' '.implode(' ', array_map('escapeshellarg', $tables)) : '';
        $out = str_ends_with($file, '.gz') ? ' | gzip > '.escapeshellarg($file) : ' > '.escapeshellarg($file);
        static::shell(escapeshellarg(static::bin('dump')).' --defaults-extra-file='.escapeshellarg($cnf).' '.$opts.' '.escapeshellarg($c['db']).$list.$out, $cnf);
    }

    public static function load(array $c, string $file): void
    {
        $cnf = static::cnf($c);
        $in = str_ends_with($file, '.gz') ? 'gzip -dc '.escapeshellarg($file).' | ' : 'cat '.escapeshellarg($file).' | ';
        static::shell($in.escapeshellarg(static::bin('client')).' --defaults-extra-file='.escapeshellarg($cnf).' --init-command='.escapeshellarg('SET FOREIGN_KEY_CHECKS=0').' '.escapeshellarg($c['db']), $cnf);
    }

    protected static function dropAll(array $c): void
    {
        $pdo = static::pdo($c);
        $pdo->exec('SET FOREIGN_KEY_CHECKS=0');
        foreach ($pdo->query("SHOW FULL TABLES WHERE Table_type = 'BASE TABLE'")->fetchAll(\PDO::FETCH_NUM) as [$t]) {
            $pdo->exec('DROP TABLE `'.str_replace('`', '``', $t).'`');
        }
        foreach ($pdo->query("SHOW FULL TABLES WHERE Table_type = 'VIEW'")->fetchAll(\PDO::FETCH_NUM) as [$t]) {
            $pdo->exec('DROP VIEW `'.str_replace('`', '``', $t).'`');
        }
        $pdo->exec('SET FOREIGN_KEY_CHECKS=1');
    }

    protected static function artisan(array $args): void
    {
        $php = static::php();
        // the cache table may not be there yet: migrate uses the file cache
        $p = new Process(array_merge([$php, 'artisan'], $args), base_path(), ['CACHE_STORE' => 'file'], null, 1800);
        $p->run();
        if (! $p->isSuccessful()) {
            throw new RuntimeException('migrate: '.str(trim($p->getErrorOutput() ?: $p->getOutput()))->replace("\n", ' ')->limit(300));
        }
    }

    // ------------------------------------------------------------------ Part 63a: safe while the tables are replaced

    /** Use the file cache from here on when the cache is in the database. Returns the store to go back to. */
    public static function cacheOff(): ?string
    {
        $was = config('cache.default');
        if (config('cache.stores.'.$was.'.driver') !== 'database') {
            return null;
        }
        app('cache')->setDefaultDriver('file');
        \App\Models\AppSetting::forgetMemo();

        return $was;
    }

    /** Back to the database cache, and forget these keys in both stores; never fails, even with no cache table. */
    public static function cacheBack(?string $was, array $forget = []): void
    {
        foreach ($forget as $k) {
            rescue(fn () => Cache::forget($k), null, false);
        }
        if ($was) {
            app('cache')->setDefaultDriver($was);
            \App\Models\AppSetting::forgetMemo();
            foreach ($forget as $k) {
                rescue(fn () => Cache::forget($k), null, false);
            }
        }
    }

    /** Laravel's own tables (cache, sessions, jobs): the old database may not have them. */
    public static function frameworkTables(): void
    {
        $s = Schema::connection(null);
        if (! $s->hasTable('cache')) {
            $s->create('cache', function ($t) {
                $t->string('key')->primary();
                $t->mediumText('value');
                $t->integer('expiration')->index();
            });
        }
        if (! $s->hasTable('cache_locks')) {
            $s->create('cache_locks', function ($t) {
                $t->string('key')->primary();
                $t->string('owner');
                $t->integer('expiration')->index();
            });
        }
        if (! $s->hasTable('sessions')) {
            $s->create('sessions', function ($t) {
                $t->string('id')->primary();
                $t->foreignId('user_id')->nullable()->index();
                $t->string('ip_address', 45)->nullable();
                $t->text('user_agent')->nullable();
                $t->longText('payload');
                $t->integer('last_activity')->index();
            });
        }
        if (! $s->hasTable('jobs')) {
            $s->create('jobs', function ($t) {
                $t->id();
                $t->string('queue')->index();
                $t->longText('payload');
                $t->unsignedTinyInteger('attempts');
                $t->unsignedInteger('reserved_at')->nullable();
                $t->unsignedInteger('available_at');
                $t->unsignedInteger('created_at');
            });
        }
        if (! $s->hasTable('job_batches')) {
            $s->create('job_batches', function ($t) {
                $t->string('id')->primary();
                $t->string('name');
                $t->integer('total_jobs');
                $t->integer('pending_jobs');
                $t->integer('failed_jobs');
                $t->longText('failed_job_ids');
                $t->mediumText('options')->nullable();
                $t->integer('cancelled_at')->nullable();
                $t->integer('created_at');
                $t->integer('finished_at')->nullable();
            });
        }
        if (! $s->hasTable('failed_jobs')) {
            $s->create('failed_jobs', function ($t) {
                $t->id();
                $t->string('uuid')->unique();
                $t->text('connection');
                $t->text('queue');
                $t->longText('payload');
                $t->longText('exception');
                $t->timestamp('failed_at')->useCurrent();
            });
        }
    }

    public static function busyPath(): string
    {
        return storage_path('app/'.self::BACKUPS.'/'.self::BUSY);
    }

    /** Mark (or clear) the time the tables are being replaced. Touched at every step, so a stopped run frees the site after 30 minutes. */
    public static function markBusy(bool $on): void
    {
        $f = static::busyPath();
        if ($on) {
            @mkdir(dirname($f), 0700, true);
            @touch($f);
        } else {
            @unlink($f);
        }
    }

    /** True while a refresh or a restore is replacing the tables (and it was alive in the last 30 minutes). */
    public static function busy(): bool
    {
        $f = static::busyPath();
        clearstatcache(true, $f);

        return is_file($f) && filemtime($f) >= time() - 1800;
    }

    /** The steps done so far, for the “Refresh in progress” page: read from the file only, never the database. */
    public static function busySteps(): array
    {
        $f = @json_decode((string) @file_get_contents(storage_path('app/'.self::BACKUPS.'/.run.json')), true);
        $d = is_array($f) ? (json_decode((string) ($f['data'] ?? ''), true) ?? []) : [];

        return collect(self::STEPS)->map(fn ($s, $k) => ['t' => $s[0], 'done' => isset($d['steps'][$k])])->all();
    }

    /** Keep the last 5 backups. */
    protected static function prune(string $dir): void
    {
        $files = glob($dir.'/*.sql.gz') ?: [];
        usort($files, fn ($a, $b) => filemtime($b) <=> filemtime($a));
        foreach (array_slice($files, 5) as $f) {
            @unlink($f);
        }
    }

    public static function backupPath(string $name): ?string
    {
        $p = storage_path('app/'.self::BACKUPS.'/'.basename($name));

        return is_file($p) && str_ends_with($p, '.sql.gz') ? $p : null;
    }
}
DISPATCH_FILE_END_4

# ---------------------------------------------------------------- app/Support/Dev/TestMode.php
mkdir -p 'app/Support/Dev'
cat > 'app/Support/Dev/TestMode.php' <<'DISPATCH_FILE_END_5'
<?php

namespace App\Support\Dev;

use App\Models\AppSetting;
use App\Models\User;
use Filament\Notifications\Notification;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schema;

/**
 * Part 71 (board 106): Test mode on and off by hand. While it is on, the scheduler does not send statuses
 * to the consolidators or SMS to customers, so test data never reaches them. A Test refresh still turns it
 * on, and the last refresh (go-live) still turns it off.
 */
class TestMode
{
    public static function on(): bool
    {
        return DbRefresh::testMode();
    }

    /** What it holds back now. @return array{links: int, hold: int, waiting: int} */
    public static function holding(): array
    {
        $links = Schema::hasTable('connector_links') ? DB::table('connector_links')->whereNotNull('key_id')->where('state', '!=', 'off')->count() : 0;
        $ev = Schema::hasTable('connector_events');

        return ['links' => $links, 'hold' => $ev ? DB::table('connector_events')->where('state', 'hold')->count() : 0,
            'waiting' => $ev ? DB::table('connector_events')->whereIn('state', ['ready', 'retry'])->count() : 0];
    }

    /** When it was turned on (the last Test refresh or the last "on" by hand). */
    public static function since(): ?string
    {
        return AppSetting::get('dev.test_mode_at');
    }

    public static function turnOff(?User $by, string $where = 'Developer'): void
    {
        AppSetting::put('dev.test_mode', false);
        AppSetting::put('dev.test_mode_at', null);
        // the connections the Test refresh paused go again
        if (Schema::hasTable('connector_links')) {
            $ids = array_map('intval', (array) json_decode((string) AppSetting::get('dev.paused_links', '[]'), true));
            $ids && DB::table('connector_links')->whereIn('id', $ids)->update(['paused_at' => null]);
            AppSetting::put('dev.paused_links', '[]');
        }
        Dev::log('system_test_off', ['reason' => 'Test mode off · '.$where], 'done', $by);
        static::tellOffice('Test mode OFF', 'Tuloy na ang pagpapadala ng status sa mga consolidator at ng SMS · '.($by?->first_name ?? $where));
    }

    public static function turnOn(?User $by, string $where = 'Developer'): void
    {
        AppSetting::put('dev.test_mode', true);
        AppSetting::put('dev.test_mode_at', now()->toIso8601String());
        Dev::log('system_test_on', ['reason' => 'Test mode on · '.$where], 'done', $by);
        static::tellOffice('Test mode ON', 'Hindi muna nagpapadala ng status sa mga consolidator at ng SMS · '.($by?->first_name ?? $where));
    }

    protected static function tellOffice(string $title, string $body): void
    {
        try {
            $office = User::where('is_admin', true)->where('is_active', true)->whereHas('panelcategory', fn ($q) => $q->where('code', 'adm'))->get();
            Notification::make()->title($title)->body($body)->warning()->sendToDatabase($office);
        } catch (\Throwable $e) {
            report($e);
        }
    }
}
DISPATCH_FILE_END_5

# ---------------------------------------------------------------- resources/css/filament/admin/theme.css
mkdir -p 'resources/css/filament/admin'
cat > 'resources/css/filament/admin/theme.css' <<'DISPATCH_FILE_END_6'
@import '../../../../vendor/filament/filament/resources/css/theme.css';

/* The Archivo font comes with the app (no internet needed): pages open fast even on a slow connection. */
@import '@fontsource/archivo/latin-400.css';
@import '@fontsource/archivo/latin-500.css';
@import '@fontsource/archivo/latin-600.css';
@import '@fontsource/archivo/latin-700.css';
@import '@fontsource/archivo/latin-800.css';
@import '@fontsource/archivo/latin-900.css';

@source '../../../../app/Filament/**/*';
@source '../../../../resources/views/filament/**/*';
@source '../../../../resources/views/components/**/*';

/*
 * Dispatch theme — "manifest & signal".
 * Harbour navy for the frame, signal yellow for action, colour only where it
 * carries meaning (scan outcomes, progress). Shared by all four panels.
 */
:root {
    --ds-navy: #0e2433;
    --ds-navy-2: #16334a;
    --ds-navy-3: #24465f;
    --ds-signal: #f6be00;
    --ds-steel: #5b6b78;
    --ds-deck: #f3f5f7;
    --ds-ok: #17895e;
    --ds-warn: #e08a00;
    --ds-bad: #cf3b3b;
    --ds-radius-lg: 0.875rem;
    --ds-radius: 0.625rem;
}

body {
    font-feature-settings: 'tnum' 1, 'ss01' 1;
}

/* ------------------------------------------------------------------ frame */

.fi-body {
    background: var(--ds-deck);
}

.dark .fi-body {
    background: #0a1a26;
}

.fi-sidebar {
    background: var(--ds-navy);
    border-inline-end: 0;
}

.fi-sidebar-header {
    background: var(--ds-navy);
    box-shadow: none;
    border-bottom: 1px solid rgb(255 255 255 / 0.06);
}

.fi-sidebar .fi-sidebar-group-label,
.fi-sidebar .fi-sidebar-group-btn {
    color: rgb(255 255 255 / 0.5);
}

.fi-sidebar .fi-sidebar-item-btn {
    color: rgb(255 255 255 / 0.78);
    border-radius: var(--ds-radius);
}

.fi-sidebar .fi-sidebar-item-icon {
    color: rgb(255 255 255 / 0.45);
}

.fi-sidebar .fi-sidebar-item-label {
    color: inherit;
}

.fi-sidebar .fi-sidebar-item-btn:hover,
.fi-sidebar .fi-sidebar-item-btn:focus-visible {
    background: var(--ds-navy-2);
    color: #fff;
}

/* Active item: a signal-yellow tab on the left edge, like a door stripe. */
.fi-sidebar .fi-sidebar-item.fi-active > .fi-sidebar-item-btn {
    background: var(--ds-navy-3);
    color: #fff;
    box-shadow: inset 3px 0 0 var(--ds-signal);
}

.fi-sidebar .fi-sidebar-item.fi-active .fi-sidebar-item-icon {
    color: var(--ds-signal);
}

.fi-sidebar .fi-sidebar-item-grouped-border-part {
    background: rgb(255 255 255 / 0.18);
}

.fi-sidebar-footer,
.ds-sidebar-footer {
    color: rgb(255 255 255 / 0.4);
    font-size: 0.75rem;
    padding: 0.75rem 1.25rem 1rem;
}

.fi-topbar > nav,
.fi-topbar {
    background: rgb(255 255 255 / 0.92);
    backdrop-filter: blur(8px);
    box-shadow: 0 1px 0 rgb(14 36 51 / 0.08);
}

.dark .fi-topbar > nav,
.dark .fi-topbar {
    background: rgb(14 36 51 / 0.92);
}

/* Brand mark */
.ds-brand {
    display: inline-flex;
    align-items: center;
    gap: 0.625rem;
    line-height: 1;
}

.ds-brand__mark {
    width: 2.1rem;
    height: 2.1rem;
    flex: none;
}

.ds-brand__text {
    display: flex;
    flex-direction: column;
    gap: 0.2rem;
}

.ds-brand__name {
    font-weight: 800;
    font-size: 1.05rem;
    letter-spacing: -0.01em;
    color: var(--ds-navy);
}

.ds-brand__area {
    font-size: 0.72rem;
    font-weight: 600;
    color: var(--ds-steel);
}

.fi-sidebar .ds-brand__name,
.dark .ds-brand__name {
    color: #fff;
}

.fi-sidebar .ds-brand__area,
.dark .ds-brand__area {
    color: var(--ds-signal);
}

.fi-sidebar .ds-brand__mark rect:first-child {
    fill: #23435b;
}

/* ---------------------------------------------------------------- content */

.fi-header-heading {
    letter-spacing: -0.02em;
    font-weight: 800;
}

.fi-section,
.fi-ta-ctn,
.fi-wi-stats-overview-stat {
    border-radius: var(--ds-radius-lg);
    box-shadow: 0 1px 2px rgb(14 36 51 / 0.06);
}

.fi-ta-header-cell {
    font-weight: 600;
    color: var(--ds-steel);
}

.fi-wi-stats-overview-stat {
    position: relative;
    overflow: hidden;
}

.fi-wi-stats-overview-stat-value {
    font-weight: 800;
    letter-spacing: -0.02em;
}

/* --------------------------------------------------------------- sign-in */

.fi-simple-layout {
    background:
        repeating-linear-gradient(90deg, transparent 0 46px, rgb(255 255 255 / 0.035) 46px 48px),
        var(--ds-navy);
}

.fi-simple-main {
    border-radius: 1.25rem;
    box-shadow: 0 30px 60px -20px rgb(0 0 0 / 0.45);
    border-top: 6px solid var(--ds-signal);
}

/* ------------------------------------------------------------ scan station */

.ds-station {
    display: grid;
    gap: 1.25rem;
    align-items: start;
}

@media (min-width: 1100px) {
    .ds-station {
        grid-template-columns: minmax(22rem, 2fr) 3fr;
    }
}

.ds-station__panel,
.ds-station__result {
    display: flex;
    flex-direction: column;
    gap: 1.25rem;
}

.ds-station__panel {
    background: #fff;
    border-radius: var(--ds-radius-lg);
    padding: 1.25rem;
    box-shadow: 0 1px 2px rgb(14 36 51 / 0.06), 0 0 0 1px rgb(14 36 51 / 0.05);
}

.dark .ds-station__panel {
    background: rgb(255 255 255 / 0.04);
    box-shadow: 0 0 0 1px rgb(255 255 255 / 0.08);
}

.ds-station__title {
    display: flex;
    gap: 0.875rem;
    align-items: center;
}

.ds-station__title h2 {
    font-size: 1.125rem;
    font-weight: 750;
    color: var(--ds-navy);
}

.dark .ds-station__title h2 {
    color: #fff;
}

.ds-station__title p {
    font-size: 0.875rem;
    color: var(--ds-steel);
    max-width: 38ch;
}

.ds-station__badge {
    display: grid;
    place-items: center;
    width: 2.75rem;
    height: 2.75rem;
    border-radius: 0.75rem;
    background: var(--ds-navy);
    color: var(--ds-signal);
    flex: none;
}

/* Progress */
.ds-progress__head {
    display: flex;
    justify-content: space-between;
    align-items: baseline;
    gap: 1rem;
    margin-bottom: 0.5rem;
    font-size: 0.875rem;
}

.ds-progress__label {
    color: var(--ds-steel);
    font-weight: 600;
}

.ds-progress__count strong {
    font-size: 1.5rem;
    font-weight: 800;
    color: var(--ds-navy);
}

.dark .ds-progress__count strong {
    color: #fff;
}

.ds-progress__pct {
    margin-inline-start: 0.5rem;
    color: var(--ds-steel);
}

.ds-progress__track {
    height: 0.75rem;
    border-radius: 999px;
    background: rgb(14 36 51 / 0.08);
    overflow: hidden;
}

.dark .ds-progress__track {
    background: rgb(255 255 255 / 0.1);
}

.ds-progress__bar {
    height: 100%;
    border-radius: inherit;
    background: var(--ds-signal);
    transition: width 0.35s ease;
}

.ds-progress.is-done .ds-progress__bar {
    background: var(--ds-ok);
}

.ds-progress__done {
    display: flex;
    align-items: center;
    gap: 0.4rem;
    margin-top: 0.625rem;
    color: var(--ds-ok);
    font-weight: 600;
    font-size: 0.875rem;
}

/* Result card — the invoice number painted large, like on a container door. */
.ds-result {
    --ds-tone: var(--ds-ok);
    background: #fff;
    border-radius: var(--ds-radius-lg);
    box-shadow: 0 1px 2px rgb(14 36 51 / 0.06), 0 0 0 1px rgb(14 36 51 / 0.05);
    border-inline-start: 0.6rem solid var(--ds-tone);
    padding: 1.25rem 1.5rem 1.5rem;
}

.dark .ds-result {
    background: rgb(255 255 255 / 0.04);
}

.ds-result--warning {
    --ds-tone: var(--ds-warn);
}

.ds-result--danger {
    --ds-tone: var(--ds-bad);
}

.ds-result__head {
    display: flex;
    align-items: center;
    gap: 1rem;
}

.ds-result__icon {
    color: var(--ds-tone);
    flex: none;
}

.ds-result__eyebrow {
    font-size: 0.875rem;
    font-weight: 600;
    color: var(--ds-tone);
}

.ds-result__invoice {
    font-size: clamp(2.25rem, 5vw, 3.5rem);
    line-height: 1;
    font-weight: 900;
    letter-spacing: 0.01em;
    color: var(--ds-navy);
    word-break: break-all;
}

.dark .ds-result__invoice {
    color: #fff;
}

.ds-result__message {
    font-size: 1.25rem;
    font-weight: 700;
    color: var(--ds-navy);
}

.dark .ds-result__message {
    color: #fff;
}

.ds-result__chip {
    margin-inline-start: auto;
    align-self: flex-start;
    padding: 0.3rem 0.7rem;
    border-radius: 999px;
    background: var(--ds-navy);
    color: var(--ds-signal);
    font-size: 0.8rem;
    font-weight: 700;
    white-space: nowrap;
}

.ds-result__grid {
    display: grid;
    gap: 0.875rem 1.5rem;
    margin-top: 1.25rem;
    padding-top: 1.25rem;
    border-top: 1px dashed rgb(14 36 51 / 0.15);
}

@media (min-width: 640px) {
    .ds-result__grid {
        grid-template-columns: 1fr 1fr;
    }
}

.ds-result__grid dt {
    font-size: 0.78rem;
    color: var(--ds-steel);
}

.ds-result__grid dd {
    font-size: 1rem;
    color: rgb(14 36 51 / 0.9);
}

.dark .ds-result__grid dd {
    color: rgb(255 255 255 / 0.88);
}

.ds-result__strong {
    font-size: 1.2rem !important;
    font-weight: 700;
}

.ds-result__actions {
    display: flex;
    flex-wrap: wrap;
    gap: 0.5rem;
    margin-top: 1.25rem;
}

.ds-result__actions:empty {
    display: none;
}

/* Household list */
.ds-household {
    background: #fff;
    border-radius: var(--ds-radius-lg);
    box-shadow: 0 0 0 1px rgb(14 36 51 / 0.06);
    padding: 1rem 1.25rem;
}

.dark .ds-household {
    background: rgb(255 255 255 / 0.04);
}

.ds-household__head {
    display: flex;
    align-items: center;
    gap: 0.5rem;
    font-weight: 700;
    color: var(--ds-navy);
}

.dark .ds-household__head {
    color: #fff;
}

.ds-household__sub {
    margin-inline-start: auto;
    font-weight: 500;
    font-size: 0.85rem;
    color: var(--ds-steel);
}

.ds-household__list {
    margin-top: 0.75rem;
    display: grid;
    gap: 0.25rem;
}

.ds-household__list li {
    display: grid;
    grid-template-columns: auto 1fr auto auto;
    gap: 0.75rem;
    align-items: center;
    padding: 0.5rem 0.25rem;
    border-top: 1px solid rgb(14 36 51 / 0.06);
    color: var(--ds-steel);
    font-size: 0.9rem;
}

.ds-household__list li.is-done {
    color: var(--ds-ok);
}

.ds-household__invoice {
    font-weight: 700;
    color: var(--ds-navy);
}

.dark .ds-household__invoice {
    color: #fff;
}

/* Empty state */
.ds-empty {
    display: grid;
    justify-items: center;
    text-align: center;
    gap: 0.5rem;
    padding: 3.5rem 1.5rem;
    border-radius: var(--ds-radius-lg);
    border: 2px dashed rgb(14 36 51 / 0.14);
    color: var(--ds-steel);
}

.ds-empty__title {
    font-size: 1.125rem;
    font-weight: 700;
    color: var(--ds-navy);
}

.dark .ds-empty__title {
    color: #fff;
}

.ds-empty__text {
    max-width: 36ch;
    font-size: 0.9rem;
}

/* Trip progress (dashboard table) */
.ds-trip-progress {
    display: flex;
    align-items: center;
    gap: 0.75rem;
    min-width: 12rem;
    padding-inline: 0.75rem;
}

.ds-trip-progress__track {
    position: relative;
    flex: 1;
    height: 0.5rem;
    border-radius: 999px;
    background: rgb(14 36 51 / 0.08);
    overflow: hidden;
}

.ds-trip-progress__track > span {
    position: absolute;
    inset-block: 0;
    left: 0;
    border-radius: inherit;
}

.ds-trip-progress__loaded {
    background: var(--ds-signal);
}

.ds-trip-progress__delivered {
    background: var(--ds-ok);
}

.ds-trip-progress__nums {
    font-size: 0.85rem;
    font-weight: 700;
    white-space: nowrap;
}

.ds-trip-progress__nums span {
    font-weight: 400;
    color: var(--ds-steel);
}

@media (prefers-reduced-motion: reduce) {
    .ds-progress__bar {
        transition: none;
    }
}

/* Larger stat labels on the inventory widget (kept from the original theme). */
.fi-wi-stats-overview-stat-label {
    font-weight: 600;
}

/* The station's result card already shows the last scan (with the right colour). */
.ds-station .bb-scanner__last {
    display: none;
}

/* =================================================================
 * Sign-in pages — one design per panel (Admin, Partner hub,
 * Warehouse, Delivery). Filament's own form is placed inside.
 * ================================================================= */

.ds-auth-main {
    min-height: 100vh;
    min-height: 100dvh;
}

.ds-auth {
    --ds-input-h: 3.25rem;
    min-height: 100vh;
    min-height: 100dvh;
    color: var(--ds-navy);
    font-family: Archivo, ui-sans-serif, system-ui, sans-serif;
}

/* Company name + logo */
.ds-company {
    display: inline-flex;
    align-items: center;
    gap: 0.875rem;
}

.ds-company__logo {
    width: 3.25rem;
    height: 3.25rem;
    border-radius: 0.75rem;
    object-fit: contain;
    background: #fff;
    flex: none;
}

.ds-company__logo--initials {
    display: grid;
    place-items: center;
    background: var(--ds-signal);
    color: var(--ds-navy);
    font-weight: 900;
    font-size: 1.1rem;
}

.ds-company--sm .ds-company__logo {
    width: 2.5rem;
    height: 2.5rem;
    border-radius: 0.6rem;
    font-size: 0.9rem;
}

.ds-company--lg .ds-company__logo {
    width: 3.75rem;
    height: 3.75rem;
}

.ds-company__text {
    display: flex;
    flex-direction: column;
    gap: 0.2rem;
}

.ds-company__name {
    font-size: 1.2rem;
    font-weight: 800;
    letter-spacing: -0.01em;
    line-height: 1.15;
}

.ds-company--lg .ds-company__name {
    font-size: 1.75rem;
}

.ds-company--sm .ds-company__name {
    font-size: 1.05rem;
}

.ds-company__sub {
    font-size: 0.8rem;
    font-weight: 600;
    color: var(--ds-steel);
}

.ds-company--dark {
    color: #fff;
}

.ds-company--dark .ds-company__sub {
    color: #8fa3b3;
}

.ds-company__sub--accent,
.ds-company--dark .ds-company__sub--accent {
    color: var(--ds-signal);
}

/* Shared form styling */
.ds-auth__form {
    width: 100%;
    max-width: 26.5rem;
    display: flex;
    flex-direction: column;
    gap: 0.5rem;
}

.ds-auth__chip {
    align-self: flex-start;
    font-size: 0.8rem;
    font-weight: 700;
    padding: 0.35rem 0.75rem;
    border-radius: 999px;
    background: var(--ds-navy);
    color: var(--ds-signal);
}

.ds-auth__title {
    margin: 0.5rem 0 0;
    font-size: 2.1rem;
    font-weight: 800;
    letter-spacing: -0.02em;
    line-height: 1.1;
}

.ds-auth__title--xl {
    font-size: clamp(2.2rem, 4vw, 2.75rem);
    letter-spacing: -0.03em;
}

.ds-auth__lead {
    margin: 0 0 1.25rem;
    font-size: 1rem;
    color: var(--ds-steel);
}

.ds-auth__help {
    margin: 1.25rem 0 0;
    font-size: 0.82rem;
    line-height: 1.5;
    color: var(--ds-steel);
    max-width: 26.5rem;
}

.ds-auth .fi-fo-field-label-content {
    font-weight: 600;
    color: var(--ds-navy);
}

.ds-auth .fi-input-wrp {
    min-height: var(--ds-input-h);
    border-radius: 0.65rem;
    align-items: center;
}

.ds-auth .fi-input {
    font-size: 1rem;
}

.ds-auth form .fi-btn {
    min-height: 3.4rem;
    border-radius: 0.65rem;
    font-size: 1.05rem;
    font-weight: 800;
}

.ds-auth--company form .fi-btn,
.ds-auth--warehouse form .fi-btn,
.ds-auth--delivery form .fi-btn {
    background: var(--ds-navy);
    color: #fff;
}

.ds-auth--company form .fi-btn:hover,
.ds-auth--warehouse form .fi-btn:hover,
.ds-auth--delivery form .fi-btn:hover {
    background: var(--ds-navy-3);
}

.ds-auth--company form .fi-btn,
.ds-auth--delivery form .fi-btn {
    border-radius: 999px;
}

/* ---------- Admin: navy story + form */
.ds-auth--admin {
    display: grid;
    background: var(--ds-deck);
}

@media (min-width: 1024px) {
    .ds-auth--admin {
        grid-template-columns: minmax(28rem, 44%) 1fr;
    }
}

.ds-auth-admin__story {
    position: relative;
    overflow: hidden;
    background: var(--ds-navy);
    color: #fff;
    padding: 2.5rem 1.75rem;
    display: flex;
    flex-direction: column;
    gap: 2rem;
}

@media (min-width: 1024px) {
    .ds-auth-admin__story {
        padding: 3.5rem 4rem;
        justify-content: space-between;
    }
}

.ds-auth-admin__pitch {
    position: relative;
    z-index: 1;
    display: flex;
    flex-direction: column;
    gap: 1.5rem;
}

.ds-auth-admin__pitch h1 {
    margin: 0;
    font-size: clamp(2.1rem, 4.2vw, 3.5rem);
    line-height: 1.03;
    font-weight: 800;
    letter-spacing: -0.03em;
    max-width: 14ch;
}

.ds-auth-admin__pitch p {
    margin: 0;
    font-size: 1.05rem;
    line-height: 1.55;
    color: #b7c4cf;
    max-width: 34ch;
}

.ds-auth-admin__foot {
    position: relative;
    z-index: 1;
    padding-top: 1.25rem;
    border-top: 1px solid rgb(255 255 255 / 0.12);
    font-size: 0.9rem;
    color: #8fa3b3;
}

.ds-auth-admin__ribs {
    position: absolute;
    right: -9rem;
    top: 7rem;
    width: 26rem;
    height: 35rem;
    border-radius: 1.75rem;
    background: repeating-linear-gradient(90deg, #12304a 0 34px, var(--ds-navy) 34px 46px);
    opacity: 0.7;
}

@media (max-width: 1023px) {
    .ds-auth-admin__foot,
    .ds-auth-admin__pitch p {
        display: none;
    }

    .ds-auth-admin__ribs {
        display: none;
    }
}

@media (max-width: 1023px) {
    /* On small screens the card already shows the company. */
    .ds-auth-warehouse__brand {
        display: none;
    }
}

.ds-auth__form-side {
    display: flex;
    align-items: center;
    justify-content: center;
    padding: 2.5rem 1.75rem 3rem;
}

/* ---------- Partner hub: form + yellow steps */
.ds-auth--company {
    display: grid;
    background: var(--ds-signal);
}

@media (min-width: 1024px) {
    .ds-auth--company {
        grid-template-columns: minmax(30rem, 42%) 1fr;
    }
}

.ds-auth__form-side--white {
    background: #fff;
    flex-direction: column;
    align-items: stretch;
    justify-content: space-between;
    gap: 2.5rem;
}

@media (min-width: 1024px) {
    .ds-auth__form-side--white {
        padding: 4rem 5.5rem;
    }
}

.ds-auth-company__story {
    padding: 3rem 1.75rem;
    display: flex;
    flex-direction: column;
    justify-content: center;
    gap: 2.5rem;
}

@media (min-width: 1024px) {
    .ds-auth-company__story {
        padding: 4.5rem 5rem;
    }
}

.ds-auth-company__story h1 {
    margin: 0;
    font-size: clamp(2.25rem, 4.5vw, 4rem);
    line-height: 0.98;
    font-weight: 900;
    letter-spacing: -0.035em;
    max-width: 14ch;
}

.ds-auth-company__steps {
    margin: 0;
    padding: 0;
    list-style: none;
    display: flex;
    flex-direction: column;
    max-width: 35rem;
}

.ds-auth-company__steps li {
    position: relative;
    display: grid;
    grid-template-columns: 2.75rem 1fr;
    gap: 1.25rem;
    padding-bottom: 1.6rem;
}

.ds-auth-company__steps li:not(:last-child)::before {
    content: '';
    position: absolute;
    left: calc(1.375rem - 1.5px);
    top: 2.9rem;
    bottom: 0.3rem;
    width: 3px;
    background: rgb(14 36 51 / 0.35);
}

.ds-auth-company__num {
    width: 2.75rem;
    height: 2.75rem;
    border-radius: 999px;
    display: grid;
    place-items: center;
    background: var(--ds-navy);
    color: var(--ds-signal);
    font-weight: 800;
    font-size: 1.1rem;
}

.ds-auth-company__steps strong {
    display: block;
    padding-top: 0.45rem;
    font-size: 1.25rem;
    font-weight: 800;
}

.ds-auth-company__steps span:not(.ds-auth-company__num) {
    display: block;
    margin-top: 0.25rem;
    font-size: 0.95rem;
    color: #3b3000;
}

/* ---------- Warehouse: container side + card */
.ds-auth--warehouse {
    position: relative;
    overflow: hidden;
    display: flex;
    flex-direction: column;
    align-items: center;
    justify-content: center;
    gap: 2rem;
    padding: 2.5rem 1.25rem;
    background: repeating-linear-gradient(90deg, var(--ds-navy) 0 52px, #12304a 52px 60px, #0b1f2d 60px 64px);
}

.ds-auth-warehouse__stripe {
    position: absolute;
    inset-block: 0;
    left: 0;
    width: 1.125rem;
    background: var(--ds-signal);
}

@media (min-width: 1024px) {
    .ds-auth-warehouse__brand {
        position: absolute;
        left: 4.5rem;
        top: 4rem;
    }
}

.ds-auth-warehouse__card {
    position: relative;
    width: 100%;
    max-width: 30rem;
    background: #fff;
    border-radius: 1.4rem;
    padding: 2.75rem 2rem 2.25rem;
    box-shadow: 0 40px 80px -30px rgb(0 0 0 / 0.6);
    display: flex;
    flex-direction: column;
    gap: 0.75rem;
}

@media (min-width: 640px) {
    .ds-auth-warehouse__card {
        padding: 2.75rem 3rem 2.5rem;
    }
}

.ds-auth-warehouse__tab {
    position: absolute;
    left: 3rem;
    right: 3rem;
    top: 0;
    height: 6px;
    border-radius: 0 0 6px 6px;
    background: var(--ds-signal);
}

.ds-auth-warehouse__card .ds-auth__title {
    margin-bottom: 0.75rem;
    font-size: 1.6rem;
}

/* ---------- Delivery: phone first */
.ds-auth--delivery {
    display: flex;
    flex-direction: column;
    background: #fff;
    max-width: 34rem;
    margin-inline: auto;
}

@media (min-width: 640px) {
    .ds-auth-main:has(.ds-auth--delivery) {
        background: var(--ds-navy);
        padding: 3rem 1rem;
    }

    .ds-auth--delivery {
        min-height: auto;
        border-radius: 1.5rem;
        overflow: hidden;
        box-shadow: 0 40px 80px -30px rgb(0 0 0 / 0.6);
    }
}

.ds-auth-delivery__top {
    background: var(--ds-signal);
    padding: 2.25rem 1.75rem 2rem;
    display: flex;
    flex-direction: column;
    gap: 1.4rem;
}

.ds-auth-delivery__top .ds-company__sub {
    color: var(--ds-navy);
    font-weight: 700;
}

.ds-auth-delivery__top h1 {
    margin: 0;
    font-size: 2.25rem;
    line-height: 1;
    font-weight: 900;
    letter-spacing: -0.035em;
    max-width: 12ch;
}

.ds-auth-delivery__form {
    flex: 1;
    padding: 1.75rem 1.75rem 2.5rem;
    display: flex;
    flex-direction: column;
    gap: 0.5rem;
}

.ds-auth-delivery__form .ds-auth__title {
    margin-top: 0;
    font-size: 1.75rem;
}

.ds-auth--delivery {
    --ds-input-h: 3.5rem;
}

.dark .ds-auth--admin .ds-auth__form-side,
.dark .ds-auth__form-side--white,
.dark .ds-auth-warehouse__card,
.dark .ds-auth--delivery {
    color-scheme: light;
}

/* On yellow backgrounds the initials badge flips to navy. */
.ds-auth-delivery__top .ds-company__logo--initials {
    background: var(--ds-navy);
    color: var(--ds-signal);
}

/* Sign-in pages are always light: readable text even if dark mode slips through. */
.ds-auth {
    color-scheme: light;
}

.ds-auth .fi-input-wrp {
    background-color: #fff;
}

.ds-auth .fi-input,
.ds-auth .fi-input-wrp input {
    color: var(--ds-navy);
    -webkit-text-fill-color: var(--ds-navy);
    caret-color: var(--ds-navy);
}

.ds-auth .fi-input::placeholder {
    color: #8b98a3;
    -webkit-text-fill-color: #8b98a3;
}

/* Safari / Chrome autofill keeps a readable white box. */
.ds-auth input:-webkit-autofill {
    -webkit-box-shadow: 0 0 0 1000px #fff inset;
    -webkit-text-fill-color: var(--ds-navy);
}

/* Uploaded company logo in the panel header. */
.ds-brand__mark--image {
    object-fit: contain;
    border-radius: 0.5rem;
    background: #fff;
}

.ds-brand__name {
    max-width: 11rem;
    overflow: hidden;
    text-overflow: ellipsis;
    white-space: nowrap;
}

/* Delivery attempts history (dispatcher view). */
.ds-attempts {
    display: flex;
    flex-direction: column;
    gap: 0.75rem;
}

.ds-attempts__item {
    padding: 0.875rem 1rem;
    border-radius: var(--ds-radius);
    background: rgb(14 36 51 / 0.04);
}

.dark .ds-attempts__item {
    background: rgb(255 255 255 / 0.05);
}

.ds-attempts__head {
    display: flex;
    flex-wrap: wrap;
    align-items: center;
    justify-content: space-between;
    gap: 0.5rem;
}

.ds-attempts__when,
.ds-attempts__who {
    font-size: 0.85rem;
    color: var(--ds-steel);
}

.ds-attempts__who {
    margin-top: 0.4rem;
}

.ds-attempts__note {
    margin-top: 0.4rem;
    font-size: 0.95rem;
}

.ds-attempts__photos {
    display: flex;
    flex-wrap: wrap;
    gap: 0.5rem;
    margin-top: 0.6rem;
}

.ds-attempts__photos img {
    width: 6rem;
    height: 6rem;
    object-fit: cover;
    border-radius: 0.5rem;
}

/* =================================================================
 * Driver dashboard (Delivery panel) — phone first.
 * ================================================================= */
.ds-driver {
    display: flex;
    flex-direction: column;
    gap: 1.25rem;
    max-width: 40rem;
    color: var(--ds-navy);
}

.dark .ds-driver {
    color: #fff;
}

.ds-driver h2 {
    margin: 0;
    font-size: 1.15rem;
    font-weight: 800;
    display: flex;
    align-items: center;
    gap: 0.5rem;
}

.ds-driver__muted {
    display: block;
    font-size: 0.78rem;
    color: #8fa3b3;
}

.ds-driver__soft {
    display: block;
    font-size: 0.85rem;
    color: var(--ds-steel);
}

/* Trip card */
.ds-driver__trip {
    background: var(--ds-navy);
    color: #fff;
    border-radius: 1.1rem;
    padding: 1.25rem;
    display: flex;
    flex-direction: column;
    gap: 1rem;
}

.ds-driver__trip .ds-driver__soft {
    color: #b7c4cf;
}

.ds-driver__trip-head {
    display: flex;
    justify-content: space-between;
    align-items: flex-start;
    gap: 0.75rem;
}

.ds-driver__trip-no {
    display: block;
    font-size: 1.9rem;
    font-weight: 900;
    letter-spacing: 0.01em;
    line-height: 1.1;
}

.ds-driver__pill {
    padding: 0.35rem 0.8rem;
    border-radius: 999px;
    background: var(--ds-signal);
    color: var(--ds-navy);
    font-size: 0.8rem;
    font-weight: 800;
    white-space: nowrap;
}

.ds-driver__trip-grid {
    display: grid;
    grid-template-columns: repeat(2, minmax(0, 1fr));
    gap: 0.75rem;
    font-size: 0.9rem;
}

.ds-driver__trip-grid strong {
    display: block;
    font-weight: 700;
}

.ds-driver__progress-head {
    display: flex;
    justify-content: space-between;
    align-items: baseline;
    margin-bottom: 0.5rem;
    color: #b7c4cf;
}

.ds-driver__progress-head strong {
    font-size: 1.75rem;
    font-weight: 900;
    color: #fff;
}

.ds-driver__left {
    font-weight: 700;
    color: var(--ds-signal);
}

.ds-driver__bar {
    height: 0.75rem;
    border-radius: 999px;
    background: rgb(255 255 255 / 0.12);
    overflow: hidden;
}

.ds-driver__bar > span {
    display: block;
    height: 100%;
    border-radius: inherit;
    background: var(--ds-signal);
}

.ds-driver__warn {
    margin-top: 0.6rem;
    font-size: 0.85rem;
    color: #ffd7d7;
}

/* All delivered */
.ds-driver__trip--done {
    background: var(--ds-ok);
}

.ds-driver__trip--done .ds-driver__bar {
    background: rgb(255 255 255 / 0.25);
}

.ds-driver__trip--done .ds-driver__bar > span {
    background: #fff;
}

.ds-driver__done-title {
    font-size: 1.8rem;
    font-weight: 900;
    line-height: 1.05;
}

.ds-driver__done-sub {
    color: #d4f0e4;
}

.ds-driver__card {
    background: #fff;
    border-radius: 1rem;
    padding: 1.1rem;
    box-shadow: 0 0 0 1px rgb(14 36 51 / 0.06);
    display: flex;
    flex-direction: column;
    gap: 0.6rem;
}

.dark .ds-driver__card {
    background: rgb(255 255 255 / 0.05);
}

/* Big buttons */
.ds-driver__actions {
    display: grid;
    grid-template-columns: repeat(2, minmax(0, 1fr));
    gap: 0.75rem;
}

.ds-driver__action {
    min-height: 4rem;
    border-radius: 0.9rem;
    display: flex;
    align-items: center;
    justify-content: center;
    gap: 0.6rem;
    font-weight: 800;
    font-size: 1rem;
    background: #fff;
    color: var(--ds-navy);
    box-shadow: inset 0 0 0 1.5px #d5dde3;
}

.ds-driver__action--primary {
    background: var(--ds-signal);
    box-shadow: none;
}

.ds-driver__action:focus-visible {
    outline: 3px solid var(--ds-navy);
    outline-offset: 2px;
}

/* Sections */
.ds-driver__section {
    display: flex;
    flex-direction: column;
    gap: 0.6rem;
}

.ds-driver__section-head {
    display: flex;
    justify-content: space-between;
    align-items: baseline;
    gap: 1rem;
}

.ds-driver__count {
    font-size: 0.8rem;
    padding: 0.1rem 0.55rem;
    border-radius: 999px;
    background: var(--ds-signal);
    color: var(--ds-navy);
}

/* Stop card */
.ds-stop {
    display: flex;
    align-items: center;
    gap: 0.75rem;
    padding: 0.85rem 0.9rem;
    border-radius: 0.9rem;
    background: #fff;
    box-shadow: 0 0 0 1px rgb(14 36 51 / 0.06);
}

.dark .ds-stop {
    background: rgb(255 255 255 / 0.05);
}

.ds-stop--priority {
    background: #fff8db;
    box-shadow: inset 0 0 0 1.5px var(--ds-signal);
}

.ds-stop--problem {
    box-shadow: inset 0 0 0 1.5px #f2c4c4;
}

.ds-stop--soft {
    background: var(--ds-deck);
    box-shadow: none;
}

.dark .ds-stop--priority,
.dark .ds-stop--soft {
    background: rgb(255 255 255 / 0.06);
}

.ds-stop__text {
    flex: 1;
    min-width: 0;
    display: flex;
    flex-direction: column;
    gap: 0.15rem;
}

.ds-stop__label {
    font-size: 0.8rem;
    font-weight: 700;
    color: #b02e2e;
}

.ds-stop__invoice {
    font-weight: 900;
    font-size: 1.02rem;
    word-break: break-word;
}

.ds-stop__name {
    font-weight: 700;
}

.ds-stop__address,
.ds-stop__remark {
    font-size: 0.88rem;
    color: #4a5865;
}

.dark .ds-stop__address,
.dark .ds-stop__remark {
    color: #b7c4cf;
}

.ds-stop__count {
    font-size: 0.82rem;
    font-weight: 700;
    color: #2f6f9f;
}

.ds-stop__call {
    width: 3rem;
    height: 3rem;
    flex: none;
    border-radius: 999px;
    display: grid;
    place-items: center;
    background: var(--ds-navy);
    color: #fff;
}

/* Areas */
.ds-driver__areas {
    background: #fff;
    border-radius: 1rem;
    overflow: hidden;
    box-shadow: 0 0 0 1px rgb(14 36 51 / 0.06);
}

.dark .ds-driver__areas {
    background: rgb(255 255 255 / 0.04);
}

.ds-driver__area + .ds-driver__area {
    border-top: 1px solid #e8edf1;
}

.ds-driver__area-btn {
    width: 100%;
    min-height: 4rem;
    padding: 0.75rem 1rem;
    display: flex;
    align-items: center;
    gap: 0.75rem;
    text-align: left;
}

.ds-driver__area-name {
    flex: 1;
    display: flex;
    flex-direction: column;
    gap: 0.1rem;
}

.ds-driver__area-name span,
.ds-driver__area-count span {
    font-size: 0.85rem;
    color: var(--ds-steel);
}

.ds-driver__area-count {
    display: flex;
    flex-direction: column;
    align-items: flex-end;
}

.ds-driver__area-count strong {
    font-size: 1.15rem;
    font-weight: 900;
}

.ds-driver__chev {
    color: var(--ds-steel);
    transition: transform 0.2s;
}

.ds-driver__chev.is-open {
    transform: rotate(180deg);
}

.ds-driver__stops {
    padding: 0 1rem 0.9rem;
    display: flex;
    flex-direction: column;
    gap: 0.5rem;
}

/* Delivered today */
.ds-driver__list {
    background: #fff;
    border-radius: 1rem;
    padding: 0.25rem 1rem;
    box-shadow: 0 0 0 1px rgb(14 36 51 / 0.06);
}

.dark .ds-driver__list {
    background: rgb(255 255 255 / 0.04);
}

.ds-driver__done-row {
    display: flex;
    align-items: center;
    gap: 0.75rem;
    padding: 0.75rem 0;
}

.ds-driver__done-row + .ds-driver__done-row {
    border-top: 1px solid #e8edf1;
}

.ds-driver__done-row img,
.ds-driver__nophoto {
    width: 3.25rem;
    height: 3.25rem;
    border-radius: 0.6rem;
    object-fit: cover;
    flex: none;
}

.ds-driver__nophoto {
    display: grid;
    place-items: center;
    background: #e4e9ed;
    color: var(--ds-steel);
}

.ds-driver__done-text {
    flex: 1;
    min-width: 0;
    display: flex;
    flex-direction: column;
}

.ds-driver__done-text span,
.ds-driver__done-when span:last-child {
    font-size: 0.85rem;
    color: var(--ds-steel);
}

.ds-driver__done-when {
    display: flex;
    flex-direction: column;
    align-items: flex-end;
}

.ds-driver__ok {
    font-size: 0.82rem;
    font-weight: 700;
    color: var(--ds-ok);
}

/* Not on a trip */
.ds-driver__empty {
    border: 2px dashed #c9d3da;
    border-radius: 1.1rem;
    padding: 2.25rem 1.5rem;
    display: flex;
    flex-direction: column;
    align-items: center;
    text-align: center;
    gap: 0.85rem;
}

.ds-driver__empty h2 {
    font-size: 1.35rem;
}

.ds-driver__empty p {
    max-width: 30ch;
    color: #4a5865;
}

.dark .ds-driver__empty p {
    color: #b7c4cf;
}

.ds-driver__empty-icon {
    width: 4.5rem;
    height: 4.5rem;
    border-radius: 1.25rem;
    display: grid;
    place-items: center;
    background: var(--ds-navy);
    color: var(--ds-signal);
}

@media (prefers-reduced-motion: reduce) {
    .ds-driver__chev {
        transition: none;
    }
}

/* Undo on "Delivered today" */
.ds-driver__done-when {
    gap: 0.3rem;
}

.ds-driver__undo {
    display: flex;
    align-items: center;
    gap: 0.4rem;
}

.ds-driver__undo > span {
    font-size: 0.75rem;
    color: var(--ds-steel);
}

.ds-driver__locked {
    display: inline-flex;
    align-items: center;
    gap: 0.25rem;
    font-size: 0.78rem;
    color: var(--ds-steel);
}

.ds-attempts__item--undo {
    border-left: 3px solid var(--ds-warn, #e08a00);
}

/* ------------------------------------------------------------------ trip board (Delivery Log widgets) */

.ds-board {
    display: flex;
    flex-direction: column;
    gap: 1rem;
}

.ds-board__cards {
    display: grid;
    grid-template-columns: repeat(4, minmax(0, 1fr));
    gap: 0.875rem;
}

@media (max-width: 1024px) {
    .ds-board__cards { grid-template-columns: repeat(2, minmax(0, 1fr)); }
}

.ds-board__card {
    display: flex;
    flex-direction: column;
    gap: 0.6rem;
    padding: 1rem 1.1rem;
    border-radius: var(--ds-radius-lg);
    background: #fff;
    box-shadow: 0 0 0 1px rgb(14 36 51 / 0.06);
    color: var(--ds-navy);
    text-decoration: none;
    transition: box-shadow 0.15s;
}

.ds-board__card:hover { box-shadow: 0 0 0 1px rgb(14 36 51 / 0.2); }
.ds-board__card:focus-visible { outline: 3px solid var(--ds-signal); outline-offset: 2px; }
.ds-board__card.is-active { box-shadow: inset 0 0 0 2px var(--ds-navy); }

.ds-board__card-head {
    display: flex;
    justify-content: space-between;
    align-items: center;
    font-size: 0.875rem;
    font-weight: 600;
    color: #4a5865;
}

.ds-board__card-value {
    font-size: 2.1rem;
    font-weight: 800;
    line-height: 1;
}

.ds-board__card-sub,
.ds-board__muted {
    font-size: 0.8rem;
    color: var(--ds-steel);
}

.ds-board__dot { width: 0.6rem; height: 0.6rem; border-radius: 999px; }
.ds-board__dot--navy { background: var(--ds-navy); }
.ds-board__dot--yellow { background: var(--ds-signal); }
.ds-board__dot--ok { background: var(--ds-ok); }
.ds-board__dot--bad { background: var(--ds-bad); }

.ds-board__bar {
    display: block;
    width: 100%;
    height: 0.4rem;
    border-radius: 999px;
    background: #e8edf1;
    overflow: hidden;
}

.ds-board__bar-fill { display: block; height: 100%; border-radius: 999px; background: var(--ds-navy); }
.ds-board__bar-fill--yellow { background: var(--ds-signal); }
.ds-board__bar-fill--ok { background: var(--ds-ok); }
.ds-board__bar-fill--warn { background: var(--ds-warn); }

.ds-board__panel {
    padding: 1.1rem 1.25rem;
    border-radius: var(--ds-radius-lg);
    background: #fff;
    box-shadow: 0 0 0 1px rgb(14 36 51 / 0.06);
    display: flex;
    flex-direction: column;
    gap: 0.75rem;
}

.ds-board__panel-head {
    display: flex;
    justify-content: space-between;
    align-items: baseline;
}

.ds-board__panel-head h2 { font-size: 1.05rem; font-weight: 800; color: var(--ds-navy); }
.ds-board__panel-head span { font-size: 0.8rem; color: var(--ds-steel); }

.ds-board__attention li {
    display: grid;
    grid-template-columns: 9.5rem minmax(0, 1fr) auto auto;
    gap: 1rem;
    align-items: center;
    padding: 0.7rem 0;
}

.ds-board__attention li + li { border-top: 1px solid #eef1f4; }

.ds-board__attention-text { font-size: 0.9rem; color: var(--ds-navy); }
.ds-board__detail { display: block; font-size: 0.8rem; color: #4a5865; }
.ds-board__truck { white-space: nowrap; }

@media (max-width: 768px) {
    .ds-board__attention li { grid-template-columns: 1fr auto; }
    .ds-board__attention-text { grid-column: 1 / -1; }
    .ds-board__truck { display: none; }
}

.ds-board__tag {
    padding: 0.2rem 0.6rem;
    border-radius: 999px;
    font-size: 0.75rem;
    font-weight: 700;
    text-align: center;
    background: #eef1f4;
    color: #4a5865;
}

.ds-board__tag--bad { background: #fdecea; color: var(--ds-bad); }
.ds-board__tag--warn { background: #fff1dc; color: #9a5b00; }

.ds-board__trends {
    display: grid;
    grid-template-columns: minmax(0, 1.6fr) minmax(0, 1fr);
    gap: 0.875rem;
}

@media (max-width: 1024px) {
    .ds-board__trends { grid-template-columns: 1fr; }
}

.ds-board__chart {
    display: flex;
    align-items: flex-end;
    gap: 0.4rem;
    height: 11rem;
}

.ds-board__col {
    flex: 1;
    display: flex;
    flex-direction: column;
    align-items: center;
    justify-content: flex-end;
    gap: 0.25rem;
    height: 100%;
}

.ds-board__col-n,
.ds-board__col-day { font-size: 0.7rem; color: var(--ds-steel); }

.ds-board__col-bar {
    width: 100%;
    max-width: 1.75rem;
    border-radius: 4px 4px 0 0;
    background: var(--ds-navy);
}

.ds-board__col-bar.is-today { background: var(--ds-signal); }
.ds-board__col-bar.is-zero { background: #d5dde3; }

.ds-board__reason { display: flex; flex-direction: column; gap: 0.25rem; }
.ds-board__reason .ds-board__bar { height: 0.5rem; background: #eef1f4; }
.ds-board__reason-row { display: flex; justify-content: space-between; font-size: 0.875rem; color: var(--ds-navy); }

.dark .ds-board__card,
.dark .ds-board__panel { background: #10283a; box-shadow: 0 0 0 1px rgb(255 255 255 / 0.08); color: #e6edf3; }
.dark .ds-board__card.is-active { box-shadow: inset 0 0 0 2px var(--ds-signal); }
.dark .ds-board__card-head,
.dark .ds-board__detail { color: #b7c4cf; }
.dark .ds-board__panel-head h2,
.dark .ds-board__attention-text,
.dark .ds-board__reason-row { color: #e6edf3; }
.dark .ds-board__attention li + li { border-color: rgb(255 255 255 / 0.08); }
.dark .ds-board__col-bar { background: #7fa3bf; }
.dark .ds-board__col-bar.is-today { background: var(--ds-signal); }

/* ------------------------------------------------------------------ install as an app (PWA) */

.ds-pwa-install { display: none; }
html[data-pwa-installable] .ds-pwa-install { display: block; }

.ds-pwa-sheet:not([hidden]) {
    position: fixed;
    inset: 0;
    z-index: 60;
    display: flex;
    align-items: flex-end;
    justify-content: center;
}

.ds-pwa-sheet__backdrop { position: absolute; inset: 0; background: rgb(14 36 51 / 0.45); }

.ds-pwa-sheet__panel {
    position: relative;
    width: 100%;
    max-width: 30rem;
    padding: 1.4rem 1.4rem calc(1.9rem + env(safe-area-inset-bottom));
    border-radius: 1.4rem 1.4rem 0 0;
    background: #fff;
    color: var(--ds-navy);
    display: flex;
    flex-direction: column;
    gap: 1rem;
}

.ds-pwa-sheet__grip { align-self: center; width: 2.5rem; height: 0.3rem; border-radius: 999px; background: #d5dde3; }
.ds-pwa-sheet__head { display: flex; gap: 0.9rem; align-items: center; }
.ds-pwa-sheet__head img { width: 3.5rem; height: 3.5rem; border-radius: 0.9rem; flex: none; }
.ds-pwa-sheet__head > span { display: flex; flex-direction: column; gap: 0.15rem; }
.ds-pwa-sheet__head strong { font-size: 1.1rem; }
.ds-pwa-sheet__head span span { font-size: 0.875rem; color: #4a5865; }

.ds-pwa-sheet__steps { display: flex; flex-direction: column; gap: 0.6rem; }

.ds-pwa-sheet__steps li {
    display: flex;
    gap: 0.75rem;
    align-items: center;
    padding: 0.75rem 0.9rem;
    border-radius: 0.75rem;
    background: var(--ds-deck);
    font-size: 0.95rem;
}

.ds-pwa-sheet__steps li > span:first-child {
    width: 1.75rem;
    height: 1.75rem;
    flex: none;
    border-radius: 999px;
    background: var(--ds-navy);
    color: var(--ds-signal);
    font-weight: 800;
    display: flex;
    align-items: center;
    justify-content: center;
}

.ds-pwa-share { display: inline-block; padding: 0 0.35rem; border: 1.5px solid #0a84ff; border-radius: 0.35rem; color: #0a84ff; font-size: 0.8rem; }

.ds-pwa-sheet__close,
.ds-pwa-offline button {
    height: 3.1rem;
    border-radius: 0.75rem;
    font: inherit;
    font-weight: 700;
    font-size: 1rem;
    cursor: pointer;
}

.ds-pwa-sheet__close { border: 1.5px solid #d5dde3; background: #fff; color: var(--ds-navy); }

.ds-pwa-offline:not([hidden]) {
    position: fixed;
    inset: 0;
    z-index: 70;
    display: flex;
    align-items: center;
    justify-content: center;
    padding: 1.75rem;
    background: var(--ds-deck);
    color: var(--ds-navy);
}

.ds-pwa-offline__body { width: 100%; max-width: 28rem; display: flex; flex-direction: column; gap: 1.1rem; }

.ds-pwa-offline__icon {
    width: 4.5rem;
    height: 4.5rem;
    border-radius: 1.4rem;
    background: #fff1dc;
    color: var(--ds-warn);
    display: flex;
    align-items: center;
    justify-content: center;
}

.ds-pwa-offline h2 { font-size: 1.75rem; font-weight: 800; line-height: 1.15; }
.ds-pwa-offline p { font-size: 1rem; line-height: 1.5; color: #4a5865; }

.ds-pwa-offline ul {
    padding: 0.9rem 1rem;
    border-radius: 0.9rem;
    background: #fff;
    box-shadow: 0 0 0 1px rgb(14 36 51 / 0.06);
    display: flex;
    flex-direction: column;
    gap: 0.6rem;
    font-size: 0.95rem;
}

.ds-pwa-offline li { display: flex; gap: 0.6rem; }
.ds-pwa-offline .is-ok { color: var(--ds-ok); font-weight: 800; }
.ds-pwa-offline .is-warn { color: var(--ds-warn); font-weight: 800; }
.ds-pwa-offline button { border: 0; background: var(--ds-signal); color: var(--ds-navy); font-weight: 800; height: 3.5rem; }
.ds-pwa-offline button[disabled] { background: #d5dde3; color: #4a5865; }

.ds-pwa-sheet button:focus-visible,
.ds-pwa-offline button:focus-visible { outline: 3px solid var(--ds-navy); outline-offset: 3px; }

/* App icon & favicon page */
.ds-icons-preview {
    display: flex;
    flex-wrap: wrap;
    align-items: center;
    gap: 1.25rem 2rem;
    padding: 1rem 1.25rem;
    border-radius: var(--ds-radius-lg);
    background: #fff;
    box-shadow: 0 0 0 1px rgb(14 36 51 / 0.06);
}

.ds-icons-preview__tab {
    display: flex;
    align-items: center;
    gap: 0.5rem;
    min-width: 12rem;
    padding: 0.5rem 0.9rem;
    border-radius: 0.6rem 0.6rem 0 0;
    background: var(--ds-deck);
    font-size: 0.85rem;
    color: var(--ds-navy);
}

.ds-icons-preview__phone {
    display: flex;
    flex-direction: column;
    align-items: center;
    gap: 0.4rem;
    padding: 0.9rem 1.2rem;
    border-radius: 1rem;
    background: linear-gradient(160deg, #2b4d66, #0e2433);
    color: #fff;
    font-size: 0.75rem;
}

.ds-icons-preview__phone img { border-radius: 0.9rem; }

.ds-icons-preview p {
    flex: 1 1 18rem;
    font-size: 0.85rem;
    line-height: 1.5;
    color: var(--ds-steel);
}

.dark .ds-icons-preview { background: #10283a; box-shadow: 0 0 0 1px rgb(255 255 255 / 0.08); }
.dark .ds-icons-preview__tab { background: #0e2433; color: #e6edf3; }
.dark .ds-icons-preview p { color: #b7c4cf; }

/* Scan progress: left, last scan, problems */
.ds-progress__meta {
    display: flex;
    flex-wrap: wrap;
    gap: 0.35rem 1rem;
    margin-top: 0.6rem;
    font-size: 0.85rem;
    color: var(--ds-steel);
}

.ds-progress__left { font-weight: 700; color: var(--ds-navy); }
.dark .ds-progress__left { color: var(--ds-signal); }
.ds-progress__problems { color: var(--ds-bad); font-weight: 600; }

/* Module boards (Containers, Vehicles, Invoice Issue) — extend the trip board styles */
.ds-board__card--static:hover { box-shadow: 0 0 0 1px rgb(14 36 51 / 0.06); }
.ds-board__card-value.is-alert { color: var(--ds-bad); }
.ds-board__dot--steel { background: var(--ds-steel); }
.ds-board__dot--warn { background: var(--ds-warn); }
.ds-board__bar-fill--teal { background: #3fa7b9; }
.ds-board__bar-fill--bad { background: var(--ds-bad); }
.ds-board__trends--even { grid-template-columns: repeat(2, minmax(0, 1fr)); }

@media (max-width: 1024px) {
    .ds-board__trends--even { grid-template-columns: 1fr; }
}

.ds-board__photos {
    display: grid;
    grid-template-columns: repeat(5, minmax(0, 1fr));
    gap: 0.75rem;
}

@media (max-width: 1024px) {
    .ds-board__photos { grid-template-columns: repeat(2, minmax(0, 1fr)); }
}

.ds-board__photos figure { position: relative; display: flex; flex-direction: column; gap: 0.4rem; margin: 0; }
.ds-board__photos img,
.ds-board__photo-none { width: 100%; height: 7rem; border-radius: 0.6rem; object-fit: cover; background: var(--ds-deck); }
.ds-board__photo-none { display: flex; align-items: center; justify-content: center; font-size: 0.8rem; color: var(--ds-steel); }
.ds-board__photos .ds-board__tag { position: absolute; left: 0.4rem; top: 0.4rem; }
.ds-board__photos figcaption { display: flex; flex-direction: column; font-size: 0.8rem; color: var(--ds-steel); }
.ds-board__photos figcaption strong { font-size: 0.9rem; color: var(--ds-navy); }
.dark .ds-board__photos figcaption strong { color: #e6edf3; }

/* Open issues slider (Invoice Issue widget) */
.ds-slider { display: flex; flex-direction: column; gap: 0.75rem; }
.ds-slider__viewport { overflow: hidden; margin: 0 -0.4rem; }
.ds-slider__track { display: flex; transition: transform 0.5s ease; }
.ds-slider__slide { flex: 0 0 25%; margin: 0; padding: 0 0.4rem; box-sizing: border-box; }

.ds-slider__card {
    height: 100%;
    display: flex;
    flex-direction: column;
    gap: 0.5rem;
    padding: 0.6rem;
    border-radius: 0.8rem;
    background: var(--ds-deck);
}

.ds-slider__photo { position: relative; }
.ds-slider__photo img,
.ds-slider__photo .ds-board__photo-none { width: 100%; height: 8.5rem; border-radius: 0.6rem; object-fit: cover; background: #e3e8ec; display: flex; }
.ds-slider__photo .ds-board__tag { position: absolute; left: 0.4rem; top: 0.4rem; }
.ds-slider__card figcaption { display: flex; flex-direction: column; gap: 0.15rem; font-size: 0.8rem; color: var(--ds-steel); flex: 1; }
.ds-slider__card figcaption strong { font-size: 0.95rem; color: var(--ds-navy); }
.ds-slider__note { color: #4a5865; line-height: 1.35; }

.ds-slider__controls { display: flex; align-items: center; justify-content: center; gap: 0.75rem; }

.ds-slider__arrow {
    width: 2.25rem;
    height: 2.25rem;
    border-radius: 999px;
    border: 1.5px solid #d5dde3;
    background: #fff;
    color: var(--ds-navy);
    display: flex;
    align-items: center;
    justify-content: center;
    cursor: pointer;
}

.ds-slider__dots { display: flex; gap: 0.4rem; }
.ds-slider__dot { width: 0.55rem; height: 0.55rem; border-radius: 999px; border: 0; padding: 0; background: #d5dde3; cursor: pointer; }
.ds-slider__dot.is-active { width: 1.4rem; background: var(--ds-navy); }
.ds-slider__arrow:focus-visible,
.ds-slider__dot:focus-visible { outline: 3px solid var(--ds-signal); outline-offset: 2px; }

.ds-slider__empty { display: flex; align-items: center; gap: 0.5rem; font-size: 0.9rem; color: var(--ds-ok); }

@media (prefers-reduced-motion: reduce) {
    .ds-slider__track { transition: none; }
}

.dark .ds-slider__card { background: #0e2433; }
.dark .ds-slider__card figcaption strong { color: #e6edf3; }
.dark .ds-slider__note { color: #b7c4cf; }
.dark .ds-slider__arrow { background: #10283a; border-color: rgb(255 255 255 / 0.15); color: #e6edf3; }
.dark .ds-slider__dot.is-active { background: var(--ds-signal); }
.ds-slider__counter { min-width: 4.5rem; text-align: center; font-size: 0.85rem; font-weight: 700; color: var(--ds-navy); font-variant-numeric: tabular-nums; }
.dark .ds-slider__counter { color: #e6edf3; }

/* Boxes by hub (Admin dashboard) */
.ds-board__dot--teal { background: #3fa7b9; }
.ds-hubs__head { display: flex; justify-content: space-between; align-items: flex-start; gap: 1rem; flex-wrap: wrap; }
.ds-hubs__head h2 { font-size: 1.05rem; font-weight: 800; color: var(--ds-navy); }
.ds-hubs__legend { display: flex; flex-wrap: wrap; gap: 0.35rem 1rem; margin-top: 0.35rem; font-size: 0.8rem; color: #4a5865; }
.ds-hubs__legend span { display: inline-flex; align-items: center; gap: 0.35rem; }
.ds-hubs__legend i { width: 0.75rem; height: 0.75rem; border-radius: 3px; }
.ds-hubs .is-wait { background: #3fa7b9; }
.ds-hubs .is-load { background: var(--ds-signal); }
.ds-hubs .is-out { background: var(--ds-navy); }
.ds-hubs .is-done { background: var(--ds-ok); }
.ds-hubs__sort { display: flex; gap: 0.35rem; }
.ds-hubs__sort button { height: 2rem; padding: 0 0.75rem; border-radius: 0.5rem; border: 0; background: #eef1f4; color: #4a5865; font-size: 0.8rem; font-weight: 700; cursor: pointer; }
.ds-hubs__sort button.is-active { background: var(--ds-navy); color: #fff; }
.ds-hubs__sort button:focus-visible, .ds-hubs__row:focus-visible { outline: 3px solid var(--ds-signal); outline-offset: 2px; }

.ds-hubs__table { display: flex; flex-direction: column; overflow-x: auto; }
.ds-hubs__row {
    display: grid;
    grid-template-columns: 13rem minmax(8rem, 1fr) 5rem 5rem 5.5rem 5.5rem 6.5rem 5rem;
    align-items: center;
    min-width: 54rem;
    padding: 0.7rem 0.25rem;
    border-top: 1px solid #f0f3f5;
    font-size: 0.9rem;
    color: var(--ds-navy);
    text-decoration: none;
    font-variant-numeric: tabular-nums;
}
.ds-hubs__row > span:nth-child(n + 3) { text-align: right; }
a.ds-hubs__row:hover { background: #f8fafb; }
.ds-hubs__row--head { border-top: 0; font-size: 0.75rem; font-weight: 600; color: var(--ds-steel); }
.ds-hubs__row--total { font-weight: 800; background: #f8fafb; border-top: 1px solid #e8edf1; }
.ds-hubs__name { display: flex; flex-direction: column; }
.ds-hubs__name small { font-size: 0.75rem; color: var(--ds-steel); }
.ds-hubs__bar { display: flex; align-items: center; gap: 0.6rem; padding-right: 1rem; }
.ds-hubs__bar b { min-width: 2.5rem; text-align: right; font-size: 0.85rem; }
.ds-hubs__track { flex: 1; display: flex; height: 0.85rem; border-radius: 4px; overflow: hidden; background: var(--ds-deck); }
.ds-hubs__track span { display: block; height: 100%; }
.ds-hubs .is-good { color: var(--ds-ok); font-weight: 700; background: none; }
.ds-hubs .is-muted { color: #4a5865; }
.ds-hubs .is-bad { color: var(--ds-bad); font-weight: 700; }

.dark .ds-hubs__row { color: #e6edf3; border-color: rgb(255 255 255 / 0.08); }
.dark a.ds-hubs__row:hover, .dark .ds-hubs__row--total { background: #0e2433; }
.dark .ds-hubs__head h2 { color: #e6edf3; }
.dark .ds-hubs .is-out { background: #7fa3bf; }
.dark .ds-hubs__track { background: #0e2433; }
.dark .ds-hubs__sort button { background: #0e2433; color: #b7c4cf; }
.dark .ds-hubs__sort button.is-active { background: var(--ds-signal); color: var(--ds-navy); }
.dark .ds-hubs .is-muted { color: #b7c4cf; }

/* Partner hub: your boxes as steps */
.ds-hubsteps { display: flex; flex-direction: column; gap: 0.75rem; }
.ds-hubsteps h2 { font-size: 1.05rem; font-weight: 800; color: var(--ds-navy); }
.ds-hubsteps__row { display: grid; grid-template-columns: repeat(4, minmax(0, 1fr)); gap: 0.75rem; counter-reset: step; }
@media (max-width: 900px) { .ds-hubsteps__row { grid-template-columns: repeat(2, minmax(0, 1fr)); } }
.ds-hubsteps__step {
    display: flex; flex-direction: column; gap: 0.35rem;
    padding: 1rem 1.1rem; border-radius: var(--ds-radius-lg); background: #fff;
    box-shadow: 0 0 0 1px rgb(14 36 51 / 0.06); border-top: 4px solid var(--ds-navy);
}
.ds-hubsteps__step.is-wait { border-top-color: #3fa7b9; }
.ds-hubsteps__step.is-load { border-top-color: var(--ds-signal); }
.ds-hubsteps__step.is-done { border-top-color: var(--ds-ok); }
.ds-hubsteps__label { font-size: 0.85rem; font-weight: 600; color: #4a5865; }
.ds-hubsteps__value { font-size: 2rem; font-weight: 800; line-height: 1; color: var(--ds-navy); font-variant-numeric: tabular-nums; }
.ds-hubsteps__sub, .ds-hubsteps__note { font-size: 0.8rem; color: var(--ds-steel); }
.ds-hubsteps__alert {
    display: flex; align-items: center; gap: 1rem; padding: 1rem 1.1rem;
    border-radius: var(--ds-radius-lg); background: #fff8db; box-shadow: 0 0 0 1px #f3d77a; color: var(--ds-navy);
}
.ds-hubsteps__alert > span { flex: 1; display: flex; flex-direction: column; gap: 0.15rem; font-size: 0.9rem; }
.ds-hubsteps__alert > span > span { color: #4a5865; }
@media (max-width: 640px) { .ds-hubsteps__alert { flex-wrap: wrap; } }
.dark .ds-hubsteps h2, .dark .ds-hubsteps__value { color: #e6edf3; }
.dark .ds-hubsteps__step { background: #10283a; box-shadow: 0 0 0 1px rgb(255 255 255 / 0.08); }
.dark .ds-hubsteps__label { color: #b7c4cf; }
.dark .ds-hubsteps__alert { background: rgb(120 90 0 / 0.25); box-shadow: 0 0 0 1px rgb(243 215 122 / 0.4); color: #e6edf3; }
.dark .ds-hubsteps__alert > span > span { color: #d8c690; }

/* ------------------------------------------------------------------ partner hub (Company) panel */
.ds-co { display: flex; flex-direction: column; gap: 1rem; }
.ds-co__h2 { font-size: 1.05rem; font-weight: 800; color: var(--ds-navy); margin-bottom: 1rem; }
.ds-co__link { font-size: 0.85rem; font-weight: 700; color: #2f6f9f; white-space: nowrap; }
.ds-co__num { font-variant-numeric: tabular-nums; }

.ds-co__tabs { display: flex; gap: 0.35rem; }
.ds-co__tabs button { height: 2.1rem; padding: 0 0.85rem; border-radius: 0.5rem; border: 0; background: #eef1f4; color: #4a5865; font-size: 0.85rem; font-weight: 700; cursor: pointer; }
.ds-co__tabs button.is-active { background: var(--ds-navy); color: #fff; }

.ds-co__empty { display: flex; flex-direction: column; align-items: center; gap: 0.35rem; padding: 2.5rem 1rem; border-radius: var(--ds-radius-lg); background: #fff; color: var(--ds-steel); text-align: center; box-shadow: 0 0 0 1px rgb(14 36 51 / 0.06); }
.ds-co__empty strong { color: var(--ds-navy); font-size: 1rem; }

/* incoming boxes */
.ds-co__areas { display: flex; flex-direction: column; gap: 0.5rem; }
.ds-co__area {
    display: grid; grid-template-columns: 1.4rem minmax(0, 1fr) minmax(6rem, 12rem) 4rem 8.5rem; gap: 1rem; align-items: center;
    width: 100%; padding: 0.8rem 1rem; border: 0; border-radius: 0.8rem; background: #fff; color: var(--ds-navy); text-align: left; cursor: pointer;
    box-shadow: 0 0 0 1px rgb(14 36 51 / 0.06);
}
.ds-co__area.is-on { background: #fff8db; box-shadow: inset 0 0 0 2px var(--ds-signal); }
.ds-co__area:focus-visible { outline: 3px solid var(--ds-signal); outline-offset: 2px; }
.ds-co__check { width: 1.4rem; height: 1.4rem; border-radius: 0.4rem; display: flex; align-items: center; justify-content: center; font-weight: 900; color: transparent; box-shadow: inset 0 0 0 2px #b7c4cf; }
.ds-co__area.is-on .ds-co__check { background: var(--ds-navy); color: var(--ds-signal); box-shadow: none; }
.ds-co__area-name { display: flex; flex-direction: column; min-width: 0; }
.ds-co__area-name small { font-size: 0.75rem; color: var(--ds-steel); overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.ds-co__age { justify-self: end; padding: 0.2rem 0.6rem; border-radius: 999px; font-size: 0.75rem; font-weight: 700; white-space: nowrap; }
.ds-co__age.is-ok { background: #e3f5ed; color: var(--ds-ok); }
.ds-co__age.is-warn { background: #fff1dc; color: #9a5b00; }
.ds-co__age.is-bad { background: #fdecea; color: var(--ds-bad); }
@media (max-width: 768px) { .ds-co__area { grid-template-columns: 1.4rem 1fr 3rem; } .ds-co__area .ds-board__bar, .ds-co__area .ds-co__age { display: none; } }

.ds-co__oldest { display: grid; grid-template-columns: 8rem 1fr 1.2fr 7rem 6rem; gap: 0.75rem; align-items: center; padding: 0.6rem 0; border-top: 1px solid #eef1f4; font-size: 0.9rem; }
.ds-co__oldest--head { border-top: 0; font-size: 0.75rem; font-weight: 600; color: var(--ds-steel); }

.ds-co__tripbar {
    position: sticky; bottom: 0.75rem; z-index: 5; display: flex; align-items: center; gap: 0.75rem;
    padding: 0.9rem 1.1rem; border-radius: var(--ds-radius-lg); background: var(--ds-navy); color: #fff;
}
.ds-co__tripbar > span { flex: 1; display: flex; flex-direction: column; }
.ds-co__tripbar strong { font-size: 1.05rem; }
.ds-co__tripbar small { color: #b7c4cf; font-size: 0.8rem; }

/* drivers */
.ds-co__driver { display: grid; grid-template-columns: 2rem 2.5rem minmax(0, 1fr) 5.5rem 9rem 6.5rem minmax(0, 1fr); gap: 0.85rem; align-items: center; padding: 0.7rem 0; border-top: 1px solid #eef1f4; font-size: 0.9rem; }
.ds-co__driver--head { border-top: 0; font-size: 0.75rem; font-weight: 600; color: var(--ds-steel); }
.ds-co__rank { font-weight: 800; color: #8a97a2; text-align: center; }
.ds-co__avatar { width: 2.5rem; height: 2.5rem; border-radius: 999px; background: #24465f; color: #fff; display: flex; align-items: center; justify-content: center; font-weight: 800; font-size: 0.85rem; text-transform: uppercase; }
.ds-co__rate { display: flex; flex-direction: column; gap: 0.25rem; }
.ds-co__rate b.is-ok { color: var(--ds-ok); }
.ds-co__rate b.is-warn { color: var(--ds-warn); }
@media (max-width: 900px) { .ds-co__driver { grid-template-columns: 2rem 2.5rem 1fr 4rem; } .ds-co__driver > :nth-child(n + 5) { display: none; } }

/* not delivered */
.ds-co__group { border-left: 4px solid var(--ds-warn); }
.ds-co__group.is-danger { border-left-color: var(--ds-bad); }
.ds-co__group.is-info, .ds-co__group.is-gray { border-left-color: #3fa7b9; }
.ds-co__group-head { display: flex; align-items: center; gap: 1rem; flex-wrap: wrap; }
.ds-co__group-head h2 { font-size: 1.05rem; font-weight: 800; color: var(--ds-navy); }
.ds-co__group-head h2 span { font-weight: 600; font-size: 0.9rem; color: var(--ds-steel); }
.ds-co__tip { flex: 1; font-size: 0.85rem; color: #4a5865; }
.ds-co__retry { display: grid; grid-template-columns: 7.5rem minmax(0, 1fr) minmax(0, 1fr) 4.5rem 7.5rem auto; gap: 0.75rem; align-items: center; padding: 0.55rem 0; border-top: 1px solid #eef1f4; font-size: 0.9rem; }
.ds-co__tries { font-size: 0.75rem; font-weight: 700; color: var(--ds-steel); }
.ds-co__tries.is-bad { color: var(--ds-bad); }
.ds-co__retry-actions { display: flex; gap: 0.4rem; justify-content: flex-end; }
@media (max-width: 900px) { .ds-co__retry { grid-template-columns: 1fr auto; } .ds-co__retry > :nth-child(n + 2):not(.ds-co__retry-actions) { display: none; } }

/* track a box */
.ds-co__search { display: flex; align-items: center; gap: 0.6rem; padding: 0.4rem 0.4rem 0.4rem 0.9rem; border-radius: 0.8rem; background: #fff; box-shadow: 0 0 0 2px var(--ds-signal); color: var(--ds-steel); }
.ds-co__search input { flex: 1; min-width: 0; border: 0; background: transparent; font-size: 1.05rem; font-weight: 600; color: var(--ds-navy); outline: none; box-shadow: none; }
.ds-co__search--small { box-shadow: 0 0 0 1px #d5dde3; padding: 0.15rem 0.75rem; width: 15rem; }
.ds-co__search--small input { font-size: 0.9rem; font-weight: 500; padding: 0.45rem 0; }
.ds-co__track { display: grid; grid-template-columns: minmax(0, 1fr) 20rem; gap: 1rem; align-items: start; }
@media (max-width: 1024px) { .ds-co__track { grid-template-columns: 1fr; } }
.ds-co__timeline { display: flex; flex-direction: column; }
.ds-co__timeline li { position: relative; display: grid; grid-template-columns: 1.6rem minmax(0, 1fr) auto; gap: 0.75rem; padding-bottom: 1.1rem; }
.ds-co__timeline li:not(:last-child)::before { content: ''; position: absolute; left: 0.5rem; top: 1.2rem; bottom: 0; width: 2px; background: #e3e8ec; }
.ds-co__dot { width: 1.1rem; height: 1.1rem; margin-top: 0.15rem; border-radius: 999px; background: #fff; box-shadow: inset 0 0 0 3px #b7c4cf; z-index: 1; }
.ds-co__timeline li.is-ok .ds-co__dot { background: var(--ds-ok); box-shadow: none; }
.ds-co__timeline li.is-warn .ds-co__dot { background: var(--ds-warn); box-shadow: none; }
.ds-co__event { display: flex; flex-direction: column; gap: 0.15rem; font-size: 0.9rem; color: var(--ds-navy); }
.ds-co__event > span { color: #4a5865; font-size: 0.85rem; }
.ds-co__event img { margin-top: 0.4rem; width: 10rem; height: 6.5rem; object-fit: cover; border-radius: 0.6rem; }
.ds-co__timeline time { font-size: 0.8rem; white-space: nowrap; }
.ds-co__boxcard { gap: 0.4rem; }
.ds-co__boxno { font-size: 1.3rem; color: var(--ds-navy); }
.ds-co__boxcard dl { display: grid; gap: 0.2rem; margin-top: 0.5rem; padding-top: 0.75rem; border-top: 1px solid #eef1f4; font-size: 0.9rem; }
.ds-co__boxcard dt { color: var(--ds-steel); font-size: 0.8rem; margin-top: 0.4rem; }
.ds-co__boxcard dd { color: var(--ds-navy); }
.ds-co__boxcard dd a { font-weight: 700; color: #2f6f9f; margin-left: 0.4rem; }
.ds-co__status { align-self: flex-start; padding: 0.2rem 0.7rem; border-radius: 999px; font-size: 0.8rem; font-weight: 800; background: #e6edf3; color: var(--ds-navy); white-space: nowrap; }
.ds-co__status.is-ok, .ds-co__status.is-done { background: #e3f5ed; color: var(--ds-ok); }
.ds-co__status.is-loading { background: #fff6d6; color: #8a6a00; }

/* dashboard */
.ds-co__hello { display: flex; align-items: center; gap: 0.75rem; flex-wrap: wrap; margin-bottom: 0.5rem; }
.ds-co__hello > div { flex: 1; min-width: 14rem; }
.ds-co__hello-title { font-size: 1.6rem; font-weight: 800; color: var(--ds-navy); line-height: 1.2; }
.ds-co__today { display: grid; grid-template-columns: minmax(0, 1.5fr) minmax(0, 1fr); gap: 0.875rem; align-items: start; }
.ds-co__today--even { grid-template-columns: repeat(2, minmax(0, 1fr)); }
@media (max-width: 1024px) { .ds-co__today, .ds-co__today--even { grid-template-columns: 1fr; } }
.ds-co__trip { display: grid; grid-template-columns: 2.5rem minmax(0, 1fr) 10rem 6.5rem; gap: 0.85rem; align-items: center; padding: 0.65rem 0; border-top: 1px solid #eef1f4; }
.ds-co__trip .ds-co__status { justify-self: end; }
@media (max-width: 640px) { .ds-co__trip { grid-template-columns: 2.5rem 1fr; } .ds-co__trip > :nth-child(n + 3) { grid-column: 2; justify-self: start; } }
.ds-co__attn { display: grid; grid-template-columns: auto minmax(0, 1fr) auto; gap: 0.75rem; align-items: center; padding: 0.55rem 0; border-top: 1px solid #eef1f4; font-size: 0.85rem; }

.dark .ds-co__area, .dark .ds-co__empty { background: #10283a; color: #e6edf3; box-shadow: 0 0 0 1px rgb(255 255 255 / 0.08); }
.dark .ds-co__area.is-on { background: rgb(246 190 0 / 0.12); }
.dark .ds-co__hello-title, .dark .ds-co__h2, .dark .ds-co__group-head h2, .dark .ds-co__event, .dark .ds-co__boxno, .dark .ds-co__boxcard dd, .dark .ds-co__empty strong { color: #e6edf3; }
.dark .ds-co__search { background: #10283a; }
.dark .ds-co__search input { color: #e6edf3; }
.dark .ds-co__tabs button { background: #0e2433; color: #b7c4cf; }
.dark .ds-co__tabs button.is-active { background: var(--ds-signal); color: var(--ds-navy); }
.dark .ds-co__driver, .dark .ds-co__retry, .dark .ds-co__trip, .dark .ds-co__attn, .dark .ds-co__oldest { border-color: rgb(255 255 255 / 0.08); }
.ds-co__clear { height: 2.25rem; padding: 0 0.9rem; border-radius: 0.5rem; border: 1.5px solid rgb(255 255 255 / 0.35); background: transparent; color: #fff; font-weight: 700; font-size: 0.85rem; cursor: pointer; }
.ds-co__clear:hover { background: rgb(255 255 255 / 0.1); }

/* ------------------------------------------------------------------ box photos */
.ds-ph { display: flex; flex-direction: column; gap: 0.7rem; margin-top: 0.9rem; padding: 0.9rem 1rem; border-radius: var(--ds-radius); background: #fff; box-shadow: 0 0 0 1px rgb(14 36 51 / 0.08); }
.ds-ph__cond > span { display: block; font-size: 0.8rem; font-weight: 700; color: var(--ds-navy); margin-bottom: 0.4rem; }
.ds-ph__cond > div { display: grid; grid-template-columns: repeat(4, 1fr); gap: 0.4rem; }
.ds-ph__chip { min-height: 2.5rem; border-radius: 0.6rem; font-size: 0.85rem; font-weight: 700; background: #e3f5ed; color: #17895e; }
.ds-ph__chip.is-damaged { background: #fdecea; color: #cf3b3b; }
.ds-ph__chip.is-wet { background: #e3f0fb; color: #1f6fb2; }
.ds-ph__chip.is-open { background: #fff1dc; color: #9a5b00; }
.ds-ph__chip.is-on { color: #fff; background: #17895e; }
.ds-ph__chip.is-damaged.is-on { background: #cf3b3b; }
.ds-ph__chip.is-wet.is-on { background: #1f6fb2; }
.ds-ph__chip.is-open.is-on { background: #9a5b00; }
.ds-ph__tip { margin: 0; padding: 0.55rem 0.75rem; border-radius: 0.6rem; background: #fff8db; color: #6b4a00; font-size: 0.82rem; }
.ds-ph__note { width: 100%; border: 1px solid #d5dce2; border-radius: 0.6rem; padding: 0.5rem 0.7rem; font-size: 0.875rem; background: #fff; color: var(--ds-navy); }
.ds-ph__shots { display: flex; flex-wrap: wrap; align-items: center; gap: 0.4rem; }
.ds-ph__shots img { width: 3.5rem; height: 3.5rem; object-fit: cover; border-radius: 0.5rem; }
.ds-ph__shots span { font-size: 0.78rem; color: var(--ds-steel); margin-left: 0.25rem; }
.ds-ph__add { display: flex; align-items: center; justify-content: center; gap: 0.5rem; min-height: 2.9rem; border-radius: 0.7rem; background: var(--ds-navy); color: #fff; font-weight: 700; }
.ds-ph__add:disabled { opacity: 0.7; }
.ds-ph__batch { display: flex; align-items: center; gap: 0.5rem; padding: 0.6rem 0.75rem; border-radius: 0.6rem; background: var(--ds-navy); color: #fff; font-size: 0.82rem; }
.ds-ph__batch span { flex: 1; }
.ds-ph__batch button { padding: 0.4rem 0.8rem; border-radius: 0.5rem; background: var(--ds-signal); color: var(--ds-navy); font-weight: 800; }
.ds-ph__batch button.is-skip { background: #24465f; color: #fff; }
.ds-ph__err { margin: 0; color: var(--ds-bad); font-size: 0.82rem; }
.ds-gm__status.is-good { color: var(--ds-ok); }
.ds-gm__status.is-damaged { color: var(--ds-bad); }
.ds-gm__status.is-wet { color: #1f6fb2; }
.ds-gm__status.is-open { color: var(--ds-warn); }
.ds-phs { display: flex; flex-direction: column; gap: 0.75rem; }
.ds-phs__big { width: 100%; max-height: 26rem; object-fit: contain; border-radius: var(--ds-radius); background: #000; }
.ds-phs__thumbs { display: flex; flex-wrap: wrap; gap: 0.5rem; }
.ds-phs__thumbs button { width: 6rem; border-radius: 0.5rem; overflow: hidden; opacity: 0.7; text-align: left; font-size: 0.7rem; background: var(--ds-deck); }
.ds-phs__thumbs button.is-on { opacity: 1; box-shadow: 0 0 0 3px var(--ds-signal); }
.ds-phs__thumbs img { width: 100%; height: 4.2rem; object-fit: cover; }
.ds-phs__thumbs span { display: block; padding: 0.15rem 0.35rem; color: var(--ds-navy); }
.ds-ps__row { display: grid; grid-template-columns: auto 1fr auto; align-items: center; padding: 0.55rem 0; border-top: 1px solid #eef1f4; }
/* layout helpers used by the photo pages */
.ds-tp { display: flex; flex-direction: column; gap: 1rem; }
.ds-tp__recent { display: flex; flex-direction: column; margin: 0; padding: 0; list-style: none; }
.ds-tp__recent li { display: grid; grid-template-columns: minmax(0, 1fr) auto minmax(0, 1fr); gap: 0.75rem; padding: 0.45rem 0; border-top: 1px solid #eef1f4; font-size: 0.85rem; }
.ds-gm input[type=number] { border: 1px solid #d5dce2; border-radius: 0.5rem; padding: 0.4rem 0.6rem; background: #fff; color: var(--ds-navy); font-size: 0.875rem; }
.ds-gm__field { display: flex; flex-direction: column; gap: 0.3rem; font-size: 0.8rem; color: var(--ds-steel); }
.ds-gm__grid { display: grid; grid-template-columns: repeat(auto-fill, minmax(14rem, 1fr)); gap: 0.9rem; }
.ds-gm__check { display: flex; align-items: center; gap: 0.6rem; font-size: 0.875rem; }
.ds-gm__save { display: flex; justify-content: flex-end; }
.ds-gm__status { font-size: 0.78rem; font-weight: 600; color: var(--ds-steel); }

/* ------------------------------------------------------------------ Box Photos (v2) */
.ds-bp {
    --bp-bg: #f3f5f7; --bp-surf: #ffffff; --bp-raised: #f6f8fa; --bp-line: rgb(14 36 51 / 0.09);
    --bp-text: #0e2433; --bp-muted: #5b6b78; --bp-pill-on: #0e2433; --bp-pill-on-text: #ffffff;
    --bp-ok: #17895e; --bp-bad: #d64236; --bp-wet: #2f7fc4; --bp-warn: #b97412; --bp-gold: #f6be00;
    --bp-shadow: 0 18px 40px rgb(14 36 51 / 0.08);
    display: flex; flex-direction: column; gap: 1.1rem; color: var(--bp-text); padding-bottom: 6rem;
}
.dark .ds-bp {
    --bp-surf: #122230; --bp-raised: #172b3a; --bp-line: rgb(255 255 255 / 0.08);
    --bp-text: #e9eff3; --bp-muted: #8ea2b0; --bp-pill-on: #e9eff3; --bp-pill-on-text: #0b1620;
    --bp-ok: #2fb37f; --bp-bad: #ef5a4f; --bp-wet: #4f9be0; --bp-warn: #e8a33a; --bp-shadow: 0 18px 40px rgb(0 0 0 / 0.35);
}
.ds-bp__head { display: flex; align-items: flex-end; justify-content: space-between; gap: 1.25rem; flex-wrap: wrap; }
.ds-bp__head h1 { margin: 0; font-size: 2.1rem; font-weight: 900; letter-spacing: -0.02em; line-height: 1.1; }
.ds-bp__head p { margin: 0.35rem 0 0; color: var(--bp-muted); }
.ds-bp__stats { display: flex; gap: 0.5rem; }
.ds-bp__stats span { display: flex; flex-direction: column; align-items: flex-end; padding: 0.5rem 0.9rem; border-radius: 0.9rem; background: var(--bp-surf); box-shadow: inset 0 0 0 1px var(--bp-line); }
.ds-bp__stats strong { font-size: 1.25rem; font-variant-numeric: tabular-nums; line-height: 1.1; }
.ds-bp__stats small { font-size: 0.72rem; color: var(--bp-muted); }
.ds-bp__stats .is-bad strong { color: var(--bp-bad); }
.ds-bp__stats .is-wet strong { color: var(--bp-wet); }
.ds-bp__search { display: flex; align-items: center; gap: 0.85rem; height: 3.9rem; padding: 0 1.2rem; border-radius: 1.1rem; background: var(--bp-surf); color: var(--bp-muted);
    box-shadow: inset 0 0 0 1px var(--bp-line), 0 0 0 4px rgb(246 190 0 / 0.12); }
.ds-bp__search:focus-within { box-shadow: inset 0 0 0 2px var(--bp-gold), 0 0 0 5px rgb(246 190 0 / 0.18); }
.ds-bp__search input { flex: 1; min-width: 0; border: 0; outline: 0; background: transparent; color: var(--bp-text); font-size: 1.15rem; font-weight: 700; letter-spacing: 0.01em; }
.ds-bp__search input::placeholder { color: var(--bp-muted); font-weight: 500; }
.ds-bp__search input::-webkit-search-cancel-button { display: none; }
.ds-bp__clear { width: 1.9rem; height: 1.9rem; border-radius: 50%; background: var(--bp-raised); color: var(--bp-muted); font-size: 0.75rem; }
.ds-bp__hint { font-size: 0.75rem; padding: 0.3rem 0.6rem; border-radius: 0.5rem; background: var(--bp-raised); white-space: nowrap; }
.ds-bp__empty { display: flex; flex-direction: column; align-items: center; gap: 0.6rem; padding: 4.5rem 1.25rem; border-radius: 1.5rem; background: var(--bp-surf); box-shadow: inset 0 0 0 1px var(--bp-line); text-align: center; }
.ds-bp__empty.is-small { padding: 2.5rem 1.25rem; }
.ds-bp__empty-icon { display: grid; place-items: center; width: 4rem; height: 4rem; border-radius: 1.25rem; background: var(--bp-raised); color: var(--bp-gold); margin-bottom: 0.4rem; }
.ds-bp__empty h2 { margin: 0; font-size: 1.35rem; font-weight: 800; letter-spacing: -0.01em; }
.ds-bp__empty p { margin: 0; max-width: 30rem; color: var(--bp-muted); line-height: 1.5; }
.ds-bp__recent { display: flex; flex-wrap: wrap; justify-content: center; align-items: center; gap: 0.45rem; margin-top: 0.5rem; }
.ds-bp__recent span { font-size: 0.8rem; color: var(--bp-muted); }
.ds-bp__recent button { height: 2.1rem; padding: 0 0.85rem; border-radius: 0.65rem; background: var(--bp-raised); box-shadow: inset 0 0 0 1px var(--bp-line); font-weight: 700; font-size: 0.85rem; color: var(--bp-text); }
.ds-bp__pills { display: flex; flex-wrap: wrap; align-items: center; gap: 0.45rem; }
.ds-bp__pills button { display: inline-flex; align-items: center; gap: 0.4rem; height: 2.2rem; padding: 0 0.9rem; border-radius: 999px; font-size: 0.82rem; font-weight: 700;
    background: var(--bp-surf); color: var(--bp-text); box-shadow: inset 0 0 0 1px var(--bp-line); }
.ds-bp__pills button.is-on { background: var(--bp-pill-on); color: var(--bp-pill-on-text); box-shadow: none; }
.ds-bp__sep { width: 1px; height: 1.4rem; margin: 0 0.3rem; background: var(--bp-line); }
.ds-bp__dot { display: inline-block; width: 0.55rem; height: 0.55rem; border-radius: 50%; background: var(--bp-muted); flex: none; }
.ds-bp__dot.is-ok { background: var(--bp-ok); box-shadow: 0 0 0 3px color-mix(in srgb, var(--bp-ok) 22%, transparent); }
.ds-bp__dot.is-bad { background: var(--bp-bad); box-shadow: 0 0 0 3px color-mix(in srgb, var(--bp-bad) 22%, transparent); }
.ds-bp__dot.is-wet { background: var(--bp-wet); box-shadow: 0 0 0 3px color-mix(in srgb, var(--bp-wet) 22%, transparent); }
.ds-bp__dot.is-warn { background: var(--bp-warn); box-shadow: 0 0 0 3px color-mix(in srgb, var(--bp-warn) 22%, transparent); }
.ds-bp__count { margin: 0; font-size: 0.82rem; color: var(--bp-muted); }
.ds-bp__layout { display: grid; grid-template-columns: minmax(0, 1fr) minmax(20rem, 29rem); gap: 1.25rem; align-items: start; }
.ds-bp__list { display: flex; flex-direction: column; gap: 0.8rem; min-width: 0; }
.ds-bp__box { display: flex; flex-direction: column; gap: 0.9rem; padding: 1.1rem 1.25rem; border-radius: 1.15rem; background: var(--bp-surf); box-shadow: inset 0 0 0 1px var(--bp-line); transition: box-shadow 0.15s; }
.ds-bp__box.is-open { box-shadow: 0 0 0 2px var(--bp-gold), var(--bp-shadow); }
.ds-bp__boxhead { display: grid; grid-template-columns: auto auto auto 1fr; align-items: center; gap: 0.3rem 0.6rem; text-align: left; color: inherit; }
.ds-bp__inv { font-size: 1.3rem; font-weight: 800; letter-spacing: -0.01em; font-variant-numeric: tabular-nums; }
.ds-bp__n { justify-self: end; grid-column: 4; font-size: 0.78rem; color: var(--bp-muted); }
.ds-bp__who { grid-column: 1 / -1; font-size: 0.82rem; color: var(--bp-muted); }
.ds-bp__chip { display: inline-flex; align-items: center; padding: 0.15rem 0.6rem; border-radius: 999px; font-size: 0.72rem; font-weight: 800; color: var(--bp-muted); background: var(--bp-raised); }
.ds-bp__chip.is-ok { color: var(--bp-ok); background: color-mix(in srgb, var(--bp-ok) 14%, transparent); }
.ds-bp__chip.is-bad { color: var(--bp-bad); background: color-mix(in srgb, var(--bp-bad) 14%, transparent); }
.ds-bp__chip.is-wet { color: var(--bp-wet); background: color-mix(in srgb, var(--bp-wet) 14%, transparent); }
.ds-bp__chip.is-warn { color: var(--bp-warn); background: color-mix(in srgb, var(--bp-warn) 14%, transparent); }
.ds-bp__journey { display: flex; flex-wrap: wrap; align-items: center; gap: 0.4rem 0; margin: 0; padding: 0; list-style: none; }
.ds-bp__journey li { display: inline-flex; align-items: center; gap: 0.45rem; font-size: 0.76rem; font-weight: 600; color: var(--bp-muted); }
.ds-bp__journey li + li::before { content: ''; width: 1.4rem; height: 2px; margin: 0 0.45rem; background: var(--bp-line); border-radius: 2px; }
.ds-bp__thumbs { display: flex; flex-wrap: wrap; gap: 0.6rem; }
.ds-bp__thumb { position: relative; display: flex; flex-direction: column; gap: 0.3rem; width: 6.5rem; }
.ds-bp__img { position: relative; display: block; width: 6.5rem; height: 4.8rem; border-radius: 0.75rem; overflow: hidden; background: var(--bp-raised); }
.ds-bp__img img { width: 100%; height: 100%; object-fit: cover; }
.ds-bp__img .ds-bp__dot { position: absolute; left: 0.45rem; bottom: 0.45rem; }
.ds-bp__thumb.is-cur .ds-bp__img { outline: 2px solid var(--bp-gold); outline-offset: 2px; }
.ds-bp__thumb small { font-size: 0.68rem; color: var(--bp-muted); white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
.ds-bp__tick { position: absolute; right: 0.35rem; top: 0.35rem; display: grid; place-items: center; width: 1.4rem; height: 1.4rem; border-radius: 0.45rem; font-size: 0.75rem; font-weight: 900;
    background: rgb(11 22 32 / 0.5); color: transparent; box-shadow: inset 0 0 0 1.5px rgb(255 255 255 / 0.85); }
.ds-bp__thumb.is-sel .ds-bp__tick { background: var(--bp-gold); color: #0e2433; box-shadow: none; }
.ds-bp__card { display: flex; flex-direction: column; gap: 0.75rem; padding: 0.85rem 0.95rem; border-radius: 0.95rem; }
.ds-bp__card.is-ok { --c: var(--bp-ok); }
.ds-bp__card.is-warn { --c: var(--bp-warn); }
.ds-bp__card { background: color-mix(in srgb, var(--c) 9%, transparent); box-shadow: inset 0 0 0 1px color-mix(in srgb, var(--c) 35%, transparent); }
.ds-bp__cardhead { display: flex; align-items: center; gap: 0.7rem; }
.ds-bp__cardhead > span:nth-child(2) { flex: 1; min-width: 0; display: flex; flex-direction: column; }
.ds-bp__cardhead strong { color: var(--c); font-size: 0.92rem; }
.ds-bp__cardhead small { font-size: 0.75rem; color: var(--bp-muted); white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
.ds-bp__cardhead em { font-style: normal; font-size: 0.75rem; color: var(--bp-muted); }
.ds-bp__badge { display: grid; place-items: center; width: 2rem; height: 2rem; border-radius: 0.65rem; background: var(--c); color: #0b1620; font-weight: 900; flex: none; }
.ds-bp__cardnote { margin: 0; font-size: 0.8rem; color: var(--bp-muted); font-style: italic; }
.ds-bp__viewer { position: sticky; top: 5rem; display: flex; flex-direction: column; gap: 0.85rem; padding: 0.9rem; border-radius: 1.35rem; background: var(--bp-surf); box-shadow: inset 0 0 0 1px var(--bp-line); }
.ds-bp__big { position: relative; aspect-ratio: 4 / 3; border-radius: 0.9rem; overflow: hidden; background: #000; }
.ds-bp__big img { width: 100%; height: 100%; object-fit: contain; }
.ds-bp__pos { position: absolute; right: 0.6rem; top: 0.6rem; padding: 0.2rem 0.55rem; border-radius: 999px; background: rgb(14 36 51 / 0.72); color: #fff; font-size: 0.75rem; font-variant-numeric: tabular-nums; }
.ds-bp__nav { position: absolute; top: 50%; transform: translateY(-50%); width: 2.2rem; height: 2.2rem; border-radius: 50%; background: rgb(14 36 51 / 0.6); color: #fff; font-size: 1.3rem; line-height: 1; }
.ds-bp__nav.is-prev { left: 0.6rem; }
.ds-bp__nav.is-next { right: 0.6rem; }
.ds-bp__strip { display: flex; gap: 0.45rem; overflow-x: auto; }
.ds-bp__strip button { flex: none; width: 4.4rem; height: 3.3rem; border-radius: 0.6rem; overflow: hidden; opacity: 0.55; }
.ds-bp__strip button.is-on { opacity: 1; outline: 2px solid var(--bp-gold); outline-offset: 2px; }
.ds-bp__strip img { width: 100%; height: 100%; object-fit: cover; }
.ds-bp__vhead { display: flex; align-items: flex-start; justify-content: space-between; gap: 0.75rem; }
.ds-bp__vhead > span:first-child { display: flex; flex-direction: column; gap: 0.15rem; min-width: 0; }
.ds-bp__vhead strong { font-size: 1.05rem; }
.ds-bp__vhead small { font-size: 0.8rem; color: var(--bp-muted); }
.ds-bp__quote { margin: 0; padding: 0.6rem 0.85rem; border-radius: 0.7rem; background: var(--bp-raised); font-style: italic; font-size: 0.88rem; border-left: 3px solid var(--bp-gold); }
.ds-bp__meta { display: grid; grid-template-columns: 6rem 1fr; gap: 0.45rem 0.75rem; margin: 0; font-size: 0.85rem; }
.ds-bp__meta dt { color: var(--bp-muted); }
.ds-bp__meta dd { margin: 0; overflow-wrap: anywhere; }
.ds-bp__meta .is-mono { font-family: ui-monospace, SFMono-Regular, Menlo, monospace; font-size: 0.8rem; }
.ds-bp__vactions { display: grid; grid-template-columns: 1fr 1fr; gap: 0.5rem; }
.ds-bp__vactions a, .ds-bp__vactions button { display: flex; align-items: center; justify-content: center; height: 2.6rem; border-radius: 0.75rem; font-size: 0.88rem; font-weight: 700;
    background: var(--bp-raised); color: var(--bp-text); box-shadow: inset 0 0 0 1px var(--bp-line); }
.ds-bp__del { align-self: flex-start; font-size: 0.8rem; color: var(--bp-bad); text-decoration: underline; }
.ds-bp__dock { position: fixed; left: 50%; bottom: 1.5rem; z-index: 40; transform: translateX(-50%); display: flex; align-items: center; gap: 0.6rem; padding: 0.55rem 0.55rem 0.55rem 0.85rem;
    border-radius: 1.25rem; background: #0e2433; color: #fff; box-shadow: 0 24px 60px rgb(0 0 0 / 0.4), inset 0 0 0 1px rgb(255 255 255 / 0.08); }
.ds-bp__dockn { display: grid; place-items: center; min-width: 1.9rem; height: 1.9rem; padding: 0 0.4rem; border-radius: 999px; background: var(--bp-gold); color: #0e2433; font-weight: 900; font-variant-numeric: tabular-nums; }
.ds-bp__docktext { display: flex; flex-direction: column; margin-right: 1rem; }
.ds-bp__docktext small { font-size: 0.72rem; color: #9fb3c1; }
.ds-bp__dock > button { height: 2.5rem; padding: 0 0.95rem; border-radius: 0.8rem; font-weight: 700; font-size: 0.88rem; }
.ds-bp__dock > .is-ghost { color: #9fb3c1; }
.ds-bp__dock > .is-dark { background: #24465f; color: #fff; }
.ds-bp__panel { padding: 1rem 1.2rem; border-radius: 1.15rem; background: var(--bp-surf); box-shadow: inset 0 0 0 1px var(--bp-line); }
.ds-bp__panel h3 { margin: 0 0 0.4rem; font-size: 0.95rem; font-weight: 800; }
.ds-bp__mails { margin: 0; padding: 0; list-style: none; }
.ds-bp__mails li { display: grid; grid-template-columns: minmax(0, 1fr) auto minmax(0, 1fr); gap: 0.75rem; padding: 0.5rem 0; border-top: 1px solid var(--bp-line); font-size: 0.85rem; }
.ds-bp__mails small { color: var(--bp-muted); text-align: right; }
@media (max-width: 64rem) { .ds-bp__layout { grid-template-columns: 1fr; } .ds-bp__viewer { position: static; order: -1; } }
@media (max-width: 40rem) { .ds-bp__hint, .ds-bp__stats { display: none; } .ds-bp__dock { left: 0.75rem; right: 0.75rem; transform: none; flex-wrap: wrap; } }
.ds-phs__link { font-size: 0.8rem; text-decoration: underline; }

/* ------------------------------------------------------------------ Scan app (/scan) */
.fi-panel-scan, .fi-panel-scan .fi-layout, .fi-panel-scan .fi-main-ctn { background: #0a1219; }
.fi-panel-scan .fi-main { padding: 0 !important; max-width: none !important; }
.fi-panel-scan .fi-page > .fi-header, .fi-panel-scan .fi-page-header-main-ctn > .fi-header { display: none; }
.fi-panel-scan .fi-page-content, .fi-panel-scan .fi-page-main { gap: 0 !important; }
.ds-sa {
    --sa-text: #eef3f6; --sa-muted: #7f93a1; --sa-line: rgb(255 255 255 / 0.07); --sa-glass: rgb(255 255 255 / 0.045);
    --sa-gold: #f6be00; --sa-ok: #34c38f; --sa-bad: #ff6b5e; --sa-wet: #5aa8ff; --sa-warn: #f0a93b;
    position: fixed; inset: 0; z-index: 20; overflow: hidden auto; color: var(--sa-text); font-feature-settings: 'tnum';
    background: radial-gradient(120% 70% at 0% 0%, #15293a 0%, #0a1219 55%);
    -webkit-tap-highlight-color: transparent;
}
.ds-sa button { cursor: pointer; }
.ds-sa__screen { min-height: 100%; box-sizing: border-box; display: flex; flex-direction: column; gap: 1.25rem; max-width: 34rem; margin: 0 auto;
    padding: calc(env(safe-area-inset-top) + 1.25rem) 1.35rem calc(env(safe-area-inset-bottom) + 1.5rem); animation: sa-in .35s ease-out; }
@keyframes sa-in { from { opacity: 0; transform: translateY(8px); } to { opacity: 1; transform: none; } }
@keyframes sa-up { from { transform: translateY(100%); } to { transform: none; } }
@keyframes sa-pulse { from { box-shadow: 0 0 0 0 rgb(52 195 143 / 0.55); } to { box-shadow: 0 0 0 22px rgb(52 195 143 / 0); } }
@keyframes sa-shake { 0%,100% { transform: none; } 20% { transform: translateX(-8px); } 40% { transform: translateX(7px); } 60% { transform: translateX(-5px); } 80% { transform: translateX(3px); } }
@keyframes sa-sweep { 0% { top: 12%; opacity: 0; } 15%, 85% { opacity: 1; } 100% { top: 86%; opacity: 0; } }
@keyframes sa-ring { from { stroke-dashoffset: 302; } }
.ds-sa__hello { display: flex; align-items: center; justify-content: space-between; gap: 1rem; }
.ds-sa__hello > span:first-child { display: flex; flex-direction: column; gap: 0.25rem; }
.ds-sa__hello small { font-size: 0.875rem; color: var(--sa-muted); }
.ds-sa__hello strong { font-size: 1.85rem; font-weight: 700; letter-spacing: -0.025em; line-height: 1.15; }
.ds-sa__avatar { display: grid; place-items: center; width: 2.75rem; height: 2.75rem; border-radius: 50%; flex: none; font-weight: 800; color: #0a1219; background: linear-gradient(135deg, #f6be00, #e08a00); }
.ds-sa__today { display: flex; align-items: center; gap: 1.1rem; padding: 1.1rem; border-radius: 1.6rem; background: var(--sa-glass); box-shadow: inset 0 0 0 1px var(--sa-line); }
.ds-sa__today dl { flex: 1; display: grid; grid-template-columns: 1fr auto; gap: 0.6rem 0.75rem; margin: 0; font-size: 0.9rem; }
.ds-sa__today dt { color: var(--sa-muted); }
.ds-sa__today dd { margin: 0; font-weight: 700; }
.ds-sa .is-bad { color: #ff8a7e; }
.ds-sa__ring { position: relative; flex: none; width: 5.25rem; height: 5.25rem; }
.ds-sa__ring svg { width: 100%; height: 100%; transform: rotate(-90deg); }
.ds-sa__ring circle { fill: none; stroke-width: 9; }
.ds-sa__ring .is-track { stroke: rgb(255 255 255 / 0.08); }
.ds-sa__ring .is-fill { stroke: var(--sa-gold); stroke-linecap: round; stroke-dasharray: 289; transition: stroke-dashoffset .6s cubic-bezier(.2,.8,.2,1); }
.ds-sa__ring .is-fill.is-ok { stroke: var(--sa-ok); animation: sa-ring 1.1s cubic-bezier(.2,.8,.2,1); }
.ds-sa__ring > span { position: absolute; inset: 0; display: flex; flex-direction: column; align-items: center; justify-content: center; }
.ds-sa__ring > span strong { font-size: 1.35rem; letter-spacing: -0.02em; }
.ds-sa__ring > span small { font-size: 0.65rem; color: var(--sa-muted); }
.ds-sa__ring.is-small { width: 3.25rem; height: 3.25rem; }
.ds-sa__ring.is-small circle { stroke-width: 10; }
.ds-sa__ring.is-small b { font-size: 0.72rem; }
.ds-sa__ring.is-tiny { width: 3rem; height: 3rem; }
.ds-sa__ring.is-tiny circle { stroke-width: 11; }
.ds-sa__ring.is-big { width: 9.5rem; height: 9.5rem; align-self: center; margin-top: 1.5rem; }
.ds-sa__ring.is-big circle { stroke-width: 7; }
.ds-sa__ring.is-big i { display: grid; place-items: center; width: 4.75rem; height: 4.75rem; border-radius: 50%; background: rgb(52 195 143 / 0.14); color: var(--sa-ok); }
.ds-sa__ring.is-big i svg { width: 2.4rem; height: 2.4rem; transform: none; }
.ds-sa__label { margin: 0 0 -0.6rem; font-size: 0.8rem; font-weight: 600; color: var(--sa-muted); }
.ds-sa__list { display: flex; flex-direction: column; border-radius: 1.6rem; background: var(--sa-glass); box-shadow: inset 0 0 0 1px var(--sa-line); overflow: hidden; }
.ds-sa__row { display: flex; align-items: center; gap: 0.9rem; width: 100%; padding: 0.95rem 1rem; text-align: left; color: inherit; transition: background .2s, transform .12s; }
.ds-sa__row + .ds-sa__row { box-shadow: inset 0 1px 0 var(--sa-line); }
.ds-sa__row:active { background: rgb(255 255 255 / 0.05); transform: scale(.99); }
.ds-sa__chip { display: grid; place-items: center; width: 2.65rem; height: 2.65rem; border-radius: 0.9rem; flex: none; color: var(--sa-gold); background: rgb(246 190 0 / 0.1); box-shadow: inset 0 0 0 1px rgb(246 190 0 / 0.18); }
.ds-sa__chip svg { width: 1.25rem; height: 1.25rem; }
.ds-sa__rowtext { flex: 1; display: flex; flex-direction: column; gap: 0.1rem; }
.ds-sa__rowtext strong { font-size: 1rem; }
.ds-sa__rowtext small { font-size: 0.8rem; color: var(--sa-muted); }
.ds-sa__chev { font-size: 1.5rem; color: #4f6472; line-height: 1; }
.ds-sa__foot { margin-top: auto; display: flex; align-items: center; justify-content: space-between; gap: 0.75rem; font-size: 0.8rem; color: var(--sa-muted); }
.ds-sa__online { display: inline-flex; align-items: center; gap: 0.5rem; }
.ds-sa__online i { width: 0.45rem; height: 0.45rem; border-radius: 50%; background: var(--sa-ok); box-shadow: 0 0 0 4px rgb(52 195 143 / 0.18); }
.ds-sa__footlinks { display: flex; gap: 0.9rem; }
.ds-sa__footlinks button { color: var(--sa-muted); text-decoration: underline; }
.ds-sa__footlinks .ds-pwa-install { display: none; }
html[data-pwa-installable] .ds-sa__footlinks .ds-pwa-install { display: inline; }
.ds-sa__note { padding: 0.9rem 1rem; border-radius: 1.1rem; background: rgb(255 255 255 / 0.035); font-size: 0.875rem; color: #a9b8c2; line-height: 1.5; }
.ds-sa__pill { align-self: flex-start; display: inline-flex; align-items: center; gap: 0.4rem; height: 2.4rem; padding: 0 0.9rem 0 0.7rem; border-radius: 999px; background: rgb(255 255 255 / 0.06); color: inherit; font-weight: 600; font-size: 0.875rem; }
.ds-sa__title { display: flex; flex-direction: column; gap: 0.25rem; }
.ds-sa__title small { font-size: 0.875rem; color: var(--sa-muted); }
.ds-sa__title strong { font-size: 1.75rem; font-weight: 700; letter-spacing: -0.025em; }
.ds-sa__choice { display: flex; align-items: center; gap: 0.9rem; width: 100%; padding: 1.1rem; border-radius: 1.5rem; text-align: left; color: inherit; background: var(--sa-glass); box-shadow: inset 0 0 0 1px var(--sa-line); animation: sa-in .35s ease-out both; transition: transform .12s; }
.ds-sa__choice:active { transform: scale(.98); }
.ds-sa__choicetext { flex: 1; min-width: 0; display: flex; flex-direction: column; gap: 0.3rem; }
.ds-sa__choicetext strong { font-size: 1.1rem; letter-spacing: -0.01em; }
.ds-sa__choicetext small { font-size: 0.8rem; color: var(--sa-muted); }
.ds-sa__choicetext .is-num { color: #c9d5dc; }
.ds-sa__scan { padding: 0; max-width: none; gap: 0; position: relative; min-height: 100dvh; }
.ds-sa__cam { position: absolute; inset: 0; background: radial-gradient(90% 60% at 50% 38%, #2a3a45, #0b141b 75%); overflow: hidden; }
.ds-sa__cam video { position: absolute; inset: 0; width: 100%; height: 100%; object-fit: cover; }
.ds-sa__frame { position: absolute; left: 50%; top: 38%; width: min(72vw, 17rem); height: min(46vw, 11rem); transform: translate(-50%, -50%); }
.ds-sa__frame i { position: absolute; width: 2.1rem; height: 2.1rem; border: 3px solid #fff; transition: border-color .15s; }
.ds-sa__frame i:nth-child(1) { left: 0; top: 0; border-right: 0; border-bottom: 0; border-top-left-radius: 1.1rem; }
.ds-sa__frame i:nth-child(2) { right: 0; top: 0; border-left: 0; border-bottom: 0; border-top-right-radius: 1.1rem; }
.ds-sa__frame i:nth-child(3) { left: 0; bottom: 0; border-right: 0; border-top: 0; border-bottom-left-radius: 1.1rem; }
.ds-sa__frame i:nth-child(4) { right: 0; bottom: 0; border-left: 0; border-top: 0; border-bottom-right-radius: 1.1rem; }
.ds-sa__frame.is-hit i { border-color: var(--sa-ok); }
.ds-sa__sweep { position: absolute; left: 0.75rem; right: 0.75rem; height: 2px; border-radius: 2px; background: linear-gradient(90deg, transparent, var(--sa-gold), transparent); box-shadow: 0 0 14px var(--sa-gold); animation: sa-sweep 2.4s ease-in-out infinite; }
.ds-sa__camtext { position: absolute; left: 1.5rem; right: 1.5rem; top: 58%; margin: 0; text-align: center; font-size: 0.875rem; color: rgb(238 243 246 / 0.8); }
.ds-sa__camtext.is-error, .ds-sa__camtext.is-hint { top: 60%; padding: 0.6rem 0.8rem; border-radius: 0.8rem; background: rgb(10 18 25 / 0.75); color: #ffd8d3; }
.ds-sa__controls { position: absolute; left: 0; right: 0; bottom: 0; display: flex; flex-direction: column; gap: 1rem; padding: 1rem 1.25rem calc(env(safe-area-inset-bottom) + 1.6rem); background: linear-gradient(180deg, transparent, rgb(10 18 25 / 0.85) 40%); }
.ds-sa__type { display: flex; align-items: center; height: 3rem; padding: 0 0.35rem 0 1rem; border-radius: 1rem; background: rgb(10 18 25 / 0.6); backdrop-filter: blur(14px); -webkit-backdrop-filter: blur(14px); box-shadow: inset 0 0 0 1px rgb(255 255 255 / 0.1); }
.ds-sa__type input { flex: 1; min-width: 0; border: 0; outline: 0; background: transparent; color: var(--sa-text); font-size: 1rem; font-weight: 600; }
.ds-sa__type input::placeholder { color: var(--sa-muted); font-weight: 500; }
.ds-sa__type button { width: 2.4rem; height: 2.4rem; border-radius: 0.75rem; background: rgb(255 255 255 / 0.1); color: var(--sa-text); font-size: 1.1rem; }
.ds-sa__buttons { display: grid; grid-template-columns: 1fr auto 1fr; align-items: center; justify-items: center; }
.ds-sa__round { grid-column: 1; display: grid; place-items: center; width: 3.25rem; height: 3.25rem; border-radius: 50%; background: rgb(255 255 255 / 0.1); backdrop-filter: blur(10px); color: var(--sa-text); }
.ds-sa__round svg { width: 1.35rem; height: 1.35rem; }
.ds-sa__round.is-on { background: var(--sa-gold); color: #0a1219; }
.ds-sa__round.is-text { grid-column: 3; font-size: 0.78rem; font-weight: 700; }
.ds-sa__shutter { grid-column: 2; display: grid; place-items: center; width: 5.4rem; height: 5.4rem; border-radius: 50%; box-shadow: 0 0 0 4px rgb(255 255 255 / 0.9); transition: transform .12s; }
.ds-sa__shutter:active { transform: scale(.94); }
.ds-sa__shutter > span { display: grid; place-items: center; width: 4.4rem; height: 4.4rem; border-radius: 50%; background: rgb(255 255 255 / 0.15); color: #fff; transition: background .25s; }
.ds-sa__shutter > span.is-live { background: var(--sa-gold); color: #0a1219; }
.ds-sa__shutter svg { width: 1.75rem; height: 1.75rem; }
.ds-sa__bar { position: absolute; top: calc(env(safe-area-inset-top) + 0.75rem); left: 1rem; right: 1rem; z-index: 2; display: flex; align-items: center; gap: 0.75rem; padding: 0.5rem; border-radius: 1.5rem;
    background: rgb(10 18 25 / 0.55); backdrop-filter: blur(18px); -webkit-backdrop-filter: blur(18px); box-shadow: inset 0 0 0 1px rgb(255 255 255 / 0.08); }
.ds-sa__back { display: grid; place-items: center; width: 2.5rem; height: 2.5rem; border-radius: 50%; flex: none; background: rgb(255 255 255 / 0.08); color: var(--sa-text); font-size: 1.3rem; }
.ds-sa__bartext { flex: 1; min-width: 0; display: flex; flex-direction: column; }
.ds-sa__bartext small { font-size: 0.75rem; color: #9fb0bc; }
.ds-sa__bartext strong { font-size: 0.95rem; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
.ds-sa__count { display: flex; flex-direction: column; align-items: flex-end; padding-right: 0.5rem; }
.ds-sa__count strong { font-size: 1.05rem; }
.ds-sa__count small { font-size: 0.7rem; color: #9fb0bc; }
.ds-sa__sheet { position: fixed; left: 0; right: 0; bottom: 0; z-index: 25; max-width: 34rem; margin: 0 auto; display: flex; flex-direction: column; gap: 0.95rem; padding: 0.6rem 1.25rem calc(env(safe-area-inset-bottom) + 1.6rem);
    border-radius: 1.9rem 1.9rem 0 0; background: rgb(15 24 32 / 0.985); backdrop-filter: blur(24px); -webkit-backdrop-filter: blur(24px);
    box-shadow: 0 -20px 50px rgb(0 0 0 / 0.45), inset 0 1px 0 rgb(255 255 255 / 0.08); animation: sa-up .38s cubic-bezier(.2,.9,.2,1); }
.ds-sa__sheet.is-bad { background: rgb(32 16 18 / 0.985); box-shadow: 0 -20px 50px rgb(0 0 0 / 0.45), inset 0 1px 0 rgb(255 107 94 / 0.25); }
.ds-sa__sheet.is-warn { background: rgb(34 26 12 / 0.985); }
.ds-sa__grab { align-self: center; width: 2.5rem; height: 0.3rem; border-radius: 3px; background: rgb(255 255 255 / 0.2); }
.ds-sa__hit { display: flex; align-items: center; gap: 0.85rem; }
.ds-sa__hit > span:nth-child(2) { flex: 1; min-width: 0; display: flex; flex-direction: column; gap: 0.15rem; }
.ds-sa__hit strong { font-size: 1.7rem; letter-spacing: -0.02em; line-height: 1.05; overflow-wrap: anywhere; }
.ds-sa__hit small { font-size: 0.82rem; color: #6fd6ad; }
.ds-sa__sheet.is-bad .ds-sa__hit small { color: #ff9d93; }
.ds-sa__sheet.is-warn .ds-sa__hit small { color: #f3c98a; }
.ds-sa__hit em { font-style: normal; padding: 0.3rem 0.7rem; border-radius: 999px; background: rgb(255 255 255 / 0.07); font-size: 0.75rem; font-weight: 600; color: #c9d5dc; }
.ds-sa__hit.is-shake { animation: sa-shake .45s ease-in-out .3s; }
.ds-sa__mark { display: grid; place-items: center; width: 3.1rem; height: 3.1rem; border-radius: 50%; flex: none; font-weight: 900; font-size: 1.4rem; }
.ds-sa__mark svg { width: 1.5rem; height: 1.5rem; }
.ds-sa__mark.is-ok { background: var(--sa-ok); color: #0a1219; animation: sa-pulse 1s ease-out; }
.ds-sa__mark.is-bad { background: var(--sa-bad); color: #fff; }
.ds-sa__mark.is-warn { background: var(--sa-warn); color: #0a1219; }
.ds-sa__msg { margin: 0; font-size: 0.95rem; line-height: 1.5; color: #e9cfcc; }
.ds-sa__who { display: flex; align-items: center; gap: 0.75rem; padding: 0.75rem 0.9rem; border-radius: 1.1rem; background: rgb(255 255 255 / 0.04); }
.ds-sa__who > span:first-child { display: grid; place-items: center; width: 2.25rem; height: 2.25rem; border-radius: 50%; flex: none; background: rgb(255 255 255 / 0.08); font-size: 0.8rem; font-weight: 700; }
.ds-sa__who > span:last-child { display: flex; flex-direction: column; min-width: 0; }
.ds-sa__who small { font-size: 0.8rem; color: var(--sa-muted); }
.ds-sa__seg { position: relative; display: grid; grid-template-columns: repeat(4, 1fr); padding: 4px; border-radius: 1rem; background: rgb(255 255 255 / 0.05); }
.ds-sa__segthumb { position: absolute; top: 4px; bottom: 4px; width: calc((100% - 8px) / 4); border-radius: 0.75rem; transition: left .28s cubic-bezier(.2,.9,.2,1), background .28s; background: var(--sa-ok); }
.ds-sa__segthumb.is-damaged { background: var(--sa-bad); }
.ds-sa__segthumb.is-wet { background: var(--sa-wet); }
.ds-sa__segthumb.is-open { background: var(--sa-warn); }
.ds-sa__seg button { position: relative; z-index: 1; display: flex; align-items: center; justify-content: center; gap: 0.35rem; height: 2.65rem; font-size: 0.8rem; font-weight: 700; color: #c9d5dc; transition: color .2s; }
.ds-sa__seg button.is-on { color: #0a1219; }
.ds-sa__seg i { width: 0.45rem; height: 0.45rem; border-radius: 50%; }
.ds-sa__seg i.is-good { background: var(--sa-ok); }
.ds-sa__seg i.is-damaged { background: var(--sa-bad); }
.ds-sa__seg i.is-wet { background: var(--sa-wet); }
.ds-sa__seg i.is-open { background: var(--sa-warn); }
.ds-sa__seg button.is-on i { background: #0a1219; }
.ds-sa__note-in { height: 2.9rem; padding: 0 1rem; border: 0; border-radius: 0.9rem; background: rgb(255 255 255 / 0.06); color: var(--sa-text); font-size: 0.95rem; box-shadow: inset 0 0 0 1px rgb(255 255 255 / 0.08); }
.ds-sa__photos { display: flex; flex-wrap: wrap; align-items: center; gap: 0.6rem; }
.ds-sa__shot img { width: 3.5rem; height: 3.5rem; border-radius: 0.9rem; object-fit: cover; box-shadow: inset 0 0 0 1px rgb(255 255 255 / 0.15); animation: sa-in .25s ease-out; }
.ds-sa__addphoto { flex: 1; min-width: 10rem; display: flex; align-items: center; justify-content: center; gap: 0.5rem; height: 3.5rem; border-radius: 1rem; background: rgb(255 255 255 / 0.06); box-shadow: inset 0 0 0 1px rgb(255 255 255 / 0.1); color: var(--sa-text); font-weight: 600; }
.ds-sa__addphoto svg { width: 1.25rem; height: 1.25rem; }
.ds-sa__err { width: 100%; margin: 0; font-size: 0.8rem; color: #ff9d93; }
.ds-sa__primary { height: 3.6rem; border-radius: 1.15rem; background: var(--sa-gold); color: #0a1219; font-size: 1.05rem; font-weight: 700; transition: transform .12s; }
.ds-sa__secondary { height: 3rem; border-radius: 1rem; background: rgb(255 255 255 / 0.06); color: var(--sa-text); font-size: 0.95rem; font-weight: 600; }
.ds-sa__primary:active, .ds-sa__secondary:active { transform: scale(.98); }
.ds-sa__sheet .fi-btn { height: 3.4rem; border-radius: 1.1rem; }
.ds-sa__done { align-items: stretch; text-align: center; }
.ds-sa__done h2 { margin: 0.5rem 0 0; font-size: 1.75rem; font-weight: 700; letter-spacing: -0.025em; }
.ds-sa__done > p { margin: 0; color: var(--sa-muted); }
.ds-sa__totals { display: grid; grid-template-columns: repeat(3, 1fr); margin-top: 0.75rem; border-radius: 1.4rem; background: var(--sa-glass); box-shadow: inset 0 0 0 1px var(--sa-line); }
.ds-sa__totals span { display: flex; flex-direction: column; gap: 0.15rem; padding: 1rem 0.4rem; }
.ds-sa__totals span + span { box-shadow: inset 1px 0 0 var(--sa-line); }
.ds-sa__totals strong { font-size: 1.5rem; }
.ds-sa__totals small { font-size: 0.75rem; color: var(--sa-muted); }
.ds-sa__done .ds-sa__note { text-align: left; }
.ds-sa__done .ds-sa__primary { margin-top: auto; }
@media (prefers-reduced-motion: reduce) { .ds-sa *, .ds-sa *::before { animation: none !important; transition: none !important; } }
/* scan app sign-in */
.ds-auth--scan .ds-auth-delivery__top h1 { max-width: 14ch; }
.ds-sa__waiting { padding: 0.2rem 0.6rem; border-radius: 999px; font-size: 0.72rem; font-weight: 700; color: var(--sa-gold); background: rgb(246 190 0 / 0.12); white-space: nowrap; }
.ds-sa__waiting.is-none { color: var(--sa-muted); background: rgb(255 255 255 / 0.05); }
.ds-sa__choice.is-finished { opacity: 0.5; }
.ds-sa__choice.is-finished .ds-sa__ring .is-fill { stroke: var(--sa-ok); }
.ds-sa__more { align-self: center; padding: 0.5rem 1rem; border-radius: 999px; font-size: 0.85rem; font-weight: 600; color: var(--sa-muted); text-decoration: underline; }

/* ------------------------------------------------------------------ Driver app (delivery home) */
.fi-panel-delivery .fi-main:has(.ds-dr) { padding: 0 !important; max-width: none !important; }
.fi-panel-delivery .fi-page:has(.ds-dr) .fi-header { display: none; }
.ds-sa__avatar.is-green { background: linear-gradient(135deg, #34c38f, #1f9a6c); }
.ds-sa__ring.is-mid { width: 6rem; height: 6rem; }
.ds-sa__ring.is-mid > span strong { font-size: 1.5rem; }
.ds-sa__ring.is-mid > span small { font-size: 0.6rem; text-align: center; max-width: 4.5rem; line-height: 1.2; }
.ds-sa__ring .is-fill.is-green { stroke: var(--sa-ok); }
.ds-sa__today dd.is-ok { color: #6fd6ad; }
.ds-sa__today dd.is-warn { color: var(--sa-warn); }
.ds-dr__scanbtn { display: flex; align-items: center; justify-content: center; gap: 0.6rem; height: 4rem; border-radius: 1.4rem; font-size: 1.1rem; font-weight: 800; box-shadow: 0 14px 34px rgb(246 190 0 / 0.22); }
.ds-dr__scanbtn svg { width: 1.5rem; height: 1.5rem; }
.ds-dr__labelrow { display: flex; justify-content: space-between; align-items: baseline; margin-bottom: -0.6rem; }
.ds-dr__labelrow .ds-sa__label { margin: 0; }
.ds-dr__labelrow button { color: var(--sa-gold); font-size: 0.82rem; font-weight: 700; }
.ds-sa__list.is-warn { box-shadow: inset 0 0 0 1px rgb(240 169 59 / 0.35); }
.ds-sa__list.is-warn .ds-sa__rowtext strong { color: #f3c98a; }
.ds-dr__done { cursor: default; }
.ds-dr__thumb { width: 2.6rem; height: 2.6rem; border-radius: 0.7rem; object-fit: cover; flex: none; }
.ds-dr__undo { padding: 0.45rem 0.7rem; border-radius: 0.7rem; background: rgb(255 255 255 / 0.08); color: var(--sa-text); font-size: 0.75rem; font-weight: 700; white-space: nowrap; }
.ds-dr__office { font-size: 0.72rem; color: var(--sa-muted); white-space: nowrap; }
.ds-dr__crew { display: flex; flex-direction: column; gap: 0.5rem; padding: 0.75rem 0.9rem; border-radius: 1.1rem; background: rgb(255 255 255 / 0.035); font-size: 0.82rem; color: #a9b8c2; }
.ds-dr__crew span { display: flex; align-items: center; gap: 0.6rem; }
.ds-dr__crew i { display: grid; place-items: center; width: 1.9rem; height: 1.9rem; border-radius: 50%; background: rgb(255 255 255 / 0.08); font-style: normal; font-weight: 700; font-size: 0.7rem; color: var(--sa-text); }
.ds-dr__celebrate { display: flex; flex-direction: column; align-items: center; gap: 0.5rem; text-align: center; padding: 1rem 0; }
.ds-dr__celebrate strong { font-size: 1.5rem; letter-spacing: -0.02em; }
.ds-dr__celebrate p { margin: 0; color: var(--sa-muted); }
.ds-sa__empty { display: flex; flex-direction: column; align-items: center; gap: 0.6rem; padding: 3rem 1rem; text-align: center; border-radius: 1.6rem; background: var(--sa-glass); box-shadow: inset 0 0 0 1px var(--sa-line); }
.ds-sa__empty-icon { display: grid; place-items: center; width: 3.5rem; height: 3.5rem; border-radius: 1.1rem; background: rgb(246 190 0 / 0.1); color: var(--sa-gold); }
.ds-sa__empty-icon svg { width: 1.6rem; height: 1.6rem; }
.ds-sa__empty strong { font-size: 1.2rem; }
.ds-sa__empty p { margin: 0; color: var(--sa-muted); font-size: 0.9rem; line-height: 1.5; }
.ds-dr__listhead { display: flex; align-items: center; gap: 0.7rem; }
.ds-dr__listhead strong { flex: 1; font-size: 1.6rem; font-weight: 700; letter-spacing: -0.025em; }
.ds-dr__scanmini { display: grid; place-items: center; width: 2.75rem; height: 2.75rem; border-radius: 0.9rem; background: var(--sa-gold); color: #0a1219; }
.ds-dr__scanmini svg { width: 1.25rem; height: 1.25rem; }
.ds-dr__search { display: flex; align-items: center; gap: 0.6rem; height: 3rem; padding: 0 0.9rem; border-radius: 1rem; background: rgb(255 255 255 / 0.05); box-shadow: inset 0 0 0 1px var(--sa-line); color: var(--sa-muted); }
.ds-dr__search svg { width: 1.1rem; height: 1.1rem; flex: none; }
.ds-dr__search input { flex: 1; min-width: 0; border: 0; outline: 0; background: transparent; color: var(--sa-text); font-size: 1rem; }
.ds-dr__search input::-webkit-search-cancel-button { filter: invert(1); }
.ds-sa__seg.is-3 { grid-template-columns: repeat(3, 1fr); }
.ds-sa__seg.is-3 .ds-sa__segthumb { width: calc((100% - 8px) / 3); }
.ds-sa__segthumb.is-light { background: var(--sa-text); }
.ds-sa__seg.is-3 button { font-size: 0.74rem; }
.ds-dr__rows { display: flex; flex-direction: column; gap: 0.6rem; }
.ds-dr__card { display: flex; align-items: center; gap: 0.75rem; padding: 0.85rem 1rem; border-radius: 1.25rem; background: var(--sa-glass); box-shadow: inset 0 0 0 1px var(--sa-line); animation: sa-in .3s ease-out both; }
.ds-dr__cardmain { flex: 1; min-width: 0; display: flex; flex-direction: column; gap: 0.15rem; text-align: left; color: inherit; }
.ds-dr__cardtop { display: flex; align-items: baseline; gap: 0.5rem; }
.ds-dr__cardtop strong { font-size: 1rem; }
.ds-dr__cardtop em { font-style: normal; font-size: 0.7rem; font-weight: 700; padding: 0.1rem 0.5rem; border-radius: 999px; color: #c9d5dc; background: rgb(255 255 255 / 0.07); }
.ds-dr__cardtop em.is-ok { color: #6fd6ad; background: rgb(52 195 143 / 0.14); }
.ds-dr__cardtop em.is-warn { color: #f3c98a; background: rgb(240 169 59 / 0.14); }
.ds-dr__name { font-size: 0.9rem; }
.ds-dr__cardmain small { font-size: 0.75rem; color: var(--sa-muted); overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.ds-dr__call { display: grid; place-items: center; width: 2.5rem; height: 2.5rem; border-radius: 50%; flex: none; background: rgb(52 195 143 / 0.14); color: var(--sa-ok); }
.ds-dr__call svg { width: 1.1rem; height: 1.1rem; }
.ds-dr__toast { position: fixed; top: calc(env(safe-area-inset-top) + 5.5rem); left: 1rem; right: 1rem; z-index: 26; max-width: 32rem; margin: 0 auto; display: flex; align-items: center; gap: 0.75rem; padding: 0.75rem 0.75rem 0.75rem 0.9rem; border-radius: 1.25rem;
    background: rgb(15 43 35 / 0.96); backdrop-filter: blur(18px); box-shadow: 0 16px 40px rgb(0 0 0 / 0.4), inset 0 0 0 1px rgb(52 195 143 / 0.4); animation: dr-toast .35s cubic-bezier(.2,.9,.2,1); }
@keyframes dr-toast { from { transform: translateY(-140%); } to { transform: none; } }
@keyframes dr-count { from { stroke-dashoffset: 0; } to { stroke-dashoffset: 113; } }
.ds-dr__toast .ds-sa__mark { width: 2.2rem; height: 2.2rem; }
.ds-dr__toast .ds-sa__mark svg { width: 1.1rem; height: 1.1rem; }
.ds-dr__toast > span:nth-child(2) { flex: 1; display: flex; flex-direction: column; }
.ds-dr__toast small { font-size: 0.75rem; color: #9fd8c0; }
.ds-dr__toast button { display: flex; align-items: center; gap: 0.45rem; height: 2.5rem; padding: 0 0.85rem 0 0.6rem; border-radius: 0.8rem; background: rgb(255 255 255 / 0.1); color: var(--sa-text); font-weight: 700; }
.ds-dr__toast button svg { width: 1.35rem; height: 1.35rem; transform: rotate(-90deg); }
.ds-dr__toast circle { fill: none; stroke-width: 4; }
.ds-dr__toast .is-track { stroke: rgb(255 255 255 / 0.15); }
.ds-dr__toast .is-fill { stroke: var(--sa-gold); stroke-dasharray: 113; animation: dr-count 15s linear forwards; }
.ds-dr__tags { display: flex; align-items: center; gap: 0.6rem; }
.ds-dr__ontruck { padding: 0.25rem 0.65rem; border-radius: 999px; background: rgb(52 195 143 / 0.14); color: #6fd6ad; font-size: 0.75rem; font-weight: 700; }
.ds-dr__tags strong { font-size: 0.95rem; color: #c9d5dc; }
.ds-dr__tags em { margin-left: auto; font-style: normal; padding: 0.25rem 0.65rem; border-radius: 999px; background: rgb(255 255 255 / 0.07); font-size: 0.75rem; font-weight: 600; color: #c9d5dc; }
.ds-dr__receiver { display: flex; flex-direction: column; gap: 0.25rem; }
.ds-dr__receiver strong { font-size: 1.6rem; letter-spacing: -0.02em; line-height: 1.1; }
.ds-dr__receiver span { font-size: 0.9rem; color: #a9b8c2; line-height: 1.45; }
.ds-dr__two { display: grid; grid-template-columns: repeat(auto-fit, minmax(0, 1fr)); gap: 0.5rem; }
.ds-dr__two a { display: flex; align-items: center; justify-content: center; gap: 0.5rem; height: 3rem; border-radius: 0.9rem; background: rgb(255 255 255 / 0.06); color: var(--sa-text); font-weight: 600; font-size: 0.9rem; }
.ds-dr__two svg { width: 1.1rem; height: 1.1rem; }
.ds-dr__meta { font-size: 0.8rem; color: var(--sa-muted); }
.ds-dr__prev { font-size: 0.8rem; color: #f3c98a; }
.ds-sa__primary.is-green { background: var(--sa-ok); }
.ds-sa__primary.is-amber { background: var(--sa-warn); }
.ds-sa__primary.is-off { background: rgb(255 255 255 / 0.08); color: var(--sa-muted); }
.ds-dr__link { height: 2.6rem; color: var(--sa-muted); font-weight: 600; }
.ds-dr__sheethead { display: flex; flex-direction: column; gap: 0.25rem; }
.ds-dr__sheethead small { font-size: 0.8rem; color: var(--sa-muted); }
.ds-dr__sheethead.is-warn small { color: #c9b08a; }
.ds-dr__sheethead strong { font-size: 1.45rem; letter-spacing: -0.02em; }
.ds-dr__sheethead > span { font-size: 0.88rem; color: #a9b8c2; }
.ds-dr__grid { display: grid; grid-template-columns: repeat(3, 1fr); gap: 0.6rem; }
.ds-dr__proof { position: relative; aspect-ratio: 1; border-radius: 1.1rem; overflow: hidden; animation: sa-in .25s ease-out; }
.ds-dr__proof img { width: 100%; height: 100%; object-fit: cover; }
.ds-dr__proof b { position: absolute; left: 0.45rem; bottom: 0.45rem; padding: 0.05rem 0.5rem; border-radius: 999px; background: rgb(10 18 25 / 0.75); font-size: 0.7rem; }
.ds-dr__proof button { position: absolute; right: 0.35rem; top: 0.35rem; width: 1.6rem; height: 1.6rem; border-radius: 50%; background: rgb(10 18 25 / 0.7); color: #fff; font-size: 0.7rem; }
.ds-dr__proof.is-small { width: 3.5rem; height: 3.5rem; aspect-ratio: auto; border-radius: 0.9rem; }
/* Board 68: bigger proof photos (2 a row), tap to open full screen */
.ds-dr__grid.is-big { grid-template-columns: repeat(2, 1fr); }
.ds-dr__grid.is-big .ds-dr__proof, .ds-dr__grid.is-big .ds-dr__add { aspect-ratio: 4 / 3; }
.ds-dr__proof img { cursor: zoom-in; }
.ds-dr__proof em { position: absolute; right: 0.45rem; bottom: 0.45rem; padding: 0.15rem 0.55rem; border-radius: 999px; background: rgb(10 18 25 / 0.75); color: #fff; font-size: 0.72rem; font-style: normal; font-weight: 700; cursor: pointer; }
.ds-dr__proof.is-small img { cursor: zoom-in; }
.ds-dr__other { display: flex; align-items: center; gap: 0.5rem; padding: 0.65rem 0.75rem; border-radius: 1rem; background: rgb(255 196 61 / 0.14); box-shadow: inset 0 0 0 1px rgb(255 196 61 / 0.45); animation: sa-in .2s ease-out; }
.ds-dr__other > span { flex: 1; display: flex; flex-direction: column; gap: 0.1rem; min-width: 0; }
.ds-dr__other b { font-size: 0.85rem; color: #ffd27a; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.ds-dr__other small { font-size: 0.75rem; color: var(--sa-text); opacity: 0.8; }
.ds-dr__other button { padding: 0.45rem 0.8rem; border-radius: 999px; background: #ffc43d; color: #0a1219; font-weight: 800; font-size: 0.8rem; }
.ds-dr__other button.is-x { padding: 0; width: 2rem; height: 2rem; background: rgb(255 255 255 / 0.1); color: #fff; }
.ds-snap .ds-sa__shot { cursor: zoom-in; }
.ds-dr__add { aspect-ratio: 1; border-radius: 1.1rem; display: flex; flex-direction: column; align-items: center; justify-content: center; gap: 0.35rem; background: rgb(255 255 255 / 0.05); box-shadow: inset 0 0 0 1.5px rgb(255 255 255 / 0.18); color: var(--sa-text); font-size: 0.8rem; font-weight: 600; }
.ds-dr__add svg { width: 1.6rem; height: 1.6rem; }
.ds-dr__chips { display: flex; flex-wrap: wrap; gap: 0.45rem; }
.ds-dr__chips button { height: 2.35rem; padding: 0 0.85rem; border-radius: 999px; background: rgb(255 255 255 / 0.07); color: var(--sa-text); font-size: 0.8rem; font-weight: 700; transition: background .2s, color .2s; }
.ds-dr__chips button.is-on { background: var(--sa-warn); color: #0a1219; }
.ds-sa__sheet.is-warn .ds-sa__note-in { background: rgb(255 255 255 / 0.06); }
.ds-sa.ds-dr { z-index: 32; }

/* ===================================================================== AI helpers */
.ds-ai {
    --ai-surf: #fff; --ai-raised: #f6f8fa; --ai-line: #e8edf1; --ai-text: #0e2433; --ai-muted: #5b6b78;
    --ai-violet: #6c55d9; --ai-violet-soft: #f2efff; --ai-violet-text: #3f3380;
    --ai-ok: #17895e; --ai-ok-soft: #e5f6ee; --ai-bad: #c2382f; --ai-bad-soft: #fde8e6; --ai-warn: #a76400; --ai-warn-soft: #fff2d9;
    --ai-blue: #1f6fa5; --ai-blue-soft: #e5f1fa; --ai-gold: #d4a72c;
    display: flex; flex-direction: column; gap: 1rem; color: var(--ai-text);
}
.dark .ds-ai {
    --ai-surf: #142430; --ai-raised: #1a2d3b; --ai-line: rgb(255 255 255 / 0.08); --ai-text: #e9eff3; --ai-muted: #93a6b4;
    --ai-violet-soft: rgb(108 85 217 / 0.18); --ai-violet-text: #cdc3ff;
    --ai-ok-soft: rgb(23 137 94 / 0.2); --ai-bad-soft: rgb(194 56 47 / 0.2); --ai-warn-soft: rgb(167 100 0 / 0.22); --ai-blue-soft: rgb(31 111 165 / 0.22);
    --ai-ok: #4fd09d; --ai-bad: #ff8a7e; --ai-warn: #f3c06b; --ai-blue: #8cc4ff;
}
.ds-ai__card { background: var(--ai-surf); border-radius: 1rem; box-shadow: 0 0 0 1px var(--ai-line); padding: 1rem 1.1rem; display: flex; flex-direction: column; gap: 0.8rem; min-width: 0; }
.ds-ai__card-head { display: flex; align-items: center; justify-content: space-between; gap: 0.75rem; flex-wrap: wrap; }
.ds-ai__card-head b { font-size: 1rem; }
.ds-ai__bar { display: flex; align-items: center; justify-content: space-between; gap: 0.75rem; flex-wrap: wrap; }
.ds-ai__seg { display: inline-flex; flex-wrap: wrap; gap: 0.3rem; align-items: center; }
.ds-ai__seg button { height: 2.1rem; padding: 0 0.85rem; border-radius: 0.65rem; font-size: 0.85rem; font-weight: 700; color: var(--ai-text); background: var(--ai-surf); box-shadow: inset 0 0 0 1px var(--ai-line); }
.ds-ai__seg.is-small button { height: 1.85rem; padding: 0 0.65rem; font-size: 0.78rem; background: var(--ai-raised); box-shadow: none; }
.ds-ai__seg button.is-on { background: var(--ds-navy); color: #fff; box-shadow: none; }
.dark .ds-ai__seg button.is-on { background: #e9eff3; color: #0b1620; }
.ds-ai__seg button i { font-style: normal; margin-left: 0.3rem; padding: 0 0.4rem; border-radius: 999px; background: #f0a93b; color: #fff; font-size: 0.72rem; }
.ds-ai__stats { display: grid; grid-template-columns: repeat(auto-fit, minmax(10rem, 1fr)); gap: 0.75rem; }
.ds-ai__stats > div { background: var(--ai-surf); border-radius: 1rem; box-shadow: 0 0 0 1px var(--ai-line); padding: 0.85rem 1rem; display: flex; flex-direction: column; gap: 0.15rem; }
.ds-ai__stats.is-small > div { background: var(--ai-raised); box-shadow: none; }
.ds-ai__stats small { font-size: 0.8rem; color: var(--ai-muted); }
.ds-ai__stats b { font-size: 1.6rem; font-weight: 900; letter-spacing: -0.02em; font-variant-numeric: tabular-nums; }
.ds-ai__stats b span { font-size: 0.9rem; font-weight: 600; color: var(--ai-muted); }
.ds-ai__stats em { font-style: normal; font-size: 0.75rem; color: var(--ai-muted); }
.ds-ai .is-red { color: var(--ai-bad); } .ds-ai .is-amber { color: var(--ai-warn); } .ds-ai .is-green { color: var(--ai-ok); }
.ds-ai__split { display: grid; grid-template-columns: minmax(0, 1fr) 24rem; gap: 1rem; align-items: start; }
.ds-ai__split.is-even { grid-template-columns: repeat(auto-fit, minmax(22rem, 1fr)); }
@media (max-width: 1100px) { .ds-ai__split { grid-template-columns: 1fr; } }
.ds-ai__list { padding: 0; gap: 0; overflow: hidden; }
.ds-ai__list > .ds-ai__card-head { padding: 0.8rem 1rem; border-bottom: 1px solid var(--ai-line); }
.ds-ai__row { width: 100%; display: flex; align-items: center; gap: 0.8rem; padding: 0.7rem 1rem; text-align: left; border-top: 1px solid var(--ai-line); background: var(--ai-surf); color: inherit; }
.ds-ai__row:first-of-type { border-top: 0; }
.ds-ai__row:hover { background: var(--ai-raised); }
.ds-ai__row.is-sel { background: var(--ai-warn-soft); box-shadow: inset 3px 0 0 var(--ai-gold); }
.ds-ai__row img { width: 4.2rem; height: 3.2rem; border-radius: 0.55rem; object-fit: cover; flex: none; background: var(--ai-raised); }
.ds-ai__row-main { flex: 1; min-width: 0; display: flex; flex-direction: column; gap: 0.15rem; font-size: 0.85rem; }
.ds-ai__row-main b { font-size: 0.95rem; }
.ds-ai__row-main small { font-size: 0.75rem; color: var(--ai-muted); }
.ds-ai__tag { display: inline-block; font-style: normal; padding: 0.1rem 0.5rem; border-radius: 999px; font-size: 0.72rem; font-weight: 800; background: var(--ai-raised); color: var(--ai-muted); }
.ds-ai__tag.is-damaged, .ds-ai__tag.is-no_box { background: var(--ai-bad-soft); color: var(--ai-bad); }
.ds-ai__tag.is-wet { background: var(--ai-blue-soft); color: var(--ai-blue); }
.ds-ai__tag.is-open { background: var(--ai-warn-soft); color: var(--ai-warn); }
.ds-ai__tag.is-blurry { background: var(--ai-violet-soft); color: var(--ai-violet-text); }
.ds-ai__tag.is-ok { background: var(--ai-ok-soft); color: var(--ai-ok); }
.ds-ai__state { flex: none; padding: 0.15rem 0.6rem; border-radius: 999px; font-size: 0.75rem; font-weight: 700; background: var(--ai-raised); color: var(--ai-muted); }
.ds-ai__state.is-damaged, .ds-ai__state.is-removed { background: var(--ai-bad-soft); color: var(--ai-bad); }
.ds-ai__state.is-fine, .ds-ai__state.is-texted, .ds-ai__state.is-ok { background: var(--ai-ok-soft); color: var(--ai-ok); }
.ds-ai__state.is-open { background: var(--ai-warn-soft); color: var(--ai-warn); }
.ds-ai__empty { padding: 1.5rem 1rem; color: var(--ai-muted); text-align: center; margin: 0; }
.ds-ai__detail { position: sticky; top: 5rem; }
.ds-ai__photo { position: relative; display: block; border-radius: 0.8rem; overflow: hidden; background: var(--ai-raised); }
.ds-ai__photo img { width: 100%; max-height: 18rem; object-fit: contain; display: block; }
.ds-ai__photo span { position: absolute; left: 0.6rem; top: 0.6rem; padding: 0.15rem 0.55rem; border-radius: 999px; background: rgb(14 36 51 / 0.75); color: #fff; font-size: 0.75rem; font-weight: 700; }
.ds-ai__detail-head { display: flex; align-items: baseline; justify-content: space-between; gap: 0.5rem; }
.ds-ai__detail-head b { font-size: 1.15rem; } .ds-ai__detail-head small { color: var(--ai-muted); font-size: 0.8rem; }
.ds-ai__said { display: flex; gap: 0.7rem; padding: 0.8rem 0.9rem; border-radius: 0.8rem; background: var(--ai-violet-soft); color: var(--ai-violet-text); font-size: 0.9rem; line-height: 1.5; }
.ds-ai__said > span:last-child { display: flex; flex-direction: column; gap: 0.35rem; flex: 1; min-width: 0; }
.ds-ai__said small { font-size: 0.85rem; opacity: 0.9; }
.ds-ai__badge { width: 1.7rem; height: 1.7rem; flex: none; border-radius: 0.5rem; background: var(--ai-violet); color: #fff; display: grid; place-items: center; font-size: 0.7rem; font-weight: 900; }
.ds-ai__two { display: flex; flex-wrap: wrap; gap: 0.5rem; align-items: center; }
.ds-ai__two > * { flex: 1 1 auto; }
.ds-ai__done { margin: 0; padding: 0.7rem 0.85rem; border-radius: 0.7rem; font-size: 0.85rem; font-weight: 600; }
.ds-ai__done.is-damaged { background: var(--ai-bad-soft); color: var(--ai-bad); }
.ds-ai__done.is-fine { background: var(--ai-ok-soft); color: var(--ai-ok); }
.ds-ai__link { color: var(--ai-violet); font-weight: 700; font-size: 0.8rem; margin-left: 0.4rem; text-decoration: none; }
.dark .ds-ai__link { color: #b9a8ff; }
.ds-ai__err { margin: 0; padding: 0.6rem 0.8rem; border-radius: 0.6rem; background: var(--ai-bad-soft, #fde8e6); color: var(--ai-bad, #b3261e); font-size: 0.85rem; }
.ds-ai__test { margin: 0; padding: 0.6rem 0.8rem; border-radius: 0.6rem; font-size: 0.9rem; font-weight: 600; }
.ds-ai__test.is-ok { background: var(--ai-ok-soft); color: var(--ai-ok); }
.ds-ai__test.is-bad { background: var(--ai-bad-soft); color: var(--ai-bad); }
.ds-ai__paused { display: flex; gap: 0.6rem; align-items: center; padding: 0.7rem 0.9rem; border-radius: 0.8rem; background: var(--ai-warn-soft); color: var(--ai-warn); font-size: 0.9rem; }
.ds-ai__paused b { padding: 0.1rem 0.5rem; border-radius: 999px; background: #f0a93b; color: #fff; font-size: 0.75rem; }
.ds-ai__pill { padding: 0.15rem 0.6rem; border-radius: 999px; font-size: 0.75rem !important; font-weight: 700; }
.ds-ai__pill.is-ok { background: var(--ai-ok-soft); color: var(--ai-ok) !important; }
.ds-ai__pill.is-off { background: var(--ai-warn-soft); color: var(--ai-warn) !important; }
/* settings */
.ds-ai-set { gap: 1rem; }
.ds-ai-set__steps { margin: 0; padding-left: 1.2rem; display: flex; flex-direction: column; gap: 0.25rem; font-size: 0.9rem; }
.ds-ai-set__steps a, .ds-ai-set__notes a { color: var(--ai-violet); font-weight: 700; }
.ds-ai-set__key { display: flex; gap: 0.5rem; flex-wrap: wrap; }
.ds-ai-set__key input { flex: 1 1 18rem; min-width: 0; height: 2.6rem; padding: 0 0.8rem; border-radius: 0.6rem; border: 0; box-shadow: inset 0 0 0 1px var(--ai-line); background: var(--ai-surf); color: var(--ai-text); font-family: ui-monospace, monospace; }
.ds-ai-set__feat { display: grid; grid-template-columns: auto 1fr auto; gap: 0.8rem; align-items: start; padding: 0.75rem 0; border-top: 1px solid var(--ai-line); cursor: pointer; }
.ds-ai-set__feat input { margin-top: 0.25rem; }
.ds-ai-set__feat > span:nth-child(2) { display: flex; flex-direction: column; gap: 0.15rem; }
.ds-ai-set__feat small { font-size: 0.85rem; color: var(--ai-muted); }
.ds-ai-set__feat em { font-style: normal; font-size: 0.75rem; font-weight: 700; color: var(--ai-violet); }
.ds-ai-set__use { display: flex; flex-direction: column; align-items: flex-end; font-variant-numeric: tabular-nums; }
.ds-ai-set__use small { font-size: 0.75rem; color: var(--ai-muted); }
.ds-ai-set__save { display: flex; justify-content: flex-end; }
.ds-ai-set__spend { display: flex; flex-direction: column; gap: 0.4rem; }
.ds-ai-set__spend i { display: block; height: 0.5rem; border-radius: 999px; background: var(--ai-raised); overflow: hidden; }
.ds-ai-set__spend s { display: block; height: 100%; background: var(--ai-ok); border-radius: 999px; text-decoration: none; }
.ds-ai-set__spend s.is-bad { background: var(--ai-bad); }
.ds-ai-set__notes { margin: 0; padding-left: 1.2rem; display: flex; flex-direction: column; gap: 0.3rem; font-size: 0.9rem; }
.ds-ai-set code, .ds-ai-set__steps code { font-size: 0.85em; padding: 0.05rem 0.3rem; border-radius: 0.3rem; background: var(--ai-raised); }
/* ask */
.ds-ai__chat { padding: 0; gap: 0; min-height: 34rem; }
.ds-ai__msgs { flex: 1; max-height: 60vh; min-height: 22rem; overflow: auto; padding: 1.2rem 1.4rem; display: flex; flex-direction: column; gap: 0.8rem; }
.ds-ai__hello { margin: auto; text-align: center; display: flex; flex-direction: column; gap: 0.3rem; color: var(--ai-muted); }
.ds-ai__hello b { font-size: 1.1rem; color: var(--ai-text); }
.ds-ai__msg { align-self: flex-start; max-width: 46rem; padding: 0.7rem 0.95rem; border-radius: 1rem 1rem 1rem 0.25rem; background: var(--ai-raised); font-size: 0.95rem; line-height: 1.55; }
.ds-ai__msg.is-me { align-self: flex-end; background: var(--ds-navy); color: #fff; border-radius: 1rem 1rem 0.25rem 1rem; }
.ds-ai__typing { align-self: flex-start; align-items: center; gap: 0.3rem; padding: 0.6rem 0.9rem; border-radius: 1rem; background: var(--ai-violet-soft); color: var(--ai-violet-text); font-size: 0.85rem; }
.ds-ai__typing i { width: 0.4rem; height: 0.4rem; border-radius: 50%; background: var(--ai-violet); animation: ds-ai-dot 1s infinite; }
.ds-ai__typing i:nth-child(2) { animation-delay: 0.15s; } .ds-ai__typing i:nth-child(3) { animation-delay: 0.3s; }
.ds-ai__typing span { margin-left: 0.3rem; }
@keyframes ds-ai-dot { 0%, 80%, 100% { opacity: 0.25; } 40% { opacity: 1; } }
.ds-ai__ask { border-top: 1px solid var(--ai-line); padding: 0.8rem 1rem 1rem; display: flex; flex-direction: column; gap: 0.6rem; }
.ds-ai__chips { display: flex; flex-wrap: wrap; gap: 0.35rem; }
.ds-ai__chips button { height: 1.9rem; padding: 0 0.75rem; border-radius: 999px; background: var(--ai-violet-soft); color: var(--ai-violet-text); font-size: 0.8rem; font-weight: 700; }
.ds-ai__chips button.is-plain { background: var(--ai-raised); color: var(--ai-muted); }
.ds-ai__askrow { display: flex; gap: 0.5rem; }
.ds-ai__askrow input, .ds-ai__text, .ds-ai__select { flex: 1; min-width: 0; height: 2.75rem; padding: 0 0.9rem; border-radius: 0.7rem; border: 0; box-shadow: inset 0 0 0 1px var(--ai-line); background: var(--ai-surf); color: var(--ai-text); font-size: 0.95rem; }
.ds-ai__text { height: auto; padding: 0.7rem 0.9rem; line-height: 1.5; resize: vertical; }
.ds-ai__select { flex: 0 1 14rem; height: 2.2rem; }
/* manifest */
.ds-ai__upload { max-width: 44rem; }
.ds-ai__upload select { height: 2.6rem; border-radius: 0.6rem; border: 0; box-shadow: inset 0 0 0 1px var(--ai-line); background: var(--ai-surf); color: var(--ai-text); padding: 0 0.7rem; }
.ds-ai__drop { display: flex; flex-direction: column; align-items: center; gap: 0.3rem; padding: 1.6rem 1rem; border-radius: 0.9rem; background: var(--ai-raised); box-shadow: inset 0 0 0 1.5px dashed var(--ai-line); border: 1.5px dashed #c9d3db; cursor: pointer; text-align: center; }
.ds-ai__drop input { max-width: 100%; font-size: 0.85rem; }
.ds-ai__drop small { color: var(--ai-muted); }
.ds-ai__table { overflow: auto; max-height: 62vh; border-radius: 0.7rem; box-shadow: 0 0 0 1px var(--ai-line); }
.ds-ai__tr { display: grid; grid-template-columns: 2rem 7rem minmax(10rem, 1.2fr) minmax(14rem, 2fr) 8rem 5rem minmax(12rem, 1.4fr); gap: 0.6rem; align-items: start; padding: 0.55rem 0.8rem; border-top: 1px solid var(--ai-line); font-size: 0.83rem; min-width: 64rem; }
.ds-ai__tr.is-head { position: sticky; top: 0; z-index: 1; background: var(--ai-raised); font-size: 0.75rem; font-weight: 700; color: var(--ai-muted); border-top: 0; }
.ds-ai__tr small { display: block; color: var(--ai-muted); font-size: 0.73rem; }
.ds-ai__tr.is-off { opacity: 0.55; }
.ds-ai__tr.is-warn { background: var(--ai-warn-soft); }
.ds-ai__notes { display: flex; flex-direction: column; gap: 0.2rem; align-items: flex-start; }
.ds-ai__notes .ds-ai__tag { white-space: normal; }
.ds-ai__foot { display: flex; align-items: center; gap: 0.6rem; flex-wrap: wrap; }
.ds-ai__foot > span { flex: 1 1 20rem; font-size: 0.85rem; color: var(--ai-muted); }
/* risky */
.ds-ai__score { width: 3rem; height: 3rem; flex: none; border-radius: 0.8rem; display: grid; place-items: center; font-weight: 900; font-size: 0.9rem; background: var(--ai-warn-soft); color: var(--ai-warn); }
.ds-ai__score.is-high { background: var(--ai-bad-soft); color: var(--ai-bad); }
.ds-ai__why { margin: 0; padding-left: 1.1rem; display: flex; flex-direction: column; gap: 0.2rem; font-size: 0.88rem; }
.ds-ai__label { font-size: 0.85rem; }
.ds-ai__btn { display: inline-flex; align-items: center; justify-content: center; height: 2.25rem; padding: 0 0.9rem; border-radius: 0.55rem; font-weight: 700; font-size: 0.875rem; text-decoration: none; }
.ds-ai__btn.is-green { background: var(--ai-ok); color: #fff; }
/* alerts */
.ds-ai__alert { display: flex; gap: 0.85rem; align-items: flex-start; padding: 0.9rem 0.2rem; border-top: 1px solid var(--ai-line); }
.ds-ai__alert:first-child { border-top: 0; }
.ds-ai__alert-ic { width: 2.5rem; height: 2.5rem; flex: none; border-radius: 0.75rem; display: grid; place-items: center; font-size: 1.1rem; background: var(--ai-blue-soft); }
.ds-ai__alert.is-high .ds-ai__alert-ic { background: var(--ai-bad-soft); }
.ds-ai__alert.is-mid .ds-ai__alert-ic { background: var(--ai-warn-soft); }
.ds-ai__alert-act { display: flex; flex-direction: column; gap: 0.35rem; align-items: stretch; width: 9rem; flex: none; }
.ds-ai__alert-act small { color: var(--ai-muted); font-size: 0.75rem; text-align: center; }
/* insights */
.ds-ai__bars { display: flex; align-items: flex-end; gap: 0.35rem; height: 13rem; padding-top: 0.5rem; overflow-x: auto; }
.ds-ai__barcol { flex: 1 0 2.4rem; display: flex; flex-direction: column; align-items: center; justify-content: flex-end; gap: 0.3rem; height: 100%; }
.ds-ai__barcol em { font-style: normal; font-size: 0.68rem; font-weight: 700; color: var(--ai-muted); font-variant-numeric: tabular-nums; }
.ds-ai__barcol i { position: relative; display: block; width: 1.3rem; border-radius: 0.3rem 0.3rem 0 0; min-height: 2px; }
.ds-ai__barcol i.is-past { background: #c9d3db; }
.dark .ds-ai__barcol i.is-past { background: #3a4f5f; }
.ds-ai__barcol i.is-next { background: #e9b730; }
.ds-ai__barcol i s { position: absolute; left: -0.25rem; right: -0.25rem; height: 2px; background: var(--ai-text); opacity: 0.55; }
.ds-ai__barcol small { font-size: 0.66rem; color: var(--ai-muted); white-space: nowrap; }
/* driver app + scan app */
.ds-dr__risk { display: flex; flex-direction: column; gap: 0.2rem; padding: 0.7rem 0.85rem; border-radius: 0.9rem; background: rgb(240 169 59 / 0.14); box-shadow: inset 0 0 0 1px rgb(240 169 59 / 0.4); color: #f3c98a; font-size: 0.82rem; line-height: 1.45; }
.ds-dr__risk b { color: #ffd28f; font-size: 0.85rem; }
.ds-dr__voice { display: flex; align-items: center; gap: 0.8rem; padding: 0.6rem 0.7rem; border-radius: 1rem; background: rgb(108 85 217 / 0.16); }
.ds-dr__voice button { width: 3.2rem; height: 3.2rem; flex: none; border-radius: 50%; display: grid; place-items: center; background: #8b78ff; color: #fff; }
.ds-dr__voice button.is-on { background: #ff6b5e; animation: ds-ai-pulse 1s infinite; }
.ds-dr__voice button svg { width: 1.5rem; height: 1.5rem; }
.ds-dr__voice > span { display: flex; flex-direction: column; gap: 0.1rem; min-width: 0; }
.ds-dr__voice b { font-size: 0.9rem; } .ds-dr__voice small { font-size: 0.75rem; color: #c9c0ff; }
@keyframes ds-ai-pulse { 0% { box-shadow: 0 0 0 0 rgb(255 107 94 / 0.55); } 100% { box-shadow: 0 0 0 16px rgb(255 107 94 / 0); } }
.ds-sa__aiflag { position: relative; z-index: 6; display: flex; align-items: center; flex-wrap: wrap; gap: 0.6rem; margin: 0 0 0.6rem; padding: 0.7rem 0.8rem; border-radius: 1rem; background: rgb(108 85 217 / 0.2); box-shadow: inset 0 0 0 1px rgb(139 120 255 / 0.5); color: #eef3f6; }
.ds-sa__aiflag > span:nth-child(2) { flex: 1 1 10rem; display: flex; flex-direction: column; font-size: 0.85rem; }
.ds-sa__aiflag small { color: #c9c0ff; font-size: 0.75rem; }
.ds-sa__aiflag button { height: 2.3rem; padding: 0 0.8rem; border-radius: 0.7rem; background: #ff6b5e; color: #fff; font-weight: 800; font-size: 0.8rem; }
.ds-sa__aiflag button.is-plain { background: rgb(255 255 255 / 0.1); }
.ds-sa__aibadge { width: 1.8rem; height: 1.8rem; flex: none; border-radius: 0.55rem; display: grid; place-items: center; background: #8b78ff; color: #fff; font-size: 0.7rem; font-weight: 900; }
/* AI trip helper */
.ds-ai__plan { flex-direction: row; align-items: center; gap: 0.6rem; flex-wrap: wrap; padding: 0.6rem; }
.ds-ai__plan > input { flex: 1 1 18rem; min-width: 0; height: 2.5rem; padding: 0 0.8rem; border-radius: 0.6rem; border: 0; background: var(--ai-raised); color: var(--ai-text); }
.ds-ai__date { display: flex; align-items: center; gap: 0.4rem; font-size: 0.8rem; color: var(--ai-muted); }
.ds-ai__date input { height: 2.5rem; padding: 0 0.6rem; border-radius: 0.6rem; border: 0; box-shadow: inset 0 0 0 1px var(--ai-line); background: var(--ai-surf); color: var(--ai-text); }
.ds-ai__split.is-trips { grid-template-columns: 20rem minmax(0, 1fr); }
@media (max-width: 1100px) { .ds-ai__split.is-trips { grid-template-columns: 1fr; } }
.ds-ai__tree { display: flex; flex-direction: column; gap: 0.7rem; max-height: 55vh; overflow: auto; }
.ds-ai__tree > div { display: flex; flex-direction: column; gap: 0.35rem; }
.ds-ai__tree > div > b { font-size: 0.85rem; }
.ds-ai__tree small { color: var(--ai-muted); font-weight: 600; }
.ds-ai__tree span { display: flex; flex-direction: column; gap: 0.1rem; padding-left: 0.6rem; border-left: 2px solid var(--ai-line); font-size: 0.82rem; }
.ds-ai__tree span small { font-weight: 400; line-height: 1.45; }
.ds-ai__two.is-left > * { flex: 0 0 auto; }
.ds-ai__tripcol { display: flex; flex-direction: column; gap: 0.8rem; min-width: 0; }
.ds-ai__trips { display: grid; grid-template-columns: repeat(auto-fill, minmax(17rem, 1fr)); gap: 0.8rem; }
.ds-ai__trip { display: flex; flex-direction: column; gap: 0.6rem; padding: 0.9rem; border-radius: 1rem; background: var(--ai-surf); box-shadow: 0 0 0 1px var(--ai-line); }
.ds-ai__trip.is-over { box-shadow: 0 0 0 1.5px var(--ai-bad); }
.ds-ai__select.is-full { flex: none; width: 100%; }
.ds-ai__dest { display: flex; align-items: center; gap: 0.5rem; font-size: 0.8rem; color: var(--ai-muted); }
.ds-ai__dest .ds-ai__select { flex: 1; }
.ds-ai__fill { display: flex; justify-content: space-between; font-size: 0.85rem; font-variant-numeric: tabular-nums; }
.ds-ai__meter { display: block; height: 0.45rem; border-radius: 999px; background: var(--ai-raised); overflow: hidden; }
.ds-ai__meter s { display: block; height: 100%; border-radius: 999px; background: var(--ai-ok); text-decoration: none; }
.ds-ai__meter s.is-warn { background: #e0a400; } .ds-ai__meter s.is-bad { background: var(--ai-bad); }
.ds-ai__place { display: flex; justify-content: space-between; align-items: center; gap: 0.5rem; padding: 0.45rem 0.65rem; border-radius: 0.6rem; background: var(--ai-raised); text-align: left; font-size: 0.85rem; color: var(--ai-text); }
.ds-ai__place:hover { box-shadow: inset 0 0 0 1px var(--ai-violet); }
.ds-ai__place > span:first-child { display: flex; flex-direction: column; min-width: 0; }
.ds-ai__place small { color: var(--ai-muted); font-size: 0.72rem; }
.ds-ai__place > span:last-child { color: var(--ai-muted); font-variant-numeric: tabular-nums; white-space: nowrap; }
.ds-ai__why1 { color: var(--ai-violet); font-size: 0.78rem; line-height: 1.4; }
.dark .ds-ai__why1 { color: #b9a8ff; }
.ds-ai__chipbtn { height: 1.9rem; padding: 0 0.7rem; border-radius: 999px; background: var(--ai-raised); font-size: 0.8rem; font-weight: 700; color: var(--ai-text); }
.ds-ai__chipbtn.is-prio { background: var(--ai-bad-soft); color: var(--ai-bad); }
.ds-ai__made { display: flex; align-items: center; gap: 0.8rem; }
.ds-ai__made > span:first-child { width: 2.6rem; height: 2.6rem; border-radius: 50%; background: var(--ai-ok); color: #fff; display: grid; place-items: center; font-size: 1.2rem; font-weight: 900; }
.ds-ai__made > span:last-child { display: flex; flex-direction: column; }
.ds-ai__made b { font-size: 1.15rem; } .ds-ai__made small { color: var(--ai-muted); }
.ds-ai__madeRow { display: grid; grid-template-columns: 8rem 9rem 1fr auto; gap: 0.8rem; align-items: center; padding: 0.6rem 0.8rem; border-radius: 0.7rem; background: var(--ai-raised); font-size: 0.9rem; }
.ds-ai__madeRow small { grid-column: 1 / -1; }
.ds-ai__card.ds-ai__foot { flex-direction: row; flex-wrap: wrap; align-items: center; }
.ds-ai__card.ds-ai__foot > span { flex: 1 1 20rem; }
/* Box aging */
.ds-ag .ds-ai__stats > button { text-align: left; background: var(--ai-surf); border-radius: 1rem; box-shadow: 0 0 0 1px var(--ai-line); padding: 0.85rem 1rem; display: flex; flex-direction: column; gap: 0.15rem; color: inherit; }
.ds-ag .ds-ai__stats > button:hover { box-shadow: 0 0 0 1.5px var(--ai-violet); }
.ds-ai__said > span:last-child > span { display: block; }
.ds-ag__table { padding: 0; gap: 0; overflow: auto; }
.ds-ag__tr { display: grid; grid-template-columns: minmax(15rem, 1.6fr) repeat(4, minmax(5rem, 1fr)) 6rem; align-items: center; padding: 0.6rem 1rem; border-top: 1px solid var(--ai-line); min-width: 44rem; }
.ds-ag__tr.is-head { border-top: 0; background: var(--ai-raised); font-size: 0.75rem; font-weight: 700; color: var(--ai-muted); }
.ds-ag__tr > span { display: flex; flex-direction: column; } .ds-ag__tr > span:not(:first-child) { align-items: center; }
.ds-ag__tr small { font-size: 0.75rem; color: var(--ai-muted); }
.ds-ag__cell { min-width: 3.4rem; height: 2rem; border-radius: 0.55rem; font-weight: 800; font-variant-numeric: tabular-nums; }
.ds-ag__cell.is-ok { background: var(--ai-ok-soft); color: var(--ai-ok); }
.ds-ag__cell.is-warn { background: var(--ai-warn-soft); color: var(--ai-warn); }
.ds-ag__cell.is-late { background: var(--ai-bad-soft); color: var(--ai-bad); }
.ds-ag__cell.is-zero { color: var(--ai-muted); opacity: 0.45; }
.ds-ag__cell.is-sel { box-shadow: 0 0 0 2px var(--ai-text); }
.ds-ag__late { text-align: right; font-size: 1.1rem; font-variant-numeric: tabular-nums; }
.ds-ag__box { display: grid; grid-template-columns: 6.5rem 1fr 4.5rem; gap: 0.6rem; align-items: center; padding: 0.5rem 0.7rem; border-radius: 0.6rem; background: var(--ai-raised); font-size: 0.85rem; }
.ds-ag__box > span:nth-child(2) { display: flex; flex-direction: column; min-width: 0; }
.ds-ag__box small { color: var(--ai-muted); font-size: 0.72rem; }
.ds-ag__age { display: flex; flex-direction: column; align-items: flex-end; font-weight: 800; font-variant-numeric: tabular-nums; }
.ds-ag__age.is-late { color: var(--ai-bad); } .ds-ag__age.is-warn { color: var(--ai-warn); } .ds-ag__age.is-ok { color: var(--ai-ok); }
.ds-ag__bar { display: grid; grid-template-columns: 1fr 10rem 4.5rem; gap: 0.6rem; align-items: center; font-size: 0.85rem; }
.ds-ag__bar small { color: var(--ai-muted); }
.ds-ag__bar i { display: flex; height: 0.6rem; border-radius: 999px; overflow: hidden; background: var(--ai-raised); }
.ds-ag__bar s { display: block; height: 100%; text-decoration: none; }
.ds-ag__bar s.is-ok { background: #34c38f; } .ds-ag__bar s.is-warn { background: #f0a93b; } .ds-ag__bar s.is-late { background: #d9534a; }
.ds-ag__bar b { text-align: right; font-size: 0.8rem; }
.ds-agl__tr { display: grid; grid-template-columns: minmax(14rem, 1.5fr) 6rem 9rem 9rem minmax(14rem, 2fr); gap: 0.7rem; align-items: center; padding: 0.6rem 1rem; border-top: 1px solid var(--ai-line); min-width: 56rem; }
.ds-agl__tr.is-head { border-top: 0; background: var(--ai-raised); font-size: 0.75rem; font-weight: 700; color: var(--ai-muted); }
.ds-agl__tr.is-changed { background: var(--ai-warn-soft); }
.ds-agl__tr > span:first-child { display: flex; flex-direction: column; } .ds-agl__tr small { color: var(--ai-muted); font-size: 0.75rem; }
.ds-agl__num { display: flex; align-items: center; gap: 0.35rem; }
.ds-agl__num button { width: 1.7rem; height: 1.7rem; border-radius: 0.45rem; background: var(--ai-raised); font-weight: 800; }
.ds-agl__num b { min-width: 3.4rem; text-align: center; font-variant-numeric: tabular-nums; }
.ds-agl__why { font-size: 0.78rem; color: var(--ai-violet); line-height: 1.4; }
.dark .ds-agl__why { color: #b9a8ff; }
.ds-ai .ds-gm__field input { height: 2.4rem; padding: 0 0.7rem; border-radius: 0.6rem; border: 0; box-shadow: inset 0 0 0 1px var(--ai-line); background: var(--ai-surf); color: var(--ai-text); }
/* Install QR codes */
.ds-qr { display: flex; flex-direction: column; gap: 0.8rem; }
.ds-qr__grid { display: grid; grid-template-columns: repeat(auto-fit, minmax(24rem, 1fr)); gap: 1rem; }
.ds-qr.is-compact .ds-qr__grid { grid-template-columns: repeat(auto-fit, minmax(20rem, 1fr)); }
.ds-qr__card { display: flex; gap: 1rem; align-items: center; padding: 1rem; border-radius: 1rem; background: #fff; box-shadow: 0 0 0 1px #e6ebef; }
.dark .ds-qr__card { background: rgb(255 255 255 / 0.04); box-shadow: 0 0 0 1px rgb(255 255 255 / 0.08); }
.ds-qr__code { flex: none; padding: 10px; border-radius: 0.8rem; background: #fff; box-shadow: inset 0 0 0 1px #e6ebef; line-height: 0; }
.ds-qr__code svg { display: block; }
.ds-qr.is-off .ds-qr__code { opacity: 0.25; filter: grayscale(1); }
.ds-qr__info { flex: 1; min-width: 0; display: flex; flex-direction: column; gap: 0.5rem; }
.ds-qr__title { display: flex; align-items: center; gap: 0.6rem; }
.ds-qr__title img { width: 36px; height: 36px; border-radius: 9px; }
.ds-qr__title b { font-size: 1.1rem; }
.ds-qr__info small { color: #5b6b78; font-size: 0.82rem; line-height: 1.45; }
.dark .ds-qr__info small { color: #93a6b4; }
.ds-qr__link { display: flex; align-items: center; gap: 0.5rem; padding: 0.4rem 0.4rem 0.4rem 0.7rem; border-radius: 0.6rem; background: #f3f5f7; }
.dark .ds-qr__link { background: rgb(255 255 255 / 0.06); }
.ds-qr__link code { flex: 1; min-width: 0; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; font-size: 0.8rem; }
.ds-qr__link button { padding: 0.25rem 0.6rem; border-radius: 0.45rem; background: #fff; box-shadow: inset 0 0 0 1px #dfe5ea; font-size: 0.75rem; font-weight: 700; color: #0e2433; }
.ds-qr__info ol { margin: 0; padding-left: 1.1rem; font-size: 0.82rem; line-height: 1.6; }
.ds-qr__actions { display: flex; flex-wrap: wrap; gap: 0.4rem; }
.ds-qr__actions a { padding: 0.45rem 0.8rem; border-radius: 0.6rem; background: #eef1f4; color: #0e2433; font-size: 0.82rem; font-weight: 700; text-decoration: none; }
.ds-qr__actions a.is-main { background: #d4a72c; color: #1d1600; }
.dark .ds-qr__actions a:not(.is-main) { background: rgb(255 255 255 / 0.08); color: #e9eff3; }
.ds-qr__warn { margin: 0; padding: 0.6rem 0.8rem; border-radius: 0.6rem; background: #fde8e6; color: #8f2a22; font-size: 0.85rem; }
.ds-qr__warn.is-amber { background: #fff2d9; color: #7a5200; }
.ds-qr__ok { margin: 0; padding: 0.6rem 0.8rem; border-radius: 0.6rem; background: #e5f6ee; color: #0f5c3f; font-size: 0.85rem; }
.ds-qr__note { color: #8a99a5; font-size: 0.78rem; }
.ds-qr__hide { font-size: 0.8rem; font-weight: 700; color: #5b6b78; }
.ds-qr-set { display: flex; flex-direction: column; gap: 0.8rem; }
.ds-qr-set__base { display: flex; gap: 0.6rem; align-items: flex-end; flex-wrap: wrap; }
.ds-qr-set__base .ds-gm__field { flex: 1 1 24rem; }
.ds-qr-set__base input { height: 2.5rem; padding: 0 0.7rem; border-radius: 0.6rem; border: 0; box-shadow: inset 0 0 0 1px #dfe5ea; width: 100%; }
.ds-qr__info ol { list-style: decimal; }

/* ============================================================ Maps & routes */
.ds-mp { display: flex; flex-direction: column; gap: 1rem; }
.ds-mp__chain { display: grid; grid-template-columns: repeat(3, minmax(0, 1fr)); gap: 0.6rem; }
.ds-mp__step { display: flex; flex-direction: column; gap: 0.3rem; padding: 0.75rem; border-radius: 0.8rem; background: #f3f5f7; color: #5b6b78; }
.ds-mp__step.is-on { background: #e5f6ee; color: #0f5c3f; }
.ds-mp__stephead { display: flex; align-items: center; gap: 0.5rem; font-size: 0.9rem; }
.ds-mp__stephead i { width: 1.5rem; height: 1.5rem; border-radius: 50%; display: inline-flex; align-items: center; justify-content: center; font-style: normal; font-size: 0.75rem; font-weight: 900; color: #fff; background: #c9d1d8; }
.ds-mp__step.is-on .ds-mp__stephead i { background: #17895e; }
.ds-mp__step strong { font-size: 0.85rem; }
.ds-mp__step small { font-size: 0.78rem; line-height: 1.4; opacity: .85; }
.ds-mp__warn { margin: 0; padding: 0.5rem 0.75rem; border-radius: 0.6rem; background: #fff1d6; color: #7a5200; font-size: 0.85rem; }
.ds-mp__providers { display: grid; grid-template-columns: repeat(3, minmax(0, 1fr)); gap: 0.75rem; }
.ds-mp__provider { display: flex; flex-direction: column; gap: 0.5rem; padding: 0.9rem; border-radius: 0.9rem; background: #f6f8fa; box-shadow: inset 0 0 0 1px #e6ebef; text-align: left; }
.ds-mp__provider.is-picked { background: #fff8e6; box-shadow: inset 0 0 0 2px #d4a72c; }
.ds-mp__provhead { display: flex; justify-content: space-between; align-items: center; gap: 0.5rem; }
.ds-mp__provhead em { font-style: normal; padding: 0.1rem 0.5rem; border-radius: 999px; font-size: 0.7rem; font-weight: 800; background: #eef1f4; color: #6b7b88; }
.ds-mp__provhead em.is-on { background: #17895e; color: #fff; }
.ds-mp__provider small { font-size: 0.8rem; color: #5b6b78; line-height: 1.45; }
.ds-mp__provider code { font-size: 0.75rem; color: #33424e; }
.ds-mp__keyrow { display: flex; gap: 0.5rem; flex-wrap: wrap; }
.ds-mp__keyrow input, .ds-mp__testaddr input, .ds-mp__starts input, .ds-mp__fix input { flex: 1; min-width: 12rem; height: 2.5rem; padding: 0 0.75rem; border-radius: 0.6rem; border: 0; box-shadow: inset 0 0 0 1px #dfe5ea; background: #fff; font-size: 0.9rem; }
.ds-mp__testaddr { display: flex; align-items: center; gap: 0.6rem; font-size: 0.85rem; color: #5b6b78; }
.ds-mp__result { margin: 0; padding: 0.55rem 0.75rem; border-radius: 0.6rem; background: #fde8e6; color: #8c1d18; font-size: 0.85rem; }
.ds-mp__result.is-ok { background: #e5f6ee; color: #0f5c3f; }
.ds-mp__two { display: grid; grid-template-columns: 1fr 1fr; gap: 1rem; }
.ds-mp__two.is-one { grid-template-columns: minmax(0, 40rem); }
.ds-mp__toggle { align-self: flex-start; height: 2.3rem; padding: 0 0.9rem; border-radius: 0.6rem; font-weight: 800; font-size: 0.85rem; background: #eef1f4; color: #5b6b78; }
.ds-mp__toggle.is-on { background: #e5f6ee; color: #17895e; }
.ds-mp__starts { display: flex; flex-direction: column; gap: 0.45rem; }
.ds-mp__starts label { display: flex; align-items: center; gap: 0.6rem; font-size: 0.85rem; }
.ds-mp__starts label > span { width: 45%; font-weight: 700; }
.ds-mp__starts small { font-weight: 400; color: #8a99a5; }
.ds-mp__stats { display: flex; flex-wrap: wrap; gap: 0.5rem 1.5rem; font-size: 0.85rem; }
.ds-mp__stats small { color: #8a99a5; }
.ds-mp__fix { display: flex; flex-direction: column; gap: 0.5rem; }
.ds-mp__fix > div { display: flex; align-items: center; gap: 0.6rem; flex-wrap: wrap; padding: 0.5rem 0.6rem; border-radius: 0.6rem; background: #f6f8fa; }
.ds-mp__fix > div > span { flex: 2; min-width: 14rem; display: flex; flex-direction: column; font-size: 0.85rem; }
.ds-mp__fix small { color: #6b7b88; }
.ds-mp__fix input { flex: 1; }

.ds-mp__badges { display: flex; flex-wrap: wrap; gap: 0.5rem; align-items: center; }
.ds-mp__badges > span:not(.ds-mp__badgeactions) { padding: 0.45rem 0.75rem; border-radius: 0.6rem; font-size: 0.82rem; font-weight: 700; background: #eef1f4; }
.ds-mp__badges .is-ok { background: #e5f6ee; color: #0f5c3f; }
.ds-mp__badges .is-ai { background: #f2efff; color: #4b3aa8; }
.ds-mp__badges .is-warn { background: #fff1d6; color: #7a5200; }
.ds-mp__badgeactions { margin-left: auto; display: flex; gap: 0.5rem; flex-wrap: wrap; }
.ds-mp__truck { flex-direction: row; align-items: stretch; gap: 0; padding: 0.75rem; }
.ds-mp__cab { width: 4rem; border-radius: 1rem 0.3rem 0.3rem 1rem; background: #0e2433; color: #f6be00; font-size: 0.75rem; font-weight: 900; display: flex; align-items: center; justify-content: center; }
.ds-mp__zone { flex: 1; display: flex; flex-direction: column; justify-content: center; gap: 0.15rem; padding: 0.6rem 0.8rem; min-height: 4.5rem; box-shadow: inset -2px 0 0 #fff; }
.ds-mp__zone b { font-size: 0.9rem; }
.ds-mp__zone small { font-size: 0.75rem; opacity: .85; }
.ds-mp__zone.is-front { background: #e7f0fb; color: #1f5f9e; }
.ds-mp__zone.is-middle { background: #f2efff; color: #4b3aa8; }
.ds-mp__zone.is-back { background: #fff1d6; color: #8a5a00; }
.ds-mp__door { width: 3.5rem; display: flex; align-items: center; justify-content: center; font-size: 0.7rem; font-weight: 800; color: #6b7b88; border-left: 4px dashed #0e2433; }
.ds-mp__grid { display: grid; grid-template-columns: minmax(0, 1.1fr) minmax(0, 1fr); gap: 1rem; align-items: start; }
.ds-mp__map { height: 30rem; border-radius: 0.8rem; overflow: hidden; background: #e8eef2; z-index: 0; }
.ds-mp__legend { margin: 0; display: flex; flex-wrap: wrap; gap: 0.4rem 1rem; font-size: 0.75rem; color: #5b6b78; }
.ds-mp__legend .is-ok { color: #17895e; } .ds-mp__legend .is-area { color: #9a6400; } .ds-mp__legend .is-prio { color: #b3261e; }
.ds-mp__stops { margin: 0; padding: 0; list-style: none; display: flex; flex-direction: column; gap: 0.4rem; }
.ds-mp__stops li { display: grid; grid-template-columns: 1rem 1.8rem minmax(0, 1fr) auto auto auto auto; gap: 0.5rem; align-items: center; padding: 0.5rem 0.6rem; border-radius: 0.6rem; background: #f6f8fa; }
.ds-mp__stops li.is-over { box-shadow: inset 0 0 0 2px #d4a72c; }
.ds-mp__grab { color: #a8b3bb; cursor: grab; }
.ds-mp__no { width: 1.7rem; height: 1.7rem; border-radius: 50%; background: #0e2433; color: #fff; display: flex; align-items: center; justify-content: center; font-weight: 900; font-size: 0.78rem; }
.ds-mp__who { font-size: 0.85rem; min-width: 0; }
.ds-mp__tags { display: flex; gap: 0.25rem; flex-wrap: wrap; margin-top: 0.15rem; }
.ds-mp__tags em { font-style: normal; padding: 0 0.45rem; border-radius: 999px; font-size: 0.68rem; font-weight: 800; }
.ds-mp__tags .is-prio { background: #fde8e6; color: #b3261e; }
.ds-mp__tags .is-warn, .ds-mp__tags .is-area { background: #fff1d6; color: #9a6400; }
.ds-mp__n { font-size: 0.8rem; white-space: nowrap; }
.ds-mp__spot { padding: 0.15rem 0.55rem; border-radius: 999px; font-size: 0.7rem; font-weight: 900; }
.ds-mp__spot.is-front { background: #e7f0fb; color: #1f5f9e; } .ds-mp__spot.is-middle { background: #f2efff; color: #4b3aa8; } .ds-mp__spot.is-back { background: #fff1d6; color: #8a5a00; }
.ds-mp__load { font-size: 0.75rem; font-weight: 800; color: #1f6fa5; white-space: nowrap; }
.ds-mp__updown { display: flex; flex-direction: column; }
.ds-mp__updown button { font-size: 0.6rem; line-height: 1; padding: 0.1rem 0.3rem; color: #6b7b88; }
.ds-mp__updown button:disabled { opacity: .25; }
.ds-map__pin { display: flex !important; align-items: center; justify-content: center; border-radius: 50%; color: #fff; font: 900 13px/1 Archivo, sans-serif; border: 3px solid #fff; box-shadow: 0 1px 4px rgb(0 0 0 / .35); background: #17895e; }
.ds-map__pin.is-area { background: #f0a93b; } .ds-map__pin.is-prio { background: #d9534a; }
.ds-map__pin.is-start { border-radius: 0.5rem; background: #0e2433; color: #f6be00; font-size: 11px; }
.dark .ds-mp__step, .dark .ds-mp__provider, .dark .ds-mp__stops li, .dark .ds-mp__fix > div { background: rgb(255 255 255 / 0.05); color: #e6edf3; box-shadow: none; }
.dark .ds-mp__step.is-on { background: rgb(23 137 94 / .2); color: #8ee0bd; }
.dark .ds-mp__provider.is-picked { box-shadow: inset 0 0 0 2px #d4a72c; }
.dark .ds-mp__keyrow input, .dark .ds-mp__testaddr input, .dark .ds-mp__starts input, .dark .ds-mp__fix input { background: rgb(255 255 255 / .06); color: #e6edf3; box-shadow: inset 0 0 0 1px rgb(255 255 255 / .15); }
@media (max-width: 1024px) { .ds-mp__grid, .ds-mp__two, .ds-mp__chain, .ds-mp__providers { grid-template-columns: 1fr; } }

/* Load truck: what to load next, and "too early" */
.ds-ld__next { display: flex; flex-direction: column; gap: 0.3rem; padding: 0.8rem 0.9rem; border-radius: 0.9rem; background: #eef4fb; box-shadow: inset 0 0 0 1px #c8dcf2; color: #0e2433; }
.ds-ld__next small { font-size: 0.72rem; font-weight: 800; letter-spacing: .04em; color: #1f5f9e; }
.ds-ld__next small b { padding: 0 0.4rem; border-radius: 999px; background: #1f5f9e; color: #fff; }
.ds-ld__next small b.is-middle { background: #4b3aa8; } .ds-ld__next small b.is-back { background: #8a5a00; }
.ds-ld__next strong { font-size: 1.15rem; }
.ds-ld__next > span { font-size: 0.85rem; opacity: .85; }
.ds-ld__bar { display: flex; gap: 0.25rem; margin-top: 0.2rem; }
.ds-ld__bar i { flex: 1; height: 0.45rem; border-radius: 999px; background: rgb(14 36 51 / .12); }
.ds-ld__bar i.is-done { background: #34c38f; } .ds-ld__bar i.is-now { background: #3b8fe0; }
.ds-ld__ends { display: flex; justify-content: space-between; font-size: 0.68rem; opacity: .7; }
.ds-ld__next.is-dark { position: absolute; top: calc(env(safe-area-inset-top) + 5.2rem); left: 1rem; right: 1rem; z-index: 3; background: rgb(10 18 25 / .82); box-shadow: inset 0 0 0 1px rgb(140 196 255 / .35); color: #eef3f6; backdrop-filter: blur(8px); }
.ds-ld__next.is-dark small { color: #8cc4ff; }
.ds-ld__next.is-dark .ds-ld__bar i { background: rgb(255 255 255 / .14); }
.ds-ld__next.is-dark .ds-ld__bar i.is-done { background: #34c38f; } .ds-ld__next.is-dark .ds-ld__bar i.is-now { background: #8cc4ff; }
.ds-ld__early { display: flex; flex-wrap: wrap; align-items: center; gap: 0.4rem 0.8rem; padding: 0.7rem 0.9rem; border-radius: 0.8rem; background: #fff1d6; color: #7a5200; font-size: 0.9rem; }
.ds-ld__kicker { display: block; font-size: 0.72rem; font-weight: 900; letter-spacing: .06em; color: #f3c98a; }
.ds-ld__spot { display: flex; align-items: baseline; gap: 0.6rem; padding: 0.55rem 0.8rem; border-radius: 0.8rem; background: rgb(140 196 255 / .14); color: #8cc4ff; }
.ds-ld__spot strong { font-size: 1.4rem; font-weight: 900; letter-spacing: .02em; }
.ds-ld__spot span { font-size: 0.85rem; color: #c9d5dc; }
.ds-ld__spot.is-middle { background: rgb(176 160 255 / .14); color: #c2b6ff; }
.ds-ld__spot.is-back { background: rgb(240 169 59 / .14); color: #f3c98a; }

/* Driver app: your stops and Navigate */
.ds-nav { display: contents; }
.ds-nav__next { display: flex; align-items: center; gap: 0.7rem; padding: 0.8rem 0.9rem; border-radius: 1rem; background: rgb(246 190 0 / .1); box-shadow: inset 0 0 0 1px rgb(246 190 0 / .35); }
.ds-nav__next > span { flex: 1; display: flex; flex-direction: column; min-width: 0; }
.ds-nav__next small { font-size: 0.75rem; color: #f6d36b; font-weight: 700; }
.ds-nav__next strong { font-size: 1rem; }
.ds-nav__next em { font-style: normal; font-size: 0.8rem; color: #a9b8c2; }
.ds-nav__next button { height: 2.5rem; padding: 0 1rem; border-radius: 0.7rem; background: var(--sa-gold, #f6be00); color: #0a1219; font-weight: 800; }
.ds-nav__row { gap: 0.7rem; }
.ds-nav__no { width: 2rem; height: 2rem; flex: none; border-radius: 50%; display: flex; align-items: center; justify-content: center; font-weight: 900; font-size: 0.85rem; background: rgb(255 255 255 / .1); }
.ds-nav__no.is-next { background: #f6be00; color: #0a1219; }
.ds-nav__no.is-prio { box-shadow: 0 0 0 2px #d9534a; }
.ds-nav__who { flex: 1; padding: 0; min-width: 0; display: flex; flex-direction: column; align-items: flex-start; text-align: left; }
.ds-nav__go { height: 2.1rem; padding: 0 0.75rem; border-radius: 0.6rem; background: rgb(140 196 255 / .14); color: #8cc4ff; font-size: 0.8rem; font-weight: 800; }
.ds-nav__hint { margin: 0; font-size: 0.78rem; color: #7f93a1; text-align: center; }
.ds-nav__hint button { color: #8cc4ff; font-weight: 700; }
.ds-nav__veil { position: fixed; inset: 0; z-index: 60; background: rgb(0 0 0 / .55); display: flex; align-items: flex-end; }
.ds-nav__sheet { width: 100%; max-width: 32rem; margin: 0 auto; padding: 1rem 1.1rem 1.6rem; border-radius: 1.6rem 1.6rem 0 0; background: #101c25; color: #eef3f6; display: flex; flex-direction: column; gap: 0.6rem; }
.ds-nav__sheet > small { font-size: 0.75rem; color: #7f93a1; }
.ds-nav__sheet > strong { font-size: 1.3rem; }
.ds-nav__addr { font-size: 0.9rem; color: #c9d5dc; line-height: 1.45; }
.ds-nav__chips { display: flex; gap: 0.4rem; flex-wrap: wrap; }
.ds-nav__chips em { font-style: normal; padding: 0.2rem 0.6rem; border-radius: 999px; background: rgb(255 255 255 / .08); font-size: 0.78rem; }
.ds-nav__ask { margin-top: 0.3rem; font-size: 0.85rem; }
.ds-nav__app { display: flex; align-items: center; gap: 0.75rem; height: 3.6rem; padding: 0 0.9rem; border-radius: 0.9rem; background: rgb(255 255 255 / .07); color: #fff; text-align: left; font-size: 1.2rem; }
.ds-nav__app > span { flex: 1; display: flex; flex-direction: column; font-size: 1rem; }
.ds-nav__app small { font-size: 0.75rem; color: #a9b8c2; }
.ds-nav__app i { width: 2.4rem; height: 2.4rem; flex: none; border-radius: 0.7rem; display: flex; align-items: center; justify-content: center; font-style: normal; font-weight: 900; font-size: 1.1rem; }
.ds-nav__app .is-waze { background: #33ccff; color: #0a1219; } .ds-nav__app .is-google { background: #fff; color: #1a73e8; } .ds-nav__app .is-apple { background: #e9eef2; color: #0e2433; }
.ds-nav__remember { display: flex; align-items: center; gap: 0.5rem; font-size: 0.82rem; color: #a9b8c2; }
.ds-nav__two { display: grid; grid-template-columns: 1fr 1fr; gap: 0.5rem; }
.ds-nav__soft { height: 2.8rem; border-radius: 0.8rem; background: rgb(140 196 255 / .12); color: #8cc4ff; font-weight: 800; font-size: 0.88rem; display: flex; align-items: center; justify-content: center; }
.ds-nav__soft.is-warn { background: rgb(240 169 59 / .14); color: #f3c98a; }
.ds-nav__back { display: flex; flex-direction: column; gap: 0.5rem; padding: 1rem; border-radius: 1.2rem; background: rgb(52 195 143 / .1); box-shadow: inset 0 0 0 1px rgb(52 195 143 / .4); }
.ds-nav__back small { font-size: 0.78rem; font-weight: 800; color: #6fe0b5; }
.ds-nav__back strong { font-size: 1.2rem; }
.ds-nav__back > span { font-size: 0.85rem; color: #c9d5dc; }
.ds-nav__link { font-size: 0.8rem; color: #7f93a1; }

/* ============================================================ Truck tracking */
.ds-tm { display: flex; flex-direction: column; gap: 0.9rem; }
.ds-tm__top { display: flex; justify-content: space-between; align-items: center; gap: 1rem; flex-wrap: wrap; }
.ds-tm__tabs { display: inline-flex; gap: 0.25rem; padding: 0.25rem; border-radius: 0.75rem; background: #e6ebef; }
.ds-tm__tabs button { height: 2rem; padding: 0 0.9rem; border-radius: 0.55rem; font-size: 0.82rem; font-weight: 800; color: #5b6b78; }
.ds-tm__tabs button.is-on { background: #fff; color: #0e2433; box-shadow: 0 1px 2px rgb(0 0 0 / .12); }
.ds-mp__badges .is-bad { background: #fde8e6; color: #8c1d18; }
.ds-tm__grid { display: grid; grid-template-columns: minmax(0, 1fr) 22rem; gap: 0.9rem; align-items: start; }
.ds-tm__map { height: 36rem; border-radius: 0.8rem; overflow: hidden; background: #e8eef2; z-index: 0; }
.ds-tm__map.is-small { height: 30rem; }
.ds-tm__side { display: flex; flex-direction: column; gap: 0.75rem; min-width: 0; }
.ds-tm__list { padding: 0.5rem; gap: 0.3rem; max-height: 22rem; overflow: auto; }
.ds-tm__row { display: flex; flex-direction: column; align-items: flex-start; gap: 0.15rem; width: 100%; padding: 0.55rem 0.65rem; border-radius: 0.6rem; background: #f6f8fa; text-align: left; }
.ds-tm__row.is-sel { background: #fff8e6; box-shadow: inset 0 0 0 2px #d4a72c; }
.ds-tm__row > span { display: flex; justify-content: space-between; gap: 0.5rem; width: 100%; font-size: 0.85rem; }
.ds-tm__row small { font-size: 0.75rem; color: #5b6b78; }
.ds-tm em.is-ok, .ds-tm em.is-warn, .ds-tm em.is-bad { font-style: normal; padding: 0.1rem 0.5rem; border-radius: 999px; font-size: 0.7rem; font-weight: 800; white-space: nowrap; }
.ds-tm em.is-ok { background: #e5f6ee; color: #17895e; } .ds-tm em.is-warn { background: #fff1d6; color: #9a6400; } .ds-tm em.is-bad { background: #fde8e6; color: #b3261e; }
.ds-tm__cardhead { display: flex; justify-content: space-between; align-items: center; gap: 0.5rem; font-size: 0.95rem; }
.ds-tm__crew { font-size: 0.82rem; color: #33424e; }
.ds-tm__facts { display: grid; grid-template-columns: 1fr 1fr; gap: 0.4rem; }
.ds-tm__facts span { display: flex; flex-direction: column; padding: 0.5rem 0.6rem; border-radius: 0.55rem; background: #f6f8fa; font-size: 0.72rem; color: #6b7b88; }
.ds-tm__facts b { font-size: 0.82rem; color: #0e2433; }
.ds-tm__btns { display: flex; gap: 0.4rem; flex-wrap: wrap; }
.ds-tm__replay { display: flex; align-items: center; gap: 0.7rem; padding: 0.2rem 0.3rem; }
.ds-tm__replay button { width: 2.1rem; height: 2.1rem; border-radius: 50%; background: #0e2433; color: #fff; flex: none; }
.ds-tm__replay input { flex: 1; accent-color: #1f6fa5; }
.ds-tm__replay small { color: #5b6b78; font-size: 0.75rem; }
.ds-tm__who { display: flex; align-items: center; gap: 0.8rem; }
.ds-tm__who b { font-size: 1.15rem; }
.ds-tm__who small { color: #5b6b78; font-size: 0.82rem; }
.ds-tm__who small b { font-size: 0.82rem; color: #0e2433; }
.ds-tm__icon { width: 3rem; height: 3rem; border-radius: 0.9rem; background: #0e2433; display: grid; place-items: center; font-size: 1.4rem; flex: none; }
.ds-tm__stats { display: grid; grid-template-columns: repeat(6, minmax(0, 1fr)); gap: 0.5rem; }
.ds-tm__stats.is-four { grid-template-columns: repeat(4, minmax(0, 1fr)); }
.ds-tm__stats > span { padding: 0.65rem 0.8rem; gap: 0.1rem; }
.ds-tm__stats small { font-size: 0.72rem; color: #6b7b88; }
.ds-tm__stats b { font-size: 1.2rem; }
.ds-tm__stats b.is-ok { color: #17895e; }
.ds-tm__stats em { font-style: normal; font-size: 0.7rem; color: #8a99a5; }
.ds-tm__now { margin: 0; font-size: 0.85rem; line-height: 1.6; }
.ds-tm__events { margin: 0; padding: 0; list-style: none; display: flex; flex-direction: column; }
.ds-tm__events li { display: grid; grid-template-columns: 2.6rem 0.8rem 1fr; gap: 0.5rem; align-items: start; min-height: 2rem; font-size: 0.8rem; line-height: 1.35; }
.ds-tm__events small { color: #6b7b88; font-size: 0.75rem; }
.ds-tm__events i { width: 0.7rem; height: 0.7rem; margin-top: 0.2rem; border-radius: 50%; background: #c9d1d8; box-shadow: 0 0 0 3px #fff; }
.ds-tm__events .is-start i { background: #0e2433; } .ds-tm__events .is-ok i { background: #17895e; } .ds-tm__events .is-warn i { background: #f0a93b; }
.ds-tm__events .is-bad i { background: #d9534a; } .ds-tm__events .is-now i { background: #1f6fa5; }
.ds-tm__table { display: flex; flex-direction: column; gap: 0.35rem; }
.ds-tm__table > div { display: grid; grid-template-columns: 6rem 6rem 9rem 4rem 5rem 5.5rem minmax(0, 1fr) 5.5rem; gap: 0.5rem; align-items: center; padding: 0.55rem 0.7rem; border-radius: 0.6rem; background: #f6f8fa; font-size: 0.82rem; }
.ds-tm__table > div.is-head { background: none; font-size: 0.72rem; font-weight: 800; color: #6b7b88; padding-top: 0; padding-bottom: 0; }
.ds-tm__table > div.is-sel { box-shadow: inset 0 0 0 2px #1f6fa5; }
.ds-tm__table .is-ok { color: #17895e; font-weight: 800; } .ds-tm__table .is-warn { color: #9a6400; font-weight: 800; }
.ds-tm__table small { color: #5b6b78; font-size: 0.75rem; }
.ds-tm__table button { color: #1f6fa5; font-weight: 800; font-size: 0.8rem; }
.ds-tm__alerts { display: flex; flex-direction: column; gap: 0.45rem; }
.ds-tm__alerts > div { display: flex; align-items: center; gap: 0.7rem; flex-wrap: wrap; padding: 0.65rem 0.75rem; border-radius: 0.7rem; background: #f6f8fa; }
.ds-tm__aicon { font-size: 1.1rem; }
.ds-tm__atext { flex: 1; min-width: 14rem; display: flex; flex-direction: column; gap: 0.1rem; font-size: 0.85rem; }
.ds-tm__atext small { color: #5b6b78; font-size: 0.75rem; }
.ds-tm__when { color: #6b7b88; font-size: 0.75rem; white-space: nowrap; }
.ds-tm__alerts input { height: 2.1rem; min-width: 12rem; padding: 0 0.6rem; border-radius: 0.5rem; border: 0; box-shadow: inset 0 0 0 1px #dfe5ea; background: #fff; font-size: 0.8rem; }
.ds-tm__srcs { display: grid; grid-template-columns: repeat(auto-fill, minmax(16rem, 1fr)); gap: 0.4rem; }
.ds-tm__srcs label, .ds-tm__form label { display: flex; justify-content: space-between; align-items: center; gap: 0.6rem; padding: 0.5rem 0.7rem; border-radius: 0.6rem; background: #f6f8fa; font-size: 0.85rem; }
.ds-tm__srcs small { color: #8a99a5; }
.ds-tm__srcs select, .ds-tm__form select, .ds-tm__form input { height: 2.1rem; padding: 0 0.5rem; border-radius: 0.5rem; border: 0; box-shadow: inset 0 0 0 1px #dfe5ea; background: #fff; font-size: 0.82rem; }
.ds-tm__form .is-ok, .ds-tm__srcs .is-ok { color: #17895e; }
.ds-tm__link { display: flex; flex-direction: column; gap: 0.4rem; padding: 0.75rem; border-radius: 0.7rem; background: #f3f5f7; font-size: 0.82rem; }
.ds-tm__link code { font-size: 0.75rem; word-break: break-all; }
.ds-tm__pin { display: flex !important; align-items: center; justify-content: center; border-radius: 999px; color: #fff; font: 900 12px/1 Archivo, sans-serif; border: 2px solid #fff; box-shadow: 0 1px 4px rgb(0 0 0 / .35); background: #0e2433; white-space: nowrap; }
.ds-tm__pin.is-done { background: #17895e; } .ds-tm__pin.is-mark { background: #f0a93b; }
.ds-tm__pin.is-start { border-radius: 0.5rem; color: #f6be00; font-size: 11px; }
.ds-tm__pin.is-truck { padding: 0 0.5rem; font-size: 12px; }
.ds-tm__pin.is-truck.is-warn { background: #9a6400; } .ds-tm__pin.is-truck.is-bad { background: #b3261e; }
.ds-tm__pin.is-truck.is-sel { box-shadow: 0 0 0 3px #f6be00, 0 2px 6px rgb(0 0 0 / .3); z-index: 1000 !important; }
.ds-tm__pin.is-ghost { background: #1f6fa5; font-size: 16px; }
.dark .ds-tm__row, .dark .ds-tm__facts span, .dark .ds-tm__table > div:not(.is-head), .dark .ds-tm__alerts > div, .dark .ds-tm__srcs label, .dark .ds-tm__form label, .dark .ds-tm__link { background: rgb(255 255 255 / .05); color: #e6edf3; }
.dark .ds-tm__facts b { color: #e6edf3; }
@media (max-width: 1100px) { .ds-tm__grid { grid-template-columns: 1fr; } .ds-tm__stats { grid-template-columns: repeat(3, 1fr); } .ds-tm__table > div { grid-template-columns: repeat(4, 1fr); } }

/* Driver app: tracking */
.ds-trk__ask { display: flex; flex-direction: column; gap: 0.7rem; margin: 0 0 1rem; padding: 1.2rem; border-radius: 1.5rem; background: rgb(140 196 255 / .07); box-shadow: inset 0 0 0 1px rgb(140 196 255 / .25); }
.ds-trk__pin { width: 3.2rem; height: 3.2rem; border-radius: 1rem; background: rgb(140 196 255 / .14); display: grid; place-items: center; font-size: 1.5rem; }
.ds-trk__ask strong { font-size: 1.35rem; letter-spacing: -0.02em; }
.ds-trk__ask p { margin: 0; font-size: 0.9rem; color: #c9d5dc; line-height: 1.5; }
.ds-trk__ask ul { margin: 0; padding: 0; list-style: none; display: flex; flex-direction: column; gap: 0.4rem; }
.ds-trk__ask li { display: flex; gap: 0.6rem; padding: 0.6rem 0.75rem; border-radius: 0.8rem; background: rgb(255 255 255 / .05); font-size: 0.85rem; }
.ds-trk__ask li b { color: #6fe0b5; } .ds-trk__ask li i { color: #8cc4ff; font-style: normal; font-weight: 900; }
.ds-trk__ask small { font-size: 0.75rem; color: #7f93a1; text-align: center; }
.ds-trk__bar { display: flex; align-items: center; gap: 0.6rem; width: 100%; margin: 0 0 0.8rem; padding: 0.55rem 0.8rem; border-radius: 0.9rem; background: rgb(52 195 143 / .1); box-shadow: inset 0 0 0 1px rgb(52 195 143 / .35); text-align: left; color: inherit; }
.ds-trk__bar i { width: 0.6rem; height: 0.6rem; flex: none; border-radius: 50%; background: #34c38f; box-shadow: 0 0 0 4px rgb(52 195 143 / .2); }
.ds-trk__bar > span { display: flex; flex-direction: column; }
.ds-trk__bar b { font-size: 0.82rem; } .ds-trk__bar small { font-size: 0.72rem; color: #a9b8c2; }
.ds-trk__bar.is-off { background: rgb(240 169 59 / .1); box-shadow: inset 0 0 0 1px rgb(240 169 59 / .4); }
.ds-trk__bar.is-off i { background: #f0a93b; box-shadow: 0 0 0 4px rgb(240 169 59 / .2); }

/* ============================================================ SMS + AI helpers */
.ds-sms__providers { grid-template-columns: repeat(4, minmax(0, 1fr)); }
.ds-sms__fields { display: grid; grid-template-columns: repeat(auto-fill, minmax(15rem, 1fr)); gap: 0.6rem; }
.ds-sms__fields label { display: flex; flex-direction: column; gap: 0.25rem; font-size: 0.8rem; font-weight: 700; }
.ds-sms__fields small { font-weight: 400; }
.ds-sms__fields small.is-ok { color: #17895e; font-weight: 700; }
.ds-sms__fields input, .ds-sms__fields select, .ds-sms__test input, .ds-sms__text { height: 2.5rem; padding: 0 0.75rem; border-radius: 0.6rem; border: 0; box-shadow: inset 0 0 0 1px #dfe5ea; background: #fff; font-size: 0.88rem; font-weight: 400; }
.ds-sms__test { display: inline-flex; gap: 0.4rem; margin-left: auto; }
.ds-sms__grid { display: grid; grid-template-columns: minmax(0, 1fr) minmax(0, 1.15fr); gap: 1rem; align-items: start; }
.ds-sms__kind { display: flex; align-items: center; gap: 0.7rem; padding: 0.65rem 0.75rem; border-radius: 0.75rem; background: #f6f8fa; }
.ds-sms__kind.is-sel { background: #fff8e6; box-shadow: inset 0 0 0 2px #d4a72c; }
.ds-sms__kind > small { color: #6b7b88; font-size: 0.75rem; white-space: nowrap; }
.ds-sms__kindtext { flex: 1; display: flex; flex-direction: column; text-align: left; font-size: 0.88rem; }
.ds-sms__kindtext small { color: #5b6b78; font-size: 0.75rem; }
.ds-sms__switch { width: 2.5rem; height: 1.5rem; flex: none; padding: 0.15rem; border-radius: 999px; background: #c9d1d8; display: flex; justify-content: flex-start; }
.ds-sms__switch.is-on { background: #17895e; justify-content: flex-end; }
.ds-sms__switch i { width: 1.2rem; height: 1.2rem; border-radius: 50%; background: #fff; box-shadow: 0 1px 2px rgb(0 0 0 / .2); }
.ds-sms__text { height: auto; padding: 0.7rem 0.8rem; line-height: 1.5; font-family: ui-monospace, Menlo, monospace; resize: vertical; width: 100%; }
.ds-sms__blanks { display: flex; flex-wrap: wrap; gap: 0.3rem; }
.ds-sms__blanks em { font-style: normal; padding: 0.1rem 0.5rem; border-radius: 999px; background: #f2efff; color: #4b3aa8; font-size: 0.7rem; font-weight: 800; }
.ds-sms__ai { display: flex; flex-wrap: wrap; gap: 0.35rem; align-items: center; }
.ds-sms__ai button { height: 2.1rem; padding: 0 0.75rem; border-radius: 0.55rem; background: #f2efff; color: #4b3aa8; font-weight: 800; font-size: 0.8rem; }
.ds-sms__ai small { color: #6b7b88; font-size: 0.75rem; }
.ds-sms__ainote { display: flex; align-items: center; gap: 0.6rem; padding: 0.6rem 0.75rem; border-radius: 0.65rem; background: #f2efff; color: #4b3aa8; font-size: 0.82rem; font-weight: 700; }
.ds-sms__ainote button { margin-left: auto; padding: 0.25rem 0.6rem; border-radius: 0.45rem; background: #fff; font-weight: 800; }
.ds-sms__checks { display: flex; flex-direction: column; gap: 0.3rem; }
.ds-sms__checks span { padding: 0.4rem 0.6rem; border-radius: 0.5rem; font-size: 0.8rem; }
.ds-sms__checks .is-ok { background: #e5f6ee; color: #0f5c3f; } .ds-sms__checks .is-warn { background: #fff1d6; color: #7a5200; }
.ds-sms__label { font-size: 0.82rem; margin-top: 0.3rem; }
.ds-sms__phone { display: flex; flex-direction: column; gap: 0.4rem; padding: 0.8rem; border-radius: 1rem; background: #eef1f4; }
.ds-sms__phone small { text-align: center; font-size: 0.7rem; color: #6b7b88; }
.ds-sms__phone span { align-self: flex-start; max-width: 92%; padding: 0.6rem 0.75rem; border-radius: 1rem 1rem 1rem 0.3rem; background: #fff; font-size: 0.88rem; line-height: 1.45; color: #0e2433; }
.ds-sms__other { display: grid; grid-template-columns: 5rem 1fr; gap: 0.6rem; padding: 0.5rem 0.7rem; border-radius: 0.6rem; background: #f6f8fa; text-align: left; font-size: 0.8rem; }
.ds-sms__other span { color: #33424e; }
.ds-tm__stats.is-five { grid-template-columns: repeat(5, minmax(0, 1fr)); }
.ds-tm__stats b em { font-style: normal; font-size: 0.75rem; color: #6b7b88; font-weight: 400; }
.ds-tm__stats b.is-bad { color: #b3261e; }
.ds-tm__ainote { display: flex; flex-direction: column; gap: 0.1rem; margin-top: 0.3rem; padding: 0.5rem 0.65rem; border-radius: 0.55rem; background: #f2efff; color: #2c2470; font-size: 0.8rem; line-height: 1.45; }
.ds-tm__ainote small { color: #4b3aa8; font-weight: 800; font-size: 0.7rem; }
.ds-tm__aiacts { display: flex; flex-wrap: wrap; gap: 0.3rem; margin-top: 0.25rem; }
.ds-tm__aiacts i { font-style: normal; padding: 0.15rem 0.5rem; border-radius: 0.4rem; background: #eef1f4; font-size: 0.72rem; font-weight: 700; }
.ds-tm__daytext { background: #f2efff; }
.ds-tm__daytext small { color: #4b3aa8; font-weight: 800; font-size: 0.75rem; }
.ds-tm__daytext p { margin: 0; font-size: 0.98rem; line-height: 1.55; color: #2c2470; }
.ds-tm__daygrid { display: grid; grid-template-columns: repeat(auto-fill, minmax(17rem, 1fr)); gap: 0.6rem; }
.ds-tm__daycard { display: flex; flex-direction: column; align-items: flex-start; gap: 0.25rem; padding: 0.8rem; border-radius: 0.9rem; background: #fff; box-shadow: 0 0 0 1px #e6ebef; text-align: left; }
.ds-tm__daycard.is-sel { background: #fff8e6; box-shadow: inset 0 0 0 2px #d4a72c; }
.ds-tm__daycard > span:first-child { display: flex; justify-content: space-between; width: 100%; }
.ds-tm__daycard small { color: #5b6b78; font-size: 0.78rem; }
.ds-tm__daycard em { font-style: normal; padding: 0.1rem 0.5rem; border-radius: 999px; font-size: 0.7rem; font-weight: 800; }
.ds-tm__daycard em.is-ok { background: #e5f6ee; color: #17895e; } .ds-tm__daycard em.is-mid { background: #eef4fb; color: #1f5f9e; } .ds-tm__daycard em.is-warn { background: #fff1d6; color: #9a6400; }
.ds-tm__daynums { display: grid; grid-template-columns: repeat(4, 1fr); gap: 0.25rem; width: 100%; margin-top: 0.2rem; }
.ds-tm__daynums i { font-style: normal; display: flex; flex-direction: column; padding: 0.35rem; border-radius: 0.45rem; background: #f6f8fa; font-size: 0.65rem; color: #6b7b88; }
.ds-tm__daynums b { font-size: 0.85rem; color: #0e2433; }
.ds-tm__aibox { margin: 0; display: flex; flex-direction: column; gap: 0.15rem; padding: 0.7rem 0.85rem; border-radius: 0.7rem; background: #f2efff; color: #2c2470; line-height: 1.55; }
.ds-tm__aibox small { color: #4b3aa8; font-weight: 800; font-size: 0.7rem; }
.ds-tm__goodbad { display: grid; grid-template-columns: 1fr 1fr; gap: 0.6rem; }
.ds-tm__goodbad span { display: flex; flex-direction: column; padding: 0.6rem 0.75rem; border-radius: 0.6rem; font-size: 0.82rem; line-height: 1.45; }
.ds-tm__goodbad .is-ok { background: #e5f6ee; color: #0f5c3f; } .ds-tm__goodbad .is-warn { background: #fff1d6; color: #7a5200; }
.dark .ds-sms__kind, .dark .ds-sms__other, .dark .ds-tm__daycard, .dark .ds-tm__daynums i { background: rgb(255 255 255 / .05); color: #e6edf3; box-shadow: none; }
.dark .ds-sms__fields input, .dark .ds-sms__fields select, .dark .ds-sms__test input, .dark .ds-sms__text { background: rgb(255 255 255 / .06); color: #e6edf3; }
@media (max-width: 1100px) { .ds-sms__grid, .ds-sms__providers { grid-template-columns: 1fr; } .ds-tm__stats.is-five { grid-template-columns: repeat(2, 1fr); } }

/* ============================== Help guide ============================== */
.ds-help { --h-ink: var(--ds-navy); --h-muted: #5b6b77; --h-card: #fff; --h-line: rgb(14 36 51 / 0.1); --h-soft: #f3f6f8; --h-accent: var(--ds-signal);
    display: flex; flex-direction: column; gap: 1rem; color: var(--h-ink); max-width: 60rem; }
.dark .ds-help { --h-ink: #e6edf3; --h-muted: #93a5b3; --h-card: #10283a; --h-line: rgb(255 255 255 / 0.09); --h-soft: rgb(255 255 255 / 0.04); }
.ds-help button { cursor: pointer; }
.ds-help__hero { display: flex; align-items: flex-start; justify-content: space-between; gap: 1rem; flex-wrap: wrap; }
.ds-help__hero h1 { font-size: 1.75rem; font-weight: 800; letter-spacing: -0.02em; line-height: 1.15; margin: 0; }
.ds-help__hero p { margin: 0.3rem 0 0; color: var(--h-muted); }
.ds-help__lang { display: inline-flex; padding: 0.2rem; border-radius: 999px; background: var(--h-soft); box-shadow: inset 0 0 0 1px var(--h-line); flex: none; }
.ds-help__lang button { padding: 0.3rem 0.8rem; border-radius: 999px; font-size: 0.8rem; font-weight: 700; color: var(--h-muted); }
.ds-help__lang button.is-on { background: var(--ds-navy); color: #fff; }
.dark .ds-help__lang button.is-on { background: var(--ds-signal); color: #0e2433; }
.ds-help__search { display: flex; align-items: center; gap: 0.5rem; padding: 0.4rem 0.4rem 0.4rem 0.9rem; border-radius: 1rem; background: var(--h-card); box-shadow: 0 0 0 1px var(--h-line), 0 6px 20px -12px rgb(14 36 51 / 0.35); }
.ds-help__search:focus-within { box-shadow: 0 0 0 2px var(--ds-signal), 0 6px 20px -12px rgb(14 36 51 / 0.35); }
.ds-help__search-icon { color: var(--h-muted); display: flex; }
.ds-help__search input { flex: 1; min-width: 0; border: 0; background: transparent; font-size: 1rem; padding: 0.55rem 0; color: inherit; outline: none; box-shadow: none; }
.ds-help__search input::-webkit-search-cancel-button { display: none; }
.ds-help__clear { width: 2rem; height: 2rem; border-radius: 50%; color: var(--h-muted); font-size: 1.2rem; }
.ds-help__ask { padding: 0.6rem 1.1rem; border-radius: 0.75rem; font-weight: 800; background: var(--ds-navy); color: #fff; white-space: nowrap; }
.dark .ds-help__ask { background: var(--ds-signal); color: #0e2433; }
.ds-help__tries { display: flex; flex-wrap: wrap; align-items: center; gap: 0.4rem; margin: -0.25rem 0 0; font-size: 0.85rem; color: var(--h-muted); }
.ds-help__tries button { padding: 0.3rem 0.7rem; border-radius: 999px; background: var(--h-soft); box-shadow: inset 0 0 0 1px var(--h-line); color: var(--h-ink); }
.ds-help__tries button:hover { box-shadow: inset 0 0 0 1px var(--ds-signal); }
.ds-help__ai { display: flex; gap: 0.85rem; align-items: flex-start; padding: 1rem 1.1rem; border-radius: 1rem; background: linear-gradient(120deg, rgb(246 190 0 / 0.16), rgb(246 190 0 / 0.04)); box-shadow: inset 0 0 0 1px rgb(246 190 0 / 0.45); }
.ds-help__ai.is-off { background: var(--h-soft); box-shadow: inset 0 0 0 1px var(--h-line); }
.ds-help__ai-icon { font-size: 1.4rem; line-height: 1; }
.ds-help__ai strong { display: block; font-weight: 800; }
.ds-help__ai p { margin: 0.2rem 0 0; color: var(--h-muted); font-size: 0.9rem; }
.ds-help__answer { padding: 1rem 1.1rem; border-radius: 1rem; background: var(--h-card); box-shadow: 0 0 0 1px var(--h-line); }
.ds-help__answer.is-ai { box-shadow: inset 4px 0 0 var(--ds-signal), 0 0 0 1px var(--h-line); }
.ds-help__answer small { font-size: 0.75rem; font-weight: 800; color: var(--h-muted); }
.ds-help__answer p { margin: 0.35rem 0 0.6rem; font-size: 1.02rem; line-height: 1.5; }
.ds-help__answer-open { font-weight: 800; color: var(--ds-navy); text-decoration: underline; text-underline-offset: 3px; text-align: left; }
.dark .ds-help__answer-open { color: var(--ds-signal); }
.ds-help__results, .ds-help__related { display: flex; flex-direction: column; gap: 0.4rem; }
.ds-help h3 { font-size: 0.85rem; font-weight: 800; color: var(--h-muted); margin: 0.25rem 0; }
.ds-help__muted { color: var(--h-muted); font-size: 0.9rem; margin: 0; }
.ds-help__row { display: flex; align-items: center; gap: 0.8rem; width: 100%; padding: 0.75rem 0.9rem; border-radius: 0.9rem; background: var(--h-card); box-shadow: 0 0 0 1px var(--h-line); text-align: left; color: inherit; }
.ds-help__row:hover { box-shadow: 0 0 0 1px var(--ds-signal); }
.ds-help__row-icon { width: 2.25rem; height: 2.25rem; display: grid; place-items: center; border-radius: 0.7rem; background: var(--h-soft); flex: none; font-size: 1.1rem; }
.ds-help__row-text { flex: 1; min-width: 0; display: flex; flex-direction: column; gap: 0.1rem; }
.ds-help__row-text strong { font-weight: 750; }
.ds-help__row-text small { color: var(--h-muted); font-size: 0.82rem; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.ds-help__row-n { font-size: 0.75rem; color: var(--h-muted); white-space: nowrap; }
.ds-help__chev { color: var(--h-muted); font-size: 1.2rem; }
.ds-help__topics { display: grid; grid-template-columns: repeat(auto-fill, minmax(16rem, 1fr)); gap: 0.75rem; }
.ds-help__topic { padding: 1rem; border-radius: 1rem; background: var(--h-card); box-shadow: 0 0 0 1px var(--h-line); }
.ds-help__topic h3 { display: flex; align-items: center; gap: 0.45rem; color: var(--h-ink); font-size: 0.95rem; margin: 0 0 0.5rem; }
.ds-help__topic h3 small { margin-left: auto; font-size: 0.75rem; color: var(--h-muted); font-weight: 700; }
.ds-help__topic ul { list-style: none; margin: 0; padding: 0; display: flex; flex-direction: column; }
.ds-help__topic li button { width: 100%; text-align: left; padding: 0.35rem 0; font-size: 0.9rem; color: inherit; border-top: 1px solid var(--h-line); }
.ds-help__topic li:first-child button { border-top: 0; }
.ds-help__topic li button:hover { color: #b48800; }
.dark .ds-help__topic li button:hover { color: var(--ds-signal); }
.ds-help__bar { display: flex; align-items: center; gap: 0.6rem; }
.ds-help__bar > .ds-help__lang { margin-left: auto; }
.ds-help__bar-title { font-size: 1.15rem; font-weight: 800; }
.ds-help__back { font-weight: 800; color: var(--h-ink); padding: 0.35rem 0.2rem; }
.ds-help__x { width: 2.2rem; height: 2.2rem; border-radius: 50%; background: var(--h-soft); font-size: 1.3rem; line-height: 1; color: var(--h-ink); }
.ds-help__guide { display: flex; flex-direction: column; gap: 1rem; }
.ds-help__ghead { display: flex; align-items: flex-start; gap: 0.9rem; flex-wrap: wrap; }
.ds-help__ghead > div { flex: 1; min-width: 14rem; }
.ds-help__gicon { width: 3rem; height: 3rem; display: grid; place-items: center; border-radius: 0.9rem; font-size: 1.5rem; background: rgb(246 190 0 / 0.18); flex: none; }
.ds-help__ghead h2 { font-size: 1.45rem; font-weight: 800; letter-spacing: -0.015em; line-height: 1.2; margin: 0; }
.ds-help__ghead p { margin: 0.3rem 0 0; color: var(--h-muted); line-height: 1.5; }
.ds-help__doit { padding: 0.6rem 1rem; border-radius: 0.75rem; background: var(--ds-signal); color: #0e2433; font-weight: 800; white-space: nowrap; }
.ds-help__when, .ds-help__result { margin: 0; padding: 0.75rem 0.9rem; border-radius: 0.8rem; background: var(--h-soft); line-height: 1.5; }
.ds-help__when strong, .ds-help__result strong { display: block; font-size: 0.8rem; color: var(--h-muted); }
.ds-help__result { background: rgb(23 137 94 / 0.1); }
.ds-help__result strong { color: var(--ds-ok); }
.ds-help__steps { list-style: none; margin: 0; padding: 0; display: flex; flex-direction: column; gap: 0; }
.ds-help__steps li { display: flex; gap: 0.9rem; padding-bottom: 1.1rem; position: relative; }
.ds-help__steps li:not(:last-child)::before { content: ''; position: absolute; left: 0.95rem; top: 2.1rem; bottom: 0.2rem; width: 2px; background: var(--h-line); }
.ds-help__n { width: 1.9rem; height: 1.9rem; flex: none; display: grid; place-items: center; border-radius: 50%; background: var(--ds-navy); color: #fff; font-weight: 800; font-size: 0.9rem; }
.dark .ds-help__n { background: var(--ds-signal); color: #0e2433; }
.ds-help__steps strong { display: block; font-weight: 800; margin-top: 0.2rem; }
.ds-help__steps p { margin: 0.2rem 0 0; line-height: 1.55; max-width: 40rem; }
.ds-help__shot { display: block; width: fit-content; margin-top: 0.6rem; max-width: min(100%, 26rem); border-radius: 0.8rem; overflow: hidden; box-shadow: 0 0 0 1px var(--h-line), 0 8px 24px -14px rgb(0 0 0 / 0.5); }
.ds-help__shot img { display: block; max-width: 100%; max-height: 30rem; width: auto; height: auto; }
.ds-help__problems details { border-radius: 0.8rem; background: var(--h-card); box-shadow: 0 0 0 1px var(--h-line); margin-bottom: 0.4rem; }
.ds-help__problems summary { padding: 0.7rem 0.9rem; font-weight: 700; cursor: pointer; }
.ds-help__problems details p { margin: 0; padding: 0 0.9rem 0.8rem; line-height: 1.5; color: var(--h-muted); }
.ds-help__vote { display: flex; align-items: center; gap: 0.5rem; flex-wrap: wrap; padding-top: 0.75rem; border-top: 1px solid var(--h-line); font-size: 0.9rem; color: var(--h-muted); }
.ds-help__vote button { padding: 0.35rem 0.8rem; border-radius: 999px; background: var(--h-soft); box-shadow: inset 0 0 0 1px var(--h-line); color: var(--h-ink); font-weight: 700; }
.ds-help__center-link { margin-top: auto; padding-top: 0.75rem; font-weight: 800; font-size: 0.9rem; color: var(--h-muted); }
/* "?" in the top bar */
.ds-help-q { width: 2.1rem; height: 2.1rem; border-radius: 50%; display: grid; place-items: center; font-weight: 900; font-size: 1rem; color: var(--ds-navy); background: rgb(246 190 0 / 0.25); box-shadow: inset 0 0 0 1px rgb(246 190 0 / 0.7); margin-right: 0.35rem; }
.ds-help-q:hover { background: var(--ds-signal); }
.dark .ds-help-q { color: var(--ds-signal); background: rgb(246 190 0 / 0.12); }
/* the panel that "?" opens */
.ds-help-drawer { position: fixed; inset: 0; z-index: 60; display: flex; justify-content: flex-end; }
.ds-help-drawer__shade { position: absolute; inset: 0; background: rgb(6 16 24 / 0.45); border: 0; }
.ds-help-drawer__panel { position: relative; width: min(30rem, 100%); max-width: none; height: 100%; overflow-y: auto; box-sizing: border-box; padding: 1.1rem 1.2rem 1.5rem; background: #f7f9fa; box-shadow: -20px 0 50px -20px rgb(0 0 0 / 0.45); animation: help-in .22s ease-out; }
.dark .ds-help-drawer__panel { background: #0b1c28; }
@keyframes help-in { from { transform: translateX(24px); opacity: 0; } to { transform: none; opacity: 1; } }
.ds-help-drawer__panel .ds-help__topics { grid-template-columns: 1fr; }
.ds-help-drawer__panel .ds-help__shot { max-width: 100%; }
/* Scan app and Driver app: the whole phone screen, dark like the apps */
.ds-help-drawer.is-phone .ds-help-drawer__panel { width: 100%; max-width: 34rem; margin: 0 auto; box-shadow: none; animation: sa-up .25s ease-out;
    padding: calc(env(safe-area-inset-top) + 1rem) 1.2rem calc(env(safe-area-inset-bottom) + 1.5rem);
    --h-ink: #eef3f6; --h-muted: #8fa3b1; --h-card: rgb(255 255 255 / 0.05); --h-line: rgb(255 255 255 / 0.08); --h-soft: rgb(255 255 255 / 0.05); }
.ds-help-drawer.is-phone { background: radial-gradient(120% 70% at 0% 0%, #15293a 0%, #0a1219 55%); justify-content: center; }
.ds-help-drawer.is-phone .ds-help-drawer__panel { background: transparent; }
.ds-help-drawer.is-phone .ds-help__lang button.is-on, .ds-help-drawer.is-phone .ds-help__ask, .ds-help-drawer.is-phone .ds-help__n { background: var(--ds-signal); color: #0a1219; }
.ds-help-drawer.is-phone .ds-help__answer-open { color: var(--ds-signal); }
.ds-help-drawer.is-phone .ds-help__search { box-shadow: inset 0 0 0 1px rgb(255 255 255 / 0.12); }
.ds-help-drawer.is-phone .ds-help__row, .ds-help-drawer.is-phone .ds-help__topic li button { min-height: 2.75rem; }
.ds-help-drawer.is-phone .ds-help__topic li button:hover { color: var(--ds-signal); }
.ds-help-drawer.is-phone .ds-help__row-text small { white-space: normal; }
.ds-sa__help { display: grid; place-items: center; width: 2.5rem; height: 2.5rem; border-radius: 50%; flex: none; font-weight: 900; font-size: 1.05rem; color: var(--sa-gold); background: rgb(246 190 0 / 0.12); box-shadow: inset 0 0 0 1px rgb(246 190 0 / 0.35); }
.ds-sa__hello .ds-sa__help { margin-left: auto; margin-right: -0.4rem; }
.ds-sa__title--help { flex-direction: row; align-items: center; justify-content: space-between; }
.ds-sa__title--help > span { display: flex; flex-direction: column; gap: 0.25rem; }
@media (max-width: 40rem) { .ds-help__row-n { display: none; } .ds-help__hero h1 { font-size: 1.45rem; } }
@media (prefers-reduced-motion: reduce) { .ds-help-drawer__panel { animation: none !important; } }

/* ------------------------------------------------------------------ Fuel (office) */
.ds-fu { display: flex; flex-direction: column; gap: 1rem; }
.ds-fu__top { display: flex; flex-wrap: wrap; align-items: center; justify-content: space-between; gap: 0.75rem; }
.ds-fu__month, .ds-fu__form select, .ds-fu__form input[type=text], .ds-fu__tr select, .ds-fu__tr input { height: 2.25rem; padding: 0 0.7rem; border-radius: 0.55rem; border: 1px solid #d5dde3; background: #fff; font-size: 0.85rem; color: inherit; }
.dark .ds-fu__month, .dark .ds-fu__form select, .dark .ds-fu__form input[type=text], .dark .ds-fu__tr select, .dark .ds-fu__tr input { background: #0b1d2a; border-color: rgb(255 255 255 / .12); }
.ds-fu .ds-tm__stats em { display: block; }
.ds-fu .is-bad { color: #c8372d; }
.ds-fu .is-ok { color: #17895e; }
.dark .ds-fu .is-bad { color: #ff8a7e; }
.dark .ds-fu .is-ok { color: #4fd3a0; }
.ds-fu__alertbar { text-align: left; padding: 0.7rem 1rem; border-radius: 0.75rem; background: #fff4e0; color: #7a4a00; font-weight: 700; font-size: 0.88rem; }
.dark .ds-fu__alertbar { background: rgb(240 169 59 / .14); color: #f6c46b; }
.ds-fu__table { padding: 0.25rem 0; overflow-x: auto; }
.ds-fu__tr { display: grid; gap: 0.75rem; align-items: center; width: 100%; padding: 0.65rem 1rem; text-align: left; font-size: 0.88rem; border-top: 1px solid rgb(0 0 0 / .06); min-width: 40rem; }
.dark .ds-fu__tr { border-color: rgb(255 255 255 / .07); }
.ds-fu__tr.is-head { border-top: 0; font-size: 0.72rem; font-weight: 700; color: #6b7b88; }
button.ds-fu__tr:hover { background: rgb(0 0 0 / .025); }
.dark button.ds-fu__tr:hover { background: rgb(255 255 255 / .03); }
.ds-fu__tr small { display: block; font-size: 0.74rem; color: #6b7b88; }
.ds-fu__tr.is-trucks { grid-template-columns: 2fr 1fr 1fr 1.2fr 1fr 1.6fr; }
.ds-fu__tr.is-weeks { grid-template-columns: 1fr 1fr 1fr; min-width: 0; }
.ds-fu__tr.is-vat { grid-template-columns: 0.7fr 2fr 1fr 1fr 1fr 1fr 1fr; }
.ds-fu__tr.is-set { grid-template-columns: 2fr 1fr 1fr 1fr; }
.ds-fu__chg { margin-left: 0.35rem; font-style: normal; font-size: 0.74rem; font-weight: 700; color: #6b7b88; }
.ds-fu__filter { margin: 0; font-size: 0.88rem; }
.ds-fu__filter button, .ds-fu__link { text-decoration: underline; color: #1d6fb8; }
.ds-fu__fills { display: flex; flex-direction: column; gap: 0.6rem; }
.ds-fu__fill { display: grid; grid-template-columns: 4.5rem 1fr auto; gap: 1rem; align-items: center; padding: 0.75rem 1rem; }
.ds-fu__photo { width: 4.5rem; height: 4.5rem; border-radius: 0.6rem; overflow: hidden; background: #eef2f5; display: grid; place-items: center; font-size: 0.7rem; color: #8a99a5; }
.dark .ds-fu__photo { background: rgb(255 255 255 / .05); }
.ds-fu__photo img { width: 100%; height: 100%; object-fit: cover; }
.ds-fu__fillmain { display: flex; flex-direction: column; gap: 0.2rem; min-width: 0; }
.ds-fu__fillmain small { color: #6b7b88; font-size: 0.78rem; }
.ds-fu__chips { display: flex; flex-wrap: wrap; gap: 0.3rem; margin-top: 0.2rem; }
.ds-fu__chips em, .ds-fu__line em { font-style: normal; font-size: 0.72rem; font-weight: 700; padding: 0.15rem 0.5rem; border-radius: 999px; background: #eef2f5; color: #3d4f5c; }
.dark .ds-fu__chips em, .dark .ds-fu__line em { background: rgb(255 255 255 / .06); color: #c9d5de; }
.ds-fu__chips em.is-bad, .ds-fu__line em.is-bad { background: #fde8e6; }
.ds-fu__chips em.is-ok, .ds-fu__line em.is-ok { background: #e2f5ec; }
.dark .ds-fu__chips em.is-bad, .dark .ds-fu__line em.is-bad { background: rgb(255 107 94 / .14); }
.dark .ds-fu__chips em.is-ok, .dark .ds-fu__line em.is-ok { background: rgb(52 195 143 / .14); }
.ds-fu__fillnums { display: flex; flex-direction: column; align-items: flex-end; gap: 0.1rem; font-size: 0.8rem; color: #6b7b88; }
.ds-fu__fillnums b { font-size: 1.05rem; color: inherit; }
.ds-fu__fillnums b { color: #0e2433; }
.dark .ds-fu__fillnums b { color: #e6edf3; }
.ds-fu__alerts { display: flex; flex-direction: column; gap: 0.5rem; }
.ds-fu__alert { display: grid; grid-template-columns: 2.25rem 1fr auto; gap: 0.75rem; align-items: start; padding: 0.8rem 1rem; border-radius: 0.8rem; background: #fff8ec; box-shadow: inset 3px 0 0 #f0a93b; }
.ds-fu__alert.is-red { background: #fff1ef; box-shadow: inset 3px 0 0 #e0473b; }
.dark .ds-fu__alert { background: rgb(240 169 59 / .08); }
.dark .ds-fu__alert.is-red { background: rgb(255 107 94 / .09); }
.ds-fu__alert b { display: block; font-size: 0.9rem; }
.ds-fu__alert small { display: block; font-size: 0.8rem; color: #5b6b78; margin-top: 0.15rem; }
.dark .ds-fu__alert small { color: #a9b8c3; }
.ds-fu__alerticon { font-size: 1.25rem; line-height: 1.5rem; }
.ds-fu__when { white-space: nowrap; font-size: 0.74rem; color: #8a99a5; }
.ds-fu__two { display: grid; grid-template-columns: minmax(0, 1fr) minmax(0, 1.4fr); gap: 1rem; align-items: start; }
.ds-fu__two > section, .ds-fu__steps > section { padding: 1rem 1.15rem; display: flex; flex-direction: column; gap: 0.7rem; }
.ds-fu h3 { margin: 0; font-size: 0.98rem; font-weight: 800; }
.ds-fu__where { margin: 0; padding-left: 1.1rem; font-size: 0.82rem; list-style: disc; display: flex; flex-direction: column; gap: 0.2rem; }
.ds-fu__form { display: flex; flex-wrap: wrap; gap: 0.5rem; align-items: center; }
.ds-fu__form input[type=file] { font-size: 0.8rem; max-width: 100%; }
.ds-fu__form.is-stack { flex-direction: column; align-items: stretch; }
.ds-fu__form.is-stack label { display: flex; flex-direction: column; gap: 0.2rem; font-size: 0.78rem; color: #6b7b88; }
.ds-fu__err { margin: 0; color: #c8372d; font-size: 0.8rem; }
.ds-fu__counts { display: flex; flex-wrap: wrap; gap: 0.3rem; }
.ds-fu__counts button { padding: 0.25rem 0.65rem; border-radius: 999px; font-size: 0.75rem; font-weight: 700; background: #eef2f5; color: #3d4f5c; }
.ds-fu__counts button.is-on { background: #0e2433; color: #fff; }
.dark .ds-fu__counts button { background: rgb(255 255 255 / .06); color: #c9d5de; }
.dark .ds-fu__counts button.is-on { background: #e6edf3; color: #0e2433; }
.ds-fu__lines { display: flex; flex-direction: column; max-height: 32rem; overflow-y: auto; }
.ds-fu__line { display: grid; grid-template-columns: 1fr auto auto; gap: 0.75rem; align-items: center; padding: 0.5rem 0; border-top: 1px solid rgb(0 0 0 / .06); font-size: 0.84rem; }
.dark .ds-fu__line { border-color: rgb(255 255 255 / .07); }
.ds-fu__line small { color: #6b7b88; font-size: 0.75rem; }
.ds-fu__prices { display: grid; grid-template-columns: 1fr 1fr; gap: 0.6rem; }
.ds-fu__prices span { display: flex; flex-direction: column; padding: 0.75rem; border-radius: 0.7rem; background: #f3f6f8; }
.dark .ds-fu__prices span { background: rgb(255 255 255 / .04); }
.ds-fu__prices small, .ds-fu__prices em { font-size: 0.74rem; color: #6b7b88; font-style: normal; }
.ds-fu__prices b { font-size: 1.4rem; }
.ds-fu__vat { display: grid; grid-template-columns: repeat(3, minmax(0, 1fr)) auto; gap: 0.6rem; align-items: stretch; }
.ds-fu__vat > span { padding: 0.7rem 0.9rem; display: flex; flex-direction: column; gap: 0.1rem; }
.ds-fu__vat small, .ds-fu__vat em { font-size: 0.74rem; color: #6b7b88; font-style: normal; }
.ds-fu__vat b { font-size: 1.2rem; }
.ds-fu__vat > span.is-ok b { color: #17895e; }
.ds-fu__vat > span.is-bad b { color: #c8372d; }
.ds-fu__export { display: grid; place-items: center; padding: 0 1.1rem; border-radius: 0.75rem; background: #17895e; color: #fff; font-weight: 800; font-size: 0.88rem; }
.ds-fu__steps { display: grid; grid-template-columns: repeat(4, minmax(0, 1fr)); gap: 0.8rem; align-items: start; }
.ds-fu__num { display: inline-grid; place-items: center; width: 1.5rem; height: 1.5rem; margin-right: 0.35rem; border-radius: 50%; background: #0e2433; color: #fff; font-size: 0.75rem; }
.dark .ds-fu__num { background: #e6edf3; color: #0e2433; }
.ds-fu__calc { display: grid; grid-template-columns: auto 1fr; gap: 0.35rem 0.75rem; margin: 0; font-size: 0.84rem; }
.ds-fu__calc dt { color: #6b7b88; }
.ds-fu__calc dd { margin: 0; text-align: right; }
.ds-fu__calc small { display: block; font-size: 0.7rem; color: #8a99a5; }
.ds-fu__big { margin: 0; font-size: 1.9rem; font-weight: 800; letter-spacing: -0.02em; }
.ds-fu__hint { margin: 0; padding: 0.5rem 0.7rem; border-radius: 0.6rem; background: #eef5fb; font-size: 0.8rem; }
.dark .ds-fu__hint { background: rgb(90 168 255 / .1); }
@media (max-width: 1100px) { .ds-fu__two, .ds-fu__steps { grid-template-columns: 1fr; } .ds-fu__vat { grid-template-columns: 1fr 1fr; } }
@media (max-width: 640px) { .ds-fu__fill { grid-template-columns: 3.5rem 1fr; } .ds-fu__fillnums { grid-column: 2; align-items: flex-start; } .ds-fu__photo { width: 3.5rem; height: 3.5rem; } }

/* ------------------------------------------------------------------ Fuel (Driver app) */
.ds-fd__home { display: grid; grid-template-columns: 2.6rem 1fr auto; gap: 0.8rem; align-items: center; padding: 0.85rem 1rem; border-radius: 1.2rem; background: var(--sa-glass); box-shadow: inset 0 0 0 1px var(--sa-line); color: var(--sa-text); }
.ds-fd__home > span:first-child { display: grid; place-items: center; width: 2.6rem; height: 2.6rem; border-radius: 0.8rem; background: rgb(246 190 0 / .14); font-size: 1.3rem; }
.ds-fd__home b { display: block; font-size: 1rem; }
.ds-fd__home small { color: var(--sa-muted); font-size: 0.8rem; }
.ds-fd__top { display: grid; grid-template-columns: 2.5rem 1fr auto; gap: 0.75rem; align-items: center; }
.ds-fd__top > span:nth-child(2) { display: flex; flex-direction: column; }
.ds-fd__top small { color: var(--sa-muted); font-size: 0.8rem; }
.ds-fd__top strong { font-size: 1.5rem; font-weight: 700; letter-spacing: -0.02em; }
.ds-fd__back { display: grid; place-items: center; width: 2.5rem; height: 2.5rem; border-radius: 50%; background: rgb(255 255 255 / .06); color: var(--sa-text); font-size: 1.6rem; line-height: 1; }
.ds-fd__dots { display: flex; gap: 0.3rem; }
.ds-fd__dots i { width: 0.5rem; height: 0.5rem; border-radius: 50%; background: rgb(255 255 255 / .15); }
.ds-fd__dots i.is-done { background: var(--sa-ok); }
.ds-fd__dots i.is-on { background: var(--sa-gold); width: 1.3rem; border-radius: 999px; }
.ds-fd__cash { padding: 0.75rem 0.95rem; border-radius: 1rem; background: rgb(52 195 143 / .1); font-size: 0.9rem; }
.ds-fd__cash small { display: block; color: var(--sa-muted); font-size: 0.76rem; margin-top: 0.15rem; }
.ds-fd__intro { display: flex; flex-direction: column; align-items: center; text-align: center; gap: 0.5rem; margin-top: 1.5rem; }
.ds-fd__intro strong { font-size: 1.35rem; }
.ds-fd__intro p { margin: 0; color: var(--sa-muted); font-size: 0.92rem; max-width: 26rem; }
.ds-fd__big { display: grid; place-items: center; width: 5rem; height: 5rem; border-radius: 50%; background: rgb(255 255 255 / .06); font-size: 2.3rem; }
.ds-fd__big.is-ok { background: rgb(52 195 143 / .16); color: var(--sa-ok); font-weight: 800; }
.ds-fd__tin { padding: 0.6rem 0.8rem; border-radius: 0.8rem; background: rgb(246 190 0 / .1); color: var(--sa-text) !important; }
.ds-fd__actions { display: flex; flex-direction: column; gap: 0.6rem; margin-top: auto; }
.ds-fd__actions .ds-sa__primary, .ds-fd__actions .ds-sa__secondary { width: 100%; }
.ds-fd__thumb { display: grid; grid-template-columns: 4rem 1fr; gap: 0.8rem; align-items: center; padding: 0.5rem; border-radius: 1rem; background: var(--sa-glass); color: var(--sa-muted); font-size: 0.85rem; }
.ds-fd__thumb img { width: 4rem; height: 4rem; object-fit: cover; border-radius: 0.65rem; }
.ds-fd__odo { width: 100%; max-height: 14rem; object-fit: cover; border-radius: 1rem; }
.ds-fd__warn { padding: 0.7rem 0.9rem; border-radius: 0.9rem; background: rgb(240 169 59 / .14); color: #f6c46b; font-size: 0.88rem; }
.ds-fd__warn.is-bad { background: rgb(255 107 94 / .15); color: #ff9d93; }
.ds-fd__seg { display: grid; grid-auto-flow: column; grid-auto-columns: 1fr; gap: 0.3rem; padding: 0.3rem; border-radius: 1rem; background: rgb(255 255 255 / .05); }
.ds-fd__seg button { height: 2.9rem; border-radius: 0.75rem; color: var(--sa-muted); font-weight: 700; }
.ds-fd__seg button.is-on { background: var(--sa-gold); color: #0a1219; }
.ds-fd__seg.is-small button { height: 2.3rem; padding: 0 0.8rem; font-size: 0.85rem; }
.ds-fd__form { display: grid; grid-template-columns: 1fr 1fr; gap: 0.6rem; }
.ds-fd__form label { display: flex; flex-direction: column; gap: 0.25rem; }
.ds-fd__form label.is-wide, .ds-fd__form .ds-sa__err { grid-column: 1 / -1; }
.ds-fd__form small { font-size: 0.76rem; color: var(--sa-muted); }
.ds-fd__form input { height: 3rem; padding: 0 0.85rem; border-radius: 0.85rem; border: 0; background: rgb(255 255 255 / .07); color: var(--sa-text); font-size: 1rem; color-scheme: dark; }
.ds-fd__form input:focus { outline: 2px solid var(--sa-gold); }
.ds-fd__form .is-total input { height: 3.4rem; font-size: 1.35rem; font-weight: 700; }
.ds-fd__ask { display: flex; align-items: center; justify-content: space-between; gap: 0.75rem; font-size: 0.9rem; }
.ds-fd__kml { display: grid; grid-template-columns: 1fr 1fr; border-radius: 1rem; background: var(--sa-glass); box-shadow: inset 0 0 0 1px var(--sa-line); }
.ds-fd__kml span { display: flex; flex-direction: column; padding: 0.8rem 1rem; }
.ds-fd__kml span + span { box-shadow: inset 1px 0 0 var(--sa-line); }
.ds-fd__kml small { color: var(--sa-muted); font-size: 0.76rem; }
.ds-fd__kml b { font-size: 1.4rem; }
.ds-fd__btn { display: grid; place-items: center; margin-top: auto; }

/* ------------------------------------------------------------------ Warehouse sections, sets, truck waiting (Scan app) */
.ds-sx__tile { display: flex; flex-direction: column; align-items: center; gap: 0.15rem; padding: 0.9rem 1rem; border-radius: 1.2rem; background: var(--sx, #1d6fb8); color: #fff; text-align: center; animation: ds-sx-in .2s ease-out; }
.ds-sx__tile small { font-size: 0.8rem; font-weight: 700; opacity: .85; }
.ds-sx__tile strong { font-size: 3.6rem; line-height: 1; font-weight: 900; letter-spacing: -0.02em; }
.ds-sx__tile span { font-size: 1.05rem; font-weight: 800; }
.ds-sx__tile em { font-style: normal; font-size: 0.8rem; opacity: .9; }
.ds-sx__tile.is-truck strong { font-size: 3.6rem; letter-spacing: 0.02em; }
.ds-sx__setrows { list-style: none; margin: 0.25rem 0 0; padding: 0; display: flex; flex-direction: column; gap: 0.3rem; font-size: 0.8rem; color: var(--sa-text); }
.ds-sx__setrows li { display: grid; grid-template-columns: 1.4rem 1fr; }
.ds-sx__setadd { margin-top: 0.35rem; min-height: 2.8rem; border-radius: 0.75rem; background: #f6be00; color: #0a1219; font-weight: 800; font-size: 0.9rem; padding: 0 0.8rem; }
.ds-sx__here { display: flex; justify-content: space-between; align-items: center; gap: 0.5rem; padding: 0.55rem 0.8rem; border-radius: 0.8rem; background: rgb(246 140 0 / .16); color: #ffd39a; font-size: 0.85rem; }
@keyframes ds-sx-in { from { transform: scale(.96); opacity: .4; } to { transform: none; opacity: 1; } }
@media (prefers-reduced-motion: reduce) { .ds-sx__tile { animation: none; } }
.ds-sx__set { display: flex; flex-direction: column; gap: 0.35rem; padding: 0.7rem 0.9rem; border-radius: 1rem; background: rgb(255 255 255 / .06); font-size: 0.92rem; }
.ds-sx__set small { color: var(--sa-muted); font-size: 0.8rem; }
.ds-sx__set.is-done { background: rgb(52 195 143 / .14); }
.ds-sx__set.is-split { background: rgb(240 169 59 / .14); }
.ds-sx__set.is-split small { color: #f6c46b; }
.ds-sx__dots { display: flex; gap: 0.25rem; }
.ds-sx__dots i { flex: 1; max-width: 2.2rem; height: 0.4rem; border-radius: 999px; background: rgb(255 255 255 / .15); }
.ds-sx__dots i.is-on { background: var(--sa-ok); }
.ds-sx__link { align-self: center; padding: 0.35rem 0.6rem; color: var(--sa-gold); font-size: 0.88rem; font-weight: 700; text-decoration: underline; text-underline-offset: 3px; }
.ds-sx__team { display: flex; flex-wrap: wrap; gap: 0.35rem; }
.ds-sx__team span { padding: 0.25rem 0.65rem; border-radius: 999px; background: rgb(255 255 255 / .06); font-size: 0.8rem; color: var(--sa-muted); }
.ds-sx__team span.is-me { color: var(--sa-gold); box-shadow: inset 0 0 0 1px rgb(246 190 0 / .4); }
.ds-sx__team b { color: var(--sa-text); margin-left: 0.2rem; }
.ds-sx__truck { display: flex; flex-direction: column; gap: 0.5rem; padding: 0.75rem 0.9rem; border-radius: 1rem; background: rgb(232 89 12 / .16); box-shadow: inset 0 0 0 1px rgb(232 89 12 / .5); }
.ds-sx__truck.is-paused { background: rgb(255 255 255 / .05); box-shadow: inset 0 0 0 1px var(--sa-line); }
.ds-sx__truckhead { display: flex; justify-content: space-between; align-items: center; gap: 0.5rem; font-size: 0.9rem; }
.ds-sx__truckhead button { padding: 0.3rem 0.6rem; border-radius: 0.6rem; background: rgb(255 255 255 / .1); color: var(--sa-text); font-size: 0.78rem; font-weight: 700; margin-left: 0.25rem; }
.ds-sx__truckn { display: grid; grid-template-columns: repeat(3, 1fr); gap: 0.4rem; font-size: 0.74rem; color: var(--sa-muted); }
.ds-sx__truckn b { display: block; font-size: 1.15rem; color: var(--sa-text); }
.ds-sx__picker { display: flex; flex-direction: column; gap: 0.45rem; padding: 0.8rem; border-radius: 1rem; background: rgb(255 255 255 / .05); }
.ds-sx__picker > button:not(.ds-sx__link) { display: flex; flex-direction: column; align-items: flex-start; padding: 0.65rem 0.8rem; border-radius: 0.8rem; background: rgb(255 255 255 / .07); color: var(--sa-text); text-align: left; }
.ds-sx__picker small, .ds-sx__picker p { color: var(--sa-muted); font-size: 0.8rem; margin: 0; }
.ds-sx__open { display: flex; flex-direction: column; gap: 0.6rem; width: 100%; padding: 0.9rem; border-radius: 1rem; background: rgb(240 169 59 / .1); box-shadow: inset 0 0 0 1px rgb(240 169 59 / .4); text-align: left; }
.ds-sx__open > small { color: var(--sa-muted); font-size: 0.78rem; }
.ds-sx__openrow { display: flex; flex-direction: column; gap: 0.35rem; font-size: 0.9rem; }
.ds-sx__miss { display: flex; flex-direction: column; gap: 0.3rem; padding: 0.5rem 0.6rem; border-radius: 0.7rem; background: rgb(255 255 255 / .05); }
.ds-sx__miss small { color: var(--sa-muted); }
.ds-sx__why { display: flex; flex-wrap: wrap; gap: 0.3rem; }
.ds-sx__why button { padding: 0.3rem 0.55rem; border-radius: 999px; background: rgb(255 255 255 / .08); color: var(--sa-muted); font-size: 0.74rem; font-weight: 700; }
.ds-sx__why button.is-on { background: var(--sa-gold); color: #0a1219; }

/* ------------------------------------------------------------------ Settings · Warehouse sections */
.ds-ws { display: flex; flex-direction: column; gap: 1rem; }
.ds-ws__top { display: flex; flex-wrap: wrap; justify-content: space-between; align-items: flex-end; gap: 0.75rem; }
.ds-ws__wh { display: flex; flex-direction: column; gap: 0.25rem; font-size: 0.8rem; color: #6b7b88; }
.ds-ws__acts { display: flex; gap: 0.5rem; flex-wrap: wrap; }
.ds-ws select, .ds-ws input[type=text], .ds-ws textarea { min-height: 2.25rem; padding: 0.35rem 0.6rem; border-radius: 0.55rem; border: 1px solid #d5dde3; background: #fff; font-size: 0.85rem; color: inherit; width: 100%; box-sizing: border-box; }
.dark .ds-ws select, .dark .ds-ws input[type=text], .dark .ds-ws textarea { background: #0b1d2a; border-color: rgb(255 255 255 / .12); }
.ds-ws__list { padding: 0.25rem 0; overflow-x: auto; }
.ds-ws__row { display: grid; grid-template-columns: 7.5rem 1.2fr 0.9fr 1.3fr 2fr 4rem 2rem; gap: 0.6rem; align-items: center; padding: 0.6rem 1rem; border-top: 1px solid rgb(0 0 0 / .06); min-width: 62rem; }
.dark .ds-ws__row { border-color: rgb(255 255 255 / .07); }
.ds-ws__row.is-head { border-top: 0; font-size: 0.72rem; font-weight: 700; color: #6b7b88; }
.ds-ws__code { display: grid; grid-template-columns: 2.6rem 1fr; gap: 0.3rem; align-items: center; }
.ds-ws__code input { text-align: center; font-weight: 900; font-size: 1.05rem !important; color: #fff !important; background: var(--c) !important; border-color: var(--c) !important; }
.ds-ws__code select { font-size: 0.7rem !important; padding: 0.2rem !important; }
.ds-ws__muted { color: #6b7b88; font-size: 0.8rem; margin: 0; }
.ds-ws__del { width: 2rem; height: 2rem; border-radius: 0.5rem; color: #c8372d; }
.ds-ws__del:hover { background: #fde8e6; }
.ds-ws__empty { padding: 1.25rem; display: flex; flex-direction: column; align-items: flex-start; gap: 0.75rem; }
.ds-ws__empty p { margin: 0; color: #6b7b88; }
.ds-ws__err { margin: 0.5rem 1rem; color: #c8372d; font-size: 0.85rem; }
.ds-ws__two { display: grid; grid-template-columns: 1fr 1fr; gap: 1rem; }
.ds-ws__box { padding: 1rem 1.15rem; display: flex; flex-direction: column; gap: 0.6rem; }
.ds-ws__box h3 { margin: 0; font-size: 0.98rem; font-weight: 800; }
.ds-ws__toggle { display: flex; gap: 0.7rem; align-items: flex-start; cursor: pointer; }
.ds-ws__toggle input { margin-top: 0.25rem; width: 1.1rem; height: 1.1rem; }
.ds-ws__toggle small { display: block; color: #6b7b88; font-size: 0.8rem; margin-top: 0.15rem; }
@media (max-width: 900px) { .ds-ws__two { grid-template-columns: 1fr; } }
.ds-ws__result { display: flex; gap: 0.9rem; align-items: center; margin-top: 0.75rem; padding: 0.75rem 1rem; border-radius: 0.9rem; background: color-mix(in srgb, var(--c) 12%, transparent); box-shadow: inset 0 0 0 1px color-mix(in srgb, var(--c) 40%, transparent); }
.ds-ws__result > strong { display: grid; place-items: center; min-width: 3rem; height: 3rem; padding: 0 0.4rem; border-radius: 0.7rem; background: var(--c); color: #fff; font-size: 1.6rem; font-weight: 900; }
.ds-ws__result small { display: block; color: #6b7b88; font-size: 0.8rem; }

/* ------------------------------------------------------------------ Sea shipments, wrong hub & returns */
.ds-sp { display: flex; flex-direction: column; gap: 1rem; }
.ds-sp h3 { margin: 0; font-size: 0.98rem; font-weight: 800; }
.ds-sp select, .ds-sp input[type=text], .ds-sp input[type=number], .ds-sp input[type=date] { min-height: 2.25rem; padding: 0.35rem 0.6rem; border-radius: 0.55rem; border: 1px solid #d5dde3; background: #fff; font-size: 0.85rem; color: inherit; box-sizing: border-box; }
.dark .ds-sp select, .dark .ds-sp input[type=text], .dark .ds-sp input[type=number], .dark .ds-sp input[type=date] { background: #0b1d2a; border-color: rgb(255 255 255 / .12); }
.ds-sp__new { padding: 1rem 1.15rem; display: flex; flex-direction: column; gap: 0.6rem; }
.ds-sp__newrow { display: flex; flex-wrap: wrap; gap: 0.5rem; align-items: center; }
.ds-sp__newrow select, .ds-sp__newrow input { flex: 1 1 12rem; }
.ds-sp__err { margin: 0; color: #c8372d; font-size: 0.85rem; }
.ds-sp__filter { display: flex; gap: 0.35rem; }
.ds-sp__filter button { padding: 0.35rem 0.85rem; border-radius: 999px; font-size: 0.8rem; font-weight: 700; background: #eef2f5; color: #3d4f5c; }
.ds-sp__filter button.is-on { background: #0e2433; color: #fff; }
.dark .ds-sp__filter button { background: rgb(255 255 255 / .06); color: #c9d5de; }
.dark .ds-sp__filter button.is-on { background: #e6edf3; color: #0e2433; }
.ds-sp__list { display: flex; flex-direction: column; gap: 0.5rem; }
.ds-sp__item { display: grid; grid-template-columns: 2.5rem 1fr auto auto; gap: 1rem; align-items: center; padding: 0.8rem 1rem; }
.ds-sp__icon { font-size: 1.5rem; }
.ds-sp__main { display: flex; flex-direction: column; gap: 0.2rem; min-width: 0; }
.ds-sp__main small, .ds-sp__nums small { color: #6b7b88; font-size: 0.78rem; }
.ds-sp__bar { display: flex; gap: 0.2rem; margin-top: 0.25rem; max-width: 20rem; }
.ds-sp__bar i { flex: 1; height: 0.35rem; border-radius: 999px; background: #dfe5ea; }
.ds-sp__bar i.is-done { background: #17895e; }
.ds-sp__bar i.is-now { background: #f6be00; }
.dark .ds-sp__bar i { background: rgb(255 255 255 / .1); }
.ds-sp__nums { display: flex; flex-direction: column; align-items: flex-end; }
.ds-sp__nums b { font-size: 1.2rem; }
.ds-sp__state { padding: 0.25rem 0.7rem; border-radius: 999px; font-size: 0.75rem; font-weight: 800; background: #eef5fb; color: #1d6fb8; white-space: nowrap; }
.ds-sp__state.is-received { background: #e2f5ec; color: #17895e; }
.ds-sp__state.is-preparing { background: #eef2f5; color: #3d4f5c; }
.ds-sp__steps { display: grid; grid-auto-flow: column; grid-auto-columns: 1fr; gap: 0.5rem; padding: 1rem; overflow-x: auto; }
.ds-sp__step { display: flex; flex-direction: column; gap: 0.3rem; min-width: 6rem; font-size: 0.85rem; color: #8a99a5; }
.ds-sp__step i { height: 0.4rem; border-radius: 999px; background: #dfe5ea; }
.ds-sp__step.is-done { color: inherit; }
.ds-sp__step.is-done i { background: #17895e; }
.ds-sp__step.is-now { color: inherit; }
.ds-sp__step.is-now i { background: #f6be00; }
.ds-sp__step small { font-size: 0.72rem; color: #8a99a5; }
.ds-sp__head { display: flex; flex-wrap: wrap; justify-content: space-between; align-items: center; gap: 0.75rem; }
.ds-sp__track { display: flex; gap: 0.75rem; align-items: center; font-size: 1rem; }
.ds-sp__track > span:first-child { font-size: 1.6rem; }
.ds-sp__track small { display: block; color: #6b7b88; font-size: 0.78rem; }
.ds-sp__acts { display: flex; gap: 0.5rem; flex-wrap: wrap; }
.ds-sp__block { display: flex; flex-direction: column; gap: 0.25rem; padding: 0.7rem 1rem; border-radius: 0.75rem; background: #fff4e0; color: #7a4a00; font-size: 0.88rem; }
.dark .ds-sp__block { background: rgb(240 169 59 / .14); color: #f6c46b; }
.ds-sp__grid { display: grid; grid-template-columns: 1.4fr 1fr; gap: 1rem; align-items: start; }
.ds-sp__box { padding: 1rem 1.15rem; display: flex; flex-direction: column; gap: 0.7rem; }
.ds-sp__nums4 { display: grid; grid-template-columns: repeat(4, 1fr); gap: 0.5rem; }
.ds-sp__nums4 span { display: flex; flex-direction: column; padding: 0.7rem; border-radius: 0.7rem; background: #f3f6f8; }
.dark .ds-sp__nums4 span { background: rgb(255 255 255 / .04); }
.ds-sp__nums4 small { font-size: 0.72rem; color: #6b7b88; }
.ds-sp__nums4 b { font-size: 1.4rem; }
.ds-sp__nums4 .is-bad b { color: #c8372d; }
.ds-sp__warn { margin: 0; padding: 0.55rem 0.75rem; border-radius: 0.6rem; background: #fde8e6; color: #a3281f; font-size: 0.85rem; }
.dark .ds-sp__warn { background: rgb(255 107 94 / .12); color: #ff9d93; }
.ds-sp__sets { display: flex; flex-direction: column; gap: 0.25rem; font-size: 0.85rem; padding: 0.6rem 0.75rem; border-radius: 0.6rem; background: #eef5fb; }
.dark .ds-sp__sets { background: rgb(90 168 255 / .08); }
.ds-sp__dl { display: grid; grid-template-columns: 1fr auto; gap: 0.35rem 0.75rem; margin: 0; font-size: 0.88rem; }
.ds-sp__dl dt { color: #6b7b88; }
.ds-sp__dl dd { margin: 0; text-align: right; font-variant-numeric: tabular-nums; }
.ds-sp__perbox { display: flex; justify-content: space-between; align-items: baseline; margin: 0; padding: 0.7rem 0.9rem; border-radius: 0.7rem; background: #eef5fb; font-weight: 800; }
.ds-sp__perbox b { font-size: 1.4rem; }
.dark .ds-sp__perbox { background: rgb(90 168 255 / .08); }
.ds-sp__pics { display: flex; gap: 0.5rem; }
.ds-sp__pics a { display: flex; flex-direction: column; gap: 0.2rem; font-size: 0.72rem; color: #6b7b88; }
.ds-sp__pics img { width: 5rem; height: 5rem; object-fit: cover; border-radius: 0.6rem; }
.ds-sp__form { padding: 1rem 1.15rem; display: flex; flex-direction: column; gap: 0.8rem; }
.ds-sp__fields { display: grid; grid-template-columns: repeat(4, minmax(0, 1fr)); gap: 0.6rem; }
.ds-sp__fields label { display: flex; flex-direction: column; gap: 0.25rem; font-size: 0.75rem; color: #6b7b88; }
.ds-sp__fields .is-wide { grid-column: span 2; }
.ds-sp__fields input[type=file] { font-size: 0.78rem; }
.ds-sp__table { padding: 0.25rem 0; overflow-x: auto; }
.ds-sp__tr { display: grid; grid-template-columns: 1.4fr 1fr 1.6fr auto; gap: 0.8rem; align-items: center; padding: 0.7rem 1rem; border-top: 1px solid rgb(0 0 0 / .06); min-width: 46rem; font-size: 0.88rem; }
.dark .ds-sp__tr { border-color: rgb(255 255 255 / .07); }
.ds-sp__tr.is-head { border-top: 0; font-size: 0.72rem; font-weight: 700; color: #6b7b88; }
.ds-sp__tr > span { display: flex; flex-direction: column; gap: 0.2rem; }
.ds-sp__tr small { color: #6b7b88; font-size: 0.76rem; }
.ds-sp__tr select { font-size: 0.75rem; min-height: 1.9rem; }
.ds-sp__tag { align-self: flex-start; font-style: normal; font-size: 0.72rem; font-weight: 800; padding: 0.15rem 0.55rem; border-radius: 999px; background: #eef2f5; color: #3d4f5c; }
.ds-sp__tag.is-bad { background: #fde8e6; color: #a3281f; }
.ds-sp__ok { color: #17895e; }
.ds-sp__btns { flex-direction: row !important; gap: 0.35rem; flex-wrap: wrap; justify-content: flex-end; }
.ds-sp__pad { padding: 1rem; }
.ds-sp__barrow { display: grid; grid-template-columns: 11rem 1fr 2.5rem; gap: 0.6rem; align-items: center; font-size: 0.86rem; }
.ds-sp__barrow i { height: 0.7rem; border-radius: 999px; background: #eef2f5; overflow: hidden; }
.ds-sp__barrow i b { display: block; height: 100%; background: #1d6fb8; border-radius: 999px; }
@media (max-width: 1000px) { .ds-sp__grid { grid-template-columns: 1fr; } .ds-sp__fields { grid-template-columns: 1fr 1fr; } .ds-sp__nums4 { grid-template-columns: 1fr 1fr; } }
.ds-sx__stop { margin: 0; padding: 0.7rem 0.9rem; border-radius: 0.9rem; background: rgb(255 107 94 / .15); color: #ff9d93; font-weight: 700; font-size: 0.9rem; text-align: left; }
.ds-ws__row.is-view { grid-template-columns: 4rem 1.3fr 2fr 6rem 1.6fr; min-width: 48rem; }
.ds-ws__row.is-view > span { display: flex; flex-direction: column; }
.ds-ws__badge { display: grid !important; place-items: center; width: 2.6rem; height: 2.6rem; border-radius: 0.6rem; background: var(--c); color: #fff; font-weight: 900; font-size: 1.15rem; }
.ds-ws__pad { padding: 1rem; }
.ds-ws__box input[type=text] { max-width: 22rem; }
.ds-sp__tr.is-cost { grid-template-columns: 1.6fr 1fr 1.2fr 1.2fr 1fr; min-width: 40rem; }
.ds-sp__barrow.is-plain { grid-template-columns: 1fr auto auto; }
/* ============================== Box sizes ============================== */
.ds-bx { display: flex; flex-direction: column; gap: 1rem; }
.ds-bx__head { display: flex; align-items: center; justify-content: space-between; gap: 1rem; flex-wrap: wrap; }
.ds-bx__head p { margin: 0; max-width: 46rem; color: var(--ds-steel); }
.ds-bx__switch { display: inline-flex; align-items: center; gap: 0.6rem; padding: 0.5rem 0.9rem 0.5rem 0.5rem; border-radius: 0.8rem; font-weight: 800; background: #fff; color: var(--ds-steel); box-shadow: inset 0 0 0 1px rgb(14 36 51 / 0.12); cursor: pointer; }
.ds-bx__switch i { position: relative; width: 2.4rem; height: 1.4rem; border-radius: 999px; background: #c7d0d7; }
.ds-bx__switch i::after { content: ''; position: absolute; top: 0.2rem; left: 0.2rem; width: 1rem; height: 1rem; border-radius: 50%; background: #fff; transition: left .15s; }
.ds-bx__switch.is-on { background: #e7f5ee; color: #17694a; box-shadow: none; }
.ds-bx__switch.is-on i { background: var(--ds-ok); }
.ds-bx__switch.is-on i::after { left: 1.2rem; }
.ds-bx__two { display: grid; grid-template-columns: minmax(0, 1.25fr) minmax(0, 1fr); gap: 1rem; align-items: start; }
@media (max-width: 64rem) { .ds-bx__two { grid-template-columns: 1fr; } }
.ds-bx__types, .ds-bx__trucks, .ds-bx__same { display: flex; flex-direction: column; gap: 0.5rem; }
.ds-bx__side { display: flex; flex-direction: column; gap: 1rem; }
.ds-bx__type { display: grid; grid-template-columns: minmax(0, 1fr) auto 4rem; align-items: center; gap: 0.75rem; padding: 0.7rem 0.8rem; border-radius: 0.8rem; box-shadow: inset 0 0 0 1px rgb(14 36 51 / 0.08); }
.ds-bx__type.is-new { background: #fff8e0; box-shadow: inset 0 0 0 1px #f2dc8c; }
.ds-bx__type.is-plain { background: rgb(14 36 51 / 0.03); box-shadow: none; }
.ds-bx__name { display: flex; flex-direction: column; gap: 0.2rem; min-width: 0; }
.ds-bx__name > span:first-child { display: flex; align-items: center; gap: 0.5rem; flex-wrap: wrap; }
.ds-bx__name small { color: var(--ds-steel); font-size: 0.78rem; }
.ds-bx__tag { font-style: normal; font-size: 0.65rem; font-weight: 800; padding: 0.1rem 0.45rem; border-radius: 999px; }
.ds-bx__tag.is-base { background: var(--ds-navy); color: #fff; }
.ds-bx__tag.is-new { background: #fff1c2; color: #7a5600; }
.ds-bx__links { display: flex; gap: 0.75rem; }
.ds-bx__links button { font-size: 0.75rem; font-weight: 700; color: var(--ds-steel); text-decoration: underline; text-underline-offset: 2px; }
.ds-bx__step { display: inline-flex; align-items: center; gap: 0.35rem; }
.ds-bx__step button { width: 2rem; height: 2rem; border-radius: 0.5rem; background: rgb(14 36 51 / 0.07); font-weight: 800; font-size: 1.05rem; }
.ds-bx__step b { min-width: 2.2rem; text-align: center; font-size: 1.05rem; font-variant-numeric: tabular-nums; }
.ds-bx__step input { width: 4rem; text-align: center; padding: 0.3rem; border-radius: 0.5rem; border: 1px solid rgb(14 36 51 / 0.15); font-weight: 800; background: transparent; }
.ds-bx__pic { display: flex; align-items: flex-end; justify-content: center; height: 2.6rem; }
.ds-bx__pic i { display: block; border-radius: 4px; background: var(--ds-navy-3); }
.ds-bx__same > div, .ds-bx__trucks > div { display: flex; align-items: center; gap: 0.6rem; padding: 0.55rem 0; border-top: 1px solid rgb(14 36 51 / 0.08); }
.ds-bx__same > div > span, .ds-bx__trucks > div > span:first-child { flex: 1; display: flex; flex-direction: column; gap: 0.15rem; min-width: 0; }
.ds-bx__same small, .ds-bx__trucks small { color: var(--ds-steel); font-size: 0.78rem; }
.ds-bx__trucks small.ds-bx__past { color: #5b46c2; }
.ds-bx__ai { align-self: flex-start; padding: 0.55rem 0.9rem; border-radius: 0.7rem; font-weight: 800; background: #f1eefc; color: #3b2f7a; box-shadow: inset 0 0 0 1px #d9d1f7; }
.dark .ds-bx__type { box-shadow: inset 0 0 0 1px rgb(255 255 255 / 0.08); }
.dark .ds-bx__type.is-new { background: rgb(246 190 0 / 0.08); }
.dark .ds-bx__switch { background: #10283a; }
.dark .ds-bx__step button { background: rgb(255 255 255 / 0.08); }
.dark .ds-bx__pic i { background: var(--ds-signal); }
.ds-sa__size { background: rgb(246 190 0 / 0.18) !important; color: #f6be00 !important; font-weight: 800; }
.ds-sa__count small.ds-sa__space { color: #f6be00; font-weight: 700; }
.ds-bx__note { margin: 0; padding: 0.6rem 0.8rem; border-radius: 0.7rem; background: #fff8e0; color: #7a5600; font-size: 0.9rem; }
.ds-bx__dims { display: flex; flex-wrap: wrap; align-items: center; gap: 0.25rem; font-size: 0.75rem; color: #6b7b88; margin-top: 0.25rem; }
.ds-bx__dims input { width: 3.6rem; height: 1.8rem; padding: 0 0.35rem; border-radius: 0.4rem; border: 1px solid #d5dde3; background: #fff; font-size: 0.78rem; color: inherit; }
.dark .ds-bx__dims input { background: #0b1d2a; border-color: rgb(255 255 255 / .12); }
.ds-bx__dims button { margin-left: 0.25rem; padding: 0.15rem 0.5rem; border-radius: 999px; background: #eef5fb; color: #1d6fb8; font-weight: 700; font-size: 0.72rem; }
.ds-sx__topup { display: flex; flex-direction: column; gap: 0.45rem; width: 100%; padding: 0.9rem; border-radius: 1rem; background: rgb(52 195 143 / .1); box-shadow: inset 0 0 0 1px rgb(52 195 143 / .4); text-align: left; }
.ds-sx__topup > small { color: var(--sa-muted); font-size: 0.78rem; }
.ds-sx__toprow { display: grid; grid-template-columns: 1fr auto; gap: 0.5rem; align-items: center; padding: 0.5rem 0.6rem; border-radius: 0.7rem; background: rgb(255 255 255 / .05); font-size: 0.86rem; }
.ds-sx__toprow small { display: block; color: var(--sa-muted); font-size: 0.76rem; }
.ds-sx__toprow button { padding: 0.35rem 0.7rem; border-radius: 0.6rem; background: var(--sa-ok); color: #0a1219; font-weight: 800; font-size: 0.78rem; }
.ds-sp__lines { display: flex; flex-wrap: wrap; gap: 0.35rem; }
.ds-sp__line { display: inline-flex; align-items: center; gap: 0.35rem; padding: 0.3rem 0.4rem 0.3rem 0.7rem; border-radius: 999px; background: #eef2f5; font-size: 0.8rem; }
.dark .ds-sp__line { background: rgb(255 255 255 / .06); }
.ds-sp__x { width: 1.4rem; height: 1.4rem; border-radius: 50%; color: #c8372d; }
.ds-sp__search { display: flex; align-items: center; gap: 0.5rem; padding: 0 0.75rem; min-height: 2.6rem; border-radius: 0.7rem; box-shadow: inset 0 0 0 1.5px #0e2433; background: #fff; }
.dark .ds-sp__search { background: #0b1d2a; box-shadow: inset 0 0 0 1.5px rgb(255 255 255 / .3); }
.ds-sp__search input { flex: 1; border: 0 !important; box-shadow: none !important; background: transparent !important; outline: none; font-size: 0.92rem; padding: 0 !important; }
.ds-sp__search button { width: 1.5rem; height: 1.5rem; border-radius: 50%; background: #eef2f5; font-size: 0.7rem; }
.ds-sp__group { margin-top: 0.4rem; font-size: 0.72rem; color: #6b7b88; }
.ds-sp__pick { display: grid; grid-template-columns: 1.1rem 1fr auto; gap: 0.7rem; align-items: center; padding: 0.7rem 0.8rem; border-radius: 0.75rem; text-align: left; box-shadow: inset 0 0 0 1px #e6ebef; }
.dark .ds-sp__pick { box-shadow: inset 0 0 0 1px rgb(255 255 255 / .1); }
.ds-sp__pick i { width: 1.1rem; height: 1.1rem; border-radius: 50%; box-shadow: inset 0 0 0 2px #b7c4cf; }
.ds-sp__pick.is-on { box-shadow: inset 0 0 0 2px #0e2433; background: #f3f6f8; }
.dark .ds-sp__pick.is-on { box-shadow: inset 0 0 0 2px #e6edf3; background: rgb(255 255 255 / .04); }
.ds-sp__pick.is-on i { box-shadow: inset 0 0 0 6px #0e2433; }
.ds-sp__pick span { display: flex; flex-direction: column; }
.ds-sp__pick small { color: #6b7b88; font-size: 0.76rem; }
.ds-sp__pick em { font-style: normal; font-size: 0.78rem; font-weight: 800; color: #3d4f5c; }
.ds-sp__none { margin: 0; padding: 0.8rem; border-radius: 0.7rem; background: #f6f8fa; color: #5b6b78; font-size: 0.88rem; }
.dark .ds-sp__none { background: rgb(255 255 255 / .04); }
.ds-sp__lbl { display: flex; flex-direction: column; gap: 0.25rem; font-size: 0.75rem; color: #6b7b88; }
.ds-sp__tr.is-isl { grid-template-columns: 1.6fr 1fr 1.6fr 1.2fr; }
.ds-sp__way { justify-self: start; padding: 0.35rem 0.8rem; border-radius: 999px; font-size: 0.8rem; font-weight: 800; box-shadow: inset 0 0 0 1px #dfe5ea; color: #33424e; }
.ds-sp__way.is-sea { background: #0e2433; color: #fff; box-shadow: none; }
.dark .ds-sp__way.is-sea { background: #e6edf3; color: #0e2433; }
.ds-pt__q { font-size: 1.25rem; }
.ds-pt__count { display: grid; grid-template-columns: 3.5rem 1fr 3.5rem; gap: 0.8rem; align-items: center; padding: 1rem; border-radius: 1.3rem; background: rgb(255 255 255 / .05); }
.ds-pt__count button { height: 3.5rem; border-radius: 1rem; background: rgb(255 255 255 / .08); color: var(--sa-text); font-size: 1.6rem; }
.ds-pt__count input { width: 100%; text-align: center; border: 0; background: transparent; color: var(--sa-text); font-size: 3.2rem; font-weight: 800; font-variant-numeric: tabular-nums; outline: none; }
.ds-pt__hint { margin: 0; text-align: center; color: var(--sa-muted); font-size: 0.82rem; }

/* Sea shipment: one container, more hubs */
.ds-sp__stop { display: flex; align-items: center; gap: 0.6rem; padding: 0.55rem 0.7rem; border-radius: 0.75rem; background: rgb(127 147 161 / .1); }
.ds-sp__stop > span { flex: 1; display: flex; flex-direction: column; }
.ds-sp__stop small { color: rgb(107 123 136); font-size: 0.78rem; }
.ds-sp__stopn { width: 1.75rem; height: 1.75rem; flex: none; border-radius: 999px; background: #0e2433; color: #fff; display: flex; align-items: center; justify-content: center; font-size: 0.85rem; }

/* Driver app · trip steps */
.ds-ts { display: flex; flex-direction: column; gap: 0.35rem; padding: 1rem 1.1rem; border-radius: 1.2rem; background: #1d3a52; color: #fff; margin-bottom: 0.75rem; }
.ds-ts small { opacity: .8; font-weight: 700; }
.ds-ts strong { font-size: 1.35rem; line-height: 1.2; }
.ds-ts span { font-size: 0.9rem; opacity: .92; }
.ds-ts .ds-sa__primary { margin-top: 0.5rem; }
.ds-ts--loading, .ds-ts--back { background: #8a5a00; }
.ds-ts--ready { background: #5b2f99; }
.ds-ts--closed { background: #0e2433; }
.ds-ts--next { background: #eef6ff; color: #1d5f99; }

/* Today's crew board (matches mockup boards 29 and 32) */
.ds-cb { display: flex; flex-direction: column; gap: 1.25rem; }
.ds-cb__groups { display: flex; flex-wrap: wrap; gap: 0.75rem; align-items: flex-start; }
.ds-cb__group { min-width: 18rem; flex: 0 1 auto; border-radius: 14px; background: #fff4d6; color: #6b4e00; }
.ds-cb__group.is-bad { background: #fde8e8; color: #8a1f1f; }
.ds-cb__group summary { display: flex; align-items: center; gap: 0.6rem; padding: 0.7rem 0.9rem; cursor: pointer; list-style: none; font-size: 0.9rem; }
.ds-cb__group summary::-webkit-details-marker { display: none; }
.ds-cb__gicon { font-size: 1rem; }
.ds-cb__gshow { margin-left: auto; font-size: 0.78rem; font-weight: 700; opacity: .75; }
.ds-cb__group[open] .ds-cb__gshow { visibility: hidden; }
.ds-cb__group ul { list-style: none; margin: 0; padding: 0 0.9rem 0.8rem; display: flex; flex-direction: column; gap: 0.35rem; max-height: 16rem; overflow: auto; }
.ds-cb__group li { display: flex; justify-content: space-between; align-items: center; gap: 0.75rem; padding: 0.45rem 0.6rem; border-radius: 10px; background: rgb(255 255 255 / .7); font-size: 0.85rem; }
.ds-cb__group li a, .ds-cb__group li button { flex: none; font-weight: 800; font-size: 0.8rem; color: #0e2433; }
.ds-cb__grid { display: grid; grid-template-columns: repeat(auto-fill, minmax(20rem, 1fr)); gap: 1.25rem; align-items: start; }
.ds-cb__card { display: flex; flex-direction: column; gap: 0.5rem; padding: 18px; border-radius: 20px; background: #fff; box-shadow: 0 1px 0 #e3e8ec, 0 12px 32px -18px rgb(14 36 51 / .25); color: #0e2433; }
.ds-cb__card header { display: flex; justify-content: space-between; align-items: center; gap: 0.5rem; font-size: 17px; }
.ds-cb__label, .ds-cb__muted, .ds-cb__note { color: #6b7b88; font-size: 0.8rem; margin: 0; }
.ds-cb__pill { font-size: 11px; font-weight: 800; padding: 3px 9px; border-radius: 999px; background: #e6f4ff; color: #1d5f99; white-space: nowrap; }
.ds-cb__pill.is-free, .ds-cb__pill.is-waiting, .ds-cb__pill.is-closed { background: #eef1f4; color: #33424e; }
.ds-cb__pill.is-loading, .ds-cb__pill.is-back { background: #fff0d1; color: #8a5a00; }
.ds-cb__pill.is-ready { background: #efe6fb; color: #5b2f99; }
.ds-cb__pill.is-road { background: #e6f6ef; color: #17895e; }
.ds-cb__count { font-size: 11px; font-weight: 800; padding: 3px 9px; border-radius: 999px; background: #eef1f4; color: #33424e; }
.ds-cb__person { display: flex; justify-content: space-between; align-items: center; gap: 0.5rem; padding: 8px 12px; border-radius: 12px; background: #f6f8fa; }
.ds-cb__person > span { display: flex; flex-direction: column; min-width: 0; }
.ds-cb__person b { font-size: 14px; }
.ds-cb__person small { color: #6b7b88; font-size: 12px; }
.ds-cb__person > button { color: #6b7b88; padding: 0 0.25rem; }
.ds-cb__person.is-inactive { background: #fff8ea; box-shadow: inset 0 0 0 1px #f39a1e; }
.ds-cb__none { color: #8a1f1f; font-size: 0.85rem; margin: 0; }
.ds-cb__add, .ds-cb__put { border: 0; border-radius: 10px; box-shadow: inset 0 0 0 1px #c3ccd4; background: transparent; color: #6b7b88; font-size: 13px; padding: 8px 12px; }
.ds-cb__put { padding: 6px 10px; flex: none; }
.ds-cb__same { align-self: flex-start; font-size: 13px; font-weight: 700; padding: 6px 12px; border-radius: 10px; background: #eef1f4; color: #33424e; }
.ds-cb__next { padding: 8px 12px; border-radius: 12px; background: #eef6ff; color: #1d5f99; font-size: 13px; box-shadow: inset 0 0 0 1px #9cc7f0; }
.dark .ds-cb__card { background: rgb(255 255 255 / .05); box-shadow: inset 0 0 0 1px rgb(255 255 255 / .08); color: inherit; }
.dark .ds-cb__person { background: rgb(255 255 255 / .06); }
.dark .ds-cb__person.is-inactive { background: rgb(243 154 30 / .12); }
.dark .ds-cb__group li { background: rgb(255 255 255 / .5); }

/* Trip page */
.ds-tp { display: flex; flex-direction: column; gap: 1rem; max-width: 60rem; }
.ds-tp__steps { display: flex; gap: 0.4rem; flex-wrap: wrap; }
.ds-tp__step { display: flex; flex-direction: column; min-width: 8.5rem; padding: 0.45rem 0.8rem; border-radius: 0.75rem; box-shadow: inset 0 0 0 1px rgb(127 147 161 / .35); }
.ds-tp__step small { font-size: 0.75rem; opacity: .75; }
.ds-tp__step.is-now { background: #0e2433; color: #fff; box-shadow: none; }
.ds-tp__step.is-done { background: #e6f6ef; color: #17895e; box-shadow: none; }
.ds-tp__card { display: flex; flex-direction: column; gap: 0.7rem; }
.ds-tp__head { display: flex; justify-content: space-between; align-items: center; gap: 0.75rem; font-size: 1.3rem; }
.ds-tp__tiles { display: grid; grid-template-columns: repeat(auto-fit, minmax(11rem, 1fr)); gap: 0.6rem; }
.ds-tp__tiles > span { display: flex; flex-direction: column; padding: 0.6rem 0.75rem; border-radius: 0.75rem; background: rgb(127 147 161 / .1); }
.ds-tp__tiles small, .ds-tp__crewhead small, .ds-tp__person small, .ds-tp__next small { color: rgb(107 123 136); font-size: 0.78rem; }
.ds-tp__crewhead { display: flex; justify-content: space-between; align-items: baseline; gap: 0.5rem; flex-wrap: wrap; margin-top: 0.25rem; }
.ds-tp__person { display: flex; align-items: center; gap: 0.75rem; padding: 0.55rem 0.75rem; border-radius: 0.75rem; box-shadow: inset 0 0 0 1px rgb(127 147 161 / .3); }
.ds-tp__person.is-swap { box-shadow: inset 0 0 0 1px #f39a1e; background: #fff8ea; }
.ds-tp__person > span { display: flex; flex-direction: column; }
.ds-tp__person i { width: 2.25rem; height: 2.25rem; flex: none; border-radius: 999px; background: #0e2433; color: #fff; display: flex; align-items: center; justify-content: center; font-style: normal; font-weight: 800; font-size: 0.85rem; }
.ds-tp__warn { margin: 0; padding: 0.6rem 0.8rem; border-radius: 0.75rem; background: #fff4d6; color: #6b4e00; font-size: 0.875rem; }
.ds-tp__warn.is-ok { background: #e6f6ef; color: #17895e; }
.ds-tp__next { display: flex; justify-content: space-between; align-items: center; gap: 0.75rem; padding: 0.7rem 0.9rem; border-radius: 0.75rem; background: #eef6ff; box-shadow: inset 0 0 0 1px #9cc7f0; }
.ds-tp__next > span { display: flex; flex-direction: column; }
@media (max-width: 640px) { .ds-tp__tiles { grid-template-columns: 1fr; } }

/* Trucks (board 34) and rental trucks (board 33) */
.ds-fl { display: flex; flex-direction: column; gap: 1.1rem; }
.ds-fl__top { display: flex; justify-content: space-between; align-items: center; gap: 1rem; flex-wrap: wrap; }
.ds-fl__summary { color: #6b7b88; }
.ds-fl__tools { display: flex; gap: 0.6rem; align-items: center; }
.ds-fl__search { width: 17.5rem; height: 42px; border: 0; border-radius: 12px; background: #fff; box-shadow: inset 0 0 0 1px #dfe5ea; padding: 0 14px; font-size: 14px; }
.ds-fl__add { height: 42px; padding: 0 18px; border-radius: 12px; background: #0e2433; color: #fff; font-weight: 800; display: inline-flex; align-items: center; }
.ds-fl__chips { display: flex; gap: 0.5rem; flex-wrap: wrap; }
.ds-fl__chip { height: 34px; padding: 0 14px; border-radius: 999px; font-weight: 700; font-size: 13px; background: #fff; color: #33424e; box-shadow: inset 0 0 0 1px #dfe5ea; }
.ds-fl__chip span { opacity: .6; margin-left: 4px; }
.ds-fl__chip.is-on { background: #0e2433; color: #fff; box-shadow: none; }
.ds-fl__grid { display: grid; grid-template-columns: repeat(auto-fill, minmax(19rem, 1fr)); gap: 1.1rem; }
.ds-fl__card { gap: 0.75rem; transition: transform .15s ease, box-shadow .15s ease; }
.ds-fl__card:hover { transform: translateY(-2px); box-shadow: 0 1px 0 #e3e8ec, 0 18px 36px -18px rgb(14 36 51 / .35); }
.ds-fl__card.is-dim { opacity: .72; }
.ds-fl__head { display: flex; justify-content: space-between; align-items: flex-start; gap: 0.5rem; }
.ds-fl__head > span:first-child { display: flex; flex-direction: column; }
.ds-fl__head small, .ds-tk__id small { color: #6b7b88; font-size: 12px; }
.ds-fl__plate { font-size: 22px; letter-spacing: .02em; }
.ds-fl__plate.is-big { font-size: 30px; }
.ds-fl__tags { display: flex; flex-direction: column; align-items: flex-end; gap: 6px; }
.ds-cb__pill.is-own { background: #e6f6ef; color: #17895e; }
.ds-cb__pill.is-rent, .ds-cb__pill.is-warn { background: #fff0d1; color: #8a5a00; }
.ds-cb__pill.is-info { background: #e6f4ff; color: #1d5f99; }
.ds-cb__pill.is-bad { background: #fde8e8; color: #8a1f1f; }
.ds-cb__pill.is-muted { background: #eef1f4; color: #6b7b88; }
.ds-fl__mid { display: flex; justify-content: space-between; align-items: flex-end; }
.ds-fl__truck { position: relative; width: 120px; height: 56px; flex: none; }
.ds-fl__truck i { position: absolute; display: block; }
.ds-fl__truck .b { left: 2px; top: 8px; width: 74px; height: 34px; border-radius: 5px; background: var(--tc); }
.ds-fl__truck .c { left: 78px; top: 18px; width: 34px; height: 24px; border-radius: 4px 12px 2px 2px; background: #0e2433; }
.ds-fl__truck .w { left: 84px; top: 22px; width: 13px; height: 9px; border-radius: 2px; background: #9cc7f0; }
.ds-fl__truck .r1, .ds-fl__truck .r2 { top: 39px; width: 14px; height: 14px; border-radius: 50%; background: #0e2433; box-shadow: inset 0 0 0 4px #0e2433, inset 0 0 0 7px #c3ccd4; }
.ds-fl__truck .r1 { left: 15px; } .ds-fl__truck .r2 { left: 87px; }
.ds-fl__truck.is-big { transform: scale(1.4); transform-origin: left center; margin-right: 50px; }
.ds-fl__crew { display: flex; align-items: center; }
.ds-fl__crew span { width: 30px; height: 30px; border-radius: 50%; background: #0e2433; color: #fff; display: flex; align-items: center; justify-content: center; font-size: 11px; font-weight: 800; box-shadow: 0 0 0 2px #fff; }
.ds-fl__crew span + span { margin-left: -4px; }
.ds-fl__load { display: flex; justify-content: space-between; font-size: 12px; color: #6b7b88; }
.ds-fl__bar { height: 8px; border-radius: 999px; background: #eef1f4; overflow: hidden; }
.ds-fl__bar i { display: block; height: 100%; border-radius: 999px; background: #34c38f; }
.ds-fl__bar i.is-full { background: #f6be00; }
.ds-fl__note { font-size: 12px; padding: 6px 10px; border-radius: 10px; background: #f6f8fa; color: #33424e; }
.ds-fl__note.is-warn { background: #fff4d6; color: #6b4e00; }
.ds-fl__note.is-bad { background: #fde8e8; color: #8a1f1f; }
.ds-fl__note.is-muted { color: #6b7b88; }
.ds-fl__seg { display: inline-flex; gap: 6px; padding: 4px; border-radius: 12px; background: #e8ecef; align-self: flex-start; }
.ds-fl__seg button { height: 34px; padding: 0 14px; border-radius: 9px; font-weight: 800; color: #6b7b88; }
.ds-fl__seg button.is-on { background: #fff; color: #0e2433; box-shadow: 0 1px 2px rgb(0 0 0 / .08); }
.ds-tk__back { align-self: flex-start; color: #6b7b88; font-size: 14px; }
.ds-tk__head { flex-direction: row; align-items: center; gap: 1.5rem; padding: 22px 24px; }
.ds-tk__id { flex: 1; display: flex; flex-direction: column; gap: 6px; }
.ds-tk__line { display: flex; align-items: center; gap: 10px; flex-wrap: wrap; }
.ds-tk__btn { height: 40px; padding: 0 16px; border-radius: 10px; box-shadow: inset 0 0 0 1px #c3ccd4; display: inline-flex; align-items: center; font-weight: 700; flex: none; }
.ds-tk__tiles { display: grid; grid-template-columns: repeat(4, 1fr); gap: 14px; }
.ds-tk__tiles .ds-cb__card { gap: 4px; padding: 16px 18px; }
.ds-tk__big { font-size: 20px; }
.ds-tk__two { display: grid; grid-template-columns: 1fr 1fr; gap: 18px; align-items: start; }
.ds-tk__narrow { max-width: 45rem; }
.ds-tk__details { display: grid; grid-template-columns: repeat(3, 1fr); gap: 16px; max-width: 70rem; }
.ds-tk__field { display: flex; flex-direction: column; gap: 4px; }
.ds-tk__field small { color: #6b7b88; font-size: 12px; }
.ds-tk__row { grid-column: 1 / -1; display: flex; justify-content: space-between; align-items: center; gap: 1rem; padding: 12px 14px; border-radius: 12px; background: #f6f8fa; }
.ds-tk__row > span { display: flex; flex-direction: column; }
.ds-tk__row small { color: #6b7b88; font-size: 12px; }
.ds-tk__switch { width: 46px; height: 26px; border-radius: 999px; background: #c3ccd4; position: relative; flex: none; }
.ds-tk__switch i { position: absolute; top: 3px; left: 3px; width: 20px; height: 20px; border-radius: 50%; background: #fff; transition: left .15s; }
.ds-tk__switch.is-on { background: #17895e; } .ds-tk__switch.is-on i { left: 23px; }
.ds-tk__table { padding: 8px 18px; gap: 0; max-width: 78rem; }
.ds-tk__tr { display: grid; grid-template-columns: 1fr 1.5fr 1.2fr .7fr 1.4fr; gap: 10px; padding: 11px 0; font-size: 14px; border-bottom: 1px solid #eef1f4; }
.ds-tk__table.is-rent .ds-tk__tr { grid-template-columns: .8fr 1.5fr 1.5fr 1fr .7fr .8fr; }
.ds-tk__tr.is-head { font-size: 12px; color: #6b7b88; font-weight: 700; border-bottom-color: #e3e8ec; }
.ds-tk__tr .is-ok { color: #17895e; font-weight: 700; }
.ds-tk__tr .is-bad { color: #8a1f1f; font-weight: 700; }
.ds-tk__month { display: inline-flex; align-items: center; gap: 0.5rem; font-weight: 700; color: #33424e; }
.ds-tk__month.is-big { font-size: 1.25rem; }
.ds-tk__month button { width: 28px; height: 28px; border-radius: 8px; background: #eef1f4; }
.ds-tk__cal { display: grid; grid-template-columns: repeat(7, 1fr); gap: 4px; text-align: center; }
.ds-tk__cal small { color: #6b7b88; font-size: 12px; }
.ds-tk__cal button { height: 34px; border-radius: 8px; background: #f6f8fa; font-size: 13px; font-weight: 700; color: #33424e; }
.ds-tk__cal button.is-today { background: #eef6ff; }
.ds-tk__cal button.is-on { background: #0e2433; color: #fff; }
.ds-tk__ai { max-width: 78rem; padding: 14px 16px; font-size: 14px; }
.ds-tk__addco { display: flex; gap: 0.5rem; flex-wrap: wrap; }
.ds-tk__addco input { height: 40px; border: 0; border-radius: 10px; box-shadow: inset 0 0 0 1px #c3ccd4; padding: 0 12px; font-size: 14px; flex: 1; min-width: 9rem; }
@media (max-width: 900px) { .ds-tk__tiles, .ds-tk__two, .ds-tk__details { grid-template-columns: 1fr; } }
.dark .ds-fl__search, .dark .ds-fl__chip { background: rgb(255 255 255 / .05); color: inherit; }

/* ───── Part 19b · Edit / Add truck (board 35) ───── */
.ds-te { display: flex; flex-direction: column; gap: 16px; color: #0e2433; }
.ds-te [x-cloak] { display: none; }
.ds-te__top { display: flex; justify-content: space-between; align-items: flex-end; gap: 1rem; flex-wrap: wrap; }
.ds-te__title { display: flex; flex-direction: column; gap: 4px; }
.ds-te__title small { color: #6b7b88; font-size: 13px; }
.ds-te__title h1 { margin: 0; font-size: 28px; font-weight: 900; letter-spacing: -0.02em; }
.ds-te__actions { display: flex; align-items: center; gap: 10px; }
.ds-te__dirty { color: #8a5a00; font-size: 13px; }
.ds-te__btn { height: 40px; padding: 0 16px; border-radius: 10px; font-weight: 800; background: #fff; box-shadow: inset 0 0 0 1px #dfe5ea; color: #33424e; display: inline-flex; align-items: center; flex: none; }
.ds-te__btn.is-main { background: #0e2433; color: #fff; box-shadow: none; }
.ds-te__btn:disabled { opacity: .6; }
.ds-te__errors { padding: 10px 14px; border-radius: 12px; background: #fde8e8; color: #8a1f1f; font-size: 14px; }
.ds-te__grid { display: grid; grid-template-columns: 340px 1fr; gap: 20px; align-items: start; }
.ds-te__side, .ds-te__form { display: flex; flex-direction: column; gap: 16px; min-width: 0; }
.ds-te__card { gap: 14px; padding: 20px; }
.ds-te__muted { color: #6b7b88; font-size: 12px; }
.ds-te__stage { height: 120px; border-radius: 16px; background: linear-gradient(180deg, #eef3f7, #f8fafb); display: flex; align-items: center; justify-content: center; }
.ds-te__truck { position: relative; width: calc(var(--bw) + 50px); height: 70px; display: block; transition: width .2s; }
.ds-te__truck i { position: absolute; display: block; transition: left .2s, width .2s, background .2s; }
.ds-te__truck .b { left: 0; top: 6px; width: var(--bw); height: 44px; border-radius: 7px; background: var(--tc); }
.ds-te__truck .c { left: calc(var(--bw) + 4px); top: 18px; width: 44px; height: 32px; border-radius: 5px 16px 3px 3px; background: #0e2433; }
.ds-te__truck .w { left: calc(var(--bw) + 12px); top: 24px; width: 16px; height: 11px; border-radius: 3px; background: #9cc7f0; }
.ds-te__truck .r1, .ds-te__truck .r2 { top: 44px; width: 20px; height: 20px; border-radius: 50%; background: #0e2433; box-shadow: inset 0 0 0 6px #0e2433, inset 0 0 0 10px #c3ccd4; }
.ds-te__truck .r1 { left: 14px; } .ds-te__truck .r2 { left: calc(var(--bw) + 16px); }
.ds-te__id { display: flex; justify-content: space-between; align-items: flex-start; gap: .5rem; }
.ds-te__id > span:first-child { display: flex; flex-direction: column; gap: 2px; min-width: 0; }
.ds-te__plate { font-size: 26px; letter-spacing: .02em; overflow-wrap: anywhere; }
.ds-te__plate.is-empty, .ds-te .is-empty { color: #9aa7b2; }
.ds-te__facts { display: flex; flex-direction: column; gap: 8px; }
.ds-te__facts > span { display: flex; justify-content: space-between; gap: .5rem; padding: 9px 12px; border-radius: 12px; background: #f6f8fa; color: #33424e; font-size: 13px; }
.ds-te__facts > span.is-rent { background: #fff8ea; color: #6b4e00; }
.ds-te__facts > span.is-warn { background: #fff4d6; color: #6b4e00; }
.ds-te__facts > span.is-bad { background: #fde8e8; color: #8a1f1f; }
.ds-te__facts > span.is-muted { color: #9aa7b2; }
.ds-te__drop { min-height: 130px; border-radius: 14px; border: 2px dashed #c9d3db; display: flex; flex-direction: column; align-items: center; justify-content: center; gap: 4px; color: #6b7b88; font-size: 13px; cursor: pointer; overflow: hidden; text-align: center; padding: 8px; }
.ds-te__drop:hover { border-color: #0e2433; }
.ds-te__drop b { color: #0e2433; }
.ds-te__drop img { width: 100%; max-height: 180px; object-fit: cover; border-radius: 10px; }
.ds-te__drop-icon { font-size: 26px; }
.ds-te__photo-tools { display: flex; gap: 14px; }
.ds-te__link { border: 0; background: transparent; padding: 0; text-align: left; font-size: 13px; font-weight: 700; color: #1d5f99; cursor: pointer; }
.ds-te__link.is-bad { color: #8a1f1f; }
.ds-te__active { flex-direction: row; align-items: center; justify-content: space-between; gap: 12px; padding: 16px 18px; }
.ds-te__active > span { display: flex; flex-direction: column; gap: 2px; }
.ds-te__switch { flex: none; width: 50px; height: 28px; border-radius: 999px; background: #c3ccd4; position: relative; }
.ds-te__switch i { position: absolute; top: 4px; left: 4px; width: 20px; height: 20px; border-radius: 50%; background: #fff; transition: left .15s; }
.ds-te__switch.is-on { background: #17895e; }
.ds-te__switch.is-on i { left: 26px; }
.ds-te__sec { gap: 14px; padding: 20px 22px; }
.ds-te__head { display: flex; flex-direction: column; gap: 2px; }
.ds-te__head b { font-size: 17px; }
.ds-te__head small { color: #6b7b88; font-size: 12px; }
.ds-te__cols3 { display: grid; grid-template-columns: repeat(3, 1fr); gap: 14px; }
.ds-te__cols2 { display: grid; grid-template-columns: 1fr 1fr; gap: 12px; }
.ds-te__cols12 { display: grid; grid-template-columns: 1fr 2fr; gap: 14px; }
.ds-te__cols-r { display: grid; grid-template-columns: 1.3fr 1fr; gap: 14px; }
.ds-te__field { display: flex; flex-direction: column; gap: 6px; font-size: 13px; font-weight: 700; color: #33424e; min-width: 0; }
.ds-te__input { height: 42px; width: 100%; border: 0; border-radius: 12px; background: #f6f8fa; box-shadow: inset 0 0 0 1px #e1e7ec; padding: 0 14px; font-size: 15px; font-weight: 400; color: #0e2433; }
.ds-te__input:focus { outline: none; background: #fff; box-shadow: inset 0 0 0 2px #0e2433; }
.ds-te__input::placeholder { color: #9aa7b2; }
.ds-te__input.is-fixed { display: flex; align-items: center; color: #33424e; }
.ds-te__text { height: auto; min-height: 76px; padding: 12px 14px; line-height: 1.5; resize: vertical; }
.ds-te__hint { font-size: 12px; font-weight: 400; color: #6b7b88; }
.ds-te__err { font-size: 12px; font-weight: 600; color: #b42318; }
.ds-te__kinds { display: grid; grid-template-columns: repeat(5, 1fr); gap: 10px; }
.ds-te__kind { display: flex; flex-direction: column; align-items: flex-start; gap: 4px; padding: 12px; border-radius: 14px; text-align: left; color: #0e2433; background: #f6f8fa; box-shadow: inset 0 0 0 1px #e1e7ec; }
.ds-te__kind:hover { box-shadow: inset 0 0 0 1px #9aa7b2; }
.ds-te__kind.is-on { background: #fffaeb; box-shadow: inset 0 0 0 2px #f6be00; }
.ds-te__kind b { font-size: 13px; }
.ds-te__kind small { color: #6b7b88; font-weight: 400; font-size: 12px; }
.ds-te__mini { display: flex; align-items: flex-end; gap: 2px; height: 22px; }
.ds-te__mini i { display: block; height: 16px; border-radius: 3px; }
.ds-te__mini i + i { width: 10px; height: 11px; border-radius: 2px 5px 1px 1px; background: #0e2433; }
.ds-te__owners { display: grid; grid-template-columns: 1fr 1fr; gap: 12px; }
.ds-te__owner { display: flex; align-items: center; gap: 12px; padding: 14px 16px; border-radius: 14px; text-align: left; color: #0e2433; background: #f6f8fa; box-shadow: inset 0 0 0 1px #e1e7ec; }
.ds-te__owner.is-on { background: #fff; box-shadow: inset 0 0 0 2px #0e2433; }
.ds-te__owner > span:nth-child(2) { display: flex; flex-direction: column; gap: 2px; }
.ds-te__owner b { font-size: 15px; }
.ds-te__owner small { color: #6b7b88; font-size: 12px; }
.ds-te__owner-icon { font-size: 22px; }
.ds-te__radio { margin-left: auto; flex: none; width: 20px; height: 20px; border-radius: 50%; box-shadow: inset 0 0 0 2px #c3ccd4; }
.ds-te__owner.is-on .ds-te__radio { box-shadow: inset 0 0 0 6px #0e2433; }
.ds-te__row { display: flex; gap: 8px; align-items: center; }
.ds-te__row.hidden { display: none; }
.ds-te__charge { display: flex; align-items: center; gap: 12px; flex-wrap: wrap; }
.ds-te__money { height: 42px; width: 200px; border-radius: 12px; background: #fff; box-shadow: inset 0 0 0 2px #0e2433; display: flex; align-items: center; gap: 8px; padding: 0 14px; }
.ds-te__money > span { color: #6b7b88; }
.ds-te__money input { flex: 1; min-width: 0; border: 0; padding: 0; background: transparent; font-size: 15px; font-weight: 800; color: #0e2433; }
.ds-te__money input:focus { outline: none; box-shadow: none; }
.ds-te__money small { color: #6b7b88; font-weight: 400; font-size: 12px; white-space: nowrap; }
.ds-te__booked { display: flex; justify-content: space-between; align-items: center; gap: 1rem; flex-wrap: wrap; padding: 10px 14px; border-radius: 12px; background: #eef6ff; color: #1d5f99; font-size: 13px; }
.ds-te__pair { display: grid; grid-template-columns: 1fr 1fr; gap: 16px; align-items: stretch; }
.ds-te__note { padding: 9px 12px; border-radius: 12px; font-size: 13px; background: #f6f8fa; color: #6b7b88; }
.ds-te__note.is-ok { background: #e6f6ef; color: #17895e; }
.ds-te__note.is-warn { background: #fff4d6; color: #6b4e00; }
.ds-te__note.is-bad { background: #fde8e8; color: #8a1f1f; }
.ds-te__stepper { display: flex; align-items: center; gap: 12px; }
.ds-te__stepper button { width: 42px; height: 42px; flex: none; border-radius: 12px; background: #e8ecef; font-size: 20px; font-weight: 800; color: #0e2433; }
.ds-te__stepper button:hover { background: #dfe5ea; }
.ds-te__stepper > span { display: flex; flex-direction: column; align-items: center; min-width: 90px; }
.ds-te__stepper > span b { font-size: 30px; }
.ds-te__stepper > span small { color: #6b7b88; font-size: 12px; }
.ds-te__stepper .ds-te__hint { flex: 1; }
.ds-te__size { display: flex; align-items: center; gap: 8px; font-size: 13px; color: #6b7b88; }
.ds-te__size .ds-te__input { width: 76px; padding: 0 10px; }
.ds-te__size .ds-te__input.is-pct { width: 64px; }
.ds-te button:focus-visible, .ds-te a:focus-visible, .ds-te__drop:focus-within { outline: 3px solid #f6be00; outline-offset: 2px; }
@media (max-width: 1100px) {
  .ds-te__grid, .ds-te__pair { grid-template-columns: 1fr; }
  .ds-te__kinds { grid-template-columns: repeat(3, 1fr); }
}
@media (max-width: 640px) {
  .ds-te__cols3, .ds-te__cols12, .ds-te__cols-r, .ds-te__owners, .ds-te__cols2 { grid-template-columns: 1fr; }
  .ds-te__kinds { grid-template-columns: repeat(2, 1fr); }
}

/* ───── Part 19c · Duplicate trucks (board 36) ───── */
.ds-fl__dupes { display: flex; flex-direction: column; gap: 12px; padding: 18px 20px; box-shadow: inset 0 0 0 2px #f6be00, 0 12px 32px -18px rgb(14 36 51 / .25); }
.ds-fl__dupes-head { display: flex; justify-content: space-between; align-items: center; gap: 1rem; flex-wrap: wrap; }
.ds-fl__dupes-head > span { display: flex; flex-direction: column; gap: 2px; }
.ds-fl__dupes-head b { font-size: 17px; }
.ds-fl__dupes-head small { color: #6b7b88; font-size: 12px; }
.ds-fl__dupe { display: flex; align-items: center; gap: 14px; padding: 12px 14px; border-radius: 14px; background: #fffaeb; flex-wrap: wrap; }
.ds-fl__dupe > b { font-size: 18px; min-width: 110px; }
.ds-fl__dupe-copies { flex: 1; display: flex; gap: 8px; flex-wrap: wrap; }
.ds-fl__dupe-copies span { padding: 6px 10px; border-radius: 10px; background: #fff; box-shadow: inset 0 0 0 1px #f3d58a; font-size: 13px; }
.ds-fl__card.is-dupe { box-shadow: inset 0 0 0 2px #f6be00, 0 12px 32px -18px rgb(14 36 51 / .25); }
.ds-dp__grid { display: grid; grid-template-columns: repeat(auto-fit, minmax(26rem, 1fr)); gap: 20px; }
.ds-dp__copy { display: flex; flex-direction: column; gap: 16px; padding: 22px; border-radius: 20px; background: #fff; color: #0e2433; text-align: left; box-shadow: inset 0 0 0 1px #e1e7ec, 0 12px 32px -18px rgb(14 36 51 / .25); }
.ds-dp__copy.is-on { box-shadow: inset 0 0 0 3px #0e2433, 0 12px 32px -18px rgb(14 36 51 / .25); }
.ds-dp__copy.is-on .ds-te__radio { box-shadow: inset 0 0 0 7px #0e2433; }
.ds-dp__copy .ds-te__radio { width: 24px; height: 24px; }
.ds-dp__top { display: flex; align-items: center; gap: 16px; }
.ds-dp__id { flex: 1; display: flex; flex-direction: column; gap: 4px; min-width: 0; }
.ds-dp__id small { color: #6b7b88; font-size: 12px; }
.ds-dp__plate { font-size: 26px; letter-spacing: .02em; }
.ds-dp__stats { display: grid; grid-template-columns: repeat(3, 1fr); gap: 10px; }
.ds-dp__stats > span { padding: 10px 12px; border-radius: 12px; background: #f6f8fa; display: flex; flex-direction: column; min-width: 0; }
.ds-dp__stats small { color: #6b7b88; font-size: 12px; }
.ds-dp__stats b { font-size: 18px; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.ds-dp__foot { color: #6b7b88; font-size: 12px; }
.ds-dp__foot.is-ok { color: #17895e; }
.ds-dp__what { flex-direction: row; align-items: center; gap: 20px; padding: 18px 20px; flex-wrap: wrap; }
.ds-dp__what-text { flex: 1; display: flex; flex-direction: column; gap: 6px; min-width: 18rem; font-size: 14px; color: #33424e; }
.ds-dp__what-text > b { font-size: 16px; color: #0e2433; }
.ds-dp__what-text small { color: #6b7b88; font-size: 13px; }
.ds-dp__btns { display: flex; gap: 10px; flex-wrap: wrap; justify-content: center; }
.ds-dp__go { height: 48px; padding: 0 22px; font-size: 15px; }
.ds-dp__done { align-items: center; gap: 12px; max-width: 760px; align-self: center; margin-top: 40px; padding: 28px; text-align: center; color: #33424e; }
.ds-dp__tick { width: 64px; height: 64px; border-radius: 50%; background: #e6f6ef; color: #17895e; font-size: 30px; display: flex; align-items: center; justify-content: center; }
.ds-dp__done-title { font-size: 24px; color: #0e2433; }
.ds-dp__soft { padding: 10px 14px; border-radius: 12px; background: #f6f8fa; color: #6b7b88; font-size: 13px; }
.ds-te__exists { display: flex; align-items: center; gap: 14px; padding: 14px 16px; border-radius: 14px; background: #fff4d6; color: #6b4e00; flex-wrap: wrap; }
.ds-te__exists.is-info { background: #eef6ff; color: #1d5f99; }
.ds-te__exists > span:nth-child(2) { flex: 1; display: flex; flex-direction: column; gap: 2px; min-width: 14rem; }
.ds-te__exists small { font-size: 12px; }
.ds-te__exists-icon { font-size: 22px; }
.ds-te__input.is-clash { box-shadow: inset 0 0 0 2px #f39a1e; }
.ds-te__input.is-free { box-shadow: inset 0 0 0 2px #17895e; }
.ds-te__okline { padding: 10px 14px; border-radius: 12px; background: #e6f6ef; color: #17895e; font-size: 13px; }

/* ───── Part 20a · Missing barangay (boards 37, 38) ───── */
.ds-ad { gap: 18px; }
.ds-ad__top { display: flex; justify-content: space-between; align-items: flex-end; gap: 1rem; flex-wrap: wrap; }
.ds-ad__pick { width: auto; min-width: 14rem; background: #fff; }
.ds-ad__tile { gap: 4px; padding: 16px 18px; }
.ds-ad__tile.is-ring { box-shadow: inset 0 0 0 2px #f6be00, 0 12px 32px -18px rgb(14 36 51 / .25); }
.ds-ad__big { font-size: 26px; }
.ds-ad__pending { display: flex; justify-content: space-between; align-items: center; gap: 1rem; padding: 10px 14px; border-radius: 14px; background: #eef6ff; color: #1d5f99; font-size: 13px; flex-wrap: wrap; }
.ds-ad__table { padding: 6px 18px; gap: 0; }
.ds-ad__row { display: grid; grid-template-columns: 1.1fr 2.2fr 1.5fr 1.3fr 1.2fr; gap: 12px; padding: 12px 0; border-bottom: 1px solid #eef1f4; align-items: center; font-size: 14px; }
.ds-ad__row.is-head { padding: 10px 0; font-size: 12px; color: #6b7b88; font-weight: 700; border-bottom-color: #e3e8ec; }
.ds-ad__who { display: flex; flex-direction: column; min-width: 0; }
.ds-ad__who small, .ds-ad__as small, .ds-ad__how small { color: #6b7b88; font-size: 12px; }
.ds-ad__who b.is-empty { color: #9aa7b2; }
.ds-ad__as { color: #33424e; display: flex; flex-direction: column; min-width: 0; overflow-wrap: anywhere; }
.ds-ad__how { display: flex; flex-direction: column; gap: 4px; align-items: flex-start; }
.ds-ad__act { display: flex; gap: 6px; justify-content: flex-end; flex-wrap: wrap; }
.ds-ad__sm { height: 34px; }
.ds-ad__done { color: #17895e; font-weight: 700; font-size: 12px; text-align: right; }
.ds-ad__done.is-muted { color: #6b7b88; font-weight: 400; }
.ds-ad__empty { padding: 18px 0; }
.ds-ad__moreb { padding: 12px 0; }
.ds-cb__pill.is-warn { background: #fff4d6; color: #8a5a00; }
.ds-ad__one { display: grid; grid-template-columns: 1.15fr 1fr; gap: 20px; align-items: start; }
.ds-ad__col { display: flex; flex-direction: column; gap: 16px; min-width: 0; }
.ds-ad__card { gap: 12px; padding: 20px 22px; }
.ds-ad__h { font-size: 16px; }
.ds-ad__addr { padding: 14px 16px; border-radius: 14px; background: #f6f8fa; font-size: 17px; line-height: 1.7; }
.ds-ad__mark { background: #e6f6ef; border-radius: 4px; padding: 0 4px; color: inherit; }
.ds-ad__mark.is-subdivision { background: #fff0d1; }
.ds-ad__mark.is-landmark { background: #e6f4ff; }
.ds-ad__opt { display: flex; align-items: center; gap: 12px; padding: 12px 14px; border-radius: 14px; color: #0e2433; background: #f6f8fa; box-shadow: inset 0 0 0 1px #e1e7ec; text-align: left; }
.ds-ad__opt > span:nth-child(2) { flex: 1; display: flex; flex-direction: column; }
.ds-ad__opt small { color: #6b7b88; font-size: 12px; }
.ds-ad__opt.is-on { background: #fff; box-shadow: inset 0 0 0 2px #0e2433; }
.ds-ad__opt.is-on .ds-te__radio { box-shadow: inset 0 0 0 6px #0e2433; }
.ds-ad__use { display: flex; gap: 12px; align-items: center; flex-wrap: wrap; margin-top: 4px; }
.ds-ad__go { height: 44px; }
.ds-ad__go:disabled { opacity: .5; }
.ds-ad__also { display: flex; gap: 8px; align-items: center; font-size: 13px; color: #33424e; }
.ds-ad__map { width: 100%; height: 380px; border: 0; border-radius: 14px; background: #e9efe6; }
.ds-ad__nomap { height: 380px; border-radius: 14px; background: linear-gradient(135deg, #e9efe6, #dfe9f0); display: flex; align-items: center; justify-content: center; text-align: center; padding: 20px; color: #33424e; }
.ds-ad__more { display: inline-block; margin-top: 4px; font-size: 12px; font-weight: 700; color: #1d5f99; }
.ds-ad__master { display: flex; align-items: center; gap: 12px; }
.ds-ad__model { font-size: 12px; padding: 5px 12px; }
.ds-ad__bigswitch { width: 54px; height: 30px; }
.ds-ad__bigswitch i { width: 22px; height: 22px; }
.ds-ad__bigswitch.is-on i { left: 28px; }
.ds-ad__set { display: grid; grid-template-columns: 1.4fr 1fr; gap: 20px; align-items: start; }
.ds-ad__set.is-off { opacity: .5; }
.ds-ad__optrow { display: flex; align-items: center; gap: 14px; padding: 13px 4px; border-top: 1px solid #eef1f4; color: #0e2433; text-align: left; }
.ds-ad__icon { font-size: 20px; width: 28px; flex: none; }
.ds-ad__optt { flex: 1; display: flex; flex-direction: column; gap: 2px; }
.ds-ad__optt > span { display: flex; gap: 8px; align-items: center; }
.ds-ad__optt small { color: #6b7b88; font-size: 12px; }
.ds-ad__smswitch { width: 44px; height: 24px; }
.ds-ad__smswitch i { top: 3px; left: 3px; width: 18px; height: 18px; }
.ds-ad__smswitch.is-on i { left: 23px; }
.ds-ad__level { display: flex; align-items: center; gap: 12px; padding: 14px 4px 4px; border-top: 1px solid #eef1f4; flex-wrap: wrap; }
.ds-ad__level > span:first-child { flex: 1; display: flex; flex-direction: column; gap: 2px; min-width: 14rem; }
.ds-ad__level small { color: #6b7b88; font-size: 12px; }
.ds-ad__step { display: flex; align-items: center; gap: 12px; padding: 10px 12px; border-radius: 12px; background: #f6f8fa; }
.ds-ad__step.is-ai { background: #fffaeb; }
.ds-ad__step > span:nth-child(2) { flex: 1; display: flex; flex-direction: column; }
.ds-ad__step small { color: #6b7b88; font-size: 12px; }
.ds-ad__step .ds-cb__pill { background: #fff; }
.ds-ad__num { width: 26px; height: 26px; border-radius: 50%; background: #0e2433; color: #fff; display: flex; align-items: center; justify-content: center; font-size: 12px; flex: none; }
.ds-ad__month { display: grid; grid-template-columns: 1fr 1fr; gap: 10px; }
.ds-ad__month > span { padding: 10px 12px; border-radius: 12px; background: #f6f8fa; display: flex; flex-direction: column; }
.ds-ad__month small { color: #6b7b88; font-size: 12px; }
.ds-ad__month b { font-size: 20px; }
.ds-ad__try { display: grid; grid-template-columns: 1fr 1.2fr; gap: 20px; align-items: start; }
.ds-ad__sample { display: flex; flex-direction: column; gap: 2px; padding: 12px 14px; border-radius: 14px; color: #0e2433; text-align: left; background: #f6f8fa; box-shadow: inset 0 0 0 1px #e1e7ec; }
.ds-ad__sample.is-on { background: #fff; box-shadow: inset 0 0 0 2px #0e2433; }
.ds-ad__sample small { color: #6b7b88; font-size: 12px; }
.ds-ad__rhead { display: flex; justify-content: space-between; align-items: center; gap: 1rem; }
.ds-ad__tag { font-size: 12px; padding: 5px 12px; }
.ds-ad__tag.is-used, .ds-ad__kv.is-used, .ds-ad__next.is-used { background: #e6f6ef; color: #17895e; }
.ds-ad__tag.is-check, .ds-ad__kv.is-check { background: #fff4d6; color: #8a5a00; }
.ds-ad__tag.is-none, .ds-ad__kv.is-none { background: #eef1f4; color: #6b7b88; }
.ds-ad__kv { display: flex; flex-direction: column; gap: 4px; }
.ds-ad__kv > span, .ds-ad__kv > b { padding: 12px 14px; border-radius: 12px; background: #f6f8fa; font-size: 15px; }
.ds-ad__kv.is-plain > span { background: transparent; padding: 0; font-size: 14px; color: #33424e; }
.ds-ad__kv small { color: #6b7b88; font-size: 12px; }
.ds-ad__two { display: grid; grid-template-columns: 1fr 1fr; gap: 10px; }
.ds-ad__two .ds-ad__kv { padding: 12px 14px; border-radius: 12px; background: #f6f8fa; }
.ds-ad__two .ds-ad__kv > b { padding: 0; background: transparent; font-size: 22px; color: #0e2433; }
.ds-ad__two .ds-ad__kv.is-used { background: #e6f6ef; } .ds-ad__two .ds-ad__kv.is-check { background: #fff4d6; } .ds-ad__two .ds-ad__kv.is-none { background: #eef1f4; }
.ds-ad__next { padding: 10px 14px; border-radius: 12px; font-size: 13px; background: #f6f8fa; color: #6b7b88; }
.ds-ad__next.is-check { background: #fff4d6; color: #6b4e00; }
.ds-ad__cmp { display: grid; grid-template-columns: 1.1fr 1.2fr 1.2fr; gap: 16px; padding: 13px 0; border-bottom: 1px solid #eef1f4; font-size: 14px; align-items: center; }
.ds-ad__cmp.is-head { padding: 12px 0; font-size: 12px; color: #6b7b88; font-weight: 700; border-bottom-color: #e3e8ec; }
.ds-ad__muted { color: #6b7b88; }
.ds-ad__tick { color: #17895e; font-weight: 800; margin-right: 8px; }
.ds-ad__info { padding: 12px 16px; border-radius: 14px; background: #eef6ff; color: #1d5f99; font-size: 14px; }
.ds-mp__brgy { font-style: normal; font-size: 11px; font-weight: 700; padding: 1px 6px; border-radius: 999px; background: #eef1f4; color: #6b7b88; }
.ds-mp__brgy.is-ai { background: #fff4d6; color: #8a5a00; }
.ds-mp__brgy.is-ok { background: #e6f6ef; color: #17895e; }
@media (max-width: 1100px) {
  .ds-ad__one, .ds-ad__set, .ds-ad__try { grid-template-columns: 1fr; }
  .ds-ad__row { grid-template-columns: 1fr 1fr; }
  .ds-ad__row.is-head { display: none; }
}

/* ───── Part 20b · Plan trips by city (board 30b) ───── */
.ds-pt { display: flex; flex-direction: column; gap: 18px; color: #0e2433; }
.ds-pt__top { display: flex; align-items: flex-end; justify-content: space-between; gap: 24px; flex-wrap: wrap; }
.ds-pt__title { display: flex; flex-direction: column; gap: 6px; flex: 1; min-width: 20rem; max-width: 64rem; }
.ds-pt__days { flex: none; }
.ds-pt__title small { color: #6b7b88; font-size: 15px; }
.ds-pt__h { display: flex; align-items: center; gap: 10px; }
.ds-pt__h h1 { margin: 0; font-size: 28px; font-weight: 900; letter-spacing: -0.02em; }
.ds-pt__logo { width: 34px; height: 34px; border-radius: 10px; background: #0e2433; color: #f6be00; display: flex; align-items: center; justify-content: center; font-weight: 900; }
.ds-pt__days { display: flex; gap: 8px; align-items: center; }
.ds-pt__date { width: auto; background: #fff; }
.ds-pt__ask { flex-direction: row; align-items: center; gap: 14px; padding: 14px 16px; flex-wrap: wrap; }
.ds-pt__spark { font-size: 20px; }
.ds-pt__asktext { flex: 1; display: flex; flex-direction: column; gap: 8px; min-width: 18rem; }
.ds-pt__asktext b { font-size: 14px; }
.ds-pt__chips { display: flex; gap: 8px; flex-wrap: wrap; }
.ds-pt__chip { height: 34px; padding: 0 14px; border-radius: 999px; font-weight: 700; font-size: 13px; background: #eef1f4; color: #33424e; }
.ds-pt__chip.is-on { background: #0e2433; color: #fff; }
.ds-pt__type { width: 360px; max-width: 100%; }
.ds-pt__type .ds-te__input { background: #fff; box-shadow: inset 0 0 0 1px #e3e8ec; font-size: 14px; }
.ds-pt__grid { display: grid; grid-template-columns: 330px 1fr 340px; gap: 20px; align-items: start; }
.ds-pt__left { gap: 10px; }
.ds-pt__lhead { display: flex; justify-content: space-between; align-items: baseline; gap: 8px; }
.ds-pt__lhead b { font-size: 17px; }
.ds-pt__lhead small, .ds-pt__muted { color: #6b7b88; font-size: 12px; }
.ds-pt__big { font-size: 18px !important; }
.ds-pt__prov { display: flex; flex-direction: column; gap: 6px; padding: 10px 12px; border-radius: 14px; background: #fff; box-shadow: inset 0 0 0 1px #eef1f4; }
.ds-pt__prov.is-planned { background: #f6f8fa; box-shadow: none; }
.ds-pt__provhead { display: flex; justify-content: space-between; align-items: baseline; color: #0e2433; text-align: left; }
.ds-pt__provhead b { font-size: 14px; }
.ds-pt__provhead span { font-size: 13px; color: #6b7b88; }
.ds-pt__bar { height: 6px; border-radius: 999px; background: #eef1f4; overflow: hidden; }
.ds-pt__bar i { display: block; height: 100%; border-radius: 999px; background: #1d9e75; }
.ds-pt__bar i.is-mid { background: #ef9f27; } .ds-pt__bar i.is-old { background: #e24b4a; }
.ds-pt__provfoot { display: flex; justify-content: space-between; font-size: 12px; color: #6b7b88; }
.ds-pt__provfoot b { color: #8a5a00; } .ds-pt__provfoot b.is-in { color: #17895e; }
.ds-pt__cities { display: flex; flex-direction: column; gap: 4px; padding-top: 4px; border-top: 1px dashed #dfe5ea; }
.ds-pt__cities > span { display: flex; justify-content: space-between; gap: 8px; font-size: 13px; }
.ds-pt__cities em { font-style: normal; color: #17895e; font-size: 12px; }
.ds-pt__unclear { display: flex; justify-content: space-between; align-items: center; gap: 8px; padding: 9px 12px; border-radius: 12px; background: #fff4d6; color: #6b4e00; font-size: 12px; }
.ds-pt__mid { display: flex; flex-direction: column; gap: 14px; min-width: 0; }
.ds-pt__made { padding: 14px 16px; border-radius: 16px; background: #e6f6ef; color: #17895e; font-weight: 700; }
.ds-pt__trip { gap: 12px; }
.ds-pt__trip.is-off { opacity: .45; }
.ds-pt__trow { display: flex; align-items: center; gap: 12px; }
.ds-pt__tname { flex: 1; display: flex; flex-direction: column; min-width: 0; }
.ds-pt__tname b { font-size: 18px; }
.ds-pt__tname b span { color: #6b7b88; font-weight: 700; }
.ds-pt__tname small { color: #6b7b88; font-size: 12px; }
.ds-pt__truck { display: flex; align-items: center; gap: 8px; height: 38px; padding: 0 12px; border-radius: 12px; background: #eef1f4; color: #33424e; font-weight: 800; flex: none; }
.ds-pt__truck span { opacity: .6; }
.ds-pt__truck.is-free { background: #e6f6ef; color: #17895e; }
.ds-pt__truck.is-busy { background: #fff0d1; color: #8a5a00; }
.ds-pt__stops { display: flex; align-items: flex-start; flex-wrap: wrap; padding: 4px 0 2px; row-gap: 8px; }
.ds-pt__stop { display: flex; flex-direction: column; align-items: center; gap: 4px; min-width: 96px; font-size: 12px; text-align: center; }
.ds-pt__dot { width: 12px; height: 12px; border-radius: 50%; background: #0e2433; box-shadow: 0 0 0 4px #e8ecef; }
.ds-pt__line { width: 48px; height: 2px; background: #c9d2d9; margin-top: 5px; }
.ds-pt__fillrow { display: flex; align-items: center; gap: 12px; }
.ds-pt__fill { flex: 1; height: 34px; border-radius: 10px; background: #eef1f4; position: relative; overflow: hidden; }
.ds-pt__fill i { position: absolute; inset: 0 auto 0 0; background: #bfe6d4; }
.ds-pt__fill i.is-full { background: #f6d77a; }
.ds-pt__fill span { position: absolute; inset: 0; display: flex; align-items: center; padding: 0 12px; font-size: 13px; font-weight: 800; }
.ds-pt__age { font-size: 12px; font-weight: 800; padding: 6px 10px; border-radius: 999px; background: #eef1f4; color: #33424e; white-space: nowrap; }
.ds-pt__age.is-mid { background: #fff0d1; color: #8a5a00; } .ds-pt__age.is-old { background: #fde8e8; color: #8a1f1f; }
.ds-pt__why { display: flex; gap: 8px; align-items: flex-start; font-size: 13px; color: #33424e; }
.ds-pt__why > span:first-child { color: #c99a00; }
.ds-pt__sum { display: flex; align-items: center; justify-content: space-between; gap: 12px; padding: 14px 16px; border-radius: 16px; background: #0e2433; color: #fff; flex-wrap: wrap; }
.ds-pt__sum > span { display: flex; flex-direction: column; }
.ds-pt__sum small { opacity: .7; font-size: 12px; }
.ds-pt__sum button { height: 46px; padding: 0 22px; border-radius: 12px; background: #f6be00; color: #0a1219; font-weight: 900; font-size: 15px; }
.ds-pt__sum button:disabled { opacity: .5; }
.ds-pt__side { display: flex; flex-direction: column; gap: 14px; min-width: 0; }
.ds-pt__card { gap: 10px; }
.ds-pt__h3 { font-size: 17px; }
.ds-pt__trk { display: flex; align-items: center; gap: 10px; padding: 10px 12px; border-radius: 14px; background: #f6f8fa; }
.ds-pt__trk > i { width: 10px; height: 10px; border-radius: 50%; flex: none; }
.ds-pt__trk > span { flex: 1; display: flex; flex-direction: column; min-width: 0; }
.ds-pt__trk > span b { font-size: 14px; }
.ds-pt__trk > span small { color: #6b7b88; font-size: 12px; }
.ds-pt__trk > small { font-weight: 800; font-size: 12px; }
.ds-pt__trk .is-free { background: #17895e; color: #17895e; } .ds-pt__trk .is-busy { background: #c97a00; color: #c97a00; }
.ds-pt__trk .is-kept { background: #6b7b88; color: #6b7b88; } .ds-pt__trk .is-off { background: #c3ccd4; color: #9aa7b2; }
.ds-pt__trk > small.is-free, .ds-pt__trk > small.is-busy, .ds-pt__trk > small.is-kept, .ds-pt__trk > small.is-off { background: transparent; }
.ds-pt__free { border-radius: 20px; padding: 18px; display: flex; flex-direction: column; gap: 10px; background: #fff8e1; box-shadow: inset 0 0 0 1px #f6d77a; font-size: 14px; color: #33424e; }
.ds-pt__free .ds-te__btn { align-self: flex-start; }
.ds-pt__fhead { display: flex; align-items: center; gap: 8px; color: #0e2433; }
.ds-pt__fhead span { color: #c99a00; }
.ds-pt__un { display: flex; justify-content: space-between; gap: 8px; font-size: 13px; padding: 6px 0; border-bottom: 1px solid #e3e8ec; }
.ds-pt__un b { color: #33424e; } .ds-pt__un b.is-here { color: #17895e; }
@media (max-width: 1280px) { .ds-pt__grid { grid-template-columns: 1fr 1fr; } .ds-pt__mid { grid-column: 1 / -1; order: -1; } }
@media (max-width: 800px) { .ds-pt__grid { grid-template-columns: 1fr; } }
.ds-tp__cities { margin: 0; padding: 10px 14px; border-radius: 12px; background: #eef6ff; color: #1d5f99; font-size: 13px; display: flex; flex-direction: column; gap: 2px; }
.ds-tp__cities small { color: #33424e; }

/* ───── Two warehouses (board 40) ───── */
.ds-wc { gap: 16px; }
.ds-wc__grid { display: grid; grid-template-columns: repeat(auto-fit, minmax(22rem, 1fr)); gap: 18px; align-items: start; }
.ds-wc__card { gap: 12px; padding: 18px 20px; }
.ds-wc__head { display: flex; justify-content: space-between; align-items: center; gap: 8px; }
.ds-wc__head > span:first-child { display: flex; flex-direction: column; }
.ds-wc__head b { font-size: 19px; }
.ds-wc__head small { color: #6b7b88; font-size: 12px; }
.ds-cb__pill.is-info { background: #e6f4ff; color: #1d5f99; }
.ds-wc__chips { display: flex; flex-wrap: wrap; gap: 8px; }
.ds-wc__chip { height: 32px; padding: 0 12px; border-radius: 999px; background: #eef1f4; color: #33424e; font-size: 13px; font-weight: 700; display: inline-flex; align-items: center; gap: 6px; }
.ds-wc__chip.is-own { background: #fff0d1; color: #8a5a00; }
.ds-wc__chip button { opacity: .5; font-size: 12px; } .ds-wc__chip button:hover { opacity: 1; }
.ds-wc__add { display: flex; gap: 8px; flex-wrap: wrap; align-items: center; }
.ds-wc__plus { height: 32px; padding: 0 12px; border-radius: 999px; box-shadow: inset 0 0 0 1px #c3ccd4; background: #fff; font-size: 13px; font-weight: 700; color: #33424e; }
.ds-wc__form { display: flex; gap: 8px; flex: 1; min-width: 14rem; }
.ds-wc__form .ds-te__input { height: 36px; font-size: 14px; }
.ds-wc__towns { display: flex; flex-direction: column; gap: 6px; padding: 12px; border-radius: 14px; background: #f6f8fa; font-size: 13px; }
.ds-wc__towns > span { display: flex; justify-content: space-between; gap: 8px; }
.ds-wc__towns .ds-te__input { background: #fff; }
.ds-wc__side { display: flex; flex-direction: column; gap: 14px; }
.ds-wc__conflict { border-radius: 20px; padding: 18px; display: flex; flex-direction: column; gap: 10px; background: #fff4d6; box-shadow: inset 0 0 0 1px #f6d77a; color: #6b4e00; font-size: 13px; }
.ds-wc__conflict b { color: #0e2433; font-size: 15px; }
.ds-wc__btns { display: flex; gap: 8px; }
.ds-wc__ghost { background: transparent; box-shadow: none; color: #6b4e00; }
.ds-wc__asked { padding: 12px 14px; border-radius: 14px; background: #eef6ff; color: #1d5f99; font-size: 13px; }
.ds-wc__req { display: flex; justify-content: space-between; align-items: center; gap: 8px; padding: 10px 0; border-top: 1px solid #eef1f4; font-size: 13px; flex-wrap: wrap; }
.ds-wc__req > span:first-child { display: flex; flex-direction: column; }
.ds-wc__req small { color: #6b7b88; }
.ds-wc__ok { padding: 9px 12px; border-radius: 12px; background: #e6f6ef; color: #17895e; font-size: 13px; }
.ds-wc__info { padding: 9px 12px; border-radius: 12px; background: #f6f8fa; color: #33424e; font-size: 13px; }
.ds-wc__tgrid { display: grid; grid-template-columns: 1.3fr 1fr; gap: 20px; align-items: start; }
.ds-wc__prow { display: flex; flex-direction: column; gap: 6px; padding: 10px 12px; border-radius: 14px; background: #f6f8fa; }
.ds-wc__prow b { font-size: 14px; }
.ds-wc__pick { display: flex; gap: 8px; margin-top: 6px; }
.ds-wc__sel { height: 34px; border-radius: 10px; border: 0; background: rgb(255 255 255 / .12); color: #fff; padding: 0 10px; font-size: 13px; }
.ds-wc__sel option { color: #0e2433; }
.ds-wc__stop { border-radius: 20px; padding: 18px; display: flex; flex-direction: column; gap: 8px; background: #fde8e8; color: #8a1f1f; font-size: 13px; }
.ds-wc__stop b { font-size: 15px; }
.ds-wc__row { display: grid; grid-template-columns: 1.2fr .7fr 2fr 1.6fr 1.3fr; gap: 12px; padding: 14px 0; border-bottom: 1px solid #eef1f4; align-items: center; font-size: 14px; }
.ds-wc__row.is-head { padding: 12px 0; font-size: 12px; color: #6b7b88; font-weight: 700; border-bottom-color: #e3e8ec; }
.ds-wc__split { display: flex; flex-direction: column; gap: 6px; }
.ds-wc__bar { display: flex; height: 12px; border-radius: 999px; overflow: hidden; background: #eef1f4; }
.ds-wc__bar i { display: block; height: 100%; }
.ds-wc__tip { font-size: 13px; }
.ds-wc__row .ds-fl__seg button { height: 30px; font-size: 12px; }
.ds-pt__transfer { display: flex; justify-content: space-between; align-items: center; gap: 8px; padding: 9px 12px; border-radius: 12px; background: #eef6ff; color: #1d5f99; font-size: 12px; }
@media (max-width: 1100px) { .ds-wc__tgrid { grid-template-columns: 1fr; } .ds-wc__row { grid-template-columns: 1fr 1fr; } .ds-wc__row.is-head { display: none; } }

/* ───── Part 21 · top-up, truck full, bypass (board 39) ───── */
.ds-ld__early.is-full { background: #fde8e8; color: #8a1f1f; }
.ds-ld__bypass, .ds-ld__citytop { display: flex; flex-wrap: wrap; align-items: center; gap: .4rem .8rem; padding: .7rem .9rem; border-radius: .8rem; font-size: .9rem; }
.ds-ld__bypass { background: #eef6ff; color: #1d5f99; }
.ds-ld__citytop { background: #fff8e1; color: #6b4e00; box-shadow: inset 0 0 0 1px #f6d77a; }
.ds-ld__reasons { display: flex; gap: .4rem; flex-wrap: wrap; }
.ds-sx__citytop { margin: 10px 0; padding: 16px; border-radius: 18px; background: #2a2410; box-shadow: inset 0 0 0 1px #6b5a1c; display: flex; flex-direction: column; gap: 10px; color: #eef3f6; }
.ds-sx__citytop > b { color: #f6d77a; }
.ds-sx__reasons { display: flex; flex-direction: column; gap: 8px; }
.ds-sx__reasons button { height: 46px; border-radius: 12px; background: rgb(255 255 255 / .08); color: #eef3f6; font-weight: 700; text-align: left; padding: 0 14px; }
.ds-pt__top { display: flex; flex-direction: column; gap: 10px; padding: 14px; border-radius: 14px; background: #fff8e1; box-shadow: inset 0 0 0 1px #f6d77a; }
.ds-pt__top > b span { color: #c99a00; }
.ds-pt__topopt { display: flex; align-items: center; gap: 12px; padding: 10px 12px; border-radius: 12px; text-align: left; color: #0e2433; }
.ds-pt__topopt.is-on { background: #fff; }
.ds-pt__topopt .ds-te__radio { box-shadow: inset 0 0 0 2px #c9a64a; width: 18px; height: 18px; }
.ds-pt__topopt.is-on .ds-te__radio { box-shadow: inset 0 0 0 6px #0e2433; }
.ds-pt__topopt > span:nth-child(2) { flex: 1; display: flex; flex-direction: column; }
.ds-pt__topopt small { color: #6b4e00; font-size: 12px; }
.ds-pt__topopt .ds-cb__pill { background: #fff; color: #6b4e00; }
.ds-pt__topbtns { display: flex; gap: 8px; }
.ds-pt__ok { color: #17895e; font-weight: 700; font-size: 13px; }
.ds-pt__sets { display: flex; flex-direction: column; gap: 6px; padding: 12px 14px; border-radius: 14px; background: #f6f8fa; }
.ds-pt__set { display: flex; justify-content: space-between; align-items: center; gap: 8px; font-size: 13px; padding: 6px 0; border-top: 1px solid #e3e8ec; }
.ds-pt__how { display: flex; gap: 10px; font-size: 13px; color: #33424e; }
.ds-pt__how b { width: 24px; height: 24px; border-radius: 50%; background: #0e2433; color: #fff; display: flex; align-items: center; justify-content: center; font-size: 12px; flex: none; }
.ds-pt__sum .ds-wc__sel { max-width: 15rem; }
.ds-tr__grid { display: grid; grid-template-columns: 1.5fr 1fr; gap: 20px; align-items: start; }
.ds-tr__row { display: grid; grid-template-columns: 1.4fr 2fr; gap: 14px; padding: 14px 0; border-bottom: 1px solid #eef1f4; align-items: center; }
.ds-tr__row.is-head { padding: 12px 0; font-size: 12px; color: #6b7b88; font-weight: 700; border-bottom-color: #e3e8ec; }
.ds-tr__row .ds-fl__seg button { height: 32px; font-size: 12px; }
.ds-tr__note { padding: 12px 0; }
.ds-tr__reason { display: flex; justify-content: space-between; padding: 8px 12px; border-radius: 12px; background: #f6f8fa; font-size: 14px; }
.ds-ov__row { display: grid; grid-template-columns: .9fr 1.3fr .8fr 1.5fr 1.3fr; gap: 10px; padding: 11px 0; border-bottom: 1px solid #eef1f4; font-size: 13px; align-items: center; }
.ds-ov__row.is-head { font-size: 12px; color: #6b7b88; font-weight: 700; border-bottom-color: #e3e8ec; }
.ds-ov__row > span { display: flex; flex-direction: column; }
.ds-ov__row small { color: #6b7b88; font-size: 12px; }
.ds-ov__row .ds-ad__act { flex-direction: row; }
.ds-ov__bar { display: flex; flex-direction: column; gap: 4px; font-size: 13px; }
@media (max-width: 1100px) { .ds-tr__grid { grid-template-columns: 1fr; } .ds-ov__row { grid-template-columns: 1fr 1fr; } .ds-ov__row.is-head { display: none; } }
.ds-pt__top, .ds-pt__sets { align-self: stretch; align-items: stretch; text-align: left; width: 100%; }
.ds-pt__topopt { width: 100%; }
.ds-pt__topbtns { justify-content: flex-start; }
.ds-ov__row .ds-ad__act { flex-wrap: nowrap; gap: 6px; justify-content: flex-end; }
.ds-ov__row { grid-template-columns: .9fr 1.2fr .7fr 1.4fr 1.6fr; }
.ds-pt__provs { display: flex; flex-direction: column; gap: inherit; }
.ds-ha__grid { display: grid; grid-template-columns: 1fr 1fr 380px; gap: 18px; align-items: start; }
.ds-ha__name { display: flex; align-items: center; gap: 10px; }
.ds-ha__name i { width: 14px; height: 14px; border-radius: 4px; background: var(--hub, #1d6fb8); flex: none; }
.ds-ha__name > span { display: flex; flex-direction: column; }
.ds-ha__chip { background: color-mix(in srgb, var(--hub, #1d6fb8) 12%, #fff); color: color-mix(in srgb, var(--hub, #1d6fb8) 80%, #000); }
.ds-ha__add { display: grid; grid-template-columns: 1fr 1fr 1fr auto; gap: 6px; }
.ds-ha__split { display: flex; height: 14px; border-radius: 999px; overflow: hidden; background: #e8ecef; }
.ds-ha__split i { background: #1d6fb8; }
.ds-ha__split i.is-b { background: #c97a00; }
.ds-ha__req { display: flex; flex-direction: column; gap: 6px; padding: 12px; border-radius: 14px; background: #f6f8fa; }
.ds-ha__ok { padding: 9px 12px; border-radius: 12px; background: #e6f6ef; color: #17895e; font-size: 13px; }
.ds-ha__warn { padding: 9px 12px; border-radius: 12px; background: #fff4d6; color: #6b4e00; font-size: 13px; }
.ds-ha__off { display: flex; flex-direction: column; gap: 8px; padding: 14px 16px; border-radius: 16px; background: #fde8e8; color: #8a1f1f; font-size: 13px; }
.ds-ha__off b { font-size: 14px; }
.ds-ha__btnbad { background: #8a1f1f !important; color: #fff !important; }
@media (max-width: 1200px) { .ds-ha__grid { grid-template-columns: 1fr; } .ds-ha__add { grid-template-columns: 1fr; } }
.ds-hs__grid { display: grid; grid-template-columns: 380px 1fr 380px; gap: 18px; align-items: start; }
.ds-hs__form { display: flex; flex-direction: column; gap: 10px; }
.ds-hs__form label { display: flex; flex-direction: column; gap: 4px; }
.ds-hs__form small { color: #6b7b88; font-weight: 700; font-size: 12px; }
.ds-hs__sug { display: flex; align-items: center; gap: 12px; padding: 10px 12px; border-radius: 12px; background: #eef6ff; text-align: left; width: 100%; }
.ds-hs__sug.is-off { background: #f6f8fa; opacity: .6; }
.ds-hs__sug i { width: 20px; height: 20px; border-radius: 6px; background: #1d6fb8; color: #fff; display: flex; align-items: center; justify-content: center; font-style: normal; font-size: 13px; flex: none; }
.ds-hs__sug.is-off i { background: #c3ccd4; }
.ds-hs__sug > span { flex: 1; display: flex; flex-direction: column; }
.ds-hs__sug small { color: #6b7b88; font-size: 12px; }
.ds-hs__switch { display: flex; justify-content: space-between; align-items: center; padding: 10px 12px; border-radius: 12px; background: #f6f8fa; }
.ds-hs__sw { width: 44px; height: 24px; border-radius: 999px; background: #c3ccd4; position: relative; }
.ds-hs__sw i { position: absolute; top: 3px; left: 3px; width: 18px; height: 18px; border-radius: 50%; background: #fff; transition: left .15s; }
.ds-hs__sw.is-on { background: #17895e; }
.ds-hs__sw.is-on i { left: 23px; }
@media (max-width: 1200px) { .ds-hs__grid { grid-template-columns: 1fr; } }
.ds-ma__grid { display: grid; grid-template-columns: 1fr 420px; gap: 20px; align-items: start; }
.ds-ma__row { display: flex; justify-content: space-between; padding: 12px 14px; border-radius: 14px; background: #f6f8fa; font-size: 14px; }
.ds-ma__row.is-prov { background: #fff0d1; color: #8a5a00; }
@media (max-width: 1100px) { .ds-ma__grid { grid-template-columns: 1fr; } }
.ds-pt__tabs { display: flex; gap: 8px; border-bottom: 1px solid #dfe5ea; }
.ds-pt__tabs button { height: 44px; padding: 0 16px; display: flex; align-items: center; gap: 8px; font-weight: 800; color: #6b7b88; }
.ds-pt__tabs button.is-on { color: #0e2433; box-shadow: inset 0 -3px 0 #f6be00; }
.ds-pt__tabs button span { padding: 2px 9px; border-radius: 999px; background: #e8ecef; color: #6b7b88; font-size: 12px; }
.ds-pt__tabs button.is-on span { background: #0e2433; color: #fff; }
.ds-pt__sms { display: flex; align-items: center; gap: 8px; font-size: 13px; font-weight: 700; color: #0e2433; text-align: left; }
.ds-pt__sms i { width: 18px; height: 18px; border-radius: 5px; background: #c3ccd4; color: #fff; display: flex; align-items: center; justify-content: center; font-style: normal; font-size: 12px; flex: none; }
.ds-pt__sms.is-on i { background: #1d6fb8; }
.ds-pt__sms small { font-weight: 400; color: #6b7b88; }
.ds-pt__sms:disabled { opacity: .5; }
.ds-pt__smslink { text-decoration: underline; color: inherit; }
.ds-ph__ai { display: flex; gap: 14px; padding: 14px 18px; border-radius: 18px; background: #fff8e1; box-shadow: inset 0 0 0 1px #f6d77a; }
.ds-ph__aitext { display: flex; flex-direction: column; gap: 4px; font-size: 14px; color: #4a3800; }
.ds-ph__why { display: flex; flex-direction: column; gap: 8px; padding: 12px 16px; border-radius: 14px; background: #fff4d6; }
.ds-ph__reasons { display: flex; gap: 6px; flex-wrap: wrap; }
.ds-ph__reasons button { height: 32px; padding: 0 12px; border-radius: 999px; background: #fff; box-shadow: inset 0 0 0 1px #e5c46a; font-size: 13px; font-weight: 700; color: #6b4e00; }
.ds-ph__reasons button.is-cancel { box-shadow: none; background: transparent; }
.ds-ph__grid { display: grid; grid-template-columns: repeat(auto-fill, minmax(340px, 1fr)); gap: 14px; align-items: start; }
.ds-ph__card { display: flex; flex-direction: column; gap: 10px; padding: 16px 18px; box-shadow: inset 4px 0 0 var(--hub, #1d6fb8), 0 1px 0 #e3e8ec, 0 12px 32px -18px rgb(14 36 51 / .25); }
.ds-ph__head { display: flex; justify-content: space-between; align-items: center; gap: 8px; }
.ds-ph__head > span:first-child { display: flex; flex-direction: column; }
.ds-ph__head b { font-size: 17px; }
.ds-ph__head small { color: #6b7b88; font-size: 12px; }
.ds-ph__cities { display: flex; flex-direction: column; gap: 4px; }
.ds-ph__cities > span { display: flex; justify-content: space-between; align-items: center; gap: 8px; padding: 6px 10px; border-radius: 10px; background: #f6f8fa; font-size: 13px; }
.ds-ph__cities button { font-size: 12px; font-weight: 700; color: #1d6fb8; white-space: nowrap; }
.ds-ph__when { align-self: flex-start; }
.ds-ph__when button { height: 30px; font-size: 12px; }
.ds-ph__part { display: flex; flex-direction: column; gap: 6px; padding: 10px 12px; border-radius: 12px; background: #f6f8fa; }
.ds-ph__part .ds-ph__head b { font-size: 14px; }
.ds-ph__part small { font-size: 12px; color: #33424e; }
.ds-ph__bar { height: 24px; border-radius: 8px; background: #e3e8ec; overflow: hidden; display: flex; }
.ds-ph__bar i { background: #bfe6d4; display: flex; align-items: center; padding-left: 10px; font-size: 12px; font-weight: 700; font-style: normal; white-space: nowrap; }
.ds-ph__truck { align-self: flex-start; }
.ds-ph__tip { color: #33424e; font-size: 13px; }
.ds-ph__btns { display: flex; gap: 8px; flex-wrap: wrap; }
.ds-ph__done { padding: 9px 12px; border-radius: 10px; background: #eef1f4; color: #33424e; font-size: 13px; font-weight: 700; }
.ds-ph__done.is-made { background: #e6f6ef; color: #17895e; }
.ds-pt__transfer.is-bad { background: #fde8e8; color: #8a1f1f; }
.ds-sms__follow { display: block; margin: -2px 0 6px; padding: 8px 12px; border-radius: 10px; background: #f6f8fa; color: #6b7b88; font-size: 12px; }
.ds-wc__head > span.ds-ha__name:first-child { flex-direction: row; align-items: center; }
.ds-ha__add { grid-template-columns: 1fr 1fr; }
.ds-ha__add .ds-te__btn { justify-self: start; }
.ds-wc__towns .ds-wc__chips { justify-content: flex-start; }
.ds-ph__truck.is-none { background: #eef1f4; color: #6b7b88; }
.ds-tp__lock { display: flex; flex-direction: column; gap: 8px; padding: 14px 16px; border-radius: 14px; background: #f6f8fa; }
.ds-tp__lock.is-ok { background: #eefaf4; box-shadow: inset 0 0 0 1px #bfe6d4; }
.ds-tp__lockhead { display: flex; justify-content: space-between; align-items: baseline; gap: 8px; }
.ds-tp__lockhead small, .ds-tp__lock > small { color: #6b7b88; font-size: 12px; }
.ds-tp__check { display: flex; gap: 10px; align-items: center; font-size: 14px; }
.ds-tp__check i { width: 22px; height: 22px; border-radius: 50%; background: #fde8e8; color: #8a1f1f; display: flex; align-items: center; justify-content: center; font-style: normal; font-size: 12px; font-weight: 900; flex: none; }
.ds-tp__check.is-ok i { background: #e6f6ef; color: #17895e; }
.ds-tp__check > span { display: flex; flex-direction: column; }
.ds-tp__check small { color: #6b7b88; font-size: 12px; }
.ds-tl__trip { display: flex; flex-direction: column; gap: 4px; align-items: flex-start; }
.ds-tl__trip b { font-size: 15px; color: #0e2433; }
.ds-tl__trip small, .ds-tl__goes small, .ds-tl__truck small, .ds-tl__boxes small, .ds-tl__status small { color: #6b7b88; font-size: 12px; }
.ds-tl__made { display: inline-flex; align-items: center; height: 22px; padding: 0 8px; border-radius: 999px; font-size: 11px; font-weight: 800; white-space: nowrap; }
.ds-tl__made.is-ai { background: #fff0d1; color: #8a5a00; }
.ds-tl__made.is-plan { background: #e6f4ff; color: #1d5f99; }
.ds-tl__made.is-changed { background: #efeafd; color: #5b3fc4; }
.ds-tl__made.is-manual { background: #eef1f4; color: #33424e; }
.ds-tl__goes { display: flex; flex-direction: column; gap: 2px; min-width: 180px; }
.ds-tl__goes > span { display: flex; align-items: center; gap: 6px; }
.ds-tl__goes i { width: 8px; height: 8px; border-radius: 50%; flex: none; }
.ds-tl__truck { display: flex; align-items: center; gap: 8px; }
.ds-tl__truck > i { width: 32px; height: 32px; border-radius: 50%; background: #eef1f4; display: flex; align-items: center; justify-content: center; font-size: 11px; font-weight: 800; font-style: normal; flex: none; }
.ds-tl__truck > span { display: flex; flex-direction: column; }
.ds-tl__boxes { display: flex; flex-direction: column; gap: 5px; min-width: 190px; }
.ds-tl__bar { height: 8px; border-radius: 999px; background: #e8ecef; display: flex; overflow: hidden; }
.ds-tl__bar i { background: #17895e; }
.ds-tl__bar i.is-l { background: #8fd3b4; }
.ds-tl__status { display: flex; flex-direction: column; gap: 3px; align-items: flex-start; }
.ds-tl__pill { display: inline-flex; align-items: center; height: 26px; padding: 0 10px; border-radius: 999px; font-size: 12px; font-weight: 800; white-space: nowrap; background: #eef1f4; color: #33424e; }
.ds-tl__pill.is-planned, .ds-tl__pill.is-ready { background: #eef6ff; color: #1d5f99; }
.ds-tl__pill.is-loading, .ds-tl__pill.is-back { background: #fff4d6; color: #8a5a00; }
.ds-tl__pill.is-road { background: #e6f4ff; color: #1d5f99; }
.ds-tl__pill.is-closed { background: #e6f6ef; color: #17895e; }
.ds-tl__det { display: flex; flex-direction: column; gap: 14px; }
.ds-tl__detpills { display: flex; gap: 6px; }
.ds-tl__how { display: flex; flex-direction: column; gap: 8px; padding: 14px; border-radius: 14px; background: #fff8e1; }
.ds-tl__how.is-manual { background: #f6f8fa; }
.ds-tl__how > span { display: flex; gap: 8px; font-size: 13px; color: #33424e; }
.ds-tl__how em { width: 18px; flex: none; font-style: normal; }
.ds-tl__facts { display: grid; grid-template-columns: 1fr 1fr; gap: 10px; }
.ds-tl__facts > span { display: flex; flex-direction: column; padding: 10px 12px; border-radius: 12px; background: #f6f8fa; }
.ds-tl__facts small { color: #6b7b88; font-size: 12px; }
.ds-tl__facts b { font-size: 14px; }
.ds-tl__cities { display: flex; flex-direction: column; gap: 6px; }
.ds-tl__cities > span { display: flex; flex-wrap: wrap; gap: 6px; }
.ds-tl__cities > b small { float: right; font-weight: 600; color: #6b7b88; }
/* board 47b: 4 columns, top to bottom then the next column */
.ds-tl__cities ul { margin: 0; padding: 12px 14px 12px 30px; list-style: disc; columns: 4; column-gap: 20px; font-size: 13px; font-weight: 700; background: #f8fafb; border-radius: 14px; }
.ds-tl__cities li { break-inside: avoid; padding: 3px 0; line-height: 1.3; }
.dark .ds-tl__cities ul { background: rgb(255 255 255 / .04); }
@media (max-width: 640px) { .ds-tl__cities ul { columns: 2; } }
.ds-tl__cities li::marker { color: #6b7b88; }
.ds-tl__cities i { height: 28px; padding: 0 10px; border-radius: 999px; background: #eef6ff; color: #1d5f99; font-size: 13px; font-weight: 700; font-style: normal; display: flex; align-items: center; }
.ds-tl__btns { display: flex; gap: 8px; flex-wrap: wrap; }
.ds-tl__hint { color: #6b7b88; font-size: 12px; }
.ds-tl__no { font-size: 15px; font-weight: 800; color: #0e2433; text-decoration: none; }
.ds-tl__no:hover { color: #1d6fb8; text-decoration: underline; }

/* ── Part 22e · New trip and Edit trip (boards 44, 44b) ─────────────────────────────── */
.ds-et__head { display: flex; flex-direction: column; gap: 6px; }
.ds-et__head .ds-te__link { font-size: 13px; font-weight: 700; text-decoration: none; }
.ds-et__line { display: flex; align-items: center; gap: 10px; flex-wrap: wrap; }
.ds-et__line .ds-tl__made { height: 26px; font-size: 12px; padding: 0 10px; }
.ds-et__tiles { display: grid; grid-template-columns: repeat(5, minmax(0, 1fr)); gap: 12px; }
.ds-et__tile { gap: 2px; padding: 12px 16px; }
.ds-et__tile small { color: #6b7b88; font-size: 13px; }
.ds-et__tile b { font-size: 24px; font-weight: 900; letter-spacing: -0.01em; }
.ds-et__tile.is-ok b { color: #17895e; }
.ds-et__tile.is-bad b { color: #c0392b; }
.ds-et__tile.is-warn b { color: #8a5a00; }
@media (max-width: 900px) { .ds-et__tiles { grid-template-columns: repeat(2, minmax(0, 1fr)); } }
.dark .ds-et__tile small { color: #9aa7b2; }

.ds-nt { display: flex; flex-direction: column; gap: 18px; }
.ds-nt__top { display: flex; justify-content: space-between; align-items: flex-end; gap: 1rem; flex-wrap: wrap; }
.ds-nt__top .ds-te__link { text-decoration: none; }
.ds-nt__plan { height: 40px; padding: 0 16px; border-radius: 10px; font-weight: 800; background: #fff4d6; color: #8a5a00; display: inline-flex; align-items: center; text-decoration: none; }
.ds-nt__grid { display: grid; grid-template-columns: minmax(0, 1fr) 340px; gap: 20px; align-items: start; }
.ds-nt__steps { display: flex; flex-direction: column; gap: 16px; min-width: 0; }
.ds-nt__card { gap: 14px; padding: 20px; }
.ds-nt__h { display: flex; align-items: center; gap: 10px; flex-wrap: wrap; }
.ds-nt__h i { width: 26px; height: 26px; border-radius: 999px; background: #0e2433; color: #fff; font-style: normal; font-size: 13px; font-weight: 800; display: inline-flex; align-items: center; justify-content: center; }
.ds-nt__h b { font-size: 17px; }
.ds-nt__h small { color: #6b7b88; font-size: 13px; }
.ds-nt__two { display: grid; grid-template-columns: repeat(2, minmax(0, 1fr)); gap: 12px; }
.ds-nt__two label, .ds-nt__when label { display: flex; flex-direction: column; gap: 6px; font-weight: 700; }
.ds-nt__two label > small, .ds-nt__when label > small { color: #6b7b88; font-size: 13px; }
.ds-nt__opt { display: flex; gap: 12px; align-items: center; text-align: left; padding: 14px 16px; border: 0; border-radius: 14px; background: #f6f8fa; box-shadow: inset 0 0 0 1px #e1e7ec; cursor: pointer; color: #0e2433; }
.ds-nt__opt em { font-style: normal; font-size: 22px; width: 40px; height: 40px; border-radius: 12px; background: #fff; display: flex; align-items: center; justify-content: center; flex: none; }
.ds-nt__opt span { display: flex; flex-direction: column; gap: 2px; }
.ds-nt__opt small { color: #6b7b88; font-size: 13px; }
.ds-nt__opt.is-on { background: #eef6ff; box-shadow: inset 0 0 0 2px #1d6fb8; }
.ds-nt__chips { display: flex; gap: 8px; flex-wrap: wrap; }
.ds-nt__chip { height: 36px; padding: 0 14px; border: 0; border-radius: 999px; background: #f1f4f6; color: #33424e; font-weight: 700; font-size: 14px; cursor: pointer; display: inline-flex; align-items: center; gap: 8px; }
.ds-nt__chip i { width: 10px; height: 10px; border-radius: 3px; }
.ds-nt__chip.is-on { background: #0e2433; color: #fff; }
.ds-nt__trucks { display: grid; grid-template-columns: repeat(auto-fill, minmax(190px, 1fr)); gap: 10px; }
.ds-nt__truck { display: flex; flex-direction: column; gap: 4px; text-align: left; padding: 12px 14px; border: 0; border-radius: 14px; background: #f6f8fa; box-shadow: inset 0 0 0 1px #e1e7ec; cursor: pointer; color: #0e2433; }
.ds-nt__truck small { color: #6b7b88; font-size: 12px; }
.ds-nt__truck.is-on { background: #eef6ff; box-shadow: inset 0 0 0 2px #1d6fb8; }
.ds-nt__truck.is-off { opacity: .5; cursor: not-allowed; }
.ds-nt__trow { display: flex; justify-content: space-between; align-items: center; gap: 6px; }
.ds-nt__trow em { font-style: normal; font-size: 11px; font-weight: 800; padding: 2px 8px; border-radius: 999px; background: #eef1f4; color: #33424e; white-space: nowrap; }
.ds-nt__trow em.is-free { background: #e6f6ef; color: #17895e; }
.ds-nt__trow em.is-busy { background: #fff4d6; color: #8a5a00; }
.ds-nt__crew { white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
.ds-nt__when { display: grid; grid-template-columns: 1.3fr 1fr 1fr; gap: 14px; align-items: start; }
.ds-nt__field { display: flex; flex-direction: column; gap: 4px; }
.ds-nt__field em { font-style: normal; font-size: 12px; font-weight: 700; }
.ds-nt__field em.is-ok { color: #17895e; }
.ds-nt__field em.is-bad { color: #c0392b; }
.ds-nt__err { color: #c0392b; font-weight: 700; }
.ds-nt__sum { gap: 10px; padding: 20px; position: sticky; top: 84px; }
.ds-nt__sumh { font-size: 17px; }
.ds-nt__row { display: flex; justify-content: space-between; gap: 10px; font-size: 14px; padding: 4px 0; border-bottom: 1px solid #eef1f4; }
.ds-nt__row > span { color: #6b7b88; }
.ds-nt__row b { text-align: right; }
.ds-nt__space { display: flex; flex-direction: column; gap: 6px; padding: 6px 0; }
.ds-nt__space small { color: #6b7b88; font-size: 12px; }
.ds-nt__go, .ds-nt__only { height: 44px; border: 0; border-radius: 12px; font-weight: 800; font-size: 15px; cursor: pointer; }
.ds-nt__go { background: #e5b94a; color: #0e2433; }
.ds-nt__only { background: #fff; box-shadow: inset 0 0 0 1px #dfe5ea; color: #33424e; }
.ds-nt__go:disabled, .ds-nt__only:disabled { opacity: .6; }
.ds-nt__cancel { text-align: center; color: #6b7b88; font-weight: 700; text-decoration: none; font-size: 14px; }
@media (max-width: 1100px) { .ds-nt__grid { grid-template-columns: 1fr; } .ds-nt__sum { position: static; } .ds-nt__when, .ds-nt__two { grid-template-columns: 1fr; } }
.dark .ds-nt__opt, .dark .ds-nt__truck, .dark .ds-nt__chip { background: rgb(255 255 255 / .06); color: inherit; box-shadow: inset 0 0 0 1px rgb(255 255 255 / .1); }
.dark .ds-nt__opt.is-on, .dark .ds-nt__truck.is-on { box-shadow: inset 0 0 0 2px #5aa7e6; }
.dark .ds-nt__chip.is-on { background: #fff; color: #0e2433; }
.dark .ds-nt__row { border-color: rgb(255 255 255 / .08); }

/* ── New boxes since the trips were made (board 45b) ── */
.ds-nb { display: flex; flex-direction: column; gap: 14px; }
.ds-nb__empty { align-items: flex-start; }
.ds-nb__empty small { color: #6b7b88; }
.ds-nb__apply { flex-direction: row; align-items: center; gap: 14px; box-shadow: inset 0 0 0 2px #e5b94a, 0 12px 32px -18px rgb(14 36 51 / .25); }
.ds-nb__apply > span { flex: 1; display: flex; flex-direction: column; gap: 3px; }
.ds-nb__apply b { font-size: 17px; }
.ds-nb__apply small { color: #6b7b88; }
.ds-nb__apply .ds-nt__go { padding: 0 22px; }
.ds-nb__list { padding: 0; gap: 0; overflow: hidden; }
.ds-nb__row { display: grid; grid-template-columns: 1.3fr 90px 1.8fr 1.6fr; gap: 14px; align-items: center; padding: 14px 18px; border-top: 1px solid #f1f4f6; }
.ds-nb__head { border-top: 0; font-size: 12px; font-weight: 800; color: #6b7b88; padding: 12px 18px; }
.ds-nb__city { display: flex; flex-direction: column; }
.ds-nb__city small { color: #6b7b88; }
.ds-nb__n { font-size: 18px; }
.ds-nb__trip { display: flex; flex-direction: column; gap: 6px; }
.ds-nb__tline { display: flex; gap: 8px; align-items: center; }
.ds-nb__pill { font-size: 11px; font-weight: 800; padding: 3px 9px; border-radius: 999px; background: #eef1f4; color: #33424e; }
.ds-nb__pill.is-open { background: #e6f6ef; color: #17895e; }
.ds-nb__pill.is-full { background: #fff1c2; color: #8a5a00; }
.ds-nb__space { display: flex; align-items: center; gap: 8px; }
.ds-nb__space .ds-tl__bar { flex: 1; }
.ds-nb__space .ds-tl__bar i { background: #8fd3b4; }
.ds-nb__space small { font-weight: 700; color: #33424e; white-space: nowrap; }
.ds-nb__acts { display: flex; gap: 8px; justify-content: flex-end; flex-wrap: wrap; }
.ds-nb__btn { height: 36px; padding: 0 14px; font-size: 13px; }
.ds-nb__btn.is-anyway { color: #8a5a00; box-shadow: inset 0 0 0 1px #e8c873; }
.ds-nt__go.ds-nb__btn.is-anyway { background: #f2c46b; color: #0e2433; box-shadow: none; }
.ds-nb__modal { position: fixed; inset: 0; z-index: 50; background: rgb(14 36 51 / .35); display: flex; align-items: center; justify-content: center; padding: 20px; }
.ds-nb__pick { width: min(640px, 100%); max-height: calc(100vh - 40px); gap: 12px; }
.ds-nb__ph { display: flex; flex-direction: column; gap: 3px; }
.ds-nb__ph b { font-size: 19px; }
.ds-nb__ph small { color: #6b7b88; }
.ds-nb__meter { display: flex; flex-direction: column; gap: 6px; }
.ds-nb__meter .ds-tl__bar { height: 10px; }
.ds-nb__meter i.is-used { background: #b8c3cc; }
.ds-nb__meter i.is-new { background: #17895e; }
.ds-nb__meter i.is-over { background: #e2a23b; }
.ds-nb__meter small { font-weight: 800; color: #17895e; }
.ds-nb__meter small.is-over { color: #8a5a00; }
.ds-nb__items { display: flex; flex-direction: column; max-height: 340px; overflow: auto; border-radius: 12px; box-shadow: inset 0 0 0 1px #e3e8ec; }
.ds-nb__item { display: flex; align-items: center; gap: 12px; padding: 11px 14px; border: 0; border-bottom: 1px solid #f1f4f6; background: #fff; text-align: left; cursor: pointer; font: inherit; color: inherit; }
.ds-nb__item.is-on { background: #fffbea; }
.ds-nb__item > span { flex: 1; display: flex; flex-direction: column; }
.ds-nb__item small { color: #6b7b88; }
.ds-nb__check { width: 20px; height: 20px; border-radius: 6px; flex: none; display: flex; align-items: center; justify-content: center; font-style: normal; font-size: 12px; font-weight: 900; color: #fff; background: #fff; box-shadow: inset 0 0 0 1px #c3ccd4; }
.ds-nb__item.is-on .ds-nb__check { background: #c99a00; box-shadow: none; }
.ds-nb__tag { font-style: normal; font-size: 11px; font-weight: 800; padding: 3px 9px; border-radius: 999px; background: #eef1f4; color: #33424e; white-space: nowrap; }
.ds-nb__tag.is-combo { background: #f3e9ff; color: #6a2fb0; }
.ds-nb__warn { display: flex; flex-direction: column; gap: 8px; padding: 10px 12px; border-radius: 12px; background: #fff1c2; color: #7a5600; font-size: 13px; font-weight: 700; }
.ds-nb__foot { display: flex; justify-content: space-between; align-items: center; gap: 8px; }
.ds-nb__foot > span { display: flex; gap: 8px; align-items: center; }
.dark .ds-nb__item { background: transparent; }
.dark .ds-nb__item.is-on { background: rgb(201 154 0 / .12); }
@media (max-width: 900px) { .ds-nb__row { grid-template-columns: 1fr 60px; } .ds-nb__trip, .ds-nb__acts { grid-column: 1 / -1; } }

/* ── Scan app · Receive truck: the box goes on a hub trip (board 45d) ── */
.ds-ws__trip { display: flex; flex-direction: column; gap: 6px; padding: 14px; border-radius: 16px; background: #d9f2e6; color: #0e2433; }
.ds-ws__trip.is-new { background: #fff1c2; }
.ds-ws__trip.is-anyway { background: #ffe2b8; }
.ds-ws__trip b.ds-ws__to { font-size: 20px; }
.ds-ws__trip small { font-size: 13px; }
.ds-ws__trip button { height: 40px; border: 0; border-radius: 12px; background: #fff; font: inherit; font-weight: 800; color: #8a5a00; cursor: pointer; }

/* ── Plan trips: Create this trip (board 46) ── */
.ds-pt__one { display: flex; justify-content: flex-end; align-items: center; gap: 12px; border-top: 1px solid #eef1f4; padding-top: 12px; }
.ds-pt__one .ds-nt__go { height: 38px; padding: 0 18px; font-size: 13px; }
.ds-pt__one.is-made { justify-content: space-between; }
.ds-pt__madeone { font-size: 13px; font-weight: 800; padding: 7px 12px; border-radius: 999px; background: #e6f6ef; color: #17895e; }
.ds-pt__trip.is-made { box-shadow: inset 0 0 0 2px #8fd3b4, 0 12px 32px -18px rgb(14 36 51 / .25); }
.dark .ds-pt__one { border-color: rgb(255 255 255 / .08); }

/* ── AI settings · Who can use AI (board 48) ── */
.ds-aa__tabs { display: flex; gap: 6px; margin-bottom: 14px; }
.ds-aa__tabs button { height: 36px; padding: 0 14px; border: 0; border-radius: 10px; background: transparent; font: inherit; font-weight: 800; color: #33424e; cursor: pointer; }
.ds-aa__tabs button.is-on { background: #0e2433; color: #fff; }
.ds-aa { display: grid; grid-template-columns: minmax(0, 1fr) 420px; gap: 18px; align-items: start; }
.ds-aa__main, .ds-aa__side { display: flex; flex-direction: column; gap: 14px; }
.ds-aa__card { display: flex; flex-direction: column; gap: 12px; }
.ds-aa__h { display: flex; flex-direction: column; gap: 2px; }
.ds-aa__h b { font-size: 16px; }
.ds-aa__h small, .ds-aa__add > small, .ds-aa__f small { color: #6b7b88; }
.ds-aa__modes { display: flex; gap: 8px; flex-wrap: wrap; }
.ds-aa__modes button { display: flex; flex-direction: column; align-items: flex-start; gap: 2px; padding: 10px 14px; border: 0; border-radius: 12px; background: #fff; box-shadow: inset 0 0 0 1px #d3dae0; font: inherit; text-align: left; cursor: pointer; color: inherit; }
.ds-aa__modes button small { opacity: .75; }
.ds-aa__modes button.is-on { background: #fff7dc; box-shadow: inset 0 0 0 2px #e5b94a; }
.ds-aa__chips { display: flex; flex-wrap: wrap; gap: 8px; align-items: center; }
.ds-aa__chip { height: 32px; padding: 0 6px 0 12px; border-radius: 999px; background: #fff7dc; box-shadow: inset 0 0 0 1px #ecd58a; display: inline-flex; align-items: center; gap: 6px; font-weight: 700; font-size: 13px; }
.ds-aa__chip small { color: #6b7b88; font-weight: 600; }
.ds-aa__chip button { width: 22px; height: 22px; border: 0; border-radius: 50%; background: #fff; cursor: pointer; font-weight: 900; color: #8a5a00; }
.ds-aa__chips.is-small .ds-aa__chip { height: 28px; font-size: 12px; }
.ds-aa__warn { color: #8a5a00; font-weight: 700; }
.ds-aa__add { display: flex; flex-direction: column; gap: 8px; padding: 10px 12px; border-radius: 12px; background: #f6f8fa; }
.ds-aa__sel { height: 34px; border-radius: 10px; border: 0; box-shadow: inset 0 0 0 1px #d3dae0; padding: 0 10px; font: inherit; font-size: 13px; font-weight: 700; background: #fff; max-width: 100%; }
.ds-aa__sel.is-all { background: #e6f6ef; box-shadow: inset 0 0 0 1px #8fd3b4; }
.ds-aa__sel.is-own { background: #fff1c2; box-shadow: inset 0 0 0 1px #e8c873; }
.ds-aa__sel.is-mini { height: 28px; font-size: 12px; }
.ds-aa__groups { display: flex; flex-wrap: wrap; gap: 6px; }
.ds-aa__groups button { height: 30px; padding: 0 12px; border: 0; border-radius: 10px; background: #fff; box-shadow: inset 0 0 0 1px #b9cfe6; color: #1d5f99; font: inherit; font-size: 12px; font-weight: 800; cursor: pointer; }
.ds-aa__list { padding: 0 !important; overflow: hidden; gap: 0; }
.ds-aa__row { display: grid; grid-template-columns: 1.5fr 1.1fr 1.8fr; gap: 12px; align-items: center; padding: 9px 18px; border-top: 1px solid #f3f5f7; }
.ds-aa__head { border-top: 0; font-size: 12px; font-weight: 800; color: #6b7b88; padding: 12px 18px; }
.ds-aa__f { display: flex; flex-direction: column; }
.ds-aa__where { color: #33424e; }
.ds-aa__who { display: flex; flex-direction: column; gap: 6px; align-items: flex-start; }
.ds-aa__fixed { font-size: 12px; font-weight: 700; color: #6b7b88; }
.ds-aa__verdict { padding: 10px 12px; border-radius: 12px; font-size: 13px; font-weight: 700; background: #fff1c2; color: #7a5600; }
.ds-aa__verdict.is-ok { background: #e6f6ef; color: #17895e; }
.ds-aa__prev { display: flex; flex-direction: column; gap: 6px; padding: 10px 12px; border-radius: 12px; background: #f3f5f7; color: #6b7b88; font-size: 13px; }
.ds-aa__prev.is-ai { background: #fff7dc; color: #0e2433; }
.ds-aa__prev em { font-style: normal; color: #6b7b88; padding: 6px 10px; border-radius: 10px; background: #fff; }
.ds-aa__spot { display: flex; justify-content: space-between; font-size: 13px; padding: 4px 0; border-bottom: 1px solid #f3f5f7; }
.ds-aa__spot b { color: #8a1f1f; }
.ds-aa__spot b.is-ok { color: #17895e; }
.dark .ds-aa__modes button, .dark .ds-aa__sel, .dark .ds-aa__groups button { background: transparent; }
@media (max-width: 1100px) { .ds-aa { grid-template-columns: 1fr; } }
.ds-pt__noai { color: #6b7b88; font-size: 14px; }

/* ── Warehouse sections: province or city, optional spots (boards 50, 50b) ── */
.ds-ws__row { grid-template-columns: 7.5rem 1.1fr 0.9fr 1.2fr 2.4fr 2rem; }
.ds-ws__row.has-spots { grid-template-columns: 7.5rem 1fr 0.9fr 1.1fr 2.2fr 1.6fr 2rem; min-width: 72rem; }
.ds-ws__row.is-view { grid-template-columns: 4rem 1.3fr 2fr 6rem 1.6fr; }
.ds-ws__row { align-items: start; }
.ds-ws__by { display: flex; justify-content: flex-end; margin-bottom: 0.5rem; }
.ds-ws__by > span { display: flex; flex-direction: column; gap: 4px; align-items: flex-end; }
.ds-ws__by small { font-weight: 800; color: #6b7b88; }
.ds-ws__seg { display: flex; padding: 4px; border-radius: 12px; background: #fff; box-shadow: inset 0 0 0 1px #d3dae0; }
.ds-ws__seg button { height: 34px; padding: 0 14px; border: 0; border-radius: 9px; font: inherit; font-size: 13px; font-weight: 800; cursor: pointer; background: transparent; color: #33424e; }
.ds-ws__seg button.is-on { background: #0e2433; color: #fff; }
.ds-ws__citynote { padding: 10px 14px; border-radius: 12px; background: #eef6ff; color: #1d5f99; font-size: 13px; font-weight: 700; margin-bottom: 0.75rem; }
.ds-ws__places { position: relative; display: block; }
.ds-ws__field { min-height: 40px; border-radius: 10px; box-shadow: inset 0 0 0 1px #d3dae0; background: #fff; display: flex; flex-wrap: wrap; align-items: center; gap: 6px; padding: 6px 8px; }
.ds-ws__field.is-open { box-shadow: inset 0 0 0 2px #1d6fb8; }
.ds-ws__chip { height: 28px; padding: 0 4px 0 10px; border-radius: 8px; background: #eef6ff; color: #1d5f99; font-size: 13px; font-weight: 800; display: inline-flex; align-items: center; gap: 4px; }
.ds-ws__chip.is-city { background: #eefaf3; color: #17895e; }
.ds-ws__chip button, .ds-ws__spot button { width: 22px; height: 22px; border: 0; border-radius: 6px; background: transparent; color: inherit; font: inherit; font-weight: 900; cursor: pointer; }
.ds-ws__add { flex: 1; min-width: 120px; height: 28px; border: 0; background: transparent; text-align: left; font: inherit; font-size: 13px; color: #6b7b88; cursor: pointer; }
.ds-ws__pop { position: absolute; top: calc(100% + 6px); left: 0; right: 0; z-index: 30; background: #fff; border-radius: 12px; box-shadow: 0 24px 48px -16px rgb(14 36 51 / .4), inset 0 0 0 1px #e3e8ec; display: flex; flex-direction: column; overflow: hidden; min-width: 18rem; }
.ds-ws__pop input { height: 40px; border: 0; border-bottom: 1px solid #eef1f4; padding: 0 12px; font: inherit; background: #fff; }
.ds-ws__opts { max-height: 300px; overflow: auto; display: flex; flex-direction: column; }
.ds-ws__opts button { display: flex; flex-direction: column; align-items: flex-start; gap: 1px; padding: 9px 12px; border: 0; border-bottom: 1px solid #f5f7f9; background: #fff; font: inherit; text-align: left; cursor: pointer; color: inherit; }
.ds-ws__opts button:hover { background: #f6f8fa; }
.ds-ws__opts small { color: #8a5a00; font-weight: 700; }
.ds-ws__none { padding: 12px; color: #6b7b88; }
.ds-ws__done { height: 38px; border: 0; border-top: 1px solid #eef1f4; background: #f6f8fa; font: inherit; font-weight: 800; cursor: pointer; }
.ds-ws__new { color: #1d5f99; }
.ds-ws__spots { display: flex; flex-direction: column; gap: 6px; }
.ds-ws__spotsw { display: flex; align-items: center; gap: 8px; }
.ds-ws__spotsw small { font-weight: 800; color: #33424e; }
.ds-ws__spotlist { display: flex; flex-wrap: wrap; gap: 4px; align-items: center; }
.ds-ws__spot { height: 26px; padding: 0 2px 0 8px; border-radius: 7px; background: #f3f5f7; box-shadow: inset 0 0 0 1px #d3dae0; font-size: 12px; font-weight: 800; display: inline-flex; align-items: center; }
.ds-ws__addspot { height: 26px; padding: 0 10px; border: 0; border-radius: 7px; background: #fff; box-shadow: inset 0 0 0 1px #b9cfe6; color: #1d5f99; font: inherit; font-size: 12px; font-weight: 800; cursor: pointer; }
.ds-ws__toggle.is-new { margin-top: 0.6rem; padding: 10px; border-radius: 12px; background: #f4f9ff; box-shadow: inset 0 0 0 1px #b9cfe6; }
.ds-ws__newpill { font-style: normal; font-size: 11px; font-weight: 800; padding: 2px 8px; border-radius: 999px; background: #e8f1fb; color: #1d5f99; margin-left: 4px; }
.ds-ws__spotnote { color: #1d5f99; }
.dark .ds-ws__field, .dark .ds-ws__pop, .dark .ds-ws__pop input, .dark .ds-ws__opts button, .dark .ds-ws__seg { background: rgb(255 255 255 / .04); }
/* Scan app · unload: optional spot (board 50) */
.ds-sx__spoth { display: block; font-size: 13px; color: #9fb0bc; font-weight: 800; margin-top: 10px; }
.ds-sx__spots { display: grid; grid-template-columns: repeat(3, 1fr); gap: 8px; margin-top: 6px; }
.ds-sx__spots button { height: 54px; border: 0; border-radius: 14px; background: rgb(255 255 255 / .08); color: #fff; font: inherit; font-weight: 900; font-size: 18px; cursor: pointer; }
.ds-sx__skip { width: 100%; height: 46px; margin-top: 8px; border: 0; border-radius: 14px; background: rgb(255 255 255 / .06); color: #c8d3dc; font: inherit; font-weight: 800; cursor: pointer; }

/* Scan app · Pick boxes (board 49) */
.ds-pk__mine { display: flex; flex-direction: column; gap: 0.4rem; width: 100%; padding: 0.9rem; border-radius: 1.2rem; text-align: left; color: inherit; background: rgb(246 190 0 / .14); box-shadow: inset 0 0 0 1px rgb(246 190 0 / .5); }
.ds-pk__mine small { color: #9fb0bc; font-size: 0.8rem; }
.ds-pk__row { display: flex; justify-content: space-between; align-items: center; }
.ds-pk__row b { font-size: 1.15rem; }
.ds-pk__row em { font-style: normal; font-size: 0.75rem; font-weight: 800; color: var(--sa-gold); }
.ds-pk__bar { height: 6px; border-radius: 99px; background: rgb(255 255 255 / .1); overflow: hidden; }
.ds-pk__bar i { display: block; height: 100%; background: var(--sa-ok); }
.ds-pk__open { display: flex; align-items: center; gap: 0.6rem; padding: 0.75rem 0.9rem; border-radius: 1.2rem; background: rgb(255 255 255 / .05); }
.ds-pk__open > span { flex: 1; display: flex; flex-direction: column; gap: 2px; min-width: 0; }
.ds-pk__open small { color: #9fb0bc; font-size: 0.8rem; }
.ds-pk__open button { height: 2.5rem; padding: 0 0.9rem; border-radius: 0.75rem; background: var(--sa-gold); color: #0e2433; font-weight: 900; flex: none; }
.ds-pk__foot { display: block; color: #7f93a1; font-size: 0.78rem; line-height: 1.45; }
.ds-pk__list { display: flex; flex-direction: column; gap: 0.5rem; }
.ds-pk__group { display: flex; flex-direction: column; gap: 0.4rem; padding: 0.65rem 0.75rem; border-radius: 0.9rem; background: rgb(255 255 255 / .05); }
.ds-pk__gh { display: flex; justify-content: space-between; align-items: center; gap: 0.5rem; }
.ds-pk__gh b { font-size: 0.9rem; }
.ds-pk__gh b i { display: inline-block; width: 10px; height: 10px; border-radius: 3px; margin-right: 6px; }
.ds-pk__gh small { font-weight: 800; color: #9fb0bc; }
.ds-pk__gh small.is-done { color: var(--sa-ok); }
.ds-pk__boxes { display: flex; flex-wrap: wrap; gap: 5px; }
.ds-pk__box { height: 28px; padding: 0 9px; border-radius: 8px; font-size: 0.78rem; font-weight: 800; display: inline-flex; align-items: center; gap: 5px; background: rgb(255 255 255 / .08); color: #fff; }
.ds-pk__box small { font-weight: 700; opacity: .75; font-size: 0.68rem; }
.ds-pk__box.is-combo { box-shadow: inset 0 0 0 1px rgb(90 168 255 / .7); }
.ds-pk__box.is-picked { background: rgb(52 195 143 / .16); color: #7fe0b8; }
.ds-pk__box.is-mine { background: rgb(52 195 143 / .3); color: #fff; }
.ds-pk__box.is-missing { background: rgb(240 169 59 / .2); color: #f3c98a; }
.ds-pk__hit { display: flex; justify-content: space-between; align-items: center; }
.ds-pk__hit small { font-weight: 800; color: #c8d3dc; }
.ds-pk__sheet strong { font-size: 1.2rem; }
.ds-pk__sheet.is-ok strong { color: #7fe0b8; }
.ds-pk__sheet.is-warn strong { color: #f3c98a; }
.ds-pk__sheet.is-bad strong { color: #ff9d93; }
.ds-pk__undo { height: 2.6rem; border-radius: 0.8rem; background: #fff; color: #8a1f1f; font-weight: 800; }
.ds-pk__ready { display: flex; flex-direction: column; gap: 0.45rem; padding: 0.9rem; border-radius: 1.1rem; background: rgb(52 195 143 / .14); box-shadow: inset 0 0 0 1px rgb(52 195 143 / .45); }
.ds-pk__ready b { color: #7fe0b8; font-size: 1.05rem; }
.ds-pk__ready span { color: #c8d3dc; font-size: 0.88rem; }

/* Picking (office, board 49) */
.ds-pg { display: flex; flex-direction: column; gap: 1rem; }
.ds-pg__card { background: #fff; border-radius: 1rem; box-shadow: 0 1px 0 #e3e8ec, 0 12px 32px -20px rgb(14 36 51 / .25); overflow: hidden; }
.dark .ds-pg__card { background: rgb(255 255 255 / .04); box-shadow: inset 0 0 0 1px rgb(255 255 255 / .08); }
.ds-pg__head, .ds-pg__row { display: grid; grid-template-columns: 150px 1.1fr 1.6fr 1.3fr 140px; gap: 12px; padding: 11px 16px; align-items: center; }
.ds-pg__head { font-size: 12px; font-weight: 800; color: #6b7b88; border-bottom: 1px solid #eef1f4; }
.ds-pg__row { border-bottom: 1px solid #f3f5f7; }
.dark .ds-pg__head, .dark .ds-pg__row { border-color: rgb(255 255 255 / .06); }
.ds-pg__trip { display: flex; flex-direction: column; }
.ds-pg__trip b { font-size: 15px; }
.ds-pg__trip small, .ds-pg__secs { color: #6b7b88; font-size: 12px; }
.ds-pg__pickers { display: flex; flex-wrap: wrap; gap: 6px; align-items: center; position: relative; }
.ds-pg__chip { height: 28px; padding: 0 5px 0 10px; border-radius: 999px; background: #fff7dc; box-shadow: inset 0 0 0 1px #ecd58a; display: inline-flex; align-items: center; gap: 5px; font-size: 12px; font-weight: 800; color: #0e2433; }
.ds-pg__chip button { width: 20px; height: 20px; border-radius: 50%; background: #fff; font-weight: 900; color: #8a5a00; }
.ds-pg__add { height: 28px; padding: 0 10px; border-radius: 10px; font-size: 12px; font-weight: 800; box-shadow: inset 0 0 0 1px #b9cfe6; color: #1d5f99; background: #fff; }
.ds-pg__none { color: #8a5a00; font-weight: 700; font-size: 12px; }
.ds-pg__sug { width: 100%; display: flex; gap: 6px; align-items: center; padding: 6px 8px; border-radius: 10px; background: #fff7dc; color: #0e2433; }
.ds-pg__sug small { flex: 1; font-weight: 700; }
.ds-pg__sug small span { color: #6b7b88; font-weight: 600; }
.ds-pg__sug button { height: 26px; padding: 0 12px; border-radius: 10px; background: #e5b94a; font-size: 12px; font-weight: 800; color: #0e2433; }
.ds-pg__pop { position: absolute; z-index: 30; top: 32px; left: 0; width: 240px; max-height: 260px; overflow: auto; background: #fff; border-radius: 12px; box-shadow: 0 18px 40px -16px rgb(14 36 51 / .45), inset 0 0 0 1px #e3e8ec; padding: 6px; display: flex; flex-direction: column; }
.dark .ds-pg__pop { background: #1b2a36; }
.ds-pg__pop button { text-align: left; padding: 7px 10px; border-radius: 8px; font-size: 13px; display: flex; justify-content: space-between; gap: 8px; }
.ds-pg__pop button:hover { background: #f3f5f7; }
.dark .ds-pg__pop button:hover { background: rgb(255 255 255 / .06); }
.ds-pg__pop small { color: #6b7b88; }
.ds-pg__prog { display: flex; flex-direction: column; gap: 5px; }
.ds-pg__prog > span:first-child { height: 8px; border-radius: 99px; background: #eef1f4; overflow: hidden; }
.ds-pg__prog > span:first-child i { display: block; height: 100%; background: #17895e; }
.ds-pg__prog > small { font-weight: 700; color: #33424e; font-size: 12px; }
.dark .ds-pg__prog > small { color: #c8d3dc; }
.ds-pg__miss { color: #8a5a00; font-weight: 700; font-size: 12px; display: flex; flex-wrap: wrap; gap: 4px; align-items: center; }
.ds-pg__miss button { font-size: 11px; font-weight: 800; color: #1d5f99; text-decoration: underline; }
.ds-pg__st { justify-self: start; height: 26px; padding: 0 10px; border-radius: 999px; font-size: 12px; font-weight: 800; display: inline-flex; align-items: center; }
.ds-pg__st.is-ready { background: #e6f6ef; color: #17895e; }
.ds-pg__st.is-picking { background: #e8f1fb; color: #1d5f99; }
.ds-pg__st.is-wait { background: #fff1c2; color: #8a5a00; }
.ds-pg__log { padding: 14px 16px; display: flex; flex-direction: column; gap: 4px; }
.ds-pg__log > span { display: flex; gap: 10px; font-size: 13px; padding: 3px 0; border-bottom: 1px solid #f3f5f7; }
.dark .ds-pg__log > span { border-color: rgb(255 255 255 / .06); }
.ds-pg__log small { color: #6b7b88; width: 64px; flex: none; }
.ds-pg__empty { padding: 28px 16px; color: #6b7b88; text-align: center; }
@media (max-width: 900px) { .ds-pg__head { display: none; } .ds-pg__row { grid-template-columns: 1fr; } }

/* Pick boxes: a shorter camera, the pick list under it */

/* Scan app and Driver app camera (board 51): wide frame for the stickers, camera off, dark, hard to read, photos */
.ds-sa__cam .ds-sa__frame { width: min(86vw, 21rem); height: min(30vw, 7.5rem); }
.ds-cx__off { position: absolute; inset: 0; z-index: 4; display: flex; flex-direction: column; align-items: center; justify-content: center; gap: 0.5rem; background: #05090c; color: #fff; text-align: center; padding: 1.5rem; }
.ds-cx__off span { display: grid; place-items: center; width: 4rem; height: 4rem; border-radius: 50%; background: rgb(255 255 255 / .1); font-size: 1.6rem; }
.ds-cx__off b { font-size: 1rem; }
.ds-cx__off small { max-width: 17rem; color: #9fb0bc; font-size: 0.8rem; line-height: 1.4; }
.ds-cx__dark { position: absolute; left: 1rem; right: 1rem; top: 52%; z-index: 3; display: flex; align-items: center; gap: 0.5rem; padding: 0.5rem 0.65rem; border-radius: 0.8rem; background: rgb(10 18 25 / .88); box-shadow: inset 0 0 0 1px rgb(246 190 0 / .5); }
.ds-cx__dark span { flex: 1; font-size: 0.82rem; font-weight: 800; color: #ffe08a; }
.ds-cx__dark button { height: 2rem; padding: 0 0.8rem; border-radius: 0.6rem; background: var(--sa-gold); color: #0a1219; font-weight: 900; }
.ds-cx__hard { position: absolute; left: 1rem; right: 1rem; top: 60%; z-index: 3; height: 3.4rem; border-radius: 1rem; background: var(--sa-gold); color: #0a1219; font-size: 1rem; font-weight: 900; }
.ds-cx__type { position: absolute; left: 0; right: 0; bottom: 0; z-index: 5; display: flex; flex-direction: column; gap: 0.5rem; padding: 0.9rem 1rem calc(env(safe-area-inset-bottom) + 1rem); border-radius: 1.5rem 1.5rem 0 0; background: #0f1d27; box-shadow: 0 -16px 40px rgb(0 0 0 / .45); }
.ds-cx__type > small { color: #9fb0bc; font-size: 0.8rem; }
.ds-cx__field { display: flex; align-items: center; gap: 0.5rem; height: 3.2rem; padding-left: 0.9rem; border-radius: 0.9rem; box-shadow: inset 0 0 0 2px var(--sa-gold); }
.ds-cx__field b { font-size: 1.4rem; font-weight: 900; letter-spacing: .08em; }
.ds-cx__field i { width: 2px; height: 1.6rem; background: var(--sa-gold); margin-right: auto; animation: ds-blink 1s steps(2) infinite; }
.ds-cx__field button { height: 100%; padding: 0 1.2rem; border-radius: 0.9rem; background: var(--sa-gold); color: #0a1219; font-weight: 900; font-size: 1rem; }
@keyframes ds-blink { 50% { opacity: 0; } }
.ds-cx__keys { display: grid; grid-template-columns: repeat(3, 1fr); gap: 0.4rem; }
.ds-cx__keys button { height: 3rem; border-radius: 0.8rem; background: rgb(255 255 255 / .1); color: #fff; font-size: 1.3rem; font-weight: 800; }
.ds-cx__keys button:active { background: rgb(255 255 255 / .2); }
.ds-cx__back { height: 2.4rem; color: #9fb0bc; font-weight: 800; }
.ds-cx__chips { position: absolute; left: 1rem; right: 1rem; top: 50%; z-index: 2; display: flex; flex-wrap: wrap; gap: 0.35rem; pointer-events: none; }
.ds-cx__chips span { height: 1.7rem; padding: 0 0.7rem; border-radius: 999px; font-size: 0.78rem; font-weight: 800; display: inline-flex; align-items: center; pointer-events: auto; }
.ds-cx__chips .is-up { background: rgb(90 168 255 / .22); color: #a8d0ff; }
.ds-cx__chips .is-ok { background: rgb(52 195 143 / .2); color: #7fe0b8; }
.ds-cx__chips .is-bad { background: rgb(255 107 94 / .25); color: #ffb3ab; }
.ds-cx__chips .is-torch { background: rgb(246 190 0 / .2); color: #ffe08a; }
.ds-snap { display: flex; flex-wrap: wrap; align-items: center; gap: 0.5rem; }
.ds-snap .ds-sa__shot { position: relative; width: 3.6rem; height: 3.6rem; flex: none; border-radius: 0.75rem; overflow: hidden; }
.ds-snap .ds-sa__shot img { width: 100%; height: 100%; object-fit: cover; }
.ds-snap .ds-sa__shot b { position: absolute; left: 0; right: 0; bottom: 0; text-align: center; font-size: 0.65rem; font-weight: 900; padding: 1px 0; background: rgb(0 0 0 / .6); color: #a8d0ff; }
.ds-snap .ds-sa__shot b.is-done { color: #7fe0b8; }
.ds-snap .ds-sa__shot b.is-bad { color: #ffb3ab; }
.ds-snap__here { flex: 1; min-width: 9rem; height: 3.6rem; border-radius: 0.9rem; background: var(--sa-gold); color: #0a1219; font-size: 0.95rem; font-weight: 900; }
.ds-snap__app { width: 5.5rem; height: 3.6rem; flex: none; border-radius: 0.9rem; background: rgb(255 255 255 / .1); color: #fff; font-size: 0.78rem; font-weight: 800; line-height: 1.2; display: flex; flex-direction: column; align-items: center; justify-content: center; }
.ds-snap__app small { color: #9fb0bc; font-weight: 700; }
.ds-snap__note { width: 100%; margin: 0; color: #9fb0bc; font-size: 0.8rem; }
.ds-sa__primary.is-light { background: rgb(255 255 255 / .92); color: #0a1219; }
.ds-sx__skel { position: absolute; top: calc(env(safe-area-inset-top) + 5.2rem); left: 1rem; right: 1rem; z-index: 3; display: flex; flex-direction: column; gap: 0.45rem; padding: 0.8rem 0.9rem; border-radius: 0.9rem; background: rgb(10 18 25 / .82); backdrop-filter: blur(8px); }
.ds-sx__skel i { display: block; height: 0.7rem; border-radius: 0.35rem; background: rgb(255 255 255 / .1); animation: ds-skel 1.2s ease-in-out infinite; }
.ds-sx__skel i:nth-child(1) { width: 60%; } .ds-sx__skel i:nth-child(2) { width: 85%; } .ds-sx__skel i:nth-child(3) { width: 40%; }
.ds-sx__skel small { color: #7f93a1; font-size: 0.75rem; }
@keyframes ds-skel { 50% { opacity: .45; } }

/* Which camera (board 52) */
.ds-cx__cam { position: absolute; left: 1rem; top: 26%; z-index: 2; height: 1.75rem; padding: 0 0.7rem; border-radius: 999px; display: inline-flex; align-items: center; font-size: 0.78rem; font-weight: 800; background: rgb(255 255 255 / .12); color: #e6edf2; backdrop-filter: blur(6px); }
.ds-cx__cam.is-front { background: rgb(255 107 94 / .25); color: #ffb3ab; }
.ds-cx__dark.is-front { box-shadow: inset 0 0 0 1px rgb(255 107 94 / .6); }
.ds-cx__dark.is-front span { color: #ffb3ab; }
.ds-cx__cams > b { font-size: 1.05rem; }
.ds-cx__cams > button:not(.ds-cx__back) { display: flex; align-items: center; gap: 0.6rem; padding: 0.75rem; border-radius: 0.9rem; text-align: left; color: #fff; background: rgb(255 255 255 / .05); }
.ds-cx__cams > button.is-on { background: rgb(52 195 143 / .14); box-shadow: inset 0 0 0 1px rgb(52 195 143 / .5); }
.ds-cx__cams > button.is-front { opacity: .75; }
.ds-cx__cams > button > span:first-child { font-size: 1.1rem; }
.ds-cx__cams > button > span:nth-child(2) { flex: 1; display: flex; flex-direction: column; }
.ds-cx__cams > button small { color: #9fb0bc; font-size: 0.78rem; }
.ds-cx__cams > button em { font-style: normal; font-weight: 900; color: #34c38f; }

/* Scan app start screen (board 54) */
.ds-sh__resume { display: flex; align-items: center; gap: 0.8rem; width: 100%; padding: 0.9rem 1rem; border-radius: 1.4rem; text-align: left; background: var(--sa-gold); color: #0a1219; box-shadow: 0 16px 30px -18px rgb(246 190 0 / .8); transition: transform .12s; }
.ds-sh__resume:active, .ds-sh__tile:active { transform: scale(.96); }
.ds-sh__ring { position: relative; width: 3.3rem; height: 3.3rem; flex: none; border-radius: 50%; background: conic-gradient(#0a1219 calc(var(--p) * 1%), rgb(10 18 25 / .15) 0); display: grid; place-items: center; }
.ds-sh__ring::before { content: ''; position: absolute; inset: 6px; border-radius: 50%; background: var(--sa-gold); }
.ds-sh__ring b { position: relative; font-size: 0.8rem; font-weight: 900; }
.ds-sh__resumetext { flex: 1; min-width: 0; display: flex; flex-direction: column; gap: 1px; }
.ds-sh__resumetext small { font-size: 0.74rem; font-weight: 800; opacity: .7; }
.ds-sh__resumetext strong { font-size: 1.02rem; font-weight: 900; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
.ds-sh__go { flex: none; height: 2rem; padding: 0 0.8rem; border-radius: 999px; background: #0a1219; color: var(--sa-gold); font-size: 0.8rem; font-weight: 900; display: inline-flex; align-items: center; }
.ds-sh__stats { display: grid; grid-template-columns: repeat(3, 1fr); gap: 0.5rem; }
.ds-sh__stats > span { display: flex; flex-direction: column; gap: 2px; padding: 0.6rem 0.75rem; border-radius: 1rem; background: var(--sa-glass); box-shadow: inset 0 0 0 1px var(--sa-line); }
.ds-sh__stats b { font-size: 1.25rem; font-weight: 800; }
.ds-sh__stats small { color: var(--sa-muted); font-size: 0.7rem; font-weight: 700; }
.ds-sh__stats .is-bad b { color: #ff9d93; }
.ds-sh__grid { display: grid; grid-template-columns: 1fr 1fr; gap: 0.65rem; }
.ds-sh__tile { position: relative; min-height: 8rem; display: flex; flex-direction: column; align-items: flex-start; gap: 0.35rem; padding: 0.9rem; border-radius: 1.25rem; text-align: left; color: inherit; background: linear-gradient(160deg, rgb(255 255 255 / .09), rgb(255 255 255 / .03)); box-shadow: inset 0 0 0 1px rgb(255 255 255 / .07); transition: transform .12s, opacity .2s; }
.ds-sh__tile.is-done { background: rgb(255 255 255 / .03); }
.ds-sh__tile.is-done strong, .ds-sh__tile.is-done .ds-sh__chip { opacity: .7; }
.ds-sh__chip { width: 2.6rem; height: 2.6rem; border-radius: 0.85rem; display: grid; place-items: center; color: var(--c); background: color-mix(in srgb, var(--c) 16%, transparent); }
.ds-sh__chip svg { width: 1.35rem; height: 1.35rem; }
.ds-sh__tile strong { margin-top: 0.25rem; font-size: 1rem; font-weight: 800; line-height: 1.2; }
.ds-sh__tile small { color: var(--sa-muted); font-size: 0.75rem; line-height: 1.3; }
.ds-sh__badge { position: absolute; top: 0.75rem; right: 0.75rem; min-width: 2.1rem; height: 1.5rem; padding: 0 0.55rem; border-radius: 999px; display: inline-flex; align-items: center; justify-content: center; font-size: 0.7rem; font-weight: 900; color: var(--sa-muted); background: rgb(255 255 255 / .06); }
.ds-sh__badge.is-on { background: var(--c); color: #0a1219; }
.ds-sh__badge.is-wait { animation: ds-skel 1.2s ease-in-out infinite; }
.ds-sh__opening { position: fixed; inset: 0; z-index: 60; flex-direction: column; gap: 0.7rem; padding: calc(env(safe-area-inset-top) + 5.5rem) 1rem 1rem; background: #0b1620; }
.ds-sh__opening i { display: block; height: 5.2rem; border-radius: 1.25rem; background: rgb(255 255 255 / .05); animation: ds-skel 1.2s ease-in-out infinite; }
.ds-sh__opening small { color: var(--sa-muted); text-align: center; }

/* Pick boxes (board 55): full-screen camera, next box on it, short messages, the list in a pull-up sheet */
.ds-sa__scan.is-pick .ds-sa__controls { bottom: calc(env(safe-area-inset-bottom) + 7.4rem); transition: bottom .25s; }
.ds-sa__scan.is-pick:has(.ds-pk__sheet2.is-open) .ds-sa__controls { bottom: calc(62dvh + 0.5rem); }
.ds-sa__scan.is-pick:has(.ds-pk__sheet2.is-open) .ds-sa__frame { top: 22%; }
.ds-pk__next { position: absolute; left: 1rem; top: calc(env(safe-area-inset-top) + 5.2rem); z-index: 3; max-width: calc(100% - 2rem); height: 1.9rem; padding: 0 0.8rem; border-radius: 999px; display: inline-flex; align-items: center; font-size: 0.8rem; font-weight: 800; color: #9ef0e6; background: rgb(46 196 182 / .22); backdrop-filter: blur(6px); white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
/* board 56: dark glass messages; only the title, the sign and the edge have the colour */
.ds-pk__msg { position: absolute; left: 1rem; right: 1rem; top: 46%; z-index: 6; display: flex; flex-direction: column; gap: 0.4rem; pointer-events: none; }
.ds-pk__msg > * { pointer-events: auto; }
.ds-sa .ds-pk__toast { --c: #5be3a8; display: flex; align-items: center; gap: 0.6rem; padding: 0.75rem 0.75rem 0.75rem 0.85rem; border-radius: 1.1rem; color: #fff; background: rgb(10 18 25 / .8); -webkit-backdrop-filter: blur(14px) saturate(140%); backdrop-filter: blur(14px) saturate(140%); box-shadow: inset 3px 0 0 var(--c), inset 0 0 0 1px rgb(255 255 255 / .08), 0 16px 30px -18px rgb(0 0 0 / .55); }
.ds-sa .ds-pk__toast.is-warn { --c: #ffd24d; color: #fff; }
.ds-sa .ds-pk__toast.is-bad { --c: #ff8a80; color: #fff; }
.ds-sa .ds-pk__toast.is-ok { color: #fff; }
.ds-pk__sign { width: 2.2rem; height: 2.2rem; flex: none; border-radius: 50%; display: grid; place-items: center; background: var(--c); color: #0a1219; font-weight: 900; font-size: 1.05rem; }
.ds-pk__words { flex: 1; min-width: 0; display: flex; flex-direction: column; gap: 2px; }
.ds-pk__words b { font-size: 1.06rem; font-weight: 900; color: var(--c); }
.ds-pk__words small { font-size: 0.8rem; font-weight: 600; color: rgb(255 255 255 / .92); }
.ds-pk__undo2 { flex: none; height: 2.2rem; padding: 0 0.75rem; border-radius: 0.65rem; background: rgb(255 255 255 / .92); color: #0a1219; font-weight: 800; font-size: 0.8rem; }
.ds-pk__ok { flex: none; height: 2.2rem; padding: 0 0.9rem; border-radius: 0.65rem; background: var(--c); color: #0a1219; font-weight: 900; font-size: 0.85rem; }
.ds-pk__after { align-self: center; display: flex; align-items: center; gap: 0.5rem; }
.ds-pk__after small { color: #fff; font-size: 0.7rem; font-weight: 800; text-shadow: 0 1px 2px rgb(0 0 0 / .6); }
.ds-pk__after button { height: 1.6rem; padding: 0 0.6rem; border-radius: 999px; background: rgb(10 18 25 / .75); color: #fff; font-size: 0.7rem; font-weight: 800; }
.ds-pk__timer { width: 3.5rem; height: 4px; border-radius: 9px; background: rgb(255 255 255 / .25); overflow: hidden; }
.ds-pk__timer i { display: block; height: 100%; background: #5be3a8; transition: width .25s linear; }
.ds-pk__last { position: fixed; left: 1rem; top: calc(env(safe-area-inset-top) + 7.6rem); display: inline-flex; align-items: center; gap: 0.5rem; height: 2rem; padding: 0 0.3rem 0 0.8rem; border-radius: 999px; background: rgb(10 18 25 / .8); box-shadow: inset 0 0 0 1px rgb(91 227 168 / .5); color: #5be3a8; font-size: 0.78rem; }
.ds-pk__last button { height: 1.5rem; padding: 0 0.6rem; border-radius: 999px; background: rgb(255 255 255 / .9); color: #0a1219; font-weight: 800; font-size: 0.72rem; }
.ds-pk__sheet2 { position: fixed; left: 0; right: 0; bottom: 0; z-index: 5; display: flex; flex-direction: column; max-height: 62dvh; padding-bottom: env(safe-area-inset-bottom); border-radius: 1.5rem 1.5rem 0 0; background: #0f1d27; box-shadow: 0 -16px 40px rgb(0 0 0 / .45); }
.ds-pk__sheet2.is-open { height: 62dvh; }
.ds-pk__peek { display: flex; flex-direction: column; gap: 0.5rem; width: 100%; padding: 0.5rem 1rem 0.8rem; text-align: left; color: #fff; }
.ds-pk__peek .ds-sa__grab { align-self: center; }
.ds-pk__peekrow { display: flex; align-items: center; gap: 0.6rem; }
.ds-pk__peekrow > span { flex: 1; min-width: 0; display: flex; flex-direction: column; gap: 1px; }
.ds-pk__peekrow b { font-size: 0.95rem; font-weight: 800; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
.ds-pk__peekrow small { color: #9fb0bc; font-size: 0.8rem; }
.ds-pk__peekrow em { flex: none; font-style: normal; height: 2rem; padding: 0 0.8rem; border-radius: 999px; background: rgb(255 255 255 / .1); display: inline-flex; align-items: center; font-weight: 800; font-size: 0.82rem; }
.ds-pk__peek .ds-pk__bar i { background: #2ec4b6; }
.ds-pk__goload { margin: 0 1rem 0.8rem; }
.ds-pk__sheet2 .ds-pk__list { flex: 1; overflow-y: auto; padding: 0.2rem 1rem 1rem; }
@media (min-width: 700px) { .ds-pk__sheet2 { left: 50%; right: auto; width: 34rem; transform: translateX(-50%); } }
.ds-sa__scan.is-pick:has(.ds-pk__sheet2.is-open) .ds-sa__type, .ds-sa__scan.is-pick:has(.ds-pk__sheet2.is-open) .ds-cx__cam { display: none; }
.ds-sa__scan.is-pick:has(.ds-pk__sheet2.is-open) .ds-sa__frame { top: 17%; transform: translate(-50%, -50%) scale(.85); }
.ds-sa__scan.is-pick:has(.ds-pk__sheet2.is-open) .ds-pk__msg { top: 5.4rem; }
.ds-sa__scan.is-pick:has(.ds-pk__sheet2.is-open) .ds-pk__next { display: none; }

/* Same number on two boxes (board 57): pick the receiver */
.ds-which { gap: 0.6rem; }
.ds-which__head { display: flex; align-items: center; gap: 0.6rem; }
.ds-which__head > span:first-child { width: 2.3rem; height: 2.3rem; flex: none; border-radius: 50%; display: grid; place-items: center; background: #ffd24d; color: #0a1219; font-weight: 900; }
.ds-which__head > span:last-child { display: flex; flex-direction: column; gap: 2px; }
.ds-which__head strong { color: #ffd24d; font-size: 1.05rem; }
.ds-which__head small { color: #c8d3dc; font-size: 0.82rem; }
.ds-which__opt { display: flex; align-items: center; gap: 0.75rem; width: 100%; padding: 0.85rem 0.95rem; border-radius: 1rem; text-align: left; color: #fff; background: rgb(255 255 255 / .06); box-shadow: inset 0 0 0 1px rgb(255 255 255 / .1); }
.ds-which__opt:active { transform: scale(.98); }
.ds-which__opt > span { flex: 1; min-width: 0; display: flex; flex-direction: column; gap: 2px; }
.ds-which__opt strong { font-size: 1.3rem; font-weight: 800; letter-spacing: -0.01em; }
.ds-which__opt small { color: #c8d3dc; font-size: 0.82rem; }
.ds-which__opt em { font-style: normal; color: #8fa2b0; font-size: 0.75rem; }
.ds-which__opt > b { color: #9fb0bc; font-size: 1.4rem; }
.ds-ws__same { margin: 0.4rem 0 0.2rem; padding: 0.45rem 0.7rem; border-radius: 0.6rem; background: #fff6db; color: #7a5300; font-weight: 700; font-size: 0.85rem; }
.dark .ds-ws__same { background: rgb(255 210 77 / .14); color: #ffd24d; }
.ds-ws__result + .ds-ws__result { margin-top: 0.45rem; }
/* Search Invoices: delivered rows greyed, shared numbers flagged (board 57) */
.fi-ta-row.ds-row-delivered > td { opacity: .5; }
.fi-ta-row.ds-row-delivered:hover > td { opacity: .8; }
.ds-same-no .fi-ta-text-description, .ds-same-no p:last-child { color: #b45309 !important; font-weight: 700; }

/* Which one? on a desk scanner (board 58) */
.ds-which-desk { display: flex; flex-direction: column; gap: 0.7rem; padding: 1rem; margin-bottom: 0.75rem; border-radius: 1rem; background: #fff8e1; box-shadow: inset 0 0 0 1px #f3d37a; }
.dark .ds-which-desk { background: rgb(255 210 77 / .08); box-shadow: inset 0 0 0 1px rgb(255 210 77 / .3); }
.ds-which-desk__head { display: flex; align-items: center; gap: 0.6rem; }
.ds-which-desk__head > span:first-child { width: 2rem; height: 2rem; flex: none; border-radius: 50%; display: grid; place-items: center; background: #ffd24d; color: #0a1219; font-weight: 900; }
.ds-which-desk__head > span:last-child { display: flex; flex-direction: column; }
.ds-which-desk__head strong { font-size: 1rem; }
.ds-which-desk__head small, .ds-which-desk__hint { color: #6b7b88; font-size: 0.8rem; }
.ds-which-desk__grid { display: grid; grid-template-columns: repeat(auto-fit, minmax(14rem, 1fr)); gap: 0.6rem; }
.ds-which-desk__opt { position: relative; display: flex; flex-direction: column; gap: 2px; padding: 0.8rem 0.9rem 0.8rem 2.6rem; border-radius: 0.8rem; text-align: left; background: #fff; box-shadow: 0 1px 0 #e3e8ec, 0 8px 20px -16px rgb(14 36 51 / .4); }
.dark .ds-which-desk__opt { background: rgb(255 255 255 / .05); }
.ds-which-desk__opt:hover { box-shadow: inset 0 0 0 2px #f6be00; }
.ds-which-desk__opt kbd { position: absolute; left: 0.8rem; top: 0.85rem; width: 1.3rem; height: 1.3rem; border-radius: 0.35rem; display: grid; place-items: center; font-size: 0.75rem; font-weight: 800; background: #0e2433; color: #fff; }
.ds-which-desk__opt strong { font-size: 1.1rem; }
.ds-which-desk__opt small { color: #33424e; font-size: 0.82rem; }
.ds-which-desk__opt em { font-style: normal; color: #6b7b88; font-size: 0.75rem; }
.ds-sa .ds-which { z-index: 60; }
.ds-which__of { display: inline-block; margin-left: 0.35rem; padding: 0 0.45rem; border-radius: 999px; background: #ffd24d; color: #0a1219; font-weight: 800; font-size: 0.72rem; }

/* Users and Crew (board 59/60) */
.ds-us__person { display: flex; align-items: center; gap: 0.7rem; min-width: 14rem; }
.ds-us__av { width: 2.4rem; height: 2.4rem; flex: none; border-radius: 50%; display: grid; place-items: center; font-weight: 800; font-size: 0.8rem; color: #fff; object-fit: cover; }
.ds-us__who { display: flex; flex-direction: column; gap: 1px; min-width: 0; }
.ds-us__who > span { display: flex; align-items: center; gap: 0.4rem; }
.ds-us__who b { font-size: 0.92rem; color: #0e2433; }
.dark .ds-us__who b { color: #fff; }
.ds-us__who small { color: #6b7b88; font-size: 0.78rem; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; max-width: 18rem; }
.ds-us__admin { font-style: normal; font-size: 0.68rem; font-weight: 800; padding: 1px 7px; border-radius: 999px; background: #0e2433; color: #f6be00; }
.ds-us__works { display: flex; flex-direction: column; align-items: flex-start; gap: 3px; }
.ds-us__chip { font-size: 0.72rem; font-weight: 800; padding: 2px 9px; border-radius: 999px; white-space: nowrap; }
.ds-us__works small { color: #51616d; font-size: 0.78rem; }
.ds-us__status { display: inline-flex; align-items: center; gap: 0.4rem; font-size: 0.82rem; font-weight: 700; color: #17895e; }
.ds-us__status i { width: 0.5rem; height: 0.5rem; border-radius: 50%; background: currentColor; }
.ds-us__status.is-off { color: #9aa7b1; }
.fi-ta-row.ds-us__off > td { opacity: .6; }
.ds-us__noapp { display: block; padding: 0.5rem 0.75rem; border-radius: 0.6rem; background: #fff6db; color: #7a5300; font-weight: 700; font-size: 0.82rem; }
.ds-us__panels .fi-fo-toggle-buttons-btn, .ds-us__chips .fi-fo-toggle-buttons-btn { border-radius: 999px; }
.ds-us__av.is-sm { width: 1.8rem; height: 1.8rem; font-size: 0.68rem; }
.ds-cr { display: flex; flex-direction: column; gap: 1rem; }
.ds-cr__top { display: flex; align-items: center; gap: 0.75rem; flex-wrap: wrap; }
.ds-cr__sum { color: #6b7b88; margin-right: auto; }
.ds-cr__tabs { display: flex; gap: 4px; padding: 4px; border-radius: 0.8rem; background: #e9eef2; }
.dark .ds-cr__tabs { background: rgb(255 255 255 / .06); }
.ds-cr__tabs button { height: 2.1rem; padding: 0 0.9rem; border-radius: 0.6rem; font-weight: 800; font-size: 0.85rem; color: #51616d; }
.ds-cr__tabs button.is-on { background: #fff; color: #0e2433; box-shadow: 0 1px 3px rgb(14 36 51 / .15); }
.ds-cr__grid { display: grid; grid-template-columns: repeat(auto-fill, minmax(19rem, 1fr)); gap: 0.9rem; align-items: start; }
.ds-cr__truck { display: flex; flex-direction: column; gap: 0.6rem; padding: 1rem; border-radius: 1.1rem; background: #fff; box-shadow: 0 0 0 1px #e6ebef, 0 14px 34px -28px rgb(14 36 51 / .4); }
.dark .ds-cr__truck, .dark .ds-cr__list { background: rgb(255 255 255 / .04); box-shadow: 0 0 0 1px rgb(255 255 255 / .08); }
.ds-cr__truck header { display: flex; align-items: center; gap: 0.6rem; }
.ds-cr__truck header > span:nth-child(2) { flex: 1; display: flex; flex-direction: column; }
.ds-cr__truck header b { font-size: 1.05rem; }
.ds-cr__truck header small, .ds-cr__muted { color: #6b7b88; font-size: 0.8rem; }
.ds-cr__ico { width: 2.6rem; height: 2.6rem; border-radius: 0.75rem; background: #0e2433; display: grid; place-items: center; font-size: 1.2rem; }
.ds-cr__state { font-style: normal; font-size: 0.7rem; font-weight: 800; padding: 2px 9px; border-radius: 999px; background: #fff1c2; color: #7a5600; }
.ds-cr__state.is-ok { background: #e6f6ef; color: #17895e; }
.ds-cr__m { display: flex; align-items: center; gap: 0.6rem; padding: 0.5rem 0.6rem; border-radius: 0.75rem; background: #f6f8fa; }
.dark .ds-cr__m { background: rgb(255 255 255 / .05); }
.ds-cr__who { flex: 1; display: flex; flex-direction: column; text-align: left; min-width: 0; }
.ds-cr__who b { font-size: 0.88rem; }
.ds-cr__who small { color: #6b7b88; font-size: 0.76rem; }
.ds-cr__x { width: 1.75rem; height: 1.75rem; border-radius: 50%; background: #fff; color: #8a99a5; box-shadow: inset 0 0 0 1px #e1e7ec; }
.ds-cr__none { padding: 0.75rem; border-radius: 0.75rem; border: 1.5px dashed #d4dde3; color: #6b7b88; font-size: 0.82rem; text-align: center; }
.ds-cr__add { height: 2.4rem; border-radius: 0.65rem; background: #eef2f5; font-weight: 800; color: #0e2433; }
.ds-cr__add.is-on { background: #f6be00; color: #0a1219; }
.ds-cr__free { display: flex; flex-direction: column; gap: 0.35rem; padding: 0.6rem; border-radius: 0.75rem; background: #fff8e1; box-shadow: inset 0 0 0 1px #f3d37a; }
.ds-cr__free > small { font-weight: 800; color: #7a5600; }
.ds-cr__free button { display: flex; align-items: center; gap: 0.5rem; padding: 0.35rem 0.5rem; border-radius: 0.6rem; background: #fff; text-align: left; }
.ds-cr__free button b { flex: 1; font-size: 0.85rem; color: #0e2433; }
.ds-cr__free button i, .ds-cr__pos { font-style: normal; font-size: 0.7rem; font-weight: 800; padding: 2px 8px; border-radius: 999px; background: #eef2f5; color: #33424e; }
.ds-cr__pos.is-app { background: #fff1c2; color: #7a5600; }
.ds-cr__list { display: flex; flex-direction: column; border-radius: 1.1rem; background: #fff; box-shadow: 0 0 0 1px #e6ebef; overflow: hidden; }
.ds-cr__row { display: grid; grid-template-columns: 2.6rem 1.6fr 1fr 1fr 1fr 0.9fr 0.9fr; gap: 0.75rem; align-items: center; padding: 0.6rem 1rem; border-top: 1px solid #f0f3f6; text-align: left; font-size: 0.85rem; }
.ds-cr__row.is-head { font-size: 0.75rem; font-weight: 800; color: #6b7b88; background: #fafbfc; border-top: 0; }
.dark .ds-cr__row.is-head { background: transparent; }
.ds-cr__row:not(.is-head):hover { background: #fffbea; }
.ds-cr__row.is-off { opacity: .6; }
.ds-cr__row small { color: #6b7b88; }
.ds-cr__hint { color: #6b7b88; }
.ds-cr__where { display: block; padding: 0.6rem 0.75rem; border-radius: 0.75rem; background: #f1f6fb; color: #1d5fa8; font-weight: 700; font-size: 0.82rem; }
.ds-us__photo { width: 5.5rem !important; max-width: 5.5rem; } .ds-us__photo .filepond--root { width: 5.5rem !important; height: 5.5rem !important; } .ds-us__photo .filepond--drop-label { font-size: 0.65rem; }

/* Sea shipment trucks (board 62) */
.ds-sp__goes { display: inline-block; margin-top: 3px; font-style: normal; font-size: 0.72rem; font-weight: 800; padding: 1px 8px; border-radius: 999px; background: #e7f0fb; color: #1d5fa8; }
.ds-sp__goes.is-own { background: #fff1c2; color: #7a5600; }
.ds-sp__trucks { display: grid; grid-template-columns: repeat(auto-fill, minmax(18rem, 1fr)); gap: 0.75rem; }
.ds-sp__truck { display: flex; flex-direction: column; gap: 0.45rem; padding: 0.8rem; border-radius: 0.8rem; background: #f6f8fa; }
.dark .ds-sp__truck { background: rgb(255 255 255 / .05); }
.ds-sp__truckhead { display: flex; flex-direction: column; }
.ds-sp__truckhead b { font-size: 1rem; }
.ds-sp__truckhead small, .ds-sp__truckline span { color: #6b7b88; font-size: 0.8rem; }
.ds-sp__truckline { display: flex; justify-content: space-between; gap: 0.5rem; font-size: 0.82rem; }
.ds-sp__truckcost { display: flex; align-items: center; gap: 0.5rem; font-size: 0.8rem; color: #51616d; }
.ds-sp__truckcost input { width: 7rem; height: 2rem; border-radius: 0.5rem; border: 1px solid #d4dde3; padding: 0 0.5rem; background: #fff; }
.dark .ds-sp__truckcost input { background: transparent; }
.ds-roro { cursor: default; }
.ds-roro__btn { width: 100%; margin: 0.25rem 0 0.75rem; }
.ds-sp__goes { align-self: flex-start; }

/* Forwarders and ports (board 64) */
.ds-fw { display: flex; flex-direction: column; gap: 1rem; }
.ds-fw__top { display: flex; justify-content: space-between; align-items: center; gap: 1rem; }
.ds-fw__grid { display: grid; grid-template-columns: repeat(auto-fill, minmax(22rem, 1fr)); gap: 0.9rem; align-items: start; }
.ds-fw__card { display: flex; flex-direction: column; gap: 0.5rem; padding: 1rem; border-radius: 1rem; background: #fff; box-shadow: 0 0 0 1px #e6ebef, 0 14px 30px -26px rgb(14 36 51 / .45); }
.dark .ds-fw__card, .dark .ds-fw__port { background: rgb(255 255 255 / .04); box-shadow: 0 0 0 1px rgb(255 255 255 / .08); }
.ds-fw__card.is-off, .ds-fw__port.is-off { opacity: .6; }
.ds-fw__card header { display: flex; align-items: center; gap: 0.65rem; }
.ds-fw__card header > span:nth-child(2) { flex: 1; display: flex; flex-direction: column; }
.ds-fw__card header b { font-size: 1rem; }
.ds-fw__card small { color: #6b7b88; font-size: 0.78rem; }
.ds-fw__ini { width: 2.5rem; height: 2.5rem; border-radius: 0.7rem; display: grid; place-items: center; background: #e7f0fb; color: #1d5fa8; font-weight: 900; }
.ds-fw__state { font-style: normal; font-size: 0.7rem; font-weight: 800; padding: 2px 9px; border-radius: 999px; background: #eef2f5; color: #5b6b78; }
.ds-fw__state.is-on { background: #e6f6ef; color: #17895e; }
.ds-fw__branch { display: grid; grid-template-columns: 1fr auto; gap: 2px 0.6rem; padding: 0.55rem 0.7rem; border-radius: 0.7rem; background: #f6f8fa; }
.dark .ds-fw__branch { background: rgb(255 255 255 / .05); }
.ds-fw__branch b { font-size: 0.86rem; }
.ds-fw__branch small:nth-of-type(odd) { text-align: right; }
.ds-fw__card footer { display: flex; justify-content: space-between; align-items: center; }
.ds-fw__ports { display: grid; grid-template-columns: repeat(auto-fill, minmax(16rem, 1fr)); gap: 0.6rem; }
.ds-fw__port { display: flex; flex-direction: column; gap: 2px; padding: 0.75rem 0.9rem; border-radius: 0.8rem; background: #fff; box-shadow: 0 0 0 1px #e6ebef; text-align: left; }
.ds-fw__port small { color: #6b7b88; font-size: 0.78rem; }

/* Sea shipment page laid out as board 62 */
.ds-sv__head { display: flex; justify-content: space-between; align-items: flex-end; gap: 1rem; flex-wrap: wrap; }
.ds-sv__head > span:first-child { display: flex; flex-direction: column; gap: 2px; }
.ds-sv__head small { color: #6b7b88; font-weight: 700; font-size: 0.8rem; }
.ds-sv__head b { color: #33424e; font-weight: 600; font-size: 0.92rem; }
.dark .ds-sv__head b { color: #c8d3dc; }
.ds-sv__modes { display: flex; gap: 4px; padding: 4px; border-radius: 0.8rem; background: #e9eef2; }
.dark .ds-sv__modes { background: rgb(255 255 255 / .06); }
.ds-sv__modes button { height: 2.1rem; padding: 0 1rem; border-radius: 0.6rem; font-weight: 800; font-size: 0.88rem; color: #51616d; }
.ds-sv__modes button.is-on { background: #fff; color: #0e2433; box-shadow: 0 1px 3px rgb(14 36 51 / .15); }
.ds-sv__modes button:disabled:not(.is-on) { opacity: .5; cursor: not-allowed; }
.ds-sv__facts { display: grid; grid-template-columns: repeat(4, minmax(0, 1fr)); gap: 0.6rem; }
.ds-sv__facts > span { display: flex; flex-direction: column; gap: 3px; padding: 0.55rem 0.7rem; border-radius: 0.6rem; background: #f6f8fa; }
.dark .ds-sv__facts > span, .dark .ds-sv__trip { background: rgb(255 255 255 / .05); }
.ds-sv__facts small, .ds-sv__lbl { color: #51616d; font-size: 0.75rem; font-weight: 700; }
.ds-sv__grid { display: grid; grid-template-columns: 1fr 1.15fr; gap: 1rem; align-items: start; }
@media (max-width: 1100px) { .ds-sv__grid, .ds-sv__facts { grid-template-columns: 1fr 1fr; } }
.ds-sp__box h3 small { font-weight: 600; color: #6b7b88; font-size: 0.78rem; margin-left: 0.4rem; }
.ds-sp__box h3 .ds-fu__link { float: right; font-size: 0.82rem; }
.ds-sv__trip { display: grid; grid-template-columns: 1fr auto; gap: 2px 0.75rem; padding: 0.65rem 0.8rem; border-radius: 0.75rem; background: #f6f8fa; }
.ds-sv__trip > small:first-of-type { color: #6b7b88; font-size: 0.78rem; }
.ds-sv__goes { text-align: right; font-weight: 800; color: #1d5fa8; font-size: 0.78rem; }
.ds-sv__goes.is-own { color: #7a5600; }
.ds-sv__tripacts { grid-column: 1 / -1; display: flex; gap: 0.8rem; }
.ds-sv__add2 { float: right; height: 2rem; padding: 0 0.8rem; border-radius: 0.55rem; background: #eef2f5; font-weight: 800; font-size: 0.82rem; color: #0e2433; }
.ds-sv__second { display: flex; flex-direction: column; gap: 0.4rem; padding: 0.7rem; border-radius: 0.75rem; background: #fff8e1; box-shadow: inset 0 0 0 1px #f3d37a; }
.ds-sv__second small { font-weight: 800; color: #7a5600; }
.ds-sv__secrow { display: flex; align-items: center; gap: 0.5rem; }
.ds-sv__secrow b { flex: 1; font-size: 0.85rem; color: #0e2433; }
.ds-sv__secrow select { height: 2rem; border-radius: 0.5rem; border: 1px solid #d4dde3; padding: 0 0.5rem; background: #fff; }
.ds-sv__tstate { margin-left: auto; font-style: normal; font-size: 0.7rem; font-weight: 800; padding: 2px 9px; border-radius: 999px; background: #fff1c2; color: #7a5600; align-self: flex-start; }
.ds-sv__tstate.is-ok { background: #e6f6ef; color: #17895e; }
.ds-sp__truckhead { flex-direction: row !important; flex-wrap: wrap; align-items: baseline; gap: 0 0.5rem; }
.ds-sp__truckhead small { flex-basis: 100%; order: 3; }
.ds-sv__tbar { height: 0.45rem; border-radius: 9px; background: #e3e8ec; overflow: hidden; }
.ds-sv__tbar i { display: block; height: 100%; background: #17895e; }
.ds-sv__split { display: grid; grid-template-columns: 1fr 1fr; gap: 0.5rem; }
.ds-sv__split > span { display: flex; justify-content: space-between; padding: 0.55rem 0.75rem; border-radius: 0.6rem; background: #f6f8fa; font-size: 0.88rem; }
.dark .ds-sv__split > span { background: rgb(255 255 255 / .05); }
.ds-sv__chips { display: flex; flex-wrap: wrap; gap: 0.4rem; }
.ds-sv__chips button, .ds-sv__chipadd { height: 2.1rem; padding: 0 0.85rem; border-radius: 999px; font-weight: 800; font-size: 0.85rem; background: #f6f8fa; box-shadow: inset 0 0 0 1px #e1e7ec; color: #0e2433; display: inline-flex; align-items: center; }
.ds-sv__chips button.is-on { background: #fff8e1; box-shadow: inset 0 0 0 2px #f6be00; }
.ds-sv__chipadd { color: #51616d; background: transparent; box-shadow: inset 0 0 0 1px #d4dde3; }
.ds-sv__row { display: flex; justify-content: space-between; align-items: center; }
.ds-sv__sees { padding: 0.6rem 0.75rem; border-radius: 0.6rem; background: #f1f6fb; color: #1d5fa8; font-weight: 700; font-size: 0.82rem; margin: 0; }

/* Partner hub · Incoming shipments (board 63) */
.ds-hi { display: flex; flex-direction: column; gap: 0.9rem; }
.ds-hi__top { display: flex; justify-content: space-between; align-items: center; gap: 1rem; flex-wrap: wrap; }
.ds-hi__top small { color: #6b7b88; margin-left: 2px; }
.ds-hi__card { display: flex; flex-direction: column; gap: 0.75rem; padding: 1rem 1.1rem; border-radius: 1rem; background: #fff; box-shadow: 0 0 0 1px #e6ebef, 0 14px 30px -26px rgb(14 36 51 / .45); }
.dark .ds-hi__card { background: rgb(255 255 255 / .04); box-shadow: 0 0 0 1px rgb(255 255 255 / .08); }
.ds-hi__card header { display: flex; align-items: center; gap: 0.75rem; }
.ds-hi__card header > span:last-child { display: flex; flex-direction: column; gap: 2px; }
.ds-hi__card header small { color: #6b7b88; font-size: 0.8rem; }
.ds-hi__ico { width: 2.75rem; height: 2.75rem; border-radius: 0.75rem; background: #0e2433; display: grid; place-items: center; font-size: 1.25rem; }
.ds-hi__t { display: flex; align-items: center; gap: 0.5rem; }
.ds-hi__t b { font-size: 1.05rem; }
.ds-hi__tag { font-style: normal; font-size: 0.7rem; font-weight: 800; padding: 2px 9px; border-radius: 999px; background: #e7f0fb; color: #1d5fa8; }
.ds-hi__tag.is-roro { background: #fff1c2; color: #7a5600; }
.ds-hi__tag.is-lcl { background: #f1eafb; color: #7a4fb0; }
.ds-hi__facts { display: grid; grid-template-columns: repeat(4, minmax(0, 1fr)); gap: 0.6rem; padding: 0.6rem 0.75rem; border-radius: 0.75rem; background: #f6f8fa; }
.dark .ds-hi__facts { background: rgb(255 255 255 / .05); }
.ds-hi__facts > span { display: flex; flex-direction: column; gap: 2px; min-width: 0; }
.ds-hi__facts small { color: #6b7b88; font-size: 0.72rem; font-weight: 700; }
.ds-hi__facts b { font-size: 0.86rem; overflow-wrap: anywhere; }
.ds-hi__steps { display: flex; align-items: center; gap: 0.4rem; flex-wrap: wrap; }
.ds-hi__steps > span { display: flex; align-items: center; gap: 0.4rem; font-size: 0.8rem; font-weight: 600; color: #8a99a5; }
.ds-hi__steps > span i { width: 1.4rem; height: 1.4rem; border-radius: 50%; display: grid; place-items: center; font-style: normal; font-size: 0.7rem; font-weight: 900; color: #fff; background: #b8c3cc; }
.ds-hi__steps > span.is-done { color: #0e2433; }
.ds-hi__steps > span.is-done i { background: #17895e; }
.ds-hi__steps > span.is-now { color: #0e2433; font-weight: 800; }
.ds-hi__steps > span.is-now i { background: #0e2433; }
.dark .ds-hi__steps > span.is-done, .dark .ds-hi__steps > span.is-now { color: #fff; }
.ds-hi__steps em { flex: 1; min-width: 0.9rem; height: 2px; background: #e1e7ec; }
.ds-hi__steps em.is-done { background: #17895e; }
.ds-hi__todo { display: flex; align-items: center; gap: 0.6rem; flex-wrap: wrap; padding: 0.65rem 0.8rem; border-radius: 0.75rem; background: #fff8e1; box-shadow: inset 0 0 0 1px #f3d37a; }
.ds-hi__todo > span { flex: 1; min-width: 14rem; font-size: 0.85rem; color: #5a4300; }
.ds-hi__btn { height: 2.25rem; padding: 0 0.9rem; border-radius: 0.6rem; background: #eef2f5; color: #0e2433; font-weight: 800; font-size: 0.85rem; display: inline-flex; align-items: center; }
.ds-hi__btn.is-primary { background: #f6be00; color: #0a1219; }
@media (max-width: 900px) { .ds-hi__facts { grid-template-columns: 1fr 1fr; } }
.ds-hc { display: flex; flex-wrap: wrap; gap: 0.35rem; margin: 0 0 0.4rem; }
.ds-hc span { padding: 0.25rem 0.6rem; border-radius: 999px; background: rgb(255 255 255 / .1); color: #dbe5ec; font-size: 0.78rem; font-weight: 700; }
.ds-hc span b { color: #fff; margin-left: 2px; }
.ds-hc span.is-done { background: rgb(91 227 168 / .18); color: #5be3a8; }
.ds-ld__spot.is-sea { background: #ffd24d; color: #0a1219; }
.ds-ld__spot.is-sea span { color: #3a2e00; }
.ds-sea { display: flex; flex-direction: column; gap: 0.45rem; padding: 1rem; border-radius: 1.2rem; background: rgb(255 255 255 / .06); box-shadow: inset 0 0 0 1px rgb(255 255 255 / .1); margin-bottom: 0.75rem; }
.ds-sea > small { color: #9fb0bc; font-weight: 700; }
.ds-sea > b { font-size: 1.25rem; color: #fff; }
.ds-sea__hubs { display: flex; flex-wrap: wrap; gap: 0.35rem; }
.ds-sea__hubs i { font-style: normal; font-size: 0.75rem; font-weight: 800; padding: 2px 9px; border-radius: 999px; background: rgb(140 196 255 / .16); color: #8cc4ff; }
.ds-sea__btn { display: flex; align-items: center; justify-content: center; text-decoration: none; }
.ds-sv__hint { display: flex; justify-content: space-between; align-items: center; gap: 0.75rem; padding: 0.6rem 0.8rem; border-radius: 0.7rem; background: #fff6db; color: #7a5300; font-weight: 700; font-size: 0.85rem; margin: 0; }
.dark .ds-sv__hint { background: rgb(255 210 77 / .12); color: #ffd24d; }

/* Part 39 · Transfers to warehouses: manual with space bar + Ask the AI */
.ds-tx { display: flex; flex-direction: column; gap: 0.9rem; }
.ds-tx__tools { display: flex; align-items: center; gap: 0.5rem; flex-wrap: wrap; }
.ds-tx__tools > small { color: #6b7b88; }
.ds-tx__ask { height: 2.6rem; padding: 0 1rem; border-radius: 0.7rem; font-weight: 800; display: inline-flex; align-items: center; gap: 0.5rem; background: #7a4fb0; color: #fff; }
.ds-tx__ask.is-back { background: #eef2f5; color: #0e2433; }
.ds-tx__ask:disabled { opacity: .5; cursor: not-allowed; }
.ds-tx__note, .ds-tx__ai { display: flex; gap: 0.6rem; align-items: center; padding: 0.65rem 0.9rem; border-radius: 0.75rem; background: #eef2f5; color: #33424e; font-size: 0.88rem; }
.ds-tx__note > span, .ds-tx__ai > span { flex: 1; }
.ds-tx__ai { background: #f1eafb; color: #4c2f7a; }
.ds-tx__ai small { color: #7a4fb0; }
.dark .ds-tx__note { background: rgb(255 255 255 / .06); color: inherit; }
.dark .ds-tx__ai { background: rgb(122 79 176 / .2); color: #e2d4f6; }
.ds-tx__grid { display: grid; grid-template-columns: repeat(auto-fill, minmax(22rem, 1fr)); gap: 0.9rem; align-items: start; }
.ds-tx__card { display: flex; flex-direction: column; gap: 0.55rem; padding: 0.9rem 1rem; }
.ds-tx__head { display: flex; justify-content: space-between; align-items: center; gap: 0.5rem; font-size: 1rem; }
.ds-tx__row { display: flex; justify-content: space-between; gap: 0.5rem; font-size: 0.85rem; padding: 0.35rem 0; border-top: 1px solid #f0f3f6; }
.ds-tx__row small { color: #6b7b88; }
.dark .ds-tx__row { border-color: rgb(255 255 255 / .08); }
.ds-tx__lbl { color: #6b7b88; font-weight: 700; }
.ds-tx__space { display: flex; justify-content: space-between; font-size: 0.82rem; }
.ds-tx__ok { color: #17895e; }
.ds-tx__bad { color: #c8372d; }
.ds-tx__why { color: #4c2f7a; }
.dark .ds-tx__why { color: #cdb6ef; }
.ds-tx__pill { font-size: 0.75rem; font-weight: 800; padding: 0.2rem 0.6rem; border-radius: 999px; background: #e7f0fb; color: #1d5fa8; white-space: nowrap; }
.ds-tx__pill.is-over { background: #fdecea; color: #c8372d; }
.ds-tx__pill.is-made { background: #e6f6ef; color: #17895e; }
.ds-tx__go { height: 2.6rem; border-radius: 0.7rem; font-weight: 800; background: #0e2433; color: #fff; }
.ds-tx__go.is-warn { background: #fff1c7; color: #7a5600; }
.ds-tx__go.is-off { background: #eef2f5; color: #8a99a5; cursor: not-allowed; }
.ds-tx__go.is-made { background: #e6f6ef; color: #17895e; }
.ds-tx__go:disabled:not(.is-made):not(.is-off) { opacity: .5; }
.ds-tx__only { border-radius: 1rem; border: 2px dashed #d5dde3; padding: 1.1rem; display: flex; flex-direction: column; gap: 0.35rem; justify-content: center; color: #6b7b88; font-size: 0.88rem; }
.ds-tx__only b { color: #33424e; }
.dark .ds-tx__only { border-color: rgb(255 255 255 / .15); }
.dark .ds-tx__only b { color: inherit; }
.ds-tx__later { display: flex; gap: 0.75rem; align-items: center; padding: 0.75rem 1rem; flex-wrap: wrap; }
.ds-tx__later small { flex: 1; color: #6b7b88; }
.ds-tx__all { height: 2.5rem; padding: 0 1rem; border-radius: 0.7rem; font-weight: 800; background: #f6be00; color: #0e2433; }
.ds-tx__all:disabled { background: #e6f6ef; color: #17895e; }
.ds-tx__rules { color: #6b7b88; }
.ds-tx__tools .ds-wc__sel { height: 2.6rem; background: #fff; color: #0e2433; }
.dark .ds-tx__tools .ds-wc__sel { background: rgb(255 255 255 / .06); color: inherit; }
.ds-tx__head b:first-child { flex: 1; }
.ds-tx__head > b:last-child { font-size: 0.85rem; text-align: right; }
.ds-tx .ds-tx__later { flex-direction: row; text-align: left; justify-content: flex-start; }

/* Part 40 · Settings → Photo storage (board 66) */
.ds-pst { display: flex; flex-direction: column; gap: 0.9rem; }
.ds-pst__title { display: flex; flex-direction: column; gap: 0.2rem; }
.ds-pst__title h1 { font-size: 1.65rem; font-weight: 800; }
.ds-pst__title small, .ds-pst__mute { color: #6b7b88; }
.ds-pst__card { background: #fff; border-radius: 1rem; box-shadow: 0 0 0 1px #e6ebef, 0 14px 30px -26px rgb(14 36 51 / .45); padding: 1rem 1.1rem; display: flex; flex-direction: column; gap: 0.65rem; min-width: 0; }
.dark .ds-pst__card { background: rgb(255 255 255 / .04); box-shadow: 0 0 0 1px rgb(255 255 255 / .08); }
.ds-pst__card.is-off { opacity: .6; }
.ds-pst__row { display: flex; justify-content: space-between; align-items: center; gap: 0.75rem; flex-wrap: wrap; }
.ds-pst__col { display: flex; flex-direction: column; gap: 0.15rem; min-width: 0; flex: 1; }
.ds-pst__h { font-size: 1rem; font-weight: 800; }
.ds-pst__h2 { font-size: 1.2rem; font-weight: 800; }
.ds-pst__lbl { font-size: 0.75rem; font-weight: 700; color: #6b7b88; }
.ds-pst__grid4 { display: grid; grid-template-columns: repeat(4, minmax(0, 1fr)); gap: 0.5rem; }
.ds-pst__grid3 { display: grid; grid-template-columns: repeat(3, minmax(0, 1fr)); gap: 0.5rem; }
.ds-pst__two { display: grid; grid-template-columns: repeat(2, minmax(0, 1fr)); gap: 0.9rem; }
.ds-pst__two.is-tight { gap: 0.4rem; }
@media (max-width: 900px) { .ds-pst__grid4, .ds-pst__grid3, .ds-pst__two { grid-template-columns: 1fr; } }
.ds-pst__chk { padding: 0.6rem 0.75rem; border-radius: 0.75rem; background: #fdecea; display: flex; flex-direction: column; gap: 0.15rem; }
.ds-pst__chk b { color: #c8372d; }
.ds-pst__chk small { color: #33424e; }
.ds-pst__chk.is-ok { background: #e6f6ef; }
.ds-pst__chk.is-ok b { color: #17895e; }
.dark .ds-pst__chk small { color: inherit; }
.ds-pst__tabs { display: flex; gap: 0.35rem; padding: 0.25rem; border-radius: 0.75rem; background: #e8edf1; align-self: flex-start; flex-wrap: wrap; }
.dark .ds-pst__tabs { background: rgb(255 255 255 / .06); }
.ds-pst__tabs button { height: 2.4rem; padding: 0 1rem; border-radius: 0.55rem; font-weight: 800; font-size: 0.9rem; }
.ds-pst__tabs button.is-on { background: #fff; box-shadow: 0 1px 3px rgb(14 36 51 / .15); color: #0e2433; }
.ds-pst__go, .ds-pst__btn { height: 2.5rem; padding: 0 1rem; border-radius: 0.65rem; font-weight: 800; white-space: nowrap; display: inline-flex; align-items: center; justify-content: center; }
.ds-pst__go { background: #0e2433; color: #fff; }
.ds-pst__go.is-yellow { background: #f6be00; color: #0e2433; height: 2.9rem; padding: 0 1.25rem; }
.ds-pst__go.is-blue { background: #1d5fa8; }
.ds-pst__go.is-purple { background: #7a4fb0; }
.ds-pst__go.is-redbg { background: #c8372d; }
.ds-pst__btn { background: #eef2f5; color: #0e2433; }
.ds-pst__btn.is-red { background: #fdecea; color: #c8372d; }
.ds-pst__go:disabled, .ds-pst__btn:disabled { opacity: .45; cursor: not-allowed; }
.ds-pst__acts { display: flex; gap: 0.5rem; align-items: center; flex-wrap: wrap; }
.ds-pst__pill { font-size: 0.72rem; font-weight: 800; padding: 0.2rem 0.6rem; border-radius: 999px; background: #eef2f5; color: #6b7b88; white-space: nowrap; justify-self: start; }
.ds-pst__pill.is-ok { background: #e6f6ef; color: #17895e; }
.ds-pst__pill.is-warn { background: #fff8e1; color: #a35a00; }
.ds-pst__pill.is-blue { background: #e7f0fb; color: #1d5fa8; }
.ds-pst__where { display: flex; gap: 0.5rem; flex-wrap: wrap; }
.ds-pst__where button { flex: 1; min-width: 12rem; min-height: 4rem; padding: 0.6rem 0.9rem; border-radius: 0.75rem; text-align: left; background: #f6f8fa; box-shadow: inset 0 0 0 1px #e1e7ec; display: flex; flex-direction: column; gap: 0.15rem; }
.ds-pst__where button small { color: #6b7b88; }
.ds-pst__where button.is-on { background: #fff8e1; box-shadow: inset 0 0 0 2px #f6be00; }
.ds-pst__where button:disabled { opacity: .5; cursor: not-allowed; }
.dark .ds-pst__where button { background: rgb(255 255 255 / .05); }
.ds-pst__chips { display: flex; gap: 0.35rem; align-items: center; flex-wrap: wrap; }
.ds-pst__chips button, .ds-pst__chip { height: 2rem; padding: 0 0.75rem; border-radius: 999px; font-size: 0.8rem; font-weight: 800; background: #f6f8fa; box-shadow: inset 0 0 0 1px #e1e7ec; }
.ds-pst__chips button.is-on, .ds-pst__chip.is-on { background: #fff8e1; box-shadow: inset 0 0 0 2px #f6be00; }
.ds-pst__fields { display: grid; grid-template-columns: repeat(2, minmax(0, 1fr)); gap: 0.6rem; }
.ds-pst__fields label, .ds-pst__fields > span { display: flex; flex-direction: column; gap: 0.25rem; min-width: 0; }
.ds-pst__fields input, .ds-pst__inp { height: 2.4rem; border-radius: 0.55rem; background: #f6f8fa; border: 0; box-shadow: inset 0 0 0 1px #e1e7ec; padding: 0 0.7rem; font-family: ui-monospace, monospace; font-size: 0.85rem; min-width: 0; }
.ds-pst__inp { flex: 1; min-width: 14rem; }
.ds-pst__inp.is-short { flex: 0 1 14rem; min-width: 10rem; font-family: inherit; }
.dark .ds-pst__fields input, .dark .ds-pst__inp { background: rgb(255 255 255 / .06); color: inherit; }
.ds-pst__in { min-height: 2.4rem; border-radius: 0.55rem; background: #f6f8fa; box-shadow: inset 0 0 0 1px #e1e7ec; display: flex; align-items: center; padding: 0 0.7rem; font-family: ui-monospace, monospace; font-size: 0.85rem; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.dark .ds-pst__in { background: rgb(255 255 255 / .06); }
.ds-pst__res { font-weight: 700; color: #6b7b88; }
.ds-pst__res.is-ok, .ds-pst__ok { color: #17895e; }
.ds-pst__res.is-bad, .ds-pst__bad { color: #c8372d; }
.ds-pst__warn, .ds-pst__mute.is-warn { color: #a35a00; }
.ds-pst__stat { padding: 0.6rem 0.75rem; border-radius: 0.75rem; background: #f6f8fa; display: flex; flex-direction: column; gap: 0.1rem; }
.ds-pst__stat > b:first-child { font-size: 1.35rem; }
.ds-pst__stat .ds-pst__sm { font-size: 0.85rem; }
.ds-pst__stat.is-ok { background: #e6f6ef; } .ds-pst__stat.is-ok > b:first-child { color: #17895e; }
.ds-pst__stat.is-warn { background: #fff8e1; } .ds-pst__stat.is-warn > b:first-child { color: #a35a00; }
.ds-pst__stat.is-bad { background: #fdecea; } .ds-pst__stat.is-bad > b:first-child { color: #c8372d; }
.dark .ds-pst__stat { background: rgb(255 255 255 / .05); }
.ds-pst__bar { height: 0.5rem; border-radius: 9px; background: #edf1f4; overflow: hidden; display: block; }
.ds-pst__bar i { display: block; height: 100%; background: #17895e; transition: width .4s; }
.ds-pst__bar.is-blue i { background: #1d5fa8; } .ds-pst__bar.is-purple i { background: #7a4fb0; }
.ds-pst__bar.is-dark { background: rgb(255 255 255 / .12); } .ds-pst__bar.is-dark i { background: #f6be00; }
.ds-pst__mv { display: grid; grid-template-columns: 13rem 1fr auto; gap: 0.75rem; align-items: center; padding-top: 0.6rem; border-top: 1px solid #f0f3f6; }
.ds-pst__switch { border-radius: 1rem; padding: 1rem 1.1rem; display: flex; flex-direction: column; gap: 0.65rem; background: #0e2433; color: #fff; }
.ds-pst__switch small { color: #b9c6d0; }
.ds-pst__sstep { padding: 0.55rem 0.7rem; border-radius: 0.6rem; background: rgb(255 255 255 / .07); display: flex; flex-direction: column; gap: 0.1rem; }
.ds-pst__sstep b { color: #b9c6d0; } .ds-pst__sstep b.is-ok { color: #3ddc97; } .ds-pst__sstep b.is-on { color: #f6be00; }
.ds-pst__tog { display: flex; gap: 0.6rem; align-items: center; text-align: left; padding: 0.6rem 0.75rem; border-radius: 0.75rem; background: #f6f8fa; }
.ds-pst__tog.is-dark { background: rgb(255 255 255 / .07); }
.dark .ds-pst__tog { background: rgb(255 255 255 / .05); }
.ds-pst__tog span { display: flex; flex-direction: column; }
.ds-pst__sw { width: 2.5rem; height: 1.5rem; border-radius: 99px; background: #c5ced6; position: relative; flex: none; }
.ds-pst__sw i { position: absolute; top: 3px; left: 3px; width: 1.125rem; height: 1.125rem; border-radius: 99px; background: #fff; transition: left .2s; }
.ds-pst__sw.is-on { background: #17895e; } .ds-pst__sw.is-on i { left: calc(100% - 1.125rem - 3px); }
.ds-pst__runner { flex-direction: row; align-items: center; gap: 0.9rem; }
.ds-pst__dot { width: 0.75rem; height: 0.75rem; border-radius: 99px; background: #c8372d; flex: none; }
.ds-pst__dot.is-ok { background: #17895e; }
.ds-pst__steps { display: grid; grid-template-columns: 18rem minmax(0, 1fr); gap: 0.9rem; align-items: start; }
@media (max-width: 1000px) { .ds-pst__steps { grid-template-columns: 1fr; } }
.ds-pst__nav { gap: 0.2rem; padding: 0.75rem; }
.ds-pst__nav > button { padding: 0.55rem 0.6rem; border-radius: 0.6rem; display: flex; gap: 0.6rem; align-items: center; text-align: left; }
.ds-pst__nav > button.is-on { background: #fff8e1; }
.dark .ds-pst__nav > button.is-on { background: rgb(246 190 0 / .12); }
.ds-pst__nav small { color: #6b7b88; }
.ds-pst__num { width: 1.65rem; height: 1.65rem; border-radius: 99px; flex: none; display: flex; align-items: center; justify-content: center; font-size: 0.8rem; font-weight: 800; background: #e8edf1; color: #0e2433; }
.ds-pst__num.is-ok { background: #17895e; color: #fff; } .ds-pst__num.is-on { background: #f6be00; }
.ds-pst__body { gap: 0.75rem; }
.ds-pst__tr4, .ds-pst__tr5, .ds-pst__tr2 { display: grid; gap: 0.6rem; align-items: center; font-size: 0.83rem; padding: 0.4rem 0; border-top: 1px solid #f0f3f6; }
.dark .ds-pst__tr4, .dark .ds-pst__tr5, .dark .ds-pst__tr2, .dark .ds-pst__mv { border-color: rgb(255 255 255 / .08); }
.ds-pst__tr4 { grid-template-columns: minmax(0, 1.6fr) minmax(0, 1fr) minmax(0, 1fr) 9rem; }
.ds-pst__tr4.is-head { font-size: 0.75rem; font-weight: 700; color: #6b7b88; border: 0; padding: 0; }
.ds-pst__tr5 { grid-template-columns: minmax(0, 1fr) 1rem minmax(0, 1fr) 8rem 7rem; font-size: 0.78rem; }
.ds-pst__tr2 { grid-template-columns: 1.2rem 1fr auto; font-size: 0.9rem; }
.ds-pst__mono { font-family: ui-monospace, monospace; }
.ds-pst__cut { overflow: hidden; text-overflow: ellipsis; white-space: nowrap; min-width: 0; }
.ds-pst__link { color: #1d5fa8; font-weight: 700; }
.ds-pst__pair { display: flex; flex-direction: column; gap: 0.35rem; }
.ds-pst__pair a { position: relative; display: block; height: 8rem; border-radius: 0.6rem; overflow: hidden; background: #3c2f1f; }
.ds-pst__pair img { width: 100%; height: 100%; object-fit: cover; }
.ds-pst__pair em { position: absolute; left: 0.35rem; bottom: 0.35rem; font-style: normal; font-size: 0.7rem; font-weight: 800; padding: 0.15rem 0.5rem; border-radius: 999px; background: rgb(0 0 0 / .55); color: #fff; }
.ds-pst__pair em.is-ok { background: #17895e; }
/* Part 41 · folder map */
.ds-pst__fmap { display: grid; grid-template-columns: repeat(2, minmax(0, 1fr)); gap: 0.35rem 1.2rem; }
.ds-pst__fmap > span { display: flex; justify-content: space-between; gap: 0.75rem; font-size: 0.83rem; padding: 0.3rem 0; border-top: 1px solid #f0f3f6; }
.ds-pst__fmap code { font-family: ui-monospace, monospace; color: #17895e; font-weight: 700; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
.dark .ds-pst__fmap > span { border-color: rgb(255 255 255 / .08); }
@media (max-width: 900px) { .ds-pst__fmap { grid-template-columns: 1fr; } }

/* ───────── Part 44 · damaged delivery, receipt signed on the phone, next try (boards 69, 70, 70b) ───────── */
.ds-sa__seg.is-2 { grid-template-columns: repeat(2, 1fr); }
.ds-sa__seg.is-2 .ds-sa__segthumb { width: calc((100% - 8px) / 2); }
.ds-sa__primary.is-red { background: var(--sa-bad); color: #fff; }
.ds-dr__block { display: flex; flex-direction: column; gap: 0.55rem; padding: 0.8rem; border-radius: 1.1rem; background: rgb(255 255 255 / 0.035); box-shadow: inset 0 0 0 1px var(--sa-line); }
.ds-dr__blocklabel { font-size: 0.74rem; font-weight: 800; color: var(--sa-muted); letter-spacing: 0.02em; }
.ds-dr__hint { margin: 0; font-size: 0.8rem; line-height: 1.4; color: #c9d5dc; }
.ds-dr__need { margin: 0; padding: 0.55rem 0.7rem; border-radius: 0.8rem; background: rgb(255 107 94 / 0.12); color: #ffb3aa; font-size: 0.8rem; font-weight: 700; }
.ds-dr__need.is-done { background: rgb(52 195 143 / 0.12); color: #8fe3c2; }
.ds-dr__chips.is-bad button.is-on { background: var(--sa-bad); color: #fff; }
.ds-dr__chips.is-light button.is-on { background: var(--sa-text); color: #0a1219; }
.ds-dr__field { display: flex; flex-direction: column; gap: 0.3rem; }
.ds-dr__field > span { font-size: 0.74rem; font-weight: 800; color: var(--sa-muted); }
.ds-dr__sign { position: relative; display: flex; flex-direction: column; gap: 0.35rem; }
.ds-dr__signtext { margin: 0; font-size: 0.78rem; color: #c9d5dc; }
.ds-dr__sign canvas { width: 100%; height: 170px; border-radius: 0.9rem; background: #fbfaf6; touch-action: none; box-shadow: inset 0 -2px 0 rgb(14 36 51 / 0.12); }
.ds-dr__signhint { position: absolute; left: 0; right: 0; top: 50%; text-align: center; color: #8a96a0; font-size: 0.9rem; font-weight: 700; pointer-events: none; }
.ds-dr__signbar { display: flex; justify-content: space-between; align-items: center; font-size: 0.8rem; }
.ds-dr__signbar button { padding: 0.3rem 0.8rem; border-radius: 999px; background: rgb(255 255 255 / 0.08); color: var(--sa-text); font-weight: 700; }
.ds-dr__signbar span { color: var(--sa-ok); font-weight: 800; }
.ds-dr__cant { display: flex; align-items: center; gap: 0.5rem; font-size: 0.78rem; color: var(--sa-muted); }
.ds-dr__cant input { width: 1.1rem; height: 1.1rem; accent-color: var(--sa-gold); }
.ds-dr__receiptlink { display: inline-block; margin-top: 0.35rem; padding: 0.35rem 0.75rem; border-radius: 999px; background: var(--sa-gold); color: #0a1219; font-size: 0.78rem; font-weight: 800; }
.ds-dr__next { display: flex; flex-direction: column; gap: 0.15rem; margin: 0; padding: 0.65rem 0.8rem; border-radius: 0.9rem; background: rgb(90 168 255 / 0.12); }
.ds-dr__next b { font-size: 0.88rem; color: #bcdcff; }
.ds-dr__next small { font-size: 0.75rem; color: #c9d5dc; }
.ds-dr__next.is-office { background: rgb(240 169 59 / 0.14); }
.ds-dr__next.is-office b { color: #f6cf8c; }
.ds-dr__lasttry { display: flex; flex-direction: column; gap: 0.2rem; padding: 0.7rem 0.8rem; border-radius: 0.9rem; background: rgb(240 169 59 / 0.1); box-shadow: inset 3px 0 0 var(--sa-warn); font-size: 0.8rem; color: #e8d3ad; }
.ds-dr__lasttry b { color: #f6cf8c; font-size: 0.8rem; }
.ds-dr__lasttry q { font-style: italic; color: #d9e2e8; }
.ds-dr__lasttry small { color: var(--sa-text); font-weight: 700; }
.ds-dr__trybadge { align-self: flex-start; padding: 0.1rem 0.55rem; border-radius: 999px; background: var(--sa-warn); color: #0a1219; font-size: 0.7rem; font-weight: 900; }
.ds-dr__cardtop em.is-try { background: rgb(240 169 59 / 0.18); color: #f6cf8c; }
/* Part 44: a tall sheet (damaged + signature) scrolls inside itself, so its top is never cut off */
.ds-sa__sheet { max-height: calc(100dvh - 0.75rem); overflow-y: auto; overscroll-behavior: contain; -webkit-overflow-scrolling: touch; }
.ds-sa__sheet > * { flex-shrink: 0; }

/* Part 50 (board 93): the avatar sheet of the Scan app and the Driver app */
.ds-me { display: contents; }
.ds-me > .ds-sa__avatar { border: 0; cursor: pointer; }
.ds-me__wrap { position: fixed; inset: 0; z-index: 80; display: flex; align-items: flex-end; justify-content: center; background: rgb(5 10 14 / 0.55); -webkit-backdrop-filter: blur(4px); backdrop-filter: blur(4px); }
.ds-me__sheet { width: 100%; max-width: 34rem; box-sizing: border-box; display: flex; flex-direction: column; gap: 0.85rem; padding: 0.7rem 1.25rem calc(env(safe-area-inset-bottom) + 1.25rem); border-radius: 1.75rem 1.75rem 0 0; color: #eef3f6; background: #142230; box-shadow: inset 0 0 0 1px rgb(255 255 255 / 0.08), 0 -20px 40px -20px rgb(0 0 0 / 0.5); animation: sa-up .25s ease-out; font-family: inherit; }
.ds-me__grab { align-self: center; width: 3rem; height: 0.35rem; border-radius: 999px; background: rgb(255 255 255 / 0.18); }
.ds-me__who { display: flex; align-items: center; gap: 0.8rem; }
.ds-me__who > span:last-child { display: flex; flex-direction: column; }
.ds-me__who b { font-size: 1.05rem; }
.ds-me__who small { font-size: 0.82rem; color: #7f93a1; }
.ds-me__label { font-size: 0.9rem; font-weight: 700; }
.ds-me__seg { display: flex; gap: 0.3rem; padding: 0.3rem; border-radius: 1rem; background: rgb(255 255 255 / 0.06); }
.ds-me__seg button { flex: 1; display: flex; flex-direction: column; align-items: center; gap: 0.15rem; padding: 0.6rem 0.25rem; border: 0; border-radius: 0.75rem; font: inherit; font-size: 0.85rem; font-weight: 700; color: #eef3f6; background: transparent; cursor: pointer; }
.ds-me__seg button i { font-style: normal; font-size: 1.1rem; }
.ds-me__seg button.is-on { color: #0a1219; background: #f6be00; }
.ds-me__note { font-size: 0.8rem; color: #7f93a1; }
.ds-me__list { display: flex; flex-direction: column; overflow: hidden; border-radius: 1rem; box-shadow: inset 0 0 0 1px rgb(255 255 255 / 0.08); }
.ds-me__list form { margin: 0; }
.ds-me__list button { width: 100%; display: flex; justify-content: space-between; padding: 0.85rem 1rem; border: 0; border-top: 1px solid rgb(255 255 255 / 0.07); font: inherit; font-size: 0.95rem; font-weight: 700; color: #eef3f6; background: transparent; cursor: pointer; text-align: left; }
.ds-me__list > button:first-child { border-top: 0; }
.ds-me__list button i { font-style: normal; color: #7f93a1; }

/* ===== Part 51: Driver app › Chat (board 94 A). Colours come from the app's variables, so light and dark both work. ===== */
.ds-cht .ds-fd__top strong { font-size: 1.2rem; line-height: 1.25; }
.ds-cht .ds-sa__screen { display: flex; flex-direction: column; gap: 0.75rem; min-height: calc(100dvh - 2rem); }
.ds-cht__live { font-style: normal; font-size: 0.72rem; font-weight: 700; padding: 0.25rem 0.55rem; border-radius: 999px; background: rgb(240 169 59 / 0.18); color: var(--sa-warn); }
.ds-cht__live.is-on { background: rgb(52 195 143 / 0.18); color: var(--sa-ok); }
.ds-cht__row { display: flex; align-items: center; gap: 0.75rem; width: 100%; text-align: left; padding: 0.8rem 0.9rem; border-radius: 1rem; background: var(--sa-glass); box-shadow: inset 0 0 0 1px var(--sa-line); color: var(--sa-text); }
.ds-cht__row > i { font-style: normal; display: grid; place-items: center; width: 2.5rem; height: 2.5rem; border-radius: 0.75rem; background: rgb(246 190 0 / 0.14); font-size: 1.1rem; flex: none; }
.ds-cht__row > span { display: flex; flex-direction: column; min-width: 0; flex: 1; }
.ds-cht__row b { font-size: 0.95rem; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.ds-cht__row small { color: var(--sa-muted); font-size: 0.8rem; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.ds-cht__row > em { font-style: normal; min-width: 1.4rem; padding: 0 0.35rem; border-radius: 999px; background: var(--sa-bad); color: #fff; font-size: 0.75rem; font-weight: 900; text-align: center; }
.ds-cht__row.is-new { box-shadow: inset 0 0 0 1px rgb(246 190 0 / 0.45); }
.ds-cht__list { flex: 1; display: flex; flex-direction: column; gap: 0.6rem; overflow-y: auto; max-height: calc(100dvh - 15rem); padding: 0.25rem 0.1rem; }
.ds-cht__msg { display: flex; flex-direction: column; gap: 0.2rem; max-width: 86%; align-self: flex-start; align-items: flex-start; }
.ds-cht__msg.is-me { align-self: flex-end; align-items: flex-end; }
.ds-cht__msg > small { color: var(--sa-muted); font-size: 0.7rem; }
.ds-cht__msg > span:not(.ds-cht__pics) { white-space: pre-line; overflow-wrap: anywhere; padding: 0.5rem 0.8rem; border-radius: 1rem; font-size: 0.9rem; line-height: 1.35; background: var(--sa-glass); box-shadow: inset 0 0 0 1px var(--sa-line); color: var(--sa-text); }
.ds-cht__msg.is-me > span:not(.ds-cht__pics) { background: var(--sa-gold); color: #0e2433; box-shadow: none; }
.ds-cht__pics { display: flex; flex-wrap: wrap; gap: 0.35rem; }
.ds-cht__pics img { width: 7.5rem; height: 6rem; object-fit: cover; border-radius: 0.75rem; }
.ds-cht__empty { margin: auto; text-align: center; color: var(--sa-muted); font-size: 0.85rem; }
.ds-cht__seen { align-self: flex-end; color: var(--sa-ok); font-size: 0.7rem; }
.ds-cht__quick { display: flex; gap: 0.4rem; overflow-x: auto; padding-bottom: 0.1rem; }
.ds-cht__quick button { flex: none; height: 2.25rem; padding: 0 0.85rem; border-radius: 999px; font-size: 0.8rem; font-weight: 700; background: var(--sa-glass); box-shadow: inset 0 0 0 1px var(--sa-line); color: var(--sa-text); }
.ds-cht__drafts { display: flex; gap: 0.5rem; flex-wrap: wrap; }
.ds-cht__drafts span { position: relative; }
.ds-cht__drafts img, .ds-cht__drafts i { display: grid; place-items: center; width: 4.5rem; height: 3.6rem; object-fit: cover; border-radius: 0.6rem; background: var(--sa-glass); font-style: normal; }
.ds-cht__drafts button { position: absolute; top: -0.4rem; right: -0.4rem; width: 1.3rem; height: 1.3rem; border-radius: 50%; background: #0e2433; color: #fff; font-size: 0.75rem; }
.ds-cht__err { color: var(--sa-bad); font-size: 0.78rem; }
.ds-cht__busy { color: var(--sa-muted); font-size: 0.78rem; }
.ds-cht__bar { display: flex; align-items: center; gap: 0.5rem; }
.ds-cht__bar label { display: grid; place-items: center; width: 2.75rem; height: 2.75rem; border-radius: 50%; flex: none; background: var(--sa-glass); box-shadow: inset 0 0 0 1px var(--sa-line); font-size: 1.1rem; cursor: pointer; }
.ds-cht__bar input { flex: 1; min-width: 0; height: 2.75rem; border: 0; border-radius: 999px; padding: 0 1rem; background: var(--sa-glass); box-shadow: inset 0 0 0 1px var(--sa-line); color: var(--sa-text); font-size: 0.9rem; }
.ds-cht__bar button { flex: none; height: 2.75rem; padding: 0 1.1rem; border-radius: 999px; background: var(--sa-gold); color: #0e2433; font-weight: 900; font-size: 0.9rem; }
.ds-dr__chat { display: grid; place-items: center; width: 2.5rem; height: 2.5rem; border-radius: 50%; flex: none; background: rgb(246 190 0 / 0.14); color: var(--sa-gold); font-size: 1rem; position: relative; }
.ds-dr__chat em { position: absolute; top: -0.2rem; right: -0.2rem; font-style: normal; min-width: 1.1rem; height: 1.1rem; padding: 0 0.25rem; border-radius: 999px; background: var(--sa-bad); color: #fff; font-size: 0.65rem; font-weight: 900; line-height: 1.1rem; text-align: center; }
.ds-sa__hello .ds-dr__chat { margin-left: auto; }
.ds-sa__hello .ds-dr__chat + .ds-sa__help { margin-left: 0.5rem; }

/* ===== Part 52: chat like Messenger on the phone (board 96 C, D) ===== */
.ds-cht__row > .ds-av, .ds-cht__bar2 > .ds-av { flex: none; display: grid; min-width: 0; }
.ds-cht__head { display: flex; align-items: center; gap: 0.5rem; }
.ds-cht__new { display: grid; place-items: center; width: 2.4rem; height: 2.4rem; border-radius: 50%; background: var(--sa-gold); font-size: 1rem; }
.ds-cht__search { height: 2.6rem; width: 100%; border: 0; border-radius: 999px; padding: 0 1rem; background: var(--sa-glass); box-shadow: inset 0 0 0 1px var(--sa-line); color: var(--sa-text); font-size: 0.9rem; }
.ds-cht__label { color: var(--sa-muted); font-size: 0.7rem; font-weight: 800; letter-spacing: 0.02em; margin-top: 0.25rem; }
.ds-cht__top { display: flex; gap: 0.9rem; overflow-x: auto; padding-bottom: 0.25rem; }
.ds-cht__top button { display: flex; flex-direction: column; align-items: center; gap: 0.2rem; width: 3.9rem; flex: none; }
.ds-cht__top small { width: 100%; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; text-align: center; font-size: 0.7rem; color: var(--sa-text); }
.ds-cht__top small + small { margin-top: -0.25rem; font-size: 0.6rem; color: var(--sa-muted); }
.ds-cht__top small.is-on { color: var(--sa-ok); }
.ds-cht__row small.is-unread { color: var(--sa-text); font-weight: 800; }
.ds-cht__row.is-picked { box-shadow: inset 0 0 0 2px #1877f2; }
.ds-cht__tick { background: transparent !important; width: 1.5rem; height: 1.5rem; min-width: 1.5rem !important; border-radius: 50%; box-shadow: inset 0 0 0 2px var(--sa-line); color: #fff !important; display: grid; place-items: center; }
.ds-cht__row.is-picked .ds-cht__tick { background: #1877f2 !important; box-shadow: none; }
.ds-cht__sheet { position: fixed; inset: 0; z-index: 40; display: flex; flex-direction: column; gap: 0.7rem; padding: calc(env(safe-area-inset-top) + 1rem) 1rem 1rem; background: var(--sa-bg, #0b1620); overflow: hidden; }
html[data-app-theme="light"] .ds-cht__sheet { background: #ffffff; }
.ds-cht__pick { flex: 1; overflow-y: auto; display: flex; flex-direction: column; gap: 0.4rem; }
.ds-cht__tabs { display: flex; gap: 0.4rem; }
.ds-cht__tabs button { padding: 0.35rem 0.85rem; border-radius: 999px; font-size: 0.8rem; font-weight: 700; color: var(--sa-muted); }
.ds-cht__tabs button.is-on { background: rgb(24 119 242 / 0.18); color: var(--sa-text); }
.ds-cht__go { height: 3rem; border-radius: 0.9rem; background: var(--sa-gold); color: #0e2433; font-weight: 900; font-size: 0.95rem; }
.ds-cht__go:disabled { opacity: 0.4; }
.ds-cht__bar2 { display: flex; align-items: center; gap: 0.6rem; }
.ds-cht__bar2 > span:last-child { display: flex; flex-direction: column; min-width: 0; }
.ds-cht__bar2 b { font-size: 1rem; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.ds-cht__bar2 small { color: var(--sa-muted); font-size: 0.72rem; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.ds-cht__msg > span:not(.ds-cht__pics):not(.ds-cht__react) { cursor: pointer; }
.ds-cht__msg.is-big > span:not(.ds-cht__pics):not(.ds-cht__react) { background: transparent !important; box-shadow: none !important; font-size: 2.4rem; line-height: 1.1; padding: 0 0.1rem; }
.ds-cht__react { display: flex; gap: 0.1rem; padding: 0.2rem 0.35rem; border-radius: 999px; background: var(--sa-glass); box-shadow: 0 6px 18px -8px rgb(0 0 0 / 0.5), inset 0 0 0 1px var(--sa-line); }
.ds-cht__react button { width: 2.1rem; height: 2.1rem; font-size: 1.2rem; }
.ds-cht__reacted { font-style: normal; margin-top: -0.45rem; padding: 0 0.35rem; border-radius: 999px; font-size: 0.8rem; background: var(--sa-glass); box-shadow: inset 0 0 0 1px var(--sa-line); }
.ds-cht__field { position: relative; flex: 1; min-width: 0; display: flex; align-items: center; }
.ds-cht__bar .ds-cht__field input { padding-right: 2.6rem; width: 100%; }
.ds-cht__field button { position: absolute; right: 0.25rem; width: 2.2rem; height: 2.2rem; border-radius: 50%; font-size: 1.15rem; background: transparent; }
.ds-cht__field button.is-on { background: rgb(255 255 255 / 0.12); }
.ds-cht__bar button.ds-cht__like { background: transparent; padding: 0; width: 2.75rem; font-size: 1.5rem; }
.ds-cht__emoji { display: flex; flex-direction: column; gap: 0.4rem; padding: 0.5rem; border-radius: 1rem; background: var(--sa-glass); box-shadow: inset 0 0 0 1px var(--sa-line); }
.ds-cht__emoji > span { display: flex; gap: 0.25rem; }
.ds-cht__emoji > span button { padding: 0.2rem 0.5rem; border-radius: 0.5rem; font-size: 1rem; opacity: 0.6; }
.ds-cht__emoji > span button.is-on { opacity: 1; background: rgb(255 255 255 / 0.1); }
.ds-cht__emoji > div { display: grid; grid-template-columns: repeat(8, 1fr); gap: 0.1rem; }
.ds-cht__emoji > div button { height: 2.4rem; font-size: 1.45rem; border-radius: 0.5rem; }
.ds-cht__scanpic { display: flex; align-items: center; gap: 0.5rem; padding: 0.4rem 0.6rem; border-radius: 0.8rem; background: var(--sa-glass); box-shadow: inset 0 0 0 1px var(--sa-line); font-size: 0.78rem; color: var(--sa-muted); }
.ds-cht__scanpic img { width: 3rem; height: 2.4rem; object-fit: cover; border-radius: 0.5rem; }
.ds-cht__scanpic button { margin-left: auto; padding: 0 0.4rem; }
.ds-sa__boxchat { display: grid; place-items: center; height: 2.75rem; margin-top: 0.5rem; border-radius: 0.9rem; font-weight: 800; font-size: 0.9rem; background: var(--sa-glass); box-shadow: inset 0 0 0 1px var(--sa-line); color: var(--sa-text); }
.ds-sa .ds-dr__chat { display: grid; place-items: center; width: 2.5rem; height: 2.5rem; border-radius: 50%; flex: none; background: rgb(246 190 0 / 0.14); color: var(--sa-gold); font-size: 1rem; position: relative; }
.ds-sa .ds-dr__chat em { position: absolute; top: -0.2rem; right: -0.2rem; font-style: normal; min-width: 1.1rem; height: 1.1rem; padding: 0 0.25rem; border-radius: 999px; background: var(--sa-bad); color: #fff; font-size: 0.65rem; font-weight: 900; line-height: 1.1rem; text-align: center; }
.ds-sa__hello .ds-dr__chat { margin-left: auto; }

/* ===== Part 52d: phone chat: 16 px fields (an iPhone zooms in on smaller ones and the screen gets wide), round send button, no sideways scroll ===== */
.ds-cht { overflow-x: hidden; max-width: 100vw; }
.ds-cht .ds-sa__screen { max-width: 40rem; margin-inline: auto; }
.ds-cht input, .ds-cht textarea, .ds-cht__search, .ds-cht__bar .ds-cht__field input { font-size: 16px !important; }
.ds-cht__bar { gap: 0.4rem; }
.ds-cht__bar button[type="submit"] { width: 2.75rem; padding: 0; display: grid; place-items: center; font-size: 1.15rem; }
.ds-cht__bar label, .ds-cht__bar button.ds-cht__like { width: 2.5rem; height: 2.75rem; }
.ds-cht__top { max-width: 100%; }
.ds-cht__msg { max-width: 82%; }
.ds-cht__pics img { max-width: 100%; }

/* ===== Part 54: announcements, normal call (board 97) ===== */
.ds-cht__ann { display: flex; flex-direction: column; gap: 0.4rem; padding: 0.75rem; border-radius: 1rem; background: rgb(246 190 0 / 0.14); box-shadow: inset 0 0 0 1px rgb(246 190 0 / 0.5); color: var(--sa-text); }
.ds-cht__ann > span { display: flex; align-items: center; gap: 0.5rem; }
.ds-cht__ann b { font-size: 0.75rem; color: var(--sa-gold); }
.ds-cht__ann small { margin-left: auto; font-size: 0.7rem; color: var(--sa-muted); }
.ds-cht__ann small.is-ok { margin-left: 0; color: var(--sa-ok); font-weight: 800; }
.ds-cht__ann p { margin: 0; font-size: 0.88rem; line-height: 1.35; white-space: pre-line; }
.ds-cht__ann button { height: 2.5rem; border-radius: 0.8rem; background: var(--sa-gold); color: #0e2433; font-weight: 900; font-size: 0.88rem; }
.ds-dr__annbar { text-decoration: none; margin-bottom: 0.25rem; }
.ds-cht__call { margin-left: auto; display: grid; place-items: center; width: 2.5rem; height: 2.5rem; border-radius: 50%; background: rgb(52 195 143 / 0.18); font-size: 1rem; flex: none; }
.ds-cht__callnote { align-self: center; padding: 0.3rem 0.8rem; border-radius: 999px; background: rgb(52 195 143 / 0.14); color: var(--sa-ok); font-size: 0.72rem; font-weight: 700; }

/* ===== Part 55: Mga ruta, route on New trip and Delivery trips (board 98) ===== */
.ds-rt { display: flex; flex-direction: column; gap: 14px; }
.ds-rt__pill { align-self: flex-start; padding: 6px 12px; border-radius: 999px; background: #fff1dc; color: #8a5a00; font-size: 13px; font-weight: 800; }
.ds-rt__grid { display: grid; grid-template-columns: minmax(300px, 0.9fr) minmax(0, 1.6fr); gap: 16px; align-items: start; }
@media (max-width: 1100px) { .ds-rt__grid { grid-template-columns: 1fr; } }
.ds-rt__head { display: flex; align-items: center; gap: 10px; flex-wrap: wrap; }
.ds-rt__head b { font-size: 17px; }
.ds-rt__head small { color: #6b7b88; font-size: 13px; }
.ds-rt__dot { width: 14px; height: 14px; border-radius: 50%; flex: none; }
.ds-rt__add { margin-left: auto; height: 34px; padding: 0 14px; border-radius: 10px; background: #f6be00; color: #0e2433; font-weight: 900; font-size: 13px; }
.ds-rt__route { display: flex; align-items: center; gap: 12px; padding: 12px 14px; border-radius: 14px; background: #fff; box-shadow: inset 0 0 0 1px #e1e7ec; text-align: left; color: #0e2433; }
.ds-rt__route.is-on { background: #f6fbff; box-shadow: inset 0 0 0 2px #1d6fb8; }
.ds-rt__route > i { width: 14px; height: 14px; border-radius: 50%; flex: none; }
.ds-rt__rname { display: flex; flex-direction: column; min-width: 0; flex: 1; }
.ds-rt__rname small { color: #6b7b88; font-size: 12.5px; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
.ds-rt__rnum { display: flex; flex-direction: column; align-items: flex-end; flex: none; }
.ds-rt__rnum small { color: #6b7b88; font-size: 12px; }
.ds-rt__empty { padding: 14px; border-radius: 14px; background: #f6f8fa; color: #6b7b88; font-size: 13.5px; }
.ds-rt__lone { display: flex; flex-direction: column; gap: 6px; padding: 12px 14px; border-radius: 14px; background: #fff6e5; box-shadow: inset 0 0 0 1px rgb(246 190 0 / .6); }
.ds-rt__lone b { color: #8a5a00; font-size: 14px; }
.ds-rt__lone span { display: flex; align-items: center; gap: 8px; font-size: 13.5px; }
.ds-rt__lone em { font-style: normal; flex: 1; }
.ds-rt__lone button { padding: 4px 10px; border-radius: 8px; background: #fff; box-shadow: inset 0 0 0 1px #e1e7ec; font-size: 12.5px; font-weight: 700; }
.ds-rt__lone small { color: #6b7b88; font-size: 12px; }
.ds-rt__form { display: grid; grid-template-columns: 1fr 1fr; gap: 12px 18px; }
.ds-rt__form > label, .ds-rt__form > span { display: flex; flex-direction: column; gap: 6px; font-size: 14px; }
@media (max-width: 760px) { .ds-rt__form { grid-template-columns: 1fr; } }
.ds-rt__colors { display: flex; gap: 8px; }
.ds-rt__colors button { width: 28px; height: 28px; border-radius: 50%; box-shadow: 0 0 0 2px #fff; }
.ds-rt__colors button.is-on { box-shadow: 0 0 0 2px #fff, 0 0 0 4px #0e2433; }
.ds-rt__save { display: flex; align-items: center; gap: 10px; }
.ds-rt__save .ds-nt__go { width: auto; padding: 0 20px; }
.ds-rt__del { margin-left: auto; padding: 8px 12px; border-radius: 10px; color: #a3241b; font-size: 13px; font-weight: 700; }
.ds-rt__places { display: flex; flex-direction: column; gap: 10px; padding-top: 12px; border-top: 1px solid #eef1f4; }
.ds-rt__places.is-locked { opacity: .55; }
.ds-rt__places .ds-nt__chip small { opacity: .7; font-weight: 600; }
.ds-rt__whole { display: flex; align-items: center; gap: 10px; flex-wrap: wrap; }
.ds-rt__cities { display: flex; flex-wrap: wrap; gap: 8px; }
.ds-rt__city { display: inline-flex; align-items: center; gap: 6px; height: 36px; padding: 0 12px; border-radius: 999px; background: #fff; box-shadow: inset 0 0 0 1px #e1e7ec; color: #33424e; font-weight: 700; font-size: 13.5px; }
.ds-rt__city em { font-style: normal; font-weight: 900; }
.ds-rt__city small { font-weight: 600; opacity: .75; }
.ds-rt__city.is-mine { background: #0e2433; color: #fff; box-shadow: none; }
.ds-rt__city.is-none { background: #fff6e5; color: #8a5a00; box-shadow: inset 0 0 0 1px rgb(246 190 0 / .6); }
.ds-rt__type { display: flex; gap: 8px; flex-wrap: wrap; }
.ds-rt__type .ds-te__input { flex: 1; min-width: 160px; }
.ds-nt__route { display: flex; flex-direction: column; gap: 8px; margin-top: 4px; padding: 12px 14px; border-radius: 14px; background: #fffaf0; box-shadow: inset 0 0 0 2px #f6be00; }
.ds-nt__route > b { font-size: 14.5px; }
.ds-nt__route > b em { font-style: normal; font-weight: 600; color: #6b7b88; font-size: 12.5px; }
.ds-nt__route .ds-nt__chip small { opacity: .7; font-weight: 600; }
.ds-nt__route .ds-nt__chip.is-offday:not(.is-on) { opacity: .6; }
.ds-nt__route .ds-nt__chip i { border-radius: 50%; }
.ds-nt__offday { color: #8a5a00; font-weight: 700; font-size: 12.5px; }
.ds-nt__def { align-self: flex-start; padding: 2px 8px; border-radius: 999px; background: #fff1dc; color: #8a5a00 !important; font-weight: 800; }
.ds-rd { gap: 12px; box-shadow: inset 0 0 0 2px #f6be00, 0 12px 32px -18px rgb(14 36 51 / .25); }
.ds-rd__head { display: flex; align-items: center; gap: 10px; flex-wrap: wrap; }
.ds-rd__head b { font-size: 16px; }
.ds-rd__head small { color: #6b7b88; font-size: 13px; }
.ds-rd__head a { margin-left: auto; color: #1d6fb8; font-weight: 700; font-size: 13px; }
.ds-rd__grid { display: grid; grid-template-columns: repeat(auto-fill, minmax(170px, 1fr)); gap: 10px; }
.ds-rd__card { display: flex; flex-direction: column; gap: 6px; padding: 12px; border-radius: 14px; background: #fff; box-shadow: inset 0 0 0 1px #e1e7ec; text-align: left; color: #0e2433; }
.ds-rd__card.is-off { background: #f8fafc; }
.ds-rd__card small { font-size: 12px; color: #4b5b68; }
.ds-rd__name { display: flex; align-items: center; gap: 6px; }
.ds-rd__name i { width: 10px; height: 10px; border-radius: 50%; }
.ds-rd__bar { height: 6px; border-radius: 999px; background: #eef1f4; overflow: hidden; }
.ds-rd__bar i { display: block; height: 100%; border-radius: 999px; }
.ds-rd__warn { color: #8a5a00 !important; font-weight: 800; }
.ds-rd__ok { color: #17895e !important; }
.ds-rd__muted { color: #6b7b88 !important; }
.dark .ds-rt__route, .dark .ds-rt__city, .dark .ds-rd__card { background: rgb(255 255 255 / .05); color: inherit; box-shadow: inset 0 0 0 1px rgb(255 255 255 / .1); }
.dark .ds-rt__route.is-on { box-shadow: inset 0 0 0 2px #5aa7e6; }
.dark .ds-rt__city.is-mine { background: #fff; color: #0e2433; }
.dark .ds-nt__route, .dark .ds-rt__lone { background: rgb(246 190 0 / .08); }
.dark .ds-rd__card.is-off { background: rgb(255 255 255 / .02); }

/* ===== Parts 56–58: Plan trips by route, Scan app › Sort to trips, office live view (boards 98, 99) ===== */
.ds-pr__mode { display: flex; align-items: center; gap: 12px; flex-wrap: wrap; }
.ds-pr__mode small { color: #6b7b88; font-size: 13px; }
.ds-pr { display: flex; flex-direction: column; gap: 14px; }
.ds-pr__head { flex-direction: row; align-items: center; gap: 12px; }
.ds-pr__head > span { display: flex; flex-direction: column; gap: 2px; flex: 1; }
.ds-pr__head small { color: #6b7b88; font-size: 13px; }
.ds-pr__grid { display: grid; grid-template-columns: repeat(auto-fill, minmax(300px, 1fr)); gap: 12px; }
.ds-pr__card { display: flex; flex-direction: column; gap: 8px; padding: 16px; border-radius: 18px; background: #fff; box-shadow: 0 1px 0 #e3e8ec, 0 12px 32px -18px rgb(14 36 51 / .25); color: #0e2433; }
.ds-pr__card.is-off { background: #f8fafc; }
.ds-pr__card.is-made { box-shadow: inset 0 0 0 2px rgb(49 196 108 / .4); }
.ds-pr__top { display: flex; align-items: center; gap: 8px; }
.ds-pr__top i { width: 12px; height: 12px; border-radius: 50%; flex: none; }
.ds-pr__top b { font-size: 15.5px; }
.ds-pr__top em { margin-left: auto; padding: 2px 8px; border-radius: 999px; background: #e7f0ff; color: #1d5bbf; font-style: normal; font-weight: 800; font-size: 11.5px; }
.ds-pr__top em.is-off { background: #eef1f4; color: #6b7b88; }
.ds-pr__top em.is-made { background: #e6f6ee; color: #17895e; }
.ds-pr__cities { color: #6b7b88; font-size: 12.5px; }
.ds-pr__load { display: flex; align-items: center; gap: 8px; font-size: 13px; }
.ds-pr__load .ds-tl__bar { flex: 1; }
.ds-pr__load small { color: #6b7b88; white-space: nowrap; }
.ds-pr__row { display: flex; align-items: center; gap: 8px; }
.ds-pr__switch { margin-left: auto; display: inline-flex; align-items: center; gap: 6px; font-size: 13px; font-weight: 700; }
.ds-pr__note { color: #6b7b88; font-size: 12px; }
.ds-pr__note.is-warn { color: #8a5a00; font-weight: 700; }
.ds-pr__merge { align-self: flex-start; padding: 6px 10px; border-radius: 10px; background: #fff6d6; color: #8a5a00; font-weight: 800; font-size: 12.5px; text-align: left; }
.ds-pr__make { height: 38px; border-radius: 12px; background: #0e2433; color: #fff; font-weight: 800; font-size: 13.5px; }
.ds-pr__done { display: flex; flex-direction: column; gap: 4px; padding: 8px 10px; border-radius: 12px; background: #e6f6ee; color: #17895e; font-weight: 800; font-size: 13px; }
.ds-pr__none { flex-direction: row; flex-wrap: wrap; align-items: baseline; gap: 8px; }
.ds-pr__none small { color: #6b7b88; }
.ds-pr__foot { flex-direction: row; align-items: center; gap: 12px; }
.ds-pr__foot > span { display: flex; flex-direction: column; gap: 2px; flex: 1; }
.ds-pr__foot small { color: #6b7b88; font-size: 12.5px; }
.ds-pr__all { height: 42px; padding: 0 20px; border-radius: 12px; background: #f6be00; color: #0e2433; font-weight: 900; }
.ds-pr__all:disabled { opacity: .5; }
.dark .ds-pr__card { background: rgb(255 255 255 / .05); color: inherit; box-shadow: inset 0 0 0 1px rgb(255 255 255 / .08); }
.dark .ds-pr__card.is-off { background: rgb(255 255 255 / .02); }

.ds-sh__grid a.ds-sh__tile { text-decoration: none; }
/* Part 58b: wide card (Sort to trips on top, or the odd last card) */
.ds-sh__tile.is-wide { grid-column: 1 / -1; min-height: 0; display: grid; grid-template-columns: auto minmax(0, 1fr) auto; grid-template-rows: auto auto; column-gap: 0.85rem; row-gap: 0.15rem; align-items: center; }
.ds-sh__tile.is-wide .ds-sh__chip { grid-row: 1 / 3; }
.ds-sh__tile.is-wide strong { margin-top: 0; grid-column: 2; align-self: end; }
.ds-sh__tile.is-wide small { grid-column: 2; align-self: start; }
.ds-sh__tile.is-wide .ds-sh__badge { position: static; grid-column: 3; grid-row: 1 / 3; }
.ds-so__lead { margin: 0; font-size: 0.86rem; line-height: 1.45; color: var(--sa-muted); }
.ds-so__suggest { display: flex; flex-direction: column; gap: 0.35rem; padding: 0.8rem 0.9rem; border-radius: 1rem; background: rgb(246 190 0 / 0.1); box-shadow: inset 0 0 0 1px rgb(246 190 0 / 0.35); font-size: 0.82rem; }
.ds-so__suggest b { color: var(--sa-gold); }
.ds-so__suggest span { display: flex; align-items: center; gap: 0.45rem; }
.ds-so__suggest span.is-warn { color: var(--sa-warn); font-weight: 700; }
.ds-so__suggest i, .ds-so__tname i, .ds-so__chips i, .ds-so__lhead i { width: 0.6rem; height: 0.6rem; border-radius: 50%; flex: none; display: inline-block; }
.ds-so__trip { display: flex; align-items: center; gap: 0.75rem; padding: 0.85rem 0.9rem; border-radius: 1.1rem; text-align: left; color: inherit; background: rgb(255 255 255 / 0.05); box-shadow: inset 0 0 0 1px rgb(255 255 255 / 0.08); }
.ds-so__trip.is-on { background: rgb(246 190 0 / 0.1); box-shadow: inset 0 0 0 2px rgb(246 190 0 / 0.6); }
.ds-so__tick { width: 1.5rem; height: 1.5rem; border-radius: 0.45rem; display: grid; place-items: center; background: rgb(255 255 255 / 0.1); font-weight: 900; color: #0a1219; flex: none; }
.ds-so__trip.is-on .ds-so__tick { background: var(--sa-gold); }
.ds-so__tname { display: flex; flex-direction: column; gap: 0.15rem; min-width: 0; flex: 1; }
.ds-so__tname b { display: flex; align-items: center; gap: 0.4rem; font-size: 0.95rem; }
.ds-so__tname small { color: var(--sa-muted); font-size: 0.75rem; }
.ds-so__dock { font-style: normal; padding: 0.2rem 0.55rem; border-radius: 999px; background: var(--sa-gold); color: #0a1219; font-weight: 900; font-size: 0.75rem; flex: none; }
.ds-so__start { margin-top: 0.5rem; display: grid; place-items: center; text-decoration: none; }
.ds-so__start:disabled { opacity: .45; }
.ds-so__chips { position: absolute; z-index: 6; top: 5.2rem; left: 0.75rem; right: 0.75rem; display: flex; gap: 0.4rem; }
.ds-so__chips span { flex: 1; min-width: 0; display: flex; flex-wrap: wrap; align-items: center; gap: 0.3rem; padding: 0.35rem 0.55rem; border-radius: 0.8rem; background: rgb(11 22 32 / 0.82); box-shadow: inset 0 0 0 1px rgb(255 255 255 / 0.1); color: #fff; }
.ds-so__chips b { font-size: 0.68rem; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; max-width: 70%; }
.ds-so__chips small { margin-left: auto; font-size: 0.64rem; color: #93a4b3; }
.ds-so__chips em { flex-basis: 100%; height: 0.25rem; border-radius: 999px; background: rgb(255 255 255 / 0.12); overflow: hidden; }
.ds-so__chips u { display: block; height: 100%; border-radius: 999px; }
.ds-so__sheet { position: absolute; z-index: 20; left: 0; right: 0; bottom: 0; display: flex; flex-direction: column; gap: 0.5rem; padding: 0.75rem 1.25rem 1.5rem; border-radius: 1.75rem 1.75rem 0 0; color: #fff; background: #3a2f0a; box-shadow: 0 -20px 50px -20px rgb(0 0 0 / .6); animation: dsSoUp .18s ease-out; }
.ds-so__sheet.is-ok { background: color-mix(in srgb, var(--c, #1f7a4a) 72%, #0b1620); }
.ds-so__sheet > small { font-size: 0.75rem; font-weight: 700; opacity: .85; }
.ds-so__sheet > b { font-size: 1.85rem; line-height: 1.1; }
.ds-so__sheet > span { font-size: 0.92rem; line-height: 1.35; }
.ds-so__sheet button { height: 3.2rem; border-radius: 1rem; background: #fff; color: #0a1219; font-weight: 900; font-size: 0.95rem; margin-top: 0.25rem; }
.ds-so__grab { align-self: center; width: 3rem; height: 0.35rem; border-radius: 999px; background: rgb(255 255 255 / 0.4); }
.ds-so__combo { padding: 0.5rem 0.75rem; border-radius: 0.8rem; background: rgb(0 0 0 / 0.25); font-size: 0.85rem !important; }
.ds-so__stop { position: absolute; z-index: 30; inset: 0; display: flex; flex-direction: column; align-items: center; gap: 0.6rem; padding: 4rem 1.5rem 1.75rem; text-align: center; background: #b3261e; color: #fff; animation: dsSoFlash .5s ease-out; }
.ds-so__x { width: 6.5rem; height: 6.5rem; border-radius: 50%; display: grid; place-items: center; font-size: 3.8rem; font-weight: 900; background: rgb(255 255 255 / 0.15); box-shadow: 0 0 0 0.6rem rgb(255 255 255 / 0.08); }
.ds-so__no { font-size: 2.1rem; letter-spacing: 0.02em; }
.ds-so__sound { padding: 0.3rem 0.9rem; border-radius: 999px; background: rgb(0 0 0 / 0.25); font-size: 0.78rem; font-weight: 700; }
.ds-so__why { font-size: 1.25rem; }
.ds-so__stop > span { font-size: 0.92rem; line-height: 1.4; }
.ds-so__rules { width: 100%; padding: 0.8rem 1rem; border-radius: 1rem; background: rgb(0 0 0 / 0.25); text-align: left; font-size: 0.84rem !important; }
.ds-so__stop button { margin-top: auto; width: 100%; height: 3.6rem; border-radius: 1.1rem; background: #fff; color: #b3261e; font-weight: 900; font-size: 1.05rem; }
.ds-so__stop > small { font-size: 0.75rem; opacity: .85; }
@keyframes dsSoUp { from { transform: translateY(40%); opacity: 0; } to { transform: none; opacity: 1; } }
@keyframes dsSoFlash { 0% { background: #ff4b3e; } 100% { background: #b3261e; } }
.ds-so__load { display: flex; flex-direction: column; gap: 0.4rem; padding: 0.85rem 0.9rem; border-radius: 1.1rem; background: rgb(255 255 255 / 0.05); box-shadow: inset 0 0 0 1px rgb(255 255 255 / 0.08); }
.ds-so__lhead { display: flex; align-items: center; gap: 0.45rem; flex-wrap: wrap; }
.ds-so__lhead small { color: var(--sa-muted); font-size: 0.75rem; }
.ds-so__stop-row { display: flex; align-items: center; gap: 0.6rem; font-size: 0.9rem; }
.ds-so__stop-row em { width: 1.6rem; height: 1.6rem; border-radius: 50%; display: grid; place-items: center; background: var(--sa-gold); color: #0a1219; font-style: normal; font-weight: 900; font-size: 0.78rem; flex: none; }
.ds-so__stop-row span { display: flex; flex-direction: column; flex: 1; }
.ds-so__stop-row small { color: var(--sa-muted); font-size: 0.72rem; }
html[data-app-theme="light"] .ds-so__trip, html[data-app-theme="light"] .ds-so__load { background: #fff; box-shadow: inset 0 0 0 1px #e1e7ec; }
html[data-app-theme="light"] .ds-so__trip.is-on { background: #fffaf0; box-shadow: inset 0 0 0 2px #f6be00; }
html[data-app-theme="light"] .ds-so__tick { background: #eef1f4; }
.ds-so__x svg { display: block; }

.ds-sl { display: flex; flex-direction: column; gap: 14px; }
.ds-sl__stats { display: grid; grid-template-columns: repeat(4, minmax(0, 1fr)); gap: 12px; }
.ds-sl__stats span { display: flex; flex-direction: column; gap: 4px; padding: 16px; border-radius: 18px; background: #fff; box-shadow: 0 1px 0 #e3e8ec, 0 12px 32px -18px rgb(14 36 51 / .25); }
.ds-sl__stats b { font-size: 28px; line-height: 1; }
.ds-sl__stats small { color: #6b7b88; font-size: 12.5px; }
.ds-sl__stats .is-bad b { color: #b3261e; }
.ds-sl__stats .is-warn b { color: #8a5a00; }
.ds-sl__head { display: flex; flex-direction: column; gap: 2px; }
.ds-sl__head b { font-size: 16px; }
.ds-sl__head small { color: #6b7b88; font-size: 13px; }
.ds-sl__trips { display: grid; grid-template-columns: repeat(auto-fill, minmax(260px, 1fr)); gap: 10px; }
.ds-sl__trip { display: flex; flex-direction: column; gap: 6px; padding: 12px 14px; border-radius: 14px; box-shadow: inset 0 0 0 1px #e1e7ec; }
.ds-sl__trip > small { color: #4b5b68; font-size: 12.5px; }
.ds-sl__trip .ds-te__link { align-self: flex-start; font-size: 12.5px; }
.ds-sl__tname { display: flex; align-items: center; gap: 6px; }
.ds-sl__tname i { width: 10px; height: 10px; border-radius: 50%; }
.ds-sl__tname small { margin-left: auto; color: #6b7b88; font-size: 12px; }
.ds-sl__bar { height: 8px; border-radius: 999px; background: #eef1f4; overflow: hidden; }
.ds-sl__bar i { display: block; height: 100%; border-radius: 999px; }
.ds-sl__load { display: flex; flex-direction: column; gap: 4px; padding: 8px 10px; border-radius: 10px; background: #f6f8fa; font-size: 13px; }
.ds-sl__load em { display: inline-grid; place-items: center; width: 20px; height: 20px; margin-right: 6px; border-radius: 50%; background: #f6be00; font-style: normal; font-weight: 900; font-size: 11px; }
.ds-sl__load small { color: #6b7b88; font-size: 11.5px; }
.ds-sl__two { display: grid; grid-template-columns: repeat(2, minmax(0, 1fr)); gap: 14px; }
@media (max-width: 1000px) { .ds-sl__two, .ds-sl__stats { grid-template-columns: 1fr 1fr; } }
.ds-sl__bad { display: flex; flex-direction: column; gap: 6px; padding: 10px 12px; border-radius: 12px; background: #fff6f5; box-shadow: inset 0 0 0 1px rgb(229 72 59 / .25); font-size: 13.5px; }
.ds-sl__bad em { margin-left: 6px; padding: 1px 7px; border-radius: 999px; background: #fde7e4; color: #a3241b; font-style: normal; font-weight: 800; font-size: 11.5px; }
.ds-sl__bad em.is-warn { background: #fff1dc; color: #8a5a00; }
.ds-sl__bad small { margin-left: 6px; color: #6b7b88; font-size: 12px; }
.ds-sl__code { font-family: ui-monospace, monospace; font-size: 12.5px; margin-right: 6px; }
.ds-sl__ai { padding: 8px 10px; border-radius: 10px; background: #f6f2ff; box-shadow: inset 0 0 0 1px rgb(139 92 246 / .3); font-size: 13px; }
.ds-sl__ai button, .ds-sl__fix button, .ds-sl__any, .ds-sl__btns button { margin-left: 8px; padding: 5px 10px; border-radius: 9px; background: #6d3fd6; color: #fff; font-weight: 800; font-size: 12.5px; }
.ds-sl__any { align-self: flex-start; margin-left: 0; background: #0e2433; }
.ds-sl__combo { display: flex; align-items: center; gap: 8px; padding: 8px 10px; border-radius: 10px; background: #fff6e5; font-size: 13.5px; }
.ds-sl__combo em { margin-left: auto; font-style: normal; font-weight: 900; color: #8a5a00; }
.ds-sl__combo small { color: #6b7b88; font-size: 12px; }
.ds-sl__aibox { box-shadow: inset 0 0 0 2px rgb(139 92 246 / .35), 0 12px 32px -18px rgb(14 36 51 / .25); }
.ds-sl__sub { display: block; margin: 8px 0 6px; font-size: 14px; }
.ds-sl__fix { display: flex; align-items: center; gap: 8px; padding: 8px 10px; border-radius: 10px; background: #f6f2ff; font-size: 13.5px; margin-bottom: 6px; }
.ds-sl__fix > span { flex: 1; }
.ds-sl__note { display: flex; flex-direction: column; gap: 6px; padding: 10px 12px; border-radius: 12px; background: #f6f2ff; font-size: 13.5px; margin-bottom: 8px; }
.ds-sl__note small { color: #6b7b88; font-size: 12px; }
.ds-sl__btns { display: flex; gap: 6px; }
.ds-sl__btns button:first-child { margin-left: 0; background: #0e2433; }
.ds-sl__log { display: flex; align-items: center; gap: 8px; padding: 6px 0; border-bottom: 1px solid #eef1f4; font-size: 13px; }
.ds-sl__log em { font-style: normal; width: 22px; }
.ds-sl__log span { flex: 1; color: #33424e; }
.ds-sl__log small { color: #6b7b88; font-size: 12px; }
.dark .ds-sl__stats span, .dark .ds-sl__trip { background: rgb(255 255 255 / .05); box-shadow: inset 0 0 0 1px rgb(255 255 255 / .08); }
.dark .ds-sl__bad, .dark .ds-sl__ai, .dark .ds-sl__combo, .dark .ds-sl__fix, .dark .ds-sl__note, .dark .ds-sl__load { background: rgb(255 255 255 / .05); }
.dark .ds-sl__log span { color: inherit; }

/* ===== Parts 59–61: section codes, province and city, box history, unload check, required photos ===== */
.ds-ws__row { grid-template-columns: 11.5rem 1.1fr 0.9fr 1.2fr 2.4fr 2rem; }
.ds-ws__row.has-spots { grid-template-columns: 11.5rem 1fr 0.9fr 1.1fr 2.2fr 1.6fr 2rem; }
.ds-ws__row.is-view { grid-template-columns: 4rem 1.3fr 2fr 6rem 1.6fr; }
.ds-ws__code { grid-template-columns: 2.6rem 1fr 2.4rem; align-items: center; row-gap: 0.25rem; }
.ds-ws__code .ds-ws__badge { width: 2.6rem; height: 2.6rem; white-space: nowrap; overflow: hidden; }
.ds-ws__badge.is-len3 { font-size: 0.9rem !important; }
.ds-ws__badge.is-len4 { font-size: 0.72rem !important; letter-spacing: -0.02em; }
.ds-ws__codein { position: relative; display: block; }
html .ds-ws__code .ds-ws__codein input, html[data-app-theme="light"] .ds-ws__code .ds-ws__codein input { width: 100%; text-align: left; text-transform: uppercase; font-weight: 800; letter-spacing: 0.04em; font-size: 0.95rem !important; color: inherit !important; background: transparent !important; border: 1px solid rgb(127 140 150 / .55) !important; border-radius: 0.5rem; padding: 0.35rem 1.6rem 0.35rem 0.5rem !important; }
.ds-ws__codein svg { position: absolute; right: 0.45rem; top: 50%; width: 0.9rem; height: 0.9rem; transform: translateY(-50%); color: #8796a3; pointer-events: none; }
.ds-ws__code.is-dupe .ds-ws__codein input { border-color: #d64545 !important; }
.ds-ws__codeerr { grid-column: 1 / -1; color: #d64545; font-size: 0.72rem; line-height: 1.25; }
.ds-ws__lk { width: 100%; font-size: 0.68rem; font-weight: 700; color: #8796a3; }
.ds-ws__places { display: flex; flex-direction: column; gap: 0.35rem; }
.ds-ws__addcity { align-self: flex-start; }
.ds-ws__newrow { display: flex; flex-wrap: wrap; align-items: flex-end; gap: 0.75rem; padding: 0.85rem 1rem; border-top: 1px dashed rgb(127 140 150 / .45); }
.ds-ws__newrow > b { align-self: center; font-size: 0.85rem; }
.ds-ws__newrow label { display: flex; flex-direction: column; gap: 0.2rem; }
.ds-ws__newrow label small { font-size: 0.7rem; color: #8796a3; }
.ds-ws__newrow label input { width: 6rem; text-transform: uppercase; font-weight: 800; }
.ds-ws__newrow label input::placeholder, .ds-ws__codein input::placeholder { text-transform: none; font-weight: 400; }
.ds-ws__newrow label.is-name input { width: 16rem; text-transform: none; font-weight: 400; }
.ds-ws__newrow .ds-ws__codeerr { width: 100%; }
.ds-ws__two { grid-template-columns: repeat(auto-fit, minmax(18rem, 1fr)); }
.ds-ws__tryin { display: grid; grid-template-columns: 1fr 1fr; gap: 0.5rem; margin-top: 0.4rem; }
.ds-ws__tryout { display: flex; align-items: center; gap: 0.7rem; margin-top: 0.7rem; padding: 0.6rem; border-radius: 0.8rem; background: rgb(127 140 150 / .1); }
.ds-ws__tryout strong { display: block; font-size: 0.9rem; }
.ds-ws__tryout small { font-size: 0.75rem; color: #8796a3; }
.ds-sx__tile strong.is-len3 { font-size: 2.8rem; }
.ds-sx__tile strong.is-len4 { font-size: 2.2rem; letter-spacing: -0.01em; }
.ds-sx__tile strong { white-space: nowrap; }

/* Part 60: Box history */
.ds-bh { display: flex; flex-direction: column; gap: 0.9rem; }
.ds-bh__find { display: flex; gap: 0.6rem; }
.ds-bh__in { flex: 1; display: flex; align-items: center; gap: 0.5rem; padding: 0 0.8rem; border-radius: 0.75rem; border: 1px solid rgb(127 140 150 / .45); background: rgb(255 255 255 / .03); }
.ds-bh__in input { flex: 1; border: 0 !important; background: transparent !important; box-shadow: none !important; padding: 0.6rem 0 !important; font-size: 0.95rem; }
.ds-bh__scope { margin: -0.4rem 0 0; font-size: 0.8rem; color: #8796a3; }
.ds-bh__empty { display: flex; flex-direction: column; align-items: center; gap: 0.3rem; padding: 2.5rem 1rem; text-align: center; color: #8796a3; border: 1px dashed rgb(127 140 150 / .4); border-radius: 1rem; }
.ds-bh__empty strong { color: inherit; font-size: 1rem; }
.ds-bh__boxes { display: flex; flex-wrap: wrap; align-items: center; gap: 0.4rem; font-size: 0.8rem; }
.ds-bh__boxes button, .ds-bh__filters button { padding: 0.3rem 0.8rem; border-radius: 999px; border: 1px solid rgb(127 140 150 / .45); font-size: 0.8rem; font-weight: 600; }
.ds-bh__boxes button.is-on, .ds-bh__filters button.is-on { background: #0e2433; border-color: #0e2433; color: #fff; }
.dark .ds-bh__boxes button.is-on, .dark .ds-bh__filters button.is-on { background: #f6be00; border-color: #f6be00; color: #0e2433; }
.ds-bh__card { display: flex; align-items: flex-start; gap: 1rem; padding: 1rem 1.2rem; border-radius: 1rem; border: 1px solid rgb(127 140 150 / .3); background: rgb(255 255 255 / .03); }
.ds-bh__card > span { flex: 1; display: flex; flex-direction: column; gap: 0.15rem; }
.ds-bh__card b { font-size: 1.15rem; }
.ds-bh__card small { font-size: 0.82rem; color: #8796a3; }
.ds-bh__card em { font-style: normal; font-size: 0.8rem; font-weight: 700; padding: 0.3rem 0.8rem; border-radius: 999px; background: rgb(127 140 150 / .15); }
.ds-bh__card em.is-ok { background: #e3f6ec; color: #11733f; }
.ds-bh__legs { display: flex; gap: 0; padding: 0.8rem 1rem; border-radius: 1rem; border: 1px solid rgb(127 140 150 / .3); }
.ds-bh__legs > span { flex: 1; display: grid; grid-template-columns: auto 1fr; column-gap: 0.5rem; align-items: center; position: relative; }
.ds-bh__legs i { grid-row: 1 / 3; width: 0.8rem; height: 0.8rem; border-radius: 50%; background: rgb(127 140 150 / .5); }
.ds-bh__legs .is-done i { background: #2fb36b; }
.ds-bh__legs b { font-size: 0.85rem; }
.ds-bh__legs small { font-size: 0.75rem; color: #8796a3; }
.ds-bh__filters { display: flex; flex-wrap: wrap; align-items: center; gap: 0.4rem; }
.ds-bh__filters small { margin-left: auto; font-size: 0.75rem; color: #8796a3; }
.ds-bh__grid { display: grid; grid-template-columns: minmax(0, 1fr) 20rem; gap: 1rem; align-items: start; }
@media (max-width: 1100px) { .ds-bh__grid { grid-template-columns: 1fr; } }
.ds-bh__list { border-radius: 1rem; border: 1px solid rgb(127 140 150 / .3); overflow: hidden; }
.ds-bh__ev { width: 100%; display: grid; grid-template-columns: 4.6rem 2rem minmax(0, 1fr) 11rem 7rem; gap: 0.7rem; align-items: center; padding: 0.6rem 1rem; text-align: left; border-top: 1px solid rgb(127 140 150 / .18); }
.ds-bh__ev:first-child { border-top: 0; }
.ds-bh__ev:hover { background: rgb(127 140 150 / .07); }
.ds-bh__ev.is-sel { background: rgb(246 190 0 / .14); }
.ds-bh__ev.is-old { opacity: 0.75; }
.ds-bh__ev b { display: block; font-size: 0.85rem; }
.ds-bh__ev small { display: block; font-size: 0.75rem; color: #8796a3; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.ds-bh__ic { display: grid; place-items: center; width: 2rem; height: 2rem; border-radius: 50%; background: #e3f6ec; color: #11733f; }
.ds-bh__ev.is-info .ds-bh__ic { background: #e8f0fe; color: #1d4fbf; }
.ds-bh__ev.is-warn .ds-bh__ic { background: #fff3d6; color: #a06a00; }
.ds-bh__ev.is-bad .ds-bh__ic { background: #fdecea; color: #a3241b; }
.ds-bh__dev { font-size: 0.72rem; color: #8796a3; text-align: right; }
.ds-bh__side { position: sticky; top: 5rem; display: flex; flex-direction: column; gap: 0.4rem; padding: 1rem; border-radius: 1rem; border: 1px solid rgb(127 140 150 / .3); }
.ds-bh__side h3 { margin: 0; font-size: 1rem; font-weight: 700; }
.ds-bh__side > small { font-size: 0.78rem; color: #8796a3; }
.ds-bh__side dl { display: grid; grid-template-columns: 5.5rem 1fr; gap: 0.35rem 0.5rem; margin: 0.4rem 0 0; font-size: 0.82rem; }
.ds-bh__side dt { color: #8796a3; }
.ds-bh__side dd { margin: 0; font-weight: 600; }
.ds-bh__photo img { width: 100%; border-radius: 0.7rem; margin-top: 0.5rem; }
.ds-bh__none { padding: 1rem; font-size: 0.85rem; color: #8796a3; }

/* Part 61: Box says different, required photo, photo settings */
.ds-lc__open { width: 100%; margin-top: 0.4rem; padding: 0.6rem; border-radius: 0.9rem; border: 1.5px solid #ef9f27; color: #c77a00; font-weight: 800; font-size: 0.9rem; background: #fffaf0; position: relative; z-index: 1; }
.ds-lc__sent { margin: 0.4rem 0 0; padding: 0.55rem 0.75rem; border-radius: 0.8rem; background: #faeeda; color: #633806; font-size: 0.85rem; font-weight: 700; }
.dark .ds-lc__open { color: #fac775; background: #2a2416; }
.ds-lc { display: flex; flex-direction: column; gap: 0.45rem; margin-top: 0.4rem; padding: 0.8rem; border-radius: 1rem; background: #f1efe8; color: #2c2c2a; }
.ds-lc b { font-size: 0.95rem; }
.ds-lc > small { font-size: 0.78rem; color: #5f5e5a; }
.ds-lc__kinds { display: flex; flex-wrap: wrap; gap: 0.35rem; }
.ds-lc__kinds button { padding: 0.35rem 0.8rem; border-radius: 999px; border: 1px solid #b4b2a9; font-size: 0.8rem; font-weight: 700; color: #444441; background: #fff; }
.ds-lc__kinds button.is-on { background: #faeeda; border-color: #ba7517; color: #633806; }
.ds-lc input { width: 100%; padding: 0.55rem 0.7rem !important; border-radius: 0.6rem !important; border: 1px solid #b4b2a9 !important; background: #fff !important; color: #2c2c2a !important; font-size: 0.9rem !important; }
.ds-lc__two { display: grid; grid-template-columns: 1fr 1fr; gap: 0.4rem; }
.ds-lc__err { color: #a3241b !important; font-weight: 700; }
.ds-lc__hint { font-size: 0.75rem !important; }
.ds-lc__go { background: #ef9f27 !important; color: #412402 !important; }
.ds-lc__cancel { font-size: 0.85rem; font-weight: 700; color: #5f5e5a; padding: 0.3rem; }
.ds-lc__need { margin: 0.4rem 0 0; padding: 0.55rem 0.75rem; border-radius: 0.8rem; background: rgb(246 190 0 / .16); color: #8a6200; font-size: 0.85rem; font-weight: 700; }
.dark .ds-lc__need { color: #fac775; }
.ds-lc__need.is-nag { background: #fdecea; color: #a3241b; animation: ds-lc-shake .35s ease-in-out; }
@keyframes ds-lc-shake { 0%, 100% { transform: translateX(0); } 25% { transform: translateX(-6px); } 75% { transform: translateX(6px); } }
@media (prefers-reduced-motion: reduce) { .ds-lc__need.is-nag { animation: none; } }
.ds-ps__line { display: flex; align-items: center; gap: 1rem; flex-wrap: wrap; }
.ds-ps__line > .ds-ps__row { flex: 1; }
.ds-ps__req { display: flex; align-items: center; gap: 0.4rem; font-size: 0.82rem; font-weight: 600; }
.ds-ps__req.is-off { opacity: 0.45; }
.ds-lcp__row { display: grid; grid-template-columns: 9rem minmax(0, 1fr) minmax(0, 1fr) 6rem 16rem; gap: 0.8rem; align-items: center; padding: 0.7rem 1rem; border-top: 1px solid rgb(127 140 150 / .2); font-size: 0.85rem; }
.ds-lcp__row.is-head { border-top: 0; font-size: 0.72rem; font-weight: 700; color: #8796a3; }
.ds-lcp__row s { color: #8796a3; }
.ds-lcp__row small { display: block; font-size: 0.75rem; color: #8796a3; }
.ds-lcp__acts { display: flex; gap: 0.4rem; justify-content: flex-end; }
.ds-lcp__tabs { display: flex; gap: 0.4rem; margin-bottom: 0.6rem; }
.ds-lcp__tabs button { padding: 0.3rem 0.8rem; border-radius: 999px; border: 1px solid rgb(127 140 150 / .45); font-size: 0.8rem; font-weight: 600; }
.ds-lcp__tabs button.is-on { background: #0e2433; border-color: #0e2433; color: #fff; }

/* ===== Parts 62–63: voice, Sort to trips camera tools, route colour, sets ===== */
.ds-vm { display: grid; place-items: center; width: 2.4rem; height: 2.4rem; flex: none; border-radius: 50%; background: rgb(29 158 117 / .9); color: #fff; font-size: 1rem; box-shadow: inset 0 0 0 1px rgb(255 255 255 / .15); }
.ds-vm.is-off { background: rgb(120 130 140 / .55); }
.ds-vo { display: flex; flex-direction: column; gap: 1rem; }
.ds-vo__grid { display: grid; grid-template-columns: minmax(0, 1.25fr) minmax(0, 1fr); gap: 1rem; align-items: start; }
@media (max-width: 1100px) { .ds-vo__grid { grid-template-columns: 1fr; } }
.ds-vo__col { display: flex; flex-direction: column; gap: 1rem; }
.ds-vo__card { padding: 1rem 1.1rem; }
.ds-vo__card h3 { margin: 0 0 0.4rem; font-size: 0.95rem; font-weight: 700; }
.ds-vo__row { display: flex; align-items: center; gap: 0.7rem; padding: 0.55rem 0; border-top: 1px solid rgb(127 140 150 / .18); font-size: 0.88rem; }
.ds-vo__row:first-of-type { border-top: 0; }
.ds-vo__t { flex: 1; min-width: 0; }
.ds-vo__t small { display: block; font-size: 0.75rem; color: #8796a3; }
.ds-vo__row em { font-size: 0.8rem; color: #8796a3; white-space: nowrap; }
.ds-vo__play { flex: none; padding: 0.25rem 0.6rem; border-radius: 0.5rem; border: 1px solid rgb(127 140 150 / .45); font-size: 0.75rem; font-weight: 700; white-space: nowrap; }
.ds-vo__sw { position: relative; flex: none; width: 2.3rem; height: 1.35rem; }
.ds-vo__sw input { position: absolute; opacity: 0; inset: 0; margin: 0; cursor: pointer; z-index: 1; }
.ds-vo__sw span { position: absolute; inset: 0; border-radius: 999px; background: rgb(127 140 150 / .45); transition: background .15s; }
.ds-vo__sw span::after { content: ""; position: absolute; top: 2px; left: 2px; width: calc(1.35rem - 4px); height: calc(1.35rem - 4px); border-radius: 50%; background: #fff; transition: transform .15s; }
.ds-vo__sw input:checked + span { background: #1d9e75; }
.ds-vo__sw input:checked + span::after { transform: translateX(0.95rem); }
.ds-vo__sw input:focus-visible + span { outline: 2px solid #f6be00; outline-offset: 2px; }
.ds-vo__seg { display: flex; flex: none; border: 1px solid rgb(127 140 150 / .45); border-radius: 0.5rem; overflow: hidden; }
.ds-vo__seg button { padding: 0.25rem 0.65rem; font-size: 0.78rem; font-weight: 600; color: #8796a3; }
.ds-vo__seg button.is-on { background: #0e2433; color: #fff; }
.dark .ds-vo__seg button.is-on { background: #f6be00; color: #0e2433; }
.ds-vo__row input[type=range] { width: 9rem; accent-color: #1d9e75; }
.ds-vo__who p { margin: 0 0 0.4rem; font-size: 0.85rem; }
.ds-so__tools { position: absolute; z-index: 7; right: 0.75rem; top: 9.2rem; display: flex; flex-direction: column; gap: 0.5rem; }
.ds-so__tools button { width: 2.6rem; height: 2.6rem; border-radius: 50%; background: rgb(0 0 0 / .5); color: #fff; font-size: 0.95rem; font-weight: 800; box-shadow: inset 0 0 0 1px rgb(255 255 255 / .2); }
.ds-so__tools button.is-on { background: #f6be00; color: #0e2433; }
.ds-so__aim { position: absolute; z-index: 6; left: 0; right: 0; top: calc(50% + 4.4rem); margin: 0; text-align: center; font-size: 0.78rem; font-weight: 700; color: #fff; text-shadow: 0 1px 3px rgb(0 0 0 / .7); }
.ds-so__sheet.is-ok { background: var(--c, #1f7a4a); top: 42%; justify-content: center; text-align: center; border-radius: 1.75rem 1.75rem 0 0; animation: dsSoBig 1.5s ease-in-out both; }
/* the route colour fills the screen for a moment, then slides down so the camera shows again for the next box */
@keyframes dsSoBig { 0%, 60% { top: 7.6rem; } 100% { top: 42%; } }
@media (prefers-reduced-motion: reduce) { .ds-so__sheet.is-ok { animation: none; } }
.ds-so__sheet.is-ok .ds-so__grab { align-self: center; }
.ds-so__take { font-size: 0.85rem !important; opacity: .9; }
.ds-so__route { font-size: clamp(2.4rem, 12vw, 3.6rem) !important; font-weight: 900; letter-spacing: 0.01em; line-height: 1 !important; text-transform: uppercase; }
.ds-so__set { display: flex; flex-direction: column; gap: 0.2rem; padding: 0.65rem 0.8rem; border-radius: 0.9rem; background: #f1efe8; color: #2c2c2a; text-align: left; }
.ds-so__set > b { font-size: 0.92rem; }
.ds-so__set > small { font-size: 0.78rem; color: #5f5e5a; }
.ds-so__set.is-done { background: #e1f5ee; color: #085041; }
.ds-so__dots { display: flex; gap: 0.3rem; margin-top: 0.3rem; }
.ds-so__dots i { flex: 1; padding: 0.3rem 0; border-radius: 0.5rem; border: 1px dashed #b4b2a9; text-align: center; font-style: normal; font-size: 0.72rem; font-weight: 700; color: #5f5e5a; }
.ds-so__dots i.is-ok { border: 0; background: #1d9e75; color: #fff; }
.ds-so__dots i.is-now { border: 0; background: #185fa5; color: #fff; }
.ds-so__sets { display: flex; flex-direction: column; gap: 0.4rem; padding: 0.85rem 1rem; margin-bottom: 0.8rem; border-radius: 1rem; background: #faeeda; color: #633806; }
.ds-so__sets > b { font-size: 1rem; }
.ds-so__sets > small { font-size: 0.8rem; }
.ds-so__sets > span { display: flex; flex-direction: column; padding: 0.5rem 0.65rem; border-radius: 0.7rem; background: rgb(255 255 255 / .6); }
.ds-so__sets strong { font-size: 0.85rem; }
.ds-so__sets span small { font-size: 0.75rem; color: #854f0b; }

/* ===== Part 50: light theme of the Scan app and Driver app (generated by tools/lighttheme.py, do not edit by hand) ===== */
html[data-app-theme="light"] .ds-sa { background: radial-gradient(120% 70% at 0% 0%, #ffffff 0%, #eef2f5 60%); color-scheme: light; --sa-ok: #17a673; --sa-bad: #c8372b; --sa-wet: #2f6fb0; --sa-warn: #b26b00; }
html[data-app-theme="light"] .ds-result { background: #ffffff; box-shadow: 0 1px 2px rgb(14 36 51 / 0.06), 0 0 0 1px rgb(14 36 51 / 0.05); }
html[data-app-theme="light"] .dark .ds-result { background: #ffffff; }
html[data-app-theme="light"] .ds-result__icon { color: var(--ds-tone); }
html[data-app-theme="light"] .ds-result__eyebrow { color: var(--ds-tone); }
html[data-app-theme="light"] .ds-result__invoice { color: var(--ds-navy); }
html[data-app-theme="light"] .dark .ds-result__invoice { color: #0e2433; }
html[data-app-theme="light"] .ds-result__message { color: var(--ds-navy); }
html[data-app-theme="light"] .dark .ds-result__message { color: #0e2433; }
html[data-app-theme="light"] .ds-result__chip { background: var(--ds-navy); color: var(--ds-signal); }
html[data-app-theme="light"] .ds-result__grid { border-top: 1px dashed rgb(14 36 51 / 0.15); }
html[data-app-theme="light"] .ds-result__grid dt { color: var(--ds-steel); }
html[data-app-theme="light"] .ds-result__grid dd { color: rgb(14 36 51 / 0.18); }
html[data-app-theme="light"] .dark .ds-result__grid dd { color: rgb(14 36 51 / 0.18); }
html[data-app-theme="light"] .ds-driver { color: var(--ds-navy); }
html[data-app-theme="light"] .dark .ds-driver { color: #0e2433; }
html[data-app-theme="light"] .ds-driver__muted { color: #5b6e7c; }
html[data-app-theme="light"] .ds-driver__soft { color: var(--ds-steel); }
html[data-app-theme="light"] .ds-driver__trip { background: var(--ds-navy); color: #0e2433; }
html[data-app-theme="light"] .ds-driver__trip .ds-driver__soft { color: #5b6e7c; }
html[data-app-theme="light"] .ds-driver__pill { background: var(--ds-signal); color: var(--ds-navy); }
html[data-app-theme="light"] .ds-driver__progress-head { color: #5b6e7c; }
html[data-app-theme="light"] .ds-driver__progress-head strong { color: #0e2433; }
html[data-app-theme="light"] .ds-driver__left { color: var(--ds-signal); }
html[data-app-theme="light"] .ds-driver__warn { color: #a30000; }
html[data-app-theme="light"] .ds-driver__trip--done { background: var(--ds-ok); }
html[data-app-theme="light"] .ds-driver__done-sub { color: #0e2433; }
html[data-app-theme="light"] .ds-driver__card { background: #ffffff; box-shadow: 0 0 0 1px rgb(14 36 51 / 0.06); }
html[data-app-theme="light"] .dark .ds-driver__card { background: #ffffff; }
html[data-app-theme="light"] .ds-driver__action { background: #ffffff; color: var(--ds-navy); box-shadow: inset 0 0 0 1.5px #d5dde3; }
html[data-app-theme="light"] .ds-driver__action--primary { background: var(--ds-signal); box-shadow: none; }
html[data-app-theme="light"] .ds-driver__action:focus-visible { outline: 3px solid var(--ds-navy); }
html[data-app-theme="light"] .ds-driver__count { background: var(--ds-signal); color: var(--ds-navy); }
html[data-app-theme="light"] .ds-stop { background: #ffffff; box-shadow: 0 0 0 1px rgb(14 36 51 / 0.06); }
html[data-app-theme="light"] .dark .ds-stop { background: #ffffff; }
html[data-app-theme="light"] .ds-stop--priority { background: #fff8db; box-shadow: inset 0 0 0 1.5px var(--ds-signal); }
html[data-app-theme="light"] .ds-stop--problem { box-shadow: inset 0 0 0 1.5px #f2c4c4; }
html[data-app-theme="light"] .ds-stop--soft { background: var(--ds-deck); box-shadow: none; }
html[data-app-theme="light"] .dark .ds-stop--priority, html[data-app-theme="light"] .dark .ds-stop--soft { background: #ffffff; }
html[data-app-theme="light"] .ds-stop__label { color: #b02e2e; }
html[data-app-theme="light"] .ds-stop__address, html[data-app-theme="light"] .ds-stop__remark { color: #5b6e7c; }
html[data-app-theme="light"] .dark .ds-stop__address, html[data-app-theme="light"] .dark .ds-stop__remark { color: #5b6e7c; }
html[data-app-theme="light"] .ds-stop__count { color: #2f6f9f; }
html[data-app-theme="light"] .ds-stop__call { background: var(--ds-navy); color: #0e2433; }
html[data-app-theme="light"] .ds-driver__areas { background: #ffffff; box-shadow: 0 0 0 1px rgb(14 36 51 / 0.06); }
html[data-app-theme="light"] .dark .ds-driver__areas { background: #ffffff; }
html[data-app-theme="light"] .ds-driver__area + .ds-driver__area { border-top: 1px solid #e8edf1; }
html[data-app-theme="light"] .ds-driver__area-name span, html[data-app-theme="light"] .ds-driver__area-count span { color: var(--ds-steel); }
html[data-app-theme="light"] .ds-driver__chev { color: var(--ds-steel); }
html[data-app-theme="light"] .ds-driver__list { background: #ffffff; box-shadow: 0 0 0 1px rgb(14 36 51 / 0.06); }
html[data-app-theme="light"] .dark .ds-driver__list { background: #ffffff; }
html[data-app-theme="light"] .ds-driver__done-row + .ds-driver__done-row { border-top: 1px solid #e8edf1; }
html[data-app-theme="light"] .ds-driver__nophoto { background: #e4e9ed; color: var(--ds-steel); }
html[data-app-theme="light"] .ds-driver__done-text span, html[data-app-theme="light"] .ds-driver__done-when span:last-child { color: var(--ds-steel); }
html[data-app-theme="light"] .ds-driver__ok { color: var(--ds-ok); }
html[data-app-theme="light"] .ds-driver__empty { border: 2px dashed #c9d3da; }
html[data-app-theme="light"] .ds-driver__empty p { color: #5b6e7c; }
html[data-app-theme="light"] .dark .ds-driver__empty p { color: #5b6e7c; }
html[data-app-theme="light"] .ds-driver__empty-icon { background: var(--ds-navy); color: var(--ds-signal); }
html[data-app-theme="light"] .ds-driver__undo > span { color: var(--ds-steel); }
html[data-app-theme="light"] .ds-driver__locked { color: var(--ds-steel); }
html[data-app-theme="light"] .ds-sa { --sa-text: #0e2433; --sa-muted: #5b6e7c; --sa-line: rgb(14 36 51 / 0.12); --sa-glass: #ffffff; --sa-gold: #f6be00; --sa-ok: #34c38f; --sa-bad: #ff6b5e; --sa-wet: #5aa8ff; --sa-warn: #f0a93b; color: var(--sa-text); background: radial-gradient(120% 70% at 0% 0%, #ffffff 0%, #ffffff 55%); }
html[data-app-theme="light"] .ds-sa__hello small { color: var(--sa-muted); }
html[data-app-theme="light"] .ds-sa__avatar { color: #0a1219; background: linear-gradient(135deg, #f6be00, #e08a00); }
html[data-app-theme="light"] .ds-sa__today { background: var(--sa-glass); box-shadow: inset 0 0 0 1px var(--sa-line); }
html[data-app-theme="light"] .ds-sa__today dt { color: var(--sa-muted); }
html[data-app-theme="light"] .ds-sa .is-bad { color: #c8372b; }
html[data-app-theme="light"] .ds-sa__ring circle { fill: none; }
html[data-app-theme="light"] .ds-sa__ring .is-track { stroke: rgb(14 36 51 / 0.13); }
html[data-app-theme="light"] .ds-sa__ring .is-fill { stroke: var(--sa-gold); }
html[data-app-theme="light"] .ds-sa__ring .is-fill.is-ok { stroke: var(--sa-ok); }
html[data-app-theme="light"] .ds-sa__ring > span small { color: var(--sa-muted); }
html[data-app-theme="light"] .ds-sa__ring.is-big i { background: rgb(52 195 143 / 0.14); color: var(--sa-ok); }
html[data-app-theme="light"] .ds-sa__label { color: var(--sa-muted); }
html[data-app-theme="light"] .ds-sa__list { background: var(--sa-glass); box-shadow: inset 0 0 0 1px var(--sa-line); }
html[data-app-theme="light"] .ds-sa__row { color: inherit; }
html[data-app-theme="light"] .ds-sa__row + .ds-sa__row { box-shadow: inset 0 1px 0 var(--sa-line); }
html[data-app-theme="light"] .ds-sa__row:active { background: #ffffff; }
html[data-app-theme="light"] .ds-sa__chip { color: var(--sa-gold); background: rgb(246 190 0 / 0.1); box-shadow: inset 0 0 0 1px rgb(246 190 0 / 0.18); }
html[data-app-theme="light"] .ds-sa__rowtext small { color: var(--sa-muted); }
html[data-app-theme="light"] .ds-sa__chev { color: #5b6e7c; }
html[data-app-theme="light"] .ds-sa__foot { color: var(--sa-muted); }
html[data-app-theme="light"] .ds-sa__online i { background: var(--sa-ok); box-shadow: 0 0 0 4px rgb(52 195 143 / 0.18); }
html[data-app-theme="light"] .ds-sa__footlinks button { color: var(--sa-muted); }
html[data-app-theme="light"] .ds-sa__note { background: #ffffff; color: #5b6e7c; }
html[data-app-theme="light"] .ds-sa__pill { background: #ffffff; color: inherit; }
html[data-app-theme="light"] .ds-sa__title small { color: var(--sa-muted); }
html[data-app-theme="light"] .ds-sa__choice { color: inherit; background: var(--sa-glass); box-shadow: inset 0 0 0 1px var(--sa-line); }
html[data-app-theme="light"] .ds-sa__choicetext small { color: var(--sa-muted); }
html[data-app-theme="light"] .ds-sa__choicetext .is-num { color: #5b6e7c; }
html[data-app-theme="light"] .ds-sa__back { background: rgb(14 36 51 / 0.35); color: var(--sa-text); }
html[data-app-theme="light"] .ds-sa__count small { color: #5b6e7c; }
html[data-app-theme="light"] .ds-sa__sheet { background: rgb(255 255 255 / 0.98); box-shadow: 0 -20px 50px rgb(14 36 51 / 0.18), inset 0 1px 0 rgb(14 36 51 / 0.13); }
html[data-app-theme="light"] .ds-sa__sheet.is-bad { background: rgb(255 255 255 / 0.98); box-shadow: 0 -20px 50px rgb(14 36 51 / 0.18), inset 0 1px 0 rgb(255 107 94 / 0.25); }
html[data-app-theme="light"] .ds-sa__sheet.is-warn { background: rgb(255 255 255 / 0.98); }
html[data-app-theme="light"] .ds-sa__grab { background: rgb(14 36 51 / 0.35); }
html[data-app-theme="light"] .ds-sa__hit small { color: #10935f; }
html[data-app-theme="light"] .ds-sa__sheet.is-bad .ds-sa__hit small { color: #a30f00; }
html[data-app-theme="light"] .ds-sa__sheet.is-warn .ds-sa__hit small { color: #a36200; }
html[data-app-theme="light"] .ds-sa__hit em { background: #ffffff; color: #5b6e7c; }
html[data-app-theme="light"] .ds-sa__mark.is-ok { background: var(--sa-ok); color: #0a1219; }
html[data-app-theme="light"] .ds-sa__mark.is-bad { background: var(--sa-bad); color: #ffffff; }
html[data-app-theme="light"] .ds-sa__mark.is-warn { background: var(--sa-warn); color: #0a1219; }
html[data-app-theme="light"] .ds-sa__msg { color: #5b6e7c; }
html[data-app-theme="light"] .ds-sa__who { background: #ffffff; }
html[data-app-theme="light"] .ds-sa__who > span:first-child { background: rgb(14 36 51 / 0.35); }
html[data-app-theme="light"] .ds-sa__who small { color: var(--sa-muted); }
html[data-app-theme="light"] .ds-sa__seg { background: #ffffff; }
html[data-app-theme="light"] .ds-sa__segthumb { background: var(--sa-ok); }
html[data-app-theme="light"] .ds-sa__segthumb.is-damaged { background: var(--sa-bad); }
html[data-app-theme="light"] .ds-sa__segthumb.is-wet { background: var(--sa-wet); }
html[data-app-theme="light"] .ds-sa__segthumb.is-open { background: var(--sa-warn); }
html[data-app-theme="light"] .ds-sa__seg button { color: #5b6e7c; }
html[data-app-theme="light"] .ds-sa__seg button.is-on { color: #0a1219; }
html[data-app-theme="light"] .ds-sa__seg i.is-good { background: var(--sa-ok); }
html[data-app-theme="light"] .ds-sa__seg i.is-damaged { background: var(--sa-bad); }
html[data-app-theme="light"] .ds-sa__seg i.is-wet { background: var(--sa-wet); }
html[data-app-theme="light"] .ds-sa__seg i.is-open { background: var(--sa-warn); }
html[data-app-theme="light"] .ds-sa__seg button.is-on i { background: #ffffff; }
html[data-app-theme="light"] .ds-sa__note-in { border: 0; background: #ffffff; color: var(--sa-text); box-shadow: inset 0 0 0 1px rgb(14 36 51 / 0.13); }
html[data-app-theme="light"] .ds-sa__addphoto { background: #ffffff; box-shadow: inset 0 0 0 1px rgb(14 36 51 / 0.16); color: var(--sa-text); }
html[data-app-theme="light"] .ds-sa__err { color: #a30f00; }
html[data-app-theme="light"] .ds-sa__primary { background: var(--sa-gold); color: #0a1219; }
html[data-app-theme="light"] .ds-sa__secondary { background: #ffffff; color: var(--sa-text); }
html[data-app-theme="light"] .ds-sa__done > p { color: var(--sa-muted); }
html[data-app-theme="light"] .ds-sa__totals { background: var(--sa-glass); box-shadow: inset 0 0 0 1px var(--sa-line); }
html[data-app-theme="light"] .ds-sa__totals span + span { box-shadow: inset 1px 0 0 var(--sa-line); }
html[data-app-theme="light"] .ds-sa__totals small { color: var(--sa-muted); }
html[data-app-theme="light"] .ds-sa__waiting { color: var(--sa-gold); background: rgb(246 190 0 / 0.12); }
html[data-app-theme="light"] .ds-sa__waiting.is-none { color: var(--sa-muted); background: #ffffff; }
html[data-app-theme="light"] .ds-sa__choice.is-finished .ds-sa__ring .is-fill { stroke: var(--sa-ok); }
html[data-app-theme="light"] .ds-sa__more { color: var(--sa-muted); }
html[data-app-theme="light"] .ds-sa__avatar.is-green { background: linear-gradient(135deg, #34c38f, #1f9a6c); }
html[data-app-theme="light"] .ds-sa__ring .is-fill.is-green { stroke: var(--sa-ok); }
html[data-app-theme="light"] .ds-sa__today dd.is-ok { color: #10935f; }
html[data-app-theme="light"] .ds-sa__today dd.is-warn { color: var(--sa-warn); }
html[data-app-theme="light"] .ds-dr__scanbtn { box-shadow: 0 14px 34px rgb(246 190 0 / 0.22); }
html[data-app-theme="light"] .ds-dr__labelrow button { color: var(--sa-gold); }
html[data-app-theme="light"] .ds-sa__list.is-warn { box-shadow: inset 0 0 0 1px rgb(240 169 59 / 0.35); }
html[data-app-theme="light"] .ds-sa__list.is-warn .ds-sa__rowtext strong { color: #a36200; }
html[data-app-theme="light"] .ds-dr__undo { background: rgb(14 36 51 / 0.35); color: var(--sa-text); }
html[data-app-theme="light"] .ds-dr__office { color: var(--sa-muted); }
html[data-app-theme="light"] .ds-dr__crew { background: #ffffff; color: #5b6e7c; }
html[data-app-theme="light"] .ds-dr__crew i { background: rgb(14 36 51 / 0.35); color: var(--sa-text); }
html[data-app-theme="light"] .ds-dr__celebrate p { color: var(--sa-muted); }
html[data-app-theme="light"] .ds-sa__empty { background: var(--sa-glass); box-shadow: inset 0 0 0 1px var(--sa-line); }
html[data-app-theme="light"] .ds-sa__empty-icon { background: rgb(246 190 0 / 0.1); color: var(--sa-gold); }
html[data-app-theme="light"] .ds-sa__empty p { color: var(--sa-muted); }
html[data-app-theme="light"] .ds-dr__scanmini { background: var(--sa-gold); color: #0a1219; }
html[data-app-theme="light"] .ds-dr__search { background: #ffffff; box-shadow: inset 0 0 0 1px var(--sa-line); color: var(--sa-muted); }
html[data-app-theme="light"] .ds-dr__search input { border: 0; outline: 0; background: transparent; color: var(--sa-text); }
html[data-app-theme="light"] .ds-sa__segthumb.is-light { background: var(--sa-text); }
html[data-app-theme="light"] .ds-dr__card { background: var(--sa-glass); box-shadow: inset 0 0 0 1px var(--sa-line); }
html[data-app-theme="light"] .ds-dr__cardmain { color: inherit; }
html[data-app-theme="light"] .ds-dr__cardtop em { color: #5b6e7c; background: #ffffff; }
html[data-app-theme="light"] .ds-dr__cardtop em.is-ok { color: #10935f; background: rgb(52 195 143 / 0.14); }
html[data-app-theme="light"] .ds-dr__cardtop em.is-warn { color: #a36200; background: rgb(240 169 59 / 0.14); }
html[data-app-theme="light"] .ds-dr__cardmain small { color: var(--sa-muted); }
html[data-app-theme="light"] .ds-dr__call { background: rgb(52 195 143 / 0.14); color: var(--sa-ok); }
html[data-app-theme="light"] .ds-dr__toast { background: rgb(255 255 255 / 0.96); box-shadow: 0 16px 40px rgb(14 36 51 / 0.18), inset 0 0 0 1px rgb(52 195 143 / 0.4); }
html[data-app-theme="light"] .ds-dr__toast small { color: #1b885a; }
html[data-app-theme="light"] .ds-dr__toast button { background: rgb(14 36 51 / 0.35); color: var(--sa-text); }
html[data-app-theme="light"] .ds-dr__toast circle { fill: none; }
html[data-app-theme="light"] .ds-dr__toast .is-track { stroke: rgb(14 36 51 / 0.18); }
html[data-app-theme="light"] .ds-dr__toast .is-fill { stroke: var(--sa-gold); }
html[data-app-theme="light"] .ds-dr__ontruck { background: rgb(52 195 143 / 0.14); color: #10935f; }
html[data-app-theme="light"] .ds-dr__tags strong { color: #5b6e7c; }
html[data-app-theme="light"] .ds-dr__tags em { background: #ffffff; color: #5b6e7c; }
html[data-app-theme="light"] .ds-dr__receiver span { color: #5b6e7c; }
html[data-app-theme="light"] .ds-dr__two a { background: #ffffff; color: var(--sa-text); }
html[data-app-theme="light"] .ds-dr__meta { color: var(--sa-muted); }
html[data-app-theme="light"] .ds-dr__prev { color: #a36200; }
html[data-app-theme="light"] .ds-sa__primary.is-green { background: var(--sa-ok); }
html[data-app-theme="light"] .ds-sa__primary.is-amber { background: var(--sa-warn); }
html[data-app-theme="light"] .ds-sa__primary.is-off { background: rgb(14 36 51 / 0.35); color: var(--sa-muted); }
html[data-app-theme="light"] .ds-dr__link { color: var(--sa-muted); }
html[data-app-theme="light"] .ds-dr__sheethead small { color: var(--sa-muted); }
html[data-app-theme="light"] .ds-dr__sheethead.is-warn small { color: #845c1f; }
html[data-app-theme="light"] .ds-dr__sheethead > span { color: #5b6e7c; }
html[data-app-theme="light"] .ds-dr__proof b { background: rgb(255 255 255 / 0.90); }
html[data-app-theme="light"] .ds-dr__proof button { background: rgb(255 255 255 / 0.90); color: #0e2433; }
html[data-app-theme="light"] .ds-dr__proof em { background: rgb(255 255 255 / 0.90); color: #0e2433; }
html[data-app-theme="light"] .ds-dr__other { background: rgb(255 196 61 / 0.14); box-shadow: inset 0 0 0 1px rgb(255 196 61 / 0.45); }
html[data-app-theme="light"] .ds-dr__other b { color: #a36c00; }
html[data-app-theme="light"] .ds-dr__other small { color: var(--sa-text); }
html[data-app-theme="light"] .ds-dr__other button { background: #ffc43d; color: #0a1219; }
html[data-app-theme="light"] .ds-dr__other button.is-x { background: rgb(14 36 51 / 0.35); color: #0e2433; }
html[data-app-theme="light"] .ds-dr__add { background: #ffffff; box-shadow: inset 0 0 0 1.5px rgb(14 36 51 / 0.18); color: var(--sa-text); }
html[data-app-theme="light"] .ds-dr__chips button { background: #ffffff; color: var(--sa-text); }
html[data-app-theme="light"] .ds-dr__chips button.is-on { background: var(--sa-warn); color: #0a1219; }
html[data-app-theme="light"] .ds-sa__sheet.is-warn .ds-sa__note-in { background: #ffffff; }
html[data-app-theme="light"] .ds-dr__risk { background: rgb(240 169 59 / 0.14); box-shadow: inset 0 0 0 1px rgb(240 169 59 / 0.4); color: #a36200; }
html[data-app-theme="light"] .ds-dr__risk b { color: #a36200; }
html[data-app-theme="light"] .ds-dr__voice { background: rgb(108 85 217 / 0.16); }
html[data-app-theme="light"] .ds-dr__voice button { background: #8b78ff; color: #ffffff; }
html[data-app-theme="light"] .ds-dr__voice button.is-on { background: #ff6b5e; }
html[data-app-theme="light"] .ds-dr__voice small { color: #1700a3; }
html[data-app-theme="light"] .ds-sa__aiflag { background: rgb(108 85 217 / 0.2); box-shadow: inset 0 0 0 1px rgb(139 120 255 / 0.5); color: #0e2433; }
html[data-app-theme="light"] .ds-sa__aiflag small { color: #1700a3; }
html[data-app-theme="light"] .ds-sa__aiflag button { background: #ff6b5e; color: #ffffff; }
html[data-app-theme="light"] .ds-sa__aiflag button.is-plain { background: rgb(14 36 51 / 0.35); }
html[data-app-theme="light"] .ds-sa__aibadge { background: #8b78ff; color: #ffffff; }
html[data-app-theme="light"] .ds-ld__next { background: #eef4fb; box-shadow: inset 0 0 0 1px #c8dcf2; color: #0e2433; }
html[data-app-theme="light"] .ds-ld__next small { color: #1f5f9e; }
html[data-app-theme="light"] .ds-ld__next small b { background: #1f5f9e; color: #ffffff; }
html[data-app-theme="light"] .ds-ld__next small b.is-middle { background: #4b3aa8; }
html[data-app-theme="light"] .ds-ld__next small b.is-back { background: #8a5a00; }
html[data-app-theme="light"] .ds-ld__next.is-dark { background: rgb(255 255 255 / 0.90); box-shadow: inset 0 0 0 1px rgb(140 196 255 / .35); color: #0e2433; }
html[data-app-theme="light"] .ds-ld__next.is-dark small { color: #004fa3; }
html[data-app-theme="light"] .ds-ld__early { background: #fff1d6; color: #7a5200; }
html[data-app-theme="light"] .ds-ld__kicker { color: #a36200; }
html[data-app-theme="light"] .ds-ld__spot { background: rgb(140 196 255 / .14); color: #004fa3; }
html[data-app-theme="light"] .ds-ld__spot span { color: #5b6e7c; }
html[data-app-theme="light"] .ds-ld__spot.is-middle { background: rgb(176 160 255 / .14); color: #1b00a3; }
html[data-app-theme="light"] .ds-ld__spot.is-back { background: rgb(240 169 59 / .14); color: #a36200; }
html[data-app-theme="light"] .ds-nav__next { background: rgb(246 190 0 / .1); box-shadow: inset 0 0 0 1px rgb(246 190 0 / .35); }
html[data-app-theme="light"] .ds-nav__next small { color: #a37a00; }
html[data-app-theme="light"] .ds-nav__next em { color: #5b6e7c; }
html[data-app-theme="light"] .ds-nav__next button { background: var(--sa-gold, #f6be00); color: #0a1219; }
html[data-app-theme="light"] .ds-nav__no { background: rgb(14 36 51 / 0.35); }
html[data-app-theme="light"] .ds-nav__no.is-next { background: #f6be00; color: #0a1219; }
html[data-app-theme="light"] .ds-nav__no.is-prio { box-shadow: 0 0 0 2px #d9534a; }
html[data-app-theme="light"] .ds-nav__go { background: rgb(140 196 255 / .14); color: #004fa3; }
html[data-app-theme="light"] .ds-nav__hint { color: #5b6e7c; }
html[data-app-theme="light"] .ds-nav__hint button { color: #004fa3; }
html[data-app-theme="light"] .ds-nav__veil { background: rgb(14 36 51 / 0.35); }
html[data-app-theme="light"] .ds-nav__sheet { background: #ffffff; color: #0e2433; }
html[data-app-theme="light"] .ds-nav__sheet > small { color: #5b6e7c; }
html[data-app-theme="light"] .ds-nav__addr { color: #5b6e7c; }
html[data-app-theme="light"] .ds-nav__chips em { background: rgb(14 36 51 / 0.35); }
html[data-app-theme="light"] .ds-nav__app { background: #ffffff; color: #0e2433; }
html[data-app-theme="light"] .ds-nav__app small { color: #5b6e7c; }
html[data-app-theme="light"] .ds-nav__app .is-waze { background: #33ccff; color: #0a1219; }
html[data-app-theme="light"] .ds-nav__app .is-google { background: #ffffff; color: #1a73e8; }
html[data-app-theme="light"] .ds-nav__app .is-apple { background: #e9eef2; color: #0e2433; }
html[data-app-theme="light"] .ds-nav__remember { color: #5b6e7c; }
html[data-app-theme="light"] .ds-nav__soft { background: rgb(140 196 255 / .12); color: #004fa3; }
html[data-app-theme="light"] .ds-nav__soft.is-warn { background: rgb(240 169 59 / .14); color: #a36200; }
html[data-app-theme="light"] .ds-nav__back { background: rgb(52 195 143 / .1); box-shadow: inset 0 0 0 1px rgb(52 195 143 / .4); }
html[data-app-theme="light"] .ds-nav__back small { color: #099b63; }
html[data-app-theme="light"] .ds-nav__back > span { color: #5b6e7c; }
html[data-app-theme="light"] .ds-nav__link { color: #5b6e7c; }
html[data-app-theme="light"] .ds-trk__ask { background: rgb(140 196 255 / .07); box-shadow: inset 0 0 0 1px rgb(140 196 255 / .25); }
html[data-app-theme="light"] .ds-trk__pin { background: rgb(140 196 255 / .14); }
html[data-app-theme="light"] .ds-trk__ask p { color: #5b6e7c; }
html[data-app-theme="light"] .ds-trk__ask li { background: #ffffff; }
html[data-app-theme="light"] .ds-trk__ask li b { color: #099b63; }
html[data-app-theme="light"] .ds-trk__ask li i { color: #004fa3; }
html[data-app-theme="light"] .ds-trk__ask small { color: #5b6e7c; }
html[data-app-theme="light"] .ds-sa__help { color: var(--sa-gold); background: rgb(246 190 0 / 0.12); box-shadow: inset 0 0 0 1px rgb(246 190 0 / 0.35); }
html[data-app-theme="light"] .ds-fd__home { background: var(--sa-glass); box-shadow: inset 0 0 0 1px var(--sa-line); color: var(--sa-text); }
html[data-app-theme="light"] .ds-fd__home > span:first-child { background: rgb(246 190 0 / .14); }
html[data-app-theme="light"] .ds-fd__home small { color: var(--sa-muted); }
html[data-app-theme="light"] .ds-fd__top small { color: var(--sa-muted); }
html[data-app-theme="light"] .ds-fd__back { background: #ffffff; color: var(--sa-text); }
html[data-app-theme="light"] .ds-fd__dots i { background: rgb(14 36 51 / 0.35); }
html[data-app-theme="light"] .ds-fd__dots i.is-done { background: var(--sa-ok); }
html[data-app-theme="light"] .ds-fd__dots i.is-on { background: var(--sa-gold); }
html[data-app-theme="light"] .ds-fd__cash { background: rgb(52 195 143 / .1); }
html[data-app-theme="light"] .ds-fd__cash small { color: var(--sa-muted); }
html[data-app-theme="light"] .ds-fd__intro p { color: var(--sa-muted); }
html[data-app-theme="light"] .ds-fd__big { background: #ffffff; }
html[data-app-theme="light"] .ds-fd__big.is-ok { background: rgb(52 195 143 / .16); color: var(--sa-ok); }
html[data-app-theme="light"] .ds-fd__tin { background: rgb(246 190 0 / .1); color: var(--sa-text) !important; }
html[data-app-theme="light"] .ds-fd__thumb { background: var(--sa-glass); color: var(--sa-muted); }
html[data-app-theme="light"] .ds-fd__warn { background: rgb(240 169 59 / .14); color: #a36800; }
html[data-app-theme="light"] .ds-fd__warn.is-bad { background: rgb(255 107 94 / .15); color: #a30f00; }
html[data-app-theme="light"] .ds-fd__seg { background: #ffffff; }
html[data-app-theme="light"] .ds-fd__seg button { color: var(--sa-muted); }
html[data-app-theme="light"] .ds-fd__seg button.is-on { background: var(--sa-gold); color: #0a1219; }
html[data-app-theme="light"] .ds-fd__form small { color: var(--sa-muted); }
html[data-app-theme="light"] .ds-fd__form input { border: 0; background: #ffffff; color: var(--sa-text); }
html[data-app-theme="light"] .ds-fd__form input:focus { outline: 2px solid var(--sa-gold); }
html[data-app-theme="light"] .ds-fd__kml { background: var(--sa-glass); box-shadow: inset 0 0 0 1px var(--sa-line); }
html[data-app-theme="light"] .ds-fd__kml span + span { box-shadow: inset 1px 0 0 var(--sa-line); }
html[data-app-theme="light"] .ds-fd__kml small { color: var(--sa-muted); }
html[data-app-theme="light"] .ds-sx__tile { background: var(--sx, #1d6fb8); color: #ffffff; }
html[data-app-theme="light"] .ds-sx__setrows { color: var(--sa-text); }
html[data-app-theme="light"] .ds-sx__setadd { background: #f6be00; color: #0a1219; }
html[data-app-theme="light"] .ds-sx__here { background: rgb(246 140 0 / .16); color: #a35c00; }
html[data-app-theme="light"] .ds-sx__set { background: #ffffff; }
html[data-app-theme="light"] .ds-sx__set small { color: var(--sa-muted); }
html[data-app-theme="light"] .ds-sx__set.is-done { background: rgb(52 195 143 / .14); }
html[data-app-theme="light"] .ds-sx__set.is-split { background: rgb(240 169 59 / .14); }
html[data-app-theme="light"] .ds-sx__set.is-split small { color: #a36800; }
html[data-app-theme="light"] .ds-sx__dots i { background: rgb(14 36 51 / 0.35); }
html[data-app-theme="light"] .ds-sx__dots i.is-on { background: var(--sa-ok); }
html[data-app-theme="light"] .ds-sx__link { color: var(--sa-gold); }
html[data-app-theme="light"] .ds-sx__team span { background: #ffffff; color: var(--sa-muted); }
html[data-app-theme="light"] .ds-sx__team span.is-me { color: var(--sa-gold); box-shadow: inset 0 0 0 1px rgb(246 190 0 / .4); }
html[data-app-theme="light"] .ds-sx__team b { color: var(--sa-text); }
html[data-app-theme="light"] .ds-sx__truck { background: rgb(232 89 12 / .16); box-shadow: inset 0 0 0 1px rgb(232 89 12 / .5); }
html[data-app-theme="light"] .ds-sx__truck.is-paused { background: #ffffff; box-shadow: inset 0 0 0 1px var(--sa-line); }
html[data-app-theme="light"] .ds-sx__truckhead button { background: rgb(14 36 51 / 0.35); color: var(--sa-text); }
html[data-app-theme="light"] .ds-sx__truckn { color: var(--sa-muted); }
html[data-app-theme="light"] .ds-sx__truckn b { color: var(--sa-text); }
html[data-app-theme="light"] .ds-sx__picker { background: #ffffff; }
html[data-app-theme="light"] .ds-sx__picker > button:not(.ds-sx__link) { background: #ffffff; color: var(--sa-text); }
html[data-app-theme="light"] .ds-sx__picker small, html[data-app-theme="light"] .ds-sx__picker p { color: var(--sa-muted); }
html[data-app-theme="light"] .ds-sx__open { background: rgb(240 169 59 / .1); box-shadow: inset 0 0 0 1px rgb(240 169 59 / .4); }
html[data-app-theme="light"] .ds-sx__open > small { color: var(--sa-muted); }
html[data-app-theme="light"] .ds-sx__miss { background: #ffffff; }
html[data-app-theme="light"] .ds-sx__miss small { color: var(--sa-muted); }
html[data-app-theme="light"] .ds-sx__why button { background: rgb(14 36 51 / 0.35); color: var(--sa-muted); }
html[data-app-theme="light"] .ds-sx__why button.is-on { background: var(--sa-gold); color: #0a1219; }
html[data-app-theme="light"] .ds-ws__wh { color: #5b6e7c; }
html[data-app-theme="light"] .ds-ws select, html[data-app-theme="light"] .ds-ws input[type=text], html[data-app-theme="light"] .ds-ws textarea { border: 1px solid #d5dde3; background: #ffffff; color: inherit; }
html[data-app-theme="light"] .dark .ds-ws select, html[data-app-theme="light"] .dark .ds-ws input[type=text], html[data-app-theme="light"] .dark .ds-ws textarea { background: #ffffff; border-color: rgb(14 36 51 / 0.18); }
html[data-app-theme="light"] .ds-ws__row { border-top: 1px solid rgb(14 36 51 / 0.06); }
html[data-app-theme="light"] .dark .ds-ws__row { border-color: rgb(14 36 51 / 0.11); }
html[data-app-theme="light"] .ds-ws__row.is-head { border-top: 0; color: #5b6e7c; }
html[data-app-theme="light"] .ds-ws__code input { color: #0e2433 !important; background: var(--c) !important; border-color: var(--c) !important; }
html[data-app-theme="light"] .ds-ws__muted { color: #5b6e7c; }
html[data-app-theme="light"] .ds-ws__del { color: #c8372d; }
html[data-app-theme="light"] .ds-ws__del:hover { background: #fde8e6; }
html[data-app-theme="light"] .ds-ws__empty p { color: #5b6e7c; }
html[data-app-theme="light"] .ds-ws__err { color: #c8372d; }
html[data-app-theme="light"] .ds-ws__toggle small { color: #5b6e7c; }
html[data-app-theme="light"] .ds-ws__result { background: color-mix(in srgb, var(--c) 12%, transparent); box-shadow: inset 0 0 0 1px color-mix(in srgb, var(--c) 40%, transparent); }
html[data-app-theme="light"] .ds-ws__result > strong { background: var(--c); color: #0e2433; }
html[data-app-theme="light"] .ds-ws__result small { color: #5b6e7c; }
html[data-app-theme="light"] .ds-sx__stop { background: rgb(255 107 94 / .15); color: #a30f00; }
html[data-app-theme="light"] .ds-ws__badge { background: var(--c); color: #0e2433; }
html[data-app-theme="light"] .ds-sa__size { background: rgb(246 190 0 / 0.18) !important; color: #9a6f00 !important; }
html[data-app-theme="light"] .ds-sa__count small.ds-sa__space { color: #9a6f00; }
html[data-app-theme="light"] .ds-sx__topup { background: rgb(52 195 143 / .1); box-shadow: inset 0 0 0 1px rgb(52 195 143 / .4); }
html[data-app-theme="light"] .ds-sx__topup > small { color: var(--sa-muted); }
html[data-app-theme="light"] .ds-sx__toprow { background: #ffffff; }
html[data-app-theme="light"] .ds-sx__toprow small { color: var(--sa-muted); }
html[data-app-theme="light"] .ds-sx__toprow button { background: var(--sa-ok); color: #0a1219; }
html[data-app-theme="light"] .ds-pt__count { background: #ffffff; }
html[data-app-theme="light"] .ds-pt__count button { background: rgb(14 36 51 / 0.35); color: var(--sa-text); }
html[data-app-theme="light"] .ds-pt__count input { border: 0; background: transparent; color: var(--sa-text); outline: none; }
html[data-app-theme="light"] .ds-pt__hint { color: var(--sa-muted); }
html[data-app-theme="light"] .ds-pt { color: #0e2433; }
html[data-app-theme="light"] .ds-pt__title small { color: #5b6e7c; }
html[data-app-theme="light"] .ds-pt__logo { background: #ffffff; color: #9a6f00; }
html[data-app-theme="light"] .ds-pt__date { background: #ffffff; }
html[data-app-theme="light"] .ds-pt__chip { background: #eef1f4; color: #33424e; }
html[data-app-theme="light"] .ds-pt__chip.is-on { background: #ffffff; color: #0e2433; }
html[data-app-theme="light"] .ds-pt__lhead small, html[data-app-theme="light"] .ds-pt__muted { color: #5b6e7c; }
html[data-app-theme="light"] .ds-pt__prov { background: #ffffff; box-shadow: inset 0 0 0 1px #eef1f4; }
html[data-app-theme="light"] .ds-pt__prov.is-planned { background: #f6f8fa; box-shadow: none; }
html[data-app-theme="light"] .ds-pt__provhead { color: #0e2433; }
html[data-app-theme="light"] .ds-pt__provhead span { color: #5b6e7c; }
html[data-app-theme="light"] .ds-pt__provfoot { color: #5b6e7c; }
html[data-app-theme="light"] .ds-pt__provfoot b { color: #8a5a00; }
html[data-app-theme="light"] .ds-pt__provfoot b.is-in { color: #17895e; }
html[data-app-theme="light"] .ds-pt__cities { border-top: 1px dashed #dfe5ea; }
html[data-app-theme="light"] .ds-pt__cities em { color: #17895e; }
html[data-app-theme="light"] .ds-pt__unclear { background: #fff4d6; color: #6b4e00; }
html[data-app-theme="light"] .ds-pt__made { background: #e6f6ef; color: #17895e; }
html[data-app-theme="light"] .ds-pt__tname b span { color: #5b6e7c; }
html[data-app-theme="light"] .ds-pt__tname small { color: #5b6e7c; }
html[data-app-theme="light"] .ds-pt__truck { background: #eef1f4; color: #33424e; }
html[data-app-theme="light"] .ds-pt__truck.is-free { background: #e6f6ef; color: #17895e; }
html[data-app-theme="light"] .ds-pt__truck.is-busy { background: #fff0d1; color: #8a5a00; }
html[data-app-theme="light"] .ds-pt__dot { background: #ffffff; box-shadow: 0 0 0 4px #e8ecef; }
html[data-app-theme="light"] .ds-pt__line { background: #c9d2d9; }
html[data-app-theme="light"] .ds-pt__fill { background: #eef1f4; }
html[data-app-theme="light"] .ds-pt__fill i { background: #bfe6d4; }
html[data-app-theme="light"] .ds-pt__fill i.is-full { background: #f6d77a; }
html[data-app-theme="light"] .ds-pt__age { background: #eef1f4; color: #33424e; }
html[data-app-theme="light"] .ds-pt__age.is-mid { background: #fff0d1; color: #8a5a00; }
html[data-app-theme="light"] .ds-pt__age.is-old { background: #fde8e8; color: #8a1f1f; }
html[data-app-theme="light"] .ds-pt__why { color: #33424e; }
html[data-app-theme="light"] .ds-pt__why > span:first-child { color: #a37d00; }
html[data-app-theme="light"] .ds-pt__sum { background: #ffffff; color: #0e2433; }
html[data-app-theme="light"] .ds-pt__sum button { background: #f6be00; color: #0a1219; }
html[data-app-theme="light"] .ds-pt__trk { background: #f6f8fa; }
html[data-app-theme="light"] .ds-pt__trk > span small { color: #5b6e7c; }
html[data-app-theme="light"] .ds-pt__trk .is-free { background: #17895e; color: #17895e; }
html[data-app-theme="light"] .ds-pt__trk .is-busy { background: #c97a00; color: #c97a00; }
html[data-app-theme="light"] .ds-pt__trk .is-kept { background: #6b7b88; color: #6b7b88; }
html[data-app-theme="light"] .ds-pt__trk .is-off { background: #c3ccd4; color: #5b6e7c; }
html[data-app-theme="light"] .ds-pt__trk > small.is-free, html[data-app-theme="light"] .ds-pt__trk > small.is-busy, html[data-app-theme="light"] .ds-pt__trk > small.is-kept, html[data-app-theme="light"] .ds-pt__trk > small.is-off { background: transparent; }
html[data-app-theme="light"] .ds-pt__free { background: #fff8e1; box-shadow: inset 0 0 0 1px #f6d77a; color: #33424e; }
html[data-app-theme="light"] .ds-pt__fhead { color: #0e2433; }
html[data-app-theme="light"] .ds-pt__fhead span { color: #a37d00; }
html[data-app-theme="light"] .ds-pt__un { border-bottom: 1px solid #e3e8ec; }
html[data-app-theme="light"] .ds-pt__un b { color: #33424e; }
html[data-app-theme="light"] .ds-pt__un b.is-here { color: #17895e; }
html[data-app-theme="light"] .ds-pt__transfer { background: #eef6ff; color: #1d5f99; }
html[data-app-theme="light"] .ds-ld__early.is-full { background: #fde8e8; color: #8a1f1f; }
html[data-app-theme="light"] .ds-ld__bypass { background: #eef6ff; color: #1d5f99; }
html[data-app-theme="light"] .ds-ld__citytop { background: #fff8e1; color: #6b4e00; box-shadow: inset 0 0 0 1px #f6d77a; }
html[data-app-theme="light"] .ds-sx__citytop { background: #ffffff; box-shadow: inset 0 0 0 1px #6b5a1c; color: #eef3f6; }
html[data-app-theme="light"] .ds-sx__citytop > b { color: #a37a00; }
html[data-app-theme="light"] .ds-sx__reasons button { background: rgb(14 36 51 / 0.35); color: #0e2433; }
html[data-app-theme="light"] .ds-pt__top { background: #fff8e1; box-shadow: inset 0 0 0 1px #f6d77a; }
html[data-app-theme="light"] .ds-pt__top > b span { color: #a37d00; }
html[data-app-theme="light"] .ds-pt__topopt { color: #0e2433; }
html[data-app-theme="light"] .ds-pt__topopt.is-on { background: #ffffff; }
html[data-app-theme="light"] .ds-pt__topopt .ds-te__radio { box-shadow: inset 0 0 0 2px #c9a64a; }
html[data-app-theme="light"] .ds-pt__topopt.is-on .ds-te__radio { box-shadow: inset 0 0 0 6px #dbe3e9; }
html[data-app-theme="light"] .ds-pt__topopt small { color: #6b4e00; }
html[data-app-theme="light"] .ds-pt__topopt .ds-cb__pill { background: #ffffff; color: #6b4e00; }
html[data-app-theme="light"] .ds-pt__ok { color: #17895e; }
html[data-app-theme="light"] .ds-pt__sets { background: #f6f8fa; }
html[data-app-theme="light"] .ds-pt__set { border-top: 1px solid #e3e8ec; }
html[data-app-theme="light"] .ds-pt__how { color: #33424e; }
html[data-app-theme="light"] .ds-pt__how b { background: #ffffff; color: #0e2433; }
html[data-app-theme="light"] .ds-pt__tabs { border-bottom: 1px solid #dfe5ea; }
html[data-app-theme="light"] .ds-pt__tabs button { color: #5b6e7c; }
html[data-app-theme="light"] .ds-pt__tabs button.is-on { color: #0e2433; box-shadow: inset 0 -3px 0 #f6be00; }
html[data-app-theme="light"] .ds-pt__tabs button span { background: #e8ecef; color: #5b6e7c; }
html[data-app-theme="light"] .ds-pt__tabs button.is-on span { background: #ffffff; color: #0e2433; }
html[data-app-theme="light"] .ds-pt__sms { color: #0e2433; }
html[data-app-theme="light"] .ds-pt__sms i { background: #c3ccd4; color: #0e2433; }
html[data-app-theme="light"] .ds-pt__sms.is-on i { background: #1d6fb8; }
html[data-app-theme="light"] .ds-pt__sms small { color: #5b6e7c; }
html[data-app-theme="light"] .ds-pt__smslink { color: inherit; }
html[data-app-theme="light"] .ds-pt__transfer.is-bad { background: #fde8e8; color: #8a1f1f; }
html[data-app-theme="light"] .ds-ws__trip { background: #d9f2e6; color: #0e2433; }
html[data-app-theme="light"] .ds-ws__trip.is-new { background: #fff1c2; }
html[data-app-theme="light"] .ds-ws__trip.is-anyway { background: #ffe2b8; }
html[data-app-theme="light"] .ds-ws__trip button { border: 0; background: #ffffff; color: #8a5a00; }
html[data-app-theme="light"] .ds-pt__one { border-top: 1px solid #eef1f4; }
html[data-app-theme="light"] .ds-pt__madeone { background: #e6f6ef; color: #17895e; }
html[data-app-theme="light"] .ds-pt__trip.is-made { box-shadow: inset 0 0 0 2px #8fd3b4, 0 12px 32px -18px rgb(14 36 51 / 0.18); }
html[data-app-theme="light"] .dark .ds-pt__one { border-color: rgb(14 36 51 / 0.13); }
html[data-app-theme="light"] .ds-pt__noai { color: #5b6e7c; }
html[data-app-theme="light"] .ds-ws__by small { color: #5b6e7c; }
html[data-app-theme="light"] .ds-ws__seg { background: #ffffff; box-shadow: inset 0 0 0 1px #d3dae0; }
html[data-app-theme="light"] .ds-ws__seg button { border: 0; background: transparent; color: #33424e; }
html[data-app-theme="light"] .ds-ws__seg button.is-on { background: #ffffff; color: #0e2433; }
html[data-app-theme="light"] .ds-ws__citynote { background: #eef6ff; color: #1d5f99; }
html[data-app-theme="light"] .ds-ws__field { box-shadow: inset 0 0 0 1px #d3dae0; background: #ffffff; }
html[data-app-theme="light"] .ds-ws__field.is-open { box-shadow: inset 0 0 0 2px #1d6fb8; }
html[data-app-theme="light"] .ds-ws__chip { background: #eef6ff; color: #1d5f99; }
html[data-app-theme="light"] .ds-ws__chip.is-city { background: #eefaf3; color: #17895e; }
html[data-app-theme="light"] .ds-ws__chip button, html[data-app-theme="light"] .ds-ws__spot button { border: 0; background: transparent; color: inherit; }
html[data-app-theme="light"] .ds-ws__add { border: 0; background: transparent; color: #5b6e7c; }
html[data-app-theme="light"] .ds-ws__pop { background: #ffffff; box-shadow: 0 24px 48px -16px rgb(14 36 51 / 0.18), inset 0 0 0 1px #e3e8ec; }
html[data-app-theme="light"] .ds-ws__pop input { border: 0; border-bottom: 1px solid #eef1f4; background: #ffffff; }
html[data-app-theme="light"] .ds-ws__opts button { border: 0; border-bottom: 1px solid #f5f7f9; background: #ffffff; color: inherit; }
html[data-app-theme="light"] .ds-ws__opts button:hover { background: #f6f8fa; }
html[data-app-theme="light"] .ds-ws__opts small { color: #8a5a00; }
html[data-app-theme="light"] .ds-ws__none { color: #5b6e7c; }
html[data-app-theme="light"] .ds-ws__done { border: 0; border-top: 1px solid #eef1f4; background: #f6f8fa; }
html[data-app-theme="light"] .ds-ws__new { color: #1d5f99; }
html[data-app-theme="light"] .ds-ws__spotsw small { color: #33424e; }
html[data-app-theme="light"] .ds-ws__spot { background: #f3f5f7; box-shadow: inset 0 0 0 1px #d3dae0; }
html[data-app-theme="light"] .ds-ws__addspot { border: 0; background: #ffffff; box-shadow: inset 0 0 0 1px #b9cfe6; color: #1d5f99; }
html[data-app-theme="light"] .ds-ws__toggle.is-new { background: #f4f9ff; box-shadow: inset 0 0 0 1px #b9cfe6; }
html[data-app-theme="light"] .ds-ws__newpill { background: #e8f1fb; color: #1d5f99; }
html[data-app-theme="light"] .ds-ws__spotnote { color: #1d5f99; }
html[data-app-theme="light"] .dark .ds-ws__field, html[data-app-theme="light"] .dark .ds-ws__pop, html[data-app-theme="light"] .dark .ds-ws__pop input, html[data-app-theme="light"] .dark .ds-ws__opts button, html[data-app-theme="light"] .dark .ds-ws__seg { background: #ffffff; }
html[data-app-theme="light"] .ds-sx__spoth { color: #5b6e7c; }
html[data-app-theme="light"] .ds-sx__spots button { border: 0; background: rgb(14 36 51 / 0.35); color: #0e2433; }
html[data-app-theme="light"] .ds-sx__skip { border: 0; background: #ffffff; color: #5b6e7c; }
html[data-app-theme="light"] .ds-pk__mine { color: inherit; background: rgb(246 190 0 / .14); box-shadow: inset 0 0 0 1px rgb(246 190 0 / .5); }
html[data-app-theme="light"] .ds-pk__mine small { color: #5b6e7c; }
html[data-app-theme="light"] .ds-pk__row em { color: var(--sa-gold); }
html[data-app-theme="light"] .ds-pk__open { background: #ffffff; }
html[data-app-theme="light"] .ds-pk__open small { color: #5b6e7c; }
html[data-app-theme="light"] .ds-pk__open button { background: var(--sa-gold); color: #0e2433; }
html[data-app-theme="light"] .ds-pk__foot { color: #5b6e7c; }
html[data-app-theme="light"] .ds-pk__group { background: #ffffff; }
html[data-app-theme="light"] .ds-pk__gh small { color: #5b6e7c; }
html[data-app-theme="light"] .ds-pk__gh small.is-done { color: var(--sa-ok); }
html[data-app-theme="light"] .ds-pk__box { background: rgb(14 36 51 / 0.35); color: #0e2433; }
html[data-app-theme="light"] .ds-pk__box.is-combo { box-shadow: inset 0 0 0 1px rgb(90 168 255 / .7); }
html[data-app-theme="light"] .ds-pk__box.is-picked { background: rgb(52 195 143 / .16); color: #0b985e; }
html[data-app-theme="light"] .ds-pk__box.is-mine { background: rgb(52 195 143 / .3); color: #0e2433; }
html[data-app-theme="light"] .ds-pk__box.is-missing { background: rgb(240 169 59 / .2); color: #a36200; }
html[data-app-theme="light"] .ds-pk__hit small { color: #5b6e7c; }
html[data-app-theme="light"] .ds-pk__sheet.is-ok strong { color: #0b985e; }
html[data-app-theme="light"] .ds-pk__sheet.is-warn strong { color: #a36200; }
html[data-app-theme="light"] .ds-pk__sheet.is-bad strong { color: #a30f00; }
html[data-app-theme="light"] .ds-pk__undo { background: #ffffff; color: #8a1f1f; }
html[data-app-theme="light"] .ds-pk__ready { background: rgb(52 195 143 / .14); box-shadow: inset 0 0 0 1px rgb(52 195 143 / .45); }
html[data-app-theme="light"] .ds-pk__ready b { color: #0b985e; }
html[data-app-theme="light"] .ds-pk__ready span { color: #5b6e7c; }
html[data-app-theme="light"] .ds-sa__primary.is-light { background: rgb(14 36 51 / 0.35); color: #0a1219; }
html[data-app-theme="light"] .ds-sx__skel { background: rgb(255 255 255 / 0.90); }
html[data-app-theme="light"] .ds-sx__skel i { background: rgb(14 36 51 / 0.35); }
html[data-app-theme="light"] .ds-sx__skel small { color: #5b6e7c; }
html[data-app-theme="light"] .ds-sh__resume { background: var(--sa-gold); color: #0a1219; box-shadow: 0 16px 30px -18px rgb(246 190 0 / .8); }
html[data-app-theme="light"] .ds-sh__ring { background: conic-gradient(#ffffff calc(var(--p) * 1%), rgb(14 36 51 / 0.35) 0); }
html[data-app-theme="light"] .ds-sh__ring::before { background: var(--sa-gold); }
html[data-app-theme="light"] .ds-sh__stats > span { background: var(--sa-glass); box-shadow: inset 0 0 0 1px var(--sa-line); }
html[data-app-theme="light"] .ds-sh__stats small { color: var(--sa-muted); }
html[data-app-theme="light"] .ds-sh__stats .is-bad b { color: #a30f00; }
html[data-app-theme="light"] .ds-sh__tile { color: inherit; background: #ffffff; box-shadow: inset 0 0 0 1px rgb(14 36 51 / 0.11); }
html[data-app-theme="light"] .ds-sh__tile.is-done { background: #ffffff; }
html[data-app-theme="light"] .ds-sh__chip { color: var(--c); background: color-mix(in srgb, var(--c) 16%, transparent); }
html[data-app-theme="light"] .ds-sh__tile small { color: var(--sa-muted); }
html[data-app-theme="light"] .ds-sh__badge { color: var(--sa-muted); background: #ffffff; }
html[data-app-theme="light"] .ds-sh__badge.is-on { background: var(--c); color: #0a1219; }
html[data-app-theme="light"] .ds-sh__opening { background: #ffffff; }
html[data-app-theme="light"] .ds-sh__opening i { background: #ffffff; }
html[data-app-theme="light"] .ds-sh__opening small { color: var(--sa-muted); }
html[data-app-theme="light"] .ds-pk__next { color: #01a28e; background: rgb(46 196 182 / .22); }
html[data-app-theme="light"] .ds-sa .ds-pk__toast { color: #0e2433; background: rgb(255 255 255 / 0.90); box-shadow: inset 3px 0 0 var(--c), inset 0 0 0 1px rgb(14 36 51 / 0.13), 0 16px 30px -18px rgb(14 36 51 / 0.18); }
html[data-app-theme="light"] .ds-sa .ds-pk__toast.is-warn { color: #0e2433; }
html[data-app-theme="light"] .ds-sa .ds-pk__toast.is-bad { color: #0e2433; }
html[data-app-theme="light"] .ds-sa .ds-pk__toast.is-ok { color: #0e2433; }
html[data-app-theme="light"] .ds-pk__sign { background: var(--c); color: #0a1219; }
html[data-app-theme="light"] .ds-pk__words b { color: var(--c); }
html[data-app-theme="light"] .ds-pk__words small { color: rgb(14 36 51 / 0.18); }
html[data-app-theme="light"] .ds-pk__undo2 { background: rgb(14 36 51 / 0.35); color: #0a1219; }
html[data-app-theme="light"] .ds-pk__ok { background: var(--c); color: #0a1219; }
html[data-app-theme="light"] .ds-pk__after small { color: #0e2433; text-shadow: 0 1px 2px rgb(14 36 51 / 0.18); }
html[data-app-theme="light"] .ds-pk__after button { background: rgb(255 255 255 / 0.90); color: #0e2433; }
html[data-app-theme="light"] .ds-pk__timer { background: rgb(14 36 51 / 0.35); }
html[data-app-theme="light"] .ds-pk__timer i { background: #5be3a8; }
html[data-app-theme="light"] .ds-pk__last { background: rgb(255 255 255 / 0.90); box-shadow: inset 0 0 0 1px rgb(91 227 168 / .5); color: #138a5e; }
html[data-app-theme="light"] .ds-pk__last button { background: rgb(14 36 51 / 0.35); color: #0a1219; }
html[data-app-theme="light"] .ds-pk__sheet2 { background: #ffffff; box-shadow: 0 -16px 40px rgb(14 36 51 / 0.18); }
html[data-app-theme="light"] .ds-pk__peek { color: #0e2433; }
html[data-app-theme="light"] .ds-pk__peekrow small { color: #5b6e7c; }
html[data-app-theme="light"] .ds-pk__peekrow em { background: rgb(14 36 51 / 0.35); }
html[data-app-theme="light"] .ds-which__head > span:first-child { background: #ffd24d; color: #0a1219; }
html[data-app-theme="light"] .ds-which__head strong { color: #9a6f00; }
html[data-app-theme="light"] .ds-which__head small { color: #5b6e7c; }
html[data-app-theme="light"] .ds-which__opt { color: #0e2433; background: #ffffff; box-shadow: inset 0 0 0 1px rgb(14 36 51 / 0.16); }
html[data-app-theme="light"] .ds-which__opt small { color: #5b6e7c; }
html[data-app-theme="light"] .ds-which__opt em { color: #5b6e7c; }
html[data-app-theme="light"] .ds-which__opt > b { color: #5b6e7c; }
html[data-app-theme="light"] .ds-ws__same { background: #fff6db; color: #7a5300; }
html[data-app-theme="light"] .dark .ds-ws__same { background: rgb(255 210 77 / .14); color: #9a6f00; }
html[data-app-theme="light"] .ds-which-desk { background: #fff8e1; box-shadow: inset 0 0 0 1px #f3d37a; }
html[data-app-theme="light"] .dark .ds-which-desk { background: rgb(255 210 77 / .08); box-shadow: inset 0 0 0 1px rgb(255 210 77 / .3); }
html[data-app-theme="light"] .ds-which-desk__head > span:first-child { background: #ffd24d; color: #0a1219; }
html[data-app-theme="light"] .ds-which-desk__head small, html[data-app-theme="light"] .ds-which-desk__hint { color: #5b6e7c; }
html[data-app-theme="light"] .ds-which-desk__opt { background: #ffffff; box-shadow: 0 1px 0 #e3e8ec, 0 8px 20px -16px rgb(14 36 51 / 0.18); }
html[data-app-theme="light"] .dark .ds-which-desk__opt { background: #ffffff; }
html[data-app-theme="light"] .ds-which-desk__opt:hover { box-shadow: inset 0 0 0 2px #f6be00; }
html[data-app-theme="light"] .ds-which-desk__opt kbd { background: #ffffff; color: #0e2433; }
html[data-app-theme="light"] .ds-which-desk__opt small { color: #33424e; }
html[data-app-theme="light"] .ds-which-desk__opt em { color: #5b6e7c; }
html[data-app-theme="light"] .ds-which__of { background: #ffd24d; color: #0a1219; }
html[data-app-theme="light"] .ds-hc span { background: rgb(14 36 51 / 0.35); color: #0e2433; }
html[data-app-theme="light"] .ds-hc span b { color: #0e2433; }
html[data-app-theme="light"] .ds-hc span.is-done { background: rgb(91 227 168 / .18); color: #138a5e; }
html[data-app-theme="light"] .ds-ld__spot.is-sea { background: #ffd24d; color: #0a1219; }
html[data-app-theme="light"] .ds-ld__spot.is-sea span { color: #3a2e00; }
html[data-app-theme="light"] .ds-sea { background: #ffffff; box-shadow: inset 0 0 0 1px rgb(14 36 51 / 0.16); }
html[data-app-theme="light"] .ds-sea > small { color: #5b6e7c; }
html[data-app-theme="light"] .ds-sea > b { color: #0e2433; }
html[data-app-theme="light"] .ds-sea__hubs i { background: rgb(140 196 255 / .16); color: #004fa3; }
html[data-app-theme="light"] .ds-sa__primary.is-red { background: var(--sa-bad); color: #ffffff; }
html[data-app-theme="light"] .ds-dr__block { background: #ffffff; box-shadow: inset 0 0 0 1px var(--sa-line); }
html[data-app-theme="light"] .ds-dr__blocklabel { color: var(--sa-muted); }
html[data-app-theme="light"] .ds-dr__hint { color: #5b6e7c; }
html[data-app-theme="light"] .ds-dr__need { background: rgb(255 107 94 / 0.12); color: #a31100; }
html[data-app-theme="light"] .ds-dr__need.is-done { background: rgb(52 195 143 / 0.12); color: #0c9760; }
html[data-app-theme="light"] .ds-dr__chips.is-bad button.is-on { background: var(--sa-bad); color: #ffffff; }
html[data-app-theme="light"] .ds-dr__chips.is-light button.is-on { background: var(--sa-text); color: #0a1219; }
html[data-app-theme="light"] .ds-dr__field > span { color: var(--sa-muted); }
html[data-app-theme="light"] .ds-dr__signtext { color: #5b6e7c; }
html[data-app-theme="light"] .ds-dr__sign canvas { background: #fbfaf6; box-shadow: inset 0 -2px 0 rgb(14 36 51 / 0.12); }
html[data-app-theme="light"] .ds-dr__signhint { color: #5b6e7c; }
html[data-app-theme="light"] .ds-dr__signbar button { background: rgb(14 36 51 / 0.35); color: var(--sa-text); }
html[data-app-theme="light"] .ds-dr__signbar span { color: var(--sa-ok); }
html[data-app-theme="light"] .ds-dr__cant { color: var(--sa-muted); }
html[data-app-theme="light"] .ds-dr__cant input { accent-color: var(--sa-gold); }
html[data-app-theme="light"] .ds-dr__receiptlink { background: var(--sa-gold); color: #0a1219; }
html[data-app-theme="light"] .ds-dr__next { background: rgb(90 168 255 / 0.12); }
html[data-app-theme="light"] .ds-dr__next b { color: #004ea3; }
html[data-app-theme="light"] .ds-dr__next small { color: #5b6e7c; }
html[data-app-theme="light"] .ds-dr__next.is-office { background: rgb(240 169 59 / 0.14); }
html[data-app-theme="light"] .ds-dr__next.is-office b { color: #a36700; }
html[data-app-theme="light"] .ds-dr__lasttry { background: rgb(240 169 59 / 0.1); box-shadow: inset 3px 0 0 var(--sa-warn); color: #94650f; }
html[data-app-theme="light"] .ds-dr__lasttry b { color: #a36700; }
html[data-app-theme="light"] .ds-dr__lasttry q { color: #0e2433; }
html[data-app-theme="light"] .ds-dr__lasttry small { color: var(--sa-text); }
html[data-app-theme="light"] .ds-dr__trybadge { background: var(--sa-warn); color: #0a1219; }
html[data-app-theme="light"] .ds-dr__cardtop em.is-try { background: rgb(240 169 59 / 0.18); color: #a36700; }
html[data-app-theme="light"] .ds-me > .ds-sa__avatar { border: 0; }
html[data-app-theme="light"] .ds-me__wrap { background: rgb(14 36 51 / 0.35); }
html[data-app-theme="light"] .ds-me__sheet { color: #0e2433; background: #ffffff; box-shadow: inset 0 0 0 1px rgb(14 36 51 / 0.13), 0 -20px 40px -20px rgb(14 36 51 / 0.18); }
html[data-app-theme="light"] .ds-me__grab { background: rgb(14 36 51 / 0.35); }
html[data-app-theme="light"] .ds-me__who small { color: #5b6e7c; }
html[data-app-theme="light"] .ds-me__seg { background: #ffffff; }
html[data-app-theme="light"] .ds-me__seg button { border: 0; color: #0e2433; background: transparent; }
html[data-app-theme="light"] .ds-me__seg button.is-on { color: #0a1219; background: #f6be00; }
html[data-app-theme="light"] .ds-me__note { color: #5b6e7c; }
html[data-app-theme="light"] .ds-me__list { box-shadow: inset 0 0 0 1px rgb(14 36 51 / 0.13); }
html[data-app-theme="light"] .ds-me__list button { border: 0; border-top: 1px solid rgb(14 36 51 / 0.11); color: #0e2433; background: transparent; }
html[data-app-theme="light"] .ds-me__list > button:first-child { border-top: 0; }
html[data-app-theme="light"] .ds-me__list button i { color: #5b6e7c; }
html[data-app-theme="light"] .ds-sa__scan { --sa-text: #eef3f6; --sa-muted: #7f93a1; --sa-line: rgb(255 255 255 / 0.07); --sa-glass: rgb(255 255 255 / 0.045); --sa-ok: #34c38f; --sa-bad: #ff6b5e; --sa-wet: #5aa8ff; --sa-warn: #f0a93b; color: #eef3f6; }
html[data-app-theme="light"] .ds-sa__scan .ds-sa__sheet { --sa-text: #0e2433; --sa-muted: #5b6e7c; --sa-line: rgb(14 36 51 / 0.12); --sa-glass: #ffffff; --sa-ok: #17a673; --sa-bad: #c8372b; --sa-wet: #2f6fb0; --sa-warn: #b26b00; color: #0e2433; }

/* Part 64 (board 102): Inventory › Why on floor */
.ds-wf { display: flex; flex-direction: column; gap: 0.9rem; }
.ds-wf__head { display: flex; flex-wrap: wrap; align-items: baseline; gap: 0.6rem; }
.ds-wf__head b { font-size: 1.1rem; }
.ds-wf__head small, .ds-wf small { color: #8796a3; font-size: 0.8rem; }
.ds-wf__groups { display: grid; grid-template-columns: repeat(8, minmax(0, 1fr)); gap: 0.6rem; }
.ds-wf__groups.is-wh { grid-template-columns: repeat(7, minmax(0, 1fr)); }
.ds-wf__grp { display: flex; flex-direction: column; align-items: flex-start; gap: 0.1rem; padding: 0.75rem 0.9rem; border-radius: 0.9rem; text-align: left; background: rgb(127 140 150 / .07); box-shadow: inset 0 0 0 1px rgb(127 140 150 / .25); }
.ds-wf__grp b { font-size: 1.5rem; font-weight: 900; line-height: 1.1; }
.ds-wf__grp span { font-size: 0.85rem; font-weight: 700; }
.ds-wf__grp.is-on { background: #fff8dc; box-shadow: inset 0 0 0 2px #f6be00; color: #0e2433; }
.ds-wf__grp.is-zero:not(.is-on) { opacity: .55; }
.ds-wf__grp.is-out b { color: #8796a3; }
.ds-wf__main { display: flex; gap: 0.9rem; align-items: flex-start; }
.ds-wf__list { flex: 1; min-width: 0; display: flex; flex-direction: column; border-radius: 1rem; overflow: hidden; box-shadow: inset 0 0 0 1px rgb(127 140 150 / .3); }
.ds-wf__bar { display: flex; flex-wrap: wrap; align-items: center; gap: 0.5rem; padding: 0.8rem 1rem; border-bottom: 1px solid rgb(127 140 150 / .25); }
.ds-wf__bar > span { flex: 1; min-width: 16rem; display: flex; flex-direction: column; }
.ds-wf__bar button, .ds-wf__bar a, .ds-wf__bar select { height: 2.4rem; padding: 0 0.9rem; border-radius: 0.7rem; font-size: 0.85rem; font-weight: 700; box-shadow: inset 0 0 0 1px rgb(127 140 150 / .4); display: inline-flex; align-items: center; }
.ds-wf__bar .is-dark { background: #0e2433; color: #fff; box-shadow: none; }
.ds-wf__todo { display: flex; flex-wrap: wrap; gap: 0.9rem; padding: 0.8rem 1rem; background: rgb(29 79 191 / .06); border-bottom: 1px solid rgb(127 140 150 / .25); }
.ds-wf__todo > span:first-child { flex: 1; min-width: 18rem; display: flex; flex-direction: column; gap: 0.35rem; }
.ds-wf__todo b { font-size: 0.85rem; color: #1d4fbf; }
.ds-wf__step { display: flex; gap: 0.5rem; font-size: 0.85rem; }
.ds-wf__step i { flex: 0 0 1.2rem; height: 1.2rem; border-radius: 50%; background: #1d4fbf; color: #fff; font-style: normal; font-size: 0.7rem; font-weight: 700; display: grid; place-items: center; }
.ds-wf__prevent { width: 20rem; display: flex; flex-direction: column; gap: 0.2rem; padding: 0.6rem 0.8rem; border-radius: 0.7rem; font-size: 0.82rem; box-shadow: inset 0 0 0 1px rgb(29 79 191 / .25); }
.ds-wf__prevent b { color: #11733f; }
.ds-wf__row { display: grid; grid-template-columns: 8rem minmax(0, 1fr) minmax(0, 1.3fr) 12rem; gap: 0.8rem; align-items: start; padding: 0.65rem 1rem; text-align: left; border-bottom: 1px solid rgb(127 140 150 / .15); font-size: 0.86rem; width: 100%; }
.ds-wf__row.is-head { font-size: 0.78rem; font-weight: 700; color: #8796a3; background: rgb(127 140 150 / .06); }
.ds-wf__row.is-sel { background: #fff8dc; color: #0e2433; }
.ds-wf__row > span, .ds-wf__out > span { display: flex; flex-direction: column; min-width: 0; }
.ds-wf em { font-style: normal; width: fit-content; font-size: 0.75rem; font-weight: 700; padding: 0.2rem 0.6rem; border-radius: 0.5rem; background: rgb(127 140 150 / .15); }
.ds-wf em.is-trip, .ds-wf em.is-old { background: #fff1d6; color: #8a5a00; }
.ds-wf em.is-hold { background: #fff1d6; color: #8a5a00; }
.ds-wf em.is-miss { background: #fdecea; color: #a3241b; }
.ds-wf em.is-ok { background: #e3f6ec; color: #11733f; }
.ds-wf small.is-done { color: #17895e; font-weight: 700; }
.ds-wf__empty { margin: 0; padding: 1rem; font-size: 0.85rem; color: #8796a3; }
.ds-wf__out { display: grid; grid-template-columns: 8rem minmax(0, 1fr) minmax(0, 1fr) auto; gap: 0.8rem; align-items: center; padding: 0.65rem 1rem; border-bottom: 1px solid rgb(127 140 150 / .15); font-size: 0.86rem; }
.ds-wf__out button { height: 2.2rem; padding: 0 0.8rem; border-radius: 0.6rem; font-weight: 700; font-size: 0.82rem; box-shadow: inset 0 0 0 1px rgb(127 140 150 / .4); }
.ds-wf__side { width: 22rem; flex: 0 0 22rem; display: flex; flex-direction: column; gap: 0.45rem; padding: 1rem; border-radius: 1rem; box-shadow: inset 0 0 0 1px rgb(127 140 150 / .3); }
.ds-wf__side > b { font-size: 1.05rem; }
.ds-wf__label { margin-top: 0.4rem; font-size: 0.78rem; font-weight: 700; color: #8796a3; }
.ds-wf__ev { display: flex; flex-direction: column; padding: 0.45rem 0.7rem; border-radius: 0.6rem; background: rgb(127 140 150 / .08); font-size: 0.82rem; }
.ds-wf__side button { display: flex; flex-direction: column; align-items: flex-start; width: 100%; padding: 0.55rem 0.8rem; border-radius: 0.7rem; text-align: left; font-size: 0.86rem; box-shadow: inset 0 0 0 1px rgb(127 140 150 / .3); background: rgb(127 140 150 / .05); }
.ds-wf__side button:hover { box-shadow: inset 0 0 0 2px #17895e; }
.ds-wf__date { display: flex; gap: 0.4rem; align-items: stretch; }
.ds-wf__date input, .ds-wf__date select { width: 8.5rem; flex: 0 0 8.5rem; border-radius: 0.7rem; font-size: 0.8rem; }
@media (max-width: 1100px) { .ds-wf__groups, .ds-wf__groups.is-wh { grid-template-columns: repeat(3, minmax(0, 1fr)); } .ds-wf__main { flex-direction: column; } .ds-wf__side { width: 100%; flex-basis: auto; } .ds-wf__row { grid-template-columns: 6rem 1fr; } }

/* Part 65 (board 103): holds on the Box issues board */
.ds-hold__chips { display: flex; flex-wrap: wrap; align-items: center; gap: 0.4rem; }
.ds-hold__chip { height: 2.1rem; padding: 0 0.8rem; border-radius: 0.6rem; font-size: 0.8rem; font-weight: 700; box-shadow: inset 0 0 0 1px rgb(127 140 150 / .35); }
.ds-hold__chip.is-on { background: #0e2433; color: #fff; box-shadow: none; }
.ds-hold__put { height: 2.1rem; padding: 0 0.9rem; border-radius: 0.6rem; font-size: 0.82rem; font-weight: 800; background: #f6be00; color: #0e2433; }
.ds-hold__form { display: flex; flex-direction: column; gap: 0.75rem; margin-bottom: 1rem; padding: 1rem; border-radius: 1rem; background: rgb(246 190 0 / .08); box-shadow: inset 0 0 0 2px #f6be00; }
.ds-hold__grid { display: grid; grid-template-columns: repeat(4, minmax(0, 1fr)); gap: 0.9rem; align-items: start; }
.ds-hold__field { display: flex; flex-direction: column; gap: 0.35rem; font-size: 0.85rem; }
.ds-hold__field > span:first-child { font-size: 0.78rem; font-weight: 700; color: #8796a3; }
.ds-hold__field input[type=text], .ds-hold__field input[type=date] { height: 2.4rem; border-radius: 0.6rem; padding: 0 0.7rem; font-size: 0.88rem; border: 1px solid rgb(127 140 150 / .4); background: transparent; }
.ds-hold__type { display: flex; align-items: center; gap: 0.5rem; padding: 0.45rem 0.6rem; border-radius: 0.6rem; box-shadow: inset 0 0 0 1px rgb(127 140 150 / .3); cursor: pointer; }
.ds-hold__type.is-on { box-shadow: inset 0 0 0 2px #f6be00; font-weight: 700; }
.ds-hold__type span { flex: 1; }
.ds-hold__type small, .ds-hold__check { font-size: 0.75rem; }
.ds-hold__type small.is-customer { color: #1d4fbf; } .ds-hold__type small.is-consolidator { color: #a3241b; } .ds-hold__type small.is-office { color: #8796a3; }
.ds-hold__check { display: flex; gap: 0.4rem; align-items: center; }
.ds-hold__thumbs { display: flex; gap: 0.35rem; flex-wrap: wrap; }
.ds-hold__thumbs img { width: 3.5rem; height: 3.5rem; object-fit: cover; border-radius: 0.5rem; }
.ds-hold__btns { display: flex; gap: 0.5rem; }
.ds-hold__band { display: block; margin: 0.5rem 0 0; padding: 0.35rem 0.6rem; border-radius: 0.5rem; font-size: 0.78rem; font-weight: 700; background: #fff1d6; color: #8a5a00; }
.ds-hold__band.is-due { background: #fdecea; color: #a3241b; }
.ds-hold__acts { display: flex; flex-wrap: wrap; gap: 0.35rem; }
.ds-hold__acts small { font-size: 0.75rem; color: #8796a3; }
.ds-hold__form .is-err { color: #c0392b; font-weight: 700; }
.ds-board__cards:has(> :nth-child(5)) { grid-template-columns: repeat(5, minmax(0, 1fr)); }
@media (max-width: 1100px) { .ds-hold__grid { grid-template-columns: 1fr 1fr; } .ds-board__cards:has(> :nth-child(5)) { grid-template-columns: repeat(2, minmax(0, 1fr)); } }

/* Part 66: a box on hold on the driver's stop list */
.ds-nav__hold { display: block; margin-top: 0.25rem; padding: 0.2rem 0.5rem; border-radius: 0.4rem; width: fit-content; font-style: normal; font-size: 0.75rem; font-weight: 800; background: #fdecea; color: #a3241b; }

/* Part 66: Put on hold in the Scan app */
.ds-hd__open { border-color: #f6be00 !important; color: #8a5a00 !important; }
.ds-hd__types { display: flex; flex-wrap: wrap; gap: 0.4rem; }
.ds-hd__types button { padding: 0.45rem 0.7rem; border-radius: 0.7rem; font-size: 0.82rem; font-weight: 700; background: rgb(14 36 51 / .06); }
.ds-hd__types button.is-on { background: #f6be00; color: #0e2433; }
.ds-hd__row { display: flex; align-items: center; gap: 0.5rem; font-size: 0.85rem; font-weight: 700; }
.ds-hd__row input { flex: 1; }
.ds-hd__row small { font-weight: 400; color: #8796a3; }
.ds-hd__cam { display: flex; align-items: center; justify-content: center; height: 2.8rem; border-radius: 0.8rem; font-weight: 800; background: #0e2433; color: #fff; cursor: pointer; }

/* Part 68: Sort to trips · Direct / Hub / Warehouse */
.ds-so__kinds { display: grid; grid-template-columns: repeat(3, 1fr); gap: 4px; padding: 4px; border-radius: 16px; background: var(--sa-glass); box-shadow: inset 0 0 0 1px var(--sa-line); margin: 4px 0 6px; }
.ds-so__kinds button { display: flex; flex-direction: column; align-items: center; gap: 1px; padding: 9px 4px; border-radius: 12px; color: var(--sa-text); }
.ds-so__kinds button b { font-size: 15px; }
.ds-so__kinds button small { font-size: 11.5px; opacity: .75; }
.ds-so__kinds button.is-on { background: #f6be00; color: #0e2433; }
.ds-rt__hub { display: inline-block; margin-left: 4px; padding: 0 5px; border-radius: 6px; background: #efe7ff; color: #5b34c7; font-size: 11px; font-style: normal; font-weight: 700; }

/* Part 69: Load truck · Choose the truck */
.ds-lt__lead { margin: -4px 0 4px; font-size: 13.5px; color: var(--sa-muted, #64748b); }
.ds-lt__group { display: flex; align-items: baseline; gap: 8px; margin: 10px 0 2px; }
.ds-lt__group b { font-size: 14.5px; }
.ds-lt__group small { font-size: 12.5px; color: var(--sa-muted, #64748b); }
.ds-lt__row { display: flex; align-items: center; gap: 12px; width: 100%; padding: 12px 14px 12px 12px; border-radius: 20px; background: var(--sa-glass); box-shadow: inset 0 0 0 1px var(--sa-line); text-align: left; color: inherit; animation: sa-in .35s ease-out both; }
.ds-lt__row:active { transform: scale(.99); }
.ds-lt__row.is-finished { opacity: .6; }
.ds-lt__bar { width: 6px; align-self: stretch; min-height: 58px; border-radius: 6px; background: var(--lt, #94a3b8); flex: none; }
.ds-lt__text { display: flex; flex-direction: column; gap: 2px; min-width: 0; flex: 1; }
.ds-lt__plate { font-size: 22px; font-weight: 900; letter-spacing: -.01em; line-height: 1.1; }
.ds-lt__where { font-size: 14px; color: var(--sa-muted, #64748b); overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.ds-lt__where b { color: inherit; }
.ds-lt__text small { font-size: 12.5px; color: var(--sa-muted, #64748b); }
.ds-lt__text .is-late { color: #b42318; font-weight: 700; }
.ds-lt__count { display: flex; flex-direction: column; align-items: flex-end; flex: none; }
.ds-lt__count b { font-size: 18px; }
.ds-lt__count small { font-size: 11.5px; color: var(--sa-muted, #64748b); }
.ds-lt__prog { display: block; width: 70px; height: 6px; margin-top: 4px; border-radius: 6px; background: var(--sa-line, #e2e8f0); overflow: hidden; }
.ds-lt__prog i { display: block; height: 6px; border-radius: 6px; background: var(--lt, #94a3b8); }
.ds-lt__empty { margin-top: 8px; border-radius: 18px; background: var(--sa-glass, #f8fafc); box-shadow: inset 0 0 0 1px var(--sa-line, #e2e8f0); }
.ds-lt__empty > button { display: flex; justify-content: space-between; width: 100%; padding: 12px 16px; font-size: 14px; color: var(--sa-muted, #64748b); }
.ds-lt__none { display: flex; gap: 10px; padding: 8px 16px; font-size: 13.5px; color: var(--sa-muted, #64748b); border-top: 1px solid var(--sa-line, #e2e8f0); }
.ds-lt__none b { color: inherit; }
.ds-lt__none em { margin-left: auto; font-style: normal; }

/* Part 71: Send check in Consolidator connections › Outbox */
.ds-sc { display: flex; flex-direction: column; gap: 8px; padding: 14px 16px; border-radius: 16px; box-shadow: inset 0 0 0 1px rgb(15 23 42 / .1); }
.ds-sc.is-bad { background: #fff1f0; box-shadow: inset 0 0 0 1px #f2b8b2; }
.ds-sc.is-warn { background: #fff8e6; box-shadow: inset 0 0 0 1px #f3d58a; }
.ds-sc.is-ok { background: #eef8f3; box-shadow: inset 0 0 0 1px #b9e0cd; }
.dark .ds-sc { background: rgb(255 255 255 / .05); }
.ds-sc__head { display: flex; flex-wrap: wrap; align-items: center; gap: 10px; }
.ds-sc__dot { display: grid; place-items: center; width: 36px; height: 36px; border-radius: 999px; color: #fff; font-weight: 900; flex: none; }
.is-bad .ds-sc__dot { background: #c4321f; } .is-warn .ds-sc__dot { background: #d98a00; } .is-ok .ds-sc__dot { background: #17895e; }
.ds-sc__title { display: flex; flex-direction: column; flex: 1; min-width: 240px; }
.ds-sc__title b { font-size: 15.5px; font-weight: 900; }
.ds-sc__title small { font-size: 12.5px; color: #64748b; }
.ds-sc__ghost { height: 34px; padding: 0 12px; border-radius: 10px; font-size: 13px; font-weight: 700; background: #fff; box-shadow: inset 0 0 0 1px #cbd5e1; }
.dark .ds-sc__ghost { background: rgb(255 255 255 / .06); }
.ds-sc__go { height: 34px; padding: 0 14px; border-radius: 10px; font-size: 13px; font-weight: 900; background: #0e2433; color: #fff; }
.ds-sc__go:disabled { opacity: .4; }
.ds-sc__ask { display: flex; flex-direction: column; gap: 6px; padding: 12px 14px; border-radius: 12px; background: #fff; box-shadow: inset 0 0 0 2px #f6be00; font-size: 13.5px; }
.dark .ds-sc__ask { background: rgb(255 255 255 / .06); }
.ds-sc__ask label { display: flex; align-items: center; gap: 8px; font-weight: 700; }
.ds-sc__rows { display: flex; flex-direction: column; }
.ds-sc__row { display: flex; align-items: center; gap: 10px; padding: 8px 0; border-top: 1px solid rgb(15 23 42 / .08); }
.ds-sc__mark { display: grid; place-items: center; width: 24px; height: 24px; border-radius: 999px; font-size: 12.5px; font-weight: 900; flex: none; }
.ds-sc__mark.is-ok { background: #dcf3e8; color: #17895e; } .ds-sc__mark.is-warn { background: #fff1dc; color: #b26b00; } .ds-sc__mark.is-bad { background: #fde3e0; color: #c4321f; }
.ds-sc__name { display: flex; flex-direction: column; width: 210px; flex: none; }
.ds-sc__name b { font-size: 13.5px; } .ds-sc__name small { font-size: 12px; color: #64748b; }
.ds-sc__why { flex: 1; font-size: 13px; color: #475569; }
.dark .ds-sc__why { color: #cbd5e1; }
.ds-sc__fix { width: 76px; flex: none; text-align: right; }
.ds-sc__fix button { height: 30px; padding: 0 10px; border-radius: 8px; font-size: 12.5px; font-weight: 700; background: #fff; box-shadow: inset 0 0 0 1px #cbd5e1; }
.ds-sc__cron { display: flex; flex-wrap: wrap; align-items: center; gap: 8px; margin-top: 6px; padding: 8px 12px; border-radius: 10px; background: #fff8e6; box-shadow: inset 0 0 0 1px #f3d58a; font-size: 12.5px; }
.ds-sc__cron code { padding: 2px 6px; border-radius: 6px; background: #fff; font-size: 12px; word-break: break-all; }
.ds-sc__cron button { margin-left: auto; height: 28px; padding: 0 10px; border-radius: 8px; font-weight: 700; background: #fff; box-shadow: inset 0 0 0 1px #cbd5e1; }
.ds-sc__result { padding: 8px 12px; border-radius: 10px; background: #fff; box-shadow: inset 0 0 0 1px #b9e0cd; font-size: 13.5px; font-weight: 700; }
DISPATCH_FILE_END_6

# ---------------------------------------------------------------- resources/views/filament/dev/database-refresh.blade.php
mkdir -p 'resources/views/filament/dev'
cat > 'resources/views/filament/dev/database-refresh.blade.php' <<'DISPATCH_FILE_END_7'
<x-filament-panels::page>
@php
    $d = $p['data'] ?? [];
    $st = $p['status'] ?? null;
    $good = $st === 'done';
    $failed = in_array($st, ['failed', 'rolled_back'], true);
    $finished = $good || $failed;
@endphp
<div class="flex flex-col gap-5 text-[#0e2433] dark:text-white" @if ($running) wire:poll.2s @endif>
    @if (! $supported)
        <div class="rounded-2xl bg-[#f6f8fa] px-5 py-4 text-[14px] ring-1 ring-slate-200 dark:bg-white/5">{{ $whyNot }}</div>
    @else
    <div class="flex flex-wrap items-center gap-2">
        <small class="text-[13.5px] text-slate-500">Buong kopya ng luma papunta sa bago. Hindi binabago ang luma. May backup muna, at ibinabalik ang dati kapag may error.</small>
        <span class="ml-auto flex gap-2">
            @foreach (['test' => 'Test refresh', 'final' => 'Huling refresh (paglipat)'] as $k => $t)
                <button type="button" wire:click="$set('mode', '{{ $k }}')" @class(['h-9 rounded-xl px-3 text-[12.5px] font-bold', 'bg-[#0e2433] text-white' => $mode === $k, 'bg-[#f6f8fa] ring-1 ring-slate-200 dark:bg-white/5' => $mode !== $k])>{{ $t }}</button>
            @endforeach
        </span>
    </div>

    <div class="flex flex-col items-stretch gap-4 md:flex-row">
        <div class="flex flex-1 flex-col gap-1.5 rounded-2xl bg-white p-5 ring-1 ring-slate-200 dark:bg-white/5 dark:ring-white/10">
            <span class="flex flex-wrap items-center gap-2"><b class="text-[17px]">Luma · {{ $src['site'] ?? 'hindi makita' }}</b><span class="rounded-full bg-[#f6f8fa] px-2.5 py-0.5 text-[12px] font-extrabold ring-1 ring-slate-200 dark:bg-white/5">binabasa lang</span></span>
            <span class="font-mono text-[13.5px]">{{ $src['db'] ?? '—' }}</span>
            <small class="text-[13px] text-slate-500">{{ $src ? 'Nakita sa '.$src['path'].'/.env' : 'Walang nakitang lumang site sa tabi ng site na ito (folder na may .env, artisan at table na invoices).' }}</small>
        </div>
        <div class="hidden w-[110px] shrink-0 flex-col items-center justify-center text-center md:flex"><span class="text-[30px] text-slate-400">→</span><small class="text-[12px] font-bold text-slate-500">buong kopya</small></div>
        <div @class(['flex flex-1 flex-col gap-1.5 rounded-2xl p-5 ring-1', 'bg-[#17895e]/5 ring-[#17895e]/30' => $good, 'bg-white ring-slate-200 dark:bg-white/5 dark:ring-white/10' => ! $good])>
            <span class="flex flex-wrap items-center gap-2"><b class="text-[17px]">Bago · {{ $dst['site'] }}</b><span @class(['rounded-full px-2.5 py-0.5 text-[12px] font-extrabold', 'bg-[#17895e] text-white' => $good, 'bg-[#fff1dc] text-[#8a5a00]' => $testMode && ! $good, 'bg-[#f6f8fa] ring-1 ring-slate-200 dark:bg-white/5' => ! $good && ! $testMode])>{{ $good ? '✓ bagong kopya' : ($testMode ? 'test mode' : ($last ? 'kopya noong '.$last->updated_at->format('M j') : 'wala pang refresh')) }}</span></span>
            <span class="font-mono text-[13.5px]">{{ $dst['db'] }}</span>
            <small class="text-[13px] text-slate-500">{{ $testMode ? 'Test mode: naka-pause ang Connections at ang SMS hanggang sa huling refresh.' : 'Ang database ng bagong system.' }}@if ($testMode) <a href="{{ \App\Filament\Dev\Pages\SystemStatus::getUrl() }}" class="font-bold text-[#0e2433] underline dark:text-white">I-off sa System status</a>@endif</small>
        </div>
    </div>

    @if ($cmp)
        <div class="flex flex-col gap-2">
            <b class="text-[16px]">{{ $good ? 'Paghahambing pagkatapos ng refresh' : 'Ano ang bago sa luma (madadala ng refresh)' }}</b>
            <div class="overflow-x-auto rounded-xl ring-1 ring-slate-200 dark:ring-white/10">
                <table class="w-full min-w-[640px] text-left text-[13.5px]"><thead class="bg-[#f6f8fa] text-[12.5px] text-slate-500 dark:bg-white/5"><tr><th class="px-4 py-2.5">Table</th><th class="px-4 py-2.5">Luma ({{ $src['db'] ?? '' }})</th><th class="px-4 py-2.5">Bago ({{ $dst['db'] }})</th><th class="px-4 py-2.5">{{ $good ? 'Resulta' : 'Pagkakaiba' }}</th></tr></thead>
                <tbody>
                    @foreach (\App\Support\Dev\DbRefresh::COMPARE as $k => $label)
                        @php($a = $cmp[$k]['a'] ?? null)
                        @php($b = $cmp[$k]['b'] ?? null)
                        <tr class="border-t border-slate-100 dark:border-white/10"><td class="px-4 py-2.5 font-bold">{{ $label }}</td><td class="px-4 py-2.5 tabular-nums">{{ $a === null ? '—' : number_format($a) }}</td><td class="px-4 py-2.5 tabular-nums">{{ number_format($b) }}</td>
                            <td @class(['px-4 py-2.5 font-bold', 'text-[#17895e]' => $a === $b, 'text-[#b97412]' => $a !== $b])>{{ $a === $b ? '✓ tugma' : (($a - $b > 0 ? '+' : '').number_format($a - $b).($good ? ' · hindi tugma' : ' madadala')) }}</td></tr>
                    @endforeach
                    <tr class="border-t border-slate-100 dark:border-white/10"><td class="px-4 py-2.5 font-bold">Pinakabagong box</td><td class="px-4 py-2.5">{{ $cmp['newest']['a'] ? \Illuminate\Support\Carbon::parse($cmp['newest']['a'])->format('M j · g:i A') : '—' }}</td><td class="px-4 py-2.5">{{ $cmp['newest']['b'] ? \Illuminate\Support\Carbon::parse($cmp['newest']['b'])->format('M j · g:i A') : '—' }}</td><td></td></tr>
                </tbody></table>
            </div>
        </div>
    @endif

    @if ($locked)
        <div class="flex items-center gap-3 rounded-2xl bg-[#0b1620] px-5 py-4 text-white"><span class="text-[20px]">🔒</span><span class="flex flex-col"><b>Naka-lock na ang refresh</b><small class="text-slate-300">Tapos na ang huling refresh (paglipat). Totoong trabaho na ang nasa {{ $dst['db'] }}, kaya hindi na ito mabubura ng refresh.</small></span></div>
    @elseif ($mode === 'final' && ! $ready)
        <div class="flex flex-col gap-2 rounded-2xl bg-[#f6f8fa] p-5 ring-1 ring-slate-300 dark:bg-white/5">
            <span class="flex items-center gap-3"><span class="grid size-10 place-items-center rounded-full bg-[#0e2433] text-[16px] text-white">🔒</span><span class="flex flex-col"><b class="text-[16px]">Hindi pa puwede ang huling refresh</b><small class="text-[13px] text-slate-500">Tapusin muna ang setup: walang Kulang at walang Mali, at tapos ang Test run.</small></span></span>
            @foreach ($blockers as $b)
                <a href="{{ \App\Filament\Dev\Pages\SetupGuide::getUrl(['sel' => $b['step']]) }}" class="flex items-center gap-3 rounded-lg bg-white px-3 py-2 text-[13.5px] ring-1 ring-slate-200 dark:bg-white/5"><b @class(['text-[#d64236]' => $b['k'] === 'bad', 'text-[#b97412]' => $b['k'] === 'miss'])>{{ $b['k'] === 'bad' ? '✗ Mali' : '! Kulang' }}</b><span class="flex-1">{{ $b['t'] }}</span><span class="font-bold">Ayusin ›</span></a>
            @endforeach
            @if (! $testrun)<a href="{{ \App\Filament\Dev\Pages\SetupGuide::getUrl(['sel' => 'testrun']) }}" class="flex items-center gap-3 rounded-lg bg-white px-3 py-2 text-[13.5px] ring-1 ring-slate-200 dark:bg-white/5"><b class="text-slate-500">! Hindi pa</b><span class="flex-1">Test run: isang container hanggang customer</span><span class="font-bold">Ayusin ›</span></a>@endif
        </div>
    @endif

    @if (! $locked && ! $running && ! $asking && ! $finished && ($mode === 'test' || $ready))
        <div class="flex flex-wrap items-center gap-4 rounded-2xl bg-[#fff6d6] px-5 py-4 ring-1 ring-[#f6be00] dark:bg-[#f6be00]/10">
            <span class="flex flex-col"><b class="text-[16px]">{{ $last ? 'Huling refresh: '.$last->updated_at->format('M j · g:i A') : 'Wala pang refresh' }}</b><small class="text-[13px]">{{ $mode === 'test' && $blockers->isNotEmpty() ? 'May babala: '.$blockers->count().'+ Kulang o Mali sa Setup guide, pero puwede ang test refresh.' : ($mode === 'final' ? 'Huling refresh: pagkatapos nito, ititigil ang lumang system at naka-lock na ito.' : 'Puwede ang test refresh kahit kailan.') }}</small></span>
            <button type="button" wire:click="ask" @disabled(! $src) class="ml-auto h-11 rounded-xl bg-[#0e2433] px-5 text-[14px] font-black text-white disabled:opacity-40">{{ $mode === 'final' ? 'Huling refresh' : 'I-refresh ngayon' }}</button>
        </div>
    @endif

    @if ($asking && ! $running && ! $locked)
        <div class="flex flex-col gap-3 rounded-2xl bg-[#fff6f5] p-5 ring-2 ring-[#d64236] dark:bg-white/5">
            <b class="text-[17px]">I-refresh ang {{ $dst['db'] }}?</b>
            <span class="text-[14px]">Papalitan ang laman ng {{ $dst['db'] }} ng kopya ng {{ $src['db'] ?? '' }} ngayon. Mawawala ang mga test (trip, scan, count) na ginawa sa bago{{ $last ? ' mula '.$last->updated_at->format('M j') : '' }}.</span>
            <label class="flex cursor-pointer items-start gap-3 rounded-xl bg-white px-4 py-3 ring-1 ring-slate-200 dark:bg-white/5"><input type="checkbox" wire:model="keep" class="mt-1 size-4 rounded"><span class="flex flex-col"><b class="text-[14px]">Itago ang settings ng bagong system</b><small class="text-[12.5px] text-slate-500">Warehouse sections, Routes, Box sizes, Aging, Hub areas, Coverage, Ports, Hub counts, Photo storage, Help guides, Connections, at mga setting sa Admin. Hindi kasama ang SMS at ang mga test na box, trip at scan.</small></span></label>
            <label class="flex cursor-pointer items-start gap-3 rounded-xl bg-white px-4 py-3 ring-1 ring-slate-200 dark:bg-white/5"><input type="checkbox" wire:model="dl" class="mt-1 size-4 rounded"><span class="flex flex-col"><b class="text-[14px]">Ipakita ang download ng .sql ng {{ $dst['db'] }} pagkatapos ng backup</b><small class="text-[12.5px] text-slate-500">May backup din sa server, kusa (huling 5). Ito ay dagdag na kopya sa computer mo.</small></span></label>
            <span class="flex gap-2"><button type="button" wire:click="cancel" class="rounded-xl bg-white px-4 py-2.5 text-[13.5px] font-bold ring-1 ring-slate-200 dark:bg-white/5">Huwag na</button><button type="button" wire:click="start" wire:confirm="Simulan ang refresh ng {{ $dst['db'] }}?" class="rounded-xl bg-[#d64236] px-5 py-2.5 text-[13.5px] font-black text-white">Simulan ang refresh</button></span>
        </div>
    @endif

    @if ($p)
        <div @class(['flex flex-col gap-2 rounded-2xl p-5 ring-1', 'bg-[#17895e]/5 ring-[#17895e]/30' => $good, 'bg-[#fde7e4]/40 ring-[#d64236]/30' => $failed, 'bg-white ring-slate-200 dark:bg-white/5 dark:ring-white/10' => ! $finished])>
            <div class="flex flex-wrap items-center gap-3">
                <b class="text-[17px]">{{ $good ? '✓ Tapos ang refresh' : ($st === 'rolled_back' ? '✗ Hindi natuloy · ibinalik ang dati' : ($failed ? '✗ Hindi natuloy' : 'Tumatakbo ang refresh…')) }}</b>
                <small class="text-[13px] text-slate-500">{{ $failed ? ($d['error'] ?? '') : ($good ? 'Puwede nang mag-test.' : 'Puwedeng isara ang page · may record sa History') }}</small>
                @if ($finished)<button type="button" wire:click="startOver" class="ml-auto rounded-xl bg-[#f6f8fa] px-4 py-2 text-[13px] font-bold ring-1 ring-slate-200 dark:bg-white/5">Balik sa simula</button>@endif
            </div>
            @php($doneKeys = array_keys($d['steps'] ?? []))
            @foreach ($steps as $k => [$t, $sub])
                @php($ok = isset($d['steps'][$k]))
                @php($now = ! $finished && ! $ok && $k === (array_keys($steps)[count($doneKeys)] ?? null))
                <div @class(['flex items-center gap-3 rounded-xl px-4 py-2 ring-1', 'bg-[#17895e]/5 ring-[#17895e]/25' => $ok, 'bg-[#fff6d6] ring-[#f6be00]' => $now, 'ring-slate-200 dark:ring-white/10' => ! $ok && ! $now, 'opacity-60' => $failed && ! $ok])>
                    <span @class(['grid size-7 shrink-0 place-items-center rounded-full text-[12.5px] font-black', 'bg-[#17895e] text-white' => $ok, 'bg-[#f6be00] text-[#0e2433]' => $now, 'bg-slate-100 text-slate-500' => ! $ok && ! $now])>{{ $ok ? '✓' : ($now ? '…' : ($failed ? '–' : $loop->iteration)) }}</span>
                    <span class="flex min-w-0 flex-1 flex-col"><b class="text-[14px]">{{ $t }}</b><small class="text-[12.5px] text-slate-500">{{ $d['steps'][$k]['note'] ?? $sub }}</small></span>
                    <span class="shrink-0 font-mono text-[12.5px] text-slate-500">{{ $d['steps'][$k]['at'] ?? '' }}</span>
                    @if ($k === 'backup' && $ok && $dl && ! empty($d['backup']))<button type="button" wire:click="download('{{ $d['backup'] }}')" class="shrink-0 rounded-lg bg-[#17895e] px-3 py-1.5 text-[12.5px] font-bold text-white">⬇ .sql</button>@endif
                </div>
            @endforeach
            @if ($st === 'rolled_back')<div class="flex items-center gap-3 rounded-xl bg-[#fff1dc] px-4 py-2 text-[13.5px] ring-1 ring-[#f0a93b]/50"><b>↺ Ibinalik ang dating {{ $dst['db'] }}</b> mula sa backup. Walang nasira. Ipadala ang pulang text.</div>@endif
        </div>
    @endif

    <div class="grid gap-4 md:grid-cols-2">
        <div class="flex flex-col gap-2 rounded-2xl bg-white p-5 ring-1 ring-slate-200 dark:bg-white/5 dark:ring-white/10">
            <b class="text-[16px]">History</b>
            @forelse ($history as $h)
                <span class="flex flex-wrap items-center gap-3 rounded-lg bg-[#f6f8fa] px-3 py-2 text-[13px] ring-1 ring-slate-200 dark:bg-white/5"><b class="w-[130px] shrink-0">{{ $h->created_at->format('M j · g:i A') }}</b>
                    <span @class(['w-[90px] shrink-0 font-extrabold', 'text-[#17895e]' => $h->status === 'done', 'text-[#b97412]' => in_array($h->status, ['rolled_back', 'running'], true), 'text-[#d64236]' => $h->status === 'failed'])>{{ ['done' => '✓ Tapos', 'rolled_back' => '↺ Ibinalik', 'failed' => '✗ Bigo', 'running' => '… Tumatakbo'][$h->status] ?? $h->status }}</span>
                    <span class="text-slate-600 dark:text-slate-300">{{ ! empty($h->data['final']) ? 'Huling refresh · ' : '' }}{{ isset($h->data['compare']['invoices']['b']) ? number_format($h->data['compare']['invoices']['b']).' box' : ($h->data['error'] ?? '') }}</span>
                    @if (! empty($h->data['backup']) && \App\Support\Dev\DbRefresh::backupPath($h->data['backup']))<button type="button" wire:click="download('{{ $h->data['backup'] }}')" class="ml-auto font-bold text-[#17895e]">⬇ .sql</button>@endif
                </span>
            @empty
                <span class="text-[13px] text-slate-500">Wala pa.</span>
            @endforelse
        </div>
        <div class="flex flex-col gap-2 rounded-2xl bg-[#0b1620] p-5 text-white">
            <b class="text-[15px]">Walang configuration</b>
            @foreach (['Binabasa ang database ng luma at bago mula sa .env nila', 'Backup ng bago bago palitan (huling 5 ang itinatago)', 'Paghahambing ng luma at bago, kusa', 'Ibinabalik ang dati kapag may error, kusa', 'Test refresh: naka-pause ang Connections at SMS; huling refresh: tuloy na ulit'] as $t)
                <span class="text-[13.5px] text-slate-300">✓ {{ $t }}</span>
            @endforeach
            <span class="pt-1 font-mono text-[12.5px] text-slate-400">o sa SSH: bash refresh-db.sh</span>
        </div>
    </div>
    @endif
</div>
</x-filament-panels::page>
DISPATCH_FILE_END_7

# ---------------------------------------------------------------- resources/views/filament/dev/system-status.blade.php
mkdir -p 'resources/views/filament/dev'
cat > 'resources/views/filament/dev/system-status.blade.php' <<'DISPATCH_FILE_END_8'
<x-filament-panels::page>
<div class="flex flex-col gap-5 text-[#0e2433] dark:text-white">
    @php
        $label = ['system_off' => ['OFF', 'text-[#d64236]'], 'system_on' => ['ON', 'text-[#17895e]'], 'system_pending' => ['MAMAYA', 'text-[#b97412]'], 'system_test_on' => ['TEST ON', 'text-[#b97412]'], 'system_test_off' => ['TEST OFF', 'text-[#17895e]']];
    @endphp
    <div @class(['flex flex-wrap items-center gap-4 rounded-2xl px-5 py-4 ring-1', 'bg-[#fde7e4] ring-[#d64236]/40' => $off, 'bg-[#fff1dc] ring-[#f0a93b]/50' => $pending, 'bg-[#17895e]/8 ring-[#17895e]/30' => ! $off && ! $pending])>
        <span @class(['grid size-12 shrink-0 place-items-center rounded-full text-[20px] font-black text-white', 'bg-[#d64236]' => $off, 'bg-[#f0a93b]' => $pending, 'bg-[#17895e]' => ! $off && ! $pending])>{{ $off ? '■' : ($pending ? '…' : '✓') }}</span>
        <span class="flex min-w-0 flex-1 flex-col">
            <b class="text-[20px] font-black">{{ $off ? 'Naka-OFF ang buong system' : ($pending ? 'Mag-o-off pagkatapos ng mga trip ngayong araw' : 'Normal · bukas ang lahat') }}</b>
            <small class="text-[13.5px]">
                @if ($off || $pending)
                    Mula {{ \Illuminate\Support\Carbon::parse($state['at'])->format('M j, g:i A') }} · dahilan: {{ $state['reason'] }}{{ $pending ? ' · '.$road['trips'].' trip pa ang nasa daan' : '' }}
                @else
                    Admin, Warehouse, Company, Scan app, Driver app, at ang scheduler: tumatakbo lahat.
                @endif
            </small>
        </span>
        @if ($off || $pending)
            <button type="button" wire:click="turnOn" wire:confirm="Buksan ulit ang buong system?" class="h-11 rounded-xl bg-[#17895e] px-5 text-[14px] font-black text-white">{{ $pending ? 'Huwag nang i-off' : 'I-on ulit ang system' }}</button>
        @elseif (! $asking)
            <button type="button" wire:click="ask" class="h-11 rounded-xl bg-[#d64236] px-5 text-[14px] font-black text-white">I-off ang buong system</button>
        @endif
    </div>

    {{-- Part 71 (board 106): Test mode --}}
    <div @class(['flex flex-wrap items-start gap-4 rounded-2xl px-5 py-4 ring-1', 'bg-[#fff1dc] ring-[#f0a93b]/50' => $testMode, 'bg-white ring-slate-200 dark:bg-white/5 dark:ring-white/10' => ! $testMode])>
        <span @class(['grid size-12 shrink-0 place-items-center rounded-full text-[20px] font-black text-white', 'bg-[#d98a00]' => $testMode, 'bg-[#17895e]' => ! $testMode])>{{ $testMode ? '⏸' : '▶' }}</span>
        <span class="flex min-w-0 flex-1 flex-col gap-1">
            <span class="flex items-center gap-2"><b class="text-[19px] font-black">Test mode</b><span @class(['rounded-full px-2.5 py-0.5 text-[12px] font-extrabold', 'bg-[#d98a00] text-white' => $testMode, 'bg-slate-200 text-slate-700' => ! $testMode])>{{ $testMode ? 'ON' : 'OFF' }}</span></span>
            <small class="text-[13.5px]">{{ $testMode ? 'Hindi nagpapadala ng status sa mga consolidator at ng SMS, para hindi makarating sa kanila ang test data.' : 'Tuloy ang pagpapadala ng status sa mga consolidator at ng SMS: totoong trabaho.' }}</small>
            <span class="flex flex-wrap gap-2 pt-1 text-[12.5px] font-bold">
                <span class="rounded-lg bg-white/80 px-2.5 py-1 ring-1 ring-black/10 dark:bg-white/10">{{ $holding['links'] }} {{ \Illuminate\Support\Str::plural('connection', $holding['links']) }} {{ $testMode ? 'waiting' : 'running' }}</span>
                <span class="rounded-lg bg-white/80 px-2.5 py-1 ring-1 ring-black/10 dark:bg-white/10">{{ $holding['hold'] }} in hold · {{ $holding['waiting'] }} waiting</span>
                <span class="rounded-lg bg-white/80 px-2.5 py-1 ring-1 ring-black/10 dark:bg-white/10">SMS {{ $testMode ? 'paused' : 'on' }}</span>
            </span>
            @if ($testMode && $testSince)<small class="text-[12px] text-slate-500">Naka-ON mula {{ \Illuminate\Support\Carbon::parse($testSince)->format('M j · g:i A') }}</small>@endif
        </span>
        @if ($testMode)
            <button type="button" wire:click="$set('askTest', true)" class="h-11 self-center rounded-xl bg-[#0e2433] px-5 text-[14px] font-black text-white">I-off ang Test mode</button>
        @else
            <button type="button" wire:click="testOn" wire:confirm="I-on ulit ang Test mode? Hihinto ang pagpapadala ng status at SMS." class="h-11 self-center rounded-xl bg-white px-5 text-[14px] font-black ring-1 ring-slate-300 dark:bg-white/5">I-on ulit ang Test mode</button>
        @endif
    </div>
    @if ($askTest && $testMode)
        <div class="flex flex-col gap-3 rounded-2xl bg-white p-5 ring-2 ring-[#f6be00] dark:bg-white/5">
            <b class="text-[17px]">I-off ang Test mode?</b>
            <span class="text-[14px] text-slate-600 dark:text-slate-300">Gawin ito kapag totoong trabaho na ang ginagawa sa bagong system.</span>
            <ul class="m-0 flex list-disc flex-col gap-1 pl-5 text-[14px]">
                <li>Tuloy ang pagpapadala sa <b>{{ $holding['links'] }} {{ \Illuminate\Support\Str::plural('connection', $holding['links']) }}</b>.</li>
                <li>Maipapadala sa CMS nila ang <b>{{ $holding['hold'] + $holding['waiting'] }} status</b> sa susunod na minuto, at makikita ng mga customer nila.</li>
                <li>Tuloy ulit ang <b>SMS</b> sa mga customer.</li>
                <li>Kapag nag-Test refresh ulit, babalik ang Test mode.</li>
            </ul>
            <label class="flex items-center gap-3 rounded-xl bg-[#fff8e6] px-4 py-3 text-[14px] font-bold ring-1 ring-[#f3d58a] dark:bg-white/5"><input type="checkbox" wire:model.live="realWork"> Totoong trabaho na ang mga scan sa bagong system</label>
            <span class="flex justify-end gap-2"><button type="button" wire:click="$set('askTest', false)" class="rounded-xl bg-white px-4 py-2.5 text-[13.5px] font-bold ring-1 ring-slate-200 dark:bg-white/5">Cancel</button><button type="button" wire:click="testOff" @disabled(! $realWork) class="rounded-xl bg-[#0e2433] px-5 py-2.5 text-[13.5px] font-black text-white disabled:opacity-40">I-off ang Test mode</button></span>
        </div>
    @endif

    @if ($asking && ! $off && ! $pending)
        <div class="flex flex-col gap-3 rounded-2xl bg-[#fff6f5] p-5 ring-2 ring-[#d64236] dark:bg-white/5">
            <b class="text-[17px]">I-off ang buong system?</b>
            @if ($road['trips'])
                <div class="rounded-xl bg-[#fff1dc] px-4 py-3 text-[14px] ring-1 ring-[#f0a93b] dark:bg-white/5"><b>⚠ {{ $road['trips'] }} trip ang nasa daan ngayon · {{ number_format($road['boxes']) }} box.</b> Hindi nila maise-save ang delivery kapag naka-off.</div>
            @endif
            <div class="grid gap-3 md:grid-cols-2">
                @foreach (['now' => ['Ngayon din', $road['trips'] ? 'Lahat, pati ang '.$road['trips'].' trip sa daan' : 'Walang trip sa daan ngayon'], 'after' => ['Pagkatapos ng mga trip ngayong araw', 'Kusang mag-o-off kapag nakabalik ang huling trip']] as $k => [$t, $d])
                    <button type="button" wire:click="$set('when', '{{ $k }}')" @class(['flex flex-col gap-0.5 rounded-xl bg-white px-4 py-3 text-left dark:bg-white/5', 'ring-2 ring-[#d64236]' => $when === $k, 'ring-1 ring-slate-200' => $when !== $k])><b class="text-[14.5px]">{{ $t }}</b><small class="text-[12.5px] text-slate-500">{{ $d }}</small></button>
                @endforeach
            </div>
            <label class="flex flex-col gap-1"><span class="text-[12.5px] font-bold text-slate-500">Mensahe sa lahat ng user</span><textarea wire:model="message" rows="2" class="rounded-xl border-0 bg-white px-4 py-3 text-[14px] ring-1 ring-slate-200 dark:bg-white/5"></textarea></label>
            <div class="grid gap-3 md:grid-cols-2">
                <label class="flex flex-col gap-1"><span class="text-[12.5px] font-bold text-slate-500">Babalik bandang (optional)</span><input type="datetime-local" wire:model="until" class="h-11 rounded-xl border-0 bg-white px-4 text-[14px] ring-1 ring-slate-200 dark:bg-white/5"></label>
                <label class="flex flex-col gap-1"><span class="text-[12.5px] font-bold text-slate-500">Dahilan (para sa record, kailangan)</span><input type="text" wire:model="reason" placeholder="hal. Update sa database · Part 49" class="h-11 rounded-xl border-0 bg-white px-4 text-[14px] ring-1 ring-slate-200 dark:bg-white/5">@error('reason')<small class="text-[12px] text-[#d64236]">Isulat ang dahilan.</small>@enderror</label>
            </div>
            <span class="flex gap-2"><button type="button" wire:click="cancel" class="rounded-xl bg-white px-4 py-2.5 text-[13.5px] font-bold ring-1 ring-slate-200 dark:bg-white/5">Huwag na</button><button type="button" wire:click="confirmOff" class="rounded-xl bg-[#d64236] px-5 py-2.5 text-[13.5px] font-black text-white">{{ $when === 'after' ? 'I-off pagkatapos ng mga trip' : 'I-off ngayon' }}</button></span>
        </div>
    @endif

    <div class="grid gap-4 md:grid-cols-2">
        <div class="flex flex-col gap-2 rounded-2xl bg-white p-5 ring-1 ring-slate-200 dark:bg-white/5 dark:ring-white/10">
            <b class="text-[15px]">Kapag naka-off</b>
            @foreach ([['Admin, Warehouse, Company', 'page na “Naka-maintenance”', false], ['Scan app', 'walang scan, may mensahe', false], ['Driver app', 'walang deliver, may mensahe', false], ['Scheduler', 'tigil ang photos, tracking, connector at paalala', false], ['Developer (/dev)', 'bukas pa rin, para ma-on mo ulit', true]] as [$t, $d, $okk])
                <span class="flex items-center gap-2 text-[13.5px]"><span @class(['size-2 shrink-0 rounded-full', 'bg-[#17895e]' => $okk, 'bg-[#d64236]' => ! $okk])></span><b class="w-[190px] shrink-0">{{ $t }}</b><span class="text-slate-600 dark:text-slate-300">{{ $d }}</span></span>
            @endforeach
        </div>
        <div class="flex flex-col gap-2 rounded-2xl bg-white p-5 ring-1 ring-slate-200 dark:bg-white/5 dark:ring-white/10">
            <b class="text-[15px]">History ng on at off</b>
            @forelse ($history as $h)
                <span class="flex gap-3 text-[13px]"><b class="w-[140px] shrink-0">{{ $h->created_at->format('M j · g:i A') }}</b><span class="w-[70px] shrink-0 font-extrabold {{ $label[$h->kind][1] ?? '' }}">{{ $label[$h->kind][0] ?? $h->kind }}</span><span class="text-slate-600 dark:text-slate-300">{{ $h->data['reason'] ?? '' }}{{ ! empty($h->data['auto']) ? ' · kusa, nakabalik ang mga trip' : '' }}</span></span>
            @empty
                <span class="text-[13px] text-slate-500">Wala pa.</span>
            @endforelse
            <small class="pt-1 text-[12px] text-slate-500">May abiso rin sa bell ng office sa bawat on at off.</small>
        </div>
    </div>
    <div class="flex flex-wrap items-center gap-3 rounded-xl bg-[#0b1620] px-4 py-3 font-mono text-[13px] text-slate-200"><span class="text-slate-400">Kung hindi mabuksan ang /dev, sa server:</span><span>php artisan system:on</span></div>
</div>
</x-filament-panels::page>
DISPATCH_FILE_END_8

# ---------------------------------------------------------------- resources/views/filament/pages/consolidator-connections.blade.php
mkdir -p 'resources/views/filament/pages'
cat > 'resources/views/filament/pages/consolidator-connections.blade.php' <<'DISPATCH_FILE_END_9'
@php
    $stCls = fn ($s) => match ($s) {
        'Online', 'Paired' => 'bg-[#17895e]/12 text-[#17895e]',
        'Paused', 'Offline' => 'bg-[#d64236]/12 text-[#d64236]',
        'Off' => 'bg-slate-200 text-slate-600',
        default => 'bg-slate-100 text-slate-500',
    };
    $evCls = [
        'hold' => ['In 10-min hold', 'bg-[#e8f1fb] text-[#2f6fb0]'], 'trip' => ['Waits for the trip to leave', 'bg-[#e8f1fb] text-[#2f6fb0]'],
        'ready' => ['Ready', 'bg-[#e8f1fb] text-[#2f6fb0]'], 'sent' => ['Sent · no answer yet', 'bg-[#fff6d6] text-[#8a6400]'],
        'saved' => ['Saved', 'bg-[#17895e]/12 text-[#17895e]'], 'skipped' => ['Skipped', 'bg-slate-100 text-slate-500'],
        'refused' => ['Refused', 'bg-[#d64236]/12 text-[#d64236]'], 'needs_mapping' => ['Needs mapping', 'bg-[#d64236]/12 text-[#d64236]'],
        'not_found' => ['Waiting · box not in their CMS', 'bg-[#fff6d6] text-[#8a6400]'], 'failed' => ['Will retry (their side)', 'bg-[#fff6d6] text-[#8a6400]'],
        'busy' => ['Will retry', 'bg-[#fff6d6] text-[#8a6400]'], 'retry' => ['Will retry', 'bg-[#fff6d6] text-[#8a6400]'],
        'cancelled' => ['Cancelled', 'bg-slate-100 text-slate-500'],
    ];
    $paired = $link?->isPaired();
@endphp
<x-filament-panels::page>
<div class="grid items-start gap-6 text-[#0e2433] xl:grid-cols-[360px_minmax(0,1fr)]">

    {{-- A · every consolidator --}}
    <section class="flex flex-col gap-3">
        <b class="text-base">A · Consolidators</b>
        @foreach ($cards as $c)
            <button type="button" wire:click="pickCon({{ $c['id'] }})" wire:key="card-{{ $c['id'] }}"
                @class(['flex flex-col gap-2 rounded-2xl bg-white p-4 text-left ring-1 dark:bg-white/5', 'ring-2 ring-[#f6be00]' => $c['id'] === $cur?->id, 'ring-slate-200 dark:ring-white/10' => $c['id'] !== $cur?->id])>
                <span class="flex items-center gap-3">
                    <span @class(['grid size-10 shrink-0 place-items-center rounded-xl text-[14px] font-black', 'bg-[#0e2433] text-white' => $c['link']?->isPaired(), 'bg-slate-100 text-slate-500' => ! $c['link']?->isPaired()])>{{ $c['code'] }}</span>
                    <span class="flex min-w-0 flex-1 flex-col"><b class="truncate text-[15px] dark:text-white">{{ $c['name'] }}</b><small class="truncate text-[12.5px] text-slate-500">{{ $c['sub'] }}</small></span>
                    <span class="flex shrink-0 flex-col items-end gap-1"><span class="rounded-full px-2.5 py-0.5 text-[11.5px] font-extrabold {{ $stCls($c['state']) }}">{{ $c['state'] }}</span>
                        @unless ($c['active'])<span class="rounded-full bg-slate-200 px-2 py-0.5 text-[10.5px] font-extrabold text-slate-600">Inactive</span>@endunless</span>
                </span>
                @if ($c['link']?->isPaired())
                    <span class="grid grid-cols-4 gap-2 text-center">
                        @foreach ($c['nums'] as [$v, $t, $cls])
                            <span class="flex flex-col rounded-lg bg-[#f6f8fa] py-1.5 dark:bg-white/5"><b @class(['text-[16px] dark:text-white', 'text-[#b97412]' => $cls === 'is-warn', 'text-[#d64236]' => $cls === 'is-bad'])>{{ number_format($v) }}</b><small class="text-[11px] text-slate-500">{{ $t }}</small></span>
                        @endforeach
                    </span>
                @endif
            </button>
        @endforeach
        @if ($hiddenInactive || $showInactive)
            <button type="button" wire:click="toggleInactive" class="w-fit text-[13px] font-bold text-slate-500 underline">{{ $showInactive ? '▾ Hide inactive' : '▸ Show inactive ('.$hiddenInactive.')' }}</button>
        @endif
        @if ($cards->isEmpty())
            <p class="rounded-2xl bg-white p-4 text-[13.5px] text-slate-500 ring-1 ring-slate-200">No consolidators yet. Add them in Consolidators first.</p>
        @endif

        <div class="flex flex-col gap-2 rounded-2xl bg-white p-4 ring-1 ring-slate-200 dark:bg-white/5 dark:ring-white/10">
            <b class="text-[14px] dark:text-white">Rules (all consolidators)</b>
            @foreach (\App\Support\Connectors\Rules::ALL as $k => [$t, $d])
                <button type="button" wire:click="toggleRule('{{ $k }}')" wire:key="rule-{{ $k }}" role="switch" aria-checked="{{ ($rules[$k] ?? false) ? 'true' : 'false' }}"
                    class="flex items-center gap-3 rounded-xl bg-[#f6f8fa] px-3.5 py-2.5 text-left ring-1 ring-slate-200 dark:bg-white/5 dark:ring-white/10">
                    <span class="flex flex-1 flex-col"><b class="text-[13.5px] dark:text-white">{{ $t }}</b><small class="text-[12px] text-slate-500">{{ $d }}</small></span>
                    <span @class(['relative h-6 w-11 shrink-0 rounded-full', 'bg-[#17895e]' => $rules[$k] ?? false, 'bg-slate-300' => ! ($rules[$k] ?? false)])><span @class(['absolute top-0.5 size-5 rounded-full bg-white shadow', 'left-[22px]' => $rules[$k] ?? false, 'left-0.5' => ! ($rules[$k] ?? false)])></span></span>
                </button>
            @endforeach
            <small class="text-[12px] text-slate-500">Load on truck goes when the trip leaves (the driver takes the trip), not at each scan. Remarks on their tracking page stay plain: only a note for the customer. Names, trips and reasons are kept for staff.</small>
            @unless ($scheduleOk)
                <small class="rounded-lg bg-[#fff6d6] px-3 py-2 text-[12px] text-[#8a6400]">The scheduler has not run in the last 10 minutes, so the Outbox is not sent by itself. Check the cron job (php artisan schedule:run every minute).</small>
            @endunless
        </div>
    </section>

    {{-- B · one consolidator --}}
    <section class="flex min-w-0 flex-col gap-3">
        @if ($cur)
        <b class="text-base">B · {{ $cur->company_name }} <span class="font-normal text-slate-500">· location code {{ $cur->code }}</span></b>
        <div class="flex flex-col gap-5 rounded-2xl bg-white p-6 shadow-[0_30px_60px_-34px_rgb(14_36_51/.45)] ring-1 ring-slate-200 dark:bg-white/5 dark:ring-white/10">
            <nav class="flex flex-wrap gap-2" aria-label="Connection tabs">
                @foreach (['conn' => ['Connection', null], 'map' => ['Status mapping', $needs ?: null], 'outbox' => ['Outbox', null]] as $k => [$label, $badge])
                    <button type="button" wire:click="setTab('{{ $k }}')" @class(['flex h-10 items-center gap-2 rounded-xl px-4 text-[14px] font-bold', 'bg-[#0e2433] text-white' => $tab === $k, 'bg-[#f6f8fa] text-[#0e2433] ring-1 ring-slate-200' => $tab !== $k])>
                        {{ $label }}@if ($badge)<span class="rounded-full bg-[#d64236] px-2 text-[11.5px] font-extrabold text-white">{{ $badge }}</span>@endif
                    </button>
                @endforeach
            </nav>

            {{-- ============================================================ Connection --}}
            @if ($tab === 'conn')
                <div class="grid gap-5 lg:grid-cols-2">
                    <div class="flex flex-col gap-4">
                        <label class="flex flex-col gap-1.5"><b class="text-[13.5px]">Connector address (on their server)</b>
                            <input type="url" wire:model="url" placeholder="https://connector.theircompany.com" class="h-11 rounded-xl border-0 bg-[#f6f8fa] px-3.5 font-mono text-[14px] ring-1 ring-slate-200 focus:ring-2 focus:ring-[#f6be00] dark:bg-white/5">
                            @error('url')<small class="text-[12.5px] text-[#d64236]">{{ $message }}</small>@enderror
                        </label>
                        <div class="flex flex-col gap-1.5"><b class="text-[13.5px]">How the statuses go</b>
                            <div class="grid gap-2 sm:grid-cols-2">
                                @foreach (['push' => ['Push (webhook)', 'We send at once · their connector has an HTTPS address'], 'pull' => ['Pull', 'Their connector asks every few minutes · nothing open on their server']] as $k => [$t, $d])
                                    <button type="button" wire:click="$set('mode', '{{ $k }}')" @class(['flex flex-col rounded-xl px-4 py-3 text-left ring-1', 'bg-[#fff6d6] ring-2 ring-[#f6be00]' => $mode === $k, 'bg-white ring-slate-200 dark:bg-white/5' => $mode !== $k])>
                                        <b class="text-[14px]">{{ $t }}</b><small class="text-[12px] text-slate-500">{{ $d }}</small>
                                    </button>
                                @endforeach
                            </div>
                            <small class="text-[12px] text-slate-500">The connector's own setting (CONNECTOR_MODE) decides; pairing reads it from there.</small>
                        </div>
                        <div><x-filament::button color="gray" wire:click="saveConnection">Save address</x-filament::button></div>
                    </div>

                    <div class="flex flex-col gap-3 rounded-xl bg-[#f6f8fa] p-4 ring-1 ring-slate-200 dark:bg-white/5 dark:ring-white/10">
                        <b class="text-[14px]">Pairing</b>
                        @if (! $paired)
                            <small class="text-[13px] text-slate-600">On their server: <code class="rounded bg-white px-1.5 py-0.5 dark:bg-black/30">php artisan connector:install</code>, or in the connector's Admin → Pairing and tokens → New pairing code. It shows a code, valid 10 minutes.</small>
                            <div class="flex gap-2">
                                <input type="text" wire:model="code" placeholder="K7Q-29M" maxlength="20" aria-label="Pairing code" class="h-11 w-40 rounded-xl border-0 bg-white px-3.5 font-mono text-[18px] font-black tracking-[0.2em] uppercase ring-1 ring-slate-300 focus:ring-2 focus:ring-[#f6be00] dark:bg-white/5">
                                <x-filament::button wire:click="pair" wire:loading.attr="disabled">Pair</x-filament::button>
                            </div>
                            @error('code')<small class="text-[12.5px] text-[#d64236]">{{ $message }}</small>@enderror
                        @else
                            <p class="flex items-center gap-2 text-[14px]"><span class="grid size-6 place-items-center rounded-full bg-[#17895e] text-[13px] font-black text-white">✓</span><b>Paired</b><span class="text-slate-500">· {{ $link->paired_at?->format('M j, Y g:i A') }} · token and secret exchanged by themselves (never shown)</span></p>
                            <div class="flex flex-wrap gap-2">
                                <x-filament::button color="gray" size="sm" wire:click="checkHealth">Check now</x-filament::button>
                                <x-filament::button color="gray" size="sm" wire:click="toggleOff">{{ $link->state === 'off' ? 'Start sending again' : 'Stop sending' }}</x-filament::button>
                                <x-filament::button color="danger" outlined size="sm" wire:click="revoke" wire:confirm="Revoke the pairing? Nothing more is sent until you pair again with a new code.">Revoke</x-filament::button>
                            </div>
                            <small class="text-[12px] text-slate-500">New token: make a new pairing code on their connector and press Revoke, then Pair again.</small>
                        @endif
                    </div>
                </div>

                @if ($paired)
                    @php($h = $link->health ?? [])
                    <div @class(['flex flex-col gap-3 rounded-xl p-4 ring-1', 'bg-[#fff6d6] ring-[#e7c766]' => in_array($link->state, ['offline', 'paused'], true), 'bg-[#17895e]/6 ring-[#17895e]/25' => ! in_array($link->state, ['offline', 'paused'], true)])>
                        <b class="text-[14px]">
                            @if (in_array($link->state, ['offline', 'paused'], true))
                                ⚠ {{ $link->stateLabel() }} · {{ $link->last_error }}
                            @elseif ($link->state === 'off')
                                Sending stopped by you
                            @else
                                ● Online · last seen {{ $link->last_seen_at?->diffForHumans() ?? 'never' }}
                            @endif
                        </b>
                        <div class="grid gap-3 text-[13px] sm:grid-cols-2 xl:grid-cols-4">
                            <span class="flex flex-col"><small class="text-slate-500">Connector</small><b>{{ $link->connector_name ?: '—' }} · {{ $link->version ?: '?' }}</b></span>
                            <span class="flex flex-col"><small class="text-slate-500">Their database</small><b>{{ ($h['cms']['ok'] ?? null) === true ? '✓ connected'.(filled($h['cms']['dispatch_user'] ?? null) ? ' · user "'.$h['cms']['dispatch_user'].'"' : '') : (($h['cms']['ok'] ?? null) === false ? '✗ '.($h['cms']['problem'] ?? 'not connected') : '—') }}</b></span>
                            <span class="flex flex-col"><small class="text-slate-500">Location code on their side</small><b @class(['text-[#d64236]' => filled($link->location_code) && $link->location_code !== $cur->code])>{{ $link->location_code ?: '—' }}{{ filled($link->location_code) && $link->location_code !== $cur->code ? ' ≠ '.$cur->code.' (fix it)' : '' }}</b></span>
                            <span class="flex flex-col"><small class="text-slate-500">Their statuses (Philippines, active)</small><b>{{ count($this->theirStatuses()) }} · read {{ $link->statuses_at?->diffForHumans() ?? 'never' }}</b></span>
                        </div>
                        @foreach (array_slice((array) ($h['warnings'] ?? []), 0, 4) as $w)
                            <small class="text-[12.5px] text-[#8a6400]">⚠ {{ is_array($w) ? ($w['text'] ?? json_encode($w)) : $w }}</small>
                        @endforeach
                    </div>

                    <div class="flex flex-col gap-2">
                        <b class="text-[14px]">Check one box in their CMS (reads only, writes nothing)</b>
                        <div class="flex gap-2">
                            <input type="text" wire:model="testBox" wire:keydown.enter="checkBox" placeholder="0110457" aria-label="Box number" class="h-11 w-48 rounded-xl border-0 bg-[#f6f8fa] px-3.5 font-mono text-[15px] ring-1 ring-slate-200 dark:bg-white/5">
                            <x-filament::button color="gray" wire:click="checkBox">Check</x-filament::button>
                        </div>
                        @error('testBox')<small class="text-[12.5px] text-[#d64236]">{{ $message }}</small>@enderror
                        @if ($testResult)
                            <span @class(['rounded-lg px-3 py-2 text-[13px]', 'bg-[#17895e]/10 text-[#0f6e4a]' => $testResult['ok'], 'bg-[#fff6d6] text-[#8a6400]' => ! $testResult['ok']])>{{ $testResult['ok'] ? '✓ ' : '' }}{{ $testResult['text'] }}</span>
                        @endif
                    </div>
                @endif
            @endif

            {{-- ============================================================ Status mapping (board 77) --}}
            @if ($tab === 'map')
                @if (! $link?->statuses)
                    <p class="rounded-xl bg-[#f6f8fa] p-4 text-[14px] text-slate-600">Pair first: the connector reads their own status list, then you map ours to theirs here.</p>
                @else
                    <div class="flex flex-wrap items-center gap-2">
                        <span class="rounded-full bg-[#17895e]/12 px-3 py-1 text-[12.5px] font-extrabold text-[#17895e]">{{ $nMapped }} mapped</span>
                        <span class="rounded-full bg-[#d64236]/12 px-3 py-1 text-[12.5px] font-extrabold text-[#d64236]">{{ $nEmpty }} need mapping</span>
                        <span class="rounded-full bg-slate-100 px-3 py-1 text-[12.5px] font-extrabold text-slate-500">{{ $nSkip }} not sent</span>
                        <span class="ml-auto flex flex-wrap gap-2">
                            <button type="button" wire:click="openStandard" class="h-9 rounded-lg bg-[#0e2433] px-3.5 text-[13px] font-extrabold text-white">＋ Add our standard statuses</button>
                            <x-filament::button color="gray" size="sm" wire:click="acceptAll">✓ Accept all suggestions</x-filament::button>
                            @if ($aiMap)<x-filament::button color="gray" size="sm" wire:click="aiSuggest" wire:loading.attr="disabled">✨ Suggest with AI</x-filament::button>@endif
                            <x-filament::button color="gray" size="sm" wire:click="refreshStatuses">↻ Read their statuses</x-filament::button>
                            <x-filament::button color="gray" size="sm" wire:click="clearAll" wire:confirm="Clear the whole mapping? Nothing is saved until you press Save.">Clear all</x-filament::button>
                            <x-filament::button size="sm" wire:click="saveMapping">Save mapping{{ $draftChanged ? ' •' : '' }}</x-filament::button>
                        </span>
                    </div>
                    @if ($stdOpen)
                        <div class="flex flex-col gap-3 rounded-xl bg-[#f6f8fa] p-4 ring-1 ring-slate-200 dark:bg-white/5 dark:ring-white/10">
                            <b class="text-[14.5px]">＋ Add our standard statuses · preview, nothing changes until you press Add</b>
                            <small class="text-[12.5px] text-slate-600"><b>Theirs</b> = keep using their similar status (their customers keep seeing what they know). <b>Ours (new)</b> = add Dispatch System's standard name to their CMS, the same at every consolidator. A name that is exactly the same is always theirs, never added twice. Only adds: their old statuses and the old rows of every box are never changed.</small>
                            <div class="overflow-x-auto rounded-xl bg-white ring-1 ring-slate-200 dark:bg-transparent">
                                <div class="min-w-[760px]">
                                    <div class="grid grid-cols-[1fr_1.1fr_1.5fr] bg-[#f6f8fa] px-4 py-2 text-[12px] font-bold text-slate-500 dark:bg-white/5"><span>Our event</span><span>Standard name</span><span>Use</span></div>
                                    @foreach ($std as $s)
                                        <div class="grid grid-cols-[1fr_1.1fr_1.5fr] items-center gap-2 border-t border-slate-100 px-4 py-1.5 text-[13px] dark:border-white/5" wire:key="std-{{ $s['code'] }}">
                                            <span class="text-slate-600">{{ $s['label'] }}</span><b>{{ $s['name'] }}</b>
                                            <span class="flex flex-wrap items-center gap-1.5">
                                                @if ($s['choice'] === 'exact')
                                                    <span class="rounded-full bg-[#17895e]/12 px-2.5 py-0.5 text-[11.5px] font-extrabold text-[#17895e]">Already there · #{{ $s['exact']['id'] }}</span>
                                                @else
                                                    @if ($s['similar'])
                                                        <button type="button" wire:click="setStd('{{ $s['code'] }}', 'theirs')" @class(['h-8 rounded-lg px-2.5 text-[12px] font-bold', 'bg-[#0e2433] text-white' => $s['choice'] === 'theirs', 'bg-white ring-1 ring-slate-200 dark:bg-white/5' => $s['choice'] !== 'theirs'])>Theirs: #{{ $s['similar']['id'] }} {{ \Illuminate\Support\Str::limit($s['similar']['name'], 34) }}</button>
                                                    @endif
                                                    <button type="button" wire:click="setStd('{{ $s['code'] }}', 'ours')" @class(['h-8 rounded-lg px-2.5 text-[12px] font-bold', 'bg-[#0e2433] text-white' => $s['choice'] === 'ours', 'bg-white ring-1 ring-slate-200 dark:bg-white/5' => $s['choice'] !== 'ours'])>Ours (new)</button>
                                                @endif
                                            </span>
                                        </div>
                                    @endforeach
                                </div>
                            </div>
                            @php($nAdd = collect($std)->where('choice', 'ours')->pluck('name')->unique()->count())
                            <div class="flex flex-wrap items-center gap-3">
                                <span class="flex-1 text-[13px] text-slate-600">Adds <b>{{ $nAdd }}</b> new {{ $nAdd === 1 ? 'status' : 'statuses' }} to their Philippines list (active), uses {{ count($std) - collect($std)->where('choice', 'ours')->count() }} of theirs, then maps and saves everything. Their staff will see the new names in their CMS too.</span>
                                <x-filament::button color="gray" size="sm" wire:click="openStandard">Cancel</x-filament::button>
                                <x-filament::button wire:click="addStandard" wire:loading.attr="disabled">{{ $nAdd ? 'Add '.$nAdd.' and map' : 'Map to theirs' }}</x-filament::button>
                            </div>
                            @if ($stdGrant)
                                <div class="flex flex-col gap-1.5 rounded-xl bg-[#fff6d6] px-4 py-3 ring-1 ring-[#e7c766]">
                                    <b class="text-[13.5px] text-[#8a6400]">Their connector may not add statuses yet (no INSERT on trackstatuses)</b>
                                    <span class="text-[12.5px] text-[#8a6400]">Their IT runs this once as the MySQL admin (Plesk → Databases → phpMyAdmin → SQL, or plesk db), then press Add again:</span>
                                    <code class="select-all rounded-lg bg-white px-3 py-2 font-mono text-[12.5px] ring-1 ring-[#e7c766] dark:bg-black/30">{{ $stdGrant }}</code>
                                </div>
                            @endif
                        </div>
                    @endif
                    <small class="text-[12.5px] text-slate-500">1) Tap a row on the left. 2) Tap their status on the right, or a ✨ suggestion. A place row left empty uses the "any place" row. "Needs mapping": those statuses wait at the connector and nothing is lost; they go when you save.</small>

                    <div class="grid items-start gap-5 2xl:grid-cols-[minmax(0,1.25fr)_minmax(0,1fr)]">
                        <div class="overflow-hidden rounded-xl ring-1 ring-slate-200 dark:ring-white/10">
                            <div class="grid grid-cols-[1.25fr_0.8fr_1.55fr_104px] bg-[#f6f8fa] px-4 py-2.5 text-[12px] font-bold text-slate-500 dark:bg-white/5"><span>In Dispatch System</span><span>Place</span><span>Their status</span><span></span></div>
                            <div class="max-h-[720px] overflow-y-auto">
                                @foreach ($groups as $g => $rows)
                                    <div class="border-t border-slate-100 bg-white px-4 pt-3 pb-1 text-[11.5px] font-extrabold tracking-wide text-slate-400 dark:bg-transparent">{{ $g }}</div>
                                    @foreach ($rows as $r)
                                        <button type="button" wire:click="selectRow('{{ $r['key'] }}')" wire:key="m-{{ $r['key'] }}"
                                            @class(['grid w-full grid-cols-[1.25fr_0.8fr_1.55fr_104px] items-center gap-2 border-t border-slate-100 px-4 py-2 text-left text-[13px] dark:border-white/5',
                                                'bg-[#fff6d6] ring-2 ring-inset ring-[#f6be00]' => $sel && $sel['key'] === $r['key'],
                                                'bg-[#d64236]/4' => ! ($sel && $sel['key'] === $r['key']) && ! $r['set'] && ! $r['place'] && $r['tag'] !== 'Optional'])>
                                            <b>{{ $r['label'] }}</b>
                                            <span class="text-slate-500">{{ $r['place'] ?? 'any' }}</span>
                                            <span @class(['truncate', 'text-[#d64236]' => ! $r['set'] && ! $r['place'] && $r['tag'] !== 'Optional', 'text-slate-400' => ! $r['set'] && $r['place'], 'text-slate-500 line-through' => $r['skip']])>{{ $r['their'] ?? ($r['place'] ? '(same as any place)' : '— choose their status —') }}</span>
                                            <span class="flex justify-end">@if ($r['set'] || ! $r['place'])<span @class(['whitespace-nowrap rounded-full px-2 py-0.5 text-[11px] font-extrabold',
                                                'bg-[#fff6d6] text-[#8a6400]' => $r['tag'] === 'Suggested',
                                                'bg-[#17895e]/12 text-[#17895e]' => $r['tag'] === 'Saved' || $r['tag'] === 'On their side',
                                                'bg-[#e8f1fb] text-[#2f6fb0]' => in_array($r['tag'], ['Changed', 'Accepted', 'Standard'], true),
                                                'bg-[#7c5cff]/12 text-[#5b3fd6]' => $r['tag'] === 'AI',
                                                'bg-[#d64236]/12 text-[#d64236]' => $r['tag'] === 'Needs mapping',
                                                'bg-slate-100 text-slate-500' => $r['tag'] === 'Optional',
                                                ])>{{ $r['tag'] }}</span>@endif</span>
                                        </button>
                                    @endforeach
                                @endforeach
                                <button type="button" wire:click="togglePlaces" class="flex w-full items-center gap-2 border-t border-slate-100 bg-[#f6f8fa] px-4 py-2.5 text-left text-[13px] font-bold dark:border-white/5 dark:bg-white/5">{{ $showPlaces ? '▾ Hide places' : '▸ Show places' }} ({{ $placeCount }}{{ $placesSet ? ' · '.$placesSet.' with their own status' : '' }})<small class="font-normal text-slate-500">· only when a place has its own status (like Tarlac). Empty = uses the main row.</small></button>
                            </div>
                        </div>

                        <div class="flex flex-col gap-3 rounded-xl bg-[#f6f8fa] p-4 ring-1 ring-slate-200 dark:bg-white/5 dark:ring-white/10 2xl:sticky 2xl:top-20">
                            @if (! $sel)
                                <b class="text-[14px]">Their statuses</b>
                                <p class="text-[13px] text-slate-500">Tap a row on the left to choose their status for it.</p>
                            @else
                                <b class="text-[14px]">Choosing for: <span class="text-[#2f6fb0]">{{ $sel['label'] }}{{ $sel['place'] ? ' · '.$sel['place'] : '' }}</span></b>
                                @if ($suggest->isNotEmpty())
                                    <div class="flex flex-col gap-1.5">
                                        <small class="text-[12px] font-bold text-slate-500">✨ Suggested (names that match)</small>
                                        @foreach ($suggest as $s)
                                            <button type="button" wire:click="pickStatus({{ $s['id'] }})" class="flex items-center gap-2 rounded-lg bg-[#fff6d6] px-3 py-2 text-left text-[13px] ring-1 ring-[#e7c766]">
                                                <b class="flex-1">#{{ $s['id'] }} {{ $s['name'] }}</b><small class="font-bold text-[#8a6400]">{{ $s['pct'] }}%</small>
                                            </button>
                                        @endforeach
                                    </div>
                                @endif
                                <input type="search" wire:model.live.debounce.250ms="statusSearch" placeholder="Search their statuses" aria-label="Search their statuses" class="h-10 rounded-lg border-0 bg-white px-3 text-[13.5px] ring-1 ring-slate-200 dark:bg-white/5">
                                <div class="flex max-h-[430px] flex-col gap-1 overflow-y-auto">
                                    @foreach ($statuses as $s)
                                        @php($on = ($draft[$sel['key']]['id'] ?? null) === $s['id'])
                                        <button type="button" wire:click="pickStatus({{ $s['id'] }})" wire:key="s-{{ $s['id'] }}" @class(['flex items-center gap-2 rounded-lg px-3 py-1.5 text-left text-[13px]', 'bg-[#0e2433] text-white' => $on, 'bg-white hover:bg-[#e8f1fb] dark:bg-white/5' => ! $on])>
                                            <span class="w-10 shrink-0 font-mono text-[12px] opacity-70">#{{ $s['id'] }}</span><span class="flex-1">{{ $s['name'] }}</span>@if ($s['code'])<small class="font-mono text-[11px] opacity-60">{{ $s['code'] }}</small>@endif
                                        </button>
                                    @endforeach
                                </div>
                                <div class="flex gap-2">
                                    <x-filament::button color="gray" size="sm" wire:click="skipRow">Don't send this one</x-filament::button>
                                    <x-filament::button color="gray" size="sm" wire:click="clearRow">Clear</x-filament::button>
                                </div>
                                <small class="text-[12px] text-slate-500">Only their Philippines statuses that are on are listed. Abroad and customs stay theirs.</small>
                            @endif
                        </div>
                    </div>
                @endif
            @endif

            {{-- ============================================================ Outbox (board 79) --}}
            @if ($tab === 'outbox')
                @if (! $paired)
                    <p class="rounded-xl bg-[#f6f8fa] p-4 text-[14px] text-slate-600">Not paired yet. Statuses of {{ $cur->company_name }} are not kept until the connector is paired.</p>
                @else
                    {{-- Part 71 (board 107): why it is not sent, and one button --}}
                    @php($bad = collect($check)->where('state', 'bad')->count())
                    @php($warn = collect($check)->where('state', 'warn')->count())
                    @php($holdN = (int) \App\Models\Connectors\ConnectorEvent::where('connector_link_id', $link->id)->where('state', 'hold')->where('send_after', '<=', now())->count())
                    <div x-data="{ open: {{ $bad || $holdN ? 'true' : 'false' }} }" @class(['ds-sc', 'is-bad' => $bad, 'is-warn' => ! $bad && $warn, 'is-ok' => ! $bad && ! $warn])>
                        <div class="ds-sc__head">
                            <span class="ds-sc__dot">{{ $bad ? '!' : ($warn ? '!' : '✓') }}</span>
                            <span class="ds-sc__title">
                                <b>{{ $bad ? 'Send check: hindi naipapadala · '.$bad.' '.($bad === 1 ? 'dahilan' : 'dahilan') : ($warn ? 'Send check: naipapadala, pero may babala' : 'Send check: kusang naipapadala') }}</b>
                                <small>{{ $holdN ? $holdN.' status ang lampas na sa 10-min hold at hindi pa naipapadala.' : ($bad ? 'Ayusin ang mga ✗ sa ibaba, o pindutin ang button.' : 'Lahat ng tinitingnan ay pasado.') }}</small>
                            </span>
                            <button type="button" x-on:click="open = ! open" class="ds-sc__ghost" x-text="open ? 'Hide' : 'Details'">Details</button>
                            <button type="button" wire:click="$refresh" class="ds-sc__ghost">↻ Check again</button>
                            <button type="button" wire:click="fixAndSend" wire:loading.attr="disabled" class="ds-sc__go">⚡ Ayusin at i-send ngayon</button>
                        </div>
                        @if ($askTestOff)
                            <div class="ds-sc__ask">
                                <b>I-off ang Test mode?</b>
                                <span>Maipapadala sa CMS ng mga consolidator ang mga status ({{ $holding['hold'] }} naka-hold, {{ $holding['waiting'] }} naghihintay) at tuloy ulit ang SMS sa mga customer. Makikita nila ito.</span>
                                <label><input type="checkbox" wire:model.live="realWork"> Totoong trabaho na ang mga scan sa bagong system</label>
                                <span class="flex gap-2"><button type="button" wire:click="cancelTestOff" class="ds-sc__ghost">Cancel</button><button type="button" wire:click="fixAndSend" @disabled(! $realWork) class="ds-sc__go">I-off at i-send</button></span>
                            </div>
                        @endif
                        <div x-show="open" x-cloak class="ds-sc__rows">
                            @foreach ($check as $c)
                                <div class="ds-sc__row" wire:key="sc-{{ $c['key'] }}">
                                    <span @class(['ds-sc__mark', 'is-'.$c['state']])>{{ $c['state'] === 'ok' ? '✓' : ($c['state'] === 'warn' ? '!' : '✗') }}</span>
                                    <span class="ds-sc__name"><b>{{ $c['name'] }}</b><small>{{ $c['now'] }}</small></span>
                                    <span class="ds-sc__why">{{ $c['why'] }}</span>
                                    <span class="ds-sc__fix">
                                        @if ($c['fix'] === 'test' && $c['state'] === 'bad')<button type="button" wire:click="$set('askTestOff', true)">I-off</button>
                                        @elseif ($c['fix'] === 'retry')<button type="button" wire:click="tryNow">Retry</button>
                                        @elseif ($c['fix'] === 'health')<button type="button" wire:click="checkHealth">Check</button>
                                        @elseif ($c['fix'] === 'map')<button type="button" wire:click="setTab('map')">Open</button>
                                        @endif
                                    </span>
                                </div>
                            @endforeach
                            @php($cron = collect($check)->firstWhere('key', 'cron'))
                            @php($cronLine = 'cd '.base_path().' && '.PHP_BINDIR.'/php artisan schedule:run >> /dev/null 2>&1')
                            @if ($cron && $cron['state'] !== 'ok')
                                <div class="ds-sc__cron" x-data="{ copied: false }">
                                    <b>Cron sa server (Plesk › Scheduled Tasks, bawat minuto):</b>
                                    <code>{{ $cronLine }}</code>
                                    <button type="button" x-on:click="navigator.clipboard.writeText(@js($cronLine)); copied = true" x-text="copied ? 'Copied' : 'Copy'">Copy</button>
                                </div>
                            @endif
                        </div>
                        @if ($lastFix)
                            <div class="ds-sc__result">✓ {{ collect($lastFix['done'])->push(($lastFix['sent'] ?? 0).' sent, '.($lastFix['saved'] ?? 0).' saved in their CMS')->join(' · ') }}{{ $lastFix['error'] ? ' · '.$lastFix['error'] : '' }}</div>
                        @endif
                    </div>
                    @if ($link->state === 'paused')
                        <div class="flex flex-wrap items-center gap-3 rounded-xl bg-[#d64236]/8 px-4 py-3 ring-1 ring-[#d64236]/25">
                            <b class="text-[#a5281f]">⏸ Paused by itself</b>
                            <span class="flex-1 text-[13.5px] text-[#a5281f]">{{ \App\Support\Connectors\Rules::PAUSE_AFTER }} tries in a row failed ({{ $link->last_error }}). Nothing is lost: the statuses wait here. It tries again every {{ \App\Support\Connectors\Rules::RETRY_MINUTES }} minutes{{ $link->mailed_at ? '; the admins were emailed' : '' }}.</span>
                            <button type="button" wire:click="tryNow" class="h-9 rounded-lg bg-white px-3 text-[13px] font-bold ring-1 ring-[#d64236]/30">↻ Try now</button>
                        </div>
                    @endif
                    <div class="flex flex-wrap items-center gap-2">
                        @foreach ($filters as $f)
                            <button type="button" wire:click="setFilter('{{ $f['k'] }}')" @class(['h-9 rounded-full px-3.5 text-[13px] font-bold', 'bg-[#0e2433] text-white' => $filter === $f['k'], 'bg-[#f6f8fa] text-[#0e2433] ring-1 ring-slate-200' => $filter !== $f['k']])>{{ $f['t'] }} <span class="ml-1 opacity-70">{{ $f['n'] }}</span></button>
                        @endforeach
                        <span class="ml-auto flex flex-wrap gap-2">
                            <input type="search" wire:model.live.debounce.400ms="boxSearch" placeholder="Box number" aria-label="Find a box" class="h-9 w-36 rounded-lg border-0 bg-[#f6f8fa] px-3 text-[13px] ring-1 ring-slate-200 dark:bg-white/5">
                            <button type="button" wire:click="sendNow" wire:loading.attr="disabled" class="h-9 rounded-lg bg-[#f6be00] px-3.5 text-[13px] font-extrabold text-[#0a1219]">▶ Send now</button>
                            <button type="button" wire:click="resendFailed" class="h-9 rounded-lg bg-white px-3.5 text-[13px] font-bold ring-1 ring-slate-200 dark:bg-white/5">↻ Resend failed</button>
                        </span>
                    </div>
                    <div class="overflow-x-auto rounded-xl ring-1 ring-slate-200 dark:ring-white/10">
                        <div class="min-w-[820px]">
                            <div class="grid grid-cols-[70px_82px_1.5fr_1.15fr_1fr_1.3fr_128px] bg-[#f6f8fa] px-4 py-2.5 text-[12px] font-bold text-slate-500 dark:bg-white/5"><span>Made</span><span>Box</span><span>Status → their status</span><span>Who · where</span><span>State</span><span>Answer from the connector</span><span></span></div>
                            @forelse ($rows as $r)
                                @php([$stT, $stC] = $evCls[$r['state']] ?? [$r['state'], 'bg-slate-100 text-slate-500'])
                                @php($act = match (true) {
                                    in_array($r['state'], ['hold', 'trip', 'ready'], true) => ['Cancel', 'bg-white ring-1 ring-slate-200'],
                                    $r['state'] === 'needs_mapping' => ['Map it', 'bg-[#d64236] text-white'],
                                    $r['state'] === 'saved' && ! $r['undo'] && ! $r['undone'] => ['Undo', 'bg-white ring-1 ring-slate-200'],
                                    in_array($r['state'], ['failed', 'retry', 'busy', 'not_found', 'refused'], true) => ['Resend', 'bg-white ring-1 ring-slate-200'],
                                    default => null,
                                })
                                <div class="grid grid-cols-[70px_82px_1.5fr_1.15fr_1fr_1.3fr_128px] items-center gap-2 border-t border-slate-100 px-4 py-2.5 text-[13px] dark:border-white/5" wire:key="ev-{{ $r['id'] }}">
                                    <span class="text-slate-500">{{ $r['at']->isToday() ? $r['at']->format('g:i A') : $r['at']->format('M j g:i A') }}</span>
                                    <b class="font-mono">{{ $r['box'] }}</b>
                                    <span class="flex flex-col"><b>{{ $r['prio'] ? '⚡ ' : '' }}{{ $r['ev'] }}</b><small class="text-[12px] text-slate-500">{{ $r['their'] }}</small></span>
                                    <span class="text-slate-600">{{ $r['who'] ?: '—' }}</span>
                                    <span class="flex flex-col gap-0.5"><span class="w-fit rounded-full px-2.5 py-0.5 text-[11.5px] font-extrabold {{ $stC }}">{{ $r['undone'] ? 'Undone' : $stT }}</span>
                                        @if ($r['sends'])<small class="text-[11.5px] text-slate-500">sends {{ $r['sends']->format('g:i A') }}</small>@endif</span>
                                    <span class="line-clamp-2 text-[12.5px] text-slate-600" title="{{ $r['msg'] }}">{{ $r['msg'] ?: ($r['row'] ? 'row '.$r['row'] : '—') }}{{ $r['ms'] ? ' · '.number_format($r['ms'] / 1000, 1).' s' : '' }}</span>
                                    <span class="flex justify-end gap-1.5">@if ($aiWhy && ! in_array($r['state'], ['saved', 'cancelled', 'skipped'], true))<button type="button" wire:click="askWhy({{ $r['id'] }})" class="h-8 rounded-lg bg-[#7c5cff]/10 px-2.5 text-[12px] font-bold text-[#5b3fd6]">Why?</button>@endif @if ($act)<button type="button" wire:click="rowAction({{ $r['id'] }})" @if ($act[0] === 'Undo') wire:confirm="Undo this status in their CMS? The connector removes its own row and the box goes back to its last status." @endif class="h-8 rounded-lg px-2.5 text-[12px] font-bold {{ $act[1] }}">{{ $act[0] }}</button>@endif</span>
                                </div>
                                @if (isset($why[$r['id']]))
                                    <div class="border-t border-slate-100 bg-[#faf8ff] px-4 py-2.5 text-[13px] text-[#3f2d99] dark:border-white/5 dark:bg-white/5" wire:key="why-{{ $r['id'] }}">✨ {{ $why[$r['id']] }}</div>
                                @endif
                            @empty
                                <p class="border-t border-slate-100 px-4 py-6 text-[13.5px] text-slate-500">Nothing here in the last 7 days.</p>
                            @endforelse
                        </div>
                    </div>
                    <small class="text-[12.5px] text-slate-500">Each status has its own ID, so sending it twice never makes two rows. Order: oldest first; with "Delivered and undo first" on, those (⚡) jump the line. Last 7 days, at most 150 rows.</small>

                    {{-- C · Backfill (board 79) --}}
                    <div class="mt-2 flex flex-col gap-4 rounded-xl bg-[#f6f8fa] p-5 ring-1 ring-slate-200 dark:bg-white/5 dark:ring-white/10">
                        <span class="flex flex-wrap items-center gap-3"><b class="text-[15px]">Backfill: send the history of boxes already on the way</b><small class="text-[12.5px] text-slate-500">once, when a connector is new, so their tracking has no gaps</small>
                            @if ($bfWaiting)
                                <span class="ml-auto flex items-center gap-2"><span class="rounded-full bg-[#e8f1fb] px-3 py-1 text-[12.5px] font-extrabold text-[#2f6fb0]">{{ number_format($bfWaiting) }} backfill statuses waiting · about {{ max(1, (int) ceil($bfWaiting / \App\Support\Connectors\Backfill::PER_MINUTE)) }} min</span>
                                    <x-filament::button color="gray" size="sm" wire:click="cancelBackfill" wire:confirm="Stop the backfill? The statuses not sent yet are cancelled (nothing already saved is changed).">Stop</x-filament::button></span>
                            @endif
                        </span>
                        <div class="flex flex-wrap items-end gap-3">
                            @foreach (['way' => ['Boxes on the way', 'unloaded, not delivered yet'], 'container' => ['One container', 'type the container no.'], 'dates' => ['Dates', 'boxes unloaded in the range']] as $k => [$t, $d])
                                <button type="button" wire:click="bfPick('{{ $k }}')" @class(['flex flex-col rounded-xl px-4 py-2.5 text-left ring-1', 'bg-[#e8f1fb] ring-2 ring-[#0e2433]' => $bfMode === $k, 'bg-white ring-slate-200 dark:bg-white/5' => $bfMode !== $k])><b class="text-[13.5px]">{{ $t }}</b><small class="text-[12px] text-slate-500">{{ $d }}</small></button>
                            @endforeach
                            @if ($bfMode === 'container')
                                <label class="flex flex-col gap-1"><small class="text-[12px] font-bold text-slate-500">Container</small><input type="text" wire:model="bfContainer" placeholder="MSKU 482 7716" class="h-10 w-48 rounded-lg border-0 bg-white px-3 font-mono text-[13.5px] ring-1 ring-slate-200 dark:bg-white/5"></label>
                            @endif
                            @if ($bfMode === 'dates')
                                <label class="flex flex-col gap-1"><small class="text-[12px] font-bold text-slate-500">From</small><input type="date" wire:model="bfFrom" class="h-10 rounded-lg border-0 bg-white px-3 text-[13.5px] ring-1 ring-slate-200 dark:bg-white/5"></label>
                                <label class="flex flex-col gap-1"><small class="text-[12px] font-bold text-slate-500">To</small><input type="date" wire:model="bfTo" class="h-10 rounded-lg border-0 bg-white px-3 text-[13.5px] ring-1 ring-slate-200 dark:bg-white/5"></label>
                            @endif
                            <label class="flex h-10 items-center gap-2 text-[13px]"><input type="checkbox" wire:model="bfDelivered" class="rounded"> Delivered boxes too</label>
                            <x-filament::button wire:click="previewBackfill" color="gray">Preview</x-filament::button>
                        </div>
                        @error('bfContainer')<small class="text-[12.5px] text-[#d64236]">{{ $message }}</small>@enderror
                        @if ($bfPreview)
                            <div class="grid gap-3 sm:grid-cols-4">
                                @foreach ([['Boxes', $bfPreview['boxes']], ['Statuses to send', $bfPreview['statuses']], ['Already sent before (left out)', $bfPreview['already']], ['Time at '.\App\Support\Connectors\Backfill::PER_MINUTE.' a minute', max(1, $bfPreview['minutes']).' min']] as [$t, $v])
                                    <span class="flex flex-col rounded-xl bg-white p-3 ring-1 ring-slate-200 dark:bg-white/5"><small class="text-[12px] text-slate-500">{{ $t }}</small><b class="text-[18px]">{{ is_int($v) ? number_format($v) : $v }}</b></span>
                                @endforeach
                            </div>
                            <span class="flex flex-wrap items-center gap-3"><span class="flex-1 text-[13px] text-slate-600">Sent slowly in the background with their real dates, oldest first, after the live statuses. Statuses their staff already typed the same day are skipped by the connector.{{ $rules['night'] ?? false ? ' Only at night (10 PM – 5 AM).' : '' }}</span>
                                <button type="button" wire:click="startBackfill" @disabled(! $bfPreview['statuses']) class="h-10 rounded-xl bg-[#f6be00] px-4 text-[13.5px] font-extrabold text-[#0a1219] disabled:opacity-40">Start backfill</button></span>
                        @endif
                    </div>
                @endif
            @endif
        </div>
        @endif
    </section>
</div>
</x-filament-panels::page>
DISPATCH_FILE_END_9

# ---------------------------------------------------------------- routes/console.php
mkdir -p 'routes'
cat > 'routes/console.php' <<'DISPATCH_FILE_END_10'
<?php

use App\Support\Photos\BoxPhotos;
use Illuminate\Foundation\Inspiring;
use Illuminate\Support\Facades\Artisan;
use Illuminate\Support\Facades\Schedule;

Artisan::command('inspire', function () {
    $this->comment(Inspiring::quote());
})->purpose('Display an inspiring quote');

Artisan::command('photos:prune', function () {
    $this->info(BoxPhotos::prune().' old box photos deleted.');
})->purpose('Delete box photos older than the keep time in Settings → Box photos');

Artisan::command('photos:work {--seconds=50}', function () {
    \Illuminate\Support\Facades\Cache::put('photos.schedule.seen', time(), 3600);
    $n = \App\Support\Photos\Storage\PhotoWork::work((int) $this->option('seconds'));
    $n && $this->info($n.' photos moved or copied.');
})->purpose('Settings → Photo storage: go on with moves and copies (the scheduler runs it every minute)');

Artisan::command('connectors:send {--seconds=50}', function () {
    if (! \App\Support\Connectors\Recorder::ready()) {
        return;
    }
    \Illuminate\Support\Facades\Cache::put('connectors.schedule.seen', time(), 3600);
    $r = \App\Support\Connectors\Sender::run((int) $this->option('seconds'));
    ($r['sent'] || $r['released']) && $this->info("{$r['sent']} statuses sent ({$r['saved']} saved), {$r['released']} out of the hold.");
})->purpose('Settings → Consolidator connections: send the Outbox to the connectors (the scheduler runs it every minute)');

Schedule::command('photos:prune')->dailyAt('02:30')->skip(fn () => \App\Support\Dev\SystemSwitch::isOff());
Schedule::command('floor:remind')->weekdays()->at('07:45')->skip(fn () => \App\Support\Dev\SystemSwitch::isOff()); // Part 66: boxes on the floor only in the system
Schedule::command('holds:due')->dailyAt('07:40')->skip(fn () => \App\Support\Dev\SystemSwitch::isOff()); // Part 65: holds that end today
Schedule::command('box-history:prune')->dailyAt('02:10')->skip(fn () => \App\Support\Dev\SystemSwitch::isOff()); // Part 60: Box history kept 1 year
Schedule::command('photos:work')->everyMinute()->withoutOverlapping(10)->skip(fn () => \App\Support\Dev\SystemSwitch::isOff());
Schedule::command('ai:work')->everyFifteenMinutes()->withoutOverlapping()->skip(fn () => \App\Support\Dev\SystemSwitch::isOff());
Schedule::command('aging:summary')->hourly()->withoutOverlapping()->skip(fn () => \App\Support\Dev\SystemSwitch::isOff());
Schedule::command('track:check')->everyFiveMinutes()->withoutOverlapping()->skip(fn () => \App\Support\Dev\SystemSwitch::isOff());
Schedule::command('sms:work')->everyFiveMinutes()->withoutOverlapping()->skip(fn () => \App\Support\Dev\SystemSwitch::isOff() || \App\Support\Dev\DbRefresh::testMode());
Schedule::command('track:summary')->dailyAt('18:00')->skip(fn () => \App\Support\Dev\SystemSwitch::isOff());
Schedule::command('photos:shrink')->everyTenMinutes()->withoutOverlapping()->skip(fn () => \App\Support\Dev\SystemSwitch::isOff());
// Part 71: proof that the cron runs, even in Test mode (Send check in Consolidator connections)
Schedule::call(fn () => \Illuminate\Support\Facades\Cache::put('schedule.seen', time(), 3600))->everyMinute()->name('schedule-heartbeat');
Schedule::command('connectors:send')->everyMinute()->withoutOverlapping(10)->skip(fn () => \App\Support\Dev\SystemSwitch::isOff() || \App\Support\Dev\DbRefresh::testMode());
Schedule::command('hubcounts:check')->dailyAt('09:15')->skip(fn () => \App\Support\Dev\SystemSwitch::isOff());

// Part 49: the Developer panel's Health sees that the scheduler runs
Schedule::call(fn () => \Illuminate\Support\Facades\Cache::put('schedule.seen', time(), 7200))->everyMinute()->name('schedule-seen');

// Part 51: keep Reverb running when Live is set up (does nothing otherwise), and keep chats for the days set
Schedule::command('reverb:keep')->everyMinute()->withoutOverlapping(5)->runInBackground();
Schedule::command('chat:prune')->dailyAt('03:10')->skip(fn () => \App\Support\Dev\SystemSwitch::isOff());
DISPATCH_FILE_END_10

# ---------------------------------------------------------------- tests/Feature/SendCheckPart71Test.php
mkdir -p 'tests/Feature'
cat > 'tests/Feature/SendCheckPart71Test.php' <<'DISPATCH_FILE_END_11'
<?php

use App\Filament\Dev\Pages\SystemStatus;
use App\Filament\Pages\ConsolidatorConnections;
use App\Models\AppSetting;
use App\Models\Connectors\ConnectorEvent;
use App\Models\Connectors\ConnectorLink;
use App\Models\Consolidator;
use App\Models\Deliverylog;
use App\Models\Invoice;
use App\Models\Tripinvoice;
use App\Models\User;
use App\Services\TripAssignment;
use App\Support\Connectors\Recorder;
use App\Support\Connectors\SendCheck;
use App\Support\Dev\TestMode;
use Database\Seeders\DemoSeeder;
use Filament\Facades\Filament;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Illuminate\Http\Client\Request;
use Illuminate\Support\Facades\Cache;
use Illuminate\Support\Facades\Http;
use Illuminate\Support\Facades\Storage;
use Livewire\Livewire;

uses(RefreshDatabase::class);

beforeEach(function () {
    $this->seed(DemoSeeder::class);
    Storage::fake('public');
    $this->driver = User::where('email', 'driver@example.com')->firstOrFail();
    $this->trip = Deliverylog::firstOrFail();
    $this->box = Tripinvoice::where('deliverylog_id', $this->trip->id)->firstOrFail();
    $con = Consolidator::where('code', Invoice::find($this->box->invoice_id)->location_code)->firstOrFail();
    $this->link = ConnectorLink::create(['consolidator_id' => $con->id, 'url' => 'https://conn.test', 'mode' => 'push',
        'token' => 'tok-123', 'secret' => 'sec-456', 'key_id' => 'key-1', 'state' => 'online', 'paired_at' => now(), 'last_seen_at' => now()]);
    Recorder::forgetLinks();
    Http::fake(function (Request $r) {
        if (str_ends_with(parse_url($r->url(), PHP_URL_PATH), '/api/v1/events')) {
            return Http::response(['results' => collect($r['events'])->values()->map(fn ($e, $i) => ['id' => $e['id'], 'result' => 'saved', 'row_id' => 900 + $i, 'trackstatus_id' => 15])->all()]);
        }

        return Http::response(str_contains($r->url(), 'health') ? ['version' => '2.7.0', 'cms' => ['ok' => true]] : ['results' => []]);
    });
    // a delivered box: one status in the 10-min hold, made 3 hours ago
    app(TripAssignment::class)->markDelivered($this->box, ['d.jpg'], $this->driver);
    ConnectorEvent::query()->update(['state' => 'hold', 'send_after' => now()->subHours(3)]);
});

it('says why it is not sent: Test mode on and no cron', function () {
    AppSetting::put('dev.test_mode', true);
    Cache::forget('schedule.seen');
    Cache::forget('connectors.schedule.seen');

    $rows = collect(SendCheck::rows($this->link->fresh()))->keyBy('key');

    expect($rows['test']['state'])->toBe('bad')->and($rows['test']['fix'])->toBe('test')
        ->and($rows['cron']['state'])->toBe('warn')->and($rows['cron']['now'])->toContain('hindi pa tumatakbo')
        ->and($rows['pair']['state'])->toBe('ok')
        ->and(SendCheck::blocked($rows->values()->all()))->toBe(1);
});

it('fixes and sends with one button: Test mode off, out of the hold, saved in their CMS', function () {
    AppSetting::put('dev.test_mode', true);
    $admin = User::where('email', 'admin@example.com')->firstOrFail();

    // without the tick, Test mode stays on and nothing goes
    $r = SendCheck::fixAndSend($this->link->fresh(), $admin, false);
    expect($r['sent'])->toBe(0)->and($r['error'])->not->toBeNull()->and(TestMode::on())->toBeTrue();

    $r = SendCheck::fixAndSend($this->link->fresh(), $admin, true);
    expect(TestMode::on())->toBeFalse()
        ->and($r['done'])->toContain('Test mode OFF')
        ->and($r['released'])->toBeGreaterThan(0)
        ->and($r['sent'])->toBe($r['released'])
        ->and(ConnectorEvent::where('state', 'saved')->count())->toBe($r['sent']);
});

it('keeps a status still inside its 10 minutes in the hold', function () {
    ConnectorEvent::query()->update(['send_after' => now()->addMinutes(5)]);
    $r = SendCheck::fixAndSend($this->link->fresh(), null, false);

    expect($r['sent'])->toBe(0)->and(ConnectorEvent::where('state', 'hold')->count())->toBeGreaterThan(0);
});

it('asks for the tick before Test mode goes off from the Outbox', function () {
    AppSetting::put('dev.test_mode', true);
    $this->actingAs(User::where('email', 'admin@example.com')->firstOrFail()->assignRole('super_admin'));
    Filament::setCurrentPanel(Filament::getPanel('admin'));

    Livewire::test(ConsolidatorConnections::class)->call('pickCon', $this->link->consolidator_id)->call('setTab', 'outbox')
        ->assertSee('Send check: hindi naipapadala')->assertSee('Ayusin at i-send ngayon')
        ->call('fixAndSend')->assertSet('askTestOff', true)->assertSee('Totoong trabaho na ang mga scan')
        ->set('realWork', true)->call('fixAndSend')->assertSet('askTestOff', false);

    expect(TestMode::on())->toBeFalse()->and(ConnectorEvent::where('state', 'saved')->exists())->toBeTrue();
});

it('turns Test mode off and on from Dev › System status, with history', function () {
    AppSetting::put('dev.test_mode', true);
    $this->artisan('dev:grant', ['email' => 'dev@example.com', '--new' => true])->assertSuccessful();
    $dev = User::where('email', 'dev@example.com')->firstOrFail();
    $this->actingAs($dev);
    Filament::setCurrentPanel(Filament::getPanel('dev'));

    $page = Livewire::test(SystemStatus::class)->assertSee('Test mode')->assertSee('I-off ang Test mode')
        ->call('testOff')->assertSet('askTest', true);
    expect(TestMode::on())->toBeTrue();

    $page->set('realWork', true)->call('testOff');
    expect(TestMode::on())->toBeFalse();

    $page->call('testOn');
    expect(TestMode::on())->toBeTrue()->and(TestMode::since())->not->toBeNull();
});
DISPATCH_FILE_END_11

echo "▶ Rebuilding the design"
npm run build

echo "▶ Clearing caches"
php artisan optimize:clear
php artisan queue:restart >/dev/null 2>&1 || true   # the worker picks up the new code

echo "▶ Running the tests"
php artisan test --filter='SendCheckPart71Test|ConnectorOutboxTest|DeveloperPanelPart49Test' || echo "Some tests failed — send the red text for help."

echo
echo "✓ Done. Backup: $BACKUP"
echo "  On the server after deploying:  php artisan optimize:clear && php artisan queue:restart"
echo "  Start the app with:  PHP_CLI_SERVER_WORKERS=4 php artisan serve   (or open https://dispatchsystem.test in Herd)"
