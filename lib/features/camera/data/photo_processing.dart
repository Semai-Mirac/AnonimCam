import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

/// Saf Dart piksel işleme: Flutter'a bağımlı değildir, `Isolate.run` içinde çalışır.

// ---------------------------------------------------------------------------
// Aşama A: tespit için dik (EXIF döndürmesi uygulanmış) ve küçültülmüş kare.
// ---------------------------------------------------------------------------

class PrepareRequest {
  const PrepareRequest({
    required this.path,
    required this.maxSide,
    required this.nv21,
  });
  final String path;
  final int maxSide;

  /// true: NV21 (Android), false: BGRA8888 (iOS).
  final bool nv21;
}

class PreparedDetection {
  const PreparedDetection({
    required this.width,
    required this.height,
    required this.bytes,
  });

  /// Küçültülmüş (tespit) görüntünün boyutu; çift sayıdır.
  final int width;
  final int height;
  final Uint8List bytes;
}

PreparedDetection prepareDetectionImage(PrepareRequest r) {
  final decoded = img.decodeJpg(File(r.path).readAsBytesSync());
  if (decoded == null) throw const FormatException('JPEG çözülemedi');
  final baked = img.bakeOrientation(decoded);

  final scale = math.min(1.0, r.maxSide / math.max(baked.width, baked.height));
  var dw = (baked.width * scale).round();
  var dh = (baked.height * scale).round();
  dw = math.max(2, dw - dw % 2);
  dh = math.max(2, dh - dh % 2);
  final small = (dw == baked.width && dh == baked.height)
      ? baked
      : img.copyResize(baked,
          width: dw, height: dh, interpolation: img.Interpolation.average);

  final px = small.buffer.asUint8List();
  final ch = small.numChannels;
  final bytes = r.nv21 ? _toNv21(px, ch, dw, dh) : _toBgra(px, ch, dw, dh);
  return PreparedDetection(width: dw, height: dh, bytes: bytes);
}

Uint8List _toNv21(Uint8List p, int ch, int w, int h) {
  final out = Uint8List(w * h + (w * h) ~/ 2);
  var yi = 0;
  for (var y = 0; y < h; y++) {
    var i = y * w * ch;
    for (var x = 0; x < w; x++, i += ch) {
      final r = p[i], g = p[i + 1], b = p[i + 2];
      out[yi++] = (((66 * r + 129 * g + 25 * b + 128) >> 8) + 16).clamp(0, 255);
    }
  }
  var uv = w * h;
  for (var y = 0; y < h; y += 2) {
    for (var x = 0; x < w; x += 2) {
      final i = (y * w + x) * ch;
      final r = p[i], g = p[i + 1], b = p[i + 2];
      out[uv++] = (((112 * r - 94 * g - 18 * b + 128) >> 8) + 128).clamp(0, 255);
      out[uv++] = (((-38 * r - 74 * g + 112 * b + 128) >> 8) + 128).clamp(0, 255);
    }
  }
  return out;
}

Uint8List _toBgra(Uint8List p, int ch, int w, int h) {
  final out = Uint8List(w * h * 4);
  for (var n = 0; n < w * h; n++) {
    final i = n * ch;
    final o = n * 4;
    out[o] = p[i + 2];
    out[o + 1] = p[i + 1];
    out[o + 2] = p[i];
    out[o + 3] = 255;
  }
  return out;
}

// ---------------------------------------------------------------------------
// Aşama B: efektleri piksellere kalıcı işle ve JPEG olarak yaz (EXIF'siz).
// ---------------------------------------------------------------------------

/// 0 = bulanık, 1 = mozaik, 2 = siyah kutu, 3 = maske (AnonymizeEffect.index).
class BakeRequest {
  const BakeRequest({
    required this.path,
    required this.outPath,
    required this.rects,
    required this.effect,
    required this.intensity,
    this.quality = 92,
  });

  final String path;
  final String outPath;

