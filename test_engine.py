import os,tempfile,unittest,zipfile,json
from pathlib import Path
from engine import Desk,MiB

class DeskChecks(unittest.TestCase):
    def setUp(self):
        tmp=tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.home=Path(tmp.name).resolve()
        self.doc=self.home/"Documents"
        self.doc.mkdir()
        self.hold=self.doc/"_待确认删除"/"重复文件"
        self.hold.mkdir(parents=True)
        self.work=self.home/"workspace"/"codex-trae"
        self.d=Desk(self.work/".filedesk",self.home,self.work)
        self.addCleanup(self.d.db.close)

    def runop(self,op,**params):
        return self.d.execute(dict(op=op,**params))
    def count(self,**params):
        return self.runop('search',**params)['total']
    def test_keywords(self):
        (self.doc/"示例项目_通信报告.PPTX").write_bytes(b"abc")
        (self.doc/"示例项目报告.docx").write_bytes(b"abc")
        self.runop("refresh")
        self.assertEqual(1,self.count(text="示例 PPT 近10天"))
        self.assertEqual(1,self.count(text="通信报告 ext:PPTX"))
        self.assertEqual(2,self.count(text="示 例"))
        self.assertEqual(0,self.count(text="100MB"))
        self.assertEqual(0,self.count(text="'*%"))
    def test_proof(self):
        (self.doc/"A.pdf").write_bytes(b"test")
        (self.hold/"B.pdf").write_bytes(b"test")
        (self.hold/"A.pdf").write_bytes(b"zzzz")
        self.runop("refresh")
        self.assertEqual(self.count(mode="hold"),2)
        self.assertEqual(self.count(mode="checked"),1)
        self.assertEqual(self.count(mode="inspect"),1)
        self.assertEqual(self.count(mode="duplicate"),2)
        self.assertEqual(self.d.stats()["matchedBytes"],4)
        self.assertEqual(1,self.d.stats()["dupGroups"])
        self.assertEqual(self.runop("refresh")["checked"],0)
    def test_no_hardlink_count(self):
        p=self.doc/"A.pdf";p.write_bytes(b"test")
        os.link(p,self.hold/"B.pdf")
        self.runop("refresh")
        self.assertEqual(0,self.d.stats()["matched"])
        self.assertEqual(0,self.count(mode="duplicate"))
    def test_outside_not_staged(self):
        for n in ["A.txt","B.txt"]:(self.hold/n).write_text("duplicate")
        self.runop("refresh")
        self.assertEqual(0,self.d.stats()["matched"])
        self.assertEqual(2,self.count(mode="inspect"))
    def test_stale(self):
        a=self.doc/"abc.doc";b=self.hold/"xyz.doc"
        a.write_text("word");b.write_text("word")
        self.runop("refresh")
        row=self.d.search({"mode":"checked"})["rows"][0]
        a.write_text("different")
        self.assertFalse(self.runop('copies',**row)['others'][0]['fresh'])
        self.runop("refresh")
        self.assertEqual(self.count(mode="checked"),0)
        b.unlink();self.runop("scan")
        self.assertEqual(1,self.count())
    def test_scope(self):
        for d in [".git","node_modules","Examples.app","foo.photoslibrary","build"]:
            (self.doc/d).mkdir()
            (self.doc/d/"secret.txt").write_text("ignored")
        (self.doc/"notalink.txt").symlink_to(self.doc/"build"/"secret.txt")
        self.runop("scan")
        self.assertEqual(0,self.count())
    def test_body(self):
        a=self.doc/"产品报告.pptx"
        with zipfile.ZipFile(a,'w') as z:
            z.writestr('ppt/slides/slide1.xml','<slide><t>连接网络质量</t></slide>')
        self.runop("refresh")
        self.assertEqual(0,self.count(text="连接"))
        self.runop("contents")
        self.assertEqual(1,self.count(text="连接 PPT"))
        self.assertEqual(0,self.count(text="连接",body=False))
        a.write_bytes(b"invalidate");self.runop("scan")
        self.assertEqual(0,self.count(text="连接"))
    def test_organize_only_metadata(self):
        p=self.doc/"文档.md";p.write_text("abc")
        self.runop("scan");row=self.d.search({})["rows"][0]
        old=p.stat().st_mtime_ns
        for k,v in [("star",1),("custom","未分类"),("flag","待归档")]:
            self.runop("mark",id=row["id"],path=str(p),field=k,value=v)
        self.runop("scan")
        self.assertEqual(1,self.count(mode="star"))
        self.assertEqual(1,self.count(mode="plan"))
        self.assertEqual(old,p.stat().st_mtime_ns)
        self.assertEqual(p.read_text(),"abc")
        with self.assertRaises(ValueError):self.runop("mark",field="path",value="bad")
    def test_task_reader(self):
        p=self.work/"tasks"/"NET-01"/"state.json";p.parent.mkdir(parents=True)
        record=dict(id="NET-01",owner="trae",reviewer="codex",mode="multi",stage="WORKING",
                    log=[dict(role="trae",action="start",note="test")],base={"private":"hidden"})
        p.write_text(json.dumps(record))
        item=self.runop("board")["tasks"][0]
        self.assertNotIn("base",item)
        self.assertEqual(item["stage"],"WORKING")
        record["stage"]="REVIEW";p.write_text(json.dumps(record))
        self.assertEqual(self.d.board()["tasks"][0]["stage"],"REVIEW")
        p.write_text("{")
        self.assertEqual(self.d.board()["invalid"],1)
    def test_scope_add(self):
        other=self.home/"业务";other.mkdir()
        (other/"工作计划.pdf").write_bytes(b"pdf")
        self.runop("add",path=str(other));self.runop("scan")
        self.assertEqual(1,self.count(root=str(other)))
        with self.assertRaises(ValueError):self.runop("add",path=str(self.doc))
        with self.assertRaises(ValueError):self.runop("add",path="/")
    def test_large_and_small(self):
        (self.doc/"说明.bin").write_bytes(b"small")
        (self.doc/"资料.dmg").write_bytes(b"x"*(2*MiB))
        self.runop("scan")
        self.assertEqual(1,self.count(text="1MB"))
        self.assertEqual(1,self.count(kind="安装包"))
        self.assertEqual(1,self.count())
    def test_malformed(self):
        (self.doc/"错误.docx").write_text('not zip')
        self.runop("scan")
        self.assertEqual(1,self.runop("contents")["skipped"])
        self.assertEqual(1,self.count())

if __name__=="__main__":unittest.main()
