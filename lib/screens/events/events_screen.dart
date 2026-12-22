import 'package:drivelife/utils/image_decode.dart';
import 'package:drivelife/screens/events/events_manager_web.dart';
import 'package:drivelife/screens/events/open_event_overview.dart';
import 'package:drivelife/providers/account_provider.dart';
import 'package:drivelife/providers/location_access_provider.dart';
import 'package:drivelife/screens/account-settings/app_permissions_screen.dart';
import 'package:drivelife/screens/events/order_ticket_view.dart';
import 'package:drivelife/utils/date.dart';
import 'package:drivelife/utils/navigation_helper.dart';
import 'package:drivelife/widgets/events/event_search_results.dart';
import 'package:drivelife/widgets/events/featured_events.dart';
import 'package:drivelife/widgets/events/my_events.dart';
import 'package:drivelife/widgets/events/my_tickets.dart';
import 'package:flutter/material.dart';
import 'package:drivelife/widgets/nav/dl_haptics.dart';
import 'package:geolocator/geolocator.dart';
import 'package:provider/provider.dart';
import 'package:drivelife/providers/theme_provider.dart';
import 'package:drivelife/api/events_api.dart';
import 'package:drivelife/widgets/events/filter_bottom_sheet.dart';
import 'package:drivelife/widgets/nav/chrome_visibility.dart';
import 'package:drivelife/widgets/nav/floating_chrome_header.dart';
import 'dart:async';
import 'package:intl/intl.dart';
import 'package:google_places_flutter/google_places_flutter.dart';

class EventsScreen extends StatefulWidget {
  /// Told which way this screen is scrolling, so the shell can slide its
  /// bottom bar out of the way. Null when nothing is listening.
  final ChromeVisibility? chrome;

  /// The shell's header and section tabs, drawn INSIDE this screen's own
  /// scroll view rather than above it.
  ///
  /// Same arrangement as Places and the feed: the scroll moves the
  /// header, so there is no animation to run and no layout above the
  /// content to resize. A collapsing widget above a scroll view changes
  /// the viewport's height on every frame, and a viewport that resizes
  /// mid-drag has to keep correcting its own offset.
  final Widget? header;

  /// How tall [header] is. A sliver header declares its extent up front.
  final double headerHeight;

  const EventsScreen({
    super.key,
    this.chrome,
    this.header,
    this.headerHeight = 0,
  });

  @override
  State<EventsScreen> createState() => _EventsScreenState();
}

