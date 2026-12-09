import 'package:mime/mime.dart';
import 'package:path/path.dart' as p;

/// Service for MIME type operations and file extension mapping
///
/// Provides utilities for working with MIME types and determining
/// appropriate file extensions based on content type.
class MimeTypeService {
  /// Creates a new MIME type service
  const MimeTypeService();

  /// Header size callers should read when using [resolveMimeType].
  ///
  /// Large enough for the EBML `DocType` element of Matroska/WebM files, so no
  /// second read is needed to tell `.mkv`/`.webm` apart from audio containers.
  static const int recommendedHeaderSize = 1024;

  /// Returns the preferred file extension for a given MIME type
  ///
  /// [mimeType] The MIME type to get extension for
  /// Returns the preferred extension without the dot, or null if unknown
  String? getPreferredExtension(final String mimeType) =>
      _mimeToExtensionMap[mimeType];

  /// Gets all supported MIME types
  Set<String> getSupportedMimeTypes() => _mimeToExtensionMap.keys.toSet();

  /// Checks if a MIME type is supported for extension mapping
  bool isSupportedMimeType(final String mimeType) =>
      _mimeToExtensionMap.containsKey(mimeType);

  /// Gets the extension for an image MIME type
  String? getImageExtension(final String mimeType) {
    if (!mimeType.startsWith('image/')) {
      return null;
    }
    return getPreferredExtension(mimeType);
  }

  /// Gets the extension for a video MIME type
  String? getVideoExtension(final String mimeType) {
    if (!mimeType.startsWith('video/')) {
      return null;
    }
    return getPreferredExtension(mimeType);
  }

  /// Resolves the MIME type of [path], correcting known `dart:mime` defects.
  ///
  /// `dart:mime` maps the EBML signature (`1A 45 DF A3`) to `audio/weba`
  /// (upstream: https://github.com/dart-lang/tools/issues/421). EBML is the
  /// container used by both Matroska (`.mkv`) and WebM (`.webm`), so that
  /// result sends video files down audio/unknown code paths. The EBML
  /// `DocType` element is inspected instead; when it cannot be read the file
  /// extension is used as a fallback.
  ///
  /// Pass [headerBytes] (see [recommendedHeaderSize]) to let magic numbers win
  /// over the extension, exactly like `lookupMimeType`.
  ///
  /// Returns null when the type cannot be determined.
  static String? resolveMimeType(
    final String path, {
    final List<int>? headerBytes,
  }) {
    final String? detected = lookupMimeType(path, headerBytes: headerBytes);
    if (detected != 'audio/weba') return detected;
    return _resolveEbmlMimeType(path, headerBytes) ?? detected;
  }

  /// Distinguishes a Matroska/WebM **video** container from an audio-only one.
  ///
  /// The EBML `DocType` is `webm`/`matroska` for audio-only files too, so it
  /// cannot separate them; audio-only `.weba`/`.mka` names are therefore
  /// honoured first. Returns null when neither the extension nor the DocType
  /// identifies the container, so callers can keep the type `dart:mime`
  /// reported.
  static String? _resolveEbmlMimeType(
    final String path,
    final List<int>? headerBytes,
  ) {
    final String extension = p.extension(path).toLowerCase();

    // Audio-only containers of the same family. Telling them apart by content
    // would require parsing Segment → Tracks → TrackType, so trust the name.
    switch (extension) {
      case '.mka':
        return 'audio/x-matroska';
      case '.weba':
        return 'audio/webm';
    }

    switch (_ebmlDocType(headerBytes)) {
      case 'webm':
        return 'video/webm';
      case 'matroska':
        return 'video/x-matroska';
    }

    // DocType not found (truncated header, unusual layout) — trust the name.
    switch (extension) {
      case '.mkv':
        return 'video/x-matroska';
      case '.webm':
        return 'video/webm';
    }
    return null;
  }

