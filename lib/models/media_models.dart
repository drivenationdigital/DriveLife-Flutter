/// Models backing the Media tab.
///
/// [PendingImage] maps `app/v2/media-matches` (dl-media-matches.php).
/// [EventGallery] and [PopularImage] map `app/v2/media-galleries` and
/// `app/v2/media-popular` (dl-media-sections.php).
library;

/// A photo the AI matched to one of your garage vehicles, awaiting your call.
class PendingImage {
  /// Cloudflare media ID — the primary key on the recognition table.
  final String id;
  final String imageUrl;

  /// Poster's username, without the leading `@`.
  final String username;
  final String? userAvatarUrl;
  final bool userVerified;

  /// Venue or event the photo was taken at. Null when the post had no location.
  final String? locationName;

  /// Server-formatted upload time, e.g. "Added 2 hours ago".
  final String addedLabel;

  /// The post this photo belongs to, for opening it from the review screen.
  final int? postId;

  /// True when the AI matched visually at only Medium confidence, so the
  /// backend flagged it as worth a closer look.
  final bool flagged;

  /// Where the match came from: 'ai' for the recognition pipeline, 'gallery'
  /// for a registration tagged on a gallery photo.
  ///
  /// Registration tagging used to live in a second queue behind the profile's
  /// tags tab — the same decision, in the place nobody looked. Both arrive
  /// here now, and this is what says how to answer one.
  final String source;

  /// The tag row, for a gallery match. A photo can be in more than one
  /// gallery, so its media id does not identify the tag.
  final int? tagId;

  /// The gallery a gallery-sourced photo belongs to.
  final int? galleryId;

  /// What was tagged: 'vehicle' or 'user'.
  ///
  /// The queue holds both now, and they are not the same question — one asks
  /// whether that is your car, the other whether that is you.
  final String tagKind;

  const PendingImage({
    required this.id,
    required this.imageUrl,
    required this.username,
    required this.addedLabel,
    this.userAvatarUrl,
    this.userVerified = false,
    this.locationName,
    this.postId,
    this.flagged = false,
    this.source = 'ai',
    this.tagId,
    this.galleryId,
    this.tagKind = 'vehicle',
  });

  factory PendingImage.fromJson(Map<String, dynamic> json) {
    final poster = (json['posted_by'] as Map<String, dynamic>?) ?? const {};
    final match = (json['match'] as Map<String, dynamic>?) ?? const {};

    return PendingImage(
      id: json['media_id']?.toString() ?? '',
      imageUrl: json['image_url']?.toString() ?? '',
      username: poster['username']?.toString() ?? 'someone',
      userAvatarUrl: _nonEmpty(poster['profile_image']),
      userVerified: poster['user_verified'] == true,
      locationName: _nonEmpty(json['location_name']),
      addedLabel: json['added_label']?.toString() ?? '',
      postId: _asInt(json['post_id']),
      flagged: match['flagged'] == true,
      // Absent on an older API build, where every row was a recognition match.
      source: json['source']?.toString() ?? 'ai',
      tagId: _asInt(json['tag_id']),
      galleryId: _asInt(json['gallery_id']),
      // Recognition rows are always about a vehicle — that pipeline only ever
      // matched cars — so the absent case is the right default.
      tagKind: json['tag_kind']?.toString() ?? 'vehicle',
    );
  }

  /// Null for missing, null-literal, or blank strings — the API sends all three
  /// for an absent avatar or location depending on how the row was written.
  static String? _nonEmpty(dynamic value) {
    final s = value?.toString().trim();
    return (s == null || s.isEmpty || s == 'null') ? null : s;
  }

  static int? _asInt(dynamic value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    return int.tryParse(value?.toString() ?? '');
  }
}

/// One page of matches plus the whole-queue counts the UI shows as badges.
class PendingImagesResponse {
  final List<PendingImage> data;
  final int pending;
  final int accepted;
  final int declined;
  final int total;
  final int page;
  final int totalPages;

  const PendingImagesResponse({
    this.data = const [],
    this.pending = 0,
    this.accepted = 0,
    this.declined = 0,
    this.total = 0,
    this.page = 1,
    this.totalPages = 0,
  });

