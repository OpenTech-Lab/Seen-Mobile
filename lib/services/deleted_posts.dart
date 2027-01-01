import 'dart:async';

import 'package:mobile/models/media_post.dart';

/// Remembers which posts were deleted on this device during this session.
///
/// Deleting a post on the server does not reach the open realtime streams: once
/// `deleted_at` is set, row level security hides the row, so no update event is
/// delivered and the last streamed rows still contain the post. Everything that
/// rebuilds posts from cached rows must therefore skip the ids recorded here,
/// otherwise a deleted post comes straight back.
class DeletedPosts {
  DeletedPosts._();

  static final DeletedPosts instance = DeletedPosts._();

  final Set<String> _ids = {};
  final _changes = StreamController<void>.broadcast(sync: true);

  Stream<void> get changes => _changes.stream;

  /// Unsent drafts never count as deleted. Their id is their photo's hash, so a
  /// new draft can legitimately reuse the id of one that was removed earlier.
  bool contains(MediaPost post) =>
      !post.isPendingRetry &&
      (_ids.contains(post.id) || _ids.contains(post.nostrEventId));

  void add(MediaPost post) {
    _ids.addAll([post.id, post.nostrEventId]);
    _changes.add(null);
  }

  /// Undoes [add] after the server refused the deletion.
  void remove(MediaPost post) {
    _ids.removeAll([post.id, post.nostrEventId]);
    _changes.add(null);
  }
}
