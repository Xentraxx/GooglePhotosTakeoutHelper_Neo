/// Regression tests for issue #157 MIME normalization.
///
/// `dart:mime` reports the EBML signature (`1A 45 DF A3`) as `audio/weba`,
/// which is wrong for Matroska/WebM video files
/// (https://github.com/dart-lang/tools/issues/421). `MimeTypeService.resolveMimeType`
/// inspects the EBML `DocType` and falls back to the file name.
library;

import 'package:gpth_neo/gpth_lib_exports.dart';
import 'package:mime/mime.dart';
import 'package:test/test.dart';

/// Builds a minimal EBML header carrying [docType] as DocType (0x4282).
List<int> ebmlHeader(final String docType) {
  final List<int> docTypeBytes = docType.codeUnits;
  // EBML header payload:
  //   EBMLVersion (0x4286) = 1
  //   DocType     (0x4282) = docType
  final List<int> payload = <int>[
    0x42,
    0x86,
    0x81,
    0x01,
    0x42,
    0x82,
    0x80 | docTypeBytes.length, // 1-byte vint size
    ...docTypeBytes,
  ];
  return <int>[
    0x1A,
    0x45,
    0xDF,
    0xA3,
    0x80 | payload.length, // 1-byte vint header size
    ...payload,
    ...List<int>.filled(1024, 0),
  ];
}

void main() {
  group('MimeTypeService.resolveMimeType — EBML', () {
    test('Matroska DocType resolves to video/x-matroska', () {
      expect(
        MimeTypeService.resolveMimeType(
          'clip.mkv',
          headerBytes: ebmlHeader('matroska'),
        ),
        equals('video/x-matroska'),
      );
    });

    test('WebM DocType resolves to video/webm', () {
      expect(
        MimeTypeService.resolveMimeType(
          'clip.webm',
          headerBytes: ebmlHeader('webm'),
        ),
        equals('video/webm'),
      );
    });

    test('Matroska content named .mp4 is reported as Matroska', () {
      expect(
        MimeTypeService.resolveMimeType(
          'clip.mp4',
          headerBytes: ebmlHeader('matroska'),
        ),
        equals('video/x-matroska'),
      );
    });

    test('content without DocType falls back to the extension', () {
      final List<int> ebmlNoDocType = <int>[
        0x1A,
        0x45,
        0xDF,
        0xA3,
        0x84,
        0x42,
        0x86,
        0x81,
        0x01,
        ...List<int>.filled(1024, 0),
      ];
      expect(
        MimeTypeService.resolveMimeType('clip.mkv', headerBytes: ebmlNoDocType),
        equals('video/x-matroska'),
      );
      expect(
        MimeTypeService.resolveMimeType(
          'clip.webm',
          headerBytes: ebmlNoDocType,
        ),
        equals('video/webm'),
      );
    });

    test('audio-only containers stay audio', () {
      expect(
        MimeTypeService.resolveMimeType(
          'sound.weba',
          headerBytes: ebmlHeader('webm'),
        ),
        allOf(isNot(startsWith('video/')), isNotNull),
      );
      expect(
        MimeTypeService.resolveMimeType(
          'sound.mka',
          headerBytes: ebmlHeader('matroska'),
        ),
        allOf(isNot(startsWith('video/')), isNotNull),
      );
    });

    test('malformed EBML does not throw and keeps a usable result', () {
      final List<int> truncated = <int>[0x1A, 0x45, 0xDF, 0xA3];
      expect(
        MimeTypeService.resolveMimeType('broken.mkv', headerBytes: truncated),
        equals('video/x-matroska'),
      );
      expect(
        MimeTypeService.resolveMimeType('broken.weba', headerBytes: truncated),
        isNotNull,
      );
    });
  });

  group('MimeTypeService.resolveMimeType — non-EBML unchanged', () {
    final Map<String, List<int>> cases = <String, List<int>>{
      'photo.jpg': <int>[0xFF, 0xD8, 0xFF, 0xE0],
      'photo.png': <int>[0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A],
      'anim.gif': <int>[0x47, 0x49, 0x46, 0x38, 0x39, 0x61],
      'clip.flv': <int>[0x46, 0x4C, 0x56, 0x01],
      'clip.mp4': <int>[
        0x00,
        0x00,
        0x00,
        0x18,
        0x66,
        0x74,
        0x79,
        0x70,
        0x69,
        0x73,
        0x6F,
        0x6D,
      ],
      'clip.mov': <int>[
        0x00,
        0x00,
        0x00,
        0x14,
        0x66,
        0x74,
        0x79,
        0x70,
        0x71,
        0x74,
      ],
    };

    for (final entry in cases.entries) {
      test('${entry.key} keeps its detected type', () {
        final String? withHeader = MimeTypeService.resolveMimeType(
          entry.key,
          headerBytes: entry.value,
        );
        expect(withHeader, equals(lookupMimeType(entry.key)));
      });
    }
  });

  group('MimeTypeService.resolveMimeType — extension-only lookups', () {
    test('extensions keep matching dart:mime', () {
      for (final path in <String>[
        'a.jpg',
        'a.png',
        'a.gif',
        'a.flv',
        'a.mp4',
        'a.mov',
        'a.mkv',
        'a.webm',
      ]) {
        expect(
          MimeTypeService.resolveMimeType(path),
          equals(lookupMimeType(path)),
          reason: path,
        );
      }
    });

    test('unknown extension returns null', () {
      expect(MimeTypeService.resolveMimeType('a.unknownext'), isNull);
    });
  });
}
