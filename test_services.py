import tempfile,unittest,os,sys,json
from unittest.mock import patch
from pathlib import Path
import station,services
from engine import Desk

class ServiceChecks(unittest.TestCase):
    def setUp(self):
        tmp=tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root=Path(tmp.name).resolve()
        self.w=self.root/"workspace/desk"
        self.w.mkdir(parents=True)
        self.s=station.Station(self.w)
        self.d=Desk(self.w/".filedesk",self.root,self.w)
        self.addCleanup(self.d.db.close)

    def test_traditional_trae_manual_only(self):
        self.assertFalse(station.binary(self.root,"trae"))
        key=self.s.create(dict(route="trae",goal="任务"))["id"]
        with self.assertRaises(ValueError):
            self.s.execute(dict(op="work.run",confirmed=True,rev=1,id=key,tool=""))
        self.assertEqual("ready",self.s.read(key)["state"])

    def test_private_preview(self):
        src=self.root/"personal.txt"
        src.write_text("只发送选择的材料。"*1100)
        key=self.s.create(dict(route="deepseek",goal="摘要",file=str(src)))["id"]
        j=self.s.overview(key)["detail"]
        self.assertNotIn(str(self.root),j["instruction"])
        self.assertNotIn("personal.txt",j["instruction"])
        self.assertIn("只发送",j["instruction"])
        self.assertEqual(6000,len(self.s.read(key)["snippet"]))
        q=dict(op="work.run",confirmed=True,id=key,rev=j["rev"],tool=services.API)
        with self.assertRaises(ValueError):self.s.execute(q.copy())
        fixture="fake-test-"+os.urandom(12).hex()
        with self.assertRaises(ValueError):self.s.execute(dict(q,_key=fixture,preview="stale"))
        answer=dict(model="example-model",choices=[dict(message=dict(content="整理完毕"),finish_reason="stop")],
                    usage=dict(prompt_tokens=301,completion_tokens=29,prompt_cache_hit_tokens=80,completion_tokens_details={"reasoning_tokens":4}))
        with patch("services.get_json",return_value=answer):
            self.s.execute(dict(q,_key=fixture,preview=j["instruction"]))
        txt=(self.w/"tasks"/key/"job.json").read_text()
        self.assertNotIn(fixture,txt)
        d=self.s.overview(key)["detail"]
        self.assertEqual("review",d["state"])
        self.assertEqual((330,1),(d["meter"]["total"],d["meter"]["auto"]))
        self.assertEqual(80,d["events"][0]["usage"]["cached_input_tokens"])
        self.assertEqual(4,d["events"][0]["usage"]["reasoning_output_tokens"])

    def test_hybrid(self):
        key=self.s.create(dict(route="hybrid",goal="建议"))["id"]
        d=self.s.overview(key)["detail"]
        self.s.execute(dict(op="work.manual",id=key,rev=d["rev"],note="计划重点"))
        d=self.s.overview(key)["detail"]
        self.assertIn("计划重点",d["instruction"])
        self.assertEqual("deepseek",d["now"]["who"])
        self.assertEqual(["codex","deepseek","codex","本人"],[a["who"] for a in d["steps"]])

    def test_no_redirects_or_credentials_in_args(self):
        key="test-"+os.urandom(12).hex()
        with patch("services.subprocess.run") as call:
            call.return_value.returncode=0
            call.return_value.stdout=b"{}\n302"
            with self.assertRaises(RuntimeError):services.get_json("api.deepseek.com","/chat/completions",key,{"test":"中文"})
            argv=call.call_args.args[0]
            self.assertNotIn(key,str(argv))
            self.assertNotIn("-L",argv)
            self.assertIn(key.encode(),call.call_args.kwargs["input"])
            with self.assertRaises(ValueError):services.get_json("openrouter.ai","/api/v1/models",key)
            with self.assertRaises(ValueError):services.get_json("invalid","/user/balance",key)
            self.assertEqual(1,call.call_count)

    def test_incomplete_result_preserves_usage(self):
        with patch("services.get_json",return_value={"choices":[{"message":{"content":"部分文本"},"finish_reason":"length"}],"usage":{"total_tokens":500}}):
            ok,_,u,_=services.deepseek("test","","test")
            self.assertFalse(ok)
            self.assertEqual(500,u["total_tokens"])

    def test_free_models(self):
        rows=[dict(id="a",pricing=dict(prompt="0",completion="0")),dict(id="b",pricing=dict(prompt="0",completion="0.1")),dict(id="c",pricing=dict(prompt="0")),dict(id="d",pricing=dict(request="1",prompt="0",completion="0"))]
        for r in rows:r["architecture"]={"output_modalities":["text"]}
        self.assertEqual(["a"],services.free_models({"data":rows}))
        with patch("services.get_json",return_value={"data":rows}):
            self.assertEqual([],services.offers(self.d,{"refresh":True})["new"])
            rows[0]["id"]="e"
            self.assertEqual(["e"],services.offers(self.d,{"refresh":True})["new"])

    def test_wx_allows_only_attachments(self):
        msgs=self.root/"Library/Containers/com.tencent.xinWeChat/Data/Documents/xwechat_files/test/msg"
        folder=msgs/"file"/"2026-10";folder.mkdir(parents=True)
        (msgs/"message.db").write_bytes(b"x")
        (folder/"x.db").write_bytes(b"x")
        (folder/"y.txt").write_text("需要在本周完成审批。")
        (folder/"link.txt").symlink_to(msgs/"message.db")
        self.d.execute({"op":"wechat"})
        self.assertEqual(1,self.d.search({"mode":"wx"})["total"])
        self.d.execute({"op":"unwechat"})
        self.assertEqual(0,self.d.search({"mode":"wx"})["total"])
        self.assertTrue((folder/"y.txt").is_file())

    def test_inbox_and_summary(self):
        self.d.execute(dict(op="receive",note="目标在本周三前完成资料校验。"))
        row=self.d.search({"mode":"wx","text":"资料校验","body":True})["rows"][0]
        self.assertIn("完成资料校验",self.d.local_summary(row)["note"])
        self.assertEqual(1,self.d.stats()["notes"])

    def test_snippet_fallback(self):
        doc=self.root/"Documents";doc.mkdir()
        (doc/"demo.jpg").write_bytes(b"jpg")
        self.d.scan()
        row=self.d.search({})["rows"][0]
        self.assertEqual("文件信息",self.d.local_summary(row)["label"])
        with self.assertRaises(ValueError):self.s.create(dict(route="deepseek",goal="检查",file=str(doc/"demo.jpg")))

    def test_codex_roles_different_models_and_retries(self):
        catalog=[dict(id="light-test",efforts=["low"]),dict(id="expert-test",efforts=["medium"])]
        rules={"0":{"model":"light-test","effort":"low"},"1":{"model":"light-test","effort":"low"},"2":{"model":"expert-test","effort":"medium"}}
        with patch("station.catalog",return_value=catalog):
            key=self.s.create(dict(route="studio",goal="评审",plan=rules))["id"]
            with self.assertRaises(ValueError):self.s.create(dict(route="codex",goal="测试",plan={"0":dict(model="light-test",effort="ultra")}))
            with patch("station.binary",return_value="/mock"),patch("station.invoke",return_value=(True,"本地测试",{"total_tokens":3},"")) as invoke:
                for n in range(3):
                    view=self.s.overview(key)["detail"]
                    self.assertEqual(rules[str(n)]["model"],view["now"]["requested"])
                    self.s.execute(dict(op="work.run",id=key,rev=view["rev"],confirmed=True,tool="/mock"))
                    self.assertEqual(rules[str(n)]["model"],invoke.call_args.args[3])
                    self.assertEqual(rules[str(n)]["effort"],invoke.call_args.kwargs["effort"])
            d=self.s.overview(key)["detail"]
            self.assertEqual(9,d["meter"]["total"])
            self.assertEqual(2,len(d["meter"]["models"]))
            self.assertEqual([3,3,3],[s["total"] for s in d["steps"][:-1]])
            self.s.execute(dict(op="work.reject",id=key,rev=d["rev"],note="更正结果"))
            self.s.execute(dict(op="work.manual",id=key,rev=self.s.read(key)["rev"],note="重新处理",total_tokens=2,model="light-test"))
            self.assertEqual(5,self.s.overview(key)["detail"]["steps"][1]["total"])

    def test_visible_model_catalog_only(self):
        models=[dict(slug=x,visibility=y,supported_in_api=z,supported_reasoning_levels=[{"effort":"low"}]) for x,y,z in (("a","list",True),("b","hide",True),("c","list",False))]
        (self.root/"models_cache.json").write_text(json.dumps({"models":models}))
        with patch.dict(os.environ,CODEX_HOME=str(self.root)):
            self.assertEqual(["a"],[m["id"] for m in station.catalog()])

    def test_cli_model_and_reasoning_flags(self):
        exe=self.root/"sample"
        exe.write_text("""#!/usr/bin/python3
import sys,json
assert sys.argv[sys.argv.index('-m')+1]=='test-model'
assert json.loads(sys.argv[sys.argv.index('-c')+1].split('=',1)[1])=='medium'
print(json.dumps(dict(type='item.completed',item=dict(type='agent_message',text='ok'))))
""")
        exe.chmod(0o700)
        ok,note,_,_=station.invoke(str(exe),"codex","复核","test-model",self.root,"test",effort="medium")
        self.assertTrue(ok,note)
