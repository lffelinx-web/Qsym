# Informe consolidado de C5 — Sprint 001-C «First Connection»

> **Estado:** **aceptado por LF’AZ** el 2026-12-13 (resolución de cierre). C5 y Q6 cerrados. I-8 en **E4** con tres reservas. I-18 abierta. **First Connection — COMPLETED · INTERNAL PROTOTYPE.** No autoriza una distribución pública ni certifica que esté listo para producción. Incorporado al repositorio con la consolidación de 001-C (K1), una vez saneado.
> **Versión publicada:** los nombres de usuario de prueba y de humo se sustituyen por marcadores (`<prueba A>`, `<prueba B>`, `<humo F1>`, `<humo Q3-1>`, `<humo Q3-2>`), y se omiten los fragmentos de identificadores y los datos de cuentas. Los recuentos y resultados no cambian.
> **Fecha:** 2026-12-13.
> **Base distribuida:** `first-connection/v1` → `429aeca`, QSym 0.2.0 (5), TestFlight interno.
> **Documentos de detalle** (en `docs/`): `Q3B-RESULTS`, `Q4-RESULTS`, `Q5-PROTOCOL` (registro de ejecución), `Q5-RESULTS` y `Q6-PROCEDURE` (registro de ejecución). En el repositorio: Q0–Q3, `C5-RECOVERY-PLAN` (rev. 3), `C5-EXPERIMENTAL-ACCEPTANCE` (E2-X, histórico) e `I3-COMPARATIVE`.

## 1. Dictamen

**First Connection cumple su objetivo original como prototipo funcional interno entre los dos iPhone de prueba** (plan §9).
- Dos identidades reales se comunican en tiempo real **con conexión a internet**, también entre redes distintas. Sin conexión, los mensajes se conservan en el dispositivo como pendientes, el historial sigue disponible desde la caché propia y los envíos se entregan al recuperar la conectividad, también tras un reinicio y con la app cerrada. *(Precisión de consolidación K1: First Connection no acredita comunicación directa sin internet.)*
- No se ha observado ninguna pérdida, duplicación, desorden, acceso indebido ni bloqueo, ni en los dispositivos ni en el servidor.

**Se propone el cierre de C5 y de First Connection como prototipo interno**, con las reservas y los pendientes de §6. **No es apto todavía para una distribución pública** (plan §9): la prueba 12 está aplazada, quedan incidencias de CI abiertas y faltan la clasificación de exportación, la política de privacidad y la revisión de Apple.

## 2. Recorrido de C5

| Etapa | Resultado | Evidencia principal |
|---|---|---|
| Q0–Q3 | Huellas, índices, reglas 001-C publicadas (2026-12-09, 22:21 UTC) y humo remoto 36/36 | Q0–Q3-RESULTS (repositorio) |
| Recuperación (I-8, I-14) | I-8 corregida (`LiveListenerLifecycle`); I-14 con criterio de espera por eventos | PR #4 y #5; I3-COMPARATIVE §23 |
| E2-X → E2 | E2-X (histórico) superado por **E2**, aprobado con las CI completas 49032818588 y 49037090135 | C5-EXPERIMENTAL-ACCEPTANCE; aprobación de LF’AZ |
| Q3b | P1–P5 aplicadas; verificador **18/18**; incidencia Q3b-1 (codificación) corregida en GitHub, script pendiente | Q3B-RESULTS |
| Q4 | Etiqueta inmutable `first-connection/v1` → `429aeca`; ejecución única 49063464277; IPA `801819c9…201cf2` validado y subido; `APPLE_UPLOAD_ENABLED=false` | Q4-RESULTS |
| Q5 | Actualización sin desinstalar con identidades conservadas; pruebas 1–11 y F-1 a F-3 superadas (9 parcial, 12 aplazada); 182 mensajes | Q5-RESULTS |
| Q6 | 2 conversaciones, **182 mensajes (70 + 112)**, 5 identidades sin cambios, 4 colecciones; **ningún documento de más** | Q6-PROCEDURE, registro |

## 3. Garantías esenciales

| Garantía | Evidencia física y en el servidor | Resultado |
|---|---|---|
| Sin pérdida | 182 enviados = 182 en los dos iPhone = 182 en el servidor; pruebas 4–7 | ✅ |
| Sin duplicado | Recuentos exactos por remitente; ningún documento de más (Q6); creación idempotente por ID | ✅ |
| Mismo orden | Pruebas 2, 3, 9a y F-1 a F-3, y recuentos finales en los dos iPhone | ✅ |
| Aislamiento | `members` exactos; ninguna conversación ni remitente ajeno; I-14 con 0 violaciones en CI | ✅ |
| Sin bloqueo | F-1 a F-3: 60/60 ciclos sin congelaciones | ✅ (a simple vista en A) |
| Identidad persistente | Actualización 0.1.0 → 0.2.0, reinicio y relanzamientos sin cambio de identidad | ✅ |

## 4. Estado de las correcciones

| Corrección | Estado propuesto | Fundamento |
|---|---|---|
| **I-8** (oyentes de mensajes y bloqueo de la interfaz) | **E4 · cerrada, con reservas** | Cumple las condiciones de E4 del plan §1.1: <br>• E3 (F-1 a F-3 superadas en Q5); <br>• ninguna reaparición en el uso físico durante Q5–Q6; <br>• no hubo ejecuciones de CI durante Q5–Q6 y la última CI completa de First Connection (49037090135, sobre el mismo `429aeca`) está en verde; <br>• Q6 confirma la integridad en el servidor. <br>**Reservas:** fluidez valorada a simple vista; método alterno; F-3 con una sola conversación. **Pendiente de la aceptación de este informe** (aceptado en §9) |
| I-14 (criterio de la prueba `identitySwitchInSameInstance`) | E2 (sin cambio) | Es una corrección de prueba sin componente físico. Su latencia en CI se vigila |

