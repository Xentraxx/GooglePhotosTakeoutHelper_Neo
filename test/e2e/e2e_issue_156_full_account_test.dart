/// End-to-end test for Issue #156: a full-account Takeout must resolve to the
/// Google Photos folder instead of an unrelated service folder.
/// (https://github.com/Xentraxx/GooglePhotosTakeoutHelper_Neo/issues/156)
///
/// A full-account export contains ~40 service folders (Drive, Keep, Gmail, …)
/// next to the localized Google Photos folder. Previously the resolver accepted
/// the Takeout root itself (because some unrelated folder held an image) or
/// returned the first subfolder that merely contained media files — which is
/// filesystem-order dependent and picked e.g. `Drive`.
///
/// These tests verify:
/// 1. an extracted full-account Takeout resolves to `Google Fotos`,
/// 2. the pipeline only touches files inside that folder and leaves Drive/Keep
///    files untouched,
/// 3. the same holds for the built-in archive extraction path (tgz), which
///    extracts everything and resolves the Photos folder afterwards.
// ignore_for_file: avoid_redundant_argument_values
@Timeout(Duration(seconds: 180))
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:gpth_neo/gpth_lib_exports.dart';
import 'package:path/path.dart' as path;
import 'package:test/test.dart';

import '../setup/test_setup.dart';

/// Minimal JPEG (SOI + EOI) so Step 1/2 recognize the file as an image.
Uint8List _jpegBytes(final int padLength) {
  final builder = BytesBuilder();
  builder.add([0xFF, 0xD8]); // SOI
  builder.add(List<int>.filled(padLength, 0x42));
  builder.add([0xFF, 0xD9]); // EOI
  return builder.toBytes();
}

/// Builds a Google Photos sidecar JSON with the given photoTakenTime.
String _sidecarJson({
  required final String photoTakenTimestamp,
  required final String title,
}) => jsonEncode({
  'title': title,
  'description': '',
  'imageViews': '0',
  'creationTime': {'timestamp': photoTakenTimestamp, 'formatted': 'test'},
  'photoTakenTime': {'timestamp': photoTakenTimestamp, 'formatted': 'test'},
  'geoData': {
    'latitude': 0.0,
    'longitude': 0.0,
    'altitude': 0.0,
    'latitudeSpan': 0.0,
    'longitudeSpan': 0.0,
  },
  'geoDataExif': {
    'latitude': 0.0,
    'longitude': 0.0,
    'altitude': 0.0,
    'latitudeSpan': 0.0,
    'longitudeSpan': 0.0,
  },
});

/// Creates a .tgz archive with the given entries.
Future<File> _createTgz(
  final Directory dir,
  final String fileName,
  final Map<String, List<int>> files,
) async {
  final archive = Archive();
  for (final entry in files.entries) {
    archive.addFile(ArchiveFile.bytes(entry.key, entry.value));
  }
  final tarBytes = TarEncoder().encode(archive);
  final tgzBytes = gzip.encode(tarBytes);
  final f = File(path.join(dir.path, fileName));
  await f.writeAsBytes(tgzBytes, flush: true);
  return f;
}

/// Builds the abridged layout of the reporter's full-account Takeout:
/// Google Photos (`Google Fotos`) plus unrelated services that also contain
/// images (Keep) or image subfolders (Drive).
void _createFullAccountTakeout(final TestFixture fixture) {
  fixture.createDirectory('Takeout/Google Fotos/Fotos von 2023');
  fixture.createImageWithExif('Takeout/Google Fotos/Fotos von 2023/foto.jpg');

  fixture.createDirectory('Takeout/Google Notizen');
  fixture.createFile(
    'Takeout/Google Notizen/1701ce3b5f7.b334b83222535af0.png',
    <int>[0x89, 0x50, 0x4E, 0x47, 1, 2, 3],
  );

  fixture.createDirectory('Takeout/Drive/Documents');
  fixture.createImageWithExif('Takeout/Drive/Documents/drive-photo.jpg');

  fixture.createDirectory('Takeout/Gmail');
  fixture.createDirectory('Takeout/Maps');
  fixture.createDirectory('Takeout/Chrome');
}

