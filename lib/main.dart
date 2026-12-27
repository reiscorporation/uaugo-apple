// ============================================================================
// main.dart — Ponto de entrada do app
//
// O que faz: Inicializa o Firebase, o App Check, as configurações
//   (AppSettings) e as notificações, e define o tema visual (cores, modo
//   escuro).
// Quem usa: Primeira tela: StartupGate (autorizações no 1º uso, depois
//   HomeScreen).
// Onde mexer: Cores do app: appColorScheme (paleta da marca).
// ============================================================================

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_app_check/firebase_app_check.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'dart:ui' show PlatformDispatcher;

import 'package:firebase_crashlytics/firebase_crashlytics.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'firebase_options.dart';
import 'widgets/upcoming_steps.dart';
import 'logic/itinerary.dart' show formatDistance;
import 'screens/startup_gate.dart';
import 'screens/terms_screen.dart';
import 'services/offline_download_service.dart';
import 'services/voice_command_service.dart';
import 'services/app_settings.dart';
import 'services/auth_service.dart';
import 'services/user_service.dart';
import 'services/notification_service.dart';
import 'services/shared_place_service.dart';
import 'services/car_service.dart';
import 'services/background_frames.dart';
import 'services/expedition_service.dart';
import 'services/analytics_service.dart';
import 'l10n/i18n.dart';
import 'services/usage_service.dart';
import 'services/siri_service.dart';
import 'map/map_source.dart';
import 'map/offline_map.dart';
import 'services/emergency_service.dart';
import 'services/brand_service.dart';

/// Paleta da marca: azul-marinho (confiança, segurança, tecnologia) como base,
/// laranja só no que chama ação (iniciar, alertas, a marca) e verde-água para
/// "seguro". Vermelho fica reservado para SOS e perigo. O ícone usa as mesmas
/// cores (scripts/gerar-icone.py).
const appColorScheme = ColorScheme(
  brightness: Brightness.dark,
  primary: Color(0xFFFF7A1A), // laranja da marca
  onPrimary: Color(0xFF1A0F05),
  primaryContainer: Color(0xFF1E3350), // azul aço ("Para onde?")
  onPrimaryContainer: Color(0xFFEAF1FA),
  secondary: Color(0xFF2EC4A0), // verde-água "seguro"
  onSecondary: Color(0xFF00261C),
  secondaryContainer: Color(0xFF173B44),
  onSecondaryContainer: Color(0xFFBFF2E3),
  tertiary: Color(0xFFFFB074),
  onTertiary: Color(0xFF3A1A00),
  tertiaryContainer: Color(0xFF4A2A10),
  onTertiaryContainer: Color(0xFFFFDCC2),
  error: Color(0xFFFF5A5F),
  onError: Color(0xFF3A0006),
  errorContainer: Color(0xFF5C1418),
  onErrorContainer: Color(0xFFFFDAD8),
  surface: Color(0xFF0F1B2D), // azul-marinho
  onSurface: Color(0xFFEAF1FA),
  onSurfaceVariant: Color(0xFFA9BBD1),
  surfaceContainerLowest: Color(0xFF0A1422),
  surfaceContainerLow: Color(0xFF12203A),
  surfaceContainer: Color(0xFF16253D),
  surfaceContainerHigh: Color(0xFF1B2D47),
  surfaceContainerHighest: Color(0xFF223756),
  outline: Color(0xFF3A5578),
  outlineVariant: Color(0xFF26405F),
  inverseSurface: Color(0xFFEAF1FA),
  onInverseSurface: Color(0xFF0F1B2D),
  inversePrimary: Color(0xFFB34A00),
  shadow: Color(0xFF000000),
  scrim: Color(0xFF000000),
);

