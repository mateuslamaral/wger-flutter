// Scratch (spike/screens): render harness for the Freya design review. Never merge.
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:network_image_mock/network_image_mock.dart';
import 'package:wger/lamaral/theme/freya_theme.dart';
import 'package:wger/theme/theme.dart';

import 'shot_globals.dart';

/// Freya mockups (health runbooks/freya-visual-redesign-PLAN.md): `--dart-define=FREYA_V1=vA` renders with Freya's
/// direction A "neon runic" theme into screens/vA/<name>__<variant>.png (dark-1x, light-1x, dark-2x). The V1/V1.1
/// accent modes (A/B/C) are gone with the accent switch.
const freyaV1 = String.fromEnvironment('FREYA_V1');
const _baseDir = '/private/tmp/claude-501/s/854358103073/scratchpad/screens';
const outDir = freyaV1 == '' ? _baseDir : '$_baseDir/$freyaV1';
const ptBR = Locale('pt', 'BR');
const shotKey = Key('shot-boundary');

class Variant {
  const Variant(this.name, this.dark, this.scale);
  final String name;
  final bool dark;
  final double scale;
}

const light1 = Variant('light-1x', false, 1.0);
const dark1 = Variant('dark-1x', true, 1.0);
const light2 = Variant('light-2x', false, 2.0);
const dark2 = Variant('dark-2x', true, 2.0);
const light3 = Variant('light-3x', false, 3.0);
const dark3 = Variant('dark-3x', true, 3.0);

/// `--dart-define=A11Y=true`: the accessibility audit (health runbooks). Every variant up to 3x text in both modes, and
/// per shot a JSON-lines report of text contrast (sampled from the render) plus Flutter's tap-target/label guidelines.
const a11y = bool.fromEnvironment('A11Y');
const allVariants = freyaV1 == ''
    ? [light1, dark1, light2]
    : a11y
    ? [dark1, light1, dark2, light2, dark3, light3]
    : [dark1, light1, dark2];

bool _fontsLoaded = false;

Future<void> _loadFont(String family, List<String> paths) async {
  final loader = FontLoader(family);
  for (final p in paths) {
    final bytes = File(p).readAsBytesSync();
    loader.addFont(Future.value(ByteData.view(bytes.buffer)));
  }
  await loader.load();
}

Future<void> loadFonts() async {
  if (_fontsLoaded) return;
  final home = Platform.environment['HOME']!;
  final mf = '$home/sdk/flutter-3.47.9/bin/cache/artifacts/material_fonts';
  final roboto = [
    for (final w in ['Thin', 'Light', 'Regular', 'Medium', 'Bold', 'Black', 'Italic', 'BoldItalic'])
      '$mf/Roboto-$w.ttf',
  ];
  await _loadFont('Roboto', roboto);
  // iOS typography (TargetPlatform.iOS) asks for these families; map them to SF Pro from macOS.
  const sf = '/System/Library/Fonts/SFNS.ttf';
  for (final f in ['CupertinoSystemDisplay', 'CupertinoSystemText', '.SF Pro Text', '.SF Pro Display', '.SF UI Text', '.SF UI Display']) {
    await _loadFont(f, [sf]);
  }
  await _loadFont(freyaRoundedFamily, ['/System/Library/Fonts/SFNSRounded.ttf']);
  await _loadFont('RobotoCondensed', ['assets/fonts/RobotoCondensed-VariableFont_wght.ttf']);
  await _loadFont('MaterialIcons', ['$mf/MaterialIcons-Regular.otf']);
  final pub = '$home/.pub-cache/hosted/pub.dev';
  await _loadFont('packages/cupertino_icons/CupertinoIcons', ['$pub/cupertino_icons-2.0.0/assets/CupertinoIcons.ttf']);
  final fa = '$pub/font_awesome_flutter-11.0.0/lib/fonts';
  await _loadFont('packages/font_awesome_flutter/FontAwesomeBrands', ['$fa/Font-Awesome-7-Brands-Regular-400.otf']);
  await _loadFont('packages/font_awesome_flutter/FontAwesomeRegular', ['$fa/Font-Awesome-7-Free-Regular-400.otf']);
  await _loadFont('packages/font_awesome_flutter/FontAwesomeSolid', ['$fa/Font-Awesome-7-Free-Solid-900.otf']);
  _fontsLoaded = true;
}

