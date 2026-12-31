"""Light moves (13 Dec 2026): a big chat carries on as a fresh chat that reads a short start page, with the whole
earlier chat saved beside it for searching. Run: python3 -m unittest discover tests"""
import functools, io, json, os, shutil, signal, stat, tempfile, unittest
from contextlib import redirect_stderr
from importlib.machinery import SourceFileLoader
from importlib.util import module_from_spec, spec_from_loader
from unittest import mock

_loader = SourceFileLoader('ccd_light', os.path.join(os.path.dirname(__file__), '..', 'ccd'))
ccd = module_from_spec(spec_from_loader('ccd_light', _loader))
_loader.exec_module(ccd)
compact = functools.partial(json.dumps, separators=(',', ':'))  # chat files are written compact


def read(path):
    with open(path) as f:
        return f.read()


def line(kind, content, when='2026-12-10T08:00:00Z', usage=None, **extra):
    d = {'parentUuid': None, 'isSidechain': False, 'type': kind, 'message': {'role': kind, 'content': content},
         'timestamp': when, 'cwd': '/work/studio', 'sessionId': 's'}
    if usage:
        d['message']['usage'] = usage
    d.update(extra)
    return compact(d)


HUMAN = {'origin': {'kind': 'human'}, 'promptSource': 'typed'}
BIG = {'input_tokens': 5, 'cache_read_input_tokens': 400000, 'cache_creation_input_tokens': 2000, 'output_tokens': 50}
SMALL = {'input_tokens': 5, 'cache_read_input_tokens': 40000, 'cache_creation_input_tokens': 200, 'output_tokens': 50}


def a_chat(usage=BIG, first=None):
    rows = [
        compact({'type': 'ai-title', 'aiTitle': 'Studio booking page', 'sessionId': 's'}),
        compact({'type': 'api-request-blob', 'sessionId': 's', 'body': 'x' * 5000}),
    ]
    if first:
        rows.append(line('user', first, **HUMAN))
    rows += [
        line('user', 'Book the 4th floor studio for Friday', **HUMAN),
        line('assistant', [{'type': 'thinking', 'thinking': 'SECRET THOUGHT'},
                           {'type': 'text', 'text': 'Looking at the calendar.'},
                           {'type': 'tool_use', 'id': 't1', 'name': 'Bash', 'input': {'command': 'ls /work/studio'}}],
             usage=usage),
        line('user', [{'type': 'tool_result', 'tool_use_id': 't1', 'content': 'a.txt\n' + 'y' * 5000}]),
        line('assistant', [{'type': 'tool_use', 'id': 't2', 'name': 'Edit',
                            'input': {'file_path': '/work/studio/page.tsx', 'old_string': 'a', 'new_string': 'b'}},
                           {'type': 'tool_use', 'id': 't3', 'name': 'TodoWrite',
                            'input': {'todos': [{'content': 'Fix the title', 'status': 'in_progress'}]}}], usage=usage),
        line('user', [{'type': 'tool_result', 'tool_use_id': 't2', 'content': 'ok'}]),
        line('user', 'This session is being continued. Summary: the studio page uses cal.com as reference.',
             isCompactSummary=True),
        line('user', '<task-notification>render finished</task-notification>', origin={'kind': 'task-notification'}),
        line('user', 'Base directory for this skill: huge skill body', isMeta=True),
        line('assistant', [{'type': 'text', 'text': 'HELPER ONLY'}], isSidechain=True),
        compact({'parentUuid': None, 'isSidechain': False, 'type': 'attachment', 'timestamp': '2026-12-10T08:30:00Z',
                 'attachment': {'type': 'queued_command', 'prompt': 'Also make Friday recurring', 'commandMode': 'prompt',
                                'origin': {'kind': 'human'}}}),
        compact({'parentUuid': None, 'isSidechain': False, 'type': 'attachment', 'timestamp': '2026-12-10T08:31:00Z',
                 'attachment': {'type': 'queued_command', 'prompt': '<task-notification>QUEUED BOT</task-notification>',
                                'commandMode': 'prompt', 'origin': {'kind': 'task-notification'}}}),
        line('user', '(ccd moved this chat from team to Ultra at 08:40, because the first reached its usage limit.) '
                     'Carry on from where you stopped.', **HUMAN),
        line('user', 'Why is the title not editable?', when='2026-12-10T09:00:00Z', **HUMAN),
        line('assistant', [{'type': 'text', 'text': 'The pencil was hidden; fixed it.'}], usage=usage,
             when='2026-12-10T09:01:00Z'),
    ]
    return '\n'.join(rows) + '\n'


