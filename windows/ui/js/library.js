// Collection tab and the catalogue pages it and Search push (LibraryView.swift, AlbumView,
// ArtistView), plus the router that opens them in a tab or as a sheet (Router.swift).
"use strict";

(function (V) {
  const { h } = V;
  const P = V.player;

  // ---------- router ----------
  V.route = {
    /// Push a page inside the current tab (NavigationLink).
    push(kind, args) {
      V.nav.push(V.page(V.pages[kind](args), { back: true, title: args?.title || "" }));
    },
    /// Open from a menu or the player: the player steps aside and the page comes up as a sheet.
    destination(kind, args) {
      V.sheet.closeAll();
      V.closeFullscreen?.();
      if (!["devices", "addToPlaylist"].includes(kind)) return V.route.push(kind, args);
      const close = h("button.sheet-close", { onclick: () => V.sheet.close() }, V.icon("xmark"), "Закрыть");
      setTimeout(() => V.sheet.open(h("div.sheet-page", close, V.pages[kind](args))), 120);
    },
  };

  /// Loads data into a container, showing a spinner and a retry banner on failure.
  function loader(load, render) {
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
  }

  const shuffled = (list) => {
    const copy = [...list];
    for (let i = copy.length - 1; i > 0; i--) {
      const j = (Math.random() * (i + 1)) | 0;
      [copy[i], copy[j]] = [copy[j], copy[i]];
    }
    return copy;
  };

  V.showArtwork = (item, disc = false) => {
    const close = h("button.fs-close", { title: "Закрыть", onclick: () => V.sheet.close() }, V.icon("xmark"));
    const page = h("div.artwork-view", close);
    if (!disc) page.append(V.cover(item.cover, 1000));
    else {
      const record = h("div.art-disc", V.cover(item.cover, 600));
      const lid = h("div.art-lid", V.cover(item.cover, 600));
      const box = h("div.art-case", record, lid);
      let phase = 0, angle = 0, start = 0;
      const toggle = h("button.mac-pill-dark", { onclick: () => {
        phase = (phase + 1) % 3;
        box.classList.toggle("open", phase > 0); box.classList.toggle("out", phase === 2);
        toggle.textContent = ["Открыть коробку", "Достать диск", "Убрать диск"][phase];
      } }, "Открыть коробку");
      lid.onclick = () => toggle.click();
      const direction = e => {
        const rect = record.getBoundingClientRect();
        return Math.atan2(e.clientY - rect.y - rect.height / 2, e.clientX - rect.x - rect.width / 2);
      };
      record.onpointerdown = e => { if (phase === 1) toggle.click(); record.setPointerCapture(e.pointerId); start = direction(e); };
      record.onpointermove = e => {
        if (!record.hasPointerCapture(e.pointerId)) return;
        const now = direction(e); angle += now - start; start = now;
        record.style.rotate = angle + "rad";
      };
      page.append(box, toggle);
    }
    V.sheet.open(page);
  };

  const savedItems = new Map();
  async function collection(kind) {
    if (!savedItems.has(kind)) {
      const request = V.invoke("collection_items", { kind }).catch(e => {
        if (savedItems.get(kind) === request) savedItems.delete(kind);
        throw e;
      });
      savedItems.set(kind, request);
    }
    return savedItems.get(kind);
  }

  V.collectionAction = (action, kind, item) => {
    const key = action === "like" ? kind : action;
    const icon = action === "pin" ? "pin" : action === "like" ? "heart" : "clock";
    const labels = { like: ["В коллекцию", "В коллекции"], pin: ["Закрепить", "Закреплено"], presave: ["Пресейв", "Пресейв ✓"] };
    const btn = h("button.action-chip");
    let enabled = false;
    async function render() {
      btn.disabled = true;
      try {
        const items = await collection(key);
        enabled = items.some(x => action === "like" ? x === item.id : x.id === item.id && (action !== "pin" || x.kind === kind));
        btn.replaceChildren(V.icon(icon), labels[action][Number(enabled)]);
        btn.classList.toggle("on", enabled);
      } catch (e) {
        btn.replaceChildren(V.icon("refresh"), labels[action][0]);
        btn.title = String(e);
        btn.onclick = () => { btn.onclick = change; render(); };
      } finally { btn.disabled = false; }
    }
    async function change() {
      btn.disabled = true;
      try {
        await V.invoke("change_collection", { action, kind, id: item.id, enabled: !enabled });
        savedItems.delete(key);
        V.emit("collection-changed", key);
      } catch (e) { V.emit("error", String(e)); }
      finally { await render(); }
    }
    btn.onclick = change;
    V.onWhileAlive(btn, "collection-changed", k => { if (key === k) render(); });
    render();
    return btn;
  };

  // ---------- pages ----------
  V.pages = {
    genre({ tag, title }) {
      return loader(() => V.invoke("genre", { tag }), result => h("div.content",
        V.terminalHeader(title, tag),
        result.station && h("button.mac-pill-acid", { onclick: () => P.startWave([result.station], title) }, V.icon("waveform"), "Волна"),
        ...[["Плейлисты", result.playlists, V.playlistStack], ["Альбомы", result.albums, V.albumCard],
          ["Артисты", result.artists, V.artistCard]].filter(([, list]) => list.length)
          .flatMap(([name, list, card]) => [V.terminalLabel(name), V.shelf(list.map(card))])));
    },
    liked() {
      const header = V.terminalHeader("Мне нравится", "loading…");
      const actions = V.terminalActions(() => P.play(P.likedTracks), () => P.play(shuffled(P.likedTracks)));
      const listHost = h("div");
      const filter = h("input.search-input", { type: "search", placeholder: "Найти в любимых", oninput: () => render() });
      const render = () => {
        header.querySelector(".t-caption").textContent = `> ${P.likedTracks.length} трк`;
        const term = filter.value.trim().toLowerCase();
        const found = P.likedTracks.filter(t => (V.fullTitle(t) + " " + t.artists).toLowerCase().includes(term));
        listHost.replaceChildren(found.length ? V.trackList(found) : h("p", term ? "Ничего не нашлось" : "Пока нет любимых треков"));
      };
      render();
      const off = V.on("likes", () => (listHost.isConnected ? render() : off()));
      return h("div.content", header, actions, h("div.search-field", V.icon("search"), filter), listHost);
    },

    /// A playlist; the user's own ones can be renamed, made public or private, deleted, and
    /// tracks removed from them (PlaylistView.swift).
    playlist(playlist) {
      const host = h("div.content", V.loading());
      const isOwn = playlist.id.startsWith(`${V.session?.uid}:`);
      const [owner, kind] = playlist.id.split(":");
      let title = playlist.title;
      let page = null;

      async function load() {
        try {
          page = await V.invoke("playlist_page", { id: playlist.id });
          render();
        } catch (error) {
          host.replaceChildren(V.errorBanner(String(error), load));
        }
      }

      function render() {
        const tracks = page.tracks;
        const isPublic = page.visibility === "public";
        const chips = h("div.chip-row", V.collectionAction("pin", "playlist", playlist),
          !isOwn && V.collectionAction("like", "playlist", playlist),
          h("button.action-chip", { onclick: () => V.showArtwork(playlist) }, V.icon("expand"), "Обложка"),
          h("button.action-chip", { onclick: () => V.share(`https://music.yandex.ru/users/${owner}/playlists/${kind}`) },
            V.icon("share"), "поделиться"),
          isOwn ? h("button.action-chip", { onclick: (e) => V.menu.open(e.currentTarget, editMenu(isPublic)) }, V.icon("pencil"), "изменить") : null);
        host.replaceChildren(
          V.collectionHeader({
            kind: isOwn ? `playlist | ${isPublic ? "public" : "private"}` : "playlist",
            title, subtitle: `${tracks.length} трк`, cover: playlist.cover,
            play: () => P.play(tracks), shuffle: () => P.play(shuffled(tracks)),
          }),
          chips,
          V.trackList(tracks, {
            numbered: true,
            menuExtra: isOwn ? (index) => [{ label: "Убрать из плейлиста", icon: "trash", destructive: true, action: () => remove(index) }] : null,
          }));
      }

      function editMenu(isPublic) {
        return [
          { label: "Переименовать", icon: "pencil", action: async () => {
            const next = await V.prompt("Новое название", title);
            if (!next || next === title) return;
            try {
              await V.invoke("rename_playlist", { id: playlist.id, title: next });
              title = next;
              render();
              V.libraryLoad?.();
            } catch (error) { V.emit("error", String(error)); }
          } },
          { label: isPublic ? "Сделать приватным" : "Сделать публичным", icon: isPublic ? "lock" : "globe", action: async () => {
            try {
              await V.invoke("set_playlist_public", { id: playlist.id, public: !isPublic });
              page.visibility = isPublic ? "private" : "public";
              render();
            } catch (error) { V.emit("error", String(error)); }
          } },
          { label: "Удалить плейлист", icon: "trash", destructive: true, action: async () => {
            const sure = await V.confirm(`Удалить «${title}»?`, "Плейлист пропадёт и в официальном приложении.", "Удалить");
            if (!sure) return;
            try {
              await V.invoke("delete_playlist", { id: playlist.id });
              V.nav.pop();
              V.libraryLoad?.();
            } catch (error) { V.emit("error", String(error)); }
          } },
        ];
      }

      async function remove(index) {
        if (page.revision == null) return;
        const removed = page.tracks.splice(index, 1);
        render();
        try {
          page.revision = await V.invoke("remove_from_playlist", { id: playlist.id, index, revision: page.revision }) ?? page.revision;
          V.libraryLoad?.();
        } catch (error) {
          page.tracks.splice(index, 0, ...removed);
          render();
          V.emit("error", String(error));
        }
      }

      V.onWhileAlive(host, "playlist-renamed", p => {
        if (p.id === playlist.id) { title = p.title; if (page) render(); }
      });
      load();
      return host;
    },

    album({ id }) {
      return loader(() => V.invoke("album", { id }), ({ album, tracks }) => h("div.content",
        V.collectionHeader({
          kind: "album", title: album.title,
          subtitle: [album.artists, album.year].filter(Boolean).join(" | "), cover: album.cover,
          play: () => P.play(tracks), shuffle: () => P.play(shuffled(tracks)),
        }),
        h("div.chip-row", V.collectionAction("like", "album", album), V.collectionAction("pin", "album", album),
          h("button.action-chip", { onclick: () => P.startWave(["album:" + album.id], "Волна: " + album.title) }, V.icon("waveform"), "Волна по альбому"),
          h("button.action-chip", { onclick: () => V.showArtwork(album, true) }, V.icon("album"), "Посмотреть диск"),
          Date.parse(album.releaseDate) > Date.now() && V.collectionAction("presave", "album", album)),
        V.trackList(tracks, { numbered: true })));
    },

    artist({ id }) {
      return loader(() => V.invoke("artist", { id }), (page) => V.artistPage(page));
    },
  };

  V.playlistMenu = p => {
    const [owner, kind] = p.id.split(":");
    const menu = [{ label: "Поделиться", icon: "share", action: () => V.share(`https://music.yandex.ru/users/${owner}/playlists/${kind}`) }];
    if (owner !== String(V.session.uid)) return menu;
    async function change(remove) {
      try {
        if (remove) {
          if (!await V.confirm(`Удалить «${p.title}»?`, "Плейлист пропадёт и в Яндекс Музыке.", "Удалить")) return;
          await V.invoke("delete_playlist", { id: p.id });
        } else {
          const title = await V.prompt("Новое название", p.title);
          if (!title || title === p.title) return;
          await V.invoke("rename_playlist", { id: p.id, title });
          V.emit("playlist-renamed", { ...p, title });
        }
        await V.libraryLoad();
      } catch (e) { V.emit("error", String(e)); }
    }
    return [...menu, { label: "Переименовать", icon: "pencil", action: () => change(false) },
      { label: "Удалить", icon: "trash", destructive: true, action: () => change(true) }];
  };

  // ---------- cards ----------
  V.shelf = (items) => h("div.shelf", items);

  V.albumCard = (album) => h("button.album-card", { onclick: () => V.route.push("album", { id: album.id, title: album.title }) },
    V.cover(album.cover, 300),
    h("div.ac-title", album.title),
    h("div.ac-sub", (album.artists || "").split(", ")[0].toLowerCase()));

  V.artistCard = (artist) => h("button.artist-card", { onclick: () => V.route.push("artist", { id: artist.id, title: artist.name }) },
    V.cover(artist.cover, 200, "round"),
    h("div.ar-name", artist.name.toLowerCase()));

  /// A playlist as a playlist: its cover on a stack of sheets, the title and the count.
  V.playlistStack = (playlist) => h("button.pl-stack", { onclick: () => V.route.push("playlist", { ...playlist }) },
    h("div.pl-sheets", h("div.pl-sheet.d2"), h("div.pl-sheet.d1"), V.cover(playlist.cover, 400, "pl-cover")),
    h("div.pl-title", V.icon("list"), h("span", playlist.title)),
    h("div.pl-count", `${playlist.trackCount} трк`));

  // ---------- Collection tab ----------
  V.buildLibrary = function buildLibrary() {
    const kicker = h("div.lib-kicker");
    const stats = h("div.lib-stats");
    const header = h("div.lib-header", kicker, h("div.lib-title", "КОЛЛЕКЦИЯ"), stats);
    const wall = likedWall();
    const saved = h("div");
    async function renderSaved() {
      const [pins, presaves] = await Promise.all(["pin", "presave"].map(k => collection(k).catch(() => [])));
      const list = [...presaves.map(a => ({ ...a, kind: "album" })), ...pins];
      saved.replaceChildren();
      if (list.length) saved.append(V.terminalLabel("Под рукой"), V.shelf(list.map(item =>
        h("button.saved-cd", { onclick: () => V.route.push(item.kind, item) },
          V.cover(item.cover, 200), h("span", item.title)))));
    }
    V.on("collection-changed", renderSaved);
    renderSaved();
    const grid = h("div.pl-grid");
    const gridLabel = V.terminalLabel("плейлисты");
    let playlists = [];
    // "новый плейлист": a dashed sheet with a plus at the end of the grid.
    V.createPlaylist = async () => {
      const title = await V.prompt("Новый плейлист", "", "Создать");
      if (!title) return;
      try {
        await V.invoke("create_playlist", { title, public: false });
        await V.libraryLoad();
      } catch (error) { V.emit("error", String(error)); }
    };
    const newTile = h("button.pl-stack.pl-new", { onclick: V.createPlaylist },
      h("div.pl-sheets", h("div.pl-sheet.d2"), h("div.pl-sheet.d1"), h("div.pl-new-cover", V.icon("plus"))),
      h("div.pl-title", V.icon("plus"), h("span", "новый плейлист")),
      h("div.pl-count", "создать"));
    const historyRow = h("button.history-row", { onclick: () => V.route.push("history", { title: "История" }) },
      h("span.acid", "$"), h("span", "history --recent"), h("span.history-more", "история ›"));

    function renderStats() {
      kicker.textContent = `> ~/коллекция${V.session?.displayName ? ` | ${V.session.displayName.toLowerCase()}` : ""}`;
      const parts = [`${P.likedTracks.length} трк`];
      if (playlists.length) parts.push(`${playlists.length} плейл.`);
      stats.textContent = parts.join(" | ");
    }

    V.libraryLoad = async () => {
      renderStats();
      try {
        playlists = await V.invoke("playlists");
        V.emit("playlists", playlists);
        gridLabel.textContent = `// плейлисты | ${playlists.length}`;
        grid.replaceChildren(...playlists.map(V.playlistStack), newTile);
      } catch (error) {
        grid.replaceChildren(V.errorBanner(String(error), V.libraryLoad));
      }
      renderStats();
    };
    V.on("likes", () => { renderStats(); wall.render(); });

    return V.page(h("div.content.library", header, wall.el, saved, gridLabel, grid, historyRow));
  };

  /// "Мне нравится": three rows of liked covers drifting past each other in grey, a huge count,
  /// play and shuffle at hand. Clicking the block opens the full list.
  function likedWall() {
    const rows = [h("div.drift"), h("div.drift"), h("div.drift")];
    const count = h("div.lw-count", "----");
    const playBtn = h("button.lw-play", { title: "Играть «Мне нравится»", onclick: (e) => { e.stopPropagation(); P.play(P.likedTracks); } }, V.icon("playSmall"));
    const shuffleBtn = h("button.lw-shuffle", { title: "Перемешать", onclick: (e) => { e.stopPropagation(); P.play(shuffled(P.likedTracks)); } }, V.icon("shuffle"));
    const el = h("button.liked-wall", { onclick: () => V.route.push("liked", { title: "Мне нравится" }) },
      h("div.lw-rows", ...rows),
      h("div.lw-fade"),
      h("div.lw-bottom",
        h("div", h("div.lw-label", "// мне нравится"), count, h("div.lw-unit", "треков")),
        h("div.lw-buttons", shuffleBtn, playBtn)));

    const speeds = [14, -10, 8];
    function render() {
      const tracks = P.likedTracks;
      count.textContent = tracks.length ? String(tracks.length) : "----";
      const sets = [tracks.slice(0, 12), tracks.slice(12, 24), tracks.slice(0, 12).reverse()];
      rows.forEach((row, i) => {
        const list = sets[i].length ? sets[i] : tracks.slice(0, 12);
        // Two copies back to back so the strip loops seamlessly.
        const strip = h("div.drift-strip", ...[...list, ...list].map((t) => V.cover(t.cover, 150, "tile")));
        const width = Math.max(list.length, 1) * 72;
        strip.style.setProperty("--w", `${width}px`);
        strip.style.animationDuration = `${width / Math.abs(speeds[i])}s`;
        strip.style.animationDirection = speeds[i] > 0 ? "normal" : "reverse";
        row.replaceChildren(strip);
      });
    }
    render();
    return { el, render };
  }
})(window.V);
