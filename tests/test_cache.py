"""ccd 1.11.0 (12 Dec 2026, his ask: "Nitro should be much faster in giving us an answer. Why don't we do caching of
usage data to have faster responses?", then reviewed by Claude, Gemini 4 Neon and GPT-6.3 Astra). A plain watched start
of a login helper's accounts uses each account's figures from a recent check instead of checking it again (2 minutes,
20 s near a limit); a login helper whose server can't answer is not asked again one account at a time; a move that found
nothing because nothing answered looks again soon."""
import io, json, os, sys, tempfile, threading, time, unittest
from contextlib import redirect_stderr
from unittest import mock

sys.path.insert(0, os.path.dirname(__file__))
from test_ccd import ccd, FakeMenu  # noqa: E402  (test_ccd sets up the throwaway home)

TOKEN = 'sk-ant-oat01-' + 'Ab3_-' * 20
H = 3600


def accts(*keys):
    return [{'key': k, 'label': k, 'token': 'tok-' + k, 'plan': 200} for k in (keys or ('a', 'b'))]


def answers(**room):
    """A stand-in for ping: each account answers with its week used (0.5 unless given), and the asks are counted."""
    asked = []

    def ping(a):
        asked.append(a['key'])
        if room.get(a['key']) == 'offline':
            a['error'] = ccd.NO_ANSWER
            return a
        a.update(five=0.0, week=room.get(a['key'], 0.5), five_reset=0, week_reset=time.time() + 100 * H,
                 blocked=room.get(a['key'], 0.5) >= 1, org='org-' + a['key'], asked_at=time.time())
        return a
    return asked, ping


def start(argv, accounts, ping, helper='/x/ccd-token-x', auto=True, env=None, menu=None, own_org=None):
    """ccd.main() as a watched start: returns (the account it started on or None, stderr, refresh_later's accounts)."""
    err, got, later = io.StringIO(), {}, []

    def stay(args, e, account, want):
        got['account'] = e.get('CCD_ACCOUNT')
        return 0
    with mock.patch.object(ccd, 'accounts', return_value=accounts), mock.patch.object(ccd, 'ping', side_effect=ping), \
         mock.patch.object(ccd, 'helper', return_value=helper), mock.patch.object(ccd, 'auto_on', return_value=auto), \
         mock.patch.object(ccd, 'supervise', side_effect=stay), \
         mock.patch.object(ccd, 'refresh_later', side_effect=lambda a, now=None: later.extend(a)), \
         mock.patch.object(ccd, 'login_org', return_value=own_org), mock.patch.object(ccd, 'note_pick'), \
         mock.patch.object(ccd, 'Menu', mock.Mock(return_value=menu)), \
         mock.patch.object(ccd.random, 'choice', side_effect=lambda xs: xs[0]), \
         mock.patch.object(ccd.os, 'execve', side_effect=lambda p, a, e: got.update(account=e.get('CCD_ACCOUNT'))), \
         mock.patch.object(sys, 'argv', ['ccd'] + argv), mock.patch.dict(os.environ, env or {}), redirect_stderr(err):
        os.environ.pop('CCD_DRY_RUN', None)
        if 'CCD_SKIP' not in (env or {}):
            os.environ.pop('CCD_SKIP', None)
        try:
            ccd.main()
        except SystemExit:
            pass
    return got.get('account'), err.getvalue(), later


class Base(unittest.TestCase):
    def setUp(self):
        self.was = ccd.FRESH
        ccd.FRESH = 120
        for f in (ccd.USAGE,):
            try:
                os.remove(f)
            except OSError:
                pass

    def tearDown(self):
        ccd.FRESH = self.was

    def keep(self, key, age, **f):
        d = ccd.read_usage()
        d[key] = dict(dict(five=0.1, week=0.2, five_reset=0, week_reset=time.time() + 50 * H, blocked=False,
                           org='org-' + key), at=time.time() - age, **f)
        ccd.write_usage(d)


