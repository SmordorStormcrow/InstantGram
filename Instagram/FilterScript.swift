import Foundation

/// JavaScript injected into every Instagram page, before Instagram's own code runs.
/// It only reads and hides things on the page. It never sends requests to Instagram.
enum FilterScript {
    /// The built-in script's version. Raised every time this file changes. A downloaded update
    /// is only used while its number is higher (see ScriptUpdater.swift).
    static let version = 1

    /// Settings handed to the script as window.__keptConfig.
    static func configScript(for tab: AppTab) -> String {
        var config: [String: Any] = [
            "tab": "\(tab)",
            "blockedPrefixes": FilterRules.blockedPrefixes(for: tab),
            "allowedPaths": FilterRules.allowedPaths,
            "hidesBack": tab.hidesBackAtHome,
            "backButtonLabels": FilterRules.backButtonLabels,
            "blockAppPrompts": AppSettings.blockAppPrompts,
            "appPromptPhrases": FilterRules.appPromptPhrases,
            "appPromptButtons": FilterRules.appPromptButtons,
            "dismissWords": FilterRules.dismissWords,
            "hiddenSelectors": FilterRules.hiddenSelectors,
            "suggestionPhrases": FilterRules.suggestionPhrases,
            "hideSuggestions": AppSettings.hideSuggestions,
            "hideSiteTabBar": AppSettings.hideSiteTabBar && tab != .create,
            "feedCap": AppSettings.feedCap,
            "homePath": tab.homePath,
            "followingPath": AppTab.following.homePath,
            "storiesOnly": tab.hidesHomePosts,
            "hideCreate": tab != .create,
            "createButtonLabels": FilterRules.createButtonLabels,
        ]
        // An installed filter update can replace any of these lists (its optional "rules").
        config.merge(ScriptStore.ruleOverrides) { _, updated in updated }
        let data = (try? JSONSerialization.data(withJSONObject: config)) ?? Data("{}".utf8)
        let json = String(data: data, encoding: .utf8) ?? "{}"
        return "window.__keptConfig = \(json);"
    }

