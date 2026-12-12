import SwiftUI
import AppKit

final class AdviceState:ObservableObject{
    @Published var input=""; @Published var issue=""; @Published var query=""
    @Published var waiting=false; @Published var preview=false; @Published var settings=false; @Published var ruleOn=true
    @Published var home:Obj=[:]; @Published var turn:Obj=[:]; @Published var prepared:Obj=[:]; @Published var focus:Obj=[:]
    @Published var files=Set<Int>(); @Published var notes=Set<String>(); @Published var pages=Set<String>(); @Published var skills=Set<String>()
    @Published var section="文件"
    @Published var direct=false
    @Published var chatting=false
    @Published var more=false
    private var ticket=0
    func reset(){
        ticket+=1;input="";query="";issue="";turn=[:];focus=[:];files=[];pages=[];notes=[];skills=[];waiting=false;section="文件";ruleOn=true;direct=false
    }
    func use(_ a:Obj){
        reset();focus=["path":a.str("path"),"name":a.str("name"),"id":a.num("id")]
        input="从指定材料提取结论、待办和待确认项。"
    }
    func load(){
        send(["op":"advise.home"]){r in if r.str("error").isEmpty{self.home=r}else{self.issue=r.str("error")}}
    }
    func request(_ op:String,_ params:Obj){
        if waiting{return}
        ticket+=1;let i=ticket
        chatting=op=="chat";waiting=true;issue="";var p=params;p["op"]="advise."+op
        send(p){r in
            guard self.ticket==i else{return}
            self.waiting=false;self.chatting=false
            if !r.str("error").isEmpty{self.issue=r.str("error");return}
            if op=="prepare"{self.prepared=r;self.preview=true;return}
            if op != "web" && op != "intent"{
                let follow=op=="ask" && !self.turn.isEmpty && !self.input.contains("沿用上次周报")
                if !follow {self.files=[];self.notes=[];self.pages=[];self.skills=[];self.ruleOn=true}
                self.files=self.files.intersection(r.list("files").map{$0.num("id")})
                self.notes=self.notes.intersection(r.list("notes").map{$0.str("id")})
                self.pages=self.pages.intersection(r.list("pages").map{$0.str("url")})
                self.skills=Set(r.list("skills").prefix(3).map{$0.str("name")})
                if self.input.contains("沿用上次周报"){self.focus=[:]}
                if op=="ask" && !self.focus.isEmpty{self.files.insert(self.focus.num("id"))}
                if op=="recall" || op=="chat"{self.focus=[:]}
                self.input="";self.query="";self.section="文件";self.more=false;self.load()
            }
            self.turn=r;self.issue=r.str("saveWarning")
        }
    }
    func chat(_ model:String,_ cap:Int,brief:String=""){
        guard !waiting else{return}
        guard let key=Vault.apiKey(),!key.isEmpty else{issue="未能读取 DeepSeek 密钥，请在「账号与额度」配置或授权。没有发送。";return}
        request("chat",["text":input,"previous":turn.str("id"),"model":clean(model),"cap":cap,"_key":key,"confirmed":true,"brief":brief,"includeBrief":!brief.isEmpty])
    }
    func gpt(_ pick:Obj,brief:String=""){
        request("chat",["text":input,"previous":turn.str("id"),"provider":"codex","model":pick.str("model"),"effort":pick.str("effort"),"confirmed":true,"brief":brief,"includeBrief":!brief.isEmpty])
    }
    func ask(){request("ask",["text":input,"previous":turn.str("id"),"focus":focus])}
    func prepare(){
        request("prepare",["id":turn.str("id"),"files":Array(files),"notes":Array(notes),"pages":Array(pages),"skills":Array(skills),"rule":ruleOn])
    }
}
func selected<T:Hashable>(_ v:T,_ values:Binding<Set<T>>)->Binding<Bool>{
    Binding(get:{values.wrappedValue.contains(v)},set:{on in
        if on{values.wrappedValue.insert(v)}else{values.wrappedValue.remove(v)}
    })
}
struct AdviceScreen:View{
    @EnvironmentObject var m:Desk
    @ObservedObject var c:AdviceState
    @ObservedObject var h:Hub
    @FocusState private var typing:Bool
    @AppStorage("preferredModel") var deep="deepseek-flash"
    let examples=[("doc.text","汇总周报","帮我汇总本周完成、存在的问题和下周计划。"),
                  ("checklist","核对交付","对照项目交付验收材料，列出已完成、缺口和需协调事项。"),
                  ("point.3.connected.trianglepath.dotted","技术评审","分析通信架构和网络测试结果，区分实测、假设和待验证项。")]
    var replies:[Obj]{c.turn.list("chat")}
    var turns:[String]{c.turn["turns"] as? [String] ?? []}
    var current:Obj{c.turn}
    var entries:[Obj]{current.list(["文件":"files","知识库":"notes","网页":"pages","助手":"skills"][c.section] ?? "files")}
    var kind:String{classify(turns.joined(separator:" "))}
    @AppStorage("maxOutput") var chatLimit=2048
    @State var correction=""
    @State var replay:[String]=[]
    @State var confirmIntent=false
    @State var weekly=false
    @State var scope=""
    @State var template=""
    @AppStorage("intentModel") var intentModel="deepseek-flash"
    var thread:String{current.str("thread").isEmpty ? current.str("id"):current.str("thread")}
    var linked:String{thread.isEmpty ? "":h.jobs.first{$0.str("thread")==thread}?.str("id") ?? ""}
    @State private var mode="自动"
    @State private var gptIntent=true
    var catalog:[Obj]{h.data.list("catalog")}
    var light:Obj{choose(catalog,"light","low")}
    var pick:Obj{mode=="GPT 高阶" ? choose(catalog,"review","high"):light}
    var decision:String{c.focus.isEmpty ? dispatchKind(c.input):"检索选材"}
    var channel:String{
        if mode != "自动"{return mode}
        if let last=replies.last,["轻量问答","文本执行"].contains(decision){
            return last.str("provider")=="codex" ? "GPT 轻量":"DeepSeek"
        }
        if decision=="轻量问答"{return "GPT 轻量"}
        if decision=="文本执行"{return "DeepSeek"}
        return "本机"
    }
    var route:String{
        if c.direct && !current.yes("risk") && kind != "review" && dispatchKind(turns.joined(separator:" ")) != "分阶段"{return "deepseek"}
        return taskRoute(turns.joined(separator:" "),kind,current.yes("risk"))
    }
    var targetName:String{channel=="本机" ? decision:(channel=="DeepSeek" ? deep:pick.str("model"))}
    var sendTitle:String{
        if channel=="本机"{return decision=="分阶段" ? "预览分工":"本机处理"}
        return channel=="DeepSeek" ? "发给 DeepSeek":"发给 GPT"
    }
    func dispatch(){
        if channel=="本机"{c.ask()}
        else if channel=="DeepSeek"{c.chat(deep,chatLimit)}
        else{c.gpt(pick)}
    }
    var selectedCount:Int{c.files.count+c.notes.count+c.pages.count}
    var nodes:[Obj]{sequenceFor(route,kind,h.data.list("catalog"),deep)}
    var body:some View{
        VStack(spacing:12){
            HStack{
                Action("新对话","plus.bubble"){c.reset();typing=true}.disabled(c.waiting)
                Menu{
                    if c.home.list("history").isEmpty{Text("暂无记录")}
                    ForEach(c.home.list("history").indices,id:\.self){i in
                        let a=c.home.list("history")[i]
                        Button(a.str("title")){c.request("recall",["id":a.str("id")])}
                    }
                }label:{Label("历史对话",systemImage:"clock")}.fixedSize().disabled(c.waiting)
                Spacer()
                if !current.isEmpty{Button("打开底稿"){m.open(current.str("path"))}.buttonStyle(.link);if linked.isEmpty && current.str("intent") != "操作"{Action("预览选材","arrow.right.circle",true){c.prepare()}.disabled(c.waiting)}}
                Action("知识库与偏好","books.vertical"){c.settings=true}
            }
            if current.isEmpty{
                Spacer()
                VStack(alignment:.leading,spacing:11){
                    Label("FileDesk 2.4  ·  GPT / Codex × DeepSeek",systemImage:"lock.shield").foregroundStyle(accent).font(.callout.weight(.semibold))
                    Text("今天要办什么事？").font(.system(size:30,weight:.semibold))
                    Text("直接问模型，或先在本机找资料。勾选的资料需预览后发送。").font(.system(size:15)).foregroundStyle(dim)
                }.frame(maxWidth:.infinity,alignment:.leading).padding(.horizontal,6)
                editor
                HStack(spacing:10){
                    ForEach(0..<examples.count,id:\.self){i in
                        let a=examples[i]
                        Button{c.input=a.2;typing=true}label:{
                            HStack{Image(systemName:a.0).foregroundStyle(accent);Text(a.1).fontWeight(.medium);Spacer();Image(systemName:"arrow.up.left").foregroundStyle(dim).font(.caption)}.card(13)
                        }.buttonStyle(.plain)
                    }
                }
                HStack{Label("\(m.info.num("total").formatted()) 份文件",systemImage:"folder");Text("·");Text("\(m.info.num("details").formatted()) 份正文片段");Text("·");Text("\(m.info.num("wxCount").formatted()) 份微信附件");Spacer();Button("补充正文片段"){m.run("contents")}.disabled(m.busy).buttonStyle(.link)}.font(.callout).foregroundStyle(dim).padding(.top,4)
                Spacer();Spacer()
            }else{
                ScrollViewReader{proxy in
                    ScrollView{
                        VStack(alignment:.leading,spacing:12){
                            HStack{Spacer();Text(turns.last ?? "").textSelection(.enabled).padding(12).background(accent.opacity(0.09)).cornerRadius(13)}.id("head")
                            if turns.count>1{DisclosureGroup("前 \(turns.count-1) 条需求"){Text(turns.dropLast().joined(separator:"\n")).font(.callout).foregroundStyle(dim).textSelection(.enabled)}}
                            answerCard
                            HStack(alignment:.top,spacing:9){
                                Image(systemName:"sparkle.magnifyingglass").font(.title3).foregroundStyle(accent)
                                VStack(alignment:.leading,spacing:6){
                                    Text(current.str("answer")).font(.system(size:14,weight:.medium)).fixedSize(horizontal:false,vertical:true)
                                    Text((current["terms"] as? [String] ?? []).prefix(7).joined(separator:"   ·   ")).lineLimit(2).font(.caption).foregroundStyle(dim)
                                }
                            }
                            evidence
                            if !linked.isEmpty && current.str("intent") != "操作"{
                                if h.current.str("id")==linked{
                                    Text("沿用原单与已确认选材。新要求请在退回修改时补充，或复制交给 ChatGPT Web / TRAE 后回填。").font(.caption).foregroundStyle(dim)
                                    WorkDetail(h:h,j:h.current).id(linked)
                                }else{Button("继续原任务"){h.refresh(linked)}}
                            }
                            resources
                            if linked.isEmpty && !["查找","操作"].contains(current.str("intent")){plan}
                        }.padding(.trailing,7)
                    }.onChange(of:current.str("id")){_,_ in proxy.scrollTo("head",anchor:.top)}
                }
                editor
            }
            if !c.issue.isEmpty{
                HStack{
                    Text(c.issue).foregroundStyle(copper).font(.callout).lineLimit(3).textSelection(.enabled)
                    Button("账号与额度"){m.go("access")}.buttonStyle(.link)
                }
            }
        }.padding(.horizontal,24).padding(.bottom,16)
        .onAppear{c.load();h.refresh();typing=true}
        .onChange(of:current.str("id")){_,_ in correction="";replay=[];h.refresh()}
        .onChange(of:linked){_,v in if !v.isEmpty{h.refresh(v)}}
        .alert("发送对话文字给 "+(gptIntent ? light.str("model"):intentModel)+" 判断意图？",isPresented:$confirmIntent){
            Button("取消",role:.cancel){}
            Button("确认调用"){
                if gptIntent{
                    c.request("intent",["id":current.str("id"),"provider":"codex","model":light.str("model"),"effort":light.str("effort"),"confirm":true])
                    return
                }
                guard let k=Vault.apiKey() else{c.issue="请在账号与额度配置 DeepSeek";return}
                c.request("intent",["id":current.str("id"),"model":intentModel,"confirm":true,"_key":k])
            }
        }message:{Text("仅发送本轮及前序需求，可能计费。不发送候选文件和知识卡。")}
        .sheet(isPresented:$weekly){
            VStack(alignment:.leading,spacing:14){
                Text("复用周报范围与结构").font(.headline)
                TextField("固定项目关键词，不含日期",text:$scope)
                TextField("周报模板",text:$template,axis:.vertical).lineLimit(3...6)
                Text("下次输入「沿用上次周报」。只按本周修改时间重新查找，不带回旧文件。").font(.caption)
                HStack{Button("取消"){weekly=false};Spacer();Button("确认保存"){send(["op":"advise.weekly","id":current.str("id"),"scope":scope,"template":template]){r in weekly=false;if m.check(r){m.flash("已保存周报模板")}}}}
            }.padding(22).frame(width:485).textFieldStyle(.roundedBorder)
        }
        .sheet(isPresented:$c.settings){KnowledgeSheet(c:c)}
        .sheet(isPresented:$c.preview){AdvicePreview(c:c,h:h,nodes:nodes,route:route,deep:deep).environmentObject(m)}
    }

