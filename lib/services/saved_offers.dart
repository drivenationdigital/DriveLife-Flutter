import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Which partner offers this person has bookmarked.
///
/// ── WHY THIS EXISTS ─────────────────────────────────────────────────
///
/// The set used to live on PlusScreen and nowhere else, so bookmarking
/// lasted exactly as long as the app did. The section survives a tab
/// switch - the shell is an IndexedStack - which is why it looked like
/// it worked until somebody closed the app and came back.
///
/// ── WHY LOCAL AND NOT A TABLE ───────────────────────────────────────
///
/// A bookmark is a note to self about where to look next, not an
/// entitlement: nothing about a discount changes when it is saved, and
/// losing one costs a tap. The alternative is a write to the server
/// every time somebody taps a bookmark, and a route to go with it.
///
/// shortcut: on this handset only, so saved offers do not follow
/// somebody to a new phone. Move it to the membership payload if a
/// member ever asks where their saved offers went.
///
/// Keyed per account, as every other per-person set in this app is:
/// this app switches accounts, and one person's bookmarks are not
/// another's.
class SavedOffers {
  SavedOffers._();

  static String _key(String userId) => 'saved_offers_$userId';

  static final Map<String, Set<String>> _cache = {};

  /// Load this account's set. Cached, so the section reads it once.
  static Future<Set<String>> forUser(String userId) async {
    final cached = _cache[userId];

    if (cached != null) return cached;

    final prefs = await SharedPreferences.getInstance();
    final ids = prefs.getStringList(_key(userId)) ?? const <String>[];

    return _cache[userId] = ids.toSet();
  }

  /// Whatever has already been loaded for this account.
  ///
  /// Synchronous, for build(): a widget cannot await, and the Saved
  /// filter drawing empty for one frame before filling reads as the
  /// app having forgotten.
  static Set<String> cachedFor(String userId) =>
      _cache[userId] ?? const <String>{};

  /// Bookmark it, or take the bookmark off. Returns the new set.
  static Future<Set<String>> toggle(String userId, String offerId) async {
    final set = await forUser(userId);

    if (!set.remove(offerId)) set.add(offerId);

    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_key(userId), set.toList());

    return set;
  }

  /// Drop the in-memory copy without touching what is on disk.
  ///
  /// Reopening the app is exactly this, so it is what the persistence
  /// test needs in order to test persistence rather than the cache
  /// sitting in front of it.
  @visibleForTesting
  static void debugForgetCache() => _cache.clear();
}
