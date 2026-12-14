import 'dart:io';

import 'package:archive/archive.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

const int _maxZipBytes = 150 * 1024 * 1024;
const int _maxExpandedBytes = 450 * 1024 * 1024;
const int _maxSingleFileBytes = 128 * 1024 * 1024;
const int _maxEntries = 5000;

class BepInExInstallerPage extends StatefulWidget {
  const BepInExInstallerPage({super.key});

  @override
  State<BepInExInstallerPage> createState() => _BepInExInstallerPageState();
}

class _BepInExInstallerPageState extends State<BepInExInstallerPage> {
  bool busy = false;
  String status = 'Nenhum pacote selecionado.';
  String? packageName;
  String? preparedPath;
  List<String> checks = const [];
  static const MethodChannel _gameChannel = MethodChannel('com.eouser.usermods/amongus');
  String gameStatus = 'Among Us ainda não verificado.';
  String? gameVersion;
  bool gameInstalled = false;
  bool checkingGame = false;

  Future<void> checkAmongUs() async {
    setState(() => checkingGame = true);
    try {
      final result = await _gameChannel.invokeMapMethod<String, dynamic>('inspect');
      final installed = result?['installed'] == true;
      if (!mounted) return;
      setState(() {
        gameInstalled = installed;
        gameVersion = result?['versionName']?.toString();
        gameStatus = installed
            ? 'Among Us encontrado${gameVersion == null ? '' : ' • versão $gameVersion'}.'
            : 'Among Us oficial não está instalado neste dispositivo.';
      });
    } on PlatformException catch (error) {
      if (!mounted) return;
      setState(() => gameStatus = 'Não foi possível verificar o jogo: ${error.message}');
    } on MissingPluginException {
      if (!mounted) return;
      setState(() => gameStatus = 'O módulo nativo Windows ainda está em integração.');
    } finally {
      if (mounted) setState(() => checkingGame = false);
    }
  }

  Future<void> launchAmongUs() async {
    try {
      final launched = await _gameChannel.invokeMethod<bool>('launchBootstrap') ?? false;
      if (!mounted) return;
      setState(() => gameStatus = launched
          ? 'Solicitação de abertura enviada ao Windows.'
          : 'Não foi possível abrir o Among Us. Verifique se está instalado.');
    } on PlatformException catch (error) {
      if (!mounted) return;
      setState(() => gameStatus = 'Falha ao abrir o jogo: ${error.message}');
    } on MissingPluginException {
      if (!mounted) return;
      setState(() => gameStatus = 'O módulo nativo Windows ainda está em integração.');
    }
  }