class WhenTheCacheIsUsed(Base):
    def test_fresh_figures_are_used_and_nothing_is_checked(self):
        self.keep('a', 30)
        self.keep('b', 30)
        asked, ping = answers()
        who, _, later = start([], accts(), ping)
        self.assertEqual(asked, [])
        self.assertIn(who, {'a', 'b'})
        self.assertEqual(sorted(a['key'] for a in later), ['a', 'b'])  # handed to the background check

    def test_figures_older_than_two_minutes_are_checked(self):
        self.keep('a', 30)
        self.keep('b', 121)
        asked, ping = answers()
        start([], accts(), ping)
        self.assertEqual(asked, ['b'])

    def test_near_a_limit_only_20_seconds(self):
        self.keep('a', 30, five=0.85)   # 5 hours 85% used: a teammate's laptop can use the rest in two minutes
        self.keep('b', 30, week=0.95)   # the week 95% used
        self.keep('c', 10, five=0.85)   # near its limit, but only 10 s old
        asked, ping = answers()
        start([], accts('a', 'b', 'c'), ping)
        self.assertEqual(sorted(asked), ['a', 'b'])

    def test_a_full_account_keeps_the_usual_window(self):  # it can only free up at its reset, which is checked
        self.keep('a', 60, five=1.0, five_reset=time.time() + 600, blocked=True)
        self.keep('b', 60, week=0.99)  # 1% of a $200 week = 1,000 tokens: under the start floor, can't be picked
        self.keep('c', 30, week=0.95)  # 5,000 left: can be picked, and can fill up: 20 s only
        asked, ping = answers()
        start([], accts('a', 'b', 'c'), ping)
        self.assertEqual(asked, ['c'])

    def test_figures_past_a_reset_are_checked(self):
        self.keep('a', 30, five=1.0, five_reset=time.time() - 5, blocked=True)  # the 5 hours reset 5 s ago
        self.keep('b', 30, week_reset=time.time() - 5)
        asked, ping = answers()
        start([], accts(), ping)
        self.assertEqual(sorted(asked), ['a', 'b'])

    def login_and_team(self, a_age, main_org='org-me'):
        main = {'key': 'main', 'label': 'login', 'token': 'tok-main', 'plan': 200}
        self.keep('main', 10, org=main_org)
        self.keep('a', a_age, org='org-me')  # the login's organisation: maybe the same seat under another name
        self.keep('b', 10)
        asked, ping = answers()
        start([], [main] + accts(), ping, own_org='org-me')
        return sorted(asked)

    def test_the_login_and_its_organisation_come_from_the_cache_together(self):
        self.assertEqual(self.login_and_team(a_age=10), [])

    def test_or_are_checked_together(self):  # a is too old: main is checked with it, so the two are compared fairly
        self.assertEqual(self.login_and_team(a_age=200), ['a', 'main'])

    def test_a_login_now_in_another_organisation_is_checked_with_its_new_one(self):
        self.assertEqual(self.login_and_team(a_age=10, main_org='org-before'), ['a', 'main'])

    def test_cached_figures_are_never_saved_again_as_new(self):
        self.keep('a', 100)
        self.keep('b', 100)
        at = ccd.read_usage()['a']['at']
        start([], accts(), answers()[1])
        self.assertEqual(ccd.read_usage()['a']['at'], at)  # else they would never grow old


class WhenItIsNot(Base):
    def setUp(self):
        super().setUp()
        self.keep('a', 10)
        self.keep('b', 10)

    def checked(self, argv=(), **kw):
        asked, ping = answers()
        start(list(argv), accts(), ping, **kw)
        return sorted(asked)

    def test_without_a_login_helper(self):  # Keychain users: their logins come in 0.02 s, nothing to hide
        self.assertEqual(self.checked(helper=None), ['a', 'b'])

    def test_ccdm(self):
        self.assertEqual(self.checked(['--pick'], menu=FakeMenu(lambda rws: rws[0])), ['a', 'b'])

    def test_a_script(self):
        self.assertEqual(self.checked(['-p', 'hi'], env={'CCD_SKIP': ''}), ['a', 'b'])

    def test_a_chat_started_with_words_a_move_would_lose(self):  # no watcher to fix a stale pick
        self.assertEqual(self.checked(['--model', 'opus']), ['a', 'b'])

    def test_with_moves_off(self):
        self.assertEqual(self.checked(auto=False), ['a', 'b'])


