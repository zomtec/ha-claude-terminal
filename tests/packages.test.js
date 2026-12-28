'use strict';

// Tests for install_packages in run.sh. Run: node --test tests/

const test = require('node:test');
const assert = require('node:assert');
const path = require('node:path');
const { execFileSync } = require('node:child_process');

const RUN = path.join(__dirname, '..', 'claude-terminal', 'run.sh');

// The fake installer refuses every call that names "bad"
function install(packages) {
    const out = execFileSync('bash', ['-c', `
        set -euo pipefail
        source <(sed -n '/^install_packages()/,/^}/p' "$0")
        bashio::log.info() { :; }
        bashio::log.warning() { echo "warning: $*"; }
        add() { echo "$*"; [[ " $* " != *" bad "* ]]; }
        install_packages apk "$1" add`, RUN, packages], { encoding: 'utf8' });
    return out.trim().split('\n').filter(Boolean);
}

test('installs all packages in one call', () => {
    assert.deepStrictEqual(install('htop vim'), ['htop vim']);
    assert.deepStrictEqual(install(''), []);
});

test('one bad name does not keep the others out', () => {
    assert.deepStrictEqual(install('bad htop vim'),
        ['bad htop vim', 'bad', 'warning: Could not install the apk package bad', 'htop', 'vim']);
});

test('does not split a list with options', () => {
    assert.deepStrictEqual(install('--index-url=x bad htop'),
        ['--index-url=x bad htop', 'warning: Could not install the apk packages: --index-url=x bad htop']);
});
