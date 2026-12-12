import SwiftUI
import Foundation
import AppKit

func clean(_ s:String)->String{s.trimmingCharacters(in:.whitespacesAndNewlines)}
func tintFor(_ w:String)->Color{w=="codex" ? blue:(w=="trae" ? violet:accent)}
func modeName(_ s:String)->String {["studio":"Codex 分阶段","deepseek":"DeepSeek · 文本执行","hybrid":"Codex + DeepSeek","pair":"Codex + TRAE","multi":"多角色复核","codex":"单端 · Codex","trae":"单端 · TRAE"][s] ?? s}
func phase(_ j:Obj)->String {
    let now=j.map("now")
    switch j.str("state"){
    case "running":return role(now.str("who"))+" 执行中"
    case "done":return "已验收"
    case "review":return "待我验收"
    case "cancelled":return "已停止"
    case "failed":return "失败 · 可重试"
    default:return "待 "+role(now.str("who"))+" "+now.str("label")
    }
}
func amount(_ d:Obj,_ k:String="total_tokens")->String{
    if d[k] is NSNumber {return d.num(k).formatted()}
    return "—"
}
func totalText(_ d:Obj)->String {
    if d.num("covered")>0{return amount(d,"total")+" Token"}
    return d.num("attempts")==0 ? "尚无执行":"用量未回报"
}
final class Hub:ObservableObject{
    @Published var data:Obj=[:]
    @Published var error=""
    @Published var selected=""
    @Published var busy=Set<String>()
    var current:Obj{data.map("detail")}
    var jobs:[Obj]{data.list("jobs")}
    var serial=0
    func refresh(_ id:String?=nil){
        if let id=id{selected=id}
        serial+=1;let seq=serial
        send(["op":"work.list","id":selected]){r in
            guard seq==self.serial else{return}
            if !r.str("error").isEmpty{self.error=r.str("error");return}
            self.data=r; self.selected=r.map("detail").str("id")
        }
    }
    func action(_ op:String,_ job:Obj,_ fields:Obj=[:],done:@escaping(Bool)->Void = {_ in}){
        let key=job.str("id")
        guard !busy.contains(key) else{return}
        busy.insert(key);error=""
        var q=fields
        q["op"]="work."+op;q["id"]=key;q["rev"]=job.num("rev")
        send(q){r in
            self.busy.remove(key)
            let ok=r.str("error").isEmpty
            if !ok{self.error=r.str("error")}
            if op=="create" && ok{self.refresh(r.str("id"))}else{self.refresh()}
            done(ok)
        }
        if op=="run"{DispatchQueue.main.asyncAfter(deadline:.now()+0.4){self.refresh()}}
    }
}
struct Composer:View{
    @EnvironmentObject var m:Desk
    @ObservedObject var h:Hub
    @Environment(\.dismiss) var dismiss
    @State var title=""
    @State var goal=""
    @State var accept=""
    @State var mode="auto"
    @State var edits:[String:Obj]=[:]
    var kindHint:String{classify(title+" "+goal+" "+URL(fileURLWithPath:m.attach).pathExtension)}
    @AppStorage("preferPlus") var preferPlus=true
    var route:String{mode=="auto" ? budgetRoute(suggestedRoute(kindHint),preferPlus):mode}
    var planNodes:[Obj]{sequenceFor(route,kindHint,h.data.list("catalog"),deep,edits)}
    @AppStorage("preferredModel") var deep="deepseek-flash"
    @AppStorage("maxOutput") var limit=2048
    @State var trae=""
    @FocusState var focused:Bool
    var body:some View{
        VStack(alignment:.leading,spacing:10){
            HStack{Text("发起任务").font(.title2.bold());Spacer();Pill("本机建单 · 暂不调用模型")}
            Menu("套用常用模板"){
                Button("提炼周报"){goal="按本周完成、本周总结、下周计划整理。明确实际产出和待协同事项。"}
                Button("核对交付"){goal="对照交付要求和现有证据，列出已满足、未验证、遗留风险、负责人和截止日期。"}
                Button("整理客户需求"){goal="整理客户原话、业务目标、可复用能力、缺口、验证方式和下次沟通要问的问题。"}
                Button("技术评审"){goal="从架构、时延、容量、可用性和成本审查方案。区分实测与估算，给出可复现的验证步骤。"}
            }.frame(width:165)
            TextField("标题可留空，默认取目标首行",text:$title)
            Text("任务目标").fontWeight(.semibold)
            TextEditor(text:$goal).focused($focused).font(.body).frame(height:60).padding(7).background(.white).cornerRadius(8).overlay(RoundedRectangle(cornerRadius:8).stroke(stroke))
            TextField("验收标准（选填）",text:$accept,axis:.vertical).lineLimit(1...3)
            ModelDesigner(mode:$mode,edits:$edits,catalog:h.data.list("catalog"),nodes:planNodes,kind:kindHint,active:route)
            if route=="deepseek" || route=="hybrid"{
                Text("DeepSeek 最多输出 "+String(limit)+" Token  ·  在「账号与额度」调整").foregroundStyle(dim).font(.caption)
            }
            HStack{
                Action(m.attach.isEmpty ? "附加材料":"更换材料","paperclip"){
                    let p=NSOpenPanel();p.canChooseDirectories=false;p.allowsMultipleSelection=false
                    if p.runModal() == .OK,let url=p.url{m.attach=url.path}
                }
                if !m.attach.isEmpty{
                    Text(URL(fileURLWithPath:m.attach).lastPathComponent).lineLimit(1).truncationMode(.middle)
                    Button("移除"){m.attach=""}.buttonStyle(.link)
                }else{Text("可选一份文档、图片或源码，最多 32 MiB").font(.caption).foregroundStyle(dim)}
            }
            Text("建单只复制所选材料。派发前请核对内容。DeepSeek 仅处理预览文字，文档最多取前 6,000 字符。CLI 可读取工作目录。").font(.caption).foregroundStyle(dim).fixedSize(horizontal:false,vertical:true)
            if !h.error.isEmpty{Text(h.error).foregroundStyle(copper)}
            HStack{Spacer();Button("取消"){dismiss()}.keyboardShortcut(.cancelAction)
                Action("创建任务","plus",true){
                    h.action("create",[:],["title":title,"goal":goal,"accept":accept,"route":route,"plan":asPlan(planNodes),"trae":trae,"file":m.attach,"deepseek":clean(deep),"cap":limit]){ok in
                        if ok{dismiss();m.flash("已建单，等你派发")}
                    }
                }.disabled(clean(goal).isEmpty || h.busy.contains(""))
            }
        }.padding(22).frame(width:660).textFieldStyle(.roundedBorder).preferredColorScheme(.light).onAppear{h.error="";goal=m.suggestion;if m.suggestion.hasPrefix("根据可见材料"){mode="deepseek"};focused=true}
    }
}

