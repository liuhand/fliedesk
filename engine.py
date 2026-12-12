#!/usr/bin/env python3
"""Local file catalogue and task dispatch bridge."""
import collections, contextlib, datetime as dt, fcntl, hashlib, json, os, re, shutil, sqlite3
import stat, subprocess, sys, tempfile, time, unicodedata, zipfile
from pathlib import Path
from xml.etree import ElementTree as ET

MiB=1024**2
FOLDERS={"Documents":"文稿","Desktop":"桌面","Downloads":"下载","workspace":"工作区",
         "Movies":"影片","Pictures":"图片","Music":"音乐"}
EXCLUDE={"node_modules","__pycache__","Pods","DerivedData","venv","dist","target","vendor",
         "build","Library","Caches","ModuleCache","Carthage","LocalData","__MACOSX","bower_components"}
PACKAGES=(".photoslibrary",".app",".bundle",".framework",".musiclibrary",".vmwarevm",
          ".photolibrary",".xcodeproj",".xcworkspace",".sparsebundle",".pvm",".git")
TYPES={
"演示":"pptx ppt pptm ppsx key dps odp","文档":"docx doc docm rtf odt wps pages md markdown txt",
"表格":"xlsx xls xlsm et csv tsv numbers ods","PDF":"pdf",
"图像":"png jpg jpeg gif webp svg tif tiff heic psd ai drawio fig sketch vsdx vsd xmind",
"影音":"mp4 mp3 m4a mov wav webm mkv m4v avi caf flac aac",
"压缩包":"zip tar tgz gz 7z rar bz2 xz war",
"安装包":"dmg pkg iso ipa apk exe msi",
"源码":"py swift go rs ts js java c cpp h hpp css html sql sh kt rb vue toml yaml yml ipynb"}
MAPPING={ext:k for k,v in TYPES.items() for ext in v.split()}
TOPICS=[
("01 技术资料","技术|系统设计|计算机|编程|指南|developer"),
("02 业务资料","业务|调研|市场分析|客户研究|产品方案"),
("03 交流与合作","交流|合作|研讨|访谈"),
("04 云平台与运维交付","多云|云平台|云管|运维|kubernetes|k8s|openstack|cm[pP]平台"),
("05 产品需求与设计","产品|需求|原型|架构设计|prd"),
("06 项目与协作","项目管理|会议纪要|排期|进度表|验收报告"),
("07 汇报总结与工作计划","汇报|周报|月报|总结|述职|工作计划|复盘"),
("08 AI 技术研究资料","大模型|算法|推理|transformer|token|智能体|模型训练|深度学习|llm|人工智能"),
("09 个人与学习","个人文档|学习|书籍|读书|book|简历|个人与学习"),
("10 规范培训与资料","规范|培训|标准|指南|手册"),
("11 安装包与源码","源码|安装包"),("12 图片与素材","素材|截图|图片"),("13 脚本与图示","脚本|图示|流程图|架构图")]
PATS=[(a,re.compile(b,re.I)) for a,b in TOPICS]
OTHER="未分类"
EXTRACT={"pptx","docx","xlsx","pdf","md","txt"}
def norm(t):
    return unicodedata.normalize("NFKC",str(t)).casefold()
def compact(t):
    return re.sub(r"[\s_.\-—·]+","",norm(t))
def topic(path,kind):
    for part in path.parts:
        m=re.match(r"^(0[1-9]|1[0-3])[_ ]",part)
        if m and len(part)>4 and any(c in part for c in "技业交流云需管汇研学培安图脚"):
            return TOPICS[int(m[1])-1][0]
    for t in (path.stem,"/".join(path.parts[-4:-1])):
        for name,pat in PATS:
            if pat.search(t): return name
    return {"安装包":TOPICS[10][0],"源码":TOPICS[10][0],"图像":TOPICS[11][0]}.get(kind,OTHER)
def cloud(s):
    return bool(getattr(s,"st_flags",0)&0x40000000) or (s.st_size>0 and s.st_blocks==0)
def private(p):
    return p.name.startswith((".","~$")) or p.name.lower().endswith((".keychain",".keychain-db",".pem",".p12",".pfx",".cer",".mobileprovision",".kdbx",".env",".icloud"))
def sig(s):
    return f"{s.st_dev}:{s.st_ino}:{s.st_size}:{s.st_mtime_ns}:{s.st_ctime_ns}"
