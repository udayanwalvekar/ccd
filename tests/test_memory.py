"""ccd remembers each account's last figures (8 Dec 2026). On 7 Dec a Mac restarted and a chat started 25 s later,
before the Wi-Fi was back: no added account answered its check, so ccd put the chat on the one account it never
checks, the Mac's own lapsed Claude Code login, which ran out hours later. Now a start with no internet picks from
the last figures. No network, no real tokens, never starts claude.
Run: python3 -I tests/test_memory.py"""
import json, os, stat, sys, time, unittest
from unittest import mock
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from test_ccd import ccd, run, picked

H = 3600
NOW = time.time()




def online(table):
    """A stand-in for ping with the internet on: each account answers with its figures."""
    def ping(a):
        f, org = table[a['key']]
        if a.get('expired'):
            a.update(five=0.0, week=0.0, five_reset=0, week_reset=0, blocked=False, unchecked=True)
            return a
        a.update(five=f.get('five', 0.0), week=f.get('week', 0.0), five_reset=f.get('five_reset', 0),
                 week_reset=f.get('week_reset', 0), blocked=False, org=org)
        return a
    return ping


def offline(a):
    """ping with no internet: what ccd's real ping does when the request fails (a lapsed login is never asked)."""
    if a.get('expired'):
        a.update(five=0.0, week=0.0, five_reset=0, week_reset=0, blocked=False, unchecked=True)
    else:
        a['error'] = ccd.NO_ANSWER
    return a


