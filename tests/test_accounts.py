"""Tests for what ccd needs to work on anyone's Mac: accounts added with `ccd add` (kept in the Keychain or a 0600
file), `ccd remove`, `ccd accounts`, the first-run screen without a terminal, reading the token off the sign-in
screen, and the ccdm / ccdr names. No network, no real tokens, never touches the real Keychain or starts claude.
Run: python3 -I tests/test_accounts.py"""
import io, json, os, stat, sys, tempfile, time, unittest
from contextlib import redirect_stderr, redirect_stdout
from importlib.machinery import SourceFileLoader
from importlib.util import module_from_spec, spec_from_loader
from unittest import mock

SANDBOX = tempfile.mkdtemp(prefix='ccd-test-')
os.environ['CCD_HOME'] = os.path.join(SANDBOX, 'config')  # before loading: where settings and tokens go
os.environ['CCD_TOKEN_STORE'] = 'file'
os.environ['CCD_SELF_UPDATE'] = '0'  # never a real background update from a test; the SelfUpdate tests switch it on
ccd_path = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'ccd')
_loader = SourceFileLoader('ccd_accounts', ccd_path)
ccd = module_from_spec(spec_from_loader('ccd_accounts', _loader))
_loader.exec_module(ccd)
ccd.FRESH = 0  # every start checks, as before 1.11.0 (the usage cache has its own tests: test_ccd UsageCache)
ccd.CLAUDE = os.path.join(SANDBOX, 'no-such-claude')  # a test that slips through to starting claude fails, never runs it

TOKEN = 'sk-ant-oat01-' + 'Ab3_-' * 20
OTHER = 'sk-ant-oat01-' + 'Zz9-_' * 20


def answering(five=0.1, week=0.2, org='org-a', by_token=None):
    """A stand-in for ping: every token answers with these figures (or per token, from by_token)."""
    def ping(a):
        f = (by_token or {}).get(a['token'], (five, week, org))
        if f is None:
            a['error'] = 'the token was revoked or has run out'
            return a
        a.update(five=f[0], week=f[1], org=f[2], blocked=False, five_reset=0, week_reset=0)
        return a
    return ping


class Clean(unittest.TestCase):
    def setUp(self):
        import shutil
        shutil.rmtree(ccd.HOME, ignore_errors=True)
        self.stdin = mock.patch.object(sys, 'stdin', io.StringIO(''))
        self.stdin.start()
        self.addCleanup(self.stdin.stop)

    def add(self, token, *words, ping=None):
        out, err = io.StringIO(), io.StringIO()
        sys.stdin = io.StringIO(token)
        with mock.patch.object(ccd, 'ping', side_effect=ping or answering()), redirect_stdout(out), redirect_stderr(err):
            try:
                code = ccd.cmd_add(list(words))
            except SystemExit as e:
                code = e.code
        return code, out.getvalue() + err.getvalue() + (code if isinstance(code, str) else '')


class TokenStore(Clean):
    def test_a_token_is_kept_read_back_and_forgotten(self):
        ccd.token_put('work', TOKEN)
        self.assertEqual(ccd.token_get('work'), TOKEN)
        self.assertEqual(stat.S_IMODE(os.stat(ccd.TOKENS).st_mode), 0o600)  # nobody else on the Mac can read it
        ccd.token_del('work')
        self.assertIsNone(ccd.token_get('work'))

    def test_a_key_may_have_an_underscore_but_nothing_that_breaks_the_keychain_line(self):
        ccd.token_put('personal_200', TOKEN)  # keys carried over from an older setup look like this
        self.assertEqual(ccd.token_get('personal_200'), TOKEN)
        for bad in ('a b', 'a"b', 'A', 'a;b', ''):
            with self.assertRaises(ValueError):
                ccd.token_put(bad, TOKEN)

    def test_only_a_real_looking_token_is_kept(self):
        for bad in ('hello', 'sk-ant-api03-' + 'a' * 40, TOKEN + ' rm -rf', TOKEN + '"'):
            with self.assertRaises(ValueError):
                ccd.token_put('work', bad)

    def test_the_keychain_gets_the_token_on_stdin_never_on_a_command_line(self):
        calls = []

        def run(argv, **kw):
            calls.append((argv, kw.get('input')))
            return mock.Mock(returncode=0, stdout=TOKEN + '\n')
        with mock.patch.object(ccd, 'file_store', return_value=False), mock.patch.object(ccd.subprocess, 'run', run):
            ccd.token_put('work', TOKEN)
        for argv, _ in calls:
            self.assertFalse(any(TOKEN in w for w in argv), argv)  # `ps` shows every command line to everyone
        self.assertIn(TOKEN, calls[0][1])
        self.assertEqual(calls[0][0], [ccd.SECURITY, '-i'])

    def test_a_keychain_that_did_not_keep_it_is_an_error(self):
        with mock.patch.object(ccd, 'file_store', return_value=False), \
             mock.patch.object(ccd.subprocess, 'run', return_value=mock.Mock(returncode=44, stdout='')):
            with self.assertRaises(OSError):
                ccd.token_put('work', TOKEN)


class Settings(Clean):
    def write(self, d):
        os.makedirs(ccd.HOME, exist_ok=True)
        with open(ccd.CONFIG, 'w') as f:
            f.write(d if isinstance(d, str) else json.dumps(d))

    def test_no_settings_means_no_added_accounts(self):
        self.assertEqual(ccd.added(), [])

    def test_a_broken_settings_file_is_not_a_crash(self):
        for junk in ('{', '[]', '"x"', json.dumps({'accounts': 'x'}), json.dumps({'accounts': [1, None, {'key': 5}]})):
            self.write(junk)
            self.assertEqual(ccd.added(), [], junk)

    def test_an_unknown_plan_counts_as_unknown(self):
        self.write({'accounts': [{'key': 'a', 'label': 'A', 'plan': 300}, {'key': 'b', 'label': 'B', 'plan': 200}]})
        self.assertEqual(ccd.added(), [('a', 'A', None), ('b', 'B', 200)])

    def test_accounts_are_the_login_plus_every_added_one_that_still_has_its_token(self):
        self.write({'accounts': [{'key': 'a', 'label': 'A', 'plan': 200}, {'key': 'gone', 'label': 'Gone'}]})
        ccd.token_put('a', TOKEN)
        with mock.patch.object(ccd, 'login', return_value=None):
            self.assertEqual([(a['key'], a['token']) for a in ccd.accounts()], [('a', TOKEN)])


