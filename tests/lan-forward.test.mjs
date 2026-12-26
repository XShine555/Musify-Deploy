// Runs scripts/lan-forward.mjs in front of fake services. It needs the stack's own ports free, so run it in a
// container without a network:
//
//   docker run --rm --network none -v ./scripts:/scripts:ro -v ./tests:/tests:ro node:24.24.0-alpine3.25 node --test /tests/lan-forward.test.mjs
import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { once } from 'node:events';
import http from 'node:http';
import net from 'node:net';
import { after, before, test } from 'node:test';
import { fileURLToPath } from 'node:url';

const LAN = '127.0.0.2';
const UPLOAD_URL = 'http://host.docker.internal:8333/webapi-storage/temp/a?X-Amz-Signature=x';
const servers = [];
let forwarder;

function send(port, path, { method = 'GET', headers = {}, body } = {}) {
  return new Promise((resolve, reject) => {
    const request = http.request({ host: LAN, port, path, method, headers }, async (response) => {
      const chunks = await response.toArray();
      resolve({ status: response.statusCode, headers: response.headers, text: Buffer.concat(chunks).toString() });
    });
    request.on('error', reject).end(body);
  });
}

before(async () => {
  for (const port of [8080, 3900, 8333, 5111, 8081]) {
    const server = http.createServer(async (request, response) => {
      const received = Buffer.concat(await request.toArray()).toString();
      const answer = { method: request.method, path: request.url, host: request.headers.host, received, uploadUrl: UPLOAD_URL };
      response.setHeader('content-type', 'application/json').end(JSON.stringify(answer));
    });
    server.on('upgrade', (request, socket) => {
      socket.write('HTTP/1.1 101 Switching Protocols\r\nConnection: Upgrade\r\nUpgrade: websocket\r\n\r\n');
      socket.on('data', (data) => socket.end(`${request.url} ${data}`));
    });
    servers.push(server.listen(port, '127.0.0.1'));
    await once(server, 'listening');
  }
  forwarder = spawn(process.execPath, [fileURLToPath(new URL('../scripts/lan-forward.mjs', import.meta.url))], {
    env: { ...process.env, LAN_HOST_IP: LAN },
  });
  let output = '';
  while (output.split('\n').length <= servers.length) output += (await once(forwarder.stdout, 'data'))[0];
});

after(() => {
  forwarder?.kill();
  for (const server of servers) server.close();
});

test('identity: only the routes that sign-in needs', async () => {
  const allowed = ['/.well-known/openid-configuration', '/oauth/v2/authorize?a=../b', '/oidc/v1/userinfo', '/ui/login/x', '/ui/v2/login/login', '/assets/v1/logo'];
  const refused = [
    '/', '/ui/console', '/ui/console/', '/management/v1/projects', '/admin/v1/instances/me', '/auth/v1/users/me', '/system/v1/x',
    '/debug/healthz', '/v2/features/instance', '/zitadel.user.v2.UserService/ListUsers', '/OAuth/v2/token', '/oauth/v2',
    '/oauth/v2/../../admin/v1/x', '/oauth/v2/%2e%2e/%2E%2E/admin/v1/x', '/oauth/v2/..%2f..%2fadmin/v1/x', '/oauth/v2/..', '/oauth/v2//admin',
    '/oauth/v2/..\\..\\admin', '//admin/v1/x', 'http://127.0.0.1:8080/admin/v1/x',
  ];
  for (const port of [8080, 3900]) {
    for (const path of allowed) assert.equal((await send(port, path)).status, 200, `${port} ${path}`);
    for (const path of refused) assert.equal((await send(port, path)).status, 404, `${port} ${path}`);
  }
  assert.equal((await send(8080, '/oauth/v2/token', { method: 'POST', body: 'a=b' })).status, 200);
  assert.equal((await send(8080, '/assets/v1/logo', { method: 'POST' })).status, 404);
});

test('storage: only signed transfers of objects in the bucket', async () => {
  const signed = '/webapi-storage/temp/a?X-Amz-Signature=x';
  const upload = await send(8333, signed, { method: 'PUT', body: 'audio' });
  assert.equal(upload.status, 200);
  const { host, received, path } = JSON.parse(upload.text);
  assert.deepEqual({ host, received, path }, { host: 'host.docker.internal:8333', received: 'audio', path: signed });
  assert.equal((await send(8333, '/webapi-storage/temp/a')).status, 404);
  assert.equal((await send(8333, '/webapi-storage/?X-Amz-Signature=x')).status, 404);
  assert.equal((await send(8333, '/other/a?X-Amz-Signature=x')).status, 404);
  assert.equal((await send(8333, '/webapi-storage/../other/a?X-Amz-Signature=x')).status, 404);
  assert.equal((await send(8333, signed, { method: 'DELETE' })).status, 404);
});

test('API: the upload address is one the phone can reach', async () => {
  const response = await send(5111, '/tracks/upload');
  assert.equal(JSON.parse(response.text).uploadUrl, UPLOAD_URL.replace('host.docker.internal', LAN));
});

test('API: the playback hub upgrades to a WebSocket', async () => {
  const socket = net.connect(5111, LAN);
  socket.write(`GET /playback/hub?id=1 HTTP/1.1\r\nHost: ${LAN}\r\nConnection: Upgrade\r\nUpgrade: websocket\r\n\r\n`);
  const [head] = await once(socket, 'data');
  assert.match(head.toString(), /^HTTP\/1\.1 101 /);
  socket.write('hello');
  const rest = await socket.toArray();
  assert.equal(Buffer.concat(rest).toString(), '/playback/hub?id=1 hello');
});
