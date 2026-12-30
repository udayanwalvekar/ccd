#!/usr/bin/env bash
# ccd, in one file. Install it with:   bash ccd.sh
# or, from anywhere:   curl -fsSL https://raw.githubusercontent.com/udayanwalvekar/ccd/main/ccd.sh | bash
#
# What it does: puts ccd, ccdm and ccdr (and cx, cxm and cxr, the same for Codex) on this Mac (the program goes
# in ~/.local/share/ccd, the commands in a folder already on your PATH), then opens a short welcome that offers to add your other Claude accounts.
# It also adds a /usage screen to Claude Code that shows every account (a plugin; ccd uninstall removes it too).
# Nothing is downloaded: the program is inside this file. Changes nothing else.
# Remove it all again with:   ccd uninstall
set -euo pipefail

SHARE="${HOME}/.local/share/ccd"

fail() { printf 'ccd install: %s\n' "$*" >&2; exit 1; }
note() { printf '%s\n' "$*"; }

if [ "${1:-}" = "--uninstall" ]; then  # same as: ccd uninstall
  [ -x "${SHARE}/ccd" ] || fail "ccd isn't installed here."
  exec "${SHARE}/ccd" uninstall "${@:2}"
fi

[ "$(uname -s)" = "Darwin" ] || fail "ccd works on macOS for now."

# Python 3.9 or newer, without setting off the "install developer tools" pop-up (/usr/bin/python3 is only a
# stand-in until those tools are installed). Fixed places first: a python3 early on PATH is often a pyenv or asdf
# shim (a small script) or a virtualenv that may be deleted later.
PY=""
for c in /opt/homebrew/bin/python3 /usr/local/bin/python3 /usr/bin/python3 python3; do
  p="$(command -v "$c" 2>/dev/null || true)"
  [ -n "$p" ] || continue
  if [ "$p" = "/usr/bin/python3" ] && ! xcode-select -p >/dev/null 2>&1; then continue; fi
  "$p" -I -c 'import sys; sys.exit(sys.version_info < (3, 9))' 2>/dev/null || continue
  # A #! line can't point at another script (bash would run the program itself as shell): the real Python then.
  if [ "$(head -c 2 "$p" 2>/dev/null)" = '#!' ]; then
    p="$("$p" -I -c 'import sys; print(sys.executable)' 2>/dev/null || true)"
    if [ -z "$p" ] || [ ! -x "$p" ] || [ "$(head -c 2 "$p" 2>/dev/null)" = '#!' ]; then continue; fi
  fi
  PY="$p"
  break
done
[ -n "$PY" ] || fail "ccd needs Python 3.9 or newer. Get it with: xcode-select --install   (then run this again)"

if [ -z "${CCD_PROGRAM_ONLY:-}" ] && ! command -v claude >/dev/null 2>&1 && [ ! -x "${HOME}/.local/bin/claude" ]; then
  fail "install Claude Code first: curl -fsSL https://claude.ai/install.sh | bash"
fi

mkdir -p "$SHARE"
{ printf '#!%s -I\n' "$PY"  # the Python found above, by its path
  cat <<'CCD_PROGRAM_END'
"""ccd = Claude Code, dangerously (every chat starts as claude --permission-mode bypassPermissions).

ccd: spread your Claude Code chats over your Claude accounts, more on the ones that would otherwise waste room, and
carry a chat over to another of your accounts by itself when the one it is on runs out.

  ccd             start a chat on one of your accounts: spread over them, more on one that resets sooner
  ccdm            choose the account from a list first (m = manual)
  ccdr            reopen a chat on another account, e.g. one that stopped at its limit (r = resume)
  ccd add         add another of your accounts
  ccd accounts    every account with its 5-hour and weekly limits
  /usage          the same, inside Claude Code ("usage_screen": false in the settings = its own /usage back)
  ccd remove X    forget an account
  ccd primary X   optional: put more of your chats on account X than on the others (off: none)
  ccd 200 / 100   only accounts on that plan ($ a month)
  ccd update      get the newest ccd now (it also updates itself once a day; your accounts stay)
  ccd <word>      run an add-on: a program called ccd-<word> on your PATH (ccd help lists the ones you have)
  cx              the same for Codex: cx, cxm, cxr, cx add, cx accounts (cx help)

Your usual Claude Code login needs no setup: ccd reads it from the macOS Keychain and never refreshes it. Accounts you
add are kept in the Keychain too (service "ccd"); a token only ever goes to the one chat that uses it, through a
private pipe rather than its environment (any program on the Mac can read a running program's environment), and ccd
never prints one. An account is checked with a 1-token Haiku call, reading the 5-hour and weekly
limits from the response headers.

Every chat ccd starts in a terminal is watched: ccd stays behind it, and when the chat stops at a usage limit (or
because Claude Code was switched off for its account) while another account has room, ccd closes it and reopens the
same chat there, in the same window. A long chat (its last request over 150K tokens) carries on as a fresh chat
instead (since 1.14.0): ccd saves the whole chat as a plain file in ~/.config/ccd/old-chats with a short start page
beside it (where things stood, his messages, the end of the chat word for word, and when to search the whole chat),
and the new chat reads only that page, so the new account doesn't re-read the whole chat; ccdr does the same.
"light_moves": false in the settings, or CCD_FULL_MOVE=1, reopens the whole chat as before. Saved chats go after 30
days. `CCD_AUTO=0` switches moves off, and a chat started with words of its own for
claude (`ccd --model x`) is never watched: claude is then started the plain way, with nothing behind it. Words that
only choose the chat and give it a first message (`ccd --resume <id> "carry on"`, `ccd -c`) keep it watched: a move
reopens the chat by its id, so they lose nothing.

Chats start with permission prompts off (claude --permission-mode bypassPermissions), so a carried-over chat never
sits waiting on a question nobody is there to answer. Words of your own that choose how claude asks (--permission-mode,
--dangerously-skip-permissions) replace that for the chat.
Scripts: `ccd -p ...` started by a script is never watched. Set CCD_SKIP (empty the first time) and ccd says which
account it picked (`ccd-account=<key>` on stderr); if that call stops at a limit, start it again with CCD_SKIP=<key>
(comma-separated as they add up): those accounts are passed over (never even checked). With CCD_SKIP set ccd never
falls back to your usual login: no account with room = exit 75, no account it could check = exit 1.
Another program that starts Claude through ccd with safety settings of its own (Telepathy's locked answers) also sets
CCD_PLAIN=1 (since 1.15.0): claude then starts with that program's words and nothing from your "claude_args".
Settings: ~/.config/ccd/config.json ("claude_args": the words every chat starts with, [] for Claude Code's own
permission prompts; "skip_folders": start folders whose chats ccdr leaves out of its list; "login_pipe": false hands
a chat its token in its environment, as before 1.10.0; "light_moves": false reopens a moved chat whole, however long).

Add-ons: `ccd <word>` runs a program called ccd-<word> on your PATH, the way git, kubectl and gh run theirs; ccd's own
commands always win. It gets the words after its name, CCD_HOME (ccd's settings folder) and CCD_VERSION, never a
chat's token. A login helper keeps your added accounts' tokens somewhere other than this Mac's Keychain, the way git
and Docker ask a helper for a login: "token_helper": "<name>" in the settings runs ccd-token-<name> (or a full path)
as `<helper> get|store|erase <account>`. A token goes in on stdin and comes back on stdout, never on a command line;
`get` exits 1 when it has none, `erase` exits 0 once it's gone. ccd asks it first and its own Keychain second; `ccd uninstall` leaves its tokens alone.
A helper may also answer `<helper> get-many <account> <account> ...` (one ask for every account, for a helper that
asks a server): one line `<account> <token>` per token it has, exit 0. ccd asks that first at a chat start; a helper
that fails it or prints nothing is asked one account at a time instead, as before; `<account> -` says it has none for
that account, so one holding none is not asked again. A helper whose server can't answer right now exits 75 instead:
ccd then goes straight to its Keychain, without asking per account. One whose store refuses this Mac (its link was
ended) exits 77: ccd then uses no added account's token at all, not even the Keychain's. When he starts a chat at a
terminal, ccd sets CCD_MAY_ASK=1 for get-many and waits up to 60 s: the helper may then ask him (a fingerprint, a
password); never for a move behind a chat, a script, or an agent (Claude Code, Codex...) running ccd in a terminal.
With a login helper, a plain start of a chat ccd stays behind uses each account's figures from a check under 2 minutes
old (20 s near a limit; never past a reset) instead of checking it again, and checks them again in the background once
the chat is up; an account that refused its check (its token revoked) is not checked again at a start for a day while
its token stays the same. ccdm, ccdr, scripts, moves and chats started with words of their own always check.
"""
import os, sys


def run_named():
    """Run under the name ccd (cx for Codex). macOS Terminal names the program in a tab by the name it was started
    with, so a chat's tab read "… ◂ Python". Start this same Python again under our name: only a macOS framework
    Python (Homebrew, python.org), whose real program is Python.app, and only once; anything else = carry on as is."""
    argv = getattr(sys, 'orig_argv', None)  # Python 3.10+: the words Python itself was started with
    name = 'cx' if os.path.basename(sys.argv[0] if sys.argv else '') in ('cx', 'cxm', 'cxr') else 'ccd'
    if sys.platform != 'darwin' or not argv or os.path.basename(argv[0]) in ('ccd', 'cx') \
            or not getattr(sys, '_framework', '') or not (sys.argv and os.path.isfile(sys.argv[0])):
        return  # (a program read from a pipe can't be read twice: no restart)
    app = os.path.join(sys.prefix, 'Resources', 'Python.app', 'Contents', 'MacOS', 'Python')
    if os.access(app, os.X_OK):
        try:
            os.execv(app, [name] + argv[1:])
        except OSError:
            pass


if __name__ == '__main__':
    run_named()

import datetime, glob, hashlib, json, os, pwd, random, re, select, shutil, signal, subprocess, sys, termios, textwrap, threading
import fcntl, math, time, tty
import urllib.error, urllib.parse, urllib.request
from concurrent.futures import ThreadPoolExecutor

VERSION = '1.15.2'
API = 'https://api.anthropic.com/v1/messages'
PING = json.dumps({'model': 'claude-haiku-5-5', 'max_tokens': 1,
                   'system': "You are Claude Code, Anthropic's official CLI for Claude.",
                   'messages': [{'role': 'user', 'content': 'hi'}]}).encode()
TIERS = {'max_20x': 200, 'max_5x': 100}  # the Claude Code login's rateLimitTier -> plan
HOME = os.environ.get('CCD_HOME') or os.path.join(os.environ.get('XDG_CONFIG_HOME') or os.path.expanduser('~/.config'),
                                                  'ccd')
CONFIG = os.path.join(HOME, 'config.json')
TOKENS = os.path.join(HOME, 'tokens.json')  # only where there is no Keychain (CCD_TOKEN_STORE=file)
USAGE = os.path.join(HOME, 'usage.json')  # each account's last answered figures (no tokens), for a start with no internet
NO_ANSWER = 'no answer (is the internet on?)'
REVOKED = 'the token was revoked or has run out'
SECURITY = '/usr/bin/security'
SERVICE = 'ccd'  # Keychain items: service "ccd", account = the account's key
TOKEN_RE = re.compile(r'sk-ant-oat01-[A-Za-z0-9_-]{20,}')
ADDON_WORD = re.compile(r'[a-z][a-z0-9-]*')  # a word that can name an add-on: ccd <word> runs ccd-<word>
HELPER_NAME = re.compile(r'[A-Za-z0-9][A-Za-z0-9._-]*')  # a login helper's name: "token_helper": "1password" etc.
HELPER_WAIT = 20  # seconds a login helper may take (it may ask a server)
HELPER_WAIT_ASK = 60  # ...when it may ask him (CCD_MAY_ASK): a finger on Touch ID can take a while
TEMPFAIL = 75  # a helper's get-many exit for "my store can't answer right now" (EX_TEMPFAIL): don't ask per account
HELPER_DOWN = False  # the last get-many found the helper's store unreachable (exit 75, or no answer in HELPER_WAIT)
NOPERM = 77  # a helper's exit for "my store refuses this Mac" (EX_NOPERM: its link was ended, a lost Mac?)
HELPER_REFUSED = False  # ...and then no added account's token comes from anywhere on this Mac, the Keychain included
NONE_HERE = '-'  # get-many's "<account> -": it has no token for that account (so it does know get-many)
REFUSALS = '$refused'  # usage.json: accounts that refused their check (not an account name: those are [a-z0-9_-])
REFUSED_KEPT = 24 * 3600  # seconds a refusal is used again at a start, while the account's login stays the same
AGENT_NAMES = {'claude', 'codex', 'agy', 'gemini', 'cursor-agent', 'opencode', 'aider'}  # programs that run agents
AGENT_MARKS = ('CLAUDECODE', 'GEMINI_CLI', 'CODEX_SANDBOX', 'CODEX_SANDBOX_NETWORK_DISABLED')  # ...and their marks


def find_claude():
    me = os.path.realpath(sys.argv[0]) if sys.argv and sys.argv[0] else ''
    for path in (os.path.expanduser('~/.local/bin/claude'), shutil.which('claude')):
        if path and os.access(path, os.X_OK) and os.path.realpath(path) != me:
            return path
    return os.path.expanduser('~/.local/bin/claude')


def read_settings():
    """(the settings, None), or ({}, what is wrong with the file): people edit it by hand. Nothing may be saved over
    a file that doesn't read: that would wipe every account and setting in it. No file, or an empty one, is a first
    start, not a fault."""
    try:
        with open(CONFIG) as f:
            text = f.read()
        d = json.loads(text) if text.strip() else {}
        if not isinstance(d, dict):
            why = 'it has to be one { } with the settings inside'
        else:
            why = next(('"%s" has to be a list of accounts, [ { } ]' % k for k in ('accounts', 'codex_accounts')
                        if d.get(k) and not (isinstance(d[k], list) and all(isinstance(a, dict) for a in d[k]))), None)
            if not why:
                return d, None
    except FileNotFoundError:
        return {}, None
    except json.JSONDecodeError as e:
        why = 'line %d: %s' % (e.lineno, e.msg)
    except (OSError, ValueError) as e:
        why = getattr(e, 'strerror', None) or 'it is not plain text'
    return {}, '%s does not read as settings (%s)' % (CONFIG, why)


def settings():
    return read_settings()[0]


def settings_fault():
    return read_settings()[1]


def need_settings(me='ccd'):
    """Before anything that saves settings: stop if the file there doesn't read."""
    fault = settings_fault()
    if fault:
        sys.exit('%s: %s; fix it first. Nothing changed.' % (me, fault))


def save_settings(d):
    need_settings()  # it may have been broken since the command started
    os.makedirs(HOME, mode=0o700, exist_ok=True)
    tmp = '%s.%d.%d.tmp' % (CONFIG, os.getpid(), threading.get_ident())  # its own file: two ccds saving at once never
    #                                                                   write into one half-written file
    with open(os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600), 'w') as f:
        json.dump(d, f, indent=2)
        f.write('\n')
    os.replace(tmp, CONFIG)


LOGIN_IN_NAME = re.compile(r'sk-ant-', re.I)
HIDDEN_NAME = 'name hidden (it looked like a login)'


def looks_like_login(text):
    """A name that holds a Claude login (11 Dec 2026: an account named with its own login went out as its name in
    Claude Code's report, onto a usage page others read). Such a name is never kept, shown or sent."""
    return bool(LOGIN_IN_NAME.search(text or ''))


def added():
    """The accounts added with `ccd add`: [(key, label, plan in dollars or None)]. An account named with a login is
    renamed "Account <n>" in the settings the first time it is read, and ccd says so."""
    out, d, renamed = [], settings(), []
    for a in d.get('accounts') or []:
        if isinstance(a, dict) and isinstance(a.get('key'), str) and isinstance(a.get('label'), str):
            if looks_like_login(a['label']):
                taken = {x.get('label', '').lower() for x in d['accounts'] if isinstance(x, dict)
                         and isinstance(x.get('label'), str)}
                n = len(out) + 2
                while 'account %d' % n in taken:
                    n += 1
                a['label'] = 'Account %d' % n
                renamed.append(a['label'])
            out.append((a['key'], a['label'], a.get('plan') if a.get('plan') in (20, 100, 200) else None))
    if renamed:
        try:
            save_settings(d)
            say_once('ccd: an account was named with its login, so ccd renamed it %s. Change the name in %s if '
                     'you like; make a new login for that account too (claude setup-token), as the old one was '
                     'written where it should not be.' % (' and '.join(renamed), CONFIG))
        except OSError:
            pass
    return out


CLAUDE = find_claude()
SKIP_PROMPTS = ['--permission-mode', 'bypassPermissions']
CLAUDE_MODES = ('--permission-mode', '--dangerously-skip-permissions')
CHAT_WORDS = ('--resume', '-r', '--continue', '-c', '--fork-session')  # they only choose which chat claude opens


def claude_flags(d):
    """The words every chat starts with: no permission prompts, unless the settings say otherwise."""
    words = d.get('claude_args', SKIP_PROMPTS)
    return [w for w in words if isinstance(w, str)] if isinstance(words, list) else list(SKIP_PROMPTS)


FLAGS = [] if settings_fault() else claude_flags(settings())  # unread, they may say to ask first: so claude asks


def flags_for(args):
    """FLAGS, without their permission words when his own words already choose how claude asks (a script that
    starts a read-only reviewer in plan mode stays in plan mode). None of them with CCD_PLAIN=1: the program that
    started ccd locks claude down with words of its own, and one of his (a tool, a folder, a prompt) would open it."""
    if os.environ.get('CCD_PLAIN') == '1':
        return []
    own = args[:args.index('--')] if '--' in args else args
    if not any(isinstance(w, str) and w.partition('=')[0] in CLAUDE_MODES for w in own):
        return FLAGS
    out, skip = [], False
    for w in FLAGS:
        if skip:
            skip = False
        elif w == '--permission-mode':
            skip = True
        elif w.partition('=')[0] not in ('--permission-mode', '--dangerously-skip-permissions'):
            out.append(w)
    return out


def lost_in_a_move(args):
    """True when his words for claude do more than choose the chat and give it a first message. A move reopens the
    chat by its id with ccd's own words, so anything else (a model, a settings file, tools) would be lost there."""
    resume_value = False
    for w in args:
        if resume_value and not w.startswith('-'):  # the id or search words after --resume
            resume_value = False
            continue
        resume_value = w in ('--resume', '-r')
        if w.startswith('-') and w not in CHAT_WORDS and not w.startswith('--resume='):
            return True
    return False


SKIP = tuple(w for w in settings().get('skip_folders') or [] if isinstance(w, str) and w)


# ---- where tokens are kept: the macOS Keychain (a 0600 file only when CCD_TOKEN_STORE=file) -------------------
def file_store():
    return os.environ.get('CCD_TOKEN_STORE') == 'file' or sys.platform != 'darwin'


def keychain():
    return [os.environ['CCD_KEYCHAIN']] if os.environ.get('CCD_KEYCHAIN') else []  # a test keychain


def read_tokens():
    try:
        with open(TOKENS) as f:
            d = json.load(f)
        return d if isinstance(d, dict) else {}
    except (OSError, ValueError):
        return {}


def addon_env(ask=False):
    """What an add-on or a login helper is started with: ccd's environment without a chat's token, plus where ccd keeps
    its settings and which ccd this is. CCD_MAY_ASK=1 (`ask`) only when he is at the keyboard starting a chat: the helper
    may then ask him (a fingerprint, a password); never for a move behind a chat, where nobody asked for a prompt."""
    env = {k: v for k, v in os.environ.items() if k not in ('CLAUDE_CODE_OAUTH_TOKEN', 'CCD_MAY_ASK')}
    env.update(CCD_HOME=HOME, CCD_VERSION=VERSION)
    if ask:
        env['CCD_MAY_ASK'] = '1'
    return env


def by_pipe(env):
    """The chat's login goes to claude through a private pipe instead of its environment: any program on this Mac can
    read a running program's environment (ps eww shows it), but not the pipe. Claude Code reads the login once, at the
    start, from the descriptor CLAUDE_CODE_OAUTH_TOKEN_FILE_DESCRIPTOR names (not in Anthropic's docs; checked 12 Dec
    2026 on 2.1.332, the stable release, and 2.1.346: pipe only = signed in, the programs a chat runs see neither).
    "login_pipe": false in the settings keeps the old way. Returns the environment to start claude with and the pipe's
    read end, for ccd to close once claude has it (None when there is no token to pass)."""
    env = dict(env)
    env.pop('CLAUDE_CODE_OAUTH_TOKEN_FILE_DESCRIPTOR', None)  # one we were started with would point at another file
    token = env.get('CLAUDE_CODE_OAUTH_TOKEN')
    if not token or settings().get('login_pipe', True) is False:
        return env, None
    del env['CLAUDE_CODE_OAUTH_TOKEN']
    r, w = os.pipe()
    try:
        os.write(w, token.encode())  # ~110 bytes: far under a pipe's buffer, so this never waits on claude
    finally:
        os.close(w)
    if r < 3:  # started with stdin/out/err closed: the pipe would become claude's input (and -p reads that as words)
        r2 = fcntl.fcntl(r, fcntl.F_DUPFD, 3)
        os.close(r)
        r = r2
    os.set_inheritable(r, True)
    env['CLAUDE_CODE_OAUTH_TOKEN_FILE_DESCRIPTOR'] = str(r)
    return env, r


def on_path(name):
    """A program on the PATH, only from a full folder path: an empty or relative PATH entry (a trailing ':', or
    ./node_modules/.bin) would let whatever folder you are in supply it."""
    p = shutil.which(name)
    return p if p and os.path.isabs(p) else None


def helper_named():
    name = settings().get('token_helper')
    return name.strip() if isinstance(name, str) and name.strip() else None


def helper():
    """The login helper the settings name ("token_helper"), like git's credential helpers and Docker's: a name means
    the program ccd-token-<name> on the PATH, a full path is used as it is. Its path; '' when one is named but can't
    be run; None when none is named."""
    name = helper_named()
    if name is None:
        return None
    if os.path.isabs(name):
        return name if os.path.isfile(name) and os.access(name, os.X_OK) else ''
    return (on_path('ccd-token-' + name) or '') if HELPER_NAME.fullmatch(name) else ''


def helper_missing():
    """Why the named login helper can't be run, in words."""
    name = helper_named() or ''
    if os.path.isabs(name):
        return 'the login helper in the settings ("token_helper") is not a program ccd can run: %s' % name
    if not HELPER_NAME.fullmatch(name):
        return 'the login helper name in the settings ("token_helper": "%s") is not one ccd can use' % name
    return 'the login helper in the settings ("token_helper") is not installed: no ccd-token-%s on your PATH' % name


def ask_helper(prog, verb, key, given=''):
    """`<helper> get|store|erase <key>`. A token goes in on stdin and comes back on stdout, never on a command line."""
    return subprocess.run([prog, verb, key], input=given, capture_output=True, text=True, timeout=HELPER_WAIT,
                          env=addon_env())


def last_line(text):
    lines = [l.strip() for l in (text or '').splitlines() if l.strip()]
    return lines[-1][:200] if lines else ''


SAID = set()


def say_once(line):
    if line not in SAID:
        SAID.add(line)
        print(line, file=sys.stderr)


def helper_get(prog, key):
    """The helper's token for this account, or None. Exit 1 = it has none (said nothing); anything else that fails
    is said once, with the helper's own last line, so a helper that needs signing in again isn't silent."""
    try:
        r = ask_helper(prog, 'get', key)
    except Exception as e:
        say_once("ccd: the login helper didn't answer (%s)" % type(e).__name__)
        return None
    t = r.stdout.strip()
    if r.returncode == 0 and TOKEN_RE.fullmatch(t):
        return t
    if r.returncode == NOPERM:
        refused_by_helper(r)
    elif r.returncode != 1:
        say_once('ccd: the login helper gave no token%s' % (': ' + last_line(r.stderr) if last_line(r.stderr) else ''))
    return None


def refused_by_helper(r):
    """The helper's store refuses this Mac (exit 77): no added account's token is used, not even one kept in the
    Keychain (12 Dec 2026: a Mac whose link was ended, say a lost one, must not go on with copies of its own)."""
    global HELPER_REFUSED
    HELPER_REFUSED = True
    say_once('ccd: %s; your added accounts are not used on this Mac' % (last_line(r.stderr) or 'the login helper refused this Mac'))


def helper_get_many(prog, keys, ask=False):
    """Every account's token in one ask (`<helper> get-many <key> ...`, 11 Dec 2026: a helper that asks a server over a
    slow line pays for that line once, not once per account): {key: token} for the ones it has, or None when this
    helper can't answer that way (fails, can't run, prints something else, or prints nothing: a helper that doesn't
    know get-many may quietly do nothing, the way git's credential helpers ignore what they don't know). None = ask
    it one account at a time. Says nothing itself: the one-at-a-time asks say what went wrong."""
    global HELPER_DOWN, HELPER_REFUSED
    HELPER_DOWN = HELPER_REFUSED = False
    wait = HELPER_WAIT_ASK if ask else HELPER_WAIT
    try:
        # Its own process group, so that giving up on it also ends what it started (a fingerprint prompt left on
        # screen for a chat that already started would be wrong: review, 12 Dec 2026).
        p = subprocess.Popen([prog, 'get-many'] + list(keys), stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                             stdin=subprocess.DEVNULL, text=True, env=addon_env(ask), start_new_session=True)
    except Exception:
        return None
    try:
        out, err = p.communicate(timeout=wait)
        r = subprocess.CompletedProcess(p.args, p.returncode, out, err)
    except subprocess.TimeoutExpired:  # it waited out its server: asking per account would wait the same again
        try:
            os.killpg(p.pid, signal.SIGKILL)
        except OSError:
            pass
        p.communicate()
        r = subprocess.CompletedProcess(p.args, TEMPFAIL, '', "the login helper didn't answer in %d s" % wait)
    if r.returncode == TEMPFAIL:  # its store can't answer right now: asking one account at a time would only wait
        HELPER_DOWN = True      # again, so no token comes from it this time (the Keychain is still asked)
        say_once('ccd: %s; using the Keychain' % (last_line(r.stderr) or "the login helper couldn't answer"))
        return {}
    if r.returncode == NOPERM:  # it refuses this Mac: asking one account at a time would be refused eight times over
        refused_by_helper(r)
        return {}
    if r.returncode != 0:
        return None
    got, said = {}, False
    for line in r.stdout.splitlines():
        if not line.strip():
            continue
        words = line.split()
        if len(words) != 2 or words[0] not in keys:
            return None
        if words[1] == NONE_HERE:  # "it has none for this one", said out loud: a helper that holds none of them
            said = True            # is not asked again one account at a time (12 Dec 2026)
            continue
        if not TOKEN_RE.fullmatch(words[1]):
            return None
        got[words[0]] = words[1]
    return got if got or said else None


def store_name():
    return 'the login helper' if helper() is not None else 'the Keychain'


def token_get(key, many=None):
    """An added account's token: the login helper's (from its one ask for every account, `many`, when there was one),
    then ccd's own store."""
    prog = helper()
    if prog:
        t = many.get(key) if many is not None else helper_get(prog, key)
        if t:
            return t
        if HELPER_REFUSED:  # its store refuses this Mac: not the Keychain's copy either
            return None
    elif prog == '':
        say_once('ccd: %s; using the Keychain' % helper_missing())
    if file_store():
        t = read_tokens().get(key)
        return t if isinstance(t, str) and t else None
    try:
        r = subprocess.run([SECURITY, 'find-generic-password', '-s', SERVICE, '-a', key, '-w'] + keychain(),
                           capture_output=True, text=True, timeout=5)
    except Exception:
        return None
    return r.stdout.strip() or None if r.returncode == 0 else None


def token_put(key, token):
    """Keep a token. It never goes on a command line (anyone can read those): `security -i` takes it on stdin."""
    if not TOKEN_RE.fullmatch(token) or not re.fullmatch(r'[a-z0-9_-]+', key):  # nothing that could break the line below
        raise ValueError('not a token')
    prog = helper()
    if prog is not None:  # a helper is named: the token goes there and nowhere else, or the add fails
        if not prog:
            raise OSError(helper_missing())
        r = ask_helper(prog, 'store', key, token + '\n')
        if r.returncode or helper_get(prog, key) != token:
            raise OSError('the login helper did not keep it' + (': ' + last_line(r.stderr) if last_line(r.stderr) else ''))
        return
    if file_store():
        d = read_tokens()
        d[key] = token
        os.makedirs(HOME, mode=0o700, exist_ok=True)
        tmp = TOKENS + '.tmp'
        with open(os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600), 'w') as f:
            json.dump(d, f)
        os.replace(tmp, TOKENS)
        return
    line = 'add-generic-password -U -s %s -a %s -l "ccd account" -w %s%s\n' % (
        SERVICE, key, token, ''.join(' "%s"' % k for k in keychain()))
    subprocess.run([SECURITY, '-i'], input=line, capture_output=True, text=True, timeout=10)
    if token_get(key) != token:
        raise OSError('the Keychain did not keep it')


def token_del(key, helper_too=True):
    """Forget an account's token: in the login helper (unless helper_too is off) and in ccd's own store. Returns why
    the helper didn't confirm it forgot it, or None."""
    prog = helper() if helper_too else None
    why = None
    if prog == '':
        why = helper_missing()
    elif prog:
        try:
            r = ask_helper(prog, 'erase', key)
            if r.returncode:
                why = 'the login helper did not confirm it' + (': ' + last_line(r.stderr) if last_line(r.stderr) else '')
        except Exception as e:
            why = "the login helper didn't answer (%s)" % type(e).__name__
    if file_store():
        drop_own(key)
        return why
    subprocess.run([SECURITY, 'delete-generic-password', '-s', SERVICE, '-a', key] + keychain(),
                   capture_output=True, timeout=5)
    return why


def drop_own(key):
    d = read_tokens()
    if d.pop(key, None) is not None:
        with open(os.open(TOKENS, os.O_WRONLY | os.O_TRUNC), 'w') as f:
            json.dump(d, f)


