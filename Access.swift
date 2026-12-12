import SwiftUI
import Security
import AppKit

enum Vault{
    static let labels=["DeepSeek","Hugging Face","OpenRouter","GitHub PAT"]
    static func query(_ label:String)->[String:Any]{
        [kSecClass as String:kSecClassGenericPassword,kSecAttrService as String:"local.workagent.FileDesk.providers",kSecAttrAccount as String:label,kSecAttrSynchronizable as String:false]
    }
    static func stored(_ name:String)->Bool{
        var q=query(name)
        q[kSecReturnAttributes as String]=true
        var status:CFTypeRef?
        return SecItemCopyMatching(q as CFDictionary,&status)==errSecSuccess
    }
    static func save(_ name:String,_ key:String)->OSStatus{
        guard (labels.contains(name) || name==wxAccount),!clean(key).isEmpty else{return errSecParam}
        var q=query(name)
        let data=Data(clean(key).utf8)
        q[kSecValueData as String]=data
        q[kSecAttrLabel as String]="FileDesk · "+name
        q[kSecAttrAccessible as String]=kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        let status=SecItemAdd(q as CFDictionary,nil)
        if status==errSecDuplicateItem{return SecItemUpdate(query(name) as CFDictionary,[kSecValueData as String:data] as CFDictionary)}
        return status
    }
    static func apiKey(_ name:String="DeepSeek")->String?{
        var q=query(name)
        q[kSecReturnData as String]=true
        var obj:CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary,&obj)==errSecSuccess,let data=obj as? Data else{return nil}
        return String(data:data,encoding:.utf8)
    }
    static func forget(_ label:String)->OSStatus{SecItemDelete(query(label) as CFDictionary)}
}

