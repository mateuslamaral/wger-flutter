"""60_passkeys: passkeys, login AutoFill and the one-time-code hint (health runbooks/freya-login-passkey-PLAN.md).

Applied only while passkeys=on (G skips an off file; no self-guards here, convention 10).
S2 (plan §4): Runner gets the Associated Domains entitlement `webcredentials:health.lamaral.org`, which lets iOS
offer the site's saved logins in QuickType and lets the app run passkey ceremonies for that RP ID. No `applinks`
(web links keep opening Safari) and no `?mode=developer` (TestFlight builds read Apple's CDN).
Post-asserts (plutil, PlistBuddy) run in tool/lamaral/checks/passkeys.sh on the written tree.
"""
from patchlib import insert_before

RP_ID = 'health.lamaral.org'

# P1 (S2): Associated Domains, webcredentials only
insert_before('ios/Runner/Runner.entitlements',
              '</dict>\n</plist>',
              '\t<!-- lamaral:passkeys:associated-domains -->\n'
              '\t<key>com.apple.developer.associated-domains</key>\n'
              '\t<array>\n'
              f'\t\t<string>webcredentials:{RP_ID}</string>\n'
              '\t</array>\n',
              'lamaral:passkeys:associated-domains', count=1)
