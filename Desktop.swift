import SwiftUI
import AppKit
import Foundation

typealias Obj = [String:Any]
extension Dictionary where Key==String, Value==Any {
    func str(_ k:String) -> String {self[k] as? String ?? ""}
    func num(_ k:String) -> Int {(self[k] as? NSNumber)?.intValue ?? 0}
    func yes(_ k:String) -> Bool {(self[k] as? NSNumber)?.boolValue ?? false}
    func list(_ k:String) -> [Obj] {self[k] as? [Obj] ?? []}
    func map(_ k:String) -> Obj {self[k] as? Obj ?? [:]}
}
let accent=Color(red:0.015,green:0.44,blue:0.385)
let navy=Color(red:0.095,green:0.155,blue:0.23)
let dim=Color(red:0.33,green:0.39,blue:0.46)
let pale=Color(red:0.943,green:0.959,blue:0.97)
let stroke=Color(red:0.85,green:0.89,blue:0.91)
let blue=Color(red:0.18,green:0.36,blue:0.70)
let copper=Color(red:0.72,green:0.33,blue:0.12)
let violet=Color(red:0.43,green:0.30,blue:0.70)
let home=FileManager.default.homeDirectoryForCurrentUser
let appRoot=Bundle.main.bundleURL.deletingLastPathComponent()
let base=home.appendingPathComponent("Library/Application Support/FileDesk",isDirectory:true)
let dataURL=base.appendingPathComponent(".filedesk")
let resources=Bundle.main.resourceURL ?? appRoot
let kinds=["演示","PDF","文档","表格","图像","影音","压缩包","安装包","源码","其他"]
let tabs=[("all","全部文件","magnifyingglass"),("star","我的收藏","star"),("recent","近 30 天","clock"),("plan","待归档","tray"),
          ("storage","空间概览","internaldrive"),("large","大文件","arrow.up.doc"),("duplicate","重复文件","square.on.square"),("hold","待确认目录","checkmark.circle"),
          ("board","工程记录","arrow.triangle.branch"),("settings","索引设置","slider.horizontal.3"),("hub","任务中心","square.stack.3d.up"),("usage","模型用量","chart.bar.xaxis"),("access","账号与额度","key"),("wx","微信收件箱","bubble.left.and.bubble.right"),("advice","对话工作台","text.bubble")]
func size(_ n:Int)->String {
    let v=Double(n); if v>=1073741824 {return String(format:"%.2f GiB",v/1073741824)}
    if v>=1048576 {return String(format:"%.1f MiB",v/1048576)}
    if v>=1024 {return String(format:"%.0f KiB",v/1024)}
    return "\(n) B"
}
func dateStr(_ n:Int)->String {
    if n==0 {return "未统计"}
    let f=DateFormatter();f.dateFormat="yyyy-MM-dd HH:mm"; return f.string(from:Date(timeIntervalSince1970:Double(n)))
}
func timeStr(_ s:String)->String {
    if let dt=ISO8601DateFormatter().date(from:s){return dateStr(Int(dt.timeIntervalSince1970))};return s
}
func compactPath(_ p:String)->String {p.replacingOccurrences(of:home.path+"/",with:"~/")}
func icon(_ k:String)->(String,Color) {
    switch k {
    case "演示":return ("rectangle.on.rectangle.angled",copper)
    case "PDF":return ("doc.richtext",Color(red:0.78,green:0.25,blue:0.23))
    case "文档":return ("doc.text",blue)
    case "表格":return ("tablecells",accent)
    case "图像":return ("photo",violet)
    case "压缩包","安装包":return ("shippingbox",copper)
    case "源码":return ("chevron.left.forwardslash.chevron.right",dim)
    case "影音":return ("play.rectangle",violet)
    default:return ("doc",dim)
    }
}
func role(_ s:String)->String {s=="deepseek" ? "DeepSeek" : (s=="codex" ? "Codex" : (s=="trae" ? "TRAE":s))}
func stage(_ s:String)->String {["READY":"待领取","WORKING":"实现中","REVIEW":"待复核","DONE":"已验收","CANCELLED":"已取消"][s] ?? s}
func send(_ request:Obj, done:@escaping(Obj)->Void) {
    DispatchQueue.global(qos:.userInitiated).async {
        var result:Obj=[:]
        do {
            let p=Process(),input=Pipe(),output=Pipe()
            p.executableURL=URL(fileURLWithPath:"/usr/bin/python3")
            p.arguments=["-I","-B",resources.appendingPathComponent("engine.py").path,dataURL.path,base.path]
            p.standardInput=input;p.standardOutput=output;p.standardError=FileHandle.nullDevice
            let payload=try JSONSerialization.data(withJSONObject:request)
            try p.run()
            input.fileHandleForWriting.write(payload);input.fileHandleForWriting.closeFile()
            let data=output.fileHandleForReading.readDataToEndOfFile();p.waitUntilExit()
            result=try JSONSerialization.jsonObject(with:data) as? Obj ?? ["error":"索引服务返回无效数据"]
        }catch {result=["error":"无法调用本机索引服务，请检查应用位置、Python 3 和目录权限。"+error.localizedDescription]}
        let reply=result
        DispatchQueue.main.async { done(reply) }
    }
}

