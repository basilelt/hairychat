// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/utils/klipy/klipy_client.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Map<String, Object> size(String name, {int? gif, int? webp}) => {
    if (gif != null) 'gif': {'url': 'https://k.test/$name.gif', 'size': gif},
    if (webp != null)
      'webp': {'url': 'https://k.test/$name.webp', 'size': webp},
  };

  String? sent(Map<String, Object> file) =>
      parseKlipyItem({'slug': 's', 'file': file})?.send.url.pathSegments.last;

  const tooBig = klipyMaxSendBytes + 1;

  test('sends the md gif when it fits', () {
    expect(
      sent({
        'md': size('md', gif: 100, webp: 10),
        'sm': size('sm', gif: 50, webp: 5),
      }),
      'md.gif',
    );
  });

  test('prefers a smaller gif over a webp when the md gif is too big', () {
    expect(
      sent({
        'hd': size('hd', gif: tooBig, webp: 20),
        'md': size('md', gif: tooBig, webp: 10),
        'sm': size('sm', gif: 50, webp: 5),
      }),
      'sm.gif',
    );
    expect(
      sent({
        'md': size('md', gif: tooBig, webp: 10),
        'sm': size('sm', gif: tooBig, webp: 5),
        'xs': size('xs', gif: 50, webp: 2),
      }),
      'xs.gif',
    );
  });

  test('falls back to webp when no gif fits', () {
    expect(sent({'md': size('md', gif: tooBig, webp: 10)}), 'md.webp');
  });
}
