#!/usr/bin/env python3
"""Tests the retry in tpws (Vendor/zapret/PATCHES.md) against a pretend provider on this Mac.

The provider reads the site name in the first request like a real filter does, then stays silent,
resets, or closes. tpws is built with memory checks, and with local addresses allowed.
Nothing leaves the Mac. Exit 0 when every check passes.
"""
import concurrent.futures, os, re, shutil, socket, ssl, struct, subprocess, sys, tempfile, threading, time

here = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
work = tempfile.mkdtemp(prefix="tpws-test-")
BODY = os.urandom(300_000)
failed = 0


def check(name, ok, detail=""):
    global failed
    failed += not ok
    print(("PASS " if ok else "FAIL ") + name + ("" if ok else f"  [{detail}]"), flush=True)


def build():
    src = work + "/src"
    shutil.copytree(here + "/Vendor/zapret/tpws", src)
    path = src + "/helpers.c"
    text = open(path).read()
    head = "bool check_local_ip(const struct sockaddr *saddr)\n{\n"
    assert head in text
    open(path, "w").write(text.replace(head, head + "\treturn false;\n"))
    files = [f for f in os.listdir(src) if f.endswith(".c")]
    shim = [f"epoll-shim/src/{f}" for f in os.listdir(src + "/epoll-shim/src") if f.endswith(".c")]
    subprocess.run(["cc", "-g", "-O1", "-fsanitize=address,undefined", "-std=gnu99", "-w", "-D_GNU_SOURCE", "-Iepoll-shim/include", "-Imacos",
                    *files, *shim, "-o", work + "/tpws", "-lz", "-lpthread"], cwd=src, check=True)


def serve():
    subprocess.run(["openssl", "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-keyout", work + "/key.pem", "-out", work + "/cert.pem",
                    "-days", "2", "-subj", "/CN=test"], check=True, capture_output=True)
    context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    context.load_cert_chain(work + "/cert.pem", work + "/key.pem")
    listener = socket.create_server(("127.0.0.1", 0), backlog=256)

    def answer(c):
        try:
            c.settimeout(20)
            time.sleep(0.02)
            first = c.recv(65536, socket.MSG_PEEK)
            # A filter needs the whole name in one piece. "dead-" is seen either way.
            seen = re.search(rb"[a-z0-9]+-(silent|reset|close)\.test", first)
            kind = seen.group(1) if seen else b""
            if b"dead-" in first or kind == b"reset":
                c.setsockopt(socket.SOL_SOCKET, socket.SO_LINGER, struct.pack("ii", 1, 0))
                return c.close()
            if kind == b"close":
                return c.close()
            if kind == b"silent":
                while c.recv(65536): pass
                return c.close()
            # "fragile-" is a slow server that is not blocked and cannot take a request in pieces.
            if b"fragile-" in first and not re.search(rb"fragile-[a-z0-9]+\.test", first):
                c.setsockopt(socket.SOL_SOCKET, socket.SO_LINGER, struct.pack("ii", 1, 0))
                return c.close()
            if b"slow-" in first or b"fragile-" in first: time.sleep(0.6)
            with context.wrap_socket(c, server_side=True) as t:
                t.recv(65536)
                t.sendall(b"HTTP/1.0 200 OK\r\nContent-Length: %d\r\n\r\n" % len(BODY) + BODY)
        except OSError: pass

    def loop():
        while True:
            c, _ = listener.accept()
            threading.Thread(target=answer, args=(c,), daemon=True).start()
    threading.Thread(target=loop, daemon=True).start()
    return listener.getsockname()[1]


