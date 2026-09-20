import 'dart:async';

import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:school_shared/school_shared.dart';

/// How long to wait after the last keystroke before actually searching —
/// long enough that ordinary typing speed never fires one request per
/// character, short enough that the results still feel like they're
/// keeping up (Feature: Map Search — search-as-you-type).
const _searchDebounce = Duration(milliseconds: 400);

/// Below this, a query is treated the same as empty: a single letter is
/// never a specific-enough address to spend an API call finding matches
/// for, and would otherwise return a page of near-random results.
const _minSearchLength = 2;

/// Results are a live map overlay, not a search-engine results page — five
/// keeps the list glanceable and on-screen alongside the map itself, since
/// showing more would push the map down or require its own scroll.
const _maxSearchResults = 5;

/// Full-screen "pick a location" picker (Feature: Map Search) — tap the map
/// directly, search an address, or use the device's current location; every
/// path ends the same way: a pin on the map the user can still drag/re-tap
/// before confirming. Returns the picked [LatLng] via [Navigator.pop], or
/// `null` if the user backs out.
class LocationPickerPage extends StatefulWidget {
  const LocationPickerPage({
    super.key,
    this.initialPosition,
    required this.title,
  });

  final LatLng? initialPosition;
  final String title;

  @override
  State<LocationPickerPage> createState() => _LocationPickerPageState();
}

class _LocationPickerPageState extends State<LocationPickerPage> {
  // Cairo, as a reasonable default center when nothing's been picked yet.
  static const _fallbackCenter = LatLng(30.0444, 31.2357);

  late LatLng? _picked = widget.initialPosition;
  GoogleMapController? _mapController;

  /// What the picked point actually *is* — resolved by search or by
  /// reverse-geocoding a tap, so the confirmation bar can name the place
  /// instead of showing the admin two decimal numbers. Null while it is
  /// still being looked up, or when the point has no known address.
  PlaceResult? _pickedPlace;
  bool _describing = false;
  int _describeGeneration = 0;

  final _searchController = TextEditingController();
  List<PlaceResult> _results = const [];
  bool _searching = false;
  bool _locating = false;
  String? _searchError;
  // Distinguishes "haven't searched this query yet" (show nothing) from
  // "searched it and there's genuinely nothing there" (show an empty
  // state) — both look like `_results.isEmpty`, but only one of them is
  // worth telling the admin about.
  bool _searchedEmpty = false;

  Timer? _debounce;
  // Bumped on every new search kicked off; a response is only applied if
  // it's still the most recent one requested. Without this, a slow response
  // to an earlier keystroke can land *after* a faster response to a later
  // one and overwrite it with stale results — a classic debounce race,
  // and exactly what Requirement B's "clean cancellation" calls for.
  int _searchGeneration = 0;

  @override
  void initState() {
    super.initState();
    // Reopening the picker on an already-saved location should show where
    // that location *is*, not repeat the coordinates back at the admin.
    if (widget.initialPosition != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _describePicked(widget.initialPosition!);
      });
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  String get _languageCode => Localizations.localeOf(context).languageCode;

  /// Names the point the admin just picked. Failures are silent on purpose:
  /// the pin is already placed and savable, so a lookup that didn't work is
  /// a missing label, not an error worth blocking on.
  Future<void> _describePicked(LatLng position) async {
    final generation = ++_describeGeneration;
    setState(() {
      _pickedPlace = null;
      _describing = true;
    });
    try {
      final place = await PlaceSearchService.describePoint((
        lat: position.latitude,
        lng: position.longitude,
      ), languageCode: _languageCode);
      if (!mounted || generation != _describeGeneration) return;
      setState(() {
        _pickedPlace = place;
        _describing = false;
      });
    } catch (_) {
      if (!mounted || generation != _describeGeneration) return;
      setState(() => _describing = false);
    }
  }

  /// The localized message for a search that could not run.
  String _failureMessage(PlaceSearchFailure failure) {
    return switch (failure) {
      PlaceSearchFailure.noApiKey => const S(
        'Location search is unavailable in this build.',
        'البحث عن المواقع غير متاح في النسخة دي.',
        fr: "La recherche de lieux n'est pas disponible dans cette version.",
        es: 'La búsqueda de ubicaciones no está disponible en esta versión.',
      ).of(context),
      PlaceSearchFailure.network => const S(
        "Couldn't reach the location search service — check your connection.",
        'معرفناش نوصل لخدمة البحث — اتأكد من الاتصال.',
        fr:
            'Impossible de joindre le service de recherche — vérifiez votre '
            'connexion.',
        es:
            'No se pudo conectar con el servicio de búsqueda — comprueba tu '
            'conexión.',
      ).of(context),
      PlaceSearchFailure.denied || PlaceSearchFailure.unknown => const S(
        "Couldn't search for that location right now.",
        'معرفناش ندور على الموقع ده دلوقتي.',
        fr: 'Impossible de rechercher ce lieu pour le moment.',
        es: 'No se pudo buscar esa ubicación en este momento.',
      ).of(context),
    };
  }

