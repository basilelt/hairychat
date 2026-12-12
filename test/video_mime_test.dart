import 'dart:typed_data';

import 'package:fluffychat/utils/resize_video.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final webm = Uint8List.fromList([0x1A, 0x45, 0xDF, 0xA3, 0, 0, 0, 0]);

  test('webm bytes without a declared type are video/webm', () {
    expect(videoMimeType(null, 'video', webm), 'video/webm');
  });

  test('declared video type wins', () {
    expect(videoMimeType('video/mp4', 'clip.mp4', webm), 'video/mp4');
  });

  test('audio/weba from the picker becomes video/webm', () {
    expect(videoMimeType('audio/weba', 'clip', webm), 'video/webm');
  });

  test('unknown content falls back to mp4', () {
    expect(
      videoMimeType(null, 'clip', Uint8List.fromList([1, 2, 3])),
      'video/mp4',
    );
  });
}
