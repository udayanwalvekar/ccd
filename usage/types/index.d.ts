// What the /usage panel keeps for the session: the text it draws ('' while the accounts are being checked).
export type Shown = string

declare module 'claude-code' {
  interface PluginState {
    usage: { shown: Shown }
  }
}
