import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'virtual_environment_page.dart';

class ProfilesPage extends StatefulWidget {
  const ProfilesPage({super.key});
  @override
  State<ProfilesPage> createState() => _ProfilesPageState();
}

class _ProfilesPageState extends State<ProfilesPage> {
  static const _key = 'usermods_profiles_v1';
  static const _icons = <IconData>[
    Icons.person, Icons.palette, Icons.flash_on, Icons.shield,
    Icons.star, Icons.bolt, Icons.pets, Icons.rocket_launch,
    Icons.diamond, Icons.sports_esports,
  ];
  List<Map<String, dynamic>> _profiles = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_key);
    if (raw != null) {
      try {
        _profiles = (jsonDecode(raw) as List).map((e) => Map<String, dynamic>.from(e as Map)).toList();
      } catch (_) {
        _profiles = [];
      }
    }
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _save() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_key, jsonEncode(_profiles));
  }

  Future<void> _edit({Map<String, dynamic>? existing, int? index}) async {
    final name = TextEditingController(text: existing?['name'] as String? ?? '');
    int icon = (existing?['icon'] as int?) ?? 0;
    bool onePlayer = existing?['onePlayer'] as bool? ?? false;
    bool color = existing?['color'] as bool? ?? false;
    final result = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(builder: (context, refresh) => AlertDialog(
        title: Text(existing == null ? 'Novo perfil' : 'Editar perfil'),
        content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(controller: name, maxLength: 28, decoration: const InputDecoration(labelText: 'Nome do perfil')),
          const SizedBox(height: 12),
          const Align(alignment: Alignment.centerLeft, child: Text('Ícone')),
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 8, children: List.generate(_icons.length, (i) =>
            ChoiceChip(selected: icon == i, label: Icon(_icons[i]), onSelected: (_) => refresh(() => icon = i)))),
          const Divider(height: 24),
          SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('OnePlayer'), value: onePlayer, onChanged: (v) => refresh(() => onePlayer = v)),
          SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('Color'), value: color, onChanged: (v) => refresh(() => color = v)),
        ])),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Cancelar')),
          FilledButton(onPressed: () {
            final value = name.text.trim();
            if (value.isEmpty) return;
            Navigator.pop(dialogContext, {'name': value, 'icon': icon, 'onePlayer': onePlayer, 'color': color});
          }, child: const Text('Salvar')),
        ],
      )),
    );
    name.dispose();
    if (result == null) return;
    setState(() {
      if (index == null) {
        _profiles.add({...result, 'createdAt': DateTime.now().toIso8601String()});
      } else {
        _profiles[index] = {..._profiles[index], ...result};
      }
    });
    await _save();
  }

  void _openProfile(Map<String, dynamic> profile) {
    final name = profile['name'] as String? ?? 'Perfil';
    final mods = <String>[
      if (profile['onePlayer'] == true) 'OnePlayer',
      if (profile['color'] == true) 'Color',
    ];
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFF111111),
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 22, 20, 24),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              const Icon(Icons.folder_special, color: Colors.white, size: 25),
              const SizedBox(width: 10),
              Expanded(child: Text(name, style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w900))),
              IconButton(onPressed: () => Navigator.pop(sheetContext), icon: const Icon(Icons.close)),
            ]),
            const SizedBox(height: 8),
            const Text('Mods selecionados neste perfil', style: TextStyle(color: Colors.white60, fontSize: 12)),
            const SizedBox(height: 10),
            if (mods.isEmpty)
              const Text('Nenhum mod selecionado.', style: TextStyle(color: Colors.white70))
            else
              Wrap(spacing: 8, children: mods.map((m) => Chip(label: Text(m), backgroundColor: const Color(0xFF252525))).toList()),
            const SizedBox(height: 18),
            FilledButton.icon(
              onPressed: () {
                Navigator.pop(sheetContext);
                Navigator.of(context).push(MaterialPageRoute(
                  builder: (_) => VirtualEnvironmentPage(profileName: name, selectedMods: mods),
                ));
              },
              icon: const Icon(Icons.play_arrow_rounded),
              label: const Text('Iniciar'),
              style: FilledButton.styleFrom(backgroundColor: Colors.white, foregroundColor: Colors.black, padding: const EdgeInsets.symmetric(vertical: 14)),
            ),
            const SizedBox(height: 8),
            const Text('A inicialização com DLLs depende da integração do runtime Windows (BepInEx/FusionCore).', textAlign: TextAlign.center, style: TextStyle(color: Colors.white38, fontSize: 10)),
          ]),
        ),
      ),
    );
  }

  Future<void> _delete(int index) async {
    final yes = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
      title: const Text('Excluir perfil?'),
      content: Text('O perfil "${_profiles[index]['name']}" será removido deste aparelho.'),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')), FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Excluir'))],
    ));
    if (yes == true) {
      setState(() => _profiles.removeAt(index));
      await _save();
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: const Color(0xFF080808),
    body: SafeArea(child: ListView(padding: const EdgeInsets.fromLTRB(20, 16, 20, 28), children: [
      const Text('Perfis de Mods', style: TextStyle(fontSize: 27, fontWeight: FontWeight.w900)),
      const SizedBox(height: 5),
      const Text('Crie configurações independentes com nome, ícone e mods selecionados.', style: TextStyle(color: Colors.white60)),
      const SizedBox(height: 18),
      FilledButton.icon(onPressed: () => _edit(), icon: const Icon(Icons.add), label: const Text('Criar perfil')),
      const SizedBox(height: 16),
      if (_loading) const Center(child: CircularProgressIndicator())
      else if (_profiles.isEmpty)
        const Padding(padding: EdgeInsets.all(24), child: Text('Nenhum perfil criado ainda.', textAlign: TextAlign.center, style: TextStyle(color: Colors.white60)))
      else
        LayoutBuilder(builder: (context, constraints) {
          final columns = constraints.maxWidth >= 1050 ? 3 : constraints.maxWidth >= 620 ? 2 : 1;
          return GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: _profiles.length,
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: columns,
              mainAxisExtent: 112,
              crossAxisSpacing: 12,
              mainAxisSpacing: 10,
            ),
            itemBuilder: (context, i) {
              final p = _profiles[i];
              final iconIndex = (p['icon'] as int? ?? 0).clamp(0, _icons.length - 1);
              return Card(
                color: const Color(0xFF151515),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: () => _openProfile(p),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
                    child: Row(children: [
                      CircleAvatar(backgroundColor: const Color(0xFF292929), child: Icon(_icons[iconIndex], color: Colors.white)),
                      const SizedBox(width: 12),
                      Expanded(child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(p['name'] as String? ?? 'Perfil', style: const TextStyle(fontWeight: FontWeight.w800)),
                          const SizedBox(height: 4),
                          Text('OnePlayer: ${p['onePlayer'] == true ? 'Ativo' : 'Inativo'} • Color: ${p['color'] == true ? 'Ativo' : 'Inativo'}', style: const TextStyle(color: Colors.white60, fontSize: 11)),
                        ],
                      )),
                      PopupMenuButton<String>(
                        onSelected: (v) { if (v == 'edit') _edit(existing: p, index: i); if (v == 'delete') _delete(i); },
                        itemBuilder: (_) => const [
                          PopupMenuItem(value: 'edit', child: Text('Editar')),
                          PopupMenuItem(value: 'delete', child: Text('Excluir')),
                        ],
                      ),
                      const Icon(Icons.chevron_right, color: Colors.white54),
                    ]),
                  ),
                ),
              );
            },
          );
        }),
      const SizedBox(height: 12),
      const Text('Toque em um perfil para conferir os mods e iniciar.', style: TextStyle(color: Colors.white54, fontSize: 12)),
    ])),
  );
}
