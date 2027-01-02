import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'offline_store.dart';
import 'offline_sync_banner.dart';
import 'main.dart' show GuildSection, GuildBackdrop, ParchmentPanel, TimberPlaque, timber, paper, parchment, ink, brass, forest, guildButtonStyle;

class QuestBankPage extends StatefulWidget {
  final GuildSection section;
  const QuestBankPage({super.key, required this.section});
  @override
  State<QuestBankPage> createState() => _QuestBankPageState();
}

class _QuestBankPageState extends State<QuestBankPage> with SingleTickerProviderStateMixin {
  final client = Supabase.instance.client;
  late final TabController tabs = TabController(length: 3, vsync: this);
  String? familyId, loadError;
  String currentUser = '';
  bool loading = true, isParent = false;
  List<Map<String,dynamic>> members=[], quests=[], accounts=[], rewards=[], ledger=[], purchases=[];
  RealtimeChannel? channel;

  @override
  void initState(){super.initState();load();}
  @override
  void dispose(){tabs.dispose();if(channel!=null)client.removeChannel(channel!);super.dispose();}
  List<Map<String,dynamic>> maps(dynamic v)=>(v as List).map((e)=>Map<String,dynamic>.from(e as Map)).toList();

  Future<void> load() async {
    if(mounted)setState(()=>loading=true);
    try{
      final user=client.auth.currentUser;
      if(user==null)throw Exception('You are signed out.');
      currentUser=user.id;
      final store=OfflineStore.instance;
      String? id;
      String role='offline';
      try{
        final m=await client.from('family_members').select('family_id,role').eq('user_id',user.id).single();
        id=m['family_id'].toString();role=m['role'].toString();
        await store.saveFamilyId(user.id,id);
      }catch(e){
        if(!store.isNetworkFailure(e))rethrow;
        id=await store.readFamilyId(user.id);
        if(id==null)rethrow;
      }
      store.startAutomaticSync(user.id,id);
      await store.syncPending(user.id,id);
      List<List<Map<String,dynamic>>> data;
      try{
        final r=await Future.wait([
          client.from('family_members').select().eq('family_id',id).order('created_at'),
          client.from('quests').select().eq('family_id',id).order('created_at',ascending:false),
          client.from('gold_accounts').select().eq('family_id',id),
          client.from('market_rewards').select().eq('family_id',id).order('created_at',ascending:false),
          client.from('gold_ledger').select().eq('family_id',id).order('created_at',ascending:false).limit(100),
          client.from('market_purchases').select().eq('family_id',id).order('purchased_at',ascending:false).limit(100),
        ]);
        data=r.map((rows)=>maps(rows)).toList();
        const tables=['family_members','quests','gold_accounts','market_rewards','gold_ledger','market_purchases'];
        for(var i=0;i<tables.length;i++){
          data[i]=await store.overlayPending(user.id,id,tables[i],data[i]);
          await store.saveRows(user.id,id,tables[i],data[i]);
        }
      }catch(e){
        if(!store.isNetworkFailure(e))rethrow;
        const tables=['family_members','quests','gold_accounts','market_rewards','gold_ledger','market_purchases'];
        data=[];
        for(final table in tables){
          final cached=await store.readRows(user.id,id,table);
          if(cached==null && await store.lastSavedAt(user.id,id,table)==null)rethrow;
          data.add(cached??[]);
        }
      }
      if(role=='offline'){
        final mine=data[0].where((member)=>member['user_id']?.toString()==user.id);
        if(mine.isNotEmpty)role=mine.first['role']?.toString()??role;
      }
      if(!mounted)return;
      setState((){
        familyId=id;isParent=role=='parent';members=data[0];quests=data[1];
        accounts=data[2];rewards=data[3];ledger=data[4];purchases=data[5];
        loading=false;loadError=null;
      });
      subscribe(id);
    }catch(e){if(mounted)setState(() {loading=false;loadError=e.toString();});}
  }

