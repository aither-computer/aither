"""Run every command and service of aither without a network, and fail if
anything tries to reach one. Linux only, needs `unshare` and `ip`:

    cargo build -p aither
    python3 crates/aither/tests/offline.py target/debug/aither

The script starts itself again in new user, mount and network namespaces. The
only ways out of those are loopback and a TUN device that holds the default
routes. No packet leaves the machine: this script reads each one that the
kernel sends there. So it sees an attempt even if the program ignores the
error. DNS goes the same way, because `resolv.conf` names a server outside.

Each run first makes attempts of its own, also from inside a notebook, and
fails if it does not see them. It also fails if `aither --help` has a command
that the script does not run.

It does not see an attempt that a service would make later than the few
seconds that it runs here, or one that a daemon outside makes for the program
through a Unix socket. It hides the sockets of the usual resolvers.
"""

import contextlib
import fcntl
import html.parser
import http.client
import ipaddress
import json
import os
import re
import shutil
import socket
import struct
import subprocess
import sys
import tempfile
import threading
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
FLOWERS = "5.1,3.5,1.4,0.2\n6.7,3.0,5.2,2.3\n"
# Addresses for documentation (RFC 5737, RFC 3849): nobody has them.
SERVER, SERVER6, RESOLVER = "192.0.2.1", "2001:db8::1", "192.0.2.53"
RESOLVER_SOCKETS = ["/run/nscd", "/run/systemd/resolve", "/run/avahi-daemon", "/run/dbus"]


def fail(message):
    sys.exit(f"offline: FAILED: {message}")


class Outside:
    """The network beyond loopback: a list of the packets sent to it."""

    def __init__(self):
        subprocess.run(["ip", "link", "set", "lo", "up"], check=True)
        self.tun = os.open("/dev/net/tun", os.O_RDWR)
        # TUNSETIFF with IFF_TUN | IFF_NO_PI: bare IP packets.
        fcntl.ioctl(self.tun, 0x400454CA, struct.pack("16sH22x", b"outside", 0x1001))
        for command in [
            "link set outside addrgenmode none",
            "address add 10.9.9.1/24 dev outside",
            "link set outside up",
            "route add default dev outside",
        ]:
            subprocess.run(["ip", *command.split()], check=True)
        self.ipv6 = Path("/proc/net/if_inet6").exists()
        if self.ipv6:
            for command in [
                "address add fd09::1/64 dev outside nodad",
                "route add default dev outside",
            ]:
                subprocess.run(["ip", "-6", *command.split()], check=True)
        self.packets = []
        threading.Thread(target=self.read, daemon=True).start()

    def read(self):
        while True:
            packet = os.read(self.tun, 65536)
            if packet[0] >> 4 == 4:
                protocol, target = packet[9], packet[16:20]
                payload = packet[(packet[0] & 15) * 4 :]
            else:
                protocol, target = packet[6], packet[24:40]
                payload = packet[40:]
                # The kernel's own neighbour and multicast messages.
                if protocol in (0, 58):
                    continue
            name = {6: "TCP", 17: "UDP"}.get(protocol, f"protocol {protocol}")
            port = struct.unpack("!H", payload[2:4])[0] if protocol in (6, 17) else 0
            self.packets.append(f"{name} {ipaddress.ip_address(target)} port {port}")

    def take(self):
        """The attempts since the last call."""
        time.sleep(0.2)
        packets, self.packets = self.packets, []
        return sorted(set(packets))


def hide_resolvers():
    """Let no daemon outside the namespace resolve a name for us."""
    target = Path("/etc/resolv.conf").resolve()
    for directory in RESOLVER_SOCKETS:
        if os.path.isdir(directory):
            subprocess.run(["mount", "-t", "tmpfs", "tmpfs", directory], check=True)
    text = f"nameserver {RESOLVER}\noptions timeout:1 attempts:1\n"
    if not target.exists():  # It was in one of the directories.
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_text(text)
        return
    with tempfile.NamedTemporaryFile("w", suffix=".conf", delete=False) as file:
        file.write(text)
    subprocess.run(["mount", "--bind", file.name, target], check=True)
    os.unlink(file.name)


