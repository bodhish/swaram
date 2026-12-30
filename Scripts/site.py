#!/usr/bin/env python3
"""Build or verify the static Cloudflare Pages site from the app's offline help."""
import argparse
from html import escape
import json
from pathlib import Path
import sys
from urllib.request import Request, urlopen

ROOT = Path(__file__).resolve().parents[1]
SITE = ROOT / "site"
INFO = json.loads((ROOT / "App/Resources/Swaram.json").read_text(encoding="utf-8"))
BASE = INFO["website"]
MARK = '<svg viewBox="0 0 36 36" width="35" height="35" aria-hidden="true" fill="none" stroke="currentColor" stroke-width="4.5" stroke-linecap="round"><path d="M3 14v8m7-14v20m8-25v30m8-24v18m7-13v8"/></svg>'


def page(language, privacy):
    ml = language == "ml"
    copy = INFO[language]
    home = "/ml/" if ml else "/"
    path = "privacy/" if privacy else ""
    other = ("/" if ml else "/ml/") + path
    other_name = "English" if ml else "മലയാളം"
    title = escape(copy["policy" if privacy else "support"])
    desc = escape(copy["privacyIntro" if privacy else "intro"])
    help_name, policy_name = ("സഹായം", "സ്വകാര്യത") if ml else ("Support", "Privacy")
    other_language = "en" if ml else "ml"
    rows = []
    for section in copy["sections" if privacy else "questions"]:
        heading, body = escape(section["heading"]), escape(section["body"])
        if privacy:
            rows.append(f'<section><h2>{heading}</h2><p>{body}</p></section>')
        else:
            rows.append(f'<details><summary>{heading}</summary><p>{body}</p></details>')
    content = "\n".join(rows)
    subtitle = "" if privacy else '<h2>' + ("പതിവു ചോദ്യങ്ങൾ" if ml else "Common questions") + "</h2>"
    selected = ' aria-current="page"'
    email = escape(INFO["email"])
    name = escape(INFO["publisher"])
    return f'''<!doctype html>
<html lang="{language}">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>{title} · Swaram</title>
<meta name="description" content="{desc}">
<meta name="theme-color" content="#fffbf3">
<link rel="canonical" href="{BASE}{home}{path}">
<link rel="alternate" hreflang="{other_language}" href="{BASE}{other}">
<link rel="icon" type="image/svg+xml" href="/mark.svg">
<link rel="stylesheet" href="/style.css">
</head>
<body>
<header class="width">
<a href="{home}" class="brand">{MARK}Swaram</a>
<nav>
<a href="{home}"{'' if privacy else selected}>{help_name}</a>
<a href="{home}privacy/"{selected if privacy else ''}>{policy_name}</a>
<a class="lang" href="{other}" lang="{other_language}" hreflang="{other_language}">{other_name}</a>
</nav>
</header>
<main>
<div class="opening">
<div class="width">
<h1>{title}</h1>
<p>{desc}</p>
</div>
</div>
<div class="width body">
<article>
{subtitle}
{content}
</article>
<aside>
<h2>{escape(copy["contact"])}</h2>
<p>{escape(copy["contactNote"])}</p>
<a class="mail" href="mailto:{email}">{email} <span aria-hidden="true">↗</span></a>
</aside>
</div>
</main>
<footer class="width">
<span>© 2026 {name}</span>
<a href="{home}privacy/">{escape(copy["policy"])}</a>
<a href="https://github.com/bodhish/swaram">GitHub ↗</a>
</footer>
</body>
</html>
'''


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true", help="Fail on stale local pages")
    parser.add_argument("--live", action="store_true", help="Also check the production pages after deployment")
    args = parser.parse_args()
    if BASE != "https://swaram.bodhish.in":
        sys.exit("Review the website domain before changing public links")
    if not all((SITE / asset).is_file() for asset in ["style.css", "mark.svg", "backwaters.webp", "_headers", "404.html"]):
        sys.exit("Incomplete site assets")
    for lang in ("en", "ml"):
        for policy in (False, True):
            path = ("ml/" if lang == "ml" else "") + ("privacy/" if policy else "")
            dest = SITE / path / "index.html"
            expected = page(lang, policy)
            if args.check or args.live:
                if not dest.is_file() or dest.read_text(encoding="utf-8") != expected:
                    sys.exit(f"Outdated {dest}. Run python3 Scripts/site.py")
            else:
                dest.parent.mkdir(parents=True, exist_ok=True)
                dest.write_text(expected, encoding="utf-8")
            if args.live:
                address = BASE + "/" + path
                try:
                    with urlopen(Request(address, headers={"User-Agent": "SwaramReleaseCheck/1"}), timeout=15) as r:
                        if r.geturl() != address or r.status != 200 or r.headers.get_content_type() != "text/html":
                            sys.exit(f"Check the public URL {address}")
                        html = r.read(500000).decode("utf-8")
                except OSError as error:
                    sys.exit(f"Cannot verify {address} — {error}")
                # CDN whitespace normalization should not invalidate a page.
                if " ".join(html.split()) != " ".join(expected.split()):
                    sys.exit(f"Live page differs from release copy at {address}. Check deployment and email obfuscation.")
    print("Swaram's English and Malayalam support and privacy pages are current" +
          (" on the public domain." if args.live else " locally."))


if __name__ == "__main__":
    main()
