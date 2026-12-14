import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class SupabaseAccountPanel extends StatefulWidget {
  const SupabaseAccountPanel({super.key});

  @override
  State<SupabaseAccountPanel> createState() => _SupabaseAccountPanelState();
}

class _SupabaseAccountPanelState extends State<SupabaseAccountPanel> {
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _ownerId = TextEditingController();
  final _ownerMasterPassword = TextEditingController();
  bool _busy = false;
  bool _showSignUp = false;
  bool _showOwnerPassword = false;
  String? _message;
  List<Map<String, dynamic>> _requests = [];
  bool _loadingRequests = false;

  SupabaseClient get _client => Supabase.instance.client;
  User? get _user => _client.auth.currentUser;
  bool get _isOwner => _user?.appMetadata['role'] == 'owner';

  @override
  void initState() {
    super.initState();
    _client.auth.onAuthStateChange.listen((_) {
      if (mounted) {
        setState(() {});
        if (_isOwner) _loadRequests();
      }
    });
    if (_isOwner) _loadRequests();
  }

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    _ownerId.dispose();
    _ownerMasterPassword.dispose();
    super.dispose();
  }

  Future<void> _authenticate() async {
    final email = _email.text.trim();
    final password = _password.text;
    if (email.isEmpty || !email.contains('@') || password.length < 8) {
      setState(() => _message = 'Informe um e-mail válido e uma senha com pelo menos 8 caracteres.');
      return;
    }
    setState(() { _busy = true; _message = null; });
    try {
      if (_showSignUp) {
        final result = await _client.auth.signUp(email: email, password: password, emailRedirectTo: 'usermods://login-callback/');
        if (!mounted) return;
        setState(() => _message = result.session == null
            ? 'Cadastro recebido! Abra o e-mail de confirmação e toque no link apenas uma vez. Depois volte ao UserMods e faça login.'
            : 'Conta criada e login realizado.');
      } else {
        await _client.auth.signInWithPassword(email: email, password: password);
        if (!mounted) return;
        setState(() => _message = 'Login realizado com sucesso.');
      }
    } on AuthException catch (error) {
      if (mounted) setState(() => _message = error.message);
    } catch (error) {
      if (mounted) setState(() => _message = 'Falha na autenticação: $error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _activateOwner() async {
    if (_user == null) {
      setState(() => _message = 'Entre primeiro na sua conta UserMods; depois valide o ID de proprietário.');
      return;
    }
    if (_ownerId.text.trim().isEmpty || _ownerMasterPassword.text.isEmpty) {
      setState(() => _message = 'Informe o ID de proprietário e a senha mestra.');
      return;
    }
    setState(() { _busy = true; _message = null; });
    try {
      await _client.functions.invoke('claim-owner', body: {
        'owner_id': _ownerId.text.trim(),
        'master_password': _ownerMasterPassword.text,
      });
      await _client.auth.refreshSession();
      if (!mounted) return;
      setState(() {
        _message = _isOwner
            ? 'Propriedade confirmada. EoUser Host+ foi liberado nesta conta.'
            : 'Validação concluída. Atualize a sessão para carregar as permissões.';
        _ownerMasterPassword.clear();
      });
      if (_isOwner) await _loadRequests();
    } on FunctionException catch (error) {
      if (!mounted) return;
      setState(() => _message = 'Não foi possível validar o proprietário: ${error.details ?? error.reasonPhrase ?? error.toString()}');
    } catch (error) {
      if (mounted) setState(() => _message = 'Falha na validação: $error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _signOut() async {
    await _client.auth.signOut();
    if (mounted) setState(() { _requests = []; _message = 'Você saiu da conta.'; });
  }

  Future<void> _loadRequests() async {
    if (!_isOwner) return;
    setState(() => _loadingRequests = true);
    try {
      final rows = await _client.from('cc_requests').select().order('created_at', ascending: false);
      if (!mounted) return;
      setState(() => _requests = List<Map<String, dynamic>>.from(rows));
    } catch (error) {
      if (mounted) setState(() => _message = 'Não foi possível carregar as solicitações: $error');
    } finally {
      if (mounted) setState(() => _loadingRequests = false);
    }
  }

  Future<void> _review(String requestId, String decision) async {
    setState(() => _busy = true);
    try {
      await _client.functions.invoke('review-cc-request', body: {
        'request_id': requestId,
        'decision': decision,
      });
      await _loadRequests();
      if (mounted) setState(() => _message = decision == 'approved'
          ? 'Solicitação aprovada.' : 'Solicitação rejeitada.');
    } on FunctionException catch (error) {
      if (mounted) setState(() => _message = 'Falha na revisão: ${error.reasonPhrase ?? error.toString()}');
    } catch (error) {
      if (mounted) setState(() => _message = 'Falha na revisão: $error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  InputDecoration _decoration(String label, IconData icon) => InputDecoration(
    labelText: label,
    prefixIcon: Icon(icon, size: 19),
    filled: true,
    fillColor: const Color(0xFF0B0B0B),
    contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 15),
    border: OutlineInputBorder(borderRadius: BorderRadius.circular(13), borderSide: const BorderSide(color: Colors.white24)),
    enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(13), borderSide: const BorderSide(color: Colors.white24)),
    focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(13), borderSide: const BorderSide(color: Colors.white, width: 1.4)),
  );

  Widget _ownerVerification() {
    if (_isOwner) {
      return Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(color: const Color(0xFF101A12), borderRadius: BorderRadius.circular(14), border: Border.all(color: Colors.green.withValues(alpha: .35))),
        child: const Row(children: [
          Icon(Icons.verified_user_rounded, color: Colors.greenAccent),
          SizedBox(width: 10),
          Expanded(child: Text('Proprietário confirmado • EoUser Host+ ativo', style: TextStyle(fontWeight: FontWeight.w800))),
        ]),
      );
    }
    return Container(
      padding: const EdgeInsets.all(15),
      decoration: BoxDecoration(
        color: const Color(0xFF17130B),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.amber.withValues(alpha: .30)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Row(children: [
          Icon(Icons.admin_panel_settings_outlined, color: Colors.amber, size: 21),
          SizedBox(width: 9),
          Expanded(child: Text('Verificação do proprietário', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 15))),
        ]),
        const SizedBox(height: 6),
        const Text('Entre na conta UserMods e informe as credenciais privadas do proprietário. A confirmação é feita no servidor e vinculada permanentemente à primeira conta validada.', style: TextStyle(color: Colors.white60, fontSize: 11, height: 1.4)),
        const SizedBox(height: 12),
        TextField(controller: _ownerId, autocorrect: false, decoration: _decoration('Código de proprietário', Icons.fingerprint_rounded).copyWith(hintText: 'Código configurado pelo servidor')),
        const SizedBox(height: 9),
        TextField(
          controller: _ownerMasterPassword,
          obscureText: !_showOwnerPassword,
          decoration: _decoration('Senha mestra', Icons.key_rounded).copyWith(
            suffixIcon: IconButton(
              onPressed: () => setState(() => _showOwnerPassword = !_showOwnerPassword),
              icon: Icon(_showOwnerPassword ? Icons.visibility_off : Icons.visibility),
            ),
          ),
        ),
        const SizedBox(height: 11),
        SizedBox(width: double.infinity, child: FilledButton.icon(
          onPressed: _busy ? null : _activateOwner,
          icon: const Icon(Icons.verified_user_outlined),
          label: Text(_busy ? 'Validando...' : 'Confirmar que sou o proprietário'),
          style: FilledButton.styleFrom(backgroundColor: Colors.amber, foregroundColor: Colors.black, padding: const EdgeInsets.symmetric(vertical: 13)),
        )),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final user = _user;
    return DefaultTextStyle.merge(
      style: const TextStyle(
        color: Colors.white,
        decoration: TextDecoration.none,
        decorationColor: Colors.transparent,
      ),
      child: IconTheme.merge(
        data: const IconThemeData(color: Colors.white70),
        child: Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFF111111),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: Colors.white.withValues(alpha: .12)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Container(width: 38, height: 38, decoration: BoxDecoration(color: Colors.white10, borderRadius: BorderRadius.circular(12)), child: const Icon(Icons.person_outline_rounded)),
          const SizedBox(width: 10),
          const Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('CONTA USERMODS', style: TextStyle(fontWeight: FontWeight.w900, letterSpacing: .8, fontSize: 14)),
            Text('Login, cadastro e permissões', style: TextStyle(color: Colors.white54, fontSize: 11)),
          ])),
          if (user != null) const Chip(label: Text('Conectada'), visualDensity: VisualDensity.compact),
        ]),
        const SizedBox(height: 14),
        if (user == null) ...[
          const Text('Entre ou crie sua conta para enviar solicitações CC.', style: TextStyle(color: Colors.white60, fontSize: 12)),
          const SizedBox(height: 12),
          TextField(controller: _email, keyboardType: TextInputType.emailAddress, autocorrect: false, decoration: _decoration('E-mail', Icons.mail_outline)),
          const SizedBox(height: 10),
          TextField(controller: _password, obscureText: true, decoration: _decoration('Senha (mínimo 8 caracteres)', Icons.lock_outline)),
          const SizedBox(height: 12),
          SizedBox(width: double.infinity, child: FilledButton(
            onPressed: _busy ? null : _authenticate,
            style: FilledButton.styleFrom(backgroundColor: const Color(0xFF80D5E2), foregroundColor: const Color(0xFF06252A), padding: const EdgeInsets.symmetric(vertical: 14)),
            child: Text(_busy ? 'Aguarde...' : (_showSignUp ? 'Criar minha conta' : 'Entrar')),
          )),
          Center(child: TextButton(
            onPressed: _busy ? null : () => setState(() { _showSignUp = !_showSignUp; _message = null; }),
            child: Text(_showSignUp ? 'Já tenho conta — entrar' : 'Ainda não tenho conta — cadastrar'),
          )),
        ] else ...[
          Row(children: [
            const Icon(Icons.account_circle_outlined, color: Colors.white70),
            const SizedBox(width: 8),
            Expanded(child: Text(user.email ?? 'Conta conectada', style: const TextStyle(fontWeight: FontWeight.w700))),
            TextButton(onPressed: _busy ? null : _signOut, child: const Text('Sair')),
          ]),
          const SizedBox(height: 10),
          _ownerVerification(),
          if (_isOwner) ...[
            const Divider(height: 24, color: Colors.white24),
            Row(children: [
              const Expanded(child: Text('EoUser Host+ • Solicitações CC', style: TextStyle(fontWeight: FontWeight.w800))),
              IconButton(onPressed: _loadingRequests ? null : _loadRequests, icon: const Icon(Icons.refresh)),
            ]),
            if (_loadingRequests) const Center(child: CircularProgressIndicator())
            else if (_requests.isEmpty) const Text('Nenhuma solicitação recebida.', style: TextStyle(color: Colors.white60))
            else ..._requests.map((request) {
              final status = request['status']?.toString() ?? 'pending';
              final id = request['id'].toString();
              return Card(
                color: const Color(0xFF202020),
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(request['channel_name']?.toString() ?? 'Canal', style: const TextStyle(fontWeight: FontWeight.w800)),
                    Text('Friend ID: ${request['friend_id']} • ${request['subscribers']} inscritos', style: const TextStyle(color: Colors.white60, fontSize: 11)),
                    Text(request['channel_url']?.toString() ?? '', style: const TextStyle(color: Colors.white70, fontSize: 11)),
                    Text(request['reason']?.toString() ?? '', style: const TextStyle(fontSize: 12)),
                    const SizedBox(height: 6),
                    Text('Status: $status', style: const TextStyle(fontWeight: FontWeight.w700)),
                    if (status == 'pending') Row(children: [
                      Expanded(child: OutlinedButton(onPressed: _busy ? null : () => _review(id, 'rejected'), child: const Text('Rejeitar'))),
                      const SizedBox(width: 8),
                      Expanded(child: FilledButton(onPressed: _busy ? null : () => _review(id, 'approved'), child: const Text('Aprovar'))),
                    ]),
                  ]),
                ),
              );
            }),
          ],
        ],
        if (_message != null) ...[
          const SizedBox(height: 10),
          Container(width: double.infinity, padding: const EdgeInsets.all(11), decoration: BoxDecoration(color: Colors.white.withValues(alpha: .06), borderRadius: BorderRadius.circular(11)), child: Text(_message!, style: const TextStyle(color: Colors.white70, fontSize: 11, height: 1.4))),
        ],
      ]),
        ),
      ),
    );
  }
}
