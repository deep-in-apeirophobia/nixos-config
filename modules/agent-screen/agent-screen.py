#!/usr/bin/env python3
"""agent-screen: a private screen (a headless sway) per agent session.

  up | down | list | env            start, stop, list, print the shell variables
  run CMD...                        start an app on the screen, and leave it running
  exec CMD...                       run CMD on the screen in the foreground, with its output
  shot FILE                         screenshot to a PNG
  click X Y [left|right|middle] [COUNT]   move X Y   scroll X Y up|down [N]
  type TEXT | key NAME[+NAME...]    keyboard
  windows                           pid, app and position of each window
  view [NAME]                       watch a screen, by default the last one used (Ctrl+Alt+M to take over)
  real CMD...                       run CMD on the person's own desktop

The screen belongs to the agent session in the environment. It stops IDLE
seconds after its last use. It uses the NVIDIA card on the charger and the AMD one
on battery (AGENT_SCREEN_GPU=amd|nvidia to choose). There is no daemon: each screen is one systemd unit.
"""
import getpass, glob, json, os, re, secrets, shutil, socket, struct, subprocess, sys, threading, time

# Nix fills these in.
BIN = "@tools@/bin"
AGENT_NET = "@agentNet@"
BUS_CONF = "@busConf@"
SWAY_CONF = "@swayConf@"
RUN = f"/run/user/{os.getuid()}"
ROOT = f"{RUN}/agent-screens"
IDLE = int(os.environ.get("AGENT_SCREEN_IDLE", 1800))
SIZE = (1440, 900)
REAL = ["DISPLAY", "WAYLAND_DISPLAY", "HYPRLAND_INSTANCE_SIGNATURE", "HYPRLAND_CMD"]
GL = "/run/opengl-driver/share"
AMD = {  # Mesa only. Loading NVIDIA's EGL would wake the discrete GPU for each screen.
    "__EGL_VENDOR_LIBRARY_FILENAMES": f"{GL}/glvnd/egl_vendor.d/50_mesa.json",
    "__GLX_VENDOR_LIBRARY_NAME": "mesa",
    "VK_DRIVER_FILES": f"{GL}/vulkan/icd.d/radeon_icd.x86_64.json",
}
NVIDIA = {
    "__EGL_VENDOR_LIBRARY_FILENAMES": f"{GL}/glvnd/egl_vendor.d/10_nvidia.json",
    "__GLX_VENDOR_LIBRARY_NAME": "nvidia",
    "__NV_PRIME_RENDER_OFFLOAD": "1",
    "VK_DRIVER_FILES": f"{GL}/vulkan/icd.d/nvidia_icd.json",
}
POWER = os.environ.get("AGENT_SCREEN_POWER", "/sys/class/power_supply")  # changed only in tests
GPUS = {"amd": AMD, "nvidia": NVIDIA}
VENDOR = {"amd": "0x1002", "nvidia": "0x10de"}


def gpu_env(card):
    """Finds the card by vendor: the renderD numbers can change between boots."""
    for node in glob.glob("/sys/class/drm/renderD*"):
        with open(f"{node}/device/vendor") as f:
            if f.read().strip() == VENDOR[card]:
                return {**GPUS[card], "WLR_RENDER_DRM_DEVICE": f"/dev/dri/{os.path.basename(node)}"}
    return GPUS[card]


def wanted_gpu():
    """NVIDIA on the charger, AMD on battery. AGENT_SCREEN_GPU=amd|nvidia overrides it."""
    if os.environ.get("AGENT_SCREEN_GPU") in GPUS:
        return os.environ["AGENT_SCREEN_GPU"]
    for supply in glob.glob(f"{POWER}/*"):
        try:
            if open(f"{supply}/type").read().strip() in ("Mains", "USB") and open(f"{supply}/online").read().strip() == "1":
                return "nvidia"
        except OSError:
            pass
    return "amd"


def gpu(n, field=0):
    """The GPU this screen runs on, which its apps must use too. Field 1 is the one that was wanted."""
    with open(f"{folder(n)}/gpu") as f:
        return f.read().split()[field]


def has_apps(n):
    units = subprocess.run([f"{BIN}/systemctl", "--user", "list-units", "--plain", "--no-legend", f"agentscreen-{n}-app-*", f"agentscreen-{n}-vnc*"],
                           capture_output=True, text=True).stdout.strip()
    return bool(units or windows(n))  # a window can also come from a program started with `env`


