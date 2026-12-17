// macOS-parity Fullscreen Karaoke Player with independent voice controls,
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

  let previousWindow = null;
  let windowChange = Promise.resolve();

  V.openFullscreenPlayer = () => {
    if (fsOverlay) return;
    let showLyrics = false;
    let lyricsRequest = 0;
    let scrubbing = false;
    const appWindow = window.__TAURI__?.window?.getCurrentWindow?.();
    // The player fills the WebView. Only an explicit menu action changes the OS window.
    let fullscreen = false;
    function changeMode(action) {
      windowChange = windowChange.then(action).catch(error => {
        V.logError(error);
        V.toast("Не удалось изменить размер окна");
      });
      return windowChange;
    }
    async function setFullscreen(enabled) {
      await appWindow.setFullscreen(enabled);
      fullscreen = enabled;
    }
    async function togglePortrait() {
      if (fullscreen) await setFullscreen(false);
      const maximized = await appWindow.isMaximized();
      if (maximized) await appWindow.unmaximize();
      if (previousWindow) {
        await appWindow.setSize(previousWindow.size);
        await appWindow.setPosition(previousWindow.position);
        if (previousWindow.maximized) await appWindow.maximize();
        previousWindow = null;
        return;
      }

      const position = await appWindow.outerPosition();
      const size = await appWindow.innerSize();
      const scale = await appWindow.scaleFactor();
      const outer = await appWindow.outerSize();
      const area = (await window.__TAURI__.window.currentMonitor())?.workArea;
      const frameHeight = outer.height - size.height;
      const available = area ? Math.floor((area.size.height - frameHeight) / scale) : 652;
      const height = Math.max(600, Math.min(652, available));
      const { LogicalSize, PhysicalPosition } = window.__TAURI__.dpi;
      previousWindow = { size, position, maximized };
      await appWindow.setSize(new LogicalSize(360, height));
      if (area) {
        const resized = await appWindow.outerSize();
        const fit = (axis, length) => {
          const center = position[axis] + (outer[length] - resized[length]) / 2;
          const limit = area.position[axis] + area.size[length] - resized[length];
          return Math.round(Math.max(area.position[axis], Math.min(center, limit)));
        };
        await appWindow.setPosition(new PhysicalPosition(fit("x", "width"), fit("y", "height")));
      }
    }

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
      title: "Визуализатор",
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

    const lyricsLabel = h("span", "Текст");
    const lyricsToggle = h("button.fs-pill", {
      "aria-pressed": "false",
      onclick: () => {
        showLyrics = !showLyrics;
        loadCurrentLyrics();
      },
    }, V.icon("quote"), lyricsLabel);

    const voiceToggle = h("button.fs-pill.fs-mic", {
      title: "Отделение голоса", "aria-label": "Отделение голоса", "aria-expanded": "false",
      onclick: () => setVoiceOpen(vocalPanel.hidden),
    }, V.icon("mic"));
    const vocalAction = h("button.mac-chip", {
      onclick: () => V.setVocalLevel(V.vocalLevel() < 0.999 ? 1 : 0),
    });
    const vocalPanel = h("div.fs-vocal-panel", { hidden: true },
      h("div.fs-vocal-bar", h("strong", "Отделение голоса"), vocalAction), V.vocalControl());
    function setVoiceOpen(open) {
      vocalPanel.hidden = !open;
      voiceToggle.setAttribute("aria-expanded", String(open));
      if (open) vocalAction.focus();
    }
    function renderVoice() {
      const active = V.vocalLevel() < 0.999;
      vocalAction.textContent = active ? "Вернуть голос" : "Отделить голос";
      voiceToggle.classList.toggle("on", active);
      voiceToggle.replaceChildren(V.icon(active ? "micSlash" : "mic"));
    }

    const closeBtn = h("button.fs-close", {
      title: "Выйти (Esc)",
      onclick: () => close(),
    }, V.icon("xmark"));

    const topBar = h("div.fs-topbar", clockEl, h("div.fs-spacer"), vizBtn, voiceToggle, lyricsToggle, closeBtn, vocalPanel);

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

    const more = h("button.fs-pill", {
      title: "Действия с треком и настройки звука", "aria-label": "Ещё",
      onclick: () => V.menu.open(more, [
        ...(appWindow ? [
          { label: previousWindow ? "Вернуть размер окна" : "Узкое окно", icon: "phone", action: () => changeMode(togglePortrait) },
          { label: fullscreen ? "Выйти из полноэкранного режима" : "На весь экран", icon: "expand", action: () => changeMode(() => setFullscreen(!fullscreen)) },
          "-",
        ] : []),
        { label: "Очередь", icon: "list", action: V.openQueue },
        { label: "Эквалайзер", icon: "sliders", action: V.openEqualizer },
        { label: "Скорость и реверберация", icon: "waveform", action: () => V.openSettings("sound") },
        { label: "Таймер сна", icon: "moon", action: () => V.menu.open(more, V.sleepMenu()) },
        { label: "Мини-плеер", icon: "pip", action: async () => { await close(); V.toggleMiniPlayer(true); } },
        ...(P.current ? ["-", ...V.trackMenu(P.current)] : []),
        "-",
        { label: "Устройства", icon: "speakers", action: () => V.route.destination("devices") },
        { label: "Настройки", icon: "gear", action: () => V.openSettings() },
      ]),
    }, V.icon("ellipsis"));
    topBar.insertBefore(more, closeBtn);
    const playerCol = h("div.fs-player-col",
      coverHost,
      h("div.fs-titles", titleBtn, artistBtn),
      h("div.fs-scrub", scrubInput, h("div.fs-times", elapsedEl, durationEl)),
      h("div.fs-transport", dislikeBtn, prevBtn, playBtn, nextBtn, likeBtn),
      h("div.fs-bottom-row", shuffleBtn, volCtrl, repeatBtn, shareBtn));

    const lyricsView = V.createLyricsView();
    const lyricsCard = h("div.fs-lyrics-card", h("div.fs-lyrics-scroll", lyricsView));
    lyricsCard.hidden = true;

    function setLyricsVisible(visible, label) {
      lyricsCard.hidden = !visible;
      fsOverlay.classList.toggle("with-lyrics", visible);
      lyricsToggle.classList.toggle("on", visible);
      lyricsToggle.setAttribute("aria-pressed", String(showLyrics));
      lyricsToggle.title = showLyrics ? "Выключить показ текста" : "Показать текст песни";
      lyricsLabel.textContent = label;
    }

    async function loadCurrentLyrics() {
      const request = ++lyricsRequest;
      if (!showLyrics || !P.current) return setLyricsVisible(false, "Текст");
      setLyricsVisible(!lyricsCard.hidden, "Загрузка…");
      const available = await lyricsView.load(P.current);
      if (request !== lyricsRequest || !fsOverlay) return;
      setLyricsVisible(Boolean(available), available ? "Текст" : "Нет текста");
    }

    const body = h("div.fs-body", playerCol, lyricsCard);
    fsOverlay = h("div.fs-overlay", canvas, h("div.fs-vignette"), topBar, body);
    fsOverlay.addEventListener("pointerdown", event => {
      if (!vocalPanel.contains(event.target) && !voiceToggle.contains(event.target)) setVoiceOpen(false);
    }, { capture: true });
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
        lyricsToggle.disabled = !track;
        titleBtn.title = titleBtn.textContent;
        artistBtn.title = artistBtn.textContent;
        loadCurrentLyrics();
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
    const offVocalLvl = V.on("vocal-level", renderVoice);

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
      if (!lyricsCard.hidden) lyricsView._tick();
      raf = requestAnimationFrame(tick);
    }
    raf = requestAnimationFrame(tick);

    V.closeFullscreen = () => {
      if (!vocalPanel.hidden) {
        setVoiceOpen(false);
        voiceToggle.focus();
      } else if (fullscreen) {
        return changeMode(() => setFullscreen(false));
      } else {
        return close();
      }
    };

    function close() {
      if (!fsOverlay) return;
      lyricsRequest++;
      const el = fsOverlay;
      fsOverlay = null;
      cancelAnimationFrame(raf);
      clearInterval(clockTimer);
      offPlayer(); offTrack(); offLevels(); offVocalLvl();
      V.closeFullscreen = null;
      document.body.classList.remove("has-idle");
      el.classList.remove("on");
      setTimeout(() => { viz?.dispose(); el.remove(); }, 220);
      return changeMode(() => fullscreen && setFullscreen(false));
    }

    render();
    renderVoice();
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
