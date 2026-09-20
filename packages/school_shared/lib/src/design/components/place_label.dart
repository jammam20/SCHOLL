import 'package:flutter/material.dart';

import '../../data/place_search_service.dart';
import '../app_settings.dart';

/// Shows a saved coordinate as the place it actually is — "مدرسة ابن مسعود
/// الخاصة، الخليفة، محافظة القاهرة" — instead of two decimal numbers, which
/// tell a school administrator nothing about whether the point is right.
///
/// The coordinates stay visible underneath, deliberately: they are what is
/// stored and what the proximity rules run against, so hiding them would
/// make an obviously-wrong pin harder to catch. They are just no longer the
/// primary label.
///
/// Falls back to the coordinates alone when the lookup fails or the point
/// has no known address (open desert, water) — never to an error, since the
/// surrounding screen works fine without a name.
class PlaceLabel extends StatefulWidget {
  const PlaceLabel({
    super.key,
    required this.latitude,
    required this.longitude,
    this.style,
    this.coordinateStyle,
    this.textAlign,
  });

  final double latitude;
  final double longitude;
  final TextStyle? style;
  final TextStyle? coordinateStyle;
  final TextAlign? textAlign;

  @override
  State<PlaceLabel> createState() => _PlaceLabelState();
}

class _PlaceLabelState extends State<PlaceLabel> {
  PlaceResult? _place;
  bool _loading = true;

  // Resolved from didChangeDependencies rather than initState: the lookup
  // needs the current locale, and reading an inherited widget during
  // initState is not allowed — it threw, was swallowed by the catch below,
  // and left the label showing bare coordinates, which is the exact thing
  // this widget exists to avoid.
  ({double lat, double lng})? _resolvedFor;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final point = (lat: widget.latitude, lng: widget.longitude);
    if (_resolvedFor == point) return;
    _resolvedFor = point;
    _resolve();
  }

  @override
  void didUpdateWidget(PlaceLabel oldWidget) {
    super.didUpdateWidget(oldWidget);
    final point = (lat: widget.latitude, lng: widget.longitude);
    if (_resolvedFor == point) return;
    _resolvedFor = point;
    _resolve();
  }

  Future<void> _resolve() async {
    setState(() => _loading = true);
    try {
      final place = await PlaceSearchService.describePoint(
        (lat: widget.latitude, lng: widget.longitude),
        languageCode: Localizations.localeOf(context).languageCode,
      );
      if (!mounted) return;
      setState(() {
        _place = place;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final coordinates = Directionality(
      textDirection: TextDirection.ltr,
      child: Text(
        '${widget.latitude.toStringAsFixed(5)}, '
        '${widget.longitude.toStringAsFixed(5)}',
        textAlign: widget.textAlign,
        style: widget.coordinateStyle ?? theme.textTheme.bodySmall,
      ),
    );

    final place = _place;
    return Column(
      crossAxisAlignment: widget.textAlign == TextAlign.center
          ? CrossAxisAlignment.center
          : CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (place != null)
          Text(
            place.fullLabel,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            textAlign: widget.textAlign,
            style: widget.style ?? theme.textTheme.bodyMedium,
          )
        else if (_loading)
          Text(
            const S(
              'Finding this place…',
              'بندور على المكان ده…',
              fr: 'Recherche du lieu…',
              es: 'Buscando este lugar…',
            ).of(context),
            textAlign: widget.textAlign,
            style: widget.style ?? theme.textTheme.bodyMedium,
          ),
        coordinates,
      ],
    );
  }
}