class Add(Clean):
    def test_a_piped_token_is_tested_then_kept_and_never_printed(self):
        code, said = self.add(TOKEN, 'Work', '200')
        self.assertEqual(code, 0)
        self.assertEqual(ccd.added(), [('work', 'Work', 200)])
        self.assertEqual(ccd.token_get('work'), TOKEN)
        self.assertNotIn(TOKEN[13:], said)
        self.assertIn('added Work', said)

    def test_a_token_that_does_not_answer_is_not_kept(self):
        code, said = self.add(TOKEN, 'Work', ping=answering(by_token={TOKEN: None}))
        self.assertNotEqual(code, 0)
        self.assertEqual(ccd.added(), [])
        self.assertIn('revoked', said)

    def test_not_a_token_is_refused_before_anything_is_sent(self):
        ping = mock.Mock()
        code, said = self.add('my password', 'Work', ping=ping)
        self.assertNotEqual(code, 0)
        ping.assert_not_called()
        self.assertEqual(ccd.added(), [])

    def test_the_same_token_twice_is_refused(self):
        self.add(TOKEN, 'Work')
        code, said = self.add(TOKEN, 'Again')
        self.assertNotEqual(code, 0)
        self.assertIn('already added, as Work', said)
        self.assertEqual(len(ccd.added()), 1)

    def test_a_second_token_for_the_same_account_is_refused(self):
        self.add(TOKEN, 'Work')
        code, said = self.add(OTHER, 'Again')  # same organisation, same figures = same account
        self.assertNotEqual(code, 0)
        self.assertIn('same account as Work', said)

    def test_a_teammate_in_the_same_organisation_is_a_different_account(self):
        both = answering(by_token={TOKEN: (0.1, 0.2, 'org-a'), OTHER: (0.6, 0.5, 'org-a')})
        self.add(TOKEN, 'Work', ping=both)
        code, _ = self.add(OTHER, 'Second', ping=both)
        self.assertEqual(code, 0)
        self.assertEqual([l for _, l, _ in ccd.added()], ['Work', 'Second'])

    def test_two_accounts_with_one_name_get_told_apart(self):
        both = answering(by_token={TOKEN: (0.1, 0.2, 'org-a'), OTHER: (0.3, 0.2, 'org-b')})
        self.add(TOKEN, 'Work', ping=both)
        self.add(OTHER, 'work', ping=both)
        self.assertEqual(ccd.added(), [('work', 'Work', None), ('work-2', 'work 2', None)])

    def test_main_is_never_a_key(self):
        self.assertEqual(ccd.slug('Main', set()), 'account')
        self.assertEqual(ccd.slug('!!!', set()), 'account')
        self.assertEqual(ccd.slug('Work', {'work'}), 'work-2')


class Remove(Clean):
    def remove(self, *words):
        out, err = io.StringIO(), io.StringIO()
        with redirect_stdout(out), redirect_stderr(err):
            try:
                code = ccd.cmd_remove(list(words))
            except SystemExit as e:
                code = e.code
        return code, out.getvalue() + err.getvalue() + (code if isinstance(code, str) else '')

    def test_remove_forgets_the_account_and_its_token(self):
        self.add(TOKEN, 'Work')
        code, _ = self.remove('work')
        self.assertEqual(code, 0)
        self.assertEqual(ccd.added(), [])
        self.assertIsNone(ccd.token_get('work'))

    def test_a_name_that_matches_nobody_removes_nothing_and_lists_the_real_ones(self):
        self.add(TOKEN, 'Work')
        code, said = self.remove('wor')  # never a near match
        self.assertNotEqual(code, 0)
        self.assertIn('Yours: Work', said)
        self.assertEqual(len(ccd.added()), 1)

    def test_remove_takes_the_name_as_typed_or_as_listed_with_its_plan(self):
        self.add(TOKEN, 'Work', '200')
        code, said = self.remove('Work ($200)')
        self.assertEqual(code, 0)
        self.assertIn('removed Work ($200)', said)
        self.assertEqual(ccd.added(), [])

    def test_a_dollar_sign_that_is_not_a_price_still_gets_the_plan(self):
        self.assertEqual(ccd.named('$ave', 100), '$ave ($100)')
        self.assertEqual(ccd.named("Kumar's account ($200)", 200), "Kumar's account ($200)")
        self.assertEqual(ccd.named('Work', None), 'Work')

    def test_the_claude_code_login_is_not_ccds_to_remove(self):
        code, said = self.remove('main')
        self.assertIn('/logout', said)