/// Paleta do app. Padrão: as cores originais (azul-marinho e laranja).
/// Clean: tudo claro (fundo branco, letra escura) com a cor dos botões
/// escolhida. As cores de segurança (alertas, SOS, radar) são fixas no mapa.
ColorScheme schemeFor(bool clean, AppAccent a) {
  if (!clean) return appColorScheme;
  final s = ColorScheme.fromSeed(seedColor: a.color, brightness: Brightness.light);
  return s.copyWith(
    primary: a.color,
    onPrimary: Colors.white,
    surface: const Color(0xFFF7F8FA),
    onSurface: const Color(0xFF16202C),
    surfaceContainerLowest: Colors.white,
    surfaceContainerLow: const Color(0xFFF2F4F7),
    surfaceContainer: const Color(0xFFECEFF3),
    surfaceContainerHigh: const Color(0xFFE6EAEF),
    surfaceContainerHighest: const Color(0xFFDFE4EA),
    error: const Color(0xFFD32F2F),
  );
}

/// Ligado pelo scripts/testar-local.ps1: usa o Firebase Emulator Suite
/// rodando no computador em vez da nuvem.
const usarEmulador = bool.fromEnvironment('USE_EMULATOR');

/// Inicia o app: Firebase, App Check, configurações, notificações.
Future<void> main() async {
  // 13/12: desenha sozinho com o iPhone bloqueado e o CarPlay conectado
  // (destino escolhido no carro só virava rota ao desbloquear).
  UauBinding.ensureInitialized();
  CarService.instance.connected.addListener(() =>
      UauBinding.instance.carConnected = CarService.instance.connected.value);
  WidgetsFlutterBinding.ensureInitialized();
  // Barras do sistema claras sobre o azul-marinho (relógio, bateria e
  // botões de navegação legíveis).
  SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarIconBrightness: Brightness.light,
    statusBarBrightness: Brightness.dark,
    systemNavigationBarColor: Color(0xFF0F1B2D),
    systemNavigationBarIconBrightness: Brightness.light,
  ));
  await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);

  if (usarEmulador) {
    await _conectarEmuladores();
  } else {
    // App Check: garante que só o app legítimo acessa o backend.
    // Em modo debug usa o provedor de depuração (veja o README).
    try {
      await FirebaseAppCheck.instance.activate(
        androidProvider:
            kDebugMode ? AndroidProvider.debug : AndroidProvider.playIntegrity,
        appleProvider: kDebugMode
            ? AppleProvider.debug
            : AppleProvider.appAttestWithDeviceCheckFallback,
      );
    } catch (e) {
      debugPrint('App Check indisponível: $e');
    }
  }

  await AppSettings.instance.load();
  // Estatísticas anônimas e erros (o usuário pode desligar em Configurações).
  await AnalyticsService.setEnabled(AppSettings.instance.shareStats.value);
  AppSettings.instance.shareStats
      .addListener(() => AnalyticsService.setEnabled(AppSettings.instance.shareStats.value));
  if (!usarEmulador) {
    FlutterError.onError = (d) {
      FlutterError.presentError(d);
      if (AppSettings.instance.shareStats.value && !kDebugMode) {
        FirebaseCrashlytics.instance.recordFlutterFatalError(d);
      }
    };
    PlatformDispatcher.instance.onError = (e, st) {
      AnalyticsService.error(e, st, reason: 'erro não tratado');
      return true;
    };
  }
  await VoiceCommandService.instance.load();
  // Trocou de conta (entrou numa conta que já existia ou saiu): regrava o
  // aceite dos Termos e as autorizações no uid novo, como registro.
  AuthService.onLinked = TermsService.attachAccount;
  // Trocou de conta: líder/capitão/ferrolho vão junto para a conta nova.
  AuthService.onSwitchedFrom = ExpeditionService.instance.transferRoles;
  AuthService.onAccountChanged = () async {
    if (await TermsService.accepted()) {
      await TermsService.accept(
          method: 'aceite já feito neste aparelho, regravado ao entrar na conta');
    }
    final c = await UserService.loadConsents();
    if (c != null) {
      await UserService.saveConsents(c,
          base: await UserService.loadBase(),
          phone: await UserService.loadPhone());
    }
  };
  // Mapa: endereço decidido no servidor (config.json); vale já o último salvo.
  await MapSource.load();
  await EmergencyService.instance.load(); // números do SOS (servidor)
  await BrandService.load(); // nome/símbolo/logos da marca (servidor)
  MapSource.refresh(); // sem esperar: não atrasa a abertura
  OfflineMap.start(); // idem (só age se houver estado baixado)
  // Busca por nome dos estados já baixados (pequena); só com internet.
  Future<void>.delayed(const Duration(seconds: 20), OfflineDownloadService.instance.topUpSearch);
  await NotificationService.init();
  await SharedPlaceService.instance.init();
  SiriService.init(); // iPhone: "navegar até X com o UauGo" etc.
  CarService.instance.init(); // modo carro (Android Auto)
  // Tempo de uso por piloto (prêmios no futuro, 16/11).
  UsageService.instance.start();
  runApp(const ComboioApp());
  NotificationService.handleInitialMessage();
}

