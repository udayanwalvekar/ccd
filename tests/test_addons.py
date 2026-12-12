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
ccd.FRESH = 0  # every start checks, as before 1.11.0 (the usage cache has its own tests: test_ccd UsageCache)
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
if verb == 'get-many':
    if os.environ.get('FAKE_NO_MANY'):  # an older helper: quietly does nothing with a verb it doesn't know
        sys.exit(0)
    if os.environ.get('FAKE_MANY_FAIL'):
        print('the server did not answer', file=sys.stderr)
        sys.exit(2)
    if os.environ.get('FAKE_MANY_GARBAGE'):
        print('work')
        sys.exit(0)
    for k in sys.argv[2:]:
        if k in d:
            print(k, d[k])
    sys.exit(0)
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
        for name in ('ccdm', 'ccdr', 'ccd'):
            link = os.path.join(self.bin, name)
            os.symlink(os.path.abspath(PROGRAM), link)
            with mock.patch.object(ccd.sys, 'argv', [link, 'hello']), \
                    mock.patch.object(ccd.os, 'execve', side_effect=SystemExit(7)) as ex, \
                    mock.patch.object(ccd, 'self_update', side_effect=SystemExit(0)), \
                    mock.patch.dict(os.environ, {'PATH': self.bin}):
                with self.assertRaises(SystemExit):
                    ccd.main()
            if name == 'ccd':  # the control: the same words under the name ccd do run it
                ex.assert_called_once()
            else:
                ex.assert_not_called()

    def test_an_add_on_is_never_taken_from_the_folder_you_are_in(self):
        program(self.bin, 'ccd-hello', ADDON)
        here = os.getcwd()
        os.chdir(self.bin)  # reachable only through an empty PATH entry (= this folder)
        try:
            with mock.patch.dict(os.environ, {'PATH': '/no-such-folder:'}):
                self.assertIsNone(ccd.addon('hello'))
                self.assertEqual(ccd.addons(), [])
        finally:
            os.chdir(here)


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

    def test_a_helper_name_can_be_any_plain_name_and_a_bad_one_is_explained(self):
        program(self.bin, 'ccd-token-1password', HELPER)
        program(self.bin, 'ccd-token-My_Vault.2', HELPER)
        self.use('1password')
        self.assertTrue(ccd.helper().endswith('ccd-token-1password'))
        self.use('My_Vault.2')
        self.assertTrue(ccd.helper().endswith('ccd-token-My_Vault.2'))
        self.use('../evil')
        self.assertEqual(ccd.helper(), '')
        self.assertIn('is not one ccd can use', ccd.helper_missing())
        self.use('missing')
        self.assertIn('no ccd-token-missing on your PATH', ccd.helper_missing())

    def test_a_helper_is_never_taken_from_the_folder_you_are_in(self):
        self.use('test')
        here = os.getcwd()
        os.chdir(self.bin)
        try:
            with mock.patch.dict(os.environ, {'PATH': '/no-such-folder:'}):
                self.assertEqual(ccd.helper(), '')
        finally:
            os.chdir(here)

    def test_a_missing_helper_is_said_once_and_the_old_store_is_used(self):
        ccd.save_settings({})
        ccd.token_put('old', TOK_LOCAL)
        self.use('missing')
        err = io.StringIO()
        with redirect_stderr(err):
            self.assertEqual(ccd.token_get('old'), TOK_LOCAL)
            self.assertEqual(ccd.token_get('old'), TOK_LOCAL)
        self.assertEqual(err.getvalue().count('no ccd-token-missing on your PATH'), 1)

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

    def test_ccd_remove_erases_the_token_in_the_helper(self):
        self.use('test', accounts=('work', 'home'))
        ccd.token_put('work', TOK_A)
        ccd.token_put('home', TOK_B)
        with redirect_stderr(io.StringIO()) as err, mock.patch('sys.stdout', io.StringIO()):
            self.assertEqual(ccd.cmd_remove(['Work']), 0)
        self.assertEqual(set(self.held()), {'home'})
        self.assertEqual(err.getvalue(), '')

    def test_ccd_remove_says_when_the_helper_may_still_hold_the_token(self):
        self.use('test', accounts=('work',))
        ccd.token_put('work', TOK_A)
        self.use('missing', accounts=('work',))
        with redirect_stderr(io.StringIO()) as err, mock.patch('sys.stdout', io.StringIO()) as out:
            ccd.cmd_remove(['Work'])
        self.assertIn('removed Work', out.getvalue())
        self.assertIn('may still be with the login helper', err.getvalue())

    def test_ccd_uninstall_leaves_the_helpers_tokens(self):
        self.use('test', accounts=('work', 'home'))
        ccd.token_put('work', TOK_A)
        ccd.token_put('home', TOK_B)
        path = self.bin + os.pathsep + '/usr/bin:/bin'  # (the stand-in helper runs on /usr/bin's python3)
        # Fails closed: the program it would remove is a name that doesn't exist, /usage's switch-off is a stand-in,
        # and the settings are the throwaway ones, so nothing outside the throwaway folders can be touched.
        with mock.patch.object(ccd, 'usage_screen_off'), \
                mock.patch.object(ccd.sys, 'argv', [os.path.join(self.bin, 'no-such-ccd')]), \
                mock.patch.dict(os.environ, {'PATH': path}), mock.patch('sys.stdout', io.StringIO()):
            self.assertEqual(ccd.cmd_uninstall(['--yes']), 0)
        self.assertEqual(self.held(), {'work': TOK_A, 'home': TOK_B})  # the helper may serve other Macs
        self.assertFalse(os.path.exists(ccd.CONFIG))  # ccd's own settings did go
        self.use('test')  # the control: with the same PATH, the helper does run and erase
        with mock.patch.dict(os.environ, {'PATH': path}):
            self.assertIsNone(ccd.token_del('home'))
        self.assertEqual(self.held(), {'work': TOK_A})

    def test_accounts_come_from_the_helper_in_the_settings_order_and_no_chat_token_reaches_it(self):
        self.use('test', accounts=('work', 'home', 'gone'))
        ccd.token_put('work', TOK_A)
        ccd.token_put('home', TOK_B)
        with mock.patch.object(ccd, 'login', return_value=None), \
                mock.patch.dict(os.environ, {'CLAUDE_CODE_OAUTH_TOKEN': TOK_LOCAL}):
            got = ccd.accounts()
        self.assertEqual([(a['key'], a['token']) for a in got], [('work', TOK_A), ('home', TOK_B)])
        self.assertFalse(any(c['chat_token'] for c in self.calls()))

    def accounts(self, **fake):
        with mock.patch.object(ccd, 'login', return_value=None), mock.patch.dict(os.environ, fake):
            return [(a['key'], a['token']) for a in ccd.accounts()]

    def test_every_account_comes_in_one_ask_when_the_helper_can(self):
        self.use('test', accounts=('work', 'home', 'gone'))
        ccd.token_put('work', TOK_A)
        ccd.token_put('home', TOK_B)
        open(self.log, 'w').close()
        self.assertEqual(self.accounts(), [('work', TOK_A), ('home', TOK_B)])
        self.assertEqual([c['words'] for c in self.calls()], [['get-many', 'work', 'home', 'gone']])

    def test_a_helper_without_get_many_is_asked_one_account_at_a_time(self):
        self.use('test', accounts=('work', 'home'))
        ccd.token_put('work', TOK_A)
        ccd.token_put('home', TOK_B)
        for fake in ({'FAKE_NO_MANY': '1'}, {'FAKE_MANY_FAIL': '1'}, {'FAKE_MANY_GARBAGE': '1'}):
            open(self.log, 'w').close()
            ccd.SAID.clear()
            err = io.StringIO()
            with redirect_stderr(err):
                self.assertEqual(self.accounts(**fake), [('work', TOK_A), ('home', TOK_B)], fake)
            self.assertEqual(sorted(c['words'][0] for c in self.calls()), ['get', 'get', 'get-many'], fake)
            self.assertEqual(err.getvalue(), '', fake)  # nothing to say: the one-at-a-time asks worked

    def test_an_account_the_one_ask_left_out_comes_from_ccds_own_store(self):
        ccd.save_settings({})
        ccd.token_put('old', TOK_LOCAL)  # kept before any helper was set up
        self.use('test', accounts=('work', 'old'))
        ccd.token_put('work', TOK_A)
        open(self.log, 'w').close()
        self.assertEqual(self.accounts(), [('work', TOK_A), ('old', TOK_LOCAL)])
        self.assertEqual([c['words'] for c in self.calls()], [['get-many', 'work', 'old']])

    def test_without_a_helper_nothing_changes(self):
        ccd.save_settings({'accounts': [{'key': 'work', 'label': 'Work', 'plan': 200}]})
        ccd.token_put('work', TOK_A)
        self.assertEqual(ccd.read_tokens(), {'work': TOK_A})
        with mock.patch.object(ccd, 'login', return_value=None):
            self.assertEqual([a['token'] for a in ccd.accounts()], [TOK_A])
        self.assertEqual(self.calls(), [])  # the helper on the PATH is never run unless the settings name it


