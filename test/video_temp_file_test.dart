import 'dart:typed_data';

import 'package:fluffychat/utils/video_temp_file.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

void main() {
  final mp4Header = Uint8List.fromList([
    0, 0, 0, 0x18, 0x66, 0x74, 0x79, 0x70, 0x69, 0x73, 0x6f, 0x6d, //
    0, 0, 2, 0, 0x69, 0x73, 0x6f, 0x6d, 0x69, 0x73, 0x6f, 0x32,
  ]);

  test('mp4 bytes named .gif get an mp4 extension', () {
    final file = MatrixFile(
      bytes: mp4Header,
      name: 'tenor.gif',
      mimeType: 'image/gif',
    );
    expect(videoFileExtension(file), 'mp4');
  });

  test('falls back to the declared mimetype', () {
    final file = MatrixFile(
      bytes: Uint8List.fromList([1, 2, 3]),
      name: 'clip',
      mimeType: 'video/quicktime',
    );
    expect(videoFileExtension(file), 'mov');
  });
}