void applyVariant(WidgetTester tester, Variant v) {
  tester.view.physicalSize = const Size(430 * 3, 932 * 3);
  tester.view.devicePixelRatio = 3.0;
  tester.platformDispatcher.textScaleFactorTestValue = v.scale;
  tester.platformDispatcher.platformBrightnessTestValue = v.dark ? Brightness.dark : Brightness.light;
  if (freyaV1 == '') {
    shotTheme = wgerLightTheme;
    shotDarkTheme = wgerDarkTheme;
  } else {
    shotTheme = freyaTheme(Brightness.light);
    shotDarkTheme = freyaTheme(Brightness.dark);
  }
  shotThemeMode = v.dark ? ThemeMode.dark : ThemeMode.light;
  addTearDown(() {
    tester.view.reset();
    tester.platformDispatcher.clearTextScaleFactorTestValue();
    tester.platformDispatcher.clearPlatformBrightnessTestValue();
  });
}

Future<void> capture(WidgetTester tester, String file) async {
  // Asset images decode off the fake clock: let them finish, or the first shot misses them.
  for (final el in find.byType(Image).evaluate()) {
    final w = el.widget as Image;
    await tester.runAsync(() => precacheImage(w.image, el));
  }
  await tester.pump(const Duration(milliseconds: 50));
  final RenderRepaintBoundary boundary;
  final byKey = find.byKey(shotKey);
  if (byKey.evaluate().isNotEmpty) {
    boundary = tester.renderObject<RenderRepaintBoundary>(byKey);
  } else {
    boundary = tester.binding.rootElement!.renderObject!.debugLayer == null
        ? throw StateError('no boundary')
        : tester.renderObject<RenderRepaintBoundary>(find.byType(RepaintBoundary).first);
  }
  final bytes = await tester.runAsync(() async {
    final ui.Image img = await boundary.toImage(pixelRatio: 3.0);
    final data = await img.toByteData(format: ui.ImageByteFormat.png);
    if (a11y) {
      final raw = await img.toByteData(format: ui.ImageByteFormat.rawRgba);
      _auditContrast(boundary, raw!, img.width, img.height, file);
    }
    img.dispose();
    return data!.buffer.asUint8List();
  });
  if (a11y) await _auditGuidelines(tester, file);
  Directory(outDir).createSync(recursive: true);
  final name = file;
  File('$outDir/$name.png').writeAsBytesSync(bytes!);
}

/// Wraps [child] in the capture boundary.
Widget boundary(Widget child) => RepaintBoundary(key: shotKey, child: child);

/// Registers one testWidgets per variant. [run] pumps the screen (already wrapped in [boundary]) and returns when
/// it is ready to shoot.
void shot(
  String name,
  Future<void> Function(WidgetTester tester, Variant v) run, {
  bool autoCapture = true,
  List<Variant> variants = allVariants,
  bool mockImages = true,
}) {
  for (final v in variants) {
    testWidgets('$name ${v.name}', (tester) async {
      await tester.runAsync(loadFonts);
      final semantics = a11y ? tester.ensureSemantics() : null;
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      // flutter_test flattens BoxShadows (no blur); the glow is part of the design under review.
      debugDisableShadows = false;
      currentVariant = v;
      applyVariant(tester, v);
      final origOnError = FlutterError.onError;
      final errors = <String>[];
      FlutterError.onError = (d) {
        final msg = d.exceptionAsString().split('\n').first;
        if (!errors.contains(msg)) errors.add(msg);
      };
      try {
        if (mockImages) {
          await mockNetworkImagesFor(() => run(tester, v));
        } else {
          await run(tester, v);
        }
        if (autoCapture) await capture(tester, '${name}__${v.name}');
      } finally {
        FlutterError.onError = origOnError;
        final f = File('$outDir/_errors.log');
        if (errors.isNotEmpty) {
          f.writeAsStringSync('${name}__${v.name}: ${errors.join(' | ')}\n', mode: FileMode.append);
        }
        semantics?.dispose();
        debugDefaultTargetPlatformOverride = null;
        debugDisableShadows = true;
      }
    });
  }
}

/// pumpAndSettle that tolerates endless animations (spinners): falls back to fixed frames.
Future<void> settle(WidgetTester tester) async {
  try {
    await tester.pumpAndSettle(const Duration(milliseconds: 100), EnginePhase.sendSemanticsUpdate,
        const Duration(seconds: 3));
  } on FlutterError {
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }
}

Variant currentVariant = light1;

/// Captures the current frame as [screen]__<variant>; for multi-screen flows (autoCapture: false).
Future<void> snap(WidgetTester tester, String screen) => capture(tester, '${screen}__${currentVariant.name}');


// ---- accessibility audit -------------------------------------------------------------------------------------------