class Memory(unittest.TestCase):
    def setUp(self):
        for f in (ccd.USAGE,):
            try:
                os.remove(f)
            except OSError:
                pass
        # His four accounts as on 7 Dec, plus the Mac's own login: lapsed, and the same organisation as the team one.
        self.table = {
            'main': ({}, 'org-team'),
            'second': ({'week': .50, 'week_reset': NOW + 148 * H}, 'org-team'),
            'personal_200': ({'week': .61, 'week_reset': NOW + 93 * H}, 'org-me'),
            'kumar': ({'week': .11, 'week_reset': NOW + 154 * H}, 'org-k'),
            'anshul-g': ({'week': .17, 'week_reset': NOW + 106 * H}, 'org-a'),
        }

    def accts(self):
        return [{'key': k, 'label': k, 'token': 'tok-' + k, 'plan': 100 if k == 'second' else 200,
                 **({'expired': True} if k == 'main' else {})} for k in self.table]

    def start(self, ping):
        with mock.patch.object(ccd, 'login_org', return_value='org-team'), mock.patch.object(ccd, 'note_pick'):
            return run([], self.accts(), ping=ping)

    def test_7_dec_without_memory_the_lapsed_login_was_picked(self):
        call, code, err = self.start(offline)  # nothing remembered yet: what happened on 7 Dec
        self.assertEqual(picked(call), 'main')

    def test_7_dec_with_memory_an_added_account_is_picked_never_the_lapsed_login(self):
        self.start(online(self.table))  # an earlier start, internet on: figures kept
        call, code, err = self.start(offline)
        self.assertNotEqual(picked(call), 'main')
        self.assertIn(picked(call), {'second', 'personal_200', 'kumar', 'anshul-g'})
        self.assertIn('no internet, figures from', err)

    def test_the_file_keeps_figures_never_tokens_and_only_he_can_read_it(self):
        self.start(online(self.table))
        raw = open(ccd.USAGE).read()
        self.assertNotIn('tok-', raw)
        self.assertEqual(stat.S_IMODE(os.stat(ccd.USAGE).st_mode), 0o600)
        d = json.loads(raw)
        self.assertEqual(set(d), {'second', 'personal_200', 'kumar', 'anshul-g'})  # the lapsed login has no figures
        self.assertAlmostEqual(d['personal_200']['week'], .61)

    def recalled(self, now=NOW, **figures):
        ccd.remember([dict({'key': 'k', 'five': 0.0, 'week': 0.0, 'org': 'o'}, **figures)], now=now)
        return ccd.recall([{'key': 'k', 'error': ccd.NO_ANSWER}], now=NOW)[0]

    def test_a_limit_whose_reset_has_passed_counts_as_fresh(self):
        a = self.recalled(NOW - 2 * H, five=.4, week=.6, five_reset=NOW - 60, week_reset=NOW + 10 * H)
        self.assertEqual(a['five'], 0.0)        # its 5 hours reset a minute ago
        self.assertAlmostEqual(a['week'], .6)   # its week has not
        self.assertNotIn('error', a)

    def test_a_full_week_stays_full_when_only_the_5_hours_reset(self):  # review finding 3
        a = self.recalled(NOW - 2 * H, five=.3, week=1.0, blocked=True, five_reset=NOW - 60, week_reset=NOW + 72 * H)
        self.assertTrue(a['blocked'])

    def test_a_full_5_hours_is_free_again_once_they_reset(self):
        a = self.recalled(NOW - 2 * H, five=1.0, week=.4, blocked=True, five_reset=NOW - 60, week_reset=NOW + 72 * H)
        self.assertFalse(a['blocked'])

    def test_a_full_week_is_free_again_once_it_resets(self):
        a = self.recalled(NOW - 2 * H, five=.3, week=1.0, blocked=True, five_reset=NOW + H, week_reset=NOW - 60)
        self.assertFalse(a['blocked'])
        self.assertEqual(a['week'], 0.0)

    def test_figures_over_a_week_old_count_with_every_limit_fresh(self):  # review: a week-old cut-off brought 7 Dec back
        a = self.recalled(NOW - 9 * 24 * H, five=.9, week=.9, blocked=True, five_reset=NOW - 9 * 24 * H + H,
                          week_reset=NOW - 3 * 24 * H)
        self.assertEqual((a['five'], a['week'], a['blocked']), (0.0, 0.0, False))

    def test_with_the_internet_on_an_account_that_did_not_answer_is_left_out(self):  # review finding 2
        ccd.remember([{'key': 'slow', 'five': 0.0, 'week': .1, 'week_reset': NOW + H, 'org': 'o'}], now=NOW - H)
        accts = ccd.recall([{'key': 'fast', 'five': .1, 'week': .2, 'blocked': False},
                            {'key': 'slow', 'error': ccd.NO_ANSWER}], now=NOW)
        self.assertEqual(accts[1].get('error'), ccd.NO_ANSWER)
        self.assertNotIn('five', accts[1])

    def test_an_account_refused_since_is_dropped_from_memory(self):  # review finding 1
        ccd.remember([{'key': 'dead', 'five': .1, 'week': .1}, {'key': 'off', 'five': .1, 'week': .1},
                      {'key': 'flaky', 'five': .1, 'week': .1}], now=NOW - H)
        ccd.remember([{'key': 'dead', 'error': ccd.REVOKED},
                      {'key': 'off', 'error': 'its organisation has switched Claude Code off', 'off': True},
                      {'key': 'flaky', 'error': 'error 529'}])
        d = json.load(open(ccd.USAGE))
        self.assertEqual(set(d) - {ccd.REFUSALS}, {'flaky'})  # a passing server error is not a refusal
        self.assertEqual(set(d[ccd.REFUSALS]), {'dead', 'off'})  # kept apart: a start may skip checking them (1.13.0)

    def test_a_move_never_goes_by_kept_figures(self):  # review finding 4: no internet = no move, as before
        ccd.remember([{'key': 'b', 'five': 0.0, 'week': .1, 'org': 'o'}], now=NOW - 5 * 24 * H)
        accts = [{'key': 'a', 'label': 'a', 'token': 't', 'plan': 200}, {'key': 'b', 'label': 'b', 'token': 't', 'plan': 200}]
        with mock.patch.object(ccd, 'accounts', return_value=accts), mock.patch.object(ccd, 'ping', side_effect=offline):
            self.assertIsNone(ccd.room_elsewhere('a'))

    def test_a_real_refusal_is_never_covered_up(self):
        ccd.remember([{'key': 'k', 'five': .1, 'week': .1, 'org': 'o'}], now=NOW - H)
        a = ccd.recall([{'key': 'k', 'error': 'the token was revoked or has run out'}], now=NOW)[0]
        self.assertNotIn('five', a)

    def test_remembered_figures_are_not_written_back_as_new(self):
        ccd.remember([{'key': 'k', 'five': .1, 'week': .1, 'org': 'o'}], now=NOW - 3 * H)
        a = ccd.recall([{'key': 'k', 'error': ccd.NO_ANSWER}], now=NOW)
        ccd.remember(a, now=NOW)
        self.assertAlmostEqual(json.load(open(ccd.USAGE))['k']['at'], NOW - 3 * H)  # still 3 hours old

    def test_no_internet_and_nothing_remembered_still_starts_the_usual_way(self):
        accts = [{'key': 'k', 'label': 'k', 'token': 't', 'plan': 200}]
        call, code, err = run([], accts, ping=offline)
        self.assertIsNotNone(call)
        self.assertIn('could not check any account', err)

    def test_a_script_with_no_internet_uses_memory_instead_of_giving_up(self):
        self.start(online(self.table))
        with mock.patch.dict(os.environ, {'CCD_SKIP': ''}):
            call, code, err = self.start(offline)
        self.assertIn(picked(call), {'second', 'personal_200', 'kumar', 'anshul-g'})
        self.assertIn('ccd-account=%s' % picked(call), err)

    def test_ccd_remove_forgets_the_figures(self):
        ccd.remember([{'key': 'k', 'five': .1, 'week': .1, 'org': 'o'}, {'key': 'j', 'five': .2, 'week': .2}])
        ccd.forget('k')
        self.assertEqual(set(json.load(open(ccd.USAGE))), {'j'})

    def test_ccd_accounts_says_the_figures_are_old(self):
        ccd.remember([{'key': 'k', 'five': .1, 'week': .3, 'org': 'o'}], now=NOW - 2 * H)
        a = ccd.recall([{'key': 'k', 'label': 'Work', 'plan': 200, 'error': ccd.NO_ANSWER}], now=NOW)
        text = '\n'.join(''.join(p for p, _ in l) for l in ccd.usage_lines(a, 80))
        self.assertIn('no internet: from 2 h ago', text)
        self.assertNotIn('no answer', text)

    def test_a_broken_file_is_ignored(self):
        os.makedirs(ccd.HOME, exist_ok=True)
        open(ccd.USAGE, 'w').write('{not json')
        a = ccd.recall([{'key': 'k', 'error': ccd.NO_ANSWER}])[0]
        self.assertEqual(a['error'], ccd.NO_ANSWER)
        ccd.remember([{'key': 'k', 'five': .1, 'week': .1}])  # and the next answer replaces it
        self.assertIn('k', json.load(open(ccd.USAGE)))


if __name__ == '__main__':
    unittest.main()