  /// Called on every keystroke (Feature: Map Search — search-as-you-type).
  /// Debounces the actual network call; everything *visible* (clearing
  /// stale results, the loading spinner) happens immediately so typing
  /// itself never looks stuck showing an old query's answer.
  void _onQueryChanged(String query) {
    _debounce?.cancel();
    final trimmed = query.trim();

    if (trimmed.length < _minSearchLength) {
      // Requirement B: no call for empty/very short input — and any
      // results already on screen belong to a longer query the user has
      // since deleted, so they go too rather than lingering.
      setState(() {
        _results = const [];
        _searchError = null;
        _searching = false;
        _searchedEmpty = false;
      });
      return;
    }

    // Requirement B: never leave a previous query's results on screen once
    // the query itself has changed — cleared the instant a new search is
    // queued, not only once the new one resolves.
    setState(() {
      _results = const [];
      _searchError = null;
      _searching = true;
      _searchedEmpty = false;
    });
    _debounce = Timer(_searchDebounce, () => _search(trimmed));
  }

  Future<void> _search(String query) async {
    final generation = ++_searchGeneration;
    try {
      final results = await PlaceSearchService.search(
        query,
        languageCode: _languageCode,
      );
      if (!mounted || generation != _searchGeneration) return;
      setState(() {
        _results = results.take(_maxSearchResults).toList();
        _searching = false;
        _searchedEmpty = _results.isEmpty;
      });
    } on PlaceSearchException catch (e) {
      if (!mounted || generation != _searchGeneration) return;
      setState(() {
        _results = const [];
        _searching = false;
        _searchError = _failureMessage(e.failure);
      });
    } catch (_) {
      if (!mounted || generation != _searchGeneration) return;
      setState(() {
        _results = const [];
        _searching = false;
        _searchError = _failureMessage(PlaceSearchFailure.unknown);
      });
    }
  }

  /// Whether a search dropdown panel (results, error, or empty state) is
  /// currently on screen — the window during which [_SearchResultsBarrier]
  /// must own every tap in its footprint (see that class's doc comment for
  /// why).
  bool get _showingSearchPanel =>
      _results.isNotEmpty || _searchError != null || _searchedEmpty;

  /// Closes whichever search panel is open without touching the typed
  /// query — the same "tap elsewhere closes the dropdown, keeps what you
  /// typed" behavior any address/autocomplete field has. Cancels any
  /// in-flight search the same way [_selectResult] does, so a slow
  /// response can't reopen the panel after this dismissal.
  void _dismissSearchPanel() {
    _debounce?.cancel();
    _searchGeneration++;
    setState(() {
      _results = const [];
      _searchError = null;
      _searchedEmpty = false;
      _searching = false;
    });
  }

  void _selectResult(PlaceResult result) {
    // Cancels whatever debounced/in-flight search this selection came
    // from — otherwise a slow response could still land after the box is
    // cleared and silently repopulate the (now irrelevant) results list.
    _debounce?.cancel();
    _searchGeneration++;
    // The search result already carries the place's name and address, so
    // no reverse lookup is needed — and bumping the generation stops an
    // earlier tap's in-flight lookup from overwriting this one.
    _describeGeneration++;
    final position = LatLng(result.position.lat, result.position.lng);
    setState(() {
      _picked = position;
      _pickedPlace = result;
      _describing = false;
      _results = const [];
      _searching = false;
      _searchError = null;
      _searchedEmpty = false;
      _searchController.clear();
    });
    _mapController?.animateCamera(CameraUpdate.newLatLngZoom(position, 16));
  }