struct RouteStrip:View{
    let steps:[Obj];let pos:Int;let done:Bool
    var body:some View{
        HStack(spacing:4){
            ForEach(steps.indices,id:\.self){i in
                let node=steps[i],active=i==pos && !done,passed=i<pos || done
                let c=passed ? accent:(active ? tintFor(node.str("who")):dim)
                if i>0{Image(systemName:"chevron.right").font(.caption2.weight(.bold)).foregroundStyle(stroke)}
                VStack(spacing:6){
                    HStack(spacing:4){
                        Image(systemName:passed ? "checkmark.circle.fill":(active ? "largecircle.fill.circle":"circle")).font(.caption)
                        Text(role(node.str("who"))).font(.system(size:12,weight:.semibold))
                    }
                    Text(node.str("label")).font(.system(size:12,weight:active ? .bold:.regular))
                    RouteMeta(node:node)
                }.lineLimit(1).minimumScaleFactor(0.7).foregroundStyle(c).frame(maxWidth:.infinity).padding(.vertical,11).background(c.opacity(active ? 0.105:0.045)).cornerRadius(9).overlay(RoundedRectangle(cornerRadius:9).stroke(active ? c.opacity(0.5):.clear))
            }
        }
    }
}
struct MeterPanel:View{
    let d:Obj
    var rows:[Obj]{d.list("models")}
    var body:some View{
        VStack(alignment:.leading,spacing:13){
            HStack{
                Text("模型用量").font(.headline);Spacer()
                Text(totalText(d)).font(.system(size:18,weight:.semibold).monospacedDigit()).foregroundStyle(accent)
            }
            HStack(spacing:9){
                Pill("\(d.num("attempts")) 次执行",blue)
                Pill("自动 \(d.num("auto"))")
                Pill("补录 \(d.num("manual"))",violet)
                if d.num("missing")>0{Pill("未回报 \(d.num("missing"))",copper)}
                if d.num("failed")>0{Pill("失败 \(d.num("failed"))",copper)}
            }
            ForEach(rows.indices,id:\.self){i in
                let r=rows[i],c=tintFor(r.str("who"))
                VStack(alignment:.leading,spacing:6){
                    HStack{
                        Text(role(r.str("who"))).fontWeight(.semibold).foregroundStyle(c)
                        Text(r.str("label")).lineLimit(1).truncationMode(.middle).help(r.str("label"))
                        Spacer()
                        Text("\(r.num("covered")) / \(r.num("attempts")) 次有总量").font(.caption).foregroundStyle(dim)
                        Text(r.num("covered")==0 ? "未回报":amount(r)).fontWeight(.semibold).monospacedDigit()
                    }
                    if r.num("covered")>0{
                        GeometryReader{geo in
                            Capsule().fill(pale).overlay(alignment:.leading){Capsule().fill(c).frame(width:geo.size.width*min(1,CGFloat(r.num("total_tokens"))/CGFloat(max(1,d.num("total")))))}
                        }.frame(height:5)
                    }
                    HStack(spacing:16){
                        ForEach(["input_tokens","output_tokens","cached_input_tokens","reasoning_output_tokens"],id:\.self){k in
                            let title=["input_tokens":"输入","output_tokens":"输出","cached_input_tokens":"缓存","reasoning_output_tokens":"推理"][k]!
                            Text(title+" "+amount(r,k)+(r.num(k+"_count")>0 && r.num(k+"_count")<r.num("attempts") ? "*":""))
                        }
                    }.font(.caption.monospacedDigit()).foregroundStyle(dim)
                }
            }
            Text(rows.isEmpty ? "完成一次客户端执行或回填结果后，这里将按客户端和模型分别显示用量。":"仅合计有总量的执行。缓存与推理不另加。— 表示缺失，* 表示部分回报。请求型号未获客户端确认时单独列出。").font(.caption).foregroundStyle(dim).fixedSize(horizontal:false,vertical:true)
        }.card(16)
    }
}

