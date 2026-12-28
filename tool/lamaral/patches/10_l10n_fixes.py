"""10_l10n_fixes: Freya ARB edits (ported from freya_patch.py) + the PT-BR gym-mode fixes (G4).

ARB edits carry no marker comment; each applied key is recorded in tool/lamaral/.arb_applied.
"""
from patchlib import arb_set

# --- Freya ARB edits (identity port: 6 pt_BR + 2 pt + 10 en = 18) -------------------------------------------------
ABOUT_PT = ('Freya é a versão da família do wger, um projeto colaborativo de código aberto feito por '
            'entusiastas do fitness de todo o mundo. Obrigado, wger!')

arb_set('pt_BR', 'customServerUrl', 'URL do servidor')
arb_set('pt_BR', 'aboutDescription', ABOUT_PT)
arb_set('pt_BR', 'productNotFoundDescription',
        'O produto com o código de barras escaneado {barcode} não foi encontrado no banco de dados')
arb_set('pt_BR', 'refreshTokenHelperText',
        'Gere um token de atualização JWT no site da Freya e cole-o aqui. Isso é útil quando seu '
        'servidor está atrás de um proxy de autenticação ou quando você deseja ignorar o fluxo de '
        'login normal.')
arb_set('pt_BR', 'tokenSubtitle', 'Gere um no site da Freya')
arb_set('pt_BR', 'newToWger', 'É nova(o) na Freya?')

arb_set('pt', 'customServerUrl', 'URL do servidor')
arb_set('pt', 'aboutDescription', ABOUT_PT)

arb_set('en', 'refreshTokenHelperText',
        'Generate a JWT refresh token on the Freya website and paste it here. Useful when your '
        'server sits behind an auth proxy or when you want to skip the regular login flow.')
arb_set('en', 'customServerUrl', 'Server URL')
arb_set('en', 'tokenSubtitle', 'Generate one on the Freya website')
arb_set('en', 'newToWger', 'New to Freya?')
arb_set('en', 'aboutDescription',
        'Freya is the family build of wger, a collaborative open source project made by fitness '
        'enthusiasts from around the world. Thank you, wger!')
arb_set('en', 'powerSyncUnreachableContent',
        'Your Freya server is reachable, but the (separate) service that handles offline '
        'sync is not responding. Check that the PowerSync service is running correctly.')
arb_set('en', 'productNotFoundDescription', 'The product with the scanned barcode {barcode} was not found in the database')
arb_set('en', 'healthSyncNoData', 'No health data was found. Check in {platform} that Freya is allowed to read your data.')
arb_set('en', 'calculationUnknown', 'This calculation was set up in a newer version of Freya and cannot be changed here.')
arb_set('en', 'calculationEntryInfo', 'This value is calculated by Freya and cannot be edited')

# --- PT-BR fixes (G, Watch Phase 0) -----------------------------------------------------------------------------------
# Each guard is the current upstream value: a Weblate fix upstream turns into a loud "drop our fix" failure.
# app_pt.arb (generic pt, `pause: "Pausar"`) is out of scope (plan open question Q3).
arb_set('pt_BR', 'pause', 'Descanso', expect='Pausar')
arb_set('pt_BR', 'workoutNotificationSetOf', 'Série {current} de {total}', expect='Defina {current} de {total}')
arb_set('pt_BR', 'setNr', 'Série {nr}', expect='Definir {nr}')  # "Set 2" (routine editor), gym build 2026-12-29
arb_set('pt_BR', 'gymModeStickySetValuesHelp',
        'Preenche a próxima série de um exercício com os valores que você registrou por último',
        expect='Preencha previamente o próximo conjunto de um exercício com os valores que você registrou por último')
arb_set('pt_BR', 'workoutNotificationLogSet', 'Registrar série planejada', expect='Conjunto de registros planejados')
arb_set('pt_BR', 'workoutNotificationSkipRest', 'Pular', expect='Adiar')
arb_set('pt_BR', 'workoutNotificationNotLoggedTitle', 'Série não registrada', expect='Conjunto não registrado')
arb_set('pt_BR', 'workoutNotificationNotLoggedBody', 'Abra o modo academia para continuar o treino',
        expect='Modo academia aberta para continuar o treino')