final class Desk:ObservableObject {
    @Published var nav="advice"
    let chat=AdviceState()
    @Published var composer=false; @Published var attach=""
    let hub=Hub()
    let wx=WXReceiver()
    @Published var onlyDup=false
    @Published var onlyNotes=false
    @Published var suggestion=""
    func compose(_ file:String="",_ seed:String=""){attach=file;suggestion=seed;go("hub");composer=true}
    @Published var text="";@Published var kind="";@Published var topic="";@Published var root="";@Published var digest="";@Published var sort="date"
    @Published var days=0;@Published var offset=0;@Published var focus=0
    @Published var bodyOn=true;@Published var busy=false
    @Published var info:Obj=[:];@Published var found:Obj=[:];@Published var item:Obj=[:];@Published var detail:Obj=[:];@Published var board:Obj=[:]
    @Published var progress="";@Published var notice="";@Published var error="";@Published var task="";@Published var rehearsal=false
    private var epoch=0, ticket=0
    var files:[Obj]{found.list("rows")}
    var navTitle:String{
        if !digest.isEmpty{return "相同内容"}
        if !topic.isEmpty{return topic}
        return tabs.first{$0.0==nav}?.1 ?? ["checked":"已找到外部副本","inspect":"需单独核对"][nav] ?? "全部文件"
    }
    var listMode:Bool{!["storage","settings","board","hub","usage","access","advice"].contains(nav)}
    func check(_ a:Obj)->Bool{if !a.str("error").isEmpty{error=a.str("error");return false};return true}
    func flash(_ s:String){notice=s;DispatchQueue.main.asyncAfter(deadline:.now()+3){if self.notice==s{self.notice=""}}}
    func update(_ initial:Bool=false){
        send(["op":"stats"]){r in
            guard self.check(r) else{return}
            self.info=r
            if initial && r.map("scan").num("at")==0 {self.run("refresh",initial:true)}
            if self.listMode {self.search(false)}
        }
    }
    func run(_ op:String,initial:Bool=false){
        guard !busy else{return};busy=true;progress="正在准备…"
        send(["op":op]){r in
            self.busy=false;self.progress=""
            guard self.check(r) else{return}
            self.update()
            if initial && op=="refresh"{self.run("measure");return}
            if op=="wechat" || op=="unwechat"{self.flash(op=="wechat" ? "微信附件已更新":"微信附件已移出索引");return}
            let msg = op=="contents" ? "新增 \(r.num("added")) 份正文片段，跳过 \(r.num("skipped")) 份" : (op=="measure" ? "目录统计已更新":"索引已更新，核对 \(r.num("checked")) 份候选文件")
            self.flash(msg)
        }
    }
    func tick(){
        if busy,let data=try? Data(contentsOf:dataURL.appendingPathComponent("progress.json")),
           let a=try? JSONSerialization.jsonObject(with:data) as? Obj,!a.str("phase").isEmpty{
            progress=a.str("phase")+"  \(a.num("n"))"+(a.num("total")>0 ? "/\(a.num("total"))":"")
        }
        if nav=="board"{loadBoard()}
        if ["hub","usage"].contains(nav){hub.refresh()}
    }
    func go(_ tab:String,group:String="",type:String="",match:String=""){
        onlyDup=false;onlyNotes=false;nav=tab;kind=type;topic=group;root="";digest=match;text="";days=0;offset=0
        sort=["large","duplicate","checked","inspect","hold"].contains(tab) ? "size":"date"
        item=[:];detail=[:];found=[:];epoch+=1
        if listMode {search()} else if tab=="board"{loadBoard()} else {update()}
    }
    func loadBoard(){
        send(["op":"board"]){r in if self.check(r){self.board=r}}
    }
    func search(_ reset:Bool=true,delayed:Bool=false){
        if !listMode{return}
        if reset{offset=0}
        epoch+=1;let id=epoch
        DispatchQueue.main.asyncAfter(deadline:.now()+(delayed ? 0.28:0)){
            if self.epoch != id || !self.listMode{return}
            let q:Obj=["op":"search","mode":(self.nav=="wx" && self.onlyNotes ? "notes":self.nav),"onlyDup":self.onlyDup,"text":self.text,"kind":self.kind,"topic":self.topic,"root":self.root,"sort":self.sort,"days":self.days,"digest":self.digest,"body":self.bodyOn,"offset":self.offset,"limit":60]
            send(q){r in
                guard self.epoch==id,self.check(r) else{return}
                self.found=r
                let current=self.item.num("id")
                if let same=self.files.first(where:{$0.num("id")==current}){self.pick(same)}
                else{self.pick(self.files.first ?? [:])}
            }
        }
    }
    func pick(_ a:Obj){
        item=a;detail=[:]
        guard !a.isEmpty else{return}
        let id=a.num("id")
        send(["op":"copies","id":id,"path":a.str("path"),"text":text]){r in
            if self.item.num("id")==id,self.check(r){self.detail=r}
        }
    }
    func mark(_ a:Obj,_ field:String,_ value:Any){
        send(["op":"mark","id":a.num("id"),"path":a.str("path"),"field":field,"value":value]){r in
            if self.check(r){self.flash("已更新本机分类，原件位置不变");self.update()}
        }
    }
    func copy(_ s:String){
        NSPasteboard.general.clearContents();NSPasteboard.general.setString(s,forType:.string);flash("已复制")
    }
    func reveal(_ s:String){
        if s.isEmpty || !FileManager.default.fileExists(atPath:s){error="当前位置已失效，请更新索引。";return}
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath:s)])
    }
    func open(_ s:String){
        let p=URL(fileURLWithPath:s)
        let allowed="pdf pptx ppt key docx doc txt md xls xlsx rtf pages numbers csv jpeg jpg png heic gif tiff webp mp4 mov mp3 m4a wav".split(separator:" ").map(String.init)
        guard allowed.contains(p.pathExtension.lowercased()),p.resolvingSymlinksInPath().path==p.path else{reveal(s);return}
        if !NSWorkspace.shared.open(p){error="无法打开文档，请在 Finder 检查路径和默认应用。"}
    }
    func addRoot(){
        let p=NSOpenPanel();p.canChooseFiles=false;p.canChooseDirectories=true;p.allowsMultipleSelection=false;p.prompt="加入索引"
        if p.runModal() == .OK,let u=p.url{
            send(["op":"add","path":u.path]){r in if self.check(r){self.run("refresh")}}
        }
    }
}
struct Pill:View{
    var title:String;var color:Color=accent
    init(_ s:String,_ c:Color=accent){title=s;color=c}
    var body:some View {Text(title).font(.system(size:11,weight:.medium)).foregroundColor(color).padding(.horizontal,8).padding(.vertical,4).background(color.opacity(0.09)).clipShape(RoundedRectangle(cornerRadius:6))}
}
struct Action:View{
    let label:String, symbol:String
    let main:Bool
    let fn:()->Void
    init(_ l:String,_ s:String,_ m:Bool=false,_ f:@escaping()->Void){label=l;symbol=s;main=m;fn=f}
    var body:some View{Button(action:fn){Label(label,systemImage:symbol).font(.system(size:12,weight:.medium)).padding(.horizontal,11).frame(height:31).foregroundStyle(main ? .white:navy).background(main ? accent:Color.white).clipShape(RoundedRectangle(cornerRadius:8)).overlay(RoundedRectangle(cornerRadius:8).stroke(main ? accent:stroke))}.buttonStyle(.plain)}
}
extension View{
    func card(_ padding:CGFloat=18)->some View {self.padding(padding).frame(maxWidth:.infinity,alignment:.leading).background(.white).clipShape(RoundedRectangle(cornerRadius:13)).overlay(RoundedRectangle(cornerRadius:13).stroke(stroke,lineWidth:0.75))}
}
struct Side:View{
    @EnvironmentObject var m:Desk
    func count(_ id:String)->String {
        guard let key=["all":"total","star":"stars","large":"large","duplicate":"dupGroups","hold":"pending"][id] else{return ""}
        return m.info.num(key).formatted()
    }
    func entry(_ i:Int)->some View{
        let t=tabs[i]
        let active=(m.nav==t.0 && m.topic.isEmpty && m.digest.isEmpty) || (t.0=="hold" && ["checked","inspect"].contains(m.nav))
        return Button{m.go(t.0)}label:{
            HStack(spacing:10){
                Image(systemName:t.2).frame(width:18)
                Text(t.1).fontWeight(active ? .semibold:.regular)
                Spacer();Text(count(t.0)).font(.system(size:11).monospacedDigit()).foregroundStyle(active ? accent:dim)
            }.padding(.horizontal,11).frame(height:34).background(active ? accent.opacity(0.11):.clear).clipShape(RoundedRectangle(cornerRadius:8))
        }.buttonStyle(.plain).foregroundColor(active ? accent:navy)
    }
    func section(_ text:String)->some View{Text(text).font(.system(size:11,weight:.semibold)).foregroundStyle(dim).padding(.leading,12).padding(.top,14).padding(.bottom,3)}
    var body:some View{
        VStack(alignment:.leading,spacing:3){
            HStack(spacing:10){Image(systemName:"folder.fill.badge.magnifyingglass").font(.system(size:24)).foregroundStyle(accent);Text("文件台").font(.system(size:20,weight:.bold))}.padding(.leading,10).padding(.bottom,5)
            ScrollView{
                VStack(alignment:.leading,spacing:2){
                    section("智能工作台");entry(14);entry(10);entry(13);entry(11);entry(12);entry(8)
                    section("查找");ForEach(0..<4,id:\.self){entry($0)}
                    section("整理");ForEach(4..<8,id:\.self){entry($0)}
                    entry(9)
                    section("项目分类")
                    ForEach(m.info.list("topics").indices,id:\.self){i in
                        let t=m.info.list("topics")[i]
                        if t.num("count")>0{
                            Button{m.go("all",group:t.str("name"))}label:{
                                HStack(spacing:7){Image(systemName:"folder").foregroundColor(accent);Text(String(t.str("name").dropFirst(t.str("name")=="未分类" ? 0:3))).lineLimit(1);Spacer();Text(t.num("count").formatted()).font(.caption2).foregroundStyle(dim)}
                                    .font(.system(size:12)).padding(.horizontal,10).frame(height:30).background(m.topic==t.str("name") ? accent.opacity(0.1):.clear).cornerRadius(7)
                            }.buttonStyle(.plain)
                        }
                    }
                }
            }.scrollIndicators(.hidden)
            Divider()
            VStack(alignment:.leading,spacing:7){
                HStack{Text("本机可用").foregroundStyle(dim);Spacer();Text(size(m.info.num("free"))).fontWeight(.medium)}
                ProgressView(value:max(0,min(1,1-Double(m.info.num("free"))/Double(max(m.info.num("volume"),1))))).tint(copper)
                Text("索引占用 "+size(m.info.num("db"))).foregroundStyle(dim)
            }.font(.caption).padding(.horizontal,10).padding(.vertical,9)
        }.padding(.horizontal,12).padding(.top,10).padding(.bottom,7).frame(width:206).background(Color(red:0.932,green:0.946,blue:0.956))
    }
}