struct AccessView:View{
    @EnvironmentObject var m:Desk
    @State var service="DeepSeek"
    @State var secret=""
    @State var stored=false
    @State var remove=false
    @State var notice=""
    @State var querying=false
    @State var keys:[Obj]=[]
    @State var ref=""
    @AppStorage("preferredModel") var model="deepseek-flash"
    @AppStorage("maxOutput") var limit=2048
    var body:some View{
        ScrollView{VStack(alignment:.leading,spacing:14){
            VStack(alignment:.leading,spacing:12){
                HStack{Label("凭据管理",systemImage:"key").font(.headline);Spacer();Pill("本机钥匙串")}
                Picker("服务",selection:$service){ForEach(Vault.labels,id:\.self){Text($0).tag($0)}}.pickerStyle(.segmented).labelsHidden()
                HStack{
                    Pill(stored ? "已保存":"待配置",stored ? accent:dim)
                    SecureField(stored ? "输入新密钥以更新":"在这里粘贴 API Key，切勿写入任务目标",text:$secret).textFieldStyle(.roundedBorder)
                    Action(stored ? "更新":"保存","lock",true){
                        let result=Vault.save(service,secret);secret="";stored=Vault.stored(service)
                        notice=result==errSecSuccess ? "钥匙串已更新":"保存未成功，系统返回 \(result)"
                    }.disabled(clean(secret).isEmpty)
                    if stored{Button("移除"){remove=true}.buttonStyle(.link)}
                }
                if service=="DeepSeek"{
                    HStack{
                        Text("默认模型")
                        TextField("deepseek-flash",text:$model).textFieldStyle(.roundedBorder).frame(maxWidth:200)
                        Picker("单次输出上限",selection:$limit){
                            ForEach([512,1024,2048,4096,8192],id:\.self){Text("\($0) Token").tag($0)}
                        }.frame(maxWidth:210)
                        Spacer()
                        Button("查询余额"){
                            guard let key=Vault.apiKey() else{notice="无法读取密钥，请核对钥匙串权限。";return}
                            querying=true
                            send(["op":"balance","_key":key]){r in querying=false;if service=="DeepSeek"{notice=r.str("error").isEmpty ? r.str("note"):r.str("error")}}
                        }.disabled(!stored || querying)
                    }
                    HStack{Link("DeepSeek 控制台",destination:URL(string:"https://platform.deepseek.com/api_keys")!)
                        Text("仅在确认派发或查询余额时向 DeepSeek 使用密钥。").foregroundStyle(dim)}.font(.callout)
                }else{Text("该项只提供保管、替换和移除，不会自动连接服务或扩大授权。").foregroundStyle(dim)}
                if !notice.isEmpty{Text(notice).foregroundStyle(accent)}
                Text("API Key 用于鉴权，Token 用量见「模型用量」。移除本机副本不会撤销提供商签发的凭据。").font(.caption).foregroundStyle(dim)
            }.card()
            VStack(alignment:.leading,spacing:11){
                HStack{Label("GitHub · SSH",systemImage:"chevron.left.forwardslash.chevron.right").font(.headline)
                    Spacer();Link("GitHub 公钥设置",destination:URL(string:"https://github.com/settings/keys")!)
                    Link("FileDesk 仓库",destination:URL(string:"https://github.com/liuhand/fliedesk")!)}
                Picker("引用本机公钥",selection:$ref){
                    Text("未选择").tag("")
                    ForEach(keys.indices,id:\.self){i in Text(keys[i].str("name")).tag(keys[i].str("fp"))}
                }.frame(maxWidth:355)
                if !ref.isEmpty{
                    HStack{Text(ref).font(.system(.callout,design:.monospaced)).textSelection(.enabled)
                        if !keys.contains(where:{$0.str("fp")==ref}){Pill("未找到原公钥",copper)}
                        Spacer()
                        Button("复制校验命令"){
                            if let k=keys.first(where:{$0.str("fp")==ref}){
                                m.copy("ssh -T -o IdentitiesOnly=yes -i ~/.ssh/"+String(k.str("name").dropLast(4))+" git@github.com")
                            }
                        }.disabled(!keys.contains(where:{$0.str("fp")==ref}))
                    }
                }
                Text("只记录所选公钥指纹。SSH 私钥由系统管理，登录和仓库写权限需由 GitHub 确认。").foregroundStyle(dim).font(.caption)
            }.card()
            OffersPanel()
        }.padding(.horizontal,22).padding(.bottom,20)}
        .onAppear{stored=Vault.stored(service);send(["op":"ssh.keys"]){r in keys=r.list("keys");ref=r.str("selected")}}
        .onChange(of:ref){_,value in send(["op":"ssh.ref","fp":value]){r in _=m.check(r)}}
        .onChange(of:service){_,new in secret="";notice="";stored=Vault.stored(new)}
        .alert("移除 "+service+" 的本机凭据？",isPresented:$remove){
            Button("取消",role:.cancel){}
            Button("移除",role:.destructive){let r=Vault.forget(service);stored=Vault.stored(service);secret="";notice=r==errSecSuccess ? "已移除本机副本":"未能移除凭据"}
        }
    }
}
struct OffersPanel:View{
    @AppStorage("watchOpenRouter") var watch=false
    @AppStorage("watchHF") var watchHF=false
    @State var data:Obj=[:]
    @State var loading=false
    @State var failure=""
    @State var expanded=false
    var names:[String]{data["items"] as? [String] ?? []}
    var added:[String]{data["new"] as? [String] ?? []}
    func fetch(_ refresh:Bool){
        loading=true
        send(["op":"offers","refresh":refresh]){r in
            loading=false;failure=r.str("error")
            if failure.isEmpty{data=r}
            if !refresh && watch && Date().timeIntervalSince1970-Double(r.num("when"))>86400{fetch(true)}
        }
    }
    var body:some View{
        VStack(alignment:.leading,spacing:12){
            HStack{Label("免费额度与模型",systemImage:"bell").font(.headline);Spacer()
                if loading{ProgressView().controlSize(.small)}
                Action("刷新公开目录","arrow.clockwise"){fetch(true)}.disabled(loading)}
            HStack{Link("Hugging Face",destination:URL(string:"https://huggingface.co/docs/inference-providers/en/pricing")!).frame(width:130,alignment:.leading)
                Text("免费账号每月 $0.10 试用额度，政策可能调整").font(.callout)
                Spacer();Toggle("收藏政策页",isOn:$watchHF).toggleStyle(.switch).controlSize(.small)}
            if watchHF{Link("已收藏 · 在 Hugging Face 查看个人账单与剩余额度",destination:URL(string:"https://huggingface.co/settings/billing")!)}
            Divider()
            HStack{Link("OpenRouter",destination:URL(string:"https://openrouter.ai/collections/free-models")!).frame(width:130,alignment:.leading)
                Text(data.num("when")==0 ? "等待查询":"\(names.count) 个候选 · 新增 \(added.count) · "+dateStr(data.num("when"))).font(.callout)
                Spacer();Toggle("关注变化",isOn:$watch).toggleStyle(.switch).controlSize(.small).onChange(of:watch){_,v in if v && !loading{fetch(true)}}}
            if !failure.isEmpty{Text(failure).foregroundStyle(copper)}
            if !names.isEmpty{
                DisclosureGroup("查看零价文本模型",isExpanded:$expanded){
                    ForEach(names,id:\.self){name in
                        HStack{Text(name).textSelection(.enabled);if added.contains(name){Pill("新增")};Spacer();Button("复制 ID"){NSPasteboard.general.clearContents();NSPasteboard.general.setString(name,forType:.string)}.buttonStyle(.link)}
                    }
                }
            }
            Text("关注后，打开此页且上次更新已满 24 小时会查询公开目录。只筛选输入、输出及请求均为零价的文本候选。其他功能和频率限制以平台为准。不会注册、订购或发送文件。").font(.caption).foregroundStyle(dim).fixedSize(horizontal:false,vertical:true)
        }.card().onAppear{fetch(false)}
    }
}

