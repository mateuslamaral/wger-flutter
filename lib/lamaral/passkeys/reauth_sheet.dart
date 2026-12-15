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

// Freya (lamaral fork) — see tool/lamaral and health runbooks/freya-login-passkey-PLAN.md §2.4, §2.5 (B1)

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wger/lamaral/passkeys/passkey_api.dart';
import 'package:wger/lamaral/passkeys/passkey_login.dart';
import 'package:wger/lamaral/passkeys/strings.dart';
import 'package:wger/lamaral/passkeys/webauthn_json.dart';
import 'package:wger/lamaral/strings.dart';

enum _Mode { password, code, passkey }

/// The "confirm it is you" sheet for a stale session (401 + `is_authenticated: true`). Offers what the server's
/// flows allow: the password (AutofillHints.password), a TOTP code (oneTimeCode), or an existing passkey. True =
/// reauthenticated (a 200 without tokens, B1): the caller retries its original step once.
Future<bool> showFreyaReauthSheet(
  BuildContext context, {
  required FreyaReauthFlows flows,
  required FreyaPasskeyAccountApi api,
  required bool passkeyAvailable,
}) async {
  final ok = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => FreyaReauthSheet(flows: flows, api: api, passkeyAvailable: passkeyAvailable),
  );
  return ok ?? false;
}

class FreyaReauthSheet extends StatefulWidget {
  const FreyaReauthSheet({
    super.key,
    required this.flows,
    required this.api,
    required this.passkeyAvailable,
  });

  final FreyaReauthFlows flows;
  final FreyaPasskeyAccountApi api;
  final bool passkeyAvailable;

  @override
  State<FreyaReauthSheet> createState() => _FreyaReauthSheetState();
}

class _FreyaReauthSheetState extends State<FreyaReauthSheet> {
  final _controller = TextEditingController();
  late _Mode _mode;
  bool _busy = false;
  String? _error;

  bool get _canPassword => widget.flows.password;

  bool get _canCode => widget.flows.totp;

  bool get _canPasskey => widget.flows.webauthn && widget.passkeyAvailable;

  @override
  void initState() {
    super.initState();
    _mode = _canPassword
        ? _Mode.password
        : _canCode
        ? _Mode.code
        : _Mode.passkey;
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _switch(_Mode m) => setState(() {
    _mode = m;
    _error = null;
    _controller.clear();
  });

  Future<void> _confirm() async {
    final pt = freyaIsPt(Localizations.maybeLocaleOf(context));
    if (_mode != _Mode.passkey && _controller.text.trim().isEmpty) {
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    FreyaReauthOutcome outcome;
    try {
      outcome = switch (_mode) {
        _Mode.password => await widget.api.reauthPassword(_controller.text),
        _Mode.code => await widget.api.reauthCode(_controller.text.trim()),
        _Mode.passkey => await widget.api.reauthPasskey(),
      };
    } on FreyaPasskeyException catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = passkeyFailureMessage(pt, e.failure);
        });
      }
      return;
    }
    if (!mounted) {
      return;
    }
    switch (outcome) {
      case FreyaReauthOutcome.ok:
        Navigator.of(context).pop(true);
        return;
      case FreyaReauthOutcome.expired:
        Navigator.of(context).pop(false);
        return;
      case FreyaReauthOutcome.wrong:
        _error = reauthWrong(pt);
      case FreyaReauthOutcome.rateLimited:
        _error = passkeyErrorRateLimited(pt);
      case FreyaReauthOutcome.failed:
        _error = passkeyErrorReauthFailed(pt);
    }
    setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final pt = freyaIsPt(Localizations.maybeLocaleOf(context));
    final field = switch (_mode) {
      _Mode.password => TextField(
        key: const Key('freyaReauthPassword'),
        controller: _controller,
        obscureText: true,
        autofocus: true,
        autofillHints: const [AutofillHints.password],
        decoration: InputDecoration(labelText: reauthPasswordLabel(pt)),
        onSubmitted: (_) => _confirm(),
      ),
      _Mode.code => TextField(
        key: const Key('freyaReauthCode'),
        controller: _controller,
        autofocus: true,
        keyboardType: TextInputType.number,
        autofillHints: const [AutofillHints.oneTimeCode],
        inputFormatters: [FilteringTextInputFormatter.deny(RegExp(r'\s'))],
        decoration: InputDecoration(labelText: reauthCodeLabel(pt)),
        onSubmitted: (_) => _confirm(),
      ),
      _Mode.passkey => const SizedBox.shrink(),
    };
    return Padding(
      padding: EdgeInsets.only(
        left: 24,
        right: 24,
        top: 24,
        bottom: 24 + MediaQuery.viewInsetsOf(context).bottom,
      ),
      // cancel: no "save password?" prompt when the sheet closes.
      child: AutofillGroup(
        onDisposeAction: AutofillContextAction.cancel,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(reauthTitle(pt), style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 16),
            field,
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  _error!,
                  key: const Key('freyaReauthError'),
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            const SizedBox(height: 16),
            ElevatedButton(
              key: const Key('freyaReauthConfirm'),
              onPressed: _busy ? null : _confirm,
              child: _busy
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : Text(_mode == _Mode.passkey ? reauthUsePasskey(pt) : reauthConfirm(pt)),
            ),
            if (_mode != _Mode.password && _canPassword)
              TextButton(
                onPressed: _busy ? null : () => _switch(_Mode.password),
                child: Text(reauthUsePassword(pt)),
              ),
            if (_mode != _Mode.code && _canCode)
              TextButton(
                onPressed: _busy ? null : () => _switch(_Mode.code),
                child: Text(reauthUseCode(pt)),
              ),
            if (_mode != _Mode.passkey && _canPasskey)
              TextButton(
                key: const Key('freyaReauthUsePasskey'),
                onPressed: _busy ? null : () => _switch(_Mode.passkey),
                child: Text(reauthUsePasskey(pt)),
              ),
          ],
        ),
      ),
    );
  }
}
