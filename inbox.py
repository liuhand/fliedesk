"""Opt-in, receive-only Weixin iLink. No reply, media download, automation or history access."""
import base64,hashlib,json,os,re,secrets,subprocess
from urllib.parse import urlencode

ORIGIN="https://ilinkai.weixin.qq.com"
VERSION="3.0.1/filedesk-2.1"

def checked_origin(value):
    # Never send bearer credentials to arbitrary redirects or custom servers.
    if not isinstance(value,str) or not re.fullmatch(r"https://ilink[a-z0-9-]*(?:\.[a-z0-9-]+)*\.weixin\.qq\.com/?",value):
        raise ValueError("不支持此微信服务地址，连接已停止")
    return value.rstrip("/")

def valid(x,n=4096):
    return isinstance(x,str) and 0<len(x)<=n and not re.search(r"[\x00-\x20\x7f]",x)

def call(base,operation,params=None,body=None,token=None):
    if operation not in ("get_bot_qrcode","get_qrcode_status","getupdates"):raise ValueError("不支持发送消息")
    url=checked_origin(base)+"/ilink/bot/"+operation
    if params:url+="?"+urlencode(params)
    config=['url = "'+url+'"','header = "iLink-App-Id: bot"','header = "iLink-App-ClientVersion: 196609"']
    if body is not None:
        uin=base64.b64encode(str(secrets.randbits(32)).encode()).decode()
        config+=['header = "Content-Type: application/json"','header = "AuthorizationType: ilink_bot_token"',
                 'header = "X-WECHAT-UIN: '+uin+'"','data-binary = '+json.dumps(json.dumps(body,ensure_ascii=True))]
    if token is not None:
        if operation!="getupdates" or not isinstance(token,str) or not re.fullmatch(r"[A-Za-z0-9+/_.=~-]{5,4096}",token):
            raise ValueError("微信授权无效，请重新绑定")
        config.append('header = "Authorization: Bearer '+token+'"')
    try:
        p=subprocess.run(['/usr/bin/curl','-q','--silent','--fail','--proto','=https','--connect-timeout','10',
              '--max-time','50','--max-filesize','4194304','--write-out','\n%{http_code}','--config','-'],
              input=('\n'.join(config)+'\n').encode(),stdout=subprocess.PIPE,stderr=subprocess.DEVNULL,timeout=53)
        if p.returncode==28 and operation=="getupdates":return {"ret":0,"msgs":[]}
        if p.returncode:raise OSError()
        raw,code=p.stdout.rsplit(b"\n",1)
        if code!=b"200" or len(raw)>4194304:raise OSError()
        o=json.loads(raw)
        if not isinstance(o,dict):raise OSError()
    except Exception:
        raise ValueError("微信服务暂时不可用，请检查网络后重试") from None
    if o.get("ret",0)!=0 or o.get("errcode",0)!=0:
        raise ValueError("微信未接受请求，请检查账号状态或重新绑定")
    return o

def bind(q):
    if q["op"]=="wx.start":
        o=call(ORIGIN,"get_bot_qrcode",{"bot_type":3},{"local_token_list":[]})
        if not valid(o.get("qrcode")) or not valid(o.get("qrcode_img_content")):
            raise ValueError("未取得绑定码，请使用手动摘录")
        return dict(qr=o["qrcode"],image=o["qrcode_img_content"],base=ORIGIN)
    if not valid(q.get("qr")):raise ValueError("请重新获取二维码")
    params={"qrcode":q["qr"]}
    if q.get("pin"):
        if not re.fullmatch(r"\d{1,12}",q["pin"]):raise ValueError("请核对手机上显示的数字")
        params["verify_code"]=q["pin"]
    base=checked_origin(q.get("base",ORIGIN))
    o=call(base,"get_qrcode_status",params)
    status=o.get("status","")
    if status=="confirmed":
        cred={k:o.get(k) for k in ("bot_token","ilink_user_id","ilink_bot_id")}
        if not all(valid(v) for v in cred.values()):raise ValueError("微信未返回完整授权，未连接")
        cred["base"]=checked_origin(o.get("baseurl") or base)
        return dict(state="confirmed",credential=json.dumps(cred))
    if status=="scaned_but_redirect":
        base=checked_origin("https://"+str(o.get("redirect_host","")))
        return dict(state="wait",base=base)
    if status=="verify_code_blocked":raise ValueError("验证已暂停，请稍后重新扫码")
    if isinstance(status,str) and "need_verifycode" in status:return dict(state="pin",base=base)
    if status not in ("wait","scaned"):raise ValueError("二维码过期或服务暂不支持，请重新绑定")
    return dict(state=status,base=base)

