import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:home_canvas/l10n/l10n.dart';

import 'android_installer.dart';
import 'android_library.dart';
import 'android_session.dart';

/// The page apps are put on the panel from, for a phone or a computer at
/// home, signed in to the editor.
///
///     GET  /addon/android_apps/                 the page
///     GET  /addon/android_apps/state.json       what it shows, as JSON
///     GET  /addon/android_apps/icon/<package>   an app's icon
///     POST /addon/android_apps/apk              an APK, as the body
///     POST /addon/android_apps/fdroid           gets F-Droid
///     POST /addon/android_apps/remove/<package>
class AndroidPages {
  AndroidPages(this.installer);

  final AndroidInstaller installer;
  AndroidLibrary get library => installer.library;

  /// Where the page is, once the app has started this add-on; null while
  /// the editor is switched off.
  static String? Function() address = () => null;

  Future<bool> answer(HttpRequest request, String rest) async {
    if (rest.isEmpty) {
      request.response.headers
        ..set('Content-Security-Policy', "frame-ancestors 'none'")
        ..set('X-Content-Type-Options', 'nosniff');
      await _send(request, ContentType.html, utf8.encode(page()));
      return true;
    }
    if (rest == 'state.json') {
      await library.refresh();
      await _send(request, ContentType.json, utf8.encode(jsonEncode(state())));
      return true;
    }
    if (rest.startsWith('icon/')) {
      // Only an app in the list, so never a path of the asker's own.
      final icon = library.find(rest.substring(5))?.icon;
      if (icon == null) return false;
      request.response.headers.set('X-Content-Type-Options', 'nosniff');
      await _send(
        request,
        ContentType('image', 'png'),
        await icon.readAsBytes(),
      );
      return true;
    }
    return false;
  }

  Future<bool> change(HttpRequest request, String rest) async {
    if (rest == 'apk') {
      if (installer.busy) return _status(request, HttpStatus.conflict);
      if (request.contentLength > AndroidInstaller.limit) {
        return _status(request, HttpStatus.requestEntityTooLarge);
      }
      final got = await installer.receive(request);
      unawaited(got.finished);
      return _status(
        request,
        got.taken ? HttpStatus.accepted : HttpStatus.badRequest,
      );
    }
    final package = rest.startsWith('remove/') ? rest.substring(7) : null;
    if (rest != 'fdroid' && (package == null || !library.has(package))) {
      return false;
    }
    if (installer.busy) return _status(request, HttpStatus.conflict);
    unawaited(
      package == null ? installer.getFDroid() : installer.remove(package),
    );
    return _status(request, HttpStatus.accepted);
  }

  static Future<bool> _status(HttpRequest request, int code) async {
    request.response.statusCode = code;
    await request.response.close();
    return true;
  }

  static Future<void> _send(
    HttpRequest request,
    ContentType type,
    List<int> bytes,
  ) async {
    request.response
      ..headers.contentType = type
      ..headers.contentLength = bytes.length;
    if (request.method != 'HEAD') request.response.add(bytes);
    await request.response.close();
  }

  Map<String, Object?> state() => {
    'ready': switch (installer.session.state) {
      AndroidState.missing || AndroidState.notSetUp => false,
      _ => true,
    },
    'busy': installer.busy,
    'doing': installer.doing,
    'problem': installer.problem,
    'done': installer.done,
    'fdroid': library.has(FDroid.package),
    'apps': [
      for (final a in library.apps)
        {'name': a.name, 'package': a.package, 'icon': a.icon != null},
    ],
  };

  static String _e(String s) => const HtmlEscape().convert(s);

