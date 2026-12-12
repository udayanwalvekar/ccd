"""Tests for the account check inside the /usage plugin (usage/hooks/register.tsx runs it as Python): which accounts
it shows, which one is in use, when the Claude Code login is one of the added accounts, and that the checks run at
once. Keychain and network are stand-ins: never a real token, never the real home folder.
Run: python3 -I tests/test_usage.py"""
import io, json, os, re, subprocess, sys, tempfile, threading, time, unittest, urllib.request
from contextlib import redirect_stdout
from unittest import mock

HERE = os.path.dirname(os.path.abspath(__file__))
SOURCE = open(os.path.join(HERE, '..', 'usage', 'hooks', 'register.tsx')).read()
API = 'https://api.anthropic.com/v1/messages'
RAW = re.search(r"const ACCOUNTS = String\.raw`\n(.*?)\n`\n", SOURCE, re.S).group(1)
SCRIPT = RAW.replace('${API}', API)
PYTHON = re.search(r"^const PYTHON = '(.*)'$", SOURCE, re.M).group(1).replace('\\\\', '\\')
LATER = int(time.time()) + 3600


class Headers(dict):
    pass


class Answer:
    def __init__(self, headers=None, body=b''):
        self.headers, self.body = Headers(headers or {}), body

    def read(self, *_):
        return self.body


def limits(org, five, week):
    return {'anthropic-ratelimit-unified-status': 'allowed', 'anthropic-organization-id': org,
            'anthropic-ratelimit-unified-5h-utilization': str(five), 'anthropic-ratelimit-unified-5h-reset': str(LATER),
            'anthropic-ratelimit-unified-7d-utilization': str(week), 'anthropic-ratelimit-unified-7d-reset': str(LATER)}