class NoRoomInTheCache(Base):
    def test_the_cache_saying_nobody_has_room_is_checked_before_believing_it(self):
        self.keep('a', 10, week=0.99, five=0.2)  # 1% of the week left: under the start floor
        self.keep('b', 10, week=0.995)
        asked, ping = answers(a=0.3, b=1.0)       # in fact a's week reset: lots of room
        who, err, _ = start([], accts(), ping)
        self.assertEqual(sorted(asked), ['a', 'b'])
        self.assertEqual(who, 'a')

    def test_offline_the_cache_does_not_hide_the_older_figures(self):
        self.keep('a', 10, five=1.0, blocked=True)  # fresh in the cache, but full (and, being blocked, 20 s only)
        self.keep('b', 300)                          # old, with room: what a start with no internet should use
        d = ccd.read_usage()
        d['a']['at'] = time.time() - 5
        ccd.write_usage(d)
        asked, ping = answers(a='offline', b='offline')
        who, err, _ = start([], accts(), ping)
        self.assertEqual(who, 'b')
        self.assertIn('no internet', err)

    def test_figures_from_the_cache_are_no_sign_the_internet_is_on(self):
        self.keep('b', 300)
        a = dict(accts('a')[0], five=0.1, week=0.85, five_reset=0, week_reset=0, blocked=False, cached=time.time() - 30)
        b = dict(accts('b')[0], error=ccd.NO_ANSWER)  # its check got no answer: Wi-Fi gone
        ccd.recall([a, b])
        self.assertIn('remembered', b)  # b gets its older figures back, as with no cache at all


class Saving(Base):
    def test_an_older_answer_never_overwrites_a_newer_one(self):
        now = time.time()
        new = dict(accts('a')[0], five=1.0, week=0.3, five_reset=now + H, week_reset=now + 9 * H, blocked=True, org='o',
                   asked_at=now)
        old = dict(accts('a')[0], five=0.2, week=0.3, five_reset=now + H, week_reset=now + 9 * H, blocked=False, org='o',
                   asked_at=now - 8)  # asked 8 s earlier, came back later (a slow check in a batch)
        ccd.remember([new])
        ccd.remember([old])
        kept = ccd.read_usage()['a']
        self.assertEqual((kept['blocked'], kept['at']), (True, now))

    def test_a_figure_is_kept_with_the_moment_it_was_asked(self):
        a = dict(accts('a')[0], five=0.1, week=0.2, five_reset=0, week_reset=0, blocked=False, org='o',
                 asked_at=time.time() - 7)
        ccd.remember([a])
        self.assertEqual(ccd.read_usage()['a']['at'], a['asked_at'])

    def test_many_writers_at_once_leave_a_whole_file_with_every_account(self):
        def write(key):
            for i in range(30):
                ccd.remember([dict(accts(key)[0], five=0.1, week=i / 100, five_reset=0, week_reset=0, blocked=False,
                                   org='o', asked_at=time.time())])
        threads = [threading.Thread(target=write, args=(k,)) for k in ('a', 'b', 'c', 'd')]
        for t in threads:
            t.start()
        for t in threads:
            t.join()
        with open(ccd.USAGE) as f:
            d = json.load(f)
        self.assertEqual(sorted(d), ['a', 'b', 'c', 'd'])
        self.assertEqual([x['week'] for x in d.values()], [0.29] * 4)
        self.assertEqual(stat_mode(ccd.USAGE + '.lock'), 0o600)

    def test_the_background_check_asks_only_figures_at_least_15_seconds_old_and_saves_what_it_hears(self):
        now = time.time()
        old = dict(accts('a')[0], cached=now - 60, five=0.1, week=0.2)
        new = dict(accts('b')[0], cached=now - 3, five=0.1, week=0.2)    # a burst: another start just checked it
        mine = dict(accts('c')[0], five=0.1, week=0.2)                  # checked by this start itself
        asked, ping = answers(a=0.7)
        with mock.patch.object(ccd, 'ping', side_effect=ping):
            ccd.refresh_later([old, new, mine])
            for _ in range(300):
                if 'a' in ccd.read_usage():
                    break
                time.sleep(0.01)
        self.assertEqual(asked, ['a'])
        self.assertEqual(ccd.read_usage()['a']['week'], 0.7)
        self.assertEqual((old['cached'], old['week']), (now - 60, 0.2))  # the start's own account is never changed
        self.assertFalse(any(t.name.startswith('ThreadPoolExecutor') for t in threading.enumerate()))


def stat_mode(path):
    return os.stat(path).st_mode & 0o777