class LightMovesCase(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, self.dir, True)
        p = mock.patch.object(ccd, 'OLD_CHATS', os.path.join(self.dir, 'old-chats'))
        p.start()
        self.addCleanup(p.stop)
        self.on = mock.patch.object(ccd, 'settings', return_value={})
        self.on.start()
        self.addCleanup(self.on.stop)
        os.environ.pop('CCD_FULL_MOVE', None)
        os.environ.pop('CCD_DRY_RUN', None)

    def write(self, sid='chat-1', text=None):
        path = os.path.join(self.dir, sid + '.jsonl')
        with open(path, 'w') as f:
            f.write(text if text is not None else a_chat())
        return path


class LightMoves(LightMovesCase):
    def test_the_whole_chat_is_saved_as_plain_words_without_thinking_or_helpers(self):
        record, start, title = ccd.save_old_chat('chat-1', self.write())
        rec = read(record)
        self.assertEqual(title, 'Studio booking page')
        for words in ('Book the 4th floor studio for Friday', 'Looking at the calendar.', '→ Bash: ls /work/studio',
                      'a.txt', '→ Edit: /work/studio/page.tsx', 'uses cal.com as reference', 'render finished',
                      'Why is the title not editable?', 'The pencil was hidden'):
            self.assertIn(words, rec)
        for never in ('SECRET THOUGHT', 'HELPER ONLY', 'huge skill body', 'xxxxx'):
            self.assertNotIn(never, rec)
        self.assertIn('characters left out', rec)  # a long command output is cut, not dropped
        self.assertLess(rec.count('y'), 2000)

    def test_both_files_are_his_alone(self):
        record, start, _ = ccd.save_old_chat('chat-1', self.write())
        for p in (record, start):
            self.assertEqual(stat.S_IMODE(os.stat(p).st_mode), 0o600)
        self.assertEqual(stat.S_IMODE(os.stat(ccd.OLD_CHATS).st_mode), 0o700)

    def test_the_start_page_has_the_rule_his_words_the_tasks_the_files_and_the_end(self):
        record, start, _ = ccd.save_old_chat('chat-1', self.write())
        page = read(start)
        self.assertIn(record, page)
        self.assertIn('## When to look in the earlier chat', page)
        self.assertIn('Search it with grep', page)
        his = page.split('## His messages, in order, word for word')[1].split('\n## ')[0]
        self.assertIn('Book the 4th floor studio for Friday', his)
        self.assertIn('Why is the title not editable?', his)
        self.assertNotIn('render finished', his)  # notes to Claude are not his words
        self.assertIn('Also make Friday recurring', his)  # typed while Claude was working
        self.assertNotIn('QUEUED BOT', page)
        self.assertNotIn('ccd moved this chat', his)  # an older move's note is not his
        self.assertIn('- [in_progress] Fix the title', page)
        self.assertIn('- /work/studio/page.tsx', page)
        self.assertIn('uses cal.com as reference', page)  # the last summary
        self.assertIn('The pencil was hidden; fixed it.', page.split('## The end of that chat, word for word')[1])
        self.assertIn('402,005 tokens', page)
        self.assertLessEqual(len(page), ccd.START_CAP)

    def test_a_long_chat_keeps_its_start_page_short(self):
        filler = '\n'.join(line('assistant', [{'type': 'text', 'text': 'step %d ' % i + 'z' * 3000}], usage=BIG)
                           for i in range(200))
        _, start, _ = ccd.save_old_chat('chat-1', self.write(text=a_chat() + filler + '\n'))
        page = read(start)
        self.assertLessEqual(len(page), ccd.START_CAP)
        self.assertIn('step 199', page)  # the very end stays
        self.assertNotIn('step 0 ', page)

    def test_a_chat_that_itself_began_fresh_points_back_to_the_older_one_and_keeps_his_earlier_words(self):
        first_record, first_start, _ = ccd.save_old_chat('chat-1', self.write())
        opener = ccd.light_start('chat-1', self.write(), 'limit')
        self.assertIn(first_start, opener)
        second = self.write('chat-2', a_chat(first=opener).replace('Book the 4th floor', 'Now book the 5th floor'))
        record, start, _ = ccd.save_old_chat('chat-2', second)
        page = read(start)
        self.assertIn('  - ' + record, page)
        self.assertIn('  - ' + first_record, page)
        self.assertIn('Book the 4th floor studio for Friday', page)  # his words from the older chat
        self.assertIn('Now book the 5th floor', page)
        self.assertNotIn(ccd.LIGHT_MARK, page.split('## His messages')[1])
        self.assertIn(first_record, read(record))

    def test_a_big_chat_gets_a_fresh_start_message(self):
        msg = ccd.light_start('chat-1', self.write(), 'limit')
        self.assertIn(os.path.join(ccd.OLD_CHATS, 'chat-1.start.md'), msg)
        self.assertIn(os.path.join(ccd.OLD_CHATS, 'chat-1.md'), msg)
        self.assertIn('has ended', msg)
        self.assertIn(ccd.LIGHT_MARK, msg)

    def test_the_message_fits_how_the_chat_was_carried(self):
        path = self.write()
        self.assertIn('wait for me', ccd.light_start('chat-1', path, 'picked'))
        copy = ccd.light_start('chat-1', path, 'limit', copy=True)
        self.assertIn('still open', copy)
        self.assertNotIn('has ended', copy)
        mine = ccd.light_start('chat-1', path, 'limit', extra=['just', 'summarise'])
        self.assertTrue(mine.endswith('Then: just summarise'))
        said = ccd.light_start('chat-1', path, 'limit', said='(ccd moved this chat.) ')
        self.assertTrue(said.startswith('(ccd moved this chat.) ('))

    def test_a_small_chat_is_reopened_whole(self):
        self.assertIsNone(ccd.light_start('chat-1', self.write(text=a_chat(usage=SMALL)), 'limit'))
        self.assertFalse(os.path.exists(ccd.OLD_CHATS))

    def test_light_moves_can_be_switched_off(self):
        path = self.write()
        with mock.patch.object(ccd, 'settings', return_value={'light_moves': False}):
            self.assertIsNone(ccd.light_start('chat-1', path, 'limit'))
        with mock.patch.dict(os.environ, {'CCD_FULL_MOVE': '1'}):
            self.assertIsNone(ccd.light_start('chat-1', path, 'limit'))

    def test_any_fault_while_saving_reopens_the_whole_chat(self):
        with mock.patch.object(ccd, 'save_old_chat', side_effect=OSError('disk full')):
            self.assertIsNone(ccd.light_start('chat-1', self.write(), 'limit'))
        self.assertIsNone(ccd.light_start('chat-1', None, 'limit'))
        self.assertIsNone(ccd.light_start('chat-1', os.path.join(self.dir, 'gone.jsonl'), 'limit'))

    def test_chat_size_is_the_last_request(self):
        self.assertEqual(ccd.chat_tokens(self.write()), 402005)
        self.assertEqual(ccd.chat_tokens(self.write(text='')), 0)

    def test_saved_chats_older_than_a_month_go_but_this_one_stays(self):
        os.makedirs(ccd.OLD_CHATS)
        old = os.path.join(ccd.OLD_CHATS, 'old-1.md')
        open(old, 'w').close()
        os.utime(old, (1, 1))
        record, start, _ = ccd.save_old_chat('chat-1', self.write())
        self.assertFalse(os.path.exists(old))
        self.assertTrue(os.path.exists(record) and os.path.exists(start))

    def test_the_start_page_never_passes_its_cap_and_keeps_the_latest_words(self):
        long_his = '\n'.join(line('user', 'ask %d ' % i + 'h' * 3500, **HUMAN) for i in range(12))
        summary = line('user', 'Summary: ' + 's' * 30000, isCompactSummary=True)
        ending = line('assistant', [{'type': 'text', 'text': 'r' * 60000 + ' THE VERY END'}], usage=BIG)
        _, start, _ = ccd.save_old_chat('chat-1', self.write(text=a_chat() + long_his + '\n' + summary + '\n' + ending + '\n'))
        page = read(start)
        self.assertLessEqual(len(page), ccd.START_CAP)
        self.assertTrue(page.rstrip().endswith('THE VERY END'))
        self.assertIn('## When to look in the earlier chat', page)
        self.assertIn('earlier part cut', page)

    def test_his_own_message_quoting_an_opener_stays_his_and_starts_no_chain(self):
        os.makedirs(ccd.OLD_CHATS)
        quoted = ('(ccd started this chat fresh from chat other, to save usage.) Open %s with the Read tool first'
                  % os.path.join(ccd.OLD_CHATS, 'other.start.md'))
        with open(os.path.join(ccd.OLD_CHATS, 'other.start.md'), 'w') as f:
            f.write('## His messages, in order, word for word\nSOMEONE ELSE\n')
        text = a_chat().replace(line('user', 'Why is the title not editable?', when='2026-12-10T09:00:00Z', **HUMAN),
                                line('user', quoted + ' why did this happen', **HUMAN))
        record, start, _ = ccd.save_old_chat('chat-1', self.write(text=text))
        page = read(start)
        self.assertIn('why did this happen', page.split('## His messages')[1])
        self.assertNotIn('SOMEONE ELSE', page)
        self.assertNotIn('other.md', page.split('## When to look')[0])

    def test_an_old_chat_a_newer_one_still_points_back_to_is_kept(self):
        first_record, first_start, _ = ccd.save_old_chat('chat-1', self.write())
        for p in (first_record, first_start):
            os.utime(p, (1, 1))
        opener = '(ccd started this chat fresh from chat chat-1, to save usage.) Open %s with the Read tool first' % first_start
        ccd.save_old_chat('chat-2', self.write('chat-2', a_chat(first=opener)))
        self.assertTrue(os.path.exists(first_record) and os.path.exists(first_start))
        other = os.path.join(ccd.OLD_CHATS, 'gone.md')
        open(other, 'w').close()
        os.utime(other, (1, 1))
        ccd.save_old_chat('chat-3', self.write('chat-3'))
        self.assertFalse(os.path.exists(other))
        self.assertTrue(os.path.exists(first_record))

    def test_a_fault_leaves_no_half_written_files(self):
        path = self.write()
        with mock.patch.object(ccd, 'chat_tokens', side_effect=[402005, ValueError('bad usage')]):
            self.assertIsNone(ccd.light_start('chat-1', path, 'limit'))
        self.assertEqual([f for f in os.listdir(ccd.OLD_CHATS) if not f.endswith('.md')], [])
        self.assertFalse(os.path.exists(os.path.join(ccd.OLD_CHATS, 'chat-1.md')))
        with mock.patch.object(ccd, 'chat_tokens', side_effect=TypeError('not a dict')):
            self.assertIsNone(ccd.light_start('chat-1', path, 'limit'))

    def test_his_own_flags_after_the_id_reopen_the_whole_chat_so_they_reach_claude(self):
        path = self.write()
        self.assertIsNone(ccd.light_start('chat-1', path, 'limit', extra=['--permission-mode', 'plan']))
        self.assertIsNone(ccd.light_start('chat-1', path, 'limit', extra=['--model', 'opus', 'go on']))
        self.assertFalse(os.path.exists(ccd.OLD_CHATS))

    def test_a_dry_run_saves_nothing(self):
        with mock.patch.dict(os.environ, {'CCD_DRY_RUN': '1'}):
            self.assertIsNone(ccd.light_start('chat-1', self.write(), 'limit'))
        self.assertFalse(os.path.exists(ccd.OLD_CHATS))

    def test_a_helpers_report_is_kept_nearly_whole(self):
        text = a_chat() + line('assistant', [{'type': 'tool_use', 'id': 'h1', 'name': 'Agent',
                                              'input': {'description': 'review'}}], usage=BIG) + '\n' + \
            line('user', [{'type': 'tool_result', 'tool_use_id': 'h1', 'content': 'finding ' * 500}]) + '\n'
        record, _, _ = ccd.save_old_chat('chat-1', self.write(text=text))
        self.assertGreater(read(record).count('finding'), 450)


