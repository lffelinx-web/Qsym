// Sprint 001-B4.0 — pruebas de capacidades de las reglas en el emulador (demo-qsym-b4).
// Sin dependencias: node:test, node:assert, node:crypto y fetch. Solo destinos 127.0.0.1.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createHash, randomBytes } from 'node:crypto';

const HOST = '127.0.0.1';
const PROJECT = 'demo-qsym-b4';
const ROOT = `projects/${PROJECT}/databases/(default)/documents`;
const FS = `http://${HOST}:8080/v1`;
const SIGNUP = `http://${HOST}:9099/identitytoolkit.googleapis.com/v1/accounts:signUp?key=demo`;
const ADMIN = 'owner'; // el emulador omite las reglas con «Bearer owner» (solo para sembrar)

const evidence = (line) => console.log(`EVIDENCIA B4.0 · ${line}`);
const sha256 = (s) => createHash('sha256').update(s, 'utf8').digest('hex');
const rnd = (n = 8) => randomBytes(n).toString('hex');

function enc(v) {
  if (v === null) return { nullValue: null };
  if (typeof v === 'boolean') return { booleanValue: v };
  if (typeof v === 'number') return Number.isInteger(v) ? { integerValue: String(v) } : { doubleValue: v };
  if (v instanceof Date) return { timestampValue: v.toISOString() };
  if (Array.isArray(v)) return { arrayValue: { values: v.map(enc) } };
  if (typeof v === 'object') return { mapValue: { fields: fields(v) } };
  return { stringValue: String(v) };
}
function fields(o) { return Object.fromEntries(Object.entries(o).map(([k, v]) => [k, enc(v)])); }

async function call(method, path, { token, body } = {}) {
  assert.ok(FS.startsWith('http://127.0.0.1:'), 'Solo el emulador local');
  let r;
  try {
    r = await fetch(`${FS}/${path}`, {
    method,
    headers: { 'content-type': 'application/json', ...(token ? { authorization: `Bearer ${token}` } : {}) },
    body: body ? JSON.stringify(body) : undefined,
    signal: AbortSignal.timeout(15_000),
    });
  } catch (e) {
    return { status: 'timeout', body: { error: { status: String(e?.name ?? e) } } };
  }
  let json = null;
  try { json = await r.json(); } catch { /* sin cuerpo */ }
  return { status: r.status, body: json };
}
async function user() {
  const r = await fetch(SIGNUP, { method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify({ returnSecureToken: true }) });
  const j = await r.json();
  assert.equal(r.status, 200, JSON.stringify(j));
  return { uid: j.localId, token: j.idToken };
}
async function seed(path, data) {
  const r = await call('PATCH', `${ROOT}/${path}`, { token: ADMIN, body: { fields: fields(data) } });
  assert.equal(r.status, 200, JSON.stringify(r.body));
}
const commit = (token, writes) => call('POST', `${ROOT}:commit`, { token, body: { writes } });
const set = (path, data, extra = {}) => ({ update: { name: `${ROOT}/${path}`, fields: fields(data) }, ...extra });
const create = (path, data, extra = {}) => set(path, data, { currentDocument: { exists: false }, ...extra });
const del = (path) => ({ delete: `${ROOT}/${path}` });
const now = () => ({ fieldPath: 'createdAt', setToServerValue: 'REQUEST_TIME' });
const get = (path, token) => call('GET', `${ROOT}/${path}`, { token });

test('C0 · Las reglas del prototipo compilan y deniegan por defecto', async () => {
  const r = await get('cualquiera/x');
  assert.notEqual(JSON.stringify(r.body ?? {}).includes('Error compiling'), true, JSON.stringify(r.body));
  assert.equal(r.status, 403);
  evidence('reglas del prototipo compiladas; denegación por defecto 403');
});