class Primary(Clean):
    def primary(self, *words):
        out, err = io.StringIO(), io.StringIO()
        with redirect_stdout(out), redirect_stderr(err):
            try:
                code = ccd.cmd_primary(list(words))
            except SystemExit as e:
                code = e.code
        return code, out.getvalue() + err.getvalue() + (code if isinstance(code, str) else '')

    def test_set_say_and_switch_off(self):
        self.add(TOKEN, 'Work', '200')
        code, said = self.primary()
        self.assertEqual(code, 0)
        self.assertIn('no primary account', said)
        self.assertIn('Work ($200)', said)  # what can be picked
        code, said = self.primary('Work ($200)')
        self.assertEqual((code, ccd.primary()), (0, 'work'))
        self.assertIn('Work ($200) is your primary account', said)
        self.assertIn('your primary account is Work ($200)', self.primary()[1])
        self.assertEqual(self.primary('off')[0], 0)
        self.assertIsNone(ccd.primary())
        self.assertEqual([a[0] for a in ccd.added()], ['work'])  # the account itself stays

    def test_the_usual_login_can_be_the_primary(self):
        for words in (['login'], ['main'], ['Your', 'Claude', 'Code', 'login', '($200)']):
            ccd.save_settings({})
            self.assertEqual(self.primary(*words)[0], 0)
            self.assertEqual(ccd.primary(), 'main')

    def test_a_name_that_matches_nobody_changes_nothing(self):
        self.add(TOKEN, 'Work')
        self.primary('work')
        code, said = self.primary('wor')  # never a near match
        self.assertNotEqual(code, 0)
        self.assertIn('Yours: Work', said)
        self.assertEqual(ccd.primary(), 'work')

    def test_removing_the_primary_account_clears_it(self):
        self.add(TOKEN, 'Work')
        self.add(OTHER, 'Home', ping=answering(by_token={TOKEN: (.1, .2, 'org-a'), OTHER: (.5, .6, 'org-b')}))
        self.assertEqual([a[0] for a in ccd.added()], ['work', 'home'])
        self.primary('Home')
        with redirect_stdout(io.StringIO()):
            ccd.cmd_remove(['Work'])
        self.assertEqual(ccd.primary(), 'home')  # another account removed: the primary stays
        with redirect_stdout(io.StringIO()):
            ccd.cmd_remove(['Home'])
        self.assertIsNone(ccd.primary())

    def test_an_account_called_like_a_command_word_is_that_account(self):
        self.add(TOKEN, 'Login')
        self.add(OTHER, 'Off', ping=answering(by_token={TOKEN: (.1, .2, 'org-a'), OTHER: (.5, .6, 'org-b')}))
        keys = {l: k for k, l, _ in ccd.added()}
        self.primary('Login')
        self.assertEqual(ccd.primary(), keys['Login'])
        self.primary('off')
        self.assertEqual(ccd.primary(), keys['Off'])
        self.primary('none')
        self.assertIsNone(ccd.primary())
        self.primary('your claude code login')
        self.assertEqual(ccd.primary(), 'main')

    def test_a_settings_file_that_does_not_read_is_left_alone(self):
        os.makedirs(ccd.HOME, exist_ok=True)
        with open(ccd.CONFIG, 'w') as f:
            f.write('{"accounts": [oops')
        code, said = self.primary('login')
        self.assertNotEqual(code, 0)
        self.assertIn('Nothing changed', said)
        self.assertEqual(open(ccd.CONFIG).read(), '{"accounts": [oops')

    def test_nothing_is_saved_over_a_settings_file_that_does_not_read(self):
        self.add(TOKEN, 'Work')
        good = open(ccd.CONFIG).read()
        slip = good.replace('"accounts"', '"claude_args": "none",, "accounts"')
        with open(ccd.CONFIG, 'w') as f:
            f.write(slip)
        asked = mock.Mock(side_effect=answering(org='org-b'))
        code, said = self.add(OTHER, 'Home', ping=asked)
        self.assertIn('fix it first. Nothing changed', said)
        self.assertIn('line 2', said)
        asked.assert_not_called()  # stopped before the sign-in, not after it
        for command in (ccd.cmd_remove, ccd.cmd_primary, ccd.cmd_cx_add, ccd.cmd_cx_remove):
            with self.assertRaises(SystemExit) as stopped:
                command(['Work'])
            self.assertIn('Nothing changed', str(stopped.exception))
        with self.assertRaises(SystemExit):  # the file broke while the sign-in was open
            ccd.save_settings({'accounts': []})
        put = mock.Mock()
        with mock.patch.object(ccd, 'token_put', put), mock.patch.object(ccd, 'ping', asked):
            for start in (lambda: ccd.keep(OTHER, 'Home', None), lambda: ccd.add_here(mock.Mock()),  # `ccd setup`
                          lambda: ccd.cx_add_here(mock.Mock())):
                self.assertRaises(SystemExit, start)
        put.assert_not_called()  # no login is stored for an account that can't be saved
        asked.assert_not_called()
        self.assertEqual(open(ccd.CONFIG).read(), slip)
        with open(ccd.CONFIG, 'w') as f:  # fixed: everything is as it was
            f.write(good)
        self.assertEqual([l for _, l, _ in ccd.added()], ['Work'])
        self.assertNotIn('nothing', self.add(OTHER, 'Home', ping=answering(org='org-b', by_token={
            TOKEN: (.1, .2, 'org-a'), OTHER: (.5, .6, 'org-b')}))[1].lower())

    def test_a_start_says_when_the_settings_do_not_read_and_lets_claude_ask(self):
        import subprocess
        os.makedirs(ccd.HOME, exist_ok=True)
        with open(ccd.CONFIG, 'w') as f:
            f.write('{"claude_args": [],}')
        out = subprocess.run([sys.executable, '-I', '-c', "import runpy, sys; sys.argv = ['ccd', 'version']; "
                              "g = runpy.run_path(%r, run_name='ccd'); print(g['FLAGS']); g['main']()" % ccd_path],
                             capture_output=True, text=True, env=dict(os.environ))
        self.assertIn('[]', out.stdout)
        self.assertIn('Until you fix it', out.stderr)
        self.assertEqual(ccd.codex_flags(ccd.settings(), ['exec', 'hi']), [])  # Codex too
        with open(ccd.CONFIG, 'w') as f:  # valid JSON, but the list lost its [ ]: saving would drop the account
            json.dump({'accounts': {'key': 'work', 'label': 'Work'}}, f)
        self.assertIn('"accounts" has to be a list', ccd.settings_fault())
        with open(ccd.CONFIG, 'w') as f:
            f.write('\n')
        self.assertIsNone(ccd.settings_fault())  # empty: nothing in it to lose
        os.remove(ccd.CONFIG)
        self.assertIsNone(ccd.settings_fault())  # no file yet is a first start, not a fault

    def test_the_setting_keeps_the_accounts(self):
        self.add(TOKEN, 'Work')
        self.primary('Work')
        self.assertEqual(json.load(open(ccd.CONFIG))['accounts'][0]['key'], 'work')


