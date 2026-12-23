import 'dart:async';
import 'dart:ui' show ImageFilter;
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';
import '../models/connector_types.dart';
import '../models/station.dart';
import '../services/api_client.dart';
import '../services/stations_service.dart';
import '../services/route_service.dart';
import '../theme/app_theme.dart';
import '../utils/app_strings.dart';
import '../widgets/station_filter_sheet.dart';
import '../widgets/station_sheet.dart';
import '../widgets/app_toast.dart';
import '../widgets/glass.dart';

/// Which label the primary route button shows. Extracted so the start/stop
/// behaviour is verifiable without driving the map widget.
@visibleForTesting
String routeActionLabelKey({required bool isNavigating}) =>
    isNavigating ? 'stop_route' : 'start_route';

/// Compass heading for a bearing in degrees, in the active language.
@visibleForTesting
String compassLabel(double bearing) {
  const List<String> keys = <String>[
    'dir_n',
    'dir_ne',
    'dir_e',
    'dir_se',
    'dir_s',
    'dir_sw',
    'dir_w',
    'dir_nw',
  ];
  final double normalised = (bearing % 360 + 360) % 360;
  return AppStrings.get(keys[(((normalised + 22.5) % 360) ~/ 45).toInt()]);
}

/// Guidance line for the navigation HUD, from the remaining distance and the
/// real bearing to the target. Replaces what used to be a fixed string.
@visibleForTesting
String navigationInstruction(double metres, double bearing) {
  final String heading = compassLabel(bearing);
  final String toward = AppStrings.get('toward');
  final String km = AppStrings.get('unit_km');
  final String m = AppStrings.get('unit_m');
  if (metres < 30) {
    return AppStrings.get('arrived_short');
  }
  if (metres < 300) {
    return '${metres.round()} $m · $toward $heading';
  }
  if (metres < 1000) {
    return '${(metres / 50).round() * 50} $m · $toward $heading';
  }
  return '${(metres / 1000).toStringAsFixed(1)} $km · $toward $heading';
}

class MongoliaMapScreen extends StatefulWidget {
  final VoidCallback? onOpenQrScanner;

  const MongoliaMapScreen({super.key, this.onOpenQrScanner});

  @override
  State<MongoliaMapScreen> createState() => _MongoliaMapScreenState();
}