test('C1 · hashing.sha256 existe en las reglas de Firestore y coincide con SHA-256 del cliente', async () => {
  const u = await user();
  const s = `qsym-link-v1:K:${rnd()}`;
  const ok = await commit(u.token, [create(`hashProbe/${rnd()}`, { s, h: sha256(s) })]);
  const bad = await commit(u.token, [create(`hashProbe/${rnd()}`, { s, h: sha256(s + 'x') })]);
  assert.equal(ok.status, 200, JSON.stringify(ok.body));
  assert.equal(bad.status, 403);
  evidence(`hashing.sha256: huella correcta → ${ok.status}, incorrecta → ${bad.status}`);
});

test('C2 · get() en las reglas lee documentos que el cliente no puede leer', async () => {
  const u = await user();
  await seed('hidden/h1', { flag: true });
  const direct = await get('hidden/h1', u.token);
  const viaRule = await commit(u.token, [create(`refsHidden/${rnd()}`, { ref: 'h1' })]);
  const missing = await commit(u.token, [create(`refsHidden/${rnd()}`, { ref: 'no-existe' })]);
  assert.equal(direct.status, 403);
  assert.equal(viaRule.status, 200, JSON.stringify(viaRule.body));
  assert.equal(missing.status, 403);
  evidence(`get() privilegiado: lectura directa → ${direct.status}, regla que lo consulta → ${viaRule.status}, documento inexistente → ${missing.status}`);
});

test('C3 · request.query.limit se impone en las consultas', async () => {
  const u = await user();
  for (let i = 0; i < 25; i++) await seed(`directory/p${String(i).padStart(2, '0')}`, { username: `user${i}`, searchKey: `user${i}` });
  const q = (limit) => call('POST', `${ROOT}:runQuery`, {
    token: u.token,
    body: { structuredQuery: { from: [{ collectionId: 'directory' }], ...(limit ? { limit } : {}) } },
  });
  const l20 = await q(20); const l21 = await q(21); const none = await q(null);
  assert.equal(l20.status, 200);
  assert.equal(l21.status, 403);
  assert.equal(none.status, 403);
  const rows = (l20.body ?? []).filter((x) => x.document).length;
  evidence(`límite de consulta: limit 20 → ${l20.status} (${rows} docs), limit 21 → ${l21.status}, sin limit → ${none.status}`);
});

test('C4 · Límite de accesos get()/exists() por operación y por lote', async () => {
  const u = await user();
  const ten = await commit(u.token, [create(`tenGets/${rnd()}`, { x: 1 })]);
  const eleven = await commit(u.token, [create(`elevenGets/${rnd()}`, { x: 1 })]);
  const batch20 = await commit(u.token, [create(`tenGets/${rnd()}`, { x: 1 }), create(`tenGetsB/${rnd()}`, { x: 1 })]);
  const batch30 = await commit(u.token, [create(`tenGets/${rnd()}`, { x: 1 }), create(`tenGetsB/${rnd()}`, { x: 1 }), create(`tenGetsC/${rnd()}`, { x: 1 })]);
  evidence(`accesos por operación: 10 → ${ten.status}, 11 → ${eleven.status}; por lote: 20 → ${batch20.status}, 30 → ${batch30.status}`);
  assert.equal(ten.status, 200, JSON.stringify(ten.body));
  assert.notEqual(eleven.status, 200, 'Más de 10 accesos en una operación no debe admitirse');
});

