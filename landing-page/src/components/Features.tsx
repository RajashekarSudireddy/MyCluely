const ROUTING_SPEC = JSON.stringify({
  layout: "lanes",
  ground: "dots",
  alt: "16 kHz mixed audio routes through ListeningSessionController to Gemini 4 Live, OpenAI Live, and OpenRouter.",
  input: {
    label: "Audio",
    icon: "apple",
    sub: "16 kHz SCK",
  },
  core: {
    label: "Core",
    icon: "swift",
  },
  lanes: [
    {
      label: "Gemini",
      icon: "gemini",
      done: true,
      sub: "3.8 Live",
    },
    {
      label: "OpenAI",
      icon: "openai",
      done: true,
      sub: "gpt-live-1.1",
    },
    {
      label: "OpenRouter",
      icon: "openrouter",
      done: true,
      sub: "auto · sonar",
    },
  ],
});

const VOICE_LINES = [
  "Mixed PCM 16 kHz frames stream straight to live WebSocket turn detection.",
  "QuestionDetector flushes interrogative turns after a 1.1s silence pause.",
  "Buffered ScreenCaptureKit audio drains cleanly on a 180 ms mic stall.",
];

export function Features() {
  return (
    <section className="section ground-surface g2 g2m" id="features" aria-labelledby="features-h">
      <div className="wrap">
        <div className="group">
          <div className="section-head">
            <h2 id="features-h">Audio, HUD, privacy, and routing</h2>
            <p className="t-lead">
              Built around 16 kHz duplex capture, non-activating AppKit panels, and zero macOS
              Keychain dependencies.
            </p>
          </div>
          <div className="grid">
            <article className="card card--row span-6">
              <h3>Unity-gain 16 kHz ScreenCaptureKit audio</h3>
              <p>
                Mixes mic and ScreenCaptureKit audio in a 4,800-frame buffer, draining cleanly on a
                180 ms mic stall.
              </p>
              <div
                className="panel panel--inset"
                data-fx="painterly-landscape"
                data-fx-seed="17"
                data-fx-palette='{"bg":"#a3b0b6","accent":"#c49a6c"}'
                data-fx-params='{"drift":0,"blur":1,"brush":0.35,"slope":0,"hillY":0.3,"horizon":0.62}'
                role="img"
                aria-label="Live voice capture fragment displaying 16 kHz call mixing and live transcript"
              >
                <div className="stage">
                  <div className="at-corner" data-ui-loop="" data-ui-lines={JSON.stringify(VOICE_LINES)}>
                    <div className="ui ui-panel ui-voice" data-ui="voice">
                      <div className="ui-voice__top">
                        <span className="ui-chip ui-chip--ink">On a call</span>
                        <span className="ui-spacer" />
                        <span className="ui-voice__time" data-voice-time="">
                          04:12
                        </span>
                      </div>
                      <div className="ui-voice__orb" data-voice-orb="" />
                      <div className="ui-voice__who">
                        <span className="ui-voice__name">Gemini 4 Live</span>
                        <span className="ui-voice__with">with System + Mic Mix</span>
                      </div>
                      <div className="ui-voice__cap" data-voice-cap="">
                        Mixed PCM 16 kHz frames stream straight to live WebSocket turn detection.
                      </div>
                      <div className="ui-voice__bar">
                        <span className="ui-voice__btn" aria-hidden="true">
                          <svg className="ui-icon" viewBox="0 0 16 16">
                            <rect x="6" y="2" width="4" height="8" rx="2" />
                            <path d="M3.5 8a4.5 4.5 0 0 0 9 0M8 12.5V14" />
                          </svg>
                        </span>
                        <span className="ui-voice__wave" aria-hidden="true">
                          <i style={{ ["--h" as string]: 4 }} />
                          <i style={{ ["--h" as string]: 7 }} />
                          <i style={{ ["--h" as string]: 12 }} />
                          <i style={{ ["--h" as string]: 9 }} />
                          <i style={{ ["--h" as string]: 16 }} />
                          <i style={{ ["--h" as string]: 11 }} />
                          <i style={{ ["--h" as string]: 20 }} />
                          <i style={{ ["--h" as string]: 14 }} />
                          <i style={{ ["--h" as string]: 8 }} />
                          <i style={{ ["--h" as string]: 17 }} />
                          <i style={{ ["--h" as string]: 12 }} />
                          <i style={{ ["--h" as string]: 6 }} />
                          <i style={{ ["--h" as string]: 10 }} />
                          <i style={{ ["--h" as string]: 18 }} />
                          <i style={{ ["--h" as string]: 13 }} />
                          <i style={{ ["--h" as string]: 7 }} />
                          <i style={{ ["--h" as string]: 15 }} />
                          <i style={{ ["--h" as string]: 9 }} />
                          <i style={{ ["--h" as string]: 5 }} />
                          <i style={{ ["--h" as string]: 11 }} />
                          <i style={{ ["--h" as string]: 7 }} />
                          <i style={{ ["--h" as string]: 4 }} />
                        </span>
                        <span className="ui-voice__btn ui-voice__end" aria-hidden="true">
                          <svg className="ui-icon" viewBox="0 0 16 16">
                            <path d="M2.2 9.6c3.4-2.6 8.2-2.6 11.6 0l-1.1 1.9-2.5-.9V8.9a7.5 7.5 0 0 0-4.4 0v1.7l-2.5.9z" />
                          </svg>
                        </span>
                      </div>
                    </div>
                  </div>
                </div>
              </div>
            </article>

            <article className="card card--row span-6">
              <h3>Non-activating Floating HUD</h3>
              <p>
                Toggle 440 pt overlay or 340x52 pt Pill with Cmd+Shift+H. Default SharingType.none
                hides screen captures.
              </p>
              <div
                className="panel panel--inset"
                role="img"
                aria-label="Floating HUD configuration switches for screen-share hiding and hotkeys"
              >
                <div className="stage">
                  <div className="at-rise">
                    <div className="ui ui-panel ui-toggles" data-ui="toggles">
                      <div className="ui-head">
                        <svg className="ui-icon ui-toggles__ico" viewBox="0 0 16 16" aria-hidden="true">
                          <path d="M8 1.8 13 4v3.6c0 3-2.1 5.4-5 6.6-2.9-1.2-5-3.6-5-6.6V4z" />
                          <path d="m5.8 8 1.6 1.6 3-3.2" />
                        </svg>
                        <div className="ui-title">HUD &amp; hotkey rules</div>
                        <span className="ui-spacer" />
                        <div className="ui-meta" data-tg-count="">
                          4 of 5 on
                        </div>
                      </div>
                      <ul className="ui-toggles__list">
                        <li className="ui-tg">
                          <span className="ui-tg__text">
                            <span className="ui-tg__label">Hide from screen share</span>
                            <span className="ui-tg__sub">NSWindow.SharingType.none</span>
                          </span>
                          <button
                            className="ui-switch is-on"
                            type="button"
                            role="switch"
                            aria-checked="true"
                            aria-label="Hide from screen share"
                          >
                            <i />
                          </button>
                        </li>
                        <li className="ui-tg">
                          <span className="ui-tg__text">
                            <span className="ui-tg__label">All Spaces floating panel</span>
                            <span className="ui-tg__sub">440 pt anchor Top Right</span>
                          </span>
                          <button
                            className="ui-switch is-on"
                            type="button"
                            role="switch"
                            aria-checked="true"
                            aria-label="All Spaces floating panel"
                          >
                            <i />
                          </button>
                        </li>
                        <li className="ui-tg">
                          <span className="ui-tg__text">
                            <span className="ui-tg__label">Compact 340x52 pt Pill</span>
                            <span className="ui-tg__sub">Collapsible low-profile bar</span>
                          </span>
                          <button
                            className="ui-switch"
                            type="button"
                            role="switch"
                            aria-checked="false"
                            aria-label="Compact Pill mode"
                          >
                            <i />
                          </button>
                        </li>
                        <li className="ui-tg">
                          <span className="ui-tg__text">
                            <span className="ui-tg__label">Pause capture (Cmd+Shift+P)</span>
                            <span className="ui-tg__sub">Global Carbon hotkey active</span>
                          </span>
                          <button
                            className="ui-switch is-on"
                            type="button"
                            role="switch"
                            aria-checked="true"
                            aria-label="Pause capture hotkey"
                          >
                            <i />
                          </button>
                        </li>
                        <li className="ui-tg">
                          <span className="ui-tg__text">
                            <span className="ui-tg__label">Backdrop opacity 0.40–0.98</span>
                            <span className="ui-tg__sub">Cmd+M hides HUD cleanly</span>
                          </span>
                          <button
                            className="ui-switch is-on"
                            type="button"
                            role="switch"
                            aria-checked="true"
                            aria-label="Adjustable backdrop opacity"
                          >
                            <i />
                          </button>
                        </li>
                      </ul>
                    </div>
                  </div>
                </div>
              </div>
            </article>
          </div>
        </div>

        <div className="group">
          <div className="grid">
            <article className="card card--row span-6">
              <h3>Firestore AES-GCM-256 credential vault</h3>
              <p>
                Encrypts keys client-side with AES-GCM-256 (HKDF-SHA256) in Cloud Firestore.
                Decrypted keys stay in RAM.
              </p>
              <div
                className="panel panel--inset"
                role="img"
                aria-label="Client-side AES-GCM-256 encryption and ephemeral networking events"
              >
                <div className="stage">
                  <div className="at-right">
                    <div className="ui ui-notify" data-ui="notify">
                      <ul className="ui-notify__list" data-notify-list="">
                        <li className="ui-note">
                          <span className="ui-agent ui-note__av" aria-hidden="true" />
                          <span className="ui-note__text">
                            <span className="ui-note__title">
                              Firestore mycluely-store synced
                              <time>now</time>
                            </span>
                            <span className="ui-note__body">
                              AES-GCM-256 + HKDF-SHA256
                            </span>
                          </span>
                          <span className="ui-btn ui-btn--sm ui-note__btn">Inspect</span>
                        </li>
                        <li className="ui-note">
                          <span className="ui-avatar ui-note__av" data-tone="5">
                            CR
                          </span>
                          <span className="ui-note__text">
                            <span className="ui-note__title">
                              CryptoKit local session loaded
                              <time>4m</time>
                            </span>
                            <span className="ui-note__body">
                              Zero Security.framework / SecItem links
                            </span>
                          </span>
                        </li>
                        <li className="ui-note">
                          <span className="ui-note__ico">
                            <svg className="ui-icon" viewBox="0 0 16 16">
                              <path d="m3.5 8.4 2.8 2.8 6.2-6.4" />
                            </svg>
                          </span>
                          <span className="ui-note__text">
                            <span className="ui-note__title">
                              Header auth verified
                              <time>12m</time>
                            </span>
                            <span className="ui-note__body">
                              x-goog-api-key + ephemeral URLSession
                            </span>
                          </span>
                        </li>
                      </ul>
                    </div>
                  </div>
                </div>
              </div>
            </article>

            <article className="card card--row span-6">
              <h3>Gemini, OpenAI, and OpenRouter routing</h3>
              <p>
                Streams Gemini 4 Live or OpenAI gpt-live-1.1, then falls back through Flash, Pro,
                or OpenRouter REST.
              </p>
              <div
                className="panel panel--inset"
                role="img"
                aria-label="Provider routing diagram connecting Apple audio capture to Gemini 4 Live, OpenAI gpt-live-1.1, Gemini REST cascade, and OpenRouter"
              >
                <div className="dg" data-diagram={ROUTING_SPEC} />
              </div>
            </article>
          </div>
        </div>
      </div>
    </section>
  );
}