def name():
    for var in ("AGENT_SCREEN", "OPENCODE_SESSION_ID", "CODEX_THREAD_ID", "CLAUDE_CODE_SESSION_ID"):
        if os.environ.get(var):
            return re.sub(r"[^A-Za-z0-9]", "", os.environ[var])[-16:]
    sys.exit("agent-screen: no agent session in the environment (set AGENT_SCREEN)")


def folder(n):
    return f"{ROOT}/{n}"


def first(pattern):
    return next(iter(sorted(p for p in glob.glob(pattern) if not p.endswith(".lock"))), None)


def alive(n):
    return subprocess.run([f"{BIN}/systemctl", "--user", "-q", "is-active", f"agentscreen-{n}.service"]).returncode == 0


def unit(n, suffix, *argv, props=(), env=None, cwd=None, options=()):
    env = env or {}
    return subprocess.run([f"{BIN}/systemd-run", "--user", "--quiet", "--collect", "--expand-environment=no",
                    f"--unit=agentscreen-{n}{suffix}", f"--slice={'agentscreenapps' if '-app-' in suffix else 'agentscreen'}-{n}.slice",
                    "-p", "UnsetEnvironment=" + " ".join(v for v in REAL if v not in env),
                    *[x for p in props for x in ("-p", p)],
                    *[x for k, v in env.items() for x in ("-E", f"{k}={v}")],
                    *([f"--working-directory={cwd}"] if cwd else []), *options,
                    "--", AGENT_NET, *argv], check="--wait" not in options).returncode


def up(n):
    """Starts the screen if it is not there, and renews its lease."""
    want = wanted_gpu()
    if os.path.exists(f"{folder(n)}/ready") and alive(n):
        if gpu(n, 1) == want or has_apps(n):  # open apps cannot change GPU, so they keep their screen
            return os.utime(f"{folder(n)}/ready")
        down(n)
    # NVIDIA fails between a driver update and the next reboot. AMD still works then.
    if not start(n, want, want) and not (want == "nvidia" and start(n, "amd", want)):
        sys.exit("agent-screen: the screen did not start")


def down(n):
    subprocess.run([f"{BIN}/systemctl", "--user", "stop", f"agentscreen-{n}.service", f"agentscreen-{n}.slice", f"agentscreenapps-{n}.slice"], stderr=subprocess.DEVNULL)


def start(n, card, want):
    d = folder(n)
    shutil.rmtree(d, ignore_errors=True)
    os.makedirs(d, mode=0o700)
    with open(f"{d}/gpu", "w") as f:
        f.write(f"{card} {want}")
    with open(f"{d}/cwd", "w") as f:
        f.write(os.getcwd())
    unit(n, ".service", f"{BIN}/dbus-run-session", f"--config-file={BUS_CONF}", "--", f"{BIN}/sway",
         *(["--unsupported-gpu"] if card == "nvidia" else []), "-c", SWAY_CONF,
         # The slice goes with the compositor: every app on the screen stops too.
         props=[f"ExecStopPost=-{BIN}/systemctl --user stop --no-block agentscreen-{n}.slice agentscreenapps-{n}.slice",
                f"ExecStopPost=-{BIN}/rm -rf {d}"],
         env={"XDG_RUNTIME_DIR": d, "PATH": f"{BIN}:/etc/profiles/per-user/{getpass.getuser()}/bin:/run/current-system/sw/bin", "WLR_BACKENDS": "headless", "WLR_RENDERER": "gles2",  # fail, not software rendering
              "WLR_LIBINPUT_NO_DEVICES": "1", "XDG_SESSION_TYPE": "wayland",
              "XDG_CURRENT_DESKTOP": "sway", "AGENT_SCREEN": n, "AGENT_SCREEN_IDLE": str(IDLE),
              "AGENT_SCREEN_HELPER": f"{sys.executable} {os.path.realpath(__file__)} helper", **gpu_env(card)})
    for _ in range(200):
        if os.path.exists(f"{d}/ready"):
            return True
        if not alive(n):
            break
        time.sleep(0.05)
    down(n)
    return False


def screen_env(n):
    """What a client needs. Absolute socket paths, so XDG_RUNTIME_DIR can stay as it is."""
    with open(f"{folder(n)}/env") as f:
        return json.load(f)


def client(n, *argv, **kw):
    return subprocess.run([f"{BIN}/{argv[0]}", *argv[1:]], check=True, env={**os.environ, **screen_env(n)}, **kw)


def windows(n):
    todo, found = [json.loads(client(n, "swaymsg", "-t", "get_tree", "-r", capture_output=True).stdout)], []
    while todo:
        w = todo.pop()
        todo += w.get("nodes", []) + w.get("floating_nodes", [])
        found += [w] if w.get("pid") else []
    return found


