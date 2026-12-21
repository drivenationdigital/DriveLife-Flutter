import 'package:drivelife/config/feature_flags.dart';
import 'package:flutter/material.dart';
import 'package:drivelife/widgets/nav/dl_haptics.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:drivelife/providers/theme_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:drivelife/api/events_api.dart';
import 'package:drivelife/models/event_attendance.dart';
import 'package:drivelife/screens/media/gallery_view_screen.dart';
import 'package:drivelife/widgets/image_viewer_screen.dart';
import 'package:drivelife/widgets/media/entity_galleries_tab.dart';
import 'package:drivelife/widgets/navigate_sheet.dart';
import 'package:drivelife/config/feature_flags.dart' show FeatureFlags;
import 'package:drivelife/models/checkout_models.dart'
    show checkoutEidFromTicketUrl, checkoutSiteFromTicketUrl;
import 'package:drivelife/screens/tickets/ticket_selection_screen.dart';
import 'package:drivelife/main.dart' show rootScaffoldMessengerKey;
import 'package:drivelife/providers/user_provider.dart';
import 'package:drivelife/screens/tickets/ticket_web_checkout.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:flutter_html/flutter_html.dart';
import 'package:cached_network_image/cached_network_image.dart';
// import 'package:google_maps_flutter/google_maps_flutter.dart' as gmaps;

class EventDetailScreen extends StatefulWidget {
  final Map<String, dynamic>? event;

  /// Tab to open on: 0 Details, 1 Entry & Tickets, 2 Media.
  ///
  /// Always in that order, even though a finished event shows its tabs in a
  /// different one and drops the middle. It is resolved to the right tab
  /// rather than used as a position, so callers do not have to know which
  /// kind of event they are opening.
  final int initialTabIndex;

  const EventDetailScreen({super.key, this.event, this.initialTabIndex = 0});

  @override
  State<EventDetailScreen> createState() => _EventDetailScreenState();
}

/// The tabs an event can show.
///
/// Named rather than numbered because the ORDER changes: a finished event
/// leads with its photos, so "tab 1" means different things on different
/// events and an index is no longer a reliable way to talk about one.
enum _EventTab { details, tickets, media }

extension on _EventTab {
  String get label => switch (this) {
    // "About Us" read as the organiser's own page; what is actually here is
    // the event's description.
    _EventTab.details => 'Details',
    _EventTab.tickets => 'Entry & Tickets',
    _EventTab.media => 'Media',
  };
}

