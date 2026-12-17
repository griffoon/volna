// Desktop navigation, inspector and transport share the same player and catalogue pages.
"use strict";

(function (V) {
  const { h } = V;
  const P = V.player;
  const button = (cls, title, icon, onclick) => h("button." + cls, { title, "aria-label": title, onclick }, V.icon(icon));
  const panels = [
    ["queue", "Очередь", "list"], ["lyrics", "Текст", "quote"], ["sound", "Звук", "sliders"],
  ];

  function inspector() {
    const body = h("div.insp-body");
    const tabs = h("div.insp-tabs");
    const el = h("aside.desktop-inspector", { hidden: true }, h("div.insp-head", tabs,
      button("insp-close", "Закрыть панель", "xmark", () => select(null))), body);
    let active = null;
    let lyrics = null;
    let voiceFooter = null;

    function lyricsVoiceFooter() {
      const slider = h("div.insp-voice-slider", { hidden: true }, V.vocalControl());
      const label = h("span");
      const toggle = button("insp-voice-toggle", "Отделение голоса", "mic", () => {
        slider.hidden = !slider.hidden;
        toggle.setAttribute("aria-expanded", String(!slider.hidden));
        if (!slider.hidden && V.vocalLevel() >= 0.999) V.setVocalLevel(0);
      });
      toggle.setAttribute("aria-expanded", "false");
      toggle.append(label);
      const footer = h("div.insp-voice-footer", toggle, slider);
      const render = () => {
        footer.hidden = !P.current;
        const on = V.vocalLevel() < 0.999;
        label.textContent = on ? "Отделение голоса" : "Отделить голос";
        toggle.classList.toggle("on", on);
      };
      footer.render = render;
      V.onWhileAlive(footer, "vocal-level", render);
      render();
      return footer;
    }
    function queue(target = body) {
      if (!P.current) { target.replaceChildren(h("p", "Очередь пуста")); return; }
      target.replaceChildren(V.terminalLabel("сейчас"), V.trackRow(P.current, null, () => P.togglePlay()),
        V.terminalLabel(`далее ${P.upNext.length}`),
        ...P.upNext.map((t, i) => V.trackRow(t, i + 1, () => P.jump(P.index + i + 1))));
    }
    V.openQueue = () => {
      const content = h("div.content");
      const close = h("button.sheet-close", { title: "Закрыть", "aria-label": "Закрыть", onclick: () => V.sheet.close() }, V.icon("xmark"));
      queue(content);
      V.sheet.open(h("div.sheet-page", close, content), { onClose: V.on("player", () => queue(content)) });
    };
    function select(id) {
      active = id;
      el.hidden = !id;
      lyrics = null;
      voiceFooter = null;
      body.classList.toggle("insp-body-lyrics", id === "lyrics");
      for (const tab of tabs.children) tab.classList.toggle("on", tab.dataset.panel === id);
      if (id === "lyrics") {
        lyrics = V.createLyricsView();
        voiceFooter = lyricsVoiceFooter();
        body.replaceChildren(h("div.insp-lyrics-content", lyrics), voiceFooter);
        lyrics.load(P.current);
      } else if (id === "queue") queue();
      else if (id === "sound") {
        body.replaceChildren(V.equalizerControls(), ...V.soundControls(), V.terminalLabel("голос"), V.vocalControl());
      } else body.replaceChildren();
      V.emit("inspector", id);
    }
    for (const [id, title] of panels) tabs.append(h("button.insp-tab", { "data-panel": id, onclick: () => select(id) }, title));
    V.on("player", () => { if (active === "queue") queue(); });
    V.on("track", t => { lyrics?.load(t); voiceFooter?.render(); });
    V.on("status", () => lyrics?._tick());
    V.toggleInspector = id => select(active === id ? null : id);
    return el;
  }

  function dock() {
    const cover = h("button.dock-cover-btn", { title: "Открыть плеер", onclick: () => V.openPlayer() });
    const title = h("button.dock-title", { onclick: () => {
      if (P.current?.albumId) V.route.destination("album", { id: P.current.albumId });
    } });
    const artist = h("button.dock-artist", { onclick: () => {
      const a = P.current?.artistList?.[0];
      if (a) V.route.destination("artist", a);
    } });
    const replacementBadge = h("span.dock-replacement", { hidden: true, title: "FckCensor, версия без цензуры",
      role: "img", "aria-label": "FckCensor, версия без цензуры" }, V.icon("lockOpen"));
    const action = (label, icon, fn) => button("dock-icon-btn", label, icon, fn);
    const like = action("Нравится", "heart", () => P.toggleLike(P.current));
    const quick = h("div.dock-quick-actions", like,
      action("Не рекомендовать", "thumbsDown", () => P.dislike(P.current)),
      action("Поделиться", "share", e => V.openShareMenu(e.currentTarget, P.current)));
    const shuffle = action("Перемешать", "shuffle", () => P.toggleShuffle());
    const repeat = action("Повтор", "repeat", () => P.cycleRepeat());
    const play = h("button.dock-play-btn", { title: "Играть / пауза", onclick: () => P.current ? P.togglePlay() : P.startWave() });
    const transport = (label, glyph, fn) => h("button.dock-icon-btn", { title: label, onclick: fn }, V.glyph(glyph, 16));
    const switches = panels.map(([id, label, icon]) => {
      const b = action(label, icon, () => V.toggleInspector(id));
      V.on("inspector", selected => b.classList.toggle("on", selected === id));
      return b;
    });
    const tip = h("span.dock-seek-tip");
    const seek = h("input.dock-range", { type: "range", min: "0", max: "1", step: "0.1", value: "0", "aria-label": "Позиция трека" });
    let dragging = false;
    const seekTip = (fraction) => {
      tip.style.left = (fraction * 100) + "%";
      tip.textContent = `${V.time(P.duration * fraction)} / ${V.time(P.duration)}`;
    };
    seek.onpointermove = e => {
      const rect = seek.getBoundingClientRect();
      seekTip(Math.max(0, Math.min(1, (e.clientX - rect.left) / rect.width)));
    };
    seek.onpointerdown = () => { dragging = true; seek.parentElement.classList.add("dragging"); };
    seek.onpointerup = seek.onpointercancel = () => { dragging = false; seek.parentElement.classList.remove("dragging"); };
    seek.onchange = () => P.seek(Number(seek.value));
    seek.oninput = () => {
      const fraction = Number(seek.value) / Number(seek.max);
      seekTip(fraction); seek.style.setProperty("--progress", `${fraction * 100}%`);
    };
    function progress() {
      if (dragging) return;
      seek.disabled = !P.duration;
      seek.max = String(P.duration || 1);
      seek.value = String(P.liveElapsed());
      seek.style.setProperty("--progress", `${P.duration ? Math.min(100, P.liveElapsed() / P.duration * 100) : 0}%`);
    }
    let shown;
    function render() {
      const t = P.current;
      if (shown !== t) {
        shown = t;
        cover.replaceChildren(V.cover(t?.cover, 100), h("div.cover-expand-hover", V.icon("expand")));
        title.textContent = t ? V.fullTitle(t) : "Моя волна";
        artist.textContent = t?.artists || "";
      }
      replacementBadge.hidden = !t || P.isLoading || !P.stream?.isReplacement;
      quick.hidden = !t;
      play.replaceChildren(P.isLoading ? h("span.spinner.dark") : V.glyph(P.isPlaying ? "pause" : "play", 16));
      const liked = P.isLiked(t);
      like.replaceChildren(V.icon(liked ? "heartFill" : "heart"));
      like.classList.toggle("liked", liked);
      shuffle.disabled = !t || P.isWave;
      shuffle.classList.toggle("on", P.isShuffled);
      repeat.replaceChildren(V.icon(P.repeatMode === "one" ? "repeatOne" : "repeat"));
      repeat.classList.toggle("on", P.repeatMode !== "off");
      progress();
    }
    V.on("player", render);
    V.on("likes", render);
    V.on("status", progress);
    render();
    shuffle.classList.add("dock-secondary");
    repeat.classList.add("dock-secondary");
    const center = h("div.dock-center", shuffle, transport("Предыдущий", "previous", P.previous), play,
      transport("Следующий", "next", P.next), repeat);
    const utilities = h("div.dock-right", V.volumeControl(".dock-vol"), ...switches,
      action("Мини-плеер", "pip", () => V.toggleMiniPlayer()));
    const popup = h("div.dock-popup", { popover: "auto" });
    const more = h("button.dock-icon-btn.dock-more", { title: "Ещё", "aria-label": "Ещё" }, V.icon("ellipsis"));
    more.popoverTargetElement = popup;
    const compact = matchMedia("(width < 790px)");
    const dismiss = () => popup.hidePopover();
    // Reuse the live controls so volume, shuffle and repeat stay in sync.
    popup.addEventListener("beforetoggle", e => {
      if (e.newState === "open") {
        compact.addEventListener("change", dismiss);
        popup.append(shuffle, utilities, repeat);
      } else {
        compact.removeEventListener("change", dismiss);
        center.prepend(shuffle);
        center.append(repeat);
        more.before(utilities);
      }
    });
    popup.addEventListener("click", e => {
      if (e.target.closest("button") && !e.target.closest(".dock-vol") && utilities.contains(e.target)) popup.hidePopover();
    });
    const dock = h("footer.desktop-dock", h("div.dock-seek", seek, tip),
      h("div.dock-left", cover, h("div.dock-meta", title, h("div.dock-artist-row", artist, replacementBadge)), quick),
      h("div.dock-middle", center), utilities, more, popup);
    return dock;
  }

  // Precision touchpads report horizontal scrolling as wheel events. Keep shelves
  // scrollable and let the current detail page follow a back gesture.
  function enableBackGesture(root) {
    let distance = 0, timer = 0, page = null, below = null, tab = null;
    function finish() {
      clearTimeout(timer);
      if (!page) return;
      const commit = tab === V.nav.tab && V.nav.stacks[tab].at(-1) === page && distance > Math.min(100, root.clientWidth / 4);
      for (const el of [page, below]) { el.style.transition = ""; el.style.transform = ""; }
      if (commit) V.nav.pop(tab);
      distance = 0;
      page = below = tab = null;
    }
    root.addEventListener("wheel", e => {
      const shelf = e.target.closest(".shelf");
      if (shelf) {
        if (Math.abs(e.deltaY) > Math.abs(e.deltaX) && !e.ctrlKey) {
          const page = shelf.closest(".page-scroll, .sheet-body, .mac-wave-page");
          if (page) { e.preventDefault(); page.scrollTop += e.deltaY; }
        }
        return;
      }
      if (Math.abs(e.deltaX) <= Math.abs(e.deltaY) || e.ctrlKey || e.target.closest(".shelf,.deck,input")) return;
      const stack = V.nav.stacks[V.nav.tab];
      if (!page && (stack.length < 2 || e.deltaX >= 0)) return;
      if (!page) {
        tab = V.nav.tab;
        page = stack.at(-1); below = stack.at(-2);
        page.style.transition = below.style.transition = "none";
      }
      e.preventDefault();
      distance = Math.max(0, Math.min(root.clientWidth, distance - e.deltaX));
      page.style.transform = `translateX(${distance}px)`;
      below.style.transform = `translateX(${(distance - root.clientWidth) * 0.28}px)`;
      clearTimeout(timer);
      timer = setTimeout(finish, 100);
    }, { passive: false });
  }

  V.buildDesktop = () => {
    const root = h("div.root");
    const tabs = ["wave", "search", "library", "liked", "history", "playlist"];
    for (const id of tabs) root.append(h("section.tab", { "data-tab": id }, h("div.stack")));
    const items = h("div.sb-group");
    const sidebarItem = (id, label, icon, playlist) => h("button.sb-item", {
      "data-section": playlist?.id || id, onclick: () => select(id, playlist),
    }, V.icon(icon), h("span.sb-item-label", label));
    const group = (label, ...children) => h("div.sb-group", h("div.sb-group-title", label), ...children);
    const search = sidebarItem("search", "Поиск", "search");
    search.title = "Поиск (Ctrl+K)";
    search.append(h("kbd.sb-item-meta", "Ctrl+K"));
    const liked = sidebarItem("liked", "Мне нравится", "heartFill");
    const count = h("span.sb-item-meta");
    liked.append(count);
    V.on("likes", tracks => { count.textContent = tracks.length || ""; });
    const create = button("sb-add-btn", "Создать плейлист", "plus", () => V.createPlaylist());
    const devices = button("sb-footer-btn", "Устройства", "speakers", () => V.route.destination("devices"));
    devices.append("Устройства");
    const sidebar = h("aside.desktop-sidebar", h("div.sb-scroll",
      group("Главное", search, sidebarItem("wave", "Моя волна", "waveform")),
      group("Коллекция", liked, sidebarItem("history", "История", "history"), sidebarItem("library", "Коллекция", "collection")),
      h("div.sb-group", h("div.sb-group-head", h("div.sb-group-title", "Плейлисты"), create), items)),
      h("div.sb-footer", devices, button("sb-footer-btn", "Настройки", "gear", () => V.openSettings())));
    const toggle = button("sidebar-toggle-btn", "Скрыть боковую панель", "sidebar", () => V.toggleSidebar());
    toggle.setAttribute("aria-expanded", "true");
    const shell = h("main.desktop-shell", h("div.desktop-topbar", toggle),
      h("div.desktop-main", sidebar, h("div.desktop-center", root), inspector()), dock());
    document.body.append(shell);
    enableBackGesture(root);
    const narrow = matchMedia("(width < 960px)");
    let pinned = true;
    function showSidebar(visible) {
      shell.classList.toggle("sidebar-hidden", !visible);
      sidebar.inert = !visible;
      toggle.title = visible ? "Скрыть боковую панель" : "Показать боковую панель";
      toggle.setAttribute("aria-label", toggle.title);
      toggle.setAttribute("aria-expanded", String(visible));
    }
    V.toggleSidebar = () => {
      const open = sidebar.inert;
      if (!narrow.matches) pinned = open;
      else if (open) V.toggleInspector(null);
      showSidebar(open);
    };
    const layout = () => showSidebar(!narrow.matches && pinned);
    layout();
    narrow.addEventListener("change", layout);
    V.on("inspector", id => { if (id && narrow.matches) showSidebar(false); });
    shell.querySelector(".desktop-center").addEventListener("click", event => {
      if (!narrow.matches || sidebar.inert) return;
      event.stopPropagation();
      event.preventDefault();
      showSidebar(false);
    }, true);
    V.nav.root("wave", V.buildWave());
    V.nav.root("search", V.buildSearch());
    V.nav.root("library", V.buildLibrary());
    let selected;
    function select(id, playlist) {
      if (narrow.matches) showSidebar(false);
      const key = playlist?.id || id;
      if (id === "playlist" && key !== selected) V.nav.root(id, V.page(V.pages.playlist(playlist)));
      if (!V.nav.stacks[id]) V.nav.root(id, V.page(V.pages[id]()));
      V.nav.popToRoot(id);
      V.nav.tab = id;
      selected = key;
      for (const el of root.children) el.classList.toggle("on", el.dataset.tab === id);
      for (const el of V.$$(".sb-item", sidebar)) el.classList.toggle("on", el.dataset.section === key);
      if (id === "search") V.focusSearch();
      if (id === "wave") V.waveScrollTop();
      V.$("#viz").classList.toggle("on", id === "wave");
    }
    V.openSearch = () => select("search");
    V.on("playlists", playlists => {
      items.replaceChildren(...playlists.map(p => {
        const el = sidebarItem("playlist", p.title, "musicList", p);
        el.classList.toggle("on", selected === p.id);
        el.oncontextmenu = event => {
          event.preventDefault();
          V.menu.open(event, V.playlistMenu(p));
        };
        return el;
      }));
      if (V.nav.tab === "playlist") {
        const current = playlists.find(p => p.id === selected);
        if (!current) select("library");
      }
    });
    select("wave");
  };
})(window.V);
