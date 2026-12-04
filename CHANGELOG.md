## 1.2.0

This release introduces **Codec V3** (unshifted binary format with IEEE 802.3
CRC-32 integrity verification and automatic V1/V2 migration) along with
durability, concurrency, lifecycle, and resource-cleanup fixes. Fully backward
compatible with existing public APIs and on-disk V1/V2 data.

### Codec V3 & Migration

- **New:** Added `KeepCodecV3` as the default codec (`KeepCodec.current`).
  Retains Flutter's `StandardMessageCodec` with zero new dependencies, removes
  `shiftBytes` bit-rotation copies, prefixes entries with a `0x4B` (`'K'`)
  magic byte, and appends a 4-byte IEEE 802.3 **CRC-32** checksum to detect
  truncated or corrupted payloads on read.
- **New:** Internal `main.keep` files now use an unshifted `KEEP` v3 container
  header, eliminating redundant double bit-rotation passes on batch saves and
  loads.
- **Seamless Migration:** Existing V1 and V2 `main.keep` containers and
  external files are automatically detected and read via `KeepCodec.of`, and
  transparently upgraded to V3 on subsequent writes.
- **Bug Fix:** `KeepCodecOf.encode()` now encodes using the detected `codec`
  instance instead of unconditionally delegating to `KeepCodec.current`.

### Durability & Concurrency

- **Bug Fix:** `KeepWriteQueue` now tracks superseded completers per pending
  batch rather than in a shared per-key list. Previously, when an active
  operation finished while a later batch had superseded operations queued, the
  later batch's callers could resolve prematurely before their successor
  reached disk.
- **Bug Fix:** `KeepWriteQueue` now registers operations into active tracking
  synchronously when a debounce timer fires, eliminating a race window where
  `awaitSettled` or `flush` could return before a queued operation ran.
- **Bug Fix:** `KeepInternalStorage.init()` no longer deletes `main.keep` on
  filesystem/IO errors (errors are surfaced via `onError` and rethrown). On
  decode corruption, the file is quarantined to `main.keep.corrupt` instead of
  being permanently deleted so the app still boots cleanly without wiping raw
  data.

### Storage Lifecycle & Reactivity

- **Bug Fix:** All static key factories (`Keep.kInt`, `Keep.kString`, etc.) now
  accept `bool? useExternal` instead of defaulting to `false`, so passing a
  per-key custom `storage` automatically enables external storage as
  documented.
- **Bug Fix:** `Keep.init()`, `clear()`, `clearRemovable()`, `flush()`, and
  `dispose()` now also manage per-key custom `KeepStorage` instances.
- **Bug Fix:** `SubKeyManager.toList()` no longer emits spurious
  `SubKeyEvent.added` events or calls `notifyListeners()` when materializing
  disk-backed sub-keys.
- **Bug Fix:** `Keep.dispose()` now disposes all created `SubKeyManager`
  controllers/notifiers and is safe to call more than once (idempotent).
- **Bug Fix:** `Keep.kBoolSecure` now returns `null` for unexpected/invalid
  decrypted values instead of silently coercing them to `false`.
- **Improvement:** Accessing an unbound `KeepKey` (e.g. a `late` field) now
  throws a descriptive `StateError` instead of a raw `LateInitializationError`.

## 1.1.0

This release fixes UTF-8 encryption issues, pre-init cache poisoning, sub-key
reactivity edge cases, and includes several performance optimizations.

### Encryption & Encoding

- **Bug Fix:** `SimpleKeepEncrypter` now encodes and decodes strings as UTF-8
  bytes before XOR and Base64 operations. Previously, operating on 16-bit
  UTF-16 code units truncated the upper byte of non-ASCII characters (e.g.
  Turkish characters, emojis), causing data corruption or `FormatException`
  during JSON decoding.
- **Improvement:** `Keep.kBytes` now stores raw `Uint8List` directly in Codec V2
  (`StandardMessageCodec`) instead of Base64-encoding by default, preserving
  the `KeepType.tBytes` header type and eliminating the 33% Base64 size
  overhead while remaining backward-compatible with existing Base64 strings.

### Reactivity & Caching