class HelperDown(unittest.TestCase):
    """get-many exit 75 or no answer in HELPER_WAIT: the helper's server can't answer right now. Before 1.11.0 ccd then
    asked it once per account, each ask waiting on the same server again: a chat start took 20 s with Nitro unreachable."""

    def helper(self, body):
        d = tempfile.mkdtemp(prefix='ccd-helper-')
        prog, log = os.path.join(d, 'ccd-token-x'), os.path.join(d, 'asked')
        with open(prog, 'w') as f:
            f.write('#!/bin/sh\necho "$1" >> "%s"\n%s\n' % (log, body))
        os.chmod(prog, 0o755)
        return prog, log

    def run_accounts(self, prog):
        err = io.StringIO()
        with mock.patch.object(ccd, 'helper', return_value=prog), \
             mock.patch.object(ccd, 'added', return_value=[('a', 'A', 200), ('b', 'B', 200)]), \
             mock.patch.object(ccd, 'login', return_value=None), \
             mock.patch.object(ccd, 'file_store', return_value=True), \
             mock.patch.object(ccd, 'read_tokens', return_value={'a': TOKEN}), redirect_stderr(err):
            ccd.SAID.clear()
            got = ccd.accounts()
        return got, err.getvalue()

    def test_exit_75_no_per_account_asks_the_keychain_answers(self):
        prog, log = self.helper('[ "$1" = get-many ] && { echo "ccd-token-x: the server did not answer" >&2; exit 75; }\n'
                                'exit 2')
        got, err = self.run_accounts(prog)
        with open(log) as f:
            self.assertEqual(f.read().split(), ['get-many'])  # never `get a`, `get b`
        self.assertEqual([a['key'] for a in got], ['a'])  # a from the Keychain (here its file stand-in)
        self.assertTrue(ccd.HELPER_DOWN)
        self.assertIn('the server did not answer; using the Keychain', err)

    def test_no_answer_in_time_is_the_same(self):
        prog, log = self.helper('[ "$1" = get-many ] && sleep 5\nexit 2')
        with mock.patch.object(ccd, 'HELPER_WAIT', 1):
            got, err = self.run_accounts(prog)
        with open(log) as f:
            self.assertEqual(f.read().split(), ['get-many'])
        self.assertTrue(ccd.HELPER_DOWN)
        self.assertIn("didn't answer in 1 s", err)

    def test_any_other_failure_still_asks_one_account_at_a_time(self):
        prog, log = self.helper('[ "$1" = get-many ] && exit 2\n[ "$1" = get ] && { echo "%s"; exit 0; }\nexit 2' % TOKEN)
        got, _ = self.run_accounts(prog)
        with open(log) as f:
            self.assertEqual(sorted(f.read().split()), ['get', 'get', 'get-many'])
        self.assertEqual(sorted(a['key'] for a in got), ['a', 'b'])
        self.assertFalse(ccd.HELPER_DOWN)


class WhatAMoveLearns(unittest.TestCase):
    """room_elsewhere() tells the watcher whether "no room" was only that nothing answered (look again soon)."""

    def look(self, ping, keys=('team', 'x', 'y'), down=False):
        with mock.patch.object(ccd, 'accounts', return_value=accts(*keys)), mock.patch.object(ccd, 'ping', side_effect=ping), \
             mock.patch.object(ccd, 'remember', side_effect=lambda a: a), mock.patch.object(ccd, 'note_pick'), \
             mock.patch.object(ccd, 'HELPER_DOWN', down):
            to = ccd.room_elsewhere('team')
        return to, ccd.LOOK_PASSING

    def test_nothing_answered_is_passing(self):
        self.assertEqual(self.look(answers(x='offline', y='offline')[1]), (None, True))

    def test_full_accounts_are_not(self):
        self.assertEqual(self.look(answers(x=1.0, y=1.0)[1]), (None, False))

    def test_the_login_helper_down_is_passing(self):
        self.assertEqual(self.look(answers(x=1.0, y=1.0)[1], down=True), (None, True))

    def test_a_login_missing_for_good_is_not(self):  # (it used to make the watcher look every 30 s for ever)
        self.assertEqual(self.look(answers(x=1.0)[1], keys=('team', 'x')), (None, False))



