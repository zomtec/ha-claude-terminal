'use strict';

// Tests for claude-terminal/scripts/ttyd-extras.js. Run: node --test tests/
//
// The decoder cases are ported from owine/claude-terminal-home-assistant's
// terminal-clipboard tests. The browser half runs the same file in a vm
// context with a fake window, xterm.js terminal and clipboard, so the code
// the image ships is the code under test.

const test = require('node:test');
const assert = require('node:assert');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');

const SOURCE_PATH = path.join(__dirname, '..', 'claude-terminal', 'scripts', 'ttyd-extras.js');
const SOURCE = fs.readFileSync(SOURCE_PATH, 'utf8');
const { decodeOsc52, ctrlChar, arrowInput, findLoginUrl } = require(SOURCE_PATH);

const b64 = (s) => Buffer.from(s).toString('base64');

// --- decodeOsc52 ---

test('decodes a base64 clipboard write', () => {
    assert.deepStrictEqual(decodeOsc52(`c;${b64('hello world')}`), { kind: 'write', text: 'hello world' });
});

test('decodes UTF-8 correctly', () => {
    const text = 'café — ünicode ✂';
    assert.deepStrictEqual(decodeOsc52(`c;${b64(text)}`), { kind: 'write', text });
});

// SECURITY: an escape and a return in a paste could run a command
test('removes control characters but keeps tabs and line breaks', () => {
    assert.strictEqual(decodeOsc52(`c;${b64('a\tb\r\nc\x1b[201~\x00\x7f\x9b\rd')}`).text, 'a\tb\nc[201~\nd');
});

test('handles an empty selection parameter', () => {
    assert.deepStrictEqual(decodeOsc52(`;${b64('x')}`), { kind: 'write', text: 'x' });
});

// SECURITY: honouring a read request would let any process that can write
// to the terminal read the user's clipboard over the PTY.
test('reports clipboard READ requests as reads', () => {
    assert.deepStrictEqual(decodeOsc52('c;?'), { kind: 'read' });
});

test('rejects oversized payloads', () => {
    assert.deepStrictEqual(decodeOsc52('c;' + 'A'.repeat(1000004)), { kind: 'oversize' });
});

test('accepts a payload exactly at the size cap', () => {
    assert.strictEqual(decodeOsc52('c;' + 'A'.repeat(1000000)).kind, 'write');
});

test('rejects a payload with no separator', () => {
    assert.deepStrictEqual(decodeOsc52('garbage'), { kind: 'invalid' });
});

test('rejects non-base64 payloads', () => {
    assert.deepStrictEqual(decodeOsc52('c;not!valid!base64'), { kind: 'invalid' });
});

test('rejects non-string input', () => {
    assert.deepStrictEqual(decodeOsc52(null), { kind: 'invalid' });
});

// Node's Buffer silently truncates malformed base64 where the browser's atob
// throws; the regex must reject these so both environments agree.
test('rejects base64 whose length is not a multiple of 4', () => {
    assert.deepStrictEqual(decodeOsc52('c;A'), { kind: 'invalid' });
    assert.deepStrictEqual(decodeOsc52('c;AAAAA'), { kind: 'invalid' });
});

test('rejects base64 with padding that does not match the data length', () => {
    assert.deepStrictEqual(decodeOsc52('c;A='), { kind: 'invalid' });
    assert.deepStrictEqual(decodeOsc52('c;=='), { kind: 'invalid' });
});

test('treats an empty payload as an empty write', () => {
    assert.deepStrictEqual(decodeOsc52('c;'), { kind: 'write', text: '' });
});

// --- Browser half: the OSC 52 handler on ttyd's window.term ---

function element() {
    const listeners = {};
    return {
        style: { setProperty() {} },
        attributes: {},
        children: [],
        setAttribute(name, value) { this.attributes[name] = value; },
        appendChild(el) { this.children.push(el); },
        addEventListener: (type, fn) => { listeners[type] = fn; },
        click: () => listeners.click(),
        textContent: '',
    };
}

