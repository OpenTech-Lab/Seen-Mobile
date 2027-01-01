import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:mobile/features/event/event_repository.dart';
import 'package:mobile/l10n/app_localizations.dart';
import 'package:mobile/models/media_post.dart';
import 'package:mobile/models/wallet_model.dart';
import 'package:mobile/screens/profile_screen.dart';
import 'package:mobile/services/local_post_store.dart';

const _pathProvider = MethodChannel('plugins.flutter.io/path_provider');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tempDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('seen-profile-delete-');
    LocalPostStore.instance.debugSetStorageDirectory(tempDir);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_pathProvider, (_) async => tempDir.path);
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_pathProvider, null);
    LocalPostStore.instance.debugSetStorageDirectory(null);
    tempDir.deleteSync(recursive: true);
  });

  // One test, because LocalPostStore's shared write queue cannot be awaited
  // from a second widget test's fake-async zone.
  testWidgets('a deleted post stays gone, a refused deletion is restored', (
    tester,
  ) async {
    final repo = _FakeEventRepository()..addPost(_post('post-target'));
    var serverFails = true;
    final requestedIds = <String>[];
    await _pumpProfile(tester, repo, (id, _, _) async {
      requestedIds.add(id);
      if (serverFails) throw StateError('offline');
    });
    expect(find.textContaining('caption post-target'), findsOneWidget);

    await _tapDelete(tester);
    expect(requestedIds, ['post-target']);
    expect(find.textContaining('caption post-target'), findsOneWidget);
    expect(repo.getAllPosts().map((post) => post.id), ['post-target']);

    serverFails = false;
    await _tapDelete(tester);
    expect(requestedIds, ['post-target', 'post-target']);
    expect(find.textContaining('caption post-target'), findsNothing);

    // The repository changing again must not bring the post back.
    repo.addPost(_post('post-other'));
    await _settle(tester);
    expect(find.textContaining('caption post-other'), findsOneWidget);
    expect(find.textContaining('caption post-target'), findsNothing);
    expect(repo.getAllPosts().map((post) => post.id), ['post-other']);
  });
}

Future<void> _settle(WidgetTester tester) async {
  // Local storage uses real files, so let real async work run between frames.
  for (var i = 0; i < 10; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _pumpProfile(
  WidgetTester tester,
  EventRepository repo,
  Future<void> Function(String, String, WalletModel) postDeleter,
) async {
  tester.view.physicalSize = const Size(1200, 3000);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: AppLocalizations.supportedLocales,
      home: ProfileScreen(
        wallet: _wallet,
        eventRepo: repo,
        postDeleter: postDeleter,
      ),
    ),
  );
  await _settle(tester);
}

Future<void> _tapDelete(WidgetTester tester) async {
  await tester.tap(find.byIcon(CupertinoIcons.ellipsis).first);
  await _settle(tester);
  await tester.tap(find.text('Delete post'));
  await _settle(tester);
}

class _FakeEventRepository extends EventRepository {
  @override
  Stream<void> subscribeToAuthorChanges(String authorPubkey) => changes;
}

final _wallet = WalletModel(
  privateKeyHex: '1' * 64,
  publicKeyHex: '2' * 64,
  npub: 'npub1example',
  mnemonic: const ['alpha'],
  deviceId: 'device',
  isRevoked: false,
  createdAt: DateTime.utc(2026),
);

MediaPost _post(String id) => MediaPost(
  id: id,
  pubkey: '2' * 64,
  contentHashes: ['hash-$id'],
  capturedAt: DateTime.utc(2026, 3, 24, 9),
  eventTags: const ['test'],
  isTextOnly: true,
  caption: 'caption $id',
  nostrEventId: id,
);
