"""ccd 1.11.0 (12 Dec 2026, his ask: "Nitro should be much faster in giving us an answer. Why don't we do caching of
usage data to have faster responses?"). A plain start uses each account's figures from a check under FRESH seconds
old instead of checking it again; a login helper whose server can't answer (get-many exit 75) is not asked again one
account at a time."""
import io, os, sys, tempfile, time, unittest
from contextlib import redirect_stderr
from unittest import mock

sys.path.insert(0, os.path.dirname(__file__))
from test_ccd import ccd, run, picked, FakeMenu  # noqa: E402  (test_ccd sets up the throwaway home)

TOKEN = 'sk-ant-oat01-' + 'Ab3_-' * 20


def accts():
    return [{'key': k, 'label': k, 'token': 'tok-' + k, 'plan': 200} for k in ('a', 'b')]


class UsageCache(unittest.TestCase):
    def setUp(self):
        self.was, ccd.FRESH = ccd.FRESH, 120
        try:
            os.remove(ccd.USAGE)
        except OSError:
            pass

    def tearDown(self):
        ccd.FRESH = self.was

    def keep(self, key, at, **f):
        d = ccd.read_usage()
        d[key] = dict(dict(five=0.1, week=0.2, five_reset=0, week_reset=time.time() + 50 * 3600, blocked=False,
                           org='o'), at=at, **f)
        ccd.write_usage(d)

    def counting(self):
        asked = []

        def ping(a):
            asked.append(a['key'])
            a.update(five=0.0, week=0.5, five_reset=0, week_reset=time.time() + 100 * 3600, blocked=False, org='o')
            return a
        return asked, ping

    def test_fresh_figures_are_used_and_nothing_is_checked(self):
        now = time.time()
        self.keep('a', now - 30)
        self.keep('b', now - 30)
        asked, ping = self.counting()
        call, _, _ = run([], accts(), ping=ping)
        self.assertEqual(asked, [])
        self.assertIn(picked(call), {'a', 'b'})

    def test_only_figures_older_than_fresh_are_checked_again(self):
        now = time.time()
        self.keep('a', now - 30)
        self.keep('b', now - 121)
        asked, ping = self.counting()
        run([], accts(), ping=ping)
        self.assertEqual(asked, ['b'])

    def test_with_nothing_kept_every_account_is_checked_as_before(self):
        asked, ping = self.counting()
        run([], accts(), ping=ping)
        self.assertEqual(sorted(asked), ['a', 'b'])

    def test_figures_from_the_cache_are_never_kept_again_as_new(self):
        at = time.time() - 100
        self.keep('a', at)
        self.keep('b', at)
        run([], accts(), ping=self.counting()[1])
        d = ccd.read_usage()
        self.assertEqual((d['a']['at'], d['b']['at']), (at, at))  # else they would never grow old

    def test_an_account_full_in_the_cache_is_passed_over(self):
        now = time.time()
        self.keep('a', now - 10, five=1.0, blocked=True)
        self.keep('b', now - 10)
        call, _, _ = run([], accts(), ping=self.counting()[1])
        self.assertEqual(picked(call), 'b')

    def test_ccdm_always_checks(self):
        now = time.time()
        self.keep('a', now - 10)
        self.keep('b', now - 10)
        asked, ping = self.counting()
        run(['--pick'], accts(), FakeMenu(lambda rws: rws[0]), ping=ping)
        self.assertEqual(sorted(asked), ['a', 'b'])

    def test_an_expired_login_is_never_taken_from_the_cache(self):
        a = {'key': 'main', 'label': 'L', 'token': 'x', 'plan': 200, 'expired': True}
        self.keep('main', time.time() - 10)
        self.assertEqual(ccd.cached([a]), [a])
        self.assertNotIn('cached', a)

    def test_figures_from_the_future_or_broken_are_not_used(self):
        self.keep('a', time.time() + 60)
        d = ccd.read_usage()
        d['b'] = {'at': 'soon', 'five': 0.1}
        ccd.write_usage(d)
        self.assertEqual([x['key'] for x in ccd.cached(accts())], ['a', 'b'])

    def test_the_background_check_after_a_start_keeps_new_figures(self):
        at = time.time() - 60
        self.keep('a', at)
        acct = dict(accts()[0], cached=at, five=0.1, week=0.2)
        asked, ping = self.counting()
        with mock.patch.object(ccd, 'ping', side_effect=ping):
            ccd.refresh_later([acct, dict(accts()[1])])  # b came from a check, not the cache: not checked again
            for _ in range(300):
                if ccd.read_usage()['a']['at'] > at:
                    break
                time.sleep(0.01)
        self.assertGreater(ccd.read_usage()['a']['at'], at)
        self.assertEqual(asked, ['a'])
        self.assertEqual((acct['cached'], acct['five']), (at, 0.1))  # the start's own account: copied, never changed