def ping(acct):
    if acct.get('expired'):  # nothing to ask with: counted as half full until a chat on it renews it
        acct.update(five=0.0, week=0.0, five_reset=0, week_reset=0, blocked=False, unchecked=True)
        return acct
    acct['asked_at'] = time.time()  # usage.json keeps this, not when the slowest check of a batch came back
    req = urllib.request.Request(API, data=PING, headers={
        'Authorization': 'Bearer ' + acct['token'], 'anthropic-beta': 'oauth-2025-04-20',
        'anthropic-version': '2023-06-01', 'content-type': 'application/json'})
    try:
        h = urllib.request.urlopen(req, timeout=8).headers
    except urllib.error.HTTPError as e:
        h = e.headers
        if not h.get('anthropic-ratelimit-unified-status'):
            try:
                why = json.loads(e.read().decode()).get('error', {}).get('details', {}).get('error_code', '')
            except Exception:
                why = ''
            acct['error'] = ('its organisation has switched Claude Code off' if why == 'oauth_not_allowed_for_organization'
                             else REVOKED if e.code in (401, 403) else 'error %d' % e.code)
            if why == 'oauth_not_allowed_for_organization':  # the refusal still names the organisation
                acct['off'], acct['org'] = True, h.get('anthropic-organization-id')
    except Exception:
        acct['error'] = NO_ANSWER
        return acct
    if h.get('anthropic-ratelimit-unified-status'):
        f = lambda k: float(h.get('anthropic-ratelimit-unified-' + k) or 0)
        acct['five'], acct['week'] = f('5h-utilization'), f('7d-utilization')
        acct['five_reset'], acct['week_reset'] = f('5h-reset'), f('7d-reset')
        acct['org'] = h.get('anthropic-organization-id')
        acct['blocked'] = h.get('anthropic-ratelimit-unified-status') == 'rejected'
    return acct



def read_usage():
    try:
        with open(USAGE) as f:
            d = json.load(f)
        return d if isinstance(d, dict) else {}
    except (OSError, ValueError):
        return {}


def remember(accts, now=None):
    """Keep the figures of every account that answered (never its token), so that a start with no internet, such as
    seconds after the Mac starts, still picks the account it would have picked, not the one login it can't check.
    Each answer is kept with the moment it was asked; one already kept from a later moment (another ccd, or the watcher
    beside this chat) is never overwritten by an older one. One writer at a time (a lock file).
    An account that refused its check (its login revoked, Claude Code switched off for its organisation) loses its
    figures, so it is never brought back offline, and the refusal is kept apart (REFUSALS) with a one-way mark of the
    login it refused, so that a start can skip checking it again while that login stays the same (cached)."""
    now = now or time.time()
    fresh = {a['key']: dict({k: a.get(k) for k in ('five', 'week', 'five_reset', 'week_reset', 'blocked', 'org')},
                            at=a.get('asked_at') or now)
             for a in accts if 'five' in a and not a.get('unchecked') and not a.get('remembered') and not a.get('cached')}
    refused = {a['key']: {'why': a['error'], 'off': bool(a.get('off')), 'org': a.get('org'),
                          'at': a.get('asked_at') or now, 'login': login_id(a.get('token'))}
               for a in accts if (a.get('off') or a.get('error') == REVOKED) and not a.get('cached')}
    if fresh or refused:
        with usage_lock():
            d = read_usage()
            no = d.get(REFUSALS) if isinstance(d.get(REFUSALS), dict) else {}
            changed = False
            for k, v in list(fresh.items()) + list(refused.items()):
                if newer(d.get(k), v['at']) or newer(no.get(k), v['at']):
                    continue
                if k in refused:
                    d.pop(k, None)
                    no[k] = v
                else:
                    d[k] = v
                    no.pop(k, None)
                changed = True
            if changed:
                d.pop(REFUSALS, None)
                if no:
                    d[REFUSALS] = no
                write_usage(d)
    return accts


def login_id(token):
    """A short one-way mark of a login, never the login itself: tells whether an account's login changed since it
    was refused (a new one is checked at once)."""
    return hashlib.sha256(token.encode()).hexdigest()[:16] if isinstance(token, str) and token else None


def newer(kept, at):
    """The figures kept for an account were asked later than `at`."""
    try:
        return float(kept['at']) > at
    except (TypeError, ValueError, KeyError):
        return False


class usage_lock:
    """usage.json's read-change-write, one at a time across every ccd on the Mac and every thread in this one (the
    watcher and the background check run beside each other). Never raises: without the lock it writes as before."""
    held = threading.Lock()

    def __enter__(self):
        self.held.acquire()
        self.fd = None
        try:
            os.makedirs(HOME, mode=0o700, exist_ok=True)
            self.fd = os.open(USAGE + '.lock', os.O_WRONLY | os.O_CREAT, 0o600)
            fcntl.flock(self.fd, fcntl.LOCK_EX)
        except OSError:
            pass
        return self

    def __exit__(self, *_):
        if self.fd is not None:
            try:
                os.close(self.fd)  # (closing lets the lock go)
            except OSError:
                pass
        self.held.release()


def write_usage(d):
    """In one go: chats starting at the same moment each write their own file, then swap it in."""
    tmp = '%s.%d.%d.tmp' % (USAGE, os.getpid(), threading.get_ident())
    try:
        os.makedirs(HOME, mode=0o700, exist_ok=True)
        with open(os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600), 'w') as f:
            json.dump(d, f)
        os.replace(tmp, USAGE)
    except (OSError, TypeError, ValueError):
        try:
            os.unlink(tmp)
        except OSError:
            pass


def recall(accts, now=None):
    """When no account answered at all (no internet, as just after the Mac starts), each one that got no answer gets
    its last figures back. A limit whose reset time has passed since counts as fresh, so old figures are never too
    old to use. If any account answered, the internet is on: one that didn't is left out, as before. Any other error
    (a token that stopped working, Claude Code off for its organisation) is a real answer and stays."""
    if any('five' in a and not a.get('unchecked') and not a.get('cached') for a in accts):  # (figures from the
        return accts                                                                       # cache prove nothing)
    now = now or time.time()
    d = None
    for a in accts:
        if a.get('error') != NO_ANSWER:
            continue
        d = read_usage() if d is None else d
        m = d.get(a['key'])
        no = d.get(REFUSALS) if isinstance(d.get(REFUSALS), dict) else {}
        try:
            at = float(m['at'])
            if newer(no.get(a['key']), at):  # it refused since (an older ccd may have written figures from before)
                continue
            five, five_reset, week, week_reset = (float(m.get(k) or 0) for k in ('five', 'five_reset', 'week', 'week_reset'))
            if not (0 <= now - at and all(map(math.isfinite, (at, five, five_reset, week, week_reset)))):
                continue
        except (TypeError, ValueError, KeyError):
            continue
        blocked = bool(m.get('blocked'))
        if five_reset and five_reset <= now:
            if five >= week:  # the 5 hours were the tighter limit: that is what reset
                blocked = False
            five, five_reset = 0.0, 0
        if week_reset and week_reset <= now:
            week, week_reset, blocked = 0.0, 0, False
        a.pop('error', None)
        a.update(five=five, week=week, five_reset=five_reset, week_reset=week_reset, org=m.get('org'),
                 blocked=blocked, remembered=at)
    return accts


FRESH = 120     # seconds an account's figures from a check are used again at a start, instead of checking it again...
FRESH_HOT = 20  # ...for an account near a limit (5 hours 80% used, or the week 90%) that can still be picked: a
HOT_FIVE, HOT_WEEK = 0.80, 0.90  # teammate's laptop on the same account can use the rest within two minutes (12 Dec 2026)
REFRESH_AFTER = 15  # seconds old a cached figure must be before the background check asks again (bursts of starts)


def cached(accts, now=None):
    """A start uses an account's figures from a check (by any ccd on this Mac, kept in usage.json) that is recent enough
    instead of checking it again: FRESH seconds, or FRESH_HOT for an account near a limit (12 Dec 2026, his ask: "why
    don't we do caching of usage data to have faster responses?"). Never from the cache: figures past a reset time (the
    limit has reset since), dated later than now, or that don't read as figures; Claude Code's own login when its
    organisation isn't the one its figures were read under (he signed in to another account since). Claude Code's own
    login and the added accounts of its organisation (often the same seat under two names, told apart by comparing their
    figures) come from the cache together or are all checked together, so they are compared on figures of one moment.
    An account that refused its check (its login revoked, Claude Code off for its organisation) is taken from the cache
    for a day while its login stays the same, instead of being checked at every start until it is removed (12 Dec 2026,
    his "fix this"); the background check after the start still asks it.
    Returns the accounts still to check; main() decides when the cache may be used."""
    now = now or time.time()
    d = read_usage()
    no = d.get(REFUSALS) if isinstance(d.get(REFUSALS), dict) else {}
    own_org = login_org() if any(a['key'] == 'main' for a in accts) else None
    good, todo = [], []
    for a in accts:
        m = d.get(a['key'])
        r = no.get(a['key'])
        try:  # it refused this same login lately: no check at the start (one would cost the whole start its wait)
            if (isinstance(r, dict) and isinstance(r.get('why'), str) and not a.get('expired')
                    and r.get('login') and r['login'] == login_id(a.get('token'))
                    and 0 <= now - float(r['at']) < REFUSED_KEPT and not newer(m, float(r['at']))):
                good.append((a, r, ('refused', float(r['at']))))
                continue
        except (TypeError, ValueError, KeyError):
            pass
        try:
            at = float(m['at'])
            five, five_reset, week, week_reset = (float(m.get(k) or 0) for k in ('five', 'five_reset', 'week', 'week_reset'))
            blocked = bool(m.get('blocked'))
            # Near a limit and still pickable: it may fill up any second. A full one (blocked, or under the start
            # floor) can only free up at a reset, which sends it to be checked anyway: the usual window for it.
            hot = (not blocked and (five >= HOT_FIVE or week >= HOT_WEEK)
                   and tokens_left({'plan': a.get('plan'), 'five': five, 'week': week}) >= START_FLOOR)
            ok = (not a.get('expired') and not (a['key'] == 'main' and (not own_org or m.get('org') != own_org))
                  and all(map(math.isfinite, (at, five, five_reset, week, week_reset)))
                  and 0 <= now - at < (FRESH_HOT if hot else FRESH)
                  and not (five_reset and five_reset <= now) and not (week_reset and week_reset <= now))
        except (TypeError, ValueError, KeyError):
            ok = False
        (good if ok else todo).append((a, m, ok and (five, week, five_reset, week_reset, blocked, at)))
    if own_org:  # the login's organisation: all from the cache, or all checked
        group = [x for x in good + todo if x[0]['key'] == 'main' or (x[1] or {}).get('org') == own_org]
        if any(x in todo for x in group):
            todo += [x for x in good if x in group]
            good = [x for x in good if x not in group]
    for a, m, was in good:
        if was[0] == 'refused':
            a.update(error=m['why'], cached=was[1])
            if m.get('off'):
                a.update(off=True, org=m.get('org'))
            continue
        five, week, five_reset, week_reset, blocked, at = was
        a.update(five=five, week=week, five_reset=five_reset, week_reset=week_reset, org=m.get('org'),
                 blocked=blocked, cached=at)
    return [a for a, _, _ in todo]


def bare(a):
    """An account as accounts() gives it: who it is and its login, no figures."""
    return {k: a[k] for k in ('key', 'label', 'token', 'plan', 'expired') if k in a}


def refresh_later(accts, now=None):
    """Check again, in the background, the accounts a start took from the cache (those at least REFRESH_AFTER seconds
    old: a burst of starts asks once), so the next start finds fresh figures. Plain daemon threads: a pool's workers
    would hold the prompt when the chat ends at once. Only where ccd stays behind the chat (a process that lives on)."""
    now = now or time.time()
    for a in accts:
        if a.get('cached') and now - a['cached'] >= REFRESH_AFTER:
            threading.Thread(target=lambda b=bare(a): remember([ping(b)]), daemon=True).start()


def forget(key):
    """`ccd remove`: its figures go with it (another account added later under the same name starts clean)."""
    with usage_lock():
        d = read_usage()
        no = d.get(REFUSALS) if isinstance(d.get(REFUSALS), dict) else {}
        if (d.pop(key, None) is not None) | (no.pop(key, None) is not None):
            if not no:
                d.pop(REFUSALS, None)
            write_usage(d)


def with_memory(accts):
    """After the checks at a start: keep what answered; with no internet, use what was kept; then settle."""
    return settle(recall(remember(accts)))


def login():
    """Claude Code's own login on this Mac, as an account, or None. Read only: never refreshed here (refreshing it
    would rotate the login Claude Code itself uses)."""
    try:
        raw = subprocess.run([SECURITY, 'find-generic-password', '-s', 'Claude Code-credentials',
                              '-a', pwd.getpwuid(os.getuid()).pw_name, '-w'],
                             capture_output=True, text=True, timeout=5).stdout
        c = json.loads(raw)['claudeAiOauth']
        tier = c.get('rateLimitTier') or ''
        plan = next((v for k, v in TIERS.items() if k in tier), None)
        # Past its expiry, the login can't be checked, but it still works: claude renews it when a chat starts on it.
        # (Left out, it would never be used again, so never renewed.)
        return {'key': 'main', 'label': 'Your Claude Code login' + (' ($%s)' % plan if plan else ''),
                'token': c['accessToken'], 'plan': plan, 'expired': c.get('expiresAt', 0) / 1000 <= time.time()}
    except Exception:
        return None


def login_org():
    """The organisation of Claude Code's login, from its own settings file (known even when the login has expired)."""
    try:
        with open(os.path.expanduser('~/.claude.json')) as f:
            org = (json.load(f).get('oauthAccount') or {}).get('organizationUuid')
        return org if isinstance(org, str) and org else None
    except (OSError, ValueError, AttributeError):
        return None


def settle(accts):
    """After the checks: an expired login that belongs to the same organisation as an added account that answered
    is that account under its other name (the login is often the last account signed in to): shown once, not twice.
    (Two people in one team share an organisation too; their login would then wait until it is renewed.)
    The same for an added account whose organisation has switched Claude Code off: the login could not go on either,
    and a chat moved off that account must not be moved onto it under its other name."""
    me = next((a for a in accts if a.get('unchecked')), None)
    org = me and login_org()
    twin = org and next((a for a in accts if a is not me and a.get('org') == org
                         and ('five' in a and not a.get('unchecked') or a.get('off'))), None)
    if twin:
        twin['also'] = twin.get('also', ()) + ('main',)  # (a primary set as `login` stays with it: is_primary)
        return [a for a in accts if a is not me]
    return accts


def named(label, plan):
    """An added account's name as ccd shows it: with the plan picked at `ccd add` after it, e.g. "Work ($200)",
    unless the name already says a price."""
    return '%s ($%s)' % (label, plan) if plan and not re.search(r'\$\d', label) else label


def accounts(ask=False):
    """Every account with its login. `ask`: he is at the keyboard starting a chat, so a login helper may ask him."""
    out = [a for a in [login()] if a]
    mine = added()
    prog = helper()
    if mine and prog:  # a helper may ask a server: every account in one ask, else every account at once
        many = helper_get_many(prog, [key for key, _, _ in mine], ask)
        with ThreadPoolExecutor(len(mine)) as pool:
            got = list(pool.map(lambda a: token_get(a[0], many), mine))
    else:
        got = [token_get(key) for key, _, _ in mine]
    for (key, label, plan), t in zip(mine, got):
        if t:
            out.append({'key': key, 'label': named(label, plan), 'token': t, 'plan': plan})
    return out



def room(a):
    if a.get('unchecked'):  # a login past its expiry: used once the checked accounts are half full
        return 0.5
    return 1 - max(a['five'], a['week'])


# Which account a chat goes to (8 Dec 2026). Room is wasted when an account's week resets with room still on it, but
# sending every chat to the account that resets soonest piles them all on one account until it is empty. So chats are
# split: each goes to an account by chance, in proportion to how fast that account has to be used for nothing to be
# left over (tokens left of its week / hours until its week resets), so one that resets sooner or has more left gets
# more. Nearer its reset an account's part is stepped up again: twice inside 48 hours, four times inside 24, eight
# times inside 12 (NEAR). No account ever takes every chat, so two accounts in their last day both get chats. The
# 5-hour limit is no part of the weight; it only keeps a chat off an account that is full right now. Each account
# counts as a size in tokens (an estimate, only to weigh plans against each other): $200 = 100,000, $100 = 50,000.
# A primary account (`ccd primary`, 10 Dec 2026) gets ten times its part, on top of its own steps: heavier than any
# step near a reset, so it takes most chats, yet another account in its last hours with more left per hour still
# gets its share. A primary that is full is passed over like any other.
SIZE = {100: 50_000}
START_FLOOR = 2_000  # a new chat: an account with less than this left is passed over, unless every account is that low
MOVE_FLOOR = 5_000   # a chat carried over from another account re-reads itself there: it needs a little more
NEAR = ((12, 8), (24, 4), (48, 2))  # hours to the weekly reset -> times the account's part of the chats
PRIMARY = 10  # times the part of the account set with `ccd primary`
WEEK_HOURS = 168.0


def tokens_left(a):
    """An account's room in tokens: its size times what is left on its tighter limit. 0 for a login not checked."""
    return 0 if a.get('unchecked') else round(SIZE.get(a.get('plan'), 100_000) * room(a))


def hours_left(a, now=None):
    """Hours until the account's week resets, never under one. A week not started yet (no reset time) has a whole
    week ahead of it."""
    reset = a.get('week_reset') or 0
    return max((reset - (now or time.time())) / 3600, 1.0) if reset else WEEK_HOURS


def share(a, now=None, first=False):
    """How much of the new chats an account gets, against the others: the tokens of its week it must lose each hour
    to be empty at its weekly reset, stepped up near the reset (NEAR), times PRIMARY for the primary account
    (`first`). The 5-hour limit plays no part here (8 Dec 2026): it only decides, in tokens_left(), whether the
    account can take a chat right now."""
    week = 0 if a.get('unchecked') else SIZE.get(a.get('plan'), 100_000) * (1 - a['week'])
    hours = hours_left(a, now)
    return week / hours * next((times for within, times in NEAR if hours <= within), 1) * (PRIMARY if first else 1)


def primary():
    """The key of the account set with `ccd primary` ('main' = the usual Claude Code login), or None."""
    p = settings().get('primary')
    return p if isinstance(p, str) and p else None


def one_account(a, b):
    """The same real account listed twice: the keychain login is often one of the added tokens too (same
    organisation, the same figures and the same weekly reset). Two people in one team have one organisation but each
    their own week, so their resets differ."""
    return same_account(a, b) and abs((a.get('week_reset') or 0) - (b.get('week_reset') or 0)) < 60


def is_primary(a, accts, first):
    """Is this the primary account, listed under its own key or as its twin under another (see one_account; a list
    row names the twins it stands for in 'also')?"""
    return bool(first) and (a['key'] == first or first in a.get('also', ())
                            or any(b['key'] == first and one_account(a, b) for b in accts))


def once(accts):
    """Each real account one time; listed twice, that account would get twice the chats."""
    out = []
    for a in accts:
        if not any(one_account(a, r) for r in out):
            out.append(a)
    return out


def best(ok, floor=START_FLOOR, chance=random):
    """The account a chat goes to, of these (all answered, none at its limit), or None: by chance, each in
    proportion to its share. `chance=None`: no chance, the one with the biggest share (the row a list marks must not
    jump about). For a new chat, if none has `floor` tokens left: the checked one with the most left, then a login
    not checked. A chat carried over (floor=MOVE_FLOOR) goes nowhere rather than onto an account that low or not
    checked."""
    enough = once([a for a in ok if tokens_left(a) >= floor])
    if enough:
        now = time.time()  # one clock for all of them: equal accounts tie exactly, and the first listed is marked
        first = primary()
        parts = [share(a, now, is_primary(a, ok, first)) for a in enough]
        if chance is None:
            return enough[parts.index(max(parts))]
        return chance.choices(enough, parts)[0]
    if floor > START_FLOOR:
        return None
    checked = [a for a in ok if not a.get('unchecked')]
    return max(checked, key=tokens_left) if checked else (ok[0] if ok else None)


def how_full(a):
    if a.get('unchecked'):
        return 'not checked: it signs in again as the chat starts'
    return ', '.join('%s %d%% used' % (n, round(u * 100)) for n, u, _ in limits_of(a)) + (
        '; no internet, figures from %s' % ago(time.time() - a['remembered']) if a.get('remembered') else '')


def limits_of(a):
    """An account's limits as (name, used, reset): 5-hour and weekly (a Codex plan may have only the weekly one)."""
    week = ('weekly', a['week'], a.get('week_reset'))
    return [week] if a.get('only_week') else [('5-hour', a['five'], a.get('five_reset')), week]


# ---- ccdm (`ccd --pick`): he chooses the account from a list ------------------------------------------
# Colours are the /usage mod's (account-usage/hooks/register.tsx): cool-to-hot STOPS along a bar, TRACK behind.
STOPS = [(45, 212, 191), (56, 189, 248), (167, 139, 250), (244, 114, 182), (251, 113, 133)]
TRACK = (43, 45, 58)
EIGHTHS = ['', '▏', '▎', '▍', '▌', '▋', '▊', '▉']
TRUECOLOR = os.environ.get('COLORTERM') in ('truecolor', '24bit')
PLAIN = bool(os.environ.get('NO_COLOR'))  # no colour at all (and not when the output is not a terminal)


def colour(c, back=False):
    """SGR code for an RGB colour; the nearest of the 256 where the terminal has no full colour."""
    kind = 48 if back else 38
    if TRUECOLOR:
        return '%d;2;%d;%d;%d' % (kind, c[0], c[1], c[2])
    if max(c) - min(c) < 24:  # a grey: the 24-step grey ramp is closer than the colour cube
        return '%d;5;%d' % (kind, 232 + min(23, max(0, round((sum(c) / 3 - 8) / 10))))
    return '%d;5;%d' % (kind, 16 + 36 * round(c[0] / 51) + 6 * round(c[1] / 51) + round(c[2] / 51))


def heat(t):
    """Colour at t along a bar (0 = empty, cool; 1 = full, hot)."""
    x = min(max(t, 0), 1) * (len(STOPS) - 1)
    i = min(int(x), len(STOPS) - 2)
    return tuple(round(a + (b - a) * (x - i)) for a, b in zip(STOPS[i], STOPS[i + 1]))


def until(epoch):
    if not epoch:
        return ''
    m = max(0, round((epoch - time.time()) / 60))
    d, m = divmod(m, 1440)
    h, m = divmod(m, 60)
    return 'resets in ' + ('%dd %dh' % (d, h) if d else '%dh %dm' % (h, m) if h else '%dm' % m)


def rows(accts):
    """What ccdm lists: every account that answered, one row per real account."""
    out = []
    for a in accts:
        if 'five' not in a:
            continue  # did not answer (revoked, switched off, offline): nothing to choose
        # The keychain login is often the same account as one of the added tokens: one_account (same organisation,
        # the same numbers and the same weekly reset). Two people in one team at their limit read the same numbers,
        # so only the reset tells them apart (16 Dec 2026: Pranav and Storage, both full, showed as one row).
        twin = next((r for r in out if r['blocked'] == a['blocked'] and one_account(r, a)), None)
        if twin is None:
            out.append(dict(a))
            continue
        twin['also'] = twin.get('also', ()) + (a['key'],) + a.get('also', ())  # (still the primary under either key)
        if twin['key'] == 'main':
            twin['label'] = a['label']  # keep the fuller keychain login, name the row by its owner
    return out


def press(rws, at, key):
    """One key -> (highlighted row, 'go' | 'quit' | None). A row at its limit cannot be landed on."""
    free = [i for i, r in enumerate(rws) if not r['blocked']]
    if key in ('up', 'k', 'down', 'j'):
        return free[(free.index(at) + (-1 if key in ('up', 'k') else 1)) % len(free)], None
    if key == 'enter':
        return at, 'go'
    if key in ('esc', 'q'):
        return at, 'quit'
    if len(key) == 1 and key in '123456789' and int(key) - 1 in free:
        return int(key) - 1, 'go'
    return at, None


def bar(used, width):
    """A usage bar as (text, style) pieces: gradient fill, a fractional tip, then the track."""
    cells = min(max(used, 0), 1) * width
    full = int(cells)
    part = EIGHTHS[int((cells - full) * 8)]
    out = []
    for i in range(full):
        c = colour(heat(int(i / width * 24) / 23))
        if out and out[-1][1] == c:
            out[-1] = (out[-1][0] + '█', c)
        else:
            out.append(('█', c))
    if part:
        out.append((part, colour(heat(max(used, 0.01))) + ';' + colour(TRACK, back=True)))
    out.append((('░' if PLAIN else '█') * (width - full - (1 if part else 0)), colour(TRACK)))
    return out


def marked(rws, who='ccd', only=None):
    """The row the list marks and opens on: the one ccd is likeliest to pick; for Codex (cx) the one with most room.
    `only`: the accounts a chat may go to (ccdr, cxr: not back onto the one it stopped on), when any is listed."""
    free = [r for r in rws if not r['blocked']]
    free = [r for r in free if r['key'] in only] or free if only else free
    return best(free, chance=None) if who == 'ccd' else max(free, key=room, default=None)


def frame(rws, at, cols, lines, who='ccd', only=None):
    """The whole screen as lines of (text, style) pieces: a card per account, or one line each if short."""
    pick = marked(rws, who, only)
    first = primary() if who == 'ccd' else None
    teal, dim, bold = colour(STOPS[0]), '2', '1'
    tall = lines >= 4 * len(rws) + 5
    width = max(10, min(28, cols - 46))
    out = [[], [('  ✦  ', teal), ('Which account for this chat?', bold)], []]
    for i, r in enumerate(rws):
        on, off = i == at, r['blocked']
        head = [('  ❯ ' if on else '    ', teal + ';1'), ('%d  ' % (i + 1), dim if off else teal if on else ''),
                (r['label'], dim if off else bold if on else '')]
        head += [('   primary', dim)] if is_primary(r, rws, first) else []
        note = [('   at its limit', dim)] if off else [('   not checked', dim)] if r.get('unchecked') else \
            [("   ccd's pick" if who == 'ccd' else '   most room', teal)] if r is pick else []
        if r.get('remembered'):
            note = note + [('   from %s' % ago(time.time() - r['remembered']), dim)]
        limits = limits_of(r)
        if r.get('unchecked'):
            out += [head + note] + ([[('       signs in again as a chat starts on it', dim)], []] if tall else [])
            continue
        if not tall:
            out.append(head + note + [('   ' + ' · '.join('%s %d%%' % (n, round(u * 100)) for n, u, _ in limits), dim)])
            continue
        out.append(head + note)
        for name, used, reset in limits:
            out.append([('       %s  ' % name, dim)] + bar(used, width)
                       + [(' %3d%%' % round(used * 100), colour(heat(max(used, 0.01))) + ';1'),
                          ('  ·  ' + until(reset) if reset else '', dim)])
        out.append([])
    if not tall:
        out.append([])
    out.append([('  ↑ ↓ move  ·  Enter start  ·  or press its number  ·  Esc cancel', dim)])
    return out


def paint(pieces, cols):
    """Pieces -> one terminal line, cut at the screen edge so nothing wraps."""
    left, out = cols - 1, ''
    for text, style in pieces:
        text = text[:max(left, 0)]
        left -= len(text)
        if text:
            out += '\x1b[%sm%s\x1b[0m' % (style, text) if style and not PLAIN else text
    return out


# ---- ccdr (`ccd --carry`): carry a chat over to another account ---------------------------------------
# A chat is a file on this Mac (~/.claude/projects/<start folder>/<id>.jsonl) and belongs to no account:
# `claude --resume <id>` started with another account's token reopens the very same chat, nothing summarised.
PROJECTS = os.path.expanduser('~/.claude/projects')
LIVE = os.path.expanduser('~/.claude/sessions')  # one <pid>.json per chat open in a window right now
RECENT = 48 * 3600  # chats untouched for longer are not listed (`ccdr <id>` still reaches them)
TAIL = 1 << 20  # only the end of a chat file is read: they grow past 100 MB
NUDGE = ('Carry on from where you stopped. Your last turn was cut off because its account could not go on (a usage '
         'limit, or Claude Code switched off for that account), and this chat has now been '
         'reopened on a different account with the same history. If my last message was never answered, answer it '
         'now. Anything that was still running at that moment (background helpers, background commands, timers) '
         'has ended: use the results that had already come back, check on the rest, and restart only what had '
         'not finished or is still needed (a preview server, for example).')
# A copy opened while the first window is still up: that window still owns whatever it left running.
NUDGE_COPY = ('Carry on from where you stopped. Your last turn was cut off because its account could not go on (a '
              'usage limit, or Claude Code switched off for that account). This is a copy of that '
              'chat, reopened on a different account with the same history; the first window is still open. If my '
              'last message was never answered, answer it now. Background helpers, commands and timers that were '
              'started before belong to that first window and may still be running there: do not assume they stopped, '
              'and check (their output files, the running processes) before starting any of them a second time.')
LIMITS = ('usage_limit_reached', 'model_requires_usage_credits')  # the whole account is used up, or one model on it
# "Your organization has disabled Claude subscription access for Claude Code": that account cannot go on either, so the
# chat is moved just as at a limit. It came mid-chat on an account that had worked all day (27 Nov 2026).
OFF = ('oauth_org_not_allowed',)


def running(pid, started=None):
    """Is this the same program that wrote the window file? (A leftover file's number can be reused.)"""
    try:
        os.kill(pid, 0)
    except PermissionError:
        pass  # alive, someone else's
    except (OSError, OverflowError):
        return False
    if started:
        try:
            now = subprocess.run(['/bin/ps', '-p', str(pid), '-o', 'lstart='], capture_output=True, text=True,
                                 timeout=3, env={'TZ': 'UTC', 'LC_ALL': 'C'}).stdout
            if now.split() and now.split() != started.split():
                return False
        except Exception:
            pass
    return True


def open_chats():
    """Chats open in a window right now: {chat id: {'pid', 'name', 'status'}}."""
    out = {}
    try:
        names = os.listdir(LIVE)
    except OSError:
        return out
    for name in names:
        if not name.endswith('.json'):
            continue
        d = None
        for last_try in (False, True):  # claude rewrites these files in place: one caught half-written is read again
            try:
                with open(os.path.join(LIVE, name)) as f:
                    d = json.load(f)
                break
            except OSError:
                break
            except ValueError:
                if not last_try:
                    time.sleep(0.05)
        try:
            pid, sid = d['pid'], d['sessionId']
        except Exception:
            continue
        if isinstance(pid, int) and sid and running(pid, d.get('procStart')):
            out[sid] = {'pid': pid, 'name': d.get('name'), 'status': d.get('status'), 'started': d.get('procStart')}
    return out


def env_of(pid, name):
    """One CCD_… value from that process's environment, or None. Nothing else of it is kept or shown."""
    try:
        env = subprocess.run(['/bin/ps', 'eww', '-p', str(pid), '-o', 'command='], capture_output=True, text=True,
                             timeout=3).stdout
    except Exception:
        return None
    found = re.search(r'(?:^|\s)%s=(\w+)' % re.escape(name), env)
    return found.group(1) if found else None


def account_of(pid):
    """The account ccd started that window on."""
    return env_of(pid, 'CCD_ACCOUNT')


def behind_of(pid):
    """The ccd that stays behind that chat (its process number), or None if nothing does."""
    boss = env_of(pid, 'CCD_BEHIND')
    return int(boss) if boss and boss.isdigit() else None


