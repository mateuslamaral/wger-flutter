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

// Freya (lamaral fork) — see tool/lamaral and health runbooks/freya-login-passkey-PLAN.md §3.3 (create / manage)

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:wger/core/build_safety.dart';
import 'package:wger/core/keys.dart';
import 'package:wger/core/network/auth_notifier.dart';
import 'package:wger/features/account/providers/account_notifier.dart';
import 'package:wger/lamaral/passkeys/passkey_api.dart';
import 'package:wger/lamaral/passkeys/passkey_channel.dart';
import 'package:wger/lamaral/passkeys/passkey_login.dart';
import 'package:wger/lamaral/passkeys/reauth_sheet.dart';
import 'package:wger/lamaral/passkeys/strings.dart';
import 'package:wger/lamaral/passkeys/webauthn_json.dart';
import 'package:wger/lamaral/strings.dart';

/// After a successful delete the server has ended every session of the user, this app's included (coordinator
/// decision 2026-12-14). The session is gone, the user's data is not: [AuthNotifier.clearSessionOnly] keeps the
/// local database (unsent workouts and meals) whatever "keep data on logout" says (review fix 5), then the account
/// cache is cleared. Overridable in tests.
final freyaPasskeySignOutProvider = Provider<Future<void> Function()>(
  (ref) => () async {
    await ref.read(authProvider.notifier).clearSessionOnly();
    try {
      ref.read(accountProvider.notifier).clear();
    } catch (_) {
      // best effort, as the drawer's logout
    }
  },
);

/// The settings tile "Chaves-senha" (hook H6, via PasskeysModule.settingsTiles).
class FreyaPasskeyTile extends StatelessWidget {
  const FreyaPasskeyTile({super.key});

  @override
  Widget build(BuildContext context) {
    final pt = freyaIsPt(Localizations.maybeLocaleOf(context));
    return ListTile(
      key: const Key('freyaPasskeyTile'),
      leading: const Icon(Icons.key),
      title: Text(passkeyTileTitle(pt)),
      subtitle: Text(passkeyTileSubtitle(pt)),
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => const FreyaPasskeySettingsScreen()),
      ),
    );
  }
}

/// List the user's passkeys, create one on this iPhone (C5 recovery readiness first), delete one (swipe).
class FreyaPasskeySettingsScreen extends ConsumerStatefulWidget {
  const FreyaPasskeySettingsScreen({super.key});

  @override
  ConsumerState<FreyaPasskeySettingsScreen> createState() => _FreyaPasskeySettingsScreenState();
}

class _FreyaPasskeySettingsScreenState extends ConsumerState<FreyaPasskeySettingsScreen> {
  List<FreyaAuthenticator>? _list;
  bool _loading = true;
  bool _busy = false;
  bool _deviceOk = false;
  String _model = 'iPhone';
  String? _error;

  bool get _pt => freyaIsPt(Localizations.maybeLocaleOf(context));