## 5. Incidencias y observaciones

**Nueva en Q6: I-18 · escrituras en *Uso* sin documento correspondiente**
- **Hechos:** 37 escrituras de más (220 anotadas frente a 183 documentos creados), incluidas 9 con la app en segundo plano y sin envíos, y 1 durante la inspección de Q6.
- **Impacto en la integridad:** sin impacto observado en la integridad durante Q6: no se encontró ningún documento de más. Los recuentos no descartan modificaciones de documentos existentes.
- **Causa:** sin determinar. Coste despreciable: 37 de las 20 000 escrituras diarias de Spark.
- **Estado:** **abierta**. Para estudiarla se propone, con autorización aparte, consultar en Cloud Monitoring la métrica `document/write_count` por tipo de operación.

**Registro completo:**

| Tipo | Elementos | Estado |
|---|---|---|
| Incidencias de infraestructura de CI | I-1/I-7, I-2, I-6, I-10, I-12, I-13, I-15, I-16 | **Abiertas**, vigiladas (plan §9). No bloquean el prototipo interno; sí la distribución pública |
| Q3b-1 | Codificación ASCII en `Set-QSymFirstConnectionProtections.ps1` | Corregida en GitHub. **El script sigue pendiente**: no se debe repetir `-Apply` |
| Q4-1 | Variable `APPLE_UPLOAD_ENABLED` creada a nivel de repositorio | Corregida. Pendiente de mejora: que el verificador compruebe las variables de repositorio |
| Q4-2 | Declaración de cifrado en App Store Connect | Resuelta para TestFlight interno. **Antes de una distribución pública:** clasificación de exportación e `ITSAppUsesNonExemptEncryption` |
| Q4-3 | SDK de iOS 26.5; desde abril de 2027 se exige el de iOS 27 | Afecta a futuras builds |
| Q4-4 | Otra cuenta de GitHub guardada en Git Credential Manager | Observación |
| Q5-O1 | Asignación automática al grupo interno de TestFlight | Observación |
| R2 (F1) | QR no utilizable con la Cámara de iOS | Limitación conocida; lector integrado en una etapa posterior |
| O-3 | Sin conexión se muestra el QSym ID del interlocutor | Mejora de interfaz posterior |
| O-4 | Paginación del historial sin validación física | Junto con la prueba 12 |
| O-5 | La conversación se abre por el principio y se desplaza | Mejora de interfaz posterior |
| Q5-D1 a D4 | Desviaciones de ejecución de Q5 | Registradas; no afectan a los resultados |

## 6. Pendientes tras el cierre (fuera de C5)

1. **Prueba 12 (reinstalación)** y **paginación física** (O-4), con una identidad desechable y autorización expresa.
2. **Prueba 9b** (B con datos móviles), si se dispone de una línea.
3. **I-18**: análisis con métricas, con autorización aparte.
4. **Q3b-1**: corrección permanente del script (UTF-8 sin BOM).
5. **Incidencias de CI** abiertas, antes de cualquier distribución pública.
6. **Incorporar al repositorio** los informes Q3b, Q4, Q5, Q6 y este informe, con una PR de documentación. Lanza la CI de `pull_request` y necesita autorización. **→ En curso: consolidación de 001-C (K1).**
7. **Caducidad en TestFlight:**
   - 0.1.0 (4): 2027-03-07;
   - 0.2.0 (5): hacia el 2027-03-13.

   Una build nueva exigiría el SDK de iOS 27 a partir de abril de 2027.

## 7. Estado en el que queda el sistema

- **GitHub:**
  - P1–P5 activas (verificador 18/18);
  - `APPLE_UPLOAD_ENABLED=false`;
  - etiqueta inmutable `first-connection/v1`;
  - `main` sin cambios (`c0e137e`);
  - First Connection en `429aeca`.
- **Firebase:** Spark; reglas 001-C; datos de prueba conservados, nada borrado; Q-R disponible.
- **Dispositivos:** QSym 0.2.0 (5) con `<prueba A>` y `<prueba B>` y 182 mensajes ficticios.

## 8. Decisiones que se solicitan a LF’AZ

1. Aceptar este informe y **cerrar C5**.
2. **I-8 → E4**, con las reservas de §4.
3. **Cerrar First Connection como prototipo interno** (no apto para distribución pública).
4. Registrar **I-18** como incidencia abierta, sin impacto observado en la integridad durante Q6.
5. Decidir cuándo autorizar la PR de documentación del punto 6.6.

---

## 9. Resolución de cierre (LF’AZ, 2026-12-13)

1. **Primera.** Se acepta este informe y se aprueba el cierre de **Q6** y de **C5**, con las reservas, desviaciones, observaciones y limitaciones documentadas.
2. **Segunda.** **I-8 pasa a E4**, con sus tres reservas experimentales:
   - fluidez valorada a simple vista;
   - método alterno;
   - F-3 con una sola conversación.
3. **Tercera.** **First Connection queda concluido como prototipo funcional interno** de QSym. Esto **no** autoriza una distribución pública ni certifica que esté listo para producción.
4. **Cuarta.** **I-18** se registra como incidencia **abierta**, de causa indeterminada y sin impacto observado en la integridad en Q6.
5. **Quinta.** Se conservan todos los pendientes de §6. El cierre no los resuelve.
6. **Sexta.** La PR de documentación requiere una autorización aparte.
7. **Séptima.** No se autorizan nuevas implementaciones, ejecuciones de CI, cambios en el repositorio o en Firebase, investigaciones adicionales ni nuevas distribuciones.

**Estado final: First Connection — COMPLETED · INTERNAL PROTOTYPE.**
