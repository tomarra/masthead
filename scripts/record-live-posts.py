#!/usr/bin/env python3 -I
"""Records what tomarra.com shows for every post, for PreviewKit's "every post previews
cleanly" test (the M1 gate). For each URL in SiteKit's sitemap fixture it saves the title,
the date and read-time text, and the visible text of div.post__content.

Run after scripts/update-site-fixtures.sh:
    python3 -I scripts/record-live-posts.py
"""
import json
import pathlib
import re
import sys
import urllib.request
from html.parser import HTMLParser

ROOT = pathlib.Path(__file__).resolve().parent.parent
SITEMAP = ROOT / "Packages/SiteKit/Tests/Fixtures/sitemap-post-urls.txt"
OUT = ROOT / "Packages/PreviewKit/Tests/PreviewKitTests/Fixtures/live-posts.json"
VOID = {"area", "base", "br", "col", "embed", "hr", "img", "input", "link", "meta", "source", "track", "wbr"}


class PostPage(HTMLParser):
    def __init__(self):
        super().__init__(convert_charrefs=True)
        self.stack = []          # open elements, each (tag, role)
        self.skip = 0            # inside script/style
        self.parts = {"content": [], "title": [], "date": [], "minutes": []}

    def role(self, attrs):
        classes = (dict(attrs).get("class") or "").split()
        for name, key in (("post__content", "content"), ("post__title", "title"),
                          ("post__date", "date"), ("post__minutes", "minutes")):
            if name in classes:
                return key
        return None

    def handle_starttag(self, tag, attrs):
        if tag in VOID:
            return
        self.stack.append((tag, self.role(attrs)))
        if tag in ("script", "style"):
            self.skip += 1

    def handle_endtag(self, tag):
        if tag in VOID:
            return
        while self.stack:
            open_tag, _ = self.stack.pop()
            if open_tag in ("script", "style"):
                self.skip -= 1
            if open_tag == tag:
                break

    def handle_data(self, data):
        if self.skip:
            return
        for _, role in reversed(self.stack):
            if role:
                self.parts[role].append(data)
                break

    def result(self):
        return {k: " ".join("".join(v).split()) for k, v in self.parts.items()}


def main():
    urls = [u for u in SITEMAP.read_text().split("\n") if u]
    posts = {}
    for url in urls:
        with urllib.request.urlopen(url, timeout=30) as response:
            page = PostPage()
            page.feed(response.read().decode("utf-8"))
        result = page.result()
        if not result["content"]:
            sys.exit(f"no post__content in {url}")
        path = re.sub(r"^https://tomarra\.com", "", url)
        posts[path] = result
        print(f"{len(result['content'].split()):6d} words  {path}")
    OUT.write_text(json.dumps(posts, indent=1, ensure_ascii=False, sort_keys=True) + "\n")
    print(f"wrote {len(posts)} posts to {OUT.relative_to(ROOT)}")


main()