class MayAsk(unittest.TestCase):
    """ccd 1.12.0 (12 Dec 2026, his "build the fingerprint lock backup"): a login helper may ask him (his fingerprint)
    only when he starts a chat at a terminal; never for a move behind a chat, a script or a bot."""

    def test_the_helper_hears_it_only_when_asked_and_never_inherits_it(self):
        with mock.patch.dict(os.environ, {'CCD_MAY_ASK': '1'}):  # set by whatever started ccd: not passed on
            self.assertNotIn('CCD_MAY_ASK', ccd.addon_env())
            self.assertEqual(ccd.addon_env(ask=True)['CCD_MAY_ASK'], '1')

    def test_get_many_that_may_ask_hears_so_and_waits_60_seconds(self):
        d = tempfile.mkdtemp(prefix='ccd-ask-')
        prog = os.path.join(d, 'ccd-token-x')
        with open(prog, 'w') as f:
            f.write('#!/bin/sh\necho "$CCD_MAY_ASK" > "%s/asked"\necho "a %s"\n' % (d, TOKEN))
        os.chmod(prog, 0o755)
        waits = []
        real = ccd.subprocess.Popen.communicate

        def communicate(p, timeout=None, **kw):
            waits.append(timeout)
            return real(p, timeout=timeout, **kw)
        with mock.patch.object(ccd.subprocess.Popen, 'communicate', communicate):
            self.assertEqual(ccd.helper_get_many(prog, ['a'], ask=True), {'a': TOKEN})
            with open(os.path.join(d, 'asked')) as f:
                self.assertEqual(f.read().strip(), '1')
            ccd.helper_get_many(prog, ['a'])
            with open(os.path.join(d, 'asked')) as f:
                self.assertEqual(f.read().strip(), '')
        self.assertEqual(waits, [60, 20])

    def test_giving_up_ends_what_the_helper_started_too(self):  # (a fingerprint prompt never outlives the wait)
        d = tempfile.mkdtemp(prefix='ccd-ask-')
        prog, pidfile = os.path.join(d, 'ccd-token-x'), os.path.join(d, 'child')
        with open(prog, 'w') as f:
            f.write('#!/bin/sh\nsleep 30 &\necho $! > "%s"\nwait\n' % pidfile)
        os.chmod(prog, 0o755)
        with mock.patch.object(ccd, 'HELPER_WAIT_ASK', 1), redirect_stderr(io.StringIO()):
            ccd.SAID.clear()
            self.assertEqual(ccd.helper_get_many(prog, ['a'], ask=True), {})
        with open(pidfile) as f:
            child = int(f.read())
        time.sleep(0.2)
        with self.assertRaises(ProcessLookupError):
            os.kill(child, 0)

    def start_asks(self, interactive=True, env=None, agent=False):
        asked = []
        with mock.patch.object(ccd, 'accounts', side_effect=lambda ask=False: asked.append(ask) or accts()), \
             mock.patch.object(ccd, 'interactive', return_value=interactive), \
             mock.patch.object(ccd, 'by_an_agent', return_value=agent), \
             mock.patch.object(ccd, 'ping', side_effect=answers()[1]), mock.patch.object(ccd, 'auto_on', return_value=False), \
             mock.patch.object(ccd, 'note_pick'), mock.patch.object(ccd.os, 'execve'), \
             mock.patch.object(sys, 'argv', ['ccd']), mock.patch.dict(os.environ, env or {}), redirect_stderr(io.StringIO()):
            if 'CCD_SKIP' not in (env or {}):
                os.environ.pop('CCD_SKIP', None)
            try:
                ccd.main()
            except SystemExit:
                pass
        return asked

    def test_a_start_at_a_terminal_may_ask(self):
        self.assertEqual(self.start_asks(), [True])

    def test_a_start_without_a_terminal_never_does(self):  # Kai, the WhatsApp assistant, cron
        self.assertEqual(self.start_asks(interactive=False), [False])

    def test_a_script_never_does(self):
        self.assertEqual(self.start_asks(env={'CCD_SKIP': ''}), [False])

    def test_an_agent_at_a_terminal_it_made_never_does(self):  # script or tmux: a terminal, but not him (12 Dec 2026)
        self.assertEqual(self.start_asks(agent=True), [False])

    def test_a_move_never_does(self):
        asked = []
        with mock.patch.object(ccd, 'accounts', side_effect=lambda ask=False: asked.append(ask) or accts('team', 'x')), \
             mock.patch.object(ccd, 'ping', side_effect=answers()[1]), mock.patch.object(ccd, 'remember', side_effect=lambda a: a), \
             mock.patch.object(ccd, 'note_pick'):
            ccd.room_elsewhere('team')
        self.assertEqual(asked, [False])


def refusing(**how):
    """A stand-in for ping where some accounts refuse: 'revoked', or 'off' (Claude Code off for its organisation)."""
    asked, ok = answers()

    def ping(a):
        if how.get(a['key']) == 'revoked':
            asked.append(a['key'])
            a.update(error=ccd.REVOKED, asked_at=time.time())
            return a
        if how.get(a['key']) == 'off':
            asked.append(a['key'])
            a.update(error='its organisation has switched Claude Code off', off=True, org='org-off', asked_at=time.time())
            return a
        return ok(a)
    return asked, ping