// A fake page: window.term with a parser that records registered handlers,
// a clipboard, a document whose execCommand('copy') dispatches a copy event
// to capture listeners (only when `gesture` is true, as browsers do), and
// manual timers.
function loadPage({ secure = true, clipboard = 'ok', gesture = true, touch = false, readable = true } = {}) {
    const handlers = [];
    const inputs = [];
    const keyHandlers = [];
    const term = {
        parser: { registerOscHandler: (id, fn) => handlers.push({ id, fn, term }) },
        attachCustomKeyEventHandler: (fn) => keyHandlers.push(fn),
        input: (data, wasUserInput) => term._core.coreService.triggerDataEvent(data, wasUserInput),
        modes: { applicationCursorKeysMode: false },
        rows: 10,
        buffer: { active: { viewportY: 0, get length() { return screen.length; }, getLine: (i) => screen[i] !== undefined && { translateToString: () => screen[i] } } },
        paste: (text) => pasted.push(text),
        textarea: Object.assign(element(), { dispatchEvent: (event) => pressed.push(event) }),
        _core: { coreService: { triggerDataEvent: (data, wasUserInput) => inputs.push({ data, wasUserInput }) } },
    };
    const written = [];
    const copied = [];
    const listeners = new Set();
    const pasteListeners = new Set();
    const pointerListeners = new Set();
    const toasts = [];
    const bars = [];
    const pasted = [];
    const links = [];
    const screen = [];
    const pageListeners = {};
    let resizes = 0;
    const pressed = [];
    const timers = new Map();
    const events = {};
    const sockets = [];
    const server = { status: 200, requests: 0 };
    let now = 0;
    let lastTimer = 0;
    const intervals = [];

    const doc = {
        body: { style: {}, appendChild: (el) => (el.target ? links : el.attributes.role === 'toolbar' ? bars : toasts).push(el) },
        documentElement: element(),
        createElement: element,
        addEventListener: (type, fn) => { (({ copy: listeners, paste: pasteListeners, pointerdown: pointerListeners })[type] || { add: (f) => { events[type] = f; } }).add(fn); },
        removeEventListener: (type, fn) => { ({ copy: listeners, paste: pasteListeners })[type].delete(fn); },
        execCommand: (cmd) => {
            if (!gesture) return false;
            const event = {
                clipboardData: { setData: (_type, text) => copied.push(text), getData: () => 'login-code' },
                preventDefault() {},
                stopImmediatePropagation() {},
            };
            (cmd === 'copy' ? listeners : pasteListeners).forEach((fn) => fn(event));
            return true;
        },
    };

    const navigatorClipboard = clipboard === 'none' ? undefined : {
        readText: () => (readable ? Promise.resolve('login-code') : Promise.reject(new Error('denied'))),
        writeText: (text) => {
            written.push(text);
            return clipboard === 'ok' ? Promise.resolve() : Promise.reject(new Error('denied'));
        },
    };

    const win = {
        term,
        document: doc,
        isSecureContext: secure,
        navigator: { clipboard: navigatorClipboard },
        setInterval: (fn) => intervals.push(fn),
        setTimeout: (fn, ms) => { timers.set(++lastTimer, { fn, at: now + ms }); return lastTimer; },
        clearTimeout: (id) => timers.delete(id),
        Date: { now: () => now },
        KeyboardEvent: class { constructor(type, init) { Object.assign(this, { type }, init); } },
        fetch: () => {
            server.requests++;
            return server.status ? Promise.resolve({ ok: server.status === 200 }) : Promise.reject(new Error('offline'));
        },
        CloseEvent: class { constructor(type, init) { Object.assign(this, { type }, init); } },
        WebSocket: class {
            static OPEN = 1;
            constructor() { this.listeners = {}; this.readyState = 1; sockets.push(this); }
            addEventListener(type, fn) { this.listeners[type] = fn; }
            dispatchEvent(event) { this.told = event.code; }
            close() { this.closed = true; }
        },
        atob: (s) => Buffer.from(s, 'base64').toString('latin1'),
        matchMedia: () => ({ matches: touch }),
        innerHeight: 600,
        visualViewport: { offsetTop: 0, height: 600, addEventListener: (type, fn) => { pageListeners[type] = fn; } },
        addEventListener: (type, fn) => { events[type] = fn; },
        dispatchEvent: () => { resizes++; },
        Event: class {},
        TextDecoder,
        Uint8Array,
        Promise,
    };
    win.self = win;
    win.parent = win;
    vm.runInNewContext(SOURCE, win);

    return {
        win,
        handlers,
        inputs,
        key: (event) => keyHandlers[keyHandlers.length - 1](event),
        bar: () => bars[0],
        tap: (name) => bars[0].children.find((el) => el.attributes['aria-label'] === name).click(),
        viewport: (offsetTop, height) => {
            Object.assign(win.visualViewport, { offsetTop, height });
            pageListeners.resize();
        },
        resizes: () => resizes,
        connect: () => new win.WebSocket('ws://x/ws', ['tty']),
        socket: (type) => sockets[sockets.length - 1].listeners[type]({}),
        sockets,
        server,
        fire: (type) => events[type]({}),
        enters: () => pressed.filter((e) => e.type === 'keydown' && e.key === 'Enter').length,
        // Lets the clock run in steps of one second
        wait: async (seconds) => {
            for (let i = 0; i < seconds; i++) {
                now += 1000;
                for (const [id, timer] of [...timers]) {
                    if (timer.at > now) continue;
                    timers.delete(id);
                    timer.fn();
                    await settle();
                }
            }
        },
        sleep: (seconds) => { now += seconds * 1000; },
        pasted,
        screen,
        link: () => links[0],
        written,
        copied,
        toast: () => (toasts[0] ? toasts[0].textContent : null),
        tapToast: () => toasts[0].click(),
        toastVisible: () => toasts[0].style.opacity === '1',
        touch: (onToast) => pointerListeners.forEach((fn) => fn({ target: onToast ? toasts[0] : {} })),
        tick: () => intervals.forEach((fn) => fn()),
        osc: (data) => handlers[handlers.length - 1].fn(data),
    };
}