  Future<void> selectAndPrepare() async {
    if (busy) return;
    setState(() {
      busy = true;
      status = 'Selecione o pacote BepInEx...';
      checks = const [];
      preparedPath = null;
    });

    Directory? temporary;
    try {
      final result = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['zip'],
      );
      if (!mounted) return;
      if (result.isEmpty) {
        setState(() => status = 'Seleção cancelada.');
        return;
      }

      final picked = result.single;
      final zipPath = picked.path;
      if (zipPath == null || zipPath.isEmpty) {
        throw const FormatException('Não foi possível acessar o arquivo selecionado.');
      }
      final zip = File(zipPath);
      final zipSize = await zip.length();
      if (zipSize == 0 || zipSize > _maxZipBytes) {
        throw const FormatException('O ZIP está vazio ou excede o limite de 150 MB.');
      }

      setState(() {
        packageName = picked.name;
        status = 'Verificando e extraindo em segundo plano...';
      });

      final support = await getApplicationSupportDirectory();
      final root = Directory('${support.path}/eouserloader');
      await root.create(recursive: true);
      temporary = Directory('${root.path}/BepInEx.staging.tmp');
      if (await temporary.exists()) {
        await temporary.delete(recursive: true);
      }
      await temporary.create(recursive: true);

      // Descompressão fora da thread da interface para evitar congelamentos.
      final report = await compute(_extractAndValidateZip, <String, String>{
        'zipPath': zipPath,
        'outputPath': temporary.path,
      });

      final foundConfig = report['config'] == true;
      final foundInterop = report['interop'] == true;
      final foundPlugins = report['plugins'] == true;
      final foundNative = report['native'] == true;
      final foundCore = report['core'] == true;
      final lines = <String>[
        '${foundConfig ? 'OK' : 'Ausente'} • Configuração BepInEx.cfg',
        '${foundCore ? 'OK' : 'Ausente'} • Core BepInEx',
        '${foundInterop ? 'OK' : 'Ausente'} • Assemblies de interop',
        '${foundPlugins ? 'OK' : 'Ausente'} • Diretório de plugins',
        '${foundNative ? 'OK' : 'Ausente'} • Bibliotecas nativas .so',
        'OK • ${report['fileCount']} arquivos extraídos',
        'OK • ${report['expandedBytes']} bytes descompactados',
      ];
      final isValid = foundConfig && foundInterop && foundCore;

      if (!mounted) return;
      setState(() {
        checks = lines;
        status = isValid
            ? 'Pacote validado. Finalizando instalação segura...'
            : 'Pacote incompleto: faltam componentes essenciais do BepInEx.';
      });
      if (!isValid) {
        await temporary.delete(recursive: true);
        temporary = null;
        return;
      }

      // Troca atômica: mantém a versão anterior até a nova cópia estar completa.
      final destination = Directory('${root.path}/BepInEx');
      final backup = Directory('${root.path}/BepInEx.backup');
      if (await backup.exists()) await backup.delete(recursive: true);
      var movedOld = false;
      try {
        if (await destination.exists()) {
          await destination.rename(backup.path);
          movedOld = true;
        }
        await temporary.rename(destination.path);
        temporary = null;
        if (await backup.exists()) await backup.delete(recursive: true);
      } catch (_) {
        if (movedOld && !await destination.exists() && await backup.exists()) {
          await backup.rename(destination.path);
        }
        rethrow;
      }

      if (!mounted) return;
      setState(() {
        preparedPath = destination.path;
        status = 'Arquivos BepInEx preparados e verificados no armazenamento privado do UserMods.';
      });
    } catch (error, stackTrace) {
      await _appendInstallerLog(error, stackTrace);
      if (!mounted) return;
      setState(() => status = 'Falha segura: $error. O detalhe foi salvo no log do EoUserLoader.');
    } finally {
      if (temporary != null && await temporary.exists()) {
        try {
          await temporary.delete(recursive: true);
        } catch (_) {
          // A próxima execução remove a pasta temporária abandonada.
        }
      }
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    const accent = Color(0xFF42D9CE);
    return Scaffold(
      backgroundColor: const Color(0xFF090D18),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 30),
          children: [
            Row(children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(14),
                  gradient: const LinearGradient(colors: [Color(0xFF8B6CFF), accent]),
                ),
                child: const Icon(Icons.build_circle_outlined, color: Colors.white),
              ),
              const SizedBox(width: 12),
              const Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('EoUserLoader', style: TextStyle(fontSize: 21, fontWeight: FontWeight.w900)),
                Text('Instalador BepInEx • Windows', style: TextStyle(color: Colors.white54, fontSize: 11)),
              ])),
              const Icon(Icons.android, color: accent, size: 27),
            ]),
            const SizedBox(height: 24),
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(color: const Color(0xFF141B2B), borderRadius: BorderRadius.circular(18)),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Text('Among Us instalado', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
                const SizedBox(height: 7),
                Text(gameStatus, style: const TextStyle(color: Colors.white70, fontSize: 12)),
                const SizedBox(height: 12),
                Row(children: [
                  Expanded(child: OutlinedButton.icon(
                    onPressed: checkingGame ? null : checkAmongUs,
                    icon: checkingGame ? const SizedBox(width: 15, height: 15, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.search),
                    label: const Text('Verificar'),
                  )),
                  const SizedBox(width: 9),
                  Expanded(child: FilledButton.icon(
                    onPressed: gameInstalled ? launchAmongUs : null,
                    icon: const Icon(Icons.play_arrow_rounded),
                    label: const Text('Abrir jogo'),
                    style: FilledButton.styleFrom(backgroundColor: const Color(0xFF42D9CE), foregroundColor: const Color(0xFF07151A)),
                  )),
                ]),
                const SizedBox(height: 6),
                const Text('O UserMods abre a instalação oficial existente. Não cria uma cópia independente nem instala um APK de terceiros.', style: TextStyle(color: Colors.white54, fontSize: 10, height: 1.4)),
              ]),
            ),
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                color: const Color(0xFF141B2B),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: const Color(0xFF8B6CFF).withValues(alpha: .35)),
              ),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Text('Preparar pacote BepInEx', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                const SizedBox(height: 8),
                const Text(
                  'Valida os componentes, extrai em segundo plano e só substitui a instalação anterior depois de verificar a nova cópia.',
                  style: TextStyle(color: Colors.white70, height: 1.45, fontSize: 12),
                ),
                const SizedBox(height: 16),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed: busy ? null : selectAndPrepare,
                    icon: busy
                        ? const SizedBox(width: 17, height: 17, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Icons.folder_zip_outlined),
                    label: Text(busy ? 'Preparando com segurança...' : 'Selecionar ZIP do BepInEx'),
                    style: FilledButton.styleFrom(
                      backgroundColor: const Color(0xFF8B6CFF),
                      padding: const EdgeInsets.symmetric(vertical: 14),
                    ),
                  ),
                ),
              ]),
            ),
            const SizedBox(height: 18),
            _StatusCard(status: status, success: preparedPath != null, busy: busy),
            if (packageName != null) ...[
              const SizedBox(height: 14),
              _InfoCard(title: 'Arquivo selecionado', value: packageName!),
            ],
            if (checks.isNotEmpty) ...[
              const SizedBox(height: 18),
              const Text('Verificação do pacote', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
              const SizedBox(height: 9),
              ...checks.map((line) => Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(children: [
                  Icon(line.startsWith('OK') ? Icons.check_circle : Icons.error_outline,
                      color: line.startsWith('OK') ? accent : Colors.orangeAccent, size: 18),
                  const SizedBox(width: 9),
                  Expanded(child: Text(line, style: const TextStyle(fontSize: 12, color: Colors.white70))),
                ]),
              )),
            ],
            if (preparedPath != null) ...[
              const SizedBox(height: 12),
              _InfoCard(title: 'Arquivos preparados em', value: preparedPath!),
            ],
            const SizedBox(height: 18),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: const Color(0xFF332719).withValues(alpha: .65),
                borderRadius: BorderRadius.circular(15),
                border: Border.all(color: Colors.orangeAccent.withValues(alpha: .25)),
              ),
              child: const Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Icon(Icons.info_outline, color: Colors.orangeAccent, size: 19),
                SizedBox(width: 10),
                Expanded(child: Text(
                  'Esta etapa prepara os arquivos no espaço privado do UserMods. Ainda não instala o BepInEx dentro do processo do Among Us nem carrega DLLs no jogo. Para isso falta o bootstrap nativo ARM64 específico e compatível com a versão instalada.',
                  style: TextStyle(color: Colors.white70, fontSize: 11, height: 1.45),
                )),
              ]),
            ),
          ],
        ),
      ),
    );
  }
}