  void subscribe(String id){
    if(channel!=null)client.removeChannel(channel!);
    var c=client.channel('guild-economy-'+id);
    for(final t in ['quests','gold_accounts','gold_ledger','market_rewards','market_purchases','family_members']){
      c=c.onPostgresChanges(event:PostgresChangeEvent.all,schema:'public',table:t,callback:(_){if(mounted)load();});
    }
    channel=c.subscribe();
  }
  void message(String s){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(s)));}
  String rewardTitle(dynamic id){
    for(final r in rewards){if(r['id']==id)return r['title'].toString();}
    return 'Market reward';
  }
  String memberName(String? id){
    final found=members.where((m)=>m['user_id']==id);
    return found.isEmpty?'Unassigned':found.first['display_name'].toString();
  }
  int balance(String type,[String? owner]){
    final found=accounts.where((a)=>a['account_type']==type&&(type=='guild'?a['owner_user_id']==null:a['owner_user_id']==owner));
    return found.isEmpty?0:(found.first['balance'] as num).toInt();
  }

  bool isDateField(String field)=>field.toLowerCase().contains('date')||field.toLowerCase().contains('expiry');

  String displayDate(DateTime? date){
    if(date==null)return 'Choose date';
    const months=['Jan','Feb','Mar','Apr','May','Jun','Jul','Aug','Sep','Oct','Nov','Dec'];
    return date.day.toString().padLeft(2,'0')+' '+months[date.month-1]+' '+date.year.toString();
  }

  Future<DateTime?> chooseDate(DateTime initial)=>showDatePicker(
    context:context,initialDate:initial,firstDate:DateTime(1900),lastDate:DateTime(2100),
    builder:(context,child)=>Theme(
      data:Theme.of(context).copyWith(colorScheme:const ColorScheme.light(
        primary:forest,onPrimary:paper,surface:paper,onSurface:ink)),
      child:child!,
    ),
  );

  Future<Map<String,String>?> form(String title,List<String> fields,{Map<String,String> initial=const {},String? choice,List<String> options=const [],String? selected})async{
    final ctrls={for(final f in fields)f:TextEditingController(text:initial[f]??'')};
    final dates=<String,DateTime?>{
      for(final f in fields)if(isDateField(f))f:DateTime.tryParse(initial[f]??''),
    };
    String? chosen=selected;
    final result=await showDialog<Map<String,String>>(context:context,builder:(d)=>StatefulBuilder(builder:(d,refresh)=>AlertDialog(
      backgroundColor:paper,shape:const RoundedRectangleBorder(borderRadius:BorderRadius.zero,side:BorderSide(color:brass,width:2)),
      title:Text(title,style:const TextStyle(color:ink,fontWeight:FontWeight.bold)),
      content:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[
        for(final f in fields)if(f!=choice)Padding(padding:const EdgeInsets.only(bottom:9),child:
          isDateField(f)
            ? InkWell(
                onTap:()async{
                  final picked=await chooseDate(dates[f]??DateTime.now());
                  if(picked!=null)refresh(()=>dates[f]=DateTime(picked.year,picked.month,picked.day));
                },
                child:InputDecorator(
                  decoration:InputDecoration(
                    labelText:f.replaceAll(RegExp(r'\s*\([^)]*\)'), ''),
                    suffixIcon:Row(mainAxisSize:MainAxisSize.min,children:[
                      if(dates[f]!=null)IconButton(
                        tooltip:'Clear date',icon:const Icon(Icons.clear,color:timber),
                        onPressed:()=>refresh(()=>dates[f]=null)),
                      const Icon(Icons.calendar_month,color:forest),const SizedBox(width:12),
                    ]),
                  ),
                  child:Text(displayDate(dates[f]),style:const TextStyle(color:ink)),
                ),
              )
            : TextField(
                controller:ctrls[f],maxLines:f.toLowerCase().contains('description')?3:1,
                keyboardType:(f.contains('Gold')||f.contains('XP')||f.contains('Price')||f.contains('Stock'))?TextInputType.number:TextInputType.text,
                decoration:InputDecoration(labelText:f),
              ),
        ),
        if(choice!=null)DropdownButtonFormField<String>(value:chosen,decoration:InputDecoration(labelText:choice),
          items:options.map((v)=>DropdownMenuItem(value:v,child:Text(v))).toList(),onChanged:(v)=>refresh(()=>chosen=v)),
      ])),
      actions:[TextButton(onPressed:()=>Navigator.pop(d),child:const Text('CANCEL')),
        ElevatedButton(style:guildButtonStyle,onPressed:(){
          final values=<String,String>{};
          for(final f in fields){
            if(isDateField(f)){
              final date=dates[f];
              values[f]=date==null?'':date.toIso8601String().substring(0,10);
            }else{
              values[f]=ctrls[f]!.text.trim();
            }
          }
          if(choice!=null)values[choice]=chosen??'';
          if(values[fields.first]!.isNotEmpty)Navigator.pop(d,values);
        },child:const Text('SAVE'))],
    )));
    for(final c in ctrls.values){c.dispose();}
    return result;
  }

  Future<void> createQuest()async{
    if(!isParent||familyId==null)return;
    final options=members.map((m)=>m['display_name'].toString()+' | '+m['user_id'].toString()).toList();
    final mine=options.firstWhere((v)=>v.endsWith(currentUser),orElse:()=>options.isEmpty?'':options.first);
    final v=await form('Post a new quest',['Quest title','Description','Due date','Gold reward','XP reward','Assignee'],
      initial:{'Gold reward':'5','XP reward':'10'},choice:'Assignee',options:options,selected:mine);
    if(v==null)return;
    try{
      final assignee=v['Assignee']!.split(' | ').last;
      final due=v['Due date']!;
      final data=<String,dynamic>{
        'id':OfflineStore.instance.newId(),
        'family_id':familyId,'title':v['Quest title'],'description':v['Description'],
        'assigned_to':assignee,'due_at':due.isEmpty?null:DateTime.parse(due).toIso8601String(),
        'gold_reward':int.parse(v['Gold reward']!.isEmpty?'0':v['Gold reward']!),
        'xp_reward':int.parse(v['XP reward']!.isEmpty?'0':v['XP reward']!),
        'gold_destination':'personal','created_by':currentUser,
      };
      final gold=(data['gold_reward'] as int),xp=(data['xp_reward'] as int);
      if((data['title'] as String).trim().isEmpty)throw const FormatException('Enter a quest title.');
      if(gold<0||xp<0)throw const FormatException('Gold and XP cannot be negative.');
      try{await client.from('quests').insert(data);}
      catch(e){
        if(!OfflineStore.instance.isNetworkFailure(e))rethrow;
        await OfflineStore.instance.queueMutation(userId:currentUser,familyId:familyId!,
          table:'quests',operation:'insert',id:data['id'].toString(),data:data);
        message('Quest saved on this device. It will sync when online.');
      }
      await load();
    }catch(e){message('Could not create quest: '+e.toString());}
  }
  Future<void> editQuest(Map<String,dynamic> q)async{
    if(!isParent||familyId==null)return;
    final options=members.map((m)=>m['display_name'].toString()+' | '+m['user_id'].toString()).toList();
    final assigned=q['assigned_to']?.toString();
    final selected=options.firstWhere((v)=>v.endsWith(assigned??''),
      orElse:()=>options.isEmpty?'':options.first);
    final due=q['due_at']==null?'':q['due_at'].toString().substring(0,10);
    final v=await form('Edit quest',['Quest title','Description','Due date','Gold reward','XP reward','Assignee'],
      initial:{'Quest title':q['title']?.toString()??'','Description':q['description']?.toString()??'',
        'Due date':due,'Gold reward':q['gold_reward'].toString(),'XP reward':q['xp_reward'].toString()},
      choice:'Assignee',options:options,selected:selected);
    if(v==null)return;
    try{
      if(v['Quest title']!.trim().isEmpty)throw const FormatException('Enter a quest title.');
      final gold=int.parse(v['Gold reward']!.isEmpty?'0':v['Gold reward']!);
      final xp=int.parse(v['XP reward']!.isEmpty?'0':v['XP reward']!);
      if(gold<0||xp<0)throw const FormatException('Gold and XP cannot be negative.');
      final assignee=v['Assignee']!.split(' | ').last;
      final dueDate=v['Due date']!;
      final patch=<String,dynamic>{
        'title':v['Quest title'],'description':v['Description'],'assigned_to':assignee,
        'due_at':dueDate.isEmpty?null:DateTime.parse(dueDate).toIso8601String(),
        'gold_reward':gold,'xp_reward':xp,
      };
      try{await client.from('quests').update(patch).eq('id',q['id']);}
      catch(e){
        if(!OfflineStore.instance.isNetworkFailure(e))rethrow;
        await OfflineStore.instance.queueMutation(userId:currentUser,familyId:familyId!,
          table:'quests',operation:'update',id:q['id'].toString(),data:patch,base:q);
        message('Quest changes saved on this device. They will sync when online.');
      }
      await load();
    }catch(e){message('Could not update quest: '+e.toString());}
  }
  Future<void> completeQuest(Map<String,dynamic> q)async{
    try{await client.rpc('complete_quest',params:{'quest_id_input':q['id']});await load();message('Quest completed. Rewards added.');}
    catch(e){message('Could not complete quest: '+e.toString());}
  }
  Future<void> cancelQuest(Map<String,dynamic> q)async{
    try{
      try{await client.from('quests').update({'status':'cancelled'}).eq('id',q['id']);}
      catch(e){
        if(!OfflineStore.instance.isNetworkFailure(e))rethrow;
        await OfflineStore.instance.queueMutation(userId:currentUser,familyId:familyId!,
          table:'quests',operation:'update',id:q['id'].toString(),
          data:{'status':'cancelled'},base:q);
        message('Quest cancellation saved on this device. It will sync when online.');
      }
      await load();
    }catch(e){message('Could not cancel quest: '+e.toString());}
  }

  Future<void> createReward()async{
    if(!isParent||familyId==null)return;
    final v=await form('Create a market reward',['Reward name','Description','Price in gold','Stock (blank = unlimited)','Expiry','Available to'],
      choice:'Available to',options:const ['Both','Mum','Dad'],selected:'Both');
    if(v==null)return;
    try{
      final stock=v['Stock (blank = unlimited)']!,expiry=v['Expiry']!;
      final data=<String,dynamic>{
        'id':OfflineStore.instance.newId(),
        'family_id':familyId,'title':v['Reward name'],'description':v['Description'],
        'price':int.parse(v['Price in gold']!),'stock':stock.isEmpty?null:int.parse(stock),
        'expires_at':expiry.isEmpty?null:DateTime.parse(expiry).toIso8601String(),
        'target':v['Available to']!.toLowerCase(),'created_by':currentUser,
      };
      try{await client.from('market_rewards').insert(data);}
      catch(e){
        if(!OfflineStore.instance.isNetworkFailure(e))rethrow;
        await OfflineStore.instance.queueMutation(userId:currentUser,familyId:familyId!,
          table:'market_rewards',operation:'insert',id:data['id'].toString(),data:data);
        message('Reward listing saved on this device. It will sync when online.');
      }
      await load();
    }catch(e){message('Could not create reward: '+e.toString());}
  }
  Future<void> toggleReward(Map<String,dynamic> r)async{
    try{
      try{await client.from('market_rewards').update({'available':r['available']!=true}).eq('id',r['id']);}
      catch(e){
        if(!OfflineStore.instance.isNetworkFailure(e))rethrow;
        await OfflineStore.instance.queueMutation(userId:currentUser,familyId:familyId!,
          table:'market_rewards',operation:'update',id:r['id'].toString(),
          data:{'available':r['available']!=true},base:r);
        message('Reward listing change saved on this device. It will sync when online.');
      }
      await load();
    }catch(e){message('Could not update listing: '+e.toString());}
  }
  Future<void> redeem(Map<String,dynamic> r,String type)async{
    try{await client.rpc('redeem_market_reward',params:{'reward_id_input':r['id'],'account_type_input':type});await load();message('Reward redeemed. Gold deducted.');}
    catch(e){message('Could not redeem reward: '+e.toString());}
  }
  Future<void> refund(Map<String,dynamic> p)async{
    final yes=await showDialog<bool>(context:context,builder:(d)=>AlertDialog(backgroundColor:paper,
      title:const Text('Refund this purchase?',style:TextStyle(color:ink)),
      content:const Text('Gold will be returned and one stock item restored.',style:TextStyle(color:ink)),
      actions:[TextButton(onPressed:()=>Navigator.pop(d,false),child:const Text('KEEP')),
        TextButton(onPressed:()=>Navigator.pop(d,true),child:const Text('REFUND'))]));
    if(yes!=true)return;
    try{await client.rpc('refund_market_purchase',params:{'purchase_id_input':p['id']});await load();}
    catch(e){message('Could not refund purchase: '+e.toString());}
  }

  Widget heading(String s)=>Padding(padding:const EdgeInsets.only(top:9,bottom:8),child:Text(s,style:const TextStyle(color:paper,fontWeight:FontWeight.bold,letterSpacing:1)));
  Widget questCard(Map<String,dynamic> q){
    final status=q['status'].toString();
    final due=q['due_at']==null?'No deadline':q['due_at'].toString().substring(0,10);
    return Padding(padding:const EdgeInsets.only(bottom:9),child:ParchmentPanel(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
      Row(children:[Expanded(child:Text(q['title'].toString(),style:const TextStyle(color:ink,fontSize:17,fontWeight:FontWeight.bold))),
        if(status=='completed')const Icon(Icons.verified,color:forest)else if(status=='cancelled')const Icon(Icons.cancel_outlined,color:timber)]),
      if((q['description']??'').toString().isNotEmpty)Text(q['description'].toString(),style:const TextStyle(color:ink)),
      const SizedBox(height:6),Text('Assigned to '+memberName(q['assigned_to']?.toString())+' • Due: '+due,style:const TextStyle(color:timber,fontSize:12,fontWeight:FontWeight.bold)),
      Text(q['gold_reward'].toString()+' gold • '+q['xp_reward'].toString()+' XP',style:const TextStyle(color:ink)),
      if(status=='open')...[
        Builder(builder:(context){
          final dueDate=q['due_at']==null?null:DateTime.tryParse(q['due_at'].toString())?.toLocal();
          final today=DateTime.now();
          final start=DateTime(today.year,today.month,today.day);
          final overdue=dueDate!=null&&DateTime(dueDate.year,dueDate.month,dueDate.day).isBefore(start);
          final dueToday=dueDate!=null&&!overdue&&dueDate.year==start.year&&dueDate.month==start.month&&dueDate.day==start.day;
          return Padding(padding:const EdgeInsets.only(top:4,bottom:4),child:Text(
            overdue?'OVERDUE':dueToday?'DUE TODAY':'OPEN',
            style:TextStyle(color:overdue?Colors.red.shade900:dueToday?brass:forest,fontWeight:FontWeight.bold,fontSize:11)));
        }),
        Wrap(spacing:8,children:[
          ElevatedButton(style:guildButtonStyle,onPressed:()=>completeQuest(q),child:const Text('COMPLETE')),
          if(isParent)TextButton(onPressed:()=>editQuest(q),child:const Text('EDIT',style:TextStyle(color:forest))),
          if(isParent)TextButton(onPressed:()=>cancelQuest(q),child:const Text('CANCEL QUEST',style:TextStyle(color:timber))),
        ]),
      ],
    ])));
  }

  Widget questsTab()=>Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
    TimberPlaque(child:Column(children:[const Text('THE QUEST BOARD',style:TextStyle(color:paper,fontWeight:FontWeight.bold,fontSize:21)),
      const Text('Small deeds. Great adventures.',style:TextStyle(color:paper,fontStyle:FontStyle.italic)),
      Text(quests.where((q)=>q['status']=='open').length.toString()+' open quests',style:const TextStyle(color:paper))])),
    heading('OPEN QUESTS'),for(final q in quests.where((q)=>q['status']=='open'))questCard(q),
    if(!quests.any((q)=>q['status']=='open'))const ParchmentPanel(child:Text('No open quests. The board is clear.',style:TextStyle(color:ink))),
    heading('COMPLETED & CANCELLED'),for(final q in quests.where((q)=>q['status']!='open'))questCard(q),
    if(isParent)ElevatedButton.icon(style:guildButtonStyle,onPressed:createQuest,icon:const Icon(Icons.add),label:const Text('POST A QUEST')),
  ]);

  Widget marketTab(){
    final personal=balance('personal',currentUser),guild=balance('guild');
    return Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
      TimberPlaque(child:Column(children:[const Text('THE GUILD BANK',style:TextStyle(color:paper,fontWeight:FontWeight.bold,fontSize:21)),
        const SizedBox(height:8),Row(children:[
          Expanded(child:Column(children:[const Text('YOUR GOLD',style:TextStyle(color:paper,fontSize:11)),Text(personal.toString(),style:const TextStyle(color:paper,fontSize:26,fontWeight:FontWeight.bold))])),
          Container(width:1,height:40,color:brass),
          Expanded(child:Column(children:[const Text('GUILD GOLD',style:TextStyle(color:paper,fontSize:11)),Text(guild.toString(),style:const TextStyle(color:paper,fontSize:26,fontWeight:FontWeight.bold))])),
        ])])),
      heading('MEMBER PROGRESS'),
      for(final m in members)ParchmentPanel(child:Row(children:[
        Expanded(child:Text(m['display_name'].toString(),style:const TextStyle(color:ink,fontWeight:FontWeight.bold))),
        Text(balance('personal',m['user_id'].toString()).toString()+' gold • '+m['lifetime_xp'].toString()+' XP',style:const TextStyle(color:timber,fontWeight:FontWeight.bold)),
      ])),
      heading('REWARDS FOR SALE'),
      for(final r in rewards)Padding(padding:const EdgeInsets.only(bottom:9),child:ParchmentPanel(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
        Row(children:[Expanded(child:Text(r['title'].toString(),style:const TextStyle(color:ink,fontSize:17,fontWeight:FontWeight.bold))),
          Text(r['price'].toString()+' gold',style:const TextStyle(color:timber,fontWeight:FontWeight.bold))]),
        if((r['description']??'').toString().isNotEmpty)Text(r['description'].toString(),style:const TextStyle(color:ink)),
        Text('For: '+r['target'].toString()+' • Stock: '+(r['stock']?.toString()??'Unlimited'),style:const TextStyle(color:timber,fontSize:12)),
        if(r['available']==true&&(r['stock']==null||(r['stock'] as num)>0))Wrap(spacing:7,children:[
          ElevatedButton(style:guildButtonStyle,onPressed:()=>redeem(r,'personal'),child:const Text('BUY WITH YOUR GOLD')),
          ElevatedButton(style:guildButtonStyle,onPressed:guild>=(r['price'] as num).toInt()?()=>redeem(r,'guild'):null,child:const Text('BUY WITH GUILD GOLD')),
        ]),
        if(isParent)TextButton(onPressed:()=>toggleReward(r),child:Text(r['available']==true?'WITHDRAW LISTING':'MAKE AVAILABLE',style:const TextStyle(color:timber))),
      ]))),
      if(rewards.isEmpty)const ParchmentPanel(child:Text('The market is empty. Parents can list rewards here.',style:TextStyle(color:ink))),
      if(isParent)ElevatedButton.icon(style:guildButtonStyle,onPressed:createReward,icon:const Icon(Icons.add),label:const Text('LIST A REWARD')),
    ]);
  }

  Widget ledgerTab()=>Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
    const TimberPlaque(child:Text('THE LEDGER OF EARNINGS & REWARDS',textAlign:TextAlign.center,style:TextStyle(color:paper,fontWeight:FontWeight.bold,fontSize:18))),
    heading('GOLD TRANSACTIONS'),
    for(final e in ledger)ParchmentPanel(child:Row(children:[
      Icon((e['amount'] as num)>=0?Icons.add_circle_outline:Icons.remove_circle_outline,color:forest),
      const SizedBox(width:8),Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
        Text(e['description'].toString(),style:const TextStyle(color:ink,fontWeight:FontWeight.bold)),
        Text(e['entry_type'].toString()+' • '+e['created_at'].toString().substring(0,10),style:const TextStyle(color:timber,fontSize:11)),
      ])),Text(e['amount'].toString()+'',style:const TextStyle(color:ink,fontWeight:FontWeight.bold)),
    ])),
    if(ledger.isEmpty)const ParchmentPanel(child:Text('No gold transactions yet.',style:TextStyle(color:ink))),
    heading('MARKET PURCHASE HISTORY'),
    for(final p in purchases)ParchmentPanel(child:Row(children:[
      Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
        Text(rewardTitle(p['reward_id']),style:const TextStyle(color:ink,fontWeight:FontWeight.bold)),
        Text(p['status'].toString()+' • '+p['purchased_at'].toString().substring(0,10),style:const TextStyle(color:timber,fontSize:11)),
      ])),Text(p['price_paid'].toString()+' gold',style:const TextStyle(color:ink,fontWeight:FontWeight.bold)),
      if(isParent&&p['status']=='redeemed')IconButton(onPressed:()=>refund(p),icon:const Icon(Icons.undo,color:timber),tooltip:'Refund purchase'),
    ])),
    if(purchases.isEmpty)const ParchmentPanel(child:Text('No market purchases yet.',style:TextStyle(color:ink))),
  ]);

  @override
  Widget build(BuildContext context)=>Scaffold(
    appBar:AppBar(backgroundColor:timber,foregroundColor:paper,title:Text(widget.section.title),
      actions:[IconButton(onPressed:load,icon:const Icon(Icons.refresh),tooltip:'Refresh')],
      bottom:TabBar(controller:tabs,indicatorColor:brass,labelColor:paper,unselectedLabelColor:parchment,tabs:const[
        Tab(text:'QUESTS'),Tab(text:'BANK & MARKET'),Tab(text:'LEDGER')])),
    body:GuildBackdrop(child:loading?const Center(child:CircularProgressIndicator(color:brass))
      :loadError!=null?Center(child:Padding(padding:const EdgeInsets.all(16),child:ParchmentPanel(child:Text(loadError!,style:const TextStyle(color:ink)))))
      :RefreshIndicator(color:forest,onRefresh:load,child:TabBarView(controller:tabs,children:[
        ListView(padding:const EdgeInsets.all(12),children:[OfflineSyncBanner(userId:currentUser,familyId:familyId!,onResolved:load),questsTab(),const SizedBox(height:35)]),
        ListView(padding:const EdgeInsets.all(12),children:[OfflineSyncBanner(userId:currentUser,familyId:familyId!,onResolved:load),marketTab(),const SizedBox(height:35)]),
        ListView(padding:const EdgeInsets.all(12),children:[OfflineSyncBanner(userId:currentUser,familyId:familyId!,onResolved:load),ledgerTab(),const SizedBox(height:35)]),
      ]))),
  );
}