  /// Normalize [l, t, r, b] dörtlüleri art arda.
  final List<double> rects;
  final int effect;
  final double intensity;
  final int quality;
}

class BakeResult {
  const BakeResult(this.width, this.height, this.regionCount);
  final int width;
  final int height;
  final int regionCount;
}

BakeResult bakeEffects(BakeRequest r) {
  final decoded = img.decodeJpg(File(r.path).readAsBytesSync());
  if (decoded == null) throw const FormatException('JPEG çözülemedi');
  var image = img.bakeOrientation(decoded);
  if (image.numChannels < 3 || image.format != img.Format.uint8) {
    image = image.convert(format: img.Format.uint8, numChannels: 3);
  }
  // Konum/cihaz bilgisi (EXIF) çıktıya taşınmaz.
  image.exif = img.ExifData();

  final w = image.width, h = image.height, ch = image.numChannels;
  final p = image.buffer.asUint8List();

  var count = 0;
  for (var k = 0; k + 3 < r.rects.length; k += 4) {
    final x0 = (r.rects[k] * w).floor().clamp(0, w - 1);
    final y0 = (r.rects[k + 1] * h).floor().clamp(0, h - 1);
    final x1 = (r.rects[k + 2] * w).ceil().clamp(x0 + 1, w);
    final y1 = (r.rects[k + 3] * h).ceil().clamp(y0 + 1, h);
    if (x1 - x0 < 2 || y1 - y0 < 2) continue;
    switch (r.effect) {
      case 0:
        _blur(p, ch, w, x0, y0, x1, y1, r.intensity);
      case 1:
        _mosaic(p, ch, w, x0, y0, x1, y1, r.intensity);
      case 2:
        _blackBox(p, ch, w, x0, y0, x1, y1, r.intensity);
      case 3:
        _mask(p, ch, w, x0, y0, x1, y1, r.intensity);
    }
    count++;
  }

  final jpg = img.encodeJpg(image, quality: r.quality);
  final part = File('${r.outPath}.part');
  part.writeAsBytesSync(jpg, flush: true);
  part.renameSync(r.outPath);
  return BakeResult(w, h, count);
}

void _blur(Uint8List p, int ch, int w, int x0, int y0, int x1, int y1,
    double intensity) {
  final rw = x1 - x0, rh = y1 - y0;
  final radius =
      math.max(3, (math.min(rw, rh) * (0.06 + 0.10 * intensity)).round());
  var a = Uint8List(rw * rh * 3);
  var b = Uint8List(rw * rh * 3);
  for (var y = 0; y < rh; y++) {
    for (var x = 0; x < rw; x++) {
      final s = ((y0 + y) * w + (x0 + x)) * ch;
      final d = (y * rw + x) * 3;
      a[d] = p[s];
      a[d + 1] = p[s + 1];
      a[d + 2] = p[s + 2];
    }
  }
  for (var pass = 0; pass < 3; pass++) {
    _blurAxis(a, b, rw, rh, radius, true);
    _blurAxis(b, a, rw, rh, radius, false);
  }
  for (var y = 0; y < rh; y++) {
    for (var x = 0; x < rw; x++) {
      final d = ((y0 + y) * w + (x0 + x)) * ch;
      final s = (y * rw + x) * 3;
      p[d] = a[s];
      p[d + 1] = a[s + 1];
      p[d + 2] = a[s + 2];
    }
  }
}

void _blurAxis(
    Uint8List src, Uint8List dst, int rw, int rh, int r, bool horizontal) {
  final lines = horizontal ? rh : rw;
  final n = horizontal ? rw : rh;
  final stride = horizontal ? 3 : rw * 3;
  final lineStep = horizontal ? rw * 3 : 3;
  final div = 2 * r + 1;
  for (var line = 0; line < lines; line++) {
    final base = line * lineStep;
    for (var c = 0; c < 3; c++) {
      int at(int i) => src[base + i * stride + c];
      var sum = at(0) * (r + 1);
      for (var i = 1; i <= r; i++) {
        sum += at(math.min(i, n - 1));
      }
      for (var i = 0; i < n; i++) {
        dst[base + i * stride + c] = sum ~/ div;
        sum += at(math.min(i + r + 1, n - 1)) - at(math.max(i - r, 0));
      }
    }
  }
}

