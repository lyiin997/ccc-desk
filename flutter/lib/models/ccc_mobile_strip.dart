// CCC: on a phone, every monitor of the remote computer side by side in one
// picture.
//
// Upstream keeps a single image on mobile, so only one monitor can be seen at
// a time. Here every monitor keeps its own latest image, and the painter puts
// each one where the remote desktop has it. The canvas, the cursor and the
// touch positions already work on the rectangle around all the monitors
// (`FfiModel.rect`), so nothing else has to be translated.

import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/models/model.dart';

/// The latest image of every monitor.
class CccStripImages {
  final Map<int, ui.Image> _images = {};

  bool get isEmpty => _images.isEmpty;
  int get length => _images.length;
  ui.Image? operator [](int display) => _images[display];

  /// Keeps its own handle to [image]; the one passed in stays the caller's.
  void put(int display, ui.Image image) {
    _images.remove(display)?.dispose();
    _images[display] = image.clone();
  }

  void clear() {
    for (final image in _images.values) {
      image.dispose();
    }
    _images.clear();
  }
}

/// Where one monitor is drawn: [offset] in remote pixels from the top left of
/// the strip, and [scale] from image pixels to remote pixels.
class CccStripTile {
  final int display;
  final Offset offset;
  final double scale;
  const CccStripTile(this.display, this.offset, this.scale);

  @override
  String toString() => 'CccStripTile($display, $offset, $scale)';
}

/// One tile per monitor, laid out as the remote desktop has them.
/// [useDisplayScale] follows `FfiModel.displaysRect`: a Linux peer reports
/// sizes that still have to be divided by the monitor's scale.
List<CccStripTile> cccStripTiles(List<Display> displays,
    {required bool useDisplayScale}) {
  if (displays.isEmpty) return const [];
  var left = displays[0].x;
  var top = displays[0].y;
  for (final d in displays.skip(1)) {
    if (d.x < left) left = d.x;
    if (d.y < top) top = d.y;
  }
  return [
    for (var i = 0; i < displays.length; i++)
      CccStripTile(i, Offset(displays[i].x - left, displays[i].y - top),
          useDisplayScale ? 1.0 / displays[i].scale : 1.0),
  ];
}

/// Draws the monitors of [tiles] with the top left of the strip at ([x], [y])
/// on the screen and [scale] screen pixels for one remote pixel.
class CccStripPainter extends CustomPainter {
  final CccStripImages images;
  final List<CccStripTile> tiles;
  final double x;
  final double y;
  final double scale;

  CccStripPainter({
    required this.images,
    required this.tiles,
    required this.x,
    required this.y,
    required this.scale,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (x.isNaN || y.isNaN || scale.isNaN || scale <= 0) return;
    for (final tile in tiles) {
      final image = images[tile.display];
      if (image == null) continue;
      final s = scale * tile.scale;
      final paint = Paint();
      if ((s - 1.0).abs() > 0.001) {
        paint.filterQuality =
            s > 10.0 ? FilterQuality.high : FilterQuality.medium;
      }
      canvas.save();
      canvas.translate(x + tile.offset.dx * scale, y + tile.offset.dy * scale);
      canvas.scale(s, s);
      canvas.drawImage(image, Offset.zero, paint);
      canvas.restore();
    }
  }

  // The images change in place, so a new painter always has to paint.
  @override
  bool shouldRepaint(CustomPainter oldDelegate) => true;
}

/// Whether [pi] is showing all its monitors at once.
bool cccStripShown(PeerInfo pi) =>
    pi.currentDisplay == kAllDisplayValue && pi.displays.length > 1;

/// Whether this phone is drawing the strip for [model].
bool cccMobileStripShown(FfiModel model) => isMobile && cccStripShown(model.pi);

/// Whether a phone can ask [pi] for all its monitors at once.
bool cccMobileStripSupported(PeerInfo pi) =>
    isMobile && pi.isSupportMultiUiSession && pi.displays.length > 1;

/// Hook for `ImageModel.decodeAndUpdate`: remember the image of [display]
/// while the strip is shown, and drop what was kept once it no longer is.
void cccStripOnImage(
    FFI? ffi, CccStripImages strip, int display, ui.Image? image) {
  if (ffi == null || !cccMobileStripShown(ffi.ffiModel)) {
    if (!strip.isEmpty) strip.clear();
    return;
  }
  if (image != null) strip.put(display, image);
}

/// Hook for `ImageModel.minScale` / `maxScale`: the size the zoom limits are
/// measured against while the strip is shown, or null to use the image.
Size? cccStripSize(FFI? ffi) {
  if (ffi == null || !cccMobileStripShown(ffi.ffiModel)) return null;
  final rect = ffi.ffiModel.rect;
  if (rect == null || rect.width <= 0 || rect.height <= 0) return null;
  return rect.size;
}

/// Hook for the mobile `ImagePaint`: the widget that paints the strip, or
/// null when a single monitor is shown and upstream paints it.
Widget? cccStripPaint(FfiModel model, ImageModel images, CanvasModel canvas) {
  if (!cccMobileStripShown(model)) return null;
  return CustomPaint(
    painter: CccStripPainter(
      images: images.cccStrip,
      tiles:
          cccStripTiles(model.pi.displays, useDisplayScale: model.isPeerLinux),
      x: canvas.x,
      y: canvas.y + canvas.getAdjustY(),
      scale: canvas.scale,
    ),
  );
}

/// Hook for `openMonitorInTheSameTab`. Upstream asks for a fresh picture after
/// a switch only on desktop. On a phone a monitor that is already being sent
/// would stay empty until something moves on it, so ask here.
void cccMobileRefreshAfterSwitch(FFI ffi, PeerInfo pi) {
  if (!cccMobileStripSupported(pi)) return;
  try {
    if (!cccStripShown(pi)) ffi.imageModel.cccStrip.clear();
    Future.sync(() => sessionRefreshVideo(ffi.sessionId, pi))
        .catchError((e) => debugPrint('ccc mobile strip: $e'));
  } catch (e) {
    debugPrint('ccc mobile strip: $e');
  }
}
