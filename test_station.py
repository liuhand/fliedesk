import json,os,subprocess,sys,tempfile,unittest
from pathlib import Path
from unittest.mock import patch
import station
from station import Station,tokens,parse_events

class Tests(unittest.TestCase):
    def setUp(self):
        tmp=tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root=Path(tmp.name).resolve()
        self.s=Station(self.root)
        self.key=self.new()
    def new(self,route="pair",**kw):
        return self.s.execute(dict(op="work.create",route=route,goal="整理评审要点",**kw))["id"]
    def data(self):
        return self.s.overview(self.key)["detail"]
    def do(self,op,**kw):
        q=dict(op="work."+op,id=self.key,rev=self.data()["rev"])
        q.update(kw)
        return self.s.execute(q)
    def manual(self,**kw):
        return self.do('manual',note="完成一轮",**kw)

    def test_build_is_offline(self):
        with patch("station.invoke") as call:
            key=self.new("multi")
            self.assertFalse(call.called)
            self.assertEqual("ready",self.s.read(key)["state"])
            with self.assertRaises(ValueError):self.do("run")
            self.assertFalse(call.called)

    def test_pair_return_and_finish(self):
        with self.assertRaises(ValueError):self.do('accept')
        for owner in ("codex","trae","codex"):
            self.assertEqual(owner,self.data()["now"]["who"])
            self.manual()
        self.assertEqual("review",self.data()["state"])
        self.do("reject",note="补充边界测试")
        self.assertEqual("trae",self.data()["now"]["who"])
        self.assertIn("补充边界测试",self.data()["instruction"])
        self.manual();self.manual();self.do("accept")
        self.assertEqual(5,self.data()["meter"]["attempts"])
        with self.assertRaises(ValueError):self.manual()

    def test_multi(self):
        self.key=self.new("multi")
        self.assertEqual(["规划","实施","反例验证","复核","验收"],[n["label"] for n in self.data()["steps"]])
        for i in range(4):self.manual()
        self.do("accept");self.assertEqual("done",self.data()["state"])

    def test_stale_receipt_or_lock(self):
        rev=self.data()["rev"]
        self.manual()
        with self.assertRaises(ValueError):self.manual(rev=rev)
        with self.s.lock(self.key):
            with self.assertRaises(ValueError):self.manual()
        self.assertEqual(1,self.data()["meter"]["attempts"])

    def test_aliases_and_subsets(self):
        bill=tokens(dict(prompt_tokens=80,completion_tokens=25,prompt_tokens_details={"cached_tokens":30},completion_tokens_details={"reasoning_tokens":8}))
        self.assertEqual(105,bill["total_tokens"])
        self.assertEqual(30,bill["cached_input_tokens"])
        self.assertEqual(8,bill["reasoning_output_tokens"])
        self.assertNotIn("total_tokens",tokens({"input_tokens":0}))
        for bad in ({"input_tokens":-1},{"input_tokens":True},{"output_tokens":"-3"},{"input_tokens":5,"cached_input_tokens":8},{"input_tokens":1,"output_tokens":1,"total_tokens":3}):
            with self.assertRaises(ValueError):tokens(bad,True)

    def test_missing_zero_backfill(self):
        self.manual()
        self.assertIsNone(self.data()["meter"]["total"])
        self.manual(total_tokens="0")
        self.assertEqual(0,self.data()["meter"]["total"])
        self.do("meter",seq=2,model="model-a",input_tokens="150",output_tokens="50")
        self.do("meter",seq=2,model="model-a",input_tokens="90",output_tokens="10")
        d=self.data()["meter"]
        self.assertEqual((100,2,2,0,2),(d["total"],d["attempts"],d["covered"],d["missing"],d["manual"]))

    def test_groups(self):
        self.manual(model="m1",total_tokens=10)
        self.manual(model="m1",total_tokens=20)
        self.manual(model="m2",total_tokens=40)
        self.key=self.new("codex");self.manual(model="m1",total_tokens=5)
        meter=self.s.overview("")["meter"]
        self.assertEqual(3,len(meter["models"]))
        self.assertEqual([40,20,15],[r["total_tokens"] for r in meter["models"]])
        self.assertEqual(75,meter["total"])
        self.assertEqual(5,self.data()["meter"]["total"])

    def test_parser_does_not_sum_streams(self):
        lines=[{"type":"thread.started","model":"m-test"},{"type":"item.completed","item":{"type":"agent_message","text":"结论"}},
               {"type":"turn.completed","usage":{"input_tokens":40,"output_tokens":10,"cached_input_tokens":10}}]
        a,m,t,failed=parse_events(["x","[]"]+[json.dumps(r) for r in lines]+[json.dumps(lines[-1])])
        self.assertEqual((50,"m-test","结论",False),(a["total_tokens"],m,t,failed))

    def test_file_is_copy(self):
        f=self.root/"input-file.txt";f.write_text("original")
        self.key=self.new(file=str(f))
        c=Path(self.data()["work"])/"input.txt"
        self.assertEqual("original",c.read_text())
        c.write_text("edit");self.assertEqual("original",f.read_text())
        link=self.root/"evil.txt";link.symlink_to(f)
        with self.assertRaises(ValueError):self.new(file=str(link))
        with self.assertRaises(ValueError):self.new(codex="--help")
        with self.assertRaises(ValueError):self.s.read("../x")

    def test_cancel(self):
        self.do("cancel")
        self.assertEqual("cancelled",self.data()["state"])
        with self.assertRaises(ValueError):self.manual()

    def test_exec_both_with_local_mock_cli(self):
        exe=self.root/"mock"
        exe.write_text("""#!/usr/bin/python3
import json,sys
from pathlib import Path
prompt=sys.stdin.read()
assert '整理评审要点' in prompt
assert '--sandbox' in sys.argv and '--json' in sys.argv
assert ('workspace-write' in sys.argv)==('· 实施' in prompt)
Path(sys.argv[sys.argv.index('-o')+1]).write_text('交付')
print(json.dumps(dict(type='turn.completed',model='example',usage=dict(input_tokens=15,output_tokens=2))))
""")
        exe.chmod(0o700)
        with patch("station.binary",return_value=str(exe)):
            for _ in range(3):self.do("run",confirmed=True,tool=str(exe))
        d=self.data()
        self.assertEqual(("review",3,51),(d["state"],d["meter"]["auto"],d["meter"]["total"]))
        with self.assertRaises(ValueError):self.do("meter",seq=2,total_tokens=1)

    def test_failed_attempt_counts_once(self):
        with patch("station.binary",return_value="/mock"),patch("station.invoke",return_value=(False,"失败",{"total_tokens":20},"test")):
            self.do("run",tool="/mock",confirmed=True)
        self.assertEqual("failed",self.data()["state"])
        self.assertEqual(0,self.data()["pos"])
        self.manual(total_tokens=5)
        self.assertEqual(25,self.data()["meter"]["total"])
        self.assertEqual(1,self.data()["meter"]["failed"])

    def test_bridge(self):
        request=json.dumps({"op":"work.list","id":self.key})
        result=subprocess.check_output([sys.executable,"-I","-B",str(Path(__file__).with_name("engine.py")),str(self.root/"data"),str(self.root)],input=request.encode())
        self.assertEqual(self.key,json.loads(result)["detail"]["id"])
        self.assertFalse((self.root/"data").exists())

    def test_corrupt_job_does_not_hide_the_rest(self):
        bad=self.new()
        (self.root/"tasks"/bad/"job.json").write_text("[")
        self.assertEqual(1,self.s.overview("")["invalid"])
        self.assertEqual(self.key,self.data()["id"])
