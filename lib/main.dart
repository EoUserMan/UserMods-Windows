import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:posthog_flutter/posthog_flutter.dart';
import 'logs_page.dart';
import 'ranking_page.dart';
import 'package:file_picker/file_picker.dart';
import 'profiles_page.dart';
import 'account_page.dart';
import 'supabase_account_panel.dart';
import 'ai_mod_converter_page.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'dart:convert';
import 'dart:io';
import 'package:path_provider/path_provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const String _posthogApiKey = String.fromEnvironment('POSTHOG_API_KEY');
const String _posthogHost = String.fromEnvironment(
  'POSTHOG_HOST',
  defaultValue: 'https://us.i.posthog.com',
);

bool get _posthogEnabled => _posthogApiKey.trim().isNotEmpty;

Future<void> _initializePostHog() async {
  if (!_posthogEnabled) {
    if (kDebugMode) {
      throw StateError(
        'POSTHOG_API_KEY variable required by PostHog is missing or un-configured, '
        'this causes events to be silently missed. This error stops appearing once '
        'POSTHOG_API_KEY is configured',
      );
    }
    return;
  }

  final config = PostHogConfig(_posthogApiKey);
  config.host = _posthogHost;
  config.errorTrackingConfig.captureFlutterErrors = true;
  config.errorTrackingConfig.capturePlatformDispatcherErrors = true;
  config.errorTrackingConfig.captureIsolateErrors = true;
  config.errorTrackingConfig.captureNativeExceptions = true;
  config.errorTrackingConfig.captureSilentFlutterErrors = false;
  await Posthog().setup(config);
}

Future<void> _captureHandledFailure(Object error, StackTrace stackTrace, String area) async {
  if (!_posthogEnabled) return;
  try {
    await Posthog().captureException(
      error: StateError('Handled failure in $area (${error.runtimeType})'),
      stackTrace: stackTrace,
      properties: {
        'app': 'UserMods',
        'app_version': '1.0.0+1',
        'subsystem': 'flutter',
        'area': area,
      },
    );
  } catch (_) {
    // Telemetry must never interrupt the app's normal error handling.
  }
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await _initializePostHog();
  try {
    await Supabase.initialize(
      url: 'https://hgfegckrukgzrlluoqnp.supabase.co',
      publishableKey: 'sb_publishable_gM_qdg5qgwjJ1UzBZ-ghrA_l-OCBhjX',
    );
  } catch (error, stackTrace) {
    await _captureHandledFailure(error, stackTrace, 'supabase_startup');
    rethrow;
  }
  runApp(const UserModsApp());
}

const Color ink = Color(0xFF000000);
const Color panel = Color(0xFF111111);
const Color panelLight = Color(0xFF202020);
const Color violet = Color(0xFFFFFFFF);
const Color cyan = Color(0xFFE5E5E5);

class UserModsApp extends StatelessWidget {
  const UserModsApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'UserMods',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: Brightness.dark,
        scaffoldBackgroundColor: ink,
        colorScheme: ColorScheme.fromSeed(
          seedColor: Colors.white,
          brightness: Brightness.dark,
          surface: panel,
        ),
        useMaterial3: true,
        fontFamily: 'Roboto',
      ),
      home: const UserModsShell(),
    );
  }
}

class UserModsShell extends StatefulWidget {
  const UserModsShell({super.key});

  @override
  State<UserModsShell> createState() => _UserModsShellState();
}

