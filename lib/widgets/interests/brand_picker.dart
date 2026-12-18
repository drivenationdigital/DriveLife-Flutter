import 'package:cached_network_image/cached_network_image.dart';
import 'package:drivelife/api/brands_api.dart';
import 'package:drivelife/data/vehicle_makes.dart';
import 'package:drivelife/providers/theme_provider.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

/// Which kinds of vehicle a marque builds, by name.
///
/// ── WHY THIS IS DECIDED IN THE APP ──────────────────────────────────
///
/// A marque group is a title and a `make` rule; nothing on it says
/// whether the make is a car or a bike. The app already holds that -
/// it is the two lists the add-vehicle dropdown is built from - and a
/// server-side column would be a second copy of the same knowledge to
/// keep in step.
///
/// ── NOTHING IS EVER UNREACHABLE ─────────────────────────────────────
///
/// A marque on BOTH lists (BMW, Honda, Triumph) belongs to both, and
/// so does one on NEITHER - a group somebody created by hand, or a
/// make added to the seeder and not to the app. Either way the filter
/// can never be the reason a brand cannot be found.
Set<VehicleType> brandKinds(String name) {
  final needle = name.trim().toLowerCase();

  bool on(List<String> makes) => makes.any((m) => m.toLowerCase() == needle);

  final car = on(kCarMakes);
  final bike = on(kBikeMakes);

  if (car && !bike) return const {VehicleType.car};
  if (bike && !car) return const {VehicleType.bike};

  return const {VehicleType.car, VehicleType.bike};
}

/// The marques the kind toggles are letting through.
///
/// An empty [kinds], or one with both in it, is everything. Turning
/// both toggles off shows the whole list rather than an empty panel:
/// two controls that between them can hide every option is a state
/// somebody can get stuck in.
List<Brand> brandsOfKind(List<Brand> brands, Set<VehicleType> kinds) {
  if (kinds.isEmpty || kinds.length >= VehicleType.values.length) {
    return brands;
  }

  return brands.where((b) => brandKinds(b.name).any(kinds.contains)).toList();
}

/// The marques a search box is letting through.
///
/// Matched on "starts with" first and "contains" after, so typing "mo"
/// offers Morgan and Moto Guzzi before Lamborghini - a plain contains
/// match on a short query buries what somebody meant under whatever
/// happens to have those letters in the middle.
///
/// A top-level function rather than a method so the ordering rule can
/// be tested without a server behind it.
List<Brand> brandSearch(List<Brand> brands, String query) {
  final needle = query.trim().toLowerCase();

  if (needle.isEmpty) return brands;

  final starts = <Brand>[];
  final within = <Brand>[];

  for (final brand in brands) {
    final name = brand.name.toLowerCase();

    if (name.startsWith(needle)) {
      starts.add(brand);
    } else if (name.contains(needle)) {
      within.add(brand);
    }
  }

  return [...starts, ...within];
}

/// Pick the marques you are into.
///
/// ── ONE WIDGET, THREE PLACES ─────────────────────────────────────────
///
/// Signup asks this, the prompt asks anybody who signed up before the
/// question existed, and the account screen lets it be changed. All
/// three are the same list with the same rules, so they are the same
/// widget — three copies would be three sets of wording to keep in
/// step and three places to forget that unticking has to save.
///
/// It owns the loading and the selection, and hands the chosen ids up
/// through [onChanged]. Saving is the caller's, because the three
/// surfaces save at different moments: signup on Next, the prompt on
/// Done, the account screen as you go.
class BrandPicker extends StatefulWidget {
  /// Ticked when it opens. Usually what the server already has.
  final Set<int> initial;

  /// Called on every change, with the full current selection.
  final ValueChanged<Set<int>> onChanged;

  /// Shown above the grid. Null for no heading — the prompt draws its
  /// own.
  final String? title;

  const BrandPicker({
    super.key,
    this.initial = const <int>{},
    required this.onChanged,
    this.title,
  });

  @override
  State<BrandPicker> createState() => BrandPickerState();
}

class BrandPickerState extends State<BrandPicker> {
  List<Brand> _brands = const [];
  late Set<int> _chosen;

  bool _loading = true;

  /// What has been typed into the search box, lowercased.
  String _query = '';

  /// Which kinds the toggles are letting through. Both on to start, so
  /// the panel opens showing everything it always has.
  final Set<VehicleType> _kinds = {...VehicleType.values};

  final _searchCtrl = TextEditingController();