// ---------- Claves de vinculación ----------
const DAY = 24 * 3600 * 1000;
async function seedKey(keyId, owner, { maxUses = 1, uses = 0, revoked = false, expires = Date.now() + 7 * DAY } = {}) {
  const secret = randomBytes(12).toString('hex'); // 96 bits
  await seed(`linkKeys/${keyId}`, {
    ownerUid: owner.uid, ownerQsymId: owner.qsymId, secretHash: sha256(`qsym-link-v1:${keyId}:${secret}`),
    expiresAt: new Date(expires), maxUses, uses, revoked,
  });
  return secret;
}
function redeemWrites(u, keyId, proof, target, { extraRequestFields = {} } = {}) {
  const rid = `${keyId}_${u.uid}`;
  return [
    { update: { name: `${ROOT}/linkKeys/${keyId}`, fields: {} }, updateMask: { fieldPaths: [] },
      updateTransforms: [{ fieldPath: 'uses', increment: { integerValue: '1' } }], currentDocument: { exists: true } },
    create(`redemptions/${rid}`, { keyId, proof, target, by: u.uid }),
    create(`linkRequests/${rid}`, { fromUid: u.uid, to: target, via: 'key', keyId, ...extraRequestFields }, { updateTransforms: [now()] }),
  ];
}
let owner;
test('C5 · Canje de clave: secreto verificado por las reglas, destinatario obligatorio, secreto no persistido', async () => {
  const o = await user(); owner = { ...o, qsymId: `Q${rnd(5).toUpperCase()}` };
  await seed(`owners/${owner.qsymId}`, { uid: owner.uid });
  const keyId = `K${rnd(4)}`; const secret = await seedKey(keyId, owner);
  const r = await user();
  const wrongProof = await commit(r.token, redeemWrites(r, keyId, secret + '0', owner.qsymId));
  const wrongTarget = await commit(r.token, redeemWrites(r, keyId, secret, 'QOTRO'));
  const proofInRequest = await commit(r.token, redeemWrites(r, keyId, secret, owner.qsymId, { extraRequestFields: { proof: secret } }));
  const ok = await commit(r.token, redeemWrites(r, keyId, secret, owner.qsymId));
  assert.equal(wrongProof.status, 403); assert.equal(wrongTarget.status, 403); assert.equal(proofInRequest.status, 403);
  assert.equal(ok.status, 200, JSON.stringify(ok.body));
  const rid = `${keyId}_${r.uid}`;
  const readByRedeemer = await get(`redemptions/${rid}`, r.token);
  const readByOwner = await get(`redemptions/${rid}`, owner.token);
  const request = await get(`linkRequests/${rid}`, owner.token);
  assert.equal(readByRedeemer.status, 403); assert.equal(readByOwner.status, 403);
  assert.equal(request.status, 200);
  assert.equal(JSON.stringify(request.body).includes(secret), false, 'La solicitud no contiene el secreto');
  const cleanup = await commit(r.token, [del(`redemptions/${rid}`)]);
  assert.equal(cleanup.status, 200);
  const afterCleanup = await get(`redemptions/${rid}`, ADMIN);
  assert.equal(afterCleanup.status, 404);
  const keyByOwner = await get(`linkKeys/${keyId}`, owner.token);
  const keyByOther = await get(`linkKeys/${keyId}`, r.token);
  assert.equal(keyByOther.status, 403);
  assert.equal(JSON.stringify(keyByOwner.body).includes(secret), false, 'La clave guarda la huella, nunca el secreto');
  const third = await user();
  const again = await commit(third.token, redeemWrites(third, keyId, secret, owner.qsymId));
  evidence(`canje: prueba errónea → ${wrongProof.status}, destinatario ajeno → ${wrongTarget.status}, secreto en la solicitud → ${proofInRequest.status}, válido → ${ok.status}`);
  evidence(`secreto: redención legible por canjeante/propietario → ${readByRedeemer.status}/${readByOwner.status}; solicitud sin secreto; borrada por el canjeante → ${cleanup.status} (queda ${afterCleanup.status}); clave legible por terceros → ${keyByOther.status}`);
  assert.notEqual(again.status, 200, 'Una clave de un uso ya consumida no admite otro canje');
});

