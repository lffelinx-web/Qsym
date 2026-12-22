#!/usr/bin/env python3
"""I-20 · Métricas de una repetición y agregado por brazo (K3-011, condición 4).

Mide la concurrencia efectiva, no la configurada, por dos vías independientes:
  1. consola de Swift Testing con marcas de tiempo (◇ started / ✔ passed / ✘ failed / ➜ skipped);
  2. eventos I20J emitidos por la instrumentación pasiva (suite_start/suite_end, case_start/case_end,
     measure, heartbeat, probe_*), con reloj interno del proceso de pruebas.

Subcomandos:
  rep LOG [--tests N] [--json SALIDA] [--md SALIDA]
      Analiza el proceso de Swift Testing que ejecutó N pruebas (por omisión, 65: la batería de
      integración) y produce las métricas M1–M6 de la repetición.
  aggregate DIRECTORIO --job N [--md SALIDA] [--json SALIDA]
      Exige exactamente las 4 repeticiones del job N en su orden ABBA, con aislamiento, veredicto y
      medición válidos; agrega por brazo (C12, C4). Sale con 1 si el experimento no es válido.
  probes LOG [--json SALIDA]
      Valida las sondas: limpieza confirmada en cada una y cancelación medida y clasificada.
  width LOG_SIN_LIMITE LOG_CON_LIMITE [--limit 4] [--json SALIDA]
      Calibración P-WIDTH: confirma si el límite nativo (M1) actúa en el runtime real. Si no es
      concluyente (registros ausentes, casos ≠ 8, sin eventos), decide M2.

Solo usa la biblioteca estándar. No imprime nombres de usuario, UID, tokens ni rutas personales:
solo nombres de prueba, etiquetas fijas y duraciones.
"""
from __future__ import annotations

import argparse
import json
import re
import statistics
import sys
from datetime import datetime, timezone
from pathlib import Path

TS = re.compile(r"^(\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d+)?)Z ")
RUN_START = re.compile(r"◇ Test run started\.")
RUN_END = re.compile(r"(✔|✘) Test run with (\d+) tests? in (\d+) suites? (passed|failed)(?: after ([\d.]+) seconds)?")
EVENT = re.compile(r"(◇|✔|✘|➜) (Test|Suite) (\"(?:[^\"\\]|\\.)*\"|[^\s]+(?:\([^)]*\))?) (started|passed|failed|skipped)")
I20J = re.compile(r"I20J (\{.*\})\s*$")
RESTART = "Restarting after unexpected exit"


def parse_ts(line: str) -> float | None:
    m = TS.match(line)
    if not m:
        return None
    raw = m.group(1)
    if "." in raw:
        head, frac = raw.split(".")
        raw = f"{head}.{(frac + '000000')[:6]}"
        fmt = "%Y-%m-%dT%H:%M:%S.%f"
    else:
        fmt = "%Y-%m-%dT%H:%M:%S"
    return datetime.strptime(raw, fmt).replace(tzinfo=timezone.utc).timestamp()


def pct(values: list[float], q: float) -> float | None:
    if not values:
        return None
    s = sorted(values)
    k = max(0, min(len(s) - 1, round(q * (len(s) - 1))))
    return round(s[k], 1)


def sweep(intervals: list[tuple[float, float]]) -> dict:
    """Pico y media ponderada en el tiempo de intervalos [inicio, fin)."""
    if not intervals:
        return {"peak": 0, "mean": 0.0, "span_s": 0.0, "n": 0}
    points = []
    for a, b in intervals:
        points.append((a, 1))
        points.append((max(a, b), -1))
    points.sort(key=lambda p: (p[0], p[1]))  # los cierres antes que las aperturas en el mismo instante
    cur = peak = 0
    area = 0.0
    last = points[0][0]
    for t, d in points:
        area += cur * (t - last)
        last = t
        cur += d
        peak = max(peak, cur)
    span = points[-1][0] - points[0][0]
    return {"peak": peak, "mean": round(area / span, 2) if span > 0 else float(peak), "span_s": round(span, 1), "n": len(intervals)}