class _UserModsShellState extends State<UserModsShell> {
  int selectedTab = 0;
  final List<String> importedFiles = [];
  bool _openingSharedAccount = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      // Windows desktop does not require the Android-only onboarding prompt.
    });
  }

  static const String _birthDateKey = 'usermods_birth_date_v1';

  Future<void> _ensureBirthDate() async {
    final prefs = await SharedPreferences.getInstance();
    if ((prefs.getString(_birthDateKey) ?? '').isNotEmpty || !mounted) return;

    DateTime? selectedDate;
    while (mounted && selectedDate == null) {
      final accepted = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (dialogContext) => AlertDialog(
          backgroundColor: const Color(0xFF171717),
          title: const Text('Data de nascimento'),
          content: const Text(
            'Antes de continuar, informe sua data de nascimento real. '
            'O UserMods pretende usar essa informação na integração com o Among Us. '
            'Ela será salva neste aparelho. Não informe uma data fictícia.',
            style: TextStyle(color: Colors.white70, height: 1.45),
          ),
          actions: [
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('Escolher data'),
            ),
          ],
        ),
      );
      if (accepted != true || !mounted) return;
      final now = DateTime.now();
      final picked = await showDatePicker(
        context: context,
        initialDate: DateTime(now.year - 18, now.month, now.day > 28 ? 28 : now.day),
        firstDate: DateTime(1900),
        lastDate: now,
        helpText: 'Selecione sua data de nascimento',
        cancelText: 'Cancelar',
        confirmText: 'Confirmar',
      );
      if (picked != null) selectedDate = picked;
    }
    if (selectedDate != null) {
      final isoDate = '${selectedDate.year.toString().padLeft(4, '0')}-'
          '${selectedDate.month.toString().padLeft(2, '0')}-'
          '${selectedDate.day.toString().padLeft(2, '0')}';
      await prefs.setString(_birthDateKey, isoDate);
    }
  }

  Future<void> _openStarlightAccount([String? sharedText]) async {
    if (!mounted || _openingSharedAccount) return;
    _openingSharedAccount = true;
    try {
      await Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => AccountPage(initialSharedText: sharedText),
      ));
    } finally {
      _openingSharedAccount = false;
    }
  }

  @override
  void dispose() {
    super.dispose();
  }

  void addImportedFile(String name) {
    setState(() => importedFiles.insert(0, name));
  }

  @override
  Widget build(BuildContext context) {
    final pages = [
      const ProfilesPage(),
      const RankingPage(),
      const ModsPage(),
      const OptimizationPage(),
      const LogsPage(),
    ];

    return LayoutBuilder(
      builder: (context, constraints) {
        final isTablet = constraints.maxWidth >= 800;
        final content = IndexedStack(index: selectedTab, children: pages);

        if (!isTablet) {
          return Scaffold(
            body: SafeArea(child: content),
            bottomNavigationBar: NavigationBar(
              height: 68,
              labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
              backgroundColor: const Color(0xFF080808),
              indicatorColor: Colors.white.withValues(alpha: 0.16),
              selectedIndex: selectedTab,
              onDestinationSelected: (index) => setState(() => selectedTab = index),
              destinations: const [
                NavigationDestination(icon: Icon(Icons.folder_special_outlined), selectedIcon: Icon(Icons.folder_special), label: 'Perfis'),
                NavigationDestination(icon: Icon(Icons.leaderboard_outlined), selectedIcon: Icon(Icons.leaderboard), label: 'Rankings'),
                NavigationDestination(icon: Icon(Icons.extension_outlined), selectedIcon: Icon(Icons.extension), label: 'Mods'),
                NavigationDestination(icon: Icon(Icons.tune_rounded), selectedIcon: Icon(Icons.tune), label: 'Optimizar'),
                NavigationDestination(icon: Icon(Icons.article_outlined), selectedIcon: Icon(Icons.article), label: 'Logs'),
              ],
            ),
          );
        }

        return Scaffold(
          body: SafeArea(
            child: Row(
              children: [
                Container(
                  width: 88,
                  color: const Color(0xFF080808),
                  child: Column(
                    children: [
                      const SizedBox(height: 18),
                      Container(
                        width: 46,
                        height: 46,
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: const Icon(Icons.extension_rounded, color: Colors.black, size: 26),
                      ),
                      const SizedBox(height: 22),
                      Expanded(
                        child: NavigationRail(
                          backgroundColor: const Color(0xFF080808),
                          selectedIndex: selectedTab,
                          onDestinationSelected: (index) => setState(() => selectedTab = index),
                          labelType: NavigationRailLabelType.all,
                          minWidth: 76,
                          groupAlignment: -0.75,
                          selectedIconTheme: const IconThemeData(color: Colors.white, size: 23),
                          unselectedIconTheme: const IconThemeData(color: Colors.white54, size: 22),
                          selectedLabelTextStyle: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w800),
                          unselectedLabelTextStyle: const TextStyle(color: Colors.white54, fontSize: 10),
                          destinations: const [
                            NavigationRailDestination(icon: Icon(Icons.folder_special_outlined), selectedIcon: Icon(Icons.folder_special), label: Text('Perfis')),
                            NavigationRailDestination(icon: Icon(Icons.leaderboard_outlined), selectedIcon: Icon(Icons.leaderboard), label: Text('Rankings')),
                            NavigationRailDestination(icon: Icon(Icons.extension_outlined), selectedIcon: Icon(Icons.extension), label: Text('Mods')),
                            NavigationRailDestination(icon: Icon(Icons.tune_rounded), selectedIcon: Icon(Icons.tune), label: Text('Optimizar')),
                            NavigationRailDestination(icon: Icon(Icons.article_outlined), selectedIcon: Icon(Icons.article), label: Text('Logs')),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                    ],
                  ),
                ),
                const VerticalDivider(width: 1, thickness: 1, color: Color(0xFF242424)),
                Expanded(
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 1500),
                      child: content,
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class HomePage extends StatelessWidget {
  final VoidCallback onOpenMods;
  const HomePage({super.key, required this.onOpenMods});

  @override
  Widget build(BuildContext context) {
    return AppPage(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const BrandHeader(),
          const SizedBox(height: 26),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(22),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(26),
              gradient: const LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [Color(0xFF080808), Color(0xFF202020), Color(0xFF101010)],
              ),
              border: Border.all(color: Colors.white.withValues(alpha: .10)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
                  decoration: BoxDecoration(
                    color: cyan.withValues(alpha: .13),
                    borderRadius: BorderRadius.circular(30),
                  ),
                  child: const Text('SUA CENTRAL DE MODS',
                      style: TextStyle(color: cyan, fontSize: 10, fontWeight: FontWeight.w800, letterSpacing: 1.2)),
                ),
                const SizedBox(height: 18),
                const Text('Mods.\nDo seu jeito.',
                    style: TextStyle(fontSize: 34, height: 1.04, fontWeight: FontWeight.w900, letterSpacing: -.8)),
                const SizedBox(height: 10),
                Text('Organize seus mods e descubra ferramentas para cuidar do seu jogo.',
                    style: TextStyle(color: Colors.white.withValues(alpha: .72), height: 1.45)),
                const SizedBox(height: 20),
                FilledButton.icon(
                  onPressed: onOpenMods,
                  icon: const Icon(Icons.grid_view_rounded, size: 18),
                  label: const Text('Explorar meus mods'),
                  style: FilledButton.styleFrom(
                    backgroundColor: Colors.white,
                    foregroundColor: const Color(0xFF17152A),
                    padding: const EdgeInsets.symmetric(horizontal: 17, vertical: 13),
                  ),
                ),

              ],
            ),
          ),
          const SizedBox(height: 27),
          const SectionHeading(title: 'Sua biblioteca', action: '2 mods'),
          const SizedBox(height: 13),
          const ModTile(
            name: 'OnePlayer',
            description: 'Mod para partidas com um jogador.',
            icon: Icons.person_rounded,
            color: cyan,
            status: 'Disponível na biblioteca',
          ),
          const SizedBox(height: 11),
          const ModTile(
            name: 'Color',
            description: 'Personalização de cores no jogo.',
            icon: Icons.palette_rounded,
            color: violet,
            status: 'Disponível na biblioteca',
          ),
          const SizedBox(height: 25),
          const SectionHeading(title: 'Acesso rápido'),
          const SizedBox(height: 13),
          Row(
            children: const [
              Expanded(child: QuickTile(icon: Icons.bolt_rounded, title: 'Optimization', subtitle: 'Ferramentas')),
              SizedBox(width: 11),
              Expanded(child: QuickTile(icon: Icons.file_upload_rounded, title: 'Importar', subtitle: 'Adicionar arquivo')),
            ],
          ),
          const SizedBox(height: 18),
          const InfoNote(
            icon: Icons.info_outline_rounded,
            text: 'Esta é a primeira versão do UserMods. Algumas funções serão ativadas nas próximas atualizações.',
          ),
        ],
      ),
    );
  }
}

class ModsPage extends StatefulWidget {
  const ModsPage({super.key});

  @override
  State<ModsPage> createState() => _ModsPageState();
}

class _ModsPageState extends State<ModsPage> {
  static const _storageKey = 'usermods_imported_dlls';
  int _section = 0;
  bool _picking = false;
  bool _loading = true;
  List<Map<String, dynamic>> _imported = [];
  final Map<String, bool> _builtInSelected = {'OnePlayer': false, 'Color': false};

  @override
  void initState() {
    super.initState();
    _loadImported();
  }

  Future<void> _loadImported() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_storageKey);
    _builtInSelected['OnePlayer'] = prefs.getBool('usermods_builtin_oneplayer') ?? false;
    _builtInSelected['Color'] = prefs.getBool('usermods_builtin_color') ?? false;
    final items = <Map<String, dynamic>>[];
    if (raw != null) {
      try {
        for (final item in (jsonDecode(raw) as List)) {
          if (item is Map) {
            final entry = Map<String, dynamic>.from(item);
            final path = entry['path']?.toString() ?? '';
            if (path.isNotEmpty && await File(path).exists()) items.add(entry);
          }
        }
      } catch (_) {
        // Um registro corrompido não impede abrir a biblioteca.
      }
    }
    if (!mounted) return;
    setState(() { _imported = items; _loading = false; });
  }

  Future<void> _saveImported() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_storageKey, jsonEncode(_imported));
  }

  Future<void> _pickDll() async {
    if (_picking) return;
    setState(() => _picking = true);
    try {
      final files = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['dll'],
      );
      if (files.isEmpty) return;

      final selected = files.where(
        (file) => file.name.toLowerCase().trim().endsWith('.dll'),
      ).toList();
      final rejected = files.length - selected.length;
      if (selected.isEmpty) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Nenhuma DLL selecionada. Selecione um arquivo com extensão .dll.')),
          );
        }
        return;
      }

      final support = await getApplicationSupportDirectory();
      final folder = Directory('${support.path}/eouserloader/imported-mods');
      await folder.create(recursive: true);
      var added = 0;
      final failures = <String>[];

      for (final picked in selected) {
        try {
          final bytes = await picked.readAsBytes();
          if (bytes.isEmpty) {
            failures.add('${picked.name}: arquivo vazio ou inacessível');
            continue;
          }
          if (bytes.length > 128 * 1024 * 1024) {
            failures.add('${picked.name}: excede o limite de 128 MB');
            continue;
          }

          final safeName = picked.name.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
          final stem = safeName.substring(0, safeName.length - 4);
          var target = File('${folder.path}/$safeName');
          if (await target.exists()) {
            target = File('${folder.path}/${stem}_${DateTime.now().microsecondsSinceEpoch}.dll');
          }
          await target.writeAsBytes(bytes, flush: true);
          _imported.insert(0, {
            'name': picked.name,
            'path': target.path,
            'size': bytes.length,
            'importedAt': DateTime.now().toIso8601String(),
            'status': 'imported',
          });
          added++;
        } catch (error) {
          failures.add('${picked.name}: $error');
        }
      }

      if (added > 0) {
        await _saveImported();
        if (mounted) setState(() => _section = 1);
      }
      if (mounted) {
        final messages = <String>[];
        if (added > 0) messages.add('$added DLL(s) importada(s).');
        if (rejected > 0) messages.add('$rejected arquivo(s) ignorado(s): não são DLLs.');
        if (failures.isNotEmpty) messages.add(failures.join(' | '));
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(messages.isEmpty ? 'Nenhuma DLL foi importada.' : messages.join(' '))),
        );
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Falha ao importar DLL: $error')),
        );
      }
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  Future<void> _removeDll(int index) async {
    final entry = _imported[index];
    final path = entry['path']?.toString();
    if (path != null) {
      try {
        final file = File(path);
        if (await file.exists()) await file.delete();
      } catch (_) {}
    }
    setState(() => _imported.removeAt(index));
    await _saveImported();
  }

  String _sizeLabel(dynamic value) {
    final bytes = (value is num) ? value.toInt() : 0;
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  @override
  Widget build(BuildContext context) {
    return AppPage(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const PageTitle(title: 'Meus Mods', subtitle: 'Gerencie sua biblioteca e seus arquivos importados.'),
          const SizedBox(height: 14),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const AiModConverterPage()),
              ),
              icon: const Icon(Icons.auto_awesome),
              label: const Text('Analisar código com IA'),
              style: OutlinedButton.styleFrom(
                foregroundColor: Colors.white,
                side: const BorderSide(color: Colors.white38),
                padding: const EdgeInsets.symmetric(vertical: 13),
              ),
            ),
          ),
          const SizedBox(height: 20),
          Container(
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(color: panel, borderRadius: BorderRadius.circular(14)),
            child: Row(children: [
              Expanded(child: _sectionButton('Mods disponíveis', 0)),
              Expanded(child: _sectionButton('Mods Importados', 1)),
            ]),
          ),
          const SizedBox(height: 20),
          if (_section == 0) ...[
            _builtInModTile(
              name: 'OnePlayer',
              description: 'Mod para partidas com um jogador.',
              detail: 'O OnePlayer altera o fluxo de início de partida para permitir uma experiência de um jogador. A execução depende da versão do Among Us e do carregador IL2CPP.',
              icon: Icons.person_rounded,
              color: cyan,
            ),
            const SizedBox(height: 12),
            _builtInModTile(
              name: 'Color',
              description: 'Personalização de cores no jogo.',
              detail: 'O ComandoColor adiciona recursos de personalização de cores. A execução depende das classes e APIs presentes na versão instalada do Among Us.',
              icon: Icons.palette_rounded,
              color: violet,
            ),
            const SizedBox(height: 20),
            const InfoNote(
              icon: Icons.info_outline_rounded,
              text: 'Os mods disponíveis aparecem aqui. A compatibilidade e o carregamento no Android dependem do runtime Windows/IL2CPP.',
            ),
          ] else ...[
            Row(children: [
              const Expanded(child: SectionHeading(title: 'Suas DLLs importadas')),
              IconButton(
                tooltip: 'Importar DLL',
                onPressed: _picking ? null : _pickDll,
                icon: _picking
                    ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.add_circle_outline, color: Colors.white),
              ),
            ]),
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: _picking ? null : _pickDll,
                icon: _picking
                    ? const SizedBox(width: 17, height: 17, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.file_upload_outlined),
                label: Text(_picking ? 'Importando...' : 'Importar DLL do aparelho'),
                style: FilledButton.styleFrom(backgroundColor: Colors.white, foregroundColor: Colors.black),
              ),
            ),
            const SizedBox(height: 14),
            const InfoNote(
              icon: Icons.info_outline_rounded,
              text: 'As DLLs são copiadas para a pasta privada do UserMods e ficam salvas mesmo depois de fechar o app. Importar ainda não ativa nem executa a DLL no Among Us.',
            ),
            const SizedBox(height: 16),
            if (_loading)
              const Center(child: Padding(
                padding: EdgeInsets.all(22),
                child: CircularProgressIndicator(color: Colors.white),
              ))
            else if (_imported.isEmpty)
              const EmptyState(icon: Icons.inbox_outlined, text: 'Nenhuma DLL importada ainda.')
            else
              ...List.generate(_imported.length, (index) {
                final entry = _imported[index];
                return Padding(
                  padding: const EdgeInsets.only(bottom: 9),
                  child: Container(
                    padding: const EdgeInsets.all(13),
                    decoration: BoxDecoration(color: panel, borderRadius: BorderRadius.circular(14)),
                    child: Row(children: [
                      const Icon(Icons.extension_outlined, color: Colors.white, size: 22),
                      const SizedBox(width: 11),
                      Expanded(child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(entry['name']?.toString() ?? 'mod.dll',
                              maxLines: 1, overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                          const SizedBox(height: 4),
                          Text(_sizeLabel(entry['size']),
                              style: const TextStyle(color: Colors.white54, fontSize: 10)),
                        ],
                      )),
                      IconButton(
                        tooltip: 'Remover DLL',
                        onPressed: () => _removeDll(index),
                        icon: const Icon(Icons.delete_outline, color: Colors.white70),
                      ),
                    ]),
                  ),
                );
              }),
          ],
        ],
      ),
    );
  }

  Future<void> _setBuiltInSelected(String name, bool value) async {
    setState(() => _builtInSelected[name] = value);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(
      name == 'OnePlayer' ? 'usermods_builtin_oneplayer' : 'usermods_builtin_color',
      value,
    );
  }

  Widget _builtInModTile({
    required String name,
    required String description,
    required String detail,
    required IconData icon,
    required Color color,
  }) {
    final selected = _builtInSelected[name] ?? false;
    return Material(
      color: panel,
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: () => showModalBottomSheet<void>(
          context: context,
          isScrollControlled: true,
          backgroundColor: const Color(0xFF151515),
          shape: const RoundedRectangleBorder(
            borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
          ),
          builder: (sheetContext) => SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(22, 18, 22, 28),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Center(
                    child: Container(
                      width: 42, height: 4,
                      decoration: BoxDecoration(color: Colors.white24, borderRadius: BorderRadius.circular(4)),
                    ),
                  ),
                  const SizedBox(height: 22),
                  Row(children: [
                    Icon(icon, color: color, size: 30),
                    const SizedBox(width: 12),
                    Expanded(child: Text(name, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w900))),
                    Icon(selected ? Icons.bookmark_added : Icons.bookmark_add_outlined, color: selected ? color : Colors.white54),
                  ]),
                  const SizedBox(height: 10),
                  Text(description, style: const TextStyle(color: Colors.white70)),
                  const SizedBox(height: 12),
                  Text(detail, style: const TextStyle(color: Colors.white60, height: 1.45, fontSize: 12)),
                  const SizedBox(height: 18),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    value: selected,
                    activeColor: color,
                    title: const Text('Incluir na seleção do perfil'),
                    subtitle: const Text('Guarda sua escolha. A execução real será liberada quando o FusionCore estiver integrado.'),
                    onChanged: (value) {
                      _setBuiltInSelected(name, value);
                      Navigator.of(sheetContext).pop();
                    },
                  ),
                  const SizedBox(height: 8),
                  const InfoNote(
                    icon: Icons.info_outline_rounded,
                    text: 'Selecionar não significa que o mod já está rodando. O carregamento depende do ambiente virtual e da compatibilidade da DLL.',
                  ),
                ],
              ),
            ),
          ),
        ),
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: selected ? color.withValues(alpha: .55) : Colors.white.withValues(alpha: .07)),
          ),
          child: Row(children: [
            Container(
              width: 48, height: 48,
              decoration: BoxDecoration(color: color.withValues(alpha: .14), borderRadius: BorderRadius.circular(15)),
              child: Icon(icon, color: color, size: 25),
            ),
            const SizedBox(width: 13),
            Expanded(child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(name, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
                const SizedBox(height: 3),
                Text(description, style: const TextStyle(color: Colors.white60, fontSize: 11)),
                const SizedBox(height: 6),
                Text(selected ? 'Pré-selecionado • runtime pendente' : 'Toque para ver detalhes',
                  style: TextStyle(color: selected ? color : Colors.white54, fontSize: 9, fontWeight: FontWeight.w700)),
              ],
            )),
            const Icon(Icons.chevron_right_rounded, color: Colors.white38),
          ]),
        ),
      ),
    );
  }

  Widget _sectionButton(String label, int index) {
    final selected = _section == index;
    return TextButton(
      onPressed: () => setState(() => _section = index),
      style: TextButton.styleFrom(
        backgroundColor: selected ? Colors.white : Colors.transparent,
        foregroundColor: selected ? Colors.black : Colors.white70,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(11)),
        padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 5),
      ),
      child: Text(label, textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800)),
    );
  }
}

