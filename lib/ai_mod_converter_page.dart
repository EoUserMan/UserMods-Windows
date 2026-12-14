import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

import 'package:flutter/material.dart';
import 'package:file_picker/file_picker.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';
import 'dll_inspector.dart';

class AiModConverterPage extends StatefulWidget {
  const AiModConverterPage({super.key});

  @override
  State<AiModConverterPage> createState() => _AiModConverterPageState();
}

class _AiModConverterPageState extends State<AiModConverterPage> {
  final _nameController = TextEditingController();
  final _sourceController = TextEditingController();
  final _dependenciesController = TextEditingController();
  bool _loading = false;
  String? _analysis;
  String? _error;
  String? _model;
  DllInspection? _dllInspection;
  String? _dllImportError;
  bool _dllPicking = false;
  bool _decompiling = false;
  Uint8List? _dllBytes;
  String? _dllFileName;
  String? _decompileError;
  String? _decompileSaved;
  String? _compileResult;

  @override
  void dispose() {
    _nameController.dispose();
    _sourceController.dispose();
    _dependenciesController.dispose();
    super.dispose();
  }

  Future<void> _pickAndInspectDll() async {
    if (_dllPicking) return;
    setState(() {
      _dllPicking = true;
      _dllImportError = null;
      _dllInspection = null;
      _dllBytes = null;
      _dllFileName = null;
      _decompileError = null;
      _decompileSaved = null;
      _compileResult = null;
    });
    try {
      final file = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: ['dll'],
      );
      if (file == null) return;
      final bytes = await file.readAsBytes();
      if (bytes.isEmpty) {
        throw Exception('Não foi possível ler os bytes da DLL selecionada.');
      }
      if (bytes.length > 32 * 1024 * 1024) {
        throw Exception('A DLL excede o limite local de 32 MB.');
      }
      final inspection = DllInspection.inspect(file.name, bytes);
      if (!mounted) return;
      setState(() {
        _dllInspection = inspection;
        _dllBytes = bytes;
        _dllFileName = file.name;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => _dllImportError =
          error.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _dllPicking = false);
    }
  }

  Future<void> _decompileDll() async {
    final bytes = _dllBytes;
    final fileName = _dllFileName;
    final client = Supabase.instance.client;
    final session = client.auth.currentSession;
    if (session == null) {
      setState(() => _decompileError = 'Entre na sua conta UserMods antes de descompilar.');
      return;
    }
    if (bytes == null || fileName == null || _dllInspection?.isManaged != true) {
      setState(() => _decompileError = 'Selecione uma DLL .NET válida antes de continuar.');
      return;
    }

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('WARN: DLL para Windows'),
        content: const Text(
          'A DLL será enviada ao ILSpy para extrair o código C#. '
          'Em seguida, a IA OpenAI analisará automaticamente os arquivos extraídos '
          'para identificar as adaptações necessárias para Windows. Deseja continuar?',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Continuar com ILSpy + IA')),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() {
      _decompiling = true;
      _decompileError = null;
      _decompileSaved = null;
      _compileResult = null;
      _analysis = null;
      _model = null;
      _error = null;
    });

