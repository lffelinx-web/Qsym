#!/bin/bash
# CM-005 · Comprobaciones previas en Codemagic. Compatible con Bash 3.2 (macOS). Derivado de preflight.sh (CM-004).
# Uso: cm005-preflight.sh compilar|experimento
# Detiene la ejecución antes de gastar minutos si la rama, las credenciales, el código probado,
# el entorno o el aislamiento no son los previstos. Nunca imprime valores de credenciales.
# Se lanza con cm005-step.sh: su salida se revisa antes de llegar a la consola.
set -uo pipefail
mode="${1:-}"; [[ "$mode" == compilar || "$mode" == experimento ]] || { echo "Uso: cm005-preflight.sh compilar|experimento"; exit 2; }
fail=0
bad() { echo "ERROR: $1"; fail=1; }

# 1. Rama y copia de trabajo.
[[ "${CM_BRANCH:-}" == "${CM005_BRANCH:?}" ]] || bad "rama no autorizada: ${CM_BRANCH:-desconocida}"
[[ ! -e build/ci && ! -e build/DerivedData ]] || bad "hay restos de otra compilación: la máquina no parte de cero"
changes=$(git status --porcelain -- IntegrationTests UITests Packages QSym QSym.xcodeproj IntegrationHost Config \
  scripts firebase firebase.c0-draft.json codemagic.yaml 2>&1)
[[ -z "$changes" ]] || bad "la copia de trabajo tiene cambios"

# CM-005C está bloqueada en el borrador: solo se abre con un cambio aprobado después de CM-005B.
[[ "$mode" == compilar || "${CM005C_AUTORIZADA:-no}" == si ]] || bad "CM-005C no está autorizada (CM005C_AUTORIZADA)"

# 2. Credenciales: los nombres de distribute.yml y los habituales de Codemagic y Firebase.
for name in APPLE_TEAM_ID APPLE_DIST_CERT_P12_BASE64 APPLE_DIST_CERT_P12_PASSWORD GH_TOKEN \
            ASC_KEY_ID ASC_ISSUER_ID ASC_KEY_P8 QSYM_GOOGLE_SERVICE_INFO_BASE64 \
            FIREBASE_TOKEN GOOGLE_APPLICATION_CREDENTIALS \
            CM_CERTIFICATE CM_CERTIFICATE_PASSWORD CM_PROVISIONING_PROFILE \
            CERTIFICATE_PRIVATE_KEY APP_STORE_CONNECT_PRIVATE_KEY \
            APP_STORE_CONNECT_KEY_IDENTIFIER APP_STORE_CONNECT_ISSUER_ID; do
  [[ -z "${!name:-}" ]] || bad "credencial presente: ${name}"
done
# Sesiones guardadas de Firebase CLI o Google Cloud: el emulador no las necesita.
store="$HOME/.config/configstore/firebase-tools.json"
if [[ -e "$store" ]] && ! jq -e '(.tokens == null) and (.user == null) and ((.additionalAccounts // []) == [])' "$store" >/dev/null 2>&1; then
  bad "Firebase CLI tiene una sesión guardada o ilegible"
fi
[[ ! -e "$HOME/.config/gcloud/application_default_credentials.json" ]] || bad "hay credenciales de Google Cloud en la máquina"

# 3. El código probado es el aprobado: app, reglas, scripts de la CI y pruebas de interfaz de main f00fab6; IntegrationTests, el de CM-005A-R002.
while read -r path expected; do
  actual=$(git rev-parse "HEAD:$path" 2>/dev/null) || actual=ausente
  [[ "$actual" == "$expected" ]] || bad "contenido distinto del aprobado: ${path}"
done <<'PINS'
IntegrationTests a860d53f3f91640d5ef87a9b827a34c7a88a6228
UITests d9d05b1b1578acf417ffee970aadd651dda03403
Packages d0247b469d582c55863243be70b1d7ee78536977
QSym e3ae76b051d3dea025605b0263c7720c1617e9e5
QSym.xcodeproj 1898f2eb7409d3057e81f82f3563f0389dbd5fd0
IntegrationHost 31f915f0620ce3b0ed6679842931048df2538de3
Config d93039728698bbb0888c16499cae3a7f9731e0d0
scripts/ci 5a19d90ec478df41ab46fbdbdc62d49e75108f4c
firebase c3f6116ee3feb412471764041e2f96cc7871557e
firebase.c0-draft.json 72a7494393f71c81b93c3113cf129e0c0004cf40
PINS