class ImportPage extends StatefulWidget {
  final List<String> importedFiles;
  final ValueChanged<String> onImported;

  const ImportPage({super.key, required this.importedFiles, required this.onImported});

  @override
  State<ImportPage> createState() => _ImportPageState();
}

class _ImportPageState extends State<ImportPage> {
  bool picking = false;

  Future<void> pickFile() async {
    setState(() => picking = true);
    try {
      final result = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['dll', 'zip', 'apk'],
      );
      if (!mounted) return;
      if (result.isNotEmpty) {
        final file = result.first;
        widget.onImported(file.name);
        final isDll = file.extension?.toLowerCase() == 'dll';
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(isDll
                ? 'DLL adicionada à lista. DLLs de Windows podem ser analisadas para compatibilidade.'
                : '${file.name} adicionado à lista de importações.'),
          ),
        );
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Não foi possível importar o arquivo: $error')),
        );
      }
    } finally {
      if (mounted) setState(() => picking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AppPage(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const PageTitle(title: 'Importar arquivos', subtitle: 'Adicione arquivos à sua lista.'),
          const SizedBox(height: 22),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(24),
            decoration: BoxDecoration(
              color: panel,
              borderRadius: BorderRadius.circular(22),
              border: Border.all(color: violet.withValues(alpha: .38)),
            ),
            child: Column(
              children: [
                Container(
                  width: 66,
                  height: 66,
                  decoration: BoxDecoration(
                    color: violet.withValues(alpha: .15),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: const Icon(Icons.file_upload_outlined, color: violet, size: 32),
                ),
                const SizedBox(height: 16),
                const Text('Escolha um arquivo', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800)),
                const SizedBox(height: 7),
                Text('Formatos aceitos nesta versão: DLL, ZIP e APK',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Colors.white.withValues(alpha: .58), fontSize: 12)),
                const SizedBox(height: 18),
                FilledButton.icon(
                  onPressed: picking ? null : pickFile,
                  icon: picking
                      ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.folder_open_rounded),
                  label: Text(picking ? 'Abrindo...' : 'Selecionar arquivo'),
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),
          const InfoNote(
            icon: Icons.warning_amber_rounded,
            text: 'Importar não significa executar. DLLs são arquivos de Windows e precisam de um runtime Windows compatível antes de serem carregadas.',
          ),
          const SizedBox(height: 25),
          const SectionHeading(title: 'Importações recentes'),
          const SizedBox(height: 12),
          if (widget.importedFiles.isEmpty)
            const EmptyState(icon: Icons.inbox_outlined, text: 'Nenhum arquivo importado ainda.')
          else
            ...widget.importedFiles.map((name) => Padding(
                  padding: const EdgeInsets.only(bottom: 9),
                  child: FileRow(name: name),
                )),
        ],
      ),
    );
  }
}