class _EventsScreenState extends State<EventsScreen>
        // TickerProvider, not SingleTicker: the tab controller wants one
        // ticker and the floating chrome header wants another.
        with
        TickerProviderStateMixin,
        AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  late TabController _tabController;
  final PageController _bannerController = PageController();

  final TextEditingController _customLocationController =
      TextEditingController();
  double? _customLat;
  double? _customLng;
  String? _customLocationName;

  // Search
  final TextEditingController _searchController = TextEditingController();
  Timer? _searchDebounce;
  bool _isSearching = false;
  List<Map<String, dynamic>> _searchResults = [];

  int _currentBannerIndex = 0;

  // Filters
  String? _selectedDate = 'anytime'; // Changed default
  List<String> _selectedCategories = [];

  /// National by default. Near-me opened on an empty list for anybody
  /// outside a city, and on nothing at all until the permission prompt
  /// was answered.
  String? _selectedLocation = _defaultLocation;

  /// Where the screen starts. Named so the fallback below can differ
  /// from it again without the two silently agreeing.
  static const String _defaultLocation = 'national';

  DateTime? _customDateFrom;
  DateTime? _customDateTo;

  // Events data
  List<Map<String, dynamic>> _upcomingEvents = [];
  List<Map<String, dynamic>> _featuredEvents = [];
  List<Map<String, dynamic>> _likedEvents = [];
  List<Map<String, dynamic>> _categories = [];

  List<Map<String, dynamic>> _activeTickets = [];
  List<Map<String, dynamic>> _pastTickets = [];
  bool _showPastTickets = false;
  bool _isLoadingTickets = false;
  String? _ticketsError;

  // Pagination
  int _currentPage = 1;
  int _totalPages = 1;
  bool _isLoading = false;
  bool _hasMore = true;
  bool _showLocationBanner = false;

  // Debounce timer
  Timer? _scrollDebounce;

  int? _currentUserId; // NEW: Track current user ID for profile events

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 3, vsync: this);
    attachTabHaptics(_tabController);

    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;

      final accountManager = Provider.of<AccountManager>(
        context,
        listen: false,
      );
      _currentUserId = accountManager.activeUser?.id;

      final locationProvider = context.read<LocationAccessProvider>();

      // If the check hasn't run yet, wait for it. Otherwise read cached result.
      if (!locationProvider.isResolved) {
        await locationProvider.refresh();
      }

      if (!mounted) return;

      final hasAccess = locationProvider.hasAccess;
      setState(() {
        _showLocationBanner = !hasAccess;
        // The same answer twice today, for two different reasons: it
        // is the default, and with no permission there is no "here" to
        // measure from. Written as two expressions so changing the
        // default does not silently change the no-permission case.
        _selectedLocation = hasAccess ? _defaultLocation : 'national';
      });

      _fetchFeaturedEvents();
      _fetchCategories();
      _fetchEvents(refresh: true);
      _fetchProfileEvents();
      _fetchUserTickets();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // ✅ Only check if we're actually coming back from account switch
    final accountManager = Provider.of<AccountManager>(context, listen: false);
    final newUserId = accountManager.activeUser?.id;

    if (newUserId != null && newUserId != _currentUserId) {
      _currentUserId = newUserId;
      _fetchProfileEvents();
      _fetchUserTickets();
    }
  }

  @override
  void dispose() {
    _tabController.dispose();
    _bannerController.dispose();
    _scrollDebounce?.cancel();
    _customLocationController.dispose();
    _searchController.dispose();
    _searchDebounce?.cancel();
    super.dispose();
  }

  /// Load the next page when the list nears its end.
  ///
  /// Driven by scroll notifications rather than by a ScrollController.
  /// Inside a NestedScrollView the list that is actually moving belongs
  /// to the inner scroll view, which this screen does not own a
  /// controller for — and attaching one would stop the outer header
  /// responding to the same gesture.
  void _maybeLoadMore(ScrollMetrics metrics) {
    if (_scrollDebounce?.isActive ?? false) _scrollDebounce!.cancel();

    _scrollDebounce = Timer(const Duration(milliseconds: 200), () {
      if (!mounted) return;

      if (metrics.pixels >= metrics.maxScrollExtent - 500 &&
          !_isLoading &&
          _hasMore &&
          _tabController.index == 0) {
        _fetchEvents();
      }
    });
  }

  void _clearCustomLocation() {
    setState(() {
      _customLocationController.clear();
      _customLocationName = null;
      _customLat = null;
      _customLng = null;
    });
  }

  void _onSearchChanged(String query) {
    if (_searchDebounce?.isActive ?? false) _searchDebounce!.cancel();

    if (query.trim().isEmpty) {
      setState(() {
        _isSearching = false;
        _searchResults.clear();
      });
      return;
    }

    _searchDebounce = Timer(const Duration(milliseconds: 500), () {
      _performSearch(query);
    });
  }

  void _clearSearch() {
    _searchController.clear();
    setState(() {
      _isSearching = false;
      _searchResults.clear();
    });
  }

  void _onFilterChanged() {
    _fetchEvents(refresh: true);
  }

  Future<void> _performSearch(String query) async {
    if (query.trim().isEmpty) return;

    setState(() => _isSearching = true);

    try {
      final results = await EventsAPI.discoverSearch(
        search: query,
        type: 'events',
        page: 1,
        perPage: 20,
      );

      if (results != null && mounted) {
        if (results['success'] != true) {
          setState(() {
            _searchResults = [];
            _isSearching = false;
          });
          return;
        }

        setState(() {
          _searchResults =
              (results['events']?['data'] as List<dynamic>?)
                  ?.cast<Map<String, dynamic>>() ??
              [];
          _isSearching = false;
        });
      } else {
        if (mounted) {
          setState(() {
            _searchResults = [];
            _isSearching = false;
          });
        }
      }
    } catch (e) {
      print('Error searching: $e');
      if (mounted) {
        setState(() {
          _searchResults = [];
          _isSearching = false;
        });
      }
    }
  }

  Future<void> _fetchCategories() async {
    try {
      final categories = await EventsAPI.getEventCategories();

      if (categories != null && mounted) {
        setState(() {
          _categories = categories;
        });
      }
    } catch (e) {
      print('Error fetching categories: $e');
    }
  }

  Future<void> _fetchEvents({bool refresh = false}) async {
    if (_isLoading) return;

    setState(() => _isLoading = true);

    if (refresh) {
      _currentPage = 1;
      _upcomingEvents.clear();
      _hasMore = true;
    }

    try {
      // Join multiple categories with comma for API
      final categoryFilter = _selectedCategories.isNotEmpty
          ? _selectedCategories.join(',')
          : null;

      final response = await EventsAPI.getEvents(
        page: _currentPage,
        limit: 10,
        category: categoryFilter,
        location: _selectedLocation,
        dateFilter: _selectedDate,
        customDateFrom: _selectedDate == 'custom'
            ? _customDateFrom
            : null, // NEW
        customDateTo: _selectedDate == 'custom' ? _customDateTo : null, // NEW
        customLocation: _selectedLocation == 'custom'
            ? _customLocationName
            : null, // NEW
        customLat: _selectedLocation == 'custom' ? _customLat : null, // NEW
        customLng: _selectedLocation == 'custom' ? _customLng : null, // NEW
      );
      if (response != null && mounted) {
        final List<dynamic> events = response['data'] ?? [];
        final totalPages = response['total_pages'] ?? 1;
        final currentPage = response['current_page'] ?? 1;

        setState(() {
          if (refresh) {
            _upcomingEvents = events.cast<Map<String, dynamic>>();
          } else {
            _upcomingEvents.addAll(events.cast<Map<String, dynamic>>());
          }

          _totalPages = totalPages;
          _currentPage = currentPage + 1; // Increment for next fetch
          _hasMore = events.isNotEmpty && events.length >= 10;
          _isLoading = false;
        });
      } else {
        if (mounted) setState(() => _isLoading = false);
      }
    } catch (e) {
      print('Error fetching events: $e');
      if (mounted) setState(() => _isLoading = false);
    }
  }

  /// True when the carousel is showing live events because nothing is
  /// currently featured — the strip is then labelled honestly rather than
  /// passing them off as hand-picked.
  bool _featuredIsFallback = false;

  Future<void> _fetchFeaturedEvents() async {
    try {
      final response = await EventsAPI.getFeaturedEvents();

      var events = <Map<String, dynamic>>[];
      if (response != null && response['success'] == true) {
        events =
            (response['data'] as List<dynamic>?)
                ?.cast<Map<String, dynamic>>() ??
            [];
      }

      // Nothing featured — the carousel is a fixed 240pt box, so an empty list
      // rendered as a white gap. Fill it with real events instead of leaving a
      // hole, and only hide the section if there is genuinely nothing to show.
      var isFallback = false;
      if (events.isEmpty) {
        events = await _fetchFallbackFeatured();
        isFallback = events.isNotEmpty;
      }

      if (!mounted) return;
      setState(() {
        _featuredEvents = events;
        _featuredIsFallback = isFallback;
      });
    } catch (e) {
      print('Error fetching featured events: $e');
    }
  }

  /// Live events to stand in for an empty featured list.
  ///
  /// Widens the net rather than asking once: nearest first, then further out,
  /// then nationally. Someone outside the UK and US — testing from Canada, say
  /// — has nothing within 25 miles, so a single near-me call would leave the
  /// gap exactly where it is.
  Future<List<Map<String, dynamic>>> _fetchFallbackFeatured() async {
    const searches = ['near-me', '50-miles', '100-miles', 'national'];

    for (final location in searches) {
      try {
        final response = await EventsAPI.getEvents(
          page: 1,
          limit: 5,
          location: location,
          dateFilter: 'anytime',
        );

        final events =
            (response?['data'] as List<dynamic>?)
                ?.cast<Map<String, dynamic>>() ??
            [];

        if (events.isNotEmpty) {
          // Trending rows already carry title / thumbnail / start_date /
          // location, which is exactly what the carousel reads — no mapping.
          return events.take(5).toList();
        }
      } catch (e) {
        print('Featured fallback ($location) failed: $e');
      }
    }

    return [];
  }

  Future<void> _fetchProfileEvents() async {
    try {
      final accountManager = Provider.of<AccountManager>(
        context,
        listen: false,
      );
      final user = accountManager.activeUser;

      if (user == null) return;

      final response = await EventsAPI.getProfileEvents(
        userId: user.id.toString(),
      );

      if (response != null && response['success'] == true && mounted) {
        final events = response['events'];
        setState(() {
          _likedEvents =
              (events['saved_events'] as List<dynamic>?)
                  ?.cast<Map<String, dynamic>>() ??
              [];
        });
      }
    } catch (e) {
      print('Error fetching profile events: $e');
    }
  }

  Future<void> _fetchUserTickets() async {
    if (!mounted) return;

    setState(() {
      _isLoadingTickets = true;
      _ticketsError = null;
    });

    try {
      final response = await EventsAPI.getMyEventTickets();
      if (!mounted) return;

      if (response != null && response['success'] == true) {
        final data = response['data'] as Map<String, dynamic>?;

        final active = (data?['active'] as List<dynamic>? ?? [])
            .cast<Map<String, dynamic>>();
        final past = (data?['past'] as List<dynamic>? ?? [])
            .cast<Map<String, dynamic>>();

        print(past);

        setState(() {
          _activeTickets = active;
          _pastTickets = past;
          _isLoadingTickets = false;
        });
      } else {
        setState(() {
          _ticketsError = 'Failed to load tickets';
          _isLoadingTickets = false;
        });
      }
    } catch (e) {
      if (!mounted) return;

      setState(() {
        _ticketsError = e.toString();
        _isLoadingTickets = false;
      });

      print('❌ Error fetching user tickets: $e');
    }
  }

  Future<void> _toggleEventLike(String eventId, int index) async {
    final event = _upcomingEvents[index];

    final site = event['site'] ?? 'GB';

    final isLiked = event['is_liked'] ?? false;

    // Optimistic update
    setState(() {
      _upcomingEvents[index]['is_liked'] = !isLiked;
    });

    final success = await EventsAPI.toggleEventLike(
      eventId: eventId,
      site: site,
    );

    if (!success && mounted) {
      // Revert on failure
      setState(() {
        _upcomingEvents[index]['is_liked'] =
            !_upcomingEvents[index]['is_liked'];
      });

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Failed to update event'),
          backgroundColor: Colors.red,
        ),
      );
    }
  }

  Future<void> _selectCustomDate(
    BuildContext context,
    bool isFromDate,
    StateSetter setModalState,
  ) async {
    final initialDate = isFromDate
        ? (_customDateFrom ?? DateTime.now())
        : (_customDateTo ?? DateTime.now());

    final picked = await showDatePicker(
      context: context,
      initialDate: initialDate,
      firstDate: DateTime.now(),
      lastDate: DateTime.now().add(const Duration(days: 365)),
    );

    if (picked != null) {
      setState(() {
        if (isFromDate) {
          _customDateFrom = picked;
          // Auto-set end date to 1 week later
          _customDateTo = picked.add(const Duration(days: 7));
        } else {
          _customDateTo = picked;
        }
      });

      // Update the modal immediately
      setModalState(() {});
    }
  }

  void _showDateFilter(ThemeProvider theme) {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (context) => StatefulBuilder(
        // NEW: Wrap with StatefulBuilder
        builder: (context, setModalState) => FilterBottomSheet(
          title: 'Filter by Date',
          multiSelect: false,
          options: [
            FilterOption(label: 'Anytime', value: 'anytime'),
            FilterOption(label: 'Today', value: 'today'),
            FilterOption(label: 'Tomorrow', value: 'tomorrow'),
            FilterOption(label: 'This Weekend', value: 'this-weekend'),
            FilterOption(label: 'Custom', value: 'custom'),
          ],
          selectedValues: _selectedDate != null
              ? [_selectedDate!]
              : ['anytime'],
          customWidget: Column(
            children: [
              const Text(
                'Select Date Range',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: InkWell(
                      onTap: () => _selectCustomDate(
                        context,
                        true,
                        setModalState,
                      ), // Pass setModalState
                      child: Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          border: Border.all(color: Colors.grey.shade300),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'From',
                              style: TextStyle(
                                fontSize: 12,
                                color: Colors.grey.shade600,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              _customDateFrom != null
                                  ? DateFormat(
                                      'MMM dd, yyyy',
                                    ).format(_customDateFrom!)
                                  : 'Select date',
                              style: const TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: InkWell(
                      onTap: () => _selectCustomDate(
                        context,
                        false,
                        setModalState,
                      ), // Pass setModalState
                      child: Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          border: Border.all(color: Colors.grey.shade300),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'To',
                              style: TextStyle(
                                fontSize: 12,
                                color: Colors.grey.shade600,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              _customDateTo != null
                                  ? DateFormat(
                                      'MMM dd, yyyy',
                                    ).format(_customDateTo!)
                                  : 'Select date',
                              style: const TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
          onApply: (selected) {
            setState(() {
              _selectedDate = selected.isNotEmpty ? selected.first : 'anytime';
            });
            _onFilterChanged();
          },
        ),
      ),
    );
  }

  void _showCategoryFilter(ThemeProvider theme) {
    final options = _categories.map((cat) {
      return FilterOption(label: cat['name'], value: cat['id'].toString());
    }).toList();

    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (context) => FilterBottomSheet(
        title: 'Filter by Category',
        multiSelect: true,
        options: options,
        selectedValues: _selectedCategories,
        onApply: (selected) {
          setState(() {
            _selectedCategories = selected;
          });
          _onFilterChanged();
        },
      ),
    );
  }

  void _showLocationFilter(ThemeProvider theme) {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (context) => Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.of(context).viewInsets.bottom,
        ),
        child: FilterBottomSheet(
          title: 'Filter by Location',
          multiSelect: false,
          options: [
            FilterOption(label: 'National', value: 'national'),
            FilterOption(label: 'Near me', value: 'near-me'),
            FilterOption(label: '50 Miles', value: '50-miles'),
            FilterOption(label: '100 Miles', value: '100-miles'),
            FilterOption(label: 'Custom', value: 'custom'),
          ],
          selectedValues: _selectedLocation != null
              ? [_selectedLocation!]
              : ['national'],
          customWidget: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _buildGooglePlacesInput(), // NEW: Use Google Places widget
              const SizedBox(height: 8),
              if (_customLocationName != null &&
                  _customLocationName!.isNotEmpty)
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: Colors.green.shade50,
                    borderRadius: BorderRadius.circular(4),
                    border: Border.all(color: Colors.green.shade200),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.check_circle,
                        color: Colors.green.shade700,
                        size: 16,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Location selected: $_customLocationName',
                          style: TextStyle(
                            fontSize: 12,
                            color: Colors.green.shade700,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                    ],
                  ),
                )
              else
                Text(
                  'Search for a city, postcode, or address',
                  style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
                ),
            ],
          ),
          onApply: (selected) async {
            final newLocation = selected.isNotEmpty
                ? selected.first
                : 'national';
            final needsLocationAccess = [
              'near-me',
              '50-miles',
              '100-miles',
            ].contains(newLocation);

            // Re-check permissions/services if user picks a location-based option
            if (needsLocationAccess) {
              // Re-check (handles "user enabled it in Settings between visits")
              final hasAccess = await context
                  .read<LocationAccessProvider>()
                  .refresh();
              if (!mounted) return;

              if (!hasAccess) {
                setState(() => _showLocationBanner = true);
                // Show a snackbar so the user knows why their pick didn't stick
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: const Text(
                      'Location access is needed for this filter. Falling back to National.',
                    ),
                    action: SnackBarAction(
                      label: 'Settings',
                      onPressed: () => Geolocator.openLocationSettings(),
                    ),
                  ),
                );
                // Force the selection to National since the chosen one won't work
                setState(() => _selectedLocation = 'national');
                _onFilterChanged();
                return;
              } else {
                setState(() => _showLocationBanner = false);
              }
            }

            setState(() {
              _selectedLocation = newLocation;
              if (_selectedLocation != 'custom') {
                _clearCustomLocation();
              }
            });
            _onFilterChanged();
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final theme = Provider.of<ThemeProvider>(context);

    return Scaffold(
      backgroundColor: Colors.white,
      body: NotificationListener<ScrollNotification>(
        onNotification: (notification) {
          // Vertical only: a carousel inside an event card would
          // otherwise page the screen sideways into loading more.
          if (notification.metrics.axis != Axis.vertical) return false;

          widget.chrome?.handle(notification);
          _maybeLoadMore(notification.metrics);
          return false;
        },
        child: NestedScrollView(
          // The chrome, the search box and the tab bar are all slivers in
          // the OUTER scroll view, which is what lets them move with the
          // finger. They used to be fixed rows in a Column above a
          // TabBarView, so the header sat there however far you read.
          headerSliverBuilder: (context, _) => [
            // Floating, not pinned: it leaves as you read on and comes
            // back the moment you scroll up, without having to reach the
            // top. Matches the feed and Places.
            if (widget.header != null && widget.headerHeight > 0)
              SliverPersistentHeader(
                floating: true,
                delegate: FloatingChromeHeader(
                  height: widget.headerHeight,
                  vsync: this,
                  child: widget.header!,
                ),
              ),

            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: TextField(
                  controller: _searchController,
                  onChanged: _onSearchChanged,
                  decoration: InputDecoration(
                    hintText: 'Search events',
                    hintStyle: TextStyle(color: Colors.grey.shade400),
                    prefixIcon: Icon(Icons.search, color: Colors.grey.shade400),
                    suffixIcon: _searchController.text.isNotEmpty
                        ? IconButton(
                            icon: Icon(
                              Icons.clear,
                              color: Colors.grey.shade400,
                            ),
                            onPressed: _clearSearch,
                          )
                        : null,
                    filled: true,
                    fillColor: Colors.grey.shade100,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide.none,
                    ),
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 12,
                    ),
                  ),
                ),
              ),
            ),

            // Pins. This one IS navigation — losing it mid-list would
            // mean scrolling back to the top to change tab.
            if (_searchController.text.isEmpty)
              SliverPersistentHeader(
                pinned: true,
                delegate: _EventsTabBar(
                  child: Container(
                    decoration: BoxDecoration(
                      border: Border(
                        bottom: BorderSide(
                          color: Colors.grey.shade200,
                          width: 1,
                        ),
                      ),
                    ),
                    child: TabBar(
                      controller: _tabController,
                      indicatorSize: TabBarIndicatorSize.tab,
                      indicatorColor: theme.primaryColor,
                      indicatorWeight: 3,
                      labelColor: theme.primaryColor,
                      unselectedLabelColor: theme.subtextColor,
                      labelStyle: const TextStyle(
                        fontWeight: FontWeight.w600,
                        fontSize: 14,
                      ),
                      isScrollable: false,
                      tabs: const [
                        Tab(
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.event, size: 16),
                              SizedBox(width: 4),
                              Text('Upcoming'),
                            ],
                          ),
                        ),
                        Tab(
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.favorite_border, size: 16),
                              SizedBox(width: 4),
                              Text('My Events'),
                            ],
                          ),
                        ),
                        Tab(
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.confirmation_number_outlined,
                                size: 16,
                              ),
                              SizedBox(width: 4),
                              Text('Tickets'),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],

          // The body of a NestedScrollView is what scrolls under the
          // headers above. No Expanded here: the NestedScrollView gives
          // it the remaining height itself.
          body: _searchController.text.isNotEmpty
              ? _buildSearchResults(theme)
              : TabBarView(
                  controller: _tabController,
                  children: [
                    _buildUpcomingEventsTab(theme),
                    _buildMyEventsTab(),
                    _buildMyTicketsTab(),
                  ],
                ),
        ),
      ),
    );
  }

  // Google Places Autocomplete Input
  Widget _buildGooglePlacesInput() {
    return GooglePlaceAutoCompleteTextField(
      textEditingController: _customLocationController,
      googleAPIKey: "AIzaSyDqDMSFVfl-tOgqaj4ZqA5I3HnobrIK6jg",
      inputDecoration: InputDecoration(
        hintText: 'Enter Location',
        prefixIcon: const Icon(Icons.location_on),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 16,
          vertical: 12,
        ),
      ),
      debounceTime: 400,
      countries: const [
        "gb",
        "us",
      ], // Restrict to specific countries if needed, or remove for worldwide
      isLatLngRequired: true,
      getPlaceDetailWithLatLng: (prediction) {
        setState(() {
          _customLocationName = prediction.description ?? '';
          _customLat = double.tryParse(prediction.lat ?? '');
          _customLng = double.tryParse(prediction.lng ?? '');
        });
      },
      itemClick: (prediction) {
        _customLocationController.text = prediction.description ?? '';
        _customLocationController.selection = TextSelection.fromPosition(
          TextPosition(offset: prediction.description?.length ?? 0),
        );
      },
      seperatedBuilder: const Divider(),
      containerHorizontalPadding: 0,
      itemBuilder: (context, index, prediction) {
        return Container(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              const Icon(Icons.location_on, color: Colors.grey, size: 20),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  prediction.description ?? '',
                  style: const TextStyle(fontSize: 14),
                ),
              ),
            ],
          ),
        );
      },
      isCrossBtnShown: true,
    );
  }

  // Widget for rendering search results
  Widget _buildSearchResults(ThemeProvider theme) {
    return SearchResultsContent(
      isSearching: _isSearching,
      searchResults: _searchResults,
      primaryColor: theme.primaryColor,
      onEventTap: (event) {
        Navigator.pushNamed(
          context,
          '/event-detail',
          arguments: {'event': event},
        );
      },
      formatEventDate: (date) {
        return DateHelpers.formatEventDate(date);
      },
      formatEventTime: (startDate, endDate) {
        if (startDate == null || endDate == null) return null;
        return DateHelpers.formatEventTime(startDate, endDate);
      },
    );
  }

  Future<void> _refreshEvents() async {
    await _fetchEvents(refresh: true);
    await _fetchFeaturedEvents();
  }

  // Upcoming Events Tab
  Widget _buildUpcomingEventsTab(ThemeProvider theme) {
    return RefreshIndicator(
      color: theme.primaryColor,
      onRefresh: () => _refreshEvents(),
      child: ListView(
        // No controller. Inside a NestedScrollView the inner list has
        // to use the PrimaryScrollController it is given, or the outer
        // header never sees the gesture and will not collapse.
        padding: EdgeInsets.zero,
        children: [
          if (_showLocationBanner) ...[
            LocationBanner(
              onUpdate: () {
                setState(() => _showLocationBanner = false);
                NavigationHelper.navigateTo(
                  context,
                  const AppPermissionsScreen(),
                );
              },
            ),
            const SizedBox(height: 16),
          ],

          // The whole strip is conditional. It used to read
          // `if (_featuredEvents.isNotEmpty)` immediately followed by a
          // commented-out Container — so the guard attached to the SizedBox
          // below it and the carousel rendered unconditionally. Being a fixed
          // 240pt box, an empty list drew 240pt of white nothing.
          if (_featuredEvents.isNotEmpty) ...[
            // Attribution bar
            // Container(
            //   width: double.infinity,
            //   color: Colors.black,
            //   padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 16),
            //   child: Row(
            //     mainAxisAlignment: MainAxisAlignment.center,
            //     crossAxisAlignment: CrossAxisAlignment.center,
            //     children: [
            //       const Padding(
            //         padding: EdgeInsets.only(bottom: 2), // tiny baseline nudge
            //         child: Text(
            //           'Powered by ',
            //           style: TextStyle(
            //             color: Colors.white,
            //             fontSize: 12,
            //             fontWeight: FontWeight.w500,
            //           ),
            //         ),
            //       ),
            //       SvgPicture.asset('assets/app-icons/ce-logo.svg', height: 22),
            //     ],
            //   ),
            // ),
            const SizedBox(height: 12),

            // Says what these actually are. Passing nearby events off as
            // "featured" would be a small lie the user can see through the
            // moment they recognise a local listing.
            if (_featuredIsFallback)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                child: Text(
                  'Happening near you',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: theme.textColor,
                  ),
                ),
              ),

            FeaturedEventsCarousel(
              featuredEvents: _featuredEvents,
              pageController: _bannerController,
              currentPage: _currentBannerIndex,
              onPageChanged: (index) {
                setState(() => _currentBannerIndex = index);
              },
              onEventTap: (event) {
                Navigator.pushNamed(
                  context,
                  '/event-detail',
                  arguments: {'event': event},
                );
              },
              primaryColor: theme.primaryColor,
              formatEventDate: (date) => DateHelpers.formatEventDate(date),
            ),

            const SizedBox(height: 16),
          ],

          // Filter Row
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              children: [
                Expanded(
                  child: _buildFilterButton(
                    'Date',
                    _selectedDate == 'anytime'
                        ? 'Anytime'
                        : _selectedDate == 'today'
                        ? 'Today'
                        : _selectedDate == 'tomorrow'
                        ? 'Tomorrow'
                        : _selectedDate == 'this-weekend'
                        ? 'This Weekend'
                        : 'Custom',
                    () => _showDateFilter(theme),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _buildFilterButton(
                    'Category',
                    _selectedCategories.isEmpty
                        ? 'All'
                        : '${_selectedCategories.length} selected',
                    () => _showCategoryFilter(theme),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _buildFilterButton(
                    'Location',
                    _selectedLocation == 'national'
                        ? 'National'
                        : _selectedLocation == 'near-me'
                        ? 'Near me'
                        : _selectedLocation == '50-miles'
                        ? '50 Miles'
                        : _selectedLocation == '100-miles'
                        ? '100 Miles'
                        : 'Custom',
                    () => _showLocationFilter(theme),
                  ),
                ),
              ],
            ),
          ),

          const SizedBox(height: 20),

          // Event List
          if (_upcomingEvents.isEmpty && !_isLoading)
            const Padding(
              padding: EdgeInsets.all(32),
              child: Center(
                child: Text(
                  'No events found',
                  style: TextStyle(fontSize: 16, color: Colors.grey),
                ),
              ),
            )
          else
            ..._upcomingEvents.asMap().entries.map((entry) {
              final index = entry.key;
              final event = entry.value;
              return _buildEventCard(event, index, theme);
            }),

          // Loading indicator
          if (_isLoading)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 24),
              child: Center(
                child: CircularProgressIndicator(
                  color: theme.primaryColor,
                  strokeWidth: 2.5,
                ),
              ),
            ),

          const SizedBox(height: 16),
        ],
      ),
    );
  }

  // Filter Button Widget
  Widget _buildFilterButton(String label, String value, VoidCallback onTap) {
    return InkWell(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
        decoration: BoxDecoration(
          color: Colors.grey.shade100,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: Colors.grey.shade300),
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    style: TextStyle(
                      fontSize: 11,
                      color: Colors.grey.shade600,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    value,
                    style: const TextStyle(
                      fontSize: 13,
                      color: Colors.black,
                      fontWeight: FontWeight.w600,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
            Icon(
              Icons.keyboard_arrow_down,
              color: Colors.grey.shade600,
              size: 20,
            ),
          ],
        ),
      ),
    );
  }

  // Event Card Widget
  Widget _buildEventCard(
    Map<String, dynamic> event,
    int index,
    ThemeProvider theme,
  ) {
    final isFavorite = event['is_liked'] ?? false;
    final eventId = event['id'].toString();

    return Container(
      margin: const EdgeInsets.only(left: 10, right: 10, bottom: 7),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        // bottom only
        border: Border(
          bottom: BorderSide(color: Colors.grey.shade200, width: 1),
        ),
      ),
      child: InkWell(
        onTap: () {
          Navigator.pushNamed(
            context,
            '/event-detail',
            arguments: {'event': event},
          );
        },
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Event Image
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: Container(
                  width: 90,
                  height: 90,
                  color: Colors.grey.shade200,
                  child: event['thumbnail'] != null
                      ? Image.network(
                          event['thumbnail'],
                          // Decoded for its box.
                          cacheWidth: decodeWidthAt(context, 90),
                          fit: BoxFit.cover,
                          errorBuilder: (_, __, ___) => Container(
                            color: Colors.grey.shade300,
                            child: Icon(
                              Icons.event,
                              color: Colors.grey.shade500,
                              size: 40,
                            ),
                          ),
                        )
                      : Icon(
                          Icons.event,
                          color: Colors.grey.shade500,
                          size: 40,
                        ),
                ),
              ),

              const SizedBox(width: 12),

              // Event Details
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      event['title'] ?? 'Untitled Event',
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        color: Colors.black,
                        height: 1.3,
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      DateHelpers.formatEventDate(event['start_date'] ?? ''),
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: theme.primaryColor,
                      ),
                    ),
                    if (event['start_date'] != null &&
                        event['end_date'] != null) ...[
                      const SizedBox(height: 4),
                      Text(
                        DateHelpers.formatEventTime(
                          event['start_date'],
                          event['end_date'],
                        ),
                        style: TextStyle(
                          fontSize: 12,
                          color: Colors.grey.shade600,
                        ),
                      ),
                    ],
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        Icon(
                          Icons.location_on,
                          size: 14,
                          color: Colors.grey.shade600,
                        ),
                        const SizedBox(width: 4),
                        Expanded(
                          child: Text(
                            event['location'] ?? 'Location TBA',
                            style: TextStyle(
                              fontSize: 13,
                              color: Colors.grey.shade600,
                              height: 1.3,
                            ),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),

              // Favorite Button
              IconButton(
                icon: Icon(
                  isFavorite ? Icons.favorite : Icons.favorite_border,
                  color: isFavorite ? Colors.red : Colors.grey.shade400,
                ),
                onPressed: () => _toggleEventLike(eventId, index),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Opens the dashboard's Events Manager, or says why it could not.
  ///
  /// The failure is worth a word: it means the session exchange refused,
  /// which from the outside looks exactly like a button that does nothing.
  Future<void> _openEventsManager(BuildContext context) async {
    final opened = await EventsManagerWeb.open(context);

    if (opened || !context.mounted) return;

    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Could not open the events manager. Please try again.'),
      ),
    );
  }

  // My Events Tab
  Widget _buildMyEventsTab() {
    final theme = Provider.of<ThemeProvider>(context, listen: false);

    return MyEventsTabContent(
      likedEvents: _likedEvents,
      primaryColor: theme.primaryColor,
      onRefresh: _fetchProfileEvents,
      onOpenManager: () => _openEventsManager(context),

      onEventTap: (event) {
        if (event['is_owner'] == true) {
          openEventOverview(
            context,
            eventId: event['id'].toString(),
            // The dashboard addresses events by their encrypted id; the
            // native screen takes the raw one. Both travel, and whichever
            // screen opens uses the one it understands.
            eventEid: event['eid']?.toString(),
            site: (event['country'] ?? 'GB').toString(),
          );
          return;
        }

        Navigator.pushNamed(
          context,
          '/event-detail',
          arguments: {'event': event},
        );
      },
      formatEventDate: (date, index) => DateHelpers.formatEventDate(date),
      onUnlikeEvent: (eventId, site, eventIndex) async {
        final event = _likedEvents[eventIndex];

        // Optimistically remove
        setState(() {
          _likedEvents.removeAt(eventIndex);
        });

        // Make API call
        final success = await EventsAPI.toggleEventLike(
          eventId: eventId,
          site: site,
        );

        // Revert on failure
        if (!success && mounted) {
          setState(() {
            _likedEvents.insert(eventIndex, event);
          });
        }
      },
    );
  }

  // My Tickets Tab
  Widget _buildMyTicketsTab() {
    return Column(
      children: [
        // Segmented control
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
          child: Container(
            decoration: BoxDecoration(
              color: Colors.grey.shade100,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Row(
              children: [
                _buildSegment('Upcoming', !_showPastTickets, () {
                  setState(() => _showPastTickets = false);
                }),
                _buildSegment('Past', _showPastTickets, () {
                  setState(() => _showPastTickets = true);
                }),
              ],
            ),
          ),
        ),

        // Content
        Expanded(
          child: MyTicketsTabContent(
            isLoading: _isLoadingTickets,
            errorMessage: _ticketsError,
            tickets: _showPastTickets ? _pastTickets : _activeTickets,
            isPast: _showPastTickets,
            onRefresh: () => _fetchUserTickets(),
            onViewTicket: (orderId) {
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => OrderTicketsPage(orderId: orderId),
                ),
              );
            },
            onAddToWallet: (ticket) {
              print('Add to wallet: ${ticket['event']['title']}');
            },
          ),
        ),
      ],
    );
  }

  Widget _buildSegment(String label, bool isActive, VoidCallback onTap) {
    final theme = Provider.of<ThemeProvider>(context, listen: false);
    return Expanded(
      child: GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          margin: const EdgeInsets.all(4),
          padding: const EdgeInsets.symmetric(vertical: 8),
          decoration: BoxDecoration(
            color: isActive ? theme.primaryColor : Colors.transparent,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Text(
            label,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: isActive ? Colors.white : Colors.grey.shade500,
            ),
          ),
        ),
      ),
    );
  }
}

