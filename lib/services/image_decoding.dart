import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:image/image.dart' as img;

/// Decodes [bytes], falling back to the decoder of the operating system for
/// formats that package:image can't read, such as HEIC photos from iPhones.
///
/// Throws when neither can read the image.
Future<img.Image> decodeImageBytes(Uint8List bytes) async =>
    img.decodeImage(bytes) ?? await _decodeWithPlatform(bytes);

Future<img.Image> _decodeWithPlatform(Uint8List bytes) async {
  final codec = await ui.instantiateImageCodec(bytes);
  try {
    final image = (await codec.getNextFrame()).image;
    try {
      final pixels = await image.toByteData();
      if (pixels == null) throw StateError('Could not read image pixels');
      return img.Image.fromBytes(
        width: image.width,
        height: image.height,
        bytes: pixels.buffer,
        numChannels: 4,
      );
    } finally {
      image.dispose();
    }
  } finally {
    codec.dispose();
  }
}
