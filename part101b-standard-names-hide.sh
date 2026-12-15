#!/usr/bin/env bash
#
# Dispatch System — Part 101b: our names, hide, use standard for all
# Only the files changed in this step; the rest of your project is left as it is.
#
#   cd /var/www/vhosts/icargoxpress.net/wmsv2.icargoxpress.net   (or your project folder)
#   bash part101b-standard-names-hide.sh

set -euo pipefail
[ -f artisan ] || { echo "Run this from inside your DispatchSystem project folder (the one with 'artisan')."; exit 1; }

STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP="../DispatchSystem-backup-$STAMP.tar.gz"
echo "▶ Backing up the project to $BACKUP"
tar -czf "$BACKUP" --exclude=vendor --exclude=node_modules --exclude=storage/logs .

echo "▶ Writing 4 files"

# ---------------------------------------------------------------- app/Filament/Pages/ConsolidatorConnections.php
mkdir -p 'app/Filament/Pages'
cat > 'app/Filament/Pages/ConsolidatorConnections.php' <<'DISPATCH_FILE_END_0'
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
use App\Support\Connectors\StandardMap;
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

    /** Part 101 (board 137): ⭐ Standard mapping. Keys have dots, so they are stored with ~ (wire:model paths). */
    public array $stdNames = [];

    public bool $stdPlaces = false;

    public ?array $stdPlan = null;

    /** "linkId|key" => true: replace their row with the standard */
    public array $stdReplace = [];

    public bool $stdAddMissing = true;

    /** Part 101b: key(~) => true when the row is never shown to consolidators */
    public array $stdHidden = [];

    protected ?array $stdCache = null;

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
        $this->tab = in_array($tab, ['conn', 'map', 'rules', 'outbox', 'std'], true) ? $tab : 'conn';
        if ($this->tab === 'std') {
            $this->loadStd();
        }
    }

    // ---------------------------------------------------------------- ⭐ Standard (Part 101, board 137)

    protected static function stdIn(string $key): string
    {
        return str_replace('.', '~', $key);
    }

    protected static function stdOut(string $k): string
    {
        return str_replace('~', '.', $k);
    }

    protected function loadStd(): void
    {
        $this->stdNames = collect(StandardMap::all())->mapWithKeys(fn ($n, $k) => [static::stdIn($k) => $n])->all();
        $this->stdPlan = null;
        $this->stdHidden = collect(StandardMap::hidden())->mapWithKeys(fn ($k) => [static::stdIn($k) => true])->all();
    }

    protected function stdFromInputs(): array
    {
        return collect($this->stdNames)->mapWithKeys(fn ($n, $k) => [static::stdOut((string) $k) => trim((string) $n)])->filter()->all();
    }

    public function copyStd(int $linkId): void
    {
        $link = ConnectorLink::query()->find($linkId);
        if (! $link) {
            return;
        }
        $from = StandardMap::fromLink($link);
        $this->stdNames = collect($from)->mapWithKeys(fn ($n, $k) => [static::stdIn($k) => $n])->all() + $this->stdNames;
        Notification::make()->title('Copied '.count($from).' rows from '.$link->consolidatorName())->body('Check them, then press Save standard.')->success()->send();
    }

    public function saveStd(): void
    {
        $old = StandardMap::all();
        $new = $this->stdFromInputs();
        StandardMap::save($new, collect($this->stdHidden)->filter()->keys()->map(fn ($k) => static::stdOut((string) $k))->values()->all());
        $this->loadStd();
        // rows that followed the old name are ready to move to the new one (you still confirm with Apply)
        $this->stdReplace = [];
        foreach (StandardMap::links() as $l) {
            foreach ($l->mappings()->get() as $m) {
                if (! $m->skip && isset($old[$m->key], $new[$m->key]) && StandardMap::norm($old[$m->key]) !== StandardMap::norm($new[$m->key])
                    && StandardMap::norm((string) $m->status_name) === StandardMap::norm($old[$m->key])) {
                    $this->stdReplace[$l->id.'|'.static::stdIn($m->key)] = true;
                }
            }
        }
        $moved = count($this->stdReplace);
        Notification::make()->title('Standard saved')
            ->body($moved ? $moved.' rows of consolidators that follow the standard can move to the new names: press Apply to all to check and apply.' : 'Nothing was changed for the consolidators yet. Press Apply to all to use it.')
            ->success()->send();
        if ($moved) {
            $this->previewStd();
        }
    }

    /** Part 101b: fill the list with Dispatch System's names (still needs Save standard). */
    public function fillOurNames(): void
    {
        $names = StandardMap::ourNames($this->stdFromInputs());
        $this->stdNames = collect($names)->mapWithKeys(fn ($n, $k) => [static::stdIn($k) => $n])->all();
        Notification::make()->title('Filled with our names')->body('Check them, change any you like, then press Save standard.')->success()->send();
    }

    public function toggleHidden(string $k): void
    {
        $this->stdHidden[$k] = ! ($this->stdHidden[$k] ?? false);
    }

    /** Part 101b: every ⚠ row in the preview to "Use standard". */
    public function useStdForAll(): void
    {
        foreach ($this->stdPlan ?? [] as $p) {
            foreach ($p['different'] as $d) {
                $this->stdReplace[$p['id'].'|'.$d['k']] = true;
            }
        }
    }

    public function previewStd(): void
    {
        $std = StandardMap::all();
        $this->stdPlan = StandardMap::links()->map(function ($l) use ($std) {
            $p = StandardMap::plan($l, $std);

            return ['id' => $l->id, 'name' => $l->consolidatorName(), 'push' => $l->isPush(),
                'match' => count($p['match']) + count($p['set']), 'add' => count($p['add']),
                'different' => collect($p['different'])->map(fn ($d) => $d + ['k' => static::stdIn($d['key']), 'label' => Codes::label(explode('@', $d['key'])[0]),
                    'place' => str_contains($d['key'], '@') ? Str::title(str_replace('_', ' ', explode('@', $d['key'])[1])) : 'any'])->values()->all()];
        })->values()->all();
    }

    public function applyStd(): void
    {
        $std = StandardMap::all();
        if (! $std && ! StandardMap::hidden()) {
            Notification::make()->title('The standard is empty')->warning()->send();

            return;
        }
        $done = [];
        $errors = [];
        foreach (StandardMap::links() as $l) {
            $replace = collect($this->stdReplace)->filter()->keys()
                ->filter(fn ($k) => str_starts_with((string) $k, $l->id.'|'))
                ->map(fn ($k) => static::stdOut(substr((string) $k, strlen($l->id.'|'))))->values()->all();
            $r = StandardMap::apply($l, $replace, $this->stdAddMissing, Auth::user(), $std);
            $done[] = $l->consolidatorName().': '.$r['mapped'].' mapped'.($r['added'] ? ', '.$r['added'].' added' : '').($r['missing'] ? ', '.$r['missing'].' not in their CMS' : '');
            if ($r['error']) {
                $errors[] = $l->consolidatorName().': '.$r['error'];
            }
        }
        $this->stdPlan = null;
        $this->stdReplace = [];
        $this->loadDraft();
        Notification::make()->title('Standard applied')->body(implode(' · ', $done).'. What was already sent did not change.')->success()->persistent()->send();
        if ($errors) {
            Notification::make()->title('Some did not go through')->body(implode(' ', $errors))->danger()->persistent()->send();
        }
    }

    protected function stdView(): array
    {
        $links = StandardMap::links();
        $std = $this->stdFromInputs();
        $rows = collect(Codes::rows())->filter(fn ($r) => $r['code'] !== 'ds.correction')
            ->filter(fn ($r) => $this->stdPlaces || $r['place'] === null || isset($std[$r['key']]) || ($this->stdHidden[static::stdIn($r['key'])] ?? false))
            ->map(fn ($r) => $r + ['k' => static::stdIn($r['key']), 'use' => isset($std[$r['key']]) ? StandardMap::usage($std[$r['key']], $links) : null]);

        return ['stdGroups' => $rows->groupBy('group'), 'stdLinks' => $links, 'stdCount' => count($std) + count(array_filter($this->stdHidden)),
            'stdPlaceCount' => collect(Codes::rows())->whereNotNull('place')->count()];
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
            'std' => $this->stdView(),
            default => [],
        };
    }

    protected function mapView(?ConnectorLink $link): array
    {
        $list = $this->theirStatuses();
        $rows = collect(Codes::rows())->map(function ($r) {
            $d = $this->draft[$r['key']] ?? null;

            return $r + ['isStd' => $d && ! $d['skip'] && StandardMap::follows($d['name'] ?? null, $r['key'], $this->stdCache ??= StandardMap::all()), // Part 101
                'their' => $d ? ($d['skip'] ? 'Don\'t send' : '#'.$d['id'].' '.$d['name']) : null,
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
DISPATCH_FILE_END_0

# ---------------------------------------------------------------- app/Support/Connectors/StandardMap.php
mkdir -p 'app/Support/Connectors'
cat > 'app/Support/Connectors/StandardMap.php' <<'DISPATCH_FILE_END_1'
<?php

namespace App\Support\Connectors;

use App\Models\AppSetting;
use App\Models\Connectors\ConnectorLink;
use App\Models\Connectors\ConnectorMapping;
use App\Models\User;
use Illuminate\Support\Collection;
use Illuminate\Support\Facades\DB;
use Throwable;

/**
 * Part 101 (board 137): one standard mapping for every consolidator (sea, land, delivery).
 * Stored as  mapping key (code or code@place) => their status NAME. Each CMS numbers its statuses
 * differently, so it is applied by matching names. Applying changes only the mapping (the next
 * statuses); what was already sent is never touched. A consolidator may keep its own pick ("Own").
 */
class StandardMap
{
    public const KEY = 'connectors.standard';

    /** @return array<string, string> key => name */
    public static function all(): array
    {
        $v = AppSetting::get(static::KEY, []);
        $v = is_string($v) ? (json_decode($v, true) ?: []) : (array) $v;

        return collect($v)->map(fn ($n) => trim((string) $n))->filter()->all();
    }

    /** Part 101b: rows never shown to consolidators ("Don't send" at every consolidator). @return list<string> */
    public static function hidden(): array
    {
        $v = AppSetting::get(static::KEY.'.hidden', []);
        $v = is_string($v) ? (json_decode($v, true) ?: []) : (array) $v;

        return array_values(array_unique(array_map('strval', $v)));
    }

    /** @param array<string, string|null> $names  @param list<string>|null $hidden */
    public static function save(array $names, ?array $hidden = null): void
    {
        $known = collect(Codes::rows())->pluck('key')->all();
        $clean = collect($names)->only($known)->map(fn ($n) => trim((string) $n))->filter()->all();
        AppSetting::put(static::KEY, json_encode($clean, JSON_UNESCAPED_UNICODE));
        if ($hidden !== null) {
            AppSetting::put(static::KEY.'.hidden', json_encode(array_values(array_intersect(array_unique($hidden), $known))));
        }
    }

    /**
     * Part 101b: Dispatch System's names, written for the customer (board 137 list):
     * every "any" row, the island rows (Visayas / Mindanao), and "In transit to <place>" on the place rows
     * that already have an "arrived" name (so loaded and arrived are never the same status).
     *
     * @param  array<string, string>  $now
     * @return array<string, string>
     */
    public static function ourNames(array $now = []): array
    {
        $out = $now;
        foreach (Codes::rows() as $r) {
            [$code, $place, $key] = [$r['code'], $r['place'], $r['key']];
            if ($code === 'ds.correction') {
                continue;
            }
            if ($place === null) {
                $out[$key] = Codes::STANDARD[$code] ?? ($out[$key] ?? null);

                continue;
            }
            $kind = Codes::ALL[$code][2] ?? null;
            if ($kind === 'island') {
                $out[$key] = match ($code) {
                    'ds.to_port' => 'Handed to shipping line for '.$place,
                    'ds.sailing' => 'In transit by sea to '.$place,
                    'ds.arrived_port' => 'Arrived at '.$place.' port',
                    default => $out[$key] ?? null,
                };
            } elseif (in_array($code, ['ds.transfer_out', 'ds.partner_out'], true)) {
                $arrived = $code === 'ds.transfer_out' ? 'ds.transfer' : 'ds.partner_hub';
                if (isset($out[$key]) || isset($out[Codes::key($arrived, $place)])) {
                    $out[$key] = 'In transit to '.$place;
                }
            }
        }

        return collect($out)->filter()->map(fn ($n) => (string) $n)->all();
    }

    /** The standard from a consolidator whose mapping is already right. @return array<string, string> */
    public static function fromLink(ConnectorLink $link): array
    {
        return $link->mappings()->get()->filter(fn ($m) => ! $m->skip && $m->status_name)
            ->mapWithKeys(fn ($m) => [$m->key => (string) $m->status_name])->all();
    }

    /** Their active statuses (Philippines list), by lower-case name. */
    public static function theirs(ConnectorLink $link): Collection
    {
        $s = $link->statuses ?? [];
        $ph = $s['ph_branch_id'] ?? null;

        return collect($s['list'] ?? [])
            ->filter(fn ($x) => ($x['active'] ?? true) && ($ph === null || ($x['branch_id'] ?? null) === null || (int) $x['branch_id'] === (int) $ph))
            ->keyBy(fn ($x) => static::norm((string) $x['name']));
    }

    public static function norm(string $name): string
    {
        return mb_strtolower(preg_replace('/\s+/', ' ', trim($name)));
    }

    /** Is this row of a consolidator the standard one? */
    public static function follows(?string $theirName, string $key, ?array $std = null): bool
    {
        $std ??= static::all();

        return isset($std[$key]) && $theirName !== null && static::norm($theirName) === static::norm($std[$key]);
    }

    /** The consolidators to apply to: paired connectors. */
    public static function links(): Collection
    {
        return ConnectorLink::query()->with('consolidator')->get()->filter(fn ($l) => $l->isPaired())->values();
    }

    /**
     * What applying would do for one consolidator.
     *
     * @return array{match: list<string>, set: list<string>, add: list<string>, different: list<array{key: string, now: string, std: string}>}
     */
    public static function plan(ConnectorLink $link, ?array $std = null): array
    {
        $std ??= static::all();
        $theirs = static::theirs($link);
        $now = $link->mappings()->get()->keyBy('key');
        $out = ['match' => [], 'set' => [], 'add' => [], 'different' => []];
        // Part 101b: hidden rows become "Don't send"
        $hidden = static::hidden();
        foreach ($hidden as $key) {
            $m = $now->get($key);
            if ($m && $m->skip) {
                $out['match'][] = $key;
            } elseif ($m && $m->status_name) {
                $out['different'][] = ['key' => $key, 'now' => (string) $m->status_name, 'std' => '🚫 Not sent'];
            } else {
                $out['set'][] = $key;
            }
        }
        $std = array_diff_key($std, array_flip($hidden));
        foreach ($std as $key => $name) {
            $m = $now->get($key);
            $cur = $m && ! $m->skip ? $m->status_name : null;
            if ($cur !== null && static::norm($cur) === static::norm($name)) {
                $out['match'][] = $key;
            } elseif ($cur !== null || ($m && $m->skip)) {
                $out['different'][] = ['key' => $key, 'now' => $m->skip ? '(not sent)' : (string) $cur, 'std' => $name];
            } elseif ($theirs->has(static::norm($name))) {
                $out['set'][] = $key;
            } else {
                $out['add'][] = $key;
            }
        }

        return $out;
    }

    /** "3 of 4" for a standard name: how many consolidators have that status in their CMS. */
    public static function usage(string $name, ?Collection $links = null): array
    {
        $links ??= static::links();
        $has = $links->filter(fn ($l) => static::theirs($l)->has(static::norm($name)))->count();

        return [$has, $links->count()];
    }

    /**
     * Apply to one consolidator: map the rows that match by name, the different rows you chose,
     * and (if asked) add the missing names to their CMS first. Returns what was done.
     *
     * @param  list<string>  $replace  keys of "different" rows to replace with the standard
     * @return array{mapped: int, added: int, missing: int, pushed: bool, error: ?string}
     */
    public static function apply(ConnectorLink $link, array $replace = [], bool $addMissing = false, ?User $by = null, ?array $std = null): array
    {
        $std ??= static::all();
        $plan = static::plan($link, $std);
        $added = 0;
        $error = null;
        if ($addMissing && $plan['add'] && $link->isPush()) {
            $names = collect($plan['add'])->map(fn ($k) => ['name' => $std[$k], 'key' => $k])->unique('name')->values()->all();
            try {
                $res = (new Client($link))->send('POST', '/api/v1/statuses', [
                    'statuses' => $names, 'by' => array_filter(['name' => $by?->full_name, 'role' => $by ? Recorder::role($by) : null]),
                ]);
                $added = collect($res['statuses'] ?? [])->where('result', 'added')->count();
                Sender::refreshStatuses($link);
                $link->refresh();
            } catch (Throwable $e) {
                $error = 'Could not add the missing names: '.$e->getMessage();
            }
        }
        $theirs = static::theirs($link);
        $keys = array_merge($plan['set'], $plan['add'], array_values(array_intersect($replace, array_column($plan['different'], 'key'))));
        $mapped = 0;
        $missing = 0;
        $hidden = static::hidden();
        DB::transaction(function () use ($link, $keys, $std, $theirs, $hidden, &$mapped, &$missing) {
            foreach ($keys as $key) {
                if (in_array($key, $hidden, true)) { // Part 101b: never shown to this consolidator
                    ConnectorMapping::query()->updateOrCreate(['connector_link_id' => $link->id, 'key' => $key],
                        ['trackstatus_id' => null, 'status_name' => null, 'skip' => true]);
                    $mapped++;

                    continue;
                }
                $t = $theirs->get(static::norm($std[$key]));
                if (! $t) {
                    $missing++;

                    continue; // not in their CMS (not added): the row stays as it is
                }
                ConnectorMapping::query()->updateOrCreate(['connector_link_id' => $link->id, 'key' => $key],
                    ['trackstatus_id' => (int) $t['id'], 'status_name' => (string) $t['name'], 'skip' => false]);
                $mapped++;
            }
        });
        $pushed = false;
        if ($mapped && $link->isPush()) {
            try {
                Sender::pushMapping($link);
                $pushed = true;
            } catch (Throwable $e) {
                $error = trim(($error ? $error.' ' : '').'Saved here, but their connector did not take it: '.$e->getMessage());
            }
        }

        return ['mapped' => $mapped, 'added' => $added, 'missing' => $missing, 'pushed' => $pushed, 'error' => $error];
    }
}
DISPATCH_FILE_END_1

# ---------------------------------------------------------------- resources/views/filament/pages/consolidator-connections.blade.php
mkdir -p 'resources/views/filament/pages'
cat > 'resources/views/filament/pages/consolidator-connections.blade.php' <<'DISPATCH_FILE_END_2'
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
                @foreach (['conn' => ['Connection', null], 'map' => ['Status mapping', $needs ?: null], 'outbox' => ['Outbox', null], 'std' => ['⭐ Standard', null]] as $k => [$label, $badge])
                    <button type="button" wire:click="setTab('{{ $k }}')" @class(['flex h-10 items-center gap-2 rounded-xl px-4 text-[14px] font-bold', 'bg-[#0e2433] text-white' => $tab === $k, 'bg-[#f6f8fa] text-[#0e2433] ring-1 ring-slate-200' => $tab !== $k])>
                        {{ $label }}@if ($badge)<span class="rounded-full bg-[#d64236] px-2 text-[11.5px] font-extrabold text-white">{{ $badge }}</span>@endif
                    </button>
                @endforeach
            </nav>

            {{-- ============================================================ ⭐ Standard (Part 101, board 137) --}}
            @if ($tab === 'std')
                <div class="flex flex-col gap-4">
                    <div class="flex flex-wrap items-center gap-3">
                        <span class="flex-1 min-w-[16rem]"><b class="text-[16px]">Standard mapping</b><br><small class="text-slate-500">One list for every consolidator (sea, land, delivery). Matched by name in each CMS. Only the next statuses use it; what was sent stays.</small></span>
                        <x-filament::dropdown placement="bottom-end">
                            <x-slot name="trigger"><x-filament::button color="gray" size="sm">⧉ Copy from…</x-filament::button></x-slot>
                            <x-filament::dropdown.list>
                                @foreach ($stdLinks as $l)
                                    <x-filament::dropdown.list.item wire:click="copyStd({{ $l->id }})">{{ $l->consolidatorName() }}</x-filament::dropdown.list.item>
                                @endforeach
                            </x-filament::dropdown.list>
                        </x-filament::dropdown>
                        <x-filament::button color="gray" size="sm" wire:click="fillOurNames">✨ Fill with our names</x-filament::button>
                        <x-filament::button color="gray" size="sm" wire:click="saveStd" wire:loading.attr="disabled">Save standard</x-filament::button>
                        <x-filament::button size="sm" wire:click="previewStd" wire:loading.attr="disabled" :disabled="! $stdCount">Apply to all…</x-filament::button>
                    </div>

                    @if ($stdPlan !== null)
                        <div class="flex flex-col gap-3 rounded-2xl bg-white p-5 shadow-[0_30px_60px_-34px_rgb(14_36_51/.45)] ring-2 ring-[#f6be00] dark:bg-white/5">
                            <b class="text-[18px]">Apply the standard to {{ count($stdPlan) }} {{ count($stdPlan) === 1 ? 'consolidator' : 'consolidators' }}?</b>
                            <small class="text-slate-500">Preview · nothing changes until you press Apply. Only the next statuses use it; what was sent stays. ✓ same name · ＋ not in their CMS yet · ⚠ they map something else</small>
                            @foreach ($stdPlan as $p)
                                <div class="flex flex-col gap-2 border-t border-slate-100 pt-2 dark:border-white/5" wire:key="sp-{{ $p['id'] }}">
                                    <span class="flex flex-wrap items-center gap-2 text-[14px]"><b class="flex-1">{{ $p['name'] }}</b>
                                        <span class="rounded-full bg-[#17895e]/12 px-2.5 py-0.5 text-[12px] font-extrabold text-[#17895e]">✓ {{ $p['match'] }}</span>
                                        <span class="rounded-full bg-[#e8f1fb] px-2.5 py-0.5 text-[12px] font-extrabold text-[#2f6fb0]">＋ {{ $p['add'] }}</span>
                                        <span @class(['rounded-full px-2.5 py-0.5 text-[12px] font-extrabold', 'bg-[#fff6d6] text-[#8a6400]' => count($p['different']), 'bg-slate-100 text-slate-500' => ! count($p['different'])])>{{ count($p['different']) ? '⚠ '.count($p['different']).' different' : '—' }}</span></span>
                                    @foreach ($p['different'] as $d)
                                        @php($rk = $p['id'].'|'.$d['k'])
                                        <div class="flex flex-wrap items-center gap-2 rounded-xl bg-[#fff9e3] px-3 py-2 text-[13px] dark:bg-white/5" wire:key="sd-{{ $rk }}">
                                            <span class="flex-1 min-w-[14rem]"><b>{{ $d['label'] }} · {{ $d['place'] }}</b><br><span class="text-slate-500">Now: <b class="text-[#0e2433] dark:text-white">{{ $d['now'] }}</b> → Standard: <b class="text-[#0e2433] dark:text-white">{{ $d['std'] }}</b></span></span>
                                            <button type="button" wire:click="$set('stdReplace.{{ $rk }}', true)" @class(['rounded-lg px-3 py-1.5 font-extrabold', 'bg-[#0e2433] text-white' => $stdReplace[$rk] ?? false, 'ring-1 ring-slate-300' => ! ($stdReplace[$rk] ?? false)])>Use standard</button>
                                            <button type="button" wire:click="$set('stdReplace.{{ $rk }}', false)" @class(['rounded-lg px-3 py-1.5 font-extrabold', 'bg-[#0e2433] text-white' => ! ($stdReplace[$rk] ?? false), 'ring-1 ring-slate-300' => $stdReplace[$rk] ?? false])>Keep theirs</button>
                                        </div>
                                    @endforeach
                                    @if ($p['add'] && ! $p['push'])<small class="text-[#8a6400]">Pull mode: missing names cannot be added from here; add them in their CMS.</small>@endif
                                </div>
                            @endforeach
                            @if (collect($stdPlan)->sum(fn ($p) => count($p['different'])))
                                <button type="button" wire:click="useStdForAll" class="self-start rounded-lg px-3 py-1.5 text-[13px] font-extrabold ring-1 ring-slate-300">Use standard for all ⚠</button>
                            @endif
                            <label class="flex items-center gap-2 text-[13.5px]"><input type="checkbox" wire:model.live="stdAddMissing" class="rounded"> Add the missing names to their CMS (＋)</label>
                            <div class="flex justify-end gap-2">
                                <x-filament::button color="gray" size="sm" wire:click="$set('stdPlan', null)">Cancel</x-filament::button>
                                <x-filament::button size="sm" wire:click="applyStd" wire:loading.attr="disabled">Apply to {{ count($stdPlan) }} {{ count($stdPlan) === 1 ? 'consolidator' : 'consolidators' }}</x-filament::button>
                            </div>
                        </div>
                    @endif

                    <div class="overflow-hidden rounded-xl ring-1 ring-slate-200 dark:ring-white/10">
                        <div class="grid grid-cols-[1.2fr_0.7fr_2fr_110px] gap-2 bg-[#f6f8fa] px-4 py-2.5 text-[12px] font-bold text-slate-500 dark:bg-white/5"><span>In Dispatch System</span><span>Place</span><span>Standard name (their status)</span><span>In their CMS</span></div>
                        <div class="max-h-[720px] overflow-y-auto">
                            @foreach ($stdGroups as $g => $rows)
                                <div class="border-t border-slate-100 px-4 pt-3 pb-1 text-[11.5px] font-extrabold tracking-wide text-slate-400">{{ $g }}</div>
                                @foreach ($rows as $r)
                                    @php($hid = $stdHidden[$r['k']] ?? false)
                                    <div class="grid grid-cols-[1.2fr_0.7fr_2fr_110px] items-center gap-2 border-t border-slate-100 px-4 py-2 text-[13px] dark:border-white/5" wire:key="st-{{ $r['k'] }}">
                                        <b>{{ $r['label'] }}</b>
                                        <span class="text-slate-500">{{ $r['place'] ?? 'any' }}</span>
                                        <span class="flex items-center gap-2">
                                            {{-- Part 101b: 👁 shown to consolidators · 🚫 never sent (our own tracking keeps it) --}}
                                            <button type="button" wire:click="toggleHidden('{{ $r['k'] }}')" title="{{ $hid ? 'Hidden: never sent to consolidators. Tap to show.' : 'Shown to consolidators. Tap to hide.' }}" @class(['shrink-0 rounded-lg px-2 py-1 text-[12px] font-extrabold', 'bg-[#d64236]/12 text-[#d64236]' => $hid, 'bg-[#17895e]/12 text-[#17895e]' => ! $hid])>{{ $hid ? '🚫 Hidden' : '👁' }}</button>
                                            @if ($hid)
                                                <span class="text-slate-400">Not sent to consolidators</span>
                                            @else
                                                <input type="text" wire:model.blur="stdNames.{{ $r['k'] }}" placeholder="{{ $r['place'] ? '(same as any place)' : '— their status name —' }}" class="w-full rounded-lg border-0 px-3 py-1.5 text-[13px] ring-1 ring-slate-200 focus:ring-2 focus:ring-[#f6be00] dark:bg-white/5 dark:ring-white/10">
                                            @endif
                                        </span>
                                        <span>@if ($r['use'] && ! $hid)<span @class(['whitespace-nowrap rounded-full px-2 py-0.5 text-[11px] font-extrabold', 'bg-[#17895e]/12 text-[#17895e]' => $r['use'][0] === $r['use'][1], 'bg-[#fff6d6] text-[#8a6400]' => $r['use'][0] !== $r['use'][1]])>{{ $r['use'][0] }} of {{ $r['use'][1] }}{{ $r['use'][0] !== $r['use'][1] ? ' · ＋'.($r['use'][1] - $r['use'][0]) : '' }}</span>@endif</span>
                                    </div>
                                @endforeach
                            @endforeach
                            <button type="button" wire:click="$toggle('stdPlaces')" class="flex w-full items-center gap-2 border-t border-slate-100 bg-[#f6f8fa] px-4 py-2.5 text-left text-[13px] font-bold dark:border-white/5 dark:bg-white/5">{{ $stdPlaces ? '▾ Hide places' : '▸ Show places' }} ({{ $stdPlaceCount }})<small class="font-normal text-slate-500">· Visayas / Mindanao, each hub. Empty = uses the "any" row.</small></button>
                        </div>
                    </div>
                    <small class="text-slate-500">🚫 Hidden: the status still happens here (Scan app, Driver app, Box history, Consolidator tracking) but is never sent; what was sent before stays. Press Save standard after typing. Editing later: consolidators whose rows follow the old name are picked for the new one in the preview; rows they chose themselves stay (“Keep theirs”).</small>
                </div>
            @endif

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
                                                ])>{{ $r['tag'] }}</span>@endif @if ($r['isStd'] ?? false)<span class="ml-1 whitespace-nowrap rounded-full bg-[#17895e]/12 px-1.5 py-0.5 text-[11px] font-extrabold text-[#17895e]" title="Follows the standard (Part 101)">⭐</span>@endif</span>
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
DISPATCH_FILE_END_2

# ---------------------------------------------------------------- tests/Feature/StandardMapPart101Test.php
mkdir -p 'tests/Feature'
cat > 'tests/Feature/StandardMapPart101Test.php' <<'DISPATCH_FILE_END_3'
<?php

use App\Models\Connectors\ConnectorEvent;
use App\Models\Connectors\ConnectorLink;
use App\Models\Connectors\ConnectorMapping;
use App\Models\Consolidator;
use App\Support\Connectors\StandardMap;
use Database\Seeders\DemoSeeder;
use Illuminate\Foundation\Testing\RefreshDatabase;

uses(RefreshDatabase::class);

/** Part 101 (board 137): one standard mapping, applied to every consolidator by name. */
beforeEach(function () {
    $this->seed(DemoSeeder::class);
    if (\Illuminate\Support\Facades\Schema::hasColumn('logistichubs', 'island')) {
        $h = \App\Models\Logistichub::query()->orderBy('id')->get();
        $h[0]->forceFill(['island' => 'visayas'])->saveQuietly();
        ($h[1] ?? $h[0]->replicate()->forceFill(['hub_name' => 'Davao', 'hub_code' => 'DVO']))->forceFill(['island' => 'mindanao'])->saveQuietly();
    }
    ConnectorLink::query()->delete();
    $con = Consolidator::firstOrFail();
    $this->link = ConnectorLink::create(['consolidator_id' => $con->id, 'url' => 'https://conn.test', 'mode' => 'pull',
        'token' => 'tok', 'secret' => 'sec', 'key_id' => 'k1', 'state' => 'online', 'paired_at' => now(),
        'statuses' => ['ph_branch_id' => null, 'list' => [
            ['id' => 46, 'name' => 'Arrived Visayas Port', 'branch_id' => null, 'active' => true],
            ['id' => 47, 'name' => 'Arrived Mindanao Port', 'branch_id' => null, 'active' => true],
            ['id' => 31, 'name' => 'Transfer to Region 2 Hub', 'branch_id' => null, 'active' => true],
            ['id' => 15, 'name' => 'Delivered', 'branch_id' => null, 'active' => true],
        ]]]);
});

it('saves the standard and plans by name', function () {
    StandardMap::save(['ds.arrived_port@visayas' => 'Arrived Visayas Port', 'ds.arrived_port@mindanao' => ' Arrived Mindanao Port ',
        'ds.delivered' => 'Delivered', 'ds.sailing' => 'Shipped to island', 'not.a.code' => 'x']);
    expect(StandardMap::all())->toBe(['ds.arrived_port@visayas' => 'Arrived Visayas Port', 'ds.arrived_port@mindanao' => 'Arrived Mindanao Port',
        'ds.delivered' => 'Delivered', 'ds.sailing' => 'Shipped to island']);

    ConnectorMapping::create(['connector_link_id' => $this->link->id, 'key' => 'ds.delivered', 'trackstatus_id' => 31, 'status_name' => 'Transfer to Region 2 Hub', 'skip' => false]);
    $p = StandardMap::plan($this->link->fresh());
    expect($p['set'])->toBe(['ds.arrived_port@visayas', 'ds.arrived_port@mindanao'])
        ->and($p['add'])->toBe(['ds.sailing'])
        ->and($p['different'][0]['key'])->toBe('ds.delivered');
});

it('applies: maps by name, replaces only what you chose, and never touches what was sent', function () {
    StandardMap::save(['ds.arrived_port@mindanao' => 'Arrived Mindanao Port', 'ds.delivered' => 'Delivered']);
    ConnectorMapping::create(['connector_link_id' => $this->link->id, 'key' => 'ds.delivered', 'trackstatus_id' => 31, 'status_name' => 'Transfer to Region 2 Hub', 'skip' => false]);
    $events = ConnectorEvent::count();

    $r = StandardMap::apply($this->link->fresh()); // "Keep theirs" for Delivered
    expect($r['mapped'])->toBe(1)
        ->and(ConnectorMapping::where('key', 'ds.arrived_port@mindanao')->value('trackstatus_id'))->toBe(47)
        ->and(ConnectorMapping::where('key', 'ds.delivered')->value('trackstatus_id'))->toBe(31);

    StandardMap::apply($this->link->fresh(), ['ds.delivered']); // "Use standard"
    expect(ConnectorMapping::where('key', 'ds.delivered')->value('trackstatus_id'))->toBe(15)
        ->and(StandardMap::follows('Delivered', 'ds.delivered'))->toBeTrue()
        ->and(ConnectorEvent::count())->toBe($events);
});

it('opens the Standard tab', function () {
    \Filament\Facades\Filament::setCurrentPanel(\Filament\Facades\Filament::getPanel('admin'));
    $this->actingAs(\App\Models\User::where('email', 'admin@example.com')->firstOrFail()->assignRole('super_admin'));
    StandardMap::save(['ds.delivered' => 'Delivered']);
    \Livewire\Livewire::test(\App\Filament\Pages\ConsolidatorConnections::class, ['con' => $this->link->consolidator_id])
        ->call('setTab', 'std')->assertSee('Standard mapping')->assertSee('Apply to all')
        ->call('previewStd')->assertSee('Apply the standard to 1 consolidator?')
        ->call('applyStd');
    expect(ConnectorMapping::where('key', 'ds.delivered')->value('trackstatus_id'))->toBe(15);
});

it('counts how many consolidators have a name', function () {
    expect(StandardMap::usage('arrived visayas port'))->toBe([1, 1])
        ->and(StandardMap::usage('Shipped to Mindanao port'))->toBe([0, 1]);
});

/** Part 101b: our names, hidden rows, and Use standard for all. */
it('fills our names: any rows, islands, and In transit next to an arrived place row', function () {
    $names = StandardMap::ourNames(['ds.transfer@tarlac' => 'Transferred Luzon Hub - Tarlac']);
    expect($names['ds.unloaded'])->toBe('Arrived at Philippine Warehouse')
        ->and($names['ds.load.1'])->toBe('Out for delivery')
        ->and($names['ds.transfer@tarlac'])->toBe('Transferred Luzon Hub - Tarlac');
    if (\Illuminate\Support\Facades\Schema::hasColumn('logistichubs', 'island')) {
        expect($names['ds.arrived_port@mindanao'] ?? null)->toBe('Arrived at Mindanao port')
            ->and($names['ds.to_port@visayas'] ?? null)->toBe('Handed to shipping line for Visayas');
    }
    if (in_array('ds.transfer_out@tarlac', collect(\App\Support\Connectors\Codes::rows())->pluck('key')->all(), true)) {
        expect($names['ds.transfer_out@tarlac'])->toBe('In transit to Tarlac');
    }
});

it('hides a row: Don\'t send at the consolidator, nothing sent before changes', function () {
    ConnectorMapping::create(['connector_link_id' => $this->link->id, 'key' => 'ds.waiting_next_try', 'trackstatus_id' => 15, 'status_name' => 'Delivered', 'skip' => false]);
    StandardMap::save(['ds.delivered' => 'Delivered'], ['ds.waiting_next_try', 'ds.back_to_hub.2']);
    expect(StandardMap::hidden())->toBe(['ds.waiting_next_try', 'ds.back_to_hub.2']);

    $p = StandardMap::plan($this->link->fresh());
    expect($p['set'])->toContain('ds.back_to_hub.2')
        ->and(collect($p['different'])->pluck('key')->all())->toBe(['ds.waiting_next_try']);

    StandardMap::apply($this->link->fresh(), ['ds.waiting_next_try']); // Use standard for all
    expect((bool) ConnectorMapping::where('key', 'ds.waiting_next_try')->value('skip'))->toBeTrue()
        ->and((bool) ConnectorMapping::where('key', 'ds.back_to_hub.2')->value('skip'))->toBeTrue()
        ->and(ConnectorMapping::where('key', 'ds.delivered')->value('trackstatus_id'))->toBe(15);
});
DISPATCH_FILE_END_3

echo "▶ Clearing caches"
php artisan optimize:clear
php artisan queue:restart >/dev/null 2>&1 || true   # the worker picks up the new code

echo "▶ Running the tests"
php artisan test --filter="StandardMapPart101Test|ConnectorOutboxTest" || echo "Some tests failed — send the red text for help."

echo
echo "✓ Done. Backup: $BACKUP"
