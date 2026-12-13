import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:gal/gal.dart';
import 'package:google_mlkit_commons/google_mlkit_commons.dart';
import 'package:google_mlkit_subject_segmentation/google_mlkit_subject_segmentation.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import 'imaging.dart';

final lang = ValueNotifier('ar');
String t(String ar, String en) => lang.value == 'ar' ? ar : en;

void main() => runApp(ValueListenableBuilder(
    valueListenable: lang,
    builder: (_, l, __) => MaterialApp(
          title: 'R.bg',
          debugShowCheckedModeBanner: false,
          locale: Locale(l),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          theme: ThemeData(colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF00C2A8), brightness: Brightness.dark)),
          home: const Editor(),
        )));

const gradients = [
  [Color(0xFFF5F5F5), Color(0xFFBDBDBD)],
  [Color(0xFF434343), Color(0xFF000000)],
  [Color(0xFF89F7FE), Color(0xFF66A6FF)],
  [Color(0xFFFFD3A5), Color(0xFFFD6585)],
  [Color(0xFF87CEEB), Color(0xFF2E7D32)],
  [Color(0xFFF3E7E9), Color(0xFFE3A6B5)],
];

class Doc {
  Doc(this.px, this.mask, this.w, this.h);
  final Uint8List px, mask;
  final int w, h;
}

class Look {
  int mode = 0, grad = 0; // mode: none, color, gradient, image, original
  Color color = Colors.white;
  ui.Image? bg;
  double blur = 0, bright = 0, contrast = 1, sat = 1;
  bool shadow = false;

  Look copy() => Look()
    ..mode = mode
    ..grad = grad
    ..color = color
    ..bg = bg
    ..blur = blur
    ..bright = bright
    ..contrast = contrast
    ..sat = sat
    ..shadow = shadow;

  List<double> get matrix {
    const lum = [.213, .715, .072];
    final off = 128 * (1 - contrast) + bright;
    return [
      for (var r = 0; r < 3; r++) ...[
        for (var c = 0; c < 3; c++) contrast * (lum[c] * (1 - sat) + (r == c ? sat : 0)),
        0,
        off
      ],
      0, 0, 0, 1, 0
    ];
  }
}

void paintScene(Canvas c, Size s, ui.Image cut, ui.Image orig, Look k, {bool white = false}) {
  final r = Offset.zero & s;
  c.save();
  c.clipRect(r);
  c.saveLayer(r, Paint()..colorFilter = ColorFilter.matrix(k.matrix));
  if (white) c.drawRect(r, Paint()..color = Colors.white);
  if (k.mode != 0) {
    c.saveLayer(r, Paint()..imageFilter = ui.ImageFilter.blur(sigmaX: k.blur, sigmaY: k.blur, tileMode: TileMode.clamp));
    if (k.mode == 1) c.drawRect(r, Paint()..color = k.color);
    if (k.mode == 2) {
      c.drawRect(r, Paint()..shader = ui.Gradient.linear(r.topCenter, r.bottomCenter, gradients[k.grad]));
    }
    if (k.mode >= 3) paintImage(canvas: c, rect: r, image: k.mode == 3 ? k.bg! : orig, fit: BoxFit.cover);
    c.restore();
  }
  if (k.shadow) {
    c.drawImage(
        cut,
        Offset(s.width * .015, s.height * .02),
        Paint()
          ..colorFilter = const ColorFilter.mode(Colors.black54, BlendMode.srcIn)
          ..imageFilter = ui.ImageFilter.blur(sigmaX: s.width * .015, sigmaY: s.width * .015));
  }
  c.drawImage(cut, Offset.zero, Paint());
  c.restore();
  c.restore();
}

class Preview extends CustomPainter {
  Preview(this.cut, this.orig, this.look, this.compare, this.strokes, this.radius, this.color);
  final ui.Image cut, orig;
  final Look look;
  final bool compare;
  final List<List<Offset>> strokes;
  final double radius;
  final Color color;

  @override
  void paint(Canvas c, Size s) {
    if (compare) {
      paintImage(canvas: c, rect: Offset.zero & s, image: orig, fit: BoxFit.contain);
      return;
    }
    final q = max(s.width, s.height) / 30;
    for (var y = 0; y * q < s.height; y++) {
      for (var x = 0; x * q < s.width; x++) {
        c.drawRect(Rect.fromLTWH(x * q, y * q, q, q).intersect(Offset.zero & s),
            Paint()..color = (x + y).isEven ? Colors.grey.shade600 : Colors.grey.shade800);
      }
    }
    paintScene(c, s, cut, orig, look);
    final pen = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..strokeWidth = radius * 2;
    for (final l in strokes) {
      final path = Path()..moveTo(l.first.dx, l.first.dy);
      for (final p in l) {
        path.lineTo(p.dx, p.dy);
      }
      c.drawPath(path, pen);
    }
  }

