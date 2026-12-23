'use strict';

// Tests for the login URL extraction in claude-login-url.sh and
// login-url-watcher.sh, run against a fake tmux. Run: node --test tests/

const test = require('node:test');
const assert = require('node:assert');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { execFileSync } = require('node:child_process');

const SCRIPTS = path.join(__dirname, '..', 'claude-terminal', 'scripts');
const URL = 'https://claude.ai/oauth/authorize?code=true&client_id=abc&state=x-y_z';

// The watcher loops forever, so only its extract_url function is run
const RUNNERS = {
    'claude-login-url.sh': 'bash "$SCRIPTS/claude-login-url.sh" "$DIR/out" >/dev/null 2>&1; cat "$DIR/out" 2>/dev/null || true',
    'login-url-watcher.sh': 'eval "$(sed -n "/^extract_url()/,/^}/p" "$SCRIPTS/login-url-watcher.sh")"; extract_url',
};

function extract(runner, lines) {
    const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'login-url-'));
    try {
        fs.writeFileSync(path.join(dir, 'screen'), lines.join('\n') + '\n');
        fs.writeFileSync(path.join(dir, 'tmux'), '#!/bin/sh\ncat "$DIR/screen"\n', { mode: 0o755 });
        const env = { ...process.env, DIR: dir, SCRIPTS, PATH: `${dir}:${process.env.PATH}` };
        return execFileSync('bash', ['-c', runner], { env, encoding: 'utf8' }).trim();
    } finally {
        fs.rmSync(dir, { recursive: true });
    }
}

const WRAPPED = [URL.slice(0, 43), URL.slice(43)];

for (const [name, runner] of Object.entries(RUNNERS)) {
    test(`${name}: joins a wrapped URL up to the blank line`, () => {
        assert.strictEqual(extract(runner, ['Use the URL below', '', ...WRAPPED, '', ' Paste code here']), URL);
    });

    test(`${name}: leaves out a prompt right below the URL`, () => {
        assert.strictEqual(extract(runner, [...WRAPPED, 'Paste code here if prompted >']), URL);
    });

    test(`${name}: reads a bordered URL`, () => {
        const box = [...WRAPPED, '', 'Paste code here'].map((l) => `│ ${l.padEnd(45)} │`);
        assert.strictEqual(extract(runner, box), URL);
    });

    test(`${name}: ignores other links`, () => {
        assert.strictEqual(extract(runner, ['https://claude.ai/code/session_1', '']), '');
    });
}