# 4. Nada que altere la configuración de las pruebas desde fuera del repositorio.
[[ "${QSYM_CONFIGURATION:-}" == Debug ]] || bad "QSYM_CONFIGURATION debe ser Debug"
[[ "$mode" == compilar || "${QSYM_REQUIRE_NO_SKIPS:-}" == 1 ]] || bad "QSYM_REQUIRE_NO_SKIPS debe ser 1"
[[ "${QSYM_ALLOW_PACKAGE_UPDATE:-}" == 0 ]] || bad "QSYM_ALLOW_PACKAGE_UPDATE debe ser 0"
[[ "$mode" == compilar || "${FIREBASE_TOOLS_VERSION:-}" == 15.38.1 ]] || bad "FIREBASE_TOOLS_VERSION debe ser 15.38.1"
[[ -z "${QSYM_TEST_FIREBASE_CONFIG:-}" ]] || bad "QSYM_TEST_FIREBASE_CONFIG no debe definirse"
extra=$(compgen -e | grep -E '^TEST_RUNNER_' || true)
[[ -z "$extra" ]] || bad "variables TEST_RUNNER_ ajenas al script de pruebas"

# 5. Herramientas. Swift, SDK y Xcode exactos; Java y Node, la misma versión mayor que la CI.
xcode_info=$(xcodebuild -version 2>&1); swift_info=$(swift --version 2>&1); java_info=$(java -version 2>&1)
xcode=$(awk '/^Xcode/ {print $2}' <<< "$xcode_info")
build=$(awk '/^Build version/ {print $3}' <<< "$xcode_info")
swift_v=$(sed -nE 's/.*Swift version ([0-9.]+).*/\1/p' <<< "$swift_info")
sdk=$(xcrun --sdk iphonesimulator --show-sdk-version 2>/dev/null)
java_v=$(sed -nE 's/.*version "([0-9.]+).*/\1/p' <<< "$java_info")
node_v=$(node --version 2>/dev/null | sed -nE 's/^(v[0-9.]+).*/\1/p')
check() { if [[ "$2" == "$3" ]]; then echo "OK: $1 = $2"; else bad "$1 = ${2:-ausente}; se esperaba $3"; fi; }
check "Xcode" "$xcode ($build)" "26.6 (17F113)"
check "Swift" "$swift_v" "6.3.3"
check "SDK del simulador" "$sdk" "26.5"
check "Arquitectura" "$(uname -m)" "arm64"
if [[ "$mode" == experimento ]]; then
check "Java (versión mayor)" "${java_v%%.*}" "21"
check "Node (versión mayor)" "${node_v%%.*}" "v24"
fi

# 6. Aislamiento: ningún proceso ocupa los puertos del emulador.
if [[ "$mode" == compilar ]]; then
  echo "OK: sin emulador en esta etapa"
elif command -v lsof >/dev/null 2>&1; then
  for port in 9099 8080 9150 4400 4500; do
    if lsof -nP -iTCP:"$port" -sTCP:LISTEN >/dev/null 2>&1; then bad "puerto ${port} ocupado"; fi
  done
else
  bad "lsof no disponible: no se puede comprobar el aislamiento"
fi

{
  echo "etapa=${mode}"
  echo "commit=$(git rev-parse HEAD)"
  echo "macos=$(sw_vers -productVersion) ($(sw_vers -buildVersion))"
  echo "cpu=$(sysctl -n machdep.cpu.brand_string)"
  echo "nucleos=$(sysctl -n hw.ncpu)"
  echo "memoria_bytes=$(sysctl -n hw.memsize)"
  echo "bash=${BASH_VERSION}"
  echo "xcode=${xcode} (${build})"
  echo "swift=${swift_v}"
  echo "sdk=${sdk}"
  echo "java=${java_v}"
  echo "node=${node_v}"
  echo "firebase_tools=${FIREBASE_TOOLS_VERSION:-}"
}
[[ $fail -eq 0 ]] && echo "Comprobaciones previas superadas."
exit $fail