class OptimizationPage extends StatefulWidget {
  const OptimizationPage({super.key});

  @override
  State<OptimizationPage> createState() => _OptimizationPageState();
}

class _OptimizationPageState extends State<OptimizationPage> {
  static const _graphicsKey = 'usermods_graphics_profile';
  static const _fpsKey = 'usermods_fps_target';
  static const _reducedUiKey = 'usermods_reduce_ui_animations';
  static const _backgroundKey = 'usermods_limit_background_refresh';
  String _graphics = 'default';
  int _fps = 60;
  bool _reducedUiAnimations = false;
  bool _limitBackgroundRefresh = true;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _loadSettings();
  }

  Future<void> _loadSettings() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    setState(() {
      final graphics = prefs.getString(_graphicsKey) ?? 'default';
      _graphics = const ['default', 'fast', 'beautiful'].contains(graphics) ? graphics : 'default';
      final fps = prefs.getInt(_fpsKey) ?? 60;
      _fps = const [60, 90, 120, 0].contains(fps) ? fps : 60;
      _reducedUiAnimations = prefs.getBool(_reducedUiKey) ?? false;
      _limitBackgroundRefresh = prefs.getBool(_backgroundKey) ?? true;
      _loading = false;
    });
  }

  Future<void> _saveString(String key, String value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(key, value);
  }

  Future<void> _saveInt(String key, int value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(key, value);
  }

  Future<void> _saveBool(String key, bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(key, value);
  }

  Widget _graphicsOption(String value, String title, String subtitle, IconData icon) {
    final selected = _graphics == value;
    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: () async {
        setState(() => _graphics = value);
        await _saveString(_graphicsKey, value);
      },
      child: Container(
        margin: const EdgeInsets.only(bottom: 9),
        padding: const EdgeInsets.all(13),
        decoration: BoxDecoration(
          color: selected ? Colors.white.withValues(alpha: .10) : panel,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: selected ? Colors.white70 : Colors.white12),
        ),
        child: Row(children: [
          Icon(icon, color: selected ? Colors.white : Colors.white54, size: 22),
          const SizedBox(width: 12),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13)),
            const SizedBox(height: 3),
            Text(subtitle, style: const TextStyle(color: Colors.white54, fontSize: 10)),
          ])),
          Icon(selected ? Icons.radio_button_checked : Icons.radio_button_off,
              color: selected ? Colors.white : Colors.white38, size: 20),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AppPage(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const PageTitle(title: 'Optimization', subtitle: 'Perfis gráficos e preferências de desempenho.'),
          const SizedBox(height: 18),
          if (_loading)
            const Center(child: Padding(
              padding: EdgeInsets.all(28),
              child: CircularProgressIndicator(color: Colors.white),
            ))
          else ...[
            const SectionHeading(title: 'Qualidade gráfica'),
            const SizedBox(height: 10),
            _graphicsOption('default', 'Gráficos Desligados', 'Usa os gráficos padrões do Among Us, sem forçar alterações.', Icons.tune),
            _graphicsOption('fast', 'Gráficos Rápidos', 'Perfil de prioridade para desempenho e menor carga gráfica.', Icons.speed_rounded),
            _graphicsOption('beautiful', 'Gráficos Bonitos', 'Perfil de prioridade para qualidade visual.', Icons.auto_awesome),
            const SizedBox(height: 14),
            const SectionHeading(title: 'FPS Unlocker'),
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.all(15),
              decoration: BoxDecoration(color: panel, borderRadius: BorderRadius.circular(16)),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Text('Limite desejado de FPS', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
                const SizedBox(height: 10),
                Wrap(spacing: 8, runSpacing: 8, children: [
                  for (final option in const [60, 90, 120, 0])
                    ChoiceChip(
                      label: Text(option == 0 ? 'Ilimitado' : '$option FPS'),
                      selected: _fps == option,
                      onSelected: (_) async {
                        setState(() => _fps = option);
                        await _saveInt(_fpsKey, option);
                      },
                      selectedColor: Colors.white,
                      labelStyle: TextStyle(
                        color: _fps == option ? Colors.black : Colors.white,
                        fontWeight: FontWeight.w700,
                      ),
                      backgroundColor: panelLight,
                      side: BorderSide(color: _fps == option ? Colors.white : Colors.white24),
                    ),
                ]),
                const SizedBox(height: 9),
                const Text(
                  'A preferência fica salva. O desbloqueio efetivo dentro do Among Us exige integração com o runtime do jogo e suporte da tela/aparelho.',
                  style: TextStyle(color: Colors.white54, fontSize: 10, height: 1.4),
                ),
              ]),
            ),
            const SizedBox(height: 16),
            const SectionHeading(title: 'Otimizações do UserMods'),
            const SizedBox(height: 5),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              activeColor: Colors.white,
              title: const Text('Reduzir animações do aplicativo', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
              subtitle: const Text('Diminui efeitos visuais na interface do UserMods.', style: TextStyle(color: Colors.white54, fontSize: 10)),
              value: _reducedUiAnimations,
              onChanged: (value) async {
                setState(() => _reducedUiAnimations = value);
                await _saveBool(_reducedUiKey, value);
              },
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              activeColor: Colors.white,
              title: const Text('Limitar atualizações em segundo plano', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
              subtitle: const Text('Salva a preferência para reduzir tarefas automáticas do launcher.', style: TextStyle(color: Colors.white54, fontSize: 10)),
              value: _limitBackgroundRefresh,
              onChanged: (value) async {
                setState(() => _limitBackgroundRefresh = value);
                await _saveBool(_backgroundKey, value);
              },
            ),
            const SizedBox(height: 12),
            const InfoNote(
              icon: Icons.info_outline_rounded,
              text: 'Os perfis e o limite de FPS já podem ser escolhidos e ficam salvos no UserMods. Eles ainda não alteram o renderizador do Among Us: isso requer hooks compatíveis no FusionCore/IL2CPP. Não vou apresentar uma opção visual como se o FPS já estivesse desbloqueado.',
            ),
          ],
        ],
      ),
    );
  }
}