struct Metric:View{
    let label:String,value:String,sub:String,sym:String,color:Color
    let fn:()->Void
    var body:some View{
        Button(action:fn){
            VStack(alignment:.leading,spacing:9){
                HStack{Image(systemName:sym).foregroundStyle(color);Text(label).font(.system(size:13,weight:.medium));Spacer();Image(systemName:"arrow.up.right").font(.caption).foregroundStyle(dim)}
                Text(value).font(.system(size:26,weight:.bold,design:.rounded)).foregroundColor(navy)
                Text(sub).foregroundColor(dim).font(.system(size:11)).lineLimit(1).minimumScaleFactor(0.8)
            }.card(15)
        }.buttonStyle(.plain)
    }
}
struct HomePanel:View{
    @EnvironmentObject var m:Desk
    var s:Obj{m.info}
    var body:some View{
        ScrollView{
            VStack(alignment:.leading,spacing:15){
                HStack(spacing:13){
                    Metric(label:"已索引文件",value:s.num("total").formatted(),sub:"正文片段 \(s.num("details").formatted()) 份",sym:"magnifyingglass",color:blue){m.go("all")}
                    Metric(label:"待确认目录",value:size(s.num("matchedBytes")),sub:"\(s.num("matched")) 份有外部副本，\(s.num("pending")-s.num("matched")) 份需核对",sym:"doc.on.doc",color:accent){m.go("hold")}
                    Metric(label:"大文件",value:String(s.num("large")),sub:"每份至少 100 MiB",sym:"arrow.up.doc",color:copper){m.go("large")}
                    Metric(label:"相同内容",value:String(s.num("dupGroups"))+" 组",sub:"SHA-256 核对 · 同硬链接不计",sym:"square.on.square",color:violet){m.go("duplicate")}
                }
                HStack(alignment:.top,spacing:15){
                    VStack(alignment:.leading,spacing:12){
                        HStack{Text("目录占用").font(.headline);Spacer();Action("重算","arrow.clockwise"){m.run("measure")}.disabled(m.busy)}
                        Text("点击目录在 Finder 定位。应用容器只统计大小。").font(.caption).foregroundStyle(dim)
                        let u=s.list("usage")
                        if u.isEmpty {Text(m.busy ? "正在统计，其他功能可继续使用。":"选择“重算”以统计常用目录。").foregroundColor(dim).padding(.vertical)}
                        ForEach(u.indices,id:\.self){i in
                            let row=u[i]
                            Button{m.reveal(row.str("path"))}label:{
                                HStack(spacing:8){
                                    Text(row.str("name")+(row.yes("partial") ? "*":"")).font(.system(size:12)).lineLimit(1).frame(width:96,alignment:.leading)
                                    GeometryReader{g in
                                        let v=Double(row.num("n"))/Double(max(1,u.first?.num("n") ?? 1))
                                        ZStack(alignment:.leading){
                                            Capsule().fill(pale)
                                            Capsule().fill(row.str("path").contains("/Library/") ? blue:accent).frame(width:max(2,g.size.width*v))
                                        }
                                    }.frame(height:8)
                                    Text(size(row.num("n"))).monospacedDigit().font(.caption).frame(width:79,alignment:.trailing)
                                }.contentShape(Rectangle())
                            }.buttonStyle(.plain)
                        }
                        Text("统计于 "+dateStr(s.num("usage_at"))+"   * 仅包含可读取部分").font(.caption2).foregroundStyle(dim).padding(.top,4)
                    }.card()
                    VStack(spacing:14){
                        VStack(alignment:.leading,spacing:10){
                            Text("按类型查找").font(.headline)
                            Text("仅统计已索引文件，与左侧目录有重叠。").font(.caption).foregroundColor(dim)
                            let types=s.list("types")
                            ForEach(types.prefix(6).indices,id:\.self){i in
                                let t=types[i],style=icon(t.str("name"))
                                Button{m.go("all",type:t.str("name"))} label:{
                                    HStack{Image(systemName:style.0).frame(width:19).foregroundStyle(style.1);Text(t.str("name"));Spacer();Text(t.num("count").formatted()+" 份").font(.caption).foregroundStyle(dim);Text(size(t.num("n"))).font(.caption.monospacedDigit()).frame(width:82,alignment:.trailing);Image(systemName:"chevron.right").font(.caption2).foregroundStyle(dim)}.contentShape(Rectangle())
                                }.buttonStyle(.plain)
                            }
                        }.card()
                        VStack(alignment:.leading,spacing:10){
                            Label("先核对，再归档",systemImage:"checkmark.shield").font(.headline).foregroundStyle(accent)
                            Text("在待确认目录中优先检查没有独立副本的项目。相同内容不代表可以安全删除，统计值也不能直接当作可释放空间。").fixedSize(horizontal:false,vertical:true).font(.system(size:12)).foregroundStyle(dim)
                            HStack{Action("逐项核对","doc.text.magnifyingglass",true){m.go("inspect")};Action("外部副本","rectangle.stack"){m.go("checked")}}
                        }.card()
                    }
                }
                HStack{
                    Label("上次更新   "+dateStr(s.map("scan").num("at")),systemImage:"clock").foregroundStyle(dim)
                    Spacer();Action("查看协作进度","arrow.triangle.branch"){m.go("board")}
                }
            }.padding(.horizontal,23).padding(.bottom,22)
        }
    }
}
struct FindBar:View{
    @EnvironmentObject var m:Desk
    @FocusState var focused:Bool
    var body:some View{
        HStack(spacing:10){
            Image(systemName:"magnifyingglass").foregroundStyle(accent).font(.title3)
            TextField("搜索文件或正文，例如  示例 PPT  或  周报 近90天",text:$m.text)
                .focused($focused).font(.system(size:15)).textFieldStyle(.plain)
                .onChange(of:m.text){_,_ in
                    if !m.listMode && !m.text.isEmpty{m.nav="all";m.kind="";m.root="";m.topic="";m.digest="";m.days=0;m.sort="date"}
                    m.search(true,delayed:true)
                }.onSubmit{m.search()}
            if !m.text.isEmpty{Button{m.text=""}label:{Image(systemName:"xmark.circle.fill").foregroundStyle(dim)}.buttonStyle(.plain)}
            Toggle("正文片段",isOn:$m.bodyOn).toggleStyle(.checkbox).font(.system(size:12)).onChange(of:m.bodyOn){_,_ in m.search()}
            Text("⌘ F").font(.system(size:11,weight:.medium)).foregroundStyle(dim).padding(.horizontal,7).padding(.vertical,3).background(pale).cornerRadius(4)
        }.padding(.horizontal,15).frame(height:46).background(.white).clipShape(RoundedRectangle(cornerRadius:11)).overlay(RoundedRectangle(cornerRadius:11).stroke(focused ? accent:stroke,lineWidth:1.2)).onChange(of:m.focus){_,_ in focused=true}
    }
}
struct Inspector:View{
    @EnvironmentObject var m:Desk
    var a:Obj{m.item}
    var path:String{a.str("path")}
    var body:some View{
        ScrollView{
            VStack(alignment:.leading,spacing:13){
                let style=icon(a.str("kind"))
                HStack{
                    Image(systemName:style.0).font(.system(size:31)).foregroundColor(style.1)
                    Spacer()
                    Button{m.mark(a,"star",a.yes("star") ? 0:1)}label:{Image(systemName:a.yes("star") ? "star.fill":"star").font(.title3).foregroundStyle(a.yes("star") ? copper:dim)}.buttonStyle(.plain).help("收藏或取消收藏")
                }
                Text(a.str("name")).font(.headline).lineLimit(4).textSelection(.enabled)
                HStack{Pill(a.str("kind"),style.1);Text(size(a.num("n"))).fontWeight(.medium);Spacer()}
                Text(dateStr(a.num("mt"))+" 修改").font(.caption).foregroundStyle(dim)
                Text(compactPath(path)).font(.system(size:11)).lineLimit(6).foregroundColor(dim).textSelection(.enabled)
                HStack{
                    Action("打开","arrow.up.right.square",true){m.open(path)}
                    Action("定位","folder"){m.reveal(path)}
                    Button{m.compose(path)}label:{Image(systemName:"plus.square")}.buttonStyle(.plain).help("用此文件新建任务")
                    Button{m.copy(path)}label:{Image(systemName:"doc.on.doc").frame(width:25,height:26)}.buttonStyle(.plain).help("复制完整路径")
                }
                if !m.detail.isEmpty && !m.detail.yes("fresh"){Text("文件已变更或移走，请更新索引。").foregroundStyle(copper)}
                Divider()
                duplicateInfo
                Divider()
                Action("带到对话工作台","text.bubble"){m.chat.use(a);m.go("advice")}
                SummaryPanel(file:a).id(a.num("id"))
                Divider()
                Text("项目分类").fontWeight(.medium)
                Menu(a.str("topic")){
                    ForEach(m.info.list("topics").indices,id:\.self){i in
                        let t=m.info.list("topics")[i].str("name")
                        Button(t){m.mark(a,"custom",t)}
                    }
                    Divider();Button("恢复自动分类"){m.mark(a,"custom","")}
                }.frame(maxWidth:.infinity)
                HStack{
                    ForEach(["待归档","保留"],id:\.self){v in
                        Button{m.mark(a,"flag",a.str("flag")==v ? "":v)}label:{
                            Label(v,systemImage:a.str("flag")==v ? "checkmark.circle.fill":"circle").font(.system(size:12)).foregroundStyle(a.str("flag")==v ? accent:dim)
                        }.buttonStyle(.plain)
                    }
                }
                Text("仅修改本机标签，不移动原件。").font(.caption).foregroundStyle(dim)
                if !m.detail.str("excerpt").isEmpty{
                    Divider();Text("正文索引片段").fontWeight(.medium)
                    Text(m.detail.str("excerpt")).font(.system(size:12)).lineLimit(6).foregroundStyle(dim).textSelection(.enabled)
                }

            }.padding(17).frame(maxWidth:.infinity,alignment:.leading)
        }.frame(width:263).background(Color.white)
    }
    @ViewBuilder var duplicateInfo:some View{
        HStack{Text("重复情况").fontWeight(.semibold);Spacer();Pill(duplication(a).0,duplication(a).1)}
        if a.yes("pendingCheck"){Text("仍有同大小文件未核实，请更新索引。").font(.caption).foregroundStyle(copper)}
        if a.str("dupState")=="single"{Text("上次索引中未发现内容相同的独立副本。").font(.caption).foregroundStyle(dim)}
        if a.str("dupState")=="empty"{Text("零字节文件单列，不计入重复组。").font(.caption).foregroundStyle(dim)}
        if a.yes("differentNamesake"){
            DisclosureGroup("同名但内容不同"){
                let names=m.detail.list("namesakes")
                ForEach(names.indices,id:\.self){i in
                    Button(compactPath(names[i].str("path"))+" · "+size(names[i].num("n"))){m.reveal(names[i].str("path"))}.buttonStyle(.link).font(.caption).lineLimit(3)
                }
            }.font(.caption).foregroundStyle(copper)
        }
        if a.yes("hold") {Pill(a.yes("verified") ? "已匹配目录外副本":"需单独核对",a.yes("verified") ? accent:copper)}
        if a.num("links")>1 {Text("存在多条硬链接，不计为普通候选。").font(.caption).foregroundStyle(copper)}
        if a.num("copies")>0{
            Text("SHA-256  "+String(a.str("digest").prefix(16))+"…").font(.system(size:10,design:.monospaced)).foregroundStyle(dim).textSelection(.enabled)
            let other=m.detail.list("others")
            ForEach(other.prefix(5).indices,id:\.self){i in
                let c=other[i]
                Button{m.reveal(c.str("path"))}label:{
                    VStack(alignment:.leading,spacing:4){
                        Label(c.yes("fresh") ? (c.yes("hold") ? "待确认目录内":c.str("source")+" · "+String(dateStr(c.num("mt")).prefix(10))):"已变更，需重新核验",systemImage:"folder")
                            .font(.caption).foregroundColor(c.yes("fresh") ? accent:copper)
                        Text(compactPath(c.str("path"))).font(.caption2).foregroundStyle(dim).lineLimit(4).multilineTextAlignment(.leading)
                    }
                }.buttonStyle(.plain)
            }
            Button("查看该组全部文件"){m.go("all",match:a.str("digest"))}.buttonStyle(.link)
        }
    }
}
struct FileLine:View{
    @EnvironmentObject var m:Desk
    let a:Obj
    var body:some View{
        let style=icon(a.str("kind"))
        HStack(spacing:11){
            Image(systemName:style.0).font(.system(size:18,weight:.medium)).foregroundColor(style.1).frame(width:34,height:37).background(style.1.opacity(0.08)).cornerRadius(7)
            VStack(alignment:.leading,spacing:5){
                HStack(spacing:4){
                    if a.yes("star"){Image(systemName:"star.fill").foregroundStyle(copper).font(.caption)}
                    Text(a.str("name")).lineLimit(1).truncationMode(.middle).fontWeight(.medium)
                    if a.yes("bodyhit"){Pill("正文",blue)}
                    if !a.str("flag").isEmpty{Pill(a.str("flag"))}
                }
                Text(a.str("where")).font(.caption).lineLimit(1).truncationMode(.middle).foregroundStyle(dim)
            }
            Spacer(minLength:2)
            if a.yes("hold"){Image(systemName:a.yes("verified") ? "checkmark.circle":"questionmark.diamond").foregroundStyle(a.yes("verified") ? accent:copper)}
            Pill(duplication(a).0,duplication(a).1).fixedSize().help("按全库文件内容核对，份数包含当前文件。同一硬链接只计一次。")
            VStack(alignment:.trailing,spacing:5){
                Text(size(a.num("n"))).font(.system(size:12).monospacedDigit())
                Text(String(dateStr(a.num("mt")).prefix(10))).font(.caption).foregroundStyle(dim)
            }.frame(width:82,alignment:.trailing)
        }.padding(.horizontal,11).frame(height:61)
            .background(m.item.num("id")==a.num("id") ? accent.opacity(0.095):.white).contentShape(Rectangle())
            .onTapGesture(count:2){m.open(a.str("path"))}.onTapGesture{m.pick(a)}
            .contextMenu{
                Button("从此文件发起任务"){m.compose(a.str("path"))}
                Button("在 Finder 中显示"){m.reveal(a.str("path"))}
                Button("复制路径"){m.copy(a.str("path"))}
                Button(a.yes("star") ? "取消收藏":"收藏"){m.mark(a,"star",a.yes("star") ? 0:1)}
                Button(a.str("flag")=="待归档" ? "移出待归档":"标为待归档"){m.mark(a,"flag",a.str("flag")=="待归档" ? "":"待归档")}
            }
    }
}
struct FileResults:View{
    @EnvironmentObject var m:Desk
    var filters:some View{
        HStack(spacing:10){
            Picker("",selection:$m.kind){Text("所有类型").tag("");ForEach(kinds,id:\.self){Text($0).tag($0)}}.labelsHidden().frame(width:105).onChange(of:m.kind){_,_ in m.search()}
            Picker("",selection:$m.root){
                Text("全部目录").tag("")
                ForEach(m.info.list("roots").indices,id:\.self){i in
                    let v=m.info.list("roots")[i];Text(v.str("name")).tag(v.str("path"))
                }
            }.labelsHidden().frame(width:115).onChange(of:m.root){_,_ in m.search()}
            Picker("",selection:$m.days){Text("不限时间").tag(0);ForEach([7,30,90,365],id:\.self){Text("近 \($0) 天").tag($0)}}.labelsHidden().frame(width:108).onChange(of:m.days){_,_ in m.search()}
            if !["duplicate","hold"].contains(m.nav) {
                Picker("",selection:$m.sort){Text("最新修改").tag("date");Text("最大优先").tag("size");Text("按名称").tag("name")}.labelsHidden().frame(width:103).onChange(of:m.sort){_,_ in m.search()}
            }
            Spacer()
            if m.nav != "duplicate"{Toggle("只看重复",isOn:$m.onlyDup).toggleStyle(.checkbox).onChange(of:m.onlyDup){_,_ in m.search()}}
            Button("重置"){m.go(m.nav=="wx" ? "wx":"all")}.buttonStyle(.link)
        }
    }
    var body:some View{
        VStack(alignment:.leading,spacing:10){
            filters
            if m.nav=="hold" {
                HStack{Text("仅核对已索引项目");Spacer();Button("需单独核对 \(m.info.num("pending")-m.info.num("matched"))"){m.go("inspect")};Button("已匹配 \(m.info.num("matched"))"){m.go("checked")}}.font(.caption)
            } else if m.nav=="duplicate"{Text("全库同大小文件用 SHA-256 核对，含微信小文件。份数含当前文件，硬链接不重复计数。").font(.caption).foregroundStyle(dim)}
            HStack(spacing:0){
                VStack(spacing:0){
                    if m.files.isEmpty{
                        Spacer();Image(systemName:"doc.text.magnifyingglass").font(.system(size:32)).foregroundStyle(dim)
                        Text(m.found.isEmpty ? "查询中…":"没有符合条件的文件").padding(.top,10)
                        Text("可试试「示例 PPT」或「设计 PDF」").foregroundStyle(dim).font(.caption).padding(.top,4)
                        Spacer()
                    }else{
                        ScrollView{
                            LazyVStack(spacing:0){
                                let items=m.files
                                ForEach(items.indices,id:\.self){i in FileLine(a:items[i]);Divider()}
                            }
                        }.id(m.offset)
                    }
                    Divider()
                    HStack{
                        Text("\(m.found.num("total").formatted()) 份 · "+size(m.found.num("n"))).foregroundStyle(dim)
                        Spacer()
                        Button{m.offset=max(0,m.offset-60);m.search(false)}label:{Image(systemName:"chevron.left")}.disabled(m.offset==0)
                        Text("\(m.offset/60+1) / \(max(1,(m.found.num("total")+59)/60))").monospacedDigit()
                        Button{m.offset+=60;m.search(false)}label:{Image(systemName:"chevron.right")}.disabled(m.offset+60>=m.found.num("total"))
                    }.padding(10).font(.caption)
                }.frame(maxWidth:.infinity,maxHeight:.infinity)
                if !m.item.isEmpty{Divider();Inspector()}
            }.background(.white).clipShape(RoundedRectangle(cornerRadius:12)).overlay(RoundedRectangle(cornerRadius:12).stroke(stroke))
        }.padding(.horizontal,23).padding(.bottom,19)
    }
}

