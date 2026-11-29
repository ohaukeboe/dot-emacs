# Echo Cancellation Quality for Voice Chat While Gaming

Research report. Question: what can be changed to improve the echo
cancellation quality, for voice chat while playing a game? This builds on
`docs/aec-research.md` (why `monitor.mode`, deploy gotcha) and
`specs/021-echo-cancel-switch/` (the on/off switch and mic pin). Neither is
repeated here.

Checked on the `desktop` host on 2026-11-28, and against the source of the
exact versions in use:

| Component               | Version  | How checked                                     |
|-------------------------|----------|-------------------------------------------------|
| PipeWire                | 1.6.11   | `pw-cli --version`, mcp-nixos (nixpkgs)         |
| webrtc-audio-processing | 2.1      | `ldd libspa-aec-webrtc.so`, mcp-nixos           |
| EasyEffects (nixpkgs)   | 8.3.2    | mcp-nixos                                       |
| rnnoise-plugin          | 1.10     | mcp-nixos                                       |
| deepfilternet           | 0.5.6    | mcp-nixos                                       |

Source files were read at the tags `1.6.11` (PipeWire) and `v2.1`
(webrtc-audio-processing). Paths below are relative to those repositories:

- PipeWire: https://gitlab.freedesktop.org/pipewire/pipewire/-/tree/1.6.11
- webrtc-audio-processing:
  https://gitlab.freedesktop.org/pulseaudio/webrtc-audio-processing/-/tree/v2.1

## TL;DR

The AEC engine is already the best one available: WebRTC **AEC3**, from
webrtc-audio-processing 2.1. PipeWire exposes almost no tuning for it. Four
booleans reach the engine, and `webrtc.extended_filter` in our config is
silently ignored. The quality you get therefore depends almost entirely on the
**acoustics and the routing**, not on config keys. Ranked by expected impact:

1. **Headphones: turn AEC off.** There is no echo to cancel. Leaving it on still
   runs WebRTC noise suppression at level `kHigh` on your voice.
2. **Speakers: raise the ratio of your voice to the speaker echo at the mic.**
   Use a closer or directional mic, keep speakers quieter, and point them away
   from the mic. AEC3's suppressor decides how much to cut from that ratio.
3. **Keep game and chat on the default sink.** With `monitor.mode`, only audio
   on the default sink becomes the reference. Audio on any other sink, such as
   the HDMI output, is not cancelled at all.
4. **Run one processor of each kind.** Turn off echo cancellation, noise
   suppression and AGC in Discord, Steam and the game, or turn off the PipeWire
   copy. In-app AEC cannot see game audio anyway. Prefer push-to-talk.
5. **Optional: better noise suppression.** Set `webrtc.noise_suppression =
   false` and put DeepFilterNet or RNNoise *after* the echo-cancel source.
6. **Config hygiene.** Drop the `webrtc.extended_filter` no-op. Keep
   `gain_control = false`. Never set `mobile_mode = true`.

## 1. What the engine actually is, and what PipeWire exposes

### webrtc-audio-processing 2.x means AEC3

PipeWire's meson checks for `webrtc-audio-processing-2` (>= 2.0) first and
sets `HAVE_WEBRTC2` (`meson.build:458-461`). The built plugin links
`libwebrtc-audio-processing-2.so.1` from the nixpkgs 2.1 package (checked with
`ldd`). In that library, enabling `echo_canceller` without `mobile_mode`
creates `EchoCanceller3`
(`webrtc/modules/audio_processing/audio_processing_impl.cc:1881-1900`).

AEC3 has its own delay estimator, which is on by default
(`use_external_delay_estimator = false`,
`webrtc/api/audio/echo_canceller3_config.h:52`). The old "delay agnostic" and
"extended filter" modes were AEC2 features, and AEC3 does not use them.

### Only four `aec.args` keys exist on this build

In `spa/plugins/aec/aec-webrtc.cpp`, the `HAVE_WEBRTC2` branch reads exactly
these keys:

| `aec.args` key            | Default | Effect (aec-webrtc.cpp lines)                   |
|---------------------------|---------|-------------------------------------------------|
| `webrtc.high_pass_filter` | `true`  | `high_pass_filter.enabled` (108, 202)           |
| `webrtc.noise_suppression`| `true`  | NS on, level hard-coded `kHigh` (109, 203-204)  |
| `webrtc.mobile_mode`      | `false` | `echo_canceller.mobile_mode` (124, 195)         |
| `webrtc.gain_control`     | `false` | AGC1 adaptive digital + AGC2 (128, 199-201)     |

