// Browser-side additions to ttyd's own page. build-ttyd-index.sh injects
// this file as the one <script> added to ttyd 1.7.7's built-in index.html
// at image build time, and run.sh serves the result with `ttyd --index`.
// Nothing else in ttyd's page is changed: keep it that way, and keep this
// file small and dependency-free.
//
// OSC 52 (#125): tmux's drag-copy binding and Claude Code's own copy both
// send the text out as an OSC 52 escape sequence, but ttyd registers no
// handler for it, so xterm.js dropped the sequence and nothing reached the
// browser clipboard. This registers one on ttyd's xterm.js instance
// (window.term). Clipboard READ requests (`52;c;?`) are refused: answering
// them would let any process that can write to the terminal read the
// user's clipboard.
//
// Shift+Enter: xterm.js sends a plain carriage return for it, so Claude
// Code submits the prompt. Claude's /terminal-setup can't fix that here (it
// only knows desktop terminal apps), so send backslash + return instead,
// which Claude Code reads as "insert a newline" (and bash as a line
// continuation).
//
// Key bar: touch keyboards have no Ctrl, Esc, Tab or arrow keys, so touch
// devices get a row of them below the terminal, plus Paste for login codes.
// While Claude shows its login URL, a tappable link to it appears on top: the
// URL wraps over several lines, and xterm.js links need a mouse.
//
// Reconnect: ttyd tries once when the connection drops, usually too early
// after sleep or during a restart, and then waits for Enter. This presses it
// as soon as the add-on answers again.
//
// The decoder, key filter and key sequences are pure and exported for the
// Node tests in tests/.
(function (root) {
    'use strict';

    // Cap on one clipboard write, in base64 characters (~750 KB of text)
    var OSC52_MAX = 1000000;

    // Strict base64: a multiple of 4, padding only where the length needs it.
    // This regex is the only validation. Node's Buffer (used by the tests)
    // silently truncates malformed input while the browser's atob throws, so
    // anything looser would let the tests accept input the browser rejects.
    var BASE64 = /^(?:[A-Za-z0-9+/]{4})*(?:[A-Za-z0-9+/]{2}==|[A-Za-z0-9+/]{3}=)?$/;

    function b64ToBytes(b64) {
        if (typeof Buffer !== 'undefined') return Uint8Array.from(Buffer.from(b64, 'base64'));
        return Uint8Array.from(atob(b64), function (c) { return c.charCodeAt(0); });
    }

    // Pasted back into the terminal, control characters could end the paste
    // early and run a command. Only tabs and line breaks belong in a copy.
    function cleanText(text) {
        return text.replace(/\r\n?/g, '\n').replace(/[\x00-\x08\x0b-\x1f\x7f-\x9f]/g, '');
    }

    // Decode an OSC 52 payload, `<selection>;<base64 | '?'>`. Returns
    // { kind: 'write', text } | { kind: 'read' } | { kind: 'oversize' } |
    // { kind: 'invalid' }. Invalid UTF-8 decodes lossily to U+FFFD.
    function decodeOsc52(data) {
        if (typeof data !== 'string') return { kind: 'invalid' };
        var i = data.indexOf(';');
        if (i === -1) return { kind: 'invalid' };

        var payload = data.slice(i + 1);
        if (payload === '?') return { kind: 'read' };
        if (payload.length > OSC52_MAX) return { kind: 'oversize' };
        if (!BASE64.test(payload)) return { kind: 'invalid' };

        try {
            return { kind: 'write', text: cleanText(new TextDecoder().decode(b64ToBytes(payload))) };
        } catch (e) {
            return { kind: 'invalid' };
        }
    }

    // Shift+Enter alone (no Ctrl/Alt/Meta). Every event of that chord is
    // claimed so xterm.js never also sends its own CR; only keydown inputs.
    function isShiftEnter(event) {
        return event.key === 'Enter' && event.shiftKey &&
            !event.ctrlKey && !event.altKey && !event.metaKey;
    }

    var SHIFT_ENTER_INPUT = '\\\r';

    // Control character for one typed character, or null if it has none
    function ctrlChar(ch) {
        if (ch === ' ') return '\x00';
        if (ch === '?') return '\x7f';
        return /^[@-_a-z]$/.test(ch) ? String.fromCharCode(ch.toUpperCase().charCodeAt(0) & 31) : null;
    }

    // `app` is the terminal's application cursor mode, which tmux switches on
    function arrowInput(letter, ctrl, app) {
        if (ctrl) return '\x1b[1;5' + letter;
        return (app ? '\x1bO' : '\x1b[') + letter;
    }

    var LOGIN_URL = /https:\/\/(?:claude\.(?:ai|com)|platform\.claude\.com|console\.anthropic\.com)\/[\w.~:\/?#@!$&()*+,;=%-]*$/;
    var URL_PART = /^[\w.~:\/?#@!$&()*+,;=%-]+$/;

    // The last complete login URL in the screen's lines, or null. Claude Code
    // breaks it across lines; the first line that is not all URL ends it.
    function findLoginUrl(lines) {
        var found = null;
        var url = '';
        lines.forEach(function (line) {
            var text = line.replace(/[\u2502|]/g, ' ').trim();
            if (url && URL_PART.test(text) && !LOGIN_URL.test(text)) {
                url += text;
                return;
            }
            if (/\/oauth\/authorize\?/.test(url)) found = url;
            var start = LOGIN_URL.exec(text);
            url = start ? start[0] : '';
        });
        return found;
    }

    var api = {
        decodeOsc52: decodeOsc52,
        isShiftEnter: isShiftEnter,
        SHIFT_ENTER_INPUT: SHIFT_ENTER_INPUT,
        ctrlChar: ctrlChar,
        arrowInput: arrowInput,
        findLoginUrl: findLoginUrl
    };
    if (typeof module !== 'undefined' && module.exports) {
        module.exports = api;
        return;
    }

    // --- Browser only below ---

    var win = root;
    var doc = win.document;

    // Fallback for when the async Clipboard API is missing (plain-HTTP Home
    // Assistant: not a secure context) or refuses. execCommand('copy') fires
    // a copy event; answering it here, ahead of xterm.js's own handler,
    // puts our text on the clipboard without moving focus out of the
    // terminal. Browsers only allow it shortly after a user gesture, which
    // the mouse release or keypress behind a copy usually is.
    function copyWithExecCommand(text) {
        var done = false;
        function onCopy(event) {
            event.clipboardData.setData('text/plain', text);
            event.preventDefault();
            event.stopImmediatePropagation();
            done = true;
        }
        doc.addEventListener('copy', onCopy, true);
        try {
            doc.execCommand('copy');
        } catch (e) {
            // Treated as not copied
        }
        doc.removeEventListener('copy', onCopy, true);
        return done;
    }

    function writeClipboard(text) {
        var clipboard = win.navigator.clipboard;
        if (win.isSecureContext && clipboard && typeof clipboard.writeText === 'function') {
            return clipboard.writeText(text).then(
                function () { return true; },
                function () { return copyWithExecCommand(text); }
            );
        }
        return Promise.resolve(copyWithExecCommand(text));
    }

    // One small message in the corner, replacing tmux's old "Not copied"
    // status-line hint now that the page knows whether a copy landed
    var toast = null;
    var toastTimer = 0;
    var toastTap = null;
    function hideToast() {
        toast.style.opacity = '0';
        toast.style.pointerEvents = 'none';
    }

    function notify(message, ok, onTap) {
        if (!toast) {
            toast = doc.createElement('div');
            toast.setAttribute('role', 'status');
            toast.style.cssText = 'position:fixed;right:12px;z-index:10;' +
                'bottom:calc(var(--key-bar-inset, 0px) + 12px);' +
                'padding:6px 10px;border-radius:4px;font:13px sans-serif;' +
                'background:#1a1b26;transition:opacity .3s;';
            // Keeps focus in the terminal, so the keyboard stays as it is
            toast.addEventListener('mousedown', function (event) { event.preventDefault(); });
            toast.addEventListener('click', function () { if (toastTap) toastTap(); });
            doc.body.appendChild(toast);
            // A tap anywhere else dismisses it
            doc.addEventListener('pointerdown', function (event) {
                if (event.target !== toast) hideToast();
            }, true);
        }
        toast.textContent = message;
        toast.style.color = ok ? '#c0caf5' : '#e0af68';
        toast.style.border = '1px solid ' + (ok ? '#414868' : '#d97757');
        toast.style.opacity = '1';
        toastTap = onTap || null;
        toast.style.pointerEvents = onTap ? 'auto' : 'none';
        toast.style.cursor = onTap ? 'pointer' : '';
        win.clearTimeout(toastTimer);
        toastTimer = win.setTimeout(hideToast, ok ? 1500 : 5000);
    }

    // Safari, among others, only allows a copy right after a tap or click, and
    // the text comes back from the add-on too late for that. So offer a tap.
    function copy(text, offerTap) {
        writeClipboard(text).then(function (ok) {
            if (ok) notify('Copied to clipboard', true);
            else if (offerTap) notify('Tap here to copy', false, function () { copy(text, false); });
            else notify('The browser blocked the copy. Hold Shift (Option on Mac) while dragging instead.', false);
        });
    }

    function onOsc52(data) {
        var result = decodeOsc52(data);
        if (result.kind === 'write' && result.text) {
            copy(result.text, true);
        }
        // Everything else (read requests, empty or invalid payloads) is
        // swallowed: nothing reaches the clipboard and nothing is answered.
        return true;
    }

    // --- Key bar (touch devices only) ---

    var BAR_HEIGHT = 44;
    var KEYS = [
        { label: 'Esc', name: 'Escape', data: '\x1b' },
        { label: 'Tab', name: 'Tab', data: '\t' },
        { label: 'Ctrl', name: 'Control', ctrl: true },
        { label: '\u2190', name: 'Left', arrow: 'D' },
        { label: '\u2191', name: 'Up', arrow: 'A' },
        { label: '\u2193', name: 'Down', arrow: 'B' },
        { label: '\u2192', name: 'Right', arrow: 'C' },
        { label: 'Paste', name: 'Paste', paste: true }
    ];

    var bar = null;
    var ctrlButton = null;
    var ctrlArmed = false;

    function armCtrl(on) {
        ctrlArmed = on;
        ctrlButton.setAttribute('aria-pressed', String(on));
        ctrlButton.style.background = on ? '#d97757' : '#24283b';
        ctrlButton.style.color = on ? '#1a1b26' : '#c0caf5';
    }

    function sendPaste(text) {
        if (text) win.term.paste(text);
    }

    function pasteBlocked() {
        notify('The browser did not allow the paste.', false);
    }

    // For plain HTTP, where the async Clipboard API is missing. Safari allows
    // this on a tap; the paste event it fires carries the text.
    function pasteWithExecCommand() {
        var done = false;
        function onPaste(event) {
            event.preventDefault();
            event.stopImmediatePropagation();
            done = true;
            sendPaste(event.clipboardData.getData('text/plain'));
        }
        doc.addEventListener('paste', onPaste, true);
        try {
            doc.execCommand('paste');
        } catch (e) {
            // Treated as not pasted
        }
        doc.removeEventListener('paste', onPaste, true);
        if (!done) pasteBlocked();
    }

    function pasteClipboard() {
        var clipboard = win.navigator.clipboard;
        if (win.isSecureContext && clipboard && typeof clipboard.readText === 'function') {
            clipboard.readText().then(sendPaste, pasteBlocked);
        } else {
            pasteWithExecCommand();
        }
    }

    function pressKey(key) {
        if (key.ctrl) {
            armCtrl(!ctrlArmed);
            return;
        }
        var ctrl = ctrlArmed;
        armCtrl(false);
        if (key.paste) {
            pasteClipboard();
            return;
        }
        var app = win.term.modes.applicationCursorKeysMode;
        win.term.input(key.arrow ? arrowInput(key.arrow, ctrl, app) : key.data, true);
    }

    // Touch keyboards often report no usable key in keydown, so the armed
    // Ctrl is applied where xterm.js hands typed text on (not public API).
    function hookCtrl(term) {
        var core = term._core && term._core.coreService;
        if (!core || typeof core.triggerDataEvent !== 'function') {
            ctrlButton.style.display = 'none';
            return;
        }
        var send = core.triggerDataEvent;
        core.triggerDataEvent = function (data, wasUserInput) {
            if (ctrlArmed && data.length === 1) {
                armCtrl(false);
                data = ctrlChar(data) || data;
            }
            return send.call(core, data, wasUserInput);
        };
    }

    // The part of this page that is on screen. iOS lays its keyboard over the
    // page, and only the top window (Home Assistant, around the ingress
    // iframe) reliably knows how much is left.
    function visibleArea() {
        var view = win.visualViewport;
        var offset = 0;
        try {
            if (win.frameElement) {
                view = win.parent.visualViewport;
                offset = win.frameElement.getBoundingClientRect().top;
            }
        } catch (e) {
            // Embedded by another origin: use our own viewport
        }
        if (!view) return { top: 0, bottom: win.innerHeight };
        return {
            top: Math.max(0, view.offsetTop - offset),
            bottom: Math.min(win.innerHeight, view.offsetTop + view.height - offset)
        };
    }

    var loginLink = null;
    function updateLoginLink() {
        var buffer = win.term.buffer.active;
        var lines = [];
        for (var i = 0; i < win.term.rows; i++) {
            var line = buffer.getLine(buffer.viewportY + i);
            lines.push(line ? line.translateToString(true) : '');
        }
        var url = findLoginUrl(lines);
        if (url && loginLink.href !== url) loginLink.href = url;
        loginLink.style.display = url ? 'block' : 'none';
    }

    function addLoginLink() {
        loginLink = doc.createElement('a');
        loginLink.textContent = 'Open login page';
        loginLink.target = '_blank';
        loginLink.rel = 'noopener noreferrer';
        loginLink.style.cssText = 'position:fixed;left:4px;right:4px;z-index:9;display:none;' +
            'padding:12px;border-radius:4px;font:bold 15px sans-serif;text-align:center;' +
            'text-decoration:none;background:#d97757;color:#1a1b26;';
        doc.body.appendChild(loginLink);
    }

    var lastHeight = 0;
    function layout() {
        var area = visibleArea();
        var barTop = Math.max(area.top, area.bottom - BAR_HEIGHT);
        var height = barTop - area.top;
        bar.style.top = barTop + 'px';
        loginLink.style.top = (area.top + 4) + 'px';
        doc.body.style.minHeight = '0';
        doc.body.style.marginTop = area.top + 'px';
        doc.body.style.height = height + 'px';
        doc.documentElement.style.setProperty('--key-bar-inset', (win.innerHeight - barTop) + 'px');
        if (height === lastHeight) return;
        lastHeight = height;
        // ttyd fits the terminal to its container on window resize
        win.dispatchEvent(new win.Event('resize'));
    }

    function watchViewport(target) {
        if (!target.visualViewport) return;
        target.visualViewport.addEventListener('resize', layout);
        target.visualViewport.addEventListener('scroll', layout);
        // Home Assistant's window outlives this page
        win.addEventListener('pagehide', function () {
            target.visualViewport.removeEventListener('resize', layout);
            target.visualViewport.removeEventListener('scroll', layout);
        });
    }

    function addKeyBar() {
        bar = doc.createElement('div');
        bar.setAttribute('role', 'toolbar');
        bar.setAttribute('aria-label', 'Terminal keys');
        bar.style.cssText = 'position:fixed;left:0;right:0;z-index:9;box-sizing:border-box;' +
            'height:' + BAR_HEIGHT + 'px;padding:4px;display:flex;gap:4px;background:#1a1b26;' +
            'touch-action:manipulation;user-select:none;-webkit-user-select:none;';
        KEYS.forEach(function (key) {
            var button = doc.createElement('button');
            button.type = 'button';
            button.textContent = key.label;
            button.setAttribute('aria-label', key.name);
            button.style.cssText = 'flex:1;min-width:0;padding:0;border:1px solid #414868;' +
                'border-radius:4px;font:14px sans-serif;background:#24283b;color:#c0caf5;';
            // Keeps focus in the terminal, so the keyboard stays as it is
            button.addEventListener('mousedown', function (event) { event.preventDefault(); });
            button.addEventListener('click', function () { pressKey(key); });
            if (key.ctrl) ctrlButton = button;
            bar.appendChild(button);
        });
        armCtrl(false);
        doc.body.appendChild(bar);
        addLoginLink();
        win.setInterval(updateLoginLink, 1000);

        watchViewport(win);
        try {
            if (win.parent !== win) watchViewport(win.parent);
        } catch (e) {
            // Embedded by another origin
        }
        win.addEventListener('resize', layout);
        layout();
    }

    function attachKeyBar(term) {
        if (!win.matchMedia || !win.matchMedia('(pointer: coarse)').matches) return;
        if (!bar) addKeyBar();
        hookCtrl(term);
        // iOS zooms in on focus when the text is smaller than 16px
        if (term.textarea) term.textarea.style.fontSize = '16px';
    }

    // --- Reconnect ---

    var RETRY_SECONDS = [1, 2, 5, 10];
    // Background tabs run timers once a minute; a longer gap means sleep
    var SLEEP_MS = 90000;

    var socket = null;
    var disconnected = false;
    var wasDown = false;
    var attempt = 0;
    var retryTimer = 0;
    var lastTick = Date.now();

    // tmux's last words when the session was ended or detached on purpose
    function sessionLeft() {
        var buffer = win.term.buffer.active;
        for (var i = buffer.length - 1; i >= 0; i--) {
            var text = buffer.getLine(i).translateToString(true);
            if (text) return /^\[(exited|detached)\b/.test(text);
        }
        return false;
    }

    function pressEnter() {
        ['keydown', 'keyup'].forEach(function (type) {
            win.term.textarea.dispatchEvent(new win.KeyboardEvent(type, { key: 'Enter', keyCode: 13 }));
        });
    }

    function retry() {
        win.clearTimeout(retryTimer);
        // A hidden tab waits until it is shown
        if (!disconnected || doc.hidden) return;
        var delay = RETRY_SECONDS[Math.min(attempt++, RETRY_SECONDS.length - 1)];
        retryTimer = win.setTimeout(retry, delay * 1000);
        win.fetch('token', { cache: 'no-store' }).then(function (response) {
            if (!response.ok) wasDown = true;
            else if (disconnected && (wasDown || !sessionLeft())) pressEnter();
            else win.clearTimeout(retryTimer);
        }, function () { wasDown = true; });
    }

    function retryNow() {
        attempt = 0;
        retry();
    }

    function onSocket(created) {
        socket = created;
        disconnected = false;
        created.addEventListener('message', function () {
            attempt = 0;
            wasDown = false;
        });
        created.addEventListener('close', function () {
            if (created !== socket) return;
            disconnected = true;
            win.clearTimeout(retryTimer);
            retryTimer = win.setTimeout(retry, RETRY_SECONDS[Math.min(attempt, RETRY_SECONDS.length - 1)] * 1000);
        });
    }

    // After sleep the browser can take minutes to notice a dead connection, or
    // to close it, so ttyd is told right away
    function checkSleep() {
        var now = Date.now();
        var slept = now - lastTick > SLEEP_MS;
        lastTick = now;
        if (!slept || !socket || socket.readyState !== win.WebSocket.OPEN) return;
        socket.close();
        socket.dispatchEvent(new win.CloseEvent('close', { code: 1006 }));
    }

    // ttyd keeps its socket private, but opens it only after this script ran
    win.WebSocket = new Proxy(win.WebSocket, {
        construct: function (Target, args) {
            var created = new Target(args[0], args[1]);
            onSocket(created);
            return created;
        }
    });
    win.addEventListener('online', retryNow);
    doc.addEventListener('visibilitychange', retryNow);
    win.setInterval(checkSleep, 1000);

    // ttyd creates window.term once its page has mounted, and the instance
    // has outlived reconnects so far; checking for a new one stays cheap
    // insurance against that changing.
    var registered = null;
    function attach() {
        var term = win.term;
        if (!term || term === registered || !term.parser) return;
        registered = term;
        term.parser.registerOscHandler(52, onOsc52);
        term.attachCustomKeyEventHandler(function (event) {
            if (!isShiftEnter(event)) return true;
            if (event.type === 'keydown') term.input(SHIFT_ENTER_INPUT, true);
            return false;
        });
        attachKeyBar(term);
    }
    attach();
    win.setInterval(attach, 1000);

    win.ClaudeTerminal = api;
})(typeof self !== 'undefined' ? self : this);