class _MongoliaMapScreenState extends State<MongoliaMapScreen>
    with SingleTickerProviderStateMixin {
  final MapController _mapController = MapController();

  /// Where the map opens before GPS reports in. Same coordinates the kiosk
  /// website defaults to.
  static const LatLng _ulaanbaatarCenter = LatLng(47.9184, 106.9177);

  StreamSubscription<Position>? _positionStreamSub;
  LatLng _userPosition = const LatLng(
    47.9130,
    106.9140,
  ); // Ulaanbaatar default GPS
  double _userSpeedKmH = 0.0;
  bool _isGpsPermissionGranted = false;

  String _searchQuery = '';
  String? _selectedStationId;
  StationFilter _filter = StationFilter.none;

  /// Destination the running route is actually driving to.
  LatLng? _navDestination;
  bool _isNavigatingRoute = false;
  DrivingRoute? _route;
  bool _routeLoading = false;
  String? _routeError;

  final StationsService _stations = StationsService.instance;

  /// Google road tiles with live traffic, per theme, once the backend hands
  /// out a tiles session. Null (no key, offline): OpenStreetMap as before.
  final Map<bool, String?> _googleTiles = <bool, String?>{};
  final Set<bool> _tilesRequested = <bool>{};

  /// Asks for the Google tiles of [dark] once per theme.
  Future<void> _loadGoogleTiles(bool dark) async {
    if (!_tilesRequested.add(dark)) return;
    try {
      final Map<String, dynamic> body = await ApiClient.shared.get(
        '/maps/tiles',
        query: <String, String>{'theme': dark ? 'dark' : 'light'},
      );
      final String? url = body['urlTemplate'] as String?;
      if (!mounted || url == null || url.isEmpty) return;
      setState(() => _googleTiles[dark] = url);
    } catch (_) {
      // Not configured or offline: stay on OpenStreetMap.
    }
  }

  /// A softer night map than flutter_map's `darkModeTileBuilder`, which
  /// inverts to near-black: invert the tile's luminance, then squeeze it into
  /// a lifted range (~#283431 for land up to ~#C9D3CE for roads and labels)
  /// with a faint green tint, so streets stay readable in dark mode.
  static Widget _softDarkTileBuilder(
    BuildContext context,
    Widget tileWidget,
    TileImage tile,
  ) {
    const double k = -0.62;
    return ColorFiltered(
      colorFilter: const ColorFilter.matrix(<double>[
        0.2126 * k, 0.7152 * k, 0.0722 * k, 0, 196, //
        0.2126 * k, 0.7152 * k, 0.0722 * k, 0, 206, //
        0.2126 * k, 0.7152 * k, 0.0722 * k, 0, 201, //
        0, 0, 0, 1, 0, //
      ]),
      child: tileWidget,
    );
  }

  static const Color _trafficNormal = GlassTones.emerald;
  static const Color _trafficSlow = Color(0xFFF59E0B);
  static const Color _trafficJam = Color(0xFFEF4444);

  /// The route split into stretches coloured by traffic — emerald moving,
  /// orange slow, red jammed — like Google Maps.
  List<Polyline> _trafficPolylines(DrivingRoute route) {
    final List<Polyline> lines = <Polyline>[];
    for (final TrafficSpan span in route.traffic) {
      final List<LatLng> pts = route.points.sublist(span.start, span.end + 1);
      if (pts.length < 2) continue;
      lines.add(
        Polyline(
          points: pts,
          strokeWidth: span.speed == TrafficSpeed.normal ? 6 : 7,
          color: switch (span.speed) {
            TrafficSpeed.normal => _trafficNormal,
            TrafficSpeed.slow => _trafficSlow,
            TrafficSpeed.jam => _trafficJam,
          },
          borderStrokeWidth: 1.5,
          borderColor: Colors.white.withValues(alpha: 0.85),
        ),
      );
    }
    return lines;
  }

  /// Zoom a route opens at — close enough to read the next turn, as in
  /// Google Maps' driving view.
  static const double _navigationZoom = 17.0;

  late final AnimationController _cameraFlight = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  );

  @override
  void initState() {
    super.initState();
    _stations.stations.addListener(_onStationsChanged);
    _stations.loading.addListener(_onStationsChanged);
    _stations.targetStation.addListener(_onTargetStationRequested);
    _initUserGpsLocation();
    _stations.load();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _checkTargetStation();
    });
  }

  void _onTargetStationRequested() {
    _checkTargetStation();
  }

  void _checkTargetStation() {
    final ChargingStationLocation? station = _stations.targetStation.value;
    if (station == null || !mounted) return;
    _stations.clearTargetStation();
    final LatLng pos = LatLng(station.latitude, station.longitude);
    setState(() {
      _selectedStationId = station.id;
    });
    _mapController.move(pos, 15.5);
    _startNavigation(pos);
  }

  void _onStationsChanged() {
    if (mounted) setState(() {});
  }

  /// Shown when the network could not be reached and there is nothing to map.
  Widget _buildEmptyState(BuildContext context) {
    final AppPalette palette = context.palette;
    return Container(
      color: palette.bg,
      child: Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              // The first load, not a failure: there is no built-in list to
              // show meanwhile any more.
              if (_stations.loading.value && _stations.error.value == null)
                const CircularProgressIndicator(strokeWidth: 2.5)
              else
                Icon(
                  Icons.ev_station_outlined,
                  size: 56,
                  color: palette.inkMuted,
                ),
              const SizedBox(height: 16),
              Text(
                AppStrings.get(
                  _stations.loading.value && _stations.error.value == null
                      ? 'loading'
                      : 'stations_empty_title',
                ),
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                  color: palette.ink,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                _stations.error.value ?? AppStrings.get('stations_empty_body'),
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 14, color: palette.inkMuted),
              ),
              const SizedBox(height: 20),
              FilledButton(
                onPressed: _stations.loading.value
                    ? null
                    : () => _stations.load(force: true),
                child: Text(
                  _stations.loading.value
                      ? AppStrings.get('loading')
                      : AppStrings.get('retry'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _initUserGpsLocation() async {
    try {
      LocationPermission permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }

      if (permission == LocationPermission.always ||
          permission == LocationPermission.whileInUse) {
        setState(() => _isGpsPermissionGranted = true);

        // Get current initial GPS position
        final pos = await Geolocator.getCurrentPosition(
          locationSettings: const LocationSettings(
            accuracy: LocationAccuracy.high,
          ),
        );
        setState(() {
          _userPosition = LatLng(pos.latitude, pos.longitude);
        });

        // Refetch from where the driver actually is, so the list comes back
        // distance-sorted rather than in the server's default order.
        unawaited(
          _stations.load(
            latitude: _userPosition.latitude,
            longitude: _userPosition.longitude,
            force: true,
          ),
        );

        // Listen to live continuous real-time GPS updates
        _positionStreamSub =
            Geolocator.getPositionStream(
              locationSettings: const LocationSettings(
                accuracy: LocationAccuracy.high,
                distanceFilter: 5,
              ),
            ).listen((Position pos) {
              if (!mounted) return;
              setState(() {
                _userPosition = LatLng(pos.latitude, pos.longitude);
                _userSpeedKmH = (pos.speed * 3.6).clamp(0.0, 200.0);
              });
              _stations.reprojectDistances(
                latitude: _userPosition.latitude,
                longitude: _userPosition.longitude,
              );

              if (_isNavigatingRoute) {
                // Follow the driver rather than driving the map ourselves —
                // unless the opening flight is still under way.
                if (!_cameraFlight.isAnimating) {
                  _mapController.move(
                    _userPosition,
                    _mapController.camera.zoom,
                  );
                }
                _checkArrival();
              }
            });
      }
    } catch (e) {
      debugPrint('GPS Location error: $e');
    }
  }

  /// Starts guidance to [destination]: fetches the real driving route and
  /// then follows the driver's own GPS along it.
  ///
  /// This used to animate the car towards the destination on a timer, which
  /// looked like navigation but ignored where the driver actually was.
  Future<void> _startNavigation(LatLng destination) async {
    setState(() {
      _isNavigatingRoute = true;
      _navDestination = destination;
      _route = null;
      _routeError = null;
      _routeLoading = true;
    });

    _flyTo(_userPosition, _navigationZoom);

    try {
      final DrivingRoute route = await RouteService.fetchDrivingRoute(
        _userPosition,
        destination,
      );
      if (!mounted || !_isNavigatingRoute) return;
      setState(() {
        _route = route;
        _routeLoading = false;
      });
    } on RouteUnavailable catch (e) {
      debugPrint('Route lookup failed: $e');
      if (!mounted) return;
      // Guidance still works from bearing and distance; only the road
      // geometry is missing.
      setState(() {
        _routeLoading = false;
        _routeError = AppStrings.get('route_unavailable');
      });
    }
  }

  /// Glides the camera to [target], easing the zoom alongside the pan.
  ///
  /// Starting a route used to jump to the driver, then zoom right back out to
  /// frame the whole route; now it flies in and stays on them.
  void _flyTo(LatLng target, double zoom) {
    final MapCamera from = _mapController.camera;
    final LatLngTween centre = LatLngTween(begin: from.center, end: target);
    final Tween<double> zoomTween = Tween<double>(begin: from.zoom, end: zoom);
    final Animation<double> curve = CurvedAnimation(
      parent: _cameraFlight,
      curve: Curves.easeInOutCubic,
    );

    void step() {
      _mapController.move(centre.evaluate(curve), zoomTween.evaluate(curve));
    }

    _cameraFlight
      ..stop()
      ..reset();
    if (MediaQuery.disableAnimationsOf(context)) {
      _mapController.move(target, zoom);
      return;
    }
    curve.addListener(step);
    _cameraFlight.forward().whenCompleteOrCancel(
      () => curve.removeListener(step),
    );
  }

  /// Ends guidance once the driver reaches the charger.
  void _checkArrival() {
    final LatLng? target = _navDestination;
    if (target == null) return;

    final double metres = Geolocator.distanceBetween(
      _userPosition.latitude,
      _userPosition.longitude,
      target.latitude,
      target.longitude,
    );
    if (metres > 30) return;

    _stopNavigation();
    if (!mounted) return;
    AppToast.show(context, AppStrings.get('arrived_full'));
  }

  String _navigationInstruction(LatLng from, LatLng to) {
    final double metres = Geolocator.distanceBetween(
      from.latitude,
      from.longitude,
      to.latitude,
      to.longitude,
    );
    final double bearing = Geolocator.bearingBetween(
      from.latitude,
      from.longitude,
      to.latitude,
      to.longitude,
    );
    return navigationInstruction(metres, bearing);
  }

  /// Ends the running route and clears everything it owns.
  void _stopNavigation() {
    if (!mounted) return;
    setState(() {
      _isNavigatingRoute = false;
      _navDestination = null;
      _route = null;
      _routeError = null;
      _routeLoading = false;
      _userSpeedKmH = 0.0;
    });
  }

  /// Stations matching the search box and [filter], in map order.
  List<ChargingStationLocation> _stationsMatching(StationFilter filter) {
    final String query = _searchQuery.trim().toLowerCase();
    return _stations.stations.value.where((ChargingStationLocation st) {
      if (!filter.matches(st.connectorTypes)) return false;
      if (query.isEmpty) return true;
      return st.name.toLowerCase().contains(query) ||
          st.address.toLowerCase().contains(query);
    }).toList();
  }

  /// Straight-line kilometres from the driver to a station.
  double _distanceKmTo(ChargingStationLocation station) {
    return const Distance().as(
          LengthUnit.Meter,
          _userPosition,
          LatLng(station.latitude, station.longitude),
        ) /
        1000.0;
  }

  /// Opens the filter sheet, then jumps to the closest station that matches.
  Future<void> _openFilterSheet() async {
    final StationFilter before = _filter;
    final StationFilter? applied = await showModalBottomSheet<StationFilter>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (BuildContext sheetContext) => StationFilterSheet(
        initial: _filter,
        matchCount: (StationFilter candidate) =>
            _stationsMatching(candidate).length,
        // Keep the map behind the sheet in step with what is being chosen.
        onChanged: (StationFilter live) => setState(() => _filter = live),
      ),
    );

    if (!mounted) return;
    if (applied == null) {
      // Dismissed rather than applied. The live preview is rolled back, so
      // backing out can never strand the driver on an empty map.
      setState(() => _filter = before);
      return;
    }
    setState(() => _filter = applied);
    _goToNearestMatch();
  }

  /// Selects and centres the nearest station passing the current filter.
  void _goToNearestMatch() {
    final List<ChargingStationLocation> matches = _stationsMatching(_filter);
    if (matches.isEmpty) {
      AppToast.show(
        context,
        AppStrings.get('filter_none_match'),
        kind: ToastKind.info,
      );
      return;
    }

    matches.sort(
      (ChargingStationLocation a, ChargingStationLocation b) =>
          _distanceKmTo(a).compareTo(_distanceKmTo(b)),
    );
    final ChargingStationLocation nearest = matches.first;
    final LatLng pos = LatLng(nearest.latitude, nearest.longitude);

    setState(() {
      _selectedStationId = nearest.id;
      if (_isNavigatingRoute) _navDestination = pos;
    });
    _mapController.move(pos, 14.5);

    AppToast.show(
      context,
      AppStrings.get('filter_nearest_found')
          .replaceFirst('{name}', nearest.name)
          .replaceFirst(
            '{distance}',
            _distanceKmTo(nearest).toStringAsFixed(1),
          ),
      kind: ToastKind.info,
    );
  }

  /// The station's own sheet: details, its guns, directions and starting
  /// a charge.
  void _openStation(ChargingStationLocation station) {
    final LatLng pos = LatLng(station.latitude, station.longitude);
    showStationSheet(
      context,
      station: station,
      onRoute: () => _startNavigation(pos),
    );
  }

  void _zoomIn() {
    final double currentZoom = _mapController.camera.zoom;
    _mapController.move(_mapController.camera.center, currentZoom + 0.5);
  }

  void _zoomOut() {
    final double currentZoom = _mapController.camera.zoom;
    _mapController.move(_mapController.camera.center, currentZoom - 0.5);
  }

  void _centerDriverLocation() {
    _flyTo(_userPosition, _isNavigatingRoute ? _navigationZoom : 15.5);
  }

  @override
  void dispose() {
    _cameraFlight.dispose();
    _positionStreamSub?.cancel();
    _stations.stations.removeListener(_onStationsChanged);
    _stations.loading.removeListener(_onStationsChanged);
    _stations.targetStation.removeListener(_onTargetStationRequested);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final List<ChargingStationLocation> all = _stations.stations.value;

    // Nothing to centre on, select or navigate to. Every readout below reads
    // off a station, so bail out to an explicit empty state rather than
    // indexing into an empty list.
    if (all.isEmpty) return _buildEmptyState(context);

    final stations = _stationsMatching(_filter);

    final ChargingStationLocation activeStation = stations.firstWhere(
      (st) => st.id == _selectedStationId,
      orElse: () => stations.isNotEmpty ? stations.first : all.first,
    );

    final LatLng destinationPos = LatLng(
      activeStation.latitude,
      activeStation.longitude,
    );

    // While a route runs, every readout follows the route's own destination so
    // the HUD can't disagree with where the car is actually heading.
    final LatLng routeTarget = _isNavigatingRoute
        ? (_navDestination ?? destinationPos)
        : destinationPos;

    final double navDistanceMeters = Geolocator.distanceBetween(
      _userPosition.latitude,
      _userPosition.longitude,
      routeTarget.latitude,
      routeTarget.longitude,
    );
    final double navDistanceKm = navDistanceMeters / 1000.0;
    // While the road route is being fetched, say so; if routing failed, say
    // that too rather than pretending the bearing line is a road route.
    final String navInstruction = _routeLoading
        ? AppStrings.get('route_loading')
        : (_routeError ?? _navigationInstruction(_userPosition, routeTarget));

    final bool isDark = ThemeController.isDark;
    unawaited(_loadGoogleTiles(isDark));
    final String? googleTiles = _googleTiles[isDark];

    return Scaffold(
      backgroundColor: context.palette.bg,
      body: Stack(
        children: [
          // 1. Real Interactive OpenStreetMap Layer with Real-Time User Position & Polyline
          FlutterMap(
            mapController: _mapController,
            options: MapOptions(
              // Matches the website's default view (NEXT_PUBLIC_MAP_CENTER_*
              // / _ZOOM in evChargerKiosk), so the app and the site open on
              // the same place instead of wherever a route happened to point.
              initialCenter: _ulaanbaatarCenter,
              initialZoom: 12.0,
              minZoom: 5.0,
              maxZoom: 18.0,
            ),
            children: [
              TileLayer(
                // Google tiles carry live traffic and are already styled for
                // the theme; OpenStreetMap is the fallback.
                key: ValueKey<String>(googleTiles ?? 'osm-$isDark'),
                urlTemplate:
                    googleTiles ??
                    'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                tileProvider: NetworkTileProvider(
                  headers: {'User-Agent': 'EplugApp/1.0 (contact@eplug.mn)'},
                ),
                // Same OSM tiles, inverted to a night map in dark mode so the
                // glass panels and glowing route sit on a dark city.
                tileBuilder: googleTiles == null && isDark
                    ? _softDarkTileBuilder
                    : null,
              ),

              // Live Navigation Dynamic Route Polyline
              if (_isNavigatingRoute)
                PolylineLayer(
                  polylines: [
                    // Real road geometry when we have it; a direct line only
                    // as a fallback while it loads or if routing is down.
                    // A wide soft halo under a bright core: the glowing route.
                    Polyline(
                      points:
                          _route?.points ??
                          <LatLng>[_userPosition, routeTarget],
                      strokeWidth: 16.0,
                      color: GlassTones.mint.withValues(
                        alpha: _route == null ? 0.10 : 0.22,
                      ),
                    ),
                    if (_route != null && _route!.traffic.isNotEmpty)
                      ..._trafficPolylines(_route!)
                    else
                      Polyline(
                        points:
                            _route?.points ??
                            <LatLng>[_userPosition, routeTarget],
                        strokeWidth: 6.0,
                        color: _route == null
                            ? GlassTones.emerald.withValues(alpha: 0.45)
                            : GlassTones.emerald,
                        gradientColors: _route == null
                            ? null
                            : const <Color>[GlassTones.deep, GlassTones.mint],
                        borderStrokeWidth: _route == null ? 0 : 1.5,
                        borderColor: Colors.white.withValues(alpha: 0.85),
                      ),
                  ],
                ),

              // Markers Layer (Live Driver Position & Ulaanbaatar Stations)
              MarkerLayer(
                markers: [
                  // Live driver position — drawn only once GPS has actually
                  // reported. Without permission `_userPosition` is just the
                  // Ulaanbaatar default, and pinning the driver to the city
                  // centre is worse than showing no pin at all.
                  if (_isGpsPermissionGranted)
                    Marker(
                      point: _userPosition,
                      width: 64,
                      height: 64,
                      // Glass puck: a soft emerald halo around a lit disc.
                      child: Container(
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: GlassTones.emerald.withValues(alpha: 0.18),
                          border: Border.all(
                            color: GlassTones.mint.withValues(alpha: 0.35),
                          ),
                        ),
                        alignment: Alignment.center,
                        child: Container(
                          width: 38,
                          height: 38,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            gradient: GlassTones.primary,
                            border: Border.all(color: Colors.white, width: 2),
                            boxShadow: [
                              BoxShadow(
                                color: GlassTones.emerald.withValues(
                                  alpha: 0.7,
                                ),
                                blurRadius: 16,
                                spreadRadius: 1,
                              ),
                            ],
                          ),
                          child: const Icon(
                            Icons.navigation_rounded,
                            color: Colors.white,
                            size: 20,
                          ),
                        ),
                      ),
                    ),

                  // Real Station Pin Markers in Ulaanbaatar
                  ...List.generate(stations.length, (index) {
                    final station = stations[index];
                    final LatLng pos = LatLng(
                      station.latitude,
                      station.longitude,
                    );
                    final bool isSelected = station.id == activeStation.id;

                    return Marker(
                      point: pos,
                      width: isSelected ? 130 : 92,
                      height: isSelected ? 74 : 58,
                      child: GestureDetector(
                        onTap: () {
                          setState(() {
                            _selectedStationId = station.id;
                            // Picking a new pin mid-route retargets the route
                            // rather than leaving it driving to the old one.
                            if (_isNavigatingRoute) {
                              _navDestination = pos;
                            }
                          });
                          _mapController.move(pos, 15.0);
                          _openStation(station);
                        },
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: isSelected
                                    ? context.palette.panel
                                    : context.palette.card,
                                borderRadius: BorderRadius.circular(8),
                                boxShadow: const [
                                  BoxShadow(
                                    color: Colors.black26,
                                    blurRadius: 4,
                                  ),
                                ],
                              ),
                              child: Text(
                                station.name.split(' ').first,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.bold,
                                  color: isSelected
                                      ? Colors.white
                                      : context.palette.ink,
                                ),
                              ),
                            ),
                            const SizedBox(height: 2),
                            AnimatedContainer(
                              duration: const Duration(milliseconds: 200),
                              padding: EdgeInsets.all(isSelected ? 8 : 6),
                              decoration: BoxDecoration(
                                // Coloured by whether the driver can actually
                                // plug in, the way the website's pins are:
                                // green free, amber full, grey offline. The
                                // pin used to be green whatever the state,
                                // which told a driver nothing until they
                                // tapped it.
                                color: station.availability.tone,
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: Colors.white,
                                  width: 2,
                                ),
                                boxShadow: [
                                  BoxShadow(
                                    color: isSelected
                                        ? station.availability.tone.withValues(
                                            alpha: 0.5,
                                          )
                                        : Colors.black26,
                                    blurRadius: isSelected ? 10 : 4,
                                  ),
                                ],
                              ),
                              child: const Icon(
                                Icons.ev_station_rounded,
                                color: Colors.white,
                                size: 16,
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  }),
                ],
              ),
            ],
          ),

          // Map data credit — required for both Google and OpenStreetMap.
          Positioned(
            left: 10,
            bottom: 2,
            child: IgnorePointer(
              child: Text(
                googleTiles != null ? '© Google' : '© OpenStreetMap',
                style: TextStyle(
                  fontSize: 11.5,
                  color: context.palette.inkMuted.withValues(alpha: 0.9),
                ),
              ),
            ),
          ),

          // 2. Real-Time Turn-by-Turn Navigation Live HUD Bar (When Active)
          if (_isNavigatingRoute)
            Positioned(
              top: MediaQuery.of(context).padding.top + 10,
              left: 16,
              right: 16,
              child: GlassEntrance(
                offset: -14,
                child: GlassPanel(
                  padding: const EdgeInsets.fromLTRB(16, 14, 10, 14),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.turn_right_rounded,
                        color: GlassTones.mint,
                        size: 44,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '${navDistanceKm.toStringAsFixed(1)} ${AppStrings.get('unit_km')}',
                              style: TextStyle(
                                color: context.palette.ink,
                                fontSize: 22,
                                fontWeight: FontWeight.w800,
                                letterSpacing: -0.4,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              navInstruction,
                              style: TextStyle(
                                color: context.palette.ink,
                                fontSize: 14.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            Text(
                              activeStation.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: ThemeController.isDark
                                    ? GlassTones.mint
                                    : context.palette.accent,
                                fontSize: 14.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ),
                      ),
                      GlassCircleButton(
                        icon: Icons.close_rounded,
                        tooltip: AppStrings.get('stop_route'),
                        onPressed: _stopNavigation,
                      ),
                    ],
                  ),
                ),
              ),
            )
          else
            // Standard Header & Search Bar Overlay
            Positioned(
              top: MediaQuery.of(context).padding.top + 10,
              left: 16,
              right: 16,
              child: Row(
                children: [
                  Expanded(
                    child: GlassPanel(
                      padding: EdgeInsets.zero,
                      borderRadius: BorderRadius.circular(22),
                      blur: 20,
                      child: TextField(
                        onChanged: (val) => setState(() => _searchQuery = val),
                        style: TextStyle(
                          color: context.palette.ink,
                          fontSize: 14,
                        ),
                        cursorColor: const Color(0xFF10B981),
                        textInputAction: TextInputAction.search,
                        decoration: InputDecoration(
                          hintText: AppStrings.get('search_stations'),
                          hintStyle: TextStyle(
                            color: context.palette.inkMuted,
                            fontSize: 13,
                          ),
                          prefixIcon: Icon(
                            Icons.search_rounded,
                            color: context.palette.ink,
                          ),
                          border: InputBorder.none,
                          contentPadding: const EdgeInsets.symmetric(
                            vertical: 14,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),

          // 3. Floating Map Controls Bar (Right Side)
          Positioned(
            right: 16,
            top: MediaQuery.of(context).padding.top + 80,
            child: Column(
              children: [
                _buildMapControlBtn(
                  icon: Icons.add_rounded,
                  tooltip: 'Zoom In',
                  onTap: _zoomIn,
                ),
                const SizedBox(height: 8),
                _buildMapControlBtn(
                  icon: Icons.remove_rounded,
                  tooltip: 'Zoom Out',
                  onTap: _zoomOut,
                ),
                const SizedBox(height: 8),
                _buildMapControlBtn(
                  icon: Icons.my_location_rounded,
                  tooltip: 'My Location',
                  onTap: _centerDriverLocation,
                ),
                const SizedBox(height: 8),
                _buildMapControlBtn(
                  icon: Icons.tune_rounded,
                  tooltip: AppStrings.get('filter_title'),
                  onTap: _openFilterSheet,
                  badge: _filter.activeCount,
                ),
              ],
            ),
          ),

          // Speed in a glass disc above the trip card, the way Waze shows it.
          if (_isNavigatingRoute)
            Positioned(
              left: 16,
              bottom: 192,
              child: GlassEntrance(
                child: ClipOval(
                  child: BackdropFilter(
                    filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
                    child: Container(
                      width: 74,
                      height: 74,
                      decoration: glassDecoration(radius: 37).copyWith(
                        color: context.palette.card.withValues(alpha: 0.6),
                      ),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Text(
                            '${_userSpeedKmH.toInt()}',
                            style: TextStyle(
                              fontSize: 24,
                              height: 1,
                              fontWeight: FontWeight.w800,
                              color: context.palette.ink,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            AppStrings.get('unit_kmh'),
                            style: TextStyle(
                              fontSize: 12.5,
                              color: context.palette.inkMuted,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),

          // 4. Waze-style trip card while navigating: arrival, minutes and
          // distance on glass, and the stop action under them.
          if (_isNavigatingRoute)
            Positioned(
              bottom: 16,
              left: 16,
              // Stops short of the bottom-right corner, where the assistant
              // button rests by default.
              right: 80,
              child: GlassEntrance(
                child: GlassPanel(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // How much the traffic adds, Google Maps style.
                      if (_route != null &&
                          _route!.trafficDelay.inMinutes >= 1) ...[
                        Row(
                          children: [
                            Container(
                              width: 8,
                              height: 8,
                              decoration: BoxDecoration(
                                color: _trafficJam,
                                shape: BoxShape.circle,
                                boxShadow: [
                                  BoxShadow(
                                    color: _trafficJam.withValues(alpha: 0.7),
                                    blurRadius: 6,
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              AppStrings.get('nav_traffic_delay').replaceFirst(
                                '{min}',
                                '${_route!.trafficDelay.inMinutes}',
                              ),
                              style: const TextStyle(
                                color: _trafficJam,
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                      ],
                      GlassStatStrip(
                        items: <(String, String)>[
                          (
                            _route == null
                                ? '—'
                                : _clock(DateTime.now().add(_route!.duration)),
                            AppStrings.get('nav_arrival'),
                          ),
                          (
                            _route == null
                                ? '—'
                                : '${_route!.duration.inMinutes.clamp(1, 9999)}',
                            AppStrings.get('unit_min'),
                          ),
                          (
                            (_route == null
                                    ? navDistanceKm
                                    : _route!.distanceMeters / 1000)
                                .toStringAsFixed(1),
                            AppStrings.get('unit_km'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      SizedBox(
                        height: 48,
                        child: ElevatedButton.icon(
                          onPressed: _stopNavigation,
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AppTheme.errorRed,
                            foregroundColor: Colors.white,
                            elevation: 0,
                            shape: const StadiumBorder(),
                          ),
                          icon: const Icon(Icons.stop_rounded, size: 20),
                          label: Text(
                            AppStrings.get(
                              routeActionLabelKey(isNavigating: true),
                            ),
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  /// 24-hour «HH:mm» for the arrival time.
  String _clock(DateTime t) =>
      '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

  Widget _buildMapControlBtn({
    required IconData icon,
    required String tooltip,
    required VoidCallback onTap,
    int badge = 0,
  }) {
    final AppPalette palette = context.palette;

    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Stack(
          clipBehavior: Clip.none,
          children: <Widget>[
            ClipOval(
              // Solid fill rather than a blur: four blurred buttons over a
              // moving map cost a re-blur each per frame.
              child: Container(
                padding: const EdgeInsets.all(11),
                decoration: badge > 0
                    ? const BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: GlassTones.primary,
                      )
                    : glassDecoration(
                        radius: 30,
                      ).copyWith(color: palette.card.withValues(alpha: 0.88)),
                child: Icon(
                  icon,
                  color: badge > 0 ? Colors.white : palette.ink,
                  size: 20,
                ),
              ),
            ),
            // How many plugs the map is narrowed to, so an active filter is
            // obvious without opening the sheet.
            if (badge > 0)
              Positioned(
                right: -2,
                top: -2,
                child: Container(
                  width: 17,
                  height: 17,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: palette.accent,
                    shape: BoxShape.circle,
                    border: Border.all(color: palette.card, width: 1.5),
                  ),
                  child: Text(
                    '$badge',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 9.5,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Linear interpolation between two coordinates, for camera flights. Short
/// hops only — fine across a city, not across the antimeridian.
class LatLngTween extends Tween<LatLng> {
  LatLngTween({required LatLng begin, required LatLng end})
    : super(begin: begin, end: end);

  @override
  LatLng lerp(double t) => LatLng(
    begin!.latitude + (end!.latitude - begin!.latitude) * t,
    begin!.longitude + (end!.longitude - begin!.longitude) * t,
  );
}