`webrtc.extended_filter`, `webrtc.delay_agnostic`, `webrtc.experimental_*`,
`webrtc.voice_detection` and `webrtc.beamforming` are read only under
`HAVE_WEBRTC` (0.x, lines 110-118). `strings` on the installed
`libspa-aec-webrtc.so` shows only the four keys above. **So
`"webrtc.extended_filter" = true` in `common/system/system.nix` is a no-op.**

The noise suppression level is fixed at `kHigh` (line 204). The library's own
default is `kModerate` (`webrtc/api/audio/audio_processing.h:217-218`), so you
cannot turn the level down from PipeWire, only switch NS off. None of
`EchoCanceller3Config` (filter length, suppressor tuning) is exposed either.

### Module-level knobs (module-echo-cancel.c)

Documented options (`src/modules/module-echo-cancel.c:92-118,166-180`):

- `node.latency`, `audio.rate` (default 48000), `audio.channels` and
  `audio.position` (default `[ FL FR ]`).
- `buffer.max_size` (ms, default 100) and `buffer.play_delay` (a fraction,
  default 0), parsed at lines 1430-1446.
- Per-stream `audio.position` in `capture.props`, `source.props`,
  `sink.props` and `playback.props` (lines 1448-1481).

The WebRTC plugin requests a latency of `480/48000`, 10 ms
(`aec-webrtc.cpp:390`), and the module applies it as `node.latency`
(`module-echo-cancel.c:1585-1605`). Live, all three echo-cancel nodes show
`node.latency = 480/48000`.

## 2. Headphones make AEC unnecessary (impact: high)

AEC removes the part of the mic signal that matches the reference. With
closed headphones there is nothing acoustic to match. The adaptive filter has
nothing to converge on, but the rest of the pipeline still runs on your voice:
the high-pass filter, NS at `kHigh`, and the AEC3 suppressor
(`aec-webrtc.cpp:202-204`). The only gain from keeping it on is with open-back
headphones at high volume, where sound leaks back into the mic.

The desktop's default sink is the **FiiO K11 R2R**
(`alsa_output.usb-FIIO_FiiO_K11_R2R-01.pro-output-0`), which is a headphone
DAC/amp. If you game on headphones on that host, the switch from spec 021
should simply be **off**. (Unverified: whether the K11's line out also drives
speakers on this desk.)

## 3. Speakers: the acoustics decide quality (impact: high)

AEC3's residual-echo suppressor works per frequency band, on the
**echo-to-nearend ratio**. Its masking thresholds are named `enr_transparent`
and `enr_suppress`
(`webrtc/api/audio/echo_canceller3_config.h:168-195`): the more echo there is
relative to your voice, the harder it suppresses, and that is what makes your
voice duck or sound "underwater" during loud game moments. The linear filter
is 13 blocks long (`echo_canceller3_config.h:81`). A block is 4 ms
(`kNumBlocksPerSecond = 250`, `aec3_common.h:28`), so the filter models about
**52 ms of echo tail**. Anything longer, such as room reverberation from loud
speakers, is left to the nonlinear suppressor.

Upper bands get suppression gains, not linear cancellation (the config has a
separate `high_bands_suppression`, `echo_canceller3_config.h:230-235`). Bright,
broadband game sound such as explosions and gunfire is therefore cut by
gating, not removed. (Inferred from the structure of the config; the code path
was not traced.)

What follows from this:

- Put the mic close to your mouth: a headset boom, or a directional desk mic.
  The BRIO's webcam mics sit far from your mouth and close to the screen.
- Lower the speaker volume, and keep the speakers out of the mic's pickup
  pattern. Both raise the near-end to echo ratio.
- Accept some ducking during double talk (you and the game loud at the same
  time). With no AEC3 tuning exposed, it is inherent at this layer.

## 4. Routing: game audio must be the reference (impact: high)

With `monitor.mode`, the reference is the monitor of the **default sink**
(`module-echo-cancel.c:1413-1420` sets `stream.monitor` and
`stream.capture.sink` on the reference stream). Live, `pw-link -l` shows
`FiiO…:monitor_AUX0/1 -> echo-cancel-sink:input_FL/FR`. Consequences:

- A game sent to a non-default sink (for example
  `Navi 31 HDMI/DP Audio` monitor speakers) is **not in the reference**, so it
  is not cancelled. Keep the game, Discord and everything else you hear on the
  default sink. Check with `pw-link -l | grep -A2 echo-cancel-sink`.