class AccountCheck(unittest.TestCase):
    def run_check(self, login=None, added=(), answers=None, env=None, claude_json=None, delay=0.0, helper=None,
                  helper_name=None, helper_many=False, helper_refuses=False):
        """login: the Claude Code login's token (None = none in the Keychain; 'expired:<tok>' = past its expiry).
        added: [(key, label, plan, token)]. answers: token -> headers. helper: key -> token held by a login helper
        (the settings then name one). Returns the JSON the drawing gets."""
        home = tempfile.mkdtemp(prefix='ccd-usage-test-')
        os.makedirs(os.path.join(home, '.config', 'ccd'))
        conf = {'accounts': [{'key': k, 'label': l, 'plan': p} for k, l, p, _ in added]}
        if helper is not None:
            conf['token_helper'] = helper_name or '/stand-in/ccd-token-test'
        with open(os.path.join(home, '.config', 'ccd', 'config.json'), 'w') as f:
            json.dump(conf, f)
        self.helper_calls = []
        if claude_json is not None:
            with open(os.path.join(home, '.claude.json'), 'w') as f:
                json.dump(claude_json, f)
        keychain = {('ccd', k): t for k, _, _, t in added}
        if login:
            expired = login.startswith('expired:')
            keychain[('Claude Code-credentials', None)] = json.dumps({'claudeAiOauth': {
                'accessToken': login.split(':')[-1], 'rateLimitTier': 'default_claude_max_20x',
                'expiresAt': (time.time() + (-60 if expired else 3600)) * 1000}})
        answers = answers or {}

        def security(cmd, **kw):
            if os.path.basename(cmd[0]) == 'ccd-token-test':  # the login helper: `get <key>`, the token on stdout
                self.helper_calls.append((cmd[1:], kw.get('env')))
                if helper_refuses:  # its store refuses this Mac (its link was ended): exit 77
                    return subprocess.CompletedProcess(cmd, 77, '', 'ccd-token-test: refused this Mac\n')
                if cmd[1] == 'get-many':  # `get-many <key> ...`: "<key> <token>" lines; an older helper refuses it
                    if not helper_many:
                        return subprocess.CompletedProcess(cmd, 2, '', 'usage: get|store|erase <key>\n')
                    return subprocess.CompletedProcess(cmd, 0, ''.join('%s %s\n' % (k, (helper or {})[k])
                                                                       for k in cmd[2:] if k in (helper or {})), '')
                value = (helper or {}).get(cmd[2])
                return subprocess.CompletedProcess(cmd, 0 if value else 1, (value or '') + '\n', '')
            service = cmd[cmd.index('-s') + 1]
            account = cmd[cmd.index('-a') + 1] if service == 'ccd' else None
            value = keychain.get((service, account))
            return subprocess.CompletedProcess(cmd, 0 if value else 44, value or '', '')

        def urlopen(req, timeout=None):
            time.sleep(delay)
            token = req.headers.get('Authorization', '').split(' ')[-1]
            if req.full_url.endswith('/profile'):
                return Answer(body=json.dumps({'account': {'email': 'someone@example.com'}}).encode())
            return Answer(answers[token])
        out = io.StringIO()
        environ = {'HOME': home, 'PING': '{}'}
        environ.update(env or {})
        with mock.patch.dict(os.environ, environ, clear=False), redirect_stdout(out), \
                mock.patch('subprocess.run', security), mock.patch('urllib.request.urlopen', urlopen):
            for name in ('CCD_ACCOUNT', 'CLAUDE_CODE_OAUTH_TOKEN', 'CCD_HOME', 'XDG_CONFIG_HOME'):
                if name not in environ:
                    os.environ.pop(name, None)
            exec(compile(SCRIPT, 'register.tsx:ACCOUNTS', 'exec'), {'__name__': 'accounts'})
        return json.loads(out.getvalue())

    def test_two_people_in_one_team_are_two_rows(self):
        """Same organisation, different figures: each person has their own limits, so neither is folded into the other."""
        got = self.run_check(login='seat-a', added=[('b', 'Colleague seat', 100, 'seat-b')],
                             answers={'seat-a': limits('team-org', 0.10, 0.10), 'seat-b': limits('team-org', 0.90, 0.90)},
                             env={'CCD_ACCOUNT': 'b'})
        self.assertEqual(got['main']['label'], 'Your Claude Code login ($200)')
        self.assertEqual([r['label'] for r in got['rows']], ['Colleague seat ($100)'])
        self.assertEqual(got['rows'][0]['five'], 0.90)
        self.assertEqual(got['active'], 'b')  # the chat runs on b: the login is not marked in use

    def test_the_login_that_is_an_added_account_shows_once_under_its_added_name(self):
        got = self.run_check(login='tok-w', added=[('w', 'Work', 200, 'tok-w2')],
                             answers={'tok-w': limits('org-w', 0.30, 0.50), 'tok-w2': limits('org-w', 0.305, 0.50)},
                             env={'CCD_ACCOUNT': 'w'})
        self.assertEqual(got['rows'], [])
        self.assertEqual(got['main']['label'], 'Work ($200)')
        self.assertEqual(got['main']['detail'], 'someone@example.com')
        self.assertIsNone(got['active'])  # the drawing then marks the login row, which is that account, in use
        self.assertNotIn('org', got['main'])

    def test_an_expired_login_is_hidden_when_its_organisation_is_an_added_account(self):
        got = self.run_check(login='expired:old', added=[('w', 'Work', None, 'tok-w')],
                             answers={'tok-w': limits('org-w', 0.2, 0.2)},
                             claude_json={'oauthAccount': {'organizationUuid': 'org-w'}})
        self.assertIsNone(got['main'])
        self.assertTrue(got['same'])
        self.assertEqual(got['active'], 'w')
        other = self.run_check(login='expired:old', added=[('w', 'Work', None, 'tok-w')],
                               answers={'tok-w': limits('org-w', 0.2, 0.2)},
                               claude_json={'oauthAccount': {'organizationUuid': 'org-else'}})
        self.assertIn('login expired', other['main']['error'])

    def test_in_use_follows_the_token_of_a_plain_claude_start(self):
        got = self.run_check(added=[('a', 'A', None, 'tok-a'), ('b', 'B', None, 'tok-b')],
                             answers={'tok-a': limits('o1', 0.1, 0.1), 'tok-b': limits('o2', 0.2, 0.2)},
                             env={'CLAUDE_CODE_OAUTH_TOKEN': 'tok-b'})
        self.assertIsNone(got['main'])
        self.assertEqual(got['active'], 'b')
        self.assertEqual([r['label'] for r in got['rows']], ['A', 'B'])

    def test_a_login_helper_is_asked_first_and_the_keychain_second(self):
        got = self.run_check(added=[('w', 'Work', 200, None), ('o', 'Old', 100, 'tok-o'), ('g', 'Gone', 100, None)],
                             helper={'w': 'sk-ant-oat01-' + 'w' * 30},
                             answers={'sk-ant-oat01-' + 'w' * 30: limits('org-w', 0.1, 0.2),
                                      'tok-o': limits('org-o', 0.3, 0.4)},
                             env={'CLAUDE_CODE_OAUTH_TOKEN': 'tok-chat'})
        self.assertEqual([r['label'] for r in got['rows']], ['Work ($200)', 'Old ($100)'])
        self.assertEqual(got['rows'][0]['five'], 0.1)
        # An older helper refuses the one ask for every account: then each account is asked on its own.
        self.assertEqual(sorted(c for c, _ in self.helper_calls),
                         [['get', 'g'], ['get', 'o'], ['get', 'w'], ['get-many', 'w', 'o', 'g']])
        for _, env in self.helper_calls:  # the helper is started with its own environment, without the chat's token
            self.assertIsNotNone(env)
            self.assertNotIn('CLAUDE_CODE_OAUTH_TOKEN', env)

    def test_a_helper_that_answers_for_every_account_at_once_is_asked_once(self):
        tok_w, tok_o = 'sk-ant-oat01-' + 'w' * 30, 'sk-ant-oat01-' + 'o' * 30
        got = self.run_check(added=[('w', 'Work', 200, None), ('o', 'Old', 100, 'tok-o'), ('g', 'Gone', 100, None)],
                             helper={'w': tok_w}, helper_many=True,
                             answers={tok_w: limits('org-w', 0.1, 0.2), 'tok-o': limits('org-o', 0.3, 0.4)})
        self.assertEqual([r['label'] for r in got['rows']], ['Work ($200)', 'Old ($100)'])  # Old: from the Keychain
        self.assertEqual([c for c, _ in self.helper_calls], [['get-many', 'w', 'o', 'g']])

    def test_a_helper_refusing_this_mac_means_no_keychain_copy_either(self):  # ccd 1.13.0
        got = self.run_check(added=[('w', 'Work', 200, 'tok-w'), ('o', 'Old', 100, 'tok-o')], helper={},
                             helper_refuses=True, answers={'tok-w': limits('org-w', 0.1, 0.2),
                                                           'tok-o': limits('org-o', 0.3, 0.4)})
        self.assertEqual(got['rows'], [])  # both are in the Keychain: not used
        self.assertEqual([c for c, _ in self.helper_calls], [['get-many', 'w', 'o']])

    def test_a_login_is_never_shown_as_an_account_name(self):
        tok = 'sk-ant-oat01-' + 'w' * 30
        got = self.run_check(added=[('w', tok, 200, tok)], answers={tok: limits('org-w', 0.1, 0.2)})
        self.assertEqual([r['label'] for r in got['rows']], ['name hidden (it looked like a login) ($200)'])
        self.assertNotIn(tok, json.dumps(got))

    def test_a_login_helper_named_by_a_word_is_found_on_the_path_only_in_a_full_folder(self):
        folder = tempfile.mkdtemp(prefix='ccd-usage-bin-')
        path = os.path.join(folder, 'ccd-token-test')
        with open(path, 'w') as f:
            f.write('#!/bin/sh\n')
        os.chmod(path, 0o755)
        tok = 'sk-ant-oat01-' + 'w' * 30
        got = self.run_check(added=[('w', 'Work', 200, None)], helper={'w': tok}, helper_name='test',
                             answers={tok: limits('org-w', 0.1, 0.2)}, env={'PATH': folder})
        self.assertEqual([r['label'] for r in got['rows']], ['Work ($200)'])
        self.assertEqual([c for c, _ in self.helper_calls], [['get-many', 'w'], ['get', 'w']])
        here = os.getcwd()
        os.chdir(folder)  # the same program reached only through an empty PATH entry (this folder): never used
        try:
            got = self.run_check(added=[('w', 'Work', 200, None)], helper={'w': tok}, helper_name='test',
                                 answers={tok: limits('org-w', 0.1, 0.2)}, env={'PATH': '/no-such-folder:'})
        finally:
            os.chdir(here)
        self.assertEqual(got['rows'], [])
        self.assertEqual(self.helper_calls, [])

    def test_the_script_is_one_template(self):
        """Claude Code reads the script as a String.raw template: a backquote inside it would end it early, and ${...}
        would be filled in. Only ${API} may be there."""
        self.assertNotIn('`', RAW)
        self.assertEqual(set(re.findall(r'\$\{[^}]*\}', RAW)), {'${API}'})

    def test_the_accounts_are_checked_at_once(self):
        added = [('k%d' % i, 'K%d' % i, None, 'tok-%d' % i) for i in range(5)]
        started = time.time()
        got = self.run_check(login='tok-main', added=added, delay=0.4,
                             answers=dict({'tok-main': limits('om', 0, 0)}, **{'tok-%d' % i: limits('o%d' % i, 0, 0) for i in range(5)}))
        self.assertEqual(len(got['rows']), 5)
        self.assertLess(time.time() - started, 1.5)  # 7 calls of 0.4 s one after another would take 2.8 s

    def test_the_python_line_uses_the_python_ccd_runs_on(self):
        home = tempfile.mkdtemp(prefix='ccd-usage-test-')
        os.makedirs(os.path.join(home, '.local', 'share', 'ccd'))
        with open(os.path.join(home, '.local', 'share', 'ccd', 'ccd'), 'w') as f:
            f.write('#!%s -I\nprint(1)\n' % sys.executable)
        r = subprocess.run(['/bin/sh', '-c', PYTHON, 'sh', 'import sys; print(sys.executable, sys.flags.isolated)'],
                           env={'HOME': home, 'PATH': '/usr/bin:/bin'}, capture_output=True, text=True)
        self.assertEqual(r.stdout.split(), [sys.executable, '1'])


if __name__ == '__main__':
    unittest.main(verbosity=2)