let demoSteps:[(String,String,String,String)] = [
    ("READY","codex","派工","约定连接查询以当前通道为准，数据超过 60 秒返回未知。"),
    ("WORKING","trae","start","领取任务，按约定范围实现。Codex 可同步设计反例。"),
    ("REVIEW","trae","submit","四个基础用例通过，交给 Codex 复核。"),
    ("REVIEW","codex","prove 未通过","恰好 60 秒时误判为未知，反例未通过。"),
    ("READY","codex","reject","退回原实现方，修复时间边界。"),
    ("WORKING","trae","start","将过期判据调整为超过 60 秒。"),
    ("REVIEW","trae","submit","重新送审，等待新版本的独立验证。"),
    ("REVIEW","codex","prove","测试 60/61 秒、时钟偏差和切换通道，四个反例通过。"),
    ("DONE","codex","accept","再次运行基础回归，记录技术验收结果。")]
func demoTask(_ i:Int)->Obj {
    let logs:[Obj]=demoSteps.prefix(i+1).enumerated().map{(index,entry) in
        ["role":entry.1,"action":entry.2,"note":entry.3,"at":"演练  \(index+1)"] as Obj}
    return ["id":"SIM-01","stage":demoSteps[i].0,"owner":"trae","reviewer":"codex","mode":"multi",
            "goal":"双通道 · 切换后状态查询","accept":"不借用另一通道的状态，60 秒仍有效，61 秒为未知。","log":logs]
}
func eventTitle(_ op:String)->String {
    let labels=["start":"领取","submit":"送审","prove":"反例验证","reject":"退回","accept":"验收","cancel":"取消"]
    let token=op.components(separatedBy:" ").first ?? ""
    return (labels[token] ?? token)+(op.contains("未通过") ? "未通过":"")
}
struct FlowRail:View{
    let rec:Obj
    let stages=["READY","WORKING","REVIEW","DONE"]
    var body:some View{
        let current=stages.firstIndex(of:rec.str("stage")) ?? -1
        HStack(spacing:7){
            ForEach(stages.indices,id:\.self){i in
                let done=i<current || (i==3 && current==3)
                let owner=i==1 ? rec.str("owner"):rec.str("reviewer")
                let tint=owner=="trae" ? blue:accent
                HStack(spacing:10){
                    ZStack{Circle().fill(done || i==current ? tint:pale).frame(width:26,height:26)
                        if done{Image(systemName:"checkmark").foregroundColor(.white)}
                        else{Text(String(i+1)).font(.system(size:12,weight:.bold)).foregroundColor(i==current ? .white:dim)}
                    }
                    VStack(alignment:.leading,spacing:4){
                        Text(stage(stages[i])).fontWeight(.semibold)
                        Text(role(owner)).font(.caption).foregroundColor(i<=current ? tint:dim)
                    }
                }.padding(.vertical,14).frame(maxWidth:.infinity)
                    .background(i==current ? tint.opacity(0.09):pale.opacity(0.6))
                    .clipShape(RoundedRectangle(cornerRadius:9))
                    .overlay(RoundedRectangle(cornerRadius:9).stroke(i==current ? tint:.clear,lineWidth:1.2))
                if i<3{Image(systemName:"arrow.right").foregroundColor(i<current ? accent:dim.opacity(0.6))}
            }
        }
    }
}
struct BoardPanel:View{
    @EnvironmentObject var m:Desk
    @State var step=2
    var jobs:[Obj]{m.board.list("tasks")}
    var rec:Obj{m.rehearsal ? demoTask(step) : (jobs.first(where:{$0.str("file")==m.task}) ?? jobs.first ?? [:])}
    var s:String{rec.str("stage")}
    var who:String{role(["READY","WORKING"].contains(s) ? rec.str("owner"):rec.str("reviewer"))}
    var next:String{
        switch s{
        case "READY":return "核对任务和允许范围，领取后再开始。"
        case "WORKING":return "完成约定修改和自测，送审后停止写入。"
        case "REVIEW":return (rec.str("mode")=="multi" && rec.str("proof").isEmpty && !m.rehearsal) ? "先执行独立反例，再复测或退回。":"检查改动和断言，复测通过后验收，有问题则退回。"
        case "CANCELLED":return "已取消，项目文件未自动回滚。"
        default:return "技术验收已记录，未执行发布。"
        }
    }
    var body:some View{
        ScrollView{
            VStack(alignment:.leading,spacing:15){
                HStack{
                    Picker("",selection:$m.rehearsal){
                        Text("本机任务 · \(jobs.count)").tag(false)
                        Text("双端流程演示").tag(true)
                    }.pickerStyle(.segmented).labelsHidden().frame(width:290)
                    Spacer()
                    if !m.rehearsal{
                        Menu(rec.str("id").isEmpty ? "选择任务":rec.str("id")){
                            ForEach(jobs.indices,id:\.self){i in
                                let j=jobs[i];Button(j.str("id")+" · "+stage(j.str("stage"))+" · "+compactPath(j.str("root"))){m.task=j.str("file")}
                            }
                        }.frame(maxWidth:230).disabled(jobs.isEmpty)
                        Pill("每 5 秒读取记录")
                    }else{Pill("合成示例 · 不调用模型",copper)}
                }
                if m.board.num("invalid")>0{Text("有 \(m.board.num("invalid")) 条状态记录无法解析，已跳过。").foregroundStyle(copper)}
                if rec.isEmpty {
                    VStack(alignment:.leading,spacing:13){
                        Text("还没有本地任务").font(.headline)
                        Text("在任务中心新建任务，或查看本机已有的 flow 工程记录。")
                        Action("查看双端演示","play.fill",true){m.rehearsal=true}
                    }.card()
                }else{
                    VStack(alignment:.leading,spacing:14){
                        HStack{
                            Pill(rec.str("id"),blue);Pill(["solo":"单 Agent","pair":"双端接力","multi":"多 Agent"][rec.str("mode")] ?? "任务",violet)
                            Spacer();Pill(stage(s))
                        }
                        Text(rec.str("goal")).font(.system(size:17,weight:.semibold)).fixedSize(horizontal:false,vertical:true)
                        FlowRail(rec:rec)
                        if s != "DONE" && s != "CANCELLED"{
                            HStack{Text(who+" · 下一步").fontWeight(.semibold).foregroundStyle(accent);Text(next).foregroundStyle(dim);Spacer()
                                if !m.rehearsal {
                                    Action("复制交接口令","doc.on.doc"){m.copy("请先读工作区 AGENTS.md，运行 ./flow show "+rec.str("id")+"。核对当前状态和角色。"+next+" 完成后给出证据和未测项。")}
                                }
                            }
                        }else{Text(next).foregroundStyle(dim)}
                        if m.rehearsal{
                            HStack{
                                Action("上一步","chevron.left"){step=max(0,step-1)}.disabled(step==0)
                                Slider(value:Binding(get:{Double(step)},set:{step=Int($0)}),in:0...Double(demoSteps.count-1),step:1)
                                Text("\(step+1) / \(demoSteps.count)").monospacedDigit()
                                Action(step==demoSteps.count-1 ? "从头演练":"下一步", "chevron.right",true){step=(step+1)%demoSteps.count}
                            }
                        }else{
                            HStack{Text(compactPath(rec.str("root"))).font(.caption).foregroundStyle(dim).lineLimit(1).truncationMode(.middle);Spacer()
                                Action("定位任务单","folder"){m.reveal(rec.str("file"))}}
                        }
                    }.card()
                    if rec.str("mode")=="multi"{
                        HStack(alignment:.top,spacing:13){
                            VStack(alignment:.leading,spacing:6){Label("TRAE · 唯一写入方",systemImage:"pencil").foregroundColor(blue).bold()
                                Text("实现功能、自测和送审。可由 ct-impact 只读排查调用影响。").foregroundStyle(dim)}.card(15)
                            VStack(alignment:.leading,spacing:6){Label("Codex · 独立验证",systemImage:"checklist").foregroundColor(accent).bold()
                                Text("可由 ct_acceptance 设计反例。按同一快照复测，决定通过或退回。").foregroundStyle(dim)}.card(15)
                        }
                    }
                    timeline
                }
            }.padding(.horizontal,23).padding(.bottom,20)
        }
    }
    var timeline:some View{
        VStack(alignment:.leading,spacing:12){
            HStack{Text("交接时间线").font(.headline);Spacer()
                Text(m.rehearsal ? "示例回放":"以任务日志为准，非进程监控").font(.caption).foregroundStyle(dim)}
            let logs=rec.list("log")
            ForEach(Array(logs.indices.reversed()),id:\.self){i in
                let e=logs[i]
                let bad=e.str("action").contains("未通过") || e.str("action")=="reject"
                let color=bad ? copper:(e.str("role")=="trae" ? blue:accent)
                HStack(alignment:.top,spacing:12){
                    Text(timeStr(e.str("at"))).font(.system(size:11).monospacedDigit()).frame(width:120,alignment:.leading).foregroundColor(dim).padding(.top,4)
                    Circle().fill(color).frame(width:9,height:9).padding(.top,6)
                    VStack(alignment:.leading,spacing:5){
                        HStack{Pill(role(e.str("role")),color);Text(eventTitle(e.str("action"))).fontWeight(.medium)
                            if e["code"] != nil{Text("退出码 \(e.num("code"))").font(.caption).foregroundColor(color)}
                            if !e.str("hash").isEmpty{Text(String(e.str("hash").prefix(10))).font(.system(size:11,design:.monospaced)).foregroundColor(dim)}
                            Spacer()
                            if !m.rehearsal && !e.str("file").isEmpty && !e.str("file").contains("/") && !e.str("file").hasPrefix("."){
                                Button("定位证据"){m.reveal(URL(fileURLWithPath:rec.str("file")).deletingLastPathComponent().appendingPathComponent(e.str("file")).path)}.buttonStyle(.link)
                            }
                        }
                        Text(e.str("note")).foregroundColor(dim).textSelection(.enabled).fixedSize(horizontal:false,vertical:true)
                    }
                }
                if i>0{Divider()}
            }
            Text("验收条件").fontWeight(.semibold);Text(rec.str("accept")).foregroundStyle(dim).textSelection(.enabled)
        }.card()
    }
}
struct PreferencesPanel:View{
    @EnvironmentObject var m:Desk
    var body:some View{
        ScrollView{
            VStack(alignment:.leading,spacing:15){
                VStack(alignment:.leading,spacing:11){
                    HStack{Text("本机索引").font(.headline);Spacer();Pill(size(m.info.num("db")))}
                    Text("索引文件名、位置、类型、时间、大小和项目标签。更新时核对元数据，仅对同尺寸候选读取文件计算摘要。原件不移动、不删除。")
                    Text("正文片段可选。提取 PPTX、DOCX、XLSX、PDF、MD 和 TXT 中可读的前段文字，优先 Office。每份约 4,000 字以内，文本预算约 24 MiB。PDF 最多解析前十页，不含 OCR。").foregroundStyle(dim)
                    HStack{Action("更新索引","arrow.clockwise",true){m.run("refresh")};Action("补充正文片段","text.magnifyingglass"){m.run("contents")};Action("重算目录占用","chart.bar"){m.run("measure")}}.disabled(m.busy)
                    let last=m.info.map("scan")
                    Text("上次更新 "+dateStr(last.num("at"))+"   ·   读取异常 \(last.num("errors"))   ·   云端或零分配文件跳过 \(last.num("skipped"))   ·   核对失败 \(m.info.map("hashed").num("errors"))").font(.caption).foregroundStyle(dim)
                    if let lost=last["incomplete"] as? [String],!lost.isEmpty{Text("未完整读取 "+lost.joined(separator:"、")+"，保留了上次的索引。请检查目录权限。").foregroundColor(copper)}
                    Text(compactPath(dataURL.path)).textSelection(.enabled).font(.system(size:11,design:.monospaced))
                }.card()
                VStack(alignment:.leading,spacing:12){
                    HStack{Text("扫描范围").font(.headline);Spacer();Action("添加文件夹","folder.badge.plus"){m.addRoot()}.disabled(m.busy)}
                    let roots=m.info.list("roots")
                    ForEach(roots.indices,id:\.self){i in
                        let r=roots[i]
                        HStack{Label(r.str("name"),systemImage:"folder").frame(width:145,alignment:.leading);Text(compactPath(r.str("path"))).foregroundStyle(dim).lineLimit(1);Spacer();Button("定位"){m.reveal(r.str("path"))}.buttonStyle(.link)}
                    }
                    Text("覆盖常用办公文档、图片、影音、压缩包、安装包、工作区源码和其他 20 MiB 以上文件。跳过隐藏、依赖、构建、照片图库及应用包等路径。应用容器不建立内容索引。").font(.caption).foregroundStyle(dim)
                }.card()
                VStack(alignment:.leading,spacing:8){
                    Text("检索技巧").font(.headline)
                    Text("多个条件用空格分隔。例如「设计 PDF」「周报 近90天」「下载 100MB」「业务 ext:pptx」。范围词支持今天、本周、本月、桌面、下载、文稿和工作区。")
                    Text("项目分类按路径和关键词初分，可在文件详情手动更正。索引仅保存在本机，未配置云服务或常驻进程。").foregroundStyle(dim)
                }.card()
            }.padding(.horizontal,23).padding(.bottom,22)
        }
    }
}
struct DeskView:View{
    @EnvironmentObject var m:Desk
    var body:some View{
        HStack(spacing:0){
            Side();Divider()
            VStack(alignment:.leading,spacing:15){
                HStack{
                    Text(m.navTitle).font(.system(size:23,weight:.bold)).lineLimit(1)
                    Spacer()
                    if m.busy{ProgressView().controlSize(.small);Text(m.progress).font(.caption).foregroundStyle(accent)}
                    else if !m.notice.isEmpty{Text(m.notice).font(.caption).foregroundStyle(accent)}
                    else{Label("本机索引",systemImage:"lock").foregroundStyle(dim).font(.caption)}
                    if ["hub","usage"].contains(m.nav){Action("刷新","arrow.clockwise"){m.hub.refresh()}}
                    else {Action("更新索引","arrow.clockwise"){m.run("refresh")}.disabled(m.busy)}
                    Action("新建任务","plus",true){m.compose()}
                }.padding(.horizontal,23).padding(.top,12)
                if m.nav=="wx"{InboxBar(rx:m.wx)}
                if !["hub","usage","access","advice"].contains(m.nav){FindBar().padding(.horizontal,23)}
                switch m.nav{
                case "advice":AdviceScreen(c:m.chat,h:m.hub)
                case "access":AccessView()
                case "hub","usage":HubView(h:m.hub)
                case "storage":HomePanel()
                case "board":BoardPanel()
                case "settings":PreferencesPanel()
                default:FileResults()
                }
            }.frame(maxWidth:.infinity,maxHeight:.infinity).background(Color(red:0.967,green:0.976,blue:0.981))
        }.frame(minWidth:1030,minHeight:645).foregroundColor(navy).tint(accent).preferredColorScheme(.light)
        .sheet(isPresented:$m.composer){Composer(h:m.hub).environmentObject(m)}
        .onAppear{m.update(true);m.hub.refresh()}
        .onReceive(Timer.publish(every:5,on:.main,in:.common).autoconnect()){_ in m.tick()}
        .alert("操作提示",isPresented:Binding(get:{!m.error.isEmpty},set:{if !$0{m.error=""}})){Button("知道了"){m.error=""}}message:{Text(m.error)}
    }
}
@main struct FileDeskApp:App{
    @StateObject private var m=Desk()
    var body:some Scene{
        Window("FileDesk",id:"filedesk2"){DeskView().environmentObject(m)}.defaultSize(width:1170,height:790)
        .commands{
            CommandGroup(replacing:.newItem){Button("新建任务"){m.compose()}.keyboardShortcut("n",modifiers:.command).disabled(m.composer)}
            CommandGroup(after:.textEditing){
                Button("查找文件"){if !m.listMode{m.go("all")};m.focus+=1}.keyboardShortcut("f",modifiers:.command)
                Button("刷新当前视图"){if ["hub","usage"].contains(m.nav){m.hub.refresh()}else{m.run("refresh")}}.keyboardShortcut("r",modifiers:.command).disabled(m.busy)
                Button("对话工作台"){m.go("advice")}.keyboardShortcut("2",modifiers:.command)
                Button("任务中心"){m.go("hub")}.keyboardShortcut("3",modifiers:.command)
                Button("空间概览"){m.go("storage")}.keyboardShortcut("1",modifiers:.command)
            }
        }
    }
}