def attempts(outside):
    """Reach for the network in each way, ignoring errors as a program might."""

    def connect(family, address):
        with socket.socket(family, socket.SOCK_STREAM) as s:
            s.settimeout(0.2)
            s.connect((address, 443))

    def datagram():
        with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as s:
            s.sendto(b"hello", (SERVER, 9))

    yield f"TCP {SERVER} port 443", lambda: connect(socket.AF_INET, SERVER)
    yield f"UDP {SERVER} port 9", datagram
    yield (
        f"UDP {RESOLVER} port 53",
        lambda: subprocess.run(
            [sys.executable, "-c", "import socket; socket.getaddrinfo('aither.example', 443)"],
            stderr=subprocess.DEVNULL,
        ),
    )
    if outside.ipv6:
        yield f"TCP {SERVER6} port 443", lambda: connect(socket.AF_INET6, SERVER6)


def prove_that_attempts_are_seen(outside):
    if quiet := outside.take():
        fail(f"packets before the check began: {quiet}")
    for expected, attempt in attempts(outside):
        # Nothing answers, so the attempt fails. Only its packet matters.
        with contextlib.suppress(OSError):
            attempt()
        if expected not in (seen := outside.take()):
            fail(f"the check is blind: it did not see {expected}, only {seen}")
        print(f"offline: sees {expected}")


class Page(html.parser.HTMLParser):
    """Collects whatever could make a browser load something from elsewhere."""

    LINKS = "src srcset href xlink:href action formaction data poster background ping manifest"
    ABSOLUTE = re.compile(r"\s*(//|\\|[a-z][a-z0-9+.-]*:)", re.I)
    REMOTE = r"(?:https?|wss?|ftp):\\?/\\?/|[\"'`(]\s*//\w"
    IN_STYLE = re.compile(REMOTE + r"|@import|url\(", re.I)
    IN_SCRIPT = re.compile(REMOTE + r"|\bimport\b", re.I)

    def __init__(self, text):
        super().__init__()
        self.found, self.rule = [], None
        self.feed(text)
        self.close()

    def handle_starttag(self, tag, attrs):
        attrs = {name: value or "" for name, value in attrs}
        # The notebook's own cells are data and can hold any text.
        code = tag == "script" and "json" not in attrs.get("type", "")
        self.rule = self.IN_STYLE if tag == "style" else self.IN_SCRIPT if code else None
        if tag in ("base", "iframe", "object", "embed") or "http-equiv" in attrs:
            self.found.append(f"<{tag}>")
        for name, value in attrs.items():
            if name in self.LINKS.split() and self.ABSOLUTE.match(value):
                self.found.append(f"<{tag} {name}={value!r}>")
            elif name == "style" and self.IN_STYLE.search(value):
                self.found.append(f"<{tag} style={value!r}>")

    def handle_endtag(self, tag):
        self.rule = None

    def handle_data(self, data):
        if self.rule and (match := self.rule.search(data)):
            self.found.append(f"{data[match.start():][:60]!r} in a script or style")


def check_page(name, headers, text):
    if found := Page(text).found:
        fail(f"{name} loads from outside: {found}")
    # The second line of defence: the browser refuses any other source.
    policy = headers.get("content-security-policy") or ""
    rules = dict(rule.strip().split(" ", 1) for rule in policy.split(";") if rule.strip())
    if rules.get("default-src") != "'none'":
        fail(f"{name} has no content security policy with default-src 'none'")
    allowed = re.compile(r"'(none|self|unsafe-inline|nonce-[0-9a-f]+)'")
    for rule, sources in rules.items():
        if not all(allowed.fullmatch(source) for source in sources.split()):
            fail(f"{name} allows {rule} {sources}")