- The reference is stereo by default (`DEFAULT_POSITION "[ FL FR ]"`,
  `module-echo-cancel.c:157`). On a **surround** sink, only the ports that
  WirePlumber can match to FL/FR are linked. Center and rear echo would then
  be missing from the reference. (Unverified: this host has no surround
  sink.) The fix would be `sink.props."audio.position"` matching the sink.
- AEC3 keeps true stereo when the render signal really is stereo, which game
  audio is. After about 2 s of stereo content
  (`stereo_detection_hysteresis_seconds = 2.0`,
  `echo_canceller3_config.h:245`), the detector switches and **re-initializes
  the AEC** (`webrtc/modules/audio_processing/aec3/echo_canceller3.cc:965-968`,
  `multi_channel_content_detector.cc:127-145`). It switches back after 300 s
  of mono-only content (`echo_canceller3_config.h:244`). Expect a short burst
  of echo leaking through a couple of seconds after a game starts, while AEC3
  converges again (`initial_state_seconds = 2.5`, `echo_canceller3_config.h:90`).
  In stereo mode it uses a shorter, faster coarse filter and more conservative
  suppression (`echo_canceller3.cc:935-947`). It is not configurable from
  PipeWire.
- Do **not** force the reference to mono (`sink.props."audio.position" =
  [ MONO ]`) to dodge that reset. A mono reference cannot model separate
  left and right speaker paths. AEC3 itself averages channels only when it
  has to (`echo_canceller3.cc:110-113`).

## 5. Latency, clock drift, sample rate and quantum (impact: low to medium)

- **Delay.** The plugin reports only its own block delay,
  `set_stream_delay_ms((num_blocks - 1) * 10)` (`aec-webrtc.cpp:319-320`),
  not the device latency. AEC3's internal estimator covers the rest. Its
  search window, derived from `GetDownSampledBufferSize`
  (`aec3_common.h:66-73`) with `num_filters = 5` and `down_sampling_factor = 4`
  (`echo_canceller3_config.h:40-41`), works out to roughly 150 blocks, about
  0.6 s. (That is arithmetic from the constants and was not measured.) USB
  and wired output is far inside that range. `buffer.play_delay` is only
  worth trying if a Bluetooth sink's latency ever falls outside it.
- **Drift.** The 0.x plugin turns off WebRTC's own drift compensation because
  "PipeWire will already do drift compensation on all sinks and sources linked
  to this echo-canceler" (`aec-webrtc.cpp:241-243`). The desktop records with
  the BRIO and plays through the FiiO, two USB devices with separate clocks,
  so it relies on that resampling. Having the mic and the speaker on **one
  device** (the AB13X headset adapter, or a USB headset) removes cross-clock
  drift entirely. (Unverified how much this matters in practice: PipeWire's
  rate matching is continuous, while AEC3 tolerates slow delay drift.)
