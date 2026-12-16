// Soft scan sounds, made in the browser (no audio files).
// scanSound(true): a gentle two-note glass chime with a tiny bubble "pop" up front.
// scanSound(false): a low, soft muted tap for a miss.
(function () {
  let ctx = null, bus = null;
  const A = window.AudioContext || window.webkitAudioContext;
  function ready() {
    if (!A) return null;
    if (!ctx) {
      try {
        // iPhone: play scan sounds briefly over other audio instead of only in ringer mode
        if (navigator.audioSession) navigator.audioSession.type = "transient";
      } catch (e) {}
      ctx = new A();
      // warm, rounded top end and a little room
      const lp = ctx.createBiquadFilter(); lp.type = "lowpass"; lp.frequency.value = 3800; lp.Q.value = 0.5;
      const dry = ctx.createGain(); dry.gain.value = 1;
      const wet = ctx.createGain(); wet.gain.value = 0.22;
      const d1 = ctx.createDelay(); d1.delayTime.value = 0.045;
      const d2 = ctx.createDelay(); d2.delayTime.value = 0.083;
      const fb = ctx.createGain(); fb.gain.value = 0.28;
      bus = ctx.createGain(); bus.gain.value = 2.2;
      bus.connect(lp); lp.connect(dry); dry.connect(ctx.destination);
      lp.connect(d1); d1.connect(d2); d2.connect(fb); fb.connect(d1); d2.connect(wet); wet.connect(ctx.destination);
    }
    if (ctx.state === "suspended") ctx.resume().catch(() => {});
    return ctx;
  }
  // unlock on the first tap (phones only allow sound after a touch)
  const unlock = () => { ready(); window.removeEventListener("pointerdown", unlock, true); window.removeEventListener("touchend", unlock, true); };
  window.addEventListener("pointerdown", unlock, true);
  window.addEventListener("touchend", unlock, true);

  function tone(c, t, f, len, vol, type, glide) {
    const o = c.createOscillator(), g = c.createGain();
    o.type = type || "sine";
    o.frequency.setValueAtTime(f * (glide || 1), t);
    if (glide) o.frequency.exponentialRampToValueAtTime(f, t + 0.05);
    g.gain.setValueAtTime(0.0001, t);
    g.gain.exponentialRampToValueAtTime(vol, t + 0.006);
    g.gain.exponentialRampToValueAtTime(0.0001, t + len);
    o.connect(g); g.connect(bus);
    o.start(t); o.stop(t + len + 0.05);
  }
  window.scanSoundOn = () => { try { return localStorage.getItem("repack-scan-sound") !== "off"; } catch (e) { return true; } };
  window.scanSound = function (ok) {
    if (!window.scanSoundOn()) return;
    const c = ready(); if (!c) return;
    const t = c.currentTime + 0.01;
    if (ok) {
      // bubble pop, then a soft glassy fifth (E6 then B6), each with a quiet octave shimmer
      tone(c, t, 520, 0.07, 0.07, "sine", 1.6);
      tone(c, t + 0.015, 1318.5, 0.42, 0.075, "sine");
      tone(c, t + 0.015, 2637, 0.18, 0.012, "sine");
      tone(c, t + 0.085, 1975.5, 0.55, 0.06, "sine");
      tone(c, t + 0.085, 3951, 0.2, 0.008, "sine");
    } else {
      tone(c, t, 240, 0.16, 0.08, "triangle", 1.15);
      tone(c, t + 0.1, 190, 0.2, 0.06, "triangle");
    }
  };
})();