def pointer(n, *req):
    with socket.socket(socket.AF_UNIX) as s:
        s.connect(f"{folder(n)}/input.sock")
        s.sendall(json.dumps(req).encode() + b"\n")
        if s.makefile().readline().strip() != "ok":
            sys.exit("agent-screen: input failed")


class Pointer:
    """A minimal Wayland client that holds one virtual pointer. It stays connected,
    because a headless seat has no pointer and apps ignore one that comes and goes."""

    def __init__(self):
        self.s = socket.socket(socket.AF_UNIX)
        self.s.connect(os.path.join(os.environ["XDG_RUNTIME_DIR"], os.environ["WAYLAND_DISPLAY"]))
        self.send(1, 1, struct.pack("=I", 2))  # wl_display.get_registry
        self.send(1, 0, struct.pack("=I", 3))  # wl_display.sync
        names, buf, done = {}, b"", False
        while not done:
            buf += self.s.recv(65536)
            while len(buf) >= 8:
                obj, word = struct.unpack_from("=II", buf)
                size = word >> 16
                if len(buf) < size:
                    break
                if obj == 2 and word & 0xFFFF == 0:
                    num, length = struct.unpack_from("=II", buf, 8)
                    names[buf[16:16 + length - 1].decode()] = num
                done |= obj == 3
                buf = buf[size:]
        iface = b"zwlr_virtual_pointer_manager_v1\0"
        self.send(2, 0, struct.pack("=II", names[iface[:-1].decode()], len(iface)) + iface + struct.pack("=II", 1, 4))
        self.send(4, 0, struct.pack("=II", 0, 5))  # create_virtual_pointer
        threading.Thread(target=self.drain, daemon=True).start()

    def drain(self):
        while self.s.recv(4096):
            pass
        os._exit(1)

    def send(self, obj, op, body=b""):
        self.s.sendall(struct.pack("=II", obj, (8 + len(body)) << 16 | op) + body)

    def do(self, op, fmt="", *args):
        now = int(time.monotonic() * 1000) & 0xFFFFFFFF
        self.send(5, op, struct.pack("=I" + fmt, now, *args))
        self.send(5, 4)  # frame

    def handle(self, what, x, y, arg="left", count=1):
        self.do(1, "IIII", int(x), int(y), *SIZE)
        time.sleep(0.05)
        if what == "click":
            button = {"left": 0x110, "right": 0x111, "middle": 0x112}[arg]
            for _ in range(int(count)):
                self.do(2, "II", button, 1)
                time.sleep(0.03)
                self.do(2, "II", button, 0)
                time.sleep(0.05)
        elif what == "scroll":
            for _ in range(int(count)):
                self.do(3, "Ii", 0, (15 if arg == "down" else -15) * 256)
                time.sleep(0.02)


def helper():
    """Runs inside the screen: holds the pointer, and ends the screen when it is unused."""
    d = os.environ["XDG_RUNTIME_DIR"]
    p = Pointer()
    # Same for the keyboard: without one that stays, an app misses the first key of each wtype. Sleeps 24 days.
    subprocess.Popen([f"{BIN}/wtype", "-s", "2000000000"])
    env = {"WAYLAND_DISPLAY": f"{d}/{os.environ['WAYLAND_DISPLAY']}", "SWAYSOCK": os.environ["SWAYSOCK"],
           "DISPLAY": os.environ.get("DISPLAY", ""), "AGENT_SCREEN_BUS": os.environ["DBUS_SESSION_BUS_ADDRESS"]}
    with open(f"{d}/env", "w") as f:
        json.dump(env, f)
    server = socket.socket(socket.AF_UNIX)
    server.bind(f"{d}/input.sock")
    server.listen()
    open(f"{d}/ready", "w").close()
    server.settimeout(min(30, IDLE / 4))
    while True:
        try:
            conn, _ = server.accept()
        except TimeoutError:
            if time.time() - os.stat(f"{d}/ready").st_mtime > IDLE and not os.path.exists(f"{d}/vnc.sock"):
                subprocess.run([f"{BIN}/swaymsg", "exit"])
                return
            continue
        with conn:
            try:
                p.handle(*json.loads(conn.makefile().readline()))
                conn.sendall(b"ok\n")
            except Exception as e:
                conn.sendall(f"{e}\n".encode())