struct TaskDialog:View{
    @ObservedObject var h:Hub
    let job:Obj,op:String,event:Obj
    @Environment(\.dismiss) var dismiss
    @State var note=""
    @State var model=""
    @State var input=""
    @State var output=""
    @State var cached=""
    @State var reasoning=""
    @State var total=""
    @State var nextModel:String?
    @State var nextEffort:String?
    var mid:String{nextModel ?? job.map("now").str("requested")}
    var level:String{nextEffort ?? job.map("now").str("effort")}
    var who:String{job.map("now").str("who")}
    var name:String{role(who)}
    var heading:String{["manual":"回填外部结果 · 原计划 "+name,"run":"派发给 "+name,"reject":"退回修改","meter":"补录实际用量","accept":"确认验收","cancel":"停止任务"][op] ?? ""}
    func apply(){
        var fields:Obj=["note":note,"model":model,"input_tokens":input,"output_tokens":output,"cached_input_tokens":cached,"reasoning_output_tokens":reasoning,"total_tokens":total,"seq":event.num("seq"),"confirmed":op=="run","tool":h.data.map("tools").str(who)]
        if op=="run" && who=="codex"{
            fields["override"]=mid;fields["effort"]=level
        }
        if op=="run" && who=="deepseek"{
            guard let key=Vault.apiKey(), !key.isEmpty else{h.error="请先在「账号与额度」中保存 DeepSeek API Key";return}
            fields["_key"]=key;fields["preview"]=job.str("instruction")
        }
        if op=="run"{dismiss()}
        h.action(op,job,fields){ok in if ok && op != "run"{dismiss()}}
    }
    var body:some View{
        VStack(alignment:.leading,spacing:15){
            Text(heading).font(.title2.bold())
            Text(job.str("title")).fontWeight(.medium).lineLimit(2)
            if op=="run"{
                Text(who=="deepseek" ? "将下方预览文字和通用写作指令发送至 DeepSeek，可能产生费用。仅生成文字，输出上限 "+String(job.num("cap"))+" Token。":"本次只执行当前阶段。客户端可能将目标、历史回复和目录中的材料发送给模型并消耗额度。").foregroundStyle(copper).fixedSize(horizontal:false,vertical:true)
                if who=="codex"{
                    ModelSelector(catalog:h.data.list("catalog"),stage:job.map("now").str("label"),mid:mid,effort:level){id,v in nextModel=id;nextEffort=v}
                }else{Text("请求模型  "+(mid.isEmpty ? "客户端默认":mid)).fontWeight(.semibold)}
                Text(compactPath(h.data.map("tools").str(who))).font(.caption).foregroundStyle(dim).textSelection(.enabled)
                ScrollView{Text(job.str("instruction")).frame(maxWidth:.infinity,alignment:.leading).textSelection(.enabled).font(.callout).padding(12)}.frame(height:225).background(.white).cornerRadius(9)
            }
            if op=="manual" || op=="reject"{
                Text(op=="manual" ? "粘贴客户端的实际回复，提交后流转到下一步。":"写明需要修改的地方。原记录和用量会保留。").foregroundStyle(dim)
                TextEditor(text:$note).font(.body).frame(height:120).padding(8).background(.white).cornerRadius(8)
            }
            if op=="meter" || op=="manual"{
                if op=="meter"{Text("第 \(event.num("seq")) 条 · "+role(event.str("who"))+" · "+event.str("label")).foregroundStyle(dim)}
                if event.str("model").isEmpty || event.str("model_by")=="manual"{TextField("实际模型 ID（可留空）",text:$model)}
                if event.str("meter") != "auto" || !(event.map("usage")["total_tokens"] is NSNumber){
                    HStack{TextField("输入",text:$input);TextField("输出",text:$output);TextField("总量",text:$total)}
                    HStack{TextField("其中缓存",text:$cached);TextField("其中推理",text:$reasoning)}
                    Text("按客户端报告填整数，未知留空。输入加输出会自动求和。补录覆盖原手填数值，执行次数不变。").font(.caption).foregroundStyle(dim).fixedSize(horizontal:false,vertical:true)
                }
            }
            if op=="accept"{Text("已检查所有结果和交付物，确认完成本单。").foregroundStyle(dim)}
            if op=="cancel"{Text("将停止后续流转，历史记录与用量保留。").foregroundStyle(dim)}
            if !h.error.isEmpty{Text(h.error).foregroundStyle(copper)}
            HStack{Spacer();Button("返回"){dismiss()}.keyboardShortcut(.cancelAction)
                Action(op=="run" ? "确认执行此步":"确认",op=="run" ? "paperplane":"checkmark",true){apply()}.disabled((["manual","reject"].contains(op) && clean(note).isEmpty) || h.busy.contains(job.str("id")))
            }
        }.textFieldStyle(.roundedBorder).padding(24).frame(width:560).preferredColorScheme(.light)
        .onAppear{
            h.error=""
            if op=="manual"{note=event.str("fromArchive")}
            if op=="meter"{
                if event.str("model_by")=="manual"{model=event.str("model")}
                if event.str("meter")=="manual"{
                    let u=event.map("usage")
                    func val(_ k:String)->String{u[k] is NSNumber ? String(u.num(k)):""}
                    input=val("input_tokens");output=val("output_tokens");cached=val("cached_input_tokens");reasoning=val("reasoning_output_tokens")
                    if input.isEmpty || output.isEmpty{total=val("total_tokens")}
                }
            }
        }
    }
}
struct WorkDetail:View{
    @EnvironmentObject var m:Desk
    @ObservedObject var h:Hub
    let j:Obj
    @State private var op=""
    @State private var show=false
    @State private var record:Obj=[:]
    @State private var opened:Obj=[:]
    var who:String{j.map("now").str("who")}
    var status:String{j.str("state")}
    var waiting:Bool{["ready","failed"].contains(status)}
    var tools:Obj{h.data.map("tools")}
    @State private var transfer=false
    @State private var returned=""
    func dialog(_ name:String,_ e:Obj=[:]){op=name;record=e;opened=j;show=true}
    var body:some View{
        VStack(alignment:.leading,spacing:13){
            VStack(alignment:.leading,spacing:12){
                HStack{
                    Pill(modeName(j.str("route")),blue)
                    Text(j.str("id")).font(.caption.monospacedDigit()).foregroundStyle(dim).textSelection(.enabled)
                    Spacer()
                    Button("工作目录"){NSWorkspace.shared.open(URL(fileURLWithPath:j.str("work"),isDirectory:true))}.buttonStyle(.link)
                    if waiting || status=="review"{Menu{Button("停止任务"){dialog("cancel")}}label:{Image(systemName:"ellipsis.circle")}.menuStyle(.borderlessButton).fixedSize()}
                }
                Text(j.str("title")).font(.system(size:19,weight:.semibold)).textSelection(.enabled)
                if j.str("title") != j.str("goal"){Text(j.str("goal")).textSelection(.enabled).fixedSize(horizontal:false,vertical:true)}
                Text("验收要求  "+j.str("accept")).foregroundStyle(dim).font(.callout).textSelection(.enabled)
                if !j.str("input").isEmpty{Label(j.str("input")+"  ·  材料副本",systemImage:"paperclip").font(.caption)}
                RouteStrip(steps:j.list("steps"),pos:j.num("pos"),done:status=="done")
                Text("节点优先显示回报型号，缺失时显示请求型号。Token 含重试，* 表示部分回报。").font(.caption).foregroundStyle(dim)
                actions
            }.card(16)
            if status=="review",let e=j.list("events").first(where:{$0.str("status")=="ok"}){
                VStack(alignment:.leading,spacing:7){Text("最新交付意见").font(.headline);Text(e.str("note")).textSelection(.enabled).lineLimit(7)}.card(16)
            }
            MeterPanel(d:j.map("meter"))
            VStack(alignment:.leading,spacing:10){
                Text("流转记录").font(.headline)
                ForEach(j.list("events").indices,id:\.self){i in
                    let e=j.list("events")[i]
                    Divider()
                    LogLine(e:e){dialog("meter",e)}
                }
            }.card(16)
        }.sheet(isPresented:$transfer,onDismiss:{
            if !returned.isEmpty{dialog("manual",["fromArchive":returned]);returned=""}
        }){LocalTools(seed:"任务 "+j.str("id")+" · 阶段 "+String(j.num("pos")+1)+" · 修订 "+String(j.num("rev"))+"\n"+j.str("title")+"\n"+j.str("instruction"),returnResult:{returned=$0}).environmentObject(m)}
        .sheet(isPresented:$show){TaskDialog(h:h,job:opened,op:op,event:record)}
    }
    @ViewBuilder var actions:some View{
        if status=="running" || h.busy.contains(j.str("id")){
            HStack{ProgressView().controlSize(.small);Text("正在处理，进度会自动更新").foregroundStyle(accent)}
        }else if waiting{
            if tools.str(who).isEmpty{Text(role(who)+" 使用手动交接。复制指令到客户端，完成后回填。").foregroundStyle(copper).font(.caption)}
            HStack(spacing:8){
                if !tools.str(who).isEmpty{Action(status=="failed" ? "重试此步":"执行此步","play.fill",true){dialog("run")}}
                Button("归档交接"){transfer=true}
                Button("复制指令"){m.copy(j.str("instruction"))}
                Action("回填结果","arrow.down.doc"){dialog("manual")}
                if j.num("pos")>0{Button("退回"){dialog("reject")}.buttonStyle(.link)}
            }
        }else if status=="review"{
            HStack{Action("验收通过","checkmark",true){dialog("accept")};Action("退回修改","arrow.uturn.backward"){dialog("reject")}}
        }else{Pill(phase(j))}
    }
}
struct LogLine:View{
    let e:Obj;let change:()->Void
    var body:some View{
        VStack(alignment:.leading,spacing:6){
            HStack{
                Circle().fill(tintFor(e.str("who"))).frame(width:8,height:8)
                Text(role(e.str("who"))+" · "+e.str("label")).fontWeight(.semibold)
                if !e.str("effort").isEmpty{Pill("推理 · "+levelName(e.str("effort")),dim)}
                if e.str("status")=="failed"{Pill("失败",copper)}
                if e.str("status")=="ok"{Pill(e.str("source")=="api" ? "API 完成":(e.str("source")=="cli" ? "CLI 完成":"手动回填"))}
                Spacer();Text(dateStr(e.num("at"))).font(.caption).foregroundStyle(dim)
            }
            if e.str("kind")=="attempt" && e.str("status") != "running" {
                HStack{
                    Text(e.str("model").isEmpty ? (e.str("requested").isEmpty ? "型号未回报":"请求 · "+e.str("requested")):e.str("model")+(e.str("model_by")=="manual" ? "（手填）":"")).lineLimit(1).truncationMode(.middle)
                    Text(e.map("usage")["total_tokens"] is NSNumber ? amount(e.map("usage"))+" Token · "+(e.str("meter")=="auto" ? "自动":"手填"):"总量未回报")
                    if e["elapsed"] is NSNumber{Text("\(e.num("elapsed")) 秒")}
                    Spacer()
                    if e.str("meter") != "auto" || !(e.map("usage")["total_tokens"] is NSNumber) || e.str("model").isEmpty || e.str("model_by")=="manual" {Button("补录"){change()}.buttonStyle(.link)}
                }.font(.caption).foregroundStyle(dim)
            }
            if e.str("note").count>130{
                DisclosureGroup("查看完整回复"){Text(e.str("note")).frame(maxWidth:.infinity,alignment:.leading).textSelection(.enabled).padding(.top,6)}
            }else{Text(e.str("note")).textSelection(.enabled).foregroundStyle(e.str("status")=="failed" ? copper:dim).fixedSize(horizontal:false,vertical:true)}
        }.font(.callout)
    }
}

