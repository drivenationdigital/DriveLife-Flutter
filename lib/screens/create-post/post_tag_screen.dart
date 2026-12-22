import 'package:drivelife/utils/image_decode.dart';
import 'dart:async';
import 'package:drivelife/main.dart' show navigatorKey;
import 'package:drivelife/api/garage_api.dart';
import 'package:drivelife/config/feature_flags.dart';
import 'package:drivelife/api/posts_api.dart';
import 'package:drivelife/models/tag_suggestion.dart';
import 'package:drivelife/models/tagged_entity.dart';
import 'package:drivelife/theme/dl_type.dart';
import 'package:drivelife/screens/create-post/post_photo_tagging_screen.dart';
import 'package:drivelife/screens/create-post/post_tag_plan.dart';
import 'package:drivelife/providers/account_provider.dart';
import 'package:drivelife/providers/user_provider.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

/// What the user settled on, handed back to the composer.
///
/// Returned rather than written here: the post does not exist yet, and
/// publishing stays in one place — the composer — so there is a single
/// answer to "what starts an upload".
class PostTagResult {
  final String? locationName;
  final double? latitude;
  final double? longitude;
  final List<TaggedEntity> events;
  final List<TaggedEntity> vehicles;

  const PostTagResult({
    this.locationName,
    this.latitude,
    this.longitude,
    this.events = const [],
    this.vehicles = const [],
  });
}

/// Step three of posting — where it was, what was on, and which car.
///
/// ── THE POST IS ALREADY LIVE ────────────────────────────────────────
///
/// Reached once the upload has finished, so nothing here is holding the
/// post up. Share writes the tags and leaves.
///
/// ── TWO SOURCES, TWO SPEEDS ─────────────────────────────────────────
///
/// Locations and events come from the photos' own coordinates, which
/// the server already has and can answer in one query — so they are on
/// screen almost immediately.
///
/// Vehicles come from reading the images, which is several seconds per
/// photo. Waiting for that before showing anything would make this
/// screen feel broken, so it fills in underneath while the rest is
/// already usable.
///
/// ── WHY IT GUESSES ──────────────────────────────────────────────────
///
/// The nearest place and the event running there that day are applied
/// without being asked. Nobody tags a location if it costs three taps,
/// so the default has to be the answer — but an automatic claim about
/// where somebody was has to be visible and removable, which is what
/// the small auto mark on a guessed chip is for.
class PostTagScreen extends StatefulWidget {
  /// The post, already created and live.
  final int postId;

  /// True when reached from an existing post rather than from posting.
  ///
  /// Changes two things. The tags already on the post are loaded first,
  /// so they show as chips instead of the screen looking empty — and
  /// Share removes anything taken off, which the posting path never has
  /// to do because there is nothing there yet.
  final bool editing;

  const PostTagScreen({super.key, required this.postId, this.editing = false});

  @override
  State<PostTagScreen> createState() => _PostTagScreenState();
}

class _PostTagScreenState extends State<PostTagScreen> {
  static const Color _ink = Color(0xFF0B0B0B);
  static const Color _muted = Color(0xFF8A8A8A);
  static const Color _gold = Color(0xFFAE9159);
  static const Color _goldSoft = Color(0xFFF5EFE3);
  static const Color _line = Color(0xFFEDEDED);

  /// How close an event has to be to be applied without being asked.
  ///
  /// Covers a showground and its overflow parking, and not the next
  /// town. See where it is used.
  static const double _autoApplyMiles = 3;

  bool _checking = true;
  bool _saving = false;

  /// The vehicle scan, which runs behind the rest of the screen.
  bool _scanning = false;
  bool _scanDone = false;

  TagSuggestions _suggestions = TagSuggestions.empty;

  TagSuggestion? _location;

  /// Held as TaggedEntity rather than as suggestions, so a tag the
  /// composer already made passes through untouched.
  ///
  /// TagEntitiesScreen tags a car at a POSITION on a particular photo —
  /// x, y and mediaId. Rebuilding those from a label would throw all
  /// three away, so anything that arrives here leaves here as the same
  /// object it came in as.
  final List<TaggedEntity> _events = [];
  final List<TaggedEntity> _vehicles = [];

  /// People tagged on the post.
  ///
  /// Not something this screen can add — a person is tagged at a
  /// POSITION on a particular photo, which is what PostPhotoTaggingScreen
  /// is for. Listed here so the screen shows everything that is on the
  /// post rather than three of its four kinds of tag.
  final List<TaggedEntity> _people = [];

  /// Which ids this screen applied on its own, for the auto mark.
  final Set<String> _guessedIds = {};

  /// Ids the user has taken off during this visit.
  ///
  /// The scan reports everything it has found so far on EVERY poll, and
  /// the location lookup re-suggests on every rebuild — so without this
  /// a chip removed while either was still running came straight back,
  /// which is indistinguishable from the remove not working.
  final Set<String> _dismissed = {};

  /// Whether the post had a place when this screen opened.
  bool _hadLocation = false;

  /// Whether the user took it off.
  ///
  /// A place is columns on the post, not a tag row, so there is no id to
  /// delete — clearing it means sending an empty name. Without knowing
  /// it was deliberately removed, Save could not tell "they took it
  /// off" from "there was never one", and sending a clear in the second
  /// case would wipe a location the composer had set.
  bool _locationRemoved = false;

  List<_GarageVehicle> _garage = const [];
  bool _garageLoaded = false;

