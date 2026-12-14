// macOS-parity Fullscreen Karaoke Player (with Vocal Separation inside the Lyrics card),
// Floating 264x264 Square Mini-Player, Dislike Undo Toast, and Track Share Menu.
"use strict";

(function (V) {
  const { h } = V;
  const P = V.player;

  // ---------- Dislike Undo Toast ----------
  let undoTimer = null;
  let undoEl = null;

  V.showDislikeUndo = (track) => {
    if (!track) return;
    undoEl?.remove();
    clearTimeout(undoTimer);
    const close = () => {
      clearTimeout(undoTimer);
      undoEl?.classList.remove("on");
      const ref = undoEl;
      setTimeout(() => ref?.remove(), 220);
      undoEl = null;
    };
    undoEl = h("div.undo-toast",
      h("span", `Не рекомендовать: ${V.fullTitle(track)}`),
      h("button", {
        onclick: () => {
          close();
          V.invoke("dislike", { trackId: track.id, albumId: track.albumId ?? null, remove: true })
            .catch(error => V.emit("error", String(error)));
        },
      }, "Отменить"));
    document.body.append(undoEl);
    requestAnimationFrame(() => undoEl?.classList.add("on"));
    undoTimer = setTimeout(close, 3500);
  };

  // ---------- Share Menu ----------
  V.openShareMenu = (anchor, track) => {
    if (!track) return;
    const url = V.trackLink(track);
    V.menu.open(anchor, [
      {
        label: "Скопировать ссылку",
        icon: "copy",
        action: async () => {
          await V.share(url);
        },
      },
      {
        label: "Карточка трека",
        icon: "share",
        action: () => V.openShareCard?.(track),
      },
    ]);
  };

  // ---------- Fullscreen Karaoke Player (MacFullscreenPlayerView parity) ----------
  let fsOverlay = null;

  V.openFullscreenPlayer = () => {
    if (fsOverlay) return;
    let showLyrics = false;
    let showVoice = false;
    let scrubbing = false;
    const appWindow = window.__TAURI__?.window?.getCurrentWindow?.();
    const fullscreen = appWindow?.isFullscreen().then(async already => {
      if (!already) await appWindow.setFullscreen(true);
      return !already;
    }).catch(V.logError);

    const canvas = h("canvas.viz.on");
    const viz = window.Visualizer ? window.Visualizer.create(canvas) : null;
    viz?.setEffect(V.vizEffect());
    viz?.setAscii(V.terminalAscii());
    viz?.setCalm(V.calm());
    viz?.setCover(V.coverImage || null);
    viz?.setAccent(V.accentRGB);
    viz?.setPlaying(P.isPlaying);

    // Top Bar: Clock + Visualizer picker + "текст" pill + Round X close
    const clockTime = h("span");
    const clockDate = h("span.date");
    const clockEl = h("div.fs-clock", clockTime, clockDate);
    function updateClock() {
      const now = new Date();
      clockTime.textContent = now.toLocaleTimeString("ru-RU", { hour: "2-digit", minute: "2-digit" });
      clockDate.textContent = now.toLocaleDateString("ru-RU", { weekday: "short", day: "numeric", month: "short" }).toLowerCase();
    }
    updateClock();
    const clockTimer = setInterval(updateClock, 15000);

    const vizLabel = h("span", (window.Visualizer?.effects[V.vizEffect()]?.title || "дым").toLowerCase());
    const vizBtn = h("button.fs-pill", {
      onclick: (e) => {
        const current = V.vizEffect();
        const items = (window.Visualizer?.effects || []).map((fx, i) => ({
          label: `${i === current ? "✓ " : ""}${fx.title}`,
          action: () => {
            V.store.set("visualizerEffect", i);
            V.viz?.setEffect(i);
            viz?.setEffect(i);
            vizLabel.textContent = fx.title.toLowerCase();
          },
        }));
        items.push("-");
        items.push({
          label: `${V.terminalAscii() ? "✓ " : ""}Терминальный режим (0 и 1)`,
          action: () => {
            const next = !V.terminalAscii();
            V.setTerminalAscii(next);
            viz?.setAscii(next);
          },
        });
        V.menu.open(e.currentTarget, items);
      },
    }, V.icon("sparkles"), vizLabel);

    const lyricsToggle = h("button.fs-pill", {
      onclick: () => {
        showLyrics = !showLyrics;
        fsOverlay.classList.toggle("with-lyrics", showLyrics);
        lyricsCard.hidden = !showLyrics;
        lyricsToggle.classList.toggle("on", showLyrics);
        if (showLyrics) loadCurrentLyrics();
      },
    }, V.icon("quote"), h("span", "текст"));

    const closeBtn = h("button.fs-close", {
      title: "Выйти (Esc)",
      onclick: () => close(),
    }, V.icon("xmark"));

    const topBar = h("div.fs-topbar", clockEl, h("div.fs-spacer"), vizBtn, lyricsToggle, closeBtn);

    // Left / Center Player Column
    const coverHost = h("div.fs-cover-host", V.coverDeck());
    const titleBtn = h("button.fs-title", {
      onclick: () => {
        if (P.current?.albumId) {
          close();
          V.route.destination("album", { id: P.current.albumId, title: P.current.albumTitle || "" });
        }
      },
    });
    const artistBtn = h("button.fs-artist", {
      onclick: () => {
        const a = P.current?.artistList?.[0];
        if (a) {
          close();
          V.route.destination("artist", { id: a.id, name: a.name });
        }
      },
    });

    const scrubInput = h("input", { type: "range", min: "0", max: "1", step: "0.25", value: "0" });
    const elapsedEl = h("span", "0:00");
    const durationEl = h("span", "0:00");
    scrubInput.addEventListener("pointerdown", () => { scrubbing = true; });
    scrubInput.addEventListener("input", () => { elapsedEl.textContent = V.time(Number(scrubInput.value)); });
    scrubInput.addEventListener("change", () => {
      scrubbing = false;
      P.seek(Number(scrubInput.value));
    });

    const dislikeBtn = h("button.mac-circle-btn", {
      title: "Не рекомендовать",
      onclick: () => {
        const t = P.current;
        if (!t) return;
        P.dislike(t);

      },
    }, V.icon("thumbsDown"));
    const prevBtn = h("button.mac-circle-btn", { title: "Предыдущий", onclick: () => P.previous() }, V.glyph("previous", 16));
    const playBtn = h("button.fs-play-big", { onclick: () => P.current ? P.togglePlay() : P.startWave() });
    const nextBtn = h("button.mac-circle-btn", { title: "Следующий", onclick: () => P.next() }, V.glyph("next", 16));
    const likeBtn = h("button.mac-circle-btn", { title: "Нравится", onclick: () => P.current && P.toggleLike(P.current) });

    const shuffleBtn = h("button.dock-icon-btn", { title: "Перемешать", onclick: () => P.toggleShuffle() }, V.icon("shuffle"));
    const volCtrl = V.volumeControl();
    const repeatBtn = h("button.dock-icon-btn", { title: "Повтор", onclick: () => P.cycleRepeat() });
    const shareBtn = h("button.dock-icon-btn", {
      title: "Поделиться",
      onclick: (e) => P.current && V.openShareMenu(e.currentTarget, P.current),
    }, V.icon("share"));

    const more = h("button.fs-pill", { title: "Действия с треком", onclick: e => {
      if (P.current) V.menu.open(e.currentTarget, V.trackMenu(P.current));
    } }, V.icon("ellipsis"));
    const sleep = h("button.fs-pill", { title: "Таймер сна", onclick: e => V.menu.open(e.currentTarget, V.sleepMenu()) }, V.icon("moon"));
    topBar.insertBefore(more, closeBtn);
    topBar.insertBefore(sleep, closeBtn);
    const playerCol = h("div.fs-player-col",
      coverHost,
      h("div.fs-titles", titleBtn, artistBtn),
      h("div.fs-scrub", scrubInput, h("div.fs-times", elapsedEl, durationEl)),
      h("div.fs-transport", dislikeBtn, prevBtn, playBtn, nextBtn, likeBtn),
      h("div.fs-bottom-row", shuffleBtn, volCtrl, repeatBtn, shareBtn));

    // Right Lyrics Card with integrated "отделить голос" button & VocalSlider inside!
    const lyricsView = V.createLyricsView();
    const lyricsScrollWrap = h("div.fs-lyrics-scroll", lyricsView);
    const vocalSliderHost = h("div");
    const vocalBar = h("div.fs-vocal-bar");
    const vocalFooter = h("div.fs-vocal-footer", vocalBar, vocalSliderHost);
    const lyricsCard = h("div.fs-lyrics-card", lyricsScrollWrap, vocalFooter);
    lyricsCard.hidden = true;

    function renderVocalFooter() {
      const level = V.vocalLevel ? V.vocalLevel() : 1;
      const active = level < 0.999;
      const st = V.vocalState ? V.vocalState() : { phase: "idle", progress: 0 };
      if (showVoice) {
        vocalBar.replaceChildren(
          h("span", { style: { display: "inline-flex", alignItems: "center", gap: "6px", fontWeight: "600", fontSize: "12px" } },
            V.icon(active ? "micSlash" : "mic"), "Отделение голоса"),
          h("div", { style: { display: "flex", alignItems: "center", gap: "8px" } },
            active ? h("button.mac-chip", {
              onclick: () => { V.setVocalLevel(1); showVoice = false; renderVocalFooter(); },
            }, "вернуть голос") : null,
            h("button.dock-icon-btn", {
              title: "Свернуть",
              onclick: () => { showVoice = false; renderVocalFooter(); },
            }, V.icon("chevronDown"))));
        if (!vocalSliderHost.firstChild) vocalSliderHost.replaceChildren(V.vocalControl());
        vocalSliderHost.hidden = false;
      } else {
        let statusText = "";
        if (active) {
          if (st.phase === "installing") statusText = `скачиваю модель… ${Math.round(st.progress * 100)}%`;
          else if (st.phase === "working") statusText = `отделяю голос… ${Math.round(st.progress * 100)}%`;
          else if (st.phase === "ready") statusText = "голос отделён";
          else if (st.phase === "failed") statusText = `ошибка: ${st.message}`;
          else statusText = "караоке активно";
        }
        vocalBar.replaceChildren(
          h("span", { style: { fontSize: "11.5px", color: "var(--acid)", opacity: "0.88" } }, statusText),
          h(`button.fs-pill${active ? ".on" : ""}`, {
            onclick: async () => {
              showVoice = true;
              if (!active && V.setVocalLevel) await V.setVocalLevel(0);
              renderVocalFooter();
            },
          }, V.icon(active ? "micSlash" : "mic"), h("span", active ? `голос ${Math.round(level * 100)}%` : "отделить голос")));
        vocalSliderHost.hidden = true;
      }
    }

    function loadCurrentLyrics() { lyricsView.load(P.current); }

    const body = h("div.fs-body", playerCol, lyricsCard);
    fsOverlay = h("div.fs-overlay", canvas, h("div.fs-vignette"), topBar, body);
    document.body.append(fsOverlay);
    document.body.classList.add("has-idle");
    requestAnimationFrame(() => fsOverlay?.classList.add("on"));

    let lastTrackId;
    function render() {
      const track = P.current;
      if (lastTrackId !== (track?.id || null)) {
        lastTrackId = track?.id || null;

        titleBtn.textContent = track ? V.fullTitle(track) : "Ничего не играет";
        artistBtn.textContent = track?.artists || "Волна";
        if (showLyrics) loadCurrentLyrics();
      }
      const liked = Boolean(track && P.isLiked(track));
      likeBtn.replaceChildren(V.icon(liked ? "heartFill" : "heart"));
      likeBtn.classList.toggle("liked", liked);
      playBtn.replaceChildren(P.isLoading ? h("span.spinner.dark") : V.glyph(P.isPlaying ? "pause" : "play", 24));
      shuffleBtn.classList.toggle("on", P.isShuffled);
      shuffleBtn.disabled = P.isWave;
      shuffleBtn.style.opacity = P.isWave ? "0.28" : "1";
      repeatBtn.replaceChildren(V.icon(P.repeatMode === "one" ? "repeatOne" : "repeat"));
      repeatBtn.classList.toggle("on", P.repeatMode !== "off");
      viz?.setPlaying(P.isPlaying);

    }

    const offPlayer = V.on("player", render);
    const offTrack = V.on("palette", rgb => {
      viz?.setCover(V.coverImage);
      viz?.setAccent(rgb);
    });
    const offLevels = V.on("levels", (l) => viz?.setLevels(l));
    const offVocals = V.on("vocals", renderVocalFooter);
    const offVocalLvl = V.on("vocal-level", renderVocalFooter);

    let raf = 0;
    function tick() {
      if (!fsOverlay) return;
      const dur = Math.max(P.duration || 0, 1);
      if (!scrubbing) {
        const cur = P.liveElapsed();
        scrubInput.max = String(dur);
        scrubInput.value = String(Math.min(cur, dur));
        elapsedEl.textContent = V.time(cur);
      }
      durationEl.textContent = V.time(P.duration || 0);
      if (showLyrics) lyricsView._tick();
      raf = requestAnimationFrame(tick);
    }
    raf = requestAnimationFrame(tick);

    V.closeFullscreen = close;

    function close() {
      if (!fsOverlay) return;
      const el = fsOverlay;
      fsOverlay = null;
      cancelAnimationFrame(raf);
      clearInterval(clockTimer);
      offPlayer(); offTrack(); offLevels(); offVocals(); offVocalLvl();
      V.closeFullscreen = null;
      fullscreen?.then(changed => { if (changed && !fsOverlay) appWindow.setFullscreen(false).catch(V.logError); });
      document.body.classList.remove("has-idle");
      el.classList.remove("on");
      setTimeout(() => { viz?.dispose(); el.remove(); }, 220);
    }

    render();
    renderVocalFooter();
  };

  // Override old idle/player openers so every trigger uses the unified macOS Fullscreen Player
  V.openIdle = V.openFullscreenPlayer;
  V.openPlayer = V.openFullscreenPlayer;

  // ---------- Floating Square Mini-Player (264x264) ----------
  let miniActive = false;
  let miniFloating = true;
  let miniEl = null;
  let miniRaf = 0;
  let resizing = false;
  let offMiniPlayer = null;

  V.toggleMiniPlayer = async (enable) => {
    if (V.sheet.top) return;
    const next = enable === undefined ? !miniActive : Boolean(enable);
    if (next === miniActive || resizing) return;
    resizing = true;
    try {
      await V.invoke("set_mini_player", { enable: next, floating: miniFloating });
    } catch (e) {
      V.emit("error", String(e));
      return;
    } finally { resizing = false; }
    miniActive = next;
    document.body.classList.toggle("mini-mode", next);
    if (next) {
      const coverHost = h("div.mini-sq-cover");
      const pinBtn = h(miniFloating ? "button.mini-sq-btn.on" : "button.mini-sq-btn", {
        title: "Поверх всех окон", "aria-pressed": String(miniFloating),
        onclick: async (e) => {
          e.stopPropagation();
          const floating = !miniFloating;
          pinBtn.disabled = true;
          try {
            await V.invoke("set_mini_floating", { floating });
            miniFloating = floating;
            pinBtn.classList.toggle("on", floating);
            pinBtn.setAttribute("aria-pressed", String(floating));
          } catch (error) { V.emit("error", String(error)); }
          finally { pinBtn.disabled = false; }
        },
      }, V.icon("pin"));
      const expandBtn = h("button.mini-sq-btn", {
        title: "Развернуть окно",
        onclick: (e) => { e.stopPropagation(); V.toggleMiniPlayer(false); },
      }, V.icon("expand"));
      const prevBtn = h("button.mini-sq-btn", { onclick: (e) => { e.stopPropagation(); P.previous(); } }, V.glyph("previous", 13));
      const playBtn = h("button.mini-sq-play", { onclick: (e) => { e.stopPropagation(); P.current ? P.togglePlay() : P.startWave(); } });
      const nextBtn = h("button.mini-sq-btn", { onclick: (e) => { e.stopPropagation(); P.next(); } }, V.glyph("next", 13));
      const like = h("button.mini-sq-btn", { title: "Нравится", onclick: () => P.toggleLike(P.current) });
      const dislike = h("button.mini-sq-btn", { title: "Не рекомендовать", onclick: () => P.dislike(P.current) }, V.icon("thumbsDown"));
      const titleEl = h("div.mini-sq-title", { "data-tauri-drag-region": "" });
      const artistEl = h("div.mini-sq-artist", { "data-tauri-drag-region": "" });
      const progressFill = h("div.mini-sq-progress-fill");
      let desiredSide = 264, resizeFrame = 0, inFlight = false;
      const sendSize = async () => {
        resizeFrame = 0;
        if (inFlight || !miniActive) return;
        const side = desiredSide;
        inFlight = true;
        try { await V.invoke("resize_mini_player", { side }); } catch (e) { V.logError(e); }
        finally {
          inFlight = false;
          if (miniActive && desiredSide !== side) resizeFrame = requestAnimationFrame(sendSize);
        }
      };
      const requestSize = side => {
        desiredSide = Math.max(220, Math.min(420, Math.round(side)));
        if (!resizeFrame && !inFlight) resizeFrame = requestAnimationFrame(sendSize);
      };
      const resizeHandle = h("button.mini-resize", { title: "Изменить размер мини-плеера", "aria-label": "Изменить размер мини-плеера; плюс и минус", type: "button" });
      let drag = null;
      resizeHandle.addEventListener("pointerdown", e => {
        e.preventDefault(); e.stopPropagation();
        drag = { x: e.screenX, y: e.screenY, side: window.innerWidth };
        resizeHandle.setPointerCapture(e.pointerId);
      });
      resizeHandle.addEventListener("pointermove", e => {
        if (!drag) return;
        const dx = e.screenX - drag.x, dy = e.screenY - drag.y;
        requestSize(drag.side + (Math.abs(dx) >= Math.abs(dy) ? dx : dy));
      });
      resizeHandle.addEventListener("pointerup", () => { drag = null; });
      resizeHandle.addEventListener("pointercancel", () => { drag = null; });
      resizeHandle.addEventListener("keydown", e => {
        if (["+", "=", "-", "_"].includes(e.key)) {
          e.preventDefault(); e.stopPropagation(); requestSize(desiredSide + (e.key === "+" || e.key === "=" ? 10 : -10));
        }
      });

      miniEl = h("div.mini-square",
        coverHost,
        h("div.mini-sq-hud", { "data-tauri-drag-region": "" },
          h("div.mini-sq-top", { "data-tauri-drag-region": "" }, pinBtn, expandBtn),
          h("div.mini-sq-center", { "data-tauri-drag-region": "" }, dislike, prevBtn, playBtn, nextBtn, like),
          h("div.mini-sq-meta", { "data-tauri-drag-region": "" }, titleEl, artistEl)),
        h("div.mini-sq-progress", progressFill), resizeHandle);

      let swipe = 0, consumed = false, lastWheel = 0;
      miniEl.addEventListener("wheel", (e) => {
        e.preventDefault();
        if (Math.abs(e.deltaX) > Math.abs(e.deltaY)) {
          if (e.timeStamp - lastWheel > 180) { swipe = 0; consumed = false; }
          lastWheel = e.timeStamp;
          swipe += e.deltaX;
          if (!consumed && Math.abs(swipe) > 60) {
            consumed = true;
            swipe > 0 ? P.next() : P.goBack();
          }
        } else {
          V.nudgeVolume(e.deltaY < 0 ? 0.05 : -0.05);
        }
      }, { passive: false });

      let lastId = null;
      const renderMini = () => {
        const track = P.current;
        if (lastId !== (track?.id || null)) {
          lastId = track?.id || null;
          coverHost.replaceChildren(V.cover(track?.cover, 400, "mini-sq-cover"));
        }
        like.replaceChildren(V.icon(P.isLiked(track) ? "heartFill" : "heart"));
        titleEl.textContent = track ? V.fullTitle(track) : "Волна";
        artistEl.textContent = track?.artists || "Нажми play";
        playBtn.replaceChildren(V.glyph(P.isPlaying ? "pause" : "play", 18));
      };
      offMiniPlayer = V.on("player", renderMini);
      renderMini();

      const tick = () => {
        if (!miniActive) return;
        const pct = P.duration > 0 ? Math.min(100, Math.max(0, (P.liveElapsed() / P.duration) * 100)) : 0;
        progressFill.style.width = `${pct}%`;
        miniRaf = requestAnimationFrame(tick);
      };
      miniRaf = requestAnimationFrame(tick);
      document.body.append(miniEl);
    } else {
      cancelAnimationFrame(miniRaf);
      offMiniPlayer?.();
      offMiniPlayer = null;
      miniEl?.remove();
      miniEl = null;
    }
  };
})(window.V);
