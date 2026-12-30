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

// Freya (lamaral fork) — see tool/lamaral and health runbooks/freya-*.md

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wger/lamaral/lamaral.dart';
import 'package:wger/lamaral/logout.dart';

import '../../helpers/pump_app.dart';
import 'helpers.dart';

class _Asks extends RecordingModule {
  _Asks(super.name, this.order, {this.answer = true});

  final List<String> order;
  final bool answer;

  @override
  Future<bool> confirmLogout(BuildContext context, WidgetRef ref) async {
    order.add(name);
    return answer;
  }
}

void main() {
  tearDown(() => debugFreyaModules = null);

  test('the roster asks gym_ui before the watch', () {
    final names = [for (final m in freyaModules) m.name];
    expect(names.indexOf('watch'), lessThan(names.indexOf('gym_ui')));
  });

  // The watch is before gym_ui in the roster and wipes on its yes: it must not be asked before gym_ui can say no.
  testWidgets('asks the last module first, and a no stops before the others', (tester) async {
    late BuildContext context;
    late WidgetRef ref;
    await pumpApp(
      tester,
      Consumer(
        builder: (c, r, _) {
          context = c;
          ref = r;
          return const SizedBox();
        },
      ),
    );
    final order = <String>[];
    debugFreyaModules = [_Asks('watch', order), _Asks('gym_ui', order)];
    expect(await freyaConfirmLogout(context, ref), isTrue);
    expect(order, ['gym_ui', 'watch']);
    order.clear();
    debugFreyaModules = [_Asks('watch', order), _Asks('gym_ui', order, answer: false)];
    expect(await freyaConfirmLogout(context, ref), isFalse);
    expect(order, ['gym_ui']);
  });
}
