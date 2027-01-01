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

// Sample data and the pump for the pages of the last group: login, profile, settings, photos, trophies, about.

import 'package:clock/clock.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mockito/mockito.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:wger/core/form_screen.dart';
import 'package:wger/core/network/auth_notifier.dart';
import 'package:wger/core/network/auth_state.dart';
import 'package:wger/core/widgets/about.dart';
import 'package:wger/features/account/models/account.dart';
import 'package:wger/features/account/models/user_profile.dart';
import 'package:wger/features/account/providers/account_repository.dart';
import 'package:wger/features/account/providers/user_profile_repository.dart';
import 'package:wger/features/account/widgets/settings.dart';
import 'package:wger/features/auth/screens/auth_screen.dart';
import 'package:wger/features/gallery/models/image.dart';
import 'package:wger/features/gallery/providers/gallery_repository.dart';
import 'package:wger/features/gallery/screens/gallery_screen.dart';
import 'package:wger/features/trophies/models/trophy.dart';
import 'package:wger/features/trophies/models/user_trophy_progression.dart';
import 'package:wger/features/trophies/providers/trophy_repository.dart';
import 'package:wger/features/trophies/screens/trophy_screen.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_theme.dart';

import '../../../features/account/widgets/forms_test.mocks.dart';
import '../../../features/gallery/screens/gallery_screen_test.mocks.dart';
import '../../../features/trophies/providers/trophy_notifier_test.mocks.dart';
import '../../../helpers/fake_auth_notifier.dart';
import '../../../helpers/pump_app.dart';
import '../dashboard/dash_fixture.dart' show dashNow, dashOverrides, ptBr;

export '../dashboard/dash_fixture.dart' show dashNow, ptBr;

const sampleAccount = Account(
  username: 'atleta',
  email: 'atleta@example.com',
  emailVerified: true,
  isTrustworthy: true,
);

UserTrophyProgression _trophy(
  int id,
  String name,
  String description, {
  bool earned = false,
  num? progress,
  String? shown,
  (num, num)? count,
}) => UserTrophyProgression(
  trophy: Trophy(
    id: id,
    uuid: 't$id',
    name: name,
    description: description,
    image: '',
    type: TrophyType.count,
    isHidden: false,
    isProgressive: progress != null,
  ),
  isEarned: earned,
  earnedAt: earned ? DateTime(2026, 11, id) : null,
  progress: progress ?? (earned ? 100 : 0),
  currentValue: count?.$1,
  targetValue: count?.$2,
  progressDisplay: shown,
);

final sampleTrophies = [
  _trophy(1, 'Beginner', 'Complete your first workout', earned: true),
  _trophy(2, 'Unstoppable', 'Maintain a 30-day workout streak', progress: 40, shown: '12 / 30'),
  _trophy(3, 'Elephant lifter', 'Lift a total of 5,000 kg', earned: true, progress: 100),
  _trophy(4, 'Early Bird', 'Finish a workout before 6:00 AM'),
  _trophy(5, 'Return to training', 'Work out again after 30 days of rest', earned: true),
  _trophy(
    6,
    'Space Station',
    'Lift a total of 450,000 kg',
    progress: 62,
    shown: '279,000 / 450,000',
    count: (279000, 450000),
  ),
];

GalleryImage _photo(int id, DateTime date, String description) =>
    GalleryImage(id: id, imagePath: 'gallery/$id.png', description: description, date: date);

List<GalleryImage> samplePhotos() => [
  _photo(1, DateTime(2026, 12, 27), 'Fim do ciclo de força'),
  _photo(2, DateTime(2026, 12, 6), ''),
  _photo(3, DateTime(2026, 11, 8), 'Começo da hipertrofia'),
  _photo(4, DateTime(2025, 11, 2), ''),
];

class More {
  final gallery = MockGalleryRepository();
  final profile = MockUserProfileRepository();
  final account = MockAccountRepository();
  final trophies = MockTrophyRepository();
  final navigator = GlobalKey<NavigatorState>();
  final pushed = <({String? name, Object? arguments})>[];
  late final ProviderContainer container;
}

const profileRoute = FormScreen.routeName;