struct InboxBar:View{
    @ObservedObject var rx:WXReceiver
    @State var connect=false
    @EnvironmentObject var m:Desk
    @State var show=false
    @State var confirm=false
    var body:some View{
        VStack(alignment:.leading,spacing:7){
            HStack{
                Pill("微信附件 \(m.info.num("wxCount"))")
                Pill("有副本 \(m.info.num("wxDup"))",violet)
                Button(m.onlyNotes ? "全部收件":"只看文字 \(m.info.num("notes"))"){m.onlyNotes.toggle();m.onlyDup=false;m.search()}.buttonStyle(.link)
                Spacer()
                Action(rx.active ? rx.state:(rx.issue.isEmpty ? "微信连接":"连接已暂停"),"qrcode",true){connect=true}
                Action("粘贴摘录","square.and.pencil"){show=true}
                Action(m.info.yes("wxEnabled") ? "更新附件":"纳管微信文件","arrow.clockwise"){m.run("wechat")}.disabled(m.busy)
                if m.info.yes("wxEnabled"){Button("移出索引"){confirm=true}.buttonStyle(.link).disabled(m.busy)}
            }
            Text("副本在全部目录核对。微信连接只收本人发给机器人的文字，可随时暂停。").font(.caption).foregroundStyle(dim)
        }.padding(.horizontal,22)
        .onAppear{rx.desk=m}
        .sheet(isPresented:$connect){WXConnection(rx:rx)}
        .sheet(isPresented:$show){MessageSheet().environmentObject(m)}
        .alert("移除微信附件的索引和标签？",isPresented:$confirm){Button("取消",role:.cancel){};Button("移出索引",role:.destructive){m.run("unwechat")}}message:{Text("微信原件和主动保存的摘录会保留。")}
    }
}
struct MessageSheet:View{
    @EnvironmentObject var m:Desk
    @Environment(\.dismiss) var dismiss
    @State var note=""
    @State var error=""
    @State var saving=false
    var body:some View{
        VStack(alignment:.leading,spacing:14){
            Text("微信摘录").font(.title2.bold())
            Text("粘贴需要留存的几句话。建议先去掉不相关的人名、账号和联系方式。").foregroundStyle(dim)
            TextEditor(text:$note).font(.body).padding(8).frame(height:200).background(.white).cornerRadius(10)
            Text("保存在本机，最多 12,000 字符。只有确认派发任务后才会向模型发送。").font(.caption).foregroundStyle(dim)
            if !error.isEmpty{Text(error).foregroundStyle(copper)}
            HStack{Button("取消"){dismiss()}.keyboardShortcut(.cancelAction);Spacer()
                Action("存为摘录","tray"){save(false)}.disabled(clean(note).isEmpty)
                Action("保存并建单","plus",true){save(true)}.disabled(clean(note).isEmpty)
            }.disabled(saving)
        }.padding(22).frame(width:520)
    }
    func save(_ create:Bool){
        saving=true
        send(["op":"receive","note":note]){r in
            saving=false;error=r.str("error")
            if error.isEmpty{dismiss();m.update();if create{DispatchQueue.main.asyncAfter(deadline:.now()+0.4){m.compose(r.str("file"),"将摘录整理为事项、负责人、截止日期和待确认项。未明确的信息留空。")}}}
        }
    }
}
struct SummaryPanel:View{
    @EnvironmentObject var m:Desk
    let file:Obj
    @State var result:Obj=[:]
    @State var loading=false
    var body:some View{
        VStack(alignment:.leading,spacing:7){
            if result.isEmpty{
                Action(loading ? "提取中":"查看本地摘要","text.alignleft"){
                    loading=true
                    send(["op":"summary","id":file.num("id"),"path":file.str("path")]){r in loading=false;if m.check(r){result=r}}
                }.disabled(loading)
            }else{
                Pill(result.str("label"))
                Text(result.str("note")).font(.callout).textSelection(.enabled).lineLimit(12)
            }
            Button("用 DeepSeek 整理文档…"){m.compose(file.str("path"),"根据可见材料，提炼三条结论、行动项、风险和待核实信息，标明证据及覆盖范围。")}.buttonStyle(.link)
        }
    }
}
func routeDescription(_ s:String)->String{
    switch s{
    case "hybrid":return "Codex 规划  →  DeepSeek 撰写  →  Codex 复核  →  你验收"
    case "pair":return "Codex 规划  →  TRAE 手动实施  →  Codex 复核  →  你验收"
    case "multi":return "Codex 规划  →  TRAE 手动实施  →  反例验证  →  复核  →  你验收"
    case "trae":return "TRAE 桌面端手动执行  →  你回填并验收"
    default:return role(s)+" 执行  →  你验收"
    }
}
struct Templates:View{
    @EnvironmentObject var m:Desk
    var body:some View{
        VStack(alignment:.leading,spacing:10){
            Text("常用任务").font(.headline)
            HStack{
                Action("提炼周报","calendar"){m.compose("","按本周完成、本周总结、下周计划整理。只采信有日期和依据的进展，不把计划写成成果。")}
                Action("核对交付","checklist"){m.compose("","对照交付要求和现有证据，列出已满足、未验证、遗留风险、负责人和截止日期。")}
                Action("整理客户需求","bubble.left.and.bubble.right"){m.compose("","整理客户原话、业务目标、可复用能力、缺口、验证方式和下次沟通要问的问题。")}
                Action("技术评审","doc.text.magnifyingglass"){m.compose("","从架构、时延、容量、可用性和成本审查方案。区分实测与估算，给出可复现的验证步骤。")}
            }
        }.card(16)
    }
}

