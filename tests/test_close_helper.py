"""close-remote-tab.ps1 -ExitWhenIdle(스스로 닫는 도우미) — claude 를 «직접» 죽이지 않고 끝내는가.

2026-12-24 실측(claude 2.1.357 · 2.1.358): claude 프로세스를 직접 죽이면 그 세션은 claude.ai/code 목록에 남는다. 브리지 호스트
(pty_host.py)를 끄면 claude 가 콘솔 닫힘을 받고 1.4~1.7초 안에 스스로 끝나며 목록에서 빠진다. 예약(CronCreate)이나 배경 명령이 남은
세션은 `/exit` 에 «Exit and stop tasks?» 확인 창(waitingFor «dialog open»)을 띄우고 답을 기다린다 — 1.7.1 은 30초 뒤 claude 를 직접 죽였다.

가짜 세션으로 잰다: 가짜 pty_host.py 가 상태 파일을 쓰고 inbox 를 읽으며, 그 자식(가짜 claude)은 호스트가 죽으면(stdin EOF) «스스로 끝냄»
표식을 남기고 끝난다. 직접 죽으면 표식이 없다. 실제 claude 가 정말 그렇게 끝나는지는 이 판이 아니라 위 실측이 잰 것이다.
"""
import json
import os
import shutil
import subprocess
import sys
import tempfile
import threading
import time
import unittest

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SCRIPT = os.path.join(REPO, "plugins", "remote-tabs", "scripts", "close-remote-tab.ps1")

FAKE_CLAUDE = r'''
import sys, time
mark, stubborn = sys.argv[1], sys.argv[2] == "stubborn"
word = sys.stdin.readline().strip()     # "exit" = /exit 로 끝냄 · "" = 호스트가 죽음(EOF)
if stubborn:
    time.sleep(120)
open(mark, "w").write(word or "host-closed")
'''

# argv: inbox · 작업 폴더 · 시작 상태 · /exit 에 어떻게 답하나(quit|dialog|stubborn)
FAKE_HOST = r'''
import json, os, subprocess, sys, time
inbox, tmp, status, on_exit = sys.argv[1:5]
c = subprocess.Popen([sys.executable, os.path.join(tmp, "fake_claude.py"), os.path.join(tmp, "ended"), on_exit],
                     stdin=subprocess.PIPE, text=True)
def state(**kw):
    p = os.path.join(tmp, "sessions", "%d.json" % c.pid)
    open(p + ".tmp", "w").write(json.dumps(kw)); os.replace(p + ".tmp", p)
state(status=status)
open(os.path.join(tmp, "pid.tmp"), "w").write(str(c.pid)); os.replace(os.path.join(tmp, "pid.tmp"), os.path.join(tmp, "pid"))
t0 = time.time(); seen = False
while c.poll() is None:
    if status == "busy" and time.time() - t0 > 4:
        status = "idle"; state(status=status)
    if not seen and "/exit\n" in open(inbox).read():
        seen = True
        open(os.path.join(tmp, "status-at-exit"), "w").write(status)
        if on_exit == "quit":
            c.stdin.write("exit\n"); c.stdin.flush()
        else:
            state(status="waiting", waitingFor="dialog open")
    time.sleep(0.1)
'''

# 이름: (셸, 시작 상태, /exit 에 답하는 법, 도우미를 기다릴 상한 초)
CASES = {
    "idle_quit": ("powershell", "idle", "quit", 25),
    "busy_then_idle_quit": ("powershell", "busy", "quit", 25),
    "shell_quit": ("powershell", "shell", "quit", 25),
    "idle_dialog": ("powershell", "idle", "dialog", 45),
    "idle_dialog_pwsh": ("pwsh", "idle", "dialog", 45),
    "idle_stubborn": ("powershell", "idle", "stubborn", 60),
}


def read(path):
    try:
        with open(path) as f:
            return f.read()
    except FileNotFoundError:
        return None


def alive(pid):
    out = subprocess.run(["tasklist", "/FI", "PID eq %d" % pid, "/NH", "/FO", "CSV"], capture_output=True, text=True).stdout
    return '"%d"' % pid in out