def blocks(lines: list[str]) -> list[dict]:
    """Divide el registro en procesos de Swift Testing (◇ Test run started … Test run with N tests)."""
    out, cur = [], None
    for i, line in enumerate(lines):
        if RUN_START.search(line):
            cur = {"start": i}
        m = RUN_END.search(line)
        if m and cur is not None:
            cur.update(end=i, tests=int(m.group(2)), suites=int(m.group(3)), status=m.group(4),
                       seconds=float(m.group(5)) if m.group(5) else None)
            out.append(cur)
            cur = None
    return out


def console_metrics(lines: list[str]) -> dict:
    open_: dict[tuple[str, str], list[float]] = {}
    spans: dict[str, list[tuple[float, float]]] = {"Test": [], "Suite": []}
    outcomes = {"passed": 0, "failed": 0, "skipped": 0}
    suite_rows, untimed = [], 0
    for line in lines:
        m = EVENT.search(line)
        if not m or RUN_START.search(line):  # «◇ Test run started.» no es una prueba
            continue
        t = parse_ts(line)
        if t is None:
            untimed += 1
            continue
        _, kind, name, verb = m.groups()
        key = (kind, name)
        if verb == "started":
            open_.setdefault(key, []).append(t)
            continue
        if kind == "Test":
            outcomes[verb] = outcomes.get(verb, 0) + 1
        starts = open_.get(key) or []
        if starts:
            a = starts.pop(0)
            spans[kind].append((a, t))
            if kind == "Suite":
                suite_rows.append({"suite": name.strip('"'), "s": round(t - a, 1), "outcome": verb})
    tests = sweep(spans["Test"])
    suites = sweep(spans["Suite"])
    test_durations = [b - a for a, b in spans["Test"]]
    return {
        "timestamps": untimed == 0,
        "tests_in_flight": tests,
        "suites_in_flight": suites,
        "test_outcomes": outcomes,
        "test_seconds_p50": pct(test_durations, 0.5),
        "test_seconds_p95": pct(test_durations, 0.95),
        "test_seconds_max": round(max(test_durations), 1) if test_durations else None,
        "suites": sorted(suite_rows, key=lambda r: -r["s"]),
        "unclosed": sum(len(v) for v in open_.values()),
    }


def i20_metrics(lines: list[str]) -> dict:
    events = []
    for line in lines:
        m = I20J.search(line)
        if not m:
            continue
        try:
            events.append(json.loads(m.group(1)))
        except json.JSONDecodeError:
            events.append({"kind": "invalid"})
    by_label: dict[str, list[dict]] = {}
    suites_peak = cases_peak = cases_started = cases_ended = suites_started = suites_ended = 0
    suite_names: set[str] = set()
    suite_waits, lag_max, lag_p99 = [], [], []
    probes, invalid = [], 0
    for e in events:
        k = e.get("kind")
        if k == "invalid":
            invalid += 1
        elif k == "measure":
            by_label.setdefault(str(e.get("label")), []).append(e)
        elif k == "suite_start":
            suites_started += 1
            suite_names.add(str(e.get("suite")))
            suites_peak = max(suites_peak, int(e.get("suites_in_flight", 0)))
            if "wait_ms" in e:
                suite_waits.append(float(e["wait_ms"]))
        elif k == "suite_end":
            suites_ended += 1
        elif k == "case_start":
            cases_started += 1
            cases_peak = max(cases_peak, int(e.get("cases_in_flight", 0)))
        elif k == "case_end":
            cases_ended += 1
        elif k == "heartbeat":
            lag_max.append(float(e.get("lag_max_ms", 0)))
            lag_p99.append(float(e.get("lag_p99_ms", 0)))
        elif isinstance(k, str) and k.startswith("probe"):
            probes.append(e)
    labels = {}
    for label, rows in sorted(by_label.items()):
        ms = [float(r.get("ms", 0)) for r in rows]
        errors: dict[str, int] = {}
        for r in rows:
            if r.get("outcome") != "ok":
                tag = str(r.get("error", "desconocido"))
                errors[tag] = errors.get(tag, 0) + 1
        labels[label] = {
            "n": len(rows), "p50_ms": pct(ms, 0.5), "p95_ms": pct(ms, 0.95), "max_ms": round(max(ms), 1),
            "errors": errors,
            "suites_in_flight_max": max(int(r.get("suites_in_flight", 0)) for r in rows),
            "cases_in_flight_max": max(int(r.get("cases_in_flight", 0)) for r in rows),
        }
    return {
        "events": len(events),
        "invalid_events": invalid,
        "suites_in_flight_peak": suites_peak,
        "cases_in_flight_peak": cases_peak,
        "cases_started": cases_started,
        "cases_ended": cases_ended,
        "suites_started": suites_started,
        "suites_ended": suites_ended,
        "distinct_suites": len(suite_names),
        "suite_wait_ms_max": round(max(suite_waits), 1) if suite_waits else None,
        "event_loop_lag_ms_max": round(max(lag_max), 1) if lag_max else None,
        "event_loop_lag_ms_p99_max": round(max(lag_p99), 1) if lag_p99 else None,
        "measures": labels,
        "probes": probes,
    }


