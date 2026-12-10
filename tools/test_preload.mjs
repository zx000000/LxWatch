// 用 Node 模拟 Swift 宿主，验证 LxPreload.js + 洛雪源协议全链路。
import { readFileSync } from 'node:fs';
import crypto from 'node:crypto';
import vm from 'node:vm';
import http from 'node:http';
import https from 'node:https';

const preloadSrc = readFileSync('Shared/LxPreload.js', 'utf8');
const nodeSetTimeout = setTimeout;
const KEY = 'test-key-123';
const results = [];
const ok = (name, cond, extra='') => { results.push([name, !!cond, extra]); console.log((cond?'PASS':'FAIL')+' '+name+(extra?' :: '+extra:'')); };

// ---- 模拟原生桥接 ----
const pendingNativeReqs = new Map();
let initInfo = null, lastResponse = null, updateAlert = null;
const nativeCall = (key, action, data) => {
  if (key !== KEY) throw new Error('bad key');
  const d = JSON.parse(data);
  if (action === 'init') { initInfo = d; return; }
  if (action === 'showUpdateAlert') { updateAlert = d; return; }
  if (action === 'request') {
    // 用 Node fetch 代理网络请求
    const { requestKey, url, options } = d;
    const ctrl = new AbortController();
    pendingNativeReqs.set(requestKey, ctrl);
    const headers = options.headers || {};
    const u = new URL(url);
    const lib = u.protocol === 'https:' ? https : http;
    const reqOpts = { method: (options.method || 'get').toUpperCase(), headers };
    let postData = null;
    if (options.body) postData = options.body;
    else if (options.form) { postData = new URLSearchParams(options.form).toString(); reqOpts.headers['Content-Type'] = 'application/x-www-form-urlencoded'; }
    const req = lib.request(u, reqOpts, (res) => {
      const chunks = [];
      res.on('data', (c) => chunks.push(c));
      res.on('end', () => {
        const body = Buffer.concat(chunks).toString('utf8');
        callJs('response', { requestKey, response: { statusCode: res.statusCode, statusMessage: res.statusMessage, headers: res.headers, body } });
      });
    });
    req.on('error', (e) => callJs('response', { requestKey, error: String(e) }));
    if (postData) req.write(postData);
    req.end();
    return;
  }
  if (action === 'cancelRequest') { pendingNativeReqs.get(d)?.abort(); pendingNativeReqs.delete(d); return; }
  if (action === 'response') { lastResponse = d; return; }
  throw new Error('unknown native action ' + action);
};
const ctx = {
  __lx_native_call__: nativeCall,
  __lx_native_call__set_timeout: (id, ms) => nodeSetTimeout(() => callJs('__set_timeout__', id), ms),
  __lx_native_call__utils_str2b64: (s) => Buffer.from(s, 'utf8').toString('base64'),
  __lx_native_call__utils_b642buf: (b64) => JSON.stringify([...Buffer.from(b64, 'base64')]),
  __lx_native_call__utils_str2md5: (s) => crypto.createHash('md5').update(s, 'utf8').digest('hex'),
  __lx_native_call__utils_aes_encrypt: (b64data, b64key, b64iv, mode) => {
    const data = Buffer.from(b64data, 'base64'), key = Buffer.from(b64key, 'base64');
    const iv = b64iv ? Buffer.from(b64iv, 'base64') : null;
    const algo = mode === 'AES/CBC/PKCS7Padding' ? 'aes-128-cbc' : 'aes-128-ecb';
    const c = crypto.createCipheriv(algo, key, iv);
    return Buffer.concat([c.update(data), c.final()]).toString('base64');
  },
};
function callJs(action, data) {
  return globalThis.__lx_native__(KEY, action, data === undefined ? undefined : JSON.stringify(data));
}