  @override
  void initState() {
    super.initState();
    _check();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  /// Stops the scan loop if the screen goes away mid-run.
  bool _disposed = false;

  /// Asks the server what the post's photos were near.
  ///
  /// One call for the whole post: the coordinates went up with it, and
  /// the server merges every photo's answer nearest-first — so the top
  /// of each list is where the photographer most likely actually was,
  /// whichever photo saw it best.
  ///
  /// That call is also what erases the stored coordinates, which is why
  /// it happens whether or not anything is found.
  Future<void> _check() async {
    // Both flows, not only editing.
    //
    // By the time the posting flow reaches this screen the sweep may
    // already have applied a venue and an event. Without loading them
    // the screen showed those as fresh suggestions, and taking one off
    // removed a suggestion while the real row stayed on the post.
    await _loadExisting();

    final found = await PostsAPI.postTagSuggestions(widget.postId);

    if (!mounted) return;

    if (found.why.isNotEmpty) {
      // The server's account of why there is nothing to show. Logged
      // rather than displayed: it names tables and deploy state, which
      // is for us, not for whoever just posted a photo.
      debugPrint('[PostTag] no suggestions — ${found.why.join('; ')}');
    }

    setState(() {
      _suggestions = found;
      _checking = false;

      // The guesses: the best of each — the one the most photos
      // agreed on, nearest first among equals.
      // What the post already says wins over any suggestion — it is
      // the thing a remove has to be able to act on.
      final saved = found.current;

      if (saved != null && _location == null && !_locationRemoved) {
        _location = saved;
        _hadLocation = true;
      }

      if (_location == null &&
          !_locationRemoved &&
          found.locations.isNotEmpty) {
        final guess = found.locations.first;

        if (!_dismissed.contains('location:${guess.id}')) {
          _location = guess.asGuess();
        }
      }

      // ── ONLY A CLOSE EVENT IS APPLIED WITHOUT ASKING ──────────────
      //
      // The event search runs out to 25 miles, because the date carries
      // most of the weight. That is the right net to CAST, and the wrong
      // one to act on blind: a photo taken at home on a Sunday when a
      // show is twenty miles away would otherwise be tagged as being at
      // the show.
      //
      // So the far ones are offered in the list and the near ones are
      // applied. Anything beyond this is a suggestion, not a conclusion.
      if (_events.isEmpty && found.events.isNotEmpty) {
        final guess = found.events.first;
        final miles = guess.distanceMiles;

        if (miles != null &&
            miles <= _autoApplyMiles &&
            !_dismissed.contains('event:${guess.id}')) {
          _events.add(_asTag(guess, 'event'));
          _guessedIds.add(guess.id);
        }
      }
    });

    _loadGarage();
    _runScan();
  }

  /// What is already tagged on this post.
  ///
  /// Only for the editing path. Each tag keeps the row id it was loaded
  /// with, because removing one is a delete by id — a label is not
  /// enough to say which row to take off.
  Future<void> _loadExisting() async {
    try {
      final tags = await PostsAPI.fetchPostTags(postId: widget.postId);

      if (!mounted) return;

      setState(() {
        // Read BEFORE the lists are emptied, and before _tagIds is -
        // it is the record of what the server was known to hold, and
        // the whole judgement depends on it. See unsavedTags.
        final held = unsavedTags([
          ..._events,
          ..._vehicles,
          ..._people,
        ], _tagIds);

        _events.clear();
        _vehicles.clear();
        _people.clear();
        _tagIds.clear();

        for (final raw in tags) {
          final tagId = int.tryParse('${raw['tag_id']}') ?? 0;
          final type = '${raw['type']}';

          if (tagId <= 0) continue;

          // The name, picture and plate live in a nested `entity`, not
          // at the top level — which is why reading them from the row
          // itself produced chips with no label at all.
          final entity = raw['entity'];
          final map = entity is Map
              ? Map<String, dynamic>.from(entity)
              : <String, dynamic>{};

          final registration = '${map['registration'] ?? ''}'.trim();
          final name = '${map['name'] ?? ''}'.trim();

          // The owner's handle, which the server sends alongside the
          // vehicle rather than inside its name.
          final owner = map['owner'];
          final handle = owner is Map ? '${owner['name'] ?? ''}'.trim() : '';

          final held = TaggedEntity(
            index: 0,
            id: '${raw['entity_id'] ?? ''}',
            type: type.contains('car') ? 'car' : type,
            // A plate reads better than a make and model for a car,
            // and is all there is for one nobody has claimed.
            // "DR12 LFE (@drivelife)" — the plate is what identifies
            // the car and the handle is whose it is. A make and model
            // only appears for a vehicle with no plate on record.
            label: type.contains('car')
                ? _vehicleLabel(
                    registration.isNotEmpty ? registration : name,
                    handle,
                  )
                : name,
            imageUrl: '${map['image'] ?? ''}',
            registration: registration,
          );

          // NEVER skipped for want of a label.
          //
          // Dropping it here was a silent trap: the tag stayed on the
          // post but was not in _tagIds, so Save could not remove it —
          // and with the list looking empty, the suggestion below added
          // an identical-looking chip backed by nothing. Taking that
          // off deleted nothing and the real row survived, which is
          // exactly what "removing a tag does not work" looked like.
          //
          // A tag the server cannot name is the one most worth being
          // able to remove.
          final labelled = held.label.isNotEmpty
              ? held
              : TaggedEntity(
                  index: held.index,
                  id: held.id,
                  type: held.type,
                  label: registration.isNotEmpty
                      ? registration
                      : 'Tagged ${held.type}',
                  imageUrl: held.imageUrl,
                  registration: held.registration,
                );

          if (type == 'event') {
            _events.add(labelled);
            _tagIds['event:${held.id}'] = tagId;
            continue;
          }

          if (type == 'user') {
            _people.add(labelled);
            _tagIds['user:${held.id}'] = tagId;
            continue;
          }

          if (type.contains('car')) {
            _vehicles.add(labelled);
            _tagIds['car:${held.id}'] = tagId;
          }
        }

        // ── BACK ON, UNLESS THE SERVER NOW HAS THEM ────────────────
        //
        // A suggestion that was written while this reload was in
        // flight comes back in `tags` as well, so the same car would
        // otherwise appear twice - once from the server and once from
        // here. Matched on the id, or on the plate when there is no
        // id, which is the case for a registration that matches
        // nobody's garage.
        for (final tag in held) {
          final list = switch (tag.type) {
            'event' => _events,
            'user' => _people,
            _ => _vehicles,
          };

          final already = list.any(
            (other) => tag.id.isNotEmpty
                ? other.id == tag.id
                : tag.registration.isNotEmpty &&
                      other.registration == tag.registration,
          );

          if (!already) list.add(tag);
        }
      });
    } catch (e) {
      debugPrint('[PostTag] could not load existing tags: $e');
    }
  }

  /// "DR12 LFE (@drivelife)", or just the plate when nobody owns it.
  ///
  /// A registration the scan read that matches no garage has no handle
  /// to show, and "(@)" would be worse than nothing.
  static String _vehicleLabel(String plate, String handle) =>
      handle.isEmpty ? plate : '$plate (@$handle)';

  /// Row ids for tags that were already on the post, so Share can remove
  /// the ones taken off. Keyed 'type:entityId'.
  final Map<String, int> _tagIds = {};

  /// Reads the photos for vehicles, behind the rest of the screen.
  ///
  /// Polled rather than awaited up front: each image is a model round
  /// trip of several seconds, and the endpoint does a few per call. The
  /// Garage Vehicles card says so while this runs.
  Future<void> _runScan() async {
    setState(() => _scanning = true);

    try {
      var done = false;

      // Bounded so a server that never reports done cannot spin forever.
      for (var pass = 0; pass < 100 && !done; pass++) {
        final result = await PostsAPI.scanPost(postId: widget.postId);

        if (_disposed || !mounted) return;

        if (result['available'] == false) {
          setState(() => _scanning = false);
          return;
        }

        done = result['done'] == true;

        final found = (result['suggestions'] as List? ?? const [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();

        setState(() {
          _scanDone = done;

          for (final suggestion in found) {
            final id = '${suggestion['entity_id'] ?? ''}';
            final plate = '${suggestion['registration'] ?? ''}';

            // The scan already sends the owner alongside a plate it
            // could put a name to. Not reading it was why a SUGGESTED
            // vehicle showed a bare plate while the same car showed
            // "(@handle)" after a save — the loaded tag carried it and
            // the suggestion did not.
            final owner = suggestion['owner'];
            final handle = owner is Map ? '${owner['label'] ?? ''}'.trim() : '';

            if (id.isEmpty && plate.isEmpty) continue;

            // The scan returns everything found so far on every pass,
            // so without this each pass would add the same cars again.
            if (_dismissed.contains('car:$id')) continue;
            if (_vehicles.any((v) => v.id == id && id.isNotEmpty)) continue;
            if (_vehicles.any(
              (v) => v.registration == plate && plate.isNotEmpty,
            )) {
              continue;
            }

            _vehicles.add(
              TaggedEntity(
                index: int.tryParse('${suggestion['index']}') ?? 0,
                id: id,
                type: 'car',
                label: plate.isNotEmpty
                    ? _vehicleLabel(plate, handle)
                    : '${suggestion['subtitle'] ?? ''}',
                imageUrl: '${suggestion['image'] ?? ''}',
                registration: plate,
              ),
            );

            _guessedIds.add(id.isNotEmpty ? id : plate);
          }
        });
      }
    } catch (e) {
      // A failed scan is not a failed post — it is already published —
      // so this is reported in the card rather than over the top of it.
      debugPrint('[PostTag] scan failed: $e');
    } finally {
      if (!_disposed && mounted) {
        setState(() {
          _scanning = false;
          _scanDone = true;
        });
      }
    }
  }

  /// The user's own cars, for the manual picker.
  ///
  /// Not awaited by [_check]: the suggestion lookup is what the spinner
  /// is waiting on, and a slow garage should not hold the screen shut.
  int _userId(BuildContext context) =>
      int.tryParse('${context.read<UserProvider>().user?.id}') ?? 0;

  /// The signed-in user's handle, for their own cars.
  ///
  /// ── WHY IT ASKS TWICE ────────────────────────────────────────────
  ///
  /// The garage endpoint does not repeat the owner on every row, so the
  /// handle has to come from whoever is signed in. UserProvider is the
  /// obvious source and is NOT reliably populated yet when this screen
  /// opens — it loads on its own schedule — which is why a plate read
  /// "DR12 LFE" on the first visit and "DR12 LFE (@drivelife)" on the
  /// second, once the provider had caught up.
  ///
  /// AccountManager holds the same name and is populated at sign-in, so
  /// it answers when the other cannot.
  String _myHandle() {
    final fromProvider = context.read<UserProvider>().user?.username ?? '';

    if (fromProvider.isNotEmpty) return fromProvider;

    try {
      return context.read<AccountManager>().activeAccount?.user.username ?? '';
    } catch (_) {
      // No AccountManager above this screen. Nothing to fall back on,
      // and a plate with no handle beats no plate.
      return '';
    }
  }

  Future<void> _loadGarage() async {
    if (!mounted) return;

    final handle = _myHandle();

    try {
      final rows = await GarageAPI.getUserGarage(_userId(context));

      if (!mounted) return;

      setState(() {
        _garage = (rows ?? const [])
            .whereType<Map>()
            .map((r) => Map<String, dynamic>.from(r))
            // A dream car is one somebody WANTS. It cannot be in a
            // photograph, so it cannot be tagged in one - and offering
            // it here is how a post ends up claiming a car that does
            // not exist. primary_car == '2' is the same flag the
            // garage shelves use, and the server drops them from the
            // search for the same reason.
            .where((r) => '${r['primary_car'] ?? ''}' != '2')
            .map((r) => _GarageVehicle.fromMap(r, handle))
            .where((v) => v.id.isNotEmpty)
            .toList();
        _garageLoaded = true;
      });
    } catch (_) {
      if (mounted) setState(() => _garageLoaded = true);
    }
  }

  /// Whether this is only being offered rather than actually tagged.
  ///
  /// One definition, used by both saving and drawing. A chip drawn as
  /// an offer and then saved anyway is the worst of both, and that was
  /// exactly the bug this replaced.
  ///
  /// On the way out of posting a guess IS applied, so nothing is an
  /// offer there. Afterwards a guess is something the user removed or
  /// never took.
  bool _isOffer(TaggedEntity t) => widget.editing && _guessedIds.contains(t.id);

  /// "1 tagged", or "1 found" for something only being offered.
  ///
  /// Worth the words: a sparkle on a chip says where it came from, not
  /// whether it will be saved, and those are different questions once
  /// the post exists.
  String _countLabel(List<TaggedEntity> held, String empty) {
    if (held.isEmpty) return empty;

    final offers = held.where(_isOffer).length;

    if (offers == held.length) {
      return '$offers found - tap + to add';
    }

    final tagged = held.length - offers;

    return offers == 0 ? '$tagged tagged' : '$tagged tagged, $offers found';
  }

  /// A suggestion as a tag. index 0 because a suggestion is about the
  /// post, not about a position on one photo — unlike the composer's
  /// per-photo tagging, which is why those are never rebuilt this way.
  TaggedEntity _asTag(TagSuggestion s, String type) => TaggedEntity(
    index: 0,
    id: s.id,
    type: type,
    label: s.title,
    imageUrl: s.imageUrl,
  );

  /// Writes the tags and leaves.
  ///
  /// The post is already live, so a failure here loses the tags, not the
  /// post — reported in place rather than trapping anybody on a screen
  /// whose work is already published.
  /// Closes the screen. The tags finish saving behind it.
  ///
  /// ── WHY THIS DOES NOT WAIT ─────────────────────────────────────
  ///
  /// Saving tags is two or three round trips, and there is nothing on
  /// the other side of them for the person to do: the post is already
  /// live, the tags are already chosen, and every decision has been
  /// made. Holding a spinner in front of somebody while the app
  /// finishes its filing is asking them to watch it work.
  ///
  /// Editing still waits, because there IS something on the other
  /// side - it returns a result to the post it came from, and that
  /// screen reloads from it. Returning true before the save landed
  /// would reload the old tags.
  ///
  /// ── WHAT HAPPENS IF IT FAILS AFTER THEY HAVE GONE ──────────────
  ///
  /// The message is shown on whatever screen they have landed on, via
  /// the root navigator rather than this one's context - this widget
  /// is disposed by then and its ScaffoldMessenger with it. Nothing
  /// is lost: the post is live either way and the tags can be added
  /// again from it.
  Future<void> _done() async {
    if (_saving) return;

    final userId = _userId(context);

    // ── EDITING: THE OLD BEHAVIOUR, DELIBERATELY ─────────────────
    if (widget.editing) {
      setState(() => _saving = true);

      try {
        await _persist(userId);
      } catch (e) {
        if (!mounted) return;

        setState(() => _saving = false);

        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Your post is live, but the tags did not save. '
              '${'$e'.replaceFirst('Exception: ', '')}',
            ),
            backgroundColor: Colors.red,
          ),
        );

        return;
      }

      if (mounted) Navigator.of(context).pop(true);

      return;
    }

    // ── POSTING: OUT FIRST, SAVE AFTER ───────────────────────────
    //
    // _persist reads only widget.postId and the tag lists, and calls
    // the API - no setState, no context, no mounted check - so it is
    // safe to let it run on after this State is disposed. Anything
    // it needed from the tree would have to be captured here first.
    final save = _persist(userId);

    Navigator.of(context).popUntil((route) => route.isFirst);

    unawaited(
      save.catchError((Object e) {
        debugPrint('[PostTag] tags did not save: $e');

        // Read AFTER the gap on purpose: the point is whatever
        // screen they are on NOW, which is not knowable earlier.
        // Null-checked, and maybeOf rather than of, so a moment with
        // no messenger in the tree drops the message instead of
        // throwing on a screen that has nothing to do with tagging.
        final root = navigatorKey.currentContext;

        if (root == null) return;

        // ignore: use_build_context_synchronously
        ScaffoldMessenger.maybeOf(root)?.showSnackBar(
          SnackBar(
            content: Text(
              'Your post is live, but the tags did not save. '
              '${'$e'.replaceFirst('Exception: ', '')}',
            ),
            backgroundColor: Colors.red,
          ),
        );
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    // Nothing to go back TO — the post is already live, and leaving
    // mid-save would abandon tags that are halfway written.
    return PopScope(
      canPop: !_saving,
      child: Scaffold(
        backgroundColor: Colors.white,
        appBar: AppBar(
          backgroundColor: Colors.white,
          surfaceTintColor: Colors.white,
          elevation: 0,
          scrolledUnderElevation: 0,
          shape: const Border(bottom: BorderSide(color: _line)),
          // ── NO WAY BACK, BECAUSE THERE IS NOTHING TO GO BACK TO ──
          //
          // On the posting path the post is already live by the time
          // this screen opens - the composer has gone and the upload
          // has finished. Back therefore did not undo anything; it
          // walked out of tagging and left the post exactly as
          // posted, which is what Done does, except Done says so.
          //
          // Editing still has somewhere to return to, and keeps it.
          automaticallyImplyLeading: widget.editing,
          leading: widget.editing
              ? TextButton.icon(
                  onPressed: () => Navigator.of(context).maybePop(),
                  icon: const Icon(Icons.chevron_left, color: _ink, size: 24),
                  label: const Text(
                    'Back',
                    style: TextStyle(color: _ink, fontSize: 16),
                  ),
                  style: TextButton.styleFrom(padding: EdgeInsets.zero),
                )
              : null,
          leadingWidth: widget.editing ? 96 : 0,
          centerTitle: true,
          title: Text(
            widget.editing ? 'Edit tags' : 'Tag your post',
            style: const TextStyle(
              color: _ink,
              fontSize: 17,
              fontWeight: FontWeight.w600,
            ),
          ),
          actions: [
            Padding(
              padding: const EdgeInsets.fromLTRB(0, 8, 12, 8),
              child: FilledButton(
                // Live even while checking: somebody who does not want any
                // of this should not have to wait for a lookup to finish
                // before they can post.
                onPressed: _saving ? null : _done,
                style: FilledButton.styleFrom(
                  backgroundColor: (_checking || _saving)
                      ? _gold.withValues(alpha: 0.55)
                      : _gold,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(horizontal: 22),
                  shape: const StadiumBorder(),
                ),
                // Saving a handful of tags is two round trips, which is
                // long enough to look like nothing happened — and the
                // screen closes itself when it finishes, so without this
                // the only feedback is the app appearing to freeze and
                // then vanish.
                child: _saving
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          valueColor: AlwaysStoppedAnimation(Colors.white),
                        ),
                      )
                    : Text(
                        // 'Share' promised something that had already
                        // happened - the post went live before this
                        // screen opened. Done is what the button does.
                        widget.editing ? 'Save' : 'Done',
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
              ),
            ),
          ],
        ),
        // ── NO WAITING SCREEN ───────────────────────────────────
        //
        // There used to be a full-screen "checking for tags" before
        // this. It is gone: the cards can say what they are waiting on
        // individually, and a whole screen that says "wait" hides the
        // two sections — people and vehicles — that need no waiting at
        // all.
        body: _tagsBody(),
      ),
    );
  }

  /// Kept for reference only — nothing calls it.
  ///
  /// The full-screen wait was replaced by per-card busy states: it hid
  /// the sections that were already usable, and a post with no GPS in
  /// its photos sat on it for a round trip to be told nothing.
  // ignore: unused_element
  Widget _checkingBody() {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: 140,
            height: 140,
            child: Stack(
              alignment: Alignment.center,
              children: [
                const SizedBox(
                  width: 140,
                  height: 140,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    valueColor: AlwaysStoppedAnimation(_gold),
                    backgroundColor: Color(0xFFF0E9DC),
                  ),
                ),
                Container(
                  width: 108,
                  height: 108,
                  decoration: const BoxDecoration(
                    color: _ink,
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(
                    Icons.location_on_outlined,
                    color: _gold,
                    size: 40,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 34),
          // DlHeading, not a bare Text: headings are Barlow Condensed
          // and capitalised, and an inline w800 style is DM Sans — which
          // looks deliberate rather than broken, so a screen that has not
          // been migrated reads as a different design rather than a bug.
          const DlHeading('Checking for tags', fontSize: 30, color: _ink),
          const SizedBox(height: 10),
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 48),
            child: Text(
              'Looking for locations, events and garage vehicles in your '
              'photos.',
              textAlign: TextAlign.center,
              style: TextStyle(color: _muted, fontSize: 15, height: 1.35),
            ),
          ),
        ],
      ),
    );
  }

