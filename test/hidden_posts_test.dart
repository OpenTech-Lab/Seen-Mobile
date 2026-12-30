import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:mobile/l10n/app_localizations.dart';
import 'package:mobile/models/event_model.dart';
import 'package:mobile/models/media_post.dart';
import 'package:mobile/models/wallet_model.dart';
import 'package:mobile/screens/thread_screen.dart';
import 'package:mobile/services/blocked_user_visibility.dart';
import 'package:mobile/services/follow_service.dart';
import 'package:mobile/widgets/post_report_sheet.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory storage;

  setUp(() async {
    storage = await Directory.systemTemp.createTemp('hidden-posts-');
    FollowService.instance.debugSetStorageDirectory(storage);
    await FollowService.instance.clearAll();
  });
  tearDown(() async {
    await FollowService.instance.clearAll();
    FollowService.instance.debugSetStorageDirectory(null);
    await storage.delete(recursive: true);
  });

  test('muting and blocking both hide an author, following unmutes', () async {
    final service = FollowService.instance;
    await service.mute('muted');
    await service.block('blocked');

    expect(service.hiddenAuthors, {'muted', 'blocked'});
    expect(service.mutedOnly, ['muted']);

    await service.follow('muted');
    expect(service.hiddenAuthors, {'blocked'});
  });

  test('events lose hidden posts, and disappear when none are left', () {
    final events = filterHiddenEvents(
      [
        _event('mixed', [_post('a', 'ok'), _post('b', 'muted')]),
        _event('hidden', [_post('c', 'muted'), _post('d', 'ok')]),
        _event('witnesses-only', const []),
      ],
      hiddenAuthors: {'muted'},
      hiddenPostIds: {'d'},
    );

    expect(events.map((event) => event.hashtag), ['mixed', 'witnesses-only']);
    expect(events.first.posts.single.id, 'a');
    expect(events.first.participantCount, 1);
  });

  testWidgets('thread hides muted replies but keeps the answers to them', (
    tester,
  ) async {
    await tester.runAsync(() => FollowService.instance.mute('muted'));
    await tester.pumpWidget(
      _app(
        ThreadScreen(
          rootPostId: 'root',
          wallet: _wallet(),
          persistedPostsLoader: () async => const [],
          initialPosts: [
            _post('root', 'ok'),
            _post('reply', 'muted', replyTo: 'root'),
            _post('answer', 'ok', replyTo: 'reply'),
          ],
        ),
      ),
    );
    await tester.pump();

    expect(find.textContaining('caption root'), findsOneWidget);
    expect(find.textContaining('caption reply'), findsNothing);
    expect(find.textContaining('caption answer'), findsOneWidget);

    await tester.runAsync(() => FollowService.instance.block('ok'));
    await tester.pump();
    expect(find.textContaining('caption root'), findsNothing);
    expect(find.textContaining('caption answer'), findsNothing);
  });

  testWidgets('a failed report says so, and a sent one hides the post', (
    tester,
  ) async {
    var fail = true;
    final sent = <String>[];
    await tester.pumpWidget(
      _app(
        Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showPostReportSheet(
                context,
                post: _post('bad', 'someone'),
                wallet: _wallet(),
                sendReport: (reason, details) async {
                  if (fail) throw StateError('offline');
                  sent.add(reason);
                },
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Spam or scams'));
    await tester.pump();
    await tester.tap(find.text('Submit report'));
    await tester.pumpAndSettle();

    expect(find.textContaining('The report was not sent'), findsOneWidget);
    expect(FollowService.instance.hiddenPostIds, isEmpty);

    fail = false;
    await tester.tap(find.text('Submit report'));
    await tester.pumpAndSettle();
    // Saving the hidden post touches the real file system.
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    await tester.pump(const Duration(milliseconds: 300));

    expect(sent, ['spam']);
    expect(FollowService.instance.hiddenPostIds, {'bad'});
    expect(find.text('Reported. Content hidden.'), findsOneWidget);
  });
}

Widget _app(Widget home) => MaterialApp(
  localizationsDelegates: const [
    AppLocalizations.delegate,
    GlobalMaterialLocalizations.delegate,
    GlobalWidgetsLocalizations.delegate,
    GlobalCupertinoLocalizations.delegate,
  ],
  supportedLocales: const [Locale('en')],
  home: home,
);

CivicEvent _event(String tag, List<MediaPost> posts) => CivicEvent(
  hashtag: tag,
  title: '#$tag',
  posts: posts,
  firstSeen: DateTime.utc(2026),
  participantCount: posts.length,
);

MediaPost _post(String id, String pubkey, {String? replyTo}) => MediaPost(
  id: id,
  pubkey: pubkey,
  contentHashes: [id],
  mediaPaths: const [],
  capturedAt: DateTime.utc(2026, 3, 24),
  eventTags: const ['tokyo'],
  isTextOnly: true,
  caption: 'caption $id',
  replyToId: replyTo,
  nostrEventId: id,
);

WalletModel _wallet() => WalletModel(
  privateKeyHex: '1' * 64,
  publicKeyHex: '2' * 64,
  npub: 'npub1test',
  mnemonic: const ['test'],
  deviceId: 'device-1',
  isRevoked: false,
  createdAt: DateTime.utc(2026),
);
