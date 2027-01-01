/*
 * This file is part of wger Workout Manager <https://github.com/wger-project>.
 * Copyright (c) 2026 wger Team
 *
 * wger Workout Manager is free software: you can redistribute it and/or modify
 * it under the terms of the GNU Affero General Public License as published by
 * the Free Software Foundation, either version 3 of the License, or
 * (at your option) any later version.
 *
 * This program is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
 * GNU Affero General Public License for more details.
 *
 * You should have received a copy of the GNU Affero General Public License
 * along with this program.  If not, see <http://www.gnu.org/licenses/>.
 */
// Freya (lamaral fork) — see tool/lamaral and health runbooks/freya-direction-A-PLAN.md

import 'dart:async';

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mockito/mockito.dart';
import 'package:wger/core/consts.dart';
import 'package:wger/core/form_screen.dart';
import 'package:wger/core/widgets/datetime_input.dart';
import 'package:wger/core/widgets/wger_image.dart';
import 'package:wger/features/gallery/models/image.dart';
import 'package:wger/features/gallery/screens/gallery_screen.dart';
import 'package:wger/features/gallery/widgets/forms.dart';
import 'package:wger/lamaral/gym_ui/dashboard/freya_dash_parts.dart';
import 'package:wger/lamaral/gym_ui/more/freya_photos_page.dart';

import '../../../helpers/fake_connectivity.dart';
import '../../reminders/helpers.dart' show freshPrefs;
import 'more_fixture.dart';

class _Picker extends ImagePickerPlatform {
  @override
  Future<XFile?> getImageFromSource({
    required ImageSource source,
    ImagePickerOptions options = const ImagePickerOptions(),
  }) async => XFile('assets/images/freya-icon.png');
}

/// Without a path there is nothing to fetch: the tests show the sign in its place.
List<GalleryImage> _photos() => [for (final p in samplePhotos()) p..imagePath = null];

