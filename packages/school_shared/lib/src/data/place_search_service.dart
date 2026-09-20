import 'dart:convert';

import 'package:http/http.dart' as http;

import '../utils/geo.dart';
import 'maps_api_key_stub.dart'
    if (dart.library.js_interop) 'maps_api_key_web.dart'
    as key_source;

/// Egypt's bounding box, used as a hard `locationRestriction` on every
/// place search (Feature: Map Search — Egypt-only). This is a *source-side*
/// restriction: Google never returns an out-of-country match in the first
/// place, so there is no client-side filtering step that could let one slip
/// through, and no wasted result slot. Slightly generous on every side so
/// border towns and the Sinai/Halayib edges are not clipped.
const _egyptSouthWest = (lat: 21.5, lng: 24.5);
const _egyptNorthEast = (lat: 32.0, lng: 37.2);

/// Requested from Google directly rather than trimmed locally, so the
/// response itself stays small.
const _maxResults = 5;

/// Why a place search could not run — kept as a reason rather than a
/// message so the UI layer supplies the localized text (the data layer has
/// no business hardcoding a user-facing English string).
enum PlaceSearchFailure {
  /// No Maps key is available to this build (see maps_api_key_stub.dart).
  noApiKey,

  /// Network/transport problem, or Google returned a non-200.
  network,

  /// The key is real but rejected — wrong restriction, billing off, or the
  /// API not enabled on the project.
  denied,
  unknown,
}

class PlaceSearchException implements Exception {
  const PlaceSearchException(this.failure);
  final PlaceSearchFailure failure;
  @override
  String toString() => 'PlaceSearchException(${failure.name})';
}

/// One place a user can pick: a human-readable name plus the address that
/// disambiguates it, never bare coordinates (Feature: Map Search — show the
/// place, not lat/long).
class PlaceResult {
  const PlaceResult({
    required this.name,
    required this.address,
    required this.position,
  });

  /// Short, specific name — "مدرسة بن مسعود", "شارع عباس العقاد".
  final String name;

  /// The rest of the formatted address: area, city, governorate.
  final String address;

  final GeoPoint position;

  /// Everything on one line, for places that are stored or read back as a
  /// single string.
  String get fullLabel => address.isEmpty ? name : '$name، $address';

  /// One entry of a Places API (New) `places:searchText` response. Returns
  /// null for a place with no usable coordinates or no name at all, which
  /// the caller drops rather than showing an unpickable row.
  static PlaceResult? fromPlacesJson(Map<String, dynamic> place) {
    final location = place['location'] as Map<String, dynamic>?;
    final lat = (location?['latitude'] as num?)?.toDouble();
    final lng = (location?['longitude'] as num?)?.toDouble();
    if (lat == null || lng == null) return null;

    final name =
        ((place['displayName'] as Map<String, dynamic>?)?['text'] as String?)
            ?.trim() ??
        '';
    final address = (place['formattedAddress'] as String? ?? '').trim();
    if (name.isEmpty && address.isEmpty) return null;

    return PlaceResult(
      name: name.isEmpty ? _firstSegment(address) : name,
      // Google repeats the place name as the first line of the formatted
      // address; dropping it there keeps the second line purely the
      // area/city/governorate that disambiguates it.
      address: name.isEmpty
          ? _remainingSegments(address)
          : _withoutLeading(address, name),
      position: (lat: lat, lng: lng),
    );
  }

  /// One entry of a Geocoding API response (the fallback path, and what
  /// reverse lookups always return).
  static PlaceResult? fromGeocodingJson(Map<String, dynamic> result) {
    final location =
        (result['geometry'] as Map<String, dynamic>?)?['location']
            as Map<String, dynamic>?;
    final lat = (location?['lat'] as num?)?.toDouble();
    final lng = (location?['lng'] as num?)?.toDouble();
    if (lat == null || lng == null) return null;

    final formatted = (result['formatted_address'] as String? ?? '').trim();
    if (formatted.isEmpty) return null;

    return PlaceResult(
      name: _firstSegment(formatted),
      address: _remainingSegments(formatted),
      position: (lat: lat, lng: lng),
    );
  }
}

// Addresses are split on both the Latin and the Arabic comma, since an
// Arabic-language response uses the Arabic one throughout.
String _firstSegment(String address) =>
    address.split(RegExp('[,،]')).first.trim();

String _remainingSegments(String address) =>
    address.split(RegExp('[,،]')).skip(1).map((e) => e.trim()).join('، ');

String _withoutLeading(String address, String name) {
  final segments = address
      .split(RegExp('[,،]'))
      .map((e) => e.trim())
      .where((e) => e.isNotEmpty)
      .toList();
  if (segments.isNotEmpty && segments.first == name.trim()) {
    return segments.skip(1).join('، ');
  }
  return segments.join('، ');
}

/// Place search and reverse lookup, restricted to Egypt.
///
/// Tries the Places API first because that is the only one of the two that
/// can find a place *by name* — "مدرسة بن مسعود" is a point of interest,
/// not an address, and the Geocoding API answers ZERO_RESULTS for it. If
/// Places is not enabled on the key, it falls back to Geocoding
/// (`components=country:EG`, an equally hard country restriction) so
/// address-shaped queries still work rather than the whole feature dying.
abstract class PlaceSearchService {
  static Future<List<PlaceResult>> search(
    String query, {
    required String languageCode,
  }) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return const [];

