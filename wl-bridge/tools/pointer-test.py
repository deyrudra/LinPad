#!/usr/bin/env python3
"""Drives ishwl the way LinPad's host does and checks that a tap reaches the client.

LinPad -> ishwl is line protocol over two FIFOs in the runtime dir (bridge.c:3):
    events  host -> ishwl   input, configure, acks
    notify  ishwl -> host   views, titles, frames

The UX harness can only prove the iOS half: that a touch reaches the bridge. This
proves the other half, with no device involved -- that a `button` line on `events`
comes out of the compositor as wl_pointer.enter + button on the client's surface.
"""
import os, re, select, shutil, subprocess, sys, tempfile, time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ISHWL = os.path.join(ROOT, "ishwl")
CLIENT = os.path.join(ROOT, "pointer-test")
BTN_LEFT = 0x110          # what LinuxSurfaceView sends
TAP_X, TAP_Y = 120.0, 90.0


def main():
    run = tempfile.mkdtemp(prefix="ishwl-test-")
    log = open(os.path.join(run, "ishwl.log"), "w+")
    # ishwl puts its socket in XDG_RUNTIME_DIR, not --runtime-dir, so both sides must
    # agree on it or the client connects to a different compositor (or none).
    env = dict(os.environ, XDG_RUNTIME_DIR=run)
    server = subprocess.Popen([ISHWL, "-r", run, "-s", "wayland-test", "-vv", "-w", "/dev/null"],
                              stdout=log, stderr=subprocess.STDOUT, env=env)
    try:
        return run_test(run, server, log, env)
    finally:
        server.terminate()
        log.seek(0)
        sys.stderr.write("\n--- ishwl log ---\n" + log.read())
        shutil.rmtree(run, ignore_errors=True)


def run_test(run, server, log, env):
    events_path, notify_path = os.path.join(run, "events"), os.path.join(run, "notify")
    for _ in range(100):
        if os.path.exists(events_path) and os.path.exists(notify_path):
            break
        if server.poll() is not None:
            print("FAIL: ishwl exited early", file=sys.stderr)
            return 1
        time.sleep(0.1)
    else:
        print("FAIL: ishwl never created its FIFOs", file=sys.stderr)
        return 1

    # O_RDWR so neither open blocks on the other end, exactly as the host does.
    events = os.open(events_path, os.O_RDWR)
    notify = os.open(notify_path, os.O_RDWR | os.O_NONBLOCK)

    client_env = dict(env, WAYLAND_DISPLAY="wayland-test")
    mode = sys.argv[1] if len(sys.argv) > 1 else "plain"
    print(f"client mode = {mode}", file=sys.stderr)
    client = subprocess.Popen([CLIENT, mode], stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                              env=client_env, text=True, bufsize=1)

    view_id = None
    pending = b""
    deadline = time.time() + 20
    while time.time() < deadline and view_id is None:
        r, _, _ = select.select([notify], [], [], 0.5)
        if not r:
            continue
        pending += os.read(notify, 65536)
        while b"\n" in pending:
            line, pending = pending.split(b"\n", 1)
            text = line.decode(errors="replace")
            print("notify:", text, file=sys.stderr)
            m = re.match(r"toplevel (\d+)", text)
            if m:
                view_id = int(m.group(1))
            # Frames must be acked or the client waits for ever.
            m = re.match(r"frame (\d+) (\d+)", text)
            if m:
                os.write(events, f"ack {m.group(1)} {m.group(2)}\n".encode())

    if view_id is None:
        print("FAIL: ishwl never announced a toplevel", file=sys.stderr)
        return 1
    print(f"view id = {view_id}", file=sys.stderr)

    # Keep acking frames in the background while we tap, so the client stays live.
    def pump():
        nonlocal pending
        r, _, _ = select.select([notify], [], [], 0.2)
        if r:
            data = os.read(notify, 65536)
            for line in (pending + data).split(b"\n")[:-1]:
                m = re.match(r"frame (\d+) (\d+)", line.decode(errors="replace"))
                if m:
                    os.write(events, f"ack {m.group(1)} {m.group(2)}\n".encode())
            pending = b""

    for _ in range(10):
        pump()

    # Exactly what a tap sends: motion to place the pointer, then press and release.
    os.write(events, f"motion {view_id} {TAP_X} {TAP_Y}\n".encode())
    time.sleep(0.3); pump()
    os.write(events, f"button {view_id} {TAP_X} {TAP_Y} {BTN_LEFT} 1\n".encode())
    time.sleep(0.3); pump()
    os.write(events, f"button {view_id} {TAP_X} {TAP_Y} {BTN_LEFT} 0\n".encode())
    time.sleep(0.5); pump()

    client.terminate()
    out = client.communicate(timeout=10)[0] or ""
    print("\n--- client output ---\n" + out, file=sys.stderr)

    ok = True
    if "mapped" not in out:
        print("FAIL: the client never mapped a window", file=sys.stderr); ok = False
    if "enter" not in out:
        print("FAIL: no wl_pointer.enter -- the compositor never gave the surface the pointer",
              file=sys.stderr); ok = False
    if f"button {BTN_LEFT} pressed" not in out:
        print(f"FAIL: no button {BTN_LEFT} pressed reached the client", file=sys.stderr); ok = False
    if f"button {BTN_LEFT} released" not in out:
        print(f"FAIL: no button {BTN_LEFT} released reached the client", file=sys.stderr); ok = False

    print(("PASS: a host tap reached the client as enter + press + release"
           if ok else "FAILED"))
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
