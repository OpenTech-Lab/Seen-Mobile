import 'dart:io';

import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'package:mobile/services/image_decoding.dart';

/// Thrown when the copy of a photo that is safe to upload could not be made.
class MediaProcessingException implements Exception {
  const MediaProcessingException(this.cause);

  final Object cause;

  @override
  String toString() => 'MediaProcessingException: $cause';
}

class MediaProcessingService {
  MediaProcessingService._({Future<Directory> Function()? mediaDirLoader})
    : _mediaDirLoader = mediaDirLoader ?? getApplicationSupportDirectory;

  static final MediaProcessingService instance = MediaProcessingService._();

  factory MediaProcessingService.forTesting({
    required Future<Directory> Function() tempDirLoader,
  }) => MediaProcessingService._(mediaDirLoader: tempDirLoader);

  static const _videoExtensions = [
    '.mp4',
    '.mov',
    '.m4v',
    '.webm',
    '.3gp',
    '.avi',
    '.mkv',
  ];

  static const uploadImageMaxDimension = 1600;
  static const uploadImageQualityCandidates = [82, 72, 62];

  final Future<Directory> Function() _mediaDirLoader;

  Future<File> optimizeForUpload(File file, {required bool isVideo}) async {
    if (isVideo) return file;
    return _optimizeImage(file);
  }

  bool isVideoPath(String path, {String? mimeType}) {
    if (mimeType?.startsWith('video/') == true) return true;
    final lower = path.toLowerCase();
    return _videoExtensions.any(lower.endsWith);
  }

  /// Re-encodes a photo for upload.
  ///
  /// Always writes a new file, even when the original is smaller. Photo files
  /// carry hidden metadata such as the exact GPS position, and only the
  /// re-encoded copy is free of it.
  Future<File> _optimizeImage(File file) async {
    final decoded = await decodePhoto(file);
    try {
      final resized = _resizeToFit(
        img.bakeOrientation(decoded),
        uploadImageMaxDimension,
      )..exif = img.ExifData();
      final encoded = uploadImageQualityCandidates
          // The encoder blends transparency into the image it is given.
          .map((quality) => img.encodeJpg(resized.clone(), quality: quality))
          .reduce((best, next) => next.length < best.length ? next : best);

      final baseDir = await _mediaDirLoader();
      final uploadDir = Directory(p.join(baseDir.path, 'spot_upload_media'));
      if (!uploadDir.existsSync()) {
        await uploadDir.create(recursive: true);
      }

      final outputPath = p.join(
        uploadDir.path,
        '${p.basenameWithoutExtension(file.path)}_'
        '${DateTime.now().microsecondsSinceEpoch}.jpg',
      );
      final outputFile = File(outputPath);
      await outputFile.writeAsBytes(encoded, flush: true);
      return outputFile;
    } catch (error, stackTrace) {
      Error.throwWithStackTrace(MediaProcessingException(error), stackTrace);
    }
  }

  img.Image _resizeToFit(img.Image image, int maxDimension) {
    final longest = image.width > image.height ? image.width : image.height;
    if (longest <= maxDimension) return image;

    if (image.width >= image.height) {
      return img.copyResize(image, width: maxDimension);
    }
    return img.copyResize(image, height: maxDimension);
  }
}