class LocationBanner extends StatefulWidget {
  final VoidCallback onUpdate;

  const LocationBanner({super.key, required this.onUpdate});

  @override
  State<LocationBanner> createState() => _LocationBannerState();
}

class _LocationBannerState extends State<LocationBanner>
    with SingleTickerProviderStateMixin {
  late AnimationController _controller;
  late Animation<Offset> _slideAnimation;
  late Animation<double> _fadeAnimation;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 350),
    );
    _slideAnimation = Tween<Offset>(
      begin: const Offset(0, -1),
      end: Offset.zero,
    ).animate(CurvedAnimation(parent: _controller, curve: Curves.easeOut));
    _fadeAnimation = CurvedAnimation(
      parent: _controller,
      curve: Curves.easeOut,
    );
    _controller.forward();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _dismiss() => _controller.reverse();

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: _fadeAnimation,
      child: SlideTransition(
        position: _slideAnimation,
        child: Container(
          margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(12),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withOpacity(0.08),
                blurRadius: 12,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  'For best experience, enable location access',
                  style: TextStyle(
                    fontSize: 13,
                    color: Colors.grey.shade800,
                    fontWeight: FontWeight.w400,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              ElevatedButton(
                onPressed: () {
                  _dismiss();
                  widget.onUpdate();
                },
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFFAE9159),
                  foregroundColor: Colors.white,
                  elevation: 0,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 8,
                  ),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
                child: const Text(
                  'Update',
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Holds the Upcoming / My events / Tickets bar at the top of the list.
///
/// A pinned sliver rather than a row in a Column: the chrome above it
/// scrolls away, and the tab bar has to stay put while that happens.
/// Changing tab is navigation, and navigation that scrolls out of reach
/// means scrolling back to the top to use it.
class _EventsTabBar extends SliverPersistentHeaderDelegate {
  final Widget child;

  /// Declared, not measured — a persistent header has to know its extent
  /// before layout. 46 for the TabBar's own height plus the 1px divider
  /// its Container draws underneath. If the tab labels or their icons
  /// change size, this changes with them.
  static const double _height = 47;

  const _EventsTabBar({required this.child});

  @override
  double get minExtent => _height;

  @override
  double get maxExtent => _height;

  @override
  Widget build(BuildContext context, double shrinkOffset, bool overlaps) {
    // Opaque, so the list does not show through the bar once it is
    // pinned and content is sliding underneath.
    return Material(color: Colors.white, child: child);
  }

  @override
  bool shouldRebuild(_EventsTabBar oldDelegate) => oldDelegate.child != child;
}