def rep(log: Path, tests: int) -> dict:
    lines = log.read_text(encoding="utf-8", errors="replace").splitlines()
    found = [b for b in blocks(lines) if b["tests"] == tests]
    result: dict = {"log": log.name, "expected_tests": tests, "restarts": sum(RESTART in l for l in lines)}
    if len(found) != 1:
        result["error"] = f"se esperaba exactamente un proceso con {tests} pruebas y hay {len(found)}"
        return result
    b = found[0]
    body = lines[b["start"]: b["end"] + 1]
    result.update(process={k: b[k] for k in ("tests", "suites", "status", "seconds")},
                  console=console_metrics(body), i20=i20_metrics(body))
    # M1–M6 del protocolo (I20-STABILIZATION-PROPOSAL-002).
    c, j = result["console"], result["i20"]
    create = j["measures"].get("createIdentity.total", {})
    result["m"] = {
        "M1_total_s": b["seconds"],
        "M2_failed_tests": c["test_outcomes"].get("failed", 0),
        "M3_createIdentity_p95_ms": create.get("p95_ms"),
        "M3_createIdentity_max_ms": create.get("max_ms"),
        "M4_timeouts": sum(n for t, n in create.get("errors", {}).items() if "timedOut" in t),
        # I20J mide dentro del límite; la consola anuncia «started» antes de esperar turno (ver measurement).
        "M5_suites_in_flight_peak": j["suites_in_flight_peak"] or c["suites_in_flight"]["peak"],
        "M5_tests_in_flight_peak": j["cases_in_flight_peak"] or c["tests_in_flight"]["peak"],
        "M5_suites_in_flight_mean": c["suites_in_flight"]["mean"],
        "M6_event_loop_lag_ms_max": j["event_loop_lag_ms_max"],
    }
    result["measurement"] = measurement(b, c, j)
    return result


SUITE_PEAK_TOLERANCE = 1


