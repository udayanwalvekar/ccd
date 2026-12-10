"""Tests for ccd's add-ons: `ccd <word>` running a ccd-<word> program on the PATH, and a login helper
("token_helper" in the settings) keeping the added accounts' tokens instead of the Keychain. The add-ons and the
helper here are real programs in a throwaway folder; never a real token, never the real settings or Keychain.
Run: python3 -I tests/test_addons.py"""
import io, json, os, stat, subprocess, sys, tempfile, unittest
from contextlib import redirect_stderr
from importlib.machinery import SourceFileLoader
from importlib.util import module_from_spec, spec_from_loader
from unittest import mock

os.environ['CCD_HOME'] = tempfile.mkdtemp(prefix='ccd-addons-test-')  # never the real settings or Keychain
os.environ['CCD_TOKEN_STORE'] = 'file'
os.environ['CCD_SELF_UPDATE'] = '0'
PROGRAM = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'ccd')
_loader = SourceFileLoader('ccd', PROGRAM)
ccd = module_from_spec(spec_from_loader('ccd', _loader))
_loader.exec_module(ccd)
ccd.CLAUDE = os.path.join(os.environ['CCD_HOME'], 'no-such-claude')

TOK_A = 'sk-ant-oat01-' + 'a' * 40
TOK_B = 'sk-ant-oat01-' + 'b' * 40
TOK_LOCAL = 'sk-ant-oat01-' + 'l' * 40

ADDON = """#!/bin/sh
printf '%s\\n' "$@" > "$OUT/args"
env > "$OUT/env"
exit 7
"""

# A login helper like the ones git and Docker use: get/store/erase <key>, the token on stdin/stdout. Every call is
# logged (its words, whether a chat's token reached it) so the tests can see what ccd handed it.
HELPER = """#!/usr/bin/env python3
import json, os, sys
store, log = os.environ['FAKE_STORE'], os.environ['FAKE_LOG']
verb, key = sys.argv[1], sys.argv[2]
with open(log, 'a') as f:
    f.write(json.dumps({'words': sys.argv[1:], 'chat_token': 'CLAUDE_CODE_OAUTH_TOKEN' in os.environ,
                        'ccd_home': os.environ.get('CCD_HOME'), 'ccd_version': os.environ.get('CCD_VERSION')}) + '\\n')
if os.environ.get('FAKE_FAIL'):
    print('sign in to the server again', file=sys.stderr)
    sys.exit(2)
if os.environ.get('FAKE_GARBAGE'):
    print('not a token')
    sys.exit(0)
d = json.load(open(store)) if os.path.exists(store) else {}
if verb == 'get':
    if key in d:
        print(d[key])
        sys.exit(0)
    sys.exit(1)
if verb == 'store':
    d[key] = sys.stdin.read().strip()
if verb == 'erase':
    d.pop(key, None)
json.dump(d, open(store, 'w'))
"""


def read(path):
    with open(path) as f:
        return f.read()


def program(folder, name, text):
    path = os.path.join(folder, name)
    with open(path, 'w') as f:
        f.write(text)
    os.chmod(path, os.stat(path).st_mode | stat.S_IXUSR)
    return path


