// Boot, login (LoginView.swift), the tab bar with the mini player (RootView.swift), the accent
// that follows the cover (Theme.swift), and settings.
"use strict";

(function (V) {
  const { h } = V;
  const P = V.player;
  const ACID = [0.776, 1.0, 0.239];
  const QUALITIES = [
    { id: "lossless", title: "Lossless (FLAC)" },
    { id: "high", title: "Высокое (MP3 320)" },
    { id: "efficient", title: "Экономное (AAC)" },
  ];

  // ---------- accent (Theme.swift) ----------
  function setAccent(rgb) {
    V.accentRGB = rgb;
    const [r, g, b] = rgb.map((c) => Math.round(c * 255));
    document.documentElement.style.setProperty("--acid", `rgb(${r}, ${g}, ${b})`);
    document.documentElement.style.setProperty("--acid-rgb", `${r}, ${g}, ${b}`);
    V.viz?.setAccent(rgb);
    V.emit("palette", rgb);
  }

  let themeToken = 0;
  V.on("track", async (track) => {
    const mine = ++themeToken;
    try {
      const data = await V.coverData(V.coverSize(track?.cover, 400));
      if (mine !== themeToken) return;
      if (!data) throw new Error("Нет обложки");
      const image = await V.loadImage(data);
      if (mine !== themeToken) return;
      V.coverImage = image;
      V.viz?.setCover(image);
      const follows = V.store.get("coverAccent2", true);
      setAccent((follows && V.coverColors(V.pixels(image, 64, 64))?.accent) || ACID);
    } catch (error) {
      if (mine !== themeToken) return;
      V.coverImage = null;
      V.viz?.setCover(null);
      setAccent(ACID);
      V.logError(error);
    }
  });

  // ---------- login ----------
  function buildLogin() {
    const error = h("div.login-error", { role: "status" });
    const input = h("input", { type: "password", autocomplete: "off", spellcheck: "false",
      placeholder: "Ссылка или токен", "aria-label": "Ссылка или OAuth-токен" });
    function action(cls, title, fn) {
      const btn = h("button." + cls, { type: "button", onclick: async () => {
        btn.disabled = true;
        error.textContent = "";
        try { await fn(); } catch (e) { error.textContent = String(e); }
        finally { btn.disabled = false; }
      } }, title);
      return btn;
    }
    const submit = action("login-submit", "Войти", async () => {
      const value = input.value.trim();
      const token = /(?:[?#&])access_token=([^&#]*)/.exec(value)?.[1];
      const session = await V.invoke("login_with_token", { token: token ? decodeURIComponent(token) : value });
      input.value = "";
      showSession(session);
    });
    input.onkeydown = e => { if (e.key === "Enter") submit.click(); };
    let copyTimer;
    const copy = action("login-secondary", "Скопировать ссылку для авторизации", async () => {
      await navigator.clipboard.writeText(await V.invoke("auth_url"));
      clearTimeout(copyTimer);
      copy.textContent = "✓ Ссылка скопирована";
      copyTimer = setTimeout(() => { copy.textContent = "Скопировать ссылку для авторизации"; }, 2500);
    });
    return h("section.login", h("div.login-card",
      h("img.login-logo", { src: "img/logo.png", alt: "" }), h("h1.login-name", "ВОЛНА"),
      h("div.login-actions",
        action("login-primary", "Открыть в браузере", () => V.invoke("open_auth_browser")), copy),
      h("div.login-token-box", h("label.login-hint", "После входа скопируй адрес из браузера и вставь его сюда."),
        h("div.login-token-row", input, submit)), error));
  }

  // ---------- session ----------
  let loginEl = null;

  function showSession(session) {
    if (V.session) {
      if (session?.uid === V.session.uid) return;
      // Recreate the WebView document so outstanding catalogue requests, UI caches and
      // subscriptions from the previous account cannot populate the new session.
      localStorage.removeItem("volna.queue." + V.session.uid);
      V.session = null;
      location.reload();
      return;
    }
    V.session = session;
    document.body.classList.toggle("signed-in", Boolean(session));
    if (!session) {
      if (!loginEl) {
        loginEl = buildLogin();
        document.body.append(loginEl);
      }
      return;
    }
    loginEl?.remove();
    loginEl = null;
    V.buildDesktop();
    P.restore();
    P.startPolling();
    V.invoke("ynison_start").catch(V.logError);
    P.loadLikes();
    V.libraryLoad?.();
    V.waveLoad?.();
  }

  V.listen("session-changed", (event) => showSession(event.payload));
  // ---------- settings ----------
  V.openSettings = (initial = "sound") => {
    if (V.$(".mac-settings") && V.sheet.top) return;
    const nav = h("div.ms-sidebar", h("div.ms-title", "Настройки"));
    const title = h("h2.ms-pane-title");
    const body = h("div.ms-pane-body");
    const close = h("button.insp-close", { title: "Закрыть", onclick: () => V.sheet.close() }, V.icon("xmark"));
    const tabs = [
      ["sound", "Звук", "speaker"], ["equalizer", "Эквалайзер", "sliders"],
      ["visual", "Визуализатор", "sparkles"], ["about", "О Волне", "info"],
    ];
    const rerender = (id, fn) => () => { fn(); select(id); };
    function crossfadeControl() {
      const seconds = V.store.get("crossfade", 0);
      const label = h("span", seconds ? seconds + " с" : "Выкл");
      return h("label.ms-row", "Кроссфейд", h("input", { type: "range", min: "0", max: "12", step: "1", value: String(seconds),
        oninput: e => {
          const value = Number(e.target.value);
          label.textContent = value ? value + " с" : "Выкл";
          V.store.set("crossfade", value);
        } }), label);
    }
    function select(id) {
      title.textContent = tabs.find(t => t[0] === id)[1];
      for (const btn of nav.querySelectorAll(".ms-tab")) btn.classList.toggle("on", btn.dataset.id === id);
      if (id === "sound") body.replaceChildren(V.terminalLabel("качество"),
        ...QUALITIES.map(q => choice(q.title, null, V.store.get("quality", "high") === q.id,
          rerender(id, () => V.store.set("quality", q.id)))),
        choice("Версии без цензуры (FckCensor)", null, V.store.get("fckCensorEnabled", false), rerender(id, () => {
          V.store.set("fckCensorEnabled", !V.store.get("fckCensorEnabled", false));
          P.applyReplacementPreference();
        })),
        choice("Закрывать в трей", "Музыка продолжит играть при закрытии окна", V.closeToTray(), rerender(id, () => V.setCloseToTray(!V.closeToTray()))),
        choice("Без вспышек", "Спокойная анимация без вспышек на басу", V.calm(), rerender(id, () => V.setCalm(!V.calm()))),
        crossfadeControl(), choice("Пульсация обложки в такт", null, V.store.get("coverBounce", true),
          rerender(id, () => V.store.set("coverBounce", !V.store.get("coverBounce", true)))), ...V.soundControls());
      if (id === "equalizer") body.replaceChildren(
        choice("Выравнивание громкости", null, V.store.get("normalizeLoudness", true), rerender(id, () => {
          V.store.set("normalizeLoudness", !V.store.get("normalizeLoudness", true)); P.applyNormalization();
        })), V.equalizerControls(), ...V.soundControls());
      if (id === "visual") body.replaceChildren(
        h("div.ms-viz-grid", window.Visualizer.effects.map((fx, i) =>
          h("button.ms-viz-card" + (V.vizEffect() === i ? ".on" : ""), { onclick: rerender(id, () => {
            V.store.set("visualizerEffect", i); V.viz?.setEffect(i);
          }) }, h("span.t", fx.title), h("span.s", fx.summary)))),
        choice("Терминальный режим", "Показать фон символами", V.terminalAscii(), rerender(id, () => V.setTerminalAscii(!V.terminalAscii()))),
        choice("Цвет из обложки", null, V.store.get("coverAccent2", true), rerender(id, () => {
          const follow = !V.store.get("coverAccent2", true);
          V.store.set("coverAccent2", follow);
          if (follow && P.current) V.emit("track", P.current); else setAccent(ACID);
        })),
        choice("Без вспышек", "Спокойная анимация без вспышек на басу", V.calm(), rerender(id, () => V.setCalm(!V.calm()))));
      if (id === "about") body.replaceChildren(h("div.ms-row-title", "Волна " + (V.appVersion || "")),
        h("div.ms-row", "Автор: griffoon | Лицензия: MIT"),
        h("button.choice", { onclick: () => V.invoke("open_url", { url: "https://github.com/griffoon/volna" }).catch(V.logError) }, "github.com/griffoon/volna"),
        choice("Закрывать в трей", "Музыка продолжит играть при закрытии окна", V.closeToTray(), rerender(id, () => V.setCloseToTray(!V.closeToTray()))),
        choice("Проверять обновления", null, V.autoUpdateCheck(), rerender(id, () => V.store.set("autoUpdateCheck", !V.autoUpdateCheck()))),
        h("button.choice", { onclick: () => V.checkForUpdate(true) }, "Проверить сейчас"),
        h("button.choice", { onclick: () => V.openWhatsNew() }, "Что нового"),
        h("button.choice", { onclick: () => V.invoke("quit_app") }, "Закрыть Волну совсем"));
    }
    for (const [id, label, icon] of tabs) nav.append(h("button.ms-tab", { "data-id": id, onclick: () => select(id) }, V.icon(icon), label));
    nav.append(h("div.ms-account", h("span.ms-account-name", V.session.displayName || V.session.login || V.session.uid),
      h("div.ms-account-row", V.session.hasPlus ? "Плюс активен" : "Без Плюса", h("button.ms-logout", { onclick: () => {
        V.invoke("logout").catch(e => V.emit("error", String(e)));
      } }, "Выйти"))));
    select(initial);
    V.sheet.open(h("div.mac-settings", nav, h("section.ms-pane", h("div.ms-pane-head", title, close), body)), { cls: "settings-panel" });
  };

  function choice(title, subtitle, on, onclick) {
    return h(`button.choice${on ? ".on" : ""}`, { onclick },
      h("div", h("div.choice-title", title), subtitle ? h("div.choice-sub", subtitle) : null),
      h("span.choice-check", on ? "●" : "○"));
  }

  // ---------- errors (the iOS alert) ----------
  V.on("error", (message) => {
    const close = () => { document.removeEventListener("keydown", onKey, true); layer.classList.remove("on"); setTimeout(() => layer.remove(), 200); };
    const onKey = event => { if (event.key === "Escape") { event.preventDefault(); event.stopImmediatePropagation(); close(); } };
    const layer = h("div.alert-layer", h("div.alert.glass", { role: "dialog", "aria-modal": "true", "aria-label": "Ошибка" }, h("button.insp-close.alert-close", { title: "Закрыть", "aria-label": "Закрыть", onclick: close }, V.icon("xmark")), h("div.alert-title", "Ошибка"), h("div.alert-text", message),
      h("button.alert-ok", { onclick: close }, "OK")));
    document.body.append(layer);
    document.addEventListener("keydown", onKey, true);
    requestAnimationFrame(() => layer.classList.add("on"));
  });

  // ---------- keyboard ----------
  document.addEventListener("keydown", (event) => {
    if (!V.session || event.defaultPrevented) return;
    const typing = event.target.closest?.("input, textarea, [contenteditable=true]");
    if (typing && !(event.ctrlKey && event.code === "KeyK")) return;
    if (event.code === "Space" && !event.target.closest?.("button")) {
      event.preventDefault();
      P.current ? P.togglePlay() : P.startWave();
      return;
    }
    if (event.altKey && !event.ctrlKey && event.code === "ArrowLeft") {
      event.preventDefault(); V.nav.pop(); return;
    }
    if (event.ctrlKey && event.altKey && event.code === "KeyS") {
      event.preventDefault(); V.toggleSidebar(); return;
    }
    if (!event.ctrlKey || event.altKey) return;
    const key = (event.shiftKey ? "Shift+" : "") + event.code;
    const shortcuts = {
      Comma: () => V.openSettings(), KeyK: V.openSearch, BracketLeft: () => V.nav.pop(),
      "Shift+KeyM": () => V.toggleMiniPlayer(),
      KeyL: () => V.toggleInspector("lyrics"), KeyU: () => V.toggleInspector("queue"), KeyE: () => V.toggleInspector("sound"),
      "Shift+KeyL": () => P.toggleLike(P.current), "Shift+KeyD": () => P.dislike(P.current),
      KeyP: () => P.current ? P.togglePlay() : P.startWave(),
      ArrowRight: P.next, ArrowLeft: P.previous, ArrowUp: () => V.nudgeVolume(0.05), ArrowDown: () => V.nudgeVolume(-0.05),
    };
    if (shortcuts[key]) { event.preventDefault(); shortcuts[key](); }
  });

  V.invoke("current_session")
    .then(showSession)
    .catch((error) => {
      showSession(null);
      const el = V.$(".login-error");
      if (el) el.textContent = String(error);
    });
})(window.V);