  Widget _tagsBody() {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 24, 16, 32),
      children: [
        const DlHeading(
          'Tag your post',
          fontSize: 30,
          color: _ink,
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 8),
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: 24),
          child: Text(
            'Add locations, events and garage vehicles so people can find it.',
            textAlign: TextAlign.center,
            style: TextStyle(color: _muted, fontSize: 15, height: 1.35),
          ),
        ),
        const SizedBox(height: 22),

        _card(
          icon: Icons.location_on_outlined,
          title: 'Locations',
          busy: _checking,
          count: _checking
              ? 'Looking for places nearby…'
              : _location == null
              ? 'Add a location'
              : (widget.editing && _location!.guessed
                    ? 'Found nearby - tap + to add'
                    : '1 tagged'),
          onAdd: _pickLocation,
          chips: [
            if (_location != null)
              _chip(
                label: _location!.title,
                guessed: _location!.guessed,
                offer: widget.editing && _location!.guessed,
                onRemove: () => setState(() {
                  _dismissed.add('location:${_location!.id}');
                  _location = null;
                  // Separate from _dismissed: that stops a SUGGESTION
                  // coming back, this is what tells Save to clear the
                  // column on the post.
                  _locationRemoved = true;
                }),
              ),
          ],
        ),

        const SizedBox(height: 12),

        _card(
          icon: Icons.calendar_today_outlined,
          title: 'Events',
          busy: _checking,
          count: _checking
              ? 'Looking for events on the day…'
              : _countLabel(_events, 'Link an event'),
          onAdd: _pickEvents,
          chips: _events
              .map(
                (e) => _chip(
                  label: e.label,
                  guessed: _guessedIds.contains(e.id),
                  offer: _isOffer(e),
                  imageUrl: e.imageUrl,
                  onRemove: () => setState(() {
                    _events.remove(e);
                    _dismissed.add('event:${e.id}');
                  }),
                ),
              )
              .toList(),
        ),

        const SizedBox(height: 12),

        // ── ONE CARD FOR BOTH ───────────────────────────────────────
        //
        // Vehicles and people used to be two cards, which asked a
        // question nobody can answer before they start typing: is the
        // thing I want to tag a car or a person? Searching a handle
        // returns that person AND the cars in their garage, so the
        // split was making people guess which box to look in.
        //
        // Dream cars are in neither half - see _loadGarage.
        _card(
          icon: Icons.local_offer_outlined,
          title: 'Vehicles & Users',
          count: _scanning
              ? 'Checking your photos for vehicles…'
              : _targetCountLabel(),
          // Only while the scan is actually running. A finished scan that
          // found nothing is a result, not a reason to keep spinning.
          busy: _scanning,
          onAdd: _pickTargets,
          chips: [
            ..._vehicles.map(
              // No sparkle. It marked a tag the scan had added without
              // being asked, which mattered when the only way a car
              // could appear was by being found - now that the same
              // card is also where cars are chosen by hand, a mark on
              // half of them is noise.
              (v) => _chip(
                label: v.label,
                offer: _isOffer(v),
                imageUrl: v.imageUrl,
                onRemove: () => setState(() {
                  _vehicles.remove(v);
                  _dismissed.add('car:${v.id}');
                }),
              ),
            ),
            ..._people.map(
              (u) => _chip(
                label: u.label,
                imageUrl: u.imageUrl,
                onRemove: () => setState(() {
                  _people.remove(u);
                  _dismissed.add('user:${u.id}');
                }),
              ),
            ),
          ],
          // ── AND THE WAY TO PUT ONE ON A PHOTO ────────────────────
          //
          // Kept, because a flat list cannot say WHERE on an image
          // somebody is, and that is the whole of what the per-photo
          // tagger does. It is a second action rather than the +,
          // since tagging the post is the common case and pointing at
          // a face is the deliberate one.
          footer: TextButton.icon(
            onPressed: _tagPhotos,
            icon: const Icon(Icons.photo_outlined, size: 18),
            label: const Text(
              'Tag on a photo',
              style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
            ),
            style: TextButton.styleFrom(
              foregroundColor: _gold,
              padding: EdgeInsets.zero,
              minimumSize: const Size(0, 34),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
          ),
        ),
      ],
    );
  }

  /// Writes the tags and the place. Shared by Save and by the per-photo
  /// tagger, which has to flush what is held here before it opens.
  Future<void> _persist(int userId) async {
    // What to do is decided in planPostTags, a pure function with tests
    // over every case this has got wrong — see
    // test/post_tag_plan_test.dart. This only carries it out.
    final plan = planPostTags(
      editing: widget.editing,
      events: _events,
      vehicles: _vehicles,
      people: _people,
      tagIds: _tagIds,
      guessedIds: _guessedIds,
      place: _location,
      hadPlace: _hadLocation,
      placeRemoved: _locationRemoved,
    );

    for (final tagId in plan.remove) {
      await PostsAPI.removePostTag(tagId: tagId);
      _tagIds.removeWhere((_, id) => id == tagId);
    }

    if (plan.add.isNotEmpty) {
      await PostsAPI.addTagsForPost(
        userId: userId,
        postId: widget.postId,
        tags: plan.add,
      );
    }

    switch (plan.location) {
      case PostLocationAction.set:
        final place = plan.place!;

        await PostsAPI.setPostLocation(
          postId: widget.postId,
          name: place.title,
          latitude: place.latitude,
          longitude: place.longitude,
          // So the post joins to the venue rather than only naming it.
          kind: place.kind,
          placeId: place.id,
        );

      case PostLocationAction.clear:
        // An empty name clears the column, venue_id and track_id with it.
        await PostsAPI.setPostLocation(postId: widget.postId, name: '');

      case PostLocationAction.leave:
        break;
    }
  }

  /// Opens the per-photo tagger, then re-reads what came back.
  ///
  /// It writes its own tags directly, so anything held here has to be
  /// saved FIRST or it would be overwritten by the reload — somebody
  /// who picked a venue and then tapped this would otherwise lose it.
  Future<void> _tagPhotos() async {
    final userId = _userId(context);

    setState(() => _saving = true);

    try {
      await _persist(userId);
    } catch (e) {
      if (!mounted) return;

      setState(() => _saving = false);

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('$e'.replaceFirst('Exception: ', '')),
          backgroundColor: Colors.red,
        ),
      );
      return;
    }

    if (!mounted) return;

    setState(() => _saving = false);

    await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) =>
            PostPhotoTaggingScreen(postId: widget.postId, authorId: userId),
      ),
    );

    if (!mounted) return;

    await _loadExisting();
  }

  Widget _card({
    required IconData icon,
    required String title,
    required String count,
    required VoidCallback onAdd,
    required List<Widget> chips,
    bool busy = false,

    /// A second, quieter action under the chips.
    Widget? footer,
  }) {
    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFFFCFCFC),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _line),
      ),
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: _goldSoft,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: busy
                    ? const Padding(
                        padding: EdgeInsets.all(12),
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          valueColor: AlwaysStoppedAnimation(_gold),
                        ),
                      )
                    : Icon(icon, color: _gold, size: 22),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        color: _ink,
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      count,
                      style: const TextStyle(color: _muted, fontSize: 13.5),
                    ),
                  ],
                ),
              ),
              InkWell(
                onTap: onAdd,
                customBorder: const CircleBorder(),
                child: Container(
                  width: 38,
                  height: 38,
                  decoration: const BoxDecoration(
                    color: _ink,
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(Icons.add, color: Colors.white, size: 20),
                ),
              ),
            ],
          ),
          if (chips.isNotEmpty) ...[
            const SizedBox(height: 12),
            Wrap(spacing: 8, runSpacing: 8, children: chips),
          ],
          ?footer,
        ],
      ),
    );
  }

  Widget _chip({
    required String label,
    required VoidCallback onRemove,
    String? imageUrl,
    bool guessed = false,

    /// Drawn in italics, because it is NOT on the post. The sparkle says
    /// where a chip came from; this says whether it counts yet.
    bool offer = false,
  }) {
    return Container(
      padding: const EdgeInsets.fromLTRB(6, 5, 6, 5),
      decoration: BoxDecoration(
        color: const Color(0xFFF2F2F2),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (imageUrl != null && imageUrl.isNotEmpty) ...[
            ClipOval(
              child: Image.network(
                imageUrl,
                // Decoded for a 24pt box. Without this the SOURCE
                // size is decoded and held, at four bytes a pixel.
                cacheWidth: decodeWidthAt(context, 24),
                width: 24,
                height: 24,
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => const SizedBox.shrink(),
              ),
            ),
            const SizedBox(width: 7),
          ] else
            const SizedBox(width: 4),
          if (guessed) ...[
            // Says this was applied without being asked. A tag claiming
            // where somebody was should not look like one they chose.
            const Tooltip(
              message: 'Added automatically from your photo',
              child: Icon(Icons.auto_awesome, size: 14, color: _gold),
            ),
            const SizedBox(width: 5),
          ],
          Flexible(
            child: Text(
              label,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: offer ? const Color(0xFF6E6E6E) : _ink,
                fontSize: 14.5,
                fontWeight: FontWeight.w600,
                fontStyle: offer ? FontStyle.italic : FontStyle.normal,
              ),
            ),
          ),
          const SizedBox(width: 6),
          InkWell(
            onTap: onRemove,
            customBorder: const CircleBorder(),
            child: Container(
              width: 20,
              height: 20,
              decoration: const BoxDecoration(
                color: Color(0xFFD8D8D8),
                shape: BoxShape.circle,
              ),
              child: const Icon(
                Icons.close,
                size: 13,
                color: Color(0xFF5A5A5A),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _pickLocation() async {
    final chosen = await _openPicker<TagSuggestion>(
      title: 'Tag locations',
      hint: 'Search places or venues',
      options: _suggestions.locations,
      selected: {if (_location != null) _location!.id},
      single: true,
      labelOf: (s) => s.title,
      detailOf: (s) => _detailOf(s),
      idOf: (s) => s.id,
      leadingOf: (s) =>
          const Icon(Icons.location_on_outlined, color: _gold, size: 20),
    );

    if (chosen == null || !mounted) return;

    setState(() {
      // Chosen by hand, so no longer a guess.
      _location = chosen.isEmpty ? null : chosen.first.copyWith(guessed: false);

      if (_location != null) {
        _dismissed.remove('location:${_location!.id}');
        // Picking one undoes an earlier removal, so Save must not then
        // clear the column.
        _locationRemoved = false;
      }
    });
  }

  /// The line under a suggestion's name, with coordinates while the
  /// location debug is on. See [FeatureFlags.mediaLocationDebug].
  String _detailOf(TagSuggestion s) =>
      FeatureFlags.mediaLocationDebug ? s.debugDetail : s.detail;

  Future<void> _pickEvents() async {
    final chosen = await _openPicker<TagSuggestion>(
      title: 'Tag events',
      hint: 'Search events',
      // Anything already tagged is added to the list even when it is
      // nowhere near the photos. Without it, a tag the composer made —
      // an event in another county, say — is not an option, so it is
      // not in `chosen` when Done is tapped, and tapping Done would
      // silently delete it.
      options: _withHeld(
        _suggestions.events,
        _events,
        (t) => TagSuggestion(id: t.id, title: t.label, imageUrl: t.imageUrl),
      ),
      selected: _events.map((e) => e.id).toSet(),
      single: false,
      labelOf: (s) => s.title,
      detailOf: (s) => _detailOf(s),
      idOf: (s) => s.id,
      leadingOf: (s) =>
          const Icon(Icons.calendar_today_outlined, color: _gold, size: 18),
    );

    if (chosen == null || !mounted) return;

    setState(() {
      // Chosen by hand, so no longer guesses, and plainly no longer
      // dismissed either.
      _guessedIds.removeAll(chosen.map((e) => e.id));
      _dismissed.removeAll(chosen.map((e) => 'event:${e.id}'));

      _events
        ..clear()
        ..addAll(
          chosen.map((e) => _existing(_events, e.id) ?? _asTag(e, 'event')),
        );
    });
  }

  /// "2 tagged", counting both halves of the merged card.
  String _targetCountLabel() {
    final cars = _countLabel(_vehicles, '');
    final people = _people.length;

    if (cars.isEmpty && people == 0) {
      return 'Add a vehicle or tag someone';
    }

    if (people == 0) return cars;

    final folk = people == 1 ? '1 person' : '$people people';

    return cars.isEmpty ? '$folk tagged' : '$cars, $folk';
  }

  /// The merged picker: your own garage, plus whatever the search finds.
  ///
  /// ── WHAT IS IN THE LIST BEFORE ANYBODY TYPES ───────────────────
  ///
  /// The user's own vehicles, because tagging your own car in your own
  /// post is the single most common thing this screen is used for and
  /// it should not need a search. Dream cars are not among them.
  ///
  /// ── AND WHAT TYPING ADDS ───────────────────────────────────────
  ///
  /// Everything else: any vehicle by plate, any person by handle, and
  /// a handle also brings back that person's cars. That is a server
  /// search - see dl_tag_search - because the app holds one garage and
  /// the answer has to cover all of them.
  Future<void> _pickTargets() async {
    final userId = _userId(context);

    final chosen = await _openPicker<_TagTarget>(
      title: 'Tag vehicles & users',
      hint: 'Search a plate or a username',
      // Anything already tagged is added to the options even when the
      // search would not find it. A picker can only return what it was
      // given, so a tag missing from the list is not in `chosen` when
      // Done is tapped - and tapping Done would silently delete it.
      options: [
        ..._garage.map(_TagTarget.fromGarage),
        for (final v in _vehicles)
          if (!_garage.any((g) => g.id == v.id)) _TagTarget.fromTag(v, 'car'),
        for (final u in _people) _TagTarget.fromTag(u, 'user'),
      ],
      selected: {
        ..._vehicles.map((v) => 'car:${v.id}'),
        ..._people.map((u) => 'user:${u.id}'),
      },
      single: false,
      labelOf: (t) => t.label,
      detailOf: (t) => t.detail,
      idOf: (t) => t.key,
      empty: _garageLoaded
          ? 'Search a registration or a username.'
          : 'Loading your garage…',
      leadingOf: (t) => Icon(
        t.kind == 'user' ? Icons.person_outline : Icons.directions_car_outlined,
        color: _gold,
        size: 20,
      ),
      remoteSearch: (query) async {
        final found = await PostsAPI.searchTagTargets(
          query: query,
          userId: userId,
        );

        return [
          ...found.vehicles.map(_TagTarget.fromSearchVehicle),
          ...found.users.map(_TagTarget.fromSearchUser),
        ];
      },
    );

    if (chosen == null || !mounted) return;

    final cars = chosen.where((t) => t.kind == 'car').toList();
    final folk = chosen.where((t) => t.kind == 'user').toList();

    setState(() {
      // Chosen by hand, so no longer guesses — without this a picked
      // vehicle stayed in _guessedIds, which meant it kept drawing in
      // italics and was filtered straight back out of the save. Events
      // and locations already did this; vehicles did not, which is why
      // those two worked and this one did not.
      _guessedIds.removeAll(cars.map((v) => v.id));

      // And it is plainly not dismissed any more.
      _dismissed.removeAll(cars.map((v) => 'car:${v.id}'));
      _dismissed.removeAll(folk.map((u) => 'user:${u.id}'));

      _vehicles
        ..clear()
        ..addAll(
          cars.map(
            (v) =>
                _existing(_vehicles, v.id) ??
                TaggedEntity(
                  index: 0,
                  id: v.id,
                  type: 'car',
                  label: v.label,
                  imageUrl: v.imageUrl,
                  registration: v.registration,
                ),
          ),
        );

      // Rebuilt the same way, and for the same reason: a person
      // already tagged on a particular photo keeps that position
      // rather than being flattened onto the post.
      _people
        ..clear()
        ..addAll(
          folk.map(
            (u) =>
                _existing(_people, u.id) ??
                TaggedEntity(
                  index: 0,
                  id: u.id,
                  type: 'user',
                  label: u.label,
                  imageUrl: u.imageUrl,
                ),
          ),
        );
    });
  }

  /// [options] plus anything already tagged that is missing from them.
  ///
  /// A picker can only return what it was given, so an option that is
  /// not in the list cannot be kept — it would come back deselected and
  /// be dropped.
  List<T> _withHeld<T>(
    List<T> options,
    List<TaggedEntity> held,
    T Function(TaggedEntity) convert,
  ) {
    final ids = options.map(_idOfOption).toSet();

    return [
      ...options,
      for (final tag in held)
        if (!ids.contains(tag.id)) convert(tag),
    ];
  }

  String _idOfOption(dynamic option) {
    if (option is TagSuggestion) return option.id;
    if (option is _GarageVehicle) return option.id;
    if (option is _TagTarget) return option.key;
    return '';
  }

  /// The tag already held for this id, so re-picking it keeps whatever
  /// the composer put on it — a position on a photo, a media id — rather
  /// than replacing it with a flat one.
  TaggedEntity? _existing(List<TaggedEntity> held, String id) {
    for (final tag in held) {
      if (tag.id == id) return tag;
    }
    return null;
  }

  /// The shared bottom sheet. One list, one search box, one Done.
  ///
  /// Returns null when dismissed without Done, which has to mean "leave
  /// it as it was" — a swipe down is not a decision to clear anything.
  Future<List<T>?> _openPicker<T>({
    required String title,
    required String hint,
    required List<T> options,
    required Set<String> selected,
    required bool single,
    required String Function(T) labelOf,
    required String Function(T) detailOf,
    required String Function(T) idOf,
    required Widget Function(T) leadingOf,
    String empty = 'Nothing found near your photos.',

    /// Asks the server as well, for pickers whose answer is bigger
    /// than anything the app is holding.
    Future<List<T>> Function(String query)? remoteSearch,
  }) {
    return showModalBottomSheet<List<T>>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) => _PickerSheet<T>(
        title: title,
        hint: hint,
        options: options,
        selected: selected,
        single: single,
        labelOf: labelOf,
        detailOf: detailOf,
        idOf: idOf,
        leadingOf: leadingOf,
        empty: empty,
        remoteSearch: remoteSearch,
      ),
    );
  }
}

/// Anything the merged card can tag: a vehicle or a person.
///
/// One type for both so the picker can hold a single list. [kind] is
/// the tag type the server uses - 'car' or 'user' - and [key] carries
/// it, because a vehicle and a user can share an id and a picker keyed
/// on the bare number would treat them as the same row.
class _TagTarget {
  final String id;
  final String kind;
  final String label;
  final String detail;
  final String registration;
  final String? imageUrl;

  const _TagTarget({
    required this.id,
    required this.kind,
    required this.label,
    this.detail = '',
    this.registration = '',
    this.imageUrl,
  });

  String get key => '$kind:$id';

  factory _TagTarget.fromGarage(_GarageVehicle v) => _TagTarget(
    id: v.id,
    kind: 'car',
    label: v.label,
    detail: v.detail.isEmpty ? 'In your garage' : v.detail,
    registration: v.registration,
    imageUrl: v.imageUrl,
  );

  factory _TagTarget.fromTag(TaggedEntity t, String kind) => _TagTarget(
    id: t.id,
    kind: kind,
    label: t.label,
    registration: t.registration,
    imageUrl: t.imageUrl,
  );

  factory _TagTarget.fromSearchVehicle(Map<String, dynamic> map) {
    final plate = '${map['registration'] ?? ''}'.trim();
    final name = '${map['vehicle_name'] ?? ''}'.trim();

    final owner = map['owner'];
    final handle = owner is Map ? '${owner['username'] ?? ''}'.trim() : '';

    return _TagTarget(
      id: '${map['entity_id'] ?? ''}',
      kind: 'car',
      // "DR12 LFE (@drivelife)" - the plate identifies the car and the
      // handle says whose it is. Make and model only stand in for a
      // vehicle with no plate on record.
      label: plate.isNotEmpty
          ? (handle.isEmpty ? plate : '$plate (@$handle)')
          : name,
      detail: plate.isNotEmpty ? name : '',
      registration: plate,
      imageUrl: '${map['image'] ?? ''}'.isEmpty ? null : '${map['image']}',
    );
  }

  factory _TagTarget.fromSearchUser(Map<String, dynamic> map) {
    final handle = '${map['name'] ?? ''}'.trim();
    final display = '${map['display_name'] ?? ''}'.trim();

    return _TagTarget(
      id: '${map['entity_id'] ?? ''}',
      kind: 'user',
      label: display.isNotEmpty ? display : handle,
      detail: handle.isEmpty ? '' : '@$handle',
      imageUrl: '${map['image'] ?? ''}'.isEmpty ? null : '${map['image']}',
    );
  }
}

/// One of the user's own cars, for the manual picker.
class _GarageVehicle {
  final String id;
  final String label;
  final String detail;
  final String registration;
  final String? imageUrl;

  const _GarageVehicle({
    required this.id,
    required this.label,
    this.detail = '',
    this.registration = '',
    this.imageUrl,
  });

  factory _GarageVehicle.fromMap(Map<String, dynamic> map, String handle) {
    final make = '${map['make'] ?? ''}'.trim();
    final model = '${map['model'] ?? ''}'.trim();
    final plate = '${map['registration'] ?? ''}'.trim();

    final name = [make, model].where((s) => s.isNotEmpty).join(' ');

    return _GarageVehicle(
      id: '${map['id'] ?? ''}',
      // "DR12 LFE (@drivelife)", falling back to make and model for a
      // car that has never had a registration recorded.
      label: plate.isNotEmpty
          ? (handle.isEmpty ? plate : '$plate (@$handle)')
          : name,
      detail: plate.isNotEmpty ? name : '${map['year'] ?? ''}'.trim(),
      registration: plate,
      imageUrl: (map['cover_photo'] == null || '${map['cover_photo']}'.isEmpty)
          ? null
          : '${map['cover_photo']}',
    );
  }
}

class _PickerSheet<T> extends StatefulWidget {
  final String title;
  final String hint;
  final List<T> options;
  final Set<String> selected;
  final bool single;
  final String Function(T) labelOf;
  final String Function(T) detailOf;
  final String Function(T) idOf;
  final Widget Function(T) leadingOf;
  final String empty;
  final Future<List<T>> Function(String query)? remoteSearch;

  const _PickerSheet({
    required this.title,
    required this.hint,
    required this.options,
    required this.selected,
    required this.single,
    required this.labelOf,
    required this.detailOf,
    required this.idOf,
    required this.leadingOf,
    required this.empty,
    this.remoteSearch,
  });

  @override
  State<_PickerSheet<T>> createState() => _PickerSheetState<T>();
}

class _PickerSheetState<T> extends State<_PickerSheet<T>> {
  static const Color _ink = Color(0xFF0B0B0B);
  static const Color _muted = Color(0xFF8A8A8A);
  static const Color _gold = Color(0xFFAE9159);

  late final Set<String> _selected = {...widget.selected};
  final TextEditingController _search = TextEditingController();

  /// Everything this sheet has ever been able to show, local options
  /// and search results together.
  ///
  /// Done reads THIS rather than the options it was handed. A result
  /// that came back from the server is not in those, so returning them
  /// would quietly drop every pick made from a search - which is most
  /// of them, on a picker whose list starts at your own garage.
  late final List<T> _pool = [...widget.options];

  /// The last answer from the server, in the order it arrived.
  List<T> _found = const [];

  bool _searching = false;

  Timer? _debounce;

  /// Guards against a slow answer for an old query landing after a
  /// newer one and replacing it.
  int _requestId = 0;

  @override
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    super.dispose();
  }

  void _onQueryChanged(String raw) {
    setState(() {});

    if (widget.remoteSearch == null) return;

    _debounce?.cancel();

    final query = raw.trim();

    // Two characters, matching the server. Below that it refuses, and
    // firing anyway only costs a round trip to be told so.
    if (query.length < 2) {
      setState(() {
        _found = const [];
        _searching = false;
      });

      return;
    }

    _debounce = Timer(
      const Duration(milliseconds: 350),
      () => _runSearch(query),
    );
  }

  Future<void> _runSearch(String query) async {
    final id = ++_requestId;

    setState(() => _searching = true);

    final found = await widget.remoteSearch!(query);

    if (!mounted || id != _requestId) return;

    setState(() {
      _searching = false;
      _found = found;

      final known = _pool.map(widget.idOf).toSet();

      _pool.addAll(found.where((f) => !known.contains(widget.idOf(f))));
    });
  }

  List<T> get _shown {
    final query = _search.text.trim().toLowerCase();

    if (query.isEmpty) return widget.options;

    final local = widget.options
        .where(
          (o) =>
              widget.labelOf(o).toLowerCase().contains(query) ||
              widget.detailOf(o).toLowerCase().contains(query),
        )
        .toList();

    if (_found.isEmpty) return local;

    // What is already on the phone first - that is the user's own
    // garage, and a plate they own should not be below a stranger's.
    final seen = local.map(widget.idOf).toSet();

    return [...local, ..._found.where((f) => !seen.contains(widget.idOf(f)))];
  }

  void _done() {
    Navigator.of(
      context,
    ).pop(_pool.where((o) => _selected.contains(widget.idOf(o))).toList());
  }

  @override
  Widget build(BuildContext context) {
    final shown = _shown;

    return DraggableScrollableSheet(
      initialChildSize: 0.62,
      minChildSize: 0.4,
      maxChildSize: 0.92,
      expand: false,
      builder: (context, controller) => Container(
        decoration: const BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
        ),
        child: Column(
          children: [
            const SizedBox(height: 10),
            Container(
              width: 38,
              height: 4,
              decoration: BoxDecoration(
                color: const Color(0xFFD9D9D9),
                borderRadius: BorderRadius.circular(999),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 12, 10),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      widget.title,
                      style: const TextStyle(
                        color: _ink,
                        fontSize: 21,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: _done,
                    style: TextButton.styleFrom(
                      backgroundColor: const Color(0xFFF2F2F2),
                      foregroundColor: _ink,
                      shape: const StadiumBorder(),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 20,
                        vertical: 10,
                      ),
                    ),
                    child: const Text(
                      'Done',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
              child: TextField(
                controller: _search,
                onChanged: _onQueryChanged,
                textInputAction: TextInputAction.search,
                decoration: InputDecoration(
                  hintText: widget.hint,
                  hintStyle: const TextStyle(color: _muted, fontSize: 15),
                  prefixIcon: const Icon(Icons.search, color: _muted, size: 20),
                  filled: true,
                  fillColor: const Color(0xFFF4F4F4),
                  contentPadding: const EdgeInsets.symmetric(vertical: 2),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
            ),
            if (_searching)
              const Padding(
                padding: EdgeInsets.only(bottom: 10),
                child: SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    valueColor: AlwaysStoppedAnimation(_gold),
                  ),
                ),
              ),
            Expanded(
              child: shown.isEmpty
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 40),
                        child: Text(
                          // Not "nothing found" while it is still
                          // looking. A search that has not come back
                          // yet has found nothing in the same sense
                          // that an unopened envelope is empty.
                          _searching
                              ? 'Searching…'
                              : (_search.text.trim().length >= 2 &&
                                        widget.remoteSearch != null
                                    ? 'Nothing matched that.'
                                    : widget.empty),
                          textAlign: TextAlign.center,
                          style: const TextStyle(color: _muted, fontSize: 15),
                        ),
                      ),
                    )
                  : ListView.separated(
                      controller: controller,
                      itemCount: shown.length,
                      separatorBuilder: (_, _) => const Divider(
                        height: 1,
                        indent: 20,
                        endIndent: 20,
                        color: Color(0xFFEFEFEF),
                      ),
                      itemBuilder: (context, i) {
                        final option = shown[i];
                        final id = widget.idOf(option);
                        final on = _selected.contains(id);

                        return ListTile(
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 20,
                            vertical: 4,
                          ),
                          leading: Container(
                            width: 42,
                            height: 42,
                            decoration: BoxDecoration(
                              color: const Color(0xFFF4F4F4),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Center(child: widget.leadingOf(option)),
                          ),
                          title: Text(
                            widget.labelOf(option),
                            style: const TextStyle(
                              color: _ink,
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          subtitle: widget.detailOf(option).isEmpty
                              ? null
                              : Text(
                                  widget.detailOf(option),
                                  style: const TextStyle(
                                    color: _muted,
                                    fontSize: 13.5,
                                  ),
                                ),
                          trailing: Container(
                            width: 28,
                            height: 28,
                            decoration: BoxDecoration(
                              color: on ? _gold : Colors.transparent,
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: on ? _gold : const Color(0xFFD5D5D5),
                                width: 1.5,
                              ),
                            ),
                            child: on
                                ? const Icon(
                                    Icons.check,
                                    size: 17,
                                    color: Colors.white,
                                  )
                                : null,
                          ),
                          onTap: () => setState(() {
                            if (on) {
                              _selected.remove(id);
                              return;
                            }

                            // One location, many events and vehicles.
                            if (widget.single) _selected.clear();

                            _selected.add(id);
                          }),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
