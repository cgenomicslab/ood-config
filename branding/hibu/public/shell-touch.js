// HIBU: on-screen keyboard for the portal's terminal on phones and tablets.
// The terminal library (hterm) cancels every touch to do its own scrolling and takes its input
// from an element phones do not open a keyboard for. Here, on touch screens only, a tap on the
// terminal (or on the keyboard key in the row at the bottom) puts the focus in a text field of our own,
// which the phone does open a keyboard for; what is typed there is passed on to the terminal.
// A row of keys at the bottom gives Esc, Tab, Ctrl-C, the arrows, Enter, and a panel for copy and paste. The page is kept as
// tall as the part of the screen the keyboard leaves free.
// Loaded by Open OnDemand's terminal page through one line that apply-portal-config.sh adds to it.
(function () {
  if (typeof OodShell === 'undefined' || !('ontouchstart' in window)) { return; }
  var KEYS = { Enter: '\r', Tab: '\t', Escape: '\x1b', ArrowUp: '\x1b[A', ArrowDown: '\x1b[B',
               ArrowRight: '\x1b[C', ArrowLeft: '\x1b[D' };
  var ROW = 44;               // height of the row of keys, in pixels
  var PHONE_TEXT = 12;        // text size on a phone, in pixels (the terminal's own is 15)
  var REST = ' ';             // kept in the field, so that Backspace always has something to delete
  var run = OodShell.prototype.runTerminal;

  OodShell.prototype.runTerminal = function () {
    // On a phone the terminal's usual text size gives about 42 columns, and the agent tools wrap
    // their lines. Smaller text gives about 52. Set for every colour theme, before the terminal
    // reads its settings.
    if (window.innerWidth < 600 && typeof hterm !== 'undefined' && hterm.defaultStorage) {
      Object.keys(window.themes || {}).concat([this.profile, 'default']).forEach(function (name) {
        hterm.defaultStorage.setItem('/hterm/profiles/' + name + '/font-size', PHONE_TEXT);
      });
    }
    run.call(this);
    var shell = this, port = this.term && this.term.scrollPort_, start = null;
    if (!port) { return; }
    var send = function (s) { if (s && shell.socket && shell.socket.readyState === 1) { shell.onVTKeystroke(s); } };

    var field = document.createElement('textarea');
    field.setAttribute('aria-label', 'Terminal input');
    ['autocapitalize:none', 'autocorrect:off', 'autocomplete:off', 'spellcheck:false'].forEach(function (a) {
      field.setAttribute(a.split(':')[0], a.split(':')[1]);
    });
    // 16px: below that, iPhones zoom the page when the field takes the focus.
    field.style.cssText = 'position:fixed;top:0;left:0;width:1px;height:1px;padding:0;border:0;' +
                          'opacity:0;font-size:16px;resize:none;pointer-events:none;';
    var seen = REST, composing = false;
    var rest = function () { field.value = REST; seen = REST; };
    rest();
    document.body.appendChild(field);

    // What changed in the field since last time goes to the terminal: deletions as Backspace,
    // then the new characters. Phones often report no usable key, only the changed text.
    var pass = function () {
      var now = field.value, same = 0;
      while (same < seen.length && same < now.length && seen[same] === now[same]) { same++; }
      send(new Array(seen.length - same + 1).join('\x7f') + now.slice(same).replace(/\n/g, '\r'));
      seen = now;
      if (!composing && (now.length < 1 || now.length > 40 || /\n$/.test(now))) { rest(); }
    };
    field.addEventListener('input', pass);
    field.addEventListener('compositionstart', function () { composing = true; });
    field.addEventListener('compositionend', function () { composing = false; pass(); });
    // A real keyboard attached to the phone or tablet: the keys that are not text.
    field.addEventListener('keydown', function (e) {
      var out = null;
      if (e.ctrlKey && !e.altKey && !e.metaKey && /^[a-zA-Z]$/.test(e.key || '')) {
        out = String.fromCharCode(e.key.toUpperCase().charCodeAt(0) - 64);
      } else if (!composing && Object.prototype.hasOwnProperty.call(KEYS, e.key)) {
        out = KEYS[e.key];
      }
      if (out !== null) { e.preventDefault(); send(out); rest(); }
    });

    var open = function () { field.focus({ preventScroll: true }); };
    port.onTouch = function (e) {
      var t = e.changedTouches && e.changedTouches[0];
      if (!t) { return; }
      if (e.type === 'touchstart') {
        start = e.touches.length === 1 ? { x: t.clientX, y: t.clientY } : null;
      } else if (e.type === 'touchend' && start) {
        if (Math.abs(t.clientX - start.x) < 10 && Math.abs(t.clientY - start.y) < 10) { open(); }
        start = null;
      } else if (e.type === 'touchcancel') {
        start = null;
      }
    };

    // Copy and paste. The terminal cancels touches, so text in it cannot be selected, and our hidden
    // field cannot be long-pressed. This panel has two ordinary text boxes where the phone's own
    // copy and paste work: one to paste into and send, one with the terminal's last lines to copy from.
    var clip = function () {
      var old = document.getElementById('hibu-clip');
      if (old) { old.remove(); return; }
      var panel = document.createElement('div');
      panel.id = 'hibu-clip';
      panel.style.cssText = 'position:fixed;top:0;left:0;width:100%;z-index:20;display:flex;flex-direction:column;' +
                            'box-sizing:border-box;padding:8px;background:#222;color:#eee;font:14px sans-serif;';
      panel.style.height = (window.visualViewport ? window.visualViewport.height : window.innerHeight) + 'px';
      var box = function (rows, readonly) {
        var t = document.createElement('textarea');
        t.rows = rows; t.readOnly = !!readonly;
        ['autocapitalize:none', 'autocorrect:off', 'spellcheck:false'].forEach(function (a) {
          t.setAttribute(a.split(':')[0], a.split(':')[1]);
        });
        t.style.cssText = 'width:100%;box-sizing:border-box;margin:4px 0 8px;padding:6px;border:1px solid #666;' +
                          'border-radius:6px;background:#111;color:#eee;font:16px monospace;';
        return t;
      };
      var label = function (text) { var l = document.createElement('div'); l.textContent = text; return l; };
      var button = function (text, act) {
        var b = document.createElement('button');
        b.type = 'button'; b.textContent = text;
        b.style.cssText = 'margin:0 8px 8px 0;padding:8px 16px;border:1px solid #666;border-radius:6px;' +
                          'background:#444;color:#fff;font-size:16px;';
        b.addEventListener('click', act);
        return b;
      };
      var into = box(3), from = box(6, true), buttons = document.createElement('div');
      into.setAttribute('aria-label', 'Text to paste into the terminal');
      from.setAttribute('aria-label', 'Text of the terminal');
      from.style.flex = '1 1 0'; from.style.minHeight = '0'; from.style.whiteSpace = 'pre'; from.style.fontSize = '12px';
      try {
        var term = shell.term, rows = term.getRowCount();
        from.value = term.getRowsText(Math.max(0, rows - 300), rows).replace(/[ \t]+$/gm, '').replace(/\n+$/, '');
      } catch (e) { from.value = ''; }
      buttons.appendChild(button('Send to terminal', function () {
        send(into.value.replace(/\r?\n/g, '\r')); panel.remove();
      }));
      buttons.appendChild(button('Close', function () { panel.remove(); }));
      panel.appendChild(label('Paste here, then Send. A line break is sent as Enter.'));
      panel.appendChild(into); panel.appendChild(buttons);
      panel.appendChild(label('To copy: select in the last lines of the terminal, below.'));
      panel.appendChild(from);
      document.body.appendChild(panel);
      from.scrollTop = from.scrollHeight;
    };

    // A row of keys along the bottom, above the phone's keyboard when that is open: the keys a
    // phone keyboard lacks and the agent tools need (menus, interrupting), and one that opens
    // the keyboard, in case the tap is not enough on some phone.
    var row = document.createElement('div');
    row.id = 'hibu-keys';
    row.style.cssText = 'position:fixed;left:0;width:100%;height:' + ROW + 'px;z-index:10;display:flex;' +
                        'background:#2b2b2b;box-sizing:border-box;padding:3px 2px;touch-action:manipulation;';
    [['\u2328', null, 'Keyboard'], ['Esc', '\x1b', 'Escape'], ['Tab', '\t', 'Tab'], ['^C', '\x03', 'Control C'],
     ['\u2190', '\x1b[D', 'Left'], ['\u2193', '\x1b[B', 'Down'], ['\u2191', '\x1b[A', 'Up'],
     ['\u2192', '\x1b[C', 'Right'], ['\u23ce', '\r', 'Enter'], ['Clip', clip, 'Copy and paste']].forEach(function (k) {
      var key = document.createElement('button');
      key.type = 'button';
      key.textContent = k[0];
      key.setAttribute('aria-label', k[2]);
      key.style.cssText = 'flex:1 1 0;min-width:0;margin:0 2px;padding:0;border:1px solid #666;border-radius:6px;' +
                          'background:#444;color:#fff;font-size:15px;line-height:1;';
      if (k[1] === null || typeof k[1] === 'function') {
        key.addEventListener('click', k[1] || open);
      } else {
        // On touch down, and without taking the focus, so that an open keyboard stays open.
        var press = function (e) { e.preventDefault(); send(k[1]); };
        key.addEventListener('touchstart', press, { passive: false });
        key.addEventListener('mousedown', press);
      }
      row.appendChild(key);
    });
    document.body.appendChild(row);
    fit();
  };

  // The terminal takes the part of the screen that the keyboard and the row of keys leave free.
  var view = window.visualViewport;
  var fit = function () {
    var box = document.getElementById('terminal'), row = document.getElementById('hibu-keys');
    var height = view ? view.height : window.innerHeight;
    if (box) { box.style.height = (height - (row ? ROW : 0)) + 'px'; }
    if (row) { row.style.top = (height - ROW) + 'px'; }
    if (view) { window.scrollTo(0, 0); }
  };
  if (view) {
    view.addEventListener('resize', fit);
    view.addEventListener('scroll', fit);
  } else {
    window.addEventListener('resize', fit);
  }
})();
