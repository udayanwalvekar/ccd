"""Which account a chat goes to (5 Dec 2026): the week that resets soonest first, so no room goes to waste."""
import os, sys, time, unittest
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from test_ccd import ccd

H = 3600


def acct(key, plan=200, week=0.0, five=0.0, resets_in=None, **more):
    a = dict(key=key, label=key, plan=plan, five=five, week=week, blocked=False,
             week_reset=time.time() + resets_in * H if resets_in is not None else 0)
    a.update(more)
    return a


class Pick(unittest.TestCase):
    def test_4_dec_figures_ultra_first(self):  # his accounts on 4 Dec: today's rule took Anshul (most room)
        accts = [acct('team', 100, week=.86, resets_in=60.7), acct('ultra', week=.76, resets_in=5.7),
                 acct('kumar', week=.84, resets_in=66.7), acct('anshul', week=.65, five=.11, resets_in=18.7)]
        self.assertEqual(ccd.best(accts)['key'], 'ultra')

    def test_tokens_left_counts_a_100_plan_as_half(self):
        self.assertEqual(ccd.tokens_left(acct('a', 200, week=.76)), 24_000)
        self.assertEqual(ccd.tokens_left(acct('t', 100, week=.86)), 7_000)
        self.assertEqual(ccd.tokens_left(acct('a', 200, week=.2, five=.9)), 10_000)  # the tighter limit counts

    def test_under_2000_left_is_passed_over(self):
        accts = [acct('nearly', week=.985, resets_in=0.02), acct('other', week=.3, resets_in=40)]
        self.assertEqual(ccd.best(accts)['key'], 'other')

    def test_if_every_account_is_under_2000_the_one_with_most_left(self):
        accts = [acct('a', week=.995, resets_in=1), acct('b', week=.985, resets_in=50)]
        self.assertEqual(ccd.best(accts)['key'], 'b')

    def test_a_week_not_started_waits_its_turn(self):
        accts = [acct('fresh'), acct('kumar', week=.5, resets_in=150)]
        self.assertEqual(ccd.best(accts)['key'], 'kumar')

    def test_same_reset_more_tokens_wins(self):
        at = time.time() + 30 * H  # the same reset time, to the second
        accts = [acct('a', week=.5, week_reset=at), acct('b', week=.2, week_reset=at)]
        self.assertEqual(ccd.best(accts)['key'], 'b')
        self.assertEqual(ccd.best(accts[::-1])['key'], 'b')  # in either order

    def test_the_codex_list_still_marks_most_room(self):
        rws = [acct('x', week=.9, resets_in=1), acct('y', week=.1, resets_in=100)]
        self.assertEqual(ccd.marked(rws)['key'], 'x')
        self.assertEqual(ccd.marked(rws, 'cx')['key'], 'y')
        text = lambda who: '\n'.join(''.join(p for p, _ in l) for l in ccd.frame(rws, 0, 80, 30, who))
        self.assertIn("ccd's pick", text('ccd'))
        self.assertIn('most room', text('cx'))
        self.assertNotIn("ccd's pick", text('cx'))

    def test_ccdr_list_marks_only_where_the_chat_may_go(self):
        rws = [acct('stopped', week=.5, resets_in=1), acct('other', week=.2, resets_in=50)]
        self.assertEqual(ccd.marked(rws)['key'], 'stopped')
        self.assertEqual(ccd.marked(rws, only={'other'})['key'], 'other')
        self.assertEqual(ccd.marked(rws, 'cx', only={'stopped'})['key'], 'stopped')  # cxr too: within what it may use
        self.assertEqual(ccd.marked(rws, only={'gone'})['key'], 'stopped')  # nothing listed matches: as before
        text = '\n'.join(''.join(p for p, _ in l) for l in ccd.frame(rws, 1, 80, 30, 'ccd', {'other'}))
        self.assertIn("other   ccd's pick", text)

    def test_a_carried_chat_needs_5000_and_never_goes_nowhere_unchecked(self):
        three = acct('three', week=.97, resets_in=3)
        self.assertEqual(ccd.best([three, acct('big', week=.3, resets_in=40)], ccd.MOVE_FLOOR)['key'], 'big')
        self.assertEqual(ccd.best([three], ccd.START_FLOOR)['key'], 'three')  # a new chat may start there
        self.assertIsNone(ccd.best([three], ccd.MOVE_FLOOR))
        login = dict(key='main', label='L', plan=200, five=0.0, week=0.0, blocked=False, unchecked=True)
        self.assertIsNone(ccd.best([login], ccd.MOVE_FLOOR))
        self.assertEqual(ccd.best([login])['key'], 'main')  # a new chat, nothing else: it may start there
        self.assertEqual(ccd.best([login, acct('low', week=.999, resets_in=9)])['key'], 'low')


if __name__ == '__main__':
    unittest.main()