    @ViewBuilder var evidence:some View{
        if !current.str("intent").isEmpty{
            VStack(alignment:.leading,spacing:6){
                HStack{
                    Pill(current.str("intent"))
                    Text("已有证据 · "+current.str("facts")).font(.caption)
                    Spacer()
                    if turns.joined().contains("周报"){Button("确认周报模板"){scope=current.str("scope");template=current.str("goal");weekly=true}.buttonStyle(.link)}
                }
                if current.str("intent")=="查找",let f=current.list("files").first{
                    Button("打开首项 · "+f.str("name")){m.open(f.str("path"))}.lineLimit(1).buttonStyle(.link)
                }else{
                    Text("推断　"+current.str("inference")).lineLimit(2)
                    Text("反例　"+current.str("counter")).foregroundStyle(dim)
                    Text("待核　"+current.str("gap")).foregroundStyle(copper)
                    DisclosureGroup("预览本地草稿与来源"){Text(current.str("draft")).textSelection(.enabled)}
                }
                DisclosureGroup("记录纠正与复用建议"){
                    HStack{
                        TextField("希望下次沿用的具体要求",text:$correction)
                        Button("记为偏好"){
                            send(["op":"advise.correction","id":current.str("id"),"rule":correction]){r in
                                if m.check(r){correction="";c.load();replay=r["examples"] as? [String] ?? [];m.flash("已更新偏好，下轮生效")}
                            }
                        }.disabled(clean(correction).isEmpty)
                    }
                    if !replay.isEmpty{
                        Text("同类纠正多次出现，原件签名未变。建议回放底稿对比后再更新 Skill 或工作流。")
                        ForEach(replay.indices,id:\.self){i in Button("查看范例 "+String(i+1)){m.open(replay[i])}}
                    }
                }
                if current.yes("ambiguous"){
                    HStack{
                        Picker("意图识别",selection:$gptIntent){Text("GPT 轻量").tag(true);Text("DeepSeek").tag(false)}.frame(width:210)
                        if gptIntent{Text(light.str("model"))}else{TextField("模型 ID",text:$intentModel).frame(width:150)}
                        Button("仅判断意图"){confirmIntent=true}.disabled(c.waiting)
                    }
                }
            }.font(.callout).card(12)
        }
    }
    @ViewBuilder var answerCard:some View{
        if let pair=replies.last{
            VStack(alignment:.leading,spacing:10){
                HStack{
                    Pill(pair.str("provider")=="codex" ? "GPT · Codex":"DeepSeek",accent)
                    Text((pair.yes("reported") ? "":"请求 · ")+pair.str("model")).font(.caption)
                    Spacer()
                    Text(pair.map("usage")["total_tokens"] == nil ? "用量未回报":String(pair.map("usage").num("total_tokens"))+" Token").font(.caption)
                    Button("复制回答"){m.copy(pair.str("reply"))}
                }
                Text(pair.str("reply")).font(.system(size:15)).textSelection(.enabled).fixedSize(horizontal:false,vertical:true)
                if replies.count>1{
                    DisclosureGroup("查看前面的问答"){
                        ForEach(replies.dropLast().indices,id:\.self){i in
                            Text(replies[i].str("user")).fontWeight(.medium).textSelection(.enabled)
                            Text(replies[i].str("reply")).textSelection(.enabled)
                            Divider()
                        }
                    }
                }
            }.card(16)
            Text("本机检索建议 · 未自动发送材料").font(.headline)
        }
        else if let last=turns.last{
            HStack{
                Pill("仅本地检索 · 未调用对话模型",dim)
                if clean(c.input).isEmpty{
                    Button("将原问题放回输入框"){c.input=last;typing=true}.buttonStyle(.link)
                }
            }
        }
    }
    var editor:some View{
        VStack(alignment:.leading,spacing:9){
            if !c.focus.isEmpty{HStack{Label(c.focus.str("name"),systemImage:"paperclip").lineLimit(1);Button("移除"){c.files.remove(c.focus.num("id"));c.focus=[:]}.buttonStyle(.link)}}
            ZStack(alignment:.topLeading){
                if c.input.isEmpty{Text(current.isEmpty ? "例如，结合上次的联调会议纪要，帮我写一份给领导的简短周报…":"补充要求，或点击上方「新对话」切换主题…").foregroundStyle(dim).padding(.top,1).padding(.leading,5)}
                TextEditor(text:$c.input).scrollContentBackground(.hidden).focused($typing).font(.system(size:15)).frame(height:current.isEmpty ? 70:39).disabled(c.waiting)
            }
            HStack{
                Picker("模式",selection:$mode){
                    ForEach(["自动","GPT 轻量","GPT 高阶","DeepSeek"],id:\.self){Text($0)}
                }.frame(width:156).disabled(c.waiting)
                if c.waiting{ProgressView();Text(c.chatting ? "等待模型…":"本机处理中…")}
                else{Text((mode=="自动" && channel != "本机" ? decision+" → ":"")+targetName).foregroundStyle(accent).lineLimit(1)}
                Spacer()
                Action("仅查本机","magnifyingglass"){c.ask()}.keyboardShortcut(.return,modifiers:.command).disabled(clean(c.input).isEmpty || c.waiting)
                Action(sendTitle,"arrow.up",true){dispatch()}.keyboardShortcut(.return,modifiers:[.command,.shift]).disabled(clean(c.input).isEmpty || c.waiting)
            }
            Text(channel=="本机" ? "本轮不调用模型。可预览材料与分工，再逐步派发。":"发送输入与同一服务最近至多 5 轮问答，消耗额度。切换服务不带历史，候选材料需预览。").font(.caption).foregroundStyle(dim)
        }.card(15).overlay(RoundedRectangle(cornerRadius:13).stroke(accent.opacity(typing ? 0.5:0.1)))
    }
    var resources:some View{
        VStack(alignment:.leading,spacing:11){
            HStack{
                ForEach(["文件","知识库","网页","助手"],id:\.self){tab in
                    let key=["文件":"files","知识库":"notes","网页":"pages","助手":"skills"][tab]!
                    Button{c.section=tab;c.more=false}label:{
                        Text(tab+"  "+String(current.list(key).count)).fontWeight(.medium).foregroundStyle(c.section==tab ? accent:dim).padding(.horizontal,11).padding(.vertical,7).background(c.section==tab ? accent.opacity(0.10):Color.clear).cornerRadius(7)
                    }.buttonStyle(.plain)
                }
                Spacer();Text("已选 \(selectedCount) 份材料").foregroundStyle(dim).font(.caption)
            }
            if c.section=="网页"{
                HStack{
                    TextField("仅发送此处的公开关键词给 Bing",text:$c.query).textFieldStyle(.roundedBorder)
                    Action("联网搜索","globe"){c.request("web",["id":current.str("id"),"query":c.query])}.disabled(clean(c.query).count<2 || c.waiting)
                    Button("浏览器查找"){
                        var q=URLComponents(string:"https://www.bing.com/search")!
                        q.queryItems=[URLQueryItem(name:"q",value:c.query)]
                        if let u=q.url{NSWorkspace.shared.open(u)}
                    }.disabled(clean(c.query).count<2)
                }
                Text("只返回网页标题、链接和检索摘要，请核实原始页面。").foregroundStyle(dim).font(.caption)
            }
            if c.section=="知识库"{
                let topics=current.list("topics")
                HStack{ForEach(topics.indices,id:\.self){i in
                    let topic=topics[i].str("name")
                    Button(topic){m.go("all",group:topic)}.buttonStyle(.link)
                }}.font(.caption)
            }
            if c.section=="助手"{Text("从本机目录匹配。勾选用于建议分工，也可以复制带助手引用的指令到 Codex。尚未运行。").font(.caption).foregroundStyle(dim)}
            if entries.isEmpty && c.section != "网页"{Text(c.section=="知识库" ? "还没有匹配的知识卡。在「知识库与偏好」添加项目口径或常用网页。":"暂无匹配，可补充关键词。").foregroundStyle(dim)}
            ForEach(entries.prefix(c.more ? 12:3).indices,id:\.self){i in
                let a=entries[i]
                Divider()
                row(a)
            }
            if entries.count>3{Button(c.more ? "收起":"展开其余 \(entries.count-3) 项"){c.more.toggle()}.buttonStyle(.link).font(.caption)}
        }.card(14)
    }
    @ViewBuilder func row(_ a:Obj)->some View{
        HStack(spacing:9){
            if c.section=="文件"{
                Toggle("",isOn:selected(a.num("id"),$c.files)).labelsHidden()
                Image(systemName:a.str("src").hasPrefix("微信") ? "bubble.left":"doc.text").foregroundStyle(accent)
                VStack(alignment:.leading,spacing:3){
                    Button(a.str("name")){m.open(a.str("path"))}.lineLimit(1).truncationMode(.middle).buttonStyle(.plain).help(compactPath(a.str("path")))
                    Text([a.str("src"),a.str("coverage"),a.str("version"),a.str("match")+"命中 "+a.str("hit"),String(dateStr(a.num("mt")).prefix(10))].joined(separator:" · ")).font(.caption).foregroundStyle(dim).lineLimit(1)
                }
                Spacer();Button("定位"){m.reveal(a.str("path"))}.buttonStyle(.link)
            }else if c.section=="助手"{
                Toggle("",isOn:selected(a.str("name"),$c.skills)).labelsHidden()
                VStack(alignment:.leading,spacing:4){Text(a.str("name")).fontWeight(.medium);Text(a.str("desc")).lineLimit(2).font(.caption).foregroundStyle(dim)}
                Spacer();Button("定位"){m.reveal(a.str("path"))}.buttonStyle(.link)
            }else if c.section=="网页",let u=URL(string:a.str("url")),u.scheme=="https"{
                Toggle("",isOn:selected(a.str("url"),$c.pages)).labelsHidden()
                VStack(alignment:.leading,spacing:4){Link(a.str("title"),destination:u).lineLimit(2);Text((u.host ?? "")+" · "+a.str("desc")).font(.caption).lineLimit(2).foregroundStyle(dim)}
            }else if c.section=="知识库"{
                Toggle("",isOn:selected(a.str("id"),$c.notes)).labelsHidden()
                DisclosureGroup(a.str("title")){Text(a.str("body")).font(.callout).textSelection(.enabled)}
            }
        }.toggleStyle(.checkbox)
    }
    var plan:some View{
        VStack(alignment:.leading,spacing:8){
            HStack{Text("推荐分工").font(.headline);Spacer();if current.yes("risk") || kind=="review" || dispatchKind(turns.joined(separator:" "))=="分阶段"{Pill("重点任务 · 加复核",copper)}else{Toggle("只用 DeepSeek 写作",isOn:$c.direct).toggleStyle(.checkbox)}}
            RouteStrip(steps:nodes,pos:0,done:false)
            if !current.str("preferences").isEmpty{Toggle("采用本次偏好  "+current.str("preferences"),isOn:$c.ruleOn).toggleStyle(.checkbox).lineLimit(2)}
            Text("助手建议  "+current.list("skills").prefix(3).map{$0.str("name")}.joined(separator:"  ·  ")).font(.caption).foregroundStyle(dim).lineLimit(1)
        }.card(14)
    }
}

