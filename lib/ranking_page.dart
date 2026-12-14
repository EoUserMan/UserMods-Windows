import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class RankingPage extends StatefulWidget {
  const RankingPage({super.key});
  @override
  State<RankingPage> createState() => _RankingPageState();
}

class _RankingPageState extends State<RankingPage> {
  int _category = 0;
  late Future<List<Map<String, dynamic>>> _ranking;
  SupabaseClient get _client => Supabase.instance.client;

  @override
  void initState() {
    super.initState();
    _ranking = _loadRanking();
  }

  Future<List<Map<String, dynamic>>> _loadRanking() async {
    final query = _client.from('ranking_leaderboard').select(
      'user_id,display_name,avatar_url,matches_played,playtime_seconds,wrong_votes,teammate_votes,bad_vote_score,updated_at',
    );
    final rows = _category == 0
        ? await query.order('matches_played', ascending: false).order('updated_at').limit(50)
        : _category == 1
            ? await query.order('playtime_seconds', ascending: false).order('updated_at').limit(50)
            : await query.order('bad_vote_score', ascending: false).order('updated_at').limit(50);
    return List<Map<String, dynamic>>.from(rows);
  }

  void _changeCategory(int value) {
    setState(() { _category = value; _ranking = _loadRanking(); });
  }

  void _refresh() => setState(() => _ranking = _loadRanking());
  int _number(dynamic value) => value is int ? value : int.tryParse('$value') ?? 0;

  String _duration(dynamic value) {
    final seconds = _number(value);
    final hours = seconds ~/ 3600;
    final minutes = (seconds % 3600) ~/ 60;
    if (hours > 0) return '${hours}h ${minutes}min';
    if (minutes > 0) return '${minutes}min';
    return '${seconds}s';
  }

  String _mainValue(Map<String, dynamic> row) {
    if (_category == 0) return '${_number(row['matches_played'])} partidas';
    if (_category == 1) return _duration(row['playtime_seconds']);
    return '${_number(row['bad_vote_score'])} votos ruins';
  }