class ReadingTheToken(unittest.TestCase):
    def test_a_token_on_one_line(self):
        self.assertEqual(ccd.tokens_in('Your OAuth token (valid for 1 year):\n\n%s\n\nStore this token securely.' % TOKEN)[-1], TOKEN)
        self.assertIn(TOKEN, ccd.tokens_in('Your OAuth token (valid for 1 year):\n\n%s\n\nStore this token securely.' % TOKEN))

    def test_a_token_wrapped_over_lines_with_colour_codes_is_read_whole_first(self):
        wrapped = '\x1b[1mYour OAuth token:\x1b[22m\r\n  \x1b[36m%s\r\n  %s\x1b[39m\r\n\r\nStore this token securely.' % (
            TOKEN[:60], TOKEN[60:])
        found = ccd.tokens_in(wrapped)
        self.assertEqual(found[0], TOKEN)

    def test_the_line_after_is_not_glued_on(self):
        found = ccd.tokens_in('%s\nStore this token securely.' % TOKEN)
        self.assertEqual(found, [TOKEN])

    def test_nothing_printed_nothing_found(self):
        self.assertEqual(ccd.tokens_in('Opening browser to sign in…\nCancelled'), [])


class Names(unittest.TestCase):
    def start(self, argv0, words=()):
        seen = {}

        class Stop(Exception):
            pass

        def carry_chat(given):
            seen['carry'] = True
            raise Stop

        def menu(*a):
            seen['menu'] = True
            raise OSError  # "no terminal": ccdm then picks by itself
        with mock.patch.object(sys, 'argv', [argv0] + list(words)), mock.patch.object(ccd, 'carry_chat', carry_chat), \
             mock.patch.object(ccd, 'Menu', side_effect=menu), mock.patch.object(ccd, 'accounts', return_value=[]), \
             mock.patch.object(ccd, 'auto_on', return_value=False), mock.patch.object(ccd.os, 'execve') as ex, \
             redirect_stderr(io.StringIO()) as err:
            try:
                ccd.main()
            except (Stop, SystemExit):
                pass
        seen['started'] = ex.called
        seen['said'] = err.getvalue()
        return seen

    def test_ccdm_asks_for_the_account(self):
        self.assertTrue(self.start('/Users/x/.local/bin/ccdm').get('menu'))

    def test_ccdr_asks_for_the_chat(self):
        self.assertTrue(self.start('/Users/x/.local/bin/ccdr').get('carry'))

    def test_plain_ccd_asks_nothing(self):
        seen = self.start('/Users/x/.local/bin/ccd')
        self.assertFalse(seen.get('menu') or seen.get('carry'))
        self.assertTrue(seen['started'])

    def test_no_account_at_all_just_starts_claude_without_a_warning(self):
        seen = self.start('ccd')
        self.assertTrue(seen['started'])
        self.assertEqual(seen['said'], '')

    def test_a_command_word_is_not_sent_to_claude(self):
        acc = mock.Mock(return_value=0)
        with mock.patch.dict(ccd.COMMANDS, {'accounts': acc}):
            seen = self.start('ccd', ['accounts'])
        acc.assert_called_once()
        self.assertFalse(seen['started'])


class Screens(Clean):
    def test_accounts_listing_without_a_terminal_has_no_colour_codes_and_shows_a_dead_token(self):
        self.add(TOKEN, 'Work')
        out = io.StringIO()
        with mock.patch.object(ccd, 'login', return_value=None), \
             mock.patch.object(ccd, 'ping', side_effect=answering(by_token={TOKEN: None})), redirect_stdout(out), \
             mock.patch.object(ccd, 'PLAIN', False):
            ccd.cmd_accounts([])
        self.assertNotIn('\x1b', out.getvalue())
        self.assertIn('Work', out.getvalue())
        self.assertIn('revoked', out.getvalue())

    def test_the_plan_picked_at_add_shows_next_to_the_name(self):
        self.add(TOKEN, 'Work', '200')
        self.assertEqual(ccd.added(), [('work', 'Work', 200)])  # kept as typed; the plan is shown, not stored in it
        with mock.patch.object(ccd, 'login', return_value=None):
            self.assertEqual([a['label'] for a in ccd.accounts()], ['Work ($200)'])
        out = io.StringIO()
        with mock.patch.object(ccd, 'login', return_value=None), \
             mock.patch.object(ccd, 'ping', side_effect=answering()), redirect_stdout(out), \
             mock.patch.object(ccd, 'PLAIN', False):
            ccd.cmd_accounts([])
        self.assertIn('Work ($200)', out.getvalue())

    def test_a_name_that_already_says_its_plan_is_not_tagged_twice_and_no_plan_means_no_tag(self):
        ccd.save_settings({'accounts': [{'key': 'k', 'label': "Kumar's account ($200)", 'plan': 200},
                                        {'key': 'n', 'label': 'No plan'}]})
        ccd.token_put('k', TOKEN)
        ccd.token_put('n', OTHER)
        with mock.patch.object(ccd, 'login', return_value=None):
            self.assertEqual([a['label'] for a in ccd.accounts()], ["Kumar's account ($200)", 'No plan'])

    def test_adding_says_the_plan_too(self):
        code, said = self.add(TOKEN, 'Work', '100')
        self.assertEqual(code, 0)
        self.assertIn('added Work ($100)', said)

    def test_listing_lines_never_pass_the_window_edge(self):
        accts = [dict(key='a', label='A very long account name that goes on and on ' * 2, five=0.4, week=0.9,
                      blocked=False, org='o1', five_reset=0, week_reset=0)]
        with mock.patch.object(ccd, 'PLAIN', True):
            for cols in (40, 80, 120):
                for line in ccd.usage_lines(accts, cols):
                    self.assertLess(len(ccd.paint(line, cols)), cols)

    def test_setup_with_no_terminal_says_what_to_do_and_succeeds(self):
        out = io.StringIO()
        with mock.patch.object(ccd, 'Ask', side_effect=OSError), redirect_stdout(out):
            self.assertEqual(ccd.cmd_setup([]), 0)
        self.assertIn('ccd add', out.getvalue())
        self.assertNotIn('\x1b', out.getvalue())

    def test_add_with_no_terminal_and_no_piped_token_says_how(self):
        sys.stdin = mock.Mock(isatty=lambda: True)
        with mock.patch.object(ccd, 'Ask', side_effect=OSError):
            with self.assertRaises(SystemExit) as e:
                ccd.cmd_add([])
        self.assertIn('Pipe the token', str(e.exception.code))