class LoginAsName(unittest.TestCase):
    """11 Dec 2026: an account named with its own login went out as its name in Claude Code's report, onto the CCD
    usage page. Such a name is refused, renamed if already kept, and never sent."""

    def setUp(self):
        for p in (ccd.CONFIG, ccd.TOKENS):
            if os.path.exists(p):
                os.remove(p)
        ccd.SAID.clear()

    def test_ccd_add_refuses_a_login_as_the_name(self):
        for words in ([TOK_A], ['200', TOK_A], ['My', TOK_A.upper()]):
            with mock.patch.object(sys, 'stdin', io.StringIO(TOK_B)), self.assertRaises(SystemExit) as stop:
                ccd.cmd_add(words)
            self.assertIn('that is a Claude login, not a name', str(stop.exception))
            self.assertNotIn(TOK_A, str(stop.exception))
        self.assertEqual(ccd.added(), [])
        self.assertEqual(ccd.read_tokens(), {})

    def test_an_account_already_named_with_a_login_is_renamed_once_and_said(self):
        ccd.save_settings({'accounts': [{'key': 'work', 'label': 'Work', 'plan': 200},
                                        {'key': 'sk-ant-oat01-abcdefghij', 'label': TOK_A, 'plan': 100},
                                        {'key': 'account-3', 'label': 'Account 3', 'plan': 100}]})
        err = io.StringIO()
        with redirect_stderr(err):
            got = ccd.added()
            again = ccd.added()
        self.assertEqual(got, [('work', 'Work', 200), ('sk-ant-oat01-abcdefghij', 'Account 4', 100),
                               ('account-3', 'Account 3', 100)])
        self.assertEqual(again, got)
        self.assertNotIn(TOK_A, read(ccd.CONFIG))
        self.assertEqual(err.getvalue().count('renamed it Account 4'), 1)
        self.assertNotIn(TOK_A, err.getvalue())

    def test_a_login_never_goes_out_as_the_account_name(self):
        env = {}
        with mock.patch.object(ccd, 'usage_on', return_value=True):
            ccd.name_account(env, {'key': 'x', 'label': TOK_A, 'org': 'org-1'})
        self.assertNotIn('sk-ant', env['OTEL_RESOURCE_ATTRIBUTES'])
        self.assertIn('ccd.account=name%20hidden', env['OTEL_RESOURCE_ATTRIBUTES'])
        env = {}
        with mock.patch.object(ccd, 'usage_on', return_value=True):
            ccd.name_account(env, {'key': 'x', 'label': 'Work', 'org': 'org-1'})
        self.assertIn('ccd.account=Work', env['OTEL_RESOURCE_ATTRIBUTES'])


if __name__ == '__main__':
    unittest.main()