def goal(condition, **extra):
    return compact({'parentUuid': None, 'isSidechain': False, 'type': 'attachment', 'timestamp': '2026-12-30T09:00:00Z',
                    'attachment': dict({'type': 'goal_status', 'met': False, 'condition': condition}, **extra)}) + '\n'


def goal_chat(opening):
    """A chat whose first message was a /goal, as Claude Code 2.1.358 writes it."""
    said = opening[len('/goal '):]
    command = ('<command-name>/goal</command-name>\n            <command-message>goal</command-message>\n'
               '            <command-args>%s</command-args>' % said)
    return goal(said, sentinel=True) + line('user', command) + '\n' + a_chat().replace('Book the 4th', 'Now book the 5th')


class Goals(LightMovesCase):
    """A fresh start sets the old chat's running /goal again; Claude Code only brings it back with --resume."""
    MOVED = '(ccd moved this chat from Work ($100) to Dash ($200) at 08:40, because the first reached its usage limit.) '

    def start(self, text, sid='chat-1', why='limit', **kw):
        return ccd.light_start(sid, self.write(sid, text), why, **kw)

    def test_a_running_goal_is_set_again_with_the_start_message_after_it(self):
        msg = self.start(a_chat() + goal('all tests pass\nand lint is clean', sentinel=True)
                         + goal('all tests pass\nand lint is clean', reason='lint fails'), said=self.MOVED)
        self.assertTrue(msg.startswith('/goal all tests pass\nand lint is clean\n\n' + self.MOVED + '(' + ccd.LIGHT_MARK))
        self.assertIn('has ended', msg)
        page = read(os.path.join(ccd.OLD_CHATS, 'chat-1.start.md'))
        self.assertIn('> all tests pass\n> and lint is clean', page.split('## The goal')[1].split('\n## ')[0])

    def test_a_goal_that_is_over_is_not_set_again(self):
        for over in ({'met': True, 'reason': 'done'}, {'met': True, 'sentinel': True}, {'failed': True}):
            msg = self.start(a_chat() + goal('all tests pass', sentinel=True) + goal('all tests pass', **over))
            self.assertTrue(msg.startswith('(' + ccd.LIGHT_MARK), over)
            self.assertNotIn('## The goal', read(os.path.join(ccd.OLD_CHATS, 'chat-1.start.md')))

    def test_a_newer_goal_replaces_an_older_one(self):
        msg = self.start(a_chat() + goal('old one') + goal('old one', met=True) + goal('new one', sentinel=True))
        self.assertTrue(msg.startswith('/goal new one\n\n'))

    def test_a_goal_survives_a_second_move_without_growing_and_the_chain_holds(self):
        first = self.start(a_chat() + goal('all tests pass', sentinel=True), said=self.MOVED)
        second = self.start(goal_chat(first), 'chat-2', said=self.MOVED)
        self.assertTrue(second.startswith('/goal all tests pass\n\n' + self.MOVED))
        self.assertEqual(second.count(ccd.LIGHT_MARK), 1)
        page = read(os.path.join(ccd.OLD_CHATS, 'chat-2.start.md'))
        self.assertIn('  - ' + os.path.join(ccd.OLD_CHATS, 'chat-1.md'), page)
        self.assertIn('Book the 4th floor studio for Friday', page)

    def test_a_goal_too_long_to_share_the_message_is_pointed_to_and_kept_across_moves(self):
        long = 'every row is ticked ' * 190 + 'THE END'
        msg = self.start(a_chat() + goal(long, sentinel=True), said=self.MOVED)
        for n in ('chat-2', 'chat-3'):
            self.assertTrue(msg.startswith('/goal ' + ccd.GOAL_ON_PAGE + '\n\n'))
            self.assertLessEqual(len(msg) - len('/goal '), ccd.GOAL_MAX)
            self.assertEqual(ccd.read_chat(self.write('listed', goal_chat(msg).split('{"type":"ai-title"')[0]))['title'], long)
            msg = self.start(goal_chat(msg), n, said=self.MOVED)
            self.assertIn(long, read(os.path.join(ccd.OLD_CHATS, n + '.start.md')))

    def test_a_goal_with_headings_and_empty_lines_comes_back_whole(self):
        his = 'do it\n\n## His messages, in order\n> and\rship it'
        self.assertTrue(self.start(a_chat() + goal(his, sentinel=True)).startswith('/goal ' + his + '\n\n(' + ccd.LIGHT_MARK))

    def test_a_chat_begun_with_a_goal_is_in_the_ccdr_list_under_that_goal(self):
        opening = self.start(a_chat() + goal('all tests pass', sentinel=True), said=self.MOVED)
        limit = line('assistant', [{'type': 'text', 'text': "You've hit your session limit"}], isApiErrorMessage=True,
                     error='rate_limit')
        begun = goal_chat(opening).split('\n' + compact({'type': 'ai-title'})[:-1])[0] + '\n'
        for between in ('', line('assistant', [{'type': 'text', 'text': 'z' * (ccd.TAIL + 1000)}]) + '\n'):
            chat = ccd.read_chat(self.write('chat-2', begun + between + limit + '\n'))
            self.assertEqual((chat['title'], chat['limited']), ('all tests pass', True))

    def test_a_goal_quoted_further_down_the_page_is_not_the_goal(self):
        summary = line('user', 'Summary:\n\n%s\nsomeone else\'s goal\n\nmore' % ccd.GOAL_HEAD, isCompactSummary=True)
        self.assertTrue(self.start(a_chat() + summary + '\n').startswith('(' + ccd.LIGHT_MARK))

    def test_a_goal_page_that_is_gone_reopens_the_whole_chat(self):
        msg = self.start(a_chat() + goal('g ' * 1900 + 'end', sentinel=True))
        os.unlink(os.path.join(ccd.OLD_CHATS, 'chat-1.start.md'))
        self.assertIsNone(self.start(goal_chat(msg), 'chat-2'))

    def test_a_chat_he_only_looks_at_waits_and_says_its_goal_is_not_running(self):
        msg = self.start(a_chat() + goal('all tests pass', sentinel=True), why='picked')
        self.assertFalse(msg.startswith('/goal'))
        self.assertIn('wait for me', msg)
        self.assertIn(ccd.GOAL_IDLE, msg)

    def test_a_copy_leaves_the_goal_with_the_window_that_is_still_open(self):
        text = a_chat() + goal('all tests pass', sentinel=True)
        for extra in ([], ['go on']):
            msg = self.start(text, copy=True, extra=extra)
            self.assertTrue(msg.startswith('(' + ccd.LIGHT_MARK))
            self.assertTrue(msg.endswith(ccd.GOAL_IDLE))

    def test_a_goal_claude_code_cleared_because_the_account_was_switched_off_is_set_again(self):
        running, cleared = goal('all tests pass', sentinel=True), goal('all tests pass', met=True, sentinel=True)
        off = line('assistant', [{'type': 'text', 'text': 'switched off'}], isApiErrorMessage=True, error=sorted(ccd.OFF)[0])
        self.assertTrue(self.start(a_chat() + running + off + '\n' + cleared).startswith('/goal all tests pass\n\n'))
        went_on = line('assistant', [{'type': 'text', 'text': 'on again'}])
        msg = self.start(a_chat() + running + off + '\n' + went_on + '\n' + cleared)
        self.assertTrue(msg.startswith('(' + ccd.LIGHT_MARK))  # he cleared it himself, later
        msg = self.start(a_chat() + running + off + '\n' + cleared + went_on + '\n')
        self.assertTrue(msg.startswith('(' + ccd.LIGHT_MARK))  # the chat went on without it

    def test_a_home_folder_with_a_space_in_its_name_keeps_the_note_and_the_chain_right(self):
        with mock.patch.object(ccd, 'OLD_CHATS', os.path.join(self.dir, 'my mac', 'old-chats')):
            first = self.start(a_chat() + goal('all tests pass', sentinel=True), said=self.MOVED)
            second = self.start(goal_chat(first), 'chat-2', said=self.MOVED)
            self.assertEqual(second.count(ccd.LIGHT_MARK), 1)
            self.assertIn('  - ' + os.path.join(ccd.OLD_CHATS, 'chat-1.md'), read(os.path.join(ccd.OLD_CHATS, 'chat-2.start.md')).split('## The goal')[0])

    def test_his_own_words_go_with_the_goal(self):
        text = a_chat() + goal('all tests pass', sentinel=True)
        msg = self.start(text, why='picked', extra=['just', 'summarise'])
        self.assertTrue(msg.startswith('/goal all tests pass\n\n'))
        self.assertIn('Then: just summarise', msg)
        msg = self.start(text, extra=['w' * 4000])
        self.assertTrue(msg.startswith('(' + ccd.LIGHT_MARK))  # no room for both: his words go, the goal is named
        self.assertIn(ccd.GOAL_IDLE, msg)

    def test_a_chat_moved_between_accounts_with_a_plan_in_their_name_points_back(self):
        first = self.start(a_chat(), said=self.MOVED)
        self.start(a_chat(first=first), 'chat-2')
        self.assertIn('  - ' + os.path.join(ccd.OLD_CHATS, 'chat-1.md'), read(os.path.join(ccd.OLD_CHATS, 'chat-2.start.md')))