  @override
  bool shouldRepaint(Preview old) => true;
}

Future<ui.Image> makeImage(Doc d) {
  final o = Uint8List(d.px.length);
  for (var i = 0; i < d.mask.length; i++) {
    final a = d.mask[i], j = i * 4;
    for (var c = 0; c < 3; c++) {
      o[j + c] = d.px[j + c] * a ~/ 255;
    }
    o[j + 3] = a;
  }
  final done = Completer<ui.Image>();
  ui.decodeImageFromPixels(o, d.w, d.h, ui.PixelFormat.rgba8888, done.complete);
  return done.future;
}

Future<ui.Image> decode(String path) async {
  final codec = await ui.instantiateImageCodec(await File(path).readAsBytes());
  return (await codec.getNextFrame()).image;
}

Future<Uint8List> bytesOf(ui.Image i, ui.ImageByteFormat f) async => (await i.toByteData(format: f))!.buffer.asUint8List();

class Editor extends StatefulWidget {
  const Editor({super.key});
  @override
  State<Editor> createState() => _EditorState();
}

class _EditorState extends State<Editor> {
  Doc? doc;
  ui.Image? cut, orig;
  var look = Look();
  final undo = <(Doc, Look)>[], redo = <(Doc, Look)>[];
  final strokes = <List<Offset>>[];
  bool busy = false, compare = false;
  int tab = 0, brushMode = 0;
  double brush = 25;

  double get radius => brush * max(doc!.w, doc!.h) / 1000;