/// Em modo de teste local (scripts/testar-local.ps1), usa os emuladores do
/// Firebase no PC em vez do servidor de verdade.
Future<void> _conectarEmuladores() async {
  // No emulador do Android, 10.0.2.2 é o "localhost" do computador.
  final host = !kIsWeb && defaultTargetPlatform == TargetPlatform.android
      ? '10.0.2.2'
      : 'localhost';
  await FirebaseAuth.instance.useAuthEmulator(host, 9099);
  FirebaseFirestore.instance.useFirestoreEmulator(host, 8080);
  FirebaseFunctions.instanceFor(region: 'southamerica-east1')
      .useFunctionsEmulator(host, 5001);
  await FirebaseStorage.instance.useStorageEmulator(host, 9199);
  debugPrint('Usando o Firebase Emulator Suite em $host');
}

/// Tema do app com a paleta [c] (cor de destaque escolhida).
ThemeData _theme(ColorScheme c) => ThemeData(
      useMaterial3: true,
      colorScheme: c,
      scaffoldBackgroundColor: c.surface,
      // Relógio e bateria legíveis: claros no Padrão, escuros no Clean.
      appBarTheme: AppBarTheme(
          systemOverlayStyle: c.brightness == Brightness.light
              ? SystemUiOverlayStyle.dark
              : SystemUiOverlayStyle.light),
    );

/// Raiz do app: tema (cores, modo escuro) e a primeira tela.
class ComboioApp extends StatelessWidget {
  const ComboioApp({super.key});

  @override
  Widget build(BuildContext context) {
    // Troca de aparência (Configurações) vale na hora.
    final s = AppSettings.instance;
    return ListenableBuilder(
        listenable: Listenable.merge([s.cleanTheme, s.accent, I18n.lang]),
        builder: (_, __) => MaterialApp(
      // Trocar o idioma refaz as telas (volta ao início) já no novo idioma.
      key: ValueKey(I18n.lang.value),
      title: 'UauGo',
      debugShowCheckedModeBanner: false,
      // Calendário, relógio e botões do sistema no idioma do app.
      locale: I18n.isEn
          ? const Locale('en', 'US')
          : (I18n.isEs ? const Locale('es') : const Locale('pt', 'BR')),
      supportedLocales: const [Locale('pt', 'BR'), Locale('en', 'US'), Locale('es')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      navigatorKey: NotificationService.navigatorKey,
      theme: _theme(schemeFor(s.cleanTheme.value, s.accent.value)),
      home: const StartupGate(),
      // Android Auto conectado: o celular não oferece nada para tocar
      // (exigência da Play, "Visual info on phone", 11/11). Tudo segue
      // rodando por baixo e a navegação continua na tela do carro.
      builder: (ctx, child) => ListenableBuilder(
        // 08/12: trava só com o UauGo aparecendo na tela do carro.
        listenable: Listenable.merge(
            [CarService.instance.connected, CarService.instance.onCarScreen]),
        builder: (_, __) {
          final car = CarService.instance.connected.value &&
              CarService.instance.onCarScreen.value;
          return Stack(children: [
          if (child != null) child,
          // 12/12 (Ricardo): no CarPlay igual ao Android Auto — o celular
          // mostra só as próximas conversões e os alertas à frente (antes,
          // 24/11, o iPhone ficava livre para escolher o destino).
          if (car) const Positioned.fill(child: _CarLock()),
        ]);
        },
      ),
    ));
  }
}

/// UauGo2 de testes: próximas manobras com a distância de cada uma.
class _CarSteps extends StatelessWidget {
  const _CarSteps();

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 16),
        child: SizedBox(
          child: DefaultTabController(
            length: 2,
            child: Column(children: [
              TabBar(
                // 02/12: letra menor (os nomes saíam cortados)
                labelStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
                unselectedLabelStyle: const TextStyle(fontSize: 14),
                labelPadding: const EdgeInsets.symmetric(horizontal: 4),
                labelColor: Colors.white,
                unselectedLabelColor: Colors.white60,
                indicatorColor: const Color(0xFFFF7A1A),
                tabs: [
                  Tab(text: tr('Conversões')),
                  Tab(text: tr('Alertas à frente')),
                ],
              ),
              const Expanded(
                child: TabBarView(children: [
                  UpcomingSteps(dark: true),
                  _AlertsAhead(),
                ]),
              ),
            ]),
          ),
        ),
      );
}

