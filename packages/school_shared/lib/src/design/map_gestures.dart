import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';

/// Pass this to any `GoogleMap` that sits **inside a scrollable** — without
/// it that map cannot be panned at all.
///
/// A Google map on Android is a platform view, and a drag that starts on it
/// goes to the gesture arena like any other. The surrounding `ListView`
/// claims vertical drags, and because the map never enters the arena to
/// contest them it loses by default — so dragging the map scrolls the page
/// instead, and the map itself never moves. Reported from the driver app,
/// where the trip map lives in the trip detail page's `ListView`: the map
/// could not be moved in any direction.
///
/// [EagerGestureRecognizer] makes the map claim the gesture as soon as it
/// begins, which is what lets a drag that starts on the map pan the map.
/// Dragging anywhere *outside* the map still scrolls the page normally, so
/// this costs the surrounding list nothing.
final mapGestureRecognizers = <Factory<OneSequenceGestureRecognizer>>{
  Factory<OneSequenceGestureRecognizer>(EagerGestureRecognizer.new),
};
