"""Build the public copy of the map into site/ from web/.

The public site carries the aggregate layer only: state levels, the estimate
arrow, the band in words and the replay slider. This drops run details (which
machine produced the result) and keeps nothing else from the run.

Usage: python design/build_site.py
"""
import json
import os
import re
import shutil

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
WEB, SITE = os.path.join(ROOT, "web"), os.path.join(ROOT, "site")

KEEP = {"levels", "cutoffs", "min_group", "days", "states", "virus"}
KEEP_REC = {"st", "a", "aw", "e", "b"}  # status, official value and week, estimate, band


def main():
    shutil.rmtree(SITE, ignore_errors=True)
    os.makedirs(SITE)

    src = open(os.path.join(WEB, "nowcast.js"), encoding="utf-8").read()
    data = json.loads(src[src.index("{"):src.rindex("}") + 1])
    pub = {k: v for k, v in data.items() if k in KEEP}
    pub["states"] = {s: [{k: v for k, v in r.items() if k in KEEP_REC} for r in recs]
                     for s, recs in data["states"].items()}
    with open(os.path.join(SITE, "nowcast.js"), "w", encoding="utf-8", newline="\n") as f:
        f.write("window.NOWCAST = " + json.dumps(pub, separators=(",", ":")) + ";\n")

    html = open(os.path.join(WEB, "index.html"), encoding="utf-8").read()
    html = html.replace(' Results from the <span id="mode"></span> run.', "")
    html = re.sub(r'\n\s*document\.getElementById\("mode"\)[^\n]*', "", html)
    assert 'id="mode"' not in html and "N.mode" not in html
    with open(os.path.join(SITE, "index.html"), "w", encoding="utf-8", newline="\n") as f:
        f.write(html)

    # Keep previews out of search results until the site is public.
    with open(os.path.join(SITE, "_headers"), "w", encoding="utf-8", newline="\n") as f:
        f.write("/*\n  X-Robots-Tag: noindex\n  Referrer-Policy: no-referrer\n\n"
                "/nowcast.js\n  Content-Type: application/javascript; charset=utf-8\n")
    print("site/:", sorted(os.listdir(SITE)))


if __name__ == "__main__":
    main()