  FreyaPasskeyAccountApi get _api => ref.read(freyaPasskeyAccountApiProvider);

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      await ref.read(authProvider.future); // the session the API reads must be resolved
    } catch (_) {
      // the API then reports the missing session itself
    }
    final availability = await ref.read(freyaPasskeyChannelProvider).isAvailable();
    List<FreyaAuthenticator>? list;
    String? error;
    try {
      list = await _api.authenticators();
    } on FreyaPasskeyException catch (e) {
      error = mounted ? passkeyFailureMessage(_pt, e.failure) : null;
    } on FreyaReauthRequired {
      error = mounted ? passkeyErrorReauthFailed(_pt) : null;
    }
    if (!mounted) {
      return;
    }
    setState(() {
      _deviceOk = availability.available;
      _model = availability.model;
      _list = list;
      _error = error;
      _loading = false;
    });
  }

  /// Runs [step]; on a stale session asks for reauthentication and retries [step] ONCE (B1). Null = aborted.
  Future<T?> _withReauth<T>(Future<T> Function() step) async {
    try {
      return await step();
    } on FreyaReauthRequired catch (r) {
      if (!mounted) {
        return null;
      }
      final ok = await showFreyaReauthSheet(
        context,
        flows: r.flows,
        api: _api,
        passkeyAvailable: _deviceOk,
      );
      if (!ok) {
        return null;
      }
      try {
        return await step();
      } on FreyaReauthRequired {
        throw const FreyaPasskeyException(FreyaPasskeyFailure.failed);
      }
    }
  }

  void _snack(String text) => ScaffoldMessenger.maybeOf(context)
    ?..clearSnackBars()
    ..showSnackBar(SnackBar(content: Text(text)));

  Future<bool> _confirm({
    required String title,
    required String body,
    required String action,
  }) async {
    final r = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(passkeyCancel(_pt)),
          ),
          TextButton(
            key: const Key('freyaPasskeyConfirm'),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(action),
          ),
        ],
      ),
    );
    return r ?? false;
  }

  Future<void> _create() async {
    final list = _list;
    if (list == null || _busy) {
      return;
    }
    final readiness = recoveryReadiness(list);
    if (readiness == FreyaRecoveryReadiness.blocked) {
      return;
    }
    if (readiness == FreyaRecoveryReadiness.warnMfaOn &&
        !await _confirm(
          title: passkeyCreateButton(_pt),
          body: passkeyMfaOnWarning(_pt),
          action: passkeyContinue(_pt),
        )) {
      return;
    }
    setState(() => _busy = true);
    try {
      // One step from options to POST: a reauth anywhere restarts with fresh options and a new ceremony, never
      // re-posting a credential made for an old challenge (review fix 6).
      final codes = await _withReauth(() async {
        final options = await _api.creationOptions();
        final credential = await _api.createCredential(options);
        return _api.addPasskey(name: passkeyKeyName(_model), credential: credential);
      });
      if (codes == null || !mounted) {
        return;
      }
      _snack(
        codes
            ? '${passkeyCreated(_pt)} ${passkeyRecoveryCodesGenerated(_pt)}'
            : passkeyCreated(_pt),
      );
      await _load();
    } on FreyaPasskeyException catch (e) {
      final msg = mounted ? passkeyFailureMessage(_pt, e.failure) : null;
      if (msg != null) {
        _snack(msg);
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  /// Swipe-to-delete. Returns false always: the row disappears through a reload or the sign-out, never by the
  /// Dismissible itself.
  Future<bool> _delete(FreyaAuthenticator a) async {
    final list = _list ?? const [];
    final id = a.id;
    if (id == null || _busy) {
      return false;
    }
    final last = list.where((x) => x.isWebauthn).length == 1 && !list.any((x) => x.type == 'totp');
    final body = last
        ? '${passkeyDeleteEndsSessions(_pt)}\n\n${passkeyDeleteLastWarning(_pt)}'
        : passkeyDeleteEndsSessions(_pt);
    if (!await _confirm(title: passkeyDeleteTitle(_pt), body: body, action: passkeyDelete(_pt))) {
      return false;
    }
    setState(() => _busy = true);
    bool? deleted;
    try {
      deleted = await _withReauth(() async {
        await _api.deletePasskey(id);
        return true;
      });
    } on FreyaPasskeyException catch (e) {
      final msg = mounted ? passkeyFailureMessage(_pt, e.failure) : null;
      if (msg != null) {
        _snack(msg);
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
    if (deleted == true) {
      await _signOutAfterDelete();
    }
    return false;
  }

  /// The server ended every session: log out cleanly, back to the login screen, one snackbar. No retries, no
  /// error dialogs, no request with the dead token.
  Future<void> _signOutAfterDelete() async {
    final text = passkeyDeletedSignInAgain(_pt);
    final navigator = Navigator.of(context);
    await ref.read(freyaPasskeySignOutProvider)();
    navigator.popUntil((route) => route.isFirst);
    runAfterFrame(() {
      scaffoldMessengerKey.currentState
        ?..clearSnackBars()
        ..showSnackBar(SnackBar(content: Text(text)));
    });
  }

  Future<void> _openSecurityPage() => launchUrl(
    Uri.parse('$freyaPasskeyServer$freyaWebMfaPath'),
    mode: LaunchMode.externalApplication,
  );

  String _date(DateTime d) =>
      DateFormat.yMd(Localizations.maybeLocaleOf(context)?.toLanguageTag()).format(d);

  @override
  Widget build(BuildContext context) {
    final pt = _pt;
    final server = ref.watch(authProvider.select((s) => s.value?.serverUrl));
    final ourServer = server != null && freyaPasskeyServerMatches(server);
    final list = _list;
    final keys = list?.where((a) => a.isWebauthn).toList() ?? const <FreyaAuthenticator>[];
    final readiness = list == null ? null : recoveryReadiness(list);

    Widget body;
    if (!ourServer) {
      body = Padding(padding: const EdgeInsets.all(24), child: Text(passkeyUnavailableServer(pt)));
    } else if (_loading) {
      body = const Center(child: CircularProgressIndicator());
    } else {
      body = ListView(
        children: [
          if (_error != null)
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text(
                _error!,
                key: const Key('freyaPasskeyScreenError'),
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          if (list != null && keys.isEmpty) ListTile(title: Text(passkeyListEmpty(pt))),
          for (final a in keys)
            Dismissible(
              key: ValueKey('freyaPasskey-${a.id}'),
              direction: DismissDirection.endToStart,
              confirmDismiss: (_) => _delete(a),
              background: Container(
                color: Theme.of(context).colorScheme.error,
                alignment: Alignment.centerRight,
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Icon(Icons.delete, color: Theme.of(context).colorScheme.onError),
              ),
              child: ListTile(
                leading: const Icon(Icons.key),
                title: Text(a.name?.isNotEmpty ?? false ? a.name! : passkeyTileTitle(pt)),
                subtitle: Text(
                  [
                    if (a.createdAt != null) passkeyCreatedOn(pt, _date(a.createdAt!)),
                    passkeyLastUsed(pt, a.lastUsedAt == null ? null : _date(a.lastUsedAt!)),
                  ].join(' · '),
                ),
              ),
            ),
          const Divider(),
          if (readiness == FreyaRecoveryReadiness.blocked)
            Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(passkeyBlockedNoRecovery(pt), key: const Key('freyaPasskeyBlocked')),
                  const SizedBox(height: 8),
                  OutlinedButton(
                    onPressed: _openSecurityPage,
                    child: Text(passkeyOpenSecurityPage(pt)),
                  ),
                ],
              ),
            ),
          if (!_deviceOk)
            Padding(padding: const EdgeInsets.all(16), child: Text(passkeyErrorUnavailable(pt))),
          Padding(
            padding: const EdgeInsets.all(16),
            child: ElevatedButton.icon(
              key: const Key('freyaPasskeyCreate'),
              onPressed:
                  (_busy ||
                      !_deviceOk ||
                      list == null ||
                      readiness == FreyaRecoveryReadiness.blocked)
                  ? null
                  : _create,
              icon: _busy
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.add),
              label: Text(passkeyCreateButton(pt)),
            ),
          ),
        ],
      );
    }
    return Scaffold(
      appBar: AppBar(title: Text(passkeyScreenTitle(pt))),
      body: body,
    );
  }
}