let stageDefinitions:[String:[(String,String)]]=[
    "studio":[("codex","规划"),("codex","执行"),("codex","复核")],
    "hybrid":[("codex","规划"),("deepseek","撰写"),("codex","复核")],
    "pair":[("codex","规划"),("trae","实施"),("codex","复核")],
    "multi":[("codex","规划"),("trae","实施"),("codex","反例验证"),("codex","复核")],
    "codex":[("codex","执行")],"deepseek":[("deepseek","撰写")],"trae":[("trae","执行")]
]
func classify(_ s:String)->String{
    let input=s.lowercased()
    func has(_ a:[String])->Bool{a.contains(where:{input.contains($0)})}
    if has(["png","jpeg","jpg","截图","图像","视觉","线框","看图","版式","界面检查","图片识别"]){return "visual"}
    if has(["架构","评审","验收","审查","性能瓶颈","高并发","迁移","安全审计","压测","故障分析","技术路线"]){return "review"}
    if has(["代码","调试","bug","单测","修复","实现","编译","脚本","开发","函数","接口","重构"]){return "general"}
    if has(["交付","周报","可研","投标","需求","解决方案","规划","里程碑"]){return "document"}
    if has(["分类","摘要","提取","重命名","短句","标签","纠错","去重","改写","润色"]){return "light"}
    return "text"
}
func dispatchKind(_ raw:String)->String{
    let t=raw.lowercased()
    func has(_ words:[String])->Bool{words.contains{t.contains($0)}}
    if has(["删除","清空","发给","外发","发送","重启","生产变更","部署到","上线","投产","执行命令","修改配置","rm -","kubectl delete","kubectl apply"]){return "操作清单"}
    let find=has(["找一","找出","查找","帮我找","搜索","在哪","打开","定位","找到","搜一下"])
    let work=has(["分析","对比","整理","撰写","生成","汇总","写","评审","规划","制作","核对","判断"])
    if find && !work{return "本机查找"}
    if find || has(["本机","文件夹","微信","文件索引","本周完成","联调记录","测试结果","验收材料","上次周报","知识库","附件","这份文件","本地文件"]){return "检索选材"}
    if has(["合同","签署","付款","计提","投标","生产环境","对外承诺","技术路线","架构设计","规划","验证方案","重构","编译","单测","代码实现"]) || classify(t)=="review"{return "分阶段"}
    if has(["润色","改写","缩写","精简","翻译","摘要","起草","周报","纪要","撰写","汇总"]){return "文本执行"}
    return "轻量问答"
}
func taskRoute(_ text:String,_ kind:String,_ risk:Bool)->String{
    if kind=="general" || kind=="visual"{return "studio"}
    if risk || kind=="review" || text.contains("规划") || dispatchKind(text)=="分阶段"{return "hybrid"}
    if kind=="document" || dispatchKind(text)=="文本执行"{return "deepseek"}
    return suggestedRoute(kind)
}
func budgetRoute(_ route:String,_ preferPlus:Bool)->String{
    guard preferPlus else{return route}
    return ["hybrid":"studio","deepseek":"codex"][route] ?? route
}
func suggestedRoute(_ kind:String)->String{
    ["visual":"codex","review":"studio","general":"studio","document":"hybrid","light":"codex"][kind] ?? "deepseek"
}
func levelName(_ v:String)->String{
    ["":"默认","low":"低","minimal":"最低","medium":"中","high":"高","xhigh":"很高","max":"最大","ultra":"极高"][v] ?? v
}
func choose(_ catalog:[Obj],_ kind:String,_ level:String)->Obj{
    let row=catalog.first{$0.str("kind")==kind} ?? catalog.first{$0.str("kind")=="general"} ?? [:]
    let levels=(row["efforts"] as? [String]) ?? []
    let effort=levels.contains(level) ? level:(levels.contains("low") ? "low":"")
    return ["model":row.str("id"),"effort":effort]
}
func sequenceFor(_ route:String,_ kind:String,_ catalog:[Obj],_ deep:String,_ overrides:[String:Obj]=[:])->[Obj]{
    var nodes:[Obj]=[]
    for (i,p) in (stageDefinitions[route] ?? []).enumerated(){
        let (who,action)=p
        var row:Obj=["who":who,"label":action]
        if who=="codex"{
            let review=["规划","复核","反例验证"].contains(action)
            let group=review ? "review":(kind=="visual" ? "visual":"light")
            let level=review ? "high":"low"
            let picked=overrides[String(i)] ?? choose(catalog,group,level)
            row["requested"]=picked.str("model");row["effort"]=picked.str("effort")
        }else if who=="deepseek"{row["requested"]=deep.isEmpty ? "deepseek-flash":deep}
        nodes.append(row)
    }
    return nodes+[["who":"本人","label":"验收"]]
}
func asPlan(_ rows:[Obj])->[String:Obj]{
    var plan:[String:Obj]=[:]
    for (i,row) in rows.enumerated() where row.str("who")=="codex"{
        plan[String(i)]=["model":row.str("requested"),"effort":row.str("effort")]
    }
    return plan
}
struct RouteMeta:View{
    let node:Obj
    var body:some View{
        let actual=node.str("actual"),asked=node.str("requested"),effort=node.str("effort")
        if node.str("who")=="本人"{
            Text("确认 / 退回").font(.caption).foregroundStyle(dim)
        }else{
            Text(actual.isEmpty ? (asked.isEmpty ? (node.str("who")=="trae" ? "手动交接":"客户端默认"):asked) : actual)
                .font(.system(size:12,weight:.semibold)).minimumScaleFactor(0.72).help("请求 "+asked+"  ·  回报 "+(actual.isEmpty ? "未提供":actual))
            if node["total"] is NSNumber{Text(amount(node,"total")+" Token"+(node.yes("partial") ? "*":"")).font(.caption2.monospacedDigit())}
            else if node.num("tries")>0{Text(node.str("status")=="running" ? "执行中":"用量未回报").font(.caption2)}
            else if node.str("who")=="codex"{Text("推理 · "+levelName(effort)).font(.caption2)}
            else{Text(node.str("who")=="deepseek" ? "文本 API":"桌面端").font(.caption2)}
        }
    }
}
struct ModelSelector:View{
    let catalog:[Obj],stage:String,mid:String,effort:String
    let change:(String,String)->Void
    var body:some View{
        Menu{
            Button("使用客户端默认"){change("","")}
            ForEach(catalog.indices,id:\.self){i in
                let row=catalog[i],slug=row.str("id")
                Menu(slug){
                    Button("默认推理"){change(slug,"")}
                    ForEach((row["efforts"] as? [String]) ?? [],id:\.self){level in
                        Button(levelName(level)+" · "+level+(mid==slug && effort==level ? " ✓":"")){change(slug,level)}
                    }
                }
            }
        }label:{Label(stage+" · "+(mid.isEmpty ? "默认":mid)+" / "+levelName(effort),systemImage:"slider.horizontal.3").lineLimit(1).minimumScaleFactor(0.65)}
        .controlSize(.small).help("切换该步骤的模型与推理强度")
    }
}
struct ModelDesigner:View{
    @Binding var mode:String
    @Binding var edits:[String:Obj]
    let catalog:[Obj],nodes:[Obj],kind:String,active:String
    var body:some View{
        VStack(alignment:.leading,spacing:8){
            HStack{
                Picker("分工",selection:$mode){
                    Text("按任务推荐").tag("auto")
                    ForEach(["deepseek","hybrid","studio","codex","pair","multi","trae"],id:\.self){Text(modeName($0)).tag($0)}
                }.pickerStyle(.menu).frame(width:230)
                Spacer()
                Text(modeName(active)).font(.callout).foregroundStyle(accent)
                if !edits.isEmpty{Button("恢复推荐"){edits=[:]}.buttonStyle(.link)}
            }
            RouteStrip(steps:nodes,pos:0,done:false)
            if nodes.contains(where:{$0.str("who")=="codex"}){
                HStack{
                    ForEach(nodes.indices,id:\.self){i in
                        let n=nodes[i]
                        if n.str("who")=="codex"{
                            ModelSelector(catalog:catalog,stage:n.str("label"),mid:n.str("requested"),effort:n.str("effort")){mid,level in
                                edits[String(i)]=["model":mid,"effort":level]
                            }
                        }
                    }
                }
                Text(catalog.isEmpty ? "未找到 Codex 目录，使用客户端默认。":"本机目录 \(catalog.count) 个候选。可以逐步改选，权限以实际执行为准。").font(.caption).foregroundStyle(dim)
            }
        }.onChange(of:mode){_,_ in edits=[:]}.onChange(of:active){_,_ in edits=[:]}
    }
}

struct Examples:View{
    @AppStorage("preferPlus") var preferPlus=true
    let rows:[Obj]
    @State private var pick="document"
    @AppStorage("preferredModel") var model="deepseek-flash"
    var body:some View{
        VStack(alignment:.leading,spacing:10){
            HStack{
                Pill("分工预览")
                Picker("查看示例",selection:$pick){
                    Text("简短整理").tag("light");Text("周报方案").tag("document")
                    Text("开发修复").tag("general");Text("架构评审").tag("review");Text("读图").tag("visual")
                }.labelsHidden().pickerStyle(.segmented)
            }
            RouteStrip(steps:sequenceFor(budgetRoute(suggestedRoute(pick),preferPlus),pick,rows,model),pos:0,done:false)
            Text("根据任务目标推荐模型，规划和复核优先高阶，执行优先轻量。确认派发后才执行，每一步都可以调整。").font(.callout).foregroundStyle(dim)
        }
    }
}
