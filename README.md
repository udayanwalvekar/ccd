# ccd

## Install

```
curl -fsSL https://raw.githubusercontent.com/udayanwalvekar/ccd/main/ccd.sh | bash
```

## What it does

ccd does three main things:

1. **It always starts Claude Code in dangerously mode** (`--permission-mode bypassPermissions`). No permission prompts. Claude doesn't stop to ask you before it runs a command or changes a file.
2. **You can add all your Claude subscriptions.** You never have to worry about swapping tokens by hand again. ccd spreads your chats over them, with more going to the accounts whose weekly limit resets sooner, so usage that would otherwise expire unused gets used (see below). Want one account used most, like your own? You can make it your primary with `ccd primary <name>` (optional; without one, nothing changes): most chats go to it, and the others take the rest and take over when it's full.
3. **When one account runs out, ccd moves your chat to another one by itself.** Same window, nothing for you to do. A short chat comes back whole. A long one starts fresh, so the new account doesn't re-read all of it: ccd saves the old chat as a file, and Claude searches it when it needs something from it.

Chats start fast with a login helper (see [Add-ons](#add-ons)): a plain start reuses each account's usage figures from a check in the last 2 minutes instead of checking every account again (20 seconds for an account near a limit, never past a reset), and checks them again in the background. An account whose token was revoked isn't checked again at a start for a day, unless its token changes. `ccdm`, `ccdr`, scripts, moves and chats started with words of their own always check.

Your logins stay private: a chat gets its account's login through a private pipe, not its environment, so other programs on your Mac can't read it while the chat runs (since 1.10.0; `"login_pipe": false` in `~/.config/ccd/config.json` puts it back in the environment).

It also gives you a bunch of customisations, listed below.

| Type | What it does |
|---|---|
| `ccd` | Starts a chat on one of your accounts: spread over them, more on one that resets sooner. |
| `ccdm` | Shows all your accounts and how much is left on each. You pick one. |
| `ccdr` | Shows your recent chats. You pick a chat, then an account, and it carries on there. |
| `ccd 200` | Only uses your $200 accounts. `ccd 100` only uses your $100 ones. Works with `ccdm` and `ccdr` too. |
| `ccd accounts` | Shows how much is left on every account. |
| `/usage` | Inside Claude Code: all your accounts and how much is left on each, as bars, in a panel (beside the chat in fullscreen, else above the prompt; Esc closes it). ccd adds it for you. |
| `ccd add` | Adds another account. |
| `ccd remove <name>` | Forgets an account. |
| `ccd primary <name>` | Optional. Makes that account your primary: most chats go to it. `ccd primary login` = your usual Claude Code login. `ccd primary off` = no primary. |
| `ccd update` | Gets the newest ccd right now. You rarely need it: ccd updates itself (see below). Your accounts stay. |
| `ccd uninstall` | Removes ccd and the accounts you added. |
| `ccd <word>` | Runs an add-on called `ccd-<word>`, if you have one (see [Add-ons](#add-ons)). |
| `CCD_AUTO=0 ccd` | Starts a chat that won't move by itself. |

### Which account a chat goes to

Usage is wasted when an account's week resets with usage still left on it. But sending every chat to the account that resets soonest piles them all on one account until it is empty. So ccd splits your chats: each one goes to an account by chance, in proportion to how fast that account has to be used for nothing to be left over (what it has left of its week, divided by the hours until its week resets; the 5-hour limit only keeps a chat off an account that is full right now). An account that resets sooner, or has more left, gets more chats. So an account's chance grows as its reset gets nearer, and it is stepped up again near the end: twice as many chats inside the last 48 hours of its week, four times inside the last 24, eight times inside the last 12. No account ever takes every chat, so two accounts in their last day both get chats. To weigh accounts against each other, each counts as a size: $200 plan = 100,000 tokens, $100 plan = 50,000 (an estimate). An account with less than 2,000 left is passed over, unless every account is that low; then the one with the most left. A chat moving off a full account needs 5,000 left on the next one. An account whose week hasn't started yet counts as a full week away. Your primary account (`ccd primary`) gets ten times its part, on top of all that: heavier than any step near a reset, so it takes most chats, yet another account in its last hours with more left per hour still gets its share; when your primary is full, it's passed over like any other. In `ccdm`, "ccd's pick" marks the account a chat is likeliest to go to. Every pick is written to `~/.config/ccd/picks.log`.

Anything else you type goes straight to Claude Code, like `ccd --model opus` (except `--help` and `--version`, which ccd answers itself). A chat started that way won't move by itself, unless your words only pick the chat and give it a first message: `ccd --resume <id> "carry on"`, `ccd -c` and `ccd "fix the tests"` still move, because a move reopens the chat by its id. If your own words choose how Claude asks (`--permission-mode plan`), ccd leaves its permission mode out of that chat.

Want the permission prompts back? Open `~/.config/ccd/config.json` and add this line next to what's already there. Don't replace the file: your accounts are in it. If you slip (a stray comma), ccd says which line, lets Claude or Codex ask before acting until you fix it, and never saves over the file.

```json
"claude_args": []
```

ccd updates itself, like Claude Code. About once a day, when you start a chat, it checks GitHub for a newer ccd in the background and installs it for next time. The chat you just started isn't touched. The next time you start ccd, it tells you once: `ccd updated itself: 1.0.6 → 1.0.7`. To turn this off, add `"self_update": false` to the same file, or start one chat with `CCD_SELF_UPDATE=0 ccd`.

## Codex too: cx

`cx` is ccd for Codex, and works the same way. It always starts Codex in yolo mode (`--dangerously-bypass-approvals-and-sandbox`) on whichever of your Codex accounts has the most usage left, and when a chat hits its limit, it moves it to another account by itself.

| Type | What it does |
|---|---|
| `cx` | Starts Codex on the account with the most usage left. |
| `cxm` | Shows your Codex accounts and how much is left on each. You pick one. |
| `cxr` | Shows your recent Codex chats. You pick a chat, then an account, and it carries on there. |
| `cx 200` | Only uses your $200 accounts. `cx 100` only your $100 ones. Works with `cxm` and `cxr` too. |
| `cx accounts` | Shows how much is left on every Codex account. |
| `cx add` | Adds another Codex account. You sign in to it in your browser. |
| `cx remove <name>` | Forgets an account. Its folder and chats stay. |
| `CCD_AUTO=0 cx` | Starts a chat that won't move by itself. |

Codex keeps each login in a folder of its own, so every account you add gets one: `~/.codex-<name>`. It links `config.toml`, `AGENTS.md`, `rules`, `skills` and your chats (`sessions`) to your usual `~/.codex`, so every account works the same, and every chat is in one place, like Claude's: plain `codex resume` finds it whichever account it ran on. Already have a signed-in `~/.codex-<name>` folder? `cx add <name>` uses it, and moves its chats into `~/.codex/sessions` (a chat that is in both keeps its newer copy; the older one goes to `~/.codex/sessions-older-copies`).

ccd never reads a Codex token: it asks Codex itself (`codex app-server`) how much is left. A move reopens the same chat on the new account, and Codex sends the carry-on note by itself. The move works like ccd's, with one difference: Codex can't say whether something it started is still running, so cx waits until nothing has used the processor for 15 seconds before moving. It also checks again every 5 minutes if no account has room.

Want Codex's own approvals back? Add `"codex_args": []` to `~/.config/ccd/config.json`. Your own `--sandbox`, `--ask-for-approval` or `--approve-for-me` also replaces the default for that chat.

## Add-ons

You can add your own commands to ccd without changing ccd. Put a program called `ccd-<word>` anywhere on your PATH and `ccd <word>` runs it, the same way git, kubectl and gh run theirs. ccd's own commands always come first. `ccd help` lists the add-ons you have.

Your accounts' tokens can also live somewhere other than this Mac's Keychain, like a password manager or your own server. Put `"token_helper": "<name>"` in `~/.config/ccd/config.json` and ccd asks a program called `ccd-token-<name>` for them, the way git and Docker ask a credential helper (or give its full path instead of a name). ccd runs it as `ccd-token-<name> get <account>` (it prints the token, or exits 1 if it has none), `store <account>` (the token comes in on stdin) and `erase <account>` (exits 0 once it's gone). A token never goes on a command line. A helper that asks a server can also answer `get-many <account> <account> ...` with one `<account> <token>` line per token it has: ccd then asks once for every account at a chat start instead of once per account (a helper that fails it or prints nothing is asked one account at a time, as before; a line `<account> -` says it has none for that account, so a helper holding none isn't asked again; one whose server can't answer right now exits 75, and ccd goes straight to its Keychain instead of asking again per account; one whose store refuses this Mac, say its link was ended, exits 77, and ccd then uses none of your added accounts on this Mac, not even a copy in its Keychain, so a helper exits 77 only for that and never passes on another program's exit status). When you start a chat yourself at a terminal, ccd sets `CCD_MAY_ASK=1` for `get-many` and waits up to 60 seconds, so a helper may ask you (a fingerprint, a password); a chat moved in the background, a script, or an AI agent (Claude Code, Codex…) running ccd in a terminal never gets a prompt. ccd asks the helper first and its own Keychain second. `ccd uninstall` leaves the helper's tokens alone. An account name that holds a login (`sk-ant-…`) is refused by `ccd add`; one already kept is renamed, so a login never shows up as a name or in Claude Code's usage report.

## Setup

You can also ask Claude Code to install it for you:

> Install ccd for me by running `curl -fsSL https://raw.githubusercontent.com/udayanwalvekar/ccd/main/ccd.sh | bash`, then tell me how to add my other Claude accounts.

You need a Mac, [Claude Code](https://claude.com/claude-code) and Python 3.9 or newer.

ccd already knows the account you use in Claude Code. To add your other accounts, run `ccd add` once for each one and sign in with it in your browser.

## Why I made this

It started as a simple alias. I always run Claude Code with `--dangerously-skip-permissions`, so `ccd` was just short for that: **C**laude **C**ode, **d**angerously.

Then I needed more usage, so I added more Claude accounts. Every switch meant taking one token out of my `~/.zshrc` and putting the next one in, again and again. So I made ccd do it for me: it checks every account and starts the chat on the one with the most usage left.

Then came the next problem. A long chat would run out on its account, and I had two bad options: wait for that account to reset, or ask another Claude to read the old chat and start over. So I automated that too. Now when a chat hits its limit, ccd reopens the same chat on another account, in the same window, with nothing summarised.

But every move made the new account read the whole chat again, sometimes 800,000 tokens in one go, and every step after that read it again. So now a long chat starts fresh instead. ccd saves the old chat as a file and gives Claude a short page: where things stood, everything I said, and the last part of the chat word for word. Claude searches the old chat only when it needs to: before redoing something, when I mention something that isn't on the page, before saying it's done, or when it hits an error the old chat may have solved.

Some tasks are really long and need the usage of a $200 plan, not a $100 one. So `ccd 200` only uses my $200 accounts.

And sometimes I just want to pick the account myself. So I added `ccdm` (m = manual).

<img src="docs/ccdm.png" width="760" alt="ccdm: your accounts with their 5-hour and weekly limits; the one ccd is likeliest to pick is highlighted, a full one is greyed out">

For the rare time I want to move a chat by hand, there's `ccdr` (r = resume): pick the chat, then the account.

<img src="docs/ccdr.png" width="760" alt="ccdr: your recent chats, the one that stopped at its limit on top">

## In scripts

A script can run `ccd -p "..."` like `claude -p`. It starts on the account ccd would pick, but nothing moves it if it stops at a limit. To try again on another account, set `CCD_SKIP` (empty the first time). ccd then prints which account it used, as `ccd-account=<name>` on stderr. If the call stops at a limit, run it again with `CCD_SKIP=<that name>` (comma-separated as they add up). Those accounts are passed over. With `CCD_SKIP` set, ccd never falls back to your usual login: if no account has room it starts nothing and exits with code 75, and if it can't check any account it exits with code 1.

Making a tool that starts Claude with safety settings of its own? Set `CCD_PLAIN=1` too (since 1.15.0). Claude then starts with your tool's words only, and nothing from the person's `claude_args`. Your tool never sees a login: ccd hands it straight to Claude. Run `ccd version` first, and do without ccd if it isn't there or is older. After a start, no `ccd-account=` line on stderr means ccd started nothing: exit code 75 is no account with room, anything else is that it couldn't check one.

## How the move works

- ccd moves the chat as soon as it stops at its limit. The reopened chat says which account it came from and why.
- It does the same when Claude stops with "Your organization has disabled Claude subscription access for Claude Code": that account can't go on either.
- If the chat has a command still working, like a build, it waits until that's done. Something that just sits there, like a preview server, isn't waited for: it stops with the move, and Claude is told to restart it.
- If no account has room, the chat stays as it is, and ccd checks again every 5 minutes.
- A chat whose last request was over 150,000 tokens starts fresh on the new account instead of reopening whole. ccd saves the whole chat in `~/.config/ccd/old-chats/` (`<id>.md`, plain words: what you said, what Claude said, every command and the start of its output) and a short start page beside it (`<id>.start.md`). The new chat reads only the start page. It says when to search the old chat: before doing something the old chat may already have done, before answering about something the page doesn't show, when you mention something that isn't on it, before saying work is done, and when it hits an error. If a chat that started fresh moves again, the new page points back to every older chat. `ccdr` does the same. A `/goal` that was still running is set again in the fresh chat (a chat reopened whole keeps its goal by itself, except when its account was switched off: Claude Code clears the goal then); a copy of a chat that is still open leaves the goal with the first window; if you only pick a chat in `ccdr` that hadn't stopped at a limit, it waits for you and says its goal isn't running. Saved chats are deleted after 30 days. To always reopen the whole chat, put `"light_moves": false` in `~/.config/ccd/config.json` (or start ccd with `CCD_FULL_MOVE=1`).
- Every automatic move is written to `~/.config/ccd/moves.log`. A fresh start is marked there.

Use ccd only with your own Claude accounts. Sharing a login with someone else is against Anthropic's [terms](https://www.anthropic.com/legal/consumer-terms).