    final apiKey = key_source.findMapsApiKey();
    if (apiKey == null) {
      throw const PlaceSearchException(PlaceSearchFailure.noApiKey);
    }

    try {
      return await _searchPlaces(trimmed, apiKey, languageCode);
    } on PlaceSearchException catch (e) {
      if (e.failure != PlaceSearchFailure.denied) rethrow;
      return _searchGeocoding(trimmed, apiKey, languageCode);
    }
  }

  /// The place at a coordinate, so a pin dropped by tapping the map can be
  /// shown as somewhere recognizable instead of two decimal numbers.
  /// Returns null when the point genuinely has no known address (open
  /// desert, water) — the caller shows the coordinates only then.
  static Future<PlaceResult?> describePoint(
    GeoPoint point, {
    required String languageCode,
  }) async {
    final apiKey = key_source.findMapsApiKey();
    if (apiKey == null) {
      throw const PlaceSearchException(PlaceSearchFailure.noApiKey);
    }

    final uri = Uri.https('maps.googleapis.com', '/maps/api/geocode/json', {
      'latlng': '${point.lat},${point.lng}',
      'language': languageCode,
      'key': apiKey,
    });

    final body = await _getJson(uri);
    final status = body['status'] as String?;
    if (status == 'ZERO_RESULTS') return null;
    if (status != 'OK') throw _geocodingFailure(status);

    final results = (body['results'] as List<dynamic>? ?? const [])
        .cast<Map<String, dynamic>>();
    if (results.isEmpty) return null;
    return PlaceResult.fromGeocodingJson(results.first);
  }

  /// Places API (New) text search. Restricted to Egypt by rectangle, and
  /// asked for only the three fields actually rendered.
  static Future<List<PlaceResult>> _searchPlaces(
    String query,
    String apiKey,
    String languageCode,
  ) async {
    final http.Response response;
    try {
      response = await http.post(
        Uri.https('places.googleapis.com', '/v1/places:searchText'),
        headers: {
          'Content-Type': 'application/json',
          'X-Goog-Api-Key': apiKey,
          'X-Goog-FieldMask':
              'places.displayName,places.formattedAddress,places.location',
        },
        body: jsonEncode({
          'textQuery': query,
          'languageCode': languageCode,
          'regionCode': 'EG',
          'maxResultCount': _maxResults,
          'locationRestriction': {
            'rectangle': {
              'low': {
                'latitude': _egyptSouthWest.lat,
                'longitude': _egyptSouthWest.lng,
              },
              'high': {
                'latitude': _egyptNorthEast.lat,
                'longitude': _egyptNorthEast.lng,
              },
            },
          },
        }),
      );
    } catch (_) {
      throw const PlaceSearchException(PlaceSearchFailure.network);
    }

    if (response.statusCode == 403 || response.statusCode == 401) {
      throw const PlaceSearchException(PlaceSearchFailure.denied);
    }
    if (response.statusCode != 200) {
      // A 400 here means the request shape was rejected — treat it like a
      // denial so the Geocoding fallback still gets its turn rather than
      // showing the user an error for a query Geocoding could answer.
      throw PlaceSearchException(
        response.statusCode == 400
            ? PlaceSearchFailure.denied
            : PlaceSearchFailure.network,
      );
    }

    final body = jsonDecode(response.body) as Map<String, dynamic>;
    final places = (body['places'] as List<dynamic>? ?? const [])
        .cast<Map<String, dynamic>>();
    return places
        .map(PlaceResult.fromPlacesJson)
        .whereType<PlaceResult>()
        .take(_maxResults)
        .toList();
  }

  /// Geocoding fallback — `components=country:EG` is the Geocoding API's own
  /// hard country filter, not a bias, so this stays Egypt-only too.
  static Future<List<PlaceResult>> _searchGeocoding(
    String query,
    String apiKey,
    String languageCode,
  ) async {
    final uri = Uri.https('maps.googleapis.com', '/maps/api/geocode/json', {
      'address': query,
      'components': 'country:EG',
      'region': 'eg',
      'language': languageCode,
      'key': apiKey,
    });

    final body = await _getJson(uri);
    final status = body['status'] as String?;
    if (status == 'ZERO_RESULTS') return const [];
    if (status != 'OK') throw _geocodingFailure(status);

    final results = (body['results'] as List<dynamic>? ?? const [])
        .cast<Map<String, dynamic>>();
    return results
        .map(PlaceResult.fromGeocodingJson)
        .whereType<PlaceResult>()
        .take(_maxResults)
        .toList();
  }

  static Future<Map<String, dynamic>> _getJson(Uri uri) async {
    final http.Response response;
    try {
      response = await http.get(uri);
    } catch (_) {
      throw const PlaceSearchException(PlaceSearchFailure.network);
    }
    if (response.statusCode != 200) {
      throw const PlaceSearchException(PlaceSearchFailure.network);
    }
    return jsonDecode(response.body) as Map<String, dynamic>;
  }

  static PlaceSearchException _geocodingFailure(String? status) {
    return PlaceSearchException(
      status == 'REQUEST_DENIED' || status == 'OVER_QUERY_LIMIT'
          ? PlaceSearchFailure.denied
          : PlaceSearchFailure.unknown,
    );
  }
}