class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    return AppPage(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: const [
          PageTitle(title: 'Configurações', subtitle: 'Informações e preferências do UserMods.'),
          SizedBox(height: 22),
          SettingsTile(icon: Icons.info_outline_rounded, title: 'Sobre o UserMods', subtitle: 'Versão 1.0.0 • Windows • edição desktop'),
          SettingsTile(icon: Icons.palette_outlined, title: 'Aparência', subtitle: 'Tema escuro'),
          SettingsTile(icon: Icons.system_update_alt_rounded, title: 'Atualizações', subtitle: 'Sistema de atualização em desenvolvimento'),
          SizedBox(height: 18),
          InfoNote(icon: Icons.favorite_border_rounded, text: 'Criado por EoUser. Mais mods e recursos chegarão em futuras atualizações.'),
        ],
      ),
    );
  }
}

class AppPage extends StatelessWidget {
  final Widget child;
  const AppPage({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 28),
      child: DefaultTextStyle.merge(
        style: const TextStyle(
          color: Colors.white,
          decoration: TextDecoration.none,
          decorationColor: Colors.transparent,
        ),
        child: child,
      ),
    );
  }
}

class BrandHeader extends StatelessWidget {
  const BrandHeader({super.key});

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Container(
          width: 43,
          height: 43,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            gradient: const LinearGradient(colors: [Color(0xFFFFFFFF), Color(0xFF777777)]),
          ),
          child: const Icon(Icons.extension_rounded, color: Colors.black, size: 24),
        ),
        const SizedBox(width: 12),
        const Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('UserMods', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 20, letterSpacing: -.4)),
            Text('MODS • TOOLS • MORE', style: TextStyle(fontSize: 9, letterSpacing: 1.35, color: Colors.white54, fontWeight: FontWeight.w700)),
          ],
        ),
        const Spacer(),
        IconButton(
          tooltip: 'Meu perfil',
          onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const ProfilePage())),
          icon: const Icon(Icons.account_circle_rounded, color: Colors.white, size: 29),
        ),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
          decoration: BoxDecoration(color: panel, borderRadius: BorderRadius.circular(30)),
          child: const Row(children: [
            Icon(Icons.circle, color: cyan, size: 7),
            SizedBox(width: 6),
            Text('v1.0.0', style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700)),
          ]),
        ),
      ],
    );
  }
}