struct KnowledgeSheet:View{
    @ObservedObject var c:AdviceState
    @State var rule=""; @State var title=""; @State var note=""; @State var error=""
    @Environment(\.dismiss) var dismiss
    @State var remove=""
    var body:some View{
        VStack(alignment:.leading,spacing:12){
            Text("知识库与偏好").font(.title2.bold())
            Text("下次默认带上哪些要求？").font(.headline)
            TextField("例如，命令行优先，用三句话先说结论，费用和进度要有来源。",text:$rule,axis:.vertical).lineLimit(2...4)
            Text("偏好保存在本机，可随时修改或清空。新一轮检索时生效，派发前还能取消。").font(.caption).foregroundStyle(dim)
            Divider()
            Text("新建知识卡").font(.headline)
            TextField("客户、项目或主题，可选",text:$title)
            TextField("粘贴项目口径、术语表，或一条 https 网页地址",text:$note,axis:.vertical).lineLimit(4...6)
            if !c.home.list("knowledge").isEmpty{
                ScrollView{
                    ForEach(c.home.list("knowledge").indices,id:\.self){i in
                        let k=c.home.list("knowledge")[i]
                        HStack{Text(k.str("title")).lineLimit(1);Spacer();Button("移除"){remove=k.str("id")}.buttonStyle(.link)}
                    }
                }.frame(maxHeight:100)
            }
            if !error.isEmpty{Text(error).foregroundStyle(copper)}
            HStack{Button("取消"){dismiss()}.keyboardShortcut(.cancelAction);Spacer()
                Action("保存到本机","checkmark",true){send(["op":"advise.remember","title":title,"body":note,"rule":rule]){r in
                    error=r.str("error");if error.isEmpty{c.home=r;dismiss()}
                }}
            }
        }.textFieldStyle(.roundedBorder).padding(22).frame(width:550).onAppear{rule=c.home.str("rule")}
        .alert("从知识库移除这张卡？",isPresented:Binding(get:{!remove.isEmpty},set:{if !$0{remove=""}})){
            Button("取消",role:.cancel){}
            Button("移除",role:.destructive){send(["op":"advise.forget","id":remove]){r in error=r.str("error");if error.isEmpty{c.home=r}}}
        }message:{Text("后续检索将不再使用。已保存的对话快照和任务保留原有内容。")}
    }
}
struct AdvicePreview:View{
    @EnvironmentObject var m:Desk
    @ObservedObject var c:AdviceState
    @ObservedObject var h:Hub
    let nodes:[Obj],route:String,deep:String
    @Environment(\.dismiss) var dismiss
    @AppStorage("maxOutput") var limit=2048
    @State var goal=""; @State var brief=""; @State var copied=false
    var body:some View{
        VStack(alignment:.leading,spacing:12){
            HStack{Text("确认选材").font(.title2.bold());Spacer();Pill("建单不调用模型")}
            RouteStrip(steps:nodes,pos:0,done:false)
            Text("任务目标").fontWeight(.semibold)
            TextEditor(text:$goal).frame(height:78).padding(6).overlay(RoundedRectangle(cornerRadius:8).stroke(stroke))
            Text("验收要求  "+c.prepared.str("accept")).font(.callout).foregroundStyle(dim).fixedSize(horizontal:false,vertical:true)
            HStack{Text("选材 · 可删改").fontWeight(.semibold);Spacer();Text("\(brief.count) / 5900 字").font(.caption).foregroundStyle(dim)}
            TextEditor(text:$brief).frame(height:148).padding(6).overlay(RoundedRectangle(cornerRadius:8).stroke(stroke))
            Text("建单仅存本机。直接问会发送目标、选材和同一服务最近至多 5 轮问答，消耗额度。GPT 使用轻量档。").font(.caption).foregroundStyle(dim).fixedSize(horizontal:false,vertical:true)
            if !h.error.isEmpty{Text(h.error).foregroundStyle(copper)}
            HStack{
                Button("返回"){dismiss()}.keyboardShortcut(.cancelAction)
                Spacer()
                Button(copied ? "已复制":"复制给 Codex"){
                    let refs=c.turn.list("skills").filter{c.skills.contains($0.str("name"))}.map{"[$"+$0.str("name")+"]("+$0.str("path")+")"}.joined(separator:" ")
                    m.copy(refs+"\n"+goal+"\n"+c.prepared.str("accept")+"\n"+brief);copied=true
                }
                Button("问 GPT"){
                    c.input=goal;dismiss();c.gpt(choose(h.data.list("catalog"),"light","low"),brief:brief)
                }.disabled(clean(goal).isEmpty || goal.count>2400 || brief.count>5900 || c.waiting)
                Button("直接问 DeepSeek"){
                    c.input=goal;dismiss();c.chat(deep,limit,brief:brief)
                }.disabled(clean(goal).isEmpty || goal.count>2400 || brief.count>5900 || c.waiting)
                Action("创建本机任务","arrow.right.circle",true){
                    let title=String(clean(goal).prefix(62))
                    let fields:Obj=["thread":c.turn.str("thread").isEmpty ? c.turn.str("id"):c.turn.str("thread"),"title":title,"goal":goal,"accept":c.prepared.str("accept"),"route":route,"plan":asPlan(nodes),"deepseek":deep,"brief":brief,"cap":limit]
                    h.action("create",[:],fields){ok in
                        if ok{dismiss();m.flash("已创建，可在对话中继续")}
                    }
                }.disabled(clean(goal).isEmpty || brief.count>5900 || h.busy.contains(""))
            }
        }.padding(22).frame(width:780).onAppear{goal=c.prepared.str("goal");brief=c.prepared.str("brief");h.error=""}
    }
}