def sniff(f):
    s=os.fstat(f.fileno())
    return sig(s) if stat.S_ISREG(s.st_mode) and not cloud(s) else None
@contextlib.contextmanager
def guarded(row):
    p=Path(row["path"])
    if p.resolve()!=p: raise ValueError("路径已变化")
    fd=os.open(p,os.O_RDONLY|os.O_NOFOLLOW|os.O_NONBLOCK)
    with os.fdopen(fd,"rb") as f:
        if sniff(f)!=row["sig"]:raise ValueError("文件已变化或不在本机")
        yield f
        if sniff(f)!=row["sig"] or sig(p.lstat())!=row["sig"]:raise ValueError("读取期间文件已变化")
def sha(row):
    h=hashlib.sha256()
    with guarded(row) as f:
        for b in iter(lambda:f.read(1024*1024),b""):h.update(b)
    return h.hexdigest()
def extract(row):
    ext=row["ext"]
    with guarded(row) as f:
        if ext in ("md","txt"):return f.read(24576).decode("utf8","ignore")
        if ext=="pdf":
            helper=Path(__file__).with_name("pdftext")
            if not helper.is_file():return ""
            p=subprocess.run([str(helper),row["path"]],stdout=subprocess.PIPE,stderr=subprocess.DEVNULL,timeout=8)
            return p.stdout[:20000].decode("utf8","ignore") if p.returncode==0 else ""
        rule={"docx":r"word/document.xml","pptx":r"ppt/slides/slide[0-9]+.xml",
              "xlsx":r"xl/(sharedStrings|worksheets/sheet[0-9]+).xml"}[ext]
        out=[]; chars=0; total=0
        with zipfile.ZipFile(f) as z:
            files=[it for it in z.infolist() if re.fullmatch(rule,it.filename)]
            files.sort(key=lambda it:int("".join(re.findall(r"\d",it.filename)) or 0))
            for it in files[:80]:
                total+=it.file_size
                if it.file_size>6*MiB or total>12*MiB or chars>=4400:break
                raw=z.read(it)
                if b"<!DOCTYPE" in raw or b"<!ENTITY" in raw:continue
                for t in ET.fromstring(raw).iter():
                    if t.tag.rsplit("}",1)[-1] in ("t","v") and t.text:
                        out.append(t.text);chars+=len(t.text)
                        if chars>=4400:break
        return " ".join(out)