class ExpiredLogin(unittest.TestCase):
    def keychain(self, expires_in):
        raw = json.dumps({'claudeAiOauth': {'accessToken': 'x', 'expiresAt': (__import__('time').time() + expires_in) * 1000,
                                            'rateLimitTier': 'default_claude_max_20x'}})
        with mock.patch.object(ccd.subprocess, 'run', return_value=mock.Mock(stdout=raw)):
            return ccd.login()

    def test_an_expired_login_is_kept_not_dropped(self):
        me = self.keychain(-60)
        self.assertIsNotNone(me)  # dropped, it would never be used again, so never renewed
        self.assertTrue(me['expired'])
        self.assertFalse(self.keychain(3600)['expired'])

    def test_an_expired_login_is_not_asked_over_the_network(self):
        with mock.patch.object(ccd.urllib.request, 'urlopen') as net:
            a = ccd.ping({'key': 'main', 'label': 'L', 'token': 'x', 'expired': True})
        net.assert_not_called()
        self.assertTrue(a['unchecked'])
        self.assertEqual(ccd.room(a), 0.5)

    def test_it_is_used_only_when_no_checked_account_has_room(self):
        def pick(other_used):
            accts = [{'key': 'main', 'label': 'L', 'token': 'x', 'plan': 200, 'expired': True},
                     {'key': 'work', 'label': 'W', 'token': TOKEN, 'plan': 200}]
            real = ccd.ping  # (patched below: keep the real one for the expired login)
            ping = lambda a: real(a) if a.get('expired') else dict(a, five=other_used, week=0.0, blocked=False, org='o')
            with mock.patch.object(sys, 'argv', ['ccd']), mock.patch.object(ccd, 'accounts', return_value=accts), \
                 mock.patch.object(ccd, 'ping', side_effect=ping), mock.patch.object(ccd, 'auto_on', return_value=False), \
                 mock.patch.object(ccd.random, 'choice', side_effect=lambda xs: xs[0]), \
                 mock.patch.object(ccd, 'login_org', return_value=None), \
                 mock.patch.object(ccd.os, 'execve') as ex, redirect_stderr(io.StringIO()) as err:
                ccd.main()
            env = ex.call_args.args[2]
            return env['CCD_ACCOUNT'], err.getvalue()
        self.assertEqual(pick(0.2)[0], 'work')
        self.assertEqual(pick(0.7)[0], 'work')  # before 5 Dec it took the login once work was half full
        who, said = pick(0.995)  # 500 tokens left on work: under the 2,000 floor, but still checked and not empty
        self.assertEqual(who, 'work')


    def test_the_list_says_not_checked_instead_of_empty_bars(self):
        rws = [dict(key='main', label='Your login', five=0.0, week=0.0, blocked=False, unchecked=True),
               dict(key='w', label='Work', five=0.3, week=0.1, blocked=False, org='o')]
        text = '\n'.join(''.join(t for t, _ in l) for l in ccd.frame(rws, 1, 80, 30))
        self.assertIn('not checked', text)
        self.assertNotIn('  0%', text)


