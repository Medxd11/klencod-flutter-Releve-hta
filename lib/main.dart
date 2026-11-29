import 'dart:convert';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import 'package:excel/excel.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

const usersFileId = '<ID_FICHIER_UTILISATEURS>'; // À remplacer par l'ID Google Drive.
const blue = Color(0xFF1D5B88);
const fields = <String, List<String>>{
  'Puissance': ['PAIHL','PAIHP','PAIHC'],
  'Energie Active': ['EAITT','EAIHL','EAIHP','EAIHC'],
  'Energie Reactive': ['ERITT','ERIHL','ERIHP','ERIHC'],
  "Horaire": ['HU'],
  'Phases': ['EAIPH1','EAIPH2','EAIPH3'],
  'EX_phases': ['EAEPH1','EAEPH2','EAEPH3'],
  'Export Active': ['EAETT','EAEHL','EAEHP','EAEHC'],
};
const anomalies = [
  'RAS','Compteur endommagé','Compteur à l’intérieur','Compteur inaccessible',
  'Compteur introuvable','Compteur arrêté','Affichage illisible','Scellé manquant',
  'Scellé endommagé','Coffret fermé / sans clé','Branchement non conforme',
  'Client absent','Accès refusé','Fraude suspectée','Autre…'
];
String norm(String s) => s.toLowerCase().trim()
    .replaceAll(RegExp(r'[àáâä]'),'a').replaceAll(RegExp(r'[éèêë]'),'e')
    .replaceAll(RegExp(r'[îï]'),'i').replaceAll(RegExp(r'[ôö]'),'o')
    .replaceAll(RegExp(r'[ùûü]'),'u').replaceAll('ç','c')
    .replaceAll(RegExp(r'[^a-z0-9]'),'');
String digest(String s) => sha256.convert(utf8.encode(s)).toString();

class Client {
  Client(this.nom, this.contrat, this.mode, this.compteur, this.sCompteur,
      this.adresse, this.commune, {Map<String,String>? values, this.anomalie='RAS', this.dateLecture='' })
      : values = values ?? {};
  String nom, contrat, mode, compteur, sCompteur, adresse, commune, anomalie, dateLecture;
  Map<String,String> values;
  bool get done => dateLecture.isNotEmpty && values.values.every((v)=>v.trim().isNotEmpty);
  Map<String,dynamic> toJson()=>{'nom':nom,'contrat':contrat,'mode':mode,'compteur':compteur,
    'sCompteur':sCompteur,'adresse':adresse,'commune':commune,'values':values,
    'anomalie':anomalie,'dateLecture':dateLecture};
  factory Client.fromJson(Map<String,dynamic> j)=>Client(
    '${j['nom']??''}','${j['contrat']??''}','${j['mode']??'10'}',
    '${j['compteur']??''}','${j['sCompteur']??'0'}','${j['adresse']??''}',
    '${j['commune']??''}',values: Map<String,String>.from(j['values']??{}),
    anomalie:'${j['anomalie']??'RAS'}',dateLecture:'${j['dateLecture']??''}');
}

void main()=>runApp(const ReleveApp());
class ReleveApp extends StatelessWidget {
  const ReleveApp({super.key});
  @override Widget build(BuildContext context)=>MaterialApp(
    debugShowCheckedModeBanner:false, title:'Relevé HTA',
    theme:ThemeData(useMaterial3:true,colorScheme:ColorScheme.fromSeed(seedColor:blue),
      scaffoldBackgroundColor:const Color(0xFFEEF3F8), inputDecorationTheme:const InputDecorationTheme(
        border:OutlineInputBorder(),filled:true,fillColor:Colors.white)),
    home:const LoginPage());
}

