// History, similar tracks, «О треке», add to playlist, sharing, clips, dialogs and the idle mode
// (HistoryView.swift, SimilarTracksView, TrackAboutView, AddToPlaylistView, IdleView.swift).
"use strict";

(function (V) {
  const { h } = V;
  const P = V.player;
  const KIND_TITLES = { album: "альбом", playlist: "плейлист", artist: "артист", wave: "волна" };

  // ---------- dialogs (the iOS alerts with a field or a destructive button) ----------
  function dialog({ title, message, field, okLabel, destructive }) {
    return new Promise((resolve) => {
      const input = field !== undefined ? h("input.dialog-input", { value: field, spellcheck: "false" }) : null;
      const close = (value) => {
        document.removeEventListener("keydown", onKey, true);
        layer.classList.remove("on");
        setTimeout(() => layer.remove(), 200);
        resolve(value);
      };
      const onKey = (event) => {
        if (event.key === "Escape") { event.preventDefault(); event.stopImmediatePropagation(); close(null); }
      };
      const ok = h(`button.alert-ok${destructive ? ".destructive" : ""}`, { onclick: () => close(input ? input.value.trim() || null : true) }, okLabel);
      const layer = h("div.alert-layer", h("div.alert.glass", { role: "dialog", "aria-modal": "true", "aria-label": title },
        h("button.insp-close.alert-close", { title: "Закрыть", "aria-label": "Закрыть", onclick: () => close(null) }, V.icon("xmark")),
        h("div.alert-title", title),
        message ? h("div.alert-text", message) : null,
        input,
        h("div.alert-buttons", h("button.alert-ok.cancel", { onclick: () => close(null) }, "Отмена"), ok)));
      input?.addEventListener("keydown", (e) => {
        if (e.key === "Enter") ok.click();
        if (e.key === "Escape") close(null);
      });
      document.body.append(layer);
      document.addEventListener("keydown", onKey, true);
      requestAnimationFrame(() => {
        layer.classList.add("on");
        input?.focus();
        input?.select();
      });
    });
  }
  V.prompt = (title, value = "", okLabel = "Сохранить") => dialog({ title, field: value, okLabel });
  V.confirm = (title, message, okLabel) => dialog({ title, message, okLabel, destructive: true });
  V.ask = (title, message, okLabel) => dialog({ title, message, okLabel });

  // ---------- sharing and clips ----------
  V.trackLink = (track) => (track.albumId
    ? `https://music.yandex.ru/album/${track.albumId}/track/${track.id}`
    : `https://music.yandex.ru/track/${track.id}`);

  V.share = async (link) => {
    try {
      await navigator.clipboard.writeText(link);
      V.toast("Ссылка скопирована");
    } catch (_) {
      V.toast("Не получилось скопировать");
    }
  };

  /// The clip for a track (a real video, or a YouTube search), asked once per track.
  const clips = new Map();
  V.clipFor = (track) => {
    if (!clips.has(track.id)) {
      clips.set(track.id, V.invoke("find_clip", {
        trackId: track.id, artist: track.artists, title: V.fullTitle(track), clipIds: track.clipIds,
      })
        .catch((error) => { clips.delete(track.id); throw error; }));
    }
    return clips.get(track.id);
  };

  function openInlineClip(clip) {
    const video = h("video.clip-video", { src: clip.url, controls: true, playsinline: true, "aria-label": "Клип" });
    const close = h("button.fs-close.clip-close", { title: "Закрыть клип", "aria-label": "Закрыть клип",
      onclick: () => V.sheet.close(sheet) }, V.icon("xmark"));
    const fallback = h("div.clip-error", { hidden: true }, h("span", "Клип не открылся"),
      h("button.mac-pill-acid", { onclick: async () => {
        try {
          await V.invoke("open_url", { url: clip.fallback });
          V.sheet.close(sheet);
        } catch (error) { V.emit("error", String(error)); }
      } }, "Найти на YouTube"));
    const sheet = V.sheet.open(h("div.clip-player", video, fallback, close), {
      cls: "clip-sheet",
      onClose: () => { video.pause(); video.removeAttribute("src"); video.load(); },
    });
    function showFallback() {
      if (sheet.closing) return;
      video.hidden = true;
      fallback.hidden = false;
    }
    video.addEventListener("error", showFallback);
    // If autoplay was blocked the native controls still let the listener start the clip.
    video.play().catch(error => {
      if (error.name === "NotSupportedError") showFallback();
    });
  }

  V.openClip = async (track) => {
    V.toast("Ищу клип…");
    try {
      const clip = await V.clipFor(track);
      if (clip.found && P.isPlaying) P.togglePlay();
      if (clip.inline) openInlineClip(clip);
      else await V.invoke("open_url", { url: clip.url });
    } catch (error) {
      V.emit("error", String(error));
    }
  };

  // ---------- recent contexts ----------
  /// Opens what was played from: a page for albums, playlists and artists, playback for waves.
  V.openContext = (context, push = true) => {
    const go = push ? V.route.push : V.route.destination;
    if (context.kind === "album") go("album", { id: context.targetId, title: context.title });
    else if (context.kind === "artist") go("artist", { id: context.targetId, title: context.title });
    else if (context.kind === "playlist") go("playlist", { id: context.targetId, title: context.title, cover: context.cover, trackCount: 0 });
    else if (context.kind === "wave") P.startWave(context.seeds, context.title);
  };

  V.recentCard = (context) => h("button.recent-card", { onclick: () => V.openContext(context) },
    context.cover
      ? V.cover(context.cover, 300, context.kind === "artist" ? "round" : "")
      : h("div.recent-wave", V.icon("radiowaves")),
    h("div.ac-title", context.title),
    h("div.ac-sub", KIND_TITLES[context.kind] || context.kind));

  /// Up to `limit` distinct contexts from the newest history.
  V.recentContexts = (days, limit = 12) => {
    const seen = new Set();
    const out = [];
    for (const day of days) {
      for (const group of day.groups) {
        const context = group.context;
        if (!context || seen.has(context.id)) continue;
        seen.add(context.id);
        out.push(context);
        if (out.length >= limit) return out;
      }
    }
    return out;
  };

  /// `2026-11-03` → `сегодня` / `вчера` / `3 ноября`.
  function dayTitle(raw) {
    if (!raw) return "";
    const date = new Date(`${raw}T00:00:00`);
    if (Number.isNaN(date.getTime())) return raw;
    const today = new Date();
    today.setHours(0, 0, 0, 0);
    const days = Math.round((today - date) / 86400000);
    if (days === 0) return "сегодня";
    if (days === 1) return "вчера";
    return date.toLocaleDateString("ru-RU", { day: "numeric", month: "long" });
  }

  // Use local dates so a change of timezone or daylight saving never shifts a cell.
  function listeningCalendar(days, now = new Date()) {
    const counts = new Map();
    for (const day of days) {
      if (!day.date) continue;
      for (const group of day.groups) {
        counts.set(day.date, (counts.get(day.date) || 0) + (group.listens ?? group.tracks.length));
      }
    }
    const weeks = 26;
    const offset = (weeks - 1) * 7 + (now.getDay() + 6) % 7;
    const grid = h("div.activity-grid");
    const label = new Intl.DateTimeFormat("ru-RU", { day: "numeric", month: "long", year: "numeric" });
    const month = new Intl.DateTimeFormat("ru-RU", { month: "short" });
    const pad = n => String(n).padStart(2, "0");
    let total = 0;
    for (let i = 0; i <= offset; i++) {
      const date = new Date(now.getFullYear(), now.getMonth(), now.getDate() + i - offset, 12);
      const key = [date.getFullYear(), pad(date.getMonth() + 1), pad(date.getDate())].join("-");
      const count = counts.get(key);
      const detail = count == null ? "нет данных" : `прослушиваний — ${count}`;
      const hint = `${label.format(date)}, ${detail}`;
      total += count ?? 0;
      const level = count == null ? "unknown" : count > 30 ? 4 : count > 15 ? 3 : count > 5 ? 2 : count > 0 ? 1 : 0;
      const cell = h("div.activity-cell", { title: hint, role: "img", "aria-label": hint, "data-level": level });
      if (i % 7 === 0 && date.getDate() <= 7) {
        cell.append(h("span.activity-month", month.format(date).slice(0, 3)));
      }
      grid.append(cell);
    }
    if (!total) return null;
    return h("section.activity",
      h("div.activity-title", "Прослушивания за 26 недель", h("span", total.toLocaleString("ru-RU"))),
      grid,
      h("div.activity-key", h("span", "Контур — нет данных"), "Меньше",
        [0, 1, 2, 3, 4].map(level => h("i.activity-cell", { "data-level": level })), "Больше"));
  }

  // ---------- pages ----------
  const loaderPage = (load, render) => {
    const box = h("div.loader-box", V.loading());
    const run = async () => {
      box.replaceChildren(V.loading());
      try {
        box.replaceChildren(render(await load()));
      } catch (error) {
        box.replaceChildren(V.errorBanner(String(error), run));
      }
    };
    run();
    return box;
  };

  V.pages.history = () => loaderPage(() => V.invoke("history"), (days) => {
    const content = h("div.content", V.terminalHeader("История"));
    const calendar = listeningCalendar(days);
    if (calendar) content.append(calendar);
    const visibleDays = days.filter(day => day.groups.some(group => group.context || group.tracks.length));
    if (!calendar && !visibleDays.length) content.append(h("div.feed-empty", "История пуста"));
    for (const day of visibleDays) {
      content.append(V.terminalLabel(dayTitle(day.date)));
      for (const group of day.groups) {
        if (group.context) {
          content.append(h("button.history-context", { onclick: () => V.openContext(group.context) },
            `${KIND_TITLES[group.context.kind] || group.context.kind}: ${group.context.title}`));
        }
        if (group.tracks.length) content.append(V.trackList(group.tracks));
      }
    }
    return content;
  });

  V.pages.similar = ({ track }) => loaderPage(() => V.invoke("similar_tracks", { trackId: track.id }), (tracks) => h("div.content",
    V.terminalHeader("Похожие", `на: ${V.fullTitle(track).toLowerCase()} — ${track.artists.toLowerCase()}`),
    V.terminalActions(() => P.play(tracks), () => P.play([...tracks].sort(() => Math.random() - 0.5))),
    tracks.length ? V.trackList(tracks) : h("div.feed-empty", "Похожих не нашлось")));

  V.pages.about = ({ track }) => {
    const credits = h("div", h("div.feed-empty", "Загружаю…"));
    V.invoke("credits", { trackId: track.id }).then((list) => {
      credits.replaceChildren(...(list.length
        ? list.map((c) => aboutRow(c.title.toLowerCase(), c.value))
        : [h("div.feed-empty", "Яндекс не указал авторов")]));
    }).catch(() => credits.replaceChildren(h("div.feed-empty", "Яндекс не указал авторов")));
    return h("div.content",
      h("div.about-head", V.cover(track.cover, 300, "about-cover"),
        h("div", h("div.about-title", V.fullTitle(track)), h("div.about-artist", track.artists.toLowerCase()))),
      V.terminalLabel("релиз"),
      track.albumId ? h("button.about-link", { onclick: () => V.route.destination("album", { id: track.albumId }) },
        aboutRow("альбом", track.albumTitle || "—")) : null,
      track.durationMs ? aboutRow("длительность", V.time(track.durationMs / 1000)) : null,
      aboutRow("id", track.id),
      V.terminalLabel("авторы"),
      credits);
  };

  function aboutRow(label, value) {
    return h("div.about-row", h("div.about-label", label), h("div.about-value", value));
  }

  V.pages.addToPlaylist = ({ track }) => loaderPage(() => V.invoke("playlists"), (playlists) => {
    const own = playlists.filter((p) => p.id.startsWith(`${V.session?.uid}:`));
    return h("div.content",
      V.terminalHeader("В плейлист", V.fullTitle(track).toLowerCase()),
      h("button.playlist-row.new-row", { onclick: async () => {
        const title = await V.prompt("Новый плейлист", "", "Создать");
        if (!title) return;
        try {
          const created = await V.invoke("create_playlist", { title, public: false });
          await V.invoke("add_to_playlist", { id: created.id, trackId: track.id, albumId: track.albumId ?? null });
          V.sheet.close();
          V.toast(`Добавлено в «${created.title}»`);
          V.libraryLoad?.();
        } catch (error) {
          V.emit("error", String(error));
        }
      } }, h("div.new-plus", V.icon("plus")), h("span", "новый плейлист")),
      ...own.map((playlist) => h("button.playlist-row", { onclick: async (event) => {
        const row = event.currentTarget;
        row.disabled = true;
        row.append(h("span.spinner.small"));
        try {
          await V.invoke("add_to_playlist", { id: playlist.id, trackId: track.id, albumId: track.albumId ?? null });
          V.sheet.close();
          V.toast(`Добавлено в «${playlist.title}»`);
        } catch (error) {
          row.disabled = false;
          row.lastChild.remove();
          V.emit("error", String(error));
        }
      } }, V.cover(playlist.cover, 100), h("span", playlist.title), h("span.dim", `${playlist.trackCount} трк`))));
  });

  // ---------- share card (ShareCard.swift) ----------
  const BLOCKS = Array.from(" ▁▂▃▄▅▆▇█");
  const POSTER_W = 1080, POSTER_H = 1350, PAD = 64;

  /// The spectrum at the moment of sharing as 32 block characters; a calm line when silent.
  function frozenBars() {
    const bands = V.levels.bands || [];
    const live = bands.some((b) => b > 0.02) && P.isPlaying;
    return Array.from({ length: 32 }, (_, i) => {
      if (!live) return BLOCKS[1];
      const x = (i / 31) * (bands.length - 1);
      const a = bands[Math.floor(x)] || 0, b = bands[Math.ceil(x)] || 0;
      const v = a + (b - a) * (x - Math.floor(x)) + (Math.random() - 0.5) * 0.12;
      return BLOCKS[Math.min(8, Math.max(1, Math.round(v * 8)))];
    }).join("");
  }

  /// Fits text to `width` by shrinking the font, at most `lines` lines; returns the lines.
  function fitText(ctx, text, family, size, minSize, width, lines, weight = "") {
    const prefix = weight ? `${weight} ` : "";
    for (let s = size; s >= minSize; s -= 2) {
      ctx.font = `${prefix}${s}px ${family}`;
      const words = text.split(" ");
      const out = [];
      let line = "";
      for (const word of words) {
        const next = line ? `${line} ${word}` : word;
        if (ctx.measureText(next).width <= width) line = next;
        else { out.push(line); line = word; }
      }
      out.push(line);
      if (out.length <= lines && out.every((l) => ctx.measureText(l).width <= width)) return { lines: out, size: s };
    }
    return { lines: [text], size: minSize };
  }

  async function renderPoster(track) {
    const displayStack = '"Segoe UI Variable Display", "Segoe UI", system-ui, sans-serif';
    const canvas = document.createElement("canvas");
    canvas.width = POSTER_W;
    canvas.height = POSTER_H;
    const ctx = canvas.getContext("2d");
    const accent = getComputedStyle(document.documentElement).getPropertyValue("--acid").trim() || "#c6ff00";
    ctx.fillStyle = "#050506";
    ctx.fillRect(0, 0, POSTER_W, POSTER_H);
    ctx.textBaseline = "top";

    ctx.fillStyle = accent;
    ctx.font = "bold 30px ui-monospace, Consolas, monospace";
    ctx.fillText("Волна", PAD, PAD);

    const side = 600, x = (POSTER_W - side) / 2, y = PAD + 30 + 44;
    try {
      const data = await V.coverData(V.coverSize(track.cover, 1000));
      if (data) {
        const image = await V.loadImage(data);
        ctx.drawImage(image, x, y, side, side);
      }
    } catch (_) {
      ctx.fillStyle = "rgba(255,255,255,.06)";
      ctx.fillRect(x, y, side, side);
    }
    ctx.strokeStyle = "rgba(255,255,255,.2)";
    ctx.lineWidth = 2;
    ctx.strokeRect(x, y, side, side);

    let ty = y + side + 56;
    ctx.fillStyle = "#fff";
    const artist = fitText(ctx, track.artists, displayStack, 80, 40, POSTER_W - PAD * 2, 2, "800");
    ctx.font = `800 ${artist.size}px ${displayStack}`;
    for (const line of artist.lines) { ctx.fillText(line, PAD, ty); ty += artist.size * 1.12; }

    ctx.fillStyle = "rgba(255,255,255,.7)";
    const title = fitText(ctx, V.fullTitle(track).toLowerCase(), "ui-monospace, Consolas, monospace", 38, 24, POSTER_W - PAD * 2, 2);
    ctx.font = `500 ${title.size}px ui-monospace, Consolas, monospace`;
    ty += 10;
    for (const line of title.lines) { ctx.fillText(line, PAD, ty); ty += title.size * 1.25; }

    ctx.fillStyle = accent;
    ctx.globalAlpha = 0.9;
    ctx.font = "40px ui-monospace, Consolas, monospace";
    ctx.textBaseline = "bottom";
    ctx.fillText(frozenBars(), PAD, POSTER_H - PAD);
    ctx.globalAlpha = 1;
    return canvas;
  }

  V.openShareCard = async (track) => {
    const preview = h("div.card-preview", V.loading());
    const copyBtn = h("button.btn-acid", { disabled: true }, V.icon("share"), "СКОПИРОВАТЬ");
    const saveBtn = h("button.btn-outline", { disabled: true }, V.icon("listPlus"), "СОХРАНИТЬ");
    V.sheet.open(h("div.sheet-page.share-card",
      h("button.sheet-close", { title: "Закрыть", "aria-label": "Закрыть", onclick: () => V.sheet.close() }, V.icon("xmark")),
      preview,
      h("div.t-actions", copyBtn, saveBtn)));
    const canvas = await renderPoster(track);
    const url = canvas.toDataURL("image/png");
    preview.replaceChildren(h("img", { src: url, alt: "" }));
    copyBtn.disabled = false;
    saveBtn.disabled = false;
    copyBtn.onclick = () => canvas.toBlob(async (blob) => {
      try {
        await navigator.clipboard.write([new ClipboardItem({ "image/png": blob })]);
        V.toast("Карточка скопирована");
      } catch (_) {
        V.toast("Не получилось скопировать");
      }
    }, "image/png");
    saveBtn.onclick = () => {
      const name = `volna-${(track.artists + " " + track.title).replace(/[\\/:*?"<>|]+/g, "").slice(0, 60)}.png`;
      h("a", { href: url, download: name }).click();
    };
  };

})(window.V);
