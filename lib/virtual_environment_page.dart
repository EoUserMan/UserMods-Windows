import 'package:flutter/material.dart';
import 'windows_game_service.dart';

class VirtualEnvironmentPage extends StatefulWidget {
  final String profileName;
  final List<String> selectedMods;
  const VirtualEnvironmentPage({super.key, this.profileName='Perfil', this.selectedMods=const []});
  @override
  State<VirtualEnvironmentPage> createState()=>_VirtualEnvironmentPageState();
}
class _VirtualEnvironmentPageState extends State<VirtualEnvironmentPage> {
  bool _checking=true;
  WindowsGameInstallation? _game;
  String _status='Procurando Among Us para Windows...';
  String? _error;
  @override
  void initState(){super.initState();_inspect();}
  Future<void> _inspect() async {
    setState(()=>_checking=true);
    try {
      final found=await WindowsGameService.findAmongUs();
      if(!mounted)return;
      setState((){_game=found;_status=found==null
        ? 'Among Us não foi encontrado. Instale o jogo ou selecione a pasta correta.'
        : 'Among Us encontrado. O runtime Windows ainda precisa ser preparado.';_error=null;});
    } catch(e) { if(mounted)setState(()=>_error=e.toString()); }
    finally {if(mounted)setState(()=>_checking=false);}
  }
  @override
  Widget build(BuildContext context){
    const white=Colors.white, muted=Color(0xFF9A9A9A);
    return Scaffold(backgroundColor:const Color(0xFF050505),body:SafeArea(child:Padding(
      padding:const EdgeInsets.all(28),child:Center(child:ConstrainedBox(constraints:const BoxConstraints(maxWidth:900),child:Column(
        mainAxisAlignment:MainAxisAlignment.center,crossAxisAlignment:CrossAxisAlignment.stretch,children:[
          Row(children:[IconButton(onPressed:()=>Navigator.of(context).maybePop(),icon:const Icon(Icons.arrow_back,color:white)),Expanded(child:Text('UserMods • ${widget.profileName}',style:const TextStyle(color:white,fontSize:20,fontWeight:FontWeight.w900)))]),
          const SizedBox(height:28),
          const Icon(Icons.desktop_windows_rounded,color:white,size:64),
          const SizedBox(height:14),
          const Text('AMBIENTE WINDOWS',textAlign:TextAlign.center,style:TextStyle(color:white,fontSize:24,fontWeight:FontWeight.w900)),
          const SizedBox(height:8),
          Text('Mods selecionados: ${widget.selectedMods.isEmpty?'Nenhum':widget.selectedMods.join(', ')}',textAlign:TextAlign.center,style:const TextStyle(color:muted)),
          const SizedBox(height:28),
          Container(padding:const EdgeInsets.all(18),decoration:BoxDecoration(color:const Color(0xFF151515),borderRadius:BorderRadius.circular(16),border:Border.all(color:Colors.white24)),child:Row(children:[
            Icon(_checking?Icons.sync:_game!=null?Icons.check_circle:Icons.info_outline,color:white),
            const SizedBox(width:12),Expanded(child:Text(_status,style:const TextStyle(color:white,fontSize:14))),
            if(_checking)const SizedBox(width:18,height:18,child:CircularProgressIndicator(strokeWidth:2,color:white))
          ])),
          if(_game!=null)...[
            const SizedBox(height:12),
            SelectableText(_game!.executable.path,style:const TextStyle(color:muted,fontSize:11)),
          ],
          if(_error!=null)Padding(padding:const EdgeInsets.only(top:12),child:Text(_error!,style:const TextStyle(color:Colors.redAccent))),
          const SizedBox(height:20),
          FilledButton.icon(onPressed:_checking?_inspect:null,icon:const Icon(Icons.refresh),label:const Text('Verificar novamente'),style:FilledButton.styleFrom(backgroundColor:white,foregroundColor:Colors.black,padding:const EdgeInsets.all(15))),
          const SizedBox(height:12),
          const Text('A detecção já está preparada para Windows/Winlator. O botão de iniciar ficará indisponível até a integração segura do ambiente virtual e do BepInEx/FusionCore; o UserMods não abrirá o Among Us original diretamente.',textAlign:TextAlign.center,style:TextStyle(color:muted,fontSize:11,height:1.5))
        ]))))));
  }
}