class Store {
  static late SharedPreferences p;
  static const ck='clients_hta', uk='users_cache', sk='session_user', lk='last_drive_id';
  static Future<void> init() async { p=await SharedPreferences.getInstance(); }
  static List<Client> get clients {
    try { return (jsonDecode(p.getString(ck)??'[]') as List).map((e)=>Client.fromJson(Map<String,dynamic>.from(e))).toList(); }
    catch(_){return [];}
  }
  static Future<void> saveClients(List<Client> c)=>p.setString(ck,jsonEncode(c.map((e)=>e.toJson()).toList()));
  static Future<void> saveUsers(List<Map<String,String>> u)=>p.setString(uk,jsonEncode(u));
  static List<Map<String,String>> get users {
    try{return (jsonDecode(p.getString(uk)??'[]') as List).map((e)=>Map<String,String>.from(e)).toList();}catch(_){return [];}
  }
}

class LoginPage extends StatefulWidget { const LoginPage({super.key}); @override State<LoginPage> createState()=>_LoginPageState(); }
class _LoginPageState extends State<LoginPage> {
  final mat=TextEditingController(), pwd=TextEditingController(); bool hide=true,busy=false; String error='';
  @override void initState(){super.initState(); _restore();}
  Future<void> _restore() async { await Store.init(); final s=Store.p.getString(Store.sk); if(s!=null&&mounted) Navigator.pushReplacement(context,MaterialPageRoute(builder:(_)=>HomePage(user:s))); }
  Future<List<Map<String,String>>> _loadUsers() async {
    if(usersFileId.startsWith('<')) return Store.users;
    final u=Uri.parse('https://drive.google.com/uc?export=download&id=$usersFileId');
    final r=await http.get(u); if(r.statusCode!=200) throw Exception('Téléchargement des utilisateurs impossible (${r.statusCode}).');
    final bytes=r.bodyBytes;
    if(bytes.length>2 && bytes[0]==0x50 && bytes[1]==0x4b){
      final book=Excel.decodeBytes(bytes); final sheet=book.tables.values.first;
      final rows=sheet.rows.map((r)=>r.map((c)=>c?.value?.toString()??'').toList()).toList();
      return _usersFromRows(rows);
    }
    final csv=const Utf8Decoder(allowMalformed:true).convert(bytes);
    return _usersFromRows(_parseCsv(csv));
  }
  List<Map<String,String>> _usersFromRows(List<List<String>> rows) {
    if(rows.isEmpty)return [];
    final h=rows.first.map(norm).toList();
    int ix(List<String> names)=>h.indexWhere((x)=>names.contains(x));
    final ni=ix(['nom','name']), mi=ix(['matricule','mat']), pi=ix(['motdepasse','mdp','password']);
    if(ni<0||mi<0||pi<0) throw Exception('Colonnes utilisateurs requises : Nom, Matricule, Mot de passe.');
    return rows.skip(1).where((r)=>r.length>pi).map((r)=>{'nom':r[ni],'matricule':r[mi],'password':r[pi]}).toList();
  }
  Future<void> login() async {
    setState(()=>{busy=true,error=''});
    try {
      List<Map<String,String>> users;
      try { users=await _loadUsers(); if(users.isNotEmpty) await Store.saveUsers(users); }
      catch(e){ if(Store.users.isEmpty) rethrow; users=Store.users; }
      final matches=users.where((x)=>norm(x['matricule']??'')==norm(mat.text)); final u=matches.isEmpty?null:matches.first;
      if(u==null || (u['password']!=pwd.text && digest(u['password']??'')!=pwd.text))
        throw Exception('Matricule ou mot de passe incorrect.');
      await Store.p.setString(Store.sk,u['nom']??mat.text);
      if(mounted) Navigator.pushReplacement(context,MaterialPageRoute(builder:(_)=>HomePage(user:u['nom']??mat.text)));
    } catch(e){setState(()=>error=e.toString().replaceFirst('Exception: ',''));
    } finally {if(mounted)setState(()=>busy=false);}
  }
  @override Widget build(BuildContext context)=>Scaffold(body:Center(child:SingleChildScrollView(
    padding:const EdgeInsets.all(24),child:ConstrainedBox(constraints:const BoxConstraints(maxWidth:420),child:Card(
      elevation:3,child:Padding(padding:const EdgeInsets.all(24),child:Column(mainAxisSize:MainAxisSize.min,children:[
        const Icon(Icons.electric_meter,size:58,color:blue),const SizedBox(height:12),
        const Text('Relevé HTA',style:TextStyle(fontSize:28,fontWeight:FontWeight.bold,color:blue)),
        const Text('By EL HANSALI AHMED'),const SizedBox(height:28),
        TextField(controller:mat,decoration:const InputDecoration(labelText:'Matricule',prefixIcon:Icon(Icons.badge))),
        const SizedBox(height:12),TextField(controller:pwd,obscureText:hide,decoration:InputDecoration(labelText:'Mot de passe',prefixIcon:const Icon(Icons.lock),suffixIcon:IconButton(icon:Icon(hide?Icons.visibility:Icons.visibility_off),onPressed:()=>setState(()=>hide=!hide)))),
        if(error.isNotEmpty) Padding(padding:const EdgeInsets.only(top:12),child:Text(error,style:const TextStyle(color:Colors.red))),
        const SizedBox(height:20),SizedBox(width:double.infinity,child:FilledButton(onPressed:busy?null:login,child:Text(busy?'Connexion…':'Se connecter')))
      ])))))));
}