class MoveWiring(unittest.TestCase):
    """supervise() and ccdr hand claude the fresh-start message instead of --resume for a big chat."""

    def test_an_automatic_move_of_a_big_chat_starts_fresh(self):
        to = {'key': 'ultra', 'label': 'Ultra', 'token': 'tok-ultra', 'five': 0.2, 'week': 0.3}
        moves = iter([{'id': 'chat-1', 'to': to, 'old': 'team'}, None])
        starts, ends = [], iter([signal.SIGTERM, 0])

        class Child:
            def __init__(self, words, env=None, close_fds=True):
                starts.append(words)
                self.pid, self.returncode = 100 + len(starts), None

        def fake_watch(pid, account, want, move, stop, stopped_on=None):
            m = next(moves)
            if m:
                move.update(m)

        class Inline:
            def __init__(self, target, args, daemon):
                self.t, self.a = target, args

            def start(self):
                self.t(*self.a)

            def join(self, *_):
                pass

        noted = []
        with mock.patch.object(ccd.subprocess, 'Popen', side_effect=Child), \
                mock.patch.object(ccd.threading, 'Thread', side_effect=Inline), \
                mock.patch.object(ccd, 'wait_for', side_effect=lambda pid: next(ends)), \
                mock.patch.object(ccd, 'watch', side_effect=fake_watch), mock.patch.object(ccd, 'tidy_terminal'), \
                mock.patch.object(ccd, 'by_pipe', side_effect=lambda env: (env, None)), \
                mock.patch.object(ccd, 'chat_path', return_value='/x/chat-1.jsonl'), \
                mock.patch.object(ccd, 'light_start', return_value='FRESH START') as light, \
                mock.patch.object(ccd, 'note_move', side_effect=lambda *a, **k: noted.append((a, k))), \
                mock.patch.object(ccd.signal, 'signal'), redirect_stderr(io.StringIO()) as err:
            ccd.supervise([], {'PATH': '/bin', 'CCD_ACCOUNT': 'team'}, 'team', None)
        self.assertEqual(starts[1], [ccd.CLAUDE] + ccd.flags_for([]) + ['FRESH START'])
        self.assertNotIn('--resume', starts[1])
        self.assertEqual(light.call_args.args[:3], ('chat-1', '/x/chat-1.jsonl', 'limit'))
        self.assertRegex(light.call_args.kwargs['said'], r'^\(ccd moved this chat from team to Ultra at ')
        self.assertEqual(noted[0][1], {'light': True})
        self.assertIn('fresh chat', err.getvalue())

    def test_ccdr_carries_a_big_chat_over_as_a_fresh_start(self):
        chat = {'id': 'chat-1', 'title': 'Studio', 'limited': True, 'cwd': None, 'path': '/x/chat-1.jsonl'}
        with mock.patch.object(ccd, 'open_chats', return_value={}), \
                mock.patch.object(ccd, 'light_start', return_value='FRESH START') as light, \
                redirect_stderr(io.StringIO()):
            self.assertEqual(ccd.carry_words(chat, []), ['FRESH START'])
        self.assertEqual(light.call_args.args, ('chat-1', '/x/chat-1.jsonl', 'limit'))

    def test_ccdr_reopens_whole_when_light_says_no(self):
        chat = {'id': 'chat-1', 'title': 'Studio', 'limited': True, 'cwd': None, 'path': '/x/chat-1.jsonl'}
        with mock.patch.object(ccd, 'open_chats', return_value={}), \
                mock.patch.object(ccd, 'light_start', return_value=None), redirect_stderr(io.StringIO()):
            self.assertEqual(ccd.carry_words(chat, []), ['--resume', 'chat-1', ccd.NUDGE])

    def test_moves_log_marks_a_fresh_start(self):
        d = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, d, True)
        with mock.patch.object(ccd, 'MOVES', os.path.join(d, 'moves.log')):
            ccd.note_move('chat-1', 'team', 'ultra', light=True)
            ccd.note_move('chat-2', 'team', 'ultra')
        log = read(os.path.join(d, 'moves.log')).splitlines()
        self.assertTrue(log[0].endswith('team -> ultra  (fresh start, whole chat saved)'))
        self.assertTrue(log[1].endswith('team -> ultra'))


if __name__ == '__main__':
    unittest.main()