class ExpiredLoginTwin(unittest.TestCase):
    def accts(self, org_of_added, answered=True):
        me = dict(key='main', label='Your login', token='x', expired=True, unchecked=True, five=0.0, week=0.0, blocked=False)
        other = dict(key='team', label='Team', token=TOKEN)
        if answered:
            other.update(five=0.3, week=0.1, blocked=False, org=org_of_added)
        return [me, other]

    def keys(self, accts, login_org):
        with mock.patch.object(ccd, 'login_org', return_value=login_org):
            return [a['key'] for a in ccd.settle(accts)]

    def test_an_expired_login_of_an_added_accounts_organisation_shows_once(self):
        self.assertEqual(self.keys(self.accts('org-t'), 'org-t'), ['team'])

    def test_another_organisation_keeps_both(self):
        self.assertEqual(self.keys(self.accts('org-x'), 'org-t'), ['main', 'team'])

    def test_kept_when_that_account_did_not_answer_or_the_organisation_is_unknown(self):
        self.assertEqual(self.keys(self.accts('org-t', answered=False), 'org-t'), ['main', 'team'])
        self.assertEqual(self.keys(self.accts('org-t'), None), ['main', 'team'])

    def test_an_expired_login_of_a_switched_off_accounts_organisation_is_dropped(self):
        # 27 Nov 2026: Claude Code switched off for an account mid-chat. Its check fails but still names the
        # organisation; the login of that organisation could not go on either, and must not catch the moved chat.
        accts = self.accts('org-t', answered=False)
        accts[1].update(error='its organisation has switched Claude Code off', off=True, org='org-t')
        self.assertEqual(self.keys(accts, 'org-t'), ['team'])
        self.assertEqual(self.keys(accts, 'org-x'), ['main', 'team'])

    def test_a_chat_moved_off_a_switched_off_account_never_lands_on_its_expired_twin(self):
        me = dict(key='main', label='Your login', token='x', expired=True, plan=200)
        off = dict(key='ultra', label='Ultra', token=TOKEN, plan=200)
        full = dict(key='kumar', label='Kumar', token=TOKEN, plan=200)

        def ping(a):
            if a['key'] == 'ultra':
                return dict(a, error='its organisation has switched Claude Code off', off=True, org='org-u')
            if a['key'] == 'kumar':
                return dict(a, five=0.0, week=0.64, blocked=False, org='org-k')
            return dict(a, five=0.0, week=0.0, blocked=False, unchecked=True)
        with mock.patch.object(ccd, 'accounts', return_value=[me, off, full]), mock.patch.object(ccd, 'ping', side_effect=ping), \
             mock.patch.object(ccd, 'login_org', return_value='org-u'):
            to = ccd.room_elsewhere('ultra')
        self.assertEqual(to['key'], 'kumar')  # before: 'main' (half full by default beat Kumar's 36% left)

    def test_a_switched_off_refusal_keeps_the_organisation_it_names(self):
        import email.message
        hdrs = email.message.Message()
        hdrs['anthropic-organization-id'] = 'org-u'
        body = json.dumps({'error': {'details': {'error_code': 'oauth_not_allowed_for_organization'}}}).encode()
        no = ccd.urllib.error.HTTPError(ccd.API, 403, 'Forbidden', hdrs, io.BytesIO(body))
        with mock.patch.object(ccd.urllib.request, 'urlopen', side_effect=no):
            a = ccd.ping(dict(key='ultra', label='Ultra', token=TOKEN))
        self.assertEqual((a['off'], a['org'], 'five' in a), (True, 'org-u', False))
        self.assertIn('switched Claude Code off', a['error'])

    def test_a_login_that_has_not_expired_is_left_to_the_usual_merge(self):
        accts = self.accts('org-t')
        accts[0].pop('unchecked')
        self.assertEqual(self.keys(accts, 'org-t'), ['main', 'team'])

    def test_every_check_goes_through_settle(self):  # since 1.4.3 by way of with_memory(): remember, recall, then settle
        src = open(os.path.join(os.path.dirname(__file__), '..', 'ccd')).read()
        self.assertEqual(src.count('pool.map(ping, accts)'), src.count('with_memory(list(pool.map(ping, accts)))')
                         + src.count('settle(remember(list(pool.map(ping, accts))))'))
        self.assertIn('return settle(recall(remember(accts)))', src)


class EveryAccountFull(unittest.TestCase):
    def test_full_accounts_are_called_full_not_unreachable(self):
        accts = [dict(key='a', label='A', token=TOKEN, plan=None)]
        with mock.patch.object(sys, 'argv', ['ccd']), mock.patch.object(ccd, 'accounts', return_value=accts), \
             mock.patch.object(ccd, 'ping', side_effect=lambda a: dict(a, five=1.0, week=0.2, blocked=True, org='o')), \
             mock.patch.object(ccd, 'auto_on', return_value=False), mock.patch.object(ccd.os, 'execve'), \
             redirect_stderr(io.StringIO()) as err:
            ccd.main()
        self.assertIn('every account is at its limit', err.getvalue())


class NoAccountAtAll(unittest.TestCase):
    def test_ccdm_with_no_account_says_so_not_internet(self):
        with mock.patch.object(sys, 'argv', ['ccdm']), mock.patch.object(ccd, 'accounts', return_value=[]), \
             mock.patch.object(ccd, 'Menu', return_value=mock.Mock()), mock.patch.object(ccd.os, 'execve') as ex, \
             redirect_stderr(io.StringIO()):
            with self.assertRaises(SystemExit) as e:
                ccd.main()
        self.assertIn('no account yet', str(e.exception.code))
        ex.assert_not_called()


class Help(unittest.TestCase):
    def test_help_says_what_the_name_means_and_lists_the_commands(self):
        out = io.StringIO()
        with redirect_stdout(out):
            ccd.cmd_help([])
        for want in ('Claude Code, dangerously', 'ccdm', 'ccdr', 'ccd add', 'ccd update'):
            self.assertIn(want, out.getvalue())


class Flags(unittest.TestCase):
    def test_chats_start_with_no_permission_prompts_unless_the_settings_say_so(self):
        self.assertEqual(ccd.claude_flags({'claude_args': []}), [])
        self.assertEqual(ccd.claude_flags({'claude_args': ['--model', 'x', 5]}), ['--model', 'x'])
        self.assertEqual(ccd.claude_flags({'claude_args': 'junk'}), ['--permission-mode', 'bypassPermissions'])
        self.assertEqual(ccd.claude_flags({}), ['--permission-mode', 'bypassPermissions'])

    def test_own_permission_words_replace_the_default(self):
        with mock.patch.object(ccd, 'FLAGS', ['--permission-mode', 'bypassPermissions']):
            self.assertEqual(ccd.flags_for(['--model', 'x']), ['--permission-mode', 'bypassPermissions'])
            for own in (['--permission-mode', 'plan'], ['--permission-mode=plan'], ['--dangerously-skip-permissions'],
                        ['--dangerously-skip-permissions=true']):
                self.assertEqual(ccd.flags_for(own), [], own)
            self.assertEqual(ccd.flags_for(['-p', 'hi', '--allowedTools', 'mcp__github__*']),
                             ['--permission-mode', 'bypassPermissions'])
            self.assertEqual(ccd.flags_for(['-p', 'x', '--', '--permission-mode', 'plan']),
                             ['--permission-mode', 'bypassPermissions'])
            self.assertEqual(ccd.flags_for(['--allow-dangerously-skip-permissions']),
                             ['--permission-mode', 'bypassPermissions'])
        with mock.patch.object(ccd, 'FLAGS', ['--model', 'opus', '--permission-mode', 'bypassPermissions',
                                              '--dangerously-skip-permissions', '--permission-mode=auto']):
            self.assertEqual(ccd.flags_for(['--permission-mode', 'plan']), ['--model', 'opus'])