// Petit lecteur CSV compatible avec les guillemets et les séparateurs virgule/point-virgule.
List<List<String>> _parseCsv(String s) {
  final delimiter=s.split('\n').first.contains(';')?';':',';
  final rows=<List<String>>[]; var row=<String>[]; var cell=StringBuffer(); bool quoted=false;
  for(var i=0;i<s.length;i++){final c=s[i];
    if(c=='"'){if(quoted&&i+1<s.length&&s[i+1]=='"'){cell.write('"');i++;}else{quoted=!quoted;}}
    else if(c==delimiter&&!quoted){row.add(cell.toString().trim());cell=StringBuffer();}
    else if((c=='\n'||c=='\r')&&!quoted){if(c=='\r'&&i+1<s.length&&s[i+1]=='\n')i++;row.add(cell.toString().trim());cell=StringBuffer();if(row.any((x)=>x.isNotEmpty))rows.add(row);row=[];}
    else{cell.write(c);}
  }
  row.add(cell.toString().trim());if(row.any((x)=>x.isNotEmpty))rows.add(row);return rows;
}

class HomePage extends StatefulWidget { const HomePage({super.key,required this.user}); final String user; @override State<HomePage> createState()=>_HomePageState(); }
class _HomePageState extends State<HomePage> {
  List<Client> clients= []; final search=TextEditingController();
  @override void initState(){super.initState();clients=Store.clients;}
  Future<void> persist()=>Store.saveClients(clients);
  Future<void> importClients() async {
    final ctrl=TextEditingController(text:Store.p.getString(Store.lk)??'');
    final id=await showDialog<String>(context:context,builder:(c)=>AlertDialog(title:const Text('Importer les clients'),content:TextField(controller:ctrl,decoration:const InputDecoration(labelText:'ID ou lien Google Drive')),actions:[TextButton(onPressed:()=>Navigator.pop(c),child:const Text('Annuler')),FilledButton(onPressed:()=>Navigator.pop(c,ctrl.text.trim()),child:const Text('Importer'))]));
    if(id==null||id.isEmpty)return;
    try{
      final fileId=RegExp(r'/d/([a-zA-Z0-9_-]+)').firstMatch(id)?.group(1)??id;
      await Store.p.setString(Store.lk,fileId);
      final r=await http.get(Uri.parse('https://drive.google.com/uc?export=download&id=$fileId'));
      if(r.statusCode!=200)throw Exception('Erreur HTTP ${r.statusCode}');
      List<List<String>> rows;
      if(r.bodyBytes.length>2&&r.bodyBytes[0]==0x50&&r.bodyBytes[1]==0x4b){
        final book=Excel.decodeBytes(r.bodyBytes); final sh=book.tables.values.first;
        rows=sh.rows.map((rr)=>rr.map((c)=>c?.value?.toString()??'').toList()).toList();
      } else { rows=_parseCsv(utf8.decode(r.bodyBytes,allowMalformed:true)); }
      if(rows.length<2)throw Exception('Le fichier ne contient aucune ligne client.');
      final headers=rows.first.map(norm).toList();
      int col(List<String> keys)=>headers.indexWhere(keys.contains);
      final ni=col(['nom','name']), ci=col(['contrat','contract']), mo=col(['mode']), cp=col(['compteur','cpt','ncompteur']),
        si=col(['scompteur']), ai=col(['adresse','address']), co=col(['commune','city']);
      if(ni<0||ci<0||cp<0)throw Exception('Colonnes obligatoires manquantes : nom, contrat, compteur.');
      final fresh=<Client>[];
      for(final row in rows.skip(1)){
        String v(int i,[String d=''])=>i>=0&&i<row.length?row[i]:d;
        if(v(ni).isEmpty)continue;
        fresh.add(Client(v(ni),v(ci),v(mo,'10'),v(cp),v(si,'0'),v(ai),v(co)));
      }
      setState(()=>clients=fresh);await persist();
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('${fresh.length} clients importés.')));
    }catch(e){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('Échec import : $e')));}
  }
  Future<void> export() async {
    final chosen=clients.where((c)=>c.values.values.any((v)=>v.trim().isNotEmpty)||c.done).toList();
    if(chosen.isEmpty){ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Aucune saisie à exporter.')));return;}
    final headers=['Nom','Contract','N° compteur','Type','Date de lecture','EAIHL','EAIHP','EAIHC','EAITT','ERIHL','ERIHP','ERIHC','ERITT','EAEHL','EAEHP','EAEHC','EAETT','HU','PAIHL','PAIHP','PAIHC','EAIPH1','EAIPH2','EAIPH3','EAEPH1','EAEPH2','EAEPH3','Anomalie'];
    final keys=['EAIHL','EAIHP','EAIHC','EAITT','ERIHL','ERIHP','ERIHC','ERITT','EAEHL','EAEHP','EAEHC','EAETT','HU','PAIHL','PAIHP','PAIHC','EAIPH1','EAIPH2','EAIPH3','EAEPH1','EAEPH2','EAEPH3'];
    final book=Excel.createExcel(); final sheet=book['Relevé'];
    sheet.appendRow(headers.map((x)=>TextCellValue(x)).toList());
    for(final c in chosen){
      final date=c.dateLecture.isEmpty?'':c.dateLecture.replaceFirst('T',' ');
      final row=<CellValue?>[TextCellValue(c.nom),TextCellValue(c.contrat),TextCellValue(c.compteur),TextCellValue(c.mode),TextCellValue(date)];
      for(final k in keys){final v=c.values[k]??''; row.add(v.isEmpty?TextCellValue(''): (double.tryParse(v.replaceAll(',','.'))!=null?DoubleCellValue(double.parse(v.replaceAll(',','.'))):TextCellValue(v)));}
      row.add(TextCellValue(c.anomalie.isEmpty?'RAS':c.anomalie));sheet.appendRow(row);
    }
    final bytes=book.encode()!; final now=DateTime.now();
    final name='${now.day.toString().padLeft(2,'0')}${now.month.toString().padLeft(2,'0')}${(now.year%100).toString().padLeft(2,'0')}${now.hour.toString().padLeft(2,'0')}${now.minute.toString().padLeft(2,'0')}.xlsx';
    final action=await showDialog<String>(context:context,builder:(c)=>AlertDialog(title:const Text('Fichier Excel généré'),content:Text('$name · ${chosen.length} clients · ${(bytes.length/1024).toStringAsFixed(1)} Ko'),actions:[
      TextButton(onPressed:()=>Navigator.pop(c,'share'),child:const Text('Partager vers une application')),
      FilledButton(onPressed:()=>Navigator.pop(c,'save'),child:const Text('Enregistrer dans le stockage'))]));
    if(action=='share') await Share.shareXFiles([XFile.fromData(Uint8List.fromList(bytes),name:name,mimeType:'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet')],text:'Relevé HTA');
    if(action=='save'){
      final path=await FilePicker.platform.saveFile(dialogTitle:'Enregistrer le relevé',fileName:name,bytes:Uint8List.fromList(bytes));
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(path==null?'Enregistrement annulé':'Fichier enregistré : $path')));
    }
  }
  Future<void> logout() async {final ok=await confirm('Se déconnecter ?');if(ok){await Store.p.remove(Store.sk);if(mounted)Navigator.pushAndRemoveUntil(context,MaterialPageRoute(builder:(_)=>const LoginPage()),(_)=>false);}}
  Future<bool> confirm(String s) async => await showDialog<bool>(context:context,builder:(c)=>AlertDialog(title:Text(s),actions:[TextButton(onPressed:()=>Navigator.pop(c,false),child:const Text('Annuler')),FilledButton(onPressed:()=>Navigator.pop(c,true),child:const Text('Confirmer'))]))??false;
  Future<void> reset() async {if(await confirm('Réinitialiser l’application ?')){clients=[];await persist();setState((){});}}
  @override Widget build(BuildContext context){
    final q=norm(search.text); final filtered=clients.where((c)=>norm([c.nom,c.contrat,c.compteur,c.mode,c.adresse,c.commune].join(' ')).contains(q)).toList();
    final done=clients.where((c)=>c.done).length; final pct=clients.isEmpty?0:done/clients.length;
    return Scaffold(
      drawer:Drawer(child:ListView(children:[DrawerHeader(decoration:const BoxDecoration(gradient:LinearGradient(colors:[blue,Color(0xFF2F86B8)])),child:Column(crossAxisAlignment:CrossAxisAlignment.start,mainAxisAlignment:MainAxisAlignment.end,children:[const Text('Relevé HTA',style:TextStyle(color:Colors.white,fontSize:22)),Text('${widget.user} · ${Store.p.getString(Store.sk)??''}',style:const TextStyle(color:Colors.white))])),
        ListTile(leading:const Icon(Icons.file_open),title:const Text('Importer le fichier'),onTap:(){Navigator.pop(context);importClients();}),
        ListTile(leading:const Icon(Icons.file_download),title:const Text('Exporter le Relevé'),onTap:(){Navigator.pop(context);export();}),
        ListTile(leading:const Icon(Icons.logout),title:const Text('Se déconnecter'),onTap:(){Navigator.pop(context);logout();})])),
      body:CustomScrollView(slivers:[
        SliverAppBar(pinned:true,expandedHeight:125,backgroundColor:blue,foregroundColor:Colors.white,
          title:const Text('Relevé HTA'), flexibleSpace:FlexibleSpaceBar(background:Container(decoration:const BoxDecoration(gradient:LinearGradient(colors:[blue,Color(0xFF2F86B8)])),padding:const EdgeInsets.fromLTRB(20,85,20,8),alignment:Alignment.bottomLeft,child:Text('By EL HANSALI AHMED · Bonjour, ${widget.user}',style:const TextStyle(color:Colors.white)))),
          leading:GestureDetector(onLongPress:reset,child:Builder(builder:(c)=>IconButton(icon:const Icon(Icons.menu),onPressed:()=>Scaffold.of(c).openDrawer())))),
        SliverToBoxAdapter(child:Padding(padding:const EdgeInsets.all(16),child:Card(child:Padding(padding:const EdgeInsets.all(16),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
          Row(mainAxisAlignment:MainAxisAlignment.spaceBetween,children:[const Text('Taux de relevé',style:TextStyle(fontWeight:FontWeight.bold)),Text('$done / ${clients.length}')]),
          const SizedBox(height:8),Text('${(pct*100).toStringAsFixed(0)}%',style:const TextStyle(fontSize:28,fontWeight:FontWeight.bold,color:blue)),
          LinearProgressIndicator(value:pct,minHeight:8,borderRadius:BorderRadius.circular(8))
        ]))))),
        SliverToBoxAdapter(child:Padding(padding:const EdgeInsets.symmetric(horizontal:16),child:TextField(controller:search,onChanged:(_)=>setState((){}),decoration:InputDecoration(hintText:'Rechercher un client…',prefixIcon:const Icon(Icons.search),suffixIcon:IconButton(icon:const Icon(Icons.close),onPressed:(){search.clear();setState((){});}))))),
        if(filtered.isEmpty) const SliverToBoxAdapter(child:Padding(padding:EdgeInsets.all(30),child:Center(child:Text('Aucun résultat'))))
        else SliverList(delegate:SliverChildBuilderDelegate((c,i){final cl=filtered[i];return Card(margin:const EdgeInsets.fromLTRB(16,8,16,4),child:ListTile(
          leading:CircleAvatar(backgroundColor:cl.done?Colors.green:blue,child:Text('Cpt',style:const TextStyle(color:Colors.white,fontSize:11))),
          title:Container(color:cl.sCompteur=='1'?Colors.orange.shade100:null,padding:const EdgeInsets.symmetric(vertical:3),child:Text(cl.nom,style:const TextStyle(fontWeight:FontWeight.bold))),
          subtitle:Text('Contrat : ${cl.contrat}\n${cl.adresse}${cl.commune.isEmpty?'':', ${cl.commune} }'),
          trailing:Column(mainAxisAlignment:MainAxisAlignment.center,children:[Text('Type ${cl.mode}'),if(cl.done)const Icon(Icons.check_circle,color:Colors.green)]),
          onTap:() async {await Navigator.push(context,MaterialPageRoute(builder:(_)=>EntryPage(client:cl,onChanged:(){persist();setState((){});})));setState((){});}
        ));},childCount:filtered.length))
      ]));
  }
}

