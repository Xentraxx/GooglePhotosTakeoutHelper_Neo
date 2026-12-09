/// File-related extensions for common operations
///
/// Extracted from utils.dart to provide a clean, reusable set of extensions
/// for file operations throughout the application.
library;

import 'dart:io';

import 'package:gpth_neo/gpth_lib_exports.dart';
import 'package:mime/mime.dart';
import 'package:path/path.dart' as p;

/// Extension methods for `Iterable<FileSystemEntity>`
extension FileSystemEntityIterableExtension on Iterable<FileSystemEntity> {
  /// Filters for files that are photos or videos
  Iterable<File> wherePhotoVideo() =>
      whereType<File>().where(isPhotoOrVideoFile);
}

/// Extension methods for `Stream<FileSystemEntity>`
extension FileSystemEntityStreamExtension on Stream<FileSystemEntity> {
  /// Filters for files that are photos or videos
  Stream<File> wherePhotoVideo() => whereType<File>().where(isPhotoOrVideoFile);
}

/// MIME types `dart:mime` reports for media the pipeline must still treat as
/// photo/video (see [isPhotoOrVideoFile]).
const Set<String> _mediaMimeOverrides = <String>{
  // https://github.com/TheLastGimbus/GooglePhotosTakeoutHelper/issues/223
  // https://github.com/dart-lang/mime/issues/102
  // 🙃🙃
  'model/vnd.mts',
};

/// Returns true when [file] is a photo or video according to its name.
///
/// Uses the cheap extension checks first (special Takeout extensions, then the
/// `dart:mime` extension map) and performs no file I/O.
bool isPhotoOrVideoFile(final File file) {
  final String fileExtension = p.extension(file.path).toLowerCase();
  if (MediaExtensions.additional.contains(fileExtension) ||
      MediaExtensions.isMotionPhotoExtension(file.path)) {
    return true;
  }

  final String mime = lookupMimeType(file.path) ?? '';
  return mime.startsWith('image/') ||
      mime.startsWith('video/') ||
      _mediaMimeOverrides.contains(mime);
}

/// Returns true when the leading [headerBytes] of [file] identify a photo or
/// video, even if the file's name/extension is missing or wrong.
///
/// Needed when extension fixing is disabled, where mislabeled files are
/// expected to survive with their original names.
bool looksLikePhotoOrVideoContent(
  final File file,
  final List<int> headerBytes,
) {
  // Magic bytes win over the extension in `dart:mime`.
  final String mime = lookupMimeType(file.path, headerBytes: headerBytes) ?? '';
  if (mime.startsWith('image/') ||
      mime.startsWith('video/') ||
      _mediaMimeOverrides.contains(mime)) {
    return true;
  }

  // `dart:mime` maps the EBML signature shared by Matroska and WebM to
  // `audio/weba` (upstream bug: https://github.com/dart-lang/tools/issues/421).
  // The EBML header alone cannot distinguish video containers from audio-only
  // ones, so trust the extension to keep `.weba`/`.mka` audio out.
  if (mime == 'audio/weba') {
    final String extension = p.extension(file.path).toLowerCase();
    return extension != '.weba' && extension != '.mka';
  }

  return false;
}

/// Extension methods for Stream
extension StreamExtension on Stream {
  /// Filters stream elements by type
  Stream<T> whereType<T>() => where((final e) => e is T).cast<T>();
}

/// Extension methods for String
extension StringExtension on String {
  /// Replaces the last occurrence of a pattern in a string
  String replaceLast(final String from, final String to) {
    final int lastIndex = lastIndexOf(from);
    if (lastIndex == -1) return this;
    return replaceRange(lastIndex, lastIndex + from.length, to);
  }
}