void main() {
  group('E2E Issue #156: full-account Takeout resolution', () {
    late TestFixture fixture;
    late ProcessingPipeline pipeline;

    setUpAll(() async {
      await ServiceContainer.instance.initialize();
    });

    setUp(() async {
      fixture = TestFixture();
      await fixture.setUp();
      pipeline = const ProcessingPipeline();
    });

    tearDown(() async {
      await fixture.tearDown();
    });

    tearDownAll(() async {
      await ServiceContainer.instance.dispose();
      await ServiceContainer.reset();
      await cleanupAllFixtures();
    });

    test('extracted full-account Takeout resolves to Google Fotos', () {
      _createFullAccountTakeout(fixture);

      final resolved = PathResolverService.resolveGooglePhotosPath(
        path.join(fixture.basePath, 'Takeout'),
      );

      expect(
        resolved,
        equals(path.join(fixture.basePath, 'Takeout', 'Google Fotos')),
      );
      expect(path.basename(resolved), isNot(equals('Drive')));
      expect(resolved, isNot(equals(path.join(fixture.basePath, 'Takeout'))));
    });

    test(
      'pipeline processes only the Photos folder, unrelated services are untouched',
      () async {
        final sc = ServiceContainer.instance;
        final exifTool = await ExifToolService.find();
        sc.exifTool = exifTool;
        sc.globalConfig.exifToolInstalled = exifTool != null;

        _createFullAccountTakeout(fixture);

        final googlePhotosPath = PathResolverService.resolveGooglePhotosPath(
          path.join(fixture.basePath, 'Takeout'),
        );
        final outputPath = path.join(
          fixture.basePath,
          'output_${uniqueTestId()}',
        );
        await Directory(outputPath).create(recursive: true);

        final result = await pipeline.execute(
          config: ProcessingConfig(
            disableResumeCheck: true,
            inputPath: googlePhotosPath,
            outputPath: outputPath,
            albumBehavior: AlbumBehavior.nothing,
            dateDivision: DateDivisionLevel.year,
            writeExif: exifTool != null,
          ),
          inputDirectory: Directory(googlePhotosPath),
          outputDirectory: Directory(outputPath),
        );
        expect(result.isSuccess, isTrue);

        // The Google Photos asset is moved to the output (its folder depends on
        // the date extracted from the fixture image).
        final movedPhotos = <File>[];
        await for (final entity in Directory(
          path.join(outputPath, 'ALL_PHOTOS'),
        ).list(recursive: true)) {
          if (entity is File && path.basename(entity.path) == 'foto.jpg') {
            movedPhotos.add(entity);
          }
        }
        expect(
          movedPhotos,
          hasLength(1),
          reason: 'the Google Photos asset must be processed',
        );

        // No file from Drive or Keep must be moved into the output.
        final outputFiles = <String>[];
        await for (final entity in Directory(
          outputPath,
        ).list(recursive: true)) {
          if (entity is File) outputFiles.add(path.basename(entity.path));
        }
        expect(outputFiles, isNot(contains('drive-photo.jpg')));
        expect(
          outputFiles,
          isNot(contains('1701ce3b5f7.b334b83222535af0.png')),
        );

        // Unrelated services stay where they are (the issue reported that
        // Keep images were moved out of the Takeout folder).
        expect(
          await File(
            path.join(
              fixture.basePath,
              'Takeout',
              'Google Notizen',
              '1701ce3b5f7.b334b83222535af0.png',
            ),
          ).exists(),
          isTrue,
        );
        expect(
          await File(
            path.join(
              fixture.basePath,
              'Takeout',
              'Drive',
              'Documents',
              'drive-photo.jpg',
            ),
          ).exists(),
          isTrue,
        );
      },
    );

    test(
      'built-in extraction resolves Google Fotos inside a full account',
      () async {
        final sc = ServiceContainer.instance;
        final exifTool = await ExifToolService.find();
        sc.exifTool = exifTool;
        sc.globalConfig.exifToolInstalled = exifTool != null;

        final inputDir = fixture.createDirectory('input_${uniqueTestId()}');

        // Full-account export as tgz: Photos plus unrelated services. GPTH
        // extracts everything (single pass) and must then identify the Photos
        // folder deterministically.
        await _createTgz(inputDir, 'takeout.tgz', {
          'Takeout/Google Fotos/Fotos von 2023/P156_foto.jpg': _jpegBytes(
            64,
          ).toList(),
          'Takeout/Google Fotos/Fotos von 2023/'
              'P156_foto.jpg.supplemental-metadata.json': utf8.encode(
            _sidecarJson(
              photoTakenTimestamp: '1718445600',
              title: 'P156_foto.jpg',
            ),
          ),
          'Takeout/Drive/Documents/P156_drive.jpg': _jpegBytes(96).toList(),
          'Takeout/Google Notizen/P156_keep.png': <int>[
            0x89,
            0x50,
            0x4E,
            0x47,
            1,
            2,
            3,
          ],
        });

        final archives = inputDir
            .listSync()
            .whereType<File>()
            .where(ArchiveExtractionService.isSupportedArchive)
            .toList();
        expect(archives, hasLength(1));

        final extractDir = Directory(
          path.join(inputDir.path, '.gpth-unzipped'),
        );
        await ServiceContainer.instance.interactiveService.extractAll(
          archives,
          extractDir,
        );

        final googlePhotosPath = PathResolverService.resolveGooglePhotosPath(
          extractDir.path,
        );
        expect(
          googlePhotosPath,
          equals(path.join(extractDir.path, 'Takeout', 'Google Fotos')),
        );

        // Everything is extracted (full extraction), but only the Photos folder
        // is processed.
        final outputPath = path.join(
          fixture.basePath,
          'output_${uniqueTestId()}',
        );
        await Directory(outputPath).create(recursive: true);

        final result = await pipeline.execute(
          config: ProcessingConfig(
            disableResumeCheck: true,
            inputPath: googlePhotosPath,
            outputPath: outputPath,
            albumBehavior: AlbumBehavior.nothing,
            dateDivision: DateDivisionLevel.year,
            writeExif: exifTool != null,
          ),
          inputDirectory: Directory(googlePhotosPath),
          outputDirectory: Directory(outputPath),
        );
        expect(result.isSuccess, isTrue);

        final movedPhoto = File(
          path.join(outputPath, 'ALL_PHOTOS', '2024', 'P156_foto.jpg'),
        );
        expect(await movedPhoto.exists(), isTrue);

        final outputFiles = <String>[];
        await for (final entity in Directory(
          outputPath,
        ).list(recursive: true)) {
          if (entity is File) outputFiles.add(path.basename(entity.path));
        }
        expect(outputFiles, isNot(contains('P156_drive.jpg')));
        expect(outputFiles, isNot(contains('P156_keep.png')));

        // Unrelated extracted content is left in place.
        expect(
          await File(
            path.join(
              extractDir.path,
              'Takeout',
              'Drive',
              'Documents',
              'P156_drive.jpg',
            ),
          ).exists(),
          isTrue,
        );
      },
    );
  });
}