class Update(Clean):
    def update(self, body, version=None):
        out, err = io.StringIO(), io.StringIO()
        with mock.patch.object(ccd.urllib.request, 'urlopen', return_value=mock.Mock(read=lambda: body)), \
             mock.patch.object(ccd.subprocess, 'run', return_value=mock.Mock(returncode=0)) as run, \
             redirect_stdout(out), redirect_stderr(err):
            try:
                code = ccd.cmd_update([])
            except SystemExit as e:
                code = e.code
        return code, out.getvalue() + (code if isinstance(code, str) else ''), run

    def test_a_newer_file_is_run_over_this_one(self):
        body = b"#!/usr/bin/env bash\nVERSION = '9.9.9'\nCCD_PROGRAM_END\n"
        code, said, run = self.update(body)
        self.assertEqual(code, 0)
        self.assertIn('→ 9.9.9', said)
        self.assertEqual(run.call_args.args[0][0], '/bin/bash')

    def test_something_that_is_not_ccd_is_never_run(self):
        code, said, run = self.update(b'<html>rate limited</html>')
        self.assertNotEqual(code, 0)
        run.assert_not_called()

    def test_an_older_version_is_never_installed_over_a_newer_one(self):
        code, said, run = self.update(b"#!/usr/bin/env bash\nVERSION = '0.1.0'\nCCD_PROGRAM_END\n")
        self.assertEqual(code, 0)
        run.assert_not_called()

    def test_the_same_version_changes_nothing(self):
        body = ("#!/usr/bin/env bash\nVERSION = '%s'\nCCD_PROGRAM_END\n" % ccd.VERSION).encode()
        code, said, run = self.update(body)
        self.assertEqual(code, 0)
        run.assert_not_called()


NEWER = b"#!/usr/bin/env bash\nVERSION = '9.9.9'\nCCD_PROGRAM_END\n"