class Refusals(Base):
    """12 Dec 2026, his "fix this" (an account whose login stopped working was checked at every start until removed:
    with the cache, that one check was the whole start's wait). A refusal is kept for a day, for that same login."""

    def keep_refusal(self, key, age, token=None, **f):
        d = ccd.read_usage()
        d.setdefault(ccd.REFUSALS, {})[key] = dict(dict(why=ccd.REVOKED, off=False, org=None, at=time.time() - age,
                                                       login=ccd.login_id(token or 'tok-' + key)), **f)
        ccd.write_usage(d)

    def test_a_refused_account_is_not_checked_again_at_the_next_start(self):
        asked, ping = refusing(b='revoked')
        start([], accts(), ping)
        self.assertEqual(sorted(asked), ['a', 'b'])
        del asked[:]
        who, _, later = start([], accts(), ping)
        self.assertEqual(asked, [])  # neither: a's figures and b's refusal both from the cache
        self.assertEqual(who, 'a')
        b = next(x for x in later if x['key'] == 'b')
        self.assertEqual((b['error'], bool(b.get('cached'))), (ccd.REVOKED, True))  # handed to the background check
        # (which asks it once its refusal is REFRESH_AFTER seconds old, like any figure from the cache)

    def test_a_day_later_it_is_checked_again(self):
        self.keep('a', 30)
        self.keep_refusal('b', 25 * H)
        asked, ping = refusing(b='revoked')
        start([], accts(), ping)
        self.assertEqual(asked, ['b'])

    def test_a_new_login_is_checked_at_once(self):  # signed in again: the refusal was for the login before
        self.keep('a', 30)
        self.keep_refusal('b', 60, token='tok-the-old-one')
        asked, ping = answers()
        start([], accts(), ping)
        self.assertEqual(asked, ['b'])

    def test_claude_code_off_keeps_its_organisation(self):  # (the login of that organisation is left out with it)
        self.keep('a', 30)
        self.keep_refusal('b', 60, why='its organisation has switched Claude Code off', off=True, org='org-off')
        got = [dict(x) for x in accts()]
        todo = ccd.cached(got)
        self.assertEqual(todo, [])
        self.assertEqual((got[1].get('off'), got[1].get('org')), (True, 'org-off'))

    def test_an_answer_after_the_refusal_wins_and_an_older_refusal_never_does(self):
        now = time.time()
        ccd.remember([{'key': 'b', 'token': 'tok-b', 'error': ccd.REVOKED, 'asked_at': now - 50}])
        ccd.remember([{'key': 'b', 'token': 'tok-b', 'five': .1, 'week': .2, 'asked_at': now - 40}])
        d = ccd.read_usage()
        self.assertIn('b', d)
        self.assertNotIn(ccd.REFUSALS, d)
        ccd.remember([{'key': 'b', 'token': 'tok-b', 'error': ccd.REVOKED, 'asked_at': now - 45}])  # came back late
        self.assertIn('b', ccd.read_usage())

    def test_a_refused_account_never_comes_back_offline(self):
        ccd.remember([{'key': 'b', 'token': 'tok-b', 'five': .1, 'week': .2, 'asked_at': time.time() - 60}])
        ccd.remember([{'key': 'b', 'token': 'tok-b', 'error': ccd.REVOKED}])
        b = ccd.recall([{'key': 'a', 'error': ccd.NO_ANSWER}, {'key': 'b', 'error': ccd.NO_ANSWER}])[1]
        self.assertNotIn('five', b)

    def test_offline_figures_an_older_ccd_wrote_from_before_a_refusal_never_come_back(self):
        now = time.time()
        d = {'b': dict(five=.1, week=.2, five_reset=0, week_reset=now + H, blocked=False, org='o', at=now - 100),
             ccd.REFUSALS: {'b': dict(why=ccd.REVOKED, off=False, org=None, at=now - 50, login=ccd.login_id('tok-b'))}}
        ccd.write_usage(d)  # (a 1.12 watcher wrote b's figures from a check that began before the refusal)
        b = ccd.recall([{'key': 'a', 'error': ccd.NO_ANSWER}, {'key': 'b', 'error': ccd.NO_ANSWER}])[1]
        self.assertNotIn('five', b)

    def test_removing_the_account_drops_its_refusal(self):
        self.keep_refusal('b', 60)
        ccd.forget('b')
        self.assertNotIn(ccd.REFUSALS, ccd.read_usage())

    def test_the_refusal_is_kept_under_a_name_no_account_can_have(self):  # (older ccds read only account names)
        self.assertIsNone(ccd.re.fullmatch(r'[a-z0-9_-]+', ccd.REFUSALS))

    def test_the_login_itself_is_never_kept(self):
        ccd.remember([{'key': 'b', 'token': TOKEN, 'error': ccd.REVOKED}])
        with open(ccd.USAGE) as f:
            raw = f.read()
        self.assertNotIn(TOKEN, raw)
        self.assertNotIn(TOKEN[13:40], raw)