// ---- 跑 preload + lx_setup ----
for (const [k, v] of Object.entries(ctx)) globalThis[k] = v;
vm.runInThisContext(preloadSrc);
const testScript = `/*!
 * @name 测试音源
 * @description v1.0.0
 * @version v1.0.0
 * @author test
 */
lx.send('inited', { sources: { wy: { type: 'music', actions: ['musicUrl'], qualitys: ['128k','320k','flac'] } } });
lx.on('request', async ({ source, action, info }) => {
  if (action === 'musicUrl') {
    if (info.musicInfo.id === 'via-network') {
      // 走 lx.request 真实网络：用 iTunes 查一首歌，返回 previewUrl
      const body = await new Promise((resolve, reject) => {
        lx.request('https://itunes.apple.com/search?term=' + encodeURIComponent(info.musicInfo.name) + '&media=music&entity=song&limit=1', { method: 'get', timeout: 15000 }, (err, resp, b) => err ? reject(err) : resolve(b));
      });
      const j = JSON.parse(body);
      if (!j.results || !j.results[0]) throw new Error('not found');
      return j.results[0].previewUrl;
    }
    return 'https://example.com/music/' + info.musicInfo.id + '.mp3';
  }
  throw new Error('unsupported action');
});`;
globalThis.lx_setup(KEY, 'user_api_1', '测试音源', 'v1.0.0', 'v1.0.0', 'test', '', testScript);
vm.runInThisContext(testScript);
await new Promise(r => nodeSetTimeout(r, 300));
ok('init 声明平台 wy', initInfo?.status === true && initInfo?.info?.sources?.wy?.type === 'music', JSON.stringify(initInfo?.info));
ok('init 音质过滤', JSON.stringify(initInfo?.info?.sources?.wy?.qualitys) === JSON.stringify(['128k','320k','flac']));

// ---- 宿主请求 musicUrl（固定地址分支） ----
callJs('request', { requestKey: 'rk1', data: { source: 'wy', action: 'musicUrl', info: { type: 'wy', musicInfo: { name: '晴天', singer: '周杰伦', id: '12345' } } } });
await new Promise(r => nodeSetTimeout(r, 300));
ok('musicUrl 固定地址', lastResponse?.status === true && lastResponse?.result?.data?.url === 'https://example.com/music/12345.mp3', JSON.stringify(lastResponse));

// ---- musicUrl 经 lx.request 真实网络 ----
callJs('request', { requestKey: 'rk2', data: { source: 'wy', action: 'musicUrl', info: { type: 'wy', musicInfo: { name: '晴天', singer: '周杰伦', id: 'via-network' } } } });
await new Promise(r => nodeSetTimeout(r, 8000));
ok('musicUrl 经 lx.request 走 iTunes', lastResponse?.status === true && /^https:\/\/.*\.m4a/.test(lastResponse?.result?.data?.url || ''), JSON.stringify(lastResponse?.result?.data?.url));

// ---- 工具函数 ----
const lx = globalThis.lx;
ok('md5', lx.utils.crypto.md5('hello') === '5d41402abc4b2a76b9719d911017c592');
ok('buffer base64 roundtrip', lx.utils.buffer.bufToString(lx.utils.buffer.from('hello world', 'utf8'), 'utf8') === 'hello world');
ok('buffer hex', lx.utils.buffer.bufToString(lx.utils.buffer.from('00ff10', 'hex'), 'hex') === '00ff10');
// AES-CBC 与 Node 互通
const aesOut = lx.utils.crypto.aesEncrypt(lx.utils.buffer.from('hello world 1234', 'utf8'), 'aes-128-cbc', lx.utils.buffer.from('0123456789abcdef', 'utf8'), lx.utils.buffer.from('abcdef0123456789', 'utf8'));
const decipher = crypto.createDecipheriv('aes-128-cbc', Buffer.from('0123456789abcdef'), Buffer.from('abcdef0123456789'));
const plain = Buffer.concat([decipher.update(Buffer.from(aesOut)), decipher.final()]).toString();
ok('aes-128-cbc 与 Node 互通', plain === 'hello world 1234');
// RSA NoPadding roundtrip：生成 1024 位密钥，JS 加密 -> Node 解密
const { publicKey, privateKey } = crypto.generateKeyPairSync('rsa', { modulusLength: 1024 });
const pubPem = publicKey.export({ type: 'spki', format: 'pem' });
const msg = lx.utils.buffer.from('rsa-test-message', 'utf8');
const enc = lx.utils.crypto.rsaEncrypt(msg, pubPem);
const dec = crypto.privateDecrypt({ key: privateKey, padding: crypto.constants.RSA_NO_PADDING }, Buffer.from(enc));
ok('rsa NoPadding roundtrip', dec.toString('utf8').replace(/^\0+/, '') === 'rsa-test-message');
// setTimeout 桥接
let fired = false;
nodeSetTimeout(() => { fired = true; }, 0);
globalThis.setTimeout(() => { fired = 'lx-timeout'; }, 50);
await new Promise(r => nodeSetTimeout(r, 200));
ok('lx setTimeout 桥接', fired === 'lx-timeout');
ok('eval 被禁', (() => { try { eval('1+1'); return false; } catch { return true; } })());

const failed = results.filter(r => !r[1]);
console.log(failed.length === 0 ? 'ALL PASS' : `FAILED: ${failed.length} 项`);
process.exit(failed.length === 0 ? 0 : 1);