def digest(*fields):
    return hashlib.sha256(json.dumps(fields,separators=(',',':')).encode()).hexdigest()

def pull(d,q):
    try:
        c=json.loads(q["_credential"])
        bot,owner,token=c["ilink_bot_id"],c["ilink_user_id"],c["bot_token"]
        base=checked_origin(c["base"])
        if not all(valid(x) for x in (bot,owner,token)):raise ValueError()
    except Exception:raise ValueError("请重新绑定微信") from None
    key=digest(bot,owner)
    cursor=d.get("wx_cursor_"+key,"")
    o=call(base,"getupdates",body={"get_updates_buf":cursor,"base_info":{"channel_version":VERSION,"bot_agent":"FileDesk/2.1"}},token=token)
    msgs=o.get("msgs") or []
    if not isinstance(msgs,list) or len(msgs)>500:raise ValueError("微信批次异常，未推进进度")
    batch=[]
    for m in msgs:
        if not isinstance(m,dict) or m.get("message_type")!=1 or m.get("from_user_id")!=owner:continue
        if m.get("group_id") or m.get("delete_time_ms") or m.get("to_user_id") not in (None,"",bot):continue
        texts=[]
        for i in m.get("item_list") or []:
            if not isinstance(i,dict) or i.get("type")!=1:continue
            text=(i.get("text_item") or {}).get("text")
            if isinstance(text,str) and text.strip():texts.append(text.strip())
        note="\n".join(texts)
        if not note or len(note)>12000:continue
        ident=m.get("message_id") or m.get("client_id") or m.get("seq") or [m.get("create_time_ms"),note]
        batch.append(dict(key=digest(key,ident),note=note))
    return dict(account=key,prior=digest(cursor),cursor=o.get("get_updates_buf") or cursor,
                items=batch,skipped=len(msgs)-len(batch))

def ingest(d,q):
    b=q["batch"]
    if not isinstance(b,dict) or not re.fullmatch("[a-f0-9]{64}",b.get("account","")):raise ValueError("无效批次")
    slot="wx_cursor_"+b["account"]
    if b["prior"]!=digest(d.get(slot,"")):raise ValueError("收件进度已改变，请重新接收")
    if not isinstance(b["cursor"],str) or len(b["cursor"])>262144 or len(b["items"])>500:raise ValueError("批次超长")
    d.db.execute("create table if not exists wx_seen(k text primary key)")
    from engine import compact
    root=d.data/"微信摘录"
    if root.is_symlink():raise ValueError("收件目录异常")
    root.mkdir(mode=0o700,exist_ok=True)
    files={}
    for item in b["items"]:
        k=item["key"];note=item["note"]
        if not re.fullmatch("[a-f0-9]{64}",k) or not isinstance(note,str) or not 1<=len(note)<=12000:
            raise ValueError("消息格式有误")
        if k in files or d.db.execute("select 1 from wx_seen where k=?",(k,)).fetchone():continue
        f=root/("微信收件-"+k[:24]+".md")
        raw=note.encode()
        if os.path.lexists(f):
            if f.is_symlink() or not f.is_file() or f.stat().st_size!=len(raw) or f.read_bytes()!=raw:
                raise ValueError("已存在同名收件，未覆盖")
        else:
            import tempfile
            with tempfile.NamedTemporaryFile(dir=root,prefix=".incoming-") as tmp:
                tmp.write(raw);tmp.flush();os.fsync(tmp.fileno());os.link(tmp.name,f)
        files[k]=(f,note)
    if files:
        d.scan("微信摘录")
        d.hashes({f.stat().st_size for f,n in files.values()})
    with d.db:
        for k,(f,note) in files.items():
            r=d.db.execute("select id from files where path=?",(str(f),)).fetchone()
            if not r:raise ValueError("收件未完成，稍后重试")
            d.db.execute("insert or replace into details(id,txt) values(?,?)",(r[0],compact(note)[:4000]))
            d.db.execute("insert into wx_seen values(?)",(k,))
        d.put(slot,b["cursor"])
    return dict(added=len(files),skipped=b.get("skipped",0))
