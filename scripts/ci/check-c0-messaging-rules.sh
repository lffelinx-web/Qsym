#!/usr/bin/env bash
# C0–C4 (SPEC-001-C rev. 3) · Reglas de mensajería candidatas, solo en el emulador (demo-qsym):
#   0. La candidata coincide con su huella (firebase/drafts/001-c/firestore.rules.sha256, C4).
#   1. El borrador de reglas = reglas de identidad aprobadas + bloque 001-C (nada más cambia).
#   2. Ningún archivo de despliegue (firebase.json, firebase.deny-all.json) apunta al borrador.
#   3. Estructura del borrador de índices (§7).
#   4. En el emulador con la candidata: compila, humo de identidad + mensajería
#      (smoke-test --expect messaging), batería de C0 y batería negativa de C4.
#   4b. Ensayo de despliegue y reversión con estado (candidata → identidad → denegación total → candidata).
#   5. Sonda de compilación: ¿admite AsyncThrowingStream un error tipado? (§15 P7, informativa).
# Nunca contacta el proyecto remoto.
set -euo pipefail
FIREBASE_TOOLS_VERSION="${FIREBASE_TOOLS_VERSION:-15.38.1}"
DRAFT=firebase/drafts/001-c/firestore.rules
INDEXES=firebase/drafts/001-c/firestore.indexes.json
mkdir -p build/ci
status=0
hash() { (sha256sum "$1" 2>/dev/null || shasum -a 256 "$1") | cut -d' ' -f1; }

[[ "$(hash firebase/firestore.rules)" == "$(tr -d '[:space:]' < firebase/firestore.rules.sha256)" ]] \
  || { echo "::error::firestore.rules no coincide con su huella aprobada."; exit 1; }
if [[ "$(hash "$DRAFT")" == "$(tr -d '[:space:]' < "$DRAFT.sha256")" ]]; then
  echo "✅ Candidata 001-C = huella $(cut -c1-12 < "$DRAFT.sha256")…"
else
  echo "::error::La candidata 001-C no coincide con su huella ($DRAFT.sha256)."; exit 1
fi

# 1. Sin el bloque 001-C (y la línea en blanco que lo sigue), el borrador es idéntico a las reglas aprobadas.
awk '/^    \/\/ >>> 001-C BORRADOR C0/{skip=1} skip&&/^    \/\/ <<< 001-C BORRADOR C0$/{skip=0; drop=1; next} skip{next} drop&&/^$/{drop=0; next} {drop=0; print}' \
  "$DRAFT" > build/ci/c0-draft-without-block.rules
if cmp -s firebase/firestore.rules build/ci/c0-draft-without-block.rules; then
  echo "✅ Borrador = reglas de identidad aprobadas + bloque 001-C"
else
  echo "::error::El borrador modifica las reglas de identidad aprobadas:"; diff firebase/firestore.rules build/ci/c0-draft-without-block.rules || true; status=1
fi
[[ "$(grep -c '>>> 001-C BORRADOR C0' "$DRAFT")" == 1 && "$(grep -c '<<< 001-C BORRADOR C0' "$DRAFT")" == 1 ]] \
  && echo "✅ Un único bloque 001-C" || { echo "::error::Marcadores del bloque 001-C incorrectos."; status=1; }
tr -s ' \n' ' ' < "$DRAFT" | grep -qE 'match /\{document=\*\*\} \{ allow read, write: if false; \} \} \}\s*$' \
  && echo "✅ El borrador conserva la denegación final" || { echo "::error::El borrador perdió la denegación final."; status=1; }
grep -nE 'allow[^;]*:\s*if\s+true\s*;' "$DRAFT" && { echo "::error::Regla permisiva en el borrador."; status=1; }
sed -n '/>>> 001-C BORRADOR C0/,/<<< 001-C BORRADOR C0/p' "$DRAFT" | grep -nE '\b(update|delete|write)\b' | grep -E 'allow' \
  && { echo "::error::El bloque 001-C permite update, delete o write."; status=1; } || echo "✅ El bloque 001-C no permite update, delete ni write"

# 2. El borrador no está en ninguna configuración de despliegue.
if grep -l 'drafts/001-c' firebase.json firebase.deny-all.json >/dev/null 2>&1; then
  echo "::error::Una configuración de despliegue apunta al borrador 001-C."; status=1
else echo "✅ firebase.json y firebase.deny-all.json siguen sin el borrador"; fi