def when_of(d):
    try:
        return datetime.datetime.fromisoformat(d['timestamp'].replace('Z', '+00:00')).timestamp()
    except Exception:
        return None


def words_of(message):
    """The plain words of a chat line; '' for tool traffic."""
    c = message.get('content')
    if isinstance(c, str):
        return c
    if isinstance(c, list):
        return ' '.join(b.get('text') or '' for b in c if isinstance(b, dict) and b.get('type') == 'text')
    return ''


def read_chat(path, any_kind=False, tail=None):
    """One saved chat -> its name, his last words, where it began, and whether it stopped at a usage limit.
    None for a file that is not a chat of his (run by a script, empty, unreadable) unless any_kind."""
    try:
        size, mtime = os.path.getsize(path), os.path.getmtime(path)
        with open(path, 'rb') as f:
            head = f.read(1 << 16)
            f.seek(max(0, size - (tail or TAIL)))
            lines = f.read().split(b'\n')
    except OSError:
        return None
    if size > (tail or TAIL):
        lines = lines[1:]  # the first piece starts mid-line
    c = {'id': os.path.basename(path)[:-len('.jsonl')], 'path': path, 'limited': False, 'why': None, 'when': mtime,
         'open': None}
    ai = custom = last = typed = entry = seen = later = goal = None
    for raw in lines:
        if not raw.strip():
            continue
        try:
            d = json.loads(raw)
        except ValueError:
            continue
        if not isinstance(d, dict):
            continue
        kind = d.get('type')
        if kind == 'ai-title':
            ai = d.get('aiTitle') or ai
        elif kind == 'custom-title':
            custom = d.get('customTitle') or custom
        elif kind == 'last-prompt':
            last = d.get('lastPrompt') or last
        goal = goal_line(d).get('condition') or goal
        entry = d.get('entrypoint') or entry
        later = later or d.get('cwd')
        if kind not in ('user', 'assistant') or d.get('isSidechain'):
            continue  # helper-agent lines say nothing about the chat itself
        m = d.get('message') if isinstance(d.get('message'), dict) else {}
        text = words_of(m)
        seen = when_of(d) or seen
        if kind == 'user':
            if text.strip() and not text.lstrip().startswith('<') and not d.get('isMeta'):
                typed = text
        elif d.get('isApiErrorMessage'):
            if d.get('error') in OFF:
                c['limited'], c['why'], c['when'] = True, 'off', when_of(d) or mtime
            elif d.get('apiError') in LIMITS or (d.get('error') == 'rate_limit'
                                                 and re.search(r'you.ve (hit|reached) your .*limit', text.lower())):
                c['limited'], c['why'], c['when'] = True, 'limit', when_of(d) or mtime
        elif m.get('model') != '<synthetic>':
            c['limited'] = False  # it answered after the limit: it has carried on since
    if not c['limited']:
        c['when'] = seen or mtime
    tidy = lambda t: ' '.join(t.split()) if isinstance(t, str) else None
    c['said'] = tidy(last) or tidy(typed)
    c['title'] = tidy(custom) or tidy(ai) or c['said']
    if not c['title']:  # begun with /goal: Claude Code gives it no title and no last prompt
        for raw in [] if goal else head.split(b'\n'):
            try:
                goal = goal or goal_line(json.loads(raw)).get('condition')
            except ValueError:  # the last piece ends mid-line
                pass
        if goal:
            try:
                c['title'] = tidy(his_goal(goal))
            except OSError:  # its start page is gone
                c['title'] = tidy(goal_apart(goal)[0])
    began = re.search(rb'"cwd":"((?:[^"\\]|\\.)*)"', head)  # the folder it began in; later lines follow its `cd`s
    try:
        c['cwd'] = json.loads(b'"' + began.group(1) + b'"') if began else later
    except ValueError:
        c['cwd'] = later
    if any_kind:
        c['title'] = c['title'] or c['id']
        return c
    if not c['title'] or (entry or '').startswith('sdk'):
        return None
    return c


def folders():
    try:
        return [e.path for e in os.scandir(PROJECTS) if e.is_dir()]
    except OSError:
        return []


def chats(now=None):
    """His recent chats: the ones that stopped at a limit first (latest stop first), then the rest, newest first."""
    now = now or time.time()
    out = []
    for folder in folders():
        if any(bot in os.path.basename(folder) for bot in SKIP):
            continue
        try:
            files = [e.path for e in os.scandir(folder)
                     if e.name.endswith('.jsonl') and e.is_file() and now - e.stat().st_mtime < RECENT]
        except OSError:
            continue
        out += [c for c in map(read_chat, files) if c]
    live = open_chats() if out else {}
    for c in out:
        c['open'] = live.get(c['id'])
    return sorted(out, key=lambda c: (not c['limited'], -c['when']))


def find_chat(sid):
    """The chat with exactly this id, however old; None if there is none (never a near match)."""
    if not re.fullmatch(r'[A-Za-z0-9_-]+', sid or ''):
        return None
    for folder in folders():
        path = os.path.join(folder, sid + '.jsonl')
        try:
            there = sid + '.jsonl' in os.listdir(folder)  # the disk ignores capitals; an id does not
        except OSError:
            continue
        if there and os.path.isfile(path):
            c = read_chat(path, any_kind=True)
            if c:
                c['open'] = open_chats().get(sid)
                return c
    return None