  /// Reads the EBML `DocType` (`0x4282`) from an EBML header.
  ///
  /// The DocType is a child element of the EBML header, so the header payload
  /// is scanned instead of skipped. Returns `'matroska'`, `'webm'` or null.
  /// The scan is bounded to the first 4 KiB and 32 children to stay cheap and
  /// safe on malformed input.
  static String? _ebmlDocType(final List<int>? bytes) {
    if (bytes == null || bytes.length < 4) return null;
    // EBML magic: 1A 45 DF A3
    if (bytes[0] != 0x1A ||
        bytes[1] != 0x45 ||
        bytes[2] != 0xDF ||
        bytes[3] != 0xA3) {
      return null;
    }

    final int limit = bytes.length < 4096 ? bytes.length : 4096;

    // Size of the EBML header element itself; its payload holds DocType.
    final (int? headerSize, int headerLength) = _readVint(bytes, 4, limit);
    if (headerLength == 0) return null;
    var offset = 4 + headerLength;
    final int headerEnd = headerSize == null
        ? limit
        : (offset + headerSize < limit ? offset + headerSize : limit);

    for (var seen = 0; seen < 32 && offset < headerEnd; seen++) {
      final int idLength = _readElementIdLength(bytes, offset, headerEnd);
      if (idLength == 0) return null;
      final int elementId = _readElementId(bytes, offset, idLength);
      offset += idLength;

      final (int? elementSize, int sizeLength) = _readVint(
        bytes,
        offset,
        headerEnd,
      );
      if (sizeLength == 0) return null;
      offset += sizeLength;

      if (elementSize == null) return null; // unknown size — stop scanning

      if (elementId == 0x4282) {
        if (offset + elementSize > headerEnd) return null;
        final String docType = String.fromCharCodes(
          bytes.sublist(offset, offset + elementSize),
        ).replaceAll('\u0000', '').trim();
        return docType.isEmpty ? null : docType;
      }

      offset += elementSize;
    }
    return null;
  }

  /// Length in bytes (1-4) of the element ID starting at [offset], or 0.
  static int _readElementIdLength(
    final List<int> bytes,
    final int offset,
    final int limit,
  ) {
    if (offset >= limit) return 0;
    final int first = bytes[offset];
    if (first == 0) return 0;
    var length = 1;
    var mask = 0x80;
    while (length <= 4 && (first & mask) == 0) {
      mask >>= 1;
      length++;
    }
    return length <= 4 ? length : 0;
  }

  /// Reads an element ID of [length] bytes starting at [offset].
  static int _readElementId(
    final List<int> bytes,
    final int offset,
    final int length,
  ) {
    var id = 0;
    for (var i = 0; i < length; i++) {
      id = (id << 8) | bytes[offset + i];
    }
    return id;
  }

  /// Decodes an EBML variable-length integer.
  ///
  /// Returns `(value, length)` where value is null for the "unknown size"
  /// marker (all value bits set) and length is 0 when the vint is malformed.
  static (int?, int) _readVint(
    final List<int> bytes,
    final int offset,
    final int limit,
  ) {
    if (offset >= limit) return (null, 0);
    final int first = bytes[offset];
    if (first == 0) return (null, 0);

    var length = 1;
    var mask = 0x80;
    while (length <= 8 && (first & mask) == 0) {
      mask >>= 1;
      length++;
    }
    if (length > 8 || offset + length > limit) return (null, 0);

    var value = first & (mask - 1);
    var allValueBitsSet = value == mask - 1;
    for (var i = 1; i < length; i++) {
      final int b = bytes[offset + i];
      value = (value << 8) | b;
      allValueBitsSet = allValueBitsSet && b == 0xFF;
    }
    return (allValueBitsSet ? null : value, length);
  }

  /// Maps MIME types to their preferred file extensions
  static const Map<String, String> _mimeToExtensionMap = {
    // Image formats
    'image/jpeg': 'jpg',
    'image/png': 'png',
    'image/gif': 'gif',
    'image/webp': 'webp',
    'image/heic': 'heic',
    'image/avif': 'avif',
    'image/jxl': 'jxl',
    'image/bmp': 'bmp',
    'image/svg+xml': 'svg',

    // Video formats
    'video/mp4': 'mp4',
    'video/avi': 'avi',
    'video/mov': 'mov',
    'video/quicktime': 'mov',
    'video/x-msvideo': 'avi',
    'video/webm': 'webm',
    'video/x-matroska': 'mkv',
    'video/3gpp': '3gp',
    'video/x-flv': 'flv',
  };
}
