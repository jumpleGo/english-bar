# Куки YouTube/Google из локального Chrome для мини-плеера. Выход: JSON-массив кук в stdout.
# Значения никуда не отправляются — только в WKWebView этого же приложения.
import glob
import hashlib
import json
import os
import shutil
import sqlite3
import subprocess
import sys
import tempfile

from cryptography.hazmat.primitives.ciphers import Cipher, algorithms, modes

DOMAINS = ("youtube.com", "google.com")
BASE = os.path.expanduser("~/Library/Application Support/Google/Chrome")


def key():
    pw = subprocess.run(["security", "find-generic-password", "-w", "-s", "Chrome Safe Storage"],
                        capture_output=True, text=True).stdout.strip()
    if not pw:
        sys.exit("no-key")
    return hashlib.pbkdf2_hmac("sha1", pw.encode(), b"saltysalt", 1003, 16)


def decrypt(k, enc, host, db_version):
    if not enc.startswith(b"v10"):
        return enc.decode("utf-8", "ignore")
    d = Cipher(algorithms.AES(k), modes.CBC(b" " * 16)).decryptor()
    raw = d.update(enc[3:]) + d.finalize()
    raw = raw[: -raw[-1]]
    # С 24-й версии базы перед значением лежит SHA256 домена
    if db_version >= 24 and raw[:32] == hashlib.sha256(host.encode()).digest():
        raw = raw[32:]
    return raw.decode("utf-8", "ignore")


def read_profile(path, k):
    tmp = tempfile.mktemp(suffix=".db")
    shutil.copy(path, tmp)
    try:
        con = sqlite3.connect(tmp)
        try:
            ver = int(con.execute("select value from meta where key='version'").fetchone()[0])
        except Exception:
            ver = 0
        rows = con.execute(
            "select host_key, name, encrypted_value, value, path, expires_utc, is_secure, is_httponly from cookies"
        ).fetchall()
        out = []
        for host, name, enc, plain, p, exp, sec, http in rows:
            if not any(host.endswith(d) for d in DOMAINS):
                continue
            val = plain or decrypt(k, enc, host, ver)
            if not val:
                continue
            # Chrome хранит время в микросекундах с 1601 года
            expires = (exp / 1_000_000 - 11644473600) if exp else 0
            out.append({"domain": host, "name": name, "value": val, "path": p or "/",
                        "expires": expires, "secure": bool(sec), "httpOnly": bool(http)})
        return out
    finally:
        os.remove(tmp)


def main():
    k = key()
    best = []
    dbs = glob.glob(f"{BASE}/*/Cookies")
    print(f"profiles: {len(dbs)}", file=sys.stderr)
    for db in dbs:
        try:
            cookies = read_profile(db, k)
        except Exception as e:
            print(f"{db}: {e!r}", file=sys.stderr)
            continue
        # Профиль с входом в YouTube — где есть сессия LOGIN_INFO
        logged = any(c["name"] == "LOGIN_INFO" and c["domain"].endswith("youtube.com") for c in cookies)
        if logged and (not best or os.path.getmtime(db) > best[0]):
            best = [os.path.getmtime(db), cookies]
    print(json.dumps(best[1] if best else []))


main()