Future<More> pumpMore(
  WidgetTester tester,
  String route, {
  Object? arguments,
  List<GalleryImage>? photos,
  Stream<List<GalleryImage>>? photosFrom,
  Future<List<UserTrophyProgression>> Function()? trophies,
  Account account = sampleAccount,
  bool online = true,
  bool loggedIn = true,
  String serverUrl = 'https://wger.example',
  double textScale = 1,
  bool dark = true,
  double width = 393,
  double height = 852,
  Locale locale = ptBr,
  Key? boundary,
  List<Override> overrides = const [],
  // A picture on its way turns its wheel for ever
  bool settle = true,
}) async {
  setTestViewSize(tester, Size(width, height));
  final m = More();
  when(
    m.gallery.watchAllDrift(),
  ).thenAnswer((_) => photosFrom ?? Stream.value(photos ?? samplePhotos()));
  when(
    m.profile.watchDrift(),
  ).thenAnswer((_) => Stream.value(UserProfile(id: 1, weightUnitStr: 'kg', height: 175)));
  when(m.profile.editLocalDrift(any)).thenAnswer((_) async {});
  when(m.trophies.fetchTrophies(language: anyNamed('language'))).thenAnswer((_) async => []);
  when(
    m.trophies.fetchUserTrophies(
      filterQuery: anyNamed('filterQuery'),
      language: anyNamed('language'),
    ),
  ).thenAnswer((_) async => []);
  when(
    m.trophies.fetchProgression(language: anyNamed('language')),
  ).thenAnswer((_) => (trophies ?? () async => sampleTrophies)());
  when(m.account.fetchAccount()).thenAnswer((_) async => account);
  when(m.account.resendVerification(any)).thenAnswer((_) async {});
  when(m.account.requestEmailChange(any)).thenAnswer((_) async {});
  m.container = ProviderContainer.test(
    overrides: [
      // The Dashboard's: internet, the reminders' settings, the day
      ...dashOverrides(online: online).where(
        (o) => !'$o'.startsWith('userProfileProvider') && !'$o'.startsWith('trophyStateProvider'),
      ),
      authProvider.overrideWith(
        () => FakeAuthNotifier(
          AuthState(
            status: loggedIn ? AuthStatus.loggedIn : AuthStatus.loggedOut,
            serverUrl: serverUrl,
            serverVersion: '2.5',
            applicationVersion: PackageInfo(
              appName: 'Freya',
              packageName: 'x',
              version: '1.10.0',
              buildNumber: '45',
            ),
          ),
        ),
      ),
      galleryRepositoryProvider.overrideWithValue(m.gallery),
      userProfileRepositoryProvider.overrideWithValue(m.profile),
      accountRepositoryProvider.overrideWithValue(m.account),
      trophyRepositoryProvider.overrideWithValue(m.trophies),
      ...overrides,
    ],
  );
  final app =
      (testApp(null, container: m.container) as UncontrolledProviderScope).child as MaterialApp;
  final screens = <String, Widget>{
    FormScreen.routeName: const FormScreen(),
    AuthScreen.routeName: const AuthScreen(),
    GalleryScreen.routeName: const GalleryScreen(),
    TrophyScreen.routeName: const TrophyScreen(),
    AboutPage.routeName: const AboutPage(),
    SettingsPage.routeName: const SettingsPage(),
  };
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: m.container,
      child: RepaintBoundary(
        key: boundary,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          navigatorKey: m.navigator,
          locale: locale,
          localizationsDelegates: app.localizationsDelegates,
          supportedLocales: app.supportedLocales,
          theme: freyaTheme(dark ? Brightness.dark : Brightness.light),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textScale)),
            child: app.builder!(context, child),
          ),
          home: const Scaffold(body: Text('home')),
          onGenerateRoute: (settings) {
            m.pushed.add((name: settings.name, arguments: settings.arguments));
            return MaterialPageRoute<void>(
              settings: settings,
              builder: (_) => screens[settings.name] ?? Scaffold(body: Text('${settings.name}')),
            );
          },
        ),
      ),
    ),
  );
  m.navigator.currentState!.pushNamed(route, arguments: arguments);
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
  }
  return m;
}

void testMore(String name, Future<void> Function(WidgetTester tester) body) =>
    testWidgets(name, (tester) => withClock(Clock.fixed(dashNow), () => body(tester)));
