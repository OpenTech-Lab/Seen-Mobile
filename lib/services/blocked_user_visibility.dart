import 'package:mobile/models/event_model.dart';
import 'package:mobile/models/media_post.dart';
import 'package:mobile/models/profile_model.dart';

List<MediaPost> filterPostsByBlockedAuthors(
  Iterable<MediaPost> posts, {
  required Set<String> blockedPubkeys,
}) {
  if (blockedPubkeys.isEmpty) {
    return posts.toList(growable: false);
  }

  return posts
      .where((post) => !blockedPubkeys.contains(post.pubkey))
      .toList(growable: false);
}

/// Drops posts by [hiddenAuthors] (blocked or muted) and posts whose id is in
/// [hiddenPostIds] (reported by this user).
///
/// Answers below a hidden post are dropped too. Lists build their rows from the
/// result, and without its parent an answer would look like a thread of its own.
/// Inside an open thread, `visibleThreadEntries` keeps those answers.
List<MediaPost> filterHiddenPosts(
  Iterable<MediaPost> posts, {
  required Set<String> hiddenAuthors,
  required Set<String> hiddenPostIds,
}) {
  final byId = {for (final post in posts) post.nostrEventId: post};

  bool isVisible(MediaPost post) {
    final visited = <String>{};
    MediaPost? current = post;
    while (current != null && visited.add(current.nostrEventId)) {
      if (hiddenAuthors.contains(current.pubkey) ||
          hiddenPostIds.contains(current.nostrEventId)) {
        return false;
      }
      current = byId[current.replyToId];
    }
    return true;
  }

  return posts.where(isVisible).toList(growable: false);
}

/// Applies [filterHiddenPosts] inside each event and drops the events that have
/// nothing left to show. Trust and witness signals describe the event for the
/// whole community, so they stay as they are.
List<CivicEvent> filterHiddenEvents(
  Iterable<CivicEvent> events, {
  required Set<String> hiddenAuthors,
  required Set<String> hiddenPostIds,
}) {
  final visible = <CivicEvent>[];
  for (final event in events) {
    final posts = filterHiddenPosts(
      event.posts,
      hiddenAuthors: hiddenAuthors,
      hiddenPostIds: hiddenPostIds,
    );
    if (posts.length == event.posts.length) {
      visible.add(event);
    } else if (posts.isNotEmpty) {
      visible.add(
        event.copyWith(
          posts: posts,
          participantCount: posts.map((post) => post.pubkey).toSet().length,
        ),
      );
    }
  }
  return visible;
}

List<ProfileModel> filterProfilesByBlockedPubkeys(
  Iterable<ProfileModel> profiles, {
  required Set<String> blockedPubkeys,
}) {
  if (blockedPubkeys.isEmpty) {
    return profiles.toList(growable: false);
  }

  return profiles
      .where((profile) {
        final pubkey = profile.legacyPubkey?.trim();
        return pubkey == null ||
            pubkey.isEmpty ||
            !blockedPubkeys.contains(pubkey);
      })
      .toList(growable: false);
}
