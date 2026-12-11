#!/usr/bin/env bash
# Downloads Rubik (Arabic) + Montserrat (Latin) + Instrument Serif (the logo) — all SIL Open Font License — into assets/fonts.
# Run once from mobile/:  bash scripts/fetch_fonts.sh   (needs python3; installs fonttools if missing)
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p assets/fonts

# Rubik ships upstream as one variable font (wght 300–900) with Arabic.
# Flutter picks weights reliably only from static files, so the five weights
# the app uses are cut from it with fontTools' instancer.
curl -fsSL "https://raw.githubusercontent.com/google/fonts/main/ofl/rubik/Rubik%5Bwght%5D.ttf" -o /tmp/Rubik-VF.ttf
python3 -c "import fontTools" 2>/dev/null || python3 -m pip install --quiet fonttools
for pair in Regular:400 Medium:500 SemiBold:600 Bold:700 ExtraBold:800; do
  name=${pair%%:*}; wght=${pair##*:}
  python3 -m fontTools.varLib.instancer /tmp/Rubik-VF.ttf "wght=$wght" --static --update-name-table -q -o "assets/fonts/Rubik-$name.ttf"
done
python3 - <<'PY'
from fontTools.ttLib import TTFont
cmap = TTFont("assets/fonts/Rubik-Regular.ttf").getBestCmap()
assert all(ord(c) in cmap for c in "ميتيديامرحباً"), "Rubik download has no Arabic glyphs"
print("Rubik: Arabic glyphs present")
PY

# Montserrat ships as a variable font upstream; static instances come from the
# official Montserrat repository.
MBASE="https://raw.githubusercontent.com/JulietaUla/Montserrat/master/fonts/ttf"
for w in Regular Medium SemiBold Bold; do
  curl -fsSL "$MBASE/Montserrat-$w.ttf" -o "assets/fonts/Montserrat-$w.ttf"
done
# Instrument Serif: the logo, the name "Meetedia" (Latin only; Regular + Italic)
for s in Regular Italic; do
  curl -fsSL "https://raw.githubusercontent.com/google/fonts/main/ofl/instrumentserif/InstrumentSerif-$s.ttf" -o "assets/fonts/InstrumentSerif-$s.ttf"
done
rm -f assets/fonts/Tajawal-*.ttf assets/fonts/GreatVibes-*.ttf  # earlier fonts no longer used
echo "Fonts ready in assets/fonts"