  bool get hasMore => page < totalPages;

  factory PendingImagesResponse.fromJson(Map<String, dynamic> json) {
    final counts = (json['counts'] as Map<String, dynamic>?) ?? const {};

    return PendingImagesResponse(
      data: ((json['data'] as List<dynamic>?) ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(PendingImage.fromJson)
          // ── DROPPED ONLY IF IT CANNOT BE IDENTIFIED AT ALL ────
          //
          // This was `image.id.isNotEmpty`, which assumes every row
          // is a recognition row keyed by its Cloudflare media id.
          // Gallery and post tags are not: they are rows in their own
          // tables, identified by source and tagId, and a photo
          // record that has gone missing leaves them with a blank
          // media id and nothing else wrong.
          //
          // Filtering on the media id alone therefore threw away
          // tags the server had correctly returned, silently, after
          // the count had already been shown to the person. A row is
          // worth keeping if ANY of its identities survived.
          .where((image) => image.id.isNotEmpty || (image.tagId ?? 0) > 0)
          .toList(),
      pending: _asInt(counts['pending']),
      accepted: _asInt(counts['accepted']),
      declined: _asInt(counts['declined']),
      total: _asInt(json['total']),
      page: _asInt(json['page'], fallback: 1),
      totalPages: _asInt(json['total_pages']),
    );
  }

  static int _asInt(dynamic value, {int fallback = 0}) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    return int.tryParse(value?.toString() ?? '') ?? fallback;
  }
}

/// A gallery card in the media tab.
class EventGallery {
  /// The gallery itself. Null for a padded "no photos yet" card, which stands
  /// for an event that has no gallery to open.
  ///
  /// Cards used to be addressed by entity, which meant permission resolved to
  /// the EVENT owner — so a gallery's own owner could not curate their own
  /// photos when they reached it from here.
  final int? galleryId;

  final int eventId;

  /// The event or venue this card is for.
  ///
  /// Separate from [eventId] because that one is only ever set for events —
  /// a venue group carries event_id 0, so opening it by eventId asked the API
  /// for entity 0 and got "needs a gallery or entity" back.
  final int entityId;
  final String title;
  final String? coverImageUrl;
  final String? locationName;
  final String? dateLabel;
  final int photoCount;

  /// Name the uploader gave the batch, when there is one. Null for photos
  /// added from an event's own gallery tab, which has no name field.
  final String? galleryName;

  /// Which blog the event lives on - 3 UK, 1 US. An event id only means
  /// anything within its own blog, so this is what makes opening it reliable.
  final int? blogId;

  /// 'event' or 'venue'. A gallery can hang off either, and they open on
  /// different screens - opening a venue as an event is what produced
  /// "failed to load event".
  final String entityType;

  /// The handle of whoever made the gallery, without the @.
  ///
  /// Empty on an older API build, and on the placeholder cards that stand for
  /// an event with nothing uploaded — neither has an owner to credit.
  final String ownerUsername;

  /// Google's id for the place, when this card is a location group.
  ///
  /// A place has no post id, so this is the only way to address one.
  final String? placeId;

  /// Everything shot at one event, venue or place, rather than one upload.
  ///
  /// A group has no gallery id — it is opened by its entity, which is what
  /// gives the merged view. False on an older API build, where every card was
  /// a single gallery.
  final bool isGroup;

  const EventGallery({
    this.galleryId,
    required this.eventId,
    this.entityId = 0,
    required this.title,
    this.coverImageUrl,
    this.locationName,
    this.dateLabel,
    this.photoCount = 0,
    this.galleryName,
    this.blogId,
    this.entityType = 'event',
    this.ownerUsername = '',
    this.isGroup = false,
    this.placeId,
  });

  bool get isVenue => entityType == 'venue';

  /// What to show as the card's heading: the gallery's own name when the
  /// uploader gave one, otherwise the event it belongs to.
  String get displayTitle =>
      (galleryName != null && galleryName!.isNotEmpty) ? galleryName! : title;

