#!/usr/bin/env python3
"""Confirma en App Store Connect el certificado de distribución de la firma local y prepara el
perfil de aprovisionamiento App Store de com.lfaz.qsym (API de App Store Connect, clave del equipo).

Uso: asc-profile.py <certificado hoja DER> <directorio de estado>
Entorno: ASC_KEY_ID, ASC_ISSUER_ID, ASC_KEY_PATH (.p8), APPLE_TEAM_ID, [OPENSSL].

1. El certificado debe figurar, con el MISMO contenido DER, entre los certificados de distribución
   vigentes del equipo de la clave de API (prueba de que pertenece al equipo y no está revocado).
2. El identificador de app com.lfaz.qsym debe existir ya en el equipo (no se registra nada).
3. Reutiliza un perfil IOS_APP_STORE activo de com.lfaz.qsym que incluya ese certificado y no caduque
   en 7 días; si no hay ninguno, crea «QSym App Store CI <ID del certificado>» (autorizado por LF'AZ).
   Nunca borra, revoca ni modifica certificados, perfiles ni identificadores existentes.

PRIVACIDAD: nunca lee ni imprime los atributos de nombre del certificado (contienen el del titular).
Escribe <estado>/profile.mobileprovision y <estado>/profile.env (sin secretos).
"""
import base64
import datetime
import json
import os
import plistlib
import subprocess
import sys
import tempfile
import time

API = "https://api.appstoreconnect.apple.com"
BUNDLE = "com.lfaz.qsym"
DIST_TYPES = {"DISTRIBUTION", "IOS_DISTRIBUTION"}


def b64url(data):
    return base64.urlsafe_b64encode(data).rstrip(b"=")


def der_to_raw(sig):
    """Firma ECDSA DER (SEQUENCE{r,s}) → r||s de 32 bytes cada uno (ES256 de JWT)."""
    assert sig[0] == 0x30
    i = 2 if sig[1] < 0x80 else 2 + (sig[1] & 0x7F)
    out = b""
    for _ in range(2):
        assert sig[i] == 0x02
        n = sig[i + 1]
        v = sig[i + 2:i + 2 + n].lstrip(b"\x00")
        out += v.rjust(32, b"\x00")
        i += 2 + n
    return out


def token():
    head = b64url(json.dumps({"alg": "ES256", "kid": os.environ["ASC_KEY_ID"], "typ": "JWT"}).encode())
    now = int(time.time())
    body = b64url(json.dumps({"iss": os.environ["ASC_ISSUER_ID"], "iat": now, "exp": now + 900,
                              "aud": "appstoreconnect-v1"}).encode())
    msg = head + b"." + body
    sig = subprocess.run([os.environ.get("OPENSSL", "openssl"), "dgst", "-sha256", "-sign", os.environ["ASC_KEY_PATH"]],
                         input=msg, capture_output=True, check=True).stdout
    return (msg + b"." + b64url(der_to_raw(sig))).decode()


def is_managed(name):
    """Perfiles gestionados por Xcode o por la firma en la nube: no se reutilizan ni se tocan."""
    return name.startswith(("iOS Team", "XC ", "XC:"))


def profile_plist(content_b64):
    """Plist embebido (sin cifrar) en el CMS del .mobileprovision."""
    raw = base64.b64decode(content_b64 or b"")
    i, j = raw.find(b"<?xml"), raw.rfind(b"</plist>")
    if i < 0 or j < 0:
        return None
    try:
        return plistlib.loads(raw[i:j + len(b"</plist>")])
    except Exception:
        return None


def profile_matches(content_b64, leaf, team):
    """El perfil contiene el certificado del .p12, es del equipo y es exactamente para BUNDLE."""
    pl = profile_plist(content_b64)
    if not pl:
        return False
    ent = pl.get("Entitlements", {})
    return (leaf in [bytes(c) for c in pl.get("DeveloperCertificates", [])]
            and team in pl.get("TeamIdentifier", [])
            and ent.get("application-identifier") == f"{team}.{BUNDLE}"
            and not pl.get("ProvisionedDevices") and not ent.get("get-task-allow"))


def api(method, path, body=None, ok404=False):
    """Petición con curl (almacén de certificados del sistema); el token va por stdin, no en argv.
    -g (--globoff): sin él, curl toma los corchetes de filter[...] como rangos y aborta con
    «bad range» (código 3) sin enviar nada (ejecución 47889766579)."""
    with tempfile.TemporaryDirectory() as d:
        cfg = f'header = "Authorization: Bearer {token()}"\nheader = "Content-Type: application/json"\n'
        args = ["curl", "-g", "-sS", "--max-time", "60", "-K", "-", "-X", method, "-o", f"{d}/out", "-w", "%{http_code}", API + path]
        if body is not None:
            open(f"{d}/body", "w").write(json.dumps(body))
            args[1:1] = ["--data-binary", f"@{d}/body"]
        r = subprocess.run(args, input=cfg.encode(), capture_output=True)
        code = r.stdout.decode().strip()
        data = open(f"{d}/out", "rb").read() if os.path.exists(f"{d}/out") else b""
    if ok404 and r.returncode == 0 and code == "404":
        return None
    if r.returncode != 0 or not code.startswith("2"):
        detail = ""
        try:
            errs = json.loads(data).get("errors", [])
            detail = "; ".join(f"{e.get('code')}: {e.get('title')}" for e in errs)
        except Exception:
            pass
        if r.returncode != 0:
            # El error de curl solo contiene la URL (sin token, que va por stdin) y el motivo.
            err = r.stderr.decode(errors="replace").strip().splitlines()
            detail = (detail + f" curl {r.returncode}: " + (err[0][:160] if err else "")).strip()
        sys.exit(f"❌ App Store Connect {method} {path.split('?')[0]} → HTTP {code or '—'} {detail}")
    return json.loads(data) if data else {}


