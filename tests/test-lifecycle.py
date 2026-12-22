#!/usr/bin/env python3
"""Test server and Terminal lifecycle with an isolated loopback HTTP server."""
import hashlib
import os
from pathlib import Path
import signal
import socket
import subprocess
import tempfile
import time
import urllib.request

ROOT = Path(__file__).resolve().parent.parent
CLI = ROOT / "bin/locopus"
WORK = ROOT / ".work"
WORK.mkdir(exist_ok=True)


def eventually(predicate, message):
    deadline = time.monotonic() + 8
    while time.monotonic() < deadline:
        if predicate():
            return
        time.sleep(0.05)
    raise AssertionError(message)


class Fixture:
    def __init__(self, base):
        self.base = base
        self.home = base / "home"
        self.data = base / "runtime"
        self.commands = base / "bin"
        for directory in (self.home, self.data, self.commands):
            directory.mkdir()
        self.logs = base / "logs"
        self.process_log = base / "process.log"
        self.lock = self.data / "start.lock"
        self.project = base / "Project (fixture)"
        self.project.mkdir()
        self.model = base / "model.gguf"
        self.model.write_bytes(b"GGUF")
        with socket.socket() as sock:
            sock.bind(("127.0.0.1", 0))
            self.port = sock.getsockname()[1]
        self.env = dict(
            HOME=str(self.home), CFFIXED_USER_HOME=str(self.home), TMPDIR=str(base),
            PATH="/usr/bin:/bin:/usr/sbin:/sbin",
            QWEN4_TEST_PATH=f"{self.commands}:/usr/bin:/bin:/usr/sbin:/sbin",
            QWEN4_HOME=str(self.data), QWEN4_LOG_DIR=str(self.logs), PYTHONDONTWRITEBYTECODE="1",
            QWEN4_TEST_ARCH="arm64", QWEN4_TEST_CHIP="Apple M4", QWEN4_TEST_MEM_GB="32",
        )
        (self.data / "config.env").write_text(
            f'QWEN4_ENGINE="llama"\nQWEN4_MODEL_PATH="{self.model}"\n'
            f'QWEN4_PORT="{self.port}"\nQWEN4_AUTOSTOP_MINUTES="0"\n'
            'QWEN4_API_KEY="fixture"\nQWEN4_START_TIMEOUT="8"\n'
        )
        self.stub("curl", """#!/bin/bash
if [ -f "$HOME/hold-state" ]; then touch "$HOME/reached"; sleep 1; fi
exec /usr/bin/curl "$@"
""")
        self.stub("llama-server", """#!/usr/bin/python3 -B
import http.server, os, signal, sys
if '--version' in sys.argv:
    print('version: 1.0')
    raise SystemExit(0)
host = sys.argv[sys.argv.index('--host') + 1]
port = int(sys.argv[sys.argv.index('--port') + 1])
assert host == '127.0.0.1'
signal.signal(signal.SIGINT, signal.SIG_DFL)
class Handler(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        if self.path == '/fixture-log':
            block = b'Log rotation fixture ' * 3000 + b'\\n'
            for _ in range(350):
                os.write(1, block)
        self.send_response(200)
        self.end_headers()
        self.wfile.write(b'{}')
here = os.path.dirname(os.path.abspath(__file__))
if os.path.exists(here + '/stubborn'):
    # A helper that ignores TERM and starts one of its own, under names Locopus does not know.
    import subprocess
    subprocess.Popen(['/bin/bash', '-c', 'trap "" TERM; sleep 300 & echo $$ $! > "$0"; while :; do sleep 1; done', here + '/helpers'])
http.server.HTTPServer((host, port), Handler).serve_forever()
""")
        self.stub("claude", """#!/bin/bash
printf '%s\\n' "$PWD" > "$HOME/launched"
[ ! -e "$HOME/hold-session" ] || exec sleep 2
""")
        self.stub("open", """#!/bin/bash
[ "$1" = -a ] && [ "$2" = Terminal ] && printf '%s' "$3" > "$HOME/command"
""")

    def stub(self, name, content):
        path = self.commands / name
        path.write_text(content)
        path.chmod(0o700)

    def spawn(self, *args):
        with self.process_log.open("ab") as output:
            return subprocess.Popen(
                args, cwd=self.project, env=self.env, stdin=subprocess.DEVNULL,
                stdout=output, stderr=output,
            )

    def cli(self, *args, expected=0):
        process = self.spawn(CLI, *args)
        result = process.wait(timeout=20)
        assert result == expected, f"{args} exited {result}, expected {expected}\n{self.process_log.read_text()}"

    def listening(self):
        with socket.socket() as sock:
            sock.settimeout(0.1)
            return sock.connect_ex(("127.0.0.1", self.port)) == 0

    def stop(self):
        self.cli("stop")
        eventually(lambda: not self.listening(), "server listener survived stop")

    def lock_tests(self):
        hold = self.home / "hold-state"
        reached = self.home / "reached"
        for signum in (signal.SIGINT, signal.SIGTERM):
            hold.touch()
            reached.unlink(missing_ok=True)
            process = self.spawn(CLI, "start")
            try:
                eventually(reached.exists, "start did not reach the readiness probe")
                assert (self.lock / "pid").read_text().strip() == str(process.pid)
                process.send_signal(signum)
                assert process.wait(timeout=8) != 0
                assert not self.lock.exists(), f"{signum.name} left the start lock behind"
            finally:
                if process.poll() is None:
                    process.kill()
                    process.wait()
                hold.unlink(missing_ok=True)
        owner = subprocess.Popen(["/usr/bin/true"])
        owner.wait()
        self.lock.mkdir()
        (self.lock / "pid").write_text(str(owner.pid))
        copy = self.data / "omlx" / "draft-old"
        copy.mkdir(parents=True)
        other = self.data / "omlx" / ("0" * 64)
        other.mkdir()
        same = self.data / "omlx" / hashlib.sha256(str(self.model).encode()).hexdigest()
        same.mkdir()
        self.cli("start", "--wait")
        assert not copy.exists(), "the unused draft copy for oMLX stayed"
        assert not other.exists() and same.exists(), "oMLX caches: only the selected model keeps its own"
        assert self.listening() and not self.lock.exists()
        first = (self.data / "splash.pid").read_text()
        self.cli("start", "--wait")
        assert first == (self.data / "splash.pid").read_text()
        self.cli("restart", "--wait")
        assert self.listening() and not self.lock.exists()
        assert first != (self.data / "splash.pid").read_text()
        print("OK: start releases its lock on INT and TERM and recovers a dead owner before restart")

    def signal_tests(self):
        for file, signum in (("splash.pid", signal.SIGINT),
                             ("splash.wrapper", signal.SIGTERM),
                             ("splash.wrapper", signal.SIGINT)):
            self.cli("start", "--wait")
            assert self.listening()
            pid = int((self.data / file).read_text())
            process = subprocess.check_output(["/bin/ps", "-ww", "-p", str(pid), "-o", "command="], text=True)
            assert str(self.base) in process and ("llama-server" in process or "serve-wrapper.sh" in process)
            os.kill(pid, signum)
            eventually(lambda: not self.listening(), f"{file} did not stop on {signum.name}")
            eventually(lambda: not (self.data / "splash.pid").exists(), "server PID file survived the signal")
            eventually(lambda: not (self.data / "splash.wrapper").exists(), "wrapper PID file survived the signal")
        print("OK: engine and wrapper signals close the loopback listener and clear runtime files")

    def session_tests(self):
        self.cli("open", str(self.project))
        command = Path((self.home / "command").read_text())
        process = self.spawn("/bin/bash", command)
        assert process.wait(timeout=15) == 0
        assert (self.home / "launched").read_text().strip() == str(self.project)
        assert not command.exists(), "the normal CLI session left its command file behind"
        assert not command.parent.exists(), "the CLI session left an empty sessions directory behind"

        launched = self.home / "launched"
        launched.unlink()
        (self.home / "hold-session").touch()
        self.cli("open-session", str(self.project), "120K", "inherit", "reuse")
        command = Path((self.home / "command").read_text())
        process = self.spawn("/bin/bash", command)
        eventually(launched.exists, "Claude fixture did not start")
        assert (self.data / "clients" / str(process.pid)).exists()
        process.send_signal(signal.SIGTERM)
        assert process.wait(timeout=8) == 0
        assert not (self.data / "clients" / str(process.pid)).exists()
        assert not command.exists() and not command.parent.exists()

        self.cli("open", str(self.project))
        command = Path((self.home / "command").read_text())
        assert command.exists()
        wrapper = int((self.data / "splash.wrapper").read_text())
        engine = int((self.data / "splash.pid").read_text())
        self.stop()
        assert not command.exists() and not command.parent.exists()
        for pid in (engine, wrapper):
            eventually(lambda: subprocess.run(
                ["/bin/ps", "-p", str(pid)], stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL).returncode != 0, "stop left a live or zombie process")
        print("OK: Terminal launch, session TERM and stop leave no command files, listener or processes")

    def helper_test(self):
        (self.commands / "stubborn").touch()
        self.cli("start", "--wait")
        helpers = self.commands / "helpers"
        eventually(lambda: helpers.exists() and len(helpers.read_text().split()) == 2, "the helpers did not start")
        started = time.monotonic()
        self.stop()
        assert time.monotonic() - started < 10
        for pid in helpers.read_text().split():
            state = subprocess.run(["/bin/ps", "-p", pid, "-o", "stat="], capture_output=True, text=True).stdout.strip()
            assert state in ("", "Z"), f"helper {pid} survived stop: {state}"
        (self.commands / "stubborn").unlink()
        print("OK: stop closes helpers of the engine that ignore TERM, whatever their name")

    def live_log_test(self):
        self.cli("start", "--wait")
        with urllib.request.urlopen(f"http://127.0.0.1:{self.port}/fixture-log", timeout=10) as reply:
            assert reply.status == 200
        log = self.logs / "server.log"
        previous = self.logs / "server.log.1"
        eventually(previous.exists, "server log did not rotate while the listener was active")
        assert self.listening()
        for candidate in (log, previous):
            assert 0 < candidate.stat().st_size <= 20 * 1024 * 1024
            assert candidate.stat().st_mode & 0o777 == 0o600
        print("OK: server log rotates while a local engine is still listening")


def main():
    # A background shell job starts with Ctrl+C ignored, and the programs under test would inherit that.
    signal.signal(signal.SIGINT, signal.default_int_handler)
    base = Path(tempfile.mkdtemp(prefix="lifecycle-", dir=WORK))
    fixture = Fixture(base)
    try:
        fixture.lock_tests()
        fixture.signal_tests()
        fixture.session_tests()
        fixture.helper_test()
        fixture.live_log_test()
    finally:
        fixture.stop()


if __name__ == "__main__":
    main()
