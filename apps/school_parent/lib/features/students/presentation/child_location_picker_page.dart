import 'dart:async';

import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:school_shared/school_shared.dart';

/// Long enough that ordinary typing never fires one request per character,
/// short enough that results still feel like they are keeping up.
const _searchDebounce = Duration(milliseconds: 400);

/// A single letter is never specific enough to spend a request on.
const _minSearchLength = 2;

/// Results overlay the map rather than replacing it, so the list stays
/// glanceable instead of pushing the map off screen.
const _maxSearchResults = 5;

/// A parent's own location picker for proposing a pickup/drop-off location
/// (Feature: Parent can add child location) — search for the place, tap the
/// map, or use the device's current location, then submit. The parent's
/// pick stays a *proposal*: the school still reviews it before it becomes
/// official, which is why this returns a plain [LatLng] via [Navigator.pop]
/// (or `null`) rather than writing anything itself.
class ChildLocationPickerPage extends StatefulWidget {
  const ChildLocationPickerPage({
    super.key,
    required this.studentName,
    this.initialPosition,
  });

  final String studentName;
  final LatLng? initialPosition;

  @override
  State<ChildLocationPickerPage> createState() =>
      _ChildLocationPickerPageState();
}

class _ChildLocationPickerPageState extends State<ChildLocationPickerPage> {
  static const _fallbackCenter = LatLng(30.0444, 31.2357);

  late LatLng? _picked = widget.initialPosition;
  GoogleMapController? _mapController;
  bool _locating = false;

  /// What the picked point actually is, so the confirmation bar can name
  /// the place rather than showing the parent two decimal numbers.
  PlaceResult? _pickedPlace;
  bool _describing = false;
  int _describeGeneration = 0;

  final _searchController = TextEditingController();
  List<PlaceResult> _results = const [];
  bool _searching = false;
  String? _searchError;
  // Distinguishes "not searched yet" (show nothing) from "searched and
  // there is genuinely nothing" (show an empty state).
  bool _searchedEmpty = false;
  Timer? _debounce;
  // Only the newest search's response is applied, so a slow earlier
  // response can never overwrite a newer one.
  int _searchGeneration = 0;

  @override
  void initState() {
    super.initState();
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

  bool get _showingSearchPanel =>
      _results.isNotEmpty || _searchError != null || _searchedEmpty;

  void _onQueryChanged(String query) {
    _debounce?.cancel();
    final trimmed = query.trim();

    if (trimmed.length < _minSearchLength) {
      setState(() {
        _results = const [];
        _searchError = null;
        _searching = false;
        _searchedEmpty = false;
      });
      return;
    }

    // Results belonging to a query the parent has since changed are
    // cleared the instant a new search is queued, not when it resolves.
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
    _debounce?.cancel();
    _searchGeneration++;
    // The result already carries name and address, so no reverse lookup is
    // needed; bumping the generation stops an earlier in-flight lookup
    // from overwriting it.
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

  /// Names a point picked by tapping or by GPS. Failures stay silent: the
  /// pin is already placed and submittable, so a lookup that didn't work
  /// is a missing label, not an error worth blocking the parent on.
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
            es: 'Active los servicios de ubicación e inténtelo de nuevo.',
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
      // Denied "don't ask again" — Android will not show its own prompt a
      // second time, so system settings is the only way out, and the
      // snackbar offers it directly rather than asking the parent to guess
      // where. A plain (still-recoverable) denial gets the same message
      // without the action, since asking again next time is a normal path.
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
                "utiliser votre position actuelle.",
            es:
                'Se necesita permiso de ubicación para usar su ubicación '
                'actual.',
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
          es: 'No se pudo obtener su ubicación actual.',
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
        title: Text(
          S(
            'New location for ${widget.studentName}',
            'موقع جديد لـ ${widget.studentName}',
            fr: 'Nouvel emplacement pour ${widget.studentName}',
            es: 'Nueva ubicación para ${widget.studentName}',
          ).of(context),
        ),
        actions: [
          Padding(
            padding: const EdgeInsetsDirectional.only(end: AppSpacing.lg),
            child: Center(
              child: AppButton.primary(
                label: const S(
                  'Submit',
                  'إرسال',
                  fr: 'Envoyer',
                  es: 'Enviar',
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
                      onChanged: _onQueryChanged,
                      // Search already fires while typing; this only skips
                      // the remaining debounce when the parent presses the
                      // keyboard's search key.
                      onSubmitted: (value) {
                        _debounce?.cancel();
                        final trimmed = value.trim();
                        if (trimmed.length >= _minSearchLength) {
                          _search(trimmed);
                        }
                      },
                      textInputAction: TextInputAction.search,
                      decoration: InputDecoration(
                        hintText: const S(
                          'Search for a place',
                          'دور على مكان',
                          fr: 'Rechercher un lieu',
                          es: 'Buscar un lugar',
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
                                tooltip: const S(
                                  'Clear',
                                  'مسح',
                                  fr: 'Effacer',
                                  es: 'Borrar',
                                ).of(context),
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
                    ),
                  ),
                  if (_searchError != null)
                    _SearchPanel(
                      child: Text(
                        _searchError!,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.textMuted,
                        ),
                      ),
                    )
                  else if (_results.isNotEmpty)
                    _SearchPanel(
                      padding: EdgeInsets.zero,
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxHeight: 240),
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
                      ),
                    )
                  else if (_searchedEmpty)
                    _SearchPanel(
                      child: Text(
                        const S(
                          'No matching places found.',
                          'مفيش أماكن مطابقة.',
                          fr: 'Aucun lieu correspondant trouvé.',
                          es: 'No se encontraron lugares coincidentes.',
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
              heroTag: 'child-location-picker-my-location',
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
                              'Search, use your location, or tap the map — '
                                  'your school reviews it before it becomes '
                                  'official.',
                              'دور، استخدم موقعك، أو دوس على الخريطة — '
                                  'مدرستك بتراجعها قبل ما تبقى رسمية.',
                              fr:
                                  'Recherchez, utilisez votre position ou '
                                  "touchez la carte — votre école l'examine "
                                  "avant qu'elle ne devienne officielle.",
                              es:
                                  'Busque, use su ubicación o toque el mapa — '
                                  'su escuela la revisa antes de que sea '
                                  'oficial.',
                            ).of(context),
                            textAlign: TextAlign.center,
                            style: theme.textTheme.bodySmall?.copyWith(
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

/// The white card the search error/results/empty states all share.
class _SearchPanel extends StatelessWidget {
  const _SearchPanel({
    required this.child,
    this.padding = const EdgeInsets.all(AppSpacing.md),
  });

  final Widget child;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(top: AppSpacing.xs),
      padding: padding,
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(AppRadius.md),
        boxShadow: AppShadows.level1(colors.textPrimary),
      ),
      child: child,
    );
  }
}

/// The confirmation line for the pinned point — the place by name, with
/// coordinates kept only as a small secondary line so an obviously wrong
/// pin is still easy to spot.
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

/// Owns every tap in the map's footprint while a search panel is open, so a
/// tap outside the dropdown dismisses it instead of reaching the map — and,
/// on the web build, so the tap cannot fall through to Google's own
/// platform view (see the admin picker's copy of this widget for the full
/// root-cause note). The [ColoredBox] is what makes that reliable: a
/// paint-less `GestureDetector` is not guaranteed a compositing layer above
/// a platform view.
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
