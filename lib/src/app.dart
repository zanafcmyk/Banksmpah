part of '../main.dart';

class BankSampahApp extends StatefulWidget {
  const BankSampahApp({super.key, required this.store});
  final Store store;
  @override
  State<BankSampahApp> createState() => _BankSampahAppState();
}

class _BankSampahAppState extends State<BankSampahApp>
    with WidgetsBindingObserver {
  bool entered = false;
  bool googleInitialized = false;
  String? googleInitializationError;
  String account = '';
  GoogleSignInAccount? googleAccount;
  GoogleSheetsSync? sheets;
  String? spreadsheetId, spreadsheetUrl;
  bool loginFlowRunning = false;
  bool syncInProgress = false;
  late final Timer autoSyncTimer;
  final messengerKey = GlobalKey<ScaffoldMessengerState>();
  final google = GoogleSignIn.instance;
  late final Future<void> googleReady;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    googleReady = initializeGoogle();
    autoSyncTimer = Timer.periodic(
        const Duration(seconds: 20), (_) => unawaited(_tryAutoSync()));
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    autoSyncTimer.cancel();
    sheets?.close();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_tryAutoSync());
  }

  Future<void> initializeGoogle() async {
    try {
      await google.initialize(
        clientId: kIsWeb ? googleServerClientId : null,
        serverClientId: kIsWeb ? null : googleServerClientId,
      );
      google.authenticationEvents.listen((event) {
        if (event is GoogleSignInAuthenticationEventSignIn) {
          unawaited(_activateUser(event.user, restored: true));
        }
      }, onError: (Object error) {
        if (mounted) {
          messengerKey.currentState?.showSnackBar(
            SnackBar(content: Text('Login Google gagal: $error')),
          );
        }
      });
      if (mounted) setState(() => googleInitialized = true);
      final lightweight = google.attemptLightweightAuthentication();
      if (lightweight != null) {
        final user = await lightweight;
        if (user != null) await _activateUser(user, restored: true);
      }
    } catch (e) {
      googleInitializationError = e.toString();
      if (mounted) setState(() {});
    }
  }

  Future<void> login() async {
    try {
      await googleReady;
      final user = await google.authenticate();
      await _activateUser(user);
    } catch (e) {
      if (mounted) {
        messengerKey.currentState?.showSnackBar(
            SnackBar(content: Text('Login Google belum dikonfigurasi: $e')));
      }
    }
  }

  Future<void> _activateUser(GoogleSignInAccount user,
      {bool restored = false}) async {
    if (loginFlowRunning) return;
    loginFlowRunning = true;
    GoogleSheetsSync? client;
    SpreadsheetInfo? info;
    String? setupError;
    try {
      final authorization = await user.authorizationClient.authorizeScopes(
          const ['https://www.googleapis.com/auth/drive.file']);
      client = GoogleSheetsSync(authorization.accessToken);
      final preferredId = await widget.store.getAppValue('spreadsheet_id');
      info = await client.ensureDatabase(preferredId: preferredId);
      await widget.store.setAppValue('spreadsheet_id', info.id);
      await widget.store.sync(client, info.id);
    } catch (e) {
      setupError = e.toString();
      client?.close();
      client = null;
      if (!restored) {
        loginFlowRunning = false;
        rethrow;
      }
    }
    if (mounted) {
      setState(() {
        account = user.email;
        googleAccount = user;
        entered = true;
        sheets = client;
        spreadsheetId = info?.id;
        spreadsheetUrl = info?.url;
      });
      if (setupError != null) {
        messengerKey.currentState?.showSnackBar(SnackBar(
            content: Text(
                'Sesi Google dipulihkan, tetapi sinkronisasi perlu izin ulang: $setupError')));
      }
    }
    loginFlowRunning = false;
  }

  Future<void> syncNow() => _syncWithGoogle(interactive: true);

  Future<void> _tryAutoSync() async {
    if (!entered || googleAccount == null || syncInProgress) return;
    try {
      if (await widget.store.pendingCount() > 0) {
        await _syncWithGoogle(interactive: false);
      }
    } catch (_) {
      // Keep the local queue; retry on the next timer or app resume.
    }
  }

  Future<void> _syncWithGoogle({required bool interactive}) async {
    if (syncInProgress) return;
    syncInProgress = true;
    try {
      final user = googleAccount;
      if (user == null) {
        throw Exception('Masuk dengan Google untuk menyinkronkan data.');
      }
      const scopes = ['https://www.googleapis.com/auth/drive.file'];
      final authorization = interactive
          ? await user.authorizationClient.authorizeScopes(scopes)
          : await user.authorizationClient.authorizationForScopes(scopes);
      if (authorization == null) return;
      final client = GoogleSheetsSync(authorization.accessToken);
      try {
        final preferredId = await widget.store.getAppValue('spreadsheet_id');
        final info = await client.ensureDatabase(preferredId: preferredId);
        await widget.store.sync(client, info.id);
        await widget.store.setAppValue('spreadsheet_id', info.id);
        final oldClient = sheets;
        sheets = client;
        oldClient?.close();
        if (mounted) {
          setState(() {
            spreadsheetId = info.id;
            spreadsheetUrl = info.url;
          });
        }
      } catch (_) {
        client.close();
        rethrow;
      }
    } finally {
      syncInProgress = false;
    }
  }

  Future<void> logout() async {
    await google.signOut();
    sheets?.close();
    if (mounted) {
      setState(() {
        account = '';
        entered = false;
        googleAccount = null;
        sheets = null;
        spreadsheetId = null;
        spreadsheetUrl = null;
      });
    }
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'Bank Sampah Digital',
        debugShowCheckedModeBanner: false,
        scaffoldMessengerKey: messengerKey,
        theme: ThemeData(
            useMaterial3: true,
            scaffoldBackgroundColor: canvas,
            colorScheme: ColorScheme.fromSeed(
                seedColor: green, primary: green, secondary: teal),
            appBarTheme: const AppBarTheme(
                backgroundColor: canvas, foregroundColor: ink),
            cardTheme: CardThemeData(
                color: Colors.white,
                elevation: 0,
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                    side: const BorderSide(color: border))),
            inputDecorationTheme: InputDecorationTheme(
                filled: true,
                fillColor: Colors.white,
                border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: const BorderSide(color: border)),
                enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: const BorderSide(color: border)))),
        home: entered
            ? Shell(
                store: widget.store,
                email: account,
                sheets: sheets,
                spreadsheetId: spreadsheetId,
                spreadsheetUrl: spreadsheetUrl,
                onSync: syncNow,
                onLogout: logout)
            : Login(
                onLogin: login,
                googleReady: googleInitialized,
                googleError: googleInitializationError),
      );
}

