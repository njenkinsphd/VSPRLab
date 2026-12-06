#!/bin/bash
#
# Publish the newest CV to the VSPR Lab website.
#
# Double-click this file in Finder, or run it from a terminal. It finds the
# newest CV in your CV folder, turns it into a PDF, checks the text for things
# that should not be public, drops it into the site as jenkins-cv.pdf, and
# makes a git commit. It does NOT push. Open GitHub Desktop and push when the
# summary looks right.
#
# Two ways it gets a PDF, in order:
#   1. A PDF you exported yourself from Word, sitting in the CV folder and
#      newer than the newest .docx. It uses that as-is.
#   2. LibreOffice, if installed, converting the newest .docx.
# If neither is available it tells you what to do and changes nothing.

set -u

CV_DIR="${CV_DIR:-$HOME/Documents/CV}"
REPO="${REPO:-$HOME/Documents/VSPR Website Landscaping}"
DEST="jenkins-cv.pdf"
MARKER="scripts/.cv-published"

# Strings that must never reach the public site. Add to this list as needed.
BLOCKED='Stamford|Fitchburg'

red()  { printf '\033[31m%s\033[0m\n' "$*"; }
grn()  { printf '\033[32m%s\033[0m\n' "$*"; }
bold() { printf '\033[1m%s\033[0m\n' "$*"; }
fin()  { echo; read -r -p "Press return to close."; }

die() { echo; red "STOPPED: $*"; echo; echo "Nothing was changed."; fin; exit 1; }

sha() {
    if command -v shasum >/dev/null 2>&1; then shasum -a 256 "$1" | cut -d' ' -f1
    else sha256sum "$1" | cut -d' ' -f1; fi
}

echo
bold "Publishing your CV to the VSPR Lab site"
echo

[ -d "$CV_DIR" ]    || die "No CV folder at $CV_DIR"
[ -d "$REPO/.git" ] || die "No git repository at $REPO"

# ---------------------------------------------------------------- find source
# Newest file matching a glob, or empty if there are none. Written as a plain
# loop because `ls -t` with no matches silently lists the current directory
# instead, and macOS xargs has no --no-run-if-empty to prevent that.
# Word leaves ~$ lock files behind; they are not documents.
newest_matching() {
    local dir="$1" pattern="$2" best="" f
    for f in "$dir"/$pattern; do
        [ -f "$f" ] || continue
        case "$(basename "$f")" in '~$'*) continue ;; esac
        if [ -z "$best" ] || [ "$f" -nt "$best" ]; then best="$f"; fi
    done
    printf '%s' "$best"
}

NEWEST_DOCX=$(newest_matching "$CV_DIR" '*.docx')
NEWEST_PDF=$(newest_matching "$CV_DIR" '*.pdf')

[ -n "$NEWEST_DOCX" ] || die "No .docx files found in $CV_DIR"

if [ -n "$NEWEST_PDF" ] && [ "$NEWEST_PDF" -nt "$NEWEST_DOCX" ]; then
    SRC="$NEWEST_PDF"; SRC_IS_PDF=yes
else
    SRC="$NEWEST_DOCX"; SRC_IS_PDF=no
fi
echo "Newest CV:        $(basename "$SRC")"

# -------------------------------------------------------- already published?
# Compare the SOURCE, not the built PDF. LibreOffice stamps a fresh creation
# date into every export, so two runs over an unchanged document produce
# different bytes and a byte-compare would commit noise every time.
SRC_HASH=$(sha "$SRC")
if [ -f "$REPO/$MARKER" ] && [ -f "$REPO/$DEST" ] \
   && [ "$(cat "$REPO/$MARKER")" = "$SRC_HASH" ]; then
    echo
    grn "That version is already published. Nothing to do."
    fin; exit 0
fi

# ------------------------------------------------------------ privacy check
if [ "$SRC_IS_PDF" = no ]; then
    python3 - "$SRC" "$BLOCKED" <<'PY' || die "Privacy check failed. See above."
