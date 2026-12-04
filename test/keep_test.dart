import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:keep/keep.dart';
import 'package:keep/src/codec/codec.dart';
import 'package:keep/src/utils/utils.dart';

class TestKeep extends Keep {
  TestKeep()
    : super(
        'TestKeep',

        encrypter: SimpleKeepEncrypter(
          secureKey: 'secure_test_key_32_chars_long!!',
        ),
      );

  final KeepKeyPlain<int> counter = Keep.kInt('counter');
  final KeepKeyPlain<String> username = Keep.kString('username');
  final KeepKeySecure<String> secureToken = Keep.kStringSecure('token');

  final KeepKeyPlain<String> extData = Keep.kString(
    'ext_data',
    useExternal: true,
  );

  final KeepKeySecure<String> extSecure = Keep.kStringSecure(
    'ext_secure',
    useExternal: true,
  );

  final KeepKeyPlain<String> extRemovable1 = Keep.kString(
    'ext_removable_1',
    useExternal: true,
    removable: true,
  );

  final KeepKeyPlain<String> extRemovable2 = Keep.kString(
    'ext_removable_2',
    useExternal: true,
    removable: true,
  );

  final KeepKeyPlain<String> extNonRemovable = Keep.kString(
    'ext_non_removable',
    useExternal: true,
  );

  final KeepKeySecure<bool> secureFlag = Keep.kBoolSecure('secure_flag');
}

class _MemoryTestStorage extends KeepStorage {
  final Map<String, Object?> data = {};
  int initCount = 0;
  int clearCount = 0;
  int clearRemovableCount = 0;
  int flushCount = 0;
  int disposeCount = 0;

  @override
  Future<void> init(Keep keep) async {
    initCount++;
  }

  @override
  V? readSync<V>(KeepKey<dynamic> key) => data[key.storeName] as V?;

  @override
  FutureOr<V?> read<V>(KeepKey<dynamic> key) => data[key.storeName] as V?;

  @override
  FutureOr<void> write(KeepKey<dynamic> key, Object? value) {
    data[key.storeName] = value;
  }

  @override
  FutureOr<void> remove(KeepKey<dynamic> key) {
    data.remove(key.storeName);
  }

  @override
  FutureOr<bool> exists(KeepKey<dynamic> key) =>
      data.containsKey(key.storeName);

  @override
  bool existsSync(KeepKey<dynamic> key) => data.containsKey(key.storeName);

  @override
  Future<List<String>> getKeys() async => data.keys.toList();

  @override
  Future<void> removeKey(String storeName) async {
    data.remove(storeName);
  }

  @override
  Future<void> clearRemovable() async {
    clearRemovableCount++;
  }

  @override
  Future<KeepKeyHeader?> header(String storeName) async => null;

  @override
  FutureOr<void> clear() {
    clearCount++;
    data.clear();
  }

  @override
  Future<void> flush() async {
    flushCount++;
  }

  @override
  Future<void> dispose() async {
    disposeCount++;
  }
}

class _CustomStorageKeep extends Keep {
  _CustomStorageKeep(this.customStorage)
    : customKey = Keep.kString('custom_key', storage: customStorage),
      super('CustomStorageKeep');

  final _MemoryTestStorage customStorage;
  final KeepKeyPlain<String> customKey;
}

