#!/usr/bin/env python3
"""Real HTTP smoke test; isolated state, no display, no agent prompts."""
import http.cookiejar
import json
import os
from pathlib import Path
import re
import socket
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.request

class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        return None

binary = str(Path(sys.argv[1]).resolve())
assert 'splash-server' in subprocess.check_output([binary, '--version'], text=True)
assert 'ssh -N' in subprocess.check_output([binary, '--help'], text=True)
with tempfile.TemporaryDirectory(prefix='splash-http-') as directory:
    project = Path(directory, 'Mobile Calculator')
    project.mkdir()
    with socket.socket() as sock:
        sock.bind(('127.0.0.1', 0))
        port = sock.getsockname()[1]
    url = f'http://127.0.0.1:{port}'
    env = dict(os.environ)
    env.pop('DISPLAY', None)
    process = subprocess.Popen([binary, '--port', str(port), '--data-dir', directory, '--name', 'HTTP test', str(project)], env=env, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE)
    try:
        for _ in range(200):
            try:
                with urllib.request.urlopen(url, timeout=1) as page:
                    assert b'Connect to your workspace' in page.read()
                break
            except urllib.error.URLError:
                if process.poll() is not None:
                    raise RuntimeError(process.stderr.read().decode())
                time.sleep(0.05)
        else:
            raise RuntimeError('Server failed to start')
        duplicate = subprocess.run([binary, '--port', '1', '--data-dir', directory], env=env, capture_output=True, timeout=10)
        assert duplicate.returncode != 0 and b'Another Splash server' in duplicate.stderr
        mobile_projects = url + '/__mobile/v1/projects'
        try:
            urllib.request.urlopen(mobile_projects, timeout=5)
            raise AssertionError('Project names were readable without signing in')
        except urllib.error.HTTPError as error:
            assert error.code == 401
        token = Path(directory, 'server.token').read_text()
        browser = urllib.request.build_opener(urllib.request.HTTPCookieProcessor(http.cookiejar.CookieJar()))
        login = urllib.request.Request(url + '/login', token.encode(), {'Origin': url, 'Content-Type': 'text/plain'})
        assert browser.open(login, timeout=5).status == 204
        # The server registers CLI projects asynchronously on startup.
        deadline = time.monotonic() + 5
        while True:
            with browser.open(mobile_projects, timeout=5) as response:
                assert response.headers['Cache-Control'] == 'no-store'
                mobile = json.load(response)
            assert set(mobile) == {'host', 'projects', 'features'} and mobile['host'] == 'HTTP test'
            assert {'agent_management', 'project_management'} <= set(mobile['features'])
            if mobile['projects'] or time.monotonic() >= deadline:
                break
            time.sleep(0.05)
        [listed] = mobile['projects']
        assert set(listed) == {'id', 'name'} and listed['name'] == project.name
        mobile_sessions = url + '/__mobile/v1/sessions'
        for opener, route, status in [
            (urllib.request, mobile_sessions + '?project=' + listed['id'], 401),
            (browser, mobile_sessions, 400),
            (browser, mobile_sessions + '?project=missing', 404),
        ]:
            try:
                open_url = opener.urlopen if opener is urllib.request else opener.open
                open_url(route, timeout=5)
                raise AssertionError(f'Expected HTTP {status} for mobile sessions')
            except urllib.error.HTTPError as error:
                assert error.code == status
        with browser.open(mobile_sessions + '?project=' + listed['id'], timeout=5) as response:
            assert response.headers['Cache-Control'] == 'no-store'
            assert json.load(response) == []
        mobile_conversation = url + '/__mobile/v1/conversation'
        mobile_prompt = url + '/__mobile/v1/prompt'
        mobile_cancel = url + '/__mobile/v1/cancel'
        verify_mobile_requests = [
            (urllib.request.urlopen, urllib.request.Request(mobile_cancel, b'{"session":"unknown"}', {'Content-Type': 'application/json'}), 401),
            (browser.open, urllib.request.Request(mobile_cancel, b'{"session":"unknown"}', {'Content-Type': 'application/json'}), 404),
            (browser.open, urllib.request.Request(mobile_cancel, b'{"session":"unknown"}', {'Origin': 'https://other.example', 'Content-Type': 'application/json'}), 403),
            (browser.open, urllib.request.Request(mobile_cancel, b'{"session":"unknown","text":"x"}', {'Content-Type': 'application/json'}), 400),
            (urllib.request.urlopen, mobile_conversation + '?session=unknown', 401),
            (browser.open, mobile_conversation + '?session=unknown', 404),
            (browser.open, mobile_conversation + '?session=unknown&session=other', 400),
            (browser.open, urllib.request.Request(mobile_prompt, b'{"session":"unknown","text":""}', {'Content-Type': 'application/json'}), 400),
            (browser.open, urllib.request.Request(mobile_prompt, b'{"session":"unknown","text":"hello"}', {'Content-Type': 'application/json'}), 404),
            (browser.open, urllib.request.Request(mobile_prompt, b'{"session":"unknown","text":"hello"}', {'Origin': 'https://other.example', 'Content-Type': 'application/json'}), 403),
        ]
        for opener, request, expected in verify_mobile_requests:
            try:
                opener(request, timeout=5)
                raise AssertionError(f'Expected HTTP {expected} for mobile conversation or prompt')
            except urllib.error.HTTPError as error:
                assert error.code == expected
        bad_projects = urllib.request.Request(mobile_projects, headers={'Origin': 'https://other.example'})
        try:
            browser.open(bad_projects, timeout=5)
            raise AssertionError('A foreign origin could read projects')
        except urllib.error.HTTPError as error:
            assert error.code == 403
        with browser.open(url + '/__server/state', timeout=5) as response:
            assert json.load(response)['name'] == 'HTTP test'
            assert 'Set-Cookie' not in response.headers
        renew = urllib.request.Request(url + '/__server/renew', method='POST', headers={'Origin': url})
        with browser.open(renew, timeout=5) as response:
            assert response.status == 204 and 'Max-Age=2592000' in response.headers['Set-Cookie']
        with browser.open(url, timeout=5) as response:
            page = response.read()
            assert b'/server-bridge.js' in page
            assert response.headers['Cache-Control'] == 'no-store'
        # The page is never stored. Its content-hashed script is kept by the
        # browser and revalidates with 304 instead of its body (needs a frontend build).
        cached = ''
        script = re.search(rb'"\./(assets/[^"]+\.js)"', page)
        if script:
            asset = f'{url}/{script.group(1).decode()}'
            with browser.open(asset, timeout=5) as response:
                policy = response.headers['Cache-Control']
                etag = response.headers['ETag']
            assert policy == 'private, max-age=31536000, immutable', policy
            try:
                browser.open(urllib.request.Request(asset, headers={'If-None-Match': etag}), timeout=5)
                raise AssertionError('Expected 304 for a matching validator')
            except urllib.error.HTTPError as error:
                assert error.code == 304
                assert error.headers['ETag'] == etag
                assert error.headers['Cache-Control'] == policy
            cached = 'hashed asset caching, '
        bad = urllib.request.Request(url + '/__server/state', headers={'Origin': 'https://other.example'})
        try:
            browser.open(bad, timeout=5)
            raise AssertionError('Foreign origin was accepted')
        except urllib.error.HTTPError as error:
            assert error.code == 403
        print(f'HTTP server: login, authenticated assets/state, {cached}origin checks and headless startup passed')
    finally:
        process.terminate()
        process.wait(timeout=10)