def measurement(b: dict, c: dict, j: dict) -> dict:
    """OBS-A2L-01: la medición de concurrencia solo es utilizable si está completa, no es cero y las dos
    fuentes (consola con marcas de tiempo y eventos I20J del proceso) existen y son coherentes.

    Swift Testing 6.3 (Runner._runStep) anuncia «started» ANTES de aplicar los ámbitos y el límite nativo:
    con M2 la consola abre las 12 suites aunque esperen turno, y con M1 abre pruebas que aún esperan. Por eso
    la consola puede ver más suites que I20J, nunca menos; arm_valid exige la igualdad donde sí debe darse."""
    problems = []
    tests, suites = b["tests"], b["suites"]
    peaks = {
        "console_suites": c["suites_in_flight"]["peak"], "console_tests": c["tests_in_flight"]["peak"],
        "i20_suites": j["suites_in_flight_peak"], "i20_cases": j["cases_in_flight_peak"],
    }
    if not c["timestamps"]:
        problems.append("consola sin marcas de tiempo")
    if c["unclosed"]:
        problems.append(f"consola: {c['unclosed']} pruebas o suites sin cierre")
    closed = sum(c["test_outcomes"].get(k, 0) for k in ("passed", "failed", "skipped"))
    if closed != tests:
        problems.append(f"consola: {closed} pruebas cerradas de {tests}")
    if c["suites_in_flight"]["n"] != suites:
        problems.append(f"consola: {c['suites_in_flight']['n']} suites medidas de {suites}")
    if j["events"] == 0:
        problems.append("sin eventos I20J (traza ausente)")
    if j["invalid_events"]:
        problems.append(f"{j['invalid_events']} eventos I20J inválidos")
    if j["suites_started"] != suites or j["suites_ended"] != suites or j["distinct_suites"] != suites:
        problems.append(f"I20J: suites iniciadas {j['suites_started']}, terminadas {j['suites_ended']}, "
                        f"distintas {j['distinct_suites']} (esperadas {suites})")
    if j["cases_started"] < tests or j["cases_ended"] != j["cases_started"]:
        problems.append(f"I20J: casos iniciados {j['cases_started']}, terminados {j['cases_ended']} (mínimo {tests})")
    for name, value in peaks.items():
        if not value or value < 1:
            problems.append(f"pico {name} ausente o cero")
    if peaks["i20_suites"] - peaks["console_suites"] > SUITE_PEAK_TOLERANCE:
        problems.append(f"fuentes discrepantes: pico de suites I20J {peaks['i20_suites']} "
                        f"mayor que en consola {peaks['console_suites']} (tolerancia {SUITE_PEAK_TOLERANCE})")
    return {"valid": not problems, "problems": problems, "peaks": peaks}


def rep_md(r: dict) -> str:
    if "error" in r:
        return f"### {r['log']}\n\nERROR: {r['error']}\n"
    m, c = r["m"], r["console"]
    out = [f"### {r['log']}", "", "| métrica | valor |", "|---|---|"]
    out += [f"| {k} | {v if v is not None else '—'} |" for k, v in m.items()]
    out += [f"| relanzamientos de xcodebuild | {r['restarts']} |",
            f"| marcas de tiempo en consola | {'sí' if c['timestamps'] else 'no'} |", "",
            "| suite | s | resultado |", "|---|---|---|"]
    out += [f"| {s['suite']} | {s['s']} | {s['outcome']} |" for s in c["suites"]]
    if r["i20"]["measures"]:
        out += ["", "| etiqueta (I20J) | n | p50 ms | p95 ms | máx ms | errores |", "|---|---|---|---|---|---|"]
        for label, s in r["i20"]["measures"].items():
            errs = ", ".join(f"{k}×{v}" for k, v in s["errors"].items()) or "—"
            out.append(f"| {label} | {s['n']} | {s['p50_ms']} | {s['p95_ms']} | {s['max_ms']} | {errs} |")
    return "\n".join(out) + "\n"


def arm_valid(arm: str, mechanism: str, metrics: dict) -> tuple[bool, str]:
    """Un brazo solo es válido si la medición es utilizable y las fuentes muestran la concurrencia
    solicitada. Nunca acepta ceros ni ausencias.
      C12   > 4 suites en ambas fuentes, que además coinciden.
      C4/M2 ≤ 4 suites según I20J y ≤ 4 PRUEBAS según la consola: las suites son .serialized (una prueba a
            la vez) y sus pruebas no se anuncian hasta tener turno, así que la consola lo confirma por su cuenta.
      C4/M1 ≤ 4 casos según I20J. La consola anuncia pruebas que aún esperan: solo se exige que coincida en
            las suites, que M1 no limita. El límite nativo se confirma aparte, con P-WIDTH."""
    meas = metrics.get("measurement") if isinstance(metrics, dict) else None
    if not meas:
        return False, "medición ausente"
    if not meas.get("valid"):
        return False, "medición no utilizable: " + "; ".join(meas.get("problems", []))
    p = meas["peaks"]
    agree = abs(p["console_suites"] - p["i20_suites"]) <= SUITE_PEAK_TOLERANCE
    if arm == "C4" and mechanism == "m2":
        ok = 1 <= p["i20_suites"] <= 4 and 1 <= p["console_tests"] <= 4
        return ok, f"pico de suites I20J {p['i20_suites']} / de pruebas consola {p['console_tests']} (exigido 1–4 con M2)"
    if arm == "C4" and mechanism == "m1":
        if not agree:
            return False, f"fuentes discrepantes: pico de suites consola {p['console_suites']} / I20J {p['i20_suites']}"
        ok = 1 <= p["i20_cases"] <= 4
        return ok, f"pico de casos I20J {p['i20_cases']} (exigido 1–4 con M1; consola anuncia {p['console_tests']})"
    if arm == "C12":
        if not agree:
            return False, f"fuentes discrepantes: pico de suites consola {p['console_suites']} / I20J {p['i20_suites']}"
        ok = p["console_suites"] > 4 and p["i20_suites"] > 4
        return ok, f"pico de suites consola {p['console_suites']} / I20J {p['i20_suites']} (exigido > 4 para C12)"
    return False, f"brazo o mecanismo desconocido: {arm}/{mechanism}"