class HelperSaysNoneOrRefuses(HelperDown):
    """12 Dec 2026, his "fix this": a helper that holds none of the logins said so only by printing nothing, which ccd
    must read as "doesn't know get-many" and ask one account at a time; and a store that refuses this Mac (its link was
    ended) still let ccd use the Keychain's copies."""

    def asked(self, log):
        with open(log) as f:
            return sorted(f.read().split())

    def test_none_said_out_loud_is_not_asked_again_per_account(self):
        prog, log = self.helper('[ "$1" = get-many ] && { echo "a -"; echo "b -"; exit 0; }\nexit 2')
        got, _ = self.run_accounts(prog)
        self.assertEqual(self.asked(log), ['get-many'])
        self.assertEqual([a['key'] for a in got], ['a'])  # the Keychain (its file stand-in) is still asked

    def test_some_and_none(self):
        prog, log = self.helper('[ "$1" = get-many ] && { echo "a %s"; echo "b -"; exit 0; }\nexit 2' % TOKEN)
        got, _ = self.run_accounts(prog)
        self.assertEqual(self.asked(log), ['get-many'])
        self.assertEqual([a['key'] for a in got], ['a'])

    def test_printing_nothing_still_asks_one_account_at_a_time(self):  # a helper that doesn't know get-many
        prog, log = self.helper('[ "$1" = get-many ] && exit 0\nexit 1')
        self.run_accounts(prog)
        self.assertEqual(self.asked(log), ['get', 'get', 'get-many'])

    def test_a_refusal_uses_no_login_from_anywhere(self):
        prog, log = self.helper('[ "$1" = get-many ] && { echo "ccd-token-x: refused this Mac" >&2; exit 77; }\nexit 2')
        got, err = self.run_accounts(prog)
        self.assertEqual(self.asked(log), ['get-many'])  # not eight refusals more
        self.assertEqual(got, [])  # a is in the Keychain (stand-in): not used
        self.assertTrue(ccd.HELPER_REFUSED)
        self.assertIn('refused this Mac; your added accounts are not used on this Mac', err)

    def test_a_refusal_one_account_at_a_time_is_the_same(self):
        prog, log = self.helper('[ "$1" = get ] && { echo "ccd-token-x: refused this Mac" >&2; exit 77; }\nexit 2')
        got, _ = self.run_accounts(prog)
        self.assertEqual(got, [])

    def test_the_next_ask_starts_clean(self):  # the watcher asks again later: a Mac linked again works again
        prog, _ = self.helper('[ "$1" = get-many ] && exit 77\nexit 2')
        self.run_accounts(prog)
        prog, _ = self.helper('[ "$1" = get-many ] && { echo "a %s"; exit 0; }\nexit 2' % TOKEN)
        got, _ = self.run_accounts(prog)
        self.assertFalse(ccd.HELPER_REFUSED)
        self.assertEqual([a['key'] for a in got], ['a'])