def app_env(n):
    """The environment of an app on the screen: the caller's, without its desktop."""
    d = folder(n)
    env = {k: v for k, v in os.environ.items()
           if re.match(r"(LANG|LC_|TERM|PATH$|HOME$|USER$|XDG_(CONFIG|DATA|CACHE|STATE)_|NIX|GTK|QT_(PLUGIN|QPA_PLATFORMTHEME)|XCURSOR)", k)}
    s = screen_env(n)
    return {**env, **gpu_env(gpu(n)), "XDG_RUNTIME_DIR": d, "WAYLAND_DISPLAY": s["WAYLAND_DISPLAY"], "DISPLAY": s["DISPLAY"],
            "DBUS_SESSION_BUS_ADDRESS": s["AGENT_SCREEN_BUS"], "XDG_SESSION_TYPE": "wayland",
            "XDG_CURRENT_DESKTOP": "sway", "NIXOS_OZONE_WL": "1", "AGENT_SCREEN": n}


def recent():
    """The open screens, last used first."""
    ready = sorted(glob.glob(f"{ROOT}/*/ready"), key=os.path.getmtime, reverse=True)
    return [os.path.basename(os.path.dirname(r)) for r in ready]


def view(n):
    d = folder(n)
    if not os.path.exists(f"{d}/ready"):
        sys.exit(f"agent-screen: no screen called {n}")
    if not os.path.exists(f"{d}/vnc.sock"):  # only runs while somebody watches
        unit(n, "-vnc", f"{BIN}/wayvnc", "-u", f"{d}/vnc.sock",
             props=[f"ExecStopPost=-{BIN}/rm -f {d}/vnc.sock"],
             env={"XDG_RUNTIME_DIR": d, "WAYLAND_DISPLAY": screen_env(n)["WAYLAND_DISPLAY"], **gpu_env(gpu(n))})
        for _ in range(100):
            if os.path.exists(f"{d}/vnc.sock"):
                break
            time.sleep(0.05)
    subprocess.run([f"{BIN}/vncviewer", "-ViewOnly", "-SecurityTypes=None", f"{d}/vnc.sock"])
    subprocess.run([f"{BIN}/systemctl", "--user", "stop", f"agentscreen-{n}-vnc"])


def main():
    cmd, *a = sys.argv[1:] or ["help"]
    if cmd == "helper":
        return helper()
    if cmd in ("help", "-h", "--help"):
        return print(__doc__)
    if cmd == "list":
        for n in recent():
            d = folder(n)
            print(n, gpu(n), f"idle {time.time() - os.stat(f'{d}/ready').st_mtime:.0f}s", open(f"{d}/cwd").read())
        return
    if cmd == "real":
        out = subprocess.run([f"{BIN}/systemctl", "--user", "show-environment"], capture_output=True, text=True).stdout
        real = dict(x.split("=", 1) for x in out.splitlines() if x.split("=")[0] in REAL)
        # BIN last, so that grim and slurp are always there
        os.execvpe(a[0], a, {**os.environ, **real, "PATH": f"{os.environ['PATH']}:{BIN}"})
    if cmd == "view":
        return view(a[0] if a else next(iter(recent()), None) or sys.exit("agent-screen: no screens are open"))
    n = name()
    if cmd == "down":
        return down(n)
    up(n)
    if cmd in ("up", "env"):
        s = screen_env(n)
        print(*(f"export {k}={s[k]}" for k in ("WAYLAND_DISPLAY", "DISPLAY", "SWAYSOCK")), sep="\n")
    elif cmd in ("run", "exec"):
        # A full path: the agent's PATH can name folders that exist only inside T3 Code's sandbox.
        a[0] = os.path.realpath(shutil.which(a[0]) or sys.exit(f"agent-screen: {a[0]} not found"))
        code = unit(n, f"-app-{secrets.token_hex(4)}", *a, props=["ExitType=cgroup"] if cmd == "run" else [],
             env=app_env(n), cwd=os.getcwd(), options=["--pipe", "--wait"] if cmd == "exec" else [])
        sys.exit(code)
    elif cmd == "shot":
        client(n, "grim", a[0])
    elif cmd in ("click", "move", "scroll"):
        pointer(n, cmd, *a)
    elif cmd == "type":
        client(n, "wtype", "--", a[0])
    elif cmd == "key":
        *mods, k = a[0].split("+")
        client(n, "wtype", *[x for m in mods for x in ("-M", m)], "-k", k)
    elif cmd == "windows":
        for w in windows(n):
            app = w.get("app_id") or "x11:" + (w.get("window_properties") or {}).get("class", "?")
            print(w["pid"], app, repr(w["name"]), *w["rect"].values())
    else:
        sys.exit(__doc__)


main()