def ago(secs):
    m = int(secs // 60)
    if m < 1:
        return 'just now'
    if m < 60:
        return '%d min ago' % m
    h = m // 60
    if h < 24:
        return '%d h ago' % h
    return 'yesterday' if h < 48 else '%d days ago' % (h // 24)


def shown(chs, lines):
    """How many chats the list shows at once: what fits (three lines each), never more than the nine number keys."""
    return max(1, min(9, len(chs), (lines - 5) // 3))


def scroll(total, at, top, n):
    """The first row on screen, moved just enough to keep the highlighted one in view."""
    top = at if at < top else at - n + 1 if at >= top + n else top
    return max(0, min(top, total - n))


def press_chat(total, at, key, top=0, n=None):
    """One key on the chat list -> (highlighted row, 'go' | 'quit' | None). Arrows reach every chat; a number
    means the row with that number on screen."""
    n = total if n is None else n
    if key in ('up', 'k'):
        return (at - 1) % total, None
    if key in ('down', 'j'):
        return (at + 1) % total, None
    if key == 'enter':
        return at, 'go'
    if key in ('esc', 'q'):
        return at, 'quit'
    if key and len(key) == 1 and key in '123456789' and int(key) <= min(n, total - top):
        return top + int(key) - 1, 'go'
    return at, None


def cut(text, width):
    return text if len(text) <= width else text[:max(width - 1, 0)] + '…'


def chat_frame(chs, at, cols, lines, now, top=0):
    """The ccdr list as lines of (text, style) pieces: name + when it stopped, then his last words + folder."""
    teal, warm, dim, bold = colour(STOPS[0]), colour(STOPS[4]), '2', '1'
    home = os.path.expanduser('~')
    n = shown(chs, lines)
    out = [[], [('  ✦  ', teal), ('Which chat do you want to carry on?', bold)], []]
    for i, c in enumerate(chs[top:top + n]):
        on = top + i == at
        stop = 'stopped: account switched off · ' if c.get('why') == 'off' else 'stopped at its limit · '
        note = '   ' + (stop if c['limited'] else '') + ago(now - c['when'])
        out.append([('  ❯ ' if on else '    ', teal + ';1'), ('%d  ' % (i + 1), teal if on else ''),
                    (cut(c['title'], max(12, cols - 8 - len(note))), bold if on else ''),
                    (note, warm if c['limited'] else dim)])
        where = c.get('cwd') or ''
        where = '~' + where[len(home):] if where.startswith(home) else where
        where = where if len(where) <= 40 else '…' + where[-39:]  # a deep folder: its end says the most
        tail = ('  ·  open in another window' if c.get('open') else '') + ('  ·  ' + where if where else '')
        said = c.get('said') if c.get('said') != c['title'] else None  # unnamed chat: the name is already his words
        said = '“%s”' % cut(said, max(12, cols - 10 - len(tail))) if said else ''
        out.append([('       ' + said + (tail if said else tail[5:]), dim)])
        out.append([])
    if len(chs) > n:
        out.append([('  %d more · ↑ ↓ scrolls to them' % (len(chs) - n), dim)])
    out.append([('  ↑ ↓ move  ·  Enter carry on  ·  or press its number  ·  Esc cancel', dim)])
    return out


def waiting(key, is_open):
    """The wait screen, one look: 'copy' (he pressed c), 'quit', 'same' (the other window has closed) or None."""
    if key == 'c':
        return 'copy'
    if key in ('esc', 'q'):
        return 'quit'
    return None if is_open else 'same'


def wait_frame(chat, cols=80, who='claude'):
    """Shown when the chat he picked is still open in another window: two windows must not write one chat.
    Wrapped to the window, so no instruction is ever cut short."""
    teal, warm, dim, bold = colour(STOPS[0]), colour(STOPS[4]), '2', '1'
    live = chat.get('open') or {}
    end = ' is still open in another window' + (' (%s)' % live['name'] if live.get('name') else '')
    width = max(30, cols - 1)

    def para(text, style='', lead='     '):
        return [[(lead + line, style)] for line in textwrap.wrap(text, max(20, width - len(lead)))]

    out = [[], [('  ✦  ', teal), ('“%s”' % cut(chat['title'], max(12, width - 7 - len(end))), bold), (end, '')], []]
    keys = '/quit, or Ctrl-C twice' if who == 'codex' else 'Esc, then Ctrl-C twice'
    out += para('A chat can only run in one place at a time. Close it there (%s) and it carries on here by itself.'
                % keys)
    if live.get('status') in ('shell', 'busy'):
        out += para('It has something still running. Closing that window stops it.', warm)
    out += [[], [('     c    ', teal), ('open a copy here and leave that window as it is', '')]]
    if chat.get('limited') and who == 'claude' and chat.get('why') != 'off':  # switched off: nothing resets, nothing restarts
        out += para('That window starts again by itself when its limit resets. To stop that, press Esc in that '
                    'window.', dim, '          ')
    out += [[('     Esc  ', teal), ('cancel', '')], [], [('     Waiting for that window to close…', dim)]]
    return out


def carry_chat(given):
    """`ccdr`: the chat he wants carried over: the one with this id, or his pick from the list. Exits if none."""
    if given:
        chat = find_chat(given)
        if chat is None:  # an id that matches nobody: say so, never guess a near one
            sys.exit('ccdr: no chat with the id %s on this Mac. Nothing started.' % given)
    else:
        found = chats()
        if not found:
            sys.exit('ccdr: no chat from the last two days to carry on. Nothing started.')
        try:
            menu = Menu('Looking at your chats…')
        except (OSError, termios.error):
            sys.exit("ccdr: no terminal to ask in. Nothing started. Give the chat's id: ccdr <id>")
        try:
            chat = menu.choose_chat(found)
        except KeyboardInterrupt:
            chat = None
        finally:
            menu.close()
        if chat is None:
            sys.exit(130)  # he backed out: start nothing
    chat['open'] = open_chats().get(chat['id'])  # as it is now, not as it was when the list was drawn
    if chat['limited'] and chat['open']:
        chat['account'] = account_of(chat['open']['pid'])
    return chat


def others(accts, was):
    """The accounts that are not the one called `was`, nor that same account under its other name (the keychain
    login is often one of the added tokens: same organisation and the same figures)."""
    old = next((a for a in accts if a['key'] == was), None)

    def same(a):
        return a['key'] == was or bool(old and 'five' in old and 'five' in a and a.get('org') and a['org'] == old.get('org')
                                       and abs(a['five'] - old['five']) < 0.02 and abs(a['week'] - old['week']) < 0.02)
    return [a for a in accts if not same(a)]


def elsewhere(ok, accts, chat):
    """A chat that stopped at a limit does not reopen on the account it stopped on while another has room: a limit
    on one model does not show in the overall figures, so that account can look like the emptiest."""
    if not (chat['limited'] and chat.get('account')):
        return ok
    rest = others(accts, chat['account'])
    return [a for a in ok if a in rest] or ok


def carry_words(chat, extra):
    """An account with room is known. Make sure the chat is open nowhere else, then: the words that make claude
    reopen it. Exits if he backs out."""
    copy = False
    live = open_chats().get(chat['id'])  # once more: checking the accounts and his choosing took time
    if live and os.environ.get('CCD_DRY_RUN'):
        print('ccd: dry run, that chat is still open in another window; a real run waits for it to close',
              file=sys.stderr)
    elif live:
        chat['open'] = live
        try:
            menu = Menu('Looking at your chats…')
        except (OSError, termios.error):
            sys.exit('ccdr: that chat is still open in another window and there is no terminal to ask in. '
                     'Close that window, then try again. Nothing started.')
        boss = behind_of(live['pid'])  # the ccd behind that chat may close it and reopen it there by itself
        try:  # the window's own processes are watched, not its file: a file can be caught mid-rewrite
            how = menu.wait(chat, lambda: running(live['pid'], live.get('started')) or bool(boss and running(boss)))
        except KeyboardInterrupt:
            how = None
        finally:
            menu.close()
        if how is None:
            sys.exit(130)
        copy = how == 'copy'
        if not copy:
            time.sleep(0.7)  # the window that just closed is still writing its last lines
    if chat.get('cwd') and os.path.isdir(chat['cwd']):
        os.chdir(chat['cwd'])  # claude keeps a chat under the folder it began in
    print('ccdr: carrying on “%s”%s' % (cut(chat['title'], 58), ' as a copy' if copy else ''), file=sys.stderr)
    # His own words after the id go to claude as they are; the carry-on note is only sent when he gave none.
    light = light_start(chat['id'], chat.get('path') or chat_path(chat['id']),
                        'limit' if chat['limited'] else 'picked', copy=copy, extra=extra)
    if light:
        return [light]
    note = [NUDGE_COPY if copy else NUDGE] if chat['limited'] and not extra else []
    return ['--resume', chat['id']] + (['--fork-session'] if copy else []) + note + extra


# ---- light moves (13 Dec 2026): a big chat carries on as a fresh chat that reads a short start page ----------
# His words: "when CCDR hits it, which is from CCD to new chat, that's the time where I am worried. It has to read the
# full chat again ... we should save the old file into a old chat markdown, and as a rule, allow it to search through
# ... whenever it needs." Reopening a chat on another account re-reads all of it at cache-write price (32 moves on his
# Mac, 2-12 Dec: 100K-840K tokens each), and every step after re-reads it again. So past LIGHT_MIN the whole chat is
# saved as a plain file, a short start page is written beside it, and the new chat starts from that page alone.
# Nothing here calls a model: the page is cut from the chat file itself. Any fault = the old way, the whole chat.
OLD_CHATS = os.path.join(HOME, 'old-chats')
LIGHT_MIN = 150000  # tokens in the chat's last request: a smaller chat is reopened whole (cheap, nothing lost)
KEEP_OLD_CHATS = 30 * 86400  # saved chats older than this are deleted when a new one is saved
START_CAP = 70000  # characters in the start page (~20K tokens): one Read, under its 25K-token limit
HIS_CAP, HIS_EACH = 30000, 4000  # his messages on the page: all of them, each and all together cut to these
TAIL_CAP = 30000  # the end of the chat, word for word
SUMMARY_CAP = 16000  # the summary Claude Code wrote when the chat was last compacted
OUT_CAP = {'Bash': 1500, 'Read': 300, 'Agent': 6000, 'Task': 6000}  # characters of a tool's output kept in the saved
OUT_EACH = 800  # chat (a helper's report nearly whole); other tools: OUT_EACH
LIGHT_MARK = 'ccd started this chat fresh'  # in the first message of a chat that began from a start page
RULE = """## When to look in the earlier chat
The whole earlier chat is saved word for word (his messages, your replies, every command and the start of its
output). Search it with grep for a few words and read only the parts that match; never read it whole. Search it
before you:
1. do something it may already have done or decided (a fix, a file, a message sent, a build, a choice he made), so
   nothing is redone or undone blind;
2. answer anything about what was said, decided, tried or found earlier that this page does not show;
3. act on something he mentions that is not on this page ("like I said", "that one", a name, a link, a number);
4. say a piece of work is done: check his asks below and what the earlier chat already checked;
5. hit an error or a wall: see whether the earlier chat met it and how it got past.
Otherwise work from this page and leave the earlier chat closed. If a search finds nothing, say what is missing
instead of guessing."""


def light_on():
    """Light moves unless the settings say "light_moves": false or CCD_FULL_MOVE=1 asks for the whole chat."""
    return settings().get('light_moves', True) is not False and os.environ.get('CCD_FULL_MOVE') != '1'


def chat_tokens(path):
    """How many tokens the chat's last request carried (what a reopened chat re-reads); 0 if not known."""
    try:
        size = os.path.getsize(path)
        with open(path, 'rb') as f:
            f.seek(max(0, size - TAIL))
            lines = f.read().split(b'\n')
    except OSError:
        return 0
    for raw in reversed(lines):
        if b'"usage"' not in raw or not raw.startswith(b'{"parentUuid"'):
            continue
        try:
            d = json.loads(raw)
        except ValueError:
            continue
        u = (d.get('message') or {}).get('usage') if d.get('type') == 'assistant' and not d.get('isSidechain') else None
        if isinstance(u, dict):
            n = sum(u.get(k) or 0 for k in ('input_tokens', 'cache_read_input_tokens', 'cache_creation_input_tokens'))
            if n:
                return n
    return 0


def clock(d):
    t = when_of(d)
    return time.strftime('%d %b %H:%M', time.localtime(t)) if t else ''


def clip(text, cap, note='cut'):
    """At most cap characters: the start and the end, with how much was left out between."""
    text = text or ''
    if len(text) <= cap:
        return text
    head = cap * 2 // 3
    return '%s\n… (%s: %d characters left out) …\n%s' % (text[:head], note, len(text) - cap, text[-(cap - head):])


def tool_line(block):
    """One tool call as a short line: what it ran, read or changed."""
    name, inp = block.get('name') or '?', block.get('input') if isinstance(block.get('input'), dict) else {}
    what = (inp.get('command') or inp.get('file_path') or inp.get('path') or inp.get('pattern') or inp.get('url')
            or inp.get('query') or inp.get('description') or inp.get('prompt') or inp.get('skill'))
    if not isinstance(what, str):
        what = json.dumps(inp, ensure_ascii=False)
    return '→ %s: %s' % (name, ' '.join(clip(what, 400).split()) if name != 'Bash' else clip(what, 600))


def result_text(block):
    c = block.get('content')
    if isinstance(c, str):
        return c
    if isinstance(c, list):
        return '\n'.join(b.get('text') or '' if b.get('type') == 'text' else '[%s]' % b.get('type')
                         for b in c if isinstance(b, dict))
    return ''


OPENING = (r'(?:\(ccd moved this chat .*?\) )?\(' + re.escape(LIGHT_MARK)  # (an account's name may hold a ")": Work ($200))
           + r' from chat [A-Za-z0-9_-]+, to save usage\.\) Open (.+?/old-chats/([A-Za-z0-9_-]+)\.start\.md) ')
OPENER = re.compile('^' + OPENING)
MOVE_NOTE = '(ccd moved this chat '  # the note an older, whole-chat move sent as its first words: not his
# A running /goal (30 Dec 2026): Claude Code brings it back only with --resume, so a fresh chat sets it again: the first
# message is then "/goal <his goal>", an empty line, and the usual opener.
GOAL_MAX = 4000  # characters Claude Code takes as a goal
GOAL_COMMAND = re.compile(r'^<command-name>/goal</command-name>.*?<command-args>(.*)</command-args>$', re.S)
GOAL_ON_PAGE = 'Everything under "## The goal" on the start page named below is done, and this chat shows it.'
GOAL_HEAD = '## The goal (he set it with /goal; it was still running when the chat stopped)'
GOAL_NOTE_END = " (ccd's note ends here: the goal is only what comes before it.)"
GOAL_IDLE = ' Its /goal (on that page) is not running in this chat: tell me so, and that /goal sets it again.'


def goal_line(d):
    """What Claude Code wrote about a /goal in this chat line, or {}."""
    a = d.get('attachment') if isinstance(d, dict) else None
    return a if isinstance(a, dict) and a.get('type') == 'goal_status' and isinstance(a.get('condition'), str) else {}


def goal_apart(text):
    """A goal as Claude Code has it -> (his goal, the opener ccd put after it, or '')."""
    found = None
    for found in re.finditer('\n\n' + OPENING, text):
        pass
    return (text[:found.start()], text[found.start() + 2:]) if found else (text, '')


def page_goal(start):
    """The goal that was running, from a start page, or None."""
    with open(start, newline='') as f:  # only ccd's own part of the page: a summary or a message further down may quote one
        top = re.split(r'^## (?:Where things stood at the last|His messages, in order)', f.read(), maxsplit=1, flags=re.M)[0]
    goal = []
    for l in top.partition('\n' + GOAL_HEAD + '\n')[2].split('\n'):
        if not l.startswith('> '):
            break
        goal.append(l[2:])
    return '\n'.join(goal) or None


def his_goal(condition):
    """His goal, from one that may hold ccd's opener, or only point to the start page (then read from there)."""
    goal, opener = goal_apart(condition)
    if goal == GOAL_ON_PAGE and opener:
        return page_goal(OPENER.match(opener).group(1))
    return goal.strip()


def with_goal(goal, msg):
    for words in (goal, GOAL_ON_PAGE):
        whole = '%s\n\n%s%s' % (words, msg, GOAL_NOTE_END)
        if len(whole) <= GOAL_MAX:
            return '/goal ' + whole
    return msg + GOAL_IDLE


def his_words(d, m):
    """His own words in a chat line: typed, or typed while Claude was busy (a queued line). Else None."""
    if d.get('type') == 'attachment':
        a = d.get('attachment') if isinstance(d.get('attachment'), dict) else {}
        if a.get('type') != 'queued_command' or a.get('commandMode') != 'prompt' or \
                (a.get('origin') or {}).get('kind') != 'human':
            return None
        text = words_of({'content': a.get('prompt')}).strip()
    else:
        if d.get('isMeta') or d.get('isCompactSummary') or (d.get('origin') or {}).get('kind') != 'human':
            return None
        text = words_of(m).strip()
    return text if text and not text.startswith(MOVE_NOTE) else None


def new_file(path):
    return open(os.open(path, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600), 'w')


def save_old_chat(sid, path):
    """The whole chat as a plain file (old-chats/<id>.md) and its start page (old-chats/<id>.start.md).
    Returns (record, start, title) or None. Reads the chat file once, line by line: they pass 100 MB.
    Leaves no half-written file behind, whatever happens."""
    os.makedirs(OLD_CHATS, mode=0o700, exist_ok=True)
    record, start = os.path.join(OLD_CHATS, sid + '.md'), os.path.join(OLD_CHATS, sid + '.start.md')
    temps = [p + '.%d.tmp' % os.getpid() for p in (record, record + '.body', start)]
    try:
        return save_old_chat_into(sid, path, record, start, *temps)
    finally:
        for t in temps:
            try:
                os.unlink(t)
            except OSError:
                pass


def save_old_chat_into(sid, path, record, start, record_tmp, body_tmp, start_tmp):
    his, tail, files, names, titles = [], [], [], {}, {}
    summary = todos = earlier_start = cwd = goal = None
    first = last = None
    off = cleared = False  # off: the last line said the account was switched off: Claude Code then clears the goal by itself
    tail_len = 0
    opening = True  # the chat's first user line may be the opener of a fresh start (it began from a start page)

    def keep(piece):  # the end of the chat, word for word, for the start page
        nonlocal tail_len
        tail.append(piece)
        tail_len += len(piece)
        while tail_len > TAIL_CAP and len(tail) > 1:
            tail_len -= len(tail.pop(0))

    with open(path, 'rb') as src, new_file(body_tmp) as out:
        for raw in src:
            if raw.startswith(b'{"type":"'):  # titles, request copies, modes: never part of the talk
                if raw.startswith((b'{"type":"ai-title"', b'{"type":"custom-title"')):
                    try:
                        d = json.loads(raw)
                    except ValueError:
                        continue
                    if isinstance(d, dict):
                        titles[d.get('type')] = d.get('customTitle') or d.get('aiTitle') or titles.get(d.get('type'))
                continue
            try:
                d = json.loads(raw)
            except ValueError:
                continue
            if not isinstance(d, dict) or d.get('isSidechain') or d.get('type') not in ('user', 'assistant', 'attachment'):
                continue
            m = d.get('message') if isinstance(d.get('message'), dict) else {}
            if d['type'] == 'attachment':  # only his words typed while Claude was busy, and his goal
                a = goal_line(d)
                if a:
                    cleared = bool(off and a.get('met') and a.get('sentinel'))
                    if not cleared:
                        goal = None if a.get('met') or a.get('failed') else a['condition']
                    continue
                said = his_words(d, m)
                if said is not None:
                    his.append('[%s] %s' % (clock(d), clip(said, HIS_EACH, 'cut, the whole message is in the earlier chat')))
                    piece = '\n## %s · Udayan (typed while Claude was working)\n%s\n' % (clock(d), said)
                    out.write(piece)
                    keep(piece)
                continue
            off = d['type'] == 'assistant' and bool(d.get('isApiErrorMessage')) and d.get('error') in OFF
            if cleared and d['type'] == 'assistant' and not d.get('isApiErrorMessage') and m.get('model') != '<synthetic>':
                goal, cleared = None, False  # Claude has answered since: the chat went on without the goal
            cwd = cwd or d.get('cwd')
            first, last = first or clock(d), clock(d) or last
            content = m.get('content')
            blocks = content if isinstance(content, list) else []
            if d['type'] == 'user':
                text = words_of(m)
                if d.get('isCompactSummary'):
                    summary = text
                    out.write('\n## %s · Summary Claude Code wrote when this chat was compacted\n%s\n' % (clock(d), summary))
                    continue
                if opening and text.strip() and not d.get('isMeta'):
                    opening = False
                    command = GOAL_COMMAND.match(text.strip())
                    found = OPENER.match(goal_apart(command.group(1))[1] if command else text.strip())
                    if found and os.path.dirname(found.group(1)) == OLD_CHATS:
                        earlier_start = found.group(1)
                        out.write('\n· %s · ccd started this chat fresh from %s\n' % (clock(d), found.group(1)))
                        continue
                said = his_words(d, m)
                if said is not None:
                    his.append('[%s] %s' % (clock(d), clip(said, HIS_EACH, 'cut, the whole message is in the earlier chat')))
                    piece = '\n## %s · Udayan\n%s\n' % (clock(d), said)
                    out.write(piece)
                    keep(piece)
                elif not d.get('isMeta') and text.strip():
                    out.write('\n· %s · note to Claude: %s\n' % (clock(d), ' '.join(clip(text, 600).split())))
                for b in blocks:
                    if isinstance(b, dict) and b.get('type') == 'tool_result':
                        name = names.get(b.get('tool_use_id'), '')
                        piece = '  ⎿ %s\n' % clip(result_text(b), OUT_CAP.get(name, OUT_EACH)).replace('\n', '\n    ')
                        out.write(piece)
                        keep(piece)
                continue
            for b in blocks:
                if not isinstance(b, dict):
                    continue
                if b.get('type') == 'text' and isinstance(b.get('text'), str) and b['text'].strip():
                    piece = '\n### %s · Claude\n%s\n' % (clock(d), b['text'].strip())
                elif b.get('type') == 'tool_use':
                    names[b.get('id')] = b.get('name')
                    inp = b.get('input') if isinstance(b.get('input'), dict) else {}
                    if b.get('name') in ('Edit', 'Write', 'NotebookEdit', 'MultiEdit') and isinstance(inp.get('file_path'), str):
                        files.append(inp['file_path'])
                    if b.get('name') == 'TodoWrite' and isinstance(inp.get('todos'), list):
                        todos = inp['todos']
                    piece = tool_line(b) + '\n'
                else:
                    continue  # thinking: never saved
                out.write(piece)
                keep(piece)
    if first is None:
        return None
    if goal:
        goal = his_goal(goal)
    title = titles.get('custom-title') or titles.get('ai-title') or (his[0][his[0].find(']') + 2:] if his else goal or sid)
    title = ' '.join(str(title).split())[:80]
    size = chat_tokens(path)
    earlier, his_before = [], ''
    if earlier_start:
        try:
            with open(earlier_start) as f:
                page = f.read()
            mine = re.escape(OLD_CHATS + os.sep)
            earlier = re.findall(r'^  - (%s[A-Za-z0-9_-]+\.md)$' % mine, page, re.M)
            part = re.search(r'^## His messages, in order, word for word\n(.*?)(?=^## (?:Task list when it stopped|'
                             r'Files changed in that chat|The end of that chat)|\Z)', page, re.M | re.S)
            his_before = part.group(1).strip() if part else ''
        except OSError:
            pass
    chain = [record] + [e for e in earlier if e != record]
    head = '# Earlier chat: %s\nChat %s, begun in %s, %s to %s. Saved by ccd when it carried this chat over to a fresh\n' \
           'start. The raw chat file is %s\n' % (title, sid, cwd or '?', first, last, path)
    if earlier:
        head += 'This chat itself carried on from older ones, saved as:\n%s\n' % '\n'.join('  - ' + e for e in earlier)
    with open(body_tmp) as f, new_file(record_tmp) as out:
        out.write(head + '\n---\n')
        shutil.copyfileobj(f, out)

    his_text = '\n\n'.join(his)
    if his_before:
        his_text = his_before + '\n\n(… then, in the chat that was just saved:)\n\n' + his_text
    if len(his_text) > HIS_CAP:  # the first ask and the latest ones matter most
        his_text = clip(his_text, HIS_CAP, 'his messages cut here; all of them are in the earlier chat')
    seen, changed = set(), []
    for p in reversed(files):
        if p not in seen:
            seen.add(p)
            changed.append(p)
    parts = ['# Carrying on: %s' % title,
             'This chat ran out of room on its account, and ccd started you fresh on another one instead of reloading the '
             'whole chat (%s tokens), to save usage. Nothing is lost: the whole earlier chat is saved (every message '
             'word for word, every command with the start of its output) at:\n%s'
             % ('{:,}'.format(size) if size else 'a large number of',
                '\n'.join('  - ' + c for c in chain) + ('\n(the first is the chat that just stopped; the others are '
                                                         'older chats it carried on from)' if len(chain) > 1 else '')),
             'It began in %s.' % (cwd or '?'),
             RULE]
    if goal:
        parts.append(GOAL_HEAD + '\n' + '\n'.join('> ' + l for l in goal.split('\n')))  # quoted: it may hold headings
    if summary:
        parts.append('## Where things stood at the last summary (written by Claude Code when the chat was compacted)\n'
                     + clip(summary, SUMMARY_CAP, 'summary cut; all of it is in the earlier chat'))
    parts.append('## His messages, in order, word for word\n' + (his_text or '(none in this chat)'))
    if todos:
        parts.append('## Task list when it stopped\n' + '\n'.join(
            '- [%s] %s' % ((t.get('status') or '?'), t.get('content') or t.get('activeForm') or '')
            for t in todos if isinstance(t, dict)))
    if changed:
        parts.append('## Files changed in that chat (latest first)\n' + '\n'.join('- ' + p for p in changed[:40]))
    end = ''.join(tail).strip()
    before = '\n\n'.join(parts) + '\n\n## The end of that chat, word for word\n'
    room = START_CAP - len(before) - 1
    if len(end) > room:  # the end of the chat gives way first: its latest part stays
        cut = '… (earlier part cut, it is in the earlier chat) …\n'
        end = cut + end[len(end) - max(room - len(cut), 0):] if room > len(cut) else ''
    page = before + end + '\n'
    with new_file(start_tmp) as out:
        out.write(page)
    os.replace(record_tmp, record)
    os.replace(start_tmp, start)
    now = time.time()
    for c in chain:  # a chain ages by its newest member: an old chat a newer one still points back to stays
        for p in (c, c[:-len('.md')] + '.start.md'):
            try:
                os.utime(p, (now, now))
            except OSError:
                pass
    for old in glob.glob(os.path.join(OLD_CHATS, '*.md')):  # saved chats untouched for a month go
        try:
            if now - os.path.getmtime(old) > KEEP_OLD_CHATS:
                os.unlink(old)
        except OSError:
            pass
    return record, start, title


def light_start(sid, path, why, copy=False, extra=(), said=''):
    """The first message of a fresh chat that carries this one on, or None: reopen the whole chat as before
    (light moves off, a chat small enough to reopen, words of his own for claude after the id, a dry run, or any
    fault while saving it)."""
    if any(w.startswith('-') for w in extra) or os.environ.get('CCD_DRY_RUN'):
        return None  # his own flags (--model, --permission-mode) only reach claude with --resume
    try:
        if not (light_on() and path and chat_tokens(path) >= LIGHT_MIN):
            return None
        saved = save_old_chat(sid, path)
        goal = page_goal(saved[1]) if saved else None
    except Exception:
        return None
    if not saved:
        return None
    record, start, _ = saved
    msg = ('%s(%s from chat %s, to save usage.) Open %s with the Read tool first, all of it: it is short, and it '
           'says where things stood, gives his messages and the end of that chat word for word, and says when to '
           'search the whole earlier chat, saved at %s. ' % (said, LIGHT_MARK, sid, start, record))
    if extra:
        msg += 'Then: ' + ' '.join(extra)
    elif why == 'picked':  # a goal would start work at once
        return msg + 'Then tell me in two lines where things stand, and wait for me.' + (GOAL_IDLE if goal else '')
    elif copy:
        msg += ('Then carry on from where it stopped: its account could not go on (a usage limit, or Claude Code '
                'switched off for that account). The first window is still open: background helpers, commands '
                'and timers started there belong to it and may still be running, so check (their output files, '
                'the running processes) before starting any of them again. If my last message was never '
                'answered, answer it now.')
    else:
        msg += ('Then carry on from where it stopped: its account could not go on (a usage limit, or Claude Code '
                'switched off for that account). If my last message was never answered, answer it now. Anything '
                'that was still running then (background helpers, background commands, timers) has ended: use the '
                'results that had come back, check on the rest, and restart only what had not finished or is still '
                'needed (a preview server, for example).')
    if copy and goal:
        return msg + GOAL_IDLE  # the first window is still open and keeps the goal
    return with_goal(goal, msg) if goal else msg


# ---- the automatic move: ccd stays behind the chat and carries it over when it stops at a limit --------
WATCH_EVERY = 3  # seconds between looks at the chat
WATCH_TAIL = 1 << 18  # bytes of the chat file read at each look that finds it changed
RETRY = 300  # seconds between account checks while no account has room
QUICK_RETRY = (30, 60, 120, RETRY)  # ...while nothing answered (12 Dec 2026): Wi-Fi back, the move happens within a minute
AVOID = 3600  # seconds a chat keeps away from an account it stopped on (one model's limit hides in the figures)
MIN_ROOM = 0.05  # an account this close to full is not worth a move: each move re-reads the whole chat at full price
CPU_BUSY = 5.0  # percent of one processor: above it, a background command of the chat counts as working
CPU_WINDOW = 15  # seconds it must stay below that before the chat may be closed (a batch pauses between jobs)
MOVES = os.path.join(HOME, 'moves.log')
PICKS = os.path.join(HOME, 'picks.log')  # every pick with every account's tokens left and hours to its weekly reset


def interactive():
    """A person at a terminal: ccd's input and output are both a terminal."""
    try:
        return sys.stdin.isatty() and sys.stdout.isatty()
    except (AttributeError, ValueError):
        return False


def parents(pid=None):
    """The programs that started this one (or `pid` and the ones that started it), nearest first, each by its full
    path where the system tells it (as far as this user may look: a login run by the system ends the walk). [] where
    it can't tell. Well under 10 ms on a Mac."""
    out, seen = [], set()
    pid = os.getppid() if pid is None else pid
    try:
        if sys.platform == 'darwin':
            import ctypes
            lib = ctypes.CDLL('/usr/lib/libproc.dylib')
            info, path = ctypes.create_string_buffer(136), ctypes.create_string_buffer(4096)
            while pid > 1 and pid not in seen and len(out) < 32:
                seen.add(pid)
                if lib.proc_pidinfo(pid, 3, ctypes.c_uint64(0), info, 136) != 136:  # 3: PROC_PIDTBSDINFO
                    break
                n = lib.proc_pidpath(pid, path, 4096)
                out.append(path.raw[:n].decode(errors='replace') if n > 0
                           else info.raw[48:64].split(b'\0')[0].decode(errors='replace'))  # (pbi_comm)
                pid = int.from_bytes(info.raw[16:20], sys.byteorder)  # pbi_ppid
        else:
            while pid > 1 and pid not in seen and len(out) < 32:
                seen.add(pid)
                with open('/proc/%d/stat' % pid) as f:
                    stat = f.read()
                try:
                    out.append(os.readlink('/proc/%d/exe' % pid))
                except OSError:
                    out.append(stat[stat.index('(') + 1:stat.rindex(')')])
                pid = int(stat[stat.rindex(')') + 2:].split()[1])
    except Exception:
        pass
    return out


def an_agent_among(programs):
    return any(os.path.basename(p).lower() in AGENT_NAMES or '/claude/versions/' in p for p in programs)


def carries_marks(pid):
    """The program `pid` (one of this user's) carries an agent's mark in its environment."""
    try:
        if sys.platform == 'darwin':
            import ctypes
            libc = ctypes.CDLL('/usr/lib/libc.dylib')
            mib, size = (ctypes.c_int * 3)(1, 49, pid), ctypes.c_size_t(0)  # CTL_KERN, KERN_PROCARGS2
            if libc.sysctl(mib, 3, None, ctypes.byref(size), None, 0) != 0:
                return False
            buf = ctypes.create_string_buffer(size.value)
            if libc.sysctl(mib, 3, buf, ctypes.byref(size), None, 0) != 0:
                return False
            raw = buf.raw[:size.value]  # argc, the program's path, padding, its words, then its environment
            parts, i = raw[4:].split(b'\0'), 1
            while i < len(parts) and not parts[i]:
                i += 1
            env = parts[i + int.from_bytes(raw[:4], sys.byteorder):]
        else:
            with open('/proc/%d/environ' % pid, 'rb') as f:
                env = f.read().split(b'\0')
        names = set()
        for e in env:
            if not e:
                break
            k, _, v = e.partition(b'=')
            if v:
                names.add(k.decode(errors='replace'))
        return any(k in names for k in AGENT_MARKS)
    except Exception:
        return False


def tmux_clients():
    """The process ids of the tmux clients attached to the session ccd runs in (a person's terminal or an agent's),
    or None when tmux can't say."""
    sock = (os.environ.get('TMUX') or '').split(',')
    target = os.environ.get('TMUX_PANE') or ('$' + sock[2] if len(sock) > 2 and sock[2].isdigit() else '')
    prog = on_path('tmux') or next((p for p in ('/opt/homebrew/bin/tmux', '/usr/local/bin/tmux', '/usr/bin/tmux')
                                    if os.access(p, os.X_OK)), None)
    if not sock[0] or not target or not prog:
        return None
    try:
        r = subprocess.run([prog, '-S', sock[0], 'list-clients', '-t', target, '-F', '#{client_pid}'],
                           capture_output=True, text=True, timeout=2, stdin=subprocess.DEVNULL)
    except Exception:
        return None
    return [int(x) for x in r.stdout.split() if x.isdigit()] if r.returncode == 0 else None


def by_an_agent():
    """ccd started by an AI agent (Claude Code, Codex, Antigravity...) and not by him, even in a terminal the agent
    made for it (script, a tmux session): Claude Code and others mark what they run (CLAUDECODE=1), and an agent is
    among the programs that started ccd. Such a start never gets a prompt meant for him (12 Dec 2026: a fingerprint
    prompt on his screen that no one asked for). Inside tmux neither tells: a pane has the marks of whoever started
    the tmux server, and its programs hang off that server. There it is him when someone is attached to the session
    and no attached terminal was started by an agent (its marks, or an agent above it); a session nobody is attached
    to has nobody to ask (review, 12 Dec 2026)."""
    if os.environ.get('TMUX'):
        clients = tmux_clients()
        if clients is not None:
            return not clients or any(carries_marks(pid) or an_agent_among(parents(pid)) for pid in clients)
    if any(os.environ.get(k) for k in AGENT_MARKS):
        return True
    return an_agent_among(parents())


def auto_on():
    """ccd stays behind the chat only in a real terminal, and not when he has switched it off."""
    try:
        return os.environ.get('CCD_AUTO') != '0' and sys.stdin.isatty() and sys.stdout.isatty()
    except (AttributeError, ValueError):  # started with its input or output closed
        return False


def window_of(pid):
    """What the window run by this process is showing now: {'sessionId', 'status'}, or None."""
    for last_try in (False, True):
        try:
            with open(os.path.join(LIVE, '%d.json' % pid)) as f:
                d = json.load(f)
            return d if d.get('sessionId') else None
        except OSError:
            return None
        except ValueError:  # caught mid-rewrite
            if not last_try:
                time.sleep(0.05)
    return None


def chat_path(sid):
    if not re.fullmatch(r'[A-Za-z0-9_-]+', sid or ''):
        return None
    for folder in folders():
        path = os.path.join(folder, sid + '.jsonl')
        if os.path.isfile(path):
            return path
    return None


def chat_stamp(path):
    try:
        st = os.stat(path)
        return st.st_size, st.st_mtime
    except OSError:
        return None


def ps_table():
    """Every process: its number, its parent's, and how much of a processor it is using now. None if the
    table cannot be read: the caller must then assume work is going on."""
    try:
        done = subprocess.run(['/bin/ps', '-axo', 'pid=,ppid=,%cpu='], capture_output=True, text=True, timeout=5,
                              env={'LC_ALL': 'C'})
        return done.stdout if done.returncode == 0 and done.stdout.strip() else None
    except Exception:
        return None


def tree_load(table, root):
    """Percent of a processor in use right now by everything the chat started (not by the chat itself)."""
    kids, load = {}, {}
    for line in table.splitlines():
        f = line.split()
        if len(f) != 3 or not (f[0].isdigit() and f[1].isdigit()):
            continue
        try:
            load[int(f[0])] = float(f[2].replace(',', '.'))
        except ValueError:
            continue
        kids.setdefault(int(f[1]), []).append(int(f[0]))
    total, todo, seen = 0.0, list(kids.get(root, [])), set()
    while todo:
        pid = todo.pop()
        if pid not in seen:
            seen.add(pid)
            total += load.get(pid, 0.0)
            todo += kids.get(pid, [])
    return total


LOOK_PASSING = False  # the last room_elsewhere() found no room for a passing reason: nothing answered, or no logins


def room_elsewhere(account, want=None, avoid=()):
    """The account ccd would pick (best) that is not the one the chat is on, nor one it stopped on a little while
    ago (`avoid`), or None. `want` keeps to his plan."""
    global LOOK_PASSING
    accts = accounts()
    with ThreadPoolExecutor(len(accts) or 1) as pool:
        accts = settle(remember(list(pool.map(ping, accts))))  # a move needs today's figures, never kept ones
    could = [a for a in others(accts, account) if not want or a.get('plan') == want]
    LOOK_PASSING = HELPER_DOWN or bool(could) and all(a.get('error') == NO_ANSWER for a in could)
    for key in avoid:
        accts = others(accts, key)
    pick = best([a for a in others(accts, account)
                 if 'five' in a and not a['blocked'] and (not want or a.get('plan') == want)], MOVE_FLOOR)
    if pick:  # while nothing has room this runs every few minutes: no line each time
        note_pick('move', pick, accts)
    return pick


def watch(pid, account, want, move, stop, stopped_on=None):
    """Runs beside one chat until its window goes. When the chat has stopped at a usage limit, nothing of its
    own is working and another account has room, it closes the chat and leaves in `move` where it should
    reopen. Never closes a chat that is working, never without somewhere to take it, never raises.
    `stopped_on` = {account: when this chat last stopped at a limit there}, kept by supervise()."""
    sid = path = stamp = chat = quiet = None
    retry_at = quick = 0
    opened = time.time()  # only a limit hit in THIS window counts: a chat just carried over still ends with the
    #                       old limit message until its first answer lands, and that must not send it on again
    while not stop.wait(WATCH_EVERY):
        try:
            if not running(pid):
                return
            live = window_of(pid)
            if not live:
                continue
            if live['sessionId'] != sid:  # /clear or /resume inside the window: it shows another chat now
                sid, path, stamp, chat = live['sessionId'], None, None, None
            path = path or chat_path(sid)
            if not path:
                continue
            seen = chat_stamp(path)
            if seen != stamp or chat is None:
                stamp, chat = seen, read_chat(path, any_kind=True, tail=WATCH_TAIL)
            if not chat or not chat['limited'] or chat['when'] < opened:
                quiet, retry_at = None, 0
                continue
            now = time.time()
            if live.get('status') == 'busy':
                continue
            if live.get('status') == 'shell':  # it has a background command: a render is left to finish,
                table = ps_table()  # a preview server or a waiting loop is not waited for
                if table is None or tree_load(table, pid) > CPU_BUSY:
                    quiet = None
                    continue
                quiet = quiet or now
                if now - quiet < CPU_WINDOW:
                    continue
            if now < retry_at:
                continue
            avoid = {k for k, at in (stopped_on or {}).items() if time.time() - at < AVOID}
            to = room_elsewhere(account, want, avoid)
            if to is None:  # nowhere to take it: it stays exactly as it is; look again later. Soon, then less often,
                if LOOK_PASSING:  # when nothing answered (Wi-Fi gone, the login helper's server down); else RETRY.
                    retry_at = time.time() + QUICK_RETRY[min(quick, len(QUICK_RETRY) - 1)] + random.uniform(0, 5)
                    quick += 1
                else:
                    retry_at, quick = time.time() + RETRY, 0
                continue
            again, fresh = window_of(pid), read_chat(path, any_kind=True, tail=WATCH_TAIL)
            if not (again and again['sessionId'] == sid and again.get('status') != 'busy' and fresh and fresh['limited']
                    and fresh['when'] >= opened):
                stamp = None  # it carried on by itself while the accounts were checked
                continue
            move['going'] = True  # supervise() waits for the rest of this once claude has ended
            try:
                os.kill(pid, signal.SIGTERM)
            except OSError:  # it had just gone by itself: nothing is reopened
                move.clear()
                return
            move.update(id=sid, to=to, old=account, why=fresh.get('why'))
            return
        except Exception:
            continue  # a fault here must never take the chat down


def terminal_state():
    try:
        return termios.tcgetattr(sys.stdin.fileno())
    except Exception:
        return None


def tidy_terminal(saved):
    """Put the terminal back as it was before claude, in case a chat closed by ccd left it half set up."""
    try:
        if saved:
            termios.tcsetattr(sys.stdin.fileno(), termios.TCSAFLUSH, saved)
        sys.stdout.write('\x1b[?25h\x1b[0m\r\n')
        sys.stdout.flush()
    except Exception:
        pass


def note_pick(why, pick, accts):
    """One line per pick, to see later how much room really went unused at the weekly resets."""
    try:
        os.makedirs(HOME, exist_ok=True)
        each = ['%s %d%s' % (a['key'], tokens_left(a), ' %.1fh' % ((a['week_reset'] - time.time()) / 3600)
                             if a.get('week_reset') else ' not-started') for a in accts if 'five' in a]
        with open(PICKS, 'a') as f:
            f.write('%s  %s  -> %s  |  %s\n' % (time.strftime('%Y-%m-%d %H:%M:%S'), why,
                                                pick['key'] if pick else 'none', ', '.join(each)))
    except OSError:
        pass


def note_move(sid, old, new, light=False):
    try:
        os.makedirs(os.path.dirname(MOVES), exist_ok=True)
        with open(MOVES, 'a') as f:
            f.write('%s  chat %s  %s -> %s%s\n' % (time.strftime('%Y-%m-%d %H:%M:%S'), sid, old, new,
                                                  '  (fresh start, whole chat saved)' if light else ''))
    except OSError:
        pass


def stopped(pid):
    """Is this process stopped (Ctrl-Z) at this moment?"""
    try:
        return 'T' in subprocess.run(['/bin/ps', '-p', str(pid), '-o', 'stat='], capture_output=True, text=True,
                                     timeout=3).stdout
    except Exception:
        return False


def wait_for(pid):
    """Wait for claude to end -> the exit code a shell would report. If Ctrl-Z in the chat stops claude alone,
    ccd stops itself too, so the shell sees its job stop and gives the prompt back; `fg` wakes both. Usually
    Ctrl-Z stops both at once: the report of claude's stop is then read only after `fg`, when it is old news."""
    while True:
        try:
            _, status = os.waitpid(pid, os.WUNTRACED)
        except ChildProcessError:
            return 0
        if os.WIFSTOPPED(status):
            if stopped(pid):
                os.kill(os.getpid(), signal.SIGSTOP)
                try:
                    os.kill(pid, signal.SIGCONT)
                except OSError:
                    pass
            continue
        return 128 + os.WTERMSIG(status) if os.WIFSIGNALED(status) else os.WEXITSTATUS(status)


def usage_on():
    """Is Claude Code's own report (its OpenTelemetry metrics) switched on for this person, in their settings or in
    this shell? Only then does ccd name the account in it."""
    on = lambda v: str(v or '').strip().lower() in ('1', 'true', 'yes', 'on')
    if on(os.environ.get('CLAUDE_CODE_ENABLE_TELEMETRY')):
        return True
    path = os.path.join(os.environ.get('CLAUDE_CONFIG_DIR') or os.path.expanduser('~/.claude'), 'settings.json')
    try:
        with open(path) as f:
            env = json.load(f).get('env') or {}
        return isinstance(env, dict) and on(env.get('CLAUDE_CODE_ENABLE_TELEMETRY'))
    except (OSError, ValueError, AttributeError):
        return False


def name_account(env, acct):
    """CCD usage (10 Dec 2026): Claude Code's report names the Mac's own login even for a chat ccd runs on another
    account's token, so ccd adds the real account's name and organisation to it, at every start and every move
    (`acct` None: none, for a chat on the usual login when nothing was picked). It replaces what ccd put there before
    (a chat started from inside another chat inherits it) and keeps anyone else's entries. ccd itself sends nothing:
    whatever the person's settings point Claude Code's report at receives it."""
    keep = [p for p in (env.get('OTEL_RESOURCE_ATTRIBUTES') or '').split(',') if p.strip() and not p.strip().startswith('ccd.')]
    if acct and usage_on():
        org = acct.get('org') or (login_org() if acct.get('key') == 'main' else None) or ''
        name = acct.get('label') or acct.get('key') or ''
        keep += ['ccd.account=' + urllib.parse.quote(HIDDEN_NAME if looks_like_login(name) else name, safe='')]
        keep += ['ccd.account_org=' + urllib.parse.quote(org, safe='')] if org else []
    if keep:
        env['OTEL_RESOURCE_ATTRIBUTES'] = ','.join(keep)
    else:
        env.pop('OTEL_RESOURCE_ATTRIBUTES', None)


def supervise(args, env, account, want):
    """Start claude and stay behind it. When its chat stops at a usage limit and another account has room, the
    chat is closed and the same chat reopened there, as often as it takes. Returns claude's exit code."""
    saved = terminal_state()
    names = dict({'main': 'your Claude Code login'}, **{key: named(label, plan) for key, label, plan in added()})
    state = {'pid': None, 'closing': False}
    stopped_on = {}  # account -> when this chat last stopped at a limit there

    def pass_on(signum, _frame):  # the window is being closed, or ccd was told to end: claude ends, nothing reopens
        state['closing'] = True
        try:
            os.kill(state['pid'], signum)
        except (OSError, TypeError):
            pass
    for sig in (signal.SIGINT, signal.SIGQUIT):  # Ctrl-C belongs to the chat; ccd must outlive it
        signal.signal(sig, lambda *_: None)
    for sig in (signal.SIGTERM, signal.SIGHUP):
        signal.signal(sig, pass_on)
    flags = flags_for(args)
    words = flags + args
    env = dict(env, CCD_BEHIND=str(os.getpid()))  # lets `ccdr` see that a chat's window has ccd behind it
    while True:
        move, stop = {}, threading.Event()
        start_env, pipe = by_pipe(env)
        try:
            child = subprocess.Popen([CLAUDE] + words, env=start_env, close_fds=False)  # same open files as before
        finally:
            if pipe is not None:
                os.close(pipe)  # claude has its own copy
        state['pid'] = child.pid
        if state['closing']:  # told to end in the moment between two chats: the new one ends too
            pass_on(signal.SIGTERM, None)
        watcher = threading.Thread(target=watch, args=(child.pid, account, want, move, stop, stopped_on), daemon=True)
        watcher.start()
        code = child.returncode = wait_for(child.pid)
        stop.set()
        if move.get('going'):  # it closed the chat and says where to straight after: let it finish saying.
            watcher.join(5)    # (Not waited for otherwise: he quit, and the prompt must come back at once.)
        to = move.get('to')
        if not to or state['closing']:
            return code
        tidy_terminal(saved)
        off = move.get('why') == 'off'
        print('ccd: %s. Carrying on, on %s (%s).'
              % (('Claude Code is switched off for %s' if off else 'this chat reached its limit on %s')
                 % names.get(account, account), to['label'], how_full(to)), file=sys.stderr)
        stopped_on[account] = time.time()
        said = '(ccd moved this chat from %s to %s at %s, because %s.) ' % (
            names.get(account, account), to['label'], time.strftime('%H:%M'),
            'Claude Code was switched off for the first' if off else 'the first reached its usage limit')  # claude clears the screen: say it in the chat
        light = light_start(move['id'], chat_path(move['id']), 'limit', said=said)
        note_move(move['id'], account, to['key'], light=bool(light))
        if light:
            print('ccd: the chat was big, so it carries on as a fresh chat; the whole chat is saved for it to search.',
                  file=sys.stderr)
        account, env = to['key'], dict(env)
        env['CCD_ACCOUNT'] = account
        if account == 'main':
            env.pop('CLAUDE_CODE_OAUTH_TOKEN', None)  # his keychain login
        else:
            env['CLAUDE_CODE_OAUTH_TOKEN'] = to['token']
        name_account(env, to)  # from here on its tokens count on the new account
        # Nobody is there to answer claude's "summary or full?" question: the whole chat, always.
        env['CLAUDE_CODE_RESUME_THRESHOLD_MINUTES'] = '100000000'
        words = flags + ([light] if light else ['--resume', move['id'], said + NUDGE])


class Menu:
    """The ccdm screen, drawn on the terminal itself (/dev/tty) on its spare screen, so the shell looks
    as it did once he has chosen. Raises OSError / termios.error when there is no terminal to ask in."""

    def __init__(self, note='Checking your accounts…', who='ccd'):
        self.who = who  # 'cx' for the Codex list, which still marks the account with the most room
        self.only = None  # keys of the accounts the chat may go to (ccdr, cxr), set before choose
        self.fd = os.open('/dev/tty', os.O_RDWR)
        self.old = termios.tcgetattr(self.fd)
        try:
            tty.setcbreak(self.fd)  # keys arrive one at a time, unechoed
            mode = termios.tcgetattr(self.fd)
            off = bytes([os.fpathconf(self.fd, 'PC_VDISABLE')])
            for k in ('VSUSP', 'VDSUSP', 'VQUIT'):  # Ctrl-Z, Ctrl-Y, Ctrl-\ would end us with this screen left up
                if hasattr(termios, k):
                    mode[6][getattr(termios, k)] = off
            termios.tcsetattr(self.fd, termios.TCSANOW, mode)
            self.put('\x1b[?1049h\x1b[?25l')
            self.show([[], [('  ✦  ', colour(STOPS[0])), (note, '2')]])
        except BaseException:
            self.close()
            raise

    def put(self, s):
        os.write(self.fd, s.encode())

    def show(self, lines):
        cols = os.get_terminal_size(self.fd).columns
        self.put('\x1b[H\x1b[J' + '\r\n'.join(paint(l, cols) for l in lines))

    def close(self):
        if self.fd is None:
            return
        self.put('\x1b[?25h\x1b[?1049l')
        termios.tcsetattr(self.fd, termios.TCSAFLUSH, self.old)  # FLUSH: no stray key carries over into the chat
        os.close(self.fd)
        self.fd = None

    def key(self, timeout=None):
        if timeout is not None and not select.select([self.fd], [], [], timeout)[0]:
            return None  # nothing pressed in that time
        b = os.read(self.fd, 1)
        if b in (b'\r', b'\n'):
            return 'enter'
        if b in (b'', b'\x04'):
            return 'esc'
        if b != b'\x1b':
            return b.decode('latin-1')
        seq = b''  # an arrow key is Esc + two or more bytes sent at once; Esc alone is followed by nothing
        while select.select([self.fd], [], [], 0.05)[0]:
            seq += os.read(self.fd, 1)
            if len(seq) > 1 and 0x40 <= seq[-1] <= 0x7e:
                break
        if not seq:
            return 'esc'
        return {b'A': 'up', b'B': 'down'}.get(seq[-1:], '') if seq[:1] in (b'[', b'O') else ''

    def choose(self, rws):
        """The row he chose, or None if he backed out. Opens on the account ccd would pick."""
        # Keys typed before the list was on screen are dropped: the rows and their numbers depend on which
        # accounts answered, so a number typed blind could start an account he did not mean.
        termios.tcflush(self.fd, termios.TCIFLUSH)
        at = rws.index(marked(rws, self.who, self.only))
        while True:
            size = os.get_terminal_size(self.fd)
            self.show(frame(rws, at, size.columns, size.lines, self.who, self.only))
            at, act = press(rws, at, self.key())
            if act:
                return rws[at] if act == 'go' else None

    def choose_chat(self, chs):
        """The chat he chose from the ccdr list, or None if he backed out. Opens on the first row: the chat
        that stopped at its limit most recently, if any did."""
        termios.tcflush(self.fd, termios.TCIFLUSH)
        at = top = 0
        while True:
            size = os.get_terminal_size(self.fd)
            n = shown(chs, size.lines)
            top = scroll(len(chs), at, top, n)
            self.show(chat_frame(chs, at, size.columns, size.lines, time.time(), top))
            at, act = press_chat(len(chs), at, self.key(), top, n)
            if act:
                return chs[at] if act == 'go' else None

    def wait(self, chat, still_open, who='claude'):
        """The chat is open in another window: 'same' once that window closes, 'copy' if he presses c,
        None if he backs out."""
        termios.tcflush(self.fd, termios.TCIFLUSH)
        while True:
            self.show(wait_frame(chat, os.get_terminal_size(self.fd).columns, who))
            act = waiting(self.key(0.5), still_open())
            if act:
                return None if act == 'quit' else act


# ---- ccd add / accounts / remove / setup / uninstall ------------------------------------------------------------
PLANS = [(200, '$200 a month', 'Max 20x'), (100, '$100 a month', 'Max 5x'), (20, '$20 a month', 'Pro'),
         (None, 'Not sure, or another plan', '')]


class Ask:
    """Questions in the terminal itself, the way Claude Code asks them: one at a time, a ❯ list, then the answer
    folded to one line. Keys come from /dev/tty, never stdin (under `curl … | bash` stdin is the script).
    Raises OSError / termios.error when there is no terminal."""

    def __init__(self):
        self.fd = os.open('/dev/tty', os.O_RDWR)
        try:
            self.old = termios.tcgetattr(self.fd)
        except BaseException:
            os.close(self.fd)
            raise

    def put(self, s):
        os.write(self.fd, s.encode())

    def cols(self):
        try:
            return os.get_terminal_size(self.fd).columns
        except OSError:
            return 80

    def say(self, lines):
        self.put(''.join(paint(l, self.cols()) + '\r\n' for l in lines))

    def key(self, timeout=None):
        return Menu.key(self, timeout)

    def _loop(self, draw, act):
        """Redraw in place until act(key) returns (True, answer)."""
        n = 0
        termios.tcflush(self.fd, termios.TCIFLUSH)  # keys typed before the question showed are dropped
        try:
            tty.setcbreak(self.fd)
            mode = termios.tcgetattr(self.fd)
            off = bytes([os.fpathconf(self.fd, 'PC_VDISABLE')])
            for k in ('VSUSP', 'VDSUSP', 'VQUIT'):  # they would stop or kill us with the terminal left half set
                if hasattr(termios, k):
                    mode[6][getattr(termios, k)] = off
            termios.tcsetattr(self.fd, termios.TCSANOW, mode)
            self.put('\x1b[?25l')
            while True:
                lines = draw()
                self.put(('\x1b[%dA' % n if n else '') + '\r\x1b[J' + ''.join(paint(l, self.cols()) + '\r\n'
                                                                             for l in lines))
                n = len(lines)
                done, answer = act(self.key())
                if done:
                    return answer
        finally:
            self.put(('\x1b[%dA' % n if n else '') + '\r\x1b[J\x1b[?25h')
            termios.tcsetattr(self.fd, termios.TCSADRAIN, self.old)

    def choose(self, question, options, note=None, at=0):
        """options: [(label, dim note)]. The index chosen, or None for Esc / Ctrl-C."""
        teal, dim = colour(STOPS[0]), '2'
        state = {'at': at}

        def draw():
            out = [[('  ' + question, '1')]] + ([[('  ' + note, dim)]] if note else []) + [[]]
            for i, (label, sub) in enumerate(options):
                on = i == state['at']
                out.append([('  ❯ ' if on else '    ', teal + ';1'), ('%d. ' % (i + 1), teal if on else dim),
                            (label, teal if on else ''), ('  · ' + sub if sub else '', dim)])
            return out + [[], [('  Enter to confirm · Esc to skip', dim)]]

        def act(k):
            if k in ('up', 'k', 'down', 'j'):
                state['at'] = (state['at'] + (-1 if k in ('up', 'k') else 1)) % len(options)
            elif k == 'enter':
                return True, state['at']
            elif k in ('esc', 'q'):
                return True, None
            elif len(k) == 1 and k.isdigit() and 1 <= int(k) <= len(options):
                return True, int(k) - 1
            return False, None
        try:
            got = self._loop(draw, act)
        except KeyboardInterrupt:
            got = None
        self.say([[('  ✓ ' if got is not None else '  · ', teal if got is not None else dim), (question, dim),
                   ('  ' + options[got][0] if got is not None else '  skipped', '')]])
        return got

    def text(self, question, default='', secret=False, hint=None):
        """A typed answer (Enter alone keeps the default), or None for Esc / Ctrl-C."""
        teal, dim = colour(STOPS[0]), '2'
        typed = bytearray()

        def now():
            return typed.decode('utf-8', 'ignore')

        def draw():
            t = now()
            shown = ('•' * min(len(t), 24) + ('  %d characters' % len(t) if len(t) > 24 else '')) if secret else t
            return ([[('  ' + question, '1')]] + ([[('  ' + hint, dim)]] if hint else []) + [[]]
                    + [[('  ❯ ', teal + ';1'), (shown, '') if t else (default, dim), ('▌', teal)]]
                    + [[], [('  Enter to confirm · Esc to cancel', dim)]])

        def act(k):
            if k == 'enter':
                return True, now().strip() or default
            if k == 'esc':
                return True, None
            if k in ('\x7f', '\x08'):
                while typed and (typed.pop() & 0xC0) == 0x80:  # a whole letter, not half of one
                    pass
            elif k == '\x15':  # Ctrl-U: start again
                typed.clear()
            elif len(k) == 1 and (ord(k) >= 0x20) and len(typed) < 4096:
                typed.extend(k.encode('latin-1'))
            return False, None
        try:
            got = self._loop(draw, act)
        except KeyboardInterrupt:
            got = None
        if got is None:
            self.say([[('  · ', dim), (question, dim), ('  cancelled', '')]])
        else:
            self.say([[('  ✓ ', teal), (question, dim), ('  ' + ('•' * 8 if secret else got), '')]])
        return got

    def close(self):
        if self.fd is not None:
            os.close(self.fd)
            self.fd = None


def tokens_in(text):
    """Every way the token can be read out of what `claude setup-token` printed, most likely first. The screen can
    wrap a long token over two or three lines, so a token that runs to the end of its line is also tried joined
    with the lines after it that are nothing but token letters."""
    text = re.sub(r'\x1b\[[0-9;?<>=]*[ -/]*[@-~]|\x1b\][^\x07\x1b]*(?:\x07|\x1b\\)|\x1b[()][0-9A-Za-z]|\x1b[=>78]',
                  '', text)
    lines = [l.strip() for l in re.split(r'\r?\n|\r', text)]
    out = []
    for i, line in enumerate(lines):
        for m in TOKEN_RE.finditer(line):
            joined = m.group(0)
            if m.end() == len(line):
                for nxt in lines[i + 1:i + 4]:
                    if not re.fullmatch(r'[A-Za-z0-9_-]+', nxt):
                        break
                    joined += nxt
                    out.append(joined)
            out.append(m.group(0))
    seen, best = set(), []
    for t in sorted(out, key=len, reverse=True):  # the longest reading first: a cut token is the shorter one
        if t not in seen:
            seen.add(t)
            best.append(t)
    return best[:4]


def setup_token(cols):
    """Run `claude setup-token` in this terminal (the person signs in in the browser), watching what it prints.
    Returns every reading of the token it showed; [] if none was seen.
    Not pty.spawn: on macOS it waits for an end-of-output the Mac never sends, and froze after the sign-in."""
    import fcntl, pty, struct
    seen = bytearray()
    try:
        me = os.open('/dev/tty', os.O_RDWR)
    except OSError:
        return []
    old = termios.tcgetattr(me)
    try:
        rows, width = struct.unpack('HHHH', fcntl.ioctl(me, termios.TIOCGWINSZ, b'\0' * 8))[:2]
    except OSError:
        rows, width = 40, cols
    env = dict(os.environ)
    env.pop('CLAUDE_CODE_OAUTH_TOKEN', None)  # the sign-in must not run as another account
    pid, fd = pty.fork()
    if pid == 0:  # the child: claude, in a terminal of the same size as this one
        try:
            os.execve(CLAUDE, [CLAUDE, 'setup-token'], env)
        finally:
            os._exit(127)
    try:
        fcntl.ioctl(fd, termios.TIOCSWINSZ, struct.pack('HHHH', rows or 40, width or cols, 0, 0))
    except OSError:
        pass
    done = False
    try:
        tty.setraw(me)  # every key, Ctrl-C included, goes to claude as typed
        while True:
            ready = select.select([fd, me], [], [], 0.2)[0]
            if fd in ready:
                try:
                    data = os.read(fd, 4096)
                except OSError:
                    data = b''
                if not data:
                    break
                os.write(me, data)
                if len(seen) < 1 << 20:
                    seen.extend(data)
            if me in ready:
                os.write(fd, os.read(me, 1024))
            if not done and os.waitpid(pid, os.WNOHANG)[0]:
                done = True  # it has ended: take what is left to read, then stop
                while select.select([fd], [], [], 0.1)[0]:
                    try:
                        data = os.read(fd, 4096)
                    except OSError:
                        break
                    if not data:
                        break
                    os.write(me, data)
                    seen.extend(data[:max(0, (1 << 20) - len(seen))])
                break
    finally:
        termios.tcsetattr(me, termios.TCSAFLUSH, old)
        os.close(me)
        os.close(fd)
        if not done:
            try:
                os.kill(pid, signal.SIGTERM)
            except OSError:
                pass
            try:
                os.waitpid(pid, 0)
            except OSError:
                pass
    return tokens_in(seen.decode('utf-8', 'ignore'))


def slug(label, taken):
    base = re.sub(r'[^a-z0-9]+', '-', label.lower()).strip('-')[:24].strip('-') or 'account'
    base = 'account' if base == 'main' else base
    key, n = base, 2
    while key in taken:
        key, n = '%s-%d' % (base, n), n + 1
    return key


def same_account(a, b):
    """Two answers from the same account: same organisation and the same figures (a team shares an organisation,
    but each person in it has their own limits)."""
    return bool('five' in a and 'five' in b and a.get('org') and a.get('org') == b.get('org')
                and abs(a['five'] - b['five']) < 0.02 and abs(a['week'] - b['week']) < 0.02)


def figures(a):
    return ' · '.join('%s %d%% used' % (n, round(u * 100)) for n, u, _ in limits_of(a))


def keep(token, label, plan):
    """Test the token, then keep it. Returns (account, None) or (None, why not)."""
    need_settings()  # before the login is stored
    got = ping({'key': 'new', 'label': label, 'token': token})
    if 'five' not in got:
        return None, got.get('error') or 'no answer'
    for key, old_label, old_plan in added():
        t = token_get(key)
        if t == token:
            return None, 'already added, as %s' % named(old_label, old_plan)
        if t and same_account(got, ping({'key': key, 'label': old_label, 'token': t})):
            return None, 'that is the same account as %s' % named(old_label, old_plan)
    d = settings()
    labels = {l.lower() for _, l, _ in added()}
    base, n = label, 2
    while label.lower() in labels:
        label, n = '%s %d' % (base, n), n + 1
    key = slug(label, {k for k, _, _ in added()} | {'main'})
    token_put(key, token)
    d['accounts'] = [a for a in d.get('accounts') or [] if isinstance(a, dict) and a.get('key') != key] + [
        {'key': key, 'label': label, 'plan': plan}]
    save_settings(d)
    got.update(key=key, label=named(label, plan), plan=plan)
    return got, None


def cmd_add(args):
    """`ccd add [name]`: add another of your Claude accounts."""
    need_settings()  # before the sign-in, not after it
    plan = None
    words = []
    for w in args:
        if w in ('100', '200', '20'):
            plan = int(w)
        else:
            words.append(w)
    name = ' '.join(words).strip()
    if looks_like_login(name):
        sys.exit('ccd add: nothing added: that is a Claude login, not a name. Give the account a name '
                 '(ccd add Work 200); ccd asks for the login, or takes it on stdin.')
    if not sys.stdin.isatty():  # a script or an agent: the token comes on stdin, never as a word
        token = sys.stdin.read().strip()
        if not TOKEN_RE.fullmatch(token):
            sys.exit('ccd add: give the token on stdin (it starts with sk-ant-oat01-), e.g. ccd add Work 200 < file')
        try:
            got, why = keep(token, name or 'Account %d' % (len(added()) + 2), plan)
        except subprocess.TimeoutExpired:
            got, why = None, "%s didn't answer%s" % (store_name(), '' if helper() is not None else ' (is it locked?)')
        except (OSError, ValueError, subprocess.SubprocessError) as e:
            got, why = None, str(e) if helper() is not None and str(e) else "couldn't save it in %s" % store_name()
        if not got:
            sys.exit('ccd add: nothing added: %s' % why)
        print('ccd: added %s (%s)' % (got['label'], figures(got)))
        return 0
    try:
        ask = Ask()
    except (OSError, termios.error):
        sys.exit('ccd add: no terminal to ask in. Pipe the token in instead: ccd add Work 200 < file')
    try:
        return add_here(ask, name, plan)
    except KeyboardInterrupt:
        ask.say([[]])
        return 130
    finally:
        ask.close()


def add_here(ask, name='', plan=None):
    need_settings()  # `ccd setup` comes here too: before the sign-in, not after it
    teal, dim, warm = colour(STOPS[0]), '2', colour((251, 191, 36))
    ask.say([[], [('  ✦  ', teal), ('Add a Claude account', '1')],
             [('     A page opens in your browser. Sign in there with the account you', dim)],
             [('     want to add. Showing a different one? Sign out of claude.ai first,', dim)],
             [('     or open the link it prints in a private window.', dim)], []])
    how = ask.choose('How do you want to add it?', [('Sign in in the browser', 'runs claude setup-token'),
                                                     ('Paste a token I already have', 'from claude setup-token')])
    if how is None:
        return 130
    tries = []
    if how == 0:
        if not os.access(CLAUDE, os.X_OK):
            ask.say([[('  ✗ ', warm), ('Claude Code is not installed: https://claude.com/claude-code', '')]])
            return 1
        tries = setup_token(ask.cols())
        ask.say([[]])
        if not tries:
            ask.say([[('  · ', dim), ("Couldn't read the token off the screen. Copy it from above.", dim)]])
    if not tries:
        t = ask.text('Paste the token', secret=True, hint='It starts with sk-ant-oat01-')
        if t is None:
            return 130
        t = re.sub(r'\s+', '', t)
        if not TOKEN_RE.fullmatch(t):
            ask.say([[('  ✗ ', warm), ("That isn't a Claude Code token (those start with sk-ant-oat01-).", '')],
                     [('    Nothing added.', dim)]])
            return 1
        tries = [t]
    ask.say([[('  ✦  ', teal), ('Checking the account…', dim)]])
    found = None
    for t in tries:  # the screen may have cut the token: the first reading that answers is the token
        got = ping({'key': 'new', 'label': '', 'token': t})
        if 'five' in got:
            found = t
            break
    if not found and how == 0 and 'error' in got and 'internet' not in got['error']:
        ask.say([[('  · ', dim), ("The token read off the screen didn't work. Copy it from above instead.", dim)]])
        t = ask.text('Paste the token', secret=True, hint='It starts with sk-ant-oat01-')
        if t is None:
            return 130
        t = re.sub(r'\s+', '', t)
        got = ping({'key': 'new', 'label': '', 'token': t}) if TOKEN_RE.fullmatch(t) else {'error': 'not a token'}
        found = t if 'five' in got else None
    if not found:
        ask.say([[('  ✗ ', warm), ("That token didn't work: %s." % (got.get('error') or 'no answer'), '')],
                 [('    Nothing added.', dim)]])
        return 1
    if not name:
        name = ask.text('What should ccd call this account?', default='Account %d' % (len(added()) + 2),
                        hint='Whose it is works best, e.g. "Work" or "Personal"')
        if name is None:
            return 130
        if looks_like_login(name):
            ask.say([[('  ✗ ', warm), ("That's the login, not a name for it.", '')], [('    Nothing added.', dim)]])
            return 1
    if plan is None:
        p = ask.choose('Which plan is it on?', [(label, note) for _, label, note in PLANS],
                       note='ccd 200 then starts only on $200 accounts; it changes nothing else')
        plan = PLANS[p][0] if p is not None else None
    try:
        got, why = keep(found, name, plan)
    except subprocess.TimeoutExpired:
        got, why = None, "%s didn't answer%s" % (store_name(), '' if helper() is not None else ' (is it locked?)')
    except (OSError, ValueError, subprocess.SubprocessError) as e:
        got, why = None, str(e) if helper() is not None and str(e) else "couldn't save it in %s" % store_name()
    if not got:
        ask.say([[('  ✗ ', warm), ('Nothing added: %s.' % why, '')]])
        return 1
    ask.say([[], [('  ✓ ', teal), ('Added ', ''), (got['label'], '1'), ('   ' + figures(got), dim)], []])
    return 0


def usage_lines(accts, cols, me='ccd'):
    teal, dim, warm = colour(STOPS[0]), '2', colour((251, 191, 36))
    width = max(10, min(28, cols - 44))
    out = [[], [('  ✦  ', teal), ('Your %s accounts' % ('Codex' if me == 'cx' else 'Claude'), '1')], []]
    rws = rows(accts)
    pick = marked(rws, 'ccd' if me == 'ccd' else 'cx')
    tag = "   ccd's pick" if me == 'ccd' else '   most room'
    first = primary() if me == 'ccd' else None
    for i, r in enumerate(rws):
        note = [('   at its limit', dim)] if r['blocked'] else [(tag, teal)] if r is pick and len(rws) > 1 else []
        if r.get('remembered'):
            note = note + [('   no internet: from %s' % ago(time.time() - r['remembered']), dim)]
        if r.get('unchecked'):
            out += [[('    ', ''), (r['label'], '1')], [('       not checked: it signs in again as a chat starts on it', dim)], []]
            continue
        mine = [('   primary', dim)] if is_primary(r, rws, first) else []
        out.append([('    ', ''), (r['label'], '1')] + mine + note)
        for name, used, reset in limits_of(r):
            out.append([('       %s  ' % name, dim)] + bar(used, width)
                       + [(' %3d%%' % round(used * 100), colour(heat(max(used, 0.01))) + ';1'),
                          ('  ·  ' + until(reset) if reset else '', dim)])
        out.append([])
    for a in accts:
        if 'five' not in a:
            out += [[('    ', ''), (a['label'], '1')], [('       ' + (a.get('error') or 'no answer'), warm)], []]
    if not accts:
        out += [[('    No account yet. Run claude once and sign in, then ccd add for your other ones.', dim)], []]
    elif len(accts) == 1:
        out += [[('    Only one account. Add another with ', dim), ('%s add' % me, colour(STOPS[1]))], []]
    out.append([('  {0} add  ·  {0} remove <name>  ·  {0}m to choose one and start'.format(me), dim)])
    return out


def cmd_accounts(args):
    """`ccd accounts`: every account with its 5-hour and weekly limits."""
    global PLAIN
    if not sys.stdout.isatty():
        PLAIN = True
    accts = accounts()
    if accts:
        with ThreadPoolExecutor(len(accts)) as pool:
            accts = with_memory(list(pool.map(ping, accts)))
    cols = shutil.get_terminal_size((80, 24)).columns
    print('\n'.join(paint(l, cols) for l in usage_lines(accts, cols)))
    return 0


def cmd_remove(args):
    """`ccd remove <name>`: forget an account added with `ccd add` (its token leaves the Keychain)."""
    need_settings()
    name = ' '.join(args).strip()
    mine = added()
    hit = [a for a in mine if name and (a[0] == name or name.lower() in (a[1].lower(), named(a[1], a[2]).lower()))]
    if name.lower() in ('main', 'your claude code login') or name.lower().startswith('your claude code login'):
        sys.exit("ccd: that is Claude Code's own login. To sign out of it, run /logout inside claude.")
    if not hit:  # never a near match
        sys.exit('ccd: no account called "%s". Yours: %s' % (name, ', '.join(named(l, p) for _, l, p in mine)
                                                             or 'none added yet'))
    key, label, plan = hit[0]
    left = token_del(key)
    forget(key)
    d = settings()
    d['accounts'] = [a for a in d.get('accounts') or [] if not (isinstance(a, dict) and a.get('key') == key)]
    if d.get('primary') == key:
        del d['primary']
    save_settings(d)
    print('ccd: removed %s' % named(label, plan))
    if left:
        print('ccd: but its token may still be with the login helper: %s' % left, file=sys.stderr)
    return 0


LOGIN_WORDS = ('main', 'login', 'your claude code login')


def cmd_primary(args):
    """`ccd primary <name>`: put more of the chats on that account than on the others (PRIMARY). `login` = the usual
    Claude Code login. `ccd primary off`: no primary. `ccd primary`: say which it is."""
    name = ' '.join(args).strip()
    mine = added()
    called = lambda key: 'your Claude Code login' if key == 'main' else next(
        (named(l, p) for k, l, p in mine if k == key), key)
    choices = ', '.join([named(l, p) for _, l, p in mine] + ['login (your usual Claude Code login)'])
    need_settings()
    d = settings()
    if not name:
        first = primary()
        print('ccd: your primary account is %s. ccd primary off = no primary' % called(first) if first else
              'ccd: no primary account. Set one with ccd primary <name>. Yours: %s' % choices)
        return 0
    # An account's own name comes first: one called "Off" or "Login" is that account (`none` / `your Claude Code
    # login` still say the others).
    hit = [k for k, l, p in mine if k == name or name.lower() in (l.lower(), named(l, p).lower())]
    if hit:
        key = hit[0]
    elif name.lower() in ('off', 'none'):
        d.pop('primary', None)
        save_settings(d)
        print('ccd: no primary account now: your chats are spread over your accounts as before')
        return 0
    elif name.lower() in LOGIN_WORDS or name.lower().startswith(LOGIN_WORDS[-1]):
        key = 'main'
    else:  # never a near match
        sys.exit('ccd: no account called "%s". Yours: %s' % (name, choices))
    d['primary'] = key
    save_settings(d)
    print('ccd: %s is your primary account: most new chats go to it. When it is full, they go to your others.'
          % called(key))
    return 0


def welcome(cols):
    teal, sky, dim = colour(STOPS[0]), colour(STOPS[1]), '2'
    rule = [('  ' + '┄' * min(cols - 4, 58), dim)]
    picture = [('  ', '')] + bar(0.62, min(cols - 4, 58)) if cols > 30 else []
    return [[], [('  ✦ ', teal), ('ccd', teal + ';1'), ('  v' + VERSION, dim)], rule, [],
            picture, [], [('  Start Claude Code on whichever of your accounts has room.', '')],
            [('  When a chat hits its limit, ccd carries it on, on another account, by itself.', dim)],
            [('  ccd = Claude Code, dangerously: chats start with permission prompts off.', dim)], [], rule, []]


def how_to(cols):
    sky, dim = colour(STOPS[1]), '2'
    return [[('  ', ''), ('ccd', sky + ';1'), ('            start a chat where room would otherwise go to waste', dim)],
            [('  ', ''), ('ccdm', sky + ';1'), ('           choose the account first  (m = manual)', dim)],
            [('  ', ''), ('ccdr', sky + ';1'), ('           reopen a chat on another account  (r = resume)', dim)],
            [('  ', ''), ('ccd accounts', sky + ';1'), ('   every account and how much is left', dim)],
            [('  ', ''), ('ccd add', sky + ';1'), ('        add another account', dim)],
            [('  ', ''), ('cx', sky + ';1'), ('             the same for Codex: cxm, cxr, cx add', dim)], []]


def cmd_setup(args):
    """The first run: say what ccd does, find the Claude Code login, offer to add accounts."""
    global PLAIN
    try:
        ask = Ask()
    except (OSError, termios.error):
        PLAIN = True  # an agent or a script installed it: plain lines, no questions
        shown = usage_screen()
        print('\n'.join(paint(l, 100) for l in [[('ccd %s is installed.' % VERSION, '')], []] + how_to(100)
                        + ([[('/usage in Claude Code now shows all your accounts.', '')]] if shown else [])
                        + [[('Add your other Claude accounts with: ccd add (it needs a terminal and a browser sign-in)', '')]]))
        return 0
    try:
        teal, dim, warm = colour(STOPS[0]), '2', colour((251, 191, 36))
        cols = ask.cols()
        ask.say(welcome(cols))
        me = login()
        has = os.access(CLAUDE, os.X_OK)
        ask.say([[('  ✓ ' if has else '  ✗ ', teal if has else warm),
                  ('Claude Code found' if has else 'Claude Code is not installed yet: https://claude.com/claude-code', '')],
                 [('  ✓ ' if me else '  · ', teal if me else dim),
                  (me['label'] if me else 'Not signed in to Claude Code yet: run claude once and sign in', '')]]
                + [[('  ✓ ', teal), (named(label, plan), '')] for _, label, plan in added()] + [[]])
        first = True
        while True:
            q = 'Add another Claude account now?' if first else 'Add one more?'
            a = ask.choose(q, [('Add one', 'you sign in to it in the browser'), ('Not now', 'ccd add, any time')],
                           at=0 if first else 1)
            first = False
            if a != 0:
                break
            ask.say([[]])
            try:
                add_here(ask)
            except KeyboardInterrupt:
                ask.say([[]])
        if CODEX:  # Codex too: cx
            ask.say([[], [('  ✓ ', teal), ('Codex found', '')]]
                    + ([[('  ✓ ', teal), ('Your Codex login', '')]] if os.path.isdir(CODEX_MAIN) else [])
                    + [[('  ✓ ', teal), (label, '')] for _, label, _ in codex_added()] + [[]])
            first = True
            while True:
                q = 'Add another Codex account now?' if first else 'Add one more?'
                a = ask.choose(q, [('Add one', 'you sign in to it in the browser'), ('Not now', 'cx add, any time')],
                               at=0 if first else 1)
                first = False
                if a != 0:
                    break
                ask.say([[]])
                try:
                    cx_add_here(ask)
                except KeyboardInterrupt:
                    ask.say([[]])
        if usage_screen():
            ask.say([[], [('  ✓ ', teal), ('/usage in Claude Code now shows all your accounts', '')]])
        ask.say([[], [('  ✦ ', teal), ('ccd', teal + ';1'), ('  v%s is ready' % VERSION, dim)], []] + how_to(cols))
        return 0
    finally:
        ask.close()


def cmd_uninstall(args):
    """`ccd uninstall`: remove ccd, its settings and the tokens it kept. Chats and Claude Code are left alone."""
    mine = added()
    if '--yes' not in args:
        try:
            ask = Ask()
        except (OSError, termios.error):
            sys.exit('ccd uninstall: no terminal to ask in. Run ccd uninstall --yes to go ahead.')
        try:
            a = ask.choose('Remove ccd?', [('Remove it', 'and forget %d added account%s' % (len(mine), '' if len(mine) == 1 else 's')),
                                           ('Keep it', '')], note='Your chats and your Claude Code login stay as they are.', at=1)
        finally:
            ask.close()
        if a != 0:
            return 130
    for waited in range(90):  # an update that is running would put ccd back: wait for it, then keep new ones out
        if take_lock():
            break
        if not waited:
            print('ccd: waiting for a ccd update to finish…', file=sys.stderr)
        time.sleep(1)
    for key, _, _ in mine:
        token_del(key, helper_too=False)  # a login helper's tokens may serve other Macs: only this Mac's copies go
    if not file_store():  # and any left behind by a settings file that was lost or edited
        for _ in range(100):
            try:
                if subprocess.run([SECURITY, 'delete-generic-password', '-s', SERVICE, '-l', 'ccd account'] + keychain(),
                                  capture_output=True, timeout=5).returncode:
                    break
            except subprocess.SubprocessError:
                break
    usage_screen_off()
    for name in ('config.json', 'tokens.json', 'moves.log', 'picks.log', 'config.json.tmp', 'tokens.json.tmp',
                 'update-checked', 'updated', 'update.log', 'codex-chats.log', 'names', 'usage-screen', 'usage-screen-tried',
                 'usage.json', 'usage.json.lock') + tuple(os.path.basename(f) for f in glob.glob(USAGE + '.*.tmp')):
        try:
            os.unlink(os.path.join(HOME, name))
        except OSError:
            pass
    shutil.rmtree(OLD_CHATS, ignore_errors=True)  # chats saved at light moves (the chats themselves stay in Claude Code)
    try:
        os.rmdir(CODEX_MOVING)  # empty unless a cx is moving a chat right now
    except OSError:
        pass
    try:
        os.rmdir(HOME)  # only if nothing else is in it
    except OSError:
        pass
    me = os.path.realpath(sys.argv[0])
    for d in os.environ.get('PATH', '').split(':') + [os.path.expanduser('~/.local/bin')]:
        for n in ('ccd', 'ccdm', 'ccdr', 'cx', 'cxm', 'cxr'):
            p = os.path.join(d, n)
            if os.path.islink(p) and os.path.realpath(p) == me:
                os.unlink(p)
    share = os.path.expanduser('~/.local/share/ccd')
    if os.path.dirname(me) == os.path.realpath(share):
        shutil.rmtree(share, ignore_errors=True)
    free_lock()  # last: an update that starts after this finds no ccd to update
    try:
        os.rmdir(HOME)
    except OSError:
        pass
    print('ccd: removed, with its /usage screen. Your chats, your Claude Code login and your Codex folders are untouched.')
    return 0


def cmd_help(args):
    found = addons()
    print('\n\n'.join(__doc__.split('\n\n')[:3]) + '\n\nAny other words go to claude as they are.'
          + ('\n\nAdd-ons on this Mac: %s' % ', '.join('ccd ' + w for w in found) if found else ''))
    return 0


def addon(word):
    """An add-on command: `ccd <word>` runs the program ccd-<word> on the PATH, the way git, kubectl and gh run theirs.
    ccd's own commands always win; only a plain lowercase word can name one, so a first message for claude can't;
    ccd-token-* programs are login helpers, not commands."""
    if word in COMMANDS or not ADDON_WORD.fullmatch(word) or word.startswith('token-'):
        return None
    return on_path('ccd-' + word)


def addons():
    """The add-on commands on the PATH, by their word, each once."""
    found = []
    for d in os.environ.get('PATH', '').split(os.pathsep):
        try:
            names = sorted(os.listdir(d or '.'))
        except OSError:
            continue
        for n in names:
            if n.startswith('ccd-') and n[4:] not in found and addon(n[4:]):
                found.append(n[4:])
    return found


REPO = 'udayanwalvekar/ccd'
LATEST = 'https://raw.githubusercontent.com/%s/main/ccd.sh' % REPO
CHECKED = os.path.join(HOME, 'update-checked')  # its time = when a chat start last looked for a newer ccd
UPDATED = os.path.join(HOME, 'updated')  # "1.0.5 1.0.6", left by a background update for the next start to say
LOCK = os.path.join(HOME, 'update-lock')
CHECK_EVERY = 24 * 3600
PROGRAM = os.path.expanduser('~/.local/share/ccd/ccd')  # where ccd.sh installs the program; only that copy updates


def take_lock():
    """True when this process now holds the update lock. One older than an hour was left by an update that was
    killed (a shutdown) and is taken over."""
    try:
        os.makedirs(HOME, mode=0o700, exist_ok=True)
        os.mkdir(LOCK)
        return True
    except FileExistsError:
        try:
            if time.time() - os.path.getmtime(LOCK) < 3600:
                return False
            os.utime(LOCK)
            return True
        except OSError:
            return False
    except OSError:
        return False


def free_lock():
    try:
        os.rmdir(LOCK)
    except OSError:
        pass


NAMES = os.path.join(HOME, 'names')  # names add_names has already dealt with, one a line: never twice


def add_names():
    """A background update replaces only the program (never links: it may run from a bot or a launchd job), so the
    names a newer ccd brings (cx, cxm and cxr in 1.1.0) get their link here instead: once, on a chat start typed in
    a terminal, next to the link that was typed, if that folder is on PATH. A name that already finds a program
    (someone else's cx anywhere on PATH) is left alone, and a link he deletes is not made again."""
    me = sys.argv[0] if sys.argv else ''
    here = os.path.dirname(os.path.abspath(me))
    on_path = [os.path.realpath(d) for d in os.environ.get('PATH', '').split(':') if d]
    if not (os.path.islink(me) and os.path.realpath(me) == os.path.realpath(PROGRAM)
            and os.path.realpath(here) in on_path and sys.stderr.isatty()):
        return
    try:
        with open(NAMES) as f:
            done = set(f.read().split())
    except OSError:
        done = set()
    made = []
    for n in ('ccd', 'ccdm', 'ccdr', 'cx', 'cxm', 'cxr'):
        if n in done:
            continue
        p = os.path.join(here, n)
        if shutil.which(n) is None and not os.path.lexists(p):
            try:
                os.symlink(PROGRAM, p)
                made.append(n)
            except OSError:
                continue  # a folder he can't write to: nothing made, tried again next time
        done.add(n)
    try:
        os.makedirs(HOME, mode=0o700, exist_ok=True)
        with open(NAMES, 'w') as f:
            f.write('\n'.join(sorted(done)) + '\n')
    except OSError:
        pass
    if 'cx' in made:
        line = 'ccd: cx, cxm and cxr are here too: ccd for Codex (cx help).'
        for rc in ('~/.zshrc', '~/.bashrc', '~/.bash_profile', '~/.zprofile'):
            try:
                with open(os.path.expanduser(rc)) as f:
                    text = f.read()
            except OSError:
                continue
            if re.search(r'^\s*(alias\s+(cx|cxm|cxr)=|function\s+(cx|cxm|cxr)\b|(cx|cxm|cxr)\s*\(\))', text, re.M):
                line += ' Your %s has its own cx, which wins: remove it to use this one.' % rc
                break
        print(line, file=sys.stderr)


PLUGIN_DIR = os.path.expanduser('~/.local/share/ccd/claude')  # ccd.sh writes the /usage plugin here (marketplace "ccd")
USAGE_SET = os.path.join(HOME, 'usage-screen')  # the /usage version last switched on in Claude Code, or "off"
USAGE_TRIED = os.path.join(HOME, 'usage-screen-tried')  # "<version> <time>" of an attempt that hasn't worked yet


def claude_plugin(*words):
    try:
        return subprocess.run([CLAUDE, 'plugin'] + list(words), capture_output=True, text=True, timeout=20,
                              stdin=subprocess.DEVNULL)
    except (OSError, subprocess.SubprocessError):
        return None


def claude_listed(*words):
    """`claude plugin [marketplace] list --json` as {id or name: entry}, or None when Claude Code doesn't answer."""
    r = claude_plugin(*(words + ('list', '--json')))
    try:
        return {e.get('id') or e.get('name'): e for e in json.loads(r.stdout)} if r and r.returncode == 0 else None
    except (ValueError, AttributeError, TypeError):
        return None


def ours(market):
    return bool(market) and os.path.realpath(market.get('path') or '') == os.path.realpath(PLUGIN_DIR)


def usage_screen():
    """/usage in Claude Code shows every account with its 5-hour and weekly limits: the plugin usage@ccd, which comes
    inside ccd (ccd.sh writes it to PLUGIN_DIR). It is switched on here, once for each new version of it, at install
    and on a chat start typed in a terminal (a background update can't: it may run from a bot), before claude starts,
    so the chat starting now has it: about a second, once. An attempt that doesn't take (no Claude Code that answers,
    a refused install, someone else's marketplace called ccd) is tried again a day later, never at every start.
    Someone who removed it (`claude plugin uninstall usage@ccd`) keeps it removed. "usage_screen": false in the
    settings takes it out again (Claude Code's own /usage comes back) and keeps it out. True when it was switched on
    just now, for the first time."""
    try:
        with open(USAGE_SET) as f:
            done = f.read().strip()
    except OSError:
        done = ''
    off = settings().get('usage_screen', True) is False
    if off and done in ('', 'off'):
        return False
    try:
        with open(USAGE_TRIED) as f:
            tried, at = f.read().split()
        if tried == ('remove' if off else '') + _usage_version() and time.time() - float(at) < CHECK_EVERY:
            return False  # an attempt for this already failed today
    except (OSError, ValueError):
        pass
    want = _usage_version()
    if not off and (not want or done in (want, 'off')):
        return False
    try:
        os.makedirs(HOME, mode=0o700, exist_ok=True)
        with open(USAGE_TRIED, 'w') as f:  # first: whatever stops this attempt, the next waits a day
            f.write('%s %d\n' % (('remove' if off else '') + want, time.time()))
    except OSError:
        pass

    def keep(what):  # what is switched on now ('' = nothing); the failed attempt is over
        try:
            if what:
                with open(USAGE_SET, 'w') as f:
                    f.write(what + '\n')
            else:
                os.unlink(USAGE_SET)
        except OSError:
            pass
        try:
            os.unlink(USAGE_TRIED)
        except OSError:
            pass
    if off:  # switched off in the settings after ccd switched it on: take it out
        if usage_screen_off():
            keep('')
        return False
    have, markets = claude_listed(), claude_listed('marketplace')
    if have is None or markets is None:
        return False  # no Claude Code that answers
    if markets.get('ccd') and not ours(markets['ccd']):
        return False  # someone else's marketplace is called ccd: left alone
    mine = have.get('usage@ccd')
    if done and not mine:  # switched on before, gone now: they removed it
        keep('off')
        return False
    if markets.get('ccd'):
        claude_plugin('marketplace', 'update', 'ccd')
    else:
        claude_plugin('marketplace', 'add', PLUGIN_DIR)
    if mine:
        claude_plugin('update', 'usage@ccd')
    else:
        claude_plugin('install', 'usage@ccd', '--scope', 'user')
    if ((claude_listed() or {}).get('usage@ccd') or {}).get('version') != want:
        return False  # didn't take
    keep(want)
    return not done


def _usage_version():
    """The version of the /usage plugin ccd.sh put next to the program ('' when there is none)."""
    try:
        with open(os.path.join(PLUGIN_DIR, 'usage', '.claude-plugin', 'plugin.json')) as f:
            v = json.load(f)['version']
        return v if isinstance(v, str) and v and ' ' not in v else ''
    except (OSError, ValueError, KeyError, TypeError):
        return ''


def usage_screen_off():
    """Take the /usage plugin and its marketplace out of Claude Code, only if they are ccd's (for ccd uninstall and
    "usage_screen": false). False when Claude Code didn't answer."""
    markets = claude_listed('marketplace')
    if markets is None:
        return False
    if not ours(markets.get('ccd')):
        return True
    if 'usage@ccd' in (claude_listed() or {}):
        claude_plugin('uninstall', 'usage@ccd')
    claude_plugin('marketplace', 'remove', 'ccd')
    return True


def self_update():
    """Like Claude Code: a chat start looks for a newer ccd at most once a day, in the background, and installs it
    for the next start, which says so once. The chat that starts now keeps the ccd it started with; nothing asks.
    Off: "self_update": false in the settings, or CCD_SELF_UPDATE=0 for one start."""
    try:
        with open(UPDATED) as f:
            was = f.read().split()
        os.unlink(UPDATED)
        if len(was) == 2 and was[1] == VERSION:  # a note older than what runs now (a later `ccd update`) is dropped
            print('ccd updated itself: %s → %s' % tuple(was), file=sys.stderr)
    except OSError:
        pass
    if os.environ.get('CCD_SELF_UPDATE') == '0' or settings().get('self_update', True) is False:
        return
    if os.path.realpath(__file__) != os.path.realpath(PROGRAM):  # a copy run from elsewhere (a checkout) never would
        return
    add_names()  # after an update in the background: the names it couldn't link
    try:
        if time.time() - os.path.getmtime(CHECKED) < CHECK_EVERY:
            return
    except OSError:
        pass  # never checked
    try:
        os.makedirs(HOME, mode=0o700, exist_ok=True)
        open(CHECKED, 'w').close()  # first, so chats started in the same minute don't all check
        with open(os.path.join(HOME, 'update.log'), 'a') as log:
            subprocess.Popen([sys.executable, '-I', os.path.realpath(__file__), 'update', '--auto'],
                             stdin=subprocess.DEVNULL, stdout=log, stderr=log, start_new_session=True, close_fds=True)
    except OSError:
        pass


def cmd_update(args):
    """`ccd update`: fetch the newest ccd.sh and run it over this one. Accounts and settings stay as they are.
    `ccd update --auto` is the once-a-day background check (self_update): it writes only dated lines to its log,
    never exits with an error, and leaves a note for the next start to say."""
    quiet = '--auto' in args
    if not take_lock():  # one update at a time (two would write the same new file), and never during an uninstall
        if quiet:
            return 0
        sys.exit('ccd update: another ccd update is running. Try again in a minute.')
    try:
        return update(args, quiet)
    except Exception as e:
        if not quiet:
            raise
        print('%s ccd update --auto: %r' % (time.strftime('%Y-%m-%d %H:%M'), e))  # a background check never fails
        return 0
    finally:
        free_lock()


def update(args, quiet):
    import tempfile

    def stop(why):
        if quiet:
            print('%s %s' % (time.strftime('%Y-%m-%d %H:%M'), why))
            return 0
        sys.exit('ccd update: ' + why)
    if not quiet:
        print('ccd: checking for a newer ccd…', file=sys.stderr)
    try:
        body = urllib.request.urlopen(LATEST + '?v=%d' % time.time(), timeout=20).read()
    except Exception as e:
        return stop("couldn't reach GitHub (%s). Nothing changed." % (getattr(e, 'reason', None) or e))
    found = re.search(rb"^VERSION = '([0-9.]+)'$", body, re.M)
    if not (body.startswith(b'#!/usr/bin/env bash') and b'CCD_PROGRAM_END' in body and found):
        return stop("what came back doesn't look like ccd. Nothing changed.")
    new = found.group(1).decode()
    number = lambda v: tuple(int(x) for x in v.split('.') if x.isdigit())
    if number(new) <= number(VERSION) and '--force' not in args:
        if not quiet:
            print('ccd: you have the newest, %s' % VERSION)
        return 0
    if quiet and not os.path.exists(PROGRAM):  # removed meanwhile (an uninstall): never put it back
        return stop('ccd is no longer installed. Nothing changed.')
    with tempfile.NamedTemporaryFile('wb', suffix='.sh', delete=False) as f:
        f.write(body)
    env = dict(os.environ, CCD_NO_SETUP='1')
    if quiet:
        env['CCD_PROGRAM_ONLY'] = '1'  # in the background: the program only, never the links or the shell settings
    try:
        code = subprocess.run(['/bin/bash', f.name], env=env, stdout=subprocess.DEVNULL).returncode
    finally:
        os.unlink(f.name)
    if code:
        return stop('the update to %s did not finish. The ccd you had still works.' % new)
    if quiet:
        print('%s updated %s → %s' % (time.strftime('%Y-%m-%d %H:%M'), VERSION, new))
        with open(UPDATED, 'w') as f:
            f.write('%s %s\n' % (VERSION, new))
    else:
        try:
            os.unlink(UPDATED)  # a note from an earlier background update is out of date now
        except OSError:
            pass
        print('ccd: updated %s → %s' % (VERSION, new))
    return 0


def cmd_version(args):
    print('%s %s' % ('cx' if os.path.basename(sys.argv[0] if sys.argv else '') in ('cx', 'cxm', 'cxr') else 'ccd', VERSION))
    return 0


# ---- cx: the same for Codex ----------------------------------------------------------------------------------
# Codex keeps a login in a folder (CODEX_HOME), not in a token it can be handed, so a Codex account is a folder:
# ~/.codex is the usual one and `cx add` makes ~/.codex-<name> for each other one. A chat stays in the folder of
# the account it ran on; cxr copies it into the folder of the account it carries on with.
CX_DOC = """cx = ccd for Codex: every chat starts in yolo (codex --dangerously-bypass-approvals-and-sandbox).

cx: start Codex on whichever of your Codex accounts has the most room left, and carry a chat over to another of your
accounts by itself when the one it is on runs out.

  cx              start a chat on the account with the most room
  cxm             choose the account from a list first (m = manual)
  cxr             reopen a chat on another account, e.g. one that stopped at its limit (r = resume)
  cx add          add another of your Codex accounts (its own folder, ~/.codex-<name>, signed in in the browser)
  cx accounts     every Codex account with its 5-hour and weekly limits
  cx remove X     forget an account (its folder and chats stay)
  cx 200 / 100    only accounts on that plan ($ a month)

Your usual Codex login (~/.codex) needs no setup. An added account's folder links config.toml, AGENTS.md, rules,
skills and its chats (sessions) to ~/.codex, so every account works the same and every chat can be reopened on any
account, by cx or by plain `codex resume`. Limits are read from Codex itself (codex app-server, in that
account's folder): ccd never reads or moves a Codex token.

Every chat cx starts in a terminal is watched, as ccd watches Claude chats: when it stops at a usage limit while
another account has room, cx closes it and reopens the same chat there, in the same window. `CCD_AUTO=0` switches
that off, and a chat started with words of its own for codex is never watched.
Settings: ~/.config/ccd/config.json ("codex_args": the words every chat starts with, [] for Codex's own approvals).
Your own approval or sandbox words (--sandbox, --ask-for-approval, --approve-for-me) replace the default for that chat."""
CODEX_MAIN = os.path.expanduser(os.environ.get('CCD_CODEX_MAIN') or os.environ.get('CODEX_HOME') or '~/.codex')
CODEX_SHARED = ('config.toml', 'AGENTS.md', 'rules', 'skills')  # a new account's folder links these to ~/.codex
CODEX_CHATS = ('sessions', 'archived_sessions')  # every account's folder links these to ~/.codex: one set of chats
CODEX_SKIP_PROMPTS = ['--dangerously-bypass-approvals-and-sandbox']
CODEX_MODES = ('--sandbox', '-s', '--ask-for-approval', '-a', '--approve-for-me', '--full-auto', '--yolo',
               '--dangerously-bypass-approvals-and-sandbox')
CODEX_LIMIT = 'usage_limit_exceeded'  # what Codex writes into the chat when the account is used up
CODEX_PLANS = {'plus': 20, 'prolite': 100, 'pro': 200}  # ChatGPT's plan names -> $ a month
CODEX_SHELLS = ('sh', 'bash', 'zsh', 'dash', 'fish')  # what Codex runs its commands in
CODEX_BUSY_MAX = 3600  # a command still working after an hour no longer holds the move
CODEX_RAN_ON = os.path.join(os.path.dirname(MOVES), 'codex-chats.log')  # chat id -> the account it last ran on
CODEX_MOVING = os.path.join(os.path.dirname(MOVES), 'codex-moving')  # <chat id>: the cx moving it, while no window has it


def find_codex():
    me = os.path.realpath(sys.argv[0]) if sys.argv and sys.argv[0] else ''
    for path in (shutil.which('codex'), '/opt/homebrew/bin/codex', '/usr/local/bin/codex'):
        if path and os.access(path, os.X_OK) and os.path.realpath(path) != me:
            return path
    return None


CODEX = find_codex()


def codex_flags(d, words):
    """The words a Codex chat starts with: no approvals and no sandbox, unless the settings say otherwise or his
    own words already choose an approval or sandbox mode."""
    own = words[:words.index('--')] if '--' in words else words
    if any(w.partition('=')[0] in CODEX_MODES for w in own):
        return []
    if settings_fault():  # unread, they may say to ask first: so Codex asks
        return []
    flags = d.get('codex_args', CODEX_SKIP_PROMPTS)
    return [w for w in flags if isinstance(w, str)] if isinstance(flags, list) else list(CODEX_SKIP_PROMPTS)


def codex_added():
    """The Codex accounts added with `cx add`: [(key, label, folder)]."""
    out = []
    for a in settings().get('codex_accounts') or []:
        if isinstance(a, dict) and all(isinstance(a.get(k), str) and a.get(k) for k in ('key', 'label', 'home')):
            out.append((a['key'], a['label'], a['home']))
    return out


def codex_accounts():
    return [{'key': 'main', 'label': 'Your Codex login', 'home': CODEX_MAIN}] + [
        {'key': k, 'label': l, 'home': h} for k, l, h in codex_added()]


def codex_share(home):
    """Keep this account's chats with every other account's, the way all Claude accounts share ~/.claude: its
    sessions folders become links to ~/.codex's, and chats already in it move there once. Each file is moved
    whole by a rename, so a Codex that is writing one carries on writing it, and the old paths still lead to it.
    A file that is in both places keeps its newer copy; the older one goes to ~/.codex/sessions-older-copies.
    Returns how many chats moved."""
    moved = 0
    for name in CODEX_CHATS:
        link, there = os.path.join(home, name), os.path.join(CODEX_MAIN, name)
        if os.path.realpath(home) == os.path.realpath(CODEX_MAIN):
            continue
        os.makedirs(there, exist_ok=True)
        left = []  # folders a share that was cut short (a crash, two cx at once) left half moved
        for d in glob.glob(glob.escape(link) + '.cx*-moving-*'):
            if os.path.islink(d):  # a link another cx renamed, not chats: merging it would move the shared ones
                os.unlink(d)
                continue
            pid = d.rpartition('-')[2]
            if not (pid.isdigit() and int(pid) != os.getpid() and running(int(pid))):
                left.append(d)
        if os.path.lexists(link) and not os.path.islink(link) and os.path.isdir(link):
            old = '%s.cx-moving-%d' % (link, os.getpid())
            os.rename(link, old)  # then the link straight away: a Codex starting a chat now finds the shared folder
            try:
                os.symlink(there, link)
            except OSError:
                os.rename(old, link)
                raise
            left.append(old)
        elif not os.path.lexists(link):
            os.symlink(there, link)
        for old in left:
            moved += codex_merge(old, there, home)
    return moved


def codex_merge(old, there, home):
    """Move every file from `old` into the shared folder `there`, then remove `old`. A file that is in both keeps
    its newer copy; the older goes to ~/.codex/sessions-older-copies. Returns how many chats moved."""
    moved = 0
    if os.path.islink(old):
        return moved
    for top, _, files in os.walk(old):
        for f in files:
            src = os.path.join(top, f)
            dst = os.path.join(there, os.path.relpath(src, old))
            os.makedirs(os.path.dirname(dst), exist_ok=True)
            if os.path.lexists(dst):
                newer, older = (src, dst) if os.path.getmtime(src) > os.path.getmtime(dst) else (dst, src)
                keep = os.path.join(CODEX_MAIN, 'sessions-older-copies', os.path.basename(home), os.path.relpath(src, old))
                os.makedirs(os.path.dirname(keep), exist_ok=True)
                shutil.move(older, keep)
                if newer == src:
                    shutil.move(src, dst)
            else:
                shutil.move(src, dst)  # a rename on one disk, so a Codex writing it carries on; else a copy
            moved += f.endswith('.jsonl')
    for top, dirs, files in os.walk(old, topdown=False):
        try:
            os.rmdir(top)
        except OSError:
            pass
    return moved


def codex_env(home):
    """The environment a Codex of this account runs in. Each account keeps its own records (its databases); the
    chat files they point at are shared, and Codex finds a chat from another account by its file. (Pointing every
    account at one set of databases splits a queued message from the chat it is for: `codex queue` goes through
    the account's own background server, which keeps its own databases.)"""
    return dict(os.environ, CODEX_HOME=home, CCD_CODEX_MAIN=CODEX_MAIN)


def codex_share_all():
    """Every added account shares the chats in ~/.codex; says so once when chats move."""
    for key, label, home in codex_added():
        try:
            n = codex_share(home) if os.path.isdir(home) else 0
        except OSError as e:
            print('cx: could not share the chats of %s with your other accounts (%s)' % (label, e), file=sys.stderr)
            continue
        if n:
            print('cx: moved %d chats of %s into ~/.codex/sessions, so every account sees them' % (n, label),
                  file=sys.stderr)


def codex_ask(home, methods, timeout=20):
    """Put questions to Codex's own app server, run in that account's folder: {method: answer or None}. Codex
    answers from the login kept there and renews it itself when it needs to."""
    p = subprocess.Popen([CODEX, 'app-server'], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                         stderr=subprocess.DEVNULL, env=dict(os.environ, CODEX_HOME=home))
    asked = dict(enumerate(methods, 2))
    said = [{'id': 1, 'method': 'initialize', 'params': {'clientInfo': {'name': 'ccd', 'version': VERSION},
                                                          'capabilities': {'experimentalApi': True}}},
            {'method': 'initialized'}] + [{'id': n, 'method': m, 'params': {}} for n, m in asked.items()]
    got, buf, end = {}, b'', time.time() + timeout
    try:
        p.stdin.write(b''.join(json.dumps(m).encode() + b'\n' for m in said))
        p.stdin.flush()
        while len(got) < len(asked) and time.time() < end:
            if not select.select([p.stdout], [], [], max(0, end - time.time()))[0]:
                break
            part = os.read(p.stdout.fileno(), 1 << 16)
            if not part:
                break
            *lines, buf = (buf + part).split(b'\n')
            for line in lines:
                try:
                    m = json.loads(line)
                except ValueError:
                    continue
                if isinstance(m, dict) and m.get('id') in asked and 'method' not in m:  # not a request of its own
                    got[asked[m['id']]] = m['result'] if isinstance(m.get('result'), dict) else None
    finally:
        p.kill()
        p.wait()
        for pipe in (p.stdin, p.stdout):
            try:
                pipe.close()
            except OSError:
                pass
    return got


def codex_ping(acct):
    """A Codex account's 5-hour and weekly use, kept the way ccd keeps a Claude account's."""
    if not CODEX:
        acct['error'] = 'Codex is not installed'
        return acct
    if not os.path.isdir(acct['home']):
        acct['error'] = 'its folder %s is gone' % acct['home'].replace(os.path.expanduser('~'), '~', 1)
        return acct
    try:
        got = codex_ask(acct['home'], ['account/read', 'account/rateLimits/read'])
    except (OSError, ValueError):
        got = {}
    me = got.get('account/read')
    if me is None:
        acct['error'] = 'no answer from codex'
        return acct
    if not me.get('account'):
        acct['error'] = 'not signed in: ' + ('run codex once and sign in' if acct['key'] == 'main'
                                             else 'cx add %s signs it in again' % acct['label'])
        return acct
    acct['plan'] = CODEX_PLANS.get(me['account'].get('planType'))
    workspace = (me.get('workspaceRouting') or {}).get('chatgptAccountId') or me['account'].get('email')
    if me.get('userId') and workspace:  # one person's own limits: their user and the ChatGPT account they work in
        acct['org'] = '%s/%s' % (me['userId'], workspace)
    limits = (got.get('account/rateLimits/read') or {}).get('rateLimits') or {}
    if not any(isinstance(limits.get(w), dict) for w in ('primary', 'secondary')):  # unknown is not empty
        acct['error'] = 'codex did not say how much is left'
        return acct
    acct.update(five=0.0, week=0.0, five_reset=0, week_reset=0, only_week=True)
    filled = set()
    for place, w in (('five', limits.get('primary')), ('week', limits.get('secondary'))):
        if not isinstance(w, dict):
            continue
        mins = w.get('windowDurationMins')
        which = place if not isinstance(mins, (int, float)) else 'five' if mins <= 1440 else 'week'
        if which in filled:  # never two windows in one slot: the fuller one counts
            if float(w.get('usedPercent') or 0) / 100 <= acct[which]:
                continue
        filled.add(which)
        acct['only_week'] = acct['only_week'] and which == 'week'
        reset = w.get('resetsAt') or 0
        used = 0.0 if reset and reset <= time.time() else min(max(float(w.get('usedPercent') or 0) / 100, 0.0), 1.0)
        acct[which], acct[which + '_reset'] = used, reset
    acct['blocked'] = bool(limits.get('rateLimitReachedType')) or max(acct['five'], acct['week']) >= 1
    return acct


def codex_check(accts, menu=None):
    """Every account checked at once (a check starts codex and takes a few seconds)."""
    if not accts:
        return []
    pool = ThreadPoolExecutor(len(accts))
    try:
        return list(pool.map(codex_ping, accts))
    finally:
        pool.shutdown(wait=not menu, cancel_futures=True)


def codex_files(home):
    try:
        return glob.glob(os.path.join(glob.escape(home), 'sessions', '*', '*', '*', 'rollout-*.jsonl'))
    except OSError:
        return []


def codex_events(lines):
    """('said', his words) and ('stop', stopped at a usage limit?) from a run of chat lines, in order."""
    out = []
    for line in lines:
        if b'"UserMessage"' not in line and b'"task_complete"' not in line:
            continue
        try:
            p = json.loads(line).get('payload') or {}
        except (ValueError, AttributeError):
            continue
        item = p.get('item') or {}
        if p.get('type') == 'task_complete':
            out.append(('stop', (p.get('error') or {}).get('codex_error_info') == CODEX_LIMIT))
        elif p.get('type') == 'item_completed' and item.get('type') == 'UserMessage':
            text = ' '.join(c.get('text') or '' for c in item.get('content') or [] if isinstance(c, dict))
            if text.strip():
                out.append(('said', ' '.join(text.split())))
    return out


def codex_meta(path):
    """The first line of a Codex chat file (session_meta), or {}."""
    try:
        with open(path, 'rb') as f:
            m = json.loads(f.readline(1 << 20))
        return dict(m.get('payload') or {}, timestamp=(m.get('payload') or {}).get('timestamp') or m.get('timestamp'))
    except (OSError, ValueError, AttributeError, TypeError):
        return {}


def codex_own(meta):
    """Is this a chat he had in the terminal? Not a `codex exec` run, nor a sub-agent's thread (which also says
    codex-tui, and runs in the same window)."""
    src = meta.get('source')
    return (meta.get('originator') == 'codex-tui' and isinstance(meta.get('id'), str)
            and not (isinstance(src, dict) and 'subagent' in src) and not meta.get('parent_thread_id'))


def read_codex_chat(path, acct):
    """One Codex chat, shaped like a ccdr chat; None if it is not one he had in the terminal (a `codex exec` run,
    or a helper Codex started by itself)."""
    try:
        with open(path, 'rb') as f:
            meta = json.loads(f.readline(1 << 20)).get('payload') or {}
            if not codex_own(meta):
                return None
            head = f.read(1 << 18).split(b'\n')
            size = os.fstat(f.fileno()).st_size
            f.seek(max(0, size - TAIL))
            tail = f.read().split(b'\n')
        when = os.path.getmtime(path)
    except (OSError, ValueError, AttributeError):
        return None
    first = [w for k, w in codex_events(head) if k == 'said']
    last = codex_events(tail[1:] if size > TAIL else tail)
    said = [w for k, w in last if k == 'said']
    title = (first or said or ['(no words yet)'])[0]
    return {'id': meta['id'], 'title': title, 'said': said[-1] if said else None, 'when': when,
            'cwd': meta.get('cwd') if isinstance(meta.get('cwd'), str) else None,
            'limited': bool(last and last[-1] == ('stop', True)), 'account': acct['key'], 'home': acct['home'],
            'path': path, 'open': None, 'creator': '%s/%s' % (meta.get('creator_user_id'), meta.get('creator_account_id'))
            if meta.get('creator_user_id') and meta.get('creator_account_id') else None}


def codex_open_files():
    """The chat files Codex windows have open right now, with the process that holds each (Codex keeps a chat's
    file open while it is up): {path: pid}; None if that can't be seen."""
    try:
        out = subprocess.run(['/usr/sbin/lsof', '-w', '-Fpn', '-c', 'codex'], capture_output=True, text=True,
                             timeout=10).stdout
    except Exception:
        return None
    held, pid = {}, None
    for l in out.splitlines():
        if l.startswith('p') and l[1:].isdigit():
            pid = int(l[1:])
        elif l.startswith('n') and l.endswith('.jsonl'):
            held[os.path.realpath(l[1:])] = pid
    return held


def codex_moving(sid, boss=None, done=False):
    """Between closing a chat's window and reopening it, the cx moving it leaves its number here, so cxr waits.
    With no boss: is a live cx moving that chat now?"""
    mark = os.path.join(CODEX_MOVING, sid)
    try:
        if done:
            os.unlink(mark)
        elif boss:
            os.makedirs(CODEX_MOVING, exist_ok=True)
            with open(mark, 'w') as f:
                f.write(str(boss))
        else:
            with open(mark) as f:
                pid = f.read().strip()
            return pid.isdigit() and int(pid) != os.getpid() and running(int(pid))
    except OSError:
        pass
    return False


def codex_ran_on(sid=None, key=None):
    """Note that chat `sid` now runs on account `key`; or, with no key, the account it last ran on (or None)."""
    try:
        if key:
            os.makedirs(os.path.dirname(CODEX_RAN_ON), exist_ok=True)
            with open(CODEX_RAN_ON, 'a') as f:
                f.write('%s %s\n' % (sid, key))
            if os.path.getsize(CODEX_RAN_ON) > 1 << 20:  # keep the newest half
                with open(CODEX_RAN_ON) as f:
                    lines = f.readlines()
                with open(CODEX_RAN_ON, 'w') as f:
                    f.writelines(lines[len(lines) // 2:])
            return key
        with open(CODEX_RAN_ON) as f:
            last = [l.split()[1] for l in f if l.split()[:1] == [sid] and len(l.split()) == 2]
        return last[-1] if last else None
    except OSError:
        return None


def codex_chats(now=None, sid=None):
    """His Codex chats across every account: the last two days' (or the one with this id, however old), those that
    stopped at a limit first, then newest first. A chat copied to another account is listed once, as its newest copy."""
    now = now or time.time()
    best, seen = {}, set()
    for acct in codex_accounts():
        folder = os.path.realpath(os.path.join(acct['home'], 'sessions'))
        if folder in seen:
            continue  # the same chats as an account already looked at
        seen.add(folder)
        shared = any(os.path.realpath(os.path.join(h, 'sessions')) == folder
                     for k, _, h in codex_added() if k != acct['key'])
        for path in codex_files(acct['home']):
            if sid and not (path.endswith('-%s.jsonl' % sid) and len(sid) >= 32):  # the whole id, never part of it
                continue
            try:
                if not sid and now - os.path.getmtime(path) >= RECENT:
                    continue
            except OSError:
                continue
            c = read_codex_chat(path, acct)
            if c and shared:  # a shared chat's file doesn't say which account it last ran on: cx notes it
                c['account'] = codex_ran_on(c['id'])
            if c and sid and c['id'] != sid:
                continue
            if c and (c['id'] not in best or c['when'] > best[c['id']]['when']):
                best[c['id']] = c
    out = list(best.values())
    live = (codex_open_files() or set()) if out else set()
    for c in out:
        c['open'] = {'name': None} if os.path.realpath(c['path']) in live else None
    return sorted(out, key=lambda c: (not c['limited'], -c['when']))


def codex_carry_chat(given):
    """`cxr`: the chat he wants carried on: the one with this id, or his pick from the list. Exits if none."""
    if given:
        found = codex_chats(sid=given) if re.fullmatch(r'[A-Za-z0-9_-]+', given) else []
        if not found:
            sys.exit('cxr: no Codex chat with the id %s on this Mac. Nothing started.' % given)
        return found[0]
    found = codex_chats()
    if not found:
        sys.exit('cxr: no Codex chat from the last two days to carry on. Nothing started.')
    try:
        menu = Menu('Looking at your chats…')
    except (OSError, termios.error):
        sys.exit("cxr: no terminal to ask in. Nothing started. Give the chat's id: cxr <id>")
    try:
        chat = menu.choose_chat(found)
    except KeyboardInterrupt:
        chat = None
    finally:
        menu.close()
    if chat is None:
        sys.exit(130)
    return chat


def codex_copy(path, home_from, home_to):
    """Put a chat file in another account's folder, whole or not at all (a cut-short copy would be the newest
    and win over the real one). Returns where it went."""
    there = os.path.join(home_to, os.path.relpath(path, home_from))
    if os.path.realpath(os.path.dirname(path)) == os.path.realpath(os.path.dirname(there)):
        return path  # the accounts share their chats: nothing to copy
    if os.environ.get('CCD_DRY_RUN'):
        print('cxr: dry run, would copy the chat to %s' % there, file=sys.stderr)
        return there
    os.makedirs(os.path.dirname(there), exist_ok=True)
    part = os.path.join(os.path.dirname(there), '.cx-copy-%d' % os.getpid())
    try:
        shutil.copy2(path, part)
        os.replace(part, there)
    finally:
        if os.path.lexists(part):
            os.unlink(part)
    return there


def codex_queue(home, sid, message):
    """Queue a message for a chat in that account's folder: it is sent as soon as the chat reopens. (A message
    given to `codex resume` is only typed into the box, waiting for Enter, which nobody may be there to press.)"""
    if os.environ.get('CCD_DRY_RUN'):
        return True
    try:
        return subprocess.run([CODEX, 'queue', '--thread', sid, '--message', message], capture_output=True,
                              env=codex_env(home), timeout=60).returncode == 0
    except (OSError, subprocess.SubprocessError):
        return False


def codex_carry_words(chat, home, extra):
    """The chat is made readable in the folder it carries on in, then: the words that make codex reopen it.
    While it is still open in a window: the same wait screen as ccdr (c opens a copy). Exits if he backs out."""
    there = os.path.join(home, os.path.relpath(chat['path'], chat['home']))
    mine = {os.path.realpath(chat['path']), os.path.realpath(there)}
    bosses = set()

    def still_open():
        live = codex_open_files()
        if live is None:
            return True  # can't see: count it as open
        for path, pid in live.items():  # the cx behind that window may close it and reopen it by itself
            if path in mine and pid:
                boss = behind_of(pid)
                if boss and boss != os.getpid():
                    bosses.add(boss)
        return bool(mine & set(live)) or any(running(b) for b in bosses) or codex_moving(chat['id'])
    copy = False
    if still_open():
        chat['open'] = chat.get('open') or {'name': None}
        if os.environ.get('CCD_DRY_RUN'):
            print('cx: dry run, that chat is still open in another window; a real run waits for it to close',
                  file=sys.stderr)
        else:
            try:
                menu = Menu('Looking at your chats…')
            except (OSError, termios.error):
                sys.exit('cxr: that chat is still open in another window and there is no terminal to ask in. '
                         'Close that window, then try again. Nothing started.')
            try:
                how = menu.wait(chat, still_open, who='codex')
            except KeyboardInterrupt:
                how = None
            finally:
                menu.close()
            if how is None:
                sys.exit(130)
            copy = how == 'copy'
            if not copy:
                time.sleep(0.7)  # the window that just closed is still writing its last lines
    codex_copy(chat['path'], chat['home'], home)
    if chat.get('cwd') and os.path.isdir(chat['cwd']):
        os.chdir(chat['cwd'])  # codex reopens a chat in the folder it is started in
    print('cxr: carrying on “%s”%s' % (cut(chat['title'], 58), ' as a copy' if copy else ''), file=sys.stderr)
    if copy or extra or not chat['limited']:  # a copy is a new chat: its note waits in the box for Enter
        note = [NUDGE_COPY] if copy and chat['limited'] and not extra else []
        return ['fork' if copy else 'resume', chat['id']] + (extra or note)
    if codex_queue(home, chat['id'], NUDGE):
        return ['resume', chat['id']]
    print('cxr: the carry-on note is typed in the box; press Enter to send it', file=sys.stderr)
    return ['resume', chat['id'], NUDGE]


def cx_main(called, args):
    """cx, cxm and cxr: start Codex on the account with the most room, or the one he chooses."""
    if not CODEX:
        sys.exit('cx: Codex is not installed: https://developers.openai.com/codex/cli')
    codex_share_all()
    manual, carry, chat = called in ('cxm', 'cxr'), called == 'cxr', None
    plan = lambda: int(args.pop(0)) if args and args[0] in ('100', '200') else None  # `cx 200` = $200 plans only
    want = plan()
    if carry:
        chat = codex_carry_chat(args.pop(0) if args and not args[0].startswith('-') else None)
        want = want or plan()
    own_words = bool(args)
    accts, menu, pick = codex_accounts(), None, None
    if manual:
        try:
            menu = Menu('Checking your Codex accounts…', who='cx')
        except (OSError, termios.error):
            print('cxm: no terminal to ask in; picking the account with the most room', file=sys.stderr)
    checking = True
    try:
        accts = codex_check(accts, menu)
        checking = False
        if want:
            accts = [a for a in accts if a.get('plan') == want]
        ok = [a for a in accts if 'five' in a and not a['blocked']]
        if chat and chat['limited']:  # not back onto the account it stopped on while another has room
            was = next((a for a in accts if a['key'] == chat['account']), {})
            orgs = {o for o in (was.get('org'), None if chat['account'] else chat.get('creator')) if o}
            ok = [a for a in ok if a['key'] != chat['account'] and a.get('org') not in orgs] or ok
        if menu and ok:
            menu.only = {a['key'] for a in ok}
            pick = menu.choose(rows(accts))
            if pick is None:
                sys.exit(130)
    except KeyboardInterrupt:
        if not menu:
            raise
        if checking:
            menu.close()
            os._exit(130)
        sys.exit(130)
    finally:
        if menu:
            menu.close()
    if want and not accts:
        sys.exit('%s: no $%d Codex account is set up on this Mac (cx add)' % (called, want))
    if (menu or carry) and not ok:
        if not rows(accts):
            sys.exit('%s: could not check any Codex account (%s). Nothing started.'
                     % (called, '; '.join('%s: %s' % (a['label'], a.get('error')) for a in accts)))
        print('%s: every %sCodex account is at its limit. Nothing started.' % (called, '$%d ' % want if want else ''),
              file=sys.stderr)
        for a in rows(accts):
            back = until(a.get('week_reset') if a['week'] >= a['five'] else a.get('five_reset'))
            print('  %s%s' % (a['label'], ': ' + back if back else ''), file=sys.stderr)
        sys.exit(1)
    if want and not ok:
        sys.exit('cx: no $%d Codex account has room right now (checked: %s)' % (want, ', '.join(a['label'] for a in accts)))
    if ok and pick is None:
        top = max(room(a) for a in ok)
        pick = random.choice([a for a in ok if room(a) >= top - 0.02])
    if pick:
        print('cx: using %s (%s)' % (pick['label'], how_full(pick)), file=sys.stderr)
    elif any('five' in a for a in accts):
        print('cx: every Codex account is at its limit; starting with your usual login', file=sys.stderr)
    home = pick['home'] if pick else CODEX_MAIN
    if carry:
        args = codex_carry_words(chat, home, args)
    words = codex_flags(settings(), args) + args
    if os.environ.get('CCD_DRY_RUN'):
        print('cx: dry run, would start in %s: codex %s' % (home, ' '.join(w for w in words if w != NUDGE)
                                                             + (' + the carry-on note' if NUDGE in words else '')),
              file=sys.stderr)
        return 0
    env = codex_env(home)
    if auto_on() and not own_words:  # stay behind the chat, to carry it on if it stops at a limit
        known = chat['id'] if chat and args[:1] == ['resume'] else None  # a fork is a new chat, found by itself
        sys.exit(codex_supervise(args, env, pick['key'] if pick else 'main', want, known))
    os.execve(CODEX, [CODEX] + words, env)


# ---- cx's automatic move: the same as ccd's, for a Codex chat ----------------------------------------------
def codex_when(stamp):
    try:
        return datetime.datetime.fromisoformat(stamp.replace('Z', '+00:00')).timestamp()
    except (AttributeError, ValueError):
        return 0.0


def codex_state(path):
    """Where a Codex chat is now, from the end of its file: {'id', 'limited', 'when', 'said'} (when = the moment
    it stopped at its limit), or None if it can't be read."""
    try:
        with open(path, 'rb') as f:
            meta = json.loads(f.readline(1 << 20)).get('payload') or {}
            size = os.fstat(f.fileno()).st_size
            f.seek(max(0, size - WATCH_TAIL))
            lines = f.read().split(b'\n')[1 if size > WATCH_TAIL else 0:]
    except (OSError, ValueError, AttributeError):
        return None
    limited, when, said = False, 0.0, None
    for line in lines:
        if b'"UserMessage"' not in line and b'"task_complete"' not in line:
            continue
        try:
            e = json.loads(line)
        except ValueError:
            continue
        got = codex_events([line])
        if not got:
            continue
        kind, what = got[0]
        if kind == 'said':
            limited, said = False, what
        else:
            limited, when = what, codex_when(e.get('timestamp'))
    return {'id': meta.get('id'), 'limited': limited, 'when': when, 'said': said}


def codex_ps_table():
    """Every process: its number, its parent's, its processor use and its program; None if it can't be read."""
    try:
        done = subprocess.run(['/bin/ps', '-axo', 'pid=,ppid=,%cpu=,comm='], capture_output=True, text=True,
                              timeout=5, env={'LC_ALL': 'C'})
        return done.stdout if done.returncode == 0 and done.stdout.strip() else None
    except Exception:
        return None


def codex_shell_load(table, root):
    """Percent of a processor in use by the commands Codex runs (each in a shell), not by the servers and helpers
    it keeps beside the chat (MCP servers, a browser), nor by what those run."""
    kids, load, prog = {}, {}, {}
    for line in table.splitlines():
        f = line.split(None, 3)
        if len(f) != 4 or not (f[0].isdigit() and f[1].isdigit()):
            continue
        try:
            load[int(f[0])] = float(f[2].replace(',', '.'))
        except ValueError:
            continue
        kids.setdefault(int(f[1]), []).append(int(f[0]))
        prog[int(f[0])] = os.path.basename(f[3].strip()).lstrip('-')
    total, todo, seen = 0.0, [(k, False) for k in kids.get(root, [])], set()
    while todo:
        pid, under = todo.pop()
        if pid in seen:
            continue
        seen.add(pid)
        under = under or prog.get(pid) in CODEX_SHELLS
        if not under and not prog.get(pid, '').startswith('codex'):
            continue  # a server or helper, and whatever it runs itself
        if under:
            total += load.get(pid, 0.0)
        todo += [(k, under) for k in kids.get(pid, [])]
    return total


def codex_window_chat(pid, home, opened, known=None):
    """The chat file the Codex window started by ccd is showing: of the chats its processes hold open (not a
    sub-agent's nor a `codex exec`'s), the one it was asked to reopen, else the newest; when nothing is held, the
    one it was asked to reopen, else the newest chat begun in this folder since the window opened that no other
    Codex holds."""
    pids, table = [pid], ps_table() or ''  # the codex command may be a small launcher for the real program
    kids = {}
    for line in table.splitlines():
        f = line.split()
        if len(f) == 3 and f[0].isdigit() and f[1].isdigit():
            kids.setdefault(int(f[1]), []).append(int(f[0]))
    for p in pids:
        pids += [k for k in kids.get(p, []) if k not in pids]
    try:
        out = subprocess.run(['/usr/sbin/lsof', '-w', '-Fn', '-p', ','.join(map(str, pids))], capture_output=True,
                             text=True, timeout=10).stdout
        held = [l[1:] for l in out.splitlines() if l.startswith('n') and l.endswith('.jsonl') and '/rollout-' in l]
        own = [f for f in held if codex_own(codex_meta(f))]
        mine = [f for f in own if known and f.endswith('-%s.jsonl' % known)]
        if mine or own:
            return (mine or sorted(own, key=lambda f: codex_when(codex_meta(f).get('timestamp'))))[-1]
    except Exception:
        pass
    files = codex_files(home)
    if known:
        mine = [f for f in files if f.endswith('-%s.jsonl' % known)]
        if mine:
            return max(mine, key=os.path.getmtime)
    here = os.path.realpath(os.getcwd())
    others = codex_open_files() or {}
    fresh = []
    for f in files:
        try:
            if os.path.getmtime(f) < opened - 5 or os.path.realpath(f) in others:
                continue
        except OSError:
            continue
        meta = codex_meta(f)
        begun = codex_when(meta.get('timestamp'))
        if codex_own(meta) and begun >= opened - 5 and os.path.realpath(meta.get('cwd') or '') == here:
            fresh.append((begun, f))
    return max(fresh)[1] if fresh else None


def codex_room_elsewhere(account, want=None, avoid=()):
    """The Codex account with the most room that is not the one the chat is on, nor one it stopped on a little
    while ago, or None."""
    accts = codex_check(codex_accounts())
    gone = {account} | set(avoid)
    orgs = {a.get('org') for a in accts if a['key'] in gone and a.get('org')}
    ok = [a for a in accts if a['key'] not in gone and not (a.get('org') and a['org'] in orgs) and 'five' in a
          and not a['blocked'] and room(a) >= MIN_ROOM and (not want or a.get('plan') == want)]
    return max(ok, key=room) if ok else None


def codex_watch(pid, account, home, want, move, stop, stopped_on=None, known=None):
    """ccd's watch() for a Codex window: once its chat has stopped at a usage limit, nothing it started is
    working and another account has room, it closes the window and leaves in `move` where to reopen it."""
    path, noted = None, {}
    retry_at, quiet = 0, None
    opened = time.time()
    while not stop.wait(WATCH_EVERY):
        try:
            if not running(pid):
                return
            path = codex_window_chat(pid, home, opened, known) or path
            st = path and codex_state(path)
            if st and st.get('id') and st['id'] != noted.get('id'):
                noted['id'] = codex_ran_on(st['id'], account) and st['id']
            if not st or not st['limited'] or st['when'] < opened:
                quiet, retry_at = None, 0
                continue
            now = time.time()
            table = codex_ps_table()  # a command it left running (a build) is left to finish; a server it uses is not
            if table is None or (codex_shell_load(table, pid) > CPU_BUSY and now - st['when'] < CODEX_BUSY_MAX):
                quiet = None
                continue
            quiet = quiet or now
            if now - quiet < CPU_WINDOW or now < retry_at:
                continue
            avoid = {k for k, at in (stopped_on or {}).items() if time.time() - at < AVOID}
            to = codex_room_elsewhere(account, want, avoid)
            if to is None:
                retry_at = time.time() + RETRY
                continue
            again = codex_state(path)
            if not (again and again['limited'] and again['when'] >= opened):
                continue  # it carried on by itself while the accounts were checked
            move['going'] = True
            codex_moving(again['id'], os.getpid())
            try:
                os.kill(pid, signal.SIGTERM)
            except OSError:
                codex_moving(again['id'], done=True)
                move.clear()
                return
            move.update(id=again['id'], path=path, to=to, old=account)
            return
        except Exception:
            continue  # a fault here must never take the chat down


def codex_supervise(args, env, account, want, known=None):
    """ccd's supervise() for Codex: start codex and stay behind it; when its chat stops at a usage limit and
    another account has room, close it and reopen the same chat there. Returns codex's exit code."""
    saved = terminal_state()
    names = dict({'main': 'your Codex login'}, **{k: l for k, l, _ in codex_added()})
    homes = {a['key']: a['home'] for a in codex_accounts()}
    state = {'pid': None, 'closing': False}
    stopped_on = {}

    def pass_on(signum, _frame):
        state['closing'] = True
        try:
            os.kill(state['pid'], signum)
        except (OSError, TypeError):
            pass
    for sig in (signal.SIGINT, signal.SIGQUIT):
        signal.signal(sig, lambda *_: None)
    for sig in (signal.SIGTERM, signal.SIGHUP):
        signal.signal(sig, pass_on)
    words = codex_flags(settings(), args) + args
    env = dict(env, CCD_BEHIND=str(os.getpid()))  # lets `cxr` see that a chat's window has cx behind it
    moving = None
    while True:
        move, stop = {}, threading.Event()
        child = subprocess.Popen([CODEX] + words, env=env, close_fds=False)
        state['pid'] = child.pid
        if moving:  # the reopened window opens the chat in a moment; until then cxr still waits
            t = threading.Timer(15, codex_moving, (moving,), {'done': True})
            t.daemon = True  # a marker left by a cx that has ended is ignored anyway
            t.start()
            moving = None
        if state['closing']:
            pass_on(signal.SIGTERM, None)
        home = env.get('CODEX_HOME', CODEX_MAIN)
        watcher = threading.Thread(target=codex_watch, args=(child.pid, account, home, want, move, stop, stopped_on,
                                                             known), daemon=True)
        watcher.start()
        code = child.returncode = wait_for(child.pid)
        stop.set()
        if move.get('going'):
            watcher.join(5)
        to = move.get('to')
        if move.get('id') and (not to or state['closing']):
            codex_moving(move['id'], done=True)
        if not to or state['closing']:
            return code
        moving = move['id']
        tidy_terminal(saved)
        print('cx: this chat reached its limit on %s. Carrying on, on %s (%s).'
              % (names.get(account, account), to['label'], how_full(to)), file=sys.stderr)
        try:
            codex_copy(move['path'], home, homes.get(to['key'], to['home']))
        except OSError as e:
            print('cx: could not copy the chat to %s (%s). It stays here.' % (to['label'], e), file=sys.stderr)
            codex_moving(moving, done=True)
            return code
        note_move(move['id'], account, to['key'])
        codex_ran_on(move['id'], to['key'])
        stopped_on[account] = time.time()
        said = '(cx moved this chat from %s to %s at %s, because the first reached its usage limit.) ' % (
            names.get(account, account), to['label'], time.strftime('%H:%M'))
        account, known = to['key'], move['id']
        env = dict(env, **codex_env(homes.get(to['key'], to['home'])))
        # Codex's "update available" question would hold the reopened chat until someone presses a key
        words = codex_flags(settings(), args) + ['-c', 'check_for_update_on_startup=false', 'resume', move['id']]
        if not codex_queue(env['CODEX_HOME'], move['id'], said + NUDGE):
            words.append(said + NUDGE)  # typed in the box instead: it waits for Enter


def codex_keep(name, login=None):
    """Make (or find) the folder for a new Codex account, sign it in with `login(home)` if it isn't yet, check
    it is a new account, then keep it. Returns (account, None) or (None, why not). A folder it made is removed
    again unless the account is kept; a folder that was there already is never removed, and once kept, its chats
    join the others in ~/.codex."""
    mine = codex_added()
    if name.lower() in [l.lower() for _, l, _ in mine] + ['main', 'your codex login']:
        return None, 'there is already an account called %s' % name
    key = slug(name, {k for k, _, _ in mine} | {'main'})
    home = os.path.expanduser('~/.codex-' + key)
    made, kept = not os.path.lexists(home), False
    new = {'key': key, 'label': name, 'home': home}
    try:
        if made:
            os.makedirs(home, mode=0o700)
            for n in CODEX_SHARED:  # every account works the same: one set of settings, instructions and skills
                if os.path.lexists(os.path.join(CODEX_MAIN, n)):
                    os.symlink(os.path.join(CODEX_MAIN, n), os.path.join(home, n))
        got = codex_ping(dict(new))
        if 'five' not in got and login:
            login(home)
            got = codex_ping(dict(new))
        if 'five' not in got:
            return None, got.get('error') if login else 'signing in needs a terminal and a browser'
        twin = next((a for a in codex_check(codex_accounts()) if got.get('org') and a.get('org') == got['org']), None)
        if twin:
            return None, 'that is the same account as %s' % twin['label']
        d = settings()
        d['codex_accounts'] = [a for a in d.get('codex_accounts') or [] if isinstance(a, dict)] + [new]
        save_settings(d)
        kept = True
        got['moved'] = codex_share(home)
        got.update(new)
        return got, None
    finally:
        if made and not kept:
            shutil.rmtree(home, ignore_errors=True)


def codex_login(home):
    """`codex login` for that folder, in this terminal: Codex opens its sign-in page in the browser."""
    subprocess.run([CODEX, 'login'], env=dict(os.environ, CODEX_HOME=home))


def cmd_cx_add(args):
    """`cx add [name]`: add another of your Codex accounts, in a folder of its own (~/.codex-<name>). A folder
    of that name that is already signed in is used as it is."""
    need_settings('cx')
    if not CODEX:
        sys.exit('cx add: Codex is not installed: https://developers.openai.com/codex/cli')
    name = ' '.join(args).strip()
    if not sys.stdin.isatty():  # a script or an agent: only a folder that is already signed in can be added
        if not name:
            sys.exit('cx add: give the account a name, e.g. cx add Work')
        got, why = codex_keep(name)
        if not got:
            sys.exit('cx add: nothing added: %s' % why)
        print('cx: added %s (%s), in %s' % (got['label'], figures(got), got['home'].replace(os.path.expanduser('~'), '~', 1)))
        if got.get('moved'):
            print('cx: its %d chats moved into ~/.codex/sessions, so every account sees them' % got['moved'])
        return 0
    try:
        ask = Ask()
    except (OSError, termios.error):
        sys.exit('cx add: no terminal to ask in.')
    try:
        return cx_add_here(ask, name)
    except KeyboardInterrupt:
        ask.say([[]])
        return 130
    finally:
        ask.close()


def cx_add_here(ask, name=''):
    need_settings('cx')
    teal, dim, warm = colour(STOPS[0]), '2', colour((251, 191, 36))
    ask.say([[], [('  ✦  ', teal), ('Add a Codex account', '1')],
             [('     Codex keeps each login in a folder of its own. cx makes one for this', dim)],
             [('     account, with your usual settings, AGENTS.md and skills. Then Codex opens', dim)],
             [('     a page in your browser: sign in there with the account you want to add.', dim)], []])
    if not name:
        name = ask.text('What should cx call this account?', default='Codex %d' % (len(codex_added()) + 2),
                        hint='Whose it is works best, e.g. "Work" or "Personal"')
        if name is None:
            return 130

    def login(home):
        ask.say([[('  ✦  ', teal), ('Signing in…', dim)]])
        codex_login(home)
        ask.say([[]])
    got, why = codex_keep(name, login)
    if not got:
        ask.say([[('  ✗ ', warm), ('Nothing added: %s.' % why, '')]])
        return 1
    ask.say([[], [('  ✓ ', teal), ('Added ', ''), (got['label'], '1'), ('   ' + figures(got), dim)], []])
    return 0


def cmd_cx_accounts(args):
    """`cx accounts`: every Codex account with its 5-hour and weekly limits."""
    global PLAIN
    codex_share_all()
    if not sys.stdout.isatty():
        PLAIN = True
    accts = codex_check(codex_accounts())
    cols = shutil.get_terminal_size((80, 24)).columns
    print('\n'.join(paint(l, cols) for l in usage_lines(accts, cols, 'cx')))
    return 0


def cmd_cx_remove(args):
    """`cx remove <name>`: forget a Codex account added with `cx add`. Its folder, with its chats, stays."""
    need_settings('cx')
    name = ' '.join(args).strip()
    if name.lower() in ('main', 'your codex login'):
        sys.exit('cx: that is your usual Codex login. To sign out of it, run: codex logout')
    hit = [a for a in codex_added() if name and (a[0] == name or a[1].lower() == name.lower())]
    if not hit:
        sys.exit('cx: no Codex account called "%s". Yours: %s'
                 % (name, ', '.join(l for _, l, _ in codex_added()) or 'none added yet'))
    key, label, home = hit[0]
    d = settings()
    d['codex_accounts'] = [a for a in d.get('codex_accounts') or [] if not (isinstance(a, dict) and a.get('key') == key)]
    save_settings(d)
    print('cx: removed %s. Its folder %s is left as it is, with its chats.'
          % (label, home.replace(os.path.expanduser('~'), '~', 1)))
    return 0


def cmd_cx_help(args):
    print(CX_DOC)
    return 0


COMMANDS = {'add': cmd_add, 'accounts': cmd_accounts, 'usage': cmd_accounts, 'remove': cmd_remove,
            'primary': cmd_primary, 'setup': cmd_setup, 'uninstall': cmd_uninstall, 'help': cmd_help, '--help': cmd_help, '-h': cmd_help,
            'version': cmd_version, '--version': cmd_version, 'update': cmd_update}
CX_COMMANDS = {'add': cmd_cx_add, 'accounts': cmd_cx_accounts, 'usage': cmd_cx_accounts, 'remove': cmd_cx_remove,
               'help': cmd_cx_help, '--help': cmd_cx_help, '-h': cmd_cx_help, 'version': cmd_version,
               '--version': cmd_version, 'update': cmd_update, 'uninstall': cmd_uninstall}


def main():
    args = sys.argv[1:]
    called = os.path.basename(sys.argv[0]) if sys.argv else ''
    cx = called in ('cx', 'cxm', 'cxr')
    if args[:1] not in (['add'], ['remove'], ['primary']) and settings_fault():  # (those stop, and say it themselves)
        say_once('%s: %s. Until you fix it, your added accounts and settings are not used, and %s asks before it acts' % (
            'cx' if cx else 'ccd', settings_fault(), 'Codex' if cx else 'Claude'))
    if cx:  # the same program for Codex
        if args[:1] and args[0] in CX_COMMANDS:
            sys.exit(CX_COMMANDS[args[0]](args[1:]) or 0)
        self_update()  # a Codex chat start checks for a newer ccd too
        sys.exit(cx_main(called, args) or 0)
    if args[:1] and args[0] in COMMANDS:
        sys.exit(COMMANDS[args[0]](args[1:]) or 0)
    prog = addon(args[0]) if args and called not in ('ccdm', 'ccdr') else None
    if prog:  # an add-on (ccd-<word> on the PATH): it takes over, and its exit code is ccd's
        os.execve(prog, [prog] + args[1:], addon_env())
    self_update()  # only chat starts: ccd's own commands (version, update, uninstall…) returned above
    if os.path.realpath(__file__) == os.path.realpath(PROGRAM) and sys.stdin.isatty() and sys.stderr.isatty():
        try:
            if usage_screen():
                print('ccd: /usage in Claude Code now shows all your accounts.', file=sys.stderr)
        except KeyboardInterrupt:
            sys.exit(130)
    if called == 'ccdm':  # the same program under its other names
        args = ['--pick'] + args
    elif called == 'ccdr':
        args = ['--pick', '--carry'] + args
    manual = carry = False
    while args[:1] in (['--pick'], ['--carry']):  # in either order
        if args.pop(0) == '--pick':
            manual = True  # the ccdm alias: he chooses the account himself
        else:
            carry = True  # the ccdr alias: reopen one of his chats on another account
    plan = lambda: int(args.pop(0)) if args and args[0] in ('100', '200') else None  # `ccd 200` = $200 plans only
    want = plan()
    chat = None
    if carry:
        given = args.pop(0) if args and not args[0].startswith('-') else None  # `ccdr <chat id>` skips the list
        want = want or plan()  # `ccdr <id> 200` as well as `ccdr 200 <id>`
    own_words = lost_in_a_move(args)  # his words for claude that a move would lose (a model, a settings file…)
    if carry:
        chat = carry_chat(given)
    # A script that retries a call after it stopped at a limit names the accounts it already tried (CCD_SKIP=key,key):
    # they are never picked for this start, so the retry can't land on the same full account (a limit on one model
    # can hide in the figures). Set at all, even empty, it also says which account was picked: `ccd-account=<key>` on
    # stderr, which the script passes back in CCD_SKIP if this try stops at a limit too.
    script = 'CCD_SKIP' in os.environ
    skip = {k.strip() for k in (os.environ.get('CCD_SKIP') or '').split(',') if k.strip()}
    at_keyboard = not script and interactive() and not by_an_agent()  # (a bot, script or agent never gets a prompt)
    accts = [a for a in accounts(at_keyboard) if a['key'] not in skip]  # passed over before any check: no request is sent on them
    if want:
        accts = [a for a in accts if a.get('plan') == want]
        if not accts:
            sys.exit('ccd: no $%d account is set up on this Mac (ccd add, then choose that plan)' % want)
    menu = pick = None
    if manual:
        try:
            menu = Menu()
        except (OSError, termios.error):
            print('ccdm: no terminal to ask in; picking the account ccd would pick', file=sys.stderr)
    checking = True
    try:
        pool = ThreadPoolExecutor(len(accts) or 1)
        try:
            # The cache only where a stale pick costs nothing: a plain start of a chat ccd stays behind (it moves the
            # chat if the pick was full), with logins from a helper (Nitro: the ones with a slow start to hide).
            # ccdm, ccdr, scripts, CCD_SKIP retries and chats started with words of their own always check.
            use_cache = not (manual or carry or script or own_words) and helper() is not None and auto_on()
            todo = cached(accts) if use_cache else accts
            checked = dict(zip(map(id, todo), pool.map(ping, todo)))
            accts = [checked.get(id(a), a) for a in accts]
            if use_cache and any(a.get('cached') for a in accts) and not [
                    a for a in accts if 'five' in a and not a['blocked'] and tokens_left(a) >= START_FLOOR]:
                again = [bare(a) for a in accts if a.get('cached')]  # the cache says nobody has room: ask, before
                fresh = dict(zip([a['key'] for a in again], pool.map(ping, again)))  # believing it
                accts = [fresh.get(a['key'], a) if a.get('cached') else a for a in accts]
            accts = with_memory(accts)
        finally:
            pool.shutdown(wait=not menu, cancel_futures=True)  # with the list up, Ctrl-C must not wait for slow checks
        checking = False
        ok = [a for a in accts if 'five' in a and not a['blocked']]
        if carry:
            ok = elsewhere(ok, accts, chat)
        if menu and ok:
            menu.only = {a['key'] for a in ok}
            pick = menu.choose(rows(accts))
            if pick is None:
                sys.exit(130)  # he backed out: start nothing
    except KeyboardInterrupt:
        if not menu:
            raise
        if checking:  # checks still on the network would hold a normal exit until they time out
            menu.close()
            os._exit(130)
        sys.exit(130)
    finally:
        if menu:
            menu.close()
    if (menu or carry) and not ok:  # nothing to choose, or no account to carry the chat to: say why, start nothing
        who = 'ccdr' if carry else 'ccdm'
        full = rows(accts)
        if not accts:
            sys.exit('%s: no account yet. Run claude once and sign in (ccd add for your other accounts). '
                     'Nothing started.' % who)
        if not full:
            sys.exit('%s: could not reach any account (is the internet on?). Nothing started.' % who)
        print('%s: every %saccount is at its limit. Nothing started.' % (who, '$%d ' % want if want else ''), file=sys.stderr)
        for a in full:
            back = until(a.get('week_reset') if a['week'] >= a['five'] else a.get('five_reset'))
            print('  %s%s' % (a['label'], ': ' + back if back else ''), file=sys.stderr)
        if len(accts) == 1:
            print('Add another account with: ccd add', file=sys.stderr)
        sys.exit(1)
    if carry:  # only now, with an account that has room: he is never asked to close a window for nothing
        args = carry_words(chat, args)
    env = dict(os.environ)
    if env.get('CCD_PLAIN') == '1':  # what the program told ccd is for this start only: a ccd that chat starts later
        env = {k: v for k, v in env.items() if not k.startswith('CCD_')}  # is his usual one
    if not ok and script:  # a script: never fall back to the usual login, which may be the account that just stopped
        if any('five' in a for a in accts):
            print('ccd: no %saccount has room%s. Nothing started.' % (
                '$%d ' % want if want else '', ' (passed over: %s)' % ', '.join(sorted(skip)) if skip else ''),
                file=sys.stderr)
            sys.exit(75)
        print('ccd: could not check any account (%s). Nothing started.' % (
            '; '.join('%s: %s' % (a['label'], a.get('error', 'no answer')) for a in accts) or 'none to use'),
            file=sys.stderr)
        sys.exit(1)
    if not ok and want:
        sys.exit('ccd: no $%d account has room right now (checked: %s)' % (want, ', '.join(a['label'] for a in accts)))
    if not ok:
        if 'CLAUDE_CODE_OAUTH_TOKEN' not in env:  # an inherited token keeps the name that came with it
            name_account(env, None)
        if any('five' in a for a in accts):
            print('ccd: every account is at its limit; starting with your usual login', file=sys.stderr)
        elif accts:  # (with no account at all there is nothing to say: claude asks them to sign in)
            print('ccd: could not check any account; starting with your usual login', file=sys.stderr)
    else:
        if pick is None:
            pick = best(ok)
            note_pick('start', pick, accts)
        env['CCD_ACCOUNT'] = pick['key']  # lets /usage mark the right account as in use
        if pick['key'] == 'main':
            env.pop('CLAUDE_CODE_OAUTH_TOKEN', None)  # fall back to the keychain login
        else:
            env['CLAUDE_CODE_OAUTH_TOKEN'] = pick['token']
        name_account(env, pick)
        print('ccd: using %s (%s)' % (pick['label'], how_full(pick)), file=sys.stderr)
    if script:
        print('ccd-account=%s' % env['CCD_ACCOUNT'], file=sys.stderr)  # a script always starts on a picked account
    if os.environ.get('CCD_DRY_RUN'):
        print('ccd: dry run, token source = %s' % ('your Claude Code login' if 'CLAUDE_CODE_OAUTH_TOKEN' not in env else 'an added account'),
              file=sys.stderr)
        if carry:
            print('ccd: dry run, would start: claude %s%s' % (' '.join(flags_for(args) + [a for a in args if a != NUDGE]),
                                                                ' + the carry-on note' if NUDGE in args else ''),
                  file=sys.stderr)
        return
    # Stay behind the chat, to carry it over if it stops at a limit. Not for a chat started with words a move would
    # lose (a bot or script that starts claude with its own tools and safety settings): reopening only knows the
    # chat, not those words, so such a chat is started the plain way and left alone.
    if auto_on() and not own_words:
        refresh_later(accts)
        sys.exit(supervise(args, env, env.get('CCD_ACCOUNT', 'main'), want))
    env, _ = by_pipe(env)
    os.execve(CLAUDE, [CLAUDE] + flags_for(args) + args, env)


if __name__ == '__main__':
    main()
CCD_PROGRAM_END
} > "${SHARE}/ccd.new"
"$PY" -I -c 'import ast, sys; ast.parse(open(sys.argv[1]).read())' "${SHARE}/ccd.new" 2>/dev/null \
  || { rm -f "${SHARE}/ccd.new"; fail "this file is damaged (cut short?); get a fresh copy of ccd.sh"; }
chmod 755 "${SHARE}/ccd.new"
"${SHARE}/ccd.new" --version >/dev/null 2>&1 </dev/null \
  || { rm -f "${SHARE}/ccd.new"; fail "ccd didn't start with ${PY}; nothing was changed"; }
# The /usage screen for Claude Code: a plugin (marketplace "ccd", plugin "usage") that ccd switches on at the next
# chat start typed in a terminal. Written whole into a new folder, swapped in next to the program.
# One { } group, so a file cut short anywhere in here fails as a whole before anything is replaced.
PLUGIN="${SHARE}/claude"
{
rm -rf "${PLUGIN}.new" "${PLUGIN}.old"
mkdir -p "${PLUGIN}.new/.claude-plugin" "${PLUGIN}.new/usage/.claude-plugin" "${PLUGIN}.new/usage/hooks" "${PLUGIN}.new/usage/types"
printf '%s\n' '{ "name": "ccd", "owner": { "name": "ccd" }, "plugins": [ { "name": "usage", "source": "./usage", "description": "/usage: every account ccd knows, with its 5-hour and weekly limits" } ] }' \
  > "${PLUGIN}.new/.claude-plugin/marketplace.json"
cat > "${PLUGIN}.new/usage/.claude-plugin/plugin.json" <<'CCD_FILE_END'
{"name": "usage", "version": "1.4.1", "description": "/usage: the 5-hour and weekly limits of every account ccd knows, as bars", "network": {"hosts": ["api.anthropic.com"]}, "types": "./types/index.d.ts"}
CCD_FILE_END
cat > "${PLUGIN}.new/usage/hooks/hooks.json" <<'CCD_FILE_END'
{ "modules": ["./register.tsx"] }
CCD_FILE_END
cat > "${PLUGIN}.new/usage/hooks/register.tsx" <<'CCD_FILE_END'
import type { Register, EngineInterface } from 'claude-code'

type Row = { label: string; detail?: string; inUse: boolean; five?: number | null; week?: number | null; fiveReset?: number | null; weekReset?: number | null; error?: string }

const BAR = 32
const API = 'https://api.anthropic.com/v1/messages'
// One 1-token Haiku call per account; the limits come back in its response headers.
const PING = JSON.stringify({
  model: 'claude-haiku-5-5',
  max_tokens: 1,
  system: "You are Claude Code, Anthropic's official CLI for Claude.",
  messages: [{ role: 'user', content: 'hi' }],
})

// Reads every account's token, checks them all at once, then prints JSON (never the tokens). The accounts are
// ccd's: Claude Code's own login (its Keychain item, read via /usr/bin/security, which that item already trusts, so
// no prompt) and the ones added with `ccd add` (ccd's config.json, tokens from its login helper if the settings name
// one, else ccd's own Keychain items).
const ACCOUNTS = String.raw`
import json, os, pwd, re, shutil, subprocess, time, urllib.request, urllib.error
from concurrent.futures import ThreadPoolExecutor
TIERS = {'max_20x': 200, 'max_5x': 100}  # the login's rateLimitTier -> plan, as ccd reads it
out = {'active': None, 'main': None, 'rows': [], 'checked': time.strftime('%I:%M %p').lstrip('0').lower()}
body = os.environ['PING'].encode()
def hdrs(t): return {'Authorization': 'Bearer ' + t, 'anthropic-beta': 'oauth-2025-04-20',
                     'anthropic-version': '2023-06-01', 'content-type': 'application/json'}
def ping(t, row):
    try:
        h = urllib.request.urlopen(urllib.request.Request('${API}', data=body, headers=hdrs(t)), timeout=8).headers
    except urllib.error.HTTPError as e:
        h = e.headers
        if not h.get('anthropic-ratelimit-unified-status'):
            try: why = json.loads(e.read().decode()).get('error', {}).get('details', {}).get('error_code', '')
            except Exception: why = ''
            if why == 'oauth_not_allowed_for_organization': row['error'] = 'its organisation switched off Claude Code'
            else: row['error'] = 'token revoked' if e.code in (401, 403) else 'HTTP %d' % e.code
    except Exception as e:
        row['error'] = 'no answer (%s)' % type(e).__name__
    if 'error' not in row:
        g = lambda k, f: f(h[k]) if h.get(k) else None
        row.update(five=g('anthropic-ratelimit-unified-5h-utilization', float),
                   week=g('anthropic-ratelimit-unified-7d-utilization', float),
                   fiveReset=g('anthropic-ratelimit-unified-5h-reset', int),
                   weekReset=g('anthropic-ratelimit-unified-7d-reset', int))
        org = h.get('anthropic-organization-id')
        if org: row['detail'] = 'ID ' + org[:8]; row['org'] = org
def profile(t, row):  # the login's email, and a team plan's name
    try:
        p = json.load(urllib.request.urlopen(urllib.request.Request('https://api.anthropic.com/api/oauth/profile',
                                                                    headers=hdrs(t)), timeout=8))
        row['email'] = p['account']['email']
        o = p.get('organization') or {}
        if o.get('organization_type') == 'claude_team': row['team'] = (o.get('name') or 'Team') + ' team account'
    except Exception: pass
def security(*words):
    try:
        r = subprocess.run(['/usr/bin/security', 'find-generic-password'] + list(words) + ['-w'],
                           capture_output=True, text=True, timeout=5)
        return r.stdout.strip() if r.returncode == 0 else ''
    except Exception: return ''

jobs = []
# Claude Code's own login. Never refreshed here (that would rotate the login Claude Code itself uses).
main = None
try:
    c = json.loads(security('-s', 'Claude Code-credentials', '-a', pwd.getpwuid(os.getuid()).pw_name))['claudeAiOauth']
    plan = next((v for k, v in TIERS.items() if k in (c.get('rateLimitTier') or '')), None)
    main = {'key': 'main', 'label': 'Your Claude Code login' + (' ($%d)' % plan if plan else '')}
    if c.get('expiresAt', 0) / 1000 < time.time():
        main['error'] = 'login expired; it renews next time you use this account'
    else:
        jobs += [lambda: ping(c['accessToken'], main), lambda: profile(c['accessToken'], main)]
except Exception:
    pass  # no readable Keychain login; the session's own login is used instead

# ccd's list (ccd add / ccd remove): its names, its tokens: from the login helper the settings name ("token_helper",
# run as ccd runs it: helper get KEY, the token on stdout), else ccd's Keychain items (service "ccd", made by
# /usr/bin/security, so reading them back through it never prompts). (No backquote anywhere in this script: one
# would end the String.raw around it.)
home = os.environ.get('CCD_HOME') or os.path.join(os.environ.get('XDG_CONFIG_HOME') or os.path.expanduser('~/.config'), 'ccd')
try: conf = json.load(open(os.path.join(home, 'config.json')))
except Exception: conf = {}
if not isinstance(conf, dict): conf = {}
ccd = conf.get('accounts') or []
helper = conf.get('token_helper').strip() if isinstance(conf.get('token_helper'), str) else ''
if helper and not os.path.isabs(helper):  # by name: only from a full folder on the PATH, as ccd finds it
    helper = shutil.which('ccd-token-' + helper) if re.fullmatch(r'[A-Za-z0-9][A-Za-z0-9._-]*', helper) else ''
    helper = helper if helper and os.path.isabs(helper) else ''
refused = []  # the helper's store refuses this Mac (exit 77, ccd 1.13.0): no Keychain copy is used either
def from_helper(key):
    if not helper: return ''
    env = {k: v for k, v in os.environ.items() if k != 'CLAUDE_CODE_OAUTH_TOKEN'}
    env['CCD_HOME'] = home
    try: r = subprocess.run([helper, 'get', key], capture_output=True, text=True, timeout=12, env=env)
    except Exception: return ''
    if r.returncode == 77: refused.append(key)
    t = r.stdout.strip()
    return t if r.returncode == 0 and re.fullmatch(r'sk-ant-oat01-[A-Za-z0-9_-]{20,}', t) else ''
def many_from_helper(keys):  # every account in one ask (ccd 1.9.0): {key: token}, or None = ask one at a time
    if not helper or not keys: return None
    env = {k: v for k, v in os.environ.items() if k != 'CLAUDE_CODE_OAUTH_TOKEN'}
    env['CCD_HOME'] = home
    try: r = subprocess.run([helper, 'get-many'] + list(keys), capture_output=True, text=True, timeout=12, env=env)
    except Exception: return None
    if r.returncode == 77:
        refused.append('*')
        return {}
    if r.returncode != 0: return None
    got = {}
    for line in r.stdout.splitlines():
        if not line.strip(): continue
        w = line.split()
        if len(w) != 2 or w[0] not in keys or not re.fullmatch(r'sk-ant-oat01-[A-Za-z0-9_-]{20,}', w[1]): return None
        got[w[0]] = w[1]
    return got or None
many = None
def token_of(key):
    t = many.get(key) if many is not None else from_helper(key)
    return t or ('' if refused else security('-s', 'ccd', '-a', key))
token, pick = os.environ.get('CLAUDE_CODE_OAUTH_TOKEN'), os.environ.get('CCD_ACCOUNT')
rows, seen, listed = [], set(), []
for a in ccd:
    key = a.get('key') if isinstance(a, dict) else None
    if not isinstance(key, str) or not key or key in seen: continue
    seen.add(key)
    label = str(a.get('label') or key)
    if 'sk-ant-' in label.lower(): label = 'name hidden (it looked like a login)'  # never a login on screen
    if a.get('plan') and not re.search(r'\$\d', label): label += ' ($%s)' % a['plan']
    listed.append((key, label))
if helper and listed:  # a helper may ask a server: every account in one ask, else every account at once
    many = many_from_helper([key for key, _ in listed])
    with ThreadPoolExecutor(len(listed)) as pool: tokens = list(pool.map(lambda kl: token_of(kl[0]), listed))
else:
    tokens = [token_of(key) for key, _ in listed]
for (key, label), t in zip(listed, tokens):
    if not t: continue
    if pick:  # started by ccd, which says which account it picked
        if pick == key: out['active'] = key
    elif token == t: out['active'] = key
    rows.append({'key': key, 'label': label})
    jobs.append(lambda t=t, row=rows[-1]: ping(t, row))
if jobs:
    with ThreadPoolExecutor(len(jobs)) as pool: list(pool.map(lambda job: job(), jobs))
if main:
    if main.get('team'): main['label'] = main.pop('team')
    if main.get('email'): main['detail'] = main.pop('email')

# The login is often one of the added accounts: the same organisation AND the same figures = the same account
# (a team shares an organisation, but each person in it has their own limits), shown once, under its added name.
fig = lambda r: (r.get('five') or 0, r.get('week') or 0)
def same(a, b):
    return ('error' not in a and 'error' not in b and bool(a.get('org')) and a.get('org') == b.get('org')
            and all(abs(x - y) < 0.02 for x, y in zip(fig(a), fig(b))))
for row in rows:
    if main and same(main, row):
        main['label'] = row['label']
        if out['active'] == row['key']: out['active'] = None
        continue
    out['rows'].append(row)
# An expired login can't be checked, but Claude Code's settings (~/.claude.json, the file that goes with the Keychain
# item read above) still name its organisation: when an added account that answered is that organisation, the login
# is taken to be that account under its other name, as ccd does.
if main and main.get('error', '').startswith('login expired'):
    try: org = (json.load(open(os.path.expanduser('~/.claude.json'))).get('oauthAccount') or {}).get('organizationUuid')
    except Exception: org = None
    twin = next((r for r in out['rows'] if org and r.get('org') == org and 'error' not in r), None)
    if twin:
        main, out['same'] = None, True
        if not out['active'] and not pick: out['active'] = twin['key']
for row in out['rows'] + ([main] if main else []): row.pop('org', None)
out['main'] = main
print(json.dumps(out))
`

// The Python ccd runs on (the first line of its program), so no other python3 is asked for.
const PYTHON = 'p=$(sed -n "1s/^#!\\([^ ]*\\).*/\\1/p" "$HOME/.local/share/ccd/ccd" 2>/dev/null); [ -x "$p" ] || p=python3; exec "$p" -I -c "$1"'

function fromHeaders(h: Record<string, string>) {
  const n = (k: string) => { const v = h[`anthropic-ratelimit-unified-${k}`]; return v === undefined ? null : Number(v) }
  return { five: n('5h-utilization'), week: n('7d-utilization'), fiveReset: n('5h-reset'), weekReset: n('7d-reset') }
}

const LOGIN = 'Your Claude Code login'

async function collect($: EngineInterface): Promise<{ rows: Row[]; checked: string }> {
  const ran = await $.process.run(['/bin/sh', '-c', PYTHON, 'sh', ACCOUNTS], { env: { PING }, timeoutMs: 30_000 })
  const backups: { active: string | null; main: Row | null; same?: boolean; rows: (Row & { key: string })[]; checked: string } =
    ran.exitCode === 0 ? JSON.parse(ran.stdout) : { active: null, main: null, rows: [], checked: 'just now' }
  const rows: Row[] = []

  // Claude Code's login: read from its Keychain item (works even while a chat runs on an added account),
  // else this session's own login.
  if (backups.main) {
    rows.push({ ...backups.main, inUse: !backups.active })
  } else if (backups.same) {
    // the login is one of the added accounts, shown under that name
  } else if (backups.active) {
    rows.push({ label: LOGIN, inUse: false, error: "its login isn't readable from the keychain" })
  } else {
    const auth = await $.session.authorize().catch(() => undefined)
    const res = auth
      ? await $.http.fetch(API, {
          method: 'POST',
          auth: auth.handle,
          headers: { 'anthropic-beta': 'oauth-2025-04-20', 'anthropic-version': '2023-06-01', 'content-type': 'application/json' },
          body: PING,
        }).catch(() => undefined)
      : undefined
    rows.push(
      res && res.headers['anthropic-ratelimit-unified-status'] !== undefined
        ? { label: LOGIN, inUse: true, ...fromHeaders(res.headers) }
        : { label: LOGIN, inUse: true, error: res ? `HTTP ${res.status}` : auth ? 'no answer' : 'not signed in' },
    )
  }
  for (const r of backups.rows) rows.push({ ...r, inUse: backups.active === r.key })
  if (ran.exitCode !== 0) rows.push({ label: 'Your ccd accounts', inUse: false, error: ran.stderr.trim().split('\n').pop() || 'script failed' })
  return { rows, checked: backups.checked }
}

const pct = (x?: number | null) => Math.round((x ?? 0) * 100)

function until(epoch?: number | null) {
  if (!epoch) return ''
  let m = Math.max(0, Math.round((epoch * 1000 - Date.now()) / 60_000))
  const d = Math.floor(m / 1440); m -= d * 1440
  const h = Math.floor(m / 60); m -= h * 60
  return 'resets in ' + (d ? `${d}d ${h}h` : h ? `${h}h ${m}m` : `${m}m`)
}

// The transcript row (also what the model reads). The drawing below parses it back.
// A name is free text: its ': ' and ' · ' get a no-break space, so they can't split the line the drawing reads back.
const tidy = (x: string) => x.replace(/: /g, ':\u00a0').replace(/ · /g, ' ·\u00a0').replace(/ \[in use\]/g, '\u00a0[in use]')
function asText({ rows, checked }: { rows: Row[]; checked: string }) {
  return [`Claude usage · checked ${checked}`, ...rows.map(r =>
    `- ${tidy(r.label)}${r.detail ? ' · ' + tidy(r.detail) : ''}${r.inUse ? ' [in use]' : ''}: ` +
    (r.error ? `couldn't check (${r.error})`
      : [r.five != null ? `5-hour ${pct(r.five)}% (${until(r.fiveReset)})` : '',
         r.week != null ? `weekly ${pct(r.week)}% (${until(r.weekReset)})` : '']
          .filter(Boolean).join(' · ') || 'no limits reported'))].join('\n')
}

const HEAD = /Claude usage · checked (.*)$/
const LINE = /^- (.+?)( \[in use\])?: (.*)$/
const LIMIT = /^(5-hour|weekly) (\d+)% \((.*)\)$/
const ERROR = /^couldn't check \((.*)\)$/

// Cool to hot along the bar: teal, sky, violet, pink, rose.
const STOPS = [[45, 212, 191], [56, 189, 248], [167, 139, 250], [244, 114, 182], [251, 113, 133]] as const
const TRACK = '#2b2d3a'
const SHADES = 24 // a bar is drawn in this many colour steps, one Text per run
const hex = (c: readonly number[]) => '#' + c.map(v => Math.round(v).toString(16).padStart(2, '0')).join('')
function at(t: number) {
  const x = Math.min(Math.max(t, 0), 1) * (STOPS.length - 1)
  const i = Math.min(Math.floor(x), STOPS.length - 2)
  const a = STOPS[i]!, b = STOPS[i + 1]!, f = x - i
  return hex(a.map((v, k) => v + (b[k]! - v) * f))
}
const EIGHTHS = ['', '▏', '▎', '▍', '▌', '▋', '▊', '▉']

type Limit = { name: string; p: number; reset: string }
type Account = { label: string; detail?: string; inUse: boolean; error?: string; limits: Limit[] }

function parse(text: string): { checked: string; accounts: Account[] } | null {
  const [first = '', ...lines] = text.split('\n')
  const head = first.match(HEAD)
  if (!head || !lines.length) return null
  const accounts: Account[] = []
  for (const l of lines) {
    const m = l.match(LINE)
    if (!m) return null
    const [, full = '', inUse, rest = ''] = m
    const [label = '', ...more] = full.split(' · ')
    const error = rest.match(ERROR)?.[1] ?? (rest === 'no limits reported' ? rest : undefined)
    const limits = error ? [] : rest.split(' · ').flatMap(x => {
      const lm = x.match(LIMIT)
      return lm ? [{ name: lm[1] === 'weekly' ? 'Weekly limit' : '5-hour limit', p: Number(lm[2]), reset: lm[3] ?? '' }] : []
    })
    accounts.push({ label, detail: more.join(' · ') || undefined, inUse: !!inUse, error, limits })
  }
  return { checked: head[1] ?? '', accounts }
}

const worst = (a: Account) => Math.max(...a.limits.map(l => l.p))

function advice(accounts: Account[]) {
  const ok = accounts.filter(a => !a.error && a.limits.length)
  const now = accounts.find(a => a.inUse)
  if (now && !now.error && worst(now) < 80) return { text: "Plenty of room on the account you're on.", hot: false }
  const best = ok.filter(a => !a.inUse).sort((a, b) => worst(a) - worst(b))[0]
  if (!best) return { text: 'Every account is running low.', hot: true }
  return { text: `Switch soon: ${best.label} has the most room left (${worst(best)}% used).`, hot: true }
}

type Els = ReturnType<EngineInterface['ui']['resolve']>

// The whole screen: the advice line, then a box per account with its bars. `compact` (the panel) draws each bar one
// row tall and leaves out the blank rows, so it fits above the prompt.
function card(els: Els, data: { checked: string; accounts: Account[] }, cols: number, compact: boolean) {
  const { Box, Text } = els
  // Bar width in cells. The panel can sit docked beside the transcript, 30-odd columns wide: its box then fills it.
  const W = compact ? Math.max(16, Math.min(76, cols - 8)) : Math.max(24, Math.min(76, cols - 12))
  const narrow = compact && W < 60 // too narrow for the account ID and the long words
  const tip = (p: number) => at(Math.max(p, 1) / 100)
  const gap = compact ? 0 : 1

  // One row of a bar: gradient runs, a fractional tip, then the track.
  const row = (p: number, k: string) => {
    const cells = (Math.min(p, 100) / 100) * W
    const full = Math.floor(cells)
    const part = EIGHTHS[Math.floor((cells - full) * 8)] ?? ''
    const runs: { color: string; n: number }[] = []
    for (let i = 0; i < full; i++) {
      const color = at(Math.floor((i / W) * SHADES) / (SHADES - 1))
      const last = runs[runs.length - 1]
      if (last && last.color === color) last.n++
      else runs.push({ color, n: 1 })
    }
    return (
      <Box key={k} flexDirection="row">
        {runs.map(r => <Text color={r.color}>{'█'.repeat(r.n)}</Text>)}
        {part ? <Text color={tip(p)} backgroundColor={TRACK}>{part}</Text> : null}
        <Text color={TRACK}>{'█'.repeat(Math.max(0, W - full - (part ? 1 : 0)))}</Text>
      </Box>
    )
  }

  const gauge = (l: Limit, k: string) => (
    <Box key={k} flexDirection="column" marginTop={gap}>
      {narrow
        ? <Box flexDirection="row" width={W} justifyContent="space-between">
            <Box flexDirection="row">
              <Text>{l.name.replace(/ limit$/, '') + '  '}</Text>
              <Text bold color={tip(l.p)}>{`${l.p}%`}</Text>
            </Box>
            <Text dimColor wrap="truncate-end">{l.reset.replace(/^resets in /, '')}</Text>
          </Box>
        : <Box flexDirection="row" width={W} justifyContent="space-between">
            <Text>{l.name}</Text>
            <Box flexDirection="row">
              <Text bold color={tip(l.p)}>{`${l.p}%`}</Text>
              <Text dimColor>{`  ·  ${l.reset}`}</Text>
            </Box>
          </Box>}
      {row(l.p, k + 'a')}
      {compact ? null : row(l.p, k + 'b')}
    </Box>
  )

  const tip0 = advice(data.accounts)
  return (
    <Box flexDirection="column" paddingY={gap} paddingX={1}>
      <Box flexDirection={narrow ? 'column' : 'row'} width={W + 6} justifyContent="space-between">
        <Text bold color="claude">{'✦  Claude usage'}</Text>
        <Text dimColor>{(narrow ? '   ' : '') + `checked ${data.checked}`}</Text>
      </Box>
      <Box marginTop={gap}>
        <Text color={tip0.hot ? STOPS_HOT : STOPS_COOL}>{tip0.text}</Text>
      </Box>
      {data.accounts.map((a, i) => (
        <Box key={'acct' + i} flexDirection="column" marginTop={gap} paddingX={2} paddingBottom={gap}
             borderStyle="round" borderColor={a.inUse ? STOPS_COOL : TRACK} width={W + 6}>
          <Box flexDirection="row" marginTop={gap} height={compact ? 1 : undefined}>
            <Text bold wrap="truncate-end">{a.label}</Text>
            {a.detail && !narrow ? <Text dimColor wrap="truncate-end">{'   ' + a.detail}</Text> : null}
            {a.inUse ? <Text>{'   '}</Text> : null}
            {a.inUse ? <Text color="#0b1220" backgroundColor={STOPS_COOL} bold>{' in use '}</Text> : null}
          </Box>
          {a.error
            ? <Box marginTop={gap}><Text dimColor>{"Couldn't check: " + a.error}</Text></Box>
            : a.limits.map((l, j) => gauge(l, `g${i}-${j}`))}
        </Box>
      ))}
    </Box>
  )
}

const PANE = 'usage'
const SHOWN = { plugin: 'usage', key: 'shown' } as const // what the panel draws: asText's text, '' while checking

export const register: Register = on => {
  // Whether the main conversation's turn is running now. (The session's own state reads busy while any command
  // runs, so it can't tell.) A subagent's turns don't count.
  const turning = new Set<string>()
  on('turn.start', ($, e, next) => {
    if (e.agentId === undefined) turning.add(e.turnId)
    return next(e)
  })
  on('turn.complete', ($, e, next) => {
    if (e.agentId === undefined) turning.delete(e.turnId)
    return next(e)
  })

  // Answering without next() replaces the built-in /usage; on failure the built-in runs.
  on('command.run', { command: 'usage' }, async ($, e, next) => {
    let opened = false
    try {
      await $.state.set(SHOWN, '')
      opened = true // from here on a failure closes it: an open that isn't placed still waits, undrawn
      if (!(await $.ui.open({ id: PANE, title: 'Claude usage', focus: true, closeOnEscape: true })).isPlaced) {
        await $.ui.close({ id: PANE }).catch(() => undefined)
        opened = false
        // Mid-turn a command's text goes only to the model, so nothing would show.
        return turning.size ? next(e) : { text: asText(await collect($)) }
      }
      await $.state.set(SHOWN, asText(await collect($)))
      return {}
    } catch {
      if (opened) await $.ui.close({ id: PANE }).catch(() => undefined)
      return next(e)
    }
  })

  on('ui.render', { component: 'CommandOutput', props: { command: 'usage' } }, async ($, e, next) => {
    const data = parse(e.props.text)
    if (!data) return next(e)
    return card($.ui.resolve(e), data, e.viewport?.columns ?? 100, false)
  })

  on('ui.render', { component: 'Pane', requestId: PANE }, async ($, e) => {
    const els = $.ui.resolve(e)
    const { Box, Text } = els
    const { value = '' } = await $.state.get(SHOWN)
    const data = value ? parse(value) : null
    if (!value) return <Box paddingX={1}><Text dimColor>Checking your accounts…</Text></Box>
    if (!data) return <Box paddingX={1}><Text>{value}</Text></Box>
    return card(els, data, e.props.bodyColumns, true)
  })
}

const STOPS_COOL = hex(STOPS[0])
const STOPS_HOT = hex(STOPS[4])
CCD_FILE_END
cat > "${PLUGIN}.new/usage/types/index.d.ts" <<'CCD_FILE_END'
// What the /usage panel keeps for the session: the text it draws ('' while the accounts are being checked).
export type Shown = string

declare module 'claude-code' {
  interface PluginState {
    usage: { shown: Shown }
  }
}
CCD_FILE_END
mv -f "${SHARE}/ccd.new" "${SHARE}/ccd"
if [ -d "$PLUGIN" ]; then mv "$PLUGIN" "${PLUGIN}.old"; fi
mv "${PLUGIN}.new" "$PLUGIN"
rm -rf "${PLUGIN}.old"
}
# ccd updating itself in the background: the program only. It runs with whatever PATH started the chat (a bot,
# a launchd job), so the links and the shell's settings, set up by the person, are never touched from here.
if [ -n "${CCD_PROGRAM_ONLY:-}" ]; then
  exit 0
fi

# A folder already on PATH, so ccd works in this terminal straight away.
BIN=""
for d in "${HOME}/.local/bin" /opt/homebrew/bin /usr/local/bin "${HOME}/bin"; do
  case ":${PATH}:" in
    *":${d}:"*) if [ -d "$d" ] && [ -w "$d" ]; then BIN="$d"; break; fi ;;
  esac
done
NEW_TAB=""
if [ -z "$BIN" ]; then  # none: ~/.local/bin, and a PATH line for it unless their settings have one
  BIN="${HOME}/.local/bin"
  mkdir -p "$BIN"
  RC="${HOME}/.zshrc"
  case "${SHELL:-}" in */bash) RC="${HOME}/.bash_profile" ;; esac
  if ! grep -Eqs '^[^#]*PATH=.*\.local/bin' "$RC"; then
    printf '\n# ccd\nexport PATH="$HOME/.local/bin:$PATH"\n' >> "$RC"
  fi
  NEW_TAB=1
fi

BLOCKED=""
for n in ccd ccdm ccdr cx cxm cxr; do
  t="${BIN}/${n}"
  if [ -e "$t" ] || [ -L "$t" ]; then
    if [ ! -L "$t" ] || [ "$(readlink "$t")" != "${SHARE}/ccd" ]; then
      note "ccd install: ${t} is another program, so it was left alone: typing ${n} won't reach ccd."
      BLOCKED="${BLOCKED} ${n}"
      continue
    fi
  fi
  ln -sfn "${SHARE}/ccd" "$t"
done

# Their own alias or function called ccd would win over the program.
for rc in "${HOME}/.zshrc" "${HOME}/.bashrc" "${HOME}/.bash_profile" "${HOME}/.zprofile"; do
  if grep -Eqs '^[[:space:]]*(alias[[:space:]]+(ccd|ccdm|ccdr|cx|cxm|cxr)=|(function[[:space:]]+)?(ccd|ccdm|ccdr|cx|cxm|cxr)[[:space:]]*\(\))' "$rc"; then
    note "ccd install: ${rc/#$HOME/~} has its own ccd, ccdm, ccdr, cx, cxm or cxr alias, which wins over this one. Remove it to use ccd."
  fi
done

# The welcome and the offer to add accounts (not on an update). Keys come from the terminal, never from this
# script's input. Always our own copy: a ccd of someone else's may sit in that folder.
if [ -z "${CCD_NO_SETUP:-}" ]; then
  if { : </dev/tty; } 2>/dev/null; then
    "${SHARE}/ccd" setup </dev/tty || stty sane </dev/tty 2>/dev/null || true
  else
    "${SHARE}/ccd" setup </dev/null || true
  fi
fi
if [ -n "$BLOCKED" ]; then
  note "To use ccd anyway, run it by its full path: ${SHARE}/ccd"
fi
if [ -n "$NEW_TAB" ]; then
  note "Open a new terminal tab for ccd to be found."
fi