# Subpath + public-origin + Bearer + rate-limit checks
with tempfile.TemporaryDirectory(prefix='splash-http-sub-') as directory:
    with socket.socket() as sock:
        sock.bind(('127.0.0.1', 0))
        port = sock.getsockname()[1]
    url = f'http://127.0.0.1:{port}'
    env = dict(os.environ)
    env.pop('DISPLAY', None)
    process = subprocess.Popen(
        [
            binary,
            '--port', str(port),
            '--data-dir', directory,
            '--name', 'MacBook Test',
            '--public-origin', 'https://splash.junzerg.cn',
            '--base-path', '/hosts/mac',
            '--allow-same-origin-frame',
        ],
        env=env,
        stdout=subprocess.DEVNULL,
        stderr=subprocess.PIPE,
    )
    try:
        for _ in range(200):
            try:
                req = urllib.request.Request(url + '/hosts/mac/', headers={'Host': 'splash.junzerg.cn'})
                with urllib.request.urlopen(req, timeout=1) as page:
                    body = page.read()
                    assert b'Connect to your workspace' in body
                    assert b'/hosts/mac/login.js' in body
                break
            except urllib.error.URLError:
                if process.poll() is not None:
                    raise RuntimeError(process.stderr.read().decode())
                time.sleep(0.05)
        else:
            raise RuntimeError('Subpath server failed to start')

        # Missing trailing slash -> 308 to /hosts/mac/
        no_redir = urllib.request.build_opener(NoRedirect())
        try:
            no_redir.open(urllib.request.Request(url + '/hosts/mac', headers={'Host': 'splash.junzerg.cn'}), timeout=5)
            raise AssertionError('Expected 308 redirect for /hosts/mac')
        except urllib.error.HTTPError as err:
            assert err.code == 308
            assert err.headers['Location'] == '/hosts/mac/'
            assert "frame-ancestors 'self'" in err.headers['Content-Security-Policy']

        token = Path(directory, 'server.token').read_text().strip()
        # Bearer auth works on /hosts/mac/__server/state
        bearer_req = urllib.request.Request(
            url + '/hosts/mac/__server/state',
            headers={'Host': 'splash.junzerg.cn', 'Authorization': f'Bearer {token}'},
        )
        with urllib.request.urlopen(bearer_req, timeout=5) as resp:
            info = json.load(resp)
            assert info['name'] == 'MacBook Test'
            assert info['base_path'] == '/hosts/mac'
            assert info['busy_count'] == 0
            assert info['attention_count'] == 0
            assert info['waiting_count'] == 0
        mobile = urllib.request.Request(
            url + '/hosts/mac/__mobile/v1/projects',
            headers={'Host': 'splash.junzerg.cn', 'Authorization': f'Bearer {token}'},
        )
        with urllib.request.urlopen(mobile, timeout=5) as resp:
            projects = json.load(resp)
            assert projects['host'] == 'MacBook Test' and projects['projects'] == []
            assert 'search' in projects['features']

        # 5 failed logins -> 429 on 6th
        for _ in range(5):
            bad_login = urllib.request.Request(
                url + '/hosts/mac/login',
                b'wrong-token',
                {'Host': 'splash.junzerg.cn', 'Origin': 'https://splash.junzerg.cn', 'Content-Type': 'text/plain'},
            )
            try:
                urllib.request.urlopen(bad_login, timeout=5)
                raise AssertionError('Expected 401')
            except urllib.error.HTTPError as err:
                assert err.code == 401
        throttled = urllib.request.Request(
            url + '/hosts/mac/login',
            token.encode(),
            {'Host': 'splash.junzerg.cn', 'Origin': 'https://splash.junzerg.cn', 'Content-Type': 'text/plain'},
        )
        try:
            urllib.request.urlopen(throttled, timeout=5)
            raise AssertionError('Expected 429')
        except urllib.error.HTTPError as err:
            assert err.code == 429
        print('HTTP server: public-origin, subpath, Bearer auth and rate limiting passed')
    finally:
        process.terminate()
        process.wait(timeout=10)