class Agents(unittest.TestCase):
    """12 Dec 2026: an agent starting ccd in a terminal it made (script, tmux) was taken for him, so a helper could put
    a fingerprint prompt on his screen that nobody asked for."""

    HIS = ['/bin/zsh', '/usr/bin/login']  # (the walk ends at login: the system runs it)
    AGENT = ['/bin/zsh', '/Users/x/.local/share/claude/versions/2.1.346', '/bin/zsh']

    def agent(self, parents, env=None, clients=None, marks=None):
        """parents: the programs above ccd; clients: in tmux, {client pid: the programs above that client}."""
        clean = {k: v for k, v in os.environ.items() if k not in ccd.AGENT_MARKS + ('TMUX', 'TMUX_PANE')}
        clean.update(env or {})
        up = lambda pid=None: parents if pid is None else clients[pid]
        with mock.patch.object(ccd, 'parents', side_effect=up), mock.patch.dict(os.environ, clean, clear=True), \
             mock.patch.object(ccd, 'tmux_clients', return_value=None if clients is None else list(clients)), \
             mock.patch.object(ccd, 'carries_marks', side_effect=lambda pid: pid in (marks or ())):
            return ccd.by_an_agent()

    def test_his_terminal_is_him(self):
        self.assertFalse(self.agent(self.HIS))

    def test_claude_code_marks_what_it_runs(self):
        self.assertTrue(self.agent(self.HIS, env={'CLAUDECODE': '1'}))

    TM = {'TMUX': '/private/tmp/tmux-501/default,123,0', 'TMUX_PANE': '%3'}
    IN_TMUX = ['/opt/homebrew/bin/tmux']  # a pane's programs hang off the tmux server

    def test_in_tmux_it_is_whoever_is_attached(self):  # review 12 Dec 2026: the marks there are the server's
        self.assertFalse(self.agent(self.IN_TMUX, env=self.TM, clients={7: ['/opt/homebrew/bin/tmux'] + self.HIS}))
        self.assertFalse(self.agent(self.IN_TMUX, env=dict(self.TM, CLAUDECODE='1'),  # a server an agent started
                                    clients={7: ['/opt/homebrew/bin/tmux'] + self.HIS}))
        self.assertTrue(self.agent(self.IN_TMUX, env=self.TM, clients={8: ['/opt/homebrew/bin/tmux'] + self.AGENT}))
        self.assertTrue(self.agent(self.IN_TMUX, env=self.TM, clients={7: ['/opt/homebrew/bin/tmux'] + self.HIS,
                                                                       8: ['/opt/homebrew/bin/tmux'] + self.AGENT}))

    def test_in_tmux_an_agents_terminal_with_no_agent_above_it_shows_its_marks(self):  # (started in the background)
        self.assertTrue(self.agent(self.IN_TMUX, env=self.TM, clients={9: ['/opt/homebrew/bin/tmux']}, marks={9}))

    def test_a_programs_marks_are_read_from_the_system(self):  # (macOS hides the environment of its own programs,
        nap = [sys.executable, '-c', 'import time; time.sleep(5)']  # /bin/sleep's say; tmux's and Python's it shows)
        p = ccd.subprocess.Popen(nap, env={'CLAUDECODE': '1', 'PATH': '/bin'})
        q = ccd.subprocess.Popen(nap, env={'PATH': '/bin', 'NOT_A_MARK': 'CLAUDECODE=1'})
        try:
            self.assertEqual((ccd.carries_marks(p.pid), ccd.carries_marks(q.pid)), (True, False))
        finally:
            p.kill(), q.kill(), p.wait(), q.wait()

    def test_a_tmux_session_nobody_is_attached_to_has_nobody_to_ask(self):  # an agent's `tmux new -d`, send-keys
        self.assertTrue(self.agent(self.IN_TMUX, env=self.TM, clients={}))

    def test_when_tmux_cant_say_the_marks_and_parents_decide(self):
        self.assertFalse(self.agent(self.IN_TMUX, env=self.TM))
        self.assertTrue(self.agent(self.IN_TMUX, env=dict(self.TM, CLAUDECODE='1')))

    def test_an_agent_among_the_programs_that_started_ccd(self):
        self.assertTrue(self.agent(['/usr/bin/script', '/bin/zsh', '/Users/x/.local/share/claude/versions/2.1.346']))
        self.assertTrue(self.agent(['/bin/zsh', '/Users/x/.codex/packages/standalone/current/bin/codex']))
        self.assertTrue(self.agent(['/bin/bash', '/Users/x/.local/bin/agy']))

    def test_the_walk_reads_this_process_family(self):  # two steps up, so a wrong parent field can't pass
        code = ('import importlib.machinery as m, importlib.util as u, sys; l = m.SourceFileLoader("ccd", %r); '
                's = u.spec_from_loader("ccd", l); c = u.module_from_spec(s); l.exec_module(c); '
                'print("\\n".join(c.parents()))' % os.path.realpath(ccd.__file__))
        r = ccd.subprocess.run(['/bin/zsh', '-c', '"$0" -I -c "$1"; true', sys.executable, code],
                               capture_output=True, text=True)
        got = r.stdout.split('\n')
        self.assertEqual(got[0], '/bin/zsh', r.stderr)  # its parent: the shell (`; true` keeps it from exec-ing)
        self.assertEqual(got[1], ccd.parents(os.getpid())[0])  # its grandparent: this test
        self.assertEqual(got[2:4], ccd.parents()[:2])  # and on up, the same programs as from here


if __name__ == '__main__':
    unittest.main()
