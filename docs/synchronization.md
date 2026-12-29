# Synchronization

How Stash keeps the bookmark document in sync between this Mac and a remote backend (Dropbox, Baidu Pan,
iCloud). Source lives in `Stash/Synchronization/`; tests in `StashTests/SynchronizerTests.swift`.

## Model

**Local is the hub.** Every edit is written to the local copy first, and the app only ever reads the local
copy. A remote is a mirror that the [Synchronizer](#synchronizer) reconciles against.

Two files are synchronized, both in local and remote storage:

| File | Purpose |
|------|---------|
| `nustash_index.html` | The **document** — the bookmarks, as Netscape-format HTML. |
| `nustash_index.html.sidecar.json` | The **sidecar** — metadata describing which version the document is. |

Local files live in `~/Library/Application Support/Stash/`. Remote files live at the root of the
provider's app folder (`/` on Dropbox and Baidu Pan, `Documents/` in the iCloud container).

### Sidecar

```swift
struct Sidecar { format: Int; uid: UUID; timestamp: Date; prettyTimestamp: String?; device: String }
```

- `format` is the sidecar format of the build that stamped it, copied unchanged on push/pull. `1` is
  current (`timestamp` in seconds since 2001). A sidecar without the field (written up to 3.1.4) decodes as
  `0`, legacy; only legacy sidecars get the seconds-since-1970 date repair (`Date.repairingLegacyEncoding`).
  Readers ignore unknown keys, so older builds still read new sidecars.
- `uid` identifies a **version**. A new uid is stamped by every local edit (`Sidecar.stamp()`), and copied
  unchanged on push/pull. Two sides with the same uid hold the same document.
- `timestamp` is the wall-clock time of the edit on the editing device. It decides which side wins.
- `device` / `prettyTimestamp` are informational (history, debugging).

The sidecar is always written **after** the document, so a reader that sees a new sidecar can expect the
matching document to be in place.

## Components

```
                      ┌──────────────────────────────┐
  Housekeeper ──save──►         Synchronizer          ◄── setApproach (Settings)
       ▲      ◄─load──┤                                │
       │              │  Lane (serial queue)           │
   onChange           │  reconcile(provider, remote)   │
       │              │  History (sync_history.json)   │
       │              └───────┬───────────────┬────────┘
       │                      │               │
       │            LocalProvider         RemoteProvider (one active)
       └──onArrive── OnPremiseProvider     DropboxProvider ─┐
                                           BaiduPanProvider ┤ Polling
                                           AiCloudProvider  ┘ (file monitor)
```

| Type | File | Role |
|------|------|------|
| `Synchronizer` | `Synchronizer.swift` | Orchestrator. Owns the providers, decides push vs. pull, publishes status. |
| `Provider` | `Provider.swift` | Common read API: `sidecar()`, `document()`, `prepare()`, `pause()`. |
| `LocalProvider` | `Provider.swift` | Adds `write(html:)` (local edit, stamps a new sidecar) and `copy(document:sidecar:)` (apply a pull). `onArrive` fires after a pull so the UI reloads. |
| `RemoteProvider` | `Provider.swift` | Adds `send(document:sidecar:)` (push), `readiness`, `strayError`, and `onArrive: Sidecar?` (observed remote state). |
| `OnPremiseProvider` | `OnPremiseProvider.swift` | The only `LocalProvider`. Atomic file writes in Application Support. |
| `OAuthProvider` | `OAuthProvider.swift` | Base class for Dropbox and Baidu Pan: auth readiness, OAuth redirect and network observation, polling lifecycle, sidecar/document paths. Subclasses only implement auth and raw `download`/`upload`. |
| `Polling` | `Polling.swift` | Mixin for remotes without push notifications (Dropbox, Baidu Pan). |
| `Lane` | `Lane.swift` | Serial async queue so sync operations never interleave. |
| `History` | `SyncHistory.swift` | Per-device log of sync operations at `sync_history.json`, kept 10 days, shown in the Sync History window (#43). |
| `History.Diff` | `HistoryDiff.swift` | Line diff of a transfer's replaced and incoming document, stored with its history entry (#54). |
| `ProviderReadiness` | `Readiness.swift` | Per-provider "can I sync now" state (auth, reachability) plus its UI description. |
| `SyncError` | `SyncError.swift` | Errors. `fileNotFound` is special: callers treat it as "absent", not as failure. |

### Approach

`Synchronizer.Option` (`local`, `icloud`, `dropbox`, `baidupan`) is the user-selected backend. `local` means
no remote — edits stay on this Mac. Only one remote is active at a time; switching calls `pause()` on the
old provider and `prepare()` on the new one. All remote event streams are wired through `switchToLatest`,
so events from an inactive provider are ignored.

## Reconcile

All decisions about moving data live in one method, `Synchronizer.reconcile(provider:remote:)`. It
compares the local sidecar with the given remote sidecar and does at most one transfer.

Policy: **last writer wins by timestamp, uid checked first.**

| Local sidecar | Remote sidecar | Action |
|---------------|----------------|--------|
| absent | absent | nothing |
| present | absent | **push** |
| absent | present | **pull** |
| uid equal | uid equal | nothing (in sync) |
| newer timestamp | older | **push** |
| older or equal timestamp | newer or equal | **pull** (a tie with different uids pulls, so devices converge) |

Guards:

- **Push** skips (and logs a `trivial` entry, "local document is empty") if the local document is missing or empty.
- **Pull** skips (and logs a `trivial` entry, "remote document is empty") if the remote document is empty — an
  empty remote never wipes local data.
- **Pull** with a remote sidecar but no remote document raises `SyncError.fileNotFound` — that is an
  abnormal remote state and is surfaced to the user.

### History

Every entry in `History` is a `Record` with a free-form `context` string, an `outcome` and, if one applies, the
sidecar `Version` it concerns. `outcome` is one of:

- `success`
- `trivial(reason:)`: nothing to do. Covers no-op reconciles ("same sidecar", both sidecars absent) and the
  empty-document skips above.
- `failure(message:)`: the error's `localizedDescription`.

| Context | Logged when |
|---------|-------------|
| `push to <Provider>` / `pull from <Provider>` | A reconcile pushes or pulls, or `save(document:)` pushes directly to the active remote (success or empty-document skip). |
| `compare sidecars` | A reconcile finds nothing to do. |
| `send sidecar & document to <option>` | Failure context when `save(document:)` fails to push. |
| `local save sidecar & document` | `save(document:)` without a remote, or its local write fails. |
| any error context | Every non-nil value sent to `_error` is logged as a `failure` under its context: `reconcile`, provider `strayError`s (poll / monitor), the readiness sidecar fetch, rotation, retry. |

Readiness changes themselves are not logged. Consecutive failures or `trivial` entries with the same context and
outcome collapse into one row with a `counter`; for a `trivial` entry the sidecar version must match as well.
Successes never collapse, each transfer keeps its own diff. The Sync History window shows each row with an outcome
icon, its context, the error, no-op reason or diff size, occurrence span and version.

#### Diff (#54)

A successful `push to` / `pull from` entry carries a `diff`: a line diff (3 context lines, structured hunks, not
unified text) from the document the transfer **replaced** (`−`) to the one it **brought in** (`+`).

- **Pull**: local document before the copy → downloaded remote document.
- **Push**: remote document → local document. The push downloads the remote document right before sending, one
  extra download per push. If that read fails the push still goes ahead and the entry has no diff; a missing
  remote document diffs as empty, so a first push shows every line as added.
- Lines are compared without whitespace normalisation; only line endings are unified (`\r\n` and `\n` both end a
  line). The diff is computed on the `Lane` with the history write.
- A transfer of an identical document stores an empty diff, shown as "No changes"; nil means no diff is available.
- Above 20,000 lines in both documents together the diff is skipped (`tooLarge`). Stored line text is capped at
  256 KB, the rest is counted in `omitted`; `added` / `removed` are always the true totals.
- `diff` is nil for every other entry and for records logged before #54. It is pruned and cleared with its record.

The Extra Info column shows `+N −M` (or "No changes" / "Diff too large"), clicking it opens the diff in a popover.

`reconcile` takes the `provider` explicitly instead of reading the current approach, so if the user
switches backend mid-operation, the sidecar and the document always come from the same provider.

### Why there is no ping-pong

After a push or a pull, both sides hold the same sidecar (same uid), so the next reconcile is a no-op.
Transfers never stamp a new sidecar — only `LocalProvider.write(html:)` does.

## Triggers

Reconcile runs from three places. All go through the `Lane`.

### 1. Readiness

When the active remote's `readiness` becomes ready (login finished, network back, iCloud reachable), after
a 500 ms debounce, the Synchronizer fetches the remote sidecar itself and reconciles. This covers app
launch and switching backend.

### 2. Poll tick / remote change (`onArrive`)

- **Dropbox, Baidu Pan** (`Polling`): every `polinterval` (10 s) the provider downloads the remote sidecar
  and emits it on `onArrive` — **on every tick, even if unchanged**, and `nil` if the remote has no sidecar.
  Emitting every tick is what lets the Synchronizer *push* when local is newer, not only pull when remote
  is newer. Deciding is the Synchronizer's job; the poller does no deduplication.
- **iCloud**: a file monitor emits the sidecar when the iCloud copy changes.

These ticks are enqueued as **droppable**: if a tick is already waiting or running, new ticks are discarded
(the next one retries). This stops slow networks from building a backlog.

A tick that arrived before a push which has since finished is skipped and logged as a no-op, because its
remote sidecar is out of date: reconciling against it could pull the pre-push version back over the save.

### 3. Save

`save(document:)` writes locally, then pushes directly to the active remote. If the push
fails (offline, expired token), the local copy is newer than remote, and the next poll tick or readiness
event pushes it. Saves are **never dropped**.

## Polling loop

`Polling.startpol()` runs a `Task` until `pausepol()`:

```
loop:
  poll()              # sidecar() → onArrive; fileNotFound → onArrive(nil)
  on error: onPollError (→ strayError on the status line), failures += 1
  on success: failures = 0
  sleep polinterval × 2^min(failures, 5)     # 10 s … 320 s
```

- The sleep happens on every iteration, success or error, so errors never cause a hot loop.
- A missing remote sidecar is not an error — it is how a fresh remote gets its first push.
- Providers start polling once authenticated (`checkAuth` → `startpol`) and stop on `pause()`, logout, and
  `deinit`. `startpol` is idempotent.

## Serialization (`Lane`)

`save()` and every reconcile are read–compare–write sequences over two stores. Without ordering they would
race, for example: a pull reads the local sidecar, the user saves, then the pull's `copy` overwrites the
new edit. The `Lane` chains each operation onto the previous one's `Task`, so they run strictly in order,
one at a time.

```swift
lane.enqueue { … }                   // save, readiness reconcile: always runs
lane.enqueue(droppable: true) { … }  // poll tick: skipped if another droppable is pending
```

## Status and errors

`Synchronizer.status` publishes a `Status`: the approach, the active provider's readiness and the latest
error (`_error`). Consumers render it themselves: `SettingsViewModel.synchronizerDescription` builds the
full text with error detail and links, and the status menu shows one item with the approach, a short auth
summary (`Descriptor.summarize()`) and an error icon on failure, which opens settings. Errors come from `save`, `load`, `reconcile`, provider rotation, and the provider's
`strayError` (poll / monitor failures). The error is cleared when the user retries, when the approach changes,
or when a poll tick / remote change reconciles successfully (sync has recovered). A failing tick keeps it,
so persistent errors stay visible with the retry link; a network change alone does not clear it.

### Description links

Links in the description are `Synchronizer.Link` values (`stash-sync://signin|logout|retry`). The settings
view parses a clicked URL into a `Link` and hands it to `Synchronizer.perform(_:)` (logout asks for
confirmation first). `retry` goes to `retry()`; `signin` / `logout` go to the latest readiness's
`action(_:)`, where `AuthStatus` runs the closure its provider attached (`authenticate()` / `logout()`) only
if the link matches the current state, so a link rendered before a state change does nothing.

### Retry

When a remote approach has an error or a failed readiness, the settings description ends with a `retry` link, which
calls `Synchronizer.retry()`. Retry clears `_error` and runs `pause()` + `prepare()` on the
current remote provider. This re-checks readiness, restarts polling with its backoff reset, and once ready
triggers a reconcile through the readiness path. Because reconcile is state-based, this one action
recovers a failed push (including a `save` push), pull, compare, rotation, readiness check or poll. It does
not help with a failed local write in `save` (the next edit saves again) or with corrupt data in `load`.
If `pause`/`prepare` throws, the error is shown under the `retry <approach>` context.

## Known limitations

- **Concurrent edits lose data.** If two devices edit while out of sync, the later timestamp wins and the
  other edit is overwritten without a backup. This is a deliberate trade-off for simplicity.
- **Clock skew.** "Later" means each device's wall clock. A Mac with a fast clock wins conflicts it
  shouldn't.
- **Non-atomic remote pair.** The document and sidecar are uploaded separately. If the sidecar upload fails,
  other devices see no change; the next local-newer reconcile repairs it. If a reader downloads between
  the two uploads, it may see a new document with the old sidecar until the next tick.
- **One redundant push.** Stale ticks are only detected if they *arrive* before the push finishes. A poll
  whose read was still in flight during a `save()` push arrives afterwards with the pre-push sidecar, and
  usually just pushes the same version again once. If another device's clock is ahead, it can pull instead.
- **Legacy sidecar dates.** Builds from `0054700` up to `7defd44` wrote the local sidecar date as seconds
  since 1970, which decodes 31 years late. `Sidecar` and history decoding treat any date past 2048 as that
  encoding and repair it.
- **Poll cost.** Dropbox / Baidu Pan download the sidecar every 10 s while active. Each push also downloads the
  remote document once, for the history diff.

## Testing

`StashTests/SynchronizerFakes.swift` provides `FakeLocal`, `FakeRemote` (seedable storage, injectable
errors, a `Gate` to pause downloads), `FakePoller`, and `SyncHarness` which wires a `Synchronizer` to fakes
with a temporary `History` file. `FakeRemote.tick()` simulates a poll tick.

`StashTests/SynchronizerTests.swift` covers every reconcile row and guard, the readiness trigger, approach
switching, save and offline recovery, `Lane` ordering and dropping, the polling loop (backoff, pause,
restart), `History` (persistence, pruning, collapsing), what each sync path logs to history (including each transfer's diff),
and two-device convergence. `StashTests/HistoryDiffTests.swift` covers the diff itself.

Run: `xcodebuild test -project Stash.xcodeproj -scheme Stash -destination 'platform=macOS' -only-testing:StashTests`
