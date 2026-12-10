"""Which account a chat goes to (8 Dec 2026): chats are split, more to an account that resets sooner or has more left;
nearer its reset an account's part is stepped up (48, 24, 12 hours); no account takes every chat."""
import collections, os, random, sys, time, unittest
from unittest import mock
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from test_ccd import ccd

H = 3600


def acct(key, plan=200, week=0.0, five=0.0, resets_in=None, **more):
    a = dict(key=key, label=key, plan=plan, five=five, week=week, blocked=False,
             week_reset=time.time() + resets_in * H if resets_in is not None else 0)
    a.update(more)
    return a


def spread(accts, floor=ccd.START_FLOOR, n=4000):
    """Where n chats go, as each account's part of them."""
    chance = random.Random(7)
    got = collections.Counter(ccd.best(accts, floor, chance)['key'] for _ in range(n))
    return {k: v / n for k, v in got.items()}


class Pick(unittest.TestCase):
    def test_4_dec_figures_ultra_gets_most(self):  # his accounts on 4 Dec: today's rule took Anshul (most room)
        accts = [acct('team', 100, week=.86, resets_in=60.7), acct('ultra', week=.76, resets_in=5.7),
                 acct('kumar', week=.84, resets_in=66.7), acct('anshul', week=.65, five=.11, resets_in=18.7)]
        got = spread(accts)
        self.assertGreater(got['ultra'], 0.7)  # 24% left and 5.7 hours to go: most chats (about 81%), to use it up
        self.assertEqual(max(got, key=got.get), 'ultra')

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
        tie = [acct('x', week=.99, resets_in=1), acct('y', week=.99, resets_in=50)]  # the same left: first in the list
        self.assertEqual({ccd.best(tie)['key'] for _ in range(50)}, {'x'})
        self.assertEqual({ccd.best(tie[::-1])['key'] for _ in range(50)}, {'y'})

    def test_a_week_not_started_counts_as_a_whole_week_away(self):
        fresh, kumar = acct('fresh'), acct('kumar', week=.5, resets_in=150)
        self.assertAlmostEqual(ccd.hours_left(fresh), 168)
        self.assertAlmostEqual(ccd.share(fresh), 100_000 / 168)
        self.assertAlmostEqual(ccd.share(kumar), 50_000 / 150, places=1)
        self.assertEqual(set(spread([fresh, kumar])), {'fresh', 'kumar'})  # both get chats

    def test_8_dec_figures_no_waterfall(self):  # his accounts on 8 Dec: every chat went to Ultra (soonest reset)
        accts = [acct('team', 100, resets_in=137.5), acct('ultra', week=.73, resets_in=82.5),
                 acct('kumar', week=.14, resets_in=143.5), acct('anshul', week=.19, resets_in=95.5)]
        got = spread(accts)
        self.assertEqual(set(got), {'team', 'ultra', 'kumar', 'anshul'})  # every account gets chats
        self.assertLess(max(got.values()), 0.5)  # and none gets most of them
        total = sum(ccd.share(a) for a in accts)
        for a in accts:  # each close to its share: tokens left / hours to its reset
            self.assertAlmostEqual(got[a['key']], ccd.share(a) / total, delta=0.03)

    def test_same_room_sooner_reset_gets_more(self):
        got = spread([acct('soon', week=.3, resets_in=60), acct('late', week=.3, resets_in=150)])
        self.assertAlmostEqual(got['soon'] / got['late'], 150 / 60, delta=0.3)

    def test_same_reset_more_left_gets_more(self):
        got = spread([acct('full', week=.1, resets_in=100), acct('low', week=.9, resets_in=100)])
        self.assertAlmostEqual(got['full'] / got['low'], 9, delta=1.5)

    def test_the_5_hour_limit_is_no_part_of_the_weight(self):  # his call, 8 Dec: only the week counts
        busy, calm = acct('busy', week=.3, five=.6, resets_in=100), acct('calm', week=.3, resets_in=100)
        self.assertAlmostEqual(ccd.share(busy), ccd.share(calm), places=2)  # (two clocks a moment apart)
        got = spread([busy, calm])
        self.assertAlmostEqual(got['busy'], 0.5, delta=0.03)
        full = acct('full', week=.3, five=.99, resets_in=100)  # but one with no 5-hour room left takes no chat
        self.assertEqual(set(spread([full, calm])), {'calm'})

    def test_his_trigger_20_percent_left_6_hours_to_go(self):  # "ideally I wanted that to be used"
        ultra = acct('ultra', week=.8, resets_in=6)
        others = [acct('kumar', week=.1, resets_in=140), acct('anshul', week=.1, resets_in=90), acct('team', 100, resets_in=120)]
        got = spread([ultra] + others)
        self.assertGreater(got['ultra'], 0.9)
        self.assertEqual(set(got), {'ultra', 'kumar', 'anshul', 'team'})  # but never every chat
        ultra['week'] = .985  # used up (under 2,000 left): the others share the chats
        self.assertEqual(set(spread([ultra] + others)), {'kumar', 'anshul', 'team'})

    def test_steps_at_48_24_and_12_hours(self):  # his words: "48 hours left ... one logic. 24 ... more. 12 ... even more"
        now = time.time()
        part = lambda hours: ccd.share(acct('a', week=.5, week_reset=now + hours * H), now) * hours / 50_000  # the step alone
        for hours, times in ((100, 1), (48.1, 1), (47.9, 2), (24.1, 2), (23.9, 4), (12.1, 4), (11.9, 8), (2, 8)):
            self.assertAlmostEqual(part(hours), times, places=6, msg=hours)
        self.assertAlmostEqual(ccd.share(acct('fresh', week=.5)), 50_000 / 168)  # a week not started: no step

    def test_two_accounts_in_their_last_day_both_get_chats(self):  # his case: neither takes everything
        a, b = acct('a', week=.5, resets_in=20), acct('b', week=.5, resets_in=15)
        got = spread([a, b, acct('far', week=.5, resets_in=150)])
        self.assertGreater(got['a'], 0.3)
        self.assertGreater(got['b'], got['a'])  # the sooner reset gets more
        self.assertAlmostEqual(got['b'] / got['a'], 20 / 15, delta=0.2)
        self.assertLess(got['far'], 0.1)

    def test_nearer_its_reset_the_chance_grows(self):
        other = acct('other', week=.5, resets_in=120)
        at = lambda hours: spread([acct('near', week=.5, resets_in=hours), other])['near']
        self.assertLess(at(100), at(60))
        self.assertLess(at(60), at(30))
        self.assertLess(at(30), at(10))
        self.assertAlmostEqual(at(60), 120 / (120 + 60), delta=0.03)
        self.assertAlmostEqual(at(30), 2 * 120 / (2 * 120 + 30), delta=0.03)
        self.assertLess(at(10), 1.0)

    def test_a_reset_time_just_passed_counts_as_an_hour(self):
        self.assertEqual(ccd.hours_left(acct('a', resets_in=-0.2)), 1.0)
        self.assertEqual(ccd.hours_left(acct('a', resets_in=0.2)), 1.0)

    def test_the_marked_row_does_not_jump_about(self):  # the list is drawn many times: the likeliest one, each time
        accts = [acct('team', 100, resets_in=137.5), acct('ultra', week=.73, resets_in=82.5),
                 acct('kumar', week=.14, resets_in=143.5), acct('anshul', week=.19, resets_in=95.5)]
        self.assertEqual({ccd.marked(accts)['key'] for _ in range(200)}, {'anshul'})
        self.assertEqual({ccd.marked(accts[::-1])['key'] for _ in range(200)}, {'anshul'})

    def test_an_exact_tie_does_not_jump_either(self):
        at = time.time() + 100 * H
        accts = [acct('a', week=.3, week_reset=at), acct('b', week=.3, week_reset=at)]
        self.assertEqual(len({ccd.marked(accts)['key'] for _ in range(5000)}), 1)

    def test_an_account_listed_twice_gets_its_chats_once(self):  # the keychain login is often an added token too
        twin = dict(week=.5, resets_in=100, org='org-1')
        accts = [acct('main', **twin), acct('added', **twin), acct('other', week=.5, resets_in=100, org='org-2')]
        got = spread(accts)
        self.assertAlmostEqual(got['other'], 0.5, delta=0.03)
        self.assertEqual(set(got), {'main', 'other'})
        team = [acct('me', week=.5, resets_in=100, org='team'), acct('mate', week=.2, resets_in=100, org='team')]
        self.assertEqual(set(spread(team)), {'me', 'mate'})  # one organisation, different figures: two accounts
        idle = [acct('me', resets_in=100, org='team'), acct('mate', resets_in=130, org='team')]
        self.assertEqual(set(spread(idle)), {'me', 'mate'})  # the same figures but each their own week: two accounts

    def test_a_carried_chat_is_split_too_but_never_onto_a_low_account(self):
        accts = [acct('low', week=.96, resets_in=100), acct('x', week=.2, resets_in=100),
                 acct('y', week=.2, resets_in=120)]
        self.assertEqual(set(spread(accts, ccd.MOVE_FLOOR)), {'x', 'y'})
        self.assertEqual(set(spread(accts)), {'low', 'x', 'y'})

    def test_same_reset_more_tokens_gets_more_and_is_the_marked_row(self):
        at = time.time() + 30 * H  # the same reset time, to the second
        accts = [acct('a', week=.5, week_reset=at), acct('b', week=.2, week_reset=at)]
        self.assertEqual(ccd.marked(accts)['key'], 'b')
        self.assertEqual(ccd.marked(accts[::-1])['key'], 'b')  # in either order
        got = spread(accts)
        self.assertAlmostEqual(got['b'] / got['a'], 80 / 50, delta=0.15)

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


