import 'package:flutter_test/flutter_test.dart';
import 'package:numista_ai/utils/sd_filename_sorter.dart';

void main() {
  group('sd_filename_sorter', () {
    test('sorts camera filenames naturally including rollover folders', () {
      final raw = [
        'DCIM/101CANON/IMG_0010.JPG',
        'DCIM/101CANON/IMG_0002.JPG',
        'DCIM/100CANON/IMG_9999.JPG',
        'DCIM/100CANON/IMG_9998.JPG',
        'DCIM/101CANON/IMG_0001.JPG',
        'DCIM/.DS_Store',
        'DCIM/101CANON/._IMG_0001.JPG',
        'DCIM/101CANON/Thumbs.db',
        'DCIM/101CANON/IMG_0005.CR2',
        'DCIM/101CANON/VIDEO.MP4',
      ];

      final res = sortAndFilterSdItems<String>(
        items: raw,
        relativePathOf: (s) => s,
        basenameOf: extractBasename,
      );

      expect(res.accepted, [
        'DCIM/100CANON/IMG_9998.JPG',
        'DCIM/100CANON/IMG_9999.JPG',
        'DCIM/101CANON/IMG_0001.JPG',
        'DCIM/101CANON/IMG_0002.JPG',
        'DCIM/101CANON/IMG_0010.JPG',
      ]);
      expect(res.skippedJunk.length, 3);
      expect(res.skippedUnsupported.length, 2);
      expect(res.skippedUnsupportedNotice, contains('Skipped 2 unsupported files'));
      expect(compareNaturalPaths('IMG_2.JPG', 'IMG_10.JPG'), lessThan(0));
    });

    test('disambiguates colliding basenames across camera rollover directories', () {
      final raw = [
        'DCIM/100CANON/IMG_0001.JPG',
        'DCIM/100CANON/IMG_0002.JPG',
        'DCIM/101CANON/IMG_0001.JPG',
      ];
      final res = sortAndFilterSdItems<String>(
        items: raw,
        relativePathOf: (s) => s,
        basenameOf: extractBasename,
      );
      expect(res.displaySourceFilenames[0], '100CANON/IMG_0001.JPG');
      expect(res.displaySourceFilenames[1], 'IMG_0002.JPG');
      expect(res.displaySourceFilenames[2], '101CANON/IMG_0001.JPG');
    });

    test('normalizes relative paths safely for upload', () {
      expect(
        normalizeRelativePathForUpload(r'\DCIM\100CANON\IMG_0001.JPG', 'IMG_0001.JPG'),
        'DCIM/100CANON/IMG_0001.JPG',
      );
      expect(
        normalizeRelativePathForUpload('a/b/c/d/e/f/g/IMG_1.JPG', 'IMG_1.JPG'),
        'c/d/e/f/g/IMG_1.JPG',
      );
    });
  });
}
