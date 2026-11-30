"""Build the bundled A-Z index from Project Gutenberg's own catalogue.

    python tool/gen_az_index.py

Writes assets/catalog/az/<letter>.json.gz — one chunk per letter, plus an
index.json naming them and how many books each holds.

WHY BUNDLED, NOT FETCHED. The Gutendex API this app uses everywhere else
cannot sort or filter alphabetically: `sort` takes only `ascending` /
`descending` (Project Gutenberg ID order) and `popular` (download count),
and it silently ignores parameters it does not know — so `ordering=title`
comes back looking like an answer while being the default order. An A-Z
browser therefore needs an index of its own, and the phone's is baked in
rather than downloaded: a couple of megabytes of app instead of a five
megabyte download, a CSV parser and a thirty-day refresh on a tablet.

The cost is that it is only as current as the last release. Gutenberg adds
a few hundred books a month, so the letters go stale slowly; re-run this
before a release.

Run from the repo root. Needs no packages beyond the standard library.
"""
import csv
import gzip
import io
import json
import os
import re
import sys
import urllib.request

CSV_GZ = "https://www.gutenberg.org/cache/epub/feeds/pg_catalog.csv.gz"
UA = {"User-Agent": "Grimmic/1.0 (personal reader; index build)"}

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(os.path.dirname(HERE), "assets", "catalog", "az")

# the same articles the desktop's A-Z ignores when it files a title
_ARTICLE = re.compile(r"^(?:the|a|an)\s+", re.I)


def alpha_title(title: str) -> str:
    """The title as it files: no leading article, no leading punctuation."""
    t = _ARTICLE.sub("", title.strip())
    t = t.lstrip("\"'([{“‘*—-  ").strip()
    return t or title.strip()


def bucket(title: str) -> str:
    """The letter a title lives under. Everything else lands on '#'."""
    t = alpha_title(title)
    if not t:
        return "#"
    c = t[0].upper()
    return c if "A" <= c <= "Z" else "#"


def person(name: str) -> str:
    """'Austen, Jane, 1775-1817' -> 'Jane Austen'."""
    name = re.sub(r",?\s*\d{3,4}\??\s*-\s*\d{0,4}\??$", "", name).strip()
    if "," in name:
        last, first = name.split(",", 1)
        name = f"{first.strip()} {last.strip()}".strip()
    return re.sub(r"\s+", " ", name).strip()


def fetch() -> str:
    print(f"downloading {CSV_GZ} …")
    req = urllib.request.Request(CSV_GZ, headers=UA)
    with urllib.request.urlopen(req, timeout=180) as r:
        raw = r.read()
    print(f"  {len(raw):,} bytes gzipped")
    text = gzip.decompress(raw).decode("utf-8", "replace")
    print(f"  {len(text):,} characters of CSV")
    return text


def main() -> int:
    text = fetch()
    # csv, not split(',') — the real file quotes commas, semicolons and
    # newlines inside its fields
    rows = csv.DictReader(io.StringIO(text))
    letters: dict[str, list] = {}
    kept = skipped = 0
    for row in rows:
        if (row.get("Type") or "").strip() != "Text":
            continue
        if "en" not in (row.get("Language") or "").split("; "):
            continue
        title = re.sub(r"\s+", " ", (row.get("Title") or "")).strip()
        if not title or len(title) > 90:
            skipped += 1
            continue
        try:
            gid = int((row.get("Text#") or "").strip())
        except ValueError:
            skipped += 1
            continue
        authors = (row.get("Authors") or "").split(";")
        author = person(authors[0]) if authors and authors[0].strip() else ""
        letters.setdefault(bucket(title), []).append([gid, title, author])
        kept += 1

    for books in letters.values():
        books.sort(key=lambda b: (alpha_title(b[1]).casefold(), b[0]))

    os.makedirs(OUT, exist_ok=True)
    for old in os.listdir(OUT):
        os.remove(os.path.join(OUT, old))

    manifest, total = {}, 0
    for letter in sorted(letters):
        name = "hash" if letter == "#" else letter.lower()
        path = os.path.join(OUT, f"{name}.json.gz")
        blob = json.dumps(letters[letter], separators=(",", ":"),
                          ensure_ascii=False).encode("utf-8")
        with open(path, "wb") as f:
            f.write(gzip.compress(blob, 9))
        size = os.path.getsize(path)
        total += size
        manifest[letter] = {"file": f"{name}.json.gz",
                            "count": len(letters[letter])}
        print(f"  {letter}  {len(letters[letter]):>6,} books  {size:>9,} bytes")

    with open(os.path.join(OUT, "index.json"), "w", encoding="utf-8") as f:
        json.dump({"letters": manifest, "books": kept},
                  f, separators=(",", ":"), ensure_ascii=False)

    print(f"\n{kept:,} books, {skipped:,} skipped, "
          f"{total:,} bytes across {len(manifest)} chunks")
    return 0


if __name__ == "__main__":
    sys.exit(main())