- **Bug Fix:** `KeepKeyPlain.readSync()` and `KeepKeySecure.readSync()` no
  longer write `null` into `Keep.valueCache` when called before `Keep.init()`
  completes (such as during `KeepBuilder`'s initial synchronous read).
  Previously, this poisoned the cache with `null` and caused subsequent
  `await read()` calls to ignore persisted data on disk.
- **Bug Fix:** `SubKeyManager.clear()` now invalidates all matching sub-key
  entries in `Keep.valueCache` and notifies active sub-key listeners.
- **Bug Fix:** `Keep.clear()` and `Keep.clearRemovable()` now also notify
  instantiated sub-keys and clear their in-memory sub-key registries so
  `KeepBuilder` widgets listening to sub-keys update immediately.
- **Bug Fix:** `KeepBuilder.didUpdateWidget` now compares `storeName` in
  addition to object identity, preventing unnecessary stream re-subscriptions
  on parent rebuilds when inline sub-keys (`parent('sub')`) are passed.

### Storage & Performance

- **Bug Fix:** `KeepKey.exists` now properly awaits storage futures inside its
  `try` block so asynchronous errors are caught and routed through
  `Keep.onError`.
- **Bug Fix:** `DefaultKeepExternalStorage.exists` now awaits
  `_writer.awaitSettled` before checking in-memory headers, preventing stale
  results while a write or removal is in flight.
- **Performance:** `KeepKeySecure` now only offloads `jsonEncode` / `jsonDecode`
  to a background isolate (`compute`) for large payloads (> 10 KB), avoiding
  isolate spawn overhead on small values.

## 1.0.1

This release fixes a reactivity/data-integrity bug affecting **dynamic sub-keys**
(keys created via the `call()` operator, e.g. `parent('alice')`). No public API
changes; existing code keeps working as-is.

### Reactivity & Caching

- **Bug Fix:** Sub-key instances now share a single value cache keyed by
  `storeName` instead of caching the value on each `KeepKey` object
  individually. Previously, since `call()` returns a brand new instance on
  every invocation (sub-keys are not memoized), two instances pointing at the
  same underlying entry could disagree: writing through one instance (or a
  `KeepBuilder`'s internal reload) would not be observed by another instance
  already holding a cached value, causing `read()`/`readSync()` to return
  stale data and reactive widgets to miss updates.
- **Bug Fix:** `Keep.clear()` and `Keep.clearRemovable()` now invalidate the
  entire shared value cache, not just the top-level keys tracked in the
  registry. Previously, a `KeepKey` sub-key instance held by the caller (e.g.
  a cached auth-token sub-key) could keep returning its pre-clear value from
  `read()`/`readSync()` even after the underlying data was deleted from disk,
  because sub-keys are never registered in `Keep`'s top-level key registry.

### Testing

- Fixed `test/removable_visual_test.dart`: the `extNonRemovable` key was
  mistakenly declared with `removable: true`, so the test never actually
  exercised the "non-removable keys survive `clearRemovable()`" case. It now
  uses `removable: false` and asserts the expected outcome instead of only
  printing it.

## 1.0.0

This is a major release focused on **data durability**, **reactivity correctness**,
and **concurrency safety**. Several long-standing bugs that could cause silent
data loss or stale UI have been fixed. Most changes are transparent to existing
code, but a few have behavioral implications — see _Migration Notes_ at the end.

### Durability (BREAKING)

- **Bug Fix:** `await keepKey.write(value)` for internal storage now blocks until
  the value is durably persisted to disk. Previously `saveMemory()` was
  fire-and-forget (`unawaited`), so a process crash immediately after
  `await write()` could lose the written value despite the apparent success.
- **Bug Fix:** `Keep.dispose()` now flushes all pending writes to disk before
  tearing down the writer queues. Previously pending debounced writes were
  cancelled and their data lost forever.
- **Bug Fix:** When a debounced pending operation is superseded by a newer one
  (`KeepWriteQueue.run`), the original caller's future is now resolved with the
  **successor's** outcome instead of being silently completed with `null`. This
  guarantees that `await write(...)` returning means data is persistent for
  every caller in a debounce chain, not just the most recent one.
- **New API:** `Keep.flush()` drains all pending writes to disk across both
  internal and external storage. Useful after fire-and-forget
  `unawaited(write(...))` patterns or before snapshotting the storage directory.
- **New API:** `KeepStorage.flush()` interface method (default no-op) lets
  storage adapters expose their flush semantics.
- **New API:** `KeepWriteQueue.flush()` waits for all in-flight and pending
  operations to settle without cancelling them; `awaitSettled(id)` waits for a
  specific id.

### Reactivity (BREAKING)

- **Bug Fix:** `KeepKey.remove()` now invalidates the in-memory value cache and
  emits a change event on `onChangeController`. Previously a removed key kept
  returning its stale cached value from `readSync()`/`read()`, and listeners
  (`KeepBuilder`, `key.stream`) never observed the removal.
- **Bug Fix:** `Keep.clear()` and `Keep.clearRemovable()` now invalidate the
  per-key caches of all (or removable) registered keys before notifying
  listeners.
- **Bug Fix:** `KeepBuilder` is now a `StatefulWidget` that holds the latest
  value in widget state. Previously the `StreamBuilder` + `FutureBuilder`
  combination issued a fresh `read()` future on every parent rebuild, causing
  flicker and transient `null` frames.

### Storage Engine

- **Bug Fix:** Concurrent external reads on the same key no longer return
  phantom `null` due to the writer queue's debounce. Reads now bypass the queue
  and use `awaitSettled` to observe in-flight writes without participating in
  cancellation.
- **Bug Fix:** External storage `read()` / `readSync()` no longer delete the
  underlying file when decoding returns `null`, completing the 0.7.0 fix that
  already removed this automatic deletion in error paths.
- **Bug Fix:** `KeepInternalStorage.read()` now awaits `Keep.ensureInitialized`
  so callers that bypass the `KeepKey` wrapper still observe a fully loaded
  memory map.

### Robustness

- **Bug Fix:** `Keep.init()` now wraps initialization in a `try/catch` and
  completes its internal completer with an error on failure. Previously a
  failed init left the completer permanently pending, causing every subsequent
  `ensureInitialized` await to hang forever.
- **Bug Fix:** `KeepKey.update()` now serializes concurrent atomic updates
  targeting the same key via a per-key mutex (`Keep.runSerialized`), preventing
  classic lost-update races where two callers read the same value and
  overwrite each other.
- **Bug Fix:** `SubKeyManager.toList()` no longer silently swallows header read
  errors; failures are now surfaced via `Keep.onError`.
- **Bug Fix:** All `onChangeController.add(...)` call sites guard against a
  closed controller, preventing crashes when a fire-and-forget write resolves
  after `Keep.dispose()`.

### Security

- **Improvement:** `SimpleKeepEncrypter` now asserts that `secureKey` is at
  least 8 characters long.
- **Improvement:** `Keep.init()` emits a debug-mode warning when the default
  fallback `SimpleKeepEncrypter` is used together with any `KeepKeySecure`,
  since the default key is a public constant that offers only basic
  obfuscation.

### Codec

- **Bug Fix:** `shiftBytes` and `unShiftBytes` no longer mutate their input
  buffer; they return a freshly allocated `Uint8List`. The defensive
  `Uint8List.fromList` copy inside `KeepCodecOf` has been removed since the
  mixin is now safe.

### Migration Notes

- `await keepKey.write(value)` for internal storage is now stricter about
  durability and therefore slower for sequential awaited writes (roughly
  matching external storage throughput). For high-frequency writes that
  previously relied on fire-and-forget semantics, switch to
  `unawaited(write(...))` followed by a single `await keep.flush()` at the
  appropriate flush point — supersede chaining still coalesces these into a
  single disk write while preserving durability for every awaiter.
- Custom `KeepStorage` implementations may override `flush()` to expose their
  own queue draining; the default implementation is a no-op.
- Code that depended on `shiftBytes` / `unShiftBytes` mutating in place must
  now use the returned `Uint8List`.

## 0.7.0
- **Performance:** Implemented `null` value caching in `KeepKeyPlain` and `KeepKeySecure` to prevent unnecessary repeated disk I/O when reading non-existent keys.
- **Performance:** Updated `write` methods to immediately cache the newly written value, avoiding an extra disk read on the subsequent `read` call.
- **Bug Fix:** Removed `unawaited(remove())` from the catch blocks in `read` and `readSync` methods for both `KeepKeyPlain` and `KeepKeySecure`. This prevents disastrous automatic deletion of user data when a simple parsing or schema error occurs.

## 0.6.0
- **Binary Codec (V2):** Switched from JSON-based encoding to `StandardMessageCodec` for significant performance gains and smaller storage footprint.
- **Improved Performance:** Optimized binary serialization for complex and nested data structures.
- **Auto-Migration:** Automatic seamless migration from V1 (JSON) to V2 (Binary) format on first write.
- **Better Field Support:** Updated codec interface to use `Object?` for improved type precision.
- **Stability:** Enhanced internal batch encoding logic for better memory efficiency.

## 0.5.3
- Fixed race condition in atomic writes.
- Fixed race condition in initialization.

## 0.5.2
- Refactored file write operations with a robust `atomicWrite` utility.
- Added explicit directory checks and temporary file validation to prevent `PathNotFoundException` during atomic swaps.
- Improved error handling by ensuring temporary files are cleaned up on failure.
- Specialized for better stability on emulators and slow file systems.

## [0.5.1]
### Added
- **Uint8List Support:** New `kBytes` and `kBytesSecure` factories for efficient byte array storage.
- **Custom Serialization for Secure Keys:** Secure factories now support optional `fromStorage` and `toStorage` mappers.

### Changed
- **Performance:** General optimizations for better memory efficiency and speed.
- **Code Clarity:** Improved internal factory logic for better readability.

## [0.5.0]
### Added
- **Multi-Instance Support:** Multiple `Keep` instances can now run concurrently with independent registries and storage locations.
  - `Keep` constructor now requires a unique `id` for stable identity and folder naming.
  - Automatic folder hashing ensures storage isolation based on instance ID.
- **Refined Static Key Factories:** Renamed factories for brevity and consistency:
  - `Keep.kInt`, `Keep.kIntSecure`
  - `Keep.kString`, `Keep.kStringSecure`
  - `Keep.kBool`, `Keep.kBoolSecure`
  - `Keep.kDouble`, `Keep.kDoubleSecure`
  - `Keep.kList`, `Keep.kListSecure`
  - `Keep.kMap`, `Keep.kMapSecure`
  - `Keep.custom`, `Keep.customSecure`

### Changed
- **Breaking:** `Keep` constructor requires positional `id: String`.
- **Breaking:** `Keep.init()` no longer accepts `folderName` as it is now derived from `id`.
- `Keep` instances now perform automatic key binding during construction for multi-instance support.

## [0.4.0]
### Added
- **Version-Based Migration System:** Introduced `KeepCodec` architecture for seamless storage format upgrades
  - `KeepCodec.of(bytes)` automatically selects correct codec based on version byte
  - `KeepCodecV1` implements current JSON-based format with optimized header structure
  - Future-proof: Add new codecs without breaking existing data
- New binary format with version-first layout: `[Version][Flags][Type][Lengths...][Data]`
- `KeepCodecOf` wrapper for automatic codec selection and decoding
- `KeepHeader` class for metadata extraction without full payload parsing

### Changed
- **Breaking:** Binary format updated - version byte moved to first position for instant detection
- Batch encoding/decoding moved from codec interface to internal storage implementation
- Simplified codec interface to single-entry operations only

### Performance
- Header parsing now O(1) instead of O(n) due to fixed-position metadata
- Codec selection happens once at read time, not per-operation

## [0.3.0+1]
### Added
- Added `KeepStorage.readHeader()` to allow reading metadata without loading full content.
- `KeepCodec.parseHeader()` now returns `version` and `KeepType` enum.

### Changed
- Refactored `SubKeyManager` to be storage-agnostic by using `readHeader()` instead of direct file system access.

## [0.3.0]
### Changed
- **Breaking:** `SubKeyManager.toList()` now works without requiring a meta-file.
- **Breaking:** Storage format updated. Old data will be treated as non-existent and ignored.

### Added
- `SubKeyManager.toList()` now finds sub-keys even if they haven't been written yet in the current session.
- `clearRemovable()` can now remove all removable sub-keys, even those not accessed in the current session.

### Fixed
- Improved reliability of sub-key discovery across app restarts.

## [0.2.16]
### Fixed
- Fixed a deadlock in `KeepKey.remove` when notifying the parent `SubKeyManager`.
- Fixed potential race condition in `SubKeyManager.clear()` by canceling active debounce timers.

### Changed
- Internalized sub-key registration methods (`_register`, `_unregister`) to simplify the public API.

## [0.2.15]
### Fixed
- `SubKeyManager.clear()` now properly removes sub-key contents before clearing the registry.

### Changed
- Renamed internal debounce timer variables for consistency (`_debounceTimer`).

## [0.2.14]
### Changed
- `SubKeyManager.exists` is now async and ensures initialization before checking.

## [0.2.13]
### Added
- Added `SubKeyEvent` enum (`added`, `removed`, `cleared`) for tracking sub-key changes.
- Added `stream` getter to `SubKeyManager` for reactive sub-key monitoring.
- `SubKeyManager` now extends `ChangeNotifier` for Flutter widget integration.
- Added `dispose()` method to `SubKeyManager` for proper resource cleanup.

## [0.2.12]
### Changed
- Renamed `SubKeyManager.keys` getter to `toList()` method for better API clarity.

## [0.2.11]
### Changed
- Added documentation to `SubKeyManager.keys` getter.

## [0.2.10]
### Fixed
- Fixed race condition in `SubKeyManager._ensureInitialized()` that could cause concurrent calls to run multiple `_performLoad()` operations.
- Added `_ensureInitialized()` call to `SubKeyManager.remove()` to prevent data loss.
- Errors in `_performLoad()` now properly complete the completer with error, preventing infinite waits.

## [0.2.9]
### Fixed
- `KeepType.fromByte` now returns `tNull` instead of `null` for unknown bytes, preventing encoding crashes.

### Changed
- `KeepKey` no longer extends `Stream`. Use `stream` getter instead.
- Added `exists` getter to `SubKeyManager`.

## [0.2.8]
### Fixed
- Added try-catch blocks to `KeepCodec.encodeAll`, `decodeAll`, and `encodePayload` methods.

## [0.2.7]
### Fixed
- Internal storage now deletes corrupted files on decode failure instead of deadlocking.

## [0.2.6]
### Fixed
- Added missing try-catch blocks to `SubKeyManager` I/O operations.
- Disabled `avoid_catches_without_on_clauses` lint rule for broader exception handling.

## [0.2.5]
### Added
- Added memory cache for `KeepKeyPlain` and `KeepKeySecure` read operations.
- Added `clear()` and `remove()` methods to `SubKeyManager`.

### Changed
- Renamed `KeepValueType` to `KeepType`.
- Replaced `tUnknown` with `tNull` and added `tBytes` for `Uint8List` support.

### Performance
- Read operations now return cached values, significantly improving throughput.
- See `test/stress_test.dart` for benchmarks.

## [0.2.4]
### Changed
- Added `@mustCallSuper` annotation to `Keep.init()` method.

## [0.2.3]
### Added
- Added `KeepValueType` enum for type-safe binary encoding.
- Type byte now stored in binary format header.
- Added `KeepValueType.parse<T>()` for default type conversions.

## [0.2.2]
### Changed
- Optimized sub-key registration and disk synchronization (synchronous registration, smart background sync).

### Fixed
- Resolved issues with sub-key hierarchy and traversal logic.

## [0.2.1]
### Changed
- Improved global exception handling and error propagation stability.
- `read` methods now return `null` instead of throwing on corruption, ensuring graceful degradation.
- `write` methods now consistently fail-fast on errors.

### Fixed
- Fixed duplicate `onError` callbacks.

## [0.2.0]
### Added
- Introduced binary format versioning and migration infrastructure (V1).
- Improved storage key hashing and internal data obfuscation.

### Changed
- **Breaking:** `KeepKeySecure` now stores raw encrypted values directly for better efficiency.
- Standardized code structure and return patterns.

### Fixed
- Fixed crash when handling empty external storage files.
- Added legacy format support during migration.

## [0.1.2]
### Added
- Added `Keep.custom` for plain custom storage keys.

### Changed
- Renamed `custom` to `customSecure` for consistency.

## [0.1.1]
### Added
- Exported `KeepBuilder` and `KeepException`.

### Changed
- Renamed `useExternalStorage` to `useExternal`.

## [0.1.0]
### Added
- Added `fromStorage`/`toStorage` converters to `KeepKeyPlain`.
- Enhanced type safety for `Keep.list` and `Keep.map` factories.

## [0.0.4]
### Added
- Providing a custom `storage` adapter now automatically enables `useExternal`.

## [0.0.3]
### Added
- Support for per-key custom `KeepStorage` adapters.

## [0.0.2]
### Added
- Added static key factories (`Keep.integer`, `Keep.stringSecure`, etc.).
- Added `decimal` and `decimalSecure` factories.

### Changed
- `Keep.keys` now uses internal registry for faster access.
- `clearRemovable()` automatically notifies listeners.

### Fixed
- Improved `num` to `double` conversion.
- Fixed boolean parsing support.

## [0.0.1+1]
- Internal build stabilization.

## [0.0.1]
- Initial release