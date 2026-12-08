#!/usr/bin/env bash
# Verifica que solo QSymInfrastructure depende de Firebase, que solo usa los productos
# autorizados y que la versión fijada coincide con Package.resolved.
set -euo pipefail

allowed='["FirebaseAuth","FirebaseCore","FirebaseFirestore"]'
resolved="QSym.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved"
out="build/ci"; mkdir -p "$out"

(cd Packages/QSymKit && swift package dump-package) > "$out/package-dump.json"

# Productos de Firebase por target.
jq -r '.targets[] | {name, fb: [.dependencies[] | .product? // empty | select(.[1] == "firebase-ios-sdk") | .[0]] } | select(.fb | length > 0) | "\(.name)\t\(.fb | sort | join(","))"' \
  "$out/package-dump.json" | tee "$out/firebase-usage.tsv"

bad_targets=$(cut -f1 "$out/firebase-usage.tsv" | grep -vxE 'QSymInfrastructure|QSymInfrastructureTests' || true)
if [[ -n "$bad_targets" ]]; then
  echo "::error::Targets con Firebase fuera de Infrastructure: $bad_targets"; exit 1
fi
bad_products=$(jq -r --argjson ok "$allowed" '.targets[].dependencies[] | .product? // empty | select(.[1] == "firebase-ios-sdk") | .[0] | select(. as $p | $ok | index($p) | not)' "$out/package-dump.json" | sort -u)
if [[ -n "$bad_products" ]]; then
  echo "::error::Productos de Firebase no autorizados: $bad_products"; exit 1
fi

declared=$(jq -r '.dependencies[] | .sourceControl[0] | select(.location.remote[0].urlString | test("firebase-ios-sdk")) | .requirement.exact[0]' "$out/package-dump.json")
pinned=$(jq -r '.pins[] | select(.identity == "firebase-ios-sdk") | .state.version' "$resolved")
echo "firebase-ios-sdk declarado: $declared · resuelto: $pinned"
if [[ "$declared" != "$pinned" ]]; then
  echo "::error::Package.resolved ($pinned) no coincide con la versión declarada ($declared)."; exit 1
fi

{
  echo "### Dependencias"
  echo "Firebase declarado **$declared** (exacto) · resuelto **$pinned**"
  echo
  echo "| Paquete | Versión | Revisión |"
  echo "| --- | --- | --- |"
  jq -r '.pins[] | "| \(.identity) | \(.state.version // .state.branch // "-") | `\(.state.revision[0:12])` |"' "$resolved"
  echo
  echo "Uso de productos Firebase por target:"
  echo
  sed 's/^/- /; s/\t/: /' "$out/firebase-usage.tsv"
} >> "${GITHUB_STEP_SUMMARY:-/dev/stdout}"