const settle = () => new Promise((resolve) => setImmediate(resolve));

test('registers an OSC 52 handler on window.term', () => {
    const page = loadPage();
    assert.strictEqual(page.handlers.length, 1);
    assert.strictEqual(page.handlers[0].id, 52);
});

test('writes decoded text with the async Clipboard API and confirms it', async () => {
    const page = loadPage();
    assert.strictEqual(page.osc(`c;${b64('copied text')}`), true);
    await settle();
    assert.deepStrictEqual(page.written, ['copied text']);
    assert.match(page.toast(), /Copied/);
});

test('refuses read requests: nothing written, nothing answered', async () => {
    const page = loadPage();
    assert.strictEqual(page.osc('c;?'), true);
    await settle();
    assert.deepStrictEqual(page.written, []);
    assert.deepStrictEqual(page.copied, []);
    assert.strictEqual(page.toast(), null);
});

test('ignores invalid and empty payloads', async () => {
    const page = loadPage();
    page.osc('c;not!base64');
    page.osc('c;');
    await settle();
    assert.deepStrictEqual(page.written, []);
    assert.strictEqual(page.toast(), null);
});

test('falls back to execCommand outside a secure context (plain HTTP)', async () => {
    const page = loadPage({ secure: false });
    page.osc(`c;${b64('over http')}`);
    await settle();
    assert.deepStrictEqual(page.written, []);
    assert.deepStrictEqual(page.copied, ['over http']);
    assert.match(page.toast(), /Copied/);
});

test('falls back to execCommand when writeText is refused', async () => {
    const page = loadPage({ clipboard: 'denied' });
    page.osc(`c;${b64('retry')}`);
    await settle();
    assert.deepStrictEqual(page.copied, ['retry']);
    assert.match(page.toast(), /Copied/);
});

test('offers a tap when the browser blocks the copy, then points at Shift+drag', async () => {
    const page = loadPage({ clipboard: 'denied', gesture: false });
    page.osc(`c;${b64('blocked')}`);
    await settle();
    assert.deepStrictEqual(page.copied, []);
    assert.match(page.toast(), /Tap here/);
    page.tapToast();
    await settle();
    assert.match(page.toast(), /blocked/);
    assert.match(page.toast(), /Shift/);
});

test('a tap on the message copies the text', async () => {
    const page = loadPage({ clipboard: 'denied', gesture: false });
    page.osc(`c;${b64('word')}`);
    await settle();
    page.win.navigator.clipboard.writeText = (text) => { page.written.push(`tap:${text}`); return Promise.resolve(); };
    page.tapToast();
    await settle();
    assert.strictEqual(page.written.pop(), 'tap:word');
    assert.match(page.toast(), /Copied/);
});

test('a tap elsewhere dismisses the message, a tap on it does not', async () => {
    const page = loadPage({ clipboard: 'denied', gesture: false });
    page.osc(`c;${b64('word')}`);
    await settle();
    page.touch(true);
    assert.ok(page.toastVisible());
    page.touch(false);
    assert.ok(!page.toastVisible());
});

test('registers again if ttyd replaces window.term, and only once per instance', () => {
    const page = loadPage();
    page.tick();
    assert.strictEqual(page.handlers.length, 1);
    const replacement = {
        parser: { registerOscHandler: (id, fn) => page.handlers.push({ id, fn }) },
        attachCustomKeyEventHandler() {},
    };
    page.win.term = replacement;
    page.tick();
    page.tick();
    assert.strictEqual(page.handlers.length, 2);
});