// Executada em isolate: limita tamanho, quantidade de arquivos e caminhos ZIP.
Future<Map<String, Object>> _extractAndValidateZip(Map<String, String> args) async {
  final zipBytes = await File(args['zipPath']!).readAsBytes();
  final archive = ZipDecoder().decodeBytes(zipBytes);
  if (archive.length > _maxEntries) {
    throw const FormatException('O ZIP contém arquivos demais.');
  }

  final outputRoot = Directory(args['outputPath']!);
  var expanded = 0;
  var count = 0;
  var config = false;
  var interop = false;
  var plugins = false;
  var native = false;
  var core = false;

  for (final entry in archive) {
    if (!entry.isFile) continue;
    final name = entry.name.replaceAll('\\\\', '/');
    final parts = name.split('/');
    if (name.startsWith('/') ||
        name.contains(':') ||
        name.contains(String.fromCharCode(0)) ||
        parts.any((part) => part == '..' || part == '.')) {
      throw const FormatException('O ZIP contém um caminho inseguro.');
    }
    final marker = name.indexOf('BepInEx/');
    if (marker < 0) continue;
    final relative = name.substring(marker + 'BepInEx/'.length);
    if (relative.isEmpty) continue;

    final data = entry.content;
    if (data is! List<int>) {
      throw const FormatException('Um arquivo do pacote não pôde ser lido.');
    }
    if (data.length > _maxSingleFileBytes) {
      throw const FormatException('Um arquivo individual excede 128 MB.');
    }
    expanded += data.length;
    if (expanded > _maxExpandedBytes) {
      throw const FormatException('O conteúdo descompactado excede 450 MB.');
    }

    final target = File('${outputRoot.path}/$relative');
    await target.parent.create(recursive: true);
    await target.writeAsBytes(data, flush: false);
    count++;

    final lower = relative.toLowerCase();
    if (lower == 'config/bepinex.cfg') config = true;
    if (lower.startsWith('interop/') && lower.endsWith('.dll')) interop = true;
    if (lower.startsWith('plugins/')) plugins = true;
    if (lower.endsWith('.so')) native = true;
    if (lower == 'core/bepinex.core.dll' || lower == 'core/bepinex.dll') core = true;
  }

  return <String, Object>{
    'config': config,
    'interop': interop,
    'plugins': plugins,
    'native': native,
    'core': core,
    'fileCount': count,
    'expandedBytes': expanded,
  };
}

