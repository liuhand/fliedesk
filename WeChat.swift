import SwiftUI
import CoreImage
import CoreImage.CIFilterBuiltins
import Security

func duplication(_ a:Obj)->(String,Color){
    switch a.str("dupState"){
    case "duplicate":return ("重复 · "+(a.yes("pendingCheck") ? "≥":"")+String(a.num("copies")+1)+" 份",violet)
    case "pending":return ("待核验",copper)
    case "empty":return ("空文件",dim)
    case "linked":return ("硬链接",blue)
    default:return a.yes("differentNamesake") ? ("同名异文",copper):("未见重复",dim)
    }
}

let wxAccount="Weixin iLink"
final class WXReceiver:ObservableObject{
    @Published var active=false
    @Published var state="未接收"
    @Published var saved=false
    @Published var issue=""
    @Published var starting=false
    @Published var qr=""
    @Published var pin=false
    private var challenge=""
    private var origin=""
    private var generation=0
    private var until=Date()
    private var credential=""
    weak var desk:Desk?
    func inspect(){saved=Vault.stored(wxAccount)}
    func pause(){
        generation+=1;active=false;starting=false;qr="";pin=false;credential="";challenge="";state="已暂停"
    }
    func fail(_ value:String){pause();issue=value}
    func unbind(){
        pause()
        let s=Vault.forget(wxAccount)
        issue=(s==errSecSuccess || s==errSecItemNotFound) ? "已移除本机授权。已收文字保留，微信端解绑请在手机操作。":"钥匙串移除失败"
        inspect()
    }
    func start(){
        pause();issue="";starting=true;state="正在申请二维码"
        let g=generation
        send(["op":"wx.start"]){r in
            guard self.generation==g else{return}
            if !r.str("error").isEmpty{self.fail(r.str("error"));return}
            self.qr=r.str("image");self.challenge=r.str("qr");self.origin=r.str("base")
            self.state="请用本人微信扫码";self.until=Date().addingTimeInterval(240);self.poll("")
        }
    }
    func poll(_ code:String){
        pin=false
        guard until>Date() else{fail("请重新获取二维码");return}
        let g=generation
        send(["op":"wx.status","qr":challenge,"base":origin,"pin":code]){r in
            guard self.generation==g else{return}
            if !r.str("error").isEmpty{self.fail(r.str("error"));return}
            self.origin=r.str("base")
            switch r.str("state"){
            case "confirmed":
                guard Vault.save(wxAccount,r.str("credential"))==errSecSuccess else{self.fail("无法保存至钥匙串");return}
                self.saved=true;self.resume()
            case "pin":self.pin=true;self.state="按手机提示填写验证码"
            default:
                if r.str("state")=="scaned"{self.state="请在手机确认"}
                DispatchQueue.main.asyncAfter(deadline:.now()+2){if self.generation==g{self.poll("")}}
            }
        }
    }
    func resume(){
        pause();issue=""
        guard let c=Vault.apiKey(wxAccount) else{fail("钥匙串读取未通过，请重试或重新绑定");return}
        credential=c;active=true;state="正在收件";readNext(generation)
    }
    func readNext(_ g:Int){
        guard generation==g && active else{return}
        send(["op":"wx.pull","_credential":credential]){r in
            guard self.generation==g else{return}
            if !r.str("error").isEmpty{self.fail(r.str("error"));return}
            self.save(r,g)
        }
    }
    func save(_ batch:Obj,_ g:Int){
        guard generation==g && active else{return}
        if desk?.busy==true{DispatchQueue.main.asyncAfter(deadline:.now()+2){self.save(batch,g)};return}
        send(["op":"wx.ingest","batch":batch]){out in
            guard self.generation==g else{return}
            if !out.str("error").isEmpty{self.fail(out.str("error"));return}
            let n=out.num("added"),k=out.num("skipped")
            self.state="接收中 · "+String(dateStr(Int(Date().timeIntervalSince1970)).suffix(5))+(k>0 ? " · 已跳过 \(k) 条":"")
            if n>0{self.desk?.update();self.desk?.flash("微信收件 +\(n)")}
            DispatchQueue.main.asyncAfter(deadline:.now()+2){self.readNext(g)}
        }
    }
}
struct WXConnection:View{
    @ObservedObject var rx:WXReceiver
    @Environment(\.dismiss) var dismiss
    @State var code=""
    @State var removing=false
    var image:NSImage?{
        guard !rx.qr.isEmpty else{return nil}
        let f=CIFilter.qrCodeGenerator()
        f.message=Data(rx.qr.utf8)
        guard let a=f.outputImage?.transformed(by:CGAffineTransform(scaleX:7,y:7)),
              let b=CIContext().createCGImage(a,from:a.extent) else{return nil}
        return NSImage(cgImage:b,size:NSSize(width:212,height:212))
    }
    var body:some View{
        VStack(alignment:.leading,spacing:15){
            HStack{Label("微信文字收件",systemImage:"bubble.left.and.bubble.right").font(.title2.bold());Spacer();Pill(rx.state,rx.active ? accent:dim)}
            Text("将文字发给你绑定的微信机器人，FileDesk 只收本人投递的文字。普通私聊和群聊不会同步。").fixedSize(horizontal:false,vertical:true)
            Text("需要微信支持 ClawBot。若已有其他工具收取该机器人的消息，请勿同时绑定。只在本次打开应用期间接收，重开需点继续。").font(.callout).foregroundStyle(dim).fixedSize(horizontal:false,vertical:true)
            if let bitmap=image{
                HStack{Spacer();Image(nsImage:bitmap).interpolation(.none).padding(14).background(.white);Spacer()}
            } else if rx.starting {ProgressView().controlSize(.small)}
            if rx.pin{
                HStack{SecureField("手机显示的数字",text:$code);Button("确认"){rx.poll(code);code=""}.disabled(code.isEmpty)}
            }
            if !rx.issue.isEmpty{Text(rx.issue).foregroundStyle(copper)}
            Text("授权保存在本机钥匙串。文字保存到本机，可检索和转任务。不会代发回复或自动派发给模型。").font(.caption).foregroundStyle(dim).fixedSize(horizontal:false,vertical:true)
            HStack{
                if rx.active{Action("暂停","pause.circle"){rx.pause()}}
                else if rx.starting{Button("取消绑定"){rx.pause()}}
                else if rx.saved{Action("继续接收","play.circle",true){rx.resume()};Button("移除授权"){removing=true}}
                else{Action("获取绑定码","qrcode",true){rx.start()}}
                Spacer();Button("关闭"){dismiss()}.keyboardShortcut(.cancelAction)
            }
        }.padding(24).frame(width:490).onAppear{rx.inspect()}.onDisappear{if rx.starting{rx.pause()}}
        .alert("移除本机微信授权？",isPresented:$removing){Button("取消",role:.cancel){};Button("移除",role:.destructive){rx.unbind()}}
    }
}