class HelperDown(unittest.TestCase):
    """get-many exit 75: the helper's server can't answer right now. Before 1.11.0 ccd then asked it once per account,
    each ask waiting on the same server again: a chat start took 20 s with Nitro unreachable (12 Dec 2026)."""

    def test_no_per_account_asks_the_keychain_answers_and_a_missing_login_is_noted(self):
        d = tempfile.mkdtemp(prefix='ccd-helper-down-')
        prog, log = os.path.join(d, 'ccd-token-x'), os.path.join(d, 'asked')
        with open(prog, 'w') as f:
            f.write('#!/bin/sh\necho "$1" >> "%s"\n'
                    '[ "$1" = get-many ] && { echo "ccd-token-x: the server did not answer" >&2; exit 75; }\nexit 2\n' % log)
        os.chmod(prog, 0o755)
        err = io.StringIO()
        with mock.patch.object(ccd, 'helper', return_value=prog), \
             mock.patch.object(ccd, 'added', return_value=[('a', 'A', 200), ('b', 'B', 200)]), \
             mock.patch.object(ccd, 'login', return_value=None), \
             mock.patch.object(ccd, 'file_store', return_value=True), \
             mock.patch.object(ccd, 'read_tokens', return_value={'a': TOKEN}), redirect_stderr(err):
            ccd.SAID.clear() if hasattr(ccd, 'SAID') else None
            got = ccd.accounts()
        with open(log) as f:
            self.assertEqual(f.read().split(), ['get-many'])  # never `get a`, `get b`
        self.assertEqual([a['key'] for a in got], ['a'])  # a from the Keychain (here its file stand-in)
        self.assertTrue(ccd.LOGINS_MISSING)
        self.assertIn('the server did not answer; using the Keychain', err.getvalue())

    def test_any_other_failure_still_asks_one_account_at_a_time(self):
        d = tempfile.mkdtemp(prefix='ccd-helper-old-')
        prog, log = os.path.join(d, 'ccd-token-x'), os.path.join(d, 'asked')
        with open(prog, 'w') as f:
            f.write('#!/bin/sh\necho "$1" >> "%s"\n[ "$1" = get-many ] && exit 2\n'
                    '[ "$1" = get ] && { echo "%s"; exit 0; }\nexit 2\n' % (log, TOKEN))
        os.chmod(prog, 0o755)
        with mock.patch.object(ccd, 'helper', return_value=prog), \
             mock.patch.object(ccd, 'added', return_value=[('a', 'A', 200), ('b', 'B', 200)]), \
             mock.patch.object(ccd, 'login', return_value=None):
            got = ccd.accounts()
        with open(log) as f:
            self.assertEqual(sorted(f.read().split()), ['get', 'get', 'get-many'])
        self.assertEqual(sorted(a['key'] for a in got), ['a', 'b'])
        self.assertFalse(ccd.LOGINS_MISSING)


if __name__ == '__main__':
    unittest.main()