  void toast(String m) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));

  Future<void> run(Future<void> Function() job, [String? error]) async {
    setState(() => busy = true);
    try {
      await job();
    } catch (e) {
      if (mounted) toast('${error ?? t('حدث خطأ', 'Something went wrong')}\n${'$e'.split('\n').first}');
    }
    if (mounted) setState(() => busy = false);
  }

  void snapshot() {
    undo.add((doc!, look.copy()));
    if (undo.length > 8) undo.removeAt(0);
    redo.clear();
  }

  Future<void> commit(Doc d) async {
    final i = await makeImage(d);
    snapshot();
    setState(() {
      doc = d;
      cut = i;
      strokes.clear();
    });
  }

  Future<void> step(List<(Doc, Look)> from, List<(Doc, Look)> to) => run(() async {
        final s = from.removeLast();
        to.add((doc!, look.copy()));
        cut = await makeImage(s.$1);
        doc = s.$1;
        look = s.$2;
        strokes.clear();
      });

  Future<void> pick(ImageSource src) => run(() async {
        final f = await ImagePicker().pickImage(source: src, maxWidth: 1600, maxHeight: 1600);
        if (f == null) return;
        final i = await decode(f.path);
        final px = Uint8List.fromList(await bytesOf(i, ui.ImageByteFormat.rawStraightRgba));
        final mask = Uint8List(i.width * i.height);
        for (var k = 0; k < mask.length; k++) {
          mask[k] = px[k * 4 + 3];
          px[k * 4 + 3] = 255;
        }
        final d = Doc(px, mask, i.width, i.height);
        cut = await makeImage(d);
        doc = d;
        orig = i;
        look = Look();
        undo.clear();
        redo.clear();
        strokes.clear();
      });

  Future<File> temp(String name, List<int> b) async => File('${(await getTemporaryDirectory()).path}/$name').writeAsBytes(b);

  Future<void> removeBg() => run(() async {
        final d = doc!;
        final full = await makeImage(Doc(d.px, Uint8List(d.mask.length)..fillRange(0, d.mask.length, 255), d.w, d.h));
        final file = await temp('seg.png', await bytesOf(full, ui.ImageByteFormat.png));
        final seg = SubjectSegmenter(
            options: SubjectSegmenterOptions(
                enableForegroundBitmap: false,
                enableForegroundConfidenceMask: true,
                enableMultipleSubjects: SubjectResultOptions(enableConfidenceMask: false, enableSubjectBitmap: false)));
        try {
          final res = await seg.processImage(InputImage.fromFilePath(file.path));
          final conf = res.foregroundConfidenceMask;
          if (conf == null || conf.length != d.mask.length || !conf.any((v) => v > .5)) {
            toast(t('لم يتم العثور على عنصر واضح في الصورة', 'No clear subject found'));
            return;
          }
          final m = Uint8List(conf.length);
          for (var i = 0; i < m.length; i++) {
            m[i] = (((conf[i] - .15) / .7).clamp(0.0, 1.0) * 255).round();
          }
          await commit(Doc(d.px, m, d.w, d.h));
        } finally {
          await seg.close();
        }
      }, t('تعذرت الإزالة. في أول استخدام يُنزَّل النموذج: اتصل بالإنترنت وحاول بعد دقيقة (يتطلب خدمات Google Play).',
          'Removal failed. The model downloads on first use: go online and retry in a minute (needs Google Play services).'));

  void stamp(Uint8List m, int v) {
    final d = doc!, r = radius;
    for (final line in strokes) {
      for (var k = 0; k < line.length; k++) {
        final a = line[max(0, k - 1)], b = line[k];
        final n = max(1, ((b - a).distance / (r / 3)).ceil());
        for (var i = 0; i <= n; i++) {
          final p = Offset.lerp(a, b, i / n)!;
          for (var y = max(0, (p.dy - r).floor()); y < min(d.h, (p.dy + r).ceil()); y++) {
            for (var x = max(0, (p.dx - r).floor()); x < min(d.w, (p.dx + r).ceil()); x++) {
              if ((x - p.dx) * (x - p.dx) + (y - p.dy) * (y - p.dy) <= r * r) m[y * d.w + x] = v;
            }
          }
        }
      }
    }
  }

  Future<void> applyBrush() => run(() async {
        final d = doc!;
        if (brushMode == 0) {
          final hole = Uint8List(d.mask.length);
          stamp(hole, 1);
          await commit(Doc(await compute(inpaint, (px: d.px, hole: hole, w: d.w, h: d.h)), d.mask, d.w, d.h));
        } else {
          final m = Uint8List.fromList(d.mask);
          stamp(m, brushMode == 1 ? 0 : 255);
          await commit(Doc(d.px, m, d.w, d.h));
        }
      });

  Future<void> remap(int nw, int nh, int Function(int x, int y) src) => run(() async {
        final d = doc!;
        final px = Uint8List(nw * nh * 4), m = Uint8List(nw * nh);
        for (var y = 0; y < nh; y++) {
          for (var x = 0; x < nw; x++) {
            final i = y * nw + x, j = src(x, y);
            m[i] = d.mask[j];
            px.setRange(i * 4, i * 4 + 4, d.px, j * 4);
          }
        }
        await commit(Doc(px, m, nw, nh));
      });

  void crop(double ratio) {
    final w = doc!.w, h = doc!.h;
    final nw = min(w, (h * ratio).round()), nh = min(h, (w / ratio).round());
    remap(nw, nh, (x, y) => (y + (h - nh) ~/ 2) * w + x + (w - nw) ~/ 2);
  }

  Future<void> export(String kind) => run(() async {
        final d = doc!, jpg = kind == 'jpg';
        final rec = ui.PictureRecorder();
        paintScene(Canvas(rec), Size(d.w.toDouble(), d.h.toDouble()), cut!, orig!, look, white: jpg);
        final out = await rec.endRecording().toImage(d.w, d.h);
        final List<int> data = jpg
            ? img.encodeJpg(
                img.Image.fromBytes(width: d.w, height: d.h, numChannels: 4, bytes: (await bytesOf(out, ui.ImageByteFormat.rawRgba)).buffer),
                quality: 95)
            : await bytesOf(out, ui.ImageByteFormat.png);
        final file = await temp('rbg_${DateTime.now().millisecondsSinceEpoch}.${jpg ? 'jpg' : 'png'}', data);
        if (kind == 'share') {
          await Share.shareXFiles([XFile(file.path)]);
        } else {
          if (!await Gal.requestAccess(toAlbum: true)) throw t('لم يُمنح إذن الحفظ', 'Permission denied');
          await Gal.putImage(file.path, album: 'R.bg');
          toast(t('تم الحفظ في المعرض', 'Saved to gallery'));
        }
      });

  Widget chips(List<(String, VoidCallback, bool)> items) => Wrap(
      spacing: 8,
      children: [for (final i in items) ChoiceChip(label: Text(i.$1), selected: i.$3, onSelected: (_) => i.$2())]);

  Widget slider(String label, double v, double lo, double hi, ValueChanged<double> set, {bool history = true}) => Row(children: [
        SizedBox(width: 80, child: Text(label)),
        Expanded(
            child: Slider(
                value: v,
                min: lo,
                max: hi,
                onChangeStart: history ? (_) => snapshot() : null,
                onChanged: (x) => setState(() => set(x)))),
      ]);

  Widget dot(List<Color> c, VoidCallback onTap) => GestureDetector(
      onTap: onTap,
      child: Container(
          width: 38,
          height: 38,
          decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: LinearGradient(colors: c, begin: Alignment.topCenter, end: Alignment.bottomCenter),
              border: Border.all(color: Colors.white38))));

  void style(VoidCallback f) {
    snapshot();
    setState(f);
  }

  List<Widget> panel() {
    final d = doc!;
    return switch (tab) {
      0 => [
          FilledButton.icon(onPressed: removeBg, icon: const Icon(Icons.auto_fix_high), label: Text(t('إزالة الخلفية', 'Remove background'))),
          chips([
            (t('شفافة', 'Transparent'), () => style(() => look.mode = 0), look.mode == 0),
            (t('الأصلية (للتمويه)', 'Original (blur)'), () => style(() {
                  look.mode = 4;
                  look.blur = 12;
                }), look.mode == 4),
            (t('صورة من المعرض', 'My image'), () => run(() async {
                  final f = await ImagePicker().pickImage(source: ImageSource.gallery, maxWidth: 1600, maxHeight: 1600);
                  if (f == null) return;
                  final i = await decode(f.path);
                  style(() {
                    look.bg = i;
                    look.mode = 3;
                  });
                }), look.mode == 3),
            (t('ظل', 'Shadow'), () => style(() => look.shadow = !look.shadow), look.shadow),
          ]),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final c in [Colors.white, Colors.black, Colors.red, Colors.orange, Colors.yellow, Colors.green, Colors.blue, Colors.purple])
              dot([c, c], () => style(() {
                    look.mode = 1;
                    look.color = c;
                  })),
          ]),
          Text(t('خلفيات استوديو ومتدرجة', 'Studio & gradients')),
          Wrap(spacing: 8, children: [
            for (var g = 0; g < gradients.length; g++)
              dot(gradients[g], () => style(() {
                    look.mode = 2;
                    look.grad = g;
                  })),
          ]),
          slider(t('تمويه', 'Blur'), look.blur, 0, 30, (v) => look.blur = v),
        ],
      1 => [
          chips([
            (t('حذف عنصر', 'Remove object'), () => setState(() => brushMode = 0), brushMode == 0),
            (t('مسح', 'Erase'), () => setState(() {
                  brushMode = 1;
                  strokes.clear();
                }), brushMode == 1),
            (t('استعادة', 'Restore'), () => setState(() {
                  brushMode = 2;
                  strokes.clear();
                }), brushMode == 2),
          ]),
          slider(t('الفرشاة', 'Brush'), brush, 5, 80, (v) => brush = v, history: false),
          if (brushMode == 0)
            FilledButton(onPressed: strokes.isEmpty ? null : applyBrush, child: Text(t('احذف المحدد', 'Remove selection'))),
        ],
      2 => [
          FilledButton.icon(
              onPressed: () => run(() async => commit(Doc(await compute(enhance, (px: d.px, hole: d.mask, w: d.w, h: d.h)), d.mask, d.w, d.h))),
              icon: const Icon(Icons.auto_awesome),
              label: Text(t('تحسين تلقائي', 'Auto enhance'))),
          slider(t('السطوع', 'Brightness'), look.bright, -80, 80, (v) => look.bright = v),
          slider(t('التباين', 'Contrast'), look.contrast, .5, 1.6, (v) => look.contrast = v),
          slider(t('التشبع', 'Saturation'), look.sat, 0, 2, (v) => look.sat = v),
        ],
      _ => [
          chips([
            (t('تدوير', 'Rotate'), () => remap(d.h, d.w, (x, y) => (d.h - 1 - x) * d.w + y), false),
            (t('قلب', 'Flip'), () => remap(d.w, d.h, (x, y) => y * d.w + d.w - 1 - x), false),
            ('1:1', () => crop(1), false),
            ('4:5', () => crop(4 / 5), false),
            ('16:9', () => crop(16 / 9), false),
            ('9:16', () => crop(9 / 16), false),
          ]),
        ],
    };
  }

  Widget canvas() {
    final d = doc!;
    final painting = tab == 1 && !busy;
    return Padding(
        padding: const EdgeInsets.all(12),
        child: Center(
            child: FittedBox(
                child: GestureDetector(
                    onPanStart: painting ? (e) => setState(() => strokes.add([e.localPosition])) : null,
                    onPanUpdate: painting ? (e) => setState(() => strokes.last.add(e.localPosition)) : null,
                    onPanEnd: painting && brushMode != 0 ? (_) => applyBrush() : null,
                    child: CustomPaint(
                        size: Size(d.w.toDouble(), d.h.toDouble()),
                        painter: Preview(cut!, orig!, look, compare, strokes, radius,
                            brushMode == 2 ? const Color(0x8800FF00) : const Color(0x88FF0000)))))));
  }

  @override
  Widget build(BuildContext context) {
    Localizations.localeOf(context); // rebuild when the language changes
    final ready = doc != null && !busy;
    final wide = MediaQuery.sizeOf(context).width > MediaQuery.sizeOf(context).height;
    return Scaffold(
      appBar: AppBar(title: const Text('R.bg'), actions: [
        TextButton(onPressed: () => lang.value = t('en', 'ar'), child: Text(t('EN', 'ع'))),
        if (doc != null) ...[
          IconButton(icon: const Icon(Icons.undo), onPressed: ready && undo.isNotEmpty ? () => step(undo, redo) : null),
          IconButton(icon: const Icon(Icons.redo), onPressed: ready && redo.isNotEmpty ? () => step(redo, undo) : null),
          IconButton(icon: const Icon(Icons.add_photo_alternate), onPressed: ready ? () => pick(ImageSource.gallery) : null),
          PopupMenuButton<String>(
              icon: const Icon(Icons.save_alt),
              enabled: ready,
              onSelected: export,
              itemBuilder: (_) => [
                    PopupMenuItem(value: 'png', child: Text(t('حفظ PNG', 'Save PNG'))),
                    PopupMenuItem(value: 'jpg', child: Text(t('حفظ JPG', 'Save JPG'))),
                    PopupMenuItem(value: 'share', child: Text(t('مشاركة', 'Share'))),
                  ]),
        ],
      ]),
      body: SafeArea(
          child: Column(children: [
        if (busy) const LinearProgressIndicator(),
        Expanded(
            child: AbsorbPointer(
                absorbing: busy,
                child: doc == null
                    ? Center(
                        child: Column(mainAxisSize: MainAxisSize.min, children: [
                        Icon(Icons.auto_fix_high, size: 90, color: Theme.of(context).colorScheme.primary),
                        const SizedBox(height: 16),
                        Text(t('اختر صورة وابدأ الإبداع', 'Pick a photo to start'), style: Theme.of(context).textTheme.headlineSmall),
                        const SizedBox(height: 24),
                        FilledButton.icon(onPressed: () => pick(ImageSource.gallery), icon: const Icon(Icons.photo), label: Text(t('المعرض', 'Gallery'))),
                        TextButton.icon(onPressed: () => pick(ImageSource.camera), icon: const Icon(Icons.camera_alt), label: Text(t('الكاميرا', 'Camera'))),
                      ]))
                    : Flex(direction: wide ? Axis.horizontal : Axis.vertical, children: [
                        Expanded(
                            child: Stack(children: [
                          Positioned.fill(child: canvas()),
                          PositionedDirectional(
                              bottom: 8,
                              end: 8,
                              child: Listener(
                                  onPointerDown: (_) => setState(() => compare = true),
                                  onPointerUp: (_) => setState(() => compare = false),
                                  onPointerCancel: (_) => setState(() => compare = false),
                                  child: Chip(avatar: const Icon(Icons.compare), label: Text(t('اضغط للمقارنة', 'Hold to compare'))))),
                        ])),
                        SizedBox(
                            width: wide ? 320 : double.infinity,
                            height: wide ? double.infinity : 230,
                            child: ListView(padding: const EdgeInsets.all(12), children: panel())),
                      ]))),
      ])),
      bottomNavigationBar: doc == null
          ? null
          : NavigationBar(
              selectedIndex: tab,
              onDestinationSelected: (i) => setState(() {
                    tab = i;
                    strokes.clear();
                  }),
              destinations: [
                  NavigationDestination(icon: const Icon(Icons.wallpaper), label: t('الخلفية', 'Background')),
                  NavigationDestination(icon: const Icon(Icons.brush), label: t('الممحاة', 'Eraser')),
                  NavigationDestination(icon: const Icon(Icons.tune), label: t('تعديل', 'Adjust')),
                  NavigationDestination(icon: const Icon(Icons.crop_rotate), label: t('قص', 'Crop')),
                ]),
    );
  }
}