SEQUENCES = {1: ["C12", "C4", "C4", "C12"], 2: ["C4", "C12", "C12", "C4"], 3: ["C12", "C4", "C4", "C12"]}
ARM_RC_INVALID = {"124", "30", "31", "99"}


def aggregate(root: Path, sequence: list[str]) -> dict:
    """OBS-A2L-01/03: exige exactamente las repeticiones previstas, en su orden, todas presentes,
    aisladas, con veredicto conforme (los fallos de prueba son datos) y medición válida."""
    expected = [f"{i}-{arm}" for i, arm in enumerate(sequence, 1)]
    present = sorted(p.name for p in root.iterdir() if p.is_dir()) if root.is_dir() else []
    problems = []
    if present != expected:
        problems.append(f"repeticiones presentes {present}, previstas {expected} en ese orden")
    reps = []
    for n, name in enumerate(expected, 1):
        d = root / name
        mf, vf, cf = d / "metrics.json", d / "verdict.json", d / "rep.json"
        row = {"rep": name, "arm": sequence[n - 1]}
        missing = [f.name for f in (mf, vf, cf) if not f.exists()]
        if missing:
            row["error"] = "faltan " + ", ".join(missing)
            problems.append(f"{name}: {row['error']}")
            reps.append(row)
            continue
        try:
            meta, metrics, verdict = (json.loads(f.read_text()) for f in (cf, mf, vf))
        except json.JSONDecodeError:
            row["error"] = "JSON inválido"
            problems.append(f"{name}: JSON inválido")
            reps.append(row)
            continue
        row.update(mechanism=meta.get("mechanism"), verdict=verdict.get("verdict"), isolation=meta.get("isolation"),
                   rc=str(meta.get("rc")))
        if meta.get("arm") != sequence[n - 1] or meta.get("rep") != n:
            problems.append(f"{name}: rep.json dice repetición {meta.get('rep')} brazo {meta.get('arm')}")
        if row["isolation"] != "conforme":
            problems.append(f"{name}: aislamiento {row['isolation']}")
        if row["rc"] in ARM_RC_INVALID:
            problems.append(f"{name}: rc {row['rc']} (vigilante, aislamiento o ausente)")
        if row["verdict"] not in ("conforme", "conforme_con_fallos"):
            problems.append(f"{name}: veredicto {row['verdict']}")
        if "m" not in metrics:
            row["error"] = metrics.get("error", "métricas ausentes")
            problems.append(f"{name}: {row['error']}")
        else:
            row["m"] = metrics["m"]
        ok, why = arm_valid(row["arm"], row.get("mechanism", ""), metrics)
        row.update(arm_valid=ok, arm_valid_reason=why)
        if not ok:
            problems.append(f"{name}: brazo no válido · {why}")
        reps.append(row)
    arms: dict[str, dict] = {}
    for arm in ("C12", "C4"):
        rows = [r for r in reps if r.get("arm") == arm and "m" in r]
        valid = [r for r in rows if r.get("arm_valid") and r.get("verdict") in ("conforme", "conforme_con_fallos")]
        create = [r["m"]["M3_createIdentity_p95_ms"] for r in valid if r["m"].get("M3_createIdentity_p95_ms") is not None]
        arms[arm] = {
            "reps": len(rows), "valid_reps": len(valid),
            "reps_with_failures": sum(1 for r in valid if r["m"]["M2_failed_tests"] > 0),
            "timeouts": sum(r["m"]["M4_timeouts"] for r in valid),
            "total_s_median": statistics.median([r["m"]["M1_total_s"] for r in valid if r["m"]["M1_total_s"]]) if valid else None,
            "createIdentity_p95_ms_median": statistics.median(create) if create else None,
        }
    return {"sequence": sequence, "experiment_valid": not problems, "problems": problems, "reps": reps, "arms": arms,
            "note": "Descriptivo. Los fallos de prueba de los brazos son datos. No atribuye causa: I-20 sigue abierta."}