  /// Below this many marques, the search box is not drawn.
  ///
  /// It is only worth its space once the list is longer than a thumb
  /// can comfortably scan. The list was short enough not to need one
  /// until motorbike marques roughly doubled it.
  static const int _searchFrom = 24;

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  /// Whether the toggles are worth drawing.
  ///
  /// Only when the list actually spans both kinds. On an install whose
  /// marque groups are all cars - which is every install until the
  /// bike marques are seeded - they would be two controls that do
  /// nothing, and one of them would empty the panel.
  bool get _kindsWorthShowing {
    var car = false;
    var bike = false;

    for (final brand in _brands) {
      final kinds = brandKinds(brand.name);

      // A marque that builds both says nothing about whether this list
      // has two sides to it.
      if (kinds.length != 1) continue;

      car |= kinds.contains(VehicleType.car);
      bike |= kinds.contains(VehicleType.bike);

      if (car && bike) return true;
    }

    return false;
  }

  void _toggleKind(VehicleType kind) {
    setState(() {
      if (!_kinds.remove(kind)) _kinds.add(kind);
    });
  }

  /// One of the two kind toggles.
  Widget _kindToggle(ThemeProvider theme, VehicleType kind, IconData icon) {
    final on = _kinds.contains(kind);

    return Expanded(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => _toggleKind(kind),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          padding: const EdgeInsets.symmetric(vertical: 10),
          decoration: BoxDecoration(
            color: on
                ? theme.primaryColor.withValues(alpha: 0.12)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: on
                  ? theme.primaryColor
                  : theme.subtextColor.withValues(alpha: 0.35),
              width: on ? 1.6 : 1,
            ),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                icon,
                size: 18,
                color: on ? theme.primaryColor : theme.subtextColor,
              ),
              const SizedBox(width: 7),
              Text(
                kind == VehicleType.car ? 'Cars' : 'Motorbikes',
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: on ? FontWeight.w800 : FontWeight.w600,
                  color: on ? theme.primaryColor : theme.textColor,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  void initState() {
    super.initState();
    _chosen = {...widget.initial};
    _load();
  }

  Future<void> _load() async {
    final options = await BrandsAPI.load();

    if (!mounted) return;

    setState(() {
      _brands = options.brands;

      // The server's answer wins over what the caller guessed, unless
      // the caller has been given something explicitly. Signup passes
      // nothing and wants the server's; the account screen passes what
      // it already drew and wants to keep it.
      if (widget.initial.isEmpty && options.selected.isNotEmpty) {
        _chosen = {...options.selected};
      }

      _loading = false;
    });

    // So a caller that opened with nothing knows what was already there
    // — otherwise its Save would wipe an existing answer.
    widget.onChanged({..._chosen});
  }

  void _toggle(Brand brand) {
    setState(() {
      if (!_chosen.remove(brand.id)) _chosen.add(brand.id);
    });

    widget.onChanged({..._chosen});
  }

  @override
  Widget build(BuildContext context) {
    final theme = Provider.of<ThemeProvider>(context);

    if (_loading) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 40),
        child: Center(
          child: CircularProgressIndicator(color: theme.primaryColor),
        ),
      );
    }

