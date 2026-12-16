// Mini player (tab bar accessory) and the full player sheet: PlayerViews.swift, LyricsView.swift,
// SwipeDeck.swift (CoverDeck) and AsciiCover.swift.
"use strict";

(function (V) {
  const { h } = V;
  const P = V.player;

  // ---------- cover deck (CoverDeck) ----------
  /// The cover as a card: it follows the pointer with a slight tilt, the neighbour slides in
  /// from the side, and letting go past the threshold switches tracks.
  V.coverDeck = function coverDeck({ size = null, onTap = null, kick = 0.035 } = {}) {
    const GAP = 28, THRESHOLD = 0.28;
    const deck = h("div.deck");
    if (size) deck.style.height = `${size}px`;
    const stage = h("div.deck-stage", onTap ? {
      tabindex: "0", role: "button", "aria-label": "Полноэкранный плеер",
      onkeydown: event => {
        if (!P.current || !["Enter", " "].includes(event.key)) return;
        event.preventDefault();
        onTap();
      },
    } : null);
    if (size) { stage.style.width = `${size}px`; stage.style.height = `${size}px`; }
    deck.append(stage);
    let card = null, peek = null, drag = 0, startX = 0, startY = 0, active = false, horizontal = null, lastX = 0, lastT = 0, velocity = 0;

    function makeCard(track, label) {
      const el = h("div.deck-card", V.cover(track?.cover, 600, "deck-cover"));
      if (label) el.append(h("div.deck-label", label));
      return el;
    }
    function render() {
      cancelSettle?.();
      clearTimeout(wheelTimer);
      cancelSettle = null;
      drag = 0;
      peek = null;
      stage.replaceChildren();
      card = makeCard(P.current, null);
      if (kick) V.kickBounce(card.firstChild, kick);
      stage.append(card);
      deck.classList.toggle("paused", !P.isPlaying);
    }
    function width() { return stage.offsetWidth || 300; }
    function layout() {
      const w = width();
      const progress = Math.min(Math.abs(drag) / w, 1);
      card.style.transform = `translateX(${drag}px) rotate(${(drag / w) * 7}deg) scale(${1 - 0.06 * progress})`;
      const want = drag < 0 ? P.nextTrack : drag > 0 ? P.previousTrack : null;
      if (want && (!peek || peek._id !== want.id)) {
        peek?.remove();
        peek = makeCard(want, drag < 0 ? "далее" : "назад");
        peek._id = want.id;
        stage.prepend(peek);
      } else if (!want && peek) {
        peek.remove();
        peek = null;
      }
      if (peek) {
        const x = drag < 0 ? drag + w + GAP : drag - w - GAP;
        peek.style.transform = `translateX(${x}px) scale(${0.9 + 0.1 * progress})`;
      }
    }
    let cancelSettle = null;
    let wheelOffset = 0, wheelTimer = 0, lastWheel = 0, wheelUsed = false;
    /// Springs the card to `target`; only when it has landed does the switch happen and the
    /// deck reset, so a late frame can never drag the old card back out.
    function settle(target, then) {
      cancelSettle?.();
      cancelSettle = V.animateValue(drag, target, target === 0 ? 0.35 : 0.28, (value) => {
        drag = value;
        layout();
      }, () => {
        cancelSettle = null;
        drag = 0;
        peek?.remove();
        peek = null;
        if (card) card.style.transform = "";
        then?.();
      });
    }

    deck.addEventListener("pointerdown", (event) => {
      if (!P.current || cancelSettle) return;
      active = true;
      horizontal = null;
      velocity = 0;
      startX = lastX = event.clientX;
      startY = event.clientY;
      lastT = performance.now();
      deck.setPointerCapture(event.pointerId);
    });
    deck.addEventListener("pointermove", (event) => {
      if (!active) return;
      const dx = event.clientX - startX, dy = event.clientY - startY;
      if (horizontal === null && Math.hypot(dx, dy) > 6) horizontal = Math.abs(dx) > Math.abs(dy);
      if (!horizontal) return;
      const now = performance.now();
      velocity = (event.clientX - lastX) / Math.max(1, now - lastT);
      lastX = event.clientX;
      lastT = now;
      move(dx);
    });

    function move(offset) {
      const blocked = (offset < 0 && !P.nextTrack && !P.isWave) || (offset > 0 && !P.previousTrack);
      drag = blocked ? offset * 0.25 : offset;
      layout();
    }

    function settleGesture(offset, flick = 0) {
      const w = width();
      if ((offset < -w * THRESHOLD || flick < -w * 0.6) && (P.nextTrack || P.isWave)) {
        settle(-(w + GAP), () => P.next());
      } else if ((offset > w * THRESHOLD || flick > w * 0.6) && P.previousTrack) {
        settle(w + GAP, () => P.goBack());
      } else {
        settle(0);
      }
    }

    deck.addEventListener("pointerup", () => {
      if (!active) return;
      active = false;
      if (horizontal) settleGesture(drag, velocity * 300);
      else if (horizontal === null) onTap?.();
    });
    deck.addEventListener("pointercancel", () => {
      active = false;
      if (drag) settle(0);
    });
    deck.addEventListener("wheel", event => {
      if (event.ctrlKey || Math.abs(event.deltaX) <= Math.abs(event.deltaY) || !P.current) return;
      event.preventDefault();
      if (event.timeStamp - lastWheel > 200) {
        wheelOffset = 0;
        wheelUsed = false;
      }
      lastWheel = event.timeStamp;
      if (active || cancelSettle || wheelUsed) return;
      const scale = event.deltaMode === WheelEvent.DOM_DELTA_LINE ? 16 : 1;
      wheelOffset -= event.deltaX * scale;
      move(wheelOffset);
      clearTimeout(wheelTimer);
      if (Math.abs(wheelOffset) >= width() * THRESHOLD) {
        wheelUsed = true;
        settleGesture(wheelOffset);
      } else {
        wheelTimer = setTimeout(() => { wheelOffset = 0; settle(0); }, 120);
      }
    }, { passive: false });

    // A real music video sits right on the cover (ClipBadge); only when one exists.
    const badge = h("button.clip-badge", { onclick: (e) => { e.stopPropagation(); if (P.current) V.openClip(P.current); } },
      V.icon("play"), "клип");
    badge.addEventListener("pointerdown", (e) => e.stopPropagation());
    badge.hidden = true;
    deck.append(badge);
    function checkClip() {
      const track = P.current;
      badge.hidden = true;
      if (!track || !V.clipFor) return;
      V.clipFor(track).then((clip) => { if (P.current?.id === track.id) badge.hidden = !clip.found; }).catch(() => {});
    }

    render();
    checkClip();
    const off = V.on("player", () => {
      if (!deck.isConnected) return off();
      const id = P.current?.id;
      if (id !== deck._shown) {
        deck._shown = id;
        checkClip();
        render();
        card.animate([{ opacity: 0, transform: "scale(.92)" }, { opacity: 1, transform: "scale(1)" }],
          { duration: V.springs.spring.ms, easing: V.springs.spring.easing });
      }
      deck.classList.toggle("paused", !P.isPlaying);
    });
    deck._shown = P.current?.id;
    return deck;
  };

  /// Changes the volume by `delta` and says where it landed.
  V.nudgeVolume = (delta) => {
    P.setVolume(Math.round((P.volume + delta) * 100) / 100);
    V.toast(`Громкость ${Math.round(P.volume * 100)}%`);
  };
  // ---------- lyrics (LyricsView) ----------
  const FOLLOW_RESUME_MS = 3000;
  const INTRO_THRESHOLD = 4;
  const SOFT_EDGE = 4;

  function lyricsView() {
    const scroll = h("div.lyrics-scroll");
    const el = h("div.lyrics", scroll);
    let lines = [], els = [], active = -2, userScrolling = false, resumeTimer = null, cancelFollow = null, intro = null;
    let programmatic = false;

    function setContent(found) {
      cancelFollow?.();
      clearTimeout(resumeTimer);
      userScrolling = false;
      scroll.scrollTop = 0;
      lines = [];
      els = [];
      active = -2;
      intro = null;
      scroll.replaceChildren();
      if (found === undefined) { scroll.append(V.loading()); return; }
      if (!found) {
        scroll.append(h("div.lyrics-none", V.icon("quote"), h("div", "Текста нет")));
        return;
      }
      const column = h("div.lyrics-column");
      if (found.kind === "synced") {
        lines = found.lines;
        if (lines[0] && lines[0].time > INTRO_THRESHOLD) {
          intro = breakDots();
          column.append(intro);
        }
        els = lines.map((line) => {
          const isBreak = !line.text.trim();
          const lineEl = isBreak ? breakDots() : h("button.lyric", line.text);
          lineEl.classList.add("lyric-line");
          if (!isBreak) {
            lineEl.addEventListener("click", () => {
              P.seek(line.time);
              userScrolling = false;
              follow(lines.indexOf(line), true);
            });
          }
          lineEl._break = isBreak;
          column.append(lineEl);
          return lineEl;
        });
      } else {
        column.append(h("div.lyrics-plain", found.text));
      }
      if (found.writers?.length) column.append(h("div.lyrics-credit", `Авторы: ${found.writers.join(", ")}`));
      if (found.source && found.source !== "yandex") column.append(h("div.lyrics-credit", `текст: ${found.source}`));
      scroll.append(column);
    }

    function breakDots() {
      return h("div.break-dots", h("i"), h("i"), h("i"));
    }

    function follow(index, force = false) {
      const target = els[index];
      if (!target || (userScrolling && !force)) return;
      const to = target.offsetTop - scroll.clientHeight * 0.28;
      cancelFollow?.();
      programmatic = true;
      cancelFollow = V.animateValue(scroll.scrollTop, Math.max(0, to), 0.6, (v) => { scroll.scrollTop = v; });
      setTimeout(() => { programmatic = false; }, 700);
    }

    scroll.addEventListener("wheel", () => {
      userScrolling = true;
      cancelFollow?.();
      clearTimeout(resumeTimer);
      resumeTimer = setTimeout(() => { userScrolling = false; follow(active, true); }, FOLLOW_RESUME_MS);
    }, { passive: true });

    function progress(start, end, now) {
      if (end <= start) return now >= start ? 1 : 0;
      return Math.min(Math.max((now - start) / (end - start), 0), 1);
    }

    /// The active line fills character by character in reading order; the rest blur by distance.
    function tick() {
      if (!lines.length) return;
      const now = P.liveElapsed();
      let current = -1;
      for (let i = 0; i < lines.length; i++) { if (lines[i].time <= now) current = i; else break; }
      if (intro) {
        intro.classList.toggle("on", current === -1);
        lightDots(intro, progress(0, lines[0].time, now));
      }
      if (current !== active) {
        active = current;
        els.forEach((lineEl, i) => {
          lineEl.classList.toggle("active", i === current);
          lineEl.classList.toggle("past", i < current);
          const distance = Math.abs(i - current);
          lineEl.style.filter = userScrolling ? "" : `blur(${Math.min(distance * 0.9, 3.5)}px)`;
          if (i !== current && !lineEl._break && lineEl._swept) {
            lineEl.textContent = lines[i].text;
            lineEl._swept = false;
          }
        });
        follow(current);
      }
      if (current >= 0) {
        const lineEl = els[current];
        const end = lines[current + 1] ? lines[current + 1].time : lines[current].time + 5;
        const p = progress(lines[current].time, end, now);
        if (lineEl._break) lightDots(lineEl, p);
        else sweep(lineEl, lines[current].text, p);
      }
    }

    function lightDots(dots, p) {
      Array.from(dots.children).forEach((dot, i) => dot.classList.toggle("lit", p > i / 3));
    }

    function sweep(lineEl, text, p) {
      const chars = Array.from(text);
      if (!lineEl._swept) {
        lineEl.replaceChildren(...chars.map((c) => h("span", c)));
        lineEl._swept = true;
      }
      const lit = p * (chars.length + SOFT_EDGE);
      const spans = lineEl.children;
      for (let i = 0; i < spans.length; i++) {
        const amount = Math.min(Math.max((lit - i) / SOFT_EDGE, 0), 1);
        spans[i].style.opacity = String(0.3 + 0.7 * amount);
      }
    }

    let request = 0;
    el.load = async track => {
      const current = ++request;
      if (!track) { setContent(null); return false; }
      setContent(undefined);
      try {
        const found = await V.invoke("get_lyrics", { trackId: track.id, title: track.title, artist: track.artists, durationMs: track.durationMs || 0 });
        if (current !== request) return;
        const available = found?.kind === "synced"
          ? found.lines.some(line => line.text.trim()) : Boolean(found?.text?.trim());
        setContent(available ? found : null);
        return available;
      } catch (_) {
        if (current === request) { setContent(null); return false; }
      }
    };
    el._tick = tick;
    void programmatic;
    return el;
  }

  V.sleepMenu = function () {
    const items = [];
    if (P.sleepTimer) {
      items.push({ header: P.sleepTimer.kind === "end"
        ? "Выключится после трека"
        : `Выключится в ${new Date(P.sleepTimer.at).toLocaleTimeString("ru-RU", { hour: "2-digit", minute: "2-digit" })}` });
      items.push({ label: "Отменить таймер", icon: "xmark", destructive: true, action: () => P.setSleepTimer(null) });
      items.push("-");
    }
    items.push({ header: "Таймер сна" });
    for (const minutes of [15, 30, 45, 60, 90]) {
      items.push({ label: `${minutes} мин`, action: () => P.setSleepTimer({ kind: "at", at: Date.now() + minutes * 60000 }) });
    }
    items.push({ label: "В конце трека", icon: "clock", action: () => P.setSleepTimer({ kind: "end" }) });
    return items;
  };

  V.createLyricsView = lyricsView;
  /// HUD line like FLAC | 1411 kbps.
  V.streamLabel = (stream) => {
    if (!stream) return "--";
    const name = stream.codec.replace("-mp4", "").toUpperCase();
    return stream.kbps ? `${name} | ${stream.kbps} kbps` : name;
  };
})(window.V);
