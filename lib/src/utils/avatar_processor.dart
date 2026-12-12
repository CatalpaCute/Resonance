import 'dart:math';
import 'dart:typed_data';

import 'package:image/image.dart' as img;

class AvatarProcessor {
  const AvatarProcessor(this.unsupportedMessage);
  final String unsupportedMessage;
  Uint8List centerSquare(Uint8List sourceBytes) {
    final img.Image? decoded = _decodeSupportedAvatarImage(sourceBytes);
    if (decoded == null) {
      throw FormatException(unsupportedMessage);
    }

    final int squareSize = min(decoded.width, decoded.height);
    final int cropX = ((decoded.width - squareSize) / 2).round();
    final int cropY = ((decoded.height - squareSize) / 2).round();
    final img.Image cropped = img.copyCrop(
      decoded,
      x: cropX,
      y: cropY,
      width: squareSize,
      height: squareSize,
    );
    final img.Image resized = squareSize > 512
        ? img.copyResize(cropped, width: 512, height: 512)
        : cropped;
    return Uint8List.fromList(img.encodeJpg(resized, quality: 88));
  }

  Uint8List normalize(Uint8List sourceBytes) {
    final img.Image? decoded = _decodeSupportedAvatarImage(sourceBytes);
    if (decoded == null) {
      throw FormatException(unsupportedMessage);
    }
    final img.Image resized = decoded.width > 512 || decoded.height > 512
        ? img.copyResize(
            decoded,
            width: decoded.width >= decoded.height ? 512 : null,
            height: decoded.height > decoded.width ? 512 : null,
          )
        : decoded;
    return Uint8List.fromList(img.encodeJpg(resized, quality: 88));
  }

  // Restrict decoding to JPEG, PNG, and WebP so Dart AOT can tree-shake the
  // remaining formats bundled in package:image.
  img.Image? _decodeSupportedAvatarImage(Uint8List bytes) {
    if (bytes.length >= 3 &&
        bytes[0] == 0xFF &&
        bytes[1] == 0xD8 &&
        bytes[2] == 0xFF) {
      return img.decodeJpg(bytes);
    }
    if (bytes.length >= 8 &&
        bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4E &&
        bytes[3] == 0x47 &&
        bytes[4] == 0x0D &&
        bytes[5] == 0x0A &&
        bytes[6] == 0x1A &&
        bytes[7] == 0x0A) {
      return img.decodePng(bytes);
    }
    if (bytes.length >= 12 &&
        bytes[0] == 0x52 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x46 &&
        bytes[8] == 0x57 &&
        bytes[9] == 0x45 &&
        bytes[10] == 0x42 &&
        bytes[11] == 0x50) {
      return img.decodeWebP(bytes);
    }
    return null;
  }
}
