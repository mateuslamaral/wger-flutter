// Scratch (spike/screens): render harness for the Freya design review. Never merge.
import 'dart:io';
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
const allVariants = freyaV1 == '' ? [light1, dark1, light2] : [dark1, light1, dark2];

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
    img.dispose();
    return data!.buffer.asUint8List();
  });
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