class PageTitle extends StatelessWidget {
  final String title;
  final String subtitle;
  const PageTitle({super.key, required this.title, required this.subtitle});

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const BrandHeader(),
          const SizedBox(height: 27),
          Text(title, style: const TextStyle(fontSize: 27, fontWeight: FontWeight.w900, letterSpacing: -.6)),
          const SizedBox(height: 5),
          Text(subtitle, style: TextStyle(color: Colors.white.withValues(alpha: .55), fontSize: 13)),
        ],
      );
}

class SectionHeading extends StatelessWidget {
  final String title;
  final String? action;
  const SectionHeading({super.key, required this.title, this.action});

  @override
  Widget build(BuildContext context) => Row(
        children: [
          Text(title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
          const Spacer(),
          if (action != null) Text(action!, style: const TextStyle(color: cyan, fontSize: 11, fontWeight: FontWeight.w700)),
        ],
      );
}

class ModTile extends StatelessWidget {
  final String name;
  final String description;
  final String status;
  final IconData icon;
  final Color color;

  const ModTile({
    super.key,
    required this.name,
    required this.description,
    required this.icon,
    required this.color,
    required this.status,
  });

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: panel,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: Colors.white.withValues(alpha: .055)),
        ),
        child: Row(
          children: [
            Container(
              width: 48,
              height: 48,
              decoration: BoxDecoration(color: color.withValues(alpha: .14), borderRadius: BorderRadius.circular(15)),
              child: Icon(icon, color: color, size: 25),
            ),
            const SizedBox(width: 13),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(name, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
                  const SizedBox(height: 3),
                  Text(description, style: TextStyle(color: Colors.white.withValues(alpha: .58), fontSize: 11)),
                  const SizedBox(height: 6),
                  Text(status, style: TextStyle(color: color, fontSize: 9, fontWeight: FontWeight.w700)),
                ],
              ),
            ),
            const Icon(Icons.chevron_right_rounded, color: Colors.white38),
          ],
        ),
      );
}

class QuickTile extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  const QuickTile({super.key, required this.icon, required this.title, required this.subtitle});

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(15),
        decoration: BoxDecoration(color: panel, borderRadius: BorderRadius.circular(17)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(icon, color: cyan, size: 23),
          const SizedBox(height: 12),
          Text(title, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13)),
          const SizedBox(height: 3),
          Text(subtitle, style: TextStyle(color: Colors.white.withValues(alpha: .5), fontSize: 10)),
        ]),
      );
}

