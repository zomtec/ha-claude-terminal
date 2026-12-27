'use strict';

// Tests for claude-login-url.sh and login-url-watcher.sh, run against a fake
// tmux and curl. Run: node --test tests/

const test = require('node:test');
const assert = require('node:assert');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { execFileSync } = require('node:child_process');

const SCRIPTS = path.join(__dirname, '..', 'claude-terminal', 'scripts');
const URL = 'https://claude.ai/oauth/authorize?code=true&client_id=abc&state=x-y_z';

// Fake tmux: one file per pane
const TMUX = `#!/bin/sh
case "$1" in
    list-panes) cd "$DIR" && ls -d pane* ;;
    capture-pane) cat "$DIR/$5" ;;
esac
`;

function withPanes(panes, run) {
    const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'login-url-'));
    try {
        panes.forEach((lines, i) => fs.writeFileSync(path.join(dir, `pane${i}`), lines.join('\n') + '\n'));
        fs.writeFileSync(path.join(dir, 'tmux'), TMUX, { mode: 0o755 });
        const env = { ...process.env, DIR: dir, HOME: dir, PATH: `${dir}:${process.env.PATH}` };
        return run(dir, env);
    } finally {
        fs.rmSync(dir, { recursive: true });
    }
}

function extract(...panes) {
    return withPanes(panes, (dir, env) => {
        const out = path.join(dir, 'out');
        try {
            execFileSync('bash', [path.join(SCRIPTS, 'claude-login-url.sh'), out], { env, stdio: 'ignore' });
        } catch {
            return null;
        }
        return fs.readFileSync(out, 'utf8').trim();
    });
}

const WRAPPED = [URL.slice(0, 43), URL.slice(43)];

test('joins a wrapped URL up to the blank line', () => {
    assert.strictEqual(extract(['Use the URL below', '', ...WRAPPED, '', ' Paste code here']), URL);
});

test('leaves out a prompt right below the URL', () => {
    assert.strictEqual(extract([...WRAPPED, 'Paste code here if prompted >']), URL);
});

test('reads a bordered URL', () => {
    const box = [...WRAPPED, '', 'Paste code here'].map((l) => `│ ${l.padEnd(45)} │`);
    assert.strictEqual(extract(box), URL);
});

test('ignores other links', () => {
    assert.strictEqual(extract(['https://claude.ai/code/session_1', '']), null);
});

test('finds the URL while a second window is open', () => {
    assert.strictEqual(extract([...WRAPPED, ''], ['bash-5.3# claude-login-url']), URL);
});

test('the watcher does not announce an old URL again when the login expires', () => {
    const calls = withPanes([[...WRAPPED, '']], (dir, env) => {
        fs.writeFileSync(path.join(dir, 'curl'),
            '#!/bin/sh\nfor url; do :; done\necho "${url##*/}" >> "$DIR/calls"\n', { mode: 0o755 });
        const cred = path.join(dir, '.claude', '.credentials.json');
        execFileSync('bash', ['-c', `
            POLL_INTERVAL=0.2 bash "$1" & watcher=$!
            sleep 1; mkdir -p "$(dirname "$2")"
            echo '{"claudeAiOauth":{"expiresAt":99999999999999}}' > "$2"; sleep 1
            echo '{"claudeAiOauth":{"expiresAt":1}}' > "$2"; sleep 1
            kill $watcher`, 'bash', path.join(SCRIPTS, 'login-url-watcher.sh'), cred], { env });
        return fs.readFileSync(path.join(dir, 'calls'), 'utf8').trim().split('\n');
    });
    assert.deepStrictEqual(calls, ['dismiss', 'create', 'dismiss']);
});

test('ignores look-alike addresses', () => {
    assert.strictEqual(extract(['https://claude.ai.example.com/oauth/authorize?code=true', '']), null);
});

// Runs the watcher over a script; the fake curl logs each call and fails
// while the file "down" exists.
function watch(panes, script) {
    return withPanes(panes, (dir, env) => {
        fs.writeFileSync(path.join(dir, 'curl'),
            '#!/bin/sh\nfor url; do :; done\n[ ! -e "$DIR/down" ] || { echo refused >> "$DIR/calls"; exit 22; }\n' +
            'echo "${url##*/}" >> "$DIR/calls"\n', { mode: 0o755 });
        fs.mkdirSync(path.join(dir, '.claude'));
        execFileSync('bash', ['-c', `
            login() { echo "{\\"claudeAiOauth\\":{\\"expiresAt\\":$1}}" > "$DIR/.claude/.credentials.json"; }
            start() { POLL_INTERVAL=0.2 bash "$0" & watcher=$!; sleep 1; }
            ${script}
            kill $watcher`, path.join(SCRIPTS, 'login-url-watcher.sh')], { env });
        return fs.readFileSync(path.join(dir, 'calls'), 'utf8').trim().split('\n');
    });
}

test('the watcher announces /login while the old login is valid, until the new one is saved', () => {
    const calls = watch([[...WRAPPED, '']], `
        login 99999999999998; start
        cp "$DIR/calls" "$DIR/before"; login 99999999999999; sleep 1
        [ "$(tail -n 1 "$DIR/before")" = create ]`);
    assert.deepStrictEqual(calls, ['dismiss', 'create', 'dismiss']);
});

test('the watcher tries again when Home Assistant did not take the notification', () => {
    const calls = watch([[...WRAPPED, '']], 'touch "$DIR/down"; start; rm "$DIR/down"; sleep 1');
    assert.ok(calls.filter((c) => c === 'refused').length > 2);
    assert.deepStrictEqual(calls.filter((c) => c !== 'refused'), ['create']);
});

test('the watcher does not announce an older URL again when the newer one is gone', () => {
    const calls = watch([[...WRAPPED, '']], `
        start; echo '${URL}2' > "$DIR/pane1"; sleep 1; rm "$DIR/pane1"; sleep 1`);
    assert.deepStrictEqual(calls, ['dismiss', 'create', 'create']);
});

test('the watcher withdraws a cancelled login and announces the same URL again', () => {
    const calls = watch([[...WRAPPED, '']], `
        start; mv "$DIR/pane0" "$DIR/hidden"; echo prompt > "$DIR/pane0"; sleep 1
        mv "$DIR/hidden" "$DIR/pane0"; sleep 1`);
    assert.deepStrictEqual(calls, ['dismiss', 'create', 'dismiss', 'create']);
});