  Future<void> _useMyLocation() async {
    setState(() => _locating = true);
    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        if (!mounted) return;
        AppSnackbar.warning(
          context,
          const S(
            'Turn on location services and try again.',
            'شغّل خدمة الموقع وجرب تاني.',
            fr: 'Activez les services de localisation et réessayez.',
            es: 'Activa los servicios de ubicación e inténtalo de nuevo.',
          ).of(context),
          actionLabel: const S(
            'Open settings',
            'فتح الإعدادات',
            fr: 'Ouvrir les réglages',
            es: 'Abrir configuración',
          ).of(context),
          onAction: Geolocator.openLocationSettings,
        );
        return;
      }

      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      // Denied "don't ask again" — the OS prompt will not reappear, so
      // system settings is the only way out, offered directly. A plain
      // (still-recoverable) denial gets the message without the action,
      // since a later retry can ask again normally.
      if (permission == LocationPermission.deniedForever) {
        if (!mounted) return;
        AppSnackbar.warning(
          context,
          const S(
            'Location permission is needed. Enable it from your device '
                'settings.',
            'محتاجين إذن الموقع. فعّله من إعدادات الجهاز.',
            fr:
                "L'autorisation de localisation est nécessaire. Activez-la "
                'dans les réglages de votre appareil.',
            es:
                'Se necesita el permiso de ubicación. Actívalo en los '
                'ajustes de tu dispositivo.',
          ).of(context),
          actionLabel: const S(
            'Open settings',
            'فتح الإعدادات',
            fr: 'Ouvrir les réglages',
            es: 'Abrir configuración',
          ).of(context),
          onAction: Geolocator.openAppSettings,
        );
        return;
      }
      if (permission == LocationPermission.denied) {
        if (!mounted) return;
        AppSnackbar.warning(
          context,
          const S(
            'Location permission is needed to use your current '
                'location.',
            'محتاجين إذن الموقع عشان نستخدم موقعك الحالي.',
            fr:
                "L'autorisation de localisation est nécessaire pour "
                'utiliser votre position actuelle.',
            es:
                'Se necesita el permiso de ubicación para usar tu '
                'ubicación actual.',
          ).of(context),
        );
        return;
      }