class Desk:
    def __init__(self,data,home=None,workspace=None):
        self.home=(Path(home) if home else Path.home()).resolve()
        self.workspace=Path(workspace) if workspace else self.home/"workspace"/"codex-trae"
        self.data=Path(data).resolve()
        self.data.mkdir(mode=0o700,parents=True,exist_ok=True)
        self.dbpath=self.data/"catalog.sqlite3"
        if self.dbpath.is_symlink():raise ValueError("索引文件不能是链接")
        self.db=sqlite3.connect(self.dbpath,timeout=8)
        self.db.row_factory=sqlite3.Row
        self.db.execute("PRAGMA temp_store=MEMORY")
        self.db.execute("PRAGMA cache_size=-8192")
        self.db.execute("PRAGMA journal_mode=WAL")
        self.db.executescript("""
        CREATE TABLE IF NOT EXISTS files(id INTEGER PRIMARY KEY,path TEXT NOT NULL UNIQUE,name TEXT,root TEXT,
         kind TEXT,ext TEXT,topic TEXT,n INTEGER,alloc INTEGER,mt INTEGER,inode TEXT,sig TEXT,hold INTEGER,search TEXT,
         digest TEXT,star INTEGER DEFAULT 0,flag TEXT DEFAULT '',links INTEGER,custom TEXT DEFAULT '');
        CREATE INDEX IF NOT EXISTS mtime ON files(mt);
        CREATE INDEX IF NOT EXISTS sizes ON files(n);
        CREATE INDEX IF NOT EXISTS shaindex ON files(digest) WHERE digest IS NOT NULL;
        CREATE INDEX IF NOT EXISTS filenames ON files(name COLLATE NOCASE);
        CREATE TABLE IF NOT EXISTS details(id INTEGER PRIMARY KEY,txt TEXT NOT NULL);
        CREATE TABLE IF NOT EXISTS settings(k TEXT PRIMARY KEY,v TEXT);
        """)
    def get(self,k,default=None):
        r=self.db.execute("SELECT v FROM settings WHERE k=?",(k,)).fetchone()
        return json.loads(r[0]) if r else default
    def put(self,k,v):
        self.db.execute("INSERT OR REPLACE INTO settings VALUES(?,?)",(k,json.dumps(v,ensure_ascii=False)))
    def progress(self,phase,n,total=0):
        p=self.data/"progress.json"
        with tempfile.NamedTemporaryFile(mode="w",dir=self.data,delete=False) as f:
            json.dump(dict(phase=phase,n=n,total=total),f)
        os.replace(f.name,p)
    @contextlib.contextmanager
    def lock(self):
        with (self.data/"scan.lock").open("a") as f:
            try:fcntl.flock(f,fcntl.LOCK_EX|fcntl.LOCK_NB)
            except BlockingIOError:raise ValueError("已有索引任务运行中")
            try:yield
            finally:self.progress("",0)
    def wxroots(self):
        roots={}
        data=self.home/"Library/Containers/com.tencent.xinWeChat/Data"
        base=data/"Documents/xwechat_files"
        for folder in base.glob("*/msg/file"):
            if folder.is_dir() and folder.resolve()==folder and not folder.parent.parent.name.startswith("."):
                roots[str(folder)]="微信文件"
        return roots
    def local_summary(self,q):
        row=self.db.execute("select * from files where id=? and path=?",(q["id"],q["path"])).fetchone()
        if not row:raise ValueError("请先刷新索引")
        summary=f'{row["name"]} · {row["kind"]} · {row["custom"] or row["topic"]} · '+dt.datetime.fromtimestamp(row["mt"]).strftime("%Y-%m-%d")
        if row["ext"] not in EXTRACT or row["n"]>160*MiB:return dict(label="文件信息",note=summary)
        try:
            raw=extract(row)[:4400]
            parts=re.split(r'(?<=[。！？!?])|[\r\n]+|(?<=\.)\s+',raw)
            sentences=list(dict.fromkeys(re.sub(r"\s+"," ",p.strip())[:240] for p in parts if len(p.strip())>=8))
            if not sentences:raise ValueError()
            order=sorted(range(len(sentences)),key=lambda i:(-sum(w in sentences[i] for w in ("结论","目标","风险","计划","完成","截止","交付","验收","建议","决定")),i))
            out="\n".join("• "+sentences[i] for i in sorted(order[:3]))
            return dict(label="本地摘录 · 仅文档前段",note=out[:640])
        except Exception:
            return dict(label="未取得可读正文",note=summary)
    def receive(self,q):
        import secrets
        folder=self.data/"微信摘录"
        note=q.get("note","").strip()
        if not 1<=len(note)<=12000:raise ValueError("请粘贴 1 到 12,000 字符")
        if folder.is_symlink():raise ValueError("目录异常")
        folder.mkdir(exist_ok=True,mode=0o700)
        fn=folder/("微信摘录-"+time.strftime("%Y%m%d-%H%M%S-")+secrets.token_hex(3)+".md")
        with fn.open("x",encoding="utf8") as out:out.write(note)
        self.scan("微信摘录")
        self.hashes({fn.stat().st_size})
        row=self.db.execute("select id from files where path=?",(str(fn),)).fetchone()
        if row:
            self.db.execute("insert or replace into details(id,txt) values(?,?)",(row[0],compact(note)[:4000]));self.db.commit()
        return dict(file=str(fn))
    def dirs(self):
        items={str(self.home/n):k for n,k in FOLDERS.items()}
        for p in self.get("extra",[]):items[p]=Path(p).name
        if self.get("wechat",False):items.update(self.wxroots())
        box=self.data/"微信摘录"
        if box.is_dir() and not box.is_symlink():items[str(box)]="微信摘录"
        return items
    def add(self,p):
        p=Path(p).expanduser().resolve()
        if not p.is_dir() or p==self.home or self.home not in p.parents or set(p.relative_to(self.home).parts)&EXCLUDE or any(k.startswith(".") for k in p.relative_to(self.home).parts):
            raise ValueError("请选择个人目录内的普通文件夹，不包含资源库或隐藏目录。")
        for s in self.dirs():
            if p==Path(s) or p in Path(s).parents or Path(s) in p.parents:raise ValueError("该目录已经在扫描范围内或与现有目录重叠。")
        self.put("extra",self.get("extra",[])+[str(p)]);self.db.commit()
    def scan(self,only=None):
        errors=[];skip=0;seen=0;changed=0;incomplete=[]
        self.progress("读取文件属性",0)
        for root,label in self.dirs().items():
            if only and label!=only:continue
            base=Path(root)
            if not base.is_dir() or base.is_symlink():
                if os.path.lexists(base) or self.db.execute("select 1 from files where root=? limit 1",(root,)).fetchone():incomplete.append(label)
                continue
            existing={r[0]:(r[1],r[2]) for r in self.db.execute("select path,sig,id from files where root=?",(root,))}
            count=len(errors)
            stack=[base]
            while stack:
                d=stack.pop()
                try:
                    with os.scandir(d) as ls:
                        for ent in ls:
                            try:
                                if ent.name.startswith((".","~$")) or ent.is_symlink():continue
                                path=Path(ent.path)
                                if ent.is_dir(follow_symlinks=False):
                                    if ent.name not in EXCLUDE and not ent.name.lower().endswith(PACKAGES) and path not in (self.data,self.workspace) and not path.joinpath(".filedesk-ignore").exists():stack.append(path)
                                    continue
                                if private(path):continue
                                if label=="微信文件" and path.suffix.lower() not in (".doc",".docx",".ppt",".pptx",".xls",".xlsx",".pdf",".xlsx",".csv",".txt",".md",".zip",".7z",".rar",".png",".jpg",".jpeg",".mp3",".mp4",".mov",".rtf",".keynote",".pages",".numbers",".wps",".et",".dps"):continue
                                ext=path.suffix[1:].lower();kind=MAPPING.get(ext,"其他")
                                s=ent.stat(follow_symlinks=False)
                                if not stat.S_ISREG(s.st_mode):continue
                                hold=int("_待确认删除" in path.parts)
                                if not hold and (kind=="其他" or (kind=="源码" and base.name!="workspace")) and s.st_size<20*MiB:continue
                                if cloud(s):skip+=1;continue
                                str(ent.path).encode("utf-8")
                                seen+=1
                                old=existing.pop(ent.path,None)
                                if seen%1500==0:self.progress("读取文件属性",seen)
                                if old and old[0]==sig(s):continue
                                changed+=1
                                if old:self.db.execute("delete from details where id=?",(old[1],))
                                self.db.execute("""INSERT INTO files(path,name,root,kind,ext,topic,n,alloc,mt,inode,sig,hold,search,links)
                                VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?) ON CONFLICT(path) DO UPDATE SET
                                kind=excluded.kind,ext=excluded.ext,topic=excluded.topic,n=excluded.n,alloc=excluded.alloc,mt=excluded.mt,
                                inode=excluded.inode,sig=excluded.sig,hold=excluded.hold,search=excluded.search,links=excluded.links,digest=NULL""",
                                (ent.path,ent.name,root,kind,ext,topic(path.relative_to(base),kind),s.st_size,s.st_blocks*512,int(s.st_mtime),
                                f"{s.st_dev}:{s.st_ino}",sig(s),hold,compact(path.relative_to(self.home) if self.home in path.parents else path.relative_to(base)),s.st_nlink))
                                if changed%800==0:self.db.commit()
                            except (OSError,UnicodeError):errors.append(label)
                except OSError:errors.append(label)
            if len(errors)==count:
                ids=[(v[1],) for v in existing.values()]
                self.db.executemany("delete from details where id=?",ids)
                self.db.executemany("delete from files where id=?",ids)
            else:incomplete.append(label)
            self.db.commit()
        result=dict(seen=seen,changed=changed,skipped=skip,errors=len(errors),incomplete=incomplete,at=int(time.time()))
        self.put("scan" if not only else "partial_"+only,result);self.db.commit()
        return result
    def hashes(self,sizes=None):
        # Hash only same-size candidates. Small WeChat attachments matter too.
        if sizes is not None and not sizes:return dict(checked=0,errors=0)
        wanted="" if sizes is None else " and n in ("+",".join("?" for _ in sizes)+")"
        chosen=self.db.execute("""select path,sig,id,n from files where n>0 and digest IS NULL """+wanted+""" and n in
            (select n from files where n>0 group by n having count(distinct inode)>1)
            order by hold desc,n asc""",tuple(sizes or ())).fetchall()
        errors=0
        for i,row in enumerate(chosen):
            if i%20==0:self.progress("核对 SHA-256",i,len(chosen))
            try:
                h=sha(row)
                self.db.execute("update files set digest=? where id=? and sig=?",(h,row["id"],row["sig"]))
            except (ValueError,OSError):errors+=1
            if i%60==0:self.db.commit()
        if sizes is None:self.put("hashed",dict(at=int(time.time()),errors=errors))
        self.db.commit()
        return dict(checked=len(chosen),errors=errors)
    def contents(self):
        used=self.db.execute("select coalesce(sum(length(cast(txt as blob))),0) from details").fetchone()[0]
        rows=self.db.execute("""select f.* from files f left join details d using(id) where d.id is null
                 and f.ext in ('pptx','docx','xlsx','md','txt','pdf') and f.n between 1 and ?
                 and f.hold=0 order by case when ext in ('pptx','docx','xlsx') then 1 when ext='pdf' then 2 else 3 end, mt desc""",(160*MiB,)).fetchall()
        added=0;skipped=0
        for i,r in enumerate(rows):
            if used>=24*MiB:break
            if i%20==0:self.progress("索引正文片段",i,len(rows))
            try:txt=compact(extract(r))[:4000].replace("\x00","")
            except Exception:skipped+=1;continue
            if not txt:skipped+=1;continue
            self.db.execute("insert or replace into details values(?,?)",(r["id"],txt));used+=len(txt.encode());added+=1
            if added%50==0:self.db.commit()
        self.db.commit()
        return dict(added=added,skipped=skipped,bytes=used)
    def measure(self):
        paths=["Documents","Downloads","Desktop","workspace","Pictures","Movies","Music","Library/Caches",
               "Library/Containers/com.tencent.xinWeChat","Library/Containers/com.docker.docker",
               "Library/Containers/com.kingsoft.wpsoffice.mac","Library/Application Support/Google","Library/Developer"]
        report=[]
        for i,s in enumerate(paths):
            self.progress("统计目录占用",i,len(paths))
            p=self.home/s
            if not p.is_dir() or p.is_symlink():continue
            try:
                r=subprocess.run(["/usr/bin/du","-sk",str(p)],capture_output=True,timeout=130)
                n=int(r.stdout.split(b"\t")[0])*1024
                report.append(dict(path=str(p),name=FOLDERS.get(s,{"Library/Caches":"用户缓存","Library/Developer":"开发工具数据"}.get(s,{"com.tencent.xinWeChat":"微信容器","com.docker.docker":"Docker 容器","com.kingsoft.wpsoffice.mac":"WPS 容器","Google":"Google 应用数据"}.get(p.name,p.name))),n=n,partial=bool(r.returncode)))
            except Exception:continue
        self.put("usage",sorted(report,key=lambda x:-x["n"]));self.put("usage_at",int(time.time()));self.db.commit()
        return {"directories":len(report)}

    def stats(self):
        one=lambda q: self.db.execute(q).fetchone()[0] or 0
        counts=dict(self.db.execute("select kind,count(*) from files group by kind"))
        groups=dict(self.db.execute("select coalesce(nullif(custom,''),topic),count(*) from files group by 1"))
        types=[dict(name=k,count=v,n=n) for k,v,n in self.db.execute("select kind,count(*),sum(alloc) from files group by kind order by 3 desc")]
        holdcheck="""f.hold=1 and f.links=1 and exists(select 1 from files a where a.digest=f.digest and a.hold=0 and a.inode<>f.inode)"""
        du=self.db.execute("""select count(*),coalesce(sum(c-1),0),coalesce(sum((c-1)*n),0) from
             (select digest,n,count(distinct inode) c from files where digest is not null group by digest,n having c>1)""").fetchone()
        vol=shutil.disk_usage(self.home)
        dbbytes=sum(x.stat().st_size for x in self.data.glob("catalog.sqlite3*") if x.is_file())
        wxdups=one("""select count(*) from files where root glob '*/Documents/xwechat_files/*/msg/file'
            and digest in (select digest from files where digest is not null group by digest having count(distinct inode)>1)""")
        return dict(wxDup=wxdups,total=sum(counts.values()),volume=vol.total,free=vol.free,db=dbbytes,details=one("select count(*) from details"),
            large=one("select count(*) from files where n>=104857600"),stars=one("select count(*) from files where star=1"),
            pending=one("select count(*) from files where hold=1"),matched=one("select count(*) from files f where "+holdcheck),
            matchedBytes=one("select sum(n) from files f where "+holdcheck),dupGroups=du[0],dups=du[1],dupBytes=du[2],
            indexedBytes=sum(t['n'] for t in types),types=types,roots=[dict(path=p,name=k) for p,k in self.dirs().items()],
            wxEnabled=self.get("wechat",False),wxRoots=len(self.wxroots()) if self.get("wechat",False) else 0,
            wxCount=one("select count(*) from files where root glob '*/Documents/xwechat_files/*/msg/file'"),notes=one("select count(*) from files where root like '%/微信摘录'"),
            topics=[dict(name=k,count=groups.get(k,0)) for k in [a for a,_ in TOPICS]+[OTHER]],scan=self.get("scan",{}),
            hashed=self.get("hashed",{}),usage=self.get("usage",[]),usage_at=self.get("usage_at",0))
    def search(self,q):
        terms=[];args=[];body=False;conds=[]
        mode=q.get("mode","all")
        verified="(f.hold=1 and f.links=1 and exists(select 1 from files y where y.digest=f.digest and y.inode<>f.inode and y.hold=0))"
        modes={"star":"f.star=1","large":"f.n>=104857600","hold":"f.hold=1","checked":verified,"inspect":"f.hold=1 and not "+verified,
        "duplicate":"f.digest in (select digest from files where digest is not null group by digest having count(distinct inode)>1)",
        "plan":"f.flag='待归档'","recent":"f.mt>=strftime('%s','now','-30 days')+0"}
        if mode in modes:conds.append(modes[mode])
        if q.get("onlyDup") and mode!="duplicate":conds.append(modes["duplicate"])
        if mode=="wx":conds.append("(f.root glob '*/Documents/xwechat_files/*/msg/file' or f.root like '%/微信摘录')")
        if mode=="notes":conds.append("f.root like '%/微信摘录'")
        for k,col in [("topic","coalesce(nullif(f.custom,''),f.topic)"),("kind","f.kind"),("root","f.root"),("digest","f.digest")]:
            if q.get(k):
                conds.append(col+"=?");args.append(q[k])
        days=int(q.get("days",0));minSize=int(q.get("minMB",0))
        shortcuts={"ppt":"演示","幻灯片":"演示","演示":"演示","pdf":"PDF","表格":"表格","excel":"表格","文档":"文档","图片":"图像","图像":"图像","压缩包":"压缩包","安装包":"安装包","源码":"源码","视频":"影音"}
        for token in norm(q.get("text","")).split()[:12]:
            date=re.fullmatch(r"(?:近|最近)?(\d{1,4})天",token)
            sz=re.fullmatch(r"(?:>|大于)?(\d{1,7})(m|g)(?:i?b)?",token)
            if date:days=int(date[1])
            elif sz:minSize=int(sz[1])*(1024 if sz[2]=="g" else 1)
            elif token in shortcuts:conds.append("f.kind=?");args.append(shortcuts[token])
            elif token in ("今天","本周","本月","最近"):
                now=dt.datetime.now()
                if token=="最近":days=30
                else:
                    start=now.replace(hour=0,minute=0,second=0,microsecond=0)
                    if token=="本周":start-=dt.timedelta(days=now.weekday())
                    if token=="本月":start=start.replace(day=1)
                    conds.append("f.mt>=?");args.append(int(start.timestamp()))
            elif token in ("桌面","文稿","下载","工作区"):
                conds.append("f.root=?");args.append(str(self.home/next(k for k,v in FOLDERS.items() if v==token)))
            elif token.lstrip(".") in MAPPING:
                conds.append("f.ext=?");args.append(token.lstrip("."))
            elif token.startswith(("ext:","类型:")):conds.append("f.ext=?");args.append(token.split(":",1)[1].lstrip("."))
            elif compact(token):terms.append(compact(token))
        if days>0:conds.append("f.mt>=?");args.append(int(time.time())-86400*days)
        if minSize>0:conds.append("f.n>=?");args.append(MiB*minSize)
        body=bool(q.get("body",True) and terms)
        for term in terms:
            if body:
                conds.append("(instr(f.search,?)>0 or instr(d.txt,?)>0)");args.extend([term,term])
            else:conds.append("instr(f.search,?)>0");args.append(term)
        source=" from files f "+("left join details d on f.id=d.id " if body else "")+("where "+" and ".join(conds) if conds else "")
        count,logical=self.db.execute("select count(*),coalesce(sum(f.n),0)"+source,args).fetchone()
        order={"name":"f.name COLLATE NOCASE,f.mt desc","size":"f.n desc,f.mt desc","date":"f.mt desc"}.get(q.get("sort"),"f.mt desc")
        if mode=="duplicate":order="f.n desc,f.digest,f.hold,f.path"
        if mode=="hold":order=verified+" asc, f.n desc"
        limit=min(250,max(1,int(q.get("limit",80))))
        offset=max(int(q.get("offset",0)),0)
        sql="""select f.id,f.name,f.path,f.n,f.mt,f.kind,f.ext,f.star,f.hold,f.flag,f.links,
               coalesce(nullif(f.custom,''),f.topic) as topic,f.digest,f.inode,f.search,"""+verified+" as verified "+source
        rows=[]
        for r in self.db.execute(sql+" order by "+order+",f.id limit ? offset ?",args+[limit,offset]):
            a=dict(r);matches=a.pop("search")
            a["bodyhit"]=bool(body and any(t not in matches for t in terms))
            a["where"]=str(Path(a["path"]).parent).replace(str(self.home),"~",1)
            rows.append(a)
        self.annotate(rows)
        return dict(rows=rows,total=count,n=logical,offset=offset)
    def annotate(self,rows):
        # Limit extra lookups to the current page, compare against the entire catalogue.
        if not rows:return
        def lookup(col,select,params,where=""):
            if not params:return {}
            marks=",".join("?" for _ in params)
            q=f"select {col},{select} from files where {col} in ({marks}) {where} group by {col}"
            return {v[0]:tuple(v)[1:] for v in self.db.execute(q,tuple(params))}
        sizes=lookup("n","count(distinct inode),sum(digest is null)",{a["n"] for a in rows})
        counts=lookup("digest","count(distinct inode)",{a["digest"] for a in rows if a["digest"]},"and digest is not null")
        for a in rows:
            n=a["n"]
            count,unchecked=sizes[n]
            pending=bool(n and count>1 and unchecked)
            copies=counts.get(a["digest"],(1,))[0]-1
            a["copies"]=copies
            a["pendingCheck"]=pending
            a["dupState"]=("empty" if not n else "duplicate" if copies else "pending" if pending
                           else "linked" if a["links"]>1 else "single")
            a["differentNamesake"]=bool(self.db.execute("""select 1 from files where name=? collate nocase and inode!=?
                    and (n!=? or digest!=?) limit 1""",(a["name"],a["inode"],n,a["digest"])).fetchone())
    def mark(self,q):
        field=q["field"];val=q["value"]
        allowed={"star":(0,1),"flag":("","待归档","保留"),"custom":["",OTHER]+[k for k,_ in TOPICS]}
        if field not in allowed or val not in allowed[field]:raise ValueError("标签无效")
        self.db.execute("update files set "+field+"=? where id=? and path=?",(val,int(q["id"]),q["path"]))
        self.db.commit()
        return {"ok":True}
    def copies(self,q):
        row=self.db.execute("select * from files where id=? and path=?",(int(q["id"]),q["path"])).fetchone()
        if not row:raise ValueError("请刷新文件列表")
        others=[]
        if row["digest"]:
            seen=set()
            for a in self.db.execute("select * from files where digest=? and inode!=? order by hold asc, mt desc, path",(row["digest"],row["inode"])):
                if a["inode"] in seen:continue
                seen.add(a["inode"])
                try:fresh=sig(os.lstat(a["path"]))==a["sig"]
                except OSError:fresh=False
                others.append(dict(name=a["name"],path=a["path"],hold=a["hold"],fresh=fresh,
                                   source="微信附件" if "/xwechat_files/" in a["root"] else
                                   "微信文字" if a["root"].endswith("/微信摘录") else
                                   FOLDERS.get(Path(a["root"]).name,Path(a["root"]).name),mt=a["mt"]))
        try:fresh=sig(os.lstat(row["path"]))==row["sig"]
        except OSError:fresh=False
        text=self.db.execute("select txt from details where id=?",(row["id"],)).fetchone()
        excerpt=""
        if text:
            value=text[0];pos=max([value.find(compact(x)) for x in q.get("text","").split()]+[0])
            excerpt=value[max(0,pos-24):pos+110]
        namesakes=[dict(path=v[0],n=v[1],mt=v[2]) for v in self.db.execute("""select path,n,mt from files
            where name=? collate nocase and inode!=? and (n!=? or digest!=?) order by mt desc limit 4""",
            (row["name"],row["inode"],row["n"],row["digest"]))]
        return dict(others=others,fresh=fresh,excerpt=excerpt,namesakes=namesakes)
    def board(self):
        directories=[self.workspace,self.home/"workspace"/"codex-trae"]
        records=[];bad=0
        for root in dict.fromkeys(p.resolve() for p in directories):
            jobs=root/"tasks"
            if not jobs.is_dir() or jobs.is_symlink():continue
            for p in jobs.glob("*/state.json"):
                try:
                    if p.is_symlink() or p.parent.is_symlink() or p.stat().st_size>32*MiB:raise ValueError()
                    t=json.loads(p.read_text(encoding="utf-8"))
                    if t["stage"] not in ("READY","WORKING","REVIEW","DONE","CANCELLED") or t["id"]!=p.parent.name or not isinstance(t["log"],list):raise ValueError()
                    rec={k:t.get(k,"") for k in ("id","stage","mode","owner","reviewer","goal","accept","revision","project","proof")}
                    rec["root"]=str(root);rec["file"]=str(p.parent/"TASK.md");rec["updated"]=p.stat().st_mtime
                    rec["log"]=[{k:x[k] for k in ("at","action","role","note","code","file","hash") if k in x} for x in t["log"][-150:]]
                    records.append(rec)
                except Exception:bad+=1
        return dict(tasks=sorted(records,key=lambda r:-r["updated"]),invalid=bad)
    def execute(self,q):
        op=q.get("op")
        if isinstance(op,str) and op.startswith("advise."):
            from advisor import handle
            return handle(self,q)
        if op=="stats":return self.stats()
        if op in ("ssh.keys","ssh.ref"):
            from services import github_keys
            info=github_keys()
            if op=="ssh.ref":
                choice=q.get("fp","")
                if choice and not any(choice==k["fp"] for k in info["keys"]):raise ValueError("公钥已变化")
                self.put("selected_public",choice);self.db.commit()
            info["selected"]=self.get("selected_public","")
            return info
        if op=="summary":return self.local_summary(q)
        if op=="offers":
            from services import offers
            return offers(self,q)
        if op in ("wx.start","wx.status","wx.pull","wx.ingest"):
            import inbox
            if op=="wx.pull":return inbox.pull(self,q)
            if op=="wx.ingest":
                with self.lock():return inbox.ingest(self,q)
            return inbox.bind(q)
        if op=="receive":
            with self.lock():return self.receive(q)
        if op=="wechat":
            with self.lock():
                if not self.wxroots():raise ValueError("未发现本机微信文件接收目录，或系统未授权读取。可在微信中将附件另存至下载目录。")
                self.put("wechat",True);self.db.commit()
                result=self.scan("微信文件")
                result.update(self.hashes())
                return result
        if op=="unwechat":
            with self.lock():
                where="root glob '*/Documents/xwechat_files/*/msg/file'"
                self.db.execute("delete from details where id in (select id from files where "+where+")")
                self.db.execute("delete from files where "+where)
                self.put("wechat",False);self.db.commit()
                return {"ok":True}
        if op=="board":return self.board()
        if op=="search":return self.search(q)
        if op=="mark":return self.mark(q)
        if op=="copies":return self.copies(q)
        if op=="add":self.add(q["path"]);return {"ok":True}
        with self.lock():
            if op=="measure":return self.measure()
            if op=="contents":return self.contents()
            if op=="hash":return self.hashes()
            if op in ("scan","refresh"):
                r=self.scan()
                if op=="refresh":r.update(self.hashes())
                return r
        raise ValueError("未知操作")

if __name__=="__main__":
    os.umask(0o077)
    try:
        req=json.load(sys.stdin)
        sys.path.insert(0,str(Path(__file__).resolve().parent))
        if req.get("op")=="balance":
            from services import balance
            out=balance(req.pop("_key",""))
        elif req.get("op","").startswith("work."):
            from station import Station
            out=Station(sys.argv[2]).execute(req)
        else:
            db=Desk(sys.argv[1],workspace=Path(sys.argv[2]))
            out=db.execute(req)
            db.db.close()
        print(json.dumps(out,ensure_ascii=False))
    except Exception as e:
        print(json.dumps({"error":str(e) or type(e).__name__},ensure_ascii=False))
