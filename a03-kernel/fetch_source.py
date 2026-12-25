#!/usr/bin/env python3
"""Fetch the Samsung OSS kernel source zips for SM-A035F from opensource.samsung.com.

Uses the same public web flow as the browser: search page -> source popup
(/downSrcMPop) -> agreement submit (/downSrcCode). No login required.
"""
import hashlib
import http.cookiejar
import os
import re
import sys
import urllib.parse
import urllib.request

BASE = "https://opensource.samsung.com"
SEARCH = BASE + "/uploadSearch?searchValue=SM-A035F"
UA = ("Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 "
      "(KHTML, like Gecko) Chrome/120.0 Safari/537.36")
UPLOAD_ID = "11851"
WANTED = [
    "SM-A035F_13_Opensource.zip",
    "SM-A035F_13_Opensource_A035FXXU3CWD2.zip",
]

cj = http.cookiejar.CookieJar()
opener = urllib.request.build_opener(urllib.request.HTTPCookieProcessor(cj))


def get(url, headers=None):
    req = urllib.request.Request(url, headers={"User-Agent": UA, **(headers or {})})
    return opener.open(req, timeout=120)


def post(url, fields, headers=None):
    data = urllib.parse.urlencode(fields).encode()
    h = {"User-Agent": UA, "Origin": BASE,
         "Referer": SEARCH, "Content-Type": "application/x-www-form-urlencoded"}
    h.update(headers or {})
    req = urllib.request.Request(url, data=data, headers=h)
    return opener.open(req, timeout=300)


def main(outdir):
    os.makedirs(outdir, exist_ok=True)
    html = get(SEARCH).read().decode("utf-8", "replace")
    m = re.search(r'X-CSRF-TOKEN",\s*"([^"]+)"', html)
    if not m:
        raise SystemExit("search page: X-CSRF-TOKEN not found")
    xcsrf = m.group(1)

    pop = post(BASE + "/downSrcMPop", {"uploadId": UPLOAD_ID},
               {"X-CSRF-TOKEN": xcsrf, "X-Requested-With": "XMLHttpRequest"}).read().decode("utf-8", "replace")
    csrf = re.search(r'name="_csrf" value="([^"]+)"', pop)
    token = re.search(r'id="token" name="token" value="([^"]+)"', pop)
    if not csrf or not token:
        raise SystemExit("popup: csrf/token not found")
    rows = {}
    for mm in re.finditer(r'<input type="checkbox" id="(\d+)" value="(\d+)">.*?<td>([^<]+)</td>', pop, re.S):
        rows[mm.group(3).strip()] = (mm.group(1), int(mm.group(2)))

    for name in WANTED:
        if name not in rows:
            raise SystemExit(f"{name}: not listed in popup")
        attach_id, size = rows[name]
        dest = os.path.join(outdir, name)
        print(f"GET {name} attach={attach_id} expected={size} bytes", flush=True)
        resp = post(BASE + "/downSrcCode", {
            "_csrf": csrf.group(1), "uploadId": UPLOAD_ID,
            "attachIds": attach_id, "downloadPurpose": "SSC",
            "token": token.group(1),
        })
        ctype = resp.headers.get("Content-Type", "")
        h = hashlib.sha256()
        n = 0
        with open(dest, "wb") as f:
            while True:
                chunk = resp.read(1 << 20)
                if not chunk:
                    break
                f.write(chunk)
                h.update(chunk)
                n += len(chunk)
        print(f"  got {n} bytes type={ctype} sha256={h.hexdigest()}", flush=True)
        if n != size:
            raise SystemExit(f"{name}: size mismatch {n} != {size}")
        with open(dest + ".sha256", "w") as f:
            f.write(f"{h.hexdigest()}  {name}\n")


if __name__ == "__main__":
    main(sys.argv[1] if len(sys.argv) > 1 else "src")
