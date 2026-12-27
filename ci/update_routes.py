#!/usr/bin/env python3
"""Automated Z-Library official route discovery & verification for routes.json.

Collects candidate domains from:
  1. Built-in verified seeds & existing routes.json
  2. Z-Library official /eapi/info/domains responses
  3. Wikipedia Z-Library article infobox (Wikimedia API)
  4. KOReader Z-Library open-source plugin (ZlibraryKO/zlibrary.koplugin)
  5. Reddit r/zlibrary official access wiki

Anti-phishing gate:
  External candidates are ONLY accepted if they respond with valid EAPI JSON
  AND either (a) are directly attested by an already-trusted Z-Library server's
  /eapi/info/domains list, or (b) appear in Wikipedia's official infobox or at
  least 2 independent authoritative sources AND are self-attested in their own
  /eapi/info/domains list (which rejects reverse-proxy phishing clones).
"""

from __future__ import annotations

import concurrent.futures
import datetime
import json
import re
import sys
import time
import urllib.parse
import urllib.request
from pathlib import Path
from typing import Any

REPO_ROOT = Path(__file__).resolve().parent.parent
ROUTES_PATH = REPO_ROOT / "routes.json"

VALID_HOST = re.compile(
    r"^(?=.{1,253}$)(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,63}$"
)

BROWSER_UA = (
    "Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 "
    "Chrome/131.0.0.0 Mobile Safari/537.36"
)
BOT_UA = "xlib-android-route-updater/1.0 (+https://github.com/KingPenguinMan/xlib-android)"

SEEDS = [
    "zlib.bz",
    "z-library.im",
    "z-library.website",
    "z-library.qa",
    "libb.la",
    "z-library.la",
    "library-access.sk",
    "z-lib.fm",
    "z-lib.sk",
    "1lib.sk",
    "z-lib.gd",
    "z-lib.gl",
    "z-lib.by",
    "z-library.sk",
    "z-library.ec",
    "article.sk",
    "articles.sk",
    "zliba.ru",
]

# Known phishing clones & non-Z-Library infrastructure domains that must never enter routes.json.
DENYLIST = {
    "z-lib.is",
    "z-lib.id",
    "z-lib.io",
    "z-lib.su",
    "z-lib.wf",
    "z-library.bz",
    "zlibrary.to",
    "singlelogin.co",
    "zlibrary-global.org",
    "wikipedia.org",
    "en.wikipedia.org",
    "wikimedia.org",
    "reddit.com",
    "www.reddit.com",
    "old.reddit.com",
    "redd.it",
    "github.com",
    "raw.githubusercontent.com",
    "t.me",
    "telegram.org",
    "torproject.org",
    "annas-archive.org",
    "archive.org",
    "google.com",
    "cloudflare.com",
    "discord.gg",
    "discord.com",
    "mastodon.social",
    "twitter.com",
    "x.com",
    "youtube.com",
    "youtu.be",
}

DENY_SUFFIXES = (
    ".onion",
    ".local",
    ".internal",
    ".localhost",
    ".wikipedia.org",
    ".wikimedia.org",
    ".reddit.com",
    ".github.com",
    ".githubusercontent.com",
    ".telegram.org",
    ".torproject.org",
    ".google.com",
)


def normalize_host(raw: str) -> str | None:
    text = str(raw or "").strip().lower()
    if not text:
        return None
    if "://" in text:
        parsed = urllib.parse.urlparse(text)
        host = (parsed.hostname or "").lower().rstrip(".")
    else:
        host = text.split("/", 1)[0].split(":", 1)[0].strip().rstrip(".")
    if not host or not VALID_HOST.match(host):
        return None
    if host in DENYLIST or any(host.endswith(suffix) for suffix in DENY_SUFFIXES):
        return None
    return host


def _http_get_text(url: str, *, ua: str = BOT_UA, timeout: float = 10.0) -> str | None:
    req = urllib.request.Request(url, headers={"User-Agent": ua, "Accept": "*/*"})
    try:
        with urllib.request.urlopen(req, timeout=timeout) as resp:
            return resp.read(2 * 1024 * 1024).decode("utf-8", errors="ignore")
    except Exception as exc:
        print(f"[warn] fetch failed for {url}: {exc}", file=sys.stderr)
        return None


def parse_wikipedia_infobox_hosts(wikitext: str) -> set[str]:
    """Extract official domains ONLY from the top infobox before any article sections."""
    lead = re.split(r"\n==\s*", wikitext, maxsplit=1)[0]
    hosts: set[str] = set()
    # Match {{URL|example.com}} or {{Official URL|...}}
    for match in re.finditer(r"\{\{\s*(?:official\s+)?url\s*\|\s*(?:1=)?([^|}\n]+)", lead, re.I):
        host = normalize_host(match.group(1))
        if host:
            hosts.add(host)
    # Match explicit https:// links in the infobox url/website lines
    for line in lead.splitlines():
        if re.search(r"\b(url|website)\s*=", line, re.I) or "z-lib" in line.lower() or "1lib" in line.lower():
            for url_match in re.finditer(r"https?://([a-z0-9.-]+\.[a-z]{2,63})", line, re.I):
                host = normalize_host(url_match.group(1))
                if host:
                    hosts.add(host)
    return hosts