// --- Shift+Enter ---

const key = (type, k, mods = {}) => Object.assign(
    { type, key: k, shiftKey: false, ctrlKey: false, altKey: false, metaKey: false }, mods);

test('Shift+Enter sends backslash + return instead of submitting', () => {
    const page = loadPage();
    assert.strictEqual(page.key(key('keydown', 'Enter', { shiftKey: true })), false);
    assert.deepStrictEqual(page.inputs, [{ data: '\\\r', wasUserInput: true }]);
});

test('Shift+Enter keypress and keyup are claimed without sending anything more', () => {
    const page = loadPage();
    assert.strictEqual(page.key(key('keypress', 'Enter', { shiftKey: true })), false);
    assert.strictEqual(page.key(key('keyup', 'Enter', { shiftKey: true })), false);
    assert.deepStrictEqual(page.inputs, []);
});

test('plain Enter and other modifier combinations go through untouched', () => {
    const page = loadPage();
    assert.strictEqual(page.key(key('keydown', 'Enter')), true);
    assert.strictEqual(page.key(key('keydown', 'Enter', { shiftKey: true, ctrlKey: true })), true);
    assert.strictEqual(page.key(key('keydown', 'Enter', { shiftKey: true, altKey: true })), true);
    assert.strictEqual(page.key(key('keydown', 'Enter', { shiftKey: true, metaKey: true })), true);
    assert.strictEqual(page.key(key('keydown', 'a', { shiftKey: true })), true);
    assert.deepStrictEqual(page.inputs, []);
});

// --- Key bar ---

test('maps typed characters to control characters', () => {
    assert.strictEqual(ctrlChar('c'), '\x03');
    assert.strictEqual(ctrlChar('C'), '\x03');
    assert.strictEqual(ctrlChar('['), '\x1b');
    assert.strictEqual(ctrlChar(' '), '\x00');
    assert.strictEqual(ctrlChar('1'), null);
    assert.strictEqual(ctrlChar('\u00e4'), null);
});

test('arrow keys follow the cursor mode and Ctrl', () => {
    assert.strictEqual(arrowInput('A', false, false), '\x1b[A');
    assert.strictEqual(arrowInput('A', false, true), '\x1bOA');
    assert.strictEqual(arrowInput('D', true, true), '\x1b[1;5D');
});

test('the key bar only appears on touch devices', () => {
    assert.strictEqual(loadPage().bar(), undefined);
    assert.strictEqual(loadPage({ touch: true }).bar().children.length, 8);
});

test('key bar buttons send their sequences', () => {
    const page = loadPage({ touch: true });
    ['Escape', 'Tab', 'Up'].forEach(page.tap);
    assert.deepStrictEqual(page.inputs.map((i) => i.data), ['\x1b', '\t', '\x1b[A']);
});

test('Ctrl applies to the next typed character only', () => {
    const page = loadPage({ touch: true });
    page.tap('Control');
    page.win.term.input('c', true);
    page.win.term.input('c', true);
    assert.deepStrictEqual(page.inputs.map((i) => i.data), ['\x03', 'c']);
});

test('tapping Ctrl again cancels it', () => {
    const page = loadPage({ touch: true });
    page.tap('Control');
    page.tap('Control');
    page.win.term.input('c', true);
    assert.deepStrictEqual(page.inputs.map((i) => i.data), ['c']);
});

test('the bar and terminal move above an on-screen keyboard', () => {
    const page = loadPage({ touch: true });
    assert.strictEqual(page.bar().style.top, '556px');
    const before = page.resizes();
    page.viewport(50, 300);
    assert.strictEqual(page.bar().style.top, '306px');
    assert.strictEqual(page.win.document.body.style.marginTop, '50px');
    assert.strictEqual(page.win.document.body.style.height, '256px');
    assert.strictEqual(page.resizes(), before + 1);
});

test('Paste sends the clipboard to the terminal', async () => {
    const page = loadPage({ touch: true });
    page.tap('Paste');
    await settle();
    assert.deepStrictEqual(page.pasted, ['login-code']);
});

test('Paste uses the paste event over plain HTTP', async () => {
    const page = loadPage({ touch: true, secure: false });
    page.tap('Paste');
    await settle();
    assert.deepStrictEqual(page.pasted, ['login-code']);
    assert.strictEqual(page.toast(), null);
});