class _EventDetailScreenState extends State<EventDetailScreen>
        // Several tickers over the screen's life: the controller is rebuilt once
        // the event's dates reveal how many tabs it actually has.
        with
        TickerProviderStateMixin {
  late TabController _tabController;
  final PageController _imageController = PageController();
  int _currentImageIndex = 0;
  bool _isFavorite = false;
  bool _isFavLoading = false;

  /// Who is going, and whether that includes you. See [EventAttendance].
  EventAttendance _attendance = EventAttendance.none;
  bool _goingLoading = false;

  // Loading states
  bool _isLoadingEvent = true;
  Map<String, dynamic>? _fullEventData;
  String? _errorMessage;

  // Map controller
  // gmaps.GoogleMapController? _mapController;
  // Set<gmaps.Marker> _markers = {};

  /// Whether the event is over.
  ///
  /// Derived from the dates because the API sends no "finished" flag. The
  /// latest end_date across every date row decides, and the whole of that day
  /// counts — an event running until this evening is not a past event at 9am.
  ///
  /// False while the event is still loading, so the tabs settle into the
  /// common shape rather than flipping layout a moment after opening.
  bool get _isPastEvent {
    final dates = _fullEventData?['dates'];
    if (dates is! List || dates.isEmpty) return false;

    DateTime? last;

    for (final row in dates) {
      if (row is! Map) continue;

      // end_date is absent on single-day entries.
      final end = '${row['end_date'] ?? ''}'.trim();
      final start = '${row['start_date'] ?? ''}'.trim();

      final parsed = DateTime.tryParse(end.isNotEmpty ? end : start);
      if (parsed == null) continue;

      if (last == null || parsed.isAfter(last)) last = parsed;
    }

    if (last == null) return false;

    return DateTime(
      last.year,
      last.month,
      last.day,
      23,
      59,
      59,
    ).isBefore(DateTime.now());
  }

  /// Which tabs this event shows, in order.
  ///
  /// A finished event is a record of what happened, so the photos lead and
  /// the ticket tab goes entirely — it can no longer sell anything, and an
  /// empty "Entry & Tickets" on an event that ended last year is a dead end.
  List<_EventTab> get _tabs => _isPastEvent
      ? [
          if (FeatureFlags.eventCommunityGallery) _EventTab.media,
          _EventTab.details,
        ]
      : [
          _EventTab.details,
          _EventTab.tickets,
          if (FeatureFlags.eventCommunityGallery) _EventTab.media,
        ];

  /// Where to open, honouring what the caller asked for.
  ///
  /// [EventDetailScreen.initialTabIndex] is in the live ordering, which is
  /// what every existing caller was written against. Resolving it to a tab
  /// and looking that up means a deep link to the gallery still lands on the
  /// gallery once a past event has reordered them.
  int get _initialIndex {
    const requested = [_EventTab.details, _EventTab.tickets, _EventTab.media];
    final wanted = requested[widget.initialTabIndex.clamp(0, 2)];
    final at = _tabs.indexOf(wanted);

    return at < 0 ? 0 : at;
  }

  /// Rebuilds the controller when the number of tabs changes.
  ///
  /// It changes exactly once — when the event's dates arrive and turn out to
  /// be in the past — so this is a no-op on every other call.
  void _syncTabController() {
    if (_tabController.length == _tabs.length) return;

    _tabController.dispose();
    _tabController = TabController(
      length: _tabs.length,
      vsync: this,
      initialIndex: _initialIndex,
    );
    attachTabHaptics(_tabController);
  }

  @override
  void initState() {
    super.initState();
    // Built for the live shape; _syncTabController reshapes it if the event
    // turns out to have finished.
    _tabController = TabController(
      length: _tabs.length,
      vsync: this,
      initialIndex: _initialIndex,
    );
    attachTabHaptics(_tabController);
    _isFavorite = widget.event?['is_liked'] ?? false;
    _fetchEventDetails();
  }

  @override
  void dispose() {
    _tabController.dispose();
    _imageController.dispose();
    // _mapController?.dispose();
    super.dispose();
  }

  Future<void> _fetchEventDetails() async {
    if (widget.event == null) {
      setState(() {
        _errorMessage = 'Event not found';
        _isLoadingEvent = false;
      });
      return;
    }

    final eventId = widget.event!['id']?.toString();
    final site = widget.event!['site'] ?? widget.event!['country'] ?? 'GB';

    if (eventId == null) {
      setState(() {
        _errorMessage = 'Invalid event ID';
        _isLoadingEvent = false;
      });
      return;
    }

    try {
      final eventData = await EventsAPI.getEvent(
        eventId: eventId,
        country: site,
      );

      if (eventData != null && mounted) {
        setState(() {
          _fullEventData = eventData;
          _isFavorite = eventData['is_liked'] ?? false;
          _isLoadingEvent = false;

          // The dates have arrived, so it is now known whether this event has
          // finished — and therefore how many tabs it has.
          _syncTabController();
          // _setupMapMarker();
        });

        // Separately, and not awaited with the event: it is one extra
        // line on the page, and nothing above it should wait for it.
        _loadAttendance();
      } else {
        setState(() {
          _errorMessage = 'Failed to load event details';
          _isLoadingEvent = false;
        });
      }
    } catch (e) {
      print('Error fetching event details: $e');
      if (mounted) {
        setState(() {
          _errorMessage = 'Error loading event';
          _isLoadingEvent = false;
        });
      }
    }
  }

  // void _setupMapMarker() {
  //   if (_fullEventData == null) return;

  //   final lat = _fullEventData!['latitude'];
  //   final lng = _fullEventData!['longitude'];

  //   if (lat != null && lng != null) {
  //     final position = gmaps.LatLng(
  //       double.tryParse(lat.toString()) ?? 0.0,
  //       double.tryParse(lng.toString()) ?? 0.0,
  //     );

  //     _markers = {
  //       gmaps.Marker(
  //         markerId: const gmaps.MarkerId('event_location'),
  //         position: position,
  //         infoWindow: gmaps.InfoWindow(
  //           title: _fullEventData!['title'] ?? 'Event Location',
  //           snippet: _fullEventData!['location'] ?? '',
  //         ),
  //       ),
  //       // Marker(
  //       //   markerId: MarkerId('event_location'),
  //       //   position: position,
  //       //   infoWindow: InfoWindow(
  //       //     title: _fullEventData!['title'] ?? 'Event Location',
  //       //     snippet: _fullEventData!['location'] ?? '',
  //       //   ),
  //       //   icon: BitmapDescriptor.defaultMarkerWithHue(
  //       //     BitmapDescriptor.hueAzure,
  //       //   ),
  //       // ),
  //     };
  //   }
  // }

  /// Opens wherever this event's tickets are sold.
  ///
  /// CarEvents ticketing goes to the native ticket list when that is switched
  /// on; an organiser's own ticketing link is somebody else's site and always
  /// opens in a browser.
  /// True while the checkout is being opened.
  ///
  /// Launching a browser is not instant, and until it appears the button is
  /// still sitting there looking unpressed — so an impatient buyer taps it
  /// three more times and gets three more tabs, each with its own cart.
  bool _openingTickets = false;

  Future<void> _openTickets(
    String ticketUrl,
    String title, {
    String? coverImage,
  }) async {
    if (_openingTickets) return;

    setState(() => _openingTickets = true);

    try {
      await _openTicketsInner(ticketUrl, title, coverImage: coverImage);
    } finally {
      // Even if it threw: a button that never comes back is worse than a
      // checkout that failed to open.
      if (mounted) setState(() => _openingTickets = false);
    }
  }

  Future<void> _openTicketsInner(
    String ticketUrl,
    String title, {
    String? coverImage,
  }) async {
    final eid = checkoutEidFromTicketUrl(ticketUrl);

    if (FeatureFlags.nativeTicketSelection && eid != null) {
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => TicketSelectionScreen(
            eventEid: eid,
            // Read from the same URL the eid came from, so the two cannot
            // disagree: ticket_url is built on the event's own blog, which
            // puts the UK's path prefix in it and leaves the US root bare.
            site: checkoutSiteFromTicketUrl(ticketUrl),
            eventTitle: title,
            eventImage: coverImage,
          ),
        ),
      );
      return;
    }

    // CarEvents ticketing: our own checkout, so it runs in an in-app browser
    // and brings the buyer back to their tickets on its own.
    if (eid != null) {
      final user = context.read<UserProvider>().user;

      final opened = await TicketWebCheckout.open(
        eid,
        site: checkoutSiteFromTicketUrl(ticketUrl),
        user: user,
      );

      if (!opened && mounted) {
        rootScaffoldMessengerKey.currentState?.showSnackBar(
          const SnackBar(
            content: Text("Couldn't open the checkout. Please try again."),
          ),
        );
      }

      return;
    }

    // An organiser's own ticketing link: somebody else's site, so it leaves
    // the app for a real browser as it always has.
    final uri = Uri.tryParse(ticketUrl);
    if (uri == null) return;

    if (await canLaunchUrl(uri)) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  }

  /// One of the two big buttons at the top of an event: an icon, a title
  /// and a line of smaller copy under it.
  ///
  /// Not an ElevatedButton.icon - that lays its label out as a single line,
  /// and the design is two.
  Widget _primaryCta({
    required Color background,
    required IconData icon,
    required String title,
    required String subtitle,
    required Color subtitleColor,
    required VoidCallback? onTap,
    bool busy = false,
  }) {
    return SizedBox(
      width: double.infinity,
      child: Material(
        color: background,
        borderRadius: BorderRadius.circular(8),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(8),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 16),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (busy)
                  const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                else
                  Icon(icon, size: 22, color: Colors.white),
                const SizedBox(width: 12),
                Flexible(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Text(
                        title,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w700,
                          color: Colors.white,
                        ),
                      ),
                      if (subtitle.isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text(
                          subtitle,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w500,
                            color: subtitleColor,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// The icon for an application type. Unknown types get the show-vehicle
  /// one rather than nothing, so a type added on the server still draws.
  IconData _applyIcon(String key) => switch (key) {
    'car_club' => Icons.groups_rounded,
    'trader' => Icons.storefront_rounded,
    _ => Icons.directions_car_rounded,
  };

  /// Opens an application form, asking which kind first when the event takes
  /// more than one. The forms are web pages on the account app and need the
  /// organiser's own sign-in, so they leave the app for a real browser.
  Future<void> _openApply(List<Map> options) async {
    var option = options.first;

    if (options.length > 1) {
      final picked = await showModalBottomSheet<Map>(
        context: context,
        backgroundColor: Colors.white,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
        ),
        builder: (sheetContext) => SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Padding(
                padding: EdgeInsets.fromLTRB(20, 20, 20, 4),
                child: Text(
                  'Apply to Take Part',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
                ),
              ),
              const Padding(
                padding: EdgeInsets.fromLTRB(20, 0, 20, 12),
                child: Text(
                  'What would you like to apply as?',
                  style: TextStyle(fontSize: 14, color: Colors.black54),
                ),
              ),
              for (final o in options)
                ListTile(
                  leading: Icon(
                    _applyIcon((o['key'] ?? '').toString()),
                    color: const Color(0xFF14140F),
                  ),
                  title: Text(
                    (o['title'] ?? '').toString(),
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  subtitle: Text((o['description'] ?? '').toString()),
                  trailing: const Icon(Icons.chevron_right, size: 20),
                  onTap: () => Navigator.of(sheetContext).pop(o),
                ),
              const SizedBox(height: 8),
            ],
          ),
        ),
      );
      if (picked == null) return;
      option = picked;
    }

    final uri = Uri.tryParse(option['url'].toString());
    var opened = false;
    if (uri != null) {
      opened = await launchUrl(
        uri,
        mode: LaunchMode.externalApplication,
      ).catchError((_) => false);
    }
    if (!opened && mounted) {
      rootScaffoldMessengerKey.currentState?.showSnackBar(
        const SnackBar(
          content: Text(
            "Couldn't open the application form. Please try again.",
          ),
        ),
      );
    }
  }

  /// Says the event is over, where the actions used to be.
  ///
  /// Stating it plainly rather than just removing the buttons: a page with
  /// nothing to do on it reads as broken, and somebody who has arrived from a
  /// year-old link deserves to know which it is.
  Widget _buildFinishedBanner() {
    return Container(
      width: double.infinity,
      color: const Color(0xFF14140F),
      padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 20),
      child: const Text(
        'THIS EVENT HAS NOW FINISHED',
        textAlign: TextAlign.center,
        style: TextStyle(
          color: Colors.white,
          fontSize: 15,
          fontWeight: FontWeight.w800,
          letterSpacing: 0.6,
        ),
      ),
    );
  }

  String _formatEventDate(Map<String, dynamic> event) {
    try {
      final dates = event['dates'] as List<dynamic>?;
      if (dates == null || dates.isEmpty) return 'Date TBA';

      final firstDate = dates[0];
      final startDate = DateTime.parse(firstDate['start_date']);
      final formatter = DateFormat('EEE, d MMM yy');
      return formatter.format(startDate);
    } catch (e) {
      return 'Date TBA';
    }
  }

  String _formatEventTime(Map<String, dynamic> event) {
    try {
      final dates = event['dates'] as List<dynamic>?;
      if (dates == null || dates.isEmpty) return 'Time TBA';

      final firstDate = dates[0];
      if (firstDate['exclude_time'] == true) return 'All Day';

      final startTime = firstDate['start_time'] ?? '';
      final endTime = firstDate['end_time'] ?? '';

      if (startTime.isEmpty) return 'Time TBA';

      // Convert 24h to 12h format
      final startParts = startTime.split(':');
      final endParts = endTime.split(':');

      final startHour = int.parse(startParts[0]);
      final endHour = endParts.isNotEmpty ? int.parse(endParts[0]) : startHour;

      final startPeriod = startHour >= 12 ? 'PM' : 'AM';
      final endPeriod = endHour >= 12 ? 'PM' : 'AM';

      final start12h = startHour > 12
          ? startHour - 12
          : (startHour == 0 ? 12 : startHour);
      final end12h = endHour > 12
          ? endHour - 12
          : (endHour == 0 ? 12 : endHour);

      return endTime.isNotEmpty
          ? '$start12h$startPeriod - $end12h$endPeriod'
          : '$start12h$startPeriod';
    } catch (e) {
      return 'Time TBA';
    }
  }

  List<String> _getEventImages(Map<String, dynamic> event) {
    final images = <String>[];

    // Add cover photo first
    final coverPhoto = event['cover_photo'];
    if (coverPhoto != null && coverPhoto['url'] != null) {
      images.add(coverPhoto['url']);
    }

    // Add gallery images
    final gallery = event['gallery'] as List<dynamic>?;
    if (gallery != null) {
      for (var item in gallery) {
        if (item['url'] != null) {
          images.add(item['url']);
        }
      }
    }

    return images;
  }

  String _stripHtml(String? html) {
    if (html == null || html.isEmpty) return '';
    return html
        .replaceAll(RegExp(r'<[^>]*>'), '') // Remove HTML tags
        .replaceAll('&nbsp;', ' ')
        .replaceAll('&amp;', '&')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .trim();
  }

  /// The event's own blog, not the user's country.
  ///
  /// A post id only means anything within its own blog, and two regions
  /// can both have an event 8821. `site` from get-event is
  /// authoritative; `country` is the older key some list responses use.
  String get _eventSite =>
      '${_fullEventData?['site'] ?? _fullEventData?['country'] ?? widget.event?['site'] ?? widget.event?['country'] ?? 'gb'}';

  String? get _eventId =>
      _fullEventData?['id']?.toString() ?? widget.event?['id']?.toString();

  Future<void> _loadAttendance() async {
    final eventId = _eventId;
    if (eventId == null) return;

    final found = await EventsAPI.getAttendance(
      eventId: eventId,
      site: _eventSite,
    );

    if (mounted) setState(() => _attendance = found);
  }

  /// Going, or not going.
  ///
  /// ── WHY THE CHANGE SHOWS BEFORE THE SERVER AGREES ───────────────
  ///
  /// Tapping Going is a statement about yourself, and the honest
  /// feedback for it is immediate. The round trip also does more than
  /// it looks — the response recounts everybody — so waiting for it
  /// would leave the button inert for most of a second on a bad
  /// connection, which reads as a tap that missed.
  ///
  /// It is put back if the write fails, and the server's count replaces
  /// the guessed one when it arrives.
  Future<void> _toggleGoing() async {
    final eventId = _eventId;
    if (eventId == null || _goingLoading) return;

    // A ticket is not a toggle. The button is not offered in this
    // state, so this is a second lock rather than the only one — see
    // [EventAttendance.viaTicket].
    if (!_attendance.canToggle) return;

    final was = _attendance;
    final next = !was.going;

    setState(() {
      _goingLoading = true;
      _attendance = was.copyWith(
        going: next,
        count: (was.count + (next ? 1 : -1)).clamp(0, 1 << 30),
      );
    });

    final updated = await EventsAPI.setGoing(
      eventId: eventId,
      going: next,
      site: _eventSite,
    );

    if (!mounted) return;

    setState(() {
      _goingLoading = false;
      _attendance = updated ?? was;
    });

    if (updated == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Could not update that. Please try again.'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  Future<void> _toggleFavorite() async {
    setState(() {
      _isFavLoading = true;
      _isFavorite = !_isFavorite;
    });

    final eventId =
        _fullEventData?['id']?.toString() ?? widget.event?['id']?.toString();
    // `site` first: get-event now returns the blog the event was actually
    // found on, which is authoritative. `country` is the older key some list
    // responses use, kept as a fallback.
    final site =
        _fullEventData?['site'] ??
        _fullEventData?['country'] ??
        widget.event?['site'] ??
        widget.event?['country'] ??
        'gb';

    if (eventId == null) {
      setState(() => _isFavLoading = false);
      return;
    }

    final success = await EventsAPI.toggleEventLike(
      eventId: eventId,
      site: site,
    );

    if (!success && mounted) {
      setState(() {
        _isFavorite = !_isFavorite;
      });

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Failed to update favorite'),
          backgroundColor: Colors.red,
        ),
      );
    }

    setState(() => _isFavLoading = false);
  }

  /// "I'm going", and who else is.
  ///
  /// ── WHY IT IS NOT JUST A COUNT ──────────────────────────────────
  ///
  /// "412 going" tells you the event exists, which you knew, because
  /// you are reading its page. What decides whether somebody drives an
  /// hour to a meet is whether they will know anyone there — so the
  /// line under the button names the people you follow and leaves the
  /// total as the footnote. See [EventAttendance.summary].
  Widget _goingButton(ThemeProvider theme) {
    final going = _attendance.going;
    final summary = _attendance.summary;

    final locked = going && !_attendance.canToggle;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: double.infinity,
          child: locked
              // ── NOT A BUTTON ────────────────────────────────────
              //
              // Drawn as a statement, because that is what it is.
              // Rendering it as a disabled button would still read as
              // something that ought to be tappable and is refusing,
              // which is the confusion this is here to avoid — and a
              // greyed-out "You're going" looks like it did not save.
              ? Container(
                  padding: const EdgeInsets.symmetric(
                    vertical: 14,
                    horizontal: 16,
                  ),
                  decoration: BoxDecoration(
                    color: theme.primaryColor.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: theme.primaryColor.withValues(alpha: 0.35),
                    ),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        Icons.confirmation_number_outlined,
                        size: 20,
                        color: theme.primaryColor,
                      ),
                      const SizedBox(width: 10),
                      Flexible(
                        child: Text(
                          "You're going — you have a ticket",
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                            color: theme.primaryColor,
                          ),
                        ),
                      ),
                    ],
                  ),
                )
              : going
              ? OutlinedButton.icon(
                  onPressed: _goingLoading ? null : _toggleGoing,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: theme.primaryColor,
                    side: BorderSide(color: theme.primaryColor, width: 1.5),
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                  icon: const Icon(Icons.check_circle, size: 20),
                  label: const Text(
                    "You're going",
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                  ),
                )
              : ElevatedButton.icon(
                  onPressed: _goingLoading ? null : _toggleGoing,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: theme.primaryColor,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                  icon: const Icon(Icons.event_available_outlined, size: 20),
                  label: const Text(
                    "I'm going",
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                  ),
                ),
        ),
        // Left out entirely when nobody is going, rather than shown as
        // "0 going" — an empty number is worse than no line.
        if (summary.isNotEmpty) ...[
          const SizedBox(height: 10),
          Row(
            children: [
              if (_attendance.friends.isNotEmpty) ...[
                _attendeeFaces(),
                const SizedBox(width: 10),
              ],
              Expanded(
                child: Text(
                  summary,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: theme.subtextColor,
                  ),
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }

  /// Overlapping avatars of the people you follow who are going.
  Widget _attendeeFaces() {
    final faces = _attendance.friends.take(3).toList();

    const size = 26.0;
    const overlap = 8.0;

    return SizedBox(
      width: size + (faces.length - 1) * (size - overlap),
      height: size,
      child: Stack(
        children: [
          for (var i = 0; i < faces.length; i++)
            Positioned(
              left: i * (size - overlap),
              child: Container(
                width: size,
                height: size,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: const Color(0xFFE6E6E6),
                  border: Border.all(color: Colors.white, width: 1.5),
                ),
                clipBehavior: Clip.antiAlias,
                child: faces[i].image.isEmpty
                    ? const Icon(
                        Icons.person,
                        size: 15,
                        color: Color(0xFF9A9A9A),
                      )
                    : Image.network(
                        faces[i].image,
                        fit: BoxFit.cover,
                        // An avatar that will not load is a grey circle,
                        // never a broken page.
                        errorBuilder: (_, __, ___) => const Icon(
                          Icons.person,
                          size: 15,
                          color: Color(0xFF9A9A9A),
                        ),
                      ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildSkeleton() {
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Image skeleton
          Container(
            height: 300,
            color: Colors.grey.shade200,
            child: Center(
              child: CircularProgressIndicator(
                color: Theme.of(context).primaryColor,
              ),
            ),
          ),

          Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Title skeleton
                Container(
                  width: double.infinity,
                  height: 28,
                  decoration: BoxDecoration(
                    color: Colors.grey.shade200,
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
                const SizedBox(height: 8),
                Container(
                  width: 200,
                  height: 28,
                  decoration: BoxDecoration(
                    color: Colors.grey.shade200,
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
                const SizedBox(height: 24),

                // Date skeleton
                Row(
                  children: [
                    Container(
                      width: 20,
                      height: 20,
                      decoration: BoxDecoration(
                        color: Colors.grey.shade300,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Container(
                      width: 150,
                      height: 18,
                      decoration: BoxDecoration(
                        color: Colors.grey.shade200,
                        borderRadius: BorderRadius.circular(4),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),

                // Time skeleton
                Row(
                  children: [
                    Container(
                      width: 20,
                      height: 20,
                      decoration: BoxDecoration(
                        color: Colors.grey.shade300,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Container(
                      width: 120,
                      height: 18,
                      decoration: BoxDecoration(
                        color: Colors.grey.shade200,
                        borderRadius: BorderRadius.circular(4),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),

                // Location skeleton
                Row(
                  children: [
                    Container(
                      width: 20,
                      height: 20,
                      decoration: BoxDecoration(
                        color: Colors.grey.shade300,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Container(
                            width: double.infinity,
                            height: 18,
                            decoration: BoxDecoration(
                              color: Colors.grey.shade200,
                              borderRadius: BorderRadius.circular(4),
                            ),
                          ),
                          const SizedBox(height: 6),
                          Container(
                            width: 180,
                            height: 18,
                            decoration: BoxDecoration(
                              color: Colors.grey.shade200,
                              borderRadius: BorderRadius.circular(4),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 24),

                // Button skeletons
                Row(
                  children: [
                    Expanded(
                      child: Container(
                        height: 48,
                        decoration: BoxDecoration(
                          color: Colors.grey.shade200,
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Container(
                        height: 48,
                        decoration: BoxDecoration(
                          color: Colors.grey.shade200,
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),

          // Tab bar skeleton
          const SizedBox(height: 20),
          Container(
            height: 48,
            decoration: BoxDecoration(
              border: Border(
                bottom: BorderSide(color: Colors.grey.shade200, width: 1),
              ),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Container(
                    margin: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 12,
                    ),
                    height: 24,
                    decoration: BoxDecoration(
                      color: Colors.grey.shade200,
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
                ),
                Expanded(
                  child: Container(
                    margin: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 12,
                    ),
                    height: 24,
                    decoration: BoxDecoration(
                      color: Colors.grey.shade200,
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
                ),
                Expanded(
                  child: Container(
                    margin: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 12,
                    ),
                    height: 24,
                    decoration: BoxDecoration(
                      color: Colors.grey.shade200,
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
                ),
              ],
            ),
          ),

          // Content skeleton
          Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: List.generate(
                5,
                (index) => Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Container(
                    width: double.infinity,
                    height: 16,
                    decoration: BoxDecoration(
                      color: Colors.grey.shade200,
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildErrorState() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.error_outline, size: 80, color: Colors.grey.shade400),
            const SizedBox(height: 16),
            Text(
              _errorMessage ?? 'Failed to load event',
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w600,
                color: Colors.grey.shade700,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 24),
            ElevatedButton.icon(
              onPressed: () {
                setState(() {
                  _isLoadingEvent = true;
                  _errorMessage = null;
                });
                _fetchEventDetails();
              },
              icon: const Icon(Icons.refresh),
              label: const Text('Try Again'),
              style: ElevatedButton.styleFrom(
                padding: const EdgeInsets.symmetric(
                  horizontal: 24,
                  vertical: 12,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildEventContent(ThemeProvider theme) {
    final event = _fullEventData!;
    final eventId =
        event['id']?.toString() ?? widget.event?['id']?.toString() ?? '';
    final eventImages = _getEventImages(event);
    final eventTitle = event['title'] ?? 'Untitled Event';
    final eventDate = _formatEventDate(event);
    final eventTime = _formatEventTime(event);
    final eventLocation = event['location'] ?? 'Location TBA';
    // Raw HTML, not stripped. Both of these are authored in WordPress — the
    // description in an ACF editor, the entry details assembled with headings
    // and ticket boxes — and buildHtmlContent below is a full renderer with
    // styles for paragraphs, headings, lists and links. Running the tags off
    // first handed that renderer a single run of plain text, which is exactly
    // what it then drew: one paragraph, no breaks, no emphasis, no links.
    final eventDescription = event['description']?.toString() ?? '';
    final entryDetails = event['entry_details']?.toString() ?? '';
    final hasTickets = event['has_tickets'] == true;
    final ticketUrl = event['ticket_url'];
    // Which application forms this event has open, and the sub-line that
    // names them ("Show vehicles, clubs & traders"). Both come straight from
    // the event endpoint; an event with none sends an empty list.
    final applyOptions = ((event['apply_options'] as List?) ?? const [])
        .whereType<Map>()
        .where((o) => (o['url'] ?? '').toString().isNotEmpty)
        .toList();
    final applySub = (event['apply_sub'] ?? '').toString();
    final registrationRequired = event['registrationRequired'] == true;
    final eventUrl = event['event_url'] ?? '';

    // Socials
    final String instagram = event['instagram'] ?? '';
    final String facebook = event['facebook'] ?? '';

    // Map coordinates
    final double? latitude = double.tryParse(
      event['latitude']?.toString() ?? '',
    );
    final double? longitude = double.tryParse(
      event['longitude']?.toString() ?? '',
    );

    Widget buildHtmlContent(String? htmlContent, String emptyMessage) {
      // Emptiness is judged on the text, not the markup. An editor field left
      // blank rarely comes back as "" — it comes back as "<p></p>" or a stray
      // "&nbsp;", which is not empty and renders as a blank gap where the
      // "no description" line should be.
      if (htmlContent == null || _stripHtml(htmlContent).isEmpty) {
        return Text(
          emptyMessage,
          style: TextStyle(
            fontSize: 15,
            color: Colors.grey.shade700,
            height: 1.6,
          ),
        );
      }

      return Column(
        children: [
          Html(
            data: htmlContent,
            style: {
              "body": Style(
                margin: Margins.zero,
                padding: HtmlPaddings.zero,
                fontSize: FontSize(15),
                lineHeight: const LineHeight(1.6),
                color: Colors.grey.shade700,
              ),
              "p": Style(margin: Margins.only(bottom: 12)),
              "h1, h2, h3, h4, h5, h6": Style(
                margin: Margins.only(top: 16, bottom: 8),
                fontWeight: FontWeight.bold,
              ),
              "ul, ol": Style(margin: Margins.only(left: 16, bottom: 12)),
              "li": Style(margin: Margins.only(bottom: 4)),
              "a": Style(
                color: const Color(0xFFAE9159),
                textDecoration: TextDecoration.underline,
              ),
              "strong, b": Style(fontWeight: FontWeight.bold),
              "em, i": Style(fontStyle: FontStyle.italic),
            },
            onLinkTap: (url, attributes, element) async {
              if (url != null) {
                final uri = Uri.parse(url);
                if (await canLaunchUrl(uri)) {
                  await launchUrl(uri, mode: LaunchMode.externalApplication);
                }
              }
            },
          ),
          const SizedBox(height: 12),
          if (instagram.isNotEmpty && facebook.isNotEmpty) ...[
            // show divider
            const Divider(height: 1),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              // decoration: BoxDecoration(
              //   color: theme.primaryColor,
              //   borderRadius: BorderRadius.circular(6),
              // ),
              child: Row(
                children: [
                  Text(
                    'More Information',
                    style: TextStyle(
                      color: Colors.black87,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              mainAxisAlignment: MainAxisAlignment.start,
              children: [
                const SizedBox(width: 12),
                if (instagram.isNotEmpty)
                  GestureDetector(
                    onTap: () async {
                      final uri = Uri.parse(instagram);
                      if (await canLaunchUrl(uri)) {
                        await launchUrl(
                          uri,
                          mode: LaunchMode.externalApplication,
                        );
                      }
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: theme.primaryColor,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Row(
                        children: [
                          Text(
                            'Instagram',
                            style: TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                if (instagram.isNotEmpty && facebook.isNotEmpty)
                  const SizedBox(width: 6),
                if (facebook.isNotEmpty)
                  GestureDetector(
                    onTap: () async {
                      final uri = Uri.parse(facebook);
                      if (await canLaunchUrl(uri)) {
                        await launchUrl(
                          uri,
                          mode: LaunchMode.externalApplication,
                        );
                      }
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: theme.primaryColor,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Row(
                        children: [
                          Text(
                            'Facebook',
                            style: TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                const SizedBox(height: 20),
              ],
            ),
            const SizedBox(height: 12),
          ],
        ],
      );
    }

    return NestedScrollView(
      headerSliverBuilder: (context, innerBoxIsScrolled) {
        return [
          SliverToBoxAdapter(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Image Carousel with cached images
                SizedBox(
                  height: 300,
                  child: eventImages.isEmpty
                      ? Container(
                          color: Colors.grey.shade300,
                          child: Icon(
                            Icons.event,
                            size: 80,
                            color: Colors.grey.shade400,
                          ),
                        )
                      : Stack(
                          children: [
                            PageView.builder(
                              controller: _imageController,
                              onPageChanged: (index) {
                                setState(() => _currentImageIndex = index);
                              },
                              itemCount: eventImages.length,
                              itemBuilder: (context, index) {
                                return GestureDetector(
                                  // The header crops to fill; tapping shows
                                  // the whole picture, which on an event
                                  // poster is usually where the detail is.
                                  onTap: () => Navigator.of(context).push(
                                    MaterialPageRoute(
                                      fullscreenDialog: true,
                                      builder: (_) => ImageViewerScreen(
                                        images: eventImages,
                                        initialIndex: index,
                                      ),
                                    ),
                                  ),
                                  child: CachedNetworkImage(
                                    imageUrl: eventImages[index],
                                    fit: BoxFit.cover,
                                    placeholder: (context, url) => Container(
                                      color: Colors.grey.shade300,
                                      child: Center(
                                        child: CircularProgressIndicator(
                                          color: theme.primaryColor,
                                          strokeWidth: 2,
                                        ),
                                      ),
                                    ),
                                    errorWidget: (context, url, error) =>
                                        Container(
                                          color: Colors.grey.shade300,
                                          child: Icon(
                                            Icons.event,
                                            size: 80,
                                            color: Colors.grey.shade400,
                                          ),
                                        ),
                                  ),
                                );
                              },
                            ),
                            if (eventImages.length > 1)
                              Positioned(
                                bottom: 16,
                                left: 0,
                                right: 0,
                                child: Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: List.generate(
                                    eventImages.length,
                                    (index) => Container(
                                      margin: const EdgeInsets.symmetric(
                                        horizontal: 4,
                                      ),
                                      width: 8,
                                      height: 8,
                                      decoration: BoxDecoration(
                                        shape: BoxShape.circle,
                                        color: _currentImageIndex == index
                                            ? theme.primaryColor
                                            : Colors.white.withOpacity(0.6),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                ),

                // Event Details Section
                Padding(
                  // No bottom padding on a finished event: the banner below
                  // supplies its own, and 20 here plus the gap inside the
                  // column left it floating well clear of the content it is
                  // about.
                  padding: EdgeInsets.fromLTRB(
                    20,
                    20,
                    20,
                    _isPastEvent ? 0 : 20,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Event Title
                      Text(
                        eventTitle,
                        style: const TextStyle(
                          fontSize: 24,
                          fontWeight: FontWeight.w700,
                          color: Colors.black,
                          height: 1.3,
                        ),
                      ),
                      const SizedBox(height: 20),

                      // Date
                      Row(
                        children: [
                          Icon(
                            Icons.calendar_today_outlined,
                            size: 20,
                            color: theme.primaryColor,
                          ),
                          const SizedBox(width: 12),
                          Text(
                            eventDate,
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w500,
                              color: Colors.black87,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),

                      // Time
                      Row(
                        children: [
                          Icon(
                            Icons.access_time,
                            size: 20,
                            color: theme.primaryColor,
                          ),
                          const SizedBox(width: 12),
                          Text(
                            eventTime,
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w500,
                              color: Colors.black87,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),

                      // Location — tap for directions.
                      //
                      // Nothing to navigate to without either a point or an
                      // address, and a row that looks tappable and does
                      // nothing is worse than one that plainly is not.
                      InkWell(
                        borderRadius: BorderRadius.circular(8),
                        onTap:
                            (latitude != null && longitude != null) ||
                                eventLocation.toString().trim().isNotEmpty
                            ? () => showNavigateSheet(
                                context,
                                latitude: latitude,
                                longitude: longitude,
                                address: eventLocation.toString(),
                                title: eventTitle.toString(),
                              )
                            : null,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Icon(
                                Icons.location_on_outlined,
                                size: 20,
                                color: theme.primaryColor,
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Text(
                                  eventLocation,
                                  style: const TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w500,
                                    color: Colors.black87,
                                    height: 1.4,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              // Says what the tap does. "Directions" spelled
                              // out would wrap on a long address.
                              Icon(
                                Icons.directions_outlined,
                                size: 20,
                                color: theme.primaryColor,
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),

                      // Everything you can DO with an event goes once it is
                      // over. There is nothing left to register for, buy a
                      // ticket to or plan around, and a live-looking Buy
                      // Tickets button on last year's show is worse than no
                      // button at all. The banner below says so instead.
                      if (!_isPastEvent) ...[
                        if (registrationRequired)
                          SizedBox(
                            width: double.infinity,
                            child: ElevatedButton.icon(
                              onPressed: () {
                                print('Register Now');
                              },
                              style: ElevatedButton.styleFrom(
                                backgroundColor: Colors.grey.shade900,
                                foregroundColor: Colors.white,
                                padding: const EdgeInsets.symmetric(
                                  vertical: 14,
                                ),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(8),
                                ),
                              ),
                              icon: const Icon(Icons.person_add),
                              label: const Text(
                                'Register Now',
                                style: TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ),

                        const SizedBox(height: 12),

                        // Edit event button
                        // if (isEventOwner)
                        //   SizedBox(
                        //     width: double.infinity,
                        //     child: ElevatedButton.icon(
                        //       onPressed: () {
                        //         NavigationHelper.navigateTo(
                        //           context,
                        //           AddEventScreen(eventId: event['id'].toString()),
                        //         );
                        //       },
                        //       style: ElevatedButton.styleFrom(
                        //         backgroundColor: Colors.blueGrey.shade700,
                        //         foregroundColor: Colors.white,
                        //         padding: const EdgeInsets.symmetric(vertical: 14),
                        //         shape: RoundedRectangleBorder(
                        //           borderRadius: BorderRadius.circular(8),
                        //         ),
                        //       ),
                        //       icon: const Icon(Icons.edit),
                        //       label: const Text(
                        //         'Edit Event',
                        //         style: TextStyle(
                        //           fontSize: 16,
                        //           fontWeight: FontWeight.w600,
                        //         ),
                        //       ),
                        //     ),
                        //   ),

                        // The two primary actions, in the same order and
                        // with the same wording as the website's event page
                        // (tpl-event.php): gold tickets, then dark "Apply to
                        // Take Part".
                        if (hasTickets &&
                            ticketUrl != null &&
                            ticketUrl.isNotEmpty) ...[
                          _primaryCta(
                            background: theme.primaryColor,
                            icon: Icons.confirmation_number,
                            title: _openingTickets
                                ? 'Opening\u2026'
                                : 'Event Tickets',
                            subtitle: 'Admission & Experiences',
                            subtitleColor: Colors.white.withValues(alpha: 0.85),
                            busy: _openingTickets,
                            onTap: _openingTickets
                                ? null
                                : () => _openTickets(
                                    ticketUrl,
                                    eventTitle.toString(),
                                    coverImage: event['cover_photo']?['url']
                                        ?.toString(),
                                  ),
                          ),
                          const SizedBox(height: 12),
                        ],

                        if (applyOptions.isNotEmpty) ...[
                          _primaryCta(
                            background: const Color(0xFF14140F),
                            icon: Icons.directions_car,
                            title: 'Apply to Take Part',
                            subtitle: applySub,
                            subtitleColor: theme.primaryColor,
                            onTap: () => _openApply(applyOptions),
                          ),
                          const SizedBox(height: 12),
                        ],

                        _goingButton(theme),
                        const SizedBox(height: 12),

                        // Favorite and Share Buttons
                        Row(
                          children: [
                            Expanded(
                              child: ElevatedButton.icon(
                                onPressed: _isFavLoading
                                    ? null
                                    : _toggleFavorite,
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: theme.primaryColor,
                                  foregroundColor: Colors.white,
                                  padding: const EdgeInsets.symmetric(
                                    vertical: 14,
                                  ),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                ),
                                icon: _isFavLoading
                                    ? const SizedBox(
                                        width: 20,
                                        height: 20,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                          color: Colors.white,
                                        ),
                                      )
                                    : Icon(
                                        _isFavorite
                                            ? Icons.favorite
                                            : Icons.favorite_border,
                                      ),
                                label: const Text(
                                  'Favourite',
                                  style: TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 12),
                            if (eventUrl.isNotEmpty) ...[
                              Expanded(
                                child: ElevatedButton.icon(
                                  onPressed: () async {
                                    final uri = Uri.parse(eventUrl);
                                    if (await canLaunchUrl(uri)) {
                                      await launchUrl(
                                        uri,
                                        mode: LaunchMode.externalApplication,
                                      );
                                    }
                                  },
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: theme.primaryColor,
                                    foregroundColor: Colors.white,
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 14,
                                    ),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                  ),
                                  icon: const Icon(Icons.laptop),
                                  label: const Text(
                                    'Event Website',
                                    style: TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                              ),
                            ] else
                              Expanded(
                                child: ElevatedButton.icon(
                                  onPressed: () async {
                                    final eventUrl =
                                        'https://app.mydrivelife.com/event/$eventId?ref=share';
                                    final shareText =
                                        'Check out this event: $eventTitle\n$eventLocation\n$eventDate at $eventTime\n\n$eventUrl';
                                    await Share.share(
                                      shareText,
                                      subject: eventTitle,
                                    );
                                  },
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: theme.primaryColor,
                                    foregroundColor: Colors.white,
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 14,
                                    ),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                  ),
                                  icon: const Icon(Icons.share),
                                  label: const Text(
                                    'Share',
                                    style: TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),

                // Outside the padding on purpose: edge to edge, the way a
                // status stripe reads, rather than a card floating in the
                // middle of the page.
                if (_isPastEvent) ...[
                  _buildFinishedBanner(),
                  // Clear of the tab bar, which would otherwise sit directly
                  // against the black and read as part of it.
                  const SizedBox(height: 16),
                ],

                // Tab Bar
                Container(
                  decoration: BoxDecoration(
                    border: Border(
                      bottom: BorderSide(
                        // The rule under the tab strip. shade200 is
                        // chosen against white and draws as a bright
                        // line on a dark page.
                        color: Theme.of(context).dividerColor,
                        width: 1,
                      ),
                    ),
                  ),
                  child: TabBar(
                    controller: _tabController,
                    indicatorColor: theme.primaryColor,
                    indicatorWeight: 2,
                    labelColor: theme.primaryColor,
                    unselectedLabelColor: Colors.grey.shade600,
                    labelStyle: const TextStyle(
                      fontWeight: FontWeight.w600,
                      fontSize: 16,
                    ),
                    tabs: [for (final tab in _tabs) Tab(text: tab.label)],
                  ),
                ),
              ],
            ),
          ),
        ];
      },
      body: TabBarView(
        controller: _tabController,
        children: [
          for (final tab in _tabs)
            switch (tab) {
              _EventTab.details => SingleChildScrollView(
                padding: const EdgeInsets.all(20),
                child: buildHtmlContent(
                  eventDescription,
                  'No description available.',
                ),
              ),

              _EventTab.tickets => SingleChildScrollView(
                padding: const EdgeInsets.all(20),
                child: buildHtmlContent(
                  entryDetails,
                  hasTickets
                      ? 'Tickets are available for this event.'
                      : 'This is a free event. No tickets required.',
                ),
              ),

              // Once an event is over, what matters is everything that was
              // shot there — one pool, the same merged view the gallery page
              // shows, rather than a list of separate uploads to open one by
              // one. A live event still lists its galleries, where the point
              // is contributing to the right one.
              // The gallery screen itself, minus its chrome — so this is the
              // same layout as opening the group from the Photos tab, tag
              // strip and contributor count included, rather than a second
              // grid that looks nearly like it.
              _EventTab.media =>
                _isPastEvent
                    ? GalleryViewScreen(
                        entityId: eventId,
                        entityType: 'event',
                        entityTitle: eventTitle.toString(),
                        embedded: true,
                        // Nothing to add to or curate on an event that is over
                        // — this tab is the record of it.
                        readOnly: true,
                      )
                    : EntityGalleriesTab(
                        entityId: eventId,
                        primaryColor: theme.primaryColor,
                      ),
            },
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Provider.of<ThemeProvider>(context);

    return Scaffold(
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      appBar: AppBar(
        backgroundColor: Theme.of(context).scaffoldBackgroundColor,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios, color: Colors.black),
          onPressed: () => Navigator.pop(context),
        ),
        title: Image.asset('assets/logo-dark.png', height: 18),
        centerTitle: true,
        actions: [
          // IconButton(
          //   icon: SvgPicture.asset(
          //     'assets/app-icons/header-search.svg',
          //     width: 20,
          //     height: 20,
          //     colorFilter: const ColorFilter.mode(Colors.black, BlendMode.srcIn),
          //   ),
          //   onPressed: () {},
          // ),
          IconButton(
            icon: const Icon(Icons.share, color: Colors.black),
            onPressed: () {
              Share.share(
                'Check out this event: ${_fullEventData?['title'] ?? 'Untitled Event'}\n\n'
                'https://app.mydrivelife.com/event/${_fullEventData?['id'] ?? ''}',
              );
            },
          ),
          const SizedBox(width: 8), // right-edge breathing room
        ],
      ),
      body: _isLoadingEvent
          ? _buildSkeleton()
          : _errorMessage != null
          ? _buildErrorState()
          : _buildEventContent(theme),
    );
  }
}