void _mosaic(Uint8List p, int ch, int w, int x0, int y0, int x1, int y1,
    double intensity) {
  final rw = x1 - x0, rh = y1 - y0;
  final cells = 10 - 6 * intensity; // yoğunluk ↑ → daha kaba blok
  final block = math.max(8, (math.min(rw, rh) / cells).round());
  for (var by = y0; by < y1; by += block) {
    for (var bx = x0; bx < x1; bx += block) {
      final ex = math.min(bx + block, x1), ey = math.min(by + block, y1);
      var r = 0, g = 0, b = 0, n = 0;
      for (var y = by; y < ey; y++) {
        for (var x = bx; x < ex; x++) {
          final i = (y * w + x) * ch;
          r += p[i];
          g += p[i + 1];
          b += p[i + 2];
          n++;
        }
      }
      r ~/= n;
      g ~/= n;
      b ~/= n;
      for (var y = by; y < ey; y++) {
        for (var x = bx; x < ex; x++) {
          final i = (y * w + x) * ch;
          p[i] = r;
          p[i + 1] = g;
          p[i + 2] = b;
        }
      }
    }
  }
}

void _blackBox(Uint8List p, int ch, int w, int x0, int y0, int x1, int y1,
    double intensity) {
  final keep = 1 - (0.9 + 0.1 * intensity);
  for (var y = y0; y < y1; y++) {
    for (var x = x0; x < x1; x++) {
      final i = (y * w + x) * ch;
      p[i] = (p[i] * keep).round();
      p[i + 1] = (p[i + 1] * keep).round();
      p[i + 2] = (p[i + 2] * keep).round();
    }
  }
}

void _mask(Uint8List p, int ch, int w, int x0, int y0, int x1, int y1,
    double intensity) {
  const fill = [0x14, 0x1B, 0x19];
  const line = [0xB8, 0xC7, 0xC1];
  final a = 0.95 + 0.05 * intensity;
  final rw = x1 - x0, rh = y1 - y0;
  for (var y = y0; y < y1; y++) {
    for (var x = x0; x < x1; x++) {
      final i = (y * w + x) * ch;
      for (var c = 0; c < 3; c++) {
        p[i + c] = (p[i + c] * (1 - a) + fill[c] * a).round();
      }
    }
  }
  void paint(int x, int y) {
    if (x < x0 || x >= x1 || y < y0 || y >= y1) return;
    final i = (y * w + x) * ch;
    p[i] = line[0];
    p[i + 1] = line[1];
    p[i + 2] = line[2];
  }

  final cx = x0 + rw / 2, cy = y0 + rh / 2;
  final ax = rw * 0.35, by = rh * 0.40;
  final stroke = math.max(2.0, rw * 0.015);
  final minAxis = math.min(ax, by);
  for (var y = y0; y < y1; y++) {
    for (var x = x0; x < x1; x++) {
      final ex = (x - cx) / ax, ey = (y - cy) / by;
      final d = math.sqrt(ex * ex + ey * ey);
      if ((d - 1).abs() * minAxis < stroke / 2) paint(x, y);
    }
  }
  final eyeY = cy - by + by * 2 * 0.38;
  final eyeW = ax * 2 * 0.22, eyeH = math.max(3.0, by * 2 * 0.07);
  for (final dx in [-0.2, 0.2]) {
    final ecx = cx + ax * 2 * dx;
    for (var y = (eyeY - eyeH / 2).round(); y <= (eyeY + eyeH / 2).round(); y++) {
      for (var x = (ecx - eyeW / 2).round(); x <= (ecx + eyeW / 2).round(); x++) {
        paint(x, y);
      }
    }
  }
}