/// Alertas à frente na rota (como a aba do Waze).
class _AlertsAhead extends StatelessWidget {
  const _AlertsAhead();

  @override
  Widget build(BuildContext context) =>
      ValueListenableBuilder<List<(String, String, int, String)>>(
        valueListenable: CarService.instance.alertsAhead,
        builder: (_, list, __) {
          if (list.isEmpty) {
            return Center(
              child: Text(tr('Nenhum alerta à frente na rota.'),
                  style: const TextStyle(color: Colors.white60, fontSize: 15)),
            );
          }
          return ListView(padding: const EdgeInsets.all(8), children: [
            for (final (emoji, name, d, info) in list)
              Container(
                margin: const EdgeInsets.only(bottom: 6),
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                decoration: BoxDecoration(
                    color: Colors.white10, borderRadius: BorderRadius.circular(10)),
                child: Row(children: [
                  Text(emoji, style: const TextStyle(fontSize: 30)),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(tr('{0} à frente', [formatDistance(d)]),
                          style: const TextStyle(
                              color: Colors.white, fontSize: 15, fontWeight: FontWeight.w900)),
                      Text(name,
                          style: const TextStyle(
                              color: Colors.white, fontSize: 15, fontWeight: FontWeight.w700)),
                      if (info.isNotEmpty)
                        Text(info, style: const TextStyle(color: Colors.white70, fontSize: 13)),
                    ]),
                  ),
                ]),
              ),
          ]);
        },
      );
}

/// Tela do celular com o Android Auto ou o CarPlay conectado: só um aviso,
/// as próximas conversões e os alertas à frente.
class _CarLock extends StatelessWidget {
  const _CarLock();

  @override
  Widget build(BuildContext context) => Material(
        color: const Color(0xFF0F1B2D),
        child: SafeArea(
          child: Center(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 24, 16, 8),
              child: Column(children: [
                const Icon(Icons.directions_car, size: 56, color: Color(0xFFFF7A1A)),
                const SizedBox(height: 12),
                Text(tr('UauGo está na tela do carro'),
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                        color: Colors.white, fontSize: 24, fontWeight: FontWeight.bold)),
                const SizedBox(height: 12),
                Text(tr('Por segurança, use a tela do carro enquanto dirige.'),
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.white70, fontSize: 16)),
                // 01/12 (Ricardo, "igual ao Waze"): também na Play, as
                // próximas conversões e os alertas à frente, em duas abas.
                // Risco aceito: a regra "Visual info on phone" do Android Auto.
                // 02/12: ocupa o resto da tela (antes altura fixa e estourava).
                const Expanded(child: _CarSteps()),
              ]),
            ),
          ),
        ),
      );
}
