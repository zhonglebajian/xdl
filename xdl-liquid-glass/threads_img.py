#!/usr/bin/env python3
"""threads_img.py - image fallback for public Threads posts (stdlib only).

threads-dlp only extracts videos. When it fails (pure image post), x.ps1
calls this helper: fetch the post page the same way threads-dlp does
(Googlebot UA, proxy from HTTPS_PROXY env), walk the embedded JSON for
the target post, and download its images - including every image in a
carousel. Falls back to og:image when the JSON has no match.

Usage: python threads_img.py <threads-post-url> <output-dir>
Exit 0 = at least one image saved (or already present), 1 = none.
Public posts only, same limitation as threads-dlp (no cookies).
"""
import html
import json
import os
import re
import sys
from html.parser import HTMLParser
from pathlib import Path
from urllib.parse import urljoin, urlsplit
from urllib.request import ProxyHandler, Request, build_opener

MEDIA_SUFFIXES = ("fbcdn.net", "cdninstagram.com", "threads.com", "threads.net")
POST_PATHS = (
    re.compile(r"/@[^/]+/post/([A-Za-z0-9_-]+)(?:/|$)"),
    re.compile(r"/t/([A-Za-z0-9_-]+)(?:/|$)"),
)
UA = "Mozilla/5.0 (compatible; Googlebot/2.1; +http://www.google.com/bot.html)"


class PageParser(HTMLParser):
    def __init__(self):
        super().__init__(convert_charrefs=True)
        self.json_scripts = []
        self.meta = {}
        self._parts = []
        self._capture = False

    def handle_starttag(self, tag, attrs):
        values = {k.lower(): v or "" for k, v in attrs}
        if tag == "meta":
            key = values.get("property") or values.get("name")
            if key and values.get("content"):
                self.meta[key.lower()] = values["content"]
        if tag == "script":
            self._capture = (
                values.get("type", "").lower() == "application/json"
                or "data-sjs" in values
            )
            self._parts = []

    def handle_data(self, data):
        if self._capture:
            self._parts.append(data)

    def handle_endtag(self, tag):
        if tag == "script" and self._capture:
            self.json_scripts.append("".join(self._parts))
            self._parts = []
            self._capture = False


def opener():
    proxy = os.environ.get("HTTPS_PROXY") or os.environ.get("https_proxy")
    if proxy:
        return build_opener(ProxyHandler({"http": proxy, "https": proxy}))
    return build_opener()


def fetch(url):
    req = Request(url, headers={
        "User-Agent": UA,
        "Accept": "text/html,application/xhtml+xml,*/*;q=0.8",
        "Accept-Language": "en-US,en;q=0.8",
    })
    with opener().open(req, timeout=30) as resp:
        return resp.geturl(), resp.read().decode("utf-8", "replace")


def post_id_from_url(url):
    path = urlsplit(url).path
    for pattern in POST_PATHS:
        m = pattern.search(path)
        if m:
            return m.group(1)
    return ""


def walk(value):
    pending = [value]
    while pending:
        cur = pending.pop()
        if isinstance(cur, dict):
            yield cur
            pending.extend(cur.values())
        elif isinstance(cur, list):
            pending.extend(cur)
        elif isinstance(cur, str) and cur.lstrip().startswith(("{", "[")):
            try:
                pending.append(json.loads(cur))
            except (json.JSONDecodeError, RecursionError):
                continue


def media_url(value, base):
    if not isinstance(value, str) or not value.strip():
        return None
    cleaned = html.unescape(value.strip()).replace("\\/", "/")
    try:
        absolute = urljoin(base, cleaned)
        parsed = urlsplit(absolute)
    except ValueError:
        return None
    host = (parsed.hostname or "").lower()
    if parsed.scheme.lower() != "https" or parsed.username or parsed.password:
        return None
    if not any(host == s or host.endswith("." + s) for s in MEDIA_SUFFIXES):
        return None
    return absolute


def best_image(media, base):
    """Largest image_versions2 candidate, or None. Videos are skipped:
    their image_versions2 is just the cover frame."""
    if media.get("video_versions") or media.get("video_url"):
        return None
    if media.get("media_type") == 2:  # 1=image, 2=video, 8=carousel
        return None
    versions = media.get("image_versions2")
    candidates = versions.get("candidates") if isinstance(versions, dict) else None
    best = None
    if isinstance(candidates, list):
        for cand in candidates:
            if not isinstance(cand, dict):
                continue
            url = media_url(cand.get("url"), base)
            if not url:
                continue
            area = (cand.get("width") or 0) * (cand.get("height") or 0)
            if best is None or area > best[0]:
                best = (area, url)
    return best[1] if best else None


def select_images(blocks, target_id, base):
    for block in blocks:
        try:
            root = json.loads(block)
        except (json.JSONDecodeError, TypeError, RecursionError):
            continue
        for item in walk(root):
            if (item.get("code") or item.get("shortcode")) != target_id:
                continue
            carousel = item.get("carousel_media")
            items = carousel if isinstance(carousel, list) else [item]
            urls = [u for m in items if isinstance(m, dict)
                    for u in [best_image(m, base)] if u]
            if urls:
                return urls
    return []


def download(url, dest):
    req = Request(url, headers={"User-Agent": UA,
                                 "Referer": "https://www.threads.com/"})
    with opener().open(req, timeout=60) as resp:
        data = resp.read()
        ctype = resp.headers.get_content_type()
    if not data or not ctype.startswith("image/"):
        return False
    ext = {"image/jpeg": ".jpg", "image/png": ".png",
           "image/webp": ".webp", "image/gif": ".gif"}.get(ctype, ".jpg")
    dest = dest.with_suffix(ext)
    if dest.exists() and dest.stat().st_size == len(data):
        print(f"  already have {dest.name}")
        return True
    dest.write_bytes(data)
    print(f"  saved {dest.name} ({len(data) // 1024} KB)")
    return True


def main(argv):
    if len(argv) != 3:
        print("usage: threads_img.py <url> <output-dir>")
        return 1
    url, out_dir = argv[1], Path(argv[2])
    out_dir.mkdir(parents=True, exist_ok=True)
    try:
        final_url, page = fetch(url)
    except Exception as exc:
        print(f"  threads image fallback: could not load post ({exc})")
        return 1
    parser = PageParser()
    parser.feed(page)
    target_id = (post_id_from_url(url)
                 or post_id_from_url(parser.meta.get("og:url", ""))
                 or post_id_from_url(final_url))
    if not target_id:
        print("  threads image fallback: could not resolve post id")
        return 1
    urls = select_images(parser.json_scripts, target_id, final_url)
    if not urls:
        og = media_url(parser.meta.get("og:image"), final_url)
        urls = [og] if og else []
    if not urls:
        print("  threads image fallback: no public image found for this post")
        return 1
    print(f"  threads-dlp found no video; downloading {len(urls)} image(s)...")
    ok = 0
    for i, img_url in enumerate(urls, 1):
        dest = out_dir / f"threads_{target_id}_{i}.jpg"
        try:
            ok += 1 if download(img_url, dest) else 0
        except Exception as exc:
            print(f"  image {i} failed: {exc}")
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main(sys.argv))
