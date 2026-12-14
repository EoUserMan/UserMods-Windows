import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

class VirtualEnvironmentPage extends StatefulWidget {
  final String profileName;
  final List<String> selectedMods;

  const VirtualEnvironmentPage({
    super.key,
    this.profileName = 'Perfil',
    this.selectedMods = const [],
  });

  @override
  State<VirtualEnvironmentPage> createState() => _VirtualEnvironmentPageState();
}

class _VirtualEnvironmentPageState extends State<VirtualEnvironmentPage> {
  static const MethodChannel _gameChannel =
      MethodChannel('com.eouser.usermods/amongus');

  bool _starting = false;
  bool? _installed;
  String _status = 'Verificando Among Us...';
  String? _error;

  @override
  void initState() {
    super.initState();
    SystemChrome.setPreferredOrientations(const [
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]);
    _inspectGame();
  }

  Future<void> _inspectGame() async {
    try {
      final result = await _gameChannel.invokeMapMethod<String, dynamic>('inspect');
      if (!mounted) return;
      setState(() {
        _installed = result?['installed'] == true;
        _status = _installed == true
            ? 'Among Us encontrado. Pronto para iniciar pelo FusionCore.'
            : 'Among Us não está instalado neste dispositivo.';
      });
    } on PlatformException catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error.message ?? error.code;
        _status = 'Falha ao verificar o jogo.';
      });
    }
  }

  Future<void> _startVirtualGame() async {
    if (_starting) return;
    setState(() {
      _starting = true;
      _error = null;
      _status = 'Verificando o Bootstrap do FusionCore...';
    });
    try {
      await _gameChannel.invokeMethod<bool>('launchBootstrap');
      if (!mounted) return;
      setState(() => _status = 'Bootstrap iniciado.');
    } on PlatformException catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error.message ?? error.code;
        _status = error.code == 'FUSIONCORE_NOT_INTEGRATED'
            ? 'FusionCore ainda não está integrado ao APK.'
            : 'Falha ao iniciar o ambiente virtual.';
      });
    } finally {
      if (mounted) setState(() => _starting = false);
    }
  }

  @override
  void dispose() {
    SystemChrome.setPreferredOrientations(const [
      DeviceOrientation.portraitUp,
      DeviceOrientation.portraitDown,
    ]);
    super.dispose();
  }


  @override
  Widget build(BuildContext context) {
    const white = Colors.white;
    const muted = Color(0xFF9A9A9A);

    return Scaffold(
      backgroundColor: const Color(0xFF050505),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 10),
          child: Row(
            children: [
              Expanded(
                flex: 5,
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Row(children: [
                      IconButton(
                        onPressed: () => Navigator.of(context).maybePop(),
                        icon: const Icon(Icons.arrow_back, color: white),
                      ),
                      Expanded(
                        child: Text(
                          'UserMods • ${widget.profileName}',
                          style: const TextStyle(
                            color: white,
                            fontSize: 19,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                      ),
                      const Icon(Icons.layers_rounded, color: white),
                    ]),
                    const Spacer(),
                    Container(
                      width: 82,
                      height: 82,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: const Color(0xFF111111),
                        border: Border.all(color: Colors.white24),
                      ),
                      child: const Icon(
                        Icons.rocket_launch_rounded,
                        color: white,
                        size: 40,
                      ),
                    ),
                    const SizedBox(height: 12),
                    const Text(
                      'EoUserLoader',
                      style: TextStyle(
                        color: white,
                        fontSize: 25,
                        fontWeight: FontWeight.w900,
                        letterSpacing: 1,
                      ),
                    ),
                    const SizedBox(height: 5),
                    Text(
                      'Perfil: ${widget.profileName} • Mods selecionados: ${widget.selectedMods.isEmpty ? 'Nenhum' : widget.selectedMods.join(', ')}',
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: muted, fontSize: 11),
                    ),
                    const Spacer(),
                    const Text(
                      'INICIALIZAÇÃO PELO FUSIONCORE',
                      style: TextStyle(
                        color: Colors.white38,
                        fontSize: 8,
                        letterSpacing: .7,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 26),
              Expanded(
                flex: 6,
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Text(
                      'INICIALIZAÇÃO',
                      style: TextStyle(
                        color: muted,
                        fontSize: 10,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 1.2,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Row(children: [
                      Icon(
                        _starting
                            ? Icons.sync
                            : _installed == true
                                ? Icons.check_circle
                                : _installed == false
                                    ? Icons.cancel_outlined
                                    : Icons.info_outline,
                        color: white,
                        size: 19,
                      ),
                      const SizedBox(width: 9),
                      Expanded(
                        child: Text(
                          _status,
                          style: const TextStyle(
                            color: white,
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      if (_starting)
                        const SizedBox(
                          width: 17,
                          height: 17,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: white,
                          ),
                        ),
                    ]),
                    if (_error != null) ...[
                      const SizedBox(height: 14),
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: const Color(0xFF171717),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: Colors.white24),
                        ),
                        child: Text(
                          _error!,
                          style: const TextStyle(
                            color: muted,
                            fontFamily: 'monospace',
                            fontSize: 10,
                            height: 1.45,
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(height: 18),
                    FilledButton.icon(
                      onPressed: _starting || _installed == false ? null : _startVirtualGame,
                      icon: const Icon(Icons.rocket_launch_rounded),
                      label: Text(_starting ? 'Iniciando...' : 'Iniciar ambiente virtual'),
                      style: FilledButton.styleFrom(
                        backgroundColor: white,
                        foregroundColor: Colors.black,
                        padding: const EdgeInsets.symmetric(vertical: 13),
                      ),
                    ),
                    const SizedBox(height: 10),
                    const Text(
                      'O UserMods inicia exclusivamente pelo Bootstrap do FusionCore. Se o runtime não estiver no APK, a inicialização será bloqueada sem abrir o Among Us original.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: Colors.white38, fontSize: 9),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
