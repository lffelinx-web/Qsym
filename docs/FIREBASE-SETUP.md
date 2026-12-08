# Configuración de Firebase para QSym

QSym admite tres entornos de backend, que se eligen con la variable de entorno `QSYM_BACKEND`:

| `QSYM_BACKEND` | Backend | Credenciales | Uso |
| --- | --- | --- | --- |
| `local` (por defecto) | Implementaciones en memoria | Ninguna | Desarrollo de interfaz y pruebas unitarias |
| `emulator` | Firebase Emulator Suite (Auth + Firestore) | Ninguna (proyecto `demo-qsym`) | Desarrollo e integración local, CI |
| `remote` | Proyecto Firebase real | `GoogleService-Info.plist` (fuera del repositorio) | Pruebas manuales contra la nube |

Si la configuración falta o no es válida, la app muestra **«Configuración incompleta»** con el motivo y no se conecta. Nunca se simula una conexión correcta. El estado «Servidor accesible» solo aparece cuando Firestore ha respondido de verdad.

En Xcode, las variables se definen en *Product → Scheme → Edit Scheme → Run → Arguments → Environment Variables*. No modifiques el esquema compartido para eso: duplícalo o usa un esquema local.

## 1. Emulator Suite (recomendado)

Requisitos: Node.js 20 o posterior y Java 21 o posterior.

```bash
npx --yes firebase-tools@15.38.1 emulators:start --only auth,firestore --project demo-qsym
```

Después ejecuta la app con `QSYM_BACKEND=emulator`. Valores por defecto, que puedes cambiar:

| Variable | Valor por defecto |
| --- | --- |
| `QSYM_EMULATOR_HOST` | `127.0.0.1` (el simulador iOS comparte la red del Mac) |
| `QSYM_AUTH_EMULATOR_PORT` | `9099` |
| `QSYM_FIRESTORE_EMULATOR_PORT` | `8080` |
| `QSYM_FIREBASE_PROJECT_ID` | `demo-qsym` (**debe** empezar por `demo-`; se rechaza cualquier otro) |

Pruebas de integración en local:

```bash
UDID=$(scripts/ci/select-simulator.sh)
scripts/ci/test-with-emulators.sh "$UDID"
```

## 2. Proyecto Firebase remoto

> No actives el plan Blaze. Authentication anónima y Firestore funcionan en el plan Spark (gratuito).

1. **Crear el proyecto** en la consola de Firebase, por ejemplo `qsym-dev`. Desactiva Google Analytics: QSym no lo usa.
2. **Registrar la app iOS** con el bundle ID `com.lfaz.qsym` y descargar `GoogleService-Info.plist`.
3. **Authentication → Sign-in method:** habilita solo **Anónimo**. No habilites correo, teléfono ni otros proveedores.
4. **Authentication → Settings:** no actives la eliminación automática de cuentas anónimas.
5. **Firestore Database:** créala en modo producción, en la región que decida LF’AZ.
6. **Reglas:** ⚠️ **No despliegues las reglas del repositorio hasta que LF’AZ apruebe el 001-B3.** Las reglas de identidad del 001-B2 solo se han validado en el emulador, y el proyecto remoto debe seguir con denegación total. Cuando se autorice, el comando será:
   ```bash
   npx --yes firebase-tools@15.38.1 deploy --only firestore:rules --project qsym-dev
   ```
   Nunca despliegues reglas en «modo de prueba» ni con `allow read, write: if true`.
7. **Colocar `GoogleService-Info.plist`** en `QSym/`, junto a `QSymApp.swift`. Gracias al grupo sincronizado, Xcode lo incluye en el bundle. **El archivo está en `.gitignore`** y la CI falla si llega al repositorio. No lo confirmes nunca.
8. Ejecuta con `QSYM_BACKEND=remote`.

### Claves obligatorias del plist

`GOOGLE_APP_ID`, `GCM_SENDER_ID`, `API_KEY`, `PROJECT_ID` y `BUNDLE_ID`. Si falta alguna, la app muestra qué falta.

### Sobre la `API_KEY`

La clave de API de un cliente iOS de Firebase identifica el proyecto, pero **no es una credencial administrativa**. La seguridad la dan las reglas de Firestore. Aun así, no se versiona. Restríngela en Google Cloud Console (*APIs & Services → Credentials*) a la app iOS `com.lfaz.qsym` y a las APIs necesarias (Identity Toolkit, Token Service y Cloud Firestore).

### Nunca en el repositorio ni en la app

Las cuentas de servicio (`*-firebase-adminsdk-*.json`), los tokens de `firebase login:ci` y cualquier credencial administrativa. La CI no los necesita y los bloquea.

## Estado del proyecto remoto `lfaz-qsym-dev`

Configurado por LF’AZ: QSym Development, región `northamerica-south1`, plan Spark, Firestore Standard `(default)`, autenticación anónima habilitada y reglas con denegación total.

La validación preliminar del 2026-12-06 se hizo por REST desde la estación de trabajo, no desde la app. Detalle en `docs/SPRINT-001-B2-REPORT.md`.

- **Disponibilidad:** Firestore responde.
- **Autenticación:** se acepta una sesión anónima de prueba.
- **Autorización:** lecturas y escrituras se rechazan con y sin sesión (403 `PERMISSION_DENIED`).

Con las reglas remotas actuales, crear una identidad en remoto **fallará por permisos, como está previsto**, hasta que se desplieguen las reglas aprobadas.

## 3. CI

La CI usa el Emulator Suite con el proyecto `demo-qsym`, así que no necesita secretos. Pasos:

1. Instala `firebase-tools` en la versión fijada con `npx`.
2. Arranca Auth y Firestore con `emulators:exec`.
3. Ejecuta todas las pruebas con `QSYM_INTEGRATION=1`.

Si alguna prueba de integración se omite (por ejemplo, porque el emulador no arrancó), el job falla.
