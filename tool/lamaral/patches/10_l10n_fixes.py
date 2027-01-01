"""10_l10n_fixes: Freya ARB edits (ported from freya_patch.py) + the PT-BR gym-mode fixes (G4).

ARB edits carry no marker comment; each applied key is recorded in tool/lamaral/.arb_applied.
"""
from patchlib import arb_add, arb_set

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

# --- Texts upstream has only in English -------------------------------------------------------------------------------
# Body and measurements. Once upstream translates one, its text stays and the patch run names ours for removal.
for key, text in {
    'weightChangeLabel': 'Mudança de peso:',
    'chartTypeDelta': 'Mudança',
    'chartWeeklyChangeTitle': '{name}, mudança por semana',
    'chartTrend': 'Linha de tendência',
    'trendReactive': 'Sensível',
    'trendBalanced': 'Equilibrada',
    'trendSluggish': 'Suave',
    'chartAverageWindow': 'Média de',
    'chartAverageWindowDays': '{days, plural, one{{days} dia} other{{days} dias}}',
    'chartTypeDistribution': 'Distribuição',
    'chartDistributionTitle': '{name}, distribuição',
    'distributionMedian': 'Mediana',
    'distributionLatest': 'Última',
    'distributionEntryCount': '{count, plural, one{{count} registro} other{{count} registros}}',
    'distributionDayCount': '{count, plural, one{{count} dia} other{{count} dias}}',
    'relativeDaysAgo': '{count, plural, =0{hoje} =1{ontem} other{há {count} dias}}',
    'relativeWeeksAgo': '{count, plural, one{há {count} semana} other{há {count} semanas}}',
    'relativeMonthsAgo': '{count, plural, one{há {count} mês} other{há {count} meses}}',
    'relativeYearsAgo': '{count, plural, one{há {count} ano} other{há {count} anos}}',
    'sparkAverage': 'média {value}',
    'sparkTrendPerWeek': '{value}/semana',
    'sparkTrendStable': 'estável',
    'trackNewMetric': 'Nova medida',
    'whatToTrack': 'O que você quer acompanhar?',
    'customMeasurement': 'Medida personalizada',
    'metricAlreadyTracked': 'Já acompanhada',
    'reorderCategories': 'Reordenar medidas',
    'metricCustom': 'Personalizada',
    'metricLeanBodyMass': 'Massa magra',
    'metricBodyFat': 'Gordura corporal',
    'metricHeight': 'Altura',
    'metricBloodPressure': 'Pressão arterial',
    'metricBloodPressureSystolic': 'Sistólica',
    'metricBloodPressureDiastolic': 'Diastólica',
    'metricHeartRate': 'Frequência cardíaca',
    'metricRestingHeartRate': 'Frequência cardíaca em repouso',
    'metricBloodOxygen': 'Oxigênio no sangue',
    'metricSteps': 'Passos',
    'metricDistance': 'Distância',
    'metricSleep': 'Sono',
    'metricSleepTotal': 'Total',
    'metricSleepLight': 'Leve',
    'metricSleepDeep': 'Profundo',
    'metricSleepRem': 'REM',
    'metricSleepAwake': 'Vigília',
    'noDataAvailable': 'Sem dados',
    'partOfGroup': 'Parte do grupo',
    'noGroup': 'Sem grupo',
    'enterMaxCharacters': '{max, plural, one{Use no máximo {max} caractere} other{Use no máximo {max} caracteres}}',
    'increase': 'Aumentar',
    'decrease': 'Diminuir',
    'indicatorTrend': 'tendência',
    'importedEntryOverwriteWarning': 'O app de origem pode desfazer mudanças neste registro',
    'calculationValuesManual': 'Registrada à mão',
    'calculationType': 'Cálculo',
    'calculationUnknown': 'Este cálculo foi criado em uma versão mais nova da Freya e não pode ser mudado aqui.',
    'calculationParamsIncomplete': 'Falta completar o cálculo',
    'calculationDuplicate': 'Você já tem {name} com estes ajustes',
    'calculationLocked': 'O cálculo não pode ser mudado. Exclua a medida para parar de calcular.',
    'calculationMissingHeight': 'Falta a altura no seu perfil para calcular os valores.',
    'calculationNoSourceCategory': 'Você ainda não tem outra medida para usar.',
    'calculationBadge': 'Calculada',
    'calculationEntryInfo': 'A Freya calcula este valor; ele não pode ser editado',
    'calculationNameBmi': 'IMC',
    'calculationNameWhtr': 'Relação cintura-altura',
    'calculationNameOneRepMax': 'Carga máxima (1RM)',
    'calculationNameOneRmTotal': 'Soma das cargas máximas (1RM)',
    'calculationDescriptionBmi': 'Do seu peso e da altura no seu perfil',
    'calculationDescriptionWhtr': 'De {category} e da altura no seu perfil',
    'calculationParamCategory': 'Medida usada',
    'calculationParamMaxReps': 'Máximo de repetições',
    'calculationParamWindowDays': 'Período em dias',
    'calculationHelpExercises': 'Entre {min} e {max} exercícios, {count} escolhidos.',
    'calculationHelpMaxReps': 'De {min} a {max}. Séries com mais repetições não contam.',
    'calculationHelpWindowDays': 'De {min} a {max}. Até quantos dias atrás uma série conta.',
    # Settings and About
    'settingsDataTitle': 'Privacidade e dados',
    'settingsImageCacheDescription': 'Cache de imagens',
    'settingsKeepDataOnLogout': 'Manter dados ao sair',
    'settingsKeepDataOnLogoutDescription': 'Os dados ficam neste aparelho até outra conta entrar.',
    'settingsVerboseLogging': 'Registros detalhados',
    'settingsVerboseLoggingDescription': 'Ajuda a entender um problema que não passa.',
    'aboutViewLicensesTitle': 'Ver licenças',
    'aboutViewDocsTitle': 'Abrir a documentação',
    'aboutPrivacyPolicyTitle': 'Termos e política de privacidade',
    'health': 'Saúde',
    'healthSync': 'Sincronizar dados de saúde',
    'healthSyncDescription': 'Traz medidas do corpo do Apple Health ou do Health Connect',
    'healthSyncSuccess': '{count, plural, one{{count} medida importada} other{{count} medidas importadas}}',
    'healthSyncPermissionDenied': 'Sem acesso aos dados de saúde',
    'healthSyncNoData': 'Nenhum dado de saúde encontrado. Veja em {platform} se a Freya pode ler seus dados.',
    'healthSyncStatus': '{count, plural, =0{Última vez: {time}, nada novo} one{Última vez: {time}, '
                        '{count} registro novo} other{Última vez: {time}, {count} registros novos}}',
    'healthSyncSyncing': 'Sincronizando dados de saúde…',
    'healthSyncNow': 'Sincronizar agora',
    'healthSyncPermissionMissing': '{platform} não está compartilhando seus dados',
    'healthSyncGrantAccess': 'Toque para dar acesso de novo',
    'healthSyncFailed': 'A última sincronização não terminou',
    'healthConnectInstall': 'Instalar o Health Connect',
    'healthConnectUpdate': 'Atualizar o Health Connect',
    'healthConnectRequired': 'O Health Connect é preciso para importar medidas do corpo',
}.items():
    arb_add('pt_BR', key, text)