test('Paste says so when the browser refuses', async () => {
    for (const options of [{ secure: false, gesture: false }, { readable: false }]) {
        const page = loadPage({ touch: true, ...options });
        page.tap('Paste');
        await settle();
        assert.deepStrictEqual(page.pasted, []);
        assert.match(page.toast(), /did not allow/);
    }
});

// --- Login link ---

// As Claude Code 2.1.357 draws it on a 43-column phone terminal
const LOGIN_SCREEN = [
    " Browser didn't open? Use the URL below to",
    ' sign in (c to copy)',
    '',
    'https://claude.ai/oauth/authorize?code=true',
    '&client_id=abc&state=x-y_z',
    '',
    ' Paste code here if prompted',
];
const LOGIN_URL = 'https://claude.ai/oauth/authorize?code=true&client_id=abc&state=x-y_z';

test('reassembles a login URL wrapped over several lines', () => {
    assert.strictEqual(findLoginUrl(LOGIN_SCREEN), LOGIN_URL);
});

test('text right below the login URL is not joined to it', () => {
    assert.strictEqual(findLoginUrl([...LOGIN_SCREEN.slice(3, 5), 'Paste code here >']), LOGIN_URL);
});

test('finds the login URL inside a border', () => {
    assert.strictEqual(findLoginUrl(LOGIN_SCREEN.map((l) => `\u2502 ${l} \u2502`)), LOGIN_URL);
});

test('ignores a cut-off login URL, other links and other hosts', () => {
    assert.strictEqual(findLoginUrl(LOGIN_SCREEN.slice(0, 5)), null);
    assert.strictEqual(findLoginUrl(['https://claude.ai/code/session_1', '']), null);
    assert.strictEqual(findLoginUrl(['https://evil.example/oauth/authorize?x', '']), null);
    assert.strictEqual(findLoginUrl(['https://claude.ai.evil.example/oauth/authorize?x', '']), null);
});

test('the login link follows what is on screen', () => {
    const page = loadPage({ touch: true });
    page.tick();
    assert.strictEqual(page.link().style.display, 'none');
    page.screen.push(...LOGIN_SCREEN);
    page.tick();
    assert.strictEqual(page.link().style.display, 'block');
    assert.strictEqual(page.link().href, LOGIN_URL);
    page.screen.length = 0;
    page.tick();
    assert.strictEqual(page.link().style.display, 'none');
});

// --- Reconnect ---

function droppedPage(screen = ['prompt']) {
    const page = loadPage();
    page.screen.push(...screen);
    page.connect();
    page.socket('message');
    page.socket('close');
    return page;
}

test('reconnects once the add-on answers again', async () => {
    const page = droppedPage();
    page.server.status = 502;
    await page.wait(20);
    assert.strictEqual(page.enters(), 0);
    page.server.status = 200;
    await page.wait(10);
    assert.strictEqual(page.enters(), 1);
    page.connect();
    const { requests } = page.server;
    await page.wait(60);
    assert.strictEqual(page.server.requests, requests);
});

test('keeps trying while the network is down, and at once when it is back', async () => {
    const page = droppedPage();
    page.server.status = 0;
    await page.wait(60);
    page.server.status = 200;
    page.fire('online');
    await settle();
    assert.strictEqual(page.enters(), 1);
});

test('never presses Enter while connected', async () => {
    const page = loadPage();
    page.connect();
    page.fire('online');
    page.fire('visibilitychange');
    await page.wait(60);
    assert.strictEqual(page.enters(), 0);
    assert.strictEqual(page.server.requests, 0);
});

test('leaves a session that was ended or detached on purpose', async () => {
    for (const line of ['[exited]', '[detached (from session claude)]']) {
        const page = droppedPage(['prompt', line, '']);
        await page.wait(60);
        assert.strictEqual(page.enters(), 0);
        assert.strictEqual(page.server.requests, 1);
    }
});

test('a hidden tab waits until it is shown', async () => {
    const page = droppedPage();
    page.win.document.hidden = true;
    await page.wait(60);
    assert.strictEqual(page.server.requests, 0);
    page.win.document.hidden = false;
    page.fire('visibilitychange');
    await settle();
    assert.strictEqual(page.enters(), 1);
});

test('drops the old connection after sleep, but not in a background tab', () => {
    const page = loadPage();
    page.connect();
    page.sleep(61);
    page.tick();
    assert.ok(!page.sockets[0].closed);
    page.sleep(3600);
    page.tick();
    assert.ok(page.sockets[0].closed);
    assert.strictEqual(page.sockets[0].told, 1006);
});