class Primary(unittest.TestCase):
    """`ccd primary <name>` (10 Dec 2026): that account gets ten times its part of the chats, on top of its steps."""
    def setUp(self):
        self.first = mock.patch.object(ccd, 'primary', return_value=None)
        self.set = self.first.start()
        self.addCleanup(self.first.stop)

    def test_none_set_changes_nothing(self):
        a, b = acct('a', week=.5, resets_in=100), acct('b', week=.2, resets_in=60)
        now = time.time()
        self.assertEqual(ccd.share(a, now), ccd.share(a, now, first=False))
        got = spread([a, b])
        self.assertAlmostEqual(got['a'], ccd.share(a) / (ccd.share(a) + ccd.share(b)), delta=0.03)

    def test_the_primary_gets_ten_times_its_part(self):
        self.set.return_value = 'b'
        got = spread([acct('a', week=.3, resets_in=90), acct('b', week=.3, resets_in=90)])
        self.assertAlmostEqual(got['b'], 10 / 11, delta=0.02)  # the same figures: 10 to 1
        self.assertEqual(ccd.marked([acct('a', week=.3, resets_in=90), acct('b', week=.3, resets_in=90)])['key'], 'b')

    def test_mid_week_his_own_account_takes_most_chats(self):
        accts = [acct('team', 100, week=.5, resets_in=138), acct('ultra', week=.4, resets_in=80),
                 acct('kumar', week=.14, resets_in=144), acct('anshul', week=.2, resets_in=96)]
        before = spread(accts)['ultra']
        self.set.return_value = 'ultra'
        after = spread(accts)['ultra']
        self.assertLess(before, 0.4)
        self.assertGreater(after, 0.75)

    def test_an_account_in_its_last_hours_with_more_left_per_hour_still_gets_its_share(self):
        self.set.return_value = 'ultra'
        got = spread([acct('ultra', week=.4, resets_in=80), acct('friend', week=.8, resets_in=10)])
        self.assertGreater(got['friend'], 0.5)  # 2,000 an hour x8 against 750 an hour x10

    def test_a_full_primary_is_passed_over(self):
        self.set.return_value = 'ultra'
        accts = [acct('ultra', week=.99, resets_in=80), acct('other', week=.5, resets_in=100)]
        self.assertEqual(spread(accts), {'other': 1.0})
        self.assertEqual(ccd.best(accts, ccd.MOVE_FLOOR, random.Random(1))['key'], 'other')

    def test_a_moved_chat_leans_to_the_primary_too(self):
        self.set.return_value = 'b'
        got = spread([acct('a', week=.3, resets_in=90), acct('b', week=.3, resets_in=90)], ccd.MOVE_FLOOR)
        self.assertAlmostEqual(got['b'], 10 / 11, delta=0.02)

    def test_the_login_twin_of_the_primary_keeps_its_part(self):
        # the keychain login is the same account as the added one set as primary: listed once, still the primary
        login = acct('main', week=.3, resets_in=90, org='o1')
        added = acct('mine', week=.3, resets_in=90, org='o1')
        other = acct('other', week=.3, resets_in=90, org='o2')
        self.set.return_value = 'mine'
        got = spread([login, added, other])
        self.assertAlmostEqual(got.get('main', 0) + got.get('mine', 0), 10 / 11, delta=0.02)
        self.set.return_value = 'main'
        got = spread([login, added, other])
        self.assertAlmostEqual(got.get('main', 0) + got.get('mine', 0), 10 / 11, delta=0.02)

    def test_an_expired_login_set_as_primary_hands_it_to_its_twin(self):
        # `ccd primary login`, and the login has expired: settle() drops it for the added account of its
        # organisation, which keeps the x10 (and the "primary" tag)
        login = dict(key='main', label='L', plan=200, five=0.0, week=0.0, blocked=False, unchecked=True)
        work, other = acct('work', week=.3, resets_in=90, org='o1'), acct('other', week=.3, resets_in=90, org='o2')
        self.set.return_value = 'main'
        with mock.patch.object(ccd, 'login_org', return_value='o1'):
            ok = ccd.settle([login, work, other])
        self.assertEqual([a['key'] for a in ok], ['work', 'other'])
        self.assertAlmostEqual(spread(ok)['work'], 10 / 11, delta=0.02)
        self.assertIn('primary', ''.join(p for l in ccd.frame(ccd.rows(ok), 0, 100, 30) for p, _ in l
                                         if 'work' in ''.join(q for q, _ in l)))

    def test_the_lists_say_primary_on_its_row_only(self):
        login = acct('main', week=.3, resets_in=90, org='o1', label='Your Claude Code login ($200)')
        accts = [login, acct('mine', week=.3, resets_in=90, org='o1', label='Mine ($200)'),
                 acct('other', week=.3, resets_in=90, org='o2', label='Other ($200)')]
        self.set.return_value = 'mine'
        rws = ccd.rows(accts)
        self.assertEqual([r['label'] for r in rws], ['Mine ($200)', 'Other ($200)'])  # the login shown once
        text = lambda lines: [''.join(p for p, _ in l) for l in lines]
        ccdm = text(ccd.frame(rws, 0, 100, 30))
        self.assertEqual([l for l in ccdm if 'primary' in l], [l for l in ccdm if 'Mine ($200)' in l])
        listed = text(ccd.usage_lines(accts, 100))
        self.assertEqual(len([l for l in listed if 'primary' in l]), 1)
        self.assertIn('Mine ($200)   primary', '\n'.join(listed))
        self.assertNotIn('primary', '\n'.join(text(ccd.frame(rws, 0, 100, 30, 'cx'))))  # Codex lists: no primary
        self.set.return_value = None
        self.assertNotIn('primary', '\n'.join(text(ccd.frame(rws, 0, 100, 30))))


if __name__ == '__main__':
    unittest.main()
