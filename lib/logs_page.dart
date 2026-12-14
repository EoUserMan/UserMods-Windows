import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

class LogsPage extends StatefulWidget {
  const LogsPage({super.key});

  @override
  State<LogsPage> createState() => _LogsPageState();
}

class _LogsPageState extends State<LogsPage> {
  static const MethodChannel _logsChannel = MethodChannel('com.eouser.usermods/logs');
  static const int _maxSavedBytes = 1024 * 1024;

  bool _loading = true;
  bool _capturing = false;
  String _filter = 'Todas';
  List<File> _files = [];
  String? _selectedPath;
  String _contents = '';
  String _basePath = '';
  String _captureMessage = 'Preparando captura de diagnóstico...';
  File? _captureFile;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _captureAndSave(Directory support) async {
    if (_capturing) return;
    _capturing = true;
    try {
      final raw = await _logsChannel.invokeMethod<String>('readLogs');
      final text = (raw ?? '').trim();
      final dir = Directory('${support.path}/usermods/logs');
      await dir.create(recursive: true);
      final file = File('${dir.path}/diagnostico.log');
      final stamp = DateTime.now().toLocal().toIso8601String();
      final snapshot = '\n===== Captura UserMods: $stamp =====\n'
          '${text.isEmpty ? 'Nenhuma linha de log foi encontrada nesta captura.' : text}\n';
      await file.writeAsString(snapshot, mode: FileMode.append, flush: true);

      // Keep the authentication plugin's private log as its own selectable file.
      // The native collector embeds local files under a stable ARQUIVO header.
      final authHeader = RegExp(r'===== ARQUIVO: [^\n]*usermods-auth\.log[^\n]* =====\n');
      final authMatch = authHeader.firstMatch(text);
      if (authMatch != null) {
        final nextHeader = text.indexOf('\n===== ARQUIVO:', authMatch.end);
        final authContents = text.substring(
          authMatch.end,
          nextHeader >= 0 ? nextHeader : text.length,
        ).trim();
        if (authContents.isNotEmpty) {
          final authFile = File('${dir.path}/usermods-auth.log');
          await authFile.writeAsString(authContents + '\n', flush: true);
        }
      }

      if (await file.length() > _maxSavedBytes) {
        final all = await file.readAsString();
        final keep = all.length > 800000 ? all.substring(all.length - 800000) : all;
        await file.writeAsString(keep, flush: true);
      }
      _captureFile = file;
      _captureMessage = 'Captura salva em UserMods/logs/diagnostico.log';
    } on PlatformException catch (error) {
      _captureMessage = 'Falha ao capturar logs: ${error.message ?? error.code}';
    } on MissingPluginException {
      _captureMessage = 'A ponte nativa de logs não está disponível nesta versão do app.';
    } catch (error) {
      _captureMessage = 'Não foi possível salvar a captura: $error';
    } finally {
      _capturing = false;
    }
  }

