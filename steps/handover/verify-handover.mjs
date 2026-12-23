#!/usr/bin/env node
// Verifies a signed npm-handover JSON and its tarball against Forge's SLH-DSA-SHA2-128s release key.
import crypto from 'node:crypto';
import fs from 'node:fs';
import zlib from 'node:zlib';

const SPKI_PREFIX = '3030300b0609608648016503040314032100';
const CONTEXT = Buffer.from('forgesworn-forge statement v1', 'utf8');
const MAX_HANDOVER = 32 * 1024;
const MAX_TARBALL = 32 * 1024 * 1024;
const MAX_TTL = 86_400;
const CLOCK_SKEW = 300;
const MAX_PAX = 16 * 1024;
const FIELDS = [
  'type', 'name', 'version', 'dist-tag', 'file', 'size', 'sha256', 'sha512',
  'github', 'tag', 'commit', 'release', 'issued-at', 'expires-at',
];

const fail = (msg) => { process.stderr.write(`error: ${msg}\n`); process.exit(1); };
const isObj = (v) => v !== null && typeof v === 'object' && !Array.isArray(v);
const isInt = (v) => Number.isSafeInteger(v) && v > 0;
const envReq = (k) => { const v = process.env[k]; if (!v) fail(`missing env ${k}`); return v; };

function tarStr(buf) {
  const nul = buf.indexOf(0);
  const end = nul === -1 ? buf.length : nul;
  for (let i = end; i < buf.length; i += 1) if (buf[i] !== 0) fail('tar header trailing garbage');
  return buf.subarray(0, end).toString('utf8');
}

function tarOctal(buf, label) {
  let i = 0;
  while (i < buf.length && buf[i] === 0x20) i += 1;
  let j = i;
  while (j < buf.length && buf[j] >= 0x30 && buf[j] <= 0x37) j += 1;
  if (j === i) fail(`tar invalid octal ${label}`);
  for (let k = j; k < buf.length; k += 1) if (buf[k] !== 0x20 && buf[k] !== 0) fail(`tar invalid octal ${label}`);
  const n = Number.parseInt(buf.subarray(i, j).toString('ascii'), 8);
  if (!Number.isSafeInteger(n)) fail(`tar overflow ${label}`);
  return n;
}

function parsePax(buf) {
  let pos = 0;
  let paxPath;
  let paxSize;
  while (pos < buf.length) {
    const sp = buf.indexOf(0x20, pos);
    if (sp <= pos) fail('invalid PAX record');
    const recLen = Number.parseInt(buf.subarray(pos, sp).toString('ascii'), 10);
    if (!Number.isSafeInteger(recLen) || recLen <= 0 || pos + recLen > buf.length) fail('invalid PAX length');
    const rec = buf.subarray(sp + 1, pos + recLen).toString('utf8');
    if (!rec.endsWith('\n')) fail('PAX record missing newline');
    const eq = rec.indexOf('=');
    if (eq === -1) fail('PAX record missing =');
    const k = rec.slice(0, eq);
    const val = rec.slice(eq + 1, -1);
    if (k === 'linkpath') fail('PAX linkpath forbidden');
    if (k === 'path') paxPath = val;
    if (k === 'size') {
      if (!/^[0-9]+$/.test(val)) fail('PAX size invalid');
      paxSize = Number(val);
    }
    pos += recLen;
  }
  return { path: paxPath, size: paxSize };
}

