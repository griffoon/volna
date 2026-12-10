// WebGL2 port of CoverVisualizer.swift (macOS parity):
// 6 effects: 0=Дым (centered silky nebula in 3 cover colors), 1=Аврора, 2=Пульс (Orb),
// 3=Лава, 4=Космос, 5=Рельеф (with optional 0/1 terminal mode).
(function () {
  const VERT = `#version 300 es
void main() {
  vec2 p = vec2(float((gl_VertexID << 1) & 2), float(gl_VertexID & 2));
  gl_Position = vec4(p * 2.0 - 1.0, 0.0, 1.0);
}`;

  const FRAG = `#version 300 es
precision highp float;
out vec4 outColor;
uniform vec2 uRes;
uniform vec2 uGrid;
uniform float uN;
uniform float uTime;
uniform float uBass;
uniform float uMid;
uniform float uHigh;
uniform float uKick;
uniform float uFlash;
uniform float uHasCover;
uniform float uEffect;
uniform float uAscii;
uniform float uCalm;
uniform vec3 uAccent;
uniform vec3 uCore;
uniform vec3 uGlow;
uniform vec3 uShade;
uniform sampler2D uCover;
uniform sampler2D uAtlas;

float hash21(vec2 p) {
  p = fract(p * vec2(123.34, 456.21));
  p += dot(p, p + 45.32);
  return fract(p.x * p.y);
}

float luma(vec3 c) { return dot(c, vec3(0.299, 0.587, 0.114)); }

float noise2(vec2 p) {
  vec2 i = floor(p), f = fract(p);
  vec2 w = f * f * (3.0 - 2.0 * f);
  return mix(mix(hash21(i), hash21(i + vec2(1.0, 0.0)), w.x),
             mix(hash21(i + vec2(0.0, 1.0)), hash21(i + vec2(1.0, 1.0)), w.x), w.y);
}

float fbm(vec2 p) {
  float v = 0.0, a = 0.5;
  for (int i = 0; i < 5; i++) {
    v += a * noise2(p);
    p = mat2(1.6, 1.2, -1.2, 1.6) * p;
    a *= 0.5;
  }
  return v;
}

float coverL(vec2 cuv, float t) {
  if (uHasCover < 0.5) {
    float r = length((cuv - 0.5) * vec2(uRes.x / uRes.y, 1.0));
    return 0.3 * (0.5 + 0.5 * sin(r * 20.0 - t * 2.0));
  }
  vec2 uv = (cuv - 0.5) * vec2(uRes.x / uRes.y, 1.0) + 0.5;
  return luma(texture(uCover, uv).rgb);
}

// 0: Дым — centered silky volumetric cloud in 3 cover colors
vec3 smoke(vec2 uv) {
  vec2 aspect = vec2(uRes.x / uRes.y, 1.0);
  vec2 p = (uv - vec2(0.5, 0.48)) * aspect * 2.35;
  float t = uTime * 0.16;
  vec2 q = vec2(fbm(p * 0.9 + vec2(t, t * 0.6)), fbm(p * 0.9 - vec2(t * 0.7, -t) + 3.1));
  vec2 r = vec2(fbm(p + 1.8 * q + vec2(1.7, 9.2) + t * 0.9),
                fbm(p + 1.8 * q + vec2(8.3, 2.8) - t * 0.7));
  float f = fbm(p + 2.1 * r);
  float breathe = 1.0 - 0.14 * uBass - 0.08 * uKick;
  float dist = length(p * vec2(0.95, 1.05)) * breathe;
  float mask = smoothstep(1.22, 0.08, dist + (f - 0.5) * 0.36);
  vec3 col = mix(uShade, uGlow, smoothstep(0.18, 0.78, f));
  col = mix(col, uCore, smoothstep(0.45, 0.95, length(q) * 0.8 + f * 0.35));
  col += uCore * pow(clamp(f, 0.0, 1.0), 2.8) * (0.35 + 0.45 * uBass);
  float glow = mask * (0.48 + 0.72 * f) * (0.85 + 0.25 * uBass);
  return col * glow;
}

// 1: Аврора — silky northern lights ribbons
vec3 aurora(vec2 uv) {
  vec2 p = (uv - 0.5) * vec2(uRes.x / uRes.y, 1.0);
  float t = uTime * 0.28;
  vec3 col = vec3(0.0);
  for (int i = 0; i < 4; i++) {
    float fi = float(i);
    float wave = sin(p.x * (2.4 + fi * 0.8) + t * (1.0 + fi * 0.22) + fbm(vec2(p.x * 1.4, t * 0.3 + fi)) * 2.2) * (0.16 + 0.07 * uBass);
    float d = abs(p.y - wave + (fi - 1.5) * 0.12);
    float band = exp(-d * (8.5 - uMid * 2.5));
    vec3 tint = (i == 0) ? uCore : ((i == 1) ? uGlow : ((i == 2) ? uShade : mix(uCore, uGlow, 0.5)));
    col += tint * band * (0.42 + 0.22 * uBass);
  }
  col *= smoothstep(1.35, 0.15, length(p));
  return col;
}

// 2: Пульс — glowing energy orb in the center
vec3 orb(vec2 uv) {
  vec2 p = (uv - 0.5) * vec2(uRes.x / uRes.y, 1.0);
  float t = uTime * 0.35;
  float r = length(p);
  float angle = atan(p.y, p.x);
  float wobble = fbm(vec2(cos(angle) * 1.6 + t, sin(angle) * 1.6 - t)) * 0.12;
  float radius = 0.22 + 0.09 * uBass + 0.05 * uKick + wobble;
  float core = exp(-abs(r - radius) * 16.0);
  float fill = smoothstep(radius + 0.14, 0.0, r);
  float halo = exp(-r * (3.2 - 0.7 * uBass));
  vec3 col = mix(uShade, uGlow, clamp(fill + 0.2, 0.0, 1.0));
  col = mix(col, uCore, clamp(core * 0.9 + fill * 0.4, 0.0, 1.0));
  return col * (halo * 0.75 + core * (0.65 + 0.4 * uBass));
}

// 3: Лава — smooth liquid metaballs flowing in cover colors
vec3 lava(vec2 uv) {
  vec2 p = (uv - 0.5) * vec2(uRes.x / uRes.y, 1.0) * 1.7;
  float t = uTime * 0.26;
  float field = 0.0;
  vec3 accum = vec3(0.0);
  for (int i = 0; i < 5; i++) {
    float fi = float(i);
    vec2 c = vec2(
      sin(t * (0.55 + fi * 0.13) + fi * 1.7) * 0.62,
      cos(t * (0.48 + fi * 0.17) + fi * 2.3) * 0.48
    );
    float rad = 0.24 + 0.06 * sin(t + fi) + 0.06 * uBass;
    float d = length(p - c);
    float w = (rad * rad) / (d * d + 0.035);
    field += w;
    vec3 tint = (i % 3 == 0) ? uCore : ((i % 3 == 1) ? uGlow : uShade);
    accum += tint * w;
  }
  vec3 col = accum / max(field, 0.001);
  float mask = smoothstep(0.65, 1.55, field);
  float soft = smoothstep(0.25, 1.2, field) * 0.45;
  return col * (mask * 0.85 + soft) * smoothstep(1.5, 0.2, length(p));
}

// 4: Космос — soft neon spiral nebula from the center
vec3 cosmos(vec2 uv) {
  vec2 p = (uv - 0.5) * vec2(uRes.x / uRes.y, 1.0) * 2.1;
  float t = uTime * 0.22;
  float r = length(p);
  float a = atan(p.y, p.x);
  float swirl = a + r * 2.2 - t * 0.9;
  float arms = 0.5 + 0.5 * sin(swirl * 3.0 + fbm(p * 1.5 + t * 0.4) * 3.2);
  float neb = fbm(vec2(cos(swirl), sin(swirl)) * r * 1.4 + t * 0.25);
  float mask = smoothstep(1.35, 0.05, r);
  vec3 col = mix(uShade, uGlow, arms * 0.7 + neb * 0.3);
  col = mix(col, uCore, pow(arms * neb, 1.6) * (0.85 + 0.35 * uBass));
  float star = smoothstep(0.985, 1.0, hash21(floor(uv * 160.0))) * (0.35 + 0.45 * uHigh) * (1.0 - uCalm);
  return col * mask * (0.55 + 0.65 * neb) + mix(vec3(1.0), uCore, 0.4) * star;
}

void main() {
  vec2 uv = vec2(gl_FragCoord.x, uRes.y - gl_FragCoord.y) / uRes;
  int fx = int(uEffect + 0.5);
  if (fx == 0) { outColor = vec4(smoke(uv), 1.0); return; }
  if (fx == 1) { outColor = vec4(aurora(uv), 1.0); return; }
  if (fx == 2) { outColor = vec4(orb(uv), 1.0); return; }
  if (fx == 3) { outColor = vec4(lava(uv), 1.0); return; }
  if (fx == 4) { outColor = vec4(cosmos(uv), 1.0); return; }

  // 5: Рельеф — cover luminance as height (smooth or 0/1 terminal mode)
  vec2 grid = uGrid;
  vec2 g = uv * grid;
  vec2 cell = floor(g);
  vec2 cuv = (uAscii > 0.5) ? ((cell + 0.5) / grid) : uv;
  vec2 local = fract(g);
  vec2 c = cuv - 0.5;
  c.x += c.y * uMid * 0.05 * sin(uTime * 0.7);
  float h0 = coverL(cuv, uTime);
  vec2 warped = 0.5 + c * (1.0 - (0.08 * uBass + 0.05 * uKick) * h0);
  float l = coverL(warped, uTime);
  float hx = coverL(warped + vec2(1.0 / grid.x, 0.0), uTime);
  float hy = coverL(warped + vec2(0.0, 1.0 / grid.y), uTime);
  float light = clamp((l - hx) * 2.8 + (l - hy) * 2.8, -1.0, 1.0);
  l = clamp(l * (0.75 + 0.4 * uBass) + light * (0.25 + 0.4 * uBass), 0.0, 1.0);
  l *= smoothstep(1.25, 0.25, length((cuv - 0.5) * vec2(uRes.x / uRes.y, 1.0)));
  float hot = smoothstep(0.84, 1.0, l) * (0.4 + uBass * 0.5);
  vec3 col = mix(vec3(0.92), uAccent, clamp(hot, 0.0, 1.0));
  if (uAscii > 0.5) {
    float gi = floor(clamp(l, 0.0, 0.999) * uN);
    float m = texture(uAtlas, vec2((gi + local.x) / uN, local.y)).r;
    outColor = vec4(col * m * (0.35 + 0.85 * l), 1.0);
  } else {
    outColor = vec4(col * l * 0.85, 1.0);
  }
}`;

  const UNIFORMS = [
    "uRes", "uGrid", "uN", "uTime", "uBass", "uMid", "uHigh", "uKick", "uFlash",
    "uHasCover", "uEffect", "uAscii", "uCalm", "uAccent", "uCore", "uGlow", "uShade", "uCover", "uAtlas",
  ];
  const GLYPHS = [" ", ".", "0", "1"];
  const CELL = 6;
  const MAX_DPR = 1.5;
  const ACID = [0.776, 1.0, 0.239];
  const DEFAULT_SMOKE = { core: [1.0, 0.85, 0.15], glow: [0.95, 0.2, 0.75], shade: [0.35, 0.12, 0.8] };

  function compile(gl, type, source) {
    const shader = gl.createShader(type);
    gl.shaderSource(shader, source);
    gl.compileShader(shader);
    if (!gl.getShaderParameter(shader, gl.COMPILE_STATUS)) throw new Error(gl.getShaderInfoLog(shader));
    return shader;
  }

  function setTextureParams(gl, wrap) {
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.LINEAR);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, gl.LINEAR);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_S, wrap);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_T, wrap);
  }

  function makeAtlas() {
    const cellW = 32, cellH = 56;
    const canvas = document.createElement("canvas");
    canvas.width = cellW * GLYPHS.length;
    canvas.height = cellH;
    const ctx = canvas.getContext("2d");
    ctx.fillStyle = "#000";
    ctx.fillRect(0, 0, canvas.width, canvas.height);
    ctx.fillStyle = "#fff";
    ctx.font = `bold ${Math.round(cellH * 0.72)}px ui-monospace, "Cascadia Mono", Consolas, monospace`;
    ctx.textAlign = "center";
    ctx.textBaseline = "middle";
    GLYPHS.forEach((glyph, i) => ctx.fillText(glyph, i * cellW + cellW / 2, cellH / 2 + 2));
    return canvas;
  }

  /// Extracts 3 vivid, well-separated colors from the cover art (matching Theme.smokeColors on macOS).
  function smokePalette(image) {
    const V = window.V;
    const data = V.pixels(image, 32, 32);
    const buckets = 18;
    const weight = new Array(buckets).fill(0);
    const hues = new Array(buckets).fill(0);
    for (let i = 0; i < data.length; i += 4) {
      const [h, s, v] = V.rgbToHsv(data[i] / 255, data[i + 1] / 255, data[i + 2] / 255);
      if (s < 0.16 || v < 0.14) continue;
      const bucket = Math.min(buckets - 1, Math.floor(h * buckets));
      const w = (s * s + 0.15) * v;
      weight[bucket] += w;
      hues[bucket] += h * w;
    }
    const ranked = weight.map((_, i) => i).sort((a, b) => weight[b] - weight[a]);
    const first = ranked[0];
    if (!(weight[first] > 32 * 32 * 0.004)) return DEFAULT_SMOKE;
    const primary = hues[first] / weight[first];
    const dist = (a, b) => Math.min(Math.abs(a - b), buckets - Math.abs(a - b));
    const second = ranked.find((b) => b !== first && weight[b] > weight[first] * 0.12 && dist(b, first) >= 2);
    const secondary = second !== undefined ? hues[second] / weight[second] : (primary + 0.14) % 1;
    const third = ranked.find((b) => b !== first && b !== second && weight[b] > weight[first] * 0.08 && dist(b, first) >= 2 && (second === undefined || dist(b, second) >= 2));
    const tertiary = third !== undefined ? hues[third] / weight[third] : (primary + 0.82) % 1;
    return {
      core: V.hsvToRgb(primary, 0.82, 1.0),
      glow: V.hsvToRgb(secondary, 0.88, 0.92),
      shade: V.hsvToRgb(tertiary, 0.85, 0.52),
    };
  }

  const noop = { supported: false, setLevels() {}, setCover() {}, setEffect() {}, setAccent() {}, setPlaying() {}, setCalm() {}, setAscii() {}, dispose() {} };

  function create(canvas) {
    const gl = canvas.getContext("webgl2", { alpha: false, antialias: false, powerPreference: "high-performance" });
    if (!gl) return noop;
    const program = gl.createProgram();
    try {
      gl.attachShader(program, compile(gl, gl.VERTEX_SHADER, VERT));
      gl.attachShader(program, compile(gl, gl.FRAGMENT_SHADER, FRAG));
      gl.linkProgram(program);
      if (!gl.getProgramParameter(program, gl.LINK_STATUS)) throw new Error(gl.getProgramInfoLog(program));
    } catch (error) {
      console.warn("[viz] shader:", error);
      return noop;
    }
    gl.useProgram(program);
    gl.bindVertexArray(gl.createVertexArray());
    const u = Object.fromEntries(UNIFORMS.map((name) => [name, gl.getUniformLocation(program, name)]));

    const coverTex = gl.createTexture();
    gl.activeTexture(gl.TEXTURE0);
    gl.bindTexture(gl.TEXTURE_2D, coverTex);
    setTextureParams(gl, gl.MIRRORED_REPEAT);
    gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, 1, 1, 0, gl.RGBA, gl.UNSIGNED_BYTE, new Uint8Array([0, 0, 0, 255]));

    const atlasTex = gl.createTexture();
    gl.activeTexture(gl.TEXTURE1);
    gl.bindTexture(gl.TEXTURE_2D, atlasTex);
    setTextureParams(gl, gl.CLAMP_TO_EDGE);
    gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, gl.RGBA, gl.UNSIGNED_BYTE, makeAtlas());

    gl.uniform1i(u.uCover, 0);
    gl.uniform1i(u.uAtlas, 1);
    gl.uniform1f(u.uN, GLYPHS.length);

    const s = {
      target: { bass: 0, mid: 0, high: 0, beat: 0, kickStrength: 0, playing: false },
      playing: false,
      bass: 0, mid: 0, high: 0, kick: 0, flash: 0,
      lastBeat: 0, time: 0, last: performance.now(),
      hasCover: 0, smoke: DEFAULT_SMOKE, accent: ACID, effect: 0, ascii: 1, calm: false,
    };

    function step(now) {
      const dt = Math.min((now - s.last) / 1000, 0.05);
      s.last = now;
      const t = s.target;
      const live = s.playing && t.playing;
      const ease = (current, target, rate) => current + (target - current) * Math.min(1, dt * rate);
      // Silky-smooth audio damping (matches macOS CoverVisualizer)
      const k = s.calm ? 0.3 : 1.0;
      s.bass = ease(s.bass, live ? t.bass : 0, 5.5 * k);
      s.mid = ease(s.mid, live ? t.mid : 0, 4.5 * k);
      s.high = ease(s.high, live ? t.high : 0, 7.0 * k);
      s.kick *= Math.exp(-dt * 4.5);
      s.flash *= Math.exp(-dt * 6.0);
      s.time += dt * (s.playing ? 0.55 + s.bass * 0.45 : 0.16);
    }

    let cssW = canvas.clientWidth, cssH = canvas.clientHeight;
    const sizer = new ResizeObserver(([entry]) => {
      cssW = entry.contentRect.width;
      cssH = entry.contentRect.height;
    });
    sizer.observe(canvas);

    function draw() {
      const dpr = Math.min(window.devicePixelRatio || 1, MAX_DPR);
      const w = Math.max(1, Math.round(cssW * dpr));
      const h = Math.max(1, Math.round(cssH * dpr));
      if (canvas.width !== w || canvas.height !== h) {
        canvas.width = w;
        canvas.height = h;
      }
      gl.viewport(0, 0, w, h);
      gl.uniform2f(u.uRes, w, h);
      gl.uniform2f(u.uGrid, Math.max(8, Math.round(w / (CELL * dpr))), Math.max(8, Math.round(h / (CELL * 1.75 * dpr))));
      gl.uniform1f(u.uTime, s.time);
      gl.uniform1f(u.uBass, s.bass);
      gl.uniform1f(u.uMid, s.mid);
      gl.uniform1f(u.uHigh, s.high);
      gl.uniform1f(u.uKick, s.kick);
      gl.uniform1f(u.uFlash, s.calm ? 0 : s.flash);
      gl.uniform1f(u.uCalm, s.calm ? 1 : 0);
      gl.uniform1f(u.uAscii, s.ascii);
      gl.uniform1f(u.uHasCover, s.hasCover);
      gl.uniform1f(u.uEffect, s.effect);
      gl.uniform3fv(u.uAccent, s.accent);
      gl.uniform3fv(u.uCore, s.smoke.core);
      gl.uniform3fv(u.uGlow, s.smoke.glow);
      gl.uniform3fv(u.uShade, s.smoke.shade);
      gl.drawArrays(gl.TRIANGLES, 0, 3);
    }

    let disposed = false;
    function frame(now) {
      if (disposed) return;
      requestAnimationFrame(frame);
      const hidden = canvas.classList.contains("offscreen") || !canvas.classList.contains("on") || cssW < 2 || cssH < 2;
      if (hidden) {
        s.last = now;
        return;
      }
      step(now);
      draw();
    }
    requestAnimationFrame(frame);

    return {
      supported: true,
      dispose() {
        disposed = true;
        sizer.disconnect();
        gl.getExtension("WEBGL_lose_context")?.loseContext();
      },
      setPlaying(playing) { s.playing = playing; },
      setLevels(levels) {
        s.target = levels;
        if (levels.beat !== s.lastBeat) {
          s.lastBeat = levels.beat;
          if (s.playing) {
            s.kick = Math.max(s.kick, s.calm ? 0.12 * levels.kickStrength : 0.35 + 0.35 * levels.kickStrength);
            if (!s.calm) s.flash = Math.max(s.flash, 0.25 + 0.25 * levels.kickStrength);
          }
        }
      },
      setEffect(index) { s.effect = index; },
      setAscii(on) { s.ascii = on ? 1 : 0; },
      setCalm(calm) {
        s.calm = Boolean(calm);
        if (s.calm) s.flash = 0;
      },
      setAccent(rgb) { s.accent = rgb || ACID; },
      setCover(image) {
        if (!image) {
          s.hasCover = 0;
          s.smoke = DEFAULT_SMOKE;
          return;
        }
        gl.activeTexture(gl.TEXTURE0);
        gl.bindTexture(gl.TEXTURE_2D, coverTex);
        gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, gl.RGBA, gl.UNSIGNED_BYTE, image);
        s.hasCover = 1;
        try {
          s.smoke = smokePalette(image);
        } catch (_) {
          s.smoke = DEFAULT_SMOKE;
        }
      },
    };
  }

  window.Visualizer = {
    create,
    effects: [
      { title: "Дым", summary: "плавное сияющее облако в центре в цветах обложки" },
      { title: "Аврора", summary: "шелковистые световые волны полярного сияния" },
      { title: "Пульс", summary: "живая энергосфера в центре, мягко пульсирующая от баса" },
      { title: "Лава", summary: "плавные жидкие капли, перетекающие в цветах обложки" },
      { title: "Космос", summary: "мягкие неоновые волны и туманность из центра" },
      { title: "Рельеф", summary: "обложка в рельефе или терминальном режиме 0 и 1" },
    ],
  };
})();