struct HubView:View{
    @EnvironmentObject var m:Desk
    @ObservedObject var h:Hub
    @State var filter=""
    var filtered:[Obj]{h.jobs.filter{filter.isEmpty || $0.str("title").localizedCaseInsensitiveContains(filter) || $0.str("id").localizedCaseInsensitiveContains(filter)}}
    var body:some View{
        VStack(alignment:.leading,spacing:12){
            if !h.error.isEmpty{
                HStack{Text(h.error).foregroundStyle(copper);Spacer();Button("关闭"){h.error=""}.buttonStyle(.link)}
            }
            if h.data.num("invalid")>0{Text("已跳过 \(h.data.num("invalid")) 条异常记录").foregroundStyle(copper)}
            if m.nav=="usage"{
                ScrollView{VStack(alignment:.leading,spacing:13){
                    MeterPanel(d:h.data.map("meter"))
                    VStack(alignment:.leading,spacing:12){
                        Text("按任务查看").font(.headline)
                        ForEach(h.jobs.indices,id:\.self){i in
                            let j=h.jobs[i],d=j.map("meter")
                            Divider()
                            Button{m.go("hub");h.refresh(j.str("id"))}label:{
                                HStack{
                                    Text(j.str("title")).lineLimit(1)
                                    Spacer();Text("\(d.num("attempts")) 次执行").foregroundStyle(dim)
                                    Text(totalText(d)).frame(width:145,alignment:.trailing).foregroundStyle(accent)
                                    Image(systemName:"chevron.right").foregroundStyle(dim)
                                }.contentShape(Rectangle())
                            }.buttonStyle(.plain)
                        }
                        if h.jobs.isEmpty{Text("从右上角新建任务，首次执行后即可查看用量。").foregroundStyle(dim)}
                    }.card()
                    Text("统计本工作台的任务。一次 API 请求、CLI 执行或手动回填各记一次执行，可能包含多轮模型请求。工程历史和离线演练不计入，账号账单以服务端为准。").foregroundStyle(dim).font(.callout).fixedSize(horizontal:false,vertical:true).padding(.horizontal,4)
                }.padding(.bottom,14)}
            }else{
                HStack(spacing:10){
                    ForEach(["deepseek","codex","trae"],id:\.self){w in
                        let path=h.data.map("tools").str(w)
                        Pill(role(w)+(w=="deepseek" ? " · API":(path.isEmpty ? " · 手动交接":" · 已检测 CLI")),path.isEmpty ? copper:tintFor(w)).help(path)
                    }
                    Text("CLI 登录以客户端为准").font(.caption).foregroundStyle(dim)
                    Spacer()
                    Button("管理密钥与额度"){m.go("access")}.buttonStyle(.link)
                }
                if h.jobs.isEmpty{
                    ScrollView{
                        VStack(alignment:.leading,spacing:18){
                            HStack{
                                VStack(alignment:.leading,spacing:6){
                                    Text("从一句需求开始").font(.system(size:22,weight:.bold))
                                    Text("建单后逐步派发，随时查看交接内容和用量。").foregroundStyle(dim)
                                }
                                Spacer()
                                Action("发起第一项任务","plus",true){m.compose()}
                            }
                            Examples(rows:h.data.list("catalog"))
                        }.card(21)
                        Templates().padding(.top,5)
                        MeterPanel(d:h.data.map("meter")).padding(.top,5)
                        HStack{Text("已有工程单和演练保留在工程记录中。").foregroundStyle(dim);Button("查看工程记录"){m.go("board")}.buttonStyle(.link);Spacer()}.padding(8)
                    }
                }else{
                    HStack(alignment:.top,spacing:15){
                        VStack(alignment:.leading,spacing:10){
                            TextField("搜索任务或编号",text:$filter).textFieldStyle(.roundedBorder)
                            Text("共 \(filtered.count) 项 · \(h.jobs.filter{$0.str("state")=="review"}.count) 项待验收").font(.caption).foregroundStyle(dim)
                            ScrollView{
                                LazyVStack(spacing:7){
                                    ForEach(filtered.indices,id:\.self){i in
                                        let t=filtered[i],active=t.str("id")==h.selected
                                        Button{h.refresh(t.str("id"))}label:{
                                            VStack(alignment:.leading,spacing:8){
                                                Text(t.str("title")).font(.system(size:13,weight:.semibold)).lineLimit(2).multilineTextAlignment(.leading)
                                                Text(phase(t)).foregroundStyle(t.str("state")=="failed" ? copper:accent).font(.caption.weight(.medium))
                                                ProgressView(value:Double(t.num("pos")+(t.str("state")=="done" ? 1:0)),total:Double(t.list("steps").count)).tint(accent)
                                                Text(totalText(t.map("meter"))).font(.caption).foregroundStyle(dim)
                                            }.padding(13).frame(maxWidth:.infinity,alignment:.leading).background(active ? accent.opacity(0.07):.white).cornerRadius(10).overlay(RoundedRectangle(cornerRadius:10).stroke(active ? accent:stroke))
                                        }.buttonStyle(.plain)
                                    }
                                }.padding(1)
                            }
                        }.frame(width:205)
                        ScrollView{WorkDetail(h:h,j:h.current).id(h.current.str("id")).padding(.bottom,15).padding(.horizontal,1)}
                    }
                }
            }
        }.padding(.horizontal,22).frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading).onAppear{h.refresh()}
    }
}
