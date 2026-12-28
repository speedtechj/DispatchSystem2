#!/usr/bin/env bash
#
# Dispatch System — Part 158b: fixes
# Only the files changed in this step; the rest of your project is left as it is.
#
#   cd /var/www/vhosts/icargoxpress.net/wmsv2.icargoxpress.net   (or your project folder)
#   bash part158b-fix.sh

set -euo pipefail
[ -f artisan ] || { echo "Run this from inside your DispatchSystem project folder (the one with 'artisan')."; exit 1; }

STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP="../DispatchSystem-backup-$STAMP.tar.gz"
echo "▶ Backing up the files this update changes to $BACKUP"
# Part 160: only the files this update changes (not the whole project and its photos): seconds, not minutes
DS_FILES=('app/Filament/Pages/ConsolidatorConnections.php' 'app/Support/Connectors/StandardMap.php' 'tests/Feature/IslandStatusesPart159Test.php' 'tests/Feature/ReturnUndoPart158Test.php')
DS_HAVE=(); for f in "${DS_FILES[@]}"; do [ -e "$f" ] && DS_HAVE+=("$f"); done
if [ ${#DS_HAVE[@]} -gt 0 ]; then tar -czf "$BACKUP" "${DS_HAVE[@]}"; else tar -czf "$BACKUP" --files-from /dev/null; fi
{ ls -1t ../DispatchSystem-backup-*.tar.gz 2>/dev/null || true; } | tail -n +6 | while read -r f; do rm -f "$f"; done   # keep the last 5

echo "▶ Writing 4 files (next to the old ones first, then all at once)"

# ---------------------------------------------------------------- app/Filament/Pages/ConsolidatorConnections.php
mkdir -p 'app/Filament/Pages'
cat > 'app/Filament/Pages/ConsolidatorConnections.php.ds-new' <<'DISPATCH_FILE_END_0'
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
        $std = StandardMap::forUse(); // Part 159: with Mindanao rows of the islands you set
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
        $std = StandardMap::forUse(); // Part 159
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
            $done[] = $l->consolidatorName().': '.$r['mapped'].' mapped, '.$r['added'].' added'.($r['missing'] ? ', '.$r['missing'].' not in their CMS' : '');
            if ($r['error']) {
                $errors[] = $l->consolidatorName().': '.$r['error'];
            }
        }
        $this->stdPlan = null;
        $this->stdReplace = [];
        $this->loadDraft();
        // Part 101c: one message, errors first, so nothing is missed
        Notification::make()->title($errors ? 'Standard applied, with problems' : 'Standard applied')
            ->body(($errors ? '⚠ '.implode(' ', $errors).' — ' : '').implode(' · ', $done).'. What was already sent did not change.'
                .(! $this->stdAddMissing ? ' (Add the missing names was off.)' : ''))
            ->{$errors ? 'warning' : 'success'}()->persistent()->send();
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

    /** Part 125 (board 157): how many standard names their list does not have yet (shown on the button). */
    public function standardMissing(?array $list = null): int
    {
        $have = collect($list ?? $this->theirStatuses())->map(fn ($x) => mb_strtolower(trim((string) ($x['name'] ?? ''))))->flip();

        return collect(Codes::STANDARD)->except(['ds.delivered_damaged', 'ds.back_to_hub.3'])->unique()
            ->reject(fn ($name) => $have->has(mb_strtolower($name)))->count();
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
            'stdMissing' => $this->standardMissing($list), // Part 125 (board 157)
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
cat > 'app/Support/Connectors/StandardMap.php.ds-new' <<'DISPATCH_FILE_END_1'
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

        // Part 159: nothing named "Per_Box"
        return collect($v)->map(fn ($n) => trim((string) $n))->filter()->reject(fn ($n, $k) => str_ends_with((string) $k, '@per_box'))->all();
    }

    /**
     * Part 159: the standard to apply. An island row you set (Visayas) brings the same row for islands added later
     * (Mindanao of a per box hub), with our name. Only rows of a code you already set for an island.
     *
     * @return array<string, string>
     */
    public static function forUse(): array
    {
        $v = static::all();
        $codes = collect(array_keys($v))->filter(fn ($k) => str_contains($k, '@'))->map(fn ($k) => explode('@', $k)[0])
            ->filter(fn ($c) => (Codes::ALL[$c][2] ?? null) === 'island')->unique();
        if ($codes->isEmpty()) {
            return $v;
        }
        foreach (static::ourNames() as $key => $name) {
            if (! isset($v[$key]) && str_contains($key, '@') && $codes->contains(explode('@', $key)[0])) {
                $v[$key] = $name;
            }
        }

        return $v;
    }

    /** Part 101b: rows never shown to consolidators ("Don't send" at every consolidator). @return list<string> */
    public static function hidden(): array
    {
        $v = AppSetting::get(static::KEY.'.hidden', []);
        $v = is_string($v) ? (json_decode($v, true) ?: []) : (array) $v;

        return static::withIslandSiblings(array_values(array_unique(array_map('strval', $v))));
    }

    /**
     * Part 159: a sea status hidden for one island is hidden for every island (a new Mindanao row of a hidden
     * "Handed to shipping line" is hidden too, and never added to their CMS).
     *
     * @param  list<string>  $keys
     * @return list<string>
     */
    public static function withIslandSiblings(array $keys): array
    {
        $codes = collect($keys)->map(fn ($k) => explode('@', $k)[0])
            ->filter(fn ($c) => (Codes::ALL[$c][2] ?? null) === 'island')->unique();
        foreach ($codes as $code) {
            foreach (Codes::places('island') as $place) {
                $keys[] = Codes::key($code, $place);
            }
        }

        return array_values(array_unique($keys));
    }

    /** Part 159: island rows of this consolidator set to "Don't send" make the other islands' rows "Don't send" too. @return list<string> */
    public static function skippedFor(ConnectorLink $link): array
    {
        return static::withIslandSiblings($link->mappings()->where('skip', true)->pluck('key')->map(fn ($k) => (string) $k)->all());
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
                    'ds.partner_pickup' => 'Picked up by partner hub for shipping to '.$place,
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
        $std ??= static::forUse(); // Part 159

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
        $std ??= static::forUse(); // Part 159
        $theirs = static::theirs($link);
        $now = $link->mappings()->get()->keyBy('key');
        $out = ['match' => [], 'set' => [], 'add' => [], 'different' => []];
        // Part 101b: hidden rows become "Don't send" (Part 159: and the other islands of a row they do not send)
        $hidden = array_values(array_unique(array_merge(static::hidden(), static::skippedFor($link))));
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
                $out['different'][] = ['key' => $key, 'now' => $m->skip ? '(not sent)' : (string) $cur, 'std' => $name,
                    'new' => ! $theirs->has(static::norm($name))]; // Part 101d: Use standard will add this name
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
        $std ??= static::forUse(); // Part 159
        $plan = static::plan($link, $std);
        $added = 0;
        $error = null;
        $got = []; // Part 101c: the ids from their answer (like "＋ Add our standard statuses"), by lower-case name
        // Part 101d: also the names of the ⚠ rows you chose "Use standard" for, when their CMS does not have them yet
        $theirsNow = static::theirs($link);
        $hiddenNow = array_values(array_unique(array_merge(static::hidden(), static::skippedFor($link)))); // Part 159
        $toAdd = collect($plan['add'])->merge(array_values(array_intersect($replace, array_column($plan['different'], 'key'))))
            ->reject(fn ($k) => in_array($k, $hiddenNow, true) || ! isset($std[$k]) || $theirsNow->has(static::norm($std[$k])))
            ->unique()->values()->all();
        if ($addMissing && $toAdd) {
            if (! $link->isPush()) {
                $error = 'Pull mode: missing names cannot be added from here; add them in their CMS.';
            } else {
                // the connector takes the status code as key (no place), one row per name
                $names = collect($toAdd)->map(fn ($k) => ['name' => $std[$k], 'key' => explode('@', $k)[0]])->unique('name')->values()->all();
                try {
                    $res = (new Client($link))->send('POST', '/api/v1/statuses', [
                        'statuses' => $names, 'by' => array_filter(['name' => $by?->full_name, 'role' => $by ? Recorder::role($by) : null]),
                    ]);
                    foreach ($res['statuses'] ?? [] as $x) {
                        if (! isset($x['id'], $x['name']) || ($x['result'] ?? '') === 'exists_off') {
                            continue; // turned off in their CMS: not used
                        }
                        $got[static::norm((string) $x['name'])] = ['id' => (int) $x['id'], 'name' => (string) $x['name'], 'active' => true];
                        $added += ($x['result'] ?? '') === 'added' ? 1 : 0;
                    }
                } catch (ConnectorError $e) {
                    $error = match ((int) $e->getCode()) {
                        404 => 'Their connector is older than 2.6 and cannot add statuses: update it first.',
                        403 => 'Their connector may not add statuses yet: their IT runs the grant once (Status mapping › Add our standard statuses shows it).',
                        default => 'Could not add the missing names: '.$e->getMessage(),
                    };
                } catch (Throwable $e) {
                    $error = 'Could not add the missing names: '.$e->getMessage();
                }
                try {
                    Sender::refreshStatuses($link);
                    $link->refresh();
                } catch (Throwable) {
                    // the ids from the answer are enough
                }
            }
        }
        $theirs = static::theirs($link)->union($got);
        $keys = array_merge($plan['set'], $plan['add'], array_values(array_intersect($replace, array_column($plan['different'], 'key'))));
        $mapped = 0;
        $missing = 0;
        $hidden = $hiddenNow; // Part 159: with the islands of rows this consolidator does not send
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

# ---------------------------------------------------------------- tests/Feature/IslandStatusesPart159Test.php
mkdir -p 'tests/Feature'
cat > 'tests/Feature/IslandStatusesPart159Test.php.ds-new' <<'DISPATCH_FILE_END_2'
<?php

use App\Models\Logistichub;
use App\Support\Connectors\Codes;
use App\Support\Connectors\StandardMap;
use App\Support\Shipping\Islands;
use Database\Seeders\DemoSeeder;
use Illuminate\Foundation\Testing\RefreshDatabase;

uses(RefreshDatabase::class);

/** Part 159: a per box hub gives Visayas and Mindanao statuses (never "Per_Box"); hidden sea statuses stay hidden. */
it('lists Visayas and Mindanao for a per box hub, never Per_Box', function () {
    if (! Islands::ready()) {
        $this->markTestSkipped('no island column');
    }
    $this->seed(DemoSeeder::class);
    $hub = Logistichub::firstOrFail()->replicate();
    $hub->fill(['hub_name' => 'Per Box Partner', 'hub_code' => 'PBP', 'is_company' => true, 'island' => Islands::PER_BOX])->save();

    expect(Codes::islandPlaces())->toContain('Visayas')->toContain('Mindanao')->not->toContain('Per_Box')->not->toContain('Per Box');
    expect(StandardMap::ourNames())->toMatchArray([
        'ds.sailing@mindanao' => 'In transit by sea to Mindanao',
        'ds.arrived_port@mindanao' => 'Arrived at Mindanao port',
    ]);
});

it('keeps a hidden sea status hidden on every island', function () {
    $keys = StandardMap::withIslandSiblings(['ds.to_port@visayas', 'ds.unloaded']);
    expect($keys)->toContain('ds.to_port@visayas')->toContain('ds.unloaded');
    foreach (Codes::places('island') as $p) {
        expect($keys)->toContain(Codes::key('ds.to_port', $p));
    }
});

it('adds the new island row of a code you set for an island, and nothing else', function () {
    if (! Islands::ready()) {
        $this->markTestSkipped('no island column');
    }
    $this->seed(DemoSeeder::class);
    $hub = Logistichub::firstOrFail()->replicate();
    $hub->fill(['hub_name' => 'Per Box Partner', 'hub_code' => 'PBP', 'is_company' => true, 'island' => Islands::PER_BOX])->save();
    StandardMap::save(['ds.sailing@visayas' => 'In transit by sea to Visayas', 'ds.delivered' => 'Delivered']);

    $std = StandardMap::forUse();
    expect($std['ds.sailing@mindanao'] ?? null)->toBe('In transit by sea to Mindanao')
        ->and($std)->not->toHaveKey('ds.to_port@mindanao')->not->toHaveKey('ds.arrived_port')
        ->and(StandardMap::all())->not->toHaveKey('ds.sailing@mindanao');
});
DISPATCH_FILE_END_2

# ---------------------------------------------------------------- tests/Feature/ReturnUndoPart158Test.php
mkdir -p 'tests/Feature'
cat > 'tests/Feature/ReturnUndoPart158Test.php.ds-new' <<'DISPATCH_FILE_END_3'
<?php

use App\Models\Connectors\ConnectorEvent;
use App\Models\Connectors\ConnectorLink;
use App\Models\Consolidator;
use App\Models\Deliverylog;
use App\Models\Invoice;
use App\Models\Tripinvoice;
use App\Models\User;
use App\Support\Connectors\Hooks;
use App\Support\Connectors\Recorder;
use App\Support\Trips\CloseCheck;
use App\Support\Trips\Reopen;
use Database\Seeders\DemoSeeder;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Illuminate\Support\Facades\Artisan;

uses(RefreshDatabase::class);

/** Part 158: "Returned to warehouse" from a Release is undone when the box is on the trip again. */
beforeEach(function () {
    $this->seed(DemoSeeder::class);
    $this->admin = User::where('email', 'admin@example.com')->firstOrFail();
    $this->trip = Deliverylog::firstOrFail();
    $this->box = Tripinvoice::where('deliverylog_id', $this->trip->id)->firstOrFail();
    $this->inv = Invoice::findOrFail($this->box->invoice_id);
    $con = Consolidator::where('code', $this->inv->location_code)->firstOrFail();
    ConnectorLink::create(['consolidator_id' => $con->id, 'url' => 'https://conn.test', 'mode' => 'push',
        'token' => 'tok-123', 'secret' => 'sec-456', 'key_id' => 'key-1', 'state' => 'online', 'paired_at' => now()]);
    Recorder::forgetLinks();
    Hooks::returned($this->inv->id, 'warehouse', 'Cavite');
    $this->ret = ConnectorEvent::where('code', 'ds.return_to_warehouse')->sole();
});

it('cancels a return that was not sent yet when the box goes back on the trip', function () {
    expect($this->ret->state)->toBe('hold');
    CloseCheck::undoReturn($this->inv->id, $this->admin, 'put back');
    expect($this->ret->fresh()->state)->toBe('cancelled');
});

it('sends the status before when the return already reached their CMS', function () {
    $this->ret->forceFill(['state' => 'saved', 'sent_at' => now()])->save();
    CloseCheck::undoReturn($this->inv->id, $this->admin, 'put back');
    $fix = ConnectorEvent::where('corrects', $this->ret->uid)->sole();
    expect($this->ret->fresh()->undone_by)->toBe($fix->uid);
});

it('leaves the return when a later status went, and undoes it when the trip is opened again', function () {
    $this->ret->forceFill(['state' => 'saved', 'sent_at' => now()])->save();
    $later = $this->ret->replicate(['trip_no'])->fill(['uid' => 'later-1', 'code' => 'ds.unloaded', 'state' => 'saved']);
    $later->save();
    expect(Recorder::wrongReturn($this->inv->id))->toBeNull();
    $later->delete();

    $this->trip->forceFill(['is_active' => false])->save();
    $this->box->forceFill(['is_delivered' => false])->save();
    Reopen::run($this->trip->fresh(), 'by mistake', $this->admin);
    expect($this->ret->fresh()->undone_by)->not->toBeNull();
});

it('lists then fixes boxes returned but on a trip again', function () {
    $this->ret->forceFill(['state' => 'saved', 'sent_at' => now(), 'created_at' => now()->subHour()])->save();
    $this->trip->forceFill(['is_active' => true])->save();
    $this->box->forceFill(['is_loaded' => true, 'is_delivered' => false, 'updated_at' => now()])->save();

    Artisan::call('connectors:fix-returned', ['--dry' => true]);
    expect(Artisan::output())->toContain('on a trip again: 1')->toContain('box '.$this->inv->invoice)
        ->and($this->ret->fresh()->undone_by)->toBeNull();
    Artisan::call('connectors:fix-returned');
    expect(Artisan::output())->toContain('fixed: 1')->and($this->ret->fresh()->undone_by)->not->toBeNull();
});
DISPATCH_FILE_END_3

# all new files go in place together (no half old, half new code while people work)
mv -f 'app/Filament/Pages/ConsolidatorConnections.php.ds-new' 'app/Filament/Pages/ConsolidatorConnections.php'
mv -f 'app/Support/Connectors/StandardMap.php.ds-new' 'app/Support/Connectors/StandardMap.php'
mv -f 'tests/Feature/IslandStatusesPart159Test.php.ds-new' 'tests/Feature/IslandStatusesPart159Test.php'
mv -f 'tests/Feature/ReturnUndoPart158Test.php.ds-new' 'tests/Feature/ReturnUndoPart158Test.php'

# Part 160: on the server the caches are not cleared here; they are replaced at the end, so pages stay fast
if php artisan list --raw 2>/dev/null | grep -q "^test "; then echo "▶ Clearing caches"; php artisan optimize:clear; php artisan filament:optimize-clear >/dev/null 2>&1 || true; else echo "▶ Caches stay on until they are replaced at the end"; fi
php artisan queue:restart >/dev/null 2>&1 || true   # the worker picks up the new code

echo "▶ Running the tests"
if php artisan list --raw 2>/dev/null | grep -q "^test "; then php artisan test --filter="ReturnUndoPart158|IslandStatusesPart159|StandardMapPart101" || echo "Some tests failed — send the red text for help."; else echo "  (tests skipped: the test tools are not installed here)"; fi

# Part 119: on the server, cache settings, routes, views and Filament again (faster pages). Never on a computer with the test tools.
echo "▶ Caching for speed"
if php artisan list --raw 2>/dev/null | grep -q "^test "; then echo "  (skipped here: only on the server)"; elif [ "${NO_CACHE:-0}" = 1 ]; then echo "  (left off: see above)"; else
  # Part 156: 512 MB (the command line has 128 MB), one more try after 5 s, and the error shown when it still fails
  ds_cache() { php -d memory_limit=512M artisan optimize >/tmp/ds-cache.log 2>&1 && php -d memory_limit=512M artisan filament:optimize >>/tmp/ds-cache.log 2>&1 && php -d memory_limit=512M artisan route:list >/dev/null 2>>/tmp/ds-cache.log; }
  if ds_cache || { sleep 5; ds_cache; }; then echo "  ✓ settings, routes, views and Filament cached"
  else php artisan optimize:clear >/dev/null 2>&1 || true; php artisan filament:optimize-clear >/dev/null 2>&1 || true; echo "  ⚠ caching did not work, so it is left off (it turns on by itself within 5 minutes). Why:"; grep -iE "error|exception|exhausted|fail" /tmp/ds-cache.log | head -3 | cut -c1-200 || true; fi
fi

echo
echo "✓ Done. Backup: $BACKUP"