PROBE_CLEANUPS = ("P-MUTEX", "P-AUTH", "P-TXN")
CANCEL_OPS = ("auth.signInAnonymously", "firestore.runTransaction", "firestore.getDocument.server")
CANCEL_OUTCOMES = {"cancelled", "timed_out", "completed_despite_cancel", "failed_other"}
# K3-013: estado final de los recursos, comprobado campo a campo (no basta «confirmed»): operaciones
# drenadas, sesiones comprobadas después del drenaje, operaciones vivas y apps registradas al final.
FINAL_STATE = ("pending_operations", "sessions_open", "pending_final", "apps_remaining")


def final_state_problems(name: str, e: dict) -> list:
    return [f"{name}: estado final {k}={e.get(k)} (exigido 0)" for k in FINAL_STATE if e.get(k) != 0]


def probes(log: Path) -> dict:
    """OBS-A2L-04: las sondas solo son válidas con limpieza confirmada en cada una y, en P-CANCEL,
    con una cancelación realmente medida y su resultado clasificado (plazo agotado ≠ cancelación)."""
    lines = log.read_text(encoding="utf-8", errors="replace").splitlines() if log.exists() else []
    events = i20_metrics(lines)["probes"]
    problems = []
    for probe in PROBE_CLEANUPS:
        rows = [e for e in events if e.get("kind") == "probe_cleanup" and e.get("probe") == probe]
        if len(rows) != 1:
            problems.append(f"{probe}: {len(rows)} eventos de limpieza (exigido 1)")
        elif rows[0].get("confirmed") is not True:
            problems.append(f"{probe}: limpieza no confirmada")
        else:
            problems += final_state_problems(probe, rows[0])
    for op in CANCEL_OPS:
        rows = [e for e in events if e.get("kind") == "probe_cancel" and e.get("op") == op]
        if len(rows) != 1:
            problems.append(f"P-CANCEL {op}: {len(rows)} eventos (exigido 1)")
            continue
        e = rows[0]
        if e.get("cancel_outcome") not in CANCEL_OUTCOMES:
            problems.append(f"P-CANCEL {op}: cancelación no medida ({e.get('cancel_outcome')})")
        if e.get("cleanup_confirmed") is not True:
            problems.append(f"P-CANCEL {op}: limpieza no confirmada")
        if e.get("valid") is not True:
            problems.append(f"P-CANCEL {op}: sonda no válida")
        problems += final_state_problems(f"P-CANCEL {op}", e)
    return {"valid": not problems, "problems": problems, "events": len(events)}