class SelfUpdate(Clean):
    """Like Claude Code: a chat start checks for a newer ccd at most once a day, in the background; the new one is
    installed for the next start, which says so once. Never a prompt, never in the middle of a chat."""
    def setUp(self):
        super().setUp()
        for p in (mock.patch.dict(os.environ, {'CCD_SELF_UPDATE': '1'}),
                  mock.patch.object(ccd, 'PROGRAM', os.path.realpath(ccd.__file__))):  # as if this were the installed copy
            p.start()
            self.addCleanup(p.stop)

    def start(self):
        err = io.StringIO()
        with mock.patch.object(ccd.subprocess, 'Popen') as bg, redirect_stderr(err):
            ccd.self_update()
        return bg, err.getvalue()

    def auto(self, body=NEWER, installed=0, fetch=None):
        out = io.StringIO()
        with mock.patch.object(ccd.urllib.request, 'urlopen',
                               side_effect=fetch, return_value=mock.Mock(read=lambda: body)), \
             mock.patch.object(ccd.subprocess, 'run', return_value=mock.Mock(returncode=installed)) as run, \
             redirect_stdout(out), redirect_stderr(out):
            code = ccd.cmd_update(['--auto'])  # never exits: it runs in the background, nobody reads its code
        return code, out.getvalue(), run

    def test_a_start_checks_in_the_background_at_most_once_a_day(self):
        bg, said = self.start()
        bg.assert_called_once()
        argv, kw = bg.call_args.args[0], bg.call_args.kwargs
        self.assertEqual(argv[-2:], ['update', '--auto'])
        self.assertTrue(kw.get('start_new_session'))  # its own: closing the chat or the window does not stop it
        self.assertIs(kw.get('stdin'), ccd.subprocess.DEVNULL)
        self.assertEqual(said, '')
        self.assertEqual(self.start()[0].call_count, 0)  # the same day: no second check
        old = time.time() - 25 * 3600
        os.utime(ccd.CHECKED, (old, old))
        self.assertEqual(self.start()[0].call_count, 1)  # a day later: checks again

    def test_it_can_be_switched_off_in_the_settings_or_for_one_start(self):
        ccd.save_settings({'self_update': False})
        self.assertEqual(self.start()[0].call_count, 0)
        ccd.save_settings({})
        with mock.patch.dict(os.environ, {'CCD_SELF_UPDATE': '0'}):
            self.assertEqual(self.start()[0].call_count, 0)
        self.assertEqual(self.start()[0].call_count, 1)

    def test_a_newer_version_is_installed_quietly_and_the_next_start_says_so_once(self):
        code, said, run = self.auto()
        self.assertEqual(code, 0)
        self.assertEqual(run.call_args.args[0][0], '/bin/bash')
        self.assertNotIn('9.9.9', ''.join(l for l in said.splitlines() if not l[:4].isdigit()))  # only dated log lines
        self.assertEqual(run.call_args.kwargs['env'].get('CCD_PROGRAM_ONLY'), '1')  # never the links or the shell's settings
        was = ccd.VERSION
        with mock.patch.object(ccd, 'VERSION', '9.9.9'):  # the next start runs the new one
            _, told = self.start()
            self.assertIn('ccd updated itself: %s → 9.9.9' % was, told)
            self.assertEqual(self.start()[1], '')  # once

    def test_a_note_older_than_what_runs_now_is_dropped_unsaid(self):
        os.makedirs(ccd.HOME, exist_ok=True)
        with open(ccd.UPDATED, 'w') as f:
            f.write('1.0.0 1.0.1\n')  # a later `ccd update` went further
        self.assertEqual(self.start()[1], '')
        self.assertFalse(os.path.exists(ccd.UPDATED))

    def test_a_copy_run_from_anywhere_else_never_updates(self):
        with mock.patch.object(ccd, 'PROGRAM', '/nowhere/ccd'):
            self.assertEqual(self.start()[0].call_count, 0)

    def test_a_ccd_removed_meanwhile_is_never_put_back(self):
        with mock.patch.object(ccd, 'PROGRAM', '/nowhere/ccd'):
            _, _, run = self.auto()
        run.assert_not_called()

    def test_a_typed_update_waits_its_turn_and_takes_the_program_links_and_all(self):
        os.makedirs(ccd.LOCK)
        with mock.patch.object(ccd.subprocess, 'run') as run, redirect_stderr(io.StringIO()):
            with self.assertRaises(SystemExit) as e:
                ccd.cmd_update([])
        self.assertIn('another ccd update is running', str(e.exception.code))
        run.assert_not_called()
        os.rmdir(ccd.LOCK)
        out = io.StringIO()
        with mock.patch.object(ccd.urllib.request, 'urlopen', return_value=mock.Mock(read=lambda: NEWER)), \
             mock.patch.object(ccd.subprocess, 'run', return_value=mock.Mock(returncode=0)) as run, \
             redirect_stdout(out), redirect_stderr(out):
            self.assertEqual(ccd.cmd_update([]), 0)
        self.assertNotIn('CCD_PROGRAM_ONLY', run.call_args.kwargs['env'])
        self.assertFalse(os.path.exists(ccd.LOCK))

    def test_uninstall_waits_for_a_running_update_then_keeps_new_ones_out(self):
        os.makedirs(ccd.LOCK)
        slept = []

        def sleep(n):  # the running update finishes during the first wait
            slept.append(n)
            os.rmdir(ccd.LOCK)
        with mock.patch.object(ccd.time, 'sleep', sleep), mock.patch.object(sys, 'argv', ['/nowhere/ccd']), \
             redirect_stdout(io.StringIO()), redirect_stderr(io.StringIO()):
            self.assertEqual(ccd.cmd_uninstall(['--yes']), 0)
        self.assertEqual(slept, [1])
        self.assertFalse(os.path.exists(ccd.HOME))

    def test_uninstall_takes_the_kept_figures_too(self):  # 1.4.3: usage.json and any half-written copy
        ccd.remember([{'key': 'k', 'five': .1, 'week': .1}])
        open(ccd.USAGE + '.123.tmp', 'w').close()
        with mock.patch.object(sys, 'argv', ['/nowhere/ccd']), redirect_stdout(io.StringIO()), redirect_stderr(io.StringIO()):
            self.assertEqual(ccd.cmd_uninstall(['--yes']), 0)
        self.assertFalse(os.path.exists(ccd.HOME))

    def test_the_same_or_an_older_version_is_never_installed(self):
        for v in (ccd.VERSION, '0.1.0'):
            code, _, run = self.auto(("#!/usr/bin/env bash\nVERSION = '%s'\nCCD_PROGRAM_END\n" % v).encode())
            self.assertEqual(code, 0)
            run.assert_not_called()
        self.assertFalse(os.path.exists(ccd.UPDATED))

    def test_offline_broken_or_failed_updates_change_nothing_and_never_raise(self):
        for kw in (dict(fetch=OSError('offline')), dict(body=b'<html>rate limited</html>'), dict(installed=1)):
            code, said, _ = self.auto(**kw)
            self.assertEqual(code, 0, kw)
            self.assertFalse(os.path.exists(ccd.UPDATED), kw)
        self.assertFalse(os.path.exists(ccd.LOCK))  # and the lock is let go every time

    def test_two_checks_at_once_never_both_install(self):
        os.makedirs(ccd.LOCK)
        _, _, run = self.auto()
        run.assert_not_called()
        old = time.time() - 2 * 3600  # left by a check that was killed: taken over
        os.utime(ccd.LOCK, (old, old))
        _, _, run = self.auto()
        run.assert_called_once()

    def test_chat_starts_check_but_ccds_own_commands_do_not(self):
        with mock.patch.object(ccd, 'self_update') as check, mock.patch.object(sys, 'argv', ['ccd', '--version']), \
             redirect_stdout(io.StringIO()):
            with self.assertRaises(SystemExit):
                ccd.main()
        check.assert_not_called()
        with mock.patch.object(ccd, 'self_update') as check, mock.patch.object(sys, 'argv', ['ccd']), \
             mock.patch.object(ccd, 'accounts', return_value=[]), mock.patch.dict(os.environ, {'CCD_DRY_RUN': '1'}), \
             redirect_stderr(io.StringIO()):
            ccd.main()
        check.assert_called_once()


class Uninstall(Clean):
    def test_uninstall_removes_its_links_tokens_and_settings_only(self):
        self.add(TOKEN, 'Work')
        bin_dir = os.path.join(SANDBOX, 'bin')
        os.makedirs(bin_dir, exist_ok=True)
        prog = os.path.join(SANDBOX, 'prog-ccd')
        open(prog, 'w').close()
        for n in ('ccd', 'ccdm'):
            os.symlink(prog, os.path.join(bin_dir, n))
        os.symlink('/bin/echo', os.path.join(bin_dir, 'ccdr'))  # someone else's: left alone
        os.makedirs(ccd.LOCK, exist_ok=True)  # what self-updating leaves goes too (this lock: left by a killed update)
        old = time.time() - 2 * 3600
        os.utime(ccd.LOCK, (old, old))
        for n in ('update-checked', 'updated', 'update.log'):
            open(os.path.join(ccd.HOME, n), 'w').close()
        with mock.patch.object(sys, 'argv', [prog]), mock.patch.dict(os.environ, {'PATH': bin_dir}), \
             redirect_stdout(io.StringIO()):
            self.assertEqual(ccd.cmd_uninstall(['--yes']), 0)
        self.assertEqual(sorted(os.listdir(bin_dir)), ['ccdr'])
        self.assertFalse(os.path.exists(ccd.HOME))


if __name__ == '__main__':
    unittest.main()
