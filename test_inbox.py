import json,os,tempfile,unittest
from pathlib import Path
from unittest.mock import patch
import inbox
from engine import Desk

class MailTests(unittest.TestCase):
    def setUp(self):
        t=tempfile.TemporaryDirectory();self.addCleanup(t.cleanup)
        h=Path(t.name).resolve()
        self.docs=h/"Documents";self.docs.mkdir()
        self.wx=h/"Library/Containers/com.tencent.xinWeChat/Data/Documents/xwechat_files/test/msg/file"
        self.wx.mkdir(parents=True)
        self.d=Desk(h/".filedesk",h);self.addCleanup(self.d.db.close)
        self.auth=json.dumps(dict(ilink_bot_id="bot",ilink_user_id="owner",base=inbox.ORIGIN,bot_token="not-a-real-token"))
    def batch(self,msgs,cursor="next"):
        with patch("inbox.call",return_value=dict(msgs=msgs,get_updates_buf=cursor)):
            return inbox.pull(self.d,{"_credential":self.auth})
    def msg(self,n):
        return dict(message_type=1,message_id=n,from_user_id="owner",to_user_id="bot",item_list=[dict(type=1,text_item={"text":"周四前核实材料，确认交付。"})])
    def test_small_cross_folder(self):
        (self.docs/"a.pdf").write_bytes(b"abcd")
        (self.docs/"b.pdf").write_bytes(b"abcf")
        (self.wx/"b.pdf").write_bytes(b"abcd")
        (self.wx/"zero.txt").touch()
        self.d.scan()
        self.d.execute({"op":"wechat"})
        self.assertEqual(self.d.stats()["wxDup"],1)
        a=self.d.search({"mode":"wx","onlyDup":True})["rows"][0]
        self.assertEqual((a["copies"],a["dupState"],a["differentNamesake"]),(1,"duplicate",True))
        self.assertEqual(self.d.copies(a)["others"][0]["source"],"文稿")
        self.assertEqual(self.d.search({"text":"zero"})["rows"][0]["dupState"],"empty")
        (self.wx/"b.pdf").write_bytes(b"abcd1")
        self.d.execute({"op":"wechat"})
        self.assertEqual(self.d.stats()["wxDup"],0)
    def test_pending_and_hardlink(self):
        a=self.docs/"a.txt";a.write_text("cat")
        os.link(a,self.docs/"alias.txt")
        self.d.scan()
        self.assertEqual(self.d.search({})["rows"][0]["dupState"],"linked")
        (self.docs/"other.txt").write_text("dog")
        self.d.scan()
        self.assertTrue(all(r["dupState"]=="pending" for r in self.d.search({})["rows"]))
        self.d.hashes()
        self.assertEqual(self.d.search({"onlyDup":True})["total"],0)
        (self.docs/"other.txt").write_text("cat")
        self.d.execute({"op":"refresh"})
        a=self.d.search({"text":"other"})["rows"][0]
        self.assertEqual((a["copies"],len(self.d.copies(a)["others"])),(1,1))
    def test_incoming(self):
        a=self.msg(5)
        msgs=[a,a,dict(a,message_id=6,message_type=2),dict(a,group_id="private"),dict(a,from_user_id="other"),dict(a,item_list=[dict(type=2)]),dict(a,to_user_id="elsewhere")]
        b=self.batch(msgs)
        self.assertEqual(b["skipped"],5)
        self.assertNotIn("not-a-real-token",json.dumps(b))
        self.assertEqual(inbox.ingest(self.d,{"batch":b})["added"],1)
        with self.assertRaises(ValueError):inbox.ingest(self.d,{"batch":b})
        self.assertEqual(inbox.ingest(self.d,{"batch":self.batch([a])})["added"],0)
        self.assertEqual(self.d.search({"mode":"notes","text":"核实材料"})["total"],1)
        self.assertEqual(inbox.ingest(self.d,{"batch":self.batch([self.msg(6)])})["added"],1)
        self.assertEqual(self.d.stats()["dupGroups"],1)
    def test_validation(self):
        for base in ("http://ilinkai.weixin.qq.com","https://ilinkai.weixin.qq.com.attacker.example","https://ilinkai.weixin.qq.com@other.example"):
            with self.assertRaises(ValueError):inbox.checked_origin(base)
        with self.assertRaises(ValueError):inbox.call(inbox.ORIGIN,"sendmessage")
        with patch("inbox.call",return_value={"status":"scaned_but_redirect","redirect_host":"fake.example"}):
            with self.assertRaises(ValueError):inbox.bind({"op":"wx.status","qr":"sample"})
        with patch("inbox.call",return_value={"status":"need_verifycode"}):
            self.assertEqual(inbox.bind({"op":"wx.status","qr":"sample"})["state"],"pin")
        with patch("inbox.subprocess.run") as proc:
            proc.return_value.stdout=b'{"ret":0}\n200';proc.return_value.returncode=0
            inbox.pull(self.d,{"_credential":self.auth})
            self.assertNotIn("not-a-real-token",str(proc.call_args.args))
            self.assertIn(b"FileDesk/2.1",proc.call_args.kwargs['input'])