      final position = await Geolocator.getCurrentPosition();
      final here = LatLng(position.latitude, position.longitude);
      if (!mounted) return;
      setState(() => _picked = here);
      unawaited(_describePicked(here));
      _mapController?.animateCamera(CameraUpdate.newLatLngZoom(here, 16));
    } catch (_) {
      if (!mounted) return;
      AppSnackbar.error(
        context,
        const S(
          "Couldn't get your current location.",
          'معرفناش نجيب موقعك الحالي.',
          fr: "Impossible d'obtenir votre position actuelle.",
          es: 'No se pudo obtener tu ubicación actual.',
        ).of(context),
      );
    } finally {
      if (mounted) setState(() => _locating = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final theme = Theme.of(context);
    // The map stays full-bleed to the bottom edge, so the controls floating
    // over it are the ones that have to clear the gesture-navigation bar —
    // wrapping the whole body in a SafeArea would leave a dead strip of
    // scaffold colour under the map instead.
    final bottomInset = MediaQuery.viewPaddingOf(context).bottom;

    return Scaffold(
      appBar: AppBar(
        title: Text(widget.title),
        actions: [
          Padding(
            padding: const EdgeInsetsDirectional.only(end: AppSpacing.lg),
            child: Center(
              child: AppButton.primary(
                label: const S(
                  'Save',
                  'حفظ',
                  fr: 'Enregistrer',
                  es: 'Guardar',
                ).of(context),
                onPressed: _picked == null
                    ? null
                    : () => Navigator.pop(context, _picked),
              ),
            ),
          ),
        ],
      ),
      body: Stack(
        children: [
          GoogleMap(
            onMapCreated: (controller) => _mapController = controller,
            initialCameraPosition: CameraPosition(
              target: widget.initialPosition ?? _fallbackCenter,
              zoom: widget.initialPosition == null ? 11 : 16,
            ),
            onTap: (position) {
              setState(() {
                _picked = position;
                _results = const [];
              });
              unawaited(_describePicked(position));
            },
            markers: {
              if (_picked != null)
                Marker(markerId: const MarkerId('picked'), position: _picked!),
            },
          ),
          if (_showingSearchPanel)
            _SearchResultsBarrier(onDismiss: _dismissSearchPanel),
          // Feature: Map Search — an address search box that overlays the
          // map, with its results dropped directly beneath it.
          PositionedDirectional(
            start: AppSpacing.lg,
            end: AppSpacing.lg,
            top: AppSpacing.lg,
            // Sits over the map's platform view, so it needs to own its own
            // pointer events on web — see [MapOverlay].
            child: MapOverlay(
              child: Column(
                children: [
                  Material(
                    elevation: 2,
                    borderRadius: BorderRadius.circular(AppRadius.lg),
                    color: colors.surface,
                    child: TextField(
                      controller: _searchController,
                      // Requirement B: search fires as the admin types
                      // (debounced in _onQueryChanged) — `onSubmitted` stays
                      // wired too so pressing enter/search on a software
                      // keyboard doesn't have to wait out the debounce.
                      onSubmitted: (value) {
                        _debounce?.cancel();
                        final trimmed = value.trim();
                        if (trimmed.length >= _minSearchLength) {
                          _search(trimmed);
                        }
                      },
                      decoration: InputDecoration(
                        hintText: const S(
                          'Search for a location',
                          'دور على موقع',
                          fr: 'Rechercher un lieu',
                          es: 'Buscar una ubicación',
                        ).of(context),
                        prefixIcon: const Icon(Icons.search),
                        suffixIcon: _searching
                            ? const Padding(
                                padding: EdgeInsets.all(14),
                                child: SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                ),
                              )
                            : _searchController.text.isEmpty
                            ? null
                            : IconButton(
                                icon: const Icon(Icons.close),
                                onPressed: () {
                                  _debounce?.cancel();
                                  _searchGeneration++;
                                  _searchController.clear();
                                  setState(() {
                                    _results = const [];
                                    _searchError = null;
                                    _searching = false;
                                    _searchedEmpty = false;
                                  });
                                },
                              ),
                        filled: true,
                        fillColor: colors.surface,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(AppRadius.lg),
                          borderSide: BorderSide.none,
                        ),
                      ),
                      onChanged: _onQueryChanged,
                    ),
                  ),
                  if (_searchError != null)
                    Container(
                      width: double.infinity,
                      margin: const EdgeInsets.only(top: AppSpacing.xs),
                      padding: const EdgeInsets.all(AppSpacing.md),
                      decoration: BoxDecoration(
                        color: colors.surface,
                        borderRadius: BorderRadius.circular(AppRadius.md),
                        boxShadow: AppShadows.level1(colors.textPrimary),
                      ),
                      child: Text(
                        _searchError!,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.textMuted,
                        ),
                      ),
                    )
                  else if (_results.isNotEmpty)
                    Container(
                      margin: const EdgeInsets.only(top: AppSpacing.xs),
                      constraints: const BoxConstraints(maxHeight: 240),
                      decoration: BoxDecoration(
                        color: colors.surface,
                        borderRadius: BorderRadius.circular(AppRadius.md),
                        boxShadow: AppShadows.level1(colors.textPrimary),
                      ),
                      child: ListView.separated(
                        shrinkWrap: true,
                        padding: const EdgeInsets.symmetric(
                          vertical: AppSpacing.xs,
                        ),
                        itemCount: _results.length,
                        separatorBuilder: (_, _) => const Divider(height: 1),
                        itemBuilder: (_, index) {
                          final result = _results[index];
                          return ListTile(
                            dense: true,
                            leading: const Icon(Icons.place_outlined),
                            title: Text(
                              result.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            subtitle: result.address.isEmpty
                                ? null
                                : Text(
                                    result.address,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                            onTap: () => _selectResult(result),
                          );
                        },
                      ),
                    )
                  else if (_searchedEmpty)
                    // Requirement B: an explicit "nothing found" rather than
                    // the search box just going quiet, which reads as broken
                    // rather than as an answer.
                    Container(
                      width: double.infinity,
                      margin: const EdgeInsets.only(top: AppSpacing.xs),
                      padding: const EdgeInsets.all(AppSpacing.md),
                      decoration: BoxDecoration(
                        color: colors.surface,
                        borderRadius: BorderRadius.circular(AppRadius.md),
                        boxShadow: AppShadows.level1(colors.textPrimary),
                      ),
                      child: Text(
                        const S(
                          'No matching locations found.',
                          'مفيش مواقع مطابقة.',
                          fr: 'Aucun lieu correspondant trouvé.',
                          es: 'No se encontraron ubicaciones coincidentes.',
                        ).of(context),
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.textMuted,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          PositionedDirectional(
            end: AppSpacing.lg,
            bottom: 96 + bottomInset,
            child: FloatingActionButton.small(
              heroTag: 'location-picker-my-location',
              tooltip: const S(
                'My location',
                'موقعي',
                fr: 'Ma position',
                es: 'Mi ubicación',
              ).of(context),
              onPressed: _locating ? null : _useMyLocation,
              child: _locating
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.my_location),
            ),
          ),
          PositionedDirectional(
            start: AppSpacing.lg,
            end: AppSpacing.lg,
            bottom: AppSpacing.lg + bottomInset,
            child: Container(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.lg,
                vertical: AppSpacing.md,
              ),
              decoration: BoxDecoration(
                color: colors.surface,
                borderRadius: BorderRadius.circular(AppRadius.lg),
                boxShadow: AppShadows.level1(colors.textPrimary),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    _picked == null
                        ? Icons.touch_app_outlined
                        : Icons.location_on,
                    size: 20,
                    color: _picked == null ? colors.textSecondary : colors.info,
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(
                    child: _picked == null
                        ? Text(
                            const S(
                              'Search, use your location, or tap the map to '
                                  'drop a pin.',
                              'دور، استخدم موقعك، أو دوس على الخريطة عشان '
                                  'تحط دبوس.',
                              fr:
                                  'Recherchez, utilisez votre position, ou '
                                  'touchez la carte pour placer un repère.',
                              es:
                                  'Busca, usa tu ubicación o toca el mapa '
                                  'para colocar un marcador.',
                            ).of(context),
                            textAlign: TextAlign.center,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: colors.textPrimary,
                            ),
                          )
                        : _PickedPlaceLabel(
                            place: _pickedPlace,
                            position: _picked!,
                            describing: _describing,
                          ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The confirmation line for whatever point is currently pinned. Shows the
/// place by name (Feature: Map Search — show the place, not lat/long), with
/// the coordinates kept only as a small secondary line: they are what
/// actually gets saved, so hiding them entirely would make an obviously
/// wrong pin harder to spot, but they are no longer the primary label.
class _PickedPlaceLabel extends StatelessWidget {
  const _PickedPlaceLabel({
    required this.place,
    required this.position,
    required this.describing,
  });

  final PlaceResult? place;
  final LatLng position;
  final bool describing;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final theme = Theme.of(context);
    final coordinates = Directionality(
      textDirection: TextDirection.ltr,
      child: Text(
        '${position.latitude.toStringAsFixed(5)}, '
        '${position.longitude.toStringAsFixed(5)}',
        textAlign: TextAlign.center,
        style: theme.textTheme.bodySmall?.copyWith(color: colors.textMuted),
      ),
    );

    if (place == null) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            describing
                ? const S(
                    'Finding this place…',
                    'بندور على المكان ده…',
                    fr: 'Recherche du lieu…',
                    es: 'Buscando este lugar…',
                  ).of(context)
                : const S(
                    'Dropped pin',
                    'دبوس على الخريطة',
                    fr: 'Repère placé',
                    es: 'Marcador colocado',
                  ).of(context),
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: colors.textPrimary,
              fontWeight: FontWeight.w600,
            ),
          ),
          coordinates,
        ],
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          place!.name,
          textAlign: TextAlign.center,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.bodyMedium?.copyWith(
            color: colors.textPrimary,
            fontWeight: FontWeight.w600,
          ),
        ),
        if (place!.address.isNotEmpty)
          Text(
            place!.address,
            textAlign: TextAlign.center,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodySmall?.copyWith(
              color: colors.textSecondary,
            ),
          ),
        coordinates,
      ],
    );
  }
}

/// Owns every tap inside the map's rectangle while a search panel is open:
/// a tap on a result reaches that result, and a tap anywhere else closes
/// the panel instead of reaching the map.
///
/// It has to be a [MapOverlay] (a `PointerInterceptor`) rather than a plain
/// `GestureDetector`, for the reason documented on that widget: on Flutter
/// Web the map is a platform view whose DOM element has
/// `pointer-events: auto`, while the canvas holding everything Flutter
/// draws *above* it has `pointer-events: none` — verified by reading the
/// live DOM. So the browser routes clicks in this area to Google's map no
/// matter where this widget sits in the `Stack`, and no combination of
/// [HitTestBehavior.opaque] or forced painting changes it. Earlier attempts
/// that relied on those only appeared to work, which is exactly the
/// intermittent "sometimes the tap hits the map" symptom this fixes.
///
/// Mounted only while a results/error/empty panel is on screen, and
/// removed the moment a result is picked or the panel is dismissed — so
/// pan, zoom, recenter and direct map taps behave normally the rest of the
/// time.
class _SearchResultsBarrier extends StatelessWidget {
  const _SearchResultsBarrier({required this.onDismiss});

  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    return Positioned.fill(
      child: MapOverlay(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onDismiss,
          child: ColoredBox(color: Colors.black.withValues(alpha: 0.02)),
        ),
      ),
    );
  }
}