def parse_date(s):
    return datetime.datetime.fromisoformat(s.replace("Z", "+00:00")) if s else None


def main():
    leaf = open(sys.argv[1], "rb").read()
    state = sys.argv[2]
    team = os.environ["APPLE_TEAM_ID"]
    now = datetime.datetime.now(datetime.timezone.utc)

    # 1. Certificado: mismo DER entre los de distribución del equipo de la clave de API.
    certs = api("GET", "/v1/certificates?filter[certificateType]=DISTRIBUTION,IOS_DISTRIBUTION&limit=200").get("data", [])
    match = [c for c in certs if base64.b64decode(c["attributes"].get("certificateContent") or b"") == leaf]
    if len(match) != 1:
        sys.exit(f"❌ El certificado del .p12 no figura entre los {len(certs)} certificados de distribución vigentes del equipo "
                 "de la clave de API (otro equipo, revocado o caducado). No se firma.")
    cert = match[0]
    ctype = cert["attributes"].get("certificateType")
    cexp = parse_date(cert["attributes"].get("expirationDate"))
    if ctype not in DIST_TYPES or not cexp or cexp <= now:
        sys.exit("❌ El certificado no es de distribución o está caducado según App Store Connect.")
    print(f"✅ Certificado {cert['id']} ({ctype}) registrado en el equipo de la clave de API · vence {cexp.date()}")

    # 2. Identificador de app (debe existir; no se registra).
    bids = api("GET", f"/v1/bundleIds?filter[identifier]={BUNDLE}&filter[platform]=IOS&limit=50").get("data", [])
    bids = [b for b in bids if b["attributes"].get("identifier") == BUNDLE]
    if len(bids) != 1:
        sys.exit(f"❌ {BUNDLE} no está registrado (o está duplicado) en el equipo. No se crea nada.")
    bid = bids[0]
    if bid["attributes"].get("seedId") not in (None, team):
        sys.exit("❌ El identificador de app pertenece a otro prefijo de equipo.")
    print(f"✅ Identificador de app {BUNDLE} registrado ({bid['id']})")

    # 3. Perfil App Store: reutilizar uno propio y válido; si no, crear uno nuevo.
    #    La comprobación se hace sobre el CONTENIDO del perfil (lo que usa la firma), no sobre la
    #    relación /v1/profiles/{id}/certificates, que devuelve 404 para perfiles gestionados por Apple
    #    (ejecución 47901172268). Los gestionados por Xcode o la nube no se reutilizan.
    chosen = None
    for p in api("GET", f"/v1/bundleIds/{bid['id']}/profiles?limit=200").get("data", []):
        a = p["attributes"]
        exp = parse_date(a.get("expirationDate"))
        if a.get("profileType") != "IOS_APP_STORE" or a.get("profileState") != "ACTIVE" or not exp \
                or exp <= now + datetime.timedelta(days=7) or is_managed(a.get("name") or ""):
            continue
        full = api("GET", f"/v1/profiles/{p['id']}", ok404=True)
        if not full:
            print(f"ℹ️ Perfil {p['id']} no accesible por la API: se omite.")
            continue
        if profile_matches(full["data"]["attributes"].get("profileContent"), leaf, team):
            chosen = full["data"]
            break
    if chosen:
        action = "reutilizado"
    else:
        name = f"QSym App Store CI {cert['id']} {now:%Y%m%d}"
        chosen = api("POST", "/v1/profiles", {"data": {
            "type": "profiles",
            "attributes": {"name": name, "profileType": "IOS_APP_STORE"},
            "relationships": {
                "bundleId": {"data": {"type": "bundleIds", "id": bid["id"]}},
                "certificates": {"data": [{"type": "certificates", "id": cert["id"]}]},
            }}})["data"]
        action = "creado"
    a = chosen["attributes"]
    content = base64.b64decode(a.get("profileContent") or b"")
    if not content:
        sys.exit("❌ App Store Connect no devolvió el contenido del perfil.")
    path = os.path.join(state, "profile.mobileprovision")
    with open(path, "wb") as fh:
        fh.write(content)
    with open(os.path.join(state, "profile.env"), "w") as fh:
        fh.write(f"QSYM_PROFILE_UUID={a['uuid']}\nQSYM_PROFILE_ID={chosen['id']}\nQSYM_CERT_ID={cert['id']}\n")
    print(f"✅ Perfil App Store {action}: «{a.get('name')}» · UUID {a['uuid']} · vence {parse_date(a.get('expirationDate')).date()}")


if __name__ == "__main__":
    main()