    try {
      // Step 1: decompile the uploaded managed DLL on the private ILSpy worker.
      final request = http.MultipartRequest(
        'POST',
        Uri.parse('https://hgfegckrukgzrlluoqnp.supabase.co/functions/v1/ai-mod-decompile'),
      );
      request.headers.addAll({
        'Authorization': 'Bearer ${session.accessToken}',
        'apikey': 'sb_publishable_gM_qdg5qgwjJ1UzBZ-ghrA_l-OCBhjX',
      });
      request.files.add(http.MultipartFile.fromBytes('dll', bytes, filename: fileName));

      final streamed = await request.send().timeout(const Duration(seconds: 165));
      final response = await http.Response.fromStream(streamed);
      if (response.statusCode != 200) {
        var message = 'O servidor retornou HTTP ${response.statusCode}.';
        try {
          final body = jsonDecode(response.body);
          if (body is Map) {
            message = body['error']?.toString() ??
                body['detail']?.toString() ?? message;
            if (body['status'] != null) {
              message = '$message (worker HTTP ${body['status']})';
            }
          }
        } catch (_) {
          if (response.body.isNotEmpty) message = response.body;
        }
        throw Exception(message);
      }
      if (response.bodyBytes.isEmpty) {
        throw Exception('O descompilador retornou um ZIP vazio.');
      }

      final baseName = fileName.toLowerCase().endsWith('.dll')
          ? fileName.substring(0, fileName.length - 4)
          : fileName;
      final saved = await FilePicker.saveFile(
        dialogTitle: 'Salvar código-fonte descompilado',
        fileName: '${baseName}_decompiled-source.zip',
        bytes: response.bodyBytes,
        mimeType: 'application/zip',
      );
      if (!mounted) return;
      setState(() => _decompileSaved = saved == null
          ? 'Descompilação concluída; salvamento do ZIP cancelado.'
          : 'Código-fonte descompilado salvo em ZIP.');

      // Step 2: extract C# files locally and send source (never the DLL) to the AI function.
      final archive = ZipDecoder().decodeBytes(response.bodyBytes);
      final sourceFiles = archive.files
          .where((entry) => entry.isFile && entry.name.toLowerCase().endsWith('.cs'))
          .toList();
      if (sourceFiles.isEmpty) {
        throw Exception('O ILSpy não encontrou arquivos C# no ZIP para a IA analisar.');
      }

      final sourceBuffer = StringBuffer();
      for (final entry in sourceFiles) {
        final raw = entry.content;
        if (raw is! List<int>) continue;
        final remaining = 60000 - sourceBuffer.length;
        if (remaining <= 0) break;
        final text = utf8.decode(raw, allowMalformed: true);
        sourceBuffer
          ..writeln('// FILE: ${entry.name}')
          ..writeln(text.length <= remaining ? text : text.substring(0, remaining));
      }
      final extractedSource = sourceBuffer.toString().trim();
      if (extractedSource.isEmpty) {
        throw Exception('Os arquivos C# extraídos estavam vazios.');
      }

      final modName = _nameController.text.trim().isEmpty
          ? baseName
          : _nameController.text.trim();
      final dependencies = _dependenciesController.text
          .split(',')
          .map((item) => item.trim())
          .where((item) => item.isNotEmpty)
          .toList();
      final aiResponse = await client.functions.invoke(
        'ai-mod-analyze',
        body: {
          'mod_name': modName,
          'source_code': extractedSource,
          'dependencies': dependencies,
          'target_runtime': 'Windows x64 + FusionCore/BepInEx + Among Us',
        },
        headers: {'Authorization': 'Bearer ${session.accessToken}'},
      );
      final data = aiResponse.data;
      if (aiResponse.status < 200 || aiResponse.status >= 300) {
        final message = data is Map ? data['error']?.toString() : null;
        throw Exception(message ?? 'A função de IA retornou HTTP ${aiResponse.status}.');
      }
      if (data is! Map || data['success'] != true || data['analysis'] == null) {
        throw Exception('A resposta da IA veio em um formato inesperado.');
      }

      if (!mounted) return;
      setState(() {
        _analysis = data['analysis'].toString();
        _model = data['model']?.toString();
        _decompileSaved = '${_decompileSaved ?? ''} IA analisou ${sourceFiles.length} arquivo(s) C# extraído(s).';
        _compileResult = 'IA está adaptando o código para Windows x64...';
      });

      // Step 3: ask the AI for adapted C# source (not just a report).
      final conversionResponse = await client.functions.invoke(
        'ai-mod-analyze',
        body: {
          'mode': 'convert',
          'mod_name': modName,
          'source_code': extractedSource,
          'dependencies': dependencies,
          'target_runtime': 'Windows x64 + FusionCore/BepInEx + Among Us; netstandard2.1',
        },
        headers: {'Authorization': 'Bearer ${session.accessToken}'},
      );
      final conversion = conversionResponse.data;
      if (conversionResponse.status < 200 || conversionResponse.status >= 300 ||
          conversion is! Map || conversion['success'] != true ||
          conversion['converted_source'] == null) {
        final reason = conversion is Map ? conversion['error']?.toString() : null;
        throw Exception(reason ?? 'A IA não conseguiu gerar o código adaptado.');
      }
      final convertedSource = conversion['converted_source'].toString().trim();
      if (convertedSource.isEmpty) throw Exception('A IA retornou código adaptado vazio.');

      // Step 4: package the generated source and ask the isolated worker to compile it.
      final sourceArchive = Archive()
        ..addFile(ArchiveFile('ConvertedMod.cs', utf8.encode(convertedSource).length,
            utf8.encode(convertedSource)));
      final sourceZip = ZipEncoder().encode(sourceArchive);
      if (sourceZip == null || sourceZip.isEmpty) {
        throw Exception('Não foi possível empacotar o código C# adaptado.');
      }
      if (!mounted) return;
      setState(() => _compileResult = 'Código adaptado. Compilando DLL gerenciada...');

      final compileRequest = http.MultipartRequest(
        'POST',
        Uri.parse('https://hgfegckrukgzrlluoqnp.supabase.co/functions/v1/ai-mod-compile'),
      );
      compileRequest.headers.addAll({
        'Authorization': 'Bearer ${session.accessToken}',
        'apikey': 'sb_publishable_gM_qdg5qgwjJ1UzBZ-ghrA_l-OCBhjX',
      });
      compileRequest.files.add(http.MultipartFile.fromBytes(
        'sources', sourceZip, filename: 'converted-source.zip',
      ));
      final compileStream = await compileRequest.send().timeout(const Duration(seconds: 225));
      final compileResponse = await http.Response.fromStream(compileStream);
      if (compileResponse.statusCode != 200) {
        String details = 'Compilador retornou HTTP ${compileResponse.statusCode}.';
        try {
          final body = jsonDecode(compileResponse.body);
          if (body is Map) {
            details = body['diagnostics']?.toString() ??
                body['error']?.toString() ?? details;
          }
        } catch (_) {
          if (compileResponse.body.isNotEmpty) details = compileResponse.body;
        }
        if (!mounted) return;
        setState(() => _compileResult =
            'Código convertido, mas a compilação não passou. Isso normalmente indica referências do Among Us/FusionCore ausentes ou APIs exclusivas do Windows.\\n\\n$details');
      } else {
        final dllSaved = await FilePicker.saveFile(
          dialogTitle: 'Salvar DLL convertida para teste',
          fileName: '${baseName}_Windows_Converted.dll',
          bytes: compileResponse.bodyBytes,
          mimeType: 'application/octet-stream',
        );
        if (!mounted) return;
        setState(() => _compileResult = dllSaved == null
            ? 'DLL compilada, mas você cancelou o salvamento.'
            : 'DLL gerada e salva! Atenção: compilação bem-sucedida não comprova compatibilidade com o jogo; teste em ambiente seguro.');
      }
    } on FunctionException catch (error) {
      if (!mounted) return;
      final details = error.details;
      setState(() => _decompileError = details is Map
          ? (details['error']?.toString() ?? 'A DLL foi descompilada, mas a IA falhou.')
          : 'A DLL foi descompilada, mas a IA falhou: $details');
    } catch (error) {
      if (!mounted) return;
      setState(() => _decompileError =
          error.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _decompiling = false);
    }
  }

  Future<void> _analyze() async {
    FocusScope.of(context).unfocus();
    final client = Supabase.instance.client;
    final session = client.auth.currentSession;
    if (session == null) {
      setState(() {
        _error = 'Entre na sua conta UserMods na página Perfil para usar a IA.';
        _analysis = null;
      });
      return;
    }

    final modName = _nameController.text.trim();
    final source = _sourceController.text;
    if (modName.isEmpty || source.trim().isEmpty) {
      setState(() => _error = 'Informe o nome do mod e cole o código-fonte.');
      return;
    }
    if (source.length > 60000) {
      setState(() => _error = 'O código ultrapassa o limite de 60.000 caracteres. Divida em arquivos menores.');
      return;
    }

    setState(() {
      _loading = true;
      _error = null;
      _analysis = null;
      _model = null;
    });

    try {
      final dependencies = _dependenciesController.text
          .split(',')
          .map((item) => item.trim())
          .where((item) => item.isNotEmpty)
          .toList();

      final response = await client.functions.invoke(
        'ai-mod-analyze',
        body: {
          'mod_name': modName,
          'source_code': source,
          'dependencies': dependencies,
          'target_runtime': 'Windows x64 + FusionCore/BepInEx + Among Us',
        },
        headers: {
          'Authorization': 'Bearer ${session.accessToken}',
        },
      );

      final data = response.data;
      if (response.status < 200 || response.status >= 300) {
        final message = data is Map ? data['error']?.toString() : null;
        throw Exception(message ?? 'A função retornou HTTP ${response.status}.');
      }
      if (data is! Map || data['success'] != true || data['analysis'] == null) {
        throw Exception('A resposta da IA veio em um formato inesperado.');
      }

      if (!mounted) return;
      setState(() {
        _analysis = data['analysis'].toString();
        _model = data['model']?.toString();
      });
    } on FunctionException catch (error) {
      if (!mounted) return;
      final details = error.details;
      setState(() => _error = details is Map
          ? (details['error']?.toString() ?? 'Falha ao chamar a IA.')
          : 'Falha ao chamar a IA: $details');
    } catch (error) {
      if (!mounted) return;
      setState(() => _error = error.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final signedIn = Supabase.instance.client.auth.currentSession != null;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        title: const Text('IA Conversora de Mods', style: TextStyle(fontWeight: FontWeight.w800)),
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(18, 12, 18, 28),
          children: [
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: const Color(0xFF171717),
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: Colors.white12),
              ),
              child: const Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(children: [
                    Icon(Icons.auto_awesome, color: Colors.white, size: 22),
                    SizedBox(width: 9),
                    Text('OpenAI • GPT-6.3 Astra', style: TextStyle(fontWeight: FontWeight.w800)),
                  ]),
                  SizedBox(height: 9),
                  Text(
                    'A IA examina o código-fonte e identifica o que precisa mudar para Windows x64. Esta etapa ainda não recompila nem executa DLLs.',
                    style: TextStyle(color: Colors.white70, fontSize: 12, height: 1.45),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            if (!signedIn)
              const Padding(
                padding: EdgeInsets.only(bottom: 12),
                child: Text('Faça login no UserMods pelo Perfil para enviar uma análise.',
                    style: TextStyle(color: Colors.amberAccent, fontSize: 12)),
              ),
            OutlinedButton.icon(
              onPressed: _dllPicking ? null : _pickAndInspectDll,
              icon: _dllPicking
                  ? const SizedBox(width: 17, height: 17,
                      child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.file_open_outlined),
              label: Text(_dllPicking ? 'Lendo DLL...' : 'Importar e inspecionar DLL'),
              style: OutlinedButton.styleFrom(
                foregroundColor: Colors.white,
                side: const BorderSide(color: Colors.white38),
                padding: const EdgeInsets.symmetric(vertical: 14),
              ),
            ),
            if (_dllImportError != null) ...[
              const SizedBox(height: 10),
              _resultCard(
                title: 'Falha na inspeção',
                child: Text(_dllImportError!,
                    style: const TextStyle(color: Colors.redAccent)),
              ),
            ],
            if (_dllInspection != null) ...[
              const SizedBox(height: 10),
              _dllInspectionCard(_dllInspection!),
              if (_dllInspection!.isValidPe && _dllInspection!.isManaged) ...[
                const SizedBox(height: 10),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed: _decompiling ? null : _decompileDll,
                    icon: _decompiling
                        ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.black))
                        : const Icon(Icons.code),
                    label: Text(_decompiling ? 'ILSpy descompilando e IA analisando...' : 'Descompilar + analisar com IA'),
                    style: FilledButton.styleFrom(backgroundColor: Colors.white, foregroundColor: Colors.black, padding: const EdgeInsets.symmetric(vertical: 14)),
                  ),
                ),
              ],
              if (_decompileError != null) ...[
                const SizedBox(height: 9),
                _resultCard(title: 'Falha na descompilação', child: Text(_decompileError!, style: const TextStyle(color: Colors.redAccent))),
              ],
              if (_decompileSaved != null) ...[
                const SizedBox(height: 9),
                _resultCard(title: 'Resultado do ILSpy', child: Text(_decompileSaved!, style: const TextStyle(color: Colors.white70))),
              ],
              if (_compileResult != null) ...[
                const SizedBox(height: 9),
                _resultCard(title: 'Conversão e compilação Windows', child: SelectableText(_compileResult!, style: const TextStyle(color: Colors.white70, fontSize: 11, height: 1.4))),
              ],
            ],
            const SizedBox(height: 14),
            _field(_nameController, 'Nome do mod', 'Ex.: ComandoColor'),
            const SizedBox(height: 12),
            _field(
              _dependenciesController,
              'Dependências (opcional)',
              'BepInEx, Harmony, Il2CppInterop',
            ),
            const SizedBox(height: 12),
            _field(
              _sourceController,
              'Código-fonte',
              'Cole aqui o código C# do mod...',
              maxLines: 12,
              maxLength: 60000,
            ),
            const SizedBox(height: 14),
            SizedBox(
              height: 48,
              child: FilledButton.icon(
                onPressed: _loading ? null : _analyze,
                icon: _loading
                    ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.black))
                    : const Icon(Icons.psychology_alt_outlined),
                label: Text(_loading ? 'Analisando código...' : 'Analisar com OpenAI'),
                style: FilledButton.styleFrom(backgroundColor: Colors.white, foregroundColor: Colors.black),
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: 14),
              _resultCard(
                title: 'Não foi possível analisar',
                child: Text(_error!, style: const TextStyle(color: Colors.redAccent, height: 1.4)),
              ),
            ],
            if (_analysis != null) ...[
              const SizedBox(height: 18),
              _resultCard(
                title: 'Relatório de compatibilidade',
                subtitle: _model == null ? null : 'Modelo: $_model',
                child: SelectableText(_analysis!, style: const TextStyle(color: Colors.white, fontSize: 12, height: 1.55)),
              ),
              const SizedBox(height: 10),
              const Text(
                'Importante: o relatório é uma análise automática. Nenhum arquivo DLL foi modificado, compilado ou testado.',
                style: TextStyle(color: Colors.white54, fontSize: 11, height: 1.4),
              ),
            ],
            const SizedBox(height: 18),
            const Text(
              'O código enviado será processado pela API OpenAI por meio do servidor seguro do UserMods. Nunca coloque chaves de API neste formulário.',
              style: TextStyle(color: Colors.white38, fontSize: 10, height: 1.4),
            ),
          ],
        ),
      ),
    );
  }

  Widget _dllInspectionCard(DllInspection info) {
    String sizeLabel;
    if (info.fileSize >= 1024 * 1024) {
      sizeLabel = '${(info.fileSize / (1024 * 1024)).toStringAsFixed(2)} MB';
    } else {
      sizeLabel = '${(info.fileSize / 1024).toStringAsFixed(1)} KB';
    }
    return _resultCard(
      title: info.isValidPe ? 'DLL inspecionada' : 'Arquivo inválido',
      subtitle: info.fileName,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _inspectionLine('Tamanho', sizeLabel),
          _inspectionLine('Arquitetura', info.machineLabel),
          _inspectionLine('Assembly .NET', info.isManaged ? 'Detectado' : 'Não detectado'),
          if (info.isIlOnly != null)
            _inspectionLine('Código IL-only', info.isIlOnly! ? 'Sim' : 'Não / misto'),
          if (info.error != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(info.error!,
                  style: const TextStyle(color: Colors.redAccent, fontSize: 11)),
            ),
          const SizedBox(height: 9),
          const Text(
            'Inspeção local dos cabeçalhos PE/CLR. Ao continuar, o ILSpy extrai o C# e a IA analisa automaticamente a compatibilidade Windows; ainda não compila nem executa o mod.',
            style: TextStyle(color: Colors.white54, fontSize: 10, height: 1.4),
          ),
        ],
      ),
    );
  }

  Widget _inspectionLine(String label, String value) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 3),
    child: Row(children: [
      Expanded(child: Text(label,
          style: const TextStyle(color: Colors.white60, fontSize: 11))),
      Text(value, style: const TextStyle(color: Colors.white, fontSize: 11,
          fontWeight: FontWeight.w700)),
    ]),
  );

  Widget _field(
    TextEditingController controller,
    String label,
    String hint, {
    int maxLines = 1,
    int? maxLength,
  }) {
    return TextField(
      controller: controller,
      maxLines: maxLines,
      maxLength: maxLength,
      keyboardType: maxLines > 1 ? TextInputType.multiline : TextInputType.text,
      style: const TextStyle(fontSize: 12, color: Colors.white),
      decoration: InputDecoration(
        labelText: label,
        hintText: hint,
        hintStyle: const TextStyle(color: Colors.white30, fontSize: 11),
        filled: true,
        fillColor: const Color(0xFF151515),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: const BorderSide(color: Colors.white12),
        ),
      ),
    );
  }

  Widget _resultCard({required String title, String? subtitle, required Widget child}) {
    return Container(
      padding: const EdgeInsets.all(15),
      decoration: BoxDecoration(
        color: const Color(0xFF171717),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.white12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
          if (subtitle != null) ...[
            const SizedBox(height: 4),
            Text(subtitle, style: const TextStyle(color: Colors.white54, fontSize: 10)),
          ],
          const SizedBox(height: 12),
          child,
        ],
      ),
    );
  }
}