- **Sample rate.** The desktop allows
  `[ 32000 44100 48000 88200 96000 192000 ]` (`machines/machines.nix:19-26`).
  PipeWire switches rate only "when devices are idle"
  ([pipewire.conf(5)](https://docs.pipewire.org/page_man_pipewire_conf_5.html)),
  so the rate will not change in the middle of a call. It can however come up
  at 44.1 kHz, and then the module's 48 kHz streams (`DEFAULT_RATE 48000`,
  `module-echo-cancel.c:156`) are resampled on both the mic and the reference
  path. To rule this out while gaming, keep the graph at 48 kHz. (Unverified
  quality impact; low priority.)
- **Quantum.** The live `clock.quantum` is 1024 and `min-quantum` is 32. While
  the AEC runs, its `node.latency = 480/48000` caps the graph at 10 ms or
  below. The plugin needs whole 10 ms blocks and buffers internally to get
  them (`aec-webrtc.cpp:298-302`, `module-echo-cancel.c:558-559`). There is
  no quality reason to change the quantum. Do not `force-quantum` below 480
  while AEC is on.

## 6. Double processing in Discord, Steam and games (impact: medium to high)

An application's own AEC can cancel only what that application feeds it as
render audio (`ProcessReverseStream`; see the delay contract in
`webrtc/api/audio/audio_processing.h:604-619`). Discord's AEC therefore knows
Discord's playback, not the game's, so it **cannot remove game audio**. The
system AEC already removed the voices it could have removed. Stacking adds
nothing but extra suppression, NS and AGC artifacts.

- **Discord.** Voice & Video exposes *Echo Cancellation*, *Noise Suppression*
  (Krisp or standard) and *Automatic Gain Control*
  ([Discord Voice and Video Troubleshooting Guide](https://support.discord.com/hc/en-us/articles/360045138471-Discord-Voice-and-Video-Troubleshooting-Guide)).
  With the PipeWire AEC on, turn off Discord's Echo Cancellation. Keep **one**
  noise suppressor: either Krisp, which Discord itself says can lower quality
  in quiet rooms with a good mic
  ([Krisp FAQ](https://support.discord.com/hc/en-us/articles/360040843952-Krisp-FAQ)),
  with `webrtc.noise_suppression = false`, or the PipeWire NS with Krisp off.
  Turn AGC off, or keep at most one AGC.
- **Steam.** Settings → Voice → advanced settings has echo cancellation, noise
  cancellation and automatic volume/gain control toggles. (Community
  reported, e.g.
  [steamcommunity thread](https://steamcommunity.com/discussions/forum/1/7074686732306796698/);
  no first-party doc found, so unverified.) Same rule.
- **In-game voice chat.** This varies by game. Look for the same three
  toggles.
- **Voice activation.** Leftover game audio, especially high-band content
  that was suppressed rather than cancelled (section 3), can open a
  voice-activity gate. **Push-to-talk** sidesteps it. Otherwise raise the
  input sensitivity threshold.

## 7. Better noise suppression after AEC (impact: medium, optional)

WebRTC's NS is fixed at `kHigh` (section 1). For keyboard, mouse and fan noise
while gaming, an ML suppressor usually sounds better. Both are in nixpkgs and
ship a LADSPA plugin:

- **DeepFilterNet 0.5.6.** nixpkgs builds only the LADSPA part and installs
  `$out/lib/ladspa/libdeep_filter_ladspa.so`
  (`pkgs/by-name/de/deepfilternet/package.nix:27-37`). Upstream's
  filter-chain example uses `label = deep_filter_mono`,
  `"Attenuation Limit (dB)" = 100` (no limit; 6-12 dB is light and 18-24 dB
  medium), `audio.rate = 48000` and `audio.position = [MONO]`
  ([deepfilter-mono-source.conf](https://github.com/Rikorose/DeepFilterNet/blob/main/ladspa/filter-chain-configs/deepfilter-mono-source.conf)).
  The minimum latency is 20 ms
  ([ladspa/README.md](https://github.com/Rikorose/DeepFilterNet/blob/main/ladspa/README.md)).
- **RNNoise (noise-suppression-for-voice) 1.10.** Upstream's filter-chain
  example uses `plugin = librnnoise_ladspa`, `label = noise_suppressor_mono`,
  `"VAD Threshold (%)" = 85.0` and `"VAD Grace Period (ms)" = 200`. It has a
  fixed 30 ms latency
  ([README](https://github.com/werman/noise-suppression-for-voice)). Its VAD
  gate also mutes leftover game audio between words, which helps with
  section 6.

Rules:

- Put it **after** the AEC: its capture should target `echo-cancel-source`.
  Nonlinear processing before the AEC breaks the linear echo model AEC3 relies
  on (`use_linear_filter = true`, `echo_canceller3_config.h:94`). That
  reasoning is not stated in the sources.
- Set `"webrtc.noise_suppression" = false` so that only one NS runs.
- **Interaction with spec 021.** The switch sets the default source to
  `echo-cancel-source`. A suppressor stage adds another virtual source that
  apps would have to pick. Wiring it into the switch is new design work, not
  a config tweak.

Unverified sketch (not built or tested):

```nix
"61-deepfilter" = {
  "context.modules" = [{
    name = "libpipewire-module-filter-chain";
    args = {
      "node.description" = "Voice (AEC + DeepFilter)";
      "filter.graph".nodes = [{
        type = "ladspa";
        name = "df";
        plugin = "${pkgs.deepfilternet}/lib/ladspa/libdeep_filter_ladspa.so";
        label = "deep_filter_mono";
        control."Attenuation Limit (dB)" = 18;
      }];
      "audio.rate" = 48000;
      "audio.position" = [ "MONO" ];
      "capture.props" = {
        "node.passive" = true;
        "target.object" = config.system.audio.echoCancel.sourceName;
      };
      "playback.props"."media.class" = "Audio/Source";
    };
  }];
};
```

**EasyEffects is not a better AEC.** Its 8.x Echo Canceller uses the same
`webrtc::AudioProcessing` (AEC3) library (`src/echo_canceller.cpp:21,335`,
tag v8.3.2). It adds an NS level selector and an HPF full-band toggle
(lines 57-66), but it uses the same AEC3 defaults and no device delay. It is
only useful as a host for noise suppression.

## 8. Config hygiene (impact: low, but removes confusion)

Recommended `aec.args` for `common/system/system.nix`:

```nix
"aec.args" = {
  # webrtc-audio-processing 2.x (AEC3) reads only these four keys.
  "webrtc.high_pass_filter" = true;   # default; AEC3 wants HPF on
  "webrtc.noise_suppression" = true;  # false if Krisp/DeepFilterNet/RNNoise
  "webrtc.gain_control" = false;      # keep off (see below)
  # never: "webrtc.mobile_mode" = true;
};
```

- **Remove `webrtc.extended_filter`.** It is not read on this build
  (section 1).
- **Keep `gain_control = false`.** It turns on both AGC1 and AGC2 together,
  which upstream itself marks as "sus" (`aec-webrtc.cpp:198-201`), and the
  PipeWire default is off (line 128). During gaming, AGC also pumps up the
  background noise between words.
- **Never set `mobile_mode = true`.** It turns off AEC3: the echo controller is
  created only when `!mobile_mode`
  (`audio_processing_impl.cc:1881-1884`), so the mobile AECM is used instead.
- **Keep the high-pass filter.** The library enforces it for AEC anyway
  (`enforce_high_pass_filtering = true`, `audio_processing.h:211`, applied in
  `audio_processing_impl.cc:1854-1860`).
- **Mono capture.** The BRIO is captured as real stereo (`capture_FL/FR`), and
  PipeWire runs AEC3 on both channels (`multi_channel_capture`,
  `aec-webrtc.cpp:196`). Setting `capture.props`/`source.props` to
  `"audio.position" = [ "MONO" ]` would halve capture-side work. It is not
  expected to improve quality (unverified).

## Recommendations, ranked

| # | Change                                            | Impact     | Verified      |
|---|---------------------------------------------------|------------|---------------|
| 1 | Headphones: AEC switch off                        | high       | source        |
| 2 | Speakers: close/directional mic, lower volume     | high       | source (ENR)  |
| 3 | Game and chat on the default sink                 | high       | live + source |
| 4 | Turn off app AEC/NS/AGC; use push-to-talk         | med-high   | partly        |
| 5 | DeepFilterNet/RNNoise after AEC, WebRTC NS off    | medium     | sketch only   |
| 6 | Mic and speaker on one device (one clock)         | low-med    | unverified    |
| 7 | Keep graph at 48 kHz while gaming                 | low        | unverified    |
| 8 | Drop `extended_filter`; keep AGC off, no mobile   | hygiene    | source + .so  |

## Not possible without patching

- Tuning `EchoCanceller3Config` (filter length, suppressor aggressiveness,
  stereo detection) or the NS level. PipeWire builds AEC3 with
  `EchoCanceller3Config config;` defaults (`audio_processing_impl.cc:1892`)
  and exposes none of it. You would need a PipeWire patch, or a custom AEC
  SPA plugin loaded through `library.name`.

## Sources

- PipeWire 1.6.11 `spa/plugins/aec/aec-webrtc.cpp`, `src/modules/module-echo-cancel.c`,
  `meson.build`: https://gitlab.freedesktop.org/pipewire/pipewire/-/tree/1.6.11
- webrtc-audio-processing v2.1 `webrtc/api/audio/audio_processing.h`,
  `webrtc/api/audio/echo_canceller3_config.h`,
  `webrtc/modules/audio_processing/audio_processing_impl.cc`,
  `webrtc/modules/audio_processing/aec3/{echo_canceller3.cc,aec3_common.h,multi_channel_content_detector.cc}`:
  https://gitlab.freedesktop.org/pulseaudio/webrtc-audio-processing/-/tree/v2.1
- pipewire.conf(5): https://docs.pipewire.org/page_man_pipewire_conf_5.html
- nixpkgs `pkgs/by-name/de/deepfilternet/package.nix` (flake's locked nixpkgs)
- EasyEffects v8.3.2 `src/echo_canceller.cpp`: https://github.com/wwmm/easyeffects
- DeepFilterNet LADSPA: https://github.com/Rikorose/DeepFilterNet/tree/main/ladspa
- noise-suppression-for-voice: https://github.com/werman/noise-suppression-for-voice
- Discord: https://support.discord.com/hc/en-us/articles/360045138471 and
  https://support.discord.com/hc/en-us/articles/360040843952-Krisp-FAQ
- Live system: `pw-cli --version`, `pw-metadata -n settings`, `wpctl status`,
  `pw-link -l`, `pw-dump`, `strings`/`ldd` on `libspa-aec-webrtc.so`
