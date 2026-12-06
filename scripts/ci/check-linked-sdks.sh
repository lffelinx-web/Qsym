#!/usr/bin/env bash
# Inspecciona el binario de la app compilada: deben estar Core, Auth y Firestore,
# y no puede haber otros SDK de Firebase/Google (Analytics, Messaging, etc.).
set -euo pipefail

app="build/DerivedData/Build/Products/Debug-iphonesimulator/QSym.app"
out="build/ci"; mkdir -p "$out"
binaries=("$app/QSym")
[[ -f "$app/QSym.debug.dylib" ]] && binaries+=("$app/QSym.debug.dylib")

: > "$out/linked-objc-classes.txt"
for bin in "${binaries[@]}"; do
  nm -U "$bin" 2>/dev/null | sed -nE 's/.*_OBJC_CLASS_\$_((FIR|GUL|GDT|APM|GAI|GTM)[A-Za-z0-9_]*)$/\1/p' >> "$out/linked-objc-classes.txt"
done
sort -u -o "$out/linked-objc-classes.txt" "$out/linked-objc-classes.txt"
echo "Clases ObjC de Firebase/Google enlazadas: $(wc -l < "$out/linked-objc-classes.txt")"

fail=0
for required in FIRApp FIRAuth FIRFirestore; do
  grep -qx "$required" "$out/linked-objc-classes.txt" || { echo "::error::Falta $required en el binario."; fail=1; }
done
# Clases de SDK no autorizados. FIRAnalyticsConfiguration es de FirebaseCore (no de Analytics).
forbidden='^(FIRAnalytics$|FIRAnalyticsConfiguration_|FIRMessaging|FIRCrashlytics|FIRStorage|FIRDatabase|FIRRemoteConfig|FIRFunctions|FIRPerformance|FIRInstallations|FIRAppCheck$|FIRDynamicLinks|FIRInAppMessaging|APM|GAI|GADM)'
leaked=$(grep -E "$forbidden" "$out/linked-objc-classes.txt" || true)
if [[ -n "$leaked" ]]; then
  echo "::error::SDK no autorizados enlazados:"; echo "$leaked"; fail=1
fi
[[ $fail -eq 0 ]] && echo "Solo FirebaseCore, FirebaseAuth y FirebaseFirestore (y sus dependencias transitivas) están enlazados."
exit $fail