def prove_that_pages_are_checked():
    for text in [
        '<img src="https://cdn.example/a.png">',
        "<script src=//cdn.example/a.js></script>",
        "<link rel=stylesheet href='HTTP://cdn.example/a.css'>",
        "<style>@import 'a.css'</style>",
        "<style>b { background: url(//cdn.example/a.png) }</style>",
        "<script>fetch('https://cdn.example')</script>",
        "<script>new Image().src = '//cdn.example/a.gif'</script>",
        "<script type=module>import x from './a.js'</script>",
        "<p style='background: url(a.png)'>",
        "<meta http-equiv=refresh content='0;url=https://cdn.example'>",
        "<iframe srcdoc=''></iframe>",
    ]:
        if not Page(text).found:
            fail(f"the page check is blind to {text}")
    harmless = "<a href='/notebook/?token=1'>x</a><script>f(1) // https is a word</script>"
    if found := Page(harmless).found:
        fail(f"the page check objects to {found}")


class Service:
    running = []

    def __init__(self, command):
        self.process = subprocess.Popen(command, stderr=subprocess.PIPE, text=True)
        self.running.append(self.process)
        line = self.process.stderr.readline()
        match = re.match(r"http://(127\.0\.0\.1:\d+)(\S*)", line)
        if not match:
            fail(f"{command} did not start: {line}{self.process.stderr.read()}")
        self.address, self.path = match.groups()

    def request(self, method, path, body=None, headers={}, status=200):
        connection = http.client.HTTPConnection(self.address, timeout=60)
        connection.request(method, path, body, headers)
        response = connection.getresponse()
        text = response.read().decode()
        if response.status != status:
            fail(f"{method} {path} gave {response.status}: {text}")
        return response.headers, text

    def stop(self):
        self.process.terminate()
        self.process.wait(timeout=20)


