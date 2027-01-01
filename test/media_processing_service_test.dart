import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

import 'package:mobile/services/image_decoding.dart';
import 'package:mobile/services/media_processing_service.dart';

void main() {
  test('optimizeForUpload resizes and recompresses large images', () async {
    final tempDir = await Directory.systemTemp.createTemp(
      'spot-media-processing-',
    );
    addTearDown(() => tempDir.delete(recursive: true));

    final source = File('${tempDir.path}/source.jpg');
    final image = img.Image(width: 2400, height: 1800);
    for (var y = 0; y < image.height; y++) {
      for (var x = 0; x < image.width; x++) {
        image.setPixelRgba(
          x,
          y,
          (x * 13 + y * 17) % 256,
          (x * 7 + y * 11) % 256,
          (x * 19 + y * 5) % 256,
          255,
        );
      }
    }
    await source.writeAsBytes(img.encodeJpg(image, quality: 95));

    final service = MediaProcessingService.forTesting(
      tempDirLoader: () async => tempDir,
    );
    final optimized = await service.optimizeForUpload(source, isVideo: false);
    final optimizedBytes = await optimized.readAsBytes();
    final optimizedImage = img.decodeImage(optimizedBytes);

    expect(optimized.path, isNot(source.path));
    expect(await optimized.length(), lessThan(await source.length()));
    expect(optimizedImage, isNotNull);
    expect(
      [
        optimizedImage!.width,
        optimizedImage.height,
      ].reduce((a, b) => a > b ? a : b),
      lessThanOrEqualTo(MediaProcessingService.uploadImageMaxDimension),
    );
  });

  test('optimizeForUpload removes the GPS position from photos', () async {
    final tempDir = await Directory.systemTemp.createTemp('spot-media-gps-');
    addTearDown(() => tempDir.delete(recursive: true));

    // One large photo, and one so small that re-encoding does not shrink it.
    for (final (width, quality) in [(2000, 95), (16, 1)]) {
      final image = img.Image(width: width, height: 16);
      image.exif.gpsIfd.setGpsLocation(latitude: 35.6812, longitude: 139.7671);
      final source = File('${tempDir.path}/gps_$width.jpg');
      await source.writeAsBytes(img.encodeJpg(image, quality: quality));
      expect(
        img.decodeImage(await source.readAsBytes())!.exif.gpsIfd.isEmpty,
        isFalse,
      );

      final optimized = await MediaProcessingService.forTesting(
        tempDirLoader: () async => tempDir,
      ).optimizeForUpload(source, isVideo: false);

      expect(
        img.decodeImage(await optimized.readAsBytes())!.exif.gpsIfd.isEmpty,
        isTrue,
      );
    }
  });

  test('optimizeForUpload refuses a photo it cannot read', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final tempDir = await Directory.systemTemp.createTemp('spot-media-bad-');
    addTearDown(() => tempDir.delete(recursive: true));
    final source = File('${tempDir.path}/bad.heic');
    await source.writeAsBytes(const [1, 2, 3]);

    await expectLater(
      MediaProcessingService.forTesting(
        tempDirLoader: () async => tempDir,
      ).optimizeForUpload(source, isVideo: false),
      throwsA(isA<UnreadablePhotoException>()),
    );
  });

  test('optimizeForUpload blends transparency only once', () async {
    final tempDir = await Directory.systemTemp.createTemp('spot-media-png-');
    addTearDown(() => tempDir.delete(recursive: true));
    final image = img.Image(width: 32, height: 32, numChannels: 4);
    img.fill(image, color: img.ColorRgba8(0, 0, 0, 128));
    final source = File('${tempDir.path}/half.png');
    await source.writeAsBytes(img.encodePng(image));

    final optimized = await MediaProcessingService.forTesting(
      tempDirLoader: () async => tempDir,
    ).optimizeForUpload(source, isVideo: false);

    final pixel = img
        .decodeImage(await optimized.readAsBytes())!
        .getPixel(16, 16);
    expect(pixel.r, closeTo(127, 4));
  });

  test('isVideoPath knows the formats phones save', () {
    final service = MediaProcessingService.instance;
    for (final path in ['a.mp4', 'a.MOV', 'a.m4v', 'a.webm', 'a.3gp']) {
      expect(service.isVideoPath(path), isTrue, reason: path);
    }
    expect(service.isVideoPath('a.heic'), isFalse);
  });

  test('optimizeForUpload keeps videos unchanged', () async {
    final tempDir = await Directory.systemTemp.createTemp(
      'spot-media-processing-video-',
    );
    addTearDown(() => tempDir.delete(recursive: true));

    final source = File('${tempDir.path}/clip.mp4');
    await source.writeAsBytes(List<int>.generate(512, (index) => index % 256));

    final optimized = await MediaProcessingService.instance.optimizeForUpload(
      source,
      isVideo: true,
    );

    expect(optimized.path, source.path);
  });
}
