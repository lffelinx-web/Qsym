#!/usr/bin/env python3
"""I-20 · Autopruebas de i20_report.py con registros sintéticos (Ubuntu o macOS, sin Xcode).

Incluye los casos negativos reproducibles de OBS-A2L-01 (medición ausente, incompleta, a cero o con
fuentes discrepantes; repeticiones ausentes, sobrantes o desordenadas) y OBS-A2L-04 (sondas sin
limpieza confirmada o sin cancelación medida).

Uso: python3 -I scripts/ci/i20/test_i20_report.py
"""
from __future__ import annotations

import json
import sys
import tempfile
import unittest
from pathlib import Path

sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).resolve().parent))
import i20_report as r  # noqa: E402


def ts(sec: float) -> str:
    whole = int(sec)
    return f"2026-12-15T01:{whole // 60:02d}:{whole % 60:02d}.{int(round((sec - whole) * 1e6)):06d}Z"


def i20(sec: float, **fields) -> str:
    return f"{ts(sec)} I20J {json.dumps(fields, sort_keys=True, separators=(',', ':'))}"


def run_log(suites: int, per_suite_tests: int, limit: int | None = None, failed: int = 0, measures=(), extra=(),
            trace: bool = True, i20_suite_peak: int | None = None, drop_kinds=(), early: str | None = None) -> str:
    """Proceso de Swift Testing con `suites` suites de pruebas en serie; `limit` suites a la vez
    (None = todas). Emite consola con marcas de tiempo y eventos I20J completos y coherentes.
    `i20_suite_peak` falsea el pico I20J (fuentes discrepantes); `drop_kinds` elimina eventos.
    `early` reproduce el orden real de Swift Testing, que anuncia «started» antes de esperar turno:
    "suites" (M2: la consola abre todas las suites al empezar) o "tests" (M1: abre todas las suites y la
    primera prueba de cada una, y los eventos I20J ven todas las suites en curso)."""
    slots = [1.0] * (limit or suites)
    suite_iv, case_iv = [], []
    for s in range(suites):
        slots.sort()
        start = slots[0]
        for k in range(per_suite_tests):
            a = start + k * 2
            case_iv.append((f"S{s}", f"t{s}_{k}", a, a + 1.5))
        end = start + per_suite_tests * 2
        slots[0] = end + 0.1
        suite_iv.append((f"S{s}", start, end))

    def inflight(ivs, at):
        return sum(1 for iv in ivs if iv[-2] <= at < iv[-1])

    ev = [(0.0, f"{ts(0)} ◇ Test run started.")]
    total = 0
    if early == "tests":  # M1 no retiene las suites: todas empiezan a la vez
        suite_iv = [(name, 1.0, b) for name, _, b in suite_iv]
    for name, a, b in suite_iv:
        shown = 1.0 if early else a
        ev.append((shown, f'{ts(shown)} ◇ Suite "{name}" started.'))
        peak = inflight(suite_iv, a) if i20_suite_peak is None else min(inflight(suite_iv, a), i20_suite_peak)
        ev.append((a, i20(a, kind="suite_start", suite=name, suites_in_flight=peak, wait_ms=0)))
        ev.append((b, f'{ts(b)} ✔ Suite "{name}" passed after {b - a:.1f} seconds.'))
        ev.append((b, i20(b, kind="suite_end", suite=name, suites_in_flight=0)))
    for _, name, a, b in case_iv:
        shown = 1.0 if early == "tests" and name.endswith("_0") else a
        ev.append((shown, f'{ts(shown)} ◇ Test "{name}" started.'))
        ev.append((a, i20(a, kind="case_start", test=name, cases_in_flight=inflight(case_iv, a))))
        word = "failed" if total < failed else "passed"
        ev.append((b, f'{ts(b)} {"✘" if total < failed else "✔"} Test "{name}" {word} after 1.5 seconds.'))
        ev.append((b, i20(b, kind="case_end", test=name, cases_in_flight=0)))
        total += 1
    ev += [(2.0, i20(2, **m)) for m in measures]
    ev += [(3.0, x) for x in extra]
    end = max(b for _, _, b in suite_iv) + 1
    ev.sort(key=lambda p: p[0])
    lines = [x for _, x in ev if trace or " I20J " not in x]
    lines = [x for x in lines if not any(f'"kind":"{k}"' in x for k in drop_kinds)]
    status = "failed" if failed else "passed"
    lines.append(f"{ts(end)} {'✘' if failed else '✔'} Test run with {total} tests in {suites} suites {status} after {end:.3f} seconds.")
    return "\n".join(lines) + "\n"