function extractPackageJson(tar) {
  if (tar.length === 0 || tar.length % 512 !== 0) fail('tar size is not 512-byte aligned');
  const seen = new Set();
  let pax = null;
  let pkgBytes = null;
  for (let off = 0; off < tar.length;) {
    const head = tar.subarray(off, off + 512);
    if (head.every((b) => b === 0)) {
      if (pax) fail('dangling PAX header before EOF');
      if (!tar.subarray(off).every((b) => b === 0)) fail('non-zero data after tar EOF');
      break;
    }
    const wantSum = tarOctal(head.subarray(148, 156), 'checksum');
    let sum = 8 * 0x20;
    for (let i = 0; i < 512; i += 1) if (i < 148 || i >= 156) sum += head[i];
    if (sum !== wantSum) fail('tar header checksum mismatch');
    for (let i = 157; i < 257; i += 1) if (head[i] !== 0) fail('tar linkname forbidden');
    if (head[0] === 0) fail('tar header missing name');
    const flag = String.fromCharCode(head[156]);
    const size = tarOctal(head.subarray(124, 136), 'size');
    const dataStart = off + 512;
    const nextOff = dataStart + Math.ceil(size / 512) * 512;
    if (nextOff > tar.length) fail('tar entry truncated');
    if (flag === 'x') {
      if (pax || size > MAX_PAX) fail('invalid PAX header placement or size');
      pax = parsePax(tar.subarray(dataStart, dataStart + size));
      off = nextOff;
      continue;
    }
    if (flag !== '\0' && flag !== '0' && flag !== '5') fail(`unsupported tar typeflag ${flag}`);
    const magic = tarStr(head.subarray(257, 263));
    const rawPrefix = (magic === 'ustar' || magic === 'ustar ') ? tarStr(head.subarray(345, 500)) : '';
    const rawName = tarStr(head.subarray(0, 100));
    const hdrPath = rawPrefix ? `${rawPrefix}/${rawName}` : rawName;
    const entryPath = pax?.path ?? hdrPath;
    if (pax?.size !== undefined && pax.size !== size) fail('PAX size disagrees with tar header');
    pax = null;
    if (entryPath.includes('\0') || entryPath.includes('\\') || entryPath.startsWith('/')) {
      fail(`unsafe tar path ${entryPath}`);
    }
    if (flag === '5') {
      if (size !== 0) fail('tar directory has non-zero size');
      const norm = entryPath.replace(/\/+$/, '');
      const segs = norm.split('/');
      if (segs.some((s) => !s || s === '.' || s === '..') || (norm !== 'package' && !norm.startsWith('package/'))) {
        fail(`invalid tar directory ${entryPath}`);
      }
      if (seen.has(norm)) fail(`duplicate tar entry ${norm}`);
      seen.add(norm);
    } else {
      const segs = entryPath.split('/');
      if (!entryPath.startsWith('package/') || entryPath.endsWith('/') || segs.some((s) => !s || s === '.' || s === '..')) {
        fail(`invalid tar file path ${entryPath}`);
      }
      if (seen.has(entryPath)) fail(`duplicate tar entry ${entryPath}`);
      seen.add(entryPath);
      if (entryPath === 'package/package.json') pkgBytes = tar.subarray(dataStart, dataStart + size);
    }
    off = nextOff;
  }
  if (pax) fail('dangling PAX header');
  if (!pkgBytes) fail('tarball missing package/package.json');
  return JSON.parse(pkgBytes.toString('utf8'));
}

const resolveOnly = process.argv.includes('--resolve-file');
const handoverPath = envReq('HANDOVER_FILE');
const releaseKeyHex = envReq('RELEASE_KEY');
const expectedGithub = envReq('EXPECTED_GITHUB');
const expectedTag = envReq('EXPECTED_TAG');
const expectedCommit = envReq('EXPECTED_COMMIT');

if (!/^[0-9a-f]{64}$/.test(releaseKeyHex)) fail('RELEASE_KEY must be 64 lowercase hex chars');
const pubKey = crypto.createPublicKey({
  key: Buffer.concat([Buffer.from(SPKI_PREFIX, 'hex'), Buffer.from(releaseKeyHex, 'hex')]),
  format: 'der',
  type: 'spki',
});

const hStat = fs.statSync(handoverPath);
if (!hStat.isFile() || hStat.size > MAX_HANDOVER) fail('handover file exceeds 32 KiB cap');
const ev = JSON.parse(fs.readFileSync(handoverPath, 'utf8'));
if (!isObj(ev) || typeof ev.content !== 'string' || !Array.isArray(ev.tags)) fail('invalid handover envelope');
if (Buffer.byteLength(ev.content, 'utf8') > MAX_HANDOVER) fail('handover content exceeds 32 KiB cap');

const pqTags = ev.tags.filter((t) => Array.isArray(t) && t[0] === 'pq-sig');
if (pqTags.length !== 1) fail('handover must contain exactly one pq-sig tag');
const pqTag = pqTags[0];
if (pqTag.length !== 3 || pqTag[1] !== 'slh-dsa-sha2-128s' || !/^[0-9a-f]{15712}$/.test(pqTag[2])) {
  fail('invalid slh-dsa-sha2-128s pq-sig tag');
}
if (!crypto.verify(null, Buffer.from(ev.content, 'utf8'), { key: pubKey, context: CONTEXT }, Buffer.from(pqTag[2], 'hex'))) {
  fail('SLH-DSA-SHA2-128s signature verification failed');
}
process.stderr.write('SLH-DSA-SHA2-128s signature verified (SLH-DSA only; Schnorr signature and outer Nostr fields are not checked by anvil)\n');

