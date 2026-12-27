// Runs copies of scripts/musify.ps1 and scripts/tunnel.ps1 with a fake docker and a fake Zitadel, in a temporary
// folder. The copies cannot reach the real ones: their addresses are replaced and docker is not on their PATH.
//
//   node --test tests/musify.test.mjs            (Windows only)
import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { once } from 'node:events';
import { existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import http from 'node:http';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { after, before, beforeEach, test } from 'node:test';
import { fileURLToPath } from 'node:url';

const REPOSITORY = fileURLToPath(new URL('..', import.meta.url));
const LOGIN = 'http://host.docker.internal:3900/ui/v2/login';
const NEW_TUNNEL = 'https://new-name.trycloudflare.com';
const OLD_TUNNEL = 'https://old-name.trycloudflare.com';
const LOCAL_CALLBACK = 'http://localhost:3000/auth/callback';

let root;
let deploy;
let zitadel;
let server;

function copyScript(name, replacements) {
  let text = readFileSync(join(REPOSITORY, 'scripts', name), 'utf8');
  for (const [from, to] of replacements) {
    assert.ok(text.search(from) >= 0, `${name} no longer has ${from}`);
    text = text.replaceAll(from, to);
  }
  assert.doesNotMatch(text, /127\.0\.0\.1:(8080|8088|5111|8081|3000)|Start-Process wsl/);
  writeFileSync(join(deploy, 'scripts', name), text);
}

async function run(script, args, dockerFailure = '') {
  const environment = Object.fromEntries(Object.entries(process.env).filter(([name]) => name.toLowerCase() !== 'path'));
  const system = join(process.env.SystemRoot, 'System32');
  const child = spawn(
    join(system, 'WindowsPowerShell/v1.0/powershell.exe'),
    ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', join(deploy, 'scripts', script), ...args],
    {
      env: {
        ...environment,
        Path: `${join(root, 'bin')};${system}`,
        FAKE_DOCKER_DIRECTORY: root,
        FAKE_DOCKER_FAIL: dockerFailure,
      },
    },
  );
  let output = '';
  for (const stream of [child.stdout, child.stderr]) stream.on('data', (chunk) => (output += chunk));
  const [code] = await once(child, 'close');
  return { code, output };
}

const calls = () => (existsSync(join(root, 'calls')) ? readFileSync(join(root, 'calls'), 'utf8').trim().split('\n') : []);
const hasState = () => ['.env.stack', '.env.remote-url'].filter((name) => existsSync(join(deploy, name)));

function writeTunnelState() {
  writeFileSync(join(deploy, '.env.stack'), `# stack-mode: tunnel\nPUBLIC_WEB_URL=${OLD_TUNNEL}\n`);
  writeFileSync(join(deploy, '.env.remote-url'), `PUBLIC_REMOTE_URL=${OLD_TUNNEL}\r\nPUBLIC_REMOTE_HOST=old-name.trycloudflare.com\r\n`);
  writeFileSync(join(root, 'identity-domain'), 'old-name.trycloudflare.com');
  zitadel.login = `${OLD_TUNNEL}/ui/v2/login/`;
  zitadel.redirectUris = [LOCAL_CALLBACK, `${OLD_TUNNEL}/auth/callback`];
  zitadel.postLogoutRedirectUris = ['http://localhost:3000/', `${OLD_TUNNEL}/`];
}

function assertLocalIdentity() {
  assert.equal(zitadel.login, `${LOGIN}/`);
  assert.deepEqual(zitadel.redirectUris, [LOCAL_CALLBACK]);
  assert.deepEqual(zitadel.postLogoutRedirectUris, ['http://localhost:3000/']);
  assert.equal(readFileSync(join(root, 'identity-domain'), 'utf8'), 'host.docker.internal');
}

before(async () => {
  server = http.createServer(async (request, response) => {
    const body = JSON.parse(Buffer.concat(await request.toArray()).toString() || '{}');
    const call = `${request.method} ${request.url}`;
    const reply = (status, value) => response.writeHead(status, { 'content-type': 'application/json' }).end(JSON.stringify(value));
    if (zitadel.fail?.test(call)) return reply(500, { message: 'down' });
    switch (call) {
      case 'POST /management/v1/projects/_search':
        return reply(200, { result: [{ id: 'p1', name: 'Musify' }] });
      case 'POST /management/v1/projects/p1/apps/_search': {
        const { redirectUris, postLogoutRedirectUris } = zitadel;
        return reply(200, { result: [{ id: 'a1', name: 'Musify Web', oidcConfig: { clientId: 'web', redirectUris, postLogoutRedirectUris } }] });
      }
      case 'PUT /management/v1/projects/p1/apps/a1/oidc_config':
        Object.assign(zitadel, { redirectUris: body.redirectUris, postLogoutRedirectUris: body.postLogoutRedirectUris });
        return reply(200, {});
      case 'PUT /v2/features/instance':
        zitadel.login = body.loginV2.baseUri;
        return reply(200, {});
      case 'DELETE /admin/v1/trusted_domains/192.168.1.50':
        return zitadel.trusted.delete('192.168.1.50') ? reply(200, {}) : reply(404, { message: 'Errors.Instance.Domain.NotFound (COMMA-de3z9)' });
      case 'GET /.well-known/openid-configuration':
        return reply(200, { issuer: zitadel.issuer });
      default:
        return reply(request.method === 'GET' ? 200 : 404, {});
    }
  });
  await once(server.listen(0, '127.0.0.1'), 'listening');
});

after(() => server.close());

beforeEach((context) => {
  root = mkdtempSync(join(tmpdir(), 'musify-test-'));
  deploy = join(root, 'Deploy');
  const infra = join(root, 'Infra');
  for (const folder of [join(root, 'bin'), join(deploy, 'scripts'), join(infra, 'zitadel/.output/musify')]) mkdirSync(folder, { recursive: true });
  context.after(() => rmSync(root, { recursive: true, force: true }));

  const fake = `http://127.0.0.1:${server.address().port}`;
  const local = [/http:\/\/127\.0\.0\.1:\d+/g, fake];
  const sleep = [/Start-Sleep -Seconds \d+/g, 'Start-Sleep -Milliseconds 1'];
  copyScript('stack-lib.ps1', [sleep, [/Start-Process wsl\.exe .*/g, '']]);
  copyScript('tunnel.ps1', [local, sleep, [/\$PublicOrigin\/\.well-known/g, `${fake}/.well-known`]]);
  copyScript('musify.ps1', [local]);
  writeFileSync(join(root, 'bin/docker.cmd'), `@"${process.execPath}" "${join(REPOSITORY, 'tests/fake-docker.mjs')}" %*\r\n`);

  const settings = 'INFRA_DIR=../Infra\nWEB_CLIENT_ID=web\nAUTH_CLIENT_ID=api\n';
  writeFileSync(join(deploy, '.env.example'), 'S3_SECRET_KEY=template-s3\nWEB_APP_SESSION_SECRET=template-session\n');
  writeFileSync(join(deploy, '.env'), `${settings}S3_SECRET_KEY=own-s3\nWEB_APP_SESSION_SECRET=own-session\n`);
  writeFileSync(join(infra, 'compose.dev.yml'), '');
  writeFileSync(join(infra, '.env.example'), 'S3_SECRET_KEY=template-admin-s3\nZITADEL_ADMIN_PASSWORD=template-admin\n');
  writeFileSync(join(infra, '.env'), `S3_SECRET_KEY=own-admin-s3\nZITADEL_ADMIN_PASSWORD=own-admin\nZITADEL_LOGIN_BASE_URL=${LOGIN}\n`);
  writeFileSync(join(infra, 'zitadel/.output/admin-sa.pat'), 'admin\n');
  writeFileSync(join(infra, 'zitadel/.output/musify/zitadel.pat'), 'project\n');
  zitadel = {
    login: `${LOGIN}/`,
    issuer: NEW_TUNNEL,
    redirectUris: [LOCAL_CALLBACK],
    postLogoutRedirectUris: ['http://localhost:3000/'],
    trusted: new Set(['192.168.1.50']),
  };
});

test('up tunnel registers the new address and nothing of the old one', async () => {
  zitadel.redirectUris.push(`${OLD_TUNNEL}/auth/callback`);
  const { code, output } = await run('musify.ps1', ['up', 'tunnel']);
  assert.equal(code, 0, output);
  assert.equal(zitadel.login, `${NEW_TUNNEL}/ui/v2/login/`);
  assert.deepEqual(zitadel.redirectUris, [LOCAL_CALLBACK, `${NEW_TUNNEL}/auth/callback`]);
  assert.deepEqual(hasState(), ['.env.stack', '.env.remote-url']);
});

const FAILURES = [
  ['the tunnel does not start', { docker: '--force-recreate musify-development-tunnel$' }],
  ['the application cannot be read', { zitadel: /apps\/_search/, once: true }],
  ['the callbacks cannot be written', { zitadel: /oidc_config/, once: true }],
  ['the login address cannot be written', { zitadel: /features/, once: true }],
  ['the identity provider does not start with the tunnel address', { docker: 'remote-identity.yml' }],
  ['the public address answers for another issuer', { issuer: 'https://else.example.com' }],
  ['the services do not start with the public addresses', { docker: '--no-deps --build' }],
];
for (const [name, failure] of FAILURES) {
  test(`up tunnel puts everything back when ${name}`, async () => {
    if (failure.issuer) zitadel.issuer = failure.issuer;
    if (failure.zitadel) {
      zitadel.fail = { test: (call) => failure.zitadel.test(call) && !(zitadel.fail = undefined) };
    }
    const { code, output } = await run('musify.ps1', ['up', 'tunnel'], failure.docker);
    assert.notEqual(code, 0, output);
    assertLocalIdentity();
    assert.deepEqual(hasState(), []);
    const tunnelCalls = calls().filter((call) => call.endsWith('musify-development-tunnel'));
    assert.equal(tunnelCalls.at(-1), 'rm -f musify-development-tunnel');
  });
}

test('up tunnel does not open the tunnel when it could not undo it', async () => {
  rmSync(join(root, 'Infra/zitadel/.output/admin-sa.pat'));
  const { code } = await run('musify.ps1', ['up', 'tunnel']);
  assert.notEqual(code, 0);
  assert.equal(calls().some((call) => call.endsWith('musify-development-tunnel')), false);
});

test('a failed restore keeps the state, and down finishes it', async () => {
  zitadel.fail = /features/;
  const failed = await run('musify.ps1', ['up', 'tunnel']);
  assert.notEqual(failed.code, 0);
  assert.deepEqual(hasState(), ['.env.stack', '.env.remote-url']);
  assert.ok(calls().includes('rm -f musify-development-tunnel'));

  const stillFailing = await run('musify.ps1', ['down']);
  assert.notEqual(stillFailing.code, 0);
  assert.match(calls().at(-1), / down --remove-orphans$/);
  assert.deepEqual(hasState(), ['.env.stack', '.env.remote-url']);

  zitadel.fail = undefined;
  const { code, output } = await run('musify.ps1', ['down']);
  assert.equal(code, 0, output);
  assertLocalIdentity();
  assert.deepEqual(hasState(), []);
});

for (const [name, prepare] of [
  ['with its state file', () => {}],
  ['without its state file', () => rmSync(join(deploy, '.env.remote-url'))],
]) {
  test(`down restores a tunnel left open by an earlier version, ${name}`, async () => {
    writeTunnelState();
    prepare();
    const { code, output } = await run('musify.ps1', ['down']);
    assert.equal(code, 0, output);
    assertLocalIdentity();
    assert.deepEqual(hasState(), []);
    assert.ok(calls().includes('rm -f musify-development-tunnel'));
    assert.match(calls().at(-1), / down --remove-orphans$/);
  });
}

test('lan and tunnel refuse template secrets by name and touch nothing; local works', async () => {
  writeFileSync(join(deploy, '.env'), 'INFRA_DIR=../Infra\nWEB_CLIENT_ID=web\nAUTH_CLIENT_ID=api\nS3_SECRET_KEY="template-s3"\nWEB_APP_SESSION_SECRET=\n');
  writeFileSync(join(root, 'Infra/.env'), 'S3_SECRET_KEY=own-admin-s3\nZITADEL_ADMIN_PASSWORD=template-admin\n');
  for (const mode of ['lan', 'tunnel']) {
    const { code, output } = await run('musify.ps1', ['up', mode]);
    assert.notEqual(code, 0);
    assert.match(output, /S3_SECRET_KEY in .*Deploy/s);
    assert.match(output, /WEB_APP_SESSION_SECRET in .*Deploy/s);
    assert.match(output, /ZITADEL_ADMIN_PASSWORD in .*Infra/s);
    assert.doesNotMatch(output, /template-|own-/);
  }
  assert.deepEqual(calls(), []);

  const { code, output } = await run('musify.ps1', ['up']);
  assert.equal(code, 0, output);
});

test('down removes the LAN address from the trusted domains', async () => {
  writeFileSync(join(deploy, '.env.stack'), '# stack-mode: lan\nLAN_HOST_IP=192.168.1.50\n');
  const { code, output } = await run('musify.ps1', ['down']);
  assert.equal(code, 0, output);
  assert.equal(zitadel.trusted.size, 0);
  assert.deepEqual(hasState(), []);
});

test('up stops before starting anything when the infrastructure has no storage network', async () => {
  const { code, output } = await run('musify.ps1', ['up'], 'network inspect infra-storage');
  assert.notEqual(code, 0);
  assert.match(output, /musify infra up/);
  assert.equal(calls().some((call) => / up /.test(call)), false);
});

test('infra up applies changes to a running infrastructure, except under a tunnel', async () => {
  const { code, output } = await run('musify.ps1', ['infra', 'up']);
  assert.equal(code, 0, output);
  // The one-shot job goes apart: `--wait` fails when a container ends.
  assert.match(calls().at(-2), /--project-name infra-dev .* up -d --wait --wait-timeout 300 postgres zitadel$/);
  assert.match(calls().at(-1), /--project-name infra-dev .* up --no-deps --exit-code-from provision provision$/);

  writeTunnelState();
  const count = calls().filter((call) => / up /.test(call)).length;
  const refused = await run('musify.ps1', ['infra', 'up']);
  assert.notEqual(refused.code, 0);
  assert.equal(calls().filter((call) => / up /.test(call)).length, count);
});

test('infra up fails when the provision job fails', async () => {
  const { code } = await run('musify.ps1', ['infra', 'up'], 'exit-code-from provision');
  assert.notEqual(code, 0);
});

test('the first run does every bootstrap job, and the client ids come last', async () => {
  writeFileSync(join(deploy, '.env'), 'INFRA_DIR=../Infra\nWEB_CLIENT_ID=\nAUTH_CLIENT_ID=\n');
  writeFileSync(join(root, 'old-worker'), '');
  const { code, output } = await run('musify.ps1', ['up']);
  assert.equal(code, 0, output);
  const steps = calls().filter((call) => / up /.test(call) || call.startsWith('rm ')).map((call) => call.replace(/^.*--profile apps /, ''));
  assert.deepEqual(steps, [
    'up --build --abort-on-container-failure keys-init migrate seaweedfs-init',
    'up --exit-code-from zitadel-init zitadel-init',
    'rm -f old-worker-id',
    'up -d --build musify-api musify-worker musify-gateway musify-web-player musify-development-edge',
  ]);
  assert.match(readFileSync(join(deploy, '.env.stack'), 'utf8'), /^ZITADEL_ADMIN_PAT_DIR=\.\.\/Infra\/zitadel\/\.output$/m);
});