  String page() {
    // Inside a script: "</" would end it.
    final words = jsonEncode({
      'none': tr('widget.android_apps.pageNone', 'No apps installed yet.'),
      'remove': tr('widget.android_apps.pageRemove', 'Remove'),
      'sure': tr('widget.android_apps.pageSure', 'Remove it and all it kept?'),
      'sending': tr('widget.android_apps.pageSending', 'Sending… {n}%'),
      'lost': tr(
        'widget.android_apps.pageLost',
        'Can’t reach the panel; trying again…',
      ),
      'failed': tr(
        'widget.android_apps.didNotArrive',
        'The app didn’t arrive whole. Try sending it again.',
      ),
      'notReady': tr(
        'widget.android_apps.pageNotReady',
        'Waydroid isn’t set up on this panel yet. Android apps need it.',
      ),
    }).replaceAll('</', r'<\/');
    final title = tr('widget.android_apps.name', 'Android apps');
    return '''
<!DOCTYPE html>
<html lang="${_e(L10n.instance.code)}">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta name="robots" content="noindex">
<title>${_e(tr('web.common.tabTitle', 'HomeCanvas: {page}', {'page': title}))}</title>
<style>
:root { color-scheme: light dark; --muted: #5d6168; --accent: #245fc9; --on: #fff; --line: #8884; --card: #8881; --bad: #b3261e; --good: #1f7a3d; }
@media (prefers-color-scheme: dark) { :root { --muted: #a9adb5; --accent: #8ab0ff; --on: #10131a; --bad: #ff9d94; --good: #7fd69a; } }
* { box-sizing: border-box; }
body { font: 17px/1.5 system-ui, sans-serif; max-width: 44rem; margin: 0 auto; padding: 1.2rem; }
h1 { font-size: 1.6rem; margin: .2rem 0 .8rem; }
h2 { font-size: 1.15rem; margin: 0 0 .3rem; }
section { border: 1px solid var(--line); border-radius: 14px; background: var(--card); padding: 1rem 1.1rem 1.1rem; margin: 0 0 1rem; }
p { margin: .2rem 0 .8rem; }
.muted { color: var(--muted); font-size: .95rem; }
a { color: var(--accent); }
button, .pick { font: inherit; font-weight: 600; min-height: 2.75rem; padding: 0 1.1rem; border-radius: 10px; border: 1px solid transparent; background: var(--accent); color: var(--on); cursor: pointer; display: inline-flex; align-items: center; }
button:disabled, .off .pick { opacity: .5; cursor: default; }
button.quiet { background: none; color: inherit; border-color: var(--line); font-weight: 500; }
button.sure { background: var(--bad); color: var(--on); }
.pick:focus-within { outline: 3px solid var(--accent); outline-offset: 2px; }
.pick input { position: absolute; opacity: 0; width: 1px; height: 1px; }
.over { outline: 3px dashed var(--accent); outline-offset: -6px; }
#say { min-height: 1.6rem; margin: 0 0 1rem; font-weight: 600; }
#say.bad { color: var(--bad); } #say.good { color: var(--good); }
progress { width: 100%; height: .5rem; accent-color: var(--accent); }
ul { list-style: none; margin: .3rem 0 0; padding: 0; }
li { display: flex; align-items: center; gap: .8rem; padding: .55rem 0; border-top: 1px solid var(--line); }
li:first-child { border-top: 0; }
li img, li i { width: 2.6rem; height: 2.6rem; border-radius: 9px; flex: none; background: var(--line); }
li div { flex: 1; min-width: 0; overflow-wrap: anywhere; line-height: 1.3; }
li small { color: var(--muted); display: block; }
/* On a phone the question goes under the app's name, not over it. */
@media (max-width: 34rem) { li:has(.sure) { flex-wrap: wrap; } li:has(.sure) div { flex-basis: 60%; } button.sure { width: 100%; justify-content: center; } }
[hidden] { display: none !important; }
</style>
</head>
<body>
<h1>${_e(title)}</h1>
<p id="say" role="status" aria-live="polite"></p>
<progress id="bar" max="100" value="0" hidden></progress>
<section id="shop">
<h2>${_e(tr('widget.android_apps.pageShop', 'From F-Droid'))}</h2>
<p class="muted">${_e(tr('widget.android_apps.pageShopHelp', 'A shop of free and open-source apps, with no account and no ads of its own. It opens on the panel like any other app, and keeps what you get from it up to date.'))}</p>
<button id="fdroid">${_e(tr('widget.android_apps.getFDroid', 'Get F-Droid'))}</button>
<p id="have" class="muted" hidden>${_e(tr('widget.android_apps.pageHave', 'F-Droid is on the panel: touch it on the Android apps tile. The first time you get an app, Android asks whether F-Droid may install apps. Allow it, then go back.'))}</p>
</section>
<section id="send">
<h2>${_e(tr('widget.android_apps.pageSend', 'From a file'))}</h2>
<p class="muted">${_e(tr('widget.android_apps.pageSendHelp', 'Send an APK from this device, or drop one here. Only install apps from somewhere you trust: nobody has checked it for you.'))}</p>
<label class="pick">${_e(tr('widget.android_apps.pagePick', 'Choose an APK'))}<input id="file" type="file" accept=".apk,application/vnd.android.package-archive"></label>
</section>
<section>
<h2>${_e(tr('widget.android_apps.pageInstalled', 'On the panel'))}</h2>
<ul id="apps"></ul>
</section>
<script>
const W = $words;
const \$ = id => document.getElementById(id);
const say = (text, how) => { if (\$('say').textContent !== text) \$('say').textContent = text; \$('say').className = how || ''; };
let sending = false, busy = false, asked = null, shown = '';
function controls() {
  const off = sending || busy;
  \$('fdroid').disabled = off; \$('file').disabled = off; \$('send').classList.toggle('off', off);
  for (const b of document.querySelectorAll('#apps button')) b.disabled = off;
}
async function post(path) {
  busy = true; controls();
  try { const r = await fetch(path, {method: 'POST'}); if (r.status === 401) return location.reload(); } catch (_) {}
  tick();
}
function row(a) {
  const li = document.createElement('li');
  const pic = document.createElement(a.icon ? 'img' : 'i');
  if (a.icon) { pic.src = 'icon/' + a.package; pic.alt = ''; }
  const text = document.createElement('div'); text.textContent = a.name;
  const small = document.createElement('small'); small.textContent = a.package; text.append(small);
  const b = document.createElement('button'); b.className = 'quiet'; b.textContent = W.remove; b.setAttribute('aria-label', W.remove + ': ' + a.name);
  b.onclick = () => {
    if (asked === b) { asked = null; return post('remove/' + a.package); }
    asked = b; b.className = 'sure'; b.textContent = W.sure; b.setAttribute('aria-label', W.sure + ' ' + a.name);
    setTimeout(() => { if (asked === b) asked = null; b.className = 'quiet'; b.textContent = W.remove; b.setAttribute('aria-label', W.remove + ': ' + a.name); }, 5000);
  };
  li.append(pic, text, b);
  return li;
}
async function tick() {
  let d;
  try {
    const r = await fetch('state.json', {cache: 'no-store'});
    // Signed out since the page was opened: the panel asks it to sign in.
    if (r.status === 401) return location.reload();
    d = await r.json();
  } catch (_) { if (!sending) say(W.lost, 'bad'); return; }
  busy = d.busy || !d.ready;
  if (!sending) {
    if (!d.ready) say(W.notReady, 'bad');
    else if (d.busy) say(d.doing || '');
    else if (d.problem) say(d.problem, 'bad');
    else say(d.done || '', 'good');
    \$('bar').hidden = !d.busy; if (d.busy) \$('bar').removeAttribute('value');
  }
  \$('fdroid').hidden = d.fdroid; \$('have').hidden = !d.fdroid;
  const now = JSON.stringify(d.apps);
  if (now !== shown) {
    shown = now; asked = null;
    \$('apps').replaceChildren(...d.apps.map(row));
    if (!d.apps.length) { const li = document.createElement('li'); li.className = 'muted'; li.textContent = W.none; \$('apps').append(li); }
  }
  controls();
}
function send(file) {
  if (!file || sending || busy) return;
  sending = true; controls();
  const x = new XMLHttpRequest();
  x.open('POST', 'apk');
  x.setRequestHeader('Content-Type', 'application/octet-stream');
  \$('bar').hidden = false; \$('bar').value = 0;
  say(W.sending.replace('{n}', 0));
  x.upload.onprogress = e => { if (e.lengthComputable) { const n = Math.round(e.loaded / e.total * 100); \$('bar').value = n; say(W.sending.replace('{n}', n)); } };
  x.onloadend = () => {
    sending = false; \$('file').value = '';
    if (x.status === 401) return location.reload();
    if (x.status === 0) { \$('bar').hidden = true; say(W.failed, 'bad'); return controls(); }
    tick();
  };
  x.send(file);
}
\$('fdroid').onclick = () => post('fdroid');
\$('file').onchange = e => send(e.target.files[0]);
addEventListener('dragover', e => { e.preventDefault(); \$('send').classList.add('over'); });
addEventListener('dragleave', e => { if (!e.relatedTarget) \$('send').classList.remove('over'); });
addEventListener('drop', e => { e.preventDefault(); \$('send').classList.remove('over'); send(e.dataTransfer.files[0]); });
tick(); setInterval(tick, 1500);
</script>
</body>
</html>
''';
  }
}