class Check:
    def __init__(self, exe, outside, folder):
        self.exe, self.outside, self.folder = exe, outside, folder
        self.covered = set()

    def step(self, name):
        """Finish a step: nothing may have left since the last one."""
        self.covered.add(name)
        if packets := self.outside.take():
            fail(f"`aither {name}` tried to reach {packets}")
        print(f"offline: ok: aither {name}")

    def call(self, *args, stdin=""):
        result = subprocess.run(
            [self.exe, *args], cwd=self.folder, input=stdin, text=True, capture_output=True
        )
        if result.returncode:
            fail(f"aither {' '.join(args)}: {result.stderr}")
        return result.stdout

    def command(self, name, *args, stdin=""):
        output = json.loads(self.call(*name.split(), *args, stdin=stdin))
        self.step(name)
        return output

    def commands(self, *parents):
        """Every command in the help text, with `help` itself."""
        text = self.call(*parents, "--help")
        if "Commands:\n" not in text:
            return {" ".join(parents)}
        names = re.findall(r"^  ([a-z][\w-]*)", text.split("Commands:\n")[1].split("\n\n")[0], re.M)
        if len(names) < 2:
            fail(f"cannot read the commands in: {text}")
        found = set()
        for name in names:
            found |= {"help"} if name == "help" else self.commands(*parents, name)
        return found

    def run(self):
        for args in [["help"], ["--version"], []]:
            self.call(*args)
        self.step("help")

        summary = self.command("run", "iris.csv")
        if summary["accuracy"] != 1.0:
            fail(f"Iris accuracy {summary['accuracy']}")
        if self.command("verify", "iris.csv")["outcome"] != "identical":
            fail("the run did not repeat")
        self.command("model register", "iris")
        self.command("model promote", "iris", "1", "production")
        self.command("model list")
        self.command("model show", "iris")
        answer = self.command("predict", "--model", "iris", stdin=FLOWERS)

        # iris.parquet has the rows of examples/iris.csv, written with Arrow.
        count = "SELECT count(DISTINCT target) AS species, count(*) AS rows FROM iris"
        for name in ["iris.csv", "iris.parquet"]:
            rows = self.command("sql", count, name, "--format", "json")
            if rows != {"species": 3, "rows": 150}:
                fail(f"aither sql on {name} gave {rows}")

        serve = Service(self.at("serve", "--model", "iris", "--run", summary["run"]))
        for path in ["/predict", "/models/iris/predict"]:
            _, text = serve.request("POST", path, FLOWERS)
            if json.loads(text) != answer:
                fail(f"{path} gave {text}")
        for path in ["/", "/health", "/models", "/models/iris", "/metrics"]:
            serve.request("GET", path)
        self.step("serve")

        console = Service(self.at("console", "--facts", "facts.csv"))
        console.request("GET", "/health")
        for path in ["/", console.path]:
            check_page(f"the console at {path[:8]}", *console.request("GET", path))
        self.step("console")

        notebook = Service(self.at("notebook", "iris.py"))
        headers, page = notebook.request("GET", notebook.path)
        check_page("the notebook", headers, page)
        token = notebook.path.split("token=")[1]
        write = {
            "origin": f"http://{notebook.address}",
            "x-csrf-token": re.search(r'data-csrf="(\w+)"', page)[1],
        }

        def run_cells(source):
            _, text = notebook.request("POST", f"/run?token={token}", source, write)
            reports = json.loads(text)
            if not reports or not all(report["ok"] for report in reports):
                fail(f"the notebook: {text}")
            return reports

        # This runs `aither run` and `aither predict` in turn.
        run_cells((self.folder / "iris.py").read_text())
        self.step("notebook")

        # A process that a service starts is watched too.
        run_cells(
            "import socket\n"
            "try:\n"
            f"    socket.create_connection(({SERVER!r}, 443), timeout=0.2)\n"
            "except OSError:\n"
            "    pass\n"
        )
        if f"TCP {SERVER} port 443" not in (seen := self.outside.take()):
            fail(f"the check is blind: it did not see the attempt of a notebook, only {seen}")
        print("offline: sees an attempt from inside a notebook")

        # A service might wait a little before it reports home.
        time.sleep(3)
        for service in [serve, console, notebook]:
            service.stop()
        if packets := self.outside.take():
            fail(f"an idle or stopping service tried to reach {packets}")
        if missing := self.commands() - self.covered:
            fail(f"this script does not run: {sorted(missing)}")

    def at(self, name, *args):
        os.chdir(self.folder)
        return [self.exe, name, "--port", "0", *args]


def main():
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    exe = Path(sys.argv[1]).resolve(strict=True)
    if "AITHER_OFFLINE" not in os.environ:
        command = ["unshare", "--map-root-user", "--net", "--mount"]
        if subprocess.run([*command, "true"]).returncode:
            fail(
                "cannot make a network namespace. On Ubuntu, run "
                "sudo sysctl -w kernel.apparmor_restrict_unprivileged_userns=0"
            )
        os.environ["AITHER_OFFLINE"] = "1"
        os.execvp(command[0], [*command, sys.executable, __file__, str(exe)])

    outside = Outside()
    hide_resolvers()
    prove_that_attempts_are_seen(outside)
    prove_that_pages_are_checked()
    with tempfile.TemporaryDirectory() as folder:
        folder = Path(folder)
        for file in ["examples/iris.csv", "examples/iris.py", "crates/aither/tests/iris.parquet"]:
            shutil.copy(ROOT / file, folder)
        (folder / "facts.csv").write_text(
            "cluster,Pines,local,stable,2026-12-22\n"
            "machine,main,pines-main,main,100.64.0.1\n"
            "link,Notebook,/notebook/,Shared workspace\n"
            "package,aither,0.1.0\n"
        )
        try:
            Check(str(exe), outside, folder).run()
        finally:
            os.chdir("/")
            for process in Service.running:
                process.kill()
    print("offline: every command works, and nothing tried to reach the network")


main()
