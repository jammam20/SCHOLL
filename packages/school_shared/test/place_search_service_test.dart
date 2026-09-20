import 'package:flutter_test/flutter_test.dart';
import 'package:school_shared/school_shared.dart';

void main() {
  group('PlaceResult.fromPlacesJson', () {
    test('keeps the place name and strips it from the address line', () {
      final result = PlaceResult.fromPlacesJson({
        'displayName': {'text': 'مدرسة ابن مسعود الخاصة'},
        'formattedAddress':
            'مدرسة ابن مسعود الخاصة، شارع 9، المعادي، القاهرة، مصر',
        'location': {'latitude': 29.9889619, 'longitude': 31.3266778},
      });

      expect(result!.name, 'مدرسة ابن مسعود الخاصة');
      expect(result.address, 'شارع 9، المعادي، القاهرة، مصر');
      expect(result.position.lat, closeTo(29.9889619, 1e-9));
      expect(result.position.lng, closeTo(31.3266778, 1e-9));
    });

    test('keeps the whole address when it does not repeat the name', () {
      final result = PlaceResult.fromPlacesJson({
        'displayName': {'text': 'نادي وادي دجلة'},
        'formattedAddress': 'زهراء المعادي، القاهرة، مصر',
        'location': {'latitude': 29.96, 'longitude': 31.31},
      });

      expect(result!.name, 'نادي وادي دجلة');
      expect(result.address, 'زهراء المعادي، القاهرة، مصر');
    });

    test('falls back to the address when the place has no display name', () {
      final result = PlaceResult.fromPlacesJson({
        'formattedAddress': 'عباس العقاد، مدينة نصر، القاهرة',
        'location': {'latitude': 30.06, 'longitude': 31.34},
      });

      expect(result!.name, 'عباس العقاد');
      expect(result.address, 'مدينة نصر، القاهرة');
    });

    test('drops a place with no usable coordinates', () {
      expect(
        PlaceResult.fromPlacesJson({
          'displayName': {'text': 'مكان بدون إحداثيات'},
          'formattedAddress': 'القاهرة',
        }),
        isNull,
      );
    });

    test('drops a place with neither a name nor an address', () {
      expect(
        PlaceResult.fromPlacesJson({
          'location': {'latitude': 30.0, 'longitude': 31.0},
        }),
        isNull,
      );
    });
  });

  group('PlaceResult.fromGeocodingJson', () {
    test('splits an Arabic formatted address on the Arabic comma', () {
      final result = PlaceResult.fromGeocodingJson({
        'formatted_address': 'شارع عباس العقاد، مدينة نصر، محافظة القاهرة، مصر',
        'geometry': {
          'location': {'lat': 30.0594, 'lng': 31.3381},
        },
      });

      expect(result!.name, 'شارع عباس العقاد');
      expect(result.address, 'مدينة نصر، محافظة القاهرة، مصر');
    });

    test('splits a Latin formatted address on the Latin comma', () {
      final result = PlaceResult.fromGeocodingJson({
        'formatted_address': 'Abbas El Akkad, Nasr City, Cairo, Egypt',
        'geometry': {
          'location': {'lat': 30.0594, 'lng': 31.3381},
        },
      });

      expect(result!.name, 'Abbas El Akkad');
      expect(result.address, 'Nasr City، Cairo، Egypt');
    });

    test('drops a result with no formatted address', () {
      expect(
        PlaceResult.fromGeocodingJson({
          'geometry': {
            'location': {'lat': 30.0, 'lng': 31.0},
          },
        }),
        isNull,
      );
    });
  });

  group('PlaceResult.fullLabel', () {
    test('joins the name and address', () {
      const place = PlaceResult(
        name: 'مدرسة ابن مسعود الخاصة',
        address: 'المعادي، القاهرة',
        position: (lat: 29.9889619, lng: 31.3266778),
      );
      expect(place.fullLabel, 'مدرسة ابن مسعود الخاصة، المعادي، القاهرة');
    });

    test('is just the name when there is no address', () {
      const place = PlaceResult(
        name: 'المدرسة',
        address: '',
        position: (lat: 29.9, lng: 31.3),
      );
      expect(place.fullLabel, 'المدرسة');
    });
  });

  group('search', () {
    test('an empty query never reaches the network', () async {
      expect(
        await PlaceSearchService.search('   ', languageCode: 'ar'),
        isEmpty,
      );
    });
  });
}