class AddonCommands(unittest.TestCase):
    def setUp(self):
        self.bin = tempfile.mkdtemp(prefix='ccd-addons-bin-')
        self.out = tempfile.mkdtemp(prefix='ccd-addons-out-')
        # Fails closed: a home with no claude in it and a dry run, so a ccd that didn't run the add-on can never start
        # a real chat or read the real Keychain login.
        self.env = dict(os.environ, PATH=self.bin + os.pathsep + '/usr/bin:/bin', OUT=self.out,
                        CLAUDE_CODE_OAUTH_TOKEN=TOK_A, HOME=tempfile.mkdtemp(prefix='ccd-addons-home-'), CCD_DRY_RUN='1')

    def run_ccd(self, *words):
        return subprocess.run([sys.executable, '-I', PROGRAM] + list(words), env=self.env, capture_output=True,
                              text=True, timeout=30, stdin=subprocess.DEVNULL)

    def test_a_word_runs_its_add_on_with_the_words_after_it(self):
        program(self.bin, 'ccd-hello', ADDON)
        r = self.run_ccd('hello', 'a b', 'c')
        self.assertEqual(r.returncode, 7)  # the add-on's exit code is ccd's
        self.assertEqual(read(os.path.join(self.out, 'args')).splitlines(), ['a b', 'c'])
        env = dict(l.split('=', 1) for l in read(os.path.join(self.out, 'env')).splitlines() if '=' in l)
        self.assertEqual(env['CCD_HOME'], os.environ['CCD_HOME'])
        self.assertEqual(env['CCD_VERSION'], ccd.VERSION)
        self.assertNotIn('CLAUDE_CODE_OAUTH_TOKEN', env)  # a chat's token never reaches an add-on

    def test_ccds_own_commands_win(self):
        program(self.bin, 'ccd-version', ADDON)
        r = self.run_ccd('version')
        self.assertEqual(r.returncode, 0)
        self.assertIn(ccd.VERSION, r.stdout + r.stderr)
        self.assertFalse(os.path.exists(os.path.join(self.out, 'args')))

    def test_only_a_plain_lowercase_word_names_an_add_on(self):
        for name in ('ccd-Upper', 'ccd-200', 'ccd-token-x', 'ccd-hello'):  # (Mac folders ignore case: no ccd-Hello)
            program(self.bin, name, ADDON)
        with mock.patch.dict(os.environ, {'PATH': self.bin}):
            self.assertIsNone(ccd.addon('Upper'))
            self.assertIsNone(ccd.addon('200'))
            self.assertIsNone(ccd.addon('-p'))
            self.assertIsNone(ccd.addon('fix the bug'))
            self.assertIsNone(ccd.addon('token-x'))  # login helpers are not commands
            self.assertIsNone(ccd.addon('add'))
            self.assertIsNone(ccd.addon('nothing-installed'))  # no program = a chat start, as before
            self.assertEqual(ccd.addon('hello'), os.path.join(self.bin, 'ccd-hello'))
            self.assertEqual(ccd.addons(), ['hello'])

    def test_help_lists_the_add_ons_on_this_mac(self):
        program(self.bin, 'ccd-hello', ADDON)
        program(self.bin, 'ccd-nitro', ADDON)
        r = self.run_ccd('help')
        self.assertIn('Add-ons on this Mac: ccd hello, ccd nitro', r.stdout)
        self.assertIn('ccd <word>', r.stdout)

    def test_ccdm_and_ccdr_never_run_add_ons(self):
        program(self.bin, 'ccd-hello', ADDON)
        link = os.path.join(self.bin, 'ccdr')
        os.symlink(os.path.abspath(PROGRAM), link)
        with mock.patch.object(ccd.sys, 'argv', [link, 'hello']), mock.patch.object(ccd.os, 'execve') as ex, \
                mock.patch.object(ccd, 'self_update', side_effect=SystemExit(0)), \
                mock.patch.dict(os.environ, {'PATH': self.bin}):
            with self.assertRaises(SystemExit):
                ccd.main()
        ex.assert_not_called()