test('C6 · Caducidad y revocación con request.time', async () => {
  const expiredId = `K${rnd(4)}`; const s1 = await seedKey(expiredId, owner, { expires: Date.now() - 60_000 });
  const revokedId = `K${rnd(4)}`; const s2 = await seedKey(revokedId, owner, { revoked: true });
  const r = await user();
  const expired = await commit(r.token, redeemWrites(r, expiredId, s1, owner.qsymId));
  const revoked = await commit(r.token, redeemWrites(r, revokedId, s2, owner.qsymId));
  assert.equal(expired.status, 403); assert.equal(revoked.status, 403);
  evidence(`clave caducada → ${expired.status}, revocada → ${revoked.status}`);
});

test('C7 · Atomicidad de canjes concurrentes', async () => {
  const runParallel = async (maxUses, n) => {
    const keyId = `K${rnd(4)}`; const secret = await seedKey(keyId, owner, { maxUses });
    const users = await Promise.all(Array.from({ length: n }, user));
    const results = await Promise.all(users.map((u) => commit(u.token, redeemWrites(u, keyId, secret, owner.qsymId))));
    const ok = results.filter((x) => x.status === 200).length;
    const key = await get(`linkKeys/${keyId}`, ADMIN);
    return { ok, uses: Number(key.body.fields.uses.integerValue), codes: [...new Set(results.map((x) => x.status))].join('/') };
  };
  const single = await runParallel(1, 10);
  const triple = await runParallel(3, 10);
  evidence(`concurrencia: clave de 1 uso con 10 canjes simultáneos → ${single.ok} éxito(s), uses=${single.uses} (códigos ${single.codes}); de 3 usos → ${triple.ok}, uses=${triple.uses}`);
  assert.equal(single.ok, 1); assert.equal(single.uses, 1);
  assert.equal(triple.ok, 3); assert.equal(triple.uses, 3);
});

test('C8 · Proyecciones obsoletas: pasar a privado exige borrarlas en el mismo lote', async () => {
  const b = await user(); const id = `Q${rnd(5).toUpperCase()}`; const name = `bob${rnd(3)}`;
  await seed(`owners/${id}`, { uid: b.uid });
  const publish = await commit(b.token, [
    set(`privacy/${id}`, { visibility: 'unlisted', username: name }),
    set(`cards/${id}`, { username: name }),
    set(`lookup/${name}`, { qsymId: id }),
  ]);
  const privateKeepingCards = await commit(b.token, [set(`privacy/${id}`, { visibility: 'private', username: name })]);
  const privateWithCleanup = await commit(b.token, [
    set(`privacy/${id}`, { visibility: 'private', username: name }), del(`cards/${id}`), del(`lookup/${name}`),
  ]);
  const other = await user();
  const card = await get(`cards/${id}`, other.token);
  const lookup = await get(`lookup/${name}`, other.token);
  const republishWhilePrivate = await commit(b.token, [set(`cards/${id}`, { username: name })]);
  assert.equal(publish.status, 200, JSON.stringify(publish.body));
  assert.equal(privateKeepingCards.status, 403);
  assert.equal(privateWithCleanup.status, 200, JSON.stringify(privateWithCleanup.body));
  assert.equal(card.status, 404); assert.equal(lookup.status, 404);
  assert.equal(republishWhilePrivate.status, 403);
  evidence(`proyecciones: publicar → ${publish.status}; a privado sin borrar → ${privateKeepingCards.status}, borrando → ${privateWithCleanup.status}; tarjeta/búsqueda tras privado → ${card.status}/${lookup.status}; republicar en privado → ${republishWhilePrivate.status}`);
});