def fetch_wikipedia_hosts() -> set[str]:
    url = (
        "https://en.wikipedia.org/w/api.php"
        "?action=parse&page=Z-Library&prop=wikitext&format=json"
    )
    body = _http_get_text(url)
    if not body:
        return set()
    try:
        data = json.loads(body)
        wikitext = data.get("parse", {}).get("wikitext", {}).get("*", "")
        if not isinstance(wikitext, str) or not wikitext:
            return set()
        return parse_wikipedia_infobox_hosts(wikitext)
    except Exception as exc:
        print(f"[warn] parse wikipedia failed: {exc}", file=sys.stderr)
        return set()


def parse_koreader_domains_json(body: str) -> set[str]:
    """Parse ZlibraryKO/zlibrary.koplugin assets/domains.json (tolerant to schema changes)."""
    hosts: set[str] = set()
    try:
        data = json.loads(body)
    except Exception:
        return hosts

    def walk(node: Any) -> None:
        if isinstance(node, str):
            host = normalize_host(node)
            if host:
                hosts.add(host)
        elif isinstance(node, list):
            for item in node:
                walk(item)
        elif isinstance(node, dict):
            for key, val in node.items():
                if str(key).lower() in {"scam", "scams", "fake", "blocked", "dead"}:
                    continue
                walk(val)

    walk(data)
    return hosts


def fetch_koreader_hosts() -> set[str]:
    url = "https://raw.githubusercontent.com/ZlibraryKO/zlibrary.koplugin/main/assets/domains.json"
    body = _http_get_text(url)
    return parse_koreader_domains_json(body) if body else set()


def parse_reddit_wiki_hosts(markdown: str) -> set[str]:
    """Extract official domains from r/zlibrary wiki markdown, stopping before scam sections."""
    safe_part = re.split(
        r"(?im)^#{1,4}\s*.*(?:scam|fraud|fake|phishing).*$",
        markdown,
        maxsplit=1,
    )[0]
    hosts: set[str] = set()
    for match in re.finditer(r"https://([a-z0-9.-]+\.[a-z]{2,63})", safe_part, re.I):
        host = normalize_host(match.group(1))
        if host:
            hosts.add(host)
    return hosts


def fetch_reddit_wiki_hosts() -> set[str]:
    url = "https://www.reddit.com/r/zlibrary/wiki/index/access.json"
    body = _http_get_text(url)
    if not body:
        return set()
    try:
        data = json.loads(body)
        md = data.get("data", {}).get("content_md", "")
        if not isinstance(md, str) or not md:
            return set()
        return parse_reddit_wiki_hosts(md)
    except Exception as exc:
        print(f"[warn] parse reddit wiki failed: {exc}", file=sys.stderr)
        return set()


def probe_host(host: str) -> dict[str, Any]:
    url = f"https://{host}/eapi/info/domains"
    req = urllib.request.Request(
        url,
        headers={"User-Agent": BROWSER_UA, "Accept": "application/json"},
    )
    start = time.monotonic()
    try:
        with urllib.request.urlopen(req, timeout=6) as resp:
            final_url = resp.geturl()
            final_host = normalize_host(final_url) or host
            body = resp.read(2 * 1024 * 1024).decode("utf-8", errors="ignore")
            data = json.loads(body)
            entries = data.get("domains") or (
                data.get("data", {}).get("domains")
                if isinstance(data.get("data"), dict)
                else None
            )
            if not isinstance(entries, list) or not entries:
                return {
                    "host": host,
                    "final_host": final_host,
                    "ok": False,
                    "ms": 99999,
                    "advertised": [],
                    "self_attested": False,
                }
            advertised: list[str] = []
            for item in entries:
                if not isinstance(item, dict):
                    continue
                if item.get("contentAvailable") is not True or item.get("isRedirector") is True:
                    continue
                d = normalize_host(str(item.get("domain") or ""))
                if d and d not in advertised:
                    advertised.append(d)
            if not advertised:
                return {
                    "host": host,
                    "final_host": final_host,
                    "ok": False,
                    "ms": 99999,
                    "advertised": [],
                    "self_attested": False,
                }
            elapsed = int((time.monotonic() - start) * 1000)
            return {
                "host": host,
                "final_host": final_host,
                "ok": True,
                "ms": elapsed,
                "advertised": advertised,
                "self_attested": (host in advertised) or (final_host in advertised),
            }
    except Exception:
        return {
            "host": host,
            "final_host": host,
            "ok": False,
            "ms": 99999,
            "advertised": [],
            "self_attested": False,
        }