class InfoNote extends StatelessWidget {
  final IconData icon;
  final String text;
  const InfoNote({super.key, required this.icon, required this.text});

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(13),
        decoration: BoxDecoration(color: const Color(0xFF202020), borderRadius: BorderRadius.circular(15)),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(icon, color: cyan, size: 18),
          const SizedBox(width: 10),
          Expanded(child: Text(text, style: TextStyle(color: Colors.white.withValues(alpha: .7), fontSize: 11, height: 1.45))),
        ]),
      );
}

class EmptyState extends StatelessWidget {
  final IconData icon;
  final String text;
  const EmptyState({super.key, required this.icon, required this.text});

  @override
  Widget build(BuildContext context) => Container(
        width: double.infinity,
        padding: const EdgeInsets.all(24),
        decoration: BoxDecoration(color: panel, borderRadius: BorderRadius.circular(16)),
        child: Column(children: [
          Icon(icon, color: Colors.white38, size: 30),
          const SizedBox(height: 9),
          Text(text, style: const TextStyle(color: Colors.white54, fontSize: 12)),
        ]),
      );
}

class FileRow extends StatelessWidget {
  final String name;
  const FileRow({super.key, required this.name});

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(13),
        decoration: BoxDecoration(color: panel, borderRadius: BorderRadius.circular(14)),
        child: Row(children: [
          const Icon(Icons.insert_drive_file_outlined, color: violet),
          const SizedBox(width: 10),
          Expanded(child: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600))),
          const Icon(Icons.check_circle_outline, color: cyan, size: 18),
        ]),
      );
}

class SettingsTile extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  const SettingsTile({super.key, required this.icon, required this.title, required this.subtitle});

  @override
  Widget build(BuildContext context) => ListTile(
        contentPadding: const EdgeInsets.symmetric(vertical: 3),
        leading: Container(
          width: 42,
          height: 42,
          decoration: BoxDecoration(color: panelLight, borderRadius: BorderRadius.circular(13)),
          child: Icon(icon, color: cyan),
        ),
        title: Text(title, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
        subtitle: Text(subtitle, style: const TextStyle(fontSize: 11, color: Colors.white54)),
      );
}