class EntryPage extends StatefulWidget {const EntryPage({super.key,required this.client,required this.onChanged});final Client client;final VoidCallback onChanged;@override State<EntryPage> createState()=>_EntryPageState();}
class _EntryPageState extends State<EntryPage>{
  late List<String> pages; int page=0; final controllers=<String,TextEditingController>{};
  @override void initState(){super.initState();pages=fields.keys.where((k)=>k!='Horaire'||widget.client.mode!='11').toList()..add('Anomalie');for(final k in fields.values.expand((x)=>x)){controllers[k]=TextEditingController(text:widget.client.values[k]??'');}}
  @override void dispose(){for(final c in controllers.values)c.dispose();super.dispose();}
  void saveDraft(){widget.client.values={for(final e in controllers.entries)e.key:e.value.text};widget.onChanged();}
  List<String> requiredEmpty()=>fields.entries.where((e)=>e.key!='Horaire'||widget.client.mode!='11').expand((e)=>e.value).where((k)=>(controllers[k]?.text.trim()??'').isEmpty).toList();
  double? val(String k)=>double.tryParse((controllers[k]?.text??'').replaceAll(',','.'));
  String check(String total,List<String> parts){final a=val(total);final nums=parts.map(val).toList();if(a==null||nums.any((x)=>x==null))return 'Saisie incomplète';final diff=(a-nums.cast<double>().fold(0,(x,y)=>x+y)).abs();return diff<=2?'✓ OK':'⚠ Attention · écart ${diff.toStringAsFixed(2)}';}
  List<String> warnings()=>[
    check('EAITT',['EAIHL','EAIHP','EAIHC']),
    check('ERITT',['ERIHL','ERIHP','ERIHC']),
    check('EAETT',['EAEHL','EAEHP','EAEHC']),
    check('EAITT',['EAIPH1','EAIPH2','EAIPH3']),
    check('EAETT',['EAEPH1','EAEPH2','EAEPH3']),
  ];
  Future<void> finish() async {
    final empty=requiredEmpty();if(empty.isNotEmpty){showDialog(context:context,builder:(c)=>AlertDialog(title:const Text('Pages à compléter'),content:Text('Champs manquants : ${empty.join(', ')}'),actions:[TextButton(onPressed:()=>Navigator.pop(c),child:const Text('OK'))]));return;}
    final bad=warnings().where((w)=>w.startsWith('⚠')).toList();
    if(bad.isNotEmpty && !(await showDialog<bool>(context:context,builder:(c)=>AlertDialog(title:const Text('Terminer quand même ?'),content:Text(bad.join('\n')),actions:[TextButton(onPressed:()=>Navigator.pop(c,false),child:const Text('Corriger')),FilledButton(onPressed:()=>Navigator.pop(c,true),child:const Text('Terminer quand même'))])))!)return;
    saveDraft();final now=DateTime.now();widget.client.dateLecture='${now.year.toString().padLeft(4,'0')}-${now.month.toString().padLeft(2,'0')}-${now.day.toString().padLeft(2,'0')}T${now.hour.toString().padLeft(2,'0')}:${now.minute.toString().padLeft(2,'0')}';
    widget.onChanged();if(mounted)Navigator.pop(context);
  }
  @override Widget build(BuildContext context){final name=pages[page];final keys=fields[name]??[];
    return Scaffold(appBar:AppBar(title:Text('${page+1} / ${pages.length}')),body:Column(children:[
      Container(width:double.infinity,color:widget.client.sCompteur=='1'?Colors.orange.shade100:blue,padding:const EdgeInsets.all(16),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
        Text(widget.client.nom,style:const TextStyle(fontWeight:FontWeight.bold,fontSize:20)),Text('Contrat : ${widget.client.contrat} · Cpt : ${widget.client.compteur} · Type : ${widget.client.mode}'),
        Text('${widget.client.adresse}, ${widget.client.commune}')
      ])),
      Expanded(child:ListView(padding:const EdgeInsets.all(16),children:[
        Text(name,style:const TextStyle(fontSize:22,fontWeight:FontWeight.bold,color:blue)),
        if(name=='Anomalie') ...[
          DropdownButtonFormField<String>(value:anomalies.contains(widget.client.anomalie)?widget.client.anomalie:'RAS',items:anomalies.map((a)=>DropdownMenuItem(value:a,child:Text(a))).toList(),onChanged:(v){setState(()=>widget.client.anomalie=v??'RAS');}),
          if(widget.client.anomalie=='Autre…')TextField(decoration:const InputDecoration(labelText:'Préciser l’anomalie'),onChanged:(v)=>widget.client.anomalie=v)
        ] else ...keys.map((k)=>Padding(padding:const EdgeInsets.only(top:12),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
          Chip(label:Text(k),backgroundColor:const Color(0xFFDCECF7)),
          TextField(controller:controllers[k],keyboardType:const TextInputType.numberWithOptions(decimal:true,signed:false),decoration:const InputDecoration(hintText:'Valeur numérique'),onChanged:(_){saveDraft();setState((){});})
        ]))),
        if(name=='Anomalie') ...warnings().map((w)=>Padding(padding:const EdgeInsets.only(top:8),child:Text(w,style:TextStyle(color:w.startsWith('⚠')?Colors.red:Colors.green))))
      ])),
      SafeArea(child:Padding(padding:const EdgeInsets.all(12),child:Row(children:[
        OutlinedButton(onPressed:page==0?null:(){saveDraft();setState(()=>page--);},child:const Text('Précédent')),
        const Spacer(),if(page<pages.length-1)FilledButton(onPressed:(){saveDraft();setState(()=>page++);},child:const Text('Suivant')) else FilledButton(onPressed:finish,child:const Icon(Icons.check,color:Colors.white))
      ])))
    ]));
  }
}