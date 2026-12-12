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

    def test_intents_and_risk(self):
        result=self.op("ask",text="帮我找 Karmada 周报")
        self.assertEqual(result["intent"],"查找")
        self.assertEqual(result["files"][0]["coverage"],"仅元数据")
        with self.assertRaises(ValueError):self.op("intent",id=result["id"],confirm=True)
        op=self.op("ask",text="删除本周重复文件")
        self.assertEqual(op["intent"],"操作")
        with self.assertRaises(ValueError):self.op("prepare",id=op["id"])
        a=self.op("ask",text="分析合同冲突")
        self.assertTrue(a["risk"])
        self.assertIn("签发",a["counter"])
    def test_reuse(self):
        with self.assertRaises(ValueError):self.op("ask",text="沿用上次周报")
        a=self.op("ask",text="上周周报")
        self.op("weekly",id=a["id"],scope="Karmada",template="完成与下周计划")
        b=self.op("ask",text="沿用上次周报",previous=a["id"])
        self.assertNotEqual(a["thread"],b["thread"])
        self.assertEqual(b["goal"],"完成与下周计划")
        self.assertEqual(len(b["files"]),1)
        self.assertNotIn("上周",b["turns"][0])
    def test_intent_model(self):
        a=self.op("ask",text="先分析再整理 Karmada 周报")
        with patch("station.deepseek",return_value=(True,"交付",{"total_tokens":16},"mock")):
            b=self.op("intent",id=a["id"],confirm=True,model="mock",_key="example-key")
        self.assertEqual(b["intent"],"交付")
        self.assertEqual(self.s.read(b["trace"])["events"][-1]["usage"]["total_tokens"],16)
    def test_single_thread(self):
        a=self.op("ask",text="整理 Karmada 周报")
        b=self.op("ask",text="再精简",previous=a["id"])
        self.s.create(dict(thread=a["thread"],goal="周报"))
        with self.assertRaises(ValueError):self.s.create(dict(thread=b["thread"],goal="周报"))

    def test_feedback_example_gate(self):
        a=self.op("ask",text="整理 Karmada 周报")
        b=self.op("ask",text="整理 Karmada 周报")
        def record(o):return self.op("correction",id=o["id"],rule="先写阻塞")["suggest"]
        self.assertFalse(record(a))
        self.assertFalse(record(a))
        self.assertTrue(record(b))
        for f in self.docs.glob("*"):f.write_text("新版本")
        self.assertFalse(record(a))


    def chat(self,msg,**params):
        return self.op("chat",text=msg,_key="temporary-test-credential",confirmed=True,model="deepseek-flash",**params)
    def test_chat_transport_and_memory(self):
        import services
        def fixture(host,path,key,body):
            self.assertEqual((host,path),("api.deepseek.com","/chat/completions"))
            self.assertEqual(body["model"],"deepseek-flash")
            return dict(model="actual-test",usage=dict(prompt_tokens=7,completion_tokens=5,total_tokens=12),
                        choices=[{"message":{"content":"测试模型回复"},"finish_reason":"stop"}])
        self.op("remember",title="Karmada",body="不应自动上传的私人知识",rule="本机偏好")
        local=self.op("ask",text="Karmada 私人需求")
        with patch("services.get_json",side_effect=fixture) as network:
            first=self.chat("Karmada 怎么用",previous=local["id"])
            second=self.chat("再精简一些",previous=first["id"])
            self.assertEqual(network.call_count,2)
            messages=network.call_args.args[-1]["messages"]
            self.assertEqual([m["role"] for m in messages],["system","user","assistant","user"])
            self.assertEqual(messages[2]["content"],"测试模型回复")
            for x in ("私人需求","私人知识","联调报告","本机偏好",str(self.home)):self.assertNotIn(x,str(messages))
        self.assertEqual(self.op("recall",id=second["id"])["chat"][-1]["model"],"actual-test")
        self.assertIn("测试模型回复",Path(second["path"]).read_text())
        self.assertEqual(self.s.overview("")["meter"]["total"],24)
        self.assertNotIn("temporary-test-credential",str(self.s.read(second["chatLedger"])))
    def test_chat_requires_explicit_action(self):
        with patch("services.get_json") as req:
            with self.assertRaises(ValueError):self.op("chat",text="hello")
            with self.assertRaises(ValueError):self.op("chat",text="hello",confirmed=True)
            with self.assertRaises(ValueError):self.chat("hello",brief="未确认选材")
            req.assert_not_called()
    def test_chat_failure_no_local_substitution(self):
        with patch("services.get_json",side_effect=RuntimeError("余额不足")) as network:
            with self.assertRaisesRegex(ValueError,"余额不足"):self.chat("你好")
            self.assertEqual(network.call_count,1)
        self.assertEqual(self.s.overview("")["meter"]["failed"],1)
        self.assertEqual(self.op("home")["history"],[])
    def test_chat_brief_and_limit(self):
        with patch("services.deepseek",return_value=(True,"收到",{},"")) as call:
            prev=""
            for n in range(7):
                o=self.chat(str(n),previous=prev,brief="主动选材",includeBrief=True)
                prev=o["id"]
            self.assertIn("主动选材",call.call_args.args[2])
            self.assertEqual(len(call.call_args.kwargs["history"]),10)
            self.assertEqual(len(o["chat"]),6)

    def gpt(self,msg,**kw):
        with patch("station.catalog",return_value=[dict(id="small",efforts=["low"])]):
            return self.op("chat",text=msg,provider="codex",model="small",effort="low",confirmed=True,**kw)
    def test_gpt_cli(self):
        cli=self.home/"fixture"
        cli.write_text("""#!/usr/bin/python3
import json,sys,os
a=sys.argv
assert a[a.index('--sandbox')+1]=='read-only' and '--ephemeral' in a and 'shell_tool' in a
assert a[a.index('-m')+1]=='small' and not os.listdir('.')
text=sys.stdin.read()
assert 'Karmada' not in text
if '再问' in text:assert '第一问' in text and '测试回答' in text
print(json.dumps(dict(type='item.completed',item=dict(type='agent_message',text='测试回答'))))
print(json.dumps(dict(type='turn.completed',model='returned',usage=dict(input_tokens=8,output_tokens=2))))
""");cli.chmod(0o700)
        with patch("station.binary",return_value=str(cli)):
            a=self.gpt("第一问")
            b=self.gpt("再问",previous=a["id"])
        self.assertEqual(len(b["chat"]),2)
        self.assertEqual(b["chat"][-1]["model"],"returned")
        self.assertEqual(self.s.read(b["chatLedger"])["events"][-1]["usage"]["total_tokens"],10)
    def test_gpt_switch(self):
        with patch("station.binary",return_value="fake"),patch("station.invoke",return_value=(True,"GPT结果",{},"")) as cli,patch("services.deepseek",return_value=(True,"文本结果",{},"mock")) as api:
            a=self.chat("专属请求")
            b=self.gpt("新问题",previous=a["id"])
            self.assertNotIn("专属请求",cli.call_args.args[5])
            self.chat("其他",previous=b["id"])
            self.assertFalse(api.call_args.kwargs["history"])
    def test_gpt_error(self):
        with patch("station.binary",return_value="fake"),patch("station.invoke",return_value=(False,"额度不足",{},"")),patch("services.deepseek") as api:
            with self.assertRaisesRegex(ValueError,"额度不足"):self.gpt("测试")
            api.assert_not_called()
    def test_gpt_intent(self):
        a=self.op("ask",text="先分析再整理 Karmada 周报")
        with patch("station.catalog",return_value=[dict(id="small",efforts=["low"])]),patch("station.binary",return_value="fake"),patch("station.invoke",return_value=(True,"交付",{},"small")) as cli:
            b=self.op("intent",id=a["id"],confirm=True,model="small",effort="low",provider="codex")
            self.assertEqual(b["intent"],"交付")
            self.assertEqual(cli.call_args.args[2],"意图识别")

    def test_offline_handoff(self):
        with patch("advisor.subprocess.run",side_effect=AssertionError),patch("station.invoke",side_effect=AssertionError):
            a=self.op("archive",action="save",kind="对话",prompt="结构检查",source="ChatGPT Web")
            self.assertTrue(self.op("archive")["rows"][0]["pending"])
            b=self.op("archive",action="fill",id=a["id"],response="样本不足")
            with self.assertRaises(ValueError):self.op("archive",action="fill",id=a["id"],response="覆盖")
            c=self.op("archive",action="save",kind="对话",id=b["id"],prompt="复核",source="豆包",response="待核")
            self.assertEqual(c["version"],2)
            self.assertEqual(self.op("archive",query="样本不足")["rows"][0]["id"],a["id"])
            export=Path(self.op("archive",action="export",id=c["id"])["path"]).read_text()
            self.assertIn("豆包",export);self.assertIn("样本不足",export)
    def test_agent_version(self):
        a=self.op("archive",action="save",kind="助手",prompt="要求一",source="TRAE")
        b=self.op("archive",action="save",kind="助手",id=a["id"],prompt="要求二",source="TRAE")
        self.assertEqual(b["version"],2)
        c=self.op("archive",action="save",kind="对话",agent=a["id"],source="FileDesk",prompt="执行")
        self.assertEqual(c["agentName"],"要求一")
        with self.assertRaises(ValueError):self.op("archive",action="save",kind="对话",id=b["id"],source="其他",prompt="混写")
    def test_native_archive(self):
        with patch("services.deepseek",return_value=(True,"档案回答",{},"mock")):
            a=self.chat("原生归档")
            b=self.chat("请精简",previous=a["id"])
        self.assertEqual(self.op("archive",query="档案回答")["rows"][0]["source"],"FileDesk · DeepSeek")
        self.assertEqual(self.op("archive",action="open",id=b["id"])["count"],2)
        self.assertNotIn("temporary-test-credential",str(self.op("archive",action="open",id=a["id"])))
    def test_pods_offline(self):
        raw="NAMESPACE NAME READY STATUS RESTARTS AGE\ndemo api 0/1 Running 0 2h\ndemo slow 1/1 Running 2 (1m ago) 1h\ndemo worker 0/1 CrashLoopBackOff 8 4m\ndemo job 0/1 Completed 0 1h\nunknown"
        out=self.op("sre",kind="Pods",raw=raw)["report"]
        for term in ("关注 3 行","未解析 1 行","就绪探针","累计值","退出原因"):self.assertIn(term,out)
        self.assertNotIn("demo/job",out)
        with self.assertRaises(ValueError):self.op("sre",kind="Pods",raw="乱码")
    def test_disk_local(self):
        out=self.op("sre",kind="磁盘",raw="Filesystem Size Used Avail Use% Mounted on\n/dev/a 10G 9G 1G 90% /mnt/a b\n/dev/b 10G 8G 2G 80% /b\n/dev/c 10G 1G 9G 10% /c")["report"]
        self.assertIn("关注 2 行",out);self.assertIn("优先检查 · /mnt/a b",out)
        self.assertFalse(self.op("archive")["rows"])

    def test_weekly_pasted_mail_and_model(self):
        a=self.op("ask",text="针对本周项目写一个周报")
        b=self.op("ask",text="1. 现场完成两轮联调。对方说报告请以邮件方式发给我们。",previous=a["id"])
        self.assertEqual(b["intent"],"交付")
        packet=self.op("prepare",id=b["id"],weeklyDraft=True,extra="还需补采日志")
        self.assertIn("还需补采日志",packet["goal"])
        with patch("station.binary",return_value="fake"),patch("station.invoke",return_value=(True,"本周完成两轮",{},"small")) as model:
            out=self.gpt(packet["goal"],weeklyDraft=True,previous=b["id"])
            msg=model.call_args.args[5]
            for w in ("本周项目","完成两轮联调","还需补采日志","不外发"):self.assertIn(w,msg)
            self.assertEqual(out["thread"],a["thread"])
            self.assertEqual(out["chat"][-1]["reply"],"本周完成两轮")
    def test_weekly_action_remains_separate(self):
        a=self.op("ask",text="给项目写周报")
        b=self.op("ask",text="请你直接发给客户",previous=a["id"])
        self.assertEqual(b["intent"],"操作")
        with self.assertRaises(ValueError):self.op("prepare",id=b["id"])
        self.assertIn("不外发",self.op("prepare",id=b["id"],weeklyDraft=True)["goal"])
    def test_weekly_resume(self):
        a=self.op("ask",text="本周周报")
        with self.d.db:self.d.put("resume_report",a["id"])
        self.assertEqual(self.op("resumeReport")["id"],a["id"])
        self.assertEqual(self.op("resumeReport"),{})