    static let source = #"""
(() => {
  if (window.__keptLoaded) return;
  window.__keptLoaded = true;

  const C = window.__keptConfig || {};
  const HIDE = 'data-kept-hidden';
  // Stories page: hide the feed from the very first frame.
  if (C.storiesOnly && location.pathname === '/') document.documentElement.classList.add('kept-stories-home');
  if (C.tab === 'stories' && location.pathname === '/') document.documentElement.classList.add('kept-strip');

  // ---------- helpers ----------
  const post = (type, detail) => {
    try { window.webkit.messageHandlers.kept.postMessage({ type, detail: String(detail || '') }); } catch (_) {}
  };
  const toURL = (u) => { try { return new URL(u, location.href); } catch (_) { return null; } };
  const norm = (p) => (p || '/').replace(/\/+$/, '') || '/';
  const isBlocked = (path) => {
    const p = norm(path);
    const under = (r) => p === r || p.startsWith(r + '/');
    if ((C.allowedPaths || []).some(under)) return false;
    return (C.blockedPrefixes || []).some(under);
  };
  const reelsCode = (path) => {
    const s = norm(path).split('/').filter(Boolean);
    return s.length === 2 && s[0] === 'reels' ? s[1] : null;
  };
  const reelCodeOf = (path) => {
    const s = norm(path).split('/').filter(Boolean);
    return s.length >= 2 && s[0] === 'reel' ? s[1] : null;
  };
  const isRoot = (u) => norm(u.pathname) === '/';
  const isFollowing = (u) => u.searchParams.get('variant') === 'following';
  const isInstagram = (u) => /(^|\.)instagram\.com$/.test(u.hostname);
  const lower = (list) => (list || []).map((s) => String(s).toLowerCase());
  // Where "Home" goes: the Following feed on the Following tab, otherwise this tab's start page.
  const homeTarget = () => (C.tab === 'following' ? C.followingPath : C.homePath);
  // True when Instagram tries to show its (algorithmic) home feed on this tab.
  const wrongHome = (u) => !C.storiesOnly && isRoot(u) && (C.tab !== 'following' || !isFollowing(u));

  // ---------- 0. no back arrow on the tab's start page ----------
  const atHome = () => {
    const u = new URL(location.href);
    const h = new URL(C.homePath || '/', location.origin);
    if (norm(u.pathname) !== norm(h.pathname)) return false;
    const v = h.searchParams.get('variant');
    return !v || u.searchParams.get('variant') === v;
  };
  const updateBack = () => {
    if (!C.hidesBack) return;
    document.documentElement.classList.toggle('kept-at-start', atHome());
  };

  // ---------- 1. in-page navigation guard ----------
  // Instagram is a single-page app: most navigation uses history.pushState and never
  // reaches the native navigation delegate, so it is checked here too.
  const LOOP_KEY = '__keptLastRedirect';
  const safeReplace = (target) => {
    const last = Number(sessionStorage.getItem(LOOP_KEY) || 0);
    if (Date.now() - last < 1500) return;          // never loop
    sessionStorage.setItem(LOOP_KEY, String(Date.now()));
    location.replace(target);
  };

  // The one Reel you opened. Swiping to any other Reel sends you back to it.
  let lockedReel = reelCodeOf(location.pathname);

  for (const fn of ['pushState', 'replaceState']) {
    const orig = history[fn];
    history[fn] = function (...args) {
      const beforeHref = location.href;
      const beforePath = norm(location.pathname);
      const result = orig.apply(this, args);
      const now = new URL(location.href);

      // Stories row: a tapped story opens in Kept's full-screen viewer instead.
      if (C.tab === 'stories' && now.pathname.startsWith('/stories/')) {
        post('openStory', now.href);
        if (fn === 'pushState') setTimeout(() => history.back(), 0);
        else location.replace('/');
        return result;
      }

      // Opening a chat: cover it with the loading circle until its messages are there.
      if (C.tab === 'messages' && now.pathname.startsWith('/direct/t/') && norm(now.pathname) !== beforePath) {
        coverUntil('thread');
      }

      // A Reel opened from a chat or post: show it as a single Reel page.
      const code = reelsCode(now.pathname);
      if (code && !beforePath.startsWith('/reels') && !beforePath.startsWith('/reel/')) {
        safeReplace('/reel/' + code + '/');
        return result;
      }
      // Swiping from the opened Reel to a different one: go back to the opened Reel.
      const rc = reelCodeOf(now.pathname);
      const beforeRc = reelCodeOf(beforePath);
      if (rc && beforeRc && lockedReel && rc !== lockedReel) {
        post('blocked', now.pathname);
        safeReplace('/reel/' + lockedReel + '/');
        return result;
      }
      lockedReel = rc ? (beforeRc ? lockedReel : rc) : null;

      // Blocked page (Explore, Reels feed): go back where you were.
      if (isBlocked(now.pathname)) {
        post('blocked', now.pathname);
        safeReplace(isBlocked(beforePath) ? C.homePath : beforeHref);
        return result;
      }
      // Tapping "Home" opens the algorithmic feed; swap in the chronological one.
      if (fn === 'pushState' && wrongHome(now)) {
        safeReplace(homeTarget());
        return result;
      }
      if (isRoot(now)) resetFeedCap();
      updateBack();
      return result;
    };
  }

  window.addEventListener('popstate', () => {
    if (isBlocked(location.pathname)) { post('blocked', location.pathname); safeReplace(C.homePath); return; }
    if (wrongHome(new URL(location.href))) { safeReplace(homeTarget()); return; }
    updateBack();
  });

  document.addEventListener('click', (e) => {
    const a = e.target instanceof Element ? e.target.closest('a[href]') : null;
    if (!a) return;
    const u = toURL(a.getAttribute('href'));
    if (!u || !isInstagram(u)) return;
    if (C.tab === 'stories' && u.pathname.startsWith('/stories/')) {
      e.preventDefault(); e.stopImmediatePropagation(); post('openStory', u.href); return;
    }
    const code = reelsCode(u.pathname);
    if (code) { e.preventDefault(); e.stopImmediatePropagation(); location.assign('/reel/' + code + '/'); return; }
    if (isBlocked(u.pathname)) { e.preventDefault(); e.stopImmediatePropagation(); post('blocked', u.pathname); }
  }, true);

  // ---------- 2. hide elements ----------
  const css =
    `[${HIDE}]{display:none!important}` +
    (C.hiddenSelectors || []).map((s) => `${s}{display:none!important}`).join('') +
    `#kept-banner{position:fixed;left:50%;transform:translateX(-50%);` +
    `bottom:calc(env(safe-area-inset-bottom) + 16px);z-index:2147483647;pointer-events:none;` +
    `background:rgba(20,20,20,.88);color:#fff;padding:10px 18px;border-radius:999px;` +
    `font:600 14px -apple-system,system-ui,sans-serif;white-space:nowrap}` +
    // Stories screen: posts stay in place but invisible (hiding them outright would make
    // Instagram load more forever), and the page can't scroll, so only the Stories row shows.
    `*:not(input):not(textarea):not([contenteditable="true"]):not([contenteditable="true"] *)` +
      `{-webkit-user-select:none!important;user-select:none!important;-webkit-touch-callout:none!important}` +
    `a,img,video{-webkit-user-drag:none!important}` +
    `html.kept-stories-home article{visibility:hidden!important}` +
    `html.kept-stories-home,html.kept-stories-home body{overflow:hidden!important;overscroll-behavior:none}` +
    `html.kept-reel-page,html.kept-reel-page body{overscroll-behavior:none!important;overflow:hidden!important;` +
      `width:100%!important;max-width:100vw!important;background:#000!important}` +
    `html.kept-reel-page [role="dialog"]:has(video){position:fixed!important;top:0!important;left:0!important;` +
      `right:0!important;bottom:auto!important;width:100%!important;height:calc(100% - var(--kept-gap,0px))!important;max-width:none!important;` +
      `max-height:none!important;margin:0!important;padding:0!important;background:#000!important}` +
    // While the white bar slides, the Reel grows (or shrinks) on the same curve, instead of jumping.
    `html.kept-gap-anim [role="dialog"]:has(video){transition:height .35s cubic-bezier(.25,.1,.25,1)!important}` +
    // The Reel's back/close arrow: hidden until the Reel has finished sliding in, and fades out
    // as soon as you close it, so it never sits on its own at the left edge.
    `html.kept-reel-page [role="dialog"]:has(video) :is([aria-label="Back"],[aria-label="Close"]){transition:opacity .15s ease-out!important}` +
    `html.kept-reel-page:not(.kept-reel-settled) [role="dialog"]:has(video) :is([aria-label="Back"],[aria-label="Close"]){opacity:0!important;pointer-events:none!important}` +
    // Stories row: only the row itself is visible, pinned to the top of its small window.
    `html.kept-strip body{visibility:hidden!important}` +
    `html.kept-strip [data-kept-strip]{visibility:visible!important;position:fixed!important;` +
    `top:0!important;left:0!important;right:0!important;width:100vw!important;margin:0!important;` +
    `padding:6px 0!important;z-index:2147483646!important}` +
    `html.kept-strip [data-kept-strip] *{visibility:visible!important}` +
    // Following feed: Instagram's own top bar is replaced by Kept's header at the top of the feed.
    `html.kept-at-start [data-kept-topbar]{display:none!important}` +
    (C.hideCreate ? (C.createButtonLabels || []).map((l) =>
      `:is(a,button,[role="button"]):has(svg[aria-label="${l}"]){display:none!important}`
    ).join('') : '') +
    (C.backButtonLabels || []).map((l) =>
      `html.kept-at-start :is(a,button,[role="button"]):has(svg[aria-label="${l}"]),` +
      `html.kept-at-start svg[aria-label="${l}"]{visibility:hidden!important;pointer-events:none!important}`
    ).join('');
  const style = document.createElement('style');
  style.textContent = css;
  (document.head || document.documentElement).appendChild(style);

  const phrases = (C.suggestionPhrases || []).map((p) => p.toLowerCase());

  const boundedAncestor = (el) => {
    let best = null;
    for (let n = el.parentElement; n && n !== document.body; n = n.parentElement) {
      if (n.getBoundingClientRect().height > innerHeight * 0.8) break;   // never hide a whole page
      if (n.querySelector('a[href^="/direct/"]')) break;                 // never hide chats
      best = n;
    }
    return best;
  };

  function hideSuggestions() {
    if (!C.hideSuggestions || !phrases.length) return;
    for (const el of document.querySelectorAll('span, h2, h3, h4, div[role="heading"]')) {
      if (el.children.length > 2 || el.closest(`[${HIDE}]`)) continue;
      const t = (el.textContent || '').trim().toLowerCase();
      if (!t || t.length > 40 || !phrases.includes(t)) continue;
      const block = el.closest('article') || boundedAncestor(el);
      if (block) block.setAttribute(HIDE, 'suggested');
    }
  }

  // Instagram's bottom bar = the fixed container (in the lower half of the screen)
  // that holds the Explore / Reels links. The app's own tab bar replaces it.
  function hideSiteTabBar() {
    if (!C.hideSiteTabBar) return;
    for (const a of document.querySelectorAll('a[href="/explore/"], a[href="/reels/"]')) {
      for (let n = a.parentElement; n && n !== document.body; n = n.parentElement) {
        const pos = getComputedStyle(n).position;
        if (pos === 'fixed' || pos === 'sticky') {
          if (!n.hasAttribute(HIDE) && n.getBoundingClientRect().top > innerHeight * 0.5) {
            n.setAttribute(HIDE, 'tabbar');
          }
          break;
        }
      }
    }
  }

  // ---------- 2b. "Open in the app" prompts ----------
  const promptPhrases = lower(C.appPromptPhrases);
  const promptButtons = lower(C.appPromptButtons);
  const dismissWords = lower(C.dismissWords);
  const textOf = (el) => (el.textContent || '').trim().toLowerCase();

  // "Open app" buttons: checked a few times a second (scanning every button each frame is slow).
  function hideAppButtons() {
    if (!C.blockAppPrompts) return;
    for (const el of document.querySelectorAll('a, button, [role="button"]')) {
      if (el.hasAttribute(HIDE) || el.hasAttribute('data-kept-ok')) continue;
      const t = textOf(el);
      if (t && t.length <= 30 && promptButtons.includes(t)) el.setAttribute(HIDE, 'app-prompt');
      else if (t) el.setAttribute('data-kept-ok', '');   // never re-check a button that already has its text
    }
  }

  // "Open in the app" pop-ups: checked every frame so they never flash (there are only ever a few).
  function blockAppDialogs() {
    if (!C.blockAppPrompts) return;
    for (const box of document.querySelectorAll('[role="dialog"], [role="alertdialog"]')) {
      if (box.hasAttribute(HIDE)) continue;
      const t = textOf(box);
      if (!t || t.length > 600 || !promptPhrases.some((ph) => t.includes(ph))) continue;
      if (box.querySelector('textarea, [contenteditable="true"], a[href^="/direct/t/"]')) continue;   // never a chat
      const btn = box.hasAttribute('data-kept-dismissed') ? null :
        [...box.querySelectorAll('button, [role="button"], a')].find((b) => dismissWords.includes(textOf(b)));
      if (btn) { box.setAttribute('data-kept-dismissed', ''); btn.click(); }
      else {
        box.setAttribute(HIDE, 'app-prompt');
        if (document.body) document.body.style.removeProperty('overflow');
      }
    }
  }

  // Tells the app the page is ready to show: real content is on screen, Instagram's logo
  // screen is gone and its bottom bar has been hidden.
  let paintedSent = false, waitingFor = 'page', coverStarted = 0;
  function coverUntil(what) {
    waitingFor = what;
    paintedSent = false;
    coverStarted = Date.now();
    post('covering', what);
  }
  // A chat is ready when its message box is there and Instagram's loading spinner is gone.
  // Ready = message box there, no loading placeholders (the grey "silhouettes") on screen,
  // and nothing on the page has changed for a moment.
  let lastChange = Date.now();
  const visible = (el) => { const r = el.getBoundingClientRect(); return r.height > 0 && r.bottom > 0 && r.top < innerHeight; };
  function chatReady() {
    if (!document.querySelector('textarea, [contenteditable="true"], [role="textbox"]')) return false;
    const loading = document.querySelectorAll(
      '[data-visualcompletion="loading-state"], [role="progressbar"], [aria-busy="true"], svg[aria-label="Loading..."]');
    for (const el of loading) if (visible(el)) return false;
    return Date.now() - lastChange > 180;
  }
  function checkPainted() {
    if (paintedSent || !document.body) return;
    if (waitingFor === 'thread') {
      if (!chatReady()) { requestAnimationFrame(checkPainted); return; }
      paintedSent = true;
      post('painted');
      return;
    }
    const splash = document.getElementById('splash-screen');
    if (splash && splash.getBoundingClientRect().height > 0) return;
    if (!document.querySelector('main, [role="main"], article, form, input, [role="dialog"], video')) return;
    const hasTabBar = document.querySelector('a[href="/explore/"], a[href="/reels/"]');
    if (C.hideSiteTabBar && hasTabBar && !document.querySelector('[' + HIDE + '="tabbar"]')) return;
    paintedSent = true;
    post('painted');
  }

  // ---------- 2c. your username ----------
  // Instagram's bottom bar links to your own profile (the link with your profile picture).
  // Kept reads that link once and saves the username on this iPhone. Nothing is sent anywhere else.
  let meSent = false;
  // Unread messages, read from the page title Instagram already shows, e.g. "(3) Inbox".
  // Only reported when it changes. Used for the app icon badge and notifications.
  let lastUnread = null;
  function checkUnread() {
    if (C.tab !== 'messages') return;
    const m = /^\((\d+)\)/.exec((document.title || '').trim());
    const n = m ? parseInt(m[1], 10) : 0;
    if (!m && !/instagram|inbox|direct|chats/i.test(document.title || '')) return;  // title not ready yet
    if (n !== lastUnread) { lastUnread = n; post('unread', n); }
  }
  setInterval(() => { try { checkUnread(); } catch (_) {} }, 3000);

  function findMe() {
    if (meSent) return;
    for (const img of document.querySelectorAll('a[href] img')) {
      const alt = (img.getAttribute('alt') || '').toLowerCase();
      if (!alt.includes('profile picture')) continue;
      const a = img.closest('a[href]');
      let fixed = false;
      for (let n = a; n && n !== document.body; n = n.parentElement) {
        const pos = getComputedStyle(n).position;
        if (pos === 'fixed' || pos === 'sticky') { fixed = true; break; }
      }
      if (!fixed) continue;   // only the app bar, never someone else's post
      const parts = (a.getAttribute('href') || '').split('?')[0].split('/').filter(Boolean);
      if (parts.length === 1) { meSent = true; post('me', parts[0]); return; }
    }
  }

  // ---------- 3. Following feed cap ----------
  // Posts beyond the cap are not hidden (that would make Instagram load forever);
  // instead scrolling stops just after the last allowed post.
  let allowed = new Set();
  let limit = Infinity;
  let bannerEl = null;

  function resetFeedCap() { allowed = new Set(); limit = Infinity; banner(false); }

  function banner(show) {
    if (!bannerEl) {
      bannerEl = document.createElement('div');
      bannerEl.id = 'kept-banner';
      bannerEl.textContent = `You're caught up · ${C.feedCap} posts`;
    }
    if (show && !bannerEl.isConnected && document.body) document.body.appendChild(bannerEl);
    bannerEl.style.display = show ? 'block' : 'none';
  }

  function capFeed() {
    if (!(C.feedCap > 0) || !isRoot(new URL(location.href))) return;
    let lastAllowed = null;
    for (const art of document.querySelectorAll('article')) {
      if (art.hasAttribute(HIDE)) continue;
      const link = art.querySelector('a[href*="/p/"], a[href*="/reel/"]');
      if (!link) continue;
      const id = (link.getAttribute('href') || '').split('?')[0];
      if (!allowed.has(id) && allowed.size < C.feedCap) allowed.add(id);
      if (allowed.has(id)) lastAllowed = art;
    }
    if (allowed.size >= C.feedCap && lastAllowed) {
      limit = Math.max(0, lastAllowed.getBoundingClientRect().bottom + scrollY - innerHeight + 120);
    }
  }

  window.addEventListener('scroll', () => {
    if (limit === Infinity || !isRoot(new URL(location.href))) { if (bannerEl) banner(false); return; }
    if (scrollY > limit) scrollTo(0, limit);
    banner(scrollY >= limit - 40);
  }, { passive: true });

  // ---------- 3b. no swiping to the next Reel ----------
  // On a single Reel page, vertical swipes are cancelled before they start, so the Reel
  // viewer never moves. Nothing on the page is resized, so there are no black bars.
  // Comment sheets, pop-ups and text boxes still scroll normally.
  const onReelPage = () => !!reelCodeOf(location.pathname);
  // A Reel is open: either its own page, or a full-screen pop-up with a video (e.g. from a chat).
  // If a pop-up without video sits on top (comments, menus), it's allowed to scroll.
  const bigVideoOnScreen = () => [...document.querySelectorAll('video')].some((v) => {
    const r = v.getBoundingClientRect();
    return r.height > innerHeight * 0.5 && r.bottom > 0 && r.top < innerHeight;
  });
  const reelOpen = () => {
    if (C.tab === 'storyViewer' || C.tab === 'stories') return false;
    // Your Following feed always scrolls normally.
    if (C.tab === 'following' && isRoot(new URL(location.href))) return false;
    // Comments (or another pop-up without video) on top of the Reel: let it scroll.
    const dialogs = [...document.querySelectorAll('[role="dialog"]')]
      .filter((d) => d.getBoundingClientRect().height > 0);
    const top = dialogs[dialogs.length - 1];
    if (top && !top.querySelector('video')) return false;
    if (/^\/reels?\//.test(norm(location.pathname))) return true;
    return bigVideoOnScreen();   // a Reel opened from a chat, search or profile
  };
  let touchStartX = 0, touchStartY = 0, touchAllowed = false;

  const allowsOwnScroll = (target) => {
    for (let n = target instanceof Element ? target : null; n && n !== document.body; n = n.parentElement) {
      if (n.matches('textarea, input, [contenteditable="true"]')) return true;
      if (n.matches('[role="dialog"], [role="alertdialog"]') && !n.querySelector('video')) return true;
      const oy = getComputedStyle(n).overflowY;
      const scrollable = (oy === 'auto' || oy === 'scroll') && n.scrollHeight > n.clientHeight + 4;
      if (scrollable && !n.querySelector('video')) return true;   // e.g. the comments list
    }
    return false;
  };

  // Clear any stray selection, so the copy/paste menu can't appear or linger.
  const isTextBox = (n) => n instanceof Element && !!n.closest('input, textarea, [contenteditable="true"]');
  document.addEventListener('touchstart', (e) => {
    if (!isTextBox(e.target)) { const s = getSelection(); if (s && s.rangeCount) s.removeAllRanges(); }
  }, { capture: true, passive: true });
  document.addEventListener('selectstart', (e) => { if (!isTextBox(e.target)) e.preventDefault(); }, true);

  document.addEventListener('touchstart', (e) => {
    if (!reelOpen() || e.touches.length !== 1) { touchAllowed = true; return; }
    touchStartX = e.touches[0].clientX;
    touchStartY = e.touches[0].clientY;
    touchAllowed = allowsOwnScroll(e.target);
  }, { capture: true, passive: true });

  document.addEventListener('touchmove', (e) => {
    if (touchAllowed || e.touches.length !== 1) return;
    const dx = Math.abs(e.touches[0].clientX - touchStartX);
    const dy = Math.abs(e.touches[0].clientY - touchStartY);
    if (dy > dx) { e.preventDefault(); }   // up/down swipe: blocked. Sideways (photo carousels): allowed.
  }, { capture: true, passive: false });

  // No rubber-band bounce on Reel pages (that bounce is what showed black edges).
  // Also tells the app, which then switches off all swiping natively (see ReelLock.swift).
  let lastReel = null, lastFull = false, fullTimer = null;
  // mode: 'tap' = closed with the close/back button (Instagram's close is held back until the
  // white bar is back), 'gone' = the Reel is already gone (e.g. swiped away).
  const setFull = (on, mode) => {
    post('fullScreen', (on ? '1' : '0') + '|' + replyBarTop() + '|' + (mode || ''));
  };
  const replyBarTop = () => {
    const tops = [...document.querySelectorAll('textarea, input, [contenteditable="true"], [role="textbox"]')]
      .map((e) => e.getBoundingClientRect())
      .filter((r) => r.height > 0 && r.top > innerHeight * 0.6 && r.top < innerHeight)
      .map((r) => r.top);
    return tops.length ? String(Math.round(Math.min(...tops) - 14)) : '';
  };
  // Where the Reel (or story) is on screen, so we can tell when Instagram's slide-in has stopped.
  const reelKey = () => {
    const big = (r) => r.width > innerWidth * 0.5 && r.height > innerHeight * 0.4;
    const v = [...document.querySelectorAll('video, [role="dialog"]')]
      .map((e) => e.getBoundingClientRect()).filter(big)[0];
    return v ? [v.left, v.top, v.width, v.height].map((n) => Math.round(n)).join(',') : 'none';
  };
  // Calls done() once the Reel has stopped moving (including Instagram's little bounce).
  const whenStill = (token, done) => {
    const t0 = performance.now();
    let last = null, same = 0;
    const step = () => {
      if (fullTimer !== token) return;
      const k = reelKey();
      same = (k === last) ? same + 1 : 0;
      last = k;
      const t = performance.now() - t0;
      if ((same >= 8 && t > 250) || t > 1500) done(); else requestAnimationFrame(step);
    };
    requestAnimationFrame(step);
  };

  // Closing with the close/back button: hold Instagram's close back for a moment, slide the
  // white bar back in over the open Reel, and only then let Instagram slide the Reel away.
  let closing = null, closeSafety = null, passClick = false;
  // Used by the app's bar animation: keeps the Reel the same height when the page grows,
  // then lets it grow smoothly with the bar (BarTransition.swift).
  window.__keptGap = (px, animate) => {
    const root = document.documentElement;
    root.classList.toggle('kept-gap-anim', !!animate);
    root.style.setProperty('--kept-gap', Math.max(0, px) + 'px');
    clearTimeout(window.__keptGapT);
    if (animate) window.__keptGapT = setTimeout(() => root.classList.remove('kept-gap-anim'), 450);
    return true;
  };
  // The Reel has stopped sliding in: show its arrow. If it then starts sliding away (swiped
  // closed), hide the arrow straight away.
  const videoLeft = () => {
    const v = [...document.querySelectorAll('video')].map((e) => e.getBoundingClientRect())
      .filter((r) => r.width > innerWidth * 0.5 && r.height > innerHeight * 0.3)[0];
    return v ? v.left : null;
  };
  const settleReel = () => {
    const root = document.documentElement;
    if (root.classList.contains('kept-reel-settled')) return;
    root.classList.add('kept-reel-settled');
    const left0 = videoLeft();
    const watch = () => {
      if (!root.classList.contains('kept-reel-settled')) return;
      const l = videoLeft();
      if (l !== null && left0 !== null && Math.abs(l - left0) > 3) { root.classList.remove('kept-reel-settled'); return; }
      requestAnimationFrame(watch);
    };
    requestAnimationFrame(watch);
  };

  // Smooth stretching. While the page changes size, the Reel's video, caption, buttons and
  // reply bar are "pinned": every frame, each one is nudged back to where it was on screen, so
  // nothing jumps, however Instagram re-lays them out. When the white bar starts sliding,
  // they're released and glide to their new places on the bar's exact curve and timing.
  let pin = null;
  const pinHost = () => [...document.querySelectorAll('[role="dialog"]')].find((d) => d.querySelector('video')) ||
    (onReelPage() ? document.body : null);
  const pickMovers = (host) => {
    const H = innerHeight, out = [];
    const walk = (el, depth) => {
      for (const c of el.children) {
        if (out.length > 60) return;
        const r = c.getBoundingClientRect();
        if (c.tagName === 'VIDEO') { out.push(c); continue; }
        if (r.height >= H * 0.5 || (r.width === 0 && r.height === 0)) { if (depth < 25) walk(c, depth + 1); continue; }
        if (r.height > 0 && r.bottom > H * 0.45) out.push(c);
      }
    };
    walk(host, 0);
    return out;
  };
  const mid = (r) => r.top + r.height / 2;
  const pinStep = (p) => {
    for (const [el, s] of p.items) {
      if (!el.isConnected) continue;
      const natural = mid(el.getBoundingClientRect()) - s.dy;
      const dy = s.c - natural;
      if (Math.abs(dy - s.dy) > 0.25) {
        s.dy = dy;
        el.style.transform = (Math.abs(dy) < 0.25 ? '' : 'translateY(' + dy + 'px) ') + s.orig;
      }
    }
  };
  const restore = (p) => {
    for (const [el, s] of p.items) { el.style.transition = s.origT; el.style.transform = s.orig; }
  };
  window.__keptUnpin = () => {
    const p = pin; pin = null;
    if (!p) return;
    cancelAnimationFrame(p.raf); clearTimeout(p.safety);
    restore(p);
  };
  window.__keptPin = () => {
    window.__keptUnpin();
    clearTimeout(window.__keptPinT);
    const host = pinHost();
    if (!host) return false;
    const items = new Map();
    for (const el of pickMovers(host)) {
      items.set(el, { c: mid(el.getBoundingClientRect()), dy: 0, orig: el.style.transform, origT: el.style.transition });
    }
    for (const [el] of items) el.style.transition = 'none';
    const p = { items, raf: 0, safety: 0 };
    pin = p;
    const loop = () => { if (pin !== p) return; pinStep(p); p.raf = requestAnimationFrame(loop); };
    p.raf = requestAnimationFrame(loop);
    p.safety = setTimeout(() => { if (pin === p) window.__keptUnpin(); }, 2500);
    return true;
  };
  window.__keptRelease = (px) => {
    if (!pin) window.__keptPin();
    window.__keptGap(px, false);
    const p = pin; pin = null;
    if (!p) return false;
    cancelAnimationFrame(p.raf); clearTimeout(p.safety);
    pinStep(p);                          // still exactly where they were, at the new size
    void document.body.offsetHeight;
    for (const [el, s] of p.items) {
      el.style.transition = 'transform .35s cubic-bezier(.25,.1,.25,1)';
      el.style.transform = s.orig;
    }
    window.__keptPinT = setTimeout(() => restore(p), 420);
    return true;
  };

  window.__keptFinishClose = () => {
    if (!closing) return;
    const el = closing;
    closing = null;
    clearTimeout(closeSafety);
    passClick = true;
    try {
      if (typeof el.click === 'function') el.click();
      else el.dispatchEvent(new MouseEvent('click', { bubbles: true, cancelable: true, view: window }));
    } finally { passClick = false; }
  };
  document.addEventListener('click', (e) => {
    if (passClick || !lastFull || !(e.target instanceof Element)) return;
    const hit = e.target.closest('[aria-label="Close"],[aria-label="Back"]');
    if (!hit) return;
    e.preventDefault(); e.stopPropagation(); e.stopImmediatePropagation();
    if (closing) return;
    closing = hit.closest('button,[role="button"],a') || hit;
    document.documentElement.classList.remove('kept-reel-settled');   // the arrow fades out first
    lastFull = false;
    setFull(false, 'tap');
    closeSafety = setTimeout(() => window.__keptFinishClose(), 1500);  // never leave it stuck
  }, true);

  // Also re-checked twice a second, because a Reel can open without the page changing.
  setInterval(() => { try { reelPageMode(); } catch (_) {} }, 500);
  function reelPageMode() {
    const on = reelOpen();
    document.documentElement.classList.toggle('kept-reel-page', on);
    if (!on) document.documentElement.classList.remove('kept-reel-settled');
    else if (C.tab !== 'messages' && C.tab !== 'following') document.documentElement.classList.add('kept-reel-settled');
    if ((C.tab === 'messages' || C.tab === 'following') && !closing) {
      const full = on || /^\/stories\//.test(norm(location.pathname));
      if (full && !lastFull && !fullTimer) {
        // Wait until the Reel has finished sliding in (and settled), then slide the bar away.
        const token = {};
        fullTimer = token;
        whenStill(token, () => {
          fullTimer = null;
          const still = reelOpen() || /^\/stories\//.test(norm(location.pathname));
          if (still && !closing) settleReel();
          if (still && !lastFull && !closing) { lastFull = true; setFull(true); }
        });
      } else if (!full) {
        fullTimer = null;
        if (lastFull) { lastFull = false; setFull(false, 'gone'); }
      }
      // Repeat the current state, so the app's bar can never stay out of step with the page.
      if (!fullTimer) setFull(lastFull, lastFull ? '' : 'gone');
    }
    if (on && (scrollX !== 0)) scrollTo(0, scrollY);
    if (on !== lastReel) { lastReel = on; post('reelMode', on ? '1' : '0'); }
  }

  // ---------- 3b2. no keyboard popping up by itself when a chat opens ----------
  let lastTouch = 0;
  document.addEventListener('touchstart', () => { lastTouch = Date.now(); }, { capture: true, passive: true });
  document.addEventListener('focusin', (e) => {
    const el = e.target;
    if (!(el instanceof HTMLElement)) return;
    if (!el.matches('textarea, input, [contenteditable="true"], [role="textbox"]')) return;
    if (Date.now() - lastTouch < 800) return;      // you tapped it: keep the keyboard
    if (C.tab !== 'messages') return;
    el.blur();
  }, true);

  // ---------- 3c. Stories row ----------
  const isFace = (img) => /profile picture/i.test(img.getAttribute('alt') || '');

  // Instagram's Stories row = a sideways-scrolling strip near the top with several profile pictures.
  function findStrip() {
    for (const img of document.querySelectorAll('img[alt]')) {
      if (!isFace(img)) continue;
      let n = img.parentElement;
      for (let depth = 0; n && n !== document.body && depth < 14; depth++, n = n.parentElement) {
        const r = n.getBoundingClientRect();
        if (r.height > 240) break;
        if (n.scrollWidth > n.clientWidth + 20 && /(auto|scroll|hidden)/.test(getComputedStyle(n).overflowX)) {
          if ([...n.querySelectorAll('img[alt]')].filter(isFace).length >= 2) return n;
        }
      }
    }
    return null;
  }

  let stripEl = null, stripReadySent = false, stripStarted = Date.now(), noStripSent = false;
  function storiesMode() {
    const on = !!C.storiesOnly && isRoot(new URL(location.href));
    document.documentElement.classList.toggle('kept-stories-home', on);
    if (on && scrollY > 0) scrollTo(0, 0);
    if (C.tab !== 'stories') return;
    document.documentElement.classList.toggle('kept-strip', on);
    if (!on) return;

    if (!stripEl || !stripEl.isConnected) {
      stripEl = findStrip();
      if (stripEl) {
        stripEl.setAttribute('data-kept-strip', '1');
        stripReadySent = false;
      } else {
        if (!noStripSent && Date.now() - stripStarted > 6000) { noStripSent = true; post('noStrip'); }
        return;
      }
    }
    if (stripReadySent) return;
    const faces = [...stripEl.querySelectorAll('img[alt]')].filter(isFace);
    if (faces.length && faces.every((img) => img.complete)) {
      stripReadySent = true;
      post('stripHeight', Math.ceil(stripEl.getBoundingClientRect().height));
      post('ready');
    }
  }

  // Following feed: mark Instagram's top bar (the one with its + button) so it can be hidden
  // at the top of the feed, where Kept shows its own header instead.
  const createSelector = (C.createButtonLabels || [])
    .map((l) => `:is(a,button,[role="button"]):has(svg[aria-label="${l}"])`)
    .concat(['a[href^="/create/"]']).join(',');
  function markTopBar() {
    if (C.tab !== 'following' || document.querySelector('[data-kept-topbar]')) return;
    const btn = document.querySelector(createSelector);
    if (!btn) return;
    for (let n = btn.parentElement; n && n !== document.body; n = n.parentElement) {
      const pos = getComputedStyle(n).position;
      if (pos === 'fixed' || pos === 'sticky') {
        if (n.getBoundingClientRect().top < innerHeight * 0.25) n.setAttribute('data-kept-topbar', '1');
        return;
      }
    }
  }

  // Kept's + button: the photo or video you picked in Kept is handed to Instagram's own
  // (hidden) upload box, then Instagram's normal posting screens take over.
  window.__keptAttach = async (name, type, b64) => {
    try {
      const findInput = () => {
        const inputs = [...document.querySelectorAll('input[type="file"]')];
        return inputs.find((i) => /image|video/.test(i.accept || '')) || inputs[0];
      };
      let input = findInput();
      if (!input) {
        const btn = document.querySelector(createSelector);
        if (btn) btn.click();
        await new Promise((r) => setTimeout(r, 600));
        input = findInput();
      }
      if (!input) return false;
      const bin = atob(b64);
      const bytes = new Uint8Array(bin.length);
      for (let i = 0; i < bin.length; i++) bytes[i] = bin.charCodeAt(i);
      const dt = new DataTransfer();
      dt.items.add(new File([bytes], name, { type }));
      input.files = dt.files;
      input.dispatchEvent(new Event('input', { bubbles: true }));
      input.dispatchEvent(new Event('change', { bubbles: true }));
      return true;
    } catch (err) { post('error', err && err.message); return false; }
  };

  // Presses Instagram's own (hidden) + button.
  window.__keptCreate = () => {
    const btn = document.querySelector(createSelector);
    if (!btn) return false;
    btn.click();
    return true;
  };

  // ---------- 4. run on every page change ----------
  // Quick fixes run on the next frame so Instagram's tab bar and prompts never flash;
  // heavier ones are batched every 200 ms.
  let queued = false, framed = false;
  const quick = () => {
    framed = false;
    try { hideSiteTabBar(); blockAppDialogs(); updateBack(); storiesMode(); reelPageMode(); markTopBar(); checkPainted(); }
    catch (err) { post('error', err && err.message); }
  };
  const run = () => {
    queued = false;
    try { hideAppButtons(); hideSuggestions(); if (!C.storiesOnly) capFeed(); reelPageMode(); findMe(); checkUnread(); }
    catch (err) { post('error', err && err.message); }
  };
  const schedule = () => {
    lastChange = Date.now();
    if (!framed) { framed = true; requestAnimationFrame(quick); }
    if (!queued) { queued = true; setTimeout(run, 200); }
  };
  const start = () => {
    new MutationObserver(schedule).observe(document.documentElement, { childList: true, subtree: true });
    schedule();
  };
  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', start);
  else start();
})();
"""#
}