class Report(unittest.TestCase):
    def setUp(self):
        self.dir = Path(tempfile.mkdtemp())

    def write(self, name: str, text: str) -> Path:
        p = self.dir / name
        p.parent.mkdir(parents=True, exist_ok=True)
        p.write_text(text, encoding="utf-8")
        return p

    def rep(self, name: str, text: str, tests: int) -> dict:
        return r.rep(self.write(name, text), tests)

    # Métricas básicas

    def test_parallel_peak(self):
        rep = self.rep("p.log", "ruido\n" + run_log(12, 2), 24)
        self.assertEqual(rep["m"]["M5_suites_in_flight_peak"], 12)
        self.assertEqual(rep["console"]["suites_in_flight"]["peak"], 12)
        self.assertEqual(rep["console"]["test_outcomes"]["passed"], 24)
        self.assertTrue(rep["measurement"]["valid"], rep["measurement"]["problems"])

    def test_limited_peak(self):
        rep = self.rep("s.log", run_log(12, 2, limit=4), 24)
        self.assertEqual(rep["measurement"]["peaks"]["console_suites"], 4)
        self.assertEqual(rep["measurement"]["peaks"]["i20_suites"], 4)
        self.assertTrue(rep["measurement"]["valid"])

    def test_selects_block_by_test_count(self):
        text = run_log(3, 3, limit=1) + run_log(12, 1)
        rep = self.rep("multi.log", text, 12)
        self.assertNotIn("error", rep)
        self.assertEqual(rep["process"]["suites"], 12)

    def test_missing_block_is_error(self):
        self.assertIn("error", self.rep("none.log", run_log(2, 1), 65))

    def test_duplicate_block_is_error(self):
        self.assertIn("error", self.rep("dup.log", run_log(2, 1) * 2, 2))

    def test_measures_and_timeouts(self):
        measures = [dict(kind="measure", label="createIdentity.total", ms=v, outcome="ok", error="",
                         cases_in_flight=3, suites_in_flight=3) for v in (1000, 2000, 3000)]
        measures.append(dict(kind="measure", label="createIdentity.total", ms=93000, outcome="error",
                             error="IdentityError.timedOut", cases_in_flight=12, suites_in_flight=12))
        rep = self.rep("m.log", run_log(2, 2, failed=1, measures=measures), 4)
        self.assertEqual(rep["m"]["M4_timeouts"], 1)
        self.assertEqual(rep["m"]["M3_createIdentity_max_ms"], 93000)
        self.assertEqual(rep["m"]["M2_failed_tests"], 1)

    # OBS-A2L-01 · mediciones ausentes, incompletas, a cero o discrepantes

    def test_obs01_no_trace_is_invalid(self):
        rep = self.rep("notrace.log", run_log(12, 1, limit=4, trace=False), 12)
        self.assertFalse(rep["measurement"]["valid"])
        ok, why = r.arm_valid("C4", "m2", rep)
        self.assertFalse(ok, why)  # antes: pico 0 ≤ 4 se aceptaba como C4 válido

    def test_obs01_zero_peaks_are_invalid(self):
        # Eventos presentes pero con contadores a cero.
        text = run_log(12, 1, limit=4).replace('"suites_in_flight":', '"suites_in_flight":0,"x":')
        text = text.replace('"cases_in_flight":', '"cases_in_flight":0,"y":')
        rep = self.rep("zero.log", text, 12)
        self.assertFalse(r.arm_valid("C4", "m2", rep)[0])
        self.assertFalse(r.arm_valid("C4", "m1", rep)[0])

    def test_obs01_missing_measurement_is_invalid(self):
        self.assertFalse(r.arm_valid("C4", "m2", {})[0])
        self.assertFalse(r.arm_valid("C4", "m2", {"m": {"M5_suites_in_flight_peak": 0}})[0])
        self.assertFalse(r.arm_valid("C4", "m2", {"error": "sin proceso"})[0])

    def test_obs01_incomplete_events_are_invalid(self):
        for kind in ("suite_end", "case_end", "suite_start"):
            rep = self.rep(f"inc-{kind}.log", run_log(12, 1, limit=4, drop_kinds=(kind,)), 12)
            self.assertFalse(rep["measurement"]["valid"], kind)

    def test_obs01_unclosed_console_is_invalid(self):
        text = run_log(12, 1, limit=4).replace('✔ Suite "S3" passed', 'X Suite "S3" ????')
        self.assertFalse(self.rep("open.log", text, 12)["measurement"]["valid"])

    def test_obs01_untimed_console_is_invalid(self):
        text = "\n".join(l[28:] if l[:4] == "2026" else l for l in run_log(12, 1).splitlines()) + "\n"
        rep = self.rep("untimed.log", text, 12)
        self.assertFalse(rep["measurement"]["valid"])

    def test_obs01_sources_disagree(self):
        # La consola ve 12 suites (y 12 pruebas) en paralelo y los eventos I20J dicen 4: ningún brazo lo acepta.
        rep = self.rep("dis.log", run_log(12, 1, i20_suite_peak=4), 12)
        for arm, mechanism in (("C12", "m2"), ("C4", "m1")):
            ok, why = r.arm_valid(arm, mechanism, rep)
            self.assertFalse(ok)
            self.assertIn("discrepantes", why)
        self.assertFalse(r.arm_valid("C4", "m2", rep)[0])  # la consola ve 12 pruebas a la vez

    def test_obs01_i20_above_console_is_invalid(self):
        # I20J nunca puede ver más suites en curso que las anunciadas por la consola.
        text = run_log(12, 1, limit=4).replace('"suites_in_flight":4', '"suites_in_flight":9')
        rep = self.rep("above.log", text, 12)
        self.assertFalse(rep["measurement"]["valid"])
        self.assertTrue(any("discrepantes" in p for p in rep["measurement"]["problems"]))

    def test_cm006_real_order_m2(self):
        # Orden real con M2: 12 suites anunciadas al empezar, 4 en curso. Es un C4 válido y nunca un C12.
        rep = self.rep("m2.log", run_log(12, 2, limit=4, early="suites"), 24)
        self.assertEqual(rep["measurement"]["peaks"]["console_suites"], 12)
        self.assertEqual(rep["m"]["M5_suites_in_flight_peak"], 4)
        self.assertTrue(r.arm_valid("C4", "m2", rep)[0], r.arm_valid("C4", "m2", rep)[1])
        self.assertFalse(r.arm_valid("C12", "m2", rep)[0])

    def test_cm006_real_order_m1(self):
        # Orden real con M1: 12 suites y 12 pruebas anunciadas, 4 casos en curso.
        rep = self.rep("m1.log", run_log(12, 2, limit=4, early="tests"), 24)
        self.assertGreater(rep["measurement"]["peaks"]["console_tests"], 4)
        self.assertEqual(rep["m"]["M5_tests_in_flight_peak"], 4)
        self.assertTrue(r.arm_valid("C4", "m1", rep)[0], r.arm_valid("C4", "m1", rep)[1])

    def test_cm006_limit_not_applied_is_invalid(self):
        # Si el límite no actúa, ni M1 ni M2 pasan aunque el registro esté completo.
        rep = self.rep("nolimit.log", run_log(12, 2), 24)
        self.assertTrue(rep["measurement"]["valid"])
        self.assertFalse(r.arm_valid("C4", "m1", rep)[0])
        self.assertFalse(r.arm_valid("C4", "m2", rep)[0])

    def test_obs01_arm_conditions_on_both_sources(self):
        c12 = self.rep("c12.log", run_log(12, 1), 12)
        c4 = self.rep("c4.log", run_log(12, 1, limit=4), 12)
        self.assertTrue(r.arm_valid("C12", "m2", c12)[0])
        self.assertTrue(r.arm_valid("C4", "m2", c4)[0])
        self.assertTrue(r.arm_valid("C4", "m1", c4)[0])
        self.assertFalse(r.arm_valid("C4", "m2", c12)[0])
        self.assertFalse(r.arm_valid("C12", "m2", c4)[0])
        self.assertFalse(r.arm_valid("C4", "m3", c4)[0])

    def make_reps(self, root: Path, names, arms=None, verdict="conforme", isolation="conforme", rc="0"):
        for n, name in enumerate(names, 1):
            arm = name.split("-", 1)[1]
            d = root / name
            limit = 4 if arm == "C4" else None
            log = self.write(f"{root.name}/{name}/xcodebuild.log", run_log(12, 1, limit=limit))
            (d / "metrics.json").write_text(json.dumps(r.rep(log, 12)))
            (d / "verdict.json").write_text(json.dumps({"verdict": verdict}))
            (d / "rep.json").write_text(json.dumps({"rep": n, "arm": (arms or {}).get(name, arm), "mechanism": "m2",
                                                    "isolation": isolation, "rc": rc}))

    def test_obs01_aggregate_complete_and_ordered(self):
        root = self.dir / "ok"
        self.make_reps(root, ["1-C12", "2-C4", "3-C4", "4-C12"])
        a = r.aggregate(root, r.SEQUENCES[1])
        self.assertTrue(a["experiment_valid"], a["problems"])
        self.assertEqual(a["arms"]["C4"]["valid_reps"], 2)

    def test_obs01_aggregate_missing_rep(self):
        root = self.dir / "missing"
        self.make_reps(root, ["1-C12", "2-C4", "3-C4"])
        self.assertFalse(r.aggregate(root, r.SEQUENCES[1])["experiment_valid"])

    def test_obs01_aggregate_wrong_order(self):
        root = self.dir / "order"
        self.make_reps(root, ["1-C4", "2-C12", "3-C12", "4-C4"])  # secuencia del job 2 en el job 1
        self.assertFalse(r.aggregate(root, r.SEQUENCES[1])["experiment_valid"])
        self.assertTrue(r.aggregate(root, r.SEQUENCES[2])["experiment_valid"])

    def test_obs01_aggregate_extra_rep(self):
        root = self.dir / "extra"
        self.make_reps(root, ["1-C12", "2-C4", "3-C4", "4-C12", "5-C4"])
        self.assertFalse(r.aggregate(root, r.SEQUENCES[1])["experiment_valid"])

    def test_obs01_aggregate_mislabelled_rep(self):
        root = self.dir / "label"
        self.make_reps(root, ["1-C12", "2-C4", "3-C4", "4-C12"], arms={"2-C4": "C12"})
        self.assertFalse(r.aggregate(root, r.SEQUENCES[1])["experiment_valid"])

    def test_obs01_aggregate_missing_files(self):
        root = self.dir / "files"
        self.make_reps(root, ["1-C12", "2-C4", "3-C4", "4-C12"])
        (root / "3-C4" / "verdict.json").unlink()
        self.assertFalse(r.aggregate(root, r.SEQUENCES[1])["experiment_valid"])

    # OBS-A2L-03 · aislamiento y veredictos en el agregado; los fallos de prueba son datos

    def test_obs03_failed_isolation_invalidates(self):
        root = self.dir / "iso"
        self.make_reps(root, ["1-C12", "2-C4", "3-C4", "4-C12"], isolation="no_conforme")
        self.assertFalse(r.aggregate(root, r.SEQUENCES[1])["experiment_valid"])

    def test_obs03_watchdog_rc_invalidates(self):
        root = self.dir / "rc"
        self.make_reps(root, ["1-C12", "2-C4", "3-C4", "4-C12"], rc="124")
        self.assertFalse(r.aggregate(root, r.SEQUENCES[1])["experiment_valid"])

    def test_obs03_nonconforming_verdict_invalidates(self):
        root = self.dir / "verdict"
        self.make_reps(root, ["1-C12", "2-C4", "3-C4", "4-C12"], verdict="no_conforme")
        self.assertFalse(r.aggregate(root, r.SEQUENCES[1])["experiment_valid"])

    def test_obs03_test_failures_are_data(self):
        root = self.dir / "fails"
        self.make_reps(root, ["1-C12", "2-C4", "3-C4", "4-C12"], verdict="conforme_con_fallos")
        self.assertTrue(r.aggregate(root, r.SEQUENCES[1])["experiment_valid"])

    # Calibración de M1

    def width_log(self, peak: int, cases: int = 8) -> str:
        lines = [f"{ts(0)} ◇ Test run started."]
        for i in range(cases):
            lines.append(i20(1 + i, kind="case_start", test="independentCase", cases_in_flight=min(i + 1, peak)))
        lines.append(f"{ts(20)} ✔ Test run with 1 test in 1 suite passed after 3.1 seconds.")
        return "\n".join(lines) + "\n"

    def test_width_confirms_m1(self):
        w = r.width(self.write("u.log", self.width_log(8)), self.write("l.log", self.width_log(4)), 4)
        self.assertTrue(w["m1_confirmed"])

    def test_width_rejects_when_limit_ignored(self):
        w = r.width(self.write("u.log", self.width_log(8)), self.write("l.log", self.width_log(8)), 4)
        self.assertEqual(w["decision"], "M2")

    def test_width_inconclusive(self):
        for u, lim in ((self.width_log(1), self.width_log(1)), (self.width_log(8, cases=5), self.width_log(4)),
                       (self.width_log(8), self.width_log(0))):
            w = r.width(self.write("u.log", u), self.write("l.log", lim), 4)
            self.assertEqual(w["decision"], "M2")
        self.assertFalse(r.width(self.dir / "no.log", self.write("l.log", self.width_log(4)), 4)["usable"])

    # OBS-A2L-04 · sondas: limpieza confirmada y cancelación medida

    def probe_log(self, **override) -> Path:
        cleanup = {p: True for p in r.PROBE_CLEANUPS}
        cleanup.update(override.get("cleanup", {}))
        final = {k: 0 for k in r.FINAL_STATE}
        final.update(override.get("final", {}))
        final = {k: v for k, v in final.items() if v is not None}
        lines = [i20(1, kind="probe_cleanup", probe=p, confirmed=c, **final) for p, c in cleanup.items() if c is not None]
        for op in r.CANCEL_OPS:
            e = dict(kind="probe_cancel", op=op, cancel_outcome="cancelled", cleanup_confirmed=True, valid=True, **final)
            e.update(override.get("cancel", {}).get(op, {}))
            if e.get("drop"):
                continue
            lines.append(i20(2, **e))
        return self.write("probes.log", "\n".join(lines) + "\n")

    def test_obs04_probes_valid(self):
        self.assertTrue(r.probes(self.probe_log())["valid"])

    def test_obs04_timeout_is_data_not_cancellation(self):
        log = self.probe_log(cancel={"firestore.runTransaction": {"cancel_outcome": "timed_out"}})
        self.assertTrue(r.probes(log)["valid"])  # plazo agotado clasificado y limpieza confirmada: dato válido

    def test_obs04_cleanup_not_confirmed(self):
        self.assertFalse(r.probes(self.probe_log(cleanup={"P-AUTH": False}))["valid"])
        log = self.probe_log(cancel={"auth.signInAnonymously": {"cleanup_confirmed": False, "valid": False}})
        self.assertFalse(r.probes(log)["valid"])

    def test_obs04_missing_cleanup_event(self):
        self.assertFalse(r.probes(self.probe_log(cleanup={"P-TXN": None}))["valid"])

    def test_obs04_cancellation_not_measured(self):
        log = self.probe_log(cancel={"firestore.getDocument.server": {"cancel_outcome": "finished_before_cancel", "valid": False}})
        self.assertFalse(r.probes(log)["valid"])
        log = self.probe_log(cancel={"firestore.getDocument.server": {"drop": True}})
        self.assertFalse(r.probes(log)["valid"])

    # K3-013 · sesiones comprobadas después del drenaje y estado final de los recursos: un evento que
    # se declara confirmado no basta si algún contador final no es 0 o falta.

    def test_k3013_session_open_after_drain(self):
        p = r.probes(self.probe_log(final={"sessions_open": 1}))
        self.assertFalse(p["valid"])
        self.assertTrue(any("sessions_open=1" in x for x in p["problems"]))

    def test_k3013_operation_alive_at_end(self):
        self.assertFalse(r.probes(self.probe_log(final={"pending_final": 1}))["valid"])

    def test_k3013_app_still_registered(self):
        self.assertFalse(r.probes(self.probe_log(final={"apps_remaining": 2}))["valid"])

    def test_k3013_final_state_missing(self):
        for key in r.FINAL_STATE:
            self.assertFalse(r.probes(self.probe_log(final={key: None}))["valid"], key)

    def test_obs04_no_log(self):
        self.assertFalse(r.probes(self.dir / "no.log")["valid"])


if __name__ == "__main__":
    unittest.main(verbosity=1)