double _lin(double c) => c <= 0.03928 ? c / 12.92 : math.pow((c + 0.055) / 1.055, 2.4).toDouble();
double _lum(int r, int g, int b) => 0.2126 * _lin(r / 255) + 0.7152 * _lin(g / 255) + 0.0722 * _lin(b / 255);
double _ratio(double a, double b) => (math.max(a, b) + 0.05) / (math.min(a, b) + 0.05);

void _spans(InlineSpan span, TextStyle? inherited, List<(String, TextStyle)> out) {
  final style = inherited?.merge(span.style) ?? span.style ?? const TextStyle();
  if (span is TextSpan) {
    if ((span.text ?? '').trim().isNotEmpty) out.add((span.text!, style));
    for (final c in span.children ?? const <InlineSpan>[]) {
      _spans(c, style, out);
    }
  }
}

void _auditContrast(RenderRepaintBoundary root, ByteData raw, int w, int h, String file) {
  final rows = <String>[];
  void visit(RenderObject o) {
    if (o is RenderParagraph && o.hasSize) {
      final rect = MatrixUtils.transformRect(o.getTransformTo(root), Offset.zero & o.size);
      final px = Rect.fromLTRB(rect.left * 3, rect.top * 3, rect.right * 3, rect.bottom * 3)
          .intersect(Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()));
      final spans = <(String, TextStyle)>[];
      _spans(o.text, null, spans);
      if (px.width > 3 && px.height > 3 && spans.isNotEmpty) {
        // Background: the most frequent colour in the box (text pixels are the minority).
        final counts = <int, int>{};
        for (var y = px.top.toInt(); y < px.bottom.toInt(); y += 2) {
          for (var x = px.left.toInt(); x < px.right.toInt(); x += 2) {
            final i = (y * w + x) * 4;
            final k = (raw.getUint8(i) >> 2) << 16 | (raw.getUint8(i + 1) >> 2) << 8 | raw.getUint8(i + 2) >> 2;
            counts[k] = (counts[k] ?? 0) + 1;
          }
        }
        final bgKey = counts.entries.reduce((a, b) => a.value >= b.value ? a : b).key;
        final br = ((bgKey >> 16) & 63) * 4 + 2, bg = ((bgKey >> 8) & 63) * 4 + 2, bb = (bgKey & 63) * 4 + 2;
        final scale = o.textScaler.scale(14) / 14;
        for (final (text, st) in spans) {
          final c = st.color;
          if (c == null || c.a == 0) continue;
          final a = c.a;
          final r = (c.r * 255 * a + br * (1 - a)).round(), g = (c.g * 255 * a + bg * (1 - a)).round(),
              b = (c.b * 255 * a + bb * (1 - a)).round();
          final ratio = _ratio(_lum(r, g, b), _lum(br, bg, bb));
          final size = (st.fontSize ?? 14) * scale;
          final bold = (st.fontWeight?.value ?? 400) >= 600;
          // WCAG large text: 18 pt (24 px) or 14 pt (18.66 px) bold; Flutter logical px ~ CSS px.
          final large = size >= 24 || (bold && size >= 18.66);
          rows.add(jsonEncode({
            'shot': file, 'text': text.length > 40 ? '${text.substring(0, 40)}…' : text,
            'fg': '#${r.toRadixString(16).padLeft(2, '0')}${g.toRadixString(16).padLeft(2, '0')}${b.toRadixString(16).padLeft(2, '0')}',
            'bg': '#${br.toRadixString(16).padLeft(2, '0')}${bg.toRadixString(16).padLeft(2, '0')}${bb.toRadixString(16).padLeft(2, '0')}',
            'size': double.parse(size.toStringAsFixed(1)), 'bold': bold, 'large': large,
            'ratio': double.parse(ratio.toStringAsFixed(2)),
            'aaa': ratio >= (large ? 4.5 : 7.0), 'aa': ratio >= (large ? 3.0 : 4.5),
          }));
        }
      }
    }
    o.visitChildren(visit);
  }
  visit(root);
  final d = Directory('$outDir/a11y')..createSync(recursive: true);
  File('${d.path}/contrast.jsonl').writeAsStringSync('${rows.join('\n')}\n', mode: FileMode.append);
}

Future<void> _auditGuidelines(WidgetTester tester, String file) async {
  final d = Directory('$outDir/a11y')..createSync(recursive: true);
  for (final (name, g) in [
    ('tap44', iOSTapTargetGuideline),
    ('label', labeledTapTargetGuideline),
  ]) {
    final e = await g.evaluate(tester);
    File('${d.path}/guidelines.jsonl').writeAsStringSync(
      '${jsonEncode({'shot': file, 'guideline': name, 'passed': e.passed, 'reason': e.reason})}\n',
      mode: FileMode.append,
    );
  }
}
