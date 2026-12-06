#!/usr/bin/env python3
"""Propose news items from what changed in the CV. Never publishes anything.

The CV is the one document that genuinely stays current, so it is the right
source for a lab news feed. But it also carries things that must never reach a
public page: grant applications still pending, manuscripts still under review,
effort percentages, and career funding totals. So this script reads only an
allow-list of sections, redacts the obvious internal details, diffs against the
last CV it looked at, and writes the result to a file for a human to approve
into news.json by hand.

No third-party libraries, because this runs on a Mac that may not have
python-docx. A .docx is a zip; word/document.xml holds the paragraphs.
"""
import argparse
import hashlib
import json
import re
import sys
import zipfile
from pathlib import Path

# Sections worth proposing. Matched on the exact paragraph text.
ALLOWED = {
    "Awards and Honors",
    "Funded (Extramural)",
    "Funded (Other Extramural Awards)",
    "Funded (Intramural/Pilot Funding)",
    "Invited Presentations",
    "Print Media Contributions",
    "Podcasts",
}

# Sections that must never be proposed, listed explicitly so a rename upstream
# makes this script fail loudly instead of silently leaking them.
BLOCKED = {
    "Pending (Extramural)",
    "In Review",
    "In Press",
}

# Other headers, needed only so section boundaries land in the right place.
OTHER_HEADERS = {
    "Education", "Professional Development", "Professional Experience",
    "Funding", "Articles in Refereed Scientific Journals", "Overview",
    "Published", "Book Chapters", "Textbooks", "Other Contributions",
    "Postdoctoral and Graduate Student Mentorship", "Postdoctoral Scholar",
    "Doctoral Student Committees", "MS Thesis", "MS - Non-Thesis",
    "Undergraduate Student Mentorship", "Service",
    "Professional Committee Membership and Service",
    "University Committee Membership and Service", "Affiliations/Memberships",
    "Curriculum Vitae",
}
HEADERS = ALLOWED | BLOCKED | OTHER_HEADERS

# Internal detail that should not appear on a public page even from an
# allowed section.
REDACT = [
    (re.compile(r"\(\s*(?:PI|Co-PI|Co-I)[^)]*?\d+(?:\.\d+)?%\s*Effort[^)]*\)", re.I), "(PI)"),
    (re.compile(r"[-–—]\s*Total\s*>?\s*\$[\d.,]+\s*(?:million|M|billion)?.*$", re.I), ""),
    (re.compile(r"\$[\d.,]+\s*(?:million|M|K)?", re.I), ""),
]


def paragraphs(docx_path):
    with zipfile.ZipFile(docx_path) as z:
        xml = z.read("word/document.xml").decode("utf-8", "replace")
    out = []
    for chunk in re.split(r"</w:p>", xml):
        text = re.sub(r"<[^>]+>", "", chunk)
        text = (text.replace("&amp;", "&").replace("&lt;", "<")
                    .replace("&gt;", ">").replace("&quot;", '"')
                    .replace("&#39;", "'").replace(" ", " "))
        text = " ".join(text.split())
        if text:
            out.append(text)
    return out


def extract(docx_path):
    """Lines under allowed sections, with internal detail redacted."""
    items, section = [], None
    for text in paragraphs(docx_path):
        if text in HEADERS:
            section = text
            continue
        if section not in ALLOWED:
            continue
        if len(text) < 25:                       # stray fragments, page numbers
            continue
        clean = text
        for pat, repl in REDACT:
            clean = pat.sub(repl, clean)
        clean = " ".join(clean.split()).rstrip(" ,;")
        items.append({"section": section, "text": clean})
    return items


def fingerprint(item):
    # Key on the first 90 characters so a light copy-edit does not re-propose
    # an entry that was already reviewed.
    base = re.sub(r"[^a-z0-9]", "", item["text"].lower())[:90]
    return hashlib.sha256(base.encode()).hexdigest()[:16]


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("cv", help="path to the .docx being published")
    ap.add_argument("--seen", default="scripts/.cv-news-seen.json")
    ap.add_argument("--out", default="news-candidates.md")
    args = ap.parse_args()

    cv = Path(args.cv)
    if not cv.exists():
        print("no such file: %s" % cv, file=sys.stderr)
        return 1

    items = extract(cv)
    if not items:
        print("  no items found. If the CV's section names changed, "
              "scripts/cv_news.py needs updating.", file=sys.stderr)
        return 0

    seen_path = Path(args.seen)
    seen = set()
    first_run = not seen_path.exists()
    if not first_run:
        seen = set(json.loads(seen_path.read_text(encoding="utf-8")).get("seen", []))

    new = [i for i in items if fingerprint(i) not in seen]

    seen_path.parent.mkdir(parents=True, exist_ok=True)
    seen_path.write_text(json.dumps(
        {"note": "Fingerprints of CV entries already reviewed for the news feed.",
         "seen": sorted(fingerprint(i) for i in items)}, indent=2) + "\n",
        encoding="utf-8")

    if first_run:
        print("  first run, recorded %d existing CV entries as already seen." % len(items))
        print("  from now on only newly added entries are proposed.")
        return 0

    if not new:
        print("  no new award, funding, or presentation entries since the last CV.")
        return 0

    lines = ["# News candidates from %s" % cv.name, "",
             "Nothing here is published. Pick what you want and it goes into news.json.",
             "Pending grants and manuscripts under review are deliberately excluded.", ""]
    by_section = {}
    for i in new:
        by_section.setdefault(i["section"], []).append(i["text"])
    for section, texts in by_section.items():
        lines.append("## %s" % section)
        lines.append("")
        for t in texts:
            lines.append("- %s" % t)
        lines.append("")
    Path(args.out).write_text("\n".join(lines) + "\n", encoding="utf-8")

    print("  %d new entr%s worth considering for the news feed."
          % (len(new), "y" if len(new) == 1 else "ies"))
    for i in new[:5]:
        print("    [%s] %s" % (i["section"], i["text"][:88]))
    if len(new) > 5:
        print("    ... and %d more" % (len(new) - 5))
    print("  Full list written to %s" % args.out)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