void main() {
  installFakeConnectivity();
  setUp(freshPrefs);

  Future<More> pump(
    WidgetTester tester, {
    List<GalleryImage>? photos,
    Stream<List<GalleryImage>>? from,
    bool online = true,
    double textScale = 1,
    double width = 393,
    double height = 852,
    Locale locale = ptBr,
  }) => pumpMore(
    tester,
    GalleryScreen.routeName,
    photos: photos ?? _photos(),
    photosFrom: from,
    online: online,
    textScale: textScale,
    width: width,
    height: height,
    locale: locale,
  );

  testMore('two beside each other, with their day and year below', (tester) async {
    await pump(tester);
    final first = tester.getRect(find.text('27 dez 2026'));
    final second = tester.getRect(find.text('6 dez 2026'));
    expect(second.top, first.top);
    expect(second.left, greaterThan(first.right));
    expect(tester.getRect(find.text('8 nov 2026')).top, greaterThan(first.bottom));
    expect(find.text('2 nov 2025'), findsOneWidget);
    expect(find.text('Fim do ciclo de força'), findsOneWidget);
  });

  testMore('VoiceOver hears one button for each, with its day in full', (tester) async {
    final semantics = tester.ensureSemantics();
    await pump(tester);
    expect(
      find.semantics.byLabel('Foto, 27 de dezembro de 2026, Fim do ciclo de força'),
      isSemantics(isButton: true, hasTapAction: true),
    );
    expect(find.semantics.byLabel('Foto, 6 de dezembro de 2026'), findsOne);
    semantics.dispose();
  });

  testMore('in English', (tester) async {
    await pump(tester, locale: const Locale('en'));
    expect(find.text('Dec 27, 2026'), findsOneWidget);
    expect(find.text('Photos'), findsOneWidget);
  });

  testMore('a tap opens the one tapped, a swipe the next', (tester) async {
    await pump(tester);
    await tester.tap(find.text('6 dez 2026'));
    await tester.pumpAndSettle();
    expect(find.byType(FreyaPhotoPage), findsOneWidget);
    expect(find.text('2 de 4'), findsOneWidget);
    await tester.fling(find.byType(PageView), const Offset(-300, 0), 1500);
    await tester.pumpAndSettle();
    expect(find.text('8 nov 2026'), findsOneWidget);
    expect(find.text('Começo da hipertrofia'), findsOneWidget);
    expect(find.text('3 de 4'), findsOneWidget);
  });

  testMore('editing opens the form of the one shown', (tester) async {
    final m = await pump(tester);
    await tester.tap(find.text('8 nov 2026'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Mais'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Editar foto'));
    await tester.pumpAndSettle();
    expect((m.pushed.last.arguments! as FormScreenArguments).title, 'Editar foto');
    expect(
      tester.widget<TextFormField>(find.byKey(const Key('field-description'))).controller!.text,
      'Começo da hipertrofia',
    );
  });

  testMore('deleting asks first, then goes back to the others', (tester) async {
    final m = await pump(tester);
    await tester.tap(find.text('6 dez 2026'));
    await tester.pumpAndSettle();
    Future<void> ask() async {
      await tester.tap(find.byTooltip('Mais'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Excluir foto'));
      await tester.pumpAndSettle();
    }

    await ask();
    expect(find.textContaining('Foto, 6 dez 2026'), findsOneWidget);
    await tester.tap(find.text('Cancelar'));
    await tester.pumpAndSettle();
    verifyNever(m.gallery.deleteLocalDrift(any));

    when(m.gallery.deleteLocalDrift(any)).thenAnswer((_) async {});
    await ask();
    await tester.tap(find.text('Excluir'));
    await tester.pumpAndSettle();
    verify(m.gallery.deleteLocalDrift(2)).called(1);
    expect(find.byType(FreyaPhotoPage), findsNothing);
    expect(find.byType(FreyaPhotosPage), findsOneWidget);
  });

  testMore('the last photo deleted elsewhere leaves no error on its page', (tester) async {
    final photos = StreamController<List<GalleryImage>>();
    addTearDown(photos.close);
    photos.add(_photos());
    await pump(tester, from: photos.stream);
    await tester.tap(find.text('2 nov 2025'));
    await tester.pumpAndSettle();
    photos.add(_photos().take(3).toList());
    await tester.pumpAndSettle();
    expect(find.text('3 de 3'), findsOneWidget);
    photos.add([]);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testMore('the page stays with its photo when the others move', (tester) async {
    final photos = StreamController<List<GalleryImage>>();
    addTearDown(photos.close);
    photos.add(_photos());
    await pump(tester, from: photos.stream);
    await tester.tap(find.text('6 dez 2026'));
    await tester.pumpAndSettle();
    // Two newer ones come from another device
    photos.add([
      GalleryImage(id: 21, date: DateTime(2026, 12, 29), description: 'Nova'),
      GalleryImage(id: 20, date: DateTime(2026, 12, 28)),
      ..._photos(),
    ]);
    await tester.pumpAndSettle();
    expect(find.text('6 dez 2026'), findsOneWidget);
    expect(find.text('4 de 6'), findsOneWidget);
    expect(tester.widget<PageView>(find.byType(PageView)).controller!.page, 3);
    // After a swipe it stays with that one
    await tester.fling(find.byType(PageView), const Offset(-300, 0), 1500);
    await tester.pumpAndSettle();
    photos.add(_photos());
    await tester.pumpAndSettle();
    expect(find.text('8 nov 2026'), findsOneWidget);
    expect(find.text('3 de 4'), findsOneWidget);
  });

  testMore('what was changed in the form and not saved does not show', (tester) async {
    await pump(tester);
    await tester.tap(find.text('8 nov 2026'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Mais'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Editar foto'));
    await tester.pumpAndSettle();
    tester.widget<DateInputWidget>(find.byType(DateInputWidget)).onChanged(DateTime(2026, 12, 1));
    tester.state<NavigatorState>(find.byType(Navigator).first).pop();
    await tester.pumpAndSettle();
    // Away and back: the page is drawn anew
    await tester.fling(find.byType(PageView), const Offset(-300, 0), 1500);
    await tester.pumpAndSettle();
    await tester.fling(find.byType(PageView), const Offset(300, 0), 1500);
    await tester.pumpAndSettle();
    expect(find.text('8 nov 2026'), findsOneWidget);
    tester.state<NavigatorState>(find.byType(Navigator).first).pop();
    await tester.pumpAndSettle();
    expect(find.text('8 nov 2026'), findsOneWidget);
  });

  testMore('another picture with its note and day shows at once, before the next sync', (
    tester,
  ) async {
    final picker = ImagePickerPlatform.instance;
    ImagePickerPlatform.instance = _Picker();
    addTearDown(() => ImagePickerPlatform.instance = picker);
    final m = await pump(tester);
    when(m.gallery.editImageServer(any, any)).thenAnswer((_) async => 'gallery/new.png');
    await tester.tap(find.text('8 nov 2026'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Mais'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Editar foto'));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.photo_camera));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Escolher na galeria'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Começo da hipertrofia'),
      'Nota nova',
    );
    tester.widget<DateInputWidget>(find.byType(DateInputWidget)).onChanged(DateTime(2026, 11, 9));
    await tester.pump();
    await tester.tap(find.byKey(const Key(SUBMIT_BUTTON_KEY_NAME)));
    // The new picture never arrives here, and its wheel never stops
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(find.byType(FreyaPhotoPage), findsOneWidget);
    expect(tester.widget<WgerImage>(find.byType(WgerImage)).mediaPath, 'gallery/new.png');
    expect(find.text('Nota nova'), findsOneWidget);
    expect(find.text('9 nov 2026'), findsOneWidget);
  });

  testMore('the plus opens the form of a new one', (tester) async {
    await pump(tester);
    expect(find.text('Sem internet'), findsNothing);
    await tester.tap(find.byTooltip('Nova foto'));
    await tester.pumpAndSettle();
    expect(find.byType(ImageForm), findsOneWidget);
    expect(find.text('Nova foto'), findsOneWidget);
  });

  testMore('offline no photo can be added', (tester) async {
    await pump(tester, online: false);
    expect(find.text('Sem internet'), findsOneWidget);
    expect(
      tester
          .widget<IconButton>(
            find.ancestor(of: find.byTooltip('Nova foto'), matching: find.byType(IconButton)).first,
          )
          .onPressed,
      isNull,
    );
  });

  testMore('without photos it says so and offers the first', (tester) async {
    await pump(tester, photos: []);
    expect(find.text('Nenhuma foto'), findsOneWidget);
    expect(find.text('Foto'), findsOneWidget);
  });

  testMore('while they load it is not "no photos"', (tester) async {
    final never = StreamController<List<GalleryImage>>();
    addTearDown(never.close);
    await pump(tester, from: never.stream);
    expect(find.text('Nenhuma foto'), findsNothing);
    expect(find.byType(FreyaLoadingCard), findsOneWidget);
  });

  testMore('a failure can be tried again', (tester) async {
    final m = await pump(tester, from: Stream.error(StateError('x')));
    expect(find.text('Não carregou'), findsOneWidget);
    when(m.gallery.watchAllDrift()).thenAnswer((_) => Stream.value(_photos()));
    await tester.tap(find.byIcon(Icons.refresh_rounded));
    await tester.pumpAndSettle();
    expect(find.text('27 dez 2026'), findsOneWidget);
  });

  testMore('large text has the width of the page, and the note in full', (tester) async {
    const note =
        'Fim do ciclo de força, com mais palavras do que cabem em duas linhas desta página';
    await pump(
      tester,
      textScale: 2,
      width: 375,
      height: 1600,
      photos: [_photos().first..description = note, _photos()[1]],
    );
    expect(
      tester.getRect(find.text('6 dez 2026')).top,
      greaterThan(tester.getRect(find.text(note)).bottom),
    );
    expect(tester.renderObject<RenderParagraph>(find.text(note)).didExceedMaxLines, isFalse);
  });

  testMore('at 200 % on a small iPhone a long text leaves the photo room', (
    tester,
  ) async {
    await pump(
      tester,
      textScale: 2,
      width: 320,
      height: 568,
      photos: [_photos().first..description = 'Um texto bem longo. ' * 40],
    );
    await tester.tap(find.text('27 dez 2026'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(tester.getSize(find.byType(PageView)).height, greaterThan(200));
  });
}