def main():
    build()
    server = serve()
    with socket.create_server(("127.0.0.1", 0)) as s: port = s.getsockname()[1]
    mine, auto, excluded = (work + "/" + n for n in ("mine.txt", "auto.txt", "excluded.txt"))
    open(mine, "w").write("listed-silent.test\n")
    open(auto, "w").close()
    open(excluded, "w").write("excluded-reset.test\n")
    log = open(work + "/log", "w")
    tpws = subprocess.Popen([work + "/tpws", "--socks", "--bind-addr=127.0.0.1", f"--port={port}", "--debug=1", f"--hostlist={mine}",
                             f"--hostlist-auto={auto}", f"--hostlist-exclude={excluded}", "--tlsrec=midsld"], stdout=log, stderr=log)
    for _ in range(100):
        try: socket.create_connection(("127.0.0.1", port), 1).close(); break
        except OSError: time.sleep(0.1)

    def get(site, limit=6):
        out = tempfile.mktemp(dir=work)
        start = time.time()
        r = subprocess.run(["curl", "-sk", "-m", str(limit), "--socks5", f"127.0.0.1:{port}", "--resolve", f"{site}:{server}:127.0.0.1",
                            "-o", out, f"https://{site}:{server}/"])
        whole = os.path.exists(out) and open(out, "rb").read() == BODY
        return r.returncode == 0 and whole, time.time() - start

    def added(): return open(auto).read().split()

    try:
        ok, t = get("open.test")
        check("a site that is not blocked opens and is not added", ok and not added(), f"{ok} {added()}")
        ok, t = get("slow-abcdefgh.test")
        check("a slow site opens and is not added", ok and not added(), f"{ok} {added()}")
        ok, t = get("fragile-abcdefghijk.test")
        check("a slow site that the strategy breaks opens and is not added", ok and not added(), f"{ok} {added()}")
        ok, t = get("listed-silent.test")
        check("a site in the list opens at once and is not added again", ok and t < 0.2 and not added(), f"{ok} {t:.2f} {added()}")
        ok, t = get("a-reset.test")
        check("a reset site opens on the first visit, at once", ok and t < 0.2 and "a-reset.test" in added(), f"{ok} {t:.2f} {added()}")
        ok, t = get("a-close.test")
        check("a closed site opens on the first visit, at once", ok and t < 0.2 and "a-close.test" in added(), f"{ok} {t:.2f} {added()}")
        ok, t = get("a-silent.test")
        check("a silent site opens on the first visit, in under half a second", ok and 0.2 < t < 0.5 and "a-silent.test" in added(), f"{ok} {t:.2f} {added()}")
        ok, t = get("a-silent.test")
        check("the next visit has no wait", ok and t < 0.2, f"{ok} {t:.2f}")
        ok, t = get("dead-whatever-strategy.test", 4)
        check("a site that fails both ways fails and is not added", not ok and "dead-whatever-strategy.test" not in added(), f"{ok} {added()}")
        ok, t = get("excluded-reset.test")
        check("an excluded site is left alone", not ok and "excluded-reset.test" not in added(), f"{ok} {added()}")

        kinds = ["silent", "reset", "close"]
        sites = [f"n{i}-{kinds[i % 3]}.test" for i in range(45)] + [f"free{i}.test" for i in range(10)] + [f"slow-abcdefree{i}.test" for i in range(10)] + [f"fragile-abcdefgfree{i}.test" for i in range(10)]
        with concurrent.futures.ThreadPoolExecutor(30) as pool: results = list(pool.map(lambda s: get(s, 12), sites))
        check("75 sites at once all open whole", all(ok for ok, _ in results), [s for s, r in zip(sites, results) if not r[0]])
        now = added()
        check("the blocked ones are each added once, the others never", sorted(now) == sorted(set(now)) and set(sites[:45]) <= set(now) and not any("free" in s for s in now), now)
        with concurrent.futures.ThreadPoolExecutor(10) as pool: results = list(pool.map(lambda _: get("same-silent.test"), range(10)))
        check("10 connections to one blocked site open, and it is added once", all(ok for ok, _ in results) and added().count("same-silent.test") == 1, added().count("same-silent.test"))
        with concurrent.futures.ThreadPoolExecutor(20) as pool: list(pool.map(lambda i: get(f"gone{i}-silent.test", 1), range(20)))
        check("clients that leave during the retry do no harm", get("open.test")[0] and tpws.poll() is None)
        used = float(subprocess.run(["ps", "-o", "time=", "-p", str(tpws.pid)], capture_output=True, text=True).stdout.strip().split(":")[-1].replace(",", "."))
        time.sleep(2)
        idle = float(subprocess.run(["ps", "-o", "time=", "-p", str(tpws.pid)], capture_output=True, text=True).stdout.strip().split(":")[-1].replace(",", ".")) - used
        check("tpws rests when nothing happens", idle < 0.1, f"{idle} s of CPU in 2 s")
    finally:
        alive = tpws.poll() is None
        tpws.terminate()
        tpws.wait()
        log.close()
    text = open(work + "/log", errors="replace").read()
    bad = [l for l in text.splitlines() if "AddressSanitizer" in l or "runtime error" in l]
    check("no memory errors", alive and not bad, bad[:3])
    if failed: print("log: " + work + "/log")
    else: shutil.rmtree(work)
    print("TPWS TEST " + ("FAIL" if failed else "PASS"))
    return 1 if failed else 0


sys.exit(main())