void main() {
  late TestKeep storage;
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('keep_test');
    storage = TestKeep();
    await storage.init(path: tempDir.path);
  });

  tearDown(() async {
    await storage.dispose();
    if (tempDir.existsSync()) {
      await tempDir.delete(recursive: true);
    }
  });

  group('Keep Internal Storage', () {
    test('Write and Read (Async)', () async {
      await storage.counter.write(42);
      expect(await storage.counter.read(), 42);

      await storage.username.write('test_user');
      expect(await storage.username.read(), 'test_user');
    });

    test('Write and Read (Sync)', () async {
      await storage.counter.write(100);
      expect(storage.counter.readSync(), 100);
    });

    test('Read undefined returns null', () async {
      expect(await storage.counter.read(), null);
      expect(storage.counter.readSync(), null);
    });

    test('ReadSafe returns default', () async {
      expect(await storage.counter.readSafe(99), 99);
      expect(storage.counter.readSafeSync(99), 99);
    });

    test('Update modifies value', () async {
      await storage.counter.write(10);
      await storage.counter.update((val) => (val ?? 0) + 5);
      expect(storage.counter.readSync(), 15);
    });
  });

  group('Keep Secure Storage', () {
    test('Write and Read (Async)', () async {
      await storage.secureToken.write('secret_value');
      expect(await storage.secureToken.read(), 'secret_value');
    });

    test('Write and Read (Sync)', () async {
      await storage.secureToken.write('secret_sync');
      expect(storage.secureToken.readSync(), 'secret_sync');
    });

    test('Data is actually encrypted on disk', () async {
      await storage.secureToken.write('my_ultra_secret_token');
      await storage.flush();

      final file = File('${storage.root.path}/main.keep');
      expect(file.existsSync(), isTrue);
      final raw = String.fromCharCodes(file.readAsBytesSync());
      expect(raw, isNot(contains('my_ultra_secret_token')));
    });
  });

  group('Keep External Storage', () {
    test('Write and Read (Async)', () async {
      await storage.extData.write('hello_file');
      expect(await storage.extData.read(), 'hello_file');

      // Verify the file exists on disk (it is now stored with a hashed name)
      final file = File(
        '${storage.root.path}/external/${storage.extData.storeName}',
      );
      expect(file.existsSync(), true);
    });

    test('Write and Read (Sync)', () async {
      await storage.extData.write('hello_sync');
      expect(storage.extData.readSync(), 'hello_sync');
    });

    test('Secure External Write and Read', () async {
      await storage.extSecure.write('super_secret_file');
      expect(await storage.extSecure.read(), 'super_secret_file');
      expect(storage.extSecure.readSync(), 'super_secret_file');

      // File content must be encrypted on disk.
      final file = File(
        '${storage.root.path}/external/${storage.extSecure.storeName}',
      ); // Hashed name
      final bytes = file.readAsBytesSync();
      // Content should not be plain text (both encrypted and byte-shifted)
      final plainString = String.fromCharCodes(bytes);
      expect(plainString, isNot(contains('super_secret_file')));
    });
  });

  group('Reactivity', () {
    test('Stream emits events on write', () async {
      var eventCount = 0;
      final sub = storage.counter.stream.listen((key) {
        eventCount++;
        expect(key.name, storage.counter.name);
      });

      await storage.counter.write(1);
      await storage.counter.write(2);
      await storage.counter.write(3);

      await Future<void>.delayed(const Duration(milliseconds: 50));
      await sub.cancel();

      expect(eventCount, 3);
    });
  });

  group('Clear Operations', () {
    test('Clear removes all data', () async {
      await storage.counter.write(1);
      await storage.extData.write('file');

      await storage.clear();

      expect(storage.counter.readSync(), null);
      expect(storage.extData.readSync(), null);
    });

    test('ClearRemovable external storage', () async {
      // Write values
      await storage.extRemovable1.write('value1');
      await storage.extRemovable2.write('value2');
      await storage.extNonRemovable.write('value3');

      // Verify all exist
      expect(await storage.extRemovable1.exists, true);
      expect(await storage.extRemovable2.exists, true);
      expect(await storage.extNonRemovable.exists, true);

      // Clear removable
      await storage.clearRemovable();

      // Removable keys should be gone
      expect(await storage.extRemovable1.exists, false);
      expect(await storage.extRemovable2.exists, false);

      // Non-removable should remain
      expect(await storage.extNonRemovable.exists, true);
      expect(await storage.extNonRemovable.read(), 'value3');
    });
  });

  group('Bug fixes', () {
    test('Bug #1: remove() invalidates cache and emits change event', () async {
      await storage.counter.write(42);
      expect(storage.counter.readSync(), 42);

      final events = <int?>[];
      final sub = storage.counter.stream.listen((k) async {
        events.add(await k.read());
      });

      await storage.counter.remove();

      // Cache must be cleared synchronously so the next sync read sees null.
      expect(storage.counter.readSync(), isNull);
      expect(await storage.counter.read(), isNull);

      // Allow the broadcast event to be delivered.
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await sub.cancel();

      expect(events, isNotEmpty, reason: 'remove() must emit a change event');
      expect(events.last, isNull);
    });

    test('Bug #1: clear() invalidates per-key caches', () async {
      await storage.counter.write(7);
      await storage.extData.write('x');
      expect(storage.counter.readSync(), 7);
      expect(storage.extData.readSync(), 'x');

      await storage.clear();

      expect(storage.counter.readSync(), isNull);
      expect(await storage.counter.read(), isNull);
      expect(storage.extData.readSync(), isNull);
    });

    test('Bug #2: concurrent external reads all return the value', () async {
      await storage.extData.write('hello');

      final results = await Future.wait(
        List.generate(8, (_) => storage.extData.read()),
      );

      expect(
        results,
        everyElement('hello'),
        reason:
            'Parallel reads must not be debounced/cancelled into null by the '
            'writer queue.',
      );
    });

    test('Bug #2: read after write sees the latest value', () async {
      // Issue many rapid writes then read; the read must observe the final
      // committed value, not a debounce-cancelled null.
      for (var i = 0; i < 10; i++) {
        unawaited(storage.extData.write('v$i'));
      }
      // Force a settling read; awaitSettled inside read() waits for the queue.
      final value = await storage.extData.read();
      expect(value, isNotNull);
      expect(value, startsWith('v'));
    });

    test('Bug #6: concurrent update() calls do not lose increments', () async {
      await storage.counter.write(0);

      const concurrency = 25;
      await Future.wait(
        List.generate(
          concurrency,
          (_) => storage.counter.update((v) => (v ?? 0) + 1),
        ),
      );

      expect(
        await storage.counter.read(),
        concurrency,
        reason:
            'Atomic update() must serialize concurrent callers; otherwise '
            'lost-update races would yield a value < $concurrency.',
      );
    });

    test(
      'Bug #15/#27: await write() is durable after dispose+reopen',
      () async {
        // Write to internal storage and dispose immediately. After a fresh
        // Keep instance reopens the same directory, the value must survive.
        await storage.counter.write(12345);
        await storage.username.write('persisted');
        await storage.dispose();

        final reopened = TestKeep();
        await reopened.init(path: tempDir.path);

        expect(
          await reopened.counter.read(),
          12345,
          reason:
              'await write() must guarantee disk durability before returning, '
              'so the value survives dispose() and a fresh init().',
        );
        expect(await reopened.username.read(), 'persisted');

        await reopened.dispose();
      },
    );

    test(
      'Bug #28: supersede chain — every awaiter sees a durable post-state',
      () async {
        // Many rapid writes against the same internal key are debounced into
        // ideally a single disk flush, but the await of EVERY caller must
        // resolve only after that flush has happened. Following each individual
        // await with a fresh Keep instance verifies durability.
        final futures = <Future<void>>[];
        for (var i = 0; i < 20; i++) {
          futures.add(storage.counter.write(i));
        }
        await Future.wait(futures);

        // The in-memory state should match the LAST write (final loser).
        expect(await storage.counter.read(), 19);

        // Crucially, that value must be on disk — verify by reopening.
        await storage.dispose();

        final reopened = TestKeep();
        await reopened.init(path: tempDir.path);
        expect(
          await reopened.counter.read(),
          19,
          reason:
              'All callers awaiting a debounced write must observe the final '
              'durable state once their await resolves.',
        );
        await reopened.dispose();
      },
    );

    test('Keep.flush(): explicit drain of unawaited writes', () async {
      // Issue several fire-and-forget writes, then ensure flush() makes them
      // durable before we dispose.
      unawaited(storage.counter.write(7));
      unawaited(storage.extData.write('flushed'));
      unawaited(storage.username.write('alice'));

      await storage.flush();
      await storage.dispose();

      final reopened = TestKeep();
      await reopened.init(path: tempDir.path);
      expect(await reopened.counter.read(), 7);
      expect(await reopened.extData.read(), 'flushed');
      expect(await reopened.username.read(), 'alice');
      await reopened.dispose();
    });

    test(
      'Bug #5: init() failure surfaces via Future error (no hang)',
      () async {
        final broken = TestKeep();
        // Path under a read-only root that cannot be created.
        const badPath = '/dev/null/keep_broken_dir';

        var caught = false;
        try {
          // Run with a timeout so a hang would visibly fail this test.
          await broken.init(path: badPath).timeout(const Duration(seconds: 3));
        } catch (_) {
          caught = true;
        }
        expect(
          caught,
          isTrue,
          reason: 'A broken init must throw, not hang forever.',
        );

        // Subsequent awaits of ensureInitialized must also fail-fast.
        var rethrown = false;
        try {
          await broken.init(path: badPath).timeout(const Duration(seconds: 3));
        } catch (_) {
          rethrown = true;
        }
        expect(rethrown, isTrue);
      },
    );

    test('UTF-8 and Turkish characters in SimpleKeepEncrypter', () async {
      const value = 'Şifre: ğüşıöç ĞÜŞİÖÇ 🚀';
      await storage.secureToken.write(value);
      expect(storage.secureToken.readSync(), value);

      storage.secureToken.invalidateCache();
      expect(await storage.secureToken.read(), value);
      expect(storage.secureToken.readSync(), value);
    });

    test('readSync before init does not poison valueCache with null', () async {
      await storage.counter.write(777);
      await storage.dispose();

      final fresh = TestKeep();
      // Call readSync BEFORE init completes (simulating KeepBuilder._attach)
      expect(fresh.counter.readSync(), isNull);

      await fresh.init(path: tempDir.path);
      expect(await fresh.counter.read(), 777);
      expect(fresh.counter.readSync(), 777);
      await fresh.dispose();
    });

    test(
      'SubKeyManager.clear invalidates sub-key cache and notifies',
      () async {
        final sub = storage.username('profile_1');
        await sub.write('Ali');
        expect(sub.readSync(), 'Ali');

        var notified = false;
        final subscription = sub.stream.listen((_) => notified = true);

        await storage.username.keys.clear();
        await Future<void>.delayed(const Duration(milliseconds: 20));
        await subscription.cancel();

        expect(sub.readSync(), isNull);
        expect(await sub.read(), isNull);
        expect(notified, isTrue);
      },
    );

    test(
      'Per-key custom storage defaults to external and follows lifecycle',
      () async {
        final customStorage = _MemoryTestStorage();
        final customKeep = _CustomStorageKeep(customStorage);

        expect(customKeep.customKey.useExternal, isTrue);

        await customKeep.init(path: tempDir.path);
        expect(customStorage.initCount, 1);

        await customKeep.customKey.write('stored_in_custom');
        expect(customStorage.data.values, contains('stored_in_custom'));
        expect(await customKeep.customKey.read(), 'stored_in_custom');

        await customKeep.flush();
        expect(customStorage.flushCount, 1);

        await customKeep.clearRemovable();
        expect(customStorage.clearRemovableCount, 1);

        await customKeep.clear();
        expect(customStorage.clearCount, 1);
        expect(customStorage.data, isEmpty);

        await customKeep.dispose();
        expect(customStorage.disposeCount, 1);
      },
    );

    test(
      'KeepWriteQueue does not resolve next batch superseded ops when '
      'active op finishes',
      () async {
        final queue = KeepWriteQueue();
        final op1Gate = Completer<void>();
        final op3Gate = Completer<void>();
        var op2Completed = false;
        var op3Started = false;

        final op1Future = queue.run<String>(
          id: 'k',
          action: () async {
            await op1Gate.future;
            return 'op1';
          },
        );

        // Let op1's zero-delay timer fire so op1 is active.
        await Future<void>.delayed(const Duration(milliseconds: 10));

        // While op1 is active, schedule op2 then supersede it with op3.
        final op2Future = queue
            .run<String>(
              id: 'k',
              delay: const Duration(milliseconds: 20),
              action: () async => 'op2',
            )
            .then((value) {
              op2Completed = true;
              return value;
            });

        final op3Future = queue.run<String>(
          id: 'k',
          delay: const Duration(milliseconds: 20),
          action: () async {
            op3Started = true;
            await op3Gate.future;
            return 'op3';
          },
        );

        // Complete op1 while op3 is still blocked.
        op1Gate.complete();
        expect(await op1Future, 'op1');

        // Wait for op3's timer to fire and start executing.
        await Future<void>.delayed(const Duration(milliseconds: 40));
        expect(op3Started, isTrue);
        expect(
          op2Completed,
          isFalse,
          reason:
              'op2 was superseded by op3, so it must NOT complete when op1 '
              'finishes.',
        );

        op3Gate.complete();
        expect(await op2Future, 'op3');
        expect(await op3Future, 'op3');

        queue.dispose();
      },
    );

    test(
      'KeepWriteQueue.awaitSettled waits for queued op transitioning from '
      'pending to active',
      () async {
        final queue = KeepWriteQueue();
        final op1Gate = Completer<void>();
        final op2Gate = Completer<void>();
        var op2Finished = false;

        final op1Future = queue.run<void>(
          id: 'k',
          action: () => op1Gate.future,
        );
        await Future<void>.delayed(const Duration(milliseconds: 10));

        // Schedule op2 with zero delay so its timer fires while op1 is still
        // running, moving it out of `_pendingOps` and queueing behind op1.
        final op2Future = queue.run<void>(
          id: 'k',
          action: () async {
            await op2Gate.future;
            op2Finished = true;
          },
        );
        await Future<void>.delayed(const Duration(milliseconds: 10));

        var settledDone = false;
        final settledFuture = queue.awaitSettled('k').then((_) {
          settledDone = true;
        });

        op1Gate.complete();
        await op1Future;
        await Future<void>.delayed(const Duration(milliseconds: 10));

        expect(
          settledDone,
          isFalse,
          reason: 'awaitSettled must wait for op2, not return after op1.',
        );

        op2Gate.complete();
        await Future.wait([op2Future, settledFuture]);
        expect(op2Finished, isTrue);
        expect(settledDone, isTrue);

        queue.dispose();
      },
    );

    test(
      'SubKeyManager.toList does not emit added events or notifyListeners',
      () async {
        final sub = storage.username('disk_only');
        await sub.write('persisted');
        await storage.dispose();

        final reopened = TestKeep();
        await reopened.init(path: tempDir.path);

        final events = <SubKeyEvent>[];
        var listenerCalls = 0;
        final subEvents = reopened.username.keys.stream.listen(events.add);
        reopened.username.keys.addListener(() => listenerCalls++);

        final list = await reopened.username.keys.toList();
        await Future<void>.delayed(const Duration(milliseconds: 20));

        expect(list.map((k) => k.name), contains('disk_only'));
        expect(events, isEmpty);
        expect(listenerCalls, 0);

        await subEvents.cancel();
        await reopened.dispose();
      },
    );

    test('Keep.dispose is idempotent and disposes SubKeyManagers', () async {
      final sub = storage.username('sub_1');
      await sub.write('hello');

      var streamDone = false;
      final subStream = storage.username.keys.stream.listen(
        null,
        onDone: () => streamDone = true,
      );

      await storage.dispose();
      await storage.dispose(); // Must not throw on second dispose.
      await Future<void>.delayed(const Duration(milliseconds: 10));

      expect(streamDone, isTrue);
      await subStream.cancel();
    });

    test(
      'KeepInternalStorage quarantines corrupt main.keep instead of deleting',
      () async {
        await storage.dispose();

        // Write a framed entry with an unsupported codec version (99) so
        // `_decodeAll` throws KeepException.
        final bogusPayload = KeepCodec.current.shiftBytes(
          Uint8List.fromList([99, 0, 0, 0, 0]),
        );
        final framed = BytesBuilder()
          ..addByte(0)
          ..addByte(0)
          ..addByte(0)
          ..addByte(bogusPayload.length)
          ..add(bogusPayload);
        final corruptBytes = KeepCodec.current.shiftBytes(framed.toBytes());

        final mainFile = File('${storage.root.path}/main.keep');
        await mainFile.writeAsBytes(corruptBytes, flush: true);

        final errors = <KeepException<dynamic>>[];
        final reopened = TestKeep()..onError = errors.add;
        await reopened.init(path: tempDir.path);

        expect(errors, isNotEmpty);
        expect(File('${mainFile.path}.corrupt').existsSync(), isTrue);
        expect(await reopened.counter.read(), isNull);
        await reopened.dispose();
      },
    );

    test(
      'kBoolSecure returns null for unexpected decrypted values',
      () async {
        await storage.secureFlag.write(true);
        expect(await storage.secureFlag.read(), isTrue);

        await storage.secureFlag.write(false);
        expect(await storage.secureFlag.read(), isFalse);

        // Directly verify the factory's fromStorage behavior on invalid values.
        expect(storage.secureFlag.fromStorage('invalid'), isNull);
        expect(storage.secureFlag.fromStorage(null), isNull);
        expect(storage.secureFlag.fromStorage('true'), isTrue);
        expect(storage.secureFlag.fromStorage('false'), isFalse);
        expect(storage.secureFlag.fromStorage(1), isTrue);
        expect(storage.secureFlag.fromStorage(0), isFalse);
      },
    );

    test('KeepCodecOf.encode uses the detected codec version', () {
      final v1Bytes = KeepCodec.forVersion(1).encode(
        storeName: 's',
        keyName: 'k',
        value: 'hello',
        flags: 0,
      )!;
      final reEncoded = KeepCodec.of(v1Bytes).encode(
        storeName: 's',
        keyName: 'k',
        value: 'world',
        flags: 0,
      )!;

      final decoded = KeepCodec.of(reEncoded).decode();
      expect(decoded, isNotNull);
      expect(decoded!.version, 1);
      expect(decoded.value, 'world');
    });
  });
}
