import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Parses the Google credential returned by Innersloth's official account merge. Reading JWT claims gives
/// an expiry countdown; it does not verify the JWT signature or authenticate.
class AccountPage extends StatefulWidget {
  final String? initialSharedText;
  const AccountPage({super.key, this.initialSharedText});
  @override
  State<AccountPage> createState() => _AccountPageState();
}

class _AccountPageState extends State<AccountPage> {
  static const _expiryKey = 'innersloth_account_token_expiry_epoch';
  static const MethodChannel _shareMethods = MethodChannel('com.eouser.usermods/share');
  static const EventChannel _shareEvents = EventChannel('com.eouser.usermods/share/events');
  static const MethodChannel _starlight = MethodChannel('com.eouser.usermods/starlight');
  static const String _googleClientId = '229679017402-kjalm0imngijq5q4vhesmsvqqgm2h5t7.apps.googleusercontent.com';
  final _linkController = TextEditingController();
  Timer? _ticker;
  StreamSubscription<dynamic>? _shareSubscription;
  DateTime? _expiresAt;
  Duration _remaining = Duration.zero;
  String _message = 'Nenhuma conta Innersloth conectada neste aparelho.';
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _restore();
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) => _tick());
    _shareSubscription = _shareEvents.receiveBroadcastStream().listen((dynamic value) {
      if (value is String && value.trim().isNotEmpty) _acceptSharedLink(value);
    });
    final initial = widget.initialSharedText;
    if (initial != null && initial.trim().isNotEmpty) {
      _acceptSharedLink(initial);
    } else {
      _loadInitialSharedText();
    }
  }

  Future<void> _loadInitialSharedText() async {
    try {
      final value = await _shareMethods.invokeMethod<String>('getSharedText');
      if (value != null && value.trim().isNotEmpty) _acceptSharedLink(value);
    } catch (_) {}
  }

  void _acceptSharedLink(String value) {
    if (!mounted) return;
    _linkController.text = value.trim();
    setState(() => _message = 'Retorno recebido da Innersloth. Analisando a credencial...');
    _registerLink(source: 'compartilhamento');
  }

  Future<void> _restore() async {
    final prefs = await SharedPreferences.getInstance();
    final seconds = prefs.getInt(_expiryKey);
    if (seconds != null) {
      _expiresAt = DateTime.fromMillisecondsSinceEpoch(seconds * 1000);
      _tick();
    }
    if (mounted) setState(() => _loading = false);
  }

  void _tick() {
    final expiry = _expiresAt;
    if (expiry == null || !mounted) return;
    final left = expiry.difference(DateTime.now());
    setState(() {
      _remaining = left.isNegative ? Duration.zero : left;
      if (left.isNegative) {
        _message = 'A credencial da Innersloth expirou. Conecte a conta novamente.';
      }
    });
  }

  String? _extractInnerslothUrl(String raw) {
    return RegExp(r'https://accounts\.innersloth\.com/\S+')
        .firstMatch(raw.trim())
        ?.group(0);
  }

  int? _readExpiry(String raw) {
    final link = _extractInnerslothUrl(raw);
    if (link == null) return null;
    final uri = Uri.tryParse(link);
    // Innersloth may return the Google merge token on different paths
    // (the current account-management page and the older root callback).
    // Accept the official accounts.innersloth.com callback by host + store + token.
    // Requiring one exact path or mergeId would reject valid callbacks if the site changes routing.
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host.toLowerCase() != 'accounts.innersloth.com' ||
        uri.queryParameters['store'] != 'google') {
      return null;
    }
    final token = uri.queryParameters['token'];
    if (token == null) return null;
    final segments = token.split('.');
    if (segments.length != 3) return null;
    try {
      final bytes = base64Url.decode(base64Url.normalize(segments[1]));
      final payload = jsonDecode(utf8.decode(bytes));
      if (payload is! Map<String, dynamic>) return null;
      final issuer = payload['iss'];
      final audience = payload['aud'];
      final issuedAt = payload['iat'];
      final expiry = payload['exp'];
      final validIssuer = issuer == 'https://accounts.google.com' ||
          issuer == 'accounts.google.com';
      // Innersloth can return aud as a string or as an array of allowed audiences.
      final validAudience = audience == _googleClientId ||
          (audience is List && audience.any((value) => value == _googleClientId));
      if (!validIssuer || !validAudience ||
          issuedAt is! num || expiry is! num || expiry <= issuedAt) {
        return null;
      }
      return expiry.toInt();
    } catch (_) {
      return null;
    }
  }

  Future<void> _openAccountSite() async {
    try {
      await _starlight.invokeMethod<bool>('openInnerslothLogin');
      if (mounted) {
        setState(() => _message =
            'Página oficial da Innersloth aberta. Faça o Merge Google Play e toque no ✓ no topo para concluir o login.');
      }
    } on PlatformException catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Não foi possível abrir o login: ${error.message ?? error.code}')),
        );
      }
    } on MissingPluginException {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Atualize o UserMods para usar o botão de conclusão do login Innersloth.')),
        );
      }
    }
  }

  Future<void> _pasteFromClipboard() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final value = data?.text?.trim() ?? '';
    if (value.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('A área de transferência não contém um link.')),
        );
      }
      return;
    }
    setState(() {
      _linkController.text = value;
      _message = 'Link colado. Toque em analisar link.';
    });
  }

  Future<void> _registerLink({String source = 'link colado'}) async {
    final raw = _linkController.text.trim();
    if (raw.isEmpty) {
      setState(() => _message = 'Cole o endereço de retorno da Innersloth após concluir o Merge, se precisar usar o modo manual.');
      return;
    }
    final expiry = _readExpiry(raw);
    if (expiry == null) {
      setState(() => _message = 'Retorno inválido ou incompleto. Volte à página oficial da Innersloth e toque no ✓ depois do Merge.');
      return;
    }
    final normalizedLink = _extractInnerslothUrl(raw);
    if (normalizedLink == null) {
      setState(() => _message = 'Não encontrei um link válido da Innersloth no texto compartilhado.');
      return;
    }
    final parsedUri = Uri.parse(normalizedLink);
    final token = parsedUri.queryParameters['token'];
    if (token == null || token.isEmpty) {
      setState(() => _message = 'O retorno não contém a credencial esperada pela integração do Among Us.');
      return;
    }
    final date = DateTime.fromMillisecondsSinceEpoch(expiry * 1000);
    if (!date.isAfter(DateTime.now())) {
      setState(() => _message = 'A credencial deste retorno já expirou. Conecte a conta novamente.');
      return;
    }
    try {
      await _starlight.invokeMethod<bool>('saveGoogleLogin', {'token': token, 'expiry': expiry});
    } on PlatformException catch (error) {
      if (mounted) setState(() => _message = 'Não foi possível proteger o login neste aparelho: ${error.message ?? error.code}');
      return;
    } on MissingPluginException {
      if (mounted) setState(() => _message = 'A integração segura da conta Innersloth para Windows ainda está em desenvolvimento.');
      return;
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_expiryKey, expiry);
    if (!mounted) return;
    setState(() {
      _expiresAt = date;
      _remaining = date.difference(DateTime.now());
      _message = 'Credencial recebida pelo fluxo oficial da Innersloth, guardada criptografada e preparada no arquivo privado usado pelo plugin no estilo EriMods por $source. A aceitação final depende da resposta de autenticação do jogo.';
    });
  }

  Future<void> _clear() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_expiryKey);
    try { await _starlight.invokeMethod<bool>('clearGoogleLogin'); } catch (_) {}
    if (!mounted) return;
    setState(() {
      _expiresAt = null;
      _remaining = Duration.zero;
      _message = 'Nenhuma credencial de conta registrada.';
    });
  }

  String _format(Duration d) {
    final h = d.inHours.toString().padLeft(2, '0');
    final m = (d.inMinutes % 60).toString().padLeft(2, '0');
    final s = (d.inSeconds % 60).toString().padLeft(2, '0');
    return '$h:$m:$s';
  }

  String _formatExpiry(DateTime value) {
    final local = value.toLocal();
    final day = local.day.toString().padLeft(2, '0');
    final month = local.month.toString().padLeft(2, '0');
    final year = local.year.toString();
    final hour = local.hour.toString().padLeft(2, '0');
    final minute = local.minute.toString().padLeft(2, '0');
    final second = local.second.toString().padLeft(2, '0');
    return '$day/$month/$year às $hour:$minute:$second';
  }

  @override
  void dispose() {
    _ticker?.cancel();
    _shareSubscription?.cancel();
    _linkController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final active = _expiresAt != null && _remaining > Duration.zero;
    return Scaffold(
      appBar: AppBar(title: const Text('Conta Innersloth')),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          const Icon(Icons.account_circle_outlined, size: 64),
          const SizedBox(height: 12),
          const Text('Login oficial da Innersloth',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
          const SizedBox(height: 8),
          const Text(
            'Entre pela página oficial de gerenciamento de conta da Innersloth. Depois de concluir o Merge Google Play, toque no ✓ da barra superior para entregar o retorno diretamente ao UserMods. O plugin do jogo segue o fluxo do EriMods: entrega o token e responde às chamadas Authenticate e IsAuthenticated do Play Games.',
            textAlign: TextAlign.center),
          const SizedBox(height: 18),
          FilledButton.icon(
            onPressed: _openAccountSite,
            icon: const Icon(Icons.open_in_new),
            label: const Text('Entrar pela Innersloth')),
          const SizedBox(height: 20),
          TextField(
            controller: _linkController,
            minLines: 2,
            maxLines: 4,
            decoration: const InputDecoration(
              border: OutlineInputBorder(),
              labelText: 'Retorno da Innersloth (manual)',
              hintText: 'Cole o endereço completo da página Account Management...')),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: _pasteFromClipboard,
            icon: const Icon(Icons.content_paste_rounded),
            label: const Text('Colar link copiado')),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: () => _registerLink(),
            icon: const Icon(Icons.timer_outlined),
            label: const Text('Analisar retorno manual')),
          const SizedBox(height: 22),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Column(
                children: [
                  Text(active ? 'TEMPO RESTANTE DO TOKEN' : 'PRAZO DO TOKEN',
                    style: const TextStyle(fontWeight: FontWeight.w700)),
                  const SizedBox(height: 8),
                  Text(_loading ? '--:--:--' : _format(_remaining),
                    style: const TextStyle(fontSize: 34, fontWeight: FontWeight.w900)),
                  const SizedBox(height: 8),
                  Text(_message, textAlign: TextAlign.center),
                  if (_expiresAt != null) ...[
                    const SizedBox(height: 8),
                    Text(
                      'Expira em: ' + _formatExpiry(_expiresAt!),
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(height: 10),
          TextButton(
            onPressed: _expiresAt == null ? null : _clear,
            child: const Text('Limpar prazo salvo')),
          const SizedBox(height: 8),
          const Text(
            'A credencial principal fica criptografada no armazenamento seguro do Windows. O UserMods prepara uma cópia no armazenamento privado do app, e o runtime EoUserAccount a entrega ao fluxo de autenticação do Among Us.',
            style: TextStyle(fontSize: 12, color: Colors.grey)),
        ],
      ),
    );
  }
}