# In pt_BR's file, but in English there
arb_set('pt_BR', 'chartRangeMonths', '{count, plural, one{{count} mês} other{{count} meses}}',
        expect='{count, plural, one{{count} month} other{{count} months}}')
arb_set('pt_BR', 'chartRangeYears', '{count, plural, one{{count} ano} other{{count} anos}}',
        expect='{count, plural, one{{count} year} other{{count} years}}')
# One word each for what is logged and what it belongs to, as on Freya's body pages
arb_set('pt_BR', 'newEntry', 'Novo registro', expect='Nova entrada')
arb_set('pt_BR', 'noMeasurementEntries', 'Você ainda não tem registros', expect='Você não tem entradas de medição')
arb_set('pt_BR', 'moreMeasurementEntries', 'Adicionar registro', expect='Adicionar nova medição')
arb_set('pt_BR', 'measurement', 'Medida', expect='Medição')
arb_set('pt_BR', 'aboutPageTitle', 'Sobre e suporte', expect='Sobre o nós & Suporte')
arb_set('pt_BR', 'aboutDonateText',
        'O aplicativo e o serviço são gratuitos, mas desenvolvê-los não é: toma tempo e recursos de voluntários. Sua '
        'contribuição ajuda a melhorar o aplicativo e a manter o serviço no ar.',
        expect='Enquanto o aplicativo e serviço é de graça, desenvolvê-lo não é. O desenvolvimento tomar tempo e '
               'recursos de voluntários. Sua contribuição pode ajudar a tornar o aplicativo melhor e a manter o '
               'serviço rodando por mais tempo.')
arb_set('pt_BR', 'webHandoffLinkSubtitle', 'Login social, chave-senha ou SSO', expect='Login social, senha ou SSO')
arb_set('pt_BR', 'aboutContributeText',
        'Todo tipo de contribuição é bem-vindo. Se você é desenvolvedor, tradutor ou apaixonado pelo fitness, toda '
        'ajuda é bem-vinda!',
        expect='Todos os tipos de contribuidores são bem vindos. Se você é um desenvolvedor, tradutor ou alguém '
               'apaixonado pelo fitness, toda ajuda é bem vinda!')
arb_set('pt_BR', 'applicationLogs', 'Registros do aplicativo', expect='Registros de aplicativos')
arb_set('pt_BR', 'aboutSourceListTitle', 'Ver o código-fonte', expect='Ver o código fonte')
arb_set('pt_BR', 'aboutTranslationListTitle', 'Traduzir o aplicativo', expect='Traduzir a aplicação')
arb_set('pt_BR', 'selectAvailablePlates', 'Anilhas disponíveis', expect='Selecione os pesos disponíveis')
arb_set('pt_BR', 'useMetric', 'Unidades métricas', expect='Use unidades métricas para peso corporal')
arb_set('pt_BR', 'systemMode', 'Padrão do sistema', expect='Configurações do sistema')
