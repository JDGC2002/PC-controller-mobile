import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pc_controller/clipboard_images.dart';

void main() {
  test('rearma la imagen con varios fragmentos binarios', () async {
    final first = Uint8List(64 * 1024)..fillRange(0, 64 * 1024, 42);
    final last = Uint8List.fromList([3, 4, 5]);
    final chunks = [first, last].iterator;

    final image = await readClipboardImage(
      first.length + last.length,
      () async => chunks.moveNext() ? chunks.current : null,
    );

    expect(image.length, 65539);
    expect(image[65535], 42);
    expect(image.sublist(65536), [3, 4, 5]);
  });

  test('rechaza un tamaño excesivo antes de leer la red', () async {
    await expectLater(
      readClipboardImage(maxClipboardImage + 1, () async {
        fail('no debe leer fragmentos');
      }),
      throwsA(isA<ClipboardImageError>().having((e) => e.code, 'code', 'size')),
    );
  });

  test('rechaza el cierre prematuro y los fragmentos sobrantes', () async {
    for (final frame in <Object?>[null, Uint8List(34), 'no es binario']) {
      await expectLater(
        readClipboardImage(33, () async => frame),
        throwsA(
          isA<ClipboardImageError>().having((e) => e.code, 'code', 'invalid'),
        ),
      );
    }
  });
}
