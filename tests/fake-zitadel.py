"""The part of Zitadel's management API that scripts/zitadel-init.sh uses, for tests/zitadel-init.sh.

POST /test/reset starts over: {"apps": [...], "fail_at": <request number or 0>, "failure": "error|empty|html|drop"}.
GET /test/state returns the apps and the requests received since then.
"""
import json
import re
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

PAT = 'test-pat'
PROJECT = '/management/v1/projects/p1'
state = {}


def reset(apps=(), fail_at=0, failure='error'):
    state.update(apps={app['id']: app for app in apps}, roles=[], project={'id': 'p1', 'name': 'Musify'},
                 requests=[], fail_at=fail_at, failure=failure)


def named(items, body):
    wanted = body['queries'][0]['nameQuery']['name']
    return {'details': {}, 'result': [item for item in items if item['name'] == wanted]}


def answer(method, path, body):
    app = re.fullmatch(PROJECT + r'/apps/(a\d+)(/oidc_config(?:/_generate_client_secret)?)?', path)
    if (method, path) == ('POST', '/management/v1/projects/_search'):
        return named([state['project']], body)
    if (method, path) == ('GET', PROJECT):
        return {'project': state['project']}
    if (method, path) == ('PUT', PROJECT):
        state['project'].update(body)
        return {'details': {}}
    if (method, path) == ('POST', PROJECT + '/roles/_search'):
        return {'result': state['roles']} if state['roles'] else {'details': {}}
    if (method, path) == ('POST', PROJECT + '/roles'):
        state['roles'].append({'key': body['roleKey']})
        return {'details': {}}
    if (method, path) == ('POST', PROJECT + '/apps/_search'):
        return named(state['apps'].values(), body)
    if (method, path) == ('POST', PROJECT + '/apps/oidc'):
        number = len(state['apps']) + 1
        name = body.pop('name')
        state['apps'][f'a{number}'] = {'id': f'a{number}', 'name': name, 'oidcConfig': {**body, 'clientId': f'client-{number}'}}
        secret = {'clientSecret': 'created-secret'} if 'BASIC' in body['authMethodType'] else {}
        return {'appId': f'a{number}', 'clientId': f'client-{number}', **secret}
    if app and method == 'GET' and not app[2]:
        return {'app': state['apps'][app[1]]}
    if app and method == 'PUT' and app[2] == '/oidc_config':
        state['apps'][app[1]]['oidcConfig'].update(body)
        return {'details': {}}
    if app and method == 'POST' and app[2]:
        return {'clientSecret': 'generated-secret'}
    return None


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *_):
        pass

    def send(self, status, content):
        self.send_response(status)
        self.send_header('Content-Length', str(len(content)))
        self.end_headers()
        self.wfile.write(content)

    def handle_request(self):
        length = int(self.headers.get('Content-Length') or 0)
        body = json.loads(self.rfile.read(length) or b'{}')
        if self.path == '/test/reset':
            reset(**body)
            return self.send(200, b'{}')
        if self.path == '/test/state':
            return self.send(200, json.dumps({'apps': list(state['apps'].values()), 'requests': state['requests']}).encode())
        # Like the real one, it knows its instance only by the public host.
        if (self.headers['Host'], self.headers['X-Forwarded-Proto']) != ('auth.example.com', 'https'):
            return self.send(404, b'{"message": "unknown instance"}')
        if self.path == '/.well-known/openid-configuration':
            return self.send(200, b'{}')
        if self.headers['Authorization'] != f'Bearer {PAT}':
            return self.send(401, b'{"message": "invalid token"}')

        state['requests'].append(f'{self.command} {self.path}')
        if len(state['requests']) == state['fail_at']:
            if state['failure'] == 'drop':
                return self.connection.close()
            return self.send(*{'error': (500, b'{"message": "down"}'), 'empty': (200, b''), 'html': (200, b'<html>')}[state['failure']])
        result = answer(self.command, self.path, body)
        return self.send(200, json.dumps(result).encode()) if result is not None else self.send(404, b'{"message": "no route"}')

    do_GET = do_POST = do_PUT = handle_request


reset()
ThreadingHTTPServer(('127.0.0.1', 8080), Handler).serve_forever()