  String _details(Map<String, dynamic> row) {
    if (_category == 2) {
      return '${_number(row['wrong_votes'])} votos em inocentes • '
          '${_number(row['teammate_votes'])} votos no próprio time';
    }
    if (_category == 0) return 'Tempo jogado: ${_duration(row['playtime_seconds'])}';
    return 'Partidas: ${_number(row['matches_played'])}';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF080808),
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: () async { _refresh(); await _ranking; },
          child: ListView(
            padding: const EdgeInsets.fromLTRB(18, 18, 18, 28),
            children: [
              Row(children: [
                const Expanded(child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Rankings', style: TextStyle(fontSize: 28, fontWeight: FontWeight.w900)),
                    SizedBox(height: 4),
                    Text('Classificações globais do UserMods', style: TextStyle(color: Colors.white60)),
                  ],
                )),
                IconButton(tooltip: 'Atualizar', onPressed: _refresh, icon: const Icon(Icons.refresh_rounded)),
              ]),
              const SizedBox(height: 18),
              SegmentedButton<int>(
                showSelectedIcon: false,
                segments: const [
                  ButtonSegment(value: 0, icon: Icon(Icons.sports_esports), label: Text('Partidas')),
                  ButtonSegment(value: 1, icon: Icon(Icons.schedule), label: Text('Tempo')),
                  ButtonSegment(value: 2, icon: Icon(Icons.mood_bad_outlined), label: Text('Pior pessoa')),
                ],
                selected: {_category},
                onSelectionChanged: (selection) => _changeCategory(selection.first),
              ),
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: const Color(0xFF151515),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: Colors.white12),
                ),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const Icon(Icons.info_outline_rounded, color: Colors.white70, size: 19),
                  const SizedBox(width: 10),
                  Expanded(child: Text(
                    _category == 2
                        ? 'Conta apenas votos comprovadamente errados e votos contra alguém da própria equipe. Pular votação e acusações não entram.'
                        : 'Os resultados serão exibidos quando o coletor de partidas enviar estatísticas verificadas.',
                    style: const TextStyle(color: Colors.white70, fontSize: 12, height: 1.45),
                  )),
                ]),
              ),
              const SizedBox(height: 16),
              FutureBuilder<List<Map<String, dynamic>>>(
                future: _ranking,
                builder: (context, snapshot) {
                  if (snapshot.connectionState == ConnectionState.waiting) {
                    return const Padding(padding: EdgeInsets.all(36), child: Center(child: CircularProgressIndicator()));
                  }
                  if (snapshot.hasError) {
                    return _EmptyRanking(
                      icon: Icons.cloud_off_outlined,
                      title: 'Não foi possível carregar o ranking',
                      message: 'Verifique sua conexão e tente atualizar. (${snapshot.error})',
                    );
                  }
                  final rows = snapshot.data ?? [];
                  if (rows.isEmpty) {
                    return const _EmptyRanking(
                      icon: Icons.leaderboard_outlined,
                      title: 'Ainda não há jogadores no ranking',
                      message: 'A estrutura do placar já está pronta. A coleta automática de partidas será conectada na próxima etapa.',
                    );
                  }
                  return Column(children: List.generate(rows.length, (index) {
                    final row = rows[index];
                    final isMe = row['user_id'] == _client.auth.currentUser?.id;
                    final displayName = row['display_name']?.toString() ?? 'Jogador';
                    return Container(
                      margin: const EdgeInsets.only(bottom: 9),
                      padding: const EdgeInsets.all(13),
                      decoration: BoxDecoration(
                        color: isMe ? const Color(0xFF252525) : const Color(0xFF141414),
                        borderRadius: BorderRadius.circular(15),
                        border: Border.all(color: isMe ? Colors.white38 : Colors.white10),
                      ),
                      child: Row(children: [
                        SizedBox(width: 34, child: Text('#${index + 1}', style: TextStyle(
                          fontSize: 15, fontWeight: FontWeight.w900,
                          color: index < 3 ? Colors.white : Colors.white54,
                        ))),
                        _PlayerAvatar(
                          name: displayName,
                          imageUrl: row['avatar_url']?.toString(),
                        ),
                        const SizedBox(width: 11),
                        Expanded(child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(displayName, maxLines: 1, overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontWeight: FontWeight.w800)),
                            const SizedBox(height: 3),
                            Text(_details(row), style: const TextStyle(color: Colors.white54, fontSize: 10)),
                          ],
                        )),
                        const SizedBox(width: 8),
                        Text(_mainValue(row), textAlign: TextAlign.end,
                            style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 12)),
                      ]),
                    );
                  }));
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _EmptyRanking extends StatelessWidget {
  final IconData icon;
  final String title;
  final String message;
  const _EmptyRanking({required this.icon, required this.title, required this.message});

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: const EdgeInsets.fromLTRB(22, 30, 22, 30),
    decoration: BoxDecoration(
      color: const Color(0xFF141414),
      borderRadius: BorderRadius.circular(18),
      border: Border.all(color: Colors.white10),
    ),
    child: Column(children: [
      Icon(icon, size: 34, color: Colors.white54),
      const SizedBox(height: 12),
      Text(title, textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w800)),
      const SizedBox(height: 7),
      Text(message, textAlign: TextAlign.center,
          style: const TextStyle(color: Colors.white54, fontSize: 12, height: 1.45)),
    ]),
  );
}

class _PlayerAvatar extends StatelessWidget {
  final String name;
  final String? imageUrl;
  const _PlayerAvatar({required this.name, this.imageUrl});

  @override
  Widget build(BuildContext context) {
    final uri = Uri.tryParse(imageUrl ?? '');
    final valid = uri != null && uri.scheme == 'https' && uri.host.isNotEmpty;
    if (valid) {
      return ClipOval(
        child: SizedBox(
          width: 38,
          height: 38,
          child: Image.network(
            uri.toString(),
            fit: BoxFit.cover,
            errorBuilder: (_, __, ___) => _fallback(),
          ),
        ),
      );
    }
    return _fallback();
  }

  Widget _fallback() => CircleAvatar(
    radius: 19,
    backgroundColor: const Color(0xFF303030),
    child: Text(name.isNotEmpty ? name[0].toUpperCase() : '?',
        style: const TextStyle(fontWeight: FontWeight.w800)),
  );
}
