import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:school_driver/tracking/domain/driver_tracking_status.dart';
import 'package:school_driver/tracking/presentation/driver_tracking_banner.dart';

void main() {
  group('shouldShowLocationPermissionProblem', () {
    test('shows the problem while no live position has arrived', () {
      for (final status in [
        DriverTrackingStatus.permissionDenied,
        DriverTrackingStatus.permissionPermanentlyDenied,
        DriverTrackingStatus.locationServiceDisabled,
      ]) {
        expect(
          shouldShowLocationPermissionProblem(status, hasLivePosition: false),
          isTrue,
          reason: 'status: $status',
        );
      }
    });

    test('hides the problem the moment a live position arrives', () {
      // Note 34: the banner must disappear on the first fix, not when the
      // trip merely becomes active — a trip can be active while its driver
      // app still has no permission at all.
      for (final status in [
        DriverTrackingStatus.permissionDenied,
        DriverTrackingStatus.permissionPermanentlyDenied,
        DriverTrackingStatus.locationServiceDisabled,
      ]) {
        expect(
          shouldShowLocationPermissionProblem(status, hasLivePosition: true),
          isFalse,
          reason: 'status: $status',
        );
      }
    });

    test(
      'never shows for non-permission states, with or without a position',
      () {
        for (final status in DriverTrackingStatus.values) {
          if (status.isPermissionProblem) continue;
          expect(
            shouldShowLocationPermissionProblem(status, hasLivePosition: false),
            isFalse,
            reason: 'status: $status',
          );
          expect(
            shouldShowLocationPermissionProblem(status, hasLivePosition: true),
            isFalse,
            reason: 'status: $status',
          );
        }
      },
    );
  });

  group('driverTrackingNeedsSettingsAction', () {
    test('offers settings on mobile for the two unfixable-in-app states', () {
      expect(
        driverTrackingNeedsSettingsAction(
          DriverTrackingStatus.permissionPermanentlyDenied,
          isWeb: false,
        ),
        isTrue,
      );
      expect(
        driverTrackingNeedsSettingsAction(
          DriverTrackingStatus.locationServiceDisabled,
          isWeb: false,
        ),
        isTrue,
      );
    });

    test('never offers settings on the web — openAppSettings throws there', () {
      for (final status in DriverTrackingStatus.values) {
        expect(
          driverTrackingNeedsSettingsAction(status, isWeb: true),
          isFalse,
          reason: 'status: $status',
        );
      }
    });

    test('other states never offer settings on any platform', () {
      for (final status in DriverTrackingStatus.values) {
        if (status == DriverTrackingStatus.permissionPermanentlyDenied ||
            status == DriverTrackingStatus.locationServiceDisabled) {
          continue;
        }
        expect(
          driverTrackingNeedsSettingsAction(status, isWeb: false),
          isFalse,
          reason: 'status: $status',
        );
      }
    });
  });

  group('trackingStatusNeedsBrowserInstructions', () {
    test('is true only on the web for a permanently-denied permission', () {
      expect(
        trackingStatusNeedsBrowserInstructions(
          DriverTrackingStatus.permissionPermanentlyDenied,
          isWeb: true,
        ),
        isTrue,
      );
      expect(
        trackingStatusNeedsBrowserInstructions(
          DriverTrackingStatus.permissionPermanentlyDenied,
          isWeb: false,
        ),
        isFalse,
      );
    });

    test('is false for every other status even on the web', () {
      for (final status in DriverTrackingStatus.values) {
        if (status == DriverTrackingStatus.permissionPermanentlyDenied) {
          continue;
        }
        expect(
          trackingStatusNeedsBrowserInstructions(status, isWeb: true),
          isFalse,
          reason: 'status: $status',
        );
      }
    });
  });

  group('showWebLocationPermissionInstructions', () {
    testWidgets('shows the lock-icon re-enable steps as a dialog', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => ElevatedButton(
              onPressed: () => showWebLocationPermissionInstructions(context),
              child: const Text('show'),
            ),
          ),
        ),
      );

      await tester.tap(find.text('show'));
      await tester.pumpAndSettle();

      expect(find.textContaining('lock icon'), findsOneWidget);
      expect(find.textContaining('Start trip'), findsWidgets);
      expect(find.text('OK'), findsOneWidget);
    });
  });
}
