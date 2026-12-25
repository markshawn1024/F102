#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
dtd="/Applications/Final Cut Pro Creator Studio.app/Contents/Frameworks/Interchange.framework/Versions/A/Resources/FCPXMLv1_10.dtd"
if [ ! -f "$dtd" ]; then dtd="/Applications/Final Cut Pro.app/Contents/Frameworks/Interchange.framework/Versions/A/Resources/FCPXMLv1_10.dtd"; fi
if [ -f "$dtd" ]; then mkdir -p .build; ln -sf "$dtd" .build/fcp.dtd; fi
root=${1:-artifacts/Samples/C}
if ! find "$root" -type f \( -name '*.xml' -o -name '*.fcpxml' \) -print | grep -q .; then echo "没有 XML 样张"; exit 1; fi
find "$root" -name '*.xml' -o -name '*.fcpxml' | while IFS= read -r f; do
  xmllint --noout "$f"
  if [[ "$f" == *.fcpxml ]] && [ -f "$dtd" ]; then
    xmllint --noout --dtdvalid .build/fcp.dtd "$f"
    echo "FCPXML DTD OK $f"
  else
    echo "XML OK $f"
  fi
done
