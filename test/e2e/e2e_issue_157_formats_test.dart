/// End-to-end test for Issue #157: GIF, FLV, MKV and WebM files must be
/// discovered, sorted and metadata-processed without the misleading
/// "unsupported/unusual mime type" diagnostics or ExifTool write failures.
///
/// Regression covered:
/// - `dart:mime` reports the EBML signature as `audio/weba`, which made Step 4
///   log "unusual mime type" and Step 7 queue MKV/WebM into the image batch,
///   where ExifTool rejected them ("Writing of MKV files is not yet supported")
///   and forced the whole batch to be retried file-by-file.
/// - GIF has no EXIF date of its own and used to be reported as unsupported.
/// - FLV cannot be written by ExifTool at all.
// ignore_for_file: avoid_redundant_argument_values
@Timeout(Duration(seconds: 180))
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:gpth_neo/gpth_lib_exports.dart';
import 'package:path/path.dart' as path;
import 'package:test/test.dart';

import '../setup/test_setup.dart';

/// Minimal EBML header carrying [docType] (0x4282) — enough for
/// `MimeTypeService.resolveMimeType` and `dart:mime` header sniffing.
Uint8List _ebmlBytes(final String docType) {
  final List<int> docTypeBytes = docType.codeUnits;
  final List<int> payload = <int>[
    0x42,
    0x86,
    0x81,
    0x01,
    0x42,
    0x82,
    0x80 | docTypeBytes.length,
    ...docTypeBytes,
  ];
  return Uint8List.fromList(<int>[
    0x1A,
    0x45,
    0xDF,
    0xA3,
    0x80 | payload.length,
    ...payload,
    ...List<int>.filled(512, 0),
  ]);
}

/// 1x1 transparent GIF89a.
final Uint8List _gifBytes = base64Decode(
  'R0lGODlhAQABAIAAAAAAAP///yH5BAEAAAAALAAAAAABAAEAAAIBRAA7',
);

/// "FLV\x01" signature.
final Uint8List _flvBytes = Uint8List.fromList(<int>[
  0x46,
  0x4C,
  0x56,
  0x01,
  ...List<int>.filled(64, 0),
]);

/// Minimal MP4 container ('ftyp' + 'isom').
final Uint8List _mp4Bytes = Uint8List.fromList(<int>[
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
  ...List<int>.filled(64, 0),
]);

String _photoJson(final String title) => jsonEncode(<String, dynamic>{
  'title': title,
  'photoTakenTime': <String, String>{'timestamp': '1687110000'},
  'geoData': <String, dynamic>{
    'latitude': 0.0,
    'longitude': 0.0,
    'altitude': 0.0,
  },
});

/// Appends [padding] bytes so Step 3's duplicate detection keeps every fixture.
Uint8List _distinct(final Uint8List bytes, final int padding) =>
    Uint8List.fromList(<int>[...bytes, ...List<int>.filled(padding, 0)]);

void main() {
  group('E2E Issue #157: GIF/FLV/MKV/WebM formats', () {
    late TestFixture fixture;
    late String outputPath;

    setUp(() async {
      fixture = TestFixture();
      await fixture.setUp();
      outputPath = path.join(fixture.basePath, 'output_${uniqueTestId()}');
      await Directory(outputPath).create(recursive: true);
    });

    tearDown(() async {
      await fixture.tearDown();
    });

    tearDownAll(() async {
      await ServiceContainer.instance.dispose();
      await ServiceContainer.reset();
      await cleanupAllFixtures();
    });

    test(
      'all formats are discovered, moved and processed without errors',
      () async {
        // A logger without file sink keeps the process-wide sink free, so the
        // pipeline's own (saveLog default true) logger writes into outputPath.
        await ServiceContainer.instance.initialize(
          loggingService: LoggingService(enableColors: false, saveLog: false),
        );

        final takeoutDir = fixture.createDirectory('Takeout_${uniqueTestId()}');
        final googlePhotosDir = fixture.createDirectory(
          path.join(takeoutDir.path, 'Google Photos'),
        );
        final yearDir = fixture.createDirectory(
          path.join(googlePhotosDir.path, 'Photos from 2023'),
        );

        final Map<String, Uint8List> fixtures = <String, Uint8List>{
          'movie.mkv': _distinct(_ebmlBytes('matroska'), 1),
          'movie.webm': _distinct(_ebmlBytes('webm'), 2),
          'anim.gif': _distinct(_gifBytes, 3),
          'clip.flv': _distinct(_flvBytes, 4),
          'video.mp4': _distinct(_mp4Bytes, 5),
        };
        for (final entry in fixtures.entries) {
          fixture.createFile(path.join(yearDir.path, entry.key), entry.value);
          fixture.createFile(
            path.join(yearDir.path, '${entry.key}.json'),
            utf8.encode(_photoJson(entry.key)),
          );
        }

        final googlePhotosPath = PathResolverService.resolveGooglePhotosPath(
          takeoutDir.path,
        );
        final result = await const ProcessingPipeline().execute(
          config: ProcessingConfig(
            disableResumeCheck: true,
            inputPath: googlePhotosPath,
            outputPath: outputPath,
            albumBehavior: AlbumBehavior.nothing,
            dateDivision: DateDivisionLevel.none,
            extensionFixing: ExtensionFixingMode.standard,
          ),
          inputDirectory: Directory(googlePhotosPath),
          outputDirectory: Directory(outputPath),
        );

        expect(result.isSuccess, isTrue);

        final outputNames = Directory(outputPath)
            .listSync(recursive: true)
            .whereType<File>()
            .map((final f) => path.basename(f.path))
            .toSet();

        for (final name in fixtures.keys) {
          expect(
            outputNames,
            contains(name),
            reason: '$name must survive discovery and the move step',
          );
        }

        // The pipeline writes its own log file into the output folder; reading
        // it is the only way to assert on diagnostics (the pipeline replaces
        // the process-wide logger with one derived from the config).
        final List<File> logFiles = Directory(outputPath)
            .listSync()
            .whereType<File>()
            .where(
              (final f) =>
                  path.basename(f.path).startsWith('gpth_') &&
                  f.path.endsWith('.log'),
            )
            .toList();
        expect(
          logFiles,
          hasLength(1),
          reason: 'expected one pipeline log file',
        );

        final String allMessages = logFiles.single.readAsStringSync();
        expect(
          allMessages,
          contains('Step 7/8'),
          reason: 'sanity check that the pipeline log was actually read',
        );

        expect(
          allMessages,
          isNot(contains('unusual mime type')),
          reason: 'GIF/MKV/WebM must not be reported as unsupported',
        );
        expect(
          allMessages,
          isNot(contains('not yet supported')),
          reason: 'ExifTool write rejections must be prevented by the pre-skip',
        );
        expect(
          allMessages,
          isNot(contains('Batch metadata write failed')),
          reason: 'One unwritable format must not break the whole batch',
        );
        expect(
          allMessages,
          isNot(contains('Could not determine correct extension')),
          reason: 'Valid .mkv/.webm must not trigger Step 1 warnings',
        );
      },
    );
  });
}
