import json,os,tempfile,unittest
from pathlib import Path
from unittest.mock import patch
from types import SimpleNamespace
from engine import Desk
from station import Station
import advisor

class AdviceTests(unittest.TestCase):
    def setUp(self):
        temp=tempfile.TemporaryDirectory();self.addCleanup(temp.cleanup)
        self.home=Path(temp.name).resolve()
        self.docs=self.home/"Documents";self.docs.mkdir()
        self.workspace=self.home/"workspace/fd"
        self.d=Desk(self.workspace/".filedesk",self.home,self.workspace)
        self.addCleanup(self.d.db.close)
        self.s=Station(self.workspace)
        self.file=self.docs/"Karmada联调报告.txt"
        self.file.write_text("本周已完成两组集群的联调。后续还要补充性能压测。")
        (self.docs/"Karmada联调附件.txt").write_text(self.file.read_text())
        (self.docs/"无关.txt").write_text("其他内容")
        self.d.execute(dict(op="refresh"))
        f=self.home/".agents/skills/rd-weekly-report/SKILL.md";f.parent.mkdir(parents=True);f.write_text("---\ndescription: 周报汇总\n---\n")
    def op(self,op,**q):
        return self.d.execute(dict(op="advise."+op,**q))
    def test_lookup_is_offline(self):
        with patch("advisor.subprocess.run",side_effect=AssertionError):
            v=self.op("ask",text="帮我写 Karmada 联调周报")
            self.assertEqual(len(v["files"]),1)
            self.assertEqual(v["skills"][0]["name"],"rd-weekly-report")
            self.assertEqual(v["pages"][0]["url"],"https://karmada.io/")
            self.assertEqual(v["category"],"周报与复盘")
            self.assertTrue(Path(v["path"]).exists())
            u=self.op("prepare",id=v["id"])
            self.assertEqual(u["brief"],"")
            self.assertNotIn(str(self.home),json.dumps(u))
            self.assertEqual(len(self.op("home")["history"]),1)
            later=self.op("ask",text="只要三句话",previous=v["id"])
            self.assertEqual(later["turns"],["帮我写 Karmada 联调周报","只要三句话"])
            self.assertEqual(self.op("recall",id=v["id"])["turns"],v["turns"])
    def test_knowledge(self):
        h=self.op("remember",title="Karmada 域",body="业务验收以复测报告为准",rule="短句")
        key=h["knowledge"][0]["id"]
        v=self.op("ask",text="Karmada 项目验收")
        self.assertEqual(v["notes"][0]["id"],key)
        self.assertIn("短句",self.op("prepare",id=v["id"])["goal"])
        q=self.op("prepare",id=v["id"],notes=[key],rule=False)
        self.assertIn("复测报告",q["brief"])
        self.assertNotIn("短句",q["goal"])
        self.assertEqual(self.op("forget",id=key)["knowledge"],[])
    def test_brief_and_delivery(self):
        v=self.op("ask",text="Karmada 周报")
        r=v["files"][0]
        q=self.op("prepare",id=v["id"],files=[r["id"]],skills=["rd-weekly-report"])
        self.assertIn("两组集群",q["brief"]);self.assertIn("$rd-weekly-report",q["goal"])
        self.assertNotIn(str(self.home),q["brief"])
        key=self.s.create(q)["id"]
        j=self.s.overview(key)["detail"]
        self.assertIn("两组集群",j["instruction"])
        self.s.execute(dict(op="work.manual",rev=j["rev"],id=key,note="已整理周报。"))
        w=Path(j["work"])
        self.assertIn("已整理周报",next(w.glob("阶段成果-*.md")).read_text())
        Path(r["path"]).write_text("changed")
        with self.assertRaises(ValueError):self.op("prepare",id=v["id"],files=[r["id"]])
    def test_links(self):
        b=b'<rss><channel><item><link>https://docs.karmada.io/</link><title>Karmada</title></item><item><link>https://example.org/</link><title>Other</title></item></channel></rss>'
        with patch("advisor.subprocess.run",return_value=SimpleNamespace(stdout=b,returncode=0)) as task:
            v=self.op("ask",text="内部事项")
            out=self.op("web",id=v["id"],query="Karmada")
            self.assertEqual(len(out["pages"]),1)
            self.assertNotIn("内部事项",str(task.call_args))
            self.assertFalse(advisor.safeurl("file:///tmp/private"))
            self.assertFalse(advisor.safeurl("https://me:pw@example.org"))
    def test_unknown(self):
        self.assertEqual(self.op("ask",text="zzyy12345")["files"],[])
        with self.assertRaises(ValueError):self.op("ask",text="")
    def test_explicit(self):
        file=self.d.search(dict(text="无关"))["rows"][0]
        v=self.op("ask",text="帮我提取要点",focus=file)
        self.assertEqual(v["files"][0]["id"],file["id"])
        self.assertEqual(v["files"][0]["src"],"已指定")
