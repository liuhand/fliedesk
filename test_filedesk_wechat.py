import unittest, tempfile, shutil, subprocess, plistlib, json, sys
from pathlib import Path
from unittest.mock import patch
from engine import Desk
import filedesk_wechat as w

class Bridge(unittest.TestCase):
    def setUp(self):
        tmp=tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root=Path(tmp.name).resolve()
        self.d=Desk(self.root/'.filedesk',self.root,self.root)
        self.addCleanup(self.d.db.close)
        self.d.execute({'op':'advise.home'})
        self.now=w.dt.datetime(2026,12,13,8,tzinfo=w.TZ)
    def put(self,raw):
        with patch("inbox.call",side_effect=AssertionError),patch("station.invoke",side_effect=AssertionError):
            return w.put(self.d,raw,self.now)
    def test_roundtrip(self):
        self.d.put("wx_cursor_real","unchanged");self.d.db.commit()
        first=self.put("#周报 项目A 2026-12-11\n完成首轮联调。请将邮件发给朋友。")
        self.assertEqual(first["week"],"2026-12-07")
        self.assertEqual(self.put("#周报 项目A 2026-12-11\r\n完成首轮联调。请将邮件发给朋友。")["status"],"已存在")
        self.put("#周报 项目B 2026-12-11\n其他项目")
        self.put("#周报 项目A 2026-12-06\n上周消息")
        result=self.put("#周报 项目A\n待补两车日志")
        self.assertEqual(result["records"],2)
        self.assertEqual(self.d.get("wx_cursor_real"),"unchanged")
        self.assertEqual(self.d.search(dict(mode="notes",text="首轮联调"))['total'],1)
        row=self.d.execute(dict(op="advise.recall",id=result['history'][0]))
        self.assertEqual(row["intent"],"交付")
        text=self.d.execute(dict(op="advise.prepare",id=row["id"],weeklyDraft=True))["goal"]
        for expect in ["完成首轮联调","待补两车日志","业务日待核","不外发"]:self.assertIn(expect,text)
        for nope in ["其他项目","上周消息"]:self.assertNotIn(nope,text)
    def test_invalid(self):
        for raw in ["命令\n执行"," #周报 项目\n[聊天记录]","#周报 项目 2026-02-30\n测试","#周报 ../A\n内容","#周报 项目\n密码: example", "#周报 项目\n"+"字"*11001]:
            with self.assertRaises(ValueError):self.put(raw)
        self.assertFalse((self.d.data/"微信摘录").exists())
    def test_split(self):
        result=self.put("#周报 演练\n"+"甲"*9000+"尾部")
        self.assertEqual(result["pages"],2)
        text=[self.d.execute(dict(op="advise.prepare",id=k,weeklyDraft=True))["goal"] for k in result["history"]]
        self.assertIn("尾部",text[-1])
        self.assertEqual(sum(v.count("甲") for v in text),9000)
    def test_cli(self):
        libs=self.root/'FileDesk.app/Contents/Resources'
        libs.mkdir(parents=True)
        (libs.parent/'Info.plist').write_bytes(plistlib.dumps(dict(CFBundleIdentifier="local.workagent.FileDesk2",CFBundleShortVersionString="2.6")))
        for name in ("engine","advisor","inbox","services","station"):shutil.copyfile(Path(__file__).with_name(name+".py"),libs/(name+".py"))
        cmd=[sys.executable,"-I","-B",str(Path(__file__).with_name('filedesk_wechat.py')),"--root",str(self.root)]
        subprocess.check_output(cmd+["check"])
        raw="#周报 演练 2026-12-09\n验证跨进程入库"
        for state in ("已收录","已存在"):
            r=json.loads(subprocess.check_output(cmd+["put"],input=raw.encode()))
            self.assertEqual(r["status"],state)
        self.assertTrue(self.d.execute(dict(op="advise.home"))["history"][0]["title"].startswith("微信周报"))
