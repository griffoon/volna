// Desktop Wave Settings (WaveSettingsView.swift macOS parity): clean clickable chip groups + Reset + round X close.
"use strict";

(function (V) {
  const { h } = V;
  const P = V.player;

  V.openWaveSettings = function openWaveSettings() {
    let rows = [];
    const picks = {};
    const canvas = h("canvas.viz.on.ws-viz");
    const viz = window.Visualizer ? window.Visualizer.create(canvas) : null;
    viz?.setEffect(0);
    viz?.setCalm(V.calm());
    viz?.setCover(V.coverImage || null);
    viz?.setAccent(V.accentRGB);
    viz?.setPlaying(P.isPlaying);
    const offLevels = V.on("levels", (levels) => viz?.setLevels(levels));

    const summary = h("div.ws-summary", "КАК ОБЫЧНО");
    const groupsHost = h("div.ws-drums", V.loading());
    const stationsHost = h("div.ws-stations");

    const reset = h("button.ws-reset", {
      onclick: () => {
        for (const key of Object.keys(picks)) picks[key] = -1;
        renderGroups();
        renderSummary();
      },
    }, V.icon("refresh"), "Сбросить");

    const closeBtn = h("button.fs-close", {
      title: "Закрыть (Esc)",
      onclick: () => V.sheet.close(),
    }, V.icon("xmark"));

    const launch = h("button.ws-launch", {
      onclick: () => {
        const seeds = rows.map((row) => row.options[picks[row.key]]?.seed).filter(Boolean);
        P.setCharacterSeeds(seeds);
        V.sheet.close();
        P.startWave();
      },
    }, V.glyph("play", 15), h("span", "Запустить волну"));

    const page = h("div.ws",
      canvas,
      h("div.ws-fade"),
      h("div.ws-column",
        h("div.ws-top", reset, closeBtn),
        h("div.ws-head", h("div.ws-kicker", "> моя волна будет"), summary),
        groupsHost,
        stationsHost,
        launch));

    function renderSummary() {
      const parts = rows
        .map((row) => row.options[picks[row.key]]?.name?.toLowerCase())
        .filter(Boolean);
      summary.textContent = (parts.length ? parts.join(" | ") : "как обычно").toUpperCase();
    }

    function renderGroups() {
      groupsHost.replaceChildren(...rows.map((row) => {
        const current = picks[row.key] ?? -1;
        const chips = [
          h(`button.ws-opt-chip${current === -1 ? ".on" : ""}`, {
            onclick: () => { picks[row.key] = -1; renderGroups(); renderSummary(); },
          }, "любое"),
          ...row.options.map((opt, idx) => h(`button.ws-opt-chip${current === idx ? ".on" : ""}`, {
            onclick: () => { picks[row.key] = idx; renderGroups(); renderSummary(); },
          }, opt.name.toLowerCase())),
        ];
        return h("div.ws-chip-group", h("div.ws-group-label", row.title), h("div.ws-chip-flow", chips));
      }));
    }

    function render(settings) {
      rows = settings.rows;
      const saved = new Set(P.characterSeeds);
      for (const row of rows) picks[row.key] = row.options.findIndex((o) => saved.has(o.seed));
      renderGroups();
      if (settings.stations.length) {
        stationsHost.replaceChildren(
          h("div.ws-kicker", "> или сразу под занятие"),
          h("div.ws-chips", settings.stations.map((station) => h("button.ws-chip", {
            onclick: () => { V.sheet.close(); P.startWave([station.seed], station.name); },
          }, V.icon("radiowaves"), station.name.toLowerCase()))));
      }
      renderSummary();
    }

    V.invoke("wave_settings").then(render).catch((error) => groupsHost.replaceChildren(V.errorBanner(String(error), () => {
      V.sheet.close();
      V.openWaveSettings();
    })));

    V.sheet.open(page, { cls: "ws-sheet", onClose: () => { offLevels(); viz?.dispose(); } });
  };
})(window.V);