  Future<void> _refresh() async {
    if (mounted) setState(() => _loading = true);
    try {
      final support = await getApplicationSupportDirectory();
      await _captureAndSave(support);
      final found = <File>[];
      final candidates = [
        Directory('${support.path}/usermods/logs'),
        Directory('${support.path}/eouserloader/logs'),
        Directory('${support.path}/virtual-environment/AmongUs/BepInEx'),
        Directory('${support.path}/virtual-environment/BepInEx'),
      ];
      for (final dir in candidates) {
        if (await dir.exists()) {
          await for (final entity in dir.list(recursive: true, followLinks: false)) {
            if (entity is File &&
                (entity.path.toLowerCase().endsWith('.log') ||
                    entity.path.toLowerCase().endsWith('.txt'))) {
              found.add(entity);
            }
          }
        }
      }
      final unique = <String, File>{for (final file in found) file.path: file};
      if (!mounted) return;
      final sorted = unique.values.toList()
        ..sort((a, b) => b.lastModifiedSync().compareTo(a.lastModifiedSync()));
      setState(() {
        _basePath = support.path;
        _files = sorted;
        _loading = false;
      });
      if (_selectedPath != null && _files.any((f) => f.path == _selectedPath)) {
        await _openFile(_files.firstWhere((f) => f.path == _selectedPath));
      } else if (_captureFile != null && _files.any((f) => f.path == _captureFile!.path)) {
        await _openFile(_files.firstWhere((f) => f.path == _captureFile!.path));
      } else {
        setState(() {
          _selectedPath = null;
          _contents = '';
        });
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          _loading = false;
          _contents = 'Falha ao procurar logs: $error';
        });
      }
    }
  }

  Future<void> _openFile(File file) async {
    try {
      final text = await file.readAsString();
      if (!mounted) return;
      setState(() {
        _selectedPath = file.path;
        _contents = text.length > 180000 ? text.substring(text.length - 180000) : text;
      });
    } catch (error) {
      if (mounted) setState(() => _contents = 'Não foi possível ler este arquivo: $error');
    }
  }

  Future<void> _copySelected() async {
    if (_contents.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: _contents));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Conteúdo do log copiado.')),
    );
  }

  Future<void> _clearLogs() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Redefinir todas as logs?'),
        content: const Text(
          'Isso apaga as capturas do UserMods, os arquivos .log/.txt do FusionCore/BepInEx encontrados nas pastas privadas e limpa o Logcat acessível. Essa ação não pode ser desfeita.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Redefinir'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      final resetResult = await _logsChannel.invokeMethod<dynamic>('clearLogs');
      final support = await getApplicationSupportDirectory();
      final file = File('${support.path}/usermods/logs/diagnostico.log');
      if (await file.exists()) await file.delete();
      if (!mounted) return;
      setState(() {
        _selectedPath = null;
        _contents = '';
        _captureFile = null;
      });
      final deleted = resetResult is Map ? (resetResult['deletedFiles'] ?? 0) : 0;
      final failed = resetResult is Map ? (resetResult['failedFiles'] ?? 0) : 0;
      if (mounted) {
        setState(() {
          _captureMessage = 'Logs redefinidos: $deleted arquivo(s) removido(s), $failed com falha. Toque em atualizar para iniciar uma captura limpa.';
        });
      }
      await _refreshFilesOnly();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Logs redefinidos. O próximo teste começará com uma captura limpa.')),
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Não foi possível limpar os logs: $error')),
        );
      }
    }
  }

  Future<void> _refreshFilesOnly() async {
    final support = await getApplicationSupportDirectory();
    final dir = Directory('${support.path}/usermods/logs');
    final files = <File>[];
    final candidates = [
      dir,
      Directory('${support.path}/eouserloader/logs'),
      Directory('${support.path}/virtual-environment/AmongUs/BepInEx'),
      Directory('${support.path}/virtual-environment/BepInEx'),
    ];
    for (final candidate in candidates) {
      if (!await candidate.exists()) continue;
      await for (final entity in candidate.list(recursive: true, followLinks: false)) {
        if (entity is File &&
            (entity.path.toLowerCase().endsWith('.log') ||
                entity.path.toLowerCase().endsWith('.txt'))) {
          files.add(entity);
        }
      }
    }
    if (mounted) setState(() => _files = files);
  }

  List<File> get _visibleFiles => _files.where((file) {
    final name = file.path.toLowerCase();
    if (_filter == 'BepInEx') return name.contains('bepinex');
    if (_filter == 'UserMods') {
      return name.contains('/usermods/') || name.contains('eouserloader');
    }
    return true;
  }).toList();

  @override
  Widget build(BuildContext context) {
    final visible = _visibleFiles;
    final selectedIsBep = _selectedPath?.toLowerCase().contains('bepinex') ?? false;
    return Scaffold(
      backgroundColor: const Color(0xFF080808),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 14, 18, 18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Logs do sistema', style: TextStyle(fontSize: 25, fontWeight: FontWeight.w900)),
                        SizedBox(height: 4),
                        Text('Captura detalhada do Logcat, FusionCore e BepInEx. Você pode redefinir tudo antes de testar.', style: TextStyle(color: Colors.white60, fontSize: 12)),
                      ],
                    ),
                  ),
                  IconButton(
                    onPressed: _loading ? null : _refresh,
                    tooltip: 'Capturar e atualizar',
                    icon: const Icon(Icons.refresh_rounded),
                  ),
                  IconButton(
                    onPressed: _contents.isEmpty ? null : _copySelected,
                    tooltip: 'Copiar log',
                    icon: const Icon(Icons.copy_rounded),
                  ),
                  IconButton(
                    onPressed: _loading ? null : _clearLogs,
                    tooltip: 'Redefinir logs',
                    icon: const Icon(Icons.delete_outline_rounded),
                  ),
                ],
              ),
              const SizedBox(height: 5),
              Text(_captureMessage, maxLines: 2, overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white54, fontSize: 10)),
              if (_files.where((f) => f.path.toLowerCase().contains('bepinex')).isEmpty)
                Container(
                  width: double.infinity,
                  margin: const EdgeInsets.only(top: 9),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: const Color(0xFF17130B),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: Colors.amber.withValues(alpha: .25)),
                  ),
                  child: const Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(Icons.info_outline, color: Colors.amber, size: 18),
                      SizedBox(width: 9),
                      Expanded(
                        child: Text(
                          'A captura reúne o logs do runtime Windows e os arquivos de runtime encontrados nos diretórios do UserMods. A leitura depende dos arquivos de log disponíveis no diretório do jogo.',
                          style: TextStyle(color: Colors.white70, fontSize: 11, height: 1.4),
                        ),
                      ),
                    ],
                  ),
                ),
              if (_basePath.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 7),
                  child: Text('Armazenamento: $_basePath', maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white30, fontSize: 9)),
                ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                children: [
                  for (final label in ['Todas', 'UserMods', 'BepInEx'])
                    ChoiceChip(
                      label: Text(label),
                      selected: _filter == label,
                      onSelected: (_) => setState(() => _filter = label),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              Expanded(
                child: _loading
                    ? const Center(child: CircularProgressIndicator())
                    : visible.isEmpty
                        ? const Center(child: Text('Nenhum arquivo de log encontrado.', style: TextStyle(color: Colors.white54)))
                        : LayoutBuilder(
                            builder: (context, constraints) {
                              final wide = constraints.maxWidth >= 720;
                              final list = _fileList(visible);
                              final viewer = _logViewer(selectedIsBep);
                              if (!wide) {
                                return Column(
                                  children: [
                                    SizedBox(height: 150, child: list),
                                    const SizedBox(height: 10),
                                    Expanded(child: viewer),
                                  ],
                                );
                              }
                              return Row(
                                children: [
                                  SizedBox(width: 270, child: list),
                                  const SizedBox(width: 12),
                                  Expanded(child: viewer),
                                ],
                              );
                            },
                          ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _fileList(List<File> files) => Container(
    decoration: BoxDecoration(
      color: const Color(0xFF111111),
      borderRadius: BorderRadius.circular(14),
      border: Border.all(color: Colors.white12),
    ),
    child: ListView.separated(
      itemCount: files.length,
      separatorBuilder: (_, __) => const Divider(height: 1, color: Colors.white10),
      itemBuilder: (context, index) {
        final file = files[index];
        final name = file.uri.pathSegments.isNotEmpty ? file.uri.pathSegments.last : file.path;
        final selected = file.path == _selectedPath;
        return ListTile(
          dense: true,
          selected: selected,
          selectedTileColor: Colors.white10,
          leading: Icon(file.path.toLowerCase().contains('bepinex') ? Icons.extension : Icons.article_outlined, size: 19),
          title: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700)),
          subtitle: Text(file.path.toLowerCase().contains('bepinex') ? 'BepInEx' : 'UserMods',
            style: const TextStyle(fontSize: 9, color: Colors.white54)),
          onTap: () => _openFile(file),
        );
      },
    ),
  );

  Widget _logViewer(bool isBep) => Container(
    width: double.infinity,
    decoration: BoxDecoration(
      color: const Color(0xFF050505),
      borderRadius: BorderRadius.circular(14),
      border: Border.all(color: Colors.white12),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
          child: Row(
            children: [
              Icon(isBep ? Icons.extension : Icons.terminal, size: 16, color: Colors.white70),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  _selectedPath?.split(Platform.pathSeparator).last ?? 'Visualizador de logs',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 11),
                ),
              ),
              IconButton(
                visualDensity: VisualDensity.compact,
                onPressed: _selectedPath == null ? null : () {
                  for (final file in _files) {
                    if (file.path == _selectedPath) {
                      _openFile(file);
                      break;
                    }
                  }
                },
                icon: const Icon(Icons.refresh, size: 16),
              ),
            ],
          ),
        ),
        const Divider(height: 1, color: Colors.white12),
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(12),
            child: SelectableText(
              _contents.isEmpty ? 'Selecione um arquivo para visualizar seu conteúdo.' : _contents,
              style: const TextStyle(fontFamily: 'monospace', fontSize: 10, height: 1.45, color: Color(0xFFD0D0D0)),
            ),
          ),
        ),
      ],
    ),
  );
}