def select_verified_hosts(
    *,
    probe_results: dict[str, dict[str, Any]],
    trusted_core: set[str],
    official_attested: set[str],
    wiki_hosts: set[str],
    koreader_hosts: set[str],
    reddit_hosts: set[str],
    redirect_targets: set[str],
) -> list[str]:
    """Apply strict anti-phishing cross-verification and return hosts sorted by latency."""
    known_official_universe = trusted_core | official_attested
    verified: list[tuple[int, str]] = []

    for host, info in probe_results.items():
        if not info.get("ok"):
            continue
        if normalize_host(host) is None:
            continue
        advertised = set(info.get("advertised") or [])
        self_attested = bool(info.get("self_attested"))

        ext_source_hits = sum(
            1
            for bucket in (wiki_hosts, koreader_hosts, reddit_hosts, redirect_targets)
            if host in bucket
        )
        overlaps_official = bool(advertised & known_official_universe)

        admitted = (
            host in trusted_core
            or host in official_attested
            or (host in wiki_hosts and self_attested)
            or (ext_source_hits >= 2 and self_attested and overlaps_official)
        )
        if admitted:
            verified.append((int(info.get("ms", 99999)), host))

    verified.sort(key=lambda item: (item[0], item[1]))
    ordered = [host for _, host in verified]
    # Keep mainland-friendly zlib.bz near the front when healthy.
    if "zlib.bz" in ordered:
        ordered.remove("zlib.bz")
        ordered.insert(0, "zlib.bz")
    return ordered


def main() -> int:
    current = (
        json.loads(ROUTES_PATH.read_text(encoding="utf-8"))
        if ROUTES_PATH.exists()
        else {}
    )
    previous_hosts = [
        h
        for raw in current.get("hosts", [])
        if (h := normalize_host(raw)) is not None
    ]
    trusted_core = {h for h in previous_hosts + SEEDS if normalize_host(h)}

    print(f"Trusted core seeds ({len(trusted_core)}): {sorted(trusted_core)}")

    # Fetch external open-source / authoritative sources in parallel.
    with concurrent.futures.ThreadPoolExecutor(max_workers=3) as pool:
        wiki_fut = pool.submit(fetch_wikipedia_hosts)
        ko_fut = pool.submit(fetch_koreader_hosts)
        reddit_fut = pool.submit(fetch_reddit_wiki_hosts)
        wiki_hosts = wiki_fut.result()
        koreader_hosts = ko_fut.result()
        reddit_hosts = reddit_fut.result()

    print(f"Wikipedia infobox candidates ({len(wiki_hosts)}): {sorted(wiki_hosts)}")
    print(f"KOReader plugin candidates ({len(koreader_hosts)}): {sorted(koreader_hosts)}")
    print(f"Reddit wiki candidates ({len(reddit_hosts)}): {sorted(reddit_hosts)}")

    probe_results: dict[str, dict[str, Any]] = {}
    official_attested: set[str] = set()
    redirect_targets: set[str] = set()

    def probe_batch(batch: set[str]) -> None:
        todo = sorted(h for h in batch if h not in probe_results)
        if not todo:
            return
        with concurrent.futures.ThreadPoolExecutor(max_workers=12) as pool:
            for info in pool.map(probe_host, todo):
                probe_results[info["host"]] = info

    # Wave 1: probe trusted core first to gather direct official attestations & redirects.
    probe_batch(trusted_core)
    for host in trusted_core:
        info = probe_results.get(host, {})
        if info.get("ok"):
            official_attested.update(info.get("advertised") or [])
        final_host = info.get("final_host")
        if final_host and final_host != host:
            redirect_targets.add(final_host)

    # Wave 2: probe all newly discovered candidates.
    candidates = official_attested | wiki_hosts | koreader_hosts | reddit_hosts | redirect_targets
    probe_batch(candidates)
    for host in list(official_attested):
        info = probe_results.get(host, {})
        if info.get("ok"):
            official_attested.update(info.get("advertised") or [])

    # Wave 3: probe any second-hop officially attested mirrors.
    probe_batch(official_attested)

    verified = select_verified_hosts(
        probe_results=probe_results,
        trusted_core=trusted_core,
        official_attested=official_attested,
        wiki_hosts=wiki_hosts,
        koreader_hosts=koreader_hosts,
        reddit_hosts=reddit_hosts,
        redirect_targets=redirect_targets,
    )

    if not verified:
        print("No live verified hosts found; keeping previous routes.json unchanged.")
        return 0

    print(f"Verified live hosts ({len(verified)}): {verified}")
    if verified == previous_hosts:
        print("Verified hosts unchanged; skipping routes.json write.")
        return 0

    payload = {
        "schema": 1,
        "updatedAt": datetime.datetime.now(datetime.timezone.utc)
        .replace(microsecond=0)
        .isoformat()
        .replace("+00:00", "Z"),
        "source": "github-actions",
        "hosts": verified,
    }
    ROUTES_PATH.write_text(
        json.dumps(payload, indent=2, ensure_ascii=False) + "\n",
        encoding="utf-8",
    )
    print(f"Updated {ROUTES_PATH} with {len(verified)} verified hosts.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