class Login extends StatelessWidget {
  const Login(
      {super.key,
      required this.onLogin,
      required this.googleReady,
      this.googleError});
  final VoidCallback onLogin;
  final bool googleReady;
  final String? googleError;
  @override
  Widget build(BuildContext context) => Scaffold(
          body: SafeArea(
              child: Center(
        child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Center(
                        child: Image.asset('assets/images/bank_sampah_logo.png',
                            width: 104, height: 104, fit: BoxFit.contain)),
                    const SizedBox(height: 30),
                    const Text('Bank Sampah Digital',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                            fontSize: 30,
                            height: 1.15,
                            fontWeight: FontWeight.w800,
                            color: ink)),
                    const SizedBox(height: 24),
                    Card(
                        child: Padding(
                            padding: const EdgeInsets.all(20),
                            child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  const Text('Masuk Akun Pengurus',
                                      textAlign: TextAlign.center,
                                      style: TextStyle(
                                          fontSize: 20,
                                          fontWeight: FontWeight.w700,
                                          color: ink)),
                                  const SizedBox(height: 20),
                                  SizedBox(
                                      width: double.infinity,
                                      height: 54,
                                      child: kIsWeb
                                          ? googleReady
                                              ? buildGoogleSignInWebButton()
                                              : googleError == null
                                                  ? const Center(
                                                      child:
                                                          CircularProgressIndicator())
                                                  : Center(
                                                      child: Text(
                                                          'Login Google tidak siap: $googleError',
                                                          textAlign:
                                                              TextAlign.center))
                                          : FilledButton.icon(
                                              onPressed: onLogin,
                                              icon: const Icon(Icons.login),
                                              label: const Text(
                                                  'Masuk dengan Google'))),
                                ]))),
                  ]),
            )),
      )));
}

class Shell extends StatefulWidget {
  const Shell(
      {super.key,
      required this.store,
      required this.email,
      required this.sheets,
      required this.spreadsheetId,
      required this.spreadsheetUrl,
      required this.onSync,
      required this.onLogout});
  final Store store;
  final String email;
  final GoogleSheetsSync? sheets;
  final String? spreadsheetId, spreadsheetUrl;
  final Future<void> Function() onSync;
  final VoidCallback onLogout;
  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> {
  int selected = 0, revision = 0;
  void changed() => setState(() => revision++);
  @override
  Widget build(BuildContext context) {
    final pages = [
      Dashboard(
          store: widget.store,
          email: widget.email,
          sheets: widget.sheets,
          onSync: widget.onSync,
          key: ValueKey('h$revision')),
      Customers(
          store: widget.store, changed: changed, key: ValueKey('c$revision')),
      History(
          store: widget.store, changed: changed, key: ValueKey('r$revision')),
      Settings(
          store: widget.store,
          email: widget.email,
          sheets: widget.sheets,
          spreadsheetId: widget.spreadsheetId,
          spreadsheetUrl: widget.spreadsheetUrl,
          onSync: widget.onSync,
          changed: changed,
          onLogout: widget.onLogout,
          key: ValueKey('s$revision'))
    ];
    return Scaffold(
        body: IndexedStack(index: selected, children: pages),
        bottomNavigationBar: NavigationBar(
            selectedIndex: selected,
            onDestinationSelected: (i) => setState(() => selected = i),
            destinations: const [
              NavigationDestination(
                  icon: Icon(Icons.home_outlined), label: 'Beranda'),
              NavigationDestination(
                  icon: Icon(Icons.groups_outlined), label: 'Nasabah'),
              NavigationDestination(
                  icon: Icon(Icons.receipt_long_outlined), label: 'Riwayat'),
              NavigationDestination(
                  icon: Icon(Icons.settings_outlined), label: 'Pengaturan')
            ]),
        floatingActionButton: selected == 0
            ? FloatingActionButton.extended(
                backgroundColor: green,
                foregroundColor: Colors.white,
                onPressed: () => openForm(
                    context, widget.store, 'SETOR', changed, widget.onSync),
                icon: const Icon(Icons.add),
                label: const Text('Setor Sampah'))
            : null);
  }
}