class LoginHelper(unittest.TestCase):
    def setUp(self):
        self.bin = tempfile.mkdtemp(prefix='ccd-helper-bin-')
        self.work = tempfile.mkdtemp(prefix='ccd-helper-work-')
        self.store, self.log = os.path.join(self.work, 'store.json'), os.path.join(self.work, 'log')
        self.helper = program(self.bin, 'ccd-token-test', HELPER)
        self.env = mock.patch.dict(os.environ, {'FAKE_STORE': self.store, 'FAKE_LOG': self.log,
                                                'PATH': self.bin + os.pathsep + os.environ.get('PATH', '')})
        self.env.start()
        for p in (ccd.CONFIG, ccd.TOKENS):
            if os.path.exists(p):
                os.remove(p)
        ccd.SAID.clear()

    def tearDown(self):
        self.env.stop()

    def use(self, name, accounts=()):
        ccd.save_settings({'token_helper': name, 'accounts': [{'key': k, 'label': k.title(), 'plan': 200}
                                                              for k in accounts]})

    def held(self):
        return json.loads(read(self.store)) if os.path.exists(self.store) else {}

    def calls(self):
        return [json.loads(l) for l in read(self.log).splitlines()] if os.path.exists(self.log) else []

    def test_a_word_names_the_ccd_token_program_and_a_full_path_is_used_as_it_is(self):
        self.use('test')
        self.assertEqual(ccd.helper(), self.helper)
        self.use(self.helper)
        self.assertEqual(ccd.helper(), self.helper)
        self.use('missing')
        self.assertEqual(ccd.helper(), '')
        ccd.save_settings({})
        self.assertIsNone(ccd.helper())

    def test_a_new_token_goes_to_the_helper_and_nowhere_else(self):
        self.use('test')
        ccd.token_put('work', TOK_A)
        self.assertEqual(self.held(), {'work': TOK_A})
        self.assertEqual(ccd.read_tokens(), {})  # not in ccd's own store
        for c in self.calls():
            self.assertNotIn(TOK_A, ' '.join(c['words']))  # never on a command line
            self.assertEqual(c['ccd_home'], ccd.HOME)
            self.assertEqual(c['ccd_version'], ccd.VERSION)

    def test_the_helper_is_asked_first_and_ccds_own_store_second(self):
        ccd.save_settings({})
        ccd.token_put('old', TOK_LOCAL)  # kept before any helper was set up
        self.use('test')
        ccd.token_put('work', TOK_A)
        err = io.StringIO()
        with redirect_stderr(err):
            self.assertEqual(ccd.token_get('work'), TOK_A)
            self.assertEqual(ccd.token_get('old'), TOK_LOCAL)  # the helper has none (exit 1): quietly the old store
            self.assertIsNone(ccd.token_get('nobody'))
        self.assertEqual(err.getvalue(), '')

    def test_a_helper_that_fails_says_why_once(self):
        self.use('test')
        err = io.StringIO()
        with redirect_stderr(err), mock.patch.dict(os.environ, {'FAKE_FAIL': '1'}):
            self.assertIsNone(ccd.token_get('work'))
            self.assertIsNone(ccd.token_get('home'))
        self.assertEqual(err.getvalue(), 'ccd: the login helper gave no token: sign in to the server again\n')

    def test_a_helper_answer_that_is_not_a_token_is_ignored(self):
        self.use('test')
        with mock.patch.dict(os.environ, {'FAKE_GARBAGE': '1'}), redirect_stderr(io.StringIO()):
            self.assertIsNone(ccd.token_get('work'))

    def test_a_named_helper_that_is_missing_stops_an_add_rather_than_using_the_keychain(self):
        self.use('missing')
        with self.assertRaises(OSError):
            ccd.token_put('work', TOK_A)
        self.assertEqual(ccd.read_tokens(), {})

    def test_remove_erases_in_the_helper_and_uninstall_does_not(self):
        self.use('test')
        ccd.token_put('work', TOK_A)
        ccd.token_put('home', TOK_B)
        ccd.token_del('work', helper_too=False)  # what ccd uninstall does: the helper may serve other Macs
        self.assertEqual(set(self.held()), {'work', 'home'})
        ccd.token_del('work')  # what ccd remove does
        self.assertEqual(set(self.held()), {'home'})

    def test_accounts_come_from_the_helper_in_the_settings_order_and_no_chat_token_reaches_it(self):
        self.use('test', accounts=('work', 'home', 'gone'))
        ccd.token_put('work', TOK_A)
        ccd.token_put('home', TOK_B)
        with mock.patch.object(ccd, 'login', return_value=None), \
                mock.patch.dict(os.environ, {'CLAUDE_CODE_OAUTH_TOKEN': TOK_LOCAL}):
            got = ccd.accounts()
        self.assertEqual([(a['key'], a['token']) for a in got], [('work', TOK_A), ('home', TOK_B)])
        self.assertFalse(any(c['chat_token'] for c in self.calls()))

    def test_without_a_helper_nothing_changes(self):
        ccd.save_settings({'accounts': [{'key': 'work', 'label': 'Work', 'plan': 200}]})
        ccd.token_put('work', TOK_A)
        self.assertEqual(ccd.read_tokens(), {'work': TOK_A})
        with mock.patch.object(ccd, 'login', return_value=None):
            self.assertEqual([a['token'] for a in ccd.accounts()], [TOK_A])
        self.assertEqual(self.calls(), [])  # the helper on the PATH is never run unless the settings name it


if __name__ == '__main__':
    unittest.main()
