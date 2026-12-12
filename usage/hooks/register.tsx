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