import re, sys, zipfile
path, blocked = sys.argv[1], sys.argv[2]
try:
    with zipfile.ZipFile(path) as z:
        xml = z.read("word/document.xml").decode("utf-8", "replace")
except Exception as exc:
    print("  could not read the document: %s" % exc); sys.exit(1)
text = re.sub(r"<[^>]+>", " ", xml)
hits = sorted(set(m.group(0) for m in re.finditer(blocked, text, re.I)))
if hits:
    print("  found text that should not be published: %s" % ", ".join(hits))
    sys.exit(1)
print("  privacy check passed")
PY
else
    echo "  privacy check skipped: you supplied the PDF yourself, so check it"
fi

# ------------------------------------------------------------------- make pdf
TMPDIR_CV=$(mktemp -d) || die "Could not make a temporary folder."
TMP_PDF="$TMPDIR_CV/cv.pdf"
trap 'rm -rf "$TMPDIR_CV"' EXIT

if [ "$SRC_IS_PDF" = yes ]; then
    echo "Using your own export, unchanged."
    cp "$SRC" "$TMP_PDF" || die "Could not copy that PDF."
else
    SOFFICE=""
    for c in /Applications/LibreOffice.app/Contents/MacOS/soffice \
             "$(command -v soffice || true)" "$(command -v libreoffice || true)"; do
        [ -n "$c" ] && [ -x "$c" ] && SOFFICE="$c" && break
    done
    if [ -z "$SOFFICE" ]; then
        echo
        red "No PDF to use, and LibreOffice is not installed."
        echo
        echo "Either:"
        echo "  a) Open the CV in Word, File > Save As > PDF, save it into"
        echo "     $CV_DIR, then run this again. It will pick the PDF up."
        echo "  b) Install LibreOffice once, and this becomes one step:"
        echo "     brew install --cask libreoffice"
        fin; exit 1
    fi
    echo "Converting with LibreOffice. This takes a few seconds."
    "$SOFFICE" --headless --convert-to pdf --outdir "$TMPDIR_CV" "$SRC" >/dev/null 2>&1
    PRODUCED=$(newest_matching "$TMPDIR_CV" '*.pdf')
    [ -n "$PRODUCED" ] || die "LibreOffice did not produce a PDF."
    [ "$PRODUCED" = "$TMP_PDF" ] || mv "$PRODUCED" "$TMP_PDF"
fi

# A real CV is not 5 KB. A near-empty file means the conversion went wrong.
SIZE=$(wc -c < "$TMP_PDF" | tr -d ' ')
[ "$SIZE" -gt 50000 ] || die "The PDF is only ${SIZE} bytes, so the conversion failed."
head -c 5 "$TMP_PDF" | grep -q '%PDF' || die "That file is not a PDF."
printf 'PDF looks good:   %s KB\n' "$((SIZE / 1024))"

# ----------------------------------------------------------------- install
cd "$REPO" || die "Could not enter $REPO"

# Fail here rather than halfway through a commit with raw git output.
git config user.email >/dev/null 2>&1 || git config --global user.email >/dev/null 2>&1 \
    || die "git has no email configured. Open GitHub Desktop once, or run:
    git config --global user.name  \"Nathaniel D. M. Jenkins\"
    git config --global user.email \"njenkins5@wisc.edu\""

cp "$TMP_PDF" "$DEST"               || die "Could not write $DEST"
printf '%s' "$SRC_HASH" > "$MARKER" || die "Could not write $MARKER"

git add "$DEST" "$MARKER"           || die "git add failed"

STAMP=$(date '+%B %-d, %Y')
git commit -q -m "Update published CV ($STAMP)" || die "git commit failed"

# Surface anything newly added to the CV that might belong in the news feed.
# This only proposes; it never edits news.json or publishes anything.
if [ "$SRC_IS_PDF" = no ]; then
    echo
    bold "Checking the CV for anything worth posting as news"
    python3 scripts/cv_news.py "$SRC" || true
fi

echo
grn "Committed: $(git log --oneline -1)"
echo
bold "Next step: open GitHub Desktop and push."
echo "The site updates about a minute after that."
fin
