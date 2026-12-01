#!/usr/bin/env bash
# Makes ccd.sh (the one file people run) from ccd.sh.in, the program in ./ccd and the /usage plugin in ./usage.
# Run after changing any of them. A change to the plugin needs a new "version" in usage/.claude-plugin/plugin.json,
# or Claude Code keeps the copy it has.
set -euo pipefail
cd "$(dirname "$0")"
if grep -qx 'CCD_PROGRAM_END' ccd; then echo "build: the program contains the end marker" >&2; exit 1; fi
python3 -I - <<'PY'
src = open('ccd.sh.in').read()
prog = open('ccd').read().split('\n', 1)[1].rstrip('\n')  # without its first line: the installer writes its own
assert src.count('@@PROGRAM@@') == 1 and src.count('@@PLUGIN@@') == 1
blocks = []
for path in ('usage/.claude-plugin/plugin.json', 'usage/hooks/hooks.json', 'usage/hooks/register.tsx',
             'usage/types/index.d.ts'):
    text = open(path).read().rstrip('\n')
    assert 'CCD_FILE_END' not in text, path + ' contains the end marker'
    blocks.append('cat > "${PLUGIN}.new/%s" <<\'CCD_FILE_END\'\n%s\nCCD_FILE_END' % (path, text))
open('ccd.sh', 'w').write(src.replace('@@PLUGIN@@', '\n'.join(blocks)).replace('@@PROGRAM@@', prog))
PY
chmod 755 ccd.sh
bash -n ccd.sh
echo "built ccd.sh ($(wc -c < ccd.sh | tr -d ' ') bytes)"