def aggregate_md(a: dict) -> str:
    out = ["| rep | brazo | mecanismo | veredicto | válido | motivo | M1 s | fallos | p95 createIdentity ms | timeouts | pico suites | pico casos |",
           "|---|---|---|---|---|---|---|---|---|---|---|---|"]
    for r in a["reps"]:
        if "m" not in r:
            out.append(f"| {r['rep']} | {r.get('arm', '—')} | {r.get('mechanism', '—')} | {r.get('verdict', '—')} | no | {r.get('error')} | | | | | | |")
            continue
        m = r["m"]
        out.append(f"| {r['rep']} | {r['arm']} | {r['mechanism']} | {r['verdict']} | {'sí' if r['arm_valid'] else 'NO'} | {r['arm_valid_reason']} | "
                   f"{m['M1_total_s']} | {m['M2_failed_tests']} | {m['M3_createIdentity_p95_ms']} | {m['M4_timeouts']} | "
                   f"{m['M5_suites_in_flight_peak']} | {m['M5_tests_in_flight_peak']} |")
    out += ["", "| brazo | reps | válidas | con fallos | timeouts | mediana M1 s | mediana p95 createIdentity ms |", "|---|---|---|---|---|---|---|"]
    for arm, s in a["arms"].items():
        out.append(f"| {arm} | {s['reps']} | {s['valid_reps']} | {s['reps_with_failures']} | {s['timeouts']} | {s['total_s_median']} | {s['createIdentity_p95_ms_median']} |")
    out += ["", f"**Experimento {'VÁLIDO' if a['experiment_valid'] else 'NO VÁLIDO'}** · secuencia prevista {' '.join(a['sequence'])}"]
    out += [f"- {p}" for p in a["problems"]]
    out += ["", a["note"]]
    return "\n".join(out) + "\n"


def width(unlimited: Path, limited: Path, limit: int) -> dict:
    """P-WIDTH: 1 prueba parametrizada con 8 casos de 1,5 s. Swift Testing la cuenta como 1 prueba
    («Test run with 1 test»); los casos se cuentan con los eventos case_start de I20J."""
    def peak(path: Path) -> dict:
        if not path.exists():
            return {"cases_started": 0, "cases_in_flight_peak": 0, "events": 0, "process_seconds": None, "processes": 0}
        lines = path.read_text(encoding="utf-8", errors="replace").splitlines()
        j = i20_metrics(lines)
        started = j["cases_started"]
        procs = [b for b in blocks(lines) if b["tests"] == 1]
        return {"cases_started": started, "cases_in_flight_peak": j["cases_in_flight_peak"], "events": j["events"],
                "process_seconds": procs[0]["seconds"] if len(procs) == 1 else None, "processes": len(procs)}
    a, b = peak(unlimited), peak(limited)
    usable = all(x["cases_started"] == 8 and x["processes"] == 1 for x in (a, b))
    confirmed = usable and a["cases_in_flight_peak"] > limit and 1 <= b["cases_in_flight_peak"] <= limit
    return {"unlimited": a, "limited": b, "limit": limit, "usable": usable, "m1_confirmed": confirmed,
            "decision": "M1" if confirmed else "M2",
            "reason": ("el límite nativo reduce el pico de casos en curso" if confirmed else
                       "calibración no concluyente o el límite nativo no actúa: se usa M2")}


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest="cmd", required=True)
    p = sub.add_parser("rep"); p.add_argument("log", type=Path); p.add_argument("--tests", type=int, default=65)
    p.add_argument("--json", type=Path); p.add_argument("--md", type=Path)
    p = sub.add_parser("aggregate"); p.add_argument("root", type=Path); p.add_argument("--job", type=int, required=True, choices=(1, 2, 3))
    p.add_argument("--json", type=Path); p.add_argument("--md", type=Path)
    p = sub.add_parser("width"); p.add_argument("unlimited", type=Path); p.add_argument("limited", type=Path)
    p.add_argument("--limit", type=int, default=4); p.add_argument("--json", type=Path)
    p = sub.add_parser("probes"); p.add_argument("log", type=Path); p.add_argument("--json", type=Path)
    args = ap.parse_args()
    if args.cmd == "rep":
        r = rep(args.log, args.tests)
        text, failed = rep_md(r), "error" in r
    elif args.cmd == "aggregate":
        r = aggregate(args.root, SEQUENCES[args.job])
        text, failed = aggregate_md(r), not r["experiment_valid"]
    elif args.cmd == "probes":
        r = probes(args.log)
        text, failed = json.dumps(r, ensure_ascii=False, indent=2) + "\n", not r["valid"]
    else:
        r = width(args.unlimited, args.limited, args.limit)
        text, failed = json.dumps(r, ensure_ascii=False, indent=2) + "\n", False
    if getattr(args, "json", None):
        args.json.write_text(json.dumps(r, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    if getattr(args, "md", None):
        args.md.write_text(text, encoding="utf-8")
    sys.stdout.write(text)
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