  /// 'GB' or 'US', for the calls that address events by site.
  String get site => blogId == 1 ? 'US' : 'GB';

  /// "Hardwick Hall · 31/05/2026", dropping whichever half is missing.
  String get subtitle => [
    locationName,
    dateLabel,
  ].where((s) => s != null && s.isNotEmpty).join(' · ');

  /// Who the card credits: the owner's handle, falling back to where the
  /// photos were taken when there is no owner to name.
  String get ownerLabel => ownerUsername.isEmpty ? subtitle : '@$ownerUsername';

  /// "Event Gallery", "Venue Gallery", "Location Gallery".
  ///
  /// What the card IS, rather than the address underneath it. A group's title
  /// already names the event; repeating its address below said nothing about
  /// why several people's photos are under one cover.
  String get kindLabel => switch (entityType) {
    'venue' => 'Venue Gallery',
    'location' => 'Location Gallery',
    _ => 'Event Gallery',
  };

  /// A real gallery, as opposed to an upcoming-event placeholder.
  bool get isGallery => galleryId != null && galleryId! > 0;

  factory EventGallery.fromJson(Map<String, dynamic> json) => EventGallery(
    galleryId: json['gallery_id'] == null ? null : _int(json['gallery_id']),
    eventId: _int(json['event_id']),
    // Older API builds sent only event_id; falling back keeps those working.
    entityId: json['entity_id'] == null
        ? _int(json['event_id'])
        : _int(json['entity_id']),
    title: json['title']?.toString() ?? 'Event',
    coverImageUrl: _str(json['cover_image']),
    locationName: _str(json['location']),
    dateLabel: _str(json['date_label']),
    photoCount: _int(json['photo_count']),
    galleryName: _str(json['gallery_name']),
    blogId: json['blog_id'] == null ? null : _int(json['blog_id']),
    // Older API builds send no entity_type; those rows are all events.
    entityType: _str(json['entity_type']) ?? 'event',
    ownerUsername: _str(json['owner_username']) ?? '',
    isGroup: json['group'] == true,
    placeId: _str(json['place_id']),
  );
}

/// Event galleries plus how the backend sourced them.
class EventGalleriesResponse {
  final List<EventGallery> data;

  /// True when no event has photos yet and these are suggestions to seed.
  final bool isFallback;

  const EventGalleriesResponse({this.data = const [], this.isFallback = false});

  /// The row is padded with upcoming events that have nothing uploaded yet, so
  /// the hint explaining the empty cards is worth showing.
  bool get hasEmptyGalleries => data.any((g) => g.photoCount == 0);

  /// Everything shot at an event, venue or place — the top section.
  List<EventGallery> get groups =>
      data.where((g) => g.isGroup).toList(growable: false);

  /// Single galleries that belong to no entity, plus the padded suggestion
  /// cards. The section underneath.
  List<EventGallery> get standalone =>
      data.where((g) => !g.isGroup).toList(growable: false);

  factory EventGalleriesResponse.fromJson(Map<String, dynamic> json) =>
      EventGalleriesResponse(
        data: ((json['data'] as List<dynamic>?) ?? const [])
            .whereType<Map<String, dynamic>>()
            .map(EventGallery.fromJson)
            .toList(),
        isFallback: json['source']?.toString() == 'upcoming',
      );
}

/// A single tile in the "Popular images" grid.
class PopularImage {
  final int postId;
  final String imageUrl;
  final int likesCount;

  const PopularImage({
    required this.postId,
    required this.imageUrl,
    this.likesCount = 0,
  });

  factory PopularImage.fromJson(Map<String, dynamic> json) => PopularImage(
    postId: _int(json['post_id']),
    imageUrl: _str(json['thumbnail']) ?? _str(json['image_url']) ?? '',
    likesCount: _int(json['likes_count']),
  );
}

int _int(dynamic v) {
  if (v is int) return v;
  if (v is num) return v.toInt();
  return int.tryParse(v?.toString() ?? '') ?? 0;
}

String? _str(dynamic v) {
  final s = v?.toString().trim();
  return (s == null || s.isEmpty || s == 'null') ? null : s;
}