def run_case(name):
    shell, status, on_exit, limit = CASES[name]
    tmp = tempfile.mkdtemp(prefix="close-helper-")
    host = pid = None
    try:
        os.mkdir(os.path.join(tmp, "sessions"))
        inbox = os.path.join(tmp, "claude-remote-test.inbox")
        for fn, body in (("fake_claude.py", FAKE_CLAUDE), ("pty_host.py", FAKE_HOST), (os.path.basename(inbox), "")):
            with open(os.path.join(tmp, fn), "w", encoding="utf-8") as f:
                f.write(body)
        host = subprocess.Popen([sys.executable, os.path.join(tmp, "pty_host.py"), inbox, tmp, status, on_exit])
        deadline = time.time() + 15
        while read(os.path.join(tmp, "pid")) is None:
            if time.time() > deadline:
                raise RuntimeError("가짜 호스트가 안 떴다")
            time.sleep(0.05)
        pid = int(read(os.path.join(tmp, "pid")))
        t0 = time.time()
        helper = subprocess.Popen([shell, "-NoProfile", "-ExecutionPolicy", "Bypass", "-File", SCRIPT, "-ExitWhenIdle",
                                   "-ClaudePid", str(pid), "-Inbox", inbox],
                                  env=dict(os.environ, CLAUDE_CONFIG_DIR=tmp),
                                  stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        try:
            out = helper.communicate(timeout=limit)[0]
        except subprocess.TimeoutExpired:
            helper.kill()
            out = helper.communicate()[0] + b"[helper timed out]"
        took = time.time() - t0
        time.sleep(0.5)
        return {"ended": read(os.path.join(tmp, "ended")), "alive": alive(pid), "took": took, "inbox": read(inbox),
                "status_at_exit": read(os.path.join(tmp, "status-at-exit")), "rc": helper.returncode, "out": out}
    finally:
        for p in (pid, host and host.pid):      # 가짜 claude 는 호스트가 먼저 죽으면 나무에서 떨어진다 — 따로 끈다
            if p:
                subprocess.run(["taskkill", "/PID", str(p), "/T", "/F"], capture_output=True)
        if host:
            host.wait()
        shutil.rmtree(tmp, True)


@unittest.skipUnless(os.name == "nt", "close-remote-tab.ps1 은 Windows 전용이다")
class CloseHelper(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.r = {}      # 도우미가 실제 시간을 기다리므로 모든 상황을 한꺼번에 돌린다
        cases = [n for n in CASES if shutil.which(CASES[n][0])]
        ts = [threading.Thread(target=lambda n=n: cls.r.__setitem__(n, run_case(n))) for n in cases]
        [t.start() for t in ts]
        [t.join() for t in ts]

    def got(self, name):
        if name not in self.r and not shutil.which(CASES[name][0]):
            self.skipTest(CASES[name][0] + " 이 없다")
        return self.r[name]

    def test_ch1_control_idle_session_leaves_by_exit(self):
        r = self.got("idle_quit")
        self.assertEqual((r["ended"], r["inbox"], r["rc"]), ("exit", "/exit\n", 0), r)

    def test_ch2_control_waits_for_the_turn_to_end(self):
        r = self.got("busy_then_idle_quit")
        self.assertEqual((r["ended"], r["status_at_exit"]), ("exit", "idle"), r)

    def test_ch3_background_command_counts_as_turn_over(self):
        # 상태 «shell» = 턴은 끝났고 배경 명령만 돈다. 1.7.1 은 idle 만 기다려 5분 뒤 직접 죽였다.
        r = self.got("shell_quit")
        self.assertEqual((r["ended"], r["status_at_exit"]), ("exit", "shell"), r)

    def test_ch4_exit_dialog_closes_the_host_not_claude(self):
        for name in ("idle_dialog", "idle_dialog_pwsh"):
            with self.subTest(name):
                r = self.got(name)
                self.assertEqual((r["ended"], r["alive"]), ("host-closed", False), r)
                self.assertEqual(r["inbox"], "/exit\n", "확인 창에 아무 키도 넣지 않는다")
                self.assertLess(r["took"], 20, "답할 사람이 없는 창을 30초 기다리지 않는다")

    def test_ch5_session_that_ignores_the_closed_host_is_killed(self):
        r = self.got("idle_stubborn")
        self.assertEqual((r["ended"], r["alive"], r["rc"]), (None, False, 0), r)


if __name__ == "__main__":
    unittest.main()
