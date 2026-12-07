#!/usr/bin/env python3
"""Compara la normalización Unicode (NFC/NFD) del Common Name del certificado de firma con el
CN que aparece en el requisito designado (DR) de un binario. Hipótesis: foro de Apple 855975
y FB24633162 (CN del certificado en NFC; DR escrito en NFD → «does not satisfy its designated
Requirement» → ITMS-90035 en todos los binarios).

Uso: cn-normalization.py <certificado hoja DER> <archivo con la salida de «codesign -d -r-»>
     cn-normalization.py --register <certificado hoja DER>   (solo guarda el nombre en $QSYM_PRIVATE_NAMES)

PRIVACIDAD: nunca imprime el nombre, sus bytes ni su hexadecimal, ni hashes (un hash de un
nombre es atacable por diccionario). Solo indicadores booleanos y recuentos.
Salida: una línea legible y, al final, «VEREDICTO=<código>» para el script que lo invoca.
"""
import os
import re
import sys
import unicodedata

CN_OID = bytes([0x06, 0x03, 0x55, 0x04, 0x03])  # 2.5.4.3 commonName


def der_len(buf, i):
    first = buf[i]
    if first < 0x80:
        return first, i + 1
    n = first & 0x7F
    return int.from_bytes(buf[i + 1:i + 1 + n], "big"), i + 1 + n


def leaf_cn(der):
    """CN de distribución del certificado (el del emisor, Apple WWDR, se descarta)."""
    found, start = [], 0
    while True:
        k = der.find(CN_OID, start)
        if k < 0:
            break
        j = k + len(CN_OID)
        tag = der[j]
        length, v = der_len(der, j + 1)
        value = der[v:v + length]
        if tag in (0x0C, 0x13, 0x14, 0x16, 0x1E):  # UTF8String, PrintableString, T61, IA5, BMP
            found.append((tag, value))
        start = j + 1
    for tag, value in found:
        text = value.decode("utf-16-be" if tag == 0x1E else "utf-8", errors="replace")
        if text.startswith(("Apple Distribution", "iPhone Distribution", "Apple Development", "iPhone Developer")):
            return value, text
    return None, None


def dr_cn(dr_text):
    """CN del DR: forma entre comillas o hexadecimal (0x…), tal como lo imprime codesign."""
    m = re.search(r'leaf\[subject\.CN\]\s*=\s*(?:"((?:[^"\\]|\\.)*)"|0x([0-9A-Fa-f]+))', dr_text)
    if not m:
        return None, None
    # codesign imprime en hexadecimal los CN no ASCII y entre comillas los ASCII.
    raw = bytes.fromhex(m.group(2)) if m.group(2) else m.group(1).encode("utf-8")
    return raw, raw.decode("utf-8", errors="replace")


def describe(s):
    non_ascii = sum(1 for c in s if ord(c) > 0x7F)
    combining = sum(1 for c in s if unicodedata.combining(c))
    nfc = unicodedata.is_normalized("NFC", s)
    nfd = unicodedata.is_normalized("NFD", s)
    return non_ascii, combining, nfc, nfd


def yn(b):
    return "sí" if b else "no"


def register_names(cert):
    """Guarda el nombre del titular (de «Tipo: Nombre (TEAMID)»), en NFC y NFD, SOLO en el archivo
    privado del trabajo ($QSYM_PRIVATE_NAMES); redact.sh lo elimina de todo informe."""
    names_file = os.environ.get("QSYM_PRIVATE_NAMES")
    m = re.match(r"^[^:]+:\s*(.+?)\s*\([A-Z0-9]{10}\)\s*$", cert or "")
    if not (names_file and m):
        return False
    holder = m.group(1)
    variants = {unicodedata.normalize(f, holder) for f in ("NFC", "NFD")}
    old = set()
    if os.path.exists(names_file):
        old = set(open(names_file, encoding="utf-8").read().splitlines())
    with open(names_file, "w", encoding="utf-8") as fh:
        fh.write("\n".join(sorted((old | variants) - {""})) + "\n")
    os.chmod(names_file, 0o600)
    return True


def main():
    if sys.argv[1] == "--register":
        # Solo registra el nombre del certificado DER (firma local, antes de compilar). No imprime nada de él.
        _, cert = leaf_cn(open(sys.argv[2], "rb").read())
        sys.exit(0 if register_names(cert) else 1)
    der = open(sys.argv[1], "rb").read()
    dr = open(sys.argv[2], encoding="utf-8", errors="replace").read()
    cert_raw, cert = leaf_cn(der)
    dr_raw, drs = dr_cn(dr)
    if cert is None:
        print("    CN/DR: no se encontró el CN de la hoja en el certificado\nVEREDICTO=sin-certificado")
        return
    if drs is None:
        uses_cn = "subject.CN" in dr
        print(f"    CN/DR: el DR no compara el CN del certificado (usa CN: {yn(uses_cn)})\nVEREDICTO=dr-sin-cn")
        return
    register_names(cert)
    c_na, c_comb, c_nfc, c_nfd = describe(cert)
    d_na, d_comb, d_nfc, d_nfd = describe(drs)
    same_bytes = cert_raw == dr_raw
    same_nfc = unicodedata.normalize("NFC", cert) == unicodedata.normalize("NFC", drs)
    print(
        f"    CN certificado vs CN del DR: bytes idénticos: {yn(same_bytes)} · equivalentes tras normalizar: {yn(same_nfc)}\n"
        f"      certificado: NFC {yn(c_nfc)} / NFD {yn(c_nfd)} · {c_na} car. no ASCII · {c_comb} marcas combinantes\n"
        f"      DR:          NFC {yn(d_nfc)} / NFD {yn(d_nfd)} · {d_na} car. no ASCII · {d_comb} marcas combinantes"
    )
    if same_bytes:
        verdict = "coinciden"
    elif same_nfc and c_nfc and d_nfd and not d_nfc:
        verdict = "nfc-cert-nfd-dr"
    elif same_nfc:
        verdict = "misma-cadena-otra-normalizacion"
    else:
        verdict = "distintos"
    print(f"VEREDICTO={verdict}")


if __name__ == "__main__":
    main()