# 3. Índices (§7). El emulador NO exige índices: su validación remota es la precisión P6 (C5).
jq -e '
  (.indexes | length == 1)
  and (.indexes[0].collectionGroup == "conversations" and .indexes[0].queryScope == "COLLECTION")
  and (.indexes[0].fields == [{"fieldPath":"members","arrayConfig":"CONTAINS"},{"fieldPath":"createdAt","order":"DESCENDING"}])
  and (.fieldOverrides == [{"collectionGroup":"messages","fieldPath":"body","indexes":[]}])' "$INDEXES" >/dev/null \
  && echo "✅ Índices: compuesto de conversations (members CONTAINS + createdAt DESC) y exención de messages.body" \
  || { echo "::error::El borrador de índices no coincide con §7."; status=1; }

# 4. Emulador con el borrador.
echo "::group::C0 · Emulador con el borrador 001-C"
npx --yes "firebase-tools@${FIREBASE_TOOLS_VERSION}" emulators:exec --config firebase.c0-draft.json \
  --only auth,firestore --project demo-qsym \
  "scripts/ci/check-rules-compile.sh && scripts/remote/smoke-test.sh --emulator --expect messaging && scripts/remote/testing/test-c0-messaging-rules.sh && scripts/remote/testing/test-c4-negative-rules.sh" \
  2>&1 | tee build/ci/c0-messaging-rules.log || status=1
echo "::endgroup::"
grep -q '^Reglas compiladas y aplicadas' build/ci/c0-messaging-rules.log || { echo "::error::El borrador no compiló en el emulador."; status=1; }
grep -qE '^Resultado: [0-9]+ correctas, 0 fallidas · ' build/ci/c0-messaging-rules.log \
  && echo "✅ Humo de identidad y mensajería con la candidata: $(grep -E '^Resultado: [0-9]+ correctas, 0 fallidas · ' build/ci/c0-messaging-rules.log | cut -d' ' -f2) correctas" \
  || { echo "::error::Humo de identidad o mensajería fallido con la candidata."; status=1; }
batteries=$(grep -E '^Resultado: [0-9]+ correctas, 0 fallidas$' build/ci/c0-messaging-rules.log | cut -d' ' -f2 | tr '\n' ' ')
if [[ $(wc -w <<<"$batteries") -eq 2 ]]; then
  echo "✅ Batería C0: $(cut -d' ' -f1 <<<"$batteries") correctas · batería negativa C4: $(cut -d' ' -f2 <<<"$batteries") correctas"
else
  echo "::error::Las baterías de mensajería C0 o C4 tienen fallos."; status=1
fi
grep -q '❌' build/ci/c0-messaging-rules.log && status=1
mv -f firestore-debug.log build/ci/c0-firestore-debug.log 2>/dev/null || true

# 4b. Despliegue y reversión con estado, en un emulador nuevo.
echo "::group::C4 · Ensayo de despliegue y reversión de 001-C (emulador)"
npx --yes "firebase-tools@${FIREBASE_TOOLS_VERSION}" emulators:exec --config firebase.c0-draft.json \
  --only auth,firestore --project demo-qsym "scripts/remote/testing/test-c4-rollback.sh" \
  2>&1 | tee build/ci/c4-rollback.log || status=1
echo "::endgroup::"
if grep -q '^Resultado: ensayo de despliegue y reversión de 001-C superado$' build/ci/c4-rollback.log && ! grep -q '❌' build/ci/c4-rollback.log; then
  echo "✅ Despliegue y reversión de 001-C ensayados: candidata → identidad → denegación total → candidata, sin pérdida de datos"
else
  echo "::error::Falló el ensayo de despliegue o reversión de 001-C."; status=1
fi
mv -f firestore-debug.log build/ci/c4-firestore-debug.log 2>/dev/null || true

# 5. Sonda de compilación (informativa: documenta el comportamiento del compilador, no bloquea).
echo "::group::C0 · Sonda: AsyncThrowingStream con error tipado"
probe=scripts/ci/c0-probes/AsyncThrowingStreamTypedFailure.swift
if xcrun swiftc -swift-version 6 -typecheck "$probe" > build/ci/c0-async-probe.log 2>&1; then
  echo "SONDA: AsyncThrowingStream<_, MessagingError> SÍ se puede construir con el compilador actual."
else
  echo "SONDA: AsyncThrowingStream<_, MessagingError> NO se puede construir (confirmado). Diagnóstico:"
  grep -E 'error:' build/ci/c0-async-probe.log | sed 's|^.*/||' | head -5
fi
xcrun swiftc --version 2>&1 | head -1
echo "::endgroup::"

[[ $status -eq 0 ]] && echo "C0–C4 superado en el emulador." || echo "::error::C0–C4 no superado."
exit $status
