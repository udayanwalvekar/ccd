import { expect, test } from 'claude-code/testing'

const now = Math.floor(Date.now() / 1000)
const USAGE = { command: 'usage', args: '', origin: { kind: 'composer' }, presentation: { isFullscreen: false, columns: 100 } } as const
const ran = (stdout: string) => ({ value: { exitCode: 0, stdout, stderr: '', isStdoutTruncated: false, isStderrTruncated: false } })
const ACCOUNTS = {
  active: null,
  main: null,
  rows: [
    { key: 'work', label: 'Work ($100)', detail: 'ID 0a1b2c3d', five: 0.62, week: 0.3, fiveReset: now + 7200, weekReset: now + 3 * 86400 },
    { key: 'old', label: 'Old account', error: 'token revoked' },
  ],
}

test('/usage replaces the built-in and draws a bar per limit', async ($, on) => {
  on('process.run', () => ran(JSON.stringify(ACCOUNTS)))
  on('session.authorize', () => ({ value: { handle: 'h', kind: 'bearer' } }))
  on('http.fetch', () => ({
    value: {
      status: 200, ok: true, text: '{}',
      headers: {
        'anthropic-ratelimit-unified-status': 'allowed_warning',
        'anthropic-ratelimit-unified-7d-utilization': '0.91',
        'anthropic-ratelimit-unified-7d-reset': String(now + 86400),
      },
    },
  }))
  on('command.run', () => ({ text: 'BUILT-IN' }))

  const out = await $.command.run(USAGE)
  expect(out.text).toContain('- Your Claude Code login [in use]: weekly 91% (resets in 1d 0h)')
  expect(out.text).toContain('- Work ($100) · ID 0a1b2c3d: 5-hour 62% (resets in 2h 0m) · weekly 30%')
  expect(out.text).toContain("- Old account: couldn't check (token revoked)")
  expect(out.text).not.toContain('BUILT-IN')

  for (const surface of ['terminal', 'desktop'] as const) {
    const ui = await $.ui.mount({
      plugin: 'usage', surface, component: 'CommandOutput', requestId: 'r1',
      props: { command: 'usage', args: '', text: 'usage: ' + out.text!, isErrored: false },
    })
    expect((await ui.find({ type: 'Text', text: /Claude usage/ }))?.text).toContain('Claude usage')
    expect((await ui.find({ type: 'Text', text: /^91%$/ }))?.text).toBe('91%')
    expect((await ui.find({ type: 'Text', text: /token revoked/ }))?.text).toContain("Couldn't check")
    expect((await ui.find({ type: 'Text', text: /ID 0a1b2c3d/ }))?.text).toContain('ID 0a1b2c3d')
    expect((await ui.find({ type: 'Text', text: /Switch soon/ }))?.text)
      .toBe('Switch soon: Work ($100) has the most room left (62% used).')
    await ui.unmount()
  }
})

test('/usage checks the Claude Code login from the Keychain while a chat runs on an added account', async ($, on) => {
  const data = {
    active: 'work',
    main: { key: 'main', label: 'Your Claude Code login ($200)', detail: 'someone@example.com', week: 0.97, weekReset: now + 2 * 86400 },
    rows: [{ key: 'work', label: 'Work ($100)', detail: 'ID 0a1b2c3d', five: 0.14, fiveReset: now + 3600 }],
  }
  on('process.run', () => ran(JSON.stringify(data)))
  on('command.run', () => ({ text: 'BUILT-IN' }))
  const out = await $.command.run(USAGE)
  expect(out.text).toContain('- Your Claude Code login ($200) · someone@example.com: weekly 97%')
  expect(out.text).toContain('- Work ($100) · ID 0a1b2c3d [in use]: 5-hour 14%')
  const ui = await $.ui.mount({
    plugin: 'usage', surface: 'terminal', component: 'CommandOutput', requestId: 'r2',
    props: { command: 'usage', args: '', text: 'usage: ' + out.text!, isErrored: false },
  })
  expect((await ui.find({ type: 'Text', text: /Switch soon|Plenty of room/ }))?.text).toBe("Plenty of room on the account you're on.")
  expect((await ui.find({ type: 'Text', text: /someone@example.com/ }))?.text).toContain('someone@example.com')
  await ui.unmount()
})

test('/usage falls back to the built-in when its check fails outright', async ($, on) => {
  on('process.run', () => { throw new Error('no shell') })
  on('command.run', () => ({ text: 'BUILT-IN' }))
  const out = await $.command.run(USAGE)
  expect(out.text).toBe('BUILT-IN')
})

test('/usage shows an expired login once, under the name of the added account it is', async ($, on) => {
  const data = { active: 'work', main: null, same: true, rows: [{ key: 'work', label: 'Work ($100)', detail: 'ID 0a1b2c3d', five: 0.2, fiveReset: now + 3600 }] }
  on('process.run', () => ran(JSON.stringify(data)))
  on('command.run', () => ({ text: 'BUILT-IN' }))
  const out = await $.command.run(USAGE)
  expect(out.text).not.toContain('Your Claude Code login')
  expect(out.text).toContain('- Work ($100) · ID 0a1b2c3d [in use]: 5-hour 20%')
})

test('/usage draws a name holding ": " or " · " whole, with its badge and bars', async ($, on) => {
  const data = { active: 'alt', main: null, same: true, rows: [{ key: 'alt', label: 'Work: alt · 2', five: 0.4, fiveReset: now + 3600 }] }
  on('process.run', () => ran(JSON.stringify(data)))
  on('command.run', () => ({ text: 'BUILT-IN' }))
  const out = await $.command.run(USAGE)
  const ui = await $.ui.mount({
    plugin: 'usage', surface: 'terminal', component: 'CommandOutput', requestId: 'r3',
    props: { command: 'usage', args: '', text: 'usage: ' + out.text!, isErrored: false },
  })
  expect((await ui.find({ type: 'Text', text: /^Work:/ }))?.text).toBe('Work: alt · 2')
  expect((await ui.find({ type: 'Text', text: / in use / }))?.text).toBe(' in use ')
  expect((await ui.find({ type: 'Text', text: /^40%$/ }))?.text).toBe('40%')
  await ui.unmount()
})
