// Desktop Wave Home (MacWaveView.swift parity): compact rounded hero card with WebGL2 visualizer,
// hover-expand cover, Like/Dislike/Share, quick character chips, and HomeSections feed below.
"use strict";

(function (V) {
  const { h } = V;
  const P = V.player;
  const MY_WAVE = "Моя волна";

  V.buildWave = function buildWave() {
    let characters = [];

    const canvas = h("canvas.viz.on", { id: "viz" });
    V.viz = window.Visualizer ? window.Visualizer.create(canvas) : null;
    V.viz?.setEffect(V.vizEffect());
    V.viz?.setAscii(V.terminalAscii());
    V.viz?.setCalm(V.calm());
    V.on("calm", (on) => V.viz?.setCalm(on));
    V.on("ascii", (on) => V.viz?.setAscii(on));

    const badge = h("span.mac-wave-badge", "Моя волна");
    const tuneBtn = h("button.mac-wave-tune", {
      title: "Настроить волну", "aria-label": "Настроить волну",
      onclick: () => V.openWaveSettings(),
    }, V.icon("sliders"), h("span.action-label", "Настроить волну"));

    const coverHost = h("div.hero-cover-wrap", { title: "Открыть полноэкранный плеер" },
      V.coverDeck({ onTap: () => V.openPlayer() }),
      h("div.cover-expand-hover", V.icon("expand")));

    const artistBtn = h("button.mac-wave-artist", {
      onclick: () => {
        const a = P.current?.artistList?.[0];
        if (a) V.route.destination("artist", { id: a.id, name: a.name });
      },
    }, "Моя волна");
    const trackBtn = h("button.mac-wave-track", {
      onclick: () => {
        if (P.current?.albumId) V.route.destination("album", { id: P.current.albumId, title: P.current.albumTitle || "" });
      },
    }, "Нажми «Слушать», чтобы запустить поток");

    const playBtn = h("button.mac-pill-acid", {
      onclick: () => (P.current ? P.togglePlay() : P.startWave()),
    });
    const waveBtn = h("button.mac-pill-dark", {
      title: "Моя волна", "aria-label": "Моя волна",
      onclick: () => P.startWave(),
    }, V.icon("waveform"), h("span.action-label", "Волна"));
    const likeBtn = h("button.mac-circle-btn", {
      title: "Нравится",
      onclick: () => P.current && P.toggleLike(P.current),
    });
    const dislikeBtn = h("button.mac-circle-btn", {
      title: "Не рекомендовать",
      onclick: () => {
        const track = P.current;
        if (!track) return;
        P.dislike(track);
      },
    }, V.icon("thumbsDown"));
    const nextBtn = h("button.mac-circle-btn", {
      title: "Следующий трек",
      onclick: () => P.next(),
    }, V.glyph("next", 14));
    const shareBtn = h("button.mac-circle-btn", {
      title: "Поделиться",
      onclick: (e) => P.current && V.openShareMenu?.(e.currentTarget, P.current),
    }, V.icon("share"));

    const chips = h("div.mac-wave-chips");

    const hero = h("div.mac-wave-hero",
      canvas,
      h("div.mac-wave-scrim"),
      h("div.mac-wave-inner",
        coverHost,
        h("div.mac-wave-info",
          h("div.mac-wave-top", badge, tuneBtn),
          artistBtn,
          trackBtn,
          h("div.mac-wave-actions", playBtn, waveBtn, likeBtn, dislikeBtn, nextBtn, shareBtn),
          chips)));

    const feed = V.buildFeed();
    const page = h("div.page.mac-wave-page", hero, feed.el);
    V.waveScrollTop = () => { page.scrollTop = 0; };

    function render() {
      const track = P.current;
      const mode = P.isWave || !track ? MY_WAVE : "Сейчас играет";
      badge.textContent = P.isLoading ? "Загрузка трека…" : track && !P.isPlaying ? `${mode} · пауза` : mode;

      artistBtn.textContent = track?.artistList?.[0]?.name || track?.artists || MY_WAVE;
      trackBtn.textContent = track ? V.fullTitle(track) : "Нажми «Слушать», чтобы запустить поток";

      playBtn.title = P.isLoading ? "Загрузка…" : track ? (P.isPlaying ? "Пауза" : "Продолжить") : "Слушать";
      playBtn.setAttribute("aria-label", playBtn.title);
      playBtn.replaceChildren(
        P.isLoading ? h("span.spinner.dark.small") : V.glyph(track && P.isPlaying ? "pause" : "play", 13),
        h("span.action-label", playBtn.title));

      waveBtn.hidden = !track || P.isWave;
      const liked = Boolean(track && P.isLiked(track));
      likeBtn.replaceChildren(V.icon(liked ? "heartFill" : "heart"));
      likeBtn.classList.toggle("liked", liked);
      likeBtn.hidden = !track;
      dislikeBtn.hidden = !track;
      nextBtn.hidden = !track;
      shareBtn.hidden = !track;
      renderChips();
      V.viz?.setPlaying(P.isPlaying);
    }

    function renderChips() {
      if (!characters.length) { chips.hidden = true; return; }
      chips.hidden = false;
      const all = new Set(characters.map((c) => c.seed).filter(Boolean));
      const chosen = P.characterSeeds.filter((s) => all.has(s));
      chips.replaceChildren(...characters.slice(0, 5).map((option) => {
        const selected = option.seed ? chosen.includes(option.seed) : chosen.length === 0;
        return h(`button.mac-chip${selected ? ".on" : ""}`, {
          onclick: () => {
            const seeds = P.characterSeeds.filter((s) => !all.has(s));
            if (!option.unspecified && option.seed) seeds.push(option.seed);
            P.setCharacterSeeds(seeds);
            renderChips();
            P.startWave();
          },
        }, option.name.toLowerCase());
      }));
    }

    V.on("likes", render);
    V.on("player", render);
    V.on("levels", (levels) => V.viz?.setLevels(levels));

    V.waveLoad = async () => {
      feed.load();
      try { characters = await V.invoke("wave_characters"); } catch (_) { characters = []; }
      render();
    };

    render();
    return page;
  };
})(window.V);
