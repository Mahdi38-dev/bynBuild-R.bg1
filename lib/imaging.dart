import 'dart:typed_data';

typedef Fill = ({Uint8List px, Uint8List hole, int w, int h});

/// Fills the marked area from its border inwards, then smooths it.
Uint8List inpaint(Fill a) {
  final w = a.w, h = a.h, hole = a.hole, out = Uint8List.fromList(a.px);
  List<int> around(int i) {
    final x = i % w, y = i ~/ w;
    return [
      for (var dy = -1; dy <= 1; dy++)
        for (var dx = -1; dx <= 1; dx++)
          if ((dx != 0 || dy != 0) && x + dx >= 0 && x + dx < w && y + dy >= 0 && y + dy < h) i + dy * w + dx
    ];
  }

  final all = [for (var i = 0; i < hole.length; i++) if (hole[i] == 1) i];
  var front = [for (final i in all) if (around(i).any((n) => hole[n] == 0)) i];
  for (final i in front) {
    hole[i] = 2;
  }
  while (front.isNotEmpty) {
    for (final i in front) {
      final known = around(i).where((n) => hole[n] == 0).toList();
      for (var c = 0; c < 3; c++) {
        var sum = 0;
        for (final n in known) {
          sum += out[n * 4 + c];
        }
        if (known.isNotEmpty) out[i * 4 + c] = sum ~/ known.length;
      }
    }
    final next = <int>[];
    for (final i in front) {
      hole[i] = 0;
    }
    for (final i in front) {
      for (final n in around(i)) {
        if (hole[n] == 1) {
          hole[n] = 2;
          next.add(n);
        }
      }
    }
    front = next;
  }
  for (var pass = 0; pass < 30; pass++) {
    for (final i in all) {
      final x = i % w, y = i ~/ w;
      if (x == 0 || y == 0 || x == w - 1 || y == h - 1) continue;
      for (var c = 0; c < 3; c++) {
        final j = i * 4 + c;
        out[j] = (out[j - 4] + out[j + 4] + out[j - w * 4] + out[j + w * 4]) ~/ 4;
      }
    }
  }
  return out;
}

/// Auto levels, light denoise on flat areas and sharpening on edges.
Uint8List enhance(Fill a) {
  final p = a.px, w = a.w, h = a.h;
  final hist = List.filled(256, 0);
  for (var i = 0; i < p.length; i += 4) {
    hist[(p[i] * 3 + p[i + 1] * 6 + p[i + 2]) ~/ 10]++;
  }
  int edge(Iterable<int> order) {
    var n = 0;
    for (final v in order) {
      n += hist[v];
      if (n > w * h * .005) return v;
    }
    return 0;
  }

  final lo = edge(Iterable.generate(256)), hi = edge(Iterable.generate(256, (i) => 255 - i));
  final k = hi - lo > 40 ? 255 / (hi - lo) : 1.0, base = hi - lo > 40 ? lo : 0;
  final out = Uint8List.fromList(p);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      for (var c = 0; c < 3; c++) {
        final j = (y * w + x) * 4 + c;
        var v = p[j].toDouble();
        if (x > 0 && y > 0 && x < w - 1 && y < h - 1) {
          final blur = (p[j - 4] + p[j + 4] + p[j - w * 4] + p[j + w * 4]) / 4;
          v = (v - blur).abs() < 8 ? (v + blur) / 2 : v + (v - blur) * .5;
        }
        out[j] = ((v - base) * k).round().clamp(0, 255);
      }
    }
  }
  return out;
}
