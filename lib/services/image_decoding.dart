import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:image/image.dart' as img;

/// Thrown when a photo is missing, damaged or in an unsupported format.
class UnreadablePhotoException implements Exception {
  const UnreadablePhotoException(this.cause);

  final Object cause;

  @override
  String toString() => 'UnreadablePhotoException: $cause';
}

/// Decodes [file], falling back to the decoder of the operating system for
/// formats that package:image can't read, such as HEIC photos from iPhones.
///
/// Throws [UnreadablePhotoException] when neither can read the photo.
Future<img.Image> decodePhoto(File file) async {
  try {
    final bytes = await file.readAsBytes();
    return img.decodeImage(bytes) ?? await _decodeWithPlatform(bytes);
  } catch (error, stackTrace) {
    Error.throwWithStackTrace(UnreadablePhotoException(error), stackTrace);
  }
}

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