test('C9 · Reserva de nombres: ilegible frente a «solo existencia»', async () => {
  const a = await user(); const b = await user();
  const taken = `nombre${rnd(3)}`; const free = `libre${rnd(3)}`;
  // Flujo de la app (001-B2): transacción read-write → leer la reserva → si no existe, crearla en el commit.
  // Por REST se abre con batchGet + newTransaction (la lectura con ?transaction= no responde en el emulador).
  const reserve = async (token, coll, name) => {
    const r = await call('POST', `${ROOT}:batchGet`, { token, body: { documents: [`${ROOT}/${coll}/${name}`], newTransaction: { readWrite: {} } } });
    if (r.status !== 200) return { read: r.status, commit: '-' };
    const t = r.body.find((x) => x.transaction)?.transaction;
    const item = r.body.find((x) => x.found || x.missing);
    if (item?.found) {
      if (t) await call('POST', `${ROOT}:rollback`, { token, body: { transaction: t } });
      return { read: 200, commit: '-', fields: Object.keys(item.found.fields ?? {}).length };
    }
    const c = await call('POST', `${ROOT}:commit`, { token, body: { transaction: t, writes: [create(`${coll}/${name}`, {})] } });
    return { read: 404, commit: c.status };
  };
  const results = {};
  for (const coll of ['usernamesHidden', 'usernamesExistence']) {
    const created = await commit(a.token, [create(`${coll}/${taken}`, {})]);
    const dup = await commit(b.token, [create(`${coll}/${taken}`, {})]);
    const directTaken = await get(`${coll}/${taken}`, b.token);
    const directFree = await get(`${coll}/${free}`, b.token);
    const txTaken = await reserve(b.token, coll, taken);
    const txFree = await reserve(b.token, coll, free);
    results[coll] = { created, dup, directTaken, directFree, txTaken, txFree };
    evidence(`${coll}: duplicado con precondición → ${dup.status} (${dup.body?.error?.status ?? '-'}); lectura directa ocupado/libre → ${directTaken.status}/${directFree.status} (campos ${Object.keys(directTaken.body?.fields ?? {}).length}); transacción ocupado → ${txTaken.read}; libre → lectura ${txFree.read}, commit ${txFree.commit}`);
  }
  const h = results.usernamesHidden; const e = results.usernamesExistence;
  assert.equal(h.created.status, 200); assert.equal(e.created.status, 200);
  // El duplicado se distingue sin leer: ALREADY_EXISTS aunque la reserva sea ilegible.
  assert.equal(h.dup.status, 409); assert.equal(e.dup.status, 409);
  // Ilegible: la lectura (la que hace hoy la transacción de la app) se deniega.
  assert.equal(h.directTaken.status, 403); assert.equal(h.directFree.status, 403);
  // Solo existencia: la lectura funciona y no expone campos.
  assert.equal(e.directTaken.status, 200); assert.equal(e.directFree.status, 404);
  assert.equal(Object.keys(e.directTaken.body?.fields ?? {}).length, 0);
});

test('C10 · Límite de frecuencia por uid y su elusión con nuevas sesiones anónimas', async () => {
  const req = (u, to) => commit(u.token, [
    { update: { name: `${ROOT}/throttle/${u.uid}`, fields: {} }, updateMask: { fieldPaths: [] },
      updateTransforms: [{ fieldPath: 'last', setToServerValue: 'REQUEST_TIME' }] },
    create(`linkRequests/${rnd()}`, { fromUid: u.uid, to, via: 'request' }, { updateTransforms: [now()] }),
  ]);
  const c = await user();
  const first = await req(c, owner.qsymId);
  const second = await req(c, owner.qsymId);
  const fresh = await req(await user(), owner.qsymId);
  const accounts = await Promise.all(Array.from({ length: 20 }, () => user().then(() => 1, () => 0)));
  assert.equal(first.status, 200, JSON.stringify(first.body)); assert.equal(second.status, 403);
  evidence(`frecuencia por uid: 1.ª solicitud → ${first.status}, 2.ª en < 10 s → ${second.status}; con otra sesión anónima → ${fresh.status} (elusión)`);
  evidence(`sesiones anónimas creadas en el emulador en ráfaga: ${accounts.reduce((a, b) => a + b, 0)}/20 (el emulador no aplica los límites por IP de producción)`);
});