const st = JSON.parse(ev.content);
if (!isObj(st)) fail('handover content must be a JSON object');
const keys = Object.keys(st);
if (keys.length !== FIELDS.length || FIELDS.some((f) => !Object.hasOwn(st, f))) {
  fail('handover content fields do not match canonical 14-field schema');
}
const canonical = {};
for (const k of [...FIELDS].sort()) canonical[k] = st[k];
if (ev.content !== JSON.stringify(canonical)) {
  fail('handover content must be canonical JSON without duplicate keys');
}
if (st.type !== 'npm-handover') fail(`expected type npm-handover, got ${String(st.type)}`);
if (typeof st.name !== 'string' || st.name.length > 214 || st.name.includes('..') || !/^(@[a-z0-9][a-z0-9._-]*\/)?[a-z0-9][a-z0-9._-]*$/.test(st.name)) {
  fail('invalid npm package name');
}
if (typeof st.version !== 'string' || st.version.length > 128 || !/^[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.-]+)?(\+[0-9A-Za-z.-]+)?$/.test(st.version)) {
  fail('invalid semver version');
}
if (typeof st['dist-tag'] !== 'string' || !/^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$/.test(st['dist-tag'])) fail('invalid dist-tag');
const wantFile = `${st.name.replace(/^@/, '').replace('/', '-')}-${st.version}.tgz`;
if (st.file !== wantFile || st.file.includes('/') || st.file.includes('..')) fail(`file must equal ${wantFile}`);
if (!isInt(st.size) || st.size > MAX_TARBALL) fail('invalid tarball size');
if (typeof st.sha256 !== 'string' || !/^[0-9a-f]{64}$/.test(st.sha256)) fail('invalid sha256');
if (typeof st.sha512 !== 'string' || !st.sha512.startsWith('sha512-')) fail('invalid sha512');
const rawSha512 = Buffer.from(st.sha512.slice(7), 'base64');
if (rawSha512.length !== 64 || `sha512-${rawSha512.toString('base64')}` !== st.sha512) fail('invalid sha512 base64');
if (st.github !== expectedGithub || !/^[A-Za-z0-9_.-]+\/[A-Za-z0-9_.-]+$/.test(st.github)) fail('github mismatch');
if (st.tag !== expectedTag || st.tag.includes('..') || st.tag.endsWith('.lock') || !/^[A-Za-z0-9][A-Za-z0-9._+-]{0,99}$/.test(st.tag)) fail('tag mismatch');
if (st.commit !== expectedCommit || !/^[0-9a-f]{40}([0-9a-f]{24})?$/.test(st.commit)) fail('commit mismatch');
if (typeof st.release !== 'string' || !/^[0-9a-f]{64}$/.test(st.release)) fail('invalid release event id');
const issuedAt = st['issued-at'];
const expiresAt = st['expires-at'];
if (!isInt(issuedAt) || !isInt(expiresAt) || expiresAt <= issuedAt || expiresAt - issuedAt > MAX_TTL) fail('invalid handover lifetime');
const now = Math.floor(Date.now() / 1000);
if (issuedAt > now + CLOCK_SKEW) fail('handover issued-at is in the future');
const expired = now >= expiresAt ? 1 : 0;

if (resolveOnly) {
  process.stdout.write(`file=${st.file}\n`);
  process.exit(0);
}

const tarballPath = envReq('TARBALL_FILE');
const tStat = fs.statSync(tarballPath);
if (!tStat.isFile() || tStat.size > MAX_TARBALL || tStat.size !== st.size) fail('tarball size mismatch');
const tBytes = fs.readFileSync(tarballPath);
if (crypto.createHash('sha256').update(tBytes).digest('hex') !== st.sha256) fail('tarball sha256 mismatch');
if (`sha512-${crypto.createHash('sha512').update(tBytes).digest('base64')}` !== st.sha512) fail('tarball sha512 mismatch');
const pkg = extractPackageJson(zlib.gunzipSync(tBytes, { maxOutputLength: MAX_TARBALL }));
if (!isObj(pkg) || pkg.name !== st.name || pkg.version !== st.version) fail('package.json name or version mismatch');
if (pkg.publishConfig?.provenance !== true) fail('package.json must set publishConfig.provenance to true');

process.stdout.write(
  `name=${st.name}\nversion=${st.version}\ndist_tag=${st['dist-tag']}\nfile=${st.file}\nsha512=${st.sha512}\nexpired=${expired}\n`,
);