class ProfilePage extends StatefulWidget {
  const ProfilePage({super.key});
  @override
  State<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends State<ProfilePage> {
  final _formKey = GlobalKey<FormState>();
  final _friendId = TextEditingController();
  final _channel = TextEditingController();
  final _channelUrl = TextEditingController();
  final _reason = TextEditingController();
  final _subscribers = TextEditingController();
  String _platform = 'YouTube';
  bool _sent = false;
  bool _submitting = false;

  @override
  void dispose() {
    _friendId.dispose();
    _channel.dispose();
    _channelUrl.dispose();
    _reason.dispose();
    _subscribers.dispose();
    super.dispose();
  }

  Future<void> _submitRequest() async {
    if (_submitting || !_formKey.currentState!.validate()) return;
    final user = Supabase.instance.client.auth.currentUser;
    if (user == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Entre na sua conta UserMods antes de enviar uma solicitação CC.')),
      );
      return;
    }
    final subscriberCount = int.tryParse(_subscribers.text.trim());
    if (subscriberCount == null || subscriberCount < 1000) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('A tag CC exige pelo menos 1.000 inscritos no YouTube.')));
      return;
    }
    setState(() => _submitting = true);
    try {
      await Supabase.instance.client.from('cc_requests').insert({
        'user_id': user.id,
        'friend_id': _friendId.text.trim(),
        'channel_name': _channel.text.trim(),
        'platform': _platform,
        'subscribers': subscriberCount,
        'channel_url': _channelUrl.text.trim(),
        'reason': _reason.text.trim(),
      });
      if (!mounted) return;
      setState(() => _sent = true);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Solicitação CC enviada para análise!')),
      );
    } on PostgrestException catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Não foi possível enviar: ${error.message}')),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Erro ao enviar solicitação: $error')),
      );
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AppPage(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const PageTitle(title: 'Perfil e verificação', subtitle: 'Identidade, selo e solicitações de criador.'),
          const SizedBox(height: 20),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const AccountPage())),
              icon: const Icon(Icons.account_circle_outlined),
              label: const Text('Conta Among Us / Login Starlight'),
              style: OutlinedButton.styleFrom(foregroundColor: Colors.white, side: const BorderSide(color: Colors.white38), padding: const EdgeInsets.symmetric(vertical: 13)),
            ),
          ),
          const SizedBox(height: 14),
          const SupabaseAccountPanel(),
          const SizedBox(height: 18),
          _creatorStatusCard(),
          const SizedBox(height: 18),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              color: const Color(0xFF111111),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: Colors.white.withValues(alpha: .12)),
            ),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Container(width: 42, height: 42, decoration: BoxDecoration(color: cyan.withValues(alpha: .12), borderRadius: BorderRadius.circular(13)), child: const Icon(Icons.video_camera_front_outlined, color: cyan)),
                const SizedBox(width: 11),
                const Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('Programa de Criadores', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 17)),
                  Text('Solicite a análise da sua tag CC', style: TextStyle(color: Colors.white54, fontSize: 11)),
                ])),
                Container(padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6), decoration: BoxDecoration(color: cyan.withValues(alpha: .12), borderRadius: BorderRadius.circular(20)), child: const Text('CC', style: TextStyle(color: cyan, fontSize: 10, fontWeight: FontWeight.w900))),
              ]),
              const SizedBox(height: 12),
              const Text('Informe os dados reais do seu canal. A solicitação será enviada para análise da equipe.', style: TextStyle(color: Colors.white60, fontSize: 12, height: 1.45)),
              const SizedBox(height: 16),
              Form(key: _formKey, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Text('IDENTIFICAÇÃO', style: TextStyle(color: Colors.white54, fontSize: 10, fontWeight: FontWeight.w800, letterSpacing: 1)),
                const SizedBox(height: 9),
                _profileField(controller: _friendId, label: 'Friend ID', hint: 'Seu Friend Code do Among Us', icon: Icons.tag_rounded),
                const SizedBox(height: 10),
                _profileField(controller: _channel, label: 'Nome do canal', hint: 'Como seu canal aparece no YouTube', icon: Icons.account_circle_outlined),
                const SizedBox(height: 16),
                const Text('DADOS DO CANAL', style: TextStyle(color: Colors.white54, fontSize: 10, fontWeight: FontWeight.w800, letterSpacing: 1)),
                const SizedBox(height: 9),
                LayoutBuilder(builder: (context, constraints) {
                  final wide = constraints.maxWidth > 520;
                  final platform = DropdownButtonFormField<String>(
                    value: _platform,
                    decoration: _fieldDecoration('Plataforma', Icons.video_library_outlined),
                    items: const ['YouTube'].map((p) => DropdownMenuItem(value: p, child: Text(p))).toList(),
                    onChanged: (value) => setState(() => _platform = value ?? 'YouTube'),
                  );
                  final subscribers = _profileField(controller: _subscribers, label: 'Inscritos', hint: 'Mínimo: 1.000', icon: Icons.people_alt_outlined, keyboardType: TextInputType.number);
                  if (wide) return Row(children: [Expanded(child: platform), const SizedBox(width: 10), Expanded(child: subscribers)]);
                  return Column(children: [platform, const SizedBox(height: 10), subscribers]);
                }),
                const SizedBox(height: 10),
                _profileField(controller: _channelUrl, label: 'Link do canal', hint: 'https://youtube.com/@seucanal', icon: Icons.link_rounded, keyboardType: TextInputType.url),
                const SizedBox(height: 16),
                const Text('SOBRE SEU CONTEÚDO', style: TextStyle(color: Colors.white54, fontSize: 10, fontWeight: FontWeight.w800, letterSpacing: 1)),
                const SizedBox(height: 9),
                _profileField(controller: _reason, label: 'Por que deseja a tag CC?', hint: 'Conte sobre seus vídeos, frequência e comunidade...', icon: Icons.edit_note_rounded, maxLines: 4),
                const SizedBox(height: 14),
                SizedBox(width: double.infinity, child: FilledButton.icon(
                  onPressed: (_sent || _submitting) ? null : _submitRequest,
                  icon: _submitting ? const SizedBox(width: 17, height: 17, child: CircularProgressIndicator(strokeWidth: 2)) : Icon(_sent ? Icons.check_circle_outline : Icons.send_rounded, size: 18),
                  label: Text(_submitting ? 'Enviando...' : _sent ? 'Solicitação enviada' : 'Enviar solicitação'),
                  style: FilledButton.styleFrom(backgroundColor: cyan, foregroundColor: Colors.black, padding: const EdgeInsets.symmetric(vertical: 15), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))),
                )),
                if (_sent) ...[
                  const SizedBox(height: 10),
                  const Text('Sua solicitação foi enviada e está aguardando análise.', style: TextStyle(color: Colors.greenAccent, fontSize: 11)),
                ],
              ])),
            ]),
          ),
          const SizedBox(height: 18),
          const InfoNote(icon: Icons.verified_user_outlined, text: 'O selo e as tags oficiais só podem ser concedidos pela equipe autorizada. O status da solicitação será controlado pelo servidor.'),
        ],
      ),
    );
  }

  Widget _creatorStatusCard() {
    final user = Supabase.instance.client.auth.currentUser;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: panel,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: Colors.white.withValues(alpha: .09)),
      ),
      child: Row(children: [
        Container(
          width: 46, height: 46,
          decoration: BoxDecoration(color: cyan.withValues(alpha: .12), borderRadius: BorderRadius.circular(14)),
          child: Icon(user == null ? Icons.person_outline_rounded : Icons.account_circle_rounded, color: cyan, size: 25),
        ),
        const SizedBox(width: 12),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(user == null ? 'Perfil não conectado' : 'Conta UserMods conectada',
            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13)),
          const SizedBox(height: 3),
          Text(user?.email ?? 'Entre na sua conta para solicitar a tag CC.',
            maxLines: 2, overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: Colors.white54, fontSize: 11)),
        ])),
        Icon(user == null ? Icons.lock_outline_rounded : Icons.check_circle_rounded,
          color: user == null ? Colors.white38 : Colors.greenAccent, size: 19),
      ]),
    );
  }

  Widget _profileField({required TextEditingController controller, required String label, required String hint, required IconData icon, TextInputType? keyboardType, int maxLines = 1}) {
    return TextFormField(
      controller: controller,
      keyboardType: keyboardType,
      maxLines: maxLines,
      style: const TextStyle(fontSize: 13),
      decoration: _fieldDecoration(label, icon).copyWith(hintText: hint),
      validator: (value) {
        final text = value?.trim() ?? '';
        if (text.isEmpty) return 'Preencha este campo.';
        if (controller == _subscribers && ((int.tryParse(text) ?? 0) < 1000)) return 'Informe pelo menos 1.000 inscritos.';
        if (controller == _reason && text.length < 10) return 'Explique um pouco mais (mínimo 10 caracteres).';
        if (controller == _channelUrl) {
          final uri = Uri.tryParse(text);
          final host = uri?.host.toLowerCase() ?? '';
          if (uri == null || uri.scheme != 'https' || !(host == 'youtube.com' || host.endsWith('.youtube.com') || host == 'youtu.be')) return 'Informe um link válido do YouTube.';
        }
        return null;
      },
    );
  }

  InputDecoration _fieldDecoration(String label, IconData icon) => InputDecoration(
    labelText: label,
    prefixIcon: Icon(icon, size: 19),
    filled: true,
    fillColor: panel,
    border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide(color: Colors.white.withValues(alpha: .08))),
    enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide(color: Colors.white.withValues(alpha: .08))),
    focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: const BorderSide(color: violet)),
  );
}

class VerifiedMark extends StatelessWidget {
  final Color color;
  const VerifiedMark({super.key, required this.color});
  @override
  Widget build(BuildContext context) => Icon(Icons.verified_rounded, color: color, size: 19);
}

class ProfileTag extends StatelessWidget {
  final String label;
  final Color first;
  final Color second;
  const ProfileTag({super.key, required this.label, required this.first, required this.second});
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
    decoration: BoxDecoration(color: second, border: Border.all(color: Colors.white24), borderRadius: BorderRadius.circular(6)),
    child: Text(label, style: const TextStyle(color: Colors.white, fontSize: 8, fontWeight: FontWeight.w900, letterSpacing: .5)),
  );
}