class _StatusCard extends StatelessWidget {
  final String status;
  final bool success;
  final bool busy;
  const _StatusCard({required this.status, required this.success, required this.busy});

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(color: const Color(0xFF141B2B), borderRadius: BorderRadius.circular(15)),
    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Icon(success ? Icons.check_circle : busy ? Icons.sync : Icons.info_outline,
        color: success ? const Color(0xFF42D9CE) : Colors.white54, size: 20),
      const SizedBox(width: 10),
      Expanded(child: Text(status, style: const TextStyle(fontSize: 12, height: 1.4, color: Colors.white70))),
    ]),
  );
}

class _InfoCard extends StatelessWidget {
  final String title;
  final String value;
  const _InfoCard({required this.title, required this.value});

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(13),
    decoration: BoxDecoration(color: const Color(0xFF141B2B), borderRadius: BorderRadius.circular(13)),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(title, style: const TextStyle(color: Colors.white54, fontSize: 10, fontWeight: FontWeight.w700)),
      const SizedBox(height: 5),
      SelectableText(value, style: const TextStyle(fontSize: 11, color: Colors.white70)),
    ]),
  );
}


Future<void> _appendInstallerLog(Object error, StackTrace stackTrace) async {
  try {
    final support = await getApplicationSupportDirectory();
    final directory = Directory('${support.path}/eouserloader/logs');
    await directory.create(recursive: true);
    final file = File('${directory.path}/installer.log');
    final timestamp = DateTime.now().toIso8601String();
    await file.writeAsString(
      '[$timestamp] INSTALLER ERROR\\n$error\\n$stackTrace\\n\\n',
      mode: FileMode.append,
      flush: true,
    );
  } catch (_) {
    // A falha do próprio logger nunca deve derrubar a tela do instalador.
  }
}
