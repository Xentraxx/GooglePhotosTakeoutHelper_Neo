/// Regression tests for issue #157: with `--fix-extensions none`, Step 2 must
/// not silently drop media files whose extension, MIME classification or
/// sidecar naming is unusual. Discovery combines three independent signals:
/// extension, content sniff and Takeout JSON sidecar.
library;

import 'dart:io';

import 'package:gpth_neo/gpth_lib_exports.dart';
import 'package:path/path.dart' as path;
import 'package:test/test.dart';

import '../setup/test_setup.dart';

void main() {
  group('Step 2 discovery with --fix-extensions none (issue #157)', () {
    late TestFixture fixture;

    setUp(() async {
      fixture = TestFixture();
      await fixture.setUp();
    });

    tearDown(() async {
      await fixture.tearDown();
    });

    ProcessingContext makeContext() {
      final outputDir = fixture.createDirectory('output');
      return ProcessingContext(
        config: ProcessingConfig(
          inputPath: fixture.basePath,
          outputPath: outputDir.path,
          extensionFixing: ExtensionFixingMode.none,
        ),
        mediaCollection: MediaEntityCollection([]),
        inputDirectory: Directory(fixture.basePath),
        outputDirectory: outputDir,
      );
    }

    File createYearFile(final String name, final List<int> bytes) {
      final file = File(path.join(fixture.basePath, 'Photos from 2023', name));
      file.createSync(recursive: true);
      file.writeAsBytesSync(bytes, flush: true);
      return file;
    }

    void createSidecar(final String mediaName) {
      File(
          path.join(
            fixture.basePath,
            'Photos from 2023',
            '$mediaName.supplemental-metadata.json',
          ),
        )
        ..createSync(recursive: true)
        ..writeAsStringSync(
          '{"photoTakenTime": {"timestamp": "1672531200"}}',
          flush: true,
        );
    }

    Future<Set<String>> discoverNames() async {
      final context = makeContext();
      await const DiscoverMediaService().discover(context);
      return context.mediaCollection.entities
          .map((final entity) => path.basename(entity.primaryFile.sourcePath))
          .toSet();
    }

    // EBML signature shared by Matroska/WebM — `dart:mime` reports it as
    // `audio/weba` (upstream dart-lang/tools#421).
    final List<int> ebmlBytes = <int>[
      0x1A,
      0x45,
      0xDF,
      0xA3,
      ...List<int>.filled(64, 0),
    ];
    final List<int> jpegBytes = <int>[
      0xFF,
      0xD8,
      0xFF,
      0xE0,
      ...List<int>.filled(64, 0),
    ];

    test('discovers Matroska/WebM that mime reports as audio/weba', () async {
      createYearFile('clip.mkv', ebmlBytes);
      createYearFile('clip.webm', ebmlBytes);

      final names = await discoverNames();

      expect(names, containsAll(<String>['clip.mkv', 'clip.webm']));
    });

    test('discovers an EBML video container with no extension', () async {
      createYearFile('clip', ebmlBytes);

      final names = await discoverNames();

      expect(names, contains('clip'));
    });

    test('discovers a JPEG whose extension is wrong', () async {
      createYearFile('photo.txt', jpegBytes);

      final names = await discoverNames();

      expect(names, contains('photo.txt'));
    });

    test(
      'discovers media proven only by a supplemental-metadata sidecar',
      () async {
        // Unknown extension + unrecognizable content: only the Takeout sidecar
        // says this is media. The old literal `<file>.json` lookup missed it.
        createYearFile('mystery.dat', <int>[1, 2, 3, 4]);
        createSidecar('mystery.dat');

        final names = await discoverNames();

        expect(names, contains('mystery.dat'));
      },
    );

    test('does not treat audio-only WebM/Matroska as media', () async {
      createYearFile('sound.weba', ebmlBytes);
      createYearFile('sound.mka', ebmlBytes);

      final names = await discoverNames();

      expect(names, isNot(contains('sound.weba')));
      expect(names, isNot(contains('sound.mka')));
    });

    test('does not discover sidecars or unrelated non-media files', () async {
      createYearFile('photo.jpg', jpegBytes);
      createSidecar('photo.jpg');
      createYearFile('notes.txt', List<int>.filled(32, 65));
      createYearFile('metadata.json', '{}'.codeUnits);

      final names = await discoverNames();

      expect(names, equals(<String>{'photo.jpg'}));
    });
  });
}
