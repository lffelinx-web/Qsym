# Propuesta de protección de `main`

> **Estado: PROPUESTA. No se ha aplicado.** Requiere autorización de LF’AZ. Hoy `main` no tiene protección: GitHub no marca ningún check como obligatorio y se podría fusionar o hacer push directamente.

## Configuración propuesta (ruleset de repositorio)

| Regla | Valor | Motivo |
| --- | --- | --- |
| Rama objetivo | `main` | — |
| Exigir pull request | Sí, 0 aprobaciones obligatorias (hay un único mantenedor) y descartar aprobaciones obsoletas | Impide el push directo y deja rastro |
| Checks obligatorios | `Build & Test (iOS Simulator)` (workflow `CI`) | La fusión exige compilación, guardrails y todas las pruebas en verde |
| Rama actualizada antes de fusionar | Sí (*strict*) | La CI valida el resultado real de la fusión |
| Bloquear force-push | Sí | Conserva el historial validado |
| Bloquear borrado de `main` | Sí | — |
| Resolver conversaciones antes de fusionar | Sí | — |
| Historial lineal | No (se usan commits de fusión, como en el PR #1) | — |
| Omisión por administradores | No permitida, salvo emergencia documentada | Evita fusiones accidentales |

## Comando para aplicarla (no ejecutado)

```bash
gh api -X POST repos/lffelinx-web/Qsym/rulesets --input - <<'JSON'
{
  "name": "Protección de main",
  "target": "branch",
  "enforcement": "active",
  "conditions": { "ref_name": { "include": ["refs/heads/main"], "exclude": [] } },
  "rules": [
    { "type": "deletion" },
    { "type": "non_fast_forward" },
    { "type": "pull_request", "parameters": {
        "required_approving_review_count": 0,
        "dismiss_stale_reviews_on_push": true,
        "require_code_owner_review": false,
        "require_last_push_approval": false,
        "required_review_thread_resolution": true } },
    { "type": "required_status_checks", "parameters": {
        "strict_required_status_checks_policy": true,
        "required_status_checks": [ { "context": "Build & Test (iOS Simulator)" } ] } }
  ],
  "bypass_actors": []
}
JSON
```

**Reversión:** `gh api -X DELETE repos/lffelinx-web/Qsym/rulesets/<id>`.

**Efecto en el flujo actual:** el PR #2 seguirá en borrador. Al pasarlo a listo, solo podrá fusionarse con la CI en verde sobre la rama actualizada.