    if (_brands.isEmpty) {
      // Nothing to pick. Said plainly rather than drawn as an empty
      // grid, which reads as still loading.
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 36, horizontal: 24),
        child: Text(
          'No brands to choose from yet.',
          textAlign: TextAlign.center,
          style: TextStyle(color: theme.subtextColor, fontSize: 14.5),
        ),
      );
    }

    // What the toggles have left, before the search narrows it. The
    // search box counts THIS, not the whole list: offering to search
    // 278 brands while the Cars toggle is showing 140 is a promise the
    // panel is not keeping.
    final ofKind = brandsOfKind(_brands, _kinds);
    final shown = brandSearch(ofKind, _query);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (widget.title != null) ...[
          Text(
            widget.title!,
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w800,
              color: theme.textColor,
            ),
          ),
          const SizedBox(height: 12),
        ],

        if (_kindsWorthShowing) ...[
          Row(
            children: [
              _kindToggle(
                theme,
                VehicleType.car,
                Icons.directions_car_filled_rounded,
              ),
              const SizedBox(width: 10),
              _kindToggle(theme, VehicleType.bike, Icons.two_wheeler_rounded),
            ],
          ),
          const SizedBox(height: 12),
        ],

        if (ofKind.length >= _searchFrom) ...[
          TextField(
            controller: _searchCtrl,
            onChanged: (value) =>
                setState(() => _query = value.trim().toLowerCase()),
            textInputAction: TextInputAction.search,
            style: TextStyle(fontSize: 14.5, color: theme.textColor),
            decoration: InputDecoration(
              isDense: true,
              hintText: 'Search ${ofKind.length} brands',
              hintStyle: TextStyle(fontSize: 14.5, color: theme.subtextColor),
              prefixIcon: Icon(
                Icons.search_rounded,
                size: 20,
                color: theme.subtextColor,
              ),
              prefixIconConstraints: const BoxConstraints(
                minWidth: 38,
                minHeight: 38,
              ),
              // Only once there is something to clear: an always-on
              // clear button on an empty field reads as a thing to
              // press rather than a way back.
              suffixIcon: _query.isEmpty
                  ? null
                  : IconButton(
                      icon: const Icon(Icons.close_rounded, size: 18),
                      color: theme.subtextColor,
                      onPressed: () {
                        _searchCtrl.clear();
                        setState(() => _query = '');
                      },
                    ),
              contentPadding: const EdgeInsets.symmetric(vertical: 11),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide(
                  color: theme.subtextColor.withValues(alpha: 0.35),
                ),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide(
                  color: theme.subtextColor.withValues(alpha: 0.35),
                ),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide(color: theme.primaryColor, width: 1.4),
              ),
            ),
          ),

          // What is ticked, while a search is hiding most of it. Without
          // this, filtering looks like it has thrown the answer away.
          if (_chosen.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              _chosen.length == 1 ? '1 picked' : '${_chosen.length} picked',
              style: TextStyle(fontSize: 12.5, color: theme.subtextColor),
            ),
          ],

          const SizedBox(height: 12),
        ],

        if (shown.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 20),
            child: Text(
              'No brand matches that.',
              style: TextStyle(color: theme.subtextColor, fontSize: 14.5),
            ),
          )
        else
          // Wrap, not a grid. Marque names run from "BMW" to
          // "4x4 & Overlanding", and a fixed column width would either
          // clip the long ones or leave the short ones swimming.
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: shown.map((brand) => _chip(theme, brand)).toList(),
          ),
      ],
    );
  }

  Widget _chip(ThemeProvider theme, Brand brand) {
    final on = _chosen.contains(brand.id);

    return InkWell(
      onTap: () => _toggle(brand),
      borderRadius: BorderRadius.circular(24),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        padding: const EdgeInsets.fromLTRB(8, 7, 14, 7),
        decoration: BoxDecoration(
          color: on
              ? theme.primaryColor.withValues(alpha: 0.12)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(24),
          border: Border.all(
            color: on
                ? theme.primaryColor
                : theme.subtextColor.withValues(alpha: 0.35),
            width: on ? 1.6 : 1,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _logo(theme, brand, on),
            const SizedBox(width: 8),
            Text(
              brand.name,
              style: TextStyle(
                fontSize: 14,
                fontWeight: on ? FontWeight.w800 : FontWeight.w600,
                color: on ? theme.primaryColor : theme.textColor,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _logo(ThemeProvider theme, Brand brand, bool on) {
    const size = 26.0;

    if (brand.logo == null) {
      return Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: theme.subtextColor.withValues(alpha: 0.12),
          shape: BoxShape.circle,
        ),
        alignment: Alignment.center,
        child: Text(
          // Guarded: a group with an empty title would be a RangeError
          // here, and the list is maintained by hand.
          brand.name.isNotEmpty
              ? brand.name.characters.first.toUpperCase()
              : '?',
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w800,
            color: theme.subtextColor,
          ),
        ),
      );
    }

    return ClipOval(
      child: CachedNetworkImage(
        imageUrl: brand.logo!,
        width: size,
        height: size,
        fit: BoxFit.cover,
        // Small and many: decoding these at full size would be a lot of
        // memory for a 26pt circle.
        memCacheWidth: 80,
        placeholder: (_, _) => Container(
          width: size,
          height: size,
          color: theme.subtextColor.withValues(alpha: 0.12),
        ),
        errorWidget: (_, _, _) => Container(
          width: size,
          height: size,
          color: theme.subtextColor.withValues(alpha: 0.12),
          child: Icon(
            Icons.directions_car,
            size: 14,
            color: theme.subtextColor,
          ),
        ),
      ),
    );
  }
}